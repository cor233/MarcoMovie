// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Structured result produced by `CanonicalTitleCleaner.parse(_:year:)`, preserving explicit
/// season/part qualifiers while stripping noisy release, quality, codec, progress, and post-year
/// metadata from raw CMS / netdisk titles.
public struct CanonicalTitleResult: Equatable, Hashable, Sendable {
    public let rawTitle: String
    public let cleanedTitle: String
    public let coreTitle: String
    public let extractedYear: String?
    public let explicitSeasonOrPart: String?
    public let lookupCandidates: [String]

    public init(
        rawTitle: String,
        cleanedTitle: String,
        coreTitle: String,
        extractedYear: String?,
        explicitSeasonOrPart: String?,
        lookupCandidates: [String]
    ) {
        self.rawTitle = rawTitle
        self.cleanedTitle = cleanedTitle
        self.coreTitle = coreTitle
        self.extractedYear = extractedYear
        self.explicitSeasonOrPart = explicitSeasonOrPart
        self.lookupCandidates = lookupCandidates
    }
}

/// Deterministic, iOS 14.0+ / macOS 13+ title canonicalizer shared by WorkAggregationService,
/// EpisodeScraperService, and StylizedTitleLogoService.
public enum CanonicalTitleCleaner {
    // MARK: - Compiled ICU Regular Expressions (iOS 14+ Safe)

    private static let fourDigitYearRe = try! NSRegularExpression(
        pattern: #"(?<!\d)(19\d{2}|20[0-3]\d)(?!\d)"#,
        options: []
    )
    private static let pureYearRe = try! NSRegularExpression(
        pattern: #"^\s*(19\d{2}|20[0-3]\d)\s*(?:年版?|年|版)?\s*$"#,
        options: []
    )
    private static let leadingYearEditionRe = try! NSRegularExpression(
        pattern: #"^\s*(19\d{2}|20[0-3]\d)\s*(?:年版?|版)\s+(.+)$"#,
        options: []
    )
    private static let fileExtensionRe = try! NSRegularExpression(
        pattern: #"\.(?:mkv|mp4|ts|m2ts|avi|rmvb|mov|iso|srt|ass)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let bracketedFileSizeRe = try! NSRegularExpression(
        pattern: #"[（(\[【]\s*\d+(?:\.\d+)?\s*(?:TB|GB|MB|GiB|MiB|G)\s*[)）\]】]"#,
        options: [.caseInsensitive]
    )
    private static let standaloneFileSizeRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])\d+(?:\.\d+)?\s*(?:TB|GB|MB|GiB|MiB)(?![A-Za-z0-9])|(?<![A-Za-z0-9])\d+\.\d+\s*G(?![A-Za-z0-9])|(?:^|\s)\d+\s*G(?=\s|$|[\]】)）])"#,
        options: [.caseInsensitive]
    )
    private static let sceneDotSignalRe = try! NSRegularExpression(
        pattern: #"\.(?:19\d{2}|20[0-3]\d|2160p|1080p|720p|480p|4k|8k|2k|uhd|fhd|web-?dl|webrip|blu-?ray|remux|hevc|x265|x264|h\.?265|h\.?264|av1|hdr10\+?|hdr|hlg|dovi|dv|ddp|atmos|dts|truehd|aac|flac|ac3|10bit|8bit|12bit|s\d{1,2}e\d{1,3}|s\d{1,2}|ep?\d{1,3})(?:\.|$)"#,
        options: [.caseInsensitive]
    )

    // Bracketed year anchor: `Title (2026) ...`, `Title（2026）...`, `Title [2026] ...`, `Title 【2026】 ...`
    private static let bracketedYearAnchorRe = try! NSRegularExpression(
        pattern: #"[（(\[【]\s*(19\d{2}|20[0-3]\d)\s*(?:年版?|年|版)?\s*[)）\]】]"#,
        options: []
    )
    // Standalone year anchor separated by whitespace or delimiter (never mid-word like `回到2026年`)
    private static let standaloneYearAnchorRe = try! NSRegularExpression(
        pattern: #"([\s·\-—–:：/|]+)(19\d{2}|20[0-3]\d)(?:(年版?|年|版))?(?=$|[\s·\-—–:：/|])"#,
        options: []
    )

    // Explicit season/part matchers (ordered for extraction from tails, brackets, and cleaned titles)
    private static let cnSeasonTokenRe = try! NSRegularExpression(
        pattern: #"第\s*[一二三四五六七八九十百零〇两兩\d]+\s*[季部辑]"#,
        options: []
    )
    private static let enSeasonTokenRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:Season\s*0?\d{1,2}|S0?\d{1,2})(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let cnPartTokenRe = try! NSRegularExpression(
        pattern: #"(?:^|(?<=[\s（(\[【·\-—–:：]))((?:上|中|下|前|后|终|最终|完结)篇|(?:上|下)部)(?=$|[\s)）\]】·\-—–:：])"#,
        options: []
    )
    private static let cnPartTailAttachedRe = try! NSRegularExpression(
        pattern: #"(?<=[\u4e00-\u9fff])((?:上|中|下|前|后|终|最终|完结)篇|(?:上|下)部)\s*$"#,
        options: []
    )
    private static let enPartTokenRe = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])Part\s*(?:[1-9]|III|II|IV|I)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )

    // Pure season/part check for bracket inner text
    private static let pureSeasonOrPartInnerRe = try! NSRegularExpression(
        pattern: #"^\s*(?:第\s*[一二三四五六七八九十百零〇两兩\d]+\s*[季部辑]|Season\s*0?\d{1,2}|S0?\d{1,2}|(?:上|中|下|前|后|终|最终|完结)篇|(?:上|中|下|前|后)部|Part\s*(?:[1-9]|III|II|IV|I))\s*$"#,
        options: [.caseInsensitive]
    )

    // Season/part stripping for lookup Stage 2 fallback candidates
    private static let seasonOrPartStripRe = try! NSRegularExpression(
        pattern: #"(?:\s*[（(\[【]\s*(?:第\s*[一二三四五六七八九十百零〇两兩\d]+\s*[季部辑]|Season\s*0?\d{1,2}|S0?\d{1,2}|(?:上|中|下|前|后|终|最终|完结)篇|(?:上|中|下|前|后)部|Part\s*(?:[1-9]|III|II|IV|I))\s*[)）\]】]|\s*(?:[·\-—–:：]\s*)?(?:第\s*[一二三四五六七八九十百零〇两兩\d]+\s*[季部辑]|(?<![A-Za-z0-9])(?:Season\s*0?\d{1,2}|S0?\d{1,2})(?![A-Za-z0-9])|(?:^|(?<=[\s·\-—–:：]))(?:(?:上|中|下|前|后|终|最终|完结)篇|(?:上|下)部)|(?<=[\u4e00-\u9fff])(?:(?:上|中|下|前|后|终|最终|完结)篇|(?:上|下)部)\s*$|(?<![A-Za-z0-9])Part\s*(?:[1-9]|III|II|IV|I)(?![A-Za-z0-9])))\s*$"#,
        options: [.caseInsensitive]
    )

    // Update progress patterns (all forms, with or without `至`)
    private static let progressTokenRe = try! NSRegularExpression(
        pattern: #"(?:超前更新\s*(?:至|到)?\s*\d+\s*[集期话回]?|超前点播\s*(?:更新|至|到)?\s*\d+\s*[集期话回]?|超点\s*(?:更新|至|到)?\s*\d+\s*[集期话回]?|抢先看\s*(?:至|到)?\s*\d+\s*[集期话回]?|首更\s*(?:至|到)?\s*\d+\s*[集期话回]?|连更\s*(?:至|到)?\s*\d+\s*[集期话回]?|加更\s*(?:至|到)?\s*\d+\s*[集期话回]?|更新(?:至|到)?\s*\d+\s*[集期话回]?|更(?:至|到)\s*\d+\s*[集期话回]?|连载(?:至|到)\s*\d+\s*[集期话回]?|更\s*\d+\s*[集期话回]|(?:^|(?<=[\s·\-—–:：/|]))更\s*\d+(?=$|[\s·\-—–:：/|])|全\s*\d+\s*[集期话回]|共\s*\d+\s*[集期话回]|(?<!\d)\d+\s*[集期话回]全|第\s*\d+\s*[-~～至到]\s*\d+\s*[集期话回]|已完结(?!篇)|(?:^|(?<=[\s·\-—–:：/|]))(?:完结(?!篇)|全集)(?=$|[\s·\-—–:：/|])|(?<![A-Za-z0-9])S\d{1,2}E\d{1,3}(?:\s*[-~]\s*E?\d{1,3})?(?![A-Za-z0-9])|(?<![A-Za-z0-9])EP?\d{1,4}(?:\s*[-~]\s*EP?\d{1,4})?(?![A-Za-z0-9]))"#,
        options: [.caseInsensitive]
    )

    // Quality, codec, audio, fps, language, subtitle, netdisk, watermark tokens (longest first, word-boundary safe)
    private static let qualityAndSourceTokenRe = try! NSRegularExpression(
        pattern: #"(?:臻彩\s*MAX(?![A-Za-z0-9])|臻彩视听|臻彩版?|臻享版?|帧绮映画|杜比视界|杜比全景声|杜比音效|杜比|高码率版?|高码版?|(?<!\d)(?:120|60)\s*帧|蓝光原盘|蓝光版?|原盘版?|超清版?|高清版?|未删减版?|无删减版?|导演剪辑版?|加长版|完整版|纯享版|抢先版|枪版|国粤双语|国英双语|中英双字|中英双语|简繁中字|简繁英字|简繁字幕|繁简中字|双语中字|国语中字|粤语中字|中文字幕|双语字幕|国语版?|粤语版?|双语版?|中字|内封(?:字幕)?|内嵌(?:字幕)?|外挂字幕|硬字幕|软字幕|无水印|去水印|夸克网盘|阿里云盘|百度网盘|115网盘|迅雷云盘|(?<![A-Za-z0-9])UC网盘|天翼云盘|移动云盘|网盘资源|(?<![A-Za-z0-9])(?:120\s*fps|60\s*fps|HDR10\+|HDR10|HDR|HLG|DoVi|DV|EDR|SDR|2160p|1080p|720p|480p|4K|8K|2K|UHD|FHD|HD|BD|HQ|REMUX|Blu-?Ray|WEB-?DL|WEBRip|HDTV|HEVC|x265|H\.?265|x264|H\.?264|AV1|(?:12|10|8)\s*bit|DDP\s*7\.1|DDP\s*5\.1|DDP|TrueHD|DTS-HD(?:\s*MA)?|DTS-?X|DTS|Atmos|AAC|FLAC|EAC3|AC3|TC|TS|CAM)(?![A-Za-z0-9])|(?<![A-Za-z0-9.])(?:7\.1|5\.1)(?![A-Za-z0-9.]))"#,
        options: [.caseInsensitive]
    )

    // Genre tokens for post-year truncation verification and trailing whitespace-separated stripping
    private static let genreWordsPattern =
        "(?:爱情|古装|悬疑|喜剧|动作|科幻|奇幻|剧情|犯罪|武侠|仙侠|都市|现代|年代|军旅|谍战|战争|历史|传记|纪录片|动画|动漫|综艺|短剧|惊悚|恐怖|家庭|青春|甜宠|穿越|权谋|宫斗|治愈|职场|冒险|励志|玄幻|言情|伦理|灾难|魔幻|校园|民国|警匪|枪战|歌舞|音乐|运动|美食|真人秀|脱口秀|纪录)"

    private static let trailingGenreTokenRe = try! NSRegularExpression(
        pattern: #"\s+"# + genreWordsPattern + #"\s*$"#,
        options: []
    )
    private static let anyGenreTokenRe = try! NSRegularExpression(
        pattern: #"(?:^|[\s·\-—–:：/|])"# + genreWordsPattern + #"(?=$|[\s·\-—–:：/|])"#,
        options: []
    )

    // Filler words allowed inside a noise bracket ONLY alongside at least one strong noise token
    private static let bracketNoiseFillerRe = try! NSRegularExpression(
        pattern: #"(?:版|画质|音质|特效|字幕|压制|官译|直出|首播|独播|热播|精校|修复|重制|珍藏|收藏|合集|资源|分享|免费|首发|最新|同步|每日|日更|周更|连载|夸克|阿里|百度|迅雷|115|网盘|云盘|双|简|繁|中|英|国|粤|高|超|清|全|更|至|集|期|话|[\s\-_—–:：,，.。!！?？|/\\+·•&]+)"#,
        options: [.caseInsensitive]
    )

    private static let emptyBracketsRe = try! NSRegularExpression(
        pattern: #"(?:\(\s*\)|（\s*）|\[\s*\]|【\s*】)"#,
        options: []
    )
    private static let multiSpaceRe = try! NSRegularExpression(
        pattern: #"\s+"#,
        options: []
    )
    private static let identityStripRe = try! NSRegularExpression(
        pattern: #"[\s\-_—–:：,，.。!！?？'"“”‘’()（）\[\]【】《》<>~/\\|｜·•‧・、;；+]+"#,
        options: []
    )
    private static let subtitleSeparatorRe = try! NSRegularExpression(
        pattern: #"(?:[:：—–]|\s-\s)"#,
        options: []
    )

    private static let englishStopwordSegments: Set<String> = [
        "the", "a", "an", "my", "in", "of", "on", "at", "to", "by", "for",
        "no", "la", "le", "el", "de", "mr", "ms", "mrs", "dr", "st",
    ]
    private static let cnGrammaticalContinuations: Set<Character> = [
        "的", "之", "在", "与", "和", "里", "中", "后", "前", "年",
    ]
    private static let danglingSeparatorChars = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "-–—|｜/\\:：,，·;；+_"))

    // MARK: - Public API

    /// Parses a raw title and optional fallback year into a canonical `CanonicalTitleResult`.
    public static func parse(_ rawTitle: String, year: String? = nil) -> CanonicalTitleResult {
        let fallbackYear = extractFourDigitYear(from: year)
        let normalized = normalizeRawInput(rawTitle)
        guard !normalized.isEmpty else {
            return CanonicalTitleResult(
                rawTitle: rawTitle,
                cleanedTitle: "",
                coreTitle: "",
                extractedYear: fallbackYear,
                explicitSeasonOrPart: nil,
                lookupCandidates: []
            )
        }

        var working = normalized
        var foundYear: String?
        var foundSeasonOrPart: String?

        // 1. Strip trailing video/subtitle file extensions and file sizes.
        working = stripExtensionsAndFileSizes(working)

        // 2. Normalize scene-release dot-delimited filenames (preserving `Mr. Robot`, `Dr. Stone`, etc.)
        //    and underscores.
        working = normalizeSceneDotsAndUnderscores(working)

        // 3. Unwrap fully bracketed title (e.g. `【我推的孩子】`) or strip leading noise brackets
        //    (e.g. `【4K杜比视界高码率原盘】庆余年`, `[2024] 庆余年`).
        working = stripLeadingNoiseBrackets(working, capturedYear: &foundYear)
        working = unwrapSingleOuterTitleBracketsIfWhole(working)

        // 4. Clean truncated / unmatched single-sided orphan brackets (`宝珠 2026]`, `庆余年 (2024`,
        //    `宝珠 [高码率`, `沙丘2】`).
        working = cleanOrphanBrackets(working)
        working = collapseSpaces(working)

        // 5. Handle leading year-edition prefix (`2024版 庆余年`).
        if let m = firstMatch(leadingYearEditionRe, in: working),
           let yStr = captureGroup(m, 1, in: working),
           let rest = captureGroup(m, 2, in: working)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rest.isEmpty
        {
            if foundYear == nil { foundYear = yStr }
            working = rest
        }

        // 6. Year-anchor post-noise truncation (bracketed year first, then standalone year token),
        //    preserving ONLY explicit season/part found in the post-year tail.
        let anchored = applyYearAnchorTruncation(working)
        if let anchorYear = anchored.extractedYear {
            if foundYear == nil { foundYear = anchorYear }
            working = anchored.title
            if let anchorSeason = anchored.preservedSeasonOrPart {
                foundSeasonOrPart = anchorSeason
            }
        }

        // 7. Clean remaining matched brackets whose inner content is noise/year/progress/quality/etc.
        //    (no length cap!), capturing embedded year first and preserving explicit season/part.
        working = cleanMatchedNoiseBrackets(
            working,
            capturedYear: &foundYear,
            capturedSeasonOrPart: &foundSeasonOrPart
        )

        // 8. Strip all-forms update progress, quality/codec/audio/fps/lang/sub/netdisk/watermark tokens,
        //    leading unbracketed quality prefixes, and trailing whitespace-separated genre words.
        working = stripUnbracketedNoiseAndGenres(working)

        // 9. Final trim of empty brackets, dangling separators, orphan brackets, and outer title brackets.
        working = finalizeCleanedTitle(working, fallback: normalized)

        if foundSeasonOrPart == nil {
            foundSeasonOrPart = extractExplicitSeasonOrPart(from: working)
        }

        let effectiveYear = foundYear ?? fallbackYear
        let coreTitle = extractCoreTitle(from: working)
        let lookupCandidates = buildLookupCandidates(
            cleanedTitle: working,
            coreTitle: coreTitle
        )

        return CanonicalTitleResult(
            rawTitle: rawTitle,
            cleanedTitle: working,
            coreTitle: coreTitle,
            extractedYear: effectiveYear,
            explicitSeasonOrPart: foundSeasonOrPart,
            lookupCandidates: lookupCandidates
        )
    }

    /// Returns the pure cleaned display title (preserving explicit season/part qualifiers).
    public static func clean(_ rawTitle: String) -> String {
        parse(rawTitle).cleanedTitle
    }

    /// Extracts a 4-digit release year (`1900...2039`) embedded in `rawTitle`, falling back to `fallbackYear`.
    public static func extractYear(from rawTitle: String, fallbackYear: String? = nil) -> String? {
        parse(rawTitle, year: fallbackYear).extractedYear
    }

    /// Returns progressive, deduplicated lookup candidates ordered from most specific to broadest core title.
    public static func extractLookupCandidates(rawTitle: String, year: String? = nil) -> [String] {
        parse(rawTitle, year: year).lookupCandidates
    }

    /// Normalizes a title into a deterministic comparison key:
    /// Traditional -> Simplified Chinese, full-width ASCII -> half-width, lowercase, stripped punctuation/spaces.
    public static func normalizeIdentityKey(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let simplified = trimmed.applyingTransform(
            StringTransform(rawValue: "Traditional-Simplified"),
            reverse: false
        ) ?? trimmed

        var folded = String.UnicodeScalarView()
        folded.reserveCapacity(simplified.unicodeScalars.count)
        for scalar in simplified.unicodeScalars {
            let v = scalar.value
            if v >= 0xFF01 && v <= 0xFF5E, let mapped = UnicodeScalar(v - 0xFEE0) {
                folded.append(mapped)
            } else if v == 0x3000 || v == 0x00A0 {
                folded.append(" ")
            } else if v == 0x200B || v == 0x200C || v == 0x200D || v == 0x2060 || v == 0xFEFF || v == 0x00AD {
                continue
            } else {
                folded.append(scalar)
            }
        }

        let lower = String(folded).lowercased()
        let stripped = replaceAll(identityStripRe, in: lower, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? lower.trimmingCharacters(in: .whitespacesAndNewlines) : stripped
    }

    // MARK: - Normalization & Cleaning Stages

    private static func normalizeRawInput(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            switch v {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD:
                continue
            case 0x00A0, 0x3000, 0x0009, 0x000A, 0x000D:
                scalars.append(" ")
            case 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
                if let ascii = UnicodeScalar(v - 0xFEE0) {
                    scalars.append(ascii)
                } else {
                    scalars.append(scalar)
                }
            default:
                scalars.append(scalar)
            }
        }
        return collapseSpaces(String(scalars))
    }

    private static func stripExtensionsAndFileSizes(_ text: String) -> String {
        var s = text
        while true {
            let next = replaceAll(fileExtensionRe, in: s, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if next == s || next.isEmpty { break }
            s = next
        }
        let noBracketSize = replaceAll(bracketedFileSizeRe, in: s, with: " ")
        if !collapseSpaces(noBracketSize).isEmpty {
            s = collapseSpaces(noBracketSize)
        }
        let noStandaloneSize = replaceAll(standaloneFileSizeRe, in: s, with: " ")
        if !collapseSpaces(noStandaloneSize).isEmpty {
            s = collapseSpaces(noStandaloneSize)
        }
        return s
    }

    private static func normalizeSceneDotsAndUnderscores(_ text: String) -> String {
        var s = text
        if s.contains("_") {
            let replaced = collapseSpaces(s.replacingOccurrences(of: "_", with: " "))
            if !replaced.isEmpty {
                s = replaced
            }
        }
        guard isSceneDotDelimited(s) else { return s }

        let chars = Array(s)
        var out = ""
        out.reserveCapacity(s.count)
        for i in chars.indices {
            if chars[i] == "." {
                let prev: Character? = i > 0 ? chars[i - 1] : nil
                let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                let next2: Character? = i + 2 < chars.count ? chars[i + 2] : nil
                let next3: Character? = i + 3 < chars.count ? chars[i + 3] : nil

                // Preserve `H.264` / `H.265`
                let isH26x: Bool = {
                    guard let p = prev, (p == "H" || p == "h"),
                          let n1 = next, n1 == "2",
                          let n2 = next2, n2 == "6",
                          let n3 = next3, (n3 == "4" || n3 == "5")
                    else { return false }
                    let prev2: Character? = i >= 2 ? chars[i - 2] : nil
                    return prev2 == nil || !isAsciiAlnum(prev2!)
                }()

                // Preserve single-decimal audio channels like `5.1`, `7.1`, `DDP5.1`, `2.0`
                let isDecimalChannel: Bool = {
                    guard let p = prev, isAsciiDigit(p),
                          let n1 = next, isAsciiDigit(n1)
                    else { return false }
                    let afterIsDigit = next2.map(isAsciiDigit) ?? false
                    let before2IsDigit = i >= 2 && isAsciiDigit(chars[i - 2])
                    return !afterIsDigit && !before2IsDigit
                }()

                if isH26x || isDecimalChannel {
                    out.append(".")
                } else {
                    out.append(" ")
                }
            } else {
                out.append(chars[i])
            }
        }
        let collapsed = collapseSpaces(out)
        return collapsed.isEmpty ? s : collapsed
    }

    private static func isSceneDotDelimited(_ text: String) -> Bool {
        let dotCount = text.filter { $0 == "." }.count
        guard dotCount >= 2 else { return false }
        let spaceCount = text.filter { $0 == " " }.count
        if matches(sceneDotSignalRe, in: text) && dotCount > spaceCount {
            return true
        }
        return false
    }

    // MARK: - Bracket Handling (Matched & Orphan)

    private enum BracketKind: Equatable {
        case paren   // ( ) （ ）
        case square  // [ ] 【 】
    }

    private static func openerKind(_ ch: Character) -> BracketKind? {
        switch ch {
        case "(", "（": return .paren
        case "[", "【": return .square
        default: return nil
        }
    }

    private static func closerKind(_ ch: Character) -> BracketKind? {
        switch ch {
        case ")", "）": return .paren
        case "]", "】": return .square
        default: return nil
        }
    }

    private struct MatchedBracketSpan {
        let startIndex: Int
        let endIndex: Int // inclusive index into `[Character]`
        let innerText: String
    }

    /// Finds top-level matched bracket spans in `text` (supporting half/full-width pairs).
    private static func findTopLevelMatchedBrackets(in text: String) -> [MatchedBracketSpan] {
        let chars = Array(text)
        var stack: [(kind: BracketKind, index: Int)] = []
        var spans: [MatchedBracketSpan] = []

        for i in chars.indices {
            let ch = chars[i]
            if let k = openerKind(ch) {
                stack.append((k, i))
            } else if let k = closerKind(ch) {
                if let top = stack.last, top.kind == k {
                    stack.removeLast()
                    if stack.isEmpty {
                        let inner = (top.index + 1 < i) ? String(chars[(top.index + 1)..<i]) : ""
                        spans.append(MatchedBracketSpan(startIndex: top.index, endIndex: i, innerText: inner))
                    }
                }
            }
        }
        return spans
    }

    /// Unwraps a single pair of outer title brackets (`【...】`, `[...]`, `《...》`) ONLY when the
    /// opening bracket at index 0 matches the closing bracket at the very end of the string.
    private static func unwrapSingleOuterTitleBracketsIfWhole(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count >= 2 {
            let chars = Array(s)
            guard let first = chars.first, let last = chars.last else { break }

            let isBookPair = (first == "《" && last == "》")
            let isSquarePair = (first == "【" && last == "】") || (first == "[" && last == "]")
                || (first == "【" && last == "]") || (first == "[" && last == "】")
            guard isBookPair || isSquarePair else { break }

            // Ensure the opening delimiter at 0 closes at `chars.count - 1`, not earlier (e.g. `[A] [B]`).
            var depth = 0
            var closesBeforeEnd = false
            for idx in chars.indices {
                let c = chars[idx]
                if isBookPair {
                    if c == "《" { depth += 1 }
                    else if c == "》" { depth -= 1 }
                } else {
                    if openerKind(c) == .square { depth += 1 }
                    else if closerKind(c) == .square { depth -= 1 }
                }
                if depth == 0 && idx < chars.count - 1 {
                    closesBeforeEnd = true
                    break
                }
            }
            if closesBeforeEnd || depth != 0 {
                break
            }

            let inner = String(chars[1..<(chars.count - 1)]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty else { break }
            s = inner
        }
        return s
    }

    /// Strips leading matched noise brackets such as `【4K杜比视界高码率原盘】庆余年` or `[2024] 庆余年`
    /// while preserving real leading bracketed titles such as `【我推的孩子】`.
    private static func stripLeadingNoiseBrackets(_ text: String, capturedYear: inout String?) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while !s.isEmpty {
            let spans = findTopLevelMatchedBrackets(in: s)
            guard let first = spans.first, first.startIndex == 0 else { break }
            let chars = Array(s)
            guard first.endIndex + 1 < chars.count else { break }
            let remainder = String(chars[(first.endIndex + 1)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !remainder.isEmpty else { break }
            guard !isPureSeasonOrPart(first.innerText) else { break }
            guard isNoiseBracketContent(first.innerText) else { break }

            if capturedYear == nil, let y = extractFourDigitYear(from: first.innerText) {
                capturedYear = y
            }
            s = remainder
        }
        return s
    }

    /// Replaces unmatched / truncated single-sided brackets (`宝珠 2026]`, `庆余年 (2024`,
    /// `宝珠 [高码率`, `沙丘2】`) with spaces while leaving matched pairs intact.
    private static func cleanOrphanBrackets(_ text: String) -> String {
        let chars = Array(text)
        var stack: [(kind: BracketKind, index: Int)] = []
        var orphanIndices = Set<Int>()

        for i in chars.indices {
            let ch = chars[i]
            if let k = openerKind(ch) {
                stack.append((k, i))
            } else if let k = closerKind(ch) {
                if let top = stack.last, top.kind == k {
                    stack.removeLast()
                } else {
                    orphanIndices.insert(i)
                }
            }
        }
        for leftover in stack {
            orphanIndices.insert(leftover.index)
        }
        guard !orphanIndices.isEmpty else { return text }

        var out = ""
        out.reserveCapacity(chars.count)
        for i in chars.indices {
            if orphanIndices.contains(i) {
                out.append(" ")
            } else {
                out.append(chars[i])
            }
        }
        return out
    }

    /// Cleans all remaining matched brackets whose inner content represents quality, codec, audio,
    /// fps, year, progress, language, subtitle, netdisk, or watermark metadata (no length limit).
    /// Preserves explicit season/part inside brackets like `(第2季)`, `(上篇)`.
    private static func cleanMatchedNoiseBrackets(
        _ text: String,
        capturedYear: inout String?,
        capturedSeasonOrPart: inout String?
    ) -> String {
        let spans = findTopLevelMatchedBrackets(in: text)
        guard !spans.isEmpty else { return text }

        let chars = Array(text)
        var result = ""
        result.reserveCapacity(chars.count)
        var cursor = 0

        for span in spans {
            if span.startIndex > cursor {
                result.append(contentsOf: chars[cursor..<span.startIndex])
            }

            let outsideBefore = String(chars[0..<span.startIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let outsideAfter = (span.endIndex + 1 < chars.count)
                ? String(chars[(span.endIndex + 1)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            let hasOutsideSubject = !outsideBefore.isEmpty || !outsideAfter.isEmpty

            let inner = span.innerText.trimmingCharacters(in: .whitespacesAndNewlines)
            if inner.isEmpty {
                result.append(" ")
            } else if isPureSeasonOrPart(inner) {
                if capturedSeasonOrPart == nil {
                    capturedSeasonOrPart = extractExplicitSeasonOrPart(from: inner)
                }
                result.append(contentsOf: chars[span.startIndex...span.endIndex])
            } else if hasOutsideSubject,
                      let seasonInside = extractExplicitSeasonOrPart(from: inner),
                      isNoiseBracketContent(removeSeasonOrPart(from: inner))
            {
                if capturedYear == nil, let y = extractFourDigitYear(from: inner) {
                    capturedYear = y
                }
                if capturedSeasonOrPart == nil {
                    capturedSeasonOrPart = seasonInside
                }
                result.append(" \(seasonInside) ")
            } else if hasOutsideSubject && isNoiseBracketContent(inner) {
                if capturedYear == nil, let y = extractFourDigitYear(from: inner) {
                    capturedYear = y
                }
                result.append(" ")
            } else {
                result.append(contentsOf: chars[span.startIndex...span.endIndex])
            }
            cursor = span.endIndex + 1
        }

        if cursor < chars.count {
            result.append(contentsOf: chars[cursor..<chars.count])
        }
        let collapsed = collapseSpaces(result)
        return collapsed.isEmpty ? text : collapsed
    }

    private static func isPureSeasonOrPart(_ inner: String) -> Bool {
        matches(pureSeasonOrPartInnerRe, in: inner)
    }

    private static func isNoiseBracketContent(_ rawInner: String) -> Bool {
        let inner = rawInner.trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.isEmpty { return true }
        if matches(pureYearRe, in: inner) { return true }

        var stripped = inner
        var sawStrongNoise = false

        for re in [progressTokenRe, qualityAndSourceTokenRe, bracketedFileSizeRe, standaloneFileSizeRe, fourDigitYearRe] {
            if matches(re, in: stripped) {
                sawStrongNoise = true
                stripped = replaceAll(re, in: stripped, with: " ")
            }
        }
        guard sawStrongNoise else { return false }

        let leftover = replaceAll(bracketNoiseFillerRe, in: stripped, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return leftover.isEmpty
    }

    // MARK: - Year-Anchor Post-Noise Truncation

    private struct YearAnchorOutcome {
        let title: String
        let extractedYear: String?
        let preservedSeasonOrPart: String?
    }

    private static func applyYearAnchorTruncation(_ text: String) -> YearAnchorOutcome {
        // 1. Prefer bracketed year anchor `(2026)` / `（2026）` / `[2026]` / `【2026】` after a non-empty subject.
        let bracketMatches = bracketedYearAnchorRe.matches(
            in: text,
            range: NSRange(location: 0, length: text.utf16.count)
        )
        for m in bracketMatches {
            guard let fullRange = Range(m.range, in: text),
                  let yearStr = captureGroup(m, 1, in: text)
            else { continue }
            let rawPrefix = String(text[..<fullRange.lowerBound])
                .trimmingCharacters(in: danglingSeparatorChars)
            guard !rawPrefix.isEmpty else { continue }

            let cleanPrefix = unwrapSingleOuterTitleBracketsIfWhole(rawPrefix)
            let tail = String(text[fullRange.upperBound...])
            let seasonInTail = extractExplicitSeasonOrPart(from: tail)
            let combinedTitle: String
            if let season = seasonInTail, !containsSeasonOrPart(cleanPrefix, token: season) {
                combinedTitle = "\(cleanPrefix) \(season)"
            } else {
                combinedTitle = cleanPrefix
            }
            return YearAnchorOutcome(
                title: combinedTitle,
                extractedYear: yearStr,
                preservedSeasonOrPart: seasonInTail
            )
        }

        // 2. Fallback: standalone year token separated by whitespace/punctuation (never mid-word like `回到2026年`
        //    and never wiping year-titles like `2012`, `1917 蓝光4K`, `2001太空漫游`).
        let standaloneMatches = standaloneYearAnchorRe.matches(
            in: text,
            range: NSRange(location: 0, length: text.utf16.count)
        )
        for m in standaloneMatches {
            guard let fullRange = Range(m.range, in: text),
                  let yearStr = captureGroup(m, 2, in: text)
            else { continue }
            let rawPrefix = String(text[..<fullRange.lowerBound])
                .trimmingCharacters(in: danglingSeparatorChars)
            guard !rawPrefix.isEmpty else { continue }

            let yearUnit = captureGroup(m, 3, in: text) ?? ""
            let tail = String(text[fullRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

            // Guard mid-sentence prose like `回到 2026 的夏天`: allow truncation on EOL, explicit `版`,
            // or when tail contains metadata/noise/genre/progress/season/non-grammatical trailing info.
            if !tail.isEmpty {
                let startsWithContinuation = tail.first.map { cnGrammaticalContinuations.contains($0) } ?? false
                let tailHasSignal = yearUnit.contains("版")
                    || matches(progressTokenRe, in: tail)
                    || matches(qualityAndSourceTokenRe, in: tail)
                    || matches(anyGenreTokenRe, in: tail)
                    || extractExplicitSeasonOrPart(from: tail) != nil
                if startsWithContinuation && !tailHasSignal {
                    continue
                }
            }

            let cleanPrefix = unwrapSingleOuterTitleBracketsIfWhole(rawPrefix)
            let seasonInTail = extractExplicitSeasonOrPart(from: tail)
            let combinedTitle: String
            if let season = seasonInTail, !containsSeasonOrPart(cleanPrefix, token: season) {
                combinedTitle = "\(cleanPrefix) \(season)"
            } else {
                combinedTitle = cleanPrefix
            }
            return YearAnchorOutcome(
                title: combinedTitle,
                extractedYear: yearStr,
                preservedSeasonOrPart: seasonInTail
            )
        }

        return YearAnchorOutcome(title: text, extractedYear: nil, preservedSeasonOrPart: nil)
    }

    // MARK: - Unbracketed Noise, Progress & Trailing Genre Stripping

    private static func stripUnbracketedNoiseAndGenres(_ text: String) -> String {
        let original = text
        var s = text

        // Strip all-forms update progress tokens
        let withoutProgress = collapseSpaces(replaceAll(progressTokenRe, in: s, with: " "))
        if !withoutProgress.isEmpty {
            s = withoutProgress
        }

        // Strip quality / codec / audio / fps / language / subtitle / netdisk / watermark tokens
        let withoutQuality = collapseSpaces(replaceAll(qualityAndSourceTokenRe, in: s, with: " "))
        if !withoutQuality.isEmpty {
            s = withoutQuality
        }

        // Strip empty brackets that may have become empty after stripping
        let withoutEmpty = collapseSpaces(replaceAll(emptyBracketsRe, in: s, with: " "))
        if !withoutEmpty.isEmpty {
            s = withoutEmpty
        }

        // Strip trailing whitespace-separated genre words ONLY when preceded by a non-empty subject
        // (preserves literal single-word titles like `爱情`).
        while let m = firstMatch(trailingGenreTokenRe, in: s),
              let fullRange = Range(m.range, in: s)
        {
            let prefix = String(s[..<fullRange.lowerBound]).trimmingCharacters(in: danglingSeparatorChars)
            guard !prefix.isEmpty else { break }
            s = prefix
        }

        let trimmed = s.trimmingCharacters(in: danglingSeparatorChars)
        return trimmed.isEmpty ? original : trimmed
    }

    private static func finalizeCleanedTitle(_ text: String, fallback: String) -> String {
        var s = replaceAll(emptyBracketsRe, in: text, with: " ")
        s = cleanOrphanBrackets(s)
        s = collapseSpaces(s)
        s = s.trimmingCharacters(in: danglingSeparatorChars)
        s = unwrapSingleOuterTitleBracketsIfWhole(s)
        s = s.trimmingCharacters(in: danglingSeparatorChars)
        if s.isEmpty {
            return unwrapSingleOuterTitleBracketsIfWhole(fallback)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    // MARK: - Explicit Season/Part, Core Title & Progressive Lookup Candidates

    private static func extractExplicitSeasonOrPart(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let m = firstMatch(cnSeasonTokenRe, in: trimmed),
           let r = Range(m.range, in: trimmed)
        {
            return collapseSpaces(String(trimmed[r])).replacingOccurrences(of: " ", with: "")
        }
        if let m = firstMatch(enSeasonTokenRe, in: trimmed),
           let r = Range(m.range, in: trimmed)
        {
            return collapseSpaces(String(trimmed[r]))
        }
        if let m = firstMatch(cnPartTokenRe, in: trimmed),
           let token = captureGroup(m, 1, in: trimmed)
        {
            return token
        }
        if let m = firstMatch(cnPartTailAttachedRe, in: trimmed),
           let token = captureGroup(m, 1, in: trimmed)
        {
            return token
        }
        if let m = firstMatch(enPartTokenRe, in: trimmed),
           let r = Range(m.range, in: trimmed)
        {
            return collapseSpaces(String(trimmed[r]))
        }
        return nil
    }

    private static func containsSeasonOrPart(_ title: String, token: String) -> Bool {
        let normTitle = normalizeIdentityKey(title)
        let normToken = normalizeIdentityKey(token)
        guard !normToken.isEmpty else { return false }
        return normTitle.contains(normToken)
    }

    private static func removeSeasonOrPart(from text: String) -> String {
        var s = replaceAll(seasonOrPartStripRe, in: text, with: " ")
        s = replaceAll(cnSeasonTokenRe, in: s, with: " ")
        s = replaceAll(enSeasonTokenRe, in: s, with: " ")
        s = replaceAll(cnPartTokenRe, in: s, with: " ")
        s = replaceAll(enPartTokenRe, in: s, with: " ")
        return collapseSpaces(s).trimmingCharacters(in: danglingSeparatorChars)
    }

    private static func stripTrailingSeasonOrPart(_ text: String) -> String {
        let stripped = replaceAll(seasonOrPartStripRe, in: text, with: "")
            .trimmingCharacters(in: danglingSeparatorChars)
        return stripped.isEmpty ? text : stripped
    }

    /// Extracts main title after stripping subtitle following `:`, `：`, ` - `, `—`, `–`, or `之`
    /// (for `之`, requires prefix >= 2 Han chars and suffix >= 2 chars).
    private static func extractCoreTitle(from cleanedTitle: String) -> String {
        let trimmed = cleanedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // 1. Explicit subtitle separators (`:`, `：`, ` - `, `—`, `–`)
        if let m = firstMatch(subtitleSeparatorRe, in: trimmed),
           let r = Range(m.range, in: trimmed)
        {
            let left = String(trimmed[..<r.lowerBound]).trimmingCharacters(in: danglingSeparatorChars)
            if isUsableCoreSegment(left) {
                return left
            }
        }

        // 2. Chinese `之` subtitle split (e.g. `神雕侠侣之襄阳大战` -> `神雕侠侣`),
        //    preserving titles like `天空之城` (suffix len 1) and `鬼灭之刃` (suffix len 1).
        if let zhiIndex = trimmed.firstIndex(of: "之") {
            let prefix = String(trimmed[..<zhiIndex]).trimmingCharacters(in: danglingSeparatorChars)
            let suffixStart = trimmed.index(after: zhiIndex)
            let suffix = String(trimmed[suffixStart...]).trimmingCharacters(in: danglingSeparatorChars)
            if countHanCharacters(in: prefix) >= 2 && suffix.count >= 2 {
                return prefix
            }
        }

        return trimmed
    }

    private static func buildLookupCandidates(
        cleanedTitle: String,
        coreTitle: String
    ) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>()

        func appendCandidate(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: danglingSeparatorChars)
            guard !trimmed.isEmpty else { return }
            let dedupKey = trimmed.lowercased()
            guard seen.insert(dedupKey).inserted else { return }
            candidates.append(trimmed)
        }

        // Stage 1: Full cleaned title
        appendCandidate(cleanedTitle)

        // Stage 2: Subtitle-stripped core title & season/part-stripped variants
        appendCandidate(coreTitle)

        let cleanedWithoutSeason = stripTrailingSeasonOrPart(cleanedTitle)
        if cleanedWithoutSeason != cleanedTitle && isUsableCoreSegment(cleanedWithoutSeason) {
            appendCandidate(cleanedWithoutSeason)
        }

        let coreWithoutSeason = stripTrailingSeasonOrPart(coreTitle)
        if coreWithoutSeason != coreTitle && isUsableCoreSegment(coreWithoutSeason) {
            appendCandidate(coreWithoutSeason)
        }

        // Stage 3: First whitespace-separated core segment (skipping bare English articles/prepositions)
        let stage3Source = coreWithoutSeason.isEmpty ? cleanedTitle : coreWithoutSeason
        let parts = stage3Source.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if parts.count >= 2, let firstSeg = parts.first {
            let seg = firstSeg.trimmingCharacters(in: danglingSeparatorChars)
            if isUsableFirstWhitespaceSegment(seg) {
                appendCandidate(seg)
            }
        }

        // Simplified Chinese variants if Traditional characters were present and produced distinct candidates
        let snapshot = candidates
        for cand in snapshot {
            if let simplified = cand.applyingTransform(
                StringTransform(rawValue: "Traditional-Simplified"),
                reverse: false
            ) {
                let normSimp = simplified.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normSimp.isEmpty && normSimp != cand {
                    appendCandidate(normSimp)
                }
            }
        }

        return candidates
    }

    private static func isUsableCoreSegment(_ segment: String) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        let lowerNoDot = trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if englishStopwordSegments.contains(lowerNoDot) {
            return false
        }
        return true
    }

    private static func isUsableFirstWhitespaceSegment(_ segment: String) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasSuffix(".") { return false }
        let lower = trimmed.lowercased()
        if englishStopwordSegments.contains(lower) {
            return false
        }
        let hanCount = countHanCharacters(in: trimmed)
        if hanCount >= 2 {
            return true
        }
        return trimmed.count >= 3 && !trimmed.allSatisfy(isAsciiDigit)
    }

    // MARK: - Low-Level Helpers

    private static func extractFourDigitYear(from raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        guard let m = firstMatch(fourDigitYearRe, in: raw),
              let yStr = captureGroup(m, 1, in: raw)
        else {
            return nil
        }
        return yStr
    }

    private static func countHanCharacters(in text: String) -> Int {
        var count = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                count += 1
            }
        }
        return count
    }

    private static func isAsciiDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return (0x30...0x39).contains(scalar.value)
    }

    private static func isAsciiAlnum(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }

    private static func collapseSpaces(_ text: String) -> String {
        replaceAll(multiSpaceRe, in: text, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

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
}
