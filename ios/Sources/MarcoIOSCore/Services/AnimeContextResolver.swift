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

// MARK: - Anime Context Input & Decision

/// Structured metadata input for distinguishing standard anime (`an1`) from motion comics (`mc1`)
/// and live-action works (`mc0`). Strictly UIKit-free for macOS 13+ and iOS 14.0+ compilation.
public struct AnimeContextInput: Equatable, Sendable {
    public var title: String
    public var originalTitle: String
    public var tag: String
    public var area: String
    public var remarks: String
    public var description: String
    public var sourceName: String
    public var tmdbOriginalLanguage: String?
    public var tmdbGenreIds: [Int]
    public var explicitMotionComic: Bool?

    public init(
        title: String,
        originalTitle: String = "",
        tag: String = "",
        area: String = "",
        remarks: String = "",
        description: String = "",
        sourceName: String = "",
        tmdbOriginalLanguage: String? = nil,
        tmdbGenreIds: [Int] = [],
        explicitMotionComic: Bool? = nil
    ) {
        self.title = title
        self.originalTitle = originalTitle
        self.tag = tag
        self.area = area
        self.remarks = remarks
        self.description = description
        self.sourceName = sourceName
        self.tmdbOriginalLanguage = tmdbOriginalLanguage
        self.tmdbGenreIds = tmdbGenreIds
        self.explicitMotionComic = explicitMotionComic
    }
}

/// Deterministic work-form and anime-routing decision with cache key isolation suffix.
public struct AnimeContextDecision: Equatable, Sendable {
    public let isMotionComic: Bool
    public let isAnime: Bool
    public let isJapaneseAnime: Bool
    public let cacheIsolationSuffix: String

    public init(
        isMotionComic: Bool,
        isAnime: Bool,
        isJapaneseAnime: Bool,
        cacheIsolationSuffix: String
    ) {
        self.isMotionComic = isMotionComic
        self.isAnime = isAnime
        self.isJapaneseAnime = isJapaneseAnime
        self.cacheIsolationSuffix = cacheIsolationSuffix
    }
}

/// Resolves whether a media item should route through the dedicated Anime artwork pipeline (`an1`)
/// while enforcing strict mutual exclusion with Dynamic/Motion Comics (`mc1`):
/// whenever `isMotionComic == true`, `isAnime` is guaranteed to be `false`.
public enum AnimeContextResolver {
    private static let strongAnimeCjkCues: [String] = [
        "动漫", "番剧", "动画", "日漫", "国漫", "新番",
        "剧场版动画", "tv动画", "日本动漫", "国产动漫", "欧美动漫",
        "剧场版动漫", "番外动画", "日本动画", "国产动画", "泡面番",
        "追番", "b站番剧",
    ]

    private static let strongAnimeAsciiRegex = try! NSRegularExpression(
        pattern: #"\b(?:ova|oad|anime|donghua|animation|bangumi)\b"#,
        options: [.caseInsensitive]
    )

    private static let liveActionExclusionCues: [String] = [
        "真人版", "漫改真人", "真人剧", "真人电影",
        "综艺", "纪录片", "真人秀", "脱口秀",
        "live action", "live-action", "documentary", "variety",
    ]

    private static let liveActionDramaCuesForKana: [String] = [
        "日剧", "韩剧", "美剧", "英剧", "泰剧", "港剧", "台剧",
        "国产剧", "电视剧", "连续剧", "真人", "综艺", "纪录片",
    ]

    private static let softAnimeKanaContextCues: [String] = [
        "剧场版", "番", "声优", "二次元", "轻小说", "漫改",
        "漫画", "哔哩哔哩", "bilibili", "b站", "bgm", "tv版",
        "制作委员会", "作画", "监督",
    ]

    private static let softAnimeKanaAsciiRegex = try! NSRegularExpression(
        pattern: #"\b(?:cv|oav|sp)\b"#,
        options: [.caseInsensitive]
    )

    private static let animeEpisodeHuaRegex = try! NSRegularExpression(
        pattern: #"(?:第\s*\d+\s*话|全\s*\d+\s*话|更新至\s*\d+\s*话|更至\s*\d+\s*话|\d+\s*话全)"#,
        options: []
    )

    private static let japaneseRegionCues: [String] = [
        "日本", "日漫", "日语", "日本动漫", "日本动画", "japan", "japanese",
    ]

    private static let japaneseCodeRegex = try! NSRegularExpression(
        pattern: #"\bjp\b"#,
        options: [.caseInsensitive]
    )

    private static let chineseDonghuaRegionCues: [String] = [
        "国漫", "国产动漫", "国产动画", "中国大陆", "中国", "国产", "内地", "大陆",
    ]

    /// Produces the deterministic work-form + anime cache isolation suffix:
    /// - Motion comic (`wantMotionComic == true`): `"mc1"` (strictly NEVER `an1`)
    /// - Standard anime (`!wantMotionComic && isAnime`): `"mc0|an1"`
    /// - Standard non-anime: `"mc0"` (preserves 100% compatibility with existing cache keys)
    public static func cacheKeySuffix(wantMotionComic: Bool, isAnime: Bool) -> String {
        if wantMotionComic {
            return "mc1"
        }
        return isAnime ? "mc0|an1" : "mc0"
    }

    /// Returns `true` if `text` contains any Japanese Hiragana, Katakana, or halfwidth Katakana scalar.
    public static func containsJapaneseKana(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v)
                || (0x30A0...0x30FF).contains(v)
                || (0xFF66...0xFF9D).contains(v)
            {
                return true
            }
        }
        return false
    }

    /// Resolves anime context from structured metadata, checking motion-comic (`mc1`) first.
    public static func resolve(_ input: AnimeContextInput) -> AnimeContextDecision {
        // Step 1: STRICT separation from dynamic / motion comics (`mc1`).
        let mcExtra = "\(input.originalTitle) \(input.tag) \(input.remarks) \(input.sourceName)"
        let isMotionComic = (input.explicitMotionComic == true)
            || SeriesScraperService.isMotionComicText(input.title, extraContext: mcExtra)
        if isMotionComic {
            return AnimeContextDecision(
                isMotionComic: true,
                isAnime: false,
                isJapaneseAnime: false,
                cacheIsolationSuffix: cacheKeySuffix(wantMotionComic: true, isAnime: false)
            )
        }

        // Step 2: Check explicit animation tag / TMDB Animation genre (16).
        let hasTmdbAnimationGenre = input.tmdbGenreIds.contains(16)
        let hasExplicitAnimationTag = hasTmdbAnimationGenre || containsStrongAnimeCue(in: input.tag)

        // Step 3: Check live-action exclusion cues when no explicit animation tag is present.
        let fullCorpus = "\(input.title) \(input.originalTitle) \(input.tag) \(input.remarks) \(input.description) \(input.sourceName)"
        let hasLiveActionCue = containsLiveActionCue(in: fullCorpus)
        if hasLiveActionCue && !hasExplicitAnimationTag {
            return AnimeContextDecision(
                isMotionComic: false,
                isAnime: false,
                isJapaneseAnime: false,
                cacheIsolationSuffix: cacheKeySuffix(wantMotionComic: false, isAnime: false)
            )
        }

        // Step 4: Detect anime from explicit animation tag, strong anime cues, or Kana + anime context.
        let primaryCorpus = "\(input.title) \(input.originalTitle) \(input.tag) \(input.area) \(input.remarks) \(input.sourceName)"
        let hasStrongAnimeCue = hasExplicitAnimationTag
            || containsStrongAnimeCue(in: primaryCorpus)
            || containsStrongAnimeCue(in: input.description)

        let titleHasKana = containsJapaneseKana(input.title) || containsJapaneseKana(input.originalTitle)
        let hasKanaAnimeContext: Bool
        if titleHasKana {
            let metaCorpus = "\(input.tag) \(input.area) \(input.remarks) \(input.description) \(input.sourceName)"
            let lowerMeta = metaCorpus.lowercased()
            let blockedByDramaCue = liveActionDramaCuesForKana.contains { lowerMeta.contains($0) }
            if blockedByDramaCue {
                hasKanaAnimeContext = false
            } else {
                hasKanaAnimeContext = containsSoftAnimeKanaContext(in: "\(input.title) \(metaCorpus)")
            }
        } else {
            hasKanaAnimeContext = false
        }

        let isAnime = hasStrongAnimeCue || hasKanaAnimeContext
        guard isAnime else {
            return AnimeContextDecision(
                isMotionComic: false,
                isAnime: false,
                isJapaneseAnime: false,
                cacheIsolationSuffix: cacheKeySuffix(wantMotionComic: false, isAnime: false)
            )
        }

        // Step 5: Classify Japanese anime signal for language-priority & ja-JP OCR hints.
        let normLang = (input.tmdbOriginalLanguage ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let baseLang = normLang.split(separator: "-").first.map(String.init) ?? normLang
        let regionCorpus = "\(input.area) \(input.tag) \(input.remarks) \(input.sourceName)".lowercased()
        let hasExplicitJapaneseRegion = japaneseRegionCues.contains { regionCorpus.contains($0) }
            || matches(japaneseCodeRegex, in: regionCorpus)
        let hasChineseDonghuaCue = chineseDonghuaRegionCues.contains { regionCorpus.contains($0) }
        let isJapaneseAnime: Bool
        if baseLang == "ja" || titleHasKana || hasExplicitJapaneseRegion {
            isJapaneseAnime = true
        } else if baseLang == "zh" || baseLang == "cn" || hasChineseDonghuaCue {
            isJapaneseAnime = false
        } else {
            isJapaneseAnime = false
        }

        return AnimeContextDecision(
            isMotionComic: false,
            isAnime: true,
            isJapaneseAnime: isJapaneseAnime,
            cacheIsolationSuffix: cacheKeySuffix(wantMotionComic: false, isAnime: true)
        )
    }

    /// Resolves anime context from a `CmsVideo` and optional `SeriesScrapeOverride` + TMDB metadata.
    public static func resolve(
        video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        tmdbOriginalLanguage: String? = nil,
        tmdbGenreIds: [Int] = []
    ) -> AnimeContextDecision {
        let isMc = SeriesScraperService.isMotionComic(video: video, override: override)
        let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveTitle = !overrideTitle.isEmpty ? overrideTitle : video.title
        let altTitle = (!overrideTitle.isEmpty && overrideTitle != video.title) ? video.title : ""
        let input = AnimeContextInput(
            title: effectiveTitle,
            originalTitle: altTitle,
            tag: video.tag,
            area: video.area,
            remarks: video.remarks,
            description: !video.description.isEmpty ? video.description : (override?.synopsis ?? ""),
            sourceName: override?.source ?? "",
            tmdbOriginalLanguage: tmdbOriginalLanguage,
            tmdbGenreIds: tmdbGenreIds,
            explicitMotionComic: isMc ? true : nil
        )
        return resolve(input)
    }

    /// Convenience overload resolving anime context from lightweight title / metadata strings.
    public static func resolve(
        title: String,
        tag: String? = nil,
        area: String? = nil,
        remarks: String? = nil,
        originalTitle: String? = nil,
        wantMotionComic: Bool? = nil
    ) -> AnimeContextDecision {
        let input = AnimeContextInput(
            title: title,
            originalTitle: originalTitle ?? "",
            tag: tag ?? "",
            area: area ?? "",
            remarks: remarks ?? "",
            explicitMotionComic: wantMotionComic
        )
        return resolve(input)
    }

    // MARK: - Private Cue Matchers

    private static func containsStrongAnimeCue(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if strongAnimeCjkCues.contains(where: { lower.contains($0) }) {
            return true
        }
        return matches(strongAnimeAsciiRegex, in: lower)
    }

    private static func containsLiveActionCue(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        return liveActionExclusionCues.contains(where: { lower.contains($0) })
    }

    private static func containsSoftAnimeKanaContext(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if softAnimeKanaContextCues.contains(where: { lower.contains($0) }) {
            return true
        }
        if matches(softAnimeKanaAsciiRegex, in: lower) {
            return true
        }
        return matches(animeEpisodeHuaRegex, in: lower)
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}

// MARK: - Anime Poster Channel Priority & ~1.2s Selection Window

/// Authoritative anime poster channel priority tiers (strictly descending rank):
/// `bilibiliSeason (600)` > `tmdb (500)` > `bangumi (400)` > `douban (300)` > `iqiyi (200)` > `tencent (100)`.
public enum AnimePosterChannel: String, CaseIterable, Equatable, Hashable, Sendable {
    case bilibiliSeason
    case tmdb
    case bangumi
    case douban
    case iqiyi
    case tencent

    public var priorityRank: Int {
        switch self {
        case .bilibiliSeason:
            return 600
        case .tmdb:
            return 500
        case .bangumi:
            return 400
        case .douban:
            return 300
        case .iqiyi:
            return 200
        case .tencent:
            return 100
        }
    }
}

/// Concurrent bounded-window priority selector for anime posters:
/// - Launches all channel fetch closures concurrently in a single `TaskGroup`.
/// - Returns immediately with zero extra wait if `.bilibiliSeason` succeeds OR once no pending
///   channel has a higher `priorityRank` than the best valid candidate already received.
/// - Otherwise collects valid candidates during the `windowSeconds` (~1.2s) priority window,
///   then cancels slower tasks and returns the highest-rank winner.
/// - If nothing arrives before the window expires, keeps awaiting until the first valid candidate
///   arrives (or all channels finish returning `nil`).
public struct AnimePosterSelectionWindow: Sendable {
    public static let defaultWindowSeconds: TimeInterval = 1.2

    public let windowSeconds: TimeInterval

    public init(windowSeconds: TimeInterval = Self.defaultWindowSeconds) {
        self.windowSeconds = max(0.0, windowSeconds)
    }

    public func selectBest<T: Sendable>(
        channels: [(AnimePosterChannel, @Sendable () async -> T?)]
    ) async -> (channel: AnimePosterChannel, value: T)? {
        await Self.selectBest(windowSeconds: windowSeconds, channels: channels)
    }

    private enum SelectionEvent<Value: Sendable>: Sendable {
        case channel(index: Int, channel: AnimePosterChannel, value: Value?)
        case windowExpired
    }

    public static func selectBest<T: Sendable>(
        windowSeconds: TimeInterval = 1.2,
        channels: [(AnimePosterChannel, @Sendable () async -> T?)]
    ) async -> (channel: AnimePosterChannel, value: T)? {
        guard !channels.isEmpty, !Task.isCancelled else { return nil }
        let clampedWindow = max(0.0, windowSeconds)

        return await withTaskGroup(of: SelectionEvent<T>.self) { group in
            for (index, entry) in channels.enumerated() {
                let channel = entry.0
                let fetcher = entry.1
                group.addTask {
                    let result = await fetcher()
                    return .channel(index: index, channel: channel, value: result)
                }
            }

            if clampedWindow > 0.0 {
                let windowNanos = UInt64(clampedWindow * 1_000_000_000)
                group.addTask {
                    try? await Task.sleep(nanoseconds: windowNanos)
                    return .windowExpired
                }
            }

            var pendingRanksByIndex: [Int: Int] = [:]
            pendingRanksByIndex.reserveCapacity(channels.count)
            for (index, entry) in channels.enumerated() {
                pendingRanksByIndex[index] = entry.0.priorityRank
            }

            var windowHasExpired = (clampedWindow <= 0.0)
            var best: (channel: AnimePosterChannel, value: T)?

            for await event in group {
                if Task.isCancelled {
                    group.cancelAll()
                    return nil
                }

                switch event {
                case .channel(let index, let channel, let value):
                    pendingRanksByIndex.removeValue(forKey: index)

                    if let valid = value {
                        if best == nil || channel.priorityRank > best!.channel.priorityRank {
                            best = (channel, valid)
                        }
                        if channel == .bilibiliSeason {
                            group.cancelAll()
                            return (channel, valid)
                        }
                    }

                    if let currentBest = best {
                        let highestRemainingRank = pendingRanksByIndex.values.max() ?? Int.min
                        if windowHasExpired || highestRemainingRank <= currentBest.channel.priorityRank {
                            group.cancelAll()
                            return currentBest
                        }
                    }

                    if pendingRanksByIndex.isEmpty {
                        group.cancelAll()
                        return best
                    }

                case .windowExpired:
                    windowHasExpired = true
                    if let currentBest = best {
                        group.cancelAll()
                        return currentBest
                    }
                    if pendingRanksByIndex.isEmpty {
                        group.cancelAll()
                        return nil
                    }
                }
            }

            group.cancelAll()
            return best
        }
    }
}

// MARK: - Tencent Anime Vertical Poster Width & Vision Promo Badge Verifier

/// Pure CoreGraphics + Apple Vision verifier for Tencent Video vertical anime posters (UIKit-free):
/// - Rejects vertical posters narrower than `1200px` (`width >= 1200 && height > width`).
/// - Rejects posters stamped with platform promo badges (`腾讯视频`, `独播`, `全网独播`, `会员`,
///   `VIP`, `更新至`, `更至`, `每周`, `周更`, `极光TV`, `抢先看`, `限时免费`, `超前点播`, `定档`, `倒计时`).
public enum TencentAnimePosterBadgeVerifier {
    public static let minimumAnimePortraitWidth: Int = 1200

    public static let promoBadgeKeywords: [String] = [
        "腾讯视频", "独播", "全网独播", "会员", "vip",
        "更新至", "更至", "每周", "周更", "极光tv",
        "抢先看", "限时免费", "超前点播", "定档", "倒计时",
    ]

    private static let vipStandaloneRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z])vip(?![a-z])"#,
        options: [.caseInsensitive]
    )

    /// Returns `true` when decoded vertical anime poster dimensions satisfy `pixelWidth >= 1200 && pixelHeight > pixelWidth`.
    public static func meetsAnimeVerticalWidthGate(pixelWidth: Int, pixelHeight: Int) -> Bool {
        pixelWidth >= minimumAnimePortraitWidth && pixelHeight > pixelWidth
    }

    /// Case-insensitive, Traditional-to-Simplified & whitespace-normalized check for Tencent promo badge text.
    public static func containsPromoBadgeText(_ recognizedLines: [String]) -> Bool {
        guard !recognizedLines.isEmpty else { return false }

        let normalizedLines = recognizedLines.map(normalizeBadgeText).filter { !$0.isEmpty }
        guard !normalizedLines.isEmpty else { return false }

        let combined = normalizedLines.joined(separator: " ")
        let compactCombined = removeWhitespaceAndDelimiters(combined)

        for rawKeyword in promoBadgeKeywords {
            let normKeyword = removeWhitespaceAndDelimiters(normalizeBadgeText(rawKeyword))
            guard !normKeyword.isEmpty else { continue }

            if normKeyword == "vip" {
                for line in normalizedLines {
                    let nsRange = NSRange(line.startIndex..., in: line)
                    if vipStandaloneRegex.firstMatch(in: line, options: [], range: nsRange) != nil {
                        return true
                    }
                }
                let combinedRange = NSRange(combined.startIndex..., in: combined)
                if vipStandaloneRegex.firstMatch(in: combined, options: [], range: combinedRange) != nil {
                    return true
                }
            } else {
                if compactCombined.contains(normKeyword) {
                    return true
                }
                for line in normalizedLines {
                    if removeWhitespaceAndDelimiters(line).contains(normKeyword) {
                        return true
                    }
                }
            }
        }
        return false
    }

    #if canImport(CoreGraphics)
    /// Verifies that a Tencent vertical anime poster satisfies `width >= 1200 && height > width`
    /// and contains no Vision-detected platform promo badges (`腾讯视频`, `独播`, `VIP`, `更新至`, etc.).
    public static func isCleanTencentAnimeVerticalPoster(cgImage: CGImage) -> Bool {
        guard meetsAnimeVerticalWidthGate(pixelWidth: cgImage.width, pixelHeight: cgImage.height) else {
            return false
        }
        #if canImport(Vision)
        let width = cgImage.width
        let height = cgImage.height

        // Inspect top 24% & bottom 24% bands at full native resolution first so small corner badges
        // (e.g. top-right "腾讯视频 / 独播 / VIP" or bottom "更新至XX集") stay razor-sharp for OCR.
        let bandHeight = max(64, min(height, Int((Double(height) * 0.24).rounded())))
        let topRect = CGRect(x: 0, y: 0, width: width, height: bandHeight)
        if let topStrip = cgImage.cropping(to: topRect) {
            let topLines = recognizeBadgeLines(in: topStrip)
            if containsPromoBadgeText(topLines) {
                return false
            }
        }

        let bottomY = max(0, height - bandHeight)
        let bottomRect = CGRect(x: 0, y: bottomY, width: width, height: height - bottomY)
        if let bottomStrip = cgImage.cropping(to: bottomRect) {
            let bottomLines = recognizeBadgeLines(in: bottomStrip)
            if containsPromoBadgeText(bottomLines) {
                return false
            }
        }

        // Full-frame pass (downsampled to <= 1024px) catches centered promo overlays such as "定档" / "倒计时".
        let fullTarget = downsampleForBadgeOcr(cgImage: cgImage, maxDimension: 1024) ?? cgImage
        let fullLines = recognizeBadgeLines(in: fullTarget)
        if containsPromoBadgeText(fullLines) {
            return false
        }
        return true
        #else
        return true
        #endif
    }
    #endif

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// Convenience data-level verifier checking original pixel dimensions before decoding full image.
    public static func isCleanTencentAnimeVerticalPoster(imageData: Data) -> Bool {
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil)
        else {
            return false
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if w > 0, h > 0, !meetsAnimeVerticalWidthGate(pixelWidth: w, pixelHeight: h) {
                return false
            }
        }
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return false
        }
        return isCleanTencentAnimeVerticalPoster(cgImage: cgImage)
    }
    #endif

    // MARK: - Private Vision & Normalization Helpers

    private static func normalizeBadgeText(_ raw: String) -> String {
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

    private static func removeWhitespaceAndDelimiters(_ text: String) -> String {
        let stripSet = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "·•|｜/\\-–—_.:：,，!！?？()（）[]【】「」『』")
        )
        return String(text.unicodeScalars.filter { !stripSet.contains($0) })
    }

    #if canImport(CoreGraphics) && canImport(Vision)
    private static func recognizeBadgeLines(in cgImage: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        // Apple Vision requires `.accurate` for Chinese (`zh-Hans` / `zh-Hant`) recognition.
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        #if targetEnvironment(simulator) || os(macOS)
        request.usesCPUOnly = true
        #endif

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        let observations: [VNRecognizedTextObservation] = request.results ?? []
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func downsampleForBadgeOcr(cgImage: CGImage, maxDimension: Int) -> CGImage? {
        let srcW = cgImage.width
        let srcH = cgImage.height
        let longest = max(srcW, srcH)
        guard longest > maxDimension, srcW > 0, srcH > 0 else {
            return cgImage
        }
        let scale = Double(maxDimension) / Double(longest)
        let dstW = max(1, Int((Double(srcW) * scale).rounded()))
        let dstH = max(1, Int((Double(srcH) * scale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: dstW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return ctx.makeImage()
    }
    #endif
}
