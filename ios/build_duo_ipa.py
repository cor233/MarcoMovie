#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Build the iPhone Duo device IPA from staged iOS runtimes on a Mac."""

from __future__ import annotations

import argparse
from pathlib import Path
import shutil
import subprocess

import patch_ios_ipa
import prepare_ios

def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    ios_dir = prepare_ios.IOS_DIR
    stage = ios_dir / "Stage"
    parser.add_argument("--python-stage-dir", type=Path, default=stage / "python-runtime")
    parser.add_argument("--catpaw-frameworks-dir", type=Path, default=stage / "catpaw-frameworks")
    parser.add_argument("--mpv-xcframeworks-dir", type=Path, default=stage / "mpv-xcframeworks")
    parser.add_argument(
        "--ipa", type=Path, help="Output path (defaults to ios/dist/MarcoMovie-<version>-ios-duo-unsigned.ipa)"
    )
    args = parser.parse_args(argv)

    min_sdk = patch_ios_ipa.DUO_MIN_SDK
    if shutil.which("xcrun") is None or shutil.which("xcodebuild") is None:
        parser.error(f"Xcode with iOS SDK {min_sdk} or later is required to build the Duo IPA")
    sdk_version = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True).strip()
    if patch_ios_ipa.parse_min_ios(sdk_version)[0] < patch_ios_ipa.parse_min_ios(min_sdk)[0]:
        parser.error(f"Selected iOS SDK is {sdk_version}. Select Xcode with iOS SDK {min_sdk} or later.")

    min_ios = patch_ios_ipa.DEFAULT_MIN_IOS
    version, build = prepare_ios.read_ios_edition_version()
    ipa_path = args.ipa or ios_dir / "dist" / f"MarcoMovie-{version}-ios-duo-unsigned.ipa"
    runtime_inputs = {
        "python_stage_dir": args.python_stage_dir.resolve(),
        "catpaw_frameworks_dir": args.catpaw_frameworks_dir.resolve(),
        "mpv_xcframeworks_dir": args.mpv_xcframeworks_dir.resolve(),
    }
    prepared = prepare_ios.prepare_all(min_ios=min_ios, sdk="iphoneos", **runtime_inputs)
    derived_data = ios_dir / "DerivedData" / "duo"
    subprocess.run(
        [
            "xcodebuild",
            "-project", str(Path(prepared["pbxproj"]).parent),
            "-scheme", "MarcoMovieIOS",
            "-sdk", "iphoneos",
            "-configuration", "Release",
            "-derivedDataPath", str(derived_data),
            f"MARKETING_VERSION={version}",
            f"CURRENT_PROJECT_VERSION={build}",
            "CODE_SIGN_IDENTITY=",
            "CODE_SIGNING_REQUIRED=NO",
            "CODE_SIGNING_ALLOWED=NO",
            "build",
        ],
        check=True,
    )

    app = derived_data / "Build" / "Products" / "Release-iphoneos" / "MarcoMovieIOS.app"
    prepare_ios.embed_runtimes_into_app(app, sdk="iphoneos", **runtime_inputs)
    patch_ios_ipa.main([
        str(app),
        "--min-ios", min_ios,
        "--min-sdk", min_sdk,
        "--expected-version", version,
        "--expected-build", build,
        "--ipa", str(ipa_path),
    ])


if __name__ == "__main__":
    main()
