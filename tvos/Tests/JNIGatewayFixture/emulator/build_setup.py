#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Package test-only instrumentation using the same development key as the repository's phone fixture."""
from pathlib import Path
import sys
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path.insert(0, str(ROOT / "scripts"))
import build_api23_probes as probes
from android_build_common import ANDROID, JDK, SDK, exe, run


def main():
    module = ROOT / "android-mobile"
    out = module / "build/phone-source-probe/gateway-setup"
    out.mkdir(parents=True, exist_ok=True)
    manifest = out / "AndroidManifest.xml"
    manifest.write_text(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.pilipala.marcomovie.gatewaytest">'
        '<uses-sdk android:minSdkVersion="23" android:targetSdkVersion="28"/><application/>'
        '<instrumentation android:name="com.pilipala.marcomovie.test.GatewaySetup" '
        'android:targetPackage="com.pilipala.marcomovie"/></manifest>'
    )
    run(exe(SDK, "aapt2"), "link", "-o", out / "setup-res.apk", "--manifest", manifest, "-I", ANDROID)
    run(exe(JDK / "bin", "javac"), "-source", "8", "-target", "8", "-bootclasspath", ANDROID,
        "-d", out, HERE / "GatewaySetup.java")
    run(exe(JDK / "bin", "java"), "-cp", SDK / "lib/d8.jar", "com.android.tools.r8.D8",
        "--min-api", "23", "--lib", ANDROID, "--output", out, out / "com/pilipala/marcomovie/test/GatewaySetup.class")
    with ZipFile(out / "setup-res.apk", "a") as apk:
        apk.write(out / "classes.dex", "classes.dex")
    probes.OUT = out
    probes.sign(out / "setup-res.apk", "setup", module)


if __name__ == "__main__":
    main()
