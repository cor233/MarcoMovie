// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Descriptor for a curated metadata-only discovery module on the iOS Discover / Home screens.
/// Security & compliance boundary: NEVER embeds playable media stream URLs — only public
/// metadata (titles, ratings, years, posters) resolved against the user's own added sources.
public struct CuratedModuleSpec: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let badgeText: String
    public let accentHex: UInt32
    public let liveUrlString: String
    public let referer: String
    public let wave: Int
    public let seedItems: [CmsVideo]

    public init(
        id: String,
        title: String,
        subtitle: String,
        badgeText: String,
        accentHex: UInt32,
        liveUrlString: String,
        referer: String,
        wave: Int,
        seedItems: [CmsVideo]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.accentHex = accentHex
        self.liveUrlString = liveUrlString
        self.referer = referer
        self.wave = wave
        self.seedItems = seedItems
    }
}

private final class CuratedDiscoveryStateBox: @unchecked Sendable {
    struct CachedEntry {
        let fetchedAt: Date
        let items: [CmsVideo]
    }

    let lock = NSLock()
    var cache: [String: CachedEntry] = [:]
    var backdropById: [String: String] = [:]
    var genreById: [String: String] = [:]
    var diskWarmed: Bool = false
    private var doubanSession: URLSession
    private var transitionToken: UUID?

    init() {
        self.doubanSession = Self.makeDoubanSession()
        self.transitionToken = NetworkPathTransitionCoordinator.shared.registerTransitionHandler { [weak self] _ in
            self?.rotateNetworkSessions()
        }
    }

    deinit {
        if let token = transitionToken {
            NetworkPathTransitionCoordinator.shared.unregisterTransitionHandler(token)
        }
        lock.lock()
        let current = doubanSession
        lock.unlock()
        current.invalidateAndCancel()
    }

    private static func makeDoubanSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .onlyFromMainDocumentDomain
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }

    func currentDoubanSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        return doubanSession
    }

    func rotateNetworkSessions() {
        lock.lock()
        let old = doubanSession
        doubanSession = Self.makeDoubanSession()
        lock.unlock()
        old.marcoCancelTasksAndGracefullyInvalidate()
    }

    func reset() {
        lock.lock()
        cache.removeAll()
        backdropById.removeAll()
        genreById.removeAll()
        diskWarmed = false
        lock.unlock()
    }
}

/// Deterministic franchise attribution engine for curated studio shelves (`dc`, `marvel`, `disney`).
/// Enforces:
/// - `dc`: 100% rejects Marvel / Sony-Marvel & Douban tag-pollution (`名侦探柯南`, `导演剪辑`, `华盛顿`)
///   and strictly requires a verified DC Universe allowlist match.
/// - `marvel`: 100% rejects DC titles; allows Marvel Studios + Sony/MCU Spider-Man & Spider-Verse.
/// - `disney`: 100% rejects DC titles; allows Disney Animation / Live Action / Pixar / Star Wars
///   plus non-exclusive dual attribution for Spider-Man & Marvel Studios flagship titles.
public enum FranchiseAttributionEngine {
    public enum AttributionVerdict: Equatable, Sendable {
        case allow
        case reject(reason: String)
    }

    private struct NormalizedForms {
        let spaced: String
        let compact: String
    }

    // MARK: - Normalized Allowlists & Exclusion Lists

    private static let nonDcFalsePositivePhrases: [String] = [
        "超人总动员", "一拳超人", "面包超人", "咸蛋超人", "假面超人", "超人高校", "超人特工队",
        "小丑回魂", "泰坦尼克", "泰坦陨落", "海王星", "超级女声", "超能陆战队",
        "remember the titans", "clash of the titans", "wrath of the titans", "attack on titan",
        "penguins of madagascar", "the penguins of madagascar", "happy feet",
        "mr popper s penguins", "jack sparrow", "captain jack sparrow",
        "名侦探柯南", "detective conan", "华盛顿", "washington dc", "washington d c",
    ]

    private static let dcPollutionTokens: [String] = [
        "名侦探柯南", "detectiveconan", "导演剪辑", "华盛顿", "washingtondc",
    ]

    private static let dcCjkTokens: [String] = [
        "小丑", "蝙蝠侠", "黑暗骑士", "超人", "正义联盟", "神奇女侠", "海王", "企鹅人",
        "闪电侠", "守望者", "自杀小队", "x特遣队", "沙赞", "黑亚当", "和平使者", "哥谭",
        "睡魔", "康斯坦丁", "地狱神探", "绿箭侠", "泰坦", "末日巡逻队", "超女", "超级少女",
        "蓝甲虫", "路西法", "v字仇杀队", "猛禽小队", "沼泽怪物", "逐星女", "生物突击队",
        "绿灯侠", "钢铁之躯", "猫女", "超人与露易丝", "少年正义联盟", "蝙蝠女侠",
        "哈莉奎茵", "小丑女", "红头罩", "阿卡姆", "正义协会", "正义黎明", "超人前传",
        "达克赛德", "夜翼", "蝙蝠少女",
    ]

    private static let dcAsciiPhrases: [String] = [
        "dark knight", "justice league", "wonder woman", "the penguin", "the flash",
        "suicide squad", "black adam", "green arrow", "teen titans", "doom patrol",
        "blue beetle", "v for vendetta", "birds of prey", "swamp thing", "creature commandos",
        "green lantern", "man of steel", "superman and lois", "superman lois", "young justice",
        "harley quinn", "the batman", "gotham knights", "dc universe", "dc comics", "dc studios",
    ]

    private static let dcAsciiWords: [String] = [
        "joker", "batman", "superman", "aquaman", "penguin", "flashpoint", "watchmen",
        "shazam", "peacemaker", "gotham", "sandman", "constantine", "arrow", "titans",
        "supergirl", "lucifer", "stargirl", "catwoman", "batwoman", "batgirl", "smallville",
        "krypton", "dceu", "dcu",
    ]

    private static let spiderManCjkTokens: [String] = [
        "蜘蛛侠", "蜘蛛夫人", "平行宇宙", "纵横宇宙", "超越宇宙", "友好邻居蜘蛛侠",
        "超凡蜘蛛侠", "英雄归来", "英雄远征", "英雄无归", "暗影蜘蛛侠", "格温蜘蛛",
    ]

    private static let spiderManAsciiPhrases: [String] = [
        "spider man", "spider verse", "spider woman", "madame web",
        "friendly neighborhood spider", "into the spider", "across the spider",
        "beyond the spider", "far from home", "no way home",
    ]

    private static let spiderManAsciiWords: [String] = [
        "spiderman", "spiderverse", "homecoming",
    ]

    private static let marvelCjkTokens: [String] = [
        "漫威", "毒液", "蜘蛛侠", "复仇者联盟", "复联", "死侍", "金刚狼", "x战警",
        "洛基", "钢铁侠", "雷神", "美国队长", "美队", "奇异博士", "黑豹", "银河护卫队",
        "银护", "蚁人", "黄蜂女", "惊奇队长", "惊奇少女", "尚气", "黑寡妇", "鹰眼",
        "猩红女巫", "旺达幻视", "旺达与幻视", "月光骑士", "猎鹰与冬兵", "永恒族",
        "莫比亚斯", "猎人克莱文", "蜘蛛夫人", "神奇四侠", "夜魔侠", "超胆侠", "惩罚者",
        "雷霆特攻队", "无敌浩克", "绿巨人", "女浩克", "秘密入侵", "阿加莎", "神盾局特工",
        "特工卡特", "刀锋战士", "恶灵骑士", "捍卫者联盟", "新变种人", "暗夜狼人",
        "钢铁之心", "瓦坎达万岁", "量子狂潮", "疯狂多元宇宙", "终局之战", "无限战争",
        "奥创纪元", "冬日战士", "诸神黄昏", "爱与雷霆", "英雄内战", "惊奇联盟", "漫威丧尸",
    ]

    private static let marvelAsciiPhrases: [String] = [
        "spider man", "x men", "iron man", "captain america", "doctor strange",
        "black panther", "guardians of the galaxy", "ant man", "captain marvel",
        "ms marvel", "shang chi", "black widow", "scarlet witch", "moon knight",
        "falcon and the winter soldier", "kraven the hunter", "madame web",
        "fantastic four", "incredible hulk", "she hulk", "secret invasion",
        "agatha all along", "agents of s h i e l d", "agent carter", "jessica jones",
        "luke cage", "iron fist", "the defenders", "new mutants", "ghost rider",
        "werewolf by night", "wakanda forever", "multiverse of madness",
        "infinity war", "age of ultron", "love and thunder", "winter soldier",
        "marvel studios", "marvel comics",
    ]

    private static let marvelAsciiWords: [String] = [
        "venom", "spiderman", "avengers", "deadpool", "wolverine", "xmen", "loki",
        "ironman", "thor", "antman", "marvel", "mcu", "hawkeye", "wandavision",
        "eternals", "morbius", "daredevil", "punisher", "thunderbolts", "hulk",
        "ironheart", "quantumania", "endgame", "ragnarok",
    ]

    private static let disneyPixarStarWarsCjkTokens: [String] = [
        "迪士尼", "迪斯尼", "皮克斯", "疯狂动物城", "寻梦环游记", "头脑特工队",
        "机器人总动员", "瓦力", "心灵奇旅", "冰雪奇缘", "飞屋环游记", "加勒比海盗",
        "玩具总动员", "海底总动员", "超人总动员", "怪兽电力公司", "怪兽大学",
        "赛车总动员", "美食总动员", "料理鼠王", "勇敢传说", "无敌破坏王", "超能陆战队",
        "海洋奇缘", "魔法满屋", "青春变形记", "夏日友晴天", "疯狂元素城", "星愿",
        "狮子王", "美女与野兽", "阿拉丁", "花木兰", "白雪公主", "灰姑娘", "睡美人",
        "小美人鱼", "长发公主", "魔发奇缘", "爱丽丝梦游仙境", "沉睡魔咒", "黑白魔女库伊拉",
        "丛林奇航", "奇幻森林", "小飞象", "小鹿斑比", "小飞侠", "彼得潘", "小熊维尼",
        "星际宝贝", "史迪奇", "熊的传说", "星银岛", "亚特兰蒂斯", "钟楼怪人", "大力士",
        "风中奇缘", "猫儿历险记", "101忠狗", "小姐与流浪汉", "匹诺曹", "木偶奇遇记",
        "幻想曲", "森林王子", "寻龙传说", "奇异世界", "光年正传", "12的魔法", "恐龙当家",
        "虫虫危机", "地球特派员", "星球大战", "曼达洛人", "安多", "阿索卡", "欧比旺",
        "波巴费特", "侠盗一号", "游侠索罗", "克隆人战争", "绝地", "星战", "阿凡达",
        "国家宝藏", "纳尼亚传奇", "创战纪", "明日世界", "歌舞青春", "公主日记",
        "波西杰克逊", "冰川时代", "里约大冒险", "卢卡斯影业", "皮克斯动画",
    ]

    private static let disneyPixarStarWarsAsciiPhrases: [String] = [
        "star wars", "inside out", "wall e", "pirates of the caribbean", "toy story",
        "finding nemo", "finding dory", "the incredibles", "monsters inc", "monsters university",
        "wreck it ralph", "ralph breaks the internet", "big hero 6", "turning red",
        "lion king", "beauty and the beast", "snow white", "sleeping beauty",
        "little mermaid", "alice in wonderland", "jungle cruise", "jungle book",
        "peter pan", "winnie the pooh", "lilo and stitch", "lilo stitch",
        "raya and the last dragon", "strange world", "good dinosaur", "a bug s life",
        "obi wan", "book of boba fett", "rogue one", "clone wars", "national treasure",
        "tron legacy", "high school musical", "princess diaries", "percy jackson",
        "ice age", "walt disney",
    ]

    private static let disneyPixarStarWarsAsciiWords: [String] = [
        "disney", "pixar", "zootopia", "coco", "walle", "frozen", "incredibles",
        "ratatouille", "moana", "encanto", "elemental", "aladdin", "mulan",
        "cinderella", "tangled", "maleficent", "cruella", "dumbo", "bambi",
        "lightyear", "onward", "elio", "mandalorian", "andor", "ahsoka",
        "jedi", "avatar", "narnia", "lucasfilm",
    ]

    // MARK: - Public Evaluation & Predicates

    public static func evaluate(
        title: String,
        originalTitle: String = "",
        subtitle: String = "",
        intro: String = "",
        forModule moduleId: String
    ) -> AttributionVerdict {
        let mod = moduleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let titleCombined = [title, originalTitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !titleCombined.isEmpty else {
            return .reject(reason: "empty_title")
        }

        switch mod {
        case "dc":
            let titleForms = normalizeForms(titleCombined)
            let metaCombined = [titleCombined, subtitle]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let metaForms = normalizeForms(metaCombined)

            // 1. 100% REJECT any Marvel / Sony-Marvel / Spider-Man title
            if isMarvelTitleForms(titleForms) || isSpiderManTitleForms(titleForms) {
                return .reject(reason: "marvel_title_in_dc_module")
            }
            // 2. 100% REJECT known non-DC tag pollution (`名侦探柯南`, `detective conan`, `导演剪辑`, `华盛顿`)
            for pollution in dcPollutionTokens {
                if titleForms.compact.contains(pollution) || metaForms.compact.contains(pollution) {
                    return .reject(reason: "non_dc_pollution:\(pollution)")
                }
            }
            // 3. ONLY ALLOW titles verified against the comprehensive DC Universe positive allowlist
            if isDcTitleForms(titleForms) {
                return .allow
            }
            return .reject(reason: "unverified_non_dc_title")

        case "marvel":
            let titleForms = normalizeForms(titleCombined)
            // 1. 100% REJECT any DC title
            if isDcTitleForms(titleForms) {
                return .reject(reason: "dc_title_in_marvel_module")
            }
            // 2. ALLOW Marvel Studios + Sony/MCU Spider-Man & Spider-Verse
            if isMarvelTitleForms(titleForms) || isSpiderManTitleForms(titleForms) {
                return .allow
            }
            let contextForms = normalizeForms("\(subtitle) \(intro)")
            if hasExplicitMarvelStudioTag(contextForms) {
                return .allow
            }
            return .reject(reason: "non_marvel_title_in_marvel_module")

        case "disney":
            let titleForms = normalizeForms(titleCombined)
            // 1. 100% REJECT any DC title
            if isDcTitleForms(titleForms) {
                return .reject(reason: "dc_title_in_disney_module")
            }
            // 2. Non-exclusive dual attribution: Disney/Pixar/Star Wars + Spider-Man + Marvel Studios
            if isDisneyOrPixarOrStarWarsTitleForms(titleForms)
                || isSpiderManTitleForms(titleForms)
                || isMarvelTitleForms(titleForms)
            {
                return .allow
            }
            let contextForms = normalizeForms("\(subtitle) \(intro)")
            if hasExplicitDisneyOrMarvelStudioTag(contextForms) {
                return .allow
            }
            return .reject(reason: "non_disney_title_in_disney_module")

        default:
            return .allow
        }
    }

    public static func filterItems(_ items: [CmsVideo], forModule moduleId: String) -> [CmsVideo] {
        items.filter { item in
            let subtitle = [item.tag, item.remarks, item.area]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " / ")
            return evaluate(
                title: item.title,
                originalTitle: "",
                subtitle: subtitle,
                intro: item.description,
                forModule: moduleId
            ) == .allow
        }
    }

    public static func isDcTitle(_ normalized: String) -> Bool {
        isDcTitleForms(normalizeForms(normalized))
    }

    public static func isMarvelTitle(_ normalized: String) -> Bool {
        isMarvelTitleForms(normalizeForms(normalized))
    }

    public static func isSpiderManTitle(_ normalized: String) -> Bool {
        isSpiderManTitleForms(normalizeForms(normalized))
    }

    public static func isDisneyOrPixarOrStarWarsTitle(_ normalized: String) -> Bool {
        isDisneyOrPixarOrStarWarsTitleForms(normalizeForms(normalized))
    }

    // MARK: - Private Normalization & Matching Helpers

    private static func normalizeForms(_ raw: String) -> NormalizedForms {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return NormalizedForms(spaced: "", compact: "")
        }

        let simplified = trimmed.applyingTransform(
            StringTransform(rawValue: "Traditional-Simplified"),
            reverse: false
        ) ?? trimmed

        var spacedScalars = String.UnicodeScalarView()
        var compactScalars = String.UnicodeScalarView()
        spacedScalars.reserveCapacity(simplified.unicodeScalars.count)
        compactScalars.reserveCapacity(simplified.unicodeScalars.count)

        var lastWasSpace = true
        for rawScalar in simplified.unicodeScalars {
            let v = rawScalar.value
            if v == 0x200B || v == 0x200C || v == 0x200D || v == 0x2060 || v == 0xFEFF || v == 0x00AD {
                continue
            }
            let scalar: UnicodeScalar
            if v >= 0xFF01 && v <= 0xFF5E, let mapped = UnicodeScalar(v - 0xFEE0) {
                scalar = mapped
            } else if v == 0x3000 || v == 0x00A0 {
                scalar = " "
            } else {
                scalar = rawScalar
            }

            let isAsciiAlphaNum = (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
            let isCjk = (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
                || (scalar.value >= 0x3400 && scalar.value <= 0x4DBF)
                || (scalar.value >= 0xF900 && scalar.value <= 0xFAFF)

            if isAsciiAlphaNum || isCjk {
                let lowerScalar: UnicodeScalar
                if scalar.value >= 0x41 && scalar.value <= 0x5A,
                   let mapped = UnicodeScalar(scalar.value + 32)
                {
                    lowerScalar = mapped
                } else {
                    lowerScalar = scalar
                }
                spacedScalars.append(lowerScalar)
                compactScalars.append(lowerScalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                spacedScalars.append(" ")
                lastWasSpace = true
            }
        }

        let spaced = String(spacedScalars).trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = String(compactScalars)
        return NormalizedForms(spaced: spaced, compact: compact)
    }

    private static func containsAsciiWord(_ spaced: String, word: String) -> Bool {
        guard !spaced.isEmpty, !word.isEmpty else { return false }
        var searchStart = spaced.startIndex
        while searchStart < spaced.endIndex,
              let range = spaced.range(of: word, range: searchStart..<spaced.endIndex)
        {
            let leftOk: Bool
            if range.lowerBound == spaced.startIndex {
                leftOk = true
            } else {
                let prev = spaced[spaced.index(before: range.lowerBound)]
                leftOk = !(prev.isASCII && (prev.isLetter || prev.isNumber))
            }
            let rightOk: Bool
            if range.upperBound == spaced.endIndex {
                rightOk = true
            } else {
                let next = spaced[range.upperBound]
                rightOk = !(next.isASCII && (next.isLetter || next.isNumber))
            }
            if leftOk && rightOk {
                return true
            }
            searchStart = spaced.index(after: range.lowerBound)
        }
        return false
    }

    private static func containsAsciiPhrase(_ forms: NormalizedForms, phrase: String) -> Bool {
        if containsAsciiWord(forms.spaced, word: phrase) {
            return true
        }
        let compactPhrase = phrase.replacingOccurrences(of: " ", with: "")
        if compactPhrase.count >= 6 && forms.compact.contains(compactPhrase) {
            return true
        }
        return false
    }

    private static func stripFalsePositivesForDc(_ forms: NormalizedForms) -> NormalizedForms {
        var spaced = forms.spaced
        var compact = forms.compact
        for phrase in nonDcFalsePositivePhrases {
            if spaced.contains(phrase) {
                spaced = spaced.replacingOccurrences(of: phrase, with: " ")
            }
            let compactPhrase = phrase.replacingOccurrences(of: " ", with: "")
            if compact.contains(compactPhrase) {
                compact = compact.replacingOccurrences(of: compactPhrase, with: "")
            }
        }
        return NormalizedForms(
            spaced: spaced.trimmingCharacters(in: .whitespacesAndNewlines),
            compact: compact
        )
    }

    private static func isDcTitleForms(_ forms: NormalizedForms) -> Bool {
        guard !forms.compact.isEmpty else { return false }
        let cleaned = stripFalsePositivesForDc(forms)
        guard !cleaned.compact.isEmpty else { return false }

        for token in dcCjkTokens {
            if cleaned.compact.contains(token) {
                return true
            }
        }
        for phrase in dcAsciiPhrases {
            if containsAsciiPhrase(cleaned, phrase: phrase) {
                return true
            }
        }
        for word in dcAsciiWords {
            if containsAsciiWord(cleaned.spaced, word: word) {
                return true
            }
        }
        return false
    }

    private static func isSpiderManTitleForms(_ forms: NormalizedForms) -> Bool {
        guard !forms.compact.isEmpty else { return false }
        for token in spiderManCjkTokens {
            if forms.compact.contains(token) {
                return true
            }
        }
        for phrase in spiderManAsciiPhrases {
            if containsAsciiPhrase(forms, phrase: phrase) {
                return true
            }
        }
        for word in spiderManAsciiWords {
            if containsAsciiWord(forms.spaced, word: word) {
                return true
            }
        }
        return false
    }

    private static func isMarvelTitleForms(_ forms: NormalizedForms) -> Bool {
        guard !forms.compact.isEmpty else { return false }
        if isSpiderManTitleForms(forms) {
            return true
        }
        for token in marvelCjkTokens {
            if forms.compact.contains(token) {
                return true
            }
        }
        for phrase in marvelAsciiPhrases {
            if containsAsciiPhrase(forms, phrase: phrase) {
                return true
            }
        }
        for word in marvelAsciiWords {
            if containsAsciiWord(forms.spaced, word: word) {
                return true
            }
        }
        return false
    }

    private static func isDisneyOrPixarOrStarWarsTitleForms(_ forms: NormalizedForms) -> Bool {
        guard !forms.compact.isEmpty else { return false }
        for token in disneyPixarStarWarsCjkTokens {
            if forms.compact.contains(token) {
                return true
            }
        }
        for phrase in disneyPixarStarWarsAsciiPhrases {
            if containsAsciiPhrase(forms, phrase: phrase) {
                return true
            }
        }
        for word in disneyPixarStarWarsAsciiWords {
            if containsAsciiWord(forms.spaced, word: word) {
                return true
            }
        }
        return false
    }

    private static func hasExplicitMarvelStudioTag(_ forms: NormalizedForms) -> Bool {
        forms.compact.contains("漫威")
            || containsAsciiWord(forms.spaced, word: "marvel")
            || containsAsciiWord(forms.spaced, word: "mcu")
    }

    private static func hasExplicitDisneyOrMarvelStudioTag(_ forms: NormalizedForms) -> Bool {
        forms.compact.contains("迪士尼")
            || forms.compact.contains("迪斯尼")
            || forms.compact.contains("皮克斯")
            || forms.compact.contains("星球大战")
            || containsAsciiWord(forms.spaced, word: "disney")
            || containsAsciiWord(forms.spaced, word: "pixar")
            || containsAsciiPhrase(forms, phrase: "star wars")
            || hasExplicitMarvelStudioTag(forms)
    }
}

/// Composes curated editorial discovery shelves for the iOS Home & Discover screens:
/// 1. Local catalog-derived shelves (`buildModules(from:preferences:nowMs:)`) strictly from the
///    user's loaded public catalog.
/// 2. Full 8-module public metadata fetcher (Wave 1: `weekly_trending`, `cn_hot`,
///    `douban_top`, `rotten_tomatoes`; Wave 2: `cn_variety`, `disney`, `marvel`, `dc`) with
///    multi-source live merge (Douban + Bilibili PGC + TMDB `/3/discover`), strict
///    `FranchiseAttributionEngine` filtering, 30-minute in-memory TTL,
///    `<Application Support>/marco_curated_discovery_v2.json` disk snapshot cache,
///    `/s_ratio_poster/` -> `/l_ratio_poster/` upgrade, and rich metadata-only offline fallback
///    seeds (zero stream URLs).
public enum CuratedDiscoveryService {
    public static let sentinelSiteKey = "__curated_discovery__"
    public static let cacheTtlSeconds: TimeInterval = 30 * 60
    public static let snapshotFileName = "marco_curated_discovery_v2.json"
    private static let legacySnapshotFileName = "marco_curated_discovery_v1.json"
    private static let snapshotSchemaVersion = 2
    private static let franchiseModuleIds: Set<String> = ["dc", "marvel", "disney"]
    private static let bilibiliBuvidCookie = "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;"

    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static var sharedDoubanSession: URLSession {
        state.currentDoubanSession()
    }

    /// Atomically rotates the internal Douban `URLSession` and cancels stalled sockets.
    public static func rotateNetworkSessions() {
        state.rotateNetworkSessions()
    }

    public static var sharedDoubanSessionIdentityForTesting: ObjectIdentifier {
        ObjectIdentifier(state.currentDoubanSession())
    }

    private static let state = CuratedDiscoveryStateBox()

    /// Marker `CmsSite` passed to Detail when opening a curated discovery metadata item.
    public static let curatedSiteSentinel = CmsSite(
        key: sentinelSiteKey,
        name: "精选发现",
        type: 1,
        api: "",
        searchable: false
    )

    public static func isCuratedSite(_ site: CmsSite) -> Bool {
        site.key == sentinelSiteKey
    }

    // MARK: - 8 Curated Metadata Modules (Wave 1 + Wave 2)

    public static let modules: [CuratedModuleSpec] = [
        CuratedModuleSpec(
            id: "weekly_trending",
            title: "本周趋势",
            subtitle: "院线热映与近期飙升佳作",
            badgeText: "趋势",
            accentHex: 0xFF9F0A,
            liveUrlString: "https://m.douban.com/rexxar/api/v2/subject_collection/movie_hot_gaia/items?start=0&count=16&for_mobile=1",
            referer: "https://m.douban.com/movie/",
            wave: 1,
            seedItems: [
                CmsVideo(id: "curated:tr:1", title: "沙丘2", remarks: "科幻 / 冒险", year: "2024", area: "美国", actor: "提莫西·查拉梅, 赞达亚", doubanScore: 8.2),
                CmsVideo(id: "curated:tr:2", title: "奥本海默", remarks: "剧情 / 传记", year: "2023", area: "美国", actor: "基里安·墨菲, 艾米莉·布朗特", doubanScore: 8.8),
                CmsVideo(id: "curated:tr:3", title: "周处除三害", remarks: "动作 / 犯罪", year: "2023", area: "中国台湾", actor: "阮经天, 袁富华", doubanScore: 8.1),
                CmsVideo(id: "curated:tr:4", title: "九龙城寨之围城", remarks: "动作 / 犯罪", year: "2024", area: "中国香港", actor: "古天乐, 洪金宝, 林峯", doubanScore: 7.3),
                CmsVideo(id: "curated:tr:5", title: "头脑特工队2", remarks: "动画 / 奇幻", year: "2024", area: "美国", actor: "艾米·波勒, 玛雅·霍克", doubanScore: 8.4),
                CmsVideo(id: "curated:tr:6", title: "荒野机器人", remarks: "科幻 / 动画", year: "2024", area: "美国", actor: "露皮塔·尼永奥, 佩德罗·帕斯卡", doubanScore: 8.0),
                CmsVideo(id: "curated:tr:7", title: "流浪地球2", remarks: "科幻 / 冒险", year: "2023", area: "中国大陆", actor: "吴京, 刘德华, 李雪健", doubanScore: 8.3),
                CmsVideo(id: "curated:tr:8", title: "好东西", remarks: "剧情 / 喜剧", year: "2024", area: "中国大陆", actor: "宋佳, 钟楚曦, 曾慕梅", doubanScore: 9.1),
            ]
        ),
        CuratedModuleSpec(
            id: "cn_hot",
            title: "近期国内热门",
            subtitle: "近一月 · 热播剧集与华语口碑新作",
            badgeText: "热播",
            accentHex: 0xFF5E3A,
            liveUrlString: "https://m.douban.com/rexxar/api/v2/subject_collection/tv_hot/items?start=0&count=16&for_mobile=1",
            referer: "https://m.douban.com/tv/chinese",
            wave: 1,
            seedItems: [
                CmsVideo(id: "curated:cn:1", title: "漫长的季节", remarks: "豆瓣 9.4", year: "2023", area: "中国大陆", actor: "范伟, 秦昊, 陈明昊", doubanScore: 9.4),
                CmsVideo(id: "curated:cn:2", title: "庆余年 第二季", remarks: "豆瓣 7.3", year: "2024", area: "中国大陆", actor: "张若昀, 李沁, 陈道明", doubanScore: 7.3),
                CmsVideo(id: "curated:cn:3", title: "繁花", remarks: "豆瓣 8.7", year: "2023", area: "中国大陆", actor: "胡歌, 马伊琍, 唐嫣, 辛芷蕾", doubanScore: 8.7),
                CmsVideo(id: "curated:cn:4", title: "我的阿勒泰", remarks: "豆瓣 8.9", year: "2024", area: "中国大陆", actor: "马伊琍, 周依然, 于适", doubanScore: 8.9),
                CmsVideo(id: "curated:cn:5", title: "唐朝诡事录之西行", remarks: "豆瓣 8.6", year: "2024", area: "中国大陆", actor: "杨旭文, 杨志刚", doubanScore: 8.6),
                CmsVideo(id: "curated:cn:6", title: "三体", remarks: "豆瓣 8.7", year: "2023", area: "中国大陆", actor: "张鲁一, 于和伟, 陈瑾", doubanScore: 8.7),
                CmsVideo(id: "curated:cn:7", title: "狂飙", remarks: "豆瓣 8.5", year: "2023", area: "中国大陆", actor: "张译, 张颂文, 李一桐", doubanScore: 8.5),
                CmsVideo(id: "curated:cn:8", title: "山花烂漫时", remarks: "豆瓣 9.6", year: "2024", area: "中国大陆", actor: "宋佳, 兰西雅, 都兰", doubanScore: 9.6),
            ]
        ),
        CuratedModuleSpec(
            id: "douban_top",
            title: "豆瓣高分",
            subtitle: "豆瓣影迷公认必看佳片",
            badgeText: "豆瓣",
            accentHex: 0x00B51D,
            liveUrlString: "https://m.douban.com/rexxar/api/v2/subject_collection/movie_top250/items?start=0&count=16&for_mobile=1",
            referer: "https://m.douban.com/movie/top250",
            wave: 1,
            seedItems: [
                CmsVideo(id: "curated:db:1", title: "肖申克的救赎", remarks: "豆瓣 9.7", year: "1994", area: "美国", actor: "蒂姆·罗宾斯, 摩根·弗里曼", doubanScore: 9.7),
                CmsVideo(id: "curated:db:2", title: "霸王别姬", remarks: "豆瓣 9.6", year: "1993", area: "中国香港", actor: "张国荣, 张丰毅, 巩俐", doubanScore: 9.6),
                CmsVideo(id: "curated:db:3", title: "星际穿越", remarks: "豆瓣 9.4", year: "2014", area: "美国", actor: "马修·麦康纳, 安妮·海瑟薇", doubanScore: 9.4),
                CmsVideo(id: "curated:db:4", title: "盗梦空间", remarks: "豆瓣 9.4", year: "2010", area: "美国", actor: "莱昂纳多·迪卡普里奥, 约瑟夫·高登-莱维特", doubanScore: 9.4),
                CmsVideo(id: "curated:db:5", title: "千与千寻", remarks: "豆瓣 9.4", year: "2001", area: "日本", actor: "柊瑠美, 入野自由", doubanScore: 9.4),
                CmsVideo(id: "curated:db:6", title: "楚门的世界", remarks: "豆瓣 9.4", year: "1998", area: "美国", actor: "金·凯瑞, 劳拉·琳妮", doubanScore: 9.4),
                CmsVideo(id: "curated:db:7", title: "海上钢琴师", remarks: "豆瓣 9.3", year: "1998", area: "意大利", actor: "蒂姆·罗斯, 普路特·泰勒·文斯", doubanScore: 9.3),
                CmsVideo(id: "curated:db:8", title: "让子弹飞", remarks: "豆瓣 9.0", year: "2010", area: "中国大陆", actor: "姜文, 葛优, 周润发", doubanScore: 9.0),
            ]
        ),
        CuratedModuleSpec(
            id: "rotten_tomatoes",
            title: "烂番茄新鲜认证",
            subtitle: "海外影评高分口碑榜单",
            badgeText: "RT",
            accentHex: 0xFA320A,
            liveUrlString: "https://m.douban.com/rexxar/api/v2/subject_collection/movie_score/items?start=0&count=16&for_mobile=1",
            referer: "https://m.douban.com/movie/",
            wave: 1,
            seedItems: [
                CmsVideo(id: "curated:rt:1", title: "沙丘2", remarks: "新鲜度 92%", year: "2024", area: "美国", actor: "提莫西·查拉梅, 赞达亚", doubanScore: 8.2, rtScore: 92),
                CmsVideo(id: "curated:rt:2", title: "奥本海默", remarks: "新鲜度 93%", year: "2023", area: "美国", actor: "基里安·墨菲, 艾米莉·布朗特", doubanScore: 8.8, rtScore: 93),
                CmsVideo(id: "curated:rt:3", title: "蜘蛛侠：纵横宇宙", remarks: "新鲜度 95%", year: "2023", area: "美国", actor: "沙梅克·摩尔, 海莉·斯坦菲尔德", doubanScore: 8.5, rtScore: 95),
                CmsVideo(id: "curated:rt:4", title: "瞬息全宇宙", remarks: "新鲜度 94%", year: "2022", area: "美国", actor: "杨紫琼, 关继威", doubanScore: 7.7, rtScore: 94),
                CmsVideo(id: "curated:rt:5", title: "寄生虫", remarks: "新鲜度 99%", year: "2019", area: "韩国", actor: "宋康昊, 李善均", doubanScore: 8.8, rtScore: 99),
                CmsVideo(id: "curated:rt:6", title: "疯狂的麦克斯4：狂暴之路", remarks: "新鲜度 97%", year: "2015", area: "澳大利亚", actor: "汤姆·哈迪, 查理兹·塞隆", doubanScore: 8.7, rtScore: 97),
                CmsVideo(id: "curated:rt:7", title: "荒野机器人", remarks: "新鲜度 98%", year: "2024", area: "美国", actor: "露皮塔·尼永奥, 佩德罗·帕斯卡", doubanScore: 8.0, rtScore: 98),
                CmsVideo(id: "curated:rt:8", title: "壮志凌云2：独行侠", remarks: "新鲜度 96%", year: "2022", area: "美国", actor: "汤姆·克鲁斯, 迈尔斯·特勒", doubanScore: 8.0, rtScore: 96),
            ]
        ),
        CuratedModuleSpec(
            id: "cn_variety",
            title: "近一月 · 热门综艺",
            subtitle: "真人秀与热门口碑综艺合集",
            badgeText: "综艺",
            accentHex: 0xBF5AF2,
            liveUrlString: "https://m.douban.com/rexxar/api/v2/subject_collection/show_domestic/items?start=0&count=16&for_mobile=1",
            referer: "https://m.douban.com/tv/variety",
            wave: 2,
            seedItems: [
                CmsVideo(id: "curated:vr:1", title: "现在就出发", remarks: "真人秀", year: "2024", area: "中国大陆", actor: "沈腾, 白敬亭, 金晨", doubanScore: 8.3),
                CmsVideo(id: "curated:vr:2", title: "你好，星期六", remarks: "真人秀", year: "2022", area: "中国大陆", actor: "何炅, 檀健次, 丁程鑫", doubanScore: 7.4),
                CmsVideo(id: "curated:vr:3", title: "毛雪汪", remarks: "真人秀", year: "2021", area: "中国大陆", actor: "毛不易, 李雪琴", doubanScore: 8.6),
                CmsVideo(id: "curated:vr:4", title: "花儿与少年·丝路季", remarks: "旅行 / 真人秀", year: "2023", area: "中国大陆", actor: "秦海璐, 秦岚, 辛芷蕾, 迪丽热巴", doubanScore: 9.2),
                CmsVideo(id: "curated:vr:5", title: "喜人奇妙夜", remarks: "喜剧 / 竞演", year: "2024", area: "中国大陆", actor: "马东, 黄渤, 秦昊", doubanScore: 8.0),
                CmsVideo(id: "curated:vr:6", title: "种地吧", remarks: "真人秀", year: "2023", area: "中国大陆", actor: "蒋敦豪, 鹭卓, 李耕耘", doubanScore: 9.0),
                CmsVideo(id: "curated:vr:7", title: "大侦探", remarks: "悬疑 / 推理", year: "2024", area: "中国大陆", actor: "何炅, 张若昀, 大张伟", doubanScore: 8.4),
                CmsVideo(id: "curated:vr:8", title: "歌手2024", remarks: "音乐 / 竞演", year: "2024", area: "中国大陆", actor: "那英, 凡希亚, 香缇莫", doubanScore: 7.2),
            ]
        ),
        CuratedModuleSpec(
            id: "disney",
            title: "迪士尼 · 皮克斯",
            subtitle: "奇幻动画、皮克斯与漫威精选",
            badgeText: "Disney",
            accentHex: 0x1D6BFF,
            liveUrlString: "https://movie.douban.com/j/new_search_subjects?sort=U&range=7,10&tags=%E8%BF%AA%E5%A3%AB%E5%B0%BC&start=0&limit=16",
            referer: "https://movie.douban.com/",
            wave: 2,
            seedItems: [
                CmsVideo(id: "curated:ds:1", title: "疯狂动物城", remarks: "豆瓣 9.2", year: "2016", area: "美国", actor: "金妮弗·古德温, 杰森·贝特曼", doubanScore: 9.2),
                CmsVideo(id: "curated:ds:2", title: "寻梦环游记", remarks: "豆瓣 9.1", year: "2017", area: "美国", actor: "安东尼·冈萨雷斯, 盖尔·加西亚·贝纳尔", doubanScore: 9.1),
                CmsVideo(id: "curated:ds:3", title: "头脑特工队2", remarks: "豆瓣 8.4", year: "2024", area: "美国", actor: "艾米·波勒, 玛雅·霍克", doubanScore: 8.4),
                CmsVideo(id: "curated:ds:4", title: "机器人总动员", remarks: "豆瓣 9.3", year: "2008", area: "美国", actor: "本·贝尔特, 艾丽莎·奈特", doubanScore: 9.3),
                CmsVideo(id: "curated:ds:5", title: "心灵奇旅", remarks: "豆瓣 8.7", year: "2020", area: "美国", actor: "杰米·福克斯, 蒂娜·菲", doubanScore: 8.7),
                CmsVideo(id: "curated:ds:6", title: "冰雪奇缘", remarks: "豆瓣 8.5", year: "2013", area: "美国", actor: "克里斯汀·贝尔, 伊迪娜·门泽尔", doubanScore: 8.5),
                CmsVideo(id: "curated:ds:7", title: "飞屋环游记", remarks: "豆瓣 9.1", year: "2009", area: "美国", actor: "爱德华·阿斯纳, 克里斯托弗·普卢默", doubanScore: 9.1),
                CmsVideo(id: "curated:ds:8", title: "加勒比海盗", remarks: "豆瓣 8.8", year: "2003", area: "美国", actor: "约翰尼·德普, 杰弗里·拉什", doubanScore: 8.8),
                CmsVideo(id: "curated:ds:9", title: "蜘蛛侠：纵横宇宙", remarks: "豆瓣 8.5", year: "2023", area: "美国", actor: "沙梅克·摩尔, 海莉·斯坦菲尔德", doubanScore: 8.5),
                CmsVideo(id: "curated:ds:10", title: "蜘蛛侠：平行宇宙", remarks: "豆瓣 8.6", year: "2018", area: "美国", actor: "沙梅克·摩尔, 杰克·约翰逊", doubanScore: 8.6),
                CmsVideo(id: "curated:ds:11", title: "蜘蛛侠：英雄无归", remarks: "豆瓣 6.6", year: "2021", area: "美国", actor: "汤姆·赫兰德, 赞达亚", doubanScore: 6.6),
                CmsVideo(id: "curated:ds:12", title: "蜘蛛侠：英雄远征", remarks: "豆瓣 7.7", year: "2019", area: "美国", actor: "汤姆·赫兰德, 赞达亚", doubanScore: 7.7),
                CmsVideo(id: "curated:ds:13", title: "蜘蛛侠：英雄归来", remarks: "豆瓣 7.3", year: "2017", area: "美国", actor: "汤姆·赫兰德, 小罗伯特·唐尼", doubanScore: 7.3),
                CmsVideo(id: "curated:ds:14", title: "友好邻居蜘蛛侠", remarks: "豆瓣 7.5", year: "2025", area: "美国", actor: "哈德森·泰姆斯, 科尔曼·多明戈", doubanScore: 7.5),
                CmsVideo(id: "curated:ds:15", title: "复仇者联盟4：终局之战", remarks: "豆瓣 8.5", year: "2019", area: "美国", actor: "小罗伯特·唐尼, 克里斯·埃文斯", doubanScore: 8.5),
                CmsVideo(id: "curated:ds:16", title: "银河护卫队3", remarks: "豆瓣 8.4", year: "2023", area: "美国", actor: "克里斯·帕拉特, 佐伊·索尔达娜", doubanScore: 8.4),
            ]
        ),
        CuratedModuleSpec(
            id: "marvel",
            title: "漫威宇宙",
            subtitle: "Marvel 超级英雄电影与剧集",
            badgeText: "MARVEL",
            accentHex: 0xE62429,
            liveUrlString: "https://movie.douban.com/j/new_search_subjects?sort=U&range=6,10&tags=%E6%BC%AB%E5%A8%81&start=0&limit=16",
            referer: "https://movie.douban.com/",
            wave: 2,
            seedItems: [
                CmsVideo(id: "curated:mv:1", title: "复仇者联盟4：终局之战", remarks: "豆瓣 8.5", year: "2019", area: "美国", actor: "小罗伯特·唐尼, 克里斯·埃文斯", doubanScore: 8.5),
                CmsVideo(id: "curated:mv:2", title: "复仇者联盟3：无限战争", remarks: "豆瓣 8.1", year: "2018", area: "美国", actor: "小罗伯特·唐尼, 乔什·布洛林", doubanScore: 8.1),
                CmsVideo(id: "curated:mv:3", title: "钢铁侠", remarks: "豆瓣 8.4", year: "2008", area: "美国", actor: "小罗伯特·唐尼, 格温妮斯·帕特洛", doubanScore: 8.4),
                CmsVideo(id: "curated:mv:4", title: "银河护卫队3", remarks: "豆瓣 8.4", year: "2023", area: "美国", actor: "克里斯·帕拉特, 佐伊·索尔达娜", doubanScore: 8.4),
                CmsVideo(id: "curated:mv:5", title: "洛基 第一季", remarks: "豆瓣 8.5", year: "2021", area: "美国", actor: "汤姆·希德勒斯顿, 欧文·威尔逊", doubanScore: 8.5),
                CmsVideo(id: "curated:mv:6", title: "死侍与金刚狼", remarks: "豆瓣 7.0", year: "2024", area: "美国", actor: "瑞安·雷诺兹, 休·杰克曼", doubanScore: 7.0),
                CmsVideo(id: "curated:mv:7", title: "蜘蛛侠：纵横宇宙", remarks: "豆瓣 8.5", year: "2023", area: "美国", actor: "沙梅克·摩尔, 海莉·斯坦菲尔德", doubanScore: 8.5),
                CmsVideo(id: "curated:mv:8", title: "蜘蛛侠：平行宇宙", remarks: "豆瓣 8.6", year: "2018", area: "美国", actor: "沙梅克·摩尔, 杰克·约翰逊", doubanScore: 8.6),
                CmsVideo(id: "curated:mv:9", title: "蜘蛛侠：英雄无归", remarks: "豆瓣 6.6", year: "2021", area: "美国", actor: "汤姆·赫兰德, 赞达亚", doubanScore: 6.6),
                CmsVideo(id: "curated:mv:10", title: "蜘蛛侠：英雄远征", remarks: "豆瓣 7.7", year: "2019", area: "美国", actor: "汤姆·赫兰德, 赞达亚", doubanScore: 7.7),
                CmsVideo(id: "curated:mv:11", title: "蜘蛛侠：英雄归来", remarks: "豆瓣 7.3", year: "2017", area: "美国", actor: "汤姆·赫兰德, 小罗伯特·唐尼", doubanScore: 7.3),
                CmsVideo(id: "curated:mv:12", title: "友好邻居蜘蛛侠", remarks: "豆瓣 7.5", year: "2025", area: "美国", actor: "哈德森·泰姆斯, 科尔曼·多明戈", doubanScore: 7.5),
                CmsVideo(id: "curated:mv:13", title: "美国队长2", remarks: "豆瓣 8.0", year: "2014", area: "美国", actor: "克里斯·埃文斯, 斯嘉丽·约翰逊", doubanScore: 8.0),
                CmsVideo(id: "curated:mv:14", title: "奇异博士", remarks: "豆瓣 7.6", year: "2016", area: "美国", actor: "本尼迪克特·康伯巴奇, 蒂尔达·斯文顿", doubanScore: 7.6),
                CmsVideo(id: "curated:mv:15", title: "雷神3：诸神黄昏", remarks: "豆瓣 7.4", year: "2017", area: "美国", actor: "克里斯·海姆斯沃斯, 汤姆·希德勒斯顿", doubanScore: 7.4),
                CmsVideo(id: "curated:mv:16", title: "毒液：致命守护者", remarks: "豆瓣 7.2", year: "2018", area: "美国", actor: "汤姆·哈迪, 米歇尔·威廉姆斯", doubanScore: 7.2),
            ]
        ),
        CuratedModuleSpec(
            id: "dc",
            title: "DC 宇宙",
            subtitle: "哥谭暗黑史诗与正义联盟",
            badgeText: "DC",
            accentHex: 0x0476F2,
            liveUrlString: "https://movie.douban.com/j/new_search_subjects?sort=U&range=6,10&tags=DC&start=0&limit=16",
            referer: "https://movie.douban.com/",
            wave: 2,
            seedItems: [
                CmsVideo(id: "curated:dc:1", title: "蝙蝠侠：黑暗骑士", remarks: "豆瓣 9.2", year: "2008", area: "美国", actor: "克里斯蒂安·贝尔, 希斯·莱杰", doubanScore: 9.2),
                CmsVideo(id: "curated:dc:2", title: "小丑", remarks: "豆瓣 8.7", year: "2019", area: "美国", actor: "华金·菲尼克斯, 罗伯特·德尼罗", doubanScore: 8.7),
                CmsVideo(id: "curated:dc:3", title: "新蝙蝠侠", remarks: "豆瓣 7.2", year: "2022", area: "美国", actor: "罗伯特·帕丁森, 佐伊·克罗维兹", doubanScore: 7.2),
                CmsVideo(id: "curated:dc:4", title: "企鹅人", remarks: "豆瓣 8.7", year: "2024", area: "美国", actor: "科林·法瑞尔, 克里斯汀·米利欧缇", doubanScore: 8.7),
                CmsVideo(id: "curated:dc:5", title: "守望者", remarks: "豆瓣 8.6", year: "2009", area: "美国", actor: "杰基·厄尔·哈利, 帕特里克·威尔森", doubanScore: 8.6),
                CmsVideo(id: "curated:dc:6", title: "扎克·施奈德版正义联盟", remarks: "豆瓣 8.2", year: "2021", area: "美国", actor: "本·阿弗莱克, 亨利·卡维尔", doubanScore: 8.2),
                CmsVideo(id: "curated:dc:7", title: "海王", remarks: "豆瓣 7.6", year: "2018", area: "美国", actor: "杰森·莫玛, 艾梅柏·希尔德", doubanScore: 7.6),
                CmsVideo(id: "curated:dc:8", title: "V字仇杀队", remarks: "豆瓣 8.9", year: "2005", area: "美国", actor: "娜塔莉·波特曼, 雨果·维文", doubanScore: 8.9),
                CmsVideo(id: "curated:dc:9", title: "神奇女侠", remarks: "豆瓣 7.1", year: "2017", area: "美国", actor: "盖尔·加朵, 克里斯·派恩", doubanScore: 7.1),
                CmsVideo(id: "curated:dc:10", title: "和平使者", remarks: "豆瓣 8.5", year: "2022", area: "美国", actor: "约翰·塞纳, 丹妮尔·布鲁克斯", doubanScore: 8.5),
                CmsVideo(id: "curated:dc:11", title: "睡魔", remarks: "豆瓣 7.8", year: "2022", area: "美国", actor: "汤姆·斯图里奇, 波伊德·霍布鲁克", doubanScore: 7.8),
                CmsVideo(id: "curated:dc:12", title: "超人：钢铁之躯", remarks: "豆瓣 7.3", year: "2013", area: "美国", actor: "亨利·卡维尔, 艾米·亚当斯", doubanScore: 7.3),
            ]
        ),
    ]

    public static var wave1Modules: [CuratedModuleSpec] {
        modules.filter { $0.wave == 1 }
    }

    public static var wave2Modules: [CuratedModuleSpec] {
        modules.filter { $0.wave == 2 }
    }

    // MARK: - Existing Public Catalog Builder (Preserved)

    public static func buildModules(
        from videos: [CmsVideo],
        preferences: PlaybackPreferences,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [CuratedModule] {
        guard preferences.showCuratedDiscovery, !videos.isEmpty else { return [] }
        let hidden = Set(preferences.homeSectionHidden)
        let deduped = deduplicate(videos)

        let highRated = deduped
            .filter { ($0.doubanScore ?? 0) >= 7.5 }
            .sorted { ($0.doubanScore ?? 0) > ($1.doubanScore ?? 0) }
        let recentYear = deduped.filter {
            let y = Int($0.year.prefix(4)) ?? 0
            return y >= 2024
        }
        let seriesItems = deduped.filter {
            $0.remarks.contains("集") || $0.remarks.contains("更新") || $0.tag.contains("剧")
        }
        let movieItems = deduped.filter {
            !$0.remarks.contains("集") && !$0.remarks.contains("更新")
        }

        var moduleById: [String: CuratedModule] = [:]

        if !hidden.contains("disc_widescreen_radar") {
            let items = Array((recentYear.isEmpty ? deduped : recentYear).prefix(10))
            if !items.isEmpty {
                moduleById["disc_widescreen_radar"] = CuratedModule(
                    id: "disc_widescreen_radar",
                    title: "新片雷达",
                    subtitle: "近期热映与新上架高分片单",
                    layout: "widescreen_carousel",
                    items: items,
                    updatedAt: nowMs
                )
            }
        }

        if !hidden.contains("disc_editorial_picks") {
            let items = Array((highRated.isEmpty ? Array(deduped.dropFirst(min(4, deduped.count))) : highRated).prefix(12))
            if !items.isEmpty {
                moduleById["disc_editorial_picks"] = CuratedModule(
                    id: "disc_editorial_picks",
                    title: "口碑严选",
                    subtitle: "高评分佳片与必看经典",
                    layout: "editorial_cards",
                    items: items,
                    updatedAt: nowMs
                )
            }
        }

        if !hidden.contains("disc_hot_stream") {
            let items = Array((seriesItems.isEmpty ? deduped : seriesItems).prefix(12))
            if !items.isEmpty {
                moduleById["disc_hot_stream"] = CuratedModule(
                    id: "disc_hot_stream",
                    title: "热播追更",
                    subtitle: "连载剧集与热门番剧同步更新",
                    layout: "poster_row",
                    items: items,
                    updatedAt: nowMs
                )
            }
        }

        if !hidden.contains("disc_poster_mosaics") {
            let items = Array((movieItems.isEmpty ? deduped : movieItems).prefix(15))
            if !items.isEmpty {
                moduleById["disc_poster_mosaics"] = CuratedModule(
                    id: "disc_poster_mosaics",
                    title: "影院精选",
                    subtitle: "按片源实时聚合的高清影片",
                    layout: "poster_grid",
                    items: items,
                    updatedAt: nowMs
                )
            }
        }

        var ordered: [CuratedModule] = []
        for secId in preferences.homeSectionOrder {
            if let mod = moduleById.removeValue(forKey: secId) {
                ordered.append(mod)
            }
        }
        for (_, mod) in moduleById.sorted(by: { $0.key < $1.key }) {
            ordered.append(mod)
        }
        return ordered
    }

    // MARK: - In-Memory Cache & Disk Snapshot

    public static func resetCache() {
        state.reset()
    }

    public static func backdropFor(_ video: CmsVideo) -> String {
        let direct = video.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty {
            return direct
        }
        state.lock.lock()
        let hit = state.backdropById[video.id]
        state.lock.unlock()
        if let hit = hit, !hit.isEmpty {
            return hit
        }
        return video.poster
    }

    public static func genreFor(_ video: CmsVideo) -> String {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.genreById[video.id] ?? ""
    }

    public static func peekModule(_ spec: CuratedModuleSpec) -> [CmsVideo] {
        state.lock.lock()
        let hit = state.cache[spec.id]
        state.lock.unlock()
        if let hit = hit, !hit.items.isEmpty {
            return hit.items
        }
        return spec.seedItems
    }

    public static func peekModule(id: String) -> [CmsVideo] {
        guard let spec = modules.first(where: { $0.id == id }) else { return [] }
        return peekModule(spec)
    }

    public static func offlineFallbackModules(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [CuratedModule] {
        modules.map { spec in
            CuratedModule(
                id: spec.id,
                title: spec.title,
                subtitle: spec.subtitle,
                layout: spec.id == "weekly_trending" ? "widescreen_carousel" : "poster_row",
                items: spec.seedItems,
                updatedAt: nowMs
            )
        }
    }

    public static func defaultSnapshotFileURL(directory: URL? = nil) -> URL {
        let baseDir: URL
        if let custom = directory {
            baseDir = custom
        } else {
            baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
        }
        return baseDir.appendingPathComponent(snapshotFileName)
    }

    @discardableResult
    public static func warmFromDisk(snapshotDirectory: URL? = nil) -> Bool {
        if snapshotDirectory == nil {
            state.lock.lock()
            let already = state.diskWarmed
            let hasAny = !state.cache.isEmpty
            state.lock.unlock()
            if already { return hasAny }
        }

        let fileUrl = defaultSnapshotFileURL(directory: snapshotDirectory)
        let legacyUrl = fileUrl.deletingLastPathComponent().appendingPathComponent(legacySnapshotFileName)
        if FileManager.default.fileExists(atPath: legacyUrl.path) {
            try? FileManager.default.removeItem(at: legacyUrl)
        }

        guard FileManager.default.fileExists(atPath: fileUrl.path),
              let data = try? Data(contentsOf: fileUrl),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            if snapshotDirectory == nil {
                state.lock.lock()
                state.diskWarmed = true
                state.lock.unlock()
            }
            return false
        }

        let schemaVersion = (root["v"] as? NSNumber)?.intValue ?? 0
        guard schemaVersion >= snapshotSchemaVersion else {
            try? FileManager.default.removeItem(at: fileUrl)
            if snapshotDirectory == nil {
                state.lock.lock()
                state.diskWarmed = true
                state.lock.unlock()
            }
            return false
        }

        var restoredAny = false
        state.lock.lock()
        defer {
            if snapshotDirectory == nil {
                state.diskWarmed = true
            }
            state.lock.unlock()
        }

        if let backdrops = root["backdrops"] as? [String: Any] {
            for (k, v) in backdrops {
                let val = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !k.isEmpty && !val.isEmpty && state.backdropById[k] == nil {
                    state.backdropById[k] = val
                }
            }
        }
        if let genres = root["genres"] as? [String: Any] {
            for (k, v) in genres {
                let val = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !k.isEmpty && !val.isEmpty && state.genreById[k] == nil {
                    state.genreById[k] = val
                }
            }
        }
        if let modulesMap = root["modules"] as? [String: Any] {
            for spec in modules {
                if state.cache[spec.id] != nil { continue }
                guard let entry = modulesMap[spec.id] as? [String: Any],
                      let rawItems = entry["items"] as? [[String: Any]]
                else { continue }
                let decodedItems = rawItems.compactMap { videoFromSnapshotDict($0) }.filter { !$0.title.isEmpty }
                let items = FranchiseAttributionEngine.filterItems(decodedItems, forModule: spec.id)
                if !items.isEmpty {
                    let savedMs = (entry["savedAtMs"] as? NSNumber)?.int64Value ?? 0
                    let fetchedAt = savedMs > 0
                        ? Date(timeIntervalSince1970: TimeInterval(savedMs) / 1000.0)
                        : Date(timeIntervalSince1970: 0)
                    state.cache[spec.id] = CuratedDiscoveryStateBox.CachedEntry(fetchedAt: fetchedAt, items: items)
                    restoredAny = true
                }
            }
        }
        return restoredAny
    }

    @discardableResult
    public static func saveToDisk(snapshotDirectory: URL? = nil) -> Bool {
        state.lock.lock()
        var modulesPayload: [String: Any] = [:]
        for (modId, entry) in state.cache where !entry.items.isEmpty {
            let cleanItems = FranchiseAttributionEngine.filterItems(entry.items, forModule: modId)
            guard !cleanItems.isEmpty else { continue }
            modulesPayload[modId] = [
                "savedAtMs": Int64(entry.fetchedAt.timeIntervalSince1970 * 1000),
                "items": cleanItems.map { videoToSnapshotDict($0) },
            ]
        }
        let backdrops = state.backdropById
        let genres = state.genreById
        state.lock.unlock()

        guard !modulesPayload.isEmpty else { return false }
        let fileUrl = defaultSnapshotFileURL(directory: snapshotDirectory)
        let root: [String: Any] = [
            "v": snapshotSchemaVersion,
            "modules": modulesPayload,
            "backdrops": backdrops,
            "genres": genres,
        ]
        do {
            try FileManager.default.createDirectory(
                at: fileUrl.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
            try data.write(to: fileUrl, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    // MARK: - Live Multi-Source Metadata Fetchers (Wave 1 + Wave 2)

    public static func fetchModule(
        _ spec: CuratedModuleSpec,
        forceRefresh: Bool = false,
        session: URLSession? = nil,
        snapshotDirectory: URL? = nil,
        now: Date = Date(),
        tmdbApiKey: String? = nil,
        liveFetcher: (@Sendable (CuratedModuleSpec) async throws -> [CmsVideo]?)? = nil
    ) async -> [CmsVideo] {
        if !forceRefresh {
            state.lock.lock()
            let hit = state.cache[spec.id]
            state.lock.unlock()
            if let hit = hit, !hit.items.isEmpty, now.timeIntervalSince(hit.fetchedAt) < cacheTtlSeconds {
                return hit.items
            }
        }

        let liveItems: [CmsVideo]?
        if let customFetcher = liveFetcher {
            if let raw = try? await customFetcher(spec), !raw.isEmpty {
                if franchiseModuleIds.contains(spec.id) {
                    let filtered = FranchiseAttributionEngine.filterItems(raw, forModule: spec.id)
                    liveItems = filtered.isEmpty
                        ? nil
                        : mergeAndFilterFranchiseItems(sources: [filtered], forModule: spec, minCount: 8, maxCount: 16)
                } else {
                    let filtered = FranchiseAttributionEngine.filterItems(raw, forModule: spec.id)
                    liveItems = filtered.isEmpty ? nil : filtered
                }
            } else {
                liveItems = nil
            }
        } else if franchiseModuleIds.contains(spec.id) {
            liveItems = await fetchLiveMultiSourceFranchiseModule(
                spec,
                session: session,
                tmdbApiKey: tmdbApiKey
            )
        } else {
            liveItems = await fetchLiveDoubanModule(spec, session: session)
        }

        if let items = liveItems, !items.isEmpty {
            state.lock.lock()
            state.cache[spec.id] = CuratedDiscoveryStateBox.CachedEntry(fetchedAt: now, items: items)
            state.lock.unlock()
            if items.contains(where: { !$0.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                _ = saveToDisk(snapshotDirectory: snapshotDirectory)
            }
            return items
        }

        state.lock.lock()
        let preserved = state.cache[spec.id]
        state.lock.unlock()
        if let preserved = preserved, !preserved.items.isEmpty {
            let cleanPreserved = FranchiseAttributionEngine.filterItems(preserved.items, forModule: spec.id)
            if !cleanPreserved.isEmpty {
                return cleanPreserved
            }
        }
        return spec.seedItems
    }

    /// Fetches all 8 curated discovery modules in two parallel waves:
    /// Wave 1 (`weekly_trending`, `cn_hot`, `douban_top`, `rotten_tomatoes`), then
    /// Wave 2 (`cn_variety`, `disney`, `marvel`, `dc`), falling back seamlessly to v2 disk cache or
    /// metadata-only offline seeds whenever offline or rate-limited.
    public static func refreshAllModules(
        forceRefresh: Bool = false,
        session: URLSession? = nil,
        snapshotDirectory: URL? = nil,
        now: Date = Date(),
        tmdbApiKey: String? = nil,
        liveFetcher: (@Sendable (CuratedModuleSpec) async throws -> [CmsVideo]?)? = nil,
        onWaveCompleted: (@Sendable (Int, [CuratedModule]) -> Void)? = nil
    ) async -> [CuratedModule] {
        _ = warmFromDisk(snapshotDirectory: snapshotDirectory)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)

        func runWave(_ specs: [CuratedModuleSpec]) async -> [String: CuratedModule] {
            await withTaskGroup(of: (String, CuratedModule).self) { group in
                for spec in specs {
                    group.addTask {
                        let items = await fetchModule(
                            spec,
                            forceRefresh: forceRefresh,
                            session: session,
                            snapshotDirectory: snapshotDirectory,
                            now: now,
                            tmdbApiKey: tmdbApiKey,
                            liveFetcher: liveFetcher
                        )
                        let mod = CuratedModule(
                            id: spec.id,
                            title: spec.title,
                            subtitle: spec.subtitle,
                            layout: spec.id == "weekly_trending" ? "widescreen_carousel" : "poster_row",
                            items: items,
                            updatedAt: nowMs
                        )
                        return (spec.id, mod)
                    }
                }
                var out: [String: CuratedModule] = [:]
                for await (id, mod) in group {
                    out[id] = mod
                }
                return out
            }
        }

        let wave1Results = await runWave(wave1Modules)
        let orderedWave1 = wave1Modules.compactMap { wave1Results[$0.id] }
        onWaveCompleted?(1, orderedWave1)

        let wave2Results = await runWave(wave2Modules)
        let orderedWave2 = wave2Modules.compactMap { wave2Results[$0.id] }
        onWaveCompleted?(2, orderedWave2)

        let allMap = wave1Results.merging(wave2Results) { current, _ in current }
        return modules.compactMap { allMap[$0.id] }
    }

    /// Merges multi-source franchise results (interleaving source batches for balanced coverage),
    /// deduplicates by `CanonicalTitleCleaner.normalizeIdentityKey`, filters strictly via
    /// `FranchiseAttributionEngine.filterItems`, and backfills from verified curated seeds when
    /// `count < minCount`.
    public static func mergeAndFilterFranchiseItems(
        sources: [[CmsVideo]],
        forModule spec: CuratedModuleSpec,
        minCount: Int = 8,
        maxCount: Int = 16
    ) -> [CmsVideo] {
        let nonEmptySources = sources.filter { !$0.isEmpty }
        var interleaved: [CmsVideo] = []
        let maxLen = nonEmptySources.map { $0.count }.max() ?? 0
        if maxLen > 0 {
            for idx in 0..<maxLen {
                for batch in nonEmptySources where idx < batch.count {
                    interleaved.append(batch[idx])
                }
            }
        }

        var out: [CmsVideo] = []
        var indexByKey: [String: Int] = [:]

        func appendVerified(_ candidates: [CmsVideo], limit: Int) {
            let allowed = FranchiseAttributionEngine.filterItems(candidates, forModule: spec.id)
            for item in allowed {
                let rawKey = CanonicalTitleCleaner.normalizeIdentityKey(item.title)
                let key = rawKey.isEmpty ? normalizeMatchKey(item.title) : rawKey
                guard !key.isEmpty else { continue }
                if let existingIdx = indexByKey[key] {
                    var existing = out[existingIdx]
                    if existing.poster.isEmpty && !item.poster.isEmpty {
                        existing.poster = item.poster
                    }
                    if existing.backdropUrl.isEmpty && !item.backdropUrl.isEmpty {
                        existing.backdropUrl = item.backdropUrl
                    }
                    if existing.description.isEmpty && !item.description.isEmpty {
                        existing.description = item.description
                    }
                    if existing.year.isEmpty && !item.year.isEmpty {
                        existing.year = item.year
                    }
                    if existing.doubanScore == nil, let score = item.doubanScore {
                        existing.doubanScore = score
                    }
                    out[existingIdx] = existing
                } else if out.count < limit {
                    indexByKey[key] = out.count
                    out.append(item)
                }
            }
        }

        appendVerified(interleaved, limit: maxCount)
        if out.count < minCount {
            appendVerified(spec.seedItems, limit: max(minCount, maxCount))
        }
        return Array(out.prefix(maxCount))
    }

    private static func doubanTagsForFranchiseModule(_ moduleId: String) -> [String] {
        switch moduleId {
        case "dc":
            return ["DC", "蝙蝠侠"]
        case "marvel":
            return ["漫威", "蜘蛛侠"]
        case "disney":
            return ["迪士尼", "皮克斯", "蜘蛛侠"]
        default:
            return []
        }
    }

    private static func bilibiliQueriesForFranchiseModule(_ moduleId: String) -> [(searchType: String, keyword: String)] {
        switch moduleId {
        case "dc":
            return [("media_ft", "蝙蝠侠"), ("media_ft", "DC")]
        case "marvel":
            return [("media_ft", "漫威"), ("media_ft", "蜘蛛侠")]
        case "disney":
            return [
                ("media_ft", "迪士尼"),
                ("media_ft", "皮克斯"),
                ("media_ft", "蜘蛛侠"),
                ("media_bangumi", "迪士尼"),
            ]
        default:
            return []
        }
    }

    private static func tmdbCompanyFilterForFranchiseModule(_ moduleId: String) -> String? {
        switch moduleId {
        case "dc":
            return "9993|128064|429"
        case "marvel":
            return "420|7505"
        case "disney":
            return "2|3|420|1"
        default:
            return nil
        }
    }

    private static func fetchLiveMultiSourceFranchiseModule(
        _ spec: CuratedModuleSpec,
        session: URLSession?,
        tmdbApiKey: String?
    ) async -> [CmsVideo]? {
        let activeSession = session ?? sharedDoubanSession
        let doubanTags = doubanTagsForFranchiseModule(spec.id)
        let biliQueries = bilibiliQueriesForFranchiseModule(spec.id)
        let tmdbCompanies = tmdbCompanyFilterForFranchiseModule(spec.id)
        let effectiveTmdbKey = (tmdbApiKey ?? IOSStorageManager.shared.tmdbApiKey())
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let canQueryTmdb = (tmdbCompanies != nil)
            && TmdbNetworkCoordinator.shared.canAttemptApi()
            && (!effectiveTmdbKey.isEmpty || TmdbNetworkCoordinator.shared.hasCustomApiMirror())

        let collectedBatches: [(Int, [CmsVideo])] = await withTaskGroup(of: (Int, [CmsVideo]).self) { group in
            // 1. Douban multi-tag queries
            for (idx, tag) in doubanTags.enumerated() {
                group.addTask {
                    let items = await fetchLiveDoubanTagQuery(
                        tag: tag,
                        moduleId: spec.id,
                        range: spec.id == "disney" ? "7,10" : "6,10",
                        session: activeSession
                    )
                    return (idx, items)
                }
            }

            // 2. TMDB `/3/discover/movie` (when reachable & configured)
            if canQueryTmdb, let companies = tmdbCompanies {
                group.addTask {
                    let items = await fetchLiveTmdbDiscover(
                        companies: companies,
                        moduleId: spec.id,
                        apiKey: effectiveTmdbKey,
                        session: activeSession
                    )
                    return (100, items)
                }
            }

            // 3. Bilibili PGC (`media_ft` / `media_bangumi`)
            for (idx, q) in biliQueries.enumerated() {
                group.addTask {
                    let items = await fetchLiveBilibiliPgcQuery(
                        searchType: q.searchType,
                        keyword: q.keyword,
                        moduleId: spec.id,
                        session: activeSession
                    )
                    return (200 + idx, items)
                }
            }

            var results: [(Int, [CmsVideo])] = []
            for await entry in group {
                if !entry.1.isEmpty {
                    results.append(entry)
                }
            }
            return results
        }

        let orderedSources = collectedBatches
            .sorted { $0.0 < $1.0 }
            .map { $0.1 }
        guard !orderedSources.isEmpty else {
            return nil
        }

        let merged = mergeAndFilterFranchiseItems(
            sources: orderedSources,
            forModule: spec,
            minCount: 8,
            maxCount: 16
        )
        return merged.isEmpty ? nil : merged
    }

    private static func fetchLiveDoubanTagQuery(
        tag: String,
        moduleId: String,
        range: String,
        session: URLSession
    ) async -> [CmsVideo] {
        var comps = URLComponents(string: "https://movie.douban.com/j/new_search_subjects")
        comps?.queryItems = [
            URLQueryItem(name: "sort", value: "U"),
            URLQueryItem(name: "range", value: range),
            URLQueryItem(name: "tags", value: tag),
            URLQueryItem(name: "start", value: "0"),
            URLQueryItem(name: "limit", value: "16"),
        ]
        guard let url = comps?.url else { return [] }
        return await fetchLiveDoubanUrl(
            url: url,
            referer: "https://movie.douban.com/",
            moduleId: moduleId,
            session: session
        )
    }

    private static func fetchLiveBilibiliPgcQuery(
        searchType: String,
        keyword: String,
        moduleId: String,
        session: URLSession
    ) async -> [CmsVideo] {
        var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")
        comps?.queryItems = [
            URLQueryItem(name: "search_type", value: searchType),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: "1"),
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://search.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue("https://search.bilibili.com", forHTTPHeaderField: "Origin")
        req.setValue(bilibiliBuvidCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode)
        else {
            return []
        }
        return parseBilibiliPgcDiscoveryJson(data, moduleId: moduleId)
    }

    private static func fetchLiveTmdbDiscover(
        companies: String,
        moduleId: String,
        apiKey: String,
        session: URLSession
    ) async -> [CmsVideo] {
        guard var comps = URLComponents(string: "https://api.themoviedb.org/3/discover/movie") else {
            return []
        }
        let bearerToken: String? = TmdbNetworkCoordinator.isV4BearerToken(apiKey) ? apiKey : nil
        var queryItems: [URLQueryItem] = []
        if !apiKey.isEmpty && bearerToken == nil {
            queryItems.append(URLQueryItem(name: "api_key", value: apiKey))
        }
        queryItems.append(contentsOf: [
            URLQueryItem(name: "with_companies", value: companies),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: "1"),
        ])
        comps.queryItems = queryItems
        guard let urlString = comps.url?.absoluteString else { return [] }

        guard let data = await TmdbNetworkCoordinator.shared.fetchApiData(
            urlString: urlString,
            bearerToken: bearerToken,
            session: session
        ) else {
            return []
        }
        return parseTmdbDiscoverJson(data, moduleId: moduleId)
    }

    private static func fetchLiveDoubanModule(
        _ spec: CuratedModuleSpec,
        session: URLSession?
    ) async -> [CmsVideo]? {
        guard let url = URL(string: spec.liveUrlString) else { return nil }
        let activeSession = session ?? sharedDoubanSession
        let items = await fetchLiveDoubanUrl(
            url: url,
            referer: spec.referer,
            moduleId: spec.id,
            session: activeSession
        )
        return items.isEmpty ? nil : items
    }

    private static func fetchLiveDoubanUrl(
        url: URL,
        referer: String,
        moduleId: String,
        session: URLSession
    ) async -> [CmsVideo] {
        let isMovieWebApi = (url.host?.lowercased() == "movie.douban.com")

        func buildRequest(useDesktopUa: Bool) -> URLRequest {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            req.httpMethod = "GET"
            if isMovieWebApi {
                req.setValue(useDesktopUa ? desktopUserAgent : mobileUserAgent, forHTTPHeaderField: "User-Agent")
                req.setValue("https://movie.douban.com/explore", forHTTPHeaderField: "Referer")
                req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
                req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            } else {
                req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
                req.setValue(referer, forHTTPHeaderField: "Referer")
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("https://m.douban.com", forHTTPHeaderField: "Origin")
            }
            return req
        }

        func attempt(_ req: URLRequest) async -> (items: [CmsVideo], statusCode: Int?) {
            guard let (data, resp) = try? await session.marcoData(for: req),
                  let http = resp as? HTTPURLResponse
            else {
                return ([], nil)
            }
            guard http.statusCode == 200 else {
                return ([], http.statusCode)
            }
            return (parseDoubanDiscoveryJson(data, moduleId: moduleId), http.statusCode)
        }

        let first = await attempt(buildRequest(useDesktopUa: isMovieWebApi))
        if !first.items.isEmpty {
            return first.items
        }

        if isMovieWebApi,
           (first.statusCode == 403 || first.statusCode == 418 || first.statusCode == 200 || first.statusCode == nil)
        {
            if let warmUrl = URL(string: "https://movie.douban.com/") {
                var warmReq = URLRequest(url: warmUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
                warmReq.httpMethod = "HEAD"
                warmReq.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
                warmReq.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
                _ = try? await session.marcoData(for: warmReq)
            }
            let retry = await attempt(buildRequest(useDesktopUa: false))
            if !retry.items.isEmpty {
                return retry.items
            }
        }
        return []
    }

    private static let htmlTagStripRegex = try! NSRegularExpression(
        pattern: #"<[^>]+>"#,
        options: []
    )

    private static func stripHtmlTags(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        return htmlTagStripRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(raw.startIndex..., in: raw),
            withTemplate: ""
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeHttpsImageUrl(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if s.hasPrefix("//") {
            s = "https:\(s)"
        } else if s.lowercased().hasPrefix("http://") {
            s = "https://" + s.dropFirst(7)
        }
        return s.lowercased().hasPrefix("https://") ? s : ""
    }

    /// Parses Bilibili PGC search (`media_ft` / `media_bangumi`) JSON into metadata-only `CmsVideo`
    /// items filtered through `FranchiseAttributionEngine`.
    public static func parseBilibiliPgcDiscoveryJson(_ jsonData: Data, moduleId: String) -> [CmsVideo] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
              let dataDict = decoded["data"] as? [String: Any],
              let rawList = dataDict["result"] as? [[String: Any]]
        else {
            return []
        }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        let gregorianUtc: Calendar = {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            return cal
        }()

        for raw in rawList {
            let title = stripHtmlTags(stringValue(raw["title"]))
            let orgTitle = stripHtmlTags(stringValue(raw["org_title"]))
            guard !title.isEmpty else { continue }

            let styles = stringValue(raw["styles"])
            let desc = stripHtmlTags(stringValue(raw["desc"]))
            guard FranchiseAttributionEngine.evaluate(
                title: title,
                originalTitle: orgTitle,
                subtitle: styles,
                intro: desc,
                forModule: moduleId
            ) == .allow else {
                continue
            }

            let rawKey = CanonicalTitleCleaner.normalizeIdentityKey(title)
            let dedupKey = rawKey.isEmpty ? normalizeMatchKey(title) : rawKey
            guard !dedupKey.isEmpty, seen.insert(dedupKey).inserted else { continue }

            let seasonId = stringValue(raw["season_id"])
            let mediaId = stringValue(raw["media_id"])
            let itemId = !seasonId.isEmpty ? seasonId : (!mediaId.isEmpty ? mediaId : "\(out.count)")
            let poster = normalizeHttpsImageUrl(stringValue(raw["cover"]))
            let area = stringValue(raw["areas"])
            let actor = normalizeCreditNameList(stringValue(raw["cv"]))

            var score: Double?
            if let mediaScore = raw["media_score"] as? [String: Any],
               let num = mediaScore["score"] as? NSNumber,
               num.doubleValue > 0
            {
                score = num.doubleValue
            }

            var year = ""
            if let pubtime = (raw["pubtime"] as? NSNumber)?.doubleValue, pubtime > 0 {
                let dt = Date(timeIntervalSince1970: pubtime)
                let y = gregorianUtc.component(.year, from: dt)
                if (1900...2099).contains(y) {
                    year = String(y)
                }
            }

            let remarks: String
            if let s = score {
                remarks = String(format: "B站 %.1f", s)
            } else if !styles.isEmpty {
                remarks = styles
            } else {
                remarks = year
            }

            out.append(
                CmsVideo(
                    id: "curated:\(moduleId):bili:\(itemId)",
                    title: title,
                    poster: poster,
                    remarks: remarks,
                    year: year,
                    area: area,
                    actor: actor,
                    description: desc,
                    tag: styles,
                    doubanScore: score
                )
            )
            if out.count >= 16 { break }
        }
        return out
    }

    /// Parses TMDB `/3/discover/movie` or `/3/discover/tv` JSON into metadata-only `CmsVideo`
    /// items filtered through `FranchiseAttributionEngine`.
    public static func parseTmdbDiscoverJson(_ jsonData: Data, moduleId: String) -> [CmsVideo] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
              let rawList = decoded["results"] as? [[String: Any]]
        else {
            return []
        }

        let coordinator = TmdbNetworkCoordinator.shared
        let imageReachable = coordinator.isImageLikelyReachable()
        var out: [CmsVideo] = []
        var seen = Set<String>()
        var newBackdrops: [String: String] = [:]

        for raw in rawList {
            let title = stringValue(raw["title"] ?? raw["name"])
            let origTitle = stringValue(raw["original_title"] ?? raw["original_name"])
            guard !title.isEmpty else { continue }
            let overview = stringValue(raw["overview"])

            guard FranchiseAttributionEngine.evaluate(
                title: title,
                originalTitle: origTitle,
                subtitle: "",
                intro: overview,
                forModule: moduleId
            ) == .allow else {
                continue
            }

            let rawKey = CanonicalTitleCleaner.normalizeIdentityKey(title)
            let dedupKey = rawKey.isEmpty ? normalizeMatchKey(title) : rawKey
            guard !dedupKey.isEmpty, seen.insert(dedupKey).inserted else { continue }

            let tmdbId = stringValue(raw["id"])
            let year = extractFourDigitYear(stringValue(raw["release_date"] ?? raw["first_air_date"]))
            let voteAvg = (raw["vote_average"] as? NSNumber)?.doubleValue ?? 0.0
            let score: Double? = voteAvg > 0 ? voteAvg : nil

            var poster = ""
            if imageReachable {
                let posterPath = stringValue(raw["poster_path"])
                if !posterPath.isEmpty {
                    let norm = posterPath.hasPrefix("/") ? posterPath : "/\(posterPath)"
                    poster = coordinator.normalizeTmdbImageUrl(
                        "https://image.tmdb.org/t/p/w500\(norm)",
                        preferredSize: .card
                    )
                }
            }
            var backdrop = ""
            if imageReachable {
                let backdropPath = stringValue(raw["backdrop_path"])
                if !backdropPath.isEmpty {
                    let norm = backdropPath.hasPrefix("/") ? backdropPath : "/\(backdropPath)"
                    backdrop = coordinator.normalizeTmdbImageUrl(
                        "https://image.tmdb.org/t/p/w1280\(norm)",
                        preferredSize: .hero
                    )
                }
            }

            let remarks: String
            if let s = score {
                remarks = String(format: "TMDB %.1f", s)
            } else {
                remarks = year
            }

            let videoId = !tmdbId.isEmpty ? "curated:\(moduleId):tmdb:\(tmdbId)" : "curated:\(moduleId):tmdb:\(out.count)"
            if !backdrop.isEmpty {
                newBackdrops[videoId] = backdrop
            }

            out.append(
                CmsVideo(
                    id: videoId,
                    title: title,
                    poster: poster,
                    remarks: remarks,
                    year: year,
                    description: overview,
                    doubanScore: score,
                    backdropUrl: backdrop
                )
            )
            if out.count >= 16 { break }
        }

        if !newBackdrops.isEmpty {
            state.lock.lock()
            for (k, v) in newBackdrops { state.backdropById[k] = v }
            state.lock.unlock()
        }
        return out
    }

    public struct DoubanCardSubtitleMeta: Equatable, Sendable {
        public let year: String
        public let area: String
        public let tag: String
        public let shortGenre: String
        public let director: String
        public let actor: String

        public var hasStructuredMeta: Bool {
            !year.isEmpty || !area.isEmpty || !tag.isEmpty || !director.isEmpty || !actor.isEmpty
        }

        public init(
            year: String = "",
            area: String = "",
            tag: String = "",
            shortGenre: String = "",
            director: String = "",
            actor: String = ""
        ) {
            self.year = year
            self.area = area
            self.tag = tag
            self.shortGenre = shortGenre
            self.director = director
            self.actor = actor
        }
    }

    private static let fourDigitYearRegex = try! NSRegularExpression(
        pattern: #"(?:19|20)\d{2}"#,
        options: []
    )

    private static func extractFourDigitYear(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = fourDigitYearRegex.firstMatch(in: trimmed, range: range),
              let r = Range(match.range, in: trimmed)
        else {
            return ""
        }
        return String(trimmed[r])
    }

    private static func normalizeCreditNameList(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains(",") || trimmed.contains("，") || trimmed.contains("、") || trimmed.contains("/") {
            let parts = trimmed
                .components(separatedBy: CharacterSet(charactersIn: ",，、/"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return parts.joined(separator: ", ")
        }
        let hasCjk = trimmed.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
        let tokens = trimmed
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        if hasCjk {
            return tokens.joined(separator: ", ")
        }
        return tokens.joined(separator: " ")
    }

    private static func stringArray(_ raw: Any?) -> [String] {
        guard let arr = raw as? [Any] else { return [] }
        return arr.compactMap { entry -> String? in
            if let s = entry as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            if let dict = entry as? [String: Any] {
                let name = stringValue(dict["name"] ?? dict["title"])
                return name.isEmpty ? nil : name
            }
            return nil
        }
    }

    /// Parses Douban `card_subtitle` (e.g. `"2025 / 美国 / 科幻 冒险 / 导演名 / 演员A 演员B 演员C"`)
    /// into clean structured `year`, `area`, `tag`, `director`, and `actor` fields.
    public static func parseDoubanCardSubtitle(
        _ rawSubtitle: String,
        explicitYear: String = "",
        explicitDirectors: [String] = [],
        explicitActors: [String] = []
    ) -> DoubanCardSubtitleMeta {
        let cardSub = rawSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let subParts = cardSub
            .components(separatedBy: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var year = extractFourDigitYear(explicitYear)
        var areaIndex = 1
        if let first = subParts.first {
            let firstYear = extractFourDigitYear(first)
            if !firstYear.isEmpty {
                if year.isEmpty { year = firstYear }
                areaIndex = 1
            } else {
                areaIndex = 0
            }
        }
        if year.isEmpty {
            year = explicitYear.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let genreIndex = areaIndex + 1
        let directorIndex = areaIndex + 2
        let actorIndex = areaIndex + 3

        let parsedArea: String = {
            guard areaIndex < subParts.count else { return "" }
            return subParts[areaIndex]
                .components(separatedBy: CharacterSet.whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }()

        var parsedTag = ""
        var shortGenre = ""
        if genreIndex < subParts.count {
            let tokens = subParts[genreIndex]
                .components(separatedBy: CharacterSet.whitespacesAndNewlines)
                .filter { !$0.isEmpty }
            parsedTag = tokens.joined(separator: " / ")
            shortGenre = tokens.prefix(2).joined(separator: " / ")
        }

        var parsedDirector = explicitDirectors.joined(separator: ", ")
        var parsedActor = explicitActors.joined(separator: ", ")

        let isVarietyShow = parsedTag.contains("真人秀")
            || parsedTag.contains("脱口秀")
            || parsedTag.contains("综艺")
            || parsedTag.contains("访谈")

        if actorIndex < subParts.count {
            if parsedDirector.isEmpty && directorIndex < subParts.count {
                parsedDirector = normalizeCreditNameList(subParts[directorIndex])
            }
            if parsedActor.isEmpty {
                let trailing = subParts[actorIndex...].joined(separator: " / ")
                parsedActor = normalizeCreditNameList(trailing)
            }
        } else if directorIndex < subParts.count {
            let trailing = subParts[directorIndex]
            let normalizedTrailing = normalizeCreditNameList(trailing)
            let nameCount = normalizedTrailing
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .count
            if isVarietyShow && nameCount >= 2 && parsedActor.isEmpty {
                parsedActor = normalizedTrailing
            } else if parsedDirector.isEmpty {
                parsedDirector = normalizedTrailing
            } else if parsedActor.isEmpty && normalizedTrailing != parsedDirector {
                parsedActor = normalizedTrailing
            }
        }

        return DoubanCardSubtitleMeta(
            year: year,
            area: parsedArea,
            tag: parsedTag,
            shortGenre: shortGenre,
            director: parsedDirector,
            actor: parsedActor
        )
    }

    /// Extracts real plot/summary or honor tagline from a Douban item dictionary.
    /// Never duplicates raw `card_subtitle` into `description` when structured fields were extracted.
    public static func extractDoubanDescription(
        from raw: [String: Any],
        cardSubtitle: String,
        hasStructuredMeta: Bool
    ) -> String {
        let trimmedSub = cardSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        for key in ["intro", "summary", "description"] {
            let candidate = stringValue(raw[key])
            if !candidate.isEmpty && candidate != trimmedSub {
                return candidate
            }
        }
        if let commentStr = raw["comment"] as? String {
            let trimmed = commentStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != trimmedSub {
                return trimmed
            }
        } else if let commentDict = raw["comment"] as? [String: Any] {
            for key in ["comment", "text", "content", "description"] {
                let candidate = stringValue(commentDict[key])
                if !candidate.isEmpty && candidate != trimmedSub {
                    return candidate
                }
            }
        }
        if let honors = raw["honor_infos"] as? [[String: Any]] {
            for honor in honors {
                let sub = stringValue(honor["subtitle"])
                if !sub.isEmpty { return sub }
                let title = stringValue(honor["title"])
                if !title.isEmpty {
                    let rank = (honor["rank"] as? NSNumber)?.intValue ?? 0
                    return rank > 0 ? "\(title) 第\(rank)名" : title
                }
            }
        }
        if !hasStructuredMeta && !trimmedSub.isEmpty && !trimmedSub.contains("/") {
            return trimmedSub
        }
        return ""
    }

    public static func normalizeDoubanImageUrl(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if s.hasPrefix("//") {
            s = "https:\(s)"
        }
        let cleaned = URLComponents(string: s) != nil ? s : CmsParser.cleanPosterUrl(s)
        guard var comps = URLComponents(string: cleaned) else {
            return cleaned
        }
        let schemeLower = comps.scheme?.lowercased() ?? ""
        if schemeLower == "http" {
            comps.scheme = "https"
        } else if schemeLower != "https" {
            return ""
        }
        if comps.host?.lowercased() == "img9.doubanio.com" {
            comps.host = "img3.doubanio.com"
        }
        if comps.path.contains("/s_ratio_poster/") {
            comps.path = comps.path.replacingOccurrences(of: "/s_ratio_poster/", with: "/l_ratio_poster/")
        } else if comps.path.contains("/m_ratio_poster/") {
            comps.path = comps.path.replacingOccurrences(of: "/m_ratio_poster/", with: "/l_ratio_poster/")
        } else if comps.path.contains("/view/photo/s/public/") {
            comps.path = comps.path.replacingOccurrences(of: "/view/photo/s/public/", with: "/view/photo/l/public/")
        } else if comps.path.contains("/view/photo/m/public/") {
            comps.path = comps.path.replacingOccurrences(of: "/view/photo/m/public/", with: "/view/photo/l/public/")
        }
        if comps.path.lowercased().hasSuffix(".webp") {
            comps.path = String(comps.path.dropLast(5)) + ".jpg"
        }
        return comps.string ?? cleaned
    }

    /// Parses both Douban Rexxar (`subject_collection_items`) and `new_search_subjects` (`data`)
    /// JSON payloads into metadata-only `CmsVideo` entries and upgrades posters to HD `/l_ratio_poster/`.
    public static func parseDoubanDiscoveryJson(_ jsonData: Data, moduleId: String) -> [CmsVideo] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
              let rawList = (decoded["subject_collection_items"] ?? decoded["data"]) as? [[String: Any]]
        else {
            return []
        }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        var newBackdrops: [String: String] = [:]
        var newGenres: [String: String] = [:]

        for raw in rawList {
            let title = ((raw["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let originalTitle = stringValue(raw["original_title"])
            let cardSub = stringValue(raw["card_subtitle"])
            let parsedMeta = parseDoubanCardSubtitle(
                cardSub,
                explicitYear: stringValue(raw["year"]),
                explicitDirectors: stringArray(raw["directors"]),
                explicitActors: stringArray(raw["actors"] ?? raw["casts"])
            )
            let plotDescription = extractDoubanDescription(
                from: raw,
                cardSubtitle: cardSub,
                hasStructuredMeta: parsedMeta.hasStructuredMeta
            )
            guard FranchiseAttributionEngine.evaluate(
                title: title,
                originalTitle: originalTitle,
                subtitle: cardSub.isEmpty ? parsedMeta.tag : cardSub,
                intro: plotDescription,
                forModule: moduleId
            ) == .allow else {
                continue
            }

            let rawDedupKey = CanonicalTitleCleaner.normalizeIdentityKey(title)
            let dedupKey = rawDedupKey.isEmpty ? title.lowercased() : rawDedupKey
            guard seen.insert(dedupKey).inserted else { continue }
            let id = stringValue(raw["id"])

            var poster = ""
            if let pic = raw["pic"] as? [String: Any] {
                poster = (stringValue(pic["large"]).isEmpty ? stringValue(pic["normal"]) : stringValue(pic["large"]))
            }
            if poster.isEmpty {
                if let cover = raw["cover"] as? [String: Any] {
                    poster = stringValue(cover["url"])
                } else {
                    poster = stringValue(raw["cover"])
                }
            }
            poster = normalizeDoubanImageUrl(poster)

            var backdrop = ""
            if let photos = raw["photos"] as? [Any] {
                for entry in photos {
                    let u: String
                    if let s = entry as? String {
                        u = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if let m = entry as? [String: Any] {
                        u = stringValue(m["url"])
                    } else {
                        u = ""
                    }
                    if !u.isEmpty {
                        backdrop = normalizeDoubanImageUrl(u)
                        if !backdrop.isEmpty { break }
                    }
                }
            }

            var score: Double?
            if let rating = raw["rating"] as? [String: Any],
               let num = rating["value"] as? NSNumber,
               num.doubleValue > 0
            {
                score = num.doubleValue
            } else if let rateVal = Double(stringValue(raw["rate"])), rateVal > 0 {
                score = rateVal
            }

            let remarks: String
            if let s = score {
                remarks = String(format: "豆瓣 %.1f", s)
            } else if !parsedMeta.shortGenre.isEmpty {
                remarks = parsedMeta.shortGenre
            } else {
                remarks = parsedMeta.year
            }

            let videoId = !id.isEmpty ? "curated:\(moduleId):\(id)" : "curated:\(moduleId):\(out.count)"
            if !backdrop.isEmpty { newBackdrops[videoId] = backdrop }
            if !parsedMeta.shortGenre.isEmpty { newGenres[videoId] = parsedMeta.shortGenre }

            out.append(
                CmsVideo(
                    id: videoId,
                    title: title,
                    poster: poster,
                    remarks: remarks,
                    year: parsedMeta.year,
                    area: parsedMeta.area,
                    actor: parsedMeta.actor,
                    director: parsedMeta.director,
                    description: plotDescription,
                    tag: parsedMeta.tag,
                    doubanScore: score,
                    backdropUrl: backdrop
                )
            )
            if out.count >= 16 { break }
        }

        if !newBackdrops.isEmpty || !newGenres.isEmpty {
            state.lock.lock()
            for (k, v) in newBackdrops { state.backdropById[k] = v }
            for (k, v) in newGenres { state.genreById[k] = v }
            state.lock.unlock()
        }
        return out
    }

    // MARK: - Title Fuzzy Matching Helpers

    private static let bracketQualityRegex = try! NSRegularExpression(
        pattern: #"[\(\[（【].*?(?:4k|hdr|臻彩|杜比|蓝光|国语|粤语|中字|未删减|完整版|高清|hd|1080p|2160p|抢先|tc|ts).*?[\)\]）】]"#,
        options: [.caseInsensitive]
    )
    private static let punctuationStripRegex = try! NSRegularExpression(
        pattern: #"[\s:：·\-—_,.，。!！?？《》「」]+"#,
        options: []
    )

    public static func normalizeMatchKey(_ title: String) -> String {
        var s = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return "" }
        s = bracketQualityRegex.stringByReplacingMatches(
            in: s,
            range: NSRange(s.startIndex..., in: s),
            withTemplate: ""
        )
        s = punctuationStripRegex.stringByReplacingMatches(
            in: s,
            range: NSRange(s.startIndex..., in: s),
            withTemplate: ""
        )
        return s
    }

    public static func titleMatchScore(targetTitle: String, candidateTitle: String) -> Int {
        let a = normalizeMatchKey(targetTitle)
        let b = normalizeMatchKey(candidateTitle)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 100 }
        if areZhiDeEquivalentTitles(a, b) { return 95 }
        if b.hasPrefix(a) || a.hasPrefix(b) { return 80 }
        if b.contains(a) || a.contains(b) { return 60 }
        return 0
    }

    /// Returns true when two normalized Chinese titles (especially 4-character titles such as
    /// `神之乐团` vs `神的乐团`) have identical length (>= 3) and differ solely by `之` <-> `的`.
    public static func areZhiDeEquivalentTitles(_ a: String, _ b: String) -> Bool {
        let charsA = Array(a)
        let charsB = Array(b)
        guard charsA.count >= 3, charsA.count == charsB.count else { return false }
        var sawZhiDeSwap = false
        for idx in 0..<charsA.count {
            let ca = charsA[idx]
            let cb = charsB[idx]
            if ca == cb { continue }
            if (ca == "之" && cb == "的") || (ca == "的" && cb == "之") {
                sawZhiDeSwap = true
                continue
            }
            return false
        }
        return sawZhiDeSwap
    }

    // MARK: - Private Helpers

    private static func deduplicate(_ videos: [CmsVideo]) -> [CmsVideo] {
        var seen = Set<String>()
        var out: [CmsVideo] = []
        for v in videos {
            let key = v.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(v)
        }
        return out
    }

    private static func stringValue(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }

    private static func videoToSnapshotDict(_ v: CmsVideo) -> [String: Any] {
        var out: [String: Any] = [
            "id": v.id,
            "title": v.title,
        ]
        if !v.poster.isEmpty { out["poster"] = v.poster }
        if !v.backdropUrl.isEmpty { out["backdropUrl"] = v.backdropUrl }
        if !v.logoUrl.isEmpty { out["logoUrl"] = v.logoUrl }
        if !v.remarks.isEmpty { out["remarks"] = v.remarks }
        if !v.year.isEmpty { out["year"] = v.year }
        if !v.area.isEmpty { out["area"] = v.area }
        if !v.actor.isEmpty { out["actor"] = v.actor }
        if !v.director.isEmpty { out["director"] = v.director }
        if !v.description.isEmpty { out["description"] = v.description }
        if !v.tag.isEmpty { out["tag"] = v.tag }
        if let score = v.doubanScore { out["doubanScore"] = score }
        if let rt = v.rtScore { out["rtScore"] = rt }
        return out
    }

    private static func videoFromSnapshotDict(_ dict: [String: Any]) -> CmsVideo? {
        let title = stringValue(dict["title"])
        guard !title.isEmpty else { return nil }
        return CmsVideo(
            id: stringValue(dict["id"]),
            title: title,
            poster: stringValue(dict["poster"]),
            remarks: stringValue(dict["remarks"]),
            year: stringValue(dict["year"]),
            area: stringValue(dict["area"]),
            actor: stringValue(dict["actor"]),
            director: stringValue(dict["director"]),
            description: stringValue(dict["description"]),
            tag: stringValue(dict["tag"]),
            doubanScore: (dict["doubanScore"] as? NSNumber)?.doubleValue,
            rtScore: (dict["rtScore"] as? NSNumber)?.intValue,
            backdropUrl: stringValue(dict["backdropUrl"]),
            logoUrl: stringValue(dict["logoUrl"])
        )
    }
}
