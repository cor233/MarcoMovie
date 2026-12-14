"""Build the isolated TV seek probe from the production classes without installing anything."""
import os
import sys
import shutil
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from android_build_common import ANDROID, JDK, SDK, exe, run, resolve_signing_key

module = ROOT / "android-tv"
lab = ROOT / "dist/tv-preview-lab"
out = lab / "seek-media-probe"
out.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=out) as tmp:
    work=Path(tmp)
    (work/"classes").mkdir()
    (work/"dex").mkdir()
    assets=work/"assets"
    assets.mkdir()
    media=lab/"long"
    for name in ["ridge.mp4","ridge.m3u8",*(f"ridge-{n:02d}.ts" for n in range(16))]:
        shutil.copyfile(media/name,assets/name)
    manifest=work/"AndroidManifest.xml"
    manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.pilipala.marcomovie.seekfixture"><uses-sdk android:minSdkVersion="23" android:targetSdkVersion="28"/><application android:label="Marco Movie 快进验收" /><instrumentation android:name="com.pilipala.marcomovie.SeekMediaFixtureProbe" android:targetPackage="com.pilipala.marcomovie"/></manifest>',encoding="utf8")
    classes=module/"build/classes.jar"
    run(exe(SDK,"aapt2"),"link","-o",work/"resources.apk","--manifest",manifest,"-I",ANDROID,"-A",assets)
    run(exe(JDK/"bin","javac"),"-encoding","UTF-8","-source","8","-target","8","-classpath",os.pathsep.join([str(ANDROID),str(classes)]),"-d",work/"classes",module/"tests/device/SeekMediaFixtureProbe.java")
    run(exe(JDK/"bin","jar"),"cf",work/"probe.jar","-C",work/"classes",".")
    run(exe(JDK/"bin","java"),"-cp",SDK/"lib/d8.jar","com.android.tools.r8.D8","--min-api","23","--lib",ANDROID,"--classpath",classes,"--output",work/"dex",work/"probe.jar")
    with zipfile.ZipFile(work/"resources.apk") as src,zipfile.ZipFile(work/"unsigned.apk","w",zipfile.ZIP_DEFLATED) as dest:
        for item in src.infolist(): dest.writestr(item,src.read(item.filename))
        for dex in (work/"dex").glob("*.dex"):dest.write(dex,dex.name)
    run(exe(SDK,"zipalign"),"-f","4",work/"unsigned.apk",work/"aligned.apk")
    key = resolve_signing_key(module, fallback_dirs=[Path(os.environ.get("MARCOMOVIE_PROBE_KEY_MODULE",module))],auto_generate=False)
    apk=out/"MarcoMovie-TV-seek-fixture.apk"
    run(exe(JDK/"bin","java"),"-jar",SDK/"lib/apksigner.jar","sign","--ks",key,"--ks-key-alias","marcomovie","--ks-pass","env:MARCOMOVIE_KEY_PASSWORD","--out",apk,work/"aligned.apk")
    run(exe(JDK/"bin","java"),"-jar",SDK/"lib/apksigner.jar","verify","--print-certs",apk)
    print(apk)
