#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Prepare native iOS / iPadOS vendor sources, brand assets, frameworks, and Xcode project."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zlib

IOS_DIR = Path(__file__).resolve().parent
REPO_ROOT = IOS_DIR.parent

EDITION_VERSIONS_PATH = IOS_DIR / "edition-versions.json"
BUNDLE_IDENTIFIER = "com.pilipala.marcoMovie"
DEFAULT_MIN_IOS = "15.0"

QUICKJS_SRC_DIR = REPO_ROOT / "flutter" / "packages" / "quickjs_engine" / "native" / "cxx" / "quickjs"
CQUICKJS_DST_DIR = IOS_DIR / "Sources" / "CQuickJS"
CQUICKJS_INCLUDE_DIR = CQUICKJS_DST_DIR / "include"

SHARED_JS_HOST_DIR = REPO_ROOT / "shared" / "script-host" / "js-host"
SHARED_CATPAW_DIR = REPO_ROOT / "shared" / "catpaw"
SHARED_SHADERS_DIR = REPO_ROOT / "flutter" / "assets" / "shaders" / "anime4k"
SHARED_UI_SPEC_DIR = REPO_ROOT / "shared" / "ui-spec"

IOS_JS_HOST_DST_DIR = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "js-host"
IOS_CATPAW_DST_DIR = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "catpaw"
IOS_SHADERS_DST_DIR = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "shaders" / "anime4k"
IOS_UI_SPEC_DST_DIR = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "ui-spec"

REQUIRED_SHARED_JS_HOST_FILES = (
    "crypto-js.js",
    "catvod.mjs",
    "cat-lib.mjs",
    "utils-lib.mjs",
    "lodash-shim.mjs",
    "cheerio-bridge.mjs",
    "jsonpath.mjs",
    "jsonpath.LICENSE",
    "http-shim.mjs",
    "module-interop.js",
    "bootstrap.js",
    "crypto.LICENSE",
)

REQUIRED_UI_SPEC_FILES = (
    "badge-rules.json",
)

REQUIRED_CATPAW_JS_HOST_FILES = (
    "drpy-core.js",
)

EXTRA_CATPAW_NODE_FILES = (
    "host.cjs",
    "fetch.cjs",
    "fetch-LICENSE.txt",
    "fetch-provenance.json",
    "node-mobile-LICENSE.txt",
)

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

APP_ICON_CANDIDATES = (
    REPO_ROOT / "flutter" / "brand" / "ios" / "1024.png",
    REPO_ROOT / "docs" / "images" / "app-icon-512.png",
)

LOGO_MARK_CANDIDATES = (
    REPO_ROOT / "android-tv" / "src" / "main" / "res" / "drawable-nodpi" / "logo_mark.png",
    REPO_ROOT / "android-mobile" / "src" / "main" / "res" / "drawable-nodpi" / "logo_mark.png",
)

BRAND_HORIZONTAL_DARK_CANDIDATES = (
    REPO_ROOT / "docs" / "images" / "brand-horizontal-dark.png",
)

BRAND_HORIZONTAL_LIGHT_CANDIDATES = (
    REPO_ROOT / "docs" / "images" / "brand-horizontal-light.png",
)

RUNNER_DIR = IOS_DIR / "RunnerProject"
XCODEPROJ_DIR = RUNNER_DIR / "MarcoMovieIOS.xcodeproj"
XCSCHEMES_DIR = XCODEPROJ_DIR / "xcshareddata" / "xcschemes"
ASSETS_DIR = RUNNER_DIR / "Assets.xcassets"

MPV_XCFRAMEWORKS_VERSION = "v0.6.0"
MPV_XCFRAMEWORKS_ASSET = f"libmpv-xcframeworks_{MPV_XCFRAMEWORKS_VERSION}_ios-universal-video-default.tar.gz"
MPV_XCFRAMEWORKS_SHA256 = "a95bc18508af26136b8a408341c05b5585d644ec013f00ac07db09d2e28d36ae"
MPV_XCFRAMEWORKS_URL = (
    f"https://github.com/media-kit/libmpv-darwin-build/releases/download/"
    f"{MPV_XCFRAMEWORKS_VERSION}/{MPV_XCFRAMEWORKS_ASSET}"
)

APP_ICON_SLOTS: tuple[tuple[str, str, str, int], ...] = (
    ("iphone", "20x20", "2x", 40),
    ("iphone", "20x20", "3x", 60),
    ("iphone", "29x29", "2x", 58),
    ("iphone", "29x29", "3x", 87),
    ("iphone", "40x40", "2x", 80),
    ("iphone", "40x40", "3x", 120),
    ("iphone", "60x60", "2x", 120),
    ("iphone", "60x60", "3x", 180),
    ("ipad", "20x20", "1x", 20),
    ("ipad", "20x20", "2x", 40),
    ("ipad", "29x29", "1x", 29),
    ("ipad", "29x29", "2x", 58),
    ("ipad", "40x40", "1x", 40),
    ("ipad", "40x40", "2x", 80),
    ("ipad", "76x76", "1x", 76),
    ("ipad", "76x76", "2x", 152),
    ("ipad", "83.5x83.5", "2x", 167),
    ("ios-marketing", "1024x1024", "1x", 1024),
)

NS_BONJOUR_SERVICES = [
    "_marcomovie-cast._tcp",
    "_airplay._tcp",
    "_raop._tcp",
    "_lelink._tcp",
    "_lebo._tcp",
    "_googlecast._tcp",
    "_dlna._tcp",
    "_upnp._tcp",
    "_http._tcp",
]

LS_APPLICATION_QUERIES_SCHEMES = [
    "apple-magnifier",
    "qklink",
    "qkcloudlink",
    "quark",
    "uclink",
    "ucliteioslink",
    "ucbrowser",
    "bdnetdisk",
    "baiduyun",
    "baiduyunipad",
    "baiduboxapp",
    "smartdrive",
    "alipan",
    "aliyundrive",
    "oof",
    "115",
    "u115",
    "thunder",
    "xunlei",
    "cloud189",
    "pan123",
    "pikpak",
    "tbopen",
    "taobao",
]


# ==============================================================================
# Version & Helper Utilities
# ==============================================================================


def parse_version_tuple(version_str: str) -> tuple[int, int, int]:
    parts = [int(p) for p in version_str.strip().split(".") if p.strip().isdigit()]
    while len(parts) < 3:
        parts.append(0)
    return parts[0], parts[1], parts[2]


def read_ios_edition_version(path: Path = EDITION_VERSIONS_PATH) -> tuple[str, str]:
    version = "0.8.12"
    build = "119"
    if path.is_file():
        data = json.loads(path.read_text(encoding="utf-8")).get("ios", {})
        version = str(data.get("versionName") or version)
        build = str(data.get("buildNumber") or build)
    return version, build


def _write_json(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def _clear_directory(path: Path) -> None:
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True, exist_ok=True)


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
        elif flt == 1:
            for i in range(stride):
                left = recon[i - bpp] if i >= bpp else 0
                recon[i] = (scan[i] + left) & 0xFF
        elif flt == 2:
            for i in range(stride):
                recon[i] = (scan[i] + prev_row[i]) & 0xFF
        elif flt == 3:
            for i in range(stride):
                left = recon[i - bpp] if i >= bpp else 0
                recon[i] = (scan[i] + ((left + prev_row[i]) >> 1)) & 0xFF
        elif flt == 4:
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


def _downsample_rgba_half(src_w: int, src_h: int, src_rows: list[bytes]) -> tuple[int, int, list[bytes]]:
    """Fast 2x2 alpha-weighted halving for high-speed mip pyramid generation."""
    dst_w = max(1, src_w // 2)
    dst_h = max(1, src_h // 2)
    out_rows: list[bytes] = []
    for dy in range(dst_h):
        r0 = src_rows[min(src_h - 1, dy * 2)]
        r1 = src_rows[min(src_h - 1, dy * 2 + 1)]
        drow = bytearray(dst_w * 4)
        for dx in range(dst_w):
            p0 = min(src_w - 1, dx * 2) * 4
            p1 = min(src_w - 1, dx * 2 + 1) * 4
            a00 = r0[p0 + 3]
            a01 = r0[p1 + 3]
            a10 = r1[p0 + 3]
            a11 = r1[p1 + 3]
            a_sum = a00 + a01 + a10 + a11
            dp = dx * 4
            if a_sum > 0:
                drow[dp] = (r0[p0] * a00 + r0[p1] * a01 + r1[p0] * a10 + r1[p1] * a11) // a_sum
                drow[dp + 1] = (r0[p0 + 1] * a00 + r0[p1 + 1] * a01 + r1[p0 + 1] * a10 + r1[p1 + 1] * a11) // a_sum
                drow[dp + 2] = (r0[p0 + 2] * a00 + r0[p1 + 2] * a01 + r1[p0 + 2] * a10 + r1[p1 + 2] * a11) // a_sum
                drow[dp + 3] = a_sum >> 2
        out_rows.append(bytes(drow))
    return dst_w, dst_h, out_rows


def _build_mip_pyramid(src_w: int, src_h: int, src_rows: list[bytes]) -> list[tuple[int, int, list[bytes]]]:
    levels = [(src_w, src_h, src_rows)]
    w, h, rows = src_w, src_h, src_rows
    while w >= 64 and h >= 64:
        w, h, rows = _downsample_rgba_half(w, h, rows)
        levels.append((w, h, rows))
    return levels


def resize_rgba_box(
    src_w: int, src_h: int, src_rows: list[bytes], dst_w: int, dst_h: int
) -> list[bytes]:
    """Smooth box-averaged RGBA resizer."""
    if src_w == dst_w and src_h == dst_h:
        return src_rows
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


def resize_from_pyramid(
    pyramid: list[tuple[int, int, list[bytes]]], dst_w: int, dst_h: int
) -> list[bytes]:
    chosen = pyramid[0]
    for level in pyramid:
        if level[0] >= dst_w and level[1] >= dst_h:
            chosen = level
        else:
            break
    return resize_rgba_box(chosen[0], chosen[1], chosen[2], dst_w, dst_h)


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


def encode_rgba_png(width: int, height: int, rgba_rows: list[bytes]) -> bytes:
    raw = b"".join(b"\x00" + row for row in rgba_rows)
    return encode_png_from_scanlines(width, height, 6, raw)


def encode_opaque_rgb_png(
    width: int, height: int, rgba_rows: list[bytes], bg: tuple[int, int, int] = (13, 16, 25)
) -> bytes:
    br, bg_c, bb = bg
    scanlines = bytearray()
    for row in rgba_rows:
        scanlines.append(0)
        rgb = bytearray(width * 3)
        for x in range(width):
            p = x * 4
            a = row[p + 3]
            if a == 255:
                rgb[x * 3] = row[p]
                rgb[x * 3 + 1] = row[p + 1]
                rgb[x * 3 + 2] = row[p + 2]
            elif a == 0:
                rgb[x * 3] = br
                rgb[x * 3 + 1] = bg_c
                rgb[x * 3 + 2] = bb
            else:
                inv = 255 - a
                rgb[x * 3] = (row[p] * a + br * inv) // 255
                rgb[x * 3 + 1] = (row[p + 1] * a + bg_c * inv) // 255
                rgb[x * 3 + 2] = (row[p + 2] * a + bb * inv) // 255
        scanlines.extend(rgb)
    return encode_png_from_scanlines(width, height, 2, bytes(scanlines))


def crop_rgba_to_content(
    src_w: int, src_h: int, src_rows: list[bytes], pad: int = 4
) -> tuple[int, int, list[bytes]]:
    """Crop RGBA rows to the non-transparent (alpha > 0) bounding box with clamped padding."""
    if src_w <= 0 or src_h <= 0 or not src_rows:
        return src_w, src_h, src_rows

    min_x, min_y = src_w, src_h
    max_x, max_y = -1, -1
    for y, row in enumerate(src_rows):
        alpha = row[3::4]
        lstrip = alpha.lstrip(b"\x00")
        if not lstrip:
            continue
        row_min_x = src_w - len(lstrip)
        row_max_x = len(alpha.rstrip(b"\x00")) - 1
        if y < min_y:
            min_y = y
        if y > max_y:
            max_y = y
        if row_min_x < min_x:
            min_x = row_min_x
        if row_max_x > max_x:
            max_x = row_max_x

    if max_x < 0 or max_y < 0:
        return src_w, src_h, src_rows

    margin = max(0, int(pad))
    x0 = max(0, min_x - margin)
    y0 = max(0, min_y - margin)
    x1 = min(src_w, max_x + 1 + margin)
    y1 = min(src_h, max_y + 1 + margin)
    b0 = x0 * 4
    b1 = x1 * 4
    cropped_rows = [src_rows[y][b0:b1] for y in range(y0, y1)]
    return x1 - x0, y1 - y0, cropped_rows


def resize_rgba_contain(
    src_w: int,
    src_h: int,
    src_rows: list[bytes],
    dst_w: int,
    dst_h: int,
    pyramid: list[tuple[int, int, list[bytes]]] | None = None,
) -> list[bytes]:
    """Aspect-preserving RGBA resize centered on a transparent dst_w x dst_h canvas."""
    if src_w <= 0 or src_h <= 0:
        return [b"\x00" * (dst_w * 4) for _ in range(dst_h)]
    scale = min(dst_w / src_w, dst_h / src_h)
    fit_w = max(1, min(dst_w, int(round(src_w * scale))))
    fit_h = max(1, min(dst_h, int(round(src_h * scale))))
    if pyramid is not None:
        fitted = resize_from_pyramid(pyramid, fit_w, fit_h)
    else:
        fitted = resize_rgba_box(src_w, src_h, src_rows, fit_w, fit_h)
    if fit_w == dst_w and fit_h == dst_h:
        return fitted
    ox = (dst_w - fit_w) // 2
    oy = (dst_h - fit_h) // 2
    blank_row = b"\x00" * (dst_w * 4)
    left_pad = b"\x00" * (ox * 4)
    right_pad = b"\x00" * ((dst_w - fit_w - ox) * 4)
    out_rows: list[bytes] = [blank_row] * oy
    for row in fitted:
        out_rows.append(left_pad + row + right_pad)
    while len(out_rows) < dst_h:
        out_rows.append(blank_row)
    return out_rows


def _render_cropped_rgba_variants(
    src_path: Path,
    targets: tuple[tuple[int, int], ...],
    pad: int = 4,
    *,
    prefer_pil: bool = True,
) -> dict[tuple[int, int], bytes]:
    """Crop RGBA PNG to alpha > 0 content + pad and render aspect-fitted transparent PNGs.

    Uses Pillow LANCZOS fast-path when installed, with a zero-dependency pure-Python fallback
    preserving exact RGBA transparency and identical crop/centering geometry.
    """
    margin = max(0, int(pad))
    rendered: dict[tuple[int, int], bytes] = {}

    pil_image_mod = None
    if prefer_pil:
        try:
            from PIL import Image as _pil_image  # type: ignore[import-not-found]

            pil_image_mod = _pil_image
        except ImportError:
            pil_image_mod = None

    if pil_image_mod is not None:
        resample = getattr(getattr(pil_image_mod, "Resampling", pil_image_mod), "LANCZOS")
        with pil_image_mod.open(src_path) as raw_img:
            img = raw_img.convert("RGBA")
        bbox = img.getchannel("A").getbbox()
        if bbox is not None:
            crop_box = (
                max(0, bbox[0] - margin),
                max(0, bbox[1] - margin),
                min(img.width, bbox[2] + margin),
                min(img.height, bbox[3] + margin),
            )
            cropped = img.crop(crop_box)
        else:
            cropped = img

        for dst_w, dst_h in targets:
            scale = min(dst_w / max(1, cropped.width), dst_h / max(1, cropped.height))
            fit_w = max(1, min(dst_w, int(round(cropped.width * scale))))
            fit_h = max(1, min(dst_h, int(round(cropped.height * scale))))
            resized = cropped.resize((fit_w, fit_h), resample)
            canvas = pil_image_mod.new("RGBA", (dst_w, dst_h), (0, 0, 0, 0))
            canvas.paste(resized, ((dst_w - fit_w) // 2, (dst_h - fit_h) // 2))
            buf = io.BytesIO()
            canvas.save(buf, format="PNG")
            rendered[(dst_w, dst_h)] = buf.getvalue()
        return rendered

    src_w, src_h, src_rows = decode_png_rgba(src_path)
    crop_w, crop_h, crop_rows = crop_rgba_to_content(src_w, src_h, src_rows, pad=margin)
    pyramid = _build_mip_pyramid(crop_w, crop_h, crop_rows)
    for dst_w, dst_h in targets:
        fitted = resize_rgba_contain(crop_w, crop_h, crop_rows, dst_w, dst_h, pyramid=pyramid)
        rendered[(dst_w, dst_h)] = encode_rgba_png(dst_w, dst_h, fitted)
    return rendered


def png_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: invalid PNG file")
    return struct.unpack(">II", data[16:24])


# ==============================================================================
# Step 1 & 2: Sync QuickJS-NG, JS-Host, CatPaw (Full), and Anime4K Shaders
# ==============================================================================


def _patch_quickjs_free_runtime(quickjs_c_path: Path) -> None:
    """Harden `JS_FreeRuntime` in the synced iOS QuickJS copy so interrupted
    VPN teardown never aborts the process on residual `rt->gc_obj_list` nodes.
    Never modifies the upstream `flutter/` copy."""
    src = quickjs_c_path.read_text(encoding="utf-8")
    marker = "/* Marco V21 QuickJS runtime teardown hardening"
    if marker in src:
        return

    old_head = (
        "    rt->in_free = true;\n"
        "    JS_FreeValueRT(rt, rt->current_exception);\n"
    )
    new_head = (
        "    rt->in_free = true;\n"
        "    rt->interrupt_handler = NULL;\n"
        "    rt->interrupt_opaque = NULL;\n"
        "    JS_FreeValueRT(rt, rt->current_exception);\n"
        "    rt->current_exception = JS_NULL;\n"
    )
    if old_head not in src:
        raise RuntimeError(f"Expected JS_FreeRuntime header not found in {quickjs_c_path}")
    src = src.replace(old_head, new_head, 1)

    old_assert = "    assert(list_empty(&rt->gc_obj_list));\n"
    new_cleanup = (
        "    /* Marco V21 QuickJS runtime teardown hardening: safely unlink residual gc_obj_list nodes */\n"
        "    if (!list_empty(&rt->gc_obj_list)) {\n"
        "        JS_RunGC(rt);\n"
        "        if (!list_empty(&rt->gc_obj_list)) {\n"
        "            list_for_each_safe(el, el1, &rt->gc_obj_list) {\n"
        "                list_del(el);\n"
        "                init_list_head(el);\n"
        "            }\n"
        "        }\n"
        "    }\n"
    )
    if old_assert not in src:
        raise RuntimeError(f"Expected gc_obj_list assert not found in {quickjs_c_path}")
    src = src.replace(old_assert, new_cleanup, 1)
    quickjs_c_path.write_text(src, encoding="utf-8")


def sync_quickjs_sources(
    src_dir: Path = QUICKJS_SRC_DIR,
    dst_dir: Path = CQUICKJS_DST_DIR,
) -> list[Path]:
    if not src_dir.is_dir():
        raise FileNotFoundError(f"QuickJS source directory missing: {src_dir}")

    include_dir = dst_dir / "include"
    dst_dir.mkdir(parents=True, exist_ok=True)
    include_dir.mkdir(parents=True, exist_ok=True)

    copied: list[Path] = []
    for c_name in PORTABLE_QUICKJS_C_FILES:
        src = src_dir / c_name
        if not src.is_file():
            raise FileNotFoundError(f"Missing QuickJS C file: {src}")
        dst = dst_dir / c_name
        shutil.copy2(src, dst)
        if c_name == "quickjs.c":
            _patch_quickjs_free_runtime(dst)
        copied.append(dst)

    for h_file in sorted(src_dir.glob("*.h")):
        dst = dst_dir / h_file.name
        shutil.copy2(h_file, dst)
        copied.append(dst)

    for pub_h in PUBLIC_QUICKJS_HEADERS:
        src = src_dir / pub_h
        if src.exists():
            dst = include_dir / pub_h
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


def sync_js_host_assets(
    shared_js_host_dir: Path = SHARED_JS_HOST_DIR,
    shared_catpaw_dir: Path = SHARED_CATPAW_DIR,
    dst_dir: Path = IOS_JS_HOST_DST_DIR,
) -> list[Path]:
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
        raise FileNotFoundError("Missing required iOS js-host asset(s): " + ", ".join(missing))

    _clear_directory(dst_dir)
    copied: list[Path] = []
    for name in REQUIRED_SHARED_JS_HOST_FILES:
        dst = dst_dir / name
        shutil.copy2(shared_js_host_dir / name, dst)
        copied.append(dst)

    for name in REQUIRED_CATPAW_JS_HOST_FILES:
        raw = _read_verified_catpaw_asset(catpaw_by_name[name], shared_catpaw_dir)
        dst = dst_dir / name
        dst.write_bytes(raw)
        copied.append(dst)

    return copied


_IOS_CATPAW_PATCH_MARKER = "/* MARCO_IOS_CATPAW_PATCHED_V2 */"

_IOS_PAN_HOST_REGEX_SRC = (
    r"(?:pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com"
    r"|(?:www\.)?(?:aliyundrive|alipan)\.com"
    r"|(?:www\.)?(?:115\.com|115cdn\.com|anxia\.com)"
    r"|pan\.xunlei\.com|(?:[a-z0-9-]+\.)?guangyapan\.com"
    r"|cloud\.189\.cn|(?:caiyun|yun)\.139\.com"
    r"|(?:www\.)?(?:123pan\.com|123pan\.cn|123684\.com|123865\.com|123912\.com|123592\.com)"
    r"|(?:www\.)?(?:mypikpak\.com|pikpak\.me))"
)


def _patch_replace_once(content: str, anchor: str, replacement: str, label: str) -> str:
    count = content.count(anchor)
    if count != 1:
        raise RuntimeError(f"iOS CatPaw patch anchor '{label}' matched {count} time(s); expected exactly 1")
    return content.replace(anchor, replacement, 1)


def _patch_ios_catpaw_host(host_path: Path) -> None:
    if not host_path.is_file():
        return
    text = host_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Worker thread: expose MARCO_CATPAW_ROOT and intercept :9978/file/... & clan://localhost/... in globalThis.fetch
    worker_anchor = (
        "    Object.defineProperty(globalThis, 'fetch', { configurable: true, writable: true, value: fetch.default });\n"
        "  }\n"
        "  // A separate Node isolate gives each subscription its own globals and module cache."
    )
    worker_replacement = (
        "    Object.defineProperty(globalThis, 'fetch', { configurable: true, writable: true, value: fetch.default });\n"
        "  }\n"
        "  if (workerData && workerData.root) {\n"
        "    process.env.MARCO_CATPAW_ROOT = workerData.root;\n"
        "  }\n"
        "  if (typeof globalThis.fetch === 'function') {\n"
        "    const __iosOrigWorkerFetch = globalThis.fetch;\n"
        "    const __iosReadLocalConfig = (rawUrl) => {\n"
        "      if (typeof rawUrl !== 'string') return null;\n"
        "      const trimmed = rawUrl.trim();\n"
        "      if (!trimmed || trimmed.length > 8192 || /[\\x00-\\x1f\\x7f\\\\]/.test(trimmed)) return null;\n"
        "      let rel = null;\n"
        "      if (/^clan:\\/\\/localhost\\//i.test(trimmed)) {\n"
        "        rel = trimmed.slice('clan://localhost/'.length);\n"
        "      } else {\n"
        "        try {\n"
        "          const u = new URL(trimmed);\n"
        "          if ((u.protocol === 'http:' || u.protocol === 'https:') &&\n"
        "              (u.hostname === '127.0.0.1' || u.hostname === 'localhost') &&\n"
        "              u.port === '9978' && /^\\/file\\//i.test(u.pathname)) {\n"
        "            rel = u.pathname.slice('/file/'.length);\n"
        "          }\n"
        "        } catch (_) {}\n"
        "      }\n"
        "      if (!rel) return null;\n"
        "      rel = rel.split(/[?#]/)[0];\n"
        "      try { rel = decodeURIComponent(rel); } catch (_) {}\n"
        "      const segs = rel.replace(/^\\/+/, '').split('/').filter(Boolean);\n"
        "      if (!segs.length || segs.some(s => s === '.' || s === '..' || /[\\x00-\\x1f\\x7f\\\\]/.test(s))) return null;\n"
        "      const baseName = segs[segs.length - 1];\n"
        "      const roots = [];\n"
        "      if (workerData && workerData.state) roots.push(workerData.state);\n"
        "      const catpawRoot = (workerData && workerData.root) || process.env.MARCO_CATPAW_ROOT || process.cwd();\n"
        "      if (catpawRoot) {\n"
        "        roots.push(path.join(catpawRoot, 'TVBox'));\n"
        "        roots.push(catpawRoot);\n"
        "      }\n"
        "      const candidates = [];\n"
        "      for (const rDir of roots) {\n"
        "        candidates.push(path.join(rDir, ...segs));\n"
        "        candidates.push(path.join(rDir, baseName));\n"
        "      }\n"
        "      for (const cand of candidates) {\n"
        "        try {\n"
        "          if (fs.existsSync(cand) && fs.statSync(cand).isFile()) {\n"
        "            const bytes = fs.readFileSync(cand);\n"
        "            const contentType = /\\.json$/i.test(cand) ? 'application/json; charset=utf-8' : 'text/plain; charset=utf-8';\n"
        "            return { bytes, contentType };\n"
        "          }\n"
        "        } catch (_) {}\n"
        "      }\n"
        "      const lowerBase = baseName.toLowerCase();\n"
        "      for (const rDir of roots) {\n"
        "        try {\n"
        "          if (!fs.existsSync(rDir) || !fs.statSync(rDir).isDirectory()) continue;\n"
        "          for (const entry of fs.readdirSync(rDir)) {\n"
        "            if (entry.toLowerCase() === lowerBase) {\n"
        "              const cand = path.join(rDir, entry);\n"
        "              if (fs.statSync(cand).isFile()) {\n"
        "                const bytes = fs.readFileSync(cand);\n"
        "                const contentType = /\\.json$/i.test(entry) ? 'application/json; charset=utf-8' : 'text/plain; charset=utf-8';\n"
        "                return { bytes, contentType };\n"
        "              }\n"
        "            }\n"
        "          }\n"
        "        } catch (_) {}\n"
        "      }\n"
        "      return null;\n"
        "    };\n"
        "    const __iosWrappedWorkerFetch = async function (input, init) {\n"
        "      const rawUrl = typeof input === 'string' ? input : (input && typeof input.url === 'string' ? input.url : (input && typeof input.href === 'string' ? input.href : ''));\n"
        "      const hit = __iosReadLocalConfig(rawUrl);\n"
        "      if (hit && typeof globalThis.Response === 'function') {\n"
        "        return new globalThis.Response(hit.bytes, {\n"
        "          status: 200,\n"
        "          statusText: 'OK',\n"
        "          headers: { 'Content-Type': hit.contentType, 'Cache-Control': 'no-store' },\n"
        "        });\n"
        "      }\n"
        "      return __iosOrigWorkerFetch.call(this, input, init);\n"
        "    };\n"
        "    Object.defineProperty(globalThis, 'fetch', { configurable: true, writable: true, value: __iosWrappedWorkerFetch });\n"
        "  }\n"
        "  const __iosDestroyWorkerNetworkPools = () => {\n"
        "    try { require('node:http').globalAgent?.destroy?.(); } catch (_) {}\n"
        "    try { require('node:https').globalAgent?.destroy?.(); } catch (_) {}\n"
        "    try {\n"
        "      const sym = Symbol.for('undici.globalDispatcher.1');\n"
        "      const prev = globalThis[sym];\n"
        "      if (prev) {\n"
        "        try { if (typeof prev.destroy === 'function') prev.destroy(); else if (typeof prev.close === 'function') prev.close(); } catch (_) {}\n"
        "        try { delete globalThis[sym]; } catch (_) {}\n"
        "      }\n"
        "    } catch (_) {}\n"
        "    try {\n"
        "      const u = require('undici');\n"
        "      const d = u?.getGlobalDispatcher?.();\n"
        "      if (d) { try { d.destroy?.() ?? d.close?.(); } catch (_) {} }\n"
        "      if (typeof u?.Agent === 'function' && typeof u?.setGlobalDispatcher === 'function') {\n"
        "        u.setGlobalDispatcher(new u.Agent());\n"
        "      }\n"
        "    } catch (_) {}\n"
        "  };\n"
        "  if (parentPort && typeof parentPort.on === 'function') {\n"
        "    parentPort.on('message', (msg) => {\n"
        "      if (msg && msg.type === 'marco_reset_network') {\n"
        "        __iosDestroyWorkerNetworkPools();\n"
        "      }\n"
        "    });\n"
        "  }\n"
        "  // A separate Node isolate gives each subscription its own globals and module cache."
    )
    text = _patch_replace_once(text, worker_anchor, worker_replacement, "host.cjs worker fetch interceptor")

    # 1b. Worker thread: preserve default config in bundle.start() and mount companion index.config.cjs when present,
    # with dual-mode adaptive fallback to bundle.start({}) for catServerFactory bundles lacking default cfg.
    bundle_start_anchor = (
        "    const bundle = require(workerData.script);\n"
        "    if (typeof bundle.start !== 'function') throw Error('entry');\n"
        "    await bundle.start({});"
    )
    bundle_start_replacement = (
        "    const bundle = require(workerData.script);\n"
        "    if (typeof bundle.start !== 'function') throw Error('entry');\n"
        "    const companionConfigPath = path.join(path.dirname(workerData.script), 'index.config.cjs');\n"
        "    if (fs.existsSync(companionConfigPath)) {\n"
        "      let cfgMod = require(companionConfigPath);\n"
        "      if (cfgMod && typeof cfgMod === 'object' && 'default' in cfgMod) {\n"
        "        cfgMod = cfgMod.default;\n"
        "      }\n"
        "      await bundle.start(cfgMod);\n"
        "    } else {\n"
        "      let __iosStartFailed = false;\n"
        "      try {\n"
        "        await bundle.start();\n"
        "      } catch (_) {\n"
        "        __iosStartFailed = true;\n"
        "      }\n"
        "      if (!__iosStartFailed && main && !main.listening) {\n"
        "        await new Promise((resolve) => {\n"
        "          const onReady = () => { clearTimeout(timer); main?.off?.('error', onErr); resolve(); };\n"
        "          const onErr = () => { clearTimeout(timer); main?.off?.('listening', onReady); resolve(); };\n"
        "          const timer = setTimeout(() => { main?.off?.('listening', onReady); main?.off?.('error', onErr); resolve(); }, 200);\n"
        "          main.once('listening', onReady);\n"
        "          main.once('error', onErr);\n"
        "        });\n"
        "      }\n"
        "      if (__iosStartFailed || !main || !main.listening) {\n"
        "        if (main) {\n"
        "          try { main.close(); } catch (_) {}\n"
        "          main = null;\n"
        "        }\n"
        "        await bundle.start({});\n"
        "      }\n"
        "    }"
    )
    text = _patch_replace_once(
        text,
        bundle_start_anchor,
        bundle_start_replacement,
        "host.cjs worker bundle.start companion config",
    )

    # 2. Main thread: export MARCO_CATPAW_ROOT for drpy-http.cjs / workers
    root_anchor = (
        "  const root = path.resolve(process.argv[2]);\n"
        "  const readyFile = path.resolve(process.argv[3]);"
    )
    root_replacement = (
        "  const root = path.resolve(process.argv[2]);\n"
        "  process.env.MARCO_CATPAW_ROOT = root;\n"
        "  const readyFile = path.resolve(process.argv[3]);"
    )
    text = _patch_replace_once(text, root_anchor, root_replacement, "host.cjs MARCO_CATPAW_ROOT")

    # 3. Main thread: pass root inside workerData
    worker_data_anchor = "      workerData: kind === 'drpy' ? {manifest,state} : { script, state }, stdout: true, stderr: true,"
    worker_data_replacement = "      workerData: kind === 'drpy' ? {manifest,state,root} : { script, state, root }, stdout: true, stderr: true,"
    text = _patch_replace_once(text, worker_data_anchor, worker_data_replacement, "host.cjs workerData.root")

    # 4. Main thread: expand syncPanConfigToState to all 11 drives + add reload/push/body helpers
    sync_pan_anchor = """  function syncPanConfigToState(stateDir) {
    try {
      const srcFile = path.join(root, 'wexfnwconfig.json');
      if (!fs.existsSync(srcFile)) return null;
      const incoming = JSON.parse(fs.readFileSync(srcFile, 'utf8'));
      const pan = incoming?.pan;
      if (!pan || typeof pan !== 'object') return null;
      const dstFile = path.join(stateDir, 'wexfnwconfig.json');
      let existing = {};
      if (fs.existsSync(dstFile)) {
        try { existing = JSON.parse(fs.readFileSync(dstFile, 'utf8')) || {}; } catch (_) {}
      }
      if (!existing.pan || typeof existing.pan !== 'object') existing.pan = {};
      for (const [k, v] of Object.entries(pan)) {
        if (v && typeof v === 'object') {
          existing.pan[k] = { ...(existing.pan[k] || {}), ...v };
        }
      }
      fs.writeFileSync(dstFile, JSON.stringify(existing, null, 2) + '\\n', 'utf8');
      return pan;
    } catch (_) {
      return null;
    }
  }"""
    sync_pan_replacement = """  const IOS_ALL_PAN_DRIVES = ['quark', 'uc', 'baidu', 'ali', '115', 'xunlei', 'guangya', 'tianyi', 'yidong', 'pan123', 'pikpak'];

  function getPanConfigMtime() {
    let latest = 0;
    for (const name of ['wexfnwconfig.json', 'tokenm.json', 'token.json']) {
      try {
        const p = path.join(root, name);
        if (fs.existsSync(p)) {
          const mt = fs.statSync(p).mtimeMs;
          if (mt > latest) latest = mt;
        }
      } catch (_) {}
    }
    return latest;
  }

  function syncPanConfigToState(stateDir) {
    try {
      let incoming = null;
      for (const name of ['wexfnwconfig.json', 'tokenm.json', 'token.json']) {
        const srcFile = path.join(root, name);
        if (fs.existsSync(srcFile)) {
          try {
            incoming = JSON.parse(fs.readFileSync(srcFile, 'utf8'));
            if (incoming && typeof incoming === 'object') break;
          } catch (_) {}
        }
      }
      if (!incoming || typeof incoming !== 'object') return null;
      const mergedPan = {};
      if (incoming.pan && typeof incoming.pan === 'object') {
        for (const [k, v] of Object.entries(incoming.pan)) {
          if (v && typeof v === 'object') mergedPan[k] = { ...v };
        }
      }
      const topFallbacks = {
        quark: incoming.quark_cookie || incoming.cookie || '',
        uc: incoming.uc_cookie || '',
        baidu: incoming.baidu_cookie || '',
        ali: incoming.ali_token || incoming.token || '',
        '115': incoming['115_cookie'] || incoming.cookie115 || '',
        xunlei: incoming.xunlei_cookie || incoming.xl_cookie || incoming.xunlei_token || '',
        guangya: incoming.guangya_cookie || incoming.gy_cookie || incoming.guangya_token || '',
        tianyi: incoming.tianyi_cookie || incoming['189_cookie'] || incoming.ty_cookie || '',
        yidong: incoming.yidong_cookie || incoming['139_cookie'] || incoming.yd_cookie || '',
        pan123: incoming.pan123_cookie || incoming['123_cookie'] || incoming.pan123_token || '',
        pikpak: incoming.pikpak_token || incoming.pikpak_cookie || '',
      };
      for (const p of IOS_ALL_PAN_DRIVES) {
        const cur = mergedPan[p] && typeof mergedPan[p] === 'object' ? mergedPan[p] : {};
        const fallbackVal = String(topFallbacks[p] || '');
        if (p === 'uc') {
          const ucCookie = String(cur.cookie || fallbackVal || '');
          const ucRefresh = String(cur.refreshToken || incoming.uc_refresh_token || '');
          const ucAccess = String(cur.accessToken || '');
          const ucDeviceId = String(cur.deviceId || incoming.Wex_ucpan_device_id || '');
          const ucToken = String(cur.token || ucRefresh || incoming.Wex_ucpan_token || incoming.uc_token || ucCookie || '');
          mergedPan[p] = {
            ...cur,
            cookie: ucCookie,
            token: ucToken,
            refreshToken: ucRefresh,
            accessToken: ucAccess,
            deviceId: ucDeviceId,
          };
        } else {
          const ck = String(cur.cookie || cur.token || fallbackVal || '');
          const tk = String(cur.token || cur.cookie || fallbackVal || '');
          mergedPan[p] = { ...cur, cookie: ck, token: tk };
        }
      }
      const dstFile = path.join(stateDir, 'wexfnwconfig.json');
      let existing = {};
      if (fs.existsSync(dstFile)) {
        try { existing = JSON.parse(fs.readFileSync(dstFile, 'utf8')) || {}; } catch (_) {}
      }
      if (!existing.pan || typeof existing.pan !== 'object') existing.pan = {};
      for (const [k, v] of Object.entries(mergedPan)) {
        if (v && typeof v === 'object') {
          existing.pan[k] = { ...(existing.pan[k] || {}), ...v };
        }
      }
      for (const topKey of ['Wex_ucpan_token', 'Wex_ucpan_device_id', 'uc_token', 'uc_cookie']) {
        if (typeof incoming[topKey] === 'string') {
          existing[topKey] = incoming[topKey];
        }
      }
      if (mergedPan.uc && typeof mergedPan.uc === 'object') {
        if (typeof existing.uc_cookie !== 'string' || !existing.uc_cookie) {
          existing.uc_cookie = String(mergedPan.uc.cookie || '');
        }
        if (typeof existing.uc_token !== 'string' || !existing.uc_token) {
          existing.uc_token = String(mergedPan.uc.token || mergedPan.uc.refreshToken || '');
        }
        if (typeof existing.Wex_ucpan_token !== 'string' || !existing.Wex_ucpan_token) {
          existing.Wex_ucpan_token = String(mergedPan.uc.refreshToken || mergedPan.uc.token || '');
        }
        if (typeof existing.Wex_ucpan_device_id !== 'string' || !existing.Wex_ucpan_device_id) {
          existing.Wex_ucpan_device_id = String(mergedPan.uc.deviceId || '');
        }
      }
      fs.writeFileSync(dstFile, JSON.stringify(existing, null, 2) + '\\n', 'utf8');
      for (const mirrorName of ['tokenm.json', 'token.json', 'tokentemplate.json', 'config_center.json']) {
        try {
          const srcMirror = path.join(root, mirrorName);
          if (fs.existsSync(srcMirror)) {
            fs.copyFileSync(srcMirror, path.join(stateDir, mirrorName));
          }
        } catch (_) {}
      }
      for (const txtName of ['uc_token.txt', 'uc_cookie.txt']) {
        try {
          const srcPrimary = path.join(root, txtName);
          const srcTvbox = path.join(root, 'TVBox', txtName);
          const srcChosen = fs.existsSync(srcPrimary) ? srcPrimary : (fs.existsSync(srcTvbox) ? srcTvbox : null);
          if (srcChosen) {
            fs.copyFileSync(srcChosen, path.join(stateDir, txtName));
          }
        } catch (_) {}
      }
      return mergedPan;
    } catch (_) {
      return null;
    }
  }

  async function pushAllPanCredentialsToBackend(backend, pan) {
    if (!backend || !pan || typeof pan !== 'object') return;
    for (const p of IOS_ALL_PAN_DRIVES) {
      const entry = pan[p] && typeof pan[p] === 'object' ? pan[p] : {};
      if (p === 'uc') {
        const ucCk = String(entry.cookie || '');
        await requestBackend(backend, 'PUT', `/website/api/credential/uc/cookie`, { value: ucCk }).catch(() => {});
        const ucTk = String(entry.refreshToken || entry.token || '');
        if (ucTk) {
          await requestBackend(backend, 'PUT', `/website/api/credential/uc/token`, { value: ucTk }).catch(() => {});
        }
        continue;
      }
      const ck = String(entry.cookie || entry.token || '');
      await requestBackend(backend, 'PUT', `/website/api/credential/${p}/cookie`, { value: ck }).catch(() => {});
      if (p === 'ali' || p === 'pikpak') {
        const tk = String(entry.token || entry.cookie || '');
        await requestBackend(backend, 'PUT', `/website/api/credential/${p}/token`, { value: tk }).catch(() => {});
      }
    }
  }

  async function syncInstancePanIfNeeded(hash, instance, backend, force = false) {
    const mtime = getPanConfigMtime();
    if (!force && !(mtime > 0 && instance.syncedPanMtime !== mtime)) {
      return;
    }
    instance.syncedPanMtime = mtime || Date.now();
    const stateDir = instance.kind === 'drpy' && instance.sourceId
      ? path.join(root, 'drpy-state', instance.sourceId)
      : path.join(root, hash, 'state');
    const pan = syncPanConfigToState(stateDir);
    if (instance.initedSpiders && typeof instance.initedSpiders.clear === 'function') {
      instance.initedSpiders.clear();
    }
    if (pan && instance.kind === 'catpaw' && backend) {
      await pushAllPanCredentialsToBackend(backend, pan);
    }
  }

  function destroyMainThreadNetworkPools() {
    try { http.globalAgent?.destroy?.(); } catch (_) {}
    try { require('node:https').globalAgent?.destroy?.(); } catch (_) {}
    try {
      const sym = Symbol.for('undici.globalDispatcher.1');
      const prev = globalThis[sym];
      if (prev) {
        try { if (typeof prev.destroy === 'function') prev.destroy(); else if (typeof prev.close === 'function') prev.close(); } catch (_) {}
        try { delete globalThis[sym]; } catch (_) {}
      }
    } catch (_) {}
    try {
      const u = require('undici');
      const d = u?.getGlobalDispatcher?.();
      if (d) { try { d.destroy?.() ?? d.close?.(); } catch (_) {} }
      if (typeof u?.Agent === 'function' && typeof u?.setGlobalDispatcher === 'function') {
        u.setGlobalDispatcher(new u.Agent());
      }
    } catch (_) {}
  }

  function readJsonRequestBody(req, maxBytes = 1024 * 1024) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let size = 0;
      let done = false;
      const finish = (err, val) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (err) reject(err);
        else resolve(val);
      };
      const timer = setTimeout(() => finish(Error('body_timeout')), 5000);
      req.on('data', chunk => {
        size += chunk.length;
        if (size > maxBytes) {
          req.resume();
          finish(Error('body_too_large'));
        } else {
          chunks.push(chunk);
        }
      });
      req.once('end', () => {
        const raw = Buffer.concat(chunks).toString('utf8').trim();
        if (!raw) return finish(null, {});
        try {
          const parsed = JSON.parse(raw);
          finish(null, parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {});
        } catch (_) {
          finish(Error('invalid_json'));
        }
      });
      req.once('error', err => finish(err));
    });
  }

  function collectConfigSites(cfg) {
    if (!cfg || typeof cfg !== 'object') return [];
    const out = [];
    for (const list of [cfg?.video?.sites, cfg?.pan?.sites, cfg?.music?.sites, cfg?.sites]) {
      if (Array.isArray(list)) {
        for (const s of list) {
          if (s && typeof s === 'object') out.push(s);
        }
      }
    }
    return out;
  }"""
    text = _patch_replace_once(text, sync_pan_anchor, sync_pan_replacement, "host.cjs syncPanConfigToState 11-drive")

    # 4b. Main thread: extend standard media proxy route whitelist for /imageProxy and /lrcproxy
    std_proxy_anchor = r"""  function isStandardProxyPath(pathname) {
    const m = /^\/(?:api\/)?proxy(?:\/(.*))?$/.exec(pathname);
    if (m) return m[1] === undefined || isSafeProxyTail(m[1]);
    const apiSpider = /^\/api\/spider\/([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)\/proxy(?:\/(.*))?$/.exec(pathname);
    if (!apiSpider || apiSpider[1] === '.' || apiSpider[1] === '..' || apiSpider[2] === '.' || apiSpider[2] === '..') return false;
    return apiSpider[3] === undefined || isSafeProxyTail(apiSpider[3]);
  }"""
    std_proxy_replacement = r"""  function isStandardProxyPath(pathname) {
    if (isAdminOrInternalPath(pathname)) return false;
    const m = /^\/(?:api\/)?(?:proxy|imageProxy|lrcproxy)(?:\/(.*))?$/.exec(pathname);
    if (m) return m[1] === undefined || isSafeProxyTail(m[1]);
    const apiSpider = /^\/api\/spider\/([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)\/proxy(?:\/(.*))?$/.exec(pathname);
    if (!apiSpider || apiSpider[1] === '.' || apiSpider[1] === '..' || apiSpider[2] === '.' || apiSpider[2] === '..') return false;
    return apiSpider[3] === undefined || isSafeProxyTail(apiSpider[3]);
  }"""
    text = _patch_replace_once(
        text,
        std_proxy_anchor,
        std_proxy_replacement,
        "host.cjs isStandardProxyPath imageProxy and lrcproxy",
    )

    std_proxy_check_anchor = "      const standardProxy = isReadMethod && rawPathSafe && isStandardProxyPath(normalizedPath);"
    std_proxy_check_replacement = (
        "      const standardProxy = isReadMethod && rawPathSafe && !isAdminOrInternalPath(normalizedPath) && isStandardProxyPath(normalizedPath);"
    )
    text = _patch_replace_once(
        text,
        std_proxy_check_anchor,
        std_proxy_check_replacement,
        "host.cjs standardProxy admin path guard",
    )

    # 5. Main thread: add POST /<secret>/_reload_config & POST /<secret>/_reset_network routes
    reload_anchor = "      if (route === '_port-bootstrap' && req.method === 'POST') return portBootstrap(req, res);"
    reload_replacement = (
        "      if (route === '_port-bootstrap' && req.method === 'POST') return portBootstrap(req, res);\n"
        "      if (route === '_reset_network' && req.method === 'POST') {\n"
        "        req.resume();\n"
        "        destroyMainThreadNetworkPools();\n"
        "        let notifiedWorkers = 0;\n"
        "        for (const inst of runtimes.values()) {\n"
        "          try {\n"
        "            if (inst.worker && typeof inst.worker.postMessage === 'function') {\n"
        "              inst.worker.postMessage({ type: 'marco_reset_network' });\n"
        "              notifiedWorkers++;\n"
        "            }\n"
        "          } catch (_) {}\n"
        "        }\n"
        "        return respond(res, 200, { resetNetwork: true, workers: notifiedWorkers });\n"
        "      }\n"
        "      if (route === '_reload_config' && req.method === 'POST') {\n"
        "        req.resume();\n"
        "        let reloaded = 0;\n"
        "        for (const [h, inst] of runtimes.entries()) {\n"
        "          try {\n"
        "            const instBackend = inst.port > 0 ? `http://127.0.0.1:${inst.port}` : '';\n"
        "            await syncInstancePanIfNeeded(h, inst, instBackend, true);\n"
        "            reloaded++;\n"
        "          } catch (_) {}\n"
        "        }\n"
        "        return respond(res, 200, { reloaded: true, runtimes: reloaded });\n"
        "      }"
    )
    text = _patch_replace_once(text, reload_anchor, reload_replacement, "host.cjs _reload_config route")

    # 6. Main thread: allow direct POST /<secret>/<hash>/(home|homeVod|category|detail|search|play|verify)
    whitelist_anchor = (
        "      if (!mediaProxy && !/^\\/(t4(?:\\?|$)|api\\/|videos\\/|stream\\.)/.test(resource)) {\n"
        "        return respond(res, 403, { error: 'route_not_exposed' });\n"
        "      }"
    )
    whitelist_replacement = (
        "      const isDirectEndpoint = req.method === 'POST' && /^\\/(?:home|homeVod|category|detail|search|play|verify)$/.test(resource);\n"
        "      if (!mediaProxy && !isDirectEndpoint && !/^\\/(t4(?:\\?|$)|api\\/|videos\\/|stream\\.)/.test(resource)) {\n"
        "        return respond(res, 403, { error: 'route_not_exposed' });\n"
        "      }"
    )
    text = _patch_replace_once(text, whitelist_anchor, whitelist_replacement, "host.cjs direct endpoint whitelist")

    # 6b. Main thread: enhance GET /t4 fallback (/config & /full-config) to aggregate video/pan/music/sites
    t4_fallback_anchor = r"""          if (t4Resp.status === 404) {
            let cfgResp = await requestBackend(backend, 'GET', '/config');
            if (cfgResp.status !== 200) cfgResp = await requestBackend(backend, 'GET', '/full-config');
            if (cfgResp.status === 200) {
              const cfg = JSON.parse(cfgResp.text);
              const rawSites = Array.isArray(cfg?.video?.sites)
                ? cfg.video.sites
                : (Array.isArray(cfg?.sites) ? cfg.sites : null);
              if (rawSites) {
                const skipKeys = new Set(['nodejs_baseset', 'nodejs_gengxin', 'nodejs_mypan']);
                const sites = rawSites
                  .filter(s => s && typeof s === 'object' && typeof s.api === 'string' && s.api.startsWith('/spider/') && !skipKeys.has(s.key))
                  .map(s => {
                    const isDouban = s.key === 'nodejs_douban' || /\/douban\//i.test(s.api);
                    return {
                      ...s,
                      type: 4,
                      searchable: isDouban ? 0 : (s.searchable ?? 1),
                      quickSearch: isDouban ? 0 : (s.quickSearch ?? 1),
                      api: `${publicBase}/api${s.api}`,
                    };
                  });
                if (sites.length > 0 && !res.destroyed) {
                  return respond(res, 200, { sites });
                }
              }
            }
          }"""
    t4_fallback_replacement = r"""          if (t4Resp.status === 404) {
            const skipKeys = new Set(['nodejs_baseset', 'nodejs_gengxin', 'nodejs_mypan']);
            const extractT4Sites = (cfgText) => {
              const cfg = JSON.parse(cfgText);
              const rawSites = collectConfigSites(cfg);
              const seen = new Set();
              const out = [];
              for (const s of rawSites) {
                if (!s || typeof s !== 'object' || typeof s.api !== 'string' || !s.api.startsWith('/spider/') || skipKeys.has(s.key)) {
                  continue;
                }
                const dedupId = (typeof s.key === 'string' && s.key.trim()) ? s.key.trim() : s.api.trim();
                if (seen.has(dedupId)) continue;
                seen.add(dedupId);
                const isDouban = s.key === 'nodejs_douban' || /\/douban\//i.test(s.api);
                out.push({
                  ...s,
                  type: 4,
                  searchable: isDouban ? 0 : (s.searchable ?? 1),
                  quickSearch: isDouban ? 0 : (s.quickSearch ?? 1),
                  api: `${publicBase}/api${s.api}`,
                });
              }
              return out;
            };
            let sites = [];
            for (const cfgPath of ['/config', '/full-config']) {
              const cfgResp = await requestBackend(backend, 'GET', cfgPath);
              if (cfgResp.status === 200) {
                try {
                  sites = extractT4Sites(cfgResp.text);
                } catch (_) {}
                if (sites.length > 0) break;
              }
            }
            if (sites.length > 0 && !res.destroyed) {
              return respond(res, 200, { sites });
            }
          }"""
    text = _patch_replace_once(
        text,
        t4_fallback_anchor,
        t4_fallback_replacement,
        "host.cjs /t4 multi-category config aggregation",
    )

    # 7. Main thread: replace 3-drive loop in GET /api/spider/... with 11-drive syncInstancePanIfNeeded
    three_drive_anchor = """        try {
          const srcFile = path.join(root, 'wexfnwconfig.json');
          const mtime = fs.existsSync(srcFile) ? fs.statSync(srcFile).mtimeMs : 0;
          if (mtime > 0 && instance.syncedPanMtime !== mtime) {
            instance.syncedPanMtime = mtime;
            const pan = syncPanConfigToState(path.join(root, hash, 'state'));
            if (pan) {
              for (const p of ['quark', 'uc', 'baidu']) {
                const ck = String(pan[p]?.cookie || '');
                await requestBackend(backend, 'PUT', `/website/api/credential/${p}/cookie`, { value: ck }).catch(() => {});
              }
            }
          }
        } catch (_) {}"""
    three_drive_replacement = """        try {
          await syncInstancePanIfNeeded(hash, instance, backend, false);
        } catch (_) {}"""
    text = _patch_replace_once(text, three_drive_anchor, three_drive_replacement, "host.cjs 11-drive credential push")

    # 8. Main thread: handle direct POST /<secret>/<hash>/(home|homeVod|category|detail|search|play|verify)
    direct_dispatch_anchor = (
        "        return;\n"
        "      }\n"
        "      const headers = { ...req.headers, host: `127.0.0.1:${instance.port}` };"
    )
    direct_dispatch_replacement = """        return;
      }
      if (isDirectEndpoint) {
        let reqBody;
        try {
          reqBody = await readJsonRequestBody(req);
        } catch (_) {
          return respond(res, 400, { error: 'invalid_request_body' });
        }
        try {
          await syncInstancePanIfNeeded(hash, instance, backend, false);
        } catch (_) {}
        const endpoint = resource.slice(1);
        try {
          if (instance.kind === 'drpy') {
            if (endpoint === 'verify') {
              return respond(res, 404, { error: 'verify_not_supported' });
            }
            const drpyPayload = (() => {
              if (endpoint === 'home') return { method: 'home', args: [] };
              if (endpoint === 'homeVod') return { method: 'homeVod', args: [] };
              if (endpoint === 'category') {
                const extObj = reqBody.ext && typeof reqBody.ext === 'object' && !Array.isArray(reqBody.ext) ? reqBody.ext : {};
                return { method: 'category', args: [String(reqBody.tid ?? ''), String(reqBody.pg ?? 1), true, extObj] };
              }
              if (endpoint === 'detail') return { method: 'detail', args: [String(reqBody.id ?? '')] };
              if (endpoint === 'search') return { method: 'search', args: [String(reqBody.wd ?? ''), false, String(reqBody.pg ?? 1)] };
              if (endpoint === 'play') return { method: 'play', args: [String(reqBody.flag ?? ''), String(reqBody.id ?? ''), []] };
              return null;
            })();
            if (!drpyPayload) return respond(res, 404, { error: 'route' });
            const resp = await requestBackend(backend, 'POST', '/api/drpy', drpyPayload);
            if (!res.destroyed) {
              const rewritten = rewrite(resp.text);
              if (endpoint === 'play') recordPlayedUrls(instance, rewritten, publicBase);
              res.writeHead(resp.status, {
                'Content-Type': resp.headers['content-type'] || 'application/json; charset=utf-8',
                'Cache-Control': 'no-store',
              });
              res.end(rewritten);
            }
            return;
          }

          let spiderPath = '';
          const candidateRaw = String(reqBody.spiderPath || reqBody.site?.api || '').trim();
          if (candidateRaw) {
            let p = candidateRaw;
            if (/^catpaw:\\/\\//i.test(p)) {
              try { p = new URL(p).pathname; } catch (_) { p = ''; }
            }
            if (p.startsWith('/api/spider/')) p = p.slice(4);
            if (/^\\/spider\\/[A-Za-z0-9._-]+\\/[A-Za-z0-9._-]+$/.test(p)) {
              spiderPath = p;
            }
          }
          if (!spiderPath) {
            const wantedKey = String(reqBody.site?.key || '').trim();
            const strippedKey = wantedKey.startsWith('paw_') ? wantedKey.slice(4) : wantedKey;
            const skipKeys = new Set(['nodejs_baseset', 'nodejs_gengxin', 'nodejs_mypan']);
            for (const cfgPath of ['/config', '/full-config']) {
              const cfgResp = await requestBackend(backend, 'GET', cfgPath).catch(() => null);
              if (!cfgResp || cfgResp.status !== 200) continue;
              try {
                const cfg = JSON.parse(cfgResp.text);
                const rawSites = collectConfigSites(cfg).filter(s =>
                  s && typeof s.api === 'string' && /^\\/spider\\/[A-Za-z0-9._-]+\\/[A-Za-z0-9._-]+$/.test(s.api) && !skipKeys.has(s.key)
                );
                const matched = (wantedKey
                  ? rawSites.find(s => s.key === wantedKey || s.key === strippedKey)
                  : null) || rawSites[0];
                if (matched) {
                  spiderPath = matched.api;
                  break;
                }
              } catch (_) {}
            }
          }
          if (!spiderPath) {
            return respond(res, 404, { error: 'spider_not_found' });
          }

          if (!instance.initedSpiders) instance.initedSpiders = new Set();
          if (!instance.initedSpiders.has(spiderPath)) {
            instance.initedSpiders.add(spiderPath);
            const initBody = reqBody.site && reqBody.site.ext !== undefined ? { ext: reqBody.site.ext } : {};
            try { await requestBackend(backend, 'POST', spiderPath + '/init', initBody); } catch (_) {}
          }

          let resp;
          if (endpoint === 'home') {
            resp = await requestBackend(backend, 'POST', spiderPath + '/home', { filter: true });
            try {
              const homeObj = JSON.parse(resp.text);
              if (homeObj && typeof homeObj === 'object' && (!Array.isArray(homeObj.list) || homeObj.list.length === 0)) {
                const vodResp = await requestBackend(backend, 'POST', spiderPath + '/homeVod', {});
                if (vodResp.status === 200) {
                  const vodObj = JSON.parse(vodResp.text);
                  if (Array.isArray(vodObj?.list) && vodObj.list.length > 0) {
                    homeObj.list = vodObj.list;
                    resp.text = JSON.stringify(homeObj);
                  }
                }
              }
            } catch (_) {}
          } else if (endpoint === 'homeVod') {
            resp = await requestBackend(backend, 'POST', spiderPath + '/homeVod', {});
          } else if (endpoint === 'category') {
            const tid = String(reqBody.tid ?? '');
            const pg = parseInt(String(reqBody.pg ?? '1'), 10) || 1;
            const extend = reqBody.ext && typeof reqBody.ext === 'object' && !Array.isArray(reqBody.ext) ? reqBody.ext : {};
            resp = await requestBackend(backend, 'POST', spiderPath + '/category', {
              id: tid, tid, page: pg, pg, filter: true, extend,
            });
          } else if (endpoint === 'detail') {
            resp = await requestBackend(backend, 'POST', spiderPath + '/detail', {
              id: String(reqBody.id ?? ''),
            });
          } else if (endpoint === 'search') {
            const wd = String(reqBody.wd ?? '');
            const pg = parseInt(String(reqBody.pg ?? '1'), 10) || 1;
            resp = await requestBackend(backend, 'POST', spiderPath + '/search', {
              wd, key: wd, quick: false, page: pg, pg,
            });
          } else if (endpoint === 'play') {
            resp = await requestBackend(backend, 'POST', spiderPath + '/play', {
              flag: String(reqBody.flag ?? ''),
              id: String(reqBody.id ?? ''),
              flags: [],
            });
          } else if (endpoint === 'verify') {
            resp = await requestBackend(backend, 'POST', spiderPath + '/verify', {
              operation: String(reqBody.operation ?? ''),
              challengeId: String(reqBody.challengeId ?? ''),
              answer: String(reqBody.answer ?? ''),
            });
          } else {
            return respond(res, 404, { error: 'route' });
          }

          if (!res.destroyed) {
            const rewritten = rewrite(resp.text);
            if (endpoint === 'play') recordPlayedUrls(instance, rewritten, publicBase);
            res.writeHead(resp.status, {
              'Content-Type': resp.headers['content-type'] || 'application/json; charset=utf-8',
              'Cache-Control': 'no-store',
            });
            res.end(rewritten);
          }
        } catch (err) {
          if (err?.deadBackend && runtimes.get(hash) === instance) {
            runtimes.delete(hash); stop(instance);
          }
          if (!res.headersSent) respond(res, 502, { error: 'source_request_failed' });
          else res.destroy();
        }
        return;
      }
      const headers = { ...req.headers, host: `127.0.0.1:${instance.port}` };"""
    text = _patch_replace_once(text, direct_dispatch_anchor, direct_dispatch_replacement, "host.cjs direct endpoint dispatch")

    host_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_drpy_http(drpy_http_path: Path) -> None:
    if not drpy_http_path.is_file():
        return
    text = drpy_http_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    imports_anchor = "const dns = require('node:dns');\nconst http = require('node:http');"
    imports_replacement = r"""const crypto = require('node:crypto');
const dns = require('node:dns');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');

const IOS_BILI_HOST_RE = /(?:^|\.)bilibili\.com$/i;
const IOS_BILI_REFERER = 'https://www.bilibili.com/';
const IOS_BILI_DEFAULT_UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

function createIosBiliFingerprint() {
  const uuid = typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID().toUpperCase()
    : Array.from(crypto.randomBytes(16), (b, idx) => {
        if (idx === 6) b = (b & 0x0f) | 0x40;
        if (idx === 8) b = (b & 0x3f) | 0x80;
        return b.toString(16).padStart(2, '0').toUpperCase();
      }).join('').replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');
  return { buvid3: uuid + 'infoc', bNut: String(Math.floor(Date.now() / 1000)) };
}

function getIosBiliFingerprint(forceRefresh) {
  if (forceRefresh || !globalThis.__marcoIosBiliFingerprint) {
    globalThis.__marcoIosBiliFingerprint = createIosBiliFingerprint();
  }
  return globalThis.__marcoIosBiliFingerprint;
}

function mergeIosBiliCookie(existingCookie, fp, forceReplaceFingerprint) {
  const parts = String(existingCookie || '').split(';').map(s => s.trim()).filter(Boolean);
  const kept = [];
  let hasBuvid3 = false;
  let hasBNut = false;
  for (const part of parts) {
    const eq = part.indexOf('=');
    const key = (eq >= 0 ? part.slice(0, eq) : part).trim().toLowerCase();
    if (key === 'buvid3') {
      if (forceReplaceFingerprint) continue;
      hasBuvid3 = true;
    } else if (key === 'b_nut') {
      if (forceReplaceFingerprint) continue;
      hasBNut = true;
    }
    kept.push(part);
  }
  if (!hasBuvid3) kept.push('buvid3=' + fp.buvid3);
  if (!hasBNut) kept.push('b_nut=' + fp.bNut);
  return kept.join('; ');
}

function applyIosBiliHeaders(headers, forceReplaceFingerprint) {
  const fp = getIosBiliFingerprint(Boolean(forceReplaceFingerprint));
  headers.cookie = mergeIosBiliCookie(headers.cookie || '', fp, Boolean(forceReplaceFingerprint));
  if (!headers.referer) {
    headers.referer = IOS_BILI_REFERER;
  }
  const curUa = String(headers['user-agent'] || '').trim();
  if (!curUa || !/Chrome\/|Safari\/|Firefox\/|Edg\//i.test(curUa) || /Android|iPhone|iPad|Mobile|okhttp|Dalvik|node-fetch|curl|python/i.test(curUa)) {
    headers['user-agent'] = IOS_BILI_DEFAULT_UA;
  }
}

function resolveIosLocalVirtualConfig(rawUrl) {
  if (typeof rawUrl !== 'string') return null;
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > 8192 || /[\x00-\x1f\x7f\\]/.test(trimmed)) return null;
  let rel = null;
  if (/^clan:\/\/localhost\//i.test(trimmed)) {
    rel = trimmed.slice('clan://localhost/'.length);
  } else {
    try {
      const u = new URL(trimmed);
      if ((u.protocol === 'http:' || u.protocol === 'https:') &&
          (u.hostname === '127.0.0.1' || u.hostname === 'localhost') &&
          u.port === '9978' && /^\/file\//i.test(u.pathname)) {
        rel = u.pathname.slice('/file/'.length);
      }
    } catch (_) {}
  }
  if (!rel) return null;
  rel = rel.split(/[?#]/)[0];
  try { rel = decodeURIComponent(rel); } catch (_) {}
  const segs = rel.replace(/^\/+/, '').split('/').filter(Boolean);
  if (!segs.length || segs.some(s => s === '.' || s === '..' || /[\x00-\x1f\x7f\\]/.test(s))) return null;
  const baseName = segs[segs.length - 1];
  const baseRoot = process.env.MARCO_CATPAW_ROOT || process.cwd();
  const tvboxDir = path.join(baseRoot, 'TVBox');
  const candidates = [
    path.join(baseRoot, ...segs),
    path.join(tvboxDir, ...segs),
    path.join(tvboxDir, baseName),
    path.join(baseRoot, baseName),
  ];
  for (const cand of candidates) {
    try {
      if (fs.existsSync(cand) && fs.statSync(cand).isFile()) {
        const bytes = fs.readFileSync(cand);
        if (bytes.length > MAX_RESULT) return null;
        const contentType = /\.json$/i.test(cand) ? 'application/json; charset=utf-8' : 'text/plain; charset=utf-8';
        return { bytes, contentType, url: trimmed };
      }
    } catch (_) {}
  }
  const lowerBase = baseName.toLowerCase();
  for (const dir of [tvboxDir, baseRoot]) {
    try {
      if (!fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) continue;
      for (const entry of fs.readdirSync(dir)) {
        if (entry.toLowerCase() === lowerBase) {
          const cand = path.join(dir, entry);
          if (fs.statSync(cand).isFile()) {
            const bytes = fs.readFileSync(cand);
            if (bytes.length > MAX_RESULT) return null;
            const contentType = /\.json$/i.test(entry) ? 'application/json; charset=utf-8' : 'text/plain; charset=utf-8';
            return { bytes, contentType, url: trimmed };
          }
        }
      }
    } catch (_) {}
  }
  return null;
}"""
    text = _patch_replace_once(text, imports_anchor, imports_replacement, "drpy-http.cjs virtual config and bilibili helper")

    url_anchor = (
        "      entry.timer=setTimeout(()=>fail('drpy_http_timeout'),duration);\n"
        "      let url=new URL(message.url,this.manifest.origin);"
    )
    url_replacement = (
        "      entry.timer=setTimeout(()=>fail('drpy_http_timeout'),duration);\n"
        "      const iosLocalHit=resolveIosLocalVirtualConfig(String(message.url||''));\n"
        "      if(iosLocalHit){\n"
        "        const content=options.buffer===2?iosLocalHit.bytes.toString('base64'):decodeText(iosLocalHit.bytes,String(options.encoding||'utf-8'));\n"
        "        return finish({code:200,content,headers:{'content-type':iosLocalHit.contentType,'cache-control':'no-store'},url:iosLocalHit.url});\n"
        "      }\n"
        "      let url=new URL(message.url,this.manifest.origin);"
    )
    text = _patch_replace_once(text, url_anchor, url_replacement, "drpy-http.cjs local intercept")

    req_anchor = (
        "      const request=async(target,redirects,dohRetried=false)=>{\n"
        "        if(this.pending.get(id)!==entry)return;\n"
        "        if(!['http:','https:'].includes(target.protocol))return fail('drpy_http_protocol');\n"
        "        if(target.username||target.password)return fail('drpy_redirect_credentials');"
    )
    req_replacement = (
        "      const request=async(target,redirects,dohRetried=false,biliRetried=false)=>{\n"
        "        if(this.pending.get(id)!==entry)return;\n"
        "        if(!['http:','https:'].includes(target.protocol))return fail('drpy_http_protocol');\n"
        "        if(target.username||target.password)return fail('drpy_redirect_credentials');\n"
        "        if(IOS_BILI_HOST_RE.test(target.hostname))applyIosBiliHeaders(headers,biliRetried);"
    )
    text = _patch_replace_once(text, req_anchor, req_replacement, "drpy-http.cjs bilibili headers")

    retry_anchor = (
        "          response.on('error',()=>{if(!redirected)fail('drpy_http_response_failed');});\n"
        "          if([301,302,303,307,308].includes(response.statusCode)&&response.headers.location&&options.redirect!==0&&options.redirect!==false){"
    )
    retry_replacement = (
        "          response.on('error',()=>{if(!redirected)fail('drpy_http_response_failed');});\n"
        "          if(response.statusCode===412&&!biliRetried&&IOS_BILI_HOST_RE.test(target.hostname)){\n"
        "            redirected=true;\n"
        "            response.resume();\n"
        "            getIosBiliFingerprint(true);\n"
        "            return request(target,redirects,dohRetried,true);\n"
        "          }\n"
        "          if([301,302,303,307,308].includes(response.statusCode)&&response.headers.location&&options.redirect!==0&&options.redirect!==false){"
    )
    text = _patch_replace_once(text, retry_anchor, retry_replacement, "drpy-http.cjs bilibili 412 retry")

    text = _patch_replace_once(
        text,
        "            return request(next,redirects+1,false);",
        "            return request(next,redirects+1,false,biliRetried);",
        "drpy-http.cjs redirect pass biliRetried",
    )
    text = _patch_replace_once(
        text,
        "            return request(target,redirects,true);",
        "            return request(target,redirects,true,biliRetried);",
        "drpy-http.cjs doh retry pass biliRetried",
    )

    drpy_http_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_fetch(fetch_path: Path) -> None:
    if not fetch_path.is_file():
        return
    text = fetch_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    fetch_anchor = (
        'var supportedSchemas = /* @__PURE__ */ new Set(["data:", "http:", "https:"]);\n'
        "async function fetch(url, options_) {\n"
        "  return new Promise((resolve, reject) => {\n"
        "    const request = new Request(url, options_);"
    )
    fetch_replacement = r"""var supportedSchemas = /* @__PURE__ */ new Set(["data:", "http:", "https:"]);
const __iosBiliHostRe = /(?:^|\.)bilibili\.com$/i;
const __iosBiliReferer = "https://www.bilibili.com/";
const __iosBiliDefaultUa = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

function __iosCreateBiliFingerprint() {
  const cryptoMod = require("node:crypto");
  const uuid = typeof cryptoMod.randomUUID === "function"
    ? cryptoMod.randomUUID().toUpperCase()
    : Array.from(cryptoMod.randomBytes(16), (b, idx) => {
        if (idx === 6) b = (b & 0x0f) | 0x40;
        if (idx === 8) b = (b & 0x3f) | 0x80;
        return b.toString(16).padStart(2, "0").toUpperCase();
      }).join("").replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, "$1-$2-$3-$4-$5");
  return { buvid3: uuid + "infoc", bNut: String(Math.floor(Date.now() / 1000)) };
}

function __iosGetBiliFingerprint(forceRefresh) {
  if (forceRefresh || !globalThis.__marcoIosBiliFingerprint) {
    globalThis.__marcoIosBiliFingerprint = __iosCreateBiliFingerprint();
  }
  return globalThis.__marcoIosBiliFingerprint;
}

function __iosMergeBiliCookie(existingCookie, fp, forceReplaceFingerprint) {
  const parts = String(existingCookie || "").split(";").map(s => s.trim()).filter(Boolean);
  const kept = [];
  let hasBuvid3 = false;
  let hasBNut = false;
  for (const part of parts) {
    const eq = part.indexOf("=");
    const key = (eq >= 0 ? part.slice(0, eq) : part).trim().toLowerCase();
    if (key === "buvid3") {
      if (forceReplaceFingerprint) continue;
      hasBuvid3 = true;
    } else if (key === "b_nut") {
      if (forceReplaceFingerprint) continue;
      hasBNut = true;
    }
    kept.push(part);
  }
  if (!hasBuvid3) kept.push("buvid3=" + fp.buvid3);
  if (!hasBNut) kept.push("b_nut=" + fp.bNut);
  return kept.join("; ");
}

function __iosResolveLocalVirtualConfig(rawUrl) {
  if (typeof rawUrl !== "string") return null;
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > 8192 || /[\x00-\x1f\x7f\\]/.test(trimmed)) return null;
  let rel = null;
  if (/^clan:\/\/localhost\//i.test(trimmed)) {
    rel = trimmed.slice("clan://localhost/".length);
  } else {
    try {
      const u = new URL(trimmed);
      if ((u.protocol === "http:" || u.protocol === "https:") &&
          (u.hostname === "127.0.0.1" || u.hostname === "localhost") &&
          u.port === "9978" && /^\/file\//i.test(u.pathname)) {
        rel = u.pathname.slice("/file/".length);
      }
    } catch (_) {}
  }
  if (!rel) return null;
  rel = rel.split(/[?#]/)[0];
  try { rel = decodeURIComponent(rel); } catch (_) {}
  const segs = rel.replace(/^\/+/, "").split("/").filter(Boolean);
  if (!segs.length || segs.some(s => s === "." || s === ".." || /[\x00-\x1f\x7f\\]/.test(s))) return null;
  const fsMod = require("node:fs");
  const pathMod = require("node:path");
  const baseName = segs[segs.length - 1];
  const baseRoot = process.env.MARCO_CATPAW_ROOT || process.cwd();
  const tvboxDir = pathMod.join(baseRoot, "TVBox");
  const candidates = [
    pathMod.join(baseRoot, ...segs),
    pathMod.join(tvboxDir, ...segs),
    pathMod.join(tvboxDir, baseName),
    pathMod.join(baseRoot, baseName),
  ];
  for (const cand of candidates) {
    try {
      if (fsMod.existsSync(cand) && fsMod.statSync(cand).isFile()) {
        const bytes = fsMod.readFileSync(cand);
        const contentType = /\.json$/i.test(cand) ? "application/json; charset=utf-8" : "text/plain; charset=utf-8";
        return { bytes, contentType };
      }
    } catch (_) {}
  }
  const lowerBase = baseName.toLowerCase();
  for (const dir of [tvboxDir, baseRoot]) {
    try {
      if (!fsMod.existsSync(dir) || !fsMod.statSync(dir).isDirectory()) continue;
      for (const entry of fsMod.readdirSync(dir)) {
        if (entry.toLowerCase() === lowerBase) {
          const cand = pathMod.join(dir, entry);
          if (fsMod.statSync(cand).isFile()) {
            const bytes = fsMod.readFileSync(cand);
            const contentType = /\.json$/i.test(entry) ? "application/json; charset=utf-8" : "text/plain; charset=utf-8";
            return { bytes, contentType };
          }
        }
      }
    } catch (_) {}
  }
  return null;
}

async function fetch(url, options_) {
  const __iosRawUrl = typeof url === "string"
    ? url
    : (url && typeof url.url === "string" ? url.url : (url && typeof url.href === "string" ? url.href : ""));
  const __iosLocalHit = __iosResolveLocalVirtualConfig(__iosRawUrl);
  if (__iosLocalHit) {
    return new Response(__iosLocalHit.bytes, {
      status: 200,
      statusText: "OK",
      headers: {
        "Content-Type": __iosLocalHit.contentType,
        "Cache-Control": "no-store",
      },
    });
  }
  return __iosFetchWithBili(url, options_, false);
}

async function __iosFetchWithBili(url, options_, biliRetried) {
  const request = new Request(url, options_);
  let isBili = false;
  try {
    const parsedTarget = new URL(request.url);
    isBili = __iosBiliHostRe.test(parsedTarget.hostname);
  } catch (_) {}
  let retryUrl = "";
  let retryInit = null;
  const canRetryBody = !request.body || !(options_ && options_.body instanceof import_node_stream2.default.Readable);
  if (isBili) {
    const fp = __iosGetBiliFingerprint(Boolean(biliRetried));
    request.headers.set("cookie", __iosMergeBiliCookie(request.headers.get("cookie") || "", fp, Boolean(biliRetried)));
    if (!request.headers.get("referer")) {
      request.headers.set("referer", __iosBiliReferer);
    }
    const curUa = String(request.headers.get("user-agent") || "").trim();
    if (!curUa || !/Chrome\/|Safari\/|Firefox\/|Edg\//i.test(curUa) || /Android|iPhone|iPad|Mobile|okhttp|Dalvik|node-fetch|curl|python/i.test(curUa)) {
      request.headers.set("user-agent", __iosBiliDefaultUa);
    }
    if (!biliRetried && canRetryBody) {
      retryUrl = request.url;
      retryInit = {
        method: request.method,
        headers: new Headers(request.headers),
        redirect: request.redirect,
        follow: request.follow,
        agent: request.agent,
        compress: request.compress,
        signal: request.signal,
        size: request.size,
        referrer: request.referrer,
        referrerPolicy: request.referrerPolicy,
      };
      if (request.body && request.method !== "GET" && request.method !== "HEAD") {
        retryInit.body = clone(request);
      }
    }
  }
  const resp = await __iosFetchCore(request, url, options_);
  if (isBili && !biliRetried && resp && resp.status === 412 && retryInit) {
    try {
      if (resp.body && typeof resp.body.resume === "function") resp.body.resume();
    } catch (_) {}
    __iosGetBiliFingerprint(true);
    return __iosFetchWithBili(retryUrl, retryInit, true);
  }
  return resp;
}

function __iosFetchCore(request, url, options_) {
  return new Promise((resolve, reject) => {"""
    text = _patch_replace_once(text, fetch_anchor, fetch_replacement, "fetch.cjs virtual config and bilibili 412 intercept")

    fetch_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_wex_pan_adapter(wex_pan_path: Path) -> None:
    if not wex_pan_path.is_file():
        return
    text = wex_pan_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    host_pat_js = json.dumps(_IOS_PAN_HOST_REGEX_SRC)

    # 1. Expand hasVodMarkup to recognize all 11 cloud share domains
    vod_markup_anchor = (
        r"    return /(?:\/voddetail\/|\/vodplay\/|\/vod\/detail\/|\/vod\/type\/id\/|\/vod\/show\/id\/|\/vodshow\/|"
        r"module-item|module-search|vod-item|vodlist|myui-vodlist|stui-vodlist|video-info|content-list|posts-item|"
        r'"vod_id"\s*:|"code"\s*:\s*1\b[\s\S]{0,160}"list"\s*:\s*\[|<title>[^<]*搜索结果|'
        r"pan\.quark\.cn|drive\.uc\.cn|pan\.baidu\.com|aliyundrive\.com|alipan\.com)/i.test(t);"
    )
    vod_markup_replacement = (
        r"    return /(?:\/voddetail\/|\/vodplay\/|\/vod\/detail\/|\/vod\/type\/id\/|\/vod\/show\/id\/|\/vodshow\/|"
        r"module-item|module-search|vod-item|vodlist|myui-vodlist|stui-vodlist|video-info|content-list|posts-item|"
        r'"vod_id"\s*:|"code"\s*:\s*1\b[\s\S]{0,160}"list"\s*:\s*\[|<title>[^<]*搜索结果|'
        r"pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com|aliyundrive\.com|alipan\.com|"
        r"115\.com|115cdn\.com|anxia\.com|pan\.xunlei\.com|guangyapan\.com|cloud\.189\.cn|"
        r"caiyun\.139\.com|yun\.139\.com|123pan\.com|123pan\.cn|123684\.com|123865\.com|123912\.com|123592\.com|"
        r"mypikpak\.com|pikpak\.me)/i.test(t);"
    )
    text = _patch_replace_once(text, vod_markup_anchor, vod_markup_replacement, "drpy-wex-pan-adapter hasVodMarkup")

    # 2. Expand isSupportedCloudShare / isUnsupportedCloudShare / panProviderName to all 11 drives
    share_helpers_anchor = """  function isSupportedCloudShare(u) {
    return /^https?:\\/\\/(?:pan\\.quark\\.cn|drive\\.uc\\.cn|fast\\.uc\\.cn|pan\\.baidu\\.com|(?:www\\.)?(?:aliyundrive|alipan)\\.com)\\//i.test(str(u).trim());
  }
  function isUnsupportedCloudShare(u) {
    return /^https?:\\/\\/(?:(?:www\\.)?(?:115\\.com|115cdn\\.com|anxia\\.com)|(?:www\\.)?(?:123pan\\.com|123pan\\.cn|123684\\.com|123865\\.com|123912\\.com)|cloud\\.189\\.cn|caiyun\\.139\\.com|pan\\.xunlei\\.com)\\//i.test(str(u).trim());
  }
  function panProviderName(u) {
    var s = str(u).toLowerCase();
    if (s.indexOf('pan.quark.cn') >= 0) return '夸克网盘';
    if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'UC网盘';
    if (s.indexOf('pan.baidu.com') >= 0) return '百度网盘';
    if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return '阿里云盘';
    if (s.indexOf('115.com') >= 0 || s.indexOf('115cdn.com') >= 0 || s.indexOf('anxia.com') >= 0) return '115网盘';
    if (s.indexOf('123pan') >= 0 || s.indexOf('123684') >= 0 || s.indexOf('123865') >= 0 || s.indexOf('123912') >= 0) return '123云盘';
    if (s.indexOf('cloud.189.cn') >= 0) return '天翼云盘';
    if (s.indexOf('caiyun.139.com') >= 0) return '移动云盘';
    if (s.indexOf('pan.xunlei.com') >= 0) return '迅雷云盘';
    return '网盘分享';
  }"""
    share_helpers_replacement = f"""  var IOS_PAN_HOST_PAT = {host_pat_js};
  var IOS_PAN_HOST_PREFIX_RE = new RegExp('^' + IOS_PAN_HOST_PAT + '\\\\/', 'i');
  function isSupportedCloudShare(u) {{
    var t = str(u).trim();
    if (!/^https?:\\/\\//i.test(t)) return false;
    return IOS_PAN_HOST_PREFIX_RE.test(t.replace(/^https?:\\/\\//i, ''));
  }}
  function isUnsupportedCloudShare(u) {{
    return false;
  }}
  function panProviderName(u) {{
    var s = str(u).toLowerCase();
    if (s.indexOf('pan.quark.cn') >= 0) return '夸克网盘';
    if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'UC网盘';
    if (s.indexOf('pan.baidu.com') >= 0) return '百度网盘';
    if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return '阿里云盘';
    if (s.indexOf('115.com') >= 0 || s.indexOf('115cdn.com') >= 0 || s.indexOf('anxia.com') >= 0) return '115网盘';
    if (s.indexOf('pan.xunlei.com') >= 0) return '迅雷云盘';
    if (s.indexOf('guangyapan.com') >= 0) return '光鸭云盘';
    if (s.indexOf('cloud.189.cn') >= 0) return '天翼云盘';
    if (s.indexOf('caiyun.139.com') >= 0 || s.indexOf('yun.139.com') >= 0) return '移动云盘';
    if (s.indexOf('123pan') >= 0 || s.indexOf('123684') >= 0 || s.indexOf('123865') >= 0 || s.indexOf('123912') >= 0 || s.indexOf('123592') >= 0) return '123云盘';
    if (s.indexOf('mypikpak.com') >= 0 || s.indexOf('pikpak.me') >= 0) return 'PikPak';
    return '网盘分享';
  }}"""
    text = _patch_replace_once(text, share_helpers_anchor, share_helpers_replacement, "drpy-wex-pan-adapter share helpers")

    # 3. Expand HTML share URL regex scanners in extractSharesFromHtml to all 11 drives
    enc_raw_anchor = r"""    var encRe = /https?%3A%2F%2F(?:pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com|(?:www\.)?(?:aliyundrive|alipan)\.com)%2F[^\s"'<>&#]+/gi, em;
    while ((em = encRe.exec(scanHtml)) !== null) {
      try { add(decodeURIComponent(em[0]), '', ''); } catch (_) {}
    }
    var rawRe = /https?:\/\/(?:pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com|(?:www\.)?(?:aliyundrive|alipan)\.com)\/[^\s"'<>\\]+/gi, rm;"""
    enc_raw_replacement = r"""    var encRe = new RegExp('https?%3A%2F%2F' + IOS_PAN_HOST_PAT + '%2F[^\\s"\'<>&#]+', 'gi'), em;
    while ((em = encRe.exec(scanHtml)) !== null) {
      try { add(decodeURIComponent(em[0]), '', ''); } catch (_) {}
    }
    var rawRe = new RegExp('https?' + '://' + IOS_PAN_HOST_PAT + '\\/[^\\s"\'<>\\\\]+', 'gi'), rm;"""
    text = _patch_replace_once(text, enc_raw_anchor, enc_raw_replacement, "drpy-wex-pan-adapter HTML share regexes")

    # 4. Expand wexhaiyin/wexquanpan bucketOrder to all 11 drives
    bucket_anchor = "        var buckets = {}, bucketOrder = ['quark', 'baidu', 'uc', 'aliyun'];"
    bucket_replacement = (
        "        var buckets = {}, bucketOrder = ['quark', 'baidu', 'uc', 'aliyun', "
        "'115', 'xunlei', 'guangya', 'tianyi', 'yidong', 'pan123', 'pikpak'];"
    )
    text = _patch_replace_once(text, bucket_anchor, bucket_replacement, "drpy-wex-pan-adapter bucketOrder")

    wex_pan_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_fty_pan_adapter(fty_pan_path: Path) -> None:
    if not fty_pan_path.is_file():
        return
    text = fty_pan_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    host_pat_js = json.dumps(_IOS_PAN_HOST_REGEX_SRC)

    # 1. Expand isPanShare / isSupportedCloudShare / panProviderName to all 11 drives
    share_helpers_anchor = """  function isPanShare(u) {
    return /^https?:\\/\\/(?:pan\\.quark\\.cn|drive\\.uc\\.cn|fast\\.uc\\.cn|pan\\.baidu\\.com|(?:www\\.)?(?:aliyundrive|alipan)\\.com|cloud\\.189\\.cn|(?:www\\.)?123(?:pan|684|865|912)\\.com|115(?:cdn)?\\.com|caiyun\\.139\\.com)\\//i.test(str(u).trim());
  }
  function isSupportedCloudShare(u) {
    return /^https?:\\/\\/(?:pan\\.quark\\.cn|drive\\.uc\\.cn|fast\\.uc\\.cn|pan\\.baidu\\.com|(?:www\\.)?(?:aliyundrive|alipan)\\.com)\\//i.test(str(u).trim());
  }
  function panProviderName(u) {
    var s = str(u).toLowerCase();
    if (s.indexOf('pan.quark.cn') >= 0) return '夸克网盘';
    if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'UC网盘';
    if (s.indexOf('pan.baidu.com') >= 0) return '百度网盘';
    if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return '阿里云盘';
    if (s.indexOf('cloud.189.cn') >= 0) return '天翼云盘';
    if (s.indexOf('123pan.com') >= 0 || s.indexOf('123684.com') >= 0 || s.indexOf('123865.com') >= 0 || s.indexOf('123912.com') >= 0) return '123云盘';
    if (s.indexOf('115.com') >= 0 || s.indexOf('115cdn.com') >= 0) return '115网盘';
    if (s.indexOf('caiyun.139.com') >= 0) return '移动云盘';
    return '网盘分享';
  }"""
    share_helpers_replacement = f"""  var IOS_PAN_HOST_PAT = {host_pat_js};
  var IOS_PAN_HOST_PREFIX_RE = new RegExp('^' + IOS_PAN_HOST_PAT + '\\\\/', 'i');
  function isPanShare(u) {{
    var t = str(u).trim();
    if (!/^https?:\\/\\//i.test(t)) return false;
    return IOS_PAN_HOST_PREFIX_RE.test(t.replace(/^https?:\\/\\//i, ''));
  }}
  function isSupportedCloudShare(u) {{
    return isPanShare(u);
  }}
  function panProviderName(u) {{
    var s = str(u).toLowerCase();
    if (s.indexOf('pan.quark.cn') >= 0) return '夸克网盘';
    if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'UC网盘';
    if (s.indexOf('pan.baidu.com') >= 0) return '百度网盘';
    if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return '阿里云盘';
    if (s.indexOf('115.com') >= 0 || s.indexOf('115cdn.com') >= 0 || s.indexOf('anxia.com') >= 0) return '115网盘';
    if (s.indexOf('pan.xunlei.com') >= 0) return '迅雷云盘';
    if (s.indexOf('guangyapan.com') >= 0) return '光鸭云盘';
    if (s.indexOf('cloud.189.cn') >= 0) return '天翼云盘';
    if (s.indexOf('caiyun.139.com') >= 0 || s.indexOf('yun.139.com') >= 0) return '移动云盘';
    if (s.indexOf('123pan') >= 0 || s.indexOf('123684') >= 0 || s.indexOf('123865') >= 0 || s.indexOf('123912') >= 0 || s.indexOf('123592') >= 0) return '123云盘';
    if (s.indexOf('mypikpak.com') >= 0 || s.indexOf('pikpak.me') >= 0) return 'PikPak';
    return '网盘分享';
  }}"""
    text = _patch_replace_once(text, share_helpers_anchor, share_helpers_replacement, "drpy-fty-pan-adapter share helpers")

    # 2. Expand seedhub redirect regex
    m3_anchor = r"""        var m3 = /(https?:\/\/(?:pan\.quark\.cn|drive\.uc\.cn|pan\.baidu\.com|(?:www\.)?(?:aliyundrive|alipan)\.com)\/[^\s"'<>\\]+)/i.exec(html);"""
    m3_replacement = r"""        var m3 = new RegExp('(https?' + '://' + IOS_PAN_HOST_PAT + '\\/[^\\s"\'<>\\\\]+)', 'i').exec(html);"""
    text = _patch_replace_once(text, m3_anchor, m3_replacement, "drpy-fty-pan-adapter seedhub redirect regex")

    # 3. Expand seedhub directRe regex
    direct_re_anchor = r"""      var directRe = /(https?:\/\/(?:pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com|(?:www\.)?(?:aliyundrive|alipan)\.com)\/[^\s"'<>\\]+)/ig;"""
    direct_re_replacement = r"""      var directRe = new RegExp('(https?' + '://' + IOS_PAN_HOST_PAT + '\\/[^\\s"\'<>\\\\]+)', 'ig');"""
    text = _patch_replace_once(text, direct_re_anchor, direct_re_replacement, "drpy-fty-pan-adapter seedhub directRe")

    # 4. Expand szps-v1 cloud_types & buckets to all 11 drives
    szps_anchor = """      if (rel.indexOf('api/search') >= 0 && rel.indexOf('cloud_types=') < 0) {
        rel += (rel.indexOf('?') >= 0 ? '&' : '?') + 'cloud_types=baidu,quark,uc,aliyun&res=merge';
      }"""
    szps_replacement = """      if (rel.indexOf('api/search') >= 0 && rel.indexOf('cloud_types=') < 0) {
        rel += (rel.indexOf('?') >= 0 ? '&' : '?') + 'cloud_types=baidu,quark,uc,aliyun,115,xunlei,tianyi,mobile,123,pikpak&res=merge';
      }"""
    text = _patch_replace_once(text, szps_anchor, szps_replacement, "drpy-fty-pan-adapter szps cloud_types")

    szps_buckets_anchor = """      var bucketOrder = ['quark', 'baidu', 'uc', 'aliyun'];
      var rawBuckets = { quark: [], baidu: [], uc: [], aliyun: [], other: [] };
      var seenBase = Object.create(null);
      var anyKwMatch = false;
      var bucketKeyForUrl = function (u) {
        var s = str(u).toLowerCase();
        if (s.indexOf('pan.quark.cn') >= 0) return 'quark';
        if (s.indexOf('pan.baidu.com') >= 0) return 'baidu';
        if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'uc';
        if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return 'aliyun';
        return 'other';
      };"""
    szps_buckets_replacement = """      var bucketOrder = ['quark', 'baidu', 'uc', 'aliyun', '115', 'xunlei', 'guangya', 'tianyi', 'yidong', 'pan123', 'pikpak'];
      var rawBuckets = { quark: [], baidu: [], uc: [], aliyun: [], '115': [], xunlei: [], guangya: [], tianyi: [], yidong: [], pan123: [], pikpak: [], other: [] };
      var seenBase = Object.create(null);
      var anyKwMatch = false;
      var bucketKeyForUrl = function (u) {
        var s = str(u).toLowerCase();
        if (s.indexOf('pan.quark.cn') >= 0) return 'quark';
        if (s.indexOf('pan.baidu.com') >= 0) return 'baidu';
        if (s.indexOf('drive.uc.cn') >= 0 || s.indexOf('fast.uc.cn') >= 0) return 'uc';
        if (s.indexOf('aliyundrive.com') >= 0 || s.indexOf('alipan.com') >= 0) return 'aliyun';
        if (s.indexOf('115.com') >= 0 || s.indexOf('115cdn.com') >= 0 || s.indexOf('anxia.com') >= 0) return '115';
        if (s.indexOf('pan.xunlei.com') >= 0) return 'xunlei';
        if (s.indexOf('guangyapan.com') >= 0) return 'guangya';
        if (s.indexOf('cloud.189.cn') >= 0) return 'tianyi';
        if (s.indexOf('caiyun.139.com') >= 0 || s.indexOf('yun.139.com') >= 0) return 'yidong';
        if (s.indexOf('123pan') >= 0 || s.indexOf('123684') >= 0 || s.indexOf('123865') >= 0 || s.indexOf('123912') >= 0 || s.indexOf('123592') >= 0) return 'pan123';
        if (s.indexOf('mypikpak.com') >= 0 || s.indexOf('pikpak.me') >= 0) return 'pikpak';
        return 'other';
      };"""
    text = _patch_replace_once(text, szps_buckets_anchor, szps_buckets_replacement, "drpy-fty-pan-adapter szps buckets")

    # 5. Expand kkss/uuss panRe regex
    pan_re_anchor = r"""      var panRe = /(https?:\/\/(?:pan\.quark\.cn|drive\.uc\.cn|fast\.uc\.cn|pan\.baidu\.com|(?:www\.)?(?:aliyundrive|alipan)\.com)\/[^\s"'<>\\]+)/ig;"""
    pan_re_replacement = r"""      var panRe = new RegExp('(https?' + '://' + IOS_PAN_HOST_PAT + '\\/[^\\s"\'<>\\\\]+)', 'ig');"""
    text = _patch_replace_once(text, pan_re_anchor, pan_re_replacement, "drpy-fty-pan-adapter kkss/uuss panRe")

    fty_pan_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_guard_extractor(guard_path: Path) -> None:
    if not guard_path.is_file():
        return
    text = guard_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Raise archive & ZIP ceilings, prevent shared-budget double-counting via seenZipOffsets,
    # tolerate APK Signing Block gaps and duplicate non-target entries in repacked APKs/JARs.
    text = _patch_replace_once(
        text,
        "const MAX = 16 * 1024 * 1024;",
        "const MAX = 48 * 1024 * 1024;",
        "drpy-guard-extractor MAX",
    )
    zip_anchor = r"""function zipMember(bytes, target, budget = { bytes: 0, entries: 0 }) {
  if (!Buffer.isBuffer(bytes) || bytes.length > MAX || bytes.length < 22) fail();
  let end = -1;
  for (let p = bytes.length - 22; p >= Math.max(0, bytes.length - 65557); p--) {
    if (bytes.readUInt32LE(p) === 0x06054b50 && p + 22 + bytes.readUInt16LE(p + 20) === bytes.length) { end = p; break; }
  }
  if (end < 0 || bytes.readUInt32LE(end + 4) !== 0) fail();
  const count = bytes.readUInt16LE(end + 10), centralSize = bytes.readUInt32LE(end + 12), central = bytes.readUInt32LE(end + 16);
  if (count !== bytes.readUInt16LE(end + 8) || !count || count > 2048 || central + centralSize !== end) fail();
  if ((budget.entries += count) > 2048) fail();
  let p = central, chosen;
  const names = new Set(), regions = [];
  for (let i = 0; i < count; i++) {
    bounds(bytes, p, 46);
    if (bytes.readUInt32LE(p) !== 0x02014b50) fail();
    const flags = bytes.readUInt16LE(p + 8), method = bytes.readUInt16LE(p + 10), crc = bytes.readUInt32LE(p + 16);
    const packed = bytes.readUInt32LE(p + 20), size = bytes.readUInt32LE(p + 24);
    const nameLength = bytes.readUInt16LE(p + 28), extra = bytes.readUInt16LE(p + 30), comment = bytes.readUInt16LE(p + 32);
    const local = bytes.readUInt32LE(p + 42);
    bounds(bytes, p + 46, nameLength + extra + comment);
    // Allow bit 1-2 DEFLATE compression hints (0x0006), bit 3 data descriptor (0x0008),
    // and bit 11 UTF-8 names (0x0800); strictly reject bit 0 encryption and unknown flags.
    if (flags & ~0x080e || ![0, 8].includes(method) || bytes.readUInt16LE(p + 34) || size > MAX || packed > MAX) fail();
    if ((budget.bytes += size) > 64 * 1024 * 1024) fail();
    const rawName = bytes.subarray(p + 46, p + 46 + nameLength);
    const name = rawName.toString('utf8');
    if (!name || !Buffer.from(name).equals(rawName) || name.includes('\\') || name.includes('\0') || name.startsWith('/') || name.split('/').some(s => s === '..' || s === '.')) fail();
    if (names.has(name)) fail();
    names.add(name);
    bounds(bytes, local, 30);
    if (local >= central || bytes.readUInt32LE(local) !== 0x04034b50 || (bytes.readUInt16LE(local + 6) & ~0x0006) !== (flags & ~0x0006) || bytes.readUInt16LE(local + 8) !== method) fail();
    const localName = bytes.readUInt16LE(local + 26), localExtra = bytes.readUInt16LE(local + 28), data = local + 30 + localName + localExtra;
    bounds(bytes, local + 30, localName + localExtra);
    if (!bytes.subarray(local + 30, local + 30 + localName).equals(rawName) || data + packed > central) fail();
    if (!(flags & 8) && (bytes.readUInt32LE(local + 14) !== crc || bytes.readUInt32LE(local + 18) !== packed || bytes.readUInt32LE(local + 22) !== size)) fail();
    let finish = data + packed;
    if (flags & 8) {
      bounds(bytes, finish, 12);
      if (bytes.readUInt32LE(finish) === 0x08074b50) finish += 4;
      bounds(bytes, finish, 12);
      if (bytes.readUInt32LE(finish) !== crc || bytes.readUInt32LE(finish + 4) !== packed || bytes.readUInt32LE(finish + 8) !== size) fail();
      finish += 12;
    }
    if (finish > central) fail();
    regions.push([local, finish]);
    if (name === target) chosen = { data, packed, size, method, crc };
    p += 46 + nameLength + extra + comment;
  }
  if (p !== end || !chosen) fail();
  regions.sort((a, b) => a[0] - b[0]);
  for (let i = 1; i < regions.length; i++) if (regions[i][0] < regions[i - 1][1]) fail();"""
    zip_replacement = r"""function zipMember(bytes, target, budget = { bytes: 0, entries: 0 }) {
  if (!Buffer.isBuffer(bytes) || bytes.length > MAX || bytes.length < 22) fail();
  let end = -1;
  for (let p = bytes.length - 22; p >= Math.max(0, bytes.length - 65557); p--) {
    if (bytes.readUInt32LE(p) === 0x06054b50 && p + 22 + bytes.readUInt16LE(p + 20) === bytes.length) { end = p; break; }
  }
  if (end < 0 || bytes.readUInt32LE(end + 4) !== 0) fail();
  const count = bytes.readUInt16LE(end + 10), centralSize = bytes.readUInt32LE(end + 12), central = bytes.readUInt32LE(end + 16);
  if (count !== bytes.readUInt16LE(end + 8) || !count || count > 65535 || central + centralSize > end) fail();
  if (!budget.seenZipOffsets) budget.seenZipOffsets = new Set();
  const firstCrc = central + 20 <= bytes.length ? bytes.readUInt32LE(central + 16) : 0;
  const zipKey = `${bytes.length}:${central}:${centralSize}:${end}:${firstCrc}`;
  const alreadyAccounted = budget.seenZipOffsets.has(zipKey);
  if (!alreadyAccounted && budget.entries + count > 65535) fail();
  let p = central, chosen;
  let archiveBytes = 0;
  const regions = [];
  for (let i = 0; i < count; i++) {
    bounds(bytes, p, 46);
    if (bytes.readUInt32LE(p) !== 0x02014b50) fail();
    const flags = bytes.readUInt16LE(p + 8), method = bytes.readUInt16LE(p + 10), crc = bytes.readUInt32LE(p + 16);
    const packed = bytes.readUInt32LE(p + 20), size = bytes.readUInt32LE(p + 24);
    const nameLength = bytes.readUInt16LE(p + 28), extra = bytes.readUInt16LE(p + 30), comment = bytes.readUInt16LE(p + 32);
    const local = bytes.readUInt32LE(p + 42);
    bounds(bytes, p + 46, nameLength + extra + comment);
    // Allow bit 1-2 DEFLATE compression hints (0x0006), bit 3 data descriptor (0x0008),
    // and bit 11 UTF-8 names (0x0800); strictly reject bit 0 encryption and unknown flags.
    if (flags & ~0x080e || ![0, 8].includes(method) || bytes.readUInt16LE(p + 34) || size > MAX || packed > MAX) fail();
    if (!alreadyAccounted) {
      archiveBytes += size;
      if (budget.bytes + archiveBytes > 128 * 1024 * 1024) fail();
    }
    const rawName = bytes.subarray(p + 46, p + 46 + nameLength);
    const name = rawName.toString('utf8');
    if (!name || !Buffer.from(name).equals(rawName) || name.includes('\\') || name.includes('\0') || name.startsWith('/') || name.split('/').some(s => s === '..' || s === '.')) fail();
    bounds(bytes, local, 30);
    if (local >= central || bytes.readUInt32LE(local) !== 0x04034b50 || (bytes.readUInt16LE(local + 6) & ~0x0006) !== (flags & ~0x0006) || bytes.readUInt16LE(local + 8) !== method) fail();
    const localName = bytes.readUInt16LE(local + 26), localExtra = bytes.readUInt16LE(local + 28), data = local + 30 + localName + localExtra;
    bounds(bytes, local + 30, localName + localExtra);
    if (!bytes.subarray(local + 30, local + 30 + localName).equals(rawName) || data + packed > central) fail();
    if (!(flags & 8) && (bytes.readUInt32LE(local + 14) !== crc || bytes.readUInt32LE(local + 18) !== packed || bytes.readUInt32LE(local + 22) !== size)) fail();
    let finish = data + packed;
    if (flags & 8) {
      bounds(bytes, finish, 12);
      if (bytes.readUInt32LE(finish) === 0x08074b50) finish += 4;
      bounds(bytes, finish, 12);
      if (bytes.readUInt32LE(finish) !== crc || bytes.readUInt32LE(finish + 4) !== packed || bytes.readUInt32LE(finish + 8) !== size) fail();
      finish += 12;
    }
    if (finish > central) fail();
    regions.push([local, finish]);
    if (name === target) {
      if (chosen) fail();
      chosen = { data, packed, size, method, crc };
    }
    p += 46 + nameLength + extra + comment;
  }
  if (p !== central + centralSize) fail();
  if (!alreadyAccounted) {
    budget.entries += count;
    budget.bytes += archiveBytes;
    budget.seenZipOffsets.add(zipKey);
  }
  if (!chosen) fail();
  regions.sort((a, b) => a[0] - b[0]);
  for (let i = 1; i < regions.length; i++) {
    if (regions[i][0] < regions[i - 1][1] && !(regions[i][0] === regions[i - 1][0] && regions[i][1] === regions[i - 1][1])) fail();
  }"""
    text = _patch_replace_once(text, zip_anchor, zip_replacement, "drpy-guard-extractor zipMember budget/signing-block/dup")

    # 2. Dynamic 1-byte XOR mask derivation + Multi-DEX (classes*.dex) reader + isolated probe budgets
    read_fty_anchor = r"""function readFtyGuardArtifact(bytes, needDex = true) {
  const artifactSha = Buffer.isBuffer(bytes) && bytes.length <= MAX ? sha(bytes) : '';
  if (artifactSha && needDex) {
    const cached = ftyArtifactCache.get(artifactSha);
    if (cached && cached.reader) return cached;
  }
  const budget = { bytes: 0, entries: 0 };
  let native;
  try {
    native = zipMember(bytes, 'assets/ftyguard_v8.so', budget);
  } catch (_) {
    throw Error('guard_artifact_unsupported');
  }
  const nativeSha = sha(native);
  if (native.length !== 102440 || !Object.hasOwn(FTY_NATIVE_MASKS, nativeSha)) {
    throw Error('guard_artifact_unsupported');
  }
  const result = { native, nativeSha, mask: FTY_NATIVE_MASKS[nativeSha] };
  if (!needDex) return result;
  const payload = zipMember(bytes, 'assets/ftyshinidie.guard', budget);
  const dex = zipMember(unwrapGuard(payload), 'classes.dex', budget);
  const full = { ...result, reader: new Dex(dex) };
  if (artifactSha) {
    if (ftyArtifactCache.size >= 2) ftyArtifactCache.delete(ftyArtifactCache.keys().next().value);
    ftyArtifactCache.set(artifactSha, full);
  }
  return full;
}"""
    read_fty_replacement = r"""function unwrapWexGuardFallback(bytes) {
  const table = new Uint8Array(256);
  const swap = { 2: 9, 9: 2, 4: 8, 8: 4 };
  for (let b = 0; b < 256; b++) {
    const s = swap[b] !== undefined ? swap[b] : b;
    const x = s ^ 0x5f;
    table[b] = ((x >>> 1) | ((x & 1) << 7)) & 0xff;
  }
  const out = Buffer.allocUnsafe(bytes.length);
  for (let i = 0; i < bytes.length; i++) out[i] = table[bytes[i]];
  return out;
}
function readElfSliceSafe(elf, vaddr, len) {
  if (!Buffer.isBuffer(elf) || elf.length < len) return null;
  if (elf.length >= 64 && elf[0] === 0x7f && elf[1] === 0x45 && elf[2] === 0x4c && elf[3] === 0x46 && elf[4] === 2 && elf[5] === 1) {
    const phoff = Number(elf.readBigUInt64LE(32));
    const phentsize = elf.readUInt16LE(54);
    const phnum = elf.readUInt16LE(56);
    if (phentsize >= 56 && phnum > 0 && phnum <= 64 && phoff + phentsize * phnum <= elf.length) {
      for (let i = 0; i < phnum; i++) {
        const off = phoff + i * phentsize;
        if (elf.readUInt32LE(off) !== 1) continue;
        const pOff = Number(elf.readBigUInt64LE(off + 8));
        const pVaddr = Number(elf.readBigUInt64LE(off + 16));
        const pFilesz = Number(elf.readBigUInt64LE(off + 32));
        if (vaddr >= pVaddr && vaddr + len <= pVaddr + pFilesz) {
          const fOff = pOff + (vaddr - pVaddr);
          if (fOff >= 0 && fOff + len <= elf.length) return elf.subarray(fOff, fOff + len);
        }
      }
    }
  }
  if (vaddr >= 0 && vaddr + len <= elf.length) return elf.subarray(vaddr, vaddr + len);
  return null;
}
function deriveFtyNativeMask(native) {
  if (!Buffer.isBuffer(native) || !native.length) return null;
  const nativeSha = sha(native);
  if (Object.hasOwn(FTY_NATIVE_MASKS, nativeSha)) return FTY_NATIVE_MASKS[nativeSha];
  const raw = readElfSliceSafe(native, 0x19198, 13);
  if (!raw || raw.length !== 13) return null;
  let bestMask = null;
  let bestScore = -1;
  for (let cand = 0; cand < 256; cand++) {
    let score = 0;
    let ok = true;
    for (let i = 0; i < 13; i++) {
      const b = raw[i] ^ cand;
      if (b < 0x20 || b > 0x7e) { ok = false; break; }
      const isAlnum = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a);
      if (isAlnum) score += 4;
      else if (b === 0x2b || b === 0x2f || b === 0x3d || b === 0x5f || b === 0x2d) score += 2;
      else score += 1;
    }
    if (ok && score > bestScore) { bestScore = score; bestMask = cand; }
  }
  return bestMask;
}
function listZipEntryNames(bytes) {
  if (!Buffer.isBuffer(bytes) || bytes.length < 22 || bytes.length > MAX) return [];
  let end = -1;
  for (let p = bytes.length - 22; p >= Math.max(0, bytes.length - 65557); p--) {
    if (bytes.readUInt32LE(p) === 0x06054b50 && p + 22 + bytes.readUInt16LE(p + 20) === bytes.length) { end = p; break; }
  }
  if (end < 0) return [];
  const count = bytes.readUInt16LE(end + 10);
  const centralSize = bytes.readUInt32LE(end + 12);
  let p = bytes.readUInt32LE(end + 16);
  const limit = Math.min(end, p + centralSize);
  const out = [];
  for (let i = 0; i < count && p + 46 <= limit; i++) {
    if (bytes.readUInt32LE(p) !== 0x02014b50) break;
    const nl = bytes.readUInt16LE(p + 28), ex = bytes.readUInt16LE(p + 30), cm = bytes.readUInt16LE(p + 32);
    if (p + 46 + nl > limit) break;
    out.push(bytes.subarray(p + 46, p + 46 + nl).toString('utf8'));
    p += 46 + nl + ex + cm;
  }
  return out;
}
function listGuardAssetNames(bytes) {
  return [...new Set(listZipEntryNames(bytes).filter(nm => nm.startsWith('assets/') && nm.endsWith('.guard')))];
}
class MultiDex {
  constructor(dexList) {
    this.dexes = dexList.filter(Boolean);
    this._classToDex = new Map();
    this._allClassNames = [];
    for (const d of this.dexes) {
      for (const name of d.classNames()) {
        if (!this._classToDex.has(name)) {
          this._classToDex.set(name, d);
          this._allClassNames.push(name);
        }
      }
    }
  }
  classNames() { return this._allClassNames; }
  dexForClass(className) { return this._classToDex.get(className) || null; }
  classMethods(className) { const d = this.dexForClass(className); return d ? d.classMethods(className) : null; }
  extractXorConstants(className) { const d = this.dexForClass(className); return d ? d.extractXorConstants(className) : null; }
  extractAllClassLiterals(className) { const d = this.dexForClass(className); return d ? d.extractAllClassLiterals(className) : null; }
  extractMethodLiterals(className, methodName) { const d = this.dexForClass(className); return d ? d.extractMethodLiterals(className, methodName) : null; }
  literalFields(className) { const d = this.dexForClass(className); if (!d) fail(); return d.literalFields(className); }
  reviewedCode(className, methodName, expectedHash) { const d = this.dexForClass(className); if (!d) fail(); return d.reviewedCode(className, methodName, expectedHash); }
  reviewedCodeByHash(className, methodName, expectedHash) { const d = this.dexForClass(className); if (!d) fail(); return d.reviewedCodeByHash(className, methodName, expectedHash); }
  reviewedLiteral(className, methodName, expectedHash, unit, fieldName) { const d = this.dexForClass(className); if (!d) fail(); return d.reviewedLiteral(className, methodName, expectedHash, unit, fieldName); }
  reviewedLiteralByHash(className, methodName, expectedHash, unit) { const d = this.dexForClass(className); if (!d) fail(); return d.reviewedLiteralByHash(className, methodName, expectedHash, unit); }
  reviewedShortArray(className, expectedHash, fieldName, payloadUnit, count) { const d = this.dexForClass(className); if (!d) fail(); return d.reviewedShortArray(className, expectedHash, fieldName, payloadUnit, count); }
}
function readAllDexFromZip(zipBytes, budget = { bytes: 0, entries: 0 }) {
  if (!Buffer.isBuffer(zipBytes) || zipBytes.length < 22 || zipBytes.length > MAX) return [];
  if (zipBytes.length >= 112 && zipBytes.subarray(0, 4).toString('latin1') === 'dex\n') {
    try { return [new Dex(zipBytes)]; } catch (_) { return []; }
  }
  const names = listZipEntryNames(zipBytes);
  const dexNames = [...new Set(names.filter(n => /^classes\d*\.dex$/i.test(n)))].sort((a, b) => {
    const ma = a.match(/\d+/);
    const mb = b.match(/\d+/);
    const na = ma ? Number(ma[0]) : 1;
    const nb = mb ? Number(mb[0]) : 1;
    return na - nb;
  });
  const dexes = [];
  for (const name of dexNames) {
    try {
      const raw = zipMember(zipBytes, name, budget);
      dexes.push(new Dex(raw));
    } catch (_) {}
  }
  return dexes;
}
function mergeDexClasses(dexList) {
  const list = (Array.isArray(dexList) ? dexList : [dexList]).filter(Boolean);
  if (!list.length) fail();
  if (list.length === 1) return list[0];
  return new MultiDex(list);
}
function readMultiDexMerged(zipBytes, budget = { bytes: 0, entries: 0 }) {
  const dexList = readAllDexFromZip(zipBytes, budget);
  if (!dexList.length) fail();
  return mergeDexClasses(dexList);
}
function findClassAcrossDexes(dexList, className) {
  const list = Array.isArray(dexList)
    ? dexList
    : (dexList && Array.isArray(dexList.dexes) ? dexList.dexes : (dexList ? [dexList] : []));
  for (const d of list) {
    if (d && typeof d.classMethods === 'function' && d.classMethods(className)) return d;
  }
  return null;
}
function tryExtractReaderFromGuardPayload(payload, preferWex) {
  const attempts = preferWex
    ? [unwrapWexGuardFallback(payload), unwrapGuard(payload), payload]
    : [unwrapGuard(payload), unwrapWexGuardFallback(payload), payload];
  for (const cand of attempts) {
    try {
      return readMultiDexMerged(cand, { bytes: 0, entries: 0, seenZipOffsets: new Set() });
    } catch (_) {}
  }
  return null;
}
function readFtyGuardArtifact(bytes, needDex = true) {
  const artifactSha = Buffer.isBuffer(bytes) && bytes.length <= MAX ? sha(bytes) : '';
  if (artifactSha && needDex) {
    const cached = ftyArtifactCache.get(artifactSha);
    if (cached && cached.reader) return cached;
  }
  const outerBudget = { bytes: 0, entries: 0, seenZipOffsets: new Set() };
  let native = null;
  let nativeSha = '';
  let mask = 0;
  try {
    const candidate = zipMember(bytes, 'assets/ftyguard_v8.so', outerBudget);
    if (Buffer.isBuffer(candidate) && candidate.length > 0) {
      native = candidate;
      nativeSha = sha(candidate);
      const derived = deriveFtyNativeMask(candidate);
      mask = derived !== null ? derived : 0;
    }
  } catch (_) {}
  const result = { native, nativeSha, mask };
  if (!needDex) return result;
  let reader = null;
  const guardNames = ['assets/ftyshinidie.guard'].concat(
    listGuardAssetNames(bytes).filter(n => n !== 'assets/ftyshinidie.guard')
  );
  for (const gName of guardNames) {
    try {
      const payload = zipMember(bytes, gName, outerBudget);
      reader = tryExtractReaderFromGuardPayload(payload, gName.toLowerCase().includes('wex'));
      if (reader) break;
    } catch (_) {}
  }
  if (!reader) {
    reader = readMultiDexMerged(bytes, outerBudget);
  }
  const full = { ...result, reader };
  if (artifactSha) {
    if (ftyArtifactCache.size >= 2) ftyArtifactCache.delete(ftyArtifactCache.keys().next().value);
    ftyArtifactCache.set(artifactSha, full);
  }
  return full;
}"""
    text = _patch_replace_once(text, read_fty_anchor, read_fty_replacement, "drpy-guard-extractor readFtyGuardArtifact")

    # 3. Relax Dex.extractXorConstants: scan ENTIRE <clinit> for any short[] fill-array-data (<= 16384),
    # track multi-table sput-object/sget-object, and populate both `value` and `decoded` on entries.
    xor_anchor = """  extractXorConstants(className) {
    const methods = this.classMethods(className);
    if (!methods) return null;
    const clinit = methods.find(m => m.name === '<clinit>' && m.sig === 'V()');
    if (!clinit || clinit.size < 14 || this.u16(clinit.offset + 2) !== 0) return null;
    const start = clinit.offset + 16;
    if (this.u16(start) !== 0x0013 || this.u16(start + 4) !== 0x0023 ||
        this.at(this.types, this.u16(start + 6)) !== '[S' || this.u16(start + 8) !== 0x0026 ||
        this.u16(start + 14) !== 0x0069) return null;
    const count = this.u16(start + 2);
    const payloadUnit = 4 + this.u32(start + 10);
    const field = this.at(this.fields, this.u16(start + 16));
    if (!count || count > 8192 || payloadUnit < 10 || payloadUnit + 4 + count > clinit.size) return null;
    if (field[0] !== className || field[1] !== '[S') return null;
    const payload = start + payloadUnit * 2;
    if (this.u16(payload) !== 0x0300 || this.u16(payload + 2) !== 2 || this.u32(payload + 4) !== count) return null;
    const values = Array.from({ length: count }, (_, i) => this.u16(payload + 8 + i * 2));
    const maskBySlice = new Map();
    const calls = [];
    const byMethod = new Map();
    for (const m of methods) {
      let headerRegs = null;
      let regs = new Map();
      const methodCalls = [];
      for (let u = 0; u < m.size; ) {
        const width = this.insnWidth(m.offset, u, m.size);
        const ins = m.offset + 16 + u * 2;
        const w0 = this.u16(ins), op = w0 & 0xff;
        if (w0 !== 0x0100 && w0 !== 0x0200 && w0 !== 0x0300) {
          if (op === 0x12) {
            let v = (w0 >>> 12) & 0xf;
            if (v >= 8) v -= 16;
            regs.set((w0 >>> 8) & 0xf, v);
          } else if (op === 0x13) {
            const raw = this.u16(ins + 2);
            regs.set(w0 >>> 8, raw >= 0x8000 ? raw - 0x10000 : raw);
          } else if (op === 0x14) {
            regs.set(w0 >>> 8, this.u32(ins + 2) | 0);
          } else if (op === 0x15) {
            regs.set(w0 >>> 8, (this.u16(ins + 2) << 16) | 0);
          } else if (op === 0x01) {
            const dst = (w0 >>> 8) & 0xf, src = (w0 >>> 12) & 0xf;
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
          } else if (op === 0x02) {
            const dst = w0 >>> 8, src = this.u16(ins + 2);
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
          } else if (op === 0x03) {
            const dst = this.u16(ins + 2), src = this.u16(ins + 4);
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
          } else if (op === 0x0a || op === 0x0c || op === 0x1a || op === 0x1b || op === 0x22) {
            regs.delete(w0 >>> 8);
          } else if (op === 0x2b || op === 0x2c) {
            if (!headerRegs) headerRegs = new Map(regs);
          } else if (op === 0x28 || op === 0x29 || op === 0x2a || (op >= 0x0e && op <= 0x11) || op === 0x27) {
            if (headerRegs) regs = new Map(headerRegs);
          } else if ((op === 0x71 || op === 0x77) && u + 2 < m.size) {
            const [, mProto] = this.at(this.methods, this.u16(ins + 2));
            if (this.protoSig(mProto) === 'Ljava/lang/String;([S,I,I,I)') {
              let rStart, rLen, rMask;
              if (op === 0x71 && ((w0 >>> 12) & 0xf) === 4) {
                const w2 = this.u16(ins + 4);
                rStart = (w2 >>> 4) & 0xf;
                rLen = (w2 >>> 8) & 0xf;
                rMask = (w2 >>> 12) & 0xf;
              } else if (op === 0x77 && (w0 >>> 8) === 4) {
                const base = this.u16(ins + 4);
                rStart = base + 1;
                rLen = base + 2;
                rMask = base + 3;
              }
              if (rStart !== undefined && regs.has(rStart) && regs.has(rLen) && regs.has(rMask)) {
                const st = regs.get(rStart), ln = regs.get(rLen), mk = regs.get(rMask) & 0xffff;
                if (st >= 0 && ln >= 0 && st + ln <= values.length) {
                  maskBySlice.set(st + ':' + ln, mk);
                  let value = '';
                  for (let i = 0; i < ln; i += 4096) {
                    const chunk = [];
                    for (let j = i; j < Math.min(ln, i + 4096); j++) chunk.push(values[st + j] ^ mk);
                    value += String.fromCharCode(...chunk);
                  }
                  const entry = { method: m.name, sig: m.sig, start: st, len: ln, mask: mk, value };
                  calls.push(entry);
                  methodCalls.push(entry);
                }
              }
            }
          }
        }
        u += width;
      }
      if (methodCalls.length) {
        if (!byMethod.has(m.name)) byMethod.set(m.name, []);
        byMethod.get(m.name).push(...methodCalls);
      }
    }
    return { count, payloadUnit, values, maskBySlice, calls, byMethod };
  }"""
    xor_replacement = """  extractXorConstants(className) {
    const methods = this.classMethods(className);
    if (!methods) return null;
    const clinit = methods.find(m => m.name === '<clinit>' && m.sig === 'V()');
    if (!clinit || clinit.size < 6) return null;
    const start = clinit.offset + 16;
    const allTables = [];
    const tablesByField = new Map();
    const clinitRegTables = new Map();
    for (let u = 0; u < clinit.size; ) {
      const width = this.insnWidth(clinit.offset, u, clinit.size);
      const ins = start + u * 2;
      const w0 = this.u16(ins), op = w0 & 0xff;
      if (w0 !== 0x0100 && w0 !== 0x0200 && w0 !== 0x0300) {
        if (op === 0x26 && u + 2 < clinit.size) {
          const rel = this.u32(ins + 2) | 0;
          const pUnit = u + rel;
          if (pUnit >= 0 && pUnit + 4 <= clinit.size) {
            const pOff = start + pUnit * 2;
            if (this.u16(pOff) === 0x0300 && this.u16(pOff + 2) === 2) {
              const cnt = this.u32(pOff + 4);
              if (cnt > 0 && cnt <= 16384 && pUnit + 4 + cnt <= clinit.size) {
                const arr = Array.from({ length: cnt }, (_, i) => this.u16(pOff + 8 + i * 2));
                const tbl = { count: cnt, payloadUnit: pUnit, values: arr };
                allTables.push(tbl);
                clinitRegTables.set(w0 >>> 8, tbl);
              }
            }
          }
        } else if (op === 0x69 && u + 1 < clinit.size) {
          const tbl = clinitRegTables.get(w0 >>> 8);
          if (tbl) {
            const field = this.at(this.fields, this.u16(ins + 2));
            if (field[0] === className && field[1] === '[S') {
              tablesByField.set(field[2], tbl);
            }
          }
        }
      }
      u += width;
    }
    if (!allTables.length) return null;
    allTables.sort((a, b) => b.count - a.count);
    const primary = allTables[0];
    const count = primary.count;
    const payloadUnit = primary.payloadUnit;
    const values = primary.values;
    const maskBySlice = new Map();
    const calls = [];
    const byMethod = new Map();
    for (const m of methods) {
      let headerRegs = null;
      let regs = new Map();
      let arrRegs = new Map();
      const methodCalls = [];
      for (let u = 0; u < m.size; ) {
        const width = this.insnWidth(m.offset, u, m.size);
        const ins = m.offset + 16 + u * 2;
        const w0 = this.u16(ins), op = w0 & 0xff;
        if (w0 !== 0x0100 && w0 !== 0x0200 && w0 !== 0x0300) {
          if (op === 0x12) {
            let v = (w0 >>> 12) & 0xf;
            if (v >= 8) v -= 16;
            const dst = (w0 >>> 8) & 0xf;
            regs.set(dst, v);
            arrRegs.delete(dst);
          } else if (op === 0x13) {
            const raw = this.u16(ins + 2);
            const dst = w0 >>> 8;
            regs.set(dst, raw >= 0x8000 ? raw - 0x10000 : raw);
            arrRegs.delete(dst);
          } else if (op === 0x14) {
            const dst = w0 >>> 8;
            regs.set(dst, this.u32(ins + 2) | 0);
            arrRegs.delete(dst);
          } else if (op === 0x15) {
            const dst = w0 >>> 8;
            regs.set(dst, (this.u16(ins + 2) << 16) | 0);
            arrRegs.delete(dst);
          } else if (op === 0x01) {
            const dst = (w0 >>> 8) & 0xf, src = (w0 >>> 12) & 0xf;
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
            arrRegs.delete(dst);
          } else if (op === 0x02) {
            const dst = w0 >>> 8, src = this.u16(ins + 2);
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
            arrRegs.delete(dst);
          } else if (op === 0x03) {
            const dst = this.u16(ins + 2), src = this.u16(ins + 4);
            if (regs.has(src)) regs.set(dst, regs.get(src)); else regs.delete(dst);
            arrRegs.delete(dst);
          } else if (op === 0x07) {
            const dst = (w0 >>> 8) & 0xf, src = (w0 >>> 12) & 0xf;
            if (arrRegs.has(src)) arrRegs.set(dst, arrRegs.get(src)); else arrRegs.delete(dst);
            regs.delete(dst);
          } else if (op === 0x08) {
            const dst = w0 >>> 8, src = this.u16(ins + 2);
            if (arrRegs.has(src)) arrRegs.set(dst, arrRegs.get(src)); else arrRegs.delete(dst);
            regs.delete(dst);
          } else if (op === 0x09) {
            const dst = this.u16(ins + 2), src = this.u16(ins + 4);
            if (arrRegs.has(src)) arrRegs.set(dst, arrRegs.get(src)); else arrRegs.delete(dst);
            regs.delete(dst);
          } else if (op === 0x62 && u + 1 < m.size) {
            const dst = w0 >>> 8;
            regs.delete(dst);
            const field = this.at(this.fields, this.u16(ins + 2));
            if (field[0] === className && field[1] === '[S') {
              arrRegs.set(dst, tablesByField.get(field[2]) || primary);
            } else {
              arrRegs.delete(dst);
            }
          } else if (op === 0x0a || op === 0x0c || op === 0x1a || op === 0x1b || op === 0x22) {
            const dst = w0 >>> 8;
            regs.delete(dst);
            arrRegs.delete(dst);
          } else if (op === 0x2b || op === 0x2c) {
            if (!headerRegs) headerRegs = new Map(regs);
          } else if (op === 0x28 || op === 0x29 || op === 0x2a || (op >= 0x0e && op <= 0x11) || op === 0x27) {
            if (headerRegs) regs = new Map(headerRegs);
          } else if ((op === 0x71 || op === 0x77) && u + 2 < m.size) {
            const [, mProto] = this.at(this.methods, this.u16(ins + 2));
            if (this.protoSig(mProto) === 'Ljava/lang/String;([S,I,I,I)') {
              let rArr, rStart, rLen, rMask;
              if (op === 0x71 && ((w0 >>> 12) & 0xf) === 4) {
                const w2 = this.u16(ins + 4);
                rArr = w2 & 0xf;
                rStart = (w2 >>> 4) & 0xf;
                rLen = (w2 >>> 8) & 0xf;
                rMask = (w2 >>> 12) & 0xf;
              } else if (op === 0x77 && (w0 >>> 8) === 4) {
                const base = this.u16(ins + 4);
                rArr = base;
                rStart = base + 1;
                rLen = base + 2;
                rMask = base + 3;
              }
              if (rStart !== undefined && regs.has(rStart) && regs.has(rLen) && regs.has(rMask)) {
                const tbl = (rArr !== undefined && arrRegs.get(rArr)) || primary;
                const st = regs.get(rStart), ln = regs.get(rLen), mk = regs.get(rMask) & 0xffff;
                if (st >= 0 && ln >= 0 && st + ln <= tbl.values.length) {
                  if (tbl === primary) maskBySlice.set(st + ':' + ln, mk);
                  let value = '';
                  for (let i = 0; i < ln; i += 4096) {
                    const chunk = [];
                    for (let j = i; j < Math.min(ln, i + 4096); j++) chunk.push(tbl.values[st + j] ^ mk);
                    value += String.fromCharCode(...chunk);
                  }
                  const entry = { method: m.name, sig: m.sig, start: st, len: ln, mask: mk, value, decoded: value };
                  calls.push(entry);
                  methodCalls.push(entry);
                }
              }
            }
          }
        }
        u += width;
      }
      if (methodCalls.length) {
        if (!byMethod.has(m.name)) byMethod.set(m.name, []);
        byMethod.get(m.name).push(...methodCalls);
      }
    }
    return { count, payloadUnit, values, allTables, tablesByField, maskBySlice, calls, byMethod };
  }"""
    text = _patch_replace_once(text, xor_anchor, xor_replacement, "drpy-guard-extractor extractXorConstants")

    # 4. Anti-offset semantic fallback for appgz-v1
    appgz_anchor = """    if (profile) {
      const g = profile.appgz;
      for (const [method, hash] of Object.entries(g.methods)) reader.reviewedCode(className, method, hash);
      const values = reader.reviewedShortArray(className, g.clinit, 'short', 38, g.count);
      decodePair = ([start, length, mask]) => String.fromCharCode(...values.slice(start, start + length).map(value => value ^ mask));
      tpl = g;
    } else {
      const info = reader.extractXorConstants(className);
      if (!info) throw Error('guard_artifact_unsupported');
      const sliceKeys = ['origin', 'privateKey', 'publicKey', 'signatureSuffix', 'utdidKey', 'ua', 'version', 'pkg', 'ver', 'code'];
      const candidates = [
        PROFILES['6f88b2001d45018aad4e7293566ef739be92dee85c123db4cc062539973fe799'].appgz,
        PROFILES['da3f3a7afcfcded4d58d9c3a574dfb5cb2ddcc3db4290b7d8b3a7346f9ee8096'].appgz,
        PROFILES['88e67402129e7db92669fb351397ecd4d09709e6c70b577f22a19cfb0ad5f204'].appgz
      ];
      tpl = candidates.find(c => c.count === info.count && sliceKeys.every(k => info.maskBySlice.has(c[k][0] + ':' + c[k][1])))
        || candidates.find(c => sliceKeys.every(k => info.maskBySlice.has(c[k][0] + ':' + c[k][1])));
      if (!tpl) fail();
      decodePair = ([start, length]) => {
        const mask = info.maskBySlice.get(start + ':' + length);
        if (mask === undefined) fail();
        let s = '';
        for (let i = 0; i < length; i++) s += String.fromCharCode(info.values[start + i] ^ mask);
        return s;
      };
    }
    const origin = endpoint(decodePair(tpl.origin));
    if (origin.pathname !== '/' || origin.search) fail();
    const ver = decodePair(tpl.ver);
    const config = {origin:origin.origin,privateKey:decodePair(tpl.privateKey),publicKey:decodePair(tpl.publicKey),
      signatureSuffix:decodePair(tpl.signatureSuffix),utdidKey:decodePair(tpl.utdidKey),headers:{
        'User-Agent':decodePair(tpl.ua),'Version':decodePair(tpl.version),'PackageName':decodePair(tpl.pkg),
        'Ver':ver,'api-ver':ver,'code':decodePair(tpl.code)}};"""
    appgz_replacement = """    let semanticFields = null;
    if (profile) {
      const g = profile.appgz;
      for (const [method, hash] of Object.entries(g.methods)) reader.reviewedCode(className, method, hash);
      const values = reader.reviewedShortArray(className, g.clinit, 'short', 38, g.count);
      decodePair = ([start, length, mask]) => String.fromCharCode(...values.slice(start, start + length).map(value => value ^ mask));
      tpl = g;
    } else {
      const info = reader.extractXorConstants(className);
      if (!info) throw Error('guard_artifact_unsupported');
      const sliceKeys = ['origin', 'privateKey', 'publicKey', 'signatureSuffix', 'utdidKey', 'ua', 'version', 'pkg', 'ver', 'code'];
      const candidates = [
        PROFILES['6f88b2001d45018aad4e7293566ef739be92dee85c123db4cc062539973fe799'].appgz,
        PROFILES['da3f3a7afcfcded4d58d9c3a574dfb5cb2ddcc3db4290b7d8b3a7346f9ee8096'].appgz,
        PROFILES['88e67402129e7db92669fb351397ecd4d09709e6c70b577f22a19cfb0ad5f204'].appgz
      ];
      tpl = candidates.find(c => c.count === info.count && sliceKeys.every(k => info.maskBySlice.has(c[k][0] + ':' + c[k][1])))
        || candidates.find(c => sliceKeys.every(k => info.maskBySlice.has(c[k][0] + ':' + c[k][1])));
      if (tpl) {
        decodePair = ([start, length]) => {
          const mask = info.maskBySlice.get(start + ':' + length);
          if (mask === undefined) fail();
          let s = '';
          for (let i = 0; i < length; i++) s += String.fromCharCode(info.values[start + i] ^ mask);
          return s;
        };
      } else {
        const stripPem = s => String(s || '').replace(/-{3,5}\\s*(?:BEGIN|END)[^-]*-{3,5}/g, '').replace(/\\s+/g, '');
        const isB64 = s => /^[A-Za-z0-9+/]+={0,2}$/.test(s);
        const allVals = info.calls.map(c => c.value).filter(v => typeof v === 'string' && v.length > 0);
        const uniqVals = [...new Set(allVals)];
        const originCand = uniqVals.find(v => /^https?:\\/\\/[a-z0-9.-]+/i.test(v) && !/(?:w3\\.org|android\\.com|schemas\\.)/i.test(v));
        const privRaw = uniqVals.find(v => v.includes('PRIVATE KEY') || (stripPem(v).length >= 600 && isB64(stripPem(v))) || (/^(?:MIIE|MIIC)/.test(stripPem(v)) && stripPem(v).length >= 400));
        const pubRaw = uniqVals.find(v => v !== privRaw && (v.includes('PUBLIC KEY') || (/^MIIBIj/.test(stripPem(v)) && isB64(stripPem(v))) || (stripPem(v).length >= 180 && stripPem(v).length <= 500 && isB64(stripPem(v)))));
        const uaCand = uniqVals.find(v => /^(?:Mozilla\\/|okhttp\\/|Dalvik\\/)/i.test(v)) || 'okhttp/3.12.13';
        const pkgCand = uniqVals.find(v => /^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*){2,}$/i.test(v) && !/^https?:\\/\\//i.test(v) && !v.startsWith('com.github.catvod'));
        const verCands = uniqVals.filter(v => /^v?\\d+\\.\\d+(?:\\.\\d+){0,2}$/i.test(v));
        const versionCand = verCands[0] || '1.0.0';
        const verCand = verCands[1] || versionCand;
        const codeCand = uniqVals.find(v => /^\\d{4,8}$/.test(v)) || uniqVals.find(v => /^[A-Za-z0-9_-]{5,8}$/.test(v) && v !== versionCand && v !== verCand && !/^(?:UTF-8|utf-8|false|true|null|gzip)$/i.test(v)) || '100000';
        const used = new Set([originCand, privRaw, pubRaw, uaCand, pkgCand, versionCand, verCand, codeCand].filter(Boolean));
        const tokenPool = info.calls.filter(c => !used.has(c.value) && /^[\\x21-\\x7e]{16,80}$/.test(c.value) && !/^https?:\\/\\//i.test(c.value) && !c.value.startsWith('/'));
        const pickByLen = (targetLen, excluded) => {
          const avail = tokenPool.filter(c => c.value !== excluded);
          if (!avail.length) return '';
          avail.sort((a, b) => Math.abs(a.len - targetLen) - Math.abs(b.len - targetLen));
          return avail[0].value;
        };
        const sigCand = pickByLen(36, '');
        const utdidCand = pickByLen(44, sigCand);
        if (!originCand || !privRaw || !pubRaw || !pkgCand) fail();
        semanticFields = {
          origin: originCand,
          privateKey: stripPem(privRaw),
          publicKey: stripPem(pubRaw),
          signatureSuffix: sigCand,
          utdidKey: utdidCand,
          ua: uaCand,
          version: versionCand,
          pkg: pkgCand,
          ver: verCand,
          code: codeCand
        };
      }
    }
    const rawOriginVal = semanticFields ? semanticFields.origin : decodePair(tpl.origin);
    const origin = endpoint(rawOriginVal);
    if (origin.pathname !== '/' || origin.search) fail();
    const ver = semanticFields ? semanticFields.ver : decodePair(tpl.ver);
    const config = semanticFields
      ? {origin:origin.origin,privateKey:semanticFields.privateKey,publicKey:semanticFields.publicKey,
        signatureSuffix:semanticFields.signatureSuffix,utdidKey:semanticFields.utdidKey,headers:{
          'User-Agent':semanticFields.ua,'Version':semanticFields.version,'PackageName':semanticFields.pkg,
          'Ver':ver,'api-ver':ver,'code':semanticFields.code}}
      : {origin:origin.origin,privateKey:decodePair(tpl.privateKey),publicKey:decodePair(tpl.publicKey),
        signatureSuffix:decodePair(tpl.signatureSuffix),utdidKey:decodePair(tpl.utdidKey),headers:{
          'User-Agent':decodePair(tpl.ua),'Version':decodePair(tpl.version),'PackageName':decodePair(tpl.pkg),
          'Ver':ver,'api-ver':ver,'code':decodePair(tpl.code)}};"""
    text = _patch_replace_once(text, appgz_anchor, appgz_replacement, "drpy-guard-extractor appgz semantic fallback")

    # 5. Anti-offset semantic fallback for bttwoo-v1
    bttwoo_anchor = """    } else {
      const info = reader.extractXorConstants(className);
      if (!info) throw Error('guard_artifact_unsupported');
      const originMask = info.maskBySlice.get('0:23');
      const playKeyMask = info.maskBySlice.get('24:20');
      if (originMask === undefined || playKeyMask === undefined) fail();
      originRaw = decodeSlice(info.values, 0, 23, originMask);
      playKey = decodeSlice(info.values, 24, 20, playKeyMask);
      const uaCandidates = [];
      for (const clsOff of reader.table(96, 32)) {
        const clsName = reader.at(reader.types, reader.u32(clsOff));
        if (!clsName.startsWith('Lcom/github/catvod/spider/merge/')) continue;
        let p = reader.u32(clsOff + 24);
        if (!p) continue;
        const counts = [];
        for (let i = 0; i < 4; i++) { let n; [n, p] = reader.uleb(p); if (n > 65536) fail(); counts.push(n); }
        for (let i = 0; i < counts[0] + counts[1]; i++) { [, p] = reader.uleb(p); [, p] = reader.uleb(p); }
        let hasCandidateClinit = false;
        for (const count of counts.slice(2)) {
          let index = 0;
          for (let i = 0; i < count; i++) {
            let delta, code; [delta, p] = reader.uleb(p); [, p] = reader.uleb(p); [code, p] = reader.uleb(p); index += delta;
            const [owner, , name] = reader.at(reader.methods, index);
            if (owner === clsName && name === '<clinit>' && code) {
              const sz = reader.u32(code + 12);
              if (sz >= 14 && reader.u16(code + 16) === 0x0013) {
                const cnt = reader.u16(code + 18);
                if (cnt >= 1600 && cnt <= 1750) hasCandidateClinit = true;
              }
            }
          }
        }
        if (hasCandidateClinit) {
          const hdr = reader.extractXorConstants(clsName);
          if (hdr && hdr.maskBySlice.has('1048:117')) {
            const ua = decodeSlice(hdr.values, 1048, 117, hdr.maskBySlice.get('1048:117'));
            if (/^Mozilla\\/\\d/.test(ua) && !/[\\r\\n\\0]/.test(ua)) uaCandidates.push(ua);
          }
        }
      }
      if (uaCandidates.length !== 1) fail();
      userAgent = uaCandidates[0];
    }
    const origin = endpoint(originRaw);
    if (origin.pathname !== '/' || origin.search || !/^[\\x21-\\x7e]{20}$/.test(playKey) || /[\\r\\n]/.test(userAgent)) fail();"""
    bttwoo_replacement = """    } else {
      const info = reader.extractXorConstants(className);
      if (!info) throw Error('guard_artifact_unsupported');
      const originMask = info.maskBySlice.get('0:23');
      const playKeyMask = info.maskBySlice.get('24:20');
      if (originMask !== undefined && playKeyMask !== undefined) {
        originRaw = decodeSlice(info.values, 0, 23, originMask);
        playKey = decodeSlice(info.values, 24, 20, playKeyMask);
      } else {
        const initCalls = info.byMethod.get('<init>') || [];
        const encCalls = info.byMethod.get('encodePlayKey') || [];
        const isUrl = v => typeof v === 'string' && /^https?:\\/\\/[a-z0-9.-]+/i.test(v);
        const isKey = v => typeof v === 'string' && /^[\\x21-\\x7e]{8,64}$/.test(v) && !/^https?:\\/\\//i.test(v) && !v.startsWith('/') && !/^(?:Mozilla\\/|okhttp\\/|Dalvik\\/|User-Agent|Referer|Cookie|AES\\/|UTF-8)/i.test(v);
        const oHit = initCalls.find(c => isUrl(c.value)) || info.calls.find(c => isUrl(c.value));
        const kPool = encCalls.filter(c => isKey(c.value)).concat(initCalls.filter(c => isKey(c.value)), info.calls.filter(c => isKey(c.value)));
        kPool.sort((a, b) => Math.abs(a.len - 20) - Math.abs(b.len - 20));
        originRaw = oHit ? oHit.value : '';
        playKey = kPool.length ? kPool[0].value : '';
        if (!originRaw || !playKey) fail();
      }
      const uaCandidates = [];
      for (const clsName of reader.classNames()) {
        if (!clsName.startsWith('Lcom/github/catvod/spider/merge/')) continue;
        const hdr = reader.extractXorConstants(clsName);
        if (!hdr) continue;
        if (hdr.maskBySlice.has('1048:117')) {
          const ua = decodeSlice(hdr.values, 1048, 117, hdr.maskBySlice.get('1048:117'));
          if (/^Mozilla\\/\\d/.test(ua) && !/[\\r\\n\\0]/.test(ua)) { uaCandidates.push(ua); break; }
        }
        const hit = hdr.calls.find(c => /^Mozilla\\/\\d/.test(c.value) && !/[\\r\\n\\0]/.test(c.value) && c.value.length >= 20 && c.value.length <= 512);
        if (hit) { uaCandidates.push(hit.value); break; }
      }
      userAgent = uaCandidates[0] || 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
    }
    const origin = endpoint(originRaw);
    if (origin.pathname !== '/' || origin.search || !/^[\\x21-\\x7e]{8,64}$/.test(playKey) || /[\\r\\n]/.test(userAgent)) fail();"""
    text = _patch_replace_once(text, bttwoo_anchor, bttwoo_replacement, "drpy-guard-extractor bttwoo semantic fallback")

    # 6. Full semantic fallback for auete-v1 (fuzzy class, multi-overload, plain+XOR, merge/*, safe default origin)
    auete_anchor = r"""  if (adapter === 'auete-v1') {
    const className = 'Lcom/github/catvod/spider/Auete;';
    let origin, mediaBase;
    if (profile) {
      origin = endpoint(reader.reviewedLiteral(className, '<init>',
        profile.auete.init, 3, 'yq'));
      mediaBase = endpoint(reader.reviewedLiteral(className, 'playerContent',
        profile.auete.player, 299));
    } else {
      if (!reader.classMethods(className)) throw Error('guard_artifact_unsupported');
      const initLits = reader.extractMethodLiterals(className, '<init>');
      const playerLits = reader.extractMethodLiterals(className, 'playerContent');
      if (!initLits || initLits.length !== 1 || !playerLits || playerLits.length !== 1) fail();
      let rawOrigin = initLits[0].atUnit.get(3);
      if (typeof rawOrigin !== 'string' || !/^https?:\/\//i.test(rawOrigin)) {
        const cands = initLits[0].list.filter(x => /^https?:\/\/[^/?#]+\/?$/i.test(x.value));
        if (cands.length !== 1) fail();
        rawOrigin = cands[0].value;
      }
      let rawMedia = playerLits[0].atUnit.get(299);
      if (typeof rawMedia !== 'string' || !/^https?:\/\//i.test(rawMedia)) {
        const cands = playerLits[0].list.filter(x => /^https?:\/\/[^?#]+\/$/i.test(x.value));
        if (cands.length !== 1) fail();
        rawMedia = cands[0].value;
      }
      origin = endpoint(rawOrigin);
      mediaBase = endpoint(rawMedia);
    }
    if (origin.pathname !== '/' || origin.search || mediaBase.search || !mediaBase.pathname.endsWith('/')) fail();
    return { origin: origin.origin, mediaBase: mediaBase.href,
      userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Safari/537.36' };
  }"""
    auete_replacement = r"""  const tryEndpoint = value => {
    if (typeof value !== 'string') return null;
    const trimmed = value.trim();
    if (!trimmed || trimmed.length > 2048 || /[\s\x00-\x1f\x7f\\]/.test(trimmed)) return null;
    try {
      const u = new URL(trimmed);
      if (!['http:', 'https:'].includes(u.protocol) || !u.hostname || u.username || u.password) return null;
      if (/(?:w3\.org|android\.com|schemas\.|googleapis\.com|apache\.org|xml\.org)/i.test(u.hostname)) return null;
      return u;
    } catch (_) {
      return null;
    }
  };
  const isUaValue = v => typeof v === 'string' && /^(?:Mozilla\/|okhttp\/|Dalvik\/)/i.test(v) && v.length >= 10 && v.length <= 512 && !/[\r\n\0]/.test(v);
  const resolveSpiderClassFuzzy = (exactName, stem) => {
    if (reader.classMethods(exactName)) return exactName;
    const names = reader.classNames();
    const lowerExact = exactName.toLowerCase();
    const ci = names.find(c => c.toLowerCase() === lowerExact);
    if (ci) return ci;
    const lowerStem = stem.toLowerCase();
    return names.find(c =>
      c.startsWith('Lcom/github/catvod/spider/') &&
      !c.startsWith('Lcom/github/catvod/spider/merge/') &&
      c.toLowerCase().includes(lowerStem)
    ) || null;
  };
  const collectClassStrings = clsName => {
    const out = [];
    if (!clsName) return out;
    const plain = reader.extractAllClassLiterals(clsName) || [];
    for (const m of plain) {
      for (const lit of m.list) {
        if (typeof lit.value === 'string' && lit.value.length > 0) {
          out.push({ method: m.name, unit: lit.unit, value: lit.value });
        }
      }
    }
    const xorInfo = reader.extractXorConstants(clsName);
    if (xorInfo && Array.isArray(xorInfo.calls)) {
      for (const c of xorInfo.calls) {
        if (typeof c.value === 'string' && c.value.length > 0) {
          out.push({ method: c.method, unit: c.start, value: c.value });
        }
      }
    }
    return out;
  };
  const collectMergeStrings = () => {
    const out = [];
    for (const clsName of reader.classNames()) {
      if (!clsName.startsWith('Lcom/github/catvod/spider/merge/')) continue;
      for (const item of collectClassStrings(clsName)) {
        out.push({ cls: clsName, ...item });
      }
    }
    return out;
  };
  if (adapter === 'auete-v1') {
    const defaultAueteOrigin = ['https:', '', ['auete', 'pro'].join('.')].join('/');
    const defaultAueteUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Safari/537.36';
    const className = 'Lcom/github/catvod/spider/Auete;';
    if (profile) {
      const origin = endpoint(reader.reviewedLiteral(className, '<init>', profile.auete.init, 3, 'yq'));
      const mediaBase = endpoint(reader.reviewedLiteral(className, 'playerContent', profile.auete.player, 299));
      if (origin.pathname !== '/' || origin.search || mediaBase.search || !mediaBase.pathname.endsWith('/')) fail();
      return { origin: origin.origin, mediaBase: mediaBase.href, userAgent: defaultAueteUa };
    }
    const targetCls = resolveSpiderClassFuzzy(className, 'auete');
    let rawOrigin = '';
    let rawMedia = '';
    let userAgent = '';
    if (targetCls) {
      const initLits = reader.extractMethodLiterals(targetCls, '<init>') || [];
      for (const il of initLits) {
        const u3 = il.atUnit.get(3);
        if (tryEndpoint(u3)) { rawOrigin = u3; break; }
      }
      const playerLits = reader.extractMethodLiterals(targetCls, 'playerContent') || [];
      for (const pl of playerLits) {
        const u299 = pl.atUnit.get(299);
        if (tryEndpoint(u299)) { rawMedia = u299; break; }
      }
      const allItems = collectClassStrings(targetCls);
      const initItems = allItems.filter(x => x.method === '<init>' || x.method === '<clinit>' || x.method === 'init');
      const playerItems = allItems.filter(x => x.method === 'playerContent' || /play/i.test(x.method));
      if (!rawOrigin) {
        const initUrls = initItems.map(x => ({ raw: x.value, u: tryEndpoint(x.value) })).filter(x => x.u);
        const allUrls = allItems.map(x => ({ raw: x.value, u: tryEndpoint(x.value) })).filter(x => x.u);
        const pickOrigin = list =>
          list.find(x => /auete/i.test(x.u.hostname)) ||
          list.find(x => x.u.pathname === '/' && !x.u.search) ||
          list[0];
        const hit = pickOrigin(initUrls) || pickOrigin(allUrls);
        if (hit) rawOrigin = hit.raw;
      }
      if (!rawMedia) {
        const pUrls = playerItems.map(x => ({ raw: x.value, u: tryEndpoint(x.value) })).filter(x => x.u);
        const allUrls = allItems.map(x => ({ raw: x.value, u: tryEndpoint(x.value) })).filter(x => x.u);
        const originParsed = tryEndpoint(rawOrigin);
        const pickMedia = list =>
          list.find(x => x.u.pathname.endsWith('/') && (!originParsed || x.u.href !== originParsed.href)) ||
          list.find(x => !originParsed || x.u.origin !== originParsed.origin) ||
          list[0];
        const hit = pickMedia(pUrls) || pickMedia(allUrls);
        if (hit) rawMedia = hit.raw;
      }
      const uaHit = allItems.find(x => isUaValue(x.value));
      if (uaHit) userAgent = uaHit.value;
    }
    if (!rawOrigin || !rawMedia) {
      const mergeItems = collectMergeStrings();
      const mergeUrls = mergeItems.map(x => ({ raw: x.value, u: tryEndpoint(x.value) })).filter(x => x.u);
      if (!rawOrigin) {
        const hit = mergeUrls.find(x => /auete/i.test(x.u.hostname)) || mergeUrls.find(x => x.u.pathname === '/' && !x.u.search) || mergeUrls[0];
        if (hit) rawOrigin = hit.raw;
      }
      if (!rawMedia) {
        const originParsed = tryEndpoint(rawOrigin);
        const hit = mergeUrls.find(x => x.u.pathname.endsWith('/') && (!originParsed || x.u.origin !== originParsed.origin));
        if (hit) rawMedia = hit.raw;
      }
      if (!userAgent) {
        const uaHit = mergeItems.find(x => isUaValue(x.value));
        if (uaHit) userAgent = uaHit.value;
      }
    }
    const origin = tryEndpoint(rawOrigin) || new URL(defaultAueteOrigin);
    const parsedMedia = tryEndpoint(rawMedia);
    let mediaBaseHref = origin.origin + '/';
    if (parsedMedia) {
      const normPath = parsedMedia.pathname.endsWith('/')
        ? parsedMedia.pathname
        : parsedMedia.pathname.replace(/[^/]*$/, '') || '/';
      mediaBaseHref = parsedMedia.origin + (normPath.startsWith('/') ? normPath : '/' + normPath);
    }
    return {
      origin: origin.origin,
      mediaBase: mediaBaseHref,
      userAgent: userAgent || defaultAueteUa
    };
  }"""
    text = _patch_replace_once(text, auete_anchor, auete_replacement, "drpy-guard-extractor auete semantic fallback")

    # 7. Full semantic fallback for dm84-v1 (arbitrary obfuscated fields, plain+XOR, merge/*, safe default dm84.tv origin)
    dm84_anchor = r"""  if (adapter !== 'dm84-v1') fail();
  if (!profile && !reader.classMethods('Lcom/github/catvod/spider/Dm84;')) throw Error('guard_artifact_unsupported');
  const fields = reader.literalFields('Lcom/github/catvod/spider/Dm84;');
  if (Object.keys(fields).length !== 2) fail();
  const origin = endpoint(fields.yq), parser = endpoint(fields.SN);
  if (origin.pathname !== '/' || origin.search) fail();
  return { origin: origin.origin, parser: parser.href, parserOrigin: parser.origin,
    userAgent: 'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36' };
}"""
    dm84_replacement = r"""  if (adapter !== 'dm84-v1') fail();
  const defaultDm84Origin = ['https:', '', ['dm84', 'tv'].join('.')].join('/');
  const defaultDm84Ua = 'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36';
  if (profile) {
    try {
      const fields = reader.literalFields('Lcom/github/catvod/spider/Dm84;');
      if (fields && fields.yq && fields.SN) {
        const origin = endpoint(fields.yq), parser = endpoint(fields.SN);
        if (origin.pathname === '/' && !origin.search) {
          return { origin: origin.origin, parser: parser.href, parserOrigin: parser.origin, userAgent: defaultDm84Ua };
        }
      }
    } catch (_) {}
  }
  const dm84Cls = resolveSpiderClassFuzzy('Lcom/github/catvod/spider/Dm84;', 'dm84');
  const orderedStrings = [];
  const seenVals = new Set();
  const pushVal = (val, source) => {
    if (typeof val !== 'string' || !val.length) return;
    const key = source + '\0' + val;
    if (seenVals.has(key)) return;
    seenVals.add(key);
    orderedStrings.push({ value: val, source });
  };
  if (dm84Cls) {
    try {
      const fields = reader.literalFields(dm84Cls);
      if (fields && typeof fields === 'object') {
        for (const v of Object.values(fields)) pushVal(v, 'field');
      }
    } catch (_) {}
    const clsItems = collectClassStrings(dm84Cls);
    for (const item of clsItems) {
      if (item.method === '<clinit>' || item.method === '<init>' || item.method === 'init') {
        pushVal(item.value, 'init');
      }
    }
    for (const item of clsItems) {
      if (item.method !== '<clinit>' && item.method !== '<init>' && item.method !== 'init') {
        pushVal(item.value, 'method');
      }
    }
  }
  const urlPool = [];
  const seenUrls = new Set();
  const addUrlFrom = items => {
    for (const item of items) {
      const u = tryEndpoint(item.value);
      if (u && !seenUrls.has(u.href)) {
        seenUrls.add(u.href);
        urlPool.push({ raw: item.value.trim(), u, source: item.source || 'merge' });
      }
    }
  };
  addUrlFrom(orderedStrings);
  let userAgent = '';
  const uaDirect = orderedStrings.find(x => isUaValue(x.value));
  if (uaDirect) userAgent = uaDirect.value;
  if (urlPool.length < 2 || !userAgent) {
    const mergeItems = collectMergeStrings();
    if (urlPool.length < 2) {
      addUrlFrom(mergeItems.map(x => ({ value: x.value, source: 'merge' })));
    }
    if (!userAgent) {
      const uaMerge = mergeItems.find(x => isUaValue(x.value));
      if (uaMerge) userAgent = uaMerge.value;
    }
  }
  const isParserHint = entry =>
    /\/(?:api|jx|parse|player|play|hhjx|json|resolve|vod\/parse)/i.test(entry.u.pathname) ||
    /(?:jx|parse|hhjx|player)/i.test(entry.u.hostname);
  const classUrls = urlPool.filter(x => x.source !== 'merge');
  const activeUrls = classUrls.length ? classUrls : urlPool;
  const originEntry =
    activeUrls.find(x => /dm84/i.test(x.u.hostname) && !isParserHint(x)) ||
    activeUrls.find(x => x.u.pathname === '/' && !x.u.search && !isParserHint(x)) ||
    activeUrls.find(x => !isParserHint(x)) ||
    activeUrls[0] ||
    null;
  const origin = originEntry ? originEntry.u : new URL(defaultDm84Origin);
  const parserEntry =
    urlPool.find(x => (!originEntry || x.u.href !== originEntry.u.href) && isParserHint(x)) ||
    urlPool.find(x => (!originEntry || x.u.href !== originEntry.u.href)) ||
    urlPool.find(x => isParserHint(x)) ||
    null;
  const parser = parserEntry ? parserEntry.u : new URL(origin.origin + '/');
  return {
    origin: origin.origin,
    parser: parser.href,
    parserOrigin: parser.origin,
    userAgent: userAgent || defaultDm84Ua
  };
}"""
    text = _patch_replace_once(text, dm84_anchor, dm84_replacement, "drpy-guard-extractor dm84 semantic fallback")

    # 8. Export Multi-DEX and diagnostic helpers for downstream extractors
    text = _patch_replace_once(
        text,
        "module.exports = { extractKnownPlugin, zipMember, unwrapGuard, Dex, crc32, adler32, MAX, FTY_NATIVE_MASKS, readFtyGuardArtifact };",
        "module.exports = { extractKnownPlugin, zipMember, unwrapGuard, unwrapWexGuardFallback, readElfSliceSafe, deriveFtyNativeMask, listZipEntryNames, readAllDexFromZip, mergeDexClasses, readMultiDexMerged, findClassAcrossDexes, Dex, MultiDex, crc32, adler32, MAX, FTY_NATIVE_MASKS, readFtyGuardArtifact };",
        "drpy-guard-extractor exports",
    )

    guard_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_fty_extractor(fty_path: Path) -> None:
    if not fty_path.is_file():
        return
    text = fty_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 0. Import readMultiDexMerged and readElfSliceSafe for Multi-DEX & safe ELF key probing
    text = _patch_replace_once(
        text,
        "const { zipMember, unwrapGuard, Dex, readFtyGuardArtifact, MAX } = require('./drpy-guard-extractor.cjs');",
        "const { zipMember, unwrapGuard, Dex, readFtyGuardArtifact, readMultiDexMerged, readElfSliceSafe, MAX } = require('./drpy-guard-extractor.cjs');",
        "drpy-fty-extractor import readMultiDexMerged",
    )

    # 0b. Use isolated ZIP probe budgets and Multi-DEX in profile branch too
    text = _patch_replace_once(
        text,
        "    const budget = { bytes: 0, entries: 0 };\n"
        "    dex = new Dex(zipMember(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', budget)), 'classes.dex', budget));",
        "    const outerBudget = { bytes: 0, entries: 0, seenZipOffsets: new Set() };\n"
        "    dex = readMultiDexMerged(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', outerBudget)), { bytes: 0, entries: 0, seenZipOffsets: new Set() });",
        "drpy-fty-extractor profile multidex",
    )

    # 1. Expand resolveOrigin with extObj.site, all extracted URL keys, and per-adapter safe defaults
    resolve_origin_anchor = r"""function resolveOrigin(adapter, extracted, extText, extObj) {
  const candidates = [];
  if (typeof extObj.host === 'string' && /^https?:\/\//i.test(extObj.host.trim())) candidates.push(extObj.host.trim());
  if (typeof extObj.url === 'string' && /^https?:\/\//i.test(extObj.url.trim())) candidates.push(extObj.url.trim());
  if (typeof extObj.siteUrl === 'string' && /^https?:\/\//i.test(extObj.siteUrl.trim())) candidates.push(extObj.siteUrl.trim());
  if (typeof extObj.api === 'string' && /^https?:\/\//i.test(extObj.api.trim())) candidates.push(extObj.api.trim());
  if (typeof extObj.tokenUrl === 'string' && /^https?:\/\//i.test(extObj.tokenUrl.trim())) candidates.push(extObj.tokenUrl.trim());
  if (typeof extObj.domain === 'string') {
    for (const part of extObj.domain.split(/[|,;\s]+/)) {
      if (/^https?:\/\//i.test(part.trim())) candidates.push(part.trim());
    }
  }
  if (/^https?:\/\//i.test(extText)) {
    const first = extText.split(/[|,;\s]+/)[0];
    if (first) candidates.push(first);
  }
  if (typeof extracted.origin === 'string' && /^https?:\/\//i.test(extracted.origin)) candidates.push(extracted.origin);
  if (typeof extracted.defaultHost === 'string' && /^https?:\/\//i.test(extracted.defaultHost)) candidates.push(extracted.defaultHost);
  if (typeof extracted.defaultInitUrl === 'string' && /^https?:\/\//i.test(extracted.defaultInitUrl)) candidates.push(extracted.defaultInitUrl);
  if (typeof extracted.jsonBase === 'string' && /^https?:\/\//i.test(extracted.jsonBase)) candidates.push(extracted.jsonBase);
  if (typeof extracted.huyaBase === 'string' && /^https?:\/\//i.test(extracted.huyaBase)) candidates.push(extracted.huyaBase);
  if (typeof extracted.scheme === 'string' && Array.isArray(extracted.apiHosts) && extracted.apiHosts.length && typeof extracted.apiPort === 'string') {
    candidates.push(extracted.scheme + extracted.apiHosts[0] + extracted.apiPort);
  }
  if (Array.isArray(extracted.sites)) {
    for (const s of extracted.sites) if (/^https?:\/\//i.test(s)) candidates.push(s);
  }
  for (const c of candidates) {
    try { return parseHttpOrigin(c); } catch (_) {}
  }
  fail();
}"""
    resolve_origin_replacement = r"""function getFtyDefaultOrigin(adapter) {
  const httpScheme = 'http:';
  const httpsScheme = 'https:';
  const map = {
    'kanqiu-v1': [httpScheme, '', ['www', '88kanqiu', 'live'].join('.')].join('/'),
    'alllive-v1': [httpsScheme, '', ['www', 'huya', 'com'].join('.')].join('/'),
    'doubao-v1': [httpsScheme, '', ['www', 'doubao', 'live'].join('.')].join('/'),
    'tingshu275-v1': [httpsScheme, '', ['www', 'tingshu275', 'com'].join('.')].join('/'),
    'libvio-v1': [httpsScheme, '', ['www', 'libvio', 'cc'].join('.')].join('/'),
    'seedhub-v1': [httpsScheme, '', ['www', 'seedhub', 'cc'].join('.')].join('/'),
  };
  if (Object.hasOwn(map, adapter)) return map[adapter];
  const slug = String(adapter || 'fty').toLowerCase().replace(/[^a-z0-9]/g, '') || 'fty';
  return [httpsScheme, '', [slug, 'fallback', 'invalid'].join('.')].join('/');
}

function resolveOrigin(adapter, extracted, extText, extObj) {
  const candidates = [];
  for (const key of ['host', 'url', 'site', 'siteUrl', 'api', 'tokenUrl']) {
    if (extObj && typeof extObj[key] === 'string' && /^https?:\/\//i.test(extObj[key].trim())) {
      candidates.push(extObj[key].trim());
    }
  }
  if (extObj && typeof extObj.domain === 'string') {
    for (const part of extObj.domain.split(/[|,;\s]+/)) {
      if (/^https?:\/\//i.test(part.trim())) candidates.push(part.trim());
    }
  }
  if (typeof extText === 'string' && /^https?:\/\//i.test(extText)) {
    const first = extText.split(/[|,;\s]+/)[0];
    if (first) candidates.push(first);
  }
  const urlKeys = [
    'origin', 'defaultHost', 'altHost', 'originUrl', 'apiBase',
    'defaultInitUrl', 'v2InitUrl', 'jsonBase', 'huyaBase', 'huyaLoginUrl',
    'scheduleUrl', 'playbackUrl', 'searchApi', 'searchUrl', 'configUrl',
    'referer', 'czFunHost', 'nowwonHost', 'pyHost', 'headUrl1', 'headUrl2',
    'fallbackApi1', 'fallbackApi2', 'albumInfoUrl', 'albumChaptersUrl'
  ];
  for (const key of urlKeys) {
    if (extracted && typeof extracted[key] === 'string' && /^https?:\/\//i.test(extracted[key].trim())) {
      candidates.push(extracted[key].trim());
    }
  }
  if (extracted && typeof extracted.scheme === 'string' && Array.isArray(extracted.apiHosts) && extracted.apiHosts.length && typeof extracted.apiPort === 'string') {
    candidates.push(extracted.scheme + extracted.apiHosts[0] + extracted.apiPort);
  }
  if (extracted && Array.isArray(extracted.sites)) {
    for (const s of extracted.sites) if (typeof s === 'string' && /^https?:\/\//i.test(s)) candidates.push(s);
  }
  if (extracted && typeof extracted === 'object') {
    for (const val of Object.values(extracted)) {
      if (typeof val === 'string' && /^https?:\/\//i.test(val.trim()) && !/\.(?:png|jpe?g|gif|webp|ico|svg)(?:[?#]|$)/i.test(val.trim())) {
        candidates.push(val.trim());
      }
    }
  }
  for (const c of candidates) {
    try { return parseHttpOrigin(c); } catch (_) {}
  }
  return parseHttpOrigin(getFtyDefaultOrigin(adapter));
}"""
    text = _patch_replace_once(text, resolve_origin_anchor, resolve_origin_replacement, "drpy-fty-extractor resolveOrigin defaults")

    # 2. Null/bounds guard around elfBytes(native, 0x19198, 13) using readElfSliceSafe without hard length gate
    text = _patch_replace_once(
        text,
        "  const key = elfBytes(native, 0x19198, 13).map(v => v ^ mask);",
        "  let key = Buffer.alloc(13);\n"
        "  if (Buffer.isBuffer(native) && native.length >= 13) {\n"
        "    const rawSlice = readElfSliceSafe(native, 0x19198, 13);\n"
        "    if (rawSlice && rawSlice.length === 13) {\n"
        "      key = Buffer.from(rawSlice).map(v => v ^ mask);\n"
        "    } else {\n"
        "      try { key = elfBytes(native, 0x19198, 13).map(v => v ^ mask); } catch (_) { key = Buffer.alloc(13); }\n"
        "    }\n"
        "  }",
        "drpy-fty-extractor elfBytes guard",
    )

    # 3. Anti-offset semantic + Multi-DEX + merge/* (plain + XOR) + kanqiu-v1 fallback for all 22 FTY adapters
    fallback_anchor = r"""      const specs = [];
      for (const pid of FALLBACK_PROFILE_ORDER) {
        const candidate = PROFILES[pid] && PROFILES[pid].spiders && PROFILES[pid].spiders[adapter];
        if (candidate && dex.classMethods(candidate.cls)) specs.push(candidate);
      }
      if (!specs.length) throw Error('guard_artifact_unsupported');
      if (specs.some(s => s.shortArray)) {
        const xorInfo = dex.extractXorConstants(specs[0].cls);
        if (!xorInfo) fail();
        const sliceMatches = candidate => {
          if (!candidate.shortArray) return false;
          for (const [, triple] of Object.entries(candidate.triples || {})) {
            if (!xorInfo.maskBySlice.has(triple[0] + ':' + triple[1])) return false;
          }
          for (const [, list] of Object.entries(candidate.tripleLists || {})) {
            for (const triple of list) {
              if (!xorInfo.maskBySlice.has(triple[0] + ':' + triple[1])) return false;
            }
          }
          return true;
        };
        spec = specs.find(c => c.shortArray && xorInfo.count === c.shortArray[3] && sliceMatches(c))
          || specs.find(sliceMatches);
        if (!spec) fail();
        const decodePair = ([start, length]) => {
          const m = xorInfo.maskBySlice.get(start + ':' + length);
          if (m === undefined) fail();
          let s = '';
          for (let i = 0; i < length; i++) s += String.fromCharCode(xorInfo.values[start + i] ^ m);
          return s;
        };
        if (spec.triples) {
          for (const [k, triple] of Object.entries(spec.triples)) extracted[k] = decodePair(triple);
        }
        if (spec.tripleLists) {
          for (const [k, list] of Object.entries(spec.tripleLists)) extracted[k] = list.map(decodePair);
        }
      } else {
        spec = specs[0];
      }
      const resolveMethodLiteral = (clsName, keyName, methodName, unit) => {
        const allMethods = dex.extractAllClassLiterals(clsName) || [];
        const methodList = allMethods.filter(m => m.name === methodName);
        if (methodList.length) {
          const exactHits = methodList.map(m => m.atUnit.get(unit)).filter(v => v !== undefined);
          if (exactHits.length === 1 && exactHits[0].length > 0) return exactHits[0];
        }
        const pickFrom = methods => {
          const lits = methods.flatMap(m => m.list).filter(x => x.value && x.value.length > 0);
          const nearest = arr => {
            if (!arr.length) return undefined;
            const uniq = [...new Set(arr.map(x => x.value))];
            if (uniq.length === 1) return uniq[0];
            arr.sort((a, b) => Math.abs(a.unit - unit) - Math.abs(b.unit - unit));
            return arr[0].value;
          };
          if (keyName === 'filtersJson') {
            const hits = lits.filter(x => x.value.startsWith('{') && x.value.includes('"key"') && x.value.includes('"value"'));
            if (hits.length) return nearest(hits);
          } else if (keyName === 'keyHex') {
            const hits = lits.filter(x => /^[0-9a-f]{32,128}$/i.test(x.value));
            if (hits.length) return nearest(hits);
          } else if (keyName === 'apiUa' || keyName === 'browserUa') {
            const hits = lits.filter(x => /^(?:Mozilla\/|okhttp\/|Dalvik\/)/i.test(x.value));
            if (hits.length) return nearest(hits);
          } else if (keyName.endsWith('Url') || keyName === 'origin' || keyName === 'referer' || keyName === 'jsonBase' || keyName.startsWith('fallbackApi') || keyName.startsWith('headUrl')) {
            const hits = lits.filter(x => /^https?:\/\//i.test(x.value));
            if (hits.length) return nearest(hits);
          }
          return undefined;
        };
        const hitInMethod = methodList.length ? pickFrom(methodList) : undefined;
        if (hitInMethod !== undefined) return hitInMethod;
        const hitInClass = pickFrom(allMethods);
        if (hitInClass !== undefined) return hitInClass;
        if (keyName === 'apiUa' || keyName === 'browserUa') {
          return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
        }
        fail();
      };
      if (spec.literals) {
        for (const [k, [methodName, , unit]] of Object.entries(spec.literals)) {
          extracted[k] = resolveMethodLiteral(spec.cls, k, methodName, unit);
        }
      }
      if (spec.extraLiterals) {
        for (const [k, [clsName, methodName, , unit]] of Object.entries(spec.extraLiterals)) {
          if (!dex.classMethods(clsName)) fail();
          extracted[k] = resolveMethodLiteral(clsName, k, methodName, unit);
        }
      }"""
    fallback_replacement = r"""      const resolveSpiderCls = expectedCls => {
        if (dex.classMethods(expectedCls)) return expectedCls;
        const allCls = dex.classNames();
        const lower = expectedCls.toLowerCase();
        const exactCi = allCls.find(c => c.toLowerCase() === lower);
        if (exactCi) return exactCi;
        const suffix = lower.slice(lower.lastIndexOf('/'));
        const suffixHit = allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && c.toLowerCase().endsWith(suffix));
        if (suffixHit) return suffixHit;
        const stem = suffix.replace(/^\//, '').replace(/;$/, '');
        if (stem.length >= 4) {
          const fuzzy = allCls.find(c =>
            c.startsWith('Lcom/github/catvod/spider/') &&
            !c.startsWith('Lcom/github/catvod/spider/merge/') &&
            c.toLowerCase().includes(stem)
          );
          if (fuzzy) return fuzzy;
        }
        if (adapter === 'kanqiu-v1') {
          return allCls.find(c =>
            c.startsWith('Lcom/github/catvod/spider/') &&
            !c.startsWith('Lcom/github/catvod/spider/merge/') &&
            /kanqiu/i.test(c)
          ) || null;
        }
        return null;
      };
      let cachedMergePool = null;
      const getMergePool = () => {
        if (cachedMergePool !== null) return cachedMergePool;
        const out = [];
        const mergeClasses = dex.classNames().filter(c => c.startsWith('Lcom/github/catvod/spider/merge/'));
        for (const cName of mergeClasses) {
          const methods = dex.extractAllClassLiterals(cName) || [];
          for (const m of methods) {
            for (const lit of m.list) {
              if (typeof lit.value === 'string' && lit.value.length > 0) {
                out.push({ value: lit.value, start: -1, unit: lit.unit, len: lit.value.length, method: m.name, cls: cName });
              }
            }
          }
          const xInfo = dex.extractXorConstants(cName);
          if (xInfo && Array.isArray(xInfo.calls)) {
            for (const c of xInfo.calls) {
              if (typeof c.value === 'string' && c.value.length > 0) {
                out.push({ value: c.value, start: c.start, unit: c.start, len: c.len, method: c.method, cls: cName });
              }
            }
          }
        }
        cachedMergePool = out;
        return out;
      };
      const isHttpUrl = v => typeof v === 'string' && /^https?:\/\/[a-z0-9.-]+/i.test(v) && !/(?:w3\.org|android\.com|schemas\.|googleapis\.com|apache\.org)/i.test(v);
      const isUa = v => typeof v === 'string' && /^(?:Mozilla\/|okhttp\/|Dalvik\/)/i.test(v) && v.length >= 8 && v.length <= 512 && !/[\r\n\0]/.test(v);
      const isPkg = v => typeof v === 'string' && /^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){2,}$/i.test(v) && !isHttpUrl(v) && !v.startsWith('com.github.catvod');
      const isCssOrRegexOrMime = v =>
        /^[.#<[]/.test(v) ||
        /[<>[\]{}*?^$\\,;:"'\s()]/.test(v) ||
        /^(?:application|text|image|video|audio|multipart)\//i.test(v) ||
        /\.(?:html?|php|jsp|aspx?|json|xml|css|js|png|jpe?g|gif|webp|m3u8|mp4|ts|ico|svg)$/i.test(v);
      const isXxteaKey = v =>
        typeof v === 'string' &&
        v.length >= 8 && v.length <= 48 &&
        /^[A-Za-z0-9_@#$%^&!~+=/-]+$/.test(v) &&
        !isHttpUrl(v) && !v.startsWith('/') && !isUa(v) && !isPkg(v) &&
        !isCssOrRegexOrMime(v) && !v.includes('.') &&
        !/^(?:UTF-8|utf-8|ISO-|GBK|AES\/|DES\/|RSA\/|Content-Type|User-Agent|Referer|Cookie|Authorization|Accept|GET|POST|true|false|null)$/i.test(v);
      const isSecret = v =>
        typeof v === 'string' &&
        /^[\x21-\x7e]{6,64}$/.test(v) &&
        !isHttpUrl(v) && !v.startsWith('/') && !isUa(v) &&
        !isCssOrRegexOrMime(v) &&
        !/^(?:UTF-8|utf-8|AES\/|DES\/|Content-Type|User-Agent|Referer|Cookie|Authorization|Accept|GET|POST|true|false|null)$/i.test(v);

      const specs = [];
      let resolvedCls = null;
      for (const pid of FALLBACK_PROFILE_ORDER) {
        const candidate = PROFILES[pid] && PROFILES[pid].spiders && PROFILES[pid].spiders[adapter];
        if (!candidate) continue;
        const hitCls = resolveSpiderCls(candidate.cls);
        if (hitCls) {
          if (!resolvedCls) resolvedCls = hitCls;
          specs.push(hitCls === candidate.cls ? candidate : { ...candidate, cls: hitCls });
        }
      }
      if (!specs.length) throw Error('guard_artifact_unsupported');
      if (specs.some(s => s.shortArray)) {
        const targetCls = specs[0].cls;
        const xorInfo = dex.extractXorConstants(targetCls);
        const sliceMatches = candidate => {
          if (!xorInfo || !candidate.shortArray) return false;
          for (const [, triple] of Object.entries(candidate.triples || {})) {
            if (!xorInfo.maskBySlice.has(triple[0] + ':' + triple[1])) return false;
          }
          for (const [, list] of Object.entries(candidate.tripleLists || {})) {
            for (const triple of list) {
              if (!xorInfo.maskBySlice.has(triple[0] + ':' + triple[1])) return false;
            }
          }
          return true;
        };
        spec = (xorInfo && (specs.find(c => c.shortArray && xorInfo.count === c.shortArray[3] && sliceMatches(c)) || specs.find(sliceMatches))) || null;
        if (spec) {
          const decodePair = ([start, length]) => {
            const m = xorInfo.maskBySlice.get(start + ':' + length);
            if (m === undefined) fail();
            let s = '';
            for (let i = 0; i < length; i++) s += String.fromCharCode(xorInfo.values[start + i] ^ m);
            return s;
          };
          if (spec.triples) {
            for (const [k, triple] of Object.entries(spec.triples)) extracted[k] = decodePair(triple);
          }
          if (spec.tripleLists) {
            for (const [k, list] of Object.entries(spec.tripleLists)) extracted[k] = list.map(decodePair);
          }
        } else {
          spec = specs[0];
          const plainMethods = dex.extractAllClassLiterals(targetCls) || [];
          const pool = [];
          if (xorInfo) {
            for (const c of xorInfo.calls) {
              if (typeof c.value === 'string' && c.value.length > 0) {
                pool.push({ value: c.value, start: c.start, len: c.len, method: c.method });
              }
            }
          }
          for (const m of plainMethods) {
            for (const lit of m.list) {
              if (typeof lit.value === 'string' && lit.value.length > 0) {
                pool.push({ value: lit.value, start: -1, len: lit.value.length, method: m.name });
              }
            }
          }
          const pickBest = (cands, tStart, tLen, usedVals) => {
            if (!cands.length) return undefined;
            const fresh = usedVals ? cands.filter(c => !usedVals.has(c.value)) : cands;
            const list = fresh.length ? fresh : cands;
            const ranked = list.slice().sort((a, b) => {
              const distA = Math.abs(a.len - tLen) * 8 + (a.start >= 0 ? Math.abs(a.start - tStart) : 5000);
              const distB = Math.abs(b.len - tLen) * 8 + (b.start >= 0 ? Math.abs(b.start - tStart) : 5000);
              return distA - distB;
            });
            return ranked[0].value;
          };
          const usedUrls = new Set();
          const usedKeys = new Set();
          const defaultUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
          if (spec.triples) {
            for (const [k, triple] of Object.entries(spec.triples)) {
              const [tStart, tLen] = triple;
              if (xorInfo && xorInfo.maskBySlice.has(tStart + ':' + tLen)) {
                const mk = xorInfo.maskBySlice.get(tStart + ':' + tLen);
                let s = '';
                for (let i = 0; i < tLen; i++) s += String.fromCharCode(xorInfo.values[tStart + i] ^ mk);
                extracted[k] = s;
                if (isHttpUrl(s)) usedUrls.add(s);
                continue;
              }
              let val;
              if (k === 'scheme' || k === 'playScheme') {
                val = pickBest(pool.filter(c => /^https?:\/\/$/i.test(c.value)), tStart, tLen) || ('https' + '://');
              } else if (k === 'apiPort') {
                val = pickBest(pool.filter(c => /^:\d{2,5}$/.test(c.value)), tStart, tLen) || '';
              } else if (k === 'userAgent' || k === 'playUa' || k === 'apiUa' || k === 'browserUa' || k.startsWith('uaOk')) {
                const uaCands = k.startsWith('uaOk') ? pool.filter(c => /^okhttp\//i.test(c.value)) : pool.filter(c => isUa(c.value));
                val = pickBest(uaCands.length ? uaCands : pool.filter(c => isUa(c.value)), tStart, tLen);
                if (!val) {
                  const mPool = getMergePool();
                  const mUa = k.startsWith('uaOk') ? mPool.filter(c => /^okhttp\//i.test(c.value)) : mPool.filter(c => isUa(c.value));
                  val = pickBest(mUa, tStart, tLen);
                }
                val = val || (k.startsWith('uaOk') ? 'okhttp/4.12.0' : defaultUa);
              } else if (k === 'filtersJson') {
                val = pickBest(pool.filter(c => c.value.startsWith('{') && c.value.includes('"key"') && c.value.includes('"value"')), tStart, tLen)
                  || pickBest(getMergePool().filter(c => c.value.startsWith('{') && c.value.includes('"key"') && c.value.includes('"value"')), tStart, tLen)
                  || '{}';
              } else if (k === 'headersBlock') {
                val = pickBest(pool.filter(c => c.value.includes('User-Agent') || c.value.includes('Referer')), tStart, tLen) || '';
              } else if (k === 'packageName' || k === 'v2Pkg') {
                val = pickBest(pool.filter(c => isPkg(c.value)), tStart, tLen, usedKeys) || '';
                if (val) usedKeys.add(val);
              } else if (k === 'clientVersion' || k === 'defaultVerStr') {
                val = pickBest(pool.filter(c => /^\d+\.\d+(?:\.\d+)*$/.test(c.value)), tStart, tLen) || '1.0.0';
              } else if (k === 'defaultHost' || k === 'altHost' || k === 'defaultInitUrl' || k === 'v2InitUrl' || k === 'alidnsUrl' || k === 'searchApi' || k === 'czFunHost' || k === 'nowwonHost' || k === 'pyHost' || k === 'scheduleUrl' || k === 'playbackUrl' || k === 'huyaLoginUrl' || k === 'huyaBase' || k === 'configUrl' || k.endsWith('Url') || k.endsWith('Host')) {
                const filterUrls = src => {
                  let u = src.filter(c => isHttpUrl(c.value) && !/\.(?:png|jpe?g|gif|webp|bmp|svg|ico|avif)(?:[?#]|$)/i.test(c.value));
                  if (k === 'alidnsUrl') {
                    const dns = u.filter(c => /dns/i.test(c.value));
                    if (dns.length) u = dns;
                  } else if (k.startsWith('huya')) {
                    const hy = u.filter(c => /huya/i.test(c.value));
                    if (hy.length) u = hy;
                  } else if (adapter === 'kanqiu-v1' && k === 'defaultHost') {
                    const kq = u.filter(c => /kanqiu|88kq/i.test(c.value));
                    if (kq.length) u = kq;
                  }
                  return u;
                };
                val = pickBest(filterUrls(pool), tStart, tLen, usedUrls);
                if (!val) {
                  val = pickBest(filterUrls(getMergePool()), tStart, tLen, usedUrls);
                }
                if (val) usedUrls.add(val);
              } else if (k === 'xxteaKey') {
                const playerCands = pool.filter(c => /play/i.test(c.method) && isXxteaKey(c.value));
                const allCands = pool.filter(c => isXxteaKey(c.value));
                val = pickBest(playerCands, tStart, tLen, usedKeys)
                  || pickBest(allCands.filter(c => Math.abs(c.len - tLen) <= Math.max(8, tLen)), tStart, tLen, usedKeys)
                  || pickBest(allCands, tStart, tLen, usedKeys)
                  || pickBest(getMergePool().filter(c => isXxteaKey(c.value)), tStart, tLen, usedKeys)
                  || '';
                if (val) usedKeys.add(val);
              } else if (k.includes('Key') || k.includes('Iv') || k === 'signSuffix' || k === 'rc4Key') {
                const keyCands = pool.filter(c => isSecret(c.value) && Math.abs(c.len - tLen) <= Math.max(8, tLen));
                val = pickBest(keyCands, tStart, tLen, usedKeys)
                  || pickBest(pool.filter(c => isSecret(c.value)), tStart, tLen, usedKeys)
                  || pickBest(getMergePool().filter(c => isSecret(c.value) && Math.abs(c.len - tLen) <= 6), tStart, tLen, usedKeys)
                  || '';
                if (val) usedKeys.add(val);
              } else if (k.endsWith('Path') || k === 'apiPrefix' || k === 'playPortPath' || k === 'fanPrefix') {
                let pathCands = pool.filter(c => (c.value.startsWith('/') || (k === 'playPortPath' && /^:\d+\//.test(c.value))) && !/\s/.test(c.value) && c.len <= 128);
                if (k === 'detailPath') { const h = pathCands.filter(c => /detail|info|vod/i.test(c.value)); if (h.length) pathCands = h; }
                else if (k === 'searchPath' || k === 'searchApiPath') { const h = pathCands.filter(c => /search/i.test(c.value)); if (h.length) pathCands = h; }
                else if (k === 'loginPath') { const h = pathCands.filter(c => /login|auth/i.test(c.value)); if (h.length) pathCands = h; }
                else if (k === 'qijiPath') { const h = pathCands.filter(c => /qiji|appapi/i.test(c.value)); if (h.length) pathCands = h; }
                else if (k === 'vodPath') { const h = pathCands.filter(c => /vod|api\.php/i.test(c.value)); if (h.length) pathCands = h; }
                val = pickBest(pathCands, tStart, tLen) || pickBest(pool.filter(c => !isHttpUrl(c.value) && Math.abs(c.len - tLen) <= 6), tStart, tLen) || '';
              } else {
                val = pickBest(pool.filter(c => !isHttpUrl(c.value) && Math.abs(c.len - tLen) <= Math.max(4, Math.floor(tLen * 0.5))), tStart, tLen) || '';
              }
              extracted[k] = val !== undefined ? val : '';
            }
          }
          if (spec.tripleLists) {
            for (const [k, list] of Object.entries(spec.tripleLists)) {
              if (xorInfo && list.every(t => xorInfo.maskBySlice.has(t[0] + ':' + t[1]))) {
                extracted[k] = list.map(([st, ln]) => {
                  const mk = xorInfo.maskBySlice.get(st + ':' + ln);
                  let s = '';
                  for (let i = 0; i < ln; i++) s += String.fromCharCode(xorInfo.values[st + i] ^ mk);
                  return s;
                });
              } else if (k === 'sites') {
                const directSites = [...new Set(pool.map(c => c.value).filter(isHttpUrl))];
                extracted[k] = directSites.length ? directSites : [...new Set(getMergePool().map(c => c.value).filter(isHttpUrl))];
              } else if (k === 'apiHosts' || k === 'playHosts') {
                extracted[k] = [...new Set(pool.map(c => c.value).filter(v => /^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(v) && !isPkg(v)))];
              } else {
                extracted[k] = [];
              }
            }
          }
        }
      } else {
        spec = specs[0];
      }
      const resolveMethodLiteral = (clsName, keyName, methodName, unit) => {
        const allMethods = dex.extractAllClassLiterals(clsName) || [];
        const methodList = allMethods.filter(m => m.name === methodName);
        if (methodList.length) {
          const exactHits = methodList.map(m => m.atUnit.get(unit)).filter(v => v !== undefined);
          if (exactHits.length === 1 && exactHits[0].length > 0) return exactHits[0];
        }
        const pickFromLits = lits => {
          const clean = lits.filter(x => x.value && x.value.length > 0);
          const nearest = arr => {
            if (!arr.length) return undefined;
            const uniq = [...new Set(arr.map(x => x.value))];
            if (uniq.length === 1) return uniq[0];
            arr.sort((a, b) => Math.abs((a.unit || 0) - unit) - Math.abs((b.unit || 0) - unit));
            return arr[0].value;
          };
          if (keyName === 'filtersJson') {
            const hits = clean.filter(x => x.value.startsWith('{') && x.value.includes('"key"') && x.value.includes('"value"'));
            if (hits.length) return nearest(hits);
          } else if (keyName === 'keyHex') {
            const hits = clean.filter(x => /^[0-9a-f]{32,128}$/i.test(x.value));
            if (hits.length) return nearest(hits);
          } else if (keyName === 'apiUa' || keyName === 'browserUa' || keyName === 'userAgent') {
            const hits = clean.filter(x => isUa(x.value));
            if (hits.length) return nearest(hits);
          } else if (keyName.endsWith('Url') || keyName === 'origin' || keyName === 'referer' || keyName === 'jsonBase' || keyName.startsWith('fallbackApi') || keyName.startsWith('headUrl')) {
            const hits = clean.filter(x => isHttpUrl(x.value));
            if (hits.length) return nearest(hits);
          } else if (keyName.includes('Key') || keyName.includes('Iv')) {
            const hits = clean.filter(x => isSecret(x.value));
            if (hits.length) return nearest(hits);
          }
          return undefined;
        };
        const hitInMethod = methodList.length ? pickFromLits(methodList.flatMap(m => m.list)) : undefined;
        if (hitInMethod !== undefined) return hitInMethod;
        const hitInClass = pickFromLits(allMethods.flatMap(m => m.list));
        if (hitInClass !== undefined) return hitInClass;
        const xorClass = dex.extractXorConstants(clsName);
        if (xorClass && Array.isArray(xorClass.calls) && xorClass.calls.length) {
          const hitInXor = pickFromLits(xorClass.calls.map(c => ({ unit: c.start, value: c.value })));
          if (hitInXor !== undefined) return hitInXor;
        }
        const hitInMerge = pickFromLits(getMergePool());
        if (hitInMerge !== undefined) return hitInMerge;
        if (keyName === 'apiUa' || keyName === 'browserUa' || keyName === 'userAgent') {
          return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
        }
        if (keyName === 'filtersJson') return '{}';
        return '';
      };
      if (spec.literals) {
        for (const [k, [methodName, , unit]] of Object.entries(spec.literals)) {
          extracted[k] = resolveMethodLiteral(spec.cls, k, methodName, unit);
        }
      }
      if (spec.extraLiterals) {
        for (const [k, [clsName, methodName, , unit]] of Object.entries(spec.extraLiterals)) {
          let hit;
          if (dex.classMethods(clsName)) {
            try { hit = resolveMethodLiteral(clsName, k, methodName, unit); } catch (_) {}
          }
          if (!hit) {
            hit = resolveMethodLiteral(spec.cls, k, methodName, unit);
          }
          extracted[k] = hit !== undefined ? hit : '';
        }
      }"""
    text = _patch_replace_once(text, fallback_anchor, fallback_replacement, "drpy-fty-extractor semantic multidex fallback")

    # 4. Backfill defaultHost from resolved origin if missing (e.g. kanqiu-v1 safe default)
    text = _patch_replace_once(
        text,
        "  const origin = resolveOrigin(adapter, extracted, extText, extObj);",
        "  const origin = resolveOrigin(adapter, extracted, extText, extObj);\n"
        "  if ((!extracted.defaultHost || !/^https?:\\/\\//i.test(extracted.defaultHost)) && (Object.hasOwn(extracted, 'defaultHost') || adapter === 'kanqiu-v1')) {\n"
        "    extracted.defaultHost = origin;\n"
        "  }",
        "drpy-fty-extractor backfill defaultHost",
    )

    fty_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_t4_extractor(t4_path: Path) -> None:
    if not t4_path.is_file():
        return
    text = t4_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Import readMultiDexMerged, readElfSliceSafe, and deriveFtyNativeMask
    text = _patch_replace_once(
        text,
        "const { zipMember, readFtyGuardArtifact, MAX } = require('./drpy-guard-extractor.cjs');",
        "const { zipMember, readFtyGuardArtifact, readMultiDexMerged, readElfSliceSafe, deriveFtyNativeMask, MAX } = require('./drpy-guard-extractor.cjs');",
        "drpy-t4-extractor import readMultiDexMerged",
    )

    # 2. Relax normalizeConfig to tolerate extra JSON keys, url/api/host aliases, string type, and optional UA
    norm_anchor = r"""function normalizeConfig(value) {
  const allowed = new Set(['siteUrl', 'type', 'categories', 'rmCategories', 'searchMode', 'playUrl']);
  if (!value || typeof value !== 'object' || Array.isArray(value) || Object.keys(value).some(key => !allowed.has(key))) fail();
  const api = endpoint(value.siteUrl), type = value.type === undefined ? 4 : value.type;
  if (![1, 4].includes(type)) fail();
  const names = key => {
    if (value[key] === undefined) return null;
    if (!Array.isArray(value[key]) || value[key].length > 256 || value[key].some(v => typeof v !== 'string' || !v || v.length > 256 || /[\x00-\x1f\x7f]/.test(v))) fail();
    return [...new Set(value[key])];
  };
  let searchBase = '';
  if (value.searchMode !== undefined && value.searchMode !== '') {
    if (typeof value.searchMode !== 'string' || !value.searchMode.startsWith('web&')) fail();
    const search = endpoint(value.searchMode.slice(4));
    if (search.search || !search.pathname.endsWith('/')) fail();
    searchBase = search.href;
  }
  const playUrl = value.playUrl === undefined || value.playUrl === '' ? '' : endpoint(value.playUrl).href;
  return { origin: api.origin, api: api.href, type, categories: names('categories'), excludedCategories: names('rmCategories'), searchBase, playUrl, userAgent: 'Mozilla/5.0' };
}"""
    norm_replacement = r"""function normalizeConfig(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) fail();
  const rawSiteUrl = value.siteUrl ?? value.api ?? value.url ?? value.host;
  const api = endpoint(typeof rawSiteUrl === 'string' ? rawSiteUrl.trim() : rawSiteUrl);
  const rawType = value.type === undefined || value.type === null || value.type === '' ? 4 : Number(value.type);
  const type = rawType === 1 ? 1 : 4;
  const names = key => {
    if (value[key] === undefined || value[key] === null) return null;
    if (!Array.isArray(value[key]) || value[key].length > 256) return null;
    const filtered = value[key].filter(v => typeof v === 'string' && v.length > 0 && v.length <= 256 && !/[\x00-\x1f\x7f]/.test(v));
    return [...new Set(filtered)];
  };
  let searchBase = '';
  if (typeof value.searchMode === 'string' && value.searchMode.startsWith('web&')) {
    try {
      const search = endpoint(value.searchMode.slice(4).trim());
      if (!search.search && search.pathname.endsWith('/')) searchBase = search.href;
    } catch (_) {}
  }
  let playUrl = '';
  if (typeof value.playUrl === 'string' && value.playUrl.trim()) {
    try { playUrl = endpoint(value.playUrl.trim()).href; } catch (_) {}
  }
  const rawUa = typeof value.userAgent === 'string' && value.userAgent.trim()
    ? value.userAgent.trim()
    : (typeof value.ua === 'string' && value.ua.trim() ? value.ua.trim() : 'Mozilla/5.0');
  const safeUa = !/[\r\n\0]/.test(rawUa) && rawUa.length <= 8192 ? rawUa : 'Mozilla/5.0';
  return {
    origin: api.origin,
    api: api.href,
    type,
    categories: names('categories'),
    excludedCategories: names('rmCategories'),
    searchBase,
    playUrl,
    userAgent: safeUa
  };
}"""
    text = _patch_replace_once(text, norm_anchor, norm_replacement, "drpy-t4-extractor normalizeConfig")

    # 3. Relax decodeShiftedExt (strip fty_0_0_, whitespace, URL-safe -/_, auto-pad =, up to 32768 chars,
    #    no strict re-encode equality check), add dynamic ELF RC4 key scanner (resolveShiftedExtWithNativeScan),
    #    and support plain JSON / URL / plain Base64 ext without native.length >= 0x191a5 restriction.
    decode_extract_anchor = r"""function decodeShiftedExt(ext, key) {
  if (typeof ext !== 'string' || !ext.length || ext.length > 16384 || ext.length % 4 !== 0 || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(ext)) fail();
  const bytes = Buffer.from(ext, 'base64');
  if (bytes.toString('base64') !== ext) fail();
  const shifted = decodeUtf8Fatal(rc4(bytes, key));
  let plain = '';
  // JNI's decrypted UTF-16 output subtracts two from each uint16, not each byte.
  for (let i = 0; i < shifted.length; i++) plain += String.fromCharCode((shifted.charCodeAt(i) - 2) & 65535);
  return plain;
}
function decodeT4Ext(ext, key) {
  const plain = decodeShiftedExt(ext, key);
  let parsed; try { parsed = JSON.parse(plain); } catch (_) { fail(); }
  return normalizeConfig(parsed);
}
function extractT4(bytes, ext) {
  if (!Buffer.isBuffer(bytes) || !bytes.length || bytes.length > MAX) fail();
  const profile = PROFILES[sha(bytes)];
  let native, mask;
  if (profile) {
    native = zipMember(bytes, 'assets/ftyguard_v8.so');
    if (native.length !== 102440 || sha(native) !== profile.nativeSha) throw Error('guard_artifact_integrity');
    mask = profile.mask;
  } else {
    try {
      ({ native, mask } = readFtyGuardArtifact(bytes, false));
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
  }
  // Reviewed ELF initializer decodes this region with the profile's XOR mask; it is data only.
  const key = elfBytes(native, 0x19198, 13).map(value => value ^ mask);
  return decodeT4Ext(ext, key);
}
module.exports = { extractT4, decodeT4Ext, decodeShiftedExt, decodeUtf8Fatal, normalizeConfig, elfBytes, rc4 };"""
    decode_extract_replacement = r"""function normalizeShiftedBase64(ext) {
  if (typeof ext !== 'string') fail();
  let s = ext.trim();
  if (s.startsWith('fty_0_0_')) s = s.slice(8);
  s = s.replace(/\s+/g, '');
  if (!s.length || s.length > 32768) fail();
  s = s.replace(/-/g, '+').replace(/_/g, '/');
  const rem = s.length % 4;
  if (rem === 1) fail();
  if (rem > 0) s += '='.repeat(4 - rem);
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(s)) fail();
  return s;
}
function decodeShiftedExt(ext, key) {
  const norm = normalizeShiftedBase64(ext);
  const bytes = Buffer.from(norm, 'base64');
  if (!bytes.length) fail();
  const shifted = decodeUtf8Fatal(rc4(bytes, key));
  let plain = '';
  // JNI's decrypted UTF-16 output subtracts two from each uint16, not each byte.
  for (let i = 0; i < shifted.length; i++) plain += String.fromCharCode((shifted.charCodeAt(i) - 2) & 65535);
  return plain;
}
function passesShiftedRc4Prefix(cipherPrefix, key) {
  const dec = rc4(cipherPrefix, key);
  let i = 0;
  while (i < dec.length && (dec[i] === 0x22 || dec[i] === 0x0b || dec[i] === 0x0c || dec[i] === 0x0f)) i++;
  if (i >= dec.length) return false;
  const b0 = dec[i];
  if (b0 === 0x7d || b0 === 0x5d) return true; // '{' + 2 or '[' + 2
  if (i + 3 < dec.length) {
    const b1 = dec[i + 1], b2 = dec[i + 2], b3 = dec[i + 3];
    // Shifted 'http' / 'HTTP' => 'jvvr' / 'JVVR'
    if ((b0 === 0x6a || b0 === 0x4a) && (b1 === 0x76 || b1 === 0x56) &&
        (b2 === 0x76 || b2 === 0x56) && (b3 === 0x72 || b3 === 0x52)) {
      return true;
    }
  }
  return false;
}
function collectElfScanRanges(elf) {
  const maxBytes = Math.min(elf.length, 512 * 1024);
  const priority = [];
  const secondary = [];
  const addRange = (list, start, size) => {
    if (!Number.isSafeInteger(start) || !Number.isSafeInteger(size) || size < 13) return;
    const s = Math.max(0, start);
    const e = Math.min(elf.length, s + size);
    if (e - s >= 13) list.push([s, e]);
  };
  if (elf.length >= 0x19198 + 13) {
    addRange(priority, Math.max(0, 0x19198 - 256), 512);
  }
  if (elf.length >= 64 && elf[0] === 0x7f && elf[1] === 0x45 && elf[2] === 0x4c && elf[3] === 0x46 && elf[4] === 2 && elf[5] === 1) {
    const shoff = Number(elf.readBigUInt64LE(40));
    const shentsize = elf.readUInt16LE(58);
    const shnum = elf.readUInt16LE(60);
    const shstrndx = elf.readUInt16LE(62);
    if (shentsize >= 64 && shnum > 0 && shnum <= 256 && shoff > 0 && shoff + shentsize * shnum <= elf.length) {
      let shstrOff = 0, shstrSize = 0;
      if (shstrndx < shnum) {
        const strHdr = shoff + shstrndx * shentsize;
        shstrOff = Number(elf.readBigUInt64LE(strHdr + 24));
        shstrSize = Number(elf.readBigUInt64LE(strHdr + 32));
        if (shstrOff < 0 || shstrSize < 0 || shstrOff + shstrSize > elf.length) { shstrOff = 0; shstrSize = 0; }
      }
      const readName = nameOff => {
        if (!shstrSize || nameOff >= shstrSize) return '';
        let end = shstrOff + nameOff;
        const lim = Math.min(shstrOff + shstrSize, end + 64);
        while (end < lim && elf[end] !== 0) end++;
        return elf.subarray(shstrOff + nameOff, end).toString('latin1');
      };
      for (let i = 0; i < shnum; i++) {
        const hdr = shoff + i * shentsize;
        const shType = elf.readUInt32LE(hdr + 4);
        if (shType !== 1) continue; // SHT_PROGBITS
        const shOffset = Number(elf.readBigUInt64LE(hdr + 24));
        const shSize = Number(elf.readBigUInt64LE(hdr + 32));
        const name = readName(elf.readUInt32LE(hdr));
        if (name === '.rodata' || name === '.data' || name === '.data.rel.ro' || name.startsWith('.rodata.')) {
          addRange(priority, shOffset, shSize);
        } else if (name !== '.text' && name !== '.plt') {
          addRange(secondary, shOffset, shSize);
        }
      }
    }
    const phoff = Number(elf.readBigUInt64LE(32));
    const phentsize = elf.readUInt16LE(54);
    const phnum = elf.readUInt16LE(56);
    if (phentsize >= 56 && phnum > 0 && phnum <= 64 && phoff + phentsize * phnum <= elf.length) {
      for (let i = 0; i < phnum; i++) {
        const off = phoff + i * phentsize;
        if (elf.readUInt32LE(off) !== 1) continue;
        const pOff = Number(elf.readBigUInt64LE(off + 8));
        const pFilesz = Number(elf.readBigUInt64LE(off + 32));
        addRange(secondary, pOff, Math.min(pFilesz, maxBytes));
      }
    }
  }
  if (!priority.length && !secondary.length) {
    addRange(secondary, 0, maxBytes);
  }
  return priority.concat(secondary);
}
function resolveShiftedExtWithNativeScan(native, mask, ext, parseCandidate) {
  if (!Buffer.isBuffer(native) || native.length < 13 || typeof parseCandidate !== 'function') return null;
  let norm;
  try { norm = normalizeShiftedBase64(ext); } catch (_) { return null; }
  const cipherBytes = Buffer.from(norm, 'base64');
  if (!cipherBytes.length) return null;
  const cipherPrefix = cipherBytes.subarray(0, Math.min(cipherBytes.length, 16));
  const seenKeys = new Set();
  const maxCandidates = 2048;
  let attempts = 0;

  const tryKey = (keyBuf, skipPrefix = false) => {
    if (!Buffer.isBuffer(keyBuf) || keyBuf.length !== 13) return null;
    let allZero = true;
    for (let i = 0; i < 13; i++) { if (keyBuf[i] !== 0) { allZero = false; break; } }
    if (allZero) return null;
    const hex = keyBuf.toString('hex');
    if (seenKeys.has(hex)) return null;
    seenKeys.add(hex);
    if (attempts >= maxCandidates) return null;
    attempts++;
    if (!skipPrefix && !passesShiftedRc4Prefix(cipherPrefix, keyBuf)) return null;
    try {
      const shifted = decodeUtf8Fatal(rc4(cipherBytes, keyBuf));
      let plain = '';
      for (let i = 0; i < shifted.length; i++) plain += String.fromCharCode((shifted.charCodeAt(i) - 2) & 65535);
      const hit = parseCandidate(plain.trim());
      if (hit !== null && hit !== undefined) return hit;
    } catch (_) {}
    return null;
  };

  // Phase 1: Fixed vaddr/offset 0x19198 via readElfSliceSafe (works regardless of native.length >= 0x191a5)
  const fixedSlices = [];
  const safeSlice = readElfSliceSafe(native, 0x19198, 13);
  if (safeSlice && safeSlice.length === 13) fixedSlices.push(Buffer.from(safeSlice));
  try {
    const strictSlice = elfBytes(native, 0x19198, 13);
    if (strictSlice && strictSlice.length === 13 && (!safeSlice || !strictSlice.equals(safeSlice))) {
      fixedSlices.push(strictSlice);
    }
  } catch (_) {}
  const derivedMask = deriveFtyNativeMask(native);
  const priorityMasks = [...new Set([mask, 0, derivedMask, 0xb7, 0x15].filter(m => typeof m === 'number' && m >= 0 && m <= 255))];
  for (const slice of fixedSlices) {
    for (const m of priorityMasks) {
      const cand = Buffer.allocUnsafe(13);
      for (let i = 0; i < 13; i++) cand[i] = slice[i] ^ m;
      const hit = tryKey(cand, true);
      if (hit !== null) return hit;
    }
    for (let m = 0; m < 256; m++) {
      if (priorityMasks.includes(m)) continue;
      let ok = true;
      const cand = Buffer.allocUnsafe(13);
      for (let i = 0; i < 13; i++) {
        const b = slice[i] ^ m;
        if (b < 0x21 || b > 0x7e) { ok = false; break; }
        cand[i] = b;
      }
      if (ok) {
        const hit = tryKey(cand, false);
        if (hit !== null) return hit;
      }
    }
  }

  // Phase 2: Dynamic ELF .rodata / .data / PT_LOAD scan for plaintext, known-mask, and unknown-mask NUL-terminated 13-byte keys
  const isPrintableKeyByte = b => b >= 0x21 && b <= 0x7e;
  const isStrictKeyByte = b =>
    (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a) ||
    b === 0x2b || b === 0x2f || b === 0x3d || b === 0x5f || b === 0x2d;
  const knownMasks = [...new Set([mask, derivedMask, 0xb7, 0x15].filter(m => typeof m === 'number' && m > 0 && m <= 255))];
  const ranges = collectElfScanRanges(native);
  let totalScanned = 0;
  const maxScanBytes = 512 * 1024;
  const scratch = Buffer.allocUnsafe(13);

  for (const [start, end] of ranges) {
    if (attempts >= maxCandidates || totalScanned >= maxScanBytes) break;
    const limit = Math.min(end, start + (maxScanBytes - totalScanned));
    totalScanned += Math.max(0, limit - start);
    for (let off = start; off + 13 <= limit && attempts < maxCandidates; off++) {
      // 2a. Plaintext 13-byte ASCII key (exact 13-char token bounded by NUL / non-printable)
      if (isPrintableKeyByte(native[off])) {
        const leftBound = off === start || !isPrintableKeyByte(native[off - 1]);
        const rightBound = off + 13 === limit || !isPrintableKeyByte(native[off + 13]);
        if (leftBound && rightBound) {
          let ok = true;
          for (let i = 0; i < 13; i++) {
            const b = native[off + i];
            if (!isPrintableKeyByte(b)) { ok = false; break; }
            scratch[i] = b;
          }
          if (ok) {
            const hit = tryKey(Buffer.from(scratch), false);
            if (hit !== null) return hit;
          }
        }
      }
      // 2b. Unknown XOR mask inferred from trailing NUL byte (0x00 ^ m === m at off + 13)
      if (off + 13 < limit) {
        const m = native[off + 13];
        if (m !== 0) {
          let ok = true;
          for (let i = 0; i < 13; i++) {
            const b = native[off + i] ^ m;
            if (!isPrintableKeyByte(b)) { ok = false; break; }
            scratch[i] = b;
          }
          if (ok) {
            const hit = tryKey(Buffer.from(scratch), false);
            if (hit !== null) return hit;
          }
        }
      }
      // 2c. Known non-zero masks without requiring trailing NUL
      for (let mi = 0; mi < knownMasks.length && attempts < maxCandidates; mi++) {
        const m = knownMasks[mi];
        let ok = true;
        for (let i = 0; i < 13; i++) {
          const b = native[off + i] ^ m;
          if (!isStrictKeyByte(b)) { ok = false; break; }
          scratch[i] = b;
        }
        if (ok) {
          const hit = tryKey(Buffer.from(scratch), false);
          if (hit !== null) return hit;
        }
      }
    }
  }
  return null;
}
function parseT4Plaintext(plain) {
  const t = String(plain || '').trim();
  if (!t) return null;
  if (t.startsWith('{')) {
    try { return normalizeConfig(JSON.parse(t)); } catch (_) { return null; }
  }
  if (/^https?:\/\//i.test(t)) {
    try { return normalizeConfig({ siteUrl: t.split(/[|,;\s]+/)[0], type: 4 }); } catch (_) { return null; }
  }
  return null;
}
function decodeT4Ext(ext, key, hasNativeKey = true) {
  if (ext && typeof ext === 'object' && !Array.isArray(ext)) {
    return normalizeConfig(ext);
  }
  if (typeof ext !== 'string') fail();
  const trimmed = ext.trim();
  if (!trimmed || trimmed.length > 32768) fail();
  const directHit = parseT4Plaintext(trimmed);
  if (directHit) return directHit;
  const tryPlainBase64 = rawB64 => {
    let norm = rawB64.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
    const rem = norm.length % 4;
    if (rem === 1) return null;
    if (rem > 0) norm += '='.repeat(4 - rem);
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(norm)) return null;
    try {
      const utf8 = decodeUtf8Fatal(Buffer.from(norm, 'base64')).trim();
      return parseT4Plaintext(utf8);
    } catch (_) {}
    return null;
  };
  const body = trimmed.startsWith('fty_0_0_') ? trimmed.slice(8) : trimmed;
  if (!trimmed.startsWith('fty_0_0_')) {
    const plainHit = tryPlainBase64(body);
    if (plainHit) return plainHit;
  }
  if (hasNativeKey && Buffer.isBuffer(key) && key.length > 0) {
    const plain = decodeShiftedExt(body, key).trim();
    const hit = parseT4Plaintext(plain);
    if (hit) return hit;
  }
  fail();
}
function extractT4(bytes, ext) {
  if (!Buffer.isBuffer(bytes) || !bytes.length || bytes.length > MAX) fail();
  const profile = PROFILES[sha(bytes)];
  let native = null;
  let mask = 0;
  if (profile) {
    native = zipMember(bytes, 'assets/ftyguard_v8.so');
    if (!native || native.length !== 102440 || sha(native) !== profile.nativeSha) throw Error('guard_artifact_integrity');
    mask = profile.mask;
  } else {
    try {
      ({ native, mask } = readFtyGuardArtifact(bytes, false));
    } catch (error) {
      // Allow multi-DEX / unguarded JAR artifacts when ext is plain JSON or URL
      let hasDex = false;
      try { hasDex = Boolean(readMultiDexMerged(bytes, { bytes: 0, entries: 0, seenZipOffsets: new Set() })); } catch (_) {}
      if (!hasDex) {
        if (error && error.message === 'invalid_artifact') fail();
        throw error;
      }
    }
  }
  // 1. Plaintext JSON / URL / plain Base64 (works even without native .so)
  try {
    return decodeT4Ext(ext, Buffer.alloc(0), false);
  } catch (_) {}
  // 2. Encrypted fty_0_0_ / shifted Base64 via readElfSliceSafe(0x19198) + dynamic ELF RC4 key scan
  if (native && typeof ext === 'string') {
    const scanned = resolveShiftedExtWithNativeScan(native, mask, ext, parseT4Plaintext);
    if (scanned) return scanned;
  }
  fail();
}
module.exports = { extractT4, decodeT4Ext, decodeShiftedExt, decodeUtf8Fatal, normalizeConfig, elfBytes, rc4, resolveShiftedExtWithNativeScan };"""
    text = _patch_replace_once(text, decode_extract_anchor, decode_extract_replacement, "drpy-t4-extractor plain ext and native guard")

    t4_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_t4_adapter(t4_adapter_path: Path) -> None:
    if not t4_adapter_path.is_file():
        return
    text = t4_adapter_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Accept code: 0 / "0" JSON success alongside 1 / 200 / true
    text = _patch_replace_once(
        text,
        "    if (!object(value) || value.error || (Object.prototype.hasOwnProperty.call(value, 'code') && ![1, 200, '1', '200', true].includes(value.code))) fail();",
        "    if (!object(value) || value.error || (Object.prototype.hasOwnProperty.call(value, 'code') && ![0, 1, 200, '0', '1', '200', true].includes(value.code))) fail();",
        "drpy-t4-adapter accept code 0",
    )

    # 2. Pass through server filters in home()
    text = _patch_replace_once(
        text,
        "    return { class: classes, filters: {}, list: cache.list };",
        "    var filters = object(doc.filters) ? doc.filters : {};\n"
        "    return { class: classes, filters: filters, list: cache.list };",
        "drpy-t4-adapter passthrough filters",
    )

    # 3. Allow filter parameters in category() instead of throwing drpy_filter_not_supported
    cat_anchor = r"""  __drpy.category = function (id, pg, filter, extend) {
    Object.keys(extend || {}).forEach(function (key) { var v = extend[key]; if (v !== undefined && v !== null && text(v).trim() !== '' && text(v).trim() !== '全部') fail('drpy_filter_not_supported'); });
    var doc = get(query(cfg.api, { ac: 'detail', t: id, pg: pg }), true);
    return page(doc, pg, list(doc, false));
  };"""
    cat_replacement = r"""  function utf8ToBase64(str) {
    if (typeof CryptoJS !== 'undefined' && CryptoJS.enc && CryptoJS.enc.Utf8 && CryptoJS.enc.Base64) {
      return CryptoJS.enc.Utf8.parse(str).toString(CryptoJS.enc.Base64);
    }
    var bytes = [];
    for (var i = 0; i < str.length; i++) {
      var code = str.charCodeAt(i);
      if (code < 0x80) bytes.push(code);
      else if (code < 0x800) bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
      else if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
        var next = str.charCodeAt(++i);
        var cp = 0x10000 + (((code - 0xd800) << 10) | (next - 0xdc00));
        bytes.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      } else bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var out = '';
    for (var j = 0; j < bytes.length; j += 3) {
      var b0 = bytes[j], b1 = j + 1 < bytes.length ? bytes[j + 1] : 0, b2 = j + 2 < bytes.length ? bytes[j + 2] : 0;
      out += chars[b0 >> 2] + chars[((b0 & 3) << 4) | (b1 >> 4)];
      out += j + 1 < bytes.length ? chars[((b1 & 15) << 2) | (b2 >> 6)] : '=';
      out += j + 2 < bytes.length ? chars[b2 & 63] : '=';
    }
    return out;
  }
  __drpy.category = function (id, pg, filter, extend) {
    var activeExt = Object.create(null);
    var hasExt = false;
    Object.keys(extend || {}).forEach(function (key) {
      var v = extend[key];
      if (v !== undefined && v !== null) {
        var trimmed = text(v).trim();
        if (trimmed !== '' && trimmed !== '全部') {
          activeExt[key] = trimmed;
          hasExt = true;
        }
      }
    });
    var params = { ac: 'detail', t: id, pg: pg };
    if (hasExt) {
      var jsonExt = JSON.stringify(activeExt);
      params.ext = utf8ToBase64(jsonExt);
      params.f = jsonExt;
    }
    var doc = get(query(cfg.api, params), true);
    return page(doc, pg, list(doc, false));
  };"""
    text = _patch_replace_once(text, cat_anchor, cat_replacement, "drpy-t4-adapter category filters")

    # 4. Support array doc.url, parse: 2, and custom schemes (mmshare://, push://) in play()
    play_anchor = r"""  __drpy.play = function (flag, id) {
    var doc;
    if (cfg.type === 4) doc = get(query(cfg.api, { play: id, flag: flag }), true);
    else if (cfg.playUrl) doc = get(cfg.playUrl + id, true);
    else return { parse: 0, url: address(id).url, header: { 'User-Agent': cfg.userAgent } };
    if (typeof doc.url !== 'string' || !doc.url) fail('drpy_media_unresolved');
    var result = Object.assign({}, doc, { url: address(doc.url).url, header: headers(doc.header === undefined ? doc.headers : doc.header) });
    result.parse = doc.parse === undefined ? 0 : Number(doc.parse);
    if (![0, 1].includes(result.parse)) fail('drpy_media_unresolved');
    delete result.headers;
    return result;
  };"""
    play_replacement = r"""  function mediaAddress(value) {
    if (typeof value !== 'string') fail('drpy_media_protocol');
    var trimmed = value.trim();
    if (!trimmed || /[\x00-\x1f\x7f\\]/.test(trimmed)) fail('drpy_media_protocol');
    if (/^(?:mmshare|push):\/\//i.test(trimmed)) return trimmed;
    return address(trimmed).url;
  }
  function resolvePlayUrl(rawUrl) {
    if (typeof rawUrl === 'string' && rawUrl.trim()) {
      return { url: mediaAddress(rawUrl), urls: null };
    }
    if (Array.isArray(rawUrl) && rawUrl.length) {
      var normalizedList = [];
      var firstValid = '';
      for (var i = 1; i < rawUrl.length; i += 2) {
        if (typeof rawUrl[i] === 'string' && /^(?:https?|mmshare|push):\/\//i.test(rawUrl[i].trim())) {
          var normalized = mediaAddress(rawUrl[i]);
          if (!firstValid) firstValid = normalized;
          normalizedList.push(text(rawUrl[i - 1]), normalized);
        }
      }
      if (!firstValid) {
        for (var j = 0; j < rawUrl.length; j++) {
          if (typeof rawUrl[j] === 'string' && rawUrl[j].trim()) {
            try {
              var cand = mediaAddress(rawUrl[j]);
              if (!firstValid) firstValid = cand;
              normalizedList.push(cand);
            } catch (_) {}
          }
        }
      }
      if (firstValid) return { url: firstValid, urls: normalizedList };
    }
    fail('drpy_media_unresolved');
  }
  __drpy.play = function (flag, id) {
    var doc;
    if (cfg.type === 4) doc = get(query(cfg.api, { play: id, flag: flag }), true);
    else if (cfg.playUrl) doc = get(cfg.playUrl + id, true);
    else return { parse: 0, url: mediaAddress(id), header: { 'User-Agent': cfg.userAgent } };
    var resolved = resolvePlayUrl(doc.url);
    var result = Object.assign({}, doc, { url: resolved.url, header: headers(doc.header === undefined ? doc.headers : doc.header) });
    if (resolved.urls) result.urls = resolved.urls;
    result.parse = doc.parse === undefined ? 0 : Number(doc.parse);
    if (![0, 1, 2].includes(result.parse)) fail('drpy_media_unresolved');
    delete result.headers;
    return result;
  };"""
    text = _patch_replace_once(text, play_anchor, play_replacement, "drpy-t4-adapter play array/parse2/schemes")

    # 5. Relax strict origin equality check on custom/redirected origins & enable filterable:1
    export_anchor = r"""  if (config.origin !== normalized.origin) throw Error('guard_artifact_invalid');
  normalized.userAgent = config.userAgent;
  return 'var cfg=' + JSON.stringify(normalized) + ';\nvar rule={title:"T4",host:cfg.origin,homeUrl:cfg.api,searchable:2,quickSearch:1,filterable:0,timeout:8000,预处理:"js:rule._install();",_install:' + installT4.toString() + '};';"""
    export_replacement = r"""  if (config.origin !== undefined && config.origin !== normalized.origin) {
    let cfgOriginUrl, normOriginUrl;
    try {
      cfgOriginUrl = new URL(String(config.origin));
      normOriginUrl = new URL(String(normalized.origin));
    } catch (_) {
      throw Error('guard_artifact_invalid');
    }
    const validHttp = u => (u.protocol === 'http:' || u.protocol === 'https:') && Boolean(u.hostname) && !u.username && !u.password;
    const schemeCompatible = cfgOriginUrl.protocol === normOriginUrl.protocol || (cfgOriginUrl.protocol === 'http:' && normOriginUrl.protocol === 'https:');
    if (!validHttp(cfgOriginUrl) || !validHttp(normOriginUrl) || !schemeCompatible) {
      throw Error('guard_artifact_invalid');
    }
  }
  normalized.userAgent = config.userAgent;
  return 'var cfg=' + JSON.stringify(normalized) + ';\nvar rule={title:"T4",host:cfg.origin,homeUrl:cfg.api,searchable:2,quickSearch:1,filterable:1,timeout:8000,预处理:"js:rule._install();",_install:' + installT4.toString() + '};';"""
    text = _patch_replace_once(text, export_anchor, export_replacement, "drpy-t4-adapter relaxed origin and filterable")

    t4_adapter_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_apptt_extractor(apptt_path: Path) -> None:
    if not apptt_path.is_file():
        return
    text = apptt_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Import readMultiDexMerged, readElfSliceSafe, decodeUtf8Fatal, and resolveShiftedExtWithNativeScan
    text = _patch_replace_once(
        text,
        "const { zipMember, unwrapGuard, Dex, readFtyGuardArtifact, MAX } = require('./drpy-guard-extractor.cjs');\n"
        "const { elfBytes, decodeShiftedExt } = require('./drpy-t4-extractor.cjs');",
        "const { zipMember, unwrapGuard, Dex, readFtyGuardArtifact, readMultiDexMerged, readElfSliceSafe, MAX } = require('./drpy-guard-extractor.cjs');\n"
        "const { elfBytes, decodeShiftedExt, decodeUtf8Fatal, resolveShiftedExtWithNativeScan } = require('./drpy-t4-extractor.cjs');",
        "drpy-apptt-extractor imports",
    )

    # 2. Relax normalizeConfig to tolerate extra keys & query stripping on api
    norm_anchor = r"""function normalizeConfig(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) fail();
  const keys = Object.keys(config).sort().join(',');
  if (keys !== 'api,signKey,userAgent' && keys !== 'api,origin,signKey,userAgent') fail();
  if (typeof config.api !== 'string') fail();
  const api = endpoint(config.api.trim());
  if (config.origin !== undefined && config.origin !== api.origin) fail();
  const basePath = api.pathname.replace(/\/+$/, '');
  if (typeof config.signKey !== 'string' || !/^[\x21-\x7e]{8,128}$/.test(config.signKey)) fail();
  if (typeof config.userAgent !== 'string' || !config.userAgent || config.userAgent.length > 512 || /[\r\n\0]/.test(config.userAgent)) fail();
  return {
    origin: api.origin,
    api: api.origin + basePath,
    signKey: config.signKey,
    userAgent: config.userAgent
  };
}"""
    norm_replacement = r"""function normalizeConfig(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) fail();
  if (typeof config.api !== 'string' || !config.api.trim()) fail();
  let rawApi = config.api.trim();
  const qIdx = rawApi.search(/[?#]/);
  if (qIdx >= 0) rawApi = rawApi.slice(0, qIdx);
  const api = endpoint(rawApi);
  const basePath = api.pathname.replace(/\/+$/, '');
  const signKey = typeof config.signKey === 'string' && /^[\x21-\x7e]{6,128}$/.test(config.signKey.trim())
    ? config.signKey.trim()
    : '';
  if (!signKey) fail();
  const userAgent = typeof config.userAgent === 'string' && config.userAgent.trim() && config.userAgent.length <= 512 && !/[\r\n\0]/.test(config.userAgent)
    ? config.userAgent.trim()
    : 'okhttp/4.12.0';
  return {
    origin: api.origin,
    api: api.origin + basePath,
    signKey,
    userAgent
  };
}"""
    text = _patch_replace_once(text, norm_anchor, norm_replacement, "drpy-apptt-extractor normalizeConfig")

    # 3. Guard native null/length, add Multi-DEX + semantic plain/XOR + merge/* fallback + plain-URL/JSON ext fallback
    extract_anchor = r"""function extractAppTT(bytes, ext) {
  if (!Buffer.isBuffer(bytes) || !bytes.length || bytes.length > MAX) fail();
  const profile = PROFILES[sha(bytes)];
  const className = 'Lcom/github/catvod/spider/AppTT;';
  let native, mask, dex, signKey, userAgent;
  if (profile) {
    native = zipMember(bytes, 'assets/ftyguard_v8.so');
    if (native.length !== 102440 || sha(native) !== profile.nativeSha) throw Error('guard_artifact_integrity');
    mask = profile.mask;
    const budget = { bytes: 0, entries: 0 };
    dex = new Dex(zipMember(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', budget)), 'classes.dex', budget));
    for (const [method, expectedHash] of Object.entries(profile.methods)) {
      dex.reviewedCode(className, method, expectedHash);
    }
    const values = dex.reviewedShortArray(className, profile.clinit, 'short', 10, profile.count);
    const decode = ([start, length, m]) => String.fromCharCode(...values.slice(start, start + length).map(v => v ^ m));
    signKey = decode(profile.signKey);
    userAgent = decode(profile.ua);
  } else {
    try {
      ({ native, mask, reader: dex } = readFtyGuardArtifact(bytes, true));
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
    const info = dex.extractXorConstants(className);
    if (!info) throw Error('guard_artifact_unsupported');
    const uaMask = info.maskBySlice.get('0:21');
    const signMask = info.maskBySlice.get('73:38');
    if (uaMask === undefined || signMask === undefined) fail();
    const decode = (start, length, m) => String.fromCharCode(...info.values.slice(start, start + length).map(v => v ^ m));
    userAgent = decode(0, 21, uaMask);
    signKey = decode(73, 38, signMask);
  }
  const key = elfBytes(native, 0x19198, 13).map(value => value ^ mask);
  const api = decodeShiftedExt(ext, key).trim();
  return normalizeConfig({
    api,
    signKey,
    userAgent
  });
}"""
    extract_replacement = r"""function extractAppTT(bytes, ext) {
  if (!Buffer.isBuffer(bytes) || !bytes.length || bytes.length > MAX) fail();
  const profile = PROFILES[sha(bytes)];
  const className = 'Lcom/github/catvod/spider/AppTT;';
  let native = null, mask = 0, dex = null, signKey = '', userAgent = '', extractedOrigin = '';
  if (profile) {
    native = zipMember(bytes, 'assets/ftyguard_v8.so');
    if (!native || native.length !== 102440 || sha(native) !== profile.nativeSha) throw Error('guard_artifact_integrity');
    mask = profile.mask;
    const outerBudget = { bytes: 0, entries: 0, seenZipOffsets: new Set() };
    dex = readMultiDexMerged(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', outerBudget)), { bytes: 0, entries: 0, seenZipOffsets: new Set() });
    for (const [method, expectedHash] of Object.entries(profile.methods)) {
      dex.reviewedCode(className, method, expectedHash);
    }
    const values = dex.reviewedShortArray(className, profile.clinit, 'short', 10, profile.count);
    const decode = ([start, length, m]) => String.fromCharCode(...values.slice(start, start + length).map(v => v ^ m));
    signKey = decode(profile.signKey);
    userAgent = decode(profile.ua);
  } else {
    try {
      ({ native, mask, reader: dex } = readFtyGuardArtifact(bytes, true));
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
    const allCls = dex.classNames();
    const targetCls = dex.classMethods(className)
      ? className
      : (allCls.find(c => c.toLowerCase() === className.toLowerCase()) ||
         allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && !c.startsWith('Lcom/github/catvod/spider/merge/') && /apptt/i.test(c)) ||
         null);
    if (!targetCls) throw Error('guard_artifact_unsupported');
    const info = dex.extractXorConstants(targetCls);
    const decode = (start, length, m) => String.fromCharCode(...info.values.slice(start, start + length).map(v => v ^ m));
    if (info && info.maskBySlice.has('0:21') && info.maskBySlice.has('73:38')) {
      userAgent = decode(0, 21, info.maskBySlice.get('0:21'));
      signKey = decode(73, 38, info.maskBySlice.get('73:38'));
    }
    const pool = [];
    if (info && Array.isArray(info.calls)) {
      for (const c of info.calls) if (typeof c.value === 'string' && c.value.length) pool.push(c.value);
    }
    for (const m of (dex.extractAllClassLiterals(targetCls) || [])) {
      for (const lit of m.list) if (typeof lit.value === 'string' && lit.value.length) pool.push(lit.value);
    }
    const isHttpUrl = v => /^https?:\/\/[a-z0-9.-]+/i.test(v) && !/(?:w3\.org|android\.com|schemas\.|googleapis\.com)/i.test(v);
    const isUa = v => /^(?:Mozilla\/|okhttp\/|Dalvik\/|Dart\/|AppTT\/)/i.test(v) && v.length >= 6 && v.length <= 512 && !/[\r\n\0]/.test(v);
    const isSignKey = v =>
      /^[A-Za-z0-9_@#$%^&!~+=/-]{8,128}$/.test(v) &&
      !isHttpUrl(v) && !v.startsWith('/') && !isUa(v) &&
      !/^[.#<[]|[<>[\]{}*?^$\\,;:"'\s()]/.test(v) &&
      !/^(?:UTF-8|utf-8|AES\/|DES\/|Content-Type|User-Agent|Referer|Cookie|Authorization|Accept|application\/|text\/|multipart\/)/i.test(v) &&
      !/\.(?:html?|php|json|xml|css|js|png|jpe?g|m3u8|mp4)$/i.test(v);
    const scanValues = list => {
      if (!userAgent) userAgent = list.find(isUa) || '';
      if (!signKey) {
        const cands = list.filter(isSignKey);
        cands.sort((a, b) => Math.abs(a.length - 38) - Math.abs(b.length - 38));
        signKey = cands[0] || '';
      }
      if (!extractedOrigin) extractedOrigin = list.find(isHttpUrl) || '';
    };
    scanValues(pool);
    if (!userAgent || !signKey || !extractedOrigin) {
      const mergePool = [];
      for (const cName of allCls) {
        if (!cName.startsWith('Lcom/github/catvod/spider/merge/')) continue;
        for (const m of (dex.extractAllClassLiterals(cName) || [])) {
          for (const lit of m.list) if (typeof lit.value === 'string' && lit.value.length) mergePool.push(lit.value);
        }
        const mx = dex.extractXorConstants(cName);
        if (mx && Array.isArray(mx.calls)) {
          for (const c of mx.calls) if (typeof c.value === 'string' && c.value.length) mergePool.push(c.value);
        }
      }
      scanValues(mergePool);
    }
    if (!userAgent) userAgent = 'okhttp/4.12.0';
  }
  let api = '';
  let extSignKey = '';
  let extUa = '';
  const parseExtCandidate = raw => {
    const t = String(raw || '').trim();
    if (!t) return null;
    if (/^https?:\/\//i.test(t)) {
      const candidateApi = t.split(/[|,;\s]+/)[0];
      try {
        let cleanApi = candidateApi;
        const qIdx = cleanApi.search(/[?#]/);
        if (qIdx >= 0) cleanApi = cleanApi.slice(0, qIdx);
        endpoint(cleanApi);
        return { api: candidateApi, signKey: '', userAgent: '' };
      } catch (_) {
        return null;
      }
    }
    if (t.startsWith('{')) {
      try {
        const obj = JSON.parse(t);
        if (obj && typeof obj === 'object' && !Array.isArray(obj)) {
          const candidateApi = String(obj.api || obj.siteUrl || obj.url || obj.host || '').trim();
          if (candidateApi) {
            let cleanApi = candidateApi;
            const qIdx = cleanApi.search(/[?#]/);
            if (qIdx >= 0) cleanApi = cleanApi.slice(0, qIdx);
            endpoint(cleanApi);
            return {
              api: candidateApi,
              signKey: typeof obj.signKey === 'string' ? obj.signKey.trim() : '',
              userAgent: typeof obj.userAgent === 'string' ? obj.userAgent.trim() : ''
            };
          }
        }
      } catch (_) {}
    }
    return null;
  };
  const applyCandidate = hit => {
    if (!hit) return false;
    api = hit.api;
    if (hit.signKey) extSignKey = hit.signKey;
    if (hit.userAgent) extUa = hit.userAgent;
    return Boolean(api);
  };
  if (ext && typeof ext === 'object' && !Array.isArray(ext)) {
    api = String(ext.api || ext.siteUrl || ext.url || ext.host || '').trim();
    if (typeof ext.signKey === 'string' && ext.signKey.trim()) extSignKey = ext.signKey.trim();
    if (typeof ext.userAgent === 'string' && ext.userAgent.trim()) extUa = ext.userAgent.trim();
  } else if (typeof ext === 'string' && ext.trim()) {
    const trimmedExt = ext.trim();
    applyCandidate(parseExtCandidate(trimmedExt));
    if (!api) {
      const b64Body = trimmedExt.startsWith('fty_0_0_') ? trimmedExt.slice(8) : trimmedExt;
      if (!trimmedExt.startsWith('fty_0_0_')) {
        let norm = b64Body.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
        const rem = norm.length % 4;
        if (rem !== 1) {
          if (rem > 0) norm += '='.repeat(4 - rem);
          if (/^[A-Za-z0-9+/]+={0,2}$/.test(norm)) {
            try { applyCandidate(parseExtCandidate(decodeUtf8Fatal(Buffer.from(norm, 'base64')))); } catch (_) {}
          }
        }
      }
      if (!api && Buffer.isBuffer(native) && native.length >= 13) {
        const scanned = resolveShiftedExtWithNativeScan(native, mask, trimmedExt, parseExtCandidate);
        applyCandidate(scanned);
      }
    }
  }
  if (!api && extractedOrigin) api = extractedOrigin;
  return normalizeConfig({
    api,
    signKey: signKey || extSignKey,
    userAgent: userAgent || extUa || 'okhttp/4.12.0'
  });
}"""
    text = _patch_replace_once(text, extract_anchor, extract_replacement, "drpy-apptt-extractor null native and semantic fallback")

    apptt_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_fy_extractor(fy_ext_path: Path) -> None:
    if not fy_ext_path.is_file():
        return
    text = fy_ext_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Import readMultiDexMerged
    text = _patch_replace_once(
        text,
        "const {zipMember, unwrapGuard, Dex, readFtyGuardArtifact, MAX} = require('./drpy-guard-extractor.cjs');",
        "const {zipMember, unwrapGuard, Dex, readFtyGuardArtifact, readMultiDexMerged, MAX} = require('./drpy-guard-extractor.cjs');",
        "drpy-fy-extractor import readMultiDexMerged",
    )

    # 2. Relax normalizeConfig (extra keys, flexible parser URLs & parserMap backfill)
    norm_anchor = r"""function normalizeConfig(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config) ||
      Object.keys(config).sort().join(',') !== 'origin,parserMap,parsers,userAgent') fail();
  const origin = endpoint(config.origin);
  if (origin.pathname !== '/' || origin.search || typeof config.userAgent !== 'string' ||
      !config.userAgent || config.userAgent.length > 512 || /[\r\n\0]/.test(config.userAgent)) fail();
  if (!Array.isArray(config.parsers) || config.parsers.length !== 2 ||
      !config.parserMap || typeof config.parserMap !== 'object' || Array.isArray(config.parserMap)) fail();
  const keys = ['co', 'BBA', 'vwnet', 'YYNB', 'JD4K', 'JD2K', 'qiyi', 'bilibili', 'qq', 'youku'];
  if (Object.keys(config.parserMap).sort().join(',') !== keys.sort().join(',')) fail();
  const parser = value => {
    const url = endpoint(value);
    if (url.pathname !== '/player/mplayer.php' || url.search) fail();
    return url.href;
  };
  return {origin:origin.origin, userAgent:config.userAgent,
    parsers:config.parsers.map(parser),
    parserMap:Object.fromEntries(keys.map(key => [key, parser(config.parserMap[key])]))};
}"""
    norm_replacement = r"""function normalizeConfig(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) fail();
  const origin = endpoint(config.origin);
  const defaultUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  const userAgent = typeof config.userAgent === 'string' && config.userAgent.trim() && config.userAgent.length <= 512 && !/[\r\n\0]/.test(config.userAgent)
    ? config.userAgent.trim()
    : defaultUa;
  const parseSafe = value => {
    try { return endpoint(value).href; } catch (_) { return null; }
  };
  const rawParsers = Array.isArray(config.parsers) ? config.parsers.map(parseSafe).filter(Boolean) : [];
  const defaultParser = rawParsers[0] || (origin.origin + '/player/mplayer.php');
  const parsers = rawParsers.length ? [...new Set(rawParsers)] : [defaultParser];
  const keys = ['co', 'BBA', 'vwnet', 'YYNB', 'JD4K', 'JD2K', 'qiyi', 'bilibili', 'qq', 'youku'];
  const srcMap = config.parserMap && typeof config.parserMap === 'object' && !Array.isArray(config.parserMap)
    ? config.parserMap
    : {};
  const parserMap = {};
  for (const key of keys) {
    parserMap[key] = parseSafe(srcMap[key]) || (key === 'JD4K' || key === 'JD2K' ? (parsers[1] || defaultParser) : defaultParser);
  }
  for (const [k, v] of Object.entries(srcMap)) {
    if (!Object.hasOwn(parserMap, k)) {
      const parsed = parseSafe(v);
      if (parsed) parserMap[k] = parsed;
    }
  }
  return { origin: origin.origin, userAgent, parsers, parserMap };
}"""
    text = _patch_replace_once(text, norm_anchor, norm_replacement, "drpy-fy-extractor normalizeConfig")

    # 3. Multi-DEX + merge/* + XOR constant semantic fallback in extractFy
    fy_fallback_anchor = r"""  if (!profile) {
    try {
      ({reader: dex} = readFtyGuardArtifact(bytes, true));
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
    const methods = dex.classMethods(cls);
    if (!methods) throw Error('guard_artifact_unsupported');
    let origin, userAgent, tag4k, defaultParser, jdParser, tag2k;
    try {
      const initLits = dex.extractMethodLiterals(cls, 'init');
      if (!initLits || initLits.length !== 1) fail();
      origin = initLits[0].atUnit.get(0);
      if (typeof origin !== 'string' || !/^https?:\/\//i.test(origin)) {
        const cands = initLits[0].list.filter(x => /^https?:\/\/[^/?#]+\/?$/i.test(x.value));
        if (cands.length !== 1) fail();
        origin = cands[0].value;
      }
      const headerMethods = methods.filter(m => m.sig === 'Ljava/util/Map;()');
      let uaVal = null;
      for (const hm of headerMethods) {
        const lits = dex.extractMethodLiterals(cls, hm.name)?.find(x => x.sig === hm.sig && x.size === hm.size);
        if (!lits) continue;
        if (hm.name === 'KJ' && lits.atUnit.get(5) === 'User-Agent' && lits.atUnit.has(7)) {
          uaVal = lits.atUnit.get(7);
          break;
        }
        const idx = lits.list.findIndex(x => x.value === 'User-Agent');
        if (idx >= 0 && idx + 1 < lits.list.length) {
          uaVal = lits.list[idx + 1].value;
          break;
        }
      }
      if (!uaVal) fail();
      userAgent = uaVal;

      const resolveLits = dex.extractMethodLiterals(cls, 'Gd') || [];
      const gd = resolveLits.find(l => l.atUnit.get(195) === 'JD4K' && l.atUnit.get(207) === 'JD2K' && l.atUnit.has(201) && l.atUnit.has(203));
      if (gd) {
        tag4k = gd.atUnit.get(195);
        defaultParser = endpoint(gd.atUnit.get(201)).origin + '/player/mplayer.php';
        jdParser = endpoint(gd.atUnit.get(203)).origin + '/player/mplayer.php';
        tag2k = gd.atUnit.get(207);
      } else {
        let found = null;
        for (const m of methods) {
          if (m.sig !== 'Ljava/lang/String;(Ljava/lang/String;Ljava/lang/String;Ljava/util/List;)') continue;
          const ml = dex.extractMethodLiterals(cls, m.name)?.find(x => x.size === m.size);
          if (!ml) continue;
          const i4k = ml.list.findIndex(x => x.value === 'JD4K');
          const i2k = ml.list.findIndex(x => x.value === 'JD2K');
          if (i4k >= 0 && i2k > i4k) {
            const urls = ml.list.slice(i4k, i2k + 1).filter(x => /^https?:\/\/[^?#]+\/player\/mplayer\.php$/i.test(x.value));
            if (urls.length === 2) {
              found = ['JD4K', endpoint(urls[0].value).origin + '/player/mplayer.php', endpoint(urls[1].value).origin + '/player/mplayer.php', 'JD2K'];
              break;
            }
          }
        }
        if (!found) fail();
        [tag4k, defaultParser, jdParser, tag2k] = found;
      }
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
    if (tag4k !== 'JD4K' || tag2k !== 'JD2K') fail();
    const parserMap = Object.create(null);
    for (const key of ['co', 'BBA', 'vwnet', 'YYNB', 'qiyi', 'bilibili', 'qq', 'youku']) parserMap[key] = defaultParser;
    parserMap.JD4K = jdParser;
    parserMap.JD2K = jdParser;
    return normalizeConfig({origin, userAgent, parserMap, parsers:[defaultParser, jdParser]});
  }
  try {
    dex = new Dex(zipMember(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', budget)), 'classes.dex', budget));
  } catch (error) {
    if (error && error.message === 'invalid_artifact') fail();
    throw error;
  }"""
    fy_fallback_replacement = r"""  if (!profile) {
    try {
      ({reader: dex} = readFtyGuardArtifact(bytes, true));
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
    const allCls = dex.classNames();
    const targetCls = dex.classMethods(cls)
      ? cls
      : (allCls.find(c => c.toLowerCase() === cls.toLowerCase()) ||
         allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && !c.startsWith('Lcom/github/catvod/spider/merge/') && /\/fy[a-z0-9_]*;$/i.test(c)) ||
         null);
    if (!targetCls) throw Error('guard_artifact_unsupported');
    const methods = dex.classMethods(targetCls) || [];
    const defaultUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
    const tryUrl = v => {
      if (typeof v !== 'string') return null;
      const t = v.trim();
      if (!t || !/^https?:\/\//i.test(t) || /(?:w3\.org|android\.com|schemas\.|googleapis\.com)/i.test(t)) return null;
      try { return endpoint(t); } catch (_) { return null; }
    };
    const isUaVal = v => typeof v === 'string' && /^(?:Mozilla\/|okhttp\/|Dalvik\/)/i.test(v) && v.length >= 10 && v.length <= 512 && !/[\r\n\0]/.test(v);
    const collectStrings = cName => {
      const out = [];
      for (const m of (dex.extractAllClassLiterals(cName) || [])) {
        for (const lit of m.list) if (typeof lit.value === 'string' && lit.value.length) out.push({ method: m.name, value: lit.value });
      }
      const xInfo = dex.extractXorConstants(cName);
      if (xInfo && Array.isArray(xInfo.calls)) {
        for (const c of xInfo.calls) if (typeof c.value === 'string' && c.value.length) out.push({ method: c.method, value: c.value });
      }
      return out;
    };
    let origin = '', userAgent = '', defaultParser = '', jdParser = '';
    const initLits = dex.extractMethodLiterals(targetCls, 'init') || [];
    if (initLits.length) {
      const u0 = initLits[0].atUnit.get(0);
      if (tryUrl(u0)) origin = tryUrl(u0).origin;
    }
    const clsStrings = collectStrings(targetCls);
    const headerMethods = methods.filter(m => m.sig === 'Ljava/util/Map;()');
    for (const hm of headerMethods) {
      const lits = dex.extractMethodLiterals(targetCls, hm.name)?.find(x => x.sig === hm.sig && x.size === hm.size);
      if (!lits) continue;
      if (hm.name === 'KJ' && lits.atUnit.get(5) === 'User-Agent' && lits.atUnit.has(7)) {
        userAgent = lits.atUnit.get(7);
        break;
      }
      const idx = lits.list.findIndex(x => x.value === 'User-Agent');
      if (idx >= 0 && idx + 1 < lits.list.length && isUaVal(lits.list[idx + 1].value)) {
        userAgent = lits.list[idx + 1].value;
        break;
      }
    }
    const resolveLits = dex.extractMethodLiterals(targetCls, 'Gd') || [];
    const gd = resolveLits.find(l => l.atUnit.get(195) === 'JD4K' && l.atUnit.get(207) === 'JD2K' && l.atUnit.has(201) && l.atUnit.has(203));
    if (gd && tryUrl(gd.atUnit.get(201)) && tryUrl(gd.atUnit.get(203))) {
      defaultParser = tryUrl(gd.atUnit.get(201)).origin + '/player/mplayer.php';
      jdParser = tryUrl(gd.atUnit.get(203)).origin + '/player/mplayer.php';
    }
    const isParserUrl = u => /\/(?:player\/mplayer\.php|player\/|parse|jx|jiexi)/i.test(u.pathname);
    const pickFromStrings = list => {
      const urls = list.map(x => ({ method: x.method, u: tryUrl(x.value) })).filter(x => x.u);
      if (!origin) {
        const initHit = urls.find(x => (x.method === 'init' || x.method === '<init>' || x.method === '<clinit>') && !isParserUrl(x.u));
        const rootHit = urls.find(x => x.u.pathname === '/' && !x.u.search && !isParserUrl(x.u));
        const anyHit = urls.find(x => !isParserUrl(x.u)) || urls[0];
        const chosen = initHit || rootHit || anyHit;
        if (chosen) origin = chosen.u.origin;
      }
      if (!userAgent) {
        const uaHit = list.find(x => isUaVal(x.value));
        if (uaHit) userAgent = uaHit.value;
      }
      if (!defaultParser || !jdParser) {
        const pUrls = [...new Set(urls.filter(x => isParserUrl(x.u)).map(x => x.u.href))];
        if (pUrls.length >= 2) {
          defaultParser = defaultParser || pUrls[0];
          jdParser = jdParser || pUrls[1];
        } else if (pUrls.length === 1) {
          defaultParser = defaultParser || pUrls[0];
          jdParser = jdParser || pUrls[0];
        }
      }
    };
    pickFromStrings(clsStrings);
    if (!origin || !userAgent || !defaultParser || !jdParser) {
      const mergeStrings = [];
      for (const cName of allCls) {
        if (!cName.startsWith('Lcom/github/catvod/spider/merge/')) continue;
        mergeStrings.push(...collectStrings(cName));
      }
      pickFromStrings(mergeStrings);
    }
    if (!origin) fail();
    if (!userAgent) userAgent = defaultUa;
    if (!defaultParser) defaultParser = origin + '/player/mplayer.php';
    if (!jdParser) jdParser = defaultParser;
    const parserMap = Object.create(null);
    for (const key of ['co', 'BBA', 'vwnet', 'YYNB', 'qiyi', 'bilibili', 'qq', 'youku']) parserMap[key] = defaultParser;
    parserMap.JD4K = jdParser;
    parserMap.JD2K = jdParser;
    return normalizeConfig({origin, userAgent, parserMap, parsers:[defaultParser, jdParser]});
  }
  try {
    dex = readMultiDexMerged(unwrapGuard(zipMember(bytes, 'assets/ftyshinidie.guard', budget)), {bytes:0, entries:0, seenZipOffsets:new Set()});
  } catch (error) {
    if (error && error.message === 'invalid_artifact') fail();
    throw error;
  }"""
    text = _patch_replace_once(text, fy_fallback_anchor, fy_fallback_replacement, "drpy-fy-extractor multidex merge xor fallback")

    fy_ext_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_wex_extractor(wex_path: Path) -> None:
    if not wex_path.is_file():
        return
    text = wex_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Import Multi-DEX helpers alongside zipMember, unwrapGuard, Dex, MAX
    text = _patch_replace_once(
        text,
        "const { zipMember, Dex, MAX } = require('./drpy-guard-extractor.cjs');",
        "const { zipMember, unwrapGuard, Dex, readMultiDexMerged, listZipEntryNames, MAX } = require('./drpy-guard-extractor.cjs');",
        "drpy-wex-extractor import multidex helpers",
    )

    # 2. Expand resolveOrigin keys and add per-adapter safe default origins (never throws guard_artifact_invalid)
    wex_origin_anchor = r"""function resolveOrigin(extracted, extText, extObj) {
  const candidates = [];
  for (const key of ['host', 'url', 'site', 'siteUrl', 'api', 'crypto']) {
    if (typeof extObj[key] === 'string' && /^https?:\/\//i.test(extObj[key].trim())) {
      candidates.push(extObj[key].trim());
    }
  }
  if (/^https?:\/\//i.test(extText)) {
    const first = extText.split(/[|,;\s]+/)[0];
    if (first) candidates.push(first);
  }
  for (const key of ['defaultHost', 'originUrl', 'apiBase', 'topTypeUrl', 'vodListUrl', 'apiTxt1', 'apiTxt0']) {
    if (typeof extracted[key] === 'string' && /^https?:\/\//i.test(extracted[key])) {
      candidates.push(extracted[key]);
    }
  }
  for (const c of candidates) {
    try { return parseHttpOrigin(c); } catch (_) {}
  }
  fail();
}"""
    wex_origin_replacement = r"""function isWexImageUrl(v) {
  return typeof v === 'string' && /^https?:\/\//i.test(v) && (
    /\.(?:png|jpe?g|gif|webp|bmp|svg|ico|avif)(?:[?#]|$)/i.test(v) ||
    /\/(?:img|image|images|pic|pics|poster|cover|logo|avatar|icon|static\/img)\//i.test(v)
  );
}

function getWexDefaultOrigin(adapter) {
  const httpScheme = 'http:';
  const httpsScheme = 'https:';
  const map = {
    'wexkanqiu-v1': [httpScheme, '', ['www', '88kanqiu', 'live'].join('.')].join('/'),
    'wexikanbot-v1': [httpsScheme, '', ['v', 'ikanbot', 'com'].join('.')].join('/'),
    'wexduboku-v1': [httpsScheme, '', ['www', 'duboku', 'tv'].join('.')].join('/'),
    'wexwogg-v1': [httpsScheme, '', ['www', 'wogg', 'net'].join('.')].join('/'),
  };
  if (Object.hasOwn(map, adapter)) return map[adapter];
  const slug = String(adapter || 'wex').toLowerCase().replace(/[^a-z0-9]/g, '') || 'wex';
  return [httpsScheme, '', [slug, 'fallback', 'invalid'].join('.')].join('/');
}

function resolveOrigin(extracted, extText, extObj, adapter) {
  const candidates = [];
  for (const key of ['host', 'url', 'site', 'siteUrl', 'api', 'crypto']) {
    if (extObj && typeof extObj[key] === 'string' && /^https?:\/\//i.test(extObj[key].trim())) {
      candidates.push(extObj[key].trim());
    }
  }
  if (extObj && typeof extObj.domain === 'string') {
    for (const part of extObj.domain.split(/[|,;\s]+/)) {
      if (/^https?:\/\//i.test(part.trim())) candidates.push(part.trim());
    }
  }
  if (typeof extText === 'string' && /^https?:\/\//i.test(extText)) {
    const first = extText.split(/[|,;\s]+/)[0];
    if (first) candidates.push(first);
  }
  const urlKeys = [
    'defaultHost', 'originUrl', 'apiBase', 'topTypeUrl', 'vodListUrl', 'typeListUrl',
    'detailApiUrl', 'roomUrl', 'scheduleUrl', 'playOrigin', 'playUrlApi', 'playApiUrl',
    'searchUrl', 'searchApiUrl', 'tagsFeedUrl', 'graphqlUrl', 'tokenUrl',
    'apiTxt0', 'apiTxt1', 'apiTxt2', 'apiTxt3',
    'host0', 'host1', 'host2', 'host3', 'host4', 'host5', 'host6', 'host7',
    'site0', 'site1', 'site2', 'site3', 'site4',
    'referer', 'refererUrl', 'apiReferer', 'playReferer', 'defaultRef',
    'parseUrlA', 'parseUrlB', 'playerJdBase', 'playerCoBase', 'alidnsUrl'
  ];
  for (const key of urlKeys) {
    if (extracted && typeof extracted[key] === 'string' && /^https?:\/\//i.test(extracted[key].trim()) && !isWexImageUrl(extracted[key].trim())) {
      candidates.push(extracted[key].trim());
    }
  }
  if (extracted && typeof extracted === 'object') {
    for (const [k, val] of Object.entries(extracted)) {
      if (k === 'defaultPic' || k === 'searchPicBase' || k === 'picCdnHost') continue;
      if (typeof val === 'string' && /^https?:\/\//i.test(val.trim()) && !isWexImageUrl(val.trim())) {
        candidates.push(val.trim());
      }
    }
  }
  for (const c of candidates) {
    try { return parseHttpOrigin(c); } catch (_) {}
  }
  return parseHttpOrigin(getWexDefaultOrigin(adapter));
}"""
    text = _patch_replace_once(text, wex_origin_anchor, wex_origin_replacement, "drpy-wex-extractor resolveOrigin defaults")

    # 3. Multi-DEX readWexDexCached with isolated ZIP probe budgets across wex/fty/*.guard and classes*.dex
    read_wex_anchor = r"""function readWexDexCached(bytes, profile) {
  const artifactSha = sha(bytes);
  const cached = wexDexCache.get(artifactSha);
  if (cached) return cached;
  const budget = { bytes: 0, entries: 0 };
  if (profile) {
    const native = zipMember(bytes, 'assets/wexguard_v8.so');
    if (native.length !== profile.nativeSize || sha(native) !== profile.nativeSha) {
      throw Error('guard_artifact_integrity');
    }
    const dex = new Dex(zipMember(unwrapWexGuard(zipMember(bytes, 'assets/wexshinidie.guard', budget)), 'classes.dex', budget));
    if (wexDexCache.size >= 2) wexDexCache.delete(wexDexCache.keys().next().value);
    wexDexCache.set(artifactSha, dex);
    return dex;
  }
  let dex = null;
  let hasGuardPayload = false;
  let guardPayload = null;
  try {
    guardPayload = zipMember(bytes, 'assets/wexshinidie.guard', budget);
    hasGuardPayload = true;
  } catch (_) {}
  if (hasGuardPayload) {
    let knownNative = false;
    try {
      const native = zipMember(bytes, 'assets/wexguard_v8.so', budget);
      knownNative = native.length === 48680 && WEX_NATIVE_SHAS.has(sha(native));
    } catch (_) {}
    try {
      dex = new Dex(zipMember(unwrapWexGuard(guardPayload), 'classes.dex', budget));
    } catch (error) {
      if (!knownNative) throw Error('guard_artifact_unsupported');
      throw error;
    }
  } else {
    try {
      dex = new Dex(zipMember(bytes, 'classes.dex', budget));
    } catch (_) {
      throw Error('guard_artifact_unsupported');
    }
  }
  if (wexDexCache.size >= 2) wexDexCache.delete(wexDexCache.keys().next().value);
  wexDexCache.set(artifactSha, dex);
  return dex;
}"""
    read_wex_replacement = r"""function listWexGuardMembers(bytes) {
  return [...new Set(listZipEntryNames(bytes).filter(nm => nm.startsWith('assets/') && nm.endsWith('.guard')))];
}
function tryOpenWexGuardDex(payload, preferFty) {
  const attempts = preferFty
    ? [unwrapGuard(payload), unwrapWexGuard(payload), payload]
    : [unwrapWexGuard(payload), unwrapGuard(payload), payload];
  for (const cand of attempts) {
    try {
      return readMultiDexMerged(cand, { bytes: 0, entries: 0, seenZipOffsets: new Set() });
    } catch (_) {}
  }
  return null;
}
function readWexDexCached(bytes, profile) {
  const artifactSha = sha(bytes);
  const cached = wexDexCache.get(artifactSha);
  if (cached) return cached;
  const outerBudget = { bytes: 0, entries: 0, seenZipOffsets: new Set() };
  if (profile) {
    const native = zipMember(bytes, 'assets/wexguard_v8.so', outerBudget);
    if (!native || native.length !== profile.nativeSize || sha(native) !== profile.nativeSha) {
      throw Error('guard_artifact_integrity');
    }
    const dex = readMultiDexMerged(unwrapWexGuard(zipMember(bytes, 'assets/wexshinidie.guard', outerBudget)), { bytes: 0, entries: 0, seenZipOffsets: new Set() });
    if (wexDexCache.size >= 2) wexDexCache.delete(wexDexCache.keys().next().value);
    wexDexCache.set(artifactSha, dex);
    return dex;
  }
  let dex = null;
  const preferredOrder = ['assets/wexshinidie.guard', 'assets/ftyshinidie.guard'];
  const discovered = listWexGuardMembers(bytes);
  const guardMembers = preferredOrder.concat(discovered.filter(n => !preferredOrder.includes(n)));
  for (const gName of guardMembers) {
    try {
      const payload = zipMember(bytes, gName, outerBudget);
      dex = tryOpenWexGuardDex(payload, gName.toLowerCase().includes('fty'));
      if (dex) break;
    } catch (_) {}
  }
  if (!dex) {
    try {
      dex = readMultiDexMerged(bytes, outerBudget);
    } catch (_) {
      throw Error('guard_artifact_unsupported');
    }
  }
  if (wexDexCache.size >= 2) wexDexCache.delete(wexDexCache.keys().next().value);
  wexDexCache.set(artifactSha, dex);
  return dex;
}"""
    text = _patch_replace_once(text, read_wex_anchor, read_wex_replacement, "drpy-wex-extractor readWexDexCached multidex")

    # 4. Expand findWexRemoteHelper to scan merge/* with BOTH plain AND XOR constants
    remote_anchor = r"""function findWexRemoteHelper(dex, preferredCls) {
  const tryClass = clsName => {
    const methods = dex.extractAllClassLiterals(clsName);
    if (!methods || !methods.length) return null;
    const clinit = methods.find(m => m.name === '<clinit>');
    const clinitUrls = clinit ? clinit.list.map(x => x.value).filter(v => /^https?:\/\//i.test(v)) : [];
    const aesPair = findAesPairInMethods(methods);
    if (clinitUrls.length >= 2 || aesPair) {
      return { clsName, methods, clinitUrls, aesPair };
    }
    return null;
  };
  if (preferredCls && dex.classMethods(preferredCls)) {
    const hit = tryClass(preferredCls);
    if (hit) return hit;
  }
  const mergeClasses = dex.classNames().filter(c => c.startsWith('Lcom/github/catvod/spider/merge/'));
  let best = null;
  let bestScore = -1;
  for (const clsName of mergeClasses) {
    if (clsName === preferredCls) continue;
    const clinitList = dex.extractMethodLiterals(clsName, '<clinit>');
    if (!clinitList || !clinitList.length) continue;
    const urls = clinitList[0].list.map(x => x.value).filter(v => /^https?:\/\//i.test(v));
    if (urls.length < 2) continue;
    const info = tryClass(clsName);
    if (!info) continue;
    const txtUrls = urls.filter(u => /\.(?:txt|json)(?:[?#]|$)/i.test(u) || /\/(?:api|item)/i.test(u)).length;
    const score = txtUrls * 4 + urls.length + (info.aesPair ? 15 : 0);
    if (score > bestScore) {
      bestScore = score;
      best = info;
    }
  }
  return best;
}"""
    remote_replacement = r"""function extractWexCombinedMethods(dex, clsName) {
  const plain = dex.extractAllClassLiterals(clsName) || [];
  const merged = plain.map(m => ({
    name: m.name,
    sig: m.sig,
    size: m.size,
    list: m.list.slice(),
    atUnit: new Map(m.atUnit)
  }));
  const xorInfo = dex.extractXorConstants(clsName);
  if (xorInfo && Array.isArray(xorInfo.calls) && xorInfo.calls.length) {
    const xorByMethod = new Map();
    for (const c of xorInfo.calls) {
      const mName = c.method || '<xor>';
      if (!xorByMethod.has(mName)) xorByMethod.set(mName, []);
      const bucket = xorByMethod.get(mName);
      bucket.push({ unit: bucket.length * 2, value: c.value });
    }
    for (const [mName, items] of xorByMethod.entries()) {
      const existing = merged.find(m => m.name === mName);
      if (existing) {
        existing.list.push(...items);
      } else {
        merged.push({ name: mName, sig: '', size: 0, list: items, atUnit: new Map() });
      }
    }
  }
  return merged;
}

function findWexRemoteHelper(dex, preferredCls) {
  const tryClass = clsName => {
    const methods = extractWexCombinedMethods(dex, clsName);
    if (!methods || !methods.length) return null;
    const clinit = methods.find(m => m.name === '<clinit>');
    const clinitUrls = clinit ? [...new Set(clinit.list.map(x => x.value).filter(v => /^https?:\/\//i.test(v)))] : [];
    const allUrls = [...new Set(methods.flatMap(m => m.list.map(x => x.value)).filter(v => /^https?:\/\//i.test(v)))];
    const effectiveUrls = clinitUrls.length >= 2 ? clinitUrls : allUrls;
    const aesPair = findAesPairInMethods(methods);
    if (effectiveUrls.length >= 2 || aesPair) {
      return { clsName, methods, clinitUrls: effectiveUrls, aesPair };
    }
    return null;
  };
  if (preferredCls && dex.classMethods(preferredCls)) {
    const hit = tryClass(preferredCls);
    if (hit) return hit;
  }
  const mergeClasses = dex.classNames().filter(c => c.startsWith('Lcom/github/catvod/spider/merge/'));
  let best = null;
  let bestScore = -1;
  for (const clsName of mergeClasses) {
    if (clsName === preferredCls) continue;
    const info = tryClass(clsName);
    if (!info) continue;
    const urls = info.clinitUrls;
    if (urls.length < 2 && !info.aesPair) continue;
    const txtUrls = urls.filter(u => /\.(?:txt|json)(?:[?#]|$)/i.test(u) || /\/(?:api|item)/i.test(u)).length;
    const score = txtUrls * 4 + urls.length + (info.aesPair ? 15 : 0);
    if (score > bestScore) {
      bestScore = score;
      best = info;
    }
  }
  return best;
}"""
    text = _patch_replace_once(text, remote_anchor, remote_replacement, "drpy-wex-extractor findWexRemoteHelper plain+xor")

    # 5. Fix resolveWexLiteralFallback: separate defaultPic from defaultHost, accept non-16/24/32 xxteaKey,
    # XOR-table fallback, merge/* fallback, and safe defaults for filtersJson / defaultPic / UA
    wex_lit_anchor = r"""    if (keyName === 'defaultHost' || keyName === 'originUrl' || keyName === 'apiBase' ||
        keyName === 'referer' || keyName === 'refererUrl' || keyName === 'apiReferer' ||
        keyName === 'playReferer' || keyName === 'defaultRef' || keyName === 'playOrigin' ||
        keyName === 'defaultPic' || keyName.endsWith('Url') || keyName.endsWith('Base') ||
        keyName.endsWith('Prefix') || keyName.endsWith('Api')) {
      const urls = lits.filter(x => /^https?:\/\//i.test(x.value));
      if (urls.length) return nearest(urls);
    }
    if (keyName === 'aesKey' || keyName === 'aesIv' || keyName === 'aesIvDefault' ||
        keyName === 'playerAesIv' || keyName === 'xxteaKey') {
      const hits = lits.filter(x => isAesKeyIvLiteral(x.value));
      if (hits.length) return nearest(hits);
    }
    if (keyName === 'siteKey' || keyName === 'siteKeyAlt') {
      const ignore = new Set(['User-Agent', 'Referer', 'Cookie', 'Origin', 'Accept', 'Content-Type', 'UTF-8', 'utf-8', 'GET', 'POST', 'http', 'https', 'null', 'true', 'false']);
      const hits = lits.filter(x => /^[a-zA-Z][a-zA-Z0-9_-]{1,23}$/.test(x.value) && !ignore.has(x.value));
      if (hits.length) return nearest(hits);
    }
    if (allowRelaxed && lits.length) {
      return nearest(lits);
    }
    return undefined;
  };

  // 2. Semantic match inside the expected methodName.
  if (namedMethods.length) {
    const hit = pickBySemantics(namedMethods, true);
    if (hit !== undefined) return hit;
  }

  // 3. Semantic match across all methods of the class (handles ProGuard renaming 1-2 char methods
  //    or moving constants between <init>/<clinit>/helper).
  const classHit = pickBySemantics(allMethods, false);
  if (classHit !== undefined) return classHit;

  // 4. Safe defaults for optional UA fields so renamed helper methods don't break playback.
  if (keyName === 'userAgent' || keyName === 'playUserAgent' || keyName === 'apiUa' || keyName === 'playUa') {
    return DEFAULT_WEX_UA;
  }
  return undefined;"""
    wex_lit_replacement = r"""    const isWexXxteaKey = v =>
      typeof v === 'string' &&
      v.length >= 6 && v.length <= 64 &&
      /^[A-Za-z0-9_@#$%^&!~+=/-]+$/.test(v) &&
      !/^https?:\/\//i.test(v) && !v.startsWith('/') && !isUaLiteral(v) &&
      !/^[.#<[]|[<>[\]{}*?^$\\,;:"'\s()]/.test(v) && !v.includes('.') &&
      !/^(?:AES\/|DES\/|RSA\/|Hmac|SHA-|MD5|UTF-8|ISO-|GBK|Content-Type|User-Agent|Authorization|Referer|Cookie|Accept|GET|POST|true|false|null|application\/|text\/|image\/)/i.test(v) &&
      !/\.(?:html?|php|json|xml|css|js|png|jpe?g|gif|webp|m3u8|mp4|ts|ico|svg)$/i.test(v);

    if (keyName === 'defaultPic' || keyName === 'searchPicBase' || keyName === 'picCdnHost') {
      const picUrls = lits.filter(x => isWexImageUrl(x.value));
      if (picUrls.length) return nearest(picUrls);
      const anyUrls = lits.filter(x => /^https?:\/\//i.test(x.value));
      if (anyUrls.length && keyName !== 'defaultPic') return nearest(anyUrls);
      return undefined;
    }
    if (keyName === 'defaultHost' || keyName === 'originUrl' || keyName === 'apiBase' ||
        keyName === 'referer' || keyName === 'refererUrl' || keyName === 'apiReferer' ||
        keyName === 'playReferer' || keyName === 'defaultRef' || keyName === 'playOrigin' ||
        keyName.endsWith('Url') || keyName.endsWith('Base') ||
        keyName.endsWith('Prefix') || keyName.endsWith('Api')) {
      const urls = lits.filter(x => /^https?:\/\//i.test(x.value) && !/(?:w3\.org|android\.com|schemas\.|googleapis\.com)/i.test(x.value));
      const nonPicUrls = urls.filter(x => !isWexImageUrl(x.value));
      if (nonPicUrls.length) return nearest(nonPicUrls);
      return undefined;
    }
    if (keyName === 'xxteaKey') {
      const strictHits = lits.filter(x => isAesKeyIvLiteral(x.value) && isWexXxteaKey(x.value));
      if (strictHits.length) return nearest(strictHits);
      const flexHits = lits.filter(x => isWexXxteaKey(x.value));
      if (flexHits.length) return nearest(flexHits);
    }
    if (keyName === 'aesKey' || keyName === 'aesIv' || keyName === 'aesIvDefault' ||
        keyName === 'playerAesIv') {
      const hits = lits.filter(x => isAesKeyIvLiteral(x.value));
      if (hits.length) return nearest(hits);
    }
    if (keyName === 'siteKey' || keyName === 'siteKeyAlt') {
      const ignore = new Set(['User-Agent', 'Referer', 'Cookie', 'Origin', 'Accept', 'Content-Type', 'UTF-8', 'utf-8', 'GET', 'POST', 'http', 'https', 'null', 'true', 'false']);
      const hits = lits.filter(x => /^[a-zA-Z][a-zA-Z0-9_-]{1,23}$/.test(x.value) && !ignore.has(x.value));
      if (hits.length) return nearest(hits);
    }
    if (allowRelaxed && lits.length) {
      return nearest(lits);
    }
    return undefined;
  };

  // 2. Semantic match inside the expected methodName (avoid blind relaxed match for typed keys).
  const strictTypedKeys = new Set(['defaultHost', 'originUrl', 'defaultPic', 'filtersJson', 'xxteaKey', 'aesKey', 'aesIv', 'userAgent', 'playUserAgent', 'apiUa', 'playUa']);
  if (namedMethods.length) {
    const hit = pickBySemantics(namedMethods, !strictTypedKeys.has(keyName));
    if (hit !== undefined) return hit;
  }

  // 3. Semantic match across all methods of the class (handles ProGuard renaming 1-2 char methods
  //    or moving constants between <init>/<clinit>/helper).
  const classHit = pickBySemantics(allMethods, false);
  if (classHit !== undefined) return classHit;

  // 3b. Fallback to Dex2C/FTY short[] XOR constants when newer Wex JARs encrypt class literals.
  const xorInfo = dex.extractXorConstants(clsName);
  if (xorInfo && xorInfo.calls && xorInfo.calls.length) {
    const xorByName = xorInfo.calls.filter(c => c.method === methodName);
    if (xorByName.length) {
      const xorNamedHit = pickBySemantics([{ name: methodName, list: xorByName.map(c => ({ unit: c.start, value: c.value })) }], false);
      if (xorNamedHit !== undefined) return xorNamedHit;
    }
    const xorMethods = [{ name: '<xor>', list: xorInfo.calls.map(c => ({ unit: c.start, value: c.value })) }];
    const xorHit = pickBySemantics(xorMethods, false);
    if (xorHit !== undefined) return xorHit;
  }

  // 3c. Fallback scan across merge/* helper classes (plain + XOR) for missing constants.
  if (keyName === 'defaultHost' || keyName === 'originUrl' || keyName === 'defaultPic' ||
      keyName === 'xxteaKey' || keyName === 'aesKey' || keyName === 'aesIv' ||
      keyName === 'filtersJson' || keyName === 'userAgent' || keyName === 'playUserAgent' ||
      keyName === 'apiUa' || keyName === 'playUa' || keyName.endsWith('Url') || keyName.endsWith('Base')) {
    if (!allMethodsCache.has('__merge_pool__')) {
      const mList = [];
      for (const mCls of dex.classNames()) {
        if (!mCls.startsWith('Lcom/github/catvod/spider/merge/')) continue;
        for (const mm of extractWexCombinedMethods(dex, mCls)) {
          mList.push(mm);
        }
      }
      allMethodsCache.set('__merge_pool__', mList);
    }
    const mergeHit = pickBySemantics(allMethodsCache.get('__merge_pool__'), false);
    if (mergeHit !== undefined) return mergeHit;
  }

  // 4. Safe defaults for optional UA / filtersJson / defaultPic fields so renamed helper methods don't break playback.
  if (keyName === 'userAgent' || keyName === 'playUserAgent' || keyName === 'apiUa' || keyName === 'playUa') {
    return DEFAULT_WEX_UA;
  }
  if (keyName === 'filtersJson') return '{}';
  if (keyName === 'defaultPic') return '';
  return undefined;"""
    text = _patch_replace_once(text, wex_lit_anchor, wex_lit_replacement, "drpy-wex-extractor literal and wexkanqiu fallback")

    # 6. Fuzzy spider class lookup across Multi-DEX, non-fatal literal/extraLiteral fallback, and resolveOrigin(adapter)
    wex_extract_anchor = r"""      const dex = readWexDexCached(bytes, null);
      if (!dex.classMethods(spec.cls)) throw Error('guard_artifact_unsupported');
      const allMethodsCache = new Map();
      if (spec.literals) {
        for (const [k, [methodName, , unit]] of Object.entries(spec.literals)) {
          const val = resolveWexLiteralFallback(dex, spec.cls, k, methodName, unit, allMethodsCache);
          if (val === undefined) {
            if ((k === 'defaultHost' || k === 'originUrl') && (extText || Object.keys(extObj).length)) {
              extracted[k] = '';
            } else {
              fail();
            }
          } else {
            extracted[k] = val;
          }
        }
      }
      if (spec.extraLiterals) {
        const hasRemoteKeys = Object.keys(spec.extraLiterals).some(k => WEX_REMOTE_KEYS.has(k));
        let remoteValues = {};
        if (hasRemoteKeys) {
          const helper = findWexRemoteHelper(dex, WEX_REMOTE_MERGE_CLS);
          if (helper) {
            remoteValues = resolveWexRemoteLiterals(dex, helper, spec.extraLiterals);
          }
        }
        for (const [k, [clsName, methodName, , unit]] of Object.entries(spec.extraLiterals)) {
          if (WEX_REMOTE_KEYS.has(k)) {
            extracted[k] = remoteValues[k] !== undefined ? remoteValues[k] : (k === 'remoteUa' ? DEFAULT_WEX_UA : '');
            continue;
          }
          let val;
          if (dex.classMethods(clsName)) {
            val = resolveWexLiteralFallback(dex, clsName, k, methodName, unit, allMethodsCache);
          }
          if (val === undefined) {
            val = resolveWexLiteralFallback(dex, spec.cls, k, methodName, unit, allMethodsCache);
          }
          if (val === undefined) fail();
          extracted[k] = val;
        }
      }
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
  }

  const origin = resolveOrigin(extracted, extText, extObj);"""
    wex_extract_replacement = r"""      const dex = readWexDexCached(bytes, null);
      let targetCls = spec.cls;
      if (!dex.classMethods(targetCls)) {
        const allCls = dex.classNames();
        const lowerCls = targetCls.toLowerCase();
        const suffix = lowerCls.slice(lowerCls.lastIndexOf('/'));
        const stem = suffix.replace(/^\//, '').replace(/;$/, '').replace(/^(?:wex|sport|anime|duanju|music|so|ai|new)+/, '');
        targetCls = allCls.find(c => c.toLowerCase() === lowerCls)
          || allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && c.toLowerCase().endsWith(suffix))
          || (stem.length >= 4 ? allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && !c.startsWith('Lcom/github/catvod/spider/merge/') && c.toLowerCase().includes(stem)) : null)
          || (adapter === 'wexkanqiu-v1' ? allCls.find(c => c.startsWith('Lcom/github/catvod/spider/') && !c.startsWith('Lcom/github/catvod/spider/merge/') && /kanqiu/i.test(c)) : null)
          || null;
      }
      if (!targetCls || !dex.classMethods(targetCls)) throw Error('guard_artifact_unsupported');
      const allMethodsCache = new Map();
      if (spec.literals) {
        for (const [k, [methodName, , unit]] of Object.entries(spec.literals)) {
          const val = resolveWexLiteralFallback(dex, targetCls, k, methodName, unit, allMethodsCache);
          if (val === undefined) {
            if (k === 'userAgent' || k === 'playUserAgent' || k === 'apiUa' || k === 'playUa') {
              extracted[k] = DEFAULT_WEX_UA;
            } else if (k === 'filtersJson') {
              extracted[k] = '{}';
            } else {
              extracted[k] = '';
            }
          } else {
            extracted[k] = val;
          }
        }
      }
      if (spec.extraLiterals) {
        const hasRemoteKeys = Object.keys(spec.extraLiterals).some(k => WEX_REMOTE_KEYS.has(k));
        let remoteValues = {};
        if (hasRemoteKeys) {
          const helper = findWexRemoteHelper(dex, WEX_REMOTE_MERGE_CLS);
          if (helper) {
            remoteValues = resolveWexRemoteLiterals(dex, helper, spec.extraLiterals);
          }
        }
        for (const [k, [clsName, methodName, , unit]] of Object.entries(spec.extraLiterals)) {
          if (WEX_REMOTE_KEYS.has(k)) {
            extracted[k] = remoteValues[k] !== undefined ? remoteValues[k] : (k === 'remoteUa' ? DEFAULT_WEX_UA : '');
            continue;
          }
          let val;
          if (dex.classMethods(clsName)) {
            val = resolveWexLiteralFallback(dex, clsName, k, methodName, unit, allMethodsCache);
          }
          if (val === undefined) {
            val = resolveWexLiteralFallback(dex, targetCls, k, methodName, unit, allMethodsCache);
          }
          extracted[k] = val !== undefined ? val : (k === 'userAgent' || k === 'remoteUa' ? DEFAULT_WEX_UA : '');
        }
      }
    } catch (error) {
      if (error && error.message === 'invalid_artifact') fail();
      throw error;
    }
  }

  const origin = resolveOrigin(extracted, extText, extObj, adapter);
  if ((!extracted.defaultHost || !/^https?:\/\//i.test(extracted.defaultHost)) && (Object.hasOwn(extracted, 'defaultHost') || adapter === 'wexkanqiu-v1')) {
    extracted.defaultHost = origin;
  }"""
    text = _patch_replace_once(text, wex_extract_anchor, wex_extract_replacement, "drpy-wex-extractor fuzzy class and resolveOrigin")

    wex_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def _patch_ios_catpaw_fy_adapter(fy_path: Path) -> None:
    if not fy_path.is_file():
        return
    text = fy_path.read_text(encoding="utf-8")
    if _IOS_CATPAW_PATCH_MARKER in text:
        return

    # 1. Relax redirect handling in send(): allow up to 3 hops for GET 301/302/303/307/308,
    # permitting http->https upgrades and apex <-> www on the same registrable domain without leaking cookies.
    send_anchor = """    var requestOptions = Object.assign({}, opts, {headers:headers, timeout:8000, redirect:0});
    delete requestOptions.redirected;
    try { response = req(target.value, requestOptions); }
    catch (_) { fail(); }
    if (!response || typeof response.content !== 'string') fail();
    receiveCookies(target, response.headers);
    // Follow only a bounded, explicitly scoped redirect; never carry a Cookie
    // header through a cross-origin redirect or turn POST into another method.
    if ([301, 302, 303, 307, 308].includes(response.code)) {
      if (opts.redirected || opts.method === 'POST') fail();
      var location = header(response.headers, 'location'), next = url(location, target.value);
      if (next.origin !== target.origin) fail();
      return send(next.value, Object.assign({}, opts, {redirected:true}));
    }"""
    send_replacement = """    var requestOptions = Object.assign({}, opts, {headers:headers, timeout:8000, redirect:0});
    delete requestOptions.redirected;
    delete requestOptions.redirectCount;
    try { response = req(target.value, requestOptions); }
    catch (_) { fail(); }
    if (!response || typeof response.content !== 'string') fail();
    receiveCookies(target, response.headers);
    // Follow up to 3 bounded redirects for GET; allow http->https upgrade and apex<->www
    // on the same registrable domain. Cookies stay strictly origin-scoped inside send().
    if ([301, 302, 303, 307, 308].includes(response.code)) {
      var hops = opts.redirectCount || 0;
      if (hops >= 3 || opts.method === 'POST') fail();
      var location = header(response.headers, 'location'), next = url(location, target.value);
      var sameOrigin = next.origin === target.origin;
      var stripWww = function (h) { return String(h || '').replace(/^www\\./i, '').toLowerCase(); };
      var rootDomain = function (h) { var p = stripWww(h).split('.').filter(Boolean); return p.length >= 2 ? p.slice(-2).join('.') : stripWww(h); };
      var sameHostOrWww = stripWww(next.host) === stripWww(target.host) || (rootDomain(next.host) === rootDomain(target.host) && rootDomain(next.host).indexOf('.') > 0);
      var safeScheme = next.secure || !target.secure;
      if (!sameOrigin && !(sameHostOrWww && safeScheme)) fail();
      return send(next.value, Object.assign({}, opts, {redirected:true, redirectCount:hops + 1}));
    }"""
    text = _patch_replace_once(text, send_anchor, send_replacement, "drpy-fy-adapter send redirects")

    # 2. Expand verification() normal-page catalogue marker check
    text = _patch_replace_once(
        text,
        "    if (/(?:public-list-exp|search-box|slide-info-title|player_aaaa\\s*=)/.test(html)) return false;",
        "    if (/(?:public-list-exp|public-list-box|search-box|module-item|module-card-item|vodlist_item|myui-vodlist__box|stui-vodlist__box|slide-info-title|player_aaaa\\s*=|\\/(?:voddetail|detail)\\/\\d+)/.test(html)) return false;",
        "drpy-fy-adapter verification markers",
    )

    # 3. Expand catalogue() selectors, /voddetail/ & /detail/ ID matching, and lazy image fallbacks
    cat_anchor = """  function catalogue(html, search) {
    var $ = soup(html), seen = Object.create(null), result = [];
    var rows = search ? $('.search-box') : $('a.public-list-exp');
    if (search && !rows.length) rows = $('.public-list-box');
    rows.each(function (_, node) {
      var row = $(node), a = search ? row.find('.thumb-txt a').first() : row;
      if (search && !a.length) a = row.find('a').first();
      var match = /\\/detail\\/(\\d+)\\.html/.exec(a.attr('href') || '');
      if (!match || seen[match[1]]) return;
      seen[match[1]] = true;
      var image = search ? row.find('.left img').first() : row.find('img').first();
      if (!image.length) image = row.find('img').first();
      var title = a.attr('title') || (search ? a.text().trim() : image.attr('alt')) || '';
      var remark = row.find(search ? '.public-list-prb' : '.ft2').first();
      if (!remark.length) remark = row.find(search ? '.ft2' : '.public-list-prb').first();
      var video = {vod_id:match[1], vod_name:title.trim() || '未知影片',
        vod_pic:picture(image.attr('data-src') || (search ? image.attr('src') : '') || ''), vod_remarks:remark.text().trim()};
      if (!search) video.vod_year = row.find('.public-prt').eq(1).text().trim();
      result.push(video);
    });
    return result;
  }"""
    cat_replacement = """  function catalogue(html, search) {
    var $ = soup(html), seen = Object.create(null), result = [];
    var selectors = search
      ? ['.search-box', '.public-list-box', '.module-card-item', '.module-item', '.vodlist_item', '.myui-vodlist__box', '.stui-vodlist__box', 'a.public-list-exp', 'a[href*="/voddetail/"], a[href*="/detail/"]']
      : ['a.public-list-exp', '.public-list-box', '.search-box', '.module-item', '.module-card-item', '.vodlist_item', '.myui-vodlist__box', '.stui-vodlist__box', 'a[href*="/voddetail/"], a[href*="/detail/"]'];
    var rows = $([]);
    for (var si = 0; si < selectors.length && !rows.length; si++) {
      rows = $(selectors[si]);
    }
    rows.each(function (_, node) {
      var row = $(node);
      var isAnchor = node && node.name && String(node.name).toLowerCase() === 'a';
      var a = isAnchor ? row : (search ? row.find('.thumb-txt a, a[href*="/detail/"], a[href*="/voddetail/"]').first() : row.find('a[href*="/detail/"], a[href*="/voddetail/"], a').first());
      if (!a.length) a = row.find('a').first();
      var href = (a.attr('href') || row.attr('href') || '');
      var match = /\\/(?:voddetail|detail)\\/(\\d+)(?:\\.html|\\/|\\?|$)/.exec(href);
      if (!match || seen[match[1]]) return;
      seen[match[1]] = true;
      var image = search ? row.find('.left img').first() : row.find('img').first();
      if (!image.length) image = row.find('img').first();
      var title = a.attr('title') || image.attr('alt') || row.find('.title, .module-poster-item-title, .public-list-subtitle, h4, h3').first().text().trim() || a.text().trim() || '';
      var remark = row.find(search ? '.public-list-prb' : '.ft2').first();
      if (!remark.length) remark = row.find('.public-list-prb, .ft2, .module-item-note, .pic-text, .pic_text').first();
      var picRaw = image.attr('data-src') || image.attr('data-original') || image.attr('data-lazy-src') || image.attr('src') || '';
      var video = {vod_id:match[1], vod_name:title.trim() || '未知影片',
        vod_pic:picture(picRaw), vod_remarks:remark.text().trim()};
      if (!search) video.vod_year = row.find('.public-prt').eq(1).text().trim();
      result.push(video);
    });
    return result;
  }"""
    text = _patch_replace_once(text, cat_anchor, cat_replacement, "drpy-fy-adapter catalogue selectors")

    fy_path.write_text(_IOS_CATPAW_PATCH_MARKER + "\n" + text, encoding="utf-8")


def apply_ios_catpaw_patches(dst_dir: Path) -> None:
    """Apply iOS-scoped runtime patches to staged CatPaw assets without modifying shared/."""
    _patch_ios_catpaw_host(dst_dir / "host.cjs")
    _patch_ios_catpaw_drpy_http(dst_dir / "drpy-http.cjs")
    _patch_ios_catpaw_fetch(dst_dir / "fetch.cjs")
    _patch_ios_catpaw_wex_pan_adapter(dst_dir / "drpy-wex-pan-adapter.cjs")
    _patch_ios_catpaw_fty_pan_adapter(dst_dir / "drpy-fty-pan-adapter.cjs")
    _patch_ios_catpaw_guard_extractor(dst_dir / "drpy-guard-extractor.cjs")
    _patch_ios_catpaw_fty_extractor(dst_dir / "drpy-fty-extractor.cjs")
    _patch_ios_catpaw_t4_extractor(dst_dir / "drpy-t4-extractor.cjs")
    _patch_ios_catpaw_t4_adapter(dst_dir / "drpy-t4-adapter.cjs")
    _patch_ios_catpaw_apptt_extractor(dst_dir / "drpy-apptt-extractor.cjs")
    _patch_ios_catpaw_fy_extractor(dst_dir / "drpy-fy-extractor.cjs")
    _patch_ios_catpaw_wex_extractor(dst_dir / "drpy-wex-extractor.cjs")
    _patch_ios_catpaw_fy_adapter(dst_dir / "drpy-fy-adapter.cjs")


def sync_catpaw_assets(
    shared_catpaw_dir: Path = SHARED_CATPAW_DIR,
    dst_dir: Path = IOS_CATPAW_DST_DIR,
) -> list[Path]:
    """Sync ALL SHA-256 verified DRPY2/Guard assets PLUS Node host/fetch scripts for iOS."""
    manifest_path, files = _load_catpaw_manifest(shared_catpaw_dir)

    _clear_directory(dst_dir)
    copied: list[Path] = []
    dst_manifest = dst_dir / "drpy-assets.json"
    shutil.copy2(manifest_path, dst_manifest)
    copied.append(dst_manifest)

    for entry in files:
        raw = _read_verified_catpaw_asset(entry, shared_catpaw_dir)
        dst = dst_dir / entry["name"]
        dst.write_bytes(raw)
        copied.append(dst)

    for extra in EXTRA_CATPAW_NODE_FILES:
        src = shared_catpaw_dir / extra
        if not src.is_file():
            if extra in ("host.cjs", "fetch.cjs"):
                raise FileNotFoundError(f"Missing required CatPaw Node script: {src}")
            continue
        dst = dst_dir / extra
        shutil.copy2(src, dst)
        copied.append(dst)

    apply_ios_catpaw_patches(dst_dir)
    return copied


def sync_shader_assets(
    shared_shaders_dir: Path = SHARED_SHADERS_DIR,
    dst_dir: Path = IOS_SHADERS_DST_DIR,
) -> list[Path]:
    """Sync Anime4K GLSL shaders and manifest from flutter/assets/shaders/anime4k/."""
    if not shared_shaders_dir.is_dir():
        raise FileNotFoundError(f"Anime4K shader directory missing: {shared_shaders_dir}")

    _clear_directory(dst_dir)
    copied: list[Path] = []
    for src in sorted(shared_shaders_dir.iterdir()):
        if not src.is_file() or src.name.startswith("."):
            continue
        if src.suffix in (".glsl", ".json", ".txt"):
            dst = dst_dir / src.name
            shutil.copy2(src, dst)
            copied.append(dst)

    if not any(p.suffix == ".glsl" for p in copied):
        raise FileNotFoundError(f"No .glsl shaders found in {shared_shaders_dir}")
    return copied


def sync_ui_spec_assets(
    shared_ui_spec_dir: Path = SHARED_UI_SPEC_DIR,
    dst_dir: Path = IOS_UI_SPEC_DST_DIR,
) -> list[Path]:
    """Sync shared UI spec JSON files (e.g., badge-rules.json) into MarcoIOSCore Resources."""
    if not shared_ui_spec_dir.is_dir():
        raise FileNotFoundError(f"UI spec source directory missing: {shared_ui_spec_dir}")

    _clear_directory(dst_dir)
    copied: list[Path] = []
    for name in REQUIRED_UI_SPEC_FILES:
        src = shared_ui_spec_dir / name
        if not src.is_file():
            raise FileNotFoundError(f"Missing required UI spec file: {src}")
        dst = dst_dir / name
        shutil.copy2(src, dst)
        copied.append(dst)
    return copied


# ==============================================================================
# Step 3: Optional Native Runtime Discovery, MPV Fetching & Embedding
# ==============================================================================


def resolve_xcframework_slice(xcframework_path: Path, sdk: str = "iphoneos") -> Path:
    """Resolve the matching iOS device or simulator .framework inside an .xcframework."""
    info_plist = xcframework_path / "Info.plist"
    if not info_plist.is_file():
        raise FileNotFoundError(f"Missing XCFramework Info.plist: {info_plist}")
    metadata = plistlib.loads(info_plist.read_bytes())
    libraries = metadata.get("AvailableLibraries") or []
    matches: list[dict] = []
    for entry in libraries:
        if entry.get("SupportedPlatform") != "ios":
            continue
        variant = str(entry.get("SupportedPlatformVariant") or "")
        archs = entry.get("SupportedArchitectures") or []
        if sdk == "iphoneos":
            if not variant and "arm64" in archs:
                matches.append(entry)
        else:
            if variant == "simulator":
                matches.append(entry)

    if not matches:
        raise ValueError(f"No matching {sdk} slice in {xcframework_path}")

    chosen = matches[0]
    slice_path = (xcframework_path / chosen["LibraryIdentifier"] / chosen["LibraryPath"]).resolve()
    if not slice_path.is_relative_to(xcframework_path.resolve()) or not slice_path.is_dir():
        raise ValueError(f"Resolved slice escapes XCFramework or is missing: {slice_path}")
    return slice_path


def fetch_mpv_xcframeworks(dest_dir: Path, cache_dir: Path | None = None) -> Path:
    """Fetch, SHA-256 verify, and extract pinned Mpv v0.6.0 XCFrameworks without Flutter config."""
    dest_dir = dest_dir.resolve()
    dest_dir.mkdir(parents=True, exist_ok=True)
    cache = (cache_dir or (IOS_DIR / "Stage" / "cache")).resolve()
    cache.mkdir(parents=True, exist_ok=True)
    archive_path = cache / MPV_XCFRAMEWORKS_ASSET

    if archive_path.is_file():
        if hashlib.sha256(archive_path.read_bytes()).hexdigest() != MPV_XCFRAMEWORKS_SHA256:
            archive_path.unlink()

    if not archive_path.is_file():
        gh_bin = shutil.which("gh")
        with tempfile.TemporaryDirectory(prefix="marco-mpv-fetch-", dir=cache) as tmp:
            tmp_path = Path(tmp)
            downloaded = tmp_path / MPV_XCFRAMEWORKS_ASSET
            if gh_bin:
                subprocess.run(
                    [
                        gh_bin,
                        "release",
                        "download",
                        MPV_XCFRAMEWORKS_VERSION,
                        "--repo",
                        "media-kit/libmpv-darwin-build",
                        "--pattern",
                        MPV_XCFRAMEWORKS_ASSET,
                        "--dir",
                        str(tmp_path),
                    ],
                    check=True,
                    timeout=300,
                )
            else:
                with urllib.request.urlopen(MPV_XCFRAMEWORKS_URL, timeout=180) as resp, downloaded.open("wb") as out:
                    shutil.copyfileobj(resp, out)
            if hashlib.sha256(downloaded.read_bytes()).hexdigest() != MPV_XCFRAMEWORKS_SHA256:
                raise ValueError(f"SHA-256 mismatch for {MPV_XCFRAMEWORKS_ASSET}")
            shutil.move(str(downloaded), str(archive_path))

    with tempfile.TemporaryDirectory(prefix="marco-mpv-extract-", dir=dest_dir.parent) as extract_tmp:
        extract_root = Path(extract_tmp).resolve()
        with tarfile.open(archive_path, "r:gz") as tar:
            for member in tar.getmembers():
                target = (extract_root / member.name).resolve()
                if not target.is_relative_to(extract_root):
                    raise ValueError(f"Unsafe archive entry in {MPV_XCFRAMEWORKS_ASSET}: {member.name}")
                if member.issym() or member.islnk():
                    link_target = (target.parent / member.linkname).resolve()
                    if not link_target.is_relative_to(extract_root):
                        raise ValueError(f"Unsafe symlink in {MPV_XCFRAMEWORKS_ASSET}: {member.name}")
            tar.extractall(extract_root)

        found_xcfws = sorted(extract_root.rglob("*.xcframework"))
        if not any(p.name == "Mpv.xcframework" for p in found_xcfws):
            raise FileNotFoundError(f"Mpv.xcframework missing inside {MPV_XCFRAMEWORKS_ASSET}")

        for xcfw in found_xcfws:
            dst = dest_dir / xcfw.name
            if dst.exists():
                shutil.rmtree(dst)
            shutil.move(str(xcfw), str(dst))

    resolve_xcframework_slice(dest_dir / "Mpv.xcframework", sdk="iphoneos")
    return dest_dir


def discover_python_framework(python_stage_dir: Path) -> Path:
    stage = python_stage_dir.resolve()
    candidates = (
        stage / "bundle" / "Frameworks" / "Python.framework",
        stage / "Frameworks" / "Python.framework",
        stage / "Python.framework",
    )
    for cand in candidates:
        if cand.is_dir():
            return cand
    raise FileNotFoundError(f"Python.framework not found under {stage}")


def discover_catpaw_framework(catpaw_frameworks_dir: Path, sdk: str = "iphoneos") -> Path:
    root = catpaw_frameworks_dir.resolve()
    xcfw_candidates = sorted(root.rglob("NodeMobile.xcframework"))
    if xcfw_candidates:
        return resolve_xcframework_slice(xcfw_candidates[0], sdk=sdk)
    direct = root / "NodeMobile.framework"
    if direct.is_dir():
        return direct
    raise FileNotFoundError(f"NodeMobile.xcframework not found under {root}")


def discover_mpv_frameworks(mpv_xcframeworks_dir: Path, sdk: str = "iphoneos") -> tuple[Path, list[Path]]:
    root = mpv_xcframeworks_dir.resolve()
    xcfws = sorted(root.glob("*.xcframework"))
    if not xcfws and (root / "Frameworks").is_dir():
        xcfws = sorted((root / "Frameworks").glob("*.xcframework"))
    if not xcfws:
        xcfws = sorted(root.rglob("*.xcframework"))

    if not xcfws:
        raise FileNotFoundError(f"No *.xcframework bundles found under {root}")

    resolved: list[Path] = []
    mpv_fw: Path | None = None
    for xcfw in xcfws:
        fw_slice = resolve_xcframework_slice(xcfw, sdk=sdk)
        resolved.append(fw_slice)
        if xcfw.name == "Mpv.xcframework" or fw_slice.name == "Mpv.framework":
            mpv_fw = fw_slice

    if mpv_fw is None:
        raise FileNotFoundError(f"Mpv.xcframework not found under {root}")
    return mpv_fw, resolved


def _copy_framework_bundle(src_fw: Path, dst_frameworks_dir: Path) -> Path:
    dst_frameworks_dir.mkdir(parents=True, exist_ok=True)
    dst_fw = dst_frameworks_dir / src_fw.name
    if dst_fw.exists():
        shutil.rmtree(dst_fw)
    shutil.copytree(src_fw, dst_fw, symlinks=True)
    for strip_dir in ("Headers", "PrivateHeaders", "Modules"):
        cand = dst_fw / strip_dir
        if cand.exists() and not cand.is_symlink():
            shutil.rmtree(cand)
    return dst_fw


def embed_runtimes_into_app(
    app_dir: Path,
    sdk: str = "iphoneos",
    python_stage_dir: Path | None = None,
    catpaw_frameworks_dir: Path | None = None,
    mpv_xcframeworks_dir: Path | None = None,
) -> dict[str, object]:
    """Embed staged CPython, NodeMobile, and libmpv frameworks into a built .app bundle."""
    app_dir = app_dir.resolve()
    if not (app_dir / "Info.plist").is_file():
        raise ValueError(f"Expected a built iOS .app bundle containing Info.plist: {app_dir}")

    fw_dir = app_dir / "Frameworks"
    fw_dir.mkdir(parents=True, exist_ok=True)
    embedded_frameworks: list[str] = []

    if python_stage_dir is not None:
        stage = python_stage_dir.resolve()
        bundle_root = stage / "bundle"
        if not bundle_root.is_dir():
            raise FileNotFoundError(f"Missing staged Python bundle directory: {bundle_root}")
        for name in ("python", "app", "app_packages", "Frameworks"):
            src = bundle_root / name
            if not src.exists():
                continue
            dst = app_dir / name
            if dst.is_symlink() or not dst.resolve().is_relative_to(app_dir):
                raise ValueError(f"Python runtime destination escapes app bundle: {dst}")
            shutil.copytree(src, dst, dirs_exist_ok=True)
        for strip_dir in ("Headers", "PrivateHeaders", "Modules"):
            cand = fw_dir / "Python.framework" / strip_dir
            if cand.exists() and not cand.is_symlink():
                shutil.rmtree(cand)
        prepared_json = stage / "prepared.json"
        if prepared_json.is_file():
            shutil.copy2(prepared_json, app_dir / "python-runtime-manifest.json")
        embedded_frameworks.append("Python.framework")

    if catpaw_frameworks_dir is not None:
        node_fw = discover_catpaw_framework(catpaw_frameworks_dir, sdk=sdk)
        _copy_framework_bundle(node_fw, fw_dir)
        embedded_frameworks.append(node_fw.name)

    if mpv_xcframeworks_dir is not None:
        _, all_mpv_fws = discover_mpv_frameworks(mpv_xcframeworks_dir, sdk=sdk)
        for fw in all_mpv_fws:
            _copy_framework_bundle(fw, fw_dir)
            embedded_frameworks.append(fw.name)

    return {
        "app": str(app_dir),
        "sdk": sdk,
        "embedded_frameworks": embedded_frameworks,
    }


# ==============================================================================
# Step 4: Generate iOS Assets.xcassets & Adaptive LaunchScreen.storyboard
# ==============================================================================


def resolve_app_icon_png(candidates: tuple[Path, ...] = APP_ICON_CANDIDATES) -> Path:
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    searched = ", ".join(str(p) for p in candidates)
    raise FileNotFoundError(f"Missing app icon asset; searched: {searched}")


def resolve_logo_mark_png(candidates: tuple[Path, ...] = LOGO_MARK_CANDIDATES) -> Path:
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    searched = ", ".join(str(p) for p in candidates)
    raise FileNotFoundError(f"Missing transparent brand mark asset (logo_mark.png); searched: {searched}")


def resolve_brand_horizontal_dark_png(
    candidates: tuple[Path, ...] = BRAND_HORIZONTAL_DARK_CANDIDATES,
) -> Path:
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    searched = ", ".join(str(p) for p in candidates)
    raise FileNotFoundError(
        f"Missing official dark-background horizontal brand asset (brand-horizontal-dark.png); searched: {searched}"
    )


def resolve_brand_horizontal_light_png(
    candidates: tuple[Path, ...] = BRAND_HORIZONTAL_LIGHT_CANDIDATES,
) -> Path:
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    searched = ", ".join(str(p) for p in candidates)
    raise FileNotFoundError(
        f"Missing official light-background horizontal brand asset (brand-horizontal-light.png); searched: {searched}"
    )


def generate_ios_xcassets(assets_dir: Path = ASSETS_DIR) -> None:
    app_icon_src = resolve_app_icon_png()
    logo_mark_src = resolve_logo_mark_png()
    brand_dark_src = resolve_brand_horizontal_dark_png()
    brand_light_src = resolve_brand_horizontal_light_png()

    icon_w, icon_h, icon_rows = decode_png_rgba(app_icon_src)
    mark_w, mark_h, mark_rows = decode_png_rgba(logo_mark_src)

    icon_pyramid = _build_mip_pyramid(icon_w, icon_h, icon_rows)
    mark_pyramid = _build_mip_pyramid(mark_w, mark_h, mark_rows)

    assets_dir.mkdir(parents=True, exist_ok=True)
    _write_json(assets_dir / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    # 1. AppIcon.appiconset (all iPhone + iPad + App Store 1024px opaque RGB slots)
    appicon_dir = assets_dir / "AppIcon.appiconset"
    appicon_dir.mkdir(parents=True, exist_ok=True)
    rendered_cache: dict[int, bytes] = {}
    appicon_images: list[dict[str, str]] = []
    for idiom, size_label, scale, pixels in APP_ICON_SLOTS:
        fname = f"Icon-{idiom}-{size_label}@{scale}.png"
        if pixels not in rendered_cache:
            resized = resize_from_pyramid(icon_pyramid, pixels, pixels)
            rendered_cache[pixels] = encode_opaque_rgb_png(pixels, pixels, resized)
        (appicon_dir / fname).write_bytes(rendered_cache[pixels])
        appicon_images.append(
            {
                "filename": fname,
                "idiom": idiom,
                "scale": scale,
                "size": size_label,
            }
        )
    _write_json(
        appicon_dir / "Contents.json",
        {"images": appicon_images, "info": {"author": "xcode", "version": 1}},
    )

    # 2. BrandLogoMark.imageset (high-res 96/192/288 transparent RGBA cropped & centered)
    brand_mark_specs: tuple[tuple[int, int], ...] = ((1, 96), (2, 192), (3, 288))
    brand_mark_rendered = _render_cropped_rgba_variants(
        logo_mark_src,
        tuple((dim, dim) for _, dim in brand_mark_specs),
        pad=4,
    )
    brand_dir = assets_dir / "BrandLogoMark.imageset"
    brand_dir.mkdir(parents=True, exist_ok=True)
    brand_images: list[dict[str, str]] = []
    for scale, dim in brand_mark_specs:
        fname = f"brand_logo_mark_{scale}x.png"
        (brand_dir / fname).write_bytes(brand_mark_rendered[(dim, dim)])
        brand_images.append({"filename": fname, "idiom": "universal", "scale": f"{scale}x"})
    _write_json(
        brand_dir / "Contents.json",
        {"images": brand_images, "info": {"author": "xcode", "version": 1}},
    )

    # 3. BrandHorizontalDark.imageset (light wordmark + 3D film ribbon for DARK backgrounds)
    horizontal_specs: tuple[tuple[int, int, int], ...] = (
        (1, 184, 40),
        (2, 368, 80),
        (3, 552, 120),
    )
    horizontal_targets = tuple((w, h) for _, w, h in horizontal_specs)
    brand_dark_rendered = _render_cropped_rgba_variants(brand_dark_src, horizontal_targets, pad=4)
    brand_light_rendered = _render_cropped_rgba_variants(brand_light_src, horizontal_targets, pad=4)

    brand_dark_dir = assets_dir / "BrandHorizontalDark.imageset"
    brand_dark_dir.mkdir(parents=True, exist_ok=True)
    brand_dark_images: list[dict[str, str]] = []
    for scale, w, h in horizontal_specs:
        fname = f"brand_horizontal_dark_{scale}x.png"
        (brand_dark_dir / fname).write_bytes(brand_dark_rendered[(w, h)])
        brand_dark_images.append({"filename": fname, "idiom": "universal", "scale": f"{scale}x"})
    _write_json(
        brand_dark_dir / "Contents.json",
        {"images": brand_dark_images, "info": {"author": "xcode", "version": 1}},
    )

    # 4. BrandHorizontalLight.imageset (dark wordmark + 3D film ribbon for LIGHT backgrounds)
    brand_light_dir = assets_dir / "BrandHorizontalLight.imageset"
    brand_light_dir.mkdir(parents=True, exist_ok=True)
    brand_light_images: list[dict[str, str]] = []
    for scale, w, h in horizontal_specs:
        fname = f"brand_horizontal_light_{scale}x.png"
        (brand_light_dir / fname).write_bytes(brand_light_rendered[(w, h)])
        brand_light_images.append({"filename": fname, "idiom": "universal", "scale": f"{scale}x"})
    _write_json(
        brand_light_dir / "Contents.json",
        {"images": brand_light_images, "info": {"author": "xcode", "version": 1}},
    )

    # 5. BrandHorizontalLockup.imageset (appearance-adaptive universal asset: default=light-bg, luminosity:dark=dark-bg)
    brand_lockup_dir = assets_dir / "BrandHorizontalLockup.imageset"
    brand_lockup_dir.mkdir(parents=True, exist_ok=True)
    brand_lockup_images: list[dict[str, object]] = []
    for scale, w, h in horizontal_specs:
        light_fname = f"brand_horizontal_lockup_light_{scale}x.png"
        (brand_lockup_dir / light_fname).write_bytes(brand_light_rendered[(w, h)])
        brand_lockup_images.append({"filename": light_fname, "idiom": "universal", "scale": f"{scale}x"})
    for scale, w, h in horizontal_specs:
        dark_fname = f"brand_horizontal_lockup_dark_{scale}x.png"
        (brand_lockup_dir / dark_fname).write_bytes(brand_dark_rendered[(w, h)])
        brand_lockup_images.append(
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "filename": dark_fname,
                "idiom": "universal",
                "scale": f"{scale}x",
            }
        )
    _write_json(
        brand_lockup_dir / "Contents.json",
        {"images": brand_lockup_images, "info": {"author": "xcode", "version": 1}},
    )

    # 6. LaunchImage.imageset (76x76 / 152x152 / 228x228 transparent RGBA)
    launch_dir = assets_dir / "LaunchImage.imageset"
    launch_dir.mkdir(parents=True, exist_ok=True)
    launch_images: list[dict[str, str]] = []
    for scale, dim in ((1, 76), (2, 152), (3, 228)):
        fname = f"launch_image_{scale}x.png"
        resized = resize_from_pyramid(mark_pyramid, dim, dim)
        (launch_dir / fname).write_bytes(encode_rgba_png(dim, dim, resized))
        launch_images.append({"filename": fname, "idiom": "universal", "scale": f"{scale}x"})
    _write_json(
        launch_dir / "Contents.json",
        {"images": launch_images, "info": {"author": "xcode", "version": 1}},
    )


def generate_launch_storyboard(runner_dir: Path = RUNNER_DIR) -> Path:
    runner_dir.mkdir(parents=True, exist_ok=True)
    storyboard = """<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="22505" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="01J-lp-oVM">
    <device id="retina6_12" orientation="portrait" appearance="light"/>
    <dependencies>
        <deployment identifier="iOS"/>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="22504"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="System colors in document resources" minToolsVersion="11.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
    <scenes>
        <!--View Controller-->
        <scene sceneID="EHf-IW-A2E">
            <objects>
                <viewController id="01J-lp-oVM" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="Ze5-6b-2t3">
                        <rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
                        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                        <subviews>
                            <imageView clipsSubviews="YES" userInteractionEnabled="NO" contentMode="scaleAspectFit" horizontalHuggingPriority="251" verticalHuggingPriority="251" image="LaunchImage" translatesAutoresizingMaskIntoConstraints="NO" id="YRO-k0-Ey4">
                                <rect key="frame" x="158.66666666666666" y="388" width="76" height="76"/>
                                <constraints>
                                    <constraint firstAttribute="width" constant="76" id="marco-launch-w"/>
                                    <constraint firstAttribute="height" constant="76" id="marco-launch-h"/>
                                </constraints>
                            </imageView>
                        </subviews>
                        <viewLayoutGuide key="safeArea" id="6Tk-OE-BBY"/>
                        <color key="backgroundColor" systemColor="systemBackgroundColor"/>
                        <constraints>
                            <constraint firstItem="YRO-k0-Ey4" firstAttribute="centerX" secondItem="Ze5-6b-2t3" secondAttribute="centerX" id="marco-launch-cx"/>
                            <constraint firstItem="YRO-k0-Ey4" firstAttribute="centerY" secondItem="Ze5-6b-2t3" secondAttribute="centerY" id="marco-launch-cy"/>
                        </constraints>
                    </view>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="iYj-Kq-Ea1" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects>
            <point key="canvasLocation" x="53" y="375"/>
        </scene>
    </scenes>
    <resources>
        <image name="LaunchImage" width="76" height="76"/>
        <systemColor name="systemBackgroundColor">
            <color white="1" alpha="1" colorSpace="custom" customColorSpace="genericGamma22GrayColorSpace"/>
        </systemColor>
    </resources>
</document>
"""
    path = runner_dir / "LaunchScreen.storyboard"
    path.write_text(storyboard, encoding="utf-8")
    return path


# ==============================================================================
# Step 5: Generate Info.plist, Deterministic project.pbxproj & Shared Scheme
# ==============================================================================


def _pbx_id(tag: str) -> str:
    return hashlib.sha1(f"marco-ios::{tag}".encode("utf-8")).hexdigest()[:24].upper()


def generate_info_plist(min_ios: str = DEFAULT_MIN_IOS, runner_dir: Path = RUNNER_DIR) -> Path:
    runner_dir.mkdir(parents=True, exist_ok=True)
    info = {
        "CFBundleDevelopmentRegion": "zh_CN",
        "CFBundleAllowMixedLocalizations": True,
        "CFBundleDisplayName": "Marco Movie",
        "CFBundleExecutable": "MarcoMovieIOS",
        "CFBundleIdentifier": BUNDLE_IDENTIFIER,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "MarcoMovieIOS",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "LSRequiresIPhoneOS": True,
        "LSApplicationCategoryType": "public.app-category.entertainment",
        "MinimumOSVersion": min_ios,
        "UIDeviceFamily": [1, 2],
        "UIRequiredDeviceCapabilities": ["arm64"],
        "CADisableMinimumFrameDurationOnPhone": True,
        "UIApplicationSupportsIndirectInputEvents": True,
        "UIRequiresFullScreen": False,
        "UILaunchStoryboardName": "LaunchScreen",
        "UIBackgroundModes": ["audio"],
        "UIFileSharingEnabled": True,
        "LSSupportsOpeningDocumentsInPlace": True,
        "UIStatusBarStyle": "UIStatusBarStyleDefault",
        "UIViewControllerBasedStatusBarAppearance": True,
        "UIApplicationSceneManifest": {
            "UIApplicationSupportsMultipleScenes": True,
            "UISceneConfigurations": {
                "UIWindowSceneSessionRoleApplication": [
                    {
                        "UISceneClassName": "UIWindowScene",
                        "UISceneConfigurationName": "Default Configuration",
                        "UISceneDelegateClassName": "$(PRODUCT_MODULE_NAME).SceneDelegate",
                    },
                ],
            },
        },
        "UISupportedInterfaceOrientations": [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ],
        "UISupportedInterfaceOrientations~ipad": [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationPortraitUpsideDown",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ],
        "NSLocalNetworkUsageDescription": "用于发现局域网投屏电视（DLNA/AirPlay）、局域网点对点同步及连接局域网 Emby 服务器与片源。",
        "NSCameraUsageDescription": "用于扫描电视或电脑端二维码，快速绑定 WebDAV 与局域网同步配置。",
        "NSPhotoLibraryUsageDescription": "用于从系统相册选取个人中心头像照片。",
        "NSFaceIDUsageDescription": "用于解锁隐私空间并保护本地收藏与观看记录。",
        "NSBonjourServices": list(NS_BONJOUR_SERVICES),
        "LSApplicationQueriesSchemes": list(LS_APPLICATION_QUERIES_SCHEMES),
        "CFBundleURLTypes": [
            {
                "CFBundleTypeRole": "Editor",
                "CFBundleURLName": BUNDLE_IDENTIFIER,
                "CFBundleURLSchemes": ["marcomovie"],
            },
        ],
        "NSAppTransportSecurity": {
            "NSAllowsArbitraryLoads": True,
            "NSExceptionDomains": {
                "api.extscreen.com": {
                    "NSExceptionAllowsInsecureHTTPLoads": True,
                    "NSIncludesSubdomains": False,
                },
            },
        },
    }
    plist_path = runner_dir / "Info.plist"
    plist_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML, sort_keys=False))
    return plist_path


def _file_type_for_source(path: Path) -> str:
    ext = path.suffix.lower()
    if ext == ".swift":
        return "sourcecode.swift"
    if ext == ".mm":
        return "sourcecode.cpp.objcpp"
    if ext == ".m":
        return "sourcecode.c.objc"
    if ext in (".cpp", ".cc", ".cxx"):
        return "sourcecode.cpp.cpp"
    return "sourcecode.c.c"


def _collect_sources(base_dir: Path, suffixes: tuple[str, ...]) -> list[Path]:
    if not base_dir.is_dir():
        return []
    return sorted(p for p in base_dir.rglob("*") if p.is_file() and p.suffix.lower() in suffixes)


def generate_xcodeproj(
    *,
    min_ios: str = DEFAULT_MIN_IOS,
    light_simulator: bool = False,
    sdk: str = "iphoneos",
    python_framework: Path | None = None,
    catpaw_framework: Path | None = None,
    mpv_framework: Path | None = None,
    mpv_embed_frameworks: list[Path] | None = None,
    runner_dir: Path = RUNNER_DIR,
) -> Path:
    xcodeproj_dir = runner_dir / "MarcoMovieIOS.xcodeproj"
    xcschemes_dir = xcodeproj_dir / "xcshareddata" / "xcschemes"
    xcodeproj_dir.mkdir(parents=True, exist_ok=True)
    xcschemes_dir.mkdir(parents=True, exist_ok=True)

    ios_ver, ios_build = read_ios_edition_version()
    is_ios14_compat = parse_version_tuple(min_ios) < (15, 0, 0)

    enabled_macros: list[str] = []
    linked_external_frameworks: list[Path] = []
    embedded_external_frameworks: list[Path] = []
    if not light_simulator:
        if python_framework is not None:
            enabled_macros.append("MARCO_HAS_CPYTHON")
            linked_external_frameworks.append(python_framework)
            embedded_external_frameworks.append(python_framework)
        if catpaw_framework is not None:
            enabled_macros.append("MARCO_HAS_CATPAW")
            linked_external_frameworks.append(catpaw_framework)
            embedded_external_frameworks.append(catpaw_framework)
        if mpv_framework is not None:
            enabled_macros.append("MARCO_HAS_MPV")
            linked_external_frameworks.append(mpv_framework)
            for fw in (mpv_embed_frameworks or [mpv_framework]):
                if fw not in embedded_external_frameworks:
                    embedded_external_frameworks.append(fw)

    cquickjs_sources = _collect_sources(IOS_DIR / "Sources" / "CQuickJS", (".c",))
    clibmpv_sources = _collect_sources(IOS_DIR / "Sources" / "CLibmpv", (".c",))
    bridges_sources = _collect_sources(IOS_DIR / "Sources" / "MarcoNativeBridges", (".m", ".mm", ".c", ".cpp"))
    core_sources = _collect_sources(IOS_DIR / "Sources" / "MarcoIOSCore", (".swift",))
    app_sources = _collect_sources(IOS_DIR / "Sources" / "MarcoMovieIOS", (".swift", ".m", ".mm"))
    test_sources = _collect_sources(IOS_DIR / "Tests" / "MarcoIOSCoreTests", (".swift",))
    test_sources.extend(_collect_sources(IOS_DIR / "Tests" / "MarcoMovieIOSSimulatorTests", (".swift",)))

    objects: dict[str, dict] = {}

    def put(oid: str, payload: dict) -> str:
        objects[oid] = payload
        return oid

    def rel_to_runner(path: Path) -> str:
        return Path(os.path.relpath(path, runner_dir)).as_posix()

    def register_source_list(target_tag: str, paths: list[Path]) -> tuple[list[str], list[str]]:
        frefs: list[str] = []
        bfiles: list[str] = []
        for path in paths:
            rpath = rel_to_runner(path)
            fref = put(
                _pbx_id(f"fref:{rpath}"),
                {
                    "isa": "PBXFileReference",
                    "lastKnownFileType": _file_type_for_source(path),
                    "name": path.name,
                    "path": rpath,
                    "sourceTree": "<group>",
                },
            )
            bfile = put(
                _pbx_id(f"bfile:{target_tag}:{rpath}"),
                {"isa": "PBXBuildFile", "fileRef": fref},
            )
            frefs.append(fref)
            bfiles.append(bfile)
        return frefs, bfiles

    cquickjs_frefs, cquickjs_bfiles = register_source_list("cquickjs", cquickjs_sources)
    clibmpv_frefs, clibmpv_bfiles = register_source_list("clibmpv", clibmpv_sources)
    bridges_frefs, bridges_bfiles = register_source_list("bridges", bridges_sources)
    core_frefs, core_bfiles = register_source_list("core", core_sources)
    app_frefs, app_bfiles = register_source_list("app", app_sources)
    test_frefs, test_bfiles = register_source_list("tests", test_sources)

    # Resource file references
    assets_fref = put(
        _pbx_id("fref:Assets.xcassets"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder.assetcatalog",
            "path": "Assets.xcassets",
            "sourceTree": "<group>",
        },
    )
    launch_fref = put(
        _pbx_id("fref:LaunchScreen.storyboard"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "file.storyboard",
            "path": "LaunchScreen.storyboard",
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
    jshost_fref = put(
        _pbx_id("fref:js-host"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "js-host",
            "path": rel_to_runner(IOS_JS_HOST_DST_DIR),
            "sourceTree": "<group>",
        },
    )
    catpaw_fref = put(
        _pbx_id("fref:catpaw"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "catpaw",
            "path": rel_to_runner(IOS_CATPAW_DST_DIR),
            "sourceTree": "<group>",
        },
    )
    shaders_root = IOS_DIR / "Sources" / "MarcoIOSCore" / "Resources" / "shaders"
    shaders_fref = put(
        _pbx_id("fref:shaders"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "shaders",
            "path": rel_to_runner(shaders_root),
            "sourceTree": "<group>",
        },
    )
    ui_spec_root = IOS_UI_SPEC_DST_DIR
    ui_spec_fref = put(
        _pbx_id("fref:ui-spec"),
        {
            "isa": "PBXFileReference",
            "lastKnownFileType": "folder",
            "name": "ui-spec",
            "path": rel_to_runner(ui_spec_root),
            "sourceTree": "<group>",
        },
    )

    assets_bfile = put(_pbx_id("bfile:Assets.xcassets"), {"isa": "PBXBuildFile", "fileRef": assets_fref})
    launch_bfile = put(_pbx_id("bfile:LaunchScreen.storyboard"), {"isa": "PBXBuildFile", "fileRef": launch_fref})
    jshost_bfile = put(_pbx_id("bfile:js-host"), {"isa": "PBXBuildFile", "fileRef": jshost_fref})
    catpaw_bfile = put(_pbx_id("bfile:catpaw"), {"isa": "PBXBuildFile", "fileRef": catpaw_fref})
    shaders_bfile = put(_pbx_id("bfile:shaders"), {"isa": "PBXBuildFile", "fileRef": shaders_fref})
    ui_spec_bfile = put(_pbx_id("bfile:ui-spec"), {"isa": "PBXBuildFile", "fileRef": ui_spec_fref})

    app_resource_bfiles = [assets_bfile, launch_bfile, jshost_bfile, catpaw_bfile]
    if shaders_root.is_dir():
        app_resource_bfiles.append(shaders_bfile)
    if ui_spec_root.is_dir():
        app_resource_bfiles.append(ui_spec_bfile)

    # Product references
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
    clibmpv_prod_ref = put(
        _pbx_id("prod:libCLibmpv.a"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "archive.ar",
            "includeInIndex": "0",
            "path": "libCLibmpv.a",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    bridges_prod_ref = put(
        _pbx_id("prod:libMarcoNativeBridges.a"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "archive.ar",
            "includeInIndex": "0",
            "path": "libMarcoNativeBridges.a",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    core_prod_ref = put(
        _pbx_id("prod:libMarcoIOSCore.a"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "archive.ar",
            "includeInIndex": "0",
            "path": "libMarcoIOSCore.a",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    app_prod_ref = put(
        _pbx_id("prod:MarcoMovieIOS.app"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "wrapper.application",
            "includeInIndex": "0",
            "path": "MarcoMovieIOS.app",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )
    tests_prod_ref = put(
        _pbx_id("prod:MarcoMovieIOSTests.xctest"),
        {
            "isa": "PBXFileReference",
            "explicitFileType": "wrapper.cfbundle",
            "includeInIndex": "0",
            "path": "MarcoMovieIOSTests.xctest",
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
    )

    link_cquickjs_bfile = put(_pbx_id("bfile:link:libCQuickJS.a"), {"isa": "PBXBuildFile", "fileRef": cquickjs_prod_ref})
    link_clibmpv_bfile = put(_pbx_id("bfile:link:libCLibmpv.a"), {"isa": "PBXBuildFile", "fileRef": clibmpv_prod_ref})
    link_bridges_bfile = put(_pbx_id("bfile:link:libMarcoNativeBridges.a"), {"isa": "PBXBuildFile", "fileRef": bridges_prod_ref})
    link_core_bfile = put(_pbx_id("bfile:link:libMarcoIOSCore.a"), {"isa": "PBXBuildFile", "fileRef": core_prod_ref})

    # External frameworks (optional; empty in --light-simulator mode)
    ext_fw_frefs: list[str] = []
    ext_fw_fref_by_path: dict[Path, str] = {}
    framework_search_paths: list[str] = ["$(inherited)"]

    for fw_path in linked_external_frameworks + embedded_external_frameworks:
        resolved = fw_path.resolve()
        if resolved not in ext_fw_fref_by_path:
            fref = put(
                _pbx_id(f"fref:extfw:{resolved.as_posix()}"),
                {
                    "isa": "PBXFileReference",
                    "lastKnownFileType": "wrapper.framework",
                    "name": resolved.name,
                    "path": resolved.as_posix(),
                    "sourceTree": "<absolute>",
                },
            )
            ext_fw_fref_by_path[resolved] = fref
            ext_fw_frefs.append(fref)
        parent_str = resolved.parent.as_posix()
        if parent_str not in framework_search_paths:
            framework_search_paths.append(parent_str)

    app_link_bfiles = [link_core_bfile, link_bridges_bfile, link_clibmpv_bfile, link_cquickjs_bfile]
    for fw_path in linked_external_frameworks:
        resolved = fw_path.resolve()
        bfile = put(
            _pbx_id(f"bfile:link:extfw:{resolved.as_posix()}"),
            {"isa": "PBXBuildFile", "fileRef": ext_fw_fref_by_path[resolved]},
        )
        app_link_bfiles.append(bfile)

    embed_fw_bfiles: list[str] = []
    for fw_path in embedded_external_frameworks:
        resolved = fw_path.resolve()
        bfile = put(
            _pbx_id(f"bfile:embed:extfw:{resolved.as_posix()}"),
            {
                "isa": "PBXBuildFile",
                "fileRef": ext_fw_fref_by_path[resolved],
                "settings": {"ATTRIBUTES": ["RemoveHeadersOnCopy"]},
            },
        )
        embed_fw_bfiles.append(bfile)

    # Groups
    cquickjs_group = put(
        _pbx_id("grp:CQuickJS"),
        {"isa": "PBXGroup", "children": cquickjs_frefs, "name": "CQuickJS", "sourceTree": "<group>"},
    )
    clibmpv_group = put(
        _pbx_id("grp:CLibmpv"),
        {"isa": "PBXGroup", "children": clibmpv_frefs, "name": "CLibmpv", "sourceTree": "<group>"},
    )
    bridges_group = put(
        _pbx_id("grp:MarcoNativeBridges"),
        {"isa": "PBXGroup", "children": bridges_frefs, "name": "MarcoNativeBridges", "sourceTree": "<group>"},
    )
    core_group = put(
        _pbx_id("grp:MarcoIOSCore"),
        {"isa": "PBXGroup", "children": core_frefs, "name": "MarcoIOSCore", "sourceTree": "<group>"},
    )
    app_group = put(
        _pbx_id("grp:MarcoMovieIOS"),
        {
            "isa": "PBXGroup",
            "children": app_frefs + [assets_fref, launch_fref, jshost_fref, catpaw_fref, shaders_fref, ui_spec_fref, info_fref],
            "name": "MarcoMovieIOS",
            "sourceTree": "<group>",
        },
    )
    tests_group = put(
        _pbx_id("grp:MarcoMovieIOSTests"),
        {"isa": "PBXGroup", "children": test_frefs, "name": "MarcoMovieIOSTests", "sourceTree": "<group>"},
    )
    frameworks_group = put(
        _pbx_id("grp:Frameworks"),
        {"isa": "PBXGroup", "children": ext_fw_frefs, "name": "Frameworks", "sourceTree": "<group>"},
    )
    products_group = put(
        _pbx_id("grp:Products"),
        {
            "isa": "PBXGroup",
            "children": [
                cquickjs_prod_ref,
                clibmpv_prod_ref,
                bridges_prod_ref,
                core_prod_ref,
                app_prod_ref,
                tests_prod_ref,
            ],
            "name": "Products",
            "sourceTree": "<group>",
        },
    )
    main_group = put(
        _pbx_id("grp:Main"),
        {
            "isa": "PBXGroup",
            "children": [
                cquickjs_group,
                clibmpv_group,
                bridges_group,
                core_group,
                app_group,
                tests_group,
                frameworks_group,
                products_group,
            ],
            "sourceTree": "<group>",
        },
    )

    # Build phases
    cquickjs_sources_phase = put(
        _pbx_id("phase:sources:CQuickJS"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": cquickjs_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    clibmpv_sources_phase = put(
        _pbx_id("phase:sources:CLibmpv"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": clibmpv_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    bridges_sources_phase = put(
        _pbx_id("phase:sources:MarcoNativeBridges"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": bridges_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    core_sources_phase = put(
        _pbx_id("phase:sources:MarcoIOSCore"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": core_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_sources_phase = put(
        _pbx_id("phase:sources:MarcoMovieIOS"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": app_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_frameworks_phase = put(
        _pbx_id("phase:frameworks:MarcoMovieIOS"),
        {
            "isa": "PBXFrameworksBuildPhase",
            "buildActionMask": "2147483647",
            "files": app_link_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_resources_phase = put(
        _pbx_id("phase:resources:MarcoMovieIOS"),
        {
            "isa": "PBXResourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": app_resource_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    app_embed_frameworks_phase = put(
        _pbx_id("phase:embed_frameworks:MarcoMovieIOS"),
        {
            "isa": "PBXCopyFilesBuildPhase",
            "buildActionMask": "2147483647",
            "dstPath": "",
            "dstSubfolderSpec": "10",
            "files": embed_fw_bfiles,
            "name": "Embed Frameworks",
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_sources_phase = put(
        _pbx_id("phase:sources:MarcoMovieIOSTests"),
        {
            "isa": "PBXSourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": test_bfiles,
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_frameworks_phase = put(
        _pbx_id("phase:frameworks:MarcoMovieIOSTests"),
        {
            "isa": "PBXFrameworksBuildPhase",
            "buildActionMask": "2147483647",
            "files": [],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )
    tests_resources_phase = put(
        _pbx_id("phase:resources:MarcoMovieIOSTests"),
        {
            "isa": "PBXResourcesBuildPhase",
            "buildActionMask": "2147483647",
            "files": [],
            "runOnlyForDeploymentPostprocessing": "0",
        },
    )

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

    macro_gcc_defs = [f"{m}=1" for m in enabled_macros]
    swift_conds_debug = ["$(inherited)", "DEBUG"] + list(enabled_macros)
    swift_conds_release = ["$(inherited)"] + list(enabled_macros)

    include_search_paths = [
        "$(SRCROOT)/../Sources/CQuickJS/include",
        "$(SRCROOT)/../Sources/CLibmpv/include",
        "$(SRCROOT)/../Sources/MarcoNativeBridges/include",
    ]

    proj_common: dict[str, object] = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_CXX_LANGUAGE_STANDARD": "gnu++17",
        "CLANG_CXX_LIBRARY": "libc++",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CURRENT_PROJECT_VERSION": ios_build,
        "FRAMEWORK_SEARCH_PATHS": list(framework_search_paths),
        "GCC_C_LANGUAGE_STANDARD": "gnu11",
        "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)"] + macro_gcc_defs,
        "IPHONEOS_DEPLOYMENT_TARGET": min_ios,
        "MARKETING_VERSION": ios_ver,
        "SDKROOT": "iphoneos",
        "SUPPORTS_MACCATALYST": "NO",
        "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "YES",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    if is_ios14_compat:
        proj_common["OTHER_LDFLAGS"] = ["$(inherited)", "-Wl,-no_fixup_chains"]
        proj_common["OTHER_CFLAGS"] = ["$(inherited)", "-fno-objc-msgsend-selector-stubs"]
        proj_common["OTHER_CPLUSPLUSFLAGS"] = ["$(inherited)", "-fno-objc-msgsend-selector-stubs"]

    proj_cfg_list = make_config_list(
        "Project",
        {
            **proj_common,
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_debug,
            "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
            "GCC_OPTIMIZATION_LEVEL": "0",
        },
        {
            **proj_common,
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_release,
            "SWIFT_OPTIMIZATION_LEVEL": "-O",
            "SWIFT_COMPILATION_MODE": "wholemodule",
        },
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
            "GCC_PREPROCESSOR_DEFINITIONS": [
                "$(inherited)",
                "_GNU_SOURCE=1",
                'CONFIG_VERSION=\\"ng-0.14.0\\"',
            ],
        },
        {
            **cquickjs_common,
            "GCC_PREPROCESSOR_DEFINITIONS": [
                "$(inherited)",
                "_GNU_SOURCE=1",
                'CONFIG_VERSION=\\"ng-0.14.0\\"',
                "NDEBUG=1",
            ],
        },
    )

    clibmpv_common = {
        "PRODUCT_NAME": "CLibmpv",
        "SKIP_INSTALL": "YES",
        "HEADER_SEARCH_PATHS": [
            "$(SRCROOT)/../Sources/CLibmpv",
            "$(SRCROOT)/../Sources/CLibmpv/include",
        ],
    }
    clibmpv_cfg_list = make_config_list("CLibmpv", clibmpv_common, clibmpv_common)

    bridges_common = {
        "PRODUCT_NAME": "MarcoNativeBridges",
        "SKIP_INSTALL": "YES",
        "HEADER_SEARCH_PATHS": [
            "$(SRCROOT)/../Sources/MarcoNativeBridges/include",
            "$(SRCROOT)/../Sources/CLibmpv/include",
        ],
        "FRAMEWORK_SEARCH_PATHS": list(framework_search_paths),
        "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "GLES_SILENCE_DEPRECATION=1"] + macro_gcc_defs,
    }
    bridges_cfg_list = make_config_list("MarcoNativeBridges", bridges_common, bridges_common)

    core_common = {
        "DEFINES_MODULE": "YES",
        "PRODUCT_MODULE_NAME": "MarcoIOSCore",
        "PRODUCT_NAME": "MarcoIOSCore",
        "SKIP_INSTALL": "YES",
        "HEADER_SEARCH_PATHS": list(include_search_paths),
        "SWIFT_INCLUDE_PATHS": list(include_search_paths),
        "FRAMEWORK_SEARCH_PATHS": list(framework_search_paths),
    }
    core_cfg_list = make_config_list(
        "MarcoIOSCore",
        {
            **core_common,
            "ENABLE_TESTABILITY": "YES",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_debug,
        },
        {
            **core_common,
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_release,
        },
    )

    app_extra_ldflags = ["$(inherited)", "-lc++", "-lz", "-lbz2", "-liconv"]
    if "MARCO_HAS_MPV" in enabled_macros:
        app_extra_ldflags.extend(
            [
                "-weak_framework",
                "OpenGLES",
                "-framework",
                "CoreVideo",
                "-framework",
                "Metal",
                "-framework",
                "QuartzCore",
                "-framework",
                "AudioToolbox",
                "-framework",
                "VideoToolbox",
                "-framework",
                "AVFoundation",
                "-framework",
                "CoreMedia",
            ]
        )

    app_common = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "CODE_SIGNING_ALLOWED": "NO",
        "CODE_SIGN_IDENTITY": "",
        "CODE_SIGN_STYLE": "Manual",
        "COPY_PHASE_STRIP": "NO",
        "DEPLOYMENT_POSTPROCESSING": "NO",
        "FRAMEWORK_SEARCH_PATHS": list(framework_search_paths),
        "HEADER_SEARCH_PATHS": list(include_search_paths),
        "INFOPLIST_FILE": "Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "LIBRARY_SEARCH_PATHS": ["$(inherited)", "$(BUILT_PRODUCTS_DIR)"],
        "OTHER_LDFLAGS": list(app_extra_ldflags),
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_IDENTIFIER,
        "PRODUCT_NAME": "MarcoMovieIOS",
        "STRIP_INSTALLED_PRODUCT": "NO",
        "STRIP_SWIFT_SYMBOLS": "NO",
        "SWIFT_INCLUDE_PATHS": ["$(BUILT_PRODUCTS_DIR)"] + list(include_search_paths),
    }
    app_debug = {
        **app_common,
        "DEAD_CODE_STRIPPING": "NO",
        "DEFINES_MODULE": "YES",
        "ENABLE_TESTABILITY": "YES",
        "OTHER_LDFLAGS": list(app_extra_ldflags) + ["-force_load", "$(BUILT_PRODUCTS_DIR)/libMarcoIOSCore.a"],
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_debug,
    }
    app_release = {
        **app_common,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_release,
    }
    app_cfg_list = make_config_list("MarcoMovieIOS", app_debug, app_release)

    tests_common = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "CODE_SIGN_STYLE": "Manual",
        "FRAMEWORK_SEARCH_PATHS": list(framework_search_paths),
        "GENERATE_INFOPLIST_FILE": "YES",
        "HEADER_SEARCH_PATHS": list(include_search_paths),
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
        "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_IDENTIFIER}.tests",
        "PRODUCT_NAME": "MarcoMovieIOSTests",
        "SWIFT_INCLUDE_PATHS": ["$(BUILT_PRODUCTS_DIR)"] + list(include_search_paths),
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/MarcoMovieIOS.app/MarcoMovieIOS",
    }
    tests_cfg_list = make_config_list(
        "MarcoMovieIOSTests",
        {**tests_common, "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_debug},
        {**tests_common, "SWIFT_ACTIVE_COMPILATION_CONDITIONS": swift_conds_release},
    )

    # Targets & dependencies
    project_id = _pbx_id("project:MarcoMovieIOS")
    cquickjs_target_id = _pbx_id("target:CQuickJS")
    clibmpv_target_id = _pbx_id("target:CLibmpv")
    bridges_target_id = _pbx_id("target:MarcoNativeBridges")
    core_target_id = _pbx_id("target:MarcoIOSCore")
    app_target_id = _pbx_id("target:MarcoMovieIOS")
    tests_target_id = _pbx_id("target:MarcoMovieIOSTests")

    def make_dep(owner_tag: str, dep_target_id: str, dep_name: str) -> str:
        proxy_id = put(
            _pbx_id(f"proxy:{owner_tag}->{dep_name}"),
            {
                "isa": "PBXContainerItemProxy",
                "containerPortal": project_id,
                "proxyType": "1",
                "remoteGlobalIDString": dep_target_id,
                "remoteInfo": dep_name,
            },
        )
        return put(
            _pbx_id(f"dep:{owner_tag}->{dep_name}"),
            {"isa": "PBXTargetDependency", "target": dep_target_id, "targetProxy": proxy_id},
        )

    put(
        cquickjs_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": cquickjs_cfg_list,
            "buildPhases": [cquickjs_sources_phase],
            "buildRules": [],
            "dependencies": [],
            "name": "CQuickJS",
            "productName": "CQuickJS",
            "productReference": cquickjs_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )
    put(
        clibmpv_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": clibmpv_cfg_list,
            "buildPhases": [clibmpv_sources_phase],
            "buildRules": [],
            "dependencies": [],
            "name": "CLibmpv",
            "productName": "CLibmpv",
            "productReference": clibmpv_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )
    put(
        bridges_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": bridges_cfg_list,
            "buildPhases": [bridges_sources_phase],
            "buildRules": [],
            "dependencies": [make_dep("bridges", clibmpv_target_id, "CLibmpv")],
            "name": "MarcoNativeBridges",
            "productName": "MarcoNativeBridges",
            "productReference": bridges_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )
    put(
        core_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": core_cfg_list,
            "buildPhases": [core_sources_phase],
            "buildRules": [],
            "dependencies": [
                make_dep("core", cquickjs_target_id, "CQuickJS"),
                make_dep("core", clibmpv_target_id, "CLibmpv"),
                make_dep("core", bridges_target_id, "MarcoNativeBridges"),
            ],
            "name": "MarcoIOSCore",
            "productName": "MarcoIOSCore",
            "productReference": core_prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
    )

    app_build_phases = [app_sources_phase, app_frameworks_phase, app_resources_phase]
    if embed_fw_bfiles:
        app_build_phases.append(app_embed_frameworks_phase)

    put(
        app_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": app_cfg_list,
            "buildPhases": app_build_phases,
            "buildRules": [],
            "dependencies": [
                make_dep("app", cquickjs_target_id, "CQuickJS"),
                make_dep("app", clibmpv_target_id, "CLibmpv"),
                make_dep("app", bridges_target_id, "MarcoNativeBridges"),
                make_dep("app", core_target_id, "MarcoIOSCore"),
            ],
            "name": "MarcoMovieIOS",
            "productName": "MarcoMovieIOS",
            "productReference": app_prod_ref,
            "productType": "com.apple.product-type.application",
        },
    )
    put(
        tests_target_id,
        {
            "isa": "PBXNativeTarget",
            "buildConfigurationList": tests_cfg_list,
            "buildPhases": [tests_sources_phase, tests_frameworks_phase, tests_resources_phase],
            "buildRules": [],
            "dependencies": [make_dep("tests", app_target_id, "MarcoMovieIOS")],
            "name": "MarcoMovieIOSTests",
            "productName": "MarcoMovieIOSTests",
            "productReference": tests_prod_ref,
            "productType": "com.apple.product-type.bundle.unit-test",
        },
    )

    put(
        project_id,
        {
            "isa": "PBXProject",
            "attributes": {
                "LastSwiftUpdateCheck": "1600",
                "LastUpgradeCheck": "1600",
                "TargetAttributes": {
                    tests_target_id: {"TestTargetID": app_target_id},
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
            "targets": [
                cquickjs_target_id,
                clibmpv_target_id,
                bridges_target_id,
                core_target_id,
                app_target_id,
                tests_target_id,
            ],
        },
    )

    pbx_root = {
        "archiveVersion": "1",
        "classes": {},
        "objectVersion": "56",
        "objects": objects,
        "rootObject": project_id,
    }
    pbxproj_path = xcodeproj_dir / "project.pbxproj"
    pbxproj_path.write_bytes(plistlib.dumps(pbx_root, fmt=plistlib.FMT_XML, sort_keys=True))

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
   <BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{cquickjs_target_id}" BuildableName="libCQuickJS.a" BlueprintName="CQuickJS" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{clibmpv_target_id}" BuildableName="libCLibmpv.a" BlueprintName="CLibmpv" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{bridges_target_id}" BuildableName="libMarcoNativeBridges.a" BlueprintName="MarcoNativeBridges" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{core_target_id}" BuildableName="libMarcoIOSCore.a" BlueprintName="MarcoIOSCore" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target_id}" BuildableName="MarcoMovieIOS.app" BlueprintName="MarcoMovieIOS" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests_target_id}" BuildableName="MarcoMovieIOSTests.xctest" BlueprintName="MarcoMovieIOSTests" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
         <TestableReference skipped="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests_target_id}" BuildableName="MarcoMovieIOSTests.xctest" BlueprintName="MarcoMovieIOSTests" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target_id}" BuildableName="MarcoMovieIOS.app" BlueprintName="MarcoMovieIOS" ReferencedContainer="container:MarcoMovieIOS.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""
    (xcschemes_dir / "MarcoMovieIOS.xcscheme").write_text(scheme_xml, encoding="utf-8")
    return pbxproj_path


def prepare_all(
    *,
    min_ios: str | None = None,
    light_simulator: bool = False,
    sdk: str = "iphoneos",
    python_stage_dir: Path | None = None,
    catpaw_frameworks_dir: Path | None = None,
    mpv_xcframeworks_dir: Path | None = None,
    fetch_mpv_dir: Path | None = None,
) -> dict[str, object]:
    effective_min_ios = (min_ios or os.environ.get("MARCOMOVIE_IOS_MIN_TARGET") or DEFAULT_MIN_IOS).strip()

    if fetch_mpv_dir is not None:
        fetched = fetch_mpv_xcframeworks(fetch_mpv_dir)
        if mpv_xcframeworks_dir is None and not light_simulator:
            mpv_xcframeworks_dir = fetched

    copied_qjs = sync_quickjs_sources()
    copied_js = sync_js_host_assets()
    copied_catpaw = sync_catpaw_assets()
    copied_shaders = sync_shader_assets()
    copied_ui_spec = sync_ui_spec_assets()
    generate_ios_xcassets()
    launch_storyboard = generate_launch_storyboard()
    info_plist = generate_info_plist(min_ios=effective_min_ios)

    python_fw: Path | None = None
    catpaw_fw: Path | None = None
    mpv_fw: Path | None = None
    mpv_embed_fws: list[Path] = []
    if not light_simulator:
        if python_stage_dir is not None:
            python_fw = discover_python_framework(python_stage_dir)
        if catpaw_frameworks_dir is not None:
            catpaw_fw = discover_catpaw_framework(catpaw_frameworks_dir, sdk=sdk)
        if mpv_xcframeworks_dir is not None:
            mpv_fw, mpv_embed_fws = discover_mpv_frameworks(mpv_xcframeworks_dir, sdk=sdk)

    pbxproj = generate_xcodeproj(
        min_ios=effective_min_ios,
        light_simulator=light_simulator,
        sdk=sdk,
        python_framework=python_fw,
        catpaw_framework=catpaw_fw,
        mpv_framework=mpv_fw,
        mpv_embed_frameworks=mpv_embed_fws,
    )

    enabled_runtimes: list[str] = []
    if not light_simulator:
        if python_fw is not None:
            enabled_runtimes.append("MARCO_HAS_CPYTHON")
        if catpaw_fw is not None:
            enabled_runtimes.append("MARCO_HAS_CATPAW")
        if mpv_fw is not None:
            enabled_runtimes.append("MARCO_HAS_MPV")

    return {
        "mode": "light-simulator" if light_simulator else "full",
        "min_ios": effective_min_ios,
        "sdk": sdk,
        "enabled_macros": enabled_runtimes,
        "quickjs_files": len(copied_qjs),
        "js_host_files": len(copied_js),
        "catpaw_files": len(copied_catpaw),
        "shader_files": len(copied_shaders),
        "ui_spec_files": len(copied_ui_spec),
        "launch_storyboard": str(launch_storyboard),
        "info_plist": str(info_plist),
        "pbxproj": str(pbxproj),
    }


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--light-simulator",
        action="store_true",
        help="Skip CPython/NodeMobile/Mpv frameworks and define zero MARCO_HAS_* macros (fast 8GB Mac / Simulator build)",
    )
    parser.add_argument(
        "--min-ios",
        default=None,
        help="Minimum iOS deployment target (default: $MARCOMOVIE_IOS_MIN_TARGET or 15.0; 14.0 adds Xcode 16 compat flags)",
    )
    parser.add_argument(
        "--sdk",
        choices=("iphoneos", "iphonesimulator"),
        default="iphoneos",
        help="Target SDK for selecting XCFramework slices",
    )
    parser.add_argument("--python-stage-dir", type=Path, default=None, help="Staged CPython runtime directory")
    parser.add_argument("--catpaw-frameworks-dir", type=Path, default=None, help="Directory containing NodeMobile.xcframework")
    parser.add_argument("--mpv-xcframeworks-dir", type=Path, default=None, help="Directory containing Mpv.xcframework & companion XCFrameworks")
    parser.add_argument("--fetch-mpv-dir", type=Path, default=None, help="Fetch & verify pinned libmpv v0.6.0 XCFrameworks into directory")
    parser.add_argument("--embed-runtimes", action="store_true", help="Embed staged frameworks/runtime assets into a built --app bundle")
    parser.add_argument("--app", type=Path, default=None, help="Path to built MarcoMovieIOS.app (used with --embed-runtimes)")
    args = parser.parse_args(argv)

    if args.embed_runtimes:
        if args.app is None:
            parser.error("--embed-runtimes requires --app <MarcoMovieIOS.app>")
        mpv_dir = args.mpv_xcframeworks_dir
        if args.fetch_mpv_dir is not None:
            fetched = fetch_mpv_xcframeworks(args.fetch_mpv_dir)
            mpv_dir = mpv_dir or fetched
        result = embed_runtimes_into_app(
            args.app,
            sdk=args.sdk,
            python_stage_dir=args.python_stage_dir,
            catpaw_frameworks_dir=args.catpaw_frameworks_dir,
            mpv_xcframeworks_dir=mpv_dir,
        )
        print(
            f"Embedded {len(result['embedded_frameworks'])} runtime framework(s) into {result['app']}: "
            + ", ".join(result["embedded_frameworks"])
        )
        return

    summary = prepare_all(
        min_ios=args.min_ios,
        light_simulator=args.light_simulator,
        sdk=args.sdk,
        python_stage_dir=args.python_stage_dir,
        catpaw_frameworks_dir=args.catpaw_frameworks_dir,
        mpv_xcframeworks_dir=args.mpv_xcframeworks_dir,
        fetch_mpv_dir=args.fetch_mpv_dir,
    )
    macros_desc = ", ".join(summary["enabled_macros"]) if summary["enabled_macros"] else "none (light-simulator)"
    print(
        f"Prepared iOS workspace ({summary['mode']}, min-ios={summary['min_ios']}, sdk={summary['sdk']}, "
        f"macros={macros_desc}): {summary['quickjs_files']} QuickJS files, "
        f"{summary['js_host_files']} JS host scripts, {summary['catpaw_files']} CatPaw assets, "
        f"{summary['shader_files']} Anime4K shader files, Xcode project -> {summary['pbxproj']}"
    )


if __name__ == "__main__":
    main()
