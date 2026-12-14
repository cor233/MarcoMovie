from pathlib import Path
import os, subprocess, sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(ROOT / 'scripts'))
from android_compile_support import ensure_android_jar, ensure_all_android_dep_jars
from java_dependencies import ensure_json_jar

jar = ensure_json_jar()
deps = [jar, ensure_android_jar(), *ensure_all_android_dep_jars(ROOT / 'android-tv/build/test-dep-classes')]

JDK = Path(os.environ.get('MARCOMOVIE_JDK', os.environ.get('JAVA_HOME', 'missing-jdk')))
folder = ROOT / 'android-tv/build/compat-check'
folder.mkdir(exist_ok=True, parents=True)
sources = [
    ROOT / 'android-tv/src/main/java/com/pilipala/marcomovie' / name
    for name in [
        'AppLog.java',
        'Cms.java',
        'RequestScope.java',
        'ProxyAddress.java',
        'MediaOptions.java',
        'DanmakuData.java',
        'PhoneticSearchIndex.java',
        'WatchHistory.java',
        'HomeKeyTracker.java',
    ]
]
subprocess.run(
    [
        str(JDK / 'bin' / ('javac.exe' if os.name == 'nt' else 'javac')),
        '-encoding',
        'UTF-8',
        '-cp',
        str(jar),
        '-d',
        str(folder),
        str(ROOT / 'shared/java/com/pilipala/source/Json.java'),
        str(ROOT / 'shared/java/com/pilipala/source/Warehouse.java'),
        *map(str, sources),
        str(ROOT / 'android-tv/tests/CompatChecks.java'),
    ],
    check=True,
)
result = subprocess.run(
    [
        str(JDK / 'bin' / ('java.exe' if os.name == 'nt' else 'java')),
        '-Dfile.encoding=UTF-8',
        '-Dmarco.compat.classpath=' + os.pathsep.join(map(str, deps)),
        '-cp',
        str(folder) + os.pathsep + str(jar),
        'com.pilipala.marcomovie.CompatChecks',
        str(ROOT),
    ],
    capture_output=True,
    text=True,
    encoding='utf8',
)
print(result.stdout)
if result.returncode:
    print(result.stderr, file=sys.stderr)
    result.check_returncode()
(ROOT / 'android-tv/tests/compat-results.txt').write_text(result.stdout, encoding='utf8')
