// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Single-Plane Crisp Cinema Title (Official Transparent Clearlogo + Pure White Bold Fallback + Optical Shadow)

import MarcoIOSCore
import UIKit

/// Optical color and luminance distribution metrics sampled across opaque pixels (`alpha >= 0.25`)
/// of a decoded transparent ClearLogo.
public struct LogoColorMetrics: Equatable, Sendable {
    public let averageLuminance: CGFloat
    public let p90Luminance: CGFloat
    public let averageChroma: CGFloat

    public init(
        averageLuminance: CGFloat,
        p90Luminance: CGFloat,
        averageChroma: CGFloat
    ) {
        self.averageLuminance = averageLuminance
        self.p90Luminance = p90Luminance
        self.averageChroma = averageChroma
    }
}

/// Dark-field optical treatment selected from `LogoColorMetrics` so dark monochrome and deep-colored
/// ClearLogos remain legible over dark cinema backdrops while preserving original artwork in Light Mode.
public enum LogoDarkBackdropTreatment: Equatable, Sendable {
    /// Dark monochrome ink (`p90Luminance < 0.30 && averageChroma < 0.16`): render warm ivory white
    /// (`#FAFBFD`) inverted artwork preserving exact anti-aliased alpha + deep crisp black drop shadow.
    case monochromeDarkInvert
    /// Deep colored logo (`averageLuminance < 0.28 && averageChroma >= 0.16`): render hue-preserving
    /// gamma-lifted artwork (`pow(c, 0.56)`) + dual-layer soft white edge optical glow.
    case darkColorBoostAndGlow
    /// Standard luminous or midtone logo: render original artwork with standard cinema drop shadow.
    case standard
}

/// Thread-safe, non-isolated store for pre-decoded ClearLogo payloads (original + dark-backdrop
/// optical variant + color metrics, public & privacy-isolated) computed 100% off the main thread.
private final class CinemaDecodedLogoCacheStore: @unchecked Sendable {
    struct DecodedLogoKeys: Sendable {
        let normalizedTitle: String
        let effectiveYear: String
        let directLogoUrl: String
        let wantMotionComic: Bool
        let isAnime: Bool
        let primaryKey: String
        let exactTitleKey: String
        let yearlessTitleKey: String
    }

    final class DecodedLogoPayload: @unchecked Sendable {
        let originalImage: UIImage
        let darkBackdropImage: UIImage
        let metrics: LogoColorMetrics
        let treatment: LogoDarkBackdropTreatment

        init(
            originalImage: UIImage,
            darkBackdropImage: UIImage,
            metrics: LogoColorMetrics,
            treatment: LogoDarkBackdropTreatment
        ) {
            self.originalImage = originalImage
            self.darkBackdropImage = darkBackdropImage
            self.metrics = metrics
            self.treatment = treatment
        }
    }

    static let shared = CinemaDecodedLogoCacheStore()

    private let publicDecodedLogoCache: NSCache<NSString, DecodedLogoPayload> = {
        let cache = NSCache<NSString, DecodedLogoPayload>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private let privateDecodedLogoCache: NSCache<NSString, DecodedLogoPayload> = {
        let cache = NSCache<NSString, DecodedLogoPayload>()
        cache.countLimit = 32
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    private let yearRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"((?:19|20)\d{2})"#, options: [])
    }()

    func purgePrivate() {
        privateDecodedLogoCache.removeAllObjects()
    }

    func clearAll() {
        publicDecodedLogoCache.removeAllObjects()
        privateDecodedLogoCache.removeAllObjects()
    }

    func extractFourDigitYear(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let nsRange = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = yearRegex.firstMatch(in: trimmed, range: nsRange),
              let swiftRange = Range(match.range(at: 1), in: trimmed)
        else {
            return ""
        }
        return String(trimmed[swiftRange])
    }

    func makeDecodedLogoKeys(for video: CmsVideo, override: SeriesScrapeOverride?) -> DecodedLogoKeys {
        let directOverride = override?.logoUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let directVideo = video.logoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let directLogoUrl = !directOverride.isEmpty ? directOverride : directVideo

        let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveTitle = !overrideTitle.isEmpty ? overrideTitle : video.title
        let cleanedTitle = CanonicalTitleCleaner.clean(effectiveTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTitle = (cleanedTitle.isEmpty
            ? effectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            : cleanedTitle)
            .lowercased()

        let overrideYear = extractFourDigitYear(override?.matchedYear ?? "")
        let extractedVideoYear = CanonicalTitleCleaner.extractYear(
            from: effectiveTitle,
            fallbackYear: video.year
        ) ?? ""
        let effectiveYear = !overrideYear.isEmpty
            ? overrideYear
            : extractFourDigitYear(extractedVideoYear)

        let animeDecision = AnimeContextResolver.resolve(video: video, override: override)
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime
        let workTag = AnimeContextResolver.cacheKeySuffix(wantMotionComic: wantMotionComic, isAnime: isAnime)

        let exactTitleKey = normalizedTitle.isEmpty ? "" : "title|\(normalizedTitle)|\(effectiveYear)|\(workTag)"
        let yearlessTitleKey = normalizedTitle.isEmpty ? "" : "title|\(normalizedTitle)||\(workTag)"
        let primaryKey: String
        if !directLogoUrl.isEmpty {
            primaryKey = "direct|\(directLogoUrl)|\(normalizedTitle)|\(effectiveYear)|\(workTag)"
        } else {
            primaryKey = exactTitleKey
        }
        return DecodedLogoKeys(
            normalizedTitle: normalizedTitle,
            effectiveYear: effectiveYear,
            directLogoUrl: directLogoUrl,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime,
            primaryKey: primaryKey,
            exactTitleKey: exactTitleKey,
            yearlessTitleKey: yearlessTitleKey
        )
    }

    func cachedDecodedPayload(for keys: DecodedLogoKeys, isPrivate: Bool) -> DecodedLogoPayload? {
        guard !keys.primaryKey.isEmpty else { return nil }
        let cache = isPrivate ? privateDecodedLogoCache : publicDecodedLogoCache
        if let exact = cache.object(forKey: keys.primaryKey as NSString) {
            return exact
        }
        if keys.directLogoUrl.isEmpty {
            if !keys.exactTitleKey.isEmpty, keys.exactTitleKey != keys.primaryKey,
               let exactTitle = cache.object(forKey: keys.exactTitleKey as NSString)
            {
                return exactTitle
            }
            if !keys.yearlessTitleKey.isEmpty, keys.yearlessTitleKey != keys.primaryKey,
               let yearless = cache.object(forKey: keys.yearlessTitleKey as NSString)
            {
                return yearless
            }
        }
        return nil
    }

    func storeDecodedPayload(
        _ payload: DecodedLogoPayload,
        for keys: DecodedLogoKeys,
        isPrivate: Bool
    ) {
        let cache = isPrivate ? privateDecodedLogoCache : publicDecodedLogoCache
        let baseCost = imageMemoryCost(payload.originalImage)
        let extraCost = (payload.darkBackdropImage === payload.originalImage)
            ? 0
            : imageMemoryCost(payload.darkBackdropImage)
        let totalCost = baseCost + extraCost

        var allKeys: [String] = []
        if !keys.primaryKey.isEmpty { allKeys.append(keys.primaryKey) }
        if keys.directLogoUrl.isEmpty {
            if !keys.exactTitleKey.isEmpty { allKeys.append(keys.exactTitleKey) }
            if !keys.yearlessTitleKey.isEmpty { allKeys.append(keys.yearlessTitleKey) }
        }
        var seen = Set<String>()
        for key in allKeys where seen.insert(key).inserted {
            cache.setObject(payload, forKey: key as NSString, cost: totalCost)
        }
    }

    func prewarmDecodedLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride?,
        resolved: StylizedLogoResolved,
        isPrivate: Bool,
        scale: CGFloat
    ) async {
        let keys = makeDecodedLogoKeys(for: video, override: override)
        guard !keys.primaryKey.isEmpty else { return }
        if cachedDecodedPayload(for: keys, isPrivate: isPrivate) != nil {
            return
        }
        guard let payload = await decodeAndPreparePayload(from: resolved.imageData, scale: scale) else {
            return
        }
        storeDecodedPayload(payload, for: keys, isPrivate: isPrivate)
    }

    func decodeAndPreparePayload(from data: Data, scale: CGFloat) async -> DecodedLogoPayload? {
        guard let original = await decodeAndPrepareLogoImage(from: data, scale: scale) else {
            return nil
        }
        let metrics: LogoColorMetrics
        if let cgImage = original.cgImage {
            metrics = CinemaDepthTitleView.analyzeLogoColorMetrics(cgImage: cgImage)
        } else {
            metrics = LogoColorMetrics(averageLuminance: 0.5, p90Luminance: 0.5, averageChroma: 0.0)
        }
        let treatment = CinemaDepthTitleView.classifyDarkBackdropTreatment(metrics: metrics)
        let darkImage = await buildPreparedDarkBackdropImage(from: original, treatment: treatment)
        return DecodedLogoPayload(
            originalImage: original,
            darkBackdropImage: darkImage,
            metrics: metrics,
            treatment: treatment
        )
    }

    func makePayloadSync(from image: UIImage) -> DecodedLogoPayload {
        let metrics: LogoColorMetrics
        if let cgImage = image.cgImage {
            metrics = CinemaDepthTitleView.analyzeLogoColorMetrics(cgImage: cgImage)
        } else {
            metrics = LogoColorMetrics(averageLuminance: 0.5, p90Luminance: 0.5, averageChroma: 0.0)
        }
        let treatment = CinemaDepthTitleView.classifyDarkBackdropTreatment(metrics: metrics)
        let darkImage: UIImage
        switch treatment {
        case .monochromeDarkInvert:
            darkImage = CinemaDepthTitleView.makeWarmWhiteInvertedImage(from: image) ?? image
        case .darkColorBoostAndGlow:
            darkImage = CinemaDepthTitleView.makeDarkGammaLiftedImage(from: image) ?? image
        case .standard:
            darkImage = image
        }
        return DecodedLogoPayload(
            originalImage: image,
            darkBackdropImage: darkImage,
            metrics: metrics,
            treatment: treatment
        )
    }

    private func buildPreparedDarkBackdropImage(
        from original: UIImage,
        treatment: LogoDarkBackdropTreatment
    ) async -> UIImage {
        let processed: UIImage?
        switch treatment {
        case .monochromeDarkInvert:
            processed = CinemaDepthTitleView.makeWarmWhiteInvertedImage(from: original)
        case .darkColorBoostAndGlow:
            processed = CinemaDepthTitleView.makeDarkGammaLiftedImage(from: original)
        case .standard:
            return original
        }
        guard let processed = processed else { return original }
        if #available(iOS 15.0, *) {
            return await processed.byPreparingForDisplay() ?? processed
        } else {
            return predecodeImageIOS14(processed)
        }
    }

    func decodeAndPrepareLogoImage(from data: Data, scale: CGFloat) async -> UIImage? {
        guard !data.isEmpty else { return nil }
        let resolvedScale = max(scale, 1.0)
        guard let raw = UIImage(data: data, scale: resolvedScale),
              raw.size.width > 0,
              raw.size.height > 0
        else {
            return nil
        }
        if #available(iOS 15.0, *) {
            return await raw.byPreparingForDisplay() ?? raw
        } else {
            return predecodeImageIOS14(raw)
        }
    }

    private func predecodeImageIOS14(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return image }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let drawn = ctx.makeImage() else { return image }
        return UIImage(cgImage: drawn, scale: image.scale, orientation: image.imageOrientation)
    }

    private func imageMemoryCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        return Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }
}

/// Renders a crisp, single-layer floating cinema title above Hero and Detail artwork:
/// - **Clearlogo**: Validated official transparent PNG clearlogo resolved via `StylizedTitleLogoService.shared`,
///   cross-dissolving smoothly in `0.22s`, with automatic dark-field optical adaptation (warm ivory white
///   inversion for dark monochrome ink; hue-preserving gamma lift + dual-layer white glow for deep colored logos).
/// - **Fallback**: Crisp single-layer pure white bold display typography (`28–32pt`, scaling smoothly for long titles)
///   with zero duplicated layers.
/// - **Optical Depth**: Single soft optical drop shadow paired with subtle scroll/swipe parallax
///   (poster at `0.86x`, title foreground at `1.0x`).
public final class CinemaDepthTitleView: UIView {
    public enum TypographyArchetype: Equatable {
        case serifDrama
        case geometricSciFiAction
    }

    private static let serifDramaKeywords: [String] = [
        "古装", "历史", "剧情", "传记", "文艺", "武侠", "爱情", "战争",
        "年代", "纪录", "家庭", "伦理", "民国", "仙侠", "宫廷",
    ]

    private static let geometricSciFiActionKeywords: [String] = [
        "科幻", "动作", "犯罪", "悬疑", "惊悚", "冒险", "奇幻", "机甲",
        "赛博", "动画", "谍战", "灾难", "枪战",
    ]

    // MARK: - Optical Color Sampling & Dark-Field Pixel Processing (Pure, Non-Isolated)

    /// Samples opaque pixels (`alpha >= 0.25`) on a 48×48 RGBA buffer to measure alpha-weighted
    /// BT.709 `averageLuminance`, 90th-percentile `p90Luminance`, and alpha-weighted `averageChroma`.
    public nonisolated static func analyzeLogoColorMetrics(cgImage: CGImage) -> LogoColorMetrics {
        let dim = 48
        let bytesPerRow = dim * 4
        var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: dim,
                      height: dim,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else {
                return false
            }
            ctx.setBlendMode(.copy)
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))
            return true
        }

        guard rendered else {
            return LogoColorMetrics(averageLuminance: 0.5, p90Luminance: 0.5, averageChroma: 0.0)
        }

        var luminances: [CGFloat] = []
        luminances.reserveCapacity(dim * dim / 2)
        var weightedLuminance: CGFloat = 0
        var weightedChroma: CGFloat = 0
        var totalAlpha: CGFloat = 0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let a = CGFloat(pixels[idx + 3]) / 255.0
            guard a >= 0.25 else { continue }
            let r = min(max(CGFloat(pixels[idx]) / (255.0 * a), 0.0), 1.0)
            let g = min(max(CGFloat(pixels[idx + 1]) / (255.0 * a), 0.0), 1.0)
            let b = min(max(CGFloat(pixels[idx + 2]) / (255.0 * a), 0.0), 1.0)
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let chroma = max(r, max(g, b)) - min(r, min(g, b))
            luminances.append(luma)
            weightedLuminance += luma * a
            weightedChroma += chroma * a
            totalAlpha += a
        }

        guard !luminances.isEmpty, totalAlpha > 0.001 else {
            return LogoColorMetrics(averageLuminance: 0.5, p90Luminance: 0.5, averageChroma: 0.0)
        }

        luminances.sort()
        let p90Idx = min(luminances.count - 1, max(0, Int(Double(luminances.count - 1) * 0.90)))
        return LogoColorMetrics(
            averageLuminance: weightedLuminance / totalAlpha,
            p90Luminance: luminances[p90Idx],
            averageChroma: weightedChroma / totalAlpha
        )
    }

    /// Classifies dark-backdrop optical treatment from sampled `LogoColorMetrics`:
    /// - `.monochromeDarkInvert` when `p90Luminance < 0.30 && averageChroma < 0.16`
    /// - `.darkColorBoostAndGlow` when `averageLuminance < 0.28 && averageChroma >= 0.16`
    /// - `.standard` otherwise
    public nonisolated static func classifyDarkBackdropTreatment(
        metrics: LogoColorMetrics
    ) -> LogoDarkBackdropTreatment {
        if metrics.p90Luminance < 0.30 && metrics.averageChroma < 0.16 {
            return .monochromeDarkInvert
        }
        if metrics.averageLuminance < 0.28 && metrics.averageChroma >= 0.16 {
            return .darkColorBoostAndGlow
        }
        return .standard
    }

    /// Generates a warm ivory white (`#FAFBFD`, `R=250, G=251, B=253`) inverted transparent `UIImage`
    /// while preserving the source image's exact anti-aliased alpha channel pixel-for-pixel.
    public nonisolated static func makeWarmWhiteInvertedImage(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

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
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let alphaByte = pixels[idx + 3]
            if alphaByte == 0 {
                pixels[idx] = 0
                pixels[idx + 1] = 0
                pixels[idx + 2] = 0
            } else {
                let a = Double(alphaByte) / 255.0
                pixels[idx] = UInt8(min(255, max(0, Int((250.0 * a).rounded()))))
                pixels[idx + 1] = UInt8(min(255, max(0, Int((251.0 * a).rounded()))))
                pixels[idx + 2] = UInt8(min(255, max(0, Int((253.0 * a).rounded()))))
                pixels[idx + 3] = alphaByte
            }
        }

        let outData = Data(pixels)
        guard let provider = CGDataProvider(data: outData as CFData),
              let outCg = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else {
            return nil
        }
        return UIImage(cgImage: outCg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Generates a hue-preserving dark-gamma lifted `UIImage` (`pow(c, 0.56)` in sRGB per-channel)
    /// while preserving the source image's exact anti-aliased alpha channel pixel-for-pixel.
    public nonisolated static func makeDarkGammaLiftedImage(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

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
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }

        let gammaExponent = 0.56
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let alphaByte = pixels[idx + 3]
            if alphaByte == 0 {
                pixels[idx] = 0
                pixels[idx + 1] = 0
                pixels[idx + 2] = 0
            } else {
                let a = Double(alphaByte) / 255.0
                let r = min(max(Double(pixels[idx]) / (255.0 * a), 0.0), 1.0)
                let g = min(max(Double(pixels[idx + 1]) / (255.0 * a), 0.0), 1.0)
                let b = min(max(Double(pixels[idx + 2]) / (255.0 * a), 0.0), 1.0)
                let liftedR = pow(r, gammaExponent)
                let liftedG = pow(g, gammaExponent)
                let liftedB = pow(b, gammaExponent)
                pixels[idx] = UInt8(min(255, max(0, Int((liftedR * 255.0 * a).rounded()))))
                pixels[idx + 1] = UInt8(min(255, max(0, Int((liftedG * 255.0 * a).rounded()))))
                pixels[idx + 2] = UInt8(min(255, max(0, Int((liftedB * 255.0 * a).rounded()))))
                pixels[idx + 3] = alphaByte
            }
        }

        let outData = Data(pixels)
        guard let provider = CGDataProvider(data: outData as CFData),
              let outCg = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else {
            return nil
        }
        return UIImage(cgImage: outCg, scale: image.scale, orientation: image.imageOrientation)
    }

    // MARK: - Pre-Decoded UIImage Memory Cache API (Non-Isolated, Thread-Safe)

    /// Immediately wipes all Privacy Space pre-decoded ClearLogo `UIImage` entries from memory.
    public nonisolated static func purgePrivateDecodedLogoCache() {
        CinemaDecodedLogoCacheStore.shared.purgePrivate()
    }

    /// Clears both public and private pre-decoded ClearLogo caches.
    public nonisolated static func clearAllDecodedLogoCaches() {
        CinemaDecodedLogoCacheStore.shared.clearAll()
    }

    /// Off-main-thread pre-decoder invoked by `PosterImageLoader.preheatHighlightCard` / prefetchers
    /// so subsequent `configure(...)` calls get a 0ms synchronous `UIImage` hit with zero PNG decode on Main.
    public nonisolated static func prewarmDecodedLogo(
        for video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        resolved: StylizedLogoResolved,
        isPrivate: Bool,
        scale: CGFloat = 2.0
    ) async {
        await CinemaDecodedLogoCacheStore.shared.prewarmDecodedLogo(
            for: video,
            override: override,
            resolved: resolved,
            isPrivate: isPrivate,
            scale: scale
        )
    }

    // MARK: - Single Foreground Plane

    private let foregroundContainer = UIView()
    private let logoImageView = UIImageView()
    private let titleLabel = UILabel()

    // MARK: - State

    /// When `true` (e.g. Stage 2 Mini-Stage / Light surfaces), adapts fallback ink and ClearLogo optical
    /// contrast dynamically between Light and Dark mode. Defaults to `false` to preserve dark cinema Hero styling.
    public var adaptsToInterfaceStyle: Bool = false {
        didSet {
            if oldValue != adaptsToInterfaceStyle {
                refreshThemeContrastAppearance()
            }
        }
    }

    /// Minimum fallback display font point size (default `24.0`).
    public var minimumFallbackFontSize: CGFloat = 24.0 {
        didSet {
            if abs(oldValue - minimumFallbackFontSize) > 0.1 {
                if !isShowingClearLogo && !currentDisplayTitle.isEmpty {
                    let effectiveWidth = bounds.width > 40 ? min(bounds.width, configuredMaxWidth) : configuredMaxWidth
                    updateFallbackTitleLayout(title: currentDisplayTitle, availableWidth: effectiveWidth)
                } else if currentDisplayTitle.isEmpty {
                    titleLabel.font = Self.makeFallbackFont(
                        pointSize: max(preferredFallbackMaxFontSize, minimumFallbackFontSize),
                        archetype: currentArchetype
                    )
                }
            }
        }
    }

    /// Preferred maximum fallback display font point size (default `32.0`; e.g., `36.0` on iPad regular Studio Helix).
    public var preferredFallbackMaxFontSize: CGFloat = 32.0 {
        didSet {
            if abs(oldValue - preferredFallbackMaxFontSize) > 0.1 {
                if !isShowingClearLogo && !currentDisplayTitle.isEmpty {
                    let effectiveWidth = bounds.width > 40 ? min(bounds.width, configuredMaxWidth) : configuredMaxWidth
                    updateFallbackTitleLayout(title: currentDisplayTitle, availableWidth: effectiveWidth)
                } else {
                    titleLabel.font = Self.makeFallbackFont(
                        pointSize: max(preferredFallbackMaxFontSize, minimumFallbackFontSize),
                        archetype: currentArchetype
                    )
                }
            }
        }
    }

    /// Read-only point size of the fallback typography label (for layout & testing inspection).
    public var fallbackFontPointSize: CGFloat {
        titleLabel.font?.pointSize ?? max(preferredFallbackMaxFontSize, 32.0)
    }

    public private(set) var currentDisplayTitle: String = ""
    public private(set) var isShowingClearLogo: Bool = false
    public var isResolvingClearLogo: Bool { resolveTask != nil }
    public private(set) var currentArchetype: TypographyArchetype = .geometricSciFiAction

    private var configuredMaxWidth: CGFloat = 320
    private var configuredMaxHeight: CGFloat = 78
    private var configuredAlignment: NSTextAlignment = .center
    private var fittedHeight: CGFloat = 46
    private var lastMeasuredWidth: CGFloat = 0

    private var activeNormalizedTitleKey: String = ""
    private var activeDirectLogoUrl: String = ""
    private var activeIsPrivate: Bool = false
    private var activeWantMotionComic: Bool = false
    private var activeIsAnime: Bool = false
    private var activeTmdbApiKey: String = ""
    private var originalLogoImage: UIImage?
    private var darkBackdropLogoImage: UIImage?
    private var currentLogoMetrics: LogoColorMetrics?
    private var currentLogoTreatment: LogoDarkBackdropTreatment = .standard

    private var resolveTask: Task<Void, Never>?
    private var activeRequestToken: UInt64 = 0
    private var lastHorizontalRelativeOffset: CGFloat = 0
    private var lastContainerWidth: CGFloat = 0
    private var lastVerticalScrollOffset: CGFloat = 0
    private var lastTiltOffset: CGPoint = .zero
    private var lastTiltShadowOffset: CGPoint = .zero

    // MARK: - Lifecycle

    public override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        setupHierarchy()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupHierarchy()
    }

    deinit {
        resolveTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Setup

    private func setupHierarchy() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .header
        accessibilityIdentifier = "marco.cinema.depth_title"

        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)

        // Single foreground plane with ambient soft optical glow (paired with crisp NSShadow contact on titleLabel)
        foregroundContainer.backgroundColor = .clear
        foregroundContainer.isOpaque = false
        foregroundContainer.clipsToBounds = false
        foregroundContainer.isUserInteractionEnabled = false
        foregroundContainer.layer.shadowColor = UIColor.black.cgColor
        foregroundContainer.layer.shadowRadius = 12.0
        foregroundContainer.layer.shadowOpacity = 0.54
        foregroundContainer.layer.shadowOffset = CGSize(width: 0, height: 4.0)
        addSubview(foregroundContainer)

        logoImageView.contentMode = .scaleAspectFit
        logoImageView.clipsToBounds = false
        logoImageView.isHidden = true
        foregroundContainer.addSubview(logoImageView)

        titleLabel.backgroundColor = .clear
        titleLabel.isOpaque = false
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.72
        titleLabel.font = UIFont.systemFont(ofSize: 30, weight: .bold)
        titleLabel.textAlignment = .center
        foregroundContainer.addSubview(titleLabel)

        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleReduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handlePrivacyChanged),
            name: .marcoPrivacyDidChange,
            object: nil
        )
    }

    @objc private func handleReduceMotionChanged() {
        if UIAccessibility.isReduceMotionEnabled {
            resetPlane2MotionStateAndLayer()
        }
    }

    @objc private func handleMemoryWarning() {
        Self.clearAllDecodedLogoCaches()
    }

    @objc private func handlePrivacyChanged() {
        if !AppStateStore.shared.isPrivacySpaceUnlocked {
            Self.purgePrivateDecodedLogoCache()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if adaptsToInterfaceStyle,
           (previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
               || traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection))
        {
            refreshThemeContrastAppearance()
        }
    }

    private var isLightModeAdapted: Bool {
        adaptsToInterfaceStyle && traitCollection.userInterfaceStyle == .light
    }

    // MARK: - Sizing & Layout

    public override var intrinsicContentSize: CGSize {
        let clampedHeight = min(configuredMaxHeight, max(40.0, fittedHeight))
        return CGSize(width: UIView.noIntrinsicMetric, height: clampedHeight)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()

        let currentBounds = bounds
        guard currentBounds.width > 1, currentBounds.height > 1 else { return }

        let effectiveWidth = min(currentBounds.width, configuredMaxWidth)
        let quantizedMeasureWidth = max(140.0, effectiveWidth)
        if !isShowingClearLogo,
           !currentDisplayTitle.isEmpty,
           abs(quantizedMeasureWidth - lastMeasuredWidth) > 2.0
        {
            updateFallbackTitleLayout(
                title: currentDisplayTitle,
                availableWidth: quantizedMeasureWidth,
                fromLayoutSubviews: true
            )
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let savedTransform = foregroundContainer.layer.transform
        foregroundContainer.layer.transform = CATransform3DIdentity
        foregroundContainer.frame = currentBounds
        layoutAlignedContentFrame(in: currentBounds)
        foregroundContainer.layer.transform = savedTransform

        CATransaction.commit()
    }

    private func layoutAlignedContentFrame(in containerBounds: CGRect) {
        let maxW = min(containerBounds.width, configuredMaxWidth)
        let maxH = min(containerBounds.height, configuredMaxHeight)

        if isShowingClearLogo, let img = logoImageView.image, img.size.width > 0, img.size.height > 0 {
            let aspect = img.size.width / img.size.height
            var w = min(maxW, maxH * aspect)
            var h = w / max(aspect, 0.01)
            if h > maxH {
                h = maxH
                w = h * aspect
            }
            let fittedSize = CGSize(width: min(w, containerBounds.width), height: min(h, containerBounds.height))
            let originX = alignedOriginX(contentWidth: fittedSize.width, containerWidth: containerBounds.width)
            let originY = floor((containerBounds.height - fittedSize.height) * 0.5)
            logoImageView.frame = CGRect(origin: CGPoint(x: originX, y: originY), size: fittedSize)
            titleLabel.frame = logoImageView.frame
        } else {
            let labelSize = titleLabel.sizeThatFits(CGSize(width: maxW, height: maxH))
            let fittedW = min(maxW, max(ceil(labelSize.width), min(maxW, 40)))
            let fittedH = min(maxH, max(ceil(labelSize.height), 34))
            let originX = alignedOriginX(contentWidth: fittedW, containerWidth: containerBounds.width)
            let originY = floor((containerBounds.height - fittedH) * 0.5)
            let contentFrame = CGRect(x: originX, y: originY, width: fittedW, height: fittedH)
            titleLabel.frame = contentFrame
            logoImageView.frame = contentFrame
        }
    }

    private func alignedOriginX(contentWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        switch configuredAlignment {
        case .center:
            return floor((containerWidth - contentWidth) * 0.5)
        case .right:
            return max(0, containerWidth - contentWidth)
        default:
            return 0
        }
    }

    // MARK: - Public API

    public func configure(
        video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        headers: [String: String] = [:],
        tmdbApiKey: String = "",
        isPrivate: Bool = false,
        maxWidth: CGFloat = 320,
        maxHeight: CGFloat = 78,
        alignment: NSTextAlignment = .center,
        forceRetryWithEnrichedMetadata: Bool = false,
        ignoreMissCache: Bool = false
    ) {
        let cacheStore = CinemaDecodedLogoCacheStore.shared
        let keys = cacheStore.makeDecodedLogoKeys(for: video, override: override)
        let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = !overrideTitle.isEmpty ? overrideTitle : video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedDisplayTitle = CanonicalTitleCleaner.clean(resolvedTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDisplayTitle = cleanedDisplayTitle.isEmpty ? resolvedTitle : cleanedDisplayTitle
        let displayTitle = effectiveDisplayTitle.isEmpty ? video.title : effectiveDisplayTitle

        let trimmedTmdbKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let tmdbApiKeyChanged = (!activeNormalizedTitleKey.isEmpty && trimmedTmdbKey != activeTmdbApiKey)
        let effectiveIgnoreMissCache = ignoreMissCache || tmdbApiKeyChanged
        let forceFullRefresh = forceRetryWithEnrichedMetadata && ignoreMissCache

        // No-self-cancel guard: when normalizedTitle, directLogoUrl, privacy scope & TMDB API key are unchanged
        // (e.g. geometry update), preserve active logo / in-flight task with zero flash!
        // When `forceRetryWithEnrichedMetadata == true` and ClearLogo is NOT yet shown, or when `tmdbApiKeyChanged`,
        // or when an explicit pull-to-refresh (`forceFullRefresh`) is triggered, allow re-triggering resolution.
        let hasValidIdentity = !keys.normalizedTitle.isEmpty || !keys.directLogoUrl.isEmpty
        if hasValidIdentity,
           !tmdbApiKeyChanged,
           !forceFullRefresh,
           keys.normalizedTitle == activeNormalizedTitleKey,
           keys.directLogoUrl == activeDirectLogoUrl,
           keys.wantMotionComic == activeWantMotionComic,
           keys.isAnime == activeIsAnime,
           isPrivate == activeIsPrivate,
           (isShowingClearLogo || (resolveTask != nil && !forceRetryWithEnrichedMetadata))
        {
            configuredMaxWidth = max(140, maxWidth)
            configuredMaxHeight = max(44, maxHeight)
            configuredAlignment = alignment
            currentDisplayTitle = displayTitle
            currentArchetype = Self.classifyArchetype(for: video)
            accessibilityLabel = displayTitle

            if isShowingClearLogo, let currentImg = logoImageView.image {
                let aspect = max(currentImg.size.width / max(currentImg.size.height, 1.0), 0.5)
                let targetWidth = min(bounds.width > 40 ? bounds.width : configuredMaxWidth, configuredMaxWidth)
                let naturalHeight = targetWidth / aspect
                let nextHeight = min(configuredMaxHeight, max(44.0, ceil(naturalHeight)))
                updateFittedHeightIfNeeded(nextHeight)
                applyOpticalShadowForCurrentTheme()
            } else if let decodedHit = cacheStore.cachedDecodedPayload(for: keys, isPrivate: isPrivate) {
                resolveTask?.cancel()
                resolveTask = nil
                applyClearLogoPayload(decodedHit, animated: false)
            } else {
                let renderWidth = bounds.width > 40 ? min(bounds.width, configuredMaxWidth) : configuredMaxWidth
                updateFallbackTitleLayout(title: displayTitle, availableWidth: renderWidth)
            }
            setNeedsLayout()
            return
        }

        resolveTask?.cancel()
        resolveTask = nil
        activeRequestToken &+= 1
        let expectedToken = activeRequestToken

        activeNormalizedTitleKey = keys.normalizedTitle
        activeDirectLogoUrl = keys.directLogoUrl
        activeWantMotionComic = keys.wantMotionComic
        activeIsAnime = keys.isAnime
        activeIsPrivate = isPrivate
        activeTmdbApiKey = trimmedTmdbKey

        configuredMaxWidth = max(140, maxWidth)
        configuredMaxHeight = max(44, maxHeight)
        configuredAlignment = alignment

        currentDisplayTitle = displayTitle
        currentArchetype = Self.classifyArchetype(for: video)
        accessibilityLabel = displayTitle

        let renderWidth = bounds.width > 40 ? min(bounds.width, configuredMaxWidth) : configuredMaxWidth

        // 0ms fast-path synchronous hit from pre-decoded UIImage NSCache (ZERO main-thread PNG decode!)
        if !tmdbApiKeyChanged,
           !forceFullRefresh,
           let decodedHit = cacheStore.cachedDecodedPayload(for: keys, isPrivate: isPrivate)
        {
            applyClearLogoPayload(decodedHit, animated: false)
            return
        }

        // Immediate single-layer display title fallback (adapts ink in Light Mode when `adaptsToInterfaceStyle == true`)
        logoImageView.layer.removeAllAnimations()
        titleLabel.layer.removeAllAnimations()
        isShowingClearLogo = false
        originalLogoImage = nil
        darkBackdropLogoImage = nil
        currentLogoMetrics = nil
        currentLogoTreatment = .standard
        logoImageView.image = nil
        logoImageView.isHidden = true
        logoImageView.alpha = 0.0
        titleLabel.isHidden = false
        titleLabel.alpha = 1.0
        updateFallbackTitleLayout(title: displayTitle, availableWidth: renderWidth)

        let displayScale = max(window?.screen.scale ?? UIScreen.main.scale, 1.0)
        let extractedYear = CanonicalTitleCleaner.extractYear(from: video.title, fallbackYear: video.year)
        let rawCached: StylizedLogoResolved? = (tmdbApiKeyChanged || forceFullRefresh) ? nil : (
            StylizedTitleLogoService.shared.cachedLogo(
                for: video,
                override: override,
                isPrivate: isPrivate
            ) ?? (keys.directLogoUrl.isEmpty
                ? StylizedTitleLogoService.shared.cachedLogo(
                    title: displayTitle,
                    year: extractedYear,
                    wantMotionComic: keys.wantMotionComic,
                    isAnime: keys.isAnime,
                    isPrivate: isPrivate
                )
                : nil)
        )

        // Asynchronous resolution + off-main-thread PNG decode, color sampling & dark-field processing
        resolveTask = Task.detached(priority: .userInitiated) { [weak self] in
            let resolved: StylizedLogoResolved?
            let wasAlreadyInRawCache: Bool
            if let rawCached = rawCached {
                resolved = rawCached
                wasAlreadyInRawCache = true
            } else {
                resolved = await StylizedTitleLogoService.shared.resolveLogo(
                    for: video,
                    override: override,
                    headers: headers,
                    tmdbApiKey: trimmedTmdbKey,
                    isPrivate: isPrivate,
                    ignoreMissCache: effectiveIgnoreMissCache
                )
                wasAlreadyInRawCache = false
            }

            guard !Task.isCancelled, let resolved = resolved else {
                await MainActor.run { [weak self] in
                    guard let self = self, self.activeRequestToken == expectedToken else { return }
                    self.resolveTask = nil
                }
                return
            }

            let payload = await cacheStore.decodeAndPreparePayload(from: resolved.imageData, scale: displayScale)
            guard !Task.isCancelled, let decodedPayload = payload else {
                await MainActor.run { [weak self] in
                    guard let self = self, self.activeRequestToken == expectedToken else { return }
                    self.resolveTask = nil
                }
                return
            }

            cacheStore.storeDecodedPayload(decodedPayload, for: keys, isPrivate: isPrivate)

            await MainActor.run { [weak self] in
                guard let self = self,
                      !Task.isCancelled,
                      self.activeRequestToken == expectedToken
                else {
                    return
                }
                self.resolveTask = nil
                self.applyClearLogoPayload(
                    decodedPayload,
                    animated: !wasAlreadyInRawCache
                )
            }
        }
    }

    // MARK: - Plane 2 Pure-GPU Motion (Horizontal Lead-Glide, Vertical Detach-Float & Gyroscope Micro-Parallax)

    public var currentPlane2TransformForTesting: CATransform3D {
        foregroundContainer.layer.transform
    }

    public var currentShadowRadiusForTesting: CGFloat {
        foregroundContainer.layer.shadowRadius
    }

    public var currentLogoMetricsForTesting: LogoColorMetrics? {
        currentLogoMetrics
    }

    public var currentLogoTreatmentForTesting: LogoDarkBackdropTreatment {
        currentLogoTreatment
    }

    public var displayedLogoImageForTesting: UIImage? {
        logoImageView.image
    }

    public var originalLogoImageForTesting: UIImage? {
        originalLogoImage
    }

    public var darkBackdropLogoImageForTesting: UIImage? {
        darkBackdropLogoImage
    }

    public var foregroundShadowColorForTesting: CGColor? {
        foregroundContainer.layer.shadowColor
    }

    public var foregroundShadowOpacityForTesting: Float {
        foregroundContainer.layer.shadowOpacity
    }

    public var logoInnerHaloShadowColorForTesting: CGColor? {
        logoImageView.layer.shadowColor
    }

    public var logoInnerHaloShadowOpacityForTesting: Float {
        logoImageView.layer.shadowOpacity
    }

    public var logoInnerHaloShadowRadiusForTesting: CGFloat {
        logoImageView.layer.shadowRadius
    }

    /// Synchronously applies a ClearLogo image through full color-metric classification and
    /// dark/light optical calibration for deterministic unit & UI testing.
    public func applyClearLogoForTesting(_ image: UIImage) {
        let payload = CinemaDecodedLogoCacheStore.shared.makePayloadSync(from: image)
        applyClearLogoPayload(payload, animated: false)
    }

    public func applyPlane2Motion(
        horizontalRelativeOffset clampedRel: CGFloat,
        containerWidth: CGFloat,
        verticalScrollOffset offsetY: CGFloat,
        tiltOffset: CGPoint = .zero,
        tiltShadowOffset: CGPoint = .zero
    ) {
        lastHorizontalRelativeOffset = clampedRel
        lastContainerWidth = containerWidth
        lastVerticalScrollOffset = offsetY
        lastTiltOffset = tiltOffset
        lastTiltShadowOffset = tiltShadowOffset

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let baseline = baselineOpticalShadowSpec()
        if UIAccessibility.isReduceMotionEnabled {
            foregroundContainer.layer.transform = CATransform3DIdentity
            foregroundContainer.alpha = 1.0
            foregroundContainer.layer.shadowColor = baseline.color
            foregroundContainer.layer.shadowRadius = baseline.radius
            foregroundContainer.layer.shadowOffset = CGSize(width: 0, height: baseline.offsetY)
            foregroundContainer.layer.shadowOpacity = baseline.opacity
            return
        }

        // 1. Horizontal lead-glide + center bloom (V14 iPad-safe ±96pt clamp & zero-skew resting settle)
        let isSettledCenter = abs(clampedRel) < 1.5
        let progress: CGFloat = (!isSettledCenter && containerWidth > 1.0)
            ? min(abs(clampedRel) / containerWidth, 1.0)
            : 0.0
        let horizTx: CGFloat = isSettledCenter
            ? 0.0
            : max(-96.0, min(96.0, -clampedRel * 0.22))
        let horizTy: CGFloat = isSettledCenter ? 0.0 : (12.0 * progress)
        let horizScale: CGFloat = isSettledCenter ? 1.0 : (1.0 - 0.10 * progress)
        let targetAlpha: CGFloat
        if isSettledCenter {
            targetAlpha = 1.0
        } else if progress >= 0.75 {
            targetAlpha = 0.0
        } else {
            let normalizedFade = min(1.0, max(0.0, progress / 0.75))
            targetAlpha = max(0.0, min(1.0, 1.0 - normalizedFade * normalizedFade))
        }

        // 2. Vertical detach-float lift + optical shadow breathing
        let vertScale: CGFloat
        let vertTy: CGFloat
        let shadowRadius: CGFloat
        let shadowOffsetY: CGFloat
        let shadowOpacity: Float
        if offsetY < 0 {
            let pull: CGFloat = min(abs(offsetY) / 160.0, 1.0)
            vertScale = 1.0 + pull * 0.09
            vertTy = abs(offsetY) * 0.18
            shadowRadius = baseline.radius + (max(26.0, baseline.radius + 10.0) - baseline.radius) * pull
            shadowOffsetY = baseline.offsetY + (16.0 - baseline.offsetY) * pull
            shadowOpacity = Float(Double(baseline.opacity) + (min(0.92, Double(baseline.opacity) + 0.22) - Double(baseline.opacity)) * Double(pull))
        } else {
            vertScale = 1.0
            vertTy = -offsetY * 0.28
            shadowRadius = baseline.radius
            shadowOffsetY = baseline.offsetY
            shadowOpacity = baseline.opacity
        }

        // 3. Gyroscope micro-parallax composition on single GPU CATransform3D
        let totalTx: CGFloat = horizTx + tiltOffset.x
        let totalTy: CGFloat = horizTy + vertTy + tiltOffset.y
        let totalScale: CGFloat = horizScale * vertScale

        var transform = CATransform3DIdentity
        transform.m34 = isSettledCenter ? 0.0 : (-1.0 / 1200.0)
        transform = CATransform3DTranslate(transform, totalTx, totalTy, 0)
        transform = CATransform3DScale(transform, totalScale, totalScale, 1.0)
        foregroundContainer.layer.transform = transform
        foregroundContainer.alpha = targetAlpha
        foregroundContainer.layer.shadowColor = baseline.color
        foregroundContainer.layer.shadowRadius = shadowRadius
        foregroundContainer.layer.shadowOffset = CGSize(
            width: tiltShadowOffset.x,
            height: shadowOffsetY + tiltShadowOffset.y
        )
        foregroundContainer.layer.shadowOpacity = shadowOpacity
    }

    /// Direct Plane-2 pure-GPU micro-parallax & optical shadow breathing (used by Studio 3D Ribbon Helix).
    public func applyPlane2Motion(
        translationX: CGFloat,
        translationY: CGFloat,
        scale: CGFloat = 1.0,
        alpha: CGFloat = 1.0,
        shadowRadius: CGFloat? = nil
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let baseline = baselineOpticalShadowSpec()
        if UIAccessibility.isReduceMotionEnabled {
            foregroundContainer.layer.transform = CATransform3DIdentity
            foregroundContainer.alpha = 1.0
            foregroundContainer.layer.shadowColor = baseline.color
            foregroundContainer.layer.shadowRadius = baseline.radius
            foregroundContainer.layer.shadowOffset = CGSize(width: 0, height: baseline.offsetY)
            foregroundContainer.layer.shadowOpacity = baseline.opacity
            return
        }

        let isIdentityMotion = abs(translationX) < 0.001
            && abs(translationY) < 0.001
            && abs(scale - 1.0) < 0.0005
            && abs(alpha - 1.0) < 0.0005
        if isIdentityMotion {
            foregroundContainer.layer.transform = CATransform3DIdentity
            foregroundContainer.alpha = 1.0
        } else {
            let clampedScale = min(max(scale, 0.85), 1.15)
            var transform = CATransform3DIdentity
            transform.m34 = -1.0 / 1200.0
            transform = CATransform3DTranslate(transform, translationX, translationY, 0)
            transform = CATransform3DScale(transform, clampedScale, clampedScale, 1.0)
            foregroundContainer.layer.transform = transform
            foregroundContainer.alpha = min(max(alpha, 0.0), 1.0)
        }
        foregroundContainer.layer.shadowColor = baseline.color
        foregroundContainer.layer.shadowRadius = shadowRadius ?? baseline.radius
        foregroundContainer.layer.shadowOffset = CGSize(width: 0, height: baseline.offsetY)
        foregroundContainer.layer.shadowOpacity = baseline.opacity
    }

    public func applyParallaxOffset(
        horizontalRelativeOffset clampedRel: CGFloat = 0,
        containerWidth: CGFloat = 0,
        verticalScrollOffset offsetY: CGFloat = 0
    ) {
        applyPlane2Motion(
            horizontalRelativeOffset: clampedRel,
            containerWidth: containerWidth,
            verticalScrollOffset: offsetY,
            tiltOffset: lastTiltOffset,
            tiltShadowOffset: lastTiltShadowOffset
        )
    }

    public func applyVerticalParallax(_ offsetY: CGFloat) {
        applyPlane2Motion(
            horizontalRelativeOffset: lastHorizontalRelativeOffset,
            containerWidth: lastContainerWidth,
            verticalScrollOffset: offsetY,
            tiltOffset: lastTiltOffset,
            tiltShadowOffset: lastTiltShadowOffset
        )
    }

    public func applyHorizontalParallax(_ deltaX: CGFloat) {
        let clampedDelta = min(max(deltaX, -48.0), 48.0)
        let equivalentRel: CGFloat = abs(clampedDelta) < 0.01 ? 0.0 : (-clampedDelta / 0.42)
        applyPlane2Motion(
            horizontalRelativeOffset: equivalentRel,
            containerWidth: 0.0,
            verticalScrollOffset: lastVerticalScrollOffset,
            tiltOffset: lastTiltOffset,
            tiltShadowOffset: lastTiltShadowOffset
        )
    }

    private func resetPlane2MotionStateAndLayer() {
        lastHorizontalRelativeOffset = 0
        lastContainerWidth = 0
        lastVerticalScrollOffset = 0
        lastTiltOffset = .zero
        lastTiltShadowOffset = .zero

        let baseline = baselineOpticalShadowSpec()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foregroundContainer.layer.transform = CATransform3DIdentity
        foregroundContainer.alpha = 1.0
        foregroundContainer.layer.shadowColor = baseline.color
        foregroundContainer.layer.shadowRadius = baseline.radius
        foregroundContainer.layer.shadowOffset = CGSize(width: 0, height: baseline.offsetY)
        foregroundContainer.layer.shadowOpacity = baseline.opacity
        CATransaction.commit()
    }

    public func prepareForReuse() {
        resolveTask?.cancel()
        resolveTask = nil
        activeRequestToken &+= 1
        activeNormalizedTitleKey = ""
        activeDirectLogoUrl = ""
        activeWantMotionComic = false
        activeIsAnime = false
        activeIsPrivate = false
        activeTmdbApiKey = ""
        originalLogoImage = nil
        darkBackdropLogoImage = nil
        currentLogoMetrics = nil
        currentLogoTreatment = .standard
        currentDisplayTitle = ""
        isShowingClearLogo = false
        currentArchetype = .geometricSciFiAction
        lastMeasuredWidth = 0
        logoImageView.image = nil
        logoImageView.isHidden = true
        logoImageView.layer.shadowColor = nil
        logoImageView.layer.shadowOpacity = 0
        logoImageView.layer.shadowRadius = 0
        logoImageView.layer.shadowOffset = .zero
        titleLabel.attributedText = nil
        titleLabel.text = nil
        titleLabel.isHidden = false
        titleLabel.alpha = 1.0
        accessibilityLabel = nil
        resetPlane2MotionStateAndLayer()
    }

    // MARK: - Dual Light/Dark Optical Contrast Calibration

    private struct InnerHaloSpec {
        let color: CGColor
        let radius: CGFloat
        let opacity: Float
    }

    private struct OpticalShadowSpec {
        let color: CGColor
        let radius: CGFloat
        let opacity: Float
        let offsetY: CGFloat
        let innerHalo: InnerHaloSpec?
    }

    private func activeDisplayedLogoImage() -> UIImage? {
        if isLightModeAdapted {
            return originalLogoImage
        }
        return darkBackdropLogoImage ?? originalLogoImage
    }

    private func baselineOpticalShadowSpec() -> OpticalShadowSpec {
        guard isLightModeAdapted else {
            if isShowingClearLogo {
                switch currentLogoTreatment {
                case .monochromeDarkInvert:
                    return OpticalShadowSpec(
                        color: UIColor.black.cgColor,
                        radius: 12.0,
                        opacity: 0.62,
                        offsetY: 4.0,
                        innerHalo: nil
                    )
                case .darkColorBoostAndGlow:
                    // Dual-layer soft white edge optical glow over dark cinema backdrop
                    return OpticalShadowSpec(
                        color: UIColor(white: 1.0, alpha: 1.0).cgColor,
                        radius: 11.5,
                        opacity: 0.55,
                        offsetY: 0.0,
                        innerHalo: InnerHaloSpec(
                            color: UIColor(white: 1.0, alpha: 1.0).cgColor,
                            radius: 2.4,
                            opacity: 0.76
                        )
                    )
                case .standard:
                    break
                }
            }
            return OpticalShadowSpec(
                color: UIColor.black.cgColor,
                radius: 12.0,
                opacity: 0.54,
                offsetY: 4.0,
                innerHalo: nil
            )
        }

        if isShowingClearLogo {
            let lum: CGFloat
            if let metrics = currentLogoMetrics {
                lum = metrics.averageLuminance
            } else if let cg = (originalLogoImage ?? logoImageView.image)?.cgImage {
                lum = Self.analyzeLogoColorMetrics(cgImage: cg).averageLuminance
            } else {
                lum = 0.5
            }
            if lum >= 0.72 {
                // Bright/white transparent PNG ClearLogo over Light background: soft dark optical halo
                return OpticalShadowSpec(
                    color: UIColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0).cgColor,
                    radius: 8.5,
                    opacity: 0.88,
                    offsetY: 2.0,
                    innerHalo: InnerHaloSpec(
                        color: UIColor.black.cgColor,
                        radius: 2.2,
                        opacity: 0.74
                    )
                )
            }
            return OpticalShadowSpec(
                color: UIColor.black.cgColor,
                radius: 7.0,
                opacity: 0.68,
                offsetY: 2.0,
                innerHalo: nil
            )
        }

        // Light mode dark-ink fallback text: crisp understated elevation shadow
        return OpticalShadowSpec(
            color: UIColor.black.cgColor,
            radius: 4.0,
            opacity: 0.14,
            offsetY: 1.5,
            innerHalo: nil
        )
    }

    private func applyOpticalShadowForCurrentTheme() {
        let spec = baselineOpticalShadowSpec()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foregroundContainer.layer.shadowColor = spec.color
        foregroundContainer.layer.shadowRadius = spec.radius
        foregroundContainer.layer.shadowOpacity = spec.opacity
        foregroundContainer.layer.shadowOffset = CGSize(
            width: lastTiltShadowOffset.x,
            height: spec.offsetY + lastTiltShadowOffset.y
        )
        if let halo = spec.innerHalo {
            logoImageView.layer.shadowColor = halo.color
            logoImageView.layer.shadowRadius = halo.radius
            logoImageView.layer.shadowOpacity = halo.opacity
            logoImageView.layer.shadowOffset = .zero
        } else {
            logoImageView.layer.shadowColor = nil
            logoImageView.layer.shadowRadius = 0
            logoImageView.layer.shadowOpacity = 0
            logoImageView.layer.shadowOffset = .zero
        }
        CATransaction.commit()
    }

    private func refreshThemeContrastAppearance() {
        if isShowingClearLogo {
            if let swappedImage = activeDisplayedLogoImage() {
                logoImageView.image = swappedImage
            }
            applyOpticalShadowForCurrentTheme()
        } else if !currentDisplayTitle.isEmpty {
            let effectiveWidth = bounds.width > 40 ? min(bounds.width, configuredMaxWidth) : configuredMaxWidth
            updateFallbackTitleLayout(title: currentDisplayTitle, availableWidth: effectiveWidth)
        } else {
            applyOpticalShadowForCurrentTheme()
        }
    }

    // MARK: - Clearlogo Application

    private func applyClearLogoPayload(
        _ payload: CinemaDecodedLogoCacheStore.DecodedLogoPayload,
        animated: Bool
    ) {
        isShowingClearLogo = true
        originalLogoImage = payload.originalImage
        darkBackdropLogoImage = payload.darkBackdropImage
        currentLogoMetrics = payload.metrics
        currentLogoTreatment = payload.treatment
        applyOpticalShadowForCurrentTheme()

        let displayedImage = activeDisplayedLogoImage() ?? payload.originalImage
        let aspect = max(displayedImage.size.width / max(displayedImage.size.height, 1.0), 0.5)
        let targetWidth = min(bounds.width > 40 ? bounds.width : configuredMaxWidth, configuredMaxWidth)
        let naturalHeight = targetWidth / aspect
        let nextHeight = min(configuredMaxHeight, max(44.0, ceil(naturalHeight)))
        updateFittedHeightIfNeeded(nextHeight)

        let commitImages = {
            self.logoImageView.layer.removeAllAnimations()
            self.titleLabel.layer.removeAllAnimations()
            self.logoImageView.image = displayedImage
            self.logoImageView.isHidden = false
            self.logoImageView.alpha = 1.0
            self.titleLabel.isHidden = true
            self.titleLabel.alpha = 0.0
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            logoImageView.layer.removeAllAnimations()
            titleLabel.layer.removeAllAnimations()
            logoImageView.image = displayedImage
            logoImageView.alpha = 0.0
            logoImageView.isHidden = false
            setNeedsLayout()
            layoutIfNeeded()

            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction],
                animations: {
                    self.logoImageView.alpha = 1.0
                    self.titleLabel.alpha = 0.0
                },
                completion: { finished in
                    guard finished, self.isShowingClearLogo else { return }
                    self.titleLabel.isHidden = true
                }
            )
        } else {
            commitImages()
        }
    }

    // MARK: - Single-Layer Adaptive Bold Fallback Title (28–32pt)

    private static func classifyArchetype(for video: CmsVideo) -> TypographyArchetype {
        let corpus = "\(video.tag) \(video.remarks) \(video.description)"
        guard !corpus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .geometricSciFiAction
        }

        var serifHits = 0
        for kw in serifDramaKeywords where corpus.contains(kw) {
            serifHits += 1
        }
        var sciFiHits = 0
        for kw in geometricSciFiActionKeywords where corpus.contains(kw) {
            sciFiHits += 1
        }

        if serifHits > sciFiHits {
            return .serifDrama
        }
        if sciFiHits > serifHits {
            return .geometricSciFiAction
        }
        return .geometricSciFiAction
    }

    private static func makeFallbackFont(
        pointSize: CGFloat,
        archetype: TypographyArchetype
    ) -> UIFont {
        switch archetype {
        case .serifDrama:
            let base = UIFont.systemFont(ofSize: pointSize, weight: .bold)
            if let serifDescriptor = base.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: serifDescriptor, size: pointSize)
            }
            return base
        case .geometricSciFiAction:
            return UIFont.systemFont(ofSize: pointSize, weight: .heavy)
        }
    }

    private func updateFallbackTitleLayout(
        title: String,
        availableWidth: CGFloat,
        fromLayoutSubviews: Bool = false
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            titleLabel.text = nil
            updateFittedHeightIfNeeded(40.0)
            return
        }

        let maxW = max(140.0, availableWidth)
        let maxH = max(44.0, configuredMaxHeight)
        lastMeasuredWidth = maxW

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = configuredAlignment
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.lineSpacing = (currentArchetype == .serifDrama) ? 2.5 : 2.0

        let useLightSurfaceInk = isLightModeAdapted
        let inkColor: UIColor = useLightSurfaceInk ? MarcoColors.primaryText : .white

        // Crisp close-range contact shadow complementing foregroundContainer's broader ambient optical glow.
        let contactShadow = NSShadow()
        if useLightSurfaceInk {
            contactShadow.shadowColor = UIColor.black.withAlphaComponent(0.14)
            contactShadow.shadowOffset = CGSize(width: 0, height: 1.0)
            contactShadow.shadowBlurRadius = 2.0
        } else {
            contactShadow.shadowColor = UIColor.black.withAlphaComponent(0.72)
            contactShadow.shadowOffset = CGSize(width: 0, height: 1.5)
            contactShadow.shadowBlurRadius = 3.0
        }

        let tracking: CGFloat = (currentArchetype == .serifDrama) ? 0.55 : 0.20

        // Pick archetype-styled display title spanning configured max -> min point sizes (with iPad Regular 38–44pt steps)
        let maxPt = max(preferredFallbackMaxFontSize, minimumFallbackFontSize)
        let minPt = max(14.0, min(minimumFallbackFontSize, maxPt))
        let baseCandidates: [CGFloat] = [maxPt, 44, 42, 40, 38, 36, 34, 32, 30, 29, 28, 26, 24, minPt]
        var preferredSizes: [CGFloat] = []
        for pt in baseCandidates {
            let clamped = min(max(pt, minPt), maxPt)
            if !preferredSizes.contains(where: { abs($0 - clamped) < 0.01 }) {
                preferredSizes.append(clamped)
            }
        }
        preferredSizes.sort(by: >)

        var chosenFont = Self.makeFallbackFont(pointSize: preferredSizes.first ?? 28, archetype: currentArchetype)
        var chosenMeasured = CGRect(x: 0, y: 0, width: maxW, height: 42)
        var chosenAttr = NSAttributedString(string: cleanTitle)

        for pt in preferredSizes {
            let font = Self.makeFallbackFont(pointSize: pt, archetype: currentArchetype)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: inkColor,
                .paragraphStyle: paragraph,
                .kern: tracking,
                .shadow: contactShadow,
            ]
            let attr = NSAttributedString(string: cleanTitle, attributes: attrs)
            let measured = attr.boundingRect(
                with: CGSize(width: maxW, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            let twoLineCap = font.lineHeight * 2.15 + paragraph.lineSpacing + 2.0
            chosenFont = font
            chosenMeasured = measured
            chosenAttr = attr
            if measured.height <= min(maxH, twoLineCap) {
                break
            }
        }

        titleLabel.font = chosenFont
        titleLabel.textColor = inkColor
        titleLabel.textAlignment = configuredAlignment
        titleLabel.attributedText = chosenAttr
        applyOpticalShadowForCurrentTheme()

        let targetHeight = min(maxH, max(40.0, ceil(chosenMeasured.height) + 4.0))
        updateFittedHeightIfNeeded(targetHeight)
        if !fromLayoutSubviews {
            setNeedsLayout()
        }
    }

    private func updateFittedHeightIfNeeded(_ newHeight: CGFloat) {
        if abs(fittedHeight - newHeight) > 0.5 {
            fittedHeight = newHeight
            invalidateIntrinsicContentSize()
        }
    }
}
