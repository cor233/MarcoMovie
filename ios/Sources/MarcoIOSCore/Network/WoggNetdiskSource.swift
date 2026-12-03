// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Native catalogue adapter for WoGG (`csp_Wogg` / `csp_WoggGuard`) and WoGG-family
/// 4K netdisk spiders (`csp_Wobg`, `csp_Wanou`, `csp_Panhub`, `csp_Zhizhen`, `csp_Mihdr`,
/// `csp_Muou`, `csp_Shandian`, `csp_Xiaomi`, `csp_Erxiao`, `csp_Ouge`, `csp_Tudou`,
/// `csp_Labi`, `csp_Duoduo`, `csp_Huban`, `csp_Huajuan`, `csp_Xiaopan`, `csp_Kuaiying`,
/// `csp_Qingying`, `csp_Woniu`, `csp_Zhinan`, `csp_Yidong4k`, `csp_Fengye4k`, `csp_Fengqi4k`,
/// `csp_Kaka`, `csp_Jike`, `csp_Qiwei`, `csp_Leijing`, `csp_Haimian`, `csp_Panta`, `csp_Yiso`, etc.).
///
/// Data-only parser; never embeds default domains and relies solely on user-configured
/// `site.ext` (direct domains, `token|domain` pipe syntax, or remote `.json`/`.txt`/`.conf` config URLs).
/// Emits grouped `"4K 网盘 · <Provider>"` lines with `mmshare://<normalizedUrl>` episodes.
public final class WoggNetdiskSource: @unchecked Sendable {
    public typealias PostFetcher = @Sendable (_ url: String, _ body: [String: Any], _ headers: [String: String]) async throws -> String

    public static let defaultCategories: [CmsCategory] = [
        CmsCategory(id: "1", name: "电影"),
        CmsCategory(id: "2", name: "剧集"),
        CmsCategory(id: "44", name: "臻彩"),
        CmsCategory(id: "6", name: "短漫剧"),
        CmsCategory(id: "3", name: "动漫"),
        CmsCategory(id: "4", name: "综艺"),
        CmsCategory(id: "46", name: "纪录片"),
        CmsCategory(id: "5", name: "音乐"),
    ]

    private static let supportedApiPattern = try! NSRegularExpression(
        pattern: #"^csp_(?:wogg|wobg|wanou|panhub|zhizhen|mihdr|muou|shandian|xiaomi|erxiao|ouge|tudou|labi|duoduo|huban|huajuan|xiaopan|kuaiying|qingying|woniu|zhinan|yidong|yidong4k|fengye|fengye4k|fengqi4k|kaka|jike|qiwei|leijing|haimian|panta|yiso|mogg|tianyi|xunlei|guangya|pan123|123pan|pikpak|feimao|ok|pg|qiaoji)(?:guard)?$"#,
        options: [.caseInsensitive]
    )

    private static let domainKeys: Set<String> = [
        "siteurl", "siteurls", "site", "url", "urls", "host", "hosts",
        "domain", "domains", "baseurl", "base_url", "home", "api", "server", "servers",
    ]

    private static let configKeys: Set<String> = [
        "config", "configurl", "domainconfig", "domainurl",
    ]

    private static let sensitiveHeaderNames: Set<String> = [
        "authorization", "cookie", "cookie2", "proxy-authorization", "host",
    ]

    private static let blockedAssetExtensions: [String] = [
        ".jar", ".js", ".mjs", ".py", ".zip", ".png", ".jpg",
    ]

    private static let configFileExtensions: [String] = [
        ".json", ".txt", ".conf",
    ]

    private static let maxDomains = 8
    private static let maxConfigFetches = 4
    private static let maxConfigBytes = 256 * 1024
    private static let totalBudgetSeconds: TimeInterval = 18.0
    private static let perRequestTimeoutSeconds: TimeInterval = 7.0

    private let httpClient: ResilientHttpClient
    private let customPostFetcher: PostFetcher?
    private let customJarBytesFetcher: CspBytesFetcher?

    public init(
        session: URLSession? = nil,
        httpClient: ResilientHttpClient? = nil,
        postJson: PostFetcher? = nil,
        jarBytesFetcher: CspBytesFetcher? = nil
    ) {
        if let httpClient = httpClient {
            self.httpClient = httpClient
        } else if let session = session {
            self.httpClient = ResilientHttpClient(session: session)
        } else {
            self.httpClient = .shared
        }
        self.customPostFetcher = postJson
        self.customJarBytesFetcher = jarBytesFetcher
    }

    // MARK: - Site Support & Domain / Remote Config Parsing

    public static func supports(_ site: CmsSite) -> Bool {
        guard site.type == 3 else { return false }
        let api = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = CmsSite.cspVariantCandidates(api)
        guard candidates.contains(where: { candidate in
            supportedApiPattern.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil
        }) else {
            return false
        }
        return !parseDomains(from: site.ext, siteKey: api).isEmpty
            || !parseDomains(from: site.ext, siteKey: site.sourceKey).isEmpty
            || !parseConfigUrls(from: site.ext, siteKey: api).isEmpty
            || !parseConfigUrls(from: site.ext, siteKey: site.sourceKey).isEmpty
            || !site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func isConfigFileUrl(_ url: URL) -> Bool {
        let lowerPath = url.path.lowercased()
        return configFileExtensions.contains { lowerPath.hasSuffix($0) }
    }

    public static func parseDomains(from rawExt: String, siteKey: String = "") -> [URL] {
        extractAddresses(from: rawExt, siteKey: siteKey, configsOnly: false)
            .filter { !isConfigFileUrl($0) }
    }

    public static func parseConfigUrls(from rawExt: String, siteKey: String = "") -> [URL] {
        extractAddresses(from: rawExt, siteKey: siteKey, configsOnly: true)
    }

    private static func extractAddresses(
        from rawExt: Any,
        siteKey: String = "",
        configsOnly: Bool
    ) -> [URL] {
        var results: [URL] = []
        var seen = Set<String>()
        let normalizedKey = siteKey
            .lowercased()
            .replacingOccurrences(of: "csp_", with: "")
            .replacingOccurrences(of: #"guard$"#, with: "", options: .regularExpression)

        func normalizeCandidate(_ raw: String) -> URL? {
            var token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }
            if token.hasPrefix("//") { token = "https:\(token)" }
            if !token.contains("://") && !token.contains(" ") {
                if let re = try? NSRegularExpression(
                    pattern: #"^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(?::\d+)?(?:/[^\s]*)?$"#,
                    options: []
                ),
                   re.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)) != nil
                {
                    token = "https://\(token)"
                }
            }
            guard var comps = URLComponents(string: token),
                  let scheme = comps.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = comps.host, !host.isEmpty,
                  (comps.user ?? "").isEmpty,
                  (comps.password ?? "").isEmpty
            else { return nil }

            let lowerPath = comps.path.lowercased()
            if blockedAssetExtensions.contains(where: { lowerPath.hasSuffix($0) }) { return nil }
            if CloudShareUrlNormalizer.extendedCloudProviderForShare(token) != nil { return nil }

            comps.fragment = nil
            if comps.path.isEmpty { comps.path = "/" }
            return comps.url
        }

        func visit(_ any: Any, depth: Int, inConfigField: Bool) {
            guard depth <= 6, results.count < maxDomains else { return }
            if let s = any as? String {
                let sTrim = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sTrim.isEmpty, sTrim.utf8.count < maxConfigBytes else { return }
                if sTrim.hasPrefix("{") || sTrim.hasPrefix("[") || sTrim.hasPrefix("\"") {
                    if let parsed = try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(sTrim).utf8)) {
                        visit(parsed, depth: depth + 1, inConfigField: inConfigField)
                        return
                    }
                }
                // Splits whitespace, commas, semicolons, AND `|` pipe syntax (`token|domain` / `config|domain`)
                let tokens = sTrim.components(separatedBy: CharacterSet(charactersIn: " \t\r\n,;|"))
                for tok in tokens {
                    guard let uri = normalizeCandidate(tok) else { continue }
                    let matchesKind = configsOnly
                        ? (inConfigField || isConfigFileUrl(uri))
                        : (!isConfigFileUrl(uri))
                    if matchesKind && seen.insert(uri.absoluteString).inserted {
                        results.append(uri)
                        if results.count >= maxDomains { break }
                    }
                }
            } else if let arr = any as? [Any] {
                for item in arr {
                    visit(item, depth: depth + 1, inConfigField: inConfigField)
                    if results.count >= maxDomains { break }
                }
            } else if let dict = any as? [String: Any] {
                for (k, v) in dict {
                    let lk = k.lowercased()
                    if domainKeys.contains(lk) || configKeys.contains(lk) || lk == normalizedKey || lk == siteKey.lowercased() {
                        visit(v, depth: depth + 1, inConfigField: configKeys.contains(lk))
                    } else if ["data", "sites", "configurations"].contains(lk), v is [String: Any] {
                        visit(v, depth: depth + 1, inConfigField: false)
                    }
                    if results.count >= maxDomains { break }
                }
            }
        }

        visit(rawExt, depth: 0, inConfigField: false)
        return results
    }

    // MARK: - Static Public Entrypoints (CmsClient Compatible)

    public static func homeContent(
        site: CmsSite,
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        if WoggSource.supports(site) {
            do {
                return try await WoggSource.shared.homeContent(site: site, fetchText: fetchText)
            } catch {
                if !supports(site) { throw error }
            }
        }
        return try await WoggNetdiskSource().home(site: site, fetchText: fetchText)
    }

    public static func categoryContent(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        if WoggSource.supports(site) {
            do {
                return try await WoggSource.shared.categoryContent(
                    site: site,
                    categoryId: categoryId,
                    page: page,
                    filters: filters,
                    fetchText: fetchText
                )
            } catch {
                if !supports(site) { throw error }
            }
        }
        return try await WoggNetdiskSource().category(
            site: site,
            categoryId: categoryId,
            page: page,
            filters: filters,
            fetchText: fetchText
        )
    }

    public static func searchContent(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        if WoggSource.supports(site) {
            do {
                return try await WoggSource.shared.searchContent(
                    site: site,
                    keyword: keyword,
                    page: page,
                    fetchText: fetchText
                )
            } catch {
                if !supports(site) { throw error }
            }
        }
        return try await WoggNetdiskSource().search(
            site: site,
            keyword: keyword,
            page: page,
            fetchText: fetchText
        ).videos
    }

    public static func detailContent(
        site: CmsSite,
        video: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        if WoggSource.supports(site) {
            do {
                return try await WoggSource.shared.detailContent(
                    site: site,
                    video: video,
                    fetchText: fetchText,
                    expandShares: true
                )
            } catch {
                if !supports(site) { throw error }
            }
        }
        return try await WoggNetdiskSource().detail(site: site, video: video, fetchText: fetchText)
    }

    // MARK: - Instance Entrypoints (Injectable Transport for Unit Tests)

    public func homeContent(site: CmsSite) async throws -> SiteHomePayload {
        try await home(site: site, fetchText: makeDefaultTextFetcher())
    }

    public func categoryContent(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:]
    ) async throws -> CmsListing {
        try await category(site: site, categoryId: categoryId, page: page, filters: filters, fetchText: makeDefaultTextFetcher())
    }

    public func searchContent(
        site: CmsSite,
        keyword: String,
        page: Int = 1
    ) async throws -> CmsListing {
        try await search(site: site, keyword: keyword, page: page, fetchText: makeDefaultTextFetcher())
    }

    public func detailContent(
        site: CmsSite,
        video: CmsVideo
    ) async throws -> CmsVideo {
        try await detail(site: site, video: video, fetchText: makeDefaultTextFetcher())
    }

    // MARK: - Core Adapter Execution

    private final class SessionState: @unchecked Sendable {
        var credentialOrigin: URL?
        var prefetched: [URL: String] = [:]
        var resolvedConfig: (domains: [URL], configured: Bool, credentialOrigin: URL?)?
    }

    private func home(site: CmsSite, fetchText: CspTextFetcher) async throws -> SiteHomePayload {
        let state = SessionState()
        return try await executeWithFallback(
            site: site,
            action: "home",
            state: state,
            fetchText: fetchText
        ) { raw, uri in
            let parsedCats = Self.parseCategories(raw: raw, baseUrl: uri)
            let categories = parsedCats.isEmpty ? Self.defaultCategories : parsedCats
            var listing = Self.parseListing(raw: raw, baseUrl: uri, page: 1)
            if listing.videos.isEmpty, let firstCat = categories.first {
                if let firstListing = try? await self.category(
                    site: site,
                    categoryId: firstCat.id,
                    page: 1,
                    filters: [:],
                    fetchText: fetchText,
                    state: state
                ), !firstListing.videos.isEmpty {
                    listing = firstListing
                }
            }
            return SiteHomePayload(categories: categories, listing: listing)
        }
    }

    private func category(
        site: CmsSite,
        categoryId: String,
        page: Int,
        filters: [String: String],
        fetchText: CspTextFetcher,
        state: SessionState = SessionState()
    ) async throws -> CmsListing {
        let hasSubFilter = Self.hasActiveSubFilter(filters)
        let yearRaw = (filters["year"] ?? filters["11"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasNonNumericYear = hasSubFilter && !yearRaw.isEmpty && yearRaw != "全部" && !Self.isFourDigitYear(yearRaw)
        let serverApplied = hasSubFilter && !hasNonNumericYear

        return try await executeWithFallback(
            site: site,
            action: "category",
            id: categoryId,
            page: max(1, page),
            filters: filters,
            state: state,
            fetchText: fetchText,
            acceptResult: hasSubFilter ? { !$0.videos.isEmpty } : nil
        ) { raw, uri in
            let parsed = Self.parseListing(raw: raw, baseUrl: uri, page: max(1, page))
            return CmsListing(
                page: parsed.page,
                pageCount: parsed.pageCount,
                videos: parsed.videos,
                sourceFiltered: serverApplied,
                filters: parsed.filters
            )
        }
    }

    private func search(
        site: CmsSite,
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CmsListing() }
        let state = SessionState()
        return try await executeWithFallback(
            site: site,
            action: "search",
            keyword: trimmed,
            page: max(1, page),
            state: state,
            fetchText: fetchText
        ) { raw, uri in
            Self.parseListing(raw: raw, baseUrl: uri, page: max(1, page))
        }
    }

    private func detail(
        site: CmsSite,
        video: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let existingShares = video.lines
            .flatMap(\.episodes)
            .filter { ep in
                ep.url.lowercased().hasPrefix("mmshare://")
                    || CloudShareUrlNormalizer.extendedCloudProviderForShare(ep.url) != nil
            }
        if !existingShares.isEmpty {
            let grouped = Self.groupShares(existingShares)
            let nonShareLines = video.lines.filter { line in
                !line.episodes.contains { ep in
                    ep.url.lowercased().hasPrefix("mmshare://")
                        || CloudShareUrlNormalizer.extendedCloudProviderForShare(ep.url) != nil
                }
            }
            return Self.copyVideo(video, lines: grouped + nonShareLines)
        }

        if CloudShareUrlNormalizer.extendedCloudProviderForShare(video.id) != nil {
            return Self.copyVideo(
                video,
                lines: Self.groupShares([CmsEpisode(name: video.title, url: video.id)])
            )
        }

        let state = SessionState()
        return try await executeWithFallback(
            site: site,
            action: "detail",
            id: video.id,
            state: state,
            fetchText: fetchText
        ) { raw, uri in
            let parsed = Self.parseDetail(raw: raw, baseUrl: uri, fallback: video)
            if !parsed.lines.isEmpty || !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
                return parsed
            }

            // Intermediate `/vodplay/`, `/vod/play/`, `/play/` same-origin follow-up (up to 8 links)
            let playLinks = Self.extractIntermediatePlayLinks(html: raw, baseUrl: uri, fallbackTitle: parsed.title)
            var discoveredShares: [CmsEpisode] = []
            for link in playLinks.prefix(8) {
                try Task.checkCancellation()
                guard let targetUrl = URL(string: link.url) else { continue }
                if let pageHtml = try? await fetchText(link.url, Self.headers(for: site, target: targetUrl, credentialOrigin: state.credentialOrigin)) {
                    let subDetail = Self.parseDetail(
                        raw: pageHtml,
                        baseUrl: targetUrl,
                        fallback: CmsVideo(id: link.url, title: link.label)
                    )
                    discoveredShares.append(contentsOf: subDetail.lines.flatMap(\.episodes))
                }
            }
            return Self.copyVideo(parsed, lines: Self.groupShares(discoveredShares))
        }
    }

    private func resolveConfiguration(
        site: CmsSite,
        state: SessionState,
        fetchText: CspTextFetcher
    ) async throws -> (domains: [URL], configured: Bool, credentialOrigin: URL?) {
        var domains = Self.parseDomains(from: site.ext, siteKey: site.api)
        for d in Self.parseDomains(from: site.ext, siteKey: site.sourceKey) where !domains.contains(d) {
            domains.append(d)
        }

        let ambiguous: Set<URL> = Set(domains.filter { uri in
            let path = uri.path
            guard path != "/" && !path.hasSuffix("/") else { return false }
            let lower = path.lowercased()
            return !lower.hasSuffix(".html") && !lower.hasSuffix(".htm") && !lower.hasSuffix(".php") && !lower.contains("/api")
        })

        var refs: [URL] = []
        var refSeen = Set<String>()
        func appendRef(_ u: URL) {
            if refSeen.insert(u.absoluteString).inserted { refs.append(u) }
        }
        for u in Self.parseConfigUrls(from: site.ext, siteKey: site.api) { appendRef(u) }
        for u in Self.parseConfigUrls(from: site.ext, siteKey: site.sourceKey) { appendRef(u) }
        for u in ambiguous { appendRef(u) }

        let credentialOrigin = domains.first ?? refs.first
        var visited = Set<String>()
        var reachedConfig = false

        var idx = 0
        while idx < refs.count && idx < Self.maxConfigFetches {
            try Task.checkCancellation()
            let ref = refs[idx]
            idx += 1
            guard visited.insert(ref.absoluteString).inserted else { continue }
            do {
                let text = try await fetchText(
                    ref.absoluteString,
                    Self.headers(for: site, target: ref, credentialOrigin: credentialOrigin)
                )
                if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
                    state.prefetched[ref] = text
                    if !Self.isConfigFileUrl(ref) && !domains.contains(ref) {
                        domains.append(ref)
                    }
                    continue
                }
                reachedConfig = true
                guard text.utf8.count <= Self.maxConfigBytes else { continue }
                var found = Self.parseDomains(from: text, siteKey: site.api)
                for d in Self.parseDomains(from: text, siteKey: site.sourceKey) where !found.contains(d) {
                    found.append(d)
                }
                let nested = Self.parseConfigUrls(from: text, siteKey: site.api)
                    .filter { Self.isConfigFileUrl($0) || !found.contains($0) }
                if ambiguous.contains(ref) {
                    if found.isEmpty && nested.isEmpty {
                        state.prefetched[ref] = text
                    } else {
                        domains.removeAll { $0 == ref }
                    }
                }
                for d in found where !domains.contains(d) { domains.append(d) }
                for n in nested { appendRef(n) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }

        if domains.isEmpty {
            let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pluginRef.isEmpty {
                let bytesFetcher: CspBytesFetcher = { [httpClient, customJarBytesFetcher] urlStr, headers in
                    if let custom = customJarBytesFetcher {
                        return try await custom(urlStr, headers)
                    }
                    guard let jarUrl = URL(string: CmsParser.normalizeUrl(urlStr)) else {
                        throw MarcoError.invalidFormat("无效的插件地址：\(urlStr)")
                    }
                    var req = URLRequest(url: jarUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
                    req.httpMethod = "GET"
                    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
                    let (data, http, _) = try await httpClient.send(req)
                    guard (200...299).contains(http.statusCode) else {
                        throw MarcoError.networkFailure("HTTP \(http.statusCode)")
                    }
                    return data
                }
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
                    for rawOrigin in analysis.candidateDomains {
                        guard CloudShareUrlNormalizer.extendedCloudProviderForShare(rawOrigin) == nil,
                              let u = URL(string: rawOrigin)
                        else { continue }
                        if !domains.contains(u) {
                            domains.append(u)
                        }
                    }
                }
            }
        }

        let configured = !domains.isEmpty || reachedConfig
        state.credentialOrigin = credentialOrigin ?? domains.first
        var uniqueDomains: [URL] = []
        var seenDom = Set<String>()
        for d in domains where seenDom.insert(d.absoluteString).inserted {
            uniqueDomains.append(d)
            if uniqueDomains.count >= Self.maxDomains { break }
        }
        return (uniqueDomains, configured, credentialOrigin ?? uniqueDomains.first)
    }

    private func executeWithFallback<T>(
        site: CmsSite,
        action: String,
        id: String = "",
        keyword: String = "",
        page: Int = 1,
        filters: [String: String] = [:],
        state: SessionState,
        fetchText: CspTextFetcher,
        acceptResult: ((T) -> Bool)? = nil,
        parse: (String, URL) async throws -> T
    ) async throws -> T {
        var config: (domains: [URL], configured: Bool, credentialOrigin: URL?)
        if let existing = state.resolvedConfig, !existing.domains.isEmpty {
            config = existing
        } else {
            config = try await resolveConfiguration(site: site, state: state, fetchText: fetchText)
            state.resolvedConfig = config
        }
        let options = Self.decodeOptions(site.ext)
        let isPostSearch = Self.isPostSearchMode(options)
        let startTime = Date()
        var fallbackEmpty: T?

        for routeIndex in 0..<4 {
            var domainIdx = 0
            while domainIdx < config.domains.count && domainIdx < Self.maxDomains {
                try Task.checkCancellation()
                let elapsed = Date().timeIntervalSince(startTime)
                if elapsed >= Self.totalBudgetSeconds { break }

                let base = config.domains[domainIdx]
                domainIdx += 1

                let routes = Self.buildRoutes(
                    site: site,
                    options: options,
                    base: base,
                    action: action,
                    id: id,
                    keyword: keyword,
                    page: max(1, page),
                    filters: filters
                )
                guard routeIndex < routes.count else { continue }
                let target = routes[routeIndex]
                let reqHeaders = Self.headers(for: site, target: target, credentialOrigin: config.credentialOrigin)
                let remaining = max(1.0, min(Self.perRequestTimeoutSeconds, Self.totalBudgetSeconds - elapsed))

                do {
                    let raw: String
                    if action == "search" && isPostSearch {
                        let keywordField = (options["keywordField"] as? String) ?? "kw"
                        let postUrl = Self.stripSearchQueryParams(target)
                        let payload: [String: Any] = [
                            keywordField: keyword,
                            "page": max(1, page),
                            "res": "merge",
                        ]
                        raw = try await performPostJson(url: postUrl, body: payload, headers: reqHeaders, timeout: remaining)
                    } else if let cached = state.prefetched.removeValue(forKey: target) {
                        raw = cached
                    } else {
                        raw = try await fetchText(target.absoluteString, reqHeaders)
                    }

                    // Dynamic domain discovery if JSON returns mirror map rather than media records
                    let trimRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimRaw.hasPrefix("{"),
                       let obj = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(trimRaw).utf8))) as? [String: Any],
                       !obj.keys.contains(where: { ["list", "results", "items", "vod_name"].contains($0) })
                    {
                        let discovered = Self.extractAddresses(from: obj, siteKey: site.api, configsOnly: false)
                            .filter { !Self.isConfigFileUrl($0) }
                        var added = false
                        for d in discovered where config.domains.count < Self.maxDomains && !config.domains.contains(d) {
                            config.domains.append(d)
                            added = true
                        }
                        if added {
                            state.resolvedConfig = config
                            continue
                        }
                    }

                    let parsed = try await parse(raw, target)
                    if let accept = acceptResult, !accept(parsed) {
                        if fallbackEmpty == nil { fallbackEmpty = parsed }
                        continue
                    }
                    return parsed
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    continue
                }
            }
        }

        if let fallbackEmpty = fallbackEmpty {
            return fallbackEmpty
        }
        throw MarcoError.networkFailure("网盘站点暂不可用，请检查站点域名或稍后重试")
    }

    // MARK: - Route Builder (Dual HTML + JSON API + 12-Slot Filters)

    private static func buildRoutes(
        site: CmsSite,
        options: [String: Any],
        base: URL,
        action: String,
        id: String,
        keyword: String,
        page: Int,
        filters: [String: String]
    ) -> [URL] {
        let filterArea = cleanFilterValue(filters["area"] ?? filters["1"])
        let filterBy = cleanFilterValue(filters["by"] ?? filters["2"])
        let filterClass = cleanFilterValue(filters["class"] ?? filters["3"])
        let filterLetter = cleanFilterValue(filters["letter"] ?? filters["5"])
        let filterYearRaw = cleanFilterValue(filters["year"] ?? filters["11"])
        let filterYear = isFourDigitYear(filterYearRaw) ? filterYearRaw : ""
        let hasServerFilter = !filterArea.isEmpty || !filterBy.isEmpty || !filterClass.isEmpty || !filterLetter.isEmpty || !filterYear.isEmpty

        if let customPath = options["\(action)Path"] as? String, !customPath.isEmpty, !hasServerFilter {
            let replaced = customPath
                .replacingOccurrences(of: "{id}", with: queryEncode(id))
                .replacingOccurrences(of: "{wd}", with: queryEncode(keyword))
                .replacingOccurrences(of: "{page}", with: "\(page)")
            if let resolved = URL(string: replaced, relativeTo: base)?.absoluteURL,
               ResilientHttpClient.isSameOrigin(base, resolved)
            {
                return [resolved]
            }
        }

        let isApi = isApiMode(site: site, options: options, base: base)
        let isCmsApi = base.path.lowercased().contains("provide/vod")

        if action == "home" {
            var list = [base]
            if isApi && !isCmsApi {
                if let u1 = resolvePath("/api/list?page=1", base: base) { list.append(u1) }
                if let u2 = resolvePath("/api/categories", base: base) { list.append(u2) }
            }
            return list
        }

        if action == "detail" {
            if let existing = URL(string: id), (existing.scheme != nil || id.hasPrefix("/")) {
                var relPath = existing.path
                if let q = existing.query, !q.isEmpty { relPath += "?\(q)" }
                if let target = resolvePath(relPath, base: base) { return [target] }
            }
            if isApi {
                if isCmsApi {
                    return [appendQuery(base, ["ac": "detail", "ids": id])].compactMap { $0 }
                }
                if let apiDetail = resolvePath("/api/detail", base: base),
                   let withId = appendQuery(apiDetail, ["id": id])
                {
                    return [withId]
                }
            }
            let encId = queryEncode(id)
            return [
                resolvePath("/index.php/vod/detail/id/\(encId).html", base: base),
                resolvePath("/voddetail/\(encId).html", base: base),
            ].compactMap { $0 }
        }

        if action == "search" {
            if isCmsApi {
                return [appendQuery(base, ["ac": "detail", "wd": keyword, "pg": "\(page)"])].compactMap { $0 }
            }
            var routes: [URL] = []
            if isApi {
                let apiBase = base.path.lowercased().contains("/api") ? base : (resolvePath("/api/search", base: base) ?? base)
                if let u = appendQuery(apiBase, ["q": keyword, "keyword": keyword, "page": "\(page)"]) {
                    routes.append(u)
                }
            }
            if let searchPhp = resolvePath("/index.php/vod/search.html", base: base),
               let u = appendQuery(searchPhp, ["wd": keyword, "page": "\(page)"])
            {
                routes.append(u)
            }
            if let vodSearch = resolvePath("/vodsearch/\(queryEncode(keyword))----------\(page)---.html", base: base) {
                routes.append(vodSearch)
            }
            return routes
        }

        // Category action
        if isCmsApi {
            var q: [String: String] = ["ac": "detail", "pg": "\(page)"]
            if !id.isEmpty { q["t"] = id }
            if !filterArea.isEmpty { q["area"] = filterArea }
            if !filterClass.isEmpty { q["class"] = filterClass }
            if !filterYear.isEmpty { q["year"] = filterYear }
            if !filterLetter.isEmpty { q["letter"] = filterLetter }
            if !filterBy.isEmpty { q["by"] = filterBy }
            return [appendQuery(base, q)].compactMap { $0 }
        }

        if isApi {
            let apiBase = base.path.lowercased().contains("/api") ? base : (resolvePath("/api/list", base: base) ?? base)
            var q: [String: String] = ["page": "\(page)"]
            if !id.isEmpty { q["type"] = id }
            if !filterArea.isEmpty { q["area"] = filterArea }
            if !filterClass.isEmpty { q["class"] = filterClass }
            if !filterYear.isEmpty { q["year"] = filterYear }
            if !filterLetter.isEmpty { q["letter"] = filterLetter }
            if !filterBy.isEmpty { q["by"] = filterBy }
            return [appendQuery(apiBase, q)].compactMap { $0 }
        }

        if hasServerFilter {
            let catId = extractNumericCategoryId(id)
            let effectiveCat = catId.isEmpty ? "1" : catId
            let longArea = normalizeMacCmsArea(filterArea, longForm: true)
            let shortArea = normalizeMacCmsArea(filterArea, longForm: false)

            func buildVodShow(areaToken: String) -> URL? {
                var slots = [String](repeating: "", count: 12)
                slots[0] = queryEncode(effectiveCat)
                if !areaToken.isEmpty { slots[1] = queryEncode(areaToken) }
                if !filterBy.isEmpty { slots[2] = queryEncode(filterBy) }
                if !filterClass.isEmpty { slots[3] = queryEncode(filterClass) }
                if !filterLetter.isEmpty { slots[5] = queryEncode(filterLetter) }
                slots[8] = "\(page)"
                if !filterYear.isEmpty { slots[11] = queryEncode(filterYear) }
                return resolvePath("/vodshow/\(slots.joined(separator: "-")).html", base: base)
            }

            func buildIndexShow(areaToken: String) -> URL? {
                var segs: [String] = []
                if !areaToken.isEmpty { segs += ["area", queryEncode(areaToken)] }
                if !filterBy.isEmpty { segs += ["by", queryEncode(filterBy)] }
                if !filterClass.isEmpty { segs += ["class", queryEncode(filterClass)] }
                if !filterLetter.isEmpty { segs += ["letter", queryEncode(filterLetter)] }
                segs += ["id", queryEncode(effectiveCat), "page", "\(page)"]
                if !filterYear.isEmpty { segs += ["year", queryEncode(filterYear)] }
                return resolvePath("/index.php/vod/show/\(segs.joined(separator: "/")).html", base: base)
            }

            var out: [URL] = []
            if let u = buildVodShow(areaToken: longArea) { out.append(u) }
            if shortArea != longArea, let u = buildVodShow(areaToken: shortArea) { out.append(u) }
            if let u = buildIndexShow(areaToken: longArea) { out.append(u) }
            if shortArea != longArea, let u = buildIndexShow(areaToken: shortArea) { out.append(u) }
            return out
        }

        if id.contains("/"), let old = URL(string: id) {
            var path = old.path
            if page > 1 && matchesRegex(path, pattern: #"/vod/type/id/\d+\.html$"#) {
                path = path.replacingOccurrences(of: ".html", with: "/page/\(page).html")
            }
            if let resolved = resolvePath(path, base: base) {
                var extraQ: [String: String] = [:]
                if let comps = URLComponents(url: old, resolvingAgainstBaseURL: false) {
                    for item in comps.queryItems ?? [] { extraQ[item.name] = item.value ?? "" }
                }
                if page > 1 && !path.contains("/page/") { extraQ["page"] = "\(page)" }
                return [extraQ.isEmpty ? resolved : (appendQuery(resolved, extraQ) ?? resolved)]
            }
        }

        let encId = queryEncode(id)
        return [
            resolvePath("/index.php/vod/type/id/\(encId)/page/\(page).html", base: base),
            resolvePath("/vodshow/\(encId)--------\(page)---.html", base: base),
        ].compactMap { $0 }
    }

    // MARK: - Dual-Mode Parsers (HTML DOM & JSON API)

    public static func parseCategories(raw: String, baseUrl: URL) -> [CmsCategory] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("<") {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(trimmed).utf8))) as? [String: Any] else {
                return []
            }
            let list = (obj["class"] as? [[String: Any]])
                ?? (obj["categories"] as? [[String: Any]])
                ?? ((obj["data"] as? [String: Any])?["categories"] as? [[String: Any]])
                ?? []
            return list.compactMap { item in
                let id = str(item["type_id"] ?? item["id"])
                let name = str(item["type_name"] ?? item["name"])
                guard !id.isEmpty, !name.isEmpty else { return nil }
                return CmsCategory(id: id, name: name)
            }
        }

        var result: [CmsCategory] = []
        var seen = Set<String>()
        if let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) {
            for m in re.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let rHref = Range(m.range(at: 1), in: raw),
                      let rText = Range(m.range(at: 2), in: raw)
                else { continue }
                let href = String(raw[rHref])
                guard let target = URL(string: href, relativeTo: baseUrl)?.absoluteURL,
                      ResilientHttpClient.isSameOrigin(baseUrl, target),
                      matchesRegex(target.path, pattern: #"/(?:vodtype|vodshow|vod/type|vod/show|type|category)[/\-]"#)
                else { continue }
                let name = CmsParser.cleanHtml(String(raw[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.count <= 20, seen.insert(target.absoluteString).inserted else { continue }
                result.append(CmsCategory(id: target.absoluteString, name: name))
            }
        }
        return result
    }

    public static func parseListing(raw: String, baseUrl: URL, page: Int = 1) -> CmsListing {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("<") {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(trimmed).utf8)) else {
                return CmsListing(page: max(1, page), pageCount: max(1, page), videos: [])
            }
            let dict = parsed as? [String: Any]
            let envelope = (dict?["data"] as? [String: Any]) ?? dict
            let curPage = intOr(envelope?["page"], fallback: max(1, page))
            let totalPages = intOr(
                envelope?["pagecount"] ?? envelope?["total_pages"] ?? envelope?["last_page"],
                fallback: curPage
            )
            let records = extractJsonRecords(parsed, depth: 0)
            let videos = records.map { jsonVideo(from: $0, baseUrl: baseUrl) }
            return CmsListing(page: curPage, pageCount: max(curPage, totalPages), videos: videos)
        }

        var videos: [CmsVideo] = []
        var seen = Set<String>()

        // Strategy 1: Structured card containers (.module-card-item, .module-item, .module-search-item, stui/myui/hl)
        let cardPattern = #"<(?:div|li)\b[^>]*class=["'][^"']*(?:module-card-item|module-item\b|module-search-item|stui-vodlist__box|myui-vodlist__box|hl-list-item)[^"']*["'][^>]*>([\s\S]*?)(?=<(?:div|li)\b[^>]*class=["'][^"']*(?:module-card-item|module-item\b|module-search-item|stui-vodlist__box|myui-vodlist__box|hl-list-item)|$)"#
        if let cardRe = try? NSRegularExpression(pattern: cardPattern, options: [.caseInsensitive]) {
            for m in cardRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let r = Range(m.range(at: 1), in: raw) else { continue }
                let card = String(raw[r])
                guard let href = firstMatchGroup(in: card, pattern: #"<a\b[^>]*href=["']([^"']*/(?:voddetail|vod/detail|detail|movie|subject)[/\-][^"']*)["']"#, group: 1),
                      let targetUrl = URL(string: href, relativeTo: baseUrl)?.absoluteURL,
                      ResilientHttpClient.isSameOrigin(baseUrl, targetUrl),
                      seen.insert(targetUrl.absoluteString).inserted
                else { continue }

                let rawTitle = firstMatchGroup(in: card, pattern: #"<a\b[^>]*title=["']([^"']+)["']"#, group: 1)
                    ?? firstMatchGroup(in: card, pattern: #"<img\b[^>]*alt=["']([^"']+)["']"#, group: 1)
                    ?? firstMatchGroup(in: card, pattern: #"<(?:div|a|h3|h4|span)\b[^>]*class=["'][^"']*(?:module-card-item-title|module-item-title|title)[^"']*["'][^>]*>([\s\S]*?)</(?:div|a|h3|h4|span)>"#, group: 1)
                    ?? firstMatchGroup(in: card, pattern: #"<h[34]\b[^>]*>([\s\S]*?)</h[34]>"#, group: 1)
                    ?? ""
                let title = cleanEpisodeName(rawTitle, fallback: "")
                guard !title.isEmpty else { continue }

                let rawPoster = extractLazyPosterRaw(from: card)
                let poster = resolvePosterUrl(rawPoster, base: baseUrl)
                let remarks = CmsParser.cleanHtml(
                    firstMatchGroup(in: card, pattern: #"class=["'][^"']*(?:module-item-note|module-item-text|video-serial|pic-text|remarks|hl-lc-1)[^"']*["'][^>]*>([\s\S]*?)</"#, group: 1) ?? ""
                )
                videos.append(CmsVideo(id: targetUrl.absoluteString, title: title, poster: poster, remarks: remarks))
            }
        }

        // Strategy 2: Direct detail anchor fallback
        if videos.isEmpty,
           let anchorRe = try? NSRegularExpression(
               pattern: #"<a\b[^>]*href=["']([^"']*/(?:voddetail|vod/detail|detail|movie|subject)[/\-][^"']*)["'][^>]*>([\s\S]*?)</a>"#,
               options: [.caseInsensitive]
           )
        {
            for m in anchorRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let fullR = Range(m.range, in: raw),
                      let hrefR = Range(m.range(at: 1), in: raw),
                      let innerR = Range(m.range(at: 2), in: raw)
                else { continue }
                let fullTag = String(raw[fullR])
                let href = String(raw[hrefR])
                let inner = String(raw[innerR])
                guard let targetUrl = URL(string: href, relativeTo: baseUrl)?.absoluteURL,
                      ResilientHttpClient.isSameOrigin(baseUrl, targetUrl),
                      seen.insert(targetUrl.absoluteString).inserted
                else { continue }

                let rawTitle = firstMatchGroup(in: fullTag, pattern: #"title=["']([^"']+)["']"#, group: 1)
                    ?? firstMatchGroup(in: inner, pattern: #"alt=["']([^"']+)["']"#, group: 1)
                    ?? inner
                let title = cleanEpisodeName(rawTitle, fallback: "")
                guard !title.isEmpty else { continue }

                let rawPoster = extractLazyPosterRaw(from: fullTag)
                let poster = resolvePosterUrl(rawPoster, base: baseUrl)
                videos.append(CmsVideo(id: targetUrl.absoluteString, title: title, poster: poster))
            }
        }

        var pageCount = max(1, page)
        if let pgRe = try? NSRegularExpression(pattern: #"<a\b[^>]*>([\s\S]*?)</a>"#, options: [.caseInsensitive]) {
            for m in pgRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let rFull = Range(m.range, in: raw), let rText = Range(m.range(at: 1), in: raw) else { continue }
                let text = CmsParser.cleanHtml(String(raw[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
                if let n = Int(text), n > pageCount, n < 10_000 { pageCount = n }
                if String(raw[rFull]).contains("rel=\"next\"") || text.contains("下一页") {
                    pageCount = max(pageCount, page + 1)
                }
            }
        }
        return CmsListing(page: max(1, page), pageCount: pageCount, videos: videos)
    }

    public static func parseDetail(raw: String, baseUrl: URL, fallback: CmsVideo) -> CmsVideo {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("<") {
            let listing = parseListing(raw: raw, baseUrl: baseUrl, page: 1)
            guard let detail = listing.videos.first(where: { $0.id == fallback.id }) ?? listing.videos.first else {
                return fallback
            }
            return copyVideo(
                fallback,
                title: detail.title,
                poster: detail.poster,
                description: detail.description,
                lines: detail.lines
            )
        }

        var shares: [CmsEpisode] = []

        // 1. Extract from structured rows (`module-row-one`, `module-row-info`, anchors, data-url, data-clipboard-text, onclick, textarea)
        let rowPattern = #"<(?:div|li)\b[^>]*class=["'][^"']*(?:module-row-one|module-row-info)[^"']*["'][^>]*>([\s\S]*?)</(?:div|li)>"#
        if let rowRe = try? NSRegularExpression(pattern: rowPattern, options: [.caseInsensitive]) {
            for m in rowRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let r = Range(m.range(at: 1), in: raw) else { continue }
                let rowHtml = String(raw[r])
                let label = cleanEpisodeName(
                    firstMatchGroup(in: rowHtml, pattern: #"title=["']([^"']+)["']"#, group: 1)
                        ?? CmsParser.cleanHtml(rowHtml),
                    fallback: fallback.title
                )
                let code = extractNearbyCode(from: rowHtml)
                for url in extractShareUrls(from: rowHtml) {
                    shares.append(CmsEpisode(name: label, url: withPassword(url, code: code)))
                }
            }
        }

        // 2. Attribute scan across tags (href, data-url, data-clipboard-text, onclick, value)
        if let attrRe = try? NSRegularExpression(
            pattern: #"<([a-z0-9]+)\b([^>]*)>([\s\S]{0,400}?)</\1>"#,
            options: [.caseInsensitive]
        ) {
            for m in attrRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let rAttrs = Range(m.range(at: 2), in: raw),
                      let rInner = Range(m.range(at: 3), in: raw)
                else { continue }
                let attrs = String(raw[rAttrs])
                guard attrs.contains("http") || attrs.contains("push://") || attrs.contains("data-clipboard") || attrs.contains("data-url") else {
                    continue
                }
                let inner = String(raw[rInner])
                let label = cleanEpisodeName(
                    firstMatchGroup(in: attrs, pattern: #"title=["']([^"']+)["']"#, group: 1) ?? inner,
                    fallback: fallback.title
                )
                let code = firstMatchGroup(in: attrs, pattern: #"data-(?:pwd|code)=["']([A-Za-z0-9]{4})["']"#, group: 1)
                    ?? extractNearbyCode(from: inner)
                for url in extractShareUrls(from: attrs) {
                    shares.append(CmsEpisode(name: label, url: withPassword(url, code: code)))
                }
            }
        }

        // 3. Script `player_* = {...}` with `encrypt=1` (URI decode) / `encrypt=2` (Base64) + raw script scan
        if let scriptRe = try? NSRegularExpression(pattern: #"<script\b[^>]*>([\s\S]*?)</script>"#, options: [.caseInsensitive]) {
            for m in scriptRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                guard let r = Range(m.range(at: 1), in: raw) else { continue }
                let scriptText = String(raw[r])
                if let playerJson = firstMatchGroup(in: scriptText, pattern: #"(?:player_\w+\s*=\s*|^\s*)(\{[^;]*\})"#, group: 1),
                   let data = playerJson.data(using: .utf8),
                   let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   var urlVal = obj["url"] as? String
                {
                    let enc = str(obj["encrypt"])
                    if enc == "2", let decodedData = Data(base64Encoded: urlVal), let decodedStr = String(data: decodedData, encoding: .utf8) {
                        urlVal = decodedStr
                    } else if enc == "1", let decodedStr = urlVal.removingPercentEncoding {
                        urlVal = decodedStr
                    }
                    for url in extractShareUrls(from: urlVal) {
                        shares.append(CmsEpisode(name: fallback.title, url: url))
                    }
                }
                for url in extractShareUrls(from: scriptText) {
                    shares.append(CmsEpisode(name: fallback.title, url: url))
                }
            }
        }

        // 4. Full body fallback scan
        for url in extractShareUrls(from: raw) {
            shares.append(CmsEpisode(name: fallback.title, url: url))
        }

        let title = CmsParser.cleanHtml(
            firstMatchGroup(in: raw, pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#, group: 1) ?? ""
        )
        let ogPoster = firstMatchGroup(in: raw, pattern: #"<meta\b[^>]*property=["']og:image["'][^>]*content=["']([^"']+)["']"#, group: 1)
            ?? firstMatchGroup(in: raw, pattern: #"<meta\b[^>]*content=["']([^"']+)["'][^>]*property=["']og:image["']"#, group: 1)
            ?? ""
        var rawPoster = CmsParser.cleanHtml(ogPoster).trimmingCharacters(in: .whitespacesAndNewlines)
        if rawPoster.isEmpty || CmsParser.isBrokenPosterUrl(rawPoster) {
            for containerClass in ["module-item-pic", "video-cover"] {
                if let containerRe = try? NSRegularExpression(
                    pattern: "<(?:div|a)\\b[^>]*class=[\"'][^\"']*\(containerClass)[^\"']*[\"'][^>]*>([\\s\\S]{0,1600}?)</(?:div|a)>",
                    options: [.caseInsensitive]
                ) {
                    var foundUsable = false
                    for match in containerRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                        guard let blockRange = Range(match.range(at: 1), in: raw) else { continue }
                        let candidate = extractLazyPosterRaw(from: String(raw[blockRange]))
                        if !candidate.isEmpty && (!CmsParser.isBrokenPosterUrl(candidate) || rawPoster.isEmpty) {
                            rawPoster = candidate
                            if !CmsParser.isBrokenPosterUrl(candidate) {
                                foundUsable = true
                                break
                            }
                        }
                    }
                    if foundUsable { break }
                }
            }
        }
        let poster = resolvePosterUrl(rawPoster, base: baseUrl)
        let desc = CmsParser.cleanHtml(
            firstMatchGroup(in: raw, pattern: #"class=["'][^"']*(?:module-info-introduction|stui-content__desc|hl-content-wrap)[^"']*["'][^>]*>([\s\S]*?)</div>"#, group: 1)
                ?? firstMatchGroup(in: raw, pattern: #"<meta\b[^>]*name=["']description["'][^>]*content=["']([^"']+)["']"#, group: 1)
                ?? ""
        )

        return copyVideo(
            fallback,
            title: title,
            poster: poster,
            description: desc,
            lines: groupShares(shares)
        )
    }

    public static func extractShareLines(from html: String) -> [CmsLine] {
        let urls = extractShareUrls(from: html)
        let eps = urls.map { CmsEpisode(name: "原画播放", url: $0) }
        return groupShares(eps)
    }

    public static func groupShares(_ shares: [CmsEpisode]) -> [CmsLine] {
        var byProvider: [String: [CmsEpisode]] = [:]
        var seenIdentityToIndex: [String: Int] = [:]

        for ep in shares {
            var raw = ep.url.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.lowercased().hasPrefix("mmshare://") {
                raw = String(raw.dropFirst("mmshare://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let normalized = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(raw),
                  let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(normalized),
                  var comps = URLComponents(string: normalized)
            else { continue }

            let hasPwd = (comps.queryItems ?? []).contains {
                ["pwd", "password", "passcode", "code"].contains($0.name.lowercased()) && !($0.value ?? "").isEmpty
            }
            let strippedItems = (comps.queryItems ?? []).filter {
                !["pwd", "password", "passcode", "code"].contains($0.name.lowercased())
            }
            comps.queryItems = strippedItems.isEmpty ? nil : strippedItems
            let identity = comps.url?.absoluteString ?? normalized

            let label = providerGroupLabel(provider)
            let mmShareUrl = "mmshare://\(normalized)"

            if let existingIdx = seenIdentityToIndex["\(label)|\(identity)"] {
                if var list = byProvider[label], existingIdx < list.count {
                    if !list[existingIdx].url.contains("pwd=") && hasPwd {
                        list[existingIdx] = CmsEpisode(name: list[existingIdx].name, url: mmShareUrl, headers: ep.headers)
                        byProvider[label] = list
                    }
                }
                continue
            }

            var list = byProvider[label] ?? []
            seenIdentityToIndex["\(label)|\(identity)"] = list.count
            list.append(CmsEpisode(name: ep.name, url: mmShareUrl, headers: ep.headers))
            byProvider[label] = list
        }

        let orderedLabels = ["夸克", "UC", "阿里云盘", "百度", "115", "迅雷", "光鸭", "天翼", "移动", "123", "PikPak", "网盘"]
        var lines: [CmsLine] = []
        for label in orderedLabels {
            if let eps = byProvider[label], !eps.isEmpty {
                lines.append(CmsLine(name: "4K 网盘 · \(label)", episodes: eps))
            }
        }
        return lines
    }

    public static func cleanEpisodeName(_ value: String, fallback: String = "网盘资源") -> String {
        var clean = CmsParser.cleanHtml(value)
        clean = clean.replacingOccurrences(of: #"(?:提取码|访问码|密码)\s*[:：]?\s*[a-zA-Z0-9]+"#, with: "", options: .regularExpression)
        clean = clean.replacingOccurrences(
            of: #"(?i)(?:夸克|UC|阿里云?|阿里|百度|115|迅雷|光鸭|天翼|中国?移动|和彩云|123|PikPak)\s*(?:网盘|云盘)|复制链接|点击(?:下载|播放|查看|获取)|立即播放"#,
            with: "",
            options: .regularExpression
        )
        clean = clean.replacingOccurrences(of: #"[【\[（(]\s*[】\]）)]"#, with: "", options: .regularExpression)
        clean = clean.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n·|:：-_"))
        return clean.isEmpty ? fallback : clean
    }

    // MARK: - Share Extraction & JSON Helpers

    private static func extractShareUrls(from raw: String) -> [String] {
        var text = raw
            .replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: #"\u002F"#, with: "/")
            .replacingOccurrences(of: #"\u002f"#, with: "/")
            .replacingOccurrences(of: #"\u003A"#, with: ":")
            .replacingOccurrences(of: #"\u003a"#, with: ":")
            .replacingOccurrences(of: #"\u0026"#, with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")

        for _ in 0..<2 {
            if text.range(of: #"https?%3a"#, options: [.regularExpression, .caseInsensitive]) != nil,
               let decoded = text.removingPercentEncoding
            {
                text = decoded
            } else {
                break
            }
        }

        // Generic URL scan delegated to CloudShareUrlNormalizer (keeps zero hardcoded share hosts in regex!)
        guard let re = try? NSRegularExpression(
            pattern: #"(?:push://)?https?://[^\s<>"'\u4e00-\u9fff，。；！？（）【】]+"#,
            options: [.caseInsensitive]
        ) else { return [] }

        var results: [String] = []
        let fullRange = NSRange(text.startIndex..., in: text)
        for m in re.matches(in: text, range: fullRange) {
            guard let r = Range(m.range, in: text) else { continue }
            let rawCandidate = String(text[r])
            guard var normalized = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(rawCandidate) else {
                continue
            }
            let tailStart = r.upperBound
            let tailEnd = text.index(tailStart, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
            let tail = String(text[tailStart..<tailEnd])
            if let inlineCode = firstMatchGroup(
                in: tail,
                pattern: #"(?:提取码|访问码|密码|pwd|passcode|code)\s*[:：=]?\s*([A-Za-z0-9]{4})(?![A-Za-z0-9])"#,
                group: 1
            ) {
                normalized = withPassword(normalized, code: inlineCode)
            }
            results.append(normalized)
        }
        return results
    }

    private static func extractJsonRecords(_ data: Any, depth: Int) -> [[String: Any]] {
        guard depth <= 6 else { return [] }
        if let arr = data as? [Any] {
            return arr.compactMap { $0 as? [String: Any] }.filter { item in
                item.keys.contains(where: { ["vod_name", "title", "name", "thread_title", "url", "links"].contains($0) })
            }
        }
        guard let dict = data as? [String: Any] else { return [] }
        for key in ["list", "results", "items", "rows", "resources", "data", "result"] {
            if let child = dict[key], (child is [Any] || child is [String: Any]) {
                let found = extractJsonRecords(child, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        if let merged = dict["merged_by_type"] as? [String: Any] {
            var all: [[String: Any]] = []
            for value in merged.values {
                all.append(contentsOf: extractJsonRecords(value, depth: depth + 1))
            }
            return all
        }
        if dict.keys.contains(where: { ["vod_name", "title", "name", "thread_title"].contains($0) }) {
            return [dict]
        }
        return []
    }

    private static func jsonVideo(from item: [String: Any], baseUrl: URL) -> CmsVideo {
        let title = cleanEpisodeName(
            str(item["vod_name"] ?? item["title"] ?? item["name"] ?? item["thread_title"]),
            fallback: "网盘资源"
        )
        var shares: [CmsEpisode] = []

        func walk(_ value: Any, label: String, depth: Int) {
            guard depth <= 8 else { return }
            if let dict = value as? [String: Any] {
                var name = str(dict["name"] ?? dict["title"] ?? dict["episode"])
                if name.isEmpty || matchesRegex(name, pattern: #"^(?:quark|uc|baidu|115|ali(?:yun)?|xunlei|guangya|tianyi|189|yidong|139|pan123|123pan|pikpak|夸克(?:网盘)?|UC网盘|百度(?:网盘)?|阿里(?:云盘|网盘)?|迅雷(?:云盘|网盘)?|光鸭(?:云盘|网盘)?|天翼(?:云盘|网盘)?|移动(?:云盘|网盘)?|123(?:云盘|网盘)?)$"#) {
                    name = label
                }
                if let season = firstMatchGroup(in: label, pattern: #"(第[零一二三四五六七八九十百\d]+季|S\d{1,2}(?!\d))"#, group: 1),
                   !matchesRegex(name, pattern: #"第[零一二三四五六七八九十百\d]+季|S\d{1,2}"#)
                {
                    name = "\(season) \(name)"
                }
                let code = str(dict["pwd"] ?? dict["password"] ?? dict["passcode"] ?? dict["code"])
                for (k, v) in dict {
                    if ["cookie", "token", "headers", "header"].contains(k.lowercased()) { continue }
                    if let s = v as? String {
                        for url in extractShareUrls(from: s) {
                            shares.append(CmsEpisode(name: cleanEpisodeName(name, fallback: title), url: withPassword(url, code: code)))
                        }
                    } else {
                        walk(v, label: name, depth: depth + 1)
                    }
                }
            } else if let arr = value as? [Any] {
                for child in arr { walk(child, label: label, depth: depth + 1) }
            } else if let s = value as? String {
                for url in extractShareUrls(from: s) {
                    shares.append(CmsEpisode(name: label, url: url))
                }
            }
        }

        if let playUrl = item["vod_play_url"] as? String, !playUrl.isEmpty {
            let playFrom = str(item["vod_play_from"])
            for line in CmsParser.parseLines(playFrom: playFrom, playUrl: playUrl) {
                for ep in line.episodes {
                    if let norm = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(ep.url) {
                        shares.append(CmsEpisode(name: cleanEpisodeName(ep.name, fallback: title), url: norm))
                    }
                }
            }
        }
        walk(item, label: title, depth: 0)

        let rawPoster = str(item["vod_pic"] ?? item["pic"] ?? item["cover"] ?? item["vod_pic_thumb"])
        let poster = resolvePosterUrl(rawPoster, base: baseUrl)
        let idStr = str(item["vod_id"] ?? item["id"] ?? item["url"])
        return CmsVideo(
            id: idStr.isEmpty ? (shares.first?.url ?? title) : idStr,
            title: title,
            poster: poster,
            remarks: str(item["vod_remarks"] ?? item["remarks"]),
            year: str(item["vod_year"] ?? item["year"]),
            area: str(item["vod_area"] ?? item["area"]),
            actor: str(item["vod_actor"] ?? item["actor"]),
            description: str(item["vod_content"] ?? item["description"] ?? item["content"]),
            lines: groupShares(shares)
        )
    }

    private static func extractIntermediatePlayLinks(
        html: String,
        baseUrl: URL,
        fallbackTitle: String
    ) -> [(url: String, label: String)] {
        var out: [(url: String, label: String)] = []
        var seen = Set<String>()
        guard let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let rHref = Range(m.range(at: 1), in: html),
                  let rText = Range(m.range(at: 2), in: html)
            else { continue }
            guard let target = URL(string: String(html[rHref]), relativeTo: baseUrl)?.absoluteURL,
                  ResilientHttpClient.isSameOrigin(baseUrl, target),
                  matchesRegex(target.path, pattern: #"/(?:vodplay|vod/play|play)/"#),
                  seen.insert(target.absoluteString).inserted
            else { continue }
            let label = cleanEpisodeName(String(html[rText]), fallback: fallbackTitle)
            out.append((target.absoluteString, label))
        }
        return out
    }

    // MARK: - Transport & Utility Helpers

    private func makeDefaultTextFetcher() -> CspTextFetcher {
        let client = self.httpClient
        return { urlStr, headers in
            guard let url = URL(string: urlStr) else {
                throw MarcoError.invalidFormat("无效的站点请求地址")
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.perRequestTimeoutSeconds)
            req.httpMethod = "GET"
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, http, _) = try await client.send(req, retryWithDoh: true, retryUaFallback: true)
            guard (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("站点返回 HTTP \(http.statusCode)")
            }
            return try ConfigDecoder.decodeTextDocument(data)
        }
    }

    private func performPostJson(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        timeout: TimeInterval
    ) async throws -> String {
        if let customPost = customPostFetcher {
            return try await customPost(url.absoluteString, body, headers)
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, http, _) = try await httpClient.send(req, retryWithDoh: true)
        guard (200...299).contains(http.statusCode) else {
            throw MarcoError.networkFailure("盘搜 POST 接口返回 HTTP \(http.statusCode)")
        }
        return try ConfigDecoder.decodeTextDocument(data)
    }

    private static func headers(for site: CmsSite, target: URL, credentialOrigin: URL?) -> [String: String] {
        var out: [String: String] = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15",
        ]
        let allowCreds = credentialOrigin != nil && ResilientHttpClient.isSameOrigin(target, credentialOrigin!)
        for (k, v) in site.headers {
            if !allowCreds && sensitiveHeaderNames.contains(k.lowercased()) {
                continue
            }
            out[k] = v
        }
        return out
    }

    private static func decodeOptions(_ rawExt: String) -> [String: Any] {
        let trimmed = rawExt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [:] }
        return obj
    }

    private static func isPostSearchMode(_ options: [String: Any]) -> Bool {
        let method = str(options["searchMethod"] ?? options["method"]).uppercased()
        return method == "POST" || str(options["mode"]).lowercased() == "pansou"
    }

    private static func isApiMode(site: CmsSite, options: [String: Any], base: URL) -> Bool {
        if str(options["mode"]).lowercased() == "api" || isPostSearchMode(options) { return true }
        let path = base.path.lowercased()
        if path.contains("/api") { return true }
        if path.hasSuffix(".php") && !path.hasSuffix("/index.php") { return true }
        let apiLower = site.api.lowercased()
        return apiLower.contains("panta") || apiLower.contains("yiso")
    }

    private static func stripSearchQueryParams(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let filtered = (comps.queryItems ?? []).filter { !["q", "keyword", "page"].contains($0.name.lowercased()) }
        comps.queryItems = filtered.isEmpty ? nil : filtered
        return comps.url ?? url
    }

    private static func providerGroupLabel(_ provider: String) -> String {
        switch provider {
        case "quark": return "夸克"
        case "uc": return "UC"
        case "ali": return "阿里云盘"
        case "baidu": return "百度"
        case "115": return "115"
        case "xunlei": return "迅雷"
        case "guangya": return "光鸭"
        case "tianyi": return "天翼"
        case "yidong": return "移动"
        case "pan123": return "123"
        case "pikpak": return "PikPak"
        default: return "网盘"
        }
    }

    private static func withPassword(_ urlStr: String, code: String) -> String {
        guard code.count == 4, matchesRegex(code, pattern: #"^[A-Za-z0-9]{4}$"#),
              var comps = URLComponents(string: urlStr)
        else { return urlStr }
        let existing = comps.queryItems ?? []
        if existing.contains(where: { ["pwd", "password", "passcode", "code"].contains($0.name.lowercased()) && !($0.value ?? "").isEmpty }) {
            return urlStr
        }
        var next = existing
        next.append(URLQueryItem(name: "pwd", value: code))
        comps.queryItems = next
        return comps.url?.absoluteString ?? urlStr
    }

    private static func extractNearbyCode(from text: String) -> String {
        let plain = CmsParser.cleanHtml(text)
        guard plain.count < 300 else { return "" }
        return firstMatchGroup(in: plain, pattern: #"(?:提取码|访问码|密码)\s*[:：]?\s*([A-Za-z0-9]{4})(?![A-Za-z0-9])"#, group: 1) ?? ""
    }

    private static func hasActiveSubFilter(_ filters: [String: String]) -> Bool {
        filters.values.contains {
            let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && t != "全部"
        }
    }

    private static func cleanFilterValue(_ raw: String?) -> String {
        let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty || t == "全部") ? "" : t
    }

    private static func isFourDigitYear(_ value: String) -> Bool {
        matchesRegex(value, pattern: #"^(?:19|20)\d{2}$"#)
    }

    private static func normalizeMacCmsArea(_ raw: String, longForm: Bool) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != "全部" else { return "" }
        if longForm {
            switch t {
            case "大陆", "内地": return "中国大陆"
            case "香港": return "中国香港"
            case "台湾": return "中国台湾"
            default: return t
            }
        } else {
            switch t {
            case "中国大陆": return "大陆"
            case "中国香港": return "香港"
            case "中国台湾": return "台湾"
            default: return t
            }
        }
    }

    private static func extractNumericCategoryId(_ rawId: String) -> String {
        let t = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        if t.allSatisfy(\.isNumber) { return t }
        return firstMatchGroup(in: t, pattern: #"(?:/id/|/vodtype/|/vodshow/|/type/)(\d+)"#, group: 1) ?? t
    }

    private static func resolvePath(_ path: String, base: URL) -> URL? {
        URL(string: path, relativeTo: base)?.absoluteURL
    }

    private static func appendQuery(_ base: URL, _ params: [String: String]) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var map: [String: String] = [:]
        for item in comps.queryItems ?? [] { map[item.name] = item.value ?? "" }
        for (k, v) in params { map[k] = v }
        comps.queryItems = map.keys.sorted().map { URLQueryItem(name: $0, value: map[$0]) }
        return comps.url
    }

    private static func copyVideo(
        _ original: CmsVideo,
        title: String = "",
        poster: String = "",
        description: String = "",
        lines: [CmsLine]
    ) -> CmsVideo {
        CmsVideo(
            id: original.id,
            title: title.isEmpty ? original.title : title,
            poster: poster.isEmpty ? original.poster : poster,
            remarks: original.remarks,
            year: original.year,
            area: original.area,
            actor: original.actor,
            director: original.director,
            description: description.isEmpty ? original.description : description,
            tag: original.tag,
            doubanScore: original.doubanScore,
            rtScore: original.rtScore,
            lines: lines,
            sourceWarnings: original.sourceWarnings
        )
    }

    private static func queryEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    internal static func extractLazyPosterRaw(from html: String) -> String {
        let imgTags: [String] = {
            guard let re = try? NSRegularExpression(pattern: #"<img\b([^>]*)>"#, options: [.caseInsensitive]) else {
                return []
            }
            return re.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { m in
                Range(m.range(at: 1), in: html).map { String(html[$0]) }
            }
        }()

        func attrValues(named attr: String, in scope: String) -> [String] {
            guard let re = try? NSRegularExpression(
                pattern: "(?:^|[\\s\"'/])\(attr)\\s*=\\s*[\"']([^\"']+)[\"']",
                options: [.caseInsensitive]
            ) else { return [] }
            return re.matches(in: scope, range: NSRange(scope.startIndex..., in: scope)).compactMap { m in
                guard let r = Range(m.range(at: 1), in: scope) else { return nil }
                let val = CmsParser.cleanHtml(String(scope[r])).trimmingCharacters(in: .whitespacesAndNewlines)
                return val.isEmpty ? nil : val
            }
        }

        var fallbackCandidate = ""
        let priorityAttrs = ["data-original", "data-src", "data-lazy-src", "src"]

        if !imgTags.isEmpty {
            for attr in priorityAttrs {
                for attrs in imgTags {
                    for val in attrValues(named: attr, in: attrs) {
                        if fallbackCandidate.isEmpty { fallbackCandidate = val }
                        if !CmsParser.isBrokenPosterUrl(val) {
                            return val
                        }
                    }
                }
            }
        }

        for attr in ["data-original", "data-src", "data-lazy-src"] {
            for val in attrValues(named: attr, in: html) {
                if fallbackCandidate.isEmpty { fallbackCandidate = val }
                if !CmsParser.isBrokenPosterUrl(val) {
                    return val
                }
            }
        }

        return fallbackCandidate
    }

    internal static func resolvePosterUrl(_ raw: String, base: URL) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("data:image/")
            || lower.hasPrefix("file://")
            || lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || trimmed.hasPrefix("//")
        {
            return CmsParser.cleanPosterUrl(trimmed)
        }
        let resolved: String
        if let re = try? NSRegularExpression(
            pattern: #"[@|](?:Referer|User-Agent|Cookie|Origin|Authorization)\s*="#,
            options: [.caseInsensitive]
        ),
           let match = re.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range, in: trimmed),
           range.lowerBound > trimmed.startIndex
        {
            let relPart = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let hdrSuffix = String(trimmed[range.lowerBound...])
            resolved = CmsParser.resolveUrl(base: base.absoluteString, relative: relPart) + hdrSuffix
        } else {
            resolved = CmsParser.resolveUrl(base: base.absoluteString, relative: trimmed)
        }
        return CmsParser.cleanPosterUrl(resolved)
    }

    private static func matchesRegex(_ text: String, pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func firstMatchGroup(in text: String, pattern: String, group: Int) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              group < m.numberOfRanges,
              let r = Range(m.range(at: group), in: text)
        else { return nil }
        return String(text[r])
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intOr(_ any: Any?, fallback: Int) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return fallback
    }
}
