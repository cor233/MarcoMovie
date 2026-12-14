// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Pure-Swift MacCMS v10 HTML fallback adapter for common TVBox webpage spiders
/// (`csp_Czzy`, `csp_Czspp`, `csp_Ddys`, `csp_Subaibai`, `csp_Saohuo`, `csp_Zxzj`,
/// `csp_Kuaikan`, `csp_Ikanbot`, `csp_Jianpian`, `csp_Libvio`, `csp_Nnyy`, `csp_Bdys`,
/// `csp_Bt*`, `csp_Auete`, `csp_Dygang`, `csp_Mp4us`, `csp_Freeok`, `csp_Netflix`,
/// `csp_Hdmoli`, `csp_Novipnoad`, `csp_Lowend`, `csp_Yfsp`, `csp_Olevod`, `csp_Duboku`,
/// and `*Guard` variants), as well as dynamic `JarDexAnalyzer` fallback for arbitrary
/// JAR spiders whose origin domain was statically extracted.
///
/// Strictly data-only: contains zero hardcoded third-party VOD domains. Target origins come
/// solely from user-imported `site.ext`, `overrideOrigins`, or static `JarDexAnalyzer` analysis.
public final class MacCmsHtmlFallbackSource: @unchecked Sendable {
    public static let shared = MacCmsHtmlFallbackSource()

    private static let mobileSafariUa =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static let supportedApiRegex = try! NSRegularExpression(
        pattern: #"^csp_(?:czzy|czspp|ddys|subaibai|saohuo|zxzj|kuaikan|ikanbot|jianpian|libvio|nnyy|bdys|bt|auete|dygang|mp4us|freeok|netflix|hdmoli|novipnoad|lowend|yfsp|olevod|duboku|sixv|xb6v|dy6v|6v|guanying|ainewguanying)[a-z0-9_]*(?:guard)?$"#,
        options: [.caseInsensitive]
    )

    private static let ignoredCategoryNames: Set<String> = [
        "首页", "主页", "home", "登录", "注册", "留言", "求片", "app", "下载",
        "排行", "榜单", "专题", "资讯", "新闻", "明星", "演员", "最近更新", "今日更新",
        "播放记录", "历史", "收藏", "更多", "全部",
    ]

    private let httpClient: ResilientHttpClient
    private let customTextFetcher: CspTextFetcher?
    private let customJarBytesFetcher: CspBytesFetcher?
    private let cacheLock = NSLock()
    private var activeOriginBySite: [String: String] = [:]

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
        self.customTextFetcher = textFetcher
        self.customJarBytesFetcher = jarBytesFetcher
    }

    // MARK: - Static Classifier (Cross-Worker Contract)

    public static func supports(_ site: CmsSite) -> Bool {
        let api = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !api.isEmpty else { return false }
        if JarDexAnalyzer.isPureP2POnlyApi(api) { return false }
        return CmsSite.cspVariantCandidates(api).contains { candidate in
            let range = NSRange(candidate.startIndex..., in: candidate)
            return supportedApiRegex.firstMatch(in: candidate, range: range) != nil
        }
    }

    public static func isSixVSite(_ site: CmsSite) -> Bool {
        let lowerApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowerApi.contains("sixv")
            || lowerApi.hasPrefix("csp_xb6v")
            || lowerApi.hasPrefix("csp_dy6v")
            || lowerApi == "csp_6v"
            || lowerApi == "csp_6vguard"
    }

    // MARK: - Origin Resolution (`site.ext` + `JarDexAnalyzer`)

    public static func parseConfiguredOrigins(from site: CmsSite) -> [String] {
        let ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ext.isEmpty else { return [] }
        var origins: [String] = []
        var seen = Set<String>()

        func add(_ raw: String) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let l = t.lowercased()
            guard (l.hasPrefix("http://") || l.hasPrefix("https://")),
                  !t.contains(" "),
                  !t.contains("|")
            else { return }
            let pathOnly = l.components(separatedBy: "?").first ?? l
            if pathOnly.hasSuffix(".jar") || pathOnly.hasSuffix(".js") || pathOnly.hasSuffix(".py") {
                return
            }
            if CloudShareUrlNormalizer.cloudProviderForShare(t) != nil {
                return
            }
            let val = (pathOnly.hasSuffix(".txt") || pathOnly.hasSuffix(".json")) ? t : originOf(t)
            if !val.isEmpty && seen.insert(val).inserted {
                origins.append(val)
            }
        }

        func visitJson(_ obj: Any) {
            if let s = obj as? String {
                add(s)
            } else if let arr = obj as? [Any] {
                for item in arr { visitJson(item) }
            } else if let dict = obj as? [String: Any] {
                for k in ["url", "host", "site", "siteUrl", "domain", "homeUrl", "baseUrl", "api"] {
                    if let v = dict[k] { visitJson(v) }
                }
                for arrKey in ["urls", "domains", "hosts", "sites", "siteUrls"] {
                    if let v = dict[arrKey] { visitJson(v) }
                }
            }
        }

        if ext.hasPrefix("{") || ext.hasPrefix("[") {
            if let data = ConfigDecoder.stripJsonComments(ext).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data)
            {
                visitJson(obj)
            }
        } else if ext.lowercased().contains("http://") || ext.lowercased().contains("https://") {
            for seg in ext.components(separatedBy: CharacterSet(charactersIn: " \t\r\n,;|#")) {
                add(seg)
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
                if decoded.hasPrefix("{") || decoded.hasPrefix("["),
                   let obj = try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(decoded).utf8))
                {
                    visitJson(obj)
                } else {
                    for seg in decoded.components(separatedBy: CharacterSet(charactersIn: " \t\r\n,;|#")) {
                        add(seg)
                    }
                }
            }
        }
        return origins
    }

    private func resolveOrigins(for site: CmsSite, overrideOrigins: [String] = []) async -> [String] {
        var seeds: [String] = []
        var seen = Set<String>()

        func push(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            seeds.append(trimmed)
        }

        let scopeKey = Self.siteScopeKey(site)
        cacheLock.lock()
        let bound = activeOriginBySite[scopeKey]
        cacheLock.unlock()
        if let bound = bound { push(bound) }

        for o in overrideOrigins { push(Self.originOf(o)) }
        for o in Self.parseConfiguredOrigins(from: site) { push(o) }

        if seeds.isEmpty {
            let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pluginRef.isEmpty,
               let fetched = try? await JarDexAnalyzer.fetchJarBytes(
                   reference: pluginRef,
                   headers: site.headers,
                   fetcher: makeJarBytesFetcher()
               )
            {
                let analysis = JarDexAnalyzer.analyze(
                    jarData: fetched.data,
                    api: site.api,
                    siteKey: site.sourceKey,
                    siteName: site.name
                )
                for domain in analysis.candidateDomains where CloudShareUrlNormalizer.cloudProviderForShare(domain) == nil {
                    push(domain)
                }
            }
        }

        // Expand `.txt`/`.json` domain pools
        var expanded: [String] = []
        var expSeen = Set<String>()
        for seed in seeds {
            let pathOnly = (seed.lowercased().components(separatedBy: "?").first ?? seed.lowercased())
            if pathOnly.hasSuffix(".txt") || pathOnly.hasSuffix(".json") {
                if let text = try? await fetchText(url: seed, headers: site.headers) {
                    for token in text.components(separatedBy: CharacterSet(charactersIn: " \t\r\n,;|#\"'")) {
                        let l = token.lowercased()
                        if (l.hasPrefix("http://") || l.hasPrefix("https://")),
                           CloudShareUrlNormalizer.cloudProviderForShare(token) == nil
                        {
                            let org = Self.originOf(token)
                            if !org.isEmpty && expSeen.insert(org).inserted {
                                expanded.append(org)
                            }
                        }
                    }
                }
            } else {
                let org = Self.originOf(seed)
                if !org.isEmpty && expSeen.insert(org).inserted {
                    expanded.append(org)
                }
            }
        }
        return expanded
    }

    // MARK: - Public CMS Operations

    public func fetchHome(
        site: CmsSite,
        overrideOrigins: [String] = []
    ) async throws -> SiteHomePayload {
        let origins = await resolveOrigins(for: site, overrideOrigins: overrideOrigins)
        guard !origins.isEmpty else {
            throw MarcoError.invalidFormat("未解析到有效的 HTML 源站域名")
        }

        let isSixV = Self.isSixVSite(site)
        var lastError: Error?
        for origin in origins.prefix(6) {
            do {
                let headers = Self.pageHeaders(site: site, origin: origin)
                let html = try await fetchText(url: "\(origin)/", headers: headers)
                let categories: [CmsCategory]
                let videos: [CmsVideo]
                if isSixV {
                    let parsedCats = Self.parseSixVCategories(html)
                    let parsedVids = Self.parseSixVCards(html, origin: origin)
                    categories = parsedCats.isEmpty ? Self.parseNavCategories(html) : parsedCats
                    videos = parsedVids.isEmpty ? Self.parseVideoCards(html, origin: origin) : parsedVids
                } else {
                    categories = Self.parseNavCategories(html)
                    videos = Self.parseVideoCards(html, origin: origin)
                }
                if !categories.isEmpty || !videos.isEmpty {
                    cacheLock.lock()
                    activeOriginBySite[Self.siteScopeKey(site)] = origin
                    cacheLock.unlock()
                    let defaultCats: [CmsCategory] = isSixV
                        ? Self.defaultSixVCategories
                        : [CmsCategory(id: "1", name: "电影"), CmsCategory(id: "2", name: "剧集")]
                    return SiteHomePayload(
                        categories: categories.isEmpty ? defaultCats : categories,
                        listing: CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos)
                    )
                }
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? MarcoError.networkFailure("HTML 源站首页加载失败")
    }

    public func fetchCategory(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        overrideOrigins: [String] = []
    ) async throws -> CmsListing {
        let origins = await resolveOrigins(for: site, overrideOrigins: overrideOrigins)
        guard !origins.isEmpty else {
            return CmsListing(page: max(1, page), pageCount: 1, videos: [])
        }
        let safePage = max(1, page)
        let tid = categoryId.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSixV = Self.isSixVSite(site)

        let area = Self.queryEncode(Self.cleanFilter(filters["area"]))
        let by = Self.queryEncode(Self.cleanFilter(filters["by"] ?? filters["sort"]))
        let genre = Self.queryEncode(Self.cleanFilter(filters["class"]))
        let lang = Self.queryEncode(Self.cleanFilter(filters["lang"]))
        let letter = Self.queryEncode(Self.cleanFilter(filters["letter"]))
        let year = Self.queryEncode(Self.cleanFilter(filters["year"]))

        for origin in origins.prefix(6) {
            let headers = Self.pageHeaders(site: site, origin: origin)
            var candidateUrls: [String] = []
            if tid.lowercased().hasPrefix("http://") || tid.lowercased().hasPrefix("https://") {
                candidateUrls.append(tid)
            } else if isSixV {
                let cleanPath = tid.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if cleanPath.isEmpty {
                    candidateUrls.append(safePage == 1 ? "\(origin)/" : "\(origin)/index_\(safePage).html")
                } else if safePage == 1 {
                    candidateUrls.append("\(origin)/\(cleanPath)/")
                    candidateUrls.append("\(origin)/\(cleanPath)/index.html")
                } else {
                    candidateUrls.append("\(origin)/\(cleanPath)/index_\(safePage).html")
                }
            } else if tid.hasPrefix("/") {
                candidateUrls.append("\(origin)\(tid)")
            } else {
                let showSlot = "\(tid)-\(area)-\(by)-\(genre)-\(lang)-\(letter)---\(safePage)---\(year)"
                candidateUrls.append("\(origin)/vodshow/\(showSlot).html")
                if safePage == 1 && area.isEmpty && genre.isEmpty && year.isEmpty {
                    candidateUrls.append("\(origin)/vodtype/\(tid).html")
                }
                candidateUrls.append("\(origin)/vodtype/\(tid)-\(safePage).html")
                candidateUrls.append("\(origin)/show/\(showSlot).html")
                candidateUrls.append("\(origin)/list/\(tid)-\(safePage).html")
            }

            for url in candidateUrls {
                guard let html = try? await fetchText(url: url, headers: headers) else { continue }
                let videos: [CmsVideo]
                if isSixV {
                    let sixV = Self.parseSixVCards(html, origin: origin)
                    videos = sixV.isEmpty ? Self.parseVideoCards(html, origin: origin) : sixV
                } else {
                    videos = Self.parseVideoCards(html, origin: origin)
                }
                if !videos.isEmpty {
                    cacheLock.lock()
                    activeOriginBySite[Self.siteScopeKey(site)] = origin
                    cacheLock.unlock()
                    return CmsListing(
                        page: safePage,
                        pageCount: safePage + 1,
                        videos: videos,
                        sourceFiltered: !area.isEmpty || !genre.isEmpty || !year.isEmpty || !by.isEmpty
                    )
                }
            }
        }
        return CmsListing(page: safePage, pageCount: 1, videos: [])
    }

    public func search(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        overrideOrigins: [String] = []
    ) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let origins = await resolveOrigins(for: site, overrideOrigins: overrideOrigins)
        guard !origins.isEmpty else { return [] }

        let safePage = max(1, page)
        let encoded = Self.queryEncode(trimmed)
        let isSixV = Self.isSixVSite(site)

        for origin in origins.prefix(6) {
            let headers = Self.pageHeaders(site: site, origin: origin)

            if isSixV {
                let searchEndpoint = "\(origin)/e/search/index.php"
                let formBody = "show=title&tempid=1&tbname=article&keyboard=\(encoded)&Submit=%E6%90%9C%E7%B4%A2"
                if let html = try? await fetchPostFormText(url: searchEndpoint, formBody: formBody, headers: headers) {
                    let sixV = Self.parseSixVCards(html, origin: origin)
                    let videos = sixV.isEmpty ? Self.parseVideoCards(html, origin: origin) : sixV
                    if !videos.isEmpty {
                        cacheLock.lock()
                        activeOriginBySite[Self.siteScopeKey(site)] = origin
                        cacheLock.unlock()
                        return videos
                    }
                }
                continue
            }

            // 1. MacCMS v10 AJAX JSON suggest endpoint (fast & structured)
            if safePage == 1 {
                let suggestUrl = "\(origin)/index.php/ajax/suggest?mid=1&wd=\(encoded)"
                if let body = try? await fetchText(url: suggestUrl, headers: headers) {
                    let suggestVideos = Self.parseAjaxSuggestJson(body, origin: origin)
                    if !suggestVideos.isEmpty {
                        cacheLock.lock()
                        activeOriginBySite[Self.siteScopeKey(site)] = origin
                        cacheLock.unlock()
                        return suggestVideos
                    }
                }
            }

            // 2. Standard MacCMS HTML search routes
            let searchUrls = [
                "\(origin)/vodsearch/-------------.html?wd=\(encoded)&page=\(safePage)",
                "\(origin)/vodsearch/\(encoded)----------\(safePage)---.html",
                "\(origin)/index.php/vod/search/page/\(safePage)/wd/\(encoded).html",
                "\(origin)/search.php?searchword=\(encoded)&page=\(safePage)",
            ]
            for url in searchUrls {
                guard let html = try? await fetchText(url: url, headers: headers) else { continue }
                let videos = Self.parseVideoCards(html, origin: origin)
                if !videos.isEmpty {
                    cacheLock.lock()
                    activeOriginBySite[Self.siteScopeKey(site)] = origin
                    cacheLock.unlock()
                    return videos
                }
            }
        }
        return []
    }

    public func fetchDetail(
        site: CmsSite,
        video fallback: CmsVideo,
        overrideOrigins: [String] = []
    ) async throws -> CmsVideo {
        let origins = await resolveOrigins(for: site, overrideOrigins: overrideOrigins)
        let rawId = fallback.id.trimmingCharacters(in: .whitespacesAndNewlines)

        // Build ordered candidate detail URLs across active & backup origins for automatic round-robin failover
        var candidateUrls: [String] = []
        var seenUrls = Set<String>()
        func addUrl(_ candidate: String) {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") else { return }
            if seenUrls.insert(trimmed).inserted {
                candidateUrls.append(trimmed)
            }
        }

        if rawId.lowercased().hasPrefix("http://") || rawId.lowercased().hasPrefix("https://") {
            addUrl(rawId)
            if let comps = URLComponents(string: rawId) {
                let suffixPath = comps.path + (comps.query.map { "?\($0)" } ?? "")
                for origin in origins.prefix(6) {
                    addUrl("\(origin)\(suffixPath)")
                }
            }
        } else if rawId.hasPrefix("/") {
            for origin in origins.prefix(6) {
                addUrl("\(origin)\(rawId)")
            }
        } else {
            for origin in origins.prefix(6) {
                addUrl("\(origin)/voddetail/\(rawId).html")
            }
        }

        guard !candidateUrls.isEmpty else {
            return fallback
        }

        var lastError: Error?
        var bestFallbackDetail: CmsVideo?
        for detailUrl in candidateUrls {
            let origin = Self.originOf(detailUrl)
            let headers = Self.pageHeaders(site: site, origin: origin)
            do {
                let html = try await fetchText(url: detailUrl, headers: headers)
                let parsed = Self.parseDetailHtml(html, origin: origin, fallback: fallback, headers: headers)
                if !parsed.lines.isEmpty {
                    cacheLock.lock()
                    activeOriginBySite[Self.siteScopeKey(site)] = origin
                    cacheLock.unlock()
                    return parsed
                }
                if bestFallbackDetail == nil {
                    bestFallbackDetail = parsed
                }
            } catch {
                lastError = error
                continue
            }
        }
        if let detail = bestFallbackDetail {
            return detail
        }
        throw lastError ?? MarcoError.networkFailure("HTML 详情页加载失败")
    }

    /// Resolves `mmhtml://play?url=...` (or a MacCMS play webpage URL) by parsing
    /// `player_aaaa` (`encrypt == 0|1|2`) or direct `.m3u8`/`.mp4` stream URLs.
    /// Falls back to returning the play webpage URL for downstream Web Sniffer resolution.
    public func resolvePlayUrl(
        site: CmsSite,
        episodeUrl: String
    ) async throws -> (url: String, headers: [String: String])? {
        let raw = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        let pageUrl: String
        if raw.lowercased().hasPrefix("mmhtml://play?"),
           let comps = URLComponents(string: raw),
           let target = comps.queryItems?.first(where: { $0.name == "url" })?.value,
           !target.isEmpty
        {
            pageUrl = target
        } else {
            pageUrl = raw
        }

        guard pageUrl.lowercased().hasPrefix("http://") || pageUrl.lowercased().hasPrefix("https://") else {
            return nil
        }

        let origin = Self.originOf(pageUrl)
        let headers = Self.pageHeaders(site: site, origin: origin)

        if Self.isDirectStreamUrl(pageUrl) {
            return (pageUrl, headers)
        }

        let html = try await fetchText(url: pageUrl, headers: headers)
        if let decoded = Self.extractPlayerAaaaUrl(from: html, origin: origin) {
            return (decoded, headers)
        }
        if let direct = Self.extractDirectMediaUrl(from: html) {
            return (direct, headers)
        }
        // Return the play webpage URL so downstream Web Sniffer can capture media requests
        return (pageUrl, headers)
    }

    // MARK: - MacCMS v10 HTML & `player_aaaa` Static Parsers

    public static func parseNavCategories(_ html: String) -> [CmsCategory] {
        guard let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*["']([^"']*(?:/vodtype/|/vodshow/|/type/|/show/|/list/|/vtype/)[^"']*)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }

        var cats: [CmsCategory] = []
        var seenId = Set<String>()
        var seenName = Set<String>()

        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let rHref = Range(m.range(at: 1), in: html),
                  let rText = Range(m.range(at: 2), in: html)
            else { continue }
            let href = String(html[rHref]).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = CmsParser.cleanHtml(String(html[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 && name.count <= 12 else { continue }
            if ignoredCategoryNames.contains(name.lowercased()) { continue }
            guard let cid = extractCategoryId(from: href), !cid.isEmpty else { continue }
            guard seenId.insert(cid).inserted && seenName.insert(name).inserted else { continue }
            cats.append(CmsCategory(id: cid, name: name))
            if cats.count >= 16 { break }
        }
        return cats
    }

    public static func parseVideoCards(_ html: String, origin: String) -> [CmsVideo] {
        guard let anchorRe = try? NSRegularExpression(
            pattern: #"<a\b([^>]*href\s*=\s*["']([^"']*(?:/voddetail/|/detail/|/movie/|/v/|/video/|/vod/detail/id/)[^"']+)["'][^>]*)>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }

        var videos: [CmsVideo] = []
        var seen = Set<String>()

        for m in anchorRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let rAttrs = Range(m.range(at: 1), in: html),
                  let rHref = Range(m.range(at: 2), in: html),
                  let rInner = Range(m.range(at: 3), in: html)
            else { continue }

            let attrs = String(html[rAttrs])
            let href = String(html[rHref]).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = String(html[rInner])
            let fullUrl = CmsParser.resolveUrl(base: origin, relative: href)
            guard !fullUrl.isEmpty else { continue }

            var title = extractAttr("title", from: attrs)
            if title.isEmpty { title = extractAttr("alt", from: inner) }
            if title.isEmpty { title = CmsParser.cleanHtml(inner).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !title.isEmpty, title.count <= 80 else { continue }
            if title == "详情" || title == "播放" || title == "立即播放" || title == "查看详情" { continue }

            var rawPic = extractImageSrc(from: attrs)
            if rawPic.isEmpty { rawPic = extractImageSrc(from: inner) }
            if rawPic.isEmpty {
                // Inspect surrounding container snippet (up to 400 chars before/after) for lazy poster
                let matchStart = m.range.location
                let ns = html as NSString
                let start = max(0, matchStart - 220)
                let end = min(ns.length, matchStart + m.range.length + 280)
                let window = ns.substring(with: NSRange(location: start, length: end - start))
                rawPic = extractImageSrc(from: window)
            }
            let poster = rawPic.isEmpty ? "" : CmsParser.cleanPosterUrl(CmsParser.resolveUrl(base: origin, relative: rawPic))
            let remarks = extractCardRemarks(from: inner)

            if seen.insert(fullUrl).inserted {
                videos.append(CmsVideo(id: fullUrl, title: title, poster: poster, remarks: remarks))
            } else if !poster.isEmpty, let existingIdx = videos.firstIndex(where: { $0.id == fullUrl && $0.poster.isEmpty }) {
                let existing = videos[existingIdx]
                videos[existingIdx] = CmsVideo(
                    id: existing.id,
                    title: existing.title,
                    poster: poster,
                    remarks: existing.remarks.isEmpty ? remarks : existing.remarks
                )
            }
            if videos.count >= 60 { break }
        }
        return videos
    }

    public static func parseDetailHtml(
        _ html: String,
        origin: String,
        fallback: CmsVideo,
        headers: [String: String] = [:]
    ) -> CmsVideo {
        let title: String = {
            if let h1 = firstGroup(in: html, pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#) {
                let clean = CmsParser.cleanHtml(h1).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
            return fallback.title
        }()

        let desc: String = {
            let patterns = [
                #"<(?:div|p|span)\b[^>]*class\s*=\s*["'][^"']*(?:vod[_-]?content|video-info-content|detail-content|sketch|desc|intro|jianjie)[^"']*["'][^>]*>([\s\S]*?)</(?:div|p|span)>"#,
                #"剧情简介\s*[:：]?\s*</[^>]+>\s*([\s\S]{10,800}?)</"#,
            ]
            for pat in patterns {
                if let raw = firstGroup(in: html, pattern: pat) {
                    let clean = CmsParser.cleanHtml(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.count >= 6 { return clean }
                }
            }
            return fallback.description
        }()

        // 1. Parse tab headers
        var tabNames: [String] = []
        let tabPatterns = [
            #"<(?:div|li|a|span)\b[^>]*class\s*=\s*["'][^"']*(?:module-tab-item|play-tab|playlist-tab|tab-item)[^"']*["'][^>]*>([\s\S]*?)</(?:div|li|a|span)>"#,
            #"<h[234]\b[^>]*class\s*=\s*["'][^"']*(?:title|playlist)[^"']*["'][^>]*>([\s\S]*?)</h[234]>"#,
        ]
        for pat in tabPatterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { continue }
            var found: [String] = []
            for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let label = CmsParser.cleanHtml(String(html[r])).trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty && label.count <= 24 {
                    found.append(label)
                }
            }
            if !found.isEmpty {
                tabNames = found
                break
            }
        }

        // 2. Parse playlist blocks (`module-play-list`, `stui-content__playlist`, `myui-content__list`, etc.)
        var lines: [CmsLine] = []
        let blockPattern = #"<(?:div|ul)\b[^>]*class\s*=\s*["'][^"']*(?:module-play-list-content|module-play-list|stui-content__playlist|myui-content__list|playlist|play-list|fed-play-item)[^"']*["'][^>]*>([\s\S]*?)</(?:div|ul)>"#
        if let blockRe = try? NSRegularExpression(pattern: blockPattern, options: [.caseInsensitive]) {
            let blocks = blockRe.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for (idx, m) in blocks.enumerated() {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let eps = parsePlayAnchors(in: String(html[r]), origin: origin, headers: headers)
                if !eps.isEmpty {
                    let name = idx < tabNames.count ? tabNames[idx] : "线路 \(lines.count + 1)"
                    lines.append(CmsLine(name: name, episodes: eps))
                }
            }
        }

        // 3. Whole-page `/vodplay/` or `/play/` anchor sweep fallback (grouped by sid in `/vodplay/{id}-{sid}-{nid}.html`)
        if lines.isEmpty {
            let allEps = parsePlayAnchors(in: html, origin: origin, headers: headers)
            if !allEps.isEmpty {
                var bySid: [String: [CmsEpisode]] = [:]
                var sidOrder: [String] = []
                for ep in allEps {
                    let sid = extractPlaySid(from: ep.url) ?? "1"
                    if bySid[sid] == nil { sidOrder.append(sid) }
                    bySid[sid, default: []].append(ep)
                }
                for (idx, sid) in sidOrder.enumerated() {
                    if let eps = bySid[sid], !eps.isEmpty {
                        let name = idx < tabNames.count ? tabNames[idx] : "线路 \(lines.count + 1)"
                        lines.append(CmsLine(name: name, episodes: eps))
                    }
                }
            }
        }

        // 4. Also detect embedded cloud share links on the detail page
        let shares = NetdiskSearchSource.extractCloudShares(from: html, defaultTitle: title)
        if !shares.isEmpty {
            var byDrive: [String: [CmsEpisode]] = [:]
            var driveOrder: [String] = []
            for sh in shares {
                if byDrive[sh.provider] == nil { driveOrder.append(sh.provider) }
                byDrive[sh.provider, default: []].append(
                    CmsEpisode(name: title.isEmpty ? "网盘资源" : title, url: "mmshare://\(sh.normalizedUrl)")
                )
            }
            for drive in driveOrder {
                if let eps = byDrive[drive], !eps.isEmpty {
                    lines.append(
                        CmsLine(name: "网盘 · \(NetdiskSearchSource.displayDriveName(for: drive))", episodes: eps)
                    )
                }
            }
        }

        // 5. Extract magnet:? and ed2k:// links (e.g. 6V / BT / Dygang / Mp4us detail pages)
        let magnetEps = parseDirectSchemeLinks(in: html, schemePrefix: "magnet:?", defaultLabel: "磁力资源")
        if !magnetEps.isEmpty {
            lines.append(CmsLine(name: "磁力链接", episodes: magnetEps))
        }
        let ed2kEps = parseDirectSchemeLinks(in: html, schemePrefix: "ed2k://", defaultLabel: "电驴资源")
        if !ed2kEps.isEmpty {
            lines.append(CmsLine(name: "电驴链接", episodes: ed2kEps))
        }

        return CmsVideo(
            id: fallback.id,
            title: title,
            poster: fallback.poster,
            remarks: fallback.remarks,
            year: fallback.year,
            area: fallback.area,
            actor: fallback.actor,
            director: fallback.director,
            description: desc,
            tag: fallback.tag,
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    /// Parses MacCMS `var player_aaaa = { ... }` / `player_data` / `cms_player`, decoding
    /// `encrypt == 1` (URL percent-decode) and `encrypt == 2` (Base64 + URL percent-decode).
    public static func extractPlayerAaaaUrl(from html: String, origin: String = "") -> String? {
        let patterns = [
            #"(?:var\s+)?player_(?:aaaa|data)\s*=\s*(\{[\s\S]*?\})\s*(?:;|</script>)"#,
            #"(?:var\s+)?cms_player\s*=\s*(\{[\s\S]*?\})\s*(?:;|</script>)"#,
        ]
        for pat in patterns {
            guard let jsonStr = firstGroup(in: html, pattern: pat),
                  let data = jsonStr.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]
            else { continue }

            var rawUrl = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !rawUrl.isEmpty else { continue }

            let encrypt: Int = {
                if let n = obj["encrypt"] as? NSNumber { return n.intValue }
                if let s = obj["encrypt"] as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
                return 0
            }()

            if encrypt == 1 {
                rawUrl = rawUrl.removingPercentEncoding ?? rawUrl
            } else if encrypt == 2 {
                var b64 = rawUrl.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                while b64.count % 4 != 0 { b64.append("=") }
                if let decodedData = Data(base64Encoded: b64),
                   let decodedStr = String(data: decodedData, encoding: .utf8)
                {
                    rawUrl = decodedStr.removingPercentEncoding ?? decodedStr
                }
            }

            rawUrl = rawUrl.replacingOccurrences(of: "\\/", with: "/")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if rawUrl.hasPrefix("//") {
                rawUrl = "https:\(rawUrl)"
            } else if rawUrl.hasPrefix("/") && !origin.isEmpty {
                rawUrl = CmsParser.resolveUrl(base: origin, relative: rawUrl)
            }
            if rawUrl.lowercased().hasPrefix("http://") || rawUrl.lowercased().hasPrefix("https://") {
                return rawUrl
            }
        }
        return nil
    }

    public static func extractDirectMediaUrl(from html: String) -> String? {
        let patterns = [
            #"https?://[^\s"'<>\\]+\.m3u8(?:\?[^\s"'<>\\]*)?"#,
            #"https?://[^\s"'<>\\]+\.mp4(?:\?[^\s"'<>\\]*)?"#,
            #"<(?:video|source)\b[^>]*src\s*=\s*["'](https?://[^"']+)["']"#,
        ]
        for pat in patterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html))
            else { continue }
            let grp = m.numberOfRanges > 1 ? 1 : 0
            if let r = Range(m.range(at: grp), in: html) {
                let candidate = String(html[r]).replacingOccurrences(of: "\\/", with: "/")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.lowercased().hasPrefix("http") {
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: - Private Parsing Helpers

    private static func parseAjaxSuggestJson(_ raw: String, origin: String) -> [CmsVideo] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = obj["list"] as? [[String: Any]]
        else { return [] }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for item in list {
            let vid: String = {
                if let s = item["id"] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let n = item["id"] as? NSNumber { return n.stringValue }
                return ""
            }()
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !vid.isEmpty, !name.isEmpty else { continue }
            let detailUrl = "\(origin)/voddetail/\(vid).html"
            guard seen.insert(detailUrl).inserted else { continue }
            let rawPic = (item["pic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let pic = rawPic.isEmpty ? "" : CmsParser.cleanPosterUrl(CmsParser.resolveUrl(base: origin, relative: rawPic))
            out.append(CmsVideo(id: detailUrl, title: name, poster: pic))
        }
        return out
    }

    private static func parsePlayAnchors(
        in html: String,
        origin: String,
        headers: [String: String]
    ) -> [CmsEpisode] {
        guard let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }

        var eps: [CmsEpisode] = []
        var seen = Set<String>()
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let rHref = Range(m.range(at: 1), in: html),
                  let rText = Range(m.range(at: 2), in: html)
            else { continue }
            let rawHref = String(html[rHref]).trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = rawHref.lowercased()
            guard !rawHref.isEmpty,
                  !lower.hasPrefix("javascript:"),
                  rawHref != "#",
                  lower.contains("/vodplay/")
                      || lower.contains("/play/")
                      || lower.contains("/vod/play/")
                      || lower.contains(".m3u8")
                      || lower.contains(".mp4")
            else { continue }
            let resolved = CmsParser.resolveUrl(base: origin, relative: rawHref)
            guard !resolved.isEmpty, seen.insert(resolved).inserted else { continue }
            let epTitle = CmsParser.cleanHtml(String(html[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
            let finalUrl: String
            if isDirectStreamUrl(resolved) {
                finalUrl = resolved
            } else {
                var comps = URLComponents()
                comps.scheme = "mmhtml"
                comps.host = "play"
                comps.queryItems = [URLQueryItem(name: "url", value: resolved)]
                finalUrl = comps.url?.absoluteString ?? resolved
            }
            eps.append(
                CmsEpisode(
                    name: epTitle.isEmpty ? "第\(eps.count + 1)集" : epTitle,
                    url: finalUrl,
                    headers: headers
                )
            )
        }
        return eps
    }

    private static func extractPlaySid(from epUrl: String) -> String? {
        let target: String
        if epUrl.lowercased().hasPrefix("mmhtml://play?"),
           let comps = URLComponents(string: epUrl),
           let v = comps.queryItems?.first(where: { $0.name == "url" })?.value
        {
            target = v
        } else {
            target = epUrl
        }
        return firstGroup(in: target, pattern: #"/(?:vodplay|play)/\d+-(\d+)-\d+"#)
    }

    private static func extractCategoryId(from href: String) -> String? {
        let patterns = [
            #"/(?:vodtype|type|list|vtype)/(\d+)"#,
            #"/(?:vodshow|show)/(\d+)(?:-[^./]*)?\.html"#,
            #"(?:type_id|tid|id)=(\d+)"#,
        ]
        for pat in patterns {
            if let id = firstGroup(in: href, pattern: pat), !id.isEmpty {
                return id
            }
        }
        return nil
    }

    private static func extractAttr(_ name: String, from fragment: String) -> String {
        guard let re = try? NSRegularExpression(
            pattern: #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*["']([^"']+)["']"#,
            options: [.caseInsensitive]
        ),
              let m = re.firstMatch(in: fragment, range: NSRange(fragment.startIndex..., in: fragment)),
              let r = Range(m.range(at: 1), in: fragment)
        else { return "" }
        return CmsParser.cleanHtml(String(fragment[r])).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractImageSrc(from fragment: String) -> String {
        for attr in ["data-original", "data-src", "data-lazy-src", "src"] {
            let val = extractAttr(attr, from: fragment)
            if !val.isEmpty && !CmsParser.isBrokenPosterUrl(val) {
                return val
            }
        }
        if let bg = firstGroup(in: fragment, pattern: #"url\(['"]?([^'")\s]+)['"]?\)"#),
           !bg.isEmpty,
           !CmsParser.isBrokenPosterUrl(bg)
        {
            return bg
        }
        return ""
    }

    private static func extractCardRemarks(from inner: String) -> String {
        let patterns = [
            #"<(?:span|div|em|i)\b[^>]*class\s*=\s*["'][^"']*(?:note|remarks|tag|status|item-note|pic-text)[^"']*["'][^>]*>([\s\S]*?)</(?:span|div|em|i)>"#,
        ]
        for pat in patterns {
            if let raw = firstGroup(in: inner, pattern: pat) {
                let clean = CmsParser.cleanHtml(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty && clean.count <= 24 { return clean }
            }
        }
        return ""
    }

    private static func firstGroup(in text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text)
        else { return nil }
        return String(text[r])
    }

    // MARK: - 6V HTML & Magnet/ED2K Parsers

    private static let defaultSixVCategories: [CmsCategory] = [
        CmsCategory(id: "xijupian", name: "喜剧片"),
        CmsCategory(id: "dongzuopian", name: "动作片"),
        CmsCategory(id: "aiqingpian", name: "爱情片"),
        CmsCategory(id: "kehuanpian", name: "科幻片"),
        CmsCategory(id: "kongbupian", name: "恐怖片"),
        CmsCategory(id: "juqingpian", name: "剧情片"),
        CmsCategory(id: "zhanzhengpian", name: "战争片"),
        CmsCategory(id: "jilupian", name: "纪录片"),
        CmsCategory(id: "donghuapian", name: "动画片"),
        CmsCategory(id: "dianshiju/guoju", name: "国剧"),
        CmsCategory(id: "dianshiju/rihanju", name: "日韩剧"),
        CmsCategory(id: "dianshiju/oumeiju", name: "欧美剧"),
        CmsCategory(id: "ZongYi", name: "综艺"),
    ]

    public static func parseSixVCategories(_ html: String) -> [CmsCategory] {
        guard let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }

        let knownSlugTokens = [
            "xijupian", "dongzuopian", "aiqingpian", "kehuanpian", "kongbupian",
            "juqingpian", "zhanzhengpian", "jilupian", "donghuapian", "dianshiju",
            "guoju", "rihanju", "oumeiju", "zongyi", "dy", "tv", "3d", "4k", "guoyu",
        ]

        var cats: [CmsCategory] = []
        var seenId = Set<String>()
        var seenName = Set<String>()

        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let rHref = Range(m.range(at: 1), in: html),
                  let rText = Range(m.range(at: 2), in: html)
            else { continue }
            let rawHref = String(html[rHref]).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = CmsParser.cleanHtml(String(html[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 && name.count <= 10 else { continue }
            if ignoredCategoryNames.contains(name.lowercased()) { continue }

            let pathOnly: String = {
                if rawHref.lowercased().hasPrefix("http://") || rawHref.lowercased().hasPrefix("https://") {
                    return URLComponents(string: rawHref)?.path ?? ""
                }
                return rawHref.components(separatedBy: "?").first ?? rawHref
            }()
            guard pathOnly.hasPrefix("/"),
                  pathOnly.hasSuffix("/"),
                  !pathOnly.contains(".html"),
                  !pathOnly.contains("/e/")
            else { continue }

            let cleanSlug = pathOnly.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleanSlug.isEmpty, cleanSlug.count <= 40 else { continue }
            let lowerSlug = cleanSlug.lowercased()
            let matchesSlug = knownSlugTokens.contains { lowerSlug.contains($0) }
                || name.hasSuffix("片") || name.hasSuffix("剧") || name.contains("动漫") || name.contains("综艺")
            guard matchesSlug else { continue }

            if seenId.insert(lowerSlug).inserted && seenName.insert(name).inserted {
                cats.append(CmsCategory(id: cleanSlug, name: name))
                if cats.count >= 16 { break }
            }
        }
        return cats
    }

    public static func parseSixVCards(_ html: String, origin: String) -> [CmsVideo] {
        var videos: [CmsVideo] = []
        var seen = Set<String>()

        func appendCandidate(href: String, title rawTitle: String, fragment: String) {
            let cleanHref = href.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerHref = cleanHref.lowercased()
            guard !cleanHref.isEmpty,
                  lowerHref.contains(".html"),
                  !lowerHref.contains("/index"),
                  !lowerHref.contains("/e/search"),
                  !lowerHref.hasPrefix("javascript:")
            else { return }
            let fullUrl = CmsParser.resolveUrl(base: origin, relative: cleanHref)
            guard !fullUrl.isEmpty else { return }

            let title = CmsParser.cleanHtml(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 2 && title.count <= 96 else { return }
            if ["详情", "播放", "立即播放", "查看详情", "下一页", "上一页", "尾页", "首页"].contains(title) {
                return
            }

            let rawPic = extractImageSrc(from: fragment)
            let poster = rawPic.isEmpty ? "" : CmsParser.cleanPosterUrl(CmsParser.resolveUrl(base: origin, relative: rawPic))
            let remarks = extractCardRemarks(from: fragment)

            if seen.insert(fullUrl).inserted {
                videos.append(CmsVideo(id: fullUrl, title: title, poster: poster, remarks: remarks))
            } else if !poster.isEmpty, let existingIdx = videos.firstIndex(where: { $0.id == fullUrl && $0.poster.isEmpty }) {
                let existing = videos[existingIdx]
                videos[existingIdx] = CmsVideo(
                    id: existing.id,
                    title: existing.title,
                    poster: poster,
                    remarks: existing.remarks.isEmpty ? remarks : existing.remarks
                )
            }
        }

        // 1. Parse structured 6V card blocks (`.post_hover`, `<article>`, `<li>`)
        let blockPatterns = [
            #"<div\b[^>]*class\s*=\s*["'][^"']*post_hover[^"']*["'][^>]*>([\s\S]*?)</div>\s*</div>"#,
            #"<article\b[^>]*>([\s\S]*?)</article>"#,
            #"<li\b[^>]*>([\s\S]*?)</li>"#,
        ]
        let linkRe = try? NSRegularExpression(
            pattern: #"<a\b([^>]*href\s*=\s*["']([^"']+\.html)["'][^>]*)>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        )

        if let linkRe = linkRe {
            for pat in blockPatterns {
                guard let blockRe = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { continue }
                for bm in blockRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                    guard let rBlock = Range(bm.range(at: 1), in: html) else { continue }
                    let block = String(html[rBlock])
                    guard block.count <= 4096 else { continue }
                    guard let lm = linkRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                          let rAttrs = Range(lm.range(at: 1), in: block),
                          let rHref = Range(lm.range(at: 2), in: block),
                          let rInner = Range(lm.range(at: 3), in: block)
                    else { continue }
                    let attrs = String(block[rAttrs])
                    let href = String(block[rHref])
                    let inner = String(block[rInner])
                    var title = extractAttr("title", from: attrs)
                    if title.isEmpty { title = extractAttr("alt", from: block) }
                    if title.isEmpty, let h = firstGroup(in: block, pattern: #"<h[234]\b[^>]*>([\s\S]*?)</h[234]>"#) {
                        title = CmsParser.cleanHtml(h).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if title.isEmpty { title = CmsParser.cleanHtml(inner).trimmingCharacters(in: .whitespacesAndNewlines) }
                    appendCandidate(href: href, title: title, fragment: block)
                    if videos.count >= 60 { break }
                }
                if !videos.isEmpty { break }
            }
        }

        // 2. Fallback sweep for `/<category>/<digits>.html` anchors
        if videos.isEmpty,
           let directRe = try? NSRegularExpression(
               pattern: #"<a\b([^>]*href\s*=\s*["']([^"']*/[a-zA-Z0-9_-]+(?:/[a-zA-Z0-9_-]+)?/\d+\.html)["'][^>]*)>([\s\S]*?)</a>"#,
               options: [.caseInsensitive]
           )
        {
            for m in directRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rAttrs = Range(m.range(at: 1), in: html),
                      let rHref = Range(m.range(at: 2), in: html),
                      let rInner = Range(m.range(at: 3), in: html)
                else { continue }
                let attrs = String(html[rAttrs])
                let href = String(html[rHref])
                let inner = String(html[rInner])
                var title = extractAttr("title", from: attrs)
                if title.isEmpty { title = extractAttr("alt", from: inner) }
                if title.isEmpty { title = CmsParser.cleanHtml(inner).trimmingCharacters(in: .whitespacesAndNewlines) }
                appendCandidate(href: href, title: title, fragment: attrs + inner)
                if videos.count >= 60 { break }
            }
        }

        return videos
    }

    private static func parseDirectSchemeLinks(
        in html: String,
        schemePrefix: String,
        defaultLabel: String
    ) -> [CmsEpisode] {
        let escaped = NSRegularExpression.escapedPattern(for: schemePrefix)
        var eps: [CmsEpisode] = []
        var seen = Set<String>()

        // Prefer anchor tags so we capture human-readable file/episode titles
        if let anchorRe = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*["']("# + escaped + #"[^"'\s<>]+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) {
            for m in anchorRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rUrl = Range(m.range(at: 1), in: html),
                      let rText = Range(m.range(at: 2), in: html)
                else { continue }
                let rawUrl = String(html[rUrl])
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawUrl.isEmpty, seen.insert(rawUrl).inserted else { continue }
                let label = CmsParser.cleanHtml(String(html[rText])).trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (label.isEmpty || label.lowercased().hasPrefix(schemePrefix))
                    ? "\(defaultLabel) \(eps.count + 1)"
                    : String(label.prefix(64))
                eps.append(CmsEpisode(name: title, url: rawUrl))
                if eps.count >= 100 { break }
            }
        }

        // Sweep bare magnet/ed2k text occurrences
        if eps.isEmpty,
           let bareRe = try? NSRegularExpression(
               pattern: #"("# + escaped + #"[^\s"'<>\\]+)"#,
               options: [.caseInsensitive]
           )
        {
            for m in bareRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rUrl = Range(m.range(at: 1), in: html) else { continue }
                let rawUrl = String(html[rUrl])
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawUrl.isEmpty, seen.insert(rawUrl).inserted else { continue }
                eps.append(CmsEpisode(name: "\(defaultLabel) \(eps.count + 1)", url: rawUrl))
                if eps.count >= 100 { break }
            }
        }
        return eps
    }

    // MARK: - HTTP Transport (strictly via `session.marcoData`)

    private func fetchPostFormText(
        url urlString: String,
        formBody: String,
        headers: [String: String]
    ) async throws -> String {
        if let customTextFetcher = customTextFetcher {
            let sep = urlString.contains("?") ? "&" : "?"
            return try await customTextFetcher("\(urlString)\(sep)\(formBody)", headers)
        }
        guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的网页请求地址：\(urlString)")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = Data(formBody.utf8)
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.mobileSafariUa, forHTTPHeaderField: "User-Agent")
        }
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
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

    private func fetchText(url urlString: String, headers: [String: String]) async throws -> String {
        if let customTextFetcher = customTextFetcher {
            return try await customTextFetcher(urlString, headers)
        }
        guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的网页请求地址：\(urlString)")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.mobileSafariUa, forHTTPHeaderField: "User-Agent")
        }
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

    private func makeJarBytesFetcher() -> CspBytesFetcher {
        return { [weak self] urlStr, headers in
            guard let self = self else { throw MarcoError.cancelled }
            if let custom = self.customJarBytesFetcher {
                return try await custom(urlStr, headers)
            }
            guard let parsed = URL(string: CmsParser.normalizeUrl(urlStr)),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else {
                throw MarcoError.invalidFormat("无效的插件地址：\(urlStr)")
            }
            var request = URLRequest(url: parsed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            request.httpMethod = "GET"
            for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
            let (data, http, _) = try await self.httpClient.send(
                request,
                retryUaFallback: true
            )
            if !(200...299).contains(http.statusCode) {
                throw MarcoError.networkFailure("HTTP \(http.statusCode)")
            }
            return data
        }
    }

    private static func pageHeaders(site: CmsSite, origin: String) -> [String: String] {
        var headers = site.headers
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = site.ua.isEmpty ? mobileSafariUa : site.ua
        }
        if headers["Referer"] == nil && !origin.isEmpty {
            headers["Referer"] = origin.hasSuffix("/") ? origin : "\(origin)/"
        }
        return headers
    }

    private static func siteScopeKey(_ site: CmsSite) -> String {
        "\(site.subscriptionId)|\(site.sourceKey)|\(site.api)|\(site.ext)|\(site.pluginReference)"
    }

    private static func originOf(_ urlStr: String) -> String {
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

    private static func isDirectStreamUrl(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        let pathOnly = (lower.components(separatedBy: "#").first ?? lower)
            .components(separatedBy: "?").first ?? lower
        let exts = [".m3u8", ".m3u", ".mp4", ".flv", ".mkv", ".ts", ".webm", ".mpd", ".mov", ".avi"]
        return exts.contains { pathOnly.hasSuffix($0) }
    }

    private static func cleanFilter(_ raw: String?) -> String {
        let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty || t == "全部") ? "" : t
    }

    private static func queryEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
