// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

public struct SiteHomePayload: Sendable {
    public var categories: [CmsCategory]
    public var listing: CmsListing

    public init(categories: [CmsCategory], listing: CmsListing) {
        self.categories = categories
        self.listing = listing
    }
}

public struct SiteSearchBatch: Identifiable, Hashable, Sendable {
    public var id: String { site.key }
    public var site: CmsSite
    public var videos: [CmsVideo]

    public init(site: CmsSite, videos: [CmsVideo]) {
        self.site = site
        self.videos = videos
    }
}

/// Async HTTP CMS client supporting JSON (`type == 1`), XML (`type == 0`), inline `m3u_vod://`,
/// Type-3 QuickJS spiders (`JsSourceHost`), multi-depot warehouses, concurrent multi-site search,
/// and header-proxied playback resolution.
public final class CmsClient: @unchecked Sendable {
    public static let defaultSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
    public static let fallbackOkHttpUserAgent = "okhttp/4.12.0"

    private enum ScriptHostBackend {
        case spider(JsSourceHost)
        case drpy(DrpySourceHost)
        case gateway(GatewaySourceHost)

        var isGateway: Bool {
            if case .gateway = self { return true }
            return false
        }

        func homeContent(filter: Bool = true) async throws -> SiteHomePayload {
            switch self {
            case .spider(let h): return try await h.homeContent(filter: filter)
            case .drpy(let h): return try await h.homeContent(filter: filter)
            case .gateway(let h): return try await h.home()
            }
        }

        func categoryContent(tid: String, page: Int = 1) async throws -> CmsListing {
            switch self {
            case .spider(let h): return try await h.categoryContent(tid: tid, page: page)
            case .drpy(let h): return try await h.categoryContent(tid: tid, page: page)
            case .gateway(let h): return try await h.invokeListing("category", params: ["tid": tid, "pg": page])
            }
        }

        func detailContent(ids: [String]) async throws -> CmsVideo? {
            switch self {
            case .spider(let h): return try await h.detailContent(ids: ids)
            case .drpy(let h): return try await h.detailContent(ids: ids)
            case .gateway(let h):
                guard let id = ids.first else { return nil }
                let listing = try await h.invokeListing("detail", params: ["id": id])
                return listing.videos.first { $0.id == id }
            }
        }

        func searchContent(keyword: String, quick: Bool = false, page: Int = 1) async throws -> [CmsVideo] {
            switch self {
            case .spider(let h): return try await h.searchContent(keyword: keyword, quick: quick, page: page)
            case .drpy(let h): return try await h.searchContent(keyword: keyword, quick: quick, page: page)
            case .gateway(let h): return try await h.invokeListing("search", params: ["wd": keyword, "pg": page]).videos
            }
        }

        func playerContent(flag: String, id: String, vipFlags: [String] = []) async throws -> JsResolvedPlayStream {
            switch self {
            case .spider(let h): return try await h.playerContent(flag: flag, id: id, vipFlags: vipFlags)
            case .drpy(let h): return try await h.playerContent(flag: flag, id: id, vipFlags: vipFlags)
            case .gateway(let h): return try await h.player(flag: flag, id: id)
            }
        }
    }

    public let mediaLibrary: MediaLibraryClient
    public let spiderGateway: SpiderGatewayClient
    private let session: URLSession
    private let netdiskResolver: NetdiskShareResolver
    private let jsHostCacheLock = NSLock()
    private var scriptHosts: [CmsSite: ScriptHostBackend] = [:]
    private var cachedSites: [CmsSite] = []
    private var jarCache: [String: Data] = [:]

    public init(
        timeoutSeconds: TimeInterval = 15,
        netdiskResolver: NetdiskShareResolver? = nil,
        session: URLSession? = nil,
        spiderGateway: SpiderGatewayClient = SpiderGatewayClient(),
        mediaLibrary: MediaLibraryClient? = nil
    ) {
        let builtSession: URLSession = session ?? {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeoutSeconds
            config.timeoutIntervalForResource = timeoutSeconds * 2
            config.httpShouldSetCookies = false
            return URLSession(configuration: config)
        }()
        self.mediaLibrary = mediaLibrary ?? MediaLibraryClient(session: builtSession)
        self.spiderGateway = spiderGateway
        self.session = builtSession
        self.netdiskResolver = netdiskResolver ?? NetdiskShareResolver(session: builtSession)
    }

    public func fetchRawBytes(
        url rawUrl: String,
        headers: [String: String] = [:],
        timeout: TimeInterval = 15
    ) async throws -> Data {
        let normalized = CmsParser.normalizeUrl(rawUrl)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的 HTTP(S) 地址：\(rawUrl)")
        }

        let hasExplicitUA = headers.keys.contains { $0.lowercased() == "user-agent" }
        do {
            return try await performGet(
                url: url,
                headers: headers,
                defaultUA: Self.defaultSafariUserAgent,
                timeout: timeout
            )
        } catch {
            if !hasExplicitUA && !Task.isCancelled {
                return try await performGet(
                    url: url,
                    headers: headers,
                    defaultUA: Self.fallbackOkHttpUserAgent,
                    timeout: timeout
                )
            }
            throw error
        }
    }

    private func performGet(
        url: URL,
        headers: [String: String],
        defaultUA: String,
        timeout: TimeInterval
    ) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"
        var hasUA = false
        for (k, v) in headers {
            if k.lowercased() == "user-agent" { hasUA = true }
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !hasUA {
            req.setValue(defaultUA, forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("HTTP \(http.statusCode)")
        }
        return data
    }

    // MARK: - Subscription & Multi-Depot Loading

    public func fetchConfig(from urlString: String, defaultName: String = "") async throws -> (rawText: String, config: CmsConfig) {
        let cleanUrl = CmsParser.extractAndNormalizeUrl(urlString)
        let bytes = try await fetchRawBytes(url: cleanUrl, timeout: 18)
        let unpacked = try ConfigDecoder.decodeConfigDocument(bytes)
        let parsed = try CmsParser.parseConfig(unpacked, origin: cleanUrl, defaultName: defaultName)
        return (unpacked, parsed)
    }

    public func fetchDepotConfig(_ depot: CmsDepot) async throws -> (rawText: String, config: CmsConfig) {
        try await fetchConfig(from: depot.url, defaultName: depot.name)
    }

    public func fetchLiveGroups(for source: LiveSource) async throws -> [LiveGroup] {
        if !source.inlineContent.isEmpty {
            return try CmsParser.parseLivePlaylist(source.inlineContent, origin: source.origin, headers: source.headers)
        }
        if let plugin = source.plugin {
            let backend = try await resolveScriptHost(for: plugin)
            guard case .spider(let host) = backend else {
                throw MarcoError.unsupportedSite("该插件没有可用的直播目录接口")
            }
            let raw = try await host.liveContent(url: source.url)
            let groups = try CmsParser.parseLivePlaylist(raw, origin: plugin.isHttpApi ? plugin.api : source.origin,
                                                         headers: source.headers)
            guard !groups.isEmpty else { throw MarcoError.invalidFormat("直播插件未返回频道") }
            return groups
        }
        if source.url.lowercased().hasPrefix("data:"),
           let b64Range = source.url.range(of: "base64,")
        {
            let b64 = String(source.url[b64Range.upperBound...])
            if let data = Data(base64Encoded: b64) {
                let text = try ConfigDecoder.decodeTextDocument(data)
                return try CmsParser.parseLivePlaylist(text, origin: source.origin, headers: source.headers)
            }
        }
        let bytes = try await fetchRawBytes(url: source.url, headers: source.headers, timeout: 15)
        let text = try ConfigDecoder.decodeTextDocument(bytes)
        return try CmsParser.parseLivePlaylist(text, origin: source.url, headers: source.headers)
    }

    // MARK: - Home, Category, Detail & Concurrent Multi-Site Search

    public func fetchHome(site: CmsSite) async throws -> SiteHomePayload {
        guard site.supported else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        if site.isLocalMediaLibrary { return try await mediaLibrary.home(site) }
        if site.isHttpT4 {
            let raw = try await T4Client(session: session).request(site, [("filter", "true")])
            let categories = CmsParser.parseCategories(raw)
            var listing = try CmsParser.parseListing(raw, preserveSourceFlags: true)
            if listing.videos.isEmpty, let category = categories.first {
                listing = try await fetchCategory(site: site, categoryId: category.id)
            }
            return SiteHomePayload(categories: categories, listing: listing)
        }
        if site.isM3uVodApi {
            let (cats, listing) = try CmsParser.parseM3uVodHome(site.ext, origin: site.api)
            return SiteHomePayload(categories: cats, listing: listing)
        }
        if site.hasQuickJsAdapter || site.usesAndroidGateway {
            let host = try await resolveScriptHost(for: site)
            return try await host.homeContent(filter: true)
        }

        // Standard CMS: try ac=videolist first for rich posters, and fetch categories via ac=list if needed
        let homeUrl = appendQuery(site.api, params: [("ac", "videolist"), ("pg", "1")])
        let homeData = try await fetchRawBytes(url: homeUrl, headers: site.headers)
        let homeText = try ConfigDecoder.decodeTextDocument(homeData)
        var categories = CmsParser.parseCategories(homeText)
        let listing = try CmsParser.parseListing(homeText)

        if categories.isEmpty {
            let listUrl = appendQuery(site.api, params: [("ac", "list")])
            if let listData = try? await fetchRawBytes(url: listUrl, headers: site.headers),
               let listText = try? ConfigDecoder.decodeTextDocument(listData)
            {
                categories = CmsParser.parseCategories(listText)
            }
        }
        return SiteHomePayload(categories: categories, listing: listing)
    }

    public func fetchCategory(site: CmsSite, categoryId: String, page: Int = 1) async throws -> CmsListing {
        guard site.supported else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        if site.isLocalMediaLibrary { return try await mediaLibrary.list(site, parent: categoryId, page: page) }
        if site.isHttpT4 {
            let raw = try await T4Client(session: session).request(site, [
                ("ac", "detail"), ("t", categoryId), ("pg", String(max(1, page))),
                ("ext", Data("{}".utf8).base64EncodedString())
            ])
            return try CmsParser.parseListing(raw, preserveSourceFlags: true)
        }
        if site.isM3uVodApi {
            let (_, all) = try CmsParser.parseM3uVodHome(site.ext, origin: site.api)
            if categoryId.isEmpty { return all }
            let filtered = all.videos.filter { $0.tag == categoryId || $0.remarks == categoryId }
            return CmsListing(page: 1, pageCount: 1, videos: filtered)
        }
        if site.hasQuickJsAdapter || site.usesAndroidGateway {
            let host = try await resolveScriptHost(for: site)
            return try await host.categoryContent(tid: categoryId, page: page)
        }

        var params: [(String, String)] = [("ac", "videolist"), ("pg", "\(max(1, page))")]
        if !categoryId.isEmpty {
            params.append(("t", categoryId))
        }
        let url = appendQuery(site.api, params: params)
        let bytes = try await fetchRawBytes(url: url, headers: site.headers)
        let text = try ConfigDecoder.decodeTextDocument(bytes)
        return try CmsParser.parseListing(text)
    }

    public func fetchDetail(site: CmsSite, video: CmsVideo) async throws -> CmsVideo {
        guard site.supported else {
            throw MarcoError.unsupportedSite(site.unsupportedReason)
        }
        if site.isLocalMediaLibrary { return try await mediaLibrary.detail(site, item: video.id) }
        if site.isHttpT4 {
            let raw = try await T4Client(session: session).request(site, [("ac", "detail"), ("ids", video.id)])
            let listing = try CmsParser.parseListing(raw, preserveSourceFlags: true)
            guard let detail = listing.videos.first(where: { $0.id == video.id }) else {
                throw MarcoError.unsupportedSite("T4 片源未返回所选影片")
            }
            return mergeVideoDetail(summary: video, detail: detail)
        }
        if site.isM3uVodApi {
            if !video.lines.isEmpty {
                return video
            }
            let (_, listing) = try CmsParser.parseM3uVodHome(site.ext, origin: site.api)
            if let matched = listing.videos.first(where: { $0.id == video.id }) {
                return mergeVideoDetail(summary: video, detail: matched)
            }
            throw MarcoError.unsupportedSite("在原片源「\(site.name)」中未找到该 M3U 点播影片，请检查或刷新订阅")
        }
        if site.hasQuickJsAdapter || site.usesAndroidGateway {
            let host = try await resolveScriptHost(for: site)
            let targetId = video.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if let detailed = try await host.detailContent(ids: [targetId]) {
                let returnedId = detailed.id.trimmingCharacters(in: .whitespacesAndNewlines)
                if !returnedId.isEmpty && !Self.isGenericPlaceholderVodId(returnedId) && returnedId != targetId {
                    throw MarcoError.unsupportedSite(
                        "原片源「\(site.name)」返回了不匹配的影片（期望 ID: \(targetId)，实际 ID: \(returnedId)），原片不可用，观看断点已保留"
                    )
                }
                return mergeVideoDetail(summary: video, detail: detailed)
            }
            if !video.lines.isEmpty {
                return video
            }
            throw MarcoError.unsupportedSite("原片源「\(site.name)」未返回目标影片（ID: \(targetId)），原片不可用，观看断点已保留")
        }
        if !video.lines.isEmpty && !video.description.isEmpty {
            return video
        }
        let targetId = video.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = appendQuery(site.api, params: [("ac", "detail"), ("ids", targetId)])
        let bytes = try await fetchRawBytes(url: url, headers: site.headers)
        let text = try ConfigDecoder.decodeTextDocument(bytes)
        let listing = try CmsParser.parseListing(text)
        guard let detail = listing.videos.first(where: {
            $0.id.trimmingCharacters(in: .whitespacesAndNewlines) == targetId
        }) else {
            throw MarcoError.unsupportedSite("原片源「\(site.name)」未返回目标影片（ID: \(targetId)），原片不可用，观看断点已保留")
        }
        return mergeVideoDetail(summary: video, detail: detail)
    }

    public func searchSite(site: CmsSite, keyword: String, page: Int = 1) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, site.supported, site.searchable, !site.isBannerNoticeSite else {
            return []
        }
        if site.isLocalMediaLibrary { return try await mediaLibrary.list(site, keyword: trimmed, page: page).videos }
        if site.isHttpT4 {
            let raw = try await T4Client(session: session).request(site, [
                ("wd", trimmed), ("quick", "false"), ("pg", String(max(1, page)))
            ])
            return try CmsParser.parseListing(raw, preserveSourceFlags: true).videos
        }
        if site.isM3uVodApi {
            let (_, all) = try CmsParser.parseM3uVodHome(site.ext, origin: site.api)
            let lowerKw = trimmed.lowercased()
            return all.videos.filter { $0.title.lowercased().contains(lowerKw) }
        }
        if site.hasQuickJsAdapter || site.usesAndroidGateway {
            let host = try await resolveScriptHost(for: site)
            return try await host.searchContent(keyword: trimmed, quick: false, page: page)
        }

        let detailSearchUrl = appendQuery(site.api, params: [("ac", "videolist"), ("wd", trimmed), ("pg", "\(max(1, page))")])
        let bytes = try await fetchRawBytes(url: detailSearchUrl, headers: site.headers, timeout: 10)
        let text = try ConfigDecoder.decodeTextDocument(bytes)
        let listing = try CmsParser.parseListing(text)
        if !listing.videos.isEmpty {
            return listing.videos
        }
        // Fallback for older CMS endpoints that only accept ac=list&wd=...
        let fallbackUrl = appendQuery(site.api, params: [("ac", "list"), ("wd", trimmed)])
        if let fbBytes = try? await fetchRawBytes(url: fallbackUrl, headers: site.headers, timeout: 8),
           let fbText = try? ConfigDecoder.decodeTextDocument(fbBytes),
           let fbListing = try? CmsParser.parseListing(fbText)
        {
            return fbListing.videos
        }
        return []
    }

    /// Concurrent multi-site global search using structured `withTaskGroup`.
    public func searchAllSites(
        sites: [CmsSite],
        keyword: String,
        maxSites: Int = .max,
        onBatch: (@Sendable (SiteSearchBatch) async -> Void)? = nil
    ) async -> [SiteSearchBatch] {
        let eligible = sites.lazy.filter { $0.supported && $0.searchable && !$0.isBannerNoticeSite }
            .prefix(max(0, maxSites))
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }

        return await withTaskGroup(of: SiteSearchBatch?.self) { group in
            let search: @Sendable (CmsSite) async -> SiteSearchBatch? = { [self] site in
                guard !Task.isCancelled,
                      let found = try? await searchSite(site: site, keyword: keyword),
                      !found.isEmpty else { return nil }
                return SiteSearchBatch(site: site, videos: found)
            }
            var sites = eligible.makeIterator()
            // Bound network requests and simultaneous script runtimes, while visiting every site.
            for _ in 0..<6 {
                guard !Task.isCancelled, let site = sites.next() else { break }
                group.addTask { await search(site) }
            }
            var batches: [SiteSearchBatch] = []
            while let result = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if let batch = result {
                    batches.append(batch)
                    await onBatch?(batch)
                }
                if let site = sites.next() {
                    group.addTask { await search(site) }
                }
            }
            return batches
        }
    }

    // MARK: - Playback Stream, Netdisk Share & Multi-Worker Range Proxy Resolution

    public func resolvePlayback(
        site: CmsSite,
        lineName: String = "",
        episode: CmsEpisode,
        parses: [CmsParse] = [],
        proxyServer: LocalHeaderProxyServer? = nil,
        storage: TvStorageManager? = nil,
        rangeProxyServer: NetdiskRangeProxyServer? = nil,
        isLiveStream: Bool = false
    ) async throws -> ResolvedPlayback {
        if site.isLocalMediaLibrary {
            let (url, policy) = try await mediaLibrary.stream(site, episode: episode)
            if url.pathExtension.lowercased() != "m3u8", let rangeProxyServer = rangeProxyServer {
                let stream = try await rangeProxyServer.registerStream(url: url, policy: policy)
                return ResolvedPlayback(originalUrl: url.absoluteString, playableUrl: stream.proxyUrl,
                                        isProxied: true, rangeProxyResourceId: stream.resourceId)
            }
            guard let proxy = proxyServer else { throw MarcoError.networkFailure("媒体库播放代理未就绪") }
            let stream = try await proxy.registerStreamWithId(url: url, policy: policy)
            return ResolvedPlayback(originalUrl: url.absoluteString, playableUrl: stream.proxyUrl,
                                    isProxied: true, headerProxySessionId: stream.sessionId)
        }
        var resolvedUrlString = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        var mergedHeaders = LiveCatalogParser.mergeHeaders([site.headers, episode.headers])
        var streamRequiresParser = false
        if site.isHttpT4 {
            let stream = try await T4Client(session: session).play(site, flag: lineName, id: episode.url)
            resolvedUrlString = stream.url
            streamRequiresParser = stream.parse != 0
            mergedHeaders = LiveCatalogParser.mergeHeaders([
                T4Client.forwardedHeaders(from: site, to: resolvedUrlString), episode.headers, stream.headers
            ])
        }

        var gatewayResolved = false
        if site.usesAndroidGateway || site.hasQuickJsAdapter {
            let host: ScriptHostBackend?
            if episode.isNetdiskUrl && !site.usesAndroidGateway && !site.isPythonSource {
                host = try? await resolveScriptHost(for: site)
            } else {
                host = try await resolveScriptHost(for: site)
            }
            let result: JsResolvedPlayStream?
            if episode.isNetdiskUrl && host?.isGateway != true && !site.isPythonSource {
                result = try? await host?.playerContent(flag: lineName, id: episode.url)
            } else {
                // A spider may return a URL-shaped episode ID that still needs signing or exchange.
                result = try await host?.playerContent(flag: lineName, id: episode.url)
            }
            if let result = result, !result.url.isEmpty {
                gatewayResolved = host?.isGateway == true
                resolvedUrlString = result.url
                if gatewayResolved {
                    mergedHeaders = LiveCatalogParser.mergeHeaders([
                        T4Client.forwardedHeaders(from: site, to: result.url), episode.headers, result.headers
                    ])
                } else {
                    mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, result.headers])
                }
                streamRequiresParser = result.parse != 0
            }
        }

        // Route Netdisk share pages and authenticated Netdisk streams through NetdiskShareResolver + RangeProxy
        if let storage = storage,
           NetdiskShareResolver.detectDriveKey(for: resolvedUrlString, lineName: lineName) != nil
        {
            let prefs = storage.preferences()
            return try await netdiskResolver.resolvePlayback(
                rawUrl: resolvedUrlString,
                lineName: lineName,
                extraHeaders: mergedHeaders,
                qualityPreference: prefs.netdiskQuality,
                playerKernel: prefs.playerKernel,
                storage: storage,
                rangeProxy: rangeProxyServer,
                headerProxy: proxyServer
            )
        }

        if streamRequiresParser || (!site.isHttpT4 && !site.usesAndroidGateway && !site.hasQuickJsAdapter && !episode.isDirectPlayable) {
            // Try JSON parse endpoint (`site.playUrl` or `parses` with type 1)
            let parserCandidates: [String] = {
                var out: [String] = []
                if site.playUrl.lowercased().hasPrefix("http") {
                    out.append(site.playUrl)
                }
                for p in parses where p.type == 1 || p.type == 2 || p.type == 3 {
                    if !out.contains(p.url) { out.append(p.url) }
                }
                return out
            }()

            for parserBase in parserCandidates {
                let encodedTarget = resolvedUrlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? resolvedUrlString
                let fullParseUrl = parserBase + encodedTarget
                // A parser is a separate service. Gateway media headers belong to the stream origin.
                let parserHeaders = gatewayResolved ? T4Client.forwardedHeaders(from: site, to: parserBase) : mergedHeaders
                if let pBytes = try? await fetchRawBytes(url: fullParseUrl, headers: parserHeaders, timeout: 10),
                   let pText = try? ConfigDecoder.decodeTextDocument(pBytes),
                   let json = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(pText).utf8))) as? [String: Any],
                   let parsedMediaUrl = (json["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   parsedMediaUrl.lowercased().hasPrefix("http")
                {
                    streamRequiresParser = false
                    resolvedUrlString = parsedMediaUrl
                    if let extraH = json["header"] ?? json["headers"],
                       let hDict = extraH as? [String: Any]
                    {
                        var extraStrings: [String: String] = [:]
                        for (k, v) in hDict { extraStrings[k] = String(describing: v) }
                        mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, extraStrings])
                    }
                    break
                }
            }
        }

        guard !streamRequiresParser else {
            throw MarcoError.unsupportedSite("该线路的播放结果需要可用的 JSON 解析接口")
        }
        guard let finalUrl = URL(string: CmsParser.normalizeUrl(resolvedUrlString)) else {
            throw MarcoError.invalidFormat("无法解析播放流地址：\(resolvedUrlString)")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: finalUrl.absoluteString, fallbackQuality: "auto")
        let lowerExt = finalUrl.pathExtension.lowercased()
        let isDirectContainer = ["mkv", "mp4", "m4v", "mov"].contains(lowerExt)
        let preferredKernel = storage?.preferences().playerKernel ?? "range_proxy"

        if !isLiveStream, isDirectContainer, preferredKernel == "range_proxy", let rangeProxy = rangeProxyServer {
            let host = (finalUrl.host ?? "").lowercased()
            let isLoopback = (host == "127.0.0.1" || host == "localhost" || host == "::1")
            let policy = NetdiskHeaderPolicy(
                originUrl: finalUrl,
                baseHeaders: mergedHeaders,
                cookieDomains: [],
                allowInsecureLoopbackCredentials: isLoopback
            )
            let (resourceId, loopbackUrl) = try await rangeProxy.registerStream(url: finalUrl, policy: policy)
            return ResolvedPlayback(
                originalUrl: finalUrl.absoluteString,
                playableUrl: loopbackUrl,
                headers: mergedHeaders,
                isProxied: true,
                kernelLabel: "\(rangeProxy.workers) 线程分片代理",
                resolutionBadge: badge,
                rangeProxyResourceId: resourceId
            )
        }

        let needsHeaderProxy = !mergedHeaders.isEmpty
            && (finalUrl.scheme?.lowercased() == "http" || finalUrl.scheme?.lowercased() == "https")
        if needsHeaderProxy, let proxy = proxyServer {
            let (sessionId, loopbackUrl) = try await proxy.registerStreamWithId(url: finalUrl, headers: mergedHeaders)
            return ResolvedPlayback(
                originalUrl: finalUrl.absoluteString,
                playableUrl: loopbackUrl,
                headers: mergedHeaders,
                isProxied: true,
                kernelLabel: lowerExt == "m3u8" ? "HLS 代理硬解" : "AVKit 硬解",
                resolutionBadge: badge,
                headerProxySessionId: sessionId
            )
        }
        return ResolvedPlayback(
            originalUrl: finalUrl.absoluteString,
            playableUrl: finalUrl,
            headers: mergedHeaders,
            isProxied: false,
            kernelLabel: "AVKit 硬解",
            resolutionBadge: badge
        )
    }

    // MARK: - Internal Helpers

    private func withJsHostLock<T>(_ body: () -> T) -> T {
        jsHostCacheLock.lock()
        defer { jsHostCacheLock.unlock() }
        return body()
    }

    private func resolveScriptHost(for site: CmsSite) async throws -> ScriptHostBackend {
        if site.usesAndroidGateway {
            return .gateway(GatewaySourceHost(client: spiderGateway, site: site))
        }
        do {
            return try await resolveJsHost(for: site)
        } catch let error as MarcoError {
            guard site.gatewayPaired && !Task.isCancelled else { throw error }
            switch error {
            case .scriptExecutionFailed where site.isPythonSource,
                 .unsupportedSite where site.isPythonSource || site.isGuardPortedSource:
                return .gateway(GatewaySourceHost(client: spiderGateway, site: site))
            default:
                throw error
            }
        }
    }

    // An unbounded search can visit hundreds of QuickJS sites. Keep only a handful
    // of idle engines. Active callers still own their engine until the operation ends.
    private func cacheScriptHost(_ host: ScriptHostBackend, for site: CmsSite) {
        withJsHostLock {
            cachedSites.removeAll { $0 == site }
            cachedSites.append(site)
            if cachedSites.count > 4 { scriptHosts.removeValue(forKey: cachedSites.removeFirst()) }
            scriptHosts[site] = host
        }
    }

    private func resolveJsHost(for site: CmsSite) async throws -> ScriptHostBackend {
        if let cached = withJsHostLock({ scriptHosts[site] }) {
            return cached
        }

        // 1. Guard-ported TVBox plugins (FTY / WEX / DM84 / Auete / Bttwoo / AppGZ / T4 / AppTT / FY)
        if let adapter = site.guardAdapterKey,
           let parsedRef = GuardPluginExtractor.parsePluginReference(site.pluginReference)
        {
            let jarBytes: Data
            if let cachedJar = withJsHostLock({ jarCache[parsedRef.url] }) {
                jarBytes = cachedJar
            } else {
                let downloaded = try await fetchRawBytes(url: parsedRef.url, headers: site.headers, timeout: 25)
                try GuardPluginExtractor.verifyOptionalMd5(data: downloaded, expectedMd5: parsedRef.expectedMd5)
                withJsHostLock {
                    if jarCache.count >= 6 {
                        jarCache.removeAll()
                    }
                    jarCache[parsedRef.url] = downloaded
                }
                jarBytes = downloaded
            }
            let rawExt = (site.rawExtension ?? site.ext).trimmingCharacters(in: .whitespacesAndNewlines)
            let extracted = try GuardPluginExtractor.extract(
                artifactBytes: jarBytes,
                adapter: adapter,
                extension: rawExt.isEmpty ? nil : rawExt
            )
            let drpyHost = try DrpySourceHost(
                site: site,
                ruleSource: extracted.rule,
                origin: extracted.origin
            )
            try await drpyHost.initialize()
            let backend = ScriptHostBackend.drpy(drpyHost)
            cacheScriptHost(backend, for: site)
            return backend
        }

        // 2. Local or remote DRPY2 rules & CatVod/TVBox JS Spiders
        let scriptCode: String
        var scriptOrigin = site.api
        var localModules: [String: String] = [:]

        if ["csp_LocalScript.js", "csp_LocalRule.js", "csp_LocalScript.py", "csp_LocalPython"].contains(site.api) {
            if let extData = site.ext.data(using: .utf8),
               let extMap = (try? JSONSerialization.jsonObject(with: extData)) as? [String: Any],
               let inlineScript = extMap["script"] as? String,
               !inlineScript.isEmpty
            {
                scriptCode = inlineScript
                if let mods = extMap["modules"] as? [String: String] {
                    localModules = mods
                }
                if let orig = extMap["origin"] as? String, !orig.isEmpty {
                    scriptOrigin = orig
                } else {
                    scriptOrigin = "pkg://local/rule.js"
                }
            } else {
                scriptCode = site.ext
                scriptOrigin = "pkg://local/rule.js"
            }
        } else if (site.isDrpySource || (site.isPythonSource && !site.isHttpApi)) && site.ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http") {
            let extUrl = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
            let bytes = try await fetchRawBytes(url: extUrl, headers: site.headers)
            scriptCode = try ConfigDecoder.decodeTextDocument(bytes)
            scriptOrigin = extUrl
        } else if site.isDrpySource && !site.ext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scriptCode = site.ext
            scriptOrigin = "pkg://local/rule.js"
        } else {
            let bytes = try await fetchRawBytes(url: site.api, headers: site.headers)
            scriptCode = try ConfigDecoder.decodeTextDocument(bytes)
            scriptOrigin = site.api
        }

        if !site.isPythonSource && (site.isDrpySource || DrpySourceHost.looksLikeDrpyRule(scriptCode)) {
            let drpyHost = try DrpySourceHost(
                site: site,
                ruleSource: scriptCode,
                origin: scriptOrigin,
                localModules: localModules
            )
            try await drpyHost.initialize()
            let backend = ScriptHostBackend.drpy(drpyHost)
            cacheScriptHost(backend, for: site)
            return backend
        }

        let host = try JsSourceHost(site: site, scriptSource: scriptCode, localModules: localModules, origin: scriptOrigin)
        try await host.initialize()
        let backend = ScriptHostBackend.spider(host)
        cacheScriptHost(backend, for: site)
        return backend
    }

    private func appendQuery(_ baseUrl: String, params: [(String, String)]) -> String {
        let normalized = CmsParser.normalizeUrl(baseUrl)
        guard var comps = URLComponents(string: normalized) else { return normalized }
        var items = comps.queryItems ?? []
        let overridden = Set(params.map { $0.0.lowercased() })
        items.removeAll { overridden.contains($0.name.lowercased()) }
        for (k, v) in params {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        return comps.string ?? normalized
    }

    public static func isGenericPlaceholderVodId(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "0" || trimmed == "1"
    }

    public static func isNetdiskOrAggregatedSearchSite(_ site: CmsSite) -> Bool {
        if site.hasQuickJsAdapter { return true }
        let hay = "\(site.key) \(site.name) \(site.api)".lowercased()
        let tokens = [
            "pan", "wogg", "mogg", "quark", "uc", "ali", "115",
            "baidu", "tianyi", "123", "pikpak", "pansou", "juju",
            "szps", "s_zps", "网盘", "玩偶", "木偶", "聚剧", "四盘", "盘搜", "搜盘"
        ]
        return tokens.contains { hay.contains($0) }
    }

    public static func cleanNetdiskSearchTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let bracketPattern = #"\s*[\[\【（(][^\]\】）)]*(?:4k|hdr|dv|hfr|高码|臻彩|原盘|蓝光|web|remux|合集|更新|全\d+)[^\]\】）)]*[\]\】）)]"#
        s = s.replacingOccurrences(of: bracketPattern, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s*(?:\[[^\]]*\]|【[^】]*】)$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedSearchMatchTitle(_ raw: String) -> String {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return stripped.replacingOccurrences(
            of: #"[\s·:：,，.。!！?？\-_—()（）\[\]【】《》]+"#,
            with: "",
            options: .regularExpression
        )
    }

    public func fetchDetailWithSameSiteRecovery(site: CmsSite, video: CmsVideo) async throws -> CmsVideo {
        let isAggOrNetdisk = Self.isNetdiskOrAggregatedSearchSite(site)
        let isPlaceholder = Self.isGenericPlaceholderVodId(video.id)
        if !isAggOrNetdisk && !isPlaceholder {
            return try await fetchDetail(site: site, video: video)
        }

        var initialError: Error?
        var fetched: CmsVideo?
        if !isPlaceholder || !video.lines.isEmpty {
            do {
                let candidate = try await fetchDetail(site: site, video: video)
                if candidate.lines.contains(where: { !$0.episodes.isEmpty }) {
                    return candidate
                }
                fetched = candidate
            } catch {
                initialError = error
            }
        } else {
            initialError = MarcoError.unsupportedSite("原片源「\(site.name)」的影片标识无效（\(video.id)），正在尝试同站重新匹配")
        }

        let isDouban = site.api.lowercased().contains("douban") || site.key.lowercased().contains("douban") || site.name.contains("豆瓣")
        guard !isDouban, site.searchable else {
            if let fetched { return fetched }
            if let initialError { throw initialError }
            return video
        }

        let seed = fetched ?? video
        let baseTitle = Self.cleanNetdiskSearchTitle(seed.title.isEmpty ? video.title : seed.title)
        let normBase = Self.normalizedSearchMatchTitle(baseTitle)
        if !baseTitle.isEmpty, !normBase.isEmpty {
            if let results = try? await searchSite(site: site, keyword: baseTitle, page: 1) {
                var matched = results.filter { cand in
                    let cleanCandId = cand.id.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanCandId.isEmpty else { return false }
                    if !seed.year.isEmpty, !cand.year.isEmpty, seed.year != cand.year {
                        return false
                    }
                    let cleanedCandTitle = Self.cleanNetdiskSearchTitle(cand.title)
                    if !baseTitle.contains("·") && cleanedCandTitle.contains("·") {
                        return false
                    }
                    return Self.normalizedSearchMatchTitle(cleanedCandTitle) == normBase
                }
                matched.sort { lhs, rhs in
                    let lInline = lhs.lines.contains(where: { !$0.episodes.isEmpty }) ? 0 : 1
                    let rInline = rhs.lines.contains(where: { !$0.episodes.isEmpty }) ? 0 : 1
                    return lInline < rInline
                }
                for cand in matched.prefix(4) {
                    let hasInline = cand.lines.contains(where: { !$0.episodes.isEmpty })
                    if let resolved = try? await fetchDetail(site: site, video: cand),
                       resolved.lines.contains(where: { !$0.episodes.isEmpty })
                    {
                        return mergeVideoDetail(summary: seed, detail: resolved)
                    }
                    if hasInline {
                        return mergeVideoDetail(summary: seed, detail: cand)
                    }
                }
            }
        }

        if let fetched { return fetched }
        if let initialError { throw initialError }
        throw MarcoError.unsupportedSite("原片源「\(site.name)」暂未找到可播放片源，观看断点已保留")
    }

    private func mergeVideoDetail(summary: CmsVideo, detail: CmsVideo) -> CmsVideo {
        let keepSummaryId = !Self.isGenericPlaceholderVodId(summary.id) && Self.isGenericPlaceholderVodId(detail.id)
        return CmsVideo(
            id: (detail.id.isEmpty || keepSummaryId) ? summary.id : detail.id,
            title: detail.title.isEmpty ? summary.title : detail.title,
            poster: detail.poster.isEmpty ? summary.poster : detail.poster,
            backdrop: summary.backdrop ?? detail.backdrop,
            clearLogo: summary.clearLogo ?? detail.clearLogo,
            tmdb: summary.tmdb ?? detail.tmdb,
            remarks: detail.remarks.isEmpty ? summary.remarks : detail.remarks,
            year: detail.year.isEmpty ? summary.year : detail.year,
            area: detail.area.isEmpty ? summary.area : detail.area,
            actor: detail.actor.isEmpty ? summary.actor : detail.actor,
            description: detail.description.isEmpty ? summary.description : detail.description,
            tag: detail.tag.isEmpty ? summary.tag : detail.tag,
            doubanScore: detail.doubanScore ?? summary.doubanScore,
            rtScore: detail.rtScore ?? summary.rtScore,
            lines: detail.lines.isEmpty ? summary.lines : detail.lines,
            sourceWarnings: detail.sourceWarnings.isEmpty ? summary.sourceWarnings : detail.sourceWarnings
        )
    }
}
