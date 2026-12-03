"""Build the dual-ABI CatVod fixture and two original H.264 test clips (Linux)."""
# SPDX-License-Identifier: GPL-3.0-only
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
TARGETS = {"arm64-v8a": "aarch64-linux-android", "armeabi-v7a": "armv7a-linux-androideabi"}
CLASS = Path("com/github/catvod/spider/HarmonyProbe.class")


def run(*args):
    subprocess.run(args, check=True)


def build(args):
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    llvm = args.ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin"
    with tempfile.TemporaryDirectory() as tmp:
        temp = Path(tmp)
        # The Android host supplies this base class. Never package it in the plugin.
        stub = temp / "Spider.java"
        stub.write_text("package com.github.catvod.crawler; public class Spider {}", encoding="utf-8")
        run("javac", "--release", "8", "-cp", args.android_jar, "-d", temp, stub, HERE / "HarmonyProbe.java")
        run("java", "-cp", args.d8_jar, "com.android.tools.r8.D8", "--min-api", "21",
            "--lib", args.android_jar, "--classpath", temp, "--output", temp, temp / CLASS)
        jar = out / "harmony-probe.jar"
        with zipfile.ZipFile(jar, "w", compression=zipfile.ZIP_DEFLATED) as package:
            package.write(temp / "classes.dex", "classes.dex")
            for abi, target in TARGETS.items():
                lib = temp / "libharmony_probe.so"
                run(llvm / (target + "21-clang"), "-O2", "-fPIC", "-shared",
                    "-Wl,-soname,libharmony_probe.so", "-Wl,-z,max-page-size=16384",
                    "-o", lib, HERE / "probe.c")
                package.write(lib, "lib/" + abi + "/" + lib.name)
        captions = temp / "captions.srt"
        captions.write_text("1\n00:00:00,000 --> 00:00:11,999\nHarmony track test\n", encoding="utf-8")
        for name, source in [("bars", "smptebars=size"), ("red", "color=c=red:size")]:
            run("ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                "-f", "lavfi", "-i", source + "=640x360:rate=25",
                "-f", "lavfi", "-i", "sine=frequency=440",
                "-f", "lavfi", "-i", "sine=frequency=880", "-i", captions,
                "-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3:s",
                "-t", "12", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-b:a", "48k", "-metadata:s:a:0", "language=eng",
                "-metadata:s:a:1", "language=zho", "-c:s", "mov_text",
                "-movflags", "+faststart", out / (name + ".mp4"))
    root = args.base_url.rstrip("/")
    checksum = hashlib.md5(jar.read_bytes()).hexdigest()  # CatVod declaration format
    site = {"key": "harmony-jni-probe", "name": "Harmony JNI", "type": 3,
            "api": "csp_HarmonyProbe", "jar": f"{root}/{jar.name};md5;{checksum}", "ext": root}
    (out / "subscription.json").write_text(json.dumps({"sites": [site]}, indent=2), encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("out", "android-jar", "d8-jar", "ndk"):
        parser.add_argument("--" + flag, type=Path, required=True)
    parser.add_argument("--base-url", required=True, help="Fixture directory URL reachable by both devices")
    build(parser.parse_args())
