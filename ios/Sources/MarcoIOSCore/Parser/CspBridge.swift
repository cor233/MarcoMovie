// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Cross-platform native compatibility bridge for built-in TVBox `csp_*` and
/// `drpy2.min.js` sites (`csp_Douban`, `csp_AppYsV2`/`AppV1Vod`, `csp_Bili`,
/// `csp_FirstAid`, `csp_Tuxiaobei`, `csp_MyDrive`/`csp_Config`/`csp_Push`,
/// `csp_Huya`, `csp_Douyu`) on iOS 14+ and macOS 13+.
public final class CspBridge: @unchecked Sendable {
    public static let shared = CspBridge()

    public struct BackendEndpoint: Hashable, Sendable {
        public var name: String
        public var api: String
        public var aesKey: String
        public var aesIv: String
        public var ua: String
        public var token: String
        public var isDomainPoolTxt: Bool

        public init(
            name: String,
            api: String,
            aesKey: String = "",
            aesIv: String = "",
            ua: String = "",
            token: String = "",
            isDomainPoolTxt: Bool = false
        ) {
            self.name = name
            self.api = api
            self.aesKey = aesKey
            self.aesIv = aesIv
            self.ua = ua
            self.token = token
            self.isDomainPoolTxt = isDomainPoolTxt
        }

        public func withApi(_ newApi: String, isDomainPoolTxt: Bool = false) -> BackendEndpoint {
            BackendEndpoint(
                name: name,
                api: newApi,
                aesKey: aesKey,
                aesIv: aesIv,
                ua: ua,
                token: token,
                isDomainPoolTxt: isDomainPoolTxt
            )
        }
    }

    private static let mobileSafariUa =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let desktopSafariUa =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.15"

    private let httpClient: ResilientHttpClient
    private let customFetcher: CspTextFetcher?
    private let customBytesFetcher: CspBytesFetcher?
    private let backendLock = NSLock()
    private var homeBackendBySite: [String: BackendEndpoint] = [:]
    private var probedEndpointByOrigin: [String: String] = [:]
    private var domainPoolCache: [String: [BackendEndpoint]] = [:]

    public init(
        session: URLSession? = nil,
        textFetcher: CspTextFetcher? = nil,
        jarBytesFetcher: CspBytesFetcher? = nil,
        httpClient: ResilientHttpClient? = nil
    ) {
        if let httpClient = httpClient {
            self.httpClient = httpClient
        } else if let session = session {
            self.httpClient = ResilientHttpClient(session: session)
        } else {
            self.httpClient = .shared
        }
        self.customFetcher = textFetcher
        self.customBytesFetcher = jarBytesFetcher
    }

    // MARK: - Static Site Classifiers

    public static func isBannerNoticeSite(_ site: CmsSite) -> Bool {
        let n = site.name.lowercased()
        return n.contains("免费分享")
            || n.contains("更新日期")
            || n.contains("防失联")
            || n.contains("公众号")
            || n.contains("发布页")
            || n.contains("网址发布")
            || n.contains("谨防")
            || n.contains("禁商用")
            || n.contains("仅供学习")
            || (n.contains("请先点击") && n.contains("配置"))
    }

    public static func isPickerHiddenUtilitySite(_ site: CmsSite) -> Bool {
        let lowerKey = site.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = site.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return lowerKey == "cc"
            || lowerKey == "push_agent"
            || lowerApi == "csp_about"
            || lowerApi.hasPrefix("csp_push")
            || name.contains("请勿信")
            || isBannerNoticeSite(site)
    }

    /// Identifies auxiliary Douban group/search notice entries (e.g.
    /// `csp_DoubanSearch` / `群...┃豆瓣搜索`) so primary `csp_Douban` or real VOD
    /// sites are preferred when selecting the default Home source.
    public static func isDoubanSearchUtilitySite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerKey = site.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowerApi == "csp_doubansearch"
            || lowerKey.hasSuffix("_douban_search")
            || (isDoubanSite(site) && site.name.contains("群") && site.name.contains("搜索"))
    }

    /// Identifies non-playable guide, directory, recommendation, banner notice, QR-login,
    /// and utility entries (e.g., `csp_Douban`, `片单 | <修复夸父扫码>`, `配置中心`, `推送`)
    /// that must not waste cross-site search slots or default Home VOD selection.
    public static func isGuideOrDirectorySite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = site.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return isBannerNoticeSite(site)
            || isPickerHiddenUtilitySite(site)
            || isDoubanSearchUtilitySite(site)
            || isDoubanSite(site)
            || isMyDriveSite(site)
            || (isExternalLibrarySite(site) && !site.isExternalMediaLibrary)
            || lowerApi.hasPrefix("csp_douban")
            || lowerApi.hasPrefix("csp_newdouban")
            || name.contains("片单")
            || name.contains("扫码")
    }

    /// True when `site` is either a configured native external media library or a TVBox
    /// external media library CSP marker (`csp_EmbyGuard`, `csp_AListGuard`, `csp_WebDAVGuard`).
    public static func isExternalLibrarySite(_ site: CmsSite) -> Bool {
        site.isExternalLibrarySite
    }

    /// True when `site` is a directly browseable & playable VOD/script/netdisk
    /// source rather than a Douban recommendation list, guide/directory, or utility entry.
    public static func isPrimaryPlayableVodSite(_ site: CmsSite) -> Bool {
        site.supported && !isGuideOrDirectorySite(site)
    }

    public static func isDoubanApi(_ rawApi: String) -> Bool {
        let lower = rawApi.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower == "csp_newdouban" || lower == "csp_newdoubanguard" {
            return true
        }
        return CmsSite.cspVariantCandidates(lower).contains { cand in
            cand == "csp_douban"
                || cand == "csp_newdouban"
                || cand.contains("doudou")
                || cand.contains("douban")
        }
    }

    public static func isDoubanSite(_ site: CmsSite) -> Bool {
        if isBannerNoticeSite(site) { return true }
        let lowerName = site.name.lowercased()
        return isDoubanApi(site.api)
            || lowerName.contains("豆豆")
            || lowerName.contains("豆瓣")
    }

    public static func isMyDriveSite(_ site: CmsSite) -> Bool {
        if isBannerNoticeSite(site) { return false }
        let lowerApi = site.api.lowercased()
        let lowerName = site.name.lowercased()
        let lowerKey = site.key.lowercased()
        return lowerApi.contains("mydrive")
            || lowerApi.contains("panwebshare")
            || lowerApi.contains("panconfig")
            || lowerApi.contains("configcenter")
            || lowerApi.contains("localconfig")
            || lowerApi.contains("wexconfig")
            || lowerApi.contains("wexokconfig")
            || lowerApi.contains("mypan")
            || lowerApi == "csp_config"
            || lowerApi == "csp_configcenter"
            || lowerApi.hasPrefix("csp_push")
            || lowerKey.contains("mydrive")
            || lowerKey.contains("configcenter")
            || lowerKey.contains("wexconfig")
            || lowerKey.contains("panconfig")
            || lowerKey == "config"
            || lowerKey == "push_agent"
            || lowerName.contains("我的云盘")
            || lowerName.contains("我的网盘")
            || lowerName.contains("云盘配置")
            || lowerName.contains("网盘配置")
            || lowerName.contains("配置中心")
    }

    public static func isBiliApi(_ rawApi: String) -> Bool {
        let lower = rawApi.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower == "csp_biliys" || lower == "csp_biliysguard" || lower == "csp_biliguard" {
            return true
        }
        return CmsSite.cspVariantCandidates(lower).contains { cand in
            cand == "csp_bili" || cand == "csp_biliys" || cand.contains("bili")
        }
    }

    public static func isBiliSite(_ site: CmsSite) -> Bool {
        let lowerKey = site.key.lowercased()
        return isBiliApi(site.api) || lowerKey.contains("bili")
    }

    public static func isFirstAidSite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.lowercased()
        let lowerName = site.name.lowercased()
        return lowerApi.contains("firstaid") || lowerName.contains("急救")
    }

    public static func isTuxiaobeiSite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.lowercased()
        let lowerKey = site.key.lowercased()
        let lowerName = site.name.lowercased()
        let lowerExt = site.ext.lowercased()
        return lowerApi.contains("tuxiaobei")
            || lowerApi.contains("childrenaitutu")
            || lowerKey.contains("兔小贝")
            || lowerName.contains("兔小贝")
            || lowerExt.contains("tuxiaobei")
            || lowerExt.contains("兔小贝")
            || lowerExt.contains("%e5%85%94%e5%b0%8f%e8%b4%9d")
    }

    public static func isHuyaSite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.lowercased()
        let lowerKey = site.key.lowercased()
        let lowerName = site.name.lowercased()
        let lowerExt = site.ext.lowercased()
        return lowerApi.contains("huya")
            || lowerKey.contains("虎牙")
            || lowerKey.contains("huya")
            || lowerName.contains("虎牙")
            || lowerExt.contains("huya")
            || lowerExt.contains("虎牙")
    }

    public static func isDouyuSite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.lowercased()
        let lowerKey = site.key.lowercased()
        let lowerName = site.name.lowercased()
        let lowerExt = site.ext.lowercased()
        return lowerApi.contains("douyu")
            || lowerKey.contains("斗鱼")
            || lowerKey.contains("douyu")
            || lowerName.contains("斗鱼")
            || lowerExt.contains("douyu")
            || lowerExt.contains("斗鱼")
    }

    private static func normalizedBaseApi(_ site: CmsSite) -> String {
        CmsSite.stripCspVariantSuffixes(site.api)
    }

    public static func isAppRjSite(_ site: CmsSite) -> Bool {
        let base = normalizedBaseApi(site)
        return base == "csp_apprj" || base.hasPrefix("csp_apprj")
    }

    public static func isAppFoxSite(_ site: CmsSite) -> Bool {
        let base = normalizedBaseApi(site)
        return base == "csp_appfox" || base.hasPrefix("csp_appfox")
    }

    public static func isNanguaSite(_ site: CmsSite) -> Bool {
        let base = normalizedBaseApi(site)
        return base == "csp_nangua" || base.hasPrefix("csp_nangua")
    }

    public static func isLiteAppleSite(_ site: CmsSite) -> Bool {
        let base = normalizedBaseApi(site)
        return base == "csp_liteapple" || base.hasPrefix("csp_liteapple")
    }

    private static func isExplicitAppApi(_ site: CmsSite) -> Bool {
        let base = normalizedBaseApi(site)
        return base == "csp_appv1"
            || base == "csp_appv2"
            || base == "csp_appv3"
            || base == "csp_app"
            || base == "csp_appys"
            || base == "csp_appysv2"
            || base == "csp_appv1vod"
            || base.hasPrefix("csp_appys")
            || isAppRjSite(site)
            || isAppFoxSite(site)
            || isNanguaSite(site)
            || isLiteAppleSite(site)
    }

    public static func isAppYsSite(_ site: CmsSite) -> Bool {
        if isExplicitAppApi(site) {
            let backends = structuredBackendsForSite(site)
            return !backends.isEmpty || !site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let backends = structuredBackendsForSite(site)
        guard !backends.isEmpty else { return false }
        return backends.contains {
            isAppV2Endpoint($0.api) || isAppV1VodEndpoint($0.api) || isLiteAppleEndpoint($0.api)
        }
    }

    public static func isNetdiskSite(_ site: CmsSite) -> Bool {
        if isExplicitAppApi(site) { return false }
        if isMyDriveSite(site) { return true }
        let lowerApi = site.api.lowercased()
        let lowerName = site.name.lowercased()
        let lowerKey = site.key.lowercased()
        if lowerName.contains("秒播")
            || lowerApi.hasPrefix("csp_wex")
            || lowerApi.contains("ikanbot")
            || lowerApi.contains("yiys")
        {
            return false
        }
        let apiHints = [
            "wogg", "ainew", "qwmkv", "soai", "sokaka", "seedhub", "pansou",
            "s_zps", "ypanso", "bpanso", "yiso", "panta", "kkss", "ucss",
            "uuss", "quark", "baidu", "alipan", "aliyundrive",
        ]
        if apiHints.contains(where: { lowerApi.contains($0) }) { return true }
        let nameHints = [
            "玩偶", "木偶", "多多", "虎斑", "盘库", "蜡笔", "至臻", "闪电",
            "聚剧", "四盘", "盘搜", "易搜", "盘她", "盘他", "夸父", "优汐",
            "嘟嘟", "阿狸", "抠抠", "土豆", "米粒", "下饭", "小米", "二小",
            "欧哥", "奥秘", "团长", "雷鲸", "花卷", "观影", "七味", "快影",
            "4k", "云盘",
        ]
        if nameHints.contains(where: { lowerName.contains($0) }) { return true }
        let keyHints = ["wogg", "seedhub", "zpan", "yiso", "ypanso", "bpanso"]
        return keyHints.contains(where: { lowerKey.contains($0) })
    }

    public static func hasBuiltinAdapter(_ site: CmsSite) -> Bool {
        let trimmedApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedApi.hasPrefix("csp_Local") { return false }
        if site.key == "mydrive" { return false }
        if CspRuleEngines.supports(site) { return true }
        if isAppYsSite(site) { return true }
        let isCspOrScript = site.type == 3 || site.isScriptOrJarApi || isBannerNoticeSite(site)
        guard isCspOrScript else { return false }
        if isDoubanSite(site)
            || isMyDriveSite(site)
            || isBiliSite(site)
            || isTuxiaobeiSite(site)
            || isFirstAidSite(site)
            || isHuyaSite(site)
            || isDouyuSite(site)
        {
            return true
        }
        return !structuredBackendsForSite(site).isEmpty
    }

    /// Selects the default site from `pool` using strict preference order:
    /// `preferredKey` -> `selectedKey` -> primary playable VOD -> non-banner/non-douban-search -> non-banner -> first.
    public static func selectDefaultSite(
        from pool: [CmsSite],
        preferredKey: String = "",
        selectedKey: String = ""
    ) -> CmsSite? {
        guard !pool.isEmpty else { return nil }
        let pref = preferredKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pref.isEmpty,
           let matched = pool.first(where: { $0.key == pref || $0.sourceKey == pref })
        {
            return matched
        }
        let sel = selectedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sel.isEmpty,
           let matched = pool.first(where: { $0.key == sel || $0.sourceKey == sel })
        {
            return matched
        }
        if let primary = pool.first(where: { isPrimaryPlayableVodSite($0) }) {
            return primary
        }
        if let clean = pool.first(where: {
            !isBannerNoticeSite($0) && !isPickerHiddenUtilitySite($0) && !isDoubanSearchUtilitySite($0)
        }) {
            return clean
        }
        if let nonSearch = pool.first(where: { !isBannerNoticeSite($0) && !isDoubanSearchUtilitySite($0) }) {
            return nonSearch
        }
        if let nonBanner = pool.first(where: { !isBannerNoticeSite($0) }) {
            return nonBanner
        }
        return pool.first
    }

    /// Listing redirects (`msearch:...`) may contain a catalogue ID before the actual title.
    public static func searchTitleForVideo(_ video: CmsVideo) -> String {
        if video.id.hasPrefix("msearch:") {
            let afterPrefix = String(video.id.dropFirst("msearch:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            for part in afterPrefix.components(separatedBy: "###") {
                let candidate = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.isEmpty { continue }
                if candidate.allSatisfy(\.isNumber) { continue }
                let lower = candidate.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") { continue }
                return candidate
            }
        }
        return video.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDomainPoolUrl(_ urlStr: String) -> Bool {
        let lower = urlStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pathNoQuery = lower.components(separatedBy: "?").first ?? lower
        return pathNoQuery.hasSuffix(".txt") || pathNoQuery.hasSuffix(".json")
    }

    private static func looksLikeUserAgent(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("mozilla/")
            || lower.contains("okhttp/")
            || lower.contains("dalvik/")
            || lower.contains("applewebkit")
            || text.contains(" ")
    }

    /// Extracts structured HTTP(S) MacCMS/AppYs/AppRJ/AppFox/Nangua/LiteApple backend endpoints
    /// from `site.api` and `site.ext`, cleanly handling pipe-delimited (`host|key|iv` / `host|ua`),
    /// multi-endpoint (`url1#url2` / `name$url`), JSON, Base64, and `.txt`/`.json` domain-pool URLs.
    public static func structuredBackendsForSite(_ site: CmsSite) -> [BackendEndpoint] {
        let explicitApp = isExplicitAppApi(site)
        if (!explicitApp && (site.isGuardPortedSource || isNetdiskSite(site)))
            || isExternalLibrarySite(site)
            || CspRuleEngines.supports(site)
            || isBiliSite(site)
            || isDoubanSite(site)
            || isMyDriveSite(site)
            || isTuxiaobeiSite(site)
            || isFirstAidSite(site)
            || isHuyaSite(site)
            || isDouyuSite(site)
        {
            return []
        }
        if site.key == "html" && site.name == "HTML" { return [] }

        let trimmedApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHtmlSiteExt: Bool = {
            if explicitApp { return false }
            guard let re = try? NSRegularExpression(
                pattern: #"^csp_(?:libvio|newcz|sixv.*|xb6v.*|dy6v.*|6v.*|guanying.*|ainewguanying.*|s_zps.*|wogg.*|seedhub.*|ypanso.*|bpanso.*|kkss.*|uuss.*|push.*)$"#,
                options: [.caseInsensitive]
            ) else { return false }
            return re.firstMatch(in: trimmedApi, range: NSRange(trimmedApi.startIndex..., in: trimmedApi)) != nil
        }()

        let defaultName = site.name.isEmpty ? "默认线路" : site.name
        var endpoints: [BackendEndpoint] = []
        var seen = Set<String>()

        func addEndpoint(
            _ raw: String,
            name: String? = nil,
            aesKey: String = "",
            aesIv: String = "",
            ua: String = "",
            token: String = ""
        ) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // Never accept an unsplit composite string containing pipes, hashes, or whitespace
            guard !t.isEmpty,
                  !t.contains("|"),
                  !t.contains("#"),
                  !t.contains("\n"),
                  !t.contains("\r"),
                  !t.contains(" ")
            else { return }
            let lower = t.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return }
            let pathNoQuery = lower.components(separatedBy: "?").first ?? lower
            if pathNoQuery.hasSuffix(".jar")
                || pathNoQuery.hasSuffix(".js")
                || pathNoQuery.hasSuffix(".mjs")
                || pathNoQuery.hasSuffix(".py")
            {
                return
            }
            let isPool = isDomainPoolUrl(t)
            let resolvedUa = ua.isEmpty ? site.ua : ua
            let dedupKey = "\(t)|\(aesKey)|\(aesIv)|\(resolvedUa)|\(token)"
            if seen.insert(dedupKey).inserted {
                endpoints.append(
                    BackendEndpoint(
                        name: (name?.isEmpty == false ? name! : defaultName),
                        api: t,
                        aesKey: aesKey,
                        aesIv: aesIv,
                        ua: resolvedUa,
                        token: token,
                        isDomainPoolTxt: isPool
                    )
                )
            }
        }

        func parseTextSegment(_ rawSegment: String) {
            let seg = rawSegment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seg.isEmpty else { return }

            if seg.contains("|") {
                let parts = seg.components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let first = parts.first ?? ""
                let firstLower = first.lowercased()
                let restHasUrl = parts.dropFirst().contains {
                    let l = $0.lowercased()
                    return l.hasPrefix("http://") || l.hasPrefix("https://")
                }
                if (firstLower.hasPrefix("http://") || firstLower.hasPrefix("https://")) && !restHasUrl {
                    var aesKey = ""
                    var aesIv = ""
                    var ua = ""
                    var token = ""
                    for p in parts.dropFirst() where !p.isEmpty {
                        if looksLikeUserAgent(p) {
                            if ua.isEmpty { ua = p }
                        } else if aesKey.isEmpty && (p.count == 16 || p.count == 32) {
                            aesKey = p
                        } else if !aesKey.isEmpty && aesIv.isEmpty && (p.count == 16 || p.count == 32) {
                            aesIv = p
                        } else if token.isEmpty {
                            token = p
                        }
                    }
                    if !aesKey.isEmpty && aesIv.isEmpty { aesIv = aesKey }
                    addEndpoint(first, aesKey: aesKey, aesIv: aesIv, ua: ua, token: token)
                } else {
                    for p in parts {
                        parseTextSegment(p)
                    }
                }
                return
            }

            if seg.contains("$") {
                let dollarParts = seg.components(separatedBy: "$")
                if dollarParts.count == 2 {
                    let lhs = dollarParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    let rhs = dollarParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    let rhsLower = rhs.lowercased()
                    if rhsLower.hasPrefix("http://") || rhsLower.hasPrefix("https://") {
                        addEndpoint(rhs, name: lhs.isEmpty ? defaultName : lhs)
                        return
                    }
                }
                for p in dollarParts {
                    addEndpoint(p)
                }
                return
            }

            addEndpoint(seg)
        }

        func parseJsonObject(_ obj: [String: Any]) {
            let aesKey = stringValue(obj["dataKey"] ?? obj["aesKey"] ?? obj["key"])
            let aesIv = stringValue(obj["dataIv"] ?? obj["aesIv"] ?? obj["iv"]).nonEmptyOrFallback(aesKey)
            let ua = stringValue(obj["ua"] ?? obj["userAgent"] ?? obj["User-Agent"])
            let token = stringValue(obj["token"])
            for k in ["api", "url", "host", "site", "apiUrl", "domain", "server"] {
                if let v = obj[k] as? String {
                    if v.contains("|") || v.contains("#") || v.contains("\n") {
                        for line in v.components(separatedBy: CharacterSet(charactersIn: "#\r\n")) {
                            parseTextSegment(line)
                        }
                    } else {
                        addEndpoint(v, aesKey: aesKey, aesIv: aesIv, ua: ua, token: token)
                    }
                }
            }
            for arrKey in ["urls", "domains", "hosts", "apis", "list"] {
                if let arr = obj[arrKey] as? [Any] {
                    for item in arr {
                        if let s = item as? String {
                            addEndpoint(s, aesKey: aesKey, aesIv: aesIv, ua: ua, token: token)
                        } else if let sub = item as? [String: Any] {
                            let subName = stringValue(sub["name"])
                            let subUrl = stringValue(sub["url"] ?? sub["api"] ?? sub["host"])
                            if !subUrl.isEmpty {
                                addEndpoint(subUrl, name: subName, aesKey: aesKey, aesIv: aesIv, ua: ua, token: token)
                            }
                        }
                    }
                }
            }
        }

        addEndpoint(site.api)
        let ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ext.isEmpty && !isHtmlSiteExt {
            if ext.hasPrefix("{") {
                if let obj = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(ext).utf8))) as? [String: Any] {
                    parseJsonObject(obj)
                }
            } else {
                let hasRawUrl = ext.lowercased().contains("http://") || ext.lowercased().contains("https://")
                if hasRawUrl {
                    let blocks = ext.components(separatedBy: CharacterSet(charactersIn: "#;\r\n,"))
                    for block in blocks {
                        parseTextSegment(block)
                    }
                } else {
                    var b64 = ext
                    if b64.lowercased().hasPrefix("base64://") {
                        b64 = String(b64.dropFirst("base64://".count))
                    }
                    b64 = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                    while b64.count % 4 != 0 { b64.append("=") }
                    if let data = Data(base64Encoded: b64) {
                        let decoded = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
                        if decoded.hasPrefix("{"),
                           let obj = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(decoded).utf8))) as? [String: Any]
                        {
                            parseJsonObject(obj)
                        } else {
                            for block in decoded.components(separatedBy: CharacterSet(charactersIn: "#;\r\n,")) {
                                parseTextSegment(block)
                            }
                        }
                    }
                }
            }
        }
        return endpoints
    }

    /// Extracts explicitly configured HTTP(S) MacCMS/AppYs backend URLs from `site.api` and `site.ext`.
    public static func backendsForSite(_ site: CmsSite) -> [(name: String, api: String)] {
        structuredBackendsForSite(site).map { (name: $0.name, api: $0.api) }
    }

    // MARK: - Public Async Client Methods

    public func homeContent(
        site: CmsSite
    ) async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        if CspRuleEngines.supports(site) {
            let payload = try await CspRuleEngines.homeContent(
                site: site,
                jarBytesFetcher: makeBytesFetcher(),
                fetchText: makeFetcher()
            )
            return (payload.categories, payload.listing.videos, payload.listing.filters)
        }
        if Self.isDoubanSite(site) {
            return try await fetchDoubanHome()
        }
        if Self.isMyDriveSite(site) {
            return fetchMyDriveHome()
        }
        if Self.isTuxiaobeiSite(site) {
            return try await fetchTuxiaobeiHome()
        }
        if Self.isFirstAidSite(site) {
            return try await fetchFirstAidHome()
        }
        if Self.isHuyaSite(site) {
            return try await fetchHuyaHome()
        }
        if Self.isDouyuSite(site) {
            return try await fetchDouyuHome()
        }
        if Self.isBiliSite(site) {
            return try await fetchBiliHome(site: site)
        }
        return try await fetchConfiguredHome(site: site)
    }

    public func categoryContent(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:]
    ) async throws -> CmsListing {
        if CspRuleEngines.supports(site) {
            return try await CspRuleEngines.categoryContent(
                site: site,
                categoryId: categoryId,
                page: page,
                filters: filters,
                jarBytesFetcher: makeBytesFetcher(),
                fetchText: makeFetcher()
            )
        }
        if Self.isDoubanSite(site) {
            return try await fetchDoubanCategory(categoryId: categoryId, page: page)
        }
        if Self.isMyDriveSite(site) {
            return fetchMyDriveCategory(categoryId: categoryId, page: page)
        }
        if Self.isTuxiaobeiSite(site) {
            return try await fetchTuxiaobeiCategory(categoryId: categoryId, page: page)
        }
        if Self.isFirstAidSite(site) {
            return try await fetchFirstAidCategory(categoryId: categoryId, page: page)
        }
        if Self.isHuyaSite(site) {
            return try await fetchHuyaCategory(categoryId: categoryId, page: page)
        }
        if Self.isDouyuSite(site) {
            return try await fetchDouyuCategory(categoryId: categoryId, page: page)
        }
        if Self.isBiliSite(site) {
            return try await fetchBiliSearch(keyword: categoryId, page: page)
        }
        return try await fetchConfiguredCategory(site: site, categoryId: categoryId, page: page, filters: filters)
    }

    public func searchContent(
        site: CmsSite,
        keyword: String,
        page: Int = 1
    ) async throws -> CmsListing {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CmsListing() }
        if CspRuleEngines.supports(site) {
            let videos = try await CspRuleEngines.searchContent(
                site: site,
                keyword: trimmed,
                page: page,
                jarBytesFetcher: makeBytesFetcher(),
                fetchText: makeFetcher()
            )
            return CmsListing(page: max(1, page), pageCount: 1, videos: videos)
        }
        if Self.isDoubanSite(site) || Self.isMyDriveSite(site) {
            return CmsListing()
        }
        if Self.isBiliSite(site) {
            return try await fetchBiliSearch(keyword: trimmed, page: page)
        }
        if Self.isFirstAidSite(site) {
            let (_, homeVideos, _) = try await fetchFirstAidHome()
            let lowerKw = trimmed.lowercased()
            let filtered = homeVideos.filter { $0.title.lowercased().contains(lowerKw) }
            return CmsListing(page: 1, pageCount: 1, videos: filtered)
        }
        return try await fetchConfiguredSearch(site: site, keyword: trimmed, page: page)
    }

    public func detailContent(site: CmsSite, videoId: String) async throws -> CmsVideo {
        let fallback = CmsVideo(id: videoId, title: videoId)
        return try await detailContent(site: site, video: fallback)
    }

    public func detailContent(site: CmsSite, video fallback: CmsVideo) async throws -> CmsVideo {
        if CspRuleEngines.supports(site) {
            return try await CspRuleEngines.detailContent(
                site: site,
                video: fallback,
                jarBytesFetcher: makeBytesFetcher(),
                fetchText: makeFetcher()
            )
        }
        if Self.isTuxiaobeiSite(site) {
            let cleanId: String = {
                if fallback.id.contains("$") {
                    let afterDollar = fallback.id.components(separatedBy: "$").last ?? fallback.id
                    return afterDollar.components(separatedBy: "@@").first ?? afterDollar
                }
                return fallback.id
            }()
            let epTitle = fallback.title.isEmpty ? "正片" : fallback.title
            return CmsVideo(
                id: fallback.id,
                title: fallback.title,
                poster: fallback.poster,
                remarks: fallback.remarks,
                year: fallback.year,
                area: fallback.area,
                actor: fallback.actor,
                director: fallback.director,
                description: fallback.description.isEmpty ? "儿童启蒙精选视频" : fallback.description,
                tag: fallback.tag,
                lines: [
                    CmsLine(
                        name: "启蒙直连",
                        episodes: [
                            CmsEpisode(
                                name: epTitle,
                                url: "https://www.tuxiaobei.com/play/\(cleanId)",
                                headers: ["User-Agent": Self.mobileSafariUa]
                            ),
                        ]
                    ),
                ]
            )
        }

        if Self.isFirstAidSite(site) {
            let cleanPath = fallback.id.hasPrefix("/") ? String(fallback.id.dropFirst()) : fallback.id
            let url = fallback.id.lowercased().hasPrefix("http")
                ? fallback.id
                : "https://m.youlai.cn/\(cleanPath)"
            let epTitle = fallback.title.isEmpty ? "正片" : fallback.title
            return CmsVideo(
                id: fallback.id,
                title: fallback.title,
                poster: fallback.poster,
                remarks: fallback.remarks,
                description: fallback.description.isEmpty ? "有来医生急救科普教学视频" : fallback.description,
                lines: [
                    CmsLine(
                        name: "教学视频",
                        episodes: [
                            CmsEpisode(
                                name: epTitle,
                                url: url,
                                headers: ["User-Agent": Self.mobileSafariUa]
                            ),
                        ]
                    ),
                ]
            )
        }

        if Self.isHuyaSite(site) {
            return try await fetchHuyaDetail(fallback: fallback)
        }

        if Self.isBiliSite(site) && fallback.id.hasPrefix("BV") {
            let detailed = try await fetchBiliDetail(fallback: fallback)
            if !detailed.lines.isEmpty {
                return detailed
            }
        }

        if Self.isDoubanSite(site) || Self.isMyDriveSite(site) || fallback.id.hasPrefix("msearch:") {
            return withoutLines(fallback)
        }
        if Self.isBiliSite(site) || Self.isDouyuSite(site) {
            return fallback
        }

        return try await fetchConfiguredDetail(site: site, fallback: fallback)
    }

    /// Resolves wrapper episode URLs (Bilibili playurl JSON, FirstAid Youlai HTML,
    /// Tuxiaobei HTML, Huya room JSON, or CspRuleEngines play page) into direct stream URLs.
    public func resolvePlayUrl(
        site: CmsSite,
        episodeUrl: String
    ) async throws -> (url: String, headers: [String: String])? {
        if CspRuleEngines.supports(site) {
            let resolved = try await CspRuleEngines.resolvePlayUrl(
                site: site,
                episodeUrl: episodeUrl,
                jarBytesFetcher: makeBytesFetcher(),
                fetchText: makeFetcher()
            )
            return resolved
        }

        let rawUrl = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawUrl.isEmpty else { return nil }
        let lowerUrl = rawUrl.lowercased()

        // 1. Tuxiaobei `/play/{id}` -> extract `video-src` MP4
        if lowerUrl.contains("tuxiaobei.com/play/") {
            let html = try await fetchText(url: rawUrl, headers: ["User-Agent": Self.mobileSafariUa])
            if let re = try? NSRegularExpression(
                pattern: #"video-src\s*=\s*["']([^"']+\.mp4[^"']*)["']"#,
                options: [.caseInsensitive]
            ),
               let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let r1 = Range(m.range(at: 1), in: html)
            {
                let rawMp4 = String(html[r1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawMp4.isEmpty {
                    let finalMp4 = rawMp4.hasPrefix("//") ? "https:\(rawMp4)" : rawMp4
                    return (finalMp4, ["User-Agent": Self.mobileSafariUa])
                }
            }
            return nil
        }

        // 2. Youlai FirstAid `/jijiu/article/...` -> extract `vod.youlai.cn` MP4
        if lowerUrl.contains("youlai.cn/jijiu/article/") || (lowerUrl.contains("youlai.cn/") && lowerUrl.hasSuffix(".html")) {
            let html = try await fetchText(url: rawUrl, headers: ["User-Agent": Self.mobileSafariUa])
            if let re = try? NSRegularExpression(
                pattern: #"https?://vod\.youlai\.cn/[^\s"'<>]+\.mp4(?:\?[^\s"'<>]*)?"#,
                options: [.caseInsensitive]
            ),
               let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let r0 = Range(m.range(at: 0), in: html)
            {
                let mp4 = String(html[r0]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !mp4.isEmpty {
                    return (mp4, ["User-Agent": Self.mobileSafariUa])
                }
            }
            return nil
        }

        // 3. Bilibili `api.bilibili.com/x/player/playurl` -> `data.durl[0].url`
        if lowerUrl.contains("api.bilibili.com/x/player/playurl") {
            let biliHeaders: [String: String] = [
                "User-Agent": Self.desktopSafariUa,
                "Referer": "https://www.bilibili.com/",
                "Cookie": ResilientHttpClient.bilibiliVisitorCookieHeader(),
            ]
            let jsonStr = try await fetchText(url: rawUrl, headers: biliHeaders)
            if let data = jsonStr.data(using: .utf8),
               let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let innerData = decoded["data"] as? [String: Any]
            {
                if let durl = innerData["durl"] as? [[String: Any]],
                   let first = durl.first,
                   let streamUrl = first["url"] as? String
                {
                    let trimmed = streamUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return (trimmed, biliHeaders)
                    }
                }
                if let dash = innerData["dash"] as? [String: Any],
                   let videos = dash["video"] as? [[String: Any]],
                   let first = videos.first,
                   let streamUrl = (first["baseUrl"] ?? first["base_url"]) as? String
                {
                    let trimmed = streamUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return (trimmed, biliHeaders)
                    }
                }
            }
            return nil
        }

        // 4. Huya room -> HLS `.m3u8`
        if lowerUrl.contains("huya.com/") && !lowerUrl.contains(".m3u8") {
            let lastPart = rawUrl.components(separatedBy: "/").last ?? ""
            let roomId = lastPart.components(separatedBy: "?").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !roomId.isEmpty {
                let jsonStr = try await fetchText(
                    url: "https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=\(Self.queryEncode(roomId))",
                    headers: ["User-Agent": Self.mobileSafariUa]
                )
                if let data = jsonStr.data(using: .utf8),
                   let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   let innerData = decoded["data"] as? [String: Any],
                   let stream = innerData["stream"] as? [String: Any],
                   let hls = stream["hls"] as? [String: Any],
                   let multiLine = hls["multiLine"] as? [[String: Any]],
                   let first = multiLine.first,
                   let streamUrl = first["url"] as? String
                {
                    let trimmed = streamUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return (trimmed, ["User-Agent": Self.mobileSafariUa])
                    }
                }
            }
            return nil
        }

        return nil
    }

    // MARK: - Douban (`csp_Douban` / `csp_DouDouGuard`)

    private static let doubanCategories: [CmsCategory] = [
        CmsCategory(id: "hot_gaia", name: "热播电影"),
        CmsCategory(id: "tv_hot", name: "热播剧集"),
        CmsCategory(id: "show_hot", name: "热播综艺"),
        CmsCategory(id: "movie", name: "电影筛选"),
        CmsCategory(id: "tv", name: "电视筛选"),
        CmsCategory(id: "rank_list_movie", name: "电影榜单"),
        CmsCategory(id: "rank_list_tv", name: "电视剧榜单"),
    ]

    private static func doubanCollectionCode(for categoryId: String) -> String {
        switch categoryId {
        case "hot_gaia": return "movie_hot_gaia"
        case "tv_hot": return "tv_hot"
        case "show_hot": return "show_hot"
        case "movie": return "movie_real_time_hotest"
        case "tv": return "tv_real_time_hotest"
        case "rank_list_movie": return "movie_top250"
        case "rank_list_tv": return "tv_domestic"
        default: return "movie_hot_gaia"
        }
    }

    private func fetchDoubanHome() async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = try await fetchDoubanCategory(categoryId: "hot_gaia", page: 1)
        return (Self.doubanCategories, listing.videos, [:])
    }

    private func fetchDoubanCategory(categoryId: String, page: Int) async throws -> CmsListing {
        let code = Self.doubanCollectionCode(for: categoryId)
        let count = 20
        let pg = max(1, page)
        let start = (pg - 1) * count
        let url = "https://m.douban.com/rexxar/api/v2/subject_collection/\(code)/items?start=\(start)&count=\(count)"
        let raw = try await fetchText(
            url: url,
            headers: [
                "User-Agent": Self.mobileSafariUa,
                "Referer": "https://m.douban.com/",
            ]
        )
        guard let data = raw.data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return CmsListing(page: pg, pageCount: 1, videos: [])
        }
        let total = Self.intValue(decoded["total"], fallback: 100)
        let pageCount = min(max((total + count - 1) / count, 1), 50)
        guard let rawItems = (decoded["subject_collection_items"] ?? decoded["items"]) as? [Any] else {
            return CmsListing(page: pg, pageCount: pageCount, videos: [])
        }

        var videos: [CmsVideo] = []
        for entry in rawItems {
            guard let item = entry as? [String: Any] else { continue }
            let title = Self.stringValue(item["title"])
            guard !title.isEmpty else { continue }

            var poster = ""
            if let picMap = item["pic"] as? [String: Any] {
                poster = Self.stringValue(picMap["large"] ?? picMap["normal"])
            } else if let coverMap = item["cover"] as? [String: Any] {
                poster = Self.stringValue(coverMap["url"])
            }
            poster = Self.upgradeDoubanPosterToHd(CmsParser.cleanPosterUrl(poster))

            var ratingStr = ""
            var parsedScore: Double?
            if let ratingMap = item["rating"] as? [String: Any],
               let num = ratingMap["value"] as? NSNumber
            {
                let v = num.doubleValue
                if v > 0 {
                    ratingStr = String(format: "豆瓣 %.1f", v)
                    if v >= 2.0 && v <= 10.0 {
                        parsedScore = v
                    }
                }
            }
            let subtitle = Self.stringValue(item["card_subtitle"] ?? item["info"])
            let rawYear = Self.stringValue(item["year"])
            let rawDirectors: [String] = ((item["directors"] as? [Any]) ?? []).compactMap { entry in
                if let s = entry as? String {
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                if let m = entry as? [String: Any] {
                    let n = Self.stringValue(m["name"] ?? m["title"])
                    return n.isEmpty ? nil : n
                }
                return nil
            }
            let rawActors: [String] = (((item["actors"] ?? item["casts"]) as? [Any]) ?? []).compactMap { entry in
                if let s = entry as? String {
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                if let m = entry as? [String: Any] {
                    let n = Self.stringValue(m["name"] ?? m["title"])
                    return n.isEmpty ? nil : n
                }
                return nil
            }
            let parsedMeta = CuratedDiscoveryService.parseDoubanCardSubtitle(
                subtitle,
                explicitYear: rawYear,
                explicitDirectors: rawDirectors,
                explicitActors: rawActors
            )
            let plotDescription = CuratedDiscoveryService.extractDoubanDescription(
                from: item,
                cardSubtitle: subtitle,
                hasStructuredMeta: parsedMeta.hasStructuredMeta
            )
            var backdrop = ""
            if let photos = item["photos"] as? [Any] {
                for photoEntry in photos {
                    let rawPhoto: String
                    if let s = photoEntry as? String {
                        rawPhoto = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if let m = photoEntry as? [String: Any] {
                        rawPhoto = Self.stringValue(m["url"])
                    } else {
                        rawPhoto = ""
                    }
                    if !rawPhoto.isEmpty {
                        backdrop = Self.upgradeDoubanPosterToHd(CmsParser.cleanPosterUrl(rawPhoto))
                        if !backdrop.isEmpty { break }
                    }
                }
            }
            let remarks = !ratingStr.isEmpty ? ratingStr : Self.stringValue(item["episodes_info"])
            videos.append(
                CmsVideo(
                    id: "msearch:\(title)",
                    title: title,
                    poster: poster,
                    remarks: remarks,
                    year: parsedMeta.year,
                    area: parsedMeta.area,
                    actor: parsedMeta.actor,
                    director: parsedMeta.director,
                    description: plotDescription,
                    tag: parsedMeta.tag,
                    doubanScore: parsedScore,
                    backdropUrl: backdrop
                )
            )
        }
        return CmsListing(page: pg, pageCount: pageCount, videos: videos)
    }

    private static func upgradeDoubanPosterToHd(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().contains("doubanio.com") {
            return CuratedDiscoveryService.normalizeDoubanImageUrl(trimmed)
        }
        return trimmed
    }

    // MARK: - MyDrive / Config / Push

    private static let myDriveCategories: [CmsCategory] = [
        CmsCategory(id: "qr_config", name: "网盘配置"),
        CmsCategory(id: "quark", name: "我的夸父"),
        CmsCategory(id: "uc", name: "我的优汐"),
        CmsCategory(id: "baidu", name: "我的嘟嘟"),
        CmsCategory(id: "ali", name: "我的阿狸"),
    ]

    private static let myDriveQrCards: [CmsVideo] = [
        CmsVideo(
            id: "netdisk_qr:quark",
            title: "我的夸父 · 夸克网盘",
            remarks: "点击扫码登录",
            year: "4K原画",
            area: "云盘配置",
            actor: "夸克网盘官方扫码授权 / Cookie 配置",
            description: "扫码登录夸克网盘（我的夸父），同步夸父 4K 原画网盘线路。"
        ),
        CmsVideo(
            id: "netdisk_qr:uc",
            title: "我的优汐 · UC网盘",
            remarks: "点击扫码登录",
            year: "4K原画",
            area: "云盘配置",
            actor: "UC网盘官方扫码授权 / Cookie 配置",
            description: "扫码登录UC网盘（我的优汐），同步优汐 4K 原画网盘线路。"
        ),
        CmsVideo(
            id: "netdisk_qr:baidu",
            title: "我的嘟嘟 · 百度网盘",
            remarks: "点击扫码登录",
            year: "4K原画",
            area: "云盘配置",
            actor: "百度网盘官方扫码授权 / Cookie 配置",
            description: "扫码登录百度网盘（我的嘟嘟），同步嘟嘟 4K 原画网盘线路。"
        ),
        CmsVideo(
            id: "netdisk_qr:ali",
            title: "我的阿狸 · 阿里云盘",
            remarks: "点击扫码登录",
            year: "4K原画",
            area: "云盘配置",
            actor: "阿里云盘官方扫码授权 / Token 配置",
            description: "扫码登录阿里云盘（我的阿狸），同步阿狸原画 4K 直连网盘线路。"
        ),
    ]

    private func fetchMyDriveHome() -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = fetchMyDriveCategory(categoryId: "qr_config", page: 1)
        return (Self.myDriveCategories, listing.videos, [:])
    }

    private func fetchMyDriveCategory(categoryId: String, page: Int) -> CmsListing {
        let pg = max(1, page)
        var cards: [CmsVideo] = []
        if pg == 1 {
            switch categoryId {
            case "quark": cards = [Self.myDriveQrCards[0]]
            case "uc": cards = [Self.myDriveQrCards[1]]
            case "baidu": cards = [Self.myDriveQrCards[2]]
            case "ali": cards = [Self.myDriveQrCards[3]]
            default: cards = Self.myDriveQrCards
            }
        }
        return CmsListing(page: pg, pageCount: 1, videos: cards)
    }

    // MARK: - Tuxiaobei (`csp_Tuxiaobei` / `dr_兔小贝`)

    private static let tuxiaobeiCategories: [CmsCategory] = [
        CmsCategory(id: "2", name: "儿歌"),
        CmsCategory(id: "3", name: "故事"),
        CmsCategory(id: "4", name: "国学"),
        CmsCategory(id: "25", name: "启蒙"),
    ]

    private func fetchTuxiaobeiHome() async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = try await fetchTuxiaobeiCategory(categoryId: "2", page: 1)
        return (Self.tuxiaobeiCategories, listing.videos, [:])
    }

    private func fetchTuxiaobeiCategory(categoryId: String, page: Int) async throws -> CmsListing {
        let cat = categoryId.isEmpty ? "2" : categoryId
        let pg = max(1, page)
        let raw = try await fetchText(
            url: "https://www.tuxiaobei.com/list/mip-data?typeId=\(Self.queryEncode(cat))&page=\(pg)&callback=",
            headers: ["User-Agent": Self.mobileSafariUa]
        )
        guard let openBrace = raw.firstIndex(of: "{"),
              let closeBrace = raw.lastIndex(of: "}"),
              closeBrace > openBrace,
              let jsonData = String(raw[openBrace...closeBrace]).data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
              let innerData = decoded["data"] as? [String: Any],
              let items = innerData["items"] as? [[String: Any]]
        else {
            return CmsListing(page: pg, pageCount: 1, videos: [])
        }
        var videos: [CmsVideo] = []
        for item in items {
            let vid = Self.stringValue(item["video_id"])
            let name = Self.stringValue(item["name"])
            guard !vid.isEmpty, !name.isEmpty else { continue }
            let img = CmsParser.cleanPosterUrl(Self.stringValue(item["image"]))
            let dur = Self.stringValue(item["duration_string"])
            videos.append(
                CmsVideo(
                    id: vid,
                    title: name,
                    poster: img,
                    remarks: dur,
                    lines: [
                        CmsLine(
                            name: "启蒙直连",
                            episodes: [
                                CmsEpisode(
                                    name: name,
                                    url: "https://www.tuxiaobei.com/play/\(vid)",
                                    headers: ["User-Agent": Self.mobileSafariUa]
                                ),
                            ]
                        ),
                    ]
                )
            )
        }
        return CmsListing(page: pg, pageCount: 20, videos: videos)
    }

    // MARK: - FirstAid (`csp_FirstAid` / Youlai)

    private static let firstAidCategories: [CmsCategory] = [
        CmsCategory(id: "0", name: "急救技能"),
        CmsCategory(id: "1", name: "家庭生活"),
        CmsCategory(id: "2", name: "急危重症"),
        CmsCategory(id: "3", name: "常见损伤"),
        CmsCategory(id: "4", name: "动物致伤"),
    ]

    private func fetchFirstAidHome() async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = try await fetchFirstAidCategory(categoryId: "0", page: 1)
        return (Self.firstAidCategories, listing.videos, [:])
    }

    private func fetchFirstAidCategory(categoryId: String, page: Int) async throws -> CmsListing {
        let html = try await fetchText(
            url: "https://m.youlai.cn/jijiu/",
            headers: ["User-Agent": Self.mobileSafariUa]
        )
        guard let re = try? NSRegularExpression(
            pattern: #"href\s*=\s*["']([^"']*jijiu/article/[^"']+\.html)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else {
            return CmsListing()
        }
        var allVideos: [CmsVideo] = []
        var seen = Set<String>()
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r1 = Range(m.range(at: 1), in: html),
                  let r2 = Range(m.range(at: 2), in: html)
            else { continue }
            let href = String(html[r1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = CmsParser.cleanHtml(String(html[r2]))
            guard !href.isEmpty, !inner.isEmpty, seen.insert(href).inserted else { continue }
            let cleanHref = href.hasPrefix("/") ? String(href.dropFirst()) : href
            let fullUrl = href.lowercased().hasPrefix("http") ? href : "https://m.youlai.cn/\(cleanHref)"
            allVideos.append(
                CmsVideo(
                    id: fullUrl,
                    title: inner,
                    remarks: "急救教学",
                    description: "有来医生急救技能科普教学视频：\(inner)",
                    lines: [
                        CmsLine(
                            name: "教学直连",
                            episodes: [
                                CmsEpisode(
                                    name: inner,
                                    url: fullUrl,
                                    headers: ["User-Agent": Self.mobileSafariUa]
                                ),
                            ]
                        ),
                    ]
                )
            )
        }
        let catIdx = Int(categoryId.components(separatedBy: "|").last ?? "0") ?? 0
        if allVideos.count > 10 && catIdx > 0 {
            let chunk = max(1, Int(ceil(Double(allVideos.count) / 5.0)))
            let start = min(max(0, catIdx * chunk), allVideos.count - 1)
            let end = min(start + chunk, allVideos.count)
            return CmsListing(page: 1, pageCount: 1, videos: Array(allVideos[start..<end]))
        }
        return CmsListing(page: 1, pageCount: 1, videos: allVideos)
    }

    // MARK: - Huya & Douyu Live

    private static let huyaCategories: [CmsCategory] = [
        CmsCategory(id: "2135", name: "一起看"),
        CmsCategory(id: "1663", name: "星秀"),
        CmsCategory(id: "2165", name: "户外"),
        CmsCategory(id: "2633", name: "二次元"),
        CmsCategory(id: "1", name: "英雄联盟"),
        CmsCategory(id: "2336", name: "王者荣耀"),
    ]

    private func fetchHuyaHome() async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = try await fetchHuyaCategory(categoryId: "2135", page: 1)
        return (Self.huyaCategories, listing.videos, [:])
    }

    private func fetchHuyaCategory(categoryId: String, page: Int) async throws -> CmsListing {
        let gameId = categoryId.isEmpty ? "2135" : categoryId
        let pg = max(1, page)
        let raw = try await fetchText(
            url: "https://www.huya.com/cache.php?m=LiveList&do=getLiveListByPage&gameId=\(Self.queryEncode(gameId))&tagAll=0&page=\(pg)",
            headers: ["User-Agent": Self.desktopSafariUa]
        )
        guard let data = raw.data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let innerData = decoded["data"] as? [String: Any],
              let datas = innerData["datas"] as? [[String: Any]]
        else {
            return CmsListing(page: pg, pageCount: 1, videos: [])
        }
        let totalPage = max(1, Self.intValue(innerData["totalPage"], fallback: 1))
        var videos: [CmsVideo] = []
        for item in datas {
            let roomId = Self.stringValue(item["profileRoom"])
            let title = Self.stringValue(item["introduction"] ?? item["roomName"])
            guard !roomId.isEmpty, !title.isEmpty else { continue }
            let pic = CmsParser.cleanPosterUrl(Self.stringValue(item["screenshot"]))
            let nick = Self.stringValue(item["nick"])
            videos.append(CmsVideo(id: roomId, title: title, poster: pic, remarks: nick, actor: nick))
        }
        return CmsListing(page: pg, pageCount: totalPage, videos: videos)
    }

    private func fetchHuyaDetail(fallback: CmsVideo) async throws -> CmsVideo {
        let roomId = (fallback.id.components(separatedBy: "/").last ?? fallback.id)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !roomId.isEmpty else { return fallback }
        do {
            let raw = try await fetchText(
                url: "https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=\(Self.queryEncode(roomId))",
                headers: ["User-Agent": Self.mobileSafariUa]
            )
            if let data = raw.data(using: .utf8),
               let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let innerData = decoded["data"] as? [String: Any],
               let stream = innerData["stream"] as? [String: Any],
               let hls = stream["hls"] as? [String: Any],
               let multiLine = hls["multiLine"] as? [[String: Any]]
            {
                var lines: [CmsLine] = []
                for (i, item) in multiLine.enumerated() {
                    let url = Self.stringValue(item["url"])
                    guard !url.isEmpty else { continue }
                    lines.append(
                        CmsLine(
                            name: "直播线路 \(i + 1)",
                            episodes: [
                                CmsEpisode(
                                    name: "高清直播",
                                    url: url,
                                    headers: ["User-Agent": Self.mobileSafariUa]
                                ),
                            ]
                        )
                    )
                }
                if !lines.isEmpty {
                    return CmsVideo(
                        id: fallback.id,
                        title: fallback.title,
                        poster: fallback.poster,
                        remarks: fallback.remarks,
                        actor: fallback.actor,
                        description: fallback.description.isEmpty ? "虎牙实时直播间：\(roomId)" : fallback.description,
                        lines: lines
                    )
                }
            }
        } catch {
            // Fall back to existing metadata when live room is offline
        }
        return fallback
    }

    private static let douyuCategories: [CmsCategory] = [
        CmsCategory(id: "yqk", name: "一起看"),
        CmsCategory(id: "ip", name: "原创IP"),
        CmsCategory(id: "ecy", name: "二次元"),
        CmsCategory(id: "music", name: "音乐"),
        CmsCategory(id: "HW", name: "户外"),
        CmsCategory(id: "LOL", name: "英雄联盟"),
        CmsCategory(id: "wzry", name: "王者荣耀"),
    ]

    private func fetchDouyuHome() async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let listing = try await fetchDouyuCategory(categoryId: "yqk", page: 1)
        return (Self.douyuCategories, listing.videos, [:])
    }

    private func fetchDouyuCategory(categoryId: String, page: Int) async throws -> CmsListing {
        let type = categoryId.isEmpty ? "yqk" : categoryId
        let pg = max(1, page)
        let raw = try await fetchText(
            url: "https://m.douyu.com/api/room/list?page=\(pg)&type=\(Self.queryEncode(type))",
            headers: ["User-Agent": Self.mobileSafariUa]
        )
        guard let data = raw.data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let innerData = decoded["data"] as? [String: Any],
              let list = innerData["list"] as? [[String: Any]]
        else {
            return CmsListing(page: pg, pageCount: 1, videos: [])
        }
        let pageCount = max(1, Self.intValue(innerData["pageCount"], fallback: 1))
        var videos: [CmsVideo] = []
        for item in list {
            let rid = Self.stringValue(item["rid"])
            let name = Self.stringValue(item["roomName"])
            guard !rid.isEmpty, !name.isEmpty else { continue }
            let pic = CmsParser.cleanPosterUrl(Self.stringValue(item["roomSrc"]))
            let nick = Self.stringValue(item["nickname"])
            videos.append(CmsVideo(id: "msearch:\(name)", title: name, poster: pic, remarks: nick, actor: nick))
        }
        return CmsListing(page: pg, pageCount: pageCount, videos: videos)
    }

    // MARK: - Bilibili (`csp_Bili` / `csp_BiliGuard`)

    private static func defaultBiliCategories(for site: CmsSite) -> [CmsCategory] {
        let name = site.name
        if name.contains("MV") || name.contains("音乐") {
            return [
                CmsCategory(id: "华语MV超清", name: "华语MV"),
                CmsCategory(id: "抖音热歌MV", name: "抖音热歌"),
                CmsCategory(id: "经典老歌MV", name: "经典老歌"),
                CmsCategory(id: "粤语金曲MV", name: "粤语金曲"),
                CmsCategory(id: "无损音乐现场", name: "音乐现场"),
            ]
        }
        if name.contains("演唱会") {
            return [
                CmsCategory(id: "演唱会超清", name: "演唱会精选"),
                CmsCategory(id: "粤语歌曲超清", name: "粤语现场"),
                CmsCategory(id: "经典老歌超清", name: "经典老歌"),
                CmsCategory(id: "音乐节现场", name: "音乐节"),
            ]
        }
        if name.contains("有声") || name.contains("小说") || name.contains("听书") {
            return [
                CmsCategory(id: "有声小说全集", name: "热门有声"),
                CmsCategory(id: "悬疑推理有声小说", name: "悬疑推理"),
                CmsCategory(id: "仙侠玄幻有声小说", name: "仙侠玄幻"),
                CmsCategory(id: "历史评书全集", name: "历史评书"),
            ]
        }
        if name.contains("看球") || name.contains("回放") || name.contains("球迷") || name.contains("体育") {
            return [
                CmsCategory(id: "NBA全场回放超清", name: "篮球回放"),
                CmsCategory(id: "欧冠比赛集锦超清", name: "欧冠集锦"),
                CmsCategory(id: "英超全场集锦", name: "英超集锦"),
                CmsCategory(id: "天下足球超清", name: "足球专题"),
            ]
        }
        if name.contains("少儿") {
            return [
                CmsCategory(id: "儿童早教", name: "儿童早教"),
                CmsCategory(id: "儿童启蒙故事", name: "启蒙故事"),
                CmsCategory(id: "儿童英语启蒙", name: "英语启蒙"),
                CmsCategory(id: "儿童科普动画", name: "科普动画"),
            ]
        }
        if name.contains("小学") {
            return [
                CmsCategory(id: "小学语文同步课堂", name: "小学语文"),
                CmsCategory(id: "小学数学同步课堂", name: "小学数学"),
                CmsCategory(id: "小学英语同步课堂", name: "小学英语"),
            ]
        }
        if name.contains("初中") {
            return [
                CmsCategory(id: "初中语文同步课堂", name: "初中语文"),
                CmsCategory(id: "初中数学同步课堂", name: "初中数学"),
                CmsCategory(id: "初中英语同步课堂", name: "初中英语"),
                CmsCategory(id: "初中物理同步课堂", name: "初中物理"),
            ]
        }
        if name.contains("高中") {
            return [
                CmsCategory(id: "高中语文同步课堂", name: "高中语文"),
                CmsCategory(id: "高中数学同步课堂", name: "高中数学"),
                CmsCategory(id: "高中英语同步课堂", name: "高中英语"),
                CmsCategory(id: "高中物理同步课堂", name: "高中物理"),
            ]
        }
        return [
            CmsCategory(id: "纪录片超清", name: "纪录片"),
            CmsCategory(id: "一口气看完动漫", name: "动漫合集"),
            CmsCategory(id: "电影解说超清", name: "影视解说"),
            CmsCategory(id: "美食纪录片", name: "美食探索"),
        ]
    }

    private func fetchBiliHome(
        site: CmsSite
    ) async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        var categories: [CmsCategory] = []
        let trimmedExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        var jsonUrl = ""
        if trimmedExt.hasPrefix("{"),
           let data = ConfigDecoder.stripJsonComments(trimmedExt).data(using: .utf8),
           let extMap = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            if let rawJsonUrl = (extMap["json"] ?? extMap["url"]) as? String {
                jsonUrl = rawJsonUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if categories.isEmpty {
                categories = CmsParser.parseCategories(trimmedExt)
                    .filter { $0.id != "peizhi" && !$0.name.contains("配置") }
            }
        } else if trimmedExt.lowercased().hasPrefix("http://") || trimmedExt.lowercased().hasPrefix("https://") {
            jsonUrl = trimmedExt
        }
        if categories.isEmpty && (jsonUrl.lowercased().hasPrefix("http://") || jsonUrl.lowercased().hasPrefix("https://")) {
            if let raw = try? await fetchText(url: jsonUrl, headers: site.headers) {
                categories = CmsParser.parseCategories(raw)
                    .filter { $0.id != "peizhi" && !$0.name.contains("配置") }
            }
        }
        if categories.isEmpty {
            categories = Self.defaultBiliCategories(for: site)
        }
        let firstKeyword = categories.first?.id ?? "纪录片超清"
        let listing = try await fetchBiliSearch(keyword: firstKeyword, page: 1)
        return (categories, listing.videos, [:])
    }

    private func fetchBiliSearch(keyword: String, page: Int) async throws -> CmsListing {
        let pg = max(1, page)
        let encoded = Self.queryEncode(keyword)
        let raw = try await fetchText(
            url: "https://api.bilibili.com/x/web-interface/search/type?search_type=video&keyword=\(encoded)&page=\(pg)",
            headers: [
                "User-Agent": Self.desktopSafariUa,
                "Referer": "https://www.bilibili.com/",
                "Cookie": ResilientHttpClient.bilibiliVisitorCookieHeader(),
            ]
        )
        guard let data = raw.data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let innerData = decoded["data"] as? [String: Any],
              let results = innerData["result"] as? [[String: Any]]
        else {
            return CmsListing(page: pg, pageCount: 1, videos: [])
        }
        let numPages = max(1, Self.intValue(innerData["numPages"], fallback: 1))
        var videos: [CmsVideo] = []
        for item in results {
            let bvid = Self.stringValue(item["bvid"])
            let title = CmsParser.cleanHtml(Self.stringValue(item["title"]))
            guard !bvid.isEmpty, !title.isEmpty else { continue }
            let pic = CmsParser.cleanPosterUrl(Self.stringValue(item["pic"]))
            let duration = Self.stringValue(item["duration"])
            let author = Self.stringValue(item["author"])
            let desc = Self.stringValue(item["description"])
            videos.append(
                CmsVideo(
                    id: bvid,
                    title: title,
                    poster: pic,
                    remarks: duration,
                    actor: author,
                    description: desc
                )
            )
        }
        return CmsListing(page: pg, pageCount: numPages, videos: videos)
    }

    private func fetchBiliDetail(fallback: CmsVideo) async throws -> CmsVideo {
        let visitorCookie = ResilientHttpClient.bilibiliVisitorCookieHeader()
        let raw = try await fetchText(
            url: "https://api.bilibili.com/x/web-interface/view?bvid=\(Self.queryEncode(fallback.id))",
            headers: [
                "User-Agent": Self.desktopSafariUa,
                "Referer": "https://www.bilibili.com/",
                "Cookie": visitorCookie,
            ]
        )
        guard let data = raw.data(using: .utf8),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let innerData = decoded["data"] as? [String: Any]
        else {
            return fallback
        }
        var episodes: [CmsEpisode] = []
        if let pages = innerData["pages"] as? [[String: Any]] {
            for p in pages {
                let cid = Self.stringValue(p["cid"])
                let part = Self.stringValue(p["part"])
                guard !cid.isEmpty else { continue }
                let epName = part.isEmpty ? "第 \(episodes.count + 1) P" : part
                episodes.append(
                    CmsEpisode(
                        name: epName,
                        url: "https://api.bilibili.com/x/player/playurl?bvid=\(Self.queryEncode(fallback.id))&cid=\(Self.queryEncode(cid))&qn=64&fnval=1&platform=html5&high_quality=1",
                        headers: [
                            "User-Agent": Self.desktopSafariUa,
                            "Referer": "https://www.bilibili.com/",
                            "Cookie": visitorCookie,
                        ]
                    )
                )
            }
        }
        guard !episodes.isEmpty else { return fallback }
        let pic = CmsParser.cleanPosterUrl(Self.stringValue(innerData["pic"])).nonEmptyOrFallback(fallback.poster)
        let title = Self.stringValue(innerData["title"]).nonEmptyOrFallback(fallback.title)
        let ownerName = (innerData["owner"] as? [String: Any]).map { Self.stringValue($0["name"]) } ?? ""
        let desc = Self.stringValue(innerData["desc"]).nonEmptyOrFallback(fallback.description)
        return CmsVideo(
            id: fallback.id,
            title: title,
            poster: pic,
            remarks: fallback.remarks,
            actor: ownerName.nonEmptyOrFallback(fallback.actor),
            description: desc,
            lines: [CmsLine(name: "哔哩直连", episodes: episodes)]
        )
    }

    // MARK: - AppYsV2 / AppYs / AppV1Vod / LiteApple / AppRJ / AppFox / Nangua Backends

    private static func isAppV2Endpoint(_ api: String) -> Bool {
        let lower = api.lowercased()
        return lower.contains("api.php/app") || lower.contains("xgapp.php")
    }

    private static func isAppV1VodEndpoint(_ api: String) -> Bool {
        let lower = api.lowercased()
        return lower.contains("api.php/v1.vod") || lower.contains("mogai_api.php/v1.vod")
    }

    private static func isLiteAppleEndpoint(_ api: String) -> Bool {
        api.lowercased().contains("api.php/v2.vod")
    }

    private static func isAppRjEndpoint(_ api: String) -> Bool {
        let lower = api.lowercased()
        return lower.hasSuffix("/v3") || lower.contains("/v3/")
    }

    private static func isBareOriginUrl(_ urlStr: String) -> Bool {
        guard let url = URL(string: CmsParser.normalizeUrl(urlStr)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { return false }
        let trimmedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmedPath.isEmpty && (url.query?.isEmpty ?? true)
    }

    private static func originString(of urlStr: String) -> String {
        guard let url = URL(string: CmsParser.normalizeUrl(urlStr)),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            return urlStr.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    private static func backendKey(for site: CmsSite) -> String {
        "\(site.subscriptionId)|\(site.sourceKey)|\(site.isEffectivelyPrivate)|\(site.api)|\(site.ext)|\(site.pluginReference)"
    }

    private static func headersForBackend(site: CmsSite, backend: BackendEndpoint) -> [String: String] {
        var headers = site.headers
        let effectiveUa = backend.ua.nonEmptyOrFallback(site.ua)
        if !effectiveUa.isEmpty && headers["User-Agent"] == nil && headers["user-agent"] == nil {
            headers["User-Agent"] = effectiveUa
        }
        if !backend.token.isEmpty && headers["token"] == nil && headers["Authorization"] == nil {
            headers["token"] = backend.token
        }
        return headers
    }

    private func resolveDomainPool(_ endpoint: BackendEndpoint, site: CmsSite) async -> [BackendEndpoint] {
        backendLock.lock()
        let cached = domainPoolCache[endpoint.api]
        backendLock.unlock()
        if let cached = cached {
            return cached
        }
        guard let raw = try? await fetchText(url: endpoint.api, headers: Self.headersForBackend(site: site, backend: endpoint)) else {
            return []
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var urls: [String] = []
        var seen = Set<String>()
        func addUrl(_ candidate: String) {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = clean.lowercased()
            guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                  !clean.contains(" "),
                  !clean.contains("|"),
                  !Self.isDomainPoolUrl(clean)
            else { return }
            if seen.insert(clean).inserted {
                urls.append(clean)
            }
        }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data)
            {
                if let arr = obj as? [Any] {
                    for item in arr {
                        if let s = item as? String {
                            addUrl(s)
                        } else if let dict = item as? [String: Any] {
                            for k in ["url", "api", "host", "domain", "site"] {
                                if let s = dict[k] as? String { addUrl(s) }
                            }
                        }
                    }
                } else if let dict = obj as? [String: Any] {
                    for k in ["url", "api", "host", "domain", "site"] {
                        if let s = dict[k] as? String { addUrl(s) }
                    }
                    for arrKey in ["urls", "domains", "hosts", "apis", "list", "data"] {
                        if let arr = dict[arrKey] as? [Any] {
                            for item in arr {
                                if let s = item as? String {
                                    addUrl(s)
                                } else if let sub = item as? [String: Any] {
                                    for k in ["url", "api", "host", "domain", "site"] {
                                        if let s = sub[k] as? String { addUrl(s) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            for line in trimmed.components(separatedBy: CharacterSet(charactersIn: "\r\n,;#")) {
                let piece = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if piece.isEmpty || piece.hasPrefix("//") { continue }
                if piece.contains("|") {
                    if let first = piece.components(separatedBy: "|").first {
                        addUrl(first)
                    }
                } else if piece.contains("$") {
                    if let last = piece.components(separatedBy: "$").last {
                        addUrl(last)
                    }
                } else {
                    addUrl(piece)
                }
            }
        }

        let resolved = urls.map { endpoint.withApi($0, isDomainPoolTxt: false) }
        if !resolved.isEmpty {
            backendLock.lock()
            if domainPoolCache.count >= 64, let oldest = domainPoolCache.keys.first {
                domainPoolCache.removeValue(forKey: oldest)
            }
            domainPoolCache[endpoint.api] = resolved
            backendLock.unlock()
        }
        return resolved
    }

    private func resolveBackends(for site: CmsSite) async -> [BackendEndpoint] {
        var seeds = Self.structuredBackendsForSite(site)
        if seeds.isEmpty {
            let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pluginRef.isEmpty {
                let bytesFetcher = makeBytesFetcher()
                if let fetched = try? await JarDexAnalyzer.fetchJarBytes(
                    reference: pluginRef,
                    headers: site.headers,
                    fetcher: bytesFetcher
                ) {
                    let analysis = JarDexAnalyzer.analyze(
                        jarData: fetched.data,
                        api: site.api,
                        siteKey: site.sourceKey,
                        siteName: site.name
                    )
                    let defaultName = site.name.isEmpty ? "默认线路" : site.name
                    let key = analysis.aesKeys.first ?? ""
                    let iv = analysis.aesIvs.first ?? key
                    let ua = analysis.userAgents.first ?? site.ua
                    var seen = Set<String>()
                    let priorityUrls = analysis.allExtractedUrls.filter { url in
                        let l = url.lowercased()
                        return l.contains("api.php/app")
                            || l.contains("xgapp.php")
                            || l.contains("api.php/v1.vod")
                            || l.contains("api.php/v2.vod")
                            || l.contains("api.php/provide/vod")
                            || l.contains("/v3/")
                            || l.hasSuffix(".txt")
                    }
                    for url in priorityUrls + analysis.candidateDomains {
                        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
                        seeds.append(
                            BackendEndpoint(
                                name: defaultName,
                                api: clean,
                                aesKey: key,
                                aesIv: iv,
                                ua: ua,
                                isDomainPoolTxt: Self.isDomainPoolUrl(clean)
                            )
                        )
                    }
                }
            }
        }

        var concrete: [BackendEndpoint] = []
        var seen = Set<String>()
        for ep in seeds {
            if ep.isDomainPoolTxt {
                let expanded = await resolveDomainPool(ep, site: site)
                for item in expanded where seen.insert(item.api).inserted {
                    concrete.append(item)
                }
            } else if seen.insert(ep.api).inserted {
                concrete.append(ep)
            }
        }
        return concrete
    }

    private func candidateProbes(for site: CmsSite, backend: BackendEndpoint) -> [BackendEndpoint] {
        guard Self.isBareOriginUrl(backend.api) else {
            return [backend]
        }
        let origin = Self.originString(of: backend.api)
        backendLock.lock()
        let cachedEndpoint = probedEndpointByOrigin[origin]
        backendLock.unlock()

        var paths: [String]
        if Self.isLiteAppleSite(site) {
            paths = ["\(origin)/api.php/v2.vod"]
        } else if Self.isAppRjSite(site) {
            paths = [
                "\(origin)/v3",
                "\(origin)/api.php/v1.vod",
                "\(origin)/api.php/app/",
            ]
        } else if Self.isAppFoxSite(site) {
            paths = [
                "\(origin)/api.php/provide/vod/",
                "\(origin)/api.php/app/",
                "\(origin)/api.php/v1.vod",
                "\(origin)/mogai_api.php/v1.vod",
            ]
        } else if Self.isNanguaSite(site) {
            paths = [
                "\(origin)/api.php/provide/vod/",
                "\(origin)/api.php/v1.vod",
                "\(origin)/api.php/app/",
                "\(origin)/xgapp.php/v2/",
            ]
        } else if Self.isExplicitAppApi(site) {
            paths = [
                "\(origin)/api.php/app/",
                "\(origin)/xgapp.php/v2/",
                "\(origin)/xgapp.php/v1/",
                "\(origin)/api.php/v1.vod",
                "\(origin)/api.php/provide/vod/",
            ]
        } else {
            return [backend]
        }

        var ordered: [String] = []
        if let cached = cachedEndpoint, !cached.isEmpty {
            ordered.append(cached)
        }
        for p in paths where !ordered.contains(p) {
            ordered.append(p)
        }
        return ordered.map { backend.withApi($0) }
    }

    private static func configuredUrl(
        api: String,
        parameters: [String: String],
        appPath: String = ""
    ) throws -> String {
        guard var comps = URLComponents(string: CmsParser.normalizeUrl(api)) else {
            throw MarcoError.invalidFormat("无效的接口地址：\(api)")
        }
        if !appPath.isEmpty {
            let curPath = comps.path
            comps.path = curPath.hasSuffix("/") ? "\(curPath)\(appPath)" : "\(curPath)/\(appPath)"
        }
        var items = comps.queryItems ?? []
        var existingKeys = Set(items.map(\.name))
        for (k, v) in parameters.sorted(by: { $0.key < $1.key }) {
            if existingKeys.contains(k) {
                items.removeAll { $0.name == k }
            }
            items.append(URLQueryItem(name: k, value: v))
            existingKeys.insert(k)
        }
        comps.queryItems = items.isEmpty ? nil : items
        guard let urlStr = comps.url?.absoluteString else {
            throw MarcoError.invalidFormat("无法构建请求地址：\(api)")
        }
        return urlStr
    }

    private static func parseFlexibleAppCategories(_ rawJson: String) -> [CmsCategory] {
        let standard = CmsParser.parseCategories(rawJson)
        if !standard.isEmpty { return standard }
        guard let data = ConfigDecoder.stripJsonComments(rawJson).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [] }

        let arrays: [[String: Any]] = {
            if let arr = obj["data"] as? [[String: Any]] { return arr }
            if let dataMap = obj["data"] as? [String: Any] {
                for key in ["list", "typelist", "type_list", "classes", "class", "types"] {
                    if let arr = dataMap[key] as? [[String: Any]] { return arr }
                }
            }
            for key in ["list", "class", "classes", "type_list", "typelist"] {
                if let arr = obj[key] as? [[String: Any]] { return arr }
            }
            return []
        }()

        var out: [CmsCategory] = []
        var seen = Set<String>()
        for item in arrays {
            let cid = stringValue(item["type_id"] ?? item["id"] ?? item["type"])
            let name = stringValue(item["type_name"] ?? item["name"] ?? item["title"])
            guard !cid.isEmpty, !name.isEmpty, seen.insert(cid).inserted else { continue }
            out.append(CmsCategory(id: cid, name: name))
        }
        return out
    }

    private static func parseFlexibleAppListing(_ rawJson: String, page: Int = 1) -> CmsListing {
        if let standard = try? CmsParser.parseListing(rawJson), !standard.videos.isEmpty {
            return standard
        }
        guard let data = ConfigDecoder.stripJsonComments(rawJson).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return CmsListing(page: max(1, page), pageCount: 1, videos: [])
        }

        var itemDicts: [[String: Any]] = []
        var pageCount = 1
        if let dataMap = obj["data"] as? [String: Any] {
            pageCount = max(1, intValue(dataMap["pagecount"] ?? dataMap["total_page"] ?? dataMap["pages"], fallback: 1))
            for key in ["list", "vod_list", "videos", "items", "hot", "recommend", "result"] {
                if let arr = dataMap[key] as? [[String: Any]], !arr.isEmpty {
                    itemDicts.append(contentsOf: arr)
                }
            }
            if itemDicts.isEmpty, let sections = dataMap["sections"] as? [[String: Any]] {
                for sec in sections {
                    if let arr = (sec["list"] ?? sec["vod_list"] ?? sec["items"]) as? [[String: Any]] {
                        itemDicts.append(contentsOf: arr)
                    }
                }
            }
            if itemDicts.isEmpty && (dataMap["vod_id"] != nil || dataMap["id"] != nil) {
                itemDicts = [dataMap]
            }
        } else if let arr = obj["data"] as? [[String: Any]] {
            itemDicts = arr
        } else if let arr = obj["list"] as? [[String: Any]] {
            itemDicts = arr
        }

        var videos: [CmsVideo] = []
        var seen = Set<String>()
        for item in itemDicts {
            let vid = stringValue(item["vod_id"] ?? item["id"])
            let title = stringValue(item["vod_name"] ?? item["name"] ?? item["title"])
            guard !vid.isEmpty, !title.isEmpty, seen.insert(vid).inserted else { continue }
            let pic = CmsParser.cleanPosterUrl(stringValue(item["vod_pic"] ?? item["pic"] ?? item["cover"] ?? item["img"]))
            let remarks = stringValue(item["vod_remarks"] ?? item["updateInfo"] ?? item["remarks"] ?? item["note"])
            let year = stringValue(item["vod_year"] ?? item["year"])
            let area = stringValue(item["vod_area"] ?? item["area"])
            let actor = stringValue(item["vod_actor"] ?? item["actor"])
            let director = stringValue(item["vod_director"] ?? item["director"])
            let desc = CmsParser.cleanHtml(stringValue(item["vod_content"] ?? item["vod_blurb"] ?? item["content"] ?? item["desc"]))

            var lines: [CmsLine] = []
            if let urls = item["urls"] as? [[String: Any]], !urls.isEmpty {
                var eps: [CmsEpisode] = []
                for (idx, u) in urls.enumerated() {
                    let epName = stringValue(u["key"] ?? u["name"] ?? u["title"]).nonEmptyOrFallback("第\(idx + 1)集")
                    let epUrl = stringValue(u["url"] ?? u["play_url"])
                    if !epUrl.isEmpty {
                        eps.append(CmsEpisode(name: epName, url: epUrl))
                    }
                }
                if !eps.isEmpty {
                    lines.append(CmsLine(name: "默认线路", episodes: eps))
                }
            } else if let playList = (item["vod_play_list"] ?? item["play_list"]) as? [[String: Any]], !playList.isEmpty {
                for (i, group) in playList.enumerated() {
                    let lineName = stringValue(
                        (group["player_info"] as? [String: Any])?["show"]
                            ?? group["show"]
                            ?? group["name"]
                            ?? group["from"]
                    ).nonEmptyOrFallback("线路 \(i + 1)")
                    var eps: [CmsEpisode] = []
                    if let urlItems = (group["urls"] ?? group["url_list"]) as? [[String: Any]] {
                        for (idx, u) in urlItems.enumerated() {
                            let epName = stringValue(u["name"] ?? u["title"] ?? u["key"]).nonEmptyOrFallback("第\(idx + 1)集")
                            let epUrl = stringValue(u["url"] ?? u["play_url"])
                            if !epUrl.isEmpty {
                                eps.append(CmsEpisode(name: epName, url: epUrl))
                            }
                        }
                    } else if let rawUrlStr = group["url"] as? String, !rawUrlStr.isEmpty {
                        for (idx, seg) in rawUrlStr.components(separatedBy: "#").enumerated() {
                            let pair = seg.components(separatedBy: "$")
                            if pair.count >= 2 {
                                let epName = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
                                let epUrl = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                                if !epUrl.isEmpty {
                                    eps.append(CmsEpisode(name: epName.isEmpty ? "第\(idx + 1)集" : epName, url: epUrl))
                                }
                            }
                        }
                    }
                    if !eps.isEmpty {
                        lines.append(CmsLine(name: lineName, episodes: eps))
                    }
                }
            }

            videos.append(
                CmsVideo(
                    id: vid,
                    title: title,
                    poster: pic,
                    remarks: remarks,
                    year: year,
                    area: area,
                    actor: actor,
                    director: director,
                    description: desc,
                    lines: lines
                )
            )
        }
        return CmsListing(
            page: max(1, page),
            pageCount: max(pageCount, videos.isEmpty ? 1 : max(1, page) + 1),
            videos: videos
        )
    }

    private func fetchConfiguredHome(
        site: CmsSite
    ) async throws -> (categories: [CmsCategory], videos: [CmsVideo], filters: [String: [CmsFilterGroup]]) {
        let resolved = await resolveBackends(for: site)
        guard !resolved.isEmpty else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }

        for seedBackend in resolved.prefix(4) {
            let probes = candidateProbes(for: site, backend: seedBackend)
            for backend in probes {
                do {
                    let headers = Self.headersForBackend(site: site, backend: backend)
                    let listUrl: String
                    let detailUrl: String
                    if Self.isLiteAppleEndpoint(backend.api) || Self.isLiteAppleSite(site) {
                        listUrl = try Self.configuredUrl(api: backend.api, parameters: [:], appPath: "androidtypes")
                        detailUrl = try Self.configuredUrl(api: backend.api, parameters: ["page": "1", "limit": "20"], appPath: "androidhome")
                    } else if Self.isAppRjEndpoint(backend.api) {
                        listUrl = try Self.configuredUrl(api: backend.api, parameters: [:], appPath: "type/top_type")
                        detailUrl = try Self.configuredUrl(api: backend.api, parameters: [:], appPath: "home_page")
                    } else if Self.isAppV2Endpoint(backend.api) {
                        listUrl = try Self.configuredUrl(api: backend.api, parameters: [:], appPath: "nav")
                        detailUrl = try Self.configuredUrl(api: backend.api, parameters: ["pg": "1"], appPath: "video")
                    } else if Self.isAppV1VodEndpoint(backend.api) {
                        listUrl = try Self.configuredUrl(api: backend.api, parameters: [:], appPath: "types")
                        detailUrl = try Self.configuredUrl(api: backend.api, parameters: ["limit": "20", "page": "1"])
                    } else {
                        listUrl = try Self.configuredUrl(api: backend.api, parameters: ["ac": "list"])
                        detailUrl = try Self.configuredUrl(api: backend.api, parameters: ["ac": "detail"])
                    }

                    async let listRaw = fetchText(url: listUrl, headers: headers)
                    async let detailRaw = fetchText(url: detailUrl, headers: headers)
                    let catBody = (try? await listRaw) ?? ""
                    let vodBody = (try? await detailRaw) ?? ""

                    let categories = Self.parseFlexibleAppCategories(catBody)
                    let listing = Self.parseFlexibleAppListing(vodBody, page: 1)
                    var filters = CmsParser.parseFilters(catBody)
                    if filters.isEmpty {
                        filters = Self.parseAppV2NavFilters(catBody)
                    }
                    if filters.isEmpty {
                        filters = listing.filters
                    }

                    if !categories.isEmpty || !listing.videos.isEmpty {
                        let origin = Self.originString(of: backend.api)
                        backendLock.lock()
                        homeBackendBySite[Self.backendKey(for: site)] = backend
                        probedEndpointByOrigin[origin] = backend.api
                        backendLock.unlock()
                        return (categories, listing.videos, filters)
                    }
                } catch {
                    continue
                }
            }
        }
        throw MarcoError.networkFailure("无法连接片源服务，请稍后重试")
    }

    private func fetchConfiguredCategory(
        site: CmsSite,
        categoryId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CmsListing {
        let all = await resolveBackends(for: site)
        guard !all.isEmpty else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        backendLock.lock()
        let bound = homeBackendBySite[Self.backendKey(for: site)]
        backendLock.unlock()

        var ordered: [BackendEndpoint] = []
        if let bound = bound {
            ordered.append(bound)
        }
        for ep in all {
            for probe in candidateProbes(for: site, backend: ep) {
                if !ordered.contains(where: { $0.api == probe.api }) {
                    ordered.append(probe)
                }
            }
        }

        let pgStr = "\(max(1, page))"
        for backend in ordered.prefix(4) {
            do {
                let headers = Self.headersForBackend(site: site, backend: backend)
                let url: String
                if Self.isLiteAppleEndpoint(backend.api) || Self.isLiteAppleSite(site) {
                    var params: [String: String] = ["page": pgStr, "limit": "20"]
                    if !categoryId.isEmpty { params["type"] = categoryId }
                    for (fk, fv) in filters where !fv.isEmpty && fv != "全部" {
                        params[fk] = fv
                    }
                    url = try Self.configuredUrl(api: backend.api, parameters: params, appPath: "androidlist")
                } else if Self.isAppRjEndpoint(backend.api) {
                    var params: [String: String] = ["page": pgStr, "limit": "20"]
                    if !categoryId.isEmpty { params["type_id"] = categoryId }
                    for (fk, fv) in filters where !fv.isEmpty && fv != "全部" {
                        params[fk] = fv
                    }
                    url = try Self.configuredUrl(api: backend.api, parameters: params, appPath: "home/type_search")
                } else if Self.isAppV2Endpoint(backend.api) {
                    var params: [String: String] = ["pg": pgStr]
                    if !categoryId.isEmpty { params["tid"] = categoryId }
                    for (fk, fv) in filters where !fv.isEmpty && fv != "全部" {
                        params[fk] = fv
                    }
                    url = try Self.configuredUrl(api: backend.api, parameters: params, appPath: "video")
                } else if Self.isAppV1VodEndpoint(backend.api) {
                    var params: [String: String] = ["page": pgStr, "limit": "20"]
                    if !categoryId.isEmpty {
                        params["type"] = categoryId
                        params["tid"] = categoryId
                    }
                    for (fk, fv) in filters where !fv.isEmpty && fv != "全部" {
                        params[fk] = fv
                    }
                    url = try Self.configuredUrl(api: backend.api, parameters: params)
                } else {
                    var params: [String: String] = ["ac": "detail", "pg": pgStr]
                    if !categoryId.isEmpty { params["t"] = categoryId }
                    url = try Self.configuredUrl(api: backend.api, parameters: params)
                }
                let raw = try await fetchText(url: url, headers: headers)
                let listing = Self.parseFlexibleAppListing(raw, page: page)
                if !listing.videos.isEmpty {
                    return listing
                }
            } catch {
                // Fall through if not bound
            }
            if bound != nil { break }
        }
        return CmsListing(page: max(1, page), pageCount: 1, videos: [])
    }

    private func fetchConfiguredSearch(
        site: CmsSite,
        keyword: String,
        page: Int
    ) async throws -> CmsListing {
        let all = await resolveBackends(for: site)
        guard !all.isEmpty else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        backendLock.lock()
        let bound = homeBackendBySite[Self.backendKey(for: site)]
        backendLock.unlock()

        var ordered: [BackendEndpoint] = []
        if let bound = bound { ordered.append(bound) }
        for ep in all {
            for probe in candidateProbes(for: site, backend: ep) {
                if !ordered.contains(where: { $0.api == probe.api }) {
                    ordered.append(probe)
                }
            }
        }

        let pgStr = "\(max(1, page))"
        for backend in ordered.prefix(4) {
            do {
                let headers = Self.headersForBackend(site: site, backend: backend)
                let url: String
                if Self.isLiteAppleEndpoint(backend.api) || Self.isLiteAppleSite(site) {
                    url = try Self.configuredUrl(
                        api: backend.api,
                        parameters: ["wd": keyword, "page": pgStr],
                        appPath: "androidsearch"
                    )
                } else if Self.isAppRjEndpoint(backend.api) {
                    url = try Self.configuredUrl(
                        api: backend.api,
                        parameters: ["keyword": keyword, "page": pgStr],
                        appPath: "home/search"
                    )
                } else if Self.isAppV2Endpoint(backend.api) {
                    url = try Self.configuredUrl(
                        api: backend.api,
                        parameters: ["text": keyword, "pg": pgStr],
                        appPath: "search"
                    )
                } else if Self.isAppV1VodEndpoint(backend.api) {
                    url = try Self.configuredUrl(
                        api: backend.api,
                        parameters: ["wd": keyword, "page": pgStr, "limit": "20"]
                    )
                } else {
                    url = try Self.configuredUrl(
                        api: backend.api,
                        parameters: ["ac": "detail", "wd": keyword, "pg": pgStr]
                    )
                }
                let raw = try await fetchText(url: url, headers: headers)
                let listing = Self.parseFlexibleAppListing(raw, page: page)
                if !listing.videos.isEmpty {
                    return listing
                }
            } catch {
                continue
            }
        }
        return CmsListing(page: max(1, page), pageCount: 1, videos: [])
    }

    private func fetchConfiguredDetail(site: CmsSite, fallback: CmsVideo) async throws -> CmsVideo {
        let all = await resolveBackends(for: site)
        guard !all.isEmpty else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        backendLock.lock()
        let bound = homeBackendBySite[Self.backendKey(for: site)]
        backendLock.unlock()

        var candidates: [BackendEndpoint] = []
        if let bound = bound { candidates.append(bound) }
        for ep in all {
            for probe in candidateProbes(for: site, backend: ep) {
                if !candidates.contains(where: { $0.api == probe.api }) {
                    candidates.append(probe)
                }
            }
        }

        for backend in candidates.prefix(3) {
            do {
                let headers = Self.headersForBackend(site: site, backend: backend)
                let url: String
                if Self.isLiteAppleEndpoint(backend.api) || Self.isLiteAppleSite(site) {
                    url = try Self.configuredUrl(api: backend.api, parameters: ["id": fallback.id], appPath: "androiddetail")
                } else if Self.isAppRjEndpoint(backend.api) {
                    url = try Self.configuredUrl(api: backend.api, parameters: ["vod_id": fallback.id], appPath: "home/detail")
                } else if Self.isAppV2Endpoint(backend.api) {
                    url = try Self.configuredUrl(api: backend.api, parameters: ["id": fallback.id], appPath: "video_detail")
                } else if Self.isAppV1VodEndpoint(backend.api) {
                    url = try Self.configuredUrl(api: backend.api, parameters: ["vod_id": fallback.id], appPath: "detail")
                } else {
                    url = try Self.configuredUrl(api: backend.api, parameters: ["ac": "detail", "ids": fallback.id])
                }
                let raw = try await fetchText(url: url, headers: headers)
                let listing = Self.parseFlexibleAppListing(raw, page: 1)
                guard let v = listing.videos.first else {
                    if bound != nil { return withoutLines(fallback) }
                    continue
                }
                return CmsVideo(
                    id: v.id.nonEmptyOrFallback(fallback.id),
                    title: v.title.nonEmptyOrFallback(fallback.title),
                    poster: v.poster.nonEmptyOrFallback(fallback.poster),
                    remarks: v.remarks.nonEmptyOrFallback(fallback.remarks),
                    year: v.year.nonEmptyOrFallback(fallback.year),
                    area: v.area.nonEmptyOrFallback(fallback.area),
                    actor: v.actor.nonEmptyOrFallback(fallback.actor),
                    director: v.director.nonEmptyOrFallback(fallback.director),
                    description: v.description.nonEmptyOrFallback(fallback.description),
                    tag: v.tag.nonEmptyOrFallback(fallback.tag),
                    doubanScore: v.doubanScore ?? fallback.doubanScore,
                    rtScore: v.rtScore ?? fallback.rtScore,
                    lines: v.lines,
                    sourceWarnings: v.sourceWarnings.isEmpty ? fallback.sourceWarnings : v.sourceWarnings,
                    backdropUrl: v.backdropUrl.nonEmptyOrFallback(fallback.backdropUrl),
                    logoUrl: v.logoUrl.nonEmptyOrFallback(fallback.logoUrl)
                )
            } catch {
                if bound != nil { throw error }
                continue
            }
        }
        return withoutLines(fallback)
    }

    private static func parseAppV2NavFilters(_ rawJson: String) -> [String: [CmsFilterGroup]] {
        let cleaned = ConfigDecoder.stripJsonComments(rawJson)
        guard let data = cleaned.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [:] }
        let items: [[String: Any]]
        if let arr = obj["list"] as? [[String: Any]] {
            items = arr
        } else if let arr = obj["data"] as? [[String: Any]] {
            items = arr
        } else if let dataMap = obj["data"] as? [String: Any],
                  let arr = (dataMap["list"] ?? dataMap["typelist"]) as? [[String: Any]]
        {
            items = arr
        } else {
            return [:]
        }

        let fieldMeta: [(key: String, name: String)] = [
            ("class", "类型"),
            ("area", "地区"),
            ("lang", "语言"),
            ("year", "年份"),
            ("by", "排序"),
        ]
        var result: [String: [CmsFilterGroup]] = [:]
        for item in items {
            let typeId = stringValue(item["type_id"])
            guard !typeId.isEmpty, let extend = item["type_extend"] as? [String: Any] else { continue }
            var groups: [CmsFilterGroup] = []
            for meta in fieldMeta {
                let rawVals = stringValue(extend[meta.key])
                guard !rawVals.isEmpty else { continue }
                let parts = rawVals
                    .components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !parts.isEmpty else { continue }
                var opts = [CmsFilterOption(name: "全部", value: "")]
                for p in parts {
                    opts.append(CmsFilterOption(name: p, value: p))
                }
                groups.append(CmsFilterGroup(key: meta.key, name: meta.name, options: opts))
            }
            if !groups.isEmpty {
                result[typeId] = groups
            }
        }
        return result
    }

    // MARK: - HTTP Transport Helper (strictly via `session.marcoData`)

    private func makeFetcher() -> CspTextFetcher {
        return { [weak self] url, headers in
            guard let self = self else { throw MarcoError.cancelled }
            return try await self.fetchText(url: url, headers: headers)
        }
    }

    private func makeBytesFetcher() -> CspBytesFetcher {
        return { [weak self] url, headers in
            guard let self = self else { throw MarcoError.cancelled }
            if let customBytesFetcher = self.customBytesFetcher {
                return try await customBytesFetcher(url, headers)
            }
            guard let parsed = URL(string: CmsParser.normalizeUrl(url)),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else {
                throw MarcoError.invalidFormat("无效的插件地址：\(url)")
            }
            var request = URLRequest(url: parsed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            request.httpMethod = "GET"
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
            if request.value(forHTTPHeaderField: "User-Agent") == nil {
                request.setValue(Self.mobileSafariUa, forHTTPHeaderField: "User-Agent")
            }
            let (data, http, _) = try await self.httpClient.send(
                request,
                retryUaFallback: true
            )
            if !(200...299).contains(http.statusCode) {
                throw MarcoError.networkFailure("HTTP \(http.statusCode)")
            }
            if data.count > JarDexAnalyzer.maxJarBytes {
                throw MarcoError.invalidFormat("插件体积超过上限 (\(data.count) bytes)")
            }
            return data
        }
    }

    private func fetchText(url urlString: String, headers: [String: String]) async throws -> String {
        if let customFetcher = customFetcher {
            return try await customFetcher(urlString, headers)
        }
        if let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: urlString) {
            return ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
        }
        guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的请求地址：\(urlString)")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.mobileSafariUa, forHTTPHeaderField: "User-Agent")
        }
        ResilientHttpClient.applyBilibiliHeadersIfNeeded(to: &request)
        let (data, http, _) = try await httpClient.send(
            request,
            retryUaFallback: true
        )
        if !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("HTTP \(http.statusCode)")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        return ConfigDecoder.decodeText(ConfigDecoder.gunzipIfNeeded(data), contentType: contentType)
    }

    private func withoutLines(_ video: CmsVideo) -> CmsVideo {
        CmsVideo(
            id: video.id,
            title: video.title,
            poster: video.poster,
            remarks: video.remarks,
            year: video.year,
            area: video.area,
            actor: video.actor,
            director: video.director,
            description: video.description,
            tag: video.tag,
            doubanScore: video.doubanScore,
            rtScore: video.rtScore,
            lines: [],
            sourceWarnings: video.sourceWarnings,
            backdropUrl: video.backdropUrl,
            logoUrl: video.logoUrl
        )
    }

    private static func stringValue(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intValue(_ any: Any?, fallback: Int) -> Int {
        guard let any = any, !(any is NSNull) else { return fallback }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return v
        }
        return fallback
    }

    private static func queryEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

private extension String {
    func nonEmptyOrFallback(_ fallback: String) -> String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
