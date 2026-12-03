#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Drive the installed companion over its real gateway on a clean CI emulator."""
import argparse
import json
from pathlib import Path
import secrets
import subprocess
import sys
import threading
import time
from urllib.error import URLError
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from serve_fixture import server
from verify_gateway import verify


def adb(*args):
    return subprocess.check_output(["adb", *args], text=True, timeout=120).strip()


def main(fixture, evidence):
    if adb("shell", "getprop", "ro.kernel.qemu") != "1" or adb("shell", "getprop", "ro.product.cpu.abi") != "x86_64":
        raise RuntimeError("This setup requires a fresh x86_64 Android emulator")
    app = "com.pilipala.marcomovie"
    if "package:" + app in adb("shell", "pm", "list", "packages", app).splitlines():
        raise RuntimeError("Use a fresh AVD without a Marco Movie installation")
    build = HERE.parents[3] / "android-mobile/build/phone-source-probe"
    adb("install", "--no-incremental", str(build / "fixture.apk"))
    adb("install", "--no-incremental", str(build / "gateway-setup/setup.apk"))
    token = secrets.token_hex(16)
    setup = adb("shell", "am", "instrument", "-w", "-e", "token", token,
                app + ".gatewaytest/" + app + ".test.GatewaySetup")
    if "INSTRUMENTATION_CODE: -1" not in setup:
        raise RuntimeError("Unable to prepare the test companion")
    adb("reverse", "tcp:18459", "tcp:18459")
    adb("forward", "tcp:9981", "tcp:9981")
    gateway = "http://127.0.0.1:9981"
    with server("127.0.0.1", 18459, fixture) as httpd:
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        adb("shell", "am", "start", "-n", app + "/.MainActivity")
        try:
            for _ in range(60):
                try:
                    health = Request(gateway + "/marco-gateway/v1/health", headers={"Authorization": "Bearer " + token})
                    with urlopen(health, timeout=2) as reply:
                        if json.load(reply).get("ok"):
                            break
                except (OSError, URLError):
                    time.sleep(1)
            else:
                raise RuntimeError("Companion did not open its gateway")
            result = verify(fixture, gateway, token, "x86_64", evidence)
            result["androidSDK"] = adb("shell", "getprop", "ro.build.version.sdk")
            result["androidModel"] = adb("shell", "getprop", "ro.product.model")
            (evidence / "result.json").write_text(json.dumps(result, indent=2) + "\n")
            print(json.dumps(result, indent=2))
        finally:
            httpd.shutdown()
            adb("forward", "--remove", "tcp:9981")
            adb("reverse", "--remove", "tcp:18459")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    main(args.fixture, args.evidence)
