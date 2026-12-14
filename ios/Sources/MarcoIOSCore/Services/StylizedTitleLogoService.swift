// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(CommonCrypto)
import CommonCrypto
#endif

/// Diagnostic outcome of validating a transparent PNG stylized title logo candidate.
public struct TransparentLogoValidationResult: Equatable, Sendable {
    public let isValid: Bool
    public let reason: String
    public let transparentRatio: Double
    public let trimmedWidth: Int
    public let trimmedHeight: Int
    public let trimmedAspectRatio: Double
    public let trimmedCropRect: CGRect

    public init(
        isValid: Bool,
        reason: String,
        transparentRatio: Double = 0,
        trimmedWidth: Int = 0,
        trimmedHeight: Int = 0,
        trimmedAspectRatio: Double = 0,
        trimmedCropRect: CGRect = .zero
    ) {
        self.isValid = isValid
        self.reason = reason
        self.transparentRatio = transparentRatio
        self.trimmedWidth = trimmedWidth
        self.trimmedHeight = trimmedHeight
        self.trimmedAspectRatio = trimmedAspectRatio
        self.trimmedCropRect = trimmedCropRect
    }
}

/// Pure CoreGraphics / ImageIO transparent logo validator and tight PNG trimmer.
/// Rejects solid rectangular banners, opaque backgrounds, portrait posters, and low-res icons.
public enum TransparentLogoValidator {
    private static let minDimension = 16
    private static let maxDimension = 4096
    public static let validationMaxPixelSize = 1280
    private static let cornerBlockSize = 8
    private static let cornerAlphaThreshold: UInt8 = 10
    private static let transparentAlphaThreshold: UInt8 = 16
    private static let visibleAlphaThreshold: UInt8 = 20

    public static func validate(imageData: Data, strict: Bool = true) -> TransparentLogoValidationResult {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard let cgImage = decodeImageForValidation(from: imageData) else {
            return TransparentLogoValidationResult(isValid: false, reason: "invalid-image-data")
        }
        return validate(cgImage: cgImage, strict: strict)
        #else
        return TransparentLogoValidationResult(isValid: false, reason: "imageio-unavailable")
        #endif
    }

    #if canImport(CoreGraphics)
    public static func validate(cgImage: CGImage, strict: Bool = true) -> TransparentLogoValidationResult {
        let width = cgImage.width
        let height = cgImage.height
        guard width >= minDimension, height >= minDimension, width <= maxDimension, height <= maxDimension else {
            return TransparentLogoValidationResult(
                isValid: false,
                reason: "dimensions-out-of-range(\(width)x\(height))"
            )
        }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else {
                return false
            }
            ctx.setBlendMode(.copy)
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        guard rendered else {
            return TransparentLogoValidationResult(isValid: false, reason: "rgba-render-failed")
        }

        var transparentCount = 0
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        for y in 0..<height {
            let rowStart = y * bytesPerRow
            for x in 0..<width {
                let alpha = pixels[rowStart + x * 4 + 3]
                if alpha <= transparentAlphaThreshold {
                    transparentCount += 1
                }
                if alpha > visibleAlphaThreshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        let totalPixels = width * height
        let transparentRatio = Double(transparentCount) / Double(totalPixels)

        guard maxX >= minX, maxY >= minY else {
            return TransparentLogoValidationResult(
                isValid: false,
                reason: "empty-visible-bounds",
                transparentRatio: transparentRatio
            )
        }

        let trimmedWidth = maxX - minX + 1
        let trimmedHeight = maxY - minY + 1
        let trimmedAspectRatio = Double(trimmedWidth) / Double(max(1, trimmedHeight))
        let trimmedCropRect = CGRect(x: minX, y: minY, width: trimmedWidth, height: trimmedHeight)

        if strict {
            let cornerBlocks: [(Range<Int>, Range<Int>)] = [
                (0..<cornerBlockSize, 0..<cornerBlockSize),
                ((width - cornerBlockSize)..<width, 0..<cornerBlockSize),
                (0..<cornerBlockSize, (height - cornerBlockSize)..<height),
                ((width - cornerBlockSize)..<width, (height - cornerBlockSize)..<height),
            ]
            var opaqueCornerBlockCount = 0
            for (xRange, yRange) in cornerBlocks {
                var blockOpaque = false
                for cy in yRange {
                    let rowStart = cy * bytesPerRow
                    for cx in xRange {
                        if pixels[rowStart + cx * 4 + 3] > cornerAlphaThreshold {
                            blockOpaque = true
                            break
                        }
                    }
                    if blockOpaque { break }
                }
                if blockOpaque {
                    opaqueCornerBlockCount += 1
                }
            }
            if opaqueCornerBlockCount > 1 {
                return TransparentLogoValidationResult(
                    isValid: false,
                    reason: "opaque-corner-pixel",
                    transparentRatio: transparentRatio,
                    trimmedWidth: trimmedWidth,
                    trimmedHeight: trimmedHeight,
                    trimmedAspectRatio: trimmedAspectRatio,
                    trimmedCropRect: trimmedCropRect
                )
            }

            // Reject edge-to-edge solid banners where all 4 outer borders are predominantly opaque.
            var topOpaque = 0
            var bottomOpaque = 0
            let lastRowStart = (height - 1) * bytesPerRow
            for x in 0..<width {
                if pixels[x * 4 + 3] > cornerAlphaThreshold { topOpaque += 1 }
                if pixels[lastRowStart + x * 4 + 3] > cornerAlphaThreshold { bottomOpaque += 1 }
            }
            var leftOpaque = 0
            var rightOpaque = 0
            let lastColOffset = (width - 1) * 4 + 3
            for y in 0..<height {
                let rowStart = y * bytesPerRow
                if pixels[rowStart + 3] > cornerAlphaThreshold { leftOpaque += 1 }
                if pixels[rowStart + lastColOffset] > cornerAlphaThreshold { rightOpaque += 1 }
            }
            let topRatio = Double(topOpaque) / Double(max(1, width))
            let bottomRatio = Double(bottomOpaque) / Double(max(1, width))
            let leftRatio = Double(leftOpaque) / Double(max(1, height))
            let rightRatio = Double(rightOpaque) / Double(max(1, height))
            if topRatio >= 0.70 && bottomRatio >= 0.70 && leftRatio >= 0.70 && rightRatio >= 0.70 {
                return TransparentLogoValidationResult(
                    isValid: false,
                    reason: "solid-border-banner",
                    transparentRatio: transparentRatio,
                    trimmedWidth: trimmedWidth,
                    trimmedHeight: trimmedHeight,
                    trimmedAspectRatio: trimmedAspectRatio,
                    trimmedCropRect: trimmedCropRect
                )
            }
        } else {
            let outerCorners: [UInt8] = [
                pixels[3],
                pixels[(width - 1) * 4 + 3],
                pixels[(height - 1) * bytesPerRow + 3],
                pixels[(height - 1) * bytesPerRow + (width - 1) * 4 + 3],
            ]
            if outerCorners.allSatisfy({ $0 > cornerAlphaThreshold }) {
                return TransparentLogoValidationResult(
                    isValid: false,
                    reason: "all-corners-opaque",
                    transparentRatio: transparentRatio,
                    trimmedWidth: trimmedWidth,
                    trimmedHeight: trimmedHeight,
                    trimmedAspectRatio: trimmedAspectRatio,
                    trimmedCropRect: trimmedCropRect
                )
            }
        }

        let ratioRange: ClosedRange<Double> = strict ? 0.20...0.97 : 0.10...0.97
        guard ratioRange.contains(transparentRatio) else {
            return TransparentLogoValidationResult(
                isValid: false,
                reason: "transparent-ratio-out-of-range",
                transparentRatio: transparentRatio,
                trimmedWidth: trimmedWidth,
                trimmedHeight: trimmedHeight,
                trimmedAspectRatio: trimmedAspectRatio,
                trimmedCropRect: trimmedCropRect
            )
        }

        let minTrimmedWidth = strict ? 220 : 100
        guard trimmedWidth >= minTrimmedWidth else {
            return TransparentLogoValidationResult(
                isValid: false,
                reason: "trimmed-width-too-small",
                transparentRatio: transparentRatio,
                trimmedWidth: trimmedWidth,
                trimmedHeight: trimmedHeight,
                trimmedAspectRatio: trimmedAspectRatio,
                trimmedCropRect: trimmedCropRect
            )
        }

        let aspectRange: ClosedRange<Double> = strict ? 1.05...8.5 : 0.55...12.0
        guard aspectRange.contains(trimmedAspectRatio) else {
            return TransparentLogoValidationResult(
                isValid: false,
                reason: "trimmed-aspect-out-of-range",
                transparentRatio: transparentRatio,
                trimmedWidth: trimmedWidth,
                trimmedHeight: trimmedHeight,
                trimmedAspectRatio: trimmedAspectRatio,
                trimmedCropRect: trimmedCropRect
            )
        }

        return TransparentLogoValidationResult(
            isValid: true,
            reason: "ok",
            transparentRatio: transparentRatio,
            trimmedWidth: trimmedWidth,
            trimmedHeight: trimmedHeight,
            trimmedAspectRatio: trimmedAspectRatio,
            trimmedCropRect: trimmedCropRect
        )
    }

    public static func trim(cgImage: CGImage, cropRect: CGRect) -> CGImage? {
        let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        let clamped = cropRect.integral.intersection(imageBounds)
        guard !clamped.isNull, !clamped.isEmpty, clamped.width >= 1, clamped.height >= 1 else {
            return nil
        }
        return cgImage.cropping(to: clamped)
    }
    #endif

    public static func trimAndEncodePng(imageData: Data, validation: TransparentLogoValidationResult) -> Data? {
        trimAndEncodePngWithSize(imageData: imageData, validation: validation)?.data
    }

    internal static func trimAndEncodePngWithSize(
        imageData: Data,
        validation: TransparentLogoValidationResult
    ) -> (data: Data, width: Int, height: Int)? {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard validation.isValid,
              !validation.trimmedCropRect.isEmpty,
              let cgImage = decodeImageForValidation(from: imageData)
        else {
            return nil
        }
        return encodeTrimmedPng(cgImage: cgImage, validation: validation)
        #else
        return nil
        #endif
    }

    /// Single-decode fast path: decodes `imageData` once (downsampling oversized >1280px assets via
    /// ImageIO thumbnail creation), validates transparency/bounds, tightly crops with 2px padding,
    /// and encodes the resulting PNG.
    internal static func validateTrimAndEncodePngWithSize(
        imageData: Data,
        strict: Bool
    ) -> (data: Data, width: Int, height: Int)? {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard let cgImage = decodeImageForValidation(from: imageData) else {
            return nil
        }
        let validation = validate(cgImage: cgImage, strict: strict)
        guard validation.isValid, !validation.trimmedCropRect.isEmpty else {
            return nil
        }
        return encodeTrimmedPng(cgImage: cgImage, validation: validation)
        #else
        return nil
        #endif
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// Decodes image data for validation/trimming, using ImageIO hardware-accelerated thumbnail
    /// downsampling whenever `max(pixelWidth, pixelHeight) > 1280` to preserve Retina ClearLogo sharpness while avoiding huge 4K PNGs.
    private static func decodeImageForValidation(from imageData: Data) -> CGImage? {
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        else {
            return nil
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let pixelWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let pixelHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if max(pixelWidth, pixelHeight) > validationMaxPixelSize {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: validationMaxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    return thumbnail
                }
            }
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func encodeTrimmedPng(
        cgImage: CGImage,
        validation: TransparentLogoValidationResult
    ) -> (data: Data, width: Int, height: Int)? {
        let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        let padded = validation.trimmedCropRect.insetBy(dx: -2, dy: -2).intersection(imageBounds).integral
        let targetRect = padded.isEmpty ? validation.trimmedCropRect.intersection(imageBounds).integral : padded
        guard let cropped = trim(cgImage: cgImage, cropRect: targetRect) else {
            return nil
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            "public.png" as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cropped, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return (mutableData as Data, cropped.width, cropped.height)
    }

    /// Strict connected-component & stroke-topology verification for heavy calligraphy/brush wordmarks
    /// where Apple Vision OCR returns empty text on high-confidence official domestic cards
    /// (`Bilibili` / `Tencent` / `iQIYI` explicit `title_logo`/`image_title`/`name_pic`, score >= 88).
    /// Rejects solid banners, single geometric badges/rectangles, and sparse specks by requiring:
    /// - wide trimmed aspect ratio in `[1.45, 8.5]`,
    /// - transparent pixel ratio in `[0.28, 0.93]`,
    /// - 2...40 distinct significant 4-connected ink components covering >= 65% of width,
    /// - meaningful vertical ink-density variation (rejecting uniform horizontal bars).
    public static func passesStrictWideWordmarkConnectedComponentCheck(imageData: Data) -> Bool {
        guard let cgImage = decodeImageForValidation(from: imageData) else { return false }
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW >= 60, srcH >= 16 else { return false }
        let aspect = Double(srcW) / Double(srcH)
        guard aspect >= 1.45 && aspect <= 8.5 else { return false }

        let maxAnalysisWidth = 256
        let w: Int
        let h: Int
        if srcW > maxAnalysisWidth {
            let scale = Double(maxAnalysisWidth) / Double(srcW)
            w = maxAnalysisWidth
            h = max(12, Int((Double(srcH) * scale).rounded()))
        } else {
            w = srcW
            h = srcH
        }

        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        ctx.interpolationQuality = .medium
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let totalPixels = w * h
        var mask = [UInt8](repeating: 0, count: totalPixels)
        var opaqueCount = 0
        var colInkCounts = [Int](repeating: 0, count: w)
        for y in 0..<h {
            let rowOff = y * bytesPerRow
            let maskRow = y * w
            for x in 0..<w {
                if rgba[rowOff + x * 4 + 3] >= 40 {
                    mask[maskRow + x] = 1
                    opaqueCount += 1
                    colInkCounts[x] += 1
                }
            }
        }

        let transparentRatio = 1.0 - (Double(opaqueCount) / Double(max(1, totalPixels)))
        guard transparentRatio >= 0.28 && transparentRatio <= 0.93 else {
            return false
        }

        // 4-connected BFS connected-component analysis
        var visited = [UInt8](repeating: 0, count: totalPixels)
        var queue = [Int]()
        queue.reserveCapacity(512)
        let minComponentArea = max(4, totalPixels / 450)
        var significantCount = 0
        var minSigX = w
        var maxSigX = -1

        for idx in 0..<totalPixels {
            guard mask[idx] == 1 && visited[idx] == 0 else { continue }
            visited[idx] = 1
            queue.removeAll(keepingCapacity: true)
            queue.append(idx)
            var head = 0
            var area = 0
            var compMinX = w
            var compMaxX = -1

            while head < queue.count {
                let cur = queue[head]
                head += 1
                area += 1
                let cx = cur % w
                let cy = cur / w
                if cx < compMinX { compMinX = cx }
                if cx > compMaxX { compMaxX = cx }

                if cx > 0 {
                    let n = cur - 1
                    if mask[n] == 1 && visited[n] == 0 { visited[n] = 1; queue.append(n) }
                }
                if cx + 1 < w {
                    let n = cur + 1
                    if mask[n] == 1 && visited[n] == 0 { visited[n] = 1; queue.append(n) }
                }
                if cy > 0 {
                    let n = cur - w
                    if mask[n] == 1 && visited[n] == 0 { visited[n] = 1; queue.append(n) }
                }
                if cy + 1 < h {
                    let n = cur + w
                    if mask[n] == 1 && visited[n] == 0 { visited[n] = 1; queue.append(n) }
                }
            }

            if area >= minComponentArea {
                significantCount += 1
                if compMinX < minSigX { minSigX = compMinX }
                if compMaxX > maxSigX { maxSigX = compMaxX }
            }
        }

        guard significantCount >= 2 && significantCount <= 48 else {
            return false
        }
        let spanRatio = Double(max(0, maxSigX - minSigX + 1)) / Double(w)
        guard spanRatio >= 0.65 else {
            return false
        }

        // Verify stroke/glyph density modulation across columns (reject flat solid horizontal bars).
        let meanCol = Double(opaqueCount) / Double(w)
        var variance = 0.0
        for c in colInkCounts {
            let d = Double(c) - meanCol
            variance += d * d
        }
        let stdDevRatio = sqrt(variance / Double(w)) / Double(max(1, h))
        return stdDevRatio >= 0.06
    }
    #else
    public static func passesStrictWideWordmarkConnectedComponentCheck(imageData: Data) -> Bool {
        _ = imageData
        return false
    }
    #endif
}

/// Native Vision OCR script verifier that rejects English-only logos on Chinese-origin works
/// while allowing Chinese calligraphy, bilingual logos containing Hanzi, and unrecognized stylized marks.
public enum LogoScriptVerifier {
    public struct VerificationOutcome: Equatable, Sendable {
        public let accepted: Bool
        public let recognizedText: String
        public let hanCount: Int
        public let latinCount: Int
        public let reason: String

        public init(
            accepted: Bool,
            recognizedText: String = "",
            hanCount: Int = 0,
            latinCount: Int = 0,
            reason: String = "ok"
        ) {
            self.accepted = accepted
            self.recognizedText = recognizedText
            self.hanCount = hanCount
            self.latinCount = latinCount
            self.reason = reason
        }
    }

    public enum ChineseScriptVariant: String, Equatable, Hashable, Sendable {
        case simplified
        case traditional
        case neutral
    }

    private static let ocrMaxPixelSize = 640

    /// Classifies Chinese Han text into `.simplified`, `.traditional`, or `.neutral` via `CFStringTransform`
    /// (`Traditional-Simplified` vs `Simplified-Traditional`) so regionless TMDB `zh` logos prefer
    /// Simplified Chinese wordmarks over Traditional variants during Phase 1 OCR evaluation.
    public static func classifyChineseScriptVariant(_ text: String) -> ChineseScriptVariant {
        let hanScalars = text.unicodeScalars.filter { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
        }
        guard !hanScalars.isEmpty else { return .neutral }
        let hanOnly = String(String.UnicodeScalarView(hanScalars))
        let toSimplified: String
        let toTraditional: String
        #if canImport(CoreFoundation)
        let simpMutable = NSMutableString(string: hanOnly)
        CFStringTransform(simpMutable as CFMutableString, nil, "Traditional-Simplified" as CFString, false)
        toSimplified = simpMutable as String
        let tradMutable = NSMutableString(string: hanOnly)
        CFStringTransform(tradMutable as CFMutableString, nil, "Simplified-Traditional" as CFString, false)
        toTraditional = tradMutable as String
        #else
        toSimplified = hanOnly.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? hanOnly
        toTraditional = hanOnly.applyingTransform(StringTransform(rawValue: "Simplified-Traditional"), reverse: false) ?? hanOnly
        #endif

        let origChars = Array(hanOnly)
        let simpChars = Array(toSimplified)
        let tradChars = Array(toTraditional)
        var tradOnlyDiffs = 0
        var simpOnlyDiffs = 0
        for i in 0..<origChars.count {
            let orig = origChars[i]
            let s = i < simpChars.count ? simpChars[i] : orig
            let t = i < tradChars.count ? tradChars[i] : orig
            if s != orig {
                tradOnlyDiffs += 1
            } else if t != orig {
                simpOnlyDiffs += 1
            }
        }
        if tradOnlyDiffs > 0 && tradOnlyDiffs >= simpOnlyDiffs {
            return .traditional
        }
        if simpOnlyDiffs > 0 && simpOnlyDiffs > tradOnlyDiffs {
            return .simplified
        }
        return .neutral
    }

    /// Deterministic script classifier over OCR text. Rejects English-only logos (`latinCount >= 3 && hanCount == 0`)
    /// when `expectsChineseScript == true`.
    public static func evaluateRecognizedText(
        _ text: String,
        expectsChineseScript: Bool
    ) -> VerificationOutcome {
        var hanCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hanCount += 1
            } else if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
                latinCount += 1
            }
        }
        if expectsChineseScript && latinCount >= 3 && hanCount == 0 {
            return VerificationOutcome(
                accepted: false,
                recognizedText: text,
                hanCount: hanCount,
                latinCount: latinCount,
                reason: "english_only_logo_rejected_for_chinese_work"
            )
        }
        return VerificationOutcome(
            accepted: true,
            recognizedText: text,
            hanCount: hanCount,
            latinCount: latinCount,
            reason: "ok"
        )
    }

    /// Runs fast Vision text recognition over a decoded transparent PNG composited onto an adaptive
    /// high-contrast opaque background.
    /// - Pass 1 uses `.fast` (`en-US`) so pure-Chinese / calligraphy logos accept in ~5ms without error.
    /// - Pass 2 uses `.accurate` (`zh-Hans`, `zh-Hant`, `en-US` — Apple Vision only supports Chinese in `.accurate`)
    ///   whenever Pass 1 sees >= 3 Latin letters, so bilingual Chinese+English logos accept while English-only logos reject.
    /// Fails open if Vision cannot recognize stylized calligraphy.
    public static func verify(
        imageData: Data,
        expectsChineseScript: Bool
    ) -> VerificationOutcome {
        guard expectsChineseScript else {
            return VerificationOutcome(accepted: true, reason: "chinese_script_not_required")
        }
        #if canImport(Vision) && canImport(CoreGraphics) && canImport(ImageIO)
        guard let prepared = decodeAndCompositeForOcr(from: imageData) else {
            return VerificationOutcome(accepted: true, reason: "ocr_decode_skipped")
        }
        guard prepared.hasMultiStrokeComplexity else {
            return VerificationOutcome(accepted: true, reason: "no_multi_glyph_strokes")
        }
        let cgImage = prepared.image

        // Pass 1: Fast Latin screen (100% supported on iOS 13+ / macOS 10.15+ without Chinese model overhead).
        let fastRequest = VNRecognizeTextRequest()
        fastRequest.recognitionLevel = .fast
        fastRequest.usesLanguageCorrection = false
        fastRequest.recognitionLanguages = ["en-US"]
        #if targetEnvironment(simulator) || os(macOS)
        fastRequest.usesCPUOnly = true
        #endif

        let fastHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try fastHandler.perform([fastRequest])
        } catch {
            return VerificationOutcome(accepted: true, reason: "ocr_error_fail_open")
        }

        let fastObservations: [VNRecognizedTextObservation] = fastRequest.results ?? []
        let fastText = fastObservations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fastOutcome = evaluateRecognizedText(fastText, expectsChineseScript: true)
        if fastOutcome.accepted {
            // Fewer than 3 Latin letters detected (pure Chinese calligraphy, icon, or empty) -> accept immediately.
            return fastOutcome
        }

        // Pass 2: Accurate CJK+Latin check so bilingual logos (e.g. "庆余年 JOY OF LIFE") are accepted
        // while pure English logos (e.g. "THE THREE-BODY PROBLEM") are decisively rejected.
        let accurateRequest = VNRecognizeTextRequest()
        accurateRequest.recognitionLevel = .accurate
        accurateRequest.usesLanguageCorrection = false
        accurateRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        #if targetEnvironment(simulator) || os(macOS)
        accurateRequest.usesCPUOnly = true
        #endif

        let accurateHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try accurateHandler.perform([accurateRequest])
        } catch {
            // If the CJK accurate pass fails unexpectedly, fail open rather than rejecting a valid bilingual logo.
            return VerificationOutcome(
                accepted: true,
                recognizedText: fastText,
                hanCount: fastOutcome.hanCount,
                latinCount: fastOutcome.latinCount,
                reason: "ocr_accurate_error_fail_open"
            )
        }

        let accurateObservations: [VNRecognizedTextObservation] = accurateRequest.results ?? []
        let accurateText = accurateObservations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedText = accurateText.isEmpty ? fastText : accurateText
        let accurateOutcome = evaluateRecognizedText(combinedText, expectsChineseScript: true)
        if accurateOutcome.hanCount > 0 {
            return accurateOutcome
        }
        let maxLatin = max(fastOutcome.latinCount, accurateOutcome.latinCount)
        if maxLatin >= 3 {
            return VerificationOutcome(
                accepted: false,
                recognizedText: combinedText,
                hanCount: 0,
                latinCount: maxLatin,
                reason: "english_only_logo_rejected_for_chinese_work"
            )
        }
        return accurateOutcome
        #else
        return VerificationOutcome(accepted: true, reason: "vision_unavailable")
        #endif
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private static func decodeAndCompositeForOcr(
        from imageData: Data
    ) -> (image: CGImage, hasMultiStrokeComplexity: Bool)? {
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        else {
            return nil
        }

        let baseImage: CGImage?
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let pixelWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let pixelHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if max(pixelWidth, pixelHeight) > ocrMaxPixelSize {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: ocrMaxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                baseImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
            } else {
                baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
        } else {
            baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }

        guard let cgImage = baseImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 8, height >= 8, width <= 2048, height <= 2048 else { return nil }

        // Measure visible foreground luminance so white/gold logos composite onto charcoal
        // and dark/black logos composite onto off-white for crisp Vision OCR contrast.
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let rgbaInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: rgbaInfo
                  )
            else {
                return false
            }
            ctx.setBlendMode(.copy)
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        var luminanceSum = 0.0
        var visibleCount = 0
        var hasMultiStrokeComplexity = true
        if rendered {
            let strideStep = max(1, (width * height) / 4096)
            var idx = 0
            let total = width * height
            while idx < total {
                let off = idx * 4
                let a = pixels[off + 3]
                if a > 40 {
                    let alphaNorm = Double(a) / 255.0
                    let r = min(255.0, Double(pixels[off]) / alphaNorm)
                    let g = min(255.0, Double(pixels[off + 1]) / alphaNorm)
                    let b = min(255.0, Double(pixels[off + 2]) / alphaNorm)
                    luminanceSum += 0.299 * r + 0.587 * g + 0.114 * b
                    visibleCount += 1
                }
                idx += strideStep
            }

            // Scan 9 horizontal rows across the image: any >= 3-letter word exhibits at least
            // 3 distinct foreground runs or >= 4 internal contrast edges on at least one scanline,
            // whereas a uniform single solid shape has <= 1 run and 0 internal contrast edges.
            var maxAlphaRuns = 0
            var maxContrastEdges = 0
            let sampleRows = 9
            for rowStep in 1...sampleRows {
                let y = min(height - 1, max(0, (height * rowStep) / (sampleRows + 1)))
                let rowOffset = y * bytesPerRow
                var inOpaque = false
                var alphaRuns = 0
                var contrastEdges = 0
                var prevLum: Int = -1
                for x in 0..<width {
                    let off = rowOffset + x * 4
                    let a = pixels[off + 3]
                    let opaque = a > 40
                    if opaque != inOpaque {
                        if opaque { alphaRuns += 1 }
                        inOpaque = opaque
                        prevLum = -1
                    }
                    if opaque {
                        let lum = (Int(pixels[off]) * 77 + Int(pixels[off + 1]) * 150 + Int(pixels[off + 2]) * 29) >> 8
                        if prevLum >= 0 && abs(lum - prevLum) >= 32 {
                            contrastEdges += 1
                        }
                        prevLum = lum
                    }
                }
                if alphaRuns > maxAlphaRuns { maxAlphaRuns = alphaRuns }
                if contrastEdges > maxContrastEdges { maxContrastEdges = contrastEdges }
                if maxAlphaRuns >= 3 || maxContrastEdges >= 4 {
                    break
                }
            }
            hasMultiStrokeComplexity = (maxAlphaRuns >= 3 || maxContrastEdges >= 4)
        }
        let isLightForeground = visibleCount == 0 || (luminanceSum / Double(visibleCount)) >= 128.0

        let pad = 24
        let outW = width + pad * 2
        let outH = height + pad * 2
        let opaqueInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let outCtx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: colorSpace,
            bitmapInfo: opaqueInfo
        ) else {
            return (cgImage, hasMultiStrokeComplexity)
        }

        if isLightForeground {
            outCtx.setFillColor(red: 16.0 / 255.0, green: 16.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
        } else {
            outCtx.setFillColor(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 248.0 / 255.0, alpha: 1.0)
        }
        outCtx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        outCtx.setBlendMode(.normal)
        outCtx.draw(cgImage, in: CGRect(x: pad, y: pad, width: width, height: height))
        return (outCtx.makeImage() ?? cgImage, hasMultiStrokeComplexity)
    }
    #endif
}

/// Diagnostic outcome of Vision OCR title content verification for unverified or untagged ClearLogos.
public struct LogoTitleVerificationResult: Equatable, Sendable {
    public let accepted: Bool
    public let recognizedText: String
    public let matchedRatio: Double
    public let reason: String

    public init(
        accepted: Bool,
        recognizedText: String = "",
        matchedRatio: Double = 0.0,
        reason: String = "ok"
    ) {
        self.accepted = accepted
        self.recognizedText = recognizedText
        self.matchedRatio = matchedRatio
        self.reason = reason
    }
}

/// Apple Vision (`VNRecognizeTextRequest`) title consistency verifier for untagged (`iso_639_1 == null`)
/// TMDB logos and Stage B web fallback candidates.
/// Rejects empty/icon-only images, watermark/spam text, and unrelated titles; fail-closed on OCR failure.
public enum LogoTitleContentVerifier {
    public typealias VerificationResult = LogoTitleVerificationResult

    public static let watermarkBlacklist: [String] = [
        "表情包", "建模", "jianmo", "公众号", "扫码", "关注", "群音殿", "微信",
        "水印", "素材", "免抠", "千图", "摄图", "花瓣", "png网", "点赞",
        "收藏", "转发", "星穹铁道", "崩坏",
        "电影节", "国际电影节", "film festival", "filmfestival", "展映",
        "颁奖", "电影周", "金鸡", "百花", "金爵", "金像", "金马",
    ]

    /// Corporate, industrial, institutional, and trademark terms rejected when absent from the movie/series
    /// target/original/aka titles. ASCII terms use strict word-boundary token membership (so `"inception"`
    /// is never flagged as `"inc"`); CJK terms and `®`/`™` symbols use script-normalized substring matching.
    public static let corporateTrademarkBlacklist: [String] = [
        // English corporate / industry / trademark terms
        "maritime", "shipping", "logistics", "holdings", "capital", "ventures",
        "consulting", "solutions", "technologies", "technology", "industries", "industrial",
        "enterprise", "enterprises", "corporation", "corp", "inc", "llc",
        "ltd", "limited", "gmbh", "plc", "group", "bank",
        "banking", "finance", "financial", "insurance", "telecom", "motors",
        "automotive", "airlines", "airways", "aviation", "pharma", "pharmaceutical",
        "healthcare", "medical", "realty", "properties", "construction", "engineering",
        "energy", "petroleum", "mining", "chemicals", "manufacturing", "electronics",
        "software", "systems", "networks", "partners", "associates", "foundation",
        "institute", "university", "college", "hospital", "clinic", "hotel",
        "resort", "restaurant", "foods", "beverages", "brewery", "winery",
        "apparel", "cosmetics", "retail", "supermarket", "wholesale", "trademark",
        "registered", "®", "™",
        // Chinese corporate / industry / institutional terms
        "有限公司", "有限责任公司", "股份有限公司", "集团", "实业", "科技",
        "商贸", "贸易", "物流", "航运", "海运", "金融",
        "证券", "基金", "保险", "银行", "地产", "房产",
        "置业", "建筑", "工程", "建材", "能源", "化工",
        "医药", "医疗", "医院", "教育", "培训", "学校",
        "学院", "大学", "律师", "律所", "咨询", "餐饮",
        "酒店", "汽车", "航空", "商标", "企业",
    ]

    /// Tight allowlist of genuine film/TV qualifier words permitted alongside short (`<= 2` core words)
    /// Latin/English titles during OCR verification.
    public static let allowedShortTitleFilmTvQualifierWords: Set<String> = [
        "movie", "film", "films", "series", "season", "part", "episode", "chapter",
        "official", "original", "cinema", "pictures", "animated", "animation",
        "special", "edition", "vol", "volume", "collection", "trilogy", "saga",
        "chronicles", "story", "tale", "legend", "tv", "hd", "imax", "uncut",
        "extended", "remastered",
    ]

    private static let allowedShortTitleRomanNumerals: Set<String> = [
        "ii", "iii", "iv", "vi", "vii", "viii", "ix",
        "xi", "xii", "xiii", "xiv", "xv", "xvi", "xvii", "xviii", "xix", "xx",
    ]

    private static let shortTitleSeasonOrFormatCodeRegex = try! NSRegularExpression(
        pattern: #"^(?:s\d{1,2}|ep\d{1,3}|pt\d{1,2}|2d|3d|4k|8k)$"#,
        options: []
    )

    /// Chinese idiom, dictionary, pinyin, and calligraphy practice grid markers rejected when absent from
    /// target/original/aka titles so dramas sharing names with idioms (e.g. "疾风劲草") never match dictionary PNGs.
    public static let idiomDictionaryBlacklist: [String] = [
        "成语", "汉语成语", "拼音", "米字格", "田字格", "字帖",
        "释义", "词典", "字典", "笔顺", "部首", "近义词",
        "反义词", "造句", "读音", "出处", "基本解释", "汉语词典",
        "成语词典", "现代汉语", "书法练习", "练字", "写字",
    ]

    /// Mandarin pinyin tone-marked vowels (`āáǎà ēéěè īíǐì ōóǒò ūúǔù ǖǘǚǜ`) that never appear in normal
    /// film/TV ClearLogos unless the title itself contains them; blocks idiom-card PNGs such as `"jí fēng jìn cǎo 疾风劲草"`.
    private static let chinesePinyinDiacriticChars: Set<UnicodeScalar> = Set(
        "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙǕǗǙǛ".unicodeScalars
    )

    public static func containsChinesePinyinDiacritic(_ text: String) -> Bool {
        text.unicodeScalars.contains { chinesePinyinDiacriticChars.contains($0) }
    }

    private static let ocrMaxPixelSize = 680

    private static let englishStopwords: Set<String> = [
        "the", "of", "a", "an", "and", "in", "to", "for", "on", "at", "by",
    ]

    private static func isAllowedShortTitleNumeralOrCode(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        if token.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return true
        }
        if allowedShortTitleRomanNumerals.contains(token) {
            return true
        }
        let range = NSRange(token.startIndex..., in: token)
        return shortTitleSeasonOrFormatCodeRegex.firstMatch(in: token, range: range) != nil
    }

    private static func firstUnknownExtraShortTitleLatinWord(
        in recognizedLatinTokens: [String],
        targetAllLatinTokenSet: Set<String>,
        targetAllCompactForms: Set<String>
    ) -> String? {
        for token in recognizedLatinTokens where token.count >= 2 {
            if targetAllLatinTokenSet.contains(token)
                || targetAllCompactForms.contains(token)
                || englishStopwords.contains(token)
                || allowedShortTitleFilmTvQualifierWords.contains(token)
                || isAllowedShortTitleNumeralOrCode(token)
            {
                continue
            }
            return token
        }
        return nil
    }

    private static func firstBlockedCorporateTrademarkTerm(
        recognizedText: String,
        rawNormalizedRecognized: String,
        rawCompact: String,
        recognizedNorm: String,
        rawRecognizedLatinTokenSet: Set<String>,
        rawTargetJoined: String,
        targetRawCompactCombined: String,
        rawTargetLatinTokenSet: Set<String>
    ) -> String? {
        for term in corporateTrademarkBlacklist {
            if term == "®" || term == "™" {
                if (recognizedText.contains(term) || rawNormalizedRecognized.contains(term))
                    && !rawTargetJoined.contains(term)
                {
                    return term
                }
            } else if term.unicodeScalars.allSatisfy({ $0.isASCII }) {
                let lowerTerm = term.lowercased()
                if rawRecognizedLatinTokenSet.contains(lowerTerm)
                    && !rawTargetLatinTokenSet.contains(lowerTerm)
                {
                    return term
                }
            } else {
                let normTerm = compactWithoutNoiseStripping(term)
                guard !normTerm.isEmpty else { continue }
                if (rawCompact.contains(normTerm) || recognizedNorm.contains(normTerm))
                    && !targetRawCompactCombined.contains(normTerm)
                {
                    return term
                }
            }
        }
        return nil
    }

    private static let noiseRegexes: [NSRegularExpression] = [
        try! NSRegularExpression(
            pattern: #"[\(\[\{]\s*(?:19|20)\d{2}\s*[\)\]\}]"#,
            options: []
        ),
        try! NSRegularExpression(
            pattern: #"第\s*[一二三四五六七八九十百千万零两0-9]+\s*[季部辑期]"#,
            options: []
        ),
        try! NSRegularExpression(
            pattern: #"\bseason\s*0?\d+\b"#,
            options: [.caseInsensitive]
        ),
        try! NSRegularExpression(
            pattern: #"(?:^|(?<=[\s\u4e00-\u9fff_\-·:]))s0?\d+\b"#,
            options: [.caseInsensitive]
        ),
        try! NSRegularExpression(
            pattern: #"\b(?:4k|8k|2160p|1080p|720p|uhd|hdr10|hdr|hd|bd|web-dl|webrip|remux|blu-?ray)\b"#,
            options: [.caseInsensitive]
        ),
    ]

    private static let latinTokenRegex = try! NSRegularExpression(
        pattern: #"[a-z0-9]+"#,
        options: []
    )

    private static let segmentSplitChars = CharacterSet(charactersIn: "/|｜·:：—–-()（）[]【】「」『』")

    /// Common Japanese Shinjitai -> Simplified Chinese Kanji table so Japanese anime ClearLogos
    /// (e.g. `呪術廻戦`, `進撃の巨人`, `鬼滅の刃`, `鋼の錬金術師`) match both `original_name`
    /// and Chinese titles cleanly after `Traditional-Simplified` normalization.
    private static let shinjitaiToSimplifiedMap: [Character: Character] = [
        "亜": "亚", "悪": "恶", "圧": "压", "囲": "围", "為": "为", "壱": "壹",
        "隠": "隐", "栄": "荣", "営": "营", "衛": "卫", "駅": "站", "円": "圆",
        "塩": "盐", "縁": "缘", "応": "应", "桜": "樱", "価": "价", "禍": "祸",
        "壊": "坏", "懐": "怀", "絵": "绘", "拡": "扩", "殻": "壳", "覚": "觉",
        "楽": "乐", "渇": "渴", "缶": "罐", "巻": "卷", "陥": "陷", "勧": "劝",
        "寛": "宽", "漢": "汉", "関": "关", "観": "观", "気": "气", "亀": "龟",
        "偽": "伪", "戯": "戏", "犠": "牺", "拠": "据", "挙": "举", "暁": "晓",
        "駆": "驱", "勲": "勋", "薫": "熏", "恵": "惠", "掲": "揭", "渓": "溪",
        "経": "经", "蛍": "萤", "軽": "轻", "継": "继", "鶏": "鸡", "芸": "艺",
        "撃": "击", "県": "县", "倹": "俭", "剣": "剑", "険": "险", "圏": "圈",
        "検": "检", "権": "权", "献": "献", "厳": "严", "黒": "黑", "広": "广",
        "効": "效", "鉱": "矿", "穀": "谷", "済": "济", "砕": "碎", "斎": "斋",
        "剤": "剂", "殺": "杀", "雑": "杂", "惨": "惨", "桟": "栈", "蚕": "蚕",
        "賛": "赞", "糸": "丝", "歯": "齿", "児": "儿", "辞": "辞", "実": "实",
        "舎": "舍", "写": "写", "釈": "释", "収": "收", "従": "从", "渋": "涩",
        "獣": "兽", "縦": "纵", "粛": "肃", "処": "处", "緒": "绪", "奨": "奖",
        "焼": "烧", "称": "称", "証": "证", "乗": "乘", "剰": "剩", "壌": "壤",
        "嬢": "娘", "条": "条", "浄": "净", "状": "状", "畳": "叠", "譲": "让",
        "醸": "酿", "触": "触", "寝": "寝", "図": "图", "粋": "粹", "酔": "醉",
        "穂": "穗", "随": "随", "髄": "髓", "数": "数", "瀬": "濑", "斉": "齐",
        "摂": "摄", "節": "节", "専": "专", "戦": "战", "浅": "浅", "潜": "潜",
        "繊": "纤", "践": "践", "銭": "钱", "禅": "禅", "双": "双", "壮": "壮",
        "捜": "搜", "挿": "插", "争": "争", "総": "总", "聡": "聪", "荘": "庄",
        "装": "装", "騒": "骚", "増": "增", "臓": "脏", "蔵": "藏", "贈": "赠",
        "属": "属", "続": "续", "堕": "堕", "対": "对", "帯": "带", "滞": "滞",
        "滝": "瀑", "択": "择", "沢": "泽", "単": "单", "担": "担", "胆": "胆",
        "団": "团", "弾": "弹", "断": "断", "遅": "迟", "昼": "昼", "虫": "虫",
        "鋳": "铸", "庁": "厅", "聴": "听", "鎮": "镇", "塚": "冢", "逓": "递",
        "鉄": "铁", "転": "转", "点": "点", "伝": "传", "党": "党", "盗": "盗",
        "灯": "灯", "当": "当", "闘": "斗", "徳": "德", "独": "独", "読": "读",
        "届": "届", "縄": "绳", "弐": "贰", "悩": "恼", "脳": "脑", "覇": "霸",
        "拝": "拜", "廃": "废", "売": "卖", "麦": "麦", "発": "发", "髪": "发",
        "抜": "拔", "蛮": "蛮", "浜": "滨", "払": "拂", "仏": "佛", "並": "并",
        "変": "变", "辺": "边", "弁": "辩", "舗": "铺", "歩": "步", "豊": "丰",
        "翻": "翻", "毎": "每", "万": "万", "満": "满", "麺": "面", "黙": "默",
        "訳": "译", "薬": "药", "与": "与", "予": "予", "余": "余", "誉": "誉",
        "揺": "摇", "様": "样", "謡": "谣", "来": "来", "頼": "赖", "乱": "乱",
        "覧": "览", "竜": "龙", "両": "两", "猟": "猎", "緑": "绿", "隣": "邻",
        "涙": "泪", "類": "类", "励": "励", "礼": "礼", "隷": "隶", "霊": "灵",
        "齢": "龄", "暦": "历", "歴": "历", "練": "练", "錬": "炼", "炉": "炉",
        "労": "劳", "楼": "楼", "録": "录", "湾": "湾", "呪": "咒", "廻": "回",
        "闇": "暗", "姫": "姬", "焔": "焰", "煉": "炼", "蒼": "苍",
    ]

    /// Half-width Katakana (`0xFF66...0xFF9F`) -> Full-width Katakana mapping.
    private static let halfwidthKatakanaBaseMap: [UInt32: String] = [
        0xFF66: "ヲ", 0xFF67: "ァ", 0xFF68: "ィ", 0xFF69: "ゥ", 0xFF6A: "ェ", 0xFF6B: "ォ",
        0xFF6C: "ャ", 0xFF6D: "ュ", 0xFF6E: "ョ", 0xFF6F: "ッ", 0xFF70: "ー",
        0xFF71: "ア", 0xFF72: "イ", 0xFF73: "ウ", 0xFF74: "エ", 0xFF75: "オ",
        0xFF76: "カ", 0xFF77: "キ", 0xFF78: "ク", 0xFF79: "ケ", 0xFF7A: "コ",
        0xFF7B: "サ", 0xFF7C: "シ", 0xFF7D: "ス", 0xFF7E: "セ", 0xFF7F: "ソ",
        0xFF80: "タ", 0xFF81: "チ", 0xFF82: "ツ", 0xFF83: "テ", 0xFF84: "ト",
        0xFF85: "ナ", 0xFF86: "ニ", 0xFF87: "ヌ", 0xFF88: "ネ", 0xFF89: "ノ",
        0xFF8A: "ハ", 0xFF8B: "ヒ", 0xFF8C: "フ", 0xFF8D: "ヘ", 0xFF8E: "ホ",
        0xFF8F: "マ", 0xFF90: "ミ", 0xFF91: "ム", 0xFF92: "メ", 0xFF93: "モ",
        0xFF94: "ヤ", 0xFF95: "ユ", 0xFF96: "ヨ",
        0xFF97: "ラ", 0xFF98: "リ", 0xFF99: "ル", 0xFF9A: "レ", 0xFF9B: "ロ",
        0xFF9C: "ワ", 0xFF9D: "ン", 0xFF9E: "゛", 0xFF9F: "゜",
    ]

    private static let halfwidthKatakanaDakutenMap: [UInt32: String] = [
        0xFF73: "ヴ",
        0xFF76: "ガ", 0xFF77: "ギ", 0xFF78: "グ", 0xFF79: "ゲ", 0xFF7A: "ゴ",
        0xFF7B: "ザ", 0xFF7C: "ジ", 0xFF7D: "ズ", 0xFF7E: "ゼ", 0xFF7F: "ゾ",
        0xFF80: "ダ", 0xFF81: "ヂ", 0xFF82: "ヅ", 0xFF83: "デ", 0xFF84: "ド",
        0xFF8A: "バ", 0xFF8B: "ビ", 0xFF8C: "ブ", 0xFF8D: "ベ", 0xFF8E: "ボ",
    ]

    private static let halfwidthKatakanaHandakutenMap: [UInt32: String] = [
        0xFF8A: "パ", 0xFF8B: "ピ", 0xFF8C: "プ", 0xFF8D: "ペ", 0xFF8E: "ポ",
    ]

    /// Normalizes a title or OCR string for deterministic title comparison:
    /// Half-width Katakana -> Full-width Katakana -> Hiragana, Traditional & Japanese Shinjitai ->
    /// Simplified Chinese, Fullwidth ASCII -> Halfwidth, lowercase, strips season/year/quality
    /// markers, and retains Han ideographs, Japanese Kana, and ASCII alphanumerics.
    public static func normalizeForTitleComparison(_ raw: String) -> String {
        let stripped = stripNoisePreservingBoundaries(raw)
        return retainHanKanaAndAsciiAlnum(stripped)
    }

    /// Evaluates OCR-recognized text against `targetTitle`, optional `originalTitle`, and `akaTitles`.
    /// - Rejects empty OCR text (`empty_ocr_no_text`).
    /// - Rejects blacklisted watermark/spam tokens unless the target title itself contains that token.
    /// - Supports Chinese Hanzi (`>= 0.60`), Japanese Kanji+Kana (`>= 0.60` with `の`/`之`/`的`
    ///   and Shinjitai normalization), and Latin/English core word matching.
    public static func evaluateTitleMatch(
        recognizedText: String,
        targetTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> LogoTitleVerificationResult {
        let rawCompact = compactWithoutNoiseStripping(recognizedText)
        let recognizedNorm = normalizeForTitleComparison(recognizedText)
        guard !rawCompact.isEmpty, !recognizedNorm.isEmpty else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: recognizedText,
                matchedRatio: 0.0,
                reason: "empty_ocr_no_text"
            )
        }

        var rawTargetParts: [String] = [targetTitle]
        if let orig = originalTitle, !orig.isEmpty {
            rawTargetParts.append(orig)
        }
        rawTargetParts.append(contentsOf: akaTitles)
        let targetRawJoined = rawTargetParts.joined(separator: " ")
        let targetRawCombined = rawTargetParts
            .map { compactWithoutNoiseStripping($0) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        for term in watermarkBlacklist {
            let normTerm = compactWithoutNoiseStripping(term)
            guard !normTerm.isEmpty else { continue }
            if (rawCompact.contains(normTerm) || recognizedNorm.contains(normTerm))
                && !targetRawCombined.contains(normTerm)
            {
                return LogoTitleVerificationResult(
                    accepted: false,
                    recognizedText: recognizedText,
                    matchedRatio: 0.0,
                    reason: "watermark_or_spam_rejected:\(term)"
                )
            }
        }

        if containsChinesePinyinDiacritic(recognizedText) && !containsChinesePinyinDiacritic(targetRawJoined) {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: recognizedText,
                matchedRatio: 0.0,
                reason: "idiom_pinyin_or_dictionary_rejected:pinyin_diacritic"
            )
        }
        for term in idiomDictionaryBlacklist {
            let normTerm = compactWithoutNoiseStripping(term)
            guard !normTerm.isEmpty else { continue }
            if (rawCompact.contains(normTerm) || recognizedNorm.contains(normTerm))
                && !targetRawCombined.contains(normTerm)
            {
                return LogoTitleVerificationResult(
                    accepted: false,
                    recognizedText: recognizedText,
                    matchedRatio: 0.0,
                    reason: "idiom_pinyin_or_dictionary_rejected:\(term)"
                )
            }
        }

        let rawNormalizedRecognized = normalizeScriptAndCase(recognizedText)
        let rawRecognizedLatinTokenSet = Set(extractLatinTokens(from: rawNormalizedRecognized))
        var rawTargetLatinTokenSet = Set<String>()
        for part in rawTargetParts {
            rawTargetLatinTokenSet.formUnion(extractLatinTokens(from: normalizeScriptAndCase(part)))
        }
        if let blockedCorporate = firstBlockedCorporateTrademarkTerm(
            recognizedText: recognizedText,
            rawNormalizedRecognized: rawNormalizedRecognized,
            rawCompact: rawCompact,
            recognizedNorm: recognizedNorm,
            rawRecognizedLatinTokenSet: rawRecognizedLatinTokenSet,
            rawTargetJoined: targetRawJoined,
            targetRawCompactCombined: targetRawCombined,
            rawTargetLatinTokenSet: rawTargetLatinTokenSet
        ) {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: recognizedText,
                matchedRatio: 0.0,
                reason: "corporate_trademark_rejected:\(blockedCorporate)"
            )
        }

        let candidateForms = buildCandidateTargetForms(
            targetTitle: targetTitle,
            originalTitle: originalTitle,
            akaTitles: akaTitles
        )
        guard !candidateForms.isEmpty else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: recognizedText,
                matchedRatio: 0.0,
                reason: "empty_target_title"
            )
        }

        var targetAllLatinTokenSet = rawTargetLatinTokenSet
        var targetAllCompactForms = Set<String>()
        for form in candidateForms {
            let formBoundary = stripNoisePreservingBoundaries(form)
            let formLatinTokens = extractLatinTokens(from: formBoundary)
            targetAllLatinTokenSet.formUnion(formLatinTokens)
            let formCoreTokens = filterCoreLatinWords(formLatinTokens)
            if !formLatinTokens.isEmpty {
                targetAllCompactForms.insert(formLatinTokens.joined())
            }
            if !formCoreTokens.isEmpty {
                targetAllCompactForms.insert(formCoreTokens.joined())
            }
        }

        let recognizedHan = extractHanCharacters(from: recognizedNorm)
        let recognizedHanAndKana = extractHanAndKanaCharacters(from: recognizedNorm)
        let recognizedWordBoundary = stripNoisePreservingBoundaries(recognizedText)
        let recognizedLatinTokens = extractLatinTokens(from: recognizedWordBoundary)
        let recognizedLatinTokenSet = Set(recognizedLatinTokens)
        let recognizedLatinCompact = recognizedLatinTokens.joined()

        var bestRatio = 0.0
        var sawExcessiveText = false
        var firstShortTitleUnknownWord: String?

        for form in candidateForms {
            let formNorm = normalizeForTitleComparison(form)
            guard !formNorm.isEmpty else { continue }

            let targetKana = extractKanaCharacters(from: formNorm)
            let targetHan = extractHanCharacters(from: formNorm)

            // 1a. Japanese target matching (form contains Hiragana / Katakana -> match full Kanji + Kana)
            if !targetKana.isEmpty {
                let targetHanAndKana = extractHanAndKanaCharacters(from: formNorm)
                if !targetHanAndKana.isEmpty && !recognizedHanAndKana.isEmpty {
                    var recCounts: [Character: Int] = [:]
                    for ch in recognizedHanAndKana {
                        recCounts[ch, default: 0] += 1
                    }
                    var matchedCount = 0
                    for ch in targetHanAndKana {
                        if let c = recCounts[ch], c > 0 {
                            matchedCount += 1
                            recCounts[ch] = c - 1
                        } else if ch == "の" || ch == "之" || ch == "的" {
                            if let c = recCounts["の"], c > 0 {
                                matchedCount += 1
                                recCounts["の"] = c - 1
                            } else if let c = recCounts["之"], c > 0 {
                                matchedCount += 1
                                recCounts["之"] = c - 1
                            } else if let c = recCounts["的"], c > 0 {
                                matchedCount += 1
                                recCounts["的"] = c - 1
                            }
                        }
                    }
                    let hitRate = Double(matchedCount) / Double(targetHanAndKana.count)
                    if hitRate > bestRatio { bestRatio = hitRate }
                    if hitRate >= 0.60 {
                        let maxAllowed = max(targetHanAndKana.count * 3, targetHanAndKana.count + 8)
                        if recognizedHanAndKana.count <= maxAllowed {
                            return LogoTitleVerificationResult(
                                accepted: true,
                                recognizedText: recognizedText,
                                matchedRatio: hitRate,
                                reason: "japanese_title_matched"
                            )
                        } else {
                            sawExcessiveText = true
                        }
                    }
                }
            } else if !targetHan.isEmpty {
                // 1b. Chinese target matching (exact / 4-char 之<->的 equivalence / core Hanzi hit rate >= 60%,
                //     also accepting Japanese particle `の` as equivalent to `之`/`的` so `鬼滅の刃` matches `鬼灭之刃`)
                let recHanStr = String(recognizedHan)
                let targetHanStr = String(targetHan)
                if targetHan.count == 4,
                   (CuratedDiscoveryService.areZhiDeEquivalentTitles(recHanStr, targetHanStr)
                       || (recHanStr.count >= 4
                           && CuratedDiscoveryService.areZhiDeEquivalentTitles(
                               String(recHanStr.prefix(4)),
                               targetHanStr
                           )))
                {
                    let maxAllowedHan = max(targetHan.count * 3, targetHan.count + 8)
                    if recognizedHan.count <= maxAllowedHan {
                        return LogoTitleVerificationResult(
                            accepted: true,
                            recognizedText: recognizedText,
                            matchedRatio: 1.0,
                            reason: "chinese_title_matched"
                        )
                    }
                }
                var recCounts: [Character: Int] = [:]
                for ch in recognizedHanAndKana {
                    recCounts[ch, default: 0] += 1
                }
                var matchedCount = 0
                for ch in targetHan {
                    if let c = recCounts[ch], c > 0 {
                        matchedCount += 1
                        recCounts[ch] = c - 1
                    } else if ch == "之" {
                        if let c = recCounts["的"], c > 0 {
                            matchedCount += 1
                            recCounts["的"] = c - 1
                        } else if let c = recCounts["の"], c > 0 {
                            matchedCount += 1
                            recCounts["の"] = c - 1
                        }
                    } else if ch == "的" {
                        if let c = recCounts["之"], c > 0 {
                            matchedCount += 1
                            recCounts["之"] = c - 1
                        } else if let c = recCounts["の"], c > 0 {
                            matchedCount += 1
                            recCounts["の"] = c - 1
                        }
                    }
                }
                let hitRate = Double(matchedCount) / Double(targetHan.count)
                if hitRate > bestRatio { bestRatio = hitRate }

                if hitRate >= 0.60 {
                    let maxAllowedHan = max(targetHan.count * 3, targetHan.count + 8)
                    if recognizedHan.count <= maxAllowedHan {
                        return LogoTitleVerificationResult(
                            accepted: true,
                            recognizedText: recognizedText,
                            matchedRatio: hitRate,
                            reason: "chinese_title_matched"
                        )
                    } else {
                        sawExcessiveText = true
                    }
                }
            }

            // 1c. Korean Hangul target matching (for K-drama original-language ClearLogo fallback)
            let targetHangul = extractHangulCharacters(from: formNorm)
            let recognizedHangul = extractHangulCharacters(from: recognizedNorm)
            if !targetHangul.isEmpty && !recognizedHangul.isEmpty {
                var recCounts: [Character: Int] = [:]
                for ch in recognizedHangul { recCounts[ch, default: 0] += 1 }
                var matchedCount = 0
                for ch in targetHangul {
                    if let c = recCounts[ch], c > 0 {
                        matchedCount += 1
                        recCounts[ch] = c - 1
                    }
                }
                let hitRate = Double(matchedCount) / Double(targetHangul.count)
                if hitRate > bestRatio { bestRatio = hitRate }
                if hitRate >= 0.60 {
                    let maxAllowed = max(targetHangul.count * 3, targetHangul.count + 8)
                    if recognizedHangul.count <= maxAllowed {
                        return LogoTitleVerificationResult(
                            accepted: true,
                            recognizedText: recognizedText,
                            matchedRatio: hitRate,
                            reason: "korean_title_matched"
                        )
                    } else {
                        sawExcessiveText = true
                    }
                }
            }

            // 2. Latin / English target matching (exact core word match)
            let formBoundary = stripNoisePreservingBoundaries(form)
            let rawTargetTokens = extractLatinTokens(from: formBoundary)
            let meaningfulTokens = filterCoreLatinWords(rawTargetTokens)
            if !meaningfulTokens.isEmpty && !recognizedLatinTokens.isEmpty {
                let exactHits = meaningfulTokens.filter { recognizedLatinTokenSet.contains($0) }.count
                let wordHitRate = Double(exactHits) / Double(meaningfulTokens.count)
                if wordHitRate > bestRatio { bestRatio = wordHitRate }

                let targetLatinCompact = meaningfulTokens.joined()
                let compactRatio: Double
                let compactMatch: Bool
                if meaningfulTokens.count == 1 {
                    let single = meaningfulTokens[0]
                    compactMatch = single.count >= 4
                        && recognizedLatinCompact.contains(single)
                        && recognizedLatinCompact.count <= max(single.count * 3, single.count + 12)
                    compactRatio = compactMatch ? 1.0 : 0.0
                } else {
                    let minCompactLen = meaningfulTokens.count == 2 ? 5 : 6
                    compactMatch = targetLatinCompact.count >= minCompactLen
                        && recognizedLatinCompact.contains(targetLatinCompact)
                        && recognizedLatinCompact.count <= max(targetLatinCompact.count * 3, targetLatinCompact.count + 12)
                    compactRatio = compactMatch ? 1.0 : 0.0
                }
                if compactRatio > bestRatio { bestRatio = compactRatio }

                let tokenCountMatched: Bool
                if meaningfulTokens.count <= 2 {
                    tokenCountMatched = (exactHits == meaningfulTokens.count) || compactMatch
                } else {
                    tokenCountMatched = (exactHits >= 1 && wordHitRate >= 0.60) || compactMatch
                }

                if tokenCountMatched {
                    // Short Title (<= 2 core words) Zero Unknown Extra Word Gate:
                    // Reject corporate/industry/unrelated brand logos (e.g. "FJORD MARITIME" for "Fjord")
                    // if OCR contains any unknown Latin token >= 2 chars outside target titles, stopwords,
                    // numerals/years/season-codes/Roman-numerals, and genuine film/TV qualifiers.
                    if meaningfulTokens.count <= 2 {
                        let exactCompactTitleMatch = recognizedLatinCompact == targetLatinCompact
                            || targetAllCompactForms.contains(recognizedLatinCompact)
                        if !exactCompactTitleMatch,
                           let unknownWord = firstUnknownExtraShortTitleLatinWord(
                               in: recognizedLatinTokens,
                               targetAllLatinTokenSet: targetAllLatinTokenSet,
                               targetAllCompactForms: targetAllCompactForms
                           )
                        {
                            if firstShortTitleUnknownWord == nil {
                                firstShortTitleUnknownWord = unknownWord
                            }
                            continue
                        }
                    }

                    let maxAllowedLatin = max(meaningfulTokens.count * 4, meaningfulTokens.count + 10)
                    if recognizedLatinTokens.count <= maxAllowedLatin {
                        return LogoTitleVerificationResult(
                            accepted: true,
                            recognizedText: recognizedText,
                            matchedRatio: max(wordHitRate, compactRatio),
                            reason: "latin_title_matched"
                        )
                    } else {
                        sawExcessiveText = true
                    }
                }
            }
        }

        let rejectionReason: String
        if let unknownWord = firstShortTitleUnknownWord {
            rejectionReason = "short_title_unknown_extra_word:\(unknownWord)"
        } else if sawExcessiveText {
            rejectionReason = "excessive_non_title_text"
        } else {
            rejectionReason = "title_mismatch"
        }

        return LogoTitleVerificationResult(
            accepted: false,
            recognizedText: recognizedText,
            matchedRatio: bestRatio,
            reason: rejectionReason
        )
    }

    /// Returns `true` when OCR recognized at least two CJK (Han / Kana / Hangul) characters from a
    /// stylized calligraphy logo and 100% of recognized characters belong to a valid target drama title
    /// (zero conflicting outside characters and zero watermark/festival tokens).
    public static func isSubsetZeroConflictCalligraphyMatch(
        recognizedText: String,
        targetTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> Bool {
        let trimmed = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lowerRaw = trimmed.lowercased()
        let rawTargetJoined = ([targetTitle, originalTitle ?? ""] + akaTitles).joined(separator: " ")
        if containsChinesePinyinDiacritic(trimmed) && !containsChinesePinyinDiacritic(rawTargetJoined) {
            return false
        }
        for bad in watermarkBlacklist {
            if lowerRaw.contains(bad) && !rawTargetJoined.lowercased().contains(bad) {
                return false
            }
        }
        for bad in idiomDictionaryBlacklist {
            if lowerRaw.contains(bad) && !rawTargetJoined.lowercased().contains(bad) {
                return false
            }
        }
        let normalizedRec = normalizeForTitleComparison(trimmed)
        let recCjk = extractHanAndKanaCharacters(from: normalizedRec) + extractHangulCharacters(from: normalizedRec)
        guard recCjk.count >= 2 else { return false }

        // Reject if OCR contains unrelated Latin words (>= 3 chars) not present in any target title.
        let recLatinTokens = filterCoreLatinWords(extractLatinTokens(from: stripNoisePreservingBoundaries(trimmed)))

        var candidateForms: [String] = []
        var seen = Set<String>()
        func addForm(_ raw: String?) {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
            if seen.insert(raw).inserted { candidateForms.append(raw) }
            let cleaned = CanonicalTitleCleaner.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty, seen.insert(cleaned).inserted { candidateForms.append(cleaned) }
            if let root = StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: cleaned.isEmpty ? raw : cleaned),
               seen.insert(root).inserted
            {
                candidateForms.append(root)
            }
        }
        addForm(targetTitle)
        addForm(originalTitle)
        for aka in akaTitles { addForm(aka) }

        var allTargetLatinTokens = Set<String>()
        for form in candidateForms {
            allTargetLatinTokens.formUnion(filterCoreLatinWords(extractLatinTokens(from: stripNoisePreservingBoundaries(form))))
        }
        for tok in recLatinTokens where tok.count >= 3 {
            if !allTargetLatinTokens.contains(tok) {
                return false
            }
        }

        for form in candidateForms {
            let formNorm = normalizeForTitleComparison(form)
            let targetCjk = extractHanAndKanaCharacters(from: formNorm) + extractHangulCharacters(from: formNorm)
            guard targetCjk.count >= 2 else { continue }
            var targetSet = Set(targetCjk)
            if targetSet.contains("之") || targetSet.contains("的") || targetSet.contains("の") {
                targetSet.insert("之")
                targetSet.insert("的")
                targetSet.insert("の")
            }
            if recCjk.allSatisfy({ targetSet.contains($0) }) {
                return true
            }
        }
        return false
    }

    /// Runs accurate Apple Vision OCR (`zh-Hans`, `zh-Hant`, `en-US`, and `ja-JP`/`ko-KR` when enabled for
    /// anime / Japanese / Korean titles) on `imageData` composited onto a high-contrast opaque backing
    /// (with dual-polarity retry for dual-tone logos) and enforces `evaluateTitleMatch`.
    /// Fail-closed (`accepted: false`) when Vision is unavailable or errors.
    public static func verify(
        imageData: Data,
        targetTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        includeJapaneseRecognition: Bool = false
    ) -> LogoTitleVerificationResult {
        #if canImport(Vision) && canImport(CoreGraphics) && canImport(ImageIO)
        guard let decoded = decodeForTitleOcr(from: imageData) else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: "",
                matchedRatio: 0.0,
                reason: "ocr_unavailable"
            )
        }

        // Fast-reject single uniform solid blocks/shapes with zero glyph structure (<= 1 alpha run
        // and <= 1 internal contrast edge across all 9 scanlines) before invoking Vision OCR.
        guard decoded.hasGlyphStructure else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: "",
                matchedRatio: 0.0,
                reason: "empty_ocr_no_text"
            )
        }

        let combinedTargets = ([targetTitle, originalTitle ?? ""] + akaTitles).joined(separator: " ")
        let useJapanese = includeJapaneseRecognition || AnimeContextResolver.containsJapaneseKana(combinedTargets)
        let useKorean = !extractHangulCharacters(from: combinedTargets).isEmpty
        let targetNeedsCjk = useJapanese || useKorean || !extractHanCharacters(
            from: normalizeForTitleComparison(combinedTargets)
        ).isEmpty

        let primaryBackingDark = decoded.isLightForeground
        guard let primaryImage = compositeOnBacking(cgImage: decoded.cgImage, darkBacking: primaryBackingDark),
              let primaryText = recognizeAccurateText(
                  in: primaryImage,
                  targetNeedsCjk: targetNeedsCjk,
                  includeJapaneseRecognition: useJapanese,
                  includeKoreanRecognition: useKorean
              )
        else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: "",
                matchedRatio: 0.0,
                reason: "ocr_unavailable"
            )
        }

        let primaryResult = evaluateTitleMatch(
            recognizedText: primaryText,
            targetTitle: targetTitle,
            originalTitle: originalTitle,
            akaTitles: akaTitles
        )
        if primaryResult.accepted
            || primaryResult.reason.hasPrefix("watermark_or_spam_rejected")
            || primaryResult.reason.hasPrefix("corporate_trademark_rejected")
            || primaryResult.reason.hasPrefix("idiom_pinyin_or_dictionary_rejected")
        {
            return primaryResult
        }

        // Skip redundant opposite-polarity pass when foreground luminance already has maximal
        // contrast against the primary backing (pure white >= 205 on charcoal, or pure black <= 50 on off-white).
        let alreadyMaxContrast = (primaryBackingDark && decoded.avgLuminance >= 205.0)
            || (!primaryBackingDark && decoded.avgLuminance <= 50.0)
        if alreadyMaxContrast {
            return primaryResult
        }

        // Second pass on opposite contrast backing for mid-tone, dual-tone, or outlined logos
        if let secondaryImage = compositeOnBacking(cgImage: decoded.cgImage, darkBacking: !primaryBackingDark),
           let secondaryText = recognizeAccurateText(
               in: secondaryImage,
               targetNeedsCjk: targetNeedsCjk,
               includeJapaneseRecognition: useJapanese,
               includeKoreanRecognition: useKorean
           )
        {
            let secondaryResult = evaluateTitleMatch(
                recognizedText: secondaryText,
                targetTitle: targetTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles
            )
            if secondaryResult.accepted {
                return secondaryResult
            }
            if secondaryResult.reason.hasPrefix("watermark_or_spam_rejected")
                || secondaryResult.reason.hasPrefix("corporate_trademark_rejected")
                || secondaryResult.reason.hasPrefix("idiom_pinyin_or_dictionary_rejected")
            {
                return secondaryResult
            }
            if !secondaryText.isEmpty && primaryText.isEmpty {
                return secondaryResult
            }
            // Combine both passes for bi-polar logos where half the glyphs are dark and half are light
            if !primaryText.isEmpty && !secondaryText.isEmpty && primaryText != secondaryText {
                let combinedResult = evaluateTitleMatch(
                    recognizedText: "\(primaryText) \(secondaryText)",
                    targetTitle: targetTitle,
                    originalTitle: originalTitle,
                    akaTitles: akaTitles
                )
                if combinedResult.accepted {
                    return combinedResult
                }
            }
        }

        return primaryResult
        #else
        return LogoTitleVerificationResult(
            accepted: false,
            recognizedText: "",
            matchedRatio: 0.0,
            reason: "ocr_unavailable"
        )
        #endif
    }

    /// Lightweight Vision OCR for authoritative TMDB matched `logos[]`:
    /// extracts text for Simplified-vs-Traditional script selection and watermark/festival laurel
    /// interception while failing open (`""`) on heavy calligraphy / 3D wordmarks.
    /// Untagged solid-box blank graphics with zero horizontal or vertical glyph structure return `("", false)`.
    public static func recognizeLightweightTextForOfficialLogo(
        imageData: Data,
        targetNeedsCjk: Bool = true,
        includeJapaneseRecognition: Bool = false,
        includeKoreanRecognition: Bool = false
    ) -> (recognizedText: String, hasGlyphStructure: Bool) {
        #if canImport(Vision) && canImport(CoreGraphics) && canImport(ImageIO)
        guard let decoded = decodeForTitleOcr(from: imageData) else {
            return ("", false)
        }
        guard decoded.hasGlyphStructure else {
            return ("", false)
        }
        let primaryBackingDark = decoded.isLightForeground
        guard let primaryImage = compositeOnBacking(cgImage: decoded.cgImage, darkBacking: primaryBackingDark) else {
            return ("", true)
        }
        let primaryText = recognizeAccurateText(
            in: primaryImage,
            targetNeedsCjk: targetNeedsCjk,
            includeJapaneseRecognition: includeJapaneseRecognition,
            includeKoreanRecognition: includeKoreanRecognition
        ) ?? ""
        if !primaryText.isEmpty {
            return (primaryText, true)
        }
        let alreadyMaxContrast = (primaryBackingDark && decoded.avgLuminance >= 205.0)
            || (!primaryBackingDark && decoded.avgLuminance <= 50.0)
        if !alreadyMaxContrast,
           let secondaryImage = compositeOnBacking(cgImage: decoded.cgImage, darkBacking: !primaryBackingDark),
           let secondaryText = recognizeAccurateText(
               in: secondaryImage,
               targetNeedsCjk: targetNeedsCjk,
               includeJapaneseRecognition: includeJapaneseRecognition,
               includeKoreanRecognition: includeKoreanRecognition
           ),
           !secondaryText.isEmpty
        {
            return (secondaryText, true)
        }
        return ("", true)
        #else
        return ("", true)
        #endif
    }

    // MARK: - Private Normalization & Vision Helpers

    private static func normalizeHalfwidthKatakanaAndFullwidthAscii(_ raw: String) -> String {
        let scalars = Array(raw.unicodeScalars)
        var out = ""
        out.reserveCapacity(raw.count)
        var i = 0
        while i < scalars.count {
            let v = scalars[i].value
            if (0xFF01...0xFF5E).contains(v), let ascii = UnicodeScalar(v - 0xFEE0) {
                out.unicodeScalars.append(ascii)
                i += 1
            } else if v == 0x3000 {
                out.append(" ")
                i += 1
            } else if (0xFF66...0xFF9F).contains(v) {
                let nextVal: UInt32? = (i + 1 < scalars.count) ? scalars[i + 1].value : nil
                if nextVal == 0xFF9E, let voiced = halfwidthKatakanaDakutenMap[v] {
                    out.append(voiced)
                    i += 2
                } else if nextVal == 0xFF9F, let semiVoiced = halfwidthKatakanaHandakutenMap[v] {
                    out.append(semiVoiced)
                    i += 2
                } else if let mapped = halfwidthKatakanaBaseMap[v] {
                    out.append(mapped)
                    i += 1
                } else {
                    out.unicodeScalars.append(scalars[i])
                    i += 1
                }
            } else {
                out.unicodeScalars.append(scalars[i])
                i += 1
            }
        }
        return out
    }

    private static func normalizeKatakanaToHiragana(_ raw: String) -> String {
        if let hira = raw.applyingTransform(
            StringTransform(rawValue: "Katakana-Hiragana"),
            reverse: false
        ) {
            return hira
        }
        var out = ""
        out.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            if (0x30A1...0x30F6).contains(v), let h = UnicodeScalar(v - 0x60) {
                out.unicodeScalars.append(h)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func applyShinjitaiToSimplified(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for ch in raw {
            if let mapped = shinjitaiToSimplifiedMap[ch] {
                out.append(mapped)
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func normalizeScriptAndCase(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        text = normalizeHalfwidthKatakanaAndFullwidthAscii(text)
        text = normalizeKatakanaToHiragana(text)
        if let simplified = text.applyingTransform(
            StringTransform(rawValue: "Traditional-Simplified"),
            reverse: false
        ) {
            text = simplified
        }
        text = applyShinjitaiToSimplified(text)
        return text.lowercased()
    }

    private static func compactWithoutNoiseStripping(_ raw: String) -> String {
        retainHanKanaAndAsciiAlnum(normalizeScriptAndCase(raw))
    }

    private static func stripNoisePreservingBoundaries(_ raw: String) -> String {
        let cleaned = CanonicalTitleCleaner.clean(raw)
        var text = normalizeScriptAndCase(cleaned.isEmpty ? raw : cleaned)
        guard !text.isEmpty else { return "" }
        for regex in noiseRegexes {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func retainHanKanaAndAsciiAlnum(_ text: String) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x309F).contains(v)
                || (0x30A0...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
                || (0x61...0x7A).contains(v)
                || (0x30...0x39).contains(v)
            {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func extractHanCharacters(from text: String) -> [Character] {
        text.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
        }
    }

    private static func extractKanaCharacters(from text: String) -> [Character] {
        text.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            let v = scalar.value
            return (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v)
        }
    }

    private static func extractHangulCharacters(from text: String) -> [Character] {
        text.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            return (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    private static func extractHanAndKanaCharacters(from text: String) -> [Character] {
        text.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x309F).contains(v)
                || (0x30A0...0x30FF).contains(v)
        }
    }

    private static func extractLatinTokens(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return latinTokenRegex.matches(in: text, range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: text) else { return nil }
            let token = String(text[swiftRange])
            return token.isEmpty ? nil : token
        }
    }

    private static func filterCoreLatinWords(_ tokens: [String]) -> [String] {
        guard !tokens.isEmpty else { return [] }
        let nonStop: [String]
        if tokens.count > 1 {
            let filtered = tokens.filter { !englishStopwords.contains($0) }
            nonStop = filtered.isEmpty ? tokens : filtered
        } else {
            nonStop = tokens
        }
        let multiChar = nonStop.filter { $0.count >= 2 }
        return multiChar.isEmpty ? nonStop : multiChar
    }

    private static func buildCandidateTargetForms(
        targetTitle: String,
        originalTitle: String?,
        akaTitles: [String] = []
    ) -> [String] {
        var forms: [String] = []
        var seen = Set<String>()

        func addForm(_ candidate: String) {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = normalizeForTitleComparison(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            forms.append(trimmed)
        }

        var rawRoots: [String?] = [targetTitle, originalTitle]
        rawRoots.append(contentsOf: akaTitles.prefix(6).map { Optional($0) })
        let roots = rawRoots
            .compactMap { raw -> String? in
                guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !trimmed.isEmpty
                else {
                    return nil
                }
                let cleaned = CanonicalTitleCleaner.clean(trimmed)
                return cleaned.isEmpty ? trimmed : cleaned
            }

        for root in roots {
            addForm(root)
            // Split bilingual / alias segments on common delimiters
            let splitParts = root.components(separatedBy: segmentSplitChars)
            for part in splitParts {
                let normPart = normalizeForTitleComparison(part)
                if normPart.count >= 2 {
                    addForm(part)
                }
            }
            // Extract pure-Han+Kana and pure-Latin sub-segments for mixed titles like "童话继姐妹 STEPS"
            let boundary = stripNoisePreservingBoundaries(root)
            let hanKanaOnly = String(extractHanAndKanaCharacters(from: boundary))
            if hanKanaOnly.count >= 2 {
                addForm(hanKanaOnly)
            }
            let latinTokens = extractLatinTokens(from: boundary)
            if !latinTokens.isEmpty {
                let latinJoined = latinTokens.joined(separator: " ")
                if latinTokens.joined().count >= 2 {
                    addForm(latinJoined)
                }
            }
        }
        return forms
    }

    #if canImport(Vision) && canImport(CoreGraphics) && canImport(ImageIO)
    private static func decodeForTitleOcr(
        from imageData: Data
    ) -> (cgImage: CGImage, isLightForeground: Bool, avgLuminance: Double, hasGlyphStructure: Bool)? {
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        else {
            return nil
        }
        let baseImage: CGImage?
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let pixelWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let pixelHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if max(pixelWidth, pixelHeight) > ocrMaxPixelSize {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: ocrMaxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                baseImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
            } else {
                baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
        } else {
            baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let cgImage = baseImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 8, height >= 8, width <= 2048, height <= 2048 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let rgbaInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: rgbaInfo
                  )
            else {
                return false
            }
            ctx.setBlendMode(.copy)
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        var luminanceSum = 0.0
        var visibleCount = 0
        var hasGlyphStructure = true
        if rendered {
            let total = width * height
            let strideStep = max(1, total / 4096)
            var idx = 0
            while idx < total {
                let off = idx * 4
                let a = pixels[off + 3]
                if a > 40 {
                    let alphaNorm = Double(a) / 255.0
                    let r = min(255.0, Double(pixels[off]) / alphaNorm)
                    let g = min(255.0, Double(pixels[off + 1]) / alphaNorm)
                    let b = min(255.0, Double(pixels[off + 2]) / alphaNorm)
                    luminanceSum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                    visibleCount += 1
                }
                idx += strideStep
            }

            // Conservative scan across 9 horizontal rows: only skip Vision OCR if the image is a
            // completely featureless single solid shape (<= 1 alpha run and <= 1 internal contrast edge).
            var maxAlphaRuns = 0
            var maxContrastEdges = 0
            let sampleRows = 9
            for rowStep in 1...sampleRows {
                let y = min(height - 1, max(0, (height * rowStep) / (sampleRows + 1)))
                let rowOffset = y * bytesPerRow
                var inOpaque = false
                var alphaRuns = 0
                var contrastEdges = 0
                var prevLum: Int = -1
                for x in 0..<width {
                    let off = rowOffset + x * 4
                    let a = pixels[off + 3]
                    let opaque = a > 40
                    if opaque != inOpaque {
                        if opaque { alphaRuns += 1 }
                        inOpaque = opaque
                        prevLum = -1
                    }
                    if opaque {
                        let lum = (Int(pixels[off]) * 77 + Int(pixels[off + 1]) * 150 + Int(pixels[off + 2]) * 29) >> 8
                        if prevLum >= 0 && abs(lum - prevLum) >= 32 {
                            contrastEdges += 1
                        }
                        prevLum = lum
                    }
                }
                if alphaRuns > maxAlphaRuns { maxAlphaRuns = alphaRuns }
                if contrastEdges > maxContrastEdges { maxContrastEdges = contrastEdges }
                if maxAlphaRuns >= 2 || maxContrastEdges >= 2 {
                    break
                }
            }
            // Also probe 5 vertical columns so stacked / two-line / vertical calligraphy logos
            // register glyph structure while single uniform solid rectangles remain featureless.
            if maxAlphaRuns < 2 && maxContrastEdges < 2 {
                let sampleCols = 5
                for colStep in 1...sampleCols {
                    let x = min(width - 1, max(0, (width * colStep) / (sampleCols + 1)))
                    var inOpaque = false
                    var alphaRuns = 0
                    var contrastEdges = 0
                    var prevLum: Int = -1
                    for y in 0..<height {
                        let off = y * bytesPerRow + x * 4
                        let a = pixels[off + 3]
                        let opaque = a > 40
                        if opaque != inOpaque {
                            if opaque { alphaRuns += 1 }
                            inOpaque = opaque
                            prevLum = -1
                        }
                        if opaque {
                            let lum = (Int(pixels[off]) * 77 + Int(pixels[off + 1]) * 150 + Int(pixels[off + 2]) * 29) >> 8
                            if prevLum >= 0 && abs(lum - prevLum) >= 32 {
                                contrastEdges += 1
                            }
                            prevLum = lum
                        }
                    }
                    if alphaRuns > maxAlphaRuns { maxAlphaRuns = alphaRuns }
                    if contrastEdges > maxContrastEdges { maxContrastEdges = contrastEdges }
                    if maxAlphaRuns >= 2 || maxContrastEdges >= 2 {
                        break
                    }
                }
            }
            hasGlyphStructure = (maxAlphaRuns >= 2 || maxContrastEdges >= 2)
        }
        let avgLuminance = visibleCount == 0 ? 255.0 : (luminanceSum / Double(visibleCount))
        let isLightForeground = avgLuminance >= 128.0
        return (cgImage, isLightForeground, avgLuminance, hasGlyphStructure)
    }

    private static func compositeOnBacking(cgImage: CGImage, darkBacking: Bool) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        let pad = 24
        let outW = width + pad * 2
        let outH = height + pad * 2
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let opaqueInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let outCtx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: colorSpace,
            bitmapInfo: opaqueInfo
        ) else {
            return nil
        }
        if darkBacking {
            outCtx.setFillColor(red: 16.0 / 255.0, green: 16.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
        } else {
            outCtx.setFillColor(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 248.0 / 255.0, alpha: 1.0)
        }
        outCtx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        outCtx.setBlendMode(.normal)
        outCtx.draw(cgImage, in: CGRect(x: pad, y: pad, width: width, height: height))
        return outCtx.makeImage()
    }

    private static func recognizeAccurateText(
        in cgImage: CGImage,
        targetNeedsCjk: Bool,
        includeJapaneseRecognition: Bool = false,
        includeKoreanRecognition: Bool = false
    ) -> String? {
        let request = VNRecognizeTextRequest()
        let needsAccurateCjk = targetNeedsCjk || includeJapaneseRecognition || includeKoreanRecognition
        #if targetEnvironment(simulator) || os(macOS)
        request.usesCPUOnly = true
        request.recognitionLevel = needsAccurateCjk ? .accurate : .fast
        request.usesLanguageCorrection = needsAccurateCjk
        #else
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        #endif
        if includeKoreanRecognition {
            request.recognitionLanguages = ["ko-KR", "zh-Hans", "zh-Hant", "en-US"]
        } else if includeJapaneseRecognition {
            request.recognitionLanguages = ["ja-JP", "zh-Hans", "zh-Hant", "en-US"]
        } else if targetNeedsCjk {
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        } else {
            request.recognitionLanguages = ["en-US"]
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        let observations: [VNRecognizedTextObservation] = request.results ?? []
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #endif
}

/// Resolved transparent PNG title logo ready for Hero depth compositing.
public struct StylizedLogoResolved: Equatable, Sendable {
    public let imageData: Data
    public let sourceUrl: String
    public let tier: Int
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(
        imageData: Data,
        sourceUrl: String,
        tier: Int,
        pixelWidth: Int,
        pixelHeight: Int
    ) {
        self.imageData = imageData
        self.sourceUrl = sourceUrl
        self.tier = tier
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public typealias StylizedTitleLogoResult = StylizedLogoResolved

/// Resolves validated transparent PNG title logos via an authoritative staged pipeline:
/// - Tier 1: Direct URL from `SeriesScrapeOverride.logoUrl` or `CmsVideo.logoUrl` (Emby/Jellyfin/Plex/CMS)
/// - Stage A (Authoritative Sources Concurrently — never interrupted by web image scrapers):
///   - Tier 2A: TMDB `/3/{movie|tv}/{id}/images` `logos[]` (with `.svg -> .png` CDN rewrite, user API key,
///     keyless reverse-proxy mirror, or built-in read-only public TMDB web fallback; untagged `iso_639_1 == null`
///     candidates MUST pass `LogoTitleContentVerifier`)
///   - Tier 2B: Bilibili PGC official explicit logo fields ONLY (`title_logo`, `horizontal_logo`, `logo`,
///     `title_img`, `word_logo`; strictly rejects cover/poster/square/badge/`images` fields)
///   - Tier 2C–2F: Tencent Video (with `/x/cover/<cid>.html` 2-hop extraction), iQIYI, and Youku (`titleImg`)
/// - Stage B (Controlled Fallback — ONLY executed when Stage A returns `nil`):
///   - Controlled transparent wide-format logo retrieval (`cn.bing.com`, `strict: true`) where 100% of
///     candidates MUST pass `LogoTitleContentVerifier` OCR title match verification.
/// Privacy space (`isPrivate == true`) strictly stops after Tier 1 and never reads or writes disk cache.
public final class StylizedTitleLogoService: @unchecked Sendable {
    public static let shared = StylizedTitleLogoService()

    public static let cacheSchemaVersionKey = "marco.clearlogo.cache_schema_version"
    public static let currentCacheSchemaVersion = 5
    public static let defaultCacheDirectoryName = "MarcoClearLogos"
    private static let legacyCacheDirectoryName = "MarcoTitleLogos"

    public static let zhWikipediaHost = "zh.wikipedia.org"
    public static let enWikipediaHost = "en.wikipedia.org"
    public static let wikimediaCommonsHost = "commons.wikimedia.org"
    public static let tencentVideoHost = "v.qq.com"
    public static let iqiyiSearchHost = "so.iqiyi.com"
    public static let iqiyiWebHost = "www.iqiyi.com"
    public static let youkuSearchHost = "so.youku.com"
    public static let youkuWebHost = "v.youku.com"

    /// Hedged parallel race authoritative micro-preference window (220ms) and max Bing grace wait (180ms).
    public static let authoritativePriorityWindowSeconds: TimeInterval = 0.22
    public static let bingAuthoritativeGraceWaitSeconds: TimeInterval = 0.18

    /// Regular miss-cache TTL (25s); timeout/network failures never write miss cache, and entering
    /// Detail pages passes `ignoreMissCache: true` so ClearLogo can immediately retry.
    public static let missCacheTtlSeconds: TimeInterval = 25

    private static let maxDownloadBytes = 3 * 1024 * 1024
    private static let maxMemoryEntries = 64
    private static let maxMemoryCostBytes = 16 * 1024 * 1024
    private static let maxBingCandidatesToProbe = 6
    private static let maxBilibiliCandidatesToProbe = 4
    private static let maxTencentCandidatesToProbe = 4
    private static let maxIqiyiCandidatesToProbe = 4
    private static let maxYoukuCandidatesToProbe = 4
    private static let maxWikimediaCandidatesToProbe = 6
    private static let candidateDownloadTimeoutSeconds: TimeInterval = 3.2
    private static let bilibiliBuvidCookie = "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;"
    private static let wikimediaUserAgent = "MarcoMovie/1.0 (iOS Media Client)"

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    private static let seasonStripRegexes: [NSRegularExpression] = [
        try! NSRegularExpression(
            pattern: #"[\s·\-_:：\(\[\（【]*第\s*[一二三四五六七八九十百千万零两0-9]+\s*[季部][\s\)\]\）】]*$"#,
            options: []
        ),
        try! NSRegularExpression(
            pattern: #"[\s·\-_:：\(\[\（【]*(?:Season|Part)\s*0?\d+[\s\)\]\）】]*$"#,
            options: [.caseInsensitive]
        ),
        try! NSRegularExpression(
            pattern: #"[\s·\-_:：\(\[\（【]*S0?[1-9]\d?[\s\)\]\）】]*$"#,
            options: [.caseInsensitive]
        ),
    ]

    /// Derives a season-stripped root drama title by removing trailing `第X季`/`第X部`/`Season X`/
    /// `Part X`/`S01`-`S99` suffixes (e.g. `庆余年第二季` -> `庆余年`, `权力的游戏 S08` -> `权力的游戏`).
    /// Returns `nil` if no season suffix was stripped or the stripped result is empty.
    public static func deriveSeasonStrippedRootTitle(from rawTitle: String) -> String? {
        var current = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else { return nil }
        let original = current
        for _ in 0..<3 {
            var changed = false
            for regex in seasonStripRegexes {
                let range = NSRange(current.startIndex..., in: current)
                let replaced = regex.stringByReplacingMatches(in: current, range: range, withTemplate: "")
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·-_:：/")))
                if !replaced.isEmpty && replaced != current {
                    current = replaced
                    changed = true
                }
            }
            if !changed { break }
        }
        guard !current.isEmpty, current.caseInsensitiveCompare(original) != .orderedSame else {
            return nil
        }
        return current
    }

    private static let subtitleSeparatorRegex = try! NSRegularExpression(
        pattern: #"(?:[:：·•—–|｜]|\s-\s)"#,
        options: []
    )

    /// Strips explicit subtitles following `:`, `：`, `·`, `•`, ` - `, `—`, `–`, `|`, `｜`, or
    /// Chinese `之` (requiring prefix >= 2 Han chars and suffix >= 2 chars so titles such as
    /// `天空之城` / `鬼灭之刃` stay intact). Returns `nil` if no distinct `>= 2` char main title is derived.
    public static func deriveSubtitleStrippedTitle(from rawTitle: String) -> String? {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let trimChars = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "-–—_:：·•|｜/\\,，")
        )

        let parsedCore = CanonicalTitleCleaner.parse(trimmed).coreTitle
            .trimmingCharacters(in: trimChars)
        if parsedCore.count >= 2,
           parsedCore.caseInsensitiveCompare(trimmed) != .orderedSame
        {
            return parsedCore
        }

        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let match = subtitleSeparatorRegex.firstMatch(in: trimmed, options: [], range: range),
           let swiftRange = Range(match.range, in: trimmed)
        {
            let prefix = String(trimmed[..<swiftRange.lowerBound]).trimmingCharacters(in: trimChars)
            if prefix.count >= 2,
               prefix.caseInsensitiveCompare(trimmed) != .orderedSame
            {
                return prefix
            }
        }

        if let zhiIndex = trimmed.firstIndex(of: "之") {
            let prefix = String(trimmed[..<zhiIndex]).trimmingCharacters(in: trimChars)
            let suffixStart = trimmed.index(after: zhiIndex)
            let suffix = String(trimmed[suffixStart...]).trimmingCharacters(in: trimChars)
            let prefixHanCount = prefix.unicodeScalars.filter {
                (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
            }.count
            if prefixHanCount >= 2,
               suffix.count >= 2,
               prefix.caseInsensitiveCompare(trimmed) != .orderedSame
            {
                return prefix
            }
        }

        return nil
    }

    /// Builds an ordered, deduplicated list of secondary TMDB search rescue queries when primary
    /// Chinese TMDB search yields empty results or empty `logos[]`:
    /// subtitle-stripped title -> season-stripped root -> explicit/Douban `originalTitle` ->
    /// Douban `canonicalTitle` -> Latin/alternate `akaTitles`.
    public static func buildTmdbRescueQueryTitles(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        doubanMetadata: DoubanFastMetadataResult? = nil
    ) -> [String] {
        let primaryTrimmed = cleanedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var seenNormalized = Set<String>()
        if !primaryTrimmed.isEmpty {
            seenNormalized.insert(primaryTrimmed.lowercased())
            let normKey = CuratedDiscoveryService.normalizeMatchKey(primaryTrimmed)
            if !normKey.isEmpty {
                seenNormalized.insert(normKey)
            }
        }

        var results: [String] = []
        func appendIfNovel(_ raw: String?) {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  trimmed.count >= 2
            else {
                return
            }
            let lower = trimmed.lowercased()
            let normKey = CuratedDiscoveryService.normalizeMatchKey(trimmed)
            if seenNormalized.contains(lower) || (!normKey.isEmpty && seenNormalized.contains(normKey)) {
                return
            }
            seenNormalized.insert(lower)
            if !normKey.isEmpty {
                seenNormalized.insert(normKey)
            }
            results.append(trimmed)
        }

        if let subtitleStripped = deriveSubtitleStrippedTitle(from: primaryTrimmed) {
            appendIfNovel(subtitleStripped)
            if let seasonFromSub = deriveSeasonStrippedRootTitle(from: subtitleStripped) {
                appendIfNovel(seasonFromSub)
            }
        }
        if let seasonStripped = deriveSeasonStrippedRootTitle(from: primaryTrimmed) {
            appendIfNovel(seasonStripped)
            if let subFromSeason = deriveSubtitleStrippedTitle(from: seasonStripped) {
                appendIfNovel(subFromSeason)
            }
        }
        appendIfNovel(originalTitle)
        if let orig = originalTitle {
            appendIfNovel(deriveSubtitleStrippedTitle(from: orig))
        }
        appendIfNovel(doubanMetadata?.originalTitle)
        if let dOrig = doubanMetadata?.originalTitle {
            appendIfNovel(deriveSubtitleStrippedTitle(from: dOrig))
        }
        appendIfNovel(doubanMetadata?.canonicalTitle)
        if let dCanon = doubanMetadata?.canonicalTitle {
            appendIfNovel(deriveSubtitleStrippedTitle(from: dCanon))
        }

        let allAkas = akaTitles + (doubanMetadata?.akaTitles ?? [])
        let latinAkas = allAkas.filter { title in
            let asciiLetters = title.unicodeScalars.filter {
                (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
            }.count
            return asciiLetters >= 2
        }
        for aka in latinAkas {
            appendIfNovel(aka)
        }
        for aka in allAkas {
            appendIfNovel(aka)
        }
        return results
    }

    private static let bingCardRegex = try! NSRegularExpression(
        pattern: #"m=(?:"(\{[^"]*?\})"|'(\{[^']*?\})')"#,
        options: []
    )
    private static let bingMurlRegex = try! NSRegularExpression(
        pattern: #""murl"\s*:\s*"(https?:[^"]+)""#,
        options: [.caseInsensitive]
    )
    private static let bingTurlRegex = try! NSRegularExpression(
        pattern: #""turl"\s*:\s*"(https?:[^"]+)""#,
        options: [.caseInsensitive]
    )
    private static let domesticOfficialLogoJsonFieldRegex = try! NSRegularExpression(
        pattern: #""(image_title|title_logo|name_pic|title_img|logo_url|title_pic|titleImg|titleLogo|imageTitle|logoUrl|namePic|logo)"\s*:\s*"((?:https?:)?\\?/\\?/[^"\\]*(?:\\.[^"\\]*)*)""#,
        options: [.caseInsensitive]
    )
    private static let domesticOfficialTitleFieldRegex = try! NSRegularExpression(
        pattern: #""(?:title|name|albumName|docName|c_title|title_name|main_title|album_name|sub_title|series_name|showName|show_name|videoName)"\s*:\s*"([^"\\]*(?:\\.[^"\\]*)*)""#,
        options: [.caseInsensitive]
    )
    private static let tencentCoverLinkRegex = try! NSRegularExpression(
        pattern: #"(?:https?:)?\\?/\\?/v\.qq\.com\\?/x\\?/cover\\?/([a-zA-Z0-9]{8,24})(?:\\?/[a-zA-Z0-9_-]+)?\.html|["'](?:\\?/)?x\\?/cover\\?/([a-zA-Z0-9]{8,24})(?:\\?/[a-zA-Z0-9_-]+)?\.html["']"#,
        options: [.caseInsensitive]
    )
    private static let domesticOfficialLogoImgTagRegex = try! NSRegularExpression(
        pattern: #"<img\b[^>]*(?:class\s*=\s*["'][^"']*(?:title[_-]?logo|name[_-]?pic|image[_-]?title|logo[_-]?img)[^"']*["']|data-logo[^>]*)[^>]*>"#,
        options: [.caseInsensitive]
    )
    private static let htmlImgSrcAttrRegex = try! NSRegularExpression(
        pattern: #"(?:data-original|data-src|src)\s*=\s*["']((?:https?:)?//[^"'\s>]+)["']"#,
        options: [.caseInsensitive]
    )
    private static let htmlImgAltAttrRegex = try! NSRegularExpression(
        pattern: #"(?:alt|title)\s*=\s*["']([^"']+)["']"#,
        options: [.caseInsensitive]
    )
    private static let yearRegex = try! NSRegularExpression(
        pattern: #"((?:19|20)\d{2})"#,
        options: []
    )
    private static let htmlTagRegex = try! NSRegularExpression(
        pattern: #"<[^>]+>"#,
        options: []
    )
    private static let dcTokenRegex = try! NSRegularExpression(
        pattern: #"\bdc\b"#,
        options: [.caseInsensitive]
    )

    private struct DiskLogoMeta: Codable {
        let sourceUrl: String
        let tier: Int
        let pixelWidth: Int
        let pixelHeight: Int
        let resolvedYear: String?
    }

    private final class CachedLogoBox: @unchecked Sendable {
        let resolved: StylizedLogoResolved
        let resolvedYear: String

        init(resolved: StylizedLogoResolved, resolvedYear: String) {
            self.resolved = resolved
            self.resolvedYear = resolvedYear
        }
    }

    private struct CacheKeySet: Sendable {
        let primaryKey: String
        let titleKey: String
        let yearlessKey: String
        let effectiveYear: String
        let hasDirectUrl: Bool
        let wantMotionComic: Bool
        let isAnime: Bool
    }

    public struct DoubanFastMetadataResult: Equatable, Hashable, Sendable {
        public let subjectId: String
        public let canonicalTitle: String
        public let originalTitle: String
        public let akaTitles: [String]
        public let year: String
        public let area: String
        public let genres: String
        public let directors: String
        public let actors: String
        public let intro: String
        public let rating: Double?
        public let hdPosterUrl: String

        public init(
            subjectId: String,
            canonicalTitle: String,
            originalTitle: String = "",
            akaTitles: [String] = [],
            year: String = "",
            area: String = "",
            genres: String = "",
            directors: String = "",
            actors: String = "",
            intro: String = "",
            rating: Double? = nil,
            hdPosterUrl: String = ""
        ) {
            self.subjectId = subjectId
            self.canonicalTitle = canonicalTitle
            self.originalTitle = originalTitle
            self.akaTitles = akaTitles
            self.year = year
            self.area = area
            self.genres = genres
            self.directors = directors
            self.actors = actors
            self.intro = intro
            self.rating = rating
            self.hdPosterUrl = hdPosterUrl
        }
    }

    private struct DomesticLogoCandidate: Sendable {
        let url: String
        let titleMatchScore: Int
    }

    private struct BilibiliMatchedSeason: Sendable {
        let seasonId: String
        let titleMatchScore: Int
        let totalScore: Int
        let isBangumi: Bool
    }

    private struct DomesticLogoProbeBatch: Sendable {
        let candidates: [DomesticLogoCandidate]
        let matchedSeasons: [BilibiliMatchedSeason]
        var bilibiliSeasonId: String? { matchedSeasons.first?.seasonId }
        var urls: [String] { candidates.map(\.url) }
    }

    // MARK: - Zero-VPN Douban Canonical / Original Title Fast Metadata Bridge

    private static let doubanFastMetaLock = NSLock()
    private static var doubanFastMetaCache: [String: (result: DoubanFastMetadataResult, storedAt: Date)] = [:]
    private static let doubanFastMetaTtlSeconds: TimeInterval = 3600

    private static func doubanFastMetaCacheKey(title: String, year: String?) -> String {
        let clean = CanonicalTitleCleaner.clean(title)
        let norm = CuratedDiscoveryService.normalizeMatchKey(clean.isEmpty ? title : clean)
        guard !norm.isEmpty else { return "" }
        let y = extractFourDigitYear(year ?? "")
        return "\(norm)|\(y)"
    }

    public static func cachedDoubanFastMetadata(title: String, year: String? = nil) -> DoubanFastMetadataResult? {
        let exactKey = doubanFastMetaCacheKey(title: title, year: year)
        let yearlessKey = doubanFastMetaCacheKey(title: title, year: nil)
        guard !yearlessKey.isEmpty else { return nil }
        let now = Date()
        doubanFastMetaLock.lock()
        defer { doubanFastMetaLock.unlock() }
        if !exactKey.isEmpty, let entry = doubanFastMetaCache[exactKey],
           now.timeIntervalSince(entry.storedAt) < doubanFastMetaTtlSeconds
        {
            return entry.result
        }
        if let entry = doubanFastMetaCache[yearlessKey],
           now.timeIntervalSince(entry.storedAt) < doubanFastMetaTtlSeconds
        {
            let requestedYear = extractFourDigitYear(year ?? "")
            if requestedYear.isEmpty || entry.result.year.isEmpty || entry.result.year == requestedYear {
                return entry.result
            }
        }
        return nil
    }

    public static func storeDoubanFastMetadata(
        _ result: DoubanFastMetadataResult,
        forTitle queryTitle: String,
        year: String? = nil
    ) {
        let now = Date()
        let entry = (result: result, storedAt: now)
        var keys: [String] = [
            doubanFastMetaCacheKey(title: queryTitle, year: year),
            doubanFastMetaCacheKey(title: queryTitle, year: nil),
            doubanFastMetaCacheKey(title: result.canonicalTitle, year: result.year),
            doubanFastMetaCacheKey(title: result.canonicalTitle, year: nil),
        ]
        for aka in result.akaTitles.prefix(6) {
            keys.append(doubanFastMetaCacheKey(title: aka, year: result.year))
            keys.append(doubanFastMetaCacheKey(title: aka, year: nil))
        }
        doubanFastMetaLock.lock()
        if doubanFastMetaCache.count > 512 {
            doubanFastMetaCache.removeAll()
        }
        for key in keys where !key.isEmpty {
            doubanFastMetaCache[key] = entry
        }
        doubanFastMetaLock.unlock()
    }

    public static func clearDoubanFastMetadataCache() {
        doubanFastMetaLock.lock()
        doubanFastMetaCache.removeAll()
        doubanFastMetaLock.unlock()
    }

    /// Parses a Douban Rexxar `/api/v2/movie|tv/{id}` JSON payload into `DoubanFastMetadataResult`
    /// extracting canonical title, `original_title`, `aka` aliases, `year`, `countries` (`area`),
    /// genres, cast/crew, rating, intro, and upgraded HD poster URL.
    public static func parseDoubanRexxarDetail(
        _ data: Data,
        subjectId: String,
        fallbackYear: String = ""
    ) -> DoubanFastMetadataResult? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let canonicalTitle = ((dict["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !canonicalTitle.isEmpty else { return nil }

        let rawOriginal = ((dict["original_title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let originalTitle: String = (rawOriginal.lowercased() == canonicalTitle.lowercased()) ? "" : rawOriginal

        let akaRaw: [String] = (dict["aka"] as? [String]) ?? []
        let akaTitles = akaRaw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let rawYear = (dict["year"] as? String)
            ?? (dict["year"] as? NSNumber)?.stringValue
            ?? fallbackYear
        let yearStr = extractFourDigitYear(rawYear)
        let countries = ((dict["countries"] as? [String]) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " / ")
        let genres = ((dict["genres"] as? [String]) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " / ")
        let directors = ((dict["directors"] as? [[String: Any]]) ?? [])
            .compactMap { ($0["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: ", ")
        let actors = ((dict["actors"] as? [[String: Any]]) ?? [])
            .compactMap { ($0["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(4)
            .joined(separator: ", ")
        let intro = ((dict["intro"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let scoreVal = ((dict["rating"] as? [String: Any])?["value"] as? NSNumber)?.doubleValue

        let picMap = dict["pic"] as? [String: Any]
        let rawPoster = ((picMap?["large"] as? String)
            ?? (dict["cover_url"] as? String)
            ?? (picMap?["normal"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hdPoster = CuratedDiscoveryService.normalizeDoubanImageUrl(rawPoster)

        return DoubanFastMetadataResult(
            subjectId: subjectId,
            canonicalTitle: canonicalTitle,
            originalTitle: originalTitle,
            akaTitles: akaTitles,
            year: yearStr,
            area: countries,
            genres: genres,
            directors: directors,
            actors: actors,
            intro: intro,
            rating: (scoreVal ?? 0) > 0 ? scoreVal : nil,
            hdPosterUrl: hdPoster
        )
    }

    /// Evaluates match strength of a Douban subject against `targetTitle` using official title,
    /// `originalTitle`, `aka` aliases (e.g. `被杀的那天` -> `诱拐之日`), and 4-char `之`/`的` equivalence.
    public static func doubanMetadataMatchScore(
        targetTitle: String,
        canonicalTitle: String,
        originalTitle: String = "",
        akaTitles: [String] = []
    ) -> Int {
        let cleanTarget = CanonicalTitleCleaner.clean(targetTitle)
        let effectiveTarget = cleanTarget.isEmpty ? targetTitle : cleanTarget
        var best = max(
            CuratedDiscoveryService.titleMatchScore(targetTitle: effectiveTarget, candidateTitle: canonicalTitle),
            originalTitle.isEmpty ? 0 : CuratedDiscoveryService.titleMatchScore(targetTitle: effectiveTarget, candidateTitle: originalTitle)
        )
        for aka in akaTitles {
            let akaClean = CanonicalTitleCleaner.clean(aka)
            let s1 = CuratedDiscoveryService.titleMatchScore(targetTitle: effectiveTarget, candidateTitle: aka)
            let s2 = akaClean.isEmpty ? 0 : CuratedDiscoveryService.titleMatchScore(targetTitle: effectiveTarget, candidateTitle: akaClean)
            best = max(best, max(s1, s2))
        }
        return best
    }

    /// Zero-VPN Douban fast metadata bridge resolving official `canonicalTitle` (including `aka` alias
    /// resolution such as `被杀的那天` -> `诱拐之日` and `之`/`的` equivalence `神之乐团` -> `神的乐团`),
    /// `originalTitle` (such as `后室` -> `Backrooms`), `year`, `area`, cast/crew, and HD poster URL.
    public static func resolveDoubanFastMetadata(
        title: String,
        year: String? = nil,
        subjectIdHint: String? = nil,
        session: URLSession? = nil,
        timeoutSeconds: TimeInterval = 3.2
    ) async -> DoubanFastMetadataResult? {
        let cleanTitle = CanonicalTitleCleaner.clean(title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        let extractedYear = extractFourDigitYear(year ?? "")
            .isEmpty ? (CanonicalTitleCleaner.extractYear(from: title, fallbackYear: year) ?? "") : extractFourDigitYear(year ?? "")

        if session == nil, let cached = cachedDoubanFastMetadata(title: cleanTitle, year: extractedYear) {
            return cached
        }

        let targetSession = session ?? sharedApiSession
        let safeTimeout = max(0.8, min(timeoutSeconds, 6.0))
        let mobileUA =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

        func fetchRexxarDetail(sid: String, fallbackYear: String) async -> DoubanFastMetadataResult? {
            for mediaKind in ["movie", "tv"] {
                if Task.isCancelled { return nil }
                guard let detailUrl = URL(string: "https://m.douban.com/rexxar/api/v2/\(mediaKind)/\(sid)") else { continue }
                var req = URLRequest(url: detailUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: safeTimeout)
                req.httpMethod = "GET"
                req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
                req.setValue("https://m.douban.com/movie/subject/\(sid)/", forHTTPHeaderField: "Referer")
                req.setValue("https://m.douban.com", forHTTPHeaderField: "Origin")
                req.setValue("application/json", forHTTPHeaderField: "Accept")

                guard let (data, resp) = try? await targetSession.marcoData(for: req),
                      let http = resp as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let parsed = parseDoubanRexxarDetail(data, subjectId: sid, fallbackYear: fallbackYear)
                else {
                    continue
                }
                return parsed
            }
            return nil
        }

        if let hint = subjectIdHint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !hint.isEmpty, hint.allSatisfy(\.isNumber)
        {
            if let direct = await fetchRexxarDetail(sid: hint, fallbackYear: extractedYear) {
                storeDoubanFastMetadata(direct, forTitle: cleanTitle, year: extractedYear)
                return direct
            }
        }

        guard let encoded = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              !encoded.isEmpty,
              let suggestUrl = URL(string: "https://movie.douban.com/j/subject_suggest?q=\(encoded)")
        else {
            return nil
        }

        var suggestReq = URLRequest(url: suggestUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: safeTimeout)
        suggestReq.httpMethod = "GET"
        suggestReq.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        suggestReq.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        suggestReq.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (suggestData, suggestResp) = try? await targetSession.marcoData(for: suggestReq),
              !Task.isCancelled,
              let suggestHttp = suggestResp as? HTTPURLResponse,
              (200...299).contains(suggestHttp.statusCode),
              let list = (try? JSONSerialization.jsonObject(with: suggestData)) as? [[String: Any]],
              !list.isEmpty
        else {
            return nil
        }

        let targetYearInt = Int(extractedYear.prefix(4))
        var bestDirectScore = 0
        var bestDirectId: String?
        var bestDirectYear = extractedYear
        var aliasProbeCandidates: [(sid: String, year: String)] = []

        for item in list.prefix(6) {
            let candTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let candSub = (item["sub_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let itemId = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !itemId.isEmpty else { continue }
            let cyStr = (item["year"] as? String) ?? (item["year"] as? NSNumber)?.stringValue ?? ""
            if aliasProbeCandidates.count < 2 {
                aliasProbeCandidates.append((sid: itemId, year: cyStr))
            }

            let tScore = CuratedDiscoveryService.titleMatchScore(targetTitle: cleanTitle, candidateTitle: candTitle)
            let sScore = candSub.isEmpty ? 0 : CuratedDiscoveryService.titleMatchScore(targetTitle: cleanTitle, candidateTitle: candSub)
            var score = max(tScore, sScore)
            guard score >= 60 else { continue }
            if let ty = targetYearInt, let cy = Int(cyStr.prefix(4)) {
                if ty == cy { score += 25 } else if abs(ty - cy) > 2 { score -= 15 }
            }
            if score > bestDirectScore {
                bestDirectScore = score
                bestDirectId = itemId
                bestDirectYear = cyStr.isEmpty ? extractedYear : cyStr
            }
        }

        if let sid = bestDirectId, bestDirectScore >= 60 {
            if let detail = await fetchRexxarDetail(sid: sid, fallbackYear: bestDirectYear) {
                storeDoubanFastMetadata(detail, forTitle: cleanTitle, year: extractedYear)
                return detail
            }
            return nil
        }

        // Alias (`aka`) rescue: Douban search ranks alias queries (e.g. `被杀的那天` -> `诱拐之日`) at the top
        // even though `subject_suggest` only returns the canonical title. Verify via Rexxar `aka` array!
        for cand in aliasProbeCandidates {
            if Task.isCancelled { return nil }
            guard let detail = await fetchRexxarDetail(sid: cand.sid, fallbackYear: cand.year) else { continue }
            let aliasScore = doubanMetadataMatchScore(
                targetTitle: cleanTitle,
                canonicalTitle: detail.canonicalTitle,
                originalTitle: detail.originalTitle,
                akaTitles: detail.akaTitles
            )
            if aliasScore >= 80 {
                storeDoubanFastMetadata(detail, forTitle: cleanTitle, year: extractedYear)
                return detail
            }
        }
        return nil
    }

    private final class CoalescedLogoEntry: @unchecked Sendable {
        let primaryKey: String
        let effectiveYear: String
        private let lock = NSLock()
        private var completed = false
        private var abandoned = false
        private var result: StylizedLogoResolved?
        private var activeCallers = 1
        private var waiters: [(id: UUID, continuation: CheckedContinuation<StylizedLogoResolved?, Never>)] = []
        private var cancelledWaiterIds: Set<UUID> = []
        private var task: Task<Void, Never>?

        init(primaryKey: String, effectiveYear: String) {
            self.primaryKey = primaryKey
            self.effectiveYear = effectiveYear
        }

        func isYearCompatible(with requestedYear: String) -> Bool {
            effectiveYear.isEmpty || requestedYear.isEmpty || effectiveYear == requestedYear
        }

        func tryJoin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !abandoned else { return false }
            activeCallers += 1
            return true
        }

        func start(_ work: @escaping @Sendable () async -> StylizedLogoResolved?) {
            let launched = Task<Void, Never> { [weak self] in
                let value = await work()
                self?.finish(with: value)
            }
            lock.lock()
            if completed || abandoned {
                lock.unlock()
                launched.cancel()
            } else {
                task = launched
                lock.unlock()
            }
        }

        func finish(with value: StylizedLogoResolved?) {
            lock.lock()
            guard !completed else {
                lock.unlock()
                return
            }
            completed = true
            result = value
            let pending = waiters
            waiters.removeAll()
            activeCallers = max(0, activeCallers - pending.count)
            task = nil
            lock.unlock()
            for waiter in pending {
                waiter.continuation.resume(returning: value)
            }
        }

        func cancelAll() {
            lock.lock()
            abandoned = true
            let activeTask = task
            task = nil
            let wasCompleted = completed
            completed = true
            let pending = waiters
            waiters.removeAll()
            activeCallers = 0
            lock.unlock()
            activeTask?.cancel()
            if !wasCompleted {
                for waiter in pending {
                    waiter.continuation.resume(returning: nil)
                }
            }
        }

        func wait() async -> StylizedLogoResolved? {
            let waiterId = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<StylizedLogoResolved?, Never>) in
                    lock.lock()
                    if completed {
                        let val = result
                        activeCallers = max(0, activeCallers - 1)
                        lock.unlock()
                        cont.resume(returning: val)
                        return
                    }
                    if cancelledWaiterIds.remove(waiterId) != nil || Task.isCancelled {
                        activeCallers = max(0, activeCallers - 1)
                        var taskToCancel: Task<Void, Never>?
                        if activeCallers == 0 {
                            abandoned = true
                            taskToCancel = task
                            task = nil
                        }
                        lock.unlock()
                        taskToCancel?.cancel()
                        cont.resume(returning: nil)
                        return
                    }
                    waiters.append((waiterId, cont))
                    lock.unlock()
                }
            } onCancel: {
                self.cancelWaiter(id: waiterId)
            }
        }

        private func cancelWaiter(id: UUID) {
            lock.lock()
            if let idx = waiters.firstIndex(where: { $0.id == id }) {
                let removed = waiters.remove(at: idx)
                activeCallers = max(0, activeCallers - 1)
                var taskToCancel: Task<Void, Never>?
                if activeCallers == 0 && !completed {
                    abandoned = true
                    taskToCancel = task
                    task = nil
                }
                lock.unlock()
                removed.continuation.resume(returning: nil)
                taskToCancel?.cancel()
                return
            }
            if !completed {
                cancelledWaiterIds.insert(id)
            }
            lock.unlock()
        }
    }

    private let lock = NSLock()
    private let diskReadQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.clearlogo.diskread",
        qos: .userInitiated
    )
    private let diskWriteQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.clearlogo.diskwrite",
        qos: .utility
    )
    private let publicMemoryCache: NSCache<NSString, CachedLogoBox> = {
        let cache = NSCache<NSString, CachedLogoBox>()
        cache.countLimit = StylizedTitleLogoService.maxMemoryEntries
        cache.totalCostLimit = StylizedTitleLogoService.maxMemoryCostBytes
        return cache
    }()
    private let privateMemoryCache: NSCache<NSString, CachedLogoBox> = {
        let cache = NSCache<NSString, CachedLogoBox>()
        cache.countLimit = StylizedTitleLogoService.maxMemoryEntries
        cache.totalCostLimit = StylizedTitleLogoService.maxMemoryCostBytes
        return cache
    }()
    private final class OriginalTitleBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?

        func recordIfEmpty(_ candidate: String?) {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { return }
            lock.lock()
            if stored == nil {
                stored = trimmed
            }
            lock.unlock()
        }

        var value: String? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    /// Actor-isolated reachability circuit breaker for Wikimedia / Wikipedia hosts:
    /// trips for 5 minutes after 2 consecutive network/timeout/TLS failures so zero-VPN
    /// mainland networks skip blocked Wikimedia hosts without repeated stalls.
    private actor WikimediaCircuitBreaker {
        private static let failureThreshold = 2
        private static let cooldownSeconds: TimeInterval = 300

        private var wikimediaConsecutiveNetworkFailures: Int = 0
        private var wikimediaUnreachableUntil: Date?
        private var appliedResetGeneration: UInt64 = 0

        private func syncGeneration(_ generation: UInt64) {
            if generation != appliedResetGeneration {
                appliedResetGeneration = generation
                wikimediaConsecutiveNetworkFailures = 0
                wikimediaUnreachableUntil = nil
            }
        }

        func canAttempt(generation: UInt64, now: Date = Date()) -> Bool {
            syncGeneration(generation)
            if let until = wikimediaUnreachableUntil {
                if now < until {
                    return false
                }
                wikimediaUnreachableUntil = nil
                wikimediaConsecutiveNetworkFailures = 0
            }
            return true
        }

        func recordSuccess(generation: UInt64) {
            syncGeneration(generation)
            wikimediaConsecutiveNetworkFailures = 0
            wikimediaUnreachableUntil = nil
        }

        func recordNetworkFailure(generation: UInt64, now: Date = Date()) {
            syncGeneration(generation)
            wikimediaConsecutiveNetworkFailures += 1
            if wikimediaConsecutiveNetworkFailures >= Self.failureThreshold {
                wikimediaUnreachableUntil = now.addingTimeInterval(Self.cooldownSeconds)
            }
        }

        func reset(generation: UInt64) {
            appliedResetGeneration = generation
            wikimediaConsecutiveNetworkFailures = 0
            wikimediaUnreachableUntil = nil
        }
    }

    private let wikimediaBreaker = WikimediaCircuitBreaker()
    private var wikimediaResetGeneration: UInt64 = 0

    private struct BackgroundTmdbRefreshEntry {
        let id: UUID
        let refreshTask: Task<Void, Never>
        let tmdbTask: Task<StylizedLogoResolved?, Never>
    }

    private var missCache: [String: Date] = [:]
    private var lastObservedTmdbConfigSignature: String?
    private var inFlightResolutions: [String: CoalescedLogoEntry] = [:]
    private var backgroundTmdbRefreshTasks: [String: BackgroundTmdbRefreshEntry] = [:]
    private var hasWarmedBingCookie: Bool = false
    private var diskFilenameIndex: Set<String>?
    private var diskIndexGeneration: UInt64 = 0
    private let diskCacheDirectory: URL?

    private func currentWikimediaResetGeneration() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return wikimediaResetGeneration
    }

    private final class SessionPoolBox: @unchecked Sendable {
        private let lock = NSLock()
        private var apiSession: URLSession
        private var bingSession: URLSession
        private var transitionToken: UUID?

        init() {
            self.apiSession = Self.makeApiSession()
            self.bingSession = Self.makeBingSession()
            self.transitionToken = NetworkPathTransitionCoordinator.shared.registerTransitionHandler { [weak self] _ in
                self?.rotate()
            }
        }

        deinit {
            if let token = transitionToken {
                NetworkPathTransitionCoordinator.shared.unregisterTransitionHandler(token)
            }
        }

        private static func makeApiSession() -> URLSession {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 15
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
            return URLSession(configuration: cfg)
        }

        private static func makeBingSession() -> URLSession {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 6
            cfg.timeoutIntervalForResource = 12
            cfg.httpShouldSetCookies = true
            cfg.httpCookieAcceptPolicy = .always
            if cfg.httpCookieStorage == nil {
                cfg.httpCookieStorage = HTTPCookieStorage()
            }
            return URLSession(configuration: cfg)
        }

        func currentApiSession() -> URLSession {
            lock.lock()
            defer { lock.unlock() }
            return apiSession
        }

        func currentBingSession() -> URLSession {
            lock.lock()
            defer { lock.unlock() }
            return bingSession
        }

        func rotate() {
            lock.lock()
            let oldApi = apiSession
            let oldBing = bingSession
            apiSession = Self.makeApiSession()
            bingSession = Self.makeBingSession()
            lock.unlock()
            oldApi.marcoCancelTasksAndGracefullyInvalidate()
            oldBing.marcoCancelTasksAndGracefullyInvalidate()
        }
    }

    private static let sharedSessionPool = SessionPoolBox()
    private var networkTransitionToken: UUID?

    private static var sharedApiSession: URLSession {
        sharedSessionPool.currentApiSession()
    }

    private static var sharedBingSession: URLSession {
        sharedSessionPool.currentBingSession()
    }

    /// Atomically rotates shared API & Bing `URLSession` pools and cancels stalled connections.
    public static func rotateSharedNetworkSessions() {
        sharedSessionPool.rotate()
    }

    public static var sharedApiSessionIdentityForTesting: ObjectIdentifier {
        ObjectIdentifier(sharedSessionPool.currentApiSession())
    }

    public static var sharedBingSessionIdentityForTesting: ObjectIdentifier {
        ObjectIdentifier(sharedSessionPool.currentBingSession())
    }

    /// Rotates network sessions and clears negative miss cache so logos retry cleanly after VPN/network switch.
    public func rotateNetworkSessions() {
        Self.rotateSharedNetworkSessions()
        lock.lock()
        missCache.removeAll()
        hasWarmedBingCookie = false
        wikimediaResetGeneration &+= 1
        let resetGen = wikimediaResetGeneration
        lock.unlock()
        let breaker = wikimediaBreaker
        Task {
            await breaker.reset(generation: resetGen)
        }
    }

    public init(cacheDirectory: URL? = nil, userDefaults: UserDefaults = .standard) {
        let resolvedDir: URL?
        if let custom = cacheDirectory {
            resolvedDir = custom
        } else if let cachesRoot = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first
        {
            let currentDir = cachesRoot.appendingPathComponent(Self.defaultCacheDirectoryName, isDirectory: true)
            let legacyDir = cachesRoot.appendingPathComponent(Self.legacyCacheDirectoryName, isDirectory: true)
            Self.migrateCacheDirectoryIfNeeded(
                directories: [currentDir, legacyDir],
                userDefaults: userDefaults
            )
            resolvedDir = currentDir
        } else {
            resolvedDir = nil
        }
        self.diskCacheDirectory = resolvedDir

        self.networkTransitionToken = NetworkPathTransitionCoordinator.shared.registerTransitionHandler { [weak self] _ in
            guard let self = self else { return }
            self.lock.lock()
            self.missCache.removeAll()
            self.hasWarmedBingCookie = false
            self.wikimediaResetGeneration &+= 1
            let resetGen = self.wikimediaResetGeneration
            self.lock.unlock()
            let breaker = self.wikimediaBreaker
            Task {
                await breaker.reset(generation: resetGen)
            }
        }

        if let dir = resolvedDir {
            let generation: UInt64 = 0
            diskWriteQueue.async { [weak self] in
                guard let self = self else { return }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                let pngSet = Set(names.filter { $0.hasSuffix(".png") })
                self.lock.lock()
                if self.diskIndexGeneration == generation {
                    if let existing = self.diskFilenameIndex {
                        self.diskFilenameIndex = existing.union(pngSet)
                    } else {
                        self.diskFilenameIndex = pngSet
                    }
                }
                self.lock.unlock()
            }
        }
    }

    deinit {
        if let token = networkTransitionToken {
            NetworkPathTransitionCoordinator.shared.unregisterTransitionHandler(token)
        }
        lock.lock()
        let bgRefreshes = Array(backgroundTmdbRefreshTasks.values)
        backgroundTmdbRefreshTasks.removeAll()
        lock.unlock()
        for entry in bgRefreshes {
            entry.refreshTask.cancel()
            entry.tmdbTask.cancel()
        }
    }

    // MARK: - Cache Schema Migration & Management

    /// Migrates ClearLogo disk cache directories when `marco.clearlogo.cache_schema_version < 3`:
    /// removes all stale cached logos from all specified directories (e.g. `MarcoClearLogos` and
    /// legacy `MarcoTitleLogos`), recreates the primary directory (`directories.first`), and persists
    /// `currentCacheSchemaVersion` (`3`) to `userDefaults`. Returns `true` if migration ran.
    @discardableResult
    public static func migrateCacheDirectoryIfNeeded(
        directories: [URL],
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        let storedVersion = userDefaults.integer(forKey: Self.cacheSchemaVersionKey)
        guard storedVersion < Self.currentCacheSchemaVersion else {
            return false
        }
        let fm = FileManager.default
        for dir in directories {
            if fm.fileExists(atPath: dir.path) {
                if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for entry in entries {
                        try? fm.removeItem(at: entry)
                    }
                }
                try? fm.removeItem(at: dir)
            }
        }
        if let primaryDir = directories.first {
            try? fm.createDirectory(at: primaryDir, withIntermediateDirectories: true)
        }
        userDefaults.set(Self.currentCacheSchemaVersion, forKey: Self.cacheSchemaVersionKey)
        return true
    }

    /// Runs schema v3 migration for this instance's cache directory (and any legacy directories),
    /// clearing RAM caches and resetting `diskFilenameIndex` when migration triggers.
    @discardableResult
    public func migrateCacheSchemaIfNeeded(
        legacyDirectories: [URL] = [],
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        var dirs: [URL] = []
        if let current = diskCacheDirectory {
            dirs.append(current)
        }
        dirs.append(contentsOf: legacyDirectories)
        guard Self.migrateCacheDirectoryIfNeeded(directories: dirs, userDefaults: userDefaults) else {
            return false
        }
        publicMemoryCache.removeAllObjects()
        privateMemoryCache.removeAllObjects()
        lock.lock()
        missCache.removeAll()
        diskIndexGeneration &+= 1
        diskFilenameIndex = Set<String>()
        lock.unlock()
        return true
    }

    public func purgePrivateMemoryCache() {
        privateMemoryCache.removeAllObjects()
        var uniqueEntries: [CoalescedLogoEntry] = []
        var seenIds = Set<ObjectIdentifier>()
        lock.lock()
        missCache = missCache.filter { !$0.key.hasPrefix("priv|") }
        let privKeys = inFlightResolutions.keys.filter { $0.hasPrefix("priv|") }
        for key in privKeys {
            if let entry = inFlightResolutions.removeValue(forKey: key),
               seenIds.insert(ObjectIdentifier(entry)).inserted
            {
                uniqueEntries.append(entry)
            }
        }
        lock.unlock()
        for entry in uniqueEntries {
            entry.cancelAll()
        }
    }

    public func clearAllCaches() {
        publicMemoryCache.removeAllObjects()
        privateMemoryCache.removeAllObjects()
        var uniqueEntries: [CoalescedLogoEntry] = []
        var seenIds = Set<ObjectIdentifier>()
        var bgRefreshes: [BackgroundTmdbRefreshEntry] = []
        lock.lock()
        missCache.removeAll()
        lastObservedTmdbConfigSignature = nil
        hasWarmedBingCookie = false
        wikimediaResetGeneration &+= 1
        let resetGen = wikimediaResetGeneration
        diskIndexGeneration &+= 1
        diskFilenameIndex = Set<String>()
        for entry in inFlightResolutions.values {
            if seenIds.insert(ObjectIdentifier(entry)).inserted {
                uniqueEntries.append(entry)
            }
        }
        inFlightResolutions.removeAll()
        bgRefreshes = Array(backgroundTmdbRefreshTasks.values)
        backgroundTmdbRefreshTasks.removeAll()
        lock.unlock()

        let breaker = wikimediaBreaker
        Task {
            await breaker.reset(generation: resetGen)
        }

        for entry in uniqueEntries {
            entry.cancelAll()
        }
        for entry in bgRefreshes {
            entry.refreshTask.cancel()
            entry.tmdbTask.cancel()
        }

        if let dir = diskCacheDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Clears stale in-flight resolutions, queued pending Vision OCR backlog, and transient `missCache`
    /// upon site switch (`handleSiteChanged`) or manual pull-to-refresh without wiping persistent RAM/disk logos.
    public func resetTransientStateForSiteChangeOrRefresh(includePrivate: Bool = false) {
        var uniqueEntries: [CoalescedLogoEntry] = []
        var seenIds = Set<ObjectIdentifier>()
        var bgRefreshes: [BackgroundTmdbRefreshEntry] = []

        lock.lock()
        if includePrivate {
            missCache.removeAll()
        } else {
            missCache = missCache.filter { $0.key.hasPrefix("priv|") }
        }
        var keptInFlight: [String: CoalescedLogoEntry] = [:]
        for (k, entry) in inFlightResolutions {
            if !includePrivate && k.hasPrefix("priv|") {
                keptInFlight[k] = entry
            } else if seenIds.insert(ObjectIdentifier(entry)).inserted {
                uniqueEntries.append(entry)
            }
        }
        inFlightResolutions = keptInFlight
        bgRefreshes = Array(backgroundTmdbRefreshTasks.values)
        backgroundTmdbRefreshTasks.removeAll()
        lock.unlock()

        for entry in uniqueEntries {
            entry.cancelAll()
        }
        for entry in bgRefreshes {
            entry.refreshTask.cancel()
            entry.tmdbTask.cancel()
        }
        cancelAllPendingVisionJobs()
    }

    /// Removes any transient miss-cache entry for the given `(video, override)` so metadata enrichment
    /// (canonical title / original title / year / area) can immediately retry ClearLogo resolution.
    public func clearMissCache(for video: CmsVideo, override: SeriesScrapeOverride? = nil) {
        let keys = Self.cacheKeys(for: video, override: override)
        let suffixes = [keys.primaryKey, keys.titleKey, keys.yearlessKey].filter { !$0.isEmpty }
        guard !suffixes.isEmpty else { return }
        lock.lock()
        missCache = missCache.filter { entry in
            !suffixes.contains { suffix in entry.key.hasSuffix("|\(suffix)") }
        }
        lock.unlock()
    }

    /// Invalidates cached RAM, miss, and disk ClearLogo entries for a specific `(video, override)` so
    /// explicit Home pull-to-refresh fetches fresh official transparent title logos.
    public func invalidateCachedLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        isPrivate: Bool = false
    ) {
        let keys = Self.cacheKeys(for: video, override: override)
        let allKeys = [keys.primaryKey, keys.titleKey, keys.yearlessKey].filter { !$0.isEmpty }
        guard !allKeys.isEmpty else { return }

        let cache = isPrivate ? privateMemoryCache : publicMemoryCache
        for k in allKeys {
            cache.removeObject(forKey: k as NSString)
        }

        clearMissCache(for: video, override: override)

        guard !isPrivate, let dir = diskCacheDirectory else { return }
        let uniqueKeys = Array(Set(allKeys))
        diskWriteQueue.async { [weak self] in
            guard let self = self else { return }
            let fm = FileManager.default
            var removedPngNames: [String] = []
            for k in uniqueKeys {
                let hash = Self.sha256Hex(k)
                let pngName = "\(hash).png"
                let pngUrl = dir.appendingPathComponent(pngName)
                let metaUrl = dir.appendingPathComponent("\(hash).meta.json")
                if fm.fileExists(atPath: pngUrl.path) {
                    try? fm.removeItem(at: pngUrl)
                }
                if fm.fileExists(atPath: metaUrl.path) {
                    try? fm.removeItem(at: metaUrl)
                }
                removedPngNames.append(pngName)
            }
            if !removedPngNames.isEmpty {
                self.lock.lock()
                for name in removedPngNames {
                    self.diskFilenameIndex?.remove(name)
                }
                self.lock.unlock()
            }
        }
    }

    public static func diskCachePngFilenameForTesting(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil
    ) -> String? {
        let keys = cacheKeys(for: video, override: override)
        guard !keys.primaryKey.isEmpty else { return nil }
        return "\(sha256Hex(keys.primaryKey)).png"
    }

    /// Canonical normalized title/year/work-form cache key shared across Home Hero and Detail
    /// so navigating from Home Hero to Detail gets a 0ms instant memory hit without cross-polluting
    /// motion-comic (`mc1`), anime (`mc0|an1`), and live-action (`mc0`) caches.
    public static func normalizedTitleCacheKey(
        title: String,
        year: String? = nil,
        wantMotionComic: Bool = false,
        isAnime: Bool = false
    ) -> String {
        let parsed = CanonicalTitleCleaner.parse(title, year: year)
        let cleaned = parsed.cleanedTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return "" }
        let explicitYear = extractFourDigitYear(year ?? "")
        let effectiveYear = !explicitYear.isEmpty ? explicitYear : (parsed.extractedYear ?? "")
        let workTag = AnimeContextResolver.cacheKeySuffix(
            wantMotionComic: wantMotionComic,
            isAnime: !wantMotionComic && isAnime
        )
        return "title|\(cleaned)|\(effectiveYear)|\(workTag)"
    }

    /// Synchronous 0ms memory-only `NSCache` lookup by normalized title/year/work-form shared across Home Hero and Detail.
    public func cachedLogo(
        title: String,
        year: String? = nil,
        wantMotionComic: Bool = false,
        isAnime: Bool = false,
        isPrivate: Bool = false
    ) -> StylizedLogoResolved? {
        let parsed = CanonicalTitleCleaner.parse(title, year: year)
        let cleaned = parsed.cleanedTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return nil }

        let explicitYear = Self.extractFourDigitYear(year ?? "")
        let effectiveYear = !explicitYear.isEmpty ? explicitYear : (parsed.extractedYear ?? "")
        let workTag = AnimeContextResolver.cacheKeySuffix(
            wantMotionComic: wantMotionComic,
            isAnime: !wantMotionComic && isAnime
        )
        let exactKey = "title|\(cleaned)|\(effectiveYear)|\(workTag)"
        let cache = isPrivate ? privateMemoryCache : publicMemoryCache

        if let exact = cache.object(forKey: exactKey as NSString) {
            return exact.resolved
        }
        if !effectiveYear.isEmpty {
            let yearlessKey = "title|\(cleaned)||\(workTag)"
            if let fallback = cache.object(forKey: yearlessKey as NSString),
               fallback.resolvedYear.isEmpty || fallback.resolvedYear == effectiveYear
            {
                return fallback.resolved
            }
        }
        return nil
    }

    /// Synchronous memory-only cache lookup safe on the Main Thread during Hero scrolling.
    /// Disk cache reads happen asynchronously inside `resolveLogo`.
    public func cachedLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        isPrivate: Bool = false
    ) -> StylizedLogoResolved? {
        let keys = Self.cacheKeys(for: video, override: override)
        guard !keys.primaryKey.isEmpty else { return nil }

        let cache = isPrivate ? privateMemoryCache : publicMemoryCache
        if let directHit = cache.object(forKey: keys.primaryKey as NSString) {
            return directHit.resolved
        }
        if !keys.hasDirectUrl, !keys.yearlessKey.isEmpty, keys.yearlessKey != keys.primaryKey {
            if let fallback = cache.object(forKey: keys.yearlessKey as NSString),
               fallback.resolvedYear.isEmpty || keys.effectiveYear.isEmpty || fallback.resolvedYear == keys.effectiveYear
            {
                return fallback.resolved
            }
        }
        return nil
    }

    // MARK: - Authoritative Staged Logo Resolution (Stage A -> Stage B)

    private final class TransientFailureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var failed = false

        func markTransientFailure() {
            lock.lock()
            failed = true
            lock.unlock()
        }

        var didEncounterTransientFailure: Bool {
            lock.lock()
            defer { lock.unlock() }
            return failed
        }
    }

    public func resolveLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        headers: [String: String] = [:],
        tmdbApiKey: String = "",
        isPrivate: Bool = false,
        session: URLSession? = nil,
        ignoreMissCache: Bool = false
    ) async -> StylizedLogoResolved? {
        if let hit = cachedLogo(for: video, override: override, isPrivate: isPrivate) {
            return hit
        }

        let keys = Self.cacheKeys(for: video, override: override)
        let key = keys.primaryKey
        let trimmedTmdbKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let coordinator = TmdbNetworkCoordinator.shared
        let apiMirrorTag = coordinator.hasCustomApiMirror() ? coordinator.effectiveApiBaseUrl().lowercased() : ""
        let imageMirrorTag = coordinator.hasCustomImageMirror() ? coordinator.effectiveImageBaseUrl().lowercased() : ""
        let keyTag = trimmedTmdbKey.isEmpty ? "k0" : "k1_\(Self.sha256Hex(trimmedTmdbKey).prefix(8))"
        let tmdbConfigSignature = "\(keyTag)|\(apiMirrorTag)|\(imageMirrorTag)"

        var tmdbConfigChanged = false
        if !isPrivate {
            lock.lock()
            if let previousSignature = lastObservedTmdbConfigSignature, previousSignature != tmdbConfigSignature {
                tmdbConfigChanged = true
                missCache = missCache.filter { $0.key.hasPrefix("priv|") }
            }
            lastObservedTmdbConfigSignature = tmdbConfigSignature
            lock.unlock()
        }

        let canUseTmdbChannel = !trimmedTmdbKey.isEmpty
            || coordinator.hasCustomApiMirror()
            || coordinator.supportsReadOnlyFallback
        let tmdbAvailable = !isPrivate
            && canUseTmdbChannel
            && coordinator.canAttemptApi()
            && coordinator.isImageLikelyReachable()
        let scopePrefix = "\(isPrivate ? "priv" : "pub")|\(tmdbAvailable ? "1" : "0")|\(keyTag)"
        let missKey = "\(scopePrefix)|\(key)"
        let effectiveIgnoreMissCache = ignoreMissCache || tmdbConfigChanged

        if effectiveIgnoreMissCache {
            clearMissCache(for: video, override: override)
        } else if isRecentlyMissed(missKey) {
            return nil
        }

        // Coalesce concurrent `resolveLogo` calls for the same title (including across `(title, "")`
        // and `(title, year)`) so rapid Hero scrolling and Hero->Detail transitions share a single
        // disk check and staged lookup.
        guard !key.isEmpty else {
            return await performResolveLogo(
                for: video,
                override: override,
                headers: headers,
                trimmedTmdbKey: trimmedTmdbKey,
                keys: keys,
                missKey: missKey,
                isPrivate: isPrivate,
                session: session,
                ignoreMissCache: effectiveIgnoreMissCache
            )
        }

        let sessionTag = session.map { String(UInt(bitPattern: ObjectIdentifier($0))) } ?? "default"
        let exactInFlightKey = "\(scopePrefix)|\(key)|\(sessionTag)"
        let yearlessInFlightKey: String? = (!keys.hasDirectUrl && !keys.yearlessKey.isEmpty)
            ? "\(scopePrefix)|\(keys.yearlessKey)|\(sessionTag)"
            : nil

        let sharedEntry: CoalescedLogoEntry
        let shouldStart: Bool
        var registeredKeys: [String] = []

        lock.lock()
        if let existingExact = inFlightResolutions[exactInFlightKey],
           existingExact.isYearCompatible(with: keys.effectiveYear),
           existingExact.tryJoin()
        {
            sharedEntry = existingExact
            shouldStart = false
        } else if let aliasKey = yearlessInFlightKey,
                  aliasKey != exactInFlightKey,
                  let existingAlias = inFlightResolutions[aliasKey],
                  existingAlias.isYearCompatible(with: keys.effectiveYear),
                  existingAlias.tryJoin()
        {
            sharedEntry = existingAlias
            shouldStart = false
        } else {
            let newEntry = CoalescedLogoEntry(
                primaryKey: key,
                effectiveYear: keys.effectiveYear
            )
            inFlightResolutions[exactInFlightKey] = newEntry
            registeredKeys.append(exactInFlightKey)
            if let aliasKey = yearlessInFlightKey,
               aliasKey != exactInFlightKey,
               inFlightResolutions[aliasKey] == nil
            {
                inFlightResolutions[aliasKey] = newEntry
                registeredKeys.append(aliasKey)
            }
            sharedEntry = newEntry
            shouldStart = true
        }
        lock.unlock()

        if shouldStart {
            let cleanupKeys = registeredKeys
            sharedEntry.start { [weak self] in
                guard let self = self else { return nil }
                defer { self.removeInFlightResolution(forKeys: cleanupKeys, entry: sharedEntry) }
                return await self.performResolveLogo(
                    for: video,
                    override: override,
                    headers: headers,
                    trimmedTmdbKey: trimmedTmdbKey,
                    keys: keys,
                    missKey: missKey,
                    isPrivate: isPrivate,
                    session: session,
                    ignoreMissCache: effectiveIgnoreMissCache
                )
            }
        }

        let result = await sharedEntry.wait()
        guard !Task.isCancelled else { return nil }
        if let resolved = result, !shouldStart, keys.primaryKey != sharedEntry.primaryKey {
            await storeCacheAsync(resolved, keys: keys, isPrivate: isPrivate)
        }
        return result
    }

    private func removeInFlightResolution(forKeys keys: [String], entry: CoalescedLogoEntry) {
        lock.lock()
        for key in keys {
            if let existing = inFlightResolutions[key], existing === entry {
                inFlightResolutions.removeValue(forKey: key)
            }
        }
        lock.unlock()
    }

    private func performResolveLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride?,
        headers: [String: String],
        trimmedTmdbKey: String,
        keys: CacheKeySet,
        missKey: String,
        isPrivate: Bool,
        session: URLSession?,
        ignoreMissCache: Bool
    ) async -> StylizedLogoResolved? {
        if let memHit = cachedLogo(for: video, override: override, isPrivate: isPrivate) {
            return memHit
        }

        // Off-main-thread APFS disk cache lookup on dedicated `.userInitiated` queue
        // with 0ms in-memory filename index miss fast-path.
        if !isPrivate, !keys.primaryKey.isEmpty {
            if let diskHit = await readDiskCacheAsync(for: keys) {
                storeInMemory(diskHit, keys: keys, isPrivate: false)
                return diskHit
            }
        }

        if !ignoreMissCache && isRecentlyMissed(missKey) {
            return nil
        }

        let apiSession = session ?? Self.sharedApiSession

        // Tier 1: Direct URL from SeriesScrapeOverride.logoUrl or CmsVideo.logoUrl
        let directUrls = Self.directLogoCandidates(video: video, override: override)
        for rawUrl in directUrls {
            if let resolved = await fetchAndValidateCandidate(
                rawUrl: rawUrl,
                headers: headers,
                tier: 1,
                strict: false,
                session: apiSession
            ) {
                await storeCacheAsync(resolved, keys: keys, isPrivate: isPrivate)
                clearMiss(missKey)
                return resolved
            }
        }

        // Strict privacy isolation: never query external metadata/search services for private space items,
        // and never hit live external image search for offline synthetic simulator demo fixtures.
        let lowerVidId = video.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isPrivate || lowerVidId.hasPrefix("demo_") || lowerVidId.hasPrefix("sim_") {
            recordMiss(missKey)
            return nil
        }

        let effectiveTitle: String = {
            let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !overrideTitle.isEmpty ? overrideTitle : video.title
        }()
        let explicitYear: String = {
            let overrideYear = Self.extractFourDigitYear(override?.matchedYear ?? "")
            if !overrideYear.isEmpty { return overrideYear }
            return Self.extractFourDigitYear(video.year)
        }()
        let parsedTitle = CanonicalTitleCleaner.parse(
            effectiveTitle,
            year: explicitYear.isEmpty ? nil : explicitYear
        )
        let cleanedTitle = parsedTitle.cleanedTitle
        guard !cleanedTitle.isEmpty else {
            recordMiss(missKey)
            return nil
        }

        let effectiveYear: String = !explicitYear.isEmpty
            ? explicitYear
            : (CanonicalTitleCleaner.extractYear(from: effectiveTitle, fallbackYear: nil) ?? "")

        let cachedDoubanMeta = Self.cachedDoubanFastMetadata(
            title: cleanedTitle,
            year: effectiveYear.isEmpty ? nil : effectiveYear
        )
        let resolvedYear: String = !effectiveYear.isEmpty ? effectiveYear : (cachedDoubanMeta?.year ?? "")
        let resolvedArea: String = !video.area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? video.area
            : (cachedDoubanMeta?.area ?? "")

        let derivedRootTitle = Self.deriveSeasonStrippedRootTitle(from: cleanedTitle)
            ?? Self.deriveSeasonStrippedRootTitle(from: effectiveTitle)

        let lookupCandidates: [String] = {
            var base: [String] = []
            func appendUnique(_ title: String?) {
                guard let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !trimmed.isEmpty
                else { return }
                if !base.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                    base.append(trimmed)
                }
            }
            if let canonical = cachedDoubanMeta?.canonicalTitle {
                appendUnique(canonical)
                appendUnique(Self.deriveSeasonStrippedRootTitle(from: canonical))
            }
            let rawCandidates = CanonicalTitleCleaner.extractLookupCandidates(
                rawTitle: effectiveTitle,
                year: resolvedYear.isEmpty ? nil : resolvedYear
            )
            for c in (rawCandidates.isEmpty ? [cleanedTitle] : rawCandidates) {
                appendUnique(c)
                appendUnique(Self.deriveSeasonStrippedRootTitle(from: c))
            }
            appendUnique(derivedRootTitle)
            return base.isEmpty ? [cleanedTitle] : base
        }()
        let primaryCandidate = lookupCandidates[0]
        let secondaryCandidates = Array(lookupCandidates.dropFirst().prefix(3))
        let stagedCandidates = [primaryCandidate] + secondaryCandidates

        let coordinator = TmdbNetworkCoordinator.shared
        let canUseTmdbChannel = !trimmedTmdbKey.isEmpty
            || coordinator.hasCustomApiMirror()
            || coordinator.supportsReadOnlyFallback
        let bingSession = session ?? Self.sharedBingSession

        let fallbackOriginalTitle: String? = {
            if let doubanOrig = cachedDoubanMeta?.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines),
               !doubanOrig.isEmpty
            {
                return doubanOrig
            }
            let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !overrideTitle.isEmpty else { return nil }
            let cleanedVideoTitle = CanonicalTitleCleaner.clean(video.title)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedVideoTitle.isEmpty,
                  cleanedVideoTitle.lowercased() != cleanedTitle.lowercased()
            else {
                return nil
            }
            return cleanedVideoTitle
        }()
        let originalTitleBox = OriginalTitleBox()
        let transientFailureBox = TransientFailureBox()

        // Zero-VPN Douban fast metadata bridge launched concurrently at t = 0ms when not already cached
        // (production shared session only so custom mocked unit-test sessions are unaffected).
        let doubanBridgeTask: Task<DoubanFastMetadataResult?, Never>? = (cachedDoubanMeta == nil && session == nil)
            ? Task {
                let curatedSubjectHint: String? = video.id.hasPrefix("curated:")
                    ? video.id.components(separatedBy: ":").last
                    : nil
                return await Self.resolveDoubanFastMetadata(
                    title: derivedRootTitle ?? cleanedTitle,
                    year: effectiveYear.isEmpty ? nil : effectiveYear,
                    subjectIdHint: curatedSubjectHint,
                    session: apiSession,
                    timeoutSeconds: 2.4
                )
            }
            : nil
        defer { doubanBridgeTask?.cancel() }

        var initialAkaTitles = cachedDoubanMeta?.akaTitles ?? []
        if let rootTitle = derivedRootTitle,
           !initialAkaTitles.contains(where: { $0.caseInsensitiveCompare(rootTitle) == .orderedSame })
        {
            initialAkaTitles.append(rootTitle)
        }
        let animeDecision = AnimeContextResolver.resolve(video: video, override: override)
        let effectiveIsAnime = !keys.wantMotionComic && (keys.isAnime || animeDecision.isAnime)
        let baseIncludeJapanese = effectiveIsAnime
            || animeDecision.isJapaneseAnime
            || AnimeContextResolver.containsJapaneseKana(cleanedTitle)
            || AnimeContextResolver.containsJapaneseKana(fallbackOriginalTitle ?? "")

        // Domestic-First Hedged Parallel Race:
        // At t = 0ms, launch concurrently:
        //   1. Bilibili PGC official transparent logo (`resolveFromBilibiliOfficialLogo`)
        //   2. Tencent Video official transparent logo (`resolveFromTencentOfficialLogo`, + `/x/cover/<cid>.html` 2-hop)
        //   3. iQIYI official transparent logo (`resolveFromIqiyiOfficialLogo`)
        //   4. Youku official drama transparent logo (`resolveFromYoukuOfficialLogo`, `titleImg`)
        //   5. `cn.bing.com` transparent PNG filtered channel (`resolveFromBing`, strict pure-text alpha + OCR verified)
        //   6. TMDB decoupled-budget channel (`resolveFromTmdb`, JSON 6.0s + download 6.0s, w500-first)
        //   7. Wikimedia ONLY IF `coordinator.isOverseasReachableForClearLogo()` is true (hard timeout 1.6s)
        for (idx, candidate) in stagedCandidates.enumerated() {
            guard !Task.isCancelled else { return nil }
            let shouldQueryTmdb = canUseTmdbChannel
                && coordinator.canAttemptApi()
                && coordinator.isImageLikelyReachable()
            if canUseTmdbChannel && !shouldQueryTmdb {
                transientFailureBox.markTransientFailure()
            }
            let shouldQueryWikimedia = coordinator.isOverseasReachableForClearLogo()
            let candExpectsChinese = Self.expectsChineseScript(
                title: candidate,
                area: resolvedArea,
                tag: video.tag
            )
            let effectiveOriginalTitle = originalTitleBox.value ?? fallbackOriginalTitle
            let candidateOriginal: String? = (idx == 0)
                ? effectiveOriginalTitle
                : (effectiveOriginalTitle ?? (candidate.lowercased() != primaryCandidate.lowercased() ? primaryCandidate : nil))

            let (winner, survivingTmdbTask) = await raceClearLogoChannels(
                cleanedTitle: candidate,
                originalTitle: candidateOriginal,
                akaTitles: initialAkaTitles,
                year: resolvedYear,
                videoArea: resolvedArea,
                videoTag: video.tag,
                wantMotionComic: keys.wantMotionComic,
                isAnime: effectiveIsAnime,
                includeJapaneseRecognition: baseIncludeJapanese || AnimeContextResolver.containsJapaneseKana(candidateOriginal ?? ""),
                expectsChineseScript: candExpectsChinese,
                tmdbApiKey: trimmedTmdbKey,
                shouldQueryTmdb: shouldQueryTmdb,
                shouldQueryWikimedia: shouldQueryWikimedia,
                originalTitleBox: originalTitleBox,
                transientFailureBox: transientFailureBox,
                doubanBridgeTask: doubanBridgeTask,
                apiSession: apiSession,
                bingSession: bingSession
            )
            if let resolved = winner {
                await storeCacheAsync(resolved, keys: keys, isPrivate: false)
                clearMiss(missKey)
                if let inFlightTmdb = survivingTmdbTask, !keys.primaryKey.isEmpty {
                    scheduleBackgroundTmdbCacheRefresh(
                        tmdbTask: inFlightTmdb,
                        keys: keys,
                        missKey: missKey
                    )
                }
                return resolved
            }
        }

        // If primary lookup missed and the concurrent zero-VPN Douban bridge resolved a new canonicalTitle,
        // originalTitle (e.g. `后室` -> `Backrooms`), foreign area, or alias rescue, run one enriched race.
        if let bridgeTask = doubanBridgeTask, !Task.isCancelled,
           let doubanMeta = await bridgeTask.value
        {
            let bridgedTitle = doubanMeta.canonicalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let bridgedOriginal = doubanMeta.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let bridgedYear = !resolvedYear.isEmpty ? resolvedYear : doubanMeta.year
            let bridgedArea = !resolvedArea.isEmpty ? resolvedArea : doubanMeta.area
            let hasNewCanonical = !bridgedTitle.isEmpty
                && !stagedCandidates.contains(where: { $0.caseInsensitiveCompare(bridgedTitle) == .orderedSame })
            let hasNewOriginal = !bridgedOriginal.isEmpty
                && bridgedOriginal.caseInsensitiveCompare(fallbackOriginalTitle ?? "") != .orderedSame
            let hasNewArea = resolvedArea.isEmpty && !bridgedArea.isEmpty
            let hasNewAka = !doubanMeta.akaTitles.isEmpty && initialAkaTitles.isEmpty
            if hasNewCanonical || hasNewOriginal || hasNewArea || hasNewAka {
                let targetForBridge = !bridgedTitle.isEmpty ? bridgedTitle : (derivedRootTitle ?? primaryCandidate)
                let bridgeTag = video.tag.isEmpty ? doubanMeta.genres : "\(video.tag) \(doubanMeta.genres)"
                let bridgeAnimeDecision = AnimeContextResolver.resolve(
                    title: targetForBridge,
                    tag: bridgeTag,
                    area: bridgedArea,
                    remarks: video.remarks,
                    originalTitle: bridgedOriginal.isEmpty ? nil : bridgedOriginal,
                    wantMotionComic: keys.wantMotionComic ? true : nil
                )
                let bridgeIsAnime = !keys.wantMotionComic && (effectiveIsAnime || bridgeAnimeDecision.isAnime)
                let shouldQueryTmdb = canUseTmdbChannel
                    && coordinator.canAttemptApi()
                    && coordinator.isImageLikelyReachable()
                if canUseTmdbChannel && !shouldQueryTmdb {
                    transientFailureBox.markTransientFailure()
                }
                let shouldQueryWikimedia = coordinator.isOverseasReachableForClearLogo()
                let bridgeExpectsChinese = Self.expectsChineseScript(
                    title: targetForBridge,
                    area: bridgedArea,
                    tag: bridgeTag
                )
                let bridgeOrigFinal = bridgedOriginal.isEmpty ? (originalTitleBox.value ?? fallbackOriginalTitle) : bridgedOriginal
                var bridgeAkas = doubanMeta.akaTitles
                if let rootTitle = derivedRootTitle,
                   !bridgeAkas.contains(where: { $0.caseInsensitiveCompare(rootTitle) == .orderedSame })
                {
                    bridgeAkas.append(rootTitle)
                }
                let (winner, survivingTmdbTask) = await raceClearLogoChannels(
                    cleanedTitle: targetForBridge,
                    originalTitle: bridgeOrigFinal,
                    akaTitles: bridgeAkas,
                    year: bridgedYear,
                    videoArea: bridgedArea,
                    videoTag: bridgeTag,
                    wantMotionComic: keys.wantMotionComic,
                    isAnime: bridgeIsAnime,
                    includeJapaneseRecognition: bridgeIsAnime
                        || bridgeAnimeDecision.isJapaneseAnime
                        || AnimeContextResolver.containsJapaneseKana(bridgeOrigFinal ?? ""),
                    expectsChineseScript: bridgeExpectsChinese,
                    tmdbApiKey: trimmedTmdbKey,
                    shouldQueryTmdb: shouldQueryTmdb,
                    shouldQueryWikimedia: shouldQueryWikimedia,
                    originalTitleBox: originalTitleBox,
                    transientFailureBox: transientFailureBox,
                    doubanBridgeTask: nil,
                    apiSession: apiSession,
                    bingSession: bingSession
                )
                if let resolved = winner {
                    await storeCacheAsync(resolved, keys: keys, isPrivate: false)
                    clearMiss(missKey)
                    if let inFlightTmdb = survivingTmdbTask, !keys.primaryKey.isEmpty {
                        scheduleBackgroundTmdbCacheRefresh(
                            tmdbTask: inFlightTmdb,
                            keys: keys,
                            missKey: missKey
                        )
                    }
                    return resolved
                }
            }
        }

        // Never poison missCache when a timeout / transient network error interrupted resolution.
        if !Task.isCancelled && !transientFailureBox.didEncounterTransientFailure {
            recordMiss(missKey)
        }
        return nil
    }

    private enum LogoRaceChannel: Sendable {
        case tmdb
        case bilibili
        case tencent
        case iqiyi
        case youku
        case wikimedia
        case bing

        var isAuthoritative: Bool {
            switch self {
            case .tmdb, .bilibili, .tencent, .iqiyi, .youku, .wikimedia:
                return true
            case .bing:
                return false
            }
        }
    }

    private enum LogoRaceEvent: Sendable {
        case channelResult(LogoRaceChannel, StylizedLogoResolved?)
        case graceTimeout
    }

    private final class LogoRaceTaskRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var tmdbTask: Task<StylizedLogoResolved?, Never>?
        private var bilibiliTask: Task<StylizedLogoResolved?, Never>?
        private var tencentTask: Task<StylizedLogoResolved?, Never>?
        private var iqiyiTask: Task<StylizedLogoResolved?, Never>?
        private var youkuTask: Task<StylizedLogoResolved?, Never>?
        private var wikimediaTask: Task<StylizedLogoResolved?, Never>?
        private var bingTask: Task<StylizedLogoResolved?, Never>?
        private var graceTask: Task<Void, Never>?
        private var continuation: AsyncStream<LogoRaceEvent>.Continuation?
        private var finished = false

        func bind(
            continuation: AsyncStream<LogoRaceEvent>.Continuation,
            tmdb: Task<StylizedLogoResolved?, Never>?,
            bilibili: Task<StylizedLogoResolved?, Never>?,
            tencent: Task<StylizedLogoResolved?, Never>?,
            iqiyi: Task<StylizedLogoResolved?, Never>?,
            youku: Task<StylizedLogoResolved?, Never>?,
            wikimedia: Task<StylizedLogoResolved?, Never>?,
            bing: Task<StylizedLogoResolved?, Never>?
        ) {
            lock.lock()
            let alreadyFinished = finished
            self.continuation = continuation
            self.tmdbTask = tmdb
            self.bilibiliTask = bilibili
            self.tencentTask = tencent
            self.iqiyiTask = iqiyi
            self.youkuTask = youku
            self.wikimediaTask = wikimedia
            self.bingTask = bing
            lock.unlock()
            if alreadyFinished {
                tmdb?.cancel()
                bilibili?.cancel()
                tencent?.cancel()
                iqiyi?.cancel()
                youku?.cancel()
                wikimedia?.cancel()
                bing?.cancel()
                continuation.finish()
            }
        }

        func setGraceTask(_ task: Task<Void, Never>) {
            lock.lock()
            let alreadyFinished = finished
            let prev = graceTask
            graceTask = alreadyFinished ? nil : task
            lock.unlock()
            prev?.cancel()
            if alreadyFinished {
                task.cancel()
            }
        }

        func finishRace(preserveTmdb: Bool) -> Task<StylizedLogoResolved?, Never>? {
            lock.lock()
            finished = true
            let tmdb = tmdbTask
            let bili = bilibiliTask
            let tencent = tencentTask
            let iqiyi = iqiyiTask
            let youku = youkuTask
            let wiki = wikimediaTask
            let bing = bingTask
            let grace = graceTask
            let cont = continuation
            tmdbTask = nil
            bilibiliTask = nil
            tencentTask = nil
            iqiyiTask = nil
            youkuTask = nil
            wikimediaTask = nil
            bingTask = nil
            graceTask = nil
            continuation = nil
            lock.unlock()

            grace?.cancel()
            bili?.cancel()
            tencent?.cancel()
            iqiyi?.cancel()
            youku?.cancel()
            wiki?.cancel()
            bing?.cancel()
            if !preserveTmdb {
                tmdb?.cancel()
            }
            cont?.finish()
            return preserveTmdb ? tmdb : nil
        }
    }

    /// Computes the bounded grace wait before returning a fast verified Bing ClearLogo while
    /// authoritative channels (TMDB / Bilibili / Tencent / iQIYI / Youku / reachable Wikimedia) are still in-flight:
    /// - Within the 220ms `authoritativePriorityWindowSeconds`: waits `min(remainingWindow, 180ms)`.
    /// - After 220ms: waits at most `min(180ms, max(0, 450ms - elapsed))` so total wall-clock
    ///   latency stays snappy (< 450ms fast-path).
    public static func computeBingGraceWaitSeconds(elapsed: TimeInterval) -> TimeInterval {
        let clampedElapsed = max(0.0, elapsed)
        if clampedElapsed < authoritativePriorityWindowSeconds {
            let remainingWindow = authoritativePriorityWindowSeconds - clampedElapsed
            return min(remainingWindow, bingAuthoritativeGraceWaitSeconds)
        }
        let targetCap = authoritativePriorityWindowSeconds + bingAuthoritativeGraceWaitSeconds + 0.05
        let remainingCap = max(0.0, targetCap - clampedElapsed)
        return min(bingAuthoritativeGraceWaitSeconds, remainingCap)
    }

    /// Runs the Domestic-First Hedged Parallel Race for a single cleaned title candidate,
    /// returning the winning logo and any still-running TMDB task handed off for silent background
    /// cache refresh when Bing wins first.
    private func raceClearLogoChannels(
        cleanedTitle: String,
        originalTitle: String?,
        akaTitles: [String] = [],
        year: String,
        videoArea: String,
        videoTag: String,
        wantMotionComic: Bool,
        isAnime: Bool = false,
        includeJapaneseRecognition: Bool = false,
        expectsChineseScript: Bool,
        tmdbApiKey: String,
        shouldQueryTmdb: Bool,
        shouldQueryWikimedia: Bool,
        originalTitleBox: OriginalTitleBox,
        transientFailureBox: TransientFailureBox? = nil,
        doubanBridgeTask: Task<DoubanFastMetadataResult?, Never>? = nil,
        apiSession: URLSession,
        bingSession: URLSession
    ) async -> (winner: StylizedLogoResolved?, survivingTmdbTask: Task<StylizedLogoResolved?, Never>?) {
        if Task.isCancelled { return (nil, nil) }

        var capturedContinuation: AsyncStream<LogoRaceEvent>.Continuation?
        let stream = AsyncStream<LogoRaceEvent> { continuation in
            capturedContinuation = continuation
        }
        guard let streamContinuation = capturedContinuation else {
            return (nil, nil)
        }

        let raceStart = CFAbsoluteTimeGetCurrent()
        let registry = LogoRaceTaskRegistry()

        let bilibiliTask = Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromBilibiliOfficialLogo(
                cleanedTitle: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime,
                includeJapaneseRecognition: includeJapaneseRecognition,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.bilibili, res))
            return res
        }

        let tencentTask = Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromTencentOfficialLogo(
                cleanedTitle: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                includeJapaneseRecognition: includeJapaneseRecognition,
                transientFailureBox: transientFailureBox,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.tencent, res))
            return res
        }

        let iqiyiTask = Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromIqiyiOfficialLogo(
                cleanedTitle: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                includeJapaneseRecognition: includeJapaneseRecognition,
                transientFailureBox: transientFailureBox,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.iqiyi, res))
            return res
        }

        let youkuTask = Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromYoukuOfficialLogo(
                cleanedTitle: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                includeJapaneseRecognition: includeJapaneseRecognition,
                transientFailureBox: transientFailureBox,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.youku, res))
            return res
        }

        let bingTask = Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromBing(
                cleanedTitle: cleanedTitle,
                year: year,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                includeJapaneseRecognition: includeJapaneseRecognition,
                session: bingSession
            )
            streamContinuation.yield(.channelResult(.bing, res))
            return res
        }

        let tmdbTask: Task<StylizedLogoResolved?, Never>? = shouldQueryTmdb ? Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromTmdb(
                cleanedTitle: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                videoArea: videoArea,
                videoTag: videoTag,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime,
                includeJapaneseRecognition: includeJapaneseRecognition,
                apiKey: tmdbApiKey,
                originalTitleBox: originalTitleBox,
                transientFailureBox: transientFailureBox,
                doubanBridgeTask: doubanBridgeTask,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.tmdb, res))
            return res
        } : nil

        let wikimediaTask: Task<StylizedLogoResolved?, Never>? = shouldQueryWikimedia ? Task<StylizedLogoResolved?, Never> { [self] in
            let res = await self.resolveFromWikimediaLogo(
                title: cleanedTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles,
                year: year,
                expectsChineseScript: expectsChineseScript,
                wantMotionComic: wantMotionComic,
                includeJapaneseRecognition: includeJapaneseRecognition,
                session: apiSession
            )
            streamContinuation.yield(.channelResult(.wikimedia, res))
            return res
        } : nil

        registry.bind(
            continuation: streamContinuation,
            tmdb: tmdbTask,
            bilibili: bilibiliTask,
            tencent: tencentTask,
            iqiyi: iqiyiTask,
            youku: youkuTask,
            wikimedia: wikimediaTask,
            bing: bingTask
        )

        var remainingAuthoritative = 4 + (tmdbTask != nil ? 1 : 0) + (wikimediaTask != nil ? 1 : 0)
        var remainingTotal = remainingAuthoritative + 1
        let tmdbStarted = (tmdbTask != nil)
        var tmdbCompleted = !tmdbStarted
        var pendingBingWinner: StylizedLogoResolved?
        var didExtendForAuthoritativeOcr = false
        let authoritativeOcrGraceSeconds: TimeInterval = 1.25

        func scheduleGraceTimer(_ seconds: TimeInterval) {
            let graceNanos = UInt64(max(0.01, seconds) * 1_000_000_000)
            let timerTask = Task<Void, Never> {
                try? await Task.sleep(nanoseconds: graceNanos)
                guard !Task.isCancelled else { return }
                streamContinuation.yield(.graceTimeout)
            }
            registry.setGraceTask(timerTask)
        }

        return await withTaskCancellationHandler {
            for await event in stream {
                if Task.isCancelled {
                    _ = registry.finishRace(preserveTmdb: false)
                    return (nil, nil)
                }

                switch event {
                case .channelResult(let channel, let resolved):
                    if channel == .tmdb {
                        tmdbCompleted = true
                    }

                    if channel.isAuthoritative {
                        remainingAuthoritative -= 1
                        remainingTotal -= 1

                        if let authoritative = resolved {
                            _ = registry.finishRace(preserveTmdb: false)
                            return (authoritative, nil)
                        }

                        if let bingWin = pendingBingWinner, remainingAuthoritative <= 0 {
                            _ = registry.finishRace(preserveTmdb: false)
                            return (bingWin, nil)
                        }
                        if remainingTotal <= 0 {
                            _ = registry.finishRace(preserveTmdb: false)
                            return (nil, nil)
                        }
                    } else {
                        // Bing channel completed
                        remainingTotal -= 1
                        if let bingResolved = resolved {
                            if remainingAuthoritative <= 0 {
                                _ = registry.finishRace(preserveTmdb: false)
                                return (bingResolved, nil)
                            }
                            let elapsed = CFAbsoluteTimeGetCurrent() - raceStart
                            var graceWait = Self.computeBingGraceWaitSeconds(elapsed: elapsed)
                            if graceWait <= 0.005,
                               !didExtendForAuthoritativeOcr,
                               self.hasInFlightAuthoritativeValidation()
                            {
                                didExtendForAuthoritativeOcr = true
                                graceWait = authoritativeOcrGraceSeconds
                            }
                            if graceWait <= 0.005 {
                                let preserveTmdb = tmdbStarted && !tmdbCompleted
                                let surviving = registry.finishRace(preserveTmdb: preserveTmdb)
                                return (bingResolved, surviving)
                            }
                            pendingBingWinner = bingResolved
                            scheduleGraceTimer(graceWait)
                        } else if remainingTotal <= 0 {
                            _ = registry.finishRace(preserveTmdb: false)
                            return (nil, nil)
                        }
                    }

                case .graceTimeout:
                    if let bingWin = pendingBingWinner {
                        if !didExtendForAuthoritativeOcr && self.hasInFlightAuthoritativeValidation() {
                            didExtendForAuthoritativeOcr = true
                            scheduleGraceTimer(authoritativeOcrGraceSeconds)
                            continue
                        }
                        let preserveTmdb = tmdbStarted && !tmdbCompleted
                        let surviving = registry.finishRace(preserveTmdb: preserveTmdb)
                        return (bingWin, surviving)
                    }
                }
            }

            _ = registry.finishRace(preserveTmdb: false)
            return (nil, nil)
        } onCancel: {
            _ = registry.finishRace(preserveTmdb: false)
        }
    }

    private func scheduleBackgroundTmdbCacheRefresh(
        tmdbTask: Task<StylizedLogoResolved?, Never>,
        keys: CacheKeySet,
        missKey: String
    ) {
        let key = keys.primaryKey
        let refreshId = UUID()
        var previous: BackgroundTmdbRefreshEntry?
        lock.lock()
        let refreshTask = Task.detached(priority: .userInitiated) { [weak self] in
            defer {
                self?.removeBackgroundTmdbRefreshTask(forKey: key, id: refreshId)
            }
            guard let authoritative = await tmdbTask.value,
                  !Task.isCancelled,
                  let self = self
            else {
                return
            }
            await self.storeCacheAsync(authoritative, keys: keys, isPrivate: false)
            self.clearMiss(missKey)
        }
        previous = backgroundTmdbRefreshTasks[key]
        backgroundTmdbRefreshTasks[key] = BackgroundTmdbRefreshEntry(
            id: refreshId,
            refreshTask: refreshTask,
            tmdbTask: tmdbTask
        )
        lock.unlock()
        previous?.refreshTask.cancel()
        previous?.tmdbTask.cancel()
    }

    private func removeBackgroundTmdbRefreshTask(forKey key: String, id: UUID) {
        lock.lock()
        if backgroundTmdbRefreshTasks[key]?.id == id {
            backgroundTmdbRefreshTasks.removeValue(forKey: key)
        }
        lock.unlock()
    }

    // MARK: - Pure Static Parsers & Language Gates (Deterministic & Testable)

    private static let bingLogoSpamTokens: [String] = [
        "教育", "培训", "有限公司", "有限责任公司", "股份有限公司", "集团", "科技", "学校", "学院", "医院", "招聘",
        "银行", "房产", "律师", "地产", "建材", "医疗", "装修", "餐饮", "物流",
        "航运", "海运", "企业", "商标", "实业", "商贸",
        "成语", "汉语成语", "拼音", "米字格", "田字格", "字帖", "释义", "词典", "字典", "笔顺", "部首",
        "近义词", "反义词", "造句", "书法练习", "练字",
        "微博追剧团", "路透", "生图", "发布会", "首映礼", "sinaimg.cn", "xhscdn.com",
        "maritime", "holdings", "logistics", "corporation", "trademark", "consulting", "industries", "manufacturing", "pharmaceutical", "supermarket", "wholesale",
        "素材", "模板", "千图", "摄图", "昵图", "包图", "我图", "觅知", "千库",
        "58pic", "ibaotu", "699pic", "nipic", "51miz", "pngtree", "vecteezy",
        "电影节", "国际电影节", "film festival", "filmfestival", "展映",
        "颁奖", "电影周", "金鸡", "百花", "金爵", "金像", "金马",
    ]

    private static let bingCorporateWordBoundaryTokens: [String] = [
        "maritime", "shipping", "holdings", "logistics", "corp", "corporation",
        "llc", "ltd", "limited", "inc", "gmbh", "plc", "group", "bank",
        "banking", "finance", "financial", "insurance", "company", "brand",
        "trademark", "ventures", "solutions",
    ]

    /// Target-aware spam & corporate brand filter for Bing logo candidate metadata and domestic SSR cards.
    /// Skips any term that legitimately appears inside `targetTitle` (e.g. `"Monsters, Inc."`, `"The Bank Job"`),
    /// and enforces word-boundary matching for short English corporate suffixes (`inc`, `ltd`, `corp`, `llc`, `bank`, `group`).
    private static func containsBingLogoSpam(
        in rawText: String,
        targetTitle: String = "",
        checkWordBoundaryCorporate: Bool
    ) -> Bool {
        let lowerText = rawText.lowercased()
        let lowerTarget = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for token in bingLogoSpamTokens {
            if lowerText.contains(token) {
                if !lowerTarget.isEmpty && lowerTarget.contains(token) {
                    continue
                }
                return true
            }
        }
        if checkWordBoundaryCorporate {
            let textTokens = extractWordBoundaryLatinTokens(from: rawText)
            let targetTokens = extractWordBoundaryLatinTokens(from: targetTitle)
            for token in bingCorporateWordBoundaryTokens {
                if textTokens.contains(token) && !targetTokens.contains(token) {
                    return true
                }
            }
        }
        return false
    }

    private static let bingEntertainmentCues: [String] = [
        "电影", "电视", "剧集", "动漫", "番剧", "动画", "影院", "片名", "海报",
        "clearlogo", "tmdb", "fanart", "douban", "imdb", "movie", "series", "anime", "film", "drama",
    ]

    private static let chineseRegionAreaTagCues: [String] = [
        "大陆", "中国", "国产", "内地", "香港", "港剧", "港片", "台湾", "台剧",
        "华语", "国漫", "国产动漫", "国产动画", "悬疑国产",
    ]

    private static let chineseGenreTagCues: [String] = [
        "古装", "武侠", "仙侠", "历史", "年代", "宫廷", "玄幻", "民国", "谍战",
    ]

    private static let foreignOriginAreaTagCues: [String] = [
        "美国", "英国", "法国", "德国", "日本", "韩国", "欧美", "欧美剧", "英美",
        "日剧", "韩剧", "日漫", "日本动漫", "日本动画", "泰剧", "印度", "西班牙", "意大利", "加拿大",
        "澳大利亚", "澳洲", "澳剧", "海外", "俄罗斯", "墨西哥", "巴西", "瑞典",
        "丹麦", "挪威", "美剧", "英剧", "好莱坞", "漫威", "迪士尼", "皮克斯",
    ]

    private static let chineseOriginalLanguages: Set<String> = [
        "zh", "cn", "yue", "wuu", "cmn", "nan",
    ]

    private static let chineseOriginCountryCodes: Set<String> = [
        "CN", "TW", "HK", "SG", "MO",
    ]

    private static let foreignOriginalLanguages: Set<String> = [
        "en", "ja", "ko", "fr", "de", "es", "it", "ru", "th", "hi",
    ]

    private static let foreignOriginCountryCodes: Set<String> = [
        "US", "GB", "UK", "JP", "KR", "FR", "DE", "ES", "IT", "CA", "AU", "IN", "TH", "RU",
    ]

    /// Determines whether a title represents a Chinese-origin work whose ClearLogo should use
    /// Chinese script (rejecting English-only logos on Chinese/costume/period works).
    /// Explicitly checks Japanese / foreign region & TMDB language/country cues BEFORE generic
    /// genre cues (`古装`, `玄幻`, `历史`) so Japanese historical/fantasy anime are never
    /// misclassified as Chinese-only.
    public static func expectsChineseScript(
        title: String,
        area: String = "",
        tag: String = "",
        tmdbOriginalLanguage: String? = nil,
        tmdbOriginCountries: [String] = []
    ) -> Bool {
        let hasHan = title.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
        guard hasHan else { return false }

        let normOrigLang = (tmdbOriginalLanguage ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if chineseOriginalLanguages.contains(normOrigLang) || normOrigLang.hasPrefix("zh-") {
            return true
        }

        let upperCountries = Set(
            tmdbOriginCountries
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                .filter { !$0.isEmpty }
        )
        if !upperCountries.isDisjoint(with: chineseOriginCountryCodes) {
            return true
        }

        let combinedMeta = "\(area) \(tag)".lowercased()
        // Check explicit Chinese region cues first (e.g. 中国大陆 / 国漫 / 港剧 / 台剧).
        if chineseRegionAreaTagCues.contains(where: { combinedMeta.contains($0) }) {
            return true
        }

        // Check explicit foreign / Japanese cues BEFORE generic genre tags (古装 / 玄幻 / 历史).
        if foreignOriginAreaTagCues.contains(where: { combinedMeta.contains($0) }) {
            return false
        }
        if !combinedMeta.isEmpty,
           dcTokenRegex.firstMatch(
               in: combinedMeta,
               range: NSRange(combinedMeta.startIndex..., in: combinedMeta)
           ) != nil
        {
            return false
        }

        let baseLang = normOrigLang.split(separator: "-").first.map(String.init) ?? normOrigLang
        if !baseLang.isEmpty && foreignOriginalLanguages.contains(baseLang) {
            return false
        }

        if !upperCountries.isDisjoint(with: foreignOriginCountryCodes) {
            return false
        }

        if chineseGenreTagCues.contains(where: { combinedMeta.contains($0) }) {
            return true
        }

        return true
    }

    /// Rewrites a trailing `.svg` TMDB logo `file_path` (case-insensitive) to `.png` so TMDB's image
    /// CDN rasterizes vector logos into crisp transparent PNGs at `/t/p/original/<path>` (with `w500` fallback).
    public static func rewriteTmdbLogoPathForCdn(_ filePath: String) -> String {
        let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let normalized = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        if normalized.lowercased().hasSuffix(".svg") {
            return String(normalized.dropLast(4)) + ".png"
        }
        return normalized
    }

    /// Extracts prioritized transparent logo candidate URLs from Bing `images/async` HTML,
    /// combining upgraded Bing domestic edge CDN thumbnails (`turl`, `w=1200`) and original URLs (`murl`)
    /// with domestic-host prioritization, bidirectional motion-comic isolation, and interleaved racing order.
    public static func parseBingTransparentLogoCandidates(
        html: String,
        targetTitle: String = "",
        wantMotionComic: Bool = false
    ) -> [String] {
        guard !html.isEmpty else { return [] }
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(targetTitle)
        let targetCjkChars: [Character] = normTarget.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            return (0x4E00...0x9FFF).contains(scalar.value)
        }
        var seen = Set<String>()
        var turlCandidates: [(url: String, priority: Int, index: Int)] = []
        var murlCandidates: [(url: String, priority: Int, index: Int)] = []

        let fullRange = NSRange(html.startIndex..., in: html)
        for cardMatch in bingCardRegex.matches(in: html, range: fullRange) {
            let captureRange: NSRange
            if cardMatch.range(at: 1).location != NSNotFound {
                captureRange = cardMatch.range(at: 1)
            } else if cardMatch.range(at: 2).location != NSNotFound {
                captureRange = cardMatch.range(at: 2)
            } else {
                continue
            }
            guard let swiftRange = Range(captureRange, in: html) else { continue }
            let rawAttr = decodeHtmlEntities(String(html[swiftRange]))

            var murl = ""
            var turl = ""
            var cardTitle = ""
            var cardDesc = ""
            var cardPurl = ""
            if let obj = (try? JSONSerialization.jsonObject(with: Data(rawAttr.utf8))) as? [String: Any] {
                if let directMurl = obj["murl"] as? String {
                    murl = directMurl.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let directTurl = obj["turl"] as? String {
                    turl = directTurl.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                cardTitle = (obj["t"] as? String) ?? ""
                cardDesc = (obj["desc"] as? String) ?? ""
                cardPurl = (obj["purl"] as? String) ?? ""
            } else {
                let rawRange = NSRange(rawAttr.startIndex..., in: rawAttr)
                if let mMatch = bingMurlRegex.firstMatch(in: rawAttr, range: rawRange),
                   let mRange = Range(mMatch.range(at: 1), in: rawAttr)
                {
                    murl = String(rawAttr[mRange])
                        .replacingOccurrences(of: "\\/", with: "/")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let tMatch = bingTurlRegex.firstMatch(in: rawAttr, range: rawRange),
                   let tRange = Range(tMatch.range(at: 1), in: rawAttr)
                {
                    turl = String(rawAttr[tRange])
                        .replacingOccurrences(of: "\\/", with: "/")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            let murlLower = murl.lowercased()
            let hasValidMurl = murlLower.hasPrefix("http://") || murlLower.hasPrefix("https://")
            let turlLower = turl.lowercased()
            let hasValidTurl = turlLower.hasPrefix("http://") || turlLower.hasPrefix("https://")
            guard hasValidMurl || hasValidTurl else {
                continue
            }

            let cardMetaRaw = "\(cardTitle) \(cardDesc) \(cardPurl) \(murl)"
            let metaLower = "\(cardMetaRaw) \(turl)".lowercased()
            if containsBingLogoSpam(
                in: cardMetaRaw,
                targetTitle: targetTitle,
                checkWordBoundaryCorporate: true
            ) || containsBingLogoSpam(
                in: turl,
                targetTitle: targetTitle,
                checkWordBoundaryCorporate: false
            ) {
                continue
            }

            guard SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: wantMotionComic,
                candidateTitle: cardTitle,
                candidateContext: "\(cardDesc) \(cardPurl)",
                candidateUrl: hasValidMurl ? murl : turl
            ) else {
                continue
            }

            var relevanceBonus = 0
            if !normTarget.isEmpty {
                let normMeta = CuratedDiscoveryService.normalizeMatchKey("\(cardTitle) \(cardDesc) \(cardPurl) \(murl)")
                let exactMatch = !normMeta.isEmpty && normMeta.contains(normTarget)
                let cjkOverlapOk: Bool = {
                    guard targetCjkChars.count >= 2 else { return false }
                    let hits = targetCjkChars.filter { normMeta.contains($0) }.count
                    let needed = max(2, Int(ceil(Double(targetCjkChars.count) * 0.72)))
                    return hits >= needed
                }()
                let hasEntertainmentCue = bingEntertainmentCues.contains(where: { metaLower.contains($0) })
                guard exactMatch || (cjkOverlapOk && hasEntertainmentCue) else {
                    continue
                }
                if exactMatch && hasEntertainmentCue {
                    relevanceBonus = 4
                } else if exactMatch {
                    relevanceBonus = 2
                } else {
                    relevanceBonus = 1
                }
            }

            let murlPathLower = hasValidMurl ? (URLComponents(string: murl)?.path ?? murlLower).lowercased() : ""
            let isPng = murlPathLower.hasSuffix(".png")
            let hasLogoHint = murlLower.contains("clearlogo") || murlLower.contains("logo") || metaLower.contains("clearlogo")
            let hasPngHint = murlLower.contains("png") || metaLower.contains("png")

            let baseFormatPriority: Int
            if isPng && hasLogoHint {
                baseFormatPriority = 3 + relevanceBonus
            } else if isPng {
                baseFormatPriority = 2 + relevanceBonus
            } else if hasLogoHint || hasPngHint {
                baseFormatPriority = 1 + relevanceBonus
            } else {
                baseFormatPriority = relevanceBonus
            }

            if hasValidTurl {
                let upgradedTurl = upgradeBingTurlForHighRes(turl)
                if seen.insert(upgradedTurl).inserted {
                    let turlHost = URLComponents(string: upgradedTurl)?.host?.lowercased() ?? ""
                    let cdnBonus = isBingDomesticCdnHost(turlHost) ? 6 : 2
                    turlCandidates.append((upgradedTurl, baseFormatPriority + cdnBonus, turlCandidates.count))
                }
            }

            if hasValidMurl, seen.insert(murl).inserted {
                let murlHost = URLComponents(string: murl)?.host?.lowercased() ?? ""
                let domesticBonus = isLikelyDomesticImageHost(murlHost) ? 4 : 0
                murlCandidates.append((murl, baseFormatPriority + domesticBonus, murlCandidates.count))
            }
        }

        let sortedTurls = turlCandidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.index < rhs.index
        }.map(\.url)

        let sortedMurls = murlCandidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.index < rhs.index
        }.map(\.url)

        if sortedTurls.isEmpty {
            return sortedMurls
        }
        if sortedMurls.isEmpty {
            return sortedTurls
        }

        // Interleave fast domestic Bing CDN `turl`s with highest-priority original `murl`s
        // so parallel probing always races both domestic edge thumbnails and original PNGs.
        var interleaved: [String] = []
        interleaved.reserveCapacity(sortedTurls.count + sortedMurls.count)
        let maxCount = max(sortedTurls.count, sortedMurls.count)
        for i in 0..<maxCount {
            if i < sortedTurls.count {
                interleaved.append(sortedTurls[i])
            }
            if i < sortedMurls.count {
                interleaved.append(sortedMurls[i])
            }
        }
        return interleaved
    }

    private static func isBingDomesticCdnHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "cn.bing.net"
            || lower.hasSuffix(".cn.bing.net")
            || lower.hasSuffix(".mm.bing.net")
            || (lower.hasSuffix(".bing.net") && lower.contains("tse"))
    }

    private static func isLikelyDomesticImageHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if isBingDomesticCdnHost(lower) {
            return true
        }
        return lower.hasSuffix(".cn")
            || lower == "hdslb.com" || lower.hasSuffix(".hdslb.com")
            || lower == "doubanio.com" || lower.hasSuffix(".doubanio.com")
            || lower == "qpic.cn" || lower.hasSuffix(".qpic.cn")
            || lower.hasSuffix(".bdimg.com") || lower.hasSuffix(".baidu.com")
            || lower.hasSuffix(".bdstatic.com")
            || lower.hasSuffix(".qhimg.com") || lower.hasSuffix(".qhres.com")
            || lower.hasSuffix(".gtimg.com") || lower.hasSuffix(".myqcloud.com")
            || lower.hasSuffix(".alicdn.com") || lower.hasSuffix(".aliyuncs.com")
            || lower.hasSuffix(".byteimg.com") || lower.hasSuffix(".pstatp.com")
            || lower.hasSuffix(".iqiyipic.com") || lower.hasSuffix(".mgtv.com")
            || lower.hasSuffix(".ykimg.com") || lower.hasSuffix(".qiniucdn.com")
    }

    private static func upgradeBingTurlForHighRes(_ rawTurl: String) -> String {
        let trimmed = rawTurl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host?.lowercased(),
              isBingDomesticCdnHost(host)
        else {
            return trimmed
        }
        comps.scheme = "https"
        let pathLower = comps.path.lowercased()
        guard pathLower == "/th" || pathLower.hasPrefix("/th/") else {
            return comps.url?.absoluteString ?? trimmed
        }
        var preserved: [URLQueryItem] = []
        var hasPid = false
        for item in comps.queryItems ?? [] {
            let nameLower = item.name.lowercased()
            if nameLower == "id" {
                preserved.append(item)
            } else if nameLower == "pid" {
                hasPid = true
                preserved.append(item)
            }
        }
        if !hasPid {
            preserved.append(URLQueryItem(name: "pid", value: "ImgRaw"))
        }
        // Omit `c=7` (smart crop) which strips PNG alpha transparency on Bing edge thumbnails.
        preserved.append(contentsOf: [
            URLQueryItem(name: "w", value: "1200"),
            URLQueryItem(name: "rs", value: "1"),
            URLQueryItem(name: "r", value: "0"),
            URLQueryItem(name: "o", value: "5"),
        ])
        comps.queryItems = preserved
        return comps.url?.absoluteString ?? trimmed
    }

    /// V24 Bayesian popularity score combining TMDB `vote_average` and `vote_count` so a 1-vote `10.0`
    /// noise outlier cannot beat a widely upvoted official ClearLogo (e.g. 20 votes @ 5.5).
    /// Entries omitting `vote_count` (`<= 0`, e.g. read-only web scrape or synthetic tests) stay deterministically
    /// ordered by `vote_average` while ranking below verified multi-vote entries.
    public static func tmdbLogoBayesianPopularityScore(
        voteAverage: Double,
        voteCount: Int
    ) -> Double {
        let v = Double(max(0, voteCount))
        let r = min(max(voteAverage.isFinite ? voteAverage : 0.0, 0.0), 10.0)
        if v <= 0.0 {
            return r * 0.45
        }
        let m = 5.0
        let prior = 5.0
        let bayesianRating = (v / (v + m)) * r + (m / (v + m)) * prior
        let popularityBonus = min(log10(v + 1.0) * 1.8, 4.5)
        return bayesianRating + popularityBonus
    }

    private static func isExplicitSimplifiedChineseTag(rawLang: String, rawRegion: String) -> Bool {
        if rawLang == "cn"
            || rawLang == "zh-cn"
            || rawLang == "zh-sg"
            || rawLang == "zh-hans"
            || rawLang.hasPrefix("zh-hans-")
        {
            return true
        }
        if rawLang == "zh" && (rawRegion == "CN" || rawRegion == "SG") {
            return true
        }
        return false
    }

    private static func isExplicitTraditionalChineseTag(rawLang: String, rawRegion: String) -> Bool {
        if rawLang == "tw"
            || rawLang == "hk"
            || rawLang == "mo"
            || rawLang == "yue"
            || rawLang == "zh-tw"
            || rawLang == "zh-hk"
            || rawLang == "zh-mo"
            || rawLang == "zh-hant"
            || rawLang.hasPrefix("zh-hant-")
        {
            return true
        }
        if rawLang == "zh" && (rawRegion == "TW" || rawRegion == "HK" || rawRegion == "MO") {
            return true
        }
        return false
    }

    /// Pure, deterministic TMDB `/images` `logos[]` ranker with V24 Simplified-first Chinese ordering
    /// and `vote_count` Bayesian popularity tie-breaking:
    /// - Strict Chinese order: `zh-CN/zh-SG/zh-Hans/cn` > regionless `zh` > `zh-TW/zh-HK/zh-Hant/yue`.
    /// - When `isAnime == true`: retains `zh`, `ja`, `null`, and `en` candidates even when `expectsChineseScript == true`,
    ///   ranking `zh-CN/SG/Hans/cn` (10) > regionless `zh` (9) > `zh-TW/HK/Hant` (8) > `ja` (6) > `null` (5) > `en` (4) > other (0).
    /// - When `isAnime == false`: ranks `zh-CN/SG/Hans/cn` (8) > regionless `zh` (7) > `zh-TW/HK/Hant` (6) >
    ///   non-Chinese `originalLanguage` (4) > `en` (3) > `ja` (2) > `null` (1) > other (0) (filtering non-Chinese when `expectsChineseScript == true`).
    public static func rankTmdbLogoFilePaths(
        from logos: [[String: Any]],
        expectsChineseScript: Bool = false,
        originalLanguage: String? = nil,
        isAnime: Bool = false
    ) -> [String] {
        struct ScoredTmdbLogo {
            let path: String
            let langRank: Int
            let isTransparentFormat: Bool
            let aspectTier: Int
            let widthTier: Int
            let bayesianScore: Double
            let voteCount: Int
            let width: Int
            let index: Int
        }

        let normOriginalLang: String = {
            let cleaned = (originalLanguage ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !cleaned.isEmpty, cleaned != "null", cleaned != "xx" else { return "" }
            return cleaned.split(separator: "-").first.map(String.init) ?? cleaned
        }()
        let hasNonChineseOriginalLang = !normOriginalLang.isEmpty
            && !chineseOriginalLanguages.contains(normOriginalLang)
            && normOriginalLang != "zh"

        var scored: [ScoredTmdbLogo] = []
        var seen = Set<String>()

        for (idx, entry) in logos.enumerated() {
            guard let rawPath = entry["file_path"] as? String else { continue }
            let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            let lowerPath = path.lowercased()
            guard seen.insert(path).inserted else {
                continue
            }

            let isTransparentFormat = lowerPath.hasSuffix(".png") || lowerPath.hasSuffix(".svg")

            let rawLang: String
            if let langStr = entry["iso_639_1"] as? String {
                let cleaned = langStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                rawLang = (cleaned == "null" || cleaned == "xx") ? "" : cleaned
            } else {
                rawLang = ""
            }
            let baseLang = rawLang.split(separator: "-").first.map(String.init) ?? rawLang

            let rawRegion: String
            if let regionStr = entry["iso_3166_1"] as? String {
                let cleaned = regionStr.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                rawRegion = (cleaned == "NULL") ? "" : cleaned
            } else {
                rawRegion = ""
            }

            let isChineseLang = (rawLang == "zh"
                || rawLang == "cn"
                || rawLang == "yue"
                || rawLang == "tw"
                || rawLang == "hk"
                || rawLang == "mo"
                || rawLang.hasPrefix("zh-"))

            if !isAnime && expectsChineseScript && !rawLang.isEmpty && !isChineseLang {
                continue
            }

            let isExplicitSimplified = isExplicitSimplifiedChineseTag(rawLang: rawLang, rawRegion: rawRegion)
            let isExplicitTraditional = isExplicitTraditionalChineseTag(rawLang: rawLang, rawRegion: rawRegion)

            let langRank: Int
            if isAnime {
                if isExplicitSimplified {
                    langRank = 10
                } else if isChineseLang && !isExplicitTraditional {
                    langRank = 9
                } else if isExplicitTraditional {
                    langRank = 8
                } else if rawLang == "ja" || rawLang.hasPrefix("ja-") {
                    langRank = 6
                } else if rawLang.isEmpty {
                    langRank = 5
                } else if rawLang == "en" || rawLang.hasPrefix("en-") {
                    langRank = 4
                } else {
                    langRank = 0
                }
            } else {
                if isExplicitSimplified {
                    langRank = 8
                } else if isChineseLang && !isExplicitTraditional {
                    langRank = 7
                } else if isExplicitTraditional {
                    langRank = 6
                } else if hasNonChineseOriginalLang && !baseLang.isEmpty && baseLang == normOriginalLang {
                    langRank = 4
                } else if rawLang == "en" || rawLang.hasPrefix("en-") {
                    langRank = 3
                } else if rawLang == "ja" || rawLang.hasPrefix("ja-") {
                    langRank = 2
                } else if rawLang.isEmpty {
                    langRank = 1
                } else {
                    langRank = 0
                }
            }

            let width = max(0, (entry["width"] as? NSNumber)?.intValue ?? 0)
            let height = max(0, (entry["height"] as? NSNumber)?.intValue ?? 0)
            let explicitAspect = (entry["aspect_ratio"] as? NSNumber)?.doubleValue ?? 0.0
            let effectiveAspect: Double
            if explicitAspect > 0.0 {
                effectiveAspect = explicitAspect
            } else if width > 0 && height > 0 {
                effectiveAspect = Double(width) / Double(height)
            } else {
                effectiveAspect = 0.0
            }

            let aspectTier: Int
            if effectiveAspect >= 1.3 {
                aspectTier = 2
            } else if effectiveAspect == 0.0 {
                aspectTier = 1
            } else {
                aspectTier = 0
            }

            let widthTier: Int
            if width >= 200 {
                widthTier = 2
            } else if width == 0 {
                widthTier = 1
            } else {
                widthTier = 0
            }

            let voteAverage = (entry["vote_average"] as? NSNumber)?.doubleValue ?? 0.0
            let voteCount = max(0, (entry["vote_count"] as? NSNumber)?.intValue ?? 0)
            let bayesianScore = tmdbLogoBayesianPopularityScore(voteAverage: voteAverage, voteCount: voteCount)

            scored.append(
                ScoredTmdbLogo(
                    path: path,
                    langRank: langRank,
                    isTransparentFormat: isTransparentFormat,
                    aspectTier: aspectTier,
                    widthTier: widthTier,
                    bayesianScore: bayesianScore,
                    voteCount: voteCount,
                    width: width,
                    index: idx
                )
            )
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.langRank != rhs.langRank { return lhs.langRank > rhs.langRank }
                if lhs.isTransparentFormat != rhs.isTransparentFormat {
                    return lhs.isTransparentFormat && !rhs.isTransparentFormat
                }
                if lhs.aspectTier != rhs.aspectTier { return lhs.aspectTier > rhs.aspectTier }
                if lhs.widthTier != rhs.widthTier { return lhs.widthTier > rhs.widthTier }
                if abs(lhs.bayesianScore - rhs.bayesianScore) > 1e-9 {
                    return lhs.bayesianScore > rhs.bayesianScore
                }
                if lhs.voteCount != rhs.voteCount { return lhs.voteCount > rhs.voteCount }
                if lhs.width != rhs.width { return lhs.width > rhs.width }
                return lhs.index < rhs.index
            }
            .map(\.path)
    }

    /// V24 Phase 2 non-Chinese ClearLogo fallback ranker used when no valid Chinese logo exists.
    /// Ranks non-Chinese candidates by combining Bayesian vote popularity (`vote_count` + `vote_average`)
    /// with international readability & official original-language preference so high-popularity English (`en`)
    /// or official original-language logos win over 1-vote obscure-language noise.
    public static func rankTmdbFallbackLogoFilePaths(
        from logos: [[String: Any]],
        originalLanguage: String? = nil,
        isAnime: Bool = false
    ) -> [String] {
        struct ScoredFallbackLogo {
            let path: String
            let isTransparentFormat: Bool
            let aspectTier: Int
            let widthTier: Int
            let compositeScore: Double
            let voteCount: Int
            let width: Int
            let index: Int
        }

        let normOriginalLang: String = {
            let cleaned = (originalLanguage ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !cleaned.isEmpty, cleaned != "null", cleaned != "xx" else { return "" }
            return cleaned.split(separator: "-").first.map(String.init) ?? cleaned
        }()
        let hasNonChineseOriginalLang = !normOriginalLang.isEmpty
            && !chineseOriginalLanguages.contains(normOriginalLang)
            && normOriginalLang != "zh"

        var scored: [ScoredFallbackLogo] = []
        var seen = Set<String>()

        for (idx, entry) in logos.enumerated() {
            guard let rawPath = entry["file_path"] as? String else { continue }
            let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            guard seen.insert(path).inserted else { continue }

            let rawLang: String
            if let langStr = entry["iso_639_1"] as? String {
                let cleaned = langStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                rawLang = (cleaned == "null" || cleaned == "xx") ? "" : cleaned
            } else {
                rawLang = ""
            }
            let baseLang = rawLang.split(separator: "-").first.map(String.init) ?? rawLang
            let isChineseLang = (rawLang == "zh"
                || rawLang == "cn"
                || rawLang == "yue"
                || rawLang == "tw"
                || rawLang == "hk"
                || rawLang == "mo"
                || rawLang.hasPrefix("zh-"))
            if isChineseLang {
                continue
            }

            let lowerPath = path.lowercased()
            let isTransparentFormat = lowerPath.hasSuffix(".png") || lowerPath.hasSuffix(".svg")

            let width = max(0, (entry["width"] as? NSNumber)?.intValue ?? 0)
            let height = max(0, (entry["height"] as? NSNumber)?.intValue ?? 0)
            let explicitAspect = (entry["aspect_ratio"] as? NSNumber)?.doubleValue ?? 0.0
            let effectiveAspect: Double
            if explicitAspect > 0.0 {
                effectiveAspect = explicitAspect
            } else if width > 0 && height > 0 {
                effectiveAspect = Double(width) / Double(height)
            } else {
                effectiveAspect = 0.0
            }

            let aspectTier: Int = effectiveAspect >= 1.3 ? 2 : (effectiveAspect == 0.0 ? 1 : 0)
            let widthTier: Int = width >= 200 ? 2 : (width == 0 ? 1 : 0)

            let voteAverage = (entry["vote_average"] as? NSNumber)?.doubleValue ?? 0.0
            let voteCount = max(0, (entry["vote_count"] as? NSNumber)?.intValue ?? 0)
            let bayesian = tmdbLogoBayesianPopularityScore(voteAverage: voteAverage, voteCount: voteCount)

            let readabilityBonus: Double
            if baseLang == "en" {
                readabilityBonus = (normOriginalLang == "en") ? 4.0 : 3.2
            } else if hasNonChineseOriginalLang && !baseLang.isEmpty && baseLang == normOriginalLang {
                readabilityBonus = (isAnime && baseLang == "ja") ? 3.6 : 3.2
            } else if isAnime && baseLang == "ja" {
                readabilityBonus = 3.2
            } else if rawLang.isEmpty {
                readabilityBonus = 1.4
            } else {
                readabilityBonus = 0.0
            }

            scored.append(
                ScoredFallbackLogo(
                    path: path,
                    isTransparentFormat: isTransparentFormat,
                    aspectTier: aspectTier,
                    widthTier: widthTier,
                    compositeScore: bayesian + readabilityBonus,
                    voteCount: voteCount,
                    width: width,
                    index: idx
                )
            )
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.isTransparentFormat != rhs.isTransparentFormat {
                    return lhs.isTransparentFormat && !rhs.isTransparentFormat
                }
                if lhs.aspectTier != rhs.aspectTier { return lhs.aspectTier > rhs.aspectTier }
                if lhs.widthTier != rhs.widthTier { return lhs.widthTier > rhs.widthTier }
                if abs(lhs.compositeScore - rhs.compositeScore) > 1e-9 {
                    return lhs.compositeScore > rhs.compositeScore
                }
                if lhs.voteCount != rhs.voteCount { return lhs.voteCount > rhs.voteCount }
                if lhs.width != rhs.width { return lhs.width > rhs.width }
                return lhs.index < rhs.index
            }
            .map(\.path)
    }

    /// Parses TMDB `/images` response JSON and returns ranked logo `file_path`s via `rankTmdbLogoFilePaths(from:expectsChineseScript:originalLanguage:isAnime:)`.
    public static func parseTmdbLogoPaths(
        data: Data,
        expectsChineseScript: Bool = false,
        originalLanguage: String? = nil,
        isAnime: Bool = false
    ) -> [String] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let logos = decoded["logos"] as? [[String: Any]]
        else {
            return []
        }
        return rankTmdbLogoFilePaths(
            from: logos,
            expectsChineseScript: expectsChineseScript,
            originalLanguage: originalLanguage,
            isAnime: isAnime
        )
    }

    /// Whitelist of explicit Bilibili PGC official logo field names.
    /// Cover/poster/square/badge/`images` fields are strictly excluded.
    public static let bilibiliExplicitLogoFieldKeys: [String] = [
        "title_logo", "horizontal_logo", "logo", "title_img", "word_logo",
        "logo_url", "clear_logo", "clearlogo", "series_logo",
    ]

    /// Extracts ONLY explicit official logo field URLs from a Bilibili PGC item or season JSON dictionary
    /// (including nested `series`, `media_info`, `display_info`, and `seasons[]`).
    /// Strictly ignores `cover`, `square_cover`, `horizontal_cover_16_9`, `horizontal_cover_16_10`,
    /// `badge`, `badge_info`, `images`, and `styles`.
    public static func extractBilibiliExplicitLogoUrls(from dict: [String: Any]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()

        func appendIfEligible(_ raw: String) {
            guard let clean = normalizeEligibleBilibiliLogoUrl(raw),
                  seen.insert(clean).inserted
            else {
                return
            }
            out.append(clean)
        }

        func collectExplicitLogoFields(in map: [String: Any]) {
            for fieldKey in bilibiliExplicitLogoFieldKeys {
                if let strVal = map[fieldKey] as? String {
                    appendIfEligible(strVal)
                } else if let subMap = map[fieldKey] as? [String: Any] {
                    for nestedKey in ["url", "src", "img", "png", "logo"] {
                        if let nestedStr = subMap[nestedKey] as? String {
                            appendIfEligible(nestedStr)
                        }
                    }
                }
            }
        }

        // 1. Top-level explicit official logo fields ONLY
        collectExplicitLogoFields(in: dict)

        // 2. Explicit nested metadata objects ONLY (never `images`, `styles`, `cover`, or `badge`)
        for containerKey in ["series", "media_info", "display_info"] {
            if let subMap = dict[containerKey] as? [String: Any] {
                collectExplicitLogoFields(in: subMap)
            }
        }

        // 3. Explicit nested `seasons[]` logo entries ONLY
        if let seasons = dict["seasons"] as? [[String: Any]] {
            for season in seasons.prefix(6) {
                collectExplicitLogoFields(in: season)
                for containerKey in ["series", "media_info", "display_info"] {
                    if let subMap = season[containerKey] as? [String: Any] {
                        collectExplicitLogoFields(in: subMap)
                    }
                }
            }
        }

        return out
    }

    /// Parses Bilibili PGC search JSON and returns explicit official logo URLs for matched works.
    public static func parseBilibiliSearchExplicitLogoUrls(
        data: Data,
        targetTitle: String,
        year: String = "",
        wantMotionComic: Bool = false
    ) -> [String] {
        parseBilibiliSearchLogoBatch(
            data: data,
            targetTitle: targetTitle,
            year: year,
            wantMotionComic: wantMotionComic
        ).urls
    }

    // MARK: - Tencent Video & iQIYI Official Transparent ClearLogo Parsers

    private static let domesticBrandLogoNoiseTokens: [String] = [
        "qq_logo", "tencent_logo", "v_logo", "iqiyi_logo", "qiyi_logo",
        "favicon", "vip_icon", "site_logo", "brand_logo", "nav_logo",
        "header_logo", "footer_logo", "channel_logo", "sprite", "avatar",
        "qrcode", "watermark",
    ]

    /// Parses Tencent Video (`v.qq.com`) search HTML / embedded SSR JSON payloads for official transparent
    /// title logo URLs (`image_title`, `title_logo`, `name_pic`, `title_img`, `logo_url`, `title_pic`, `logo`)
    /// matching `targetTitle` and enforcing bidirectional motion-comic work-form isolation.
    public static func parseTencentOfficialLogoUrls(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool = false
    ) -> [String] {
        extractDomesticOfficialLogoUrls(
            html: html,
            targetTitle: targetTitle,
            wantMotionComic: wantMotionComic
        )
    }

    /// Parses iQIYI search HTML / embedded SSR JSON payloads for official transparent title logo URLs
    /// (`image_title`, `title_logo`, `name_pic`, `title_img`, `logo_url`, `title_pic`, `logo`)
    /// matching `targetTitle` and enforcing bidirectional motion-comic work-form isolation.
    public static func parseIqiyiOfficialLogoUrls(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool = false
    ) -> [String] {
        extractDomesticOfficialLogoUrls(
            html: html,
            targetTitle: targetTitle,
            wantMotionComic: wantMotionComic
        )
    }

    private static func extractDomesticOfficialLogoUrls(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool
    ) -> [String] {
        extractDomesticOfficialLogoCandidates(
            html: html,
            targetTitle: targetTitle,
            wantMotionComic: wantMotionComic
        ).map(\.url)
    }

    private static func extractDomesticOfficialLogoCandidates(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool
    ) -> [DomesticLogoCandidate] {
        guard !html.isEmpty else { return [] }
        let cleanedTarget = CanonicalTitleCleaner.clean(targetTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTarget = cleanedTarget.isEmpty
            ? targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            : cleanedTarget
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(effectiveTarget)
        guard !normTarget.isEmpty else { return [] }

        var scored: [(url: String, priority: Int, titleScore: Int, index: Int)] = []
        var seen = Set<String>()
        let fullRange = NSRange(html.startIndex..., in: html)

        func cardTitleMatchScore(explicitTitles: [String], cardContext: String) -> Int {
            if !explicitTitles.isEmpty {
                var best = 0
                for cand in explicitTitles {
                    let normRaw = CuratedDiscoveryService.normalizeMatchKey(cand)
                    let normClean = CuratedDiscoveryService.normalizeMatchKey(CanonicalTitleCleaner.clean(cand))
                    if (!normRaw.isEmpty && normRaw == normTarget)
                        || (!normClean.isEmpty && normClean == normTarget)
                    {
                        return 100
                    }
                    let sRaw = CuratedDiscoveryService.titleMatchScore(
                        targetTitle: effectiveTarget,
                        candidateTitle: cand
                    )
                    let sClean = CuratedDiscoveryService.titleMatchScore(
                        targetTitle: effectiveTarget,
                        candidateTitle: CanonicalTitleCleaner.clean(cand)
                    )
                    best = max(best, max(sRaw, sClean))
                }
                return best
            }
            let normContext = CuratedDiscoveryService.normalizeMatchKey(cardContext)
            return (!normContext.isEmpty && normContext.contains(normTarget)) ? 65 : 0
        }

        // 1. JSON SSR / embedded object logo properties (`image_title`, `title_logo`, `name_pic`, etc.)
        for match in domesticOfficialLogoJsonFieldRegex.matches(in: html, range: fullRange) {
            guard let keyRange = Range(match.range(at: 1), in: html),
                  let urlRange = Range(match.range(at: 2), in: html),
                  let fullSwiftRange = Range(match.range, in: html)
            else {
                continue
            }
            let fieldKey = String(html[keyRange]).lowercased()
            let rawUrl = unescapeJsonUrlString(String(html[urlRange]))
            guard let normalizedUrl = normalizeEligibleDomesticLogoUrl(rawUrl) else { continue }
            let lowerUrl = normalizedUrl.lowercased()
            if domesticBrandLogoNoiseTokens.contains(where: { lowerUrl.contains($0) }) {
                continue
            }

            let cardContext = extractEnclosingCardContext(in: html, around: fullSwiftRange)
            if containsBingLogoSpam(
                in: cardContext,
                targetTitle: effectiveTarget,
                checkWordBoundaryCorporate: false
            ) {
                continue
            }

            let cardRange = NSRange(cardContext.startIndex..., in: cardContext)
            var extractedTitles: [String] = []
            for tm in domesticOfficialTitleFieldRegex.matches(in: cardContext, range: cardRange) {
                if let tr = Range(tm.range(at: 1), in: cardContext) {
                    let rawVal = unescapeJsonUrlString(String(cardContext[tr]))
                    let stripped = stripHtmlTags(decodeHtmlEntities(rawVal))
                    if !stripped.isEmpty {
                        extractedTitles.append(stripped)
                    }
                }
            }

            let titleScore = cardTitleMatchScore(explicitTitles: extractedTitles, cardContext: cardContext)
            guard titleScore >= 60 else {
                continue
            }

            let primaryCardTitle = extractedTitles.first ?? ""
            guard SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: wantMotionComic,
                candidateTitle: primaryCardTitle.isEmpty ? cardContext : primaryCardTitle,
                candidateContext: cardContext,
                candidateUrl: normalizedUrl
            ) else {
                continue
            }

            guard seen.insert(normalizedUrl).inserted else { continue }
            var priority = (fieldKey == "logo") ? 1 : 4
            let pathLower = (URLComponents(string: normalizedUrl)?.path ?? lowerUrl).lowercased()
            if pathLower.hasSuffix(".png") || lowerUrl.contains("png") {
                priority += 3
            }
            if let host = URLComponents(string: normalizedUrl)?.host, isLikelyDomesticImageHost(host) {
                priority += 2
            }
            // Only explicit official title-logo fields qualify for high-score calligraphy OCR fallback.
            let isExplicitLogoField = fieldKey == "title_logo" || fieldKey == "image_title"
                || fieldKey == "name_pic" || fieldKey == "title_img" || fieldKey == "logo_url"
                || fieldKey == "titleimg" || fieldKey == "titlelogo" || fieldKey == "imagetitle"
                || fieldKey == "logourl" || fieldKey == "namepic"
            let effectiveScore = isExplicitLogoField ? titleScore : min(titleScore, 80)
            scored.append((normalizedUrl, priority, effectiveScore, scored.count))
        }

        // 2. Explicit HTML `<img class="...title_logo...">` fallback tags
        for match in domesticOfficialLogoImgTagRegex.matches(in: html, range: fullRange) {
            guard let tagSwiftRange = Range(match.range, in: html) else { continue }
            let tagHtml = String(html[tagSwiftRange])
            let tagNsRange = NSRange(tagHtml.startIndex..., in: tagHtml)
            guard let srcMatch = htmlImgSrcAttrRegex.firstMatch(in: tagHtml, range: tagNsRange),
                  let srcRange = Range(srcMatch.range(at: 1), in: tagHtml)
            else {
                continue
            }
            let rawUrl = decodeHtmlEntities(String(tagHtml[srcRange]))
            guard let normalizedUrl = normalizeEligibleDomesticLogoUrl(rawUrl) else { continue }
            let lowerUrl = normalizedUrl.lowercased()
            if domesticBrandLogoNoiseTokens.contains(where: { lowerUrl.contains($0) }) {
                continue
            }

            var altTitles: [String] = []
            for am in htmlImgAltAttrRegex.matches(in: tagHtml, range: tagNsRange) {
                if let ar = Range(am.range(at: 1), in: tagHtml) {
                    let altVal = stripHtmlTags(decodeHtmlEntities(String(tagHtml[ar])))
                    if !altVal.isEmpty { altTitles.append(altVal) }
                }
            }
            let winStart = html.index(tagSwiftRange.lowerBound, offsetBy: -350, limitedBy: html.startIndex) ?? html.startIndex
            let winEnd = html.index(tagSwiftRange.upperBound, offsetBy: 350, limitedBy: html.endIndex) ?? html.endIndex
            let cardContext = stripHtmlTags(decodeHtmlEntities(String(html[winStart..<winEnd])))
            if containsBingLogoSpam(
                in: cardContext,
                targetTitle: effectiveTarget,
                checkWordBoundaryCorporate: false
            ) {
                continue
            }
            let titleScore = cardTitleMatchScore(explicitTitles: altTitles, cardContext: cardContext)
            guard titleScore >= 60 else {
                continue
            }
            let primaryAlt = altTitles.first ?? ""
            guard SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: wantMotionComic,
                candidateTitle: primaryAlt.isEmpty ? cardContext : primaryAlt,
                candidateContext: cardContext,
                candidateUrl: normalizedUrl
            ) else {
                continue
            }
            guard seen.insert(normalizedUrl).inserted else { continue }
            var priority = 3
            if lowerUrl.contains(".png") { priority += 2 }
            scored.append((normalizedUrl, priority, titleScore, scored.count))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                if lhs.titleScore != rhs.titleScore { return lhs.titleScore > rhs.titleScore }
                return lhs.index < rhs.index
            }
            .map { DomesticLogoCandidate(url: $0.url, titleMatchScore: $0.titleScore) }
    }

    /// Parses Youku official drama search SSR HTML for transparent `titleImg` / `titleLogo` logo URLs.
    public static func parseYoukuOfficialLogoUrls(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool = false
    ) -> [String] {
        extractDomesticOfficialLogoCandidates(
            html: html,
            targetTitle: targetTitle,
            wantMotionComic: wantMotionComic
        ).map(\.url)
    }

    /// Extracts title-matched Tencent Video cover detail page URLs (`https://v.qq.com/x/cover/<cid>.html`)
    /// from Tencent search SSR HTML for 2-hop `image_title` / `title_logo` extraction when search cards
    /// omit the logo field directly.
    public static func extractTencentCoverPageUrls(
        html: String,
        targetTitle: String,
        wantMotionComic: Bool = false
    ) -> [String] {
        guard !html.isEmpty else { return [] }
        let cleanedTarget = CanonicalTitleCleaner.clean(targetTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTarget = cleanedTarget.isEmpty
            ? targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            : cleanedTarget
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(effectiveTarget)
        guard !normTarget.isEmpty else { return [] }

        let fullRange = NSRange(html.startIndex..., in: html)
        var scored: [(url: String, score: Int, index: Int)] = []
        var seenCids = Set<String>()

        for match in tencentCoverLinkRegex.matches(in: html, range: fullRange) {
            let cidRange: NSRange
            if match.range(at: 1).location != NSNotFound {
                cidRange = match.range(at: 1)
            } else if match.range(at: 2).location != NSNotFound {
                cidRange = match.range(at: 2)
            } else {
                continue
            }
            guard let swiftCidRange = Range(cidRange, in: html),
                  let fullSwiftRange = Range(match.range, in: html)
            else {
                continue
            }
            let cid = String(html[swiftCidRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cid.isEmpty, seenCids.insert(cid).inserted else { continue }

            let anchorInfo = extractEnclosingAnchorTitles(in: html, around: fullSwiftRange)
            let cardContext: String
            var extractedTitles: [String] = []
            if let anchorInfo, !anchorInfo.titles.isEmpty {
                cardContext = anchorInfo.anchorSlice
                extractedTitles = anchorInfo.titles
            } else {
                cardContext = extractEnclosingCardContext(in: html, around: fullSwiftRange)
                let cardRange = NSRange(cardContext.startIndex..., in: cardContext)
                for tm in domesticOfficialTitleFieldRegex.matches(in: cardContext, range: cardRange) {
                    if let tr = Range(tm.range(at: 1), in: cardContext) {
                        let rawVal = unescapeJsonUrlString(String(cardContext[tr]))
                        let stripped = stripHtmlTags(decodeHtmlEntities(rawVal))
                        if !stripped.isEmpty { extractedTitles.append(stripped) }
                    }
                }
            }

            var bestScore = 0
            if !extractedTitles.isEmpty {
                for cand in extractedTitles {
                    let s1 = CuratedDiscoveryService.titleMatchScore(targetTitle: effectiveTarget, candidateTitle: cand)
                    let s2 = CuratedDiscoveryService.titleMatchScore(
                        targetTitle: effectiveTarget,
                        candidateTitle: CanonicalTitleCleaner.clean(cand)
                    )
                    bestScore = max(bestScore, max(s1, s2))
                }
            } else {
                let normCtx = CuratedDiscoveryService.normalizeMatchKey(cardContext)
                if normCtx.contains(normTarget) {
                    bestScore = 70
                }
            }
            guard bestScore >= 60 else { continue }

            let primaryCardTitle = extractedTitles.first ?? ""
            guard SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: wantMotionComic,
                candidateTitle: primaryCardTitle.isEmpty ? cardContext : primaryCardTitle,
                candidateContext: cardContext
            ) else {
                continue
            }
            let coverUrl = "https://\(tencentVideoHost)/x/cover/\(cid).html"
            scored.append((coverUrl, bestScore, scored.count))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .prefix(2)
            .map(\.url)
    }

    /// Isolates the enclosing HTML `<a ...>...</a>` element around a matched link URL and extracts
    /// its own `title`/`alt` attributes and inner visible text so sibling links in the same list
    /// container cannot bleed their titles across cards.
    private static func extractEnclosingAnchorTitles(
        in html: String,
        around matchRange: Range<String.Index>
    ) -> (anchorSlice: String, titles: [String])? {
        var openIdx: String.Index?
        var cursor = matchRange.lowerBound
        var scanned = 0
        while cursor > html.startIndex && scanned < 240 {
            cursor = html.index(before: cursor)
            scanned += 1
            let ch = html[cursor]
            if ch == ">" {
                return nil
            }
            if ch == "<" {
                let nextIdx = html.index(after: cursor)
                if nextIdx < matchRange.lowerBound {
                    let tagChar = html[nextIdx]
                    if tagChar == "a" || tagChar == "A" {
                        let afterTag = html.index(after: nextIdx)
                        if afterTag < html.endIndex {
                            let ws = html[afterTag]
                            if ws == " " || ws == "\t" || ws == "\n" || ws == "\r" || ws == ">" {
                                openIdx = cursor
                            }
                        }
                    }
                }
                break
            }
        }
        guard let anchorStart = openIdx else { return nil }

        let searchEnd = html.index(
            matchRange.upperBound,
            offsetBy: 480,
            limitedBy: html.endIndex
        ) ?? html.endIndex
        let forwardWindow = html[matchRange.upperBound..<searchEnd]
        guard let closeRange = forwardWindow.range(of: "</a>", options: .caseInsensitive) else {
            return nil
        }
        let beforeClose = html[matchRange.upperBound..<closeRange.lowerBound]
        if beforeClose.range(of: "<a ", options: .caseInsensitive) != nil {
            return nil
        }

        let anchorSlice = String(html[anchorStart..<closeRange.upperBound])
        var titles: [String] = []
        var seenTitles = Set<String>()
        let sliceRange = NSRange(anchorSlice.startIndex..., in: anchorSlice)
        for am in htmlImgAltAttrRegex.matches(in: anchorSlice, range: sliceRange) {
            if let r = Range(am.range(at: 1), in: anchorSlice) {
                let stripped = stripHtmlTags(decodeHtmlEntities(String(anchorSlice[r])))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty, seenTitles.insert(stripped).inserted {
                    titles.append(stripped)
                }
            }
        }
        if let openTagEnd = anchorSlice.firstIndex(of: ">"),
           let closeTagStart = anchorSlice.range(of: "</a>", options: [.caseInsensitive, .backwards])?.lowerBound,
           anchorSlice.index(after: openTagEnd) < closeTagStart
        {
            let innerRaw = String(anchorSlice[anchorSlice.index(after: openTagEnd)..<closeTagStart])
            let innerText = stripHtmlTags(decodeHtmlEntities(innerRaw))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !innerText.isEmpty, seenTitles.insert(innerText).inserted {
                titles.append(innerText)
            }
        }
        return (anchorSlice, titles)
    }

    private static func extractEnclosingCardContext(
        in text: String,
        around matchRange: Range<String.Index>
    ) -> String {
        let maxScan = 1600
        var openIdx: String.Index?
        var depth = 0
        var scanned = 0
        var cursor = matchRange.lowerBound
        while cursor > text.startIndex && scanned < maxScan {
            cursor = text.index(before: cursor)
            scanned += 1
            let ch = text[cursor]
            if ch == "}" {
                depth += 1
            } else if ch == "{" {
                if depth == 0 {
                    openIdx = cursor
                    break
                }
                depth -= 1
            }
        }

        var closeIdx: String.Index?
        depth = 0
        scanned = 0
        cursor = matchRange.upperBound
        while cursor < text.endIndex && scanned < maxScan {
            let ch = text[cursor]
            cursor = text.index(after: cursor)
            scanned += 1
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                if depth == 0 {
                    closeIdx = cursor
                    break
                }
                depth -= 1
            }
        }

        if let start = openIdx, let end = closeIdx, start < end {
            return String(text[start..<end])
        }
        let fallbackStart = text.index(matchRange.lowerBound, offsetBy: -350, limitedBy: text.startIndex) ?? text.startIndex
        let fallbackEnd = text.index(matchRange.upperBound, offsetBy: 350, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[fallbackStart..<fallbackEnd])
    }

    private static func unescapeJsonUrlString(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "\\u0026", with: "&", options: .caseInsensitive)
            .replacingOccurrences(of: "\\u003D", with: "=", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeEligibleDomesticLogoUrl(_ raw: String) -> String? {
        let decoded = decodeHtmlEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return nil }
        var normalized = decoded
        if normalized.hasPrefix("//") {
            normalized = "https:\(normalized)"
        } else if normalized.lowercased().hasPrefix("http://") {
            let lower = normalized.lowercased()
            if !lower.hasPrefix("http://127.0.0.1") && !lower.hasPrefix("http://localhost") {
                normalized = "https://" + normalized.dropFirst(7)
            }
        }
        guard let comps = URLComponents(string: normalized),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host?.lowercased(),
              !host.isEmpty
        else {
            return nil
        }
        let basePath = comps.path.lowercased().split(separator: "@", maxSplits: 1).first.map(String.init) ?? comps.path.lowercased()
        if basePath.hasSuffix(".svg") || basePath.hasSuffix(".gif") || basePath.hasSuffix(".ico") {
            return nil
        }
        return normalized
    }

    // MARK: - Wikimedia / Wikipedia Zero-VPN Logo Parsers & Bing Fallback Query Builder

    private static let wikimediaLogoNameCues: [String] = [
        "logo", "wordmark", "title", "logotype", "clearlogo", "标志", "片名", "剧名",
    ]

    private static let wikimediaRejectedFileTokens: [String] = [
        "commons-logo", "commons_logo", "wikimedia", "wikipedia", "wikiquote",
        "wiktionary", "wikibooks", "wikinews", "wikisource", "wikiversity",
        "wikivoyage", "wikidata", "mediawiki", "wiki", "ambox", "flag_of",
        "flag of", "padlock", "question_book", "question book", "edit-clear",
        "edit_clear", "star_full", "star full", "disambig", "portal",
        "imbox", "cmbox", "ombox", "tmbox", "fmbox", "nuvola", "crystal_clear",
        "crystal clear", "gnome-", "tango-", "symbol_", "pd-icon", "cc-by",
        "cc_by", "copyright", "stub", "red_pog", "blue_pog",
        "netflix_logo", "netflix logo", "hbo_logo", "hbo logo",
        "disney+_logo", "bilibili_logo", "imdb_logo", "douban_logo",
    ]

    private static let wikimediaCorporateWordBoundaryTokens: [String] = [
        "maritime", "shipping", "holdings", "logistics", "corp", "corporation",
        "llc", "ltd", "limited", "inc", "gmbh", "plc", "group", "bank",
        "banking", "finance", "financial", "insurance", "company", "brand",
        "trademark", "ventures", "consulting", "solutions", "industries",
        "telecom", "airlines", "airways", "motors", "automotive", "pharma",
        "pharmaceutical", "realty", "construction", "engineering", "energy",
        "petroleum", "chemicals", "university", "college", "hospital", "clinic",
        "hotel", "resort", "brewery", "winery", "supermarket", "wholesale",
    ]

    private static let wikimediaCorporateCjkTokens: [String] = [
        "有限公司", "有限责任公司", "股份有限公司", "集团", "航运", "海运",
        "企业", "商标", "银行", "实业", "商贸", "物流", "金融", "证券",
        "保险", "地产", "房产", "医院", "大学", "学院", "酒店", "航空",
    ]

    private static let wikimediaFilmTvPageTitleCues: [String] = [
        "(film)", "(movie)", "(tv series)", "(miniseries)", "(animated series)",
        "(anime)", "(television)", "(电影)", "(电视剧)", "(动画)", "(动漫)",
        "(网络剧)", "(网剧)", "(纪录片)", "(综艺)", "年电影)", "年电视剧)",
    ]

    private static let wikimediaCorporatePageTitleDisambiguators: [String] = [
        "(company)", "(corporation)", "(bank)", "(brand)", "(organization)",
        "(airline)", "(university)", "(公司)", "(企业)", "(品牌)", "(银行)", "(集团)",
    ]

    private static let bingCorporateNegativeTokens: [String] = [
        "有限公司", "集团", "企业", "商标",
        "company", "corp", "inc", "ltd", "maritime", "bank",
    ]

    private static let bingCjkCorporateNegativeTokens: [String] = [
        "有限公司", "集团", "企业", "商标",
    ]

    /// Extracts lowercase ASCII word tokens (`[a-z0-9]+`) with camelCase boundary splitting so
    /// `"FjordMaritimeLogo"` yields `{"fjord", "maritime", "logo"}` while `"InceptionLogo"` yields
    /// `{"inception", "logo"}` without falsely matching `"inc"`.
    private static func extractWordBoundaryLatinTokens(from raw: String) -> Set<String> {
        guard !raw.isEmpty else { return [] }
        let scalars = Array(raw.unicodeScalars)
        var tokens = Set<String>()
        var current = ""
        current.reserveCapacity(16)

        func flush() {
            if !current.isEmpty {
                tokens.insert(current.lowercased())
                current.removeAll(keepingCapacity: true)
            }
        }

        func isUpper(_ v: UInt32) -> Bool { (0x41...0x5A).contains(v) }
        func isLower(_ v: UInt32) -> Bool { (0x61...0x7A).contains(v) }
        func isDigit(_ v: UInt32) -> Bool { (0x30...0x39).contains(v) }

        for i in 0..<scalars.count {
            let s = scalars[i]
            let v = s.value
            if isUpper(v) || isLower(v) || isDigit(v) {
                if isUpper(v) && !current.isEmpty {
                    let prevV = scalars[i - 1].value
                    let nextIsLower = (i + 1 < scalars.count) && isLower(scalars[i + 1].value)
                    if isLower(prevV) || isDigit(prevV) || (isUpper(prevV) && nextIsLower) {
                        flush()
                    }
                }
                current.unicodeScalars.append(s)
            } else {
                flush()
            }
        }
        flush()
        return tokens
    }

    /// Returns `true` when `rawFileTitle` contains a corporate/industry trademark token
    /// that does not belong to the target movie/series titles.
    private static func containsBlockedWikimediaCorporateToken(
        in rawFileTitle: String,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> Bool {
        var targetParts: [String] = []
        if !targetTitle.isEmpty { targetParts.append(targetTitle) }
        if let orig = originalTitle, !orig.isEmpty { targetParts.append(orig) }
        targetParts.append(contentsOf: akaTitles)
        let targetCombined = targetParts.joined(separator: " ")
        let targetLower = targetCombined.lowercased()
        let targetTokens = extractWordBoundaryLatinTokens(from: targetCombined)

        let fileLower = rawFileTitle.lowercased()
        for cjk in wikimediaCorporateCjkTokens {
            if fileLower.contains(cjk) && !targetLower.contains(cjk) {
                return true
            }
        }

        let fileTokens = extractWordBoundaryLatinTokens(from: rawFileTitle)
        for token in wikimediaCorporateWordBoundaryTokens {
            if fileTokens.contains(token) && !targetTokens.contains(token) {
                return true
            }
        }
        return false
    }

    /// Returns `true` when a MediaWiki `File:` title represents a candidate transparent PNG/SVG title logo
    /// while strictly rejecting system/wiki/maintenance icons and corporate/trademark logos
    /// (`maritime`, `holdings`, `logistics`, `corp`, `llc`, `ltd`, `inc`, `group`, `bank`, `有限公司`, `集团`, etc.,
    /// unless present in the movie/series title itself).
    public static func isEligibleWikimediaLogoFileTitle(
        _ rawFileTitle: String,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> Bool {
        let trimmed = rawFileTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var bareName = trimmed
        for prefix in ["File:", "file:", "Image:", "image:", "文件:", "檔案:"] {
            if bareName.hasPrefix(prefix) {
                bareName = String(bareName.dropFirst(prefix.count))
                break
            }
        }
        let lower = bareName.lowercased()
        guard lower.hasSuffix(".png") || lower.hasSuffix(".svg") else {
            return false
        }
        let normalizedSpaces = lower
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")

        for blocked in wikimediaRejectedFileTokens {
            if lower.contains(blocked) || normalizedSpaces.contains(blocked) {
                return false
            }
        }

        let bareWithoutExt = String(bareName.dropLast(4))
        if containsBlockedWikimediaCorporateToken(
            in: bareWithoutExt,
            targetTitle: targetTitle,
            originalTitle: originalTitle,
            akaTitles: akaTitles
        ) {
            return false
        }

        return wikimediaLogoNameCues.contains { cue in
            lower.contains(cue) || normalizedSpaces.contains(cue)
        }
    }

    /// Builds ordered Wikipedia page titles for `prop=images` discovery, pairing explicit film/TV
    /// disambiguated titles (`(电影)` / `(电视剧)` / `(film)` / `(TV series)`) alongside the base title.
    public static func buildWikimediaWikipediaTitleCandidates(
        for title: String,
        isChineseWiki: Bool,
        year: String = ""
    ) -> [String] {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let trimmedYear = extractFourDigitYear(year)
        var rawCandidates: [String] = []
        let alreadyDisambiguated = trimmed.contains("(") || trimmed.contains("（")

        if isChineseWiki {
            if !alreadyDisambiguated {
                rawCandidates.append("\(trimmed) (电影)")
                rawCandidates.append("\(trimmed) (电视剧)")
                if !trimmedYear.isEmpty {
                    rawCandidates.append("\(trimmed) (\(trimmedYear)年电影)")
                    rawCandidates.append("\(trimmed) (\(trimmedYear)年电视剧)")
                }
            }
            rawCandidates.append(trimmed)
        } else {
            if !alreadyDisambiguated {
                rawCandidates.append("\(trimmed) (film)")
                rawCandidates.append("\(trimmed) (TV series)")
                if !trimmedYear.isEmpty {
                    rawCandidates.append("\(trimmed) (\(trimmedYear) film)")
                }
            }
            rawCandidates.append(trimmed)
        }

        var seen = Set<String>()
        var out: [String] = []
        for candidate in rawCandidates {
            if seen.insert(candidate.lowercased()).inserted {
                out.append(candidate)
            }
        }
        return out
    }

    /// Builds a Wikimedia Commons `srsearch` query with explicit film/TV qualifiers to suppress
    /// corporate brand/trademark logos sharing a short title.
    public static func buildWikimediaCommonsSearchQuery(
        for title: String,
        wantMotionComic: Bool = false,
        englishOnlyQualifiers: Bool = false
    ) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if englishOnlyQualifiers {
            return wantMotionComic
                ? "\"\(trimmed)\" (anime OR animation OR series) logo"
                : "\"\(trimmed)\" (film OR movie OR series OR television) logo"
        }
        return wantMotionComic
            ? "\"\(trimmed)\" 动态漫画 (动画 OR 动漫 OR series OR 电视剧) logo"
            : "\"\(trimmed)\" (film OR movie OR series OR 电影 OR 电视剧) logo"
    }

    /// Parses MediaWiki `action=query&prop=images&titles=...&redirects=1&format=json` payloads and returns
    /// eligible `File:` titles for transparent title logos, prioritizing film/TV disambiguated Wikipedia pages
    /// and filtering corporate/brand pages & filenames.
    public static func parseWikimediaPageImagesFileTitles(
        data: Data,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> [String] {
        guard !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let query = root["query"] as? [String: Any]
        else {
            return []
        }

        var pages: [[String: Any]] = []
        if let pagesDict = query["pages"] as? [String: Any] {
            for key in pagesDict.keys.sorted() {
                if let page = pagesDict[key] as? [String: Any] {
                    pages.append(page)
                }
            }
        } else if let pagesArray = query["pages"] as? [[String: Any]] {
            pages = pagesArray
        }

        let targetCombinedLower = ([targetTitle, originalTitle ?? ""] + akaTitles)
            .joined(separator: " ")
            .lowercased()

        // Prioritize film/TV disambiguated pages first, and skip obvious corporate/company pages.
        let orderedPages: [[String: Any]] = pages
            .enumerated()
            .filter { _, page in
                let pageTitleLower = ((page["title"] as? String) ?? "").lowercased()
                guard !pageTitleLower.isEmpty else { return true }
                for corpDisambig in wikimediaCorporatePageTitleDisambiguators {
                    if pageTitleLower.contains(corpDisambig) && !targetCombinedLower.contains(corpDisambig) {
                        return false
                    }
                }
                return true
            }
            .sorted { lhs, rhs in
                let lhsTitle = ((lhs.element["title"] as? String) ?? "").lowercased()
                let rhsTitle = ((rhs.element["title"] as? String) ?? "").lowercased()
                let lhsFilm = wikimediaFilmTvPageTitleCues.contains { lhsTitle.contains($0) }
                let rhsFilm = wikimediaFilmTvPageTitleCues.contains { rhsTitle.contains($0) }
                if lhsFilm != rhsFilm { return lhsFilm }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        var out: [String] = []
        var seen = Set<String>()
        for page in orderedPages {
            guard let images = page["images"] as? [[String: Any]] else { continue }
            for entry in images {
                guard let title = entry["title"] as? String else { continue }
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isEligibleWikimediaLogoFileTitle(
                    trimmed,
                    targetTitle: targetTitle,
                    originalTitle: originalTitle,
                    akaTitles: akaTitles
                ),
                      seen.insert(trimmed.lowercased()).inserted
                else {
                    continue
                }
                out.append(trimmed)
            }
        }
        return out
    }

    /// Parses Wikimedia Commons `action=query&list=search&srnamespace=6&...&format=json` payloads
    /// and returns eligible `File:` titles for transparent title logos.
    public static func parseWikimediaCommonsSearchFileTitles(
        data: Data,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> [String] {
        guard !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let query = root["query"] as? [String: Any],
              let results = query["search"] as? [[String: Any]]
        else {
            return []
        }

        var out: [String] = []
        var seen = Set<String>()
        for entry in results {
            guard let title = entry["title"] as? String else { continue }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isEligibleWikimediaLogoFileTitle(
                trimmed,
                targetTitle: targetTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles
            ),
                  seen.insert(trimmed.lowercased()).inserted
            else {
                continue
            }
            out.append(trimmed)
        }
        return out
    }

    /// Ranks candidate Wikimedia `File:` titles by title relevance, format (`.svg`/`.png`), and script cues.
    public static func rankWikimediaCandidateFileTitles(
        _ titles: [String],
        targetTitle: String,
        originalTitle: String? = nil,
        expectsChineseScript: Bool = false,
        akaTitles: [String] = []
    ) -> [String] {
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(targetTitle)
        let normOrig = CuratedDiscoveryService.normalizeMatchKey(originalTitle ?? "")

        var scored: [(title: String, score: Int, index: Int)] = []
        var seen = Set<String>()

        for (idx, raw) in titles.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isEligibleWikimediaLogoFileTitle(
                trimmed,
                targetTitle: targetTitle,
                originalTitle: originalTitle,
                akaTitles: akaTitles
            ),
                  seen.insert(trimmed.lowercased()).inserted
            else {
                continue
            }
            let lower = trimmed.lowercased()
            let normFile = CuratedDiscoveryService.normalizeMatchKey(trimmed)
            var score = 0

            if !normTarget.isEmpty && normFile.contains(normTarget) {
                score += 12
            } else if !normOrig.isEmpty && normFile.contains(normOrig) {
                score += 10
            }
            if lower.contains("wordmark") || lower.contains("clearlogo") {
                score += 4
            } else if lower.contains("logo") {
                score += 2
            }
            if lower.hasSuffix(".svg") {
                score += 2
            } else if lower.hasSuffix(".png") {
                score += 1
            }
            if expectsChineseScript {
                let hasHan = trimmed.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                if hasHan
                    || lower.contains("zh")
                    || lower.contains("_cn")
                    || lower.contains("-cn")
                    || lower.contains("chinese")
                    || lower.contains("hans")
                    || lower.contains("hant")
                {
                    score += 5
                }
            }
            scored.append((trimmed, score, idx))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.title)
    }

    /// Parses MediaWiki `action=query&prop=imageinfo&iiprop=url|mime|size&iiurlwidth=1280&format=json`
    /// payloads, preferring server-rasterized 1280px transparent PNG `thumburl` for `.svg` files
    /// and direct `url` for `.png` files.
    public static func parseWikimediaImageInfoUrls(data: Data) -> [String] {
        guard !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let query = root["query"] as? [String: Any]
        else {
            return []
        }

        var pages: [[String: Any]] = []
        if let pagesDict = query["pages"] as? [String: Any] {
            for key in pagesDict.keys.sorted() {
                if let page = pagesDict[key] as? [String: Any] {
                    pages.append(page)
                }
            }
        } else if let pagesArray = query["pages"] as? [[String: Any]] {
            pages = pagesArray
        }

        var out: [String] = []
        var seen = Set<String>()

        func normalizeUrl(_ raw: String?) -> String? {
            guard let raw = raw else { return nil }
            var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("//") {
                trimmed = "https:\(trimmed)"
            }
            let lower = trimmed.lowercased()
            guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else {
                return nil
            }
            return trimmed
        }

        for page in pages {
            guard let infos = page["imageinfo"] as? [[String: Any]],
                  let info = infos.first
            else {
                continue
            }

            let width = (info["width"] as? NSNumber)?.intValue ?? 0
            let height = (info["height"] as? NSNumber)?.intValue ?? 0
            if width > 0 && height > 0 {
                if width < 100 || height < 24 { continue }
                if Double(height) > Double(width) * 1.15 { continue }
            }

            let mime = ((info["mime"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let directUrl = normalizeUrl(info["url"] as? String)
            let thumbUrl = normalizeUrl(info["thumburl"] as? String)
            let directLower = (directUrl ?? "").lowercased()

            let isSvg = mime.contains("svg") || directLower.hasSuffix(".svg")
            let isPng = (mime == "image/png") || directLower.hasSuffix(".png")

            let chosen: String?
            if isSvg {
                // Only use Wikimedia's server-rasterized 1280px transparent PNG thumburl for SVG sources
                chosen = thumbUrl
            } else if isPng {
                chosen = directUrl ?? thumbUrl
            } else {
                chosen = nil
            }

            if let chosen = chosen, seen.insert(chosen).inserted {
                out.append(chosen)
            }
        }
        return out
    }

    private static func buildBingCorporateNegativeClause(
        tokens: [String],
        excluding titles: [String]
    ) -> String {
        let combined = titles.joined(separator: " ")
        let lowerCombined = combined.lowercased()
        let tokenSet = extractWordBoundaryLatinTokens(from: combined)
        var terms: [String] = []
        for tok in tokens {
            if tok.unicodeScalars.allSatisfy({ $0.isASCII }) {
                if !tokenSet.contains(tok.lowercased()) {
                    terms.append("-\(tok)")
                }
            } else if !lowerCombined.contains(tok) {
                terms.append("-\(tok)")
            }
        }
        return terms.joined(separator: " ")
    }

    /// Builds ordered Bing transparent logo fallback query variants for Stage B retrieval,
    /// enforcing explicit film/TV qualifiers (`电影`/`电视剧`/`剧集`, `movie`/`film`/`tv series`)
    /// and negative corporate/trademark filters.
    public static func buildBingFallbackQueries(
        cleanedTitle: String,
        year: String = "",
        originalTitle: String? = nil,
        wantMotionComic: Bool = false
    ) -> [String] {
        let trimmedTitle = cleanedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return [] }

        let trimmedYear = extractFourDigitYear(year)
        let excludedTitles = [trimmedTitle, originalTitle ?? ""].filter { !$0.isEmpty }
        let corpNegClause = buildBingCorporateNegativeClause(
            tokens: bingCorporateNegativeTokens,
            excluding: excludedTitles
        )
        let cjkCorpNegClause = buildBingCorporateNegativeClause(
            tokens: bingCjkCorporateNegativeTokens + ["成语", "拼音", "米字格", "田字格", "字帖", "词典"],
            excluding: excludedTitles
        )
        let idiomNegClause = buildBingCorporateNegativeClause(
            tokens: ["成语", "拼音", "米字格", "田字格", "字帖", "词典"],
            excluding: excludedTitles
        )
        let corpNegSuffix = corpNegClause.isEmpty ? "" : " \(corpNegClause)"
        let cjkCorpNegSuffix = cjkCorpNegClause.isEmpty ? "" : " \(cjkCorpNegClause)"
        let idiomNegSuffix = idiomNegClause.isEmpty ? "" : " \(idiomNegClause)"

        var queries: [String] = []
        if wantMotionComic {
            if !trimmedYear.isEmpty {
                queries.append("\"\(trimmedTitle)\" 动态漫画 \(trimmedYear) (电影 OR 电视剧 OR 剧集) 透明 png logo -教育 -培训 -公司\(idiomNegSuffix)\(corpNegSuffix)")
            } else {
                queries.append("\"\(trimmedTitle)\" 动态漫画 (电影 OR 电视剧 OR 剧集) 透明 png logo -教育 -培训 -公司\(idiomNegSuffix)\(corpNegSuffix)")
            }
            queries.append("\"\(trimmedTitle)\" 动态漫画 剧名 logo 透明 png -水印 -素材\(cjkCorpNegSuffix)")
            queries.append("\"\(trimmedTitle)\" 动态漫画 (movie OR film OR tv series) clearlogo transparent png\(corpNegSuffix)")
        } else {
            if !trimmedYear.isEmpty {
                queries.append("\"\(trimmedTitle)\" \(trimmedYear) (电影 OR 电视剧 OR 剧集) 透明 png logo -教育 -培训 -公司\(idiomNegSuffix)\(corpNegSuffix)")
            } else {
                queries.append("\"\(trimmedTitle)\" (电影 OR 电视剧 OR 剧集) 透明 png logo -教育 -培训 -公司\(idiomNegSuffix)\(corpNegSuffix)")
            }
            queries.append("\"\(trimmedTitle)\" (电影 OR 电视剧 OR 剧集) 剧名 logo 透明 png -水印 -素材\(cjkCorpNegSuffix)")
            queries.append("\"\(trimmedTitle)\" (movie OR film OR tv series) clearlogo transparent png\(corpNegSuffix)")
        }

        if let rawOrig = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOrig.isEmpty
        {
            let normTitle = CuratedDiscoveryService.normalizeMatchKey(trimmedTitle)
            let normOrig = CuratedDiscoveryService.normalizeMatchKey(rawOrig)
            if normOrig != normTitle {
                queries.append(
                    wantMotionComic
                        ? "\"\(rawOrig)\" 动态漫画 clearlogo png (movie OR film OR tv series)\(corpNegSuffix)"
                        : "\"\(rawOrig)\" clearlogo png (movie OR film OR tv series)\(corpNegSuffix)"
                )
            }
        }
        return queries
    }

    private static func makeWikimediaApiUrl(
        host: String,
        queryItems: [URLQueryItem]
    ) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/w/api.php"
        comps.queryItems = queryItems
        return comps.url
    }

    // MARK: - Private Stage A / Stage B Channel Fetchers

    private final class BoundedBridgeResumeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<DoubanFastMetadataResult?, Never>?
        private var timerTask: Task<Void, Never>?
        private var settled = false
        private var pendingValue: DoubanFastMetadataResult?

        func attach(_ continuation: CheckedContinuation<DoubanFastMetadataResult?, Never>) {
            lock.lock()
            if settled {
                let value = pendingValue
                lock.unlock()
                continuation.resume(returning: value)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func setTimerTask(_ task: Task<Void, Never>) {
            lock.lock()
            if settled {
                lock.unlock()
                task.cancel()
                return
            }
            timerTask = task
            lock.unlock()
        }

        func resume(_ value: DoubanFastMetadataResult?) {
            lock.lock()
            guard !settled else {
                lock.unlock()
                return
            }
            settled = true
            pendingValue = value
            let cont = continuation
            let timer = timerTask
            continuation = nil
            timerTask = nil
            lock.unlock()
            timer?.cancel()
            cont?.resume(returning: value)
        }
    }

    private static func awaitDoubanBridgeBounded(
        _ bridgeTask: Task<DoubanFastMetadataResult?, Never>,
        maxWaitSeconds: TimeInterval
    ) async -> DoubanFastMetadataResult? {
        if Task.isCancelled { return nil }
        let clampedWait = maxWaitSeconds.isFinite ? min(max(0.05, maxWaitSeconds), 60.0) : 0.05
        let box = BoundedBridgeResumeBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.attach(continuation)
                if Task.isCancelled {
                    box.resume(nil)
                    return
                }
                let timerTask = Task {
                    try? await Task.sleep(nanoseconds: UInt64(clampedWait * 1_000_000_000))
                    box.resume(nil)
                }
                box.setTimerTask(timerTask)
                Task {
                    let value = await bridgeTask.value
                    box.resume(value)
                }
            }
        } onCancel: {
            box.resume(nil)
        }
    }

    private static let tmdbFestivalLaurelBlacklist: [String] = [
        "official selection", "film festival", "festival", "cannes",
        "sundance", "venice film", "berlinale", "academy award",
        "golden globe", "emmy award", "bafta", "palme d'or",
        "nominee", "award winner", "in competition",
        "戛纳", "威尼斯", "柏林", "奥斯卡", "金球奖", "艾美奖",
    ]

    /// Lightweight deterministic OCR gate for authoritative TMDB matched `logos[]`:
    /// - Rejects untagged (`iso_639_1 == null`) blank solid-box graphics lacking glyph structure.
    /// - Rejects watermark/spam tokens and film-festival laurels (unless present in target/original/aka titles).
    /// - Rejects excessive non-title text blocks (`> 64` non-whitespace chars or `> 12` tokens).
    /// - During Phase-1 (`requireChineseScript == true`), rejects English-only OCR so Phase-1 prefers Chinese
    ///   logos while Phase-2 (`requireChineseScript == false`) can cleanly accept English/original logos.
    /// - Accepts official TMDB calligraphy/3D wordmarks with empty OCR and cross-strait Chinese title variants.
    public static func evaluateTmdbOfficialLogoOcr(
        recognizedText: String,
        hasGlyphStructure: Bool,
        hasExplicitLanguageTag: Bool,
        requireChineseScript: Bool,
        targetTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = []
    ) -> (accepted: Bool, reason: String) {
        let trimmed = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasGlyphStructure && trimmed.isEmpty && !hasExplicitLanguageTag {
            return (false, "untagged_blank_graphic_rejected")
        }

        if !trimmed.isEmpty {
            let lowerRec = trimmed.lowercased()
            let compactRec = lowerRec.replacingOccurrences(of: " ", with: "")
            let normalizedRec = LogoTitleContentVerifier.normalizeForTitleComparison(trimmed)

            var targetParts: [String] = [targetTitle]
            if let orig = originalTitle, !orig.isEmpty {
                targetParts.append(orig)
            }
            targetParts.append(contentsOf: akaTitles)
            let rawTargetJoined = targetParts.joined(separator: " ")
            let lowerTargetCombined = rawTargetJoined.lowercased()
            let compactTargetCombined = lowerTargetCombined.replacingOccurrences(of: " ", with: "")
            let normalizedTargetCombined = targetParts
                .map { LogoTitleContentVerifier.normalizeForTitleComparison($0) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            if LogoTitleContentVerifier.containsChinesePinyinDiacritic(trimmed)
                && !LogoTitleContentVerifier.containsChinesePinyinDiacritic(rawTargetJoined)
            {
                return (false, "tmdb_idiom_pinyin_rejected")
            }

            for term in LogoTitleContentVerifier.idiomDictionaryBlacklist {
                let lowerTerm = term.lowercased()
                let compactTerm = lowerTerm.replacingOccurrences(of: " ", with: "")
                let normTerm = LogoTitleContentVerifier.normalizeForTitleComparison(term)
                let matchedRec = (!lowerTerm.isEmpty && lowerRec.contains(lowerTerm))
                    || (!compactTerm.isEmpty && compactRec.contains(compactTerm))
                    || (!normTerm.isEmpty && normalizedRec.contains(normTerm))
                guard matchedRec else { continue }
                let inTarget = (!lowerTerm.isEmpty && lowerTargetCombined.contains(lowerTerm))
                    || (!compactTerm.isEmpty && compactTargetCombined.contains(compactTerm))
                    || (!normTerm.isEmpty && normalizedTargetCombined.contains(normTerm))
                if !inTarget {
                    return (false, "tmdb_idiom_pinyin_rejected:\(term)")
                }
            }

            for term in LogoTitleContentVerifier.watermarkBlacklist {
                let lowerTerm = term.lowercased()
                let compactTerm = lowerTerm.replacingOccurrences(of: " ", with: "")
                let normTerm = LogoTitleContentVerifier.normalizeForTitleComparison(term)
                let matchedRec = (!lowerTerm.isEmpty && lowerRec.contains(lowerTerm))
                    || (!compactTerm.isEmpty && compactRec.contains(compactTerm))
                    || (!normTerm.isEmpty && normalizedRec.contains(normTerm))
                guard matchedRec else { continue }
                let inTarget = (!lowerTerm.isEmpty && lowerTargetCombined.contains(lowerTerm))
                    || (!compactTerm.isEmpty && compactTargetCombined.contains(compactTerm))
                    || (!normTerm.isEmpty && normalizedTargetCombined.contains(normTerm))
                if !inTarget {
                    return (false, "tmdb_watermark_or_festival_rejected:\(term)")
                }
            }

            for laurel in tmdbFestivalLaurelBlacklist {
                let lowerLaurel = laurel.lowercased()
                let compactLaurel = lowerLaurel.replacingOccurrences(of: " ", with: "")
                let normLaurel = LogoTitleContentVerifier.normalizeForTitleComparison(laurel)
                let matchedRec = (!lowerLaurel.isEmpty && lowerRec.contains(lowerLaurel))
                    || (!compactLaurel.isEmpty && compactRec.contains(compactLaurel))
                    || (!normLaurel.isEmpty && normalizedRec.contains(normLaurel))
                guard matchedRec else { continue }
                let inTarget = (!lowerLaurel.isEmpty && lowerTargetCombined.contains(lowerLaurel))
                    || (!compactLaurel.isEmpty && compactTargetCombined.contains(compactLaurel))
                    || (!normLaurel.isEmpty && normalizedTargetCombined.contains(normLaurel))
                if !inTarget {
                    return (false, "tmdb_watermark_or_festival_rejected:\(laurel)")
                }
            }

            let nonWhitespaceCount = trimmed.unicodeScalars.filter {
                !CharacterSet.whitespacesAndNewlines.contains($0)
            }.count
            let wordTokens = trimmed
                .components(separatedBy: CharacterSet.whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            if nonWhitespaceCount > 64 || wordTokens.count > 12 {
                return (false, "tmdb_excessive_non_title_text")
            }

            if requireChineseScript {
                let scriptOutcome = LogoScriptVerifier.evaluateRecognizedText(
                    trimmed,
                    expectsChineseScript: true
                )
                if !scriptOutcome.accepted {
                    return (false, "tmdb_phase1_english_only")
                }
            }
        }

        return (true, "ok")
    }

    /// Stage A — Tier 2A: TMDB `/3/{movie|tv}/{id}/images` `logos[]` (with built-in read-only fallback
    /// and keyless mirror support). Uses decoupled 6.0s metadata + 6.0s image download budgets,
    /// prioritizes fast `w500` ClearLogos with `original` fallback, rescues empty Chinese TMDB searches
    /// via subtitle-stripped and Douban original-title queries, uses lightweight Vision OCR for
    /// Simplified-vs-Traditional preference and watermark/festival interception, and allows universal
    /// Phase-2 fallback to high-popularity English/original ClearLogos when no Chinese logo exists.
    private func resolveFromTmdb(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String,
        videoArea: String,
        videoTag: String,
        wantMotionComic: Bool = false,
        isAnime: Bool = false,
        includeJapaneseRecognition: Bool = false,
        apiKey: String,
        originalTitleBox: OriginalTitleBox? = nil,
        transientFailureBox: TransientFailureBox? = nil,
        doubanBridgeTask: Task<DoubanFastMetadataResult?, Never>? = nil,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let coordinator = TmdbNetworkCoordinator.shared
        guard coordinator.canAttemptApi(),
              coordinator.isImageLikelyReachable()
        else {
            transientFailureBox?.markTransientFailure()
            return nil
        }

        let metadataBudget = TmdbNetworkCoordinator.clearLogoMetadataTimeoutSeconds
        let metadataStart = CFAbsoluteTimeGetCurrent()
        let failuresBeforeMetadata = coordinator.failureEventCount
        var effectiveAkaTitles = akaTitles
        var imagesRoot = await coordinator.fetchSharedImagesJson(
            title: cleanedTitle,
            year: year.isEmpty ? nil : year,
            apiKey: apiKey,
            session: session,
            overrideTimeoutSeconds: metadataBudget,
            preferAnime: !wantMotionComic && isAnime
        )

        // Secondary rescue when Chinese TMDB search yields empty results or empty `logos[]`:
        // retry with subtitle-stripped main title and (when available) Douban original/canonical/aka titles.
        let primaryLogosEmpty = ((imagesRoot?["logos"] as? [[String: Any]]) ?? []).isEmpty
        if (imagesRoot == nil || primaryLogosEmpty),
           !Task.isCancelled,
           coordinator.canAttemptApi(),
           coordinator.isImageLikelyReachable()
        {
            let remainingBeforeRescue = metadataBudget - (CFAbsoluteTimeGetCurrent() - metadataStart)
            if remainingBeforeRescue >= 0.45 {
                var rescueDoubanMeta: DoubanFastMetadataResult?
                let hasExplicitOriginal = !(originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if !hasExplicitOriginal,
                   let bridgeTask = doubanBridgeTask,
                   remainingBeforeRescue >= 1.2
                {
                    let bridgeCap = min(1.5, remainingBeforeRescue * 0.45)
                    rescueDoubanMeta = await Self.awaitDoubanBridgeBounded(bridgeTask, maxWaitSeconds: bridgeCap)
                    if let meta = rescueDoubanMeta {
                        let bridgedOrig = meta.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !bridgedOrig.isEmpty {
                            originalTitleBox?.recordIfEmpty(bridgedOrig)
                        }
                        for aka in meta.akaTitles where !effectiveAkaTitles.contains(where: { $0.caseInsensitiveCompare(aka) == .orderedSame }) {
                            effectiveAkaTitles.append(aka)
                        }
                    }
                }

                let rescueQueries = Self.buildTmdbRescueQueryTitles(
                    cleanedTitle: cleanedTitle,
                    originalTitle: originalTitle,
                    akaTitles: effectiveAkaTitles,
                    doubanMetadata: rescueDoubanMeta
                )
                for rescueTitle in rescueQueries.prefix(3) {
                    if Task.isCancelled || !coordinator.canAttemptApi() || !coordinator.isImageLikelyReachable() {
                        break
                    }
                    let rem = metadataBudget - (CFAbsoluteTimeGetCurrent() - metadataStart)
                    if rem < 0.35 {
                        break
                    }
                    if let rescuedRoot = await coordinator.fetchSharedImagesJson(
                        title: rescueTitle,
                        year: year.isEmpty ? nil : year,
                        apiKey: apiKey,
                        session: session,
                        overrideTimeoutSeconds: rem,
                        preferAnime: !wantMotionComic && isAnime
                    ) {
                        let rescuedLogos = (rescuedRoot["logos"] as? [[String: Any]]) ?? []
                        if !rescuedLogos.isEmpty {
                            imagesRoot = rescuedRoot
                            break
                        } else if imagesRoot == nil {
                            imagesRoot = rescuedRoot
                        }
                    }
                }
            }
        }

        guard let resolvedImagesRoot = imagesRoot, !Task.isCancelled else {
            if !Task.isCancelled {
                let elapsed = CFAbsoluteTimeGetCurrent() - metadataStart
                if coordinator.failureEventCount > failuresBeforeMetadata
                    || elapsed >= metadataBudget * 0.70
                    || !coordinator.canAttemptApi()
                    || !coordinator.isImageLikelyReachable()
                {
                    transientFailureBox?.markTransientFailure()
                }
            }
            return nil
        }

        let tmdbOrigLang = resolvedImagesRoot["_marco_original_language"] as? String
        let tmdbOriginCountries = (resolvedImagesRoot["_marco_origin_country"] as? [String]) ?? []
        let tmdbGenreIds: [Int] = (resolvedImagesRoot["_marco_genre_ids"] as? [Int])
            ?? ((resolvedImagesRoot["_marco_genre_ids"] as? [NSNumber])?.map(\.intValue) ?? [])
        let tmdbMatchedTitle = (resolvedImagesRoot["_marco_matched_title"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tmdbOrigTitle: String? = {
            let raw = (resolvedImagesRoot["_marco_original_title"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.isEmpty ? nil : raw
        }()
        originalTitleBox?.recordIfEmpty(tmdbOrigTitle)

        // Bidirectional motion-comic hard isolation: never serve standard 3D anime TMDB logos
        // for motion comics or vice versa.
        let workFormTitle = !tmdbMatchedTitle.isEmpty ? tmdbMatchedTitle : cleanedTitle
        guard SeriesScraperService.isAllowedArtworkCandidate(
            wantMotionComic: wantMotionComic,
            candidateTitle: workFormTitle,
            candidateContext: tmdbOrigTitle ?? ""
        ) else {
            return nil
        }

        guard coordinator.isImageLikelyReachable() else {
            transientFailureBox?.markTransientFailure()
            return nil
        }

        let effectiveIsAnime = !wantMotionComic && (isAnime || tmdbGenreIds.contains(16))
        let expectsZh = Self.expectsChineseScript(
            title: cleanedTitle,
            area: videoArea,
            tag: videoTag,
            tmdbOriginalLanguage: tmdbOrigLang,
            tmdbOriginCountries: tmdbOriginCountries
        )

        let logos = (resolvedImagesRoot["logos"] as? [[String: Any]]) ?? []
        guard !logos.isEmpty else {
            if !Task.isCancelled && (
                coordinator.failureEventCount > failuresBeforeMetadata
                    || !coordinator.canAttemptApi()
                    || !coordinator.isImageLikelyReachable()
            ) {
                transientFailureBox?.markTransientFailure()
            }
            return nil
        }

        var explicitLangByPath: [String: String] = [:]
        var explicitRegionByPath: [String: String] = [:]
        for item in logos {
            guard let fp = (item["file_path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !fp.isEmpty
            else { continue }
            if let iso = (item["iso_639_1"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !iso.isEmpty,
               iso != "xx",
               iso != "null"
            {
                explicitLangByPath[fp] = iso
            }
            if let reg = (item["iso_3166_1"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
               !reg.isEmpty,
               reg != "NULL"
            {
                explicitRegionByPath[fp] = reg
            }
        }

        let normOrigLang = (tmdbOrigLang ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let baseOrigLang = normOrigLang.split(separator: "-").first.map(String.init) ?? normOrigLang
        let upperCountries = Set(
            tmdbOriginCountries
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                .filter { !$0.isEmpty }
        )
        let isChineseWorkByTmdb = Self.chineseOriginalLanguages.contains(baseOrigLang)
            || !upperCountries.isDisjoint(with: Self.chineseOriginCountryCodes)
        let useJapaneseOcr = includeJapaneseRecognition
            || effectiveIsAnime
            || baseOrigLang == "ja"
            || AnimeContextResolver.containsJapaneseKana(tmdbOrigTitle ?? "")
            || AnimeContextResolver.containsJapaneseKana(cleanedTitle)
        let useKoreanOcr = baseOrigLang == "ko" || upperCountries.contains("KR")
        let hasConfiguredApiKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ocrAkaTitles = effectiveAkaTitles

        // Independent image download clock (6.0s) decoupled from the 6.0s metadata query budget.
        let downloadBudget = TmdbNetworkCoordinator.clearLogoImageDownloadTimeoutSeconds
        let downloadStart = CFAbsoluteTimeGetCurrent()
        let imgFailuresBefore = coordinator.failureEventCount

        func isChineseTagPath(_ path: String) -> Bool {
            guard let lang = explicitLangByPath[path] else { return false }
            return lang == "zh" || lang == "cn" || lang == "yue" || lang == "tw" || lang == "hk" || lang == "mo" || lang.hasPrefix("zh-")
        }

        func tryCandidatePaths(
            _ candidatePaths: [String],
            requireChineseScript: Bool,
            preferSimplifiedChineseOcr: Bool,
            targetTitleForOcr: String,
            originalTitleForOcr: String?
        ) async -> StylizedLogoResolved? {
            var bestTraditionalFallback: StylizedLogoResolved?
            for path in candidatePaths {
                if Task.isCancelled { return bestTraditionalFallback }
                let pathIsChinese = isChineseTagPath(path)
                // Never drop below a verified Traditional Chinese logo to a non-Chinese candidate.
                if let trad = bestTraditionalFallback, !pathIsChinese {
                    return trad
                }
                let remainingForW500 = downloadBudget - (CFAbsoluteTimeGetCurrent() - downloadStart)
                guard remainingForW500 >= 0.15 else {
                    if let trad = bestTraditionalFallback {
                        return trad
                    }
                    transientFailureBox?.markTransientFailure()
                    return nil
                }
                let cdnPath = Self.rewriteTmdbLogoPathForCdn(path)
                guard !cdnPath.isEmpty else { continue }

                // Prioritize fast w500 ClearLogo first, falling back to original if w500 fails.
                let rawW500Url = "https://image.tmdb.org/t/p/w500\(cdnPath)"
                let effectiveW500Url = coordinator.normalizeTmdbImageUrl(rawW500Url, preferredSize: .card)

                var fetchedData: Data?
                var effectiveUrl = effectiveW500Url

                if let (data500, resp500) = await coordinator.fetchImageData(
                    rawUrl: rawW500Url,
                    preferredSize: .card,
                    session: session,
                    overrideTimeoutSeconds: remainingForW500,
                    hasConfiguredApiKey: hasConfiguredApiKey
                ),
                   !Task.isCancelled,
                   let http500 = resp500 as? HTTPURLResponse,
                   (200...299).contains(http500.statusCode),
                   !data500.isEmpty,
                   data500.count <= Self.maxDownloadBytes
                {
                    fetchedData = data500
                    effectiveUrl = effectiveW500Url
                } else if !Task.isCancelled, coordinator.isImageLikelyReachable() {
                    let remainingForOrig = downloadBudget - (CFAbsoluteTimeGetCurrent() - downloadStart)
                    if remainingForOrig >= 0.15 {
                        let rawOriginalUrl = "https://image.tmdb.org/t/p/original\(cdnPath)"
                        let effectiveOriginalUrl = coordinator.normalizeTmdbImageUrl(rawOriginalUrl, preferredSize: .heroOriginal)
                        if let (dataOrig, respOrig) = await coordinator.fetchImageData(
                            rawUrl: rawOriginalUrl,
                            preferredSize: .heroOriginal,
                            session: session,
                            overrideTimeoutSeconds: remainingForOrig,
                            hasConfiguredApiKey: hasConfiguredApiKey
                        ),
                           !Task.isCancelled,
                           let httpOrig = respOrig as? HTTPURLResponse,
                           (200...299).contains(httpOrig.statusCode),
                           !dataOrig.isEmpty,
                           dataOrig.count <= Self.maxDownloadBytes
                        {
                            fetchedData = dataOrig
                            effectiveUrl = effectiveOriginalUrl
                        }
                    } else {
                        transientFailureBox?.markTransientFailure()
                    }
                }

                guard let data = fetchedData, !Task.isCancelled else {
                    if !coordinator.isImageLikelyReachable() {
                        if let trad = bestTraditionalFallback {
                            return trad
                        }
                        transientFailureBox?.markTransientFailure()
                        return nil
                    }
                    continue
                }

                let explicitLang = explicitLangByPath[path] ?? ""
                let explicitRegion = explicitRegionByPath[path] ?? ""
                let explicitBaseLang = explicitLang.split(separator: "-").first.map(String.init) ?? explicitLang
                let hasExplicitLanguageTag = !explicitLang.isEmpty
                let targetCombinedForOcr = ([targetTitleForOcr, originalTitleForOcr ?? ""] + ocrAkaTitles).joined(separator: " ")
                let targetHasHan = targetCombinedForOcr.unicodeScalars.contains { scalar in
                    let v = scalar.value
                    return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
                }
                let targetHasKana = AnimeContextResolver.containsJapaneseKana(targetCombinedForOcr)
                let targetHasHangul = targetCombinedForOcr.unicodeScalars.contains { scalar in
                    (0xAC00...0xD7AF).contains(scalar.value)
                }
                let effectiveUseJapaneseOcr = useJapaneseOcr || explicitBaseLang == "ja" || targetHasKana
                let effectiveUseKoreanOcr = useKoreanOcr || explicitBaseLang == "ko" || targetHasHangul
                // Do NOT include bare `preferSimplifiedChineseOcr`: Phase 1 passes `true` unconditionally
                // (including for English titles with explicit `"en"` logos like V16 `"AURORA"`), and
                // Simplified-vs-Traditional buffering activates only when `pathIsChinese == true`.
                let needsCjkForOfficialOcr = requireChineseScript
                    || pathIsChinese
                    || Self.chineseOriginalLanguages.contains(explicitBaseLang)
                    || !hasExplicitLanguageTag
                    || effectiveUseJapaneseOcr
                    || effectiveUseKoreanOcr
                    || targetHasHan

                let validated = await self.runLogoValidationOffPool(
                    needsVision: true,
                    isAuthoritative: true
                ) { () -> (data: Data, width: Int, height: Int, recognizedText: String)? in
                    guard let valid = TransparentLogoValidator.validateTrimAndEncodePngWithSize(
                        imageData: data,
                        strict: false
                    ) else {
                        return nil
                    }
                    let lightweightOcr = LogoTitleContentVerifier.recognizeLightweightTextForOfficialLogo(
                        imageData: valid.data,
                        targetNeedsCjk: needsCjkForOfficialOcr,
                        includeJapaneseRecognition: effectiveUseJapaneseOcr,
                        includeKoreanRecognition: effectiveUseKoreanOcr
                    )
                    let eval = Self.evaluateTmdbOfficialLogoOcr(
                        recognizedText: lightweightOcr.recognizedText,
                        hasGlyphStructure: lightweightOcr.hasGlyphStructure,
                        hasExplicitLanguageTag: hasExplicitLanguageTag,
                        requireChineseScript: requireChineseScript,
                        targetTitle: targetTitleForOcr,
                        originalTitle: originalTitleForOcr,
                        akaTitles: ocrAkaTitles
                    )
                    guard eval.accepted else {
                        return nil
                    }
                    return (valid.data, valid.width, valid.height, lightweightOcr.recognizedText)
                }
                if let trimmed = validated {
                    let resolvedCandidate = StylizedLogoResolved(
                        imageData: trimmed.data,
                        sourceUrl: effectiveUrl,
                        tier: 2,
                        pixelWidth: trimmed.width,
                        pixelHeight: trimmed.height
                    )
                    if preferSimplifiedChineseOcr && pathIsChinese {
                        let isExplicitSimp = Self.isExplicitSimplifiedChineseTag(rawLang: explicitLang, rawRegion: explicitRegion)
                        if isExplicitSimp {
                            return resolvedCandidate
                        }
                        let isExplicitTrad = Self.isExplicitTraditionalChineseTag(rawLang: explicitLang, rawRegion: explicitRegion)
                        let ocrVariant = LogoScriptVerifier.classifyChineseScriptVariant(trimmed.recognizedText)
                        if isExplicitTrad || ocrVariant == .traditional {
                            if bestTraditionalFallback == nil {
                                bestTraditionalFallback = resolvedCandidate
                            }
                            continue
                        }
                        return resolvedCandidate
                    }
                    return resolvedCandidate
                }
            }
            return bestTraditionalFallback
        }

        let primaryPaths = Array(
            Self.rankTmdbLogoFilePaths(
                from: logos,
                expectsChineseScript: expectsZh,
                originalLanguage: tmdbOrigLang,
                isAnime: effectiveIsAnime
            ).prefix(effectiveIsAnime ? 6 : 6)
        )
        // Phase 1: Strictly prefer Simplified Chinese (`zh-CN/SG/Hans/cn` > regionless `zh` via CFStringTransform OCR > `zh-TW/HK/Hant`).
        // For anime, `rankTmdbLogoFilePaths(..., isAnime: true)` retains `ja`/`null`/`en` after `zh`;
        // do not reject verified `ja`/`en` anime ClearLogos when TMDB does not confirm Chinese origin.
        let primaryRequireZh = effectiveIsAnime ? (expectsZh && isChineseWorkByTmdb) : expectsZh
        if let resolved = await tryCandidatePaths(
            primaryPaths,
            requireChineseScript: primaryRequireZh,
            preferSimplifiedChineseOcr: true,
            targetTitleForOcr: cleanedTitle,
            originalTitleForOcr: tmdbOrigTitle ?? originalTitle
        ) {
            return resolved
        }

        // Phase 2 (V25): Unblock non-Chinese fallback for ALL works (including Chinese-origin works lacking
        // a valid Chinese ClearLogo), falling back by Bayesian vote popularity + international readability
        // to official English (`en`) or highest-popularity official original/international logo.
        let allowPhase2Fallback = true
        if allowPhase2Fallback && !Task.isCancelled {
            let triedSet = primaryRequireZh
                ? Set(primaryPaths.filter { isChineseTagPath($0) })
                : Set(primaryPaths)
            let fallbackPaths = Array(
                Self.rankTmdbFallbackLogoFilePaths(
                    from: logos,
                    originalLanguage: tmdbOrigLang,
                    isAnime: effectiveIsAnime
                )
                .filter { !triedSet.contains($0) }
                .prefix(5)
            )
            if !fallbackPaths.isEmpty {
                let fallbackTarget = (tmdbOrigTitle?.isEmpty == false)
                    ? tmdbOrigTitle!
                    : ((originalTitle?.isEmpty == false) ? originalTitle! : cleanedTitle)
                if let resolved = await tryCandidatePaths(
                    fallbackPaths,
                    requireChineseScript: false,
                    preferSimplifiedChineseOcr: false,
                    targetTitleForOcr: fallbackTarget,
                    originalTitleForOcr: cleanedTitle
                ) {
                    return resolved
                }
            }
        }
        if !Task.isCancelled && (
            coordinator.failureEventCount > imgFailuresBefore
                || !coordinator.isImageLikelyReachable()
                || !coordinator.canAttemptApi()
        ) {
            transientFailureBox?.markTransientFailure()
        }
        return nil
    }

    public static let wikimediaHardTimeoutSeconds: TimeInterval = 1.6

    private enum WikimediaHardTimeoutError: Error, Sendable {
        case timedOut
    }

    private enum WikimediaFetchOutcome: Sendable {
        case success(Data)
        case httpError(Int)
        case networkError
        case cancelled
    }

    private struct WikimediaDiscoveryStepResult: Sendable {
        let host: String
        let titles: [String]
        let hadHttpResponse: Bool
        let hadNetworkError: Bool
    }

    private struct WikimediaImageInfoStepResult: Sendable {
        let index: Int
        let urls: [String]
        let hadHttpResponse: Bool
        let hadNetworkError: Bool
    }

    private static func isWikimediaNetworkOrTlsError(_ error: Error) -> Bool {
        if error is WikimediaHardTimeoutError {
            return true
        }
        if let urlError = error as? URLError {
            return urlError.code != .cancelled
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return nsError.code != NSURLErrorCancelled
        }
        return false
    }

    private static func fetchWikimediaData(
        url: URL,
        session: URLSession
    ) async -> WikimediaFetchOutcome {
        if Task.isCancelled { return .cancelled }
        var req = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: wikimediaHardTimeoutSeconds
        )
        req.httpMethod = "GET"
        req.setValue(Self.wikimediaUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let request = req
        do {
            return try await marcoWithHardTimeout(
                seconds: wikimediaHardTimeoutSeconds,
                timeoutError: WikimediaHardTimeoutError.timedOut
            ) { () async throws -> WikimediaFetchOutcome in
                let (data, resp) = try await session.marcoData(for: request)
                if Task.isCancelled { return .cancelled }
                guard let http = resp as? HTTPURLResponse else {
                    return .networkError
                }
                guard (200...299).contains(http.statusCode) else {
                    return .httpError(http.statusCode)
                }
                return .success(data)
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            if Task.isCancelled { return .cancelled }
            if isWikimediaNetworkOrTlsError(error) {
                return .networkError
            }
            return .httpError(0)
        }
    }

    /// Stage A — Tier 2C: Wikimedia / Wikipedia zero-VPN transparent Logo channel.
    /// Queries MediaWiki `prop=images` (`zh.wikipedia.org` / `en.wikipedia.org`) and Commons `list=search`
    /// (`commons.wikimedia.org`) via `URLComponents`, resolves 1280px PNG/rasterized-SVG URLs via `prop=imageinfo`,
    /// and strictly validates EVERY candidate with `TransparentLogoValidator(..., strict: true)` +
    /// `LogoTitleContentVerifier.verify(...)` (plus `LogoScriptVerifier` when `expectsChineseScript == true`).
    /// Protected by an actor-isolated reachability circuit breaker (5-min cooldown after 2 consecutive
    /// network/timeout/TLS failures) and 2.5s hard timeouts per Wikimedia HTTP request.
    public func resolveFromWikimediaLogo(
        title: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String = "",
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        includeJapaneseRecognition: Bool = false,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let breakerGen = currentWikimediaResetGeneration()
        guard await wikimediaBreaker.canAttempt(generation: breakerGen) else {
            return nil
        }

        let cleanedTitle = CanonicalTitleCleaner.clean(title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleanedTitle.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : cleanedTitle
        guard !effectiveTitle.isEmpty else { return nil }

        let cleanedOriginal: String? = {
            guard let raw = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else {
                return nil
            }
            let c = CanonicalTitleCleaner.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? raw : c
        }()

        // 1. Discover candidate File: names concurrently across Wikipedia page images & Wikimedia Commons search
        var discoveryRequests: [(host: String, isCommonsSearch: Bool, url: URL)] = []

        let zhTitleQuery = Self.buildWikimediaWikipediaTitleCandidates(
            for: effectiveTitle,
            isChineseWiki: true,
            year: year
        ).joined(separator: "|")
        if !zhTitleQuery.isEmpty,
           let zhUrl = Self.makeWikimediaApiUrl(
               host: Self.zhWikipediaHost,
               queryItems: [
                   URLQueryItem(name: "action", value: "query"),
                   URLQueryItem(name: "prop", value: "images"),
                   URLQueryItem(name: "imlimit", value: "50"),
                   URLQueryItem(name: "titles", value: zhTitleQuery),
                   URLQueryItem(name: "redirects", value: "1"),
                   URLQueryItem(name: "format", value: "json"),
               ]
           )
        {
            discoveryRequests.append((Self.zhWikipediaHost, false, zhUrl))
        }

        let enQueryTitle: String? = {
            if let orig = cleanedOriginal, orig.lowercased() != effectiveTitle.lowercased() {
                return orig
            }
            return expectsChineseScript ? nil : effectiveTitle
        }()
        if let enTitle = enQueryTitle {
            let enTitleQuery = Self.buildWikimediaWikipediaTitleCandidates(
                for: enTitle,
                isChineseWiki: false,
                year: year
            ).joined(separator: "|")
            if !enTitleQuery.isEmpty,
               let enUrl = Self.makeWikimediaApiUrl(
                   host: Self.enWikipediaHost,
                   queryItems: [
                       URLQueryItem(name: "action", value: "query"),
                       URLQueryItem(name: "prop", value: "images"),
                       URLQueryItem(name: "imlimit", value: "50"),
                       URLQueryItem(name: "titles", value: enTitleQuery),
                       URLQueryItem(name: "redirects", value: "1"),
                       URLQueryItem(name: "format", value: "json"),
                   ]
               )
            {
                discoveryRequests.append((Self.enWikipediaHost, false, enUrl))
            }
        }

        let commonsSearchQuery = Self.buildWikimediaCommonsSearchQuery(
            for: effectiveTitle,
            wantMotionComic: wantMotionComic,
            englishOnlyQualifiers: false
        )
        if !commonsSearchQuery.isEmpty,
           let commonsUrl = Self.makeWikimediaApiUrl(
               host: Self.wikimediaCommonsHost,
               queryItems: [
                   URLQueryItem(name: "action", value: "query"),
                   URLQueryItem(name: "list", value: "search"),
                   URLQueryItem(name: "srnamespace", value: "6"),
                   URLQueryItem(name: "srlimit", value: "12"),
                   URLQueryItem(name: "srsearch", value: commonsSearchQuery),
                   URLQueryItem(name: "format", value: "json"),
               ]
           )
        {
            discoveryRequests.append((Self.wikimediaCommonsHost, true, commonsUrl))
        }

        if let orig = cleanedOriginal,
           !expectsChineseScript,
           orig.lowercased() != effectiveTitle.lowercased()
        {
            let commonsOrigQuery = Self.buildWikimediaCommonsSearchQuery(
                for: orig,
                wantMotionComic: wantMotionComic,
                englishOnlyQualifiers: true
            )
            if !commonsOrigQuery.isEmpty,
               let commonsOrigUrl = Self.makeWikimediaApiUrl(
                   host: Self.wikimediaCommonsHost,
                   queryItems: [
                       URLQueryItem(name: "action", value: "query"),
                       URLQueryItem(name: "list", value: "search"),
                       URLQueryItem(name: "srnamespace", value: "6"),
                       URLQueryItem(name: "srlimit", value: "12"),
                       URLQueryItem(name: "srsearch", value: commonsOrigQuery),
                       URLQueryItem(name: "format", value: "json"),
                   ]
               )
            {
                discoveryRequests.append((Self.wikimediaCommonsHost, true, commonsOrigUrl))
            }
        }

        let discoveryAggregate: (byHost: [String: [String]], hadHttpResponse: Bool, hadNetworkError: Bool) =
            await withTaskGroup(of: WikimediaDiscoveryStepResult.self) { group in
                for spec in discoveryRequests {
                    group.addTask {
                        let outcome = await Self.fetchWikimediaData(url: spec.url, session: session)
                        switch outcome {
                        case .success(let data):
                            let titles: [String]
                            if data.isEmpty {
                                titles = []
                            } else {
                                titles = spec.isCommonsSearch
                                    ? Self.parseWikimediaCommonsSearchFileTitles(
                                        data: data,
                                        targetTitle: effectiveTitle,
                                        originalTitle: cleanedOriginal,
                                        akaTitles: akaTitles
                                    )
                                    : Self.parseWikimediaPageImagesFileTitles(
                                        data: data,
                                        targetTitle: effectiveTitle,
                                        originalTitle: cleanedOriginal,
                                        akaTitles: akaTitles
                                    )
                            }
                            return WikimediaDiscoveryStepResult(
                                host: spec.host,
                                titles: titles,
                                hadHttpResponse: true,
                                hadNetworkError: false
                            )
                        case .httpError:
                            return WikimediaDiscoveryStepResult(
                                host: spec.host,
                                titles: [],
                                hadHttpResponse: true,
                                hadNetworkError: false
                            )
                        case .networkError:
                            return WikimediaDiscoveryStepResult(
                                host: spec.host,
                                titles: [],
                                hadHttpResponse: false,
                                hadNetworkError: true
                            )
                        case .cancelled:
                            return WikimediaDiscoveryStepResult(
                                host: spec.host,
                                titles: [],
                                hadHttpResponse: false,
                                hadNetworkError: false
                            )
                        }
                    }
                }
                var merged: [String: [String]] = [:]
                var anyHttp = false
                var anyNetErr = false
                for await item in group {
                    if item.hadHttpResponse { anyHttp = true }
                    if item.hadNetworkError { anyNetErr = true }
                    if !item.titles.isEmpty {
                        merged[item.host, default: []].append(contentsOf: item.titles)
                    }
                }
                return (merged, anyHttp, anyNetErr)
            }

        if discoveryAggregate.hadHttpResponse {
            await wikimediaBreaker.recordSuccess(generation: breakerGen)
        } else if discoveryAggregate.hadNetworkError && !Task.isCancelled {
            await wikimediaBreaker.recordNetworkFailure(generation: breakerGen)
            return nil
        }

        let discoveredByHost = discoveryAggregate.byHost
        guard !Task.isCancelled, !discoveredByHost.isEmpty else { return nil }

        // 2. Resolve imageinfo (iiurlwidth=1280) per host for top ranked candidate File: names
        var hostOrder: [String] = []
        for preferredHost in [Self.zhWikipediaHost, Self.wikimediaCommonsHost, Self.enWikipediaHost] {
            if discoveredByHost[preferredHost] != nil {
                hostOrder.append(preferredHost)
            }
        }

        var imageInfoRequests: [(host: String, url: URL)] = []
        var globalSeenFileTitles = Set<String>()
        for host in hostOrder {
            let ranked = Self.rankWikimediaCandidateFileTitles(
                discoveredByHost[host] ?? [],
                targetTitle: effectiveTitle,
                originalTitle: cleanedOriginal,
                expectsChineseScript: expectsChineseScript,
                akaTitles: akaTitles
            ).filter { fileTitle in
                SeriesScraperService.isAllowedArtworkCandidate(
                    wantMotionComic: wantMotionComic,
                    candidateTitle: fileTitle
                ) && globalSeenFileTitles.insert(fileTitle.lowercased()).inserted
            }

            let batch = Array(ranked.prefix(Self.maxWikimediaCandidatesToProbe))
            guard !batch.isEmpty,
                  let infoUrl = Self.makeWikimediaApiUrl(
                      host: host,
                      queryItems: [
                          URLQueryItem(name: "action", value: "query"),
                          URLQueryItem(name: "titles", value: batch.joined(separator: "|")),
                          URLQueryItem(name: "prop", value: "imageinfo"),
                          URLQueryItem(name: "iiprop", value: "url|mime|size"),
                          URLQueryItem(name: "iiurlwidth", value: "1280"),
                          URLQueryItem(name: "format", value: "json"),
                      ]
                  )
            else {
                continue
            }
            imageInfoRequests.append((host, infoUrl))
        }

        guard !imageInfoRequests.isEmpty else { return nil }

        let imageInfoAggregate: (urls: [String], hadHttpResponse: Bool, hadNetworkError: Bool) =
            await withTaskGroup(of: WikimediaImageInfoStepResult.self) { group in
                for (idx, spec) in imageInfoRequests.enumerated() {
                    group.addTask {
                        let outcome = await Self.fetchWikimediaData(url: spec.url, session: session)
                        switch outcome {
                        case .success(let data):
                            let urls = data.isEmpty ? [] : Self.parseWikimediaImageInfoUrls(data: data)
                            return WikimediaImageInfoStepResult(
                                index: idx,
                                urls: urls,
                                hadHttpResponse: true,
                                hadNetworkError: false
                            )
                        case .httpError:
                            return WikimediaImageInfoStepResult(
                                index: idx,
                                urls: [],
                                hadHttpResponse: true,
                                hadNetworkError: false
                            )
                        case .networkError:
                            return WikimediaImageInfoStepResult(
                                index: idx,
                                urls: [],
                                hadHttpResponse: false,
                                hadNetworkError: true
                            )
                        case .cancelled:
                            return WikimediaImageInfoStepResult(
                                index: idx,
                                urls: [],
                                hadHttpResponse: false,
                                hadNetworkError: false
                            )
                        }
                    }
                }
                var orderedBuckets: [(Int, [String])] = []
                var anyHttp = false
                var anyNetErr = false
                for await item in group {
                    if item.hadHttpResponse { anyHttp = true }
                    if item.hadNetworkError { anyNetErr = true }
                    orderedBuckets.append((item.index, item.urls))
                }
                orderedBuckets.sort { $0.0 < $1.0 }
                var unique: [String] = []
                var seenUrls = Set<String>()
                for (_, urls) in orderedBuckets {
                    for u in urls where seenUrls.insert(u).inserted {
                        unique.append(u)
                    }
                }
                return (unique, anyHttp, anyNetErr)
            }

        if imageInfoAggregate.hadHttpResponse {
            await wikimediaBreaker.recordSuccess(generation: breakerGen)
        } else if imageInfoAggregate.hadNetworkError && !Task.isCancelled {
            await wikimediaBreaker.recordNetworkFailure(generation: breakerGen)
            return nil
        }

        let resolvedUrls = imageInfoAggregate.urls
        guard !Task.isCancelled else { return nil }
        let topCandidates = Array(resolvedUrls.prefix(Self.maxWikimediaCandidatesToProbe))
        guard !topCandidates.isEmpty else { return nil }

        // 3. Strictly validate every candidate through TransparentLogoValidator(strict: true)
        //    + LogoScriptVerifier (if expectsChineseScript) + LogoTitleContentVerifier
        return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            for candidateUrl in topCandidates {
                group.addTask { [self] in
                    await self.fetchAndValidateCandidate(
                        rawUrl: candidateUrl,
                        headers: ["User-Agent": Self.wikimediaUserAgent],
                        tier: 2,
                        strict: true,
                        expectsChineseScript: expectsChineseScript,
                        requireTitleContentMatch: true,
                        targetTitle: effectiveTitle,
                        originalTitle: cleanedOriginal,
                        akaTitles: akaTitles,
                        includeJapaneseRecognition: includeJapaneseRecognition,
                        isAuthoritative: true,
                        session: session
                    )
                }
            }
            while let outcome = await group.next() {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                }
            }
            return nil
        }
    }

    private func warmUpBingCookies(session: URLSession) async {
        guard !Task.isCancelled, let homeUrl = URL(string: "https://cn.bing.com/") else {
            return
        }
        var warmupReq = URLRequest(
            url: homeUrl,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 2.5
        )
        warmupReq.httpMethod = "GET"
        warmupReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        warmupReq.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        warmupReq.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        _ = try? await session.marcoData(for: warmupReq)
        lock.lock()
        hasWarmedBingCookie = true
        lock.unlock()
    }

    private func fetchBingCandidateUrls(
        query: String,
        targetTitle: String,
        originalTitle: String?,
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> (statusOk: Bool, candidates: [String]) {
        guard !Task.isCancelled else { return (false, []) }
        let encQuery = Self.encodeQueryParam(query)
        guard let url = URL(
            string: "https://cn.bing.com/images/async?q=\(encQuery)&first=1&count=18&qft=+filterui:photo-transparent+filterui:aspect-wide"
        ) else {
            return (false, [])
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://cn.bing.com/", forHTTPHeaderField: "Referer")
        req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        guard let (data, resp) = try? await session.marcoData(for: req),
              !Task.isCancelled,
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode)
        else {
            return (false, [])
        }

        let html = String(decoding: data, as: UTF8.self)
        var candidates = Self.parseBingTransparentLogoCandidates(
            html: html,
            targetTitle: targetTitle,
            wantMotionComic: wantMotionComic
        )
        if candidates.isEmpty,
           let orig = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !orig.isEmpty
        {
            candidates = Self.parseBingTransparentLogoCandidates(
                html: html,
                targetTitle: orig,
                wantMotionComic: wantMotionComic
            )
        }
        return (true, candidates)
    }

    /// Stage B — Controlled Fallback: `cn.bing.com` transparent wide-format PNG retrieval with
    /// automatic cookie warmup retry and expanded fallback queries.
    /// 100% of candidates MUST pass `strict: true` transparency/aspect validation AND
    /// `LogoTitleContentVerifier.verify(...)` OCR title matching.
    private func resolveFromBing(
        cleanedTitle: String,
        year: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        includeJapaneseRecognition: Bool = false,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let queries = Self.buildBingFallbackQueries(
            cleanedTitle: cleanedTitle,
            year: year,
            originalTitle: originalTitle,
            wantMotionComic: wantMotionComic
        )
        guard !queries.isEmpty else { return nil }

        var probedUrls = Set<String>()

        func probeCandidates(_ rawCandidates: [String]) async -> StylizedLogoResolved? {
            let fresh = rawCandidates.filter { probedUrls.insert($0).inserted }
            let topCandidates = Array(fresh.prefix(Self.maxBingCandidatesToProbe))
            guard !topCandidates.isEmpty, !Task.isCancelled else { return nil }

            return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
                for candidateUrl in topCandidates {
                    group.addTask { [self] in
                        await self.fetchAndValidateCandidate(
                            rawUrl: candidateUrl,
                            headers: ["Referer": "https://cn.bing.com/"],
                            tier: 3,
                            strict: true,
                            expectsChineseScript: expectsChineseScript,
                            requireTitleContentMatch: true,
                            targetTitle: cleanedTitle,
                            originalTitle: originalTitle,
                            akaTitles: akaTitles,
                            includeJapaneseRecognition: includeJapaneseRecognition,
                            isAuthoritative: false,
                            session: session
                        )
                    }
                }
                while let outcome = await group.next() {
                    if let resolved = outcome {
                        group.cancelAll()
                        return resolved
                    }
                }
                return nil
            }
        }

        for (idx, query) in queries.enumerated() {
            if Task.isCancelled { return nil }
            var response = await fetchBingCandidateUrls(
                query: query,
                targetTitle: cleanedTitle,
                originalTitle: originalTitle,
                wantMotionComic: wantMotionComic,
                session: session
            )
            if idx == 0 && (!response.statusOk || response.candidates.isEmpty) {
                let alreadyWarmed: Bool = {
                    lock.lock()
                    defer { lock.unlock() }
                    return hasWarmedBingCookie
                }()
                if !alreadyWarmed && !Task.isCancelled {
                    await warmUpBingCookies(session: session)
                    if !Task.isCancelled {
                        response = await fetchBingCandidateUrls(
                            query: query,
                            targetTitle: cleanedTitle,
                            originalTitle: originalTitle,
                            wantMotionComic: wantMotionComic,
                            session: session
                        )
                    }
                }
            }

            if let resolved = await probeCandidates(response.candidates) {
                return resolved
            }
        }
        return nil
    }

    /// Stage A — Tier 2D: Tencent Video (`v.qq.com`) official transparent ClearLogo channel.
    /// Extracts official `image_title`/`title_logo`/`name_pic`/`title_img`/`logo_url`/`title_pic`
    /// URLs directly from search SSR HTML, and when search cards omit the logo field performs a
    /// bounded 2-hop fetch of the best title-matched `/x/cover/<cid>.html` cover page to extract
    /// `image_title` / `title_logo`.
    private func resolveFromTencentOfficialLogo(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String,
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        includeJapaneseRecognition: Bool = false,
        transientFailureBox: TransientFailureBox? = nil,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        _ = year
        if Task.isCancelled { return nil }
        let searchQuery = wantMotionComic ? "\(cleanedTitle) 动态漫画" : cleanedTitle
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = Self.tencentVideoHost
        comps.path = "/x/search/"
        comps.queryItems = [URLQueryItem(name: "q", value: searchQuery)]
        guard let searchUrl = comps.url else { return nil }

        var req = URLRequest(url: searchUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://v.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let data: Data
        do {
            let (fetched, resp) = try await session.marcoData(for: req)
            guard !Task.isCancelled,
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !fetched.isEmpty
            else {
                return nil
            }
            data = fetched
        } catch {
            if !Task.isCancelled && Self.isTransientNetworkOrTimeoutError(error) {
                transientFailureBox?.markTransientFailure()
            }
            return nil
        }

        let html = String(decoding: data, as: UTF8.self)
        let directCandidates = Self.extractDomesticOfficialLogoCandidates(
            html: html,
            targetTitle: cleanedTitle,
            wantMotionComic: wantMotionComic
        )

        func probeTencentCandidates(_ list: [DomesticLogoCandidate]) async -> StylizedLogoResolved? {
            let topCandidates = Array(list.prefix(Self.maxTencentCandidatesToProbe))
            guard !topCandidates.isEmpty, !Task.isCancelled else { return nil }
            return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
                for candidate in topCandidates {
                    group.addTask { [self] in
                        await self.fetchAndValidateCandidate(
                            rawUrl: candidate.url,
                            headers: ["Referer": "https://v.qq.com/"],
                            tier: 2,
                            strict: true,
                            expectsChineseScript: expectsChineseScript,
                            requireTitleContentMatch: true,
                            targetTitle: cleanedTitle,
                            originalTitle: originalTitle,
                            akaTitles: akaTitles,
                            includeJapaneseRecognition: includeJapaneseRecognition,
                            isAuthoritative: true,
                            allowCalligraphyEmptyOcrBypass: candidate.titleMatchScore >= 88,
                            session: session
                        )
                    }
                }
                while let outcome = await group.next() {
                    if let resolved = outcome {
                        group.cancelAll()
                        return resolved
                    }
                }
                return nil
            }
        }

        if let resolved = await probeTencentCandidates(directCandidates) {
            return resolved
        }

        // 2-hop cover detail fallback: extract matched `/x/cover/<cid>.html` and fetch `image_title` / `title_logo`.
        let coverPageUrls = Self.extractTencentCoverPageUrls(
            html: html,
            targetTitle: cleanedTitle,
            wantMotionComic: wantMotionComic
        )
        for coverUrlString in coverPageUrls {
            if Task.isCancelled { return nil }
            guard let coverUrl = URL(string: coverUrlString) else { continue }
            var coverReq = URLRequest(url: coverUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.0)
            coverReq.httpMethod = "GET"
            coverReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            coverReq.setValue("https://v.qq.com/", forHTTPHeaderField: "Referer")
            coverReq.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
            coverReq.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

            do {
                let (coverData, coverResp) = try await session.marcoData(for: coverReq)
                guard !Task.isCancelled,
                      let coverHttp = coverResp as? HTTPURLResponse,
                      (200...299).contains(coverHttp.statusCode),
                      !coverData.isEmpty
                else {
                    continue
                }
                let coverHtml = String(decoding: coverData, as: UTF8.self)
                let coverCandidates = Self.extractDomesticOfficialLogoCandidates(
                    html: coverHtml,
                    targetTitle: cleanedTitle,
                    wantMotionComic: wantMotionComic
                )
                if let resolved = await probeTencentCandidates(coverCandidates) {
                    return resolved
                }
            } catch {
                if !Task.isCancelled && Self.isTransientNetworkOrTimeoutError(error) {
                    transientFailureBox?.markTransientFailure()
                }
            }
        }
        return nil
    }

    /// Stage A — Tier 2E: iQIYI official transparent ClearLogo channel.
    /// Constructs search URL and Referer via `URLComponents` and validates 100% of candidates with
    /// `TransparentLogoValidator(strict: true)` + `LogoTitleContentVerifier.verify(...)`.
    private func resolveFromIqiyiOfficialLogo(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String,
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        includeJapaneseRecognition: Bool = false,
        transientFailureBox: TransientFailureBox? = nil,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        _ = year
        if Task.isCancelled { return nil }
        let searchQuery = wantMotionComic ? "\(cleanedTitle) 动态漫画" : cleanedTitle
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = Self.iqiyiSearchHost
        comps.path = "/so/q_\(searchQuery)"
        guard let searchUrl = comps.url else { return nil }

        var refComps = URLComponents()
        refComps.scheme = "https"
        refComps.host = Self.iqiyiWebHost
        refComps.path = "/"
        let iqiyiReferer = refComps.url?.absoluteString ?? ""

        var req = URLRequest(url: searchUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        if !iqiyiReferer.isEmpty {
            req.setValue(iqiyiReferer, forHTTPHeaderField: "Referer")
        }
        req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let data: Data
        do {
            let (fetched, resp) = try await session.marcoData(for: req)
            guard !Task.isCancelled,
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !fetched.isEmpty
            else {
                return nil
            }
            data = fetched
        } catch {
            if !Task.isCancelled && Self.isTransientNetworkOrTimeoutError(error) {
                transientFailureBox?.markTransientFailure()
            }
            return nil
        }

        let html = String(decoding: data, as: UTF8.self)
        let candidates = Self.extractDomesticOfficialLogoCandidates(
            html: html,
            targetTitle: cleanedTitle,
            wantMotionComic: wantMotionComic
        )
        let topCandidates = Array(candidates.prefix(Self.maxIqiyiCandidatesToProbe))
        guard !topCandidates.isEmpty, !Task.isCancelled else { return nil }

        let candidateHeaders: [String: String] = iqiyiReferer.isEmpty ? [:] : ["Referer": iqiyiReferer]
        return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            for candidate in topCandidates {
                group.addTask { [self] in
                    await self.fetchAndValidateCandidate(
                        rawUrl: candidate.url,
                        headers: candidateHeaders,
                        tier: 2,
                        strict: true,
                        expectsChineseScript: expectsChineseScript,
                        requireTitleContentMatch: true,
                        targetTitle: cleanedTitle,
                        originalTitle: originalTitle,
                        akaTitles: akaTitles,
                        includeJapaneseRecognition: includeJapaneseRecognition,
                        isAuthoritative: true,
                        allowCalligraphyEmptyOcrBypass: candidate.titleMatchScore >= 88,
                        session: session
                    )
                }
            }
            while let outcome = await group.next() {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                }
            }
            return nil
        }
    }

    /// Stage A — Tier 2F: Youku (`so.youku.com`) official drama `titleImg` transparent ClearLogo channel.
    /// Extracts official `titleImg` / `title_img` / `titleLogo` drama logo URLs from Youku search SSR
    /// and validates 100% of candidates with `TransparentLogoValidator(strict: true)` + `LogoTitleContentVerifier`.
    private func resolveFromYoukuOfficialLogo(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String,
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        includeJapaneseRecognition: Bool = false,
        transientFailureBox: TransientFailureBox? = nil,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        _ = year
        if Task.isCancelled { return nil }
        let searchQuery = wantMotionComic ? "\(cleanedTitle) 动态漫画" : cleanedTitle
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = Self.youkuSearchHost
        comps.path = "/search_video/q_\(searchQuery)"
        guard let searchUrl = comps.url else { return nil }

        var refComps = URLComponents()
        refComps.scheme = "https"
        refComps.host = Self.youkuWebHost
        refComps.path = "/"
        let youkuReferer = refComps.url?.absoluteString ?? ""

        var req = URLRequest(url: searchUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        if !youkuReferer.isEmpty {
            req.setValue(youkuReferer, forHTTPHeaderField: "Referer")
        }
        req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let data: Data
        do {
            let (fetched, resp) = try await session.marcoData(for: req)
            guard !Task.isCancelled,
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !fetched.isEmpty
            else {
                return nil
            }
            data = fetched
        } catch {
            if !Task.isCancelled && Self.isTransientNetworkOrTimeoutError(error) {
                transientFailureBox?.markTransientFailure()
            }
            return nil
        }

        let html = String(decoding: data, as: UTF8.self)
        let candidates = Self.extractDomesticOfficialLogoCandidates(
            html: html,
            targetTitle: cleanedTitle,
            wantMotionComic: wantMotionComic
        )
        let topCandidates = Array(candidates.prefix(Self.maxYoukuCandidatesToProbe))
        guard !topCandidates.isEmpty, !Task.isCancelled else { return nil }

        let candidateHeaders: [String: String] = youkuReferer.isEmpty ? [:] : ["Referer": youkuReferer]
        return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            for candidate in topCandidates {
                group.addTask { [self] in
                    await self.fetchAndValidateCandidate(
                        rawUrl: candidate.url,
                        headers: candidateHeaders,
                        tier: 2,
                        strict: true,
                        expectsChineseScript: expectsChineseScript,
                        requireTitleContentMatch: true,
                        targetTitle: cleanedTitle,
                        originalTitle: originalTitle,
                        akaTitles: akaTitles,
                        includeJapaneseRecognition: includeJapaneseRecognition,
                        isAuthoritative: true,
                        allowCalligraphyEmptyOcrBypass: candidate.titleMatchScore >= 88,
                        session: session
                    )
                }
            }
            while let outcome = await group.next() {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                }
            }
            return nil
        }
    }

    private static func isTransientNetworkOrTimeoutError(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        switch ns.code {
        case NSURLErrorTimedOut,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorNotConnectedToInternet,
             NSURLErrorCannotConnectToHost,
             NSURLErrorCannotFindHost,
             NSURLErrorDNSLookupFailed:
            return true
        default:
            return false
        }
    }

    /// Stage A — Tier 2B: Bilibili PGC Official Explicit Logo ONLY (`media_bangumi` + `media_ft` +
    /// `/pgc/view/web/season`). Strictly extracts explicit official logo fields (`title_logo`,
    /// `horizontal_logo`, `logo`, `title_img`, `word_logo`) and never uses cover/poster/badge/`images`.
    /// Prefers `media_bangumi` matches when `isAnime == true`, tracks genuine `bilibiliSeasonScore`,
    /// ALWAYS inspects `/pgc/view/web/season` for top 1–2 matched seasons, and validates 100% of
    /// candidates with `TransparentLogoValidator(strict: true)` + `LogoTitleContentVerifier`.
    private func resolveFromBilibiliOfficialLogo(
        cleanedTitle: String,
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        year: String,
        expectsChineseScript: Bool,
        wantMotionComic: Bool = false,
        isAnime: Bool = false,
        includeJapaneseRecognition: Bool = false,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }

        let queryText = wantMotionComic ? "\(cleanedTitle) 动态漫画" : cleanedTitle
        let encQuery = Self.encodeQueryParam(queryText)

        let batches: [(searchType: String, batch: DomesticLogoProbeBatch)] = await withTaskGroup(
            of: (String, DomesticLogoProbeBatch).self
        ) { group in
            for searchType in ["media_bangumi", "media_ft"] {
                let isBangumi = (searchType == "media_bangumi")
                group.addTask {
                    let batch = await Self.probeBilibiliSearchLogos(
                        searchType: searchType,
                        encodedQuery: encQuery,
                        targetTitle: cleanedTitle,
                        year: year,
                        wantMotionComic: wantMotionComic,
                        isBangumi: isBangumi,
                        preferAnime: !wantMotionComic && isAnime,
                        session: session
                    )
                    return (searchType, batch)
                }
            }

            var collected: [(String, DomesticLogoProbeBatch)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        if Task.isCancelled { return nil }

        // Prefer `media_bangumi` batch ordering ahead of `media_ft` when `isAnime == true`.
        let orderedBatches = batches.sorted { lhs, rhs in
            if isAnime && lhs.searchType != rhs.searchType {
                return lhs.searchType == "media_bangumi"
            }
            let lhsBest = lhs.batch.matchedSeasons.first?.totalScore ?? 0
            let rhsBest = rhs.batch.matchedSeasons.first?.totalScore ?? 0
            return lhsBest > rhsBest
        }

        var inlineCandidates: [DomesticLogoCandidate] = []
        var allMatchedSeasons: [BilibiliMatchedSeason] = []
        for entry in orderedBatches {
            inlineCandidates.append(contentsOf: entry.batch.candidates)
            allMatchedSeasons.append(contentsOf: entry.batch.matchedSeasons)
        }

        // Deduplicate matched seasons and select top 1-2 seasons (strictly prioritizing `media_bangumi` for anime).
        let sortedSeasons = allMatchedSeasons.sorted { lhs, rhs in
            if isAnime && lhs.isBangumi != rhs.isBangumi {
                return lhs.isBangumi && !rhs.isBangumi
            }
            if lhs.totalScore != rhs.totalScore {
                return lhs.totalScore > rhs.totalScore
            }
            return lhs.titleMatchScore > rhs.titleMatchScore
        }
        var seenSeasonIds = Set<String>()
        let topSeasons: [BilibiliMatchedSeason] = sortedSeasons.filter { season in
            !season.seasonId.isEmpty && seenSeasonIds.insert(season.seasonId).inserted
        }.prefix(2).map { $0 }

        // ALWAYS query `/pgc/view/web/season?season_id=<sid>` for top 1-2 matched seasons to retrieve
        // official `title_logo`, `word_logo`, `horizontal_logo`, and nested `series`/`media_info`/`display_info`/`seasons[]` logos
        // paired with each season's genuine `titleMatchScore` (never hardcoded 88).
        var seasonCandidates: [DomesticLogoCandidate] = []
        if !topSeasons.isEmpty && !Task.isCancelled {
            let seasonResults: [(index: Int, score: Int, urls: [String])] = await withTaskGroup(
                of: (Int, Int, [String]).self
            ) { group in
                for (idx, season) in topSeasons.enumerated() {
                    group.addTask {
                        let urls = await Self.probeBilibiliSeasonLogos(
                            seasonId: season.seasonId,
                            session: session
                        )
                        return (idx, season.titleMatchScore, urls)
                    }
                }
                var out: [(Int, Int, [String])] = []
                for await item in group {
                    out.append(item)
                }
                return out
            }
            for item in seasonResults.sorted(by: { $0.index < $1.index }) {
                for url in item.urls {
                    seasonCandidates.append(
                        DomesticLogoCandidate(url: url, titleMatchScore: item.score)
                    )
                }
            }
        }

        var candidates: [DomesticLogoCandidate] = []
        var seenUrls = Set<String>()
        // Prioritize explicit season detail logos first, then inline search logos, preserving real titleMatchScore.
        for cand in (seasonCandidates + inlineCandidates) where seenUrls.insert(cand.url).inserted {
            candidates.append(cand)
        }

        if Task.isCancelled { return nil }
        let topCandidates = Array(candidates.prefix(Self.maxBilibiliCandidatesToProbe))
        guard !topCandidates.isEmpty else { return nil }

        return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            for candidate in topCandidates {
                let candidateHeaders = Self.bilibiliCandidateHeaders(for: candidate.url)
                group.addTask { [self] in
                    await self.fetchAndValidateCandidate(
                        rawUrl: candidate.url,
                        headers: candidateHeaders,
                        tier: 2,
                        strict: true,
                        expectsChineseScript: expectsChineseScript,
                        requireTitleContentMatch: true,
                        targetTitle: cleanedTitle,
                        originalTitle: originalTitle,
                        akaTitles: akaTitles,
                        includeJapaneseRecognition: includeJapaneseRecognition,
                        isAuthoritative: true,
                        allowCalligraphyEmptyOcrBypass: candidate.titleMatchScore >= 88,
                        session: session
                    )
                }
            }
            while let outcome = await group.next() {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                }
            }
            return nil
        }
    }

    private static func probeBilibiliSearchLogos(
        searchType: String,
        encodedQuery: String,
        targetTitle: String,
        year: String,
        wantMotionComic: Bool = false,
        isBangumi: Bool = false,
        preferAnime: Bool = false,
        session: URLSession
    ) async -> DomesticLogoProbeBatch {
        if Task.isCancelled { return DomesticLogoProbeBatch(candidates: [], matchedSeasons: []) }
        guard let url = URL(
            string: "https://api.bilibili.com/x/web-interface/search/type?search_type=\(searchType)&keyword=\(encodedQuery)"
        ) else {
            return DomesticLogoProbeBatch(candidates: [], matchedSeasons: [])
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://search.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue("https://search.bilibili.com", forHTTPHeaderField: "Origin")
        req.setValue(Self.bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await session.marcoData(for: req),
              !Task.isCancelled,
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode)
        else {
            return DomesticLogoProbeBatch(candidates: [], matchedSeasons: [])
        }
        return parseBilibiliSearchLogoBatch(
            data: data,
            targetTitle: targetTitle,
            year: year,
            wantMotionComic: wantMotionComic,
            isBangumi: isBangumi,
            preferAnime: preferAnime
        )
    }

    private static func probeBilibiliSeasonLogos(
        seasonId: String,
        session: URLSession
    ) async -> [String] {
        if Task.isCancelled { return [] }
        let encSeasonId = encodeQueryParam(seasonId)
        guard let url = URL(
            string: "https://api.bilibili.com/pgc/view/web/season?season_id=\(encSeasonId)"
        ) else {
            return []
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.5)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
        req.setValue(Self.bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await session.marcoData(for: req),
              !Task.isCancelled,
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = decoded["result"] as? [String: Any]
        else {
            return []
        }
        return extractBilibiliExplicitLogoUrls(from: result)
    }

    private static func parseBilibiliSearchLogoBatch(
        data: Data,
        targetTitle: String,
        year: String,
        wantMotionComic: Bool = false,
        isBangumi: Bool = false,
        preferAnime: Bool = false
    ) -> DomesticLogoProbeBatch {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dataMap = decoded["data"] as? [String: Any],
              let list = dataMap["result"] as? [[String: Any]]
        else {
            return DomesticLogoProbeBatch(candidates: [], matchedSeasons: [])
        }

        let targetYearInt = Int(year)
        var scoredItems: [(item: [String: Any], titleScore: Int, score: Int, seasonId: String?)] = []

        for item in list.prefix(8) {
            let rawTitle = stripHtmlTags(stringVal(item["title"]))
            let rawOrgTitle = stripHtmlTags(stringVal(item["org_title"]))
            let styles = stripHtmlTags(stringVal(item["styles"]))
            let desc = stripHtmlTags(stringVal(item["desc"]))
            guard SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: wantMotionComic,
                candidateTitle: rawTitle,
                candidateContext: "\(rawOrgTitle) \(styles) \(desc)"
            ) else {
                continue
            }

            let titles = [rawTitle, rawOrgTitle].filter { !$0.isEmpty }
            var titleScore = 0
            for cand in titles {
                let s = CuratedDiscoveryService.titleMatchScore(targetTitle: targetTitle, candidateTitle: cand)
                if s > titleScore { titleScore = s }
            }
            guard titleScore >= 60 else { continue }

            var yearBonus = 0
            if let ty = targetYearInt,
               let pubtime = (item["pubtime"] as? NSNumber)?.doubleValue,
               pubtime > 0
            {
                let cal = Calendar(identifier: .gregorian)
                let candYear = cal.component(.year, from: Date(timeIntervalSince1970: pubtime))
                if candYear == ty {
                    yearBonus = 30
                } else if abs(candYear - ty) == 1 {
                    yearBonus = 10
                }
            }

            let animeBonus = (preferAnime && isBangumi) ? 25 : 0
            let sidRaw = stringVal(item["season_id"])
            let seasonId = sidRaw.isEmpty ? nil : sidRaw
            scoredItems.append((item, titleScore, titleScore + yearBonus + animeBonus, seasonId))
        }

        let ordered = scoredItems.sorted { $0.score > $1.score }
        var candidates: [DomesticLogoCandidate] = []
        var matchedSeasons: [BilibiliMatchedSeason] = []
        var seenUrls = Set<String>()
        var seenSeasonIds = Set<String>()
        for entry in ordered.prefix(3) {
            let extracted = extractBilibiliExplicitLogoUrls(from: entry.item)
            for u in extracted where seenUrls.insert(u).inserted {
                candidates.append(DomesticLogoCandidate(url: u, titleMatchScore: entry.titleScore))
            }
            if let sid = entry.seasonId, !sid.isEmpty, seenSeasonIds.insert(sid).inserted {
                matchedSeasons.append(
                    BilibiliMatchedSeason(
                        seasonId: sid,
                        titleMatchScore: entry.titleScore,
                        totalScore: entry.score,
                        isBangumi: isBangumi
                    )
                )
            }
        }
        return DomesticLogoProbeBatch(candidates: candidates, matchedSeasons: matchedSeasons)
    }

    private static func normalizeEligibleBilibiliLogoUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var normalized = trimmed
        if normalized.hasPrefix("//") {
            normalized = "https:\(normalized)"
        } else if normalized.lowercased().hasPrefix("http://") {
            let lower = normalized.lowercased()
            if !lower.hasPrefix("http://127.0.0.1") && !lower.hasPrefix("http://localhost") {
                normalized = "https://" + normalized.dropFirst(7)
            }
        }

        guard var comps = URLComponents(string: normalized),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host?.lowercased(),
              !host.isEmpty
        else {
            return nil
        }

        let rawPath = comps.path.lowercased()
        let basePath = rawPath.split(separator: "@", maxSplits: 1).first.map(String.init) ?? rawPath
        if basePath.hasSuffix(".svg")
            || basePath.hasSuffix(".jpg")
            || basePath.hasSuffix(".jpeg")
            || basePath.hasSuffix(".gif")
        {
            return nil
        }

        // Strip trailing `@...` resize/format suffixes (e.g. `@320w_120h.webp`) to fetch full-resolution PNG.
        if let atIdx = comps.path.firstIndex(of: "@") {
            let strippedPath = String(comps.path[..<atIdx])
            if !strippedPath.isEmpty {
                comps.path = strippedPath
            }
        }

        return comps.url?.absoluteString ?? normalized
    }

    private static func bilibiliCandidateHeaders(for rawUrl: String) -> [String: String] {
        guard let host = URLComponents(string: rawUrl)?.host?.lowercased() else {
            return [:]
        }
        if host == "hdslb.com"
            || host.hasSuffix(".hdslb.com")
            || host == "bilibili.com"
            || host.hasSuffix(".bilibili.com")
        {
            return ["Referer": "https://www.bilibili.com/"]
        }
        return [:]
    }

    private static func stripHtmlTags(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        return htmlTagRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(raw.startIndex..., in: raw),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stringVal(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }

    private final class VisionCancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
    }

    private final class VisionOnceResume<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        private var onFinish: (() -> Void)?
        private var resumed = false

        init(
            continuation: CheckedContinuation<T?, Never>,
            onFinish: (() -> Void)? = nil
        ) {
            self.continuation = continuation
            self.onFinish = onFinish
        }

        func resume(_ value: T?) {
            var cont: CheckedContinuation<T?, Never>?
            var finishHook: (() -> Void)?
            lock.lock()
            if !resumed {
                resumed = true
                cont = continuation
                continuation = nil
                finishHook = onFinish
                onFinish = nil
            }
            lock.unlock()
            finishHook?()
            cont?.resume(returning: value)
        }
    }

    private struct PendingVisionJob: @unchecked Sendable {
        let id: UUID
        let isAuthoritative: Bool
        let run: @Sendable () -> Void
        let cancel: @Sendable () -> Void
    }

    /// Dual-channel bounded Vision OCR concurrency caps:
    /// - Authoritative channel (Hero / visible official ClearLogo): 3 concurrent + LIFO (newest visible Hero first)
    /// - Fallback channel (secondary / Bing / lower-priority probes): 2 concurrent (FIFO)
    /// - Combined total Vision OCR concurrency cap: 4 (prevents CPU/Neural Engine thrashing while ending serial stalls)
    public static let authoritativeVisionMaxConcurrency: Int = 3
    public static let fallbackVisionMaxConcurrency: Int = 2
    public static let totalVisionMaxConcurrency: Int = 4

    private let visionValidationQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.clearlogo.vision",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let pixelValidationQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.clearlogo.pixel",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private let visionSchedulerLock = NSLock()
    private var inFlightAuthoritativeValidationCount: Int = 0
    private var activeAuthoritativeVisionCount: Int = 0
    private var activeFallbackVisionCount: Int = 0
    private var authoritativeVisionPending: [PendingVisionJob] = []
    private var fallbackVisionPending: [PendingVisionJob] = []

    private func hasInFlightAuthoritativeValidation() -> Bool {
        visionSchedulerLock.lock()
        defer { visionSchedulerLock.unlock() }
        return inFlightAuthoritativeValidationCount > 0
    }

    private func adjustInFlightAuthoritativeValidation(_ delta: Int) {
        visionSchedulerLock.lock()
        inFlightAuthoritativeValidationCount = max(0, inFlightAuthoritativeValidationCount + delta)
        visionSchedulerLock.unlock()
    }

    private func enqueueDualChannelVisionJob(_ job: PendingVisionJob) {
        var toDispatch: [PendingVisionJob] = []
        visionSchedulerLock.lock()
        if job.isAuthoritative {
            authoritativeVisionPending.append(job)
        } else {
            fallbackVisionPending.append(job)
        }
        toDispatch = popRunnableVisionJobsLocked()
        visionSchedulerLock.unlock()

        for nextJob in toDispatch {
            dispatchVisionJob(nextJob)
        }
    }

    private func popRunnableVisionJobsLocked() -> [PendingVisionJob] {
        var popped: [PendingVisionJob] = []
        while (activeAuthoritativeVisionCount + activeFallbackVisionCount) < Self.totalVisionMaxConcurrency {
            if !authoritativeVisionPending.isEmpty
                && activeAuthoritativeVisionCount < Self.authoritativeVisionMaxConcurrency
            {
                // LIFO on authoritative channel so the currently visible Hero slide jumps to the front.
                let job = authoritativeVisionPending.removeLast()
                activeAuthoritativeVisionCount += 1
                popped.append(job)
                continue
            }
            if !fallbackVisionPending.isEmpty
                && activeFallbackVisionCount < Self.fallbackVisionMaxConcurrency
            {
                let job = fallbackVisionPending.removeFirst()
                activeFallbackVisionCount += 1
                popped.append(job)
                continue
            }
            break
        }
        return popped
    }

    private func dispatchVisionJob(_ job: PendingVisionJob) {
        visionValidationQueue.async { [weak self] in
            job.run()
            guard let self = self else { return }
            var nextBatch: [PendingVisionJob] = []
            self.visionSchedulerLock.lock()
            if job.isAuthoritative {
                self.activeAuthoritativeVisionCount = max(0, self.activeAuthoritativeVisionCount - 1)
            } else {
                self.activeFallbackVisionCount = max(0, self.activeFallbackVisionCount - 1)
            }
            nextBatch = self.popRunnableVisionJobsLocked()
            self.visionSchedulerLock.unlock()
            for next in nextBatch {
                self.dispatchVisionJob(next)
            }
        }
    }

    private func cancelPendingVisionJob(id: UUID) {
        var removed: PendingVisionJob?
        visionSchedulerLock.lock()
        if let idx = authoritativeVisionPending.firstIndex(where: { $0.id == id }) {
            removed = authoritativeVisionPending.remove(at: idx)
        } else if let idx = fallbackVisionPending.firstIndex(where: { $0.id == id }) {
            removed = fallbackVisionPending.remove(at: idx)
        }
        visionSchedulerLock.unlock()
        removed?.cancel()
    }

    /// Eagerly cancels all queued Vision OCR jobs (invoked on source switching and manual home refresh)
    /// so stale titles from the previous source never block newly visible Hero logos.
    public func cancelAllPendingVisionJobs() {
        var dropped: [PendingVisionJob] = []
        visionSchedulerLock.lock()
        dropped.append(contentsOf: authoritativeVisionPending)
        dropped.append(contentsOf: fallbackVisionPending)
        authoritativeVisionPending.removeAll()
        fallbackVisionPending.removeAll()
        visionSchedulerLock.unlock()

        for job in dropped {
            job.cancel()
        }
    }

    /// Test hook exercising the exact dual-channel bounded concurrent Vision OCR scheduler
    /// (3 authoritative LIFO + 2 fallback FIFO, total cap 4).
    public func runVisionScheduledForTesting<T: Sendable>(
        isAuthoritative: Bool,
        _ work: @escaping @Sendable () -> T?
    ) async -> T? {
        await runLogoValidationOffPool(needsVision: true, isAuthoritative: isAuthoritative, work)
    }

    private func runLogoValidationOffPool<T: Sendable>(
        needsVision: Bool = true,
        isAuthoritative: Bool = true,
        _ work: @escaping @Sendable () -> T?
    ) async -> T? {
        if Task.isCancelled { return nil }
        let flag = VisionCancelFlag()
        let jobId = UUID()
        let trackAuthoritative = needsVision && isAuthoritative
        if trackAuthoritative {
            adjustInFlightAuthoritativeValidation(1)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
                let once = VisionOnceResume(continuation: continuation) { [weak self] in
                    if trackAuthoritative {
                        self?.adjustInFlightAuthoritativeValidation(-1)
                    }
                }
                if flag.isCancelled {
                    once.resume(nil)
                    return
                }
                let executeJob: @Sendable () -> Void = {
                    if flag.isCancelled {
                        once.resume(nil)
                        return
                    }
                    once.resume(work())
                }
                if needsVision {
                    let pending = PendingVisionJob(
                        id: jobId,
                        isAuthoritative: isAuthoritative,
                        run: executeJob,
                        cancel: {
                            flag.cancel()
                            once.resume(nil)
                        }
                    )
                    self.enqueueDualChannelVisionJob(pending)
                    if flag.isCancelled {
                        self.cancelPendingVisionJob(id: jobId)
                    }
                } else {
                    self.pixelValidationQueue.async(execute: executeJob)
                }
            }
        } onCancel: { [weak self] in
            flag.cancel()
            if needsVision {
                self?.cancelPendingVisionJob(id: jobId)
            }
        }
    }

    /// Evaluates title OCR outcome with optional heavy-calligraphy tolerance ONLY for high-confidence
    /// authoritative sources (TMDB high-match explicit-language logos, Bilibili / Tencent / iQIYI / Youku
    /// `title_logo` / `image_title` / `titleImg` / `name_pic`), plus V24 high-confidence explicit-language
    /// TMDB English/original logo acceptance:
    /// - Empty OCR passes ONLY if `passesStrictWideWordmarkConnectedComponentCheck(imageData:)`.
    /// - Partial Chinese calligraphy OCR passes ONLY if 100% of recognized characters belong to the drama title
    ///   subset with zero conflicting outside characters (`isSubsetZeroConflictCalligraphyMatch`).
    /// - High-confidence explicit-language TMDB English / original-language logos (`allowHighConfidenceExplicitOriginalOrEnglishBypass == true`)
    ///   pass when OCR detects a clean, concise wordmark (`2...48` non-whitespace chars, `<= 8` tokens) free of any
    ///   festival/watermark/spam blacklist terms (so `"SPIRITED AWAY"` / `"DEMON SLAYER"` / `"BLACK MIRROR"` are accepted
    ///   even when `original_title` is absent or in another script).
    /// Any festival/watermark/spam OCR text or `ocr_unavailable` failure is ALWAYS 100% rejected.
    public static func shouldAcceptTitleVerificationOutcome(
        _ titleOutcome: LogoTitleVerificationResult,
        imageData: Data,
        allowCalligraphyEmptyOcrBypass: Bool,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        allowHighConfidenceExplicitOriginalOrEnglishBypass: Bool = false
    ) -> Bool {
        if titleOutcome.accepted {
            return true
        }
        guard !titleOutcome.reason.hasPrefix("watermark_or_spam_rejected"),
              !titleOutcome.reason.hasPrefix("corporate_trademark_rejected"),
              !titleOutcome.reason.hasPrefix("idiom_pinyin_or_dictionary_rejected"),
              titleOutcome.reason != "ocr_unavailable"
        else {
            return false
        }
        let trimmedRecognized = titleOutcome.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)

        if allowHighConfidenceExplicitOriginalOrEnglishBypass && !trimmedRecognized.isEmpty {
            guard titleOutcome.reason != "excessive_non_title_text" else {
                return false
            }
            let lowerRec = trimmedRecognized.lowercased()
            let compactRec = lowerRec.replacingOccurrences(of: " ", with: "")
            for bad in LogoTitleContentVerifier.watermarkBlacklist {
                let normBad = bad.lowercased().replacingOccurrences(of: " ", with: "")
                if !normBad.isEmpty && (lowerRec.contains(normBad) || compactRec.contains(normBad)) {
                    return false
                }
            }
            let festivalLaurelBlacklist = [
                "official selection", "film festival", "festival", "cannes",
                "sundance", "venice film", "berlinale", "academy award",
                "golden globe", "emmy award", "bafta", "palme d'or",
                "nominee", "award winner", "in competition",
            ]
            for laurel in festivalLaurelBlacklist {
                if lowerRec.contains(laurel) {
                    return false
                }
            }
            let nonWhitespaceCount = trimmedRecognized.unicodeScalars.filter {
                !CharacterSet.whitespacesAndNewlines.contains($0)
            }.count
            let wordTokens = trimmedRecognized
                .components(separatedBy: CharacterSet.whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            if nonWhitespaceCount >= 2 && nonWhitespaceCount <= 48 && wordTokens.count <= 8 {
                return true
            }
        }

        guard allowCalligraphyEmptyOcrBypass else {
            return false
        }
        if trimmedRecognized.isEmpty {
            return TransparentLogoValidator.passesStrictWideWordmarkConnectedComponentCheck(imageData: imageData)
        }
        guard !targetTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
            recognizedText: trimmedRecognized,
            targetTitle: targetTitle,
            originalTitle: originalTitle,
            akaTitles: akaTitles
        )
    }

    private func fetchAndValidateCandidate(
        rawUrl: String,
        headers: [String: String],
        tier: Int,
        strict: Bool,
        expectsChineseScript: Bool = false,
        requireTitleContentMatch: Bool = false,
        targetTitle: String = "",
        originalTitle: String? = nil,
        akaTitles: [String] = [],
        includeJapaneseRecognition: Bool = false,
        isAuthoritative: Bool = true,
        allowCalligraphyEmptyOcrBypass: Bool = false,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let extracted = CmsParser.extractPosterUrlAndHeaders(rawUrl)
        let cleanUrl = extracted.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleanUrl.lowercased()
        guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
              let url = URL(string: cleanUrl)
        else {
            return nil
        }

        var req = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: Self.candidateDownloadTimeoutSeconds
        )
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        for (k, v) in extracted.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              !data.isEmpty,
              data.count <= Self.maxDownloadBytes
        else {
            return nil
        }

        if Task.isCancelled { return nil }
        let needsVision = expectsChineseScript || requireTitleContentMatch
        let trimmed = await self.runLogoValidationOffPool(
            needsVision: needsVision,
            isAuthoritative: isAuthoritative
        ) { () -> (data: Data, width: Int, height: Int)? in
            guard let valid = TransparentLogoValidator.validateTrimAndEncodePngWithSize(
                imageData: data,
                strict: strict
            ) else {
                return nil
            }
            if requireTitleContentMatch {
                let titleOutcome = LogoTitleContentVerifier.verify(
                    imageData: valid.data,
                    targetTitle: targetTitle,
                    originalTitle: originalTitle,
                    akaTitles: akaTitles,
                    includeJapaneseRecognition: includeJapaneseRecognition
                )
                guard Self.shouldAcceptTitleVerificationOutcome(
                    titleOutcome,
                    imageData: valid.data,
                    allowCalligraphyEmptyOcrBypass: allowCalligraphyEmptyOcrBypass,
                    targetTitle: targetTitle,
                    originalTitle: originalTitle,
                    akaTitles: akaTitles
                ) else {
                    return nil
                }
                if expectsChineseScript && titleOutcome.accepted {
                    let scriptOutcome = LogoScriptVerifier.evaluateRecognizedText(
                        titleOutcome.recognizedText,
                        expectsChineseScript: true
                    )
                    guard scriptOutcome.accepted else { return nil }
                }
            } else if expectsChineseScript {
                let outcome = LogoScriptVerifier.verify(
                    imageData: valid.data,
                    expectsChineseScript: true
                )
                guard outcome.accepted else { return nil }
            }
            return valid
        }
        guard let trimmed = trimmed else {
            return nil
        }

        return StylizedLogoResolved(
            imageData: trimmed.data,
            sourceUrl: cleanUrl,
            tier: tier,
            pixelWidth: trimmed.width,
            pixelHeight: trimmed.height
        )
    }

    // MARK: - Private Cache & Helpers

    private func storeCacheAsync(
        _ resolved: StylizedLogoResolved,
        keys: CacheKeySet,
        isPrivate: Bool
    ) async {
        guard !keys.primaryKey.isEmpty else { return }
        storeInMemory(resolved, keys: keys, isPrivate: isPrivate)
        if !isPrivate, diskCacheDirectory != nil {
            var uniqueDiskKeys: [String] = []
            var seen = Set<String>()
            for candidate in [keys.primaryKey, keys.titleKey, keys.yearlessKey] {
                if !candidate.isEmpty && seen.insert(candidate).inserted {
                    uniqueDiskKeys.append(candidate)
                }
            }
            guard !uniqueDiskKeys.isEmpty else { return }
            let resolvedYear = keys.effectiveYear
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                diskWriteQueue.async { [weak self] in
                    if let self = self {
                        for diskKey in uniqueDiskKeys {
                            self.writeDiskCache(resolved, forKey: diskKey, resolvedYear: resolvedYear)
                        }
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func storeInMemory(
        _ resolved: StylizedLogoResolved,
        keys: CacheKeySet,
        isPrivate: Bool
    ) {
        let cache = isPrivate ? privateMemoryCache : publicMemoryCache
        let cost = max(1, resolved.imageData.count)
        let box = CachedLogoBox(resolved: resolved, resolvedYear: keys.effectiveYear)

        if !keys.primaryKey.isEmpty {
            cache.setObject(box, forKey: keys.primaryKey as NSString, cost: cost)
        }
        if !keys.titleKey.isEmpty && keys.titleKey != keys.primaryKey {
            cache.setObject(box, forKey: keys.titleKey as NSString, cost: cost)
        }
        if !keys.yearlessKey.isEmpty && keys.yearlessKey != keys.titleKey && keys.yearlessKey != keys.primaryKey {
            cache.setObject(box, forKey: keys.yearlessKey as NSString, cost: cost)
        }
    }

    private func isRecentlyMissed(_ missKey: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let stamped = missCache[missKey] else { return false }
        if Date().timeIntervalSince(stamped) < Self.missCacheTtlSeconds {
            return true
        }
        missCache.removeValue(forKey: missKey)
        return false
    }

    private func recordMiss(_ missKey: String) {
        lock.lock()
        missCache[missKey] = Date()
        lock.unlock()
    }

    private func clearMiss(_ missKey: String) {
        lock.lock()
        missCache.removeValue(forKey: missKey)
        lock.unlock()
    }

    private func mayHaveDiskCacheFile(named filename: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let index = diskFilenameIndex else {
            return true
        }
        return index.contains(filename)
    }

    private func readDiskCacheAsync(for keys: CacheKeySet) async -> StylizedLogoResolved? {
        guard diskCacheDirectory != nil else { return nil }
        var probes: [(key: String, expectedYear: String?)] = []
        if !keys.primaryKey.isEmpty {
            let filename = "\(Self.sha256Hex(keys.primaryKey)).png"
            if mayHaveDiskCacheFile(named: filename) {
                probes.append((keys.primaryKey, nil))
            }
        }
        if !keys.hasDirectUrl,
           !keys.yearlessKey.isEmpty,
           keys.yearlessKey != keys.primaryKey
        {
            let filename = "\(Self.sha256Hex(keys.yearlessKey)).png"
            if mayHaveDiskCacheFile(named: filename) {
                let yearFilter = keys.effectiveYear.isEmpty ? nil : keys.effectiveYear
                probes.append((keys.yearlessKey, yearFilter))
            }
        }
        guard !probes.isEmpty else { return nil }
        let pendingProbes = probes
        return await withCheckedContinuation { continuation in
            diskReadQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: nil)
                    return
                }
                for probe in pendingProbes {
                    if let hit = self.readDiskCache(forKey: probe.key, expectedYear: probe.expectedYear) {
                        continuation.resume(returning: hit)
                        return
                    }
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private func readDiskCache(forKey key: String, expectedYear: String? = nil) -> StylizedLogoResolved? {
        guard let dir = diskCacheDirectory else { return nil }
        let hash = Self.sha256Hex(key)
        let pngFilename = "\(hash).png"
        guard mayHaveDiskCacheFile(named: pngFilename) else { return nil }

        let pngUrl = dir.appendingPathComponent(pngFilename)
        guard FileManager.default.fileExists(atPath: pngUrl.path),
              let pngData = try? Data(contentsOf: pngUrl),
              !pngData.isEmpty
        else {
            return nil
        }

        let metaUrl = dir.appendingPathComponent("\(hash).meta.json")
        if let metaData = try? Data(contentsOf: metaUrl),
           let meta = try? JSONDecoder().decode(DiskLogoMeta.self, from: metaData)
        {
            if let expected = expectedYear,
               !expected.isEmpty,
               let storedYear = meta.resolvedYear,
               !storedYear.isEmpty,
               storedYear != expected
            {
                return nil
            }
            return StylizedLogoResolved(
                imageData: pngData,
                sourceUrl: meta.sourceUrl,
                tier: meta.tier,
                pixelWidth: meta.pixelWidth,
                pixelHeight: meta.pixelHeight
            )
        }

        var width = 0
        var height = 0
        #if canImport(CoreGraphics) && canImport(ImageIO)
        if let source = CGImageSourceCreateWithData(pngData as CFData, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        {
            width = cgImage.width
            height = cgImage.height
        }
        #endif
        return StylizedLogoResolved(
            imageData: pngData,
            sourceUrl: "",
            tier: 1,
            pixelWidth: width,
            pixelHeight: height
        )
    }

    private func writeDiskCache(
        _ resolved: StylizedLogoResolved,
        forKey key: String,
        resolvedYear: String = ""
    ) {
        guard let dir = diskCacheDirectory else { return }
        let hash = Self.sha256Hex(key)
        let pngFilename = "\(hash).png"
        let pngUrl = dir.appendingPathComponent(pngFilename)
        let metaUrl = dir.appendingPathComponent("\(hash).meta.json")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try resolved.imageData.write(to: pngUrl, options: [.atomic])
            lock.lock()
            if diskFilenameIndex != nil {
                diskFilenameIndex?.insert(pngFilename)
            }
            lock.unlock()
            let meta = DiskLogoMeta(
                sourceUrl: resolved.sourceUrl,
                tier: resolved.tier,
                pixelWidth: resolved.pixelWidth,
                pixelHeight: resolved.pixelHeight,
                resolvedYear: resolvedYear.isEmpty ? nil : resolvedYear
            )
            let metaData = try JSONEncoder().encode(meta)
            try metaData.write(to: metaUrl, options: [.atomic])
        } catch {
            // Non-fatal cache write failure
        }
    }

    private static func directLogoCandidates(video: CmsVideo, override: SeriesScrapeOverride?) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in [override?.logoUrl ?? "", video.logoUrl] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    private static func cacheKeys(for video: CmsVideo, override: SeriesScrapeOverride?) -> CacheKeySet {
        let directOverride = override?.logoUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let directVideo = video.logoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let direct = !directOverride.isEmpty ? directOverride : directVideo

        let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveTitle = !overrideTitle.isEmpty ? overrideTitle : video.title

        let overrideYear = extractFourDigitYear(override?.matchedYear ?? "")
        let videoYear = extractFourDigitYear(video.year)
        let parsed = CanonicalTitleCleaner.parse(
            effectiveTitle,
            year: !overrideYear.isEmpty ? overrideYear : (videoYear.isEmpty ? nil : videoYear)
        )
        let cleaned = parsed.cleanedTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let effectiveYear: String
        if !overrideYear.isEmpty {
            effectiveYear = overrideYear
        } else if !videoYear.isEmpty {
            effectiveYear = videoYear
        } else {
            effectiveYear = CanonicalTitleCleaner.extractYear(from: effectiveTitle, fallbackYear: nil) ?? ""
        }

        let animeDecision = AnimeContextResolver.resolve(video: video, override: override)
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime
        let workTag = AnimeContextResolver.cacheKeySuffix(wantMotionComic: wantMotionComic, isAnime: isAnime)
        let titleKey = cleaned.isEmpty ? "" : "title|\(cleaned)|\(effectiveYear)|\(workTag)"
        let yearlessKey = cleaned.isEmpty ? "" : "title|\(cleaned)||\(workTag)"
        let primaryKey: String
        if !direct.isEmpty {
            primaryKey = "direct|\(direct)|\(cleaned)|\(effectiveYear)|\(workTag)"
        } else {
            primaryKey = titleKey
        }
        return CacheKeySet(
            primaryKey: primaryKey,
            titleKey: titleKey,
            yearlessKey: yearlessKey,
            effectiveYear: effectiveYear,
            hasDirectUrl: !direct.isEmpty,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime
        )
    }

    private static func cacheKey(for video: CmsVideo, override: SeriesScrapeOverride?) -> String {
        cacheKeys(for: video, override: override).primaryKey
    }

    private static func extractFourDigitYear(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let match = yearRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let range = Range(match.range(at: 1), in: trimmed)
        else {
            return ""
        }
        return String(trimmed[range])
    }

    private static func decodeHtmlEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func encodeQueryParam(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func sha256Hex(_ input: String) -> String {
        let data = Data(input.utf8)
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
        #elseif canImport(CommonCrypto)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { ptr in
            _ = CC_SHA256(ptr.baseAddress, CC_LONG(data.count), &hash)
        }
        return hash.map { String(format: "%02x", $0) }.joined()
        #else
        return String(input.hashValue, radix: 16)
        #endif
    }
}
