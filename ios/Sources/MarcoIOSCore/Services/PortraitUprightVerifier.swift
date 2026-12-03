// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — UIKit-Free Vision Portrait Orientation Verifier & CoreGraphics Upright Rotator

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

/// Orientation classification returned by `PortraitUprightVerifier`.
public enum PortraitOrientationDecision: Equatable, Sendable {
    /// Image has no significant sideways face (upright, landscape/scenic, or Vision unavailable).
    case upright
    /// Primary detected face is rolled ~90° sideways and requires `degreesToRotateClockwise`
    /// (`90` for 90° CW or `270` for 90° CCW) to stand upright.
    case sideways(
        degreesToRotateClockwise: Int,
        detectedRollDegrees: Double,
        faceAreaRatio: Double
    )
}

/// Diagnostic result produced by `PortraitUprightVerifier`.
public struct PortraitUprightVerificationResult: Equatable, Sendable {
    public let decision: PortraitOrientationDecision
    public let detectedFaceCount: Int
    public let primaryFaceAreaRatio: Double
    public let primaryFaceRollDegrees: Double?

    public var isSideways: Bool {
        if case .sideways = decision {
            return true
        }
        return false
    }

    public init(
        decision: PortraitOrientationDecision = .upright,
        detectedFaceCount: Int = 0,
        primaryFaceAreaRatio: Double = 0.0,
        primaryFaceRollDegrees: Double? = nil
    ) {
        self.decision = decision
        self.detectedFaceCount = detectedFaceCount
        self.primaryFaceAreaRatio = primaryFaceAreaRatio
        self.primaryFaceRollDegrees = primaryFaceRollDegrees
    }
}

/// Pure `Foundation` + `CoreGraphics` + `ImageIO` + `Vision` portrait uprightness verifier.
///
/// Detects posters whose decoded pixels are rotated ~90° sideways (e.g. EXIF-stripped scans or
/// sideways promotional shots) using `VNDetectFaceRectanglesRequest` on a 256px thumbnail.
///
/// Sign convention (`VNFaceObservation.roll` in Apple Vision, radians in `[-π, π]`):
/// - Positive roll (e.g. `+90°` / `+π/2`): head is tilted counter-clockwise in Vision's bottom-left
///   coordinate space (forehead pointing left, chin pointing right). Restoring upright requires
///   rotating **90° clockwise** (`degreesToRotateClockwise = 90`).
/// - Negative roll (e.g. `-90°` / `-π/2`): head is tilted clockwise (forehead pointing right, chin
///   pointing left). Restoring upright requires rotating **90° counter-clockwise**
///   (`degreesToRotateClockwise = 270`).
///
/// Fails open to `.upright` whenever no significant face is present, Vision is unavailable, or
/// detection errors occur. Strictly UIKit-free so `MarcoIOSCore` tests compile on macOS and iOS.
public enum PortraitUprightVerifier {
    public static let thumbnailMaxPixelSize: CGFloat = 256
    public static let minSignificantFaceAreaRatio: Double = 0.025
    public static let minSidewaysAbsRollDegrees: Double = 65.0
    public static let maxSidewaysAbsRollDegrees: Double = 115.0

    /// Normalizes an angle in degrees into the canonical half-open interval `(-180, 180]`.
    public static func normalizeRollDegrees(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0.0 }
        var normalized = degrees.truncatingRemainder(dividingBy: 360.0)
        if normalized <= -180.0 {
            normalized += 360.0
        } else if normalized > 180.0 {
            normalized -= 360.0
        }
        return normalized == 0.0 ? 0.0 : normalized
    }

    /// Pure deterministic orientation evaluator over detected face observations.
    ///
    /// - Filters faces with `areaRatio >= minSignificantFaceAreaRatio` (2.5% of image area).
    /// - Picks the primary face (largest `areaRatio`).
    /// - Normalizes its roll angle into `(-180, 180]`.
    /// - Classifies as `.sideways` when `abs(rollDeg)` lies in `[65°, 115°]`:
    ///   positive roll (`+65°...115°`, tilted CCW) -> `degreesToRotateClockwise = 90`;
    ///   negative roll (`-115°...-65°`, tilted CW) -> `degreesToRotateClockwise = 270`.
    public static func evaluateFaceObservations(
        _ faces: [(areaRatio: Double, rollDegrees: Double?)]
    ) -> PortraitUprightVerificationResult {
        let totalCount = faces.count
        let significantFaces = faces.filter { face in
            face.areaRatio.isFinite && face.areaRatio >= minSignificantFaceAreaRatio
        }
        guard let primary = significantFaces.max(by: { $0.areaRatio < $1.areaRatio }) else {
            return PortraitUprightVerificationResult(
                decision: .upright,
                detectedFaceCount: totalCount,
                primaryFaceAreaRatio: 0.0,
                primaryFaceRollDegrees: nil
            )
        }

        guard let rawRoll = primary.rollDegrees, rawRoll.isFinite else {
            return PortraitUprightVerificationResult(
                decision: .upright,
                detectedFaceCount: totalCount,
                primaryFaceAreaRatio: primary.areaRatio,
                primaryFaceRollDegrees: nil
            )
        }

        let normalizedRoll = normalizeRollDegrees(rawRoll)
        let absRoll = abs(normalizedRoll)
        if absRoll >= minSidewaysAbsRollDegrees && absRoll <= maxSidewaysAbsRollDegrees {
            // Positive roll = tilted CCW (left ear / forehead left) -> rotate 90° CW to stand upright.
            // Negative roll = tilted CW (right ear / forehead right) -> rotate 270° CW (90° CCW) to stand upright.
            let degreesCW = normalizedRoll > 0.0 ? 90 : 270
            return PortraitUprightVerificationResult(
                decision: .sideways(
                    degreesToRotateClockwise: degreesCW,
                    detectedRollDegrees: normalizedRoll,
                    faceAreaRatio: primary.areaRatio
                ),
                detectedFaceCount: totalCount,
                primaryFaceAreaRatio: primary.areaRatio,
                primaryFaceRollDegrees: normalizedRoll
            )
        }

        return PortraitUprightVerificationResult(
            decision: .upright,
            detectedFaceCount: totalCount,
            primaryFaceAreaRatio: primary.areaRatio,
            primaryFaceRollDegrees: normalizedRoll
        )
    }

    /// Decodes an EXIF-transformed 256px thumbnail from raw image bytes and evaluates portrait uprightness.
    public static func verify(imageData: Data) -> PortraitUprightVerificationResult {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        else {
            return PortraitUprightVerificationResult()
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return PortraitUprightVerificationResult()
        }
        return verify(cgImage: thumb)
        #else
        return PortraitUprightVerificationResult()
        #endif
    }

    #if canImport(CoreGraphics)
    /// Downscales `cgImage` to at most `thumbnailMaxPixelSize` (256px) and runs Vision face rectangle
    /// detection to determine whether the primary portrait subject is rotated ~90° sideways.
    public static func verify(cgImage: CGImage) -> PortraitUprightVerificationResult {
        guard cgImage.width > 0, cgImage.height > 0 else {
            return PortraitUprightVerificationResult()
        }
        #if canImport(Vision)
        let thumb = downscaleForVerificationIfNeeded(cgImage)
        let request = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        #endif
        let handler = VNImageRequestHandler(cgImage: thumb, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return PortraitUprightVerificationResult()
        }
        let observations: [VNFaceObservation] = request.results ?? []
        let faces: [(areaRatio: Double, rollDegrees: Double?)] = observations.map { obs in
            let area = Double(obs.boundingBox.width * obs.boundingBox.height)
            let rollDeg = obs.roll.map { $0.doubleValue * 180.0 / .pi }
            return (areaRatio: area, rollDegrees: rollDeg)
        }
        return evaluateFaceObservations(faces)
        #else
        return PortraitUprightVerificationResult()
        #endif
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

    private final class SendableCGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) {
            self.image = image
        }
    }

    private static let visionQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.portrait.vision",
        qos: .utility
    )

    /// Off-pool async wrapper for `verify(cgImage:)` that executes synchronous Vision ML inference
    /// on a dedicated serial `.utility` queue so Swift concurrency cooperative threads never stall.
    public static func verifyAsync(cgImage: CGImage) async -> PortraitUprightVerificationResult {
        if Task.isCancelled {
            return PortraitUprightVerificationResult()
        }
        let box = SendableCGImageBox(cgImage)
        let flag = VisionCancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<PortraitUprightVerificationResult, Never>) in
                visionQueue.async {
                    if flag.isCancelled {
                        continuation.resume(returning: PortraitUprightVerificationResult())
                        return
                    }
                    continuation.resume(returning: Self.verify(cgImage: box.image))
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    /// Renders a freshly rotated upright `CGImage` by a right-angle clockwise increment (`0`, `90`, `180`, `270`).
    ///
    /// - `90` (90° CW): swaps `(w, h) -> (h, w)`; maps original top-left `(0, h)` to new top-right `(h, w)`.
    /// - `180`: keeps `(w, h)`; maps original top-left `(0, h)` to new bottom-right `(w, 0)`.
    /// - `270` (90° CCW): swaps `(w, h) -> (h, w)`; maps original top-left `(0, h)` to new bottom-left `(0, 0)`.
    /// - Negative angles (e.g. `-90`) are normalized via `((clockwiseDegrees % 360) + 360) % 360`.
    public static func rotateCGImage(_ cgImage: CGImage, clockwiseDegrees: Int) -> CGImage? {
        let origWidth = cgImage.width
        let origHeight = cgImage.height
        guard origWidth > 0, origHeight > 0 else { return nil }

        let normalized = ((clockwiseDegrees % 360) + 360) % 360
        if normalized == 0 {
            return cgImage
        }

        let newWidth: Int
        let newHeight: Int
        switch normalized {
        case 90, 270:
            newWidth = origHeight
            newHeight = origWidth
        case 180:
            newWidth = origWidth
            newHeight = origHeight
        default:
            return nil
        }

        guard let ctx = makeOutputBitmapContext(
            width: newWidth,
            height: newHeight,
            preferredColorSpace: cgImage.colorSpace
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        switch normalized {
        case 90:
            // CGContext origin is bottom-left: (x, y) -> (y, origW - x)
            // Original top-left (0, origH) -> (origH, origW) = new top-right
            // Original bottom-left (0, 0) -> (0, origW) = new top-left
            ctx.translateBy(x: 0, y: CGFloat(origWidth))
            ctx.rotate(by: -.pi / 2.0)
        case 180:
            // (x, y) -> (origW - x, origH - y)
            ctx.translateBy(x: CGFloat(origWidth), y: CGFloat(origHeight))
            ctx.rotate(by: .pi)
        case 270:
            // CGContext origin is bottom-left: (x, y) -> (origH - y, x)
            // Original top-left (0, origH) -> (0, 0) = new bottom-left
            // Original top-right (origW, origH) -> (0, origW) = new top-left
            ctx.translateBy(x: CGFloat(origHeight), y: 0)
            ctx.rotate(by: .pi / 2.0)
        default:
            return nil
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: origWidth, height: origHeight))
        return ctx.makeImage()
    }

    /// Verifies `cgImage` and, if classified as `.sideways`, rotates its backing pixels upright.
    public static func verifyAndAutoCorrectPortraitCGImage(
        _ cgImage: CGImage
    ) -> (image: CGImage, result: PortraitUprightVerificationResult) {
        let result = verify(cgImage: cgImage)
        if case .sideways(let degreesCW, _, _) = result.decision,
           let rotated = rotateCGImage(cgImage, clockwiseDegrees: degreesCW)
        {
            return (rotated, result)
        }
        return (cgImage, result)
    }

    private static func downscaleForVerificationIfNeeded(_ cgImage: CGImage) -> CGImage {
        let maxDim = CGFloat(max(cgImage.width, cgImage.height))
        guard maxDim > thumbnailMaxPixelSize else {
            return cgImage
        }
        let scale = thumbnailMaxPixelSize / maxDim
        let targetWidth = max(1, Int(round(CGFloat(cgImage.width) * scale)))
        let targetHeight = max(1, Int(round(CGFloat(cgImage.height) * scale)))
        guard let ctx = makeOutputBitmapContext(
            width: targetWidth,
            height: targetHeight,
            preferredColorSpace: nil
        ) else {
            return cgImage
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage() ?? cgImage
    }

    private static func makeOutputBitmapContext(
        width: Int,
        height: Int,
        preferredColorSpace: CGColorSpace?
    ) -> CGContext? {
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        if let preferred = preferredColorSpace,
           preferred.model == .rgb,
           preferred.supportsOutput,
           let ctx = CGContext(
               data: nil,
               width: width,
               height: height,
               bitsPerComponent: 8,
               bytesPerRow: 0,
               space: preferred,
               bitmapInfo: bitmapInfo
           )
        {
            return ctx
        }
        let fallbackSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: fallbackSpace,
            bitmapInfo: bitmapInfo
        )
    }
    #endif
}
