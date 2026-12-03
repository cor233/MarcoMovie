#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Build a self-authored DEX/JNI fixture and five generated H.264 clips."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
TARGETS = {"armeabi-v7a": "armv7a-linux-androideabi", "arm64-v8a": "aarch64-linux-android",
           "x86_64": "x86_64-linux-android"}


def run(*args):
    subprocess.run(args, check=True)


def frame_hashes(clip):
    output = subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(clip), "-map", "0:v:0",
         "-frames:v", "12", "-pix_fmt", "yuv420p", "-f", "framehash", "-"], text=True, timeout=30
    )
    return [row.rsplit(",", 1)[-1].strip() for row in output.splitlines() if row and row[0] != "#"]


def build(root, ndk, sdk, platform, build_tools, origin):
    asset_path = urlsplit(origin)
    if asset_path.scheme not in {"http", "https"} or not asset_path.hostname or asset_path.query or asset_path.fragment:
        raise ValueError("--base-url must be the HTTP(S) directory reachable from both devices")
    compiler = ["javac"] if shutil.which("javac") else ["java", "com.sun.tools.javac.Main"]
    (toolchain,) = (ndk / "toolchains/llvm/prebuilt").iterdir()
    android = sdk / "platforms" / platform / "android.jar"
    d8 = sdk / "build-tools" / build_tools / "lib/d8.jar"
    root.mkdir(parents=True, exist_ok=True)
    jar = root / "fixture.jar"
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        classes = work / "classes"
        classes.mkdir()
        run(*compiler, "-source", "8", "-target", "8", "-encoding", "UTF-8", "-bootclasspath", android, "-d", classes,
            HERE / "compile-only/Spider.java", HERE.parents[2] / "android-mobile/tests/device/plugin/Init.java",
            HERE / "MarcoJniFixture.java")
        run("java", "-cp", d8, "com.android.tools.r8.D8", "--min-api", "21", "--lib", android,
            "--classpath", classes, "--output", work, *sorted((classes / "com/github/catvod/spider").glob("*.class")))
        with ZipFile(jar, "w") as archive:
            archive.write(work / "classes.dex", "classes.dex")
            for abi, target in TARGETS.items():
                library = work / "libmarco_fixture.so"
                run(toolchain / "bin/clang", "--target=" + target + "21", "-shared", "-fPIC", "-O2",
                    "-Wall", "-Werror", "-Wl,-z,max-page-size=16384", "-o", library, HERE / "marco_fixture.c")
                archive.write(library, f"lib/{abi}/{library.name}")
    declaration = f"{origin}/fixture.jar;md5;{hashlib.md5(jar.read_bytes()).hexdigest()}"
    config = {"sites": [{"type": 3, "key": "marco-jni-fixture", "name": "Marco JNI",
                         "api": "csp_MarcoJniFixture", "jar": declaration, "ext": {"mediaBase": origin}}]}
    (root / "config.json").write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n")
    for episode in range(1, 6):
        run("ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=12",
            "-vf", f"hue=h={episode * 42}", "-t", "45", "-c:v", "libx264", "-preset", "ultrafast",
            "-pix_fmt", "yuv420p", "-movflags", "+faststart", root / f"episode-{episode}.mp4")
    print("Generated DEX/JNI JAR, five 45-second H.264 clips and config.json in", root)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--sdk", type=Path, default=os.environ.get("ANDROID_HOME"), required=not os.environ.get("ANDROID_HOME"))
    parser.add_argument("--ndk", type=Path, default=os.environ.get("ANDROID_NDK_HOME"), required=not os.environ.get("ANDROID_NDK_HOME"))
    parser.add_argument("--platform", default="android-35")
    parser.add_argument("--build-tools", default="35.0.0")
    args = parser.parse_args()
    build(args.output, args.ndk, args.sdk, args.platform, args.build_tools, args.base_url.rstrip("/"))
