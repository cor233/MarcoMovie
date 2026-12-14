// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

public struct ParsedEpisodeBadges: Equatable, Hashable, Sendable {
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let resolution: String
    public let hdrBadge: String
    public let audioBadge: String
    public let codecBadge: String
    public let isDolbyVision: Bool

    public init(
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        resolution: String = "",
        hdrBadge: String = "",
        audioBadge: String = "",
        codecBadge: String = "",
        isDolbyVision: Bool = false
    ) {
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.resolution = resolution
        self.hdrBadge = hdrBadge
        self.audioBadge = audioBadge
        self.codecBadge = codecBadge
        self.isDolbyVision = isDolbyVision
    }
}

/// Public metadata search candidate returned by Douban Rexxar, Bangumi, and Bilibili PGC.
public struct SeriesMetadataCandidate: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(source):\(subjectId)" }
    public let source: String
    public let subjectId: String
    public let title: String
    public let subtitle: String
    public let year: String
    public let isTv: Bool
    public let isMotionComic: Bool
    public let mediaBadge: String
    public let posterUrl: String
    public let backdropUrl: String
    public let synopsis: String
    public let rating: Double?
    public let episodeCount: Int?

    public init(
        source: String,
        subjectId: String,
        title: String,
        subtitle: String = "",
        year: String = "",
        isTv: Bool = true,
        isMotionComic: Bool = false,
        mediaBadge: String = "",
        posterUrl: String = "",
        backdropUrl: String = "",
        synopsis: String = "",
        rating: Double? = nil,
        episodeCount: Int? = nil
    ) {
        self.source = source
        self.subjectId = subjectId
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.isTv = isTv
        self.isMotionComic = isMotionComic
        self.mediaBadge = mediaBadge
        self.posterUrl = posterUrl
        self.backdropUrl = backdropUrl
        self.synopsis = synopsis
        self.rating = rating
        self.episodeCount = episodeCount
    }
}

/// Broad media work form used to prevent cross-medium mismatches (especially
/// separating `动态漫画 / 动态漫` from regular 3D/2D `动漫 / 动画` and live-action
/// dramas, plus rejecting audio books, recaps, and games).
public enum MediaWorkForm: String, Codable, Hashable, Sendable {
    case standard
    case motionComic
    case audioBook
    case recap
    case game
}

/// Confidence/resolution state for a single scraped episode item.
public enum EpisodeRecognitionStatus: String, Codable, Hashable, Sendable {
    /// Explicitly confirmed by the user (highest priority).
    case confirmed
    /// Cleanly recognized from structured metadata, container tags, or explicit filename/directory markers.
    case autoMatched
    /// Recognized as trailer / preview / SP / OVA / episode 0 special.
    case special
    /// Insufficient or conflicting evidence — must display `待确认` and never auto-bind by list position.
    case needsConfirmation
}

/// Result of scraping an individual episode filename/label within a `CmsLine`.
public struct ScrapedEpisodeInfo: Codable, Hashable, Sendable {
    public var originalIndex: Int
    public var rawName: String
    public var originalFileName: String
    public var stableKey: String
    public var seasonNumber: Int?
    public var rawEpisodeNumber: Int?
    public var endEpisodeNumber: Int?
    public var effectiveEpisodeNumber: Int?
    public var isSpecial: Bool
    public var specialTag: String
    public var partTag: String
    public var dateKey: String
    public var qualityTag: String
    public var displayLabel: String
    public var confidence: Double
    public var hasManualOverride: Bool
    public var status: EpisodeRecognitionStatus
    public var evidenceSource: String
    public var evidenceDetails: [String]
    public var hasConflict: Bool
    public var recognizedWorkTitle: String
    public var suggestedSeasonNumber: Int?
    public var suggestedEpisodeNumber: Int?

    public init(
        originalIndex: Int,
        rawName: String,
        originalFileName: String = "",
        stableKey: String = "",
        seasonNumber: Int? = nil,
        rawEpisodeNumber: Int? = nil,
        endEpisodeNumber: Int? = nil,
        effectiveEpisodeNumber: Int? = nil,
        isSpecial: Bool = false,
        specialTag: String = "",
        partTag: String = "",
        dateKey: String = "",
        qualityTag: String = "",
        displayLabel: String,
        confidence: Double = 0.0,
        hasManualOverride: Bool = false,
        status: EpisodeRecognitionStatus = .autoMatched,
        evidenceSource: String = "",
        evidenceDetails: [String] = [],
        hasConflict: Bool = false,
        recognizedWorkTitle: String = "",
        suggestedSeasonNumber: Int? = nil,
        suggestedEpisodeNumber: Int? = nil
    ) {
        self.originalIndex = originalIndex
        self.rawName = rawName
        self.originalFileName = originalFileName
        self.stableKey = stableKey
        self.seasonNumber = seasonNumber
        self.rawEpisodeNumber = rawEpisodeNumber
        self.endEpisodeNumber = endEpisodeNumber
        self.effectiveEpisodeNumber = effectiveEpisodeNumber
        self.isSpecial = isSpecial
        self.specialTag = specialTag
        self.partTag = partTag
        self.dateKey = dateKey
        self.qualityTag = qualityTag
        self.displayLabel = displayLabel
        self.confidence = confidence
        self.hasManualOverride = hasManualOverride
        self.status = status
        self.evidenceSource = evidenceSource
        self.evidenceDetails = evidenceDetails
        self.hasConflict = hasConflict
        self.recognizedWorkTitle = recognizedWorkTitle
        self.suggestedSeasonNumber = suggestedSeasonNumber
        self.suggestedEpisodeNumber = suggestedEpisodeNumber
    }

    public var needsConfirmation: Bool {
        status == .needsConfirmation
    }

    /// Effective 1-based episode number used for episode metadata lookup & danmu.
    /// Strictly `nil` for specials and `待确认` items so list positions never masquerade as episode numbers.
    public var resolvedEpisodeNumber: Int? {
        (isSpecial || needsConfirmation) ? nil : (effectiveEpisodeNumber ?? rawEpisodeNumber)
    }

    /// Human-readable suffix for split parts (`上`/`下`/`中`/`Part N`).
    public var partDisplaySuffix: String {
        switch partTag {
        case "part1":
            return "（上）"
        case "part2":
            return "（下）"
        case "part_mid":
            return "（中）"
        case "final":
            return "（终）"
        default:
            if partTag.hasPrefix("part") && partTag.count > 4 {
                return " Part\(partTag.dropFirst(4))"
            }
            return ""
        }
    }

    /// Canonical short season/episode badge (`S02E10`, `第 10 集`, `预告`, `待确认`).
    public var formattedSeasonEpisode: String {
        if needsConfirmation { return "待确认" }
        if isSpecial { return displayLabel }
        guard let ep = resolvedEpisodeNumber, ep > 0 else { return "待确认" }
        if let s = seasonNumber, s > 0 {
            return String(format: "S%02dE%02d", s, ep)
        }
        return "第 \(ep) 集"
    }

    /// Human-readable Chinese summary (`第2季 第10集 (S02E10)` / `第 10 集` / `待确认`).
    public var readableSeasonEpisodeZh: String {
        if needsConfirmation { return "待确认" }
        if isSpecial { return displayLabel }
        guard let ep = resolvedEpisodeNumber, ep > 0 else { return "待确认" }
        if let s = seasonNumber, s > 0 {
            return "第\(s)季 第\(ep)集 (\(formattedSeasonEpisode))"
        }
        return "第 \(ep) 集"
    }

    public func withSuggestions(
        suggestedSeasonNumber: Int?,
        suggestedEpisodeNumber: Int?
    ) -> ScrapedEpisodeInfo {
        var copy = self
        if let s = suggestedSeasonNumber {
            copy.suggestedSeasonNumber = s
        }
        if let e = suggestedEpisodeNumber {
            copy.suggestedEpisodeNumber = e
        }
        return copy
    }
}

/// Line-level episode scrape report with natural numeric ordering & diagnostics.
public struct LineEpisodeScrapeResult: Codable, Hashable, Sendable {
    public var byOriginalIndex: [ScrapedEpisodeInfo]
    public var sortedRegularIndices: [Int]
    public var specialIndices: [Int]
    public var unparsedIndices: [Int]
    public var sourceOrderScrambled: Bool
    public var regularCount: Int
    public var specialCount: Int
    public var minEpisodeNumber: Int?
    public var maxEpisodeNumber: Int?

    public init(
        byOriginalIndex: [ScrapedEpisodeInfo] = [],
        sortedRegularIndices: [Int] = [],
        specialIndices: [Int] = [],
        unparsedIndices: [Int] = [],
        sourceOrderScrambled: Bool = false,
        regularCount: Int = 0,
        specialCount: Int = 0,
        minEpisodeNumber: Int? = nil,
        maxEpisodeNumber: Int? = nil
    ) {
        self.byOriginalIndex = byOriginalIndex
        self.sortedRegularIndices = sortedRegularIndices
        self.specialIndices = specialIndices
        self.unparsedIndices = unparsedIndices
        self.sourceOrderScrambled = sourceOrderScrambled
        self.regularCount = regularCount
        self.specialCount = specialCount
        self.minEpisodeNumber = minEpisodeNumber
        self.maxEpisodeNumber = maxEpisodeNumber
    }

    public var hasMissingNumbers: Bool {
        guard let minEp = minEpisodeNumber, let maxEp = maxEpisodeNumber, regularCount >= 2 else {
            return false
        }
        return (maxEp - minEp + 1) > regularCount
    }

    public func infoForOriginalIndex(_ index: Int) -> ScrapedEpisodeInfo? {
        guard index >= 0 && index < byOriginalIndex.count else { return nil }
        return byOriginalIndex[index]
    }

    /// Returns ordered indices into `line.episodes` according to `sortByScraped`
    /// and `hideSpecials`. Never mutates `line.episodes`.
    public func orderedIndices(sortByScraped: Bool, hideSpecials: Bool = false) -> [Int] {
        guard !byOriginalIndex.isEmpty else { return [] }
        if sortByScraped && regularCount >= 2 {
            var out: [Int] = []
            out.reserveCapacity(byOriginalIndex.count)
            out.append(contentsOf: sortedRegularIndices)
            out.append(contentsOf: unparsedIndices)
            if !hideSpecials {
                out.append(contentsOf: specialIndices)
            }
            return out
        }
        if hideSpecials && specialCount > 0 && regularCount > 0 {
            return byOriginalIndex.compactMap { $0.isSpecial ? nil : $0.originalIndex }
        }
        return Array(0..<byOriginalIndex.count)
    }
}

/// Outcome of matching a currently playing episode from one `CmsLine` onto another.
public enum CrossLineEpisodeMatchKind: String, Codable, Hashable, Sendable {
    case matched
    case unmatched
    case ambiguous
}

/// Structured result returned by `SeriesScraperService.matchEpisodeAcrossLines`.
public struct CrossLineEpisodeMatch: Codable, Hashable, Sendable {
    public var kind: CrossLineEpisodeMatchKind
    public var episodeIndex: Int?
    public var reason: String

    public init(kind: CrossLineEpisodeMatchKind, episodeIndex: Int? = nil, reason: String = "") {
        self.kind = kind
        self.episodeIndex = episodeIndex
        self.reason = reason
    }

    public static func matched(_ index: Int, reason: String = "") -> CrossLineEpisodeMatch {
        CrossLineEpisodeMatch(kind: .matched, episodeIndex: index, reason: reason)
    }

    public static func unmatched(reason: String = "") -> CrossLineEpisodeMatch {
        CrossLineEpisodeMatch(kind: .unmatched, episodeIndex: nil, reason: reason)
    }

    public static func ambiguous(reason: String = "") -> CrossLineEpisodeMatch {
        CrossLineEpisodeMatch(kind: .ambiguous, episodeIndex: nil, reason: reason)
    }

    public var isMatched: Bool {
        kind == .matched && episodeIndex != nil
    }
}

/// Cleans noisy media filenames, extracts season/episode numbers and HDR/DolbyVision/resolution badges,
/// and scrapes live public series candidates, per-episode plot metadata (360 Baike `tvplot` with CSS
/// hidden-class de-obfuscation, Bangumi `/v0/episodes`, Bilibili PGC `eps`), and 16:9 widescreen stills.
public enum EpisodeScraperService {
    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    private static let sxeRegex = try! NSRegularExpression(
        pattern: #"S(\d{1,2})[\s._\-]*E(\d{1,4})"#,
        options: [.caseInsensitive]
    )
    private static let zhEpRegex = try! NSRegularExpression(
        pattern: #"第\s*(\d{1,4})\s*[集话話期回]"#,
        options: []
    )
    private static let epOnlyRegex = try! NSRegularExpression(
        pattern: #"(?:^|[\s._\-\[\(【（])(?:EP?|#)(\d{1,4})(?=$|[\s._\-\]\)】）])"#,
        options: [.caseInsensitive]
    )
    private static let dolbyVisionRegex = try! NSRegularExpression(
        pattern: #"(?:杜比视界|Dolby[\s._\-]*Vision|\bDoVi\b|\bdvhe\b|\bdvh1\b|(?:^|[\s._\-\[\(【（])DV(?=$|[\s._\-\]\)】）]))"#,
        options: [.caseInsensitive]
    )
    private static let htmlTagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#, options: [])
    private static let styleBlockRegex = try! NSRegularExpression(
        pattern: #"<style[^>]*>([\s\S]*?)</style>"#,
        options: [.caseInsensitive]
    )
    private static let cssClassRegex = try! NSRegularExpression(
        pattern: #"\.([a-zA-Z0-9_-]+)"#,
        options: []
    )
    private static let baikeInlineTagRegex = try! NSRegularExpression(
        pattern: #"<(span|em|b|strong|i)\b[^>]*\bclass\s*=\s*["']?([a-zA-Z0-9_-]+)["']?[^>]*>([\s\S]*?)</\1>"#,
        options: [.caseInsensitive]
    )
    private static let baikeDlPairRegex = try! NSRegularExpression(
        pattern: #"<dt\b[^>]*>([\s\S]*?)</dt>\s*<dd\b[^>]*>([\s\S]*?)</dd>"#,
        options: [.caseInsensitive]
    )
    private static let baikeEpTitleRegex = try! NSRegularExpression(
        pattern: #"第\s*(\d{1,4})\s*集\s*(.*)$"#,
        options: []
    )
    private static let baikeDocLinkRegex = try! NSRegularExpression(
        pattern: #"https?://baike\.so\.com/doc/\d+-\d+\.html"#,
        options: [.caseInsensitive]
    )
    private static let baikeH1Regex = try! NSRegularExpression(
        pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#,
        options: [.caseInsensitive]
    )
    private static let baikeTitleTagRegex = try! NSRegularExpression(
        pattern: #"<title\b[^>]*>([\s\S]*?)</title>"#,
        options: [.caseInsensitive]
    )
    private static let baikeMetaDescRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]+name\s*=\s*["']description["'][^>]+content\s*=\s*["']([^"']+)["']|<meta\b[^>]+content\s*=\s*["']([^"']+)["'][^>]+name\s*=\s*["']description["']"#,
        options: [.caseInsensitive]
    )
    private static let baikeSubtitleSpanRegex = try! NSRegularExpression(
        pattern: #"<span\b[^>]*class\s*=\s*["'][^"']*sub[^"']*["'][^>]*>[\s\S]*?</span>"#,
        options: [.caseInsensitive]
    )
    private static let baikeTitleSuffixRegex = try! NSRegularExpression(
        pattern: #"(?:[\s_\-–—|]+(?:360百科|百度百科|分集剧情).*$)"#,
        options: [.caseInsensitive]
    )
    private static let baikeDisambigSuffixRegex = try! NSRegularExpression(
        pattern: #"\s*[\(（][^\)）]*(?:电视剧|电影|动画|动漫|剧集|连续剧|网剧|美剧|英剧|澳剧|日剧|韩剧|剧|年|版|主演|执导)[^\)）]*[\)）]\s*$"#,
        options: [.caseInsensitive]
    )
    private static let baikeReleaseYearContextRegex = try! NSRegularExpression(
        pattern: #"(?:首播时间|上映时间|播出时间|开播时间|出品时间|出品年份|发行时间|首播|上映|年份)[^0-9]{0,24}((?:19[5-9]\d|20[0-3]\d))"#,
        options: []
    )
    private static let baikeFourDigitYearRegex = try! NSRegularExpression(
        pattern: #"(?<!\d)((?:19[5-9]\d|20[0-3]\d))(?!\d)"#,
        options: []
    )
    private static let baikeRegionFieldRegex = try! NSRegularExpression(
        pattern: #"(?:制片国家/地区|制片地区|出品地区|国家/地区|产地|发行地区|出品国家)[\s\S]{0,140}"#,
        options: []
    )
    private static let baikeImgUrlRegex = try! NSRegularExpression(
        pattern: #"<img\b[^>]*?(?:data-src|src)\s*=\s*["']((?:https?:)?//[^"'\s>]+)["']"#,
        options: [.caseInsensitive]
    )
    private static let bilibiliBuvidCookie = "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;"
    private static let domesticGraceWindowNs: UInt64 = 300_000_000

    private static let sharedDefaultSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 12
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        return URLSession(configuration: cfg)
    }()

    private static let sharedBingSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 12
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        if cfg.httpCookieStorage == nil {
            cfg.httpCookieStorage = HTTPCookieStorage()
        }
        return URLSession(configuration: cfg)
    }()

    private final class InFlightTaskMap<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var tasks: [String: (token: UUID, task: Task<Value, Never>)] = [:]

        func run(key: String, operation: @escaping @Sendable () async -> Value) async -> Value {
            let task: Task<Value, Never>
            lock.lock()
            if let existing = tasks[key] {
                task = existing.task
                lock.unlock()
            } else {
                let token = UUID()
                let newTask = Task<Value, Never> { [weak self] in
                    let value = await operation()
                    self?.remove(key: key, token: token)
                    return value
                }
                tasks[key] = (token: token, task: newTask)
                task = newTask
                lock.unlock()
            }
            return await task.value
        }

        private func remove(key: String, token: UUID) {
            lock.lock()
            if let existing = tasks[key], existing.token == token {
                tasks.removeValue(forKey: key)
            }
            lock.unlock()
        }
    }

    private struct BaikeDocBundle: Sendable {
        let episodes: [EpisodeRichMetadata]
        let stills: [String]
    }

    private enum MetadataRaceEvent: Sendable {
        case domestic(baike: [EpisodeRichMetadata], bilibili: [EpisodeRichMetadata], bangumi: [EpisodeRichMetadata])
        case tmdb([Int: EpisodeRichMetadata])
        case tmdbGraceTimeout
    }

    private enum DomesticStillsRaceEvent: Sendable {
        case bilibili([String])
        case douban([String])
        case fastPathTimeout
    }

    private static let inFlightMetadata = InFlightTaskMap<[EpisodeRichMetadata]>()
    private static let inFlightStills = InFlightTaskMap<[String]>()
    private static let inFlightTmdbSeason = InFlightTaskMap<[Int: EpisodeRichMetadata]>()
    private static let inFlightBilibiliPgc = InFlightTaskMap<[EpisodeRichMetadata]>()
    private static let inFlightBaikeBundle = InFlightTaskMap<BaikeDocBundle>()

    private static let bingCardRegex = try! NSRegularExpression(
        pattern: #"m=(?:"(\{[^"]*?\})"|'(\{[^']*?\})')"#,
        options: []
    )
    private static let bingThumbIdRegex = try! NSRegularExpression(
        pattern: #"(?:^|[/="'&]|id=|&quot;)((?:OIP|R)(?:-C)?\.([A-Za-z0-9_-]+))"#,
        options: []
    )
    private static let bingPortraitOipSuffixRegex = try! NSRegularExpression(
        pattern: #"Ha[KNLMP][A-Za-z0-9]$"#,
        options: []
    )
    private static let bingIgnoredThumbExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "svg", "html", "htm", "php", "asp",
    ]
    private static let yearPrefixRegex = try! NSRegularExpression(pattern: #"^((?:19|20)\d{2})"#, options: [])
    private static let firstDigitsRegex = try! NSRegularExpression(pattern: #"\d+"#, options: [])

    // MARK: - Preserved Filename & Badge Scrapers

    public static func cleanSeriesTitle(_ rawTitle: String) -> String {
        CanonicalTitleCleaner.clean(rawTitle)
    }

    public static func isLikelyDolbyVision(
        url: String = "",
        episodeName: String = "",
        lineName: String = "",
        videoTitle: String = "",
        videoRemarks: String = ""
    ) -> Bool {
        let combined = "\(episodeName) \(lineName) \(videoTitle) \(videoRemarks) \(url)"
        return dolbyVisionRegex.firstMatch(in: combined, range: NSRange(combined.startIndex..., in: combined)) != nil
    }

    public static func parseEpisodeBadges(
        name: String,
        url: String = "",
        lineName: String = ""
    ) -> ParsedEpisodeBadges {
        let combined = "\(name) \(lineName) \(url)"
        let range = NSRange(name.startIndex..., in: name)

        var season: Int?
        var episode: Int?
        if let m = sxeRegex.firstMatch(in: name, range: range),
           let rs = Range(m.range(at: 1), in: name),
           let re = Range(m.range(at: 2), in: name)
        {
            season = Int(name[rs])
            episode = Int(name[re])
        } else if let m = zhEpRegex.firstMatch(in: name, range: range),
                  let re = Range(m.range(at: 1), in: name)
        {
            episode = Int(name[re])
        } else if let m = epOnlyRegex.firstMatch(in: name, range: range),
                  let re = Range(m.range(at: 1), in: name)
        {
            episode = Int(name[re])
        }

        let lower = combined.lowercased()
        let resolution: String
        if lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd") { resolution = "4K" }
        else if lower.contains("1440p") || lower.contains("2k") { resolution = "2K" }
        else if lower.contains("1080p") || lower.contains("fhd") { resolution = "1080P" }
        else if lower.contains("720p") { resolution = "720P" }
        else { resolution = "" }

        let isDV = isLikelyDolbyVision(url: url, episodeName: name, lineName: lineName)
        let hdrBadge: String
        if isDV { hdrBadge = "Dolby Vision" }
        else if lower.contains("hdr10+") { hdrBadge = "HDR10+" }
        else if lower.contains("hdr10") || lower.contains("hdr") { hdrBadge = "HDR" }
        else { hdrBadge = "" }

        let audioBadge: String
        if lower.contains("atmos") || lower.contains("杜比全景声") { audioBadge = "Atmos" }
        else if lower.contains("truehd") { audioBadge = "TrueHD" }
        else if lower.contains("dts-hd") || lower.contains("dts:x") { audioBadge = "DTS-HD" }
        else if lower.contains("ddp") || lower.contains("eac3") { audioBadge = "DDP" }
        else { audioBadge = "" }

        let codecBadge: String
        if lower.contains("hevc") || lower.contains("h265") || lower.contains("h.265") || lower.contains("x265") { codecBadge = "HEVC" }
        else if lower.contains("av1") { codecBadge = "AV1" }
        else if lower.contains("h264") || lower.contains("h.264") || lower.contains("x264") { codecBadge = "AVC" }
        else { codecBadge = "" }

        return ParsedEpisodeBadges(
            seasonNumber: season,
            episodeNumber: episode,
            resolution: resolution,
            hdrBadge: hdrBadge,
            audioBadge: audioBadge,
            codecBadge: codecBadge,
            isDolbyVision: isDV
        )
    }

    public static func buildLineMetadata(for line: CmsLine) -> [EpisodeRichMetadata] {
        line.episodes.enumerated().map { idx, ep in
            let badges = parseEpisodeBadges(name: ep.name, url: ep.url, lineName: line.name)
            return EpisodeRichMetadata(
                seasonNumber: badges.seasonNumber ?? 1,
                episodeNumber: badges.episodeNumber ?? (idx + 1),
                title: ep.name
            )
        }
    }

    // MARK: - Live Series Candidate Search & Hydration (Douban Rexxar + Bangumi + Bilibili PGC)

    public static func fetchSeriesCandidates(
        title: String,
        year: String = "",
        session: URLSession? = nil
    ) async -> [SeriesMetadataCandidate] {
        let cleaned = cleanSeriesTitle(title)
        guard !cleaned.isEmpty else { return [] }
        let activeSession = session ?? sharedDefaultSession
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)

        async let douban = fetchDoubanCandidates(query: cleaned, session: activeSession)
        async let bilibili = fetchBilibiliCandidates(query: cleaned, session: activeSession)
        async let bangumi = fetchBangumiCandidates(query: cleaned, session: activeSession)

        let combined = await douban + bilibili + bangumi
        guard !trimmedYear.isEmpty else { return combined }
        return combined.sorted { lhs, rhs in
            let lhsMatch = lhs.year == trimmedYear ? 1 : 0
            let rhsMatch = rhs.year == trimmedYear ? 1 : 0
            if lhsMatch != rhsMatch { return lhsMatch > rhsMatch }
            return (lhs.rating ?? 0) > (rhs.rating ?? 0)
        }
    }

    /// Hydrates a selected metadata subject with official Douban Rexxar detail
    /// (synopsis, rating, high-res cover, episode count) and 16:9 wide still backdrop (`photos?type=S`).
    public static func hydrateCandidate(
        provider: String,
        subjectId: String,
        kind: String,
        session: URLSession? = nil
    ) async -> SeriesMetadataCandidate? {
        let cleanProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanId = subjectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanProvider == "douban", !cleanId.isEmpty else { return nil }
        let normalizedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "movie"
            ? "movie"
            : "tv"
        let activeSession = session ?? sharedDefaultSession
        let bidCookie = "bid=\(randomBid())"

        async let detailTask = fetchDoubanSubjectDetail(
            subjectId: cleanId,
            kind: normalizedKind,
            bidCookie: bidCookie,
            session: activeSession
        )
        async let backdropTask = fetchDoubanWideStill(
            subjectId: cleanId,
            kind: normalizedKind,
            bidCookie: bidCookie,
            session: activeSession
        )

        let (detail, backdrop) = await (detailTask, backdropTask)
        guard let detail = detail else {
            if let backdrop = backdrop, !backdrop.isEmpty {
                return SeriesMetadataCandidate(
                    source: "douban",
                    subjectId: cleanId,
                    title: "",
                    isTv: normalizedKind == "tv",
                    backdropUrl: backdrop
                )
            }
            return nil
        }

        return SeriesMetadataCandidate(
            source: detail.source,
            subjectId: detail.subjectId,
            title: detail.title,
            subtitle: detail.subtitle,
            year: detail.year,
            isTv: detail.isTv,
            isMotionComic: detail.isMotionComic,
            mediaBadge: detail.mediaBadge,
            posterUrl: detail.posterUrl,
            backdropUrl: (backdrop != nil && !backdrop!.isEmpty) ? backdrop! : detail.backdropUrl,
            synopsis: detail.synopsis,
            rating: detail.rating,
            episodeCount: detail.episodeCount
        )
    }

    /// Enriches an existing `SeriesMetadataCandidate` with Douban Rexxar detail & wide still backdrop.
    public static func hydrateCandidate(
        _ candidate: SeriesMetadataCandidate,
        session: URLSession? = nil
    ) async -> SeriesMetadataCandidate {
        guard candidate.source.lowercased() == "douban",
              !candidate.subjectId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return candidate
        }
        guard let hydrated = await hydrateCandidate(
            provider: candidate.source,
            subjectId: candidate.subjectId,
            kind: candidate.isTv ? "tv" : "movie",
            session: session
        ) else {
            return candidate
        }
        return SeriesMetadataCandidate(
            source: candidate.source,
            subjectId: candidate.subjectId,
            title: !hydrated.title.isEmpty ? hydrated.title : candidate.title,
            subtitle: !hydrated.subtitle.isEmpty ? hydrated.subtitle : candidate.subtitle,
            year: !hydrated.year.isEmpty ? hydrated.year : candidate.year,
            isTv: candidate.isTv,
            isMotionComic: candidate.isMotionComic || hydrated.isMotionComic,
            mediaBadge: !candidate.mediaBadge.isEmpty ? candidate.mediaBadge : hydrated.mediaBadge,
            posterUrl: !hydrated.posterUrl.isEmpty ? hydrated.posterUrl : candidate.posterUrl,
            backdropUrl: !hydrated.backdropUrl.isEmpty ? hydrated.backdropUrl : candidate.backdropUrl,
            synopsis: !hydrated.synopsis.isEmpty ? hydrated.synopsis : candidate.synopsis,
            rating: hydrated.rating ?? candidate.rating,
            episodeCount: hydrated.episodeCount ?? candidate.episodeCount
        )
    }

    // MARK: - Live Episode Metadata Aggregation (Domestic-First Parallel + Bounded TMDB)

    /// Fetches official TMDB TV season episodes (titles, overviews, w780 stills, air dates, runtimes, ratings)
    /// when the user provides a personal TMDB API Key, routed via `TmdbNetworkCoordinator` (1.8s fast timeout,
    /// 15-minute circuit breaker, custom mirror support, and in-flight request deduplication).
    public static func fetchTmdbSeasonEpisodes(
        title: String,
        season: Int = 1,
        year: String = "",
        tmdbApiKey: String,
        wantMotionComic: Bool = false,
        session: URLSession? = nil
    ) async -> [Int: EpisodeRichMetadata] {
        let cleaned = cleanSeriesTitle(title)
        let cleanKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleanKey.isEmpty else { return [:] }
        guard TmdbNetworkCoordinator.shared.canAttemptApi() else { return [:] }

        let safeSeason = max(1, season)
        let activeSession = session ?? sharedDefaultSession
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMotionComic = wantMotionComic || SeriesScraperService.isMotionComicText(title)
        let dedupKey = normalizedDedupKey(
            title: cleaned,
            season: safeSeason,
            extra: "tmdb|\(trimmedYear)|mc\(effectiveMotionComic ? "1" : "0")|\(cleanKey.hashValue)",
            session: activeSession
        )

        return await inFlightTmdbSeason.run(key: dedupKey) {
            let coordinator = TmdbNetworkCoordinator.shared
            guard coordinator.canAttemptApi() else { return [:] }

            let encKey = Self.encodeQueryParam(cleanKey)
            let encQuery = Self.encodeQueryParam(cleaned)
            let searchUrlString = "https://api.themoviedb.org/3/search/tv?api_key=\(encKey)&query=\(encQuery)&language=zh-CN"

            guard let searchData = await coordinator.fetchApiData(urlString: searchUrlString, session: activeSession),
                  let tvId = Self.pickBestTmdbTvId(
                      data: searchData,
                      title: cleaned,
                      year: trimmedYear,
                      wantMotionComic: effectiveMotionComic
                  )
            else {
                return [:]
            }

            let seasonUrlString = "https://api.themoviedb.org/3/tv/\(tvId)/season/\(safeSeason)?api_key=\(encKey)&language=zh-CN"
            guard let seasonData = await coordinator.fetchApiData(urlString: seasonUrlString, session: activeSession) else {
                return [:]
            }
            return Self.parseTmdbSeasonEpisodes(data: seasonData, season: safeSeason)
        }
    }

    public static func fetchEpisodeMetadata(
        title: String,
        season: Int = 1,
        year: String = "",
        tmdbApiKey: String = "",
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false,
        session: URLSession? = nil
    ) async -> [EpisodeRichMetadata] {
        let cleaned = cleanSeriesTitle(title)
        guard !cleaned.isEmpty else { return [] }
        let safeSeason = max(1, season)
        let activeSession = session ?? sharedDefaultSession
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTmdbKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMotionComic = wantMotionComic
            || SeriesScraperService.isMotionComicText(title, extraContext: trimmedTag)

        let dedupKey = normalizedDedupKey(
            title: cleaned,
            season: safeSeason,
            extra: "meta|\(trimmedYear)|\(trimmedArea)|\(trimmedTag)|mc\(effectiveMotionComic ? "1" : "0")|\(trimmedTmdbKey.isEmpty ? "0" : "1")",
            session: activeSession
        )

        return await inFlightMetadata.run(key: dedupKey) {
            let shouldQueryTmdb = !trimmedTmdbKey.isEmpty && TmdbNetworkCoordinator.shared.canAttemptApi()

            let raceResult: (
                baike: [EpisodeRichMetadata],
                bilibili: [EpisodeRichMetadata],
                bangumi: [EpisodeRichMetadata],
                tmdb: [Int: EpisodeRichMetadata]
            ) = await withTaskGroup(of: MetadataRaceEvent.self) { group in
                group.addTask {
                    async let baikeTask = Self.fetch360BaikeEpisodes(
                        title: cleaned,
                        season: safeSeason,
                        year: trimmedYear,
                        area: trimmedArea,
                        tag: trimmedTag,
                        wantMotionComic: effectiveMotionComic,
                        session: activeSession
                    )
                    async let bilibiliTask = Self.coalescedBilibiliPgcEpisodes(
                        title: cleaned,
                        season: safeSeason,
                        year: trimmedYear,
                        wantMotionComic: effectiveMotionComic,
                        session: activeSession
                    )
                    async let bangumiTask = Self.fetchBangumiEpisodes(
                        title: cleaned,
                        season: safeSeason,
                        year: trimmedYear,
                        wantMotionComic: effectiveMotionComic,
                        session: activeSession
                    )
                    let (b, bi, bg) = await (baikeTask, bilibiliTask, bangumiTask)
                    return .domestic(baike: b, bilibili: bi, bangumi: bg)
                }

                if shouldQueryTmdb {
                    group.addTask {
                        let map = await Self.fetchTmdbSeasonEpisodes(
                            title: cleaned,
                            season: safeSeason,
                            year: trimmedYear,
                            tmdbApiKey: trimmedTmdbKey,
                            wantMotionComic: effectiveMotionComic,
                            session: activeSession
                        )
                        return .tmdb(map)
                    }
                }

                var baikeEps: [EpisodeRichMetadata] = []
                var bilibiliEps: [EpisodeRichMetadata] = []
                var bangumiEps: [EpisodeRichMetadata] = []
                var tmdbMap: [Int: EpisodeRichMetadata] = [:]
                var domesticFinished = false
                var tmdbFinished = !shouldQueryTmdb

                while let event = await group.next() {
                    switch event {
                    case .domestic(let b, let bi, let bg):
                        baikeEps = b
                        bilibiliEps = bi
                        bangumiEps = bg
                        domesticFinished = true
                        if tmdbFinished {
                            group.cancelAll()
                            return (baikeEps, bilibiliEps, bangumiEps, tmdbMap)
                        }
                        let hasDomesticData = !b.isEmpty || !bi.isEmpty || !bg.isEmpty
                        if hasDomesticData {
                            // Never let TMDB hold back already-completed domestic metadata by more than 300ms.
                            group.addTask {
                                try? await Task.sleep(nanoseconds: Self.domesticGraceWindowNs)
                                return .tmdbGraceTimeout
                            }
                        }

                    case .tmdb(let map):
                        tmdbMap = map
                        tmdbFinished = true
                        if domesticFinished {
                            group.cancelAll()
                            return (baikeEps, bilibiliEps, bangumiEps, tmdbMap)
                        }

                    case .tmdbGraceTimeout:
                        group.cancelAll()
                        return (baikeEps, bilibiliEps, bangumiEps, tmdbMap)
                    }
                }
                return (baikeEps, bilibiliEps, bangumiEps, tmdbMap)
            }

            let baikeEps = raceResult.baike
            let bilibiliEps = raceResult.bilibili
            let bangumiEps = raceResult.bangumi
            let tmdbMap = raceResult.tmdb

            let tmdbImagesReachable = TmdbNetworkCoordinator.shared.isImageLikelyReachable()
            var domesticStillByEp: [Int: String] = [:]
            for ep in bilibiliEps where ep.episodeNumber > 0 && !ep.stillUrl.isEmpty {
                if domesticStillByEp[ep.episodeNumber] == nil {
                    domesticStillByEp[ep.episodeNumber] = ep.stillUrl
                }
            }
            for ep in bangumiEps where ep.episodeNumber > 0 && !ep.stillUrl.isEmpty {
                if domesticStillByEp[ep.episodeNumber] == nil {
                    domesticStillByEp[ep.episodeNumber] = ep.stillUrl
                }
            }

            var mergedByEp: [Int: EpisodeRichMetadata] = [:]
            var lockedOverviewEps = Set<Int>()

            func isGenericTitle(_ value: String, epNum: Int) -> Bool {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return true }
                return trimmed == "第 \(epNum) 集"
                    || trimmed == "第\(epNum)集"
                    || trimmed.lowercased() == "episode \(epNum)"
            }

            func upsert(_ incoming: EpisodeRichMetadata, isAuthoritativeTmdb: Bool = false) {
                guard incoming.episodeNumber > 0 else { return }
                if isAuthoritativeTmdb && !incoming.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lockedOverviewEps.insert(incoming.episodeNumber)
                }
                if let existing = mergedByEp[incoming.episodeNumber] {
                    let title = !isGenericTitle(existing.title, epNum: incoming.episodeNumber)
                        ? existing.title
                        : (!incoming.title.isEmpty ? incoming.title : existing.title)
                    let overview: String
                    if lockedOverviewEps.contains(incoming.episodeNumber) && !existing.overview.isEmpty {
                        overview = existing.overview
                    } else {
                        overview = existing.overview.count >= incoming.overview.count ? existing.overview : incoming.overview
                    }
                    let stillUrl = !existing.stillUrl.isEmpty ? existing.stillUrl : incoming.stillUrl
                    let airDate = !existing.airDate.isEmpty ? existing.airDate : incoming.airDate
                    let runtime = existing.runtimeMinutes ?? incoming.runtimeMinutes
                    let vote = existing.voteAverage ?? incoming.voteAverage
                    mergedByEp[incoming.episodeNumber] = EpisodeRichMetadata(
                        seasonNumber: safeSeason,
                        episodeNumber: incoming.episodeNumber,
                        title: title,
                        overview: overview,
                        stillUrl: stillUrl,
                        airDate: airDate,
                        runtimeMinutes: runtime,
                        voteAverage: vote
                    )
                } else {
                    mergedByEp[incoming.episodeNumber] = incoming
                }
            }

            for epNum in tmdbMap.keys.sorted() {
                if let ep = tmdbMap[epNum] {
                    let normalizedTmdbStill = ep.stillUrl.isEmpty
                        ? ""
                        : TmdbNetworkCoordinator.shared.normalizeTmdbImageUrl(ep.stillUrl, preferredSize: .still)
                    let domesticStill = domesticStillByEp[epNum] ?? ""
                    let chosenStill: String
                    if tmdbImagesReachable {
                        chosenStill = !normalizedTmdbStill.isEmpty ? normalizedTmdbStill : domesticStill
                    } else {
                        // Never overwrite an already-fetched domestic still when TMDB images are unreachable.
                        chosenStill = !domesticStill.isEmpty ? domesticStill : normalizedTmdbStill
                    }
                    let adjusted = EpisodeRichMetadata(
                        seasonNumber: safeSeason,
                        episodeNumber: ep.episodeNumber,
                        title: ep.title,
                        overview: ep.overview,
                        stillUrl: chosenStill,
                        airDate: ep.airDate,
                        runtimeMinutes: ep.runtimeMinutes,
                        voteAverage: ep.voteAverage
                    )
                    upsert(adjusted, isAuthoritativeTmdb: true)
                }
            }
            for ep in baikeEps { upsert(ep) }
            for ep in bilibiliEps { upsert(ep) }
            for ep in bangumiEps { upsert(ep) }

            return mergedByEp.values.sorted { $0.episodeNumber < $1.episodeNumber }
        }
    }

    // MARK: - Live 16:9 Widescreen Episode Stills (Verified Authoritative Only: Bilibili PGC + Douban Official + TMDB)

    public static func fetchEpisodeStills(
        title: String,
        count: Int = 20,
        year: String = "",
        tmdbApiKey: String = "",
        season: Int = 1,
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false,
        session: URLSession? = nil
    ) async -> [String] {
        let cleaned = cleanSeriesTitle(title)
        let targetCount = max(1, min(count, 35))
        guard !cleaned.isEmpty else { return [] }
        let safeSeason = max(1, season)
        let activeSession = session ?? sharedDefaultSession
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTmdbKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMotionComic = wantMotionComic
            || SeriesScraperService.isMotionComicText(title, extraContext: trimmedTag)

        let dedupKey = normalizedDedupKey(
            title: cleaned,
            season: safeSeason,
            extra: "stills|\(targetCount)|\(trimmedYear)|\(trimmedArea)|\(trimmedTag)|mc\(effectiveMotionComic ? "1" : "0")|\(trimmedTmdbKey.isEmpty ? "0" : "1")",
            session: activeSession
        )

        return await inFlightStills.run(key: dedupKey) {
            var collected: [String] = []
            var seen = Set<String>()
            func appendUnique(_ urls: [String]) {
                for raw in urls {
                    if collected.count >= targetCount { break }
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
                    collected.append(trimmed)
                }
            }

            // Tier 1 (Domestic Authoritative Fast Path): Race verified Bilibili PGC + Douban Official Stills concurrently.
            let domesticResult: (bilibili: [String], douban: [String]) =
                await withTaskGroup(of: DomesticStillsRaceEvent.self) { group in
                    group.addTask {
                        let eps = await Self.coalescedBilibiliPgcEpisodes(
                            title: cleaned,
                            season: safeSeason,
                            year: trimmedYear,
                            wantMotionComic: effectiveMotionComic,
                            session: activeSession
                        )
                        let urls = eps
                            .sorted { $0.episodeNumber < $1.episodeNumber }
                            .map(\.stillUrl)
                            .filter { !$0.isEmpty }
                        return .bilibili(urls)
                    }
                    group.addTask {
                        let urls = await Self.fetchDoubanOfficialStills(
                            title: cleaned,
                            year: trimmedYear,
                            count: targetCount,
                            wantMotionComic: effectiveMotionComic,
                            session: activeSession
                        )
                        return .douban(urls)
                    }

                    var bilibiliStills: [String] = []
                    var doubanStills: [String] = []
                    var finishedSources = 0
                    var bilibiliFinished = false
                    var graceScheduled = false

                    while let event = await group.next() {
                        switch event {
                        case .bilibili(let urls):
                            bilibiliStills = urls
                            bilibiliFinished = true
                            finishedSources += 1
                        case .douban(let urls):
                            doubanStills = urls
                            finishedSources += 1
                        case .fastPathTimeout:
                            group.cancelAll()
                            return (bilibiliStills, doubanStills)
                        }

                        if finishedSources >= 2 {
                            group.cancelAll()
                            return (bilibiliStills, doubanStills)
                        }
                        if bilibiliFinished && bilibiliStills.count >= targetCount {
                            group.cancelAll()
                            return (bilibiliStills, doubanStills)
                        }

                        var uniqueSoFar = Set<String>()
                        for u in bilibiliStills { uniqueSoFar.insert(u) }
                        for u in doubanStills { uniqueSoFar.insert(u) }
                        let fastThreshold = min(targetCount, 4)
                        if !graceScheduled && uniqueSoFar.count >= fastThreshold {
                            graceScheduled = true
                            group.addTask {
                                try? await Task.sleep(nanoseconds: Self.domesticGraceWindowNs)
                                return .fastPathTimeout
                            }
                        }
                    }
                    return (bilibiliStills, doubanStills)
                }

            appendUnique(domesticResult.bilibili)
            appendUnique(domesticResult.douban)
            if collected.count >= targetCount { return collected }

            // Tier 2 (Authoritative Overseas): Personal TMDB API Key (exact title+year verified episode stills only).
            if !trimmedTmdbKey.isEmpty
                && TmdbNetworkCoordinator.shared.canAttemptApi()
                && TmdbNetworkCoordinator.shared.isImageLikelyReachable()
            {
                let tmdbMap = await Self.fetchTmdbSeasonEpisodes(
                    title: cleaned,
                    season: safeSeason,
                    year: trimmedYear,
                    tmdbApiKey: trimmedTmdbKey,
                    wantMotionComic: effectiveMotionComic,
                    session: activeSession
                )
                let tmdbStills = tmdbMap.keys.sorted().compactMap { key -> String? in
                    guard let raw = tmdbMap[key]?.stillUrl, !raw.isEmpty else { return nil }
                    return TmdbNetworkCoordinator.shared.normalizeTmdbImageUrl(raw, preferredSize: .still)
                }
                appendUnique(tmdbStills)
            }

            // Zero-Hallucination Policy: NEVER fall back to unverified Bing web image search or 360 Baike stills.
            return collected
        }
    }

    // MARK: - Pure Static Parsers (Deterministic & Testable)

    /// De-obfuscates 360 Baike anti-scrape `<style>` hidden CSS classes (`display:none`,
    /// `font-size:0`, `height:0`, `width:0`, `visibility:hidden`, `opacity:0`) before extracting
    /// structured `<dt>第N集</dt><dd>...</dd>` per-episode plot summaries.
    public static func parse360BaikeEpisodes(html: String, season: Int = 1) -> [EpisodeRichMetadata] {
        guard !html.isEmpty else { return [] }
        var hiddenClasses = Set<String>()
        let fullRange = NSRange(html.startIndex..., in: html)

        for styleMatch in styleBlockRegex.matches(in: html, range: fullRange) {
            guard let cssRange = Range(styleMatch.range(at: 1), in: html) else { continue }
            let css = String(html[cssRange])
            for rawRule in css.components(separatedBy: "}") {
                let compact = rawRule.lowercased().replacingOccurrences(of: " ", with: "")
                let hidesText = compact.contains("display:none")
                    || compact.contains("font-size:0")
                    || compact.contains("height:0")
                    || compact.contains("width:0")
                    || compact.contains("visibility:hidden")
                    || compact.contains("opacity:0")
                guard hidesText else { continue }
                let selectorPart = rawRule.components(separatedBy: "{").first ?? ""
                for clsMatch in cssClassRegex.matches(in: selectorPart, range: NSRange(selectorPart.startIndex..., in: selectorPart)) {
                    if let r = Range(clsMatch.range(at: 1), in: selectorPart) {
                        hiddenClasses.insert(String(selectorPart[r]))
                    }
                }
            }
        }

        func cleanFragment(_ fragment: String) -> String {
            var current = fragment
            for _ in 0..<6 {
                let ns = current as NSString
                let matches = baikeInlineTagRegex.matches(in: current, range: NSRange(location: 0, length: ns.length))
                if matches.isEmpty { break }
                let mutable = NSMutableString(string: current)
                var changed = false
                for m in matches.reversed() {
                    let clsName = ns.substring(with: m.range(at: 2))
                    let inner = ns.substring(with: m.range(at: 3))
                    let replacement = hiddenClasses.contains(clsName) ? "" : inner
                    mutable.replaceCharacters(in: m.range, with: replacement)
                    changed = true
                }
                let next = mutable as String
                if !changed || next == current { break }
                current = next
            }
            var plain = htmlTagRegex.stringByReplacingMatches(
                in: current,
                range: NSRange(current.startIndex..., in: current),
                withTemplate: ""
            )
            plain = decodeHtmlEntities(plain)
            while plain.contains("  ") { plain = plain.replacingOccurrences(of: "  ", with: " ") }
            return plain.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let plotRegion: String
        if let tvplotRange = html.range(of: "id=tvplot", options: [.caseInsensitive])
            ?? html.range(of: "id=\"tvplot\"", options: [.caseInsensitive])
            ?? html.range(of: "id='tvplot'", options: [.caseInsensitive])
        {
            plotRegion = String(html[tvplotRange.lowerBound...])
        } else {
            plotRegion = html
        }

        var out: [EpisodeRichMetadata] = []
        var seenEps = Set<Int>()
        let regionRange = NSRange(plotRegion.startIndex..., in: plotRegion)
        for pair in baikeDlPairRegex.matches(in: plotRegion, range: regionRange) {
            guard let dtRange = Range(pair.range(at: 1), in: plotRegion),
                  let ddRange = Range(pair.range(at: 2), in: plotRegion)
            else { continue }
            let dtText = cleanFragment(String(plotRegion[dtRange]))
            let ddText = cleanFragment(String(plotRegion[ddRange]))
            guard ddText.count >= 8 else { continue }
            guard let epMatch = baikeEpTitleRegex.firstMatch(in: dtText, range: NSRange(dtText.startIndex..., in: dtText)),
                  let numRange = Range(epMatch.range(at: 1), in: dtText),
                  let epNum = Int(dtText[numRange]),
                  epNum > 0,
                  seenEps.insert(epNum).inserted
            else { continue }

            var epSubTitle = ""
            if let subRange = Range(epMatch.range(at: 2), in: dtText) {
                epSubTitle = String(dtText[subRange])
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "：:·-")))
            }
            out.append(
                EpisodeRichMetadata(
                    seasonNumber: max(1, season),
                    episodeNumber: epNum,
                    title: epSubTitle.isEmpty ? "第 \(epNum) 集" : epSubTitle,
                    overview: ddText
                )
            )
        }
        return out.sorted { $0.episodeNumber < $1.episodeNumber }
    }

    public static func parseDoubanCandidates(data: Data) -> [SeriesMetadataCandidate] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let subjectsMap = decoded["subjects"] as? [String: Any]
        let rawItems = (subjectsMap?["items"] ?? decoded["items"]) as? [[String: Any]] ?? []
        var out: [SeriesMetadataCandidate] = []
        for entry in rawItems {
            let target = (entry["target"] as? [String: Any]) ?? entry
            let type = (stringVal(entry["target_type"]).isEmpty ? stringVal(target["type"]) : stringVal(entry["target_type"])).lowercased()
            guard type == "movie" || type == "tv" else { continue }
            let sid = stringVal(target["id"])
            let title = stringVal(target["title"])
            guard !sid.isEmpty, !title.isEmpty else { continue }
            let year = stringVal(target["year"])
            let cardSub = stringVal(target["card_subtitle"])
            let isMc = isMotionComic(title: title, context: cardSub)
            let isAnime = cardSub.contains("动画") || cardSub.contains("动漫")
            let badge = isMc ? "动态漫画" : (isAnime ? "动漫" : (type == "tv" ? "剧集" : "电影"))
            let ratingVal: Double? = {
                if let rMap = target["rating"] as? [String: Any], let n = rMap["value"] as? NSNumber {
                    return n.doubleValue >= 2.0 && n.doubleValue <= 10.0 ? n.doubleValue : nil
                }
                if let d = Double(stringVal(target["rating"])), d >= 2.0 && d <= 10.0 {
                    return d
                }
                return nil
            }()
            let pic = target["pic"] as? [String: Any]
            let rawCover = !stringVal(target["cover_url"]).isEmpty
                ? stringVal(target["cover_url"])
                : (!stringVal(pic?["large"]).isEmpty ? stringVal(pic?["large"]) : stringVal(pic?["normal"]))
            out.append(
                SeriesMetadataCandidate(
                    source: "douban",
                    subjectId: sid,
                    title: title,
                    subtitle: cardSub,
                    year: year,
                    isTv: type == "tv",
                    isMotionComic: isMc,
                    mediaBadge: badge,
                    posterUrl: SeriesScraperService.upgradeCoverUrl(rawCover),
                    rating: ratingVal
                )
            )
        }
        return out
    }

    public static func parseDoubanDetailPayload(
        data: Data,
        subjectId: String,
        isTv: Bool
    ) -> SeriesMetadataCandidate? {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let title = stringVal(decoded["title"])
        let intro = stringVal(decoded["intro"])
        let year = stringVal(decoded["year"])
        let cardSub = stringVal(decoded["card_subtitle"])
        let pic = decoded["pic"] as? [String: Any]
        let rawCover: String = {
            if let large = pic?["large"], !stringVal(large).isEmpty { return stringVal(large) }
            if let normal = pic?["normal"], !stringVal(normal).isEmpty { return stringVal(normal) }
            return stringVal(decoded["cover_url"])
        }()
        let ratingVal: Double? = {
            if let rMap = decoded["rating"] as? [String: Any], let n = rMap["value"] as? NSNumber {
                let d = n.doubleValue
                return (d >= 2.0 && d <= 10.0) ? d : nil
            }
            if let d = Double(stringVal((decoded["rating"] as? [String: Any])?["value"])),
               d >= 2.0 && d <= 10.0
            {
                return d
            }
            return nil
        }()
        let epCount = (decoded["episodes_count"] as? NSNumber)?.intValue
        let isMc = isMotionComic(title: title, context: "\(cardSub) \(intro)")
        let isAnime = cardSub.contains("动画") || cardSub.contains("动漫")
        let badge = isMc ? "动态漫画" : (isAnime ? "动漫" : (isTv ? "剧集" : "电影"))
        return SeriesMetadataCandidate(
            source: "douban",
            subjectId: subjectId,
            title: title,
            subtitle: cardSub,
            year: year,
            isTv: isTv,
            isMotionComic: isMc,
            mediaBadge: badge,
            posterUrl: SeriesScraperService.upgradeCoverUrl(rawCover),
            backdropUrl: "",
            synopsis: intro,
            rating: ratingVal,
            episodeCount: epCount
        )
    }

    public static func parseDoubanStillBackdrop(data: Data) -> String? {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let photos = decoded["photos"] as? [[String: Any]]
        else {
            return nil
        }
        var bestUrl = ""
        var bestArea = 0
        for p in photos {
            guard let img = p["image"] as? [String: Any],
                  let large = (img["large"] as? [String: Any]) ?? (img["normal"] as? [String: Any])
            else { continue }
            let w = (large["width"] as? NSNumber)?.intValue ?? 0
            let h = (large["height"] as? NSNumber)?.intValue ?? 0
            let u = SeriesScraperService.upgradeCoverUrl(stringVal(large["url"]))
            guard !u.isEmpty else { continue }
            if w > h && w >= 640 && (Double(w) / Double(max(1, h))) <= 2.65 {
                let area = w * h
                if area > bestArea {
                    bestArea = area
                    bestUrl = u
                }
            }
        }
        return bestUrl.isEmpty ? nil : bestUrl
    }

    public static func parseBangumiCandidates(data: Data) -> [SeriesMetadataCandidate] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = decoded["list"] as? [[String: Any]]
        else { return [] }
        var out: [SeriesMetadataCandidate] = []
        for item in list.prefix(10) {
            let t = (item["type"] as? NSNumber)?.intValue ?? 0
            guard t == 2 || t == 6 else { continue }
            let sid = stringVal(item["id"])
            let nameCn = stringVal(item["name_cn"])
            let name = stringVal(item["name"])
            let title = !nameCn.isEmpty ? nameCn : name
            guard !sid.isEmpty, !title.isEmpty else { continue }
            let airDate = stringVal(item["air_date"])
            let year: String = {
                if let m = yearPrefixRegex.firstMatch(in: airDate, range: NSRange(airDate.startIndex..., in: airDate)),
                   let r = Range(m.range(at: 1), in: airDate)
                {
                    return String(airDate[r])
                }
                return ""
            }()
            let summary = stringVal(item["summary"])
            let isMc = isMotionComic(title: "\(nameCn) \(name)", context: summary)
            let images = item["images"] as? [String: Any]
            let cover = !stringVal(images?["large"]).isEmpty ? stringVal(images?["large"]) : stringVal(images?["common"])
            let eps = ((item["eps_count"] ?? item["eps"]) as? NSNumber)?.intValue
            let ratingScore = ((item["rating"] as? [String: Any])?["score"] as? NSNumber)?.doubleValue
            var subParts: [String] = []
            if !name.isEmpty && name != title { subParts.append(name) }
            if let eps = eps, eps > 0 { subParts.append("共 \(eps) 集") }
            subParts.append("Bangumi")
            out.append(
                SeriesMetadataCandidate(
                    source: "bangumi",
                    subjectId: sid,
                    title: title,
                    subtitle: subParts.joined(separator: " · "),
                    year: year,
                    isTv: true,
                    isMotionComic: isMc,
                    mediaBadge: isMc ? "动态漫画" : (t == 2 ? "动漫" : "剧集"),
                    posterUrl: SeriesScraperService.upgradeCoverUrl(cover),
                    synopsis: summary,
                    rating: (ratingScore != nil && ratingScore! >= 2.0 && ratingScore! <= 10.0) ? ratingScore : nil,
                    episodeCount: eps
                )
            )
        }
        return out
    }

    public static func parseBilibiliCandidates(data: Data, searchType: String) -> [SeriesMetadataCandidate] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dataMap = decoded["data"] as? [String: Any],
              let list = dataMap["result"] as? [[String: Any]]
        else { return [] }
        var out: [SeriesMetadataCandidate] = []
        for item in list.prefix(6) {
            let sid = !stringVal(item["season_id"]).isEmpty ? stringVal(item["season_id"]) : stringVal(item["media_id"])
            let rawTitle = stringVal(item["title"])
            let title = htmlTagRegex.stringByReplacingMatches(
                in: rawTitle,
                range: NSRange(rawTitle.startIndex..., in: rawTitle),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sid.isEmpty, !title.isEmpty else { continue }
            let desc = stringVal(item["desc"])
            let styles = stringVal(item["styles"])
            let isMc = isMotionComic(title: title, context: "\(styles) \(desc)")
            var year = ""
            if let pubtime = (item["pubtime"] as? NSNumber)?.doubleValue, pubtime > 0 {
                let cal = Calendar(identifier: .gregorian)
                year = "\(cal.component(.year, from: Date(timeIntervalSince1970: pubtime)))"
            }
            let cover = SeriesScraperService.upgradeCoverUrl(stringVal(item["cover"]))
            let backdrop = SeriesScraperService.upgradeCoverUrl(
                !stringVal(item["horizontal_cover_16_9"]).isEmpty
                    ? stringVal(item["horizontal_cover_16_9"])
                    : stringVal(item["horizontal_cover_16_10"])
            )
            let eps = item["eps"] as? [[String: Any]]
            let subParts = [styles, "B站官方"].filter { !$0.isEmpty }
            out.append(
                SeriesMetadataCandidate(
                    source: "bilibili",
                    subjectId: sid,
                    title: title,
                    subtitle: subParts.joined(separator: " · "),
                    year: year,
                    isTv: searchType == "media_bangumi" || (eps?.count ?? 0) > 1,
                    isMotionComic: isMc,
                    mediaBadge: isMc ? "动态漫画" : (searchType == "media_bangumi" ? "动漫" : "影视"),
                    posterUrl: cover,
                    backdropUrl: backdrop,
                    synopsis: desc,
                    episodeCount: eps?.count
                )
            )
        }
        return out
    }

    public static func parseBangumiEpisodes(data: Data, season: Int = 1) -> [EpisodeRichMetadata] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let eps = decoded["data"] as? [[String: Any]]
        else { return [] }
        var out: [EpisodeRichMetadata] = []
        for (idx, ep) in eps.enumerated() {
            let epNum: Int
            if let e = (ep["ep"] as? NSNumber)?.intValue, e > 0 {
                epNum = e
            } else if let s = (ep["sort"] as? NSNumber)?.intValue, s > 0 {
                epNum = s
            } else {
                epNum = idx + 1
            }
            let nameCn = stringVal(ep["name_cn"])
            let name = stringVal(ep["name"])
            let desc = stringVal(ep["desc"])
            let airDate = stringVal(ep["airdate"])
            let durationMin = parseRuntimeMinutes(stringVal(ep["duration"]))
            out.append(
                EpisodeRichMetadata(
                    seasonNumber: max(1, season),
                    episodeNumber: epNum,
                    title: !nameCn.isEmpty ? nameCn : (!name.isEmpty ? name : "第 \(epNum) 集"),
                    overview: desc.count >= 8 ? desc : "",
                    airDate: airDate,
                    runtimeMinutes: durationMin
                )
            )
        }
        return out.sorted { $0.episodeNumber < $1.episodeNumber }
    }

    private static func matchBilibiliSearchItem(
        data: Data,
        title: String,
        year: String = "",
        wantMotionComic: Bool = false
    ) -> [String: Any]? {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dataMap = decoded["data"] as? [String: Any],
              let list = dataMap["result"] as? [[String: Any]],
              !list.isEmpty
        else { return nil }
        let targetKey = CuratedDiscoveryService.normalizeMatchKey(title)
        guard !targetKey.isEmpty else { return nil }
        let targetYearInt = extractFourDigitYearInt(year)

        for item in list {
            let rawTitle = stringVal(item["title"])
            let cleanTitle = htmlTagRegex.stringByReplacingMatches(
                in: rawTitle,
                range: NSRange(location: 0, length: (rawTitle as NSString).length),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawOrg = stringVal(item["org_title"])
            let cleanOrg = htmlTagRegex.stringByReplacingMatches(
                in: rawOrg,
                range: NSRange(location: 0, length: (rawOrg as NSString).length),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            let candKey = CuratedDiscoveryService.normalizeMatchKey(cleanTitle)
            let orgKey = CuratedDiscoveryService.normalizeMatchKey(cleanOrg)
            let exactTitleMatch = (!candKey.isEmpty && candKey == targetKey)
                || (!orgKey.isEmpty && orgKey == targetKey)
            guard exactTitleMatch else { continue }

            let styles = stringVal(item["styles"])
            let desc = stringVal(item["desc"])
            guard SeriesScraperService.isCompatibleWorkForm(
                targetIsMotionComic: wantMotionComic,
                candidateTitle: cleanTitle,
                candidateContext: "\(cleanOrg) \(styles) \(desc)"
            ) else {
                continue
            }

            if let ty = targetYearInt,
               let pubtime = (item["pubtime"] as? NSNumber)?.doubleValue,
               pubtime > 0
            {
                let cal = Calendar(identifier: .gregorian)
                let candYear = cal.component(.year, from: Date(timeIntervalSince1970: pubtime))
                guard abs(candYear - ty) <= 1 else { continue }
            }

            return item
        }
        return nil
    }

    public static func parseBilibiliPgcEpisodes(
        data: Data,
        title: String,
        season: Int = 1,
        year: String = "",
        wantMotionComic: Bool = false
    ) -> [EpisodeRichMetadata] {
        guard let matched = matchBilibiliSearchItem(
            data: data,
            title: title,
            year: year,
            wantMotionComic: wantMotionComic
        ),
              let eps = matched["eps"] as? [[String: Any]]
        else { return [] }
        return parseBilibiliEpisodeArray(eps, season: season)
    }

    /// Parses `https://api.bilibili.com/pgc/view/web/season?season_id=...` JSON payload into episode metadata.
    public static func parseBilibiliSeasonEpisodes(data: Data, season: Int = 1) -> [EpisodeRichMetadata] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return []
        }
        let resultMap = (decoded["result"] as? [String: Any]) ?? (decoded["data"] as? [String: Any])
        guard let eps = resultMap?["episodes"] as? [[String: Any]] else {
            return []
        }
        return parseBilibiliEpisodeArray(eps, season: season)
    }

    private static func parseBilibiliEpisodeArray(_ eps: [[String: Any]], season: Int) -> [EpisodeRichMetadata] {
        var out: [EpisodeRichMetadata] = []
        var seenNums = Set<Int>()
        for (idx, ep) in eps.enumerated() {
            let badge = stringVal(ep["badge"])
            if badge.contains("预告") || badge.uppercased() == "PV" {
                continue
            }
            let rawIdx = !stringVal(ep["title"]).isEmpty ? stringVal(ep["title"]) : stringVal(ep["index_title"])
            let epNum: Int = {
                if let m = firstDigitsRegex.firstMatch(in: rawIdx, range: NSRange(rawIdx.startIndex..., in: rawIdx)),
                   let r = Range(m.range, in: rawIdx),
                   let parsed = Int(rawIdx[r]), parsed > 0
                {
                    return parsed
                }
                return idx + 1
            }()
            guard seenNums.insert(epNum).inserted else { continue }
            let rawLong = stringVal(ep["long_title"])
            let longTitle = htmlTagRegex.stringByReplacingMatches(
                in: rawLong,
                range: NSRange(rawLong.startIndex..., in: rawLong),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let cover = SeriesScraperService.upgradeCoverUrl(stringVal(ep["cover"]))
            let runtimeMinutes: Int? = {
                guard let durVal = (ep["duration"] as? NSNumber)?.doubleValue, durVal > 0 else {
                    return nil
                }
                if durVal >= 60_000 {
                    return max(1, Int((durVal / 60_000.0).rounded()))
                }
                if durVal >= 60 {
                    return max(1, Int((durVal / 60.0).rounded()))
                }
                return Int(durVal.rounded())
            }()
            let airDate: String = {
                if let pubTime = (ep["pub_time"] as? NSNumber)?.doubleValue, pubTime > 0 {
                    return formatUnixDate(pubTime)
                }
                return ""
            }()
            out.append(
                EpisodeRichMetadata(
                    seasonNumber: max(1, season),
                    episodeNumber: epNum,
                    title: longTitle.isEmpty ? "第 \(epNum) 集" : longTitle,
                    stillUrl: cover,
                    airDate: airDate,
                    runtimeMinutes: runtimeMinutes
                )
            )
        }
        return out.sorted { $0.episodeNumber < $1.episodeNumber }
    }

    /// Parses TMDB `/3/tv/{id}/season/{season}` JSON payload into episode metadata keyed by episode number.
    public static func parseTmdbSeasonEpisodes(data: Data, season: Int = 1) -> [Int: EpisodeRichMetadata] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let episodes = decoded["episodes"] as? [[String: Any]]
        else {
            return [:]
        }
        let safeSeason = max(1, season)
        var out: [Int: EpisodeRichMetadata] = [:]
        for ep in episodes {
            guard let epNum = (ep["episode_number"] as? NSNumber)?.intValue, epNum > 0 else {
                continue
            }
            let name = stringVal(ep["name"])
            let overview = stringVal(ep["overview"])
            let rawStillPath = stringVal(ep["still_path"])
            let stillUrl: String
            if !rawStillPath.isEmpty {
                let normalizedPath = rawStillPath.hasPrefix("/") ? rawStillPath : "/\(rawStillPath)"
                let rawTmdbUrl = "https://image.tmdb.org/t/p/w780\(normalizedPath)"
                stillUrl = TmdbNetworkCoordinator.shared.normalizeTmdbImageUrl(rawTmdbUrl, preferredSize: .still)
            } else {
                stillUrl = ""
            }
            let airDate = stringVal(ep["air_date"])
            let rawRuntime = (ep["runtime"] as? NSNumber)?.intValue
            let runtime = (rawRuntime != nil && rawRuntime! > 0) ? rawRuntime : nil
            let rawVote = (ep["vote_average"] as? NSNumber)?.doubleValue
            let vote = (rawVote != nil && rawVote! > 0) ? rawVote : nil

            out[epNum] = EpisodeRichMetadata(
                seasonNumber: safeSeason,
                episodeNumber: epNum,
                title: name.isEmpty ? "第 \(epNum) 集" : name,
                overview: overview,
                stillUrl: stillUrl,
                airDate: airDate,
                runtimeMinutes: runtime,
                voteAverage: vote
            )
        }
        return out
    }

    /// Parses Douban Rexxar `photos?type=S` official stills JSON, filtering strictly for landscape stills
    /// (`width > height`) and upgrading cover image URLs.
    public static func parseDoubanOfficialStills(data: Data, count: Int) -> [String] {
        guard count > 0,
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let photos = decoded["photos"] as? [[String: Any]]
        else {
            return []
        }
        var stills: [String] = []
        var seen = Set<String>()
        for photo in photos {
            if stills.count >= count { break }
            guard let img = photo["image"] as? [String: Any] else { continue }
            let large = img["large"] as? [String: Any]
            let normal = img["normal"] as? [String: Any]
            let largeUrl = stringVal(large?["url"])
            let normalUrl = stringVal(normal?["url"])
            let chosen = !largeUrl.isEmpty ? large : normal
            let rawUrl = !largeUrl.isEmpty ? largeUrl : normalUrl
            guard !rawUrl.isEmpty else { continue }

            let w = (chosen?["width"] as? NSNumber)?.intValue
                ?? (large?["width"] as? NSNumber)?.intValue
                ?? (normal?["width"] as? NSNumber)?.intValue
                ?? 0
            let h = (chosen?["height"] as? NSNumber)?.intValue
                ?? (large?["height"] as? NSNumber)?.intValue
                ?? (normal?["height"] as? NSNumber)?.intValue
                ?? 0
            guard w > h, h > 0, (Double(w) / Double(h)) <= 2.8 else { continue }

            let upgraded = SeriesScraperService.upgradeCoverUrl(rawUrl)
            guard !upgraded.isEmpty, seen.insert(upgraded).inserted else { continue }
            stills.append(upgraded)
        }
        return stills
    }

    public static func parseBingWidescreenStills(html: String, count: Int = 20) -> [String] {
        guard !html.isEmpty, count > 0 else { return [] }
        var stills: [String] = []
        var seenCoreIds = Set<String>()
        var seenUrls = Set<String>()

        let range = NSRange(html.startIndex..., in: html)
        for cardMatch in bingCardRegex.matches(in: html, range: range) {
            if stills.count >= count { break }
            let captureRange: NSRange
            if cardMatch.range(at: 1).location != NSNotFound {
                captureRange = cardMatch.range(at: 1)
            } else if cardMatch.range(at: 2).location != NSNotFound {
                captureRange = cardMatch.range(at: 2)
            } else {
                continue
            }
            guard let attrRange = Range(captureRange, in: html) else { continue }
            let cardAttr = String(html[attrRange])

            for thumbMatch in bingThumbIdRegex.matches(in: cardAttr, range: NSRange(cardAttr.startIndex..., in: cardAttr)) {
                guard let fullRange = Range(thumbMatch.range(at: 1), in: cardAttr),
                      let coreRange = Range(thumbMatch.range(at: 2), in: cardAttr)
                else { continue }

                let fullId = String(cardAttr[fullRange])
                let coreId = String(cardAttr[coreRange])
                if coreId.count < 4 || bingIgnoredThumbExtensions.contains(coreId.lowercased()) {
                    continue
                }
                if bingPortraitOipSuffixRegex.firstMatch(in: coreId, range: NSRange(coreId.startIndex..., in: coreId)) != nil {
                    break
                }
                guard seenCoreIds.insert(coreId).inserted else { break }
                let stillUrl = "https://tse1-mm.cn.bing.net/th/id/\(fullId)?w=640&h=360&c=7&r=0&o=5&pid=1.7"
                if seenUrls.insert(stillUrl).inserted {
                    stills.append(stillUrl)
                }
                break
            }
        }
        return stills
    }

    /// Extracts clean HTTPS drama/still image URLs from a 360 Baike document page,
    /// filtering out icons, logos, avatars, QR codes, and tiny placeholder graphics.
    public static func parse360BaikeStills(html: String, count: Int = 20) -> [String] {
        guard !html.isEmpty, count > 0 else { return [] }
        let blockedTokens = [
            "logo", "icon", "avatar", "qrcode", "blank", "placeholder",
            "default", "loading", "1x1", "pixel", "sprite", "badge", "emoji",
        ]
        var stills: [String] = []
        var seen = Set<String>()
        let fullRange = NSRange(html.startIndex..., in: html)
        for match in baikeImgUrlRegex.matches(in: html, range: fullRange) {
            if stills.count >= count { break }
            guard let urlRange = Range(match.range(at: 1), in: html) else { continue }
            let raw = decodeHtmlEntities(String(html[urlRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            let upgraded = SeriesScraperService.upgradeCoverUrl(raw)
            let lower = upgraded.lowercased()
            guard lower.hasPrefix("https://") else { continue }
            let pathLower = (URLComponents(string: upgraded)?.path ?? lower).lowercased()
            let isPhotoExt = pathLower.hasSuffix(".jpg")
                || pathLower.hasSuffix(".jpeg")
                || pathLower.hasSuffix(".webp")
                || pathLower.hasSuffix(".png")
            guard isPhotoExt else { continue }
            if blockedTokens.contains(where: { lower.contains($0) }) {
                continue
            }
            if seen.insert(upgraded).inserted {
                stills.append(upgraded)
            }
        }
        return stills
    }

    // MARK: - Private Network Fetchers

    private static func normalizedDedupKey(
        title: String,
        season: Int,
        extra: String,
        session: URLSession
    ) -> String {
        let normTitle = CuratedDiscoveryService.normalizeMatchKey(title)
        let titlePart = normTitle.isEmpty ? title.lowercased() : normTitle
        let sessionId = String(UInt(bitPattern: ObjectIdentifier(session)))
        return "\(titlePart)|s\(season)|\(extra)|\(sessionId)"
    }

    private static func randomBid() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        var out = ""
        out.reserveCapacity(11)
        for _ in 0..<11 {
            out.append(chars[Int.random(in: 0..<chars.count, using: &rng)])
        }
        return out
    }

    private static func extractFourDigitYearInt(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let m = baikeFourDigitYearRegex.firstMatch(in: trimmed, range: range),
              let r = Range(m.range(at: 1), in: trimmed)
        else {
            return nil
        }
        return Int(trimmed[r])
    }

    private static func pickBestTmdbTvId(
        data: Data,
        title: String,
        year: String,
        wantMotionComic: Bool = false
    ) -> Int? {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = decoded["results"] as? [[String: Any]],
              !results.isEmpty
        else {
            return nil
        }
        let targetKey = CuratedDiscoveryService.normalizeMatchKey(title)
        guard !targetKey.isEmpty else { return nil }
        let targetYearInt = extractFourDigitYearInt(year)
        var best: (id: Int, score: Double)?

        for item in results {
            guard let tvId = (item["id"] as? NSNumber)?.intValue, tvId > 0 else { continue }
            let names = [stringVal(item["name"]), stringVal(item["original_name"])].filter { !$0.isEmpty }
            let exactTitleMatch = names.contains { cand in
                let rawKey = CuratedDiscoveryService.normalizeMatchKey(cand)
                let cleanedKey = CuratedDiscoveryService.normalizeMatchKey(cleanSeriesTitle(cand))
                return (!rawKey.isEmpty && rawKey == targetKey)
                    || (!cleanedKey.isEmpty && cleanedKey == targetKey)
            }
            guard exactTitleMatch else { continue }

            let overview = stringVal(item["overview"])
            guard SeriesScraperService.isCompatibleWorkForm(
                targetIsMotionComic: wantMotionComic,
                candidateTitle: names.joined(separator: " "),
                candidateContext: overview
            ) else {
                continue
            }

            var yearBonus = 0.0
            if let ty = targetYearInt {
                let airDate = stringVal(item["first_air_date"])
                if let cy = extractFourDigitYearInt(airDate) {
                    let delta = abs(cy - ty)
                    guard delta <= 1 else { continue }
                    yearBonus = delta == 0 ? 50.0 : 15.0
                }
            }

            var titleScore = 0
            for cand in names {
                titleScore = max(
                    titleScore,
                    CuratedDiscoveryService.titleMatchScore(targetTitle: title, candidateTitle: cand)
                )
            }
            let popularity = (item["popularity"] as? NSNumber)?.doubleValue ?? 0
            let score = Double(titleScore) + yearBonus + min(popularity, 200.0) * 0.05
            if best == nil || score > best!.score {
                best = (tvId, score)
            }
        }
        return best?.id
    }

    private static func fetchDoubanOfficialStills(
        title: String,
        year: String,
        count: Int,
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [String] {
        guard count > 0 else { return [] }
        let normTarget = CuratedDiscoveryService.normalizeMatchKey(title)
        guard !normTarget.isEmpty else { return [] }
        let q = encodeQueryParam(title)
        guard let searchUrl = URL(string: "https://m.douban.com/rexxar/api/v2/search/weixin?q=\(q)&count=8") else {
            return []
        }
        let bidCookie = "bid=\(randomBid())"
        var searchReq = URLRequest(url: searchUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        searchReq.httpMethod = "GET"
        searchReq.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        searchReq.setValue("https://m.douban.com/", forHTTPHeaderField: "Referer")
        searchReq.setValue(bidCookie, forHTTPHeaderField: "Cookie")
        searchReq.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (searchData, searchResp) = try? await session.marcoData(for: searchReq),
              let searchHttp = searchResp as? HTTPURLResponse,
              (200...299).contains(searchHttp.statusCode)
        else {
            return []
        }

        let candidates = parseDoubanCandidates(data: searchData)
        guard !candidates.isEmpty else { return [] }
        let targetYearInt = extractFourDigitYearInt(year)

        var bestCandidate: SeriesMetadataCandidate?
        var bestScore = -1
        for cand in candidates {
            let normCand = CuratedDiscoveryService.normalizeMatchKey(cand.title)
            let normCleanCand = CuratedDiscoveryService.normalizeMatchKey(cleanSeriesTitle(cand.title))
            let exactTitleMatch = (!normCand.isEmpty && normCand == normTarget)
                || (!normCleanCand.isEmpty && normCleanCand == normTarget)
            guard exactTitleMatch else { continue }

            guard cand.isMotionComic == wantMotionComic,
                  SeriesScraperService.isCompatibleWorkForm(
                      targetIsMotionComic: wantMotionComic,
                      candidateTitle: cand.title,
                      candidateContext: "\(cand.subtitle) \(cand.mediaBadge)"
                  )
            else {
                continue
            }

            var yearBonus = 0
            if let ty = targetYearInt, let cy = extractFourDigitYearInt(cand.year) {
                let delta = abs(cy - ty)
                guard delta <= 1 else { continue }
                yearBonus = delta == 0 ? 40 : 15
            }

            let matchScore = CuratedDiscoveryService.titleMatchScore(targetTitle: title, candidateTitle: cand.title)
            let tvBonus = cand.isTv ? 10 : 0
            let total = matchScore + yearBonus + tvBonus
            if total > bestScore {
                bestScore = total
                bestCandidate = cand
            }
        }

        guard let picked = bestCandidate else {
            return []
        }

        let kind = picked.isTv ? "tv" : "movie"
        guard let photosUrl = URL(
            string: "https://m.douban.com/rexxar/api/v2/\(kind)/\(encodePathSegment(picked.subjectId))/photos?type=S&start=0&count=35"
        ) else {
            return []
        }
        var photosReq = URLRequest(url: photosUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        photosReq.httpMethod = "GET"
        photosReq.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        photosReq.setValue("https://m.douban.com/movie/subject/\(picked.subjectId)/", forHTTPHeaderField: "Referer")
        photosReq.setValue(bidCookie, forHTTPHeaderField: "Cookie")
        photosReq.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (photosData, photosResp) = try? await session.marcoData(for: photosReq),
              let photosHttp = photosResp as? HTTPURLResponse,
              (200...299).contains(photosHttp.statusCode)
        else {
            return []
        }
        return parseDoubanOfficialStills(data: photosData, count: count)
    }

    private static func fetchBingWidescreenStills(
        cleanedTitle: String,
        year: String,
        count: Int,
        session: URLSession,
        allowWarmupRetry: Bool
    ) async -> [String] {
        guard count > 0 else { return [] }
        let yearHint = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryText = yearHint.isEmpty
            ? "\"\(cleanedTitle)\" 电视剧 剧照 画面 -动态漫画 -模板 -素材"
            : "\"\(cleanedTitle)\" \(yearHint) 电视剧 剧照 画面 -动态漫画 -模板 -素材"
        let encoded = encodeQueryParam(queryText)
        guard let url = URL(
            string: "https://cn.bing.com/images/async?q=\(encoded)&first=1&count=35&qft=+filterui:aspect-wide"
        ) else {
            return []
        }

        func fetchOnce() async -> [String] {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            req.httpMethod = "GET"
            req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://cn.bing.com/", forHTTPHeaderField: "Referer")
            req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
            req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

            guard let (data, resp) = try? await session.marcoData(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode)
            else {
                return []
            }
            let html = String(decoding: data, as: UTF8.self)
            return parseBingWidescreenStills(html: html, count: count)
        }

        let first = await fetchOnce()
        if !first.isEmpty || !allowWarmupRetry {
            return first
        }
        if let warmUrl = URL(string: "https://cn.bing.com/") {
            var warmReq = URLRequest(url: warmUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            warmReq.httpMethod = "GET"
            warmReq.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
            warmReq.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            _ = try? await session.marcoData(for: warmReq)
        }
        return await fetchOnce()
    }

    private static func fetchDoubanCandidates(query: String, session: URLSession) async -> [SeriesMetadataCandidate] {
        let q = encodeQueryParam(query)
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/search/weixin?q=\(q)&count=12") else {
            return []
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "GET"
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.douban.com/", forHTTPHeaderField: "Referer")
        req.setValue("bid=\(randomBid())", forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return [] }
        return parseDoubanCandidates(data: data)
    }

    private static func fetchDoubanSubjectDetail(
        subjectId: String,
        kind: String,
        bidCookie: String,
        session: URLSession
    ) async -> SeriesMetadataCandidate? {
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/\(kind)/\(encodePathSegment(subjectId))") else {
            return nil
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = "GET"
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.douban.com/movie/subject/\(subjectId)/", forHTTPHeaderField: "Referer")
        req.setValue(bidCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return nil }
        return parseDoubanDetailPayload(data: data, subjectId: subjectId, isTv: kind == "tv")
    }

    private static func fetchDoubanWideStill(
        subjectId: String,
        kind: String,
        bidCookie: String,
        session: URLSession
    ) async -> String? {
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/\(kind)/\(encodePathSegment(subjectId))/photos?type=S&start=0&count=8") else {
            return nil
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = "GET"
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.douban.com/movie/subject/\(subjectId)/", forHTTPHeaderField: "Referer")
        req.setValue(bidCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return nil }
        return parseDoubanStillBackdrop(data: data)
    }

    private static func fetchBangumiCandidates(query: String, session: URLSession) async -> [SeriesMetadataCandidate] {
        let encoded = encodePathSegment(query)
        guard let url = URL(string: "https://api.bgm.tv/search/subject/\(encoded)?responseGroup=large") else {
            return []
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "GET"
        req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return [] }
        return parseBangumiCandidates(data: data)
    }

    private static func fetchBilibiliCandidates(query: String, session: URLSession) async -> [SeriesMetadataCandidate] {
        var out: [SeriesMetadataCandidate] = []
        let q = encodeQueryParam(query)
        for stype in ["media_bangumi", "media_ft"] {
            guard let url = URL(string: "https://api.bilibili.com/x/web-interface/search/type?search_type=\(stype)&keyword=\(q)") else {
                continue
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            req.httpMethod = "GET"
            req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://search.bilibili.com/", forHTTPHeaderField: "Referer")
            req.setValue("https://search.bilibili.com", forHTTPHeaderField: "Origin")
            req.setValue(bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await session.marcoData(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
            else { continue }
            out.append(contentsOf: parseBilibiliCandidates(data: data, searchType: stype))
        }
        return out
    }

    /// Strictly verifies that a fetched 360 Baike document actually describes `targetTitle`
    /// (exact normalized `<h1>`/`<title>` title match, release year within ±1 when present,
    /// compatible work-form, and no Mainland China entry mismatched to an overseas drama).
    public static func verify360BaikeDocumentMatches(
        html: String,
        targetTitle: String,
        year: String = "",
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false
    ) -> Bool {
        guard !html.isEmpty else { return false }
        let targetCleaned = cleanSeriesTitle(targetTitle)
        let targetKey = CuratedDiscoveryService.normalizeMatchKey(
            targetCleaned.isEmpty ? targetTitle : targetCleaned
        )
        guard !targetKey.isEmpty else { return false }

        let fullRange = NSRange(html.startIndex..., in: html)

        func stripHtml(_ raw: String) -> String {
            let noTags = htmlTagRegex.stringByReplacingMatches(
                in: raw,
                range: NSRange(raw.startIndex..., in: raw),
                withTemplate: " "
            )
            return decodeHtmlEntities(noTags)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func stripBaikeDecorations(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            s = baikeTitleSuffixRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            s = baikeDisambigSuffixRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return s
        }

        var h1MainTitle = ""
        var h1FullContext = ""
        if let m = baikeH1Regex.firstMatch(in: html, range: fullRange),
           let r = Range(m.range(at: 1), in: html)
        {
            let h1Inner = String(html[r])
            h1FullContext = stripHtml(h1Inner)
            let h1NoSub = baikeSubtitleSpanRegex.stringByReplacingMatches(
                in: h1Inner,
                range: NSRange(h1Inner.startIndex..., in: h1Inner),
                withTemplate: ""
            )
            h1MainTitle = stripHtml(h1NoSub)
        }

        var titleTagText = ""
        if let m = baikeTitleTagRegex.firstMatch(in: html, range: fullRange),
           let r = Range(m.range(at: 1), in: html)
        {
            titleTagText = stripHtml(String(html[r]))
        }

        var metaDesc = ""
        if let m = baikeMetaDescRegex.firstMatch(in: html, range: fullRange) {
            if m.range(at: 1).location != NSNotFound, let r = Range(m.range(at: 1), in: html) {
                metaDesc = decodeHtmlEntities(String(html[r])).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if m.range(at: 2).location != NSNotFound, let r = Range(m.range(at: 2), in: html) {
                metaDesc = decodeHtmlEntities(String(html[r])).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let primaryRawTitle = !h1MainTitle.isEmpty ? h1MainTitle : titleTagText
        guard !primaryRawTitle.isEmpty else { return false }

        let strippedDocTitle = stripBaikeDecorations(primaryRawTitle)
        let docKey = CuratedDiscoveryService.normalizeMatchKey(strippedDocTitle)
        let cleanedDocKey = CuratedDiscoveryService.normalizeMatchKey(cleanSeriesTitle(strippedDocTitle))
        let exactTitleMatch = (!docKey.isEmpty && docKey == targetKey)
            || (!cleanedDocKey.isEmpty && cleanedDocKey == targetKey)
        guard exactTitleMatch else { return false }

        // Enforce bidirectional work-form consistency (motion-comic vs standard drama/anime).
        let workFormContext = "\(h1FullContext) \(titleTagText) \(metaDesc)"
        guard SeriesScraperService.isCompatibleWorkForm(
            targetIsMotionComic: wantMotionComic,
            candidateTitle: primaryRawTitle,
            candidateContext: workFormContext
        ) else {
            return false
        }

        // Inspect header / infobox window (first 25k chars) so footer "related entries" cannot pollute checks.
        let headerSlice = String(html.prefix(25_000))
        let headerPlainText = stripHtml(headerSlice)

        // Release year compatibility (±1 year when both target and Baike entry specify years).
        if let targetYearInt = extractFourDigitYearInt(year) {
            var docYears: [Int] = []
            let headerRange = NSRange(headerPlainText.startIndex..., in: headerPlainText)
            for m in baikeReleaseYearContextRegex.matches(in: headerPlainText, range: headerRange) {
                if let r = Range(m.range(at: 1), in: headerPlainText), let y = Int(headerPlainText[r]) {
                    docYears.append(y)
                }
            }
            let titleAndMeta = "\(h1FullContext) \(titleTagText) \(metaDesc)"
            let metaRange = NSRange(titleAndMeta.startIndex..., in: titleAndMeta)
            for m in baikeFourDigitYearRegex.matches(in: titleAndMeta, range: metaRange) {
                if let r = Range(m.range(at: 1), in: titleAndMeta), let y = Int(titleAndMeta[r]) {
                    docYears.append(y)
                }
            }
            if !docYears.isEmpty {
                let yearMatches = docYears.contains { abs($0 - targetYearInt) <= 1 }
                guard yearMatches else { return false }
            }
        }

        // Overseas vs Mainland China region verification: never attach a Mainland Baike entry to an overseas drama.
        let targetAreaCombined = "\(area) \(tag)".trimmingCharacters(in: .whitespacesAndNewlines)
        let mainlandCues = ["中国大陆", "中国内地", "内地", "国产", "大陆剧", "大陆"]
        let overseasCues = [
            "澳大利亚", "澳洲", "澳剧", "美国", "美剧", "英国", "英剧", "欧美",
            "日本", "日剧", "韩国", "韩剧", "泰国", "泰剧", "法国", "德国",
            "加拿大", "西班牙", "意大利", "印度", "新加坡", "海外", "新西兰",
            "瑞典", "丹麦", "挪威", "俄罗斯", "墨西哥", "巴西",
        ]
        let targetIsMainland = mainlandCues.contains { targetAreaCombined.contains($0) }
        let targetIsOverseas = !targetIsMainland && overseasCues.contains { targetAreaCombined.contains($0) }
        if targetIsOverseas {
            var regionText = ""
            let headerRange = NSRange(headerPlainText.startIndex..., in: headerPlainText)
            if let rm = baikeRegionFieldRegex.firstMatch(in: headerPlainText, range: headerRange),
               let rr = Range(rm.range, in: headerPlainText)
            {
                regionText = String(headerPlainText[rr])
            } else {
                regionText = "\(h1FullContext) \(titleTagText) \(metaDesc)"
            }
            let docSaysMainland = mainlandCues.contains { regionText.contains($0) }
            let docSaysOverseas = overseasCues.contains { regionText.contains($0) } || regionText.contains("合拍")
            if docSaysMainland && !docSaysOverseas {
                return false
            }
        }

        return true
    }

    private static func coalesced360BaikeBundle(
        title: String,
        season: Int,
        year: String = "",
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> BaikeDocBundle {
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let dedupKey = normalizedDedupKey(
            title: title,
            season: season,
            extra: "baike|\(trimmedYear)|\(trimmedArea)|\(trimmedTag)|mc\(wantMotionComic ? "1" : "0")",
            session: session
        )
        return await inFlightBaikeBundle.run(key: dedupKey) {
            var bestEpisodes: [EpisodeRichMetadata] = []
            var collectedStills: [String] = []
            var seenStills = Set<String>()

            for sq in ["\(title) 分集剧情", title] {
                guard let searchUrl = URL(string: "https://baike.so.com/search/?q=\(Self.encodeQueryParam(sq))") else { continue }
                var req = URLRequest(url: searchUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
                req.httpMethod = "GET"
                req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                req.setValue("text/html,*/*;q=0.8", forHTTPHeaderField: "Accept")
                guard let (data, resp) = try? await session.marcoData(for: req),
                      let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
                else { continue }
                let searchHtml = String(decoding: data, as: UTF8.self)
                var links: [String] = []
                var seen = Set<String>()
                for m in Self.baikeDocLinkRegex.matches(in: searchHtml, range: NSRange(searchHtml.startIndex..., in: searchHtml)) {
                    if let r = Range(m.range, in: searchHtml) {
                        var link = String(searchHtml[r])
                        if link.hasPrefix("http://") { link = "https://" + link.dropFirst(7) }
                        if seen.insert(link).inserted { links.append(link) }
                        if links.count >= 2 { break }
                    }
                }
                for docLink in links {
                    guard let docUrl = URL(string: docLink) else { continue }
                    var docReq = URLRequest(url: docUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
                    docReq.httpMethod = "GET"
                    docReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                    docReq.setValue("text/html,*/*;q=0.8", forHTTPHeaderField: "Accept")
                    guard let (docData, docResp) = try? await session.marcoData(for: docReq),
                          let docHttp = docResp as? HTTPURLResponse, (200...299).contains(docHttp.statusCode)
                    else { continue }
                    let docHtml = String(decoding: docData, as: UTF8.self)
                    guard Self.verify360BaikeDocumentMatches(
                        html: docHtml,
                        targetTitle: title,
                        year: trimmedYear,
                        area: trimmedArea,
                        tag: trimmedTag,
                        wantMotionComic: wantMotionComic
                    ) else {
                        continue
                    }
                    let docStills = Self.parse360BaikeStills(html: docHtml, count: 20)
                    for still in docStills where seenStills.insert(still).inserted {
                        collectedStills.append(still)
                    }
                    if bestEpisodes.isEmpty {
                        let parsed = Self.parse360BaikeEpisodes(html: docHtml, season: season)
                        if !parsed.isEmpty {
                            bestEpisodes = parsed
                        }
                    }
                    if !bestEpisodes.isEmpty {
                        return BaikeDocBundle(episodes: bestEpisodes, stills: collectedStills)
                    }
                }
            }
            return BaikeDocBundle(episodes: bestEpisodes, stills: collectedStills)
        }
    }

    private static func fetch360BaikeEpisodes(
        title: String,
        season: Int,
        year: String = "",
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [EpisodeRichMetadata] {
        await coalesced360BaikeBundle(
            title: title,
            season: season,
            year: year,
            area: area,
            tag: tag,
            wantMotionComic: wantMotionComic,
            session: session
        ).episodes
    }

    private static func fetch360BaikeStills(
        title: String,
        season: Int,
        count: Int,
        year: String = "",
        area: String = "",
        tag: String = "",
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [String] {
        guard count > 0 else { return [] }
        let stills = await coalesced360BaikeBundle(
            title: title,
            season: season,
            year: year,
            area: area,
            tag: tag,
            wantMotionComic: wantMotionComic,
            session: session
        ).stills
        return Array(stills.prefix(count))
    }

    private static func fetchBangumiEpisodes(
        title: String,
        season: Int,
        year: String,
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [EpisodeRichMetadata] {
        let targetKey = CuratedDiscoveryService.normalizeMatchKey(title)
        guard !targetKey.isEmpty else { return [] }
        let targetYearInt = extractFourDigitYearInt(year)
        let candidates = await fetchBangumiCandidates(query: title, session: session)

        var bestCandidate: SeriesMetadataCandidate?
        var bestScore = -1.0
        for cand in candidates {
            let titleKey = CuratedDiscoveryService.normalizeMatchKey(cand.title)
            let cleanedTitleKey = CuratedDiscoveryService.normalizeMatchKey(cleanSeriesTitle(cand.title))
            let subtitleKey = CuratedDiscoveryService.normalizeMatchKey(cand.subtitle)
            let exactTitleMatch = (!titleKey.isEmpty && titleKey == targetKey)
                || (!cleanedTitleKey.isEmpty && cleanedTitleKey == targetKey)
                || (!subtitleKey.isEmpty && subtitleKey == targetKey)
            guard exactTitleMatch else { continue }

            guard cand.isMotionComic == wantMotionComic,
                  SeriesScraperService.isCompatibleWorkForm(
                      targetIsMotionComic: wantMotionComic,
                      candidateTitle: cand.title,
                      candidateContext: "\(cand.subtitle) \(cand.mediaBadge) \(cand.synopsis)"
                  )
            else {
                continue
            }

            var yearBonus = 0.0
            if let ty = targetYearInt, let cy = extractFourDigitYearInt(cand.year) {
                let delta = abs(cy - ty)
                guard delta <= 1 else { continue }
                yearBonus = delta == 0 ? 40.0 : 15.0
            }

            let score = yearBonus + (cand.rating ?? 0.0)
            if score > bestScore {
                bestScore = score
                bestCandidate = cand
            }
        }

        guard let best = bestCandidate,
              let epUrl = URL(string: "https://api.bgm.tv/v0/episodes?subject_id=\(best.subjectId)&limit=100&offset=0")
        else { return [] }
        var req = URLRequest(url: epUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = "GET"
        req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return [] }
        return parseBangumiEpisodes(data: data, season: season)
    }

    private static func coalescedBilibiliPgcEpisodes(
        title: String,
        season: Int,
        year: String,
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [EpisodeRichMetadata] {
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let dedupKey = normalizedDedupKey(
            title: title,
            season: season,
            extra: "bili|\(trimmedYear)|mc\(wantMotionComic ? "1" : "0")",
            session: session
        )
        return await inFlightBilibiliPgc.run(key: dedupKey) {
            await Self.fetchBilibiliPgcEpisodes(
                title: title,
                season: season,
                year: trimmedYear,
                wantMotionComic: wantMotionComic,
                session: session
            )
        }
    }

    private static func fetchBilibiliPgcEpisodes(
        title: String,
        season: Int,
        year: String,
        wantMotionComic: Bool = false,
        session: URLSession
    ) async -> [EpisodeRichMetadata] {
        let q = encodeQueryParam(title)
        for stype in ["media_bangumi", "media_ft"] {
            guard let url = URL(string: "https://api.bilibili.com/x/web-interface/search/type?search_type=\(stype)&keyword=\(q)") else {
                continue
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.httpMethod = "GET"
            req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://search.bilibili.com/", forHTTPHeaderField: "Referer")
            req.setValue("https://search.bilibili.com", forHTTPHeaderField: "Origin")
            req.setValue(bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await session.marcoData(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode)
            else { continue }

            let inlineEps = parseBilibiliPgcEpisodes(
                data: data,
                title: title,
                season: season,
                year: year,
                wantMotionComic: wantMotionComic
            )
            let hasCovers = inlineEps.contains { !$0.stillUrl.isEmpty }
            if !inlineEps.isEmpty && hasCovers {
                return inlineEps
            }

            if let matched = matchBilibiliSearchItem(
                data: data,
                title: title,
                year: year,
                wantMotionComic: wantMotionComic
            ) {
                let seasonId = !stringVal(matched["season_id"]).isEmpty
                    ? stringVal(matched["season_id"])
                    : stringVal(matched["media_id"])
                if !seasonId.isEmpty,
                   let seasonUrl = URL(
                       string: "https://api.bilibili.com/pgc/view/web/season?season_id=\(encodeQueryParam(seasonId))"
                   )
                {
                    var seasonReq = URLRequest(url: seasonUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
                    seasonReq.httpMethod = "GET"
                    seasonReq.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
                    seasonReq.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
                    seasonReq.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
                    seasonReq.setValue(bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
                    seasonReq.setValue("application/json", forHTTPHeaderField: "Accept")
                    if let (seasonData, seasonResp) = try? await session.marcoData(for: seasonReq),
                       let seasonHttp = seasonResp as? HTTPURLResponse,
                       (200...299).contains(seasonHttp.statusCode)
                    {
                        let seasonEps = parseBilibiliSeasonEpisodes(data: seasonData, season: season)
                        if !seasonEps.isEmpty {
                            return seasonEps
                        }
                    }
                }
            }

            if !inlineEps.isEmpty {
                return inlineEps
            }
        }
        return []
    }

    private static func formatUnixDate(_ unixSeconds: Double) -> String {
        guard unixSeconds > 0 else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? TimeZone(secondsFromGMT: 0)!
        let comps = cal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: unixSeconds))
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return "" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    // MARK: - Formatting Helpers

    private static func isMotionComic(title: String, context: String) -> Bool {
        SeriesScraperService.isMotionComicText(title, extraContext: context)
    }

    private static func parseRuntimeMinutes(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.components(separatedBy: ":")
        if parts.count == 3, let h = Int(parts[0]), let m = Int(parts[1]) {
            return h * 60 + m
        }
        if parts.count == 2, let m = Int(parts[0]) {
            return m
        }
        if let m = firstDigitsRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r = Range(m.range, in: trimmed),
           let val = Int(trimmed[r]), val > 0
        {
            return val
        }
        return nil
    }

    private static func decodeHtmlEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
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

    private static func encodePathSegment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#&+")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func stringVal(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }
}

// MARK: - SeriesScraperService (1:1 Port of flutter/lib/core/series_scraper.dart)

/// Unified series-identity classifier, 3-tier episode-number scraper,
/// cross-line deterministic episode matcher, and cover URL upgrader.
public enum SeriesScraperService {
    private static let motionComicRe = try! NSRegularExpression(
        pattern: #"动态漫画|动态漫|漫动画|漫剧|有声漫画|有声漫|条漫|沙雕动画|动画漫画|国产动态漫"#,
        options: [.caseInsensitive]
    )
    private static let audioBookRe = try! NSRegularExpression(
        pattern: #"[\(（\[【·\s](?:音频|有声书|有声小说|广播剧|多人有声剧)[\)）\]】\s$]|（音频）|\(音频\)"#,
        options: [.caseInsensitive]
    )
    private static let recapRe = try! NSRegularExpression(
        pattern: #"(?:^|[\s_·\-—:：\(（\[【])(?:解说|速看|剧情解析|合集解说|深度解说|一口气看完)"#,
        options: [.caseInsensitive]
    )
    private static let gameRe = try! NSRegularExpression(
        pattern: #"手游网|游戏下载|全集下载|端游|网游|手游攻略|客户端下载|官方手游"#,
        options: [.caseInsensitive]
    )
    private static let asciiRomanSequelRe = try! NSRegularExpression(
        pattern: #"(?<=[\u4e00-\u9fff\s·:：\-—])(III|II|IV|VI|V)(?=$|[\u4e00-\u9fff\s·:：\-—\(（\[【])"#,
        options: []
    )
    private static let cnOrdinalSequelRe = try! NSRegularExpression(
        pattern: #"第\s*([一二三四五六七八九十百两兩〇零]{1,6})\s*([季部辑篇集话話回])"#,
        options: []
    )
    private static let htmlTagRe = try! NSRegularExpression(pattern: #"<[^>]+>"#, options: [])
    private static let baikeTitleSuffixRe = try! NSRegularExpression(
        pattern: #"_360百科.*$|-360百科.*$|_百度百科.*$"#,
        options: []
    )
    private static let bracketedRe = try! NSRegularExpression(
        pattern: #"[\(（\[【].*?[\)）\]】]"#,
        options: []
    )
    private static let broadcastTailRe = try! NSRegularExpression(
        pattern: #"[\s·\-—:：]*(?:更新至|更至|更新到|连载至|全\s*\d+\s*[集期话篇章]|共\s*\d+\s*[集期话篇章]|已完结|完结).*$"#,
        options: []
    )
    private static let cnSeasonClauseRe = try! NSRegularExpression(
        pattern: #"[\s·\-—:：]*(?:年番\s*[0-9一二三四五六七八九十]*|第[0-9一二三四五六七八九十百零〇]+[季部集期篇章话])"#,
        options: []
    )
    private static let enSeasonClauseRe = try! NSRegularExpression(
        pattern: #"(?:^|[\s·\-—:：_]+)(?:Season[\s._\-]*0*\d{1,2}|[Ss]0*\d{1,2})(?=$|[\s·\-—:：_\(（\[【])"#,
        options: [.caseInsensitive]
    )
    private static let shortQualityRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:4K|2160[pP]|1080[pP]|720[pP]|HD|BD|HDR|SDR|TC|TS)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let cnEditionTailRe = try! NSRegularExpression(
        pattern: #"[\s·\-—:：]*(?:臻彩|杜比视界|杜比|高码|原盘|国粤双语|国语|粤语|中字|双语|超清|高清|蓝光|未删减版?|完整版?|抢先版?)\s*$"#,
        options: []
    )
    private static let trailingYearRe = try! NSRegularExpression(
        pattern: #"(?:19|20)\d{2}\s*$"#,
        options: []
    )
    private static let coreStripPunctRe = try! NSRegularExpression(
        pattern: #"[《》〈〉「」『』"“”'‘’：:·—\-\s_!！?？,，.。]"#,
        options: []
    )
    private static let multiSpaceRe = try! NSRegularExpression(pattern: #"\s+"#, options: [])

    private static let specialKeywordRe = try! NSRegularExpression(
        pattern: #"(?:预告|抢先看|片花|花絮|特辑|特典|彩蛋|幕后|采访|访谈|宣发|宣传片|定档|先导片?|总集篇|精编|纯享|加更|合集说明|群聊|二维码|广告|番外|特别篇|剧场版|小剧场|片头曲|片尾曲|主题曲|(?<![A-Za-z])(?:SP|OVA|OAD|PV|CM|OP|ED|MV|OST|NCOP|NCED|Trailer|Preview|Teaser|Extras?|Bonus|Making|Behind)(?![A-Za-z]))"#,
        options: [.caseInsensitive]
    )
    private static let seasonOnlyRe = try! NSRegularExpression(
        pattern: #"(?:第\s*0*([0-9一二三四五六七八九十两兩]{1,4})\s*[季部]|(?:^|[^A-Za-z0-9])(?:season\s*0*(\d{1,2})|[Ss]0*(\d{1,2})(?![0-9A-Za-z])))"#,
        options: [.caseInsensitive]
    )
    private static let sxeExtractRe = try! NSRegularExpression(
        pattern: #"(?:^|[^A-Za-z0-9])[Ss]0*(\d{1,2})[\s._\-]*[Ee][Pp]?0*(\d{1,4})(?:\s*[-~]\s*[Ee]?[Pp]?0*(\d{1,4}))?(?![0-9])"#,
        options: []
    )
    private static let cnEpExtractRe = try! NSRegularExpression(
        pattern: #"第\s*0*([0-9一二三四五六七八九十百千万两〇零]{1,6})\s*(?:[-~至到]\s*0*([0-9]{1,4})\s*)?[集话話回章]"#,
        options: []
    )
    private static let cnVarietyIssueRe = try! NSRegularExpression(pattern: #"第\s*\d+\s*期"#, options: [])
    private static let epPrefixRe = try! NSRegularExpression(
        pattern: #"(?:^|[\s._\-\[\(【（])(?:EP|Ep|ep|E)\s*0*(\d{1,4})(?:\s*[-~]\s*(?:EP|Ep|ep|E)?0*(\d{1,4}))?(?![0-9A-Za-z])"#,
        options: []
    )
    private static let bracketEpRe = try! NSRegularExpression(
        pattern: #"[\[\(【（]\s*0*(\d{1,4})\s*(?:[-~]\s*0*(\d{1,4})\s*)?(?:集|话|完|完结|END|v\d)?\s*[\]\)】）]"#,
        options: [.caseInsensitive]
    )
    private static let standaloneNumRe = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z])0*(\d{1,4})(?:\s*[-~]\s*0*(\d{1,4}))?(?![0-9A-Za-z])"#,
        options: []
    )
    private static let pureNumericRe = try! NSRegularExpression(
        pattern: #"^0*\d{1,4}(?:\s*[-~]\s*0*\d{1,4})?$"#,
        options: []
    )
    private static let anyDigitsRe = try! NSRegularExpression(
        pattern: #"(?<![0-9])\d{1,4}(?![0-9])"#,
        options: []
    )
    private static let techNoiseRe = try! NSRegularExpression(
        pattern: #"\[\s*\d+(?:\.\d+)?\s*[KMGT]?B\s*\]|\(\s*\d+(?:\.\d+)?\s*[KMGT]?B\s*\)|(?<![A-Za-z0-9])(?:4K|8K|2K|UHD|FHD|HD|BD|BluRay|Blu-?Ray|WEB-?DL|WEBRip|BDRip|HDRip|DVDRip|REMUX|2160[pP]|1440[pP]|1080[pPiI]|720[pP]|576[pP]|480[pP]|360[pP]|(?:24|25|30|50|60|120)\s*(?:fps|帧|Hz)|(?:8|10|12)\s*bit|[HxXx]\.?26[45]|HEVC|AVC|AV1|VP9|MPEG[24]|HDR10\+?|HDR|SDR|DoVi|DV|Dolby|Atmos|DDP\s*5\.1|DD\s*5\.1|DTS(?:-?HD)?|AAC\s*2\.0|FLAC|AC3|5\.1|7\.1|2\.0|60帧|120帧|高帧率|高码率?|臻彩|杜比视界|杜比|原盘|蓝光|超清|高清|国粤双语|国语|粤语|中字|双语|简繁|内封|内嵌|无水印|官中)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let fileExtRe = try! NSRegularExpression(
        pattern: #"\.(?:mp4|mkv|ts|m2ts|flv|avi|mov|rmvb|wmv|webm|m3u8|iso)$"#,
        options: [.caseInsensitive]
    )
    private static let boundedYearRe = try! NSRegularExpression(
        pattern: #"(?<![0-9])(?:19[5-9]\d|20[0-3]\d)(?![0-9])"#,
        options: []
    )
    private static let cnSeasonStripRe = try! NSRegularExpression(
        pattern: #"第\s*[0-9一二三四五六七八九十两]+\s*[季部]"#,
        options: []
    )
    private static let enSeasonStripRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])Season[\s._\-]*0*\d{1,2}(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let shortSeasonStripRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])[Ss]0*\d{1,2}(?![A-Za-z0-9])"#,
        options: []
    )
    private static let resolutionDimRe = try! NSRegularExpression(
        pattern: #"\b\d{3,4}\s*[xX×]\s*\d{3,4}\b"#,
        options: []
    )
    private static let sharedPrefixTailTrimRe = try! NSRegularExpression(
        pattern: #"(?:[Ss]\d*[Ee]?|[Ee][Pp]?|\d+)$"#,
        options: []
    )
    private static let dirEnSeasonRe = try! NSRegularExpression(
        pattern: #"(?:^|[\s._\-\[\(【（])(?:Season[\s._\-]*0*(\d{1,2})|[Ss]0*(\d{1,2}))(?=$|[\s._\-\]\)】）])"#,
        options: [.caseInsensitive]
    )
    private static let dirCnSeasonRe = try! NSRegularExpression(
        pattern: #"第\s*([0-9一二三四五六七八九十两]+)\s*[季部]"#,
        options: []
    )
    private static let delimitedFullDateRe = try! NSRegularExpression(
        pattern: #"(?<!\d)((?:19|20)\d{2})[.\-/年_](0?[1-9]|1[0-2])[.\-/月_](0?[1-9]|[12]\d|3[01])(?:\s*[日期])?(?!\d)"#,
        options: []
    )
    private static let compactFullDateRe = try! NSRegularExpression(
        pattern: #"(?<!\d)((?:19|20)\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?![0-9])"#,
        options: []
    )
    private static let partMarkerRe = try! NSRegularExpression(
        pattern: #"(?:上集|中集|下集|前篇|中篇|后篇|上篇|下篇|上部|中部|下部|上卷|中卷|下卷|完结篇|终篇|最终篇|[（(\[【]\s*[上中下]\s*[)）\]】]|(?<![A-Za-z0-9])(?:part|pt|disc|cd)\.?\s*(?:0*\d+|III|II|I)(?![A-Za-z0-9]))"#,
        options: [.caseInsensitive]
    )
    private static let partEnNumRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:part|pt|disc|cd)\.?\s*0*([1-9])(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let partEnRomanRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:part|pt)\.?\s*(III|II|I)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let partCn1Re = try! NSRegularExpression(
        pattern: #"(?:上篇|上部|上卷|上集|前篇|前部|[（(\[【]\s*上\s*[)）\]】]|(?<=[集话話回期章节\d])\s*上(?:\s*$|[（(\[【\s._\-]))"#,
        options: []
    )
    private static let partCn2Re = try! NSRegularExpression(
        pattern: #"(?:下篇|下部|下卷|下集|后篇|后部|[（(\[【]\s*下\s*[)）\]】]|(?<=[集话話回期章节\d])\s*下(?:\s*$|[（(\[【\s._\-]))"#,
        options: []
    )
    private static let partCnMidRe = try! NSRegularExpression(
        pattern: #"(?:中篇|中部|中卷|中集|[（(\[【]\s*中\s*[)）\]】]|(?<=[集话話回期章节\d])\s*中(?:\s*$|[（(\[【\s._\-]))"#,
        options: []
    )
    private static let partCnFinalRe = try! NSRegularExpression(
        pattern: #"(?:完结篇|终篇|最终篇)"#,
        options: []
    )
    private static let derivativeWorkMarkerRe = try! NSRegularExpression(
        pattern: #"外传|番外|前传|后传|后篇|剧场版|特别篇|总集篇|电影版|(?<![A-Za-z])(?:OVA|OAD|SP|Movie|Spin-?off|Side\s*Story|Gaiden|Another\s*Story|Extra)(?![A-Za-z])"#,
        options: [.caseInsensitive]
    )
    private static let singleMovieFeatureNoiseRe = try! NSRegularExpression(
        pattern: #"(?:正片|完整版?|未删减版?|抢先版?|蓝光|原盘|超清|高清|标清|枪版|国语|粤语|英语|日语|韩语|中字|双语|中英双字|国粤双语|臻彩|杜比视界|杜比|高码|修复版?|独播|电影|全片|TC|TS|HD|BD|DVD|4K|2K|8K|1080[pP]|2160[pP]|720[pP]|HDR10\+?|HDR|SDR)"#,
        options: [.caseInsensitive]
    )
    private static let emptyBracketsRe = try! NSRegularExpression(
        pattern: #"[\[\(【（]\s*[\]\)】）]"#,
        options: []
    )
    private static let qnmobPhotoRe = try! NSRegularExpression(
        pattern: #"/view/photo/large/public/(p\d+\.[a-z]+)"#,
        options: [.caseInsensitive]
    )
    private static let bgmCoverSizeRe = try! NSRegularExpression(
        pattern: #"/pic/cover/[csgm]/"#,
        options: []
    )
    private static let tagPositiveIntRe = try! NSRegularExpression(
        pattern: #"^0*(\d{1,4})(?:/\d+)?$"#,
        options: []
    )
    private static let dvStandaloneRe = try! NSRegularExpression(
        pattern: #"(?<![A-Z])DV(?![A-Z])"#,
        options: []
    )
    private static let fps60TagRe = try! NSRegularExpression(
        pattern: #"60\s*(?:FPS|帧)"#,
        options: [.caseInsensitive]
    )
    private static let sizeBracketRe = try! NSRegularExpression(
        pattern: #"[\[\(]\s*(\d+(?:\.\d+)?\s*[GM]B)\s*[\]\)]"#,
        options: [.caseInsensitive]
    )

    private static let volatileQueryParams: Set<String> = [
        "expires", "exp", "sign", "sig", "signature", "token", "stoken",
        "auth", "auth_key", "t", "ts", "timestamp", "wssecret", "wstime",
        "key", "api_key", "playsessionid",
        "x-amz-signature", "x-amz-credential", "x-amz-date",
        "x-amz-expires", "x-amz-security-token",
    ]

    // MARK: - 1. Work-Form Classification & Sequel Normalization

    public static func detectWorkForm(
        title: String,
        tag: String = "",
        remarks: String = ""
    ) -> MediaWorkForm {
        let combined = "\(title) \(tag) \(remarks)"
        if matches(motionComicRe, in: combined) { return .motionComic }
        if matches(audioBookRe, in: combined) { return .audioBook }
        if matches(recapRe, in: title) { return .recap }
        if matches(gameRe, in: combined) { return .game }
        return .standard
    }

    public static let countdownSpamTokens: [String] = [
        "距离上线", "倒计时", "开播倒计时", "上线倒计时", "定档倒计时",
    ]

    public static func containsCountdownOrPromotionalNoise(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if countdownSpamTokens.contains(where: { lower.contains($0) }) {
            return true
        }
        if lower.contains("距上线") || lower.contains("countdown") {
            return true
        }
        return false
    }

    public static func isMotionComicText(_ title: String, extraContext: String = "") -> Bool {
        detectWorkForm(title: title, tag: extraContext) == .motionComic
    }

    public static func isMotionComic(
        video: CmsVideo,
        override: SeriesScrapeOverride? = nil
    ) -> Bool {
        if override?.isMotionComic == true {
            return true
        }
        let extra = "\(video.tag) \(video.remarks) \(override?.matchedTitle ?? "")"
        return isMotionComicText(video.title, extraContext: extra)
    }

    public static func isCompatibleWorkForm(
        targetIsMotionComic: Bool,
        candidateTitle: String,
        candidateContext: String = ""
    ) -> Bool {
        let candForm = detectWorkForm(title: candidateTitle, tag: candidateContext)
        return targetIsMotionComic ? (candForm == .motionComic) : (candForm == .standard)
    }

    /// Unified artwork candidate gate:
    /// 1. Always rejects countdown / promotional spam (e.g. `距离上线`, `倒计时`, `开播倒计时`).
    /// 2. Always rejects audio books, recaps, and game assets.
    /// 3. Strictly enforces bidirectional hard isolation between motion comics (`动态漫画/动态漫/漫剧`)
    ///    and standard 3D/2D anime / live-action works.
    public static func isAllowedArtworkCandidate(
        wantMotionComic: Bool,
        candidateTitle: String,
        candidateContext: String = "",
        candidateUrl: String = ""
    ) -> Bool {
        let combined = "\(candidateTitle) \(candidateContext) \(candidateUrl)"
        if containsCountdownOrPromotionalNoise(combined) {
            return false
        }
        let candForm = detectWorkForm(
            title: candidateTitle,
            tag: candidateContext,
            remarks: candidateUrl
        )
        if candForm == .audioBook || candForm == .recap || candForm == .game {
            return false
        }
        return wantMotionComic ? (candForm == .motionComic) : (candForm == .standard)
    }

    /// Normalizes full-width Roman numerals (`Ⅰ..Ⅹ`), ASCII sequel Roman numerals (`II..VI`)
    /// adjacent to CJK/delimiters, and Chinese ordinal numerals (`第二季` -> `第2季`) without
    /// mangling English words (`VIP`, `AI`) or title nouns (`三体`).
    public static func normalizeSequelNumerals(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "Ⅰ", with: "1")
            .replacingOccurrences(of: "Ⅱ", with: "2")
            .replacingOccurrences(of: "Ⅲ", with: "3")
            .replacingOccurrences(of: "Ⅳ", with: "4")
            .replacingOccurrences(of: "Ⅴ", with: "5")
            .replacingOccurrences(of: "Ⅵ", with: "6")
            .replacingOccurrences(of: "Ⅶ", with: "7")
            .replacingOccurrences(of: "Ⅷ", with: "8")
            .replacingOccurrences(of: "Ⅸ", with: "9")
            .replacingOccurrences(of: "Ⅹ", with: "10")

        s = replaceMatches(asciiRomanSequelRe, in: s) { m, str in
            guard let r = Range(m.range(at: 1), in: str) else { return nil }
            switch String(str[r]) {
            case "II": return "2"
            case "III": return "3"
            case "IV": return "4"
            case "V": return "5"
            case "VI": return "6"
            default: return nil
            }
        }

        s = replaceMatches(cnOrdinalSequelRe, in: s) { m, str in
            guard let rNum = Range(m.range(at: 1), in: str),
                  let rUnit = Range(m.range(at: 2), in: str),
                  let parsed = parseChineseInt(String(str[rNum]).replacingOccurrences(of: "兩", with: "两"))
            else { return nil }
            return "第\(parsed)\(str[rUnit])"
        }

        return s
    }

    public static func parseChineseInt(_ token: String) -> Int? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "兩", with: "两")
        guard !trimmed.isEmpty else { return nil }
        if let arabic = Int(trimmed) { return arabic }
        let digits: [Character: Int] = [
            "零": 0, "〇": 0,
            "一": 1, "壹": 1,
            "二": 2, "两": 2, "贰": 2,
            "三": 3, "叁": 3,
            "四": 4, "肆": 4,
            "五": 5, "伍": 5,
            "六": 6, "陆": 6,
            "七": 7, "柒": 7,
            "八": 8, "捌": 8,
            "九": 9, "玖": 9,
        ]
        var total = 0
        var current = 0
        var seen = false
        for ch in trimmed {
            if let d = digits[ch] {
                current = d
                seen = true
            } else if ch == "十" || ch == "拾" {
                total += (current == 0 ? 1 : current) * 10
                current = 0
                seen = true
            } else if ch == "百" || ch == "佰" {
                total += (current == 0 ? 1 : current) * 100
                current = 0
                seen = true
            } else if ch == "千" || ch == "仟" {
                total += (current == 0 ? 1 : current) * 1000
                current = 0
                seen = true
            } else {
                return nil
            }
        }
        return seen ? (total + current) : nil
    }

    public static func normalizeWorkCoreTitle(_ rawTitle: String) -> String {
        var s = rawTitle
        s = replaceAll(htmlTagRe, in: s, with: "")
        s = replaceAll(baikeTitleSuffixRe, in: s, with: "")
        s = replaceAll(bracketedRe, in: s, with: "")
        s = replaceAll(motionComicRe, in: s, with: "")
        s = replaceAll(broadcastTailRe, in: s, with: "")
        s = replaceAll(cnSeasonClauseRe, in: s, with: "")
        s = replaceAll(enSeasonClauseRe, in: s, with: "")
        s = replaceAll(shortQualityRe, in: s, with: "")
        s = replaceAll(cnEditionTailRe, in: s, with: "")
        s = replaceAll(trailingYearRe, in: s, with: "")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        s = normalizeSequelNumerals(s)
        s = replaceAll(coreStripPunctRe, in: s, with: "")
        return s.lowercased()
    }

    public static func cleanSearchTitle(_ rawTitle: String) -> String {
        let strippedHtml = replaceAll(htmlTagRe, in: rawTitle, with: "")
        var s = CanonicalTitleCleaner.clean(strippedHtml)
        guard !s.isEmpty else { return "" }
        let withoutMotion = replaceAll(motionComicRe, in: s, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !withoutMotion.isEmpty { s = withoutMotion }
        let withoutBroadcast = replaceAll(broadcastTailRe, in: s, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !withoutBroadcast.isEmpty { s = withoutBroadcast }
        let withoutEdition = replaceAll(cnEditionTailRe, in: s, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !withoutEdition.isEmpty { s = withoutEdition }
        s = replaceAll(multiSpaceRe, in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractSeasonNumber(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = normalizeSequelNumerals(trimmed)
        if let m = firstMatch(sxeExtractRe, in: normalized),
           let sStr = captureGroup(m, 1, in: normalized),
           let n = Int(sStr), n > 0 && n <= 99
        {
            return n
        }
        if let m = firstMatch(seasonOnlyRe, in: normalized) {
            let raw = captureGroup(m, 1, in: normalized)
                ?? captureGroup(m, 2, in: normalized)
                ?? captureGroup(m, 3, in: normalized)
            if let raw = raw, let n = parseChineseInt(raw), n > 0 && n <= 99 {
                return n
            }
        }
        return nil
    }

    public static func extractFullDateKey(_ rawName: String) -> String {
        if let m = firstMatch(delimitedFullDateRe, in: rawName),
           let y = captureGroup(m, 1, in: rawName),
           let mo = captureGroup(m, 2, in: rawName),
           let d = captureGroup(m, 3, in: rawName)
        {
            let mm = mo.count == 1 ? "0\(mo)" : mo
            let dd = d.count == 1 ? "0\(d)" : d
            return "\(y)\(mm)\(dd)"
        }
        if let m = firstMatch(compactFullDateRe, in: rawName),
           let y = captureGroup(m, 1, in: rawName),
           let mo = captureGroup(m, 2, in: rawName),
           let d = captureGroup(m, 3, in: rawName)
        {
            return "\(y)\(mo)\(d)"
        }
        return ""
    }

    public static func extractEpisodePartTag(_ rawName: String) -> String {
        let s = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if let m = firstMatch(partEnNumRe, in: s), let d = captureGroup(m, 1, in: s) {
            return "part\(d)"
        }
        if let m = firstMatch(partEnRomanRe, in: s), let r = captureGroup(m, 1, in: s) {
            switch r.uppercased() {
            case "I": return "part1"
            case "II": return "part2"
            case "III": return "part3"
            default: break
            }
        }
        if matches(partCn1Re, in: s) { return "part1" }
        if matches(partCn2Re, in: s) { return "part2" }
        if matches(partCnMidRe, in: s) { return "part_mid" }
        if matches(partCnFinalRe, in: s) { return "final" }
        return ""
    }

    // MARK: - 2. Stable Episode Key

    /// Derives a stable file or item identifier for `episode`, stripping volatile
    /// signed query parameters (`expires`, `sign`, `token`, `auth_key`, `t`, `wsSecret`,
    /// `wsTime`, `stoken`, etc.) so manual calibrations persist across token refreshes.
    public static func stableEpisodeKey(for episode: CmsEpisode) -> String {
        let rawUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawUrl.lowercased().hasPrefix("mmemby://play?"),
           let comps = URLComponents(string: rawUrl),
           let itemId = comps.queryItems?.first(where: { $0.name.lowercased() == "id" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !itemId.isEmpty
        {
            return "emby:\(itemId)"
        }
        if rawUrl.hasPrefix("/") || rawUrl.lowercased().hasPrefix("file://") {
            let path: String
            if rawUrl.lowercased().hasPrefix("file://"), let u = URL(string: rawUrl) {
                path = u.path
            } else {
                path = rawUrl
            }
            return "file:\(path.replacingOccurrences(of: "\\", with: "/"))"
        }
        if !rawUrl.isEmpty {
            if let comps = URLComponents(string: rawUrl),
               let scheme = comps.scheme?.lowercased(), !scheme.isEmpty
            {
                let host = (comps.host ?? "").lowercased()
                let port = comps.port.map { ":\($0)" } ?? ""
                let path = comps.path
                let kept: [String] = (comps.queryItems ?? [])
                    .compactMap { item -> (String, String)? in
                        let lk = item.name.lowercased()
                        guard !volatileQueryParams.contains(lk),
                              let val = item.value, !val.isEmpty
                        else { return nil }
                        return (item.name, val)
                    }
                    .sorted { lhs, rhs in
                        if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
                        return lhs.1 < rhs.1
                    }
                    .map { "\($0.0)=\($0.1)" }
                let q = kept.isEmpty ? "" : "?\(kept.joined(separator: "&"))"
                return "url:\(scheme)://\(host)\(port)\(path)\(q)"
            }
            return "url:\(rawUrl)"
        }
        return "name:\(episode.name.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    // MARK: - 3. 3-Tier Line & Single-Episode Scraping Engine

    private struct ParsedNameSignal {
        var season: Int?
        var ep: Int?
        var endEp: Int?
        var isSpecial: Bool
        var specialTag: String
        var cleanSpecialLabel: String
        var confidence: Double
        var hasExplicitMarker: Bool
        var isVarietyDate: Bool
        var varietyLabel: String
    }

    private struct ContainerTagEvidence {
        var season: Int?
        var ep: Int?
        var endEp: Int?
        var isSpecial: Bool
        var specialTag: String
        var workTitle: String
        var summary: String
        var hasConflict: Bool
        var conflictReasons: [String]
    }

    public static func scrapeEpisode(
        _ episode: CmsEpisode,
        originalIndex: Int = 0,
        seriesTitle: String = "",
        episodeOffset: Int = 0,
        manualCalibration: EpisodeManualCalibration? = nil,
        legacyManualEpisodeOverride: Int? = nil,
        runtimeContainerTags: [String: String] = [:],
        constantNumbers: Set<Int> = [],
        sharedPrefix: String = ""
    ) -> ScrapedEpisodeInfo {
        let stableKey = stableEpisodeKey(for: episode)
        let origFileName = extractOriginalFileName(episode)
        let dirPath = extractDirectoryPath(episode)
        let qualityTag = extractQualityTag(origFileName.isEmpty ? episode.name : origFileName)

        // Tier 1: User-confirmed manual calibration always wins.
        if let cal = manualCalibration,
           cal.isSpecial || (cal.episodeNumber ?? 0) > 0 || (cal.seasonNumber ?? 0) > 0 || !cal.workTitle.isEmpty
        {
            if cal.isSpecial {
                var details = ["用户已确认为特别篇/预告"]
                if !origFileName.isEmpty { details.append("原文件名：\(origFileName)") }
                return ScrapedEpisodeInfo(
                    originalIndex: originalIndex,
                    rawName: episode.name,
                    originalFileName: origFileName,
                    stableKey: stableKey,
                    seasonNumber: cal.seasonNumber,
                    isSpecial: true,
                    specialTag: "特别篇",
                    qualityTag: qualityTag,
                    displayLabel: "特别篇",
                    confidence: 1.0,
                    hasManualOverride: true,
                    status: .special,
                    evidenceSource: "用户已确认",
                    evidenceDetails: details,
                    recognizedWorkTitle: cal.workTitle.isEmpty ? seriesTitle : cal.workTitle
                )
            }
            if let epNum = cal.episodeNumber, epNum > 0 {
                let label = formatEpisodeDisplayLabel(season: cal.seasonNumber, ep: epNum, endEp: nil)
                var details = ["用户已确认：\(label)"]
                if !origFileName.isEmpty { details.append("原文件名：\(origFileName)") }
                return ScrapedEpisodeInfo(
                    originalIndex: originalIndex,
                    rawName: episode.name,
                    originalFileName: origFileName,
                    stableKey: stableKey,
                    seasonNumber: cal.seasonNumber,
                    rawEpisodeNumber: epNum,
                    effectiveEpisodeNumber: epNum,
                    isSpecial: false,
                    qualityTag: qualityTag,
                    displayLabel: label,
                    confidence: 1.0,
                    hasManualOverride: true,
                    status: .confirmed,
                    evidenceSource: "用户已确认",
                    evidenceDetails: details,
                    recognizedWorkTitle: cal.workTitle.isEmpty ? seriesTitle : cal.workTitle
                )
            }
        }
        if let legacy = legacyManualEpisodeOverride, legacy > 0 {
            var details = ["用户已确认：第 \(legacy) 集"]
            if !origFileName.isEmpty { details.append("原文件名：\(origFileName)") }
            return ScrapedEpisodeInfo(
                originalIndex: originalIndex,
                rawName: episode.name,
                originalFileName: origFileName,
                stableKey: stableKey,
                rawEpisodeNumber: legacy,
                effectiveEpisodeNumber: legacy,
                isSpecial: false,
                qualityTag: qualityTag,
                displayLabel: "第 \(legacy) 集",
                confidence: 1.0,
                hasManualOverride: true,
                status: .confirmed,
                evidenceSource: "用户已确认",
                evidenceDetails: details,
                recognizedWorkTitle: seriesTitle
            )
        }

        // Tier 2: Structured source query metadata (e.g. mmemby://play?season=2&episode=5) & container tags.
        let structuredMeta = extractStructuredUrlSeasonEpisode(episode.url)
        let hasStructured = structuredMeta.season != nil || structuredMeta.episode != nil
        let structuredIsEmby = episode.url.lowercased().hasPrefix("mmemby://")
        let structuredSpecial = hasStructured && (structuredMeta.season == 0 || structuredMeta.episode == 0)
        let structuredSeason: Int? = (structuredMeta.season ?? 0) > 0 ? structuredMeta.season : nil
        let structuredEp: Int? = (structuredMeta.episode ?? 0) > 0 ? structuredMeta.episode : nil

        let tagEv = parseContainerTagEvidence(runtimeContainerTags, seriesTitle: seriesTitle)
        let hasTagEvidence = tagEv.season != nil || tagEv.ep != nil || tagEv.isSpecial || tagEv.hasConflict

        // Tier 3: Display name, originalFileName, and directoryPath parsed independently.
        let dirSeason = extractDirectorySeason(dirPath)
        let trimmedLabel = episode.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasNonGeneratedLabel = !episode.nameIsGenerated && !trimmedLabel.isEmpty
        let labelSig: ParsedNameSignal? = hasNonGeneratedLabel
            ? parseNameSignals(
                trimmedLabel,
                seriesTitle: seriesTitle,
                constantNumbers: constantNumbers,
                sharedPrefix: sharedPrefix
            )
            : nil
        let hasDistinctOrigFile = !origFileName.isEmpty && (!hasNonGeneratedLabel || origFileName != trimmedLabel)
        let origFileSig: ParsedNameSignal? = hasDistinctOrigFile
            ? parseNameSignals(
                origFileName,
                seriesTitle: seriesTitle,
                constantNumbers: constantNumbers,
                sharedPrefix: sharedPrefix
            )
            : nil

        var labelOrigConflict = false
        var labelOrigConflictReasons: [String] = []
        if let ls = labelSig, let os = origFileSig {
            let labelExplicit = ls.isSpecial || ls.hasExplicitMarker
            let origExplicit = os.isSpecial || os.hasExplicitMarker
            if labelExplicit && origExplicit {
                if ls.isSpecial != os.isSpecial && (ls.ep != nil || os.ep != nil) {
                    labelOrigConflict = true
                    labelOrigConflictReasons.append("片源显示名（「\(trimmedLabel)」）与原文件名（「\(origFileName)」）的正片/特别篇标记冲突")
                }
                if let lSeason = ls.season, let oSeason = os.season, lSeason != oSeason {
                    labelOrigConflict = true
                    labelOrigConflictReasons.append(
                        String(format: "片源显示名季号(S%02d)与原文件名季号(S%02d)冲突", lSeason, oSeason)
                    )
                }
                if let lEp = ls.ep, let oEp = os.ep, lEp != oEp {
                    labelOrigConflict = true
                    labelOrigConflictReasons.append(
                        String(format: "片源显示名集号(E%02d)与原文件名集号(E%02d)冲突", lEp, oEp)
                    )
                }
            }
        }

        let labelHasSignal = labelSig.map { $0.isSpecial || $0.ep != nil || $0.season != nil || $0.isVarietyDate } ?? false
        let origHasSignal = origFileSig.map { $0.isSpecial || $0.ep != nil || $0.season != nil || $0.isVarietyDate } ?? false

        let fileSig: ParsedNameSignal
        if labelHasSignal, let ls = labelSig {
            if let os = origFileSig, !labelOrigConflict {
                fileSig = ParsedNameSignal(
                    season: ls.season ?? os.season,
                    ep: ls.ep ?? os.ep,
                    endEp: ls.endEp ?? os.endEp,
                    isSpecial: ls.isSpecial,
                    specialTag: ls.specialTag,
                    cleanSpecialLabel: ls.cleanSpecialLabel,
                    confidence: max(ls.confidence, os.confidence),
                    hasExplicitMarker: ls.hasExplicitMarker || os.hasExplicitMarker,
                    isVarietyDate: ls.isVarietyDate,
                    varietyLabel: ls.varietyLabel
                )
            } else {
                fileSig = ls
            }
        } else if let os = origFileSig {
            fileSig = os
        } else {
            fileSig = parseNameSignals("", seriesTitle: seriesTitle, constantNumbers: constantNumbers, sharedPrefix: sharedPrefix)
        }

        var details: [String] = []
        if !origFileName.isEmpty {
            details.append("原文件名：\(origFileName)")
        } else {
            details.append("片源未提供集名与文件名")
        }
        if hasStructured {
            let srcLabel = structuredIsEmby ? "Emby 结构化季集" : "片源结构化季集"
            if structuredSpecial {
                details.append("\(srcLabel)：特别篇")
            } else {
                let sStr = structuredSeason.map { String(format: "S%02d", $0) } ?? ""
                let eStr = structuredEp.map { String(format: "E%02d", $0) } ?? ""
                details.append("\(srcLabel)：\(sStr)\(eStr)")
            }
        }
        if hasTagEvidence {
            details.append("文件内部标签：\(tagEv.summary)")
        }
        if let ds = dirSeason {
            details.append("目录标记：第 \(ds) 季")
        }
        if let ls = labelSig, let os = origFileSig, hasDistinctOrigFile && labelHasSignal && origHasSignal {
            if ls.isSpecial {
                details.append("显示名特别篇标记：\(ls.specialTag)")
            } else if let ep = ls.ep, ep > 0 {
                details.append("显示名标记：\(formatEpisodeDisplayLabel(season: ls.season, ep: ep, endEp: ls.endEp))")
            }
            if os.isSpecial {
                details.append("文件名特别篇标记：\(os.specialTag)")
            } else if let ep = os.ep, ep > 0 {
                details.append("文件名标记：\(formatEpisodeDisplayLabel(season: os.season, ep: ep, endEp: os.endEp))")
            }
        } else if fileSig.isSpecial {
            details.append("文件名特别篇标记：\(fileSig.specialTag)")
        } else if let ep = fileSig.ep, ep > 0 {
            details.append("文件名标记：\(formatEpisodeDisplayLabel(season: fileSig.season, ep: ep, endEp: fileSig.endEp))")
        } else if let s = fileSig.season {
            details.append("文件名季标记：第 \(s) 季")
        }

        // Cross-evidence conflict detection.
        var conflict = tagEv.hasConflict || (!hasStructured && !hasTagEvidence && labelOrigConflict)
        var conflictReasons: [String] = tagEv.conflictReasons
        if !hasStructured && !hasTagEvidence {
            conflictReasons.append(contentsOf: labelOrigConflictReasons)
        }

        if hasStructured && hasTagEvidence {
            if structuredSpecial != tagEv.isSpecial && (structuredEp != nil || tagEv.ep != nil) {
                conflict = true
                conflictReasons.append("片源结构化信息与文件内部标签的正片/特别篇属性冲突")
            }
            if let ss = structuredSeason, let ts = tagEv.season, ss != ts {
                conflict = true
                conflictReasons.append(String(format: "片源季号(S%02d)与文件内部标签季号(S%02d)冲突", ss, ts))
            }
            if let se = structuredEp, let te = tagEv.ep, se != te {
                conflict = true
                conflictReasons.append(String(format: "片源集号(E%02d)与文件内部标签集号(E%02d)冲突", se, te))
            }
        }

        let p2Season = structuredSeason ?? tagEv.season
        let p2Ep = structuredEp ?? tagEv.ep
        let p2Special = structuredSpecial || (!hasStructured && tagEv.isSpecial)
        let hasP2 = hasStructured || hasTagEvidence

        if hasP2 {
            if fileSig.hasExplicitMarker {
                if fileSig.isSpecial != p2Special && (p2Ep != nil || fileSig.ep != nil) {
                    conflict = true
                    conflictReasons.append("文件内部/片源标注与原文件名的正片/预告标记冲突")
                }
                if let ps = p2Season, let fs = fileSig.season, ps != fs {
                    conflict = true
                    conflictReasons.append(String(format: "标注季号(S%02d)与原文件名季号(S%02d)冲突", ps, fs))
                }
                if let pe = p2Ep, let fe = fileSig.ep, pe != fe {
                    conflict = true
                    conflictReasons.append(String(format: "标注集号(E%02d)与原文件名集号(E%02d)冲突", pe, fe))
                }
            }
            if let ps = p2Season, let ds = dirSeason, ps != ds {
                conflict = true
                conflictReasons.append(String(format: "标注季号(S%02d)与目录季号(S%02d)冲突", ps, ds))
            }
        } else {
            if let ds = dirSeason, let fs = fileSig.season, ds != fs {
                conflict = true
                conflictReasons.append(String(format: "目录季号(S%02d)与原文件名季号(S%02d)冲突", ds, fs))
            }
            if let ds = dirSeason, let os = origFileSig, let oSeason = os.season,
               oSeason != fileSig.season, ds != oSeason
            {
                conflict = true
                conflictReasons.append(String(format: "目录季号(S%02d)与原文件名季号(S%02d)冲突", ds, oSeason))
            }
        }

        let recognizedWork: String = {
            if let cal = manualCalibration, !cal.workTitle.isEmpty { return cal.workTitle }
            if !tagEv.workTitle.isEmpty { return tagEv.workTitle }
            return seriesTitle
        }()

        if conflict {
            return ScrapedEpisodeInfo(
                originalIndex: originalIndex,
                rawName: episode.name,
                originalFileName: origFileName,
                stableKey: stableKey,
                seasonNumber: p2Season ?? fileSig.season ?? dirSeason,
                qualityTag: qualityTag,
                displayLabel: "待确认",
                confidence: 0.0,
                status: .needsConfirmation,
                evidenceSource: "多证据冲突 · 待确认",
                evidenceDetails: conflictReasons + details,
                hasConflict: true,
                recognizedWorkTitle: recognizedWork
            )
        }

        // Commit Tier 2 (Structured / Container tags).
        if hasP2 {
            if p2Special {
                let label = !tagEv.specialTag.isEmpty ? tagEv.specialTag : "特别篇"
                return ScrapedEpisodeInfo(
                    originalIndex: originalIndex,
                    rawName: episode.name,
                    originalFileName: origFileName,
                    stableKey: stableKey,
                    isSpecial: true,
                    specialTag: label,
                    qualityTag: qualityTag,
                    displayLabel: label,
                    confidence: 0.98,
                    status: .special,
                    evidenceSource: hasStructured ? (structuredIsEmby ? "Emby 结构化季集" : "片源结构化季集") : "文件内部标签",
                    evidenceDetails: details,
                    recognizedWorkTitle: recognizedWork
                )
            }
            let combinedSeason = p2Season ?? fileSig.season ?? dirSeason
            if let combinedEp = p2Ep ?? fileSig.ep, combinedEp > 0 {
                let effective = max(1, combinedEp + episodeOffset)
                let endRaw = tagEv.endEp ?? fileSig.endEp
                let effectiveEnd = (endRaw != nil && endRaw! > combinedEp) ? (endRaw! + episodeOffset) : nil
                let label = formatEpisodeDisplayLabel(season: combinedSeason, ep: effective, endEp: effectiveEnd)
                let srcBasis = hasStructured
                    ? (structuredIsEmby ? "Emby 结构化季集" : "片源结构化季集")
                    : (p2Season != nil ? "文件内部标签" : (dirSeason != nil ? "文件内部标签 + 目录标记" : "文件内部标签"))
                return ScrapedEpisodeInfo(
                    originalIndex: originalIndex,
                    rawName: episode.name,
                    originalFileName: origFileName,
                    stableKey: stableKey,
                    seasonNumber: combinedSeason,
                    rawEpisodeNumber: combinedEp,
                    endEpisodeNumber: endRaw,
                    effectiveEpisodeNumber: effective,
                    isSpecial: false,
                    qualityTag: qualityTag,
                    displayLabel: label,
                    confidence: 0.99,
                    status: .autoMatched,
                    evidenceSource: srcBasis,
                    evidenceDetails: details,
                    recognizedWorkTitle: recognizedWork
                )
            }
        }

        // Commit Tier 3 (Original filename & directory markers).
        let partTag = extractEpisodePartTag(episode.name)
        let dateKey = extractFullDateKey(episode.name)
        if fileSig.isSpecial {
            return ScrapedEpisodeInfo(
                originalIndex: originalIndex,
                rawName: episode.name,
                originalFileName: origFileName,
                stableKey: stableKey,
                seasonNumber: fileSig.season ?? dirSeason,
                rawEpisodeNumber: fileSig.ep,
                isSpecial: true,
                specialTag: fileSig.specialTag,
                partTag: partTag,
                dateKey: dateKey,
                qualityTag: qualityTag,
                displayLabel: fileSig.cleanSpecialLabel,
                confidence: fileSig.confidence,
                status: .special,
                evidenceSource: "原文件名特别篇标记",
                evidenceDetails: details,
                recognizedWorkTitle: recognizedWork
            )
        }

        if fileSig.isVarietyDate {
            return ScrapedEpisodeInfo(
                originalIndex: originalIndex,
                rawName: episode.name,
                originalFileName: origFileName,
                stableKey: stableKey,
                seasonNumber: fileSig.season ?? dirSeason,
                partTag: partTag,
                dateKey: dateKey,
                qualityTag: qualityTag,
                displayLabel: fileSig.varietyLabel,
                confidence: fileSig.confidence,
                status: .autoMatched,
                evidenceSource: "原文件名期数标记",
                evidenceDetails: details,
                recognizedWorkTitle: recognizedWork
            )
        }

        if let ep = fileSig.ep, ep > 0 {
            let combinedSeason = fileSig.season ?? dirSeason
            let effective = max(1, ep + episodeOffset)
            let effectiveEnd = (fileSig.endEp != nil && fileSig.endEp! > ep) ? (fileSig.endEp! + episodeOffset) : nil
            let baseLabel = formatEpisodeDisplayLabel(season: combinedSeason, ep: effective, endEp: effectiveEnd)
            let basis = (dirSeason != nil && fileSig.season == nil) ? "目录与原文件名标记" : "原文件名标记"
            var info = ScrapedEpisodeInfo(
                originalIndex: originalIndex,
                rawName: episode.name,
                originalFileName: origFileName,
                stableKey: stableKey,
                seasonNumber: combinedSeason,
                rawEpisodeNumber: ep,
                endEpisodeNumber: fileSig.endEp,
                effectiveEpisodeNumber: effective,
                isSpecial: false,
                partTag: partTag,
                dateKey: dateKey,
                qualityTag: qualityTag,
                displayLabel: baseLabel,
                confidence: fileSig.confidence,
                status: .autoMatched,
                evidenceSource: basis,
                evidenceDetails: details,
                recognizedWorkTitle: recognizedWork
            )
            if !partTag.isEmpty {
                info.displayLabel = "\(baseLabel)\(info.partDisplaySuffix)"
            }
            return info
        }

        // Insufficient evidence -> needsConfirmation
        return ScrapedEpisodeInfo(
            originalIndex: originalIndex,
            rawName: episode.name,
            originalFileName: origFileName,
            stableKey: stableKey,
            seasonNumber: fileSig.season ?? dirSeason,
            partTag: partTag,
            dateKey: dateKey,
            qualityTag: qualityTag,
            displayLabel: "待确认",
            confidence: 0.0,
            status: .needsConfirmation,
            evidenceSource: "信息不足 · 待确认",
            evidenceDetails: details,
            recognizedWorkTitle: recognizedWork
        )
    }

    /// Scrapes every episode in `episodes` together, detecting shared prefixes,
    /// constant series numbers (`>= 80%` threshold), specials/trailers, container tags,
    /// cross-evidence conflicts (`needsConfirmation`), and scrambled source ordering.
    public static func scrapeLineEpisodes(
        episodes: [CmsEpisode],
        seriesTitle: String,
        override: EpisodeScrapeOverride? = nil,
        seriesOverride: SeriesScrapeOverride? = nil,
        runtimeContainerTags: [String: [String: String]] = [:]
    ) -> LineEpisodeScrapeResult {
        guard !episodes.isEmpty else {
            return LineEpisodeScrapeResult()
        }

        let effectiveOffset = (seriesOverride?.episodeOffset ?? 0) != 0
            ? (seriesOverride?.episodeOffset ?? 0)
            : (override?.episodeOffset ?? 0)
        var manualOverrides = override?.manualEpisodeMap ?? [:]
        if let sOverrides = seriesOverride?.episodeNumberOverrides {
            for (k, v) in sOverrides { manualOverrides[k] = v }
        }
        let calibrations = seriesOverride?.episodeCalibrations ?? [:]

        // 1. Shared prefix & constant-number (>= 80% frequency) detection.
        let strippedNames: [String] = episodes.map { ep in
            let basis: String
            if ep.nameIsGenerated {
                basis = extractOriginalFileName(ep)
            } else {
                let trimmed = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
                basis = trimmed.isEmpty ? extractOriginalFileName(ep) : trimmed
            }
            return stripSeriesTitleFromEpisode(stripFileExtension(basis), seriesTitle: seriesTitle)
        }

        var sharedPrefix = ""
        if strippedNames.count >= 3 {
            var prefixUnits = Array(strippedNames[0].utf16)
            for i in 1..<strippedNames.count where !prefixUnits.isEmpty {
                let curUnits = Array(strippedNames[i].utf16)
                let limit = min(prefixUnits.count, curUnits.count)
                var j = 0
                while j < limit && prefixUnits[j] == curUnits[j] {
                    j += 1
                }
                prefixUnits = Array(prefixUnits[0..<j])
            }
            var prefix = String(utf16CodeUnits: prefixUnits, count: prefixUnits.count)
            prefix = replaceAll(sharedPrefixTailTrimRe, in: prefix, with: "")
            if prefix.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                sharedPrefix = prefix
            }
        }

        var constantNumbers = Set<Int>()
        if episodes.count >= 4 {
            var numFreq: [Int: Int] = [:]
            for raw in strippedNames {
                let denoised = replaceAll(techNoiseRe, in: raw, with: " ")
                var uniqueNums = Set<Int>()
                let range = NSRange(denoised.startIndex..., in: denoised)
                for m in anyDigitsRe.matches(in: denoised, range: range) {
                    if let r = Range(m.range, in: denoised), let n = Int(denoised[r]) {
                        uniqueNums.insert(n)
                    }
                }
                for n in uniqueNums {
                    numFreq[n, default: 0] += 1
                }
            }
            let threshold = Int(ceil(Double(episodes.count) * 0.8))
            for (num, freq) in numFreq where freq >= threshold {
                constantNumbers.insert(num)
            }
        }

        // 2. Scrape each episode.
        var scraped: [ScrapedEpisodeInfo] = []
        scraped.reserveCapacity(episodes.count)
        var regularInfos: [ScrapedEpisodeInfo] = []
        var specialIndices: [Int] = []
        var unparsedIndices: [Int] = []

        for (i, ep) in episodes.enumerated() {
            let key = stableEpisodeKey(for: ep)
            let cal = calibrations[key]
            let legacyManual = manualOverrides[key] ?? manualOverrides[ep.name]
            let tags = runtimeContainerTags[key] ?? [:]
            let info = scrapeEpisode(
                ep,
                originalIndex: i,
                seriesTitle: seriesTitle,
                episodeOffset: effectiveOffset,
                manualCalibration: cal,
                legacyManualEpisodeOverride: legacyManual,
                runtimeContainerTags: tags,
                constantNumbers: constantNumbers,
                sharedPrefix: sharedPrefix
            )
            scraped.append(info)
            if info.isSpecial {
                specialIndices.append(i)
            } else if info.resolvedEpisodeNumber != nil {
                regularInfos.append(info)
            } else {
                unparsedIndices.append(i)
            }
        }

        // 2b. Attach non-binding suggestions for `待确认` items.
        if !unparsedIndices.isEmpty {
            var seasonCounts: [Int: Int] = [:]
            for r in regularInfos {
                if let s = r.seasonNumber, s > 0 {
                    seasonCounts[s, default: 0] += 1
                }
            }
            var dominantSeason: Int?
            var bestCount = 0
            for (s, cnt) in seasonCounts where cnt > bestCount {
                bestCount = cnt
                dominantSeason = s
            }
            for idx in unparsedIndices {
                let cur = scraped[idx]
                var suggestedEp: Int?
                var suggestedSeason = cur.seasonNumber ?? dominantSeason
                if idx > 0, let prevEp = scraped[idx - 1].resolvedEpisodeNumber {
                    suggestedEp = prevEp + 1
                    suggestedSeason = suggestedSeason ?? scraped[idx - 1].seasonNumber
                } else if idx + 1 < scraped.count, let nextEp = scraped[idx + 1].resolvedEpisodeNumber, nextEp > 1 {
                    suggestedEp = nextEp - 1
                    suggestedSeason = suggestedSeason ?? scraped[idx + 1].seasonNumber
                } else {
                    suggestedEp = max(1, idx + 1 + effectiveOffset)
                }
                scraped[idx] = cur.withSuggestions(
                    suggestedSeasonNumber: suggestedSeason,
                    suggestedEpisodeNumber: suggestedEp
                )
            }
        }

        // 3. Detect scrambled source order.
        var scrambled = false
        if regularInfos.count >= 2 {
            var ascSteps = 0
            var descSteps = 0
            for i in 1..<regularInfos.count {
                let prev = regularInfos[i - 1]
                let cur = regularInfos[i]
                let prevKey = (prev.seasonNumber ?? 0) * 100_000 + (prev.effectiveEpisodeNumber ?? 0)
                let curKey = (cur.seasonNumber ?? 0) * 100_000 + (cur.effectiveEpisodeNumber ?? 0)
                if curKey > prevKey { ascSteps += 1 }
                if curKey < prevKey { descSteps += 1 }
            }
            let isCleanAsc = descSteps == 0
            let isCleanDesc = ascSteps == 0
            if !isCleanAsc && !isCleanDesc {
                scrambled = true
            } else if isCleanDesc && regularInfos.count >= 3 {
                scrambled = true
            }
        }
        if !scrambled, let firstSp = specialIndices.first, let lastReg = regularInfos.last,
           firstSp < lastReg.originalIndex
        {
            scrambled = true
        }

        let sortedRegular = regularInfos.sorted { a, b in
            let sa = a.seasonNumber ?? 0
            let sb = b.seasonNumber ?? 0
            if sa != sb { return sa < sb }
            let ea = a.effectiveEpisodeNumber ?? 0
            let eb = b.effectiveEpisodeNumber ?? 0
            if ea != eb { return ea < eb }
            return a.originalIndex < b.originalIndex
        }

        var minEp: Int?
        var maxEp: Int?
        for r in sortedRegular {
            if let n = r.effectiveEpisodeNumber {
                minEp = minEp.map { min($0, n) } ?? n
                maxEp = maxEp.map { max($0, n) } ?? n
            }
        }

        return LineEpisodeScrapeResult(
            byOriginalIndex: scraped,
            sortedRegularIndices: sortedRegular.map(\.originalIndex),
            specialIndices: specialIndices,
            unparsedIndices: unparsedIndices,
            sourceOrderScrambled: scrambled,
            regularCount: regularInfos.count,
            specialCount: specialIndices.count,
            minEpisodeNumber: minEp,
            maxEpisodeNumber: maxEp
        )
    }

    // MARK: - 4. Cross-Line Deterministic Episode Matching (Never Blind Index Fallback)

    public static func areWorkTitlesEquivalent(
        _ titleA: String,
        _ titleB: String,
        seasonNumber: Int? = nil
    ) -> Bool {
        let derivA = matches(derivativeWorkMarkerRe, in: titleA)
        let derivB = matches(derivativeWorkMarkerRe, in: titleB)
        if derivA != derivB { return false }
        let coreA = normalizeWorkCoreTitle(titleA)
        let coreB = normalizeWorkCoreTitle(titleB)
        guard !coreA.isEmpty, !coreB.isEmpty else { return false }
        if coreA == coreB { return true }
        if let s = seasonNumber, s > 1 {
            let suffix = "\(s)"
            if coreA == "\(coreB)\(suffix)" || coreB == "\(coreA)\(suffix)" {
                return true
            }
        }
        return false
    }

    public static func areWorkTitlesCompatible(
        _ a: ScrapedEpisodeInfo,
        _ b: ScrapedEpisodeInfo
    ) -> Bool {
        let rawA = a.recognizedWorkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawB = b.recognizedWorkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let coreA = normalizeWorkCoreTitle(rawA)
        let coreB = normalizeWorkCoreTitle(rawB)
        if coreA.isEmpty || coreB.isEmpty { return true }
        let commonSeason: Int? = {
            if let sa = a.seasonNumber, let sb = b.seasonNumber, sa == sb { return sa }
            return a.seasonNumber ?? b.seasonNumber
        }()
        return areWorkTitlesEquivalent(rawA, rawB, seasonNumber: commonSeason)
    }

    /// 6-step deterministic cross-line episode matcher operating on pre-scraped `ScrapedEpisodeInfo`
    /// and `LineEpisodeScrapeResult`. Never falls back to blind array index matching.
    /// Returns `.matched(idx)` on unique proof, `.ambiguous` when multiple candidates collide, or `nil` when unmatched.
    public static func matchEpisodeAcrossLines(
        source: ScrapedEpisodeInfo,
        targetLine: LineEpisodeScrapeResult
    ) -> CrossLineEpisodeMatch? {
        guard !targetLine.byOriginalIndex.isEmpty else { return nil }
        let seriesTitle = source.recognizedWorkTitle
        let seriesSeason = extractSeasonNumber(seriesTitle)
        let targetExplicitSeasons = Set(
            targetLine.byOriginalIndex.compactMap { (!$0.isSpecial ? $0.seasonNumber : nil) }
        )
        let targetMultiSeason = targetExplicitSeasons.count >= 2
        var unionSeasons = targetExplicitSeasons
        if !source.isSpecial, let ss = source.seasonNumber { unionSeasons.insert(ss) }
        let eitherMultiSeason = targetMultiSeason || unionSeasons.count >= 2

        func effectiveSeason(_ info: ScrapedEpisodeInfo, ownMulti: Bool) -> Int? {
            if let s = info.seasonNumber { return s }
            if let ss = seriesSeason, !ownMulti { return ss }
            if !eitherMultiSeason { return 1 }
            return nil
        }

        func seasonsCompatible(_ a: ScrapedEpisodeInfo, _ b: ScrapedEpisodeInfo) -> Bool {
            if a.isSpecial || b.isSpecial {
                if let sa = a.seasonNumber, let sb = b.seasonNumber, sa != sb { return false }
                return true
            }
            if let sa = a.seasonNumber, let sb = b.seasonNumber, sa != sb { return false }
            let sa = effectiveSeason(a, ownMulti: false)
            let sb = effectiveSeason(b, ownMulti: targetMultiSeason)
            return sa != nil && sb != nil && sa == sb
        }

        func partsAndDatesCompatible(_ a: ScrapedEpisodeInfo, _ b: ScrapedEpisodeInfo) -> Bool {
            a.partTag == b.partTag && a.dateKey == b.dateKey
        }

        // Step 1: Unique non-empty stableKey match.
        if !source.stableKey.isEmpty {
            let keyMatches = targetLine.byOriginalIndex.filter { cand in
                cand.stableKey == source.stableKey && areWorkTitlesCompatible(source, cand)
            }
            if keyMatches.count == 1 {
                let cand = keyMatches[0]
                if cand.isSpecial == source.isSpecial
                    && partsAndDatesCompatible(source, cand)
                    && seasonsCompatible(source, cand)
                {
                    return .matched(cand.originalIndex, reason: "地址唯一匹配")
                }
            } else if keyMatches.count > 1 {
                return .ambiguous(reason: "目标线路存在多个相同标识剧集")
            }
        }

        // Step 2: Unique exact trimmed lowercased rawName match.
        let trimmedName = source.rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmedName.isEmpty {
            let nameMatches = targetLine.byOriginalIndex.filter {
                $0.rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedName
            }
            if nameMatches.count == 1 {
                let cand = nameMatches[0]
                if cand.isSpecial == source.isSpecial
                    && partsAndDatesCompatible(source, cand)
                    && areWorkTitlesCompatible(source, cand)
                    && (source.isSpecial || source.resolvedEpisodeNumber == nil || seasonsCompatible(source, cand))
                {
                    return .matched(cand.originalIndex, reason: "名称唯一匹配")
                }
            } else if nameMatches.count > 1 {
                return .ambiguous(reason: "目标线路存在多个同名剧集")
            }
        }

        // Step 3: Regular episode `(season, episodeNumber, endEpisodeNumber, partTag, dateKey)`.
        if !source.isSpecial, let srcNum = source.resolvedEpisodeNumber {
            let srcEnd = source.endEpisodeNumber
            let srcSeason = effectiveSeason(source, ownMulti: false)
            var strictMatches: [Int] = []
            var sameNumAnySeason: [Int] = []

            for cand in targetLine.byOriginalIndex {
                guard !cand.isSpecial,
                      cand.resolvedEpisodeNumber == srcNum,
                      cand.endEpisodeNumber == srcEnd,
                      partsAndDatesCompatible(source, cand),
                      areWorkTitlesCompatible(source, cand)
                else { continue }
                sameNumAnySeason.append(cand.originalIndex)
                let candSeason = effectiveSeason(cand, ownMulti: targetMultiSeason)
                if let ss = srcSeason, let cs = candSeason, ss == cs {
                    strictMatches.append(cand.originalIndex)
                }
            }
            if strictMatches.count == 1 {
                return .matched(strictMatches[0], reason: "集号唯一匹配")
            }
            if strictMatches.count > 1 {
                return .ambiguous(reason: "目标线路存在多个同季同集号")
            }
            if sameNumAnySeason.count > 1 {
                return .ambiguous(reason: "跨季同集号无法唯一确定")
            }
            return nil
        }

        // Step 4: Special / Bonus / Trailer identity.
        if source.isSpecial {
            guard let srcKey = extractSpecialIdentity(source, seriesTitle: seriesTitle) else {
                return nil
            }
            var spMatches: [Int] = []
            for cand in targetLine.byOriginalIndex {
                guard cand.isSpecial,
                      partsAndDatesCompatible(source, cand),
                      areWorkTitlesCompatible(source, cand)
                else { continue }
                if let sa = source.seasonNumber, let sb = cand.seasonNumber, sa != sb { continue }
                if let candKey = extractSpecialIdentity(cand, seriesTitle: seriesTitle),
                   candKey.category == srcKey.category && candKey.number == srcKey.number
                {
                    spMatches.append(cand.originalIndex)
                }
            }
            if spMatches.count == 1 {
                return .matched(spMatches[0], reason: "特典唯一匹配")
            }
            if spMatches.count > 1 {
                return .ambiguous(reason: "目标线路存在多个同类特典")
            }
            return nil
        }

        // Step 5: Full calendar date issue (`YYYYMMDD` + `partTag`).
        let srcDate = !source.dateKey.isEmpty ? source.dateKey : extractFullDateKey(source.rawName)
        if !srcDate.isEmpty {
            let dateMatches = targetLine.byOriginalIndex.compactMap { cand -> Int? in
                guard !cand.isSpecial else { return nil }
                let d = !cand.dateKey.isEmpty ? cand.dateKey : extractFullDateKey(cand.rawName)
                guard d == srcDate && cand.partTag == source.partTag else { return nil }
                return cand.originalIndex
            }
            if dateMatches.count == 1 {
                return .matched(dateMatches[0], reason: "期号日期唯一匹配")
            }
            if dateMatches.count > 1 {
                return .ambiguous(reason: "目标线路存在多个同期节目")
            }
            return nil
        }

        // Step 6: Single-item feature movie edition labels (e.g. `HD中字` <-> `蓝光4K`).
        if targetLine.byOriginalIndex.count == 1 {
            let cand = targetLine.byOriginalIndex[0]
            if !cand.isSpecial
                && cand.resolvedEpisodeNumber == nil
                && source.partTag.isEmpty
                && cand.partTag.isEmpty
                && source.dateKey.isEmpty
                && cand.dateKey.isEmpty
                && looksLikeSingleFeatureLabel(source.rawName, seriesTitle: seriesTitle)
                && looksLikeSingleFeatureLabel(cand.rawName, seriesTitle: seriesTitle)
            {
                return .matched(0, reason: "单集影片匹配")
            }
        }

        return nil
    }

    /// Full line-to-line cross-line episode matcher validating source uniqueness in `fromLine`
    /// before matching against `targetLine`.
    public static func matchEpisodeAcrossLines(
        fromLine: CmsLine,
        fromEpisodeIndex: Int,
        targetLine: CmsLine,
        seriesTitle: String = "",
        override: EpisodeScrapeOverride? = nil,
        seriesOverride: SeriesScrapeOverride? = nil
    ) -> CrossLineEpisodeMatch {
        guard !fromLine.episodes.isEmpty,
              !targetLine.episodes.isEmpty,
              fromEpisodeIndex >= 0,
              fromEpisodeIndex < fromLine.episodes.count
        else {
            return .unmatched(reason: "线路剧集为空")
        }
        if fromLine == targetLine {
            return .matched(fromEpisodeIndex, reason: "同线路同集")
        }

        let fromScraped = scrapeLineEpisodes(
            episodes: fromLine.episodes,
            seriesTitle: seriesTitle,
            override: override,
            seriesOverride: seriesOverride
        )
        let targetScraped = scrapeLineEpisodes(
            episodes: targetLine.episodes,
            seriesTitle: seriesTitle,
            override: override,
            seriesOverride: seriesOverride
        )
        guard let srcInfo = fromScraped.infoForOriginalIndex(fromEpisodeIndex) else {
            return .unmatched(reason: "未找到原剧集")
        }

        // Guard against ambiguous duplicate identities inside `fromLine` itself.
        if !srcInfo.isSpecial, let srcNum = srcInfo.resolvedEpisodeNumber {
            let dupInSource = fromScraped.byOriginalIndex.filter { item in
                !item.isSpecial
                    && item.resolvedEpisodeNumber == srcNum
                    && item.endEpisodeNumber == srcInfo.endEpisodeNumber
                    && item.seasonNumber == srcInfo.seasonNumber
                    && item.partTag == srcInfo.partTag
                    && item.dateKey == srcInfo.dateKey
            }.count
            if dupInSource > 1 {
                return .ambiguous(reason: "当前线路存在重复集号")
            }
        }

        if let res = matchEpisodeAcrossLines(source: srcInfo, targetLine: targetScraped) {
            // Extra check for single-item movie rule: require fromLine to also be single-item.
            if res.reason == "单集影片匹配" && fromLine.episodes.count != 1 {
                return .unmatched(reason: "无法唯一匹配目标剧集")
            }
            return res
        }
        return .unmatched(reason: "无法唯一匹配目标剧集")
    }

    public static func isSameEpisodeAcrossLines(
        fromLine: CmsLine,
        fromEpisodeIndex: Int,
        targetLine: CmsLine,
        targetEpisodeIndex: Int,
        seriesTitle: String = "",
        override: EpisodeScrapeOverride? = nil,
        seriesOverride: SeriesScrapeOverride? = nil
    ) -> Bool {
        guard fromEpisodeIndex >= 0, fromEpisodeIndex < fromLine.episodes.count,
              targetEpisodeIndex >= 0, targetEpisodeIndex < targetLine.episodes.count
        else { return false }
        if fromLine == targetLine { return fromEpisodeIndex == targetEpisodeIndex }
        let m = matchEpisodeAcrossLines(
            fromLine: fromLine,
            fromEpisodeIndex: fromEpisodeIndex,
            targetLine: targetLine,
            seriesTitle: seriesTitle,
            override: override,
            seriesOverride: seriesOverride
        )
        return m.isMatched && m.episodeIndex == targetEpisodeIndex
    }

    // MARK: - 5. Cover URL Upgrader

    /// Upgrades Douban, Bangumi, and Bilibili poster/cover URLs to high-res HTTPS variants
    /// (`/s_ratio_poster/` & `/m_ratio_poster/` -> `/l_ratio_poster/`, `img9` -> `img3`, `.webp` -> `.jpg`).
    public static func upgradeCoverUrl(_ raw: String) -> String {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return "" }
        if u.hasPrefix("//") {
            u = "https:\(u)"
        }
        let lower = u.lowercased()
        if lower.contains("doubanio.com") {
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
            u = u
                .replacingOccurrences(of: "img9.doubanio.com", with: "img3.doubanio.com")
                .replacingOccurrences(of: "/s_ratio_poster/", with: "/l_ratio_poster/")
                .replacingOccurrences(of: "/m_ratio_poster/", with: "/l_ratio_poster/")
            if u.lowercased().contains("qnmob3-sign.doubanio.com")
                && u.contains("/view/photo/large/public/"),
               let m = firstMatch(qnmobPhotoRe, in: u),
               let file = captureGroup(m, 1, in: u)
            {
                u = "https://img3.doubanio.com/view/photo/l_ratio_poster/public/\(file)"
            }
            if u.lowercased().hasSuffix(".webp") {
                u = String(u.dropLast(5)) + ".jpg"
            }
        } else if lower.contains("lain.bgm.tv/pic/cover/") {
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
            u = replaceAll(bgmCoverSizeRe, in: u, with: "/pic/cover/l/")
        } else if lower.contains("hdslb.com") || lower.contains("biliimg.com") {
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
            if let atIdx = u.firstIndex(of: "@") {
                u = String(u[..<atIdx])
            }
        } else if u.hasPrefix("http://") {
            u = "https://" + u.dropFirst(7)
        }
        return u
    }

    // MARK: - Internal Scraping Helpers

    private static func formatEpisodeDisplayLabel(season: Int?, ep: Int, endEp: Int?) -> String {
        if let s = season, s > 0 {
            if let end = endEp, end > ep {
                return String(format: "S%02dE%02d–E%02d", s, ep, end)
            }
            return String(format: "S%02dE%02d", s, ep)
        }
        if let end = endEp, end > ep {
            return "第 \(ep)–\(end) 集"
        }
        return "第 \(ep) 集"
    }

    private static func stripFileExtension(_ raw: String) -> String {
        replaceAll(fileExtRe, in: raw, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractQualityTag(_ rawName: String) -> String {
        let upper = rawName.uppercased()
        var parts: [String] = []
        if upper.contains("4K") || upper.contains("2160P") {
            parts.append("4K")
        } else if upper.contains("1080P") {
            parts.append("1080P")
        } else if upper.contains("720P") {
            parts.append("720P")
        }
        if upper.contains("DOVI") || upper.contains("杜比视界") || matches(dvStandaloneRe, in: upper) {
            parts.append("杜比")
        } else if upper.contains("HDR") {
            parts.append("HDR")
        }
        if matches(fps60TagRe, in: rawName) {
            parts.append("60帧")
        }
        if parts.isEmpty,
           let m = firstMatch(sizeBracketRe, in: rawName),
           let sz = captureGroup(m, 1, in: rawName)
        {
            parts.append(sz.uppercased())
        }
        return parts.prefix(2).joined(separator: " · ")
    }

    private static func stripSeriesTitleFromEpisode(_ cleanedName: String, seriesTitle: String) -> String {
        var text = normalizeSequelNumerals(cleanedName)
        let cleanSeries = cleanSearchTitle(seriesTitle)
        guard !cleanSeries.isEmpty else { return text }

        let compactRe = try! NSRegularExpression(pattern: #"[\s:：·\-—_]+"#, options: [])
        let normCleanSeries = normalizeSequelNumerals(cleanSeries)
        let candidateSet: Set<String> = [
            seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            cleanSeries,
            normCleanSeries,
            replaceAll(compactRe, in: cleanSeries, with: ""),
            replaceAll(compactRe, in: normCleanSeries, with: ""),
        ]
        let sorted = candidateSet.filter { $0.count >= 2 }.sorted { $0.count > $1.count }
        for cand in sorted {
            let escaped = NSRegularExpression.escapedPattern(for: cand)
            if let re = try? NSRegularExpression(pattern: escaped, options: [.caseInsensitive]) {
                let stripped = replaceAll(re, in: text, with: " ")
                if !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    text = stripped
                }
            }
        }
        for part in cleanSeries.components(separatedBy: CharacterSet(charactersIn: ":：·-— \t")) {
            let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.count >= 3,
               let re = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: p), options: [.caseInsensitive])
            {
                let stripped = replaceAll(re, in: text, with: " ")
                if !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    text = stripped
                }
            }
        }
        return replaceAll(multiSpaceRe, in: text, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parentDirectoryOfPath(_ rawPath: String) -> String {
        let norm = rawPath.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        guard !norm.isEmpty, let slash = norm.lastIndex(of: "/"), slash > norm.startIndex else { return "" }
        return String(norm[..<slash])
    }

    private static func basenameOfPath(_ rawPath: String) -> String {
        let norm = rawPath.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        guard !norm.isEmpty else { return "" }
        if let slash = norm.lastIndex(of: "/") {
            return String(norm[norm.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return norm
    }

    private static func extractOriginalFileName(_ episode: CmsEpisode) -> String {
        let explicit = episode.originalFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        let rawUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawUrl.hasPrefix("/") || rawUrl.lowercased().hasPrefix("file://") {
            let p = rawUrl.lowercased().hasPrefix("file://") ? (URL(string: rawUrl)?.path ?? rawUrl) : rawUrl
            let base = basenameOfPath(p)
            if !base.isEmpty { return base }
        }
        if let comps = URLComponents(string: rawUrl) {
            if let qName = comps.queryItems?.first(where: { $0.name == "name" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !qName.isEmpty
            {
                return qName
            }
            if let qPath = comps.queryItems?.first(where: { $0.name == "path" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !qPath.isEmpty
            {
                let base = basenameOfPath(qPath)
                if !base.isEmpty { return base }
            }
            if episode.nameIsGenerated {
                let last = basenameOfPath(comps.path)
                if !last.isEmpty { return last }
            }
        }
        if !episode.nameIsGenerated {
            let n = episode.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty { return n }
        }
        if let comps = URLComponents(string: rawUrl) {
            let last = basenameOfPath(comps.path)
            if !last.isEmpty { return last }
        }
        return ""
    }

    private static func extractDirectoryPath(_ episode: CmsEpisode) -> String {
        let explicit = episode.directoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        let rawUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawUrl.hasPrefix("/") || rawUrl.lowercased().hasPrefix("file://") {
            let p = rawUrl.lowercased().hasPrefix("file://") ? (URL(string: rawUrl)?.path ?? rawUrl) : rawUrl
            return parentDirectoryOfPath(p)
        }
        if let comps = URLComponents(string: rawUrl) {
            if let qDir = comps.queryItems?.first(where: { $0.name == "dir" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !qDir.isEmpty
            {
                return qDir
            }
            if let qPath = comps.queryItems?.first(where: { $0.name == "path" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !qPath.isEmpty
            {
                let dir = parentDirectoryOfPath(qPath)
                if !dir.isEmpty { return dir }
            }
            let dir = parentDirectoryOfPath(comps.path)
            if !dir.isEmpty { return dir }
        }
        return ""
    }

    private static func extractDirectorySeason(_ dirPath: String) -> Int? {
        let raw = dirPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let segments = raw.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/")
        for segRaw in segments.reversed() {
            let seg = segRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seg.isEmpty else { continue }
            if let m = firstMatch(dirEnSeasonRe, in: seg) {
                let rawNum = captureGroup(m, 1, in: seg) ?? captureGroup(m, 2, in: seg)
                if let rawNum = rawNum, let n = Int(rawNum), n > 0 && n <= 99 {
                    return n
                }
            }
            if let m = firstMatch(dirCnSeasonRe, in: seg),
               let rawNum = captureGroup(m, 1, in: seg),
               let n = parseChineseInt(rawNum), n > 0 && n <= 99
            {
                return n
            }
        }
        return nil
    }

    private static func extractStructuredUrlSeasonEpisode(_ url: String) -> (season: Int?, episode: Int?) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let items = comps.queryItems
        else { return (nil, nil) }
        var season: Int?
        var ep: Int?
        for item in items {
            let k = item.name.lowercased()
            guard let vStr = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let v = Int(vStr), v >= 0
            else { continue }
            if season == nil && (k == "season" || k == "season_number" || k == "s") {
                season = v
            } else if ep == nil && (k == "episode" || k == "episode_number" || k == "ep") {
                ep = v
            }
        }
        return (season, ep)
    }

    private static func parseNameSignals(
        _ rawName: String,
        seriesTitle: String,
        constantNumbers: Set<Int>,
        sharedPrefix: String
    ) -> ParsedNameSignal {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let work = stripFileExtension(trimmed)
        var withoutSeries = stripSeriesTitleFromEpisode(work, seriesTitle: seriesTitle)
        if sharedPrefix.count >= 2 && withoutSeries.hasPrefix(sharedPrefix) && withoutSeries.count > sharedPrefix.count {
            withoutSeries = String(withoutSeries.dropFirst(sharedPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var seasonNum = extractSeasonNumber(withoutSeries)
        let dateKey = extractFullDateKey(withoutSeries)

        // Specials / trailers / previews / SP / OVA / extras
        if let specialMatch = firstMatch(specialKeywordRe, in: withoutSeries),
           let fullR = Range(specialMatch.range, in: withoutSeries)
        {
            let matchedToken = String(withoutSeries[fullR]).trimmingCharacters(in: .whitespacesAndNewlines)
            var spTag = matchedToken
            let escaped = NSRegularExpression.escapedPattern(for: matchedToken)
            if let spNumRe = try? NSRegularExpression(pattern: "(?:\(escaped))\\s*[-_.]?\\s*0*(\\d{1,3})", options: [.caseInsensitive]),
               let spM = firstMatch(spNumRe, in: withoutSeries),
               let d = captureGroup(spM, 1, in: withoutSeries)
            {
                spTag = "\(matchedToken)\(d)"
            }
            var cleanLabel = replaceAll(techNoiseRe, in: withoutSeries, with: "")
            cleanLabel = replaceAll(emptyBracketsRe, in: cleanLabel, with: "")
            cleanLabel = replaceAll(multiSpaceRe, in: cleanLabel, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedNameSignal(
                season: seasonNum,
                ep: nil,
                endEp: nil,
                isSpecial: true,
                specialTag: spTag,
                cleanSpecialLabel: cleanLabel.isEmpty ? spTag : cleanLabel,
                confidence: 0.95,
                hasExplicitMarker: true,
                isVarietyDate: false,
                varietyLabel: ""
            )
        }

        var rawEp: Int?
        var endEp: Int?
        var confidence = 0.0
        var explicitMarker = false

        // Pattern A: SxxExx / Sxx.Exx / Sxx-EPxx
        if let seMatch = firstMatch(sxeExtractRe, in: withoutSeries),
           let sStr = captureGroup(seMatch, 1, in: withoutSeries),
           let eStr = captureGroup(seMatch, 2, in: withoutSeries)
        {
            seasonNum = Int(sStr) ?? seasonNum
            rawEp = Int(eStr)
            if let endStr = captureGroup(seMatch, 3, in: withoutSeries) {
                endEp = Int(endStr)
            }
            confidence = 1.0
            explicitMarker = true
        }

        // Pattern B: Chinese explicit `第180集` / `第01-02集` / `第12话`
        if rawEp == nil, let cnMatch = firstMatch(cnEpExtractRe, in: withoutSeries),
           let numStr = captureGroup(cnMatch, 1, in: withoutSeries)
        {
            rawEp = parseChineseInt(numStr)
            if let endStr = captureGroup(cnMatch, 2, in: withoutSeries) {
                endEp = Int(endStr)
            }
            confidence = 0.98
            explicitMarker = true
        }

        // Pattern D: Full calendar date / variety `第X期`
        if rawEp == nil && (!dateKey.isEmpty || matches(cnVarietyIssueRe, in: withoutSeries)) {
            let cleanVariety = replaceAll(
                multiSpaceRe,
                in: replaceAll(techNoiseRe, in: withoutSeries, with: " "),
                with: " "
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedNameSignal(
                season: seasonNum,
                ep: nil,
                endEp: nil,
                isSpecial: false,
                specialTag: "",
                cleanSpecialLabel: "",
                confidence: dateKey.isEmpty ? 0.7 : 0.85,
                hasExplicitMarker: false,
                isVarietyDate: true,
                varietyLabel: cleanVariety.isEmpty ? trimmed : cleanVariety
            )
        }

        // Denoise technical tags, years, season markers, and resolutions.
        var denoised = replaceAll(techNoiseRe, in: withoutSeries, with: " ")
        denoised = replaceAll(partMarkerRe, in: denoised, with: " ")
        denoised = replaceAll(boundedYearRe, in: denoised, with: " ")
        denoised = replaceAll(cnSeasonStripRe, in: denoised, with: " ")
        denoised = replaceAll(enSeasonStripRe, in: denoised, with: " ")
        denoised = replaceAll(shortSeasonStripRe, in: denoised, with: " ")
        denoised = replaceAll(resolutionDimRe, in: denoised, with: " ")
        denoised = replaceAll(multiSpaceRe, in: denoised, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        // Pattern C: Explicit `EP180` / `E180`
        if rawEp == nil, let epM = firstMatch(epPrefixRe, in: denoised),
           let eStr = captureGroup(epM, 1, in: denoised)
        {
            rawEp = Int(eStr)
            if let endStr = captureGroup(epM, 2, in: denoised) {
                endEp = Int(endStr)
            }
            confidence = 0.95
            explicitMarker = true
        }

        // Pattern E: Bracketed episode number (`[180]`, `【05】`, `(12完)`)
        if rawEp == nil {
            let range = NSRange(denoised.startIndex..., in: denoised)
            for m in bracketEpRe.matches(in: denoised, range: range) {
                guard let eStr = captureGroup(m, 1, in: denoised),
                      let n = Int(eStr), n >= 0 && n <= 3000,
                      !constantNumbers.contains(n)
                else { continue }
                rawEp = n
                if let endStr = captureGroup(m, 2, in: denoised) {
                    endEp = Int(endStr)
                }
                confidence = 0.90
                explicitMarker = true
                break
            }
        }

        // Pattern F: Delimited or standalone episode number (`180 4K.mp4`, `01.mp4`)
        if rawEp == nil {
            let range = NSRange(denoised.startIndex..., in: denoised)
            var filtered: [(n: Int, end: Int?)] = []
            for m in standaloneNumRe.matches(in: denoised, range: range) {
                guard let eStr = captureGroup(m, 1, in: denoised),
                      let n = Int(eStr), n >= 0 && n <= 3000,
                      !constantNumbers.contains(n)
                else { continue }
                let end = captureGroup(m, 2, in: denoised).flatMap { Int($0) }
                filtered.append((n: n, end: end))
            }
            if let picked = filtered.last {
                rawEp = picked.n
                endEp = picked.end
                confidence = matches(pureNumericRe, in: denoised) ? 0.92 : 0.82
            }
        }

        if rawEp == 0 {
            return ParsedNameSignal(
                season: seasonNum,
                ep: 0,
                endEp: nil,
                isSpecial: true,
                specialTag: "第0集",
                cleanSpecialLabel: "第 0 集",
                confidence: confidence,
                hasExplicitMarker: true,
                isVarietyDate: false,
                varietyLabel: ""
            )
        }

        return ParsedNameSignal(
            season: seasonNum,
            ep: rawEp,
            endEp: endEp,
            isSpecial: false,
            specialTag: "",
            cleanSpecialLabel: "",
            confidence: confidence,
            hasExplicitMarker: explicitMarker || seasonNum != nil,
            isVarietyDate: false,
            varietyLabel: ""
        )
    }

    private static func parseTagPositiveInt(_ tags: [String: String], keys: [String]) -> Int? {
        for k in keys {
            guard let raw = tags[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            if let m = firstMatch(tagPositiveIntRe, in: raw),
               let d = captureGroup(m, 1, in: raw),
               let v = Int(d), v >= 0
            {
                return v
            }
        }
        return nil
    }

    private static func parseContainerTagEvidence(
        _ tags: [String: String],
        seriesTitle: String
    ) -> ContainerTagEvidence {
        guard !tags.isEmpty else {
            return ContainerTagEvidence(
                season: nil, ep: nil, endEp: nil, isSpecial: false,
                specialTag: "", workTitle: "", summary: "",
                hasConflict: false, conflictReasons: []
            )
        }
        var norm: [String: String] = [:]
        for (k, v) in tags {
            norm[k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var season = parseTagPositiveInt(norm, keys: ["season_number", "season", "tvsn"])
        var ep = parseTagPositiveInt(norm, keys: ["episode_sort", "episode_number", "episode", "tves", "track"])
        var endEp: Int?
        var isSpecial = false
        var specialTag = ""
        var hasConflict = false
        var conflictReasons: [String] = []
        let workTitle = norm["show"] ?? norm["series"] ?? norm["tvsh"] ?? ""

        var textSources: [(key: String, value: String)] = []
        for k in ["episode_id", "tven", "title", "comment"] {
            if let v = norm[k], !v.isEmpty {
                textSources.append((key: k, value: v))
            }
        }
        var matchedText = ""
        for src in textSources {
            let parsed = parseNameSignals(src.value, seriesTitle: seriesTitle, constantNumbers: [], sharedPrefix: "")
            let strongMarker = parsed.hasExplicitMarker || parsed.confidence >= 0.90
            if parsed.isSpecial {
                if let e = ep, e > 0 {
                    hasConflict = true
                    conflictReasons.append("文件内部标签 \(src.key)（「\(src.value)」）标记为特别篇/预告，但 EPISODE 标签为第 \(e) 集")
                } else if !isSpecial {
                    isSpecial = true
                    specialTag = parsed.specialTag
                    if matchedText.isEmpty { matchedText = src.value }
                }
                continue
            }
            if let ps = parsed.season, ps > 0 {
                if let s = season, s > 0, s != ps {
                    hasConflict = true
                    conflictReasons.append(
                        "文件内部标签季号冲突：标签写 \(String(format: "S%02d", s))，\(src.key)（「\(src.value)」）写 \(String(format: "S%02d", ps))"
                    )
                } else if season == nil {
                    season = ps
                    if matchedText.isEmpty { matchedText = src.value }
                }
            }
            if let pe = parsed.ep, pe > 0 {
                if let e = ep, e > 0, e != pe, strongMarker {
                    hasConflict = true
                    conflictReasons.append("文件内部标签集号冲突：EPISODE 写第 \(e) 集，\(src.key)（「\(src.value)」）写第 \(pe) 集")
                } else if isSpecial && strongMarker {
                    hasConflict = true
                    conflictReasons.append("文件内部标签正片/特别篇冲突：\(src.key)（「\(src.value)」）写第 \(pe) 集")
                } else if ep == nil {
                    ep = pe
                    endEp = parsed.endEp
                    if matchedText.isEmpty { matchedText = src.value }
                }
            }
        }

        if season == 0 {
            if let e = ep, e > 0 {
                hasConflict = true
                conflictReasons.append("文件内部标签季号为 0（特别篇），但集号为第 \(e) 集")
            } else {
                isSpecial = true
                if specialTag.isEmpty { specialTag = "SP" }
            }
        }

        var summaryParts: [String] = []
        if let s = season, s > 0, let e = ep, e > 0 {
            summaryParts.append(formatEpisodeDisplayLabel(season: s, ep: e, endEp: endEp))
        } else if let e = ep, e > 0 {
            summaryParts.append("第 \(e) 集")
        } else if let s = season, s > 0 {
            summaryParts.append("第 \(s) 季")
        } else if isSpecial {
            summaryParts.append(specialTag.isEmpty ? "特别篇" : specialTag)
        }
        if !matchedText.isEmpty && (summaryParts.isEmpty || !summaryParts[0].contains(matchedText)) {
            summaryParts.append("「\(matchedText)」")
        }
        return ContainerTagEvidence(
            season: (season ?? 0) > 0 ? season : nil,
            ep: (ep ?? 0) > 0 ? ep : nil,
            endEp: endEp,
            isSpecial: isSpecial,
            specialTag: specialTag,
            workTitle: workTitle,
            summary: summaryParts.joined(separator: " "),
            hasConflict: hasConflict,
            conflictReasons: conflictReasons
        )
    }

    private static func extractSpecialIdentity(
        _ info: ScrapedEpisodeInfo,
        seriesTitle: String
    ) -> (category: String, number: Int?)? {
        guard info.isSpecial else { return nil }
        let stripped = stripSeriesTitleFromEpisode(
            stripFileExtension(info.rawName.trimmingCharacters(in: .whitespacesAndNewlines)),
            seriesTitle: seriesTitle
        )
        let lower = stripped.lowercased()
        let ep0Re = try! NSRegularExpression(pattern: #"第\s*0+\s*[集话話回]|(?<![a-z0-9])ep?\.?\s*0+(?![0-9])"#, options: [])
        if info.specialTag == "第0集" || matches(ep0Re, in: lower) {
            return ("ep0", 0)
        }

        let category: String
        if lower.contains("特典") || matches(try! NSRegularExpression(pattern: #"(?<![a-z])(?:bonus|extras?)(?![a-z])"#), in: lower) {
            category = "bonus"
        } else if lower.contains("预告") || lower.contains("先导") || lower.contains("抢先看") || lower.contains("定档")
            || matches(try! NSRegularExpression(pattern: #"(?<![a-z])(?:trailer|preview|teaser)(?![a-z])"#), in: lower)
        {
            category = "preview"
        } else if lower.contains("番外") {
            category = "spinoff"
        } else if lower.contains("特别篇") || matches(try! NSRegularExpression(pattern: #"(?<![a-z])sp(?![a-z])"#), in: lower) {
            category = "special"
        } else if matches(try! NSRegularExpression(pattern: #"(?<![a-z])ova(?![a-z])"#), in: lower) {
            category = "ova"
        } else if matches(try! NSRegularExpression(pattern: #"(?<![a-z])oad(?![a-z])"#), in: lower) {
            category = "oad"
        } else if matches(try! NSRegularExpression(pattern: #"(?<![a-z])pv(?![a-z])"#), in: lower) {
            category = "pv"
        } else if lower.contains("花絮") || lower.contains("幕后") || lower.contains("片花")
            || matches(try! NSRegularExpression(pattern: #"(?<![a-z])(?:making|behind)(?![a-z])"#), in: lower)
        {
            category = "bts"
        } else if lower.contains("彩蛋") {
            category = "easter_egg"
        } else if lower.contains("总集篇") || lower.contains("精编") {
            category = "recap"
        } else if lower.contains("剧场版") {
            category = "movie"
        } else if lower.contains("小剧场") {
            category = "mini"
        } else if lower.contains("片头曲") || matches(try! NSRegularExpression(pattern: #"(?<![a-z])(?:ncop|op)(?![a-z])"#), in: lower) {
            category = "op"
        } else if lower.contains("片尾曲") || matches(try! NSRegularExpression(pattern: #"(?<![a-z])(?:nced|ed)(?![a-z])"#), in: lower) {
            category = "ed"
        } else if lower.contains("特辑") {
            category = "featurette"
        } else {
            category = info.specialTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        guard !category.isEmpty else { return nil }

        var denoised = replaceAll(techNoiseRe, in: stripped, with: " ")
        denoised = replaceAll(boundedYearRe, in: denoised, with: " ")
        denoised = replaceAll(cnSeasonStripRe, in: denoised, with: " ")
        denoised = replaceAll(shortSeasonStripRe, in: denoised, with: " ")
        let numRe = try! NSRegularExpression(pattern: #"(?<![0-9])0*(\d{1,3})(?![0-9])"#)
        let nums = numRe.matches(in: denoised, range: NSRange(denoised.startIndex..., in: denoised)).compactMap {
            captureGroup($0, 1, in: denoised).flatMap { Int($0) }
        }
        let spNum: Int? = nums.count == 1 ? nums[0] : nil
        return (category, spNum)
    }

    private static func looksLikeSingleFeatureLabel(_ rawName: String, seriesTitle: String) -> Bool {
        let trimmed = stripFileExtension(rawName.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.isEmpty { return true }
        if matches(partMarkerRe, in: trimmed) { return false }
        var stripped = stripSeriesTitleFromEpisode(trimmed, seriesTitle: seriesTitle)
        stripped = replaceAll(techNoiseRe, in: stripped, with: " ")
        stripped = replaceAll(singleMovieFeatureNoiseRe, in: stripped, with: " ")
        let punctRe = try! NSRegularExpression(pattern: #"[\s_\-·:：()（）\[\]【】.]+"#)
        stripped = replaceAll(punctRe, in: stripped, with: "")
        return stripped.isEmpty
    }

    // MARK: - Regex Utilities

    private static func matches(_ re: NSRegularExpression, in text: String) -> Bool {
        re.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }

    private static func firstMatch(_ re: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        re.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    private static func captureGroup(_ match: NSTextCheckingResult, _ idx: Int, in text: String) -> String? {
        guard idx < match.numberOfRanges else { return nil }
        let r = match.range(at: idx)
        guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return nil }
        return String(text[swiftRange])
    }

    private static func replaceAll(_ re: NSRegularExpression, in text: String, with template: String) -> String {
        re.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: text.utf16.count),
            withTemplate: template
        )
    }

    private static func replaceMatches(
        _ re: NSRegularExpression,
        in text: String,
        transform: (NSTextCheckingResult, String) -> String?
    ) -> String {
        let matches = re.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for m in matches.reversed() {
            if let replacement = transform(m, text) {
                mutable.replaceCharacters(in: m.range, with: replacement)
            }
        }
        return mutable as String
    }
}
