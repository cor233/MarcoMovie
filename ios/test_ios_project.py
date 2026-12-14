#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Offline regression suite for native iOS/iPadOS preparation, Swift guards, Mach-O verification, and IPA packaging."""

from __future__ import annotations

import ast
import json
from pathlib import Path
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

IOS_DIR = Path(__file__).resolve().parent
REPO_ROOT = IOS_DIR.parent
if str(IOS_DIR) not in sys.path:
    sys.path.insert(0, str(IOS_DIR))

import patch_ios_ipa  # noqa: E402
import prepare_ios  # noqa: E402


def _strip_swift_strings_and_comments(source: str) -> str:
    """Strip Swift line/nested block comments and string literals for accurate delimiter balance checks."""
    n = len(source)
    i = 0
    out: list[str] = []
    while i < n:
        ch = source[i]
        # Line comment //
        if ch == "/" and i + 1 < n and source[i + 1] == "/":
            i += 2
            while i < n and source[i] != "\n":
                i += 1
            continue
        # Nested block comment /* ... */
        if ch == "/" and i + 1 < n and source[i + 1] == "*":
            depth = 1
            i += 2
            while i + 1 < n and depth > 0:
                if source[i] == "/" and source[i + 1] == "*":
                    depth += 1
                    i += 2
                elif source[i] == "*" and source[i + 1] == "/":
                    depth -= 1
                    i += 2
                else:
                    i += 1
            out.append(" ")
            continue
        # Extended raw string #"..."# or #"""..."""#
        if ch == "#":
            j = i
            while j < n and source[j] == "#":
                j += 1
            hashes = j - i
            if j < n and source[j] == '"':
                if source[j : j + 3] == '"""':
                    end_pat = '"""' + ("#" * hashes)
                    end_idx = source.find(end_pat, j + 3)
                    i = (end_idx + len(end_pat)) if end_idx >= 0 else n
                    out.append(" ")
                    continue
                end_pat = '"' + ("#" * hashes)
                end_idx = source.find(end_pat, j + 1)
                i = (end_idx + len(end_pat)) if end_idx >= 0 else n
                out.append(" ")
                continue
        # Multiline string """..."""
        if source[i : i + 3] == '"""':
            i += 3
            while i < n:
                if source[i] == "\\":
                    i += 2
                    continue
                if source[i : i + 3] == '"""':
                    i += 3
                    break
                i += 1
            out.append(" ")
            continue
        # Standard string "..."
        if ch == '"':
            i += 1
            while i < n:
                if source[i] == "\\":
                    i += 2
                    continue
                if source[i] == '"':
                    i += 1
                    break
                i += 1
            out.append(" ")
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _extract_public_guard_constants() -> dict[str, object]:
    """Parse constant dicts/sets from scripts/check_public_content.py without running top-level checks."""
    guard_path = REPO_ROOT / "scripts" / "check_public_content.py"
    tree = ast.parse(guard_path.read_text(encoding="utf-8"), filename=str(guard_path))
    wanted = {"EXCLUDED", "ALLOWED_HOSTS", "CLOUD_SHARE_HOSTS", "TEST_AUTHORITIES"}
    result: dict[str, object] = {}
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and target.id in wanted:
                    result[target.id] = ast.literal_eval(node.value)
    return result


def _make_mock_xcframework(root: Path, fw_name: str, *, include_simulator: bool = False) -> Path:
    """Create a minimal valid .xcframework structure for offline prepare_ios.py tests."""
    xcfw = root / f"{fw_name}.xcframework"
    dev_fw = xcfw / "ios-arm64" / f"{fw_name}.framework"
    dev_fw.mkdir(parents=True, exist_ok=True)
    (dev_fw / fw_name).write_bytes(b"mock-ios-arm64-framework")
    (dev_fw / "Headers").mkdir(exist_ok=True)
    (dev_fw / "Headers" / f"{fw_name}.h").write_text("// header\n", encoding="utf-8")
    (dev_fw / "Info.plist").write_bytes(
        plistlib.dumps(
            {
                "CFBundleIdentifier": f"com.example.{fw_name.lower()}",
                "MinimumOSVersion": "14.0",
            },
            fmt=plistlib.FMT_XML,
        )
    )

    libs: list[dict[str, object]] = [
        {
            "BinaryPath": f"{fw_name}.framework/{fw_name}",
            "LibraryIdentifier": "ios-arm64",
            "LibraryPath": f"{fw_name}.framework",
            "SupportedArchitectures": ["arm64"],
            "SupportedPlatform": "ios",
        }
    ]
    if include_simulator:
        sim_fw = xcfw / "ios-arm64_x86_64-simulator" / f"{fw_name}.framework"
        sim_fw.mkdir(parents=True, exist_ok=True)
        (sim_fw / fw_name).write_bytes(b"mock-ios-sim-framework")
        libs.append(
            {
                "BinaryPath": f"{fw_name}.framework/{fw_name}",
                "LibraryIdentifier": "ios-arm64_x86_64-simulator",
                "LibraryPath": f"{fw_name}.framework",
                "SupportedArchitectures": ["arm64", "x86_64"],
                "SupportedPlatform": "ios",
                "SupportedPlatformVariant": "simulator",
            }
        )

    (xcfw / "Info.plist").write_bytes(
        plistlib.dumps(
            {
                "AvailableLibraries": libs,
                "CFBundlePackageType": "XFWK",
                "XCFrameworkFormatVersion": "1.0",
            },
            fmt=plistlib.FMT_XML,
        )
    )
    return xcfw


def _make_synthetic_macho(
    *,
    cputype: int = patch_ios_ipa.CPU_TYPE_ARM64,
    filetype: int = 2,
    platform: int = patch_ios_ipa.PLATFORM_IOS,
    minos_packed: int = 0x000F0000,
    sdk_packed: int = 0x00120000,
    use_version_min_cmd: bool = False,
) -> bytes:
    """Build a minimal valid 64-bit LE Mach-O binary for strict patch_ios_ipa tests."""
    if use_version_min_cmd:
        lc = struct.pack(
            "<IIII",
            patch_ios_ipa.LC_VERSION_MIN_IPHONEOS,
            16,
            minos_packed,
            sdk_packed,
        )
    else:
        lc = struct.pack(
            "<IIIIII",
            patch_ios_ipa.LC_BUILD_VERSION,
            24,
            platform,
            minos_packed,
            sdk_packed,
            0,
        )
    header = struct.pack(
        "<IIIIIIII",
        0xFEEDFACF,  # MH_MAGIC_64
        cputype,
        0,
        filetype,
        1,  # ncmds
        len(lc),
        0,
        0,
    )
    return header + lc + (b"\x00" * 64)


def _make_mock_ios_app(
    app_dir: Path,
    *,
    version: str = "0.8.12",
    build: str = "119",
    min_ios: str = "15.0",
    macho_bytes: bytes | None = None,
    include_dsym: bool = True,
) -> Path:
    app_dir.mkdir(parents=True, exist_ok=True)
    if include_dsym:
        dsym = app_dir / "MarcoMovieIOS.app.dSYM"
        dsym.mkdir(exist_ok=True)
        (dsym / "dummy.dwarf").write_text("strip me", encoding="utf-8")

    info = {
        "CFBundleExecutable": "MarcoMovieIOS",
        "CFBundleIdentifier": "com.pilipala.marcoMovie",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "LSApplicationCategoryType": "public.app-category.entertainment",
        "MinimumOSVersion": min_ios,
        "UIDeviceFamily": [1, 2],
        "UIRequiredDeviceCapabilities": ["arm64"],
        "CADisableMinimumFrameDurationOnPhone": True,
        "UIApplicationSupportsIndirectInputEvents": True,
        "UIRequiresFullScreen": False,
    }
    (app_dir / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML))

    _, packed = patch_ios_ipa.parse_min_ios(min_ios)
    bin_data = macho_bytes if macho_bytes is not None else _make_synthetic_macho(minos_packed=packed)
    (app_dir / "MarcoMovieIOS").write_bytes(bin_data)
    return app_dir


class IOSWorkspaceAndPackagingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.light_summary = prepare_ios.prepare_all(
            min_ios="15.0",
            light_simulator=True,
            sdk="iphonesimulator",
        )

    def test_light_simulator_prepare_and_synced_assets(self) -> None:
        self.assertEqual(self.light_summary["mode"], "light-simulator")
        self.assertEqual(self.light_summary["enabled_macros"], [])

        # 1. CQuickJS files synced and sandbox-incompatible quickjs-libc.c excluded
        cquickjs_dir = IOS_DIR / "Sources" / "CQuickJS"
        for c_name in ("cquickjs_anchor.c", "quickjs.c", "libregexp.c", "libunicode.c", "dtoa.c"):
            self.assertTrue((cquickjs_dir / c_name).is_file(), f"Missing CQuickJS/{c_name}")
        self.assertFalse((cquickjs_dir / "quickjs-libc.c").exists(), "quickjs-libc.c must NOT be synced")
        include_dir = cquickjs_dir / "include"
        for h_name in ("CQuickJS.h", "module.modulemap", "quickjs.h", "quickjs-libc.h"):
            self.assertTrue((include_dir / h_name).is_file(), f"Missing CQuickJS/include/{h_name}")

        # 2. js-host/ synced completely
        js_host_dir = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "js-host"
        expected_js_host = set(prepare_ios.REQUIRED_SHARED_JS_HOST_FILES) | set(
            prepare_ios.REQUIRED_CATPAW_JS_HOST_FILES
        )
        for name in sorted(expected_js_host):
            self.assertTrue((js_host_dir / name).is_file(), f"Missing js-host/{name}")
        actual_js_host = {p.name for p in js_host_dir.iterdir() if p.is_file()}
        self.assertEqual(actual_js_host, expected_js_host)

        # 3. catpaw/ synced completely with SHA-256 verified manifest + host.cjs / fetch.cjs
        catpaw_dir = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "catpaw"
        self.assertTrue((catpaw_dir / "drpy-assets.json").is_file())
        _, manifest_files = prepare_ios._load_catpaw_manifest()
        for entry in manifest_files:
            self.assertTrue((catpaw_dir / entry["name"]).is_file(), f"Missing catpaw/{entry['name']}")
        for required_node in ("host.cjs", "fetch.cjs"):
            self.assertTrue((catpaw_dir / required_node).is_file(), f"Missing catpaw/{required_node}")

        # 4. shaders/anime4k/ synced with manifest + GLSL shaders
        shaders_dir = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "shaders" / "anime4k"
        self.assertTrue((shaders_dir / "manifest.json").is_file(), "Missing shaders/anime4k/manifest.json")
        glsl_files = sorted(shaders_dir.glob("*.glsl"))
        self.assertGreaterEqual(len(glsl_files), 1, "Expected synced Anime4K .glsl shader files")

        # 5. AppIcon, BrandLogoMark, BrandHorizontal* & LaunchImage dimensions + real RGBA alpha
        assets_dir = IOS_DIR / "RunnerProject" / "Assets.xcassets"
        appicon_dir = assets_dir / "AppIcon.appiconset"
        for idiom, size_label, scale, pixels in prepare_ios.APP_ICON_SLOTS:
            icon_file = appicon_dir / f"Icon-{idiom}-{size_label}@{scale}.png"
            self.assertTrue(icon_file.is_file(), f"Missing AppIcon slot {icon_file.name}")
            self.assertEqual(prepare_ios.png_dimensions(icon_file), (pixels, pixels))

        for imageset, specs in (
            ("BrandLogoMark.imageset", (("brand_logo_mark_1x.png", 96), ("brand_logo_mark_2x.png", 192), ("brand_logo_mark_3x.png", 288))),
            ("LaunchImage.imageset", (("launch_image_1x.png", 76), ("launch_image_2x.png", 152), ("launch_image_3x.png", 228))),
        ):
            for fname, dim in specs:
                png_path = assets_dir / imageset / fname
                self.assertTrue(png_path.is_file(), f"Missing {imageset}/{fname}")
                self.assertEqual(prepare_ios.png_dimensions(png_path), (dim, dim))
                _, _, rows = prepare_ios.decode_png_rgba(png_path)
                has_transparent = any(row[idx] == 0 for row in rows for idx in range(3, len(row), 4))
                has_opaque = any(row[idx] > 0 for row in rows for idx in range(3, len(row), 4))
                self.assertTrue(
                    has_transparent and has_opaque,
                    f"{imageset}/{fname} must preserve real RGBA transparency",
                )

        horizontal_expected_dims = ((184, 40), (368, 80), (552, 120))
        for imageset, filenames in (
            (
                "BrandHorizontalDark.imageset",
                ("brand_horizontal_dark_1x.png", "brand_horizontal_dark_2x.png", "brand_horizontal_dark_3x.png"),
            ),
            (
                "BrandHorizontalLight.imageset",
                ("brand_horizontal_light_1x.png", "brand_horizontal_light_2x.png", "brand_horizontal_light_3x.png"),
            ),
            (
                "BrandHorizontalLockup.imageset",
                (
                    "brand_horizontal_lockup_light_1x.png",
                    "brand_horizontal_lockup_light_2x.png",
                    "brand_horizontal_lockup_light_3x.png",
                    "brand_horizontal_lockup_dark_1x.png",
                    "brand_horizontal_lockup_dark_2x.png",
                    "brand_horizontal_lockup_dark_3x.png",
                ),
            ),
        ):
            imageset_dir = assets_dir / imageset
            self.assertTrue(imageset_dir.is_dir(), f"Missing {imageset}")
            self.assertTrue((imageset_dir / "Contents.json").is_file(), f"Missing {imageset}/Contents.json")
            for idx, fname in enumerate(filenames):
                expected_dim = horizontal_expected_dims[idx % 3]
                png_path = imageset_dir / fname
                self.assertTrue(png_path.is_file(), f"Missing {imageset}/{fname}")
                self.assertEqual(prepare_ios.png_dimensions(png_path), expected_dim)
                _, _, rows = prepare_ios.decode_png_rgba(png_path)
                has_transparent = any(row[alpha_idx] == 0 for row in rows for alpha_idx in range(3, len(row), 4))
                has_opaque = any(row[alpha_idx] > 0 for row in rows for alpha_idx in range(3, len(row), 4))
                self.assertTrue(
                    has_transparent and has_opaque,
                    f"{imageset}/{fname} must preserve real RGBA transparency",
                )

        lockup_contents = json.loads(
            (assets_dir / "BrandHorizontalLockup.imageset" / "Contents.json").read_text(encoding="utf-8")
        )
        lockup_dark_entries = [
            entry
            for entry in lockup_contents.get("images", [])
            if isinstance(entry, dict)
            and any(
                isinstance(app, dict) and app.get("appearance") == "luminosity" and app.get("value") == "dark"
                for app in entry.get("appearances", [])
            )
        ]
        self.assertEqual(
            len(lockup_dark_entries),
            3,
            "BrandHorizontalLockup.imageset/Contents.json must declare 1x/2x/3x luminosity: dark appearances",
        )

        # 6. Info.plist required keys
        info = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], "com.pilipala.marcoMovie")
        self.assertEqual(info["UIDeviceFamily"], [1, 2])
        self.assertIs(info["CADisableMinimumFrameDurationOnPhone"], True)
        self.assertIs(info["UIApplicationSupportsIndirectInputEvents"], True)
        self.assertIs(info["UIRequiresFullScreen"], False)
        scene_cfgs = info["UIApplicationSceneManifest"]["UISceneConfigurations"]["UIWindowSceneSessionRoleApplication"]
        self.assertTrue(
            any("SceneDelegate" in str(cfg.get("UISceneDelegateClassName", "")) for cfg in scene_cfgs),
            "Info.plist UIApplicationSceneManifest must declare SceneDelegate",
        )

        # 7. Valid XML project.pbxproj with all 6 targets, all sources, zero MARCO_HAS_*, Debug-only -force_load
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        self.assertEqual(pbx["objectVersion"], "56")
        objects = pbx["objects"]

        native_targets = {
            obj["name"]: obj
            for obj in objects.values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXNativeTarget"
        }
        expected_targets = {
            "CQuickJS",
            "CLibmpv",
            "MarcoNativeBridges",
            "MarcoIOSCore",
            "MarcoMovieIOS",
            "MarcoMovieIOSTests",
        }
        self.assertEqual(set(native_targets.keys()), expected_targets)

        referenced_paths = {
            obj.get("path")
            for obj in objects.values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }
        all_expected_sources = (
            list((IOS_DIR / "Sources" / "CQuickJS").rglob("*.c"))
            + list((IOS_DIR / "Sources" / "CLibmpv").rglob("*.c"))
            + list((IOS_DIR / "Sources" / "MarcoNativeBridges").rglob("*.mm"))
            + list((IOS_DIR / "Sources" / "MarcoIOSCore").rglob("*.swift"))
            + list((IOS_DIR / "Sources" / "MarcoMovieIOS").rglob("*.swift"))
            + list((IOS_DIR / "Tests" / "MarcoIOSCoreTests").rglob("*.swift"))
            + list((IOS_DIR / "Tests" / "MarcoMovieIOSSimulatorTests").rglob("*.swift"))
        )
        self.assertGreaterEqual(len(all_expected_sources), 50)
        for src in all_expected_sources:
            rel_path = f"../{src.relative_to(IOS_DIR).as_posix()}"
            self.assertIn(rel_path, referenced_paths, f"{rel_path} missing from project.pbxproj")

        # Zero MARCO_HAS_* macros in light-simulator mode across EVERY build configuration
        for obj in objects.values():
            if isinstance(obj, dict) and obj.get("isa") == "XCBuildConfiguration":
                settings = obj.get("buildSettings", {})
                for key in ("GCC_PREPROCESSOR_DEFINITIONS", "SWIFT_ACTIVE_COMPILATION_CONDITIONS"):
                    vals = settings.get(key, [])
                    joined = " ".join(vals) if isinstance(vals, list) else str(vals)
                    self.assertNotIn("MARCO_HAS_", joined, f"Unexpected MARCO_HAS_* in {obj['name']} {key}: {joined}")

        # -force_load ONLY in MarcoMovieIOS Debug config, NEVER in Release
        app_cfg_list = objects[native_targets["MarcoMovieIOS"]["buildConfigurationList"]]
        app_cfgs = {objects[cid]["name"]: objects[cid]["buildSettings"] for cid in app_cfg_list["buildConfigurations"]}
        self.assertIn("-force_load", app_cfgs["Debug"].get("OTHER_LDFLAGS", []))
        self.assertNotIn("-force_load", app_cfgs["Release"].get("OTHER_LDFLAGS", []))

    def test_full_mode_ios15_and_ios14_flags(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)

            # Build mock staged CPython, NodeMobile, and Mpv + companion XCFrameworks
            py_stage = tmp_path / "python-stage"
            py_fw = py_stage / "bundle" / "Frameworks" / "Python.framework"
            py_fw.mkdir(parents=True)
            (py_fw / "Python").write_bytes(b"mock-python-binary")
            (py_fw / "Headers").mkdir()
            (py_fw / "Headers" / "Python.h").write_text("// py header\n", encoding="utf-8")
            (py_fw / "Modules").mkdir()
            (py_fw / "Modules" / "module.modulemap").write_text("framework module Python {}\n", encoding="utf-8")
            (py_stage / "bundle" / "python").mkdir(parents=True)
            (py_stage / "bundle" / "python" / "site.py").write_text("# stdlib\n", encoding="utf-8")
            (py_stage / "bundle" / "app").mkdir(parents=True)
            (py_stage / "bundle" / "app" / "native_source_host.py").write_text("# host\n", encoding="utf-8")
            (py_stage / "bundle" / "app_packages").mkdir(parents=True)
            (py_stage / "prepared.json").write_text(json.dumps({"version": 1}), encoding="utf-8")

            catpaw_dir = tmp_path / "catpaw-frameworks"
            _make_mock_xcframework(catpaw_dir, "NodeMobile")

            mpv_dir = tmp_path / "mpv-xcframeworks"
            _make_mock_xcframework(mpv_dir, "Mpv")
            _make_mock_xcframework(mpv_dir, "Avcodec")

            discovered_py = prepare_ios.discover_python_framework(py_stage)
            discovered_catpaw = prepare_ios.discover_catpaw_framework(catpaw_dir, sdk="iphoneos")
            discovered_mpv, all_mpv_fws = prepare_ios.discover_mpv_frameworks(mpv_dir, sdk="iphoneos")
            self.assertEqual(len(all_mpv_fws), 2)

            # 1) Full device mode --min-ios 15.0
            runner_15 = tmp_path / "Runner15"
            info15_path = prepare_ios.generate_info_plist(min_ios="15.0", runner_dir=runner_15)
            pbx15_path = prepare_ios.generate_xcodeproj(
                min_ios="15.0",
                light_simulator=False,
                sdk="iphoneos",
                python_framework=discovered_py,
                catpaw_framework=discovered_catpaw,
                mpv_framework=discovered_mpv,
                mpv_embed_frameworks=all_mpv_fws,
                runner_dir=runner_15,
            )
            info15 = plistlib.loads(info15_path.read_bytes())
            self.assertEqual(info15["MinimumOSVersion"], "15.0")

            pbx15 = plistlib.loads(pbx15_path.read_bytes())
            objs15 = pbx15["objects"]
            proj15 = objs15[pbx15["rootObject"]]
            proj15_cfgs = {
                objs15[cid]["name"]: objs15[cid]["buildSettings"]
                for cid in objs15[proj15["buildConfigurationList"]]["buildConfigurations"]
            }
            for cfg_name in ("Debug", "Release"):
                swift_conds = proj15_cfgs[cfg_name]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"]
                gcc_defs = proj15_cfgs[cfg_name]["GCC_PREPROCESSOR_DEFINITIONS"]
                for macro in ("MARCO_HAS_CPYTHON", "MARCO_HAS_CATPAW", "MARCO_HAS_MPV"):
                    self.assertIn(macro, swift_conds)
                    self.assertIn(f"{macro}=1", gcc_defs)
                self.assertNotIn("-Wl,-no_fixup_chains", proj15_cfgs[cfg_name].get("OTHER_LDFLAGS", []))
                self.assertNotIn("-fno-objc-msgsend-selector-stubs", proj15_cfgs[cfg_name].get("OTHER_CFLAGS", []))
                self.assertNotIn(
                    "-fno-objc-msgsend-selector-stubs",
                    proj15_cfgs[cfg_name].get("OTHER_CPLUSPLUSFLAGS", []),
                )
            self.assertEqual(proj15_cfgs["Release"]["IPHONEOS_DEPLOYMENT_TARGET"], "15.0")

            # 2) Full device mode --min-ios 14.0 (Xcode 16 compat flags injected)
            runner_14 = tmp_path / "Runner14"
            info14_path = prepare_ios.generate_info_plist(min_ios="14.0", runner_dir=runner_14)
            pbx14_path = prepare_ios.generate_xcodeproj(
                min_ios="14.0",
                light_simulator=False,
                sdk="iphoneos",
                python_framework=discovered_py,
                catpaw_framework=discovered_catpaw,
                mpv_framework=discovered_mpv,
                mpv_embed_frameworks=all_mpv_fws,
                runner_dir=runner_14,
            )
            info14 = plistlib.loads(info14_path.read_bytes())
            self.assertEqual(info14["MinimumOSVersion"], "14.0")

            pbx14 = plistlib.loads(pbx14_path.read_bytes())
            objs14 = pbx14["objects"]
            proj14 = objs14[pbx14["rootObject"]]
            proj14_cfgs = {
                objs14[cid]["name"]: objs14[cid]["buildSettings"]
                for cid in objs14[proj14["buildConfigurationList"]]["buildConfigurations"]
            }
            for cfg_name in ("Debug", "Release"):
                swift_conds = proj14_cfgs[cfg_name]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"]
                gcc_defs = proj14_cfgs[cfg_name]["GCC_PREPROCESSOR_DEFINITIONS"]
                for macro in ("MARCO_HAS_CPYTHON", "MARCO_HAS_CATPAW", "MARCO_HAS_MPV"):
                    self.assertIn(macro, swift_conds)
                    self.assertIn(f"{macro}=1", gcc_defs)
                self.assertIn("-Wl,-no_fixup_chains", proj14_cfgs[cfg_name].get("OTHER_LDFLAGS", []))
                self.assertIn("-fno-objc-msgsend-selector-stubs", proj14_cfgs[cfg_name].get("OTHER_CFLAGS", []))
                self.assertIn(
                    "-fno-objc-msgsend-selector-stubs",
                    proj14_cfgs[cfg_name].get("OTHER_CPLUSPLUSFLAGS", []),
                )
            self.assertEqual(proj14_cfgs["Release"]["IPHONEOS_DEPLOYMENT_TARGET"], "14.0")

            # 3) Verify runtime embedding strips Headers/Modules and bundles Python + NodeMobile + Mpv
            mock_app = _make_mock_ios_app(tmp_path / "MarcoMovieIOS.app", min_ios="15.0", include_dsym=False)
            embed_report = prepare_ios.embed_runtimes_into_app(
                mock_app,
                sdk="iphoneos",
                python_stage_dir=py_stage,
                catpaw_frameworks_dir=catpaw_dir,
                mpv_xcframeworks_dir=mpv_dir,
            )
            self.assertEqual(
                set(embed_report["embedded_frameworks"]),
                {"Python.framework", "NodeMobile.framework", "Mpv.framework", "Avcodec.framework"},
            )
            self.assertTrue((mock_app / "python" / "site.py").is_file())
            self.assertTrue((mock_app / "app" / "native_source_host.py").is_file())
            self.assertTrue((mock_app / "python-runtime-manifest.json").is_file())
            for fw_name in ("Python.framework", "NodeMobile.framework", "Mpv.framework", "Avcodec.framework"):
                self.assertTrue((mock_app / "Frameworks" / fw_name).is_dir())
                self.assertFalse((mock_app / "Frameworks" / fw_name / "Headers").exists())
                self.assertFalse((mock_app / "Frameworks" / fw_name / "Modules").exists())

    def test_patch_ios_ipa_strict_macho_and_packaging(self) -> None:
        # Positive case 1: valid arm64 iOS 15.0 app with .dSYM stripped and IPA executable bits verified
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            original_macho = _make_synthetic_macho(minos_packed=0x000F0000, sdk_packed=0x001B0200)
            app_dir = _make_mock_ios_app(
                tmp_path / "MarcoMovieIOS.app",
                version="0.8.12",
                build="119",
                min_ios="15.0",
                macho_bytes=original_macho,
                include_dsym=True,
            )
            ipa_out = tmp_path / "MarcoMovie-0.8.12-ios-unsigned.ipa"
            patch_ios_ipa.main(
                [
                    str(app_dir),
                    "--min-ios",
                    "15.0",
                    "--min-sdk",
                    "27.2",
                    "--expected-version",
                    "0.8.12",
                    "--expected-build",
                    "119",
                    "--skip-codesign",
                    "--ipa",
                    str(ipa_out),
                ]
            )
            self.assertFalse((app_dir / "MarcoMovieIOS.app.dSYM").exists(), ".dSYM must be stripped")
            # Strict verification must NEVER rewrite/forge Mach-O bytes
            self.assertEqual((app_dir / "MarcoMovieIOS").read_bytes(), original_macho)
            self.assertTrue(ipa_out.is_file())
            with zipfile.ZipFile(ipa_out, "r") as zf:
                names = set(zf.namelist())
                self.assertIn("Payload/MarcoMovieIOS.app/MarcoMovieIOS", names)
                self.assertIn("Payload/MarcoMovieIOS.app/Info.plist", names)
                exec_info = zf.getinfo("Payload/MarcoMovieIOS.app/MarcoMovieIOS")
                self.assertEqual((exec_info.external_attr >> 16) & 0o777, 0o755)
                plist_info = zf.getinfo("Payload/MarcoMovieIOS.app/Info.plist")
                self.assertEqual((plist_info.external_attr >> 16) & 0o777, 0o644)

        # Positive case 2: valid arm64 iOS 14.0 app using LC_VERSION_MIN_IPHONEOS
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            app14 = _make_mock_ios_app(
                tmp_path / "MarcoMovieIOS.app",
                version="0.8.12",
                build="119",
                min_ios="14.0",
                macho_bytes=_make_synthetic_macho(minos_packed=0x000E0000, use_version_min_cmd=True),
            )
            report14 = patch_ios_ipa.validate_app(
                app14,
                max_min_ios="14.0",
                expected_version="0.8.12",
                expected_build="119",
            )
            self.assertEqual(report14["min_ios"], "14.0")
            self.assertEqual(report14["verified_binaries"], ["MarcoMovieIOS"])

        # Negative case 1: reject Mach-O with minos > target (16.0 under --min-ios 15.0)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(
                Path(tmp) / "MarcoMovieIOS.app",
                min_ios="15.0",
                macho_bytes=_make_synthetic_macho(minos_packed=0x00100000),  # iOS 16.0
            )
            with self.assertRaisesRegex(ValueError, "exceeds allowed iOS 15.0"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0")

        # Negative case 2: reject simulator platform == 7 (PLATFORM_IOSSIMULATOR)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(
                Path(tmp) / "MarcoMovieIOS.app",
                min_ios="15.0",
                macho_bytes=_make_synthetic_macho(platform=7, minos_packed=0x000F0000),
            )
            with self.assertRaisesRegex(ValueError, "expected PLATFORM_IOS"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0")

        # Negative case 3: reject x86_64-only Mach-O binary
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(
                Path(tmp) / "MarcoMovieIOS.app",
                min_ios="15.0",
                macho_bytes=_make_synthetic_macho(cputype=0x01000007, minos_packed=0x000F0000),
            )
            with self.assertRaisesRegex(ValueError, "expected arm64"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0")

        # Negative case 4: reject wrong expected version
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "MarcoMovieIOS.app", version="0.8.9", build="119")
            with self.assertRaisesRegex(ValueError, "CFBundleShortVersionString"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0", expected_version="0.8.12")

        # Negative case 5: reject wrong expected build
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "MarcoMovieIOS.app", version="0.8.12", build="116")
            with self.assertRaisesRegex(ValueError, "CFBundleVersion"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0", expected_build="119")

    def test_duo_sdk_floor_uses_main_macho_and_allows_older_framework_sdk(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            app = _make_mock_ios_app(Path(tmp) / "MarcoMovieIOS.app", include_dsym=False)
            root_executable = app / "MarcoMovieIOS"
            legacy_sdk = _make_synthetic_macho(sdk_packed=0x001A0500)
            root_executable.write_bytes(legacy_sdk)
            framework = app / "Frameworks" / "Python.framework"
            framework.mkdir(parents=True)
            (framework / "Python").write_bytes(_make_synthetic_macho(filetype=6, sdk_packed=0x00120500))

            info_path = app / "Info.plist"
            info = plistlib.loads(info_path.read_bytes())
            info["DTSDKName"] = "iphoneos27.2"
            info_path.write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError, r"linked iOS SDK 26\.5\.0 is below required 27\.2"):
                patch_ios_ipa.validate_app(app, min_sdk="27.2")
            patch_ios_ipa.validate_app(app)

            root_executable.write_bytes(_make_synthetic_macho(sdk_packed=0x001B0200))
            report = patch_ios_ipa.validate_app(app, min_sdk="27.2")
            self.assertEqual(report["min_ios"], "15.0")
            self.assertEqual(report["verified_binaries"], ["Frameworks/Python.framework/Python", "MarcoMovieIOS"])

            root_executable.unlink()
            with self.assertRaisesRegex(ValueError, "missing Mach-O main executable"):
                patch_ios_ipa.validate_app(app, min_sdk="27.2")

    def test_apple_silicon_mac_ipa_compatibility(self) -> None:
        # 1. Generated Info.plist & project.pbxproj must explicitly enable Apple Silicon Mac (Designed for iPad)
        info = plistlib.loads((prepare_ios.RUNNER_DIR / "Info.plist").read_bytes())
        self.assertEqual(info["UIDeviceFamily"], [1, 2])
        self.assertEqual(info["UIRequiredDeviceCapabilities"], ["arm64"])
        self.assertFalse(info["UIRequiresFullScreen"])
        self.assertTrue(info["UIApplicationSupportsIndirectInputEvents"])
        self.assertEqual(info["LSApplicationCategoryType"], "public.app-category.entertainment")
        self.assertNotIn("UISupportedDevices", info)

        pbx = plistlib.loads((prepare_ios.XCODEPROJ_DIR / "project.pbxproj").read_bytes())
        proj_obj = pbx["objects"][pbx["rootObject"]]
        proj_cfg_list = pbx["objects"][proj_obj["buildConfigurationList"]]
        proj_cfgs = {
            pbx["objects"][cid]["name"]: pbx["objects"][cid]["buildSettings"]
            for cid in proj_cfg_list["buildConfigurations"]
        }
        for cfg_name in ("Debug", "Release"):
            self.assertEqual(proj_cfgs[cfg_name].get("SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD"), "YES")

        # 2. Universal sideload entitlements must NOT contain Apple-restricted multicast entitlement
        entitlements = patch_ios_ipa.build_trollstore_entitlements()
        self.assertNotIn("com.apple.developer.networking.multicast", entitlements)
        self.assertEqual(entitlements["application-identifier"], "TROLLSTORE.com.pilipala.marcoMovie")
        self.assertTrue(entitlements["get-task-allow"])

        # 3. IPA archive must include explicit Payload/ directory entries for strict Mac/iOS installers
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            app_dir = _make_mock_ios_app(tmp_path / "MarcoMovieIOS.app", include_dsym=False)
            (app_dir / "Frameworks").mkdir(exist_ok=True)
            ipa_out = tmp_path / "mac-compat.ipa"
            patch_ios_ipa.pack_ipa(app_dir, ipa_out)
            with zipfile.ZipFile(ipa_out, "r") as zf:
                names = set(zf.namelist())
                self.assertIn("Payload/", names)
                self.assertIn("Payload/MarcoMovieIOS.app/", names)
                self.assertIn("Payload/MarcoMovieIOS.app/Frameworks/", names)

        # 4. Negative checks: reject Mac-incompatible hardware capability, UISupportedDevices, missing category/pointer
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "BadCaps.app", include_dsym=False)
            plist_path = app_dir / "Info.plist"
            meta = plistlib.loads(plist_path.read_bytes())
            meta["UIRequiredDeviceCapabilities"] = ["arm64", "telephony"]
            plist_path.write_bytes(plistlib.dumps(meta, fmt=plistlib.FMT_XML))
            with self.assertRaisesRegex(ValueError, "Mac-incompatible"):
                patch_ios_ipa.validate_info_plist(app_dir)

        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "RestrictedDevices.app", include_dsym=False)
            plist_path = app_dir / "Info.plist"
            meta = plistlib.loads(plist_path.read_bytes())
            meta["UISupportedDevices"] = ["iPhone15,2"]
            plist_path.write_bytes(plistlib.dumps(meta, fmt=plistlib.FMT_XML))
            with self.assertRaisesRegex(ValueError, "UISupportedDevices"):
                patch_ios_ipa.validate_info_plist(app_dir)

        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "MissingCategory.app", include_dsym=False)
            plist_path = app_dir / "Info.plist"
            meta = plistlib.loads(plist_path.read_bytes())
            del meta["LSApplicationCategoryType"]
            plist_path.write_bytes(plistlib.dumps(meta, fmt=plistlib.FMT_XML))
            with self.assertRaisesRegex(ValueError, "LSApplicationCategoryType"):
                patch_ios_ipa.validate_info_plist(app_dir)

        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "NoIndirectInput.app", include_dsym=False)
            plist_path = app_dir / "Info.plist"
            meta = plistlib.loads(plist_path.read_bytes())
            meta["UIApplicationSupportsIndirectInputEvents"] = False
            plist_path.write_bytes(plistlib.dumps(meta, fmt=plistlib.FMT_XML))
            with self.assertRaisesRegex(ValueError, "UIApplicationSupportsIndirectInputEvents"):
                patch_ios_ipa.validate_info_plist(app_dir)

    def test_swift_delimiters_availability_and_isolation(self) -> None:
        swift_files = sorted(
            sf
            for sf in IOS_DIR.rglob("*.swift")
            if not any(part in {".build", ".swiftpm", "DerivedData", "RunnerProject", "Stage"} for part in sf.parts)
        )
        self.assertGreaterEqual(len(swift_files), 40)

        pairs = {"{": "}", "(": ")", "[": "]"}
        closing = set(pairs.values())
        glass_token_re = re.compile(r"\b(?:UIGlassEffect|UIGlassContainerEffect)\b")
        async_urlsession_re = re.compile(r"URLSession\.shared\.data\s*\(\s*(?:from|for):")

        glass_guard_hits = 0
        for sf in swift_files:
            rel = sf.relative_to(IOS_DIR).as_posix()
            text = sf.read_text(encoding="utf-8")

            # Zero Flutter coupling
            self.assertIsNone(
                re.search(r"(?m)^\s*import\s+Flutter\b", text),
                f"{rel}: pure native iOS client must NEVER import Flutter",
            )

            # Strict MarcoIOSCore isolation (no UIKit import in core or core unit tests)
            if rel.startswith(("Sources/MarcoIOSCore/", "Tests/MarcoIOSCoreTests/")):
                self.assertIsNone(
                    re.search(r"(?m)^\s*import\s+UIKit\b", text),
                    f"{rel}: MarcoIOSCore / MarcoIOSCoreTests must stay UIKit-free for macOS swift test",
                )

            # Balanced {}()[] delimiters
            stripped = _strip_swift_strings_and_comments(text)
            stack: list[str] = []
            for ch in stripped:
                if ch in pairs:
                    stack.append(pairs[ch])
                elif ch in closing:
                    self.assertTrue(stack, f"Unexpected '{ch}' in {rel}")
                    expected = stack.pop()
                    self.assertEqual(ch, expected, f"Mismatched '{ch}' (expected '{expected}') in {rel}")
            self.assertEqual(stack, [], f"Unclosed delimiters {stack} in {rel}")

            # Balanced #if / #endif + line-by-line checks on non-comment code
            if_stack: list[str] = []
            in_block_comment = 0
            for idx, raw_line in enumerate(text.splitlines(), start=1):
                line = raw_line
                # Track multi-line block comments coarsely so doc comments don't trigger code checks
                code_line = re.sub(r"//.*$", "", line)
                if "/*" in code_line or in_block_comment > 0:
                    opens = code_line.count("/*")
                    closes = code_line.count("*/")
                    if in_block_comment > 0:
                        in_block_comment = max(0, in_block_comment + opens - closes)
                        continue
                    code_line = re.sub(r"/\*.*?\*/", "", code_line)
                    if opens > closes:
                        in_block_comment += opens - closes
                        code_line = code_line.split("/*", 1)[0]

                s = code_line.strip()
                if re.match(r"^#if\b", s):
                    if_stack.append(s)
                elif re.match(r"^#elseif\b", s):
                    self.assertTrue(if_stack, f"{rel}:{idx}: #elseif without matching #if")
                    if_stack[-1] = s
                elif re.match(r"^#else\b", s):
                    self.assertTrue(if_stack, f"{rel}:{idx}: #else without matching #if")
                    if_stack[-1] = "#else"
                elif re.match(r"^#endif\b", s):
                    self.assertTrue(if_stack, f"{rel}:{idx}: #endif without matching #if")
                    if_stack.pop()

                # Reject unguarded iOS 15+ URLSession.shared.data(from:/for:)
                if async_urlsession_re.search(code_line):
                    self.fail(
                        f"{rel}:{idx}: unguarded URLSession.shared.data(from:/for:) breaks iOS 14.0 compatibility"
                    )

                # Every UIGlassEffect / UIGlassContainerEffect usage MUST be guarded by #if compiler(>=6.2)
                if glass_token_re.search(code_line):
                    glass_guard_hits += 1
                    has_compiler_guard = any("compiler(>=6.2)" in cond for cond in if_stack)
                    self.assertTrue(
                        has_compiler_guard,
                        f"{rel}:{idx}: UIGlassEffect/UIGlassContainerEffect must be inside #if compiler(>=6.2)",
                    )

            self.assertEqual(if_stack, [], f"{rel}: unclosed #if directive(s): {if_stack}")

        self.assertGreaterEqual(glass_guard_hits, 2, "Expected guarded UIGlassEffect references in AdaptiveGlassView.swift")

    def test_public_content_compliance(self) -> None:
        constants = _extract_public_guard_constants()
        excluded: set[str] = set(constants["EXCLUDED"])  # type: ignore[arg-type]
        allowed_hosts: set[str] = set(constants["ALLOWED_HOSTS"])  # type: ignore[arg-type]
        cloud_share_hosts: dict[str, set[str]] = constants["CLOUD_SHARE_HOSTS"]  # type: ignore[assignment]
        test_authorities: dict[str, set[str]] = constants["TEST_AUTHORITIES"]  # type: ignore[assignment]

        proc_status = subprocess.run(
            ["git", "status", "--porcelain", "-uall", "ios"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        proc_tracked = subprocess.run(
            ["git", "ls-files", "ios"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        rel_candidates = {
            line[3:].strip()
            for line in proc_status.stdout.splitlines()
            if line.strip() and not line.startswith("D ")
        } | {line.strip() for line in proc_tracked.stdout.splitlines() if line.strip()}

        files = [REPO_ROOT / rel for rel in sorted(rel_candidates) if (REPO_ROOT / rel).is_file()]
        self.assertGreaterEqual(len(files), 40, "Expected >= 40 tracked/unignored files under ios/")

        url_re = re.compile(r'https?://([^/\s"\'<>\\)`\u3000-\u303f\uff00-\uffef]+)')
        secret_patterns = [
            r"gh[pousr]_[A-Za-z0-9]{25,}",
            r"github_pat_[A-Za-z0-9_]{30,}",
            r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----",
            r"[A-Za-z]:[/\\](?:Users|TV)[/\\]",
            r"192\.168\.\d+\.\d+",
        ]

        for p in files:
            rel = p.relative_to(REPO_ROOT)
            rel_posix = rel.as_posix()
            self.assertFalse(
                any(part in excluded for part in rel.parts),
                f"{rel_posix}: contains excluded directory name",
            )
            self.assertNotIn(
                p.suffix,
                {".apk", ".aab", ".p12", ".jks", ".keystore", ".rar", ".zip", ".bin", ".mp4", ".ipa"},
                f"{rel_posix}: excluded binary extension",
            )
            if p.suffix == ".png":
                continue
            text = p.read_bytes().decode("utf-8")
            for pat in secret_patterns:
                self.assertIsNone(re.search(pat, text), f"{rel_posix}: matched private pattern {pat}")
            for match in url_re.finditer(text):
                authority = match.group(1)
                if authority in test_authorities.get(rel_posix, set()):
                    continue
                if re.fullmatch(r"\$(?:[A-Za-z_][A-Za-z0-9_]*|\{[A-Za-z_][A-Za-z0-9_.]*\})", authority):
                    continue
                host = authority.split(":")[0].lower().rstrip(".,;")
                if host in cloud_share_hosts.get(rel_posix, set()):
                    continue
                if host not in allowed_hosts and not host.endswith((".test", ".example", ".invalid")):
                    self.fail(f"{rel_posix}: unlisted network host {host!r} in {match.group(0)!r}")

    def test_native_refactor_guardrails(self) -> None:
        dock_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFloatingDockView.swift").read_text(encoding="utf-8")
        self.assertNotIn("expandedGroupView", dock_src, "Intermediate expandedGroupView wrapper breaks iOS 26 UIGlassContainerEffect optical merging")
        self.assertNotIn("private let selectionLensView", dock_src, "Flat gray selectionLensView must not return to MarcoFloatingDockView")
        self.assertNotIn("shadowOpacity = 0.42", dock_src, "Dark drop shadows must not return to Liquid Glass Dock")
        self.assertIn("showsMenuAsPrimaryAction = true", dock_src, "Collapsed logo button must open native bubble UIMenu")

        root_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift").read_text(encoding="utf-8")
        self.assertIn("UITabBarController", root_src, "iPhone shell must use real UITabBarController")
        self.assertIn(".formSheet", root_src, "iPad Settings must present as centered .formSheet modal")

        card_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterCardCell.swift").read_text(encoding="utf-8")
        self.assertNotIn("UIVisualEffectView", card_src, "PosterCardCell/LandscapeCardCell must not allocate per-cell UIVisualEffectView blurs")

        # Verify custom gradient & 14-brand vector icon sources exist
        self.assertTrue((IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoGradientViews.swift").is_file())
        self.assertTrue((IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoResourceBrandIcons.swift").is_file())

        # V3 guardrails: Home Rex seamless fusion & borderless top feather (zero blur header / bottom dissolve seam)
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn("bottomDissolveLayer", home_src, "HomeViewController must not reintroduce per-cell bottomDissolveLayer seam")
        self.assertNotIn("headerBlurView", home_src, "HomeViewController must not mount a top headerBlurView bar")
        self.assertNotIn("headerHairline", home_src, "HomeViewController must not mount a top headerHairline separator")
        self.assertIn("CinemaDepthTitleView", home_src, "HomeViewController hero must mount CinemaDepthTitleView")
        self.assertIn("topEdgeFeatherLayer", home_src, "HomeViewController must use hairline-free topEdgeFeatherLayer")

        # V3 guardrails: Rex sculpted 4 tab icons & oversized protruding Liquid Glass scrubbing loupe
        self.assertIn("MarcoRexSculptedTabIconView", dock_src, "MarcoFloatingDockView must use MarcoRexSculptedTabIconView for left 4 tabs")
        self.assertIn("scrubbingLoupeShadowView", dock_src, "MarcoFloatingDockView must expose oversized protruding scrubbingLoupeShadowView")
        self.assertIn("cancelsTouchesInView = false", dock_src, "Dock long-press recognizer must keep cancelsTouchesInView = false for immediate scrubbing")

        # V3 guardrails: required native core & UI feature modules exist
        v3_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Parser" / "JarDexAnalyzer.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "AppGetNativeClient.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskSearchSource.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "MacCmsHtmlFallbackSource.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "CinemaDepthTitleView.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "StudioRibbonHelixViewController.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoInlinePageHeaderView.swift",
        )
        for v3_src in v3_required_sources:
            self.assertTrue(v3_src.is_file(), f"Missing required V3 source file: {v3_src.relative_to(IOS_DIR)}")

        # V4 guardrails: upright MPV OpenGL FBO, single-plane cinema title, borderless helix/curated,
        # ambient glow cleanup, async AVAsset legible track loading, and V4 sync/test modules
        mpv_bridge_src = (
            IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm"
        ).read_text(encoding="utf-8")
        self.assertIn("int flipY = 0;", mpv_bridge_src, "MMMpvNativeBridge.mm must keep int flipY = 0; for upright video frames")
        self.assertNotIn("int flipY = 1;", mpv_bridge_src, "MMMpvNativeBridge.mm must NOT invert frames with int flipY = 1;")

        depth_title_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "CinemaDepthTitleView.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn("midgroundShadowContainer", depth_title_src, "CinemaDepthTitleView must not reintroduce ghosted midgroundShadowContainer")
        self.assertNotIn("shadowImageView", depth_title_src, "CinemaDepthTitleView must not reintroduce duplicated shadowImageView")

        helix_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "StudioRibbonHelixViewController.swift"
        ).read_text(encoding="utf-8")
        for edge_layer in ("leftEdgeLayer", "rightEdgeLayer", "bottomEdgeLayer"):
            self.assertNotIn(edge_layer, helix_src, f"StudioRibbonHelixViewController must not reintroduce {edge_layer} bezel border")

        curated_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "CuratedDiscoveryViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn("headerBlurBackdrop", curated_src, "CuratedDiscoveryViewController must not mount headerBlurBackdrop")

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            '"环境光晕（Ambient Mesh Glow）"',
            settings_detail_src,
            "SettingsDetailViewControllers must not expose removed Ambient Mesh Glow section",
        )
        self.assertNotIn(
            "ambientThemeLabels",
            settings_detail_src,
            "SettingsDetailViewControllers must not reintroduce ambientThemeLabels",
        )

        av_engine_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoAvPlayerEngine.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            '"availableMediaCharacteristicsWithMediaSelectionOptions"',
            av_engine_src,
            "MarcoAvPlayerEngine must load/check availableMediaCharacteristicsWithMediaSelectionOptions asynchronously",
        )
        open_sig_idx = av_engine_src.find("public func open(")
        self.assertNotEqual(open_sig_idx, -1, "MarcoAvPlayerEngine must define public func open(")
        open_tail_stripped = _strip_swift_strings_and_comments(av_engine_src[open_sig_idx:])
        open_brace_idx = open_tail_stripped.find("{")
        self.assertNotEqual(open_brace_idx, -1, "Could not locate opening brace of MarcoAvPlayerEngine.open(")
        brace_depth = 0
        open_end_idx = -1
        for char_idx in range(open_brace_idx, len(open_tail_stripped)):
            ch = open_tail_stripped[char_idx]
            if ch == "{":
                brace_depth += 1
            elif ch == "}":
                brace_depth -= 1
                if brace_depth == 0:
                    open_end_idx = char_idx + 1
                    break
        self.assertNotEqual(open_end_idx, -1, "Could not locate closing brace of MarcoAvPlayerEngine.open(")
        open_body = open_tail_stripped[open_brace_idx:open_end_idx]
        self.assertNotIn(
            "refreshSelectedLegibleTrackCapability(for: item)",
            open_body,
            "MarcoAvPlayerEngine.open( must NOT synchronously call refreshSelectedLegibleTrackCapability(for: item)",
        )
        self.assertNotIn(
            "refreshSelectedLegibleTrackCapability(",
            open_body,
            "MarcoAvPlayerEngine.open( must NOT synchronously invoke refreshSelectedLegibleTrackCapability(",
        )

        v4_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskCredentialSyncBridge.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V4PolishAndSyncTests.swift",
        )
        for v4_src in v4_required_sources:
            self.assertTrue(v4_src.is_file(), f"Missing required V4 source file: {v4_src.relative_to(IOS_DIR)}")

        # V5 guardrails: 4-tier zero-toast engine, shared session/prewarmer, Dynamic Island docking & transition,
        # CircularPokerDeckSwitcherView studio gallery, clean curated discovery & home top bar pills
        v5_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DynamicIslandDockingMath.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlaybackStreamPrewarmer.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoSharedPlaybackSession.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "DynamicIslandDetailTransition.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V5ArchitectureAndRoutingTests.swift",
        )
        for v5_src in v5_required_sources:
            self.assertTrue(v5_src.is_file(), f"Missing required V5 source file: {v5_src.relative_to(IOS_DIR)}")

        cinema_player_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            "AVPlayer 无法解码，已自动切换至 libmpv",
            cinema_player_src,
            "CinemaPlayerViewController must perform zero-toast silent tier escalation",
        )

        self.assertNotIn(
            "双指捏合缩放 · 上下滑动旋展",
            helix_src,
            "StudioRibbonHelixViewController must not render removed gesture hint text",
        )
        self.assertNotIn(
            "hintPill",
            helix_src,
            "StudioRibbonHelixViewController must not reintroduce hintPill overlay",
        )
        self.assertIn(
            "StudioLensDialSwitcherView",
            helix_src,
            "StudioRibbonHelixViewController must use V6 StudioLensDialSwitcherView",
        )
        self.assertNotIn(
            "CircularPokerDeckSwitcherView",
            helix_src,
            "StudioRibbonHelixViewController must not retain removed CircularPokerDeckSwitcherView",
        )

        # V6 guardrails: two-stage detail, streaming proxy, orientation arbitration, URL schemes & AI precision subtitles
        v6_required_sources = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "PlaybackRouteControlCardView.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V6MasterArchitectureTests.swift",
        )
        for v6_src in v6_required_sources:
            self.assertTrue(v6_src.is_file(), f"Missing required V6 source file: {v6_src.relative_to(IOS_DIR)}")

        proxy_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "LocalHeaderProxyServer.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("proxyLeafFileName", proxy_src, "LocalHeaderProxyServer must use proxyLeafFileName to prevent fake .m3u8 suffix")
        self.assertIn("URLSessionDataDelegate", proxy_src, "LocalHeaderProxyServer must use URLSessionDataDelegate streaming forwarding")

        app_delegate_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "AppDelegate.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "supportedInterfaceOrientationsFor",
            app_delegate_src,
            "AppDelegate must implement global supportedInterfaceOrientationsFor window arbitration",
        )

        ai_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiService.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "AiSubtitleRefinementService",
            ai_src,
            "AiService must provide AiSubtitleRefinementService for AI precision subtitle replacement and incomplete overwrite",
        )

        self.assertNotIn(
            "3D 螺旋画廊",
            curated_src,
            "CuratedDiscoveryViewController must not expose removed 3D 螺旋画廊 button",
        )
        self.assertNotIn(
            "helixPill",
            curated_src,
            "CuratedDiscoveryViewController must not reintroduce helixPill",
        )
        self.assertNotIn(
            "launchStudioHelix",
            curated_src,
            "CuratedDiscoveryViewController must not reintroduce launchStudioHelix",
        )

        self.assertIn('"多仓"', home_src, 'HomeViewController must keep compact "多仓" top pill')
        self.assertIn('"源管理"', home_src, 'HomeViewController must keep compact "源管理" top pill')
        self.assertIn('"配置"', home_src, 'HomeViewController must keep compact "配置" top pill')
        self.assertNotIn(
            "private let detailButton",
            home_src,
            "HomeViewController must not reintroduce removed private let detailButton",
        )

        fav_overlay_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "FavoritePostcardFlightOverlay.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "favoriteExpandedCapsuleRect",
            fav_overlay_src,
            "FavoritePostcardFlightOverlay must anchor expanded toast via DynamicIslandDockingMath.favoriteExpandedCapsuleRect",
        )

        # V7 guardrails: singleton storage unification, bounded TMDB coordinator, zero-CTA Home Hero + radial glow,
        # prewarmer liveness handoff, MPV/AVPlayer diagnostics, QuickJS immediate abort & 11-drive CatPaw iOS patches
        v7_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "DeviceTiltParallaxDriver.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V7PerfPlaybackAndCookieSyncTests.swift",
        )
        for v7_src in v7_required_sources:
            self.assertTrue(v7_src.is_file(), f"Missing required V7 source file: {v7_src.relative_to(IOS_DIR)}")

        # Rex V7 3-plane 120Hz pure-GPU parallax, textless key art & logo ranking guardrails
        self.assertIn(
            "applyPlane2Motion",
            depth_title_src,
            "CinemaDepthTitleView must implement applyPlane2Motion for Plane 2 3-plane parallax",
        )
        tmdb_coord_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "selectBestTextlessKeyArtPath",
            tmdb_coord_src,
            "TmdbNetworkCoordinator must implement selectBestTextlessKeyArtPath for clean key art selection",
        )
        self.assertIn(
            "fetchTmdbCleanTextlessKeyArtUrl",
            tmdb_coord_src,
            "TmdbNetworkCoordinator must expose fetchTmdbCleanTextlessKeyArtUrl for clean key art fetch",
        )
        title_logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "rankTmdbLogoFilePaths",
            title_logo_src,
            "StylizedTitleLogoService must implement rankTmdbLogoFilePaths for TMDB logo ranking",
        )
        self.assertIn(
            "applyThreePlaneParallax",
            home_src,
            "HomeViewController must implement applyThreePlaneParallax for 3-plane Hero parallax",
        )
        self.assertIn(
            "prefetchAdjacentHeroSlides",
            home_src,
            "HomeViewController must implement prefetchAdjacentHeroSlides for adjacent Hero slide preloading",
        )
        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "applyDetailThreePlaneParallax",
            detail_src,
            "VideoDetailViewController must implement applyDetailThreePlaneParallax for Stage-1 vertical parallax",
        )
        self.assertIn(
            "cachedTextlessKeyArt",
            detail_src,
            "VideoDetailViewController must check cachedTextlessKeyArt for clean textless Hero key art",
        )

        app_state_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "AppStateStore.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "IOSStorageManager.shared",
            app_state_src,
            "AppStateStore must unify on IOSStorageManager.shared singleton",
        )
        self.assertNotIn(
            "let storage = IOSStorageManager()",
            app_state_src,
            "AppStateStore must NOT instantiate a second IOSStorageManager()",
        )

        self.assertIn(
            "editorialBackdropGlowLayer",
            home_src,
            "HomeViewController hero must retain editorialBackdropGlowLayer optical cushion",
        )
        self.assertNotIn(
            "marco.home.hero.play_button",
            home_src,
            "V7 HomeViewController hero must NOT mount removed marco.home.hero.play_button CTA",
        )

        prewarmer_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlaybackStreamPrewarmer.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "hasActiveSession",
            prewarmer_src,
            "PlaybackStreamPrewarmer must validate headerProxy.hasActiveSession liveness",
        )
        self.assertIn(
            "hasActiveResource",
            prewarmer_src,
            "PlaybackStreamPrewarmer must validate rangeProxy.hasActiveResource liveness",
        )

        mpv_metal_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "demuxer-lavf-o",
            mpv_metal_src,
            "MarcoMpvMetalView must configure demuxer-lavf-o network reconnect options",
        )
        self.assertIn(
            "cache-pause-initial",
            mpv_metal_src,
            "MarcoMpvMetalView must configure cache-pause-initial for steady initial buffering",
        )

        self.assertIn(
            "AVPlayerItemNewErrorLogEntry",
            av_engine_src,
            "MarcoAvPlayerEngine must observe AVPlayerItemNewErrorLogEntry for stream failure diagnostics",
        )

        qjs_bridge_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "JavaScript" / "QuickJSBridge.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "signalImmediateAbort",
            qjs_bridge_src,
            "QuickJSBridge must expose signalImmediateAbort for instant JS cancellation/teardown",
        )

        catpaw_synced_dir = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "catpaw"
        catpaw_host_src = (catpaw_synced_dir / "host.cjs").read_text(encoding="utf-8")
        self.assertIn(
            "'pikpak'",
            catpaw_host_src,
            "Synced catpaw/host.cjs must include 'pikpak' in 11-drive credential sync",
        )
        self.assertIn(
            "initedSpiders.clear()",
            catpaw_host_src,
            "Synced catpaw/host.cjs must clear initedSpiders when pan credentials reload",
        )

        for local_intercept_name in ("drpy-http.cjs", "fetch.cjs"):
            local_intercept_src = (catpaw_synced_dir / local_intercept_name).read_text(encoding="utf-8")
            self.assertIn(
                "9978",
                local_intercept_src,
                f"Synced catpaw/{local_intercept_name} must intercept loopback :9978 /file/ virtual config URLs",
            )
            self.assertIn(
                "/file/",
                local_intercept_src,
                f"Synced catpaw/{local_intercept_name} must intercept /file/ virtual config path",
            )
            self.assertIn(
                "clan://",
                local_intercept_src,
                f"Synced catpaw/{local_intercept_name} must intercept clan:// virtual config URLs",
            )

        for pan_adapter_name in ("drpy-wex-pan-adapter.cjs", "drpy-fty-pan-adapter.cjs"):
            pan_adapter_src = (catpaw_synced_dir / pan_adapter_name).read_text(encoding="utf-8")
            self.assertIn(
                "guangyapan",
                pan_adapter_src,
                f"Synced catpaw/{pan_adapter_name} must recognize guangyapan cloud share URLs",
            )
            self.assertIn(
                "mypikpak",
                pan_adapter_src,
                f"Synced catpaw/{pan_adapter_name} must recognize mypikpak cloud share URLs",
            )

        # Verify Info.plist generator keeps 120Hz ProMotion, photo library description & all native netdisk URL schemes
        prep_src = (IOS_DIR / "prepare_ios.py").read_text(encoding="utf-8")
        self.assertIn("CADisableMinimumFrameDurationOnPhone", prep_src)
        self.assertIn("NSPhotoLibraryUsageDescription", prep_src)
        info_plist = plistlib.loads((prepare_ios.RUNNER_DIR / "Info.plist").read_bytes())
        self.assertIn("NSPhotoLibraryUsageDescription", info_plist)
        schemes = set(info_plist.get("LSApplicationQueriesSchemes", []))
        for required_scheme in (
            "qklink", "quark", "uclink", "ucbrowser",
            "smartdrive", "alipan", "aliyundrive",
            "bdnetdisk", "baiduyun", "oof", "115", "thunder",
        ):
            self.assertIn(required_scheme, schemes, f"Missing required netdisk URL scheme {required_scheme!r} in Info.plist")

        # V9 guardrails: UHD orientation gate, SVG->PNG & Vision Chinese script verifier,
        # SourceHealthProbeService, SitePicker verify/clean UI, Helix ClearLogo & 120Hz Hardcover resident pool
        v9_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "SourceHealthProbeService.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V9UhdClearLogoAndSourceCompatTests.swift",
        )
        for v9_src in v9_required_sources:
            self.assertTrue(v9_src.is_file(), f"Missing required V9 source file: {v9_src.relative_to(IOS_DIR)}")

        self.assertIn("LogoScriptVerifier", title_logo_src, "StylizedTitleLogoService must define LogoScriptVerifier")
        self.assertIn("rewriteTmdbLogoPathForCdn", title_logo_src, "StylizedTitleLogoService must define rewriteTmdbLogoPathForCdn for .svg -> .png")
        poster_loader_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("isAcceptableKeyArtDimensions", poster_loader_src, "PosterImageLoader must enforce isAcceptableKeyArtDimensions")
        site_picker_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "SitePickerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("marco.sitepicker.verify_all_button", site_picker_src, "SitePickerViewController must expose verify_all_button")
        self.assertIn("marco.sitepicker.one_click_clean_button", site_picker_src, "SitePickerViewController must expose one_click_clean_button")
        self.assertIn("CinemaDepthTitleView", helix_src, "StudioRibbonHelixViewController must mount CinemaDepthTitleView")
        self.assertIn("residentPlates", curated_src, "CuratedHardcoverDeckStageView must use residentPlates pool")
        self.assertNotIn("bindVisiblePlates()", curated_src, "CuratedHardcoverDeckStageView must abolish bindVisiblePlates() full rebind")

        # Reject invalid / iOS 15-only SF Symbols across UI layer (outside MarcoDesignTokens fallback map)
        banned_symbols = (
            '"sparkles.tv.fill"',
            '"arrow.triangle.2.circlepath.icloud.fill"',
            '"film.stack.fill"',
            '"square.3.layers.3d"',
            '"gauge.medium"',
            '"tv.badge.wifi"',
            '"opticaldisc.fill"',
            '"folder.badge.gearshape"',
            '"line.3.horizontal.decrease"',
            '"line.3.horizontal.decrease.circle"',
            '"person.wave.2"',
            '"play.square.stack.fill"',
            '"rectangle.portrait.and.arrow.right"',
            '"lock.badge.plus"',
        )
        ui_root = IOS_DIR / "Sources" / "MarcoMovieIOS"
        for sf in sorted(ui_root.rglob("*.swift")):
            if sf.name == "MarcoDesignTokens.swift":
                continue
            rel = sf.relative_to(IOS_DIR)
            for idx, raw_line in enumerate(sf.read_text(encoding="utf-8").splitlines(), start=1):
                code_line = raw_line.split("//", 1)[0]
                for sym in banned_symbols:
                    if sym in code_line:
                        self.fail(f"{rel}:{idx}: banned iOS 15+ / invalid SF Symbol {sym}")

        # V10 guardrails: upright portrait verifier, v2 key-art cache schema, ClearLogo OCR & monochrome dark invert,
        # SitePicker leading circle & abnormal filter, Privacy dual-profile & Settings one-click outer import
        upright_verifier_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "PortraitUprightVerifier.swift"
        self.assertTrue(upright_verifier_path.is_file(), "Missing required V10 source file: PortraitUprightVerifier.swift")
        upright_verifier_src = upright_verifier_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", upright_verifier_src),
            "PortraitUprightVerifier.swift must remain strictly UIKit-free",
        )

        self.assertIn("marco.poster.keyart_cache_schema_v2", poster_loader_src, "PosterImageLoader must define key-art cache schema v2 key")
        self.assertIn("PortraitUprightVerifier", poster_loader_src, "PosterImageLoader must integrate PortraitUprightVerifier")

        self.assertIn("LogoTitleContentVerifier", title_logo_src, "StylizedTitleLogoService must define LogoTitleContentVerifier")
        self.assertIn("marco.clearlogo.cache_schema_version", title_logo_src, "StylizedTitleLogoService must define cache_schema_version key")
        self.assertNotIn("resolveFromSo360", title_logo_src, "StylizedTitleLogoService must not retain removed resolveFromSo360")
        self.assertNotIn("resolveFromBaidu", title_logo_src, "StylizedTitleLogoService must not retain removed resolveFromBaidu")

        self.assertIn("monochromeDarkInvert", depth_title_src, "CinemaDepthTitleView must define monochromeDarkInvert optical treatment")
        self.assertIn("analyzeLogoColorMetrics", depth_title_src, "CinemaDepthTitleView must define analyzeLogoColorMetrics")
        self.assertNotIn("midgroundShadowContainer", depth_title_src, "CinemaDepthTitleView must keep zero midgroundShadowContainer")
        self.assertNotIn("shadowImageView", depth_title_src, "CinemaDepthTitleView must keep zero shadowImageView")

        self.assertIn("marco.sitepicker.row_leading_select_button", site_picker_src, "SitePickerViewController must expose row_leading_select_button")
        self.assertIn("marco.sitepicker.filter_abnormal_button", site_picker_src, "SitePickerViewController must expose filter_abnormal_button")

        storage_mgr_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Storage" / "IOSStorageManager.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("importOuterSettingsIntoPrivacySpace", storage_mgr_src, "IOSStorageManager must expose importOuterSettingsIntoPrivacySpace")
        self.assertIn("private_preferences.json", storage_mgr_src, "IOSStorageManager must isolate private preferences in private_preferences.json")

        settings_split_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsSplitViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "marco.privacy.import_outer_settings_button",
            settings_split_src,
            "SettingsSplitViewController must mount marco.privacy.import_outer_settings_button",
        )

    def test_v14_pad_duo_uhd_episode_netdisk_guardrails(self) -> None:
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        objects = pbx["objects"]
        referenced_paths = {
            obj.get("path")
            for obj in objects.values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        v14_required_sources = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "CanonicalTitleCleaner.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoDevicePosture.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoVerticalSideDockView.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoPadTopTabBarView.swift",
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SourceResourceTitleBarView.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "CanonicalTitleCleanerTests.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "DuoPostureAndVerticalDockTests.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "FranchiseAttributionAndTmdbClearLogoTests.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "NetdiskShareCookiePasscodeAndBili412Tests.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "NetdiskHeaderPolicyAndRangeProxyTests.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "QuarkAndCloudShareUrlUnwrapTests.swift",
        )
        for v14_src in v14_required_sources:
            self.assertTrue(v14_src.is_file(), f"Missing required V14 source file: {v14_src.relative_to(IOS_DIR)}")
            rel_path = f"../{v14_src.relative_to(IOS_DIR).as_posix()}"
            self.assertIn(rel_path, referenced_paths, f"{rel_path} missing from generated project.pbxproj")

        curated_disc_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "CuratedDiscoveryService.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("FranchiseAttributionEngine", curated_disc_src)
        self.assertIn("marco_curated_discovery_v2.json", curated_disc_src)

        guard_host_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "JavaScript" / "DrpyGuardHost.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"v2"', guard_host_src, "DrpyGuardHost must bump extractCacheVersion to v2")

        mpv_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("proportionalPixelDrawableSize", mpv_view_src)
        self.assertIn("computeVertexViewportScale", mpv_view_src)

        logo_svc_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn("/t/p/w1280\\(cdnPath)", logo_svc_src, "TMDB ClearLogo must use /t/p/original instead of invalid /t/p/w1280")
        self.assertIn("/t/p/original\\(cdnPath)", logo_svc_src)

        cleaner_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "CanonicalTitleCleaner.swift"
        ).read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", cleaner_src),
            "CanonicalTitleCleaner.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            "extractLookupCandidates",
            cleaner_src,
            "CanonicalTitleCleaner must expose extractLookupCandidates",
        )

        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", duo_math_src),
            "DuoPostureLayoutMath.swift must remain strictly UIKit-free for macOS swift test",
        )
        for required_posture in (
            "case duoOuterCompact",
            "case duoInnerLandscape",
            "case duoInnerPortrait",
            "case duoPartiallyFolded",
        ):
            self.assertIn(
                required_posture,
                duo_math_src,
                f"DuoPostureLayoutMath must define {required_posture}",
            )

        # V14 iPad Top Floating Liquid Glass Capsule & iPhone Duo Vertical Side Dock (zero legacy sidebar / UISplitViewController)
        root_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            "SidebarNavigationViewController",
            root_src,
            "RootNavigationCoordinator must not reference removed SidebarNavigationViewController",
        )
        self.assertNotIn(
            "UISplitViewController",
            root_src,
            "RootNavigationCoordinator must not mount legacy UISplitViewController sidebar",
        )
        self.assertIn(
            "MarcoPadTopTabBarView",
            root_src,
            "RootNavigationCoordinator must mount MarcoPadTopTabBarView for iPad & Duo top navigation",
        )
        self.assertIn(
            "MarcoVerticalSideDockView",
            root_src,
            "RootNavigationCoordinator must mount MarcoVerticalSideDockView for V21 .duoInnerLandscape right vertical dock",
        )

        # V14 Home Hero clipping, clean .groupPaging, and zero sidebar toggle chrome
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            "sidebarToggleGlass",
            home_src,
            "HomeViewController must not retain removed sidebarToggleGlass button",
        )
        self.assertNotIn(
            ".groupPagingCentered",
            home_src,
            "HomeViewController Hero section must use .groupPaging instead of .groupPagingCentered",
        )
        self.assertIn(
            ".groupPaging",
            home_src,
            "HomeViewController Hero section must configure .groupPaging orthogonal scrolling",
        )
        self.assertIn(
            "clipsToBounds = true",
            home_src,
            "HomeViewController Hero slide cell must clip bounds to prevent adjacent title/artwork bleed",
        )

        # V14 ClearLogo Plane 2 ±96pt clamp & 0.75 off-screen fade threshold & clean fallback title
        depth_title_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "CinemaDepthTitleView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "max(-96",
            depth_title_src,
            "CinemaDepthTitleView must clamp horizontal Plane 2 travel within ±96pt",
        )
        self.assertIn(
            "0.75",
            depth_title_src,
            "CinemaDepthTitleView must enforce 0.75 progress fade-out threshold",
        )
        self.assertIn(
            "CanonicalTitleCleaner",
            depth_title_src,
            "CinemaDepthTitleView must use CanonicalTitleCleaner for clean fallback typography",
        )

        # V14 Uniform stadium episode pills (>= 54pt width, contentView.layoutIfNeeded, h * 0.5) & Stage 2 Netdisk recovery
        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "max(54",
            detail_src,
            "VideoDetailViewController episode pills must enforce minimum width max(54, ...)",
        )
        self.assertIn(
            "contentView.layoutIfNeeded()",
            detail_src,
            "EpisodeIndexPillCell.layoutSubviews must call contentView.layoutIfNeeded()",
        )
        self.assertIn(
            "h * 0.5",
            detail_src,
            "EpisodeIndexPillCell must compute deterministic capsule cornerRadius = h * 0.5",
        )
        split_mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "max(54",
            split_mini_src,
            "SplitMiniPlayerViewController episode pills must enforce minimum width max(54, ...)",
        )
        self.assertIn(
            "marco.stage2.netdisk_auth_overlay",
            split_mini_src,
            "SplitMiniPlayerViewController must expose marco.stage2.netdisk_auth_overlay for visual netdisk recovery",
        )
        self.assertIn(
            "isPlaceholderShareEpisode",
            split_mini_src,
            "SplitMiniPlayerViewController must expand placeholder share episodes on demand",
        )
        self.assertIn(
            "formatPlaybackFailureStatus",
            split_mini_src,
            "SplitMiniPlayerViewController must surface exact netdisk expired/passcode/quota reasons",
        )

        # V14 UHD Retina Hero original TMDB image tier & Netdisk third-party CDN/extension inference & Quark/Cms fallbacks
        tmdb_coord_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            'case heroOriginal = "original"',
            tmdb_coord_src,
            'TmdbNetworkCoordinator must define case heroOriginal = "original" for UHD Retina Hero posters',
        )
        range_proxy_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskRangeProxyServer.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "thirdPartyCloudCdnDomains",
            range_proxy_src,
            "NetdiskRangeProxyServer must define thirdPartyCloudCdnDomains",
        )
        self.assertIn(
            "inferMediaContentTypeAndExtension",
            range_proxy_src,
            "NetdiskRangeProxyServer must expose inferMediaContentTypeAndExtension",
        )
        quark_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "QuarkDriveClient.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "cleanOldestTempFiles",
            quark_src,
            "QuarkDriveClient must define cleanOldestTempFiles for 0000temp quota recovery",
        )
        cms_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CmsClient.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "resolveNetdiskFallbackTarget",
            cms_src,
            "CmsClient must define resolveNetdiskFallbackTarget for Spider /play native netdisk fallback",
        )

        # V14 Simulator verification runner must execute iPhone Duo posture pass (including outer & inner landscape vertical dock)
        sim_runner_src = (IOS_DIR / "run_ios_simulator_verify.py").read_text(encoding="utf-8")
        self.assertIn(
            "iphone_duo",
            sim_runner_src,
            "run_ios_simulator_verify.py must include the iphone_duo posture verification pass",
        )
        self.assertIn(
            "TEST_RUNNER_MARCO_SIM_POSTURE",
            sim_runner_src,
            "run_ios_simulator_verify.py must pass TEST_RUNNER_MARCO_SIM_POSTURE to xcodebuild",
        )
        self.assertIn(
            "23_duo_outer_vertical_dock.png",
            sim_runner_src,
            "run_ios_simulator_verify.py must verify Duo Outer vertical dock screenshot",
        )
        self.assertIn(
            "24_duo_inner_landscape_vertical_dock.png",
            sim_runner_src,
            "run_ios_simulator_verify.py must verify Duo Inner Landscape vertical dock screenshot",
        )

    def test_v16_source_hero_kuaiying_hud_and_dolby_guardrails(self) -> None:
        """V16 regression guardrails for CatPaw/Guard, Hero UHD & ClearLogo race, Kuaiying mini-player recovery, HUD zero-flicker, and Dolby Vision."""
        # Version & Bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)

        # Task 1: CatPaw sandbox migration, installer, self-heal, HTTP T4 GET, Guard aliases & probe timeout
        catpaw_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Runtimes" / "CatpawSourceHost.swift"
        ).read_text(encoding="utf-8")
        for symbol in (
            "func migrateLegacyBundlesIfNeeded(",
            "static func isBundle(",
            "func installBundle(",
            "func healMissingBundleIfNeeded(",
            "func resolveLocalProxyUrl(",
            "inFlightHeals",
        ):
            self.assertIn(symbol, catpaw_src, f"CatpawSourceHost.swift missing {symbol}")

        cms_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CmsClient.swift"
        ).read_text(encoding="utf-8")
        for symbol in (
            "isCatPawHttpT4Api",
            "mmpaw://play?",
            "ChecksumSource.deriveScriptUrlFromMd5",
            "isGuardPortedSource",
            "netdiskLinePlayabilityTier",
            "isGuestPlayableNetdiskDrive",
        ):
            self.assertIn(symbol, cms_src, f"CmsClient.swift missing {symbol}")

        parser_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Parser" / "CmsParser.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("CatpawSourceHost.isBundle", parser_src)

        models_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Models" / "MarcoModels.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "csp_hanmiguard",
            "wexhanxiaoquan-v1",
            "csp_yitingguard",
            "yueting-v1",
            "csp_ainewlibvioguard",
            "csp_aipan1meguard",
            "csp_embyguard",
            "isExternalLibrarySite",
            "mmpaw://play?",
        ):
            self.assertIn(token, models_src, f"MarcoModels.swift missing {token}")

        csp_bridge_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Parser" / "CspBridge.swift"
        ).read_text(encoding="utf-8")
        for token in ("csp_newdoubanguard", "csp_biliysguard", "csp_biliguard", "isExternalLibrarySite"):
            self.assertIn(token, csp_bridge_src, f"CspBridge.swift missing {token}")

        html_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "MacCmsHtmlFallbackSource.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("guanying", html_src)
        self.assertIn("ainewguanying", html_src)

        netdisk_search_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskSearchSource.swift"
        ).read_text(encoding="utf-8")
        for token in ("aipan1me", "wexaiyueyue", "soaipansoo"):
            self.assertIn(token, netdisk_search_src, f"NetdiskSearchSource.swift missing {token}")

        probe_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "SourceHealthProbeService.swift"
        ).read_text(encoding="utf-8")
        for token in ("defaultHeavyRuntimeTimeoutSeconds", "10.0", "effectiveProbeTimeout", "requiresManualVerification"):
            self.assertIn(token, probe_src, f"SourceHealthProbeService.swift missing {token}")

        prep_src = (IOS_DIR / "prepare_ios.py").read_text(encoding="utf-8")
        self.assertIn("resolveShiftedExtWithNativeScan", prep_src)

        # Task 2: Hero UHD domestic direct upgrade & ClearLogo < 450ms Hedged Parallel Race
        poster_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("/view/photo/l/public/", poster_src)
        self.assertIn("https://movie.douban.com/", poster_src)
        self.assertIn("v.qq.com", poster_src)
        self.assertIn("baike.baidu.com", poster_src)
        self.assertIn("cn.bing.com", poster_src)
        self.assertIn("padMinUhdPixelWidth: Int = 1440", poster_src)

        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("0.22", home_src)
        self.assertIn("preferPortrait: self.isPortraitHeroLayout", home_src)

        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "authoritativePriorityWindowSeconds: TimeInterval = 0.22",
            "bingAuthoritativeGraceWaitSeconds: TimeInterval = 0.18",
            "wikimediaHardTimeoutSeconds: TimeInterval = 1.6",
            "raceClearLogoChannels",
            "scheduleBackgroundTmdbCacheRefresh",
            "isOverseasReachableForClearLogo",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing {token}")

        tmdb_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("clearLogoHardTimeoutSeconds: TimeInterval = 1.6", tmdb_src)
        self.assertIn("func isOverseasReachableForClearLogo(", tmdb_src)

        # Task 3: Kuaiying mini-player smart routing, failover, isStreamLoaded, error UI & RangeProxy throttling
        split_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "findNextPlayableFailoverLineIndex",
            "performSeamlessLineFailover",
            "miniPlaybackErrorOverlayView",
            "0.45",
            "avPlayerEngineDidBecomeReady",
            "mpvMetalViewDidLoadFile",
            "mpvMetalViewDidRenderFirstFrame",
            "presentTerminalMiniPlaybackError",
        ):
            self.assertIn(token, split_src, f"SplitMiniPlayerViewController.swift missing {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("netdiskLinePlayabilityTier", detail_src)
        self.assertIn("bestPlayableLineIndex", detail_src)

        shared_session_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoSharedPlaybackSession.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("mpvMetalView.requestRender()", shared_session_src)

        range_proxy_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskRangeProxyServer.swift"
        ).read_text(encoding="utf-8")
        for token in ("recommendedMaxWorkers", "singleConnectionDegradedCount", "isDegradedToSingleSequential"):
            self.assertIn(token, range_proxy_src, f"NetdiskRangeProxyServer.swift missing {token}")

        # Task 4: Cascading route sheet in-place update & scroll deferral + Cinema HUD lazy menus & auto-hide lock
        sheet_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaCascadingRouteSheetController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "depotChipButtonsById",
            "sourceChipButtonsById",
            "lineRowViewsByIndex",
            "UIView.performWithoutAnimation",
            "UIScrollViewDelegate",
            "isAnyScrollViewInteracting",
            "0.35",
            "scrollViewDidEndDragging",
            "scrollViewDidEndDecelerating",
        ):
            self.assertIn(token, sheet_src, f"CinemaCascadingRouteSheetController.swift missing {token}")

        cinema_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "UIDeferredMenuElement.uncached",
            "if #available(iOS 15.0, *)",
            "isHudAutoHideSuspended",
            "contextMenuInteraction(",
            "onCommit",
        ):
            self.assertIn(token, cinema_src, f"CinemaPlayerViewController.swift missing {token}")
        self.assertNotIn("rebuildMenus(", cinema_src, "CinemaPlayerViewController must remove high-frequency rebuildMenus() calls")

        # Task 5: Dolby Vision AVPlayer EDR routing & libmpv Metal IPT-PQ-C2 shader + bridge observation + FBO self-heal
        profiles_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlayerProfiles.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "struct DolbyVisionProfile5ColorMath",
            "func iptPqC2ToLmsPq(",
            "func pqEotf(",
            "func linearLmsToRgb(",
            "func toneMapHighlightKnee(",
        ):
            self.assertIn(token, profiles_src, f"PlayerProfiles.swift missing {token}")

        av_engine_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoAvPlayerEngine.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("if #available(iOS 17.0, *)", av_engine_src)
        self.assertIn("wantsExtendedDynamicRangeContent = true", av_engine_src)
        self.assertIn("avPlayerEngineDidBecomeReady", av_engine_src)
        self.assertIn("avPlayerEngineDidRenderFirstFrame", av_engine_src)

        mpv_bridge_src = (
            IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm"
        ).read_text(encoding="utf-8")
        for token in (
            "current-tracks/video/dolby-vision-profile",
            "current-tracks/video/codec",
            "video-params/primaries",
            "video-params/gamma",
            "video-params/colorlevels",
            "int flipY = 0;",
        ):
            self.assertIn(token, mpv_bridge_src, f"MMMpvNativeBridge.mm missing {token}")

        mpv_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isDolbyVisionProfile5",
            "wantsExtendedDynamicRangeContent",
            "MarcoMetalColorUniforms",
            "0.097569",
            "0.205226",
            "0.676890",
            "pendingDrawableRebuildAfterSmallBounds",
            "func requestRender()",
            "mpvMetalViewDidLoadFile",
            "mpvMetalViewDidRenderFirstFrame",
        ):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing {token}")

        # V16 Swift regression test file presence & coverage
        v16_test_path = (
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V16SourceHeroKuaiyingHudAndDolbyTests.swift"
        )
        self.assertTrue(v16_test_path.is_file(), "V16SourceHeroKuaiyingHudAndDolbyTests.swift must exist")
        v16_src = v16_test_path.read_text(encoding="utf-8")
        for test_fn in (
            "testCatPawMigrationBundleInstallMd5SelfHealAndHttpT4Protocol",
            "testGuardRawExtensionPreservationAliasesAndHealthProbeBudget",
            "testClearLogoHedgedParallelRaceSub500msAndWikimediaCircuitBreaker",
            "testKuaiyingSmartLinePriorityAndRangeProxyConcurrencyDegradation",
            "testDolbyVisionRoutingAndProfile5IptPqC2ShaderMathPrecision",
            "testCatVodSpideriosThreeEntryModesMd5FormatsCompanionConfigAndImageProxy",
        ):
            self.assertIn(test_fn, v16_src, f"V16 test file missing {test_fn}")

        # CatVodSpiderios .js.md5 / index.js / index.config.js & /imageProxy guardrails
        for token in (
            "enum ChecksumSource",
            "脚本 MD5 校验不一致，请稍后重试",
            "unwrapImageProxyUrl",
            "rewriteLoopbackToDurableCatpaw",
            "index.config.cjs",
            "CatVodSpider",
        ):
            self.assertIn(token, catpaw_src, f"CatpawSourceHost.swift missing {token}")
        self.assertIn("unwrapCatpawImageProxy", poster_src)
        self.assertIn("CatpawSourceHost.shared.resolveLocalProxyUrl", poster_src)
        cred_bridge_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskCredentialSyncBridge.swift"
        ).read_text(encoding="utf-8")
        for token in ('panDict["pan115"]', 'panDict["pan123"]', 'panDict["pan189"]', 'panDict["new139"]', 'panDict["thunder"]', '"refreshToken"'):
            self.assertIn(token, cred_bridge_src, f"NetdiskCredentialSyncBridge.swift missing {token}")
        self.assertIn("index.config.cjs", prep_src)
        self.assertIn("imageProxy", prep_src)
        self.assertIn("lrcproxy", prep_src)
        self.assertIn("collectConfigSites", prep_src)

        # Single-layer concentric capsule selection guardrails for MarcoPadTopTabBarView & MarcoVerticalSideDockView
        pad_tab_bar_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoPadTopTabBarView.swift"
        ).read_text(encoding="utf-8")
        vertical_dock_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoVerticalSideDockView.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn("button.isSelected = isSelected", pad_tab_bar_src)
        self.assertNotIn("searchButton.isSelected = isSelected", pad_tab_bar_src)
        self.assertNotIn("button.isSelected = isSelected", vertical_dock_src)
        self.assertNotIn("favoriteButton.isSelected = isFavorited", vertical_dock_src)
        for token in (
            "standardConcentricInset: CGFloat = 4.0",
            "compactDuoConcentricInset: CGFloat = 3.0",
            "automaticallyUpdatesConfiguration = false",
            "UIBackgroundConfiguration.clear()",
            "UIConfigurationColorTransformer",
            "searchSelectionIndicatorView",
            "pixelAligned(",
            "targetView.bounds.height * 0.5",
        ):
            self.assertIn(token, pad_tab_bar_src, f"MarcoPadTopTabBarView.swift missing {token}")
        for token in (
            "automaticallyUpdatesConfiguration = false",
            "UIBackgroundConfiguration.clear()",
            "UIConfigurationColorTransformer",
            "pixelAligned(",
            "targetView.bounds.height * 0.5",
        ):
            self.assertIn(token, vertical_dock_src, f"MarcoVerticalSideDockView.swift missing {token}")
        sim_tests_src = (
            IOS_DIR / "Tests" / "MarcoMovieIOSSimulatorTests" / "IOSSimulatorVerificationTests.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("testSim17_PadTopTabBarAndVerticalDockSingleLayerConcentricSelection", sim_tests_src)

    def test_v17_real_device_comprehensive_fixes_guardrails(self) -> None:
        """V17 real-device comprehensive fixes guardrails across Modules 1-6."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        objects = pbx["objects"]
        referenced_paths = {
            obj.get("path")
            for obj in objects.values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # Module 1: LoopbackTcpListener (NWListener acceptLocalOnly + BSD fallback) & zero requiredLocalEndpoint
        loopback_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "LoopbackTcpListener.swift"
        self.assertTrue(loopback_path.is_file(), "LoopbackTcpListener.swift must exist")
        self.assertIn(
            f"../{loopback_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "LoopbackTcpListener.swift must be referenced in project.pbxproj",
        )
        loopback_src = loopback_path.read_text(encoding="utf-8")
        for token in (
            "class LoopbackTcpListener",
            "acceptLocalOnly = true",
            "SOCK_STREAM",
            "SO_NOSIGPIPE",
        ):
            self.assertIn(token, loopback_src, f"LoopbackTcpListener.swift missing {token}")

        sources_root = IOS_DIR / "Sources"
        for swift_file in sources_root.rglob("*.swift"):
            text = swift_file.read_text(encoding="utf-8")
            self.assertNotIn(
                "requiredLocalEndpoint",
                text,
                f"Legacy requiredLocalEndpoint must not exist in {swift_file.relative_to(IOS_DIR)}",
            )

        for server_rel in (
            "Sources/MarcoIOSCore/Network/LocalHeaderProxyServer.swift",
            "Sources/MarcoIOSCore/Network/NetdiskRangeProxyServer.swift",
            "Sources/MarcoIOSCore/Runtimes/PythonSourceHost.swift",
            "Sources/MarcoIOSCore/Storage/LanConfigServer.swift",
            "Sources/MarcoIOSCore/MediaLibrary/Smb2Client.swift",
            "Sources/MarcoIOSCore/MediaLibrary/BlurayIsoProxy.swift",
        ):
            server_src = (IOS_DIR / server_rel).read_text(encoding="utf-8")
            self.assertIn("LoopbackTcpListener", server_src, f"{server_rel} must use LoopbackTcpListener")

        # Module 2: CatPaw checksum/install timeouts, official video HTML wrapper detection, Quark RFC3986 & H5 failover
        cms_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CmsClient.swift").read_text(encoding="utf-8")
        for token in (
            "checksumDownloadTimeoutSeconds",
            "catpawInstallTimeoutSeconds",
            "isOfficialVideoPageOrHtmlWrapper",
        ):
            self.assertIn(token, cms_src, f"CmsClient.swift missing {token}")

        quark_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "QuarkDriveClient.swift").read_text(encoding="utf-8")
        for token in ("rfc3986EncodeQueryComponent", "mobileH5UserAgent"):
            self.assertIn(token, quark_src, f"QuarkDriveClient.swift missing {token}")

        cloud_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CloudShareClient.swift").read_text(encoding="utf-8")
        self.assertIn("rfc3986EncodeQueryComponent", cloud_src, "CloudShareClient.swift missing rfc3986EncodeQueryComponent")

        # Module 3: 16-bit half-float EDR / HDR / Dolby Vision pipeline & hwdec-image-format=auto
        mpv_bridge_src = (IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm").read_text(encoding="utf-8")
        for token in ("kCVPixelFormatType_64RGBAHalf", "GL_RGBA16F"):
            self.assertIn(token, mpv_bridge_src, f"MMMpvNativeBridge.mm missing {token}")

        mpv_view_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift").read_text(encoding="utf-8")
        for token in (".rgba16Float", "target-prim", "kCVPixelFormatType_64RGBAHalf"):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing {token}")

        profiles_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlayerProfiles.swift").read_text(encoding="utf-8")
        self.assertIn("hdr-compute-peak", profiles_src, "PlayerProfiles.swift missing hdr-compute-peak")
        self.assertIn('"hwdec-image-format": "auto"', profiles_src, 'PlayerProfiles.swift must default hwdec-image-format to "auto"')
        self.assertNotIn('"hwdec-image-format": "nv12"', profiles_src, 'PlayerProfiles.swift must not force 8-bit "nv12"')

        # Module 4: iPad status-bar clearance, responsive shelves, Stage 2 rotation & zero manual Duo preview overrides
        duo_math_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift").read_text(encoding="utf-8")
        for token in (
            "padStatusBarClearance",
            "padTopCapsuleMinY",
            "homeHeaderLayout",
            "curatedTopicBentoColumns",
            "continueWatchingCardWidth",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing {token}")

        split_mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("transitionTargetSize", split_mini_src, "SplitMiniPlayerViewController.swift missing transitionTargetSize")

        for ui_rel in (
            "Sources/MarcoMovieIOS/App/AppStateStore.swift",
            "Sources/MarcoMovieIOS/App/RootNavigationCoordinator.swift",
            "Sources/MarcoMovieIOS/DesignSystem/MarcoFormFactorPostureCoordinator.swift",
            "Sources/MarcoMovieIOS/Features/Settings/SettingsDetailViewControllers.swift",
        ):
            ui_src = (IOS_DIR / ui_rel).read_text(encoding="utf-8")
            for forbidden in (
                "applyDuoPosturePreviewMode",
                "userPreferenceOverride",
                "显示姿态与折叠屏预览",
            ):
                self.assertNotIn(forbidden, ui_src, f"{ui_rel} must not contain removed {forbidden}")

        # Module 5: ClearLogo 100% OCR, festival watermark blacklist, Tencent/iQIYI parsers, schema v4, key-art v3 & 360 Baike verifier
        logo_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift").read_text(encoding="utf-8")
        for token in (
            '"电影节"',
            '"国际电影节"',
            "parseTencentOfficialLogoUrls",
            "parseIqiyiOfficialLogoUrls",
            "currentCacheSchemaVersion = 5",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing {token}")

        poster_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift").read_text(encoding="utf-8")
        for token in ("keyArtCacheSchemaV3UserDefaultsKey", "textless_v3|"):
            self.assertIn(token, poster_src, f"PosterImageLoader.swift missing {token}")

        episode_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "EpisodeScraperService.swift").read_text(encoding="utf-8")
        self.assertIn("verify360BaikeDocumentMatches", episode_src, "EpisodeScraperService.swift missing verify360BaikeDocumentMatches")

        # Module 6: TMDB no-VPN probe timeout (V25 raised from 1.8s to 3.2s)
        tmdb_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift").read_text(encoding="utf-8")
        self.assertIn(
            "noVpnDirectProbeTimeoutSeconds: TimeInterval = 3.2",
            tmdb_src,
            "TmdbNetworkCoordinator.swift must set noVpnDirectProbeTimeoutSeconds = 3.2",
        )

        # V17 Swift core & simulator regression test presence
        v17_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V17RealDeviceComprehensiveFixesTests.swift"
        self.assertTrue(v17_test_path.is_file(), "V17RealDeviceComprehensiveFixesTests.swift must exist")
        self.assertIn(
            f"../{v17_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V17RealDeviceComprehensiveFixesTests.swift must be referenced in project.pbxproj",
        )
        sim_tests_src = (
            IOS_DIR / "Tests" / "MarcoMovieIOSSimulatorTests" / "IOSSimulatorVerificationTests.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "testSim18_V17PadStatusBarClearanceResponsiveCardsStage2RotationAndMiniReturn",
            sim_tests_src,
            "IOSSimulatorVerificationTests.swift missing testSim18_V17PadStatusBarClearanceResponsiveCardsStage2RotationAndMiniReturn",
        )

    def test_v18_uc_dual_qr_subtitles_library_toggle_and_netdisk_parity_guardrails(self) -> None:
        """V18 regression guardrails for UC Dual QR, subtitle pipeline, mounted libraries toggle, and Quark/Baidu 0.7.12 parity."""
        # Version & Bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)

        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Single-domain ATS exception for api.extscreen.com in generated Info.plist
        info_plist_path = IOS_DIR / "RunnerProject" / "Info.plist"
        self.assertTrue(info_plist_path.is_file(), "RunnerProject/Info.plist must exist")
        info_plist = plistlib.loads(info_plist_path.read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")
        ats = info_plist.get("NSAppTransportSecurity") or {}
        exc_domains = ats.get("NSExceptionDomains") or {}
        extscreen_exc = exc_domains.get("api.extscreen.com") or {}
        self.assertTrue(
            extscreen_exc.get("NSExceptionAllowsInsecureHTTPLoads"),
            "Info.plist must allow insecure HTTP loads specifically for api.extscreen.com",
        )
        self.assertFalse(
            extscreen_exc.get("NSIncludesSubdomains", True),
            "Info.plist ATS exception for api.extscreen.com must keep NSIncludesSubdomains = False",
        )

        # 1B. UC Dual QR (PC Cookie + TV OpenAPI Token) & credential sync
        netdisk_svc_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskService.swift").read_text(encoding="utf-8")
        for token in (
            "struct UcDualCredential",
            "func parseUcDualCredential(",
            "func mergeUcDualCredential(",
            "func buildUcTvSignedHeaders(",
            "func startUcTvQrSession(",
            "func pollUcTvQrSession(",
            "func refreshUcTvToken(",
            'ucTvOpenApiHost = "open-api-drive.uc.cn"',
            'ucTvTokenExchangeHost = "api.extscreen.com"',
        ):
            self.assertIn(token, netdisk_svc_src, f"NetdiskService.swift missing {token}")

        config_vc_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "ConfigCenterViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "marco.config.uc.qr_cookie",
            "marco.config.uc.qr_tv_token",
            "mergeUcDualCredential",
            "startUcTvQrSession",
            "pollUcTvQrSession",
        ):
            self.assertIn(token, config_vc_src, f"ConfigCenterViewController.swift missing {token}")

        cred_bridge_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskCredentialSyncBridge.swift"
        ).read_text(encoding="utf-8")
        catpaw_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Runtimes" / "CatpawSourceHost.swift"
        ).read_text(encoding="utf-8")
        for token in ("Wex_ucpan_token", "Wex_ucpan_device_id", "uc_token", "uc_cookie"):
            self.assertIn(token, cred_bridge_src, f"NetdiskCredentialSyncBridge.swift missing {token}")
            self.assertIn(token, catpaw_src, f"CatpawSourceHost.swift missing {token}")
        self.assertIn("uc_token.txt", catpaw_src, "CatpawSourceHost.swift must write uc_token.txt")

        # 2. Subtitle selection, PingFang fonts, overlay visibility, charset decoding & netdisk companion subtitles
        mpv_hdr_src = (IOS_DIR / "Sources" / "MarcoNativeBridges" / "include" / "MMMpvNativeBridge.h").read_text(encoding="utf-8")
        mpv_mm_src = (IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm").read_text(encoding="utf-8")
        self.assertIn("resolvedSystemSubtitleFontsDirectory", mpv_hdr_src)
        for token in (
            "resolvedSystemSubtitleFontsDirectory",
            "PingFang.ttc",
            '"sub-fonts-dir"',
            '"osd-fonts-dir"',
            '"sub-text"',
        ):
            self.assertIn(token, mpv_mm_src, f"MMMpvNativeBridge.mm missing {token}")

        mpv_view_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift").read_text(encoding="utf-8")
        for token in ("onSubtitleTextChanged", "func setSubtitleVisibility("):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing {token}")

        av_engine_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoAvPlayerEngine.swift").read_text(encoding="utf-8")
        for token in (
            "pendingSubtitleSelectionId",
            "legibleTrackConfirmedText && !legibleTrackConfirmedNonText",
        ):
            self.assertIn(token, av_engine_src, f"MarcoAvPlayerEngine.swift missing {token}")
        self.assertNotIn("0x73747070", av_engine_src, "MarcoAvPlayerEngine must not classify stpp as static textSubTypes")

        cinema_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift").read_text(encoding="utf-8")
        for token in (
            "func ensureSubtitleOverlayVisible()",
            "UIDocumentPickerViewController",
            "SubtitleDocumentCodec.decodeSubtitleData",
            "resolveExternalSubtitleTrack",
            "setSuppressNativeSubtitleRendering(false",
            "onSubtitleTextChanged",
        ):
            self.assertIn(token, cinema_src, f"CinemaPlayerViewController.swift missing {token}")

        ai_svc_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiService.swift").read_text(encoding="utf-8")
        for token in ("func decodeSubtitleData(", "GB_18030_2000", "CFStringEncodings.big5"):
            self.assertIn(token, ai_svc_src, f"AiService.swift missing {token}")

        cms_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CmsClient.swift").read_text(encoding="utf-8")
        self.assertIn("func resolveExternalSubtitleTrack(", cms_src)
        resolver_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetdiskShareResolver.swift").read_text(encoding="utf-8")
        self.assertIn("func resolveSubtitleTrack(", resolver_src)

        # 3. "我的资源库" home visibility toggle & section ordering
        models_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Models" / "MarcoModels.swift").read_text(encoding="utf-8")
        for token in (
            "var showMountedLibraries: Bool",
            '"mounted_libraries"',
            "func effectiveHomeSectionOrder()",
            "func normalizedHomeSectionOrderForEditor()",
            "func setMountedLibrariesVisibleOnHome(",
        ):
            self.assertIn(token, models_src, f"MarcoModels.swift missing {token}")

        storage_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Storage" / "IOSStorageManager.swift").read_text(encoding="utf-8")
        self.assertIn("next.showMountedLibraries = preferencesCache.showMountedLibraries", storage_src)

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("marco.settings.home.show_mounted_libraries", settings_detail_src)
        self.assertIn("首页显示「我的资源库」", settings_detail_src)

        home_order_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "HomeSectionsOrderViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"mounted_libraries"', home_order_src)
        self.assertIn("prefs.showMountedLibraries", home_order_src)

        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in ("effectiveHomeSectionOrder()", "isMountedLibrariesVisibleOnHome", "setMountedLibrariesVisibleOnHome(false)"):
            self.assertIn(token, home_src, f"HomeViewController.swift missing {token}")

        # 4. Quark & Baidu 0.7.12 parity + PlaybackStreamPrewarmer netdisk transfer guard
        quark_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "QuarkDriveClient.swift").read_text(encoding="utf-8")
        for token in (
            "shareFileTokenCache",
            "validatedSessionCache",
            "tempDirFidCache",
            "func clearCaches()",
            "func resolveSubtitleDownload(",
        ):
            self.assertIn(token, quark_src, f"QuarkDriveClient.swift missing {token}")

        cloud_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CloudShareClient.swift").read_text(encoding="utf-8")
        for token in (
            "tryResolveUcTvOpenApi",
            "resolveBaiduOfficialTransferFallback",
            "/api/filemetas",
            "M3U8_AUTO_4K",
            "func resolveSubtitleDownload(",
            "func clearCaches()",
        ):
            self.assertIn(token, cloud_src, f"CloudShareClient.swift missing {token}")

        prewarmer_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlaybackStreamPrewarmer.swift").read_text(encoding="utf-8")
        self.assertIn("func isNetdiskTransferStream(", prewarmer_src)

        for detail_rel in (
            "Sources/MarcoMovieIOS/Features/Detail/SplitMiniPlayerViewController.swift",
            "Sources/MarcoMovieIOS/Features/Detail/VideoDetailViewController.swift",
        ):
            detail_src = (IOS_DIR / detail_rel).read_text(encoding="utf-8")
            self.assertIn("isNetdiskTransferStream", detail_src, f"{detail_rel} must guard prewarmer against netdisk streams")

        # 5. V18 Swift unit test presence & project.pbxproj registration
        v18_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V18UcSubtitlesLibraryAndNetdiskParityTests.swift"
        self.assertTrue(v18_test_path.is_file(), "V18UcSubtitlesLibraryAndNetdiskParityTests.swift must exist")
        self.assertIn(
            f"../{v18_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V18UcSubtitlesLibraryAndNetdiskParityTests.swift must be referenced in project.pbxproj",
        )

    def test_v19_dolby_vision_mkv_subtitles_ai_button_and_home_hero_clearlogo_guardrails(self) -> None:
        """V19 regression guardrails covering all 5 real-device fixes across Dolby Vision, toolbar/AI button, subtitles, and Home Hero/ClearLogo."""
        # Version & Bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)

        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Dolby Vision MKV/MP4 bitstream RPU probe & libplacebo-grade EDR color pipeline
        dv_probe_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DolbyVisionStreamProbe.swift"
        self.assertTrue(dv_probe_path.is_file(), "DolbyVisionStreamProbe.swift must exist")
        self.assertIn(
            f"../{dv_probe_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "DolbyVisionStreamProbe.swift must be registered in project.pbxproj",
        )
        dv_probe_src = dv_probe_path.read_text(encoding="utf-8")
        for token in (
            "struct DolbyVisionColorMatrices",
            "libplaceboDoviLms2Rgb",
            "profile5Default",
            "computeLmsToBt2020Matrix",
            "final class DolbyVisionStreamProbe",
            "probeByteCount: Int = 393_216",
            "probeMp4DvcC",
            "probeMatroskaBlockAdditionDvcC",
            "scanHevcRpuNals",
            "removeEmulationPreventionBytes",
            "parseHevcRpuNalPayload",
            "shouldPreActivateHeuristicProfile5",
        ):
            self.assertIn(token, dv_probe_src, f"DolbyVisionStreamProbe.swift missing {token}")

        mpv_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "MetalCspUniforms",
            "inputRangeMode",
            "yccToRgbMatrix",
            "lmsToBt2020Matrix",
            "DolbyVisionStreamProbe.shared.probe",
            "DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5",
            'setPropertyString("target-prim", value: "auto")',
            'setPropertyString("target-trc", value: "auto")',
            'setPropertyString("tone-mapping", value: "clip")',
            "itur_2100_PQ",
            "wantsExtendedDynamicRangeContent",
            "0.08",
        ):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing {token}")
        self.assertNotIn(
            'setPropertyString("target-prim", value: "bt.2020")',
            mpv_view_src,
            "MarcoMpvMetalView.swift must NEVER force target-prim=bt.2020 on DV5",
        )
        self.assertNotIn(
            'setPropertyString("target-trc", value: "pq")',
            mpv_view_src,
            "MarcoMpvMetalView.swift must NEVER force target-trc=pq on DV5",
        )

        # 2. Toolbar "字幕/弹幕" rename + right-side floating AI button aligned with lock button
        toolbar_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "PlayerToolbarCustomizerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"字幕/弹幕"', toolbar_src, "PlayerToolbarCustomizerViewController must use fixed 字幕/弹幕 label")
        self.assertNotIn('"弹幕 / 字幕"', toolbar_src, "PlayerToolbarCustomizerViewController must not retain old 弹幕 / 字幕 label")

        cinema_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            '"字幕/弹幕"',
            "aiFloatingButton",
            "marco.player.ai_floating_button",
            "aiFloatingButton.centerYAnchor.constraint(equalTo: lockToggleButton.centerYAnchor)",
            "CinemaAiCompanionSheetViewController",
            "SubtitleDocumentCodec.stripMarkup",
            "priorityPositionMs: priorityPosMs",
        ):
            self.assertIn(token, cinema_src, f"CinemaPlayerViewController.swift missing {token}")
        self.assertNotIn(
            "autoUnlockQuickConfig",
            cinema_src,
            "CinemaPlayerViewController must NOT bypass Ed25519 AI Lab lock via autoUnlockQuickConfig",
        )
        self.assertNotIn('"弹幕关"', cinema_src, "CinemaPlayerViewController must not render old 弹幕关 toolbar text")
        self.assertNotIn('"弹幕/字幕"', cinema_src, "CinemaPlayerViewController must not retain old 弹幕/字幕 text")
        self.assertNotIn(
            "MMMpvNativeBridge.resolvedSystemSubtitleFontsDirectory() != nil",
            cinema_src,
            "CinemaPlayerViewController must not hide subtitleBackdropView based on resolvedSystemSubtitleFontsDirectory()",
        )

        # 3. Transparent libmpv text-sub burn-in + unified CoreText subtitle overlay & sliding-window AI refine
        mpv_mm_src = (IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm").read_text(encoding="utf-8")
        for token in (
            '"sub-ass-override"',
            '"strip"',
            '"sub-color"',
            '"sub-border-color"',
            '"sub-shadow-color"',
            '"#00000000"',
        ):
            self.assertIn(token, mpv_mm_src, f"MMMpvNativeBridge.mm missing {token}")

        ai_svc_src = (IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiService.swift").read_text(encoding="utf-8")
        for token in (
            "public static func stripMarkup(",
            "public static func prioritizedBatchSlices(",
            "priorityPositionMs: Int64 = 0",
        ):
            self.assertIn(token, ai_svc_src, f"AiService.swift missing {token}")

        # 4. Home Hero poster fast-load + ClearLogo dual-channel concurrency & zero-VPN Douban fast bridge
        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "authoritativeVisionMaxConcurrency: Int = 3",
            "fallbackVisionMaxConcurrency: Int = 2",
            "totalVisionMaxConcurrency: Int = 4",
            "func cancelAllPendingVisionJobs()",
            "func resetTransientStateForSiteChangeOrRefresh(",
            "struct DoubanFastMetadataResult",
            "func resolveDoubanFastMetadata(",
            "func passesStrictWideWordmarkConnectedComponentCheck(",
            "func shouldAcceptTitleVerificationOutcome(",
            "allowCalligraphyEmptyOcrBypass",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing {token}")

        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "StylizedTitleLogoService.shared.resetTransientStateForSiteChangeOrRefresh()",
            "PosterImageLoader.shared.clearTransientFailureCachesForRefresh()",
            "StylizedTitleLogoService.resolveDoubanFastMetadata(",
            "forceRetryWithEnrichedMetadata: true",
            "mergeDoubanMetadataOverride",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing {token}")
        self.assertNotIn(
            "Task.sleep(nanoseconds: 1_200_000_000)",
            home_src,
            "HomeViewController must remove the 1.2s artificial sleep before Hero Douban fast metadata enrichment",
        )

        poster_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        for token in (
            ".heroImmediate: LaneState(maxConcurrent: 6, lifo: true)",
            "heroCmsAttemptTimeoutSeconds: TimeInterval = 1.6",
            "heroHedgeDelaySeconds: TimeInterval = 0.85",
            "func clearTransientFailureCachesForRefresh()",
            "resolveHeroHedgePosterByDoubanAndBaike",
        ):
            self.assertIn(token, poster_src, f"PosterImageLoader.swift missing {token}")

        # 5. V19 Swift unit test presence & project.pbxproj registration
        v19_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V19DolbyVisionSubtitlesAiButtonAndHeroClearLogoTests.swift"
        self.assertTrue(v19_test_path.is_file(), "V19DolbyVisionSubtitlesAiButtonAndHeroClearLogoTests.swift must exist")
        self.assertIn(
            f"../{v19_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V19DolbyVisionSubtitlesAiButtonAndHeroClearLogoTests.swift must be referenced in project.pbxproj",
        )

    def test_v20_version_monotonic_bump_hdr10_ai_lab_player_menu_and_anime_artwork_guardrails(self) -> None:
        """V20-V26 (0.8.12 / 119) regression guardrails across version monotonic bump, HDR10 composite math, strict AI Lab + OAuth, player AI menu + modal chaining, and anime artwork."""
        # 1. Version monotonic bump & bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        cur_version = str(ed["ios"]["versionName"])
        cur_build = int(ed["ios"]["buildNumber"])
        cur_ver_tuple = tuple(int(part) for part in cur_version.split("."))
        self.assertGreater(cur_ver_tuple, (0, 8, 11), f"iOS version must bump strictly above 0.8.11 (got {cur_version})")
        self.assertEqual(cur_ver_tuple, (0, 8, 12))
        self.assertGreater(cur_build, 118, f"iOS buildNumber must bump strictly above 118 (got {cur_build})")
        self.assertEqual(cur_build, 119)

        git_prev = subprocess.run(
            ["git", "show", "ios-v0.8.0:ios/edition-versions.json"],
            cwd=REPO_ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        if git_prev.returncode == 0 and git_prev.stdout.strip():
            prev_ed = json.loads(git_prev.stdout)
            prev_version = str(prev_ed["ios"]["versionName"])
            prev_build = int(prev_ed["ios"]["buildNumber"])
            prev_ver_tuple = tuple(int(part) for part in prev_version.split("."))
            self.assertGreater(
                (cur_ver_tuple, cur_build),
                (prev_ver_tuple, prev_build),
                f"Current ({cur_version}, {cur_build}) must be strictly greater than tag ios-v0.8.0 ({prev_version}, {prev_build})",
            )

        prep_src = (IOS_DIR / "prepare_ios.py").read_text(encoding="utf-8")
        self.assertIn('version = "0.8.12"', prep_src, "prepare_ios.py fallback version must match 0.8.12")
        self.assertIn('build = "119"', prep_src, "prepare_ios.py fallback build must match 119")
        self.assertIn('BUNDLE_IDENTIFIER = "com.pilipala.marcoMovie"', prep_src)

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('?? "0.8.12"', settings_detail_src, "SettingsDetailViewControllers.swift version fallback must be 0.8.12")
        self.assertIn("return 119", settings_detail_src, "SettingsDetailViewControllers.swift build fallback must be 119")

        settings_split_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsSplitViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(': "0.8.12"', settings_split_src, "SettingsSplitViewController.swift version fallback must be 0.8.12")
        self.assertIn(': "119"', settings_split_src, "SettingsSplitViewController.swift build fallback must be 119")

        connectors_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "MediaLibrary" / "MediaLibraryConnectors.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("public static var clientAppVersion: String", connectors_src)
        self.assertIn('return bundled.isEmpty ? "0.8.12" : bundled', connectors_src)
        self.assertNotIn('"0.8.0"', connectors_src, "MediaLibraryConnectors.swift must not keep stale 0.8.0 literal")

        readme_src = (IOS_DIR / "README.md").read_text(encoding="utf-8")
        for token in (
            "--expected-version 0.8.12",
            "--expected-build 119",
            "MarcoMovie-0.8.12-ios-unsigned.ipa",
            "MarcoMovie-0.8.12-ios14-unsigned.ipa",
        ):
            self.assertIn(token, readme_src, f"ios/README.md missing updated 0.8.12 example {token}")
        for stale_ver in ("0.8.0", "0.8.1", "0.8.2", "0.8.3", "0.8.4", "0.8.5", "0.8.6", "0.8.7", "0.8.8", "0.8.9"):
            self.assertIsNone(
                re.search(rf"(?<![0-9.]){re.escape(stale_ver)}(?![0-9.])", readme_src),
                f"ios/README.md must not retain stale {stale_ver} examples",
            )

        info_plist = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")

        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 2. Task 1: HDR10 single-source-of-truth composite math, pre-init mpv tone-mapping & EDR opt-in
        profiles_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlayerProfiles.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "struct HdrCompositeDecision",
            "struct HdrCompositeInput",
            "shaderGammaMode(forExplicitTargetTrc:",
            "shaderSourcePrimaries(forExplicitTargetPrim:",
        ):
            self.assertIn(token, profiles_src, f"PlayerProfiles.swift missing {token}")

        models_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Models" / "MarcoModels.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("experimentalHdr10NativeEdr", models_src, "MarcoModels.swift missing experimentalHdr10NativeEdr")

        mpv_mm_src = (
            IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm"
        ).read_text(encoding="utf-8")
        for token in (
            '"tone-mapping", "bt.2390"',
            '"hdr-compute-peak", "no"',
            '"gamut-mapping-mode", "perceptual"',
        ):
            self.assertIn(token, mpv_mm_src, f"MMMpvNativeBridge.mm missing pre-init option {token}")

        mpv_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "HdrCompositeDecision.resolve(",
            "setExperimentalHdr10NativeEdr(",
            "gammaMode: decision.shaderGammaMode",
            "sourcePrimaries: decision.shaderSourcePrimaries",
        ):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing {token}")
        self.assertNotIn(
            "rawVideoOutGamma",
            mpv_view_src,
            "MarcoMpvMetalView.swift must NOT infer shader gammaMode from rawVideoOutGamma",
        )
        self.assertNotIn(
            "rawVideoOutPrimaries",
            mpv_view_src,
            "MarcoMpvMetalView.swift must NOT infer shader sourcePrimaries from rawVideoOutPrimaries",
        )
        self.assertIn("HDR10 原生 EDR 输出（实验）", settings_detail_src)

        # 3. Task 2: AI Lab strict Ed25519 lock, multi-instance config, and OAuth coordinator
        cinema_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for forbidden in ("autoUnlockQuickConfig", "isQuickConfigUnlocked"):
            self.assertNotIn(
                forbidden,
                settings_detail_src,
                f"SettingsDetailViewControllers.swift must contain zero {forbidden}",
            )
            self.assertNotIn(
                forbidden,
                cinema_src,
                f"CinemaPlayerViewController.swift must contain zero {forbidden}",
            )

        ai_svc_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "guard isLabUnlocked() else",
            "fetchModels(",
            "testConnectivity(",
        ):
            self.assertIn(token, ai_svc_src, f"AiService.swift missing {token}")

        oauth_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiOAuthCoordinator.swift"
        self.assertTrue(oauth_path.is_file(), "AiOAuthCoordinator.swift must exist")
        self.assertIn(
            f"../{oauth_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "AiOAuthCoordinator.swift must be registered in project.pbxproj",
        )
        oauth_src = oauth_path.read_text(encoding="utf-8")
        for token in (
            "actor AiOAuthRefreshSingleFlight",
            "enum AiOAuthProviderKind",
            "final class AiOAuthCoordinator",
            "requiresTermsRiskConfirmation",
            "openRouter",
            "githubCopilot",
            "kimi",
            "codex",
            "claude",
            "gemini",
        ):
            self.assertIn(token, oauth_src, f"AiOAuthCoordinator.swift missing {token}")

        for token in (
            "struct AiProviderInstance",
            "appendV1Suffix",
            "customUserAgent",
            "oauthTokenKeychainKey",
        ):
            self.assertIn(token, models_src, f"MarcoModels.swift missing {token}")

        # 4. Task 3: Player AI floating menu button, CinemaHudButton highlight discipline & modal dismiss-chain queuing
        modal_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "AdaptiveModalPresentation.swift"
        ).read_text(encoding="utf-8")
        presenter_idx = modal_src.find("enum MarcoModalPresenter")
        self.assertNotEqual(presenter_idx, -1, "AdaptiveModalPresentation.swift missing MarcoModalPresenter")
        self.assertIn(
            "isBeingDismissed",
            modal_src[presenter_idx:],
            "MarcoModalPresenter must handle isBeingDismissed during chained presentations",
        )

        for token in (
            "aiFloatingButton.showsMenuAsPrimaryAction = true",
            "aiFloatingButton.onMenuWillDisplay",
            "aiFloatingButton.onMenuWillEnd",
            "configureCompactVerticalBadge(",
            "inspectAiFloatingHudForTesting()",
        ):
            self.assertIn(token, cinema_src, f"CinemaPlayerViewController.swift missing {token}")

        hud_btn_match = re.search(
            r"private final class CinemaHudButton:[\s\S]*?override var isHighlighted: Bool\s*\{([\s\S]*?)\n    \}",
            cinema_src,
        )
        self.assertIsNotNone(hud_btn_match, "CinemaHudButton.isHighlighted block not found")
        assert hud_btn_match is not None
        self.assertNotIn(
            "alpha",
            hud_btn_match.group(1),
            "CinemaHudButton.isHighlighted must NOT mutate alpha (breaks Liquid Glass / HUD visibility)",
        )

        mini_return_match = re.search(
            r"if isReturningToMiniPortrait\s*\{([\s\S]*?)\n        \}",
            cinema_src,
        )
        self.assertIsNotNone(mini_return_match, "if isReturningToMiniPortrait block not found")
        assert mini_return_match is not None
        self.assertIn("lockToggleButton.isHidden = true", mini_return_match.group(1))
        self.assertIn("aiFloatingButton.isHidden = true", mini_return_match.group(1))

        sim_runner_src = (IOS_DIR / "run_ios_simulator_verify.py").read_text(encoding="utf-8")
        for token in (
            "07_player_hud.json",
            "player_ai_hud_checks",
            "player_ai_hud_failures",
            "_validate_player_ai_hud_sidecars",
        ):
            self.assertIn(token, sim_runner_src, f"run_ios_simulator_verify.py missing {token}")

        import run_ios_simulator_verify  # noqa: E402

        with tempfile.TemporaryDirectory() as tmp_hud:
            tmp_hud_dir = Path(tmp_hud)
            for pfx in run_ios_simulator_verify.MAIN_PLAYER_HUD_PREFIXES:
                (tmp_hud_dir / f"{pfx}_07_player_hud.json").write_text(
                    json.dumps(
                        {
                            "prefix": pfx,
                            "ai_width": 44.0,
                            "ai_height": 44.0,
                            "lock_width": 44.0,
                            "lock_height": 44.0,
                            "center_y_delta": 0.0,
                            "ai_mid_x": 360.0,
                            "lock_mid_x": 34.0,
                            "ai_hidden": False,
                            "shows_menu_as_primary_action": True,
                            "has_menu_mounted": True,
                        }
                    ),
                    encoding="utf-8",
                )
            ok_checks, ok_failures = run_ios_simulator_verify._validate_player_ai_hud_sidecars(tmp_hud_dir)
            self.assertEqual(ok_failures, [])
            self.assertEqual(set(ok_checks.keys()), set(run_ios_simulator_verify.MAIN_PLAYER_HUD_PREFIXES))

            # Negative check: shifted Y alignment or hidden AI button must fail validation
            (tmp_hud_dir / "iphone_portrait_07_player_hud.json").write_text(
                json.dumps(
                    {
                        "prefix": "iphone_portrait",
                        "ai_width": 44.0,
                        "ai_height": 44.0,
                        "center_y_delta": 4.5,
                        "ai_mid_x": 360.0,
                        "lock_mid_x": 34.0,
                        "ai_hidden": False,
                        "shows_menu_as_primary_action": True,
                        "has_menu_mounted": True,
                    }
                ),
                encoding="utf-8",
            )
            _, bad_failures = run_ios_simulator_verify._validate_player_ai_hud_sidecars(tmp_hud_dir)
            self.assertEqual(len(bad_failures), 1)
            self.assertIn("center_y_delta", bad_failures[0])

        # 5. Task 4: Anime Artwork context resolver, badge verifier, Bangumi/Bilibili channels & an1 cache isolation
        anime_ctx_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AnimeContextResolver.swift"
        self.assertTrue(anime_ctx_path.is_file(), "AnimeContextResolver.swift must exist")
        self.assertIn(
            f"../{anime_ctx_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "AnimeContextResolver.swift must be registered in project.pbxproj",
        )
        anime_ctx_src = anime_ctx_path.read_text(encoding="utf-8")
        for token in (
            "enum AnimeContextResolver",
            "enum AnimePosterChannel",
            "struct AnimePosterSelectionWindow",
            "enum TencentAnimePosterBadgeVerifier",
            "minimumAnimePortraitWidth: Int = 1200",
            "func cacheKeySuffix(",
            '"mc0|an1"',
        ):
            self.assertIn(token, anime_ctx_src, f"AnimeContextResolver.swift missing {token}")

        poster_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "AnimePosterSelectionWindow.selectBest(",
            "TencentAnimePosterBadgeVerifier",
            "api.bgm.tv",
            "AnimeContextResolver.cacheKeySuffix(",
        ):
            self.assertIn(token, poster_src, f"PosterImageLoader.swift missing {token}")

        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "AnimeContextResolver",
            "ja-JP",
            "an1",
            "AnimeContextResolver.cacheKeySuffix(",
            "title_logo",
            "word_logo",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing {token}")

        # 6. V20 Swift unit test & simulator verification presence + pbxproj registration
        v20_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V20HdrAiOAuthAndAnimeArtworkTests.swift"
        self.assertTrue(v20_test_path.is_file(), "V20HdrAiOAuthAndAnimeArtworkTests.swift must exist")
        self.assertIn(
            f"../{v20_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V20HdrAiOAuthAndAnimeArtworkTests.swift must be registered in project.pbxproj",
        )
        sim_tests_src = (
            IOS_DIR / "Tests" / "MarcoMovieIOSSimulatorTests" / "IOSSimulatorVerificationTests.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "testSim21_V20PlayerAiHudMenuModalDismissChainAiLabStrictLockAndAnimeCacheKeys",
            sim_tests_src,
            "IOSSimulatorVerificationTests.swift missing testSim21",
        )
        self.assertIn(
            "_07_player_hud.json",
            sim_tests_src,
            "IOSSimulatorVerificationTests.swift must emit _07_player_hud.json sidecar",
        )

    def test_v21_detail_vpn_crash_clearlogo_smoked_glass_and_duo_guardrails(self) -> None:
        """V21 (0.8.2 / 109) regression guardrails across VPN crash prevention, drama ClearLogo & book filter, smoked liquid glass, and iPhone Duo native adaptation."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. VPN crash fixes: QuickJS safe teardown & C patch, main-thread path notification, graceful URLSession invalidation, single-flight resets, Detail/Stage2 150ms recovery
        prep_src = (IOS_DIR / "prepare_ios.py").read_text(encoding="utf-8")
        for token in (
            "_patch_quickjs_free_runtime",
            "list_for_each_safe",
            "rt->interrupt_handler = NULL;",
        ):
            self.assertIn(token, prep_src, f"prepare_ios.py missing QuickJS JS_FreeRuntime safety patch token {token}")

        qjs_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "JavaScript" / "QuickJSBridge.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "func cancelInFlightOperationsAndRotateSessions(",
            "QuickJsStrictSessionPool",
            "clearHostGlobalCallbacks(",
            "JS_SetInterruptHandler(rt, nil, nil)",
        ):
            self.assertIn(token, qjs_src, f"QuickJSBridge.swift missing {token}")

        cms_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "CmsClient.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("cancelInFlightScriptOperationsAndRotateSessions()", cms_src)
        self.assertIn("resetNetworkConnectionsAndPools(drainScriptHosts: false)", cms_src)

        url_compat_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Compatibility" / "URLSessionCompat.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("func marcoCancelTasksAndGracefullyInvalidate(", url_compat_src)

        net_coord_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "NetworkPathTransitionCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("DispatchQueue.main.async", net_coord_src)

        for host_name in ("PythonSourceHost.swift", "CatpawSourceHost.swift"):
            host_src = (
                IOS_DIR / "Sources" / "MarcoIOSCore" / "Runtimes" / host_name
            ).read_text(encoding="utf-8")
            self.assertIn("inFlightNetworkResetTask", host_src, f"{host_name} missing single-flight network reset lock")

        # 2. Drama ClearLogo hit-rate & book-cover filter
        book_filter_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "BookCoverArtworkFilter.swift"
        self.assertTrue(book_filter_path.is_file(), "BookCoverArtworkFilter.swift must exist")
        self.assertIn(
            f"../{book_filter_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "BookCoverArtworkFilter.swift must be registered in project.pbxproj",
        )

        tmdb_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"zh,cn,tw,hk,null,en,ja,ko"', tmdb_src)
        self.assertIn("clearLogoMetadataTimeoutSeconds: TimeInterval = 6.0", tmdb_src)
        self.assertIn("clearLogoImageDownloadTimeoutSeconds: TimeInterval = 6.0", tmdb_src)

        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "missCacheTtlSeconds: TimeInterval = 25",
            "ignoreMissCache: Bool = false",
            "deriveSeasonStrippedRootTitle(",
            "isSubsetZeroConflictCalligraphyMatch(",
            "extractTencentCoverPageUrls(",
            "parseYoukuOfficialLogoUrls(",
            "so.youku.com",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing V21 symbol {token}")

        poster_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("BookCoverArtworkFilter", poster_src)

        # 3. Smoked Liquid Glass & fixed dark cinema polarity
        glass_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "AdaptiveGlassView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "UIGlassEffect(style: .clear)",
            "smokedTintColor",
            ".systemUltraThinMaterialDark",
            "overrideUserInterfaceStyle = .dark",
        ):
            self.assertIn(token, glass_src, f"AdaptiveGlassView.swift missing V21 smoked glass token {token}")

        tokens_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoDesignTokens.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("MarcoGlassSurfaceView.smokedTintColor", tokens_src)

        # 4. iPhone Duo native full-pipeline adaptation
        posture_coord_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("detectedVerticalBarEdge: detectedVerticalBarEdge", posture_coord_src)
        self.assertNotIn("detectedVerticalBarEdge: nil", posture_coord_src)

        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "posture == .duoInnerLandscape",
            "duoTopRowTrailingAvoidance(",
            "duoTopRowPhysicalTop(",
            "duoInnerPortraitBottomDockMaxWidth",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V21 token {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            "topRightGlassContainer.isHidden = snapshot.usesVerticalSideDock",
            detail_src,
            "VideoDetailViewController must not hide top-right Download/Favorite capsules on Duo",
        )
        self.assertIn("scheduleNetworkEnvironmentRecovery", detail_src)

        mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("scheduleNetworkEnvironmentRecovery", mini_src)
        self.assertIn("snapshot.isDuoInnerLandscape", mini_src)
        self.assertIn("snapshot.isDuoInnerPortrait", mini_src)

        # 5. V21 Core unit test file registered in project.pbxproj
        v21_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V21VpnCrashClearLogoAndDuoTests.swift"
        self.assertTrue(v21_test_path.is_file(), "V21VpnCrashClearLogoAndDuoTests.swift must exist")
        self.assertIn(
            f"../{v21_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V21VpnCrashClearLogoAndDuoTests.swift must be registered in project.pbxproj",
        )

    def test_v22_iphone_duo_six_postures_guardrails(self) -> None:
        """V22 (0.8.3 / 110) regression guardrails across iPhone Duo 6 postures, reservedRegions hardware bridge, 48pt-axis dual-edge vertical dock, Row-1 clock alignment, Detail symmetry, non-collage portrait Hero, and Tabletop/Book hover layouts."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Version bump (0.8.6 / 113) & bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)

        # 2. Pure-Core 6-posture geometry & dual-edge 48pt axis math (V22/V23/V24 calibrated)
        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "case leading",
            "case trailing",
            "case duoOuterLandscape",
            "verticalDockCenterAxisFromEdge: Double = 48.0",
            "compactOuterLandscapeVerticalDockWidth: Double = 52.0",
            "duoOuterPortraitDockTopClearance: Double = 182.0",
            "duoOuterLandscapeDockTopClearance: Double = 96.0",
            "duoInnerLandscapeDockTopClearance: Double = 136.0",
            "duoInnerLandscapeRow1CenterY: Double = 48.0",
            "duoInnerPortraitRow1CenterY: Double = 48.0",
            "duoOuterPortraitRow1CenterY: Double = 48.0",
            "duoOuterLandscapeRow1CenterY: Double = 40.0",
            "duoInnerPortraitTopRightAvoidance: Double = 116.0",
            "duoDetailSymmetricalContentMargin: Double = 24.0",
            "detailTrailingPaneRect",
            "inferAsymmetricVerticalBarEdge(",
            "additionalLeadingInsetInsideSafeArea(",
            "additionalTrailingInsetInsideSafeArea(",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V22/V23 token {token}")

        # 3. Crash-proof Objective-C++ foldable bridge (`MMFoldableDisplayBridge`) + live coordinator (zero unavailable UIHingeInteraction.init / raw Swift IMP casts)
        fold_bridge_h = IOS_DIR / "Sources" / "MarcoNativeBridges" / "include" / "MMFoldableDisplayBridge.h"
        fold_bridge_mm = IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMFoldableDisplayBridge.mm"
        umbrella_h = IOS_DIR / "Sources" / "MarcoNativeBridges" / "include" / "MarcoNativeBridges.h"
        self.assertTrue(fold_bridge_h.is_file(), "MMFoldableDisplayBridge.h must exist")
        self.assertTrue(fold_bridge_mm.is_file(), "MMFoldableDisplayBridge.mm must exist")
        self.assertIn(
            f"../{fold_bridge_mm.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "MMFoldableDisplayBridge.mm must be registered in project.pbxproj",
        )
        self.assertIn(
            '#import "MMFoldableDisplayBridge.h"',
            umbrella_h.read_text(encoding="utf-8"),
            "MarcoNativeBridges.h must re-export MMFoldableDisplayBridge.h",
        )
        fold_bridge_h_src = fold_bridge_h.read_text(encoding="utf-8")
        self.assertNotIn("UIKit", fold_bridge_h_src, "MMFoldableDisplayBridge.h must remain strictly UIKit-free")

        fold_bridge_mm_src = fold_bridge_mm.read_text(encoding="utf-8")
        for token in (
            "reservedRegionsOfKind:",
            "UIViewReservedRegionKind",
            "divisionRegionKind",
            "occlusionRegionKind",
            "initWithUpdateHandler:",
            "verticalBarEdge",
            "@try",
            "@catch",
        ):
            self.assertIn(token, fold_bridge_mm_src, f"MMFoldableDisplayBridge.mm missing real iOS 27.1+ token {token}")

        posture_coord_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "MMFoldableQueryActiveReservedRegions",
            "MMFoldableQueryVerticalBarEdge",
            "MMFoldableAttachHingeInteraction",
            "touchReservedRegionsForUIKitTracking",
            "asymmetricSafeEdgeThreshold",
        ):
            self.assertIn(token, posture_coord_src, f"MarcoFormFactorPostureCoordinator.swift missing V22 token {token}")
        for forbidden in (
            "nsObjectClass.init()",
            "initWithDelegate:",
            "unsafeBitCast(method_getImplementation",
            "target.value(forKey:",
        ):
            self.assertNotIn(
                forbidden,
                posture_coord_src,
                f"MarcoFormFactorPostureCoordinator.swift must NOT retain iPhone Duo launch-crash pattern: {forbidden}",
            )

        # 4. Dual-edge 48pt-axis vertical dock with outer-landscape compact density mode
        dock_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoVerticalSideDockView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "compactDockWidth: CGFloat = 52.0",
            "centerAxisFromPhysicalEdge: CGFloat = 48.0",
            "compactMaxTotalHeight: CGFloat = 310.0",
            "func setCompactDensity(",
            "dockEdge: DuoVerticalBarEdge",
        ):
            self.assertIn(token, dock_src, f"MarcoVerticalSideDockView.swift missing V22 token {token}")

        root_nav_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "verticalSideDockLeadingConstraint",
            "verticalSideDockTrailingConstraint",
            "centerAxisFromPhysicalEdge",
            "duoBookVerticalSideDock",
            "duoTabletop",
            "touchReservedRegionsForUIKitTracking",
        ):
            self.assertIn(token, root_nav_src, f"RootNavigationCoordinator.swift missing V22 token {token}")

        # 5. Home non-collage portrait Hero & hover split + Detail symmetric 24pt body + Tabletop/Book splits across Player & Settings
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isDuoTabletopSplitActiveForTesting",
            "isDuoBookSplitActiveForTesting",
            "isHeroUsingWidescreenCompositeForTesting",
            "duoSplitHeroHostView",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V22 token {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "duoDetailSymmetricalContentMargin",
            "duoTabletopTopHostView",
            "isDuoTabletopActiveForTesting",
            "detailTrailingPaneRect",
        ):
            self.assertIn(token, detail_src, f"VideoDetailViewController.swift missing V22 token {token}")

        settings_split_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsSplitViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isDuoTabletopSplitActiveForTesting",
            "isDuoBookSplitActiveForTesting",
            "marcoDevicePostureDidChange",
        ):
            self.assertIn(token, settings_split_src, f"SettingsSplitViewController.swift missing V22 token {token}")

        # 6. V22 Core unit test file exists, is strictly UIKit-free, and is registered in project.pbxproj
        v22_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V22IphoneDuoSixPosturesTests.swift"
        self.assertTrue(v22_test_path.is_file(), "V22IphoneDuoSixPosturesTests.swift must exist")
        v22_test_src = v22_test_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", v22_test_src),
            "V22IphoneDuoSixPosturesTests.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            f"../{v22_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V22IphoneDuoSixPosturesTests.swift must be registered in project.pbxproj",
        )

        # 7. Every UIViewController trait/size-transition override must guard `isViewLoaded` so unloaded
        #    tabs (e.g. LiveTvViewController before first tap) never dereference nil IUO outlets on rotation or Duo launch.
        unguarded_vc_overrides: list[str] = []
        for swift_file in sorted((IOS_DIR / "Sources" / "MarcoMovieIOS").rglob("*.swift")):
            file_lines = swift_file.read_text(encoding="utf-8").splitlines()
            for idx, line in enumerate(file_lines):
                if re.search(r"override\s+func\s+(traitCollectionDidChange|viewWillTransition|willTransition)\b", line):
                    cls_line = ""
                    for back in range(idx, -1, -1):
                        if re.search(r"\bclass\s+\w+", file_lines[back]):
                            cls_line = file_lines[back]
                            break
                    if "ViewController" not in cls_line and "Coordinator" not in cls_line:
                        continue
                    snippet = "\n".join(file_lines[idx : min(len(file_lines), idx + 18)])
                    if "isViewLoaded" not in snippet:
                        unguarded_vc_overrides.append(f"{swift_file.relative_to(IOS_DIR)}:{idx + 1}")
        self.assertEqual(
            unguarded_vc_overrides,
            [],
            f"UIViewController trait/transition overrides missing isViewLoaded guard: {unguarded_vc_overrides}",
        )

    def test_v23_iphone_duo_official_alignment_and_outer_rotation_guardrails(self) -> None:
        """V23/V24/V25 (0.8.6 / 113) regression guardrails across outer rotation unlock, multi-.occlusion union, calibrated DuoStatusHeaderGeometry, outer vertical rails, Helix/Curated/Detail/Settings alignment, and UIKit tracking."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Version bump (0.8.6 / 113), bundle ID invariance & Copilot OAuth editor header sync
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)
        info_plist = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")
        ai_oauth_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiOAuthCoordinator.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"Editor-Version": "MarcoMovie/0.8.12"', ai_oauth_src)
        self.assertIn('"Editor-Plugin-Version": "MarcoMovie/0.8.12"', ai_oauth_src)

        # 2. Outer cover rotation unlock: AppDelegate delegates cleanly to RootNavigationCoordinator
        app_delegate_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "AppDelegate.swift"
        ).read_text(encoding="utf-8")
        self.assertNotIn(
            "if !(root is RootNavigationCoordinator)",
            app_delegate_src,
            "AppDelegate must NOT short-circuit RootNavigationCoordinator to .portrait",
        )
        self.assertIn("root.supportedInterfaceOrientations", app_delegate_src)

        root_nav_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "DuoPostureLayoutMath.supportedOrientationPolicy",
            "refreshSupportedInterfaceOrientationsIfNeeded",
            "setNeedsUpdateOfSupportedInterfaceOrientations()",
            "syncVerticalSideDockContext",
            "lastChromeUsesBottomDock",
            "suppressNonDraggingScrollCollapseUntil",
        ):
            self.assertIn(token, root_nav_src, f"RootNavigationCoordinator.swift missing V23 token {token}")

        # 3. Multi-.occlusion union & calibrated DuoStatusHeaderGeometry (V24/V26 48.0pt symmetric hardware grid)
        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public enum DuoSupportedOrientationPolicy",
            "public struct DuoStatusHeaderGeometry",
            "public static func supportedOrientationPolicy(",
            "public static func topEdgeOcclusionUnion(",
            "public static func statusHeaderGeometry(",
            "public static func makeStatusHeaderGeometry(",
            "duoOuterPortraitRow1CenterY: Double = 48.0",
            "duoOuterLandscapeRow1CenterY: Double = 40.0",
            "duoInnerLandscapeRow1CenterY: Double = 48.0",
            "duoInnerPortraitRow1CenterY: Double = 48.0",
            "duoOuterPortraitStatusBandHeight: Double = 54.0",
            "duoOuterLandscapeStatusBandHeight: Double = 46.0",
            "duoInnerStatusBandHeight: Double = 44.0",
            "duoOuterPortraitTopRightAvoidance: Double = 88.0",
            "duoInnerTopRightAvoidance: Double = 116.0",
            "duoDefaultVerticalRailLowerBias: Double = 0.62",
            "duoOuterLandscapeVerticalRailLowerBias: Double = 0.58",
            "duoOuterPortraitContentBelowStatusMinY: Double = 76.0",
            "duoOuterLandscapeContentBelowStatusMinY: Double = 76.0",
            "duoInnerContentBelowStatusMinY: Double = 76.0",
            "duoOuterPortraitBackButtonSize: Double = 48.0",
            "duoDefaultBackButtonSize: Double = 44.0",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V23/V24 token {token}")
        self.assertNotIn(
            ".first(where: { $0.kind == .topRightCameraOrDynamicIsland",
            duo_math_src,
            "DuoPostureLayoutMath.swift must aggregate ALL top-edge .occlusion rects via topEdgeOcclusionUnion instead of .first",
        )

        # 4. Vertical side dock custom top buttons + lower-biased thumb-zone layout & floating dock init guard
        dock_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoVerticalSideDockView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public struct MarcoVerticalDockActionItem",
            "verticalDockCustomTopActionItems",
            "func setCustomTopActionItems(",
            "func setLowerBias(",
            "topSpacerGuide",
            "bottomSpacerGuide",
            "customTopActionButtonsForTesting",
            "lowerBiasForTesting",
        ):
            self.assertIn(token, dock_src, f"MarcoVerticalSideDockView.swift missing V23 token {token}")

        floating_dock_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFloatingDockView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "guard bounds.width > 1.0, logoButton.bounds.width > 1.0 else",
            floating_dock_src,
            "MarcoFloatingDockView must not lock hasAppliedInitialMorph before non-zero layout bounds",
        )

        # 5. Home outer vertical rail injection, pre-window key-window fallback & Helix/Curated dual-axis vertical rails
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "MarcoVerticalDockContextActionHandler",
            "verticalDockCustomTopActionItems",
            "leftHeaderDuoTrailingAvoidConstraint",
            "snapshot.isDuoOuter",
            "didMoveToWindow()",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V23 token {token}")

        helix_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "StudioRibbonHelixViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "enum Axis",
            "case vertical",
            "preferredHeightForVerticalAxis",
            "statusHeaderGeometry",
        ):
            self.assertIn(token, helix_src, f"StudioRibbonHelixViewController.swift missing V23 token {token}")

        curated_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "CuratedDiscoveryViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "curatedVerticalRailSurface",
            "curatedVerticalRailTopConstraint",
            "statusHeaderGeometry",
        ):
            self.assertIn(token, curated_src, f"CuratedDiscoveryViewController.swift missing V23 token {token}")

        # 6. VideoDetail outer vertical action rail + SplitMiniPlayer all-6-postures alignment
        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "detailVerticalActionRail",
            "detailVerticalActionRailForTesting",
            "let useOuterVerticalActionRail = snapshot.isDuoOuter",
            "statusHeaderGeometry",
        ):
            self.assertIn(token, detail_src, f"VideoDetailViewController.swift missing V23 token {token}")

        mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "snapshot.isAnyDuoPosture",
            "floatingBackWidthConstraint",
            "statusHeaderGeometry",
        ):
            self.assertIn(token, mini_src, f"SplitMiniPlayerViewController.swift missing V23 token {token}")

        # 7. Settings, Live & Library calibrated statusHeaderGeometry + lowered search/detail top constraints
        settings_split_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsSplitViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "duoHeaderHeightConstraint",
            "duoSearchTopConstraint",
            "duoBookDetailTopConstraint",
            "duoInnerDetailTopConstraint",
            "statusHeaderGeometry",
        ):
            self.assertIn(token, settings_split_src, f"SettingsSplitViewController.swift missing V23 token {token}")

        for rel in (
            "Features/Live/LiveTvViewController.swift",
            "Features/Library/LibraryViewController.swift",
        ):
            src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / rel).read_text(encoding="utf-8")
            self.assertIn("statusHeaderGeometry", src, f"{rel} missing V23 statusHeaderGeometry alignment")

        # 8. Every key Duo page calls touchReservedRegionsForUIKitTracking inside updateViewConstraints()
        tracking_controllers = (
            "Features/Home/HomeViewController.swift",
            "Features/Home/StudioRibbonHelixViewController.swift",
            "Features/Home/CuratedDiscoveryViewController.swift",
            "Features/Detail/VideoDetailViewController.swift",
            "Features/Detail/SplitMiniPlayerViewController.swift",
            "Features/Settings/SettingsSplitViewController.swift",
            "Features/Live/LiveTvViewController.swift",
            "Features/Library/LibraryViewController.swift",
        )
        for rel in tracking_controllers:
            src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / rel).read_text(encoding="utf-8")
            self.assertIn("override func updateViewConstraints()", src, f"{rel} missing updateViewConstraints() override")
            self.assertIn("touchReservedRegionsForUIKitTracking", src, f"{rel} missing UIKit reserved-region tracking touch")

        # 9. V23 Core unit test file exists, is strictly UIKit-free, and is registered in project.pbxproj
        v23_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V23DuoOfficialAlignmentAndRotationTests.swift"
        self.assertTrue(v23_test_path.is_file(), "V23DuoOfficialAlignmentAndRotationTests.swift must exist")
        v23_test_src = v23_test_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", v23_test_src),
            "V23DuoOfficialAlignmentAndRotationTests.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            f"../{v23_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V23DuoOfficialAlignmentAndRotationTests.swift must be registered in project.pbxproj",
        )

    def test_v24_duo_rotation_wifi_axis_outer_left_and_smart_artwork_guardrails(self) -> None:
        """V24/V25 (0.8.6 / 113) regression guardrails across 48.0pt Wi-Fi/clock axis + wordmark optical compensation, outer rotation flicker/stretch elimination, folded outer portrait left-aligned editorial typography, aspect-matched Hero artwork, and Simplified-first / Bayesian high-popularity title logo selection."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Version bump (0.8.6 / 113) & bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)
        info_plist = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")

        # 2. Deliverable 1 & 2 & 3 core geometry in DuoPostureLayoutMath
        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "duoInnerLandscapeRow1CenterY: Double = 48.0",
            "duoInnerPortraitRow1CenterY: Double = 48.0",
            "duoOuterPortraitRow1CenterY: Double = 48.0",
            "duoInnerContentBelowStatusMinY: Double = 76.0",
            "duoOuterPortraitContentBelowStatusMinY: Double = 76.0",
            "duoBrandLogoCompactOpticalCenterYOffset: Double = 2.5",
            "duoBrandLogoStandardOpticalCenterYOffset: Double = 3.0",
            "duoBrandLogoOpticalCenterYOffset(",
            "duoOuterCompactEditorialLeadingMargin: Double = 20.0",
            "duoOuterCompactEditorialRailBuffer: Double = 12.0",
            "duoOuterCompactEditorialHorizontalInsets(",
            "confirmedDuoHardwareSession: Bool = false",
            "max(baseCenterY, occlusionMidY)",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V24 token {token}")

        # 3. Deliverable 2: Hardware foldable session latch & RootNavigationCoordinator rotation debounce
        posture_coord_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "hasConfirmedFoldableHardwareSession",
            "resetConfirmedFoldableHardwareSessionForTesting()",
            "confirmedDuoHardwareSession:",
        ):
            self.assertIn(token, posture_coord_src, f"MarcoFormFactorPostureCoordinator.swift missing V24 token {token}")

        root_nav_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isRotationTransitionInFlight",
            "beginCoalescedRotationTransition(",
        ):
            self.assertIn(token, root_nav_src, f"RootNavigationCoordinator.swift missing V24 token {token}")

        # 4. Deliverables 1, 2, 3, 4A in HomeViewController & VideoDetailViewController
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "duoBrandLogoOpticalCenterYOffset(",
            "isRotationTransitionInFlight",
            "prepareForRotationTransition(",
            "endRotationTransition()",
            "isDuoOuterCompactLeftAlignedLayout(",
            "usesLeftAlignedEditorialHero(",
            "duoOuterCompactEditorialHorizontalInsets(",
            "enum AlignmentMode",
            "heroPageIndicatorAlignment(",
            "currentHeroArtworkAspectSpec(",
            "refreshArtworkIfAspectBucketChanged(",
            "refreshVisibleHeroArtworkIfAspectBucketChanged(",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V24 token {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isRotationTransitionInFlight",
            "resetThreePlaneParallaxForRotation(",
            "heroContentPhysicalLeadingFixedConstraint",
            "duoOuterCompactEditorialHorizontalInsets(",
            "usesLeftAlignedHeroEditorial(",
            "currentHeroArtworkAspectSpec(",
            "refreshHeroArtworkForAspectBucketChangeIfNeeded(",
            "setHeroPosterUnitContentsRectIfNeeded()",
        ):
            self.assertIn(token, detail_src, f"VideoDetailViewController.swift missing V24 token {token}")

        # 5. Deliverable 4A: Aspect-matched Hero artwork in TmdbNetworkCoordinator & PosterImageLoader
        tmdb_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public enum HeroArtworkAspectBucket",
            "public struct HeroArtworkAspectSpec",
            "logarithmicCropLoss(",
            "targetAspectRatio: Double? = nil",
        ):
            self.assertIn(token, tmdb_src, f"TmdbNetworkCoordinator.swift missing V24 token {token}")

        poster_loader_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "resolvedHeroAspectBucket(",
            "targetAspectRatio: Double? = nil",
            "case .nearSquare:",
            "CATransaction.setDisableActions(true)",
        ):
            self.assertIn(token, poster_loader_src, f"PosterImageLoader.swift missing V24 token {token}")

        # 6. Deliverable 4B: Simplified-first Chinese, Bayesian popularity & unblocked Phase-2 fallback in StylizedTitleLogoService
        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public enum ChineseScriptVariant",
            "classifyChineseScriptVariant(",
            "CFStringTransform(",
            "tmdbLogoBayesianPopularityScore(",
            "rankTmdbFallbackLogoFilePaths(",
            "allowHighConfidenceExplicitOriginalOrEnglishBypass: Bool = false",
            "let allowPhase2Fallback = true",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing V24 token {token}")

        # 7. V24 Core unit test file exists, is strictly UIKit-free, and is registered in project.pbxproj
        v24_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V24DuoRotationWifiAxisAndSmartArtworkTests.swift"
        self.assertTrue(v24_test_path.is_file(), "V24DuoRotationWifiAxisAndSmartArtworkTests.swift must exist")
        v24_test_src = v24_test_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", v24_test_src),
            "V24DuoRotationWifiAxisAndSmartArtworkTests.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            f"../{v24_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V24DuoRotationWifiAxisAndSmartArtworkTests.swift must be registered in project.pbxproj",
        )

    def test_v25_clearlogo_anti_still_landscape_left_bottom_camera_and_gallery_min_guardrails(self) -> None:
        """V25 (0.8.6 / 113) regression guardrails across TMDB ClearLogo repair (3-strike breaker, 4xx reset, 30s keyed cooldown, 6s budgets, relaxed validator, lightweight official OCR, universal Phase-2, secondary rescue, miss-cache hygiene), Poster-First Anti-Still engine (nearSquare poster-first, Bayesian vote_count, Douban R/W/S split, 1.4s HeroPosterSelectionWindow), Duo outer/landscape left-aligned Hero + leading page dots, bottom-right camera avoidance across all 5 dock/rail UI consumers, and iPhone/iPad minimum initial gallery card states."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Version 0.8.6 (113) & bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)
        info_plist = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")

        # 2. Item 1: TMDB ClearLogo repair across TmdbNetworkCoordinator, StylizedTitleLogoService, IOSStorageManager, CinemaDepthTitleView, Settings & Home
        tmdb_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "noVpnDirectProbeTimeoutSeconds: TimeInterval = 3.2",
            "directProbeTimeoutSeconds: TimeInterval = 4.5",
            "clearLogoMetadataTimeoutSeconds: TimeInterval = 6.0",
            "clearLogoImageDownloadTimeoutSeconds: TimeInterval = 6.0",
            "circuitBreakerDurationSeconds: TimeInterval = 120.0",
            "configuredCircuitBreakerDurationSeconds: TimeInterval = 30.0",
            "circuitBreakerFailureThreshold: Int = 3",
            "clearLogoHardTimeoutSeconds: TimeInterval = 1.6",
            "public var failureEventCount: UInt64",
            "public func consecutiveFailureCount(",
            "public func effectiveCircuitBreakerDuration(",
            "public func effectiveDirectProbeTimeoutSeconds(",
            "public func recordReachableHttpResponse(",
        ):
            self.assertIn(token, tmdb_src, f"TmdbNetworkCoordinator.swift missing V25 Item 1 token {token}")

        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "let ratioRange: ClosedRange<Double> = strict ? 0.20...0.97 : 0.10...0.97",
            "let aspectRange: ClosedRange<Double> = strict ? 1.05...8.5 : 0.55...12.0",
            "public static func recognizeLightweightTextForOfficialLogo(",
            "public static func evaluateTmdbOfficialLogoOcr(",
            "public static func deriveSubtitleStrippedTitle(",
            "public static func buildTmdbRescueQueryTitles(",
            "let allowPhase2Fallback = true",
            "lastObservedTmdbConfigSignature",
            "transientFailureBox.didEncounterTransientFailure",
            "cfg.timeoutIntervalForRequest = 10",
            "cfg.timeoutIntervalForResource = 15",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing V25 Item 1 token {token}")

        storage_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Storage" / "IOSStorageManager.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "if self === Self.shared",
            "TmdbNetworkCoordinator.shared.resetCircuitBreakers()",
            "StylizedTitleLogoService.shared.clearAllCaches()",
        ):
            self.assertIn(token, storage_src, f"IOSStorageManager.swift missing V25 Item 1 token {token}")

        title_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "CinemaDepthTitleView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            'private var activeTmdbApiKey: String = ""',
            "tmdbApiKeyChanged",
            "effectiveIgnoreMissCache",
            "clearAllDecodedLogoCaches()",
        ):
            self.assertIn(token, title_view_src, f"CinemaDepthTitleView.swift missing V25 Item 1 token {token}")

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "CinemaDepthTitleView.clearAllDecodedLogoCaches()",
            "PosterImageLoader.shared.clearTransientFailureCachesForRefresh()",
            "3.2 秒探测，连续 3 次失败熔断",
            "3.2s / 连续 3 次失败熔断",
        ):
            self.assertIn(token, settings_detail_src, f"SettingsDetailViewControllers.swift missing V25 Item 1 token {token}")
        for stale in ("1.8 秒快速熔断", "1.8s 熔断", "1.8s 自动熔断"):
            self.assertNotIn(stale, settings_detail_src, f"SettingsDetailViewControllers.swift must not retain stale copy {stale}")

        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            'private var currentTmdbApiKey: String = ""',
            "tmdbKeyChanged",
            "ignoreMissCache: tmdbKeyChanged",
            "CinemaDepthTitleView.clearAllDecodedLogoCaches()",
            "PosterImageLoader.shared.clearTransientFailureCachesForRefresh()",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V25 Item 1 token {token}")

        # 3. Item 2: Poster-First Anti-Still engine in TmdbNetworkCoordinator & PosterImageLoader
        for token in (
            "public enum HeroPosterChannel",
            "public struct HeroPosterSelectionWindow",
            "public static let defaultWindowSeconds: TimeInterval = 1.4",
            "public static func tmdbKeyArtBayesianPopularityScore(",
            "case .nearSquare:",
        ):
            self.assertIn(token, tmdb_src, f"TmdbNetworkCoordinator.swift missing V25 Item 2 token {token}")

        poster_loader_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "private enum DoubanPhotoPool",
            "case officialPosterR",
            "case officialWallpaperW",
            "case landscapeStillS",
            "fetchDoubanLandscapeWallpaperUrls(",
            "fetchDoubanLandscapeStillOnlyUrls(",
            "HeroPosterSelectionWindow.selectBest(",
            "HeroPosterSelectionWindow.defaultWindowSeconds",
            "posterFirstPreferPortrait",
        ):
            self.assertIn(token, poster_loader_src, f"PosterImageLoader.swift missing V25 Item 2 token {token}")
        self.assertNotIn(
            '["W", "S"]',
            poster_loader_src,
            'PosterImageLoader.swift must NOT mix ["W", "S"] in Douban Phase-1',
        )
        self.assertNotIn(
            "fetchDoubanLandscapeStillUrls",
            poster_loader_src,
            "PosterImageLoader.swift must replace legacy fetchDoubanLandscapeStillUrls with split W / S helpers",
        )

        # 4. Item 3: Duo outer large left-align & landscape full left-align (with leading page dots)
        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public struct DuoHeroEditorialLayoutSpec",
            "public static func heroEditorialLayoutSpec(",
            "maxTitleWidth: min(max(usableW, 160.0), 356.0)",
            "maxTitleHeight: 96.0",
            "fallbackMaxFontSize: 38.0",
            "maxTitleHeight: 104.0",
            "fallbackMaxFontSize: 42.0",
            "alignPageIndicatorLeading: true",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V25 Item 3 token {token}")

        for token in (
            "isDuoLandscapeLeftAlignedLayout(",
            "isDuoLeftAlignedEditorialLayout(",
            "DuoPostureLayoutMath.heroEditorialLayoutSpec(",
            "356.0",
            "96.0",
            "38.0",
            "104.0",
            "42.0",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V25 Item 3 token {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "private var lastHeroTitlePosture: MarcoDevicePosture?",
            "DuoPostureLayoutMath.heroEditorialLayoutSpec(",
            "usesLeftAlignedHeroEditorial(",
        ):
            self.assertIn(token, detail_src, f"VideoDetailViewController.swift missing V25 Item 3 token {token}")

        # 5. Item 4: Bottom-right camera occlusion, orientation hint & dock lift across all 8 files
        for token in (
            "public enum DuoInterfaceOrientationHint",
            "case bottomEdgeCameraOcclusion",
            "duoInnerBottomCameraRailClearance: Double = 104.0",
            "duoOuterLandscapeBottomCameraRailClearance: Double = 90.0",
            "duoBottomCameraVerticalRailLowerBias: Double = 0.38",
            "duoBottomEdgeOcclusionMinYFraction: Double = 0.55",
            "public static func bottomEdgeOcclusionUnion(",
            "public static func hasBottomRightCameraAvoidance(",
            "public static func bottomFloatingDockBottomMargin(",
            "verticalRailBottomClearance",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V25 Item 4 token {token}")

        posture_model_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoDevicePosture.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "verticalSideDockBottomClearance",
            "interfaceOrientationHint",
            "verticalRailBottomClearance",
            "bottomEdgeOcclusionUnionRect",
            "hasBottomRightCameraAvoidance",
        ):
            self.assertIn(token, posture_model_src, f"MarcoDevicePosture.swift missing V25 Item 4 token {token}")

        posture_coord_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public static func interfaceOrientationHint(",
            "bottomEdgeOcclusionUnionRect(",
            "DuoPostureLayoutMath.duoBottomEdgeOcclusionMinYFraction",
            "DuoReservedRegion(kind: .bottomEdgeCameraOcclusion",
        ):
            self.assertIn(token, posture_coord_src, f"MarcoFormFactorPostureCoordinator.swift missing V25 Item 4 token {token}")

        vertical_dock_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoVerticalSideDockView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "verticalRailBottomClearance",
            "verticalSideDockBottomClearance",
            "bottomClearanceForTesting",
        ):
            self.assertIn(token, vertical_dock_src, f"MarcoVerticalSideDockView.swift missing V25 Item 4 token {token}")

        root_nav_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "snapshot.interfaceOrientationHint.rawValue",
            "snapshot.verticalRailBottomClearance",
            "DuoPostureLayoutMath.bottomFloatingDockBottomMargin(",
        ):
            self.assertIn(token, root_nav_src, f"RootNavigationCoordinator.swift missing V25 Item 4 token {token}")

        helix_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "StudioRibbonHelixViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "snapshot.interfaceOrientationHint.rawValue",
            "header.verticalRailBottomClearance",
        ):
            self.assertIn(token, helix_src, f"StudioRibbonHelixViewController.swift missing V25 Item 4 token {token}")

        curated_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "CuratedDiscoveryViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "snapshot.interfaceOrientationHint.rawValue",
            "header.verticalRailBottomClearance",
            "DuoPostureLayoutMath.bottomFloatingDockBottomMargin(",
        ):
            self.assertIn(token, curated_src, f"CuratedDiscoveryViewController.swift missing V25 Item 4 token {token}")

        self.assertIn(
            "header.verticalRailBottomClearance",
            detail_src,
            "VideoDetailViewController.swift missing V25 Item 4 bottom-camera clearance",
        )

        # 6. Item 5: iPhone & iPad minimum initial gallery card states (positive & negative checks)
        for token in (
            "private var zoomLevel: CGFloat = 0.0",
            "private var pinchStartZoomLevel: CGFloat = 0.0",
            "? 0.96 : 0.0",
        ):
            self.assertIn(token, helix_src, f"StudioRibbonHelixViewController.swift missing V25 Item 5 token {token}")
        self.assertNotIn(
            "zoomLevel: CGFloat = 0.42",
            helix_src,
            "StudioRibbonHelixViewController.swift must not retain stale default zoomLevel = 0.42",
        )
        self.assertNotIn(
            "? 0.96 : 0.16",
            helix_src,
            "StudioRibbonHelixViewController.swift handleDoubleTap must toggle back to 0.0, not 0.16",
        )

        for token in (
            "private var stackSpread: CGFloat = 0.0",
            "private var pinchStartSpread: CGFloat = 0.0",
            "private var spotlightZoom: CGFloat = 0.85",
            "private var pinchStartZoom: CGFloat = 0.85",
            "private var zoomProgress: CGFloat = 0.0",
            "private var isExpandedFocus: Bool = false",
            "private var isZoomInspected: Bool = false",
        ):
            self.assertIn(token, curated_src, f"CuratedDiscoveryViewController.swift missing V25 Item 5 token {token}")
        self.assertNotIn(
            "stackSpread: CGFloat = 0.38",
            curated_src,
            "CuratedDiscoveryViewController.swift must not retain stale default stackSpread = 0.38",
        )
        self.assertNotIn(
            "spotlightZoom: CGFloat = 1.0",
            curated_src,
            "CuratedDiscoveryViewController.swift must not retain stale default spotlightZoom = 1.0",
        )

        # 7. V25 Core unit test file exists, is strictly UIKit-free, and is registered in project.pbxproj
        v25_test_path = (
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V25ClearLogoAntiStillLandscapeLeftAndBottomCameraTests.swift"
        )
        self.assertTrue(
            v25_test_path.is_file(),
            "V25ClearLogoAntiStillLandscapeLeftAndBottomCameraTests.swift must exist",
        )
        v25_test_src = v25_test_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", v25_test_src),
            "V25ClearLogoAntiStillLandscapeLeftAndBottomCameraTests.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            f"../{v25_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "V25ClearLogoAntiStillLandscapeLeftAndBottomCameraTests.swift must be registered in project.pbxproj",
        )

    def test_v26_duo_header_curated_poster_clearlogo_and_ai_workshop_guardrails(self) -> None:
        """V26 (0.8.7 / 114) regression guardrails across Home scroll indicator/dirty labels, Duo side-rail occlusion separation & camera-hugging header, Curated coaxial stage/3D perspective fixes, Poster backfill/purity/anti-corporate ClearLogo, Player transparent ClearLogo overlay, and AI Lab dual-subpage split + Smart Danmu/Subtitle Hunters + Multi-Format Source Workshop."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 0. Version 0.8.7 (114) & bundle ID invariance
        ed = json.loads((IOS_DIR / "edition-versions.json").read_text(encoding="utf-8"))
        self.assertEqual(ed["ios"]["versionName"], "0.8.12")
        self.assertEqual(ed["ios"]["buildNumber"], 119)
        info_plist = plistlib.loads((IOS_DIR / "RunnerProject" / "Info.plist").read_bytes())
        self.assertEqual(info_plist.get("CFBundleIdentifier"), "com.pilipala.marcoMovie")

        # 1. Deliverable 1: Home scroll indicator cleanup + dirty folder/dir/directory remark sanitization
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "collectionView.showsVerticalScrollIndicator = false",
            "collectionView.automaticallyAdjustsScrollIndicatorInsets = false",
            "video.sanitizedRemarks",
            "video.sanitizedTag",
            ".marcoPosterArtworkDidResolve",
            "reloadVisibleArtworkIfNeeded()",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V26 token {token}")
        self.assertNotIn(
            "extraRightIndicatorInset",
            home_src,
            "HomeViewController.swift must remove extraRightIndicatorInset double indentation",
        )
        models_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Models" / "MarcoModels.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "nonDirectoryDirtyRemarkTokens",
            "sanitizeNonDirectoryLabel(",
            "public var sanitizedRemarks: String",
            "public enum PlayerClearLogoPosition",
            "public enum PlayerClearLogoVisibilityMode",
            "public var playerClearLogoPosition: PlayerClearLogoPosition",
            "public var playerClearLogoVisibilityMode: PlayerClearLogoVisibilityMode",
        ):
            self.assertIn(token, models_src, f"MarcoModels.swift missing V26 token {token}")

        # 2. Deliverable 2: Duo side-rail vertical occlusion separation + camera-hugging Row-1 + Live empty group column hide
        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "duoSideRailOcclusionEdgeBand: Double = 92.0",
            "duoRow1OcclusionPadding: Double = 10.0",
            "duoOuterPortraitTopRightAvoidance: Double = 88.0",
            "duoInnerTopRightAvoidance: Double = 116.0",
            "duoOuterPortraitContentBelowStatusMinY: Double = 76.0",
            "duoInnerContentBelowStatusMinY: Double = 76.0",
            "public static func isSideRailVerticalOcclusion(",
            "public static func sideRailVerticalOcclusionUnion(",
            "public static func topBarHorizontalOcclusionUnion(",
            "public static func row1DynamicEdgeAvoidances(",
            "public static func curatedDuoStageLayout(",
            "public static func curatedGoldChronicleCardLayout(",
            "public static func curatedHardcoverDeckHorizontalLayout(",
            "public static func playerClearLogoOverlayRect(",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V26 token {token}")

        live_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Live" / "LiveTvViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "hasLiveChannelsToDisplay",
            "updateEmptyGroupRailVisibility()",
            "groupTreeCollectionView.isHidden",
        ):
            self.assertIn(token, live_src, f"LiveTvViewController.swift missing V26 token {token}")

        search_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Search" / "SearchViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "MarcoInlinePageHeaderView",
            "touchReservedRegionsForUIKitTracking(",
            ".marcoDevicePostureDidChange",
            ".marcoPosterArtworkDidResolve",
            "reloadVisibleArtworkIfNeeded(",
        ):
            self.assertIn(token, search_src, f"SearchViewController.swift missing V26 token {token}")

        library_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Library" / "LibraryViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            ".marcoPosterArtworkDidResolve",
            "reloadVisibleArtworkIfNeeded(",
            "reloadVisibleRecentArtworkIfNeeded(",
        ):
            self.assertIn(token, library_src, f"LibraryViewController.swift missing V26 token {token}")

        # 3. Deliverable 3: Curated coaxial stage directly pinned to view edges + safeAreaInsets key + 3D perspective fixes
        curated_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "CuratedDiscoveryViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "stageDuoConstraints",
            "stageDuoTopConstraint",
            "viewSafeAreaInsetsDidChange()",
            "DuoPostureLayoutMath.curatedDuoStageLayout(",
            "DuoPostureLayoutMath.curatedGoldChronicleCardLayout(",
            "DuoPostureLayoutMath.curatedHardcoverDeckHorizontalLayout(",
        ):
            self.assertIn(token, curated_src, f"CuratedDiscoveryViewController.swift missing V26 token {token}")

        # 4. Deliverable 4: Poster backfill/reflow/purity + ClearLogo anti-corporate wordmark hardening
        loader_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterImageLoader.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "static let marcoPosterArtworkDidResolve",
            "mirrorPortraitArtworkToBackfillCache(",
            "mirrorScrapedPortraitArtwork(",
            "DoubanRequestThrottle",
            "fetchDoubanRexxarSubjectPicLargeUrl(",
            "isBaiduBaikeFilmTvEntityPage(",
            "extractBaiduBaikeFilmTvPolysemyUrl(",
            "isSocialGossipOrIdiomUrl(",
            "isImpurePosterByVisionOcrAsync(",
            "fetchTmdbOfficialPortraitBackfillUrls(",
        ):
            self.assertIn(token, loader_src, f"PosterImageLoader.swift missing V26 token {token}")

        book_filter_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "BookCoverArtworkFilter.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "baikeIdiomOrDictionaryCues",
            "isBaiduBaikeFilmTvEntityPage(",
            "extractBaiduBaikeFilmTvPolysemyUrl(",
            "socialGossipBlockedHostTokens",
            "socialGossipAndIdiomMarkers",
            "isSocialGossipOrIdiomUrl(",
            "isImpurePosterByVisionOcr(",
            "isImpurePosterByVisionOcrAsync(",
        ):
            self.assertIn(token, book_filter_src, f"BookCoverArtworkFilter.swift missing V26 token {token}")

        logo_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "StylizedTitleLogoService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "corporateTrademarkBlacklist",
            "allowedShortTitleFilmTvQualifierWords",
            "firstUnknownExtraShortTitleLatinWord(",
            "short_title_unknown_extra_word:",
            "corporate_trademark_rejected:",
            "buildWikimediaWikipediaTitleCandidates(",
            "buildWikimediaCommonsSearchQuery(",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing V26 token {token}")

        # 5. Deliverable 5: Player transparent ClearLogo overlay & bidirectional settings sync
        player_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "clearLogoOverlayImageView",
            "makePlayerClearLogoMenu()",
            "applyPlayerClearLogoVisibilityMode(",
            "applyPlayerClearLogoPosition(",
            "DuoPostureLayoutMath.playerClearLogoOverlayRect(",
            "triggerAiSmartDanmuHunt()",
            "triggerAiSmartSubtitleHunt()",
            "AiConfigurationSubpageViewController",
            "AiFeaturesSubpageViewController",
            "AiSourceWorkshopViewController",
        ):
            self.assertIn(token, player_src, f"CinemaPlayerViewController.swift missing V26 token {token}")

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "PlayerClearLogoVisibilityMode.allCases",
            "PlayerClearLogoPosition.allCases",
            "public final class AiConfigurationSubpageViewController",
            "public final class AiFeaturesSubpageViewController",
            "AiSourceWorkshopViewController(store: store)",
            "AiSmartDanmuHunterService(",
            "AiSmartSubtitleHunterService(",
        ):
            self.assertIn(token, settings_detail_src, f"SettingsDetailViewControllers.swift missing V26 token {token}")

        # 6. Deliverable 6 & 7: New Core services, Workshop VC & V26 Core unit test exist, UIKit-free where required, and registered in project.pbxproj
        core_new_files = [
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Parser" / "MarcoZipArchiveReader.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiSmartDanmuHunterService.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiSmartSubtitleHunterService.swift",
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiMultiFormatSourceBuilderService.swift",
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V26DuoHeaderCuratedPosterClearLogoAndAiWorkshopTests.swift",
        ]
        for path in core_new_files:
            self.assertTrue(path.is_file(), f"Missing V26 Core/Test file: {path}")
            src = path.read_text(encoding="utf-8")
            self.assertIsNone(
                re.search(r"(?m)^\s*import\s+UIKit\b", src),
                f"{path.name} must remain strictly UIKit-free for macOS swift test",
            )
            self.assertIn(
                f"../{path.relative_to(IOS_DIR).as_posix()}",
                referenced_paths,
                f"{path.name} must be registered in project.pbxproj",
            )

        workshop_vc_path = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "AiSourceWorkshopViewController.swift"
        )
        self.assertTrue(workshop_vc_path.is_file(), "AiSourceWorkshopViewController.swift must exist")
        self.assertIn(
            f"../{workshop_vc_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "AiSourceWorkshopViewController.swift must be registered in project.pbxproj",
        )

        # 7. V26.1 Real-Device Duo UX Polish Guardrails (Items 1–7)
        for token in (
            "public var playerClearLogoScale: Double",
            "public var playerClearLogoOffsetX: Double",
            "public var playerClearLogoOffsetY: Double",
            "clampPlayerClearLogoScale(",
            "clampPlayerClearLogoOffset(",
        ):
            self.assertIn(token, models_src, f"MarcoModels.swift missing V26.1 ClearLogo tuning token {token}")

        for token in (
            "public enum DuoOuterLandscapeCameraCorner",
            "public static func outerLandscapeCameraCorner(",
            "public enum DuoPlayerHudLayoutMode",
            "public static func duoPlayerHudLayout(",
            "public static func duoDetailOuterLandscapeLayout(",
            "public static func duoMiniPlayerOuterLandscapeLayout(",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing V26.1 token {token}")

        for token in (
            "floor(h * 0.89)",
            "round(h * 0.86)",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V26.1 hero height token {token}")

        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "heroContentBottomConstraint",
            "round(viewportH * 0.89)",
            "round(viewportH * 0.87)",
            "DuoPostureLayoutMath.duoDetailOuterLandscapeLayout(",
        ):
            self.assertIn(token, detail_src, f"VideoDetailViewController.swift missing V26.1 token {token}")

        split_mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "DuoPostureLayoutMath.duoMiniPlayerOuterLandscapeLayout(",
            "miniBottomBarPhysicalLeadingConstraint",
            "miniBottomBarPhysicalTrailingConstraint",
        ):
            self.assertIn(token, split_mini_src, f"SplitMiniPlayerViewController.swift missing V26.1 token {token}")

        for token in (
            "clearLogoAdjustPanel",
            "clearLogoScaleSlider",
            "clearLogoOffsetXSlider",
            "clearLogoOffsetYSlider",
            "mergedTopRightMoreButton",
            "DuoPostureLayoutMath.duoPlayerHudLayout(",
            "applyDuoPlayerHudLayout(",
            "makeMergedTopRightActionsMenu()",
        ):
            self.assertIn(token, player_src, f"CinemaPlayerViewController.swift missing V26.1 token {token}")

        for token in (
            "PlayerClearLogoTuningViewController",
            "marco.settings.playback.clear_logo_tuning",
            "marco.settings.clear_logo.scale_slider",
        ):
            self.assertIn(token, settings_detail_src, f"SettingsDetailViewControllers.swift missing V26.1 token {token}")

        v26_test_src = (
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "V26DuoHeaderCuratedPosterClearLogoAndAiWorkshopTests.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "testDuoPlayerHudDetailLeftRailAndOuterLandscapeMiniPlayerSplitMath",
            v26_test_src,
            "V26 test suite must cover V26.1 Duo player HUD, Detail left-rail, and Outer Landscape mini-player split math",
        )
        self.assertIn(
            "testV26_2IdiomPinyinClearLogoRejectionSchemaV5AndRefreshInvalidation",
            v26_test_src,
            "V26 test suite must cover V26.2 idiom/pinyin ClearLogo rejection, schema v5 migration, and refresh invalidation",
        )

        # 8. V26.2 Real-Device Player Toolbar Alignment, iPhone 17 Pro Max vs Duo Artwork Parity & Duo Search Symmetric Layout
        for token in (
            "bottomActionsScroll.contentInsetAdjustmentBehavior = .never",
            "specBadgeScrollView.contentInsetAdjustmentBehavior = .never",
            "tabletopDeckScrollView.contentInsetAdjustmentBehavior = .never",
            "resetBottomActionsScrollOriginIfNeeded()",
        ):
            self.assertIn(token, player_src, f"CinemaPlayerViewController.swift missing V26.2 token {token}")

        for token in (
            "SafeAreaNeutralHostView",
            "searchBarHost.neutralizesSafeAreaInsets = isDuoManaged",
            "siteFilterScroll.contentInsetAdjustmentBehavior = .never",
            "aiSuggestionsScroll.contentInsetAdjustmentBehavior = .never",
            "snapshot.isDuoOuterLandscape",
            "CmsVideo.sanitizeNonDirectoryLabel(",
        ):
            self.assertIn(token, search_src, f"SearchViewController.swift missing V26.2 token {token}")

        for token in (
            "currentCacheSchemaVersion = 5",
            "idiomDictionaryBlacklist",
            "containsChinesePinyinDiacritic(",
            "invalidateCachedLogo(",
            "candidateDownloadTimeoutSeconds: TimeInterval = 3.2",
        ):
            self.assertIn(token, logo_src, f"StylizedTitleLogoService.swift missing V26.2 token {token}")

        for token in (
            "keyArtCacheSchemaV4UserDefaultsKey",
            "minUhdPortraitPixelWidth: Int = 680",
            "invalidateTextlessKeyArt(",
            "IndexedStillRaceEvent",
        ):
            self.assertIn(token, loader_src, f"PosterImageLoader.swift missing V26.2 token {token}")

        for token in (
            "TmdbNetworkCoordinator.shared.resetCircuitBreakers()",
            "forceReloadArtworkAndLogo()",
            "forceRefreshVisibleHeroCells()",
            "depthTitleView.isResolvingClearLogo",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing V26.2 token {token}")

        depth_title_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "CinemaDepthTitleView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "isResolvingClearLogo",
            "let forceFullRefresh = forceRetryWithEnrichedMetadata && ignoreMissCache",
        ):
            self.assertIn(token, depth_title_src, f"CinemaDepthTitleView.swift missing V26.2 token {token}")

        # 9. Straight iPhone Duo Zero-False-Positive Guard & Clean Reinstall Orphaned Keychain Purge
        coordinator_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoFormFactorPostureCoordinator.swift"
        ).read_text(encoding="utf-8")
        attach_block = coordinator_src.split("public func attachLivePostureMonitoring(to view: UIView)", 1)[1].split(
            "public func touchReservedRegionsForUIKitTracking", 1
        )[0]
        attach_code_lines = "\n".join(
            line for line in attach_block.splitlines() if not line.lstrip().startswith("//")
        )
        self.assertNotIn(
            "hasConfirmedFoldableHardwareSession = true",
            attach_code_lines,
            "attachLivePostureMonitoring must NEVER latch hasConfirmedFoldableHardwareSession on UIHingeInteraction attach (exists on all iOS 27.1+ straight iPhones)",
        )
        for token in (
            "isDefinitiveStraightPhoneHardware",
            "screenIsNaturallyFoldableGeometry",
            "let shortToLong = min(w, h) / max(w, h)",
        ):
            self.assertIn(token, coordinator_src, f"MarcoFormFactorPostureCoordinator.swift missing straight-iPhone guard {token}")

        duo_math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "let hasDuoScreenAspect = shortToLongRatio >= duoOuterMinPortraitAspectRatio",
            "if hasDuoScreenAspect && horizontalRegular && !verticalCompact",
            "if w > h && hasDuoScreenAspect",
        ):
            self.assertIn(token, duo_math_src, f"DuoPostureLayoutMath.swift missing straight-iPhone aspect guard {token}")

        storage_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Storage" / "IOSStorageManager.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public static let shared = IOSStorageManager(purgeOrphanedKeychainIfFreshInstall: true)",
            "installSentinelDefaultsKey = \"marco_ios_install_sentinel_v1\"",
            "installSentinelFilename = \".install_sentinel_v1\"",
            "func removeAllData() throws",
            "func purgeOrphanedKeychainIfFreshInstall(",
            "LegacyFlutterMigrator.legacyFlutterKeychainService",
            "LegacyFlutterMigrator.migrationFlagKey",
        ):
            self.assertIn(token, storage_src, f"IOSStorageManager.swift missing fresh-install Keychain purge contract {token}")

        for token in (
            "testStraightSlabIPhonesNeverMisclassifyAsDuoEvenWithLatchOrAsymmetricEdges",
            "testFreshInstallPurgesOrphanedKeychainWhileInPlaceUpgradesPreserveCredentials",
            "testDolbyVisionRpuReshapingCurveExtractionValidationAndInheritance",
            "testDolbyVisionStartupHintDetectionAndEmptyVuiProfile5Guard",
            "testDolbyVisionBt2390EdrToneMappingShadowsMidtonesAndLiveHeadroomCap",
        ):
            self.assertIn(token, v26_test_src, f"V26 Swift test suite missing regression test {token}")

        # 10. Dolby Vision Startup Anti-Distortion, RPU Reshaping LUTs & BT.2390 Live EDR Tone-Mapping Guardrails
        dv_probe_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DolbyVisionStreamProbe.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public struct DolbyVisionReshapingProfile",
            "public static func hasDolbyVisionHint(",
            "private static func parseRpuDataMappingAndNlq(",
            "private static func buildValidatedReshapingProfile(",
            "public func probeRpuEnrichment(",
            "let hasObservedColorMetadata =",
        ):
            self.assertIn(token, dv_probe_src, f"DolbyVisionStreamProbe.swift missing DV reshaping/anti-distortion token {token}")

        profiles_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlayerProfiles.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public static func bt2390ToneMapBt2020ToLinear203(",
            "colorSpace: .extendedLinearDisplayP3,",
        ):
            self.assertIn(token, profiles_src, f"PlayerProfiles.swift missing DV BT.2390 EDR token {token}")

        av_engine_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoAvPlayerEngine.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "public static func currentEdrHeadroom(",
            av_engine_src,
            "MarcoAvPlayerEngine.swift missing live currentEdrHeadroom helper",
        )

        mpv_h_src = (
            IOS_DIR / "Sources" / "MarcoNativeBridges" / "include" / "MMMpvNativeBridge.h"
        ).read_text(encoding="utf-8")
        mpv_mm_src = (
            IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm"
        ).read_text(encoding="utf-8")
        for token in ("committedColorEpoch", "commitColorEpochAndRender:"):
            self.assertIn(token, mpv_h_src, f"MMMpvNativeBridge.h missing {token}")
            self.assertIn(token, mpv_mm_src, f"MMMpvNativeBridge.mm missing {token}")

        mpv_view_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "marcoSampleLumaReshapeLut",
            "marcoSampleChromaReshapeLut",
            "marcoBt2390ToneMapBt2020ToLinear203",
            "lockedMinAcceptedColorEpoch",
            "lockedHoldInitialFrameUntilFileSync",
            "commitColorEpochAndRender(",
            "MarcoAvPlayerEngine.currentEdrHeadroom(",
            "refreshLiveEdrHeadroomIfNeeded(",
            "UIScreen.brightnessDidChangeNotification",
            "DolbyVisionStreamProbe.hasDolbyVisionHint(",
            "scheduleBackgroundRpuEnrichmentIfNeeded(",
        ):
            self.assertIn(token, mpv_view_src, f"MarcoMpvMetalView.swift missing DV fix token {token}")

    def test_tmdb_novpn_clearlogo_doh_hedged_recovery_and_mirror_proxy_guardrails(self) -> None:
        """Guardrails for zero-VPN TMDB ClearLogo DoH RFC 8484 wire format, multi-provider merge, hedged recovery, mirror URL normalization, and connectivity diagnostics."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        doh_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "DohResolver.swift"
        ).read_text(encoding="utf-8")
        for token in (
            'makeIpDohEndpointUrl(bootstrapIp: "223.5.5.5", path: "/dns-query")',
            'makeIpDohEndpointUrl(bootstrapIp: "1.12.12.12", path: "/dns-query")',
            "multiProviderMergeWindowSeconds: TimeInterval = 0.22",
            "func recordGoodIp(",
            "func recordBadIp(",
            "func prioritizeIpsForHost(",
            "func mergeMultiProviderOutcomes(",
            "func orderIpsIpv4First(",
            "func buildDnsWireQuery(",
            "func buildDohWireQueryUrl(",
            "func parseDnsWireResponse(",
            "func parseDohAutoResponse(",
            "case aaaaGraceExpired",
            "knownGfwSinkholeIPv4s",
        ):
            self.assertIn(token, doh_src, f"DohResolver.swift missing no-VPN DoH hardening token {token}")

        tmdb_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Network" / "TmdbNetworkCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "noVpnHedgeDelaySeconds: TimeInterval = 0.75",
            "public struct TmdbConnectivityReport",
            "public static func normalizeApiMirrorBaseUrl(",
            "public static func normalizeImageMirrorBaseUrl(",
            "public func prefersFallbackRoute(for host: TmdbHostKind) -> Bool",
            "private static func makeUnifiedMirrorImageUrl(",
            "private static func looksLikeValidImageResponse(",
            "public func testConnectivity(",
            'URLQueryItem(name: "image_language", value: "zh")',
            "self.dohResolver.clearCache()",
        ):
            self.assertIn(token, tmdb_src, f"TmdbNetworkCoordinator.swift missing no-VPN ClearLogo/proxy token {token}")

        storage_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Storage" / "IOSStorageManager.swift"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "DohResolver.shared.clearCache()",
            storage_src,
            "IOSStorageManager.swift must clear DohResolver cache when TMDB key or mirrors change",
        )

        settings_detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "marco.settings.tmdb.test_connectivity",
            "func runTmdbConnectivityTest()",
            "TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl(",
            "TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl(",
            "TmdbNetworkCoordinator.shared.testConnectivity(",
            "测试 TMDB 连通性（API / 反代 / 图床）",
        ):
            self.assertIn(token, settings_detail_src, f"SettingsDetailViewControllers.swift missing TMDB diagnostic/proxy token {token}")

        novpn_test_path = (
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "TmdbNoVpnClearLogoAndMirrorProxyTests.swift"
        )
        self.assertTrue(novpn_test_path.is_file(), "TmdbNoVpnClearLogoAndMirrorProxyTests.swift must exist")
        novpn_test_src = novpn_test_path.read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s*import\s+UIKit\b", novpn_test_src),
            "TmdbNoVpnClearLogoAndMirrorProxyTests.swift must remain strictly UIKit-free for macOS swift test",
        )
        self.assertIn(
            f"../{novpn_test_path.relative_to(IOS_DIR).as_posix()}",
            referenced_paths,
            "TmdbNoVpnClearLogoAndMirrorProxyTests.swift must be registered in project.pbxproj",
        )
        for test_fn in (
            "testDohRfc8484WireQueryEncodingAndResponseParsing",
            "testDohMultiProviderMergePlaintextStaggerAaaaGraceAndGoodBadIpReputation",
            "testMirrorBaseUrlNormalizationNoDuplicatePathsAndCustomMirrorSuccessTracking",
            "testNoVpnHedgedRaceFastRecoveryStickyFallbackAndUnifiedApiMirrorImageFallback",
            "testKeylessReadOnlyWebChineseLogoQueryAndDohHedgedRecovery",
            "testConnectivityDiagnosticReportsForCustomMirrorAndOfficialFallback",
        ):
            self.assertIn(test_fn, novpn_test_src, f"TmdbNoVpnClearLogoAndMirrorProxyTests.swift missing {test_fn}")

    def test_ipad_adaptation_line_selection_awake_clearlogo_update_backup_and_tv_clock_contracts(self) -> None:
        prepare_ios.main(["--light-simulator", "--min-ios", "15.0"])
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. Core line selection resolver & layout math
        resolver_path = IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlaybackLineSelectionResolver.swift"
        self.assertTrue(resolver_path.is_file(), "PlaybackLineSelectionResolver.swift must exist")
        self.assertIn(f"../{resolver_path.relative_to(IOS_DIR).as_posix()}", referenced_paths)
        resolver_src = resolver_path.read_text(encoding="utf-8")
        for token in (
            "public struct SelectedLineSnapshot",
            "public enum PlaybackLineSelectionResolver",
            "public static func matchPreservedLineIndex(",
            "public static func resolveLineIndex(",
            "public static func shouldAutoFailoverOnPlaybackError(",
        ):
            self.assertIn(token, resolver_src)

        math_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "DuoPostureLayoutMath.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public static func padHeaderAlignedTopOffset(",
            "public static func padEditorialOrStudioMetrics(",
            "public static func padMosaicMetrics(",
            "public static func padMoodCapsuleMetrics(",
            "public static func padHotStreamMetrics(",
            "public static func padDetailHeroHeight(",
            "public static func padDetailUsesHorizontalControlDeck(",
            "public static func padDetailEpisodeMetrics(",
        ):
            self.assertIn(token, math_src)

        # 2. Home Hero seam removal, Portrait single-row dock alignment, curated full-row & enlarged iPad titles
        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("artworkContainer.layer.addSublayer(padLeftNarrativeScrimLayer)", home_src)
        self.assertNotIn("contentView.layer.addSublayer(padLeftNarrativeScrimLayer)", home_src)
        self.assertIn("padLeftNarrativeScrimLayer.frame = artworkContainer.bounds", home_src)
        self.assertIn("DuoPostureLayoutMath.padHeaderAlignedTopOffset(", home_src)
        self.assertIn("DuoPostureLayoutMath.padEditorialOrStudioMetrics(", home_src)
        self.assertIn("DuoPostureLayoutMath.padMosaicMetrics(", home_src)
        self.assertIn("DuoPostureLayoutMath.padMoodCapsuleMetrics(", home_src)
        self.assertIn("DuoPostureLayoutMath.padHotStreamMetrics(", home_src)

        top_bar_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "MarcoPadTopTabBarView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("public var isCompactPortraitPadLayout: Bool", top_bar_src)

        poster_cell_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "DesignSystem" / "PosterCardCell.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("UIFont.systemFont(ofSize: 16.5, weight: .semibold)", poster_cell_src)

        # 3. iPad Detail redesign & cross-device line selection preservation
        detail_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "VideoDetailViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "syncPadControlDeckLayout(for:",
            "DuoPostureLayoutMath.padDetailHeroHeight(",
            "DuoPostureLayoutMath.padDetailEpisodeMetrics(",
            "isHorizontalSingleCard:",
            "PlaybackLineSelectionResolver.resolveLineIndex(",
            "userExplicitlySelectedLine: hasUserExplicitlySelectedLine",
        ):
            self.assertIn(token, detail_src)

        mini_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "SplitMiniPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "userExplicitlySelectedLine: Bool = false",
            "PlaybackLineSelectionResolver.shouldAutoFailoverOnPlaybackError(",
            "PlaybackLineSelectionResolver.resolveLineIndex(",
            "userSelectedLineSnapshot = SelectedLineSnapshot.capture(",
        ):
            self.assertIn(token, mini_src)

        route_card_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Detail" / "PlaybackRouteControlCardView.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("computeDrawerRenderSignature(for:", route_card_src)

        # 4. Screen awake guard, ClearLogo HUD mutual exclusion, and TV-style playback time & clock overlay
        session_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoSharedPlaybackSession.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("public final class MarcoScreenAwakeGuard", session_src)
        self.assertIn("UIApplication.shared.isIdleTimerDisabled", session_src)

        player_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "MarcoScreenAwakeGuard.shared.setAwake(",
            "resolvedClearLogoTargetAlpha(hudVisible:",
            "marco.player.tv_time_clock_overlay",
            "updateAlwaysClockPlaybackTime()",
            "toggleAlwaysShowClock()",
        ):
            self.assertIn(token, player_src)

        # 5. Native iOS Software Update Settings page (TrollStore / ESign) & One-Tap Backup Export
        update_svc_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AppUpdateService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public struct UpdateDownloadProgress",
            "URLSessionDownloadDelegate",
            "officialDownloadPageUrl",
        ):
            self.assertIn(token, update_svc_src)

        settings_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Settings" / "SettingsDetailViewControllers.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "import UniformTypeIdentifiers",
            "func exportBackupFileNow(sourceView:",
            "UIDocumentPickerViewController(forOpeningContentTypes: [.json]",
            "final class SoftwareUpdateSummaryCell",
            "marco.settings.software_update.trollstore",
            "marco.settings.software_update.esign_share",
            "marco.settings.backup.export_file",
            "AppUpdateService.trollStoreInstallUrl(",
        ):
            self.assertIn(token, settings_src)

        # 6. UIKit-free Core test suite registered in Xcode project
        new_test_path = IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "PadAdaptationLineSelectionAndUpdateTests.swift"
        self.assertTrue(new_test_path.is_file())
        new_test_src = new_test_path.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"(?m)^\s*import\s+UIKit\b", new_test_src))
        self.assertIn(f"../{new_test_path.relative_to(IOS_DIR).as_posix()}", referenced_paths)

    def test_v27_hud_perf_cjk_subtitles_secondary_categories_and_swipe_back_guardrails(self) -> None:
        """Regression guardrails for HUD pull-up stutter, CJK subtitle stutter, Issue #279 secondary categories, and Issue #70 swipe-back gesture."""
        pbx_path = IOS_DIR / "RunnerProject" / "MarcoMovieIOS.xcodeproj" / "project.pbxproj"
        pbx = plistlib.loads(pbx_path.read_bytes())
        referenced_paths = {
            obj.get("path")
            for obj in pbx["objects"].values()
            if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
        }

        # 1. libmpv CJK subtitle stall elimination + triple-buffered render ring + C++ event throttling
        mpv_mm_src = (IOS_DIR / "Sources" / "MarcoNativeBridges" / "MMMpvNativeBridge.mm").read_text(encoding="utf-8")
        for token in (
            "static const int kMpvRingSlots = 3;",
            "QOS_CLASS_USER_INTERACTIVE",
            '"sub-font-provider", "none"',
            '"embeddedfonts", "no"',
            '"sub-visibility", "no"',
            '"sub-fonts-dir", ""',
            "lastTimePosEmit",
            "lastSubText",
        ):
            self.assertIn(token, mpv_mm_src, f"MMMpvNativeBridge.mm missing {token}")

        profiles_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Playback" / "PlayerProfiles.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public static func isBitmapSubtitleCodec(",
            "public static func shouldEnableMpvSubVisibility(",
            '"sub-font-provider": "none"',
            '"embeddedfonts": "no"',
        ):
            self.assertIn(token, profiles_src, f"PlayerProfiles.swift missing {token}")

        metal_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "MarcoMpvMetalView.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "lockedPendingMetalPixelBuffer",
            "drainPendingMetalRenderOnMetalQueue()",
            "syncEffectiveMpvSubVisibility(",
            "IosMpvProfile.shouldEnableMpvSubVisibility(",
            "IosMpvProfile.isBitmapSubtitleCodec(",
            'setPropertyString("sub-font-provider", value: "none")',
            'setPropertyString("embeddedfonts", value: "no")',
            'setPropertyString("sub-visibility", value: "no")',
        ):
            self.assertIn(token, metal_src, f"MarcoMpvMetalView.swift missing {token}")

        # 2. HUD pull-up compositing & UIKit subtitle hot-path optimizations
        player_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Player" / "CinemaPlayerViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "hudContainerView.layer.allowsGroupOpacity = false",
            "private let isEmbeddedInGlassSurface: Bool",
            "if !isEmbeddedInGlassSurface, #available(iOS 26.0, *)",
            "finalizeHiddenStatesAfterHudVisibilityTransition()",
            "applyRenderedSubtitleText(",
            "scheduleDeferredClearLogoLayoutForSubtitleChange()",
            "invalidateSubtitleCueRenderCache()",
            "updateScrubberUI(force: true)",
        ):
            self.assertIn(token, player_src, f"CinemaPlayerViewController.swift missing {token}")
        self.assertNotIn(
            "subtitleBackdropView.superview?.layoutIfNeeded()",
            player_src,
            "CinemaPlayerViewController must not call root layoutIfNeeded on subtitle cue updates",
        )
        self.assertNotIn(
            r"\(aspectMode.rawValue)|\(isHudVisible)|\(isScreenLocked)",
            player_src,
            "Stage layout signature must exclude transient isHudVisible/isScreenLocked flags",
        )

        ai_svc_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Services" / "AiService.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "private static let assTagRegex",
            "private static let htmlTagRegex",
            "if !hasBackslash && !hasBrace && !hasAngle",
        ):
            self.assertIn(token, ai_svc_src, f"AiService.swift missing {token}")

        # 3. Issue #279: Secondary Categories (`二级分类`) in CmsParser, HomeViewController & CatalogFilterSheetViewController
        parser_src = (
            IOS_DIR / "Sources" / "MarcoIOSCore" / "Parser" / "CmsParser.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "public enum CatalogCategoryHierarchy",
            "public static func topLevelCategories(",
            "public static func childCategories(",
            "public static func activeTopLevelCategoryId(",
            "public static func resolveFilterGroups(",
            "public static func primaryInlineSubFilterGroup(",
        ):
            self.assertIn(token, parser_src, f"CmsParser.swift missing {token}")

        home_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "HomeViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "case subCategoryFilterBar",
            "case subCategoryChip(",
            "case subFilterChip(",
            "CatalogCategoryHierarchy.childCategories(",
            "CatalogCategoryHierarchy.primaryInlineSubFilterGroup(",
        ):
            self.assertIn(token, home_src, f"HomeViewController.swift missing {token}")

        filter_sheet_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "Features" / "Home" / "CatalogFilterSheetViewController.swift"
        ).read_text(encoding="utf-8")
        for token in (
            'title: "二级分类"',
            "case secondaryCategory",
            "CatalogCategoryHierarchy.resolveFilterGroups(",
        ):
            self.assertIn(token, filter_sheet_src, f"CatalogFilterSheetViewController.swift missing {token}")

        # 4. Issue #70: Reliable iOS interactive swipe-back gesture across hidden-nav-bar screens
        root_nav_src = (
            IOS_DIR / "Sources" / "MarcoMovieIOS" / "App" / "RootNavigationCoordinator.swift"
        ).read_text(encoding="utf-8")
        for token in (
            "internal enum MarcoInteractivePopCoordinator",
            "MarcoInteractivePopCoordinator.ensureActive(on: navigationController)",
            "return x <= 44.0",
            "return otherGestureRecognizer is UIPanGestureRecognizer",
        ):
            self.assertIn(token, root_nav_src, f"RootNavigationCoordinator.swift missing {token}")

        for detail_rel in (
            "Features/Detail/VideoDetailViewController.swift",
            "Features/Detail/SplitMiniPlayerViewController.swift",
        ):
            detail_src = (IOS_DIR / "Sources" / "MarcoMovieIOS" / detail_rel).read_text(encoding="utf-8")
            self.assertIn("MarcoInteractivePopCoordinator.hasInstalledDelegate(on: nav)", detail_src)
            self.assertIn("shouldBeRequiredToFailBy otherGestureRecognizer", detail_src)
            self.assertNotIn("if popGesture.delegate == nil {", detail_src)

        # 5. UIKit-free Core unit test file exists and is registered in project.pbxproj
        v27_test_path = (
            IOS_DIR / "Tests" / "MarcoIOSCoreTests" / "PlayerHudSubtitlesAndSecondaryCategoryTests.swift"
        )
        self.assertTrue(v27_test_path.is_file())
        v27_test_src = v27_test_path.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"(?m)^\s*import\s+UIKit\b", v27_test_src))
        self.assertIn(f"../{v27_test_path.relative_to(IOS_DIR).as_posix()}", referenced_paths)


if __name__ == "__main__":
    unittest.main()



