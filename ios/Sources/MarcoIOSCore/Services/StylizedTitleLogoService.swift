// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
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
            for (xRange, yRange) in cornerBlocks {
                for cy in yRange {
                    let rowStart = cy * bytesPerRow
                    for cx in xRange {
                        if pixels[rowStart + cx * 4 + 3] > cornerAlphaThreshold {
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
                    }
                }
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

        let ratioRange: ClosedRange<Double> = strict ? 0.35...0.94 : 0.15...0.97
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

        let aspectRange: ClosedRange<Double> = strict ? 1.5...6.8 : 1.1...9.0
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

    private static let ocrMaxPixelSize = 640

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
        #if targetEnvironment(simulator)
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
        #if targetEnvironment(simulator)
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
    ]

    private static let ocrMaxPixelSize = 680

    private static let englishStopwords: Set<String> = [
        "the", "of", "a", "an", "and", "in", "to", "for", "on", "at", "by",
    ]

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

    private static let segmentSplitChars = CharacterSet(charactersIn: "/|｜·:：—–-()（）[]【】")

    /// Normalizes a title or OCR string for deterministic title comparison:
    /// Traditional -> Simplified Chinese, Fullwidth -> Halfwidth, lowercase, strips season/year/quality
    /// markers, and retains only Han ideographs and ASCII alphanumerics.
    public static func normalizeForTitleComparison(_ raw: String) -> String {
        let stripped = stripNoisePreservingBoundaries(raw)
        return retainHanAndAsciiAlnum(stripped)
    }

    /// Evaluates OCR-recognized text against `targetTitle` and optional `originalTitle`.
    /// - Rejects empty OCR text (`empty_ocr_no_text`).
    /// - Rejects blacklisted watermark/spam tokens unless the target title itself contains that token.
    /// - Requires Chinese core Hanzi hit rate `>= 0.60` (with anti-bloat cap) OR exact Latin core word match.
    public static func evaluateTitleMatch(
        recognizedText: String,
        targetTitle: String,
        originalTitle: String? = nil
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

        let targetRawCombined = [targetTitle, originalTitle]
            .compactMap { $0 }
            .map { compactWithoutNoiseStripping($0) }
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

        let candidateForms = buildCandidateTargetForms(
            targetTitle: targetTitle,
            originalTitle: originalTitle
        )
        guard !candidateForms.isEmpty else {
            return LogoTitleVerificationResult(
                accepted: false,
                recognizedText: recognizedText,
                matchedRatio: 0.0,
                reason: "empty_target_title"
            )
        }

        let recognizedHan = extractHanCharacters(from: recognizedNorm)
        let recognizedWordBoundary = stripNoisePreservingBoundaries(recognizedText)
        let recognizedLatinTokens = extractLatinTokens(from: recognizedWordBoundary)
        let recognizedLatinTokenSet = Set(recognizedLatinTokens)
        let recognizedLatinCompact = recognizedLatinTokens.joined()

        var bestRatio = 0.0
        var sawExcessiveText = false

        for form in candidateForms {
            let formNorm = normalizeForTitleComparison(form)
            guard !formNorm.isEmpty else { continue }

            // 1. Chinese target matching (core Hanzi hit rate >= 60%)
            let targetHan = extractHanCharacters(from: formNorm)
            if !targetHan.isEmpty {
                var recCounts: [Character: Int] = [:]
                for ch in recognizedHan {
                    recCounts[ch, default: 0] += 1
                }
                var matchedCount = 0
                for ch in targetHan {
                    if let c = recCounts[ch], c > 0 {
                        matchedCount += 1
                        recCounts[ch] = c - 1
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

        return LogoTitleVerificationResult(
            accepted: false,
            recognizedText: recognizedText,
            matchedRatio: bestRatio,
            reason: sawExcessiveText ? "excessive_non_title_text" : "title_mismatch"
        )
    }

    /// Runs accurate Apple Vision OCR (`zh-Hans`, `zh-Hant`, `en-US`) on `imageData` composited onto
    /// a high-contrast opaque backing (with dual-polarity retry for dual-tone logos) and enforces
    /// `evaluateTitleMatch`. Fail-closed (`accepted: false`) when Vision is unavailable or errors.
    public static func verify(
        imageData: Data,
        targetTitle: String,
        originalTitle: String? = nil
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

        let targetNeedsCjk = !extractHanCharacters(
            from: normalizeForTitleComparison("\(targetTitle) \(originalTitle ?? "")")
        ).isEmpty

        let primaryBackingDark = decoded.isLightForeground
        guard let primaryImage = compositeOnBacking(cgImage: decoded.cgImage, darkBacking: primaryBackingDark),
              let primaryText = recognizeAccurateText(in: primaryImage, targetNeedsCjk: targetNeedsCjk)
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
            originalTitle: originalTitle
        )
        if primaryResult.accepted || primaryResult.reason.hasPrefix("watermark_or_spam_rejected") {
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
           let secondaryText = recognizeAccurateText(in: secondaryImage, targetNeedsCjk: targetNeedsCjk)
        {
            let secondaryResult = evaluateTitleMatch(
                recognizedText: secondaryText,
                targetTitle: targetTitle,
                originalTitle: originalTitle
            )
            if secondaryResult.accepted {
                return secondaryResult
            }
            if secondaryResult.reason.hasPrefix("watermark_or_spam_rejected") {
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
                    originalTitle: originalTitle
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

    // MARK: - Private Normalization & Vision Helpers

    private static func normalizeScriptAndCase(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if let simplified = text.applyingTransform(
            StringTransform(rawValue: "Traditional-Simplified"),
            reverse: false
        ) {
            text = simplified
        }
        if let halfwidth = text.applyingTransform(
            StringTransform(rawValue: "Fullwidth-Halfwidth"),
            reverse: false
        ) {
            text = halfwidth
        }
        return text.lowercased()
    }

    private static func compactWithoutNoiseStripping(_ raw: String) -> String {
        retainHanAndAsciiAlnum(normalizeScriptAndCase(raw))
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

    private static func retainHanAndAsciiAlnum(_ text: String) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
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
        originalTitle: String?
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

        let roots = [targetTitle, originalTitle]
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
            // Extract pure-Han and pure-Latin sub-segments for mixed titles like "童话继姐妹 STEPS"
            let boundary = stripNoisePreservingBoundaries(root)
            let hanOnly = String(extractHanCharacters(from: boundary))
            if hanOnly.count >= 2 {
                addForm(hanOnly)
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

    private static func recognizeAccurateText(in cgImage: CGImage, targetNeedsCjk: Bool) -> String? {
        let request = VNRecognizeTextRequest()
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        request.recognitionLevel = targetNeedsCjk ? .accurate : .fast
        request.usesLanguageCorrection = targetNeedsCjk
        #else
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        #endif
        request.recognitionLanguages = targetNeedsCjk
            ? ["zh-Hans", "zh-Hant", "en-US"]
            : ["en-US"]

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
/// - Stage B (Controlled Fallback — ONLY executed when Stage A returns `nil`):
///   - Controlled transparent wide-format logo retrieval (`cn.bing.com`, `strict: true`) where 100% of
///     candidates MUST pass `LogoTitleContentVerifier` OCR title match verification.
/// Privacy space (`isPrivate == true`) strictly stops after Tier 1 and never reads or writes disk cache.
public final class StylizedTitleLogoService: @unchecked Sendable {
    public static let shared = StylizedTitleLogoService()

    public static let cacheSchemaVersionKey = "marco.clearlogo.cache_schema_version"
    public static let currentCacheSchemaVersion = 3
    public static let defaultCacheDirectoryName = "MarcoClearLogos"
    private static let legacyCacheDirectoryName = "MarcoTitleLogos"

    public static let zhWikipediaHost = "zh.wikipedia.org"
    public static let enWikipediaHost = "en.wikipedia.org"
    public static let wikimediaCommonsHost = "commons.wikimedia.org"

    private static let maxDownloadBytes = 3 * 1024 * 1024
    private static let maxMemoryEntries = 64
    private static let maxMemoryCostBytes = 16 * 1024 * 1024
    private static let maxBingCandidatesToProbe = 6
    private static let maxBilibiliCandidatesToProbe = 4
    private static let maxWikimediaCandidatesToProbe = 6
    private static let candidateDownloadTimeoutSeconds: TimeInterval = 1.8
    private static let missCacheTtlSeconds: TimeInterval = 120
    private static let bilibiliBuvidCookie = "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;"
    private static let wikimediaUserAgent = "MarcoMovie/1.0 (iOS Media Client)"

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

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
    }

    private struct DomesticLogoProbeBatch: Sendable {
        let urls: [String]
        let bilibiliSeasonId: String?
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

    private var missCache: [String: Date] = [:]
    private var inFlightResolutions: [String: CoalescedLogoEntry] = [:]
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
            cfg.timeoutIntervalForRequest = 6
            cfg.timeoutIntervalForResource = 12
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
            oldApi.invalidateAndCancel()
            oldBing.invalidateAndCancel()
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
        lock.lock()
        missCache.removeAll()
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
        lock.unlock()

        let breaker = wikimediaBreaker
        Task {
            await breaker.reset(generation: resetGen)
        }

        for entry in uniqueEntries {
            entry.cancelAll()
        }

        if let dir = diskCacheDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Canonical normalized title/year cache key shared across Home Hero and Detail
    /// so navigating from Home Hero to Detail gets a 0ms instant memory hit.
    public static func normalizedTitleCacheKey(title: String, year: String? = nil) -> String {
        let parsed = CanonicalTitleCleaner.parse(title, year: year)
        let cleaned = parsed.cleanedTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return "" }
        let explicitYear = extractFourDigitYear(year ?? "")
        let effectiveYear = !explicitYear.isEmpty ? explicitYear : (parsed.extractedYear ?? "")
        return "title|\(cleaned)|\(effectiveYear)"
    }

    /// Synchronous 0ms memory-only `NSCache` lookup by normalized title/year shared across Home Hero and Detail.
    public func cachedLogo(
        title: String,
        year: String? = nil,
        isPrivate: Bool = false
    ) -> StylizedLogoResolved? {
        let parsed = CanonicalTitleCleaner.parse(title, year: year)
        let cleaned = parsed.cleanedTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return nil }

        let explicitYear = Self.extractFourDigitYear(year ?? "")
        let effectiveYear = !explicitYear.isEmpty ? explicitYear : (parsed.extractedYear ?? "")
        let exactKey = "title|\(cleaned)|\(effectiveYear)"
        let cache = isPrivate ? privateMemoryCache : publicMemoryCache

        if let exact = cache.object(forKey: exactKey as NSString) {
            return exact.resolved
        }
        if !effectiveYear.isEmpty {
            let yearlessKey = "title|\(cleaned)|"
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

    public func resolveLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        headers: [String: String] = [:],
        tmdbApiKey: String = "",
        isPrivate: Bool = false,
        session: URLSession? = nil
    ) async -> StylizedLogoResolved? {
        if let hit = cachedLogo(for: video, override: override, isPrivate: isPrivate) {
            return hit
        }

        let keys = Self.cacheKeys(for: video, override: override)
        let key = keys.primaryKey
        let trimmedTmdbKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let coordinator = TmdbNetworkCoordinator.shared
        let canUseTmdbChannel = !trimmedTmdbKey.isEmpty
            || coordinator.hasCustomApiMirror()
            || coordinator.supportsReadOnlyFallback
        let tmdbAvailable = !isPrivate
            && canUseTmdbChannel
            && coordinator.canAttemptApi()
            && coordinator.isImageLikelyReachable()
        let scopePrefix = "\(isPrivate ? "priv" : "pub")|\(tmdbAvailable ? "1" : "0")"
        let missKey = "\(scopePrefix)|\(key)"

        if isRecentlyMissed(missKey) {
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
                session: session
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
                    session: session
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
        session: URLSession?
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

        if isRecentlyMissed(missKey) {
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

        let lookupCandidates: [String] = {
            let rawCandidates = CanonicalTitleCleaner.extractLookupCandidates(
                rawTitle: effectiveTitle,
                year: effectiveYear.isEmpty ? nil : effectiveYear
            )
            return rawCandidates.isEmpty ? [cleanedTitle] : rawCandidates
        }()
        let primaryCandidate = lookupCandidates[0]
        let secondaryCandidates = Array(lookupCandidates.dropFirst().prefix(2))
        let stagedCandidates = [primaryCandidate] + secondaryCandidates

        let coordinator = TmdbNetworkCoordinator.shared
        let canUseTmdbChannel = !trimmedTmdbKey.isEmpty
            || coordinator.hasCustomApiMirror()
            || coordinator.supportsReadOnlyFallback

        let fallbackOriginalTitle: String? = {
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

        // Stage A (Authoritative Sources — NO Bing/web scraper racing or cancelling TMDB!)
        // - Tier 2A: TMDB `/images` `logos[]` (`original` with automatic `w500` fallback, user key / keyless mirror / read-only web)
        // - Tier 2B: Bilibili PGC official explicit logo fields ONLY
        // - Tier 2C: Wikimedia / Wikipedia transparent logo channel (zero-VPN authoritative rescue when 2A & 2B miss)
        // Always try primary cleaned title first; fall back to stripped-subtitle/core candidates only on miss.
        for candidate in stagedCandidates {
            guard !Task.isCancelled else { return nil }
            let shouldQueryTmdb = canUseTmdbChannel
                && coordinator.canAttemptApi()
                && coordinator.isImageLikelyReachable()
            let candExpectsChinese = Self.expectsChineseScript(
                title: candidate,
                area: video.area,
                tag: video.tag
            )
            if let stageAResolved = await resolveStageAAuthoritative(
                cleanedTitle: candidate,
                fallbackOriginalTitle: fallbackOriginalTitle,
                year: effectiveYear,
                videoArea: video.area,
                videoTag: video.tag,
                expectsChineseScript: candExpectsChinese,
                tmdbApiKey: trimmedTmdbKey,
                shouldQueryTmdb: shouldQueryTmdb,
                originalTitleBox: originalTitleBox,
                apiSession: apiSession
            ) {
                await storeCacheAsync(stageAResolved, keys: keys, isPrivate: false)
                clearMiss(missKey)
                return stageAResolved
            }
        }

        guard !Task.isCancelled else { return nil }

        // Stage B (Controlled Fallback — ONLY executed when Stage A completes with `nil`!)
        // 100% of Stage B candidates MUST pass `LogoTitleContentVerifier.verify(...)` OCR title verification.
        let bingSession = session ?? Self.sharedBingSession
        let effectiveOriginalTitle = originalTitleBox.value ?? fallbackOriginalTitle
        for (idx, candidate) in stagedCandidates.enumerated() {
            guard !Task.isCancelled else { return nil }
            let candExpectsChinese = Self.expectsChineseScript(
                title: candidate,
                area: video.area,
                tag: video.tag
            )
            let candidateOriginal: String? = (idx == 0)
                ? effectiveOriginalTitle
                : (effectiveOriginalTitle ?? (candidate.lowercased() != primaryCandidate.lowercased() ? primaryCandidate : nil))
            if let stageBResolved = await resolveStageBControlledFallback(
                cleanedTitle: candidate,
                year: effectiveYear,
                originalTitle: candidateOriginal,
                expectsChineseScript: candExpectsChinese,
                bingSession: bingSession
            ) {
                await storeCacheAsync(stageBResolved, keys: keys, isPrivate: false)
                clearMiss(missKey)
                return stageBResolved
            }
        }

        recordMiss(missKey)
        return nil
    }

    /// Stage A: Runs authoritative official sources (TMDB Tier 2A + Bilibili PGC Official Explicit Logo Tier 2B)
    /// concurrently without any web image scraper racing or cancelling them, followed by Stage A Tier 2C
    /// Wikimedia / Wikipedia zero-VPN transparent logo rescue when both TMDB & Bilibili miss.
    private func resolveStageAAuthoritative(
        cleanedTitle: String,
        fallbackOriginalTitle: String?,
        year: String,
        videoArea: String,
        videoTag: String,
        expectsChineseScript: Bool,
        tmdbApiKey: String,
        shouldQueryTmdb: Bool,
        originalTitleBox: OriginalTitleBox,
        apiSession: URLSession
    ) async -> StylizedTitleLogoResult? {
        let primaryAuthoritative: StylizedTitleLogoResult? = await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            if shouldQueryTmdb {
                group.addTask { [self] in
                    await self.resolveFromTmdb(
                        cleanedTitle: cleanedTitle,
                        year: year,
                        videoArea: videoArea,
                        videoTag: videoTag,
                        apiKey: tmdbApiKey,
                        originalTitleBox: originalTitleBox,
                        session: apiSession
                    )
                }
            }

            group.addTask { [self] in
                await self.resolveFromBilibiliOfficialLogo(
                    cleanedTitle: cleanedTitle,
                    year: year,
                    expectsChineseScript: expectsChineseScript,
                    session: apiSession
                )
            }

            while let outcome = await group.next() {
                if let resolved = outcome {
                    group.cancelAll()
                    return resolved
                }
            }
            return nil
        }

        if let resolved = primaryAuthoritative {
            return resolved
        }
        guard !Task.isCancelled else { return nil }

        // Stage A Tier 2C: Wikimedia / Wikipedia transparent logo channel (strict transparency + OCR verified)
        let effectiveOriginalTitle = originalTitleBox.value ?? fallbackOriginalTitle
        return await resolveFromWikimediaLogo(
            title: cleanedTitle,
            originalTitle: effectiveOriginalTitle,
            year: year,
            expectsChineseScript: expectsChineseScript,
            session: apiSession
        )
    }

    /// Stage B: Controlled fallback executed ONLY after Stage A returns `nil`.
    /// Enforces `strict: true` transparency/aspect bounds AND mandatory `LogoTitleContentVerifier` OCR verification.
    private func resolveStageBControlledFallback(
        cleanedTitle: String,
        year: String,
        originalTitle: String?,
        expectsChineseScript: Bool,
        bingSession: URLSession
    ) async -> StylizedTitleLogoResult? {
        await resolveFromBing(
            cleanedTitle: cleanedTitle,
            year: year,
            originalTitle: originalTitle,
            expectsChineseScript: expectsChineseScript,
            session: bingSession
        )
    }

    // MARK: - Pure Static Parsers & Language Gates (Deterministic & Testable)

    private static let bingLogoSpamTokens: [String] = [
        "教育", "培训", "有限公司", "集团", "科技", "学校", "学院", "医院", "招聘",
        "银行", "房产", "律师", "地产", "建材", "医疗", "装修", "餐饮", "物流",
        "素材", "模板", "千图", "摄图", "昵图", "包图", "我图", "觅知", "千库",
        "58pic", "ibaotu", "699pic", "nipic", "51miz", "pngtree", "vecteezy",
    ]

    private static let bingEntertainmentCues: [String] = [
        "电影", "电视", "剧集", "动漫", "番剧", "动画", "影院", "片名", "海报",
        "clearlogo", "tmdb", "fanart", "douban", "imdb", "movie", "series", "anime", "film", "drama",
    ]

    private static let chineseOriginAreaTagCues: [String] = [
        "大陆", "中国", "国产", "内地", "香港", "港剧", "港片", "台湾", "台剧",
        "华语", "古装", "武侠", "仙侠", "历史", "年代", "宫廷", "玄幻", "民国",
        "谍战", "悬疑国产",
    ]

    private static let foreignOriginAreaTagCues: [String] = [
        "美国", "英国", "法国", "德国", "日本", "韩国", "欧美", "日剧", "韩剧",
        "日漫", "泰剧", "印度", "西班牙", "意大利", "加拿大", "澳大利亚", "俄罗斯",
        "墨西哥", "巴西", "瑞典", "丹麦", "挪威", "美剧", "英剧", "好莱坞",
        "漫威", "迪士尼", "皮克斯",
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
        if chineseOriginAreaTagCues.contains(where: { combinedMeta.contains($0) }) {
            return true
        }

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
    /// with domestic-host prioritization and interleaved racing order.
    public static func parseBingTransparentLogoCandidates(
        html: String,
        targetTitle: String = ""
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

            let metaLower = "\(cardTitle) \(cardDesc) \(cardPurl) \(murl) \(turl)".lowercased()
            if bingLogoSpamTokens.contains(where: { metaLower.contains($0) }) {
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

    /// Pure, deterministic TMDB `/images` `logos[]` ranker.
    /// Strict language priority:
    /// 1. `zh-CN` / `zh-SG` (`iso_639_1 == "zh"` and `iso_3166_1` in `["CN", "SG"]`)
    /// 2. `zh-TW` / `zh-HK` (`iso_639_1 == "zh"` and `iso_3166_1` in `["TW", "HK"]`)
    /// 3. Generic `zh` (`iso_639_1 == "zh"`)
    /// 4. `en` (`iso_639_1 == "en"`) — strictly excluded when `expectsChineseScript == true`
    /// 5. `ja` (`iso_639_1 == "ja"`) — strictly excluded when `expectsChineseScript == true`
    /// 6. `null` / empty (participates in ranking; MUST pass `LogoTitleContentVerifier` OCR verification)
    /// Allows `.svg` vector logos (rasterized to `.png` via `rewriteTmdbLogoPathForCdn`), prefers `.png`/`.svg`,
    /// aspect ratio `>= 1.3`, width `>= 200`, and higher `vote_average`.
    public static func rankTmdbLogoFilePaths(
        from logos: [[String: Any]],
        expectsChineseScript: Bool = false
    ) -> [String] {
        struct ScoredTmdbLogo {
            let path: String
            let langRank: Int
            let isTransparentFormat: Bool
            let aspectTier: Int
            let widthTier: Int
            let voteAverage: Double
            let width: Int
            let index: Int
        }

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
                || rawLang.hasPrefix("zh-"))

            if expectsChineseScript && !rawLang.isEmpty && !isChineseLang {
                continue
            }

            let langRank: Int
            if (rawLang == "zh" && (rawRegion == "CN" || rawRegion == "SG"))
                || rawLang == "zh-cn"
                || rawLang == "zh-sg"
                || rawLang == "cn"
            {
                langRank = 6
            } else if (rawLang == "zh" && (rawRegion == "TW" || rawRegion == "HK"))
                || rawLang == "zh-tw"
                || rawLang == "zh-hk"
                || rawLang == "tw"
                || rawLang == "hk"
            {
                langRank = 5
            } else if rawLang == "zh" || rawLang == "yue" || rawLang.hasPrefix("zh-") {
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

            scored.append(
                ScoredTmdbLogo(
                    path: path,
                    langRank: langRank,
                    isTransparentFormat: isTransparentFormat,
                    aspectTier: aspectTier,
                    widthTier: widthTier,
                    voteAverage: voteAverage,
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
                if lhs.voteAverage != rhs.voteAverage { return lhs.voteAverage > rhs.voteAverage }
                if lhs.width != rhs.width { return lhs.width > rhs.width }
                return lhs.index < rhs.index
            }
            .map(\.path)
    }

    /// Parses TMDB `/images` response JSON and returns ranked logo `file_path`s via `rankTmdbLogoFilePaths(from:expectsChineseScript:)`.
    public static func parseTmdbLogoPaths(
        data: Data,
        expectsChineseScript: Bool = false
    ) -> [String] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let logos = decoded["logos"] as? [[String: Any]]
        else {
            return []
        }
        return rankTmdbLogoFilePaths(from: logos, expectsChineseScript: expectsChineseScript)
    }

    /// Whitelist of explicit Bilibili PGC official logo field names.
    /// Cover/poster/square/badge/`images` fields are strictly excluded.
    public static let bilibiliExplicitLogoFieldKeys: [String] = [
        "title_logo", "horizontal_logo", "logo", "title_img", "word_logo",
        "logo_url", "clear_logo", "clearlogo", "series_logo",
    ]

    /// Extracts ONLY explicit official logo field URLs from a Bilibili PGC item or season JSON dictionary.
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

        return out
    }

    /// Parses Bilibili PGC search JSON and returns explicit official logo URLs for matched works.
    public static func parseBilibiliSearchExplicitLogoUrls(
        data: Data,
        targetTitle: String,
        year: String = ""
    ) -> [String] {
        parseBilibiliSearchLogoBatch(data: data, targetTitle: targetTitle, year: year).urls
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

    /// Returns `true` when a MediaWiki `File:` title represents a candidate transparent PNG/SVG title logo
    /// while strictly rejecting system/wiki/maintenance icons (`commons-logo`, `wiki`, `ambox`, `flag_of`,
    /// `padlock`, `question_book`, `edit-clear`, `star_full`, `disambig`, `portal`, etc.).
    public static func isEligibleWikimediaLogoFileTitle(_ rawFileTitle: String) -> Bool {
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

        return wikimediaLogoNameCues.contains { cue in
            lower.contains(cue) || normalizedSpaces.contains(cue)
        }
    }

    /// Parses MediaWiki `action=query&prop=images&titles=...&redirects=1&format=json` payloads and returns
    /// eligible `File:` titles for transparent title logos.
    public static func parseWikimediaPageImagesFileTitles(data: Data) -> [String] {
        guard !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let query = root["query"] as? [String: Any]
        else {
            return []
        }

        var pages: [[String: Any]] = []
        if let pagesDict = query["pages"] as? [String: Any] {
            for value in pagesDict.values {
                if let page = value as? [String: Any] {
                    pages.append(page)
                }
            }
        } else if let pagesArray = query["pages"] as? [[String: Any]] {
            pages = pagesArray
        }

        var out: [String] = []
        var seen = Set<String>()
        for page in pages {
            guard let images = page["images"] as? [[String: Any]] else { continue }
            for entry in images {
                guard let title = entry["title"] as? String else { continue }
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isEligibleWikimediaLogoFileTitle(trimmed),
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
    public static func parseWikimediaCommonsSearchFileTitles(data: Data) -> [String] {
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
            guard isEligibleWikimediaLogoFileTitle(trimmed),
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
        expectsChineseScript: Bool = false
    ) -> [String] {
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(targetTitle)
        let normOrig = CuratedDiscoveryService.normalizeMatchKey(originalTitle ?? "")

        var scored: [(title: String, score: Int, index: Int)] = []
        var seen = Set<String>()

        for (idx, raw) in titles.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isEligibleWikimediaLogoFileTitle(trimmed),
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

    /// Builds ordered Bing transparent logo fallback query variants for Stage B retrieval.
    public static func buildBingFallbackQueries(
        cleanedTitle: String,
        year: String = "",
        originalTitle: String? = nil
    ) -> [String] {
        let trimmedTitle = cleanedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return [] }

        let trimmedYear = extractFourDigitYear(year)
        var queries: [String] = []
        if !trimmedYear.isEmpty {
            queries.append("\"\(trimmedTitle)\" \(trimmedYear) 透明 png logo -教育 -培训 -公司")
        } else {
            queries.append("\"\(trimmedTitle)\" 透明 png logo -教育 -培训 -公司")
        }
        queries.append("\"\(trimmedTitle)\" 剧名 logo 透明 png -水印 -素材")
        queries.append("\"\(trimmedTitle)\" clearlogo transparent png")

        if let rawOrig = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOrig.isEmpty
        {
            let normTitle = CuratedDiscoveryService.normalizeMatchKey(trimmedTitle)
            let normOrig = CuratedDiscoveryService.normalizeMatchKey(rawOrig)
            if normOrig != normTitle {
                queries.append("\"\(rawOrig)\" clearlogo png")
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

    /// Stage A — Tier 2A: TMDB `/3/{movie|tv}/{id}/images` `logos[]` (with built-in read-only fallback
    /// and keyless mirror support). Downloads crisp `original` ClearLogos (TMDB's official `logo_sizes`
    /// has no `w1280` bucket) with automatic `w500` fallback whenever `original` returns 400/404/empty
    /// or exceeds `maxDownloadBytes`. Explicit language tags are authoritative (`TransparentLogoValidator`
    /// with 1280px hardware ImageIO downsampling + `LogoScriptVerifier`); untagged `iso_639_1 == null`
    /// logos 100% MUST pass `LogoTitleContentVerifier`.
    private func resolveFromTmdb(
        cleanedTitle: String,
        year: String,
        videoArea: String,
        videoTag: String,
        apiKey: String,
        originalTitleBox: OriginalTitleBox? = nil,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let coordinator = TmdbNetworkCoordinator.shared
        guard coordinator.canAttemptApi(),
              coordinator.isImageLikelyReachable()
        else {
            return nil
        }

        guard let imagesRoot = await coordinator.fetchSharedImagesJson(
            title: cleanedTitle,
            year: year.isEmpty ? nil : year,
            apiKey: apiKey,
            session: session
        ), !Task.isCancelled else {
            return nil
        }

        let tmdbOrigLang = imagesRoot["_marco_original_language"] as? String
        let tmdbOriginCountries = (imagesRoot["_marco_origin_country"] as? [String]) ?? []
        let tmdbOrigTitle: String? = {
            let raw = (imagesRoot["_marco_original_title"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.isEmpty ? nil : raw
        }()
        originalTitleBox?.recordIfEmpty(tmdbOrigTitle)

        guard coordinator.isImageLikelyReachable() else {
            return nil
        }

        let expectsZh = Self.expectsChineseScript(
            title: cleanedTitle,
            area: videoArea,
            tag: videoTag,
            tmdbOriginalLanguage: tmdbOrigLang,
            tmdbOriginCountries: tmdbOriginCountries
        )

        let logos = (imagesRoot["logos"] as? [[String: Any]]) ?? []
        var nullLangPaths = Set<String>()
        for entry in logos {
            guard let rawPath = entry["file_path"] as? String else { continue }
            let trimmedPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else { continue }
            let rawLang: String
            if let langStr = entry["iso_639_1"] as? String {
                let cleaned = langStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                rawLang = (cleaned == "null" || cleaned == "xx") ? "" : cleaned
            } else {
                rawLang = ""
            }
            if rawLang.isEmpty {
                nullLangPaths.insert(trimmedPath)
            }
        }

        let paths = Self.rankTmdbLogoFilePaths(from: logos, expectsChineseScript: expectsZh)
        for path in paths.prefix(5) {
            if Task.isCancelled { return nil }
            let cdnPath = Self.rewriteTmdbLogoPathForCdn(path)
            guard !cdnPath.isEmpty else { continue }

            let rawOriginalUrl = "https://image.tmdb.org/t/p/original\(cdnPath)"
            let effectiveOriginalUrl = coordinator.normalizeTmdbImageUrl(rawOriginalUrl, preferredSize: .heroOriginal)

            var fetchedData: Data?
            var effectiveUrl = effectiveOriginalUrl

            if let (dataOrig, respOrig) = await coordinator.fetchImageData(
                rawUrl: rawOriginalUrl,
                preferredSize: .heroOriginal,
                session: session
            ),
               !Task.isCancelled,
               let httpOrig = respOrig as? HTTPURLResponse,
               (200...299).contains(httpOrig.statusCode),
               !dataOrig.isEmpty,
               dataOrig.count <= Self.maxDownloadBytes
            {
                fetchedData = dataOrig
                effectiveUrl = effectiveOriginalUrl
            } else if !Task.isCancelled, coordinator.isImageLikelyReachable() {
                let rawW500Url = "https://image.tmdb.org/t/p/w500\(cdnPath)"
                let effectiveW500Url = coordinator.normalizeTmdbImageUrl(rawW500Url, preferredSize: .card)
                if let (data500, resp500) = await coordinator.fetchImageData(
                    rawUrl: rawW500Url,
                    preferredSize: .card,
                    session: session
                ),
                   !Task.isCancelled,
                   let http500 = resp500 as? HTTPURLResponse,
                   (200...299).contains(http500.statusCode),
                   !data500.isEmpty,
                   data500.count <= Self.maxDownloadBytes
                {
                    fetchedData = data500
                    effectiveUrl = effectiveW500Url
                }
            }

            guard let data = fetchedData, !Task.isCancelled else {
                if !coordinator.isImageLikelyReachable() {
                    return nil
                }
                continue
            }

            let isUntaggedNullLang = nullLangPaths.contains(path)
            let targetTitleForOcr = cleanedTitle
            let originalTitleForOcr = tmdbOrigTitle
            let trimmed = await self.runLogoValidationOffPool { () -> (data: Data, width: Int, height: Int)? in
                guard let valid = TransparentLogoValidator.validateTrimAndEncodePngWithSize(
                    imageData: data,
                    strict: false
                ) else {
                    return nil
                }
                if expectsZh {
                    let outcome = LogoScriptVerifier.verify(
                        imageData: valid.data,
                        expectsChineseScript: true
                    )
                    guard outcome.accepted else { return nil }
                }
                if isUntaggedNullLang {
                    let titleOutcome = LogoTitleContentVerifier.verify(
                        imageData: valid.data,
                        targetTitle: targetTitleForOcr,
                        originalTitle: originalTitleForOcr
                    )
                    guard titleOutcome.accepted else { return nil }
                }
                return valid
            }
            if let trimmed = trimmed {
                return StylizedLogoResolved(
                    imageData: trimmed.data,
                    sourceUrl: effectiveUrl,
                    tier: 2,
                    pixelWidth: trimmed.width,
                    pixelHeight: trimmed.height
                )
            }
        }
        return nil
    }

    private static let wikimediaHardTimeoutSeconds: TimeInterval = 2.5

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
        year: String = "",
        expectsChineseScript: Bool,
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

        if let zhUrl = Self.makeWikimediaApiUrl(
            host: Self.zhWikipediaHost,
            queryItems: [
                URLQueryItem(name: "action", value: "query"),
                URLQueryItem(name: "prop", value: "images"),
                URLQueryItem(name: "imlimit", value: "30"),
                URLQueryItem(name: "titles", value: effectiveTitle),
                URLQueryItem(name: "redirects", value: "1"),
                URLQueryItem(name: "format", value: "json"),
            ]
        ) {
            discoveryRequests.append((Self.zhWikipediaHost, false, zhUrl))
        }

        let enQueryTitle: String? = {
            if let orig = cleanedOriginal, orig.lowercased() != effectiveTitle.lowercased() {
                return orig
            }
            return expectsChineseScript ? nil : effectiveTitle
        }()
        if let enTitle = enQueryTitle,
           let enUrl = Self.makeWikimediaApiUrl(
               host: Self.enWikipediaHost,
               queryItems: [
                   URLQueryItem(name: "action", value: "query"),
                   URLQueryItem(name: "prop", value: "images"),
                   URLQueryItem(name: "imlimit", value: "30"),
                   URLQueryItem(name: "titles", value: enTitle),
                   URLQueryItem(name: "redirects", value: "1"),
                   URLQueryItem(name: "format", value: "json"),
               ]
           )
        {
            discoveryRequests.append((Self.enWikipediaHost, false, enUrl))
        }

        if let commonsUrl = Self.makeWikimediaApiUrl(
            host: Self.wikimediaCommonsHost,
            queryItems: [
                URLQueryItem(name: "action", value: "query"),
                URLQueryItem(name: "list", value: "search"),
                URLQueryItem(name: "srnamespace", value: "6"),
                URLQueryItem(name: "srlimit", value: "12"),
                URLQueryItem(name: "srsearch", value: "\"\(effectiveTitle)\" logo"),
                URLQueryItem(name: "format", value: "json"),
            ]
        ) {
            discoveryRequests.append((Self.wikimediaCommonsHost, true, commonsUrl))
        }

        if let orig = cleanedOriginal,
           !expectsChineseScript,
           orig.lowercased() != effectiveTitle.lowercased(),
           let commonsOrigUrl = Self.makeWikimediaApiUrl(
               host: Self.wikimediaCommonsHost,
               queryItems: [
                   URLQueryItem(name: "action", value: "query"),
                   URLQueryItem(name: "list", value: "search"),
                   URLQueryItem(name: "srnamespace", value: "6"),
                   URLQueryItem(name: "srlimit", value: "12"),
                   URLQueryItem(name: "srsearch", value: "\"\(orig)\" logo"),
                   URLQueryItem(name: "format", value: "json"),
               ]
           )
        {
            discoveryRequests.append((Self.wikimediaCommonsHost, true, commonsOrigUrl))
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
                                    ? Self.parseWikimediaCommonsSearchFileTitles(data: data)
                                    : Self.parseWikimediaPageImagesFileTitles(data: data)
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
                expectsChineseScript: expectsChineseScript
            ).filter { globalSeenFileTitles.insert($0.lowercased()).inserted }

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
        var candidates = Self.parseBingTransparentLogoCandidates(html: html, targetTitle: targetTitle)
        if candidates.isEmpty,
           let orig = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !orig.isEmpty
        {
            candidates = Self.parseBingTransparentLogoCandidates(html: html, targetTitle: orig)
        }
        return (true, candidates)
    }

    /// Stage B — Controlled Fallback: `cn.bing.com` transparent wide-format PNG retrieval with
    /// automatic cookie warmup retry and expanded fallback queries.
    /// Executed ONLY when Stage A returns `nil`. 100% of candidates MUST pass `strict: true`
    /// transparency/aspect validation AND `LogoTitleContentVerifier.verify(...)` OCR title matching.
    private func resolveFromBing(
        cleanedTitle: String,
        year: String,
        originalTitle: String? = nil,
        expectsChineseScript: Bool,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }
        let queries = Self.buildBingFallbackQueries(
            cleanedTitle: cleanedTitle,
            year: year,
            originalTitle: originalTitle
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

    /// Stage A — Tier 2B: Bilibili PGC Official Explicit Logo ONLY (`media_bangumi` + `media_ft` +
    /// `/pgc/view/web/season`). Strictly extracts explicit official logo fields (`title_logo`,
    /// `horizontal_logo`, `logo`, `title_img`, `word_logo`) and never uses cover/poster/badge/`images`.
    private func resolveFromBilibiliOfficialLogo(
        cleanedTitle: String,
        year: String,
        expectsChineseScript: Bool,
        session: URLSession
    ) async -> StylizedLogoResolved? {
        if Task.isCancelled { return nil }

        let encQuery = Self.encodeQueryParam(cleanedTitle)

        let batches: [DomesticLogoProbeBatch] = await withTaskGroup(of: DomesticLogoProbeBatch.self) { group in
            for searchType in ["media_bangumi", "media_ft"] {
                group.addTask {
                    await Self.probeBilibiliSearchLogos(
                        searchType: searchType,
                        encodedQuery: encQuery,
                        targetTitle: cleanedTitle,
                        year: year,
                        session: session
                    )
                }
            }

            var collected: [DomesticLogoProbeBatch] = []
            for await batch in group {
                collected.append(batch)
            }
            return collected
        }

        if Task.isCancelled { return nil }

        var candidateUrls: [String] = []
        var seenUrls = Set<String>()
        var topSeasonId: String?

        for batch in batches {
            for url in batch.urls where seenUrls.insert(url).inserted {
                candidateUrls.append(url)
            }
            if topSeasonId == nil, let sid = batch.bilibiliSeasonId, !sid.isEmpty {
                topSeasonId = sid
            }
        }

        // If Bilibili search matched a season but omitted inline explicit logo URLs, inspect PGC season detail once.
        if candidateUrls.isEmpty, let seasonId = topSeasonId, !Task.isCancelled {
            let seasonLogos = await Self.probeBilibiliSeasonLogos(seasonId: seasonId, session: session)
            for url in seasonLogos where seenUrls.insert(url).inserted {
                candidateUrls.append(url)
            }
        }

        if Task.isCancelled { return nil }
        let topCandidates = Array(candidateUrls.prefix(Self.maxBilibiliCandidatesToProbe))
        guard !topCandidates.isEmpty else { return nil }

        return await withTaskGroup(of: StylizedTitleLogoResult?.self) { group in
            for candidateUrl in topCandidates {
                let candidateHeaders = Self.bilibiliCandidateHeaders(for: candidateUrl)
                group.addTask { [self] in
                    await self.fetchAndValidateCandidate(
                        rawUrl: candidateUrl,
                        headers: candidateHeaders,
                        tier: 2,
                        strict: true,
                        expectsChineseScript: expectsChineseScript,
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
        session: URLSession
    ) async -> DomesticLogoProbeBatch {
        if Task.isCancelled { return DomesticLogoProbeBatch(urls: [], bilibiliSeasonId: nil) }
        guard let url = URL(
            string: "https://api.bilibili.com/x/web-interface/search/type?search_type=\(searchType)&keyword=\(encodedQuery)"
        ) else {
            return DomesticLogoProbeBatch(urls: [], bilibiliSeasonId: nil)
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
            return DomesticLogoProbeBatch(urls: [], bilibiliSeasonId: nil)
        }
        return parseBilibiliSearchLogoBatch(data: data, targetTitle: targetTitle, year: year)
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
        year: String
    ) -> DomesticLogoProbeBatch {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dataMap = decoded["data"] as? [String: Any],
              let list = dataMap["result"] as? [[String: Any]]
        else {
            return DomesticLogoProbeBatch(urls: [], bilibiliSeasonId: nil)
        }

        let targetYearInt = Int(year)
        var scoredItems: [(item: [String: Any], score: Int, seasonId: String?)] = []

        for item in list.prefix(8) {
            let rawTitle = stripHtmlTags(stringVal(item["title"]))
            let rawOrgTitle = stripHtmlTags(stringVal(item["org_title"]))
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

            let sidRaw = stringVal(item["season_id"])
            let seasonId = sidRaw.isEmpty ? nil : sidRaw
            scoredItems.append((item, titleScore + yearBonus, seasonId))
        }

        let ordered = scoredItems.sorted { $0.score > $1.score }
        var urls: [String] = []
        var seen = Set<String>()
        for entry in ordered.prefix(3) {
            let extracted = extractBilibiliExplicitLogoUrls(from: entry.item)
            for u in extracted where seen.insert(u).inserted {
                urls.append(u)
            }
        }
        return DomesticLogoProbeBatch(urls: urls, bilibiliSeasonId: ordered.first?.seasonId)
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

        guard let comps = URLComponents(string: normalized),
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

        return normalized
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

    private let visionValidationQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.clearlogo.vision",
        qos: .utility
    )

    private func runLogoValidationOffPool<T: Sendable>(
        _ work: @escaping @Sendable () -> T?
    ) async -> T? {
        if Task.isCancelled { return nil }
        let flag = VisionCancelFlag()
        let queue = visionValidationQueue
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
                queue.async {
                    if flag.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: work())
                }
            }
        } onCancel: {
            flag.cancel()
        }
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
        let trimmed = await self.runLogoValidationOffPool { () -> (data: Data, width: Int, height: Int)? in
            guard let valid = TransparentLogoValidator.validateTrimAndEncodePngWithSize(
                imageData: data,
                strict: strict
            ) else {
                return nil
            }
            if expectsChineseScript {
                let outcome = LogoScriptVerifier.verify(
                    imageData: valid.data,
                    expectsChineseScript: true
                )
                guard outcome.accepted else { return nil }
            }
            if requireTitleContentMatch {
                let titleOutcome = LogoTitleContentVerifier.verify(
                    imageData: valid.data,
                    targetTitle: targetTitle,
                    originalTitle: originalTitle
                )
                guard titleOutcome.accepted else { return nil }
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

        let titleKey = cleaned.isEmpty ? "" : "title|\(cleaned)|\(effectiveYear)"
        let yearlessKey = cleaned.isEmpty ? "" : "title|\(cleaned)|"
        let primaryKey: String
        if !direct.isEmpty {
            primaryKey = "direct|\(direct)|\(cleaned)|\(effectiveYear)"
        } else {
            primaryKey = titleKey
        }
        return CacheKeySet(
            primaryKey: primaryKey,
            titleKey: titleKey,
            yearlessKey: yearlessKey,
            effectiveYear: effectiveYear,
            hasDirectUrl: !direct.isEmpty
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
