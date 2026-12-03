// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network

/// Visual emblem specification for a TV station badge when `tvg-logo` is absent or loading.
public struct LiveStationEmblem: Hashable, Sendable {
    public var colorStart: UInt32
    public var colorEnd: UInt32
    public var accentColor: UInt32
    public var topLine: String
    public var mainText: String
    public var categoryLabel: String

    public init(
        colorStart: UInt32,
        colorEnd: UInt32,
        accentColor: UInt32,
        topLine: String,
        mainText: String,
        categoryLabel: String
    ) {
        self.colorStart = colorStart
        self.colorEnd = colorEnd
        self.accentColor = accentColor
        self.topLine = topLine
        self.mainText = mainText
        self.categoryLabel = categoryLabel
    }
}

/// Probe result for a single live stream URL.
public struct LiveStreamProbeResult: Hashable, Sendable {
    public var url: String
    public var reachable: Bool
    public var latencyMs: Int?
    public var statusCode: Int?
    public var isHls: Bool
    public var health: LiveStreamHealth

    public init(
        url: String,
        reachable: Bool,
        latencyMs: Int? = nil,
        statusCode: Int? = nil,
        isHls: Bool = false,
        health: LiveStreamHealth
    ) {
        self.url = url
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.statusCode = statusCode
        self.isHls = isHls
        self.health = health
    }

    public static func healthFromLatency(_ latencyMs: Int) -> LiveStreamHealth {
        if latencyMs <= 550 { return .fast }
        if latencyMs <= 1600 { return .smooth }
        return .slow
    }
}

/// Progress snapshot emitted while probing live channels.
public struct LiveProbeProgress: Hashable, Sendable {
    public var completedChannels: Int
    public var totalChannels: Int
    public var reachableChannels: Int
    public var unreachableChannels: Int

    public init(
        completedChannels: Int,
        totalChannels: Int,
        reachableChannels: Int,
        unreachableChannels: Int
    ) {
        self.completedChannels = completedChannels
        self.totalChannels = totalChannels
        self.reachableChannels = reachableChannels
        self.unreachableChannels = unreachableChannels
    }

    public var fraction: Double {
        guard totalChannels > 0 else { return 0.0 }
        return min(max(Double(completedChannels) / Double(totalChannels), 0.0), 1.0)
    }
}

/// Automatic channel organizer, station logo cross-propagator, quality badge extractor,
/// and brand emblem matcher for standalone and subscription live TV playlists.
public enum LiveChannelOrganizer {
    public static let failedGroupName = "失效频道"

    public static let canonicalGroupOrder: [String] = [
        "央视",
        "卫视",
        "4K 超清",
        "港澳台",
        "体育赛事",
        "影视轮播",
        "少儿动漫",
        "纪录科教",
        "新闻财经",
        "音乐戏曲",
        "地方频道",
        "国际频道",
        "综合频道",
    ]

    private static let genericGroups: Set<String> = [
        "",
        "默认频道",
        "默认分组",
        "直播频道",
        "精选频道",
        "电视直播",
        "未分组",
        "其他",
        "其它",
        "其他频道",
        "其它频道",
        "综合",
        "综合频道",
        "全部",
        "default",
        "other",
        "others",
        "ungrouped",
        "undefined",
        "live",
        "iptv",
        "tv",
        "all",
    ]

    private static let bracketNoiseRe = try! NSRegularExpression(
        pattern: #"[\[\(（【][^\]\)）】]*[\]\)）】]"#,
        options: []
    )
    private static let techTagRe = try! NSRegularExpression(
        pattern: #"\b(?:4K|8K|UHD|FHD|HD|SD|1080P?|720P?|2160P?|50FPS|60FPS|120FPS|HDR|HEVC|H265|H264|IPV6|IPV4)\b"#,
        options: [.caseInsensitive]
    )
    private static let cnNoiseTagRe = try! NSRegularExpression(
        pattern: #"(?:超高清|超清|高清|标清|蓝光|原画|高码|高帧|流畅|测试|备用|主用|线路\d+|源\d+)"#,
        options: []
    )
    private static let multiSpaceRe = try! NSRegularExpression(pattern: #"\s+"#, options: [])
    private static let sepStripRe = try! NSRegularExpression(pattern: #"[\s\-_·]+"#, options: [])
    private static let cctvKeyRe = try! NSRegularExpression(
        pattern: #"CCTV[-\s]*0*(\d+\+?|[48]K|NEWS|MUSIC|MOVIE|OPERA|SPORTS?)"#,
        options: [.caseInsensitive]
    )
    private static let cnCctvKeyRe = try! NSRegularExpression(
        pattern: #"(?:中央|央视)\s*([0-9一二三四五六七八九十两]+)\s*[台套]?(\+)?"#,
        options: []
    )
    private static let cgtnKeyRe = try! NSRegularExpression(
        pattern: #"CGTN[-\s]*([A-Z]+)?"#,
        options: [.caseInsensitive]
    )
    private static let cctvPrefixRe = try! NSRegularExpression(
        pattern: #"(?:^|[^A-Z])(?:CCTV|CGTN|CETV)"#,
        options: [.caseInsensitive]
    )
    private static let cctvSpecialNamesRe = try! NSRegularExpression(
        pattern: #"风云(?:剧场|音乐|足球)|怀旧剧场|第一剧场|兵器科技|世界地理|央视文化|国防军事"#,
        options: []
    )
    private static let cctvDigitRe = try! NSRegularExpression(
        pattern: #"CCTV[-\s]*(\d+)(\+)?(?![Kk])"#,
        options: [.caseInsensitive]
    )
    private static let cctvAnyRe = try! NSRegularExpression(
        pattern: #"CCTV[-\s]*(\d+\+?|[48]K|[A-Z0-9]+)"#,
        options: [.caseInsensitive]
    )
    private static let uhd4kRe = try! NSRegularExpression(
        pattern: #"(?:^|[^A-Z0-9])(?:4K|8K|UHD|2160P)(?:$|[^A-Z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let badge8kRe = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:8k|4320p?)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )
    private static let badge4kRe = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:4k|2160p?|uhd)(?![a-z0-9])|超高清"#,
        options: [.caseInsensitive]
    )
    private static let badgeHfrRe = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:50|60|120)\s*(?:fps|hz)(?![a-z0-9])|(?:50|60|120)\s*帧|高帧|高码"#,
        options: [.caseInsensitive]
    )
    private static let badgeHdRe = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:1080[pi]?|fhd|hd)(?![a-z0-9])|超清|高清|蓝光"#,
        options: [.caseInsensitive]
    )

    private static let hmtRe = try! NSRegularExpression(
        pattern: #"翡翠|明珠|凤凰|鳳凰|TVB|J2|VIUTV|NOW\s*TV|HOY|RTHK|香港|澳门|澳門|澳视|澳視|莲花|蓮花|星空卫视|华娱|華娛|东森|東森|纬来|緯來|中天|三立|民视|民視|华视|華視|中视|中視|台视|台視|公视|公視|年代|非凡|大爱|大愛|龙祥|龍祥|靖天|八大|美亚|美亞|天映|千禧|珠江台|明珠台|翡翠台|无线|無線|星河|华丽|華麗|港台|港澳台|台湾|台灣"#,
        options: [.caseInsensitive]
    )
    private static let sportRe = try! NSRegularExpression(
        pattern: #"体育|體育|足球|篮球|籃球|赛事|賽事|咪咕|五星|劲爆|勁爆|高尔夫|网球|網球|NBA|CBA|F1|UFC|ESPN|BEIN|FOX\s*SPORT|SKY\s*SPORT|EUROSPORT|DAZN|SPORT|英超|西甲|欧冠|歐冠|德甲|意甲|中超"#,
        options: [.caseInsensitive]
    )
    private static let kidsRe = try! NSRegularExpression(
        pattern: #"少儿|少兒|卡通|动漫|動漫|动画|動畫|金鹰卡通|卡酷|炫动|哈哈|优漫|嘉佳|迪士尼|DISNEY|NICK|CARTOON|BABY|ANIME|萌娃|贝瓦|巧虎|熊出没|蜡笔小新|柯南|海贼王"#,
        options: [.caseInsensitive]
    )
    private static let docRe = try! NSRegularExpression(
        pattern: #"纪录|紀錄|纪实|紀實|探索|科教|地理|人文|历史|歷史|考古|自然|动物|動物|科普|教育|空中课堂|DISCOVERY|NGC|NATIONAL\s*GEO|BBC\s*EARTH|HISTORY|ANIMAL\s*PLANET"#,
        options: [.caseInsensitive]
    )
    private static let newsRe = try! NSRegularExpression(
        pattern: #"新闻|新聞|财经|財經|资讯|資訊|证券|證券|第一财经|凤凰资讯|CNN|BBC\s*WORLD|BLOOMBERG|CNBC|AL\s*JAZEERA|FRANCE\s*24|DW\s|NHK|NEWS"#,
        options: [.caseInsensitive]
    )
    private static let musicRe = try! NSRegularExpression(
        pattern: #"音乐|音樂|戏曲|戲曲|梨园|梨園|相声|相聲|小品|春晚|演唱会|演唱會|MTV|MUSIC|MV\b|经典老歌|民歌|曲艺|评书"#,
        options: [.caseInsensitive]
    )
    private static let movieRe = try! NSRegularExpression(
        pattern: #"电影|電影|影院|影视|影視|剧场|劇場|轮播|輪播|大片|动作|動作|喜剧|喜劇|科幻|悬疑|懸疑|恐怖|爱情|愛情|武侠|武俠|经典|經典|CHC|NEWTV|IHOT|BES\s*TV|百视通|埋堆堆|华数|華數|欢笑|歡笑|求索|HBO|CINEMAX|AXN|STAR\s*MOVIES|MOVIE|CINEMA|DRAMA"#,
        options: [.caseInsensitive]
    )
    private static let intlRe = try! NSRegularExpression(
        pattern: #"KBS|MBC|SBS|TVN|NHK|FUJI|TBS|ARIRANG|CNN|BBC|FOX|ABC|NBC|CBS|HBO|DISCOVERY|RT\s|EURONEWS|JAPAN|KOREA|USA|UK\s|国际|國際|海外|日本|韩国|韓國|欧美|歐美"#,
        options: [.caseInsensitive]
    )
    private static let localRe = try! NSRegularExpression(
        pattern: #"北京|BRTV|BTV|上海|东方|東方|天津|重庆|重慶|广东|廣東|广州|廣州|深圳|珠江|浙江|杭州|宁波|江苏|江蘇|南京|苏州|湖南|长沙|湖北|武汉|四川|成都|山东|山東|济南|青岛|河南|郑州|河北|山西|陕西|陝西|西安|辽宁|遼寧|沈阳|大连|吉林|长春|黑龙江|黑龍江|哈尔滨|福建|福州|厦门|安徽|合肥|江西|南昌|云南|雲南|昆明|贵州|貴州|广西|廣西|南宁|海南|甘肃|甘肅|青海|宁夏|寧夏|新疆|西藏|内蒙古|內蒙古|都市|民生|公共|经视|經視|经济|經濟|生活|交通|文旅|农科|影视频道|新闻综合|综合频道"#,
        options: []
    )

    private static let satelliteBrands: [String: (UInt32, UInt32)] = [
        "湖南": (0xFFF97316, 0xFFC2410C),
        "浙江": (0xFF2563EB, 0xFF1D4ED8),
        "东方": (0xFFEF4444, 0xFFB91C1C),
        "江苏": (0xFFE11D48, 0xFF9F1239),
        "北京": (0xFFDC2626, 0xFF991B1B),
        "广东": (0xFF0284C7, 0xFF075985),
        "深圳": (0xFFEA580C, 0xFF9A3412),
        "安徽": (0xFF0EA5E9, 0xFF0369A1),
        "山东": (0xFF0891B2, 0xFF155E75),
        "河南": (0xFFD97706, 0xFF92400E),
        "湖北": (0xFF4F46E5, 0xFF3730A3),
        "四川": (0xFF059669, 0xFF065F46),
        "辽宁": (0xFF1D4ED8, 0xFF1E3A8A),
        "天津": (0xFF0284C7, 0xFF0C4A6E),
        "重庆": (0xFFE11D48, 0xFF881337),
        "福建": (0xFF0D9488, 0xFF115E59),
        "东南": (0xFF0D9488, 0xFF115E59),
        "江西": (0xFFDC2626, 0xFF7F1D1D),
        "云南": (0xFF10B981, 0xFF047857),
        "贵州": (0xFF0891B2, 0xFF164E63),
        "广西": (0xFF0EA5E9, 0xFF075985),
        "海南": (0xFF06B6D4, 0xFF0E7490),
        "旅游": (0xFF06B6D4, 0xFF0E7490),
        "黑龙江": (0xFF2563EB, 0xFF1E3A8A),
        "黑龙": (0xFF2563EB, 0xFF1E3A8A),
        "吉林": (0xFF7C3AED, 0xFF5B21B6),
        "河北": (0xFFEA580C, 0xFF9A3412),
        "山西": (0xFF9333EA, 0xFF6B21A8),
        "陕西": (0xFFD97706, 0xFF92400E),
        "甘肃": (0xFFF59E0B, 0xFFB45309),
        "青海": (0xFF0EA5E9, 0xFF0369A1),
        "宁夏": (0xFF16A34A, 0xFF166534),
        "新疆": (0xFFDC2626, 0xFF991B1B),
        "西藏": (0xFFEAB308, 0xFFA16207),
        "内蒙": (0xFF15803D, 0xFF14532D),
        "兵团": (0xFFB91C1C, 0xFF7F1D1D),
    ]

    private static let fallbackPalettes: [(UInt32, UInt32)] = [
        (0xFF3B82F6, 0xFF1D4ED8),
        (0xFF6366F1, 0xFF4338CA),
        (0xFF0EA5E9, 0xFF0369A1),
        (0xFF14B8A6, 0xFF0F766E),
        (0xFFF59E0B, 0xFFB45309),
        (0xFFEC4899, 0xFFBE185D),
    ]

    // MARK: - Title, Quality Badge & Canonical Key

    public static func isGenericGroupName(_ group: String) -> Bool {
        genericGroups.contains(group.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Removes bracketed tags, resolution/FPS clutter, and line suffixes (`CCTV-1 综合 [4K]` -> `CCTV-1 综合`).
    public static func cleanChannelTitle(_ rawName: String) -> String {
        var s = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        s = replaceAll(bracketNoiseRe, in: s, with: " ")
        s = replaceAll(techTagRe, in: s, with: " ")
        s = replaceAll(cnNoiseTagRe, in: s, with: " ")
        return replaceAll(multiSpaceRe, in: s, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts concise quality badge (`8K` / `4K` / `高帧` / `HD`) from a channel title.
    public static func extractQualityBadge(from rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if matches(badge8kRe, in: trimmed) { return "8K" }
        if matches(badge4kRe, in: trimmed) { return "4K" }
        if matches(badgeHfrRe, in: trimmed) { return "高帧" }
        if matches(badgeHdRe, in: trimmed) { return "HD" }
        return ""
    }

    /// Canonical lowercase lookup key shared across aliases (`CCTV-1 综合 HD` / `CCTV1` / `中央一台` -> `"cctv1"`).
    public static func canonicalChannelKey(_ rawName: String) -> String {
        let cleaned = cleanChannelTitle(rawName)
        let upper = cleaned.uppercased()

        if let m = firstMatch(cctvKeyRe, in: upper),
           let token = captureGroup(m, 1, in: upper)
        {
            return "cctv\(token.lowercased())"
        }
        if let m = firstMatch(cnCctvKeyRe, in: cleaned),
           let numStr = captureGroup(m, 1, in: cleaned),
           let num = SeriesScraperService.parseChineseInt(numStr),
           num > 0
        {
            let plus = captureGroup(m, 2, in: cleaned) ?? ""
            return "cctv\(num)\(plus)"
        }
        if let m = firstMatch(cgtnKeyRe, in: upper) {
            let suffix = (captureGroup(m, 1, in: upper) ?? "").lowercased()
            return suffix.isEmpty ? "cgtn" : "cgtn\(suffix)"
        }
        let normalizedSat = cleaned.replacingOccurrences(of: "衛視", with: "卫视")
        if let satRange = normalizedSat.range(of: "卫视") {
            let prefix = replaceAll(sepStripRe, in: String(normalizedSat[..<satRange.lowerBound]), with: "")
            if !prefix.isEmpty {
                return "\(prefix.lowercased())卫视"
            }
        }
        return replaceAll(sepStripRe, in: cleaned.lowercased(), with: "")
    }

    // MARK: - Channel Classification & Organization

    public static func classifyChannel(_ channel: LiveChannel, forceAuto: Bool = false) -> String {
        let existing = channel.group.trimmingCharacters(in: .whitespacesAndNewlines)
        if existing == failedGroupName { return failedGroupName }

        let name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = name.uppercased()
        let combined = "\(name) \(existing)"
        let combinedUpper = combined.uppercased()

        if !forceAuto && !isGenericGroupName(existing) {
            return normalizeGroupSynonym(existing)
        }

        // 1. 央视
        if matches(cctvPrefixRe, in: upper)
            || name.contains("央视")
            || name.contains("中央")
            || upper.contains("CCTV")
            || matches(cctvSpecialNamesRe, in: name)
        {
            if (upper.contains("4K") || upper.contains("8K")) && !matches(cctvDigitRe, in: upper) {
                return "4K 超清"
            }
            return "央视"
        }

        // 2. 4K 超清
        if matches(uhd4kRe, in: upper) && !name.contains("卫视") && !name.contains("衛視") {
            return "4K 超清"
        }

        // 3. 港澳台
        if matches(hmtRe, in: combined) { return "港澳台" }

        // 4. 卫视
        if name.contains("卫视") || name.contains("衛視") { return "卫视" }

        // 5. 体育赛事
        if matches(sportRe, in: combined) { return "体育赛事" }

        // 6. 少儿动漫
        if matches(kidsRe, in: combined) { return "少儿动漫" }

        // 7. 纪录科教
        if matches(docRe, in: combined) { return "纪录科教" }

        // 8. 新闻财经
        if matches(newsRe, in: combined) { return "新闻财经" }

        // 9. 音乐戏曲
        if matches(musicRe, in: combined) { return "音乐戏曲" }

        // 10. 影视轮播
        if matches(movieRe, in: combined) { return "影视轮播" }

        // 11. 国际频道
        if matches(intlRe, in: combinedUpper) { return "国际频道" }

        // 12. 地方频道
        if matches(localRe, in: name) { return "地方频道" }

        if !isGenericGroupName(existing) {
            return normalizeGroupSynonym(existing)
        }
        return "综合频道"
    }

    private static func normalizeGroupSynonym(_ rawGroup: String) -> String {
        let g = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = g.lowercased()
        if lower.contains("央视") || lower.contains("央視") || lower.contains("中央") || lower.contains("cctv") {
            return "央视"
        }
        if (lower.contains("卫视") || lower.contains("衛視")) && !lower.contains("港澳") {
            return "卫视"
        }
        if lower.contains("4k") || lower.contains("8k") || lower.contains("uhd") || lower.contains("超高清") {
            return "4K 超清"
        }
        if lower.contains("港澳") || lower.contains("港台") || lower.contains("台湾") || lower.contains("台灣")
            || lower.contains("香港") || lower.contains("澳门") || lower.contains("澳門")
        {
            return "港澳台"
        }
        if lower.contains("体育") || lower.contains("體育") || lower.contains("sport")
            || lower.contains("赛事") || lower.contains("賽事")
        {
            return "体育赛事"
        }
        if lower.contains("影视") || lower.contains("影視") || lower.contains("电影") || lower.contains("電影")
            || lower.contains("轮播") || lower.contains("輪播") || lower.contains("剧场") || lower.contains("劇場")
            || lower.contains("movie")
        {
            return "影视轮播"
        }
        if lower.contains("少儿") || lower.contains("少兒") || lower.contains("动漫") || lower.contains("動漫")
            || lower.contains("卡通") || lower.contains("动画") || lower.contains("動畫") || lower.contains("kids")
        {
            return "少儿动漫"
        }
        if lower.contains("纪录") || lower.contains("紀錄") || lower.contains("纪实") || lower.contains("紀實")
            || lower.contains("科教") || lower.contains("探索") || lower.contains("doc")
        {
            return "纪录科教"
        }
        if lower.contains("新闻") || lower.contains("新聞") || lower.contains("财经") || lower.contains("財經")
            || lower.contains("资讯") || lower.contains("資訊") || lower.contains("news")
        {
            return "新闻财经"
        }
        if lower.contains("音乐") || lower.contains("音樂") || lower.contains("戏曲") || lower.contains("戲曲")
            || lower.contains("曲艺") || lower.contains("music")
        {
            return "音乐戏曲"
        }
        if lower.contains("地方") || lower.contains("省市") || lower.contains("省内") || lower.contains("本地") {
            return "地方频道"
        }
        if lower.contains("国际") || lower.contains("國際") || lower.contains("海外")
            || lower.contains("日韩") || lower.contains("欧美")
        {
            return "国际频道"
        }
        return g
    }

    /// Organizes parsed live groups:
    /// 1. Cross-propagates `tvg-logo` across canonical aliases & resolves `logoTemplate`.
    /// 2. Categorizes into 13 canonical groups + custom groups + `"失效频道"` last.
    /// 3. Merges duplicate channels' backup streams while preserving EPG attributes & quality badges.
    /// 4. Sorts naturally (CCTV-1..17, 5+, 4K, 8K, then `health.sortRank`, then `latencyMs`).
    public static func organize(
        _ input: [LiveGroup],
        autoCategorize: Bool = true,
        mergeDuplicates: Bool = true,
        logoTemplate: String = ""
    ) -> [LiveGroup] {
        guard !input.isEmpty else { return [] }

        // Pass 1: Cross-propagate logos by canonical channel key.
        var logoByCanonical: [String: String] = [:]
        for g in input {
            for ch in g.channels {
                let logoTrim = ch.logo.trimmingCharacters(in: .whitespacesAndNewlines)
                if !logoTrim.isEmpty {
                    let key = canonicalChannelKey(ch.name)
                    if !key.isEmpty && logoByCanonical[key] == nil {
                        logoByCanonical[key] = logoTrim
                    }
                }
            }
        }

        // Pass 2: Bucket channels into groups & optionally merge aliases.
        var buckets: [String: [String: LiveChannel]] = [:]
        var bucketOrder: [String: [String]] = [:]
        var customGroupOrder: [String] = []

        for g in input {
            for ch in g.channels {
                let targetGroup = classifyChannel(ch, forceAuto: autoCategorize)
                if !canonicalGroupOrder.contains(targetGroup)
                    && targetGroup != failedGroupName
                    && !customGroupOrder.contains(targetGroup)
                {
                    customGroupOrder.append(targetGroup)
                }

                let canonical = canonicalChannelKey(ch.name)
                let resolvedLogo = resolveLogoUrl(
                    ch.logo,
                    canonicalKey: canonical,
                    cleanName: cleanChannelTitle(ch.name),
                    rawName: ch.name,
                    logoByCanonical: logoByCanonical,
                    logoTemplate: logoTemplate
                )
                let resolvedBadge = !ch.qualityBadge.isEmpty
                    ? ch.qualityBadge
                    : extractQualityBadge(from: ch.name)

                var normalized = ch
                normalized.group = targetGroup
                normalized.logo = resolvedLogo
                normalized.qualityBadge = resolvedBadge

                let bucketKey = (mergeDuplicates && !canonical.isEmpty)
                    ? canonical
                    : ch.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

                if buckets[targetGroup] == nil {
                    buckets[targetGroup] = [:]
                    bucketOrder[targetGroup] = []
                }

                if var existing = buckets[targetGroup]?[bucketKey] {
                    var mergedStreams = existing.episodes
                    var seenSig = Set(mergedStreams.map { streamSignature($0) })
                    for s in normalized.episodes {
                        let sig = streamSignature(s)
                        if seenSig.insert(sig).inserted {
                            mergedStreams.append(
                                CmsEpisode(
                                    name: "线路 \(mergedStreams.count + 1)",
                                    url: s.url,
                                    headers: s.headers
                                )
                            )
                        }
                    }
                    existing.logo = !existing.logo.isEmpty ? existing.logo : normalized.logo
                    existing.urls = mergedStreams.map(\.url)
                    existing.streams = mergedStreams
                    existing.health = betterHealth(existing.health, normalized.health)
                    existing.latencyMs = minOptional(existing.latencyMs, normalized.latencyMs)
                    existing.reachableCount = sumOptional(existing.reachableCount, normalized.reachableCount)
                    if existing.tvgId.isEmpty { existing.tvgId = normalized.tvgId }
                    if existing.tvgName.isEmpty { existing.tvgName = normalized.tvgName }
                    if existing.catchupSource.isEmpty { existing.catchupSource = normalized.catchupSource }
                    existing.qualityBadge = betterQualityBadge(existing.qualityBadge, normalized.qualityBadge)
                    buckets[targetGroup]?[bucketKey] = existing
                } else {
                    buckets[targetGroup]?[bucketKey] = normalized
                    bucketOrder[targetGroup]?.append(bucketKey)
                }
            }
        }

        // Pass 3: Canonical group order -> custom groups -> failedGroupName last.
        var orderedNames: [String] = []
        for name in canonicalGroupOrder where buckets[name] != nil {
            orderedNames.append(name)
        }
        for name in customGroupOrder where buckets[name] != nil {
            orderedNames.append(name)
        }
        if buckets[failedGroupName] != nil {
            orderedNames.append(failedGroupName)
        }

        return orderedNames.compactMap { groupName -> LiveGroup? in
            guard let map = buckets[groupName], let keys = bucketOrder[groupName] else { return nil }
            let channels = keys.compactMap { map[$0] }
            return LiveGroup(
                name: groupName,
                channels: sortChannelsInGroup(groupName: groupName, channels: channels)
            )
        }
    }

    // MARK: - Brand Station Emblem Matcher

    public static func resolveStationEmblem(for channel: LiveChannel) -> LiveStationEmblem {
        let name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = name.uppercased()

        if let m = firstMatch(cctvAnyRe, in: upper), let numTag = captureGroup(m, 1, in: upper) {
            let isSport = numTag == "5" || numTag == "5+"
            let isUhd = numTag == "4K" || numTag == "8K"
            return LiveStationEmblem(
                colorStart: isUhd ? 0xFF7C3AED : (isSport ? 0xFF0284C7 : 0xFFE11D48),
                colorEnd: isUhd ? 0xFF4C1D95 : (isSport ? 0xFF0369A1 : 0xFF9F1239),
                accentColor: isUhd ? 0xFFFBBF24 : 0xFFFFFFFF,
                topLine: "CCTV",
                mainText: String(numTag.prefix(4)),
                categoryLabel: "央视"
            )
        }
        if upper.contains("CGTN") {
            return LiveStationEmblem(
                colorStart: 0xFF1D4ED8,
                colorEnd: 0xFF1E3A8A,
                accentColor: 0xFF93C5FD,
                topLine: "CGTN",
                mainText: "国际",
                categoryLabel: "央视"
            )
        }

        if name.contains("卫视") || name.contains("衛視") {
            let normalized = name.replacingOccurrences(of: "衛視", with: "卫视")
            let rawPrefix = normalized.components(separatedBy: "卫视").first ?? ""
            let cleanedPrefix = replaceAll(bracketNoiseRe, in: rawPrefix, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let shortPrefix = cleanedPrefix.count >= 2
                ? String(cleanedPrefix.prefix(2))
                : (cleanedPrefix.isEmpty ? "卫视" : cleanedPrefix)
            let brand = satelliteBrands[shortPrefix]
            return LiveStationEmblem(
                colorStart: brand?.0 ?? 0xFFF59E0B,
                colorEnd: brand?.1 ?? 0xFFB45309,
                accentColor: 0xFFFFFFFF,
                topLine: "卫视",
                mainText: shortPrefix,
                categoryLabel: "卫视"
            )
        }

        if upper.contains("TVB") || name.contains("翡翠") || name.contains("明珠") {
            return LiveStationEmblem(
                colorStart: 0xFF059669,
                colorEnd: 0xFF047857,
                accentColor: 0xFF38BDF8,
                topLine: "TVB",
                mainText: name.contains("明珠") ? "明珠" : (name.contains("翡翠") ? "翡翠" : "TVB"),
                categoryLabel: "港澳台"
            )
        }
        if name.contains("凤凰") || name.contains("鳳凰") {
            return LiveStationEmblem(
                colorStart: 0xFFEA580C,
                colorEnd: 0xFF9A3412,
                accentColor: 0xFFFDE047,
                topLine: "PHOENIX",
                mainText: (name.contains("资讯") || name.contains("資訊")) ? "资讯" : (name.contains("香港") ? "香港" : "凤凰"),
                categoryLabel: "港澳台"
            )
        }
        if matches(hmtRe, in: name) {
            let clean = cleanChannelTitle(name)
            return LiveStationEmblem(
                colorStart: 0xFF10B981,
                colorEnd: 0xFF065F46,
                accentColor: 0xFFA7F3D0,
                topLine: "港澳台",
                mainText: clean.count >= 2 ? String(clean.prefix(2)) : "港台",
                categoryLabel: "港澳台"
            )
        }
        if upper.contains("8K") || upper.contains("4K") || upper.contains("UHD") {
            return LiveStationEmblem(
                colorStart: 0xFF8B5CF6,
                colorEnd: 0xFF5B21B6,
                accentColor: 0xFFFBBF24,
                topLine: "UHD",
                mainText: upper.contains("8K") ? "8K" : "4K",
                categoryLabel: "4K 超清"
            )
        }
        if matches(sportRe, in: name) {
            let clean = cleanChannelTitle(name)
            let short = upper.contains("NBA") ? "NBA" : (upper.contains("ESPN") ? "ESPN" : (clean.count >= 2 ? String(clean.prefix(2)) : "体育"))
            return LiveStationEmblem(
                colorStart: 0xFF06B6D4,
                colorEnd: 0xFF0E7490,
                accentColor: 0xFFA5F3FC,
                topLine: "SPORT",
                mainText: short,
                categoryLabel: "体育赛事"
            )
        }
        if matches(movieRe, in: name) {
            let clean = cleanChannelTitle(name)
            let short = upper.contains("CHC") ? "CHC" : (upper.contains("HBO") ? "HBO" : (clean.count >= 2 ? String(clean.prefix(2)) : "影院"))
            return LiveStationEmblem(
                colorStart: 0xFFDC2626,
                colorEnd: 0xFF7F1D1D,
                accentColor: 0xFFFCA5A5,
                topLine: "MOVIE",
                mainText: short,
                categoryLabel: "影视轮播"
            )
        }
        if matches(kidsRe, in: name) {
            let clean = cleanChannelTitle(name)
            return LiveStationEmblem(
                colorStart: 0xFFEC4899,
                colorEnd: 0xFFBE185D,
                accentColor: 0xFFFBCFE8,
                topLine: "KIDS",
                mainText: clean.count >= 2 ? String(clean.prefix(2)) : "少儿",
                categoryLabel: "少儿动漫"
            )
        }
        if matches(docRe, in: name) {
            let clean = cleanChannelTitle(name)
            return LiveStationEmblem(
                colorStart: 0xFF0D9488,
                colorEnd: 0xFF115E59,
                accentColor: 0xFF99F6E4,
                topLine: "DOC",
                mainText: clean.count >= 2 ? String(clean.prefix(2)) : "纪实",
                categoryLabel: "纪录科教"
            )
        }
        if matches(newsRe, in: name) {
            let clean = cleanChannelTitle(name)
            return LiveStationEmblem(
                colorStart: 0xFF2563EB,
                colorEnd: 0xFF1E40AF,
                accentColor: 0xFFBFDBFE,
                topLine: "NEWS",
                mainText: clean.count >= 2 ? String(clean.prefix(2)) : "新闻",
                categoryLabel: "新闻财经"
            )
        }
        if matches(musicRe, in: name) {
            let clean = cleanChannelTitle(name)
            return LiveStationEmblem(
                colorStart: 0xFFA855F7,
                colorEnd: 0xFF6B21A8,
                accentColor: 0xFFE9D5FF,
                topLine: "MUSIC",
                mainText: clean.count >= 2 ? String(clean.prefix(2)) : "音乐",
                categoryLabel: "音乐戏曲"
            )
        }

        let cleaned = cleanChannelTitle(name)
        let short = cleaned.count >= 2 ? String(cleaned.prefix(2)) : (cleaned.isEmpty ? "TV" : cleaned)
        var hashAcc: UInt32 = 2166136261
        for b in short.utf8 {
            hashAcc ^= UInt32(b)
            hashAcc = hashAcc &* 16777619
        }
        let palette = fallbackPalettes[Int(hashAcc) % fallbackPalettes.count]
        return LiveStationEmblem(
            colorStart: palette.0,
            colorEnd: palette.1,
            accentColor: 0xFFFFFFFF,
            topLine: channel.group.count <= 4 ? channel.group : "LIVE",
            mainText: short,
            categoryLabel: channel.group
        )
    }

    // MARK: - Internal Helpers

    private static func resolveLogoUrl(
        _ explicitLogo: String,
        canonicalKey: String,
        cleanName: String,
        rawName: String,
        logoByCanonical: [String: String],
        logoTemplate: String
    ) -> String {
        let trimmed = explicitLogo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let matched = logoByCanonical[canonicalKey], !matched.isEmpty { return matched }
        let tpl = logoTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tpl.isEmpty,
              tpl.lowercased().hasPrefix("http://") || tpl.lowercased().hasPrefix("https://")
        else { return "" }
        let token = cleanName.isEmpty ? rawName.trimmingCharacters(in: .whitespacesAndNewlines) : cleanName
        let candidate = tpl
            .replacingOccurrences(of: "{name}", with: encodeUrlComponent(token))
            .replacingOccurrences(of: "{raw}", with: encodeUrlComponent(rawName.trimmingCharacters(in: .whitespacesAndNewlines)))
            .replacingOccurrences(of: "{key}", with: encodeUrlComponent(canonicalKey))
        if let u = URL(string: candidate),
           let scheme = u.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = u.host, !host.isEmpty
        {
            return u.absoluteString
        }
        return ""
    }

    private static func encodeUrlComponent(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/ ")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func streamSignature(_ ep: CmsEpisode) -> String {
        let sortedHeaders = ep.headers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return "\(ep.url)|\(sortedHeaders)"
    }

    private static func betterHealth(_ a: LiveStreamHealth, _ b: LiveStreamHealth) -> LiveStreamHealth {
        a.sortRank <= b.sortRank ? a : b
    }

    private static func minOptional(_ a: Int?, _ b: Int?) -> Int? {
        switch (a, b) {
        case (nil, let r): return r
        case (let l, nil): return l
        case (let l?, let r?): return min(l, r)
        }
    }

    private static func sumOptional(_ a: Int?, _ b: Int?) -> Int? {
        if a == nil && b == nil { return nil }
        return (a ?? 0) + (b ?? 0)
    }

    private static func qualityRank(_ badge: String) -> Int {
        switch badge {
        case "8K": return 4
        case "4K": return 3
        case "高帧": return 2
        case "HD": return 1
        default: return 0
        }
    }

    private static func betterQualityBadge(_ a: String, _ b: String) -> String {
        qualityRank(a) >= qualityRank(b) ? a : b
    }

    private static func cctvSortKey(_ name: String) -> Int {
        let upper = name.uppercased()
        if let m = firstMatch(cctvDigitRe, in: upper),
           let numStr = captureGroup(m, 1, in: upper),
           let numPart = Int(numStr)
        {
            let plus = captureGroup(m, 2, in: upper) != nil ? 1 : 0
            return numPart * 10 + plus
        }
        if let m = firstMatch(cnCctvKeyRe, in: name),
           let numStr = captureGroup(m, 1, in: name),
           let numPart = SeriesScraperService.parseChineseInt(numStr)
        {
            let plus = captureGroup(m, 2, in: name) != nil ? 1 : 0
            return numPart * 10 + plus
        }
        if upper.contains("4K") { return 900 }
        if upper.contains("8K") { return 901 }
        if upper.contains("CGTN") { return 950 }
        return 999
    }

    private static func sortChannelsInGroup(groupName: String, channels: [LiveChannel]) -> [LiveChannel] {
        if groupName == "央视" {
            return channels.sorted { a, b in
                let ka = cctvSortKey(a.name)
                let kb = cctvSortKey(b.name)
                if ka != kb { return ka < kb }
                return compareHealthThenLatency(a, b)
            }
        }
        let hasAnyProbed = channels.contains { $0.health != .unknown }
        if hasAnyProbed {
            return channels.sorted(by: compareHealthThenLatency)
        }
        return channels
    }

    private static func compareHealthThenLatency(_ a: LiveChannel, _ b: LiveChannel) -> Bool {
        if a.health.sortRank != b.health.sortRank {
            return a.health.sortRank < b.health.sortRank
        }
        let la = a.latencyMs ?? 999_999
        let lb = b.latencyMs ?? 999_999
        if la != lb { return la < lb }
        return a.name < b.name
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

// MARK: - LiveStreamProber

/// Bounded-concurrency live stream connectivity & latency prober.
/// Uses `Range: bytes=0-2047` GET peek (rejecting HTTP 200 HTML error pages),
/// classifies 5-tier health (`fast <= 550ms`, `smooth <= 1600ms`, `slow > 1600ms`,
/// `unreachable`), reorders backup URLs fastest-first, and streams progress updates.
public final class LiveStreamProber: @unchecked Sendable {
    public static let defaultLiveUserAgent = "okhttp/4.12.0"

    public typealias StreamProbeHandler = @Sendable (CmsEpisode, TimeInterval) async -> LiveStreamProbeResult

    private init() {}

    /// Pure deterministic evaluator classifying an HTTP probe response sample.
    /// Rejects HTTP 200 HTML error pages (`<!doctype` / `<html` / `text/html`) when payload
    /// is neither `#EXTM3U` nor recognized binary media (MPEG-TS, FLV, MP4, Matroska).
    public static func evaluateSample(
        url: String,
        statusCode: Int,
        contentType: String?,
        sample: Data,
        latencyMs: Int
    ) -> LiveStreamProbeResult {
        guard (200...299).contains(statusCode), !sample.isEmpty else {
            return LiveStreamProbeResult(
                url: url,
                reachable: false,
                statusCode: statusCode,
                health: .unreachable
            )
        }

        let mime = (contentType ?? "").lowercased()
        let bytes = [UInt8](sample.prefix(2048))
        let looksLikeBinaryStream = isRecognizedBinaryStream(bytes)
        let textHead = String(decoding: bytes.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerHead = textHead.lowercased()
        let pathLower = URL(string: url)?.path.lowercased() ?? url.lowercased()

        let isHls = textHead.hasPrefix("#EXTM3U")
            || mime.contains("mpegurl")
            || pathLower.hasSuffix(".m3u8")

        let looksLikeHtmlError = !isHls
            && !looksLikeBinaryStream
            && (mime.contains("html")
                || lowerHead.hasPrefix("<!doctype")
                || lowerHead.hasPrefix("<html"))

        if looksLikeHtmlError {
            return LiveStreamProbeResult(
                url: url,
                reachable: false,
                statusCode: statusCode,
                health: .unreachable
            )
        }

        let clampedMs = min(max(latencyMs, 1), 60_000)
        return LiveStreamProbeResult(
            url: url,
            reachable: true,
            latencyMs: clampedMs,
            statusCode: statusCode,
            isHls: isHls,
            health: LiveStreamProbeResult.healthFromLatency(clampedMs)
        )
    }

    private static func isRecognizedBinaryStream(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 4 else { return false }
        // MPEG-TS sync byte (0x47), optionally repeated at 188-byte packet stride
        if bytes[0] == 0x47 && (bytes.count < 189 || bytes[188] == 0x47) { return true }
        // FLV signature ("FLV")
        if bytes[0] == 0x46 && bytes[1] == 0x4C && bytes[2] == 0x56 { return true }
        // MP4 / fMP4 box header ("ftyp" / "moov" / "moof" / "styp" at offset 4)
        if bytes.count >= 8 {
            let box = String(bytes: bytes[4..<8], encoding: .ascii)
            if box == "ftyp" || box == "moov" || box == "moof" || box == "styp" {
                return true
            }
        }
        // Matroska / WebM EBML header (1A 45 DF A3)
        if bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3 { return true }
        return false
    }

    /// Probes a single stream endpoint (HTTP/HTTPS `Range: bytes=0-2047` peek, or TCP connect for RTMP/RTSP).
    public static func probeStream(
        _ stream: CmsEpisode,
        timeout: TimeInterval = 3.2,
        session: URLSession? = nil
    ) async -> LiveStreamProbeResult {
        if Task.isCancelled {
            return LiveStreamProbeResult(url: stream.url, reachable: false, health: .unreachable)
        }
        let trimmed = stream.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty
        else {
            return LiveStreamProbeResult(url: stream.url, reachable: false, health: .unreachable)
        }

        if scheme == "rtmp" || scheme == "rtmps" || scheme == "rtsp" || scheme == "rtsps" {
            let defaultPort: UInt16 = (scheme == "rtsp" || scheme == "rtsps") ? 554 : 1935
            let portVal = UInt16(clamping: url.port ?? Int(defaultPort))
            return await probeTcpReachability(
                url: stream.url,
                host: host,
                port: portVal,
                timeout: timeout
            )
        }

        guard scheme == "http" || scheme == "https" else {
            return LiveStreamProbeResult(url: stream.url, reachable: false, health: .unreachable)
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"
        var hasUa = false
        for (k, v) in stream.headers {
            let lower = k.lowercased()
            if lower == "host" || lower == "content-length" || lower == "connection" || lower == "range" {
                continue
            }
            if lower == "user-agent" { hasUa = true }
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !hasUa {
            req.setValue(defaultLiveUserAgent, forHTTPHeaderField: "User-Agent")
        }
        req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("close", forHTTPHeaderField: "Connection")

        let startNs = DispatchTime.now().uptimeNanoseconds

        if let customSession = session {
            do {
                let (data, resp) = try await customSession.marcoData(for: req)
                let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000)
                let http = resp as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let contentType = http?.value(forHTTPHeaderField: "Content-Type")
                return evaluateSample(
                    url: stream.url,
                    statusCode: status,
                    contentType: contentType,
                    sample: Data(data.prefix(2048)),
                    latencyMs: elapsedMs
                )
            } catch {
                return LiveStreamProbeResult(url: stream.url, reachable: false, health: .unreachable)
            }
        }

        return await probeHttpStreamPeek(
            urlString: stream.url,
            request: req,
            timeout: timeout,
            startNs: startNs
        )
    }

    /// Concurrently probes every channel in `groups`, reorders backup URLs fastest-first,
    /// updates channel `health`/`latencyMs`/`reachableCount`, regroups dead channels into
    /// `"失效频道"`, and emits live `LiveProbeProgress` updates.
    public static func probeAndOrganize(
        _ groups: [LiveGroup],
        concurrency: Int = 8,
        timeout: TimeInterval = 3.2,
        maxLinesPerChannel: Int = 4,
        autoCategorize: Bool = true,
        logoTemplate: String = "",
        session: URLSession? = nil,
        probeHandler: StreamProbeHandler? = nil,
        onProgress: (@Sendable (LiveProbeProgress) -> Void)? = nil
    ) async -> [LiveGroup] {
        let flat: [LiveChannel] = groups.flatMap(\.channels)
        guard !flat.isEmpty else { return [] }

        let workerCount = min(max(concurrency, 1), 16)
        let probeFn: StreamProbeHandler = probeHandler ?? { ep, t in
            await probeStream(ep, timeout: t, session: session)
        }

        let coordinator = LiveProbeCoordinator(channels: flat)

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workerCount {
                group.addTask {
                    while !Task.isCancelled {
                        guard let (idx, ch) = await coordinator.nextChannel() else { return }
                        let lines = ch.episodes
                        let probeLimit = min(lines.count, max(1, maxLinesPerChannel))
                        var scored: [(ep: CmsEpisode, res: LiveStreamProbeResult)] = []
                        scored.reserveCapacity(probeLimit)

                        for i in 0..<probeLimit {
                            if Task.isCancelled { return }
                            let res = await coordinator.probeCached(
                                episode: lines[i],
                                timeout: timeout,
                                probeFn: probeFn
                            )
                            scored.append((ep: lines[i], res: res))
                        }

                        let unprobed = lines.count > probeLimit ? Array(lines[probeLimit...]) : []
                        let reachableLines = scored
                            .filter { $0.res.reachable }
                            .sorted { ($0.res.latencyMs ?? 999_999) < ($1.res.latencyMs ?? 999_999) }
                        let deadLines = scored.filter { !$0.res.reachable }

                        var reordered: [CmsEpisode] = []
                        reordered.reserveCapacity(lines.count)
                        for (i, item) in reachableLines.enumerated() {
                            let label = item.res.latencyMs.map { "线路 \(i + 1) (\($0)ms)" } ?? "线路 \(i + 1)"
                            reordered.append(CmsEpisode(name: label, url: item.ep.url, headers: item.ep.headers))
                        }
                        for (i, ep) in unprobed.enumerated() {
                            reordered.append(
                                CmsEpisode(name: "线路 \(reachableLines.count + i + 1)", url: ep.url, headers: ep.headers)
                            )
                        }
                        for (i, item) in deadLines.enumerated() {
                            reordered.append(
                                CmsEpisode(
                                    name: "线路 \(reachableLines.count + unprobed.count + i + 1) (不可用)",
                                    url: item.ep.url,
                                    headers: item.ep.headers
                                )
                            )
                        }

                        let isReachable = !reachableLines.isEmpty
                        let bestLatency = isReachable ? reachableLines[0].res.latencyMs : nil
                        let health: LiveStreamHealth = isReachable
                            ? (bestLatency.map { LiveStreamProbeResult.healthFromLatency($0) } ?? .smooth)
                            : .unreachable

                        let targetGroup: String
                        if isReachable {
                            if autoCategorize || ch.group == LiveChannelOrganizer.failedGroupName {
                                var temp = ch
                                if temp.group == LiveChannelOrganizer.failedGroupName { temp.group = "" }
                                targetGroup = LiveChannelOrganizer.classifyChannel(temp, forceAuto: true)
                            } else {
                                targetGroup = ch.group
                            }
                        } else {
                            targetGroup = LiveChannelOrganizer.failedGroupName
                        }

                        var updatedCh = ch
                        updatedCh.group = targetGroup
                        updatedCh.urls = reordered.map(\.url)
                        updatedCh.streams = reordered
                        updatedCh.health = health
                        updatedCh.latencyMs = bestLatency
                        updatedCh.reachableCount = reachableLines.count

                        let progress = await coordinator.recordResult(
                            index: idx,
                            channel: updatedCh,
                            reachable: isReachable
                        )
                        onProgress?(progress)
                    }
                }
            }
        }

        let resolvedChannels = await coordinator.resolvedChannels()
        return LiveChannelOrganizer.organize(
            [LiveGroup(name: "", channels: resolvedChannels)],
            autoCategorize: false,
            mergeDuplicates: false,
            logoTemplate: logoTemplate
        )
    }

    // MARK: - Streaming HTTP Peek & TCP Probe Internals

    private static func probeTcpReachability(
        url: String,
        host: String,
        port: UInt16,
        timeout: TimeInterval
    ) async -> LiveStreamProbeResult {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return LiveStreamProbeResult(url: url, reachable: false, health: .unreachable)
        }
        let startNs = DispatchTime.now().uptimeNanoseconds
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.pilipala.marcomovie.live.tcpprobe")
        let once = MarcoOnceFlag()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<LiveStreamProbeResult, Never>) in
                let finish: @Sendable (LiveStreamProbeResult) -> Void = { result in
                    if once.tryClaim() {
                        connection.cancel()
                        continuation.resume(returning: result)
                    }
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
                        finish(
                            LiveStreamProbeResult(
                                url: url,
                                reachable: true,
                                latencyMs: ms,
                                health: LiveStreamProbeResult.healthFromLatency(ms)
                            )
                        )
                    case .failed, .cancelled:
                        finish(LiveStreamProbeResult(url: url, reachable: false, health: .unreachable))
                    default:
                        break
                    }
                }

                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) {
                    finish(LiveStreamProbeResult(url: url, reachable: false, health: .unreachable))
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private static func probeHttpStreamPeek(
        urlString: String,
        request: URLRequest,
        timeout: TimeInterval,
        startNs: UInt64
    ) async -> LiveStreamProbeResult {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        cfg.httpShouldSetCookies = false

        let delegate = LiveHttpPeekDelegate(urlString: urlString, startNs: startNs)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<LiveStreamProbeResult, Never>) in
                delegate.attach(continuation: continuation, session: session, task: task)
                task.resume()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                    delegate.finishTimeout()
                }
            }
        } onCancel: {
            delegate.finishCancelled()
        }
    }
}

private final class LiveHttpPeekDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let urlString: String
    private let startNs: UInt64
    private let lock = NSLock()
    private let once = MarcoOnceFlag()

    private var continuation: CheckedContinuation<LiveStreamProbeResult, Never>?
    private weak var session: URLSession?
    private weak var task: URLSessionDataTask?
    private var statusCode: Int = 0
    private var contentType: String?
    private var sample = Data()

    init(urlString: String, startNs: UInt64) {
        self.urlString = urlString
        self.startNs = startNs
    }

    func attach(
        continuation: CheckedContinuation<LiveStreamProbeResult, Never>,
        session: URLSession,
        task: URLSessionDataTask
    ) {
        lock.lock()
        self.continuation = continuation
        self.session = session
        self.task = task
        lock.unlock()
    }

    func finishTimeout() {
        complete(with: LiveStreamProbeResult(url: urlString, reachable: false, health: .unreachable))
    }

    func finishCancelled() {
        complete(with: LiveStreamProbeResult(url: urlString, reachable: false, health: .unreachable))
    }

    private func complete(with result: LiveStreamProbeResult) {
        guard once.tryClaim() else { return }
        lock.lock()
        let cont = continuation
        let sess = session
        continuation = nil
        session = nil
        task = nil
        lock.unlock()
        sess?.invalidateAndCancel()
        cont?.resume(returning: result)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let ct = http?.value(forHTTPHeaderField: "Content-Type")
        lock.lock()
        statusCode = code
        contentType = ct
        lock.unlock()

        if !(200...299).contains(code) {
            completionHandler(.cancel)
            complete(
                with: LiveStreamProbeResult(
                    url: urlString,
                    reachable: false,
                    statusCode: code,
                    health: .unreachable
                )
            )
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if sample.count < 2048 {
            let remain = 2048 - sample.count
            sample.append(data.prefix(remain))
        }
        let ready = sample.count >= 64
        let snapSample = sample
        let snapStatus = statusCode
        let snapCt = contentType
        lock.unlock()

        if ready {
            let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000)
            let res = LiveStreamProber.evaluateSample(
                url: urlString,
                statusCode: snapStatus,
                contentType: snapCt,
                sample: snapSample,
                latencyMs: elapsedMs
            )
            complete(with: res)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let snapSample = sample
        let snapStatus = statusCode
        let snapCt = contentType
        lock.unlock()

        if snapSample.isEmpty {
            complete(
                with: LiveStreamProbeResult(
                    url: urlString,
                    reachable: false,
                    statusCode: snapStatus > 0 ? snapStatus : nil,
                    health: .unreachable
                )
            )
            return
        }
        let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000)
        let res = LiveStreamProber.evaluateSample(
            url: urlString,
            statusCode: snapStatus,
            contentType: snapCt,
            sample: snapSample,
            latencyMs: elapsedMs
        )
        complete(with: res)
    }
}

private actor LiveProbeCoordinator {
    private let channels: [LiveChannel]
    private var nextIdx = 0
    private var updated: [LiveChannel?]
    private var completedChannels = 0
    private var reachableChannels = 0
    private var unreachableChannels = 0
    private var urlTasks: [String: Task<LiveStreamProbeResult, Never>] = [:]

    init(channels: [LiveChannel]) {
        self.channels = channels
        self.updated = Array(repeating: nil, count: channels.count)
    }

    func nextChannel() -> (Int, LiveChannel)? {
        guard nextIdx < channels.count else { return nil }
        let idx = nextIdx
        nextIdx += 1
        return (idx, channels[idx])
    }

    func probeCached(
        episode: CmsEpisode,
        timeout: TimeInterval,
        probeFn: @escaping LiveStreamProber.StreamProbeHandler
    ) async -> LiveStreamProbeResult {
        let sortedHeaders = episode.headers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let key = "\(episode.url)|\(sortedHeaders)"
        if let existing = urlTasks[key] {
            return await existing.value
        }
        let task = Task<LiveStreamProbeResult, Never> {
            await probeFn(episode, timeout)
        }
        urlTasks[key] = task
        return await task.value
    }

    func recordResult(index: Int, channel: LiveChannel, reachable: Bool) -> LiveProbeProgress {
        updated[index] = channel
        completedChannels += 1
        if reachable {
            reachableChannels += 1
        } else {
            unreachableChannels += 1
        }
        return LiveProbeProgress(
            completedChannels: completedChannels,
            totalChannels: channels.count,
            reachableChannels: reachableChannels,
            unreachableChannels: unreachableChannels
        )
    }

    func resolvedChannels() -> [LiveChannel] {
        var out: [LiveChannel] = []
        out.reserveCapacity(channels.count)
        for i in 0..<channels.count {
            out.append(updated[i] ?? channels[i])
        }
        return out
    }
}
