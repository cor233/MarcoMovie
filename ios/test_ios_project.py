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
    version: str = "0.8.0",
    build: str = "107",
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
            original_macho = _make_synthetic_macho(minos_packed=0x000F0000)
            app_dir = _make_mock_ios_app(
                tmp_path / "MarcoMovieIOS.app",
                version="0.8.0",
                build="107",
                min_ios="15.0",
                macho_bytes=original_macho,
                include_dsym=True,
            )
            ipa_out = tmp_path / "MarcoMovie-0.8.0-ios-unsigned.ipa"
            patch_ios_ipa.main(
                [
                    str(app_dir),
                    "--min-ios",
                    "15.0",
                    "--expected-version",
                    "0.8.0",
                    "--expected-build",
                    "107",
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
                version="0.8.0",
                build="107",
                min_ios="14.0",
                macho_bytes=_make_synthetic_macho(minos_packed=0x000E0000, use_version_min_cmd=True),
            )
            report14 = patch_ios_ipa.validate_app(
                app14,
                max_min_ios="14.0",
                expected_version="0.8.0",
                expected_build="107",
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
            app_dir = _make_mock_ios_app(Path(tmp) / "MarcoMovieIOS.app", version="0.7.9", build="107")
            with self.assertRaisesRegex(ValueError, "CFBundleShortVersionString"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0", expected_version="0.8.0")

        # Negative case 5: reject wrong expected build
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = _make_mock_ios_app(Path(tmp) / "MarcoMovieIOS.app", version="0.8.0", build="99")
            with self.assertRaisesRegex(ValueError, "CFBundleVersion"):
                patch_ios_ipa.validate_app(app_dir, max_min_ios="15.0", expected_build="107")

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
            for idx, raw_line in enumerate(sf.read_text(encoding="utf-8").splitlines(), start=1):
                code_line = re.sub(r"//.*$", "", raw_line)
                for sym in banned_symbols:
                    self.assertNotIn(
                        sym,
                        code_line,
                        f"{sf.relative_to(IOS_DIR)}:{idx}: banned iOS 15+ / invalid SF Symbol {sym}",
                    )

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
            "RootNavigationCoordinator must mount MarcoVerticalSideDockView for Duo Outer & Inner Landscape",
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


if __name__ == "__main__":
    unittest.main()
