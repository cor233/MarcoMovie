"""Resolve the Android TV compile SDK required by Media3 1.10, independently of other editions."""
from pathlib import Path
import hashlib
import io
import os
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SDK_URL = "https://dl.google.com/android/repository/platform-36_r02.zip"
ARCHIVE_SHA1 = "2c1a80dd4d9f7d0e6dd336ec603d9b5c55a6f576"
JAR_SHA256 = "d9eb9da824d9e247a352f570f01e1169e725b2954bca9e283a71786c59b59f9a"


def supports_api36(jar: Path) -> bool:
    if jar.is_file():
        with zipfile.ZipFile(jar) as sdk:
            return b"BAKLAVA" in sdk.read("android/os/Build$VERSION_CODES.class")
    return False


def prepare() -> Path:
    override = os.environ.get("MARCOMOVIE_TV_ANDROID_JAR")
    if override:
        jar = Path(override)
        if not supports_api36(jar):
            raise RuntimeError("MARCOMOVIE_TV_ANDROID_JAR must point to Android API 36 or newer")
        return jar
    shared = os.environ.get("MARCOMOVIE_ANDROID_JAR")
    if shared and supports_api36(Path(shared)):
        return Path(shared)
    for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(key):
            jar = Path(os.environ[key]) / "platforms/android-36/android.jar"
            if supports_api36(jar):
                return jar
    jar = ROOT / "tools/android-36/android.jar"
    if jar.is_file() and hashlib.sha256(jar.read_bytes()).hexdigest() == JAR_SHA256:
        return jar
    with urllib.request.urlopen(SDK_URL, timeout=120) as response:
        archive = response.read()
    if hashlib.sha1(archive).hexdigest() != ARCHIVE_SHA1:
        raise RuntimeError("Android 36 platform archive checksum mismatch")
    with zipfile.ZipFile(io.BytesIO(archive)) as sdk:
        library = sdk.read("android-36/android.jar")
    if hashlib.sha256(library).hexdigest() != JAR_SHA256:
        raise RuntimeError("Android 36 compile SDK checksum mismatch")
    jar.parent.mkdir(parents=True, exist_ok=True)
    temp = jar.with_suffix(f".{os.getpid()}.tmp")
    temp.write_bytes(library)
    temp.replace(jar)
    return jar


if __name__ == "__main__":
    print(prepare())
