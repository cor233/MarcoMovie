// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'series_scraper.dart';
import 'tmdb_service.dart';

// =============================================================================
// 1. Pure-Dart Transparent PNG Pixel Verifier, Auto-Trimmer & Encoder
// =============================================================================

/// Result of pure-Dart PNG alpha verification and tight bounding-box trimming.
///
/// Contains ZERO Flutter (`dart:ui`) types so it passes safely across
/// `Isolate.run(...)` boundaries and works in headless isolates and unit tests.
class VerifiedClearLogoResult {
  final Uint8List pngBytes;
  final int width;
  final int height;
  final int originalWidth;
  final int originalHeight;
  final double transparentRatio;
  final double visibleRatio;

  const VerifiedClearLogoResult({
    required this.pngBytes,
    required this.width,
    required this.height,
    required this.originalWidth,
    required this.originalHeight,
    required this.transparentRatio,
    required this.visibleRatio,
  });

  double get aspectRatio => height > 0 ? width / height : 1.0;
}

const List<int> _pngSignature = <int>[137, 80, 78, 71, 13, 10, 26, 10];
const int _maxClearLogoPngBytes = 4 * 1024 * 1024;
const int _maxPngDimension = 4096;
const int _minRawLogoWidth = 40;
const int _minRawLogoHeight = 16;
const int _minTrimmedLogoWidth = 32;
const int _minTrimmedLogoHeight = 12;

final Uint32List _crc32Table = _buildCrc32Table();

Uint32List _buildCrc32Table() {
  final table = Uint32List(256);
  for (int n = 0; n < 256; n++) {
    int c = n;
    for (int k = 0; k < 8; k++) {
      if ((c & 1) != 0) {
        c = 0xEDB88320 ^ (c >>> 1);
      } else {
        c = c >>> 1;
      }
    }
    table[n] = c;
  }
  return table;
}

int _computeCrc32(List<int> data, [int start = 0, int? end]) {
  final limit = end ?? data.length;
  int crc = 0xFFFFFFFF;
  for (int i = start; i < limit; i++) {
    crc = _crc32Table[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

int _readUint32BE(Uint8List bytes, int offset) {
  return ((bytes[offset] & 0xFF) << 24) |
      ((bytes[offset + 1] & 0xFF) << 16) |
      ((bytes[offset + 2] & 0xFF) << 8) |
      (bytes[offset + 3] & 0xFF);
}

void _writeUint32BE(BytesBuilder out, int value) {
  out.addByte((value >>> 24) & 0xFF);
  out.addByte((value >>> 16) & 0xFF);
  out.addByte((value >>> 8) & 0xFF);
  out.addByte(value & 0xFF);
}

int _paethPredictor(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

bool _hasPngSignature(Uint8List bytes) {
  if (bytes.length < 33) return false;
  for (int i = 0; i < 8; i++) {
    if (bytes[i] != _pngSignature[i]) return false;
  }
  return true;
}

Uint8List? _unfilterScanline(
  int filterType,
  Uint8List src,
  int srcOffset,
  int rowBytes,
  Uint8List? prevRow,
  int bpp,
) {
  final row = Uint8List(rowBytes);
  switch (filterType) {
    case 0: // None
      row.setRange(0, rowBytes, src, srcOffset);
      return row;
    case 1: // Sub
      for (int i = 0; i < rowBytes; i++) {
        final left = i >= bpp ? row[i - bpp] : 0;
        row[i] = (src[srcOffset + i] + left) & 0xFF;
      }
      return row;
    case 2: // Up
      if (prevRow == null) {
        row.setRange(0, rowBytes, src, srcOffset);
      } else {
        for (int i = 0; i < rowBytes; i++) {
          row[i] = (src[srcOffset + i] + prevRow[i]) & 0xFF;
        }
      }
      return row;
    case 3: // Average
      for (int i = 0; i < rowBytes; i++) {
        final left = i >= bpp ? row[i - bpp] : 0;
        final up = prevRow != null ? prevRow[i] : 0;
        row[i] = (src[srcOffset + i] + ((left + up) >> 1)) & 0xFF;
      }
      return row;
    case 4: // Paeth
      for (int i = 0; i < rowBytes; i++) {
        final left = i >= bpp ? row[i - bpp] : 0;
        final up = prevRow != null ? prevRow[i] : 0;
        final upLeft = (i >= bpp && prevRow != null) ? prevRow[i - bpp] : 0;
        row[i] = (src[srcOffset + i] + _paethPredictor(left, up, upLeft)) & 0xFF;
      }
      return row;
    default:
      return null;
  }
}

void _writeDecodedPixelToRgba({
  required Uint8List rgba,
  required int pixelIndex,
  required Uint8List row,
  required int x,
  required int colorType,
  required int bitDepth,
  Uint8List? plte,
  Uint8List? trns,
}) {
  final dst = pixelIndex * 4;
  switch (colorType) {
    case 6: // RGBA 8-bit
      final s = x * 4;
      rgba[dst] = row[s];
      rgba[dst + 1] = row[s + 1];
      rgba[dst + 2] = row[s + 2];
      rgba[dst + 3] = row[s + 3];
      return;
    case 4: // Grayscale + Alpha 8-bit
      final s = x * 2;
      final g = row[s];
      rgba[dst] = g;
      rgba[dst + 1] = g;
      rgba[dst + 2] = g;
      rgba[dst + 3] = row[s + 1];
      return;
    case 3: // Indexed palette with tRNS alpha table
      int paletteIndex;
      if (bitDepth == 8) {
        paletteIndex = row[x];
      } else {
        final pixelsPerByte = 8 ~/ bitDepth;
        final byteVal = row[x ~/ pixelsPerByte];
        final shift = 8 - bitDepth * ((x % pixelsPerByte) + 1);
        final mask = (1 << bitDepth) - 1;
        paletteIndex = (byteVal >> shift) & mask;
      }
      final pOffset = paletteIndex * 3;
      if (plte != null && pOffset + 2 < plte.length) {
        rgba[dst] = plte[pOffset];
        rgba[dst + 1] = plte[pOffset + 1];
        rgba[dst + 2] = plte[pOffset + 2];
      }
      rgba[dst + 3] =
          (trns != null && paletteIndex < trns.length) ? trns[paletteIndex] : 255;
      return;
    case 2: // RGB 8-bit with 6-byte tRNS single transparent color
      final s = x * 3;
      final r = row[s];
      final g = row[s + 1];
      final b = row[s + 2];
      rgba[dst] = r;
      rgba[dst + 1] = g;
      rgba[dst + 2] = b;
      final isTransparentKey = trns != null &&
          trns.length >= 6 &&
          r == trns[1] &&
          g == trns[3] &&
          b == trns[5];
      rgba[dst + 3] = isTransparentKey ? 0 : 255;
      return;
    case 0: // Grayscale 8-bit with 2-byte tRNS single transparent color
      final g = row[x];
      rgba[dst] = g;
      rgba[dst + 1] = g;
      rgba[dst + 2] = g;
      final isTransparentKey = trns != null && trns.length >= 2 && g == trns[1];
      rgba[dst + 3] = isTransparentKey ? 0 : 255;
      return;
  }
}

({Uint8List rgba, int width, int height})? _decodePngToRgba(Uint8List rawBytes) {
  if (rawBytes.length > _maxClearLogoPngBytes || !_hasPngSignature(rawBytes)) {
    return null;
  }

  int? width;
  int? height;
  int bitDepth = 0;
  int colorType = -1;
  int interlaceMethod = 0;
  Uint8List? plte;
  Uint8List? trns;
  final idatBuilder = BytesBuilder(copy: false);

  int offset = 8;
  bool seenIhdr = false;
  while (offset + 12 <= rawBytes.length) {
    final length = _readUint32BE(rawBytes, offset);
    if (length < 0 || offset + 12 + length > rawBytes.length) {
      return null;
    }
    final t0 = rawBytes[offset + 4];
    final t1 = rawBytes[offset + 5];
    final t2 = rawBytes[offset + 6];
    final t3 = rawBytes[offset + 7];
    final dataStart = offset + 8;

    // IHDR
    if (t0 == 0x49 && t1 == 0x48 && t2 == 0x44 && t3 == 0x52) {
      if (seenIhdr || length != 13) return null;
      seenIhdr = true;
      width = _readUint32BE(rawBytes, dataStart);
      height = _readUint32BE(rawBytes, dataStart + 4);
      bitDepth = rawBytes[dataStart + 8];
      colorType = rawBytes[dataStart + 9];
      final compression = rawBytes[dataStart + 10];
      final filterMethod = rawBytes[dataStart + 11];
      interlaceMethod = rawBytes[dataStart + 12];
      if (compression != 0 ||
          filterMethod != 0 ||
          (interlaceMethod != 0 && interlaceMethod != 1)) {
        return null;
      }
      if (width < _minRawLogoWidth ||
          height < _minRawLogoHeight ||
          width > _maxPngDimension ||
          height > _maxPngDimension) {
        return null;
      }
      if (colorType == 3) {
        if (bitDepth != 1 && bitDepth != 2 && bitDepth != 4 && bitDepth != 8) {
          return null;
        }
      } else if (bitDepth != 8) {
        return null;
      }
      if (colorType != 0 &&
          colorType != 2 &&
          colorType != 3 &&
          colorType != 4 &&
          colorType != 6) {
        return null;
      }
    } else if (t0 == 0x50 && t1 == 0x4C && t2 == 0x54 && t3 == 0x45) {
      // PLTE
      if (length == 0 || length % 3 != 0) return null;
      plte = Uint8List.sublistView(rawBytes, dataStart, dataStart + length);
    } else if (t0 == 0x74 && t1 == 0x52 && t2 == 0x4E && t3 == 0x53) {
      // tRNS
      trns = Uint8List.sublistView(rawBytes, dataStart, dataStart + length);
    } else if (t0 == 0x49 && t1 == 0x44 && t2 == 0x41 && t3 == 0x54) {
      // IDAT
      if (!seenIhdr) return null;
      idatBuilder.add(
        Uint8List.sublistView(rawBytes, dataStart, dataStart + length),
      );
    } else if (t0 == 0x49 && t1 == 0x45 && t2 == 0x4E && t3 == 0x44) {
      // IEND
      break;
    }

    offset = dataStart + length + 4;
  }

  if (!seenIhdr || width == null || height == null || idatBuilder.isEmpty) {
    return null;
  }

  // Immediately reject opaque RGB / Grayscale / Indexed PNGs lacking alpha/tRNS.
  if (colorType == 0 || colorType == 2) {
    if (trns == null) return null;
  } else if (colorType == 3) {
    if (plte == null || trns == null || trns.isEmpty) return null;
  }

  final int channels = switch (colorType) {
    6 => 4,
    4 => 2,
    2 => 3,
    0 => 1,
    3 => 1,
    _ => 0,
  };
  if (channels == 0) return null;

  final int bpp = math.max(1, (channels * bitDepth + 7) >> 3);

  Uint8List decompressed;
  try {
    final decodedList = zlib.decode(idatBuilder.takeBytes());
    decompressed =
        decodedList is Uint8List ? decodedList : Uint8List.fromList(decodedList);
  } catch (_) {
    return null;
  }

  final rgba = Uint8List(width * height * 4);

  if (interlaceMethod == 0) {
    final rowBytes = (width * channels * bitDepth + 7) >> 3;
    final expectedLen = height * (1 + rowBytes);
    if (decompressed.length < expectedLen) return null;

    Uint8List? prevRow;
    int pos = 0;
    for (int y = 0; y < height; y++) {
      final filterType = decompressed[pos++];
      final row = _unfilterScanline(
        filterType,
        decompressed,
        pos,
        rowBytes,
        prevRow,
        bpp,
      );
      if (row == null) return null;
      pos += rowBytes;
      final rowBase = y * width;
      for (int x = 0; x < width; x++) {
        _writeDecodedPixelToRgba(
          rgba: rgba,
          pixelIndex: rowBase + x,
          row: row,
          x: x,
          colorType: colorType,
          bitDepth: bitDepth,
          plte: plte,
          trns: trns,
        );
      }
      prevRow = row;
    }
  } else {
    // Adam7 interlaced PNG support
    const startX = <int>[0, 4, 0, 2, 0, 1, 0];
    const startY = <int>[0, 0, 4, 0, 2, 0, 1];
    const stepX = <int>[8, 8, 4, 4, 2, 2, 1];
    const stepY = <int>[8, 8, 8, 4, 4, 2, 2];

    int pos = 0;
    for (int pass = 0; pass < 7; pass++) {
      final passW = (width - startX[pass] + stepX[pass] - 1) ~/ stepX[pass];
      final passH = (height - startY[pass] + stepY[pass] - 1) ~/ stepY[pass];
      if (passW <= 0 || passH <= 0) continue;
      final rowBytes = (passW * channels * bitDepth + 7) >> 3;
      if (pos + passH * (1 + rowBytes) > decompressed.length) return null;
      Uint8List? prevRow;
      for (int py = 0; py < passH; py++) {
        final filterType = decompressed[pos++];
        final row = _unfilterScanline(
          filterType,
          decompressed,
          pos,
          rowBytes,
          prevRow,
          bpp,
        );
        if (row == null) return null;
        pos += rowBytes;
        final dstY = startY[pass] + py * stepY[pass];
        for (int px = 0; px < passW; px++) {
          final dstX = startX[pass] + px * stepX[pass];
          _writeDecodedPixelToRgba(
            rgba: rgba,
            pixelIndex: dstY * width + dstX,
            row: row,
            x: px,
            colorType: colorType,
            bitDepth: bitDepth,
            plte: plte,
            trns: trns,
          );
        }
        prevRow = row;
      }
    }
  }

  return (rgba: rgba, width: width, height: height);
}

void _writePngChunk(BytesBuilder out, String type, List<int> data) {
  _writeUint32BE(out, data.length);
  final typeAndData = Uint8List(4 + data.length);
  typeAndData[0] = type.codeUnitAt(0);
  typeAndData[1] = type.codeUnitAt(1);
  typeAndData[2] = type.codeUnitAt(2);
  typeAndData[3] = type.codeUnitAt(3);
  if (data.isNotEmpty) {
    typeAndData.setRange(4, 4 + data.length, data);
  }
  out.add(typeAndData);
  _writeUint32BE(out, _computeCrc32(typeAndData));
}

/// Encodes canonical 8-bit RGBA pixels into a minimal valid PNG (`IHDR`
/// colorType 6 + zlib `IDAT` + `IEND` with IEEE CRC-32).
Uint8List encodeRgbaToPng(Uint8List rgba, int width, int height) {
  final ihdr = Uint8List(13);
  ihdr[0] = (width >>> 24) & 0xFF;
  ihdr[1] = (width >>> 16) & 0xFF;
  ihdr[2] = (width >>> 8) & 0xFF;
  ihdr[3] = width & 0xFF;
  ihdr[4] = (height >>> 24) & 0xFF;
  ihdr[5] = (height >>> 16) & 0xFF;
  ihdr[6] = (height >>> 8) & 0xFF;
  ihdr[7] = height & 0xFF;
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0; // deflate compression
  ihdr[11] = 0; // adaptive filter
  ihdr[12] = 0; // non-interlaced

  final rowStride = width * 4;
  final rawScanlines = Uint8List(height * (1 + rowStride));
  for (int y = 0; y < height; y++) {
    final dstRow = y * (1 + rowStride);
    rawScanlines[dstRow] = 0; // filter None
    rawScanlines.setRange(
      dstRow + 1,
      dstRow + 1 + rowStride,
      rgba,
      y * rowStride,
    );
  }
  final compressed = zlib.encode(rawScanlines);

  final out = BytesBuilder(copy: false);
  out.add(_pngSignature);
  _writePngChunk(out, 'IHDR', ihdr);
  _writePngChunk(out, 'IDAT', compressed);
  _writePngChunk(out, 'IEND', const <int>[]);
  return out.takeBytes();
}

/// Verifies that [rawBytes] is a genuinely transparent PNG logo (not an opaque
/// poster/banner disguised as `.png`) and auto-trims transparent padding down
/// to its tight visible bounding box plus a `2px` safety margin.
///
/// Safe to run inside `Isolate.run(() => verifyAndTrimClearLogoPng(bytes))`.
/// Returns `null` if invalid, opaque, empty, or out of aspect-ratio bounds.
VerifiedClearLogoResult? verifyAndTrimClearLogoPng(
  Uint8List rawBytes, {
  double minAspectRatio = 0.65,
}) {
  final decoded = _decodePngToRgba(rawBytes);
  if (decoded == null) return null;

  final w = decoded.width;
  final h = decoded.height;
  final rgba = decoded.rgba;

  // 1. Strict 4-corner alpha transparency check: kills solid-rect banners.
  final cw = math.min(3, w);
  final ch = math.min(3, h);
  final cornerPixels = cw * ch;
  final corners = <(int, int)>[
    (0, 0),
    (w - cw, 0),
    (0, h - ch),
    (w - cw, h - ch),
  ];
  for (final (ox, oy) in corners) {
    int alphaSum = 0;
    bool hasClearPixel = false;
    for (int dy = 0; dy < ch; dy++) {
      final rowStart = (oy + dy) * w + ox;
      for (int dx = 0; dx < cw; dx++) {
        final a = rgba[(rowStart + dx) * 4 + 3];
        alphaSum += a;
        if (a <= 16) hasClearPixel = true;
      }
    }
    final avgAlpha = alphaSum / cornerPixels;
    if (avgAlpha > 28.0 || !hasClearPixel) {
      return null;
    }
  }

  // 2. Coverage & tight visible bounding box scan.
  int transparentCount = 0;
  int visibleCount = 0;
  int minX = w;
  int minY = h;
  int maxX = -1;
  int maxY = -1;

  for (int y = 0; y < h; y++) {
    final rowOffset = y * w;
    for (int x = 0; x < w; x++) {
      final a = rgba[(rowOffset + x) * 4 + 3];
      if (a <= 20) {
        transparentCount++;
      }
      if (a >= 48) {
        visibleCount++;
      }
      if (a >= 24) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }

  final totalPixels = w * h;
  final transparentRatio = transparentCount / totalPixels;
  final visibleRatio = visibleCount / totalPixels;

  if (transparentRatio < 0.12 ||
      visibleRatio < 0.015 ||
      visibleRatio > 0.88 ||
      maxX < minX ||
      maxY < minY) {
    return null;
  }

  // 3. Tight bounding box with 2px safety padding clamped to image bounds.
  final trimMinX = math.max(0, minX - 2);
  final trimMinY = math.max(0, minY - 2);
  final trimMaxX = math.min(w - 1, maxX + 2);
  final trimMaxY = math.min(h - 1, maxY + 2);
  final trimmedW = trimMaxX - trimMinX + 1;
  final trimmedH = trimMaxY - trimMinY + 1;

  if (trimmedW < _minTrimmedLogoWidth || trimmedH < _minTrimmedLogoHeight) {
    return null;
  }
  final aspectRatio = trimmedW / trimmedH;
  if (aspectRatio < minAspectRatio || aspectRatio > 14.0) {
    return null;
  }

  final trimmedRgba = Uint8List(trimmedW * trimmedH * 4);
  for (int dy = 0; dy < trimmedH; dy++) {
    final srcRowStart = ((trimMinY + dy) * w + trimMinX) * 4;
    final dstRowStart = dy * trimmedW * 4;
    trimmedRgba.setRange(
      dstRowStart,
      dstRowStart + trimmedW * 4,
      rgba,
      srcRowStart,
    );
  }

  final trimmedPng = encodeRgbaToPng(trimmedRgba, trimmedW, trimmedH);
  return VerifiedClearLogoResult(
    pngBytes: trimmedPng,
    width: trimmedW,
    height: trimmedH,
    originalWidth: w,
    originalHeight: h,
    transparentRatio: transparentRatio,
    visibleRatio: visibleRatio,
  );
}

// =============================================================================
// 2. Stylized Hero Artwork Model
// =============================================================================

/// Resolved hero artwork pair combining a clean textless 16:9 backdrop and a
/// pixel-verified, auto-trimmed transparent PNG ClearLogo.
class StylizedHeroArtwork {
  final String cacheKey;
  final String title;
  final String year;
  final String cleanBackdropUrl;
  final Map<String, String> cleanBackdropHeaders;
  final bool backdropIsTextless;

  /// `'douban' | 'bilibili' | 'tmdb_textless' | 'tmdb_mirror' | ''`
  final String backdropSource;
  final String clearLogoUrl;
  final Uint8List? clearLogoPngBytes;
  final String clearLogoDiskPath;
  final int clearLogoWidth;
  final int clearLogoHeight;
  final double clearLogoAspectRatio;

  /// `'bing_png' | 'bilibili' | 'bangumi' | 'tmdb_logo' | 'fanart' | ''`
  final String logoSource;
  final DateTime resolvedAt;

  const StylizedHeroArtwork({
    required this.cacheKey,
    required this.title,
    this.year = '',
    this.cleanBackdropUrl = '',
    this.cleanBackdropHeaders = const <String, String>{},
    this.backdropIsTextless = false,
    this.backdropSource = '',
    this.clearLogoUrl = '',
    this.clearLogoPngBytes,
    this.clearLogoDiskPath = '',
    this.clearLogoWidth = 0,
    this.clearLogoHeight = 0,
    this.clearLogoAspectRatio = 0.0,
    this.logoSource = '',
    required this.resolvedAt,
  });

  bool get hasCleanBackdrop => cleanBackdropUrl.isNotEmpty;
  bool get hasClearLogo =>
      (clearLogoPngBytes != null && clearLogoPngBytes!.isNotEmpty) ||
      clearLogoDiskPath.isNotEmpty;
  bool get isComplete => hasCleanBackdrop && hasClearLogo;

  StylizedHeroArtwork copyWith({
    String? cacheKey,
    String? title,
    String? year,
    String? cleanBackdropUrl,
    Map<String, String>? cleanBackdropHeaders,
    bool? backdropIsTextless,
    String? backdropSource,
    String? clearLogoUrl,
    Uint8List? clearLogoPngBytes,
    bool clearLogoBytes = false,
    String? clearLogoDiskPath,
    int? clearLogoWidth,
    int? clearLogoHeight,
    double? clearLogoAspectRatio,
    String? logoSource,
    DateTime? resolvedAt,
  }) {
    return StylizedHeroArtwork(
      cacheKey: cacheKey ?? this.cacheKey,
      title: title ?? this.title,
      year: year ?? this.year,
      cleanBackdropUrl: cleanBackdropUrl ?? this.cleanBackdropUrl,
      cleanBackdropHeaders: cleanBackdropHeaders ?? this.cleanBackdropHeaders,
      backdropIsTextless: backdropIsTextless ?? this.backdropIsTextless,
      backdropSource: backdropSource ?? this.backdropSource,
      clearLogoUrl: clearLogoUrl ?? this.clearLogoUrl,
      clearLogoPngBytes: clearLogoBytes
          ? null
          : (clearLogoPngBytes ?? this.clearLogoPngBytes),
      clearLogoDiskPath: clearLogoDiskPath ?? this.clearLogoDiskPath,
      clearLogoWidth: clearLogoWidth ?? this.clearLogoWidth,
      clearLogoHeight: clearLogoHeight ?? this.clearLogoHeight,
      clearLogoAspectRatio: clearLogoAspectRatio ?? this.clearLogoAspectRatio,
      logoSource: logoSource ?? this.logoSource,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  Map<String, dynamic> toMetaJson() => <String, dynamic>{
        'cacheKey': cacheKey,
        'title': title,
        'year': year,
        'cleanBackdropUrl': cleanBackdropUrl,
        'cleanBackdropHeaders': cleanBackdropHeaders,
        'backdropIsTextless': backdropIsTextless,
        'backdropSource': backdropSource,
        'clearLogoUrl': clearLogoUrl,
        'clearLogoDiskPath': clearLogoDiskPath,
        'clearLogoWidth': clearLogoWidth,
        'clearLogoHeight': clearLogoHeight,
        'clearLogoAspectRatio': clearLogoAspectRatio,
        'logoSource': logoSource,
        'resolvedAtMs': resolvedAt.millisecondsSinceEpoch,
      };

  factory StylizedHeroArtwork.fromMetaJson(
    Map<String, dynamic> json, {
    Uint8List? clearLogoPngBytes,
    String? clearLogoDiskPath,
  }) {
    final rawHeaders = json['cleanBackdropHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final k = entry.key.toString().trim();
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          headers[k] = v;
        }
      }
    }
    final width = (json['clearLogoWidth'] as num?)?.toInt() ?? 0;
    final height = (json['clearLogoHeight'] as num?)?.toInt() ?? 0;
    final rawRatio = json['clearLogoAspectRatio'];
    final ratio = rawRatio is num
        ? rawRatio.toDouble()
        : (height > 0 ? width / height : 0.0);
    final resolvedMs = (json['resolvedAtMs'] as num?)?.toInt() ?? 0;
    return StylizedHeroArtwork(
      cacheKey: (json['cacheKey'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      year: (json['year'] ?? '').toString(),
      cleanBackdropUrl: (json['cleanBackdropUrl'] ?? '').toString(),
      cleanBackdropHeaders: Map<String, String>.unmodifiable(headers),
      backdropIsTextless: json['backdropIsTextless'] == true,
      backdropSource: (json['backdropSource'] ?? '').toString(),
      clearLogoUrl: (json['clearLogoUrl'] ?? '').toString(),
      clearLogoPngBytes: clearLogoPngBytes,
      clearLogoDiskPath:
          clearLogoDiskPath ?? (json['clearLogoDiskPath'] ?? '').toString(),
      clearLogoWidth: width,
      clearLogoHeight: height,
      clearLogoAspectRatio: ratio,
      logoSource: (json['logoSource'] ?? '').toString(),
      resolvedAt: resolvedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(resolvedMs, isUtc: true)
          : DateTime.now().toUtc(),
    );
  }
}

// =============================================================================
// 3. Dual-Channel Racing Engine (Clean Backdrop + Verified Transparent Logo)
// =============================================================================

typedef ChinaBackdropResult = ({
  String url,
  Map<String, String> headers,
  String source,
  bool isTextless,
});

typedef ChinaLogoCandidate = ({
  String url,
  Map<String, String> headers,
  String source,
});

typedef ChinaBackdropProvider = Future<ChinaBackdropResult?> Function({
  required String title,
  required String year,
  required bool preferTv,
});

typedef ChinaLogoProvider = Future<List<ChinaLogoCandidate>> Function({
  required String title,
  required String year,
  required bool preferTv,
});

class _InFlightHeroRace {
  late Future<StylizedHeroArtwork?> future;
  StylizedHeroArtwork? latest;
  final List<void Function(StylizedHeroArtwork)> listeners =
      <void Function(StylizedHeroArtwork)>[];

  void emit(StylizedHeroArtwork snapshot) {
    latest = snapshot;
    final copy = List<void Function(StylizedHeroArtwork)>.of(listeners);
    for (final fn in copy) {
      try {
        fn(snapshot);
      } catch (_) {}
    }
  }
}

/// Dual-channel racing engine that resolves a clean textless 16:9 hero backdrop
/// and a pixel-verified, auto-trimmed transparent PNG ClearLogo with:
/// - Shared 256-entry synchronous 0ms memory LRU (`peekCached`) + atomic disk
///   cache (`<cacheDir>/clearlogo_v1/`).
/// - Parallel China Direct (Douban stills, Bilibili PGC, Bing China transparent
///   PNG, Bangumi) vs TMDB (`w1280` textless + `w500` PNG logos) + optional
///   caller-configured Fanart API.
/// - Strict 1.8s direct-TMDB circuit breaker integration (15-min cooldown).
/// - In-flight deduplication and bounded-concurrency neighbor prefetch.
class StylizedClearLogoService {
  static const int defaultMaxMemoryEntries = 256;
  static const Duration cacheTtl = Duration(days: 14);
  static const Duration _chinaChannelTimeout = Duration(milliseconds: 2200);
  static const String _diskSubdirName = 'clearlogo_v2';
  static const String _desktopUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  static const String _biliCookie =
      'buvid3=58D32EBE-894C-69EE-AE53-607BE1EC3CC597728infoc; b_nut=1793900397';

  /// Shared runtime singleton for Home Hero, Detail Hero, and Native macOS bridge.
  static final StylizedClearLogoService instance = StylizedClearLogoService();

  /// Monotonically incremented whenever any entry is inserted or upgraded in
  /// the shared memory cache so Flutter widgets and native bridges can react.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final http.Client? _injectedClient;
  http.Client? _ownedClient;
  final TmdbArtworkService _tmdbService;
  Directory? _cacheDirectory;
  final Duration directTimeout;
  String _fanartApiBaseUrl;
  String _fanartApiKey;
  final ChinaBackdropProvider? _chinaBackdropProvider;
  final ChinaLogoProvider? _chinaLogoProvider;
  final DateTime Function() _now;
  final int maxMemoryEntries;

  final LinkedHashMap<String, StylizedHeroArtwork> _memoryCache =
      LinkedHashMap<String, StylizedHeroArtwork>();
  final Map<String, _InFlightHeroRace> _inFlight = <String, _InFlightHeroRace>{};

  final Queue<({String title, String year, bool preferTv, TmdbConfig? config, String cacheKey})>
      _prefetchQueue =
      Queue<({String title, String year, bool preferTv, TmdbConfig? config, String cacheKey})>();
  final Set<String> _prefetchPendingKeys = <String>{};
  int _activePrefetchWorkers = 0;
  final List<Completer<void>> _prefetchDrainWaiters = <Completer<void>>[];

  StylizedClearLogoService({
    http.Client? httpClient,
    TmdbArtworkService? tmdbService,
    Directory? cacheDirectory,
    this.directTimeout = TmdbArtworkService.directHostFastTimeout,
    String fanartApiBaseUrl = '',
    String fanartApiKey = '',
    ChinaBackdropProvider? chinaBackdropProvider,
    ChinaLogoProvider? chinaLogoProvider,
    DateTime Function()? now,
    this.maxMemoryEntries = defaultMaxMemoryEntries,
  })  : _injectedClient = httpClient,
        _tmdbService = tmdbService ?? TmdbArtworkService.instance,
        _cacheDirectory = cacheDirectory,
        _fanartApiBaseUrl = _normalizeOptionalHttpUrl(fanartApiBaseUrl),
        _fanartApiKey = fanartApiKey.trim(),
        _chinaBackdropProvider = chinaBackdropProvider,
        _chinaLogoProvider = chinaLogoProvider,
        _now = now ?? DateTime.now;

  http.Client get _httpClient {
    final injected = _injectedClient;
    if (injected != null) return injected;
    return _ownedClient ??= IOClient(
      HttpClient()
        ..maxConnectionsPerHost = 12
        ..connectionTimeout = const Duration(milliseconds: 2200)
        ..idleTimeout = const Duration(seconds: 30)
        ..autoUncompress = true,
    );
  }

  /// Current number of items held in the shared in-memory LRU cache.
  int get memoryCacheCount => _memoryCache.length;

  /// Number of currently running background neighbor-prefetch workers.
  int get activePrefetchCount => _activePrefetchWorkers;

  /// Configures (or clears) the persistent cache root directory.
  /// Files are stored inside `<dir>/clearlogo_v1/`.
  void configureCacheDirectory(Directory? directory) {
    _cacheDirectory = directory;
  }

  /// Configures an optional user-supplied Fanart API base URL and API key.
  /// Marco Movie never hardcodes any Fanart domain.
  void configureFanart({
    String apiBaseUrl = '',
    String apiKey = '',
  }) {
    _fanartApiBaseUrl = _normalizeOptionalHttpUrl(apiBaseUrl);
    _fanartApiKey = apiKey.trim();
  }

  static String _normalizeOptionalHttpUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return TmdbConfig.isValidHttpUrl(trimmed) ? trimmed : '';
  }

  /// Computes the canonical normalized cache key for `(title, year)`.
  static String buildCacheKey({required String title, String year = ''}) {
    final cleaned = TmdbArtworkService.cleanSearchTitle(title);
    final baseTitle = cleaned.isNotEmpty ? cleaned : title.trim();
    final norm = SeriesScraper.normalizeWorkCoreTitle(baseTitle);
    final effectiveNorm = norm.isNotEmpty ? norm : baseTitle.toLowerCase();
    final yearHint = TmdbArtworkService.extractYearHint(title, year);
    return '$effectiveNorm|$yearHint';
  }

  /// Computes a filesystem-safe SHA-256 hex digest for [cacheKey].
  static String cacheFileHash(String cacheKey) {
    return sha256.convert(utf8.encode(cacheKey)).toString();
  }

  Directory? get _resolvedDiskDir {
    final root = _cacheDirectory;
    if (root == null) return null;
    final path = root.path.endsWith(Platform.pathSeparator)
        ? root.path.substring(0, root.path.length - 1)
        : root.path;
    if (path.endsWith(_diskSubdirName)) {
      return Directory(path);
    }
    return Directory('$path${Platform.pathSeparator}$_diskSubdirName');
  }

  bool _isExpired(StylizedHeroArtwork art) {
    return _now().toUtc().difference(art.resolvedAt.toUtc()) > cacheTtl;
  }

  StylizedHeroArtwork? _getMemoryEntry(String cacheKey) {
    final hit = _memoryCache.remove(cacheKey);
    if (hit == null) return null;
    if (_isExpired(hit)) return null;
    _memoryCache[cacheKey] = hit;
    return hit;
  }

  void _putMemoryEntry(String cacheKey, StylizedHeroArtwork artwork) {
    _memoryCache.remove(cacheKey);
    _memoryCache[cacheKey] = artwork;
    while (_memoryCache.length > maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    revision.value = revision.value + 1;
  }

  /// Pure synchronous 0ms memory LRU peek shared across Home Hero, Detail Hero,
  /// Flutter widgets, and Native SwiftUI.
  StylizedHeroArtwork? peekCached({required String title, String year = ''}) {
    final exactKey = buildCacheKey(title: title, year: year);
    final exact = _getMemoryEntry(exactKey);
    if (exact != null) return exact;

    final yearHint = TmdbArtworkService.extractYearHint(title, year);
    if (yearHint.isNotEmpty) {
      final noYearKey = buildCacheKey(title: title, year: '');
      final fallback = _getMemoryEntry(noYearKey);
      if (fallback != null &&
          (fallback.year.isEmpty || fallback.year == yearHint)) {
        return fallback;
      }
    }
    return null;
  }

  /// Loads up to [maxEntries] recent valid disk cache records into memory LRU
  /// so cold-start `peekCached` calls hit synchronously in 0ms.
  Future<void> warmMemoryCacheFromDisk({int maxEntries = 64}) async {
    final dir = _resolvedDiskDir;
    if (dir == null || !await dir.exists()) return;
    try {
      final metaFiles = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.json')) {
          metaFiles.add(entity);
        }
      }
      int loaded = 0;
      for (final metaFile in metaFiles) {
        if (loaded >= maxEntries) break;
        final art = await _readDiskEntryByMetaFile(metaFile);
        if (art != null && !_memoryCache.containsKey(art.cacheKey)) {
          _putMemoryEntry(art.cacheKey, art);
          loaded++;
        }
      }
    } catch (_) {}
  }

  /// Runs the dual-channel Clean 16:9 Backdrop + Verified Transparent ClearLogo
  /// race for `(title, year)`.
  ///
  /// - Returns `null` immediately when [isPrivate] is `true` (zero network).
  /// - Deduplicates simultaneous Home + Detail requests via `_inFlight`.
  /// - Emits incremental improvements via [onPartialUpdate] as soon as each
  ///   channel succeeds.
  Future<StylizedHeroArtwork?> resolveHeroArtwork({
    required String title,
    String year = '',
    bool preferTv = false,
    bool isPrivate = false,
    TmdbConfig? tmdbConfig,
    bool forceRefresh = false,
    void Function(StylizedHeroArtwork partial)? onPartialUpdate,
  }) async {
    if (isPrivate) return null;

    final cleaned = TmdbArtworkService.cleanSearchTitle(title);
    final effectiveTitle = cleaned.isNotEmpty ? cleaned : title.trim();
    if (effectiveTitle.isEmpty) return null;

    final effectiveYear = TmdbArtworkService.extractYearHint(title, year);
    final cacheKey = buildCacheKey(title: effectiveTitle, year: effectiveYear);

    if (!forceRefresh) {
      final memHit = _getMemoryEntry(cacheKey);
      if (memHit != null && memHit.isComplete) {
        return memHit;
      }

      if (memHit == null) {
        final diskHit = await _loadFromDisk(cacheKey);
        if (diskHit != null) {
          _putMemoryEntry(cacheKey, diskHit);
          if (onPartialUpdate != null) {
            try {
              onPartialUpdate(diskHit);
            } catch (_) {}
          }
          if (diskHit.isComplete) {
            return diskHit;
          }
        }
      }

      final existingRace = _inFlight[cacheKey];
      if (existingRace != null) {
        if (onPartialUpdate != null) {
          final latest = existingRace.latest;
          if (latest != null) {
            try {
              onPartialUpdate(latest);
            } catch (_) {}
          }
          existingRace.listeners.add(onPartialUpdate);
        }
        return existingRace.future;
      }
    }

    final race = _InFlightHeroRace();
    if (onPartialUpdate != null) {
      race.listeners.add(onPartialUpdate);
    }

    final initialSeed = forceRefresh ? null : _getMemoryEntry(cacheKey);
    race.future = _executeDualChannelRace(
      cacheKey: cacheKey,
      title: effectiveTitle,
      year: effectiveYear,
      preferTv: preferTv,
      tmdbConfig: tmdbConfig ?? TmdbArtworkService.currentConfig,
      seed: initialSeed,
      race: race,
    );

    _inFlight[cacheKey] = race;
    try {
      return await race.future;
    } finally {
      if (identical(_inFlight[cacheKey], race)) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  /// Quietly warms `(activeIndex + 1)` and `(activeIndex + 2)` in the
  /// background with bounded concurrency (2), skipping items already cached or
  /// in-flight.
  void prefetchNeighbors(
    List<({String title, String year, bool preferTv})> items,
    int activeIndex, {
    TmdbConfig? tmdbConfig,
  }) {
    if (items.isEmpty) return;
    for (final offset in const <int>[1, 2]) {
      final idx = activeIndex + offset;
      if (idx < 0 || idx >= items.length) continue;
      final item = items[idx];
      final cleaned = TmdbArtworkService.cleanSearchTitle(item.title);
      final effectiveTitle = cleaned.isNotEmpty ? cleaned : item.title.trim();
      if (effectiveTitle.isEmpty) continue;
      final effectiveYear = TmdbArtworkService.extractYearHint(
        item.title,
        item.year,
      );
      final key = buildCacheKey(title: effectiveTitle, year: effectiveYear);
      if (_getMemoryEntry(key)?.isComplete == true ||
          _inFlight.containsKey(key) ||
          _prefetchPendingKeys.contains(key)) {
        continue;
      }
      _prefetchPendingKeys.add(key);
      _prefetchQueue.addLast((
        title: effectiveTitle,
        year: effectiveYear,
        preferTv: item.preferTv,
        config: tmdbConfig,
        cacheKey: key,
      ));
    }
    _pumpPrefetchQueue();
  }

  void _pumpPrefetchQueue() {
    while (_activePrefetchWorkers < 2 && _prefetchQueue.isNotEmpty) {
      final next = _prefetchQueue.removeFirst();
      _activePrefetchWorkers++;
      unawaited(
        resolveHeroArtwork(
          title: next.title,
          year: next.year,
          preferTv: next.preferTv,
          tmdbConfig: next.config,
        ).catchError((Object _) => null).whenComplete(() {
          _prefetchPendingKeys.remove(next.cacheKey);
          _activePrefetchWorkers--;
          _pumpPrefetchQueue();
          if (_activePrefetchWorkers == 0 && _prefetchQueue.isEmpty) {
            final waiters = List<Completer<void>>.of(_prefetchDrainWaiters);
            _prefetchDrainWaiters.clear();
            for (final w in waiters) {
              if (!w.isCompleted) w.complete();
            }
          }
        }),
      );
    }
  }

  /// Waits until all queued neighbor prefetches have completed (for tests).
  Future<void> drainPrefetchesForTesting() {
    if (_activePrefetchWorkers == 0 && _prefetchQueue.isEmpty) {
      return Future<void>.value();
    }
    final c = Completer<void>();
    _prefetchDrainWaiters.add(c);
    return c.future;
  }

  // ---------------------------------------------------------------------------
  // Dual-Channel Racing Implementation
  // ---------------------------------------------------------------------------

  Future<StylizedHeroArtwork?> _executeDualChannelRace({
    required String cacheKey,
    required String title,
    required String year,
    required bool preferTv,
    required TmdbConfig tmdbConfig,
    required StylizedHeroArtwork? seed,
    required _InFlightHeroRace race,
  }) async {
    StylizedHeroArtwork current = seed ??
        StylizedHeroArtwork(
          cacheKey: cacheKey,
          title: title,
          year: year,
          resolvedAt: _now().toUtc(),
        );

    int currentBackdropPriority = _backdropPriority(
      source: current.backdropSource,
      isTextless: current.backdropIsTextless,
    );
    int currentLogoPriority = _logoPriority(current.logoSource);
    bool officialLogoWon = current.hasClearLogo && currentLogoPriority >= 3;
    final officialLogoCompleter = Completer<void>();
    if (officialLogoWon) {
      officialLogoCompleter.complete();
    }

    void publishUpdate(StylizedHeroArtwork next) {
      current = next;
      _putMemoryEntry(cacheKey, current);
      race.emit(current);
    }

    void considerBackdrop({
      required String url,
      required Map<String, String> headers,
      required String source,
      required bool isTextless,
    }) {
      if (url.trim().isEmpty) return;
      final candidatePriority = _backdropPriority(
        source: source,
        isTextless: isTextless,
      );
      if (current.hasCleanBackdrop &&
          candidatePriority <= currentBackdropPriority) {
        return;
      }
      currentBackdropPriority = candidatePriority;
      publishUpdate(
        current.copyWith(
          cleanBackdropUrl: url.trim(),
          cleanBackdropHeaders: Map<String, String>.unmodifiable(headers),
          backdropIsTextless: isTextless,
          backdropSource: source,
          resolvedAt: _now().toUtc(),
        ),
      );
    }

    // Shared TMDB lookup: skipped in 0ms when unconfigured or API circuit open.
    final apiUri = Uri.tryParse(tmdbConfig.normalizedApiBaseUrl);
    final apiHost = apiUri?.host.toLowerCase() ?? '';
    final bool tmdbEligible = tmdbConfig.isConfigured &&
        apiHost.isNotEmpty &&
        !_tmdbService.isHostCircuitOpen(apiHost);

    final Future<TmdbCleanHeroAssets?> sharedTmdbFuture = tmdbEligible
        ? _tmdbService
            .fetchCleanBackdropAndLogo(
              title: title,
              year: year,
              preferTv: preferTv,
              config: tmdbConfig,
              timeout: TmdbArtworkService.isDirectTmdbHost(apiHost)
                  ? _minDuration(
                      directTimeout,
                      TmdbArtworkService.directHostFastTimeout,
                    )
                  : directTimeout,
            )
            .catchError((Object _) => null)
        : Future<TmdbCleanHeroAssets?>.value(null);

    // -------------------------------------------------------------------------
    // Channel A: Clean Textless 16:9 Backdrop Racing
    // -------------------------------------------------------------------------
    final channelAFuture = Future.wait<void>(<Future<void>>[
      // A1. China Direct Zero-VPN Channel (Douban official stills + Bilibili PGC)
      () async {
        try {
          if (_chinaBackdropProvider != null) {
            final res = await _chinaBackdropProvider(
              title: title,
              year: year,
              preferTv: preferTv,
            ).timeout(_chinaChannelTimeout);
            if (res != null && res.url.isNotEmpty) {
              considerBackdrop(
                url: res.url,
                headers: res.headers,
                source: res.source,
                isTextless: res.isTextless,
              );
            }
            return;
          }

          if (Platform.environment.containsKey('FLUTTER_TEST') &&
              _injectedClient == null) {
            return;
          }

          await Future.wait<void>(<Future<void>>[
            () async {
              final douban = await SeriesScraper.fetchDoubanCleanBackdrop(
                title,
                year: year,
                preferTv: preferTv,
                client: _injectedClient,
                timeout: _chinaChannelTimeout,
              );
              if (douban != null && douban.url.isNotEmpty) {
                considerBackdrop(
                  url: douban.url,
                  headers: douban.headers,
                  source: 'douban',
                  isTextless: true,
                );
              }
            }(),
            () async {
              final bili = await _fetchBilibiliBackdrop(
                title: title,
                preferTv: preferTv,
              );
              if (bili != null && bili.url.isNotEmpty) {
                considerBackdrop(
                  url: bili.url,
                  headers: bili.headers,
                  source: 'bilibili',
                  isTextless: false,
                );
              }
            }(),
          ]);
        } catch (_) {}
      }(),

      // A2. TMDB strictly textless w1280 backdrop
      () async {
        if (!tmdbEligible) return;
        final assets = await sharedTmdbFuture;
        if (assets == null || !assets.hasCleanBackdrop) return;
        final imgHost =
            Uri.tryParse(assets.cleanBackdropUrl)?.host.toLowerCase() ?? '';
        if (imgHost.isNotEmpty && _tmdbService.isHostCircuitOpen(imgHost)) {
          return;
        }
        final isMirror =
            imgHost.isNotEmpty && !TmdbArtworkService.isDirectTmdbHost(imgHost);
        considerBackdrop(
          url: assets.cleanBackdropUrl,
          headers: const <String, String>{},
          source: isMirror ? 'tmdb_mirror' : 'tmdb_textless',
          isTextless: assets.isStrictlyTextless,
        );
      }(),
    ]);

    // -------------------------------------------------------------------------
    // Channel B: Transparent PNG ClearLogo Racing (Official > Catalog > Strict Bing)
    // -------------------------------------------------------------------------
    Future<bool> tryDownloadAndVerifyLogo(ChinaLogoCandidate candidate) async {
      final candidatePriority = _logoPriority(candidate.source);
      if (officialLogoWon || candidatePriority <= currentLogoPriority) {
        return false;
      }
      final url = candidate.url.trim();
      final uri = Uri.tryParse(url);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return false;
      }
      final host = uri.host.toLowerCase();
      if (candidate.source == 'bing_png' && _isBlockedBingUrl(url)) {
        return false;
      }
      if (_tmdbService.isHostCircuitOpen(host)) {
        return false;
      }
      final bool isDirectTmdb = TmdbArtworkService.isDirectTmdbHost(host);
      final reqTimeout = isDirectTmdb
          ? _minDuration(
              directTimeout,
              TmdbArtworkService.directHostFastTimeout,
            )
          : _chinaChannelTimeout;

      Uint8List bytes;
      try {
        final mergedHeaders = <String, String>{
          'User-Agent': _desktopUa,
          'Accept': 'image/png,image/*;q=0.8',
          ...candidate.headers,
        };
        final resp = await _httpClient
            .get(uri, headers: mergedHeaders)
            .timeout(reqTimeout);
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          return false;
        }
        bytes = resp.bodyBytes;
      } catch (e) {
        if (TmdbArtworkService.isNetworkCircuitError(e) &&
            (isDirectTmdb || candidate.source == 'tmdb_logo')) {
          _tmdbService.tripHostCircuit(host);
        }
        return false;
      }

      if (officialLogoWon ||
          candidatePriority <= currentLogoPriority ||
          bytes.length > _maxClearLogoPngBytes ||
          !_hasPngSignature(bytes)) {
        return false;
      }

      // Enforce wide horizontal wordmark aspect (>= 1.45:1) for Bing web fallback
      // to reject 1:1 circular/square website emblems (Wikipedia globe, app icons, etc.).
      final minAspect = candidate.source == 'bing_png' ? 1.45 : 0.65;
      VerifiedClearLogoResult? verified;
      try {
        verified = await Isolate.run(
          () => verifyAndTrimClearLogoPng(bytes, minAspectRatio: minAspect),
        );
      } catch (_) {
        verified = verifyAndTrimClearLogoPng(bytes, minAspectRatio: minAspect);
      }
      if (verified == null ||
          officialLogoWon ||
          candidatePriority <= currentLogoPriority) {
        return false;
      }

      currentLogoPriority = candidatePriority;
      final diskPath = await _writePngToDisk(cacheKey, verified.pngBytes);
      publishUpdate(
        current.copyWith(
          clearLogoUrl: url,
          clearLogoPngBytes: verified.pngBytes,
          clearLogoDiskPath: diskPath,
          clearLogoWidth: verified.width,
          clearLogoHeight: verified.height,
          clearLogoAspectRatio: verified.aspectRatio,
          logoSource: candidate.source,
          resolvedAt: _now().toUtc(),
        ),
      );
      if (candidatePriority >= 3) {
        officialLogoWon = true;
        if (!officialLogoCompleter.isCompleted) {
          officialLogoCompleter.complete();
        }
      }
      return true;
    }

    Future<void> raceLogoCandidates(List<ChinaLogoCandidate> candidates) async {
      if (officialLogoWon || candidates.isEmpty) return;
      final capped = candidates.take(3).toList(growable: false);
      await Future.wait<void>(
        capped.map((c) async {
          if (!officialLogoWon && _logoPriority(c.source) > currentLogoPriority) {
            await tryDownloadAndVerifyLogo(c);
          }
        }),
      );
    }

    final logoSubChannels = <Future<void>>[
      // B1. China Direct Zero-VPN Channel (Bilibili/Bangumi + Strict Bing fallback)
      () async {
        if (officialLogoWon) return;
        try {
          if (_chinaLogoProvider != null) {
            final cands = await _chinaLogoProvider(
              title: title,
              year: year,
              preferTv: preferTv,
            ).timeout(_chinaChannelTimeout);
            await raceLogoCandidates(cands);
            return;
          }

          if (Platform.environment.containsKey('FLUTTER_TEST') &&
              _injectedClient == null) {
            return;
          }

          await Future.wait<void>(<Future<void>>[
            () async {
              final metaCandidates = await _fetchBilibiliAndBangumiLogos(
                title: title,
                preferTv: preferTv,
              );
              await raceLogoCandidates(metaCandidates);
            }(),
            if (isBingEligibleTitle(title))
              () async {
                final bingCandidates = await _fetchBingTransparentLogoCandidates(
                  title: title,
                  year: year,
                );
                await raceLogoCandidates(bingCandidates);
              }(),
          ]);
        } catch (_) {}
      }(),

      // B2. TMDB `/images` `logos[]` `w500` PNG Channel
      () async {
        if (officialLogoWon || !tmdbEligible) return;
        final assets = await sharedTmdbFuture;
        if (officialLogoWon || assets == null || !assets.hasClearLogo) return;
        await tryDownloadAndVerifyLogo((
          url: assets.clearLogoUrl,
          headers: const <String, String>{},
          source: 'tmdb_logo',
        ));
      }(),

      // B3. Optional caller/user-configured Fanart API channel (zero hardcoded domain)
      if (_fanartApiBaseUrl.isNotEmpty && _fanartApiKey.isNotEmpty)
        () async {
          if (officialLogoWon || !tmdbEligible) return;
          final assets = await sharedTmdbFuture;
          if (officialLogoWon || assets == null || assets.tmdbId <= 0) return;
          final fanartCands = await _fetchOptionalFanartLogos(
            tmdbId: assets.tmdbId,
            isTv: assets.mediaType == 'tv',
          );
          await raceLogoCandidates(fanartCands);
        }(),
    ];

    final channelBFuture = officialLogoWon
        ? Future<void>.value()
        : Future.any<void>(<Future<void>>[
            officialLogoCompleter.future,
            Future.wait<void>(logoSubChannels).then((_) {}),
          ]);

    await Future.wait<void>(<Future<void>>[channelAFuture, channelBFuture]);

    if (!current.hasCleanBackdrop && !current.hasClearLogo) {
      return null;
    }

    current = current.copyWith(resolvedAt: _now().toUtc());
    _putMemoryEntry(cacheKey, current);
    await _writeMetaToDisk(current);
    return current;
  }

  static int _logoPriority(String source) {
    if (source == 'tmdb_logo' || source == 'fanart') return 3;
    if (source == 'bilibili' || source == 'bangumi') return 2;
    if (source.isNotEmpty) return 1;
    return 0;
  }

  static int _backdropPriority({
    required String source,
    required bool isTextless,
  }) {
    if ((source == 'tmdb_textless' || source == 'tmdb_mirror') && isTextless) {
      return 4;
    }
    if (source == 'douban') return 3;
    if (source == 'bilibili') return 2;
    if (source.isNotEmpty) return 1;
    return 0;
  }

  static Duration _minDuration(Duration a, Duration b) => a < b ? a : b;

  // ---------------------------------------------------------------------------
  // China Direct Sub-Channel Fetchers (Strict Title & Anti-False-Positive Guards)
  // ---------------------------------------------------------------------------

  static const List<String> _bingBlockedHostFragments = <String>[
    'wikipedia.org',
    'wikimedia.org',
    'wiktionary.org',
    'wikiquote.org',
    'baike.baidu.com',
    'douban.com',
    'imdb.com',
    'themoviedb.org',
    'github.com',
    'githubusercontent.com',
    'google.com',
    'gstatic.com',
    'apple.com',
    'microsoft.com',
    'youtube.com',
    'ytimg.com',
    'weibo.com',
    'zhihu.com',
    'qq.com',
    'netflix.com',
    'disneyplus.com',
    'flaticon.com',
    'icons8.com',
    'iconfinder.com',
    'seeklogo.com',
    'worldvectorlogo.com',
    'logodownload.org',
    'brandsoftheworld.com',
    'cleanpng.com',
    'pngwing.com',
    'kisspng.com',
    'pngtree.com',
    'pngitem.com',
    'kindpng.com',
    'toppng.com',
    'pikpng.com',
    '58pic.com',
    'ibaotu.com',
    'nipic.com',
    'vcg.com',
    'huaban.com',
    'zcool.com',
    '51yuansu.com',
    'shejidaren.com',
  ];

  static const List<String> _bingSpamTokens = <String>[
    'wikipedia',
    'wikimedia',
    '维基百科',
    '百度百科',
    '百科',
    'globe',
    'puzzle',
    'favicon',
    'avatar',
    'badge',
    'emblem',
    'seal',
    'coat of arms',
    'flag of',
    'deutsche bahn',
    'database',
    'mongodb',
    'mariadb',
    'sqlite',
    'mysql',
    'oracle',
    'company',
    'corporation',
    'software',
    'browser',
    'app icon',
    'clipart',
    '教育',
    '培训',
    '公司',
    '集团',
    '科技',
    '企业',
    '学校',
    '学院',
    '医院',
    '门诊',
    '模板',
    '素材',
    '矢量',
    '免抠素材',
    '千图',
    '千库',
    '觅元素',
    '包图',
    '摄图',
    '昵图',
    '花瓣',
    '站酷',
    'ppt',
    '简历',
    '名片',
    '证书',
    '公章',
    '图标',
    'icon',
    'watermark',
    'shutterstock',
    'istock',
    'depositphotos',
    '123rf',
    'freepik',
    'vecteezy',
    'dreamstime',
    'alamy',
    'gettyimages',
  ];

  static const List<String> _bingEntertainmentCues = <String>[
    '电影',
    '电视剧',
    '网剧',
    '剧集',
    '海报',
    '片名',
    '剧名',
    'clearlogo',
    '剧照',
    '影评',
    '主演',
    '导演',
    '上映',
    '票房',
    '番剧',
    '动漫',
    '动画',
    '综艺',
    '纪录片',
    'season',
    'movie',
    'tv series',
    'film',
    'anime',
  ];

  static String _normalizeForTitleMatch(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), '');
  }

  /// Rejects ultra-short / ambiguous titles (e.g. `"DB"`, `"Up"`, `"AI"`,
  /// single CJK char) from fuzzy Bing image search so Wikipedia globes,
  /// railway logos, or random software icons can never be misattributed.
  static bool isBingEligibleTitle(String rawTitle) {
    final norm = _normalizeForTitleMatch(rawTitle);
    if (norm.isEmpty) return false;
    final cjkCount =
        RegExp(r'[\u4e00-\u9fff]').allMatches(norm).length;
    if (cjkCount >= 2) return true;
    if (cjkCount == 1) return norm.length >= 4;
    final hasLetter = RegExp(r'[a-z]').hasMatch(norm);
    return hasLetter && norm.length >= 4;
  }

  static bool _isBlockedBingUrl(String rawUrl) {
    final lower = rawUrl.toLowerCase();
    if (lower.isEmpty) return false;
    final host = Uri.tryParse(rawUrl)?.host.toLowerCase() ?? '';
    for (final blocked in _bingBlockedHostFragments) {
      if (host == blocked ||
          host.endsWith('.$blocked') ||
          lower.contains(blocked)) {
        return true;
      }
    }
    return false;
  }

  static bool _matchesBingTitleStrictly(String targetTitle, String cardText) {
    final normTarget = _normalizeForTitleMatch(targetTitle);
    if (normTarget.isEmpty) return false;
    final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(normTarget);
    if (hasCjk) {
      final normCard = _normalizeForTitleMatch(cardText);
      return normCard.isNotEmpty && normCard.contains(normTarget);
    }
    final escaped = RegExp.escape(targetTitle.trim());
    final wordRe = RegExp(
      '(?:^|[^a-z0-9])$escaped(?:\$|[^a-z0-9])',
      caseSensitive: false,
    );
    return wordRe.hasMatch(cardText);
  }

  static bool _isStrictCatalogTitleMatch(String targetCore, String candCore) {
    if (targetCore.isEmpty || candCore.isEmpty) return false;
    if (candCore == targetCore) return true;
    if (targetCore.length <= 3) return false;
    if (candCore.startsWith(targetCore) &&
        (candCore.length - targetCore.length) <= 6) {
      return true;
    }
    if (targetCore.startsWith(candCore) &&
        (targetCore.length - candCore.length) <= 6) {
      return true;
    }
    return false;
  }

  /// Extracts candidate PNG image URLs (`murl`) from Bing China `/images/async`
  /// HTML markup while strictly filtering out Wikipedia/Wikimedia/stock/icon
  /// hosts, spam tokens, and unrelated cards when [targetTitle] is supplied.
  static List<String> extractBingPngCandidates(
    String html, {
    String targetTitle = '',
    String year = '',
  }) {
    if (html.isEmpty) return const <String>[];
    final cleanTarget = targetTitle.trim();
    if (cleanTarget.isNotEmpty && !isBingEligibleTitle(cleanTarget)) {
      return const <String>[];
    }

    final seen = <String>{};
    final out = <String>[];

    void addCandidate(String rawUrl) {
      var u = rawUrl
          .replaceAll(r'\/', '/')
          .replaceAll('&amp;', '&')
          .trim();
      if (u.isEmpty || _isBlockedBingUrl(u)) return;
      if (u.contains('doubanio.com')) {
        u = u.replaceFirst('img9.doubanio.com', 'img3.doubanio.com');
      }
      final uri = Uri.tryParse(u);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return;
      }
      final pathLower = uri.path.toLowerCase();
      final queryLower = uri.query.toLowerCase();
      final looksPng = pathLower.endsWith('.png') ||
          queryLower.contains('format=png') ||
          queryLower.contains('fmt=png');
      if (!looksPng) return;
      if (seen.add(u)) {
        out.add(u);
      }
    }

    // Prefer structured Bing `m="{...}"` cards so we can verify `t`, `desc`, and `purl`.
    final cardRe = RegExp(r'\bm="([^"]+)"');
    final cardMatches = cardRe.allMatches(html).toList(growable: false);
    if (cardMatches.isNotEmpty) {
      for (final m in cardMatches) {
        final rawAttr = m
            .group(1)!
            .replaceAll('&quot;', '"')
            .replaceAll('&amp;', '&')
            .replaceAll('&#39;', "'");
        Map<String, dynamic>? obj;
        try {
          final decoded = jsonDecode(rawAttr);
          if (decoded is Map) {
            obj = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
        if (obj == null) continue;
        final murl = (obj['murl'] ?? '').toString().trim();
        final purl = (obj['purl'] ?? '').toString().trim();
        final cardTitle = (obj['t'] ?? '').toString();
        final cardDesc = (obj['desc'] ?? '').toString();
        if (murl.isEmpty || _isBlockedBingUrl(murl) || _isBlockedBingUrl(purl)) {
          continue;
        }
        final metaLower = '$cardTitle $cardDesc $purl $murl'.toLowerCase();
        if (_bingSpamTokens.any(metaLower.contains)) continue;
        if (cleanTarget.isNotEmpty) {
          final cardText = '$cardTitle $cardDesc';
          if (!_matchesBingTitleStrictly(cleanTarget, cardText)) continue;
          final hasCue = _bingEntertainmentCues.any(metaLower.contains);
          final hasYearCue = year.isNotEmpty && cardText.contains(year);
          if (!hasCue && !hasYearCue) continue;
        }
        addCandidate(murl);
      }
      return out;
    }

    // Legacy raw-fragment fallback only when caller did NOT pass a targetTitle.
    if (cleanTarget.isNotEmpty) {
      return const <String>[];
    }

    final htmlEncodedRe = RegExp(
      r'&quot;murl&quot;\s*:\s*&quot;(https?://[^&"\x27]+?)&quot;',
    );
    for (final m in htmlEncodedRe.allMatches(html)) {
      addCandidate(m.group(1)!);
    }

    final rawJsonRe = RegExp(
      r'"murl"\s*:\s*"(https?:\\?/\\?/[^"\\]*(?:\\.[^"\\]*)*)"',
    );
    for (final m in rawJsonRe.allMatches(html)) {
      addCandidate(m.group(1)!);
    }

    return out;
  }

  Future<List<ChinaLogoCandidate>> _fetchBingTransparentLogoCandidates({
    required String title,
    String year = '',
  }) async {
    if (!isBingEligibleTitle(title)) {
      return const <ChinaLogoCandidate>[];
    }
    final yearToken = year.trim().isEmpty ? '' : '${year.trim()} ';
    final q = '"$title" ${yearToken}电影 电视剧 透明 clearlogo png -wikipedia -维基百科 -教育 -培训 -公司';
    final uri = Uri.parse(
      'https://cn.bing.com/images/async?q=${Uri.encodeQueryComponent(q)}'
      '&first=1&count=16&qft=+filterui:photo-transparent+filterui:aspect-wide',
    );
    try {
      final resp = await _httpClient.get(
        uri,
        headers: const <String, String>{
          'User-Agent': _desktopUa,
          'Referer': 'https://cn.bing.com/',
          'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
        },
      ).timeout(_chinaChannelTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return const <ChinaLogoCandidate>[];
      }
      final urls = extractBingPngCandidates(
        resp.body,
        targetTitle: title,
        year: year.trim(),
      );
      return urls
          .take(3)
          .map(
            (u) => (
              url: u,
              headers: const <String, String>{'Referer': 'https://cn.bing.com/'},
              source: 'bing_png',
            ),
          )
          .toList(growable: false);
    } catch (_) {
      return const <ChinaLogoCandidate>[];
    }
  }

  Future<({String url, Map<String, String> headers})?> _fetchBilibiliBackdrop({
    required String title,
    required bool preferTv,
  }) async {
    final searchTypes = preferTv
        ? const <String>['media_bangumi', 'media_ft']
        : const <String>['media_ft', 'media_bangumi'];
    final targetCore = SeriesScraper.normalizeWorkCoreTitle(title);

    for (final stype in searchTypes) {
      final uri = Uri.parse(
        'https://api.bilibili.com/x/web-interface/search/type'
        '?search_type=$stype&keyword=${Uri.encodeQueryComponent(title)}',
      );
      try {
        final resp = await _httpClient.get(
          uri,
          headers: const <String, String>{
            'User-Agent': _desktopUa,
            'Referer': 'https://search.bilibili.com/',
            'Cookie': _biliCookie,
            'Accept': 'application/json',
          },
        ).timeout(_chinaChannelTimeout);
        if (resp.statusCode < 200 || resp.statusCode >= 300) continue;
        final decoded = jsonDecode(resp.body);
        final list = decoded is Map && decoded['data'] is Map
            ? decoded['data']['result']
            : null;
        if (list is! List) continue;
        for (final item in list.whereType<Map>().take(6)) {
          final candTitle = (item['title'] ?? '')
              .toString()
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .trim();
          final candCore = SeriesScraper.normalizeWorkCoreTitle(candTitle);
          if (!_isStrictCatalogTitleMatch(targetCore, candCore)) {
            continue;
          }
          var rawBg = (item['horizontal_cover_16_9'] ??
                  item['horizontal_cover_16_10'] ??
                  '')
              .toString()
              .trim();
          if (rawBg.isEmpty) continue;
          if (rawBg.startsWith('//')) rawBg = 'https:$rawBg';
          if (rawBg.startsWith('http://')) {
            rawBg = rawBg.replaceFirst('http://', 'https://');
          }
          final atIdx = rawBg.indexOf('@');
          if (atIdx > 0) rawBg = rawBg.substring(0, atIdx);
          if (TmdbConfig.isValidHttpUrl(rawBg)) {
            return (
              url: rawBg,
              headers: const <String, String>{
                'Referer': 'https://www.bilibili.com/',
                'User-Agent': _desktopUa,
              },
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Future<List<ChinaLogoCandidate>> _fetchBilibiliAndBangumiLogos({
    required String title,
    required bool preferTv,
  }) async {
    final results = <ChinaLogoCandidate>[];
    final targetCore = SeriesScraper.normalizeWorkCoreTitle(title);

    await Future.wait<void>(<Future<void>>[
      // Bilibili PGC explicit PNG logo field check
      () async {
        final stype = preferTv ? 'media_bangumi' : 'media_ft';
        final uri = Uri.parse(
          'https://api.bilibili.com/x/web-interface/search/type'
          '?search_type=$stype&keyword=${Uri.encodeQueryComponent(title)}',
        );
        try {
          final resp = await _httpClient.get(
            uri,
            headers: const <String, String>{
              'User-Agent': _desktopUa,
              'Referer': 'https://search.bilibili.com/',
              'Cookie': _biliCookie,
              'Accept': 'application/json',
            },
          ).timeout(_chinaChannelTimeout);
          if (resp.statusCode < 200 || resp.statusCode >= 300) return;
          final decoded = jsonDecode(resp.body);
          final list = decoded is Map && decoded['data'] is Map
              ? decoded['data']['result']
              : null;
          if (list is! List) return;
          for (final item in list.whereType<Map>().take(4)) {
            final candTitle = (item['title'] ?? '')
                .toString()
                .replaceAll(RegExp(r'<[^>]+>'), '')
                .trim();
            final candCore = SeriesScraper.normalizeWorkCoreTitle(candTitle);
            if (!_isStrictCatalogTitleMatch(targetCore, candCore)) {
              continue;
            }
            var rawLogo =
                (item['title_logo'] ?? item['logo'] ?? '').toString().trim();
            if (rawLogo.isEmpty) continue;
            if (rawLogo.startsWith('//')) rawLogo = 'https:$rawLogo';
            if (rawLogo.startsWith('http://')) {
              rawLogo = rawLogo.replaceFirst('http://', 'https://');
            }
            final uriParsed = Uri.tryParse(rawLogo);
            if (uriParsed != null &&
                uriParsed.path.toLowerCase().endsWith('.png')) {
              results.add((
                url: rawLogo,
                headers: const <String, String>{
                  'Referer': 'https://www.bilibili.com/',
                },
                source: 'bilibili',
              ));
              return;
            }
          }
        } catch (_) {}
      }(),

      // Bangumi Open API explicit PNG logo check (for anime / donghua)
      () async {
        final uri = Uri.parse(
          'https://api.bgm.tv/search/subject/${Uri.encodeComponent(title)}'
          '?responseGroup=large',
        );
        try {
          final resp = await _httpClient.get(
            uri,
            headers: const <String, String>{
              'User-Agent': _desktopUa,
              'Accept': 'application/json',
            },
          ).timeout(_chinaChannelTimeout);
          if (resp.statusCode < 200 || resp.statusCode >= 300) return;
          final decoded = jsonDecode(resp.body);
          final list = decoded is Map ? decoded['list'] : null;
          if (list is! List) return;
          for (final item in list.whereType<Map>().take(4)) {
            final nameCn = (item['name_cn'] ?? '').toString().trim();
            final name = (item['name'] ?? '').toString().trim();
            final candCoreCn = SeriesScraper.normalizeWorkCoreTitle(nameCn);
            final candCoreRaw = SeriesScraper.normalizeWorkCoreTitle(name);
            if (!_isStrictCatalogTitleMatch(targetCore, candCoreCn) &&
                !_isStrictCatalogTitleMatch(targetCore, candCoreRaw)) {
              continue;
            }
            final images = item['images'];
            final rawLogo = (item['logo'] ??
                    (images is Map ? images['logo'] : null) ??
                    '')
                .toString()
                .trim();
            if (rawLogo.isEmpty) continue;
            final normalized = rawLogo.startsWith('http://')
                ? rawLogo.replaceFirst('http://', 'https://')
                : rawLogo;
            final uriParsed = Uri.tryParse(normalized);
            if (uriParsed != null &&
                uriParsed.path.toLowerCase().endsWith('.png')) {
              results.add((
                url: normalized,
                headers: const <String, String>{},
                source: 'bangumi',
              ));
              return;
            }
          }
        } catch (_) {}
      }(),
    ]);

    return results;
  }

  /// Optional Fanart logo fetch active ONLY when caller/user explicitly
  /// configures both `fanartApiBaseUrl` and `fanartApiKey`.
  Future<List<ChinaLogoCandidate>> _fetchOptionalFanartLogos({
    required int tmdbId,
    required bool isTv,
  }) async {
    if (_fanartApiBaseUrl.isEmpty || _fanartApiKey.isEmpty || tmdbId <= 0) {
      return const <ChinaLogoCandidate>[];
    }
    final kind = isTv ? 'tv' : 'movies';
    final endpoint = _fanartApiBaseUrl.endsWith('/v3')
        ? '$_fanartApiBaseUrl/$kind/$tmdbId'
        : '$_fanartApiBaseUrl/v3/$kind/$tmdbId';
    final uri = Uri.parse(endpoint).replace(
      queryParameters: <String, String>{'api_key': _fanartApiKey},
    );
    try {
      final resp = await _httpClient.get(
        uri,
        headers: const <String, String>{
          'Accept': 'application/json',
          'User-Agent': _desktopUa,
        },
      ).timeout(directTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return const <ChinaLogoCandidate>[];
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return const <ChinaLogoCandidate>[];

      final rawList = isTv
          ? (decoded['hdtvlogo'] ?? decoded['clearlogo'])
          : (decoded['hdmovielogo'] ?? decoded['movielogo']);
      if (rawList is! List || rawList.isEmpty) {
        return const <ChinaLogoCandidate>[];
      }

      final scored = <({String url, int langRank, int likes})>[];
      for (final raw in rawList.whereType<Map>()) {
        final u = (raw['url'] ?? '').toString().trim();
        final parsed = Uri.tryParse(u);
        if (parsed == null ||
            (parsed.scheme != 'http' && parsed.scheme != 'https') ||
            !parsed.path.toLowerCase().endsWith('.png')) {
          continue;
        }
        final lang = (raw['lang'] ?? '').toString().trim().toLowerCase();
        final langRank = switch (lang) {
          'zh' || 'cn' || 'zh-cn' => 1,
          'zh-tw' || 'zh-hk' => 2,
          'en' => 3,
          'ja' => 4,
          '00' || '' => 5,
          _ => 6,
        };
        final likes = int.tryParse((raw['likes'] ?? '0').toString()) ?? 0;
        scored.add((url: u, langRank: langRank, likes: likes));
      }

      scored.sort((a, b) {
        final lc = a.langRank.compareTo(b.langRank);
        if (lc != 0) return lc;
        return b.likes.compareTo(a.likes);
      });

      return scored
          .take(2)
          .map(
            (e) => (
              url: e.url,
              headers: const <String, String>{},
              source: 'fanart',
            ),
          )
          .toList(growable: false);
    } catch (_) {
      return const <ChinaLogoCandidate>[];
    }
  }

  // ---------------------------------------------------------------------------
  // Atomic Persistent Disk Cache (`<cacheDir>/clearlogo_v1/`)
  // ---------------------------------------------------------------------------

  Future<String> _writePngToDisk(String cacheKey, Uint8List pngBytes) async {
    final dir = _resolvedDiskDir;
    if (dir == null || pngBytes.isEmpty) return '';
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final hash = cacheFileHash(cacheKey);
      final targetPath = '${dir.path}${Platform.pathSeparator}$hash.png';
      await _writeBytesAtomically(targetPath, pngBytes);
      return targetPath;
    } catch (_) {
      return '';
    }
  }

  Future<void> _writeMetaToDisk(StylizedHeroArtwork art) async {
    final dir = _resolvedDiskDir;
    if (dir == null) return;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final hash = cacheFileHash(art.cacheKey);
      final metaPath = '${dir.path}${Platform.pathSeparator}$hash.json';
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(art.toMetaJson())));
      await _writeBytesAtomically(metaPath, bytes);
    } catch (_) {}
  }

  Future<void> _writeBytesAtomically(String targetPath, Uint8List bytes) async {
    final tmpPath =
        '$targetPath.tmp.${DateTime.now().microsecondsSinceEpoch}.${math.Random().nextInt(1 << 20)}';
    final tmpFile = File(tmpPath);
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(targetPath);
    } catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  Future<StylizedHeroArtwork?> _loadFromDisk(String cacheKey) async {
    final dir = _resolvedDiskDir;
    if (dir == null) return null;
    final hash = cacheFileHash(cacheKey);
    final metaFile = File('${dir.path}${Platform.pathSeparator}$hash.json');
    if (!await metaFile.exists()) return null;
    return _readDiskEntryByMetaFile(metaFile);
  }

  Future<StylizedHeroArtwork?> _readDiskEntryByMetaFile(File metaFile) async {
    try {
      final raw = await metaFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final diskPath = (map['clearLogoDiskPath'] ?? '').toString().trim();
      Uint8List? pngBytes;
      String effectiveDiskPath = '';
      if (diskPath.isNotEmpty) {
        final pngFile = File(diskPath);
        if (await pngFile.exists()) {
          final loaded = await pngFile.readAsBytes();
          if (_hasPngSignature(loaded)) {
            pngBytes = loaded;
            effectiveDiskPath = diskPath;
          }
        }
      }
      final parsed = StylizedHeroArtwork.fromMetaJson(
        map,
        clearLogoPngBytes: pngBytes,
        clearLogoDiskPath: effectiveDiskPath,
      );
      if (_isExpired(parsed)) return null;
      if (!parsed.hasCleanBackdrop && !parsed.hasClearLogo) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  /// Clears in-memory LRU cache and optionally removes disk cache files.
  Future<void> clearCache({bool deleteDiskFiles = false}) async {
    _memoryCache.clear();
    _prefetchQueue.clear();
    _prefetchPendingKeys.clear();
    revision.value = revision.value + 1;
    if (deleteDiskFiles) {
      final dir = _resolvedDiskDir;
      if (dir != null && await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Closes any internally owned HTTP client.
  void dispose() {
    _ownedClient?.close();
    _ownedClient = null;
  }
}
