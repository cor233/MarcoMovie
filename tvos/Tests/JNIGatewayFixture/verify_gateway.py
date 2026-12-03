#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Exercise search, detail and two playback lines on a paired Android gateway."""
import argparse
import getpass
import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import build_opener, HTTPRedirectHandler, Request

from build_fixture import frame_hashes, TARGETS

PROTOCOL = "marco-spider-gateway-v1"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify(root, gateway, token, abi, evidence=None):
    calls = []
    config = json.loads((root / "config.json").read_text())
    site = config["sites"][0]
    opener = build_opener(NoRedirect())
    headers = {"Authorization": "Bearer " + token, "X-Marco-Gateway-Protocol": PROTOCOL,
               "Content-Type": "application/json"}

    def request(path, payload=None):
        data = json.dumps(payload).encode() if payload is not None else None
        req = Request(gateway.rstrip("/") + "/marco-gateway/v1/" + path, data, headers)
        try:
            with opener.open(req, timeout=60) as response:
                reply = json.load(response)
        except HTTPError as error:
            try:
                reason = json.loads(error.read(8192)).get("error", "")
            except ValueError:
                reason = ""
            action = payload["action"] if payload else path
            raise RuntimeError(f"Android gateway {action} returned HTTP {error.code}: {reason}") from error
        check(reply.get("ok") is True, "Gateway rejected " + path)
        return reply

    def invoke(action, **params):
        payload = {"protocol": PROTOCOL, "action": action, "site": site, "params": params}
        reply = request("invoke", payload)
        calls.append({"action": action, "params": params, "response": reply})
        return reply["data"]

    health = request("health")
    check(health["protocol"] == PROTOCOL and health["engine"] == "android-csp" and health["supportsNativeSo"],
          "Choose a Marco Movie Android companion with native CSP support")
    results = invoke("search", wd="Marco JNI", pg=1)["list"]
    check(len(results) == 1 and results[0]["vod_id"] == "jni-series", "Fixture search failed")
    detail = invoke("detail", id=results[0]["vod_id"])["list"][0]
    flags = detail["vod_play_from"].split("$$$")
    lines = detail["vod_play_url"].split("$$$")
    check(flags == ["A", "B"] and len(lines) == 2, "Fixture must publish two lines")
    expected = frame_hashes(root / "episode-5.mp4")
    check(len(expected) == 12 and len(set(expected)) > 1, "Local reference must contain 12 moving frames")
    for flag, line in zip(flags, lines):
        label, clip = line.split("#")[4].split("$", 1)
        check((label, clip) == ("第5集", "clip-5"), "Wrong episode")
        play = invoke("play", flag=flag, id=clip)
        expected_url = f"{site['ext']['mediaBase']}/episode-5.mp4?abi={abi}&line={flag}"
        check(play["url"] == expected_url, "JNI URL, loaded ABI, episode or line differs from expectation")
        check(frame_hashes(play["url"]) == expected, "Decoded frames do not match the generated fifth episode")
    media_sha = hashlib.sha256((root / "episode-5.mp4").read_bytes()).hexdigest()
    if evidence is not None:
        evidence.mkdir(parents=True, exist_ok=True)
        media = evidence / "episode-5.mp4"
        shutil.copyfile(root / media.name, media)
        shutil.copyfile(root / "config.json", evidence / "config.json")
        recording = {"schema": 1, "verifiedABI": abi, "mediaSHA256": media_sha,
                     "health": {k: v for k, v in health.items() if k != "deviceName"}, "calls": calls}
        (evidence / "recording.json").write_text(json.dumps(recording, ensure_ascii=False, indent=2) + "\n")
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", play["url"],
                        "-frames:v", "1", str(evidence / "frame.png")], check=True, timeout=30)
    return {"gatewayEngine": health["engine"], "nativeLibraryABI": abi, "mediaSHA256": media_sha, "search": results[0]["vod_id"],
            "episode": 5, "lines": flags, "decodedFramesPerLine": len(expected), "distinctFrames": len(set(expected)),
            "firstFrameSHA256": expected[0], "jarSHA256": hashlib.sha256((root / "fixture.jar").read_bytes()).hexdigest(),
            "decoder": "ffmpeg on verifier host"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, required=True, help="directory created by build_fixture.py")
    parser.add_argument("--gateway", required=True, help="Android gateway origin")
    parser.add_argument("--abi", required=True, choices=TARGETS)
    parser.add_argument("--evidence", type=Path, help="save verified frames, video and replay responses")
    args = parser.parse_args()
    token = os.environ.get("MARCO_GATEWAY_TOKEN") or getpass.getpass("Android gateway token: ")
    receipt = json.dumps(verify(args.output_dir, args.gateway, "".join(token.split()), args.abi, args.evidence), indent=2)
    print(receipt)
    if args.evidence:
        (args.evidence / "result.json").write_text(receipt + "\n")
