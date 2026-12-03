"""Pure JVM loopback HTTP and nav-visibility checks for TvRemoteConfigServer."""

from pathlib import Path
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from android_compile_support import SUFFIX, compile_real_android_sources, resolve_jdk_bin

ROOT = Path(__file__).resolve().parents[2]
JDK = resolve_jdk_bin()


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="tv-remote-config-") as tmp:
        work_dir = Path(tmp)
        classes_dir = work_dir / "classes"
        runtime_cp = compile_real_android_sources(
            classes_dir=classes_dir,
            work_dir=work_dir,
            test_sources=[ROOT / "android-tv/tests/TvRemoteConfigChecks.java"],
        )
        run_cp = os.pathsep.join([str(p) for p in runtime_cp])
        res = subprocess.run(
            [
                str(JDK / ("java" + SUFFIX)),
                "-Dfile.encoding=UTF-8",
                "-cp",
                run_cp,
                "com.pilipala.marcomovie.TvRemoteConfigChecks",
            ],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        if res.returncode != 0:
            if res.stdout:
                print(res.stdout.strip())
            if res.stderr:
                print(res.stderr.strip(), file=sys.stderr)
            return res.returncode
        print(res.stdout.strip())
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
