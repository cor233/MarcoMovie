"""Validate the real Android package importer plus the shipped shared Python host.

This is a desktop JVM/Node integration test, not a JNI or Android-device test.
"""
import json
import os
import runpy
import sys
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
jdk = Path(os.environ.get('MARCOMOVIE_JDK') or os.environ['JAVA_HOME']) / 'bin'
node = os.environ.get('NODE', 'node')
src = root / 'android-tv/src/main/java/com/pilipala/marcomovie'
parser = root / 'android-tv/tests/lib/json-20240303.jar'
fixtures = root / 'scripts/fixtures'
with tempfile.TemporaryDirectory(prefix='python-package-native-') as temporary:
    work = Path(temporary)
    classes, imports = work / 'classes', work / 'imports'
    classes.mkdir()
    imports.mkdir()
    shim = work / 'android/util/Base64.java'
    shim.parent.mkdir(parents=True)
    shim.write_text('package android.util; public final class Base64 { public static final int DEFAULT=0; public static byte[] decode(String value,int flags){return java.util.Base64.getMimeDecoder().decode(value);} }', encoding='utf-8')
    subprocess.run([jdk / 'javac', '-encoding', 'UTF-8', '-source', '8', '-target', '8', '-Xlint:-options', '-cp', parser, '-d', classes,
                    root / 'shared/java/com/pilipala/source/Json.java',
                    root / 'shared/java/com/pilipala/source/Warehouse.java', src / 'Cms.java', src / 'LocalSourcePackage.java', src / 'RequestScope.java', src / 'LiveQualityPolicy.java', src / 'LiveCatalog.java', src / 'ProxyAddress.java',
                    root / 'android-tv/tests/PythonPackageChecks.java', shim], check=True)
    extracted = work / 'extracted.json'
    subprocess.run([jdk / 'java', '-Dfile.encoding=UTF-8', '-cp', str(classes) + os.pathsep + str(parser),
                    'com.pilipala.marcomovie.PythonPackageChecks', imports, fixtures / 'python_package_fixture.json', extracted], check=True)
    subprocess.run([node, '--jitless', root / 'android-tv/tests/python_package_bridge.cjs', extracted, fixtures / 'python_package_expected.json'], check=True)


# Native CPython imports must keep eager, relative and lazy helper modules per package.
sys.dont_write_bytecode = True
sys.path.insert(0, str(root / "android-tv/src/main/assets/python-native"))

with tempfile.TemporaryDirectory() as temp:
    import_root = Path(temp) / "source-packages"
    runner = runpy.run_path(str(root / "android-tv/src/main/assets/python-native/android_runner.py"))
    entry_points = []
    for title in ("first", "second"):
        package = import_root / title
        package.mkdir(parents=True)
        (package / "helper.py").write_text("from .more import NAME", encoding="utf-8")
        (package / "more.py").write_text(f"NAME = {title!r}", encoding="utf-8")
        entry = package / "main.py"
        entry.write_text(
            "import helper\n"
            "class Spider:\n"
            "    def homeContent(self):\n"
            "        from more import NAME\n"
            "        return helper.NAME + '/' + NAME\n",
            encoding="utf-8",
        )
        entry_points.append((title, entry))
    for title, entry in entry_points + entry_points[::-1]:
        result = json.loads(runner["call_spider"](title, str(entry), "", "", "homeContent", "[]"))
        if not result.get("ok") or result.get("data") != f"{title}/{title}":
            raise AssertionError(result)
    print("PASS native CPython keeps eager, relative and lazy same-name helpers isolated across two packages")
