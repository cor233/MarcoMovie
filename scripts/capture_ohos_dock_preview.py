#!/usr/bin/env python3
"""Capture the SDK ArkUI Previewer's own frames and input events (macOS/Linux)."""
import argparse
import base64
import asyncio
from contextlib import suppress
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import platform
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time

from PIL import Image, ImageChops
from websockets.asyncio.client import connect
from websockets.exceptions import WebSocketException


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def available_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def previewer_path(tools):
    preview = tools / "sdk/default/openharmony/previewer"
    for name in (preview / "common/bin/Previewer", *preview.rglob("Previewer")):
        if name.is_file() and os.access(name, os.X_OK):
            return name
    raise FileNotFoundError(f"No executable Previewer in {preview}")


async def start_debug_ability(port, proc, trace):
    """Release the SDK's debug-on-launch wait through its local Ark inspector."""
    deadline = time.monotonic() + 35
    while proc.returncode is None and time.monotonic() < deadline:
        try:
            ws = await connect(f"ws://127.0.0.1:{port}/", proxy=None, compression=None,
                               open_timeout=2, ping_interval=None, max_size=8 * 1024 * 1024)
            break
        except (OSError, TimeoutError, WebSocketException):
            await asyncio.sleep(.1)
    else:
        trace.append({"error": "Ark inspector did not accept a local connection"})
        return

    async with ws:
        next_id = 0

        async def send(method):
            nonlocal next_id
            next_id += 1
            request = {"id": next_id, "method": method, "params": {}}
            await ws.send(json.dumps(request))
            trace.append({"sent": request})

        for method in ("Runtime.enable", "Debugger.enable", "Runtime.runIfWaitingForDebugger"):
            await send(method)
        async for packet in ws:
            message = json.loads(packet)
            if "id" in message:
                trace.append({"received": message})
            elif message.get("method") == "Debugger.paused":
                trace.append({"paused": message.get("params", {}).get("reason")})
                await send("Debugger.resume")


class ComponentSnapshots:
    """Receive PNG bytes produced by ArkUI ComponentSnapshot, never reconstructed UI."""
    def __init__(self, directory):
        self.directory = directory
        self.pending = {}
        self.selections = {}

    def feed(self, line):
        begin = re.search(r"MARCO_SNAP_BEGIN (\d+) ([0-3]) (\d+) (\d+) (\d+) (\d+)", line)
        if begin:
            ident, tab, width, height, length, count = map(int, begin.groups())
            if 0 < length <= 3_000_000 and 0 < count <= 12_000:
                self.pending[ident] = (tab, width, height, length, count, {})
            return
        part = re.search(r"MARCO_SNAP_PART (\d+) (\d+) ([A-Za-z0-9+/=]+)", line)
        if part and int(part[1]) in self.pending:
            state = self.pending[int(part[1])]
            if int(part[2]) < state[4]:
                state[5][int(part[2])] = part[3]
            return
        end = re.search(r"MARCO_SNAP_END (\d+) (\d+) (\d+)", line)
        if not end or int(end[1]) not in self.pending:
            return
        tab, width, height, length, count, parts = self.pending.pop(int(end[1]))
        if (count, length) != (int(end[2]), int(end[3])) or len(parts) != count:
            return
        content = base64.b64decode("".join(parts[i] for i in range(count)), validate=True)
        if len(content) != length:
            return
        with Image.open(io.BytesIO(content)) as png:
            if png.format != "PNG" or png.size != (width, height):
                return
            png.verify()
        path = self.directory / f"native-component-{tab}-{end[1]}.png"
        path.write_bytes(content)
        self.selections[tab] = path


async def capture(workspace, tools, directory, device, width, height, mode):
    previewer = previewer_path(tools)
    directory.mkdir(parents=True, exist_ok=False)
    frame_dir = directory / "frames"
    frame_dir.mkdir()
    started = time.monotonic()
    received = []
    events = []
    native_actions = []
    materials = []
    debugger_trace = []
    selected_in_tree = set()
    snapshots = ComponentSnapshots(directory)
    state = {"command": None, "branch": None, "error": None}
    sdk = tools / "sdk/default"
    intermediate = workspace / "entry/build/default/intermediates"
    compiled = intermediate / "loader_out/default/ets"
    abc = (compiled / "modules.abc").read_bytes()
    port = available_port()
    ident = "marco" + secrets.token_hex(5)
    sid = secrets.token_hex(12)
    pipe_path = Path("/tmp") / f"{ident}_commandPipe"
    report = {
        "launchMode": mode, "device": device, "viewportPixels": [width, height], "dpi": 160,
        "source": "Official HarmonyOS SDK ArkUI Previewer, isolated native component host",
        "host": platform.platform(), "sdkVersion": (tools / "version.txt").read_text(),
        "modulesAbcSha256": sha256(abc).hexdigest(),
    }

    async def commands(reader, writer):
        state["command"] = writer
        try:
            while True:
                message = json.loads((await reader.readuntil(b"\0"))[:-1])
                events.append({"seconds": time.monotonic() - started, "fromPreviewer": message})
                if message.get("command") == "inspector":
                    tree = message.get("result", "")
                    selected_in_tree.update(
                        int(index) for index in re.findall(r"marco-preview-selection-([0-3])", str(tree))
                    )
                    for key in ("marco-native-dock-tabs", "marco-native-dock-solid"):
                        if key in str(tree):
                            state["branch"] = key
        except (asyncio.IncompleteReadError, ConnectionError):
            pass
        finally:
            writer.close()

    async def log_output(proc):
        size = 0
        carry = ""
        crash_bytes = bytearray()
        with (directory / "previewer.log").open("wb") as output:
            while chunk := await proc.stdout.read(16384):
                if size < 2_000_000:
                    output.write(chunk[:2_000_000 - size])
                size += len(chunk)
                text = carry + chunk.decode(errors="replace")
                lines = text.split("\n")
                carry = lines.pop()
                for line in lines:
                    snapshots.feed(line)
                    for kind, index in re.findall(r"MARCO_DOCK_ACTION\s+(select|longPress)\s+(\d+)", line):
                        if (kind, int(index)) not in native_actions:
                            native_actions.append((kind, int(index)))
                    materials.extend(re.findall(r"MARCO_DOCK_MATERIAL\s+(true|false|unavailable)", line))
                    # Darwin appends stack-frame index zero without a newline.
                    signal = re.search(r"\[JsEngine Crash\]Error: signal\s*:\s*(0x[0-9a-fA-F]+?)(?:0\s+Previewer\s|(?=/|\s|$))", line)
                    if signal:
                        state["error"] = f"SDK Previewer raised signal {signal[1]}"
                    if state["error"] and len(crash_bytes) < 32000:
                        crash_bytes.extend((line + "\n").encode())
        if crash_bytes:
            (directory / "native-crash-stack.txt").write_bytes(crash_bytes)

    async def frame_stream(proc):
        deadline = time.monotonic() + 35
        ws = None
        while time.monotonic() < deadline and proc.returncode is None:
            try:
                ws = await connect(
                    f"ws://127.0.0.1:{port}/{sid}", subprotocols=["ws"],
                    max_size=16 * 1024 * 1024, open_timeout=2, proxy=None,
                )
                break
            except (OSError, TimeoutError):
                await asyncio.sleep(.1)
        if ws is None:
            return
        async with ws:
            async for packet in ws:
                # Rich Previewer full refresh is a binary header followed by JPEG.
                if not isinstance(packet, bytes) or len(packet) < 40:
                    continue
                start = packet.find(b"\xff\xd8", 0, 128)
                if start == -1:
                    raise ValueError(f"Unexpected SDK frame header {packet[:40].hex()}")
                jpeg = packet[start:]
                with Image.open(io.BytesIO(jpeg)) as image:
                    if image.format != "JPEG" or image.size != (width, height):
                        raise ValueError(f"Unexpected SDK frame dimensions {image.size}")
                    image.verify()
                filename = f"{len(received):05d}.jpg"
                (frame_dir / filename).write_bytes(jpeg)
                received.append({"seconds": time.monotonic() - started, "file": filename})

    def snapshot(name, index):
        if state["componentOnly"]:
            path = directory / f"{name}.png"
            shutil.copyfile(snapshots.selections[index], path)
            return path
        source = frame_dir / received[-1]["file"]
        shutil.copyfile(source, directory / f"{name}.jpg")
        with Image.open(source) as original:
            original.save(directory / f"{name}.png")
        return source

    async def wait_for(predicate, description, timeout=20):
        stop = time.monotonic() + timeout
        while not predicate():
            if state["error"] or proc.returncode is not None:
                raise RuntimeError(state["error"] or f"Previewer exited {proc.returncode}")
            if stream.done():
                stream.result()
                raise RuntimeError(f"Previewer image stream closed before {description}")
            if time.monotonic() >= stop:
                raise TimeoutError(f"Timed out waiting for {description}")
            await asyncio.sleep(.08)

    async def mouse(command, x, y):
        message = {"version": "1.0.1", "type": "action", "command": command,
                   "args": {"x": round(x), "y": round(y)}}
        events.append({"seconds": time.monotonic() - started, "sentToPreviewer": message})
        state["command"].write(json.dumps(message).encode() + b"\0")
        await state["command"].drain()

    async def inspect_tree():
        request = {"version": "1.0.1", "command": "inspector", "type": "get", "args": {}}
        events.append({"seconds": time.monotonic() - started, "sentToPreviewer": request})
        state["command"].write(json.dumps(request).encode() + b"\0")
        await state["command"].drain()

    server = await asyncio.start_unix_server(commands, str(pipe_path), limit=8 * 1024 * 1024)
    with tempfile.TemporaryDirectory(prefix="marco-preview-libs-") as libdir:
        env = os.environ.copy()
        if platform.system() == "Linux":
            # Some Linux SDK distributions omit the compatibility soname for zlib.
            system_zlib = Path("/lib/x86_64-linux-gnu/libz.so.1")
            if system_zlib.is_file():
                (Path(libdir) / "libshared_libz.so").symlink_to(system_zlib)
            env["LD_LIBRARY_PATH"] = os.pathsep.join(
                [libdir, str(previewer.parent), str(sdk / "hms/toolchains/lib"), env.get("LD_LIBRARY_PATH", "")]
            )
        hms = sdk / "hms/previewer"
        if not (hms / "apiMock/jsMockHmos.abc").is_file():
            raise FileNotFoundError(f"HMS Previewer module missing in {hms}")
        args = [
            str(previewer), "-j", str(compiled), "-arp", str(intermediate / "res/default"),
            "-ljPath", str(intermediate / "loader/default/loader.json"), "-hsp", str(hms),
            "-s", ident, "-sid", sid, "-lws", str(port), "-n", "entry", "-url", "pages/Index",
            "-pm", "Stage", "-pages", "main_pages", "-av", "ACE_2_0", "-device", device,
            "-or", str(width), str(height), "-cr", str(width), str(height), "-sd", "160",
            "-o", "portrait" if width < height else "landscape", "-cm", "dark", "-l", "zh_CN",
            "-shape", "rect", "-refresh", "full", "-cpm", "false",
        ]
        debug_port = available_port() if mode == "ability" else None
        if debug_port is not None:
            args.extend(["-d", "-p", str(debug_port), "-abp", "ets/entryability/EntryAbility.abc",
                         "-abn", "EntryAbility", "-ilt", "true"])
        proc = await asyncio.create_subprocess_exec(
            *args, cwd=previewer.parent, env=env, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
        )
        logger = asyncio.create_task(log_output(proc))
        stream = asyncio.create_task(frame_stream(proc))
        debugger = (asyncio.create_task(start_debug_ability(debug_port, proc, debugger_trace))
                    if debug_port is not None else None)
        try:
            await wait_for(lambda: (received or 0 in snapshots.selections) and state["command"],
                           "native window frame or verified component PNG", 40)
            state["componentOnly"] = not bool(received)
            report["imageSource"] = "ArkUI ComponentSnapshot" if state["componentOnly"] else "SDK window image stream"
            if not state["componentOnly"]:
                await asyncio.sleep(.7)
            await inspect_tree()
            previous = snapshot("home", 0)
            dock_width = 284 if width < 600 else 332
            region = (int((width - dock_width) / 2), height - 64,
                      int((width + dock_width) / 2), height - 8)
            report["selections"] = []
            for index, name in ((2, "library"), (1, "live")):
                count = len(received)
                x = (width - dock_width) / 2 + (index + .5) * dock_width / 4
                await mouse("MousePress", x, height - 36)
                await asyncio.sleep(.12)
                await mouse("MouseRelease", x, height - 36)
                await wait_for(
                    lambda: index in snapshots.selections if state["componentOnly"] else len(received) > count,
                    f"native frame or component response on tab {index}",
                )
                await asyncio.sleep(.35 if state["componentOnly"] else .8)
                selected = snapshot(name, index)
                with Image.open(previous) as first, Image.open(selected) as last:
                    first = first.convert("RGB")
                    last = last.convert("RGB")
                    if not state["componentOnly"]:
                        first, last = first.crop(region), last.crop(region)
                    different = ImageChops.difference(first, last).getbbox()
                    if not different:
                        raise RuntimeError(f"Input on tab {index} produced no visible change in the Dock")
                await inspect_tree()
                await wait_for(
                    lambda: ("select", index) in native_actions or index in selected_in_tree,
                    f"ArkTS callback for tab {index} or its resulting state in the native inspector",
                )
                report["selections"].append({"tab": index, "changedDockPixelsBoundingBox": different})
                previous = selected
            await asyncio.sleep(.3)
            report["status"] = "passed"
        except Exception as error:
            report["status"] = "failed"
            report["failure"] = str(error)
            raise
        finally:
            if state["error"] and proc.returncode is None:
                # Allow the SDK symbolizer to finish its first diagnostic stack.
                await asyncio.sleep(1)
            if proc.returncode is None:
                with suppress(ProcessLookupError):
                    proc.kill()
            stream.cancel()
            with suppress(Exception, asyncio.CancelledError):
                await stream
            if debugger is not None:
                debugger.cancel()
                try:
                    await debugger
                except asyncio.CancelledError:
                    pass
                except Exception as error:
                    debugger_trace.append({"error": str(error)})
                write_json(directory / "ark-inspector.json", debugger_trace)
            await logger
            await proc.wait()
            server.close()
            await server.wait_closed()
            pipe_path.unlink(missing_ok=True)
            report.update({
                "inspectedNativeControl": state["branch"] or "unknown",
                "componentSnapshotTabs": sorted(snapshots.selections),
                "reportedMaterialCapability": list(dict.fromkeys(materials)),
                "componentCallbacks": native_actions, "inspectedSelections": sorted(selected_in_tree),
                "framesReceived": len(received),
            })
            write_json(directory / "report.json", report)
            write_json(directory / "frames.json", received)
            write_json(directory / "events.json", events)
    if len(received) > 1 and shutil.which("ffmpeg"):
        manifest = directory / "timeline.ffconcat"
        lines = ["ffconcat version 1.0"]
        for index, entry in enumerate(received):
            lines.append(f"file 'frames/{entry['file']}'")
            if index + 1 < len(received):
                duration = received[index + 1]["seconds"] - entry["seconds"]
                lines.append(f"duration {max(.001, duration):.6f}")
        manifest.write_text("\n".join(lines) + "\n")
        subprocess.run([
            "ffmpeg", "-loglevel", "error", "-nostdin", "-y", "-f", "concat", "-safe", "0",
            "-i", str(manifest), "-fps_mode", "vfr", "-an", "-c:v", "libx264",
            "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(directory / "preview.mp4"),
        ], check=True)


async def run(args):
    failures = []
    out = args.out.resolve()
    for device, width, height in (("phone", 390, 844), ("tablet", 1100, 760)):
        modes = [("page", args.workspace)]
        if platform.system() == "Darwin":
            modes = [("ability", args.workspace), *modes]
        if args.plain_workspace:
            modes.append(("page", args.plain_workspace))
        attempts = []
        for mode, workspace in modes:
            variant = "plain" if workspace == args.plain_workspace else "film"
            path = out / device / f"{variant}-{mode}"
            try:
                await capture(workspace.resolve(), args.tools.resolve(), path, device, width, height, mode)
                attempts.append({"mode": mode, "host": variant, "status": "passed", "directory": path.name})
                break
            except Exception as error:
                print(f"{device} {variant}-{mode}: {error}", flush=True)
                attempts.append({"mode": mode, "host": variant, "status": "failed", "error": str(error)})
        write_json(out / device / "attempts.json", attempts)
        if attempts[-1]["status"] != "passed":
            failures.append(device)
    if failures:
        raise SystemExit("No verified native Dock interaction on: " + ", ".join(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tools", type=Path, required=True, help="SDK command-line-tools directory")
    parser.add_argument("--workspace", type=Path, required=True, help="Built build_ohos_dock_preview.py workspace")
    parser.add_argument("--plain-workspace", type=Path, help="Native component-only preview host for retry")
    parser.add_argument("--out", type=Path, required=True, help="Fresh directory for raw Previewer evidence")
    asyncio.run(run(parser.parse_args()))
