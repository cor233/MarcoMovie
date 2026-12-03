// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Visual style token for plain-text media specification badges.
public enum MediaBadgeStyle: String, Codable, Hashable, Sendable {
    case uhdGold
    case hdCyan
    case sdNeutral
    case visionPurple
    case hdrBlue
    case discEmerald
    case streamTeal
    case spatialAudio
    case standardAudio
    case codecSlate
    case platformTag
    case premiumCombo
    case editionGold
    case scoreDouban
    case scoreRottenTomatoes
}

/// Immutable plain-text media specification badge parsed from metadata or live player tracks.
public struct MediaBadge: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var group: String
    public var label: String
    public var priority: Int
    public var style: MediaBadgeStyle

    public init(
        id: String,
        group: String,
        label: String,
        priority: Int,
        style: MediaBadgeStyle
    ) {
        self.id = id
        self.group = group
        self.label = label
        self.priority = priority
        self.style = style
    }
}

/// Live decoded media track parameters for fusing player HUD badges with metadata guesses.
public struct MediaTrackSpec: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var videoCodec: String?
    public var isDolbyVision: Bool
    public var isHdr10Plus: Bool
    public var isHdr10: Bool
    public var isHlg: Bool
    public var isHdr: Bool
    public var audioCodec: String?
    public var isAtmos: Bool
    public var isDtsX: Bool
    public var audioChannels: Int
    public var fps: Double?

    public init(
        width: Int = 0,
        height: Int = 0,
        videoCodec: String? = nil,
        isDolbyVision: Bool = false,
        isHdr10Plus: Bool = false,
        isHdr10: Bool = false,
        isHlg: Bool = false,
        isHdr: Bool = false,
        audioCodec: String? = nil,
        isAtmos: Bool = false,
        isDtsX: Bool = false,
        audioChannels: Int = 0,
        fps: Double? = nil
    ) {
        self.width = width
        self.height = height
        self.videoCodec = videoCodec
        self.isDolbyVision = isDolbyVision
        self.isHdr10Plus = isHdr10Plus
        self.isHdr10 = isHdr10
        self.isHlg = isHlg
        self.isHdr = isHdr
        self.audioCodec = audioCodec
        self.isAtmos = isAtmos
        self.isDtsX = isDtsX
        self.audioChannels = audioChannels
        self.fps = fps
    }

    public func toSyntheticTokens() -> String {
        var parts: [String] = []
        if width >= 7000 || height >= 4000 {
            parts.append("4320p")
        } else if width >= 3600 || height >= 2000 {
            parts.append("2160p")
        } else if width >= 2400 || height >= 1350 {
            parts.append("1440p")
        } else if width >= 1800 || height >= 1000 {
            parts.append("1080p")
        } else if width >= 1200 || height >= 700 {
            parts.append("720p")
        } else if width > 0 || height > 0 {
            parts.append("480p")
        }

        if isDolbyVision {
            parts.append("Dolby Vision")
        }
        if isHdr10Plus {
            parts.append("HDR10+")
        } else if isHdr10 {
            parts.append("HDR10")
        } else if isHlg {
            parts.append("HLG")
        } else if isHdr {
            parts.append("HDR")
        }

        if let vc = videoCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !vc.isEmpty {
            parts.append(vc)
        }
        if let ac = audioCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !ac.isEmpty {
            parts.append(ac)
        }
        if isAtmos {
            parts.append("Atmos")
        }
        if isDtsX {
            parts.append("DTS:X")
        }
        if audioChannels >= 8 {
            parts.append("7.1")
        } else if audioChannels >= 6 {
            parts.append("5.1")
        } else if audioChannels == 2 {
            parts.append("2.0")
        }
        return parts.joined(separator: " ")
    }
}

private struct CompiledBadgeRule: @unchecked Sendable {
    let id: String
    let group: String
    let label: String
    let regex: NSRegularExpression
    let anyRequiredTokens: [String]?
    let priority: Int
    let style: MediaBadgeStyle
    let badge: MediaBadge

    init?(
        id: String,
        group: String,
        label: String,
        pattern: String,
        priority: Int,
        style: MediaBadgeStyle,
        hints: [String]?
    ) {
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        self.id = id
        self.group = group
        self.label = label
        self.regex = compiled
        self.anyRequiredTokens = hints
        self.priority = priority
        self.style = style
        self.badge = MediaBadge(
            id: id,
            group: group,
            label: label,
            priority: priority,
            style: style
        )
    }

    func couldMatch(lower: String) -> Bool {
        guard let tokens = anyRequiredTokens else { return true }
        for token in tokens {
            if lower.contains(token) {
                return true
            }
        }
        return false
    }
}

private struct CompiledComboRule: Sendable {
    let id: String
    let group: String
    let label: String
    let requires: [String]
    let consumes: [String]
    let priority: Int
    let style: MediaBadgeStyle
    let badge: MediaBadge

    init(
        id: String,
        group: String,
        label: String,
        requires: [String],
        consumes: [String],
        priority: Int,
        style: MediaBadgeStyle
    ) {
        self.id = id
        self.group = group
        self.label = label
        self.requires = requires
        self.consumes = consumes
        self.priority = priority
        self.style = style
        self.badge = MediaBadge(
            id: id,
            group: group,
            label: label,
            priority: priority,
            style: style
        )
    }
}

/// Cross-platform media specification badge engine implementing
/// `shared/ui-spec/badge-rules.json` (schemaVersion 1).
public final class MediaBadges: @unchecked Sendable {
    public static let maxInputCodeUnits = 1024
    public static let lruCacheCapacity = 256

    public static let shared: MediaBadges = loadBundledOrDefault()

    private let rules: [CompiledBadgeRule]
    private let ruleById: [String: CompiledBadgeRule]
    private let comboRules: [CompiledComboRule]

    private let cacheLock = NSLock()
    private var cacheOrder: [String] = []
    private var cacheValues: [String: [MediaBadge]] = [:]

    // Supplemental edition / frame-rate / score matchers
    private static let imaxRegex = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])imax(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let fps120Regex = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])120[ ._-]?(?:fps|hz)(?![a-z0-9])|120\s*帧"#,
        options: [.caseInsensitive]
    )
    private static let fps60Regex = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])60[ ._-]?(?:fps|hz)(?![a-z0-9])|60\s*帧|高帧率?"#,
        options: [.caseInsensitive]
    )
    private static let directorsCutRegex = try! NSRegularExpression(
        pattern: #"导演剪辑版?|导剪版|(?:^|[^a-z0-9])director'?s?[ ._-]?cut(?![a-z0-9])|(?:^|[^a-z0-9])dc(?=[ ._-]+(?:2160[pi]|1080[pi]|4k|remux|bluray)(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )
    private static let extendedCutRegex = try! NSRegularExpression(
        pattern: #"加长版|未删减加长|(?:^|[^a-z0-9])extended(?:[ ._-]?(?:cut|edition))?(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let doubanScoreRegex = try! NSRegularExpression(
        pattern: #"豆瓣(?:评分)?\s*[:：★]?\s*([2-9]\.\d|10\.0)(?![0-9])"#,
        options: []
    )
    private static let rtScoreRegex = try! NSRegularExpression(
        pattern: #"(?:烂番茄(?:新鲜度|指数|好评率|评分)?|新鲜度|Tomatometer|Rotten\s*Tomatoes)\s*[:：为是达]?\s*(\d{1,3})\s*%|(\d{1,3})\s*%\s*(?:的)?(?:烂番茄|新鲜度)"#,
        options: [.caseInsensitive]
    )

    private init(rules: [CompiledBadgeRule], comboRules: [CompiledComboRule]) {
        self.rules = rules
        var byId: [String: CompiledBadgeRule] = [:]
        byId.reserveCapacity(rules.count)
        for r in rules {
            byId[r.id] = r
        }
        self.ruleById = byId
        self.comboRules = comboRules.sorted { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.id < rhs.id
        }
    }

    /// Loads `ui-spec/badge-rules.json` from `Bundle.module` (SwiftPM) or `Bundle.main` (app bundle),
    /// falling back to the compiled-in 45 base rules + 3 combo rules when unavailable.
    private static func loadBundledOrDefault() -> MediaBadges {
        var candidates: [URL] = []
        #if SWIFT_PACKAGE
        if let resUrl = Bundle.module.resourceURL {
            candidates.append(resUrl.appendingPathComponent("ui-spec/badge-rules.json"))
            candidates.append(resUrl.appendingPathComponent("badge-rules.json"))
        }
        #endif
        if let mainUrl = Bundle.main.resourceURL {
            candidates.append(mainUrl.appendingPathComponent("ui-spec/badge-rules.json"))
            candidates.append(mainUrl.appendingPathComponent("badge-rules.json"))
        }
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let text = String(data: data, encoding: .utf8),
               let parsed = fromJson(text)
            {
                return parsed
            }
        }
        return buildBuiltinDefault()
    }

    /// Constructs a `MediaBadges` instance from a `badge-rules.json` JSON string.
    public static func fromJson(_ jsonString: String) -> MediaBadges? {
        guard let data = jsonString.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rulesJson = root["rules"] as? [[String: Any]]
        else {
            return nil
        }

        let standardPatterns = standardRulePatterns
        var parsedRules: [CompiledBadgeRule] = []
        parsedRules.reserveCapacity(rulesJson.count)
        for item in rulesJson {
            guard let id = item["id"] as? String,
                  let group = item["group"] as? String,
                  let label = item["label"] as? String,
                  let pattern = item["pattern"] as? String,
                  let priorityNum = item["priority"] as? NSNumber,
                  let styleStr = item["style"] as? String
            else {
                return nil
            }
            let style = MediaBadgeStyle(rawValue: styleStr) ?? .sdNeutral
            let hints = (standardPatterns[id] == pattern) ? standardRuleHints[id] : nil
            guard let compiled = CompiledBadgeRule(
                id: id,
                group: group,
                label: label,
                pattern: pattern,
                priority: priorityNum.intValue,
                style: style,
                hints: hints
            ) else {
                return nil
            }
            parsedRules.append(compiled)
        }

        let comboJson = root["comboRules"] as? [[String: Any]] ?? []
        var parsedCombos: [CompiledComboRule] = []
        parsedCombos.reserveCapacity(comboJson.count)
        for item in comboJson {
            guard let id = item["id"] as? String,
                  let group = item["group"] as? String,
                  let label = item["label"] as? String,
                  let requires = item["requires"] as? [String],
                  let consumes = item["consumes"] as? [String],
                  let priorityNum = item["priority"] as? NSNumber,
                  let styleStr = item["style"] as? String
            else {
                continue
            }
            let style = MediaBadgeStyle(rawValue: styleStr) ?? .premiumCombo
            parsedCombos.append(
                CompiledComboRule(
                    id: id,
                    group: group,
                    label: label,
                    requires: requires,
                    consumes: consumes,
                    priority: priorityNum.intValue,
                    style: style
                )
            )
        }
        return MediaBadges(rules: parsedRules, comboRules: parsedCombos)
    }

    // MARK: - Normalization (Exact badge-rules.json Contract)

    /// Normalizes input per `badge-rules.json` `evaluationContract.normalization`:
    /// 1. Nil/empty -> `""`.
    /// 2. Percent-decode valid `%XX` UTF-8 byte sequences ONLY (preserves literal `+` and malformed `%`).
    /// 3. Collapse ASCII controls/space, C1 controls/NEL/NBSP, U+2028/U+2029, U+3000, U+FEFF into ASCII space `0x0020`.
    /// 4. Strip leading/trailing `0x0020` explicitly.
    /// 5. Truncate at 1024 UTF-16 code units without splitting surrogate pairs, then strip trailing `0x0020`.
    public static func normalize(_ input: String?) -> String {
        guard let input = input, !input.isEmpty else {
            return ""
        }
        let decoded = percentDecodeUtf8PreservePlus(input)
        let units = Array(decoded.utf16)
        let len = units.count

        if len <= maxInputCodeUnits {
            var clean = true
            var prevSpace = true
            for i in 0..<len {
                let ch = units[i]
                if ch == 0x0020 {
                    if prevSpace {
                        clean = false
                        break
                    }
                    prevSpace = true
                } else if isCollapsibleWhitespace(ch) {
                    clean = false
                    break
                } else {
                    prevSpace = false
                }
            }
            if clean && !prevSpace {
                return decoded
            }
        }

        var collapsed: [UInt16] = []
        collapsed.reserveCapacity(min(len, maxInputCodeUnits + 16))
        var pendingSpace = false
        for i in 0..<len {
            let ch = units[i]
            if isCollapsibleWhitespace(ch) {
                if !collapsed.isEmpty {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    collapsed.append(0x0020)
                    pendingSpace = false
                }
                collapsed.append(ch)
            }
        }

        var start = 0
        var end = collapsed.count
        while start < end && collapsed[start] == 0x0020 {
            start += 1
        }
        while end > start && collapsed[end - 1] == 0x0020 {
            end -= 1
        }
        if start >= end {
            return ""
        }

        let maxEnd = start + maxInputCodeUnits
        if end > maxEnd {
            end = maxEnd
            let last = collapsed[end - 1]
            if last >= 0xD800 && last <= 0xDBFF {
                end -= 1
            }
            while end > start && collapsed[end - 1] == 0x0020 {
                end -= 1
            }
        }
        if start >= end {
            return ""
        }
        let slice = Array(collapsed[start..<end])
        return String(utf16CodeUnits: slice, count: slice.count)
    }

    private static func isCollapsibleWhitespace(_ ch: UInt16) -> Bool {
        ch <= 0x0020
            || (ch >= 0x007F && ch <= 0x00A0)
            || ch == 0x2028
            || ch == 0x2029
            || ch == 0x3000
            || ch == 0xFEFF
    }

    private static func percentDecodeUtf8PreservePlus(_ input: String) -> String {
        guard input.contains("%") else { return input }
        let units = Array(input.utf16)
        let len = units.count
        var out: [UInt16] = []
        out.reserveCapacity(len)
        var i = 0
        while i < len {
            let cu = units[i]
            if cu == 0x0025 && i + 2 < len {
                let hi = hexDigit(units[i + 1])
                let lo = hexDigit(units[i + 2])
                if hi >= 0 && lo >= 0 {
                    var bytes: [UInt8] = []
                    while i + 2 < len && units[i] == 0x0025 {
                        let h = hexDigit(units[i + 1])
                        let l = hexDigit(units[i + 2])
                        if h < 0 || l < 0 { break }
                        bytes.append(UInt8((h << 4) | l))
                        i += 3
                    }
                    let decodedChunk = String(decoding: bytes, as: UTF8.self)
                    out.append(contentsOf: decodedChunk.utf16)
                    continue
                }
            }
            out.append(cu)
            i += 1
        }
        return String(utf16CodeUnits: out, count: out.count)
    }

    private static func hexDigit(_ cu: UInt16) -> Int {
        if cu >= 0x30 && cu <= 0x39 { return Int(cu - 0x30) }
        if cu >= 0x61 && cu <= 0x66 { return Int(cu - 0x61 + 10) }
        if cu >= 0x41 && cu <= 0x46 { return Int(cu - 0x41 + 10) }
        return -1
    }

    // MARK: - Instance Extraction & Fusion API

    public var cacheSize: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cacheValues.count
    }

    public func clearCache() {
        cacheLock.lock()
        cacheOrder.removeAll(keepingCapacity: false)
        cacheValues.removeAll(keepingCapacity: false)
        cacheLock.unlock()
    }

    public func extractBadges(from text: String, maxBadges: Int = 5) -> [MediaBadge] {
        guard !text.isEmpty, maxBadges != 0 else { return [] }
        let norm = Self.normalize(text)
        guard !norm.isEmpty else { return [] }

        if let cached = readCache(for: norm) {
            return capBadges(cached, maxBadges: maxBadges)
        }

        let matched = matchBaseRules(norm)
        let finalized = finalizeBadges(matched)
        writeCache(finalized, for: norm)
        return capBadges(finalized, maxBadges: maxBadges)
    }

    public func fuseBadges(
        sources: [String],
        track: MediaTrackSpec? = nil,
        maxBadges: Int = 5
    ) -> [MediaBadge] {
        guard maxBadges != 0 else { return [] }
        let joinedSources = sources.filter { !$0.isEmpty }.joined(separator: " ")
        let normSrc = Self.normalize(joinedSources)
        var matched: Set<String> = normSrc.isEmpty ? [] : matchBaseRules(normSrc)

        if let track = track {
            let normTrack = Self.normalize(track.toSyntheticTokens())
            if !normTrack.isEmpty {
                let trackMatched = matchBaseRules(normTrack)
                if !trackMatched.isEmpty {
                    let hasTrackRes = hasGroup(trackMatched, group: "resolution")
                    let hasTrackCh = hasGroup(trackMatched, group: "audio_channels")
                    let hasTrackVid = hasGroup(trackMatched, group: "video_codec")
                    let hasTrackConcreteAud = hasConcreteAudioCodec(trackMatched)
                    let trackAllowsAtmos = trackMatched.contains("aud_atmos")
                        || trackMatched.contains("aud_truehd")
                        || trackMatched.contains("aud_ddp")
                    let hasTrackNonDvDr = hasNonDvDynamicRange(trackMatched)

                    if hasTrackRes || hasTrackCh || hasTrackVid || hasTrackConcreteAud || hasTrackNonDvDr {
                        matched = Set(matched.filter { id in
                            guard let r = ruleById[id] else { return false }
                            if hasTrackRes && r.group == "resolution" { return false }
                            if hasTrackCh && r.group == "audio_channels" { return false }
                            if hasTrackVid && r.group == "video_codec" { return false }
                            if hasTrackConcreteAud && r.group == "audio_codec" {
                                if !(id == "aud_atmos" && trackAllowsAtmos) { return false }
                            }
                            if hasTrackNonDvDr && r.group == "dynamic_range" && id != "dr_dv" {
                                return false
                            }
                            return true
                        })
                    }
                    matched.formUnion(trackMatched)
                    Self.reconcileDynamicRangeHierarchy(&matched)
                }
            }
        }

        let finalized = finalizeBadges(matched)
        return capBadges(finalized, maxBadges: maxBadges)
    }

    // MARK: - Static Public API

    public static func extract(from text: String, maxBadges: Int = 5) -> [MediaBadge] {
        shared.extractBadges(from: text, maxBadges: maxBadges)
    }

    public static func fuse(
        sources: [String],
        track: MediaTrackSpec? = nil,
        maxBadges: Int = 5
    ) -> [MediaBadge] {
        shared.fuseBadges(sources: sources, track: track, maxBadges: maxBadges)
    }

    /// Extracts supplemental edition & high-frame-rate badges (`IMAX`, `60fps`/`120fps`,
    /// `导演剪辑`, `加长版`) not represented in the base `badge-rules.json` taxonomy.
    public static func extractSupplementalBadges(
        from text: String,
        track: MediaTrackSpec? = nil
    ) -> [MediaBadge] {
        let norm = normalize(text)
        let range = NSRange(location: 0, length: norm.utf16.count)
        var out: [MediaBadge] = []

        if !norm.isEmpty && imaxRegex.firstMatch(in: norm, range: range) != nil {
            out.append(
                MediaBadge(
                    id: "ed_imax",
                    group: "edition",
                    label: "IMAX",
                    priority: 260,
                    style: .editionGold
                )
            )
        }

        if let fps = track?.fps, fps >= 110 {
            out.append(
                MediaBadge(
                    id: "fps_120",
                    group: "frame_rate",
                    label: "120fps",
                    priority: 270,
                    style: .editionGold
                )
            )
        } else if let fps = track?.fps, fps >= 55 {
            out.append(
                MediaBadge(
                    id: "fps_60",
                    group: "frame_rate",
                    label: "60fps",
                    priority: 275,
                    style: .editionGold
                )
            )
        } else if !norm.isEmpty && fps120Regex.firstMatch(in: norm, range: range) != nil {
            out.append(
                MediaBadge(
                    id: "fps_120",
                    group: "frame_rate",
                    label: "120fps",
                    priority: 270,
                    style: .editionGold
                )
            )
        } else if !norm.isEmpty && fps60Regex.firstMatch(in: norm, range: range) != nil {
            out.append(
                MediaBadge(
                    id: "fps_60",
                    group: "frame_rate",
                    label: "60fps",
                    priority: 275,
                    style: .editionGold
                )
            )
        }

        if !norm.isEmpty && directorsCutRegex.firstMatch(in: norm, range: range) != nil {
            out.append(
                MediaBadge(
                    id: "ed_directors_cut",
                    group: "edition",
                    label: "导演剪辑",
                    priority: 280,
                    style: .editionGold
                )
            )
        }

        if !norm.isEmpty && extendedCutRegex.firstMatch(in: norm, range: range) != nil {
            out.append(
                MediaBadge(
                    id: "ed_extended",
                    group: "edition",
                    label: "加长版",
                    priority: 285,
                    style: .editionGold
                )
            )
        }

        return out
    }

    public static func extractDoubanScore(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let m = doubanScoreRegex.firstMatch(in: trimmed, range: range),
              let r = Range(m.range(at: 1), in: trimmed),
              let v = Double(trimmed[r]),
              v >= 2.0 && v <= 10.0
        else {
            return nil
        }
        return v
    }

    public static func extractRtScore(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let m = rtScoreRegex.firstMatch(in: trimmed, range: range) else {
            return nil
        }
        let captured: String
        if m.range(at: 1).location != NSNotFound, let r = Range(m.range(at: 1), in: trimmed) {
            captured = String(trimmed[r])
        } else if m.range(at: 2).location != NSNotFound, let r = Range(m.range(at: 2), in: trimmed) {
            captured = String(trimmed[r])
        } else {
            return nil
        }
        guard let pct = Int(captured), pct >= 1 && pct <= 100 else {
            return nil
        }
        return pct
    }

    /// Combines title, remarks, line name, sample episode names/originalFileNames,
    /// plus supplemental edition/FPS badges (`IMAX`, `60fps`/`120fps`, `导演剪辑`, `加长版`).
    public static func videoBadges(
        for video: CmsVideo,
        line: CmsLine? = nil,
        maxBadges: Int = 5
    ) -> [MediaBadge] {
        guard maxBadges != 0 else { return [] }
        var sources: [String] = []
        if !video.title.isEmpty { sources.append(video.title) }
        if !video.remarks.isEmpty { sources.append(video.remarks) }
        let targetLine = line ?? video.lines.first
        if let activeLine = targetLine {
            if !activeLine.name.isEmpty {
                sources.append(activeLine.name)
            }
            for ep in activeLine.episodes.prefix(3) {
                if !ep.name.isEmpty { sources.append(ep.name) }
                if !ep.originalFileName.isEmpty && ep.originalFileName != ep.name {
                    sources.append(ep.originalFileName)
                }
            }
        }
        let combined = sources.joined(separator: " ")
        var merged = shared.extractBadges(from: combined, maxBadges: Int.max)
        let supplemental = extractSupplementalBadges(from: combined)
        var seen = Set(merged.map(\.id))
        for badge in supplemental where seen.insert(badge.id).inserted {
            merged.append(badge)
        }
        merged.sort { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.id < rhs.id
        }
        return shared.capBadges(merged, maxBadges: maxBadges)
    }

    public static func formatDotJoined(_ badges: [MediaBadge], maxBadges: Int = 4) -> String {
        guard !badges.isEmpty, maxBadges != 0 else { return "" }
        let sliced = maxBadges > 0 && maxBadges < badges.count ? Array(badges.prefix(maxBadges)) : badges
        return sliced.map(\.label).joined(separator: " · ")
    }

    // MARK: - Internal Engine Helpers

    private func capBadges(_ badges: [MediaBadge], maxBadges: Int) -> [MediaBadge] {
        if maxBadges == 0 { return [] }
        if maxBadges > 0 && badges.count > maxBadges {
            return Array(badges.prefix(maxBadges))
        }
        return badges
    }

    private func readCache(for key: String) -> [MediaBadge]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let value = cacheValues[key] else { return nil }
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
            cacheOrder.append(key)
        }
        return value
    }

    private func writeCache(_ value: [MediaBadge], for key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cacheValues[key] != nil {
            if let idx = cacheOrder.firstIndex(of: key) {
                cacheOrder.remove(at: idx)
            }
        } else if cacheOrder.count >= Self.lruCacheCapacity, let evicted = cacheOrder.first {
            cacheOrder.removeFirst()
            cacheValues.removeValue(forKey: evicted)
        }
        cacheOrder.append(key)
        cacheValues[key] = value
    }

    private func matchBaseRules(_ norm: String) -> Set<String> {
        let lower = norm.lowercased()
        let range = NSRange(location: 0, length: norm.utf16.count)
        var matched = Set<String>()
        for rule in rules {
            if rule.couldMatch(lower: lower)
                && rule.regex.firstMatch(in: norm, range: range) != nil
            {
                matched.insert(rule.id)
            }
        }
        return matched
    }

    private func finalizeBadges(_ matchedInput: Set<String>) -> [MediaBadge] {
        guard !matchedInput.isEmpty else { return [] }
        var matched = matchedInput
        var out: [MediaBadge] = []

        for combo in comboRules {
            var allPresent = true
            for req in combo.requires {
                if !matched.contains(req) {
                    allPresent = false
                    break
                }
            }
            if allPresent {
                for cons in combo.consumes {
                    matched.remove(cons)
                }
                out.append(combo.badge)
            }
        }

        for id in matched {
            if let r = ruleById[id] {
                out.append(r.badge)
            }
        }

        out.sort { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.id < rhs.id
        }
        return out
    }

    private func hasGroup(_ ids: Set<String>, group: String) -> Bool {
        for id in ids {
            if let r = ruleById[id], r.group == group {
                return true
            }
        }
        return false
    }

    private func hasConcreteAudioCodec(_ ids: Set<String>) -> Bool {
        for id in ids {
            if id == "aud_atmos" { continue }
            if let r = ruleById[id], r.group == "audio_codec" {
                return true
            }
        }
        return false
    }

    private func hasNonDvDynamicRange(_ ids: Set<String>) -> Bool {
        for id in ids {
            if id == "dr_dv" { continue }
            if let r = ruleById[id], r.group == "dynamic_range" {
                return true
            }
        }
        return false
    }

    private static func reconcileDynamicRangeHierarchy(_ matched: inout Set<String>) {
        if matched.contains("dr_hdr10plus") {
            matched.remove("dr_hdr10")
            matched.remove("dr_hdr")
        } else if matched.contains("dr_hdr10") || matched.contains("dr_hlg") {
            matched.remove("dr_hdr")
        }
    }

    // MARK: - Compiled-in Standard Rules (1:1 with shared/ui-spec/badge-rules.json)

    private static let standardRuleHints: [String: [String]] = [
        "res_8k": ["8k", "4320", "fuhd"],
        "res_4k": ["4k", "2160", "uhd", "3840", "4096", "ultra"],
        "res_2k": ["2k", "1440", "qhd", "2560"],
        "res_1080p": ["1080", "fhd", "1920", "full"],
        "res_720p": ["720", "1280"],
        "res_sd": ["480", "576", "sd", "标清"],
        "dr_dv": ["dv", "dovi", "dolby", "dav1", "杜比"],
        "dr_hdr10plus": ["hdr10"],
        "dr_hdr10": ["hdr", "2084"],
        "dr_hlg": ["hlg", "b67"],
        "dr_hdr": ["hdr", "2020", "臻彩"],
        "src_remux": ["remux"],
        "src_bluray": ["blu", "bd", "brrip", "原盘"],
        "src_webdl": ["web"],
        "src_webrip": ["web"],
        "src_hdtv": ["hdtv", "pdtv", "dsr"],
        "aud_atmos": ["atmos", "joc", "ec+3", "全景声"],
        "aud_dtsx": ["dts"],
        "aud_truehd": ["true", "mlp"],
        "aud_dtshd_ma": ["dts"],
        "aud_dtshd": ["dts"],
        "aud_dts": ["dts"],
        "aud_ddp": ["dd+", "ddp", "ac", "ec", "dolby"],
        "aud_dd": ["dd", "ac", "dolby"],
        "aud_lpcm": ["pcm"],
        "aud_flac": ["flac"],
        "aud_opus": ["opus"],
        "aud_aac": ["aac", "mp4a"],
        "ch_7_1": ["7.1", "8"],
        "ch_5_1": ["5.1", "6"],
        "ch_2_0": ["2.0", "2", "stereo", "立体声", "双声道"],
        "vid_av1": ["av1", "av01", "dav1"],
        "vid_hevc": ["hevc", "265", "hev1", "hvc1"],
        "vid_vp9": ["vp9", "vp09"],
        "vid_avc": ["avc", "264"],
        "plt_nf": ["nf", "netflix", "nflx"],
        "plt_amzn": ["amzn", "amazon", "prime"],
        "plt_atvp": ["atvp", "aptv", "apple"],
        "plt_dsnp": ["dsnp", "dsny", "disney"],
        "plt_max": ["max"],
        "plt_hulu": ["hulu"],
        "plt_pcok": ["pcok", "peacock"],
        "plt_pmtp": ["pmtp", "pamp", "paramount"],
        "plt_bili": ["bili", "global", "b站"],
        "plt_cr": ["cr"],
    ]

    private struct BuiltinRuleDef {
        let id: String
        let group: String
        let label: String
        let pattern: String
        let priority: Int
        let style: MediaBadgeStyle
    }

    private static let builtinRuleDefs: [BuiltinRuleDef] = [
        BuiltinRuleDef(
            id: "res_8k",
            group: "resolution",
            label: "8K",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:2160[pi]|4k|uhd|ultra[ ._-]?hd|1440[pi]|2k|qhd|wqhd|1080[pi]|fhd|full[ ._-]?hd|720[pi]|hd720|(?:480|576)[pi]|(?:3840|4096|2560|1920|1280)[ ]*[x×][ ]*[0-9]{3,4}[pi]?|(?:720|640)[ ]*[x×][ ]*(?:480|576)[pi]?)(?![a-z0-9]))(?!.*(?:(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|[^a-z0-9])1080[ ]*(?:高码|蓝光|超清)|标清))(?!(?:^|.*[^a-z0-9/])sd(?![a-z0-9/])(?![ ._-]?cards?(?![a-z0-9])))(?:^|.*[^a-z0-9])(?:4320[pi]|8k|fuhd|7680[ ]*[x×][ ]*4320[pi]?)(?![a-z0-9])"#,
            priority: 100,
            style: .uhdGold
        ),
        BuiltinRuleDef(
            id: "res_4k",
            group: "resolution",
            label: "4K",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:1080[pi]|fhd|full[ ._-]?hd|720[pi]|hd720|(?:480|576)[pi]|(?:1920|1280)[ ]*[x×][ ]*[0-9]{3,4}[pi]?|(?:720|640)[ ]*[x×][ ]*(?:480|576)[pi]?)(?![a-z0-9]))(?!.*(?:(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|[^a-z0-9])1080[ ]*(?:高码|蓝光|超清)|标清))(?!(?:^|.*[^a-z0-9/])sd(?![a-z0-9/])(?![ ._-]?cards?(?![a-z0-9])))(?:^|.*[^a-z0-9])(?:2160[pi]|4k|uhd|ultra[ ._-]?hd|(?:3840|4096)[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9])"#,
            priority: 110,
            style: .uhdGold
        ),
        BuiltinRuleDef(
            id: "res_2k",
            group: "resolution",
            label: "2K",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:2160[pi]|4k|uhd|ultra[ ._-]?hd|1080[pi]|fhd|full[ ._-]?hd|720[pi]|hd720|(?:480|576)[pi]|(?:3840|4096|1920|1280)[ ]*[x×][ ]*[0-9]{3,4}[pi]?|(?:720|640)[ ]*[x×][ ]*(?:480|576)[pi]?)(?![a-z0-9]))(?!.*(?:(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|[^a-z0-9])1080[ ]*(?:高码|蓝光|超清)|标清))(?!(?:^|.*[^a-z0-9/])sd(?![a-z0-9/])(?![ ._-]?cards?(?![a-z0-9])))(?:^|.*[^a-z0-9])(?:1440[pi]|2k|qhd|wqhd|2560[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9])"#,
            priority: 120,
            style: .hdCyan
        ),
        BuiltinRuleDef(
            id: "res_1080p",
            group: "resolution",
            label: "1080p",
            pattern: #"^(?:(?:^|.*[^a-z0-9])(?:1080[pi]|fhd|full[ ._-]?hd|1920[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9])|.*(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|.*[^a-z0-9])1080[ ]*(?:高码|蓝光|超清))"#,
            priority: 130,
            style: .hdCyan
        ),
        BuiltinRuleDef(
            id: "res_720p",
            group: "resolution",
            label: "720p",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:1080[pi]|fhd|full[ ._-]?hd|1920[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9]))(?!.*(?:(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|[^a-z0-9])1080[ ]*(?:高码|蓝光|超清)))(?:^|.*[^a-z0-9])(?:720[pi]|hd720|1280[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9])"#,
            priority: 140,
            style: .sdNeutral
        ),
        BuiltinRuleDef(
            id: "res_sd",
            group: "resolution",
            label: "SD",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:1080[pi]|fhd|full[ ._-]?hd|1920[ ]*[x×][ ]*[0-9]{3,4}[pi]?|720[pi]|hd720|1280[ ]*[x×][ ]*[0-9]{3,4}[pi]?)(?![a-z0-9]))(?!.*(?:(?:蓝光|超清|高清|极速|高码)[ ]*1080(?![a-z0-9])|(?:^|[^a-z0-9])1080[ ]*(?:高码|蓝光|超清)))(?:(?:^|.*[^a-z0-9])(?:(?:480|576)[pi]|(?:720|640)[ ]*[x×][ ]*(?:480|576)[pi]?)(?![a-z0-9])|.*标清|(?:^|.*[^a-z0-9/])sd(?![a-z0-9/])(?![ ._-]?cards?(?![a-z0-9])))"#,
            priority: 150,
            style: .sdNeutral
        ),
        BuiltinRuleDef(
            id: "dr_dv",
            group: "dynamic_range",
            label: "DV",
            pattern: #"^(?:(?:^|.*[^a-z0-9])(?:dv|dovi|dolby[ ._-]?vision|(?:dvh[e1]|dav1)(?:\.[0-9]{2}(?:\.[0-9]{2})?)?)(?![a-z0-9])|.*杜比视界)"#,
            priority: 210,
            style: .visionPurple
        ),
        BuiltinRuleDef(
            id: "dr_hdr10plus",
            group: "dynamic_range",
            label: "HDR10+",
            pattern: #"^(?:^|.*[^a-z0-9])(?:hdr10\+(?![0-9])|hdr10[ ._-]?plus(?![a-z0-9]))"#,
            priority: 220,
            style: .visionPurple
        ),
        BuiltinRuleDef(
            id: "dr_hdr10",
            group: "dynamic_range",
            label: "HDR10",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:hdr10\+(?![0-9])|hdr10[ ._-]?plus(?![a-z0-9])))(?:^|.*[^a-z0-9])(?:hdr10(?![a-z0-9+])(?![ ._-]?bits?(?![a-z0-9]))|hdr[ ._-]10(?![a-z0-9+])(?![ ._-]?bits?(?![a-z0-9]))|smpte[ ._-]?2084(?![a-z0-9]))"#,
            priority: 230,
            style: .hdrBlue
        ),
        BuiltinRuleDef(
            id: "dr_hlg",
            group: "dynamic_range",
            label: "HLG",
            pattern: #"^(?:^|.*[^a-z0-9])(?:hlg|arib[ ._-]?std[ ._-]?b67)(?![a-z0-9])"#,
            priority: 240,
            style: .hdrBlue
        ),
        BuiltinRuleDef(
            id: "dr_hdr",
            group: "dynamic_range",
            label: "HDR",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:hdr10\+(?![0-9])|hdr10[ ._-]?plus(?![a-z0-9])|hdr10(?![a-z0-9+])(?![ ._-]?bits?(?![a-z0-9]))|hdr[ ._-]10(?![a-z0-9+])(?![ ._-]?bits?(?![a-z0-9]))|smpte[ ._-]?2084(?![a-z0-9])|hlg(?![a-z0-9])|arib[ ._-]?std[ ._-]?b67(?![a-z0-9])|(?:non|no)[ ._-]?hdr(?![a-z0-9])))(?:(?:^|.*[^a-z0-9])(?:hdr(?:[ ._-]?vivid)?(?![a-z0-9])|hdr10[ ._-]?bits?(?![a-z0-9]))|(?=(?:^|.*[^a-z0-9])bt\.?2020(?![a-z0-9]))(?=(?:^|.*[^a-z0-9])pq(?![a-z0-9])).*|.*臻彩)"#,
            priority: 250,
            style: .hdrBlue
        ),
        BuiltinRuleDef(
            id: "src_remux",
            group: "source_quality",
            label: "REMUX",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:bd|uhd)[ ._-]?)?remux(?![a-z0-9])"#,
            priority: 310,
            style: .discEmerald
        ),
        BuiltinRuleDef(
            id: "src_bluray",
            group: "source_quality",
            label: "BluRay",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:(?:bd|uhd)[ ._-]?)?remux(?![a-z0-9]))(?:(?:^|.*[^a-z0-9])(?:(?:blu[ ._-]?ray|bdrip|brrip|bdmv|bdiso|uhdbd|bd(?:25|50|66|100))(?![a-z0-9])|bd(?![a-z0-9])(?!://))|.*(?:蓝光原盘|原盘))"#,
            priority: 320,
            style: .discEmerald
        ),
        BuiltinRuleDef(
            id: "src_webdl",
            group: "source_quality",
            label: "WEB-DL",
            pattern: #"^(?:^|.*[^a-z0-9])web[ ._-]?dl(?![a-z0-9])"#,
            priority: 330,
            style: .streamTeal
        ),
        BuiltinRuleDef(
            id: "src_webrip",
            group: "source_quality",
            label: "WEBRip",
            pattern: #"^(?!(?:^|.*[^a-z0-9])web[ ._-]?dl(?![a-z0-9]))(?:^|.*[^a-z0-9])web[ ._-]?rip(?![a-z0-9])"#,
            priority: 340,
            style: .streamTeal
        ),
        BuiltinRuleDef(
            id: "src_hdtv",
            group: "source_quality",
            label: "HDTV",
            pattern: #"^(?:^|.*[^a-z0-9])(?:hdtv(?:rip)?|pdtv|dsr)(?![a-z0-9])"#,
            priority: 350,
            style: .streamTeal
        ),
        BuiltinRuleDef(
            id: "aud_atmos",
            group: "audio_codec",
            label: "ATMOS",
            pattern: #"^(?:(?:^|.*[^a-z0-9])(?:atmos(?![a-z0-9])|e[ ._-]?ac[ ._-]?3[ ._-]?joc(?![a-z0-9])|ec\+3(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9]))))|.*(?:杜比)?全景声)"#,
            priority: 410,
            style: .spatialAudio
        ),
        BuiltinRuleDef(
            id: "aud_dtsx",
            group: "audio_codec",
            label: "DTS:X",
            pattern: #"^(?:^|.*[^a-z0-9])dts[ ._:+-]?x(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 420,
            style: .spatialAudio
        ),
        BuiltinRuleDef(
            id: "aud_truehd",
            group: "audio_codec",
            label: "TrueHD",
            pattern: #"^(?:^|.*[^a-z0-9])(?:true[ ._-]?hd|mlp)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 430,
            style: .spatialAudio
        ),
        BuiltinRuleDef(
            id: "aud_dtshd_ma",
            group: "audio_codec",
            label: "DTS-HD MA",
            pattern: #"^(?!(?:^|.*[^a-z0-9])dts[ ._:+-]?x(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9]))))(?:^|.*[^a-z0-9])(?:dts[ ._-]?hd[ ._-]?ma|dts[ ._-]?ma|dts[ ._-]?xll)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 440,
            style: .spatialAudio
        ),
        BuiltinRuleDef(
            id: "aud_dtshd",
            group: "audio_codec",
            label: "DTS-HD",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:dts[ ._:+-]?x|dts[ ._-]?hd[ ._-]?ma|dts[ ._-]?ma|dts[ ._-]?xll)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9]))))(?:^|.*[^a-z0-9])(?:dts[ ._-]?hd(?:[ ._-]?(?:hr|hra))?|dts[ ._-]?(?:hr|hra))(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 450,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_dts",
            group: "audio_codec",
            label: "DTS",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:dts[ ._:+-]?x|dts[ ._-]?hd(?:[ ._-]?(?:ma|hr|hra))?|dts[ ._-]?(?:ma|xll|hr|hra))(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9]))))(?:^|.*[^a-z0-9])dts(?:[ ._-]?es)?(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 460,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_ddp",
            group: "audio_codec",
            label: "DD+",
            pattern: #"^(?:^|.*[^a-z0-9])(?:dd\+|(?:ddp|e[ ._-]?ac[ ._-]?3|ec[ ._-]?3|ec\+3|dolby[ ._-]?digital[ ._-]?plus)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9]))))"#,
            priority: 470,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_dd",
            group: "audio_codec",
            label: "DD",
            pattern: #"^(?!(?:^|.*[^a-z0-9])(?:dd\+|(?:ddp|e[ ._-]?ac[ ._-]?3|ec[ ._-]?3|ec\+3|dolby[ ._-]?digital[ ._-]?plus)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))))(?:(?:^|.*[^a-z0-9])(?:ac[ ._-]?3|dolby[ ._-]?(?:digital|audio))(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))|(?:^|.*[^a-z0-9])dd[ ._-]?[125678]\.[01](?![0-9])|(?:^|.*[^a-z0-9/])dd(?![a-z0-9+/]))"#,
            priority: 480,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_lpcm",
            group: "audio_codec",
            label: "LPCM",
            pattern: #"^(?:^|.*[^a-z0-9])(?:lpcm|pcm)(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 485,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_flac",
            group: "audio_codec",
            label: "FLAC",
            pattern: #"^(?:^|.*[^a-z0-9])flac(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 490,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_opus",
            group: "audio_codec",
            label: "OPUS",
            pattern: #"^(?:^|.*[^a-z0-9])opus(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))"#,
            priority: 492,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "aud_aac",
            group: "audio_codec",
            label: "AAC",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:he[ ._-]?)?aac(?:[ ._-]?lc)?(?:(?![a-z0-9])|(?=[125678]\.[01](?![0-9])))|mp4a(?:\.40\.[0-9]+)?(?![a-z0-9]))"#,
            priority: 495,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "ch_7_1",
            group: "audio_channels",
            label: "7.1",
            pattern: #"^(?:(?:^|.*[^a-z0-9.]|.*(?:[a-z]|(?:19|20)[0-9]{2}|e?ac[ ._-]?3|ec[ ._+-]?3|[hx][ ._-]?26[45]|av0?1|vp0?9)\.|.*(?:ddp|dd|aac|dts|truehd|flac|lpcm|pcm|opus))7\.1(?:\.[24])?(?:[ ]?ch(?:annels?)?)?(?![a-z0-9])(?![ ]*(?:gb|mb|kb|tb|gib|mib|fps|hz|khz|mhz)(?![a-z0-9]))|(?:^|.*[^a-z0-9])8[ ]*ch(?:annels?)?(?![a-z0-9]))"#,
            priority: 510,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "ch_5_1",
            group: "audio_channels",
            label: "5.1",
            pattern: #"^(?!(?:^|.*[^a-z0-9.]|.*(?:[a-z]|(?:19|20)[0-9]{2}|e?ac[ ._-]?3|ec[ ._+-]?3|[hx][ ._-]?26[45]|av0?1|vp0?9)\.|.*(?:ddp|dd|aac|dts|truehd|flac|lpcm|pcm|opus))7\.1(?:\.[24])?(?:[ ]?ch(?:annels?)?)?(?![a-z0-9])(?![ ]*(?:gb|mb|kb|tb|gib|mib|fps|hz|khz|mhz)(?![a-z0-9])))(?!(?:^|.*[^a-z0-9])8[ ]*ch(?:annels?)?(?![a-z0-9]))(?:(?:^|.*[^a-z0-9.]|.*(?:[a-z]|(?:19|20)[0-9]{2}|e?ac[ ._-]?3|ec[ ._+-]?3|[hx][ ._-]?26[45]|av0?1|vp0?9)\.|.*(?:ddp|dd|aac|dts|truehd|flac|lpcm|pcm|opus))5\.1(?:\.[24])?(?:[ ]?ch(?:annels?)?)?(?![a-z0-9])(?![ ]*(?:gb|mb|kb|tb|gib|mib|fps|hz|khz|mhz)(?![a-z0-9]))|(?:^|.*[^a-z0-9])6[ ]*ch(?:annels?)?(?![a-z0-9]))"#,
            priority: 520,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "ch_2_0",
            group: "audio_channels",
            label: "2.0",
            pattern: #"^(?!(?:^|.*[^a-z0-9.]|.*(?:[a-z]|(?:19|20)[0-9]{2}|e?ac[ ._-]?3|ec[ ._+-]?3|[hx][ ._-]?26[45]|av0?1|vp0?9)\.|.*(?:ddp|dd|aac|dts|truehd|flac|lpcm|pcm|opus))[57]\.1(?:\.[24])?(?:[ ]?ch(?:annels?)?)?(?![a-z0-9])(?![ ]*(?:gb|mb|kb|tb|gib|mib|fps|hz|khz|mhz)(?![a-z0-9])))(?!(?:^|.*[^a-z0-9])[68][ ]*ch(?:annels?)?(?![a-z0-9]))(?:(?:^|.*[^a-z0-9.]|.*(?:[a-z]|(?:19|20)[0-9]{2}|e?ac[ ._-]?3|ec[ ._+-]?3|[hx][ ._-]?26[45]|av0?1|vp0?9)\.|.*(?:ddp|dd|aac|dts|truehd|flac|lpcm|pcm|opus))2\.0(?:[ ]?ch(?:annels?)?)?(?![a-z0-9])(?![ ]*(?:gb|mb|kb|tb|gib|mib|fps|hz|khz|mhz)(?![a-z0-9]))|(?:^|.*[^a-z0-9])(?:2[ ]*ch(?:annels?)?|stereo)(?![a-z0-9])|.*(?:立体声|双声道))"#,
            priority: 530,
            style: .standardAudio
        ),
        BuiltinRuleDef(
            id: "vid_av1",
            group: "video_codec",
            label: "AV1",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:svt[ ._-]?)?av1|(?:av01|dav1)(?:\.[0-9a-z.]+)?)(?![a-z0-9])"#,
            priority: 610,
            style: .codecSlate
        ),
        BuiltinRuleDef(
            id: "vid_hevc",
            group: "video_codec",
            label: "HEVC",
            pattern: #"^(?:^|.*[^a-z0-9])(?:hevc|[hx][ ._-]?265|h(?:ev|vc)1(?:\.[0-9a-z.]+)?)(?![a-z0-9])"#,
            priority: 620,
            style: .codecSlate
        ),
        BuiltinRuleDef(
            id: "vid_vp9",
            group: "video_codec",
            label: "VP9",
            pattern: #"^(?:^|.*[^a-z0-9])(?:vp9|vp09(?:\.[0-9a-z.]+)?)(?![a-z0-9])"#,
            priority: 630,
            style: .codecSlate
        ),
        BuiltinRuleDef(
            id: "vid_avc",
            group: "video_codec",
            label: "AVC",
            pattern: #"^(?:^|.*[^a-z0-9])(?:avc|[hx][ ._-]?264|avc1(?:\.[0-9a-z]+)?)(?![a-z0-9])"#,
            priority: 640,
            style: .codecSlate
        ),
        BuiltinRuleDef(
            id: "plt_nf",
            group: "release_platform",
            label: "NF",
            pattern: #"^(?:^|.*[^a-z0-9])(?:netflix|nflx|nf)(?![a-z0-9])"#,
            priority: 710,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_amzn",
            group: "release_platform",
            label: "AMZN",
            pattern: #"^(?:^|.*[^a-z0-9])(?:amzn|amazon|prime[ ._-]?video)(?![a-z0-9])"#,
            priority: 715,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_atvp",
            group: "release_platform",
            label: "ATVP",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:atvp|aptv)(?![a-z0-9])|apple[ ._-]?tv\+(?![a-z0-9])|apple[ ._-]?tv(?![a-z0-9+]))"#,
            priority: 720,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_dsnp",
            group: "release_platform",
            label: "DSNP",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:dsnp|dsny)(?![a-z0-9])|disney\+(?![a-z0-9])|disney[ ._-]?plus(?![a-z0-9]))"#,
            priority: 725,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_max",
            group: "release_platform",
            label: "MAX",
            pattern: #"^(?:^|.*[^a-z0-9])(?:hmax(?![a-z0-9])|hbo[ ._-]?max(?![a-z0-9])|max(?=[ ._-]+(?:2160[pi]|1080[pi]|720[pi]|4k|web[ ._-]?(?:dl|rip))(?![a-z0-9])))"#,
            priority: 730,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_hulu",
            group: "release_platform",
            label: "HULU",
            pattern: #"^(?:^|.*[^a-z0-9])hulu(?![a-z0-9])"#,
            priority: 735,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_pcok",
            group: "release_platform",
            label: "PCOK",
            pattern: #"^(?:^|.*[^a-z0-9])(?:pcok|peacock)(?![a-z0-9])"#,
            priority: 740,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_pmtp",
            group: "release_platform",
            label: "PMTP",
            pattern: #"^(?:^|.*[^a-z0-9])(?:(?:pmtp|pamp)(?![a-z0-9])|paramount\+(?![a-z0-9])|paramount[ ._-]?plus(?![a-z0-9]))"#,
            priority: 745,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_bili",
            group: "release_platform",
            label: "BILI",
            pattern: #"^(?:(?:^|.*[^a-z0-9])(?:bili(?:bili)?|b[ ._-]?global)(?![a-z0-9])|(?:^|.*[^a-z0-9])b站(?!点))"#,
            priority: 750,
            style: .platformTag
        ),
        BuiltinRuleDef(
            id: "plt_cr",
            group: "release_platform",
            label: "CR",
            pattern: #"^(?:(?:^|.*[^a-z0-9])crunchyroll(?![a-z0-9])|.*\[cr\]|(?:^|.*[^a-z0-9])cr(?=[ ._-]+(?:1080[pi]|720[pi]|web[ ._-]?(?:dl|rip))(?![a-z0-9])))"#,
            priority: 755,
            style: .platformTag
        ),
    ]

    private static let standardRulePatterns: [String: String] = {
        var map: [String: String] = [:]
        map.reserveCapacity(builtinRuleDefs.count)
        for def in builtinRuleDefs {
            map[def.id] = def.pattern
        }
        return map
    }()

    private static func buildBuiltinDefault() -> MediaBadges {
        let compiledRules: [CompiledBadgeRule] = builtinRuleDefs.compactMap { def in
            CompiledBadgeRule(
                id: def.id,
                group: def.group,
                label: def.label,
                pattern: def.pattern,
                priority: def.priority,
                style: def.style,
                hints: standardRuleHints[def.id]
            )
        }
        let compiledCombos: [CompiledComboRule] = [
            CompiledComboRule(
                id: "combo_dv_atmos",
                group: "dynamic_range",
                label: "DV · ATMOS",
                requires: ["dr_dv", "aud_atmos"],
                consumes: ["dr_dv", "aud_atmos"],
                priority: 205,
                style: .premiumCombo
            ),
            CompiledComboRule(
                id: "combo_dv_truehd",
                group: "dynamic_range",
                label: "DV · TrueHD",
                requires: ["dr_dv", "aud_truehd"],
                consumes: ["dr_dv", "aud_truehd"],
                priority: 206,
                style: .premiumCombo
            ),
            CompiledComboRule(
                id: "combo_dv_ddp",
                group: "dynamic_range",
                label: "DV · DD+",
                requires: ["dr_dv", "aud_ddp"],
                consumes: ["dr_dv", "aud_ddp"],
                priority: 207,
                style: .premiumCombo
            ),
        ]
        return MediaBadges(rules: compiledRules, comboRules: compiledCombos)
    }
}
