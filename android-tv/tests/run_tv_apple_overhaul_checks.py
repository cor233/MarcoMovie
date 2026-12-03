"""Offline JVM checks for Apple TV quality overhaul, glass tiers, focus tick WAV, and guide policy."""

from pathlib import Path
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from android_compile_support import SUFFIX, compile_real_android_sources, resolve_jdk_bin

ROOT = Path(__file__).resolve().parents[2]
JDK = resolve_jdk_bin()

with tempfile.TemporaryDirectory(prefix="tv-apple-overhaul-") as tmp:
    work_dir = Path(tmp)
    classes_dir = work_dir / "classes"
    cp = compile_real_android_sources(
        classes_dir,
        work_dir,
        [ROOT / "android-tv/tests/TvAppleOverhaulChecks.java"],
    )
    subprocess.run(
        [
            str(JDK / ("java" + SUFFIX)),
            "-Dfile.encoding=UTF-8",
            "-cp",
            os.pathsep.join(map(str, cp)),
            "com.pilipala.marcomovie.TvAppleOverhaulChecks",
        ],
        check=True,
        cwd=ROOT,
    )
