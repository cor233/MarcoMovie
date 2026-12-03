#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Replay this run's Android recording through CmsClient and AVPlayer on tvOS."""
import argparse
import hashlib
import ipaddress
import json
from functools import partial
from http.server import ThreadingHTTPServer
from pathlib import Path
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
from urllib.parse import urlsplit, urlunsplit
import xml.etree.ElementTree as ET

TVOS = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(TVOS))
import run_tvos_simulator_verify as sim
from serve_fixture import FixtureHandler

PROTOCOL = "marco-spider-gateway-v1"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def load_recording(root):
    rec = json.loads((root / "recording.json").read_text())
    result = json.loads((root / "result.json").read_text())
    site = json.loads((root / "config.json").read_text())["sites"][0]
    media = (root / "episode-5.mp4").read_bytes()
    abi = rec["verifiedABI"]
    digest = hashlib.sha256(media).hexdigest()
    require(rec["schema"] == 1 and abi == result["nativeLibraryABI"] and
            abi in {"x86_64", "arm64-v8a", "armeabi-v7a"}, "ABI mismatch")
    require(digest == rec["mediaSHA256"] == result["mediaSHA256"] and result["episode"] == 5 and result["lines"] == ["A", "B"],
            "Media hash, episode or lines differ from verified Android recording")
    health = rec["health"]
    require(health["ok"] and health["protocol"] == PROTOCOL and health["engine"] == "android-csp"
            and health["supportsNativeSo"], "Missing native gateway evidence")
    require(site["key"] == "marco-jni-fixture" and site["api"] == "csp_MarcoJniFixture", "Unexpected fixture site")
    expected = [("search", {"wd": "Marco JNI", "pg": 1}), ("detail", {"id": "jni-series"}),
                ("play", {"flag": "A", "id": "clip-5"}), ("play", {"flag": "B", "id": "clip-5"})]
    require([(c["action"], c["params"]) for c in rec["calls"]] == expected, "Unexpected recorded requests")
    require(all(c["response"]["ok"] is True for c in rec["calls"]), "One or more gateway calls failed")
    for c in rec["calls"][2:]:
        flag = c["params"]["flag"]
        data = c["response"]["data"]
        require(data["url"] == f"{site['ext']['mediaBase']}/episode-5.mp4?abi={abi}&line={flag}",
                "Recorded JNI URL does not match this ABI, line and episode")
    return rec, site


def gateway_handler(rec, site, root, token):
    class Handler(FixtureHandler):
        def respond(self, status, body=b""):
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def send_json(self, payload):
            self.respond(200, json.dumps(payload).encode())

        def authenticated(self):
            return (self.headers.get("Authorization") == "Bearer " + token and
                    self.headers.get("X-Marco-Gateway-Protocol") == PROTOCOL)

        def do_GET(self):
            if self.path == "/marco-gateway/v1/health" and self.authenticated():
                return self.send_json(rec["health"])
            if self.path == "/config.json":
                return self.send_json({"sites": [site]})
            if self.path not in [f"/episode-5.mp4?abi={rec['verifiedABI']}&line={flag}" for flag in ("A", "B")]:
                return self.respond(404)
            self.serve(send_body=self.command != "HEAD")

        do_HEAD = do_GET

        def do_POST(self):
            if self.path != "/marco-gateway/v1/invoke" or not self.authenticated():
                return self.respond(403)
            n = int(self.headers.get("Content-Length", 0))
            if not 0 < n <= 32768:
                return self.respond(400)
            body = json.loads(self.rfile.read(n))
            declaration = body.get("site", {})
            if body.get("protocol") != PROTOCOL or any(declaration.get(k) != site[k] for k in site):
                return self.respond(400)
            for call in rec["calls"]:
                if (body.get("action"), body.get("params")) != (call["action"], call["params"]):
                    continue
                reply = call["response"]
                if call["action"] == "play":
                    # Android recordings reference the capture host. Preserve the
                    # returned path/query verbatim and replace only its origin.
                    original = urlsplit(reply["data"]["url"])
                    addr, port = self.server.server_address
                    mapped = urlunsplit(("http", f"{addr}:{port}", original.path, original.query, ""))
                    reply = {**reply, "data": {**reply["data"], "url": mapped}}
                return self.send_json(reply)
            return self.respond(404)

    return partial(Handler, directory=root)


def run(root, out):
    rec, site = load_recording(root)
    dev, runtime, xcode = sim._select_developer_dir_and_tvos_runtime()
    env = {**os.environ, "DEVELOPER_DIR": dev}
    udid, device = sim._select_or_create_appletv_device(env, runtime)
    sim._run(["xcrun", "simctl", "boot", udid], env=env, check=False)
    sim._run(["xcrun", "simctl", "bootstatus", udid, "-b"], env=env)
    # Use the simulator host's private interface; production gateway clients
    # rightly reject an Android localhost URL. No public endpoint or tunnel.
    route = subprocess.check_output(["route", "-n", "get", "default"], text=True)
    interface = re.search(r"(?m)^\s*interface:\s*(\S+)", route)[1]
    ip = subprocess.check_output(["ipconfig", "getifaddr", interface], text=True).strip()
    require(ipaddress.ip_address(ip).is_private and not ipaddress.ip_address(ip).is_loopback,
            "No simulator host private IPv4 interface")
    token = secrets.token_hex(24)
    server = ThreadingHTTPServer((ip, 0), gateway_handler(rec, site, root, token))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    proj = TVOS / "RunnerProject" / "MarcoMovieTV.xcodeproj"
    schemes = proj / "xcshareddata" / "xcschemes"
    tree = ET.parse(schemes / "MarcoMovieTV.xcscheme")
    action = tree.find("TestAction")
    action.set("shouldUseLaunchSchemeArgsEnv", "NO")
    variables = ET.SubElement(action, "EnvironmentVariables")
    for key, value in {"ORIGIN": urlunsplit(("http", f"{ip}:{server.server_port}", "", "", "")), "TOKEN": token, "ABI": rec["verifiedABI"],
                       "DIGEST": rec["mediaSHA256"]}.items():
        ET.SubElement(variables, "EnvironmentVariable", key="MARCO_JNI_" + key, value=value, isEnabled="YES")
    scheme = schemes / "JNIReplay.xcscheme"
    tree.write(scheme, encoding="utf-8", xml_declaration=True)
    try:
        result = out / "replay.xcresult"
        if result.exists():
            shutil.rmtree(result)
        cmd = ["xcodebuild", "test", "-project", str(proj), "-scheme", "JNIReplay",
               "-destination", f"id={udid}", "-parallel-testing-enabled", "NO", "-resultBundlePath", str(result),
               "-only-testing:MarcoMovieTVTests/JNIReplayTests/testRecordedNativeFifthEpisodeDecodesOnBothLines",
               "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO"]
        with (out / "xcodebuild-replay.log").open("w") as log:
            subprocess.run(cmd, env=env, check=True, stdout=log, stderr=subprocess.STDOUT)
        app = Path(sim._run(["xcrun", "simctl", "get_app_container", udid, sim.BUNDLE_ID, "data"], env=env).stdout.strip())
        evidence = app / "Library" / "Caches" / "jni-replay" / rec["mediaSHA256"]
        report = json.loads((evidence / "decoded.json").read_text())
        require(report["session"] == token[:12] and report["abi"] == rec["verifiedABI"] and
                report["mediaSHA256"] == rec["mediaSHA256"], "Stale or mismatched Apple decode evidence")
        transport = report["transport"]
        saved_ms = transport["savedPositionMs"]
        require(transport["resumeEpisode"] == "第5集" and transport["resumeLine"] == "A" and
                transport["reloadedPositionMs"] == saved_ms, "Watch history did not restore episode 5 and its position")
        seek_target = transport["seekTargetSeconds"]
        require(seek_target == 12 and saved_ms / 1000 >= seek_target - 0.1, "Missing progress after the real seek")
        for label, sample, target in [
            ("A", report["lines"]["A"], None), ("B", report["lines"]["B"], None),
            ("seek", transport["afterSeek"], seek_target), ("resume", transport["afterResume"], saved_ms / 1000),
        ]:
            times, digests = sample["timestamps"], sample["pixelFramePNGSHA256"]
            require(len(set(digests)) == sample["distinctDecodedFrames"] == len(times) >= 2 and
                    times[-1] > times[0], f"Missing distinct moving AVPlayer frames for {label}")
            if target is not None:
                require(target - 0.1 <= times[0] <= target + 4, f"First {label} frame does not match its target time")
            image = evidence / f"episode-5-{label}.png"
            require(hashlib.sha256(image.read_bytes()).hexdigest() == digests[0],
                    f"{label} screenshot differs from its captured pixel buffer")
            shutil.copyfile(image, out / image.name)
        require(set(report["lines"]["A"]["pixelFramePNGSHA256"]).isdisjoint(transport["afterSeek"]["pixelFramePNGSHA256"]),
                "Seek replayed the same initial frames")
        report.pop("session")
        commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=TVOS, text=True).strip()
        report.update({"commit": commit, "xcode": xcode, "runtime": runtime["name"], "device": device})
        (out / "tvos-decoded.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
    finally:
        scheme.unlink(missing_ok=True)
        server.shutdown()
        server.server_close()
        sim._run(["xcrun", "simctl", "shutdown", udid], env=env, check=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--recording", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    run(args.recording, args.output)
