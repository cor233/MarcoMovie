"""Check typed TMDB gallery matches. Pass --live to verify two public Chinese logos end to end."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile

from android_compile_support import ROOT, SUFFIX, compile_real_android_sources, resolve_jdk_bin

with tempfile.TemporaryDirectory(prefix="tv-public-logo-") as tmp:
    work = Path(tmp)
    runtime = compile_real_android_sources(
        classes_dir=work / "classes",
        work_dir=work,
        test_sources=[ROOT / "android-tv/tests/TvPublicLogoGalleryChecks.java"],
    )
    subprocess.run(
        [str(resolve_jdk_bin() / ("java" + SUFFIX)), "-Dfile.encoding=UTF-8", "-cp",
         os.pathsep.join(map(str, runtime)), "com.pilipala.marcomovie.TvPublicLogoGalleryChecks",
         *sys.argv[1:]],
        cwd=ROOT, check=True,
    )
