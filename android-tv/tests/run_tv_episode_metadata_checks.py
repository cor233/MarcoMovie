"""Run structured-source, TMDB season matching and Emby metadata checks on real TV sources."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile

from android_compile_support import ROOT, SUFFIX, compile_real_android_sources, resolve_jdk_bin

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    runtime = compile_real_android_sources(
        classes_dir=work / "classes",
        work_dir=work,
        test_sources=[ROOT / "android-tv/tests/TvEpisodeMetadataChecks.java"],
    )
    subprocess.run(
        [str(resolve_jdk_bin() / ("java" + SUFFIX)), "-Dfile.encoding=UTF-8", "-cp",
         os.pathsep.join(map(str, runtime)), "com.pilipala.marcomovie.TvEpisodeMetadataChecks", *sys.argv[1:]],
        cwd=ROOT,
        check=True,
    )
    for mode in ("--seed", "--recall"):
        subprocess.run(
            [str(resolve_jdk_bin() / ("java" + SUFFIX)), "-Dfile.encoding=UTF-8", "-cp",
             os.pathsep.join(map(str, runtime)), "com.pilipala.marcomovie.TvEpisodeMetadataChecks",
             mode, str(work)], cwd=ROOT, check=True)
    print("Public TV episode metadata survives a fresh JVM and a facts-only response.")
