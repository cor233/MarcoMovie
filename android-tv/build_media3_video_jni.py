"""Build the TV's v7a video JNI adapters against its pinned libgav1 and libvpx engines."""

from io import BytesIO
from pathlib import Path
import hashlib
import os
import subprocess
import tarfile
import urllib.request

MODULE = Path(__file__).resolve().parent
SOURCE_NAME = "marco-decoder-sources.tar.xz"
SOURCE_URL = (
    "https://github.com/Pilipala9919/MarcoMovie/releases/download/"
    "decoders-1.5.1-armv7-v1/" + SOURCE_NAME
)
SOURCE_SHA256 = "b77e7958fa98a930a324517c9a93fdff04a328ebaedb1c288972f3e468d17dca"
ABI = "armeabi-v7a"
JNI_PREFIX = "libraries/decoder_"


def source_archive():
    cache = MODULE.parent / "tools/java-dependencies" / SOURCE_NAME
    cache.parent.mkdir(parents=True, exist_ok=True)
    if not cache.is_file():
        with urllib.request.urlopen(SOURCE_URL, timeout=90) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != SOURCE_SHA256:
            raise ValueError("TV decoder source digest mismatch")
        temp = cache.with_suffix(f".{os.getpid()}.tmp")
        temp.write_bytes(data)
        temp.replace(cache)
    if hashlib.sha256(cache.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise ValueError("TV decoder source digest mismatch")
    return cache


def copy_jni_inputs(cache, work):
    inputs = {
        "media-source.tar": (JNI_PREFIX + "vp9/src/main/jni/vpx_jni.cc",
                             JNI_PREFIX + "av1/src/main/jni/gav1_jni.cc",
                             JNI_PREFIX + "av1/src/main/jni/cpu_info.h"),
        "cpu_features-source.tar": ("include/", "ndk_compat/cpu-features.h"),
        "libvpx-source.tar": ("vpx/",),
        "libgav1-source.tar": ("src/gav1/",),
    }
    # Stream the outer archive once. Never extract archive paths, symlinks or build scripts.
    with tarfile.open(cache, "r|xz") as outer:
        for part in outer:
            if part.name not in inputs:
                continue
            tree = part.name.removesuffix("-source.tar")
            with tarfile.open(fileobj=BytesIO(outer.extractfile(part).read()), mode="r:") as inner:
                for entry in inner:
                    if not entry.isfile() or not entry.name.startswith(inputs[part.name]):
                        continue
                    if not entry.name.endswith((".h", "_jni.cc")):
                        continue
                    target = (work / tree / entry.name).resolve()
                    if not target.is_relative_to(work.resolve()):
                        raise ValueError("Decoder source leaves the build directory")
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(inner.extractfile(entry).read())


def adapt_private_handle(path, field):
    # The engine still allocates int buffer IDs. Media3 1.10 stores them in a Java long.
    source = path.read_text(encoding="utf-8")
    for old, new, count in [
        # The engine DSOs also export the legacy decoder JNI. Give the Java-facing adapters
        # distinct symbols so resolving a method can never fall through to the old int ABI.
        ("_##NAME(", "_##NAME##Media3(", 4 if path.name == "vpx_jni.cc" else 2),
        ('"decoderPrivate", "I"', '"decoderPrivate", "J"', 1),
        ("SetIntField(jOutputBuffer, " + field, "SetLongField(jOutputBuffer, " + field, 2),
        ("GetIntField(jOutputBuffer, " + field, "GetLongField(jOutputBuffer, " + field, 2),
    ]:
        if source.count(old) != count:
            raise ValueError(f"Unexpected {path.name} private handle accesses")
        source = source.replace(old, new)
    path.write_text(source, encoding="utf-8")


def build(ndk, packaged):
    work = MODULE / "build/media3-video-jni"
    work.mkdir(parents=True, exist_ok=True)
    copy_jni_inputs(source_archive(), work)
    compiler = ndk / "bin" / ("clang++.exe" if os.name == "nt" else "clang++")
    common = [str(compiler), "--target=armv7a-linux-androideabi23", "--sysroot=" + str(ndk / "sysroot"),
              "-std=c++17", "-fPIC", "-shared", "-O2", "-static-libstdc++",
              "-ffile-prefix-map=" + str(work.resolve()) + "=.",
              "-Wl,--no-undefined,-Bsymbolic,-z,max-page-size=16384", "-Wl,--strip-all"]
    result = {}
    for group, name, engine, field in [
        ("vp9", "vpx", "vpxV2", "decoderPrivateField"),
        ("av1", "gav1", "gav1", "context->decoder_private_field"),
    ]:
        engine_file = f"lib{engine}JNI.so"
        (work / engine_file).write_bytes(packaged[f"lib/{ABI}/{engine_file}"])
        source = work / "media" / (JNI_PREFIX + group) / "src/main/jni" / (name + "_jni.cc")
        adapt_private_handle(source, field)
        soname = f"libmarco_{name}_media3.so"
        out = work / soname
        includes = [work / "libvpx", work / "libgav1/src", work / "cpu_features/include",
                    work / "cpu_features/ndk_compat"]
        subprocess.run([*common, *["-I" + str(p) for p in includes], str(source),
                        "-L" + str(work), "-l:" + engine_file, "-llog", "-landroid", "-lz", "-lm",
                        "-Wl,-soname," + soname, "-o", str(out)], check=True)
        result[f"lib/{ABI}/{soname}"] = out.read_bytes()
    return result
