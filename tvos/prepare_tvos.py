#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Prepare Apple TV (tvOS 16.0+) vendor sources, brand assets, and Xcode project."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import struct
import sys
import zlib

TVOS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TVOS_DIR.parent

QUICKJS_SRC_DIR = REPO_ROOT / "flutter" / "packages" / "quickjs_engine" / "native" / "cxx" / "quickjs"
CQUICKJS_DST_DIR = TVOS_DIR / "Sources" / "CQuickJS"
CQUICKJS_INCLUDE_DIR = CQUICKJS_DST_DIR / "include"

SHARED_PYTHON_HOST_DIR = REPO_ROOT / "shared" / "script-host" / "python-host"
SHARED_JS_HOST_DIR = REPO_ROOT / "shared" / "script-host" / "js-host"
SHARED_CATPAW_DIR = REPO_ROOT / "shared" / "catpaw"
TVOS_JS_HOST_DST_DIR = TVOS_DIR / "Sources" / "MarcoTVCore" / "Resources" / "js-host"
TVOS_CATPAW_DST_DIR = TVOS_DIR / "Sources" / "MarcoTVCore" / "Resources" / "catpaw"

REQUIRED_SHARED_JS_HOST_FILES = (
    "crypto-js.js",
    "catvod.mjs",
    "module-interop.js",
    "bootstrap.js",
    "crypto.LICENSE",
)

REQUIRED_CATPAW_JS_HOST_FILES = (
    "drpy-core.js",
)

# Node-only worker scripts are not needed on tvOS (QuickJS-NG executes DRPY2 & Guard adapters in-process,
# and Apple Foundation handles GBK/GB18030/Big5 natively via CFStringConvertEncodingToNSStringEncoding).
CATPAW_TVOS_SKIP_FILES = {
    "drpy-worker.cjs",
    "drpy-http.cjs",
    "drpy-bootstrap-worker.cjs",
    "drpy-encoding.cjs",
}

APP_ICON_512 = REPO_ROOT / "docs" / "images" / "app-icon-512.png"
BRAND_CATALOG = TVOS_DIR / "Sources" / "MarcoMovieTV" / "Brand.xcassets"
LOGO_MARK_CANDIDATES = (BRAND_CATALOG / "BrandLogoMark.imageset" / "logo_mark.png",)

RUNNER_DIR = TVOS_DIR / "RunnerProject"
XCODEPROJ_DIR = RUNNER_DIR / "MarcoMovieTV.xcodeproj"
XCSCHEMES_DIR = XCODEPROJ_DIR / "xcshareddata" / "xcschemes"
ASSETS_DIR = RUNNER_DIR / "Assets.xcassets"

PORTABLE_QUICKJS_C_FILES = (
    "quickjs.c",
    "libregexp.c",
    "libunicode.c",
    "dtoa.c",
)

PUBLIC_QUICKJS_HEADERS = (
    "quickjs.h",
    "quickjs-libc.h",
)

BUNDLE_IDENTIFIER = "com.pilipala.marcoMovie.tv"
MINIMUM_TVOS_VERSION = "16.0"


# ==============================================================================
# Pure-Python PNG Decoder / Resizer / Encoder (Zero External Dependencies)
# ==============================================================================


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgba(path: Path) -> tuple[int, int, list[bytes]]:
    """Decode an 8-bit RGB (color_type=2) or RGBA (color_type=6) PNG into RGBA rows."""
    data = path.read_bytes()
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: invalid PNG signature")

    pos = 8
    width = height = bit_depth = color_type = interlace = 0
    idat_chunks: list[bytes] = []
    while pos + 8 <= len(data):
        length, chunk_type = struct.unpack_from(">I4s", data, pos)
        chunk_data = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if chunk_type == b"IHDR":
            width, height, bit_depth, color_type, _comp, _flt, interlace = struct.unpack(
                ">IIBBBBB", chunk_data[:13]
            )
        elif chunk_type == b"IDAT":
            idat_chunks.append(chunk_data)
        elif chunk_type == b"IEND":
            break

    if width <= 0 or height <= 0 or bit_depth != 8 or color_type not in (2, 6) or interlace != 0:
        raise ValueError(
            f"{path}: unsupported PNG format ({width}x{height}, depth={bit_depth}, color={color_type})"
        )

    bpp = 3 if color_type == 2 else 4
    stride = width * bpp
    raw = zlib.decompress(b"".join(idat_chunks))
    expected_len = height * (1 + stride)
    if len(raw) < expected_len:
        raise ValueError(f"{path}: truncated decompressed IDAT stream")

    prev_row = bytearray(stride)
    rgba_rows: list[bytes] = []
    offset = 0
    for _ in range(height):
        flt = raw[offset]
        scan = raw[offset + 1 : offset + 1 + stride]
        offset += 1 + stride
        recon = bytearray(stride)

        if flt == 0:
            recon[:] = scan
        elif flt == 1:  # Sub
            for i in range(stride):
                left = recon[i - bpp] if i >= bpp else 0
                recon[i] = (scan[i] + left) & 0xFF
        elif flt == 2:  # Up
            for i in range(stride):
                recon[i] = (scan[i] + prev_row[i]) & 0xFF
        elif flt == 3:  # Average
            for i in range(stride):
                left = recon[i - bpp] if i >= bpp else 0
                recon[i] = (scan[i] + ((left + prev_row[i]) >> 1)) & 0xFF
        elif flt == 4:  # Paeth
            for i in range(stride):
                left = recon[i - bpp] if i >= bpp else 0
                up = prev_row[i]
                up_left = prev_row[i - bpp] if i >= bpp else 0
                recon[i] = (scan[i] + _paeth_predictor(left, up, up_left)) & 0xFF
        else:
            raise ValueError(f"{path}: unsupported PNG filter {flt}")

        prev_row = recon
        if bpp == 4:
            rgba_rows.append(bytes(recon))
        else:
            row_rgba = bytearray(width * 4)
            row_rgba[0::4] = recon[0::3]
            row_rgba[1::4] = recon[1::3]
            row_rgba[2::4] = recon[2::3]
            row_rgba[3::4] = b"\xff" * width
            rgba_rows.append(bytes(row_rgba))

    return width, height, rgba_rows


def resize_rgba_nearest(
    src_w: int, src_h: int, src_rows: list[bytes], dst_w: int, dst_h: int
) -> list[bytes]:
    """Fast area/nearest RGBA resizer in pure Python."""
    x_map = [min(src_w - 1, (x * src_w) // dst_w) * 4 for x in range(dst_w)]
    out_rows: list[bytes] = []
    for y in range(dst_h):
        sy = min(src_h - 1, (y * src_h) // dst_h)
        srow = src_rows[sy]
        drow = bytearray(dst_w * 4)
        pos = 0
        for sx4 in x_map:
            drow[pos : pos + 4] = srow[sx4 : sx4 + 4]
            pos += 4
        out_rows.append(bytes(drow))
    return out_rows


def resize_rgba_box(
    src_w: int, src_h: int, src_rows: list[bytes], dst_w: int, dst_h: int
) -> list[bytes]:
    """Smooth box-averaged RGBA downsampler for crisp brand marks."""
    out_rows: list[bytes] = []
    for dy in range(dst_h):
        y0 = (dy * src_h) // dst_h
        y1 = max(y0 + 1, ((dy + 1) * src_h) // dst_h)
        drow = bytearray(dst_w * 4)
        for dx in range(dst_w):
            x0 = (dx * src_w) // dst_w
            x1 = max(x0 + 1, ((dx + 1) * src_w) // dst_w)
            r_sum = g_sum = b_sum = a_sum = count = 0
            for sy in range(y0, min(src_h, y1)):
                srow = src_rows[sy]
                for sx in range(x0, min(src_w, x1)):
                    p = sx * 4
                    a = srow[p + 3]
                    r_sum += srow[p] * a
                    g_sum += srow[p + 1] * a
                    b_sum += srow[p + 2] * a
                    a_sum += a
                    count += 1
            pos = dx * 4
            if a_sum > 0 and count > 0:
                drow[pos] = min(255, r_sum // a_sum)
                drow[pos + 1] = min(255, g_sum // a_sum)
                drow[pos + 2] = min(255, b_sum // a_sum)
                drow[pos + 3] = min(255, a_sum // count)
        out_rows.append(bytes(drow))
    return out_rows


def _png_chunk(chunk_type: bytes, payload: bytes) -> bytes:
    crc = zlib.crc32(chunk_type)
    crc = zlib.crc32(payload, crc) & 0xFFFFFFFF
    return struct.pack(">I", len(payload)) + chunk_type + payload + struct.pack(">I", crc)


def encode_png_from_scanlines(width: int, height: int, color_type: int, raw_scanlines: bytes) -> bytes:
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    compressed = zlib.compress(raw_scanlines, level=6)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", compressed)
        + _png_chunk(b"IEND", b"")
    )


def render_centered_canvas_png(
    canvas_w: int,
    canvas_h: int,
    icon_w: int,
    icon_h: int,
    icon_rows_rgba: list[bytes],
    opaque_bg: tuple[int, int, int] | None,
) -> bytes:
    """Compose a centered RGBA icon onto either an opaque RGB gradient canvas or transparent RGBA canvas."""
    scaled_rows = resize_rgba_nearest(len(icon_rows_rgba[0]) // 4, len(icon_rows_rgba), icon_rows_rgba, icon_w, icon_h)
    ox = (canvas_w - icon_w) // 2
    oy = (canvas_h - icon_h) // 2

    scanlines = bytearray()
    if opaque_bg is not None:
        r0, g0, b0 = opaque_bg
        for y in range(canvas_h):
            # Subtle vertical studio gradient for living-room depth
            boost = (y * 14) // max(1, canvas_h)
            br = min(255, r0 + boost)
            bg = min(255, g0 + boost)
            bb = min(255, b0 + boost * 2)
            base_pixel = bytes((br, bg, bb))
            scanlines.append(0)  # Filter None
            if oy <= y < oy + icon_h:
                left = base_pixel * ox
                right = base_pixel * (canvas_w - ox - icon_w)
                srow = scaled_rows[y - oy]
                mid = bytearray(icon_w * 3)
                for ix in range(icon_w):
                    sr = srow[ix * 4]
                    sg = srow[ix * 4 + 1]
                    sb = srow[ix * 4 + 2]
                    sa = srow[ix * 4 + 3]
                    inv = 255 - sa
                    mid[ix * 3] = (sr * sa + br * inv) // 255
                    mid[ix * 3 + 1] = (sg * sa + bg * inv) // 255
                    mid[ix * 3 + 2] = (sb * sa + bb * inv) // 255
                scanlines.extend(left)
                scanlines.extend(mid)
                scanlines.extend(right)
            else:
                scanlines.extend(base_pixel * canvas_w)
        return encode_png_from_scanlines(canvas_w, canvas_h, 2, bytes(scanlines))

    empty_row = b"\x00" + (b"\x00\x00\x00\x00" * canvas_w)
    left_pad = b"\x00\x00\x00\x00" * ox
    right_pad = b"\x00\x00\x00\x00" * (canvas_w - ox - icon_w)
    for y in range(canvas_h):
        if oy <= y < oy + icon_h:
            scanlines.append(0)
            scanlines.extend(left_pad)
            scanlines.extend(scaled_rows[y - oy])
            scanlines.extend(right_pad)
        else:
            scanlines.extend(empty_row)
    return encode_png_from_scanlines(canvas_w, canvas_h, 6, bytes(scanlines))


def png_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: invalid PNG file")
    return struct.unpack(">II", data[16:24])


# ==============================================================================
# Step 1 & 2: Sync QuickJS-NG C/H & JS Host Runtime Scripts
# ==============================================================================


def sync_quickjs_sources() -> list[Path]:
    if not QUICKJS_SRC_DIR.is_dir():
        raise FileNotFoundError(f"QuickJS source directory missing: {QUICKJS_SRC_DIR}")

    CQUICKJS_DST_DIR.mkdir(parents=True, exist_ok=True)
    CQUICKJS_INCLUDE_DIR.mkdir(parents=True, exist_ok=True)

    copied: list[Path] = []
    for c_name in PORTABLE_QUICKJS_C_FILES:
        src = QUICKJS_SRC_DIR / c_name
        dst = CQUICKJS_DST_DIR / c_name
        shutil.copy2(src, dst)
        copied.append(dst)

    for h_file in sorted(QUICKJS_SRC_DIR.glob("*.h")):
        dst = CQUICKJS_DST_DIR / h_file.name
        shutil.copy2(h_file, dst)
        copied.append(dst)

    for pub_h in PUBLIC_QUICKJS_HEADERS:
        src = QUICKJS_SRC_DIR / pub_h
        if src.exists():
            dst = CQUICKJS_INCLUDE_DIR / pub_h
            shutil.copy2(src, dst)
            copied.append(dst)

    return copied


def _load_catpaw_manifest(shared_catpaw_dir: Path = SHARED_CATPAW_DIR) -> tuple[Path, list[dict]]:
    manifest_path = shared_catpaw_dir / "drpy-assets.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"CatPaw DRPY asset manifest missing: {manifest_path}")

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    files = manifest.get("files")
    if not isinstance(files, list) or not files:
        raise ValueError(f"Invalid drpy-assets.json manifest: {manifest_path}")
    return manifest_path, files


def _read_verified_catpaw_asset(entry: dict, shared_catpaw_dir: Path = SHARED_CATPAW_DIR) -> bytes:
    name = entry["name"]
    src = shared_catpaw_dir / name
    if not src.is_file():
        raise FileNotFoundError(f"Missing CatPaw asset '{name}': {src}")
    raw = src.read_bytes()
    if len(raw) != entry["bytes"] or hashlib.sha256(raw).hexdigest() != entry["sha256"]:
        raise ValueError(f"SHA-256 verification failed for CatPaw asset: {name}")
    return raw


def _clear_directory(path: Path) -> None:
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True, exist_ok=True)


def sync_js_host_assets(
    shared_js_host_dir: Path = SHARED_JS_HOST_DIR,
    shared_catpaw_dir: Path = SHARED_CATPAW_DIR,
    dst_dir: Path = TVOS_JS_HOST_DST_DIR,
) -> list[Path]:
    """Sync required JS host runtime assets from tracked shared/script-host/js-host/ and shared/catpaw/."""
    if not shared_js_host_dir.is_dir():
        raise FileNotFoundError(f"Shared js-host source directory missing: {shared_js_host_dir}")

    _, catpaw_entries = _load_catpaw_manifest(shared_catpaw_dir)
    catpaw_by_name = {entry["name"]: entry for entry in catpaw_entries}

    missing: list[str] = []
    for name in REQUIRED_SHARED_JS_HOST_FILES:
        src = shared_js_host_dir / name
        if not src.is_file():
            missing.append(f"{name} ({src})")
    for name in REQUIRED_CATPAW_JS_HOST_FILES:
        src = shared_catpaw_dir / name
        if not src.is_file():
            missing.append(f"{name} ({src})")
        elif name not in catpaw_by_name:
            missing.append(f"{name} (missing entry in drpy-assets.json)")

    if missing:
        raise FileNotFoundError(
            "Missing required tvOS js-host asset(s): " + ", ".join(missing)
        )

    _clear_directory(dst_dir)
    copied: list[Path] = []
    for name in REQUIRED_SHARED_JS_HOST_FILES:
        src = shared_js_host_dir / name
        dst = dst_dir / name
        shutil.copy2(src, dst)
        copied.append(dst)

    for name in REQUIRED_CATPAW_JS_HOST_FILES:
        raw = _read_verified_catpaw_asset(catpaw_by_name[name], shared_catpaw_dir)
        dst = dst_dir / name
        dst.write_bytes(raw)
        copied.append(dst)

    return copied


def sync_catpaw_assets(
    shared_catpaw_dir: Path = SHARED_CATPAW_DIR,
    dst_dir: Path = TVOS_CATPAW_DST_DIR,
) -> list[Path]:
    """Sync SHA-256 verified DRPY2 & Guard extractor/adapter assets from shared/catpaw/."""
    manifest_path, files = _load_catpaw_manifest(shared_catpaw_dir)

    _clear_directory(dst_dir)
    copied: list[Path] = []
    dst_manifest = dst_dir / "drpy-assets.json"
    shutil.copy2(manifest_path, dst_manifest)
    copied.append(dst_manifest)

    for entry in files:
        name = entry["name"]
        if name in CATPAW_TVOS_SKIP_FILES:
            continue
        raw = _read_verified_catpaw_asset(entry, shared_catpaw_dir)
        dst = dst_dir / name
        dst.write_bytes(raw)
        copied.append(dst)

    return copied


def resolve_logo_mark_png(candidates: tuple[Path, ...] = LOGO_MARK_CANDIDATES) -> Path:
    """Resolve the tracked transparent brand mark asset without referencing deleted directories."""
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    searched = ", ".join(str(p) for p in candidates)
    raise FileNotFoundError(f"Missing confirmed transparent brand mark asset (logo_mark.png); searched: {searched}")


# ==============================================================================
# Step 3: Generate tvOS BrandAssets (400x240, 800x480, 1280x768, Top Shelf)
# ==============================================================================


def _write_json(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def generate_tvos_xcassets() -> None:
    if not APP_ICON_512.is_file():
        raise FileNotFoundError(f"Missing confirmed opaque app icon asset: {APP_ICON_512}")
    logo_mark_path = resolve_logo_mark_png()

    _, _, opaque_rows = decode_png_rgba(APP_ICON_512)
    _, _, front_rows = decode_png_rgba(logo_mark_path)

    _write_json(ASSETS_DIR / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    brand_dir = ASSETS_DIR / "App Icon & Top Shelf Image.brandassets"
    _write_json(
        brand_dir / "Contents.json",
        {
            "assets": [
                {
                    "filename": "App Icon - App Store.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "1280x768",
                },
                {
                    "filename": "App Icon.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "400x240",
                },
                {
                    "filename": "Top Shelf Image Wide.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image-wide",
                    "size": "2320x720",
                },
                {
                    "filename": "Top Shelf Image.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image",
                    "size": "1920x720",
                },
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )

    def build_imagestack(stack_dir: Path, w1x: int, h1x: int, include_2x: bool) -> None:
        _write_json(
            stack_dir / "Contents.json",
            {
                "info": {"author": "xcode", "version": 1},
                "layers": [
                    {"filename": "Front.imagestacklayer"},
                    {"filename": "Back.imagestacklayer"},
                ],
            },
        )
        for layer_name, is_back in (("Back", True), ("Front", False)):
            layer_dir = stack_dir / f"{layer_name}.imagestacklayer"
            _write_json(layer_dir / "Contents.json", {"info": {"author": "xcode", "version": 1}})
            imgset_dir = layer_dir / "Content.imageset"
            imgset_dir.mkdir(parents=True, exist_ok=True)
            images_meta = []

            scales = [(1, w1x, h1x)] + ([(2, w1x * 2, h1x * 2)] if include_2x else [])
            for scale, cw, ch in scales:
                fname = f"{layer_name.lower()}_{cw}x{ch}.png"
                icon_dim = int(ch * (0.68 if not is_back else 0.0))
                if is_back:
                    # Solid dark studio backdrop with subtle vignette
                    png_bytes = render_centered_canvas_png(
                        cw, ch, max(4, ch // 4), max(4, ch // 4), opaque_rows, opaque_bg=(13, 16, 25)
                    )
                else:
                    png_bytes = render_centered_canvas_png(
                        cw, ch, icon_dim, icon_dim, front_rows, opaque_bg=None
                    )
                (imgset_dir / fname).write_bytes(png_bytes)
                images_meta.append({"filename": fname, "idiom": "tv", "scale": f"{scale}x"})

            _write_json(
                imgset_dir / "Contents.json",
                {"images": images_meta, "info": {"author": "xcode", "version": 1}},
            )

    build_imagestack(brand_dir / "App Icon.imagestack", 400, 240, include_2x=True)
    build_imagestack(brand_dir / "App Icon - App Store.imagestack", 1280, 768, include_2x=False)

    # Top Shelf banners (1920x720 and 2320x720)
    for set_name, tw, th, slug in (
        ("Top Shelf Image.imageset", 1920, 720, "topshelf_1920x720.png"),
        ("Top Shelf Image Wide.imageset", 2320, 720, "topshelf_wide_2320x720.png"),
    ):
        tdir = brand_dir / set_name
        tdir.mkdir(parents=True, exist_ok=True)
        banner_bytes = render_centered_canvas_png(tw, th, 340, 340, opaque_rows, opaque_bg=(11, 14, 22))
        (tdir / slug).write_bytes(banner_bytes)
        _write_json(
            tdir / "Contents.json",
            {
                "images": [{"filename": slug, "idiom": "tv", "scale": "1x"}],
                "info": {"author": "xcode", "version": 1},
            },
        )

    # Older preparations put the mark in the generated catalog. The app now
    # shares Brand.xcassets with its Swift package target.
    legacy_mark = ASSETS_DIR / "BrandLogoMark.imageset"
    if legacy_mark.is_dir():
        shutil.rmtree(legacy_mark)


# ==============================================================================
# Step 4: Generate Info.plist, Shared Scheme & Deterministic project.pbxproj
# ==============================================================================


def _pbx_id(tag: str) -> str:
    return hashlib.sha1(f"marco-tvos::{tag}".encode("utf-8")).hexdigest()[:24].upper()


def generate_info_plist() -> Path:
    RUNNER_DIR.mkdir(parents=True, exist_ok=True)
    info = {
        "CFBundleDevelopmentRegion": "zh_CN",
        "CFBundleDisplayName": "Marco Movie",
        "CFBundleExecutable": "MarcoMovieTV",
        "CFBundleIdentifier": BUNDLE_IDENTIFIER,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "MarcoMovieTV",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "LSRequiresIPhoneOS": True,
        "MinimumOSVersion": MINIMUM_TVOS_VERSION,
        "UIDeviceFamily": [3],
        "UIRequiredDeviceCapabilities": ["arm64"],
        "UIUserInterfaceStyle": "Dark",
        "TVTopShelfImage": {
            "TVTopShelfPrimaryImageWide": "Top Shelf Image Wide",
            "TVTopShelfPrimaryImage": "Top Shelf Image",
        },
        "NSLocalNetworkUsageDescription": "用于连接您配对的 Android 蜘蛛网关、接收手机扫码推送的配置、多端进度同步与本地流媒体头部代理。",
        "NSAppTransportSecurity": {
            "NSAllowsArbitraryLoads": True,
        },
    }
    plist_path = RUNNER_DIR / "Info.plist"
    plist_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML, sort_keys=False))
    return plist_path


def generate_xcodeproj(*, discover_recorder: bool = False) -> Path:
    XCODEPROJ_DIR.mkdir(parents=True, exist_ok=True)
    XCSCHEMES_DIR.mkdir(parents=True, exist_ok=True)

    c_sources = sorted((TVOS_DIR / "Sources" / "CQuickJS").glob("*.c"))
    core_swift_sources = sorted((TVOS_DIR / "Sources" / "MarcoTVCore").rglob("*.swift"))
    app_swift_sources = sorted((TVOS_DIR / "Sources" / "MarcoMovieTV").rglob("*.swift"))
    if discover_recorder:
        app_swift_sources.append(TVOS_DIR / "Tests" / "DiscoverCapture" / "SimulatorWindowRecorder.swift")
    test_swift_sources = sorted((TVOS_DIR / "Tests" / "MarcoTVCoreTests").rglob("*.swift"))
    sim_tests_dir = TVOS_DIR / "Tests" / "MarcoMovieTVSimulatorTests"
    if sim_tests_dir.is_dir():
        test_swift_sources.extend(sorted(sim_tests_dir.rglob("*.swift")))

    shared_test_sources = sorted((TVOS_DIR / "Tests" / "SimulatorFixtures").glob("*.swift"))
    remote_sources = sorted((TVOS_DIR / "Tests" / "MarcoMovieTVRemoteTests").glob("*.swift"))
    test_swift_sources.extend(shared_test_sources)

    objects: dict[str, dict] = {}

    def put(oid: str, payload: dict) -> str:
        objects[oid] = payload
        return oid

    def rel_to_runner(path: Path) -> str:
        # RunnerProject/ is directly inside tvos/
        rel = path.relative_to(TVOS_DIR).as_posix()
        return f"../{rel}"

    # File references & build files
    c_build_files: list[str] = []
    c_file_refs: list[str] = []
    for c_path in c_sources:
        rpath = rel_to_runner(c_path)
        fref = put(
            _pbx_id(f"fref:{rpath}"),
            {
                "isa": "PBXFileReference",
                "lastKnownFileType": "sourcecode.c.c",
                "name": c_path.name,
                "path": rpath,
                "sourceTree": "<group>",
            },
        )
        bfile = put(
            _pbx_id(f"bfile:cquickjs:{rpath}"),
            {"isa": "PBXBuildFile", "fileRef": fref},
        )
        c_file_refs.append(fref)
        c_build_files.append(bfile)

    core_build_files: list[str] = []
    core_file_refs: list[str] = []
    for s_path in core_swift_sources:
        rpath = rel_to_runner(s_path)
        fref = put(
            _pbx_id(f"fref:{rpath}"),
            {
                "isa": "PBXFileReference",
                "lastKnownFileType": "sourcecode.swift",
                "name": s_path.name,
                "path": rpath,
                "sourceTree": "<group>",
            },
        )
        bfile = put(
            _pbx_id(f"bfile:core:{rpath}"),
            {"isa": "PBXBuildFile", "fileRef": fref},
        )
        core_file_refs.append(fref)
        core_build_files.append(bfile)

    app_build_files: list[str] = []
    app_file_refs: list[str] = []
    for s_path in app_swift_sources:
        rpath = rel_to_runner(s_path)
        fref = put(
            _pbx_id(f"fref:{rpath}"),
            {
                "isa": "PBXFileReference",
                "lastKnownFileType": "sourcecode.swift",
                "name": s_path.name,
                "path": rpath,
                "sourceTree": "<group>",
            },
        )
        bfile = put(
            _pbx_id(f"bfile:app:{rpath}"),
            {"isa": "PBXBuildFile", "fileRef": fref},
        )
        app_file_refs.append(fref)
        app_build_files.append(bfile)

    def add_test_sources(tag: str, paths: list[Path]) -> tuple[list[str], list[str]]:
        build_files, file_refs = [], []
        for source in paths:
            path = rel_to_runner(source)
            ref = put(_pbx_id(f"fref:{path}"), {
                "isa": "PBXFileReference", "lastKnownFileType": "sourcecode.swift",
                "name": source.name, "path": path, "sourceTree": "<group>",
            })
            file_refs.append(ref)
            build_files.append(put(_pbx_id(f"bfile:{tag}:{path}"), {"isa": "PBXBuildFile", "fileRef": ref}))
        return build_files, file_refs

    test_build_files, test_file_refs = add_test_sources("tests", test_swift_sources)
    remote_build_files, remote_refs = add_test_sources("remoteTests", remote_sources + shared_test_sources)

    showcase_ref = put(_pbx_id("fref:DiscoverShowcaseAssets"), {
        "isa": "PBXFileReference", "lastKnownFileType": "folder", "name": "DiscoverShowcaseAssets",
        "path": "../Tests/DiscoverShowcaseAssets", "sourceTree": "<group>",
    })
    remote_refs.append(showcase_ref)
    showcase_build_file = put(_pbx_id("bfile:remoteTests:DiscoverShowcaseAssets"), {
        "isa": "PBXBuildFile", "fileRef": showcase_ref,
    })
    # Resource & product file references
    assets_fref = put(
        _pbx_id("fref:Assets.xcassets"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder.assetcatalog",
            "path": "Assets.xcassets",
            "sourceTree": "<group>",
        },
    )
    brand_fref = put(
        _pbx_id("fref:Brand.xcassets"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder.assetcatalog",
            "path": rel_to_runner(BRAND_CATALOG),
            "sourceTree": "<group>",
        },
    )
    jshost_fref = put(
        _pbx_id("fref:js-host"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "js-host",
            "path": "../Sources/MarcoTVCore/Resources/js-host",
            "sourceTree": "<group>",
        },
    )
    catpaw_fref = put(
        _pbx_id("fref:catpaw"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "catpaw",
            "path": "../Sources/MarcoTVCore/Resources/catpaw",
            "sourceTree": "<group>",
        },
    )
    info_fref = put(
        _pbx_id("fref:Info.plist"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "text.plist.xml",
            "path": "Info.plist",
            "sourceTree": "<group>",
        },
    )

    cquickjs_prod_ref = put(
        _pbx_id("prod:libCQuickJS.a"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "archive.ar",
            "includeInIndex": "0",
            "path": "libCQuickJS.a",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    core_prod_ref = put(
        _pbx_id("prod:libMarcoTVCore.a"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "archive.ar",
            "includeInIndex": "0",
            "path": "libMarcoTVCore.a",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    app_prod_ref = put(
        _pbx_id("prod:MarcoMovieTV.app"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "wrapper.application",
            "includeInIndex": "0",
            "path": "MarcoMovieTV.app",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    tests_prod_ref = put(
        _pbx_id("prod:MarcoMovieTVTests.xctest"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "wrapper.cfbundle",
            "includeInIndex": "0",
            "path": "MarcoMovieTVTests.xctest",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )

    remote_prod_ref = put(_pbx_id("prod:MarcoMovieTVRemoteTests.xctest"), {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.cfbundle", "includeInIndex": "0",
        "path": "MarcoMovieTVRemoteTests.xctest", "sourceTree": "BUILT_PRODUCTS_DIR",
    })

    assets_bfile = put(_pbx_id("bfile:Assets.xcassets"), {"isa": "PBXBuildFile", "fileRef": assets_fref})
    brand_bfile = put(_pbx_id("bfile:Brand.xcassets"), {"isa": "PBXBuildFile", "fileRef": brand_fref})
    jshost_bfile = put(_pbx_id("bfile:js-host"), {"isa": "PBXBuildFile", "fileRef": jshost_fref})
    catpaw_bfile = put(_pbx_id("bfile:catpaw"), {"isa": "PBXBuildFile", "fileRef": catpaw_fref})
    link_cquickjs_bfile = put(
        _pbx_id("bfile:link:libCQuickJS.a"), {"isa": "PBXBuildFile", "fileRef": cquickjs_prod_ref}
    )
    link_core_bfile = put(
        _pbx_id("bfile:link:libMarcoTVCore.a"), {"isa": "PBXBuildFile", "fileRef": core_prod_ref}
    )

    # Groups
    cquickjs_group = put(
        _pbx_id("grp:CQuickJS"),
        {"isa": "PBXGroup", "children": c_file_refs, "name": "CQuickJS", "sourceTree": "<group>"},
    )
    core_group = put(
        _pbx_id("grp:MarcoTVCore"),
        {"isa": "PBXGroup", "children": core_file_refs, "name": "MarcoTVCore", "sourceTree": "<group>"},
    )
    app_group = put(
        _pbx_id("grp:MarcoMovieTV"),
        {
            "isa": "PBXGroup",
            "children": app_file_refs + [assets_fref, brand_fref, jshost_fref, catpaw_fref, info_fref],
            "name": "MarcoMovieTV",
            "sourceTree": "<group>",
        },
    )
    tests_group = put(
        _pbx_id("grp:MarcoMovieTVTests"),
        {"isa": "PBXGroup", "children": list(dict.fromkeys(test_file_refs + remote_refs)), "name": "MarcoMovieTVTests", "sourceTree": "<group>"},
    )
    products_group = put(
        _pbx_id("grp:Products"),
        {
            "isa": "PBXGroup",
            "children": [cquickjs_prod_ref, core_prod_ref, app_prod_ref, tests_prod_ref, remote_prod_ref],
            "name": "Products",
            "sourceTree": "<group>",
        },
    )
    main_group = put(
        _pbx_id("grp:Main"),
        {
            "isa": "PBXGroup",
            "children": [cquickjs_group, core_group, app_group, tests_group, products_group],
            "sourceTree": "<group>",
        },
    )

    # Build phases
    c_sources_phase = put(
        _pbx_id("phase:sources:CQuickJS"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": c_build_files,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    core_sources_phase = put(
        _pbx_id("phase:sources:MarcoTVCore"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": core_build_files,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_sources_phase = put(
        _pbx_id("phase:sources:MarcoMovieTV"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": app_build_files,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_frameworks_phase = put(
        _pbx_id("phase:frameworks:MarcoMovieTV"),
        {
            "isa": "PBXFrameworksBuildPhase",
            "buildActionMask": "2147483647",
            "files": [link_core_bfile, link_cquickjs_bfile],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_resources_phase = put(
        _pbx_id("phase:resources:MarcoMovieTV"),
        {
            "isa": "PBXResourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": [assets_bfile, brand_bfile, jshost_bfile, catpaw_bfile],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_sources_phase = put(
        _pbx_id("phase:sources:MarcoMovieTVTests"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": test_build_files,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_frameworks_phase = put(
        _pbx_id("phase:frameworks:MarcoMovieTVTests"),
        {
            "isa": "PBXFrameworksBuildPhase",
            "buildActionMask": "2147483647",
            "files": [],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_resources_phase = put(
        _pbx_id("phase:resources:MarcoMovieTVTests"),
        {
            "isa": "PBXResourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": [],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )

    # Build configurations helper
    def make_config_list(tag: str, debug_settings: dict, release_settings: dict) -> str:
        dbg_id = put(
            _pbx_id(f"cfg:{tag}:Debug"),
            {"isa": "XCBuildConfiguration", "buildSettings": debug_settings, "name": "Debug"},
        )
        rel_id = put(
            _pbx_id(f"cfg:{tag}:Release"),
            {"isa": "XCBuildConfiguration", "buildSettings": release_settings, "name": "Release"},
        )
        return put(
            _pbx_id(f"cfglist:{tag}"),
            {
                "isa": "XCConfigurationList",
                "buildConfigurations": [dbg_id, rel_id],
                "defaultConfigurationIsVisible": "0",
                "defaultConfigurationName": "Release",
            },
        )

    editions_path = REPO_ROOT / "flutter" / "edition-versions.json"
    atv_ver = "0.1.1"
    atv_build = "2"
    if editions_path.is_file():
        try:
            ed = json.loads(editions_path.read_text(encoding="utf-8")).get("appletv", {})
            atv_ver = str(ed.get("versionName") or atv_ver)
            atv_build = str(ed.get("buildNumber") or atv_build)
        except Exception:
            pass

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CURRENT_PROJECT_VERSION": atv_build,
        "GCC_C_LANGUAGE_STANDARD": "gnu11",
        "MARKETING_VERSION": atv_ver,
        "SDKROOT": "appletvos",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "3",
        "TVOS_DEPLOYMENT_TARGET": MINIMUM_TVOS_VERSION,
    }
    proj_cfg_list = make_config_list(
        "Project",
        {**proj_common, "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "GCC_OPTIMIZATION_LEVEL": "0"},
        {**proj_common, "SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule"},
    )

    cquickjs_common = {
        "PRODUCT_NAME": "CQuickJS",
        "SKIP_INSTALL": "YES",
        "HEADER_SEARCH_PATHS": [
            "$(SRCROOT)/../Sources/CQuickJS",
            "$(SRCROOT)/../Sources/CQuickJS/include",
        ],
        "WARNING_CFLAGS": [
            "-Wno-unused-function",
            "-Wno-unused-variable",
            "-Wno-unused-parameter",
            "-Wno-unused-but-set-variable",
            "-Wno-shorten-64-to-32",
        ],
    }
    cquickjs_cfg_list = make_config_list(
        "CQuickJS",
        {
            **cquickjs_common,
            "GCC_PREPROCESSOR_DEFINITIONS": ["_GNU_SOURCE=1", 'CONFIG_VERSION=\\"ng-0.14.0\\"'],
        },
        {
            **cquickjs_common,
            "GCC_PREPROCESSOR_DEFINITIONS": [
                "_GNU_SOURCE=1",
                'CONFIG_VERSION=\\"ng-0.14.0\\"',
                "NDEBUG=1",
            ],
        },
    )

    core_common = {
        "DEFINES_MODULE": "YES",
        "PRODUCT_MODULE_NAME": "MarcoTVCore",
        "PRODUCT_NAME": "MarcoTVCore",
        "SKIP_INSTALL": "YES",
        "HEADER_SEARCH_PATHS": ["$(SRCROOT)/../Sources/CQuickJS/include"],
        "SWIFT_INCLUDE_PATHS": ["$(SRCROOT)/../Sources/CQuickJS/include"],
    }
    core_cfg_list = make_config_list(
        "MarcoTVCore",
        {**core_common, "ENABLE_TESTABILITY": "YES"},
        core_common,
    )

    app_common = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "App Icon & Top Shelf Image",
        "CODE_SIGNING_ALLOWED": "NO",
        "CODE_SIGN_IDENTITY": "",
        "CODE_SIGN_STYLE": "Manual",
        "INFOPLIST_FILE": "Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "LIBRARY_SEARCH_PATHS": ["$(inherited)", "$(BUILT_PRODUCTS_DIR)"],
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_IDENTIFIER,
        "PRODUCT_NAME": "MarcoMovieTV",
        "SWIFT_INCLUDE_PATHS": ["$(BUILT_PRODUCTS_DIR)", "$(SRCROOT)/../Sources/CQuickJS/include"],
    }
    app_debug = {
        **app_common,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) DEBUG",
        "DEAD_CODE_STRIPPING": "NO",
        "DEFINES_MODULE": "YES",
        "ENABLE_TESTABILITY": "YES",
        "OTHER_LDFLAGS": ["$(inherited)", "-force_load", "$(BUILT_PRODUCTS_DIR)/libMarcoTVCore.a"],
    }
    app_cfg_list = make_config_list("MarcoMovieTV", app_debug, app_common)

    tests_common = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "CODE_SIGN_STYLE": "Manual",
        "GENERATE_INFOPLIST_FILE": "YES",
        "HEADER_SEARCH_PATHS": ["$(SRCROOT)/../Sources/CQuickJS/include"],
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
        "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_IDENTIFIER}.tests",
        "PRODUCT_NAME": "MarcoMovieTVTests",
        "SWIFT_INCLUDE_PATHS": ["$(BUILT_PRODUCTS_DIR)", "$(SRCROOT)/../Sources/CQuickJS/include"],
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/MarcoMovieTV.app/MarcoMovieTV",
    }
    tests_cfg_list = make_config_list("MarcoMovieTVTests", tests_common, tests_common)

    remote_common = {
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_IDENTIFIER}.remoteTests",
        "PRODUCT_NAME": "MarcoMovieTVRemoteTests",
        "TEST_TARGET_NAME": "MarcoMovieTV",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
    }
    remote_cfg = make_config_list("MarcoMovieTVRemoteTests", remote_common, remote_common)

    # Targets & dependencies
    project_id = _pbx_id("project:MarcoMovieTV")
    cquickjs_target_id = _pbx_id("target:CQuickJS")
    core_target_id = _pbx_id("target:MarcoTVCore")
    app_target_id = _pbx_id("target:MarcoMovieTV")
    tests_target_id = _pbx_id("target:MarcoMovieTVTests")

    put(
        cquickjs_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": cquickjs_cfg_list,
            "buildPhases": [c_sources_phase],
            "buildRules": [],
            "dependencies": [],
            "name": "CQuickJS",
            "productName": "CQuickJS",
            "productReference": cquickjs_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )

    proxy_core_to_c = put(
        _pbx_id("proxy:core->cquickjs"),
        {
            "isa": "PBXContainerItemProxy",
            "containerPortal": project_id,
            "proxyType": "1",
            "remoteGlobalIDString": cquickjs_target_id,
            "remoteInfo": "CQuickJS",
        },
    )
    dep_core_to_c = put(
        _pbx_id("dep:core->cquickjs"),
        {"isa": "PBXTargetDependency", "target": cquickjs_target_id, "targetProxy": proxy_core_to_c},
    )

    put(
        core_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": core_cfg_list,
            "buildPhases": [core_sources_phase],
            "buildRules": [],
            "dependencies": [dep_core_to_c],
            "name": "MarcoTVCore",
            "productName": "MarcoTVCore",
            "productReference": core_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )

    proxy_app_to_c = put(
        _pbx_id("proxy:app->cquickjs"),
        {
            "isa": "PBXContainerItemProxy",
            "containerPortal": project_id,
            "proxyType": "1",
            "remoteGlobalIDString": cquickjs_target_id,
            "remoteInfo": "CQuickJS",
        },
    )
    dep_app_to_c = put(
        _pbx_id("dep:app->cquickjs"),
        {"isa": "PBXTargetDependency", "target": cquickjs_target_id, "targetProxy": proxy_app_to_c},
    )
    proxy_app_to_core = put(
        _pbx_id("proxy:app->core"),
        {
            "isa": "PBXContainerItemProxy",
            "containerPortal": project_id,
            "proxyType": "1",
            "remoteGlobalIDString": core_target_id,
            "remoteInfo": "MarcoTVCore",
        },
    )
    dep_app_to_core = put(
        _pbx_id("dep:app->core"),
        {"isa": "PBXTargetDependency", "target": core_target_id, "targetProxy": proxy_app_to_core},
    )

    put(
        app_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": app_cfg_list,
            "buildPhases": [app_sources_phase, app_frameworks_phase, app_resources_phase],
            "buildRules": [],
            "dependencies": [dep_app_to_c, dep_app_to_core],
            "name": "MarcoMovieTV",
            "productName": "MarcoMovieTV",
            "productReference": app_prod_ref,
            "productType": "com.apple.product-type.application",
        },
    )

    proxy_tests_to_app = put(
        _pbx_id("proxy:tests->app"),
        {
            "isa": "PBXContainerItemProxy",
            "containerPortal": project_id,
            "proxyType": "1",
            "remoteGlobalIDString": app_target_id,
            "remoteInfo": "MarcoMovieTV",
        },
    )
    dep_tests_to_app = put(
        _pbx_id("dep:tests->app"),
        {"isa": "PBXTargetDependency", "target": app_target_id, "targetProxy": proxy_tests_to_app},
    )
    put(
        tests_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": tests_cfg_list,
            "buildPhases": [tests_sources_phase, tests_frameworks_phase, tests_resources_phase],
            "buildRules": [],
            "dependencies": [dep_tests_to_app],
            "name": "MarcoMovieTVTests",
            "productName": "MarcoMovieTVTests",
            "productReference": tests_prod_ref,
            "productType": "com.apple.product-type.bundle.unit-test",
        },
    )

    remote_target_id = _pbx_id("target:MarcoMovieTVRemoteTests")
    remote_sources_phase = put(_pbx_id("phase:sources:MarcoMovieTVRemoteTests"), {
        "isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647",
        "files": remote_build_files, "runOnlyForDeploymentPostprocessing": "0",
    })
    remote_resources_phase = put(_pbx_id("phase:resources:MarcoMovieTVRemoteTests"), {
        "isa": "PBXResourcesBuildPhase", "buildActionMask": "2147483647",
        "files": [showcase_build_file], "runOnlyForDeploymentPostprocessing": "0",
    })
    remote_dependency = put(_pbx_id("dep:remoteTests->app"), {
        "isa": "PBXTargetDependency", "target": app_target_id, "targetProxy": proxy_tests_to_app,
    })
    put(remote_target_id, {
        "isa": "PBXNativeTarget", "buildConfigurationList": remote_cfg,
        "buildPhases": [remote_sources_phase, remote_resources_phase], "buildRules": [], "dependencies": [remote_dependency],
        "name": "MarcoMovieTVRemoteTests", "productName": "MarcoMovieTVRemoteTests",
        "productReference": remote_prod_ref, "productType": "com.apple.product-type.bundle.ui-testing",
    })

    put(
        project_id,
        {
            "isa": "PBXProject",
            "attributes": {
                "LastSwiftUpdateCheck": "1500",
                "LastUpgradeCheck": "1500",
                "TargetAttributes": {
                    tests_target_id: {"TestTargetID": app_target_id},
                    remote_target_id: {"TestTargetID": app_target_id},
                },
            },
            "buildConfigurationList": proj_cfg_list,
            "compatibilityVersion": "Xcode 14.0",
            "developmentRegion": "zh_CN",
            "hasScannedForEncodings": "0",
            "knownRegions": ["en", "zh_CN", "Base"],
            "mainGroup": main_group,
            "productRefGroup": products_group,
            "projectDirPath": "",
            "projectRoot": "",
            "targets": [cquickjs_target_id, core_target_id, app_target_id, tests_target_id, remote_target_id],
        },
    )

    pbx_root = {
        "archiveVersion": "1",
        "classes": {},
        "objectVersion": "56",
        "objects": objects,
        "rootObject": project_id,
    }
    pbxproj_path = XCODEPROJ_DIR / "project.pbxproj"
    pbxproj_path.write_bytes(plistlib.dumps(pbx_root, fmt=plistlib.FMT_XML, sort_keys=True))

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.7">
   <BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{cquickjs_target_id}" BuildableName="libCQuickJS.a" BlueprintName="CQuickJS" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{core_target_id}" BuildableName="libMarcoTVCore.a" BlueprintName="MarcoTVCore" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target_id}" BuildableName="MarcoMovieTV.app" BlueprintName="MarcoMovieTV" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests_target_id}" BuildableName="MarcoMovieTVTests.xctest" BlueprintName="MarcoMovieTVTests" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{remote_target_id}" BuildableName="MarcoMovieTVRemoteTests.xctest" BlueprintName="MarcoMovieTVRemoteTests" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
         <TestableReference skipped="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests_target_id}" BuildableName="MarcoMovieTVTests.xctest" BlueprintName="MarcoMovieTVTests" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </TestableReference>
         <TestableReference skipped="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{remote_target_id}" BuildableName="MarcoMovieTVRemoteTests.xctest" BlueprintName="MarcoMovieTVRemoteTests" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target_id}" BuildableName="MarcoMovieTV.app" BlueprintName="MarcoMovieTV" ReferencedContainer="container:MarcoMovieTV.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""
    (XCSCHEMES_DIR / "MarcoMovieTV.xcscheme").write_text(scheme_xml, encoding="utf-8")
    return pbxproj_path


def prepare_all() -> dict[str, object]:
    copied_qjs = sync_quickjs_sources()
    copied_js = sync_js_host_assets()
    # Include the portable, repository-owned Skulpt host and its license notices.
    # js-host is a folder resource in both Xcode and SwiftPM.
    shutil.copytree(SHARED_PYTHON_HOST_DIR, TVOS_JS_HOST_DST_DIR / "python-host")
    copied_catpaw = sync_catpaw_assets()
    generate_tvos_xcassets()
    info_plist = generate_info_plist()
    pbxproj = generate_xcodeproj()
    return {
        "quickjs_files": len(copied_qjs),
        "js_host_files": len(copied_js),
        "catpaw_files": len(copied_catpaw),
        "info_plist": str(info_plist),
        "pbxproj": str(pbxproj),
    }


def main() -> None:
    summary = prepare_all()
    print(
        f"Prepared tvOS workspace: {summary['quickjs_files']} QuickJS files, "
        f"{summary['js_host_files']} JS host scripts, "
        f"{summary['catpaw_files']} CatPaw DRPY/Guard assets, "
        f"Xcode project -> {summary['pbxproj']}"
    )


if __name__ == "__main__":
    main()
