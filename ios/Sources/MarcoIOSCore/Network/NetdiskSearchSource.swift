// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Pure-Swift native adapter for TVBox pan-search / cloud-drive aggregator spiders
/// (`csp_PanSou`, `csp_PanSearch`, `csp_YiSo`, `csp_UpYun`, `csp_QkPanso`, `csp_Funletu`,
/// `csp_TgYunPan`, `csp_TgSearch`, `csp_Dovx`, `csp_Gitcafe`, `csp_AliPanSou`,
/// `csp_QuarkPanso`, `csp_Pan666`, `csp_MSearch`, `csp_YunPanSou`, `csp_Sobaipan`,
/// `csp_Aili`, and `*Guard` variants).
///
/// Strictly data-only: contains zero hardcoded third-party search domains. Endpoints are
/// resolved exclusively from user-imported `site.ext` or static `JarDexAnalyzer` analysis of
/// `site.pluginReference`. Share links across all 11 supported cloud drives (Quark, UC, Ali,
/// Baidu, 115, Xunlei, Guangya, Tianyi, Yidong, 123Pan, PikPak) are normalized via
/// `CloudShareUrlNormalizer` and emitted as `mmshare://` episodes.
public final class NetdiskSearchSource: @unchecked Sendable {
    public typealias RequestFetcher = @Sendable (
        _ url: String,
        _ method: String,
        _ body: Data?,
        _ headers: [String: String]
    ) async throws -> String

    public static let shared = NetdiskSearchSource()

    public static let defaultCategories: [CmsCategory] = [
        CmsCategory(id: "all", name: "全部网盘"),
        CmsCategory(id: "quark", name: "夸克网盘"),
        CmsCategory(id: "uc", name: "UC网盘"),
        CmsCategory(id: "ali", name: "阿里云盘"),
        CmsCategory(id: "baidu", name: "百度网盘"),
        CmsCategory(id: "115", name: "115网盘"),
        CmsCategory(id: "xunlei", name: "迅雷云盘"),
        CmsCategory(id: "guangya", name: "光鸭云盘"),
        CmsCategory(id: "tianyi", name: "天翼云盘"),
        CmsCategory(id: "yidong", name: "中国移动云盘"),
        CmsCategory(id: "pan123", name: "123云盘"),
        CmsCategory(id: "pikpak", name: "PikPak"),
    ]

    private static let mobileSafariUa =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static let supportedApiRegex = try! NSRegularExpression(
        pattern: #"^csp_(?:pansou|pansearch|yiso|upyun|qkpanso|funletu|tgyunpan|tgsearch|dovx|gitcafe|alipansou|quarkpanso|pan666|msearch|yunpansou|sobaipan|aili|aipan1me|wexaiyueyue|soaipansoo)[a-z0-9_]*(?:guard)?$"#,
        options: [.caseInsensitive]
    )

    private static let httpUrlRegex = try! NSRegularExpression(
        pattern: #"https?://[^\s"'<>\\)\]]+"#,
        options: [.caseInsensitive]
    )

    private static let pwdRegex = try! NSRegularExpression(
        pattern: #"(?:提取码|访问码|密码|pwd)\s*[:：=]?\s*([A-Za-z0-9]{4})(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )

    private let httpClient: ResilientHttpClient
    private let customRequestFetcher: RequestFetcher?
    private let customJarBytesFetcher: CspBytesFetcher?
    private let cacheLock = NSLock()
    private var endpointCache: [String: [String]] = [:]

    public init(
        session: URLSession? = nil,
        requestFetcher: RequestFetcher? = nil,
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
        self.customRequestFetcher = requestFetcher
        self.customJarBytesFetcher = jarBytesFetcher
    }

    // MARK: - Static Classifier (Cross-Worker Contract)

    public static func supports(_ site: CmsSite) -> Bool {
        let candidates = CmsSite.cspVariantCandidates(site.api)
        guard !candidates.isEmpty else { return false }
        return candidates.contains { candidate in
            let range = NSRange(candidate.startIndex..., in: candidate)
            return supportedApiRegex.firstMatch(in: candidate, range: range) != nil
        }
    }

    // MARK: - Endpoint Resolution (`site.ext` + `JarDexAnalyzer`)

    public static func parseConfiguredEndpoints(from site: CmsSite) -> [String] {
        let ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ext.isEmpty else { return [] }
        var urls: [String] = []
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
            if CloudShareUrlNormalizer.extendedCloudProviderForShare(t) != nil {
                return
            }
            if seen.insert(t).inserted {
                urls.append(t)
            }
        }

        func visitJson(_ obj: Any) {
            if let s = obj as? String {
                add(s)
            } else if let arr = obj as? [Any] {
                for item in arr { visitJson(item) }
            } else if let dict = obj as? [String: Any] {
                for k in ["url", "api", "host", "site", "domain", "server", "searchUrl", "baseUrl"] {
                    if let v = dict[k] { visitJson(v) }
                }
                for arrKey in ["urls", "domains", "hosts", "apis", "servers", "list"] {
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
        return urls
    }

    private func resolveEndpoints(for site: CmsSite, overrideEndpoints: [String] = []) async -> [String] {
        if !overrideEndpoints.isEmpty { return overrideEndpoints }

        let key = "\(site.subscriptionId)|\(site.sourceKey)|\(site.api)|\(site.ext)|\(site.pluginReference)"
        cacheLock.lock()
        let cached = endpointCache[key]
        cacheLock.unlock()
        if let cached = cached, !cached.isEmpty { return cached }

        var candidates = Self.parseConfiguredEndpoints(from: site)

        if candidates.isEmpty {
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
                var seen = Set<String>()
                let searchUrls = analysis.allExtractedUrls.filter { u in
                    let l = u.lowercased()
                    return (l.contains("search") || l.contains("pansou") || l.contains("api"))
                        && CloudShareUrlNormalizer.extendedCloudProviderForShare(u) == nil
                }
                for u in searchUrls + analysis.candidateDomains {
                    if CloudShareUrlNormalizer.extendedCloudProviderForShare(u) == nil && seen.insert(u).inserted {
                        candidates.append(u)
                    }
                }
            }
        }

        // Expand `.txt` / `.json` domain pools if needed
        var resolved: [String] = []
        var seen = Set<String>()
        for ep in candidates {
            let pathOnly = (ep.lowercased().components(separatedBy: "?").first ?? ep.lowercased())
            if pathOnly.hasSuffix(".txt") || pathOnly.hasSuffix(".json") {
                if let body = try? await performRequest(url: ep, method: "GET", body: nil, headers: site.headers) {
                    for line in body.components(separatedBy: CharacterSet(charactersIn: "\r\n,;")) {
                        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        let l = t.lowercased()
                        if (l.hasPrefix("http://") || l.hasPrefix("https://")),
                           CloudShareUrlNormalizer.extendedCloudProviderForShare(t) == nil,
                           seen.insert(t).inserted
                        {
                            resolved.append(t)
                        }
                    }
                }
            } else if seen.insert(ep).inserted {
                resolved.append(ep)
            }
        }

        if !resolved.isEmpty {
            cacheLock.lock()
            if endpointCache.count >= 64, let oldest = endpointCache.keys.first {
                endpointCache.removeValue(forKey: oldest)
            }
            endpointCache[key] = resolved
            cacheLock.unlock()
        }
        return resolved
    }

    // MARK: - Public CMS Operations

    public func fetchHome(
        site: CmsSite,
        overrideEndpoints: [String] = []
    ) async throws -> SiteHomePayload {
        let endpoints = await resolveEndpoints(for: site, overrideEndpoints: overrideEndpoints)
        var videos: [CmsVideo] = []
        if let first = endpoints.first {
            let origin = Self.originOf(first)
            if let body = try? await performRequest(
                url: first.contains("{") ? origin : first,
                method: "GET",
                body: nil,
                headers: Self.requestHeaders(site: site, referer: origin)
            ) {
                videos = Self.parseSearchResponse(body, origin: origin, fallbackTitle: site.name)
            }
        }
        return SiteHomePayload(
            categories: Self.defaultCategories,
            listing: CmsListing(page: 1, pageCount: 1, videos: videos)
        )
    }

    public func fetchCategory(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        overrideEndpoints: [String] = []
    ) async throws -> CmsListing {
        let payload = try await fetchHome(site: site, overrideEndpoints: overrideEndpoints)
        let lowerCat = categoryId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerCat.isEmpty || lowerCat == "all" {
            return CmsListing(page: max(1, page), pageCount: 1, videos: payload.listing.videos)
        }
        let filtered = payload.listing.videos.filter { video in
            video.lines.contains { $0.netdiskDriveKey == lowerCat }
        }
        return CmsListing(page: max(1, page), pageCount: 1, videos: filtered)
    }

    public func search(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        overrideEndpoints: [String] = []
    ) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let endpoints = await resolveEndpoints(for: site, overrideEndpoints: overrideEndpoints)
        guard !endpoints.isEmpty else { return [] }

        let safePage = max(1, page)
        let encodedKw = Self.queryEncode(trimmed)

        for endpoint in endpoints.prefix(3) {
            let origin = Self.originOf(endpoint)
            let headers = Self.requestHeaders(site: site, referer: origin)

            // 1. Explicit template URL containing placeholder (`{wd}`, `{keyword}`, `{q}`, `{pg}`)
            if endpoint.contains("{wd}") || endpoint.contains("{keyword}") || endpoint.contains("{q}") || endpoint.contains("**") {
                let target = endpoint
                    .replacingOccurrences(of: "{wd}", with: encodedKw)
                    .replacingOccurrences(of: "{keyword}", with: encodedKw)
                    .replacingOccurrences(of: "{q}", with: encodedKw)
                    .replacingOccurrences(of: "**", with: encodedKw)
                    .replacingOccurrences(of: "{pg}", with: "\(safePage)")
                if let body = try? await performRequest(url: target, method: "GET", body: nil, headers: headers) {
                    let results = Self.parseSearchResponse(body, origin: origin, fallbackTitle: trimmed)
                    if !results.isEmpty { return results }
                }
                continue
            }

            // 2. Endpoint already has query or concrete search path
            let lowerEp = endpoint.lowercased()
            if lowerEp.contains("/api/search") || lowerEp.contains("/search") {
                let getUrl = endpoint.contains("?")
                    ? "\(endpoint)&kw=\(encodedKw)&page=\(safePage)"
                    : "\(endpoint)?kw=\(encodedKw)&q=\(encodedKw)&page=\(safePage)"
                if let body = try? await performRequest(url: getUrl, method: "GET", body: nil, headers: headers) {
                    let results = Self.parseSearchResponse(body, origin: origin, fallbackTitle: trimmed)
                    if !results.isEmpty { return results }
                }
                var postHeaders = headers
                postHeaders["Content-Type"] = "application/json; charset=utf-8"
                let jsonBody = try? JSONSerialization.data(withJSONObject: ["kw": trimmed, "page": safePage])
                if let body = try? await performRequest(url: endpoint, method: "POST", body: jsonBody, headers: postHeaders) {
                    let results = Self.parseSearchResponse(body, origin: origin, fallbackTitle: trimmed)
                    if !results.isEmpty { return results }
                }
                continue
            }

            // 3. Probe standard PanSou / PanSearch routes against origin
            let probeGetUrls = [
                "\(origin)/api/search?kw=\(encodedKw)&page=\(safePage)",
                "\(origin)/v1/search?q=\(encodedKw)&page=\(safePage)",
                "\(origin)/search?q=\(encodedKw)&page=\(safePage)",
                "\(origin)/s?k=\(encodedKw)&page=\(safePage)",
            ]
            for url in probeGetUrls {
                if let body = try? await performRequest(url: url, method: "GET", body: nil, headers: headers) {
                    let results = Self.parseSearchResponse(body, origin: origin, fallbackTitle: trimmed)
                    if !results.isEmpty { return results }
                }
            }

            // 4. POST /api/search JSON fallback (PanSou v2+)
            var postHeaders = headers
            postHeaders["Content-Type"] = "application/json; charset=utf-8"
            let jsonBody = try? JSONSerialization.data(withJSONObject: ["kw": trimmed, "page": safePage])
            if let body = try? await performRequest(
                url: "\(origin)/api/search",
                method: "POST",
                body: jsonBody,
                headers: postHeaders
            ) {
                let results = Self.parseSearchResponse(body, origin: origin, fallbackTitle: trimmed)
                if !results.isEmpty { return results }
            }
        }
        return []
    }

    public func fetchDetail(
        site: CmsSite,
        video fallback: CmsVideo
    ) async throws -> CmsVideo {
        if !fallback.lines.isEmpty {
            return fallback
        }
        let id = fallback.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return fallback }

        // Direct cloud share link stored in `video.id`
        if let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(id),
           let normalized = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(id),
           !normalized.isEmpty
        {
            let lineName = Self.displayDriveName(for: provider)
            let ep = CmsEpisode(
                name: fallback.title.isEmpty ? "网盘资源" : fallback.title,
                url: "mmshare://\(normalized)"
            )
            return Self.copyVideo(fallback, lines: [CmsLine(name: lineName, episodes: [ep])])
        }

        // Detail webpage URL on search aggregator -> scrape all cloud share links
        if id.lowercased().hasPrefix("http://") || id.lowercased().hasPrefix("https://") {
            let origin = Self.originOf(id)
            let body = try await performRequest(
                url: id,
                method: "GET",
                body: nil,
                headers: Self.requestHeaders(site: site, referer: origin)
            )
            let shares = Self.extractCloudShares(from: body, defaultTitle: fallback.title)
            let lines = Self.groupSharesIntoLines(shares)
            if !lines.isEmpty {
                return Self.copyVideo(fallback, lines: lines)
            }
        }
        return fallback
    }

    // MARK: - Response Parsing & Multi-Drive Share Normalization

    public struct ExtractedShare: Hashable, Sendable {
        public let provider: String
        public let normalizedUrl: String
        public let title: String
        public let remarks: String
    }

    public static func parseSearchResponse(
        _ rawBody: String,
        origin: String,
        fallbackTitle: String
    ) -> [CmsVideo] {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let jsonVideos = parseJsonSearchResponse(trimmed, fallbackTitle: fallbackTitle)
            if !jsonVideos.isEmpty { return jsonVideos }
        }
        return parseHtmlSearchResponse(trimmed, origin: origin, fallbackTitle: fallbackTitle)
    }

    private static func parseJsonSearchResponse(_ trimmed: String, fallbackTitle: String) -> [CmsVideo] {
        guard let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
              let decoded = try? JSONSerialization.jsonObject(with: data)
        else { return [] }

        var rawEntries: [(title: String, shareUrl: String, pwd: String, remarks: String, poster: String, providerHint: String)] = []

        func ingestDict(_ dict: [String: Any], providerHint: String = "") {
            let title = CmsParser.cleanHtml(
                str(dict["note"] ?? dict["title"] ?? dict["name"] ?? dict["vod_name"] ?? dict["file_name"])
            )
            let pwd = str(dict["password"] ?? dict["pwd"] ?? dict["code"] ?? dict["extract_code"])
            let remarks = str(dict["datetime"] ?? dict["time"] ?? dict["size"] ?? dict["vod_remarks"] ?? dict["remarks"])
            let poster = CmsParser.cleanPosterUrl(str(dict["pic"] ?? dict["vod_pic"] ?? dict["poster"] ?? dict["img"]))

            let directUrl = str(dict["url"] ?? dict["link"] ?? dict["share_url"] ?? dict["shareUrl"])
            if !directUrl.isEmpty, CloudShareUrlNormalizer.extendedCloudProviderForShare(directUrl) != nil {
                rawEntries.append((title.isEmpty ? fallbackTitle : title, directUrl, pwd, remarks, poster, providerHint))
                return
            }

            // Scan text blobs (e.g. `content`, `vod_play_url`, `links`) for embedded cloud share URLs
            for field in ["content", "vod_play_url", "description", "text"] {
                let blob = str(dict[field])
                if !blob.isEmpty {
                    for sh in extractCloudShares(from: blob, defaultTitle: title.isEmpty ? fallbackTitle : title) {
                        rawEntries.append((sh.title, sh.normalizedUrl, pwd, remarks, poster, sh.provider))
                    }
                }
            }
            if let links = dict["links"] as? [[String: Any]] {
                for l in links {
                    let lUrl = str(l["url"] ?? l["link"])
                    let lPwd = str(l["password"] ?? l["pwd"])
                    if !lUrl.isEmpty, CloudShareUrlNormalizer.extendedCloudProviderForShare(lUrl) != nil {
                        rawEntries.append((title.isEmpty ? fallbackTitle : title, lUrl, lPwd.isEmpty ? pwd : lPwd, remarks, poster, providerHint))
                    }
                }
            }
        }

        if let root = decoded as? [String: Any] {
            let dataObj = (root["data"] as? [String: Any]) ?? root
            // PanSou `data.merged_by_type` format: { "quark": [...], "uc": [...], "aliyun": [...], "baidu": [...], "115": [...] }
            if let merged = dataObj["merged_by_type"] as? [String: Any] {
                for (driveKey, val) in merged {
                    if let arr = val as? [[String: Any]] {
                        for item in arr {
                            ingestDict(item, providerHint: driveKey)
                        }
                    }
                }
            }
            for arrKey in ["list", "results", "items", "records", "rows", "data"] {
                if let arr = dataObj[arrKey] as? [[String: Any]] {
                    for item in arr {
                        ingestDict(item)
                    }
                }
            }
        } else if let arr = decoded as? [[String: Any]] {
            for item in arr {
                ingestDict(item)
            }
        }

        return buildVideosFromEntries(rawEntries)
    }

    private static func parseHtmlSearchResponse(
        _ html: String,
        origin: String,
        fallbackTitle: String
    ) -> [CmsVideo] {
        var videos: [CmsVideo] = []
        var seen = Set<String>()

        // 1. Direct cloud share links embedded in HTML
        let shares = extractCloudShares(from: html, defaultTitle: fallbackTitle)
        if !shares.isEmpty {
            let grouped = groupSharesIntoLines(shares)
            if !grouped.isEmpty {
                let firstUrl = shares[0].normalizedUrl
                videos.append(
                    CmsVideo(
                        id: firstUrl,
                        title: fallbackTitle.isEmpty ? "网盘搜索结果" : fallbackTitle,
                        remarks: "共 \(shares.count) 条网盘资源",
                        lines: grouped
                    )
                )
                seen.insert(firstUrl)
            }
        }

        // 2. Detail page links on search result cards
        if let anchorRe = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) {
            for m in anchorRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r1 = Range(m.range(at: 1), in: html),
                      let r2 = Range(m.range(at: 2), in: html)
                else { continue }
                let href = String(html[r1]).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = CmsParser.cleanHtml(String(html[r2])).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !href.isEmpty, label.count >= 2 else { continue }
                let lower = href.lowercased()
                guard lower.contains("/detail")
                    || lower.contains("/voddetail")
                    || lower.contains("/resource")
                    || lower.contains("/pan/")
                    || lower.contains("/s/")
                else { continue }
                let resolved = CmsParser.resolveUrl(base: origin, relative: href)
                guard !resolved.isEmpty, seen.insert(resolved).inserted else { continue }
                videos.append(CmsVideo(id: resolved, title: label, remarks: "网盘资源"))
                if videos.count >= 40 { break }
            }
        }
        return videos
    }

    public static func extractCloudShares(from text: String, defaultTitle: String = "") -> [ExtractedShare] {
        var out: [ExtractedShare] = []
        var seen = Set<String>()
        let matches = httpUrlRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for m in matches {
            guard let r = Range(m.range, in: text) else { continue }
            var candidate = String(text[r])
            // Trim trailing punctuation commonly attached in prose/JSON
            while let last = candidate.last, ",.;:!?\"')]}".contains(last) {
                candidate.removeLast()
            }
            guard let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(candidate),
                  var normalized = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(candidate),
                  !normalized.isEmpty
            else { continue }
            if !normalized.lowercased().contains("pwd=") {
                let tailEnd = text.index(r.upperBound, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = String(text[r.upperBound..<tailEnd])
                if let pm = pwdRegex.firstMatch(in: snippet, range: NSRange(snippet.startIndex..., in: snippet)),
                   let pr = Range(pm.range(at: 1), in: snippet)
                {
                    let pwd = String(snippet[pr])
                    let sep = normalized.contains("?") ? "&" : "?"
                    normalized = "\(normalized)\(sep)pwd=\(pwd)"
                }
            }
            guard seen.insert(normalized).inserted else { continue }
            out.append(
                ExtractedShare(
                    provider: provider,
                    normalizedUrl: normalized,
                    title: defaultTitle.isEmpty ? displayDriveName(for: provider) : defaultTitle,
                    remarks: displayDriveName(for: provider)
                )
            )
        }
        return out
    }

    private static func buildVideosFromEntries(
        _ entries: [(title: String, shareUrl: String, pwd: String, remarks: String, poster: String, providerHint: String)]
    ) -> [CmsVideo] {
        var videos: [CmsVideo] = []
        var seenUrls = Set<String>()

        for entry in entries {
            guard let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(entry.shareUrl),
                  var normalized = try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(entry.shareUrl),
                  !normalized.isEmpty
            else { continue }
            if !entry.pwd.isEmpty && !normalized.lowercased().contains("pwd=") {
                let sep = normalized.contains("?") ? "&" : "?"
                normalized = "\(normalized)\(sep)pwd=\(queryEncode(entry.pwd))"
            }
            guard seenUrls.insert(normalized).inserted else { continue }
            let driveName = displayDriveName(for: provider)
            let ep = CmsEpisode(
                name: entry.title.isEmpty ? driveName : entry.title,
                url: "mmshare://\(normalized)"
            )
            let line = CmsLine(name: driveName, episodes: [ep])
            videos.append(
                CmsVideo(
                    id: normalized,
                    title: entry.title.isEmpty ? driveName : entry.title,
                    poster: entry.poster,
                    remarks: entry.remarks.isEmpty ? driveName : "\(driveName) · \(entry.remarks)",
                    lines: [line]
                )
            )
            if videos.count >= 60 { break }
        }
        return videos
    }

    private static func groupSharesIntoLines(_ shares: [ExtractedShare]) -> [CmsLine] {
        let driveOrder = NetdiskProvider.defaultOrder.map(\.rawValue)
        var byDrive: [String: [CmsEpisode]] = [:]
        var seen = Set<String>()
        for sh in shares {
            guard seen.insert(sh.normalizedUrl).inserted else { continue }
            let ep = CmsEpisode(
                name: sh.title.isEmpty ? "网盘资源 \((byDrive[sh.provider]?.count ?? 0) + 1)" : sh.title,
                url: "mmshare://\(sh.normalizedUrl)"
            )
            byDrive[sh.provider, default: []].append(ep)
        }
        var lines: [CmsLine] = []
        for drive in driveOrder {
            if let eps = byDrive[drive], !eps.isEmpty {
                lines.append(CmsLine(name: displayDriveName(for: drive), episodes: eps))
            }
        }
        for (drive, eps) in byDrive where !driveOrder.contains(drive) && !eps.isEmpty {
            lines.append(CmsLine(name: displayDriveName(for: drive), episodes: eps))
        }
        return lines
    }

    public static func displayDriveName(for provider: String) -> String {
        switch provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "quark": return "夸克网盘"
        case "uc": return "UC网盘"
        case "ali", "aliyun", "alipan": return "阿里云盘"
        case "baidu": return "百度网盘"
        case "115": return "115网盘"
        case "xunlei", "xl", "thunder": return "迅雷云盘"
        case "guangya", "gy": return "光鸭云盘"
        case "tianyi", "ty", "189", "cloud189": return "天翼云盘"
        case "yidong", "yd", "139", "caiyun": return "中国移动云盘"
        case "pan123", "123", "123pan": return "123云盘"
        case "pikpak", "mypikpak": return "PikPak"
        default: return NetdiskProvider.fromKey(provider)?.displayName ?? "网盘资源"
        }
    }

    // MARK: - HTTP Transport (strictly via `session.marcoData`)

    private func performRequest(
        url urlString: String,
        method: String,
        body: Data?,
        headers: [String: String]
    ) async throws -> String {
        if let customRequestFetcher = customRequestFetcher {
            return try await customRequestFetcher(urlString, method, body, headers)
        }
        guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的网盘搜索地址：\(urlString)")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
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

    private static func requestHeaders(site: CmsSite, referer: String) -> [String: String] {
        var headers = site.headers
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = site.ua.isEmpty ? mobileSafariUa : site.ua
        }
        if headers["Referer"] == nil && !referer.isEmpty {
            headers["Referer"] = referer.hasSuffix("/") ? referer : "\(referer)/"
        }
        return headers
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

    private static func copyVideo(_ v: CmsVideo, lines: [CmsLine]) -> CmsVideo {
        CmsVideo(
            id: v.id,
            title: v.title,
            poster: v.poster,
            remarks: v.remarks,
            year: v.year,
            area: v.area,
            actor: v.actor,
            director: v.director,
            description: v.description,
            tag: v.tag,
            doubanScore: v.doubanScore,
            rtScore: v.rtScore,
            lines: lines,
            sourceWarnings: v.sourceWarnings
        )
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func queryEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
