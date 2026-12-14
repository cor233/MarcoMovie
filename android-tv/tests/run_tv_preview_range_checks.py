"""Run the TV timeline preview's progressive-media and WebVTT image-track regressions."""
from pathlib import Path
import subprocess
import tempfile

from android_compile_support import SUFFIX, resolve_jdk_bin

ROOT = Path(__file__).resolve().parents[2]
JDK = resolve_jdk_bin()
SOURCE = ROOT / "android-tv/src/main/java/com/pilipala/marcomovie"
TEST = ROOT / "android-tv/tests/TvPreviewRangeChecks.java"

with tempfile.TemporaryDirectory(prefix="tv-preview-range-") as out:
    subprocess.run([JDK / ("javac" + SUFFIX), "-encoding", "UTF-8", "-d", out, SOURCE / "TvPreviewRangeFile.java",
                    SOURCE / "TvSeekStoryboard.java", SOURCE / "TvPreviewHlsIndex.java",
                    SOURCE / "TvSeekPreviewGeometry.java", TEST], check=True)
    subprocess.run([JDK / ("java" + SUFFIX), "-cp", out, "com.pilipala.marcomovie.TvPreviewRangeChecks"], check=True)
