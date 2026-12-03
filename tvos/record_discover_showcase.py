#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Record live Siri Remote interaction on a fresh Apple TV simulator."""
import argparse
import hashlib
from functools import partial
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import tempfile
import threading
import time
from urllib.parse import urlsplit, urlunsplit
from urllib.request import urlopen
import xml.etree.ElementTree as ET

import prepare_tvos
import run_tvos_simulator_verify as sim

SCREENSHOTS = ("film-a", "film-b", "first-row", "detail")


def prepare_film_sample(work):
    catalog = sim.TVOS_DIR / "Tests" / "DiscoverShowcaseAssets" / "catalog.json"
    film = next(f for f in json.loads(catalog.read_text()) if f["id"] == "film-b")
    sample = film["sample"]
    if urlsplit(sample["url"]).scheme != "https":
        raise ValueError("Expected a licensed HTTPS film sample")
    with urlopen(sample["url"], timeout=40) as result:
        source = result.read(32 * 1024 * 1024)
    if hashlib.sha256(source).hexdigest() != sample["sha256"]:
        raise ValueError("Downloaded sample does not match its catalog SHA-256")
    original = work / "licensed-source"
    original.write_bytes(source)
    preview = work / "film-b-sample.mp4"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(original), "-ss", str(sample["start"]),
                    "-t", str(sample["duration"]), "-an", "-vf", "scale=960:-2", "-c:v", "libx264",
                    "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(preview)], check=True)
    return {"film": film["title"], "sourceSHA256": sample["sha256"],
            "playedClipSHA256": hashlib.sha256(preview.read_bytes()).hexdigest()}


class Capture:
    def __init__(self, udid, env, out, work, mode):
        self.udid, self.env, self.out, self.work = udid, env, out, work
        self.mode = mode
        self.process = None
        self.start_time = None
        self.events = []
        self.dimensions = {}
        self.simctl = sim._run(["xcrun", "--find", "simctl"], env=env).stdout.strip()
        self.window_dir = None

    def export_attachments(self, result_bundle, diagnostics):
        exports = diagnostics / "xcresult-attachments"
        result = sim._run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result_bundle),
                           "--output-path", str(exports)], env=self.env, check=False)
        (diagnostics / "attachment-export.log").write_text(result.stdout + result.stderr)
        manifest = exports / "manifest.json"
        if manifest.is_file():
            shutil.copyfile(manifest, diagnostics / "manifest.json")
        return exports

    def recording_inputs(self, exports, diagnostics):
        for path in sorted(exports.rglob("*")):
            if path.is_file():
                with path.open("rb") as stream:
                    if path.suffix.lower() in {".mp4", ".mov", ".m4v"} or stream.read(12)[4:8] == b"ftyp":
                        yield "XCTest automatic screen recording", path
        if self.mode == "surface":
            native = self.work / "display.mp4"
            if native.is_file() and native.stat().st_size:
                yield "CoreSimulator TV display IOSurface and AVAssetWriter", native
        if self.window_dir is not None:
            for name in ("timestamps.json", "error"):
                if (self.window_dir / name).is_file():
                    shutil.copyfile(self.window_dir / name, diagnostics / name)
            window = self.window_dir / "live.mp4"
            if window.is_file() and window.stat().st_size:
                yield "live UIKit window via CADisplayLink and AVAssetWriter", window

    def command(self, action, png=b""):
        if action == "start":
            if self.start_time is not None:
                raise ValueError("Duplicate recording start")
            self.start_time = time.monotonic()
            if self.mode == "surface":
                display_log = self.out / "diagnostics" / self.mode / "display.log"
                with display_log.open("w") as log:
                    self.process = subprocess.Popen([str(self.work / "simcap"), self.udid, str(self.work / "display.mp4"),
                                                     "1920", "1080", "30"], env=self.env, stdout=log, stderr=log,
                                                    start_new_session=True)
                deadline = time.monotonic() + 8
                while "FIRST_FRAME" not in display_log.read_text() and self.process.poll() is None:
                    if time.monotonic() >= deadline:
                        break
                    time.sleep(0.05)
            if self.mode == "uikit":
                container = sim._run([self.simctl, "get_app_container", self.udid,
                                      "com.pilipala.marcoMovie.tv", "data"], env=self.env).stdout.strip()
                self.window_dir = Path(container) / "tmp" / "marco-discover-recording"
                self.window_dir.mkdir(exist_ok=True)
                (self.window_dir / "control").write_text("start")
                if not wait_for_file(self.window_dir / "started", seconds=8):
                    print("The simulator window did not acknowledge its first frame", flush=True)
            time.sleep(0.7)
        elif action == "stop":
            if self.start_time is None:
                raise ValueError("Recording did not start")
            self.stop()
        elif action in SCREENSHOTS:
            original = self.work / (action + ".png")
            if not png.startswith(b"\x89PNG\r\n\x1a\n"):
                raise ValueError("Missing XCTest screen capture")
            original.write_bytes(png)
            info = sim._png_info(original)
            size = [info["width"], info["height"]]
            if size[0] * 9 != size[1] * 16 or size[0] < 1920:
                raise ValueError(f"Unexpected simulator framebuffer size: {size}")
            self.dimensions[action] = size
            target = self.out / original.name
            if size == [1920, 1080]:
                shutil.copyfile(original, target)
            else:
                # Preserve the full frame when only a 4K device type is available.
                sim._run(["sips", "--resampleWidth", "1920", str(original), "--out", str(target)], env=self.env)
        else:
            raise ValueError("Unknown capture command")
        self.events.append({"action": action, "secondsSinceRecordingStart": round(time.monotonic() - self.start_time, 2)})

    def stop(self):
        if self.window_dir is not None and not (self.window_dir / "timestamps.json").exists():
            (self.window_dir / "control").write_text("stop")
            wait_for_file(self.window_dir / "timestamps.json", seconds=6)
        p, self.process = self.process, None
        if p is not None and p.poll() is None:
            os.killpg(p.pid, signal.SIGINT)
            try:
                p.wait(timeout=45)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                print("Native display writer did not finalize after SIGINT", flush=True)


class CaptureHandler(BaseHTTPRequestHandler):
    def __init__(self, *args, capture, nonce, **kwargs):
        self.capture, self.nonce = capture, nonce
        super().__init__(*args, **kwargs)

    def do_GET(self):
        if self.path != f"/{self.nonce}/film-b-sample.mp4":
            self.send_error(404)
            return
        sample = (self.capture.work / "film-b-sample.mp4").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(len(sample)))
        self.end_headers()
        self.wfile.write(sample)

    def do_POST(self):
        prefix = "/" + self.nonce + "/"
        if not self.path.startswith(prefix):
            self.send_error(404)
            return
        try:
            length = int(self.headers.get("Content-Length", 0))
            if length < 0 or length > 32 * 1024 * 1024:
                raise ValueError("Unexpected screenshot length")
            self.capture.command(self.path[len(prefix):], self.rfile.read(length))
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            self.send_error(500, str(error))
            return
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, fmt, *args):
        pass


def create_device(runtime, env):
    types = runtime.get("supportedDeviceTypes") or json.loads(
        sim._run(["xcrun", "simctl", "list", "devicetypes", "--json"], env=env).stdout
    )["devicetypes"]
    choices = [d for d in types if "Apple-TV" in d["identifier"]]
    choices.sort(key=lambda d: ("4K" in d["name"], "3rd" not in d["name"], d["name"]))
    for device in choices:
        result = sim._run(["xcrun", "simctl", "create", "MarcoMovie-Discover", device["identifier"],
                           runtime["identifier"]], env=env, check=False)
        if result.returncode == 0:
            return result.stdout.strip(), device["name"]
    raise RuntimeError("No supported Apple TV simulator device type")


def wait_for_file(path, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if path.is_file():
            return True
        time.sleep(0.05)
    return False


def cadence(timestamps, *, native_vfr=False):
    if len(timestamps) < 2:
        raise ValueError("No usable live frame timestamps")
    gaps = [b - a for a, b in zip(timestamps, timestamps[1:])]
    fps = len(gaps) / (timestamps[-1] - timestamps[0])
    if min(gaps) <= 0 or (not native_vfr and (fps < 12 or max(gaps) > 0.6)):
        raise ValueError(f"Insufficient live capture cadence: {fps:.2f} fps, longest gap {max(gaps):.3f}s")
    return {"averageAcquiredFramesPerSecond": round(fps, 2), "acquiredFrames": len(timestamps),
            "maximumFrameGapSeconds": round(max(gaps), 4)}


def frame_timestamps(path):
    probe = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames",
                                                "-show_entries", "frame=best_effort_timestamp_time", "-of", "json", str(path)]))
    return [float(f["best_effort_timestamp_time"]) for f in probe["frames"]]


def sample_pixels(path, video=False):
    filters = ("fps=5," if video else "") + "scale=64:36:flags=area,format=rgb24"
    return subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-i", str(path), "-vf", filters,
                                    "-f", "rawvideo", "-an", "-"])


def native_pixels(video, timestamps):
    # System VFR can stop emitting frames on a static poster. Count *changing*
    # native frames at native PTS during the actual down-to-shelf transition.
    raw = subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-i", str(video),
                                   "-vf", "scale=64:36:flags=area,format=rgb24", "-enc_time_base", "1:60000", "-fps_mode", "passthrough",
                                   "-f", "rawvideo", "-an", "-"])
    stride = 64 * 36 * 3
    if len(raw) // stride != len(timestamps):
        raise ValueError("Native video frames and presentation timestamps disagree")
    return [raw[i*stride:(i+1)*stride] for i in range(len(timestamps))]


def held_shelf_frame(video, timestamps, approximate, shots, duration):
    reference = sample_pixels(shots / "first-row.png")
    frames = native_pixels(video, timestamps)
    for i, moment in enumerate(timestamps):
        if not approximate - 0.6 <= moment <= approximate + 2.5 or moment + 0.9 > duration:
            continue
        first = frames[i]
        if sum(abs(a-b) for a, b in zip(first, reference)) / len(first) >= 9:
            continue
        later = (frames[j] for j in range(i+1, len(frames)) if timestamps[j] <= moment + 0.9)
        if all(sum(abs(a-b) for a, b in zip(first, f)) / len(f) < 1.5 for f in later):
            return moment
    raise ValueError("Source did not hold the focused shelf steadily for 900 milliseconds")


def native_motion(video, timestamps, start, end):
    frames = native_pixels(video, timestamps)
    stride = 64 * 36 * 3
    previous = None
    moving = []
    for i, t in enumerate(timestamps):
        if not start <= t <= end:
            continue
        frame = frames[i]
        if previous is not None:
            gap = t - timestamps[i-1]
            delta = sum(abs(a-b) for a, b in zip(previous, frame)) / stride
            if 0 < gap <= 0.13 and delta > 0.55:
                moving.append(round(t, 4))
        previous = frame
    if not any(moving[i+2] - moving[i] <= 0.45 for i in range(len(moving)-2)):
        raise ValueError("No closely spaced changing native frames during shelf focus motion")
    return moving


def video_info(video):
    probe = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                                                "-show_entries", "stream=codec_name,width,height:format=duration",
                                                "-of", "json", str(video)]))
    stream = probe["streams"][0]
    duration = float(probe["format"]["duration"])
    return stream, duration


def navigation_segment(video, shots):
    # Verify the order of movie art observed in the continuous simulator
    # recording by comparing video frames with independent framebuffer captures.
    a, b, first_row = (sample_pixels(shots / (name + ".png")) for name in ("film-a", "film-b", "first-row"))
    stride = len(a)
    separation = sum(abs(x-y) for x, y in zip(a, b)) / stride
    if separation < 6:
        raise ValueError("The two movie frames are visually indistinguishable")
    data = sample_pixels(video, video=True)
    observed = []
    first_match = None
    second_match = None
    row_match = None
    for i in range(0, len(data) - stride + 1, stride):
        f = data[i:i+stride]
        distances = [sum(abs(x-y) for x, y in zip(f, ref)) / stride for ref in (a, b)]
        if len(observed) >= 4:
            row_distance = sum(abs(x-y) for x, y in zip(f, first_row)) / stride
            if row_distance < 10 and row_distance + 3 < min(distances):
                row_match = i / stride / 5
                break
        if min(distances) < max(10, separation * 0.43) and abs(distances[0]-distances[1]) > separation * 0.25:
            name = "film-a" if distances[0] < distances[1] else "film-b"
            if not observed or observed[-1] != name:
                observed.append(name)
                at = i / stride / 5
                if len(observed) == 1:
                    first_match = at
                elif len(observed) == 2:
                    second_match = at
    if observed[:4] != ["film-a", "film-b", "film-a", "film-b"]:
        raise ValueError(f"Frame samples failed the A → B → A → B check: {observed}")
    if row_match is None:
        raise ValueError("Recorded frames did not reach the first focused shelf after the carousel")
    # Give the viewer the first film, then keep the real switch/focus motion up to the shelf.
    start = max(first_match, second_match - 2.0)
    return start, row_match, observed


def trim_native_video(source, output, start, hold, native_pts):
    # A static native frame can remain on the display for several seconds.
    # Include the frame already visible at the cut, then retain each ensuing
    # presentation time exactly relative to that cut.
    preceding = max((ts for ts in native_pts if ts <= start), default=native_pts[0])
    retained = [t for t in native_pts if preceding - 0.00002 <= t <= hold]
    last_packet = len(retained) - 1
    following = next((t for t in native_pts if t > hold), hold + 0.1)
    frame_boundary = (hold + following) / 2
    # Write a real MP4 sample duration for the final 900ms exposure. No extra
    # picture is encoded. Disabling B-frames keeps packets in display order.
    duration_filter = f"setts=duration='if(eq(N,{last_packet}),0.9/TB,DURATION)'"
    filters = (f"trim=start={max(0, preceding-0.00002):.6f}:end={frame_boundary:.6f},"
               f"setpts=max(0\\,PTS-{start:.6f}/TB),scale=1920:1080:flags=lanczos")
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(source), "-an", "-vf", filters,
                    "-fps_mode", "passthrough", "-enc_time_base", "1:60000", "-c:v", "libx264", "-bf", "0",
                    "-bsf:v", duration_filter, "-pix_fmt", "yuv420p", "-preset", "fast", "-crf", "18", "-maxrate", "6M", "-bufsize", "10M",
                    "-movflags", "+faststart", str(output)], check=True)


def validate_recording(video, shots):
    stream, duration = video_info(video)
    if (stream["width"], stream["height"], stream["codec_name"]) != (1920, 1080, "h264"):
        raise ValueError("Expected a full-frame 1080p H.264 video")
    if not 3 <= duration <= 60 or video.stat().st_size >= 32 * 1024 * 1024:
        raise ValueError(f"Unexpected showcase duration or size: {duration}s / {video.stat().st_size} bytes")
    _, _, observed = navigation_segment(video, shots)
    return {**stream, "firstRowVisibleAfterCarousel": True, "durationSeconds": duration,
            "bytes": video.stat().st_size, "filmOrderInRecordedFrames": observed}


def record(out, mode):
    assets = sim.TVOS_DIR / "Tests" / "DiscoverShowcaseAssets"
    readme = assets / "README.md"
    credits = [readme] + [p for p in sorted(assets.glob("*.md")) if p != readme]
    (out / "film-credits.md").write_text("\n\n".join(p.read_text().strip() for p in credits) + "\n")
    dev, runtime, xcode = sim._select_developer_dir_and_tvos_runtime()
    env = {**os.environ, "DEVELOPER_DIR": dev}
    udid, device = create_device(runtime, env)
    prepare_tvos.generate_xcodeproj(discover_recorder=True)
    project = sim.TVOS_DIR / "RunnerProject" / "MarcoMovieTV.xcodeproj"
    schemes = project / "xcshareddata" / "xcschemes"
    scheme = schemes / f"DiscoverShowcase-{udid}.xcscheme"
    try:
        sim._run(["xcrun", "simctl", "boot", udid], env=env)
        sim._run(["xcrun", "simctl", "bootstatus", udid, "-b"], env=env)
        with tempfile.TemporaryDirectory(prefix="marco-discover-") as temp:
            work = Path(temp)
            sample = prepare_film_sample(work)
            capture = Capture(udid, env, out, work, mode)
            diagnostics = out / "diagnostics" / mode
            diagnostics.mkdir(parents=True, exist_ok=True)
            if mode == "surface":
                recorder = sim.TVOS_DIR / "Tests" / "DiscoverCapture" / "SimulatorSurfaceRecorder.m"
                sim._run(["xcrun", "clang", "-O2", "-fobjc-arc", "-fblocks", str(recorder),
                          "-framework", "Foundation", "-framework", "CoreFoundation", "-framework", "AVFoundation",
                          "-framework", "CoreVideo", "-framework", "CoreMedia", "-framework", "IOSurface",
                          "-o", str(work / "simcap")], env=env)
            nonce = secrets.token_hex(16)
            handler = partial(CaptureHandler, capture=capture, nonce=nonce)
            with HTTPServer(("127.0.0.1", 0), handler) as listener:
                host, port = listener.server_address
                endpoint = urlunsplit(("http", f"{host}:{port}", "/" + nonce, "", ""))
                tree = ET.parse(schemes / "MarcoMovieTV.xcscheme")
                action = tree.find("TestAction")
                action.set("shouldUseLaunchSchemeArgsEnv", "NO")
                action.set("systemAttachmentLifetime", "keepAlways")
                action.set("preferredScreenCaptureFormat", "screenRecording" if mode == "xctest" else "screenshots")
                variables = ET.SubElement(action, "EnvironmentVariables")
                ET.SubElement(variables, "EnvironmentVariable", key="MARCO_SHOWCASE_CAPTURE", value=endpoint, isEnabled="YES")
                if mode == "uikit":
                    ET.SubElement(variables, "EnvironmentVariable", key="MARCO_CAPTURE_UIKIT", value="1", isEnabled="YES")
                tree.write(scheme, encoding="utf-8", xml_declaration=True)
                threading.Thread(target=listener.serve_forever, daemon=True).start()
                try:
                    cmd = ["xcodebuild", "test", "-project", str(project), "-scheme", scheme.stem,
                           "-destination", "id=" + udid, "-parallel-testing-enabled", "NO",
                           "-resultBundlePath", str(work / "Discover.xcresult"),
                           "-only-testing:MarcoMovieTVRemoteTests/DiscoverCarouselTests",
                           "OTHER_SWIFT_FLAGS=$(inherited) -DMARCO_SHOWCASE_RECORDING",
                           "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO"]
                    with (out / "xcodebuild.log").open("w") as log:
                        test = subprocess.run(cmd, env=env, stdout=log, stderr=subprocess.STDOUT)
                finally:
                    listener.shutdown()
                    capture.stop()
            shutil.copyfile(out / "xcodebuild.log", diagnostics / "xcodebuild.log")
            exports = capture.export_attachments(work / "Discover.xcresult", diagnostics)
            acquisition = work / "display.mp4.json"
            if acquisition.is_file():
                shutil.copyfile(acquisition, diagnostics / "display-timestamps.json")
            if test.returncode:
                raise subprocess.CalledProcessError(test.returncode, cmd)
            if [e["action"] for e in capture.events] != ["start", "film-a", "film-b", "first-row", "stop", "detail"]:
                raise ValueError(f"Incomplete recording or stills: {capture.events}")
            video = out / "discover-remote.mp4"
            attempts = []
            for index, (capture_tool, source) in enumerate(capture.recording_inputs(exports, diagnostics)):
                attempt = {"captureTool": capture_tool, "file": source.name}
                attempts.append(attempt)
                try:
                    info, duration = video_info(source)
                    attempt.update(info)
                    if info["width"] < 1920 or info["width"] * 9 != info["height"] * 16:
                        raise ValueError(f"Native video is not full HD: {info}")
                    start, row, _ = navigation_segment(source, out)
                    native_pts = frame_timestamps(source)
                    hold = held_shelf_frame(source, native_pts, row, out, duration)
                    end = hold + 0.9
                    stamps = [t for t in native_pts if start <= t <= end]
                    attempt.update({"startSeconds": start, "endSeconds": end, "timestamps": stamps})
                    is_system_movie = capture_tool == "XCTest automatic screen recording"
                    source_cadence = cadence(stamps, native_vfr=is_system_movie)
                    motion = native_motion(source, native_pts, max(start, end - 4.3), end)
                    source_cadence["nativeMotionFrameTimesNearFirstRow"] = motion
                    trim_native_video(source, video, start, hold, native_pts)
                    proof = validate_recording(video, out)
                    final_pts = frame_timestamps(video)
                    final_hold = proof["durationSeconds"] - final_pts[-1]
                    if not 0.8 <= final_hold <= 1.1:
                        raise ValueError(f"Final focused shelf exposure is {final_hold:.3f}s")
                    proof["lastStableFocusPTS"] = final_pts[-1]
                    proof["finalScreenHoldSeconds"] = round(final_hold, 6)
                    proof["encodedFrameCount"] = len(final_pts)
                    proof["focusedShelfMotionFrameTimes"] = native_motion(video, final_pts, max(0, (end-start)-4.3), end-start)
                    proof.update(source_cadence)
                    proof["sourceTrimSeconds"] = [start, end]
                    break
                except (ValueError, KeyError, IndexError, OSError, subprocess.CalledProcessError) as error:
                    attempt["reason"] = str(error)
                    if not source.is_relative_to(diagnostics):
                        shutil.copyfile(source, diagnostics / f"candidate-{index}.mov")
                    print(f"{capture_tool} validation failed: {error}", flush=True)
                finally:
                    (diagnostics / "candidates.json").write_text(json.dumps(attempts, indent=2))
            else:
                raise RuntimeError("No verified live simulator recording")
            proof.update({"xcode": xcode, "runtime": runtime["name"], "device": device,
                          "commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=sim.REPO_ROOT, text=True).strip(),
                          "captureTool": capture_tool, "captureEvents": capture.events,
                          "originalFramebufferSizes": capture.dimensions, "playbackTarget": sample})
            (out / "capture.json").write_text(json.dumps(proof, ensure_ascii=False, indent=2) + "\n")
    finally:
        scheme.unlink(missing_ok=True)
        prepare_tvos.generate_xcodeproj()
        sim._run(["xcrun", "simctl", "shutdown", udid], env=env, check=False)
        sim._run(["xcrun", "simctl", "delete", udid], env=env, check=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--capture-mode", choices=("auto", "xctest", "surface", "uikit"), default="auto")
    args = parser.parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)
    modes = ("xctest", "surface") if args.capture_mode == "auto" else (args.capture_mode,)
    failures = []
    for mode in modes:
        try:
            record(args.output_dir, mode)
            break
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            failures.append(f"{mode}: {error}")
            print(f"Capture pass failed: {failures[-1]}", flush=True)
    else:
        raise SystemExit("\n".join(failures))
