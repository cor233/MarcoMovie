// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Broad media category used to prevent erroneous cross-medium merging during
/// cross-site work aggregation (e.g. anime vs live-action series, motion comic
/// vs 3D anime, movie vs TV series, variety vs drama).
public enum AggregatedWorkType: String, Codable, Hashable, Sendable {
    case movie
    case series
    case animation
    case motionComic
    case variety
    case documentary
    case unknown
}

/// Canonical work identity extracted from a `CmsVideo` for cross-site grouping.
public struct WorkIdentity: Hashable, Codable, Sendable {
    public var canonicalTitle: String
    public var normalizedTitleKey: String
    public var year: Int?
    public var seasonNumber: Int?
    public var partNumber: Int?
    public var partMarker: String
    public var workType: AggregatedWorkType
    public var workForm: MediaWorkForm
    public var displayTitle: String
    public var explicitTypeInTitle: Bool

    public init(
        canonicalTitle: String,
        normalizedTitleKey: String,
        year: Int? = nil,
        seasonNumber: Int? = nil,
        partNumber: Int? = nil,
        partMarker: String = "",
        workType: AggregatedWorkType = .unknown,
        workForm: MediaWorkForm = .standard,
        displayTitle: String = "",
        explicitTypeInTitle: Bool = false
    ) {
        self.canonicalTitle = canonicalTitle
        self.normalizedTitleKey = normalizedTitleKey
        self.year = year
        self.seasonNumber = seasonNumber
        self.partNumber = partNumber
        self.partMarker = partMarker
        self.workType = workType
        self.workForm = workForm
        self.displayTitle = displayTitle.isEmpty ? canonicalTitle : displayTitle
        self.explicitTypeInTitle = explicitTypeInTitle
    }

    public var effectiveSeason: Int {
        seasonNumber ?? 1
    }

    public var identityKey: String {
        var parts: [String] = [normalizedTitleKey, "s\(effectiveSeason)"]
        if !partMarker.isEmpty {
            parts.append(partMarker)
        } else if let pn = partNumber {
            parts.append("part\(pn)")
        }
        if let y = year {
            parts.append("y\(y)")
        }
        if workType != .unknown {
            parts.append(workType.rawValue)
        }
        if workForm != .standard {
            parts.append(workForm.rawValue)
        }
        return parts.joined(separator: "|")
    }

    public func refined(with other: WorkIdentity) -> WorkIdentity {
        WorkIdentity(
            canonicalTitle: canonicalTitle.isEmpty ? other.canonicalTitle : canonicalTitle,
            normalizedTitleKey: normalizedTitleKey,
            year: year ?? other.year,
            seasonNumber: seasonNumber ?? other.seasonNumber,
            partNumber: partNumber ?? other.partNumber,
            partMarker: partMarker.isEmpty ? other.partMarker : partMarker,
            workType: workType != .unknown ? workType : other.workType,
            workForm: workForm != .standard ? workForm : other.workForm,
            displayTitle: displayTitle.isEmpty ? other.displayTitle : displayTitle,
            explicitTypeInTitle: explicitTypeInTitle || other.explicitTypeInTitle
        )
    }
}

/// Preserves one concrete site's reference inside an `AggregatedWorkGroup`.
public struct WorkSourceRef: Hashable, Identifiable, Sendable {
    public var id: String
    public var site: CmsSite
    public var video: CmsVideo
    public var identity: WorkIdentity
    public var qualityScore: Int

    public init(
        id: String? = nil,
        site: CmsSite,
        video: CmsVideo,
        identity: WorkIdentity,
        qualityScore: Int = 0
    ) {
        self.id = id ?? "\(site.subscriptionId):\(site.key):\(video.id)"
        self.site = site
        self.video = video
        self.identity = identity
        self.qualityScore = qualityScore
    }

    public var siteIdentityKey: String {
        "\(site.subscriptionId):\(site.key)"
    }

    public var sourceLabel: String {
        let trimmed = site.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? site.key : trimmed
    }
}

/// Aggregated cross-site work card shared between Search, Detail hydration, and Player switching.
public struct AggregatedWorkGroup: Hashable, Identifiable, Sendable {
    public var id: String
    public var identity: WorkIdentity
    public var displayTitle: String
    public var poster: String
    public var year: String
    public var area: String
    public var remarks: String
    public var actor: String
    public var tag: String
    public var doubanScore: Double?
    public var rtScore: Int?
    public var sources: [WorkSourceRef]

    public init(
        id: String,
        identity: WorkIdentity,
        displayTitle: String,
        poster: String = "",
        year: String = "",
        area: String = "",
        remarks: String = "",
        actor: String = "",
        tag: String = "",
        doubanScore: Double? = nil,
        rtScore: Int? = nil,
        sources: [WorkSourceRef]
    ) {
        self.id = id
        self.identity = identity
        self.displayTitle = displayTitle
        self.poster = poster
        self.year = year
        self.area = area
        self.remarks = remarks
        self.actor = actor
        self.tag = tag
        self.doubanScore = doubanScore
        self.rtScore = rtScore
        self.sources = sources
    }

    public var primarySource: WorkSourceRef {
        sources[0]
    }

    public var sourceCount: Int {
        sources.count
    }

    public var sourceBadgeText: String {
        sourceCount > 1 ? "\(sourceCount) 个来源" : primarySource.sourceLabel
    }

    /// Re-anchors this group to a specific site (`subscriptionId:siteKey` or `site.key`)
    /// while preserving all sibling `sources` for Detail & Player switching.
    public func anchoredToSiteKey(_ siteIdentityKey: String) -> AggregatedWorkGroup? {
        guard let idx = sources.firstIndex(where: {
            $0.siteIdentityKey == siteIdentityKey || $0.site.key == siteIdentityKey
        }) else {
            return nil
        }
        if idx == 0 { return self }
        var reordered: [WorkSourceRef] = [sources[idx]]
        for (i, s) in sources.enumerated() where i != idx {
            reordered.append(s)
        }
        let primary = reordered[0]
        let nextPoster = WorkAggregationService.isUsablePoster(primary.video.poster)
            ? primary.video.poster.trimmingCharacters(in: .whitespacesAndNewlines)
            : poster
        let primaryRemarks = primary.video.remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        return AggregatedWorkGroup(
            id: id,
            identity: identity,
            displayTitle: displayTitle,
            poster: nextPoster,
            year: year,
            area: area,
            remarks: primaryRemarks.isEmpty ? remarks : primaryRemarks,
            actor: actor,
            tag: tag,
            doubanScore: doubanScore,
            rtScore: rtScore,
            sources: reordered
        )
    }
}

/// Hydrated detail payload for one site source within an aggregated work group.
public struct WorkSourceDetail: Hashable, Sendable {
    public var site: CmsSite
    public var video: CmsVideo
    public var detail: CmsVideo?
    public var error: String?

    public init(
        site: CmsSite,
        video: CmsVideo,
        detail: CmsVideo? = nil,
        error: String? = nil
    ) {
        self.site = site
        self.video = video
        self.detail = detail
        self.error = error
    }

    public var effectiveVideo: CmsVideo {
        detail ?? video
    }
}

/// One playable `(site, line, episode)` offer providing an episode slot.
public struct AggregatedEpisodeOffer: Hashable, Sendable {
    public var site: CmsSite
    public var line: CmsLine
    public var lineIndex: Int
    public var episode: CmsEpisode
    public var episodeIndex: Int
    public var badges: [MediaBadge]
    public var driveKey: String?
    public var score: Int

    public init(
        site: CmsSite,
        line: CmsLine,
        lineIndex: Int,
        episode: CmsEpisode,
        episodeIndex: Int,
        badges: [MediaBadge] = [],
        driveKey: String? = nil,
        score: Int = 0
    ) {
        self.site = site
        self.line = line
        self.lineIndex = lineIndex
        self.episode = episode
        self.episodeIndex = episodeIndex
        self.badges = badges
        self.driveKey = driveKey
        self.score = score
    }

    public var siteAndLineLabel: String {
        "\(site.name) · \(line.name)"
    }

    public var offerKey: String {
        "\(site.key):\(lineIndex):\(episodeIndex):\(episode.url.trimmingCharacters(in: .whitespacesAndNewlines))"
    }
}

/// One deduplicated episode slot backed by one or more ranked `site · line` offers.
public struct AggregatedEpisodeSlot: Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var episodeNumber: Int?
    public var seasonNumber: Int?
    public var isSpecial: Bool
    public var offers: [AggregatedEpisodeOffer]

    public init(
        id: String,
        label: String,
        episodeNumber: Int? = nil,
        seasonNumber: Int? = nil,
        isSpecial: Bool = false,
        offers: [AggregatedEpisodeOffer]
    ) {
        self.id = id
        self.label = label
        self.episodeNumber = episodeNumber
        self.seasonNumber = seasonNumber
        self.isSpecial = isSpecial
        self.offers = offers
    }

    public var offerCount: Int {
        offers.count
    }

    public var distinctSiteCount: Int {
        Set(offers.map { "\($0.site.subscriptionId):\($0.site.key)" }).count
    }

    public func hasSiteKey(_ siteKey: String) -> Bool {
        offers.contains { $0.site.key == siteKey }
    }

    public func preferredOffer(
        preferredSiteKey: String? = nil,
        preferredLineName: String? = nil
    ) -> AggregatedEpisodeOffer? {
        if let siteKey = preferredSiteKey, !siteKey.isEmpty {
            if let lineName = preferredLineName, !lineName.isEmpty,
               let exact = offers.first(where: { $0.site.key == siteKey && $0.line.name == lineName })
            {
                return exact
            }
            if let siteMatch = offers.first(where: { $0.site.key == siteKey }) {
                return siteMatch
            }
        }
        return offers.first
    }
}

/// In-line season bucket extracted when a single `CmsLine` spans multiple seasons.
public struct InLineSeason: Hashable, Identifiable, Sendable {
    public var id: String
    public var seasonNumber: Int
    public var label: String
    public var episodeIndices: [Int]

    public init(
        id: String? = nil,
        seasonNumber: Int,
        label: String,
        episodeIndices: [Int]
    ) {
        self.id = id ?? "s\(seasonNumber)"
        self.seasonNumber = seasonNumber
        self.label = label
        self.episodeIndices = episodeIndices
    }
}

/// Core algorithms for cross-site work identity extraction, search result grouping,
/// multi-source unified episode slots, and franchise/in-line season discovery.
public enum WorkAggregationService {
    private static let qualityTokenRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:4K|2160[pP]|1080[pP]|720[pP]|HD|BD|HDR|SDR|DV|REMUX)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let audioTailRe = try! NSRegularExpression(
        pattern: #"[\s\-_]*(?:国语|粤语|中字|双语|超清|蓝光|原盘|未删减版?|导演剪辑版?|完整版|纯享版|高码版?|臻彩)\s*$"#,
        options: []
    )
    private static let emptyBracketsRe = try! NSRegularExpression(
        pattern: #"\s*(?:\(\s*\)|（\s*）|\[\s*\]|【\s*】)\s*"#,
        options: []
    )
    private static let fourDigitYearRe = try! NSRegularExpression(
        pattern: #"(?<!\d)(19\d{2}|20[0-3]\d)(?!\d)"#,
        options: []
    )
    private static let leadingYearEditionRe = try! NSRegularExpression(
        pattern: #"^\s*(?:[（(\[【]\s*)?(19\d{2}|20[0-3]\d)\s*(?:年版?|版)(?:\s*[)）\]】])?\s*"#,
        options: []
    )
    private static let bracketedYearRe = try! NSRegularExpression(
        pattern: #"\s*[（(\[【]\s*(19\d{2}|20[0-3]\d)\s*(?:年版?|年|版)?\s*[)）\]】]\s*"#,
        options: []
    )
    private static let trailingYearRe = try! NSRegularExpression(
        pattern: #"[\s\-—:：·]+(19\d{2}|20[0-3]\d)\s*(?:年版?|年|版)?\s*$"#,
        options: []
    )
    private static let part1Re = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【·\-—:：]\s*(?:上篇|上部|上卷|前篇|前部|上|Part\s*1|Part\s*I)\s*[)）\]】]?\s*$|[\s·\-—:：]+(?:上篇|上部|上卷|前篇|前部|Part\s*1|Part\s*I)\s*$|(?<=[\u4e00-\u9fa5])(?:上篇|上部|前篇|前部)\s*$)"#,
        options: [.caseInsensitive]
    )
    private static let part2Re = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【·\-—:：]\s*(?:下篇|下部|下卷|后篇|后部|下|Part\s*2|Part\s*II)\s*[)）\]】]?\s*$|[\s·\-—:：]+(?:下篇|下部|下卷|后篇|后部|Part\s*2|Part\s*II)\s*$|(?<=[\u4e00-\u9fa5])(?:下篇|下部|后篇|后部)\s*$)"#,
        options: [.caseInsensitive]
    )
    private static let partMidRe = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【·\-—:：]\s*(?:中篇|中部|中卷|中)\s*[)）\]】]?\s*$|[\s·\-—:：]+(?:中篇|中部|中卷)\s*$|(?<=[\u4e00-\u9fa5])(?:中篇|中部)\s*$)"#,
        options: []
    )
    private static let partNumRe = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【·\-—:：]\s*Part\s*([3-9])\s*[)）\]】]?\s*$|[\s·\-—:：]+Part\s*([3-9])\s*$)"#,
        options: [.caseInsensitive]
    )
    private static let partFinalRe = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【·\-—:：]\s*(?:完结篇|终篇|最终篇)\s*[)）\]】]?\s*$|[\s·\-—:：]+(?:完结篇|终篇|最终篇)\s*$)"#,
        options: []
    )
    private static let cnSeasonEndRe = try! NSRegularExpression(
        pattern: #"^(.+?)\s*(?:[（(\[【·:：\-—]\s*)?第\s*([一二三四五六七八九十百零〇两\d]+)\s*[季部辑](?:\s*[)）\]】])?\s*$"#,
        options: []
    )
    private static let cnSeasonMidRe = try! NSRegularExpression(
        pattern: #"^([\u4e00-\u9fa5A-Za-z0-9·]+?)\s*第\s*([一二三四五六七八九十百零〇两\d]+)\s*[季部](?:\s+|[:：·\-—])(.*)$"#,
        options: []
    )
    private static let enSeasonEndRe = try! NSRegularExpression(
        pattern: #"^(.+?)\s*(?:[（(\[【·:：\-—]\s*)?(?:Season\s*0*(\d{1,2})|[Ss]0*(\d{1,2}))(?:\s*[)）\]】])?\s*$"#,
        options: [.caseInsensitive]
    )
    private static let trailingSequelRe = try! NSRegularExpression(
        pattern: #"^([\u4e00-\u9fa5]{2,18})\s*([1-9]|1\d)\s*$"#,
        options: []
    )
    private static let genericSingleMovieEpRe = try! NSRegularExpression(
        pattern: #"^(?:正片|全集|完整版|未删减版?|蓝光|超清|高清|标清|国语|粤语|中字|双语|hd|bd|tc|ts|cam|1080p|720p|4k|2160p|hd中字|bd中字|hd国语|bd国语|hd高清|超清中字|蓝光中字)$"#,
        options: [.caseInsensitive]
    )
    private static let multiSpaceRe = try! NSRegularExpression(pattern: #"\s+"#, options: [])
    private static let allDigitsRe = try! NSRegularExpression(pattern: #"^\d+$"#, options: [])
    private static let extraDerivativeRe = try! NSRegularExpression(
        pattern: #"(花絮|特辑|彩蛋|纯享|加更|幕后|纪录片|演唱会|预告|解说|速看|陪看|合集篇)"#,
        options: []
    )
    private static let franchiseBracketTailRe = try! NSRegularExpression(
        pattern: #"(\s*[\[【(（](?:4K|2160P|1080P|720P|HD|BD|国语|粤语|中字|双语|完结|全集|未删减)[^\]】)）]*[\]】)）])\s*$"#,
        options: [.caseInsensitive]
    )
    private static let franchiseCnEndRe = try! NSRegularExpression(
        pattern: #"^(.+?)\s*(?:[（(\[【·:：\-—]\s*)?第\s*([一二三四五六七八九十百零〇两\d]+)\s*([季部辑篇])(?:\s*[)）\]】])?\s*$"#,
        options: []
    )
    private static let franchiseCnMidRe = try! NSRegularExpression(
        pattern: #"^([\u4e00-\u9fa5A-Za-z0-9·]+?)\s*第\s*([一二三四五六七八九十百零〇两\d]+)\s*([季部])(?:\s+|[:：·\-—]).*$"#,
        options: []
    )
    private static let franchiseYearSuffixRe = try! NSRegularExpression(
        pattern: #"^([\u4e00-\u9fa5A-Za-z][\u4e00-\u9fa5A-Za-z0-9·\s]{1,22}?)\s*(?:[（(\[【·\-]\s*)?(20[123]\d)\s*[季期年]?(?:\s*[)）\]】])?\s*$"#,
        options: []
    )
    private static let franchiseTrailingSeqRe = try! NSRegularExpression(
        pattern: #"^([\u4e00-\u9fa5]{2,16})\s*([1-9])\s*$"#,
        options: []
    )
    private static let epSeasonEnRe = try! NSRegularExpression(
        pattern: #"(?:^|[^A-Za-z0-9])[Ss]0*(\d{1,2})\s*(?:[Ee]\s*\d+|[\]】)）\s.\-_])"#,
        options: []
    )
    private static let epSeasonCnRe = try! NSRegularExpression(
        pattern: #"第\s*([一二三四五六七八九十两\d]+)\s*[季部]"#,
        options: []
    )

    private static let titleTypePatterns: [(NSRegularExpression, AggregatedWorkType)] = [
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:动态漫画版?|动态漫版?|动态漫)[)）\]】]*)"#), .motionComic),
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:动画电影|动画版|动漫版|动画剧集|TV动画|电视动画|番剧版?)[)）\]】]*)"#, options: [.caseInsensitive]), .animation),
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:真人版|真人剧版?|真人电影|电视剧版|剧版)[)）\]】]*)"#), .series),
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:电影版|剧场版电影)[)）\]】]*)"#), .movie),
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:纪录片版?|记录片版?)[)）\]】]*)"#), .documentary),
        (try! NSRegularExpression(pattern: #"(?:[（(\[【·\-—:：\s]*(?:综艺版|真人秀)[)）\]】]*)"#), .variety),
    ]

    // MARK: - Title Normalization & Cleaning

    /// Strips netdisk release/edition clutter, episode progress tails, and quality tokens.
    public static func cleanDisplayTitle(_ raw: String) -> String {
        CanonicalTitleCleaner.clean(raw)
    }

    /// Folds Traditional->Simplified Chinese, full-width ASCII / CJK punctuation, and strips delimiters
    /// for normalized comparison keys.
    public static func normalizeTextKey(_ raw: String) -> String {
        CanonicalTitleCleaner.normalizeIdentityKey(raw)
    }

    // MARK: - Work Identity Extraction & Comparison

    /// Extracts canonical title, year, season, split-part number/marker, work type, and work form.
    public static func extractIdentity(from video: CmsVideo) -> WorkIdentity {
        let parsed = CanonicalTitleCleaner.parse(video.title, year: video.year)
        let display = parsed.cleanedTitle
        var working = display

        let workForm = SeriesScraperService.detectWorkForm(
            title: video.title,
            tag: video.tag,
            remarks: video.remarks
        )

        // 1. Explicit medium/work type in title (`三体 真人版` vs `三体 动画版`)
        var workType: AggregatedWorkType = .unknown
        var explicitTypeInTitle = false
        for (pattern, t) in titleTypePatterns {
            if matches(pattern, in: working) {
                var next = replaceAll(pattern, in: working, with: " ")
                next = replaceAll(emptyBracketsRe, in: next, with: " ")
                next = replaceAll(multiSpaceRe, in: next, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !next.isEmpty { working = next }
                workType = t
                explicitTypeInTitle = true
                break
            } else if matches(pattern, in: video.title) {
                workType = t
                explicitTypeInTitle = true
                break
            }
        }
        if workType == .unknown {
            workType = classifyMetaType(tag: video.tag, remarks: video.remarks)
        }
        if workForm == .motionComic {
            workType = .motionComic
        }

        // 2. Explicit part markers (`上篇`/`下篇`, `Part 1`/`Part 2`, `中篇`, `完结篇`)
        var partMarker = ""
        var partNumber: Int?
        if matches(part1Re, in: working) {
            partMarker = "part1"
            partNumber = 1
            working = replaceFirst(part1Re, in: working, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if matches(part2Re, in: working) {
            partMarker = "part2"
            partNumber = 2
            working = replaceFirst(part2Re, in: working, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if matches(partMidRe, in: working) {
            partMarker = "part_mid"
            partNumber = nil
            working = replaceFirst(partMidRe, in: working, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if matches(partFinalRe, in: working) {
            partMarker = "final"
            partNumber = nil
            working = replaceFirst(partFinalRe, in: working, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let m = firstMatch(partNumRe, in: working),
                  let dStr = captureGroup(m, 1, in: working) ?? captureGroup(m, 2, in: working),
                  let d = Int(dStr)
        {
            partMarker = "part\(d)"
            partNumber = d
            working = replaceFirst(partNumRe, in: working, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 3. Explicit year from `video.year`, `CanonicalTitleCleaner.parse`, or residual year in title.
        var year = parseYear(video.year) ?? parsed.extractedYear.flatMap { parseYear($0) }
        if let m = firstMatch(leadingYearEditionRe, in: working),
           let fullR = Range(m.range, in: working)
        {
            let remainder = String(working[fullR.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty {
                if year == nil, let yStr = captureGroup(m, 1, in: working) { year = Int(yStr) }
                working = remainder
            }
        }
        if let m = firstMatch(bracketedYearRe, in: working) {
            let remainder = replaceAll(
                multiSpaceRe,
                in: replaceFirst(bracketedYearRe, in: working, with: " "),
                with: " "
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty && !matches(allDigitsRe, in: remainder) {
                if year == nil, let yStr = captureGroup(m, 1, in: working) { year = Int(yStr) }
                working = remainder
            }
        }
        if let m = firstMatch(trailingYearRe, in: working),
           let fullR = Range(m.range, in: working)
        {
            let remainder = String(working[..<fullR.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty && !matches(allDigitsRe, in: remainder) {
                if year == nil, let yStr = captureGroup(m, 1, in: working) { year = Int(yStr) }
                working = remainder
            }
        }

        // 4. Season / sequel number (`第X季/部/辑`, `Season X`, `S0X`, `庆余年2` / `庆余年Ⅱ`)
        working = SeriesScraperService.normalizeSequelNumerals(working)
        var seasonNumber: Int?
        if let m = firstMatch(cnSeasonEndRe, in: working),
           let base = captureGroup(m, 1, in: working)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let numStr = captureGroup(m, 2, in: working),
           let num = SeriesScraperService.parseChineseInt(numStr),
           !base.isEmpty && num > 0
        {
            working = base
            seasonNumber = num
        } else if let m = firstMatch(cnSeasonMidRe, in: working),
                  let base = captureGroup(m, 1, in: working)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let numStr = captureGroup(m, 2, in: working),
                  let num = SeriesScraperService.parseChineseInt(numStr),
                  !base.isEmpty && num > 0
        {
            working = base
            seasonNumber = num
        } else if let m = firstMatch(enSeasonEndRe, in: working),
                  let base = captureGroup(m, 1, in: working)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let numStr = captureGroup(m, 2, in: working) ?? captureGroup(m, 3, in: working),
                  let num = Int(numStr),
                  !base.isEmpty && num > 0
        {
            working = base
            seasonNumber = num
        } else if let m = firstMatch(trailingSequelRe, in: working),
                  let base = captureGroup(m, 1, in: working)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let numStr = captureGroup(m, 2, in: working),
                  let num = Int(numStr),
                  !base.isEmpty && num > 0
        {
            working = base
            seasonNumber = num
        }

        working = replaceAll(emptyBracketsRe, in: working, with: " ")
        working = replaceAll(multiSpaceRe, in: working, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty {
            working = display.isEmpty ? video.title.trimmingCharacters(in: .whitespacesAndNewlines) : display
        }

        return WorkIdentity(
            canonicalTitle: working,
            normalizedTitleKey: normalizeTextKey(working),
            year: year,
            seasonNumber: seasonNumber,
            partNumber: partNumber,
            partMarker: partMarker,
            workType: workType,
            workForm: workForm,
            displayTitle: display.isEmpty ? video.title.trimmingCharacters(in: .whitespacesAndNewlines) : display,
            explicitTypeInTitle: explicitTypeInTitle
        )
    }

    /// Validates whether two `WorkIdentity` values represent the exact same work & season across sites:
    /// enforces year difference `<= 2` when both years are present, strict season/part separation,
    /// strict `MediaWorkForm` separation, and compatible `AggregatedWorkType`.
    public static func isSameWorkIdentity(_ a: WorkIdentity, _ b: WorkIdentity) -> Bool {
        guard !a.normalizedTitleKey.isEmpty, a.normalizedTitleKey == b.normalizedTitleKey else {
            return false
        }
        // Strict MediaWorkForm separation (`动态漫画` never merges with standard anime/drama).
        if a.workForm != b.workForm {
            return false
        }
        // Strict split-part separation (`上篇` / `下篇` / `Part 1` / `Part 2`).
        if a.partNumber != b.partNumber || a.partMarker != b.partMarker {
            return false
        }
        // Unmarked and Season 1 are compatible; Season 2+ never merges with S1.
        if a.effectiveSeason != b.effectiveSeason {
            return false
        }
        // When both explicit years are present, tolerate <= 2 years (festival/release/streaming drift)
        // while keeping same-title remakes strictly separated.
        if let ya = a.year, let yb = b.year, abs(ya - yb) > 2 {
            return false
        }
        // Distinct media categories never merge.
        if a.workType != .unknown && b.workType != .unknown && a.workType != b.workType {
            return false
        }
        if (a.explicitTypeInTitle && b.workType == .unknown)
            || (b.explicitTypeInTitle && a.workType == .unknown)
        {
            return false
        }
        return true
    }

    // MARK: - Search Result Aggregation

    private final class WorkBucket {
        var identity: WorkIdentity
        let firstSeenIndex: Int
        var sources: [WorkSourceRef] = []
        var seenSourceIds = Set<String>()

        init(identity: WorkIdentity, firstSeenIndex: Int) {
            self.identity = identity
            self.firstSeenIndex = firstSeenIndex
        }
    }

    /// Groups multi-site search hits into deduplicated `AggregatedWorkGroup` cards,
    /// ranking sources by quality metadata, logged-in netdisk drives, and preferred drive order.
    public static func aggregateSearchResults(
        _ hits: [(site: CmsSite, video: CmsVideo)],
        query: String = "",
        loggedInDrives: Set<String> = [],
        preferredDriveOrder: [String] = []
    ) -> [AggregatedWorkGroup] {
        guard !hits.isEmpty else { return [] }
        let normalizedQuery = normalizeTextKey(query)
        let normalizedLoggedIn = Set(loggedInDrives.map { $0.lowercased() })
        let normalizedDriveOrder = preferredDriveOrder.map { $0.lowercased() }

        struct Entry {
            let index: Int
            let ref: WorkSourceRef
            let identity: WorkIdentity
        }

        var entries: [Entry] = []
        entries.reserveCapacity(hits.count)
        for (i, hit) in hits.enumerated() {
            let identity = extractIdentity(from: hit.video)
            let qScore = computeSourceQualityScore(
                site: hit.site,
                video: hit.video,
                loggedInDrives: normalizedLoggedIn,
                preferredDriveOrder: normalizedDriveOrder
            )
            let ref = WorkSourceRef(
                site: hit.site,
                video: hit.video,
                identity: identity,
                qualityScore: qScore
            )
            entries.append(Entry(index: i, ref: ref, identity: identity))
        }

        // Bucket explicit-year/explicit-type items first to anchor remake/medium partitions.
        let ordered = entries.sorted { a, b in
            let aSpec = (a.identity.year != nil ? 2 : 0) + (a.identity.workType != .unknown ? 1 : 0)
            let bSpec = (b.identity.year != nil ? 2 : 0) + (b.identity.workType != .unknown ? 1 : 0)
            if aSpec != bSpec { return aSpec > bSpec }
            return a.index < b.index
        }

        var buckets: [WorkBucket] = []
        for entry in ordered {
            let compatible = buckets.filter { isSameWorkIdentity($0.identity, entry.identity) }
            var target: WorkBucket?
            if compatible.count == 1 {
                target = compatible[0]
            } else if compatible.count > 1 {
                let exact = compatible.filter {
                    $0.identity.year == entry.identity.year && $0.identity.workType == entry.identity.workType
                }
                if exact.count == 1 {
                    target = exact[0]
                }
            }
            if let existing = target {
                existing.identity = existing.identity.refined(with: entry.identity)
                if existing.seenSourceIds.insert(entry.ref.id).inserted {
                    existing.sources.append(entry.ref)
                }
            } else {
                let bucket = WorkBucket(identity: entry.identity, firstSeenIndex: entry.index)
                bucket.seenSourceIds.insert(entry.ref.id)
                bucket.sources.append(entry.ref)
                buckets.append(bucket)
            }
        }

        var scored: [(group: AggregatedWorkGroup, rank: Int, firstSeen: Int)] = []
        scored.reserveCapacity(buckets.count)

        for bucket in buckets {
            let sortedSources = bucket.sources.sorted { a, b in
                if a.qualityScore != b.qualityScore {
                    return a.qualityScore > b.qualityScore
                }
                let aPoster = isUsablePoster(a.video.poster) ? 1 : 0
                let bPoster = isUsablePoster(b.video.poster) ? 1 : 0
                if aPoster != bPoster { return aPoster > bPoster }
                return a.id < b.id
            }

            let primary = sortedSources[0]
            var bestPoster = ""
            var bestYear = bucket.identity.year.map { "\($0)" } ?? ""
            var bestArea = ""
            var bestActor = ""
            var bestTag = ""
            var bestRemarks = ""
            var bestRemarksScore = -1
            var bestDouban: Double?
            var bestRt: Int?
            var bestDisplayTitle = bucket.identity.displayTitle

            for ref in sortedSources {
                let v = ref.video
                if bestPoster.isEmpty && isUsablePoster(v.poster) {
                    bestPoster = v.poster.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if bestYear.isEmpty {
                    let y = v.year.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !y.isEmpty { bestYear = y }
                }
                if bestArea.isEmpty {
                    let a = v.area.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !a.isEmpty { bestArea = a }
                }
                if bestActor.isEmpty {
                    let ac = v.actor.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ac.isEmpty { bestActor = ac }
                }
                if bestTag.isEmpty {
                    let t = v.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { bestTag = t }
                }
                let rs = remarksRichness(v.remarks)
                if rs > bestRemarksScore {
                    bestRemarksScore = rs
                    bestRemarks = v.remarks.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let ds = v.doubanScore, (bestDouban == nil || ds > bestDouban!) {
                    bestDouban = ds
                }
                if let rts = v.rtScore, (bestRt == nil || rts > bestRt!) {
                    bestRt = rts
                }
                let clean = cleanDisplayTitle(v.title)
                if !clean.isEmpty
                    && (bestDisplayTitle.isEmpty
                        || (clean.count < bestDisplayTitle.count
                            && extractIdentity(from: v).normalizedTitleKey == bucket.identity.normalizedTitleKey))
                {
                    bestDisplayTitle = clean
                }
            }
            if bestPoster.isEmpty {
                bestPoster = primary.video.poster.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if bestDisplayTitle.isEmpty {
                bestDisplayTitle = primary.video.title.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let group = AggregatedWorkGroup(
                id: bucket.identity.identityKey,
                identity: bucket.identity,
                displayTitle: bestDisplayTitle,
                poster: bestPoster,
                year: bestYear,
                area: bestArea,
                remarks: bestRemarks,
                actor: bestActor,
                tag: bestTag,
                doubanScore: bestDouban,
                rtScore: bestRt,
                sources: sortedSources
            )

            var rank = 0
            if !normalizedQuery.isEmpty {
                let normTitle = normalizeTextKey(bestDisplayTitle)
                let normBase = bucket.identity.normalizedTitleKey
                if normTitle == normalizedQuery || normBase == normalizedQuery {
                    rank += 500
                } else if normTitle.hasPrefix(normalizedQuery) || normBase.hasPrefix(normalizedQuery) {
                    rank += 300
                } else if normTitle.contains(normalizedQuery) || normBase.contains(normalizedQuery) {
                    rank += 150
                }
            }
            rank += min(max(sortedSources.count, 1), 20) * 20
            if isUsablePoster(bestPoster) { rank += 15 }
            rank += min(primary.qualityScore, 40)

            scored.append((group: group, rank: rank, firstSeen: bucket.firstSeenIndex))
        }

        scored.sort { a, b in
            if !normalizedQuery.isEmpty && a.rank != b.rank {
                return a.rank > b.rank
            }
            if a.group.sourceCount != b.group.sourceCount {
                return a.group.sourceCount > b.group.sourceCount
            }
            return a.firstSeen < b.firstSeen
        }

        return scored.map(\.group)
    }

    // MARK: - Unified Cross-Site Episode Slots

    /// Merges episodes across all hydrated `WorkSourceDetail` payloads into deduplicated
    /// `AggregatedEpisodeSlot` entries, ranking each slot's offers by media badge quality,
    /// logged-in netdisk drives, and preferred drive ordering.
    public static func buildUnifiedEpisodes(
        details: [WorkSourceDetail],
        preferredDriveOrder: [String] = [],
        loggedInDrives: Set<String> = []
    ) -> [AggregatedEpisodeSlot] {
        guard !details.isEmpty else { return [] }
        let normalizedLoggedIn = Set(loggedInDrives.map { $0.lowercased() })
        let normalizedDriveOrder = preferredDriveOrder.map { $0.lowercased() }

        struct ScrapedLineEntry {
            let site: CmsSite
            let video: CmsVideo
            let lineIndex: Int
            let line: CmsLine
            let scraped: LineEpisodeScrapeResult
        }

        var scrapedEntries: [ScrapedLineEntry] = []
        var allExplicitSeasons = Set<Int>()

        for item in details {
            let video = item.effectiveVideo
            for (lineIdx, line) in video.lines.enumerated() where !line.episodes.isEmpty {
                let scraped = SeriesScraperService.scrapeLineEpisodes(
                    episodes: line.episodes,
                    seriesTitle: video.title
                )
                scrapedEntries.append(
                    ScrapedLineEntry(
                        site: item.site,
                        video: video,
                        lineIndex: lineIdx,
                        line: line,
                        scraped: scraped
                    )
                )
                for info in scraped.byOriginalIndex where !info.isSpecial {
                    if let s = info.seasonNumber {
                        allExplicitSeasons.insert(s)
                    }
                }
            }
        }

        let hasMultiSeasonAcrossSources = allExplicitSeasons.count >= 2 || allExplicitSeasons.contains(where: { $0 >= 2 })

        struct SlotMeta {
            let label: String
            let seasonNumber: Int?
            let episodeNumber: Int?
            let partTag: String
            let dateKey: String
            let isSpecial: Bool
        }

        var slotOrder: [String] = []
        var slotMeta: [String: SlotMeta] = [:]
        var slotOffers: [String: [AggregatedEpisodeOffer]] = [:]
        var seenOffers = Set<String>()

        for entry in scrapedEntries {
            let lineDriveKey = entry.line.netdiskDriveKey?.lowercased()
            for (epIdx, ep) in entry.line.episodes.enumerated() {
                guard let info = entry.scraped.infoForOriginalIndex(epIdx) else { continue }
                let badges = MediaBadges.fuse(
                    sources: [entry.line.name, ep.name, ep.originalFileName],
                    track: nil,
                    maxBadges: 5
                )
                let offerScore = computeOfferScore(
                    line: entry.line,
                    episode: ep,
                    badges: badges,
                    driveKey: lineDriveKey,
                    loggedInDrives: normalizedLoggedIn,
                    preferredDriveOrder: normalizedDriveOrder
                )
                let offer = AggregatedEpisodeOffer(
                    site: entry.site,
                    line: entry.line,
                    lineIndex: entry.lineIndex,
                    episode: ep,
                    episodeIndex: epIdx,
                    badges: badges,
                    driveKey: lineDriveKey,
                    score: offerScore
                )
                guard seenOffers.insert(offer.offerKey).inserted else { continue }

                let partKeySuffix = info.partTag.isEmpty ? "" : "_p_\(info.partTag)"
                let partLabelSuffix = info.partDisplaySuffix

                let slotKey: String
                let label: String
                var slotSeason: Int?
                var slotEpNum: Int?
                let isSpecial = info.isSpecial

                if !isSpecial, let epNum = info.resolvedEpisodeNumber {
                    slotEpNum = epNum
                    if let explicitSeason = info.seasonNumber,
                       explicitSeason >= 2 || hasMultiSeasonAcrossSources
                    {
                        slotSeason = explicitSeason
                    }
                    let endSuffix: String = {
                        if let end = info.endEpisodeNumber, end > epNum { return "_to_\(end)" }
                        return ""
                    }()
                    let dateSuffix = info.dateKey.isEmpty ? "" : "_d_\(info.dateKey)"
                    if let s = slotSeason {
                        slotKey = "ep_s\(s)_\(epNum)\(endSuffix)\(dateSuffix)\(partKeySuffix)"
                        label = String(format: "S%02dE%02d", s, epNum) + partLabelSuffix
                    } else {
                        slotKey = "ep_\(epNum)\(endSuffix)\(dateSuffix)\(partKeySuffix)"
                        let baseEpLabel: String
                        if let end = info.endEpisodeNumber, end > epNum {
                            baseEpLabel = "第 \(epNum)–\(end) 集"
                        } else {
                            baseEpLabel = "第 \(epNum) 集"
                        }
                        label = "\(baseEpLabel)\(partLabelSuffix)"
                    }
                } else if !isSpecial && !info.dateKey.isEmpty {
                    slotKey = "date_\(info.dateKey)\(partKeySuffix)"
                    let d = info.dateKey
                    let formattedDate: String
                    if d.count == 8 {
                        let y = d.prefix(4)
                        let m = d.dropFirst(4).prefix(2)
                        let day = d.dropFirst(6).prefix(2)
                        formattedDate = "\(y)-\(m)-\(day)"
                    } else {
                        formattedDate = d
                    }
                    label = "\(formattedDate)期\(partLabelSuffix)"
                } else if isSpecial {
                    var cleanSp = replaceAll(qualityTokenRe, in: ep.name, with: "")
                    cleanSp = replaceAll(audioTailRe, in: cleanSp, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let normSp = normalizeTextKey(cleanSp.isEmpty ? info.displayLabel : cleanSp)
                    let spSeasonPrefix = info.seasonNumber.map { "s\($0)_" } ?? ""
                    slotKey = "sp_\(spSeasonPrefix)\(normSp.isEmpty ? "\(epIdx)" : normSp)\(partKeySuffix)"
                    label = cleanSp.isEmpty ? info.displayLabel : cleanSp
                } else {
                    let rawTrim = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let normRaw = normalizeTextKey(rawTrim)
                    if entry.line.episodes.count == 1
                        && info.partTag.isEmpty
                        && matches(genericSingleMovieEpRe, in: normRaw)
                    {
                        slotKey = "movie_main"
                        label = "正片"
                    } else {
                        slotKey = "raw_\(normRaw.isEmpty ? "\(epIdx)" : normRaw)\(partKeySuffix)"
                        label = rawTrim.isEmpty ? "第 \(epIdx + 1) 集" : rawTrim
                    }
                }

                if slotOffers[slotKey] == nil {
                    slotOrder.append(slotKey)
                    slotOffers[slotKey] = []
                    slotMeta[slotKey] = SlotMeta(
                        label: label,
                        seasonNumber: slotSeason,
                        episodeNumber: slotEpNum,
                        partTag: info.partTag,
                        dateKey: info.dateKey,
                        isSpecial: isSpecial
                    )
                }
                slotOffers[slotKey]?.append(offer)
            }
        }

        var slots: [AggregatedEpisodeSlot] = slotOrder.compactMap { key in
            guard let meta = slotMeta[key], let rawOffers = slotOffers[key] else { return nil }
            let rankedOffers = rawOffers.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.offerKey < rhs.offerKey
            }
            return AggregatedEpisodeSlot(
                id: key,
                label: meta.label,
                episodeNumber: meta.episodeNumber,
                seasonNumber: meta.seasonNumber,
                isSpecial: meta.isSpecial,
                offers: rankedOffers
            )
        }

        var indexByKey: [String: Int] = [:]
        for (i, k) in slotOrder.enumerated() { indexByKey[k] = i }

        func partOrder(_ tag: String) -> Int {
            switch tag {
            case "": return 0
            case "part1": return 1
            case "part_mid": return 2
            case "part2": return 3
            case "final": return 99
            default:
                if tag.hasPrefix("part"), let n = Int(tag.dropFirst(4)) { return n }
                return 50
            }
        }

        func groupRank(_ s: AggregatedEpisodeSlot) -> Int {
            if !s.isSpecial && s.episodeNumber != nil { return 0 }
            if !s.isSpecial { return 1 }
            return 2
        }

        slots.sort { a, b in
            let ra = groupRank(a)
            let rb = groupRank(b)
            if ra != rb { return ra < rb }
            let ma = slotMeta[a.id]
            let mb = slotMeta[b.id]
            if ra == 0 {
                let sa = a.seasonNumber ?? 1
                let sb = b.seasonNumber ?? 1
                if sa != sb { return sa < sb }
                let na = a.episodeNumber ?? 0
                let nb = b.episodeNumber ?? 0
                if na != nb { return na < nb }
                let pa = partOrder(ma?.partTag ?? "")
                let pb = partOrder(mb?.partTag ?? "")
                if pa != pb { return pa < pb }
            } else if ra == 1, let da = ma?.dateKey, let db = mb?.dateKey, !da.isEmpty, !db.isEmpty {
                if da != db { return da < db }
                let pa = partOrder(ma?.partTag ?? "")
                let pb = partOrder(mb?.partTag ?? "")
                if pa != pb { return pa < pb }
            }
            return (indexByKey[a.id] ?? 0) < (indexByKey[b.id] ?? 0)
        }

        return slots
    }

    // MARK: - In-Line & Multi-Season Franchise Discovery

    /// Extracts in-line season buckets when a single line contains episodes spanning
    /// multiple seasons (e.g. `S01E01..S01E08`, `S02E01..S02E08`). Returns `[]` if single-season.
    public static func extractInLineSeasons(from episodes: [CmsEpisode]) -> [InLineSeason] {
        guard episodes.count >= 2 else { return [] }
        var buckets: [Int: [Int]] = [:]
        var lastDetectedSeason: Int?
        var explicitCount = 0

        for (i, ep) in episodes.enumerated() {
            let detected = detectEpisodeSeasonNumber(ep.name)
                ?? (ep.originalFileName.isEmpty ? nil : detectEpisodeSeasonNumber(ep.originalFileName))
                ?? (ep.directoryPath.isEmpty ? nil : SeriesScraperService.extractSeasonNumber(ep.directoryPath))
            if let s = detected {
                explicitCount += 1
                lastDetectedSeason = s
            }
            if let key = detected ?? lastDetectedSeason {
                buckets[key, default: []].append(i)
            }
        }

        guard buckets.count >= 2 && explicitCount >= 2 else { return [] }
        let sortedKeys = buckets.keys.sorted()
        var assigned = Set<Int>()
        for arr in buckets.values { assigned.formUnion(arr) }
        if assigned.count < episodes.count, let firstKey = sortedKeys.first {
            var firstList = buckets[firstKey] ?? []
            for i in 0..<episodes.count where !assigned.contains(i) {
                firstList.append(i)
            }
            firstList.sort()
            buckets[firstKey] = firstList
        }

        return sortedKeys.map { k in
            InLineSeason(
                seasonNumber: k,
                label: k >= 1990 ? "\(k) 季" : "第 \(k) 季",
                episodeIndices: buckets[k] ?? []
            )
        }
    }

    /// Determines whether `candidate` belongs to the same multi-season franchise as `base`,
    /// returning `(seasonNumber, label)` when compatible or `nil` otherwise.
    public static func isSameFranchiseSeasonCandidate(
        base: CmsVideo,
        candidate: CmsVideo
    ) -> (seasonNumber: Int?, label: String)? {
        let baseForm = SeriesScraperService.detectWorkForm(title: base.title, tag: base.tag, remarks: base.remarks)
        let candForm = SeriesScraperService.detectWorkForm(title: candidate.title, tag: candidate.tag, remarks: candidate.remarks)
        guard baseForm == candForm else { return nil }

        let cur = parseSeriesSeasonInfo(base.title)
        let cand = parseSeriesSeasonInfo(candidate.title)
        let curNorm = normalizeTextKey(cur.baseTitle)
        let candNorm = normalizeTextKey(cand.baseTitle)
        guard !curNorm.isEmpty, curNorm == candNorm else { return nil }

        if matches(extraDerivativeRe, in: base.title) != matches(extraDerivativeRe, in: candidate.title) {
            return nil
        }

        return (seasonNumber: cand.hasExplicitSeason ? cand.seasonNumber : 1, label: cand.seasonLabel)
    }

    // MARK: - Internal Helpers

    internal static func isUsablePoster(_ url: String) -> Bool {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !u.isEmpty else { return false }
        if u.hasPrefix("emby://") { return true }
        guard u.hasPrefix("http://") || u.hasPrefix("https://") else { return false }
        return !u.contains("nopic")
            && !u.contains("no_pic")
            && !u.contains("default.jpg")
            && !u.contains("placeholder")
            && !u.contains("/personage/")
            && !u.contains("/avatar/")
    }

    private static func parseYear(_ raw: String) -> Int? {
        guard let m = firstMatch(fourDigitYearRe, in: raw),
              let s = captureGroup(m, 1, in: raw),
              let y = Int(s),
              y >= 1900 && y <= 2039
        else { return nil }
        return y
    }

    private static func classifyMetaType(tag: String, remarks: String) -> AggregatedWorkType {
        let text = "\(tag) \(remarks)".lowercased()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unknown }
        if text.contains("动态漫") || text.contains("动态漫画") { return .motionComic }
        if text.contains("动漫") || text.contains("动画") || text.contains("番剧")
            || text.contains("国漫") || text.contains("日漫") || text.contains("美漫") || text.contains("anime")
        {
            return .animation
        }
        if text.contains("综艺") || text.contains("真人秀") || text.contains("脱口秀")
            || text.contains("晚会") || text.contains("选秀")
        {
            return .variety
        }
        if text.contains("纪录片") || text.contains("记录片") || text.contains("documentary") {
            return .documentary
        }
        let movieTokens = [
            "电影", "剧情片", "动作片", "喜剧片", "科幻片", "恐怖片", "爱情片",
            "战争片", "悬疑片", "犯罪片", "奇幻片", "灾难片", "惊悚片", "院线",
        ]
        if movieTokens.contains(where: { text.contains($0) }) { return .movie }
        let seriesTokens = [
            "真人", "电视剧", "国产剧", "大陆剧", "内地剧", "美剧", "欧美剧",
            "日剧", "韩剧", "港剧", "台剧", "泰剧", "海外剧", "连续剧", "网剧", "短剧", "剧集",
        ]
        if seriesTokens.contains(where: { text.contains($0) }) { return .series }
        return .unknown
    }

    private static func remarksRichness(_ remarks: String) -> Int {
        let r = remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { return 0 }
        var score = 1
        let lower = r.lowercased()
        if lower.contains("4k") || lower.contains("2160") || lower.contains("hdr") || lower.contains("杜比") {
            score += 4
        }
        if r.contains("全") || r.contains("完结") || r.contains("更新") {
            score += 3
        }
        if lower.contains("1080") || lower.contains("hd") || lower.contains("bd") {
            score += 2
        }
        return score
    }

    private static func computeSourceQualityScore(
        site: CmsSite,
        video: CmsVideo,
        loggedInDrives: Set<String>,
        preferredDriveOrder: [String]
    ) -> Int {
        var score = 0
        if isUsablePoster(video.poster) { score += 20 }
        score += remarksRichness(video.remarks) * 3
        if !video.year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 4 }
        if video.doubanScore != nil || video.rtScore != nil { score += 4 }
        if site.isPrimaryPlayableVodSite { score += 4 }

        let badges = MediaBadges.videoBadges(for: video, maxBadges: 5)
        for b in badges {
            switch b.id {
            case "res_8k", "res_4k": score += 12
            case "combo_dv_atmos", "combo_dv_truehd", "combo_dv_ddp": score += 10
            case "dr_dv", "dr_hdr10plus", "src_remux": score += 8
            case "dr_hdr10", "dr_hdr", "src_bluray", "res_1080p": score += 5
            default: break
            }
        }

        let detectedDrives = inferSiteDriveKeys(site: site, video: video)
        if !detectedDrives.isEmpty {
            if !detectedDrives.isDisjoint(with: loggedInDrives) {
                score += 25
            }
            for (idx, pref) in preferredDriveOrder.enumerated() where detectedDrives.contains(pref) {
                score += max(2, 14 - idx * 3)
                break
            }
        }
        return score
    }

    private static func inferSiteDriveKeys(site: CmsSite, video: CmsVideo) -> Set<String> {
        var keys = Set<String>()
        for line in video.lines {
            if let k = line.netdiskDriveKey?.lowercased() {
                keys.insert(k)
            }
        }
        let hint = "\(site.name) \(site.api)".lowercased()
        if hint.contains("quark") || hint.contains("夸克") || hint.contains("夸父") { keys.insert("quark") }
        if hint.contains("uc") || hint.contains("优汐") { keys.insert("uc") }
        if hint.contains("baidu") || hint.contains("百度") || hint.contains("嘟嘟") { keys.insert("baidu") }
        if hint.contains("ali") || hint.contains("阿里") || hint.contains("阿狸") { keys.insert("ali") }
        if hint.contains("115") { keys.insert("115") }
        return keys
    }

    private static func computeOfferScore(
        line: CmsLine,
        episode: CmsEpisode,
        badges: [MediaBadge],
        driveKey: String?,
        loggedInDrives: Set<String>,
        preferredDriveOrder: [String]
    ) -> Int {
        var score = 0
        for b in badges {
            switch b.id {
            case "res_8k": score += 45
            case "res_4k": score += 40
            case "res_2k": score += 28
            case "res_1080p": score += 20
            case "res_720p": score += 10
            case "combo_dv_atmos", "combo_dv_truehd", "combo_dv_ddp": score += 22
            case "dr_dv", "dr_hdr10plus": score += 16
            case "dr_hdr10", "dr_hlg", "dr_hdr": score += 10
            case "src_remux": score += 18
            case "src_bluray": score += 14
            case "src_webdl": score += 8
            case "aud_atmos", "aud_dtsx", "aud_truehd", "aud_dtshd_ma": score += 10
            default: break
            }
        }
        if let dk = driveKey {
            if loggedInDrives.contains(dk) {
                score += 35
            } else {
                score -= 10
            }
            if let idx = preferredDriveOrder.firstIndex(of: dk) {
                score += max(2, 16 - idx * 3)
            }
        } else {
            if episode.isDirectPlayable { score += 12 }
            if line.isM3u8Preferred { score += 6 }
        }
        return score
    }

    private static func detectEpisodeSeasonNumber(_ rawName: String) -> Int? {
        if let m = firstMatch(epSeasonEnRe, in: rawName),
           let sStr = captureGroup(m, 1, in: rawName),
           let n = Int(sStr), n > 0 && n <= 99
        {
            return n
        }
        if let m = firstMatch(epSeasonCnRe, in: rawName),
           let sStr = captureGroup(m, 1, in: rawName),
           let n = SeriesScraperService.parseChineseInt(sStr), n > 0 && n <= 99
        {
            return n
        }
        return nil
    }

    private static func parseSeriesSeasonInfo(
        _ rawTitle: String
    ) -> (baseTitle: String, seasonNumber: Int, seasonLabel: String, hasExplicitSeason: Bool) {
        var cleaned = replaceAll(franchiseBracketTailRe, in: rawTitle, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) }
        cleaned = SeriesScraperService.normalizeSequelNumerals(cleaned)

        if let m = firstMatch(franchiseCnEndRe, in: cleaned),
           let base = captureGroup(m, 1, in: cleaned)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let numStr = captureGroup(m, 2, in: cleaned),
           let unit = captureGroup(m, 3, in: cleaned),
           let num = SeriesScraperService.parseChineseInt(numStr),
           !base.isEmpty && num > 0
        {
            return (base, num, "第 \(num) \(unit)", true)
        }
        if let m = firstMatch(franchiseCnMidRe, in: cleaned),
           let base = captureGroup(m, 1, in: cleaned)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let numStr = captureGroup(m, 2, in: cleaned),
           let unit = captureGroup(m, 3, in: cleaned),
           let num = SeriesScraperService.parseChineseInt(numStr),
           !base.isEmpty && num > 0
        {
            return (base, num, "第 \(num) \(unit)", true)
        }
        if let m = firstMatch(enSeasonEndRe, in: cleaned),
           let base = captureGroup(m, 1, in: cleaned)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let numStr = captureGroup(m, 2, in: cleaned) ?? captureGroup(m, 3, in: cleaned),
           let num = Int(numStr),
           !base.isEmpty && num > 0
        {
            return (base, num, "第 \(num) 季", true)
        }
        if let m = firstMatch(franchiseYearSuffixRe, in: cleaned),
           let base = captureGroup(m, 1, in: cleaned)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let yrStr = captureGroup(m, 2, in: cleaned),
           let yr = Int(yrStr),
           !base.isEmpty && !matches(allDigitsRe, in: base)
        {
            return (base, yr, "\(yr) 季", true)
        }
        if let m = firstMatch(franchiseTrailingSeqRe, in: cleaned),
           let base = captureGroup(m, 1, in: cleaned)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let numStr = captureGroup(m, 2, in: cleaned),
           let num = Int(numStr),
           !base.isEmpty
        {
            return (base, num, "第 \(num) 季", true)
        }
        return (cleaned, 1, "第 1 季", false)
    }

    // MARK: - Regex Helpers

    private static func matches(_ re: NSRegularExpression, in text: String) -> Bool {
        re.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }

    private static func firstMatch(_ re: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        re.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    private static func captureGroup(_ match: NSTextCheckingResult, _ idx: Int, in text: String) -> String? {
        guard idx < match.numberOfRanges else { return nil }
        let r = match.range(at: idx)
        guard r.location != NSNotFound, let sr = Range(r, in: text) else { return nil }
        return String(text[sr])
    }

    private static func replaceAll(_ re: NSRegularExpression, in text: String, with template: String) -> String {
        re.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: text.utf16.count),
            withTemplate: template
        )
    }

    private static func replaceFirst(_ re: NSRegularExpression, in text: String, with template: String) -> String {
        guard let m = firstMatch(re, in: text) else { return text }
        let mutable = NSMutableString(string: text)
        let replacement = re.replacementString(for: m, in: text, offset: 0, template: template)
        mutable.replaceCharacters(in: m.range, with: replacement)
        return mutable as String
    }
}
