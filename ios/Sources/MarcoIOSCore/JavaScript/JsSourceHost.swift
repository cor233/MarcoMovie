// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

public struct JsPlayQualityOption: Equatable, Hashable, Sendable {
    public var label: String
    public var url: String

    public init(label: String, url: String) {
        self.label = label
        self.url = url
    }
}

public struct JsResolvedPlayStream: Equatable, Hashable, Sendable {
    public var url: String
    public var headers: [String: String]
    public var parse: Int
    public var jx: Int
    public var danmaku: String
    public var subs: [[String: String]]
    public var format: String
    public var playUrl: String
    public var qualities: [JsPlayQualityOption]

    public init(
        url: String,
        headers: [String: String] = [:],
        parse: Int = 0,
        jx: Int = 0,
        danmaku: String = "",
        subs: [[String: String]] = [],
        format: String = "",
        playUrl: String = "",
        qualities: [JsPlayQualityOption] = []
    ) {
        self.url = url
        self.headers = headers
        self.parse = parse
        self.jx = jx
        self.danmaku = danmaku
        self.subs = subs
        self.format = format
        self.playUrl = playUrl
        self.qualities = qualities
    }
}

/// CatVod / TVBox Type-3 JavaScript Spider host backed by `QuickJSBridge` (`CQuickJS`).
/// Supports native QuickJS ES modules (`import`/`export`, `catvod`, `assets://js/lib/*`),
/// CommonJS (`module.exports`/`require`), and CatSpider (`__jsEvalReturn`).
public final class JsSourceHost: @unchecked Sendable {
    public static let maxSessions = 6
    public static let maxModules = 32
    public static let maxTotalModuleBytes = 16 * 1024 * 1024

    // MARK: - Static Syntax Helpers

    public static func isCommonJs(_ source: String) -> Bool {
        JsSourceSyntax.inspect(source).hasCommonJsExports
    }

    public static func isEsModule(_ source: String) -> Bool {
        JsSourceSyntax.inspect(source).isModule
    }

    public static func hasSpiderExports(_ source: String) -> Bool {
        JsSourceSyntax.inspect(source).hasSpiderExports
    }

    public static func hasDrpyRule(_ source: String) -> Bool {
        JsSourceSyntax.inspect(source).hasDrpyRule
    }

    public static func isCatSpider(_ source: String) -> Bool {
        JsSourceSyntax.inspect(source).hasCatSpider
    }

    public static func esModuleReferences(_ source: String) -> [String] {
        JsSourceSyntax.esModuleReferences(source)
    }

    public static func commonJsReferences(_ source: String) -> [String] {
        JsSourceSyntax.commonJsReferences(source)
    }

    // MARK: - LRU Session Cache (max 6 sessions)

    private static let sessionLock = NSLock()
    private static var cachedSessions: [String: JsSourceHost] = [:]
    private static var sessionLruOrder: [String] = []

    public static func cachedSession(forKey key: String) -> JsSourceHost? {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        guard let host = cachedSessions[key], !host.isClosed else {
            cachedSessions.removeValue(forKey: key)
            sessionLruOrder.removeAll { $0 == key }
            return nil
        }
        sessionLruOrder.removeAll { $0 == key }
        sessionLruOrder.append(key)
        return host
    }

    public static func storeSession(_ host: JsSourceHost, forKey key: String) {
        var evicted: [JsSourceHost] = []
        sessionLock.lock()
        if let old = cachedSessions[key], old !== host {
            evicted.append(old)
        }
        cachedSessions[key] = host
        sessionLruOrder.removeAll { $0 == key }
        sessionLruOrder.append(key)
        while sessionLruOrder.count > maxSessions {
            let oldestKey = sessionLruOrder.removeFirst()
            if oldestKey != key, let oldHost = cachedSessions.removeValue(forKey: oldestKey) {
                evicted.append(oldHost)
            }
        }
        sessionLock.unlock()
        if !evicted.isEmpty {
            for old in evicted {
                old.signalImmediateAbort()
            }
            DispatchQueue.global(qos: .utility).async {
                for old in evicted {
                    old.close()
                }
            }
        }
    }

    public static func retainSessions(keys: Set<String>) {
        var evicted: [JsSourceHost] = []
        sessionLock.lock()
        let toRemove = cachedSessions.keys.filter { !keys.contains($0) }
        for k in toRemove {
            if let host = cachedSessions.removeValue(forKey: k) {
                evicted.append(host)
            }
        }
        sessionLruOrder.removeAll { !keys.contains($0) }
        sessionLock.unlock()
        if !evicted.isEmpty {
            for host in evicted {
                host.signalImmediateAbort()
            }
            DispatchQueue.global(qos: .utility).async {
                for host in evicted {
                    host.close()
                }
            }
        }
    }

    public static func closeAll() {
        let all: [JsSourceHost]
        sessionLock.lock()
        all = Array(cachedSessions.values)
        cachedSessions.removeAll()
        sessionLruOrder.removeAll()
        sessionLock.unlock()
        guard !all.isEmpty else { return }
        for host in all {
            host.signalImmediateAbort()
        }
        DispatchQueue.global(qos: .utility).async {
            for host in all {
                host.close()
            }
        }
    }

    // MARK: - Instance State

    public let site: CmsSite
    public let entryUrl: String
    private let bridge: QuickJSBridge
    private let scriptSource: String
    private let preloadedModules: [String: String]
    private let remoteModuleFetcher: CspTextFetcher?
    private let stateLock = NSLock()
    private var initialized = false
    private var closed = false
    private var lastHomeProbedFirstCategory = false

    public var isClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    internal var didProbeFirstCategoryInLastHome: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastHomeProbedFirstCategory
    }

    public init(
        site: CmsSite,
        scriptSource: String,
        httpTransport: JsHttpTransport? = nil,
        modules: [String: String] = [:],
        entryUrl: String? = nil,
        storageFileUrl: URL? = nil,
        remoteModuleFetcher: CspTextFetcher? = nil
    ) throws {
        self.site = site
        self.scriptSource = scriptSource
        self.preloadedModules = modules
        self.remoteModuleFetcher = remoteModuleFetcher

        let resolvedEntry: String = {
            if let explicit = entryUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit
            }
            let apiTrim = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
            if apiTrim.lowercased().hasPrefix("http://")
                || apiTrim.lowercased().hasPrefix("https://")
                || apiTrim.lowercased().hasPrefix("pkg://")
                || apiTrim.lowercased().hasPrefix("file://")
            {
                return apiTrim
            }
            if site.api == "csp_LocalScript.js",
               let data = site.ext.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let orig = obj["origin"] as? String,
               !orig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return orig.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return "pkg://local/\(Self.safeIdentifier(site.sourceKey.isEmpty ? "spider" : site.sourceKey))/index.js"
        }()
        self.entryUrl = resolvedEntry

        let resolvedStorageUrl: URL? = storageFileUrl ?? {
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                return nil
            }
            let keyHash = SHA256.hash(data: Data("\(site.key)|\(resolvedEntry)".utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            return caches
                .appendingPathComponent("MarcoMovieIOS/js-state/\(keyHash)", isDirectory: true)
                .appendingPathComponent("local.json")
        }()

        self.bridge = try QuickJSBridge(
            memoryLimitBytes: 128 * 1024 * 1024,
            maxStackBytes: 2 * 1024 * 1024,
            httpTransport: httpTransport,
            storageFileUrl: resolvedStorageUrl,
            isPrivate: site.isEffectivelyPrivate
        )
        let mergedHeaders = Self.headersWithSiteUserAgent(site: site)
        self.bridge.configureSourceContext(
            origin: resolvedEntry,
            headers: mergedHeaders,
            localModules: modules,
            userAgent: site.ua
        )

        try installRuntimeEnvironment()
    }

    private static func headersWithSiteUserAgent(site: CmsSite) -> [String: String] {
        var merged = site.headers
        let ua = site.ua.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ua.isEmpty, !merged.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            merged["User-Agent"] = ua
        }
        return merged
    }

    deinit {
        close()
    }

    public func signalImmediateAbort() {
        bridge.signalImmediateAbort()
    }

    /// Cancels only in-flight JS operations and rotates underlying `URLSession` pools on VPN switch
    /// without destroying or poisoning the live QuickJS VM.
    public func cancelInFlightOperationsAndRotateSessions() {
        bridge.cancelInFlightOperationsAndRotateSessions()
    }

    public var isClosedForTesting: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    public func close() {
        stateLock.lock()
        let alreadyClosed = closed
        closed = true
        stateLock.unlock()
        bridge.signalImmediateAbort()
        guard !alreadyClosed else { return }
        let bridgeRef = self.bridge
        if Thread.isMainThread {
            DispatchQueue.global(qos: .utility).async {
                bridgeRef.close()
            }
        } else {
            bridgeRef.close()
        }
    }

    // MARK: - Initialization & BFS Module Resolution

    public func initialize() async throws {
        stateLock.lock()
        let isReady = initialized
        let wasClosed = closed
        stateLock.unlock()
        if wasClosed {
            throw MarcoError.scriptExecutionFailed("JavaScript片源宿主已关闭")
        }
        if isReady { return }

        let resolvedModules = try await resolveDependencyGraph()
        try Task.checkCancellation()
        for (name, source) in resolvedModules {
            bridge.registerModule(name: name, source: source)
        }
        bridge.configureSourceContext(
            origin: entryUrl,
            headers: Self.headersWithSiteUserAgent(site: site),
            localModules: resolvedModules,
            userAgent: site.ua
        )

        let syntax = JsSourceSyntax.inspect(scriptSource)
        let (extObj, rawExt) = extractEffectiveExtension()

        if syntax.hasCatSpider && !syntax.isModule {
            _ = try await bridge.evaluateAsync(scriptSource, filename: entryUrl, asModule: false, timeoutSeconds: 10.0)
            let catExt: [String: Any] = [
                "stype": 3,
                "skey": site.sourceKey.isEmpty ? site.key : site.sourceKey,
                "ext": extObj,
            ]
            _ = try await bridge.callGlobalFunctionAsync(
                "__marcoInitCatSpider",
                arguments: [catExt, rawExt],
                timeoutSeconds: 10.0
            )
        } else if syntax.isModule {
            _ = try await bridge.evaluateModuleAsync(scriptSource, filename: entryUrl, timeoutSeconds: 10.0)
            _ = try await bridge.callGlobalFunctionAsync(
                "__marcoInitEsmSpider",
                arguments: [extObj, rawExt],
                timeoutSeconds: 10.0
            )
        } else if syntax.hasCommonJsExports {
            let resolutionMap = buildCommonJsResolutionMap(modules: resolvedModules)
            _ = try await bridge.callGlobalFunctionAsync(
                "__marcoInitCjsSpider",
                arguments: [entryUrl, resolvedModules, resolutionMap, extObj, rawExt],
                timeoutSeconds: 10.0
            )
        } else {
            // Fallback: try CommonJS first, then global eval for legacy spiders.
            let resolutionMap = buildCommonJsResolutionMap(modules: resolvedModules)
            _ = try await bridge.callGlobalFunctionAsync(
                "__marcoInitCjsSpider",
                arguments: [entryUrl, resolvedModules, resolutionMap, extObj, rawExt],
                timeoutSeconds: 10.0
            )
        }

        stateLock.lock()
        initialized = true
        stateLock.unlock()
    }

    // MARK: - Spider Lifecycle Operations

    public func homeContent(filter: Bool = true) async throws -> SiteHomePayload {
        try await initialize()
        let startTime = Date()
        let totalBudget: TimeInterval = 7.5
        var probedFirstCategory = false
        defer {
            stateLock.lock()
            lastHomeProbedFirstCategory = probedFirstCategory
            stateLock.unlock()
        }

        let rawHome = try await bridge.callGlobalFunctionAsync(
            "__marcoCallSpider",
            arguments: ["homeContent", [filter]],
            timeoutSeconds: 4.5
        )
        var categories = CmsParser.parseCategories(rawHome)
        var listing = (try? CmsParser.parseListing(rawHome)) ?? CmsListing()
        let parsedFilters = CmsParser.parseFilters(rawHome)
        if !parsedFilters.isEmpty && listing.filters.isEmpty {
            listing.filters = parsedFilters
        }

        if listing.videos.isEmpty {
            try Task.checkCancellation()
            let remainingForHomeVod = totalBudget - Date().timeIntervalSince(startTime)
            if remainingForHomeVod > 1.0,
               let rawHomeVod = try? await bridge.callGlobalFunctionAsync(
                   "__marcoCallSpider",
                   arguments: ["homeVideoContent", []],
                   timeoutSeconds: min(2.0, remainingForHomeVod)
               ),
               !rawHomeVod.isEmpty,
               var vodListing = try? CmsParser.parseListing(rawHomeVod),
               !vodListing.videos.isEmpty
            {
                if vodListing.filters.isEmpty && !parsedFilters.isEmpty {
                    vodListing.filters = parsedFilters
                }
                listing = vodListing
            }

            if listing.videos.isEmpty, let firstCat = categories.first {
                try Task.checkCancellation()
                let remainingForCategory = totalBudget - Date().timeIntervalSince(startTime)
                if remainingForCategory > 1.0 {
                    probedFirstCategory = true
                    if var catListing = try? await fetchCategoryContent(
                        tid: firstCat.id,
                        page: 1,
                        filter: true,
                        extend: [:],
                        timeoutSeconds: min(2.5, remainingForCategory)
                    ), !catListing.videos.isEmpty {
                        if catListing.filters.isEmpty && !parsedFilters.isEmpty {
                            catListing.filters = parsedFilters
                        }
                        listing = catListing
                    }
                }
            }
        }
        if categories.isEmpty && !listing.videos.isEmpty {
            categories = [CmsCategory(id: "all", name: "精选")]
        }
        return SiteHomePayload(categories: categories, listing: listing)
    }

    public func categoryContent(
        tid: String,
        page: Int = 1,
        filter: Bool = true,
        extend: [String: String] = [:]
    ) async throws -> CmsListing {
        try await fetchCategoryContent(
            tid: tid,
            page: page,
            filter: filter,
            extend: extend,
            timeoutSeconds: 12.0
        )
    }

    private func fetchCategoryContent(
        tid: String,
        page: Int,
        filter: Bool,
        extend: [String: String],
        timeoutSeconds: TimeInterval
    ) async throws -> CmsListing {
        try await initialize()
        let raw = try await bridge.callGlobalFunctionAsync(
            "__marcoCallSpider",
            arguments: ["categoryContent", [tid, max(1, page), filter, extend]],
            timeoutSeconds: timeoutSeconds
        )
        var listing = try CmsParser.parseListing(raw)
        let filters = CmsParser.parseFilters(raw)
        if !filters.isEmpty && listing.filters.isEmpty {
            listing.filters = filters
        }
        return listing
    }

    public func detailContent(ids: [String]) async throws -> CmsVideo? {
        try await initialize()
        let raw = try await bridge.callGlobalFunctionAsync(
            "__marcoCallSpider",
            arguments: ["detailContent", [ids]],
            timeoutSeconds: 12.0
        )
        let listing = try CmsParser.parseListing(raw)
        return listing.videos.first
    }

    public func searchContent(keyword: String, quick: Bool = false, page: Int = 1) async throws -> [CmsVideo] {
        try await initialize()
        let raw = try await bridge.callGlobalFunctionAsync(
            "__marcoCallSpider",
            arguments: ["searchContent", [keyword, quick, max(1, page)]],
            timeoutSeconds: 12.0
        )
        let listing = try CmsParser.parseListing(raw)
        return listing.videos
    }

    public func playerContent(
        flag: String,
        id: String,
        vipFlags: [String] = []
    ) async throws -> JsResolvedPlayStream {
        try await initialize()
        let raw = try await bridge.callGlobalFunctionAsync(
            "__marcoCallSpider",
            arguments: ["playerContent", [flag, id, vipFlags]],
            timeoutSeconds: 12.0
        )
        return Self.parsePlayerContentResponse(raw, fallbackUrl: id)
    }

    // MARK: - Player Content Normalization

    public static func parsePlayerContentResponse(
        _ raw: String,
        fallbackUrl: String
    ) -> JsResolvedPlayStream {
        let cleaned = ConfigDecoder.stripJsonComments(raw)
        guard let data = cleaned.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
                return JsResolvedPlayStream(url: trimmed)
            }
            return JsResolvedPlayStream(url: fallbackUrl)
        }

        var qualities: [JsPlayQualityOption] = []
        var primaryUrl = fallbackUrl

        if let urlStr = obj["url"] as? String {
            let trimmed = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                primaryUrl = trimmed
            }
        } else if let urlArray = obj["url"] as? [Any], !urlArray.isEmpty {
            let items = urlArray.map { item -> String in
                if item is NSNull { return "" }
                return String(describing: item).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if items.count >= 2 && items.count % 2 == 0 {
                var idx = 0
                while idx + 1 < items.count {
                    let label = items[idx]
                    let candidateUrl = items[idx + 1]
                    if !candidateUrl.isEmpty {
                        qualities.append(
                            JsPlayQualityOption(
                                label: label.isEmpty ? "清晰度 \(qualities.count + 1)" : label,
                                url: candidateUrl
                            )
                        )
                    }
                    idx += 2
                }
            } else {
                for (idx, candidateUrl) in items.enumerated() where !candidateUrl.isEmpty {
                    qualities.append(JsPlayQualityOption(label: "线路 \(idx + 1)", url: candidateUrl))
                }
            }
            if let firstValid = qualities.first(where: { !$0.url.isEmpty }) {
                primaryUrl = firstValid.url
            }
        }

        let rawParse = parseIntValue(obj["parse"]) ?? 0
        let rawJx = parseIntValue(obj["jx"]) ?? 0
        let parseFlag = rawParse != 0 ? rawParse : (rawJx != 0 ? 1 : 0)

        var hdrs: [String: String] = [:]
        if let hMap = (obj["header"] ?? obj["headers"]) as? [String: Any] {
            for (k, v) in hMap where !(v is NSNull) {
                hdrs[k] = String(describing: v)
            }
        } else if let hStr = (obj["header"] ?? obj["headers"]) as? String,
                  let hData = hStr.data(using: .utf8),
                  let hMap = (try? JSONSerialization.jsonObject(with: hData)) as? [String: Any]
        {
            for (k, v) in hMap where !(v is NSNull) {
                hdrs[k] = String(describing: v)
            }
        }

        let danmaku = stringValue(obj["danmaku"] ?? obj["danmu"])
        let format = stringValue(obj["format"] ?? obj["mime"] ?? obj["type"])
        let playUrl = stringValue(obj["playUrl"])

        var subs: [[String: String]] = []
        if let rawSubs = obj["subs"] as? [[String: Any]] {
            for sub in rawSubs {
                var entry: [String: String] = [:]
                for (k, v) in sub where !(v is NSNull) {
                    let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { entry[k] = s }
                }
                if entry["url"] != nil {
                    subs.append(entry)
                }
            }
        }

        return JsResolvedPlayStream(
            url: primaryUrl,
            headers: hdrs,
            parse: parseFlag,
            jx: rawJx,
            danmaku: danmaku,
            subs: subs,
            format: format,
            playUrl: playUrl,
            qualities: qualities
        )
    }

    private static func parseIntValue(_ raw: Any?) -> Int? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let b = raw as? Bool { return b ? 1 : 0 }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String {
            return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func stringValue(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }

    // MARK: - Dependency Graph Resolution (BFS, max 32 modules / 16 MiB)

    private func resolveDependencyGraph() async throws -> [String: String] {
        var resolved: [String: String] = preloadedModules
        resolved[entryUrl] = scriptSource

        // Load extra bundled modules embedded in local script JSON if present.
        if site.api == "csp_LocalScript.js",
           let data = site.ext.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let embeddedModules = obj["modules"] as? [String: String]
        {
            for (k, v) in embeddedModules {
                resolved[k] = v
            }
        }

        var queue: [String] = [entryUrl]
        var visited = Set<String>()
        var totalBytes = 0
        var index = 0

        while index < queue.count {
            let parent = queue[index]
            index += 1
            guard visited.insert(parent).inserted else { continue }
            if visited.count > Self.maxModules {
                throw MarcoError.scriptExecutionFailed("脚本模块数量超过上限（\(Self.maxModules)）")
            }
            guard let text = resolved[parent] else { continue }
            totalBytes += text.utf8.count
            if totalBytes > Self.maxTotalModuleBytes {
                throw MarcoError.scriptExecutionFailed("脚本模块总大小超过 16 MB 上限")
            }
            let parentLowerPath = (parent.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? parent).lowercased()
            if parentLowerPath.hasSuffix(".json") { continue }

            let cjsRefs = Set(JsSourceSyntax.commonJsReferences(text))
            let esmRefs = JsSourceSyntax.esModuleReferences(text)
            var allRefs: [String] = []
            var seenRefs = Set<String>()
            for r in esmRefs {
                if seenRefs.insert(r).inserted { allRefs.append(r) }
            }
            for r in cjsRefs {
                if seenRefs.insert(r).inserted { allRefs.append(r) }
            }

            for ref in allRefs {
                let isCjs = cjsRefs.contains(ref)
                let normalized = QuickJSBridge.normalizeModuleSpecifier(ref, relativeTo: parent)

                // Builtin virtual ESM modules registered on QuickJSBridge
                if bridge.hasRegisteredModule(named: normalized) {
                    continue
                }
                if (normalized.hasPrefix("catvod:") || normalized.hasPrefix("marco:"))
                    && normalized != "marco:catvod-crypto"
                {
                    throw MarcoError.unsupportedSite("当前脚本需要未适配的宿主模块：\(ref)")
                }

                // Remote `assets://js/lib/<custom>` resolution relative to HTTP entry URL
                if normalized.lowercased().hasPrefix("assets://js/lib/") {
                    if resolved[normalized] == nil {
                        let relPath = String(normalized.dropFirst("assets://js/lib/".count))
                        if entryUrl.lowercased().hasPrefix("http://") || entryUrl.lowercased().hasPrefix("https://") {
                            let remoteUrl = CmsParser.resolveUrl(base: entryUrl, relative: relPath)
                            if let fetched = try? await fetchRemoteModule(url: remoteUrl, parentUrl: entryUrl) {
                                resolved[normalized] = fetched
                                queue.append(normalized)
                            }
                        }
                    }
                    continue
                }

                if isCjs
                    && !ref.hasPrefix(".")
                    && !ref.lowercased().hasPrefix("http://")
                    && !ref.lowercased().hasPrefix("https://")
                    && !ref.lowercased().hasPrefix("pkg://")
                    && !ref.lowercased().hasPrefix("file://")
                    && !ref.lowercased().hasPrefix("assets://")
                {
                    throw MarcoError.unsupportedSite("不支持的 Node 内置模块：\(ref)")
                }

                let resolvedUrl: String
                if ref.hasPrefix("./") || ref.hasPrefix("../") {
                    resolvedUrl = QuickJSBridge.normalizeModuleSpecifier(ref, relativeTo: parent)
                } else if ref.lowercased().hasPrefix("http://")
                    || ref.lowercased().hasPrefix("https://")
                    || ref.lowercased().hasPrefix("pkg://")
                    || ref.lowercased().hasPrefix("file://")
                {
                    resolvedUrl = ref
                } else {
                    continue
                }

                var candidates = [resolvedUrl]
                let lowerClean = (resolvedUrl.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? resolvedUrl).lowercased()
                if isCjs && !lowerClean.hasSuffix(".js") && !lowerClean.hasSuffix(".mjs") && !lowerClean.hasSuffix(".json") {
                    candidates.append("\(resolvedUrl).js")
                    candidates.append("\(resolvedUrl).json")
                    candidates.append("\(resolvedUrl)/index.js")
                }

                if let hit = candidates.first(where: { resolved[$0] != nil }) {
                    queue.append(hit)
                    continue
                }

                if resolvedUrl.lowercased().hasPrefix("http://") || resolvedUrl.lowercased().hasPrefix("https://") {
                    var loadedCandidate: String?
                    for candidate in candidates {
                        if let fetched = try? await fetchRemoteModule(url: candidate, parentUrl: parent) {
                            resolved[candidate] = fetched
                            loadedCandidate = candidate
                            break
                        }
                    }
                    if let hit = loadedCandidate {
                        queue.append(hit)
                    }
                }
            }
        }

        return resolved
    }

    private func fetchRemoteModule(url: String, parentUrl: String) async throws -> String {
        if !site.isEffectivelyPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: url)
        {
            return ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
        }
        let sameOrigin: Bool = {
            guard let u1 = URL(string: CmsParser.normalizeUrl(parentUrl)),
                  let u2 = URL(string: CmsParser.normalizeUrl(url))
            else { return false }
            return u1.scheme?.lowercased() == u2.scheme?.lowercased()
                && u1.host?.lowercased() == u2.host?.lowercased()
                && u1.port == u2.port
        }()
        var headers = sameOrigin ? site.headers : [:]
        let siteUa = site.ua.trimmingCharacters(in: .whitespacesAndNewlines)
        if !siteUa.isEmpty, !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            headers["User-Agent"] = siteUa
        }
        if let fetcher = remoteModuleFetcher {
            let text = try await fetcher(url, headers)
            if !site.isEffectivelyPrivate && NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(url) {
                let overlaid = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                    Data(text.utf8),
                    urlString: url,
                    isPrivate: false
                )
                return String(decoding: overlaid, as: UTF8.self)
            }
            return text
        }
        guard let targetUrl = URL(string: CmsParser.normalizeUrl(url)) else {
            throw MarcoError.invalidFormat("无效的脚本依赖地址：\(url)")
        }
        var request = URLRequest(url: targetUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue(siteUa.isEmpty ? CmsClient.defaultSafariUserAgent : siteUa, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let (rawData, http, _) = try await ResilientHttpClient.shared.send(
            request,
            retryUaFallback: true,
            isPrivate: site.isEffectivelyPrivate
        )
        if !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("脚本模块下载失败（HTTP \(http.statusCode)）")
        }
        if rawData.count > QuickJSBridge.maxHttpResponseBytes {
            throw MarcoError.invalidFormat("脚本模块体积超过 6 MB 上限")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        return ConfigDecoder.decodeText(rawData, contentType: contentType)
    }

    private func buildCommonJsResolutionMap(modules: [String: String]) -> [String: [String: String]] {
        var map: [String: [String: String]] = [:]
        for (parent, source) in modules {
            var entryMap: [String: String] = [parent: parent]
            for ref in JsSourceSyntax.commonJsReferences(source) {
                let resolved = QuickJSBridge.normalizeModuleSpecifier(ref, relativeTo: parent)
                let candidates = [
                    resolved,
                    "\(resolved).js",
                    "\(resolved).json",
                    "\(resolved)/index.js",
                    ref,
                ]
                if let hit = candidates.first(where: { modules[$0] != nil }) {
                    entryMap[ref] = hit
                }
            }
            map[parent] = entryMap
        }
        return map
    }

    private func extractEffectiveExtension() -> (Any, String) {
        let effectiveSite = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: site)
        var rawExt: String
        if let raw = effectiveSite.rawExtension, !raw.isEmpty {
            rawExt = (raw == site.rawExtension && effectiveSite.ext != site.ext) ? effectiveSite.ext : raw
        } else {
            rawExt = effectiveSite.ext
        }
        if effectiveSite.api == "csp_LocalScript.js",
           let data = effectiveSite.ext.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let innerExt = obj["ext"]
        {
            if let s = innerExt as? String {
                rawExt = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
                    intoRawExt: s,
                    isPrivate: effectiveSite.isEffectivelyPrivate
                )
            } else if JSONSerialization.isValidJSONObject(innerExt),
                      let d = try? JSONSerialization.data(withJSONObject: innerExt)
            {
                let innerStr = String(decoding: d, as: UTF8.self)
                rawExt = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
                    intoRawExt: innerStr,
                    isPrivate: effectiveSite.isEffectivelyPrivate
                )
            }
        }
        let trimmed = rawExt.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let parsed = try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(trimmed).utf8))
        {
            return (parsed, rawExt)
        }
        return (rawExt, rawExt)
    }

    // MARK: - Bundled Asset Loading & Virtual ESM Module Registration

    private static func candidateResourceDirectories() -> [(jsHost: URL, catpaw: URL)] {
        var pairs: [(URL, URL)] = []
        var seen = Set<String>()
        func addBase(_ base: URL) {
            let key = base.standardizedFileURL.path
            if seen.insert(key).inserted {
                pairs.append((
                    base.appendingPathComponent("js-host", isDirectory: true),
                    base.appendingPathComponent("catpaw", isDirectory: true)
                ))
            }
        }
        #if SWIFT_PACKAGE
        if let resURL = Bundle.module.resourceURL {
            addBase(resURL)
        }
        #endif
        if let mainRes = Bundle.main.resourceURL {
            addBase(mainRes)
        }
        if let frameworkRes = Bundle(for: JsSourceHost.self).resourceURL {
            addBase(frameworkRes)
        }
        return pairs
    }

    private static func loadBundledAsset(named filename: String, preferCatpaw: Bool = false) -> String? {
        let fm = FileManager.default
        for pair in candidateResourceDirectories() {
            let dirs = preferCatpaw ? [pair.catpaw, pair.jsHost] : [pair.jsHost, pair.catpaw]
            for dir in dirs {
                let fileUrl = dir.appendingPathComponent(filename)
                if fm.fileExists(atPath: fileUrl.path),
                   let text = try? String(contentsOf: fileUrl, encoding: .utf8)
                {
                    return text
                }
            }
        }
        return nil
    }

    private func installRuntimeEnvironment() throws {
        // 1. Load optional DRPYDeps.cheerio from `catpaw/drpy-dependencies.js`
        if let drpyDeps = Self.loadBundledAsset(named: "drpy-dependencies.js", preferCatpaw: true) {
            _ = try? bridge.evaluate(drpyDeps, filename: "drpy-dependencies.js", timeoutSeconds: 10.0)
        }

        // 2. Install `__hostHtml` backed by `DRPYDeps.cheerio` (with lightweight JS HTML fallback)
        _ = try bridge.evaluate(Self.hostHtmlBridgeScript, filename: "marco-host-html.js", timeoutSeconds: 4.0)

        // 3. Load `bootstrap.js` and restore QuickJSBridge's bounded setTimeout/clearTimeout & req
        if let bootstrap = Self.loadBundledAsset(named: "bootstrap.js") {
            _ = try bridge.evaluate(bootstrap, filename: "js-host-bootstrap.js", timeoutSeconds: 4.0)
        }
        _ = try bridge.evaluate(Self.postBootstrapFixupScript, filename: "marco-post-bootstrap.js", timeoutSeconds: 4.0)

        // 4. Load `module-interop.js` (bundled or embedded fallback)
        let interopSrc = Self.loadBundledAsset(named: "module-interop.js") ?? Self.fallbackModuleInteropScript
        _ = try bridge.evaluate(interopSrc, filename: "module-interop.js", timeoutSeconds: 4.0)

        // 5. Install frozen `globalThis.__movieCatvodBridge` for `catvod.mjs`
        let effectiveSiteKey = site.sourceKey.isEmpty
            ? (site.key.isEmpty ? "marco_js" : site.key)
            : site.sourceKey
        let siteKeyJson = Self.jsonEncodedString(effectiveSiteKey)
        let catvodBridgeJs = """
        (function() {
            var siteKey = \(siteKeyJson);
            var closed = false;
            globalThis.__movieCatvodClose = function() { closed = true; };
            globalThis.__movieCatvodBridge = Object.freeze({
                siteKey: siteKey,
                request: function(url, opts) {
                    if (closed) {
                        return Promise.reject(new Error("CatVod source is closed"));
                    }
                    return Promise.resolve().then(function() {
                        return globalThis.req(url, opts || {});
                    });
                },
                proxyUrl: function(params) {
                    var base = globalThis.__proxyAddress || "http://127.0.0.1:0/proxy";
                    var sep = base.indexOf("?") >= 0 ? "&" : "?";
                    var pairs = ["do=js", "siteKey=" + encodeURIComponent(siteKey)];
                    if (params && typeof params === "object") {
                        Object.keys(params).forEach(function(k) {
                            pairs.push(encodeURIComponent(k) + "=" + encodeURIComponent(String(params[k])));
                        });
                    }
                    return base + sep + pairs.join("&");
                }
            });
        })();
        """
        _ = try bridge.evaluate(catvodBridgeJs, filename: "marco-catvod-bridge.js", timeoutSeconds: 4.0)

        // 6. Register all virtual ESM modules in QuickJSBridge
        let cryptoRaw = Self.loadBundledAsset(named: "crypto-js.js") ?? Self.fallbackCryptoShimScript
        let cryptoModuleSrc = """
        const module = { exports: {} };
        let exports = module.exports;
        \(cryptoRaw)
        globalThis.CryptoJS = module.exports;
        globalThis.Crypto = module.exports;
        export const CryptoJS = module.exports;
        export const Crypto = module.exports;
        export default module.exports;
        """
        bridge.registerModule(name: "marco:catvod-crypto", source: cryptoModuleSrc)

        let catvodSrc = Self.loadBundledAsset(named: "catvod.mjs") ?? Self.fallbackCatvodModuleScript
        bridge.registerModule(name: "catvod", source: catvodSrc)

        let lodashSrc = Self.loadBundledAsset(named: "lodash-shim.mjs") ?? Self.fallbackLodashShimScript
        bridge.registerModule(name: "assets://js/lib/lodash-shim.mjs", source: lodashSrc)

        let jsonpathSrc = Self.loadBundledAsset(named: "jsonpath.mjs") ?? Self.fallbackJsonPathShimScript
        bridge.registerModule(name: "assets://js/lib/jsonpath.mjs", source: jsonpathSrc)

        let cheerioSrc = Self.loadBundledAsset(named: "cheerio-bridge.mjs") ?? Self.fallbackCheerioBridgeScript
        bridge.registerModule(name: "assets://js/lib/cheerio-bridge.mjs", source: cheerioSrc)

        let httpShimSrc = Self.loadBundledAsset(named: "http-shim.mjs") ?? Self.fallbackHttpShimScript
        bridge.registerModule(name: "assets://js/lib/http-shim.mjs", source: httpShimSrc)

        let catLibBase = Self.loadBundledAsset(named: "cat-lib.mjs") ?? Self.fallbackCatLibScript
        let combinedCatLib = """
        \(catLibBase)
        export { Spider, net, page, proxyUrl } from 'catvod';
        """
        bridge.registerModule(name: "assets://js/lib/cat.js", source: combinedCatLib)

        let utilsSrc = Self.loadBundledAsset(named: "utils-lib.mjs") ?? Self.fallbackUtilsLibScript
        bridge.registerModule(name: "assets://js/lib/utils-lib.mjs", source: utilsSrc)

        bridge.registerModule(
            name: "assets://js/lib/uri-shim.mjs",
            source: "import { Uri } from 'assets://js/lib/cat.js';\nexport { Uri };\nexport default Uri;\n"
        )
        bridge.registerModule(
            name: "assets://js/lib/jinja-shim.mjs",
            source: "import { jinja2 } from 'assets://js/lib/cheerio-bridge.mjs';\nexport { jinja2 };\nexport default jinja2;\n"
        )

        // 7. Expose standard CatVod/TVBox globals via ESM import so CJS / __jsEvalReturn spiders also see them
        let exposeGlobalsModule = """
        import { Crypto, CryptoJS, _, load, cheerio, jp, jinja2, Uri } from 'assets://js/lib/cat.js';
        globalThis.Crypto = Crypto;
        globalThis.CryptoJS = CryptoJS;
        globalThis._ = _;
        globalThis.load = load;
        globalThis.cheerio = cheerio;
        globalThis.jp = jp;
        globalThis.jinja2 = jinja2;
        globalThis.Uri = Uri;
        """
        _ = try bridge.evaluateModule(exposeGlobalsModule, filename: "marco-expose-globals.mjs", timeoutSeconds: 8.0)

        // 8. Install spider selector & call harness
        _ = try bridge.evaluate(Self.spiderHarnessScript, filename: "marco-spider-harness.js", timeoutSeconds: 4.0)
    }

    private static func jsonEncodedString(_ str: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [str]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2
        {
            return String(arr.dropFirst().dropLast())
        }
        return "\"marco_js\""
    }

    private static func safeIdentifier(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: #"[^A-Za-z0-9._-]"#, with: "_", options: .regularExpression)
        return cleaned.isEmpty ? "spider" : cleaned
    }

    // MARK: - Embedded JS Host Scripts & Fallbacks

    private static let postBootstrapFixupScript = #"""
    (function() {
        if (typeof globalThis.__marcoInstallBoundedTimers === "function") {
            globalThis.__marcoInstallBoundedTimers();
        }
        globalThis.req = function(url, options) {
            var enc = (typeof rule === "object" && rule) ? (rule.encoding || rule["编码"] || "") : "";
            var raw = __hostRequest(String(url || ""), JSON.stringify(options || {}), typeof enc === "string" ? enc : "");
            return JSON.parse(raw);
        };
    })();
    """#

    private static let spiderHarnessScript = #"""
    (function() {
        function initSelected(spider, extVal) {
            globalThis.__movieSpider = spider;
            if (spider && typeof spider.init === "function") {
                return Promise.resolve(spider.init(extVal)).then(function() { return "ok"; });
            }
            return "ok";
        }

        globalThis.__marcoInitEsmSpider = async function(extVal, rawExt) {
            var ns = globalThis.__marcoLastModuleNamespace;
            if (!ns) throw new Error("ES module namespace is unavailable");
            var spider = __movieSelectSpider(ns, { rawExtension: typeof rawExt === "string" ? rawExt : "" });
            return await initSelected(spider, extVal);
        };

        globalThis.__marcoInitCatSpider = async function(extVal, rawExt) {
            if (typeof __jsEvalReturn !== "function") {
                throw new Error("__jsEvalReturn is not defined");
            }
            var spider = __movieSelectSpider(__jsEvalReturn(), {
                preserveInit: true,
                rawExtension: typeof rawExt === "string" ? rawExt : ""
            });
            return await initSelected(spider, extVal);
        };

        globalThis.__marcoInitCjsSpider = async function(entryUrl, modulesMap, resolutionMap, extVal, rawExt) {
            globalThis.__movieModules = modulesMap || {};
            globalThis.__movieResolution = resolutionMap || {};
            var loaded = __movieLoadCommonJS(entryUrl, function(ref, parent) {
                var byParent = globalThis.__movieResolution[parent] || {};
                var name = byParent[ref] || ref;
                if (!Object.prototype.hasOwnProperty.call(globalThis.__movieModules, name)) {
                    throw new Error("Script dependency is unavailable: " + ref);
                }
                return { name: name, source: globalThis.__movieModules[name] };
            });
            var spider = __movieSelectSpider(loaded, { rawExtension: typeof rawExt === "string" ? rawExt : "" });
            return await initSelected(spider, extVal);
        };

        globalThis.__marcoCallSpider = async function(methodName, argsArray) {
            var sp = globalThis.__movieSpider;
            if (!sp) throw new Error("Spider not initialized");
            var args = Array.isArray(argsArray) ? argsArray : [];
            var out;
            if (methodName === "homeContent") {
                var fn = typeof sp.home === "function" ? sp.home : sp.homeContent;
                if (typeof fn !== "function") return JSON.stringify({ class: [], list: [] });
                out = await fn.apply(sp, args);
            } else if (methodName === "homeVideoContent") {
                var fnVod = typeof sp.homeVod === "function" ? sp.homeVod : sp.homeVideoContent;
                if (typeof fnVod !== "function") return JSON.stringify({ list: [] });
                out = await fnVod.apply(sp, args);
            } else if (methodName === "categoryContent") {
                var fnCat = typeof sp.category === "function" ? sp.category : sp.categoryContent;
                if (typeof fnCat !== "function") return JSON.stringify({ list: [] });
                if (fnCat === sp.categoryContent && args.length >= 2) {
                    out = await fnCat.call(sp, args[0], String(args[1] == null ? 1 : args[1]), args[2], args[3] || {});
                } else {
                    out = await fnCat.apply(sp, args);
                }
            } else if (methodName === "detailContent") {
                var idsArg = Array.isArray(args[0]) ? args[0] : [args[0]];
                if (typeof sp.detail === "function" && (idsArg.length <= 1 || typeof sp.detailContent !== "function")) {
                    out = await sp.detail.call(sp, idsArg.length > 0 ? idsArg[0] : "");
                } else if (typeof sp.detailContent === "function") {
                    out = await sp.detailContent.call(sp, idsArg);
                } else {
                    return JSON.stringify({ list: [] });
                }
            } else if (methodName === "searchContent") {
                var fnSearch = typeof sp.search === "function" ? sp.search : sp.searchContent;
                if (typeof fnSearch !== "function") return JSON.stringify({ list: [] });
                if (fnSearch === sp.searchContent && args.length >= 3) {
                    out = await fnSearch.call(sp, args[0], Boolean(args[1]), String(args[2] == null ? 1 : args[2]));
                } else {
                    out = await fnSearch.apply(sp, args);
                }
            } else if (methodName === "playerContent") {
                var fnPlay = typeof sp.play === "function" ? sp.play : sp.playerContent;
                if (typeof fnPlay !== "function") return JSON.stringify({});
                out = await fnPlay.apply(sp, args);
            } else {
                var directFn = sp[methodName];
                if (typeof directFn !== "function") return JSON.stringify({});
                out = await directFn.apply(sp, args);
            }
            if (out == null) return "";
            return typeof out === "string" ? out : JSON.stringify(out);
        };

        globalThis.__marcoDestroySpider = function() {
            if (typeof globalThis.__movieCatvodClose === "function") {
                try { globalThis.__movieCatvodClose(); } catch (_) {}
            }
            var sp = globalThis.__movieSpider;
            if (sp && typeof sp.destroy === "function") {
                try { sp.destroy(); } catch (_) {}
            }
            return "ok";
        };
    })();
    """#

    private static let hostHtmlBridgeScript = #"""
    (function() {
        function unescapeHtml(str) {
            return String(str || "")
                .replace(/&nbsp;/gi, " ")
                .replace(/&amp;/g, "&")
                .replace(/&lt;/g, "<")
                .replace(/&gt;/g, ">")
                .replace(/&quot;/g, '"')
                .replace(/&#39;|&apos;/g, "'");
        }
        function stripTags(str) {
            return unescapeHtml(String(str || "").replace(/<[^>]*>/g, " ")).replace(/\s+/g, " ").trim();
        }
        function applyEqFilter(list, rawStep) {
            var step = rawStep;
            var eqMatch = /:eq\((-?\d+)\)\s*$/.exec(step);
            if (eqMatch) {
                return { sel: step.slice(0, eqMatch.index).trim(), eq: parseInt(eqMatch[1], 10) };
            }
            return { sel: step.trim(), eq: null };
        }

        function evalCheerioSingle($, expr, many) {
            var parts = String(expr || "").split("&&").map(function(p) { return p.trim(); });
            var end = many ? parts.length : Math.max(0, parts.length - 1);
            var selected = $.root();
            for (var i = 0; i < end; i++) {
                var rawStep = parts[i];
                if (!rawStep || rawStep === "*") continue;
                var cuts = rawStep.split("--");
                var mainRaw = cuts.shift().trim();
                var parsed = applyEqFilter(selected, mainRaw);
                if (parsed.sel && parsed.sel !== "*") {
                    selected = selected.find(parsed.sel);
                }
                if (parsed.eq !== null) {
                    var idx = parsed.eq < 0 ? selected.length + parsed.eq : parsed.eq;
                    selected = idx >= 0 && idx < selected.length ? selected.eq(idx) : selected.slice(0, 0);
                }
                if (cuts.length && selected.length) {
                    selected = selected.clone();
                    for (var c = 0; c < cuts.length; c++) {
                        var cutSel = cuts[c].trim();
                        if (cutSel) selected.find(cutSel).remove();
                    }
                }
                if (!selected.length) break;
                if (!many && selected.length > 1) {
                    selected = selected.first();
                }
            }
            if (many) {
                return JSON.stringify(selected.toArray().map(function(node) { return $.html(node); }));
            }
            if (!selected.length) return "";
            var first = selected.first();
            var attr = parts.length === 0 ? "Text" : parts[parts.length - 1];
            if (!attr || attr === "Text" || attr === "text") return first.text().trim();
            if (attr === "Html" || attr === "html") return first.html() || "";
            return first.attr(attr) || "";
        }

        function fallbackExtractTags(html, selector) {
            var sel = String(selector || "").trim();
            if (!sel || sel === "*") return [html];
            var eqMatch = /:eq\((-?\d+)\)\s*$/.exec(sel);
            var eqIndex = null;
            if (eqMatch) {
                eqIndex = parseInt(eqMatch[1], 10);
                sel = sel.slice(0, eqMatch.index).trim();
            }
            var tagMatch = /^([a-zA-Z][a-zA-Z0-9:-]*)?/.exec(sel);
            var tag = (tagMatch && tagMatch[1]) ? tagMatch[1].toLowerCase() : "";
            var idMatch = /#([a-zA-Z0-9_-]+)/.exec(sel);
            var targetId = idMatch ? idMatch[1] : null;
            var classNames = [];
            sel.replace(/\.([a-zA-Z0-9_-]+)/g, function(_, cls) { classNames.push(cls); return ""; });
            var re = tag
                ? new RegExp("<" + tag + "\\b[^>]*>(?:[\\s\\S]*?<\\/" + tag + ">)?", "gi")
                : /<([a-zA-Z][a-zA-Z0-9:-]*)\b[^>]*>(?:[\s\S]*?<\/\1>)?/gi;
            var results = [];
            var m;
            while ((m = re.exec(html)) !== null) {
                var frag = m[0];
                var openTag = frag.slice(0, frag.indexOf(">") + 1);
                if (targetId) {
                    var idRe = new RegExp("\\bid\\s*=\\s*[\"']?" + targetId + "[\"']?(?:\\s|>)", "i");
                    if (!idRe.test(openTag)) continue;
                }
                var classOk = true;
                for (var ci = 0; ci < classNames.length; ci++) {
                    var cRe = new RegExp("\\bclass\\s*=\\s*[\"'][^\"']*\\b" + classNames[ci] + "\\b", "i");
                    if (!cRe.test(openTag)) { classOk = false; break; }
                }
                if (!classOk) continue;
                results.push(frag);
            }
            if (eqIndex !== null) {
                var idx = eqIndex < 0 ? results.length + eqIndex : eqIndex;
                return idx >= 0 && idx < results.length ? [results[idx]] : [];
            }
            return results;
        }

        function evalFallbackSingle(html, expr, many) {
            var parts = String(expr || "").split("&&").map(function(p) { return p.trim(); });
            var end = many ? parts.length : Math.max(0, parts.length - 1);
            var nodes = [String(html || "")];
            for (var i = 0; i < end; i++) {
                var step = parts[i].split("--")[0].trim();
                if (!step || step === "*") continue;
                var next = [];
                for (var n = 0; n < nodes.length; n++) {
                    var found = fallbackExtractTags(nodes[n], step);
                    for (var f = 0; f < found.length; f++) next.push(found[f]);
                }
                nodes = next;
                if (!nodes.length) break;
                if (!many && nodes.length > 1) nodes = [nodes[0]];
            }
            if (many) return JSON.stringify(nodes);
            if (!nodes.length) return "";
            var frag = nodes[0];
            var field = parts.length === 0 ? "Text" : parts[parts.length - 1];
            if (!field || field === "Text" || field === "text") return stripTags(frag);
            if (field === "Html" || field === "html") {
                var openEnd = frag.indexOf(">");
                var closeStart = frag.lastIndexOf("</");
                return (openEnd >= 0 && closeStart > openEnd) ? frag.slice(openEnd + 1, closeStart) : frag;
            }
            var attrRe = new RegExp("\\b" + field.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", "i");
            var am = attrRe.exec(frag.slice(0, frag.indexOf(">") + 1));
            return am ? unescapeHtml(am[1] || am[2] || am[3] || "") : "";
        }

        globalThis.__hostHtml = function(a, b, c, d) {
            var html, selector, mode;
            if (arguments.length >= 4) {
                html = String(b == null ? "" : b);
                selector = String(c == null ? "" : c);
                mode = String(d || a || "one");
            } else {
                html = String(a == null ? "" : a);
                selector = String(b == null ? "" : b);
                mode = String(c || "one");
            }
            var many = mode === "many" || mode === "pdfa" || mode === "pdfl";
            if (!selector.trim()) return many ? "[]" : "";
            var alts = selector.split("||");
            var hasCheerio = typeof DRPYDeps === "object" && DRPYDeps && DRPYDeps.cheerio && typeof DRPYDeps.cheerio.load === "function";
            var $ = hasCheerio ? DRPYDeps.cheerio.load(html) : null;
            for (var i = 0; i < alts.length; i++) {
                var alt = alts[i].trim();
                if (!alt) continue;
                try {
                    var res = hasCheerio ? evalCheerioSingle($, alt, many) : evalFallbackSingle(html, alt, many);
                    if (many) {
                        if (res && res !== "[]") return res;
                    } else if (res) {
                        return res;
                    }
                } catch (_) {}
            }
            return many ? "[]" : "";
        };
    })();
    """#

    private static let fallbackModuleInteropScript = #"""
    globalThis.__movieLoadCommonJS = function(entry, load) {
        const cache = Object.create(null);
        function requireFrom(reference, parent) {
            if (typeof reference !== "string") throw new Error("require() expects a static module name");
            const record = load(reference, parent);
            if (!record || typeof record.name !== "string" || typeof record.source !== "string")
                throw new Error("Script dependency is unavailable: " + reference);
            if (cache[record.name]) return cache[record.name].exports;
            const module = { exports: {} };
            cache[record.name] = module;
            try {
                if (/\.json(?:[?#].*)?$/.test(record.name)) {
                    module.exports = JSON.parse(record.source);
                } else {
                    const directory = record.name.substring(0, record.name.lastIndexOf("/"));
                    const code = record.source.replace(/^#![^\n]*(?:\n|$)/, "");
                    const run = new Function("module", "exports", "require", "__filename", "__dirname", code);
                    run.call(module.exports, module, module.exports,
                        function(name) { return requireFrom(name, record.name); }, record.name, directory);
                }
                return module.exports;
            } catch (error) {
                delete cache[record.name];
                throw error;
            }
        }
        return requireFrom(entry, entry);
    };
    globalThis.__movieSelectSpider = function(module, options = {}) {
        let spider = module && module.default != null ? module.default : module;
        if (module && module.default == null && typeof module.__jsEvalReturn === "function") {
            spider = module.__jsEvalReturn();
            options = Object.assign({}, options, { preserveInit: true });
        }
        if (!spider || (typeof spider !== "object" && typeof spider !== "function"))
            throw new Error("Script has no Spider export");
        const aliases = {
            home: ["homeContent", args => args],
            homeVod: ["homeVideoContent", args => args],
            category: ["categoryContent", args => [args[0], String(args[1] == null ? 1 : args[1]), args[2], args[3]]],
            detail: ["detailContent", args => [Array.isArray(args[0]) ? args[0] : [args[0]]]],
            search: ["searchContent", args => [args[0], args[1], String(args[2] == null ? 1 : args[2])]],
            play: ["playerContent", args => args]
        };
        const shortNames = Object.keys(aliases);
        const longNames = shortNames.map(name => aliases[name][0]);
        const methods = [...shortNames, ...longNames, "init", "proxy", "action",
            "getRule", "liveContent", "manualVideoCheck", "isVideoFormat", "destroy"];
        if (typeof spider === "function" &&
            !methods.some(name => typeof spider[name] === "function") &&
            (/^\s*class\b/.test(Function.prototype.toString.call(spider)) ||
             (spider.prototype && methods.some(name => typeof spider.prototype[name] === "function")))) {
            spider = new spider();
        }
        const fullOnly = !shortNames.some(name => typeof spider[name] === "function") &&
            [...longNames, "liveContent"].some(name => typeof spider[name] === "function");
        const missing = shortNames.filter(name => spider[name] == null &&
            typeof spider[aliases[name][0]] === "function");
        if (!missing.length && !(fullOnly && !options.preserveInit && typeof spider.init === "function")) return spider;
        const facade = Object.create(spider);
        for (const name of methods) {
            if (typeof spider[name] !== "function") continue;
            Object.defineProperty(facade, name, {
                value: function(...args) {
                    if (name === "init" && fullOnly && !options.preserveInit) {
                        const ext = typeof options.rawExtension === "string" ? options.rawExtension : args[0];
                        args[0] = typeof ext === "string" ? ext : ext == null ? "" : JSON.stringify(ext);
                    }
                    return spider[name].apply(spider, args);
                },
                enumerable: true
            });
        }
        for (const name of missing) {
            const [target, adapt] = aliases[name];
            Object.defineProperty(facade, name, {
                value: function(...args) { return spider[target].apply(spider, adapt(args)); },
                enumerable: true
            });
        }
        return facade;
    };
    """#

    private static let fallbackCryptoShimScript = #"""
    module.exports = {
        enc: {
            Utf8: {
                parse: function(s) { return { _str: String(s || "") }; },
                stringify: function(w) { return w && w._str != null ? w._str : ""; }
            },
            Base64: {
                parse: function(s) { return { _str: atob(String(s || "")) }; },
                stringify: function(w) { return btoa(w && w._str != null ? w._str : ""); }
            }
        }
    };
    """#

    private static let fallbackCatvodModuleScript = #"""
    const bridge = globalThis.__movieCatvodBridge;
    export const net = Object.freeze({
        async req(url, options = {}) { return await bridge.request(url, options); },
        async json(url, options = {}) {
            const res = await bridge.request(url, options);
            return JSON.parse(res.content || "{}");
        }
    });
    export function proxyUrl(params = {}) { return bridge.proxyUrl(params); }
    export function page(items, pg, limit, total) {
        const p = Math.max(1, Number(pg) || 1);
        const t = total == null ? items.length : total;
        const sliced = total == null ? items.slice((p - 1) * limit, p * limit) : items;
        return { list: sliced, page: p, pagecount: Math.max(1, Math.ceil(t / limit)), limit, total: t };
    }
    export class Spider {
        constructor() { this.siteKey = bridge.siteKey; this.net = net; }
        init() {}
        homeContent() { return { class: [] }; }
        homeVideoContent() { return { list: [] }; }
        categoryContent() { return { list: [] }; }
        detailContent() { return { list: [] }; }
        searchContent() { return { list: [] }; }
        playerContent() { return {}; }
        destroy() {}
    }
    """#

    private static let fallbackLodashShimScript = #"""
    export function _(v) { return v; }
    _.isEmpty = function(v) { return v == null || (Array.isArray(v) || typeof v === "string" ? v.length === 0 : Object.keys(v).length === 0); };
    _.each = function(col, fn) { if (Array.isArray(col)) col.forEach(fn); else if (col) Object.keys(col).forEach(k => fn(col[k], k)); };
    _.map = function(col, fn) { return Array.isArray(col) ? col.map(fn) : []; };
    _.filter = function(col, fn) { return Array.isArray(col) ? col.filter(fn) : []; };
    _.find = function(col, fn) { return Array.isArray(col) ? col.find(fn) : undefined; };
    _.uniq = function(arr) { return Array.from(new Set(arr || [])); };
    _.get = function(obj, path, def) {
        var keys = Array.isArray(path) ? path : String(path || "").split(".");
        var cur = obj;
        for (var i = 0; i < keys.length; i++) {
            if (cur == null) return def;
            cur = cur[keys[i]];
        }
        return cur === undefined ? def : cur;
    };
    export default _;
    """#

    private static let fallbackJsonPathShimScript = #"""
    export function JSONPath(opts) {
        var json = opts && opts.json;
        var path = String((opts && opts.path) || "").replace(/^\$\.?/, "");
        if (!path) return [json];
        var parts = path.split(".");
        var cur = json;
        for (var i = 0; i < parts.length; i++) {
            if (cur == null) return [];
            cur = cur[parts[i]];
        }
        return cur === undefined ? [] : [cur];
    }
    """#

    private static let fallbackCheerioBridgeScript = #"""
    import { JSONPath } from 'assets://js/lib/jsonpath.mjs';
    export function load(html) {
        var docHtml = String(html == null ? "" : html);
        function wrap(frags) {
            var items = Array.isArray(frags) ? frags.map(f => typeof f === "string" ? f : (f && f.__outerHtml) || "").filter(Boolean) : [];
            var col = items.map(f => ({ __outerHtml: f }));
            var api = {
                length: col.length,
                toArray() { return col.slice(); },
                get(i) { return i == null ? col.slice() : col[i]; },
                eq(i) { var idx = i < 0 ? col.length + i : i; return wrap(idx >= 0 && idx < items.length ? [items[idx]] : []); },
                first() { return api.eq(0); },
                last() { return api.eq(col.length - 1); },
                each(fn) { for (var i = 0; i < col.length; i++) { if (fn.call(col[i], i, col[i]) === false) break; } return api; },
                find(sel) {
                    var out = [];
                    for (var i = 0; i < items.length; i++) {
                        try { out.push(...JSON.parse(globalThis.__hostHtml(items[i], String(sel), "many"))); } catch (_) {}
                    }
                    return wrap(out);
                },
                text() { return items.map(f => globalThis.__hostHtml(f, "Text", "one")).join(""); },
                html() { return items.length ? globalThis.__hostHtml(items[0], "*&&Html", "one") : ""; },
                attr(name) { return items.length && name ? globalThis.__hostHtml(items[0], "*&&" + name, "one") : undefined; }
            };
            for (var i = 0; i < col.length; i++) api[i] = col[i];
            return api;
        }
        function $(sel) {
            if (!sel) return wrap([]);
            if (typeof sel === "object" && typeof sel.__outerHtml === "string") return wrap([sel.__outerHtml]);
            try { return wrap(JSON.parse(globalThis.__hostHtml(docHtml, String(sel), "many"))); } catch (_) { return wrap([]); }
        }
        $.html = () => docHtml;
        $.text = () => globalThis.__hostHtml(docHtml, "Text", "one");
        $.load = load;
        return $;
    }
    export function jp(path, json) { return JSONPath({ path, json, wrap: true }); }
    export function jinja2(tpl, values) {
        return String(tpl || "").replace(/\{\{\s*([A-Za-z0-9_.$]+)\s*\}\}/g, function(_, key) {
            var cur = values;
            var parts = key.split(".");
            for (var i = 0; i < parts.length; i++) { if (cur == null) return ""; cur = cur[parts[i]]; }
            return cur == null ? "" : String(cur);
        });
    }
    export default { load, jp, jinja2 };
    """#

    private static let fallbackHttpShimScript = #"""
    export async function req(url, options = {}) { return globalThis.req(url, options || {}); }
    export async function get(url, headers = {}, options = {}) { return req(url, { ...options, method: "GET", headers: { ...(options.headers || {}), ...headers } }); }
    export async function post(url, data, headers = {}, options = {}) {
        const payload = typeof data === "string" ? { body: data } : { data: data || {} };
        return req(url, { ...options, method: "POST", headers: { ...(options.headers || {}), ...headers }, ...payload });
    }
    export async function json(url, options = {}) {
        const res = await req(url, options);
        return res && typeof res.content === "string" && res.content.trim() ? JSON.parse(res.content) : {};
    }
    export const net = { req, get, post, json };
    export default net;
    """#

    private static let fallbackCatLibScript = #"""
    import CryptoImpl from 'marco:catvod-crypto';
    import _ from 'assets://js/lib/lodash-shim.mjs';
    import { load, jp, jinja2 } from 'assets://js/lib/cheerio-bridge.mjs';
    export const Crypto = globalThis.CryptoJS || CryptoImpl;
    export const CryptoJS = Crypto;
    export { _, load, jp, jinja2 };
    export const cheerio = { load, jp, jinja2 };
    export class Uri {
        constructor(raw = "") { this._raw = String(raw || ""); }
        toString() { return this._raw; }
    }
    export function md5X(text) { return Crypto.MD5 ? Crypto.MD5(String(text ?? "")).toString() : ""; }
    export function sha256X(text) { return Crypto.SHA256 ? Crypto.SHA256(String(text ?? "")).toString() : ""; }
    export default { Crypto, CryptoJS, _, load, cheerio, jp, jinja2, Uri, md5X, sha256X };
    """#

    private static let fallbackUtilsLibScript = #"""
    import { Crypto, CryptoJS, _, load, cheerio, jp, jinja2, Uri, md5X, sha256X } from 'assets://js/lib/cat.js';
    export { Crypto, CryptoJS, _, load, cheerio, jp, jinja2, Uri, md5X, sha256X };
    export function base64Encode(text = "") { return btoa(String(text)); }
    export function base64Decode(encoded = "") { return atob(String(encoded)); }
    export function urlJoin(base = "", part = "") { return globalThis.joinUrl(base, part); }
    export const joinUrl = urlJoin;
    export default { Crypto, CryptoJS, _, load, cheerio, jp, jinja2, Uri, md5X, sha256X, base64Encode, base64Decode, urlJoin, joinUrl };
    """#
}
