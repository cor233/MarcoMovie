// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Cover-Art Cinema Backdrop Color Extraction, Full-Viewport Cinema Atmosphere & Scroll Fade

import UIKit

// MARK: - Dominant & Cinema Backdrop Color Extractor

public enum MarcoDominantColorExtractor {
    private static let fallbackCinemaBackdropColor = UIColor(
        hue: 0.60,
        saturation: 0.44,
        brightness: 0.20,
        alpha: 1.0
    )

    /// Shared raw hue-bucketed extraction from a 24x24 RGBA8 downsample, ignoring pure black and washed-out white.
    private static func extractRawDominantColor(from image: UIImage) -> UIColor? {
        guard let cgImage = image.cgImage else { return nil }
        let dimension = 24
        let bytesPerPixel = 4
        let bytesPerRow = dimension * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: dimension * dimension * bytesPerPixel)

        guard let context = CGContext(
            data: &pixels,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))

        let bucketCount = 18
        var bucketScore = [CGFloat](repeating: 0, count: bucketCount)
        var bucketR = [CGFloat](repeating: 0, count: bucketCount)
        var bucketG = [CGFloat](repeating: 0, count: bucketCount)
        var bucketB = [CGFloat](repeating: 0, count: bucketCount)

        var fallbackR: CGFloat = 0
        var fallbackG: CGFloat = 0
        var fallbackB: CGFloat = 0
        var fallbackWeight: CGFloat = 0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let a = CGFloat(pixels[idx + 3]) / 255.0
            if a < 0.5 { continue }

            // Un-premultiply safely.
            let r = min(CGFloat(pixels[idx]) / (255.0 * a), 1.0)
            let g = min(CGFloat(pixels[idx + 1]) / (255.0 * a), 1.0)
            let b = min(CGFloat(pixels[idx + 2]) / (255.0 * a), 1.0)

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let brightness = maxC
            let saturation = maxC > 0.0001 ? (delta / maxC) : 0

            // Ignore pure black and washed-out pure white pixels.
            if brightness < 0.10 { continue }
            if brightness > 0.94 && saturation < 0.12 { continue }

            let baseWeight = 0.25 + brightness * 0.75
            fallbackR += r * baseWeight
            fallbackG += g * baseWeight
            fallbackB += b * baseWeight
            fallbackWeight += baseWeight

            // Near-achromatic pixels contribute to fallback only, not chromatic hue buckets.
            if saturation < 0.14 { continue }

            var hue: CGFloat = 0
            if delta > 0.0001 {
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    hue = ((b - r) / delta) + 2.0
                } else {
                    hue = ((r - g) / delta) + 4.0
                }
                hue /= 6.0
                if hue < 0 { hue += 1.0 }
            }

            let bucketIndex = min(Int(hue * CGFloat(bucketCount)), bucketCount - 1)
            let midToneBonus = 1.0 - abs(brightness - 0.55)
            let weight = (0.35 + saturation * 1.15) * max(midToneBonus, 0.25)
            bucketScore[bucketIndex] += weight
            bucketR[bucketIndex] += r * weight
            bucketG[bucketIndex] += g * weight
            bucketB[bucketIndex] += b * weight
        }

        var bestBucket = -1
        var bestScore: CGFloat = 0
        for i in 0..<bucketCount where bucketScore[i] > bestScore {
            bestScore = bucketScore[i]
            bestBucket = i
        }

        if bestBucket >= 0 && bestScore > 0.001 {
            return UIColor(
                red: bucketR[bestBucket] / bestScore,
                green: bucketG[bestBucket] / bestScore,
                blue: bucketB[bestBucket] / bestScore,
                alpha: 1.0
            )
        } else if fallbackWeight > 0.001 {
            return UIColor(
                red: fallbackR / fallbackWeight,
                green: fallbackG / fallbackWeight,
                blue: fallbackB / fallbackWeight,
                alpha: 1.0
            )
        }
        return nil
    }

    /// Extracts a tasteful, low-saturation Apple Music / Apple TV+ ambient color from any `UIImage`.
    public static func extractDominantColor(from image: UIImage) -> UIColor? {
        guard let raw = extractRawDominantColor(from: image) else { return nil }
        return clampForAmbientWarmth(raw)
    }

    /// Extracts a deep, high-craft cinema backdrop color for full-viewport Hero & Detail atmosphere.
    /// Guarantees rich dark cinema tone (`brightness: 0.15...0.28`, `saturation: 0.32...0.76`)
    /// even when the system is in Light Mode — never washed-out or grayed with white.
    public static func extractCinemaBackdropColor(from image: UIImage) -> UIColor? {
        guard let raw = extractRawDominantColor(from: image) else { return nil }
        return clampForCinemaBackdrop(raw)
    }

    /// Clamps any color into the deep cinema backdrop palette (`brightness 0.15...0.28`, `saturation 0.32...0.76`).
    public static func clampForCinemaBackdrop(_ color: UIColor) -> UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else {
            return fallbackCinemaBackdropColor
        }
        // Monochrome artwork gets a subtle midnight-slate hue so it stays cinematic instead of flat gray.
        let effectiveHue: CGFloat = (s < 0.08) ? 0.60 : h
        let boostedSat = (s < 0.08) ? 0.34 : min(max(s * 0.92 + 0.08, 0.32), 0.76)
        let deepBrightness = min(max(0.15 + b * 0.15, 0.15), 0.28)
        return UIColor(hue: effectiveHue, saturation: boostedSat, brightness: deepBrightness, alpha: 1.0)
    }

    /// Clamps saturation and brightness into a serene, low-saturation Apple ambient range.
    public static func clampForAmbientWarmth(_ color: UIColor) -> UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else {
            return color
        }
        let clampedSaturation = min(max(s * 0.72, 0.16), 0.46)
        let clampedBrightness = min(max(b, 0.36), 0.70)
        return UIColor(hue: h, saturation: clampedSaturation, brightness: clampedBrightness, alpha: 1.0)
    }

    /// Derives a harmonious companion tint shifted slightly in hue for organic multi-blob mesh depth.
    public static func companionTint(for primary: UIColor) -> UIColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        guard primary.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else {
            return primary
        }
        let shiftedHue = (h + 0.075).truncatingRemainder(dividingBy: 1.0)
        let shiftedSat = min(max(s * 0.85, 0.14), 0.42)
        let shiftedBright = min(max(b * 0.90, 0.30), 0.64)
        return UIColor(hue: shiftedHue, saturation: shiftedSat, brightness: shiftedBright, alpha: 1.0)
    }
}

// MARK: - Ambient Glow & Full-Viewport Cinema Atmosphere View

/// Renders either:
/// 1. **Full-Viewport Cinema Backdrop Mode** (Home & Video Detail): fills 100% of the screen (`y = 0...bounds.height`)
///    with a deep poster-derived cinema tone (`brightness 0.15...0.28, saturation 0.32...0.76`) when stationary at top,
///    and smoothly fades its opacity to `0.0` via `smoothstep((scrollOffset - 16) / fadeSpan)` as the user scrolls down,
///    revealing the native Light (`#F2F2F7`) or Dark (`#000000`) theme canvas with zero seams or black bands.
/// 2. **Studio Radial Backdrop Mode** (3D Helix Gallery): deep dark cinema base with full-bleed center-card radial glow.
/// 3. **Classic Ambient Radial Mesh Mode**: soft dual-blob radial top aura for curated/secondary views.
public final class AmbientGlowView: UIView {
    private static let defaultCinemaTint = UIColor(hue: 0.60, saturation: 0.46, brightness: 0.21, alpha: 1.0)
    private static let defaultAmbientTint = UIColor(red: 0.24, green: 0.31, blue: 0.44, alpha: 1.0)

    public enum BackdropMode: Equatable {
        case radialMesh
        case fullScreenCinemaBackdrop
        case studioRadialCinema
    }

    /// Confirms this view renders a continuous Layer-0 atmospheric wash with zero bottom dissolve seam layer.
    public var hasBottomDissolveSeamLayer: Bool { false }

    public private(set) var mode: BackdropMode = .radialMesh
    public private(set) var cinemaFadeSpan: CGFloat = 280.0
    public private(set) var currentBackdropFadeProgress: CGFloat = 0.0

    private let cinemaBackdropContainer = CALayer()
    private let cinemaVerticalLayer = CAGradientLayer()
    private let cinemaBloomLayer = CAGradientLayer()

    private let primaryBlobLayer = CAGradientLayer()
    private let secondaryBlobLayer = CAGradientLayer()
    private let canvasFadeLayer = CAGradientLayer()

    private var currentPrimaryColor: UIColor = AmbientGlowView.defaultAmbientTint
    private var currentCinemaColor: UIColor = AmbientGlowView.defaultCinemaTint
    private var extractionGeneration: UInt64 = 0
    private var rexBaseHeroHeight: CGFloat = 0
    private var lastScrollOffsetY: CGFloat = 0

    /// Optional multiplier (`0.0...1.5`) for pages wanting an even subtler radial mesh wash.
    public var intensityMultiplier: CGFloat = 1.0 {
        didSet {
            if abs(oldValue - intensityMultiplier) > 0.001 {
                applyGradientColors(animated: false)
            }
        }
    }

    /// Backwards-compatible Hero bottom anchor accessor.
    public var heroBottomAnchorY: CGFloat {
        get {
            guard rexBaseHeroHeight > 0 else { return 0 }
            return max(0, rexBaseHeroHeight - max(0, lastScrollOffsetY))
        }
        set {
            if newValue <= 0 {
                configureRexAtmosphere(heroHeight: 0, animated: false)
            } else if rexBaseHeroHeight > 0 {
                updateRexScrollOffset(max(0, rexBaseHeroHeight - newValue))
            } else {
                configureRexAtmosphere(heroHeight: newValue, animated: false)
            }
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true

        // Full-viewport cinema backdrop group (opacity smoothly driven 1.0 -> 0.0 on vertical scroll)
        cinemaBackdropContainer.isHidden = true
        cinemaBackdropContainer.opacity = 1.0

        cinemaVerticalLayer.type = .axial
        cinemaVerticalLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        cinemaVerticalLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        cinemaVerticalLayer.locations = [0.0, 0.42, 0.78, 1.0]

        cinemaBloomLayer.type = .radial
        cinemaBloomLayer.startPoint = CGPoint(x: 0.5, y: 0.24)
        cinemaBloomLayer.endPoint = CGPoint(x: 1.12, y: 0.96)
        cinemaBloomLayer.locations = [0.0, 0.52, 1.0]

        cinemaBackdropContainer.addSublayer(cinemaVerticalLayer)
        cinemaBackdropContainer.addSublayer(cinemaBloomLayer)

        // Classic ambient mesh layers
        primaryBlobLayer.type = .radial
        primaryBlobLayer.startPoint = CGPoint(x: 0.28, y: 0.08)
        primaryBlobLayer.endPoint = CGPoint(x: 1.05, y: 0.92)
        primaryBlobLayer.locations = [0.0, 0.48, 1.0]

        secondaryBlobLayer.type = .radial
        secondaryBlobLayer.startPoint = CGPoint(x: 0.82, y: 0.14)
        secondaryBlobLayer.endPoint = CGPoint(x: 0.08, y: 0.96)
        secondaryBlobLayer.locations = [0.0, 0.52, 1.0]

        canvasFadeLayer.type = .axial
        canvasFadeLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        canvasFadeLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        canvasFadeLayer.locations = [0.0, 0.58, 1.0]

        layer.addSublayer(cinemaBackdropContainer)
        layer.addSublayer(primaryBlobLayer)
        layer.addSublayer(secondaryBlobLayer)
        layer.addSublayer(canvasFadeLayer)

        applyGradientColors(animated: false)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cinemaBackdropContainer.frame = bounds
        cinemaVerticalLayer.frame = bounds
        cinemaBloomLayer.frame = bounds
        primaryBlobLayer.frame = bounds
        secondaryBlobLayer.frame = bounds
        canvasFadeLayer.frame = bounds
        CATransaction.commit()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyGradientColors(animated: false)
        }
    }

    // MARK: - Math Helpers

    public static func smoothstep(_ t: CGFloat) -> CGFloat {
        let clamped = min(max(t, 0.0), 1.0)
        return clamped * clamped * (3.0 - 2.0 * clamped)
    }

    public static func computeFadeProgress(scrollOffset: CGFloat, fadeSpan: CGFloat) -> CGFloat {
        guard scrollOffset > 16.0 else { return 0.0 }
        let span = max(fadeSpan, 1.0)
        let normalized = min(max((scrollOffset - 16.0) / span, 0.0), 1.0)
        return smoothstep(normalized)
    }

    // MARK: - Full-Screen Cinema Backdrop Mode (Home & Video Detail)

    /// Activates full-viewport cinema backdrop mode covering `y = 0...bounds.height` when stationary at top,
    /// and smoothly fading to transparent as `scrollOffset` increases across `fadeSpan` (iPhone ~280pt, iPad ~340pt).
    public func configureFullScreenCinemaBackdrop(fadeSpan: CGFloat, animated: Bool = false) {
        cinemaFadeSpan = max(120.0, fadeSpan)
        mode = .fullScreenCinemaBackdrop
        applyCinemaScrollFade(offsetY: lastScrollOffsetY)
        applyGradientColors(animated: animated)
    }

    /// Activates full-bleed radial dark cinema backdrop mode (used by Studio 3D Helix Gallery).
    public func configureStudioRadialBackdrop(animated: Bool = false) {
        mode = .studioRadialCinema
        currentBackdropFadeProgress = 0.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cinemaBackdropContainer.opacity = 1.0
        CATransaction.commit()
        applyGradientColors(animated: animated)
    }

    /// Updates full-screen cinema backdrop fade opacity at 120Hz with zero allocations.
    /// Returns the new `fadeProgress` (`0.0` at top -> `1.0` fully faded into system theme canvas).
    @discardableResult
    public func updateCinemaBackdropScrollOffset(_ offsetY: CGFloat) -> CGFloat {
        lastScrollOffsetY = offsetY
        guard mode == .fullScreenCinemaBackdrop else {
            return currentBackdropFadeProgress
        }
        return applyCinemaScrollFade(offsetY: offsetY)
    }

    @discardableResult
    private func applyCinemaScrollFade(offsetY: CGFloat) -> CGFloat {
        let progress = Self.computeFadeProgress(scrollOffset: offsetY, fadeSpan: cinemaFadeSpan)
        currentBackdropFadeProgress = progress
        let targetOpacity = Float(max(0.0, min(1.0, 1.0 - progress)))
        if abs(cinemaBackdropContainer.opacity - targetOpacity) > 0.001 || cinemaBackdropContainer.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cinemaBackdropContainer.opacity = targetOpacity
            cinemaBackdropContainer.isHidden = false
            CATransaction.commit()
        }
        return progress
    }

    /// Backwards-compatible Layer-0 Rex entry point: enables Full-Viewport Cinema Backdrop when `heroHeight > 0`.
    public func configureRexAtmosphere(heroHeight: CGFloat, animated: Bool = false) {
        let clamped = max(0, heroHeight)
        rexBaseHeroHeight = clamped
        if clamped <= 0 {
            mode = .radialMesh
            currentBackdropFadeProgress = 0.0
            lastScrollOffsetY = 0
            applyGradientColors(animated: animated)
            return
        }
        let defaultSpan: CGFloat = (UIDevice.current.userInterfaceIdiom == .pad) ? 340.0 : 280.0
        configureFullScreenCinemaBackdrop(fadeSpan: defaultSpan, animated: animated)
    }

    /// Backwards-compatible scroll offset updater forwarding directly to `updateCinemaBackdropScrollOffset(_:)`.
    public func updateRexScrollOffset(_ offsetY: CGFloat) {
        _ = updateCinemaBackdropScrollOffset(offsetY)
    }

    // MARK: - Color Updates

    /// Sets the dominant/cinema color directly and cross-fades smoothly.
    public func setDominantColor(_ color: UIColor?, animated: Bool = true) {
        extractionGeneration &+= 1
        currentPrimaryColor = color.map(MarcoDominantColorExtractor.clampForAmbientWarmth) ?? Self.defaultAmbientTint
        currentCinemaColor = color.map(MarcoDominantColorExtractor.clampForCinemaBackdrop) ?? Self.defaultCinemaTint
        applyGradientColors(animated: animated)
    }

    /// Linearly blends between two slide colors during live horizontal Hero carousel swipes or 3D Helix scrolling.
    public func setBlendedColor(from: UIColor, to: UIColor, progress: CGFloat) {
        extractionGeneration &+= 1
        let t = min(max(progress, 0.0), 1.0)
        if mode == .fullScreenCinemaBackdrop || mode == .studioRadialCinema {
            let c1 = MarcoDominantColorExtractor.clampForCinemaBackdrop(from)
            let c2 = MarcoDominantColorExtractor.clampForCinemaBackdrop(to)
            currentCinemaColor = Self.interpolateColor(from: c1, to: c2, progress: t)
            currentPrimaryColor = MarcoDominantColorExtractor.clampForAmbientWarmth(currentCinemaColor)
        } else {
            let blended = Self.interpolateColor(from: from, to: to, progress: t)
            currentPrimaryColor = MarcoDominantColorExtractor.clampForAmbientWarmth(blended)
            currentCinemaColor = MarcoDominantColorExtractor.clampForCinemaBackdrop(blended)
        }
        applyGradientColors(animated: false)
    }

    /// Extracts dominant & deep cinema tones off the main thread from cover artwork and cross-fades smoothly.
    public func updateFromImage(_ image: UIImage?, animated: Bool = true) {
        extractionGeneration &+= 1
        let expectedGen = extractionGeneration
        guard let image = image else {
            currentPrimaryColor = Self.defaultAmbientTint
            currentCinemaColor = Self.defaultCinemaTint
            applyGradientColors(animated: animated)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ambient = MarcoDominantColorExtractor.extractDominantColor(from: image)
            let cinema = MarcoDominantColorExtractor.extractCinemaBackdropColor(from: image)
            DispatchQueue.main.async {
                guard let self = self, self.extractionGeneration == expectedGen else { return }
                self.currentPrimaryColor = ambient ?? Self.defaultAmbientTint
                self.currentCinemaColor = cinema ?? Self.defaultCinemaTint
                self.applyGradientColors(animated: animated)
            }
        }
    }

    /// Resets back to the calm default cinema slate tone.
    public func resetToDefault(animated: Bool = true) {
        setDominantColor(nil, animated: animated)
    }

    /// Returns the effective top-surface backdrop color accounting for full-screen cinema backdrop fade progress.
    /// At top stationary state (`fadeProgress == 0`), returns the deep cinema color (so ink stays crisp white even in Light Mode).
    /// As user scrolls down (`fadeProgress -> 1`), blends smoothly into `MarcoColors.canvasBackground`.
    public var currentAtmosphericEdgeColor: UIColor {
        let canvas = MarcoColors.canvasBackground.resolvedColor(with: traitCollection)
        switch mode {
        case .fullScreenCinemaBackdrop:
            return Self.interpolateColor(
                from: currentCinemaColor,
                to: canvas,
                progress: currentBackdropFadeProgress
            )
        case .studioRadialCinema:
            return currentCinemaColor
        case .radialMesh:
            let isDark = traitCollection.userInterfaceStyle == .dark
            let multiplier = min(max(intensityMultiplier, 0.0), 1.5)
            let blendWeight = min(max((isDark ? 0.56 : 0.34) * multiplier, 0.0), 0.85)
            return Self.interpolateColor(from: canvas, to: currentPrimaryColor, progress: blendWeight)
        }
    }

    /// Deep cinema backdrop tone without scroll fade applied (ideal for matching poster bottom edge glow).
    public var activeCinemaBackdropColor: UIColor {
        currentCinemaColor
    }

    /// WCAG relative luminance ink-polarity helper (`true` -> crisp white ink; `false` -> dark ink).
    public static func shouldUseLightForeground(over color: UIColor) -> Bool {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if color.getWhite(&white, alpha: &a) {
                r = white
                g = white
                b = white
            }
        }
        func linearize(_ c: CGFloat) -> CGFloat {
            let clamped = min(max(c, 0), 1)
            return clamped <= 0.03928 ? (clamped / 12.92) : pow((clamped + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
        return luminance < 0.42
    }

    public static func interpolateColor(from: UIColor, to: UIColor, progress: CGFloat) -> UIColor {
        let t = min(max(progress, 0.0), 1.0)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        if !from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1) {
            var w: CGFloat = 0
            if from.getWhite(&w, alpha: &a1) { r1 = w; g1 = w; b1 = w }
        }
        if !to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) {
            var w: CGFloat = 0
            if to.getWhite(&w, alpha: &a2) { r2 = w; g2 = w; b2 = w }
        }
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    // MARK: - Gradient Rendering

    private func applyGradientColors(animated: Bool) {
        switch mode {
        case .fullScreenCinemaBackdrop:
            applyFullScreenCinemaColors(animated: animated)
        case .studioRadialCinema:
            applyStudioRadialColors(animated: animated)
        case .radialMesh:
            applyClassicRadialMeshColors(animated: animated)
        }
    }

    private func applyFullScreenCinemaColors(animated: Bool) {
        let base = currentCinemaColor
        var h: CGFloat = 0.60, s: CGFloat = 0.45, b: CGFloat = 0.21, a: CGFloat = 1.0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        // Pure deep cinema wash from y = 0 straight down to y = bounds.height (zero white dilution).
        let topTone = UIColor(hue: h, saturation: min(s * 1.04, 0.78), brightness: min(b * 1.06, 0.30), alpha: 1.0)
        let midTone = UIColor(hue: h, saturation: s, brightness: b, alpha: 1.0)
        let lowerMidTone = UIColor(hue: h, saturation: max(s * 0.94, 0.28), brightness: max(b * 0.86, 0.13), alpha: 1.0)
        let bottomTone = UIColor(hue: h, saturation: max(s * 0.88, 0.24), brightness: max(b * 0.76, 0.11), alpha: 1.0)

        let verticalColors: [CGColor] = [
            topTone.cgColor,
            midTone.cgColor,
            lowerMidTone.cgColor,
            bottomTone.cgColor,
        ]

        let bloomTone = UIColor(hue: h, saturation: min(s * 1.12, 0.82), brightness: min(b * 1.38, 0.38), alpha: 1.0)
        let bloomColors: [CGColor] = [
            bloomTone.withAlphaComponent(0.32).cgColor,
            bloomTone.withAlphaComponent(0.11).cgColor,
            bloomTone.withAlphaComponent(0.0).cgColor,
        ]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cinemaBackdropContainer.isHidden = false
        cinemaBackdropContainer.opacity = Float(max(0.0, min(1.0, 1.0 - currentBackdropFadeProgress)))
        cinemaBloomLayer.startPoint = CGPoint(x: 0.5, y: 0.22)
        cinemaBloomLayer.endPoint = CGPoint(x: 1.15, y: 0.92)
        primaryBlobLayer.isHidden = true
        secondaryBlobLayer.isHidden = true
        canvasFadeLayer.isHidden = true
        CATransaction.commit()

        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        if shouldAnimate {
            animateColors(on: cinemaVerticalLayer, to: verticalColors, duration: 0.38)
            animateColors(on: cinemaBloomLayer, to: bloomColors, duration: 0.38)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cinemaVerticalLayer.colors = verticalColors
            cinemaBloomLayer.colors = bloomColors
            CATransaction.commit()
        }
    }

    private func applyStudioRadialColors(animated: Bool) {
        let base = currentCinemaColor
        var h: CGFloat = 0.60, s: CGFloat = 0.45, b: CGFloat = 0.21, a: CGFloat = 1.0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let deepBgTop = UIColor(hue: h, saturation: max(s * 0.62, 0.18), brightness: max(b * 0.54, 0.08), alpha: 1.0)
        let deepBgMid = UIColor(hue: h, saturation: max(s * 0.72, 0.22), brightness: max(b * 0.64, 0.10), alpha: 1.0)
        let deepBgBottom = UIColor(red: 0.035, green: 0.04, blue: 0.055, alpha: 1.0)

        let verticalColors: [CGColor] = [
            deepBgTop.cgColor,
            deepBgMid.cgColor,
            deepBgTop.cgColor,
            deepBgBottom.cgColor,
        ]

        let centerGlow = UIColor(hue: h, saturation: min(s * 1.15, 0.82), brightness: min(b * 1.85, 0.48), alpha: 1.0)
        let midGlow = UIColor(hue: h, saturation: s, brightness: min(b * 1.28, 0.34), alpha: 1.0)
        let bloomColors: [CGColor] = [
            centerGlow.withAlphaComponent(0.66).cgColor,
            midGlow.withAlphaComponent(0.28).cgColor,
            UIColor.clear.cgColor,
        ]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cinemaBackdropContainer.isHidden = false
        cinemaBackdropContainer.opacity = 1.0
        cinemaBloomLayer.startPoint = CGPoint(x: 0.5, y: 0.48)
        cinemaBloomLayer.endPoint = CGPoint(x: 1.18, y: 1.05)
        primaryBlobLayer.isHidden = true
        secondaryBlobLayer.isHidden = true
        canvasFadeLayer.isHidden = true
        CATransaction.commit()

        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        if shouldAnimate {
            animateColors(on: cinemaVerticalLayer, to: verticalColors, duration: 0.36)
            animateColors(on: cinemaBloomLayer, to: bloomColors, duration: 0.36)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cinemaVerticalLayer.colors = verticalColors
            cinemaBloomLayer.colors = bloomColors
            CATransaction.commit()
        }
    }

    private func applyClassicRadialMeshColors(animated: Bool) {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let multiplier = min(max(intensityMultiplier, 0.0), 1.5)

        let primaryAlpha: CGFloat = (isDark ? 0.42 : 0.17) * multiplier
        let primaryMidAlpha: CGFloat = (isDark ? 0.18 : 0.07) * multiplier
        let secondaryAlpha: CGFloat = (isDark ? 0.30 : 0.12) * multiplier
        let secondaryMidAlpha: CGFloat = (isDark ? 0.12 : 0.05) * multiplier

        let companion = MarcoDominantColorExtractor.companionTint(for: currentPrimaryColor)
        let canvas = MarcoColors.canvasBackground.resolvedColor(with: traitCollection)

        let newPrimaryColors: [CGColor] = [
            currentPrimaryColor.withAlphaComponent(primaryAlpha).cgColor,
            currentPrimaryColor.withAlphaComponent(primaryMidAlpha).cgColor,
            currentPrimaryColor.withAlphaComponent(0.0).cgColor,
        ]
        let newSecondaryColors: [CGColor] = [
            companion.withAlphaComponent(secondaryAlpha).cgColor,
            companion.withAlphaComponent(secondaryMidAlpha).cgColor,
            companion.withAlphaComponent(0.0).cgColor,
        ]
        let newFadeColors: [CGColor] = [
            canvas.withAlphaComponent(0.0).cgColor,
            canvas.withAlphaComponent(isDark ? 0.52 : 0.45).cgColor,
            canvas.withAlphaComponent(1.0).cgColor,
        ]

        cinemaBackdropContainer.isHidden = true
        primaryBlobLayer.isHidden = false
        secondaryBlobLayer.isHidden = false
        canvasFadeLayer.isHidden = false

        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        if shouldAnimate {
            let duration: CFTimeInterval = 0.55
            animateColors(on: primaryBlobLayer, to: newPrimaryColors, duration: duration)
            animateColors(on: secondaryBlobLayer, to: newSecondaryColors, duration: duration)
            animateColors(on: canvasFadeLayer, to: newFadeColors, duration: 0.25)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            primaryBlobLayer.colors = newPrimaryColors
            secondaryBlobLayer.colors = newSecondaryColors
            canvasFadeLayer.colors = newFadeColors
            CATransaction.commit()
        }
    }

    private func animateColors(on gradientLayer: CAGradientLayer, to newColors: [CGColor], duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "colors")
        animation.fromValue = gradientLayer.presentation()?.colors ?? gradientLayer.colors
        animation.toValue = newColors
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradientLayer.colors = newColors
        gradientLayer.add(animation, forKey: "marcoAmbientColors")
    }
}
