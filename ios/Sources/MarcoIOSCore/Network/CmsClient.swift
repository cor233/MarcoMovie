// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

public struct SiteHomePayload: Sendable {
    public var categories: [CmsCategory]
    public var listing: CmsListing
    public var filters: [String: [CmsFilterGroup]]

    public init(
        categories: [CmsCategory],
        listing: CmsListing,
        filters: [String: [CmsFilterGroup]] = [:]
    ) {
        self.categories = categories
        self.listing = listing
        self.filters = filters.isEmpty ? listing.filters : filters
    }
}

public struct ResolvedSubscriptionInput: Sendable {
    public var rawContent: String
    public var origin: String
    public var warehouseUrl: String
    public var activeDepotUrl: String
    public var activeDepotName: String
    public var depots: [CmsDepot]
    public var config: CmsConfig

    public init(
        rawContent: String,
        origin: String,
        warehouseUrl: String = "",
        activeDepotUrl: String = "",
        activeDepotName: String = "",
        depots: [CmsDepot] = [],
        config: CmsConfig
    ) {
        self.rawContent = rawContent
        self.origin = origin
        self.warehouseUrl = warehouseUrl
        self.activeDepotUrl = activeDepotUrl
        self.activeDepotName = activeDepotName
        self.depots = depots
        self.config = config
    }
}

public typealias WebSnifferCallback = @Sendable (
    _ url: String,
    _ headers: [String: String],
    _ rules: [CmsSniffRule],
    _ ads: [String],
    _ timeoutMs: Int
) async -> (url: String, headers: [String: String])?

/// Thread-safe EWMA latency and failure-streak tracker used to rank fast, healthy CMS sites first.
public final class SiteLatencyTracker: @unchecked Sendable {
    public static let shared = SiteLatencyTracker()

    public static let defaultNeutralScoreMs: Double = 1200.0
    public static let failurePenaltyStepMs: Double = 2500.0
    private static let ewmaAlpha: Double = 0.35
    private static let maxTrackedSites: Int = 512

    private struct Entry {
        var ewmaMs: Double
        var successCount: Int
        var failureCount: Int
        var failureStreak: Int
        var lastUpdatedAt: TimeInterval
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init() {}

    public func record(siteKey: String, latencyMs: Double, succeeded: Bool) {
        let key = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        let clampedMs = max(0.0, min(latencyMs, 30_000.0))
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }

        if var existing = entries[key] {
            if succeeded {
                if existing.successCount == 0 {
                    existing.ewmaMs = clampedMs
                } else {
                    existing.ewmaMs = (Self.ewmaAlpha * clampedMs) + ((1.0 - Self.ewmaAlpha) * existing.ewmaMs)
                }
                existing.successCount += 1
                existing.failureStreak = 0
            } else {
                existing.failureCount += 1
                existing.failureStreak += 1
                if existing.successCount == 0 {
                    existing.ewmaMs = max(Self.defaultNeutralScoreMs, max(existing.ewmaMs, clampedMs))
                }
            }
            existing.lastUpdatedAt = now
            entries[key] = existing
            return
        }

        if entries.count >= Self.maxTrackedSites,
           let oldestKey = entries.min(by: { $0.value.lastUpdatedAt < $1.value.lastUpdatedAt })?.key
        {
            entries.removeValue(forKey: oldestKey)
        }

        if succeeded {
            entries[key] = Entry(
                ewmaMs: clampedMs,
                successCount: 1,
                failureCount: 0,
                failureStreak: 0,
                lastUpdatedAt: now
            )
        } else {
            entries[key] = Entry(
                ewmaMs: max(Self.defaultNeutralScoreMs, clampedMs),
                successCount: 0,
                failureCount: 1,
                failureStreak: 1,
                lastUpdatedAt: now
            )
        }
    }

    public func score(for siteKey: String) -> Double {
        let key = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return Self.defaultNeutralScoreMs }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else {
            return Self.defaultNeutralScoreMs
        }
        let streakCap = min(entry.failureStreak, 3)
        let penalty = Self.failurePenaltyStepMs * Double(streakCap)
        return entry.ewmaMs + penalty
    }

    public func sortBySpeed(_ sites: [CmsSite], pinnedKeys: Set<String> = []) -> [CmsSite] {
        guard sites.count > 1 else { return sites }

        lock.lock()
        var scoreByKey: [String: Double] = [:]
        scoreByKey.reserveCapacity(sites.count)
        for site in sites where scoreByKey[site.key] == nil {
            if let entry = entries[site.key] {
                let streakCap = min(entry.failureStreak, 3)
                let penalty = Self.failurePenaltyStepMs * Double(streakCap)
                scoreByKey[site.key] = entry.ewmaMs + penalty
            } else {
                scoreByKey[site.key] = Self.defaultNeutralScoreMs
            }
        }
        lock.unlock()

        let indexed = Array(sites.enumerated())
        let sorted = indexed.sorted { lhs, rhs in
            let lhsPinned = pinnedKeys.contains(lhs.element.key)
            let rhsPinned = pinnedKeys.contains(rhs.element.key)
            if lhsPinned != rhsPinned {
                return lhsPinned && !rhsPinned
            }
            let lhsScore = scoreByKey[lhs.element.key] ?? Self.defaultNeutralScoreMs
            let rhsScore = scoreByKey[rhs.element.key] ?? Self.defaultNeutralScoreMs
            if abs(lhsScore - rhsScore) > 0.0001 {
                return lhsScore < rhsScore
            }
            return lhs.offset < rhs.offset
        }
        return sorted.map(\.element)
    }

    public func reset() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

public struct CrossSiteRaceResult: Sendable {
    public let site: CmsSite
    public let detail: CmsVideo
    public let matchedCandidates: [WorkSourceRef]
    public let isFirstHit: Bool

    public init(
        site: CmsSite,
        detail: CmsVideo,
        matchedCandidates: [WorkSourceRef] = [],
        isFirstHit: Bool = false
    ) {
        self.site = site
        self.detail = detail
        self.matchedCandidates = matchedCandidates
        self.isFirstHit = isFirstHit
    }
}

private struct CachedDetailEntry: Sendable {
    let video: CmsVideo
    let storedAt: Date
}

/// Unified async HTTP & script-runtime CMS client for iOS 14+ and macOS 13+.
/// Dispatches standard MacCMS JSON/XML/Type-4/M3U_VOD, CspBridge built-ins, QuickJS, DRPY2/Guard,
/// CspRuleEngines, WoggSource, WoggNetdiskSource, CPython (`PythonSourceHost`), CatPaw (`CatpawSourceHost`),
/// SpiderPluginRegistry & BYO Spider Gateway (`SpiderGatewayClient`), External Media Libraries,
/// Blu-ray ISO proxies, Headless Web Sniffer callbacks, and unified 5-drive Cloud Share expansion.
public final class CmsClient: @unchecked Sendable {
    public typealias WebSnifferCallback = @Sendable (
        _ url: String,
        _ headers: [String: String],
        _ rules: [CmsSniffRule],
        _ ads: [String],
        _ timeoutMs: Int
    ) async -> (url: String, headers: [String: String])?

    /// Canonical TVBox Android client User-Agent required by UA-gated multi-depot gateways (e.g. `/dc`).
    public static let tvBoxUserAgent = "okhttp/3.15"
    public static let fallbackOkHttpUserAgent = "okhttp/4.12.0"
    public static let defaultSafariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let fallbackChromeUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    public static let checksumDownloadTimeoutSeconds: TimeInterval = 25.0
    public static let catpawInstallTimeoutSeconds: TimeInterval = 30.0

    private static let detailCacheTTL: TimeInterval = 300.0
    private static let detailEmptyCacheTTL: TimeInterval = 120.0
    private static let detailCacheLimit = 48
    private static let maxExpandedSharesPerDetail = 10
    private static let maxShareExpansionConcurrency = 4
    private static let shareExpansionTimeoutSeconds: TimeInterval = 18.0

    public let latencyTracker: SiteLatencyTracker

    private let sessionLock = NSLock()
    private let customSessionInjected: Bool
    private var sessionStorage: URLSession
    private var session: URLSession {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        return sessionStorage
    }
    private let timeoutSeconds: TimeInterval
    private let resilientClient: ResilientHttpClient
    private let cloudShareClient: CloudShareClient
    private let cspBridge: CspBridge
    private let woggSource: WoggSource
    private let woggNetdiskSource: WoggNetdiskSource
    private let appGetClient: AppGetNativeClient
    private let netdiskSearchSource: NetdiskSearchSource
    private let htmlFallbackSource: MacCmsHtmlFallbackSource
    private let jarFallbackLock = NSLock()
    private var jarFallbackRouteBySite: [String: CachedJarFallbackRoute] = [:]
    private let jsHostLock = NSLock()
    private var jsHostsBySiteKey: [String: JsSourceHost] = [:]
    private var drpyHostsBySiteKey: [String: DrpySourceHost] = [:]
    private var inFlightScriptHostTasks: [String: (extFingerprint: String, token: UUID, task: Task<ScriptHost, Error>)] = [:]
    private var pythonSourceBySiteKey: [String: String] = [:]
    private let detailCacheLock = NSLock()
    private var detailCache: [String: CachedDetailEntry] = [:]
    private var detailCacheOrder: [String] = []
    private var detailEmptyCache: [String: Date] = [:]
    private var detailPendingRetryCache: [String: Date] = [:]
    private var detailShareEpisodeCache: [String: [CmsEpisode]] = [:]
    private let snifferLock = NSLock()
    private var webSniffer: WebSnifferCallback?
    private let isoLeaseLock = NSLock()
    private var activeIsoLeases: [String: BlurayIsoLease] = [:]
    private let netdiskResolver: NetdiskShareResolver
    private let pythonHost: PythonSourceHost
    private let catpawHost: CatpawSourceHost
    private let gatewayClient: SpiderGatewayClient
    private let networkCoordinator: NetworkPathTransitionCoordinator
    private var networkTransitionToken: UUID?

    private static func makeEphemeralSession(timeoutSeconds: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds * 2
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    public init(
        timeoutSeconds: TimeInterval = 8.0,
        session: URLSession? = nil,
        pythonHost: PythonSourceHost = .shared,
        catpawHost: CatpawSourceHost = .shared,
        gatewayClient: SpiderGatewayClient? = nil,
        cloudShareClient: CloudShareClient? = nil,
        latencyTracker: SiteLatencyTracker = .shared,
        networkCoordinator: NetworkPathTransitionCoordinator = .shared
    ) {
        self.latencyTracker = latencyTracker
        self.timeoutSeconds = timeoutSeconds
        self.networkCoordinator = networkCoordinator
        let effectiveSession: URLSession
        if let session = session {
            effectiveSession = session
            self.customSessionInjected = ResilientHttpClient.hasCustomUrlProtocol(session) || session.delegate != nil
        } else {
            effectiveSession = Self.makeEphemeralSession(timeoutSeconds: timeoutSeconds)
            self.customSessionInjected = false
        }
        self.sessionStorage = effectiveSession
        let resilient = ResilientHttpClient(
            session: session,
            requestTimeout: timeoutSeconds,
            resourceTimeout: timeoutSeconds * 2,
            networkCoordinator: networkCoordinator
        )
        self.resilientClient = resilient
        let shareClient = cloudShareClient ?? CloudShareClient(httpClient: resilient)
        self.cloudShareClient = shareClient
        self.netdiskResolver = NetdiskShareResolver(cloudShareClient: shareClient)
        self.cspBridge = CspBridge(httpClient: resilient)
        self.woggSource = WoggSource(httpClient: resilient, cloudShareClient: shareClient)
        self.woggNetdiskSource = WoggNetdiskSource(httpClient: resilient)
        self.appGetClient = AppGetNativeClient(httpClient: resilient)
        self.netdiskSearchSource = NetdiskSearchSource(httpClient: resilient)
        self.htmlFallbackSource = MacCmsHtmlFallbackSource(httpClient: resilient)
        self.pythonHost = pythonHost
        self.catpawHost = catpawHost
        self.gatewayClient = gatewayClient ?? SpiderGatewayClient(session: session)

        self.networkTransitionToken = networkCoordinator.registerTransitionHandler { [weak self] _ in
            self?.resetNetworkConnectionsAndPools(drainScriptHosts: false)
        }
    }

    deinit {
        if let token = networkTransitionToken {
            networkCoordinator.unregisterTransitionHandler(token)
        }
        if !customSessionInjected {
            sessionLock.lock()
            let owned = sessionStorage
            sessionLock.unlock()
            owned.marcoCancelTasksAndGracefullyInvalidate()
        }
        revokeAllBlurayIsoLeases()
    }

    public var sessionIdentityForTesting: ObjectIdentifier {
        ObjectIdentifier(session)
    }

    public var resilientClientGenerationForTesting: UInt64 {
        resilientClient.currentSessionGeneration
    }

    /// Immediately rotates internal `URLSession` pools (`CmsClient`, `ResilientHttpClient`,
    /// `SpiderGatewayClient`) using graceful `getAllTasks` cancellation + delayed invalidation.
    /// On VPN transitions (`drainScriptHosts == false`), active JS / DRPY QuickJS VMs are kept
    /// alive — only in-flight opIds are cancelled and their URLSession pools rotated — preventing
    /// mid-evaluation QuickJS teardown crashes. CatPaw and Python hosts own their own coalesced
    /// network-transition handlers so they are not reset twice.
    public func resetNetworkConnectionsAndPools(drainScriptHosts: Bool = false) {
        resilientClient.rotateSessionsOnNetworkTransition()
        gatewayClient.rotateNetworkSession()

        if !customSessionInjected {
            sessionLock.lock()
            let oldSession = sessionStorage
            sessionStorage = Self.makeEphemeralSession(timeoutSeconds: timeoutSeconds)
            sessionLock.unlock()
            oldSession.marcoCancelTasksAndGracefullyInvalidate()
        }

        if drainScriptHosts {
            abortInFlightScriptHosts(resetRuntimePools: false)
        } else {
            cancelInFlightScriptOperationsAndRotateSessions()
        }
    }

    /// Cancels in-flight QuickJS / DRPY operations and rotates each active host's `URLSession` pool
    /// without evicting or destroying the live QuickJS runtime.
    public func cancelInFlightScriptOperationsAndRotateSessions() {
        jsHostLock.lock()
        let jsHosts = Array(jsHostsBySiteKey.values)
        let drpyHosts = Array(drpyHostsBySiteKey.values)
        let inFlightTasks = inFlightScriptHostTasks.values.map(\.task)
        jsHostLock.unlock()

        for task in inFlightTasks {
            task.cancel()
        }
        for host in jsHosts {
            host.cancelInFlightOperationsAndRotateSessions()
        }
        for host in drpyHosts {
            host.cancelInFlightOperationsAndRotateSessions()
        }
    }

    /// Immediately aborts active QuickJS / DRPY hosts & in-flight script host tasks
    /// without blocking the caller, optionally resetting CatPaw & Python runtime pools.
    public func abortInFlightScriptHosts(resetRuntimePools: Bool = false) {
        jsHostLock.lock()
        let jsHosts = Array(jsHostsBySiteKey.values)
        let drpyHosts = Array(drpyHostsBySiteKey.values)
        let inFlightTasks = inFlightScriptHostTasks.values.map(\.task)
        jsHostsBySiteKey.removeAll()
        drpyHostsBySiteKey.removeAll()
        inFlightScriptHostTasks.removeAll()
        pythonSourceBySiteKey.removeAll()
        jsHostLock.unlock()

        for task in inFlightTasks {
            task.cancel()
        }
        for host in jsHosts {
            host.signalImmediateAbort()
        }
        for host in drpyHosts {
            host.signalImmediateAbort()
        }
        DispatchQueue.global(qos: .utility).async {
            for host in jsHosts {
                host.close()
            }
            for host in drpyHosts {
                host.close()
            }
        }
        if resetRuntimePools {
            let activeCatpawHost = self.catpawHost
            let activePythonHost = self.pythonHost
            Task.detached(priority: .userInitiated) {
                await activeCatpawHost.resetNetworkPools()
                await activePythonHost.resetNetworkPools()
            }
        }
    }

    /// Registers or clears the thread-safe headless web sniffer callback invoked for
    /// `parse == 1` / `jx == 1` or web-wrapped episodes after JSON & static HTML extraction fail.
    public func setWebSniffer(_ sniffer: WebSnifferCallback?) {
        snifferLock.lock()
        self.webSniffer = sniffer
        snifferLock.unlock()
    }

    private func currentWebSniffer() -> WebSnifferCallback? {
        snifferLock.lock()
        defer { snifferLock.unlock() }
        return webSniffer
    }

    // MARK: - Detail Cache Helpers

    public func clearDetailCache() {
        detailCacheLock.lock()
        detailCache.removeAll()
        detailCacheOrder.removeAll()
        detailEmptyCache.removeAll()
        detailPendingRetryCache.removeAll()
        detailShareEpisodeCache.removeAll()
        detailCacheLock.unlock()
    }

    /// Clears all in-memory detail, share-expansion, JAR fallback, rule, and script-host caches
    /// and tears down active JS/DRPY/CPython runtimes without blocking the Main Thread or dropping hosts under lock.
    public func clearDetailCaches() {
        clearDetailCache()

        jarFallbackLock.lock()
        jarFallbackRouteBySite.removeAll()
        jarFallbackLock.unlock()

        jsHostLock.lock()
        let jsHosts = Array(jsHostsBySiteKey.values)
        let drpyHosts = Array(drpyHostsBySiteKey.values)
        let inFlightTasks = inFlightScriptHostTasks.values.map(\.task)
        jsHostsBySiteKey.removeAll()
        drpyHostsBySiteKey.removeAll()
        inFlightScriptHostTasks.removeAll()
        pythonSourceBySiteKey.removeAll()
        jsHostLock.unlock()

        for task in inFlightTasks {
            task.cancel()
        }
        for host in jsHosts {
            host.signalImmediateAbort()
        }
        for host in drpyHosts {
            host.signalImmediateAbort()
        }
        DispatchQueue.global(qos: .utility).async {
            for host in jsHosts {
                host.close()
            }
            for host in drpyHosts {
                host.close()
            }
            JsSourceHost.closeAll()
        }
        let activePythonHost = self.pythonHost
        Task.detached(priority: .utility) {
            await activePythonHost.closeAll()
            if activePythonHost !== PythonSourceHost.shared {
                await PythonSourceHost.shared.closeAll()
            }
        }
        CspRuleEngines.clearCacheForTesting()
    }

    public func peekFreshCachedDetail(siteKey: String, videoId: String) -> CmsVideo? {
        let key = "\(siteKey)|\(videoId)"
        detailCacheLock.lock()
        defer { detailCacheLock.unlock() }
        guard let entry = detailCache[key] else { return nil }
        if Date().timeIntervalSince(entry.storedAt) > Self.detailCacheTTL {
            detailCache.removeValue(forKey: key)
            detailCacheOrder.removeAll { $0 == key }
            return nil
        }
        return entry.video
    }

    public func hasAuthoritativeEmptyDetail(siteKey: String, videoId: String) -> Bool {
        let key = "\(siteKey)|\(videoId)"
        detailCacheLock.lock()
        defer { detailCacheLock.unlock() }
        guard let ts = detailEmptyCache[key] else { return false }
        if Date().timeIntervalSince(ts) > Self.detailEmptyCacheTTL {
            detailEmptyCache.removeValue(forKey: key)
            return false
        }
        return true
    }

    public func hasPendingDetailRetry(siteKey: String, videoId: String) -> Bool {
        let key = "\(siteKey)|\(videoId)"
        detailCacheLock.lock()
        defer { detailCacheLock.unlock() }
        guard let ts = detailPendingRetryCache[key] else { return false }
        if Date().timeIntervalSince(ts) > Self.detailCacheTTL {
            detailPendingRetryCache.removeValue(forKey: key)
            return false
        }
        return true
    }

    private func storeDetailCache(siteKey: String, videoId: String, video: CmsVideo, hadTransientShareError: Bool) {
        let key = "\(siteKey)|\(videoId)"
        let now = Date()
        detailCacheLock.lock()
        if video.lines.isEmpty && !hadTransientShareError {
            detailEmptyCache[key] = now
        } else {
            detailEmptyCache.removeValue(forKey: key)
        }
        if hadTransientShareError {
            detailPendingRetryCache[key] = now
        } else {
            detailPendingRetryCache.removeValue(forKey: key)
        }
        detailCache[key] = CachedDetailEntry(video: video, storedAt: now)
        detailCacheOrder.removeAll { $0 == key }
        detailCacheOrder.append(key)
        while detailCacheOrder.count > Self.detailCacheLimit {
            let evicted = detailCacheOrder.removeFirst()
            detailCache.removeValue(forKey: evicted)
        }
        detailCacheLock.unlock()
    }

    /// Revokes a specific active Blu-ray ISO loopback lease by its proxy URL string.
    public func revokeBlurayIsoLease(forUrl urlString: String) {
        isoLeaseLock.lock()
        let lease = activeIsoLeases.removeValue(forKey: urlString)
        isoLeaseLock.unlock()
        lease?.close()
    }

    /// Closes and revokes all currently retained Blu-ray ISO loopback leases (e.g., on playback switch/teardown).
    public func revokeAllBlurayIsoLeases() {
        isoLeaseLock.lock()
        let all = Array(activeIsoLeases.values)
        activeIsoLeases.removeAll()
        isoLeaseLock.unlock()
        for lease in all {
            lease.close()
        }
    }

    /// Returns the number of currently retained Blu-ray ISO loopback leases.
    public func activeBlurayIsoLeaseCount() -> Int {
        isoLeaseLock.lock()
        defer { isoLeaseLock.unlock() }
        return activeIsoLeases.count
    }

    // MARK: - Generic Fetch Helpers

    private struct FetchedConfigPair: Sendable {
        let rawContent: String
        let config: CmsConfig
    }

    public static func effectiveHeaders(
        for site: CmsSite,
        extra: [String: String] = [:]
    ) -> [String: String] {
        var merged = site.headers
        let hasUa = merged.contains { k, v in
            k.lowercased() == "user-agent" && !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let siteUa = site.ua.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasUa && !siteUa.isEmpty {
            merged["User-Agent"] = siteUa
        }
        for (k, v) in extra {
            let cleanK = k.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanV = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanK.isEmpty && !cleanV.isEmpty {
                merged[cleanK] = cleanV
            }
        }
        return merged
    }

    public static func looksLikeAntiBotHtmlBlock(_ text: String) -> Bool {
        var trimmed = text
        while trimmed.hasPrefix("\u{FEFF}") {
            trimmed.removeFirst()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let first = trimmed.first
        if first == "{" || first == "[" {
            return false
        }
        let head = String(trimmed.prefix(128)).lowercased()
        if head.hasPrefix("<?xml") || head.hasPrefix("<rss") || head.hasPrefix("<list") {
            return false
        }
        if head.hasPrefix("<!doctype html")
            || head.hasPrefix("<html")
            || head.hasPrefix("<head")
            || head.hasPrefix("<script")
            || head.hasPrefix("<title")
            || head.contains("<html")
        {
            return true
        }
        let sample = String(trimmed.prefix(1024)).lowercased()
        let blockMarkers = [
            "cloudflare",
            "just a moment",
            "checking your browser",
            "access denied",
            "403 forbidden",
            "503 service",
            "人机验证",
            "安全验证",
            "访问受限",
            "请使用tvbox",
            "请使用 okhttp",
        ]
        return blockMarkers.contains { sample.contains($0) }
    }

    public func fetchRawData(
        from rawUrl: String,
        headers: [String: String] = [:],
        method: String = "GET",
        body: Data? = nil,
        maxBytes: Int = 16 * 1024 * 1024,
        isPrivate: Bool = false,
        timeoutOverride: TimeInterval? = nil,
        storage: IOSStorageManager = .shared,
        retryUaFallback: Bool = true
    ) async throws -> (data: Data, response: HTTPURLResponse?) {
        let (data, http, _) = try await fetchRawDataWithFinalUrl(
            from: rawUrl,
            headers: headers,
            method: method,
            body: body,
            maxBytes: maxBytes,
            isPrivate: isPrivate,
            timeoutOverride: timeoutOverride,
            storage: storage,
            retryUaFallback: retryUaFallback
        )
        return (data, http)
    }

    private func fetchRawDataWithFinalUrl(
        from rawUrl: String,
        headers: [String: String] = [:],
        method: String = "GET",
        body: Data? = nil,
        maxBytes: Int = 16 * 1024 * 1024,
        isPrivate: Bool = false,
        timeoutOverride: TimeInterval? = nil,
        storage: IOSStorageManager = .shared,
        retryUaFallback: Bool = true
    ) async throws -> (data: Data, response: HTTPURLResponse?, finalUrl: String) {
        let trimmedRaw = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: trimmedRaw, storage: storage)
        {
            if virtual.data.count > maxBytes {
                throw MarcoError.invalidFormat("响应体积超过 \(maxBytes / (1024 * 1024)) MB 上限")
            }
            let respUrl = URL(string: trimmedRaw) ?? URL(string: "http://127.0.0.1:9978/file/")!
            let synthetic = HTTPURLResponse(
                url: respUrl,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": virtual.contentType,
                    "Content-Length": "\(virtual.data.count)",
                    "Cache-Control": "no-store",
                ]
            )
            return (virtual.data, synthetic, trimmedRaw)
        }

        let normalized = CmsParser.normalizeUrl(trimmedRaw)
        let authInfo = ChecksumSource.extractBasicAuth(from: normalized)
        guard let requestUrl = authInfo?.cleanUrl ?? URL(string: normalized),
              let scheme = requestUrl.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的 HTTP(S) 地址：\(rawUrl)")
        }

        let effectiveTimeout = timeoutOverride ?? timeoutSeconds
        var request = URLRequest(url: requestUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: effectiveTimeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue(Self.defaultSafariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let callerHasAuth = headers.keys.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "authorization"
        }
        if !callerHasAuth, let authHeader = authInfo?.authorizationHeader {
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = body

        let (rawData, http, finalUrl) = try await resilientClient.send(
            request,
            maxRedirects: 5,
            followRedirects: true,
            retryWithDoh: true,
            retryUaFallback: retryUaFallback,
            isPrivate: isPrivate,
            storage: storage
        )
        if http.statusCode >= 400 {
            throw MarcoError.networkFailure("服务器返回 HTTP \(http.statusCode)")
        }
        var data = rawData
        if !isPrivate && (200...299).contains(http.statusCode) {
            let finalStr = finalUrl.absoluteString
            let overlayTarget = NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(finalStr)
                ? finalStr
                : normalized
            if NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(overlayTarget) {
                data = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                    data,
                    urlString: overlayTarget,
                    isPrivate: false,
                    storage: storage
                )
            }
        }
        if data.count > maxBytes {
            throw MarcoError.invalidFormat("响应体积超过 \(maxBytes / (1024 * 1024)) MB 上限")
        }
        let effectiveFinalUrl = ChecksumSource.reattachSameOriginUserInfo(
            to: finalUrl,
            originalCleanUrl: requestUrl,
            percentEncodedUser: authInfo?.percentEncodedUser,
            percentEncodedPassword: authInfo?.percentEncodedPassword
        )
        return (data, http, effectiveFinalUrl)
    }

    public func fetchText(
        from rawUrl: String,
        headers: [String: String] = [:],
        maxBytes: Int = 16 * 1024 * 1024,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared,
        retryUaFallback: Bool = true
    ) async throws -> String {
        let (data, http) = try await fetchRawData(
            from: rawUrl,
            headers: headers,
            maxBytes: maxBytes,
            isPrivate: isPrivate,
            storage: storage,
            retryUaFallback: retryUaFallback
        )
        let contentType = http?.value(forHTTPHeaderField: "Content-Type")
        return ConfigDecoder.decodeText(data, contentType: contentType)
    }

    private func fetchSiteApiText(
        from rawUrl: String,
        site: CmsSite,
        extraHeaders: [String: String] = [:],
        isPrivate: Bool? = nil
    ) async throws -> String {
        let effHeaders = Self.effectiveHeaders(for: site, extra: extraHeaders)
        let priv = isPrivate ?? site.isEffectivelyPrivate
        let body = try await fetchText(from: rawUrl, headers: effHeaders, isPrivate: priv)
        let currentUa = effHeaders.first(where: { $0.key.lowercased() == "user-agent" })?.value ?? ""
        if Self.looksLikeAntiBotHtmlBlock(body), currentUa != Self.tvBoxUserAgent {
            var retryHeaders = effHeaders
            retryHeaders["User-Agent"] = Self.tvBoxUserAgent
            if let retried = try? await fetchText(
                from: rawUrl,
                headers: retryHeaders,
                isPrivate: priv,
                retryUaFallback: false
            ), !retried.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return retried
            }
        }
        return body
    }

    private static func looksLikeHtmlLandingPage(_ decoded: String) -> Bool {
        let head = decoded.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64).lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }

    public func fetchRawConfigText(
        from rawUrl: String,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) async throws -> String {
        let trimmedRaw = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: trimmedRaw, storage: storage)
        {
            return ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
        }
        let normalized = CmsParser.extractAndNormalizeUrl(rawUrl)
        guard !normalized.isEmpty else {
            throw MarcoError.invalidFormat("请输入有效的 HTTP(S) 配置地址")
        }
        let uaCandidates = [Self.tvBoxUserAgent, Self.fallbackOkHttpUserAgent, Self.defaultSafariUserAgent]
        var lastError: Error?
        for ua in uaCandidates {
            try Task.checkCancellation()
            do {
                let (data, _) = try await fetchRawData(
                    from: normalized,
                    headers: ["User-Agent": ua],
                    isPrivate: isPrivate,
                    storage: storage,
                    retryUaFallback: false
                )
                let decoded = try ConfigDecoder.decodeConfigDocument(data)
                if Self.looksLikeHtmlLandingPage(decoded) {
                    lastError = MarcoError.invalidFormat("服务器返回了网页而非配置内容")
                    continue
                }
                return decoded
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? MarcoError.networkFailure("无法读取配置地址")
    }

    /// Returns `true` when `rawUrl` targets GitHub raw / gist / repo endpoints that frequently
    /// stall or fail on mainland networks after VPN shutoff.
    public static func isGitHubConfigUrl(_ rawUrl: String) -> Bool {
        guard let url = URL(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased()
        else {
            return false
        }
        return host == "raw.githubusercontent.com"
            || host == "gist.githubusercontent.com"
            || host == "github.com"
    }

    /// Builds ordered domestic high-speed mirror URLs for a GitHub config endpoint using
    /// `URLComponents` (preserves original URL separately as config `origin`).
    public static func buildGitHubMirrorUrls(for rawUrl: String) -> [String] {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased()
        else {
            return []
        }

        func buildMirrorUrl(mirrorHost: String, path: String) -> String? {
            var comps = URLComponents()
            comps.scheme = "https"
            comps.host = mirrorHost
            comps.path = path.hasPrefix("/") ? path : "/\(path)"
            return comps.url?.absoluteString
        }

        var mirrors: [String] = []
        var seen = Set<String>([trimmed])
        func appendUnique(_ candidate: String?) {
            guard let candidate = candidate, !candidate.isEmpty, seen.insert(candidate).inserted else { return }
            mirrors.append(candidate)
        }

        let segs = url.path.split(separator: "/").map(String.init)
        var rawEquivUrl = trimmed
        if host == "raw.githubusercontent.com", segs.count >= 4 {
            let owner = segs[0]
            let repo = segs[1]
            let ref = segs[2]
            let rest = segs.dropFirst(3).joined(separator: "/")
            let jsdPath = "/gh/\(owner)/\(repo)@\(ref)/\(rest)"
            appendUnique(buildMirrorUrl(mirrorHost: "cdn.jsdelivr.net", path: jsdPath))
            appendUnique(buildMirrorUrl(mirrorHost: "fastly.jsdelivr.net", path: jsdPath))
        } else if host == "github.com",
                  segs.count >= 5,
                  (segs[2] == "raw" || segs[2] == "blob")
        {
            let owner = segs[0]
            let repo = segs[1]
            let ref = segs[3]
            let rest = segs.dropFirst(4).joined(separator: "/")
            let jsdPath = "/gh/\(owner)/\(repo)@\(ref)/\(rest)"
            appendUnique(buildMirrorUrl(mirrorHost: "cdn.jsdelivr.net", path: jsdPath))
            appendUnique(buildMirrorUrl(mirrorHost: "fastly.jsdelivr.net", path: jsdPath))
            if let canonicalRaw = buildMirrorUrl(
                mirrorHost: "raw.githubusercontent.com",
                path: "/\(owner)/\(repo)/\(ref)/\(rest)"
            ) {
                rawEquivUrl = canonicalRaw
                appendUnique(canonicalRaw)
            }
        }

        if host == "raw.githubusercontent.com"
            || host == "gist.githubusercontent.com"
            || host == "github.com"
        {
            appendUnique(buildMirrorUrl(mirrorHost: "ghfast.top", path: "/\(rawEquivUrl)"))
            appendUnique(buildMirrorUrl(mirrorHost: "gh-proxy.com", path: "/\(rawEquivUrl)"))
        }

        return mirrors
    }

    private final class FirstSuccessRaceState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: Int
        private var firstError: Error?
        private var tasks: [Task<Void, Never>] = []
        private var finished = false
        private let gate = MarcoTimeoutRaceGate<T>()

        init(totalCount: Int) {
            self.remaining = max(0, totalCount)
        }

        func install(_ continuation: CheckedContinuation<T, Error>) {
            gate.install(continuation)
        }

        func registerTasks(_ spawned: [Task<Void, Never>]) {
            var shouldCancel = false
            lock.lock()
            tasks = spawned
            shouldCancel = finished
            lock.unlock()
            if shouldCancel {
                for task in spawned { task.cancel() }
            }
        }

        func finishSuccess(_ value: T) {
            let toCancel: [Task<Void, Never>]
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            finished = true
            toCancel = tasks
            tasks.removeAll()
            lock.unlock()
            for task in toCancel { task.cancel() }
            gate.complete(.success(value))
        }

        func recordFailure(_ error: Error) {
            var terminalError: Error?
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            if firstError == nil && !(error is CancellationError) {
                firstError = error
            }
            remaining -= 1
            if remaining <= 0 {
                finished = true
                terminalError = firstError ?? error
                tasks.removeAll()
            }
            lock.unlock()
            if let terminalError = terminalError {
                gate.complete(.failure(terminalError))
            }
        }

        func failImmediately(_ error: Error) {
            let toCancel: [Task<Void, Never>]
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            finished = true
            toCancel = tasks
            tasks.removeAll()
            lock.unlock()
            for task in toCancel { task.cancel() }
            gate.complete(.failure(error))
        }
    }

    private static func raceFirstSuccess<T: Sendable>(
        timeoutSeconds: TimeInterval,
        timeoutMessage: String,
        operations: [@Sendable () async throws -> T]
    ) async throws -> T {
        try Task.checkCancellation()
        guard !operations.isEmpty else {
            throw MarcoError.networkFailure("无法连接配置地址")
        }
        let state = FirstSuccessRaceState<T>(totalCount: operations.count)
        let clampedSeconds = max(0.05, timeoutSeconds)
        let nanos = UInt64(clampedSeconds * 1_000_000_000)

        var spawned: [Task<Void, Never>] = []
        spawned.reserveCapacity(operations.count + 1)
        for op in operations {
            let t = Task<Void, Never> {
                do {
                    let value = try await op()
                    state.finishSuccess(value)
                } catch {
                    state.recordFailure(error)
                }
            }
            spawned.append(t)
        }
        let timerTask = Task<Void, Never> {
            try? await Task.sleep(nanoseconds: nanos)
            if !Task.isCancelled {
                state.failImmediately(MarcoError.networkFailure(timeoutMessage))
            }
        }
        spawned.append(timerTask)
        state.registerTasks(spawned)

        defer {
            timerTask.cancel()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.install(continuation)
            }
        } onCancel: {
            state.failImmediately(CancellationError())
        }
    }

    private func resolveCompanionConfigEntry(
        configCode: String,
        fetchedUrl: String,
        userAgent: String,
        isPrivate: Bool,
        timeoutOverride: TimeInterval?,
        storage: IOSStorageManager,
        installFetcher: @escaping CatpawSourceHost.BundleSourceFetcher,
        installTimeoutSeconds: TimeInterval = CmsClient.catpawInstallTimeoutSeconds
    ) async throws -> String {
        if Self.looksLikeHtmlLandingPage(configCode) {
            throw MarcoError.invalidFormat("服务器返回了网页而非配置脚本")
        }
        let candidates = ChecksumSource.deriveCompanionBundleCandidates(fromConfigUrl: fetchedUrl)
        guard !candidates.isEmpty else {
            throw MarcoError.invalidFormat("无法从配置脚本推导同目录服务包地址")
        }

        var fetchedBundleData: Data?
        var resolvedBundleUrl = ""
        var lastError: Error?

        for candidateUrl in candidates {
            try Task.checkCancellation()
            if ChecksumSource.classifyEntryUrl(candidateUrl) == .md5Checksum {
                var md5Pair: (expectedMd5: String, resolvedMd5Url: String)?
                do {
                    let (md5Data, _, finalMd5Url) = try await fetchRawDataWithFinalUrl(
                        from: candidateUrl,
                        headers: ["User-Agent": userAgent],
                        maxBytes: 64 * 1024,
                        isPrivate: isPrivate,
                        timeoutOverride: timeoutOverride,
                        storage: storage,
                        retryUaFallback: false
                    )
                    let md5Text = ConfigDecoder.decodeText(md5Data)
                    if !Self.looksLikeHtmlLandingPage(md5Text),
                       let digest = ChecksumSource.parseMd5Digest(md5Text)
                    {
                        md5Pair = (digest, finalMd5Url)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }

                if let pair = md5Pair {
                    let scriptTargetUrl = ChecksumSource.deriveScriptUrlFromMd5(pair.resolvedMd5Url)
                        ?? ChecksumSource.deriveScriptUrlFromMd5(candidateUrl)
                        ?? candidates.last
                        ?? ""
                    guard !scriptTargetUrl.isEmpty else { continue }
                    let (scriptData, _, finalScriptUrl) = try await fetchRawDataWithFinalUrl(
                        from: scriptTargetUrl,
                        headers: ["User-Agent": userAgent],
                        maxBytes: ChecksumSource.maxBundleBytes,
                        isPrivate: isPrivate,
                        timeoutOverride: timeoutOverride,
                        storage: storage,
                        retryUaFallback: false
                    )
                    // Strict MD5 check: mismatch MUST throw immediately (never fall back to unverified index.js)
                    try ChecksumSource.verifyMd5(data: scriptData, expectedHex: pair.expectedMd5)
                    fetchedBundleData = scriptData
                    resolvedBundleUrl = finalScriptUrl
                    break
                }
            } else {
                do {
                    let (scriptData, _, finalScriptUrl) = try await fetchRawDataWithFinalUrl(
                        from: candidateUrl,
                        headers: ["User-Agent": userAgent],
                        maxBytes: ChecksumSource.maxBundleBytes,
                        isPrivate: isPrivate,
                        timeoutOverride: timeoutOverride,
                        storage: storage,
                        retryUaFallback: false
                    )
                    fetchedBundleData = scriptData
                    resolvedBundleUrl = finalScriptUrl
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }
        }

        guard let bundleData = fetchedBundleData else {
            throw lastError ?? MarcoError.networkFailure("同目录未找到可用的 CatPaw 服务包（index.js）")
        }
        let bundleText = ConfigDecoder.decodeText(ConfigDecoder.gunzipIfNeeded(bundleData))
        if Self.looksLikeHtmlLandingPage(bundleText) {
            throw MarcoError.invalidFormat("服务器返回了网页而非脚本服务包")
        }
        guard CatpawSourceHost.isBundle(bundleText) else {
            throw MarcoError.invalidFormat("同目录未找到有效的 CatPaw / CatVodSpiderios 服务包")
        }
        return try await catpawHost.installBundle(
            code: bundleText,
            sourceUrl: resolvedBundleUrl,
            companionConfigCode: configCode,
            storage: isPrivate ? nil : storage,
            fetcher: installFetcher,
            installTimeoutSeconds: installTimeoutSeconds
        )
    }

    private static func wrapVerifiedStandaloneScriptConfig(
        rawScriptText: String,
        resolvedScriptUrl: String,
        defaultName: String
    ) -> String {
        let cleanScriptOrigin: String = {
            let trimmed = resolvedScriptUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            guard var comps = URLComponents(string: trimmed) else {
                return trimmed.lowercased().hasSuffix(".md5") ? String(trimmed.dropLast(4)) : trimmed
            }
            comps.percentEncodedUser = nil
            comps.percentEncodedPassword = nil
            comps.percentEncodedFragment = nil
            if comps.percentEncodedPath.lowercased().hasSuffix(".md5") {
                comps.percentEncodedPath = String(comps.percentEncodedPath.dropLast(4))
            }
            return comps.string ?? trimmed
        }()

        let syntax = JsSourceSyntax.inspect(rawScriptText)
        let apiName: String
        if syntax.hasPythonSpider {
            apiName = "csp_LocalScript.py"
        } else if syntax.hasSpiderExports {
            apiName = "csp_LocalScript.js"
        } else {
            apiName = "csp_LocalRule.js"
        }

        let trimmedDefaultName = defaultName.trimmingCharacters(in: .whitespacesAndNewlines)
        let siteName: String
        if !trimmedDefaultName.isEmpty {
            siteName = trimmedDefaultName
        } else if let parsedUrl = URL(string: cleanScriptOrigin) {
            let fileStem = parsedUrl.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !fileStem.isEmpty && fileStem != "/" {
                siteName = fileStem
            } else {
                siteName = syntax.hasPythonSpider ? "Python 订阅" : "JavaScript 订阅"
            }
        } else {
            siteName = syntax.hasPythonSpider ? "Python 订阅" : "JavaScript 订阅"
        }

        let siteObj: [String: Any] = [
            "key": "verified_script",
            "name": siteName,
            "type": 3,
            "api": apiName,
            "searchable": 1,
            "quickSearch": 1,
            "filterable": 1,
            "ext": [
                "script": rawScriptText,
                "origin": cleanScriptOrigin,
            ],
        ]
        let rootObj: [String: Any] = ["sites": [siteObj]]
        if let encoded = try? JSONSerialization.data(withJSONObject: rootObj, options: [.sortedKeys]) {
            return String(decoding: encoded, as: UTF8.self)
        }
        return rawScriptText
    }

    private func prepareFetchedConfigDocument(
        data: Data,
        fetchedUrl: String,
        userAgent: String,
        isPrivate: Bool,
        timeoutOverride: TimeInterval?,
        storage: IOSStorageManager,
        defaultName: String = "",
        installTimeoutSeconds: TimeInterval = CmsClient.catpawInstallTimeoutSeconds
    ) async throws -> String {
        let entryKind = ChecksumSource.classifyEntryUrl(fetchedUrl)
        let installFetcher = catpawFallbackBundleFetcher(
            isPrivate: isPrivate,
            storage: storage,
            userAgent: userAgent
        )

        // Shape 1: Checksum entry (`*.js.md5` / `*.cjs.md5` / `*.md5`)
        if entryKind == .md5Checksum,
           let companionScriptUrl = ChecksumSource.deriveScriptUrlFromMd5(fetchedUrl)
        {
            let md5Text = ConfigDecoder.decodeText(data)
            if Self.looksLikeHtmlLandingPage(md5Text) {
                throw MarcoError.invalidFormat("服务器返回了网页而非 MD5 校验文件")
            }
            guard let expectedMd5 = ChecksumSource.parseMd5Digest(md5Text) else {
                throw MarcoError.invalidFormat("订阅没有返回有效的 MD5 摘要")
            }
            let (scriptData, _, resolvedScriptUrl) = try await fetchRawDataWithFinalUrl(
                from: companionScriptUrl,
                headers: ["User-Agent": userAgent],
                maxBytes: ChecksumSource.maxBundleBytes,
                isPrivate: isPrivate,
                timeoutOverride: timeoutOverride,
                storage: storage,
                retryUaFallback: false
            )
            try ChecksumSource.verifyMd5(data: scriptData, expectedHex: expectedMd5)

            let rawScriptText = ConfigDecoder.decodeText(ConfigDecoder.gunzipIfNeeded(scriptData))
            if Self.looksLikeHtmlLandingPage(rawScriptText) {
                throw MarcoError.invalidFormat("服务器返回了网页而非脚本服务包")
            }
            if CatpawSourceHost.isBundle(rawScriptText) {
                return try await catpawHost.installBundle(
                    code: rawScriptText,
                    sourceUrl: resolvedScriptUrl,
                    storage: isPrivate ? nil : storage,
                    fetcher: installFetcher,
                    installTimeoutSeconds: installTimeoutSeconds
                )
            }
            if ChecksumSource.looksLikeCompanionConfigScript(rawScriptText) {
                return try await resolveCompanionConfigEntry(
                    configCode: rawScriptText,
                    fetchedUrl: resolvedScriptUrl,
                    userAgent: userAgent,
                    isPrivate: isPrivate,
                    timeoutOverride: timeoutOverride,
                    storage: storage,
                    installFetcher: installFetcher,
                    installTimeoutSeconds: installTimeoutSeconds
                )
            }
            guard scriptData.count <= ChecksumSource.maxStandaloneScriptBytes else {
                throw MarcoError.invalidFormat("独立来源脚本超过 6 MB 限制")
            }
            if ConfigDecoder.looksLikeScript(rawScriptText) {
                return Self.wrapVerifiedStandaloneScriptConfig(
                    rawScriptText: rawScriptText,
                    resolvedScriptUrl: resolvedScriptUrl,
                    defaultName: defaultName
                )
            }
            let scriptText = try ConfigDecoder.decodeConfigDocument(scriptData)
            if Self.looksLikeHtmlLandingPage(scriptText) {
                throw MarcoError.invalidFormat("服务器返回了网页而非脚本服务包")
            }
            if CatpawSourceHost.isBundle(scriptText) {
                return try await catpawHost.installBundle(
                    code: scriptText,
                    sourceUrl: resolvedScriptUrl,
                    storage: isPrivate ? nil : storage,
                    fetcher: installFetcher,
                    installTimeoutSeconds: installTimeoutSeconds
                )
            }
            if ConfigDecoder.looksLikeScript(scriptText) {
                return Self.wrapVerifiedStandaloneScriptConfig(
                    rawScriptText: scriptText,
                    resolvedScriptUrl: resolvedScriptUrl,
                    defaultName: defaultName
                )
            }
            return scriptText
        }

        let rawText = ConfigDecoder.decodeText(ConfigDecoder.gunzipIfNeeded(data))

        // Shape 3: Companion config entry (`index.config.js` / `index.config.cjs` or companion config JS body)
        if entryKind == .companionConfig
            || (!Self.looksLikeHtmlLandingPage(rawText) && ChecksumSource.looksLikeCompanionConfigScript(rawText))
        {
            return try await resolveCompanionConfigEntry(
                configCode: rawText,
                fetchedUrl: fetchedUrl,
                userAgent: userAgent,
                isPrivate: isPrivate,
                timeoutOverride: timeoutOverride,
                storage: storage,
                installFetcher: installFetcher,
                installTimeoutSeconds: installTimeoutSeconds
            )
        }

        // Shape 2: Direct script bundle or standalone script (`*.js` / `*.cjs`)
        if entryKind == .scriptBundleOrFile {
            if Self.looksLikeHtmlLandingPage(rawText) {
                throw MarcoError.invalidFormat("服务器返回了网页而非脚本内容")
            }
            if let optionalMd5Url = ChecksumSource.deriveOptionalMd5Url(fromScriptUrl: fetchedUrl) {
                let md5ProbeTimeout = min(2.5, timeoutOverride ?? 2.5)
                let probedDigest: String?
                do {
                    probedDigest = try await marcoWithHardTimeout(
                        seconds: 2.5,
                        timeoutError: { URLError(.timedOut) }
                    ) { [self] () async throws -> String? in
                        let (md5Data, md5Http) = try await self.fetchRawData(
                            from: optionalMd5Url,
                            headers: ["User-Agent": userAgent],
                            maxBytes: 64 * 1024,
                            isPrivate: isPrivate,
                            timeoutOverride: md5ProbeTimeout,
                            storage: storage,
                            retryUaFallback: false
                        )
                        guard md5Http?.statusCode == 200 else { return nil }
                        let md5Text = ConfigDecoder.decodeText(md5Data)
                        guard !Self.looksLikeHtmlLandingPage(md5Text) else { return nil }
                        return ChecksumSource.parseMd5Digest(md5Text)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    probedDigest = nil
                }
                if let expectedMd5 = probedDigest {
                    try ChecksumSource.verifyMd5(data: data, expectedHex: expectedMd5)
                }
            }
            if CatpawSourceHost.isBundle(rawText) {
                guard data.count <= ChecksumSource.maxBundleBytes else {
                    throw MarcoError.invalidFormat("CatPaw 服务包超过 16 MB 限制")
                }
                return try await catpawHost.installBundle(
                    code: rawText,
                    sourceUrl: fetchedUrl,
                    storage: isPrivate ? nil : storage,
                    fetcher: installFetcher,
                    installTimeoutSeconds: installTimeoutSeconds
                )
            }
            if ConfigDecoder.looksLikeScript(rawText) {
                guard data.count <= ChecksumSource.maxStandaloneScriptBytes else {
                    throw MarcoError.invalidFormat("独立来源脚本超过 6 MB 限制")
                }
                return rawText
            }
        }

        if !Self.looksLikeHtmlLandingPage(rawText), CatpawSourceHost.isBundle(rawText) {
            return try await catpawHost.installBundle(
                code: rawText,
                sourceUrl: fetchedUrl,
                storage: isPrivate ? nil : storage,
                fetcher: installFetcher,
                installTimeoutSeconds: installTimeoutSeconds
            )
        }
        let decoded = try ConfigDecoder.decodeConfigDocument(data)
        if Self.looksLikeHtmlLandingPage(decoded) {
            throw MarcoError.invalidFormat("服务器返回了网页而非 JSON 配置")
        }
        if CatpawSourceHost.isBundle(decoded) {
            return try await catpawHost.installBundle(
                code: decoded,
                sourceUrl: fetchedUrl,
                storage: isPrivate ? nil : storage,
                fetcher: installFetcher,
                installTimeoutSeconds: installTimeoutSeconds
            )
        }
        if ConfigDecoder.looksLikeScript(decoded) {
            guard data.count <= ChecksumSource.maxStandaloneScriptBytes else {
                throw MarcoError.invalidFormat("独立来源脚本超过 6 MB 限制")
            }
        }
        return decoded
    }

    public func fetchConfig(
        from rawUrl: String,
        defaultGroup: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        defaultName: String = "",
        timeoutOverride: TimeInterval? = nil,
        concurrentUaRace: Bool = false,
        storage: IOSStorageManager = .shared
    ) async throws -> (rawContent: String, config: CmsConfig) {
        let trimmedRaw = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: trimmedRaw, storage: storage)
        {
            let decoded = ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
            let config = try CmsParser.parseConfig(
                decoded,
                origin: trimmedRaw,
                defaultGroup: defaultGroup,
                isPrivate: isPrivate,
                subscriptionId: subscriptionId,
                defaultName: defaultName
            )
            return (decoded, config)
        }
        let normalized = CmsParser.extractAndNormalizeUrl(rawUrl)
        guard !normalized.isEmpty else {
            throw MarcoError.invalidFormat("请输入有效的 HTTP(S) 配置地址")
        }

        let entryKind = ChecksumSource.classifyEntryUrl(normalized)
        let isChecksumOrScriptEntry = (entryKind != .standard)

        // Dedicated single-flight sequential pipeline for `.md5` checksum, `.js`/`.cjs` bundle,
        // and `index.config.js` entries: bypasses short 3.5s GitHub/multi-UA races, grants a 25s
        // download budget and an independent 30s CatPaw install/t4 budget, and falls back from
        // `okhttp/3.15` to Safari UA on WAF/403/406/412/429/5xx/HTML challenge responses.
        if isChecksumOrScriptEntry {
            let downloadTimeout = max(Self.checksumDownloadTimeoutSeconds, timeoutOverride ?? 0)
            let installTimeout = Self.catpawInstallTimeoutSeconds
            let uaSequence = [Self.tvBoxUserAgent, Self.defaultSafariUserAgent]
            var lastError: Error?

            for ua in uaSequence {
                try Task.checkCancellation()
                do {
                    let (data, _, resolvedUrl) = try await fetchRawDataWithFinalUrl(
                        from: normalized,
                        headers: ["User-Agent": ua],
                        maxBytes: ChecksumSource.maxBundleBytes,
                        isPrivate: isPrivate,
                        timeoutOverride: downloadTimeout,
                        storage: storage,
                        retryUaFallback: false
                    )
                    let decoded = try await prepareFetchedConfigDocument(
                        data: data,
                        fetchedUrl: resolvedUrl,
                        userAgent: ua,
                        isPrivate: isPrivate,
                        timeoutOverride: downloadTimeout,
                        storage: storage,
                        defaultName: defaultName,
                        installTimeoutSeconds: installTimeout
                    )
                    let config = try CmsParser.parseConfig(
                        decoded,
                        origin: normalized,
                        defaultGroup: defaultGroup,
                        isPrivate: isPrivate,
                        subscriptionId: subscriptionId,
                        defaultName: defaultName
                    )
                    return (decoded, config)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let marcoErr as MarcoError {
                    switch marcoErr {
                    case .unsupported, .scriptExecutionFailed:
                        throw marcoErr
                    case .invalidFormat(let msg):
                        if msg.contains("校验不一致") || msg.contains("6 MB") || msg.contains("16 MB") {
                            throw marcoErr
                        }
                        lastError = marcoErr
                    default:
                        lastError = marcoErr
                    }
                } catch {
                    lastError = error
                }
            }
            throw lastError ?? MarcoError.networkFailure("无法连接配置地址")
        }

        // When VPN/proxy is inactive and a non-private config points at GitHub raw/gist/repo,
        // race direct + domestic mirrors + direct-IP DoH concurrently so switching GitHub depots
        // completes in milliseconds instead of stalling on blocked overseas routes.
        if !isPrivate
            && Self.isGitHubConfigUrl(normalized)
            && !networkCoordinator.isVpnOrProxyActive
        {
            let effectiveTimeout = max(0.5, timeoutOverride ?? 3.5)
            let mirrorUrls = Self.buildGitHubMirrorUrls(for: normalized)
            var raceUrls: [String] = [normalized]
            raceUrls.append(contentsOf: mirrorUrls.prefix(3))
            var raceOps: [@Sendable () async throws -> FetchedConfigPair] = raceUrls.map { candidateUrl in
                { [self] in
                    try Task.checkCancellation()
                    let (data, _, resolvedUrl) = try await self.fetchRawDataWithFinalUrl(
                        from: candidateUrl,
                        headers: ["User-Agent": Self.tvBoxUserAgent],
                        isPrivate: false,
                        timeoutOverride: effectiveTimeout,
                        storage: storage,
                        retryUaFallback: false
                    )
                    let decoded = try await self.prepareFetchedConfigDocument(
                        data: data,
                        fetchedUrl: resolvedUrl,
                        userAgent: Self.tvBoxUserAgent,
                        isPrivate: false,
                        timeoutOverride: effectiveTimeout,
                        storage: storage,
                        defaultName: defaultName,
                        installTimeoutSeconds: Self.catpawInstallTimeoutSeconds
                    )
                    let config = try CmsParser.parseConfig(
                        decoded,
                        origin: normalized,
                        defaultGroup: defaultGroup,
                        isPrivate: false,
                        subscriptionId: subscriptionId,
                        defaultName: defaultName
                    )
                    return FetchedConfigPair(rawContent: decoded, config: config)
                }
            }

            // Concurrent direct-IP DoH lane for real network sessions (never leaks in mock-protocol tests).
            if !customSessionInjected,
               let directUrl = URL(string: normalized),
               let directHost = directUrl.host,
               !directHost.isEmpty
            {
                raceOps.append {
                    try Task.checkCancellation()
                    let ips = await DohResolver.shared.resolveViaDohOnly(host: directHost)
                    guard !ips.isEmpty else {
                        throw MarcoError.networkFailure("DoH 未解析出 GitHub 地址")
                    }
                    var req = URLRequest(
                        url: directUrl,
                        cachePolicy: .reloadIgnoringLocalCacheData,
                        timeoutInterval: effectiveTimeout
                    )
                    req.httpMethod = "GET"
                    req.setValue(Self.tvBoxUserAgent, forHTTPHeaderField: "User-Agent")
                    req.setValue("*/*", forHTTPHeaderField: "Accept")
                    let (data, http) = try await DohResolver.shared.fetchOverResolvedIp(
                        request: req,
                        ips: ips,
                        timeoutSeconds: effectiveTimeout
                    )
                    guard (200...299).contains(http.statusCode) else {
                        throw MarcoError.networkFailure("服务器返回 HTTP \(http.statusCode)")
                    }
                    let decoded = try await self.prepareFetchedConfigDocument(
                        data: data,
                        fetchedUrl: http.url?.absoluteString ?? normalized,
                        userAgent: Self.tvBoxUserAgent,
                        isPrivate: false,
                        timeoutOverride: effectiveTimeout,
                        storage: storage,
                        defaultName: defaultName,
                        installTimeoutSeconds: Self.catpawInstallTimeoutSeconds
                    )
                    let config = try CmsParser.parseConfig(
                        decoded,
                        origin: normalized,
                        defaultGroup: defaultGroup,
                        isPrivate: false,
                        subscriptionId: subscriptionId,
                        defaultName: defaultName
                    )
                    return FetchedConfigPair(rawContent: decoded, config: config)
                }
            }

            let pair = try await Self.raceFirstSuccess(
                timeoutSeconds: effectiveTimeout,
                timeoutMessage: "GitHub 仓库配置读取超时（\(Int(effectiveTimeout.rounded()))s）",
                operations: raceOps
            )
            return (pair.rawContent, pair.config)
        }

        if concurrentUaRace {
            let raceUas = [
                Self.tvBoxUserAgent,
                Self.defaultSafariUserAgent,
                Self.fallbackOkHttpUserAgent,
                Self.fallbackChromeUserAgent,
            ]
            let effectiveTimeout = max(0.5, timeoutOverride ?? 3.5)
            let uaOps: [@Sendable () async throws -> FetchedConfigPair] = raceUas.map { ua in
                { [self] in
                    try Task.checkCancellation()
                    let (data, _, resolvedUrl) = try await self.fetchRawDataWithFinalUrl(
                        from: normalized,
                        headers: ["User-Agent": ua],
                        isPrivate: isPrivate,
                        timeoutOverride: effectiveTimeout,
                        storage: storage
                    )
                    let decoded = try await self.prepareFetchedConfigDocument(
                        data: data,
                        fetchedUrl: resolvedUrl,
                        userAgent: ua,
                        isPrivate: isPrivate,
                        timeoutOverride: effectiveTimeout,
                        storage: storage,
                        defaultName: defaultName,
                        installTimeoutSeconds: Self.catpawInstallTimeoutSeconds
                    )
                    let config = try CmsParser.parseConfig(
                        decoded,
                        origin: normalized,
                        defaultGroup: defaultGroup,
                        isPrivate: isPrivate,
                        subscriptionId: subscriptionId,
                        defaultName: defaultName
                    )
                    return FetchedConfigPair(rawContent: decoded, config: config)
                }
            }
            let pair = try await Self.raceFirstSuccess(
                timeoutSeconds: effectiveTimeout,
                timeoutMessage: "仓库配置读取超时（\(Int(effectiveTimeout.rounded()))s）",
                operations: uaOps
            )
            return (pair.rawContent, pair.config)
        }

        let uaCandidates = [Self.tvBoxUserAgent, Self.fallbackOkHttpUserAgent, Self.defaultSafariUserAgent]
        var lastError: Error?
        for ua in uaCandidates {
            try Task.checkCancellation()
            do {
                let (data, _, resolvedUrl) = try await fetchRawDataWithFinalUrl(
                    from: normalized,
                    headers: ["User-Agent": ua],
                    isPrivate: isPrivate,
                    timeoutOverride: timeoutOverride,
                    storage: storage
                )
                let decoded = try await prepareFetchedConfigDocument(
                    data: data,
                    fetchedUrl: resolvedUrl,
                    userAgent: ua,
                    isPrivate: isPrivate,
                    timeoutOverride: timeoutOverride,
                    storage: storage,
                    defaultName: defaultName,
                    installTimeoutSeconds: Self.catpawInstallTimeoutSeconds
                )
                let config = try CmsParser.parseConfig(
                    decoded,
                    origin: normalized,
                    defaultGroup: defaultGroup,
                    isPrivate: isPrivate,
                    subscriptionId: subscriptionId,
                    defaultName: defaultName
                )
                return (decoded, config)
            } catch is CancellationError {
                throw CancellationError()
            } catch let marcoErr as MarcoError {
                if case .invalidFormat(let msg) = marcoErr,
                   (msg.contains("校验不一致") || msg.contains("6 MB") || msg.contains("16 MB"))
                {
                    throw marcoErr
                }
                lastError = marcoErr
            } catch {
                lastError = error
            }
        }
        throw lastError ?? MarcoError.networkFailure("无法连接配置地址")
    }

    public func fetchDepotConfig(_ depot: CmsDepot) async throws -> (rawContent: String, config: CmsConfig) {
        try await fetchConfig(
            from: depot.url,
            isPrivate: depot.isPrivate,
            subscriptionId: depot.subscriptionId,
            defaultName: depot.name
        )
    }

    /// Resolves a remote URL, multi-depot catalog (`urls` / `storeHouse` / `depots`, including
    /// nested multi-depot trees & UA-gated `/dc` endpoints), or raw pasted JSON/Base64/M3U/Script
    /// into a ready-to-persist `ResolvedSubscriptionInput`.
    ///
    /// Guarantees bounded traversal (`maxDepth <= 6`, `maxRequests`, deadline budget, cycle guard),
    /// automatic sibling fallback when leading sub-depots are offline or malformed, and retention of
    /// every discovered branch in deterministic order.
    public func resolveSubscriptionInput(
        urlInput: String = "",
        rawTextInput: String = "",
        defaultGroup: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        defaultName: String = "",
        maxDepth: Int = 6,
        maxRequests: Int = 32,
        totalTimeoutSeconds: TimeInterval = 60,
        perRequestTimeoutSeconds: TimeInterval? = nil,
        concurrentUaRace: Bool = false,
        storage: IOSStorageManager = .shared
    ) async throws -> ResolvedSubscriptionInput {
        var trimmedUrl = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmedText = rawTextInput.trimmingCharacters(in: .whitespacesAndNewlines)

        // Gracefully handle pasted JSON/M3U/XML/script/CatPaw bundle in the URL field or a URL in the JSON field
        let strippedUrl = ConfigDecoder.stripJsonComments(trimmedUrl)
        let strippedText = ConfigDecoder.stripJsonComments(trimmedText)
        if trimmedText.isEmpty && (
            CatpawSourceHost.isBundle(trimmedUrl)
                || ConfigDecoder.looksLikeScript(trimmedUrl)
                || trimmedUrl.hasPrefix("{")
                || trimmedUrl.hasPrefix("[")
                || strippedUrl.hasPrefix("{")
                || strippedUrl.hasPrefix("[")
                || trimmedUrl.hasPrefix("<")
                || trimmedUrl.hasPrefix("#EXTM3U")
                || trimmedUrl.contains("#EXTINF")
                || trimmedUrl.contains(",#genre#")
        ) {
            trimmedText = trimmedUrl
            trimmedUrl = ""
        } else if trimmedUrl.isEmpty
            && !trimmedText.isEmpty
            && !CatpawSourceHost.isBundle(trimmedText)
            && !ConfigDecoder.looksLikeScript(trimmedText)
            && !trimmedText.hasPrefix("{")
            && !trimmedText.hasPrefix("[")
            && !strippedText.hasPrefix("{")
            && !strippedText.hasPrefix("[")
            && !trimmedText.hasPrefix("<")
            && !trimmedText.hasPrefix("#EXTM3U")
            && !trimmedText.contains("#EXTINF")
            && !trimmedText.contains(",#genre#")
            && !trimmedText.contains("\n")
            && (trimmedText.lowercased().hasPrefix("http://") || trimmedText.lowercased().hasPrefix("https://"))
        {
            trimmedUrl = trimmedText
            trimmedText = ""
        }

        let walkDeadline = Date().addingTimeInterval(max(0.5, totalTimeoutSeconds))

        let rootOrigin: String
        let rootRaw: String
        let initial: CmsConfig
        if !trimmedText.isEmpty {
            rootOrigin = CmsParser.extractAndNormalizeUrl(trimmedUrl)
            let unpacked = ConfigDecoder.unpackConfigText(trimmedText)
            if CatpawSourceHost.isBundle(unpacked) {
                let installFetcher = catpawFallbackBundleFetcher(isPrivate: isPrivate, storage: storage)
                rootRaw = try await catpawHost.installBundle(
                    code: unpacked,
                    sourceUrl: rootOrigin.isEmpty ? nil : rootOrigin,
                    storage: isPrivate ? nil : storage,
                    fetcher: installFetcher,
                    installTimeoutSeconds: Self.catpawInstallTimeoutSeconds
                )
            } else {
                rootRaw = unpacked
            }
            initial = try CmsParser.parseConfig(
                rootRaw,
                origin: rootOrigin,
                defaultGroup: defaultGroup,
                isPrivate: isPrivate,
                subscriptionId: subscriptionId,
                defaultName: defaultName
            )
        } else {
            rootOrigin = CmsParser.extractAndNormalizeUrl(trimmedUrl)
            guard !rootOrigin.isEmpty else {
                throw MarcoError.invalidFormat("请输入配置地址 (HTTP/HTTPS) 或粘贴配置内容")
            }
            let fetched = try await fetchConfig(
                from: rootOrigin,
                defaultGroup: defaultGroup,
                isPrivate: isPrivate,
                subscriptionId: subscriptionId,
                defaultName: defaultName,
                timeoutOverride: perRequestTimeoutSeconds,
                concurrentUaRace: concurrentUaRace,
                storage: storage
            )
            rootRaw = fetched.rawContent
            initial = fetched.config
        }

        if !initial.isMultiDepotOnly {
            return ResolvedSubscriptionInput(
                rawContent: rootRaw,
                origin: rootOrigin,
                warehouseUrl: initial.depots.isEmpty ? "" : rootOrigin,
                activeDepotUrl: initial.depots.isEmpty ? "" : rootOrigin,
                activeDepotName: "",
                depots: initial.depots,
                config: initial
            )
        }

        // Bounded recursive multi-depot walk with cycle detection & sibling fallback
        final class WalkState {
            let rootOrigin: String
            var visited = Set<String>()
            var discoveredOrder: [String] = []
            var discoveredByUrl: [String: CmsDepot] = [:]
            var requestCount = 0
            let deadline: Date
            let maxDepth: Int
            let maxRequests: Int
            let defaultGroup: String
            let isPrivate: Bool
            let subscriptionId: String
            let defaultName: String
            let perRequestTimeoutSeconds: TimeInterval?
            let concurrentUaRace: Bool
            let storage: IOSStorageManager

            init(
                rootOrigin: String,
                maxDepth: Int,
                maxRequests: Int,
                deadline: Date,
                defaultGroup: String,
                isPrivate: Bool,
                subscriptionId: String,
                defaultName: String,
                perRequestTimeoutSeconds: TimeInterval?,
                concurrentUaRace: Bool,
                storage: IOSStorageManager
            ) {
                self.rootOrigin = rootOrigin
                if !rootOrigin.isEmpty {
                    self.visited.insert(rootOrigin)
                }
                self.maxDepth = maxDepth
                self.maxRequests = maxRequests
                self.deadline = deadline
                self.defaultGroup = defaultGroup
                self.isPrivate = isPrivate
                self.subscriptionId = subscriptionId
                self.defaultName = defaultName
                self.perRequestTimeoutSeconds = perRequestTimeoutSeconds
                self.concurrentUaRace = concurrentUaRace
                self.storage = storage
            }

            func registerDepots(_ list: [CmsDepot], parentPrefix: String) {
                for d in list {
                    if !rootOrigin.isEmpty && d.url == rootOrigin { continue }
                    let labeledName = parentPrefix.isEmpty ? d.name : "\(parentPrefix) / \(d.name)"
                    if discoveredByUrl[d.url] == nil {
                        discoveredOrder.append(d.url)
                        discoveredByUrl[d.url] = CmsDepot(
                            name: labeledName,
                            url: d.url,
                            subscriptionId: subscriptionId.isEmpty ? d.subscriptionId : subscriptionId,
                            isPrivate: isPrivate || d.isPrivate
                        )
                    }
                }
            }

            func walk(
                client: CmsClient,
                catalog: CmsConfig,
                depth: Int,
                parentPrefix: String
            ) async throws -> (raw: String, origin: String, activeName: String, config: CmsConfig) {
                if depth >= maxDepth {
                    throw MarcoError.invalidFormat("多仓嵌套超过 \(maxDepth) 层")
                }
                registerDepots(catalog.depots, parentPrefix: parentPrefix)

                var lastError: Error?
                for depot in catalog.depots {
                    try Task.checkCancellation()
                    let remaining = deadline.timeIntervalSinceNow
                    if requestCount >= maxRequests || remaining <= 0.1 {
                        break
                    }
                    guard visited.insert(depot.url).inserted else { continue }
                    requestCount += 1
                    let label = discoveredByUrl[depot.url]?.name ?? depot.name
                    let isChecksumOrScriptDepot = ChecksumSource.classifyEntryUrl(depot.url) != .standard
                    let effectivePerReq: TimeInterval? = {
                        if let reqCap = perRequestTimeoutSeconds {
                            return max(0.3, min(reqCap, remaining))
                        }
                        if isChecksumOrScriptDepot {
                            return max(0.3, min(remaining, CmsClient.checksumDownloadTimeoutSeconds))
                        }
                        return max(0.3, min(remaining, 8.0))
                    }()
                    do {
                        let fetched = try await client.fetchConfig(
                            from: depot.url,
                            defaultGroup: defaultGroup,
                            isPrivate: isPrivate || depot.isPrivate,
                            subscriptionId: subscriptionId,
                            defaultName: defaultName.isEmpty ? depot.name : defaultName,
                            timeoutOverride: effectivePerReq,
                            concurrentUaRace: concurrentUaRace,
                            storage: storage
                        )
                        if fetched.config.isMultiDepotOnly {
                            return try await walk(
                                client: client,
                                catalog: fetched.config,
                                depth: depth + 1,
                                parentPrefix: label
                            )
                        }
                        return (fetched.rawContent, depot.url, label, fetched.config)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        lastError = error
                    }
                }

                if let err = lastError {
                    throw MarcoError.networkFailure("多仓子仓库均无法读取（\(err.localizedDescription)）")
                }
                throw MarcoError.invalidFormat("多仓没有可读取的子仓库，地址失效或存在循环引用")
            }
        }

        let state = WalkState(
            rootOrigin: rootOrigin,
            maxDepth: maxDepth,
            maxRequests: maxRequests,
            deadline: walkDeadline,
            defaultGroup: defaultGroup,
            isPrivate: isPrivate,
            subscriptionId: subscriptionId,
            defaultName: defaultName,
            perRequestTimeoutSeconds: perRequestTimeoutSeconds,
            concurrentUaRace: concurrentUaRace,
            storage: storage
        )
        let leaf = try await state.walk(client: self, catalog: initial, depth: 0, parentPrefix: "")
        let allDepots = state.discoveredOrder.compactMap { state.discoveredByUrl[$0] }
        let mergedLeafConfig = CmsConfig(
            sites: leaf.config.sites,
            lives: leaf.config.lives,
            depots: allDepots,
            parses: leaf.config.parses,
            rules: leaf.config.rules,
            ads: leaf.config.ads,
            spider: leaf.config.spider
        )
        return ResolvedSubscriptionInput(
            rawContent: leaf.raw,
            origin: leaf.origin,
            warehouseUrl: rootOrigin,
            activeDepotUrl: leaf.origin,
            activeDepotName: leaf.activeName,
            depots: allDepots,
            config: mergedLeafConfig
        )
    }

    /// Resolves a user-selected sub-depot (including nested multi-depot branches) under a strict
    /// V11 budget (`maxRequests: 6`, `totalTimeoutSeconds: 6.0`, `perRequestTimeoutSeconds: 3.5`)
    /// wrapped in a non-blocking hard timeout gate so depot switching never spins indefinitely.
    public func resolveDepotSwitch(
        _ depot: CmsDepot,
        existingDepots: [CmsDepot],
        warehouseUrl: String = "",
        defaultGroup: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        maxRequests: Int = 6,
        totalTimeoutSeconds: TimeInterval = 6.0,
        perRequestTimeoutSeconds: TimeInterval = 3.5,
        concurrentUaRace: Bool = true,
        storage: IOSStorageManager = .shared
    ) async throws -> ResolvedSubscriptionInput {
        let effectivePrivate = isPrivate || depot.isPrivate
        let effectiveTotalTimeout = max(0.5, totalTimeoutSeconds)
        let effectivePerRequest = max(0.3, min(perRequestTimeoutSeconds, effectiveTotalTimeout))
        let resolved = try await Self.withTimeout(
            seconds: effectiveTotalTimeout,
            timeoutMessage: "切换子仓库超时（\(Int(effectiveTotalTimeout.rounded()))s），请检查网络或更换其他子仓"
        ) { [self] in
            try await self.resolveSubscriptionInput(
                urlInput: depot.url,
                defaultGroup: defaultGroup,
                isPrivate: effectivePrivate,
                subscriptionId: subscriptionId,
                defaultName: depot.name,
                maxRequests: max(1, maxRequests),
                totalTimeoutSeconds: effectiveTotalTimeout,
                perRequestTimeoutSeconds: effectivePerRequest,
                concurrentUaRace: concurrentUaRace,
                storage: storage
            )
        }
        var order: [String] = []
        var byUrl: [String: CmsDepot] = [:]
        for item in existingDepots + resolved.depots {
            if byUrl[item.url] == nil {
                order.append(item.url)
            }
            byUrl[item.url] = CmsDepot(
                name: item.name,
                url: item.url,
                subscriptionId: subscriptionId.isEmpty ? item.subscriptionId : subscriptionId,
                isPrivate: isPrivate || item.isPrivate
            )
        }
        let mergedDepots = order.compactMap { byUrl[$0] }
        let activeName = resolved.activeDepotName.isEmpty ? depot.name : resolved.activeDepotName
        let finalWarehouse = !warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? warehouseUrl
            : resolved.warehouseUrl
        let mergedConfig = CmsConfig(
            sites: resolved.config.sites,
            lives: resolved.config.lives,
            depots: mergedDepots,
            parses: resolved.config.parses,
            rules: resolved.config.rules,
            ads: resolved.config.ads,
            spider: resolved.config.spider
        )
        if !effectivePrivate {
            NetdiskCredentialSyncBridge.extractAndImportMissingCredentials(
                fromNonPrivateConfig: mergedConfig,
                storage: storage
            )
        }
        return ResolvedSubscriptionInput(
            rawContent: resolved.rawContent,
            origin: resolved.origin,
            warehouseUrl: finalWarehouse,
            activeDepotUrl: resolved.origin,
            activeDepotName: activeName,
            depots: mergedDepots,
            config: mergedConfig
        )
    }

    /// Resolves and merges 2+ selected sub-depots concurrently (bounded to max 6 concurrent tasks
    /// with per-depot timeout auto-skip and live progress callbacks) into a single unified JSON
    /// config while preserving deterministic `selectedDepots` ordering, per-depot site grouping,
    /// per-depot `spider` JAR preservation, and relative URL normalization.
    public func mergeDepots(
        _ selectedDepots: [CmsDepot],
        allDepots: [CmsDepot],
        warehouseUrl: String = "",
        defaultGroup: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        perDepotTimeoutSeconds: TimeInterval = 8.0,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> ResolvedSubscriptionInput {
        guard !selectedDepots.isEmpty else {
            throw MarcoError.invalidFormat("请至少选择一个子仓库")
        }

        struct DepotResolveOutcome: Sendable {
            let index: Int
            let depot: CmsDepot
            let result: Result<ResolvedSubscriptionInput, Error>
        }

        let totalDepots = selectedDepots.count
        let maxConcurrency = min(6, totalDepots)
        let effectiveTimeout = max(0.05, perDepotTimeoutSeconds)
        var outcomesByIndex = [Int: DepotResolveOutcome](minimumCapacity: totalDepots)
        var completedCount = 0

        try await withThrowingTaskGroup(of: DepotResolveOutcome.self) { group in
            var nextIndex = 0
            func enqueueNext() {
                guard nextIndex < totalDepots else { return }
                let idx = nextIndex
                let depot = selectedDepots[idx]
                nextIndex += 1
                group.addTask { [self] in
                    try Task.checkCancellation()
                    let label = depot.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let displayLabel = label.isEmpty ? "子仓 \(idx + 1)" : label
                    do {
                        let resolved = try await Self.withTimeout(
                            seconds: effectiveTimeout,
                            timeoutMessage: "子仓库「\(displayLabel)」读取超时（\(Int(effectiveTimeout.rounded()))s）"
                        ) { [self] in
                            try await self.resolveSubscriptionInput(
                                urlInput: depot.url,
                                defaultGroup: depot.name.isEmpty ? defaultGroup : depot.name,
                                isPrivate: isPrivate || depot.isPrivate,
                                subscriptionId: subscriptionId,
                                defaultName: depot.name,
                                totalTimeoutSeconds: effectiveTimeout
                            )
                        }
                        return DepotResolveOutcome(index: idx, depot: depot, result: .success(resolved))
                    } catch is CancellationError {
                        if Task.isCancelled {
                            throw CancellationError()
                        }
                        return DepotResolveOutcome(
                            index: idx,
                            depot: depot,
                            result: .failure(MarcoError.networkFailure("子仓库「\(displayLabel)」读取超时"))
                        )
                    } catch {
                        return DepotResolveOutcome(index: idx, depot: depot, result: .failure(error))
                    }
                }
            }

            for _ in 0..<maxConcurrency {
                enqueueNext()
            }

            while let outcome = try await group.next() {
                outcomesByIndex[outcome.index] = outcome
                completedCount += 1
                onProgress?(completedCount, totalDepots, outcome.depot.name)
                enqueueNext()
            }
        }

        var mergedSiteMaps: [[String: Any]] = []
        var mergedLiveMaps: [Any] = []
        var mergedParseMaps: [[String: Any]] = []
        var mergedRuleMaps: [[String: Any]] = []
        var mergedAds: [String] = []
        var seenSiteKeys = Set<String>()
        var seenLiveKeys = Set<String>()
        var seenParseUrls = Set<String>()
        var seenAds = Set<String>()

        var directoryOrder: [String] = []
        var directoryByUrl: [String: CmsDepot] = [:]
        for d in allDepots {
            if directoryByUrl[d.url] == nil { directoryOrder.append(d.url) }
            directoryByUrl[d.url] = d
        }

        var succeededNames: [String] = []
        var lastError: Error?

        for idx in 0..<totalDepots {
            try Task.checkCancellation()
            guard let outcome = outcomesByIndex[idx] else { continue }
            let depot = outcome.depot
            let resolved: ResolvedSubscriptionInput
            switch outcome.result {
            case .failure(let error):
                lastError = error
                continue
            case .success(let value):
                resolved = value
            }

            for discovered in resolved.depots {
                if directoryByUrl[discovered.url] == nil { directoryOrder.append(discovered.url) }
                directoryByUrl[discovered.url] = discovered
            }

            let depotLabel = depot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (resolved.activeDepotName.isEmpty ? "子仓 \(succeededNames.count + 1)" : resolved.activeDepotName)
                : depot.name.trimmingCharacters(in: .whitespacesAndNewlines)

            let cleaned = ConfigDecoder.stripJsonComments(ConfigDecoder.unpackConfigText(resolved.rawContent))
            if let data = cleaned.data(using: .utf8),
               let rawAny = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
               let rootObj = rawAny as? [String: Any]
            {
                let leafSpiderRaw = (rootObj["spider"] as? String) ?? (rootObj["jar"] as? String) ?? ""
                let leafSpider = CmsParser.normalizeJarDeclaration(origin: resolved.origin, declaration: leafSpiderRaw)

                if let rawSites = rootObj["sites"] as? [Any] {
                    for (siteIdx, entry) in rawSites.enumerated() {
                        guard var siteObj = entry as? [String: Any] else { continue }
                        let rawApi = (siteObj["api"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        guard !rawApi.isEmpty else { continue }
                        siteObj["api"] = CmsParser.resolveUrl(base: resolved.origin, relative: rawApi)
                        siteObj["_marco_origin"] = resolved.origin
                        let rawKey = ((siteObj["key"] as? String) ?? (siteObj["name"] as? String) ?? "site-\(siteIdx)")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        var uniqueKey = rawKey.isEmpty ? "site-\(siteIdx)" : rawKey
                        if !seenSiteKeys.insert(uniqueKey).inserted {
                            uniqueKey = "\(uniqueKey)_\(succeededNames.count + 1)_\(siteIdx)"
                            seenSiteKeys.insert(uniqueKey)
                        }
                        siteObj["key"] = uniqueKey
                        let existingGroup = (siteObj["group"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if existingGroup.isEmpty {
                            siteObj["group"] = depotLabel
                        }
                        let existingJar = (siteObj["jar"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if !existingJar.isEmpty {
                            siteObj["jar"] = CmsParser.normalizeJarDeclaration(origin: resolved.origin, declaration: existingJar)
                        } else if !leafSpider.isEmpty {
                            siteObj["jar"] = leafSpider
                        }
                        if let playUrlStr = siteObj["playUrl"] as? String {
                            let t = playUrlStr.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty && !t.lowercased().hasPrefix("http") {
                                siteObj["playUrl"] = CmsParser.resolveUrl(base: resolved.origin, relative: t)
                            }
                        }
                        if let extStr = siteObj["ext"] as? String {
                            let t = extStr.trimmingCharacters(in: .whitespacesAndNewlines)
                            if rawApi.lowercased() == "csp_drpy",
                               !ConfigDecoder.looksLikeScript(t),
                               !t.hasPrefix("{")
                            {
                                siteObj["ext"] = CmsParser.resolveUrl(base: resolved.origin, relative: t)
                            } else {
                                siteObj["ext"] = CmsParser.resolveRelativeExtString(extStr, origin: resolved.origin)
                            }
                        } else if let extMap = siteObj["ext"] as? [String: Any] {
                            siteObj["ext"] = CmsParser.resolveRelativeExtMap(extMap, origin: resolved.origin)
                        }
                        mergedSiteMaps.append(siteObj)
                    }
                }

                let rawLives: [Any] = {
                    if let arr = rootObj["lives"] as? [Any] { return arr }
                    if let single = rootObj["lives"], !(single is NSNull) { return [single] }
                    return []
                }()
                for entry in rawLives {
                    if let urlStr = entry as? String {
                        let resolvedLive = CmsParser.resolveUrl(base: resolved.origin, relative: urlStr)
                        if seenLiveKeys.insert(resolvedLive.lowercased()).inserted {
                            mergedLiveMaps.append([
                                "name": depotLabel,
                                "url": resolvedLive,
                                "group": depotLabel,
                                "_marco_origin": resolved.origin,
                            ])
                        }
                    } else if var liveObj = entry as? [String: Any] {
                        liveObj["_marco_origin"] = resolved.origin
                        let rawUrl = (liveObj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let resolvedLive = rawUrl.isEmpty ? "" : CmsParser.resolveUrl(base: resolved.origin, relative: rawUrl)
                        if !resolvedLive.isEmpty { liveObj["url"] = resolvedLive }
                        let rawApi = (liveObj["api"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if !rawApi.isEmpty {
                            liveObj["api"] = CmsParser.resolveUrl(base: resolved.origin, relative: rawApi)
                        }
                        if let rawLiveJar = liveObj["jar"] as? String, !rawLiveJar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            liveObj["jar"] = CmsParser.normalizeJarDeclaration(origin: resolved.origin, declaration: rawLiveJar)
                        } else if !leafSpider.isEmpty {
                            liveObj["jar"] = leafSpider
                        }
                        if let rawLiveExt = liveObj["ext"] as? String {
                            liveObj["ext"] = CmsParser.resolveRelativeExtString(rawLiveExt, origin: resolved.origin)
                        } else if let liveExtMap = liveObj["ext"] as? [String: Any] {
                            liveObj["ext"] = CmsParser.resolveRelativeExtMap(liveExtMap, origin: resolved.origin)
                        }
                        let existingGroup = (liveObj["group"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if existingGroup.isEmpty { liveObj["group"] = depotLabel }
                        let dedupKey = (!resolvedLive.isEmpty ? resolvedLive : rawApi).lowercased()
                        if dedupKey.isEmpty || seenLiveKeys.insert(dedupKey).inserted {
                            mergedLiveMaps.append(liveObj)
                        }
                    }
                }

                if let rawParses = rootObj["parses"] as? [Any] {
                    for entry in rawParses {
                        guard var p = entry as? [String: Any],
                              let rawPUrl = (p["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !rawPUrl.isEmpty
                        else { continue }
                        let resolvedPUrl = CmsParser.resolveUrl(base: resolved.origin, relative: rawPUrl)
                        guard seenParseUrls.insert(resolvedPUrl).inserted else { continue }
                        p["url"] = resolvedPUrl
                        mergedParseMaps.append(p)
                    }
                }

                if let rawRules = rootObj["rules"] as? [Any] {
                    for entry in rawRules {
                        if let r = entry as? [String: Any] {
                            mergedRuleMaps.append(r)
                        }
                    }
                }

                if let rawAds = rootObj["ads"] as? [Any] {
                    for entry in rawAds {
                        if let s = entry as? String {
                            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty && seenAds.insert(t.lowercased()).inserted {
                                mergedAds.append(t)
                            }
                        }
                    }
                }
            } else {
                // Fallback when a sub-depot resolved to M3U/TXT/XML/Script rather than JSON object
                for site in resolved.config.sites {
                    var uniqueKey = site.rawKey
                    if !seenSiteKeys.insert(uniqueKey).inserted {
                        uniqueKey = "\(uniqueKey)_\(succeededNames.count + 1)"
                        seenSiteKeys.insert(uniqueKey)
                    }
                    mergedSiteMaps.append([
                        "key": uniqueKey,
                        "name": site.name,
                        "type": site.type,
                        "api": site.api,
                        "ext": site.ext,
                        "group": depotLabel,
                    ])
                }
                for live in resolved.config.lives {
                    if seenLiveKeys.insert(live.url.lowercased()).inserted {
                        mergedLiveMaps.append(["name": live.name, "url": live.url, "group": depotLabel])
                    }
                }
            }

            succeededNames.append(depotLabel)
        }

        guard !succeededNames.isEmpty else {
            throw lastError ?? MarcoError.networkFailure("所选子仓库均无法读取，合并失败")
        }

        let mergedDepots = directoryOrder.compactMap { directoryByUrl[$0] }
        let combinedObj: [String: Any] = [
            "sites": mergedSiteMaps,
            "lives": mergedLiveMaps,
            "parses": mergedParseMaps,
            "rules": mergedRuleMaps,
            "ads": mergedAds,
        ]
        let combinedData = try JSONSerialization.data(withJSONObject: combinedObj, options: [.withoutEscapingSlashes])
        let combinedJson = String(decoding: combinedData, as: UTF8.self)
        let parsed = try CmsParser.parseConfig(
            combinedJson,
            origin: warehouseUrl,
            defaultGroup: defaultGroup,
            isPrivate: isPrivate,
            subscriptionId: subscriptionId
        )
        let summaryLabel = succeededNames.count == 1
            ? succeededNames[0]
            : "已合并 \(succeededNames.count) 个子仓"
        let finalConfig = CmsConfig(
            sites: parsed.sites,
            lives: parsed.lives,
            depots: mergedDepots,
            parses: parsed.parses,
            rules: parsed.rules,
            ads: parsed.ads,
            spider: parsed.spider
        )
        return ResolvedSubscriptionInput(
            rawContent: combinedJson,
            origin: warehouseUrl,
            warehouseUrl: warehouseUrl,
            activeDepotUrl: warehouseUrl,
            activeDepotName: summaryLabel,
            depots: mergedDepots,
            config: finalConfig
        )
    }

    // MARK: - CMS Browse / Detail / Search

    private static let catpawQueryComponentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/!")
        return allowed
    }()

    public static func encodeCatPawQueryComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: catpawQueryComponentAllowed) ?? value
    }

    public static func appendCatPawQuery(_ baseApi: String, params: [(String, String)]) -> String {
        guard !params.isEmpty else { return baseApi }
        let encoded = params.map { key, value in
            "\(encodeCatPawQueryComponent(key))=\(encodeCatPawQueryComponent(value))"
        }
        let sep = baseApi.contains("?") ? "&" : "?"
        return baseApi + sep + encoded.joined(separator: "&")
    }

    public static func isCatPawHttpT4Api(_ api: String) -> Bool {
        let trimmed = api.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("catpaw://"),
              let comps = URLComponents(string: trimmed),
              let host = comps.host?.lowercased(),
              CatpawSourceHost.isValidBundleHash(host)
        else {
            return false
        }
        let path = comps.path.lowercased()
        return path == "/api"
            || path.hasPrefix("/api/")
            || path == "/t4"
            || path.hasSuffix("/t4")
    }

    public static func catpawSiteBundleHash(_ site: CmsSite) -> String? {
        let trimmed = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("catpaw://"),
              let comps = URLComponents(string: trimmed),
              let host = comps.host?.lowercased(),
              CatpawSourceHost.isValidBundleHash(host)
        else {
            return nil
        }
        return host
    }

    public static func isDoubanGuideSite(_ site: CmsSite) -> Bool {
        if CspBridge.isDoubanSite(site) {
            return true
        }
        let lowerApi = site.api.lowercased()
        let lowerKey = site.sourceKey.lowercased()
        let lowerFullKey = site.key.lowercased()
        return lowerApi.contains("douban") || lowerKey.contains("douban") || lowerFullKey.contains("douban")
    }

    public static func wrapCatPawEpisodes(_ video: CmsVideo) -> CmsVideo {
        guard !video.lines.isEmpty else { return video }
        var copy = video
        copy.lines = video.lines.map { line in
            let rawFlag = line.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? line.name : line.id
            let wrappedEpisodes = line.episodes.map { ep -> CmsEpisode in
                let rawUrl = ep.url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawUrl.isEmpty else { return ep }
                let lower = rawUrl.lowercased()
                let isHttpDirectMedia = (lower.hasPrefix("http://")
                    || lower.hasPrefix("https://")
                    || lower.hasPrefix("rtmp://")
                    || lower.hasPrefix("rtsp://"))
                    && ep.isDirectPlayable
                let isNetdiskOrShare = ep.isNetdiskUrl
                    || isMarcoNativeNetdiskUri(rawUrl)
                    || NetdiskShareResolver.isSharePageOrCustomScheme(rawUrl)
                    || CloudShareUrlNormalizer.extendedCloudProviderForUrl(rawUrl) != nil
                let isKnownCustomScheme = ep.isScriptEpisode
                    || ep.isExternalLibraryUrl
                    || lower.hasPrefix("catpaw://")
                    || lower.hasPrefix("file://")
                    || lower.hasPrefix("magnet:")
                if isHttpDirectMedia || isNetdiskOrShare || isKnownCustomScheme {
                    return ep
                }
                var wrapped = ep
                wrapped.url = "mmpaw://play?flag=\(encodeCatPawQueryComponent(rawFlag))&id=\(encodeCatPawQueryComponent(rawUrl))"
                return wrapped
            }
            return CmsLine(id: line.id, name: line.name, episodes: wrappedEpisodes)
        }
        return copy
    }

    private static func catpawApiAlreadyHasQueryParam(_ api: String, name: String) -> Bool {
        guard let comps = URLComponents(string: api),
              let items = comps.queryItems
        else {
            return false
        }
        let target = name.lowercased()
        return items.contains { $0.name.lowercased() == target }
    }

    private func catpawFallbackBundleFetcher(
        isPrivate: Bool,
        storage: IOSStorageManager?,
        userAgent: String = CmsClient.tvBoxUserAgent
    ) -> CatpawSourceHost.BundleSourceFetcher {
        return { [weak self] url in
            guard let self = self else { throw MarcoError.cancelled }
            let (data, _) = try await self.fetchRawData(
                from: url,
                headers: ["User-Agent": userAgent],
                isPrivate: isPrivate,
                storage: storage ?? .shared,
                retryUaFallback: false
            )
            return data
        }
    }

    internal func materializeEffectiveSite(
        _ site: CmsSite,
        storage: IOSStorageManager? = nil
    ) async -> CmsSite {
        var materialized: CmsSite
        if let rule = SpiderPluginRegistry.shared.matchAdapterRule(for: site) {
            materialized = rule.materializeSite(site)
        } else {
            materialized = site
        }

        // Capture the original pre-decoded extension BEFORE any decoding or credential injection so EVERY
        // Guard extractor (`apptt-v1`, `t4-v1`, `fty-v1`, etc.) always receives the authentic raw token.
        let originalRawExt: String? = {
            if let existing = materialized.rawExtension, !existing.isEmpty {
                return existing
            }
            return materialized.ext.isEmpty ? nil : materialized.ext
        }()
        if materialized.isGuardPortedSource && materialized.rawExtension == nil {
            materialized.rawExtension = originalRawExt
        }

        // Automatically decode FTY `fty_0_0_` / shifted / base64-wrapped extensions so native Swift engines
        // (AppGet, CspRuleEngines, CspBridge, MacCmsHtmlFallback, Wogg, Netdisk) receive plaintext JSON/URL,
        // while preserving `rawExtension` for Guard extractors that expect the original raw token.
        let trimmedExt = materialized.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        var preservedRawExt = originalRawExt
        if !trimmedExt.isEmpty
            && !trimmedExt.hasPrefix("{")
            && !trimmedExt.hasPrefix("[")
            && !trimmedExt.lowercased().hasPrefix("http://")
            && !trimmedExt.lowercased().hasPrefix("https://")
        {
            let pluginRef = materialized.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            var jarData: Data?
            if trimmedExt.hasPrefix("fty_0_0_") && !pluginRef.isEmpty {
                if let cached = JarDexAnalyzer.cachedJarBytesIfFresh(reference: pluginRef, headers: materialized.headers) {
                    jarData = cached
                } else if let fetched = try? await JarDexAnalyzer.fetchJarBytes(
                    reference: pluginRef,
                    headers: materialized.headers,
                    fetcher: makeBytesFetcher(isPrivate: materialized.isEffectivelyPrivate)
                ) {
                    jarData = fetched.data
                }
            } else if !pluginRef.isEmpty {
                jarData = JarDexAnalyzer.cachedJarBytesIfFresh(reference: pluginRef, headers: materialized.headers)
            }
            let decodedExt = JarDexAnalyzer.decodeGuardExtension(trimmedExt, jarData: jarData)
            if decodedExt != trimmedExt && !decodedExt.isEmpty {
                preservedRawExt = preservedRawExt ?? materialized.ext
                materialized.rawExtension = preservedRawExt
                materialized.ext = decodedExt
            }
        }

        guard !materialized.isEffectivelyPrivate else {
            return materialized
        }
        var injected: CmsSite
        if let storage = storage {
            injected = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: materialized, storage: storage)
        } else {
            injected = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: materialized)
        }
        if injected.isGuardPortedSource {
            if let preservedRawExt, !preservedRawExt.isEmpty {
                injected.rawExtension = preservedRawExt
            }
        } else if injected.ext != materialized.ext && injected.rawExtension == materialized.rawExtension {
            injected.rawExtension = injected.ext
        }
        return injected
    }

    public func fetchHome(
        site rawSite: CmsSite,
        storage: IOSStorageManager? = nil
    ) async throws -> SiteHomePayload {
        let fetchStart = Date()
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        var payload: SiteHomePayload
        var isClassicMacCms = false
        var alreadyProbedFirstCategory = false

        if site.isExternalMediaLibrary, let storage = storage {
            payload = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: session)
        } else if site.isM3uVodApi {
            let raw = try await loadM3uVodPayload(site: site)
            let (cats, listing) = try CmsParser.parseM3uVodHome(raw, origin: m3uOrigin(for: site))
            payload = SiteHomePayload(categories: cats, listing: listing)
        } else if site.isCatPaw {
            let siteBundleHash = Self.catpawSiteBundleHash(site)
            let healFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
            if Self.isCatPawHttpT4Api(site.api) {
                let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                var homeParams: [(String, String)] = []
                if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                    homeParams.append(("ext", rawExt))
                }
                let homePath = Self.appendCatPawQuery(site.api, params: homeParams)
                let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                    try await catpawHost.callEndpoint(
                        path: homePath,
                        body: [:],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ),
                    fallbackHash: siteBundleHash
                )
                let categories = CmsParser.parseCategories(raw)
                let parsedFilters = CmsParser.parseFilters(raw)
                var listing = try CmsParser.parseListing(raw)
                if listing.videos.isEmpty,
                   let firstCat = categories.first,
                   !firstCat.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    alreadyProbedFirstCategory = true
                    var catParams: [(String, String)] = [
                        ("ac", "detail"),
                        ("t", firstCat.id.trimmingCharacters(in: .whitespacesAndNewlines)),
                        ("pg", "1"),
                    ]
                    if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                        catParams.append(("ext", rawExt))
                    }
                    let catPath = Self.appendCatPawQuery(site.api, params: catParams)
                    if let rawCat = try? await catpawHost.callEndpoint(
                        path: catPath,
                        body: [:],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ) {
                        let catRaw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(rawCat, fallbackHash: siteBundleHash)
                        if let catListing = try? CmsParser.parseListing(catRaw),
                           !catListing.videos.isEmpty
                        {
                            listing = catListing
                        }
                    }
                }
                payload = SiteHomePayload(categories: categories, listing: listing, filters: parsedFilters)
            } else {
                let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                    try await catpawHost.callEndpoint(
                        path: "/home",
                        body: ["site": sitePayloadDict(site)],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ),
                    fallbackHash: siteBundleHash
                )
                let categories = CmsParser.parseCategories(raw)
                let parsedFilters = CmsParser.parseFilters(raw)
                var listing = try CmsParser.parseListing(raw)
                if listing.videos.isEmpty,
                   let rawVod = try? await catpawHost.callEndpoint(
                       path: "/homeVod",
                       body: ["site": sitePayloadDict(site)],
                       storage: storage,
                       subscriptionId: site.subscriptionId,
                       isPrivate: site.isEffectivelyPrivate,
                       bundleFetcher: healFetcher
                   )
                {
                    let vodRaw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(rawVod, fallbackHash: siteBundleHash)
                    if let vodListing = try? CmsParser.parseListing(vodRaw),
                       !vodListing.videos.isEmpty
                    {
                        listing = vodListing
                    }
                }
                payload = SiteHomePayload(categories: categories, listing: listing, filters: parsedFilters)
            }
        } else if site.isPythonSource {
            if !site.isEffectivelyPrivate, let storage = storage {
                await pythonHost.syncNetdiskSandboxFiles(from: storage)
            }
            let src = try await loadPythonSource(for: site)
            payload = try await pythonHost.homeContent(site: site, scriptSource: src)
            if !payload.categories.isEmpty && payload.listing.videos.isEmpty {
                alreadyProbedFirstCategory = true
            }
        } else if site.isCspRuleEngine {
            payload = try await CspRuleEngines.homeContent(
                site: site,
                jarBytesFetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
            )
        } else if site.isWoggSource {
            payload = try await woggSource.homeContent(
                site: site,
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchBytes: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate)
            )
        } else if site.isWoggNetdiskSource {
            payload = try await woggNetdiskSource.homeContent(site: site)
        } else if site.isAppGetNativeSource {
            payload = try await appGetClient.fetchHome(site: site)
        } else if site.isNetdiskSearchSource {
            payload = try await netdiskSearchSource.fetchHome(site: site)
        } else if site.isCspBridgeBuiltin {
            let result = try await cspBridge.homeContent(site: site)
            let listing = CmsListing(page: 1, pageCount: 1, videos: result.videos, filters: result.filters)
            payload = SiteHomePayload(categories: result.categories, listing: listing, filters: result.filters)
        } else if site.hasQuickJsAdapter {
            do {
                switch try await getOrCreateScriptHost(for: site) {
                case .js(let host):
                    payload = try await host.homeContent(filter: true)
                    alreadyProbedFirstCategory = host.didProbeFirstCategoryInLastHome
                        || (!payload.categories.isEmpty && payload.listing.videos.isEmpty)
                case .drpy(let host):
                    payload = try await host.homeContent(filter: true)
                    alreadyProbedFirstCategory = host.didProbeFirstCategoryInLastHome
                        || (!payload.categories.isEmpty && payload.listing.videos.isEmpty)
                }
            } catch {
                if error is CancellationError { throw error }
                if site.isGuardPortedSource, site.hasJarDexFallback,
                   let fallbackPayload = try? await fetchHomeViaJarFallback(site: site),
                   (!fallbackPayload.categories.isEmpty || !fallbackPayload.listing.videos.isEmpty)
                {
                    payload = fallbackPayload
                } else {
                    throw error
                }
            }
        } else if site.isMacCmsHtmlFallbackSource {
            payload = try await htmlFallbackSource.fetchHome(site: site)
        } else {
            var jarFallbackPayload: SiteHomePayload?
            var jarFallbackError: Error?
            if site.hasJarDexFallback {
                do {
                    jarFallbackPayload = try await fetchHomeViaJarFallback(site: site)
                } catch {
                    if error is CancellationError { throw error }
                    jarFallbackError = error
                }
            }

            if let fallbackPayload = jarFallbackPayload {
                payload = fallbackPayload
            } else if let storage = storage, SpiderPluginRegistry.shared.canGatewayHandle(site) || (!site.supported && storage.spiderGatewayConfig().isActive) {
                let gwConfig = storage.spiderGatewayConfig()
                let raw = try await gatewayClient.invoke(
                    config: gwConfig,
                    site: site,
                    action: "home",
                    params: ["filter": true]
                )
                let categories = CmsParser.parseCategories(raw)
                let parsedFilters = CmsParser.parseFilters(raw)
                var listing = try CmsParser.parseListing(raw)
                if listing.videos.isEmpty,
                   let vodRaw = try? await gatewayClient.invoke(
                       config: gwConfig,
                       site: site,
                       action: "homeVod",
                       params: [:]
                   ),
                   let vodListing = try? CmsParser.parseListing(vodRaw),
                   !vodListing.videos.isEmpty
                {
                    listing = vodListing
                }
                payload = SiteHomePayload(categories: categories, listing: listing, filters: parsedFilters)
            } else if let jarErr = jarFallbackError {
                throw jarErr
            } else {
                guard site.supported else {
                    throw MarcoError.unsupportedSite(site.unsupportedReason)
                }
                guard site.isHttpApi else {
                    throw MarcoError.unsupportedSite("当前片源接口暂未完成原生适配（\(site.api)）")
                }

                if site.type == 4 {
                    let body = try await fetchT4Text(site: site, params: [:])
                    let categories = CmsParser.parseCategories(body)
                    let parsedFilters = CmsParser.parseFilters(body)
                    let listing = try CmsParser.parseListing(body)
                    payload = SiteHomePayload(categories: categories, listing: listing, filters: parsedFilters)
                } else {
                    isClassicMacCms = true
                    let catUrl = appendQuery(site.api, params: ["ac": "list"])
                    let catBody = try await fetchSiteApiText(from: catUrl, site: site)
                    let categories = CmsParser.parseCategories(catBody)

                    let primaryAc = (site.type == 0) ? "videolist" : "detail"
                    let secondaryAc = (site.type == 0) ? "detail" : "videolist"
                    var listing = CmsListing()
                    for ac in [primaryAc, secondaryAc] {
                        let u = appendQuery(site.api, params: ["ac": ac, "pg": "1"])
                        if let body = try? await fetchSiteApiText(from: u, site: site),
                           let parsed = try? CmsParser.parseListing(body),
                           !parsed.videos.isEmpty
                        {
                            listing = parsed
                            break
                        }
                    }
                    if listing.videos.isEmpty {
                        try CmsParser.validateCmsJsonEnvelope(catBody)
                        listing = try CmsParser.parseListing(catBody)
                    }
                    payload = SiteHomePayload(categories: categories, listing: listing, filters: listing.filters)
                }
            }
        }

        // Unified post-fetch fallback: if home returned categories but empty videos,
        // probe remaining fallback categories (skipping index 0 if already probed by script host)
        // within an overall 7.5s cascade budget without throwing if fallback itself fails.
        if !site.isM3uVodApi && !site.isNetdiskSearchSource && payload.listing.videos.isEmpty && !payload.categories.isEmpty {
            let totalFallbackBudget: TimeInterval = 7.5
            let startIdx = alreadyProbedFirstCategory ? 1 : 0
            let maxCategoryProbes = isClassicMacCms ? 1 : min(2, payload.categories.count)
            if startIdx < maxCategoryProbes {
                for idx in startIdx..<maxCategoryProbes {
                    try Task.checkCancellation()
                    let remaining = totalFallbackBudget - Date().timeIntervalSince(fetchStart)
                    guard remaining > 1.5 else { break }
                    let catId = payload.categories[idx].id.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !catId.isEmpty else { continue }
                    if var catListing = try? await Self.withTimeout(
                        seconds: remaining,
                        timeoutMessage: "分类兜底加载超时"
                    ) { [self] in
                        try await self.fetchCategory(
                            site: site,
                            categoryId: catId,
                            page: 1,
                            filters: [:],
                            storage: storage
                        )
                    }, !catListing.videos.isEmpty {
                        if catListing.filters.isEmpty && !payload.filters.isEmpty {
                            catListing.filters = payload.filters
                        }
                        payload = SiteHomePayload(
                            categories: payload.categories,
                            listing: catListing,
                            filters: payload.filters.isEmpty ? catListing.filters : payload.filters
                        )
                        break
                    }
                }
            }
        }

        if payload.categories.isEmpty && !payload.listing.videos.isEmpty {
            payload = SiteHomePayload(
                categories: [CmsCategory(id: "all", name: "精选")],
                listing: payload.listing,
                filters: payload.filters
            )
        }
        return payload
    }

    public func fetchCategory(
        site rawSite: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        storage: IOSStorageManager? = nil
    ) async throws -> CmsListing {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        if site.isExternalMediaLibrary, let storage = storage {
            return try await ExternalMediaLibraryDispatcher.list(
                site: site,
                categoryId: categoryId,
                query: "",
                page: page,
                storage: storage,
                session: session
            )
        }
        if site.isM3uVodApi {
            let raw = try await loadM3uVodPayload(site: site)
            let (_, allListing) = try CmsParser.parseM3uVodHome(raw, origin: m3uOrigin(for: site))
            if categoryId.isEmpty || categoryId == "all" { return allListing }
            let filtered = allListing.videos.filter { $0.tag == categoryId || $0.remarks == categoryId }
            return CmsListing(page: 1, pageCount: 1, videos: filtered)
        }
        if site.isCatPaw {
            let siteBundleHash = Self.catpawSiteBundleHash(site)
            let healFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
            if Self.isCatPawHttpT4Api(site.api) {
                var params: [(String, String)] = [
                    ("ac", "detail"),
                    ("pg", "\(max(1, page))"),
                ]
                if !categoryId.isEmpty && categoryId != "all" {
                    params.append(("t", categoryId))
                }
                let nonEmptyFilters = filters.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if !nonEmptyFilters.isEmpty,
                   let extData = try? JSONSerialization.data(withJSONObject: nonEmptyFilters, options: [.sortedKeys])
                {
                    params.append(("ext", extData.base64EncodedString()))
                } else {
                    let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                        params.append(("ext", rawExt))
                    }
                }
                let catPath = Self.appendCatPawQuery(site.api, params: params)
                let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                    try await catpawHost.callEndpoint(
                        path: catPath,
                        body: [:],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ),
                    fallbackHash: siteBundleHash
                )
                return try CmsParser.parseListing(raw)
            }
            let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                try await catpawHost.callEndpoint(
                    path: "/category",
                    body: ["site": sitePayloadDict(site), "tid": categoryId, "pg": max(1, page), "ext": filters],
                    storage: storage,
                    subscriptionId: site.subscriptionId,
                    isPrivate: site.isEffectivelyPrivate,
                    bundleFetcher: healFetcher
                ),
                fallbackHash: siteBundleHash
            )
            return try CmsParser.parseListing(raw)
        }
        if site.isPythonSource {
            if !site.isEffectivelyPrivate, let storage = storage {
                await pythonHost.syncNetdiskSandboxFiles(from: storage)
            }
            let src = try await loadPythonSource(for: site)
            return try await pythonHost.categoryContent(site: site, scriptSource: src, tid: categoryId, page: page, extend: filters)
        }
        if site.isCspRuleEngine {
            return try await CspRuleEngines.categoryContent(
                site: site,
                categoryId: categoryId,
                page: page,
                filters: filters,
                jarBytesFetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
            )
        }
        if site.isWoggSource {
            return try await woggSource.categoryContent(
                site: site,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchBytes: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate)
            )
        }
        if site.isWoggNetdiskSource {
            return try await woggNetdiskSource.categoryContent(site: site, categoryId: categoryId, page: page, filters: filters)
        }
        if site.isAppGetNativeSource {
            return try await appGetClient.fetchCategory(site: site, categoryId: categoryId, page: page, filters: filters)
        }
        if site.isNetdiskSearchSource {
            return try await netdiskSearchSource.fetchCategory(site: site, categoryId: categoryId, page: page, filters: filters)
        }
        if site.isCspBridgeBuiltin {
            return try await cspBridge.categoryContent(site: site, categoryId: categoryId, page: page, filters: filters)
        }
        if site.hasQuickJsAdapter {
            do {
                switch try await getOrCreateScriptHost(for: site) {
                case .js(let host): return try await host.categoryContent(tid: categoryId, page: page, filter: true, extend: filters)
                case .drpy(let host): return try await host.categoryContent(tid: categoryId, page: page, filter: true, extend: filters)
                }
            } catch {
                if error is CancellationError { throw error }
                if site.isGuardPortedSource, site.hasJarDexFallback,
                   let fallbackListing = try? await fetchCategoryViaJarFallback(site: site, categoryId: categoryId, page: page, filters: filters),
                   !fallbackListing.videos.isEmpty
                {
                    return fallbackListing
                }
                throw error
            }
        }
        if site.isMacCmsHtmlFallbackSource {
            return try await htmlFallbackSource.fetchCategory(site: site, categoryId: categoryId, page: page, filters: filters)
        }
        var jarFallbackError: Error?
        if site.hasJarDexFallback {
            do {
                if let fallbackListing = try await fetchCategoryViaJarFallback(
                    site: site,
                    categoryId: categoryId,
                    page: page,
                    filters: filters
                ) {
                    return fallbackListing
                }
            } catch {
                if error is CancellationError { throw error }
                jarFallbackError = error
            }
        }
        if let storage = storage, SpiderPluginRegistry.shared.canGatewayHandle(site) || (!site.supported && storage.spiderGatewayConfig().isActive) {
            let raw = try await gatewayClient.invoke(
                config: storage.spiderGatewayConfig(),
                site: site,
                action: "category",
                params: ["tid": categoryId, "pg": max(1, page), "filter": true, "extend": filters]
            )
            return try CmsParser.parseListing(raw)
        }
        if let jarErr = jarFallbackError {
            throw jarErr
        }

        guard site.supported else { throw MarcoError.unsupportedSite(site.unsupportedReason) }
        guard site.isHttpApi else {
            throw MarcoError.unsupportedSite("当前片源接口暂未完成原生适配（\(site.api)）")
        }

        if site.type == 4 {
            var params: [String: String] = ["pg": "\(max(1, page))"]
            if !categoryId.isEmpty && categoryId != "all" { params["t"] = categoryId }
            if !filters.isEmpty, let extData = try? JSONSerialization.data(withJSONObject: filters) {
                params["ext"] = extData.base64EncodedString()
            }
            let body = try await fetchT4Text(site: site, params: params)
            return try CmsParser.parseListing(body)
        }

        let primaryAc = (site.type == 0) ? "videolist" : "detail"
        let secondaryAc = (site.type == 0) ? "detail" : "videolist"
        var lastBody = ""
        for ac in [primaryAc, secondaryAc] {
            var params: [String: String] = ["ac": ac, "pg": "\(max(1, page))"]
            if !categoryId.isEmpty && categoryId != "all" { params["t"] = categoryId }
            for (k, v) in filters where !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lowerK = k.lowercased()
                if ["area", "year", "class", "by", "lang", "letter", "sort"].contains(lowerK) {
                    params[lowerK] = v
                }
            }
            if let body = try? await fetchSiteApiText(from: appendQuery(site.api, params: params), site: site) {
                lastBody = body
                let parsed = try CmsParser.parseListing(body)
                if !parsed.videos.isEmpty || ac == secondaryAc {
                    return parsed
                }
            }
        }
        try CmsParser.validateCmsJsonEnvelope(lastBody)
        return try CmsParser.parseListing(lastBody)
    }

    public func fetchDetail(
        site rawSite: CmsSite,
        video: CmsVideo,
        storage: IOSStorageManager? = nil,
        forceRefresh: Bool = false
    ) async throws -> CmsVideo {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        if !forceRefresh, !video.id.isEmpty,
           let cached = peekFreshCachedDetail(siteKey: site.key, videoId: video.id),
           !hasPendingDetailRetry(siteKey: site.key, videoId: video.id)
        {
            return sortDetailLines(cached, storage: storage)
        }

        let (detailed, bypassShareExpansion) = try await fetchRawUnexpandedDetail(
            site: site,
            video: video,
            storage: storage
        )
        if bypassShareExpansion {
            return detailed
        }

        // Unified 5-drive cloud-share expansion pipeline across ALL engines!
        let (expanded, hadTransientShareError) = await expandMmShareLines(detailed, storage: storage)
        let sorted = sortDetailLines(expanded, storage: storage)
        if !video.id.isEmpty {
            storeDetailCache(siteKey: site.key, videoId: video.id, video: sorted, hadTransientShareError: hadTransientShareError)
        }
        return sorted
    }

    /// Fast two-stage detail fetch that expands only the top `primaryLimit` prioritized cloud shares
    /// before returning, then expands any remaining shares asynchronously via `onRemainingExpanded`.
    public func fetchDetailFastTwoStage(
        site rawSite: CmsSite,
        video: CmsVideo,
        storage: IOSStorageManager? = nil,
        forceRefresh: Bool = false,
        primaryLimit: Int = 2,
        stage1TimeoutSeconds: TimeInterval = 3.2,
        onRemainingExpanded: (@Sendable (CmsVideo) -> Void)? = nil
    ) async throws -> CmsVideo {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        if !forceRefresh, !video.id.isEmpty,
           let cached = peekFreshCachedDetail(siteKey: site.key, videoId: video.id),
           !hasPendingDetailRetry(siteKey: site.key, videoId: video.id)
        {
            return sortDetailLines(cached, storage: storage)
        }

        let (detailed, bypassShareExpansion) = try await fetchRawUnexpandedDetail(
            site: site,
            video: video,
            storage: storage
        )
        if bypassShareExpansion {
            return detailed
        }

        let siteKey = site.key
        let videoId = video.id
        let wrappedOnRemaining: (@Sendable (CmsVideo) -> Void)? = onRemainingExpanded.map { callback in
            { [weak self] mergedVideo in
                if let self = self, !videoId.isEmpty {
                    self.storeDetailCache(
                        siteKey: siteKey,
                        videoId: videoId,
                        video: mergedVideo,
                        hadTransientShareError: false
                    )
                }
                callback(mergedVideo)
            }
        }

        let stage1 = await expandMmShareLinesTwoStage(
            detailed,
            storage: storage,
            primaryLimit: primaryLimit,
            stage1TimeoutSeconds: stage1TimeoutSeconds,
            onRemainingExpanded: wrappedOnRemaining
        )
        let sortedStage1 = sortDetailLines(stage1.video, storage: storage)
        if !videoId.isEmpty {
            let pendingFull = stage1.hadTransientError || stage1.remainingShareCount > 0
            storeDetailCache(
                siteKey: siteKey,
                videoId: videoId,
                video: sortedStage1,
                hadTransientShareError: pendingFull
            )
        }
        return sortedStage1
    }

    private func fetchRawUnexpandedDetail(
        site: CmsSite,
        video: CmsVideo,
        storage: IOSStorageManager?
    ) async throws -> (video: CmsVideo, bypassShareExpansion: Bool) {
        var detailed: CmsVideo
        if site.isExternalMediaLibrary, let storage = storage {
            let external = try await ExternalMediaLibraryDispatcher.detail(site: site, fallback: video, storage: storage, session: session)
            return (external, true)
        } else if site.isM3uVodApi {
            return (video, true)
        } else if site.isCatPaw {
            let siteBundleHash = Self.catpawSiteBundleHash(site)
            let healFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
            if Self.isCatPawHttpT4Api(site.api) {
                var detailParams: [(String, String)] = [
                    ("ac", "detail"),
                    ("ids", video.id),
                ]
                let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                    detailParams.append(("ext", rawExt))
                }
                let detailPath = Self.appendCatPawQuery(site.api, params: detailParams)
                if Self.isDoubanGuideSite(site) {
                    if !video.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        do {
                            let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                                try await catpawHost.callEndpoint(
                                    path: detailPath,
                                    body: [:],
                                    storage: storage,
                                    subscriptionId: site.subscriptionId,
                                    isPrivate: site.isEffectivelyPrivate,
                                    bundleFetcher: healFetcher
                                ),
                                fallbackHash: siteBundleHash
                            )
                            if let parsed = try? CmsParser.parseListing(raw).videos.first {
                                detailed = Self.wrapCatPawEpisodes(mergeVideoFallback(primary: parsed, fallback: video))
                            } else {
                                detailed = video
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            detailed = video
                        }
                    } else {
                        detailed = video
                    }
                } else {
                    let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                        try await catpawHost.callEndpoint(
                            path: detailPath,
                            body: [:],
                            storage: storage,
                            subscriptionId: site.subscriptionId,
                            isPrivate: site.isEffectivelyPrivate,
                            bundleFetcher: healFetcher
                        ),
                        fallbackHash: siteBundleHash
                    )
                    if let parsed = try CmsParser.parseListing(raw).videos.first {
                        detailed = Self.wrapCatPawEpisodes(mergeVideoFallback(primary: parsed, fallback: video))
                    } else {
                        detailed = video
                    }
                }
            } else {
                let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                    try await catpawHost.callEndpoint(
                        path: "/detail",
                        body: ["site": sitePayloadDict(site), "id": video.id],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ),
                    fallbackHash: siteBundleHash
                )
                if let parsed = try CmsParser.parseListing(raw).videos.first {
                    detailed = Self.wrapCatPawEpisodes(mergeVideoFallback(primary: parsed, fallback: video))
                } else {
                    detailed = video
                }
            }
        } else if site.isPythonSource {
            if !site.isEffectivelyPrivate, let storage = storage {
                await pythonHost.syncNetdiskSandboxFiles(from: storage)
            }
            let src = try await loadPythonSource(for: site)
            if let parsed = try await pythonHost.detailContent(site: site, scriptSource: src, ids: [video.id]) {
                detailed = mergeVideoFallback(primary: parsed, fallback: video)
            } else {
                detailed = video
            }
        } else if site.isCspRuleEngine {
            detailed = try await CspRuleEngines.detailContent(
                site: site,
                video: video,
                jarBytesFetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
            )
        } else if site.isWoggSource {
            detailed = try await woggSource.detailContent(
                site: site,
                video: video,
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchBytes: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                expandShares: false,
                storage: storage
            )
        } else if site.isWoggNetdiskSource {
            detailed = try await woggNetdiskSource.detailContent(site: site, video: video)
        } else if site.isAppGetNativeSource {
            detailed = mergeVideoFallback(
                primary: try await appGetClient.fetchDetail(site: site, video: video),
                fallback: video
            )
        } else if site.isNetdiskSearchSource {
            detailed = mergeVideoFallback(
                primary: try await netdiskSearchSource.fetchDetail(site: site, video: video),
                fallback: video
            )
        } else if site.isCspBridgeBuiltin {
            detailed = try await cspBridge.detailContent(site: site, video: video)
        } else if site.hasQuickJsAdapter {
            do {
                let parsed: CmsVideo?
                switch try await getOrCreateScriptHost(for: site) {
                case .js(let host): parsed = try await host.detailContent(ids: [video.id])
                case .drpy(let host): parsed = try await host.detailContent(ids: [video.id])
                }
                if let parsed = parsed {
                    detailed = mergeVideoFallback(primary: parsed, fallback: video)
                } else {
                    detailed = video
                }
            } catch {
                if error is CancellationError { throw error }
                if site.isGuardPortedSource, site.hasJarDexFallback,
                   let fallbackDetail = try? await fetchDetailViaJarFallback(site: site, video: video),
                   !fallbackDetail.lines.isEmpty
                {
                    detailed = mergeVideoFallback(primary: fallbackDetail, fallback: video)
                } else {
                    throw error
                }
            }
        } else if site.isMacCmsHtmlFallbackSource {
            detailed = mergeVideoFallback(
                primary: try await htmlFallbackSource.fetchDetail(site: site, video: video),
                fallback: video
            )
        } else {
            var jarFallbackDetail: CmsVideo?
            var jarFallbackError: Error?
            if site.hasJarDexFallback {
                do {
                    jarFallbackDetail = try await fetchDetailViaJarFallback(site: site, video: video)
                } catch {
                    if error is CancellationError { throw error }
                    jarFallbackError = error
                }
            }

            if let fallbackDetail = jarFallbackDetail {
                detailed = mergeVideoFallback(primary: fallbackDetail, fallback: video)
            } else if let storage = storage, SpiderPluginRegistry.shared.canGatewayHandle(site) || (!site.supported && storage.spiderGatewayConfig().isActive) {
                let raw = try await gatewayClient.invoke(
                    config: storage.spiderGatewayConfig(),
                    site: site,
                    action: "detail",
                    params: ["ids": [video.id]]
                )
                if let parsed = try CmsParser.parseListing(raw).videos.first {
                    detailed = mergeVideoFallback(primary: parsed, fallback: video)
                } else {
                    detailed = video
                }
            } else if let jarErr = jarFallbackError {
                throw jarErr
            } else {
                guard site.supported else { throw MarcoError.unsupportedSite(site.unsupportedReason) }
                guard site.isHttpApi else {
                    throw MarcoError.unsupportedSite("当前片源接口暂未完成原生适配（\(site.api)）")
                }
                if site.type == 4 {
                    let body = try await fetchT4Text(site: site, params: ["ids": video.id])
                    if let parsed = try CmsParser.parseListing(body).videos.first {
                        detailed = mergeVideoFallback(primary: parsed, fallback: video)
                    } else {
                        detailed = video
                    }
                } else {
                    let primaryAc = (site.type == 0) ? "videolist" : "detail"
                    let secondaryAc = (site.type == 0) ? "detail" : "videolist"
                    var resolvedDetail: CmsVideo?
                    for ac in [primaryAc, secondaryAc] {
                        if let body = try? await fetchSiteApiText(from: appendQuery(site.api, params: ["ac": ac, "ids": video.id]), site: site),
                           let parsed = try? CmsParser.parseListing(body).videos.first
                        {
                            resolvedDetail = mergeVideoFallback(primary: parsed, fallback: video)
                            if !parsed.lines.isEmpty || ac == secondaryAc {
                                break
                            }
                        }
                    }
                    detailed = resolvedDetail ?? video
                }
            }
        }

        return (detailed, false)
    }

    private struct PrioritizedShareTarget: Hashable, Sendable {
        let canonicalUrl: String
        let provider: String
    }

    private struct ShareExpansionBatchResult: Sendable {
        let expandedByUrl: [String: [CmsEpisode]]
        let transientFailedUrls: Set<String>
        let successWarnings: [String]
        let failureWarnings: [String]
        let hadTransientError: Bool

        var warnings: [String] {
            expandedByUrl.isEmpty ? (successWarnings + failureWarnings) : successWarnings
        }
    }

    private enum ShareExpansionOutcome: Sendable {
        case expanded(url: String, episodes: [CmsEpisode], warnings: [String])
        case withdrawn(url: String, reason: String)
        case transientError(url: String, reason: String)
    }

    private static func isAlreadyExpandedSingleFileUri(_ rawUrl: String) -> Bool {
        let lower = rawUrl.lowercased()
        if lower.hasPrefix("mmshare://") || lower.hasPrefix("push://") {
            return false
        }
        guard let comps = URLComponents(string: rawUrl),
              let scheme = comps.scheme?.lowercased(),
              scheme.hasPrefix("mm"),
              let items = comps.queryItems
        else {
            return false
        }
        return items.contains { item in
            let key = item.name.lowercased()
            return (key == "fid" || key == "file_id")
                && !(item.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Jointly scans `ep.url` + `ep.name` + `line.name` context so passcodes embedded in
    /// episode titles (`夸克[提取码:8888]`) or line names (`夸克网盘(提取码8888)`) are extracted
    /// and attached before calling `listShare`.
    private static func canonicalShareTarget(
        for episode: CmsEpisode,
        lineName: String
    ) -> (canonicalUrl: String, provider: String)? {
        let raw = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isAlreadyExpandedSingleFileUri(raw) else { return nil }
        let context = [episode.name, lineName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let enriched = context.isEmpty
            ? raw
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(raw, context: context)
        guard let normalized = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(enriched, strictClipboard: false)) ?? nil,
              let provider = CloudShareUrlNormalizer.cloudProviderForShare(normalized)
        else {
            return nil
        }
        let finalUrl = context.isEmpty
            ? normalized
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(normalized, context: context)
        return (finalUrl, provider)
    }

    private func collectPrioritizedShareTargets(
        from video: CmsVideo,
        storage: IOSStorageManager?
    ) -> [PrioritizedShareTarget] {
        var uniqueShares: [PrioritizedShareTarget] = []
        var seenShares = Set<String>()
        for line in video.lines {
            for ep in line.episodes {
                guard let resolved = Self.canonicalShareTarget(for: ep, lineName: line.name) else {
                    continue
                }
                if seenShares.insert(resolved.canonicalUrl).inserted {
                    uniqueShares.append(
                        PrioritizedShareTarget(
                            canonicalUrl: resolved.canonicalUrl,
                            provider: resolved.provider
                        )
                    )
                }
            }
        }
        guard !uniqueShares.isEmpty else { return [] }

        let prefs = storage?.preferences() ?? PlaybackPreferences()
        let driveOrder = prefs.netdiskDriveOrder.isEmpty
            ? NetdiskProvider.defaultOrder.map(\.rawValue)
            : prefs.netdiskDriveOrder
        let loggedIn = Set(storage?.loggedInNetdiskDrives() ?? [])

        // Prioritize logged-in drives, then guest-playable drives (UC / 123), then user drive order before capping to 10 shares.
        uniqueShares.sort { a, b in
            let aTier: Int
            let bTier: Int
            if prefs.prioritizeLoggedInDrives {
                aTier = loggedIn.contains(a.provider) ? 0 : (Self.isGuestPlayableNetdiskDrive(a.provider) ? 1 : 2)
                bTier = loggedIn.contains(b.provider) ? 0 : (Self.isGuestPlayableNetdiskDrive(b.provider) ? 1 : 2)
            } else {
                aTier = 0
                bTier = 0
            }
            if aTier != bTier { return aTier < bTier }
            let aIdx = driveOrder.firstIndex(of: a.provider) ?? 99
            let bIdx = driveOrder.firstIndex(of: b.provider) ?? 99
            return aIdx < bIdx
        }
        return Array(uniqueShares.prefix(Self.maxExpandedSharesPerDetail))
    }

    private func expandShareTargetsBatch(
        _ targets: [PrioritizedShareTarget],
        storage: IOSStorageManager?,
        maxConcurrency: Int,
        timeoutSeconds: TimeInterval
    ) async -> ShareExpansionBatchResult {
        guard !targets.isEmpty else {
            return ShareExpansionBatchResult(
                expandedByUrl: [:],
                transientFailedUrls: [],
                successWarnings: [],
                failureWarnings: [],
                hadTransientError: false
            )
        }

        let shareClient = self.cloudShareClient
        let cookieLookup: (@Sendable (String) -> String?)? = storage.map { st in
            { driveKey in
                let cred = st.netdiskCredential(for: driveKey)
                return cred.isEmpty ? nil : cred
            }
        }
        let workerCap = max(1, min(maxConcurrency, targets.count))
        let clampedTimeout = max(0.5, timeoutSeconds)

        var expandedByUrl: [String: [CmsEpisode]] = [:]
        var transientFailedUrls = Set<String>()
        var successWarnings: [String] = []
        var failureWarnings: [String] = []
        var hadTransient = false

        await withTaskGroup(of: ShareExpansionOutcome.self) { group in
            var nextIndex = 0
            func enqueueOne() {
                guard nextIndex < targets.count else { return }
                let target = targets[nextIndex]
                nextIndex += 1
                group.addTask {
                    do {
                        let listed = try await Self.withTimeout(seconds: clampedTimeout) {
                            try await shareClient.listShare(rawUrl: target.canonicalUrl, cookieProvider: cookieLookup)
                        }
                        let eps = shareClient.toEpisodes(listed)
                        if eps.isEmpty {
                            return .withdrawn(url: target.canonicalUrl, reason: "网盘分享内未发现可播放视频文件")
                        }
                        return .expanded(url: target.canonicalUrl, episodes: eps, warnings: listed.warnings)
                    } catch {
                        let msg = error.localizedDescription
                        let lower = msg.lowercased()
                        let isTransientOrAuth: Bool = {
                            if let marcoErr = error as? MarcoError {
                                switch marcoErr {
                                case .netdiskAuthRequired, .netdiskSessionExpired, .cancelled:
                                    return true
                                default:
                                    break
                                }
                            }
                            return lower.contains("403")
                                || lower.contains("429")
                                || lower.contains("500")
                                || lower.contains("502")
                                || lower.contains("503")
                                || lower.contains("504")
                                || lower.contains("5xx")
                                || lower.contains("限流")
                                || lower.contains("波动")
                                || lower.contains("超时")
                                || lower.contains("timeout")
                                || lower.contains("timed out")
                                || lower.contains("登录")
                                || lower.contains("授权")
                                || lower.contains("繁忙")
                                || lower.contains("受限")
                                || lower.contains("临时错误")
                        }()
                        let isWithdrawn = !isTransientOrAuth && (
                            lower.contains("失效")
                            || lower.contains("取消")
                            || lower.contains("不存在")
                            || lower.contains("已删除")
                            || lower.contains("压缩包")
                            || lower.contains("404")
                        )
                        if isWithdrawn {
                            return .withdrawn(url: target.canonicalUrl, reason: msg)
                        }
                        return .transientError(url: target.canonicalUrl, reason: msg)
                    }
                }
            }

            for _ in 0..<workerCap {
                enqueueOne()
            }

            for await outcome in group {
                switch outcome {
                case .expanded(let url, let episodes, let shareWarnings):
                    expandedByUrl[url] = episodes
                    detailCacheLock.lock()
                    detailShareEpisodeCache[url] = episodes
                    detailCacheLock.unlock()
                    for w in shareWarnings where !w.isEmpty && !successWarnings.contains(w) {
                        successWarnings.append(w)
                    }
                case .withdrawn(_, let reason):
                    if !reason.isEmpty && !failureWarnings.contains(reason) {
                        failureWarnings.append(reason)
                    }
                case .transientError(let url, let reason):
                    hadTransient = true
                    detailCacheLock.lock()
                    let previous = detailShareEpisodeCache[url]
                    detailCacheLock.unlock()
                    if let previous = previous, !previous.isEmpty {
                        expandedByUrl[url] = previous
                    } else {
                        transientFailedUrls.insert(url)
                    }
                    if !reason.isEmpty && !failureWarnings.contains(reason) {
                        failureWarnings.append(reason)
                    }
                }
                enqueueOne()
            }
        }

        return ShareExpansionBatchResult(
            expandedByUrl: expandedByUrl,
            transientFailedUrls: transientFailedUrls,
            successWarnings: successWarnings,
            failureWarnings: failureWarnings,
            hadTransientError: hadTransient
        )
    }

    private func buildVideoWithExpandedShares(
        _ video: CmsVideo,
        expandedByUrl: [String: [CmsEpisode]],
        placeholderUrls: Set<String> = [],
        extraWarnings: [String],
        fallbackToOriginalWhenEmpty: Bool
    ) -> CmsVideo {
        var outputLines: [CmsLine] = []

        for line in video.lines {
            var directEpisodes: [CmsEpisode] = []
            var shareEntries: [(ep: CmsEpisode, canonical: String, provider: String)] = []
            for ep in line.episodes {
                if let resolved = Self.canonicalShareTarget(for: ep, lineName: line.name) {
                    shareEntries.append((ep, resolved.canonicalUrl, resolved.provider))
                } else {
                    directEpisodes.append(ep)
                }
            }
            if !directEpisodes.isEmpty {
                outputLines.append(CmsLine(id: line.id, name: line.name, episodes: directEpisodes))
            }
            if shareEntries.isEmpty { continue }

            var emittedCount = 0
            for entry in shareEntries {
                let baseLabel: String = {
                    let clean = line.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { return clean }
                    return NetdiskProvider.fromKey(entry.provider)?.displayName ?? "网盘线路"
                }()
                if let expandedEps = expandedByUrl[entry.canonical], !expandedEps.isEmpty {
                    emittedCount += 1
                    let finalName = shareEntries.count > 1 ? "\(baseLabel) \(emittedCount)" : baseLabel
                    let finalId = "\(line.id)|\(entry.canonical)"
                    outputLines.append(CmsLine(id: finalId, name: finalName, episodes: expandedEps))
                } else if placeholderUrls.contains(entry.canonical) {
                    emittedCount += 1
                    let finalName = shareEntries.count > 1 ? "\(baseLabel) \(emittedCount)" : baseLabel
                    let finalId = "\(line.id)|\(entry.canonical)"
                    let placeholderEpisode = CmsEpisode(
                        name: "正在展开剧集…",
                        url: entry.ep.url,
                        originalFileName: "正在展开剧集…",
                        nameIsGenerated: true
                    )
                    outputLines.append(CmsLine(id: finalId, name: finalName, episodes: [placeholderEpisode]))
                }
            }
        }

        var warnings = video.sourceWarnings
        for w in extraWarnings where !w.isEmpty && !warnings.contains(w) {
            warnings.append(w)
        }

        let finalLines = outputLines.isEmpty && fallbackToOriginalWhenEmpty ? video.lines : outputLines
        var updated = video
        updated.lines = finalLines
        updated.sourceWarnings = warnings
        return updated
    }

    /// Expands any `mmshare://` or raw 11-drive share URLs found in ANY engine's `CmsVideo.lines`
    /// concurrently into full multi-episode `CmsEpisode` lists, sorted by `netdiskDriveOrder`.
    public func expandMmShareLines(
        _ video: CmsVideo,
        storage: IOSStorageManager? = nil
    ) async -> (video: CmsVideo, hadTransientError: Bool) {
        let cappedShares = collectPrioritizedShareTargets(from: video, storage: storage)
        guard !cappedShares.isEmpty else {
            return (video, false)
        }

        let batch = await expandShareTargetsBatch(
            cappedShares,
            storage: storage,
            maxConcurrency: Self.maxShareExpansionConcurrency,
            timeoutSeconds: Self.shareExpansionTimeoutSeconds
        )
        let hasValidExpanded = !batch.expandedByUrl.isEmpty
        let effectiveWarnings = hasValidExpanded ? batch.successWarnings : (batch.successWarnings + batch.failureWarnings)
        let updated = buildVideoWithExpandedShares(
            video,
            expandedByUrl: batch.expandedByUrl,
            extraWarnings: effectiveWarnings,
            fallbackToOriginalWhenEmpty: batch.hadTransientError
        )
        let effectiveTransient = hasValidExpanded ? false : batch.hadTransientError
        return (updated, effectiveTransient)
    }

    /// Two-stage share expansion: expands the top `primaryLimit` prioritized shares immediately
    /// (Stage 1) within `stage1TimeoutSeconds` so playback can start right away (emitting fast
    /// `"正在展开剧集…"` placeholder lines if any Stage 1 share times out), then asynchronously
    /// expands any timed-out Stage 1 + remaining Stage 2 shares and delivers the merged sorted
    /// `CmsVideo` via `onRemainingExpanded`.
    public func expandMmShareLinesTwoStage(
        _ video: CmsVideo,
        storage: IOSStorageManager? = nil,
        primaryLimit: Int = 2,
        stage1TimeoutSeconds: TimeInterval = 3.2,
        onRemainingExpanded: (@Sendable (CmsVideo) -> Void)? = nil
    ) async -> (video: CmsVideo, remainingShareCount: Int, hadTransientError: Bool) {
        let prioritizedShares = collectPrioritizedShareTargets(from: video, storage: storage)
        guard !prioritizedShares.isEmpty else {
            return (video, 0, false)
        }

        let splitCount = max(1, primaryLimit)
        let stage1Shares = Array(prioritizedShares.prefix(splitCount))
        let baseStage2Shares = Array(prioritizedShares.dropFirst(stage1Shares.count))

        let stage1Concurrency = max(1, min(stage1Shares.count, Self.maxShareExpansionConcurrency))
        let stage1Batch = await expandShareTargetsBatch(
            stage1Shares,
            storage: storage,
            maxConcurrency: stage1Concurrency,
            timeoutSeconds: stage1TimeoutSeconds
        )

        let timedOutStage1Shares = stage1Shares.filter { stage1Batch.transientFailedUrls.contains($0.canonicalUrl) }
        let stage2Shares = timedOutStage1Shares + baseStage2Shares

        var placeholderUrls = stage1Batch.transientFailedUrls
        if stage1Batch.expandedByUrl.isEmpty && placeholderUrls.isEmpty && !stage2Shares.isEmpty {
            placeholderUrls = Set(stage2Shares.map(\.canonicalUrl))
        }

        let stage1HasValid = !stage1Batch.expandedByUrl.isEmpty
        let stage1ExtraWarnings = stage1HasValid
            ? stage1Batch.successWarnings
            : (stage1Batch.successWarnings + stage1Batch.failureWarnings)
        let stage1Video = buildVideoWithExpandedShares(
            video,
            expandedByUrl: stage1Batch.expandedByUrl,
            placeholderUrls: placeholderUrls,
            extraWarnings: stage1ExtraWarnings,
            fallbackToOriginalWhenEmpty: stage1Batch.hadTransientError || !stage2Shares.isEmpty
        )
        let sortedStage1 = sortDetailLines(stage1Video, storage: storage)

        if !stage2Shares.isEmpty, let onRemaining = onRemainingExpanded {
            let stage1Expanded = stage1Batch.expandedByUrl
            let stage1SuccessWarnings = stage1Batch.successWarnings
            let stage1FailureWarnings = stage1Batch.failureWarnings
            let stage1Transient = stage1Batch.hadTransientError
            let originalVideo = video
            Task { [weak self] in
                guard let self = self else { return }
                let stage2Batch = await self.expandShareTargetsBatch(
                    stage2Shares,
                    storage: storage,
                    maxConcurrency: Self.maxShareExpansionConcurrency,
                    timeoutSeconds: 15.0
                )
                var combinedExpanded = stage1Expanded
                for (url, episodes) in stage2Batch.expandedByUrl {
                    combinedExpanded[url] = episodes
                }
                var combinedSuccessWarnings = stage1SuccessWarnings
                for w in stage2Batch.successWarnings where !w.isEmpty && !combinedSuccessWarnings.contains(w) {
                    combinedSuccessWarnings.append(w)
                }
                var combinedFailureWarnings = stage1FailureWarnings
                for w in stage2Batch.failureWarnings where !w.isEmpty && !combinedFailureWarnings.contains(w) {
                    combinedFailureWarnings.append(w)
                }
                let mergedHasValid = !combinedExpanded.isEmpty
                let mergedExtraWarnings = mergedHasValid
                    ? combinedSuccessWarnings
                    : (combinedSuccessWarnings + combinedFailureWarnings)
                let anyTransient = stage1Transient || stage2Batch.hadTransientError
                let mergedVideo = self.buildVideoWithExpandedShares(
                    originalVideo,
                    expandedByUrl: combinedExpanded,
                    extraWarnings: mergedExtraWarnings,
                    fallbackToOriginalWhenEmpty: anyTransient
                )
                let sortedMerged = self.sortDetailLines(mergedVideo, storage: storage)
                onRemaining(sortedMerged)
            }
        }

        let stage1EffectiveTransient = stage1HasValid ? false : stage1Batch.hadTransientError
        return (sortedStage1, stage2Shares.count, stage1EffectiveTransient)
    }

    private func sortDetailLines(_ video: CmsVideo, storage: IOSStorageManager?) -> CmsVideo {
        guard video.lines.count > 1 else { return video }
        let prefs = storage?.preferences() ?? PlaybackPreferences()
        let loggedIn = Set(storage?.loggedInNetdiskDrives() ?? [])
        var copy = video
        copy.lines = Self.sortLinesByNetdiskPreference(
            video.lines,
            driveOrder: prefs.netdiskDriveOrder,
            loggedInDrives: loggedIn,
            prioritizeLoggedIn: prefs.prioritizeLoggedInDrives,
            preferredQuality: prefs.preferredQuality
        )
        return copy
    }

    /// Returns `true` for cloud drives that support guest/unauthenticated direct or transcode playback (`uc` and `pan123`).
    public static func isGuestPlayableNetdiskDrive(_ driveKey: String?) -> Bool {
        guard let raw = driveKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else {
            return false
        }
        return raw == "uc" || raw == "pan123" || raw == "123" || raw == "123pan"
    }

    /// Classifies a playback line into a 4-tier playability priority:
    /// - `0`: Logged-in netdisk line (top priority)
    /// - `1`: Guest-playable netdisk line (`uc` / `pan123`)
    /// - `2`: Direct VOD / non-netdisk line (playable without netdisk login)
    /// - `3`: Unlogged auth-required netdisk line (demoted below direct VOD)
    public static func netdiskLinePlayabilityTier(
        _ line: CmsLine,
        loggedInDrives: Set<String>
    ) -> Int {
        let driveKey = line.netdiskDriveKey
        let isNetdisk = driveKey != nil || line.isNetdiskLine
        if !isNetdisk {
            return 2
        }
        if let key = driveKey, loggedInDrives.contains(key) {
            return 0
        }
        if isGuestPlayableNetdiskDrive(driveKey) {
            return 1
        }
        return 3
    }

    public static func sortLinesByNetdiskPreference(
        _ lines: [CmsLine],
        driveOrder: [String],
        loggedInDrives: Set<String>,
        prioritizeLoggedIn: Bool = true,
        preferredQuality: String = "auto"
    ) -> [CmsLine] {
        guard lines.count > 1 else { return lines }
        let normPref = preferredQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normPref == "default" {
            return lines
        }
        let is1080pDirect = (normPref == "1080p_direct" || normPref == "1080p")
        let is4kNetdisk = (normPref == "4k_netdisk" || normPref == "4k_hdr")

        func effectiveRank(for line: CmsLine) -> Int {
            let tier = netdiskLinePlayabilityTier(line, loggedInDrives: loggedInDrives)
            let isNetdisk = (tier != 2)
            if is1080pDirect {
                if !prioritizeLoggedIn {
                    return isNetdisk ? 1 : 0
                }
                // Direct VOD (2) -> Logged-in netdisk (0) -> Guest-playable netdisk (1) -> Unlogged netdisk (3)
                switch tier {
                case 2: return 0
                case 0: return 1
                case 1: return 2
                default: return 3
                }
            }
            if prioritizeLoggedIn {
                // Logged-in netdisk (0) -> Guest-playable netdisk (1) -> Direct VOD (2) -> Unlogged netdisk (3)
                return tier
            }
            if is4kNetdisk {
                return isNetdisk ? 0 : 1
            }
            return 0
        }

        let indexed = Array(lines.enumerated())
        let sorted = indexed.sorted { a, b in
            let aRank = effectiveRank(for: a.element)
            let bRank = effectiveRank(for: b.element)
            if aRank != bRank { return aRank < bRank }

            let aDrive = a.element.netdiskDriveKey
            let bDrive = b.element.netdiskDriveKey
            let aIsNetdisk = aDrive != nil || a.element.isNetdiskLine
            let bIsNetdisk = bDrive != nil || b.element.isNetdiskLine
            if aIsNetdisk && bIsNetdisk {
                let aOrder = aDrive.flatMap { driveOrder.firstIndex(of: $0) } ?? 99
                let bOrder = bDrive.flatMap { driveOrder.firstIndex(of: $0) } ?? 99
                if aOrder != bOrder { return aOrder < bOrder }
            }
            return a.offset < b.offset
        }
        return sorted.map(\.element)
    }

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        timeoutMessage: String? = nil,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clamped = max(0.05, seconds)
        let message = timeoutMessage ?? "网盘目录展开超时（\(Int(clamped.rounded()))s）"
        return try await marcoWithHardTimeout(
            seconds: clamped,
            timeoutError: MarcoError.networkFailure(message),
            operation: operation
        )
    }

    public static func isGenericPlaceholderVodId(_ rawId: String) -> Bool {
        let lower = rawId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.isEmpty || lower == "msearch" || lower.hasPrefix("msearch:") || lower == "search" || lower == "vod_search"
    }

    public func fetchDetailWithSameSiteRecovery(
        site: CmsSite,
        video: CmsVideo,
        storage: IOSStorageManager? = nil
    ) async throws -> CmsVideo {
        let primaryError: Error?
        do {
            let detailed = try await fetchDetail(site: site, video: video, storage: storage)
            if !detailed.lines.isEmpty && detailed.lines.contains(where: { !$0.episodes.isEmpty }) {
                return detailed
            }
            primaryError = nil
        } catch {
            primaryError = error
        }

        let cleanTitle = CspBridge.searchTitleForVideo(video)
        guard !cleanTitle.isEmpty, site.searchable else {
            if let err = primaryError { throw err }
            return video
        }

        let targetIdentity = WorkAggregationService.extractIdentity(from: video)
        if let candidates = try? await search(site: site, keyword: cleanTitle, page: 1, storage: storage),
           !candidates.isEmpty
        {
            let strictMatches = candidates.filter { cand in
                guard !Self.isGenericPlaceholderVodId(cand.id), cand.id != video.id else { return false }
                let candIdentity = WorkAggregationService.extractIdentity(from: cand)
                return WorkAggregationService.isSameWorkIdentity(targetIdentity, candIdentity)
            }
            if let matched = strictMatches.first {
                if let recovered = try? await fetchDetail(site: site, video: matched, storage: storage),
                   !recovered.lines.isEmpty
                {
                    return recovered
                }
            }
        }

        if let err = primaryError { throw err }
        return video
    }

    private static let trailerOrClipRegex = try! NSRegularExpression(
        pattern: #"(?:预告|先导片|花絮|特辑|片花|剪辑|解说|速看|陪看|纯享|彩蛋|\b(?:trailer|teaser|clip|preview|pv)\b)"#,
        options: [.caseInsensitive]
    )

    private static func looksLikeTrailerOrClip(title: String, remarks: String) -> Bool {
        let combined = "\(title) \(remarks)"
        return trailerOrClipRegex.firstMatch(in: combined, range: NSRange(combined.startIndex..., in: combined)) != nil
    }

    private struct RankedProbeCandidate: Sendable {
        let site: CmsSite
        let siteOrder: Int
        let hitIndex: Int
        let video: CmsVideo
        let identity: WorkIdentity
        let titleMatchScore: Int
        let exactYearMatch: Bool
    }

    /// Classifies fast native/lightweight sites (`true` -> 8-slot Fast Lane) vs heavy spider runtimes
    /// like Python/CatPaw/JAR (`false` -> isolated 4-slot Deep-Water Lane) so slow runtimes never
    /// starve fast JSON/XML/Wogg/External/QuickJS hits.
    public static func isFastLaneSite(_ site: CmsSite) -> Bool {
        if site.isPythonSource || site.isCatPaw || site.hasJarDexFallback {
            return false
        }
        if site.type == 0
            || site.type == 1
            || site.isExternalMediaLibrary
            || site.isM3uVodApi
            || site.isNetdiskSite
            || (site.isJavaScriptSource && !site.isCatPaw)
        {
            return true
        }
        return false
    }

    private struct IndexedCandidateSite: Sendable {
        let order: Int
        let site: CmsSite
    }

    private final class CrossSiteFirstHitState: @unchecked Sendable {
        private let lock = NSLock()
        private var winner: (site: CmsSite, detail: CmsVideo)?
        private var hasClaimedFirstMatchedCard = false
        private var emittedSourceIds = Set<String>()

        var hasWinner: Bool {
            lock.lock()
            defer { lock.unlock() }
            return winner != nil
        }

        func tryClaimFirstMatchedCard() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !hasClaimedFirstMatchedCard else { return false }
            hasClaimedFirstMatchedCard = true
            return true
        }

        func tryClaimWinner(site: CmsSite, detail: CmsVideo) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard winner == nil else { return false }
            winner = (site, detail)
            return true
        }

        func currentWinner() -> (site: CmsSite, detail: CmsVideo)? {
            lock.lock()
            defer { lock.unlock() }
            return winner
        }

        func markSourceEmitted(_ id: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return emittedSourceIds.insert(id).inserted
        }
    }

    private static func matchCrossSiteProbeCandidates(
        hits: [CmsVideo],
        site: CmsSite,
        siteOrder: Int,
        query: String,
        targetIdentity: WorkIdentity,
        targetIsTrailerOrClip: Bool
    ) -> [RankedProbeCandidate] {
        var matched: [RankedProbeCandidate] = []
        var seenIds = Set<String>()
        for (hitIdx, hit) in hits.enumerated() {
            let trimmedId = hit.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Self.isGenericPlaceholderVodId(trimmedId),
                  trimmedId != "0",
                  seenIds.insert(hit.id).inserted
            else { continue }

            let candId = WorkAggregationService.extractIdentity(from: hit)
            guard targetIdentity.workForm == candId.workForm else { continue }
            if !targetIsTrailerOrClip && Self.looksLikeTrailerOrClip(title: hit.title, remarks: hit.remarks) {
                continue
            }

            var exactYearMatch = false
            if let y1 = targetIdentity.year, let y2 = candId.year {
                guard abs(y1 - y2) <= 1 else { continue }
                exactYearMatch = (y1 == y2)
            }

            let sameIdentity = WorkAggregationService.isSameWorkIdentity(targetIdentity, candId)
            let rawTitleScore = CuratedDiscoveryService.titleMatchScore(
                targetTitle: query,
                candidateTitle: hit.title
            )
            if !sameIdentity {
                guard rawTitleScore >= 80 else { continue }
                if let s1 = targetIdentity.seasonNumber,
                   let s2 = candId.seasonNumber,
                   s1 != s2
                {
                    continue
                }
            }

            let effectiveScore = sameIdentity ? max(rawTitleScore, 95) : rawTitleScore
            matched.append(
                RankedProbeCandidate(
                    site: site,
                    siteOrder: siteOrder,
                    hitIndex: hitIdx,
                    video: hit,
                    identity: candId,
                    titleMatchScore: effectiveScore,
                    exactYearMatch: exactYearMatch
                )
            )
        }

        matched.sort { lhs, rhs in
            if lhs.titleMatchScore != rhs.titleMatchScore {
                return lhs.titleMatchScore > rhs.titleMatchScore
            }
            if lhs.exactYearMatch != rhs.exactYearMatch {
                return lhs.exactYearMatch && !rhs.exactYearMatch
            }
            return lhs.hitIndex < rhs.hitIndex
        }
        return matched
    }

    private func runCrossSiteRaceLane(
        laneSites: [IndexedCandidateSite],
        laneConcurrency: Int,
        laneSearchTimeout: TimeInterval,
        detailTimeout: TimeInterval,
        video: CmsVideo,
        query: String,
        targetIdentity: WorkIdentity,
        targetIsTrailerOrClip: Bool,
        storage: IOSStorageManager?,
        cancelAfterFirstHit: Bool,
        raceState: CrossSiteFirstHitState,
        onFirstMatchedCard: (@Sendable (CmsSite, CmsVideo) -> Void)?,
        onFirstPlayable: (@Sendable (CmsSite, CmsVideo) -> Void)?,
        onAdditionalSource: (@Sendable (WorkSourceRef) -> Void)?
    ) async -> Bool {
        guard !laneSites.isEmpty else { return false }
        let workerLimit = max(1, min(laneConcurrency, laneSites.count))
        var laneClaimedFirst = false

        await withTaskGroup(of: Bool.self) { group in
            var nextIndex = 0

            func enqueueOne() {
                guard nextIndex < laneSites.count, !Task.isCancelled else { return }
                if cancelAfterFirstHit && raceState.hasWinner { return }
                let entry = laneSites[nextIndex]
                nextIndex += 1
                let siteOrder = entry.order
                let site = entry.site
                group.addTask { [weak self] in
                    guard let self = self, !Task.isCancelled else { return false }
                    if cancelAfterFirstHit && raceState.hasWinner { return false }

                    let searchStartedAt = Date()
                    let hits: [CmsVideo]
                    do {
                        hits = try await Self.withTimeout(
                            seconds: laneSearchTimeout,
                            timeoutMessage: "跨源搜索超时"
                        ) {
                            try await self.search(site: site, keyword: query, page: 1, storage: storage)
                        }
                    } catch {
                        if !Task.isCancelled,
                           let marcoErr = error as? MarcoError,
                           marcoErr == .networkFailure("跨源搜索超时")
                        {
                            let elapsedMs = max(0.0, Date().timeIntervalSince(searchStartedAt) * 1000.0)
                            self.latencyTracker.record(siteKey: site.key, latencyMs: elapsedMs, succeeded: false)
                        }
                        return false
                    }

                    guard !hits.isEmpty, !Task.isCancelled else { return false }
                    let matched = Self.matchCrossSiteProbeCandidates(
                        hits: hits,
                        site: site,
                        siteOrder: siteOrder,
                        query: query,
                        targetIdentity: targetIdentity,
                        targetIsTrailerOrClip: targetIsTrailerOrClip
                    )
                    guard !matched.isEmpty else { return false }

                    let topHit = matched[0]
                    if let emitFirstCard = onFirstMatchedCard, raceState.tryClaimFirstMatchedCard() {
                        emitFirstCard(site, topHit.video)
                    }

                    if let emitAdditional = onAdditionalSource {
                        for cand in matched {
                            let ref = WorkSourceRef(
                                site: site,
                                video: cand.video,
                                identity: cand.identity,
                                qualityScore: cand.titleMatchScore
                            )
                            if raceState.markSourceEmitted(ref.id) {
                                emitAdditional(ref)
                            }
                        }
                    }

                    if raceState.hasWinner {
                        return false
                    }

                    for cand in matched.prefix(3) {
                        if Task.isCancelled || raceState.hasWinner {
                            return false
                        }
                        let detailOpt: CmsVideo? = try? await Self.withTimeout(
                            seconds: detailTimeout,
                            timeoutMessage: "片源详情加载超时"
                        ) {
                            try await self.fetchDetailFastTwoStage(
                                site: cand.site,
                                video: cand.video,
                                storage: storage,
                                primaryLimit: 1,
                                stage1TimeoutSeconds: min(3.2, max(1.0, detailTimeout * 0.6))
                            )
                        }
                        if let detail = detailOpt,
                           !detail.lines.isEmpty,
                           detail.lines.contains(where: { !$0.episodes.isEmpty })
                        {
                            let merged = self.mergeVideoFallback(primary: detail, fallback: video)
                            if raceState.tryClaimWinner(site: cand.site, detail: merged) {
                                onFirstPlayable?(cand.site, merged)
                                return true
                            }
                            return false
                        }
                    }
                    return false
                }
            }

            for _ in 0..<workerLimit {
                enqueueOne()
            }

            for await claimedFirstHit in group {
                if claimedFirstHit {
                    laneClaimedFirst = true
                }
                if Task.isCancelled || (cancelAfterFirstHit && (claimedFirstHit || raceState.hasWinner)) {
                    group.cancelAll()
                    break
                }
                enqueueOne()
            }
        }

        return laneClaimedFirst
    }

    private func runCrossSitePlayableRace(
        video: CmsVideo,
        sites: [CmsSite],
        storage: IOSStorageManager?,
        maxConcurrency: Int,
        perSiteSearchTimeoutSeconds: TimeInterval,
        perSiteDetailTimeoutSeconds: TimeInterval,
        cancelAfterFirstHit: Bool,
        onFirstMatchedCard: (@Sendable (CmsSite, CmsVideo) -> Void)? = nil,
        onFirstPlayable: (@Sendable (CmsSite, CmsVideo) -> Void)?,
        onAdditionalSource: (@Sendable (WorkSourceRef) -> Void)?
    ) async -> (site: CmsSite, detail: CmsVideo)? {
        let query = CspBridge.searchTitleForVideo(video)
        guard !query.isEmpty else { return nil }
        let targetIdentity = WorkAggregationService.extractIdentity(from: video)
        let targetIsTrailerOrClip = Self.looksLikeTrailerOrClip(title: video.title, remarks: video.remarks)
        let eligibleSites = sites.filter {
            $0.supported
                && $0.searchable
                && !CspBridge.isGuideOrDirectorySite($0)
                && !CuratedDiscoveryService.isCuratedSite($0)
        }
        guard !eligibleSites.isEmpty else { return nil }

        let workerLimit = max(1, maxConcurrency)
        let fastLaneConcurrency = max(1, min(workerLimit, 8))
        let deepWaterConcurrency = max(1, min(workerLimit, 4))
        let orderedSites = latencyTracker.sortBySpeed(eligibleSites)

        let indexedSites = orderedSites.enumerated().map { IndexedCandidateSite(order: $0.offset, site: $0.element) }
        let fastSiteBudget = max(24, fastLaneConcurrency * 3)
        let deepSiteBudget = max(12, deepWaterConcurrency * 3)
        let fastLaneSites = Array(indexedSites.filter { Self.isFastLaneSite($0.site) }.prefix(fastSiteBudget))
        let deepWaterSites = Array(indexedSites.filter { !Self.isFastLaneSite($0.site) }.prefix(deepSiteBudget))

        let fastSearchTimeout = max(0.3, min(perSiteSearchTimeoutSeconds, 4.2))
        let deepSearchTimeout = perSiteSearchTimeoutSeconds >= 4.0
            ? max(perSiteSearchTimeoutSeconds, 6.0)
            : max(0.3, min(perSiteSearchTimeoutSeconds, 6.0))
        let detailTimeout = max(0.5, perSiteDetailTimeoutSeconds)
        let raceState = CrossSiteFirstHitState()

        await withTaskGroup(of: Bool.self) { parentGroup in
            if !fastLaneSites.isEmpty {
                parentGroup.addTask { [weak self] in
                    guard let self = self else { return false }
                    return await self.runCrossSiteRaceLane(
                        laneSites: fastLaneSites,
                        laneConcurrency: fastLaneConcurrency,
                        laneSearchTimeout: fastSearchTimeout,
                        detailTimeout: detailTimeout,
                        video: video,
                        query: query,
                        targetIdentity: targetIdentity,
                        targetIsTrailerOrClip: targetIsTrailerOrClip,
                        storage: storage,
                        cancelAfterFirstHit: cancelAfterFirstHit,
                        raceState: raceState,
                        onFirstMatchedCard: onFirstMatchedCard,
                        onFirstPlayable: onFirstPlayable,
                        onAdditionalSource: onAdditionalSource
                    )
                }
            }
            if !deepWaterSites.isEmpty {
                parentGroup.addTask { [weak self] in
                    guard let self = self else { return false }
                    return await self.runCrossSiteRaceLane(
                        laneSites: deepWaterSites,
                        laneConcurrency: deepWaterConcurrency,
                        laneSearchTimeout: deepSearchTimeout,
                        detailTimeout: detailTimeout,
                        video: video,
                        query: query,
                        targetIdentity: targetIdentity,
                        targetIsTrailerOrClip: targetIsTrailerOrClip,
                        storage: storage,
                        cancelAfterFirstHit: cancelAfterFirstHit,
                        raceState: raceState,
                        onFirstMatchedCard: onFirstMatchedCard,
                        onFirstPlayable: onFirstPlayable,
                        onAdditionalSource: onAdditionalSource
                    )
                }
            }
            for await laneWon in parentGroup {
                if cancelAfterFirstHit && (laneWon || raceState.hasWinner) {
                    parentGroup.cancelAll()
                    break
                }
            }
        }

        return raceState.currentWinner()
    }

    /// Streams cross-site search & detail probing concurrently across isolated Fast-Lane (8 slots)
    /// and Deep-Water (4 slots) pools: delivers the first search-matched card immediately via
    /// `onFirstMatchedCard`, delivers the first playable detail via `onFirstPlayable`, and streams
    /// additional matched sources via `onAdditionalSource` for instant source-switching.
    public func streamPlayableDetailAcrossSites(
        video: CmsVideo,
        sites: [CmsSite],
        storage: IOSStorageManager? = nil,
        maxConcurrency: Int = 8,
        perSiteSearchTimeoutSeconds: TimeInterval = 4.2,
        perSiteDetailTimeoutSeconds: TimeInterval = 5.5,
        onFirstMatchedCard: (@Sendable (CmsSite, CmsVideo) -> Void)? = nil,
        onFirstPlayable: @escaping @Sendable (CmsSite, CmsVideo) -> Void,
        onAdditionalSource: @escaping @Sendable (WorkSourceRef) -> Void
    ) async -> (site: CmsSite, detail: CmsVideo)? {
        return await runCrossSitePlayableRace(
            video: video,
            sites: sites,
            storage: storage,
            maxConcurrency: maxConcurrency,
            perSiteSearchTimeoutSeconds: perSiteSearchTimeoutSeconds,
            perSiteDetailTimeoutSeconds: perSiteDetailTimeoutSeconds,
            cancelAfterFirstHit: false,
            onFirstMatchedCard: onFirstMatchedCard,
            onFirstPlayable: onFirstPlayable,
            onAdditionalSource: onAdditionalSource
        )
    }

    /// Resolves a Douban (`msearch:`) or virtual curated video across the user's enabled playable sites.
    public func fetchPlayableDetailAcrossSites(
        video: CmsVideo,
        sites: [CmsSite],
        storage: IOSStorageManager? = nil
    ) async -> (site: CmsSite, detail: CmsVideo)? {
        return await runCrossSitePlayableRace(
            video: video,
            sites: sites,
            storage: storage,
            maxConcurrency: 8,
            perSiteSearchTimeoutSeconds: 4.2,
            perSiteDetailTimeoutSeconds: 5.5,
            cancelAfterFirstHit: true,
            onFirstMatchedCard: nil,
            onFirstPlayable: nil,
            onAdditionalSource: nil
        )
    }

    /// Returns `true` when `text` is a syntactically valid MacCMS JSON or XML search response
    /// representing an authoritative empty result (so callers skip redundant `ac=` fallback retries).
    public static func isValidEmptyCmsSearchPayload(_ text: String) -> Bool {
        var trimmed = text
        while trimmed.hasPrefix("\u{FEFF}") {
            trimmed.removeFirst()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasPrefix("{") {
            let parsedObj: Any?
            if let direct = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) {
                parsedObj = direct
            } else {
                let stripped = ConfigDecoder.stripJsonComments(trimmed)
                parsedObj = try? JSONSerialization.jsonObject(with: Data(stripped.utf8))
            }
            guard let dict = parsedObj as? [String: Any] else {
                return false
            }
            if dict["list"] is [Any] { return true }
            if dict["data"] is [Any] { return true }
            if let dataDict = dict["data"] as? [String: Any], dataDict["list"] is [Any] {
                return true
            }
            if dict["code"] != nil || dict["total"] != nil || dict["pagecount"] != nil {
                return true
            }
            return false
        }

        if trimmed.hasPrefix("<") {
            let lower = trimmed.lowercased()
            if lower.contains("<html")
                || lower.contains("<!doctype html")
                || lower.contains("404 not found")
                || lower.contains("502 bad gateway")
                || lower.contains("503 service")
                || lower.contains("504 gateway")
            {
                return false
            }
            return lower.contains("<rss") || lower.contains("<list")
        }

        return false
    }

    public func search(
        site rawSite: CmsSite,
        keyword: String,
        page: Int = 1,
        storage: IOSStorageManager? = nil
    ) async throws -> [CmsVideo] {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let startedAt = Date()
        do {
            let outcome = try await performSearch(site: site, trimmed: trimmed, page: page, storage: storage)
            let elapsedMs = max(0.0, Date().timeIntervalSince(startedAt) * 1000.0)
            latencyTracker.record(siteKey: site.key, latencyMs: elapsedMs, succeeded: outcome.succeeded)
            return outcome.videos
        } catch {
            if !(error is CancellationError) {
                let elapsedMs = max(0.0, Date().timeIntervalSince(startedAt) * 1000.0)
                latencyTracker.record(siteKey: site.key, latencyMs: elapsedMs, succeeded: false)
            }
            throw error
        }
    }

    private func performSearch(
        site: CmsSite,
        trimmed: String,
        page: Int,
        storage: IOSStorageManager?
    ) async throws -> (videos: [CmsVideo], succeeded: Bool) {
        if site.isExternalMediaLibrary, let storage = storage {
            let videos = try await ExternalMediaLibraryDispatcher.list(
                site: site,
                categoryId: "",
                query: trimmed,
                page: page,
                storage: storage,
                session: session
            ).videos
            return (videos, true)
        }
        if site.isM3uVodApi {
            let raw = try await loadM3uVodPayload(site: site)
            let (_, allListing) = try CmsParser.parseM3uVodHome(raw, origin: m3uOrigin(for: site))
            let lower = trimmed.lowercased()
            let videos = allListing.videos.filter { $0.title.lowercased().contains(lower) || $0.tag.lowercased().contains(lower) }
            return (videos, true)
        }
        if site.isCatPaw {
            let siteBundleHash = Self.catpawSiteBundleHash(site)
            let healFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
            if Self.isCatPawHttpT4Api(site.api) {
                var searchParams: [(String, String)] = [
                    ("wd", trimmed),
                    ("quick", "true"),
                ]
                if page > 1 {
                    searchParams.append(("pg", "\(page)"))
                }
                let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                    searchParams.append(("ext", rawExt))
                }
                let searchPath = Self.appendCatPawQuery(site.api, params: searchParams)
                let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                    try await catpawHost.callEndpoint(
                        path: searchPath,
                        body: [:],
                        storage: storage,
                        subscriptionId: site.subscriptionId,
                        isPrivate: site.isEffectivelyPrivate,
                        bundleFetcher: healFetcher
                    ),
                    fallbackHash: siteBundleHash
                )
                return (try CmsParser.parseListing(raw).videos, true)
            }
            let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                try await catpawHost.callEndpoint(
                    path: "/search",
                    body: ["site": sitePayloadDict(site), "wd": trimmed, "pg": max(1, page)],
                    storage: storage,
                    subscriptionId: site.subscriptionId,
                    isPrivate: site.isEffectivelyPrivate,
                    bundleFetcher: healFetcher
                ),
                fallbackHash: siteBundleHash
            )
            return (try CmsParser.parseListing(raw).videos, true)
        }
        if site.isPythonSource {
            if !site.isEffectivelyPrivate, let storage = storage {
                await pythonHost.syncNetdiskSandboxFiles(from: storage)
            }
            let src = try await loadPythonSource(for: site)
            let videos = try await pythonHost.searchContent(site: site, scriptSource: src, keyword: trimmed, page: page)
            return (videos, true)
        }
        if site.isCspRuleEngine {
            let videos = try await CspRuleEngines.searchContent(
                site: site,
                keyword: trimmed,
                page: page,
                jarBytesFetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
            )
            return (videos, true)
        }
        if site.isWoggSource {
            let videos = try await woggSource.searchContent(
                site: site,
                keyword: trimmed,
                page: page,
                fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate),
                fetchBytes: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate)
            )
            return (videos, true)
        }
        if site.isWoggNetdiskSource {
            let videos = try await woggNetdiskSource.searchContent(site: site, keyword: trimmed, page: page).videos
            return (videos, true)
        }
        if site.isAppGetNativeSource {
            let videos = try await appGetClient.search(site: site, keyword: trimmed, page: page)
            return (videos, true)
        }
        if site.isNetdiskSearchSource {
            let videos = try await netdiskSearchSource.search(site: site, keyword: trimmed, page: page)
            return (videos, true)
        }
        if site.isCspBridgeBuiltin {
            let videos = try await cspBridge.searchContent(site: site, keyword: trimmed, page: page).videos
            return (videos, true)
        }
        if site.hasQuickJsAdapter {
            do {
                let videos: [CmsVideo]
                switch try await getOrCreateScriptHost(for: site) {
                case .js(let host): videos = try await host.searchContent(keyword: trimmed, quick: false, page: page)
                case .drpy(let host): videos = try await host.searchContent(keyword: trimmed, quick: false, page: page)
                }
                return (videos, true)
            } catch {
                if error is CancellationError { throw error }
                if site.isGuardPortedSource, site.hasJarDexFallback,
                   let fallbackResults = try? await searchViaJarFallback(site: site, keyword: trimmed, page: page),
                   !fallbackResults.isEmpty
                {
                    return (fallbackResults, true)
                }
                throw error
            }
        }
        if site.isMacCmsHtmlFallbackSource {
            let videos = try await htmlFallbackSource.search(site: site, keyword: trimmed, page: page)
            return (videos, true)
        }
        var jarFallbackError: Error?
        if site.hasJarDexFallback {
            do {
                if let fallbackResults = try await searchViaJarFallback(site: site, keyword: trimmed, page: page) {
                    return (fallbackResults, true)
                }
            } catch {
                if error is CancellationError { throw error }
                jarFallbackError = error
            }
        }
        if let storage = storage, SpiderPluginRegistry.shared.canGatewayHandle(site) || (!site.supported && storage.spiderGatewayConfig().isActive) {
            let raw = try await gatewayClient.invoke(
                config: storage.spiderGatewayConfig(),
                site: site,
                action: "search",
                params: ["key": trimmed, "quick": false, "pg": max(1, page)]
            )
            return (try CmsParser.parseListing(raw).videos, true)
        }
        if let jarErr = jarFallbackError {
            throw jarErr
        }

        guard site.supported else { return ([], true) }
        guard site.isHttpApi else {
            throw MarcoError.unsupportedSite("当前片源接口暂未完成原生适配（\(site.api)）")
        }

        if site.type == 4 {
            let body = try await fetchT4Text(site: site, params: ["wd": trimmed, "pg": "\(max(1, page))"])
            return (try CmsParser.parseListing(body).videos, true)
        }

        let acOrder = (site.type == 0) ? ["videolist", "detail", "list"] : ["detail", "videolist", "list"]
        for ac in acOrder {
            if Task.isCancelled {
                throw CancellationError()
            }
            let url = appendQuery(site.api, params: ["ac": ac, "wd": trimmed, "pg": "\(max(1, page))"])
            let body: String
            do {
                body = try await fetchSiteApiText(from: url, site: site)
            } catch {
                if error is CancellationError { throw error }
                continue
            }
            if let parsed = try? CmsParser.parseListing(body), !parsed.videos.isEmpty {
                return (parsed.videos, true)
            }
            if Self.isValidEmptyCmsSearchPayload(body) {
                return ([], true)
            }
        }
        return ([], false)
    }

    private func fetchT4Text(site: CmsSite, params: [String: String]) async throws -> String {
        var mergedParams = params
        let effHeaders = Self.effectiveHeaders(for: site)
        let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawExt.isEmpty && mergedParams["ext"] == nil {
            let isVirtualExt = !site.isEffectivelyPrivate
                && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(rawExt)
            if (rawExt.lowercased().hasPrefix("http://") || rawExt.lowercased().hasPrefix("https://") || isVirtualExt),
               let fetchedExt = try? await fetchText(from: rawExt, headers: effHeaders, isPrivate: site.isEffectivelyPrivate)
            {
                mergedParams["ext"] = fetchedExt
            } else {
                mergedParams["ext"] = rawExt
            }
        }
        if let extVal = mergedParams["ext"], extVal.count > 1000 {
            let baseUrl = appendQuery(site.api, params: mergedParams.filter { $0.key != "ext" })
            var formParts: [String] = []
            for (k, v) in mergedParams {
                let encK = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
                let encV = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
                formParts.append("\(encK)=\(encV)")
            }
            var headers = effHeaders
            headers["Content-Type"] = "application/x-www-form-urlencoded"
            let bodyBytes = Data(formParts.joined(separator: "&").utf8)
            let (data, http) = try await fetchRawData(
                from: baseUrl,
                headers: headers,
                method: "POST",
                body: bodyBytes,
                isPrivate: site.isEffectivelyPrivate
            )
            let decoded = ConfigDecoder.decodeText(data, contentType: http?.value(forHTTPHeaderField: "Content-Type"))
            let currentUa = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value ?? ""
            if Self.looksLikeAntiBotHtmlBlock(decoded), currentUa != Self.tvBoxUserAgent {
                var retryHeaders = headers
                retryHeaders["User-Agent"] = Self.tvBoxUserAgent
                if let (retryData, retryHttp) = try? await fetchRawData(
                    from: baseUrl,
                    headers: retryHeaders,
                    method: "POST",
                    body: bodyBytes,
                    isPrivate: site.isEffectivelyPrivate,
                    retryUaFallback: false
                ) {
                    let retryDecoded = ConfigDecoder.decodeText(
                        retryData,
                        contentType: retryHttp?.value(forHTTPHeaderField: "Content-Type")
                    )
                    if !retryDecoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return retryDecoded
                    }
                }
            }
            return decoded
        }
        return try await fetchSiteApiText(
            from: appendQuery(site.api, params: mergedParams),
            site: site,
            isPrivate: site.isEffectivelyPrivate
        )
    }

    public func fetchLiveGroups(source: LiveSource) async throws -> [LiveGroup] {
        return try await fetchLivePlaylistWithMetadata(source: source).groups
    }

    public func fetchLivePlaylistWithMetadata(source: LiveSource) async throws -> ParsedLivePlaylist {
        if !source.inlineContent.isEmpty {
            return try CmsParser.parseLivePlaylistWithMetadata(source.inlineContent, origin: source.origin, headers: source.headers)
        }
        let rawUrl = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawUrl.lowercased().hasPrefix("data:"),
           let range = rawUrl.range(of: "base64,")
        {
            let b64 = String(rawUrl[range.upperBound...])
            guard let data = Data(base64Encoded: b64) else {
                throw MarcoError.invalidFormat("无效的 Base64 直播列表")
            }
            let text = ConfigDecoder.decodeText(data)
            return try CmsParser.parseLivePlaylistWithMetadata(text, origin: source.origin, headers: source.headers)
        }
        let text = try await fetchText(from: rawUrl, headers: source.headers, maxBytes: LiveCatalogParser.maxBytes)
        return try CmsParser.parseLivePlaylistWithMetadata(text, origin: rawUrl, headers: source.headers)
    }

    // MARK: - Interactive Manual Source Verification (Never Auto-Bypasses CAPTCHA)

    public func fetchSourceVerificationChallenge(
        site rawSite: CmsSite,
        storage: IOSStorageManager? = nil
    ) async throws -> SourceVerificationChallenge {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        let raw = try await catpawHost.callEndpoint(
            path: "/verify",
            body: ["site": sitePayloadDict(site), "operation": "challenge"],
            storage: storage
        )
        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            throw MarcoError.invalidFormat("片源未返回有效的验证码图片，请切换其他片源")
        }
        let id = (obj["id"] as? String) ?? (obj["challengeId"] as? String) ?? UUID().uuidString
        let mime = (obj["mime"] as? String) ?? "image/png"
        let b64 = (obj["imageBase64"] as? String) ?? (obj["image"] as? String) ?? ""
        let cleanB64 = b64.components(separatedBy: ",").last ?? b64
        guard let imgData = Data(base64Encoded: cleanB64), !imgData.isEmpty else {
            throw MarcoError.invalidFormat("验证码图片加载失败，请刷新或切换其他片源")
        }
        let hint = (obj["hint"] as? String) ?? (obj["message"] as? String) ?? ""
        return SourceVerificationChallenge(id: id, mime: mime, imageData: imgData, hint: hint)
    }

    public func submitSourceVerificationAnswer(
        site rawSite: CmsSite,
        challengeId: String,
        answer: String,
        storage: IOSStorageManager? = nil
    ) async throws -> Bool {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        let raw = try await catpawHost.callEndpoint(
            path: "/verify",
            body: [
                "site": sitePayloadDict(site),
                "operation": "verify",
                "challengeId": challengeId,
                "answer": trimmed,
            ],
            storage: storage
        )
        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return false
        }
        if let ok = obj["verified"] as? Bool { return ok }
        if let ok = obj["ok"] as? Bool { return ok }
        return false
    }

    public func resetSourceVerification(
        site rawSite: CmsSite,
        storage: IOSStorageManager? = nil
    ) async {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        _ = try? await catpawHost.callEndpoint(
            path: "/verify",
            body: ["site": sitePayloadDict(site), "operation": "reset"],
            storage: storage
        )
    }

    // MARK: - Playback Resolution

    public func resolvePlayableStream(
        site rawSite: CmsSite,
        lineName: String,
        episode: CmsEpisode,
        parses: [CmsParse] = [],
        storage: IOSStorageManager? = nil,
        headerProxy: LocalHeaderProxyServer? = nil,
        rangeProxy: NetdiskRangeProxyServer? = nil
    ) async throws -> ResolvedPlayback {
        let site = await materializeEffectiveSite(rawSite, storage: storage)
        if site.isExternalMediaLibrary || episode.isExternalLibraryUrl, let storage = storage {
            // Direct SMB2 Blu-ray / DVD ISO streaming without double loopback HTTP proxying.
            let lowerEpUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lowerEpUrl.hasPrefix("mmsmb://play?"),
               let comps = URLComponents(string: episode.url),
               let key = comps.queryItems?.first(where: { $0.name == "key" })?.value,
               let relPath = comps.queryItems?.first(where: { $0.name == "path" })?.value,
               (BlurayIsoLease.isIsoTarget(relPath) || BlurayIsoLease.isIsoTarget(episode.name)),
               let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == key })
            {
                let parsed = Smb2Client.parseAddress(
                    acc.host.isEmpty ? acc.baseUrl : acc.host,
                    shareName: acc.shareName,
                    port: acc.port,
                    username: acc.username,
                    domain: acc.domain
                )
                let password = storage.mediaLibrarySecret(for: acc)
                let reader = SmbIsoRangeReader(
                    host: parsed.host,
                    port: parsed.port,
                    share: parsed.share,
                    username: parsed.username,
                    password: password,
                    domain: parsed.domain,
                    relativePath: relPath
                )
                let lease = try await openAndRetainIsoLease(reader: reader)
                return ResolvedPlayback(
                    originalUrl: episode.url,
                    playableUrl: lease.url,
                    headers: [:],
                    isProxied: true,
                    kernelLabel: lease.playlistInfo.isDvdVob ? "SMB DVD 原盘 ISO" : "SMB 蓝光原盘 ISO",
                    resolutionBadge: "ISO 原盘",
                    subtitleUrls: episode.subtitleUrls,
                    externalSubtitles: episode.externalSubtitles,
                    containerHint: "iso"
                )
            }

            let resolvedEp = try await ExternalMediaLibraryDispatcher.resolve(
                site: site,
                episode: episode,
                storage: storage,
                session: session,
                rangeProxy: rangeProxy,
                headerProxy: headerProxy
            )
            let fallbackAllowInvalidCert = Self.resolveExternalAllowInvalidCert(site: site, episodeUrl: episode.url, storage: storage)
            // Respect third-party STRM isolation: if Emby resolved to an external host and explicitly set allowInvalidCert=false,
            // only apply account allowInvalidCert when target is same-origin or non-STRM.
            let isThirdPartyStrm: Bool = {
                guard let embyMeta = resolvedEp.embyPlaybackSession,
                      let baseU = URL(string: embyMeta.baseUrl),
                      let targetU = URL(string: resolvedEp.url)
                else { return false }
                return baseU.host?.lowercased() != targetU.host?.lowercased()
            }()
            let allowInvalidCert = isThirdPartyStrm ? resolvedEp.allowInvalidCert : (resolvedEp.allowInvalidCert || fallbackAllowInvalidCert)
            let mergedSubUrls = resolvedEp.subtitleUrls.isEmpty ? episode.subtitleUrls : resolvedEp.subtitleUrls
            let mergedExtSubs = resolvedEp.externalSubtitles.isEmpty ? episode.externalSubtitles : resolvedEp.externalSubtitles
            let containerHint = resolvedEp.containerHint.isEmpty ? episode.containerHint : resolvedEp.containerHint
            let audioCodecHint = resolvedEp.audioCodecHint.isEmpty ? episode.audioCodecHint : resolvedEp.audioCodecHint
            return try await finalizePlayableUrl(
                urlStr: resolvedEp.url,
                headers: resolvedEp.headers,
                lineName: lineName,
                episodeName: episode.name,
                storage: storage,
                headerProxy: headerProxy,
                rangeProxy: rangeProxy,
                allowInvalidCert: allowInvalidCert,
                subtitleUrls: mergedSubUrls,
                externalSubtitles: mergedExtSubs,
                containerHint: containerHint,
                audioCodecHint: audioCodecHint,
                embyPlaybackSession: resolvedEp.embyPlaybackSession
            )
        }

        let rawEpisodeUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasMmpawPlayUri = rawEpisodeUrl.hasPrefix("mmpaw://play?")
        var urlStr = rawEpisodeUrl
        var effectiveFlag = lineName
        if urlStr.hasPrefix("mmjs://play?")
            || urlStr.hasPrefix("mmpy://play?")
            || urlStr.hasPrefix("mmt4://play?")
            || urlStr.hasPrefix("mmgw://play?")
            || urlStr.hasPrefix("mmpaw://play?"),
           let comps = URLComponents(string: urlStr),
           let items = comps.queryItems
        {
            if let f = items.first(where: { $0.name == "flag" })?.value, !f.isEmpty {
                effectiveFlag = f
            }
            if let idVal = items.first(where: { $0.name == "id" })?.value, !idVal.isEmpty {
                urlStr = idVal
            }
        }
        let originalUrlStr = urlStr

        var mergedHeaders = LiveCatalogParser.mergeHeaders([Self.effectiveHeaders(for: site), episode.headers])
        var forceParseOrSniff = false
        var spiderSubtitles: [String] = []
        var spiderExternalSubtitles: [ExternalSubtitleTrack] = []
        var spiderContainerHint = ""

        func absorbSpiderSubs(_ subs: [[String: String]]) {
            for sub in subs {
                guard let rawSubUrl = (sub["url"] ?? sub["src"] ?? sub["link"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawSubUrl.isEmpty
                else { continue }
                if !spiderSubtitles.contains(rawSubUrl) {
                    spiderSubtitles.append(rawSubUrl)
                }
                if !spiderExternalSubtitles.contains(where: { $0.url == rawSubUrl }) {
                    let rawTitle = (sub["name"] ?? sub["title"] ?? sub["label"] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawLang = (sub["lang"] ?? sub["language"] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawFormat = (sub["format"] ?? sub["type"] ?? sub["ext"] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanPath = rawSubUrl.components(separatedBy: "?").first ?? rawSubUrl
                    let inferredFormat = rawFormat.isEmpty
                        ? (cleanPath as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        : rawFormat.lowercased()
                    let effectiveTitle: String = {
                        if !rawTitle.isEmpty { return rawTitle }
                        if !rawLang.isEmpty { return rawLang }
                        let lastName = (cleanPath as NSString).lastPathComponent.removingPercentEncoding
                            ?? (cleanPath as NSString).lastPathComponent
                        if !lastName.isEmpty && lastName != "/" && !lastName.contains("://") {
                            return lastName
                        }
                        return "外挂字幕 \(spiderExternalSubtitles.count + 1)"
                    }()
                    let rawDef = (sub["default"] ?? sub["isDefault"] ?? "").lowercased()
                    let isDefault = (rawDef == "1" || rawDef == "true" || rawDef == "yes")
                        || spiderExternalSubtitles.isEmpty
                    spiderExternalSubtitles.append(
                        ExternalSubtitleTrack(
                            title: effectiveTitle,
                            language: rawLang,
                            format: inferredFormat,
                            url: rawSubUrl,
                            headers: mergedHeaders,
                            isDefault: isDefault
                        )
                    )
                }
            }
        }

        // Fast-path: Marco-native netdisk URIs (mmwogg://, mmcloud://, mmquark://, mmali://, mmuc://, mmbaidu://, mmshare://, etc.)
        // must bypass third-party spider /play hosts and resolve directly via native netdisk clients.
        if Self.isMarcoNativeNetdiskUri(urlStr) {
            return try await resolveViaNativeNetdisk(
                rawUrl: urlStr,
                lineName: lineName,
                episode: episode,
                extraHeaders: mergedHeaders,
                extraSubtitles: spiderSubtitles,
                extraExternalSubtitles: spiderExternalSubtitles,
                extraContainerHint: spiderContainerHint,
                storage: storage,
                headerProxy: headerProxy,
                rangeProxy: rangeProxy
            )
        }

        let lowerUrlStr = urlStr.lowercased()
        if lowerUrlStr.hasPrefix("mmappget://") || (site.isAppGetNativeSource && !episode.isDirectPlayable) {
            if let resolved = try await appGetClient.resolvePlayUrl(site: site, episodeUrl: urlStr) {
                urlStr = resolved.url
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, resolved.headers])
            }
        } else if lowerUrlStr.hasPrefix("mmhtml://") || (site.isMacCmsHtmlFallbackSource && !episode.isDirectPlayable) {
            if let resolved = try await htmlFallbackSource.resolvePlayUrl(site: site, episodeUrl: urlStr) {
                urlStr = resolved.url
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, resolved.headers])
            }
        } else if site.isCspBridgeBuiltin,
                  let bridgeResolved = try await cspBridge.resolvePlayUrl(site: site, episodeUrl: urlStr)
        {
            urlStr = bridgeResolved.url
            mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, bridgeResolved.headers])
        } else if site.isCatPaw {
            let siteBundleHash = Self.catpawSiteBundleHash(site)
            let healFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
            let siteSubId = site.subscriptionId.isEmpty ? nil : site.subscriptionId
            do {
                if (!wasMmpawPlayUri || lowerUrlStr.hasPrefix("catpaw://")),
                   let directProxy = try await catpawHost.resolveLocalProxyUrl(
                       urlStr,
                       defaultBundleHash: siteBundleHash,
                       storage: storage,
                       subscriptionId: siteSubId,
                       bundleFetcher: healFetcher
                   )
                {
                    urlStr = directProxy
                } else {
                    let isHttpT4 = Self.isCatPawHttpT4Api(site.api)
                    let isAlreadyDirectHttp = isHttpT4
                        && !wasMmpawPlayUri
                        && (lowerUrlStr.hasPrefix("http://")
                            || lowerUrlStr.hasPrefix("https://")
                            || lowerUrlStr.hasPrefix("rtmp://")
                            || lowerUrlStr.hasPrefix("rtsp://"))
                        && episode.isDirectPlayable
                        && !Self.isOfficialVideoPageOrHtmlWrapper(urlStr)
                        && !NetdiskShareResolver.isSharePageOrCustomScheme(urlStr)
                        && CloudShareUrlNormalizer.extendedCloudProviderForUrl(urlStr) == nil

                    if !isAlreadyDirectHttp {
                        let rawResponse: String
                        if isHttpT4 {
                            var playParams: [(String, String)] = [
                                ("play", urlStr),
                                ("flag", effectiveFlag),
                            ]
                            let rawExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !rawExt.isEmpty && !Self.catpawApiAlreadyHasQueryParam(site.api, name: "ext") {
                                playParams.append(("ext", rawExt))
                            }
                            let playPath = Self.appendCatPawQuery(site.api, params: playParams)
                            rawResponse = try await catpawHost.callEndpoint(
                                path: playPath,
                                body: [:],
                                storage: storage,
                                subscriptionId: site.subscriptionId,
                                isPrivate: site.isEffectivelyPrivate,
                                bundleFetcher: healFetcher
                            )
                        } else {
                            rawResponse = try await catpawHost.callEndpoint(
                                path: "/play",
                                body: ["site": sitePayloadDict(site), "flag": effectiveFlag, "id": urlStr],
                                storage: storage,
                                subscriptionId: site.subscriptionId,
                                isPrivate: site.isEffectivelyPrivate,
                                bundleFetcher: healFetcher
                            )
                        }
                        let raw = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(
                            rawResponse,
                            fallbackHash: siteBundleHash
                        )

                        var returnedUrl: String?
                        if let data = raw.data(using: .utf8),
                           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                        {
                            returnedUrl = Self.extractPlayUrl(from: obj)
                            if Self.indicatesParseOrJx(obj) {
                                forceParseOrSniff = true
                            }
                            let extra = Self.extractHeaderMap(from: obj)
                            if !extra.isEmpty {
                                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, extra])
                            }
                            if let rawSubs = obj["subs"] as? [[String: Any]] {
                                let normalizedSubs = rawSubs.map { entry -> [String: String] in
                                    var out: [String: String] = [:]
                                    for (k, v) in entry where !(v is NSNull) {
                                        out[k] = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                                    }
                                    return out
                                }
                                absorbSpiderSubs(normalizedSubs)
                            }
                            if let fmt = (obj["format"] ?? obj["mime"] ?? obj["type"]) as? String {
                                let cleanFmt = fmt.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !cleanFmt.isEmpty { spiderContainerHint = cleanFmt }
                            }
                        } else {
                            let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            let lowerRaw = trimmedRaw.lowercased()
                            if lowerRaw.hasPrefix("http://")
                                || lowerRaw.hasPrefix("https://")
                                || lowerRaw.hasPrefix("catpaw://")
                                || trimmedRaw.hasPrefix("/")
                                || Self.isMarcoNativeNetdiskUri(trimmedRaw)
                            {
                                returnedUrl = trimmedRaw
                            }
                        }

                        if let candidate = returnedUrl, !candidate.isEmpty,
                           let activeProxy = try await catpawHost.resolveLocalProxyUrl(
                               candidate,
                               defaultBundleHash: siteBundleHash,
                               storage: storage,
                               subscriptionId: siteSubId,
                               bundleFetcher: healFetcher
                           )
                        {
                            returnedUrl = activeProxy
                        }

                        if let candidate = returnedUrl, Self.isMarcoNativeNetdiskUri(candidate) {
                            return try await resolveViaNativeNetdisk(
                                rawUrl: candidate,
                                lineName: lineName,
                                episode: episode,
                                extraHeaders: mergedHeaders,
                                extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                                extraContainerHint: spiderContainerHint,
                                storage: storage,
                                headerProxy: headerProxy,
                                rangeProxy: rangeProxy
                            )
                        }

                        let needsNetdiskFallback = returnedUrl.map {
                            Self.isEmptyOrPlaceholderPlayUrl($0)
                                || NetdiskShareResolver.isSharePageOrCustomScheme($0)
                                || CloudShareUrlNormalizer.extendedCloudProviderForUrl($0) != nil
                        } ?? true
                        if needsNetdiskFallback {
                            let fallbackTarget: String? = {
                                if let candidate = returnedUrl,
                                   !Self.isEmptyOrPlaceholderPlayUrl(candidate),
                                   CloudShareUrlNormalizer.extendedCloudProviderForUrl(candidate) != nil
                                {
                                    return candidate
                                }
                                return Self.resolveNetdiskFallbackTarget(
                                    returnedUrl: returnedUrl,
                                    originalUrl: originalUrlStr,
                                    episodeUrl: episode.url,
                                    lineName: lineName
                                )
                            }()
                            if let fallbackTarget {
                                return try await resolveViaNativeNetdisk(
                                    rawUrl: fallbackTarget,
                                    lineName: lineName,
                                    episode: episode,
                                    extraHeaders: mergedHeaders,
                                    extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                                    extraContainerHint: spiderContainerHint,
                                    storage: storage,
                                    headerProxy: headerProxy,
                                    rangeProxy: rangeProxy
                                )
                            }
                        }
                        if let resolved = returnedUrl, !resolved.isEmpty {
                            urlStr = resolved
                        }
                    }
                }
            } catch {
                if error is CancellationError { throw error }
                if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                    returnedUrl: nil,
                    originalUrl: originalUrlStr,
                    episodeUrl: episode.url,
                    lineName: lineName
                ) {
                    return try await resolveViaNativeNetdisk(
                        rawUrl: fallbackTarget,
                        lineName: lineName,
                        episode: episode,
                        extraHeaders: mergedHeaders,
                        extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                        extraContainerHint: spiderContainerHint,
                        storage: storage,
                        headerProxy: headerProxy,
                        rangeProxy: rangeProxy
                    )
                }
                throw error
            }
        } else if site.isPythonSource {
            do {
                if !site.isEffectivelyPrivate, let storage = storage {
                    await pythonHost.syncNetdiskSandboxFiles(from: storage)
                }
                let src = try await loadPythonSource(for: site)
                let resolved = try await pythonHost.playerContent(site: site, scriptSource: src, flag: effectiveFlag, id: urlStr)
                if resolved.parse != 0 || resolved.jx != 0 { forceParseOrSniff = true }
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, resolved.headers])
                absorbSpiderSubs(resolved.subs)
                if !resolved.format.isEmpty { spiderContainerHint = resolved.format }
                if Self.isEmptyOrPlaceholderPlayUrl(resolved.url)
                    || NetdiskShareResolver.isSharePageOrCustomScheme(resolved.url)
                {
                    if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                        returnedUrl: resolved.url,
                        originalUrl: originalUrlStr,
                        episodeUrl: episode.url,
                        lineName: lineName
                    ) {
                        return try await resolveViaNativeNetdisk(
                            rawUrl: fallbackTarget,
                            lineName: lineName,
                            episode: episode,
                            extraHeaders: mergedHeaders,
                            extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                            extraContainerHint: spiderContainerHint,
                            storage: storage,
                            headerProxy: headerProxy,
                            rangeProxy: rangeProxy
                        )
                    }
                }
                if !resolved.url.isEmpty { urlStr = resolved.url }
            } catch {
                if error is CancellationError { throw error }
                if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                    returnedUrl: nil,
                    originalUrl: originalUrlStr,
                    episodeUrl: episode.url,
                    lineName: lineName
                ) {
                    return try await resolveViaNativeNetdisk(
                        rawUrl: fallbackTarget,
                        lineName: lineName,
                        episode: episode,
                        extraHeaders: mergedHeaders,
                        extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                        extraContainerHint: spiderContainerHint,
                        storage: storage,
                        headerProxy: headerProxy,
                        rangeProxy: rangeProxy
                    )
                }
                throw error
            }
        } else if site.isCspRuleEngine && !episode.isDirectPlayable {
            do {
                let resolved = try await CspRuleEngines.resolvePlayUrl(
                    site: site,
                    episodeUrl: urlStr,
                    jarBytesFetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate),
                    fetchText: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
                )
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, resolved.headers])
                if Self.isEmptyOrPlaceholderPlayUrl(resolved.url)
                    || NetdiskShareResolver.isSharePageOrCustomScheme(resolved.url)
                {
                    if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                        returnedUrl: resolved.url,
                        originalUrl: originalUrlStr,
                        episodeUrl: episode.url,
                        lineName: lineName
                    ) {
                        return try await resolveViaNativeNetdisk(
                            rawUrl: fallbackTarget,
                            lineName: lineName,
                            episode: episode,
                            extraHeaders: mergedHeaders,
                            extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                            extraContainerHint: spiderContainerHint,
                            storage: storage,
                            headerProxy: headerProxy,
                            rangeProxy: rangeProxy
                        )
                    }
                }
                urlStr = resolved.url
            } catch {
                if error is CancellationError { throw error }
                if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                    returnedUrl: nil,
                    originalUrl: originalUrlStr,
                    episodeUrl: episode.url,
                    lineName: lineName
                ) {
                    return try await resolveViaNativeNetdisk(
                        rawUrl: fallbackTarget,
                        lineName: lineName,
                        episode: episode,
                        extraHeaders: mergedHeaders,
                        extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                        extraContainerHint: spiderContainerHint,
                        storage: storage,
                        headerProxy: headerProxy,
                        rangeProxy: rangeProxy
                    )
                }
                throw error
            }
        } else if site.hasQuickJsAdapter && (!episode.isDirectPlayable || episode.isScriptEpisode) {
            do {
                let resolved: JsResolvedPlayStream
                switch try await getOrCreateScriptHost(for: site) {
                case .js(let host): resolved = try await host.playerContent(flag: effectiveFlag, id: urlStr)
                case .drpy(let host): resolved = try await host.playerContent(flag: effectiveFlag, id: urlStr)
                }
                if resolved.parse != 0 || resolved.jx != 0 { forceParseOrSniff = true }
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, resolved.headers])
                absorbSpiderSubs(resolved.subs)
                if !resolved.format.isEmpty { spiderContainerHint = resolved.format }
                if Self.isEmptyOrPlaceholderPlayUrl(resolved.url)
                    || NetdiskShareResolver.isSharePageOrCustomScheme(resolved.url)
                {
                    if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                        returnedUrl: resolved.url,
                        originalUrl: originalUrlStr,
                        episodeUrl: episode.url,
                        lineName: lineName
                    ) {
                        return try await resolveViaNativeNetdisk(
                            rawUrl: fallbackTarget,
                            lineName: lineName,
                            episode: episode,
                            extraHeaders: mergedHeaders,
                            extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                            extraContainerHint: spiderContainerHint,
                            storage: storage,
                            headerProxy: headerProxy,
                            rangeProxy: rangeProxy
                        )
                    }
                }
                if !resolved.url.isEmpty { urlStr = resolved.url }
            } catch {
                if error is CancellationError { throw error }
                if site.isGuardPortedSource, site.hasJarDexFallback,
                   let fallbackResolved = try? await resolvePlayViaJarFallback(site: site, episodeUrl: urlStr)
                {
                    urlStr = fallbackResolved.url
                    mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, fallbackResolved.headers])
                } else if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                    returnedUrl: nil,
                    originalUrl: originalUrlStr,
                    episodeUrl: episode.url,
                    lineName: lineName
                ) {
                    return try await resolveViaNativeNetdisk(
                        rawUrl: fallbackTarget,
                        lineName: lineName,
                        episode: episode,
                        extraHeaders: mergedHeaders,
                        extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                        extraContainerHint: spiderContainerHint,
                        storage: storage,
                        headerProxy: headerProxy,
                        rangeProxy: rangeProxy
                    )
                } else {
                    throw error
                }
            }
        } else {
            var jarResolved: (url: String, headers: [String: String])?
            var jarFallbackError: Error?
            if site.hasJarDexFallback && !episode.isDirectPlayable {
                do {
                    jarResolved = try await resolvePlayViaJarFallback(site: site, episodeUrl: urlStr)
                } catch {
                    if error is CancellationError { throw error }
                    jarFallbackError = error
                }
            }
            if let fallbackResolved = jarResolved {
                urlStr = fallbackResolved.url
                mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, fallbackResolved.headers])
            } else if let storage = storage, SpiderPluginRegistry.shared.canGatewayHandle(site) || (!site.supported && storage.spiderGatewayConfig().isActive) {
                do {
                    let raw = try await gatewayClient.invoke(
                        config: storage.spiderGatewayConfig(),
                        site: site,
                        action: "play",
                        params: ["flag": effectiveFlag, "id": urlStr]
                    )
                    var returnedUrl: String?
                    if let data = raw.data(using: .utf8),
                       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    {
                        returnedUrl = Self.extractPlayUrl(from: obj)
                        if Self.indicatesParseOrJx(obj) {
                            forceParseOrSniff = true
                        }
                        let extra = Self.extractHeaderMap(from: obj)
                        if !extra.isEmpty {
                            mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, extra])
                        }
                        if let rawSubs = obj["subs"] as? [[String: Any]] {
                            let normalizedSubs = rawSubs.map { entry -> [String: String] in
                                var out: [String: String] = [:]
                                for (k, v) in entry where !(v is NSNull) {
                                    out[k] = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                                return out
                            }
                            absorbSpiderSubs(normalizedSubs)
                        }
                        if let fmt = (obj["format"] ?? obj["mime"] ?? obj["type"]) as? String {
                            let cleanFmt = fmt.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleanFmt.isEmpty { spiderContainerHint = cleanFmt }
                        }
                    }
                    let needsNetdiskFallback = returnedUrl.map {
                        Self.isEmptyOrPlaceholderPlayUrl($0) || NetdiskShareResolver.isSharePageOrCustomScheme($0)
                    } ?? true
                    if needsNetdiskFallback,
                       let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                           returnedUrl: returnedUrl,
                           originalUrl: originalUrlStr,
                           episodeUrl: episode.url,
                           lineName: lineName
                       )
                    {
                        return try await resolveViaNativeNetdisk(
                            rawUrl: fallbackTarget,
                            lineName: lineName,
                            episode: episode,
                            extraHeaders: mergedHeaders,
                            extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                            extraContainerHint: spiderContainerHint,
                            storage: storage,
                            headerProxy: headerProxy,
                            rangeProxy: rangeProxy
                        )
                    }
                    if let resolved = returnedUrl, !resolved.isEmpty {
                        urlStr = resolved
                    }
                } catch {
                    if error is CancellationError { throw error }
                    if let fallbackTarget = Self.resolveNetdiskFallbackTarget(
                        returnedUrl: nil,
                        originalUrl: originalUrlStr,
                        episodeUrl: episode.url,
                        lineName: lineName
                    ) {
                        return try await resolveViaNativeNetdisk(
                            rawUrl: fallbackTarget,
                            lineName: lineName,
                            episode: episode,
                            extraHeaders: mergedHeaders,
                            extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                            extraContainerHint: spiderContainerHint,
                            storage: storage,
                            headerProxy: headerProxy,
                            rangeProxy: rangeProxy
                        )
                    }
                    throw error
                }
            } else if let jarErr = jarFallbackError,
                      !episode.isDirectPlayable,
                      NetdiskShareResolver.detectDriveKey(for: urlStr, lineName: lineName) == nil
            {
                throw jarErr
            }
        }

        // Universally rewrite any `catpaw://`, relative CatPaw proxy path, or stale loopback URL
        // into an active loopback URL regardless of which spider branch produced it.
        let universalSiteBundleHash = Self.catpawSiteBundleHash(site)
        let universalHealFetcher = catpawFallbackBundleFetcher(isPrivate: site.isEffectivelyPrivate, storage: storage)
        let universalSubId = site.subscriptionId.isEmpty ? nil : site.subscriptionId
        if let activeCatpawProxy = try await catpawHost.resolveLocalProxyUrl(
            urlStr,
            defaultBundleHash: universalSiteBundleHash,
            storage: storage,
            subscriptionId: universalSubId,
            bundleFetcher: universalHealFetcher
        ) {
            urlStr = activeCatpawProxy
        }

        if !Self.isLoopbackHttpUrl(urlStr),
           !Self.isEmptyOrPlaceholderPlayUrl(urlStr),
           NetdiskShareResolver.detectDriveKey(for: urlStr, lineName: lineName) != nil
        {
            return try await resolveViaNativeNetdisk(
                rawUrl: urlStr,
                lineName: lineName,
                episode: episode,
                extraHeaders: mergedHeaders,
                extraSubtitles: spiderSubtitles,
                                extraExternalSubtitles: spiderExternalSubtitles,
                extraContainerHint: spiderContainerHint,
                storage: storage,
                headerProxy: headerProxy,
                rangeProxy: rangeProxy
            )
        }

        let isIsoTarget = BlurayIsoLease.isIsoTarget(urlStr) || BlurayIsoLease.isIsoTarget(episode.name)
        let needsParseOrSniff = !isIsoTarget && (
            forceParseOrSniff
                || !CmsEpisode(name: episode.name, url: urlStr).isDirectPlayable
                || Self.isOfficialVideoPageOrHtmlWrapper(urlStr)
        )
        let cfg = storage?.mergedConfig()
        var didResolveViaWebSniffer = false

        if needsParseOrSniff {
            let effectiveParses = parses.isEmpty ? (cfg?.parses ?? []) : parses
            let activeRules = cfg?.rules ?? []
            let activeAds = cfg?.ads ?? []
            var resolvedDirect = false

            // Stage 1: Concurrent prioritized JSON parse endpoints (race batches of up to 4)
            let jsonParseCandidates = Self.prioritizeJsonParseCandidates(
                sitePlayUrl: site.playUrl,
                siteHeaders: site.headers,
                parses: effectiveParses,
                lineName: lineName,
                effectiveFlag: effectiveFlag
            )
            if !jsonParseCandidates.isEmpty {
                let raceOutcome = await raceJsonParseCandidates(
                    jsonParseCandidates,
                    rawEpisodeUrl: urlStr,
                    episodeName: episode.name
                )
                if let winner = raceOutcome.winner {
                    urlStr = winner.url
                    mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, winner.headers])
                    resolvedDirect = true
                } else if let fallback = raceOutcome.fallback {
                    urlStr = fallback.url
                    mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, fallback.headers])
                    if !fallback.needsSniff
                        && CmsEpisode(name: episode.name, url: urlStr).isDirectPlayable
                        && !Self.isOfficialVideoPageOrHtmlWrapper(urlStr)
                    {
                        resolvedDirect = true
                    }
                }
            }

            // Stage 2: Static HTML stream extraction
            if !resolvedDirect,
               urlStr.lowercased().hasPrefix("http://") || urlStr.lowercased().hasPrefix("https://")
            {
                if let extracted = await tryStaticHtmlExtraction(
                    pageUrl: urlStr,
                    headers: mergedHeaders,
                    ads: activeAds
                ) {
                    urlStr = extracted.url
                    mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, extracted.headers])
                    resolvedDirect = true
                }
            }

            // Stage 3: Wired headless web sniffer callback (flag-prioritized web parses)
            if !resolvedDirect, let sniffer = currentWebSniffer() {
                var sniffTargets: [(url: String, headers: [String: String])] = []
                var seenTargets = Set<String>()
                func appendSniffTarget(_ targetUrl: String, _ targetHeaders: [String: String]) {
                    let clean = targetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    let lower = clean.lowercased()
                    guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                          seenTargets.insert(clean).inserted
                    else { return }
                    sniffTargets.append((clean, targetHeaders))
                }

                let prioritizedWebParses = Self.prioritizeWebParseCandidates(
                    parses: effectiveParses,
                    lineName: lineName,
                    effectiveFlag: effectiveFlag
                )
                let preferWebParsesFirst = Self.isOfficialVideoPageOrHtmlWrapper(urlStr)

                if !site.playUrl.isEmpty {
                    let wrapped = Self.buildParseTargetUrl(parseBase: site.playUrl, rawEpisodeUrl: urlStr)
                    appendSniffTarget(wrapped, LiveCatalogParser.mergeHeaders([mergedHeaders, site.headers]))
                }
                if !preferWebParsesFirst {
                    appendSniffTarget(urlStr, mergedHeaders)
                }
                for webParse in prioritizedWebParses.prefix(3) {
                    let wrapped = Self.buildParseTargetUrl(parseBase: webParse.url, rawEpisodeUrl: urlStr)
                    appendSniffTarget(wrapped, LiveCatalogParser.mergeHeaders([mergedHeaders, webParse.headers]))
                }
                if preferWebParsesFirst {
                    appendSniffTarget(urlStr, mergedHeaders)
                }

                for target in sniffTargets {
                    if let sniffed = await sniffer(target.url, target.headers, activeRules, activeAds, 12_000) {
                        let cleanSniffed = sniffed.url.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanSniffed.isEmpty {
                            urlStr = cleanSniffed
                            mergedHeaders = LiveCatalogParser.mergeHeaders([mergedHeaders, sniffed.headers])
                            didResolveViaWebSniffer = true
                            break
                        }
                    }
                }
            }
        }

        var combinedSubtitles: [String] = []
        var seenSubs = Set<String>()
        for rawSub in episode.subtitleUrls + spiderSubtitles {
            var resolvedSub = rawSub.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !resolvedSub.isEmpty else { continue }
            if let activeSubProxy = try? await catpawHost.resolveLocalProxyUrl(
                resolvedSub,
                defaultBundleHash: universalSiteBundleHash,
                storage: storage,
                subscriptionId: universalSubId,
                bundleFetcher: universalHealFetcher
            ) {
                resolvedSub = activeSubProxy
            }
            if seenSubs.insert(resolvedSub).inserted {
                combinedSubtitles.append(resolvedSub)
            }
        }

        var combinedExternalSubtitles: [ExternalSubtitleTrack] = []
        var seenExtSubUrls = Set<String>()
        for var extTrack in episode.externalSubtitles + spiderExternalSubtitles {
            var resolvedSub = extTrack.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !resolvedSub.isEmpty else { continue }
            if let activeSubProxy = try? await catpawHost.resolveLocalProxyUrl(
                resolvedSub,
                defaultBundleHash: universalSiteBundleHash,
                storage: storage,
                subscriptionId: universalSubId,
                bundleFetcher: universalHealFetcher
            ) {
                resolvedSub = activeSubProxy
            }
            extTrack.url = resolvedSub
            if seenExtSubUrls.insert(resolvedSub).inserted {
                combinedExternalSubtitles.append(extTrack)
            }
            if seenSubs.insert(resolvedSub).inserted {
                combinedSubtitles.append(resolvedSub)
            }
        }
        let finalContainerHint = !spiderContainerHint.isEmpty ? spiderContainerHint : episode.containerHint
        let finalFileNameHint = episode.originalFileName.isEmpty ? episode.name : episode.originalFileName

        return try await finalizePlayableUrl(
            urlStr: urlStr,
            headers: mergedHeaders,
            lineName: lineName,
            episodeName: episode.name,
            storage: storage,
            headerProxy: headerProxy,
            rangeProxy: rangeProxy,
            allowInvalidCert: false,
            preloadedAdHosts: cfg?.ads,
            subtitleUrls: combinedSubtitles,
            externalSubtitles: combinedExternalSubtitles,
            containerHint: finalContainerHint,
            audioCodecHint: episode.audioCodecHint,
            forceProxyWhenHeadersPresent: didResolveViaWebSniffer,
            fileNameHint: finalFileNameHint,
            defaultCatpawBundleHash: universalSiteBundleHash,
            subscriptionId: universalSubId,
            catpawBundleFetcher: universalHealFetcher
        )
    }

    /// Resolves a single companion/external subtitle track into a directly fetchable URL
    /// (preserving `file://` / `/...` / `http(s)://`, rewriting `catpaw://` and relative CatPaw proxy paths,
    /// and resolving netdisk custom schemes via `NetdiskShareResolver.resolveSubtitleTrack`).
    public func resolveExternalSubtitleTrack(
        _ track: ExternalSubtitleTrack,
        storage: IOSStorageManager? = nil,
        netdiskResolver: NetdiskShareResolver? = nil
    ) async -> ExternalSubtitleTrack? {
        let rawUrl = track.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawUrl.isEmpty else { return nil }
        let lower = rawUrl.lowercased()

        if lower.hasPrefix("file://") {
            var copy = track
            copy.url = rawUrl
            return copy
        }

        if let rewritten = try? await catpawHost.resolveLocalProxyUrl(
            rawUrl,
            defaultBundleHash: nil,
            storage: storage
        ), !rewritten.isEmpty {
            var copy = track
            copy.url = rewritten
            return copy
        }

        if rawUrl.hasPrefix("/") {
            var copy = track
            copy.url = rawUrl
            return copy
        }

        if Self.isMarcoNativeNetdiskUri(rawUrl)
            || NetdiskShareResolver.isSharePageOrCustomScheme(rawUrl)
        {
            let activeResolver = netdiskResolver ?? self.netdiskResolver
            guard var resolved = try? await activeResolver.resolveSubtitleTrack(
                rawUrl: rawUrl,
                titleHint: track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : track.title,
                storage: storage
            ) else {
                return nil
            }
            if resolved.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolved.title = track.title
            }
            if resolved.language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolved.language = track.language
            }
            if resolved.format.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolved.format = track.format
            }
            if !track.headers.isEmpty {
                resolved.headers = LiveCatalogParser.mergeHeaders([track.headers, resolved.headers])
            }
            resolved.isDefault = resolved.isDefault || track.isDefault
            resolved.allowInvalidCert = resolved.allowInvalidCert || track.allowInvalidCert
            return resolved
        }

        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            var copy = track
            copy.url = rawUrl
            return copy
        }

        return nil
    }

    private func resolveViaNativeNetdisk(
        rawUrl: String,
        lineName: String,
        episode: CmsEpisode,
        extraHeaders: [String: String],
        extraSubtitles: [String] = [],
        extraExternalSubtitles: [ExternalSubtitleTrack] = [],
        extraContainerHint: String = "",
        storage: IOSStorageManager?,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?
    ) async throws -> ResolvedPlayback {
        let prefs = storage?.preferences() ?? PlaybackPreferences()
        let effectiveFileName = episode.originalFileName.isEmpty ? episode.name : episode.originalFileName
        let effectiveContainerHint = !extraContainerHint.isEmpty ? extraContainerHint : episode.containerHint

        var resolvedNetdisk: ResolvedPlayback
        if let storage = storage {
            resolvedNetdisk = try await netdiskResolver.resolvePlayback(
                rawUrl: rawUrl,
                lineName: lineName,
                extraHeaders: extraHeaders,
                qualityPreference: prefs.netdiskQuality,
                playerKernel: prefs.playerKernel,
                storage: storage,
                rangeProxy: rangeProxy,
                headerProxy: headerProxy,
                originalFileName: effectiveFileName,
                containerHint: effectiveContainerHint
            )
        } else {
            resolvedNetdisk = try await cloudShareClient.resolvePlayback(
                rawUrl: rawUrl,
                storage: nil,
                preferredQuality: prefs.netdiskQuality
            )
        }

        var mergedSubUrls = resolvedNetdisk.subtitleUrls
        var seenSubs = Set(mergedSubUrls)
        for sub in episode.subtitleUrls + extraSubtitles where !sub.isEmpty && seenSubs.insert(sub).inserted {
            mergedSubUrls.append(sub)
        }
        resolvedNetdisk.subtitleUrls = mergedSubUrls
        var mergedExtSubs = resolvedNetdisk.externalSubtitles
        var seenExtUrls = Set(mergedExtSubs.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) })
        for extTrack in episode.externalSubtitles + extraExternalSubtitles {
            let trimmed = extTrack.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenExtUrls.insert(trimmed).inserted else { continue }
            mergedExtSubs.append(extTrack)
        }
        resolvedNetdisk.externalSubtitles = mergedExtSubs
        if resolvedNetdisk.containerHint.isEmpty && !effectiveContainerHint.isEmpty {
            resolvedNetdisk.containerHint = effectiveContainerHint
        }
        if resolvedNetdisk.audioCodecHint.isEmpty && !episode.audioCodecHint.isEmpty {
            resolvedNetdisk.audioCodecHint = episode.audioCodecHint
        }

        if BlurayIsoLease.isIsoTarget(resolvedNetdisk.originalUrl)
            || BlurayIsoLease.isIsoTarget(resolvedNetdisk.playableUrl.absoluteString)
            || BlurayIsoLease.isIsoTarget(episode.name)
            || BlurayIsoLease.isIsoTarget(episode.originalFileName)
        {
            let isoHeaders = resolvedNetdisk.isProxied ? [:] : resolvedNetdisk.headers
            let reader = HttpRangeIsoReader(url: resolvedNetdisk.playableUrl, headers: isoHeaders, session: session)
            let lease = try await openAndRetainIsoLease(reader: reader)
            return ResolvedPlayback(
                originalUrl: resolvedNetdisk.originalUrl,
                playableUrl: lease.url,
                headers: [:],
                isProxied: true,
                kernelLabel: lease.playlistInfo.isDvdVob ? "DVD 原盘 ISO 代理" : "蓝光原盘 ISO 代理",
                resolutionBadge: resolvedNetdisk.resolutionBadge.isEmpty ? "ISO 原盘" : resolvedNetdisk.resolutionBadge,
                rangeProxyResourceId: resolvedNetdisk.rangeProxyResourceId,
                headerProxySessionId: resolvedNetdisk.headerProxySessionId,
                subtitleUrls: resolvedNetdisk.subtitleUrls,
                externalSubtitles: resolvedNetdisk.externalSubtitles,
                containerHint: "iso",
                audioCodecHint: resolvedNetdisk.audioCodecHint
            )
        }
        return resolvedNetdisk
    }

    public static func isMarcoNativeNetdiskUri(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmwogg://")
            || lower.hasPrefix("mmcloud://")
            || lower.hasPrefix("mmquark://")
            || lower.hasPrefix("mmali://")
            || lower.hasPrefix("mmuc://")
            || lower.hasPrefix("mmbaidu://")
            || lower.hasPrefix("mmshare://")
            || lower.hasPrefix("mm115://")
            || lower.hasPrefix("mmxunlei://")
            || lower.hasPrefix("mmguangya://")
            || lower.hasPrefix("mmtianyi://")
            || lower.hasPrefix("mmyidong://")
            || lower.hasPrefix("mmpan123://")
            || lower.hasPrefix("mm123://")
            || lower.hasPrefix("mmpikpak://")
        {
            return true
        }
        if lower.hasPrefix("push://"),
           CloudShareUrlNormalizer.extendedCloudProviderForUrl(trimmed) != nil
        {
            return true
        }
        return false
    }

    public static func extractPlayUrl(from obj: [String: Any]) -> String? {
        if let str = obj["url"] as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let arr = obj["url"] as? [Any], !arr.isEmpty {
            let items = arr.map { item -> String in
                if item is NSNull { return "" }
                return String(describing: item).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var candidates: [String] = []
            if items.count >= 2 && items.count % 2 == 0 {
                var idx = 0
                while idx + 1 < items.count {
                    let candidate = items[idx + 1]
                    if !candidate.isEmpty { candidates.append(candidate) }
                    idx += 2
                }
            } else {
                candidates = items.filter { !$0.isEmpty }
            }
            if let valid = candidates.first(where: { !isEmptyOrPlaceholderPlayUrl($0) }) {
                return valid
            }
            return candidates.first
        }
        return nil
    }

    public static func isEmptyOrPlaceholderPlayUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        let placeholders: Set<String> = [
            "null", "undefined", "none", "nil", "error", "fail", "failed", "false", "0", "#",
        ]
        if placeholders.contains(lower) { return true }
        if lower.hasPrefix("error://") || lower.hasPrefix("toast://") || lower.hasPrefix("about:") {
            return true
        }
        return false
    }

    public static func resolveNetdiskFallbackTarget(
        returnedUrl: String?,
        originalUrl: String,
        episodeUrl: String,
        lineName: String
    ) -> String? {
        func isEligible(_ candidate: String, allowDirectNetdiskUrl: Bool) -> Bool {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !isEmptyOrPlaceholderPlayUrl(clean), !isLoopbackHttpUrl(clean) else {
                return false
            }
            if isMarcoNativeNetdiskUri(clean) {
                return true
            }
            if NetdiskShareResolver.isSharePageOrCustomScheme(clean) {
                return NetdiskShareResolver.detectDriveKey(for: clean, lineName: lineName) != nil
            }
            guard allowDirectNetdiskUrl,
                  let parsed = URL(string: clean),
                  let scheme = parsed.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = parsed.host, !host.isEmpty
            else {
                return false
            }
            return NetdiskShareResolver.detectDriveKey(for: clean, lineName: lineName) != nil
        }

        if let returned = returnedUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !isEmptyOrPlaceholderPlayUrl(returned)
        {
            if isLoopbackHttpUrl(returned) {
                return nil
            }
            if isEligible(returned, allowDirectNetdiskUrl: false) {
                return returned
            }
        }

        for candidate in [originalUrl, episodeUrl] {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if isEligible(clean, allowDirectNetdiskUrl: true) {
                return clean
            }
        }
        return nil
    }

    private static func isLoopbackHttpUrl(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty
        else {
            return false
        }
        return ResilientHttpClient.isLoopbackHost(host)
    }

    private static let sensitiveNetdiskHostMarkers: [String] = [
        "quark", "uc.cn", "baidu", "baidupcs", "alipan", "aliyundrive", "aliyunpds",
        "115.com", "115cdn", "xunlei", "guangyapan", "189.cn", "139.com",
        "123pan", "mypikpak", "pikpak",
    ]

    /// Decides whether a playable URL must route through `LocalHeaderProxyServer`:
    /// - HLS `.m3u8` / `.m3u` streams (and extensionless HLS endpoints containing `/hls`, `/m3u8`,
    ///   `/playlist`, `/manifest`, `format=hls`, `type=hls`, or `m3u8` in query) needing VOD ad
    ///   stripping or segment header rewriting;
    /// - Extensionless / non-container stream URLs carrying anti-hotlink headers (`Referer`,
    ///   `Origin`, `Cookie`) whose sub-requests or cross-origin redirects could drop headers;
    /// - Netdisk/cloud direct links carrying sensitive `Cookie` / `Authorization` headers.
    /// Ordinary MP4/MKV/FLV/TS/live/Emby/WebDAV/AList containers connect directly using native headers.
    public static func shouldRouteThroughHeaderProxy(
        url: URL,
        headers: [String: String],
        stripHlsAds: Bool,
        isLive: Bool = false,
        allowInvalidCert: Bool = false
    ) -> Bool {
        if allowInvalidCert && url.scheme?.lowercased() == "https" {
            return true
        }
        let ext = url.pathExtension.lowercased()
        let lowerPath = url.path.lowercased()
        let lowerQuery = (url.query ?? "").lowercased()
        let directContainerExts: Set<String> = [
            "mp4", "mkv", "flv", "mov", "webm", "avi", "ts", "m4v", "mp3", "m4a", "aac", "flac",
        ]
        let isExplicitDirectContainer = directContainerExts.contains(ext)

        let isExtensionlessHls = !isExplicitDirectContainer && (
            lowerPath.contains("/hls")
                || lowerPath.contains("/m3u8")
                || lowerPath.contains("/playlist")
                || lowerPath.contains("/manifest")
                || lowerQuery.contains("m3u8")
                || lowerQuery.contains("format=hls")
                || lowerQuery.contains("type=hls")
                || lowerQuery.contains("playlist")
        )
        let isHls = (ext == "m3u8" || ext == "m3u" || lowerPath.contains(".m3u8") || isExtensionlessHls)

        let hasAnyHeader = headers.contains { key, value in
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        let effectiveStripHlsAds = stripHlsAds && !isLive
        if isHls && (effectiveStripHlsAds || hasAnyHeader) {
            return true
        }

        let hasStrictAntiHotlinkHeader = headers.contains { key, value in
            let lowerKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return (lowerKey == "origin" || lowerKey == "cookie") && !cleanVal.isEmpty
        }
        if hasStrictAntiHotlinkHeader {
            return true
        }

        if !isExplicitDirectContainer {
            let hasRefererHeader = headers.contains { key, value in
                let lowerKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let cleanVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return lowerKey == "referer" && !cleanVal.isEmpty
            }
            if hasRefererHeader {
                return true
            }
        }

        let hasBasicAuth = headers.contains { key, value in
            let lowerKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return lowerKey == "authorization" && cleanVal.lowercased().hasPrefix("basic ")
        }
        if hasBasicAuth {
            return true
        }

        let hasSensitiveHeader = headers.contains { key, value in
            let lowerKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return (lowerKey == "cookie" || lowerKey == "authorization") && !cleanVal.isEmpty
        }
        if hasSensitiveHeader {
            let host = (url.host ?? "").lowercased()
            if !host.isEmpty && Self.sensitiveNetdiskHostMarkers.contains(where: { host.contains($0) }) {
                return true
            }
        }

        return false
    }

    private func finalizePlayableUrl(
        urlStr: String,
        headers: [String: String],
        lineName: String,
        episodeName: String = "",
        storage: IOSStorageManager?,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?,
        allowInvalidCert: Bool = false,
        preloadedAdHosts: [String]? = nil,
        subtitleUrls: [String] = [],
        externalSubtitles: [ExternalSubtitleTrack] = [],
        containerHint: String = "",
        audioCodecHint: String = "",
        embyPlaybackSession: EmbyPlaybackSessionMetadata? = nil,
        forceProxyWhenHeadersPresent: Bool = false,
        fileNameHint: String? = nil,
        defaultCatpawBundleHash: String? = nil,
        subscriptionId: String? = nil,
        catpawBundleFetcher: CatpawSourceHost.BundleSourceFetcher? = nil
    ) async throws -> ResolvedPlayback {
        var trimmed = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if let activeCatpawUrl = try await catpawHost.resolveLocalProxyUrl(
            trimmed,
            defaultBundleHash: defaultCatpawBundleHash,
            storage: storage,
            subscriptionId: subscriptionId,
            bundleFetcher: catpawBundleFetcher
        ) {
            trimmed = activeCatpawUrl
        }

        var effectiveSubtitles: [String] = []
        var seenSubSet = Set<String>()
        for rawSub in subtitleUrls {
            var cleanSub = rawSub.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanSub.isEmpty else { continue }
            if let resolvedSub = try? await catpawHost.resolveLocalProxyUrl(
                cleanSub,
                defaultBundleHash: defaultCatpawBundleHash,
                storage: storage,
                subscriptionId: subscriptionId,
                bundleFetcher: catpawBundleFetcher
            ) {
                cleanSub = resolvedSub
            }
            if seenSubSet.insert(cleanSub).inserted {
                effectiveSubtitles.append(cleanSub)
            }
        }

        var effectiveExternalSubtitles: [ExternalSubtitleTrack] = []
        var seenExtSubUrls = Set<String>()
        for var extTrack in externalSubtitles {
            var cleanSub = extTrack.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanSub.isEmpty else { continue }
            if let resolvedSub = try? await catpawHost.resolveLocalProxyUrl(
                cleanSub,
                defaultBundleHash: defaultCatpawBundleHash,
                storage: storage,
                subscriptionId: subscriptionId,
                bundleFetcher: catpawBundleFetcher
            ) {
                cleanSub = resolvedSub
            }
            extTrack.url = cleanSub
            if seenExtSubUrls.insert(cleanSub).inserted {
                effectiveExternalSubtitles.append(extTrack)
            }
            if seenSubSet.insert(cleanSub).inserted {
                effectiveSubtitles.append(cleanSub)
            }
        }

        let isIso = BlurayIsoLease.isIsoTarget(trimmed) || BlurayIsoLease.isIsoTarget(episodeName)

        if trimmed.hasPrefix("/") || trimmed.lowercased().hasPrefix("file://") {
            let localUrl = trimmed.lowercased().hasPrefix("file://")
                ? (URL(string: trimmed) ?? URL(fileURLWithPath: trimmed))
                : URL(fileURLWithPath: trimmed)
            if isIso {
                let reader = LocalFileIsoReader(fileUrl: localUrl)
                let lease = try await openAndRetainIsoLease(reader: reader)
                return ResolvedPlayback(
                    originalUrl: trimmed,
                    playableUrl: lease.url,
                    headers: [:],
                    isProxied: true,
                    kernelLabel: lease.playlistInfo.isDvdVob ? "DVD 原盘 ISO 代理" : "蓝光原盘 ISO 代理",
                    resolutionBadge: "ISO 原盘",
                    subtitleUrls: effectiveSubtitles,
                    externalSubtitles: effectiveExternalSubtitles,
                    containerHint: "iso"
                )
            }
            return ResolvedPlayback(
                originalUrl: trimmed,
                playableUrl: localUrl,
                headers: [:],
                isProxied: false,
                kernelLabel: "本地离线直放",
                resolutionBadge: NetdiskShareResolver.inferResolutionBadge(from: trimmed, fallbackQuality: "auto"),
                subtitleUrls: effectiveSubtitles,
                externalSubtitles: effectiveExternalSubtitles,
                containerHint: containerHint.isEmpty ? localUrl.pathExtension.lowercased() : containerHint,
                audioCodecHint: audioCodecHint
            )
        }

        guard let finalUrl = URL(string: CmsParser.normalizeUrl(trimmed)),
              let scheme = finalUrl.scheme?.lowercased(),
              ["http", "https", "rtmp", "rtsp"].contains(scheme)
        else {
            throw MarcoError.invalidFormat("无法解析出可播放的视频流地址")
        }

        if isIso && (scheme == "http" || scheme == "https") {
            let reader = HttpRangeIsoReader(
                url: finalUrl,
                headers: headers,
                session: session,
                allowInvalidCert: allowInvalidCert
            )
            let lease = try await openAndRetainIsoLease(reader: reader)
            return ResolvedPlayback(
                originalUrl: finalUrl.absoluteString,
                playableUrl: lease.url,
                headers: [:],
                isProxied: true,
                kernelLabel: lease.playlistInfo.isDvdVob ? "DVD 原盘 ISO 代理" : "蓝光原盘 ISO 代理",
                resolutionBadge: "ISO 原盘",
                allowInvalidCert: allowInvalidCert,
                subtitleUrls: effectiveSubtitles,
                externalSubtitles: effectiveExternalSubtitles,
                containerHint: "iso",
                audioCodecHint: audioCodecHint,
                embyPlaybackSession: embyPlaybackSession
            )
        }

        let prefs = storage?.preferences() ?? PlaybackPreferences()
        let hasNonEmptyHeaders = headers.contains { key, value in
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let needsProxy = Self.shouldRouteThroughHeaderProxy(
            url: finalUrl,
            headers: headers,
            stripHlsAds: prefs.hlsAdStripEnabled,
            isLive: false,
            allowInvalidCert: allowInvalidCert
        ) || (forceProxyWhenHeadersPresent && hasNonEmptyHeaders)
        if needsProxy, let proxy = headerProxy, (scheme == "http" || scheme == "https") {
            let effectiveFileNameHint: String? = {
                if let h = fileNameHint?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
                    return h
                }
                let ep = episodeName.trimmingCharacters(in: .whitespacesAndNewlines)
                return ep.isEmpty ? nil : ep
            }()
            let (sessionId, proxiedUrl) = try await proxy.registerStreamWithId(
                url: finalUrl,
                headers: headers,
                isLive: false,
                stripHlsAds: prefs.hlsAdStripEnabled,
                adHosts: preloadedAdHosts ?? (storage?.mergedConfig().ads ?? []),
                allowInvalidCert: allowInvalidCert,
                contentTypeHint: containerHint.isEmpty ? nil : containerHint,
                fileNameHint: effectiveFileNameHint
            )
            return ResolvedPlayback(
                originalUrl: finalUrl.absoluteString,
                playableUrl: proxiedUrl,
                headers: headers,
                isProxied: true,
                kernelLabel: allowInvalidCert ? "本地代理硬解 (自签名)" : "本地代理硬解",
                resolutionBadge: NetdiskShareResolver.inferResolutionBadge(from: finalUrl.absoluteString, fallbackQuality: "auto"),
                headerProxySessionId: sessionId,
                allowInvalidCert: allowInvalidCert,
                subtitleUrls: effectiveSubtitles,
                externalSubtitles: effectiveExternalSubtitles,
                containerHint: containerHint.isEmpty ? finalUrl.pathExtension.lowercased() : containerHint,
                audioCodecHint: audioCodecHint,
                embyPlaybackSession: embyPlaybackSession
            )
        }

        return ResolvedPlayback(
            originalUrl: finalUrl.absoluteString,
            playableUrl: finalUrl,
            headers: headers,
            isProxied: false,
            kernelLabel: "AVPlayer 硬解",
            resolutionBadge: NetdiskShareResolver.inferResolutionBadge(from: finalUrl.absoluteString, fallbackQuality: "auto"),
            allowInvalidCert: allowInvalidCert,
            subtitleUrls: effectiveSubtitles,
            externalSubtitles: effectiveExternalSubtitles,
            containerHint: containerHint.isEmpty ? finalUrl.pathExtension.lowercased() : containerHint,
            audioCodecHint: audioCodecHint,
            embyPlaybackSession: embyPlaybackSession
        )
    }

    private func openAndRetainIsoLease(reader: IsoRangeReader) async throws -> BlurayIsoLease {
        let lease = try await BlurayIsoLease.open(reader: reader)
        isoLeaseLock.lock()
        let previous = Array(activeIsoLeases.values)
        activeIsoLeases.removeAll()
        activeIsoLeases[lease.url.absoluteString] = lease
        isoLeaseLock.unlock()
        for old in previous {
            old.close()
        }
        return lease
    }

    private static func resolveExternalAllowInvalidCert(
        site: CmsSite,
        episodeUrl: String,
        storage: IOSStorageManager
    ) -> Bool {
        if site.api.hasPrefix(ExternalMediaLibraryDispatcher.embyPrefix) {
            let key = String(site.api.dropFirst(ExternalMediaLibraryDispatcher.embyPrefix.count))
            return storage.embyAccounts().first(where: { $0.key == key })?.allowInvalidCert ?? false
        }
        let mediaPrefixes: [(String, MediaLibraryKind)] = [
            (ExternalMediaLibraryDispatcher.jellyfinPrefix, .jellyfin),
            (ExternalMediaLibraryDispatcher.plexPrefix, .plex),
            (ExternalMediaLibraryDispatcher.webdavPrefix, .webdav),
            (ExternalMediaLibraryDispatcher.alistPrefix, .alist),
        ]
        for (prefix, kind) in mediaPrefixes where site.api.hasPrefix(prefix) {
            let key = String(site.api.dropFirst(prefix.count))
            return storage.mediaLibraryAccounts().first(where: { $0.kind == kind && $0.key == key })?.allowInvalidCert ?? false
        }
        let lowerEp = episodeUrl.lowercased()
        if lowerEp.hasPrefix("mmemby://play?"),
           let comps = URLComponents(string: episodeUrl),
           let key = comps.queryItems?.first(where: { $0.name == "key" })?.value
        {
            return storage.embyAccounts().first(where: { $0.key == key })?.allowInvalidCert ?? false
        }
        if (lowerEp.hasPrefix("mmjellyfin://play?") || lowerEp.hasPrefix("mmalist://play?")),
           let comps = URLComponents(string: episodeUrl),
           let key = comps.queryItems?.first(where: { $0.name == "key" })?.value
        {
            let kind: MediaLibraryKind = lowerEp.hasPrefix("mmjellyfin://") ? .jellyfin : .alist
            return storage.mediaLibraryAccounts().first(where: { $0.kind == kind && $0.key == key })?.allowInvalidCert ?? false
        }
        return false
    }

    private static func indicatesParseOrJx(_ obj: [String: Any]) -> Bool {
        let rawParse = (obj["parse"] as? NSNumber)?.intValue
            ?? (obj["parse"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? 0
        let rawJx = (obj["jx"] as? NSNumber)?.intValue
            ?? (obj["jx"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? 0
        return rawParse != 0 || rawJx != 0
    }

    private static func extractHeaderMap(from obj: [String: Any]) -> [String: String] {
        var extra: [String: String] = [:]
        if let hMap = (obj["header"] ?? obj["headers"]) as? [String: Any] {
            for (k, v) in hMap where !(v is NSNull) { extra[k] = String(describing: v) }
        } else if let hStr = (obj["header"] ?? obj["headers"]) as? String,
                  let hData = hStr.data(using: .utf8),
                  let hMap = (try? JSONSerialization.jsonObject(with: hData)) as? [String: Any]
        {
            for (k, v) in hMap where !(v is NSNull) { extra[k] = String(describing: v) }
        }
        return extra
    }

    // MARK: - Private Script Host, Dynamic JAR Fallback & Parse Helpers

    private enum ScriptHost: Sendable {
        case js(JsSourceHost)
        case drpy(DrpySourceHost)
    }

    private enum JarFallbackRoute: Sendable {
        case ruleAsset(String)
        case appGet(AppGetNativeClient.AppGetConfig)
        case cspApp(CmsSite)
        case html([String])
    }

    private enum CachedJarFallbackRoute: Sendable {
        case route(JarFallbackRoute, CmsSite)
        case none
    }

    private static func looksLikeDeclarativeRuleJson(_ obj: [String: Any]) -> Bool {
        let ruleKeys = [
            "分类url", "分类链接", "主页url", "数组", "列表数组规则", "首页片单列表数组规则",
            "分类列表数组规则", "homeVodNode", "cateNode", "cateManual", "dtUrlNode",
            "jiequshuzuqian", "zhuyejiequshuzuqian", "fenlei", "bfjiequshuzuqian",
            "find_rule", "sdetail_find_rule", "class_name",
        ]
        return ruleKeys.contains { obj[$0] != nil }
    }

    private func resolveJarFallbackRoute(
        for site: CmsSite
    ) async -> (route: JarFallbackRoute, effectiveSite: CmsSite)? {
        jarFallbackLock.lock()
        let cached = jarFallbackRouteBySite[site.key]
        jarFallbackLock.unlock()
        if let cached = cached {
            switch cached {
            case .route(let route, let effectiveSite): return (route, effectiveSite)
            case .none: return nil
            }
        }

        let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pluginRef.isEmpty else { return nil }
        guard let fetched = try? await JarDexAnalyzer.fetchJarBytes(
            reference: pluginRef,
            headers: site.headers,
            fetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate)
        ) else {
            return nil
        }

        let rawToDecode = (site.rawExtension?.isEmpty == false ? site.rawExtension! : site.ext)
        let decodedExt = JarDexAnalyzer.decodeGuardExtension(rawToDecode, jarData: fetched.data)
        var effectiveSite = site
        if !decodedExt.isEmpty && decodedExt != site.ext {
            effectiveSite.ext = decodedExt
        }

        let route: JarFallbackRoute?
        if let extData = ConfigDecoder.stripJsonComments(effectiveSite.ext).data(using: .utf8),
           let extObj = (try? JSONSerialization.jsonObject(with: extData)) as? [String: Any],
           Self.looksLikeDeclarativeRuleJson(extObj)
        {
            route = .ruleAsset(effectiveSite.ext)
        } else if let ruleText = JarDexAnalyzer.extractRuleAsset(
            jarData: fetched.data,
            api: effectiveSite.api,
            siteKey: effectiveSite.sourceKey,
            siteName: effectiveSite.name,
            extHint: effectiveSite.ext
        ),
           let data = ConfigDecoder.stripJsonComments(ruleText).data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           Self.looksLikeDeclarativeRuleJson(obj)
        {
            route = .ruleAsset(ruleText)
        } else if let extAppGet = AppGetNativeClient.parseConfigs(from: effectiveSite).first,
                  !extAppGet.dataKey.isEmpty
        {
            route = .appGet(extAppGet)
        } else {
            let analysis = JarDexAnalyzer.analyze(
                jarData: fetched.data,
                api: effectiveSite.api,
                siteKey: effectiveSite.sourceKey,
                siteName: effectiveSite.name
            )
            let hasAppGetPath = analysis.apiPaths.contains(where: { p in
                let l = p.lowercased()
                return l.contains("initv119") || l.contains("getappapi") || l.contains("qijiappapi")
            }) || analysis.allExtractedUrls.contains(where: { u in
                let l = u.lowercased()
                return l.contains("initv119") || l.contains("getappapi") || l.contains("qijiappapi")
            })

            let extLower = effectiveSite.ext.lowercased()
            let extAppApiUrl: String? = {
                guard extLower.hasPrefix("http://") || extLower.hasPrefix("https://") else { return nil }
                if extLower.contains("api.php/app")
                    || extLower.contains("xgapp.php")
                    || extLower.contains("api.php/v1.vod")
                    || extLower.contains("api.php/v2.vod")
                    || extLower.contains("api.php/provide/vod")
                {
                    return effectiveSite.ext.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return nil
            }()

            let appApiUrl = extAppApiUrl ?? analysis.allExtractedUrls.first(where: { u in
                let l = u.lowercased()
                return l.contains("api.php/app")
                    || l.contains("xgapp.php")
                    || l.contains("api.php/v1.vod")
                    || l.contains("api.php/v2.vod")
                    || l.contains("api.php/provide/vod")
            })

            let extHtmlOrigins = MacCmsHtmlFallbackSource.parseConfiguredOrigins(from: effectiveSite)
            var mergedHtmlOrigins: [String] = []
            var seenOrigins = Set<String>()
            for origin in extHtmlOrigins + analysis.candidateDomains {
                if seenOrigins.insert(origin).inserted {
                    mergedHtmlOrigins.append(origin)
                }
            }

            if hasAppGetPath, let firstOrigin = mergedHtmlOrigins.first {
                let isQiji = analysis.apiPaths.contains(where: { $0.lowercased().contains("qijiappapi") })
                    || analysis.allExtractedUrls.contains(where: { $0.lowercased().contains("qijiappapi") })
                let key = analysis.aesKeys.first ?? ""
                let iv = analysis.aesIvs.first ?? key
                let ua = analysis.userAgents.first ?? effectiveSite.ua
                route = .appGet(
                    AppGetNativeClient.AppGetConfig(
                        origin: firstOrigin,
                        dataKey: key,
                        dataIv: iv,
                        flavor: isQiji ? .qiji : .getApp,
                        ua: ua
                    )
                )
            } else if let appApiUrl = appApiUrl {
                var synth = effectiveSite
                synth.ext = appApiUrl
                route = .cspApp(synth)
            } else if !mergedHtmlOrigins.isEmpty {
                route = .html(mergedHtmlOrigins)
            } else {
                route = nil
            }
        }

        jarFallbackLock.lock()
        if jarFallbackRouteBySite.count >= 128, let oldest = jarFallbackRouteBySite.keys.first {
            jarFallbackRouteBySite.removeValue(forKey: oldest)
        }
        jarFallbackRouteBySite[site.key] = route.map { .route($0, effectiveSite) } ?? .none
        jarFallbackLock.unlock()
        return route.map { ($0, effectiveSite) }
    }

    private func parseRuleDict(_ ruleText: String) -> [String: Any]? {
        guard let data = ConfigDecoder.stripJsonComments(ruleText).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return obj
    }

    private func fetchHomeViaJarFallback(site: CmsSite) async throws -> SiteHomePayload? {
        guard let resolved = await resolveJarFallbackRoute(for: site) else { return nil }
        let effectiveSite = resolved.effectiveSite
        let payload: SiteHomePayload?
        switch resolved.route {
        case .ruleAsset(let ruleText):
            guard let rule = parseRuleDict(ruleText) else { return nil }
            payload = try await CspRuleEngines.homeContent(
                site: effectiveSite,
                preloadedRule: rule,
                fetchText: makeTextFetcher(isPrivate: effectiveSite.isEffectivelyPrivate)
            )
        case .appGet(let cfg):
            payload = try await appGetClient.fetchHome(site: effectiveSite, overrideConfig: cfg)
        case .cspApp(let synth):
            let res = try await cspBridge.homeContent(site: synth)
            let listing = CmsListing(page: 1, pageCount: 1, videos: res.videos, filters: res.filters)
            payload = SiteHomePayload(categories: res.categories, listing: listing, filters: res.filters)
        case .html(let origins):
            payload = try await htmlFallbackSource.fetchHome(site: effectiveSite, overrideOrigins: origins)
        }
        guard let result = payload, (!result.categories.isEmpty || !result.listing.videos.isEmpty) else {
            return nil
        }
        return result
    }

    private func fetchCategoryViaJarFallback(
        site: CmsSite,
        categoryId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CmsListing? {
        guard let resolved = await resolveJarFallbackRoute(for: site) else { return nil }
        let effectiveSite = resolved.effectiveSite
        switch resolved.route {
        case .ruleAsset(let ruleText):
            guard let rule = parseRuleDict(ruleText) else { return nil }
            return try await CspRuleEngines.categoryContent(
                site: effectiveSite,
                preloadedRule: rule,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: makeTextFetcher(isPrivate: effectiveSite.isEffectivelyPrivate)
            )
        case .appGet(let cfg):
            return try await appGetClient.fetchCategory(
                site: effectiveSite,
                categoryId: categoryId,
                page: page,
                filters: filters,
                overrideConfig: cfg
            )
        case .cspApp(let synth):
            return try await cspBridge.categoryContent(site: synth, categoryId: categoryId, page: page, filters: filters)
        case .html(let origins):
            return try await htmlFallbackSource.fetchCategory(
                site: effectiveSite,
                categoryId: categoryId,
                page: page,
                filters: filters,
                overrideOrigins: origins
            )
        }
    }

    private func fetchDetailViaJarFallback(site: CmsSite, video: CmsVideo) async throws -> CmsVideo? {
        guard let resolved = await resolveJarFallbackRoute(for: site) else { return nil }
        let effectiveSite = resolved.effectiveSite
        let detail: CmsVideo?
        switch resolved.route {
        case .ruleAsset(let ruleText):
            guard let rule = parseRuleDict(ruleText) else { return nil }
            detail = try await CspRuleEngines.detailContent(
                site: effectiveSite,
                preloadedRule: rule,
                video: video,
                fetchText: makeTextFetcher(isPrivate: effectiveSite.isEffectivelyPrivate)
            )
        case .appGet(let cfg):
            detail = try await appGetClient.fetchDetail(site: effectiveSite, video: video, overrideConfig: cfg)
        case .cspApp(let synth):
            detail = try await cspBridge.detailContent(site: synth, video: video)
        case .html(let origins):
            detail = try await htmlFallbackSource.fetchDetail(site: effectiveSite, video: video, overrideOrigins: origins)
        }
        guard let result = detail, !result.lines.isEmpty else {
            return nil
        }
        return result
    }

    private func searchViaJarFallback(site: CmsSite, keyword: String, page: Int) async throws -> [CmsVideo]? {
        guard let resolved = await resolveJarFallbackRoute(for: site) else { return nil }
        let effectiveSite = resolved.effectiveSite
        switch resolved.route {
        case .ruleAsset(let ruleText):
            guard let rule = parseRuleDict(ruleText) else { return nil }
            return try await CspRuleEngines.searchContent(
                site: effectiveSite,
                preloadedRule: rule,
                keyword: keyword,
                page: page,
                fetchText: makeTextFetcher(isPrivate: effectiveSite.isEffectivelyPrivate)
            )
        case .appGet(let cfg):
            return try await appGetClient.search(site: effectiveSite, keyword: keyword, page: page, overrideConfig: cfg)
        case .cspApp(let synth):
            return try await cspBridge.searchContent(site: synth, keyword: keyword, page: page).videos
        case .html(let origins):
            return try await htmlFallbackSource.search(site: effectiveSite, keyword: keyword, page: page, overrideOrigins: origins)
        }
    }

    private func resolvePlayViaJarFallback(
        site: CmsSite,
        episodeUrl: String
    ) async throws -> (url: String, headers: [String: String])? {
        guard let resolved = await resolveJarFallbackRoute(for: site) else { return nil }
        let effectiveSite = resolved.effectiveSite
        switch resolved.route {
        case .ruleAsset(let ruleText):
            guard let rule = parseRuleDict(ruleText) else { return nil }
            return try await CspRuleEngines.resolvePlayUrl(
                site: effectiveSite,
                preloadedRule: rule,
                episodeUrl: episodeUrl,
                fetchText: makeTextFetcher(isPrivate: effectiveSite.isEffectivelyPrivate)
            )
        case .appGet(let cfg):
            return try await appGetClient.resolvePlayUrl(site: effectiveSite, episodeUrl: episodeUrl, overrideConfig: cfg)
        case .cspApp(let synth):
            return try await cspBridge.resolvePlayUrl(site: synth, episodeUrl: episodeUrl)
        case .html:
            return try await htmlFallbackSource.resolvePlayUrl(site: effectiveSite, episodeUrl: episodeUrl)
        }
    }

    private func makeTextFetcher(isPrivate: Bool = false) -> CspTextFetcher {
        return { [weak self] url, headers in
            guard let self = self else { throw MarcoError.cancelled }
            return try await self.fetchText(from: url, headers: headers, isPrivate: isPrivate)
        }
    }

    private func makeBytesFetcher(isPrivate: Bool = false) -> WoggSource.BytesFetcher {
        return { [weak self] url, headers in
            guard let self = self else { throw MarcoError.cancelled }
            let (data, _) = try await self.fetchRawData(
                from: url,
                headers: headers,
                maxBytes: JarDexAnalyzer.maxJarBytes,
                isPrivate: isPrivate
            )
            return data
        }
    }

    internal func sitePayloadDict(_ site: CmsSite) -> [String: Any] {
        [
            "key": site.sourceKey,
            "name": site.name,
            "api": site.isCatPaw ? site.api : site.sourceApi,
            "type": site.type,
            "ext": site.rawExtension ?? site.ext,
            "jar": site.jar,
            "spider": site.spider,
            "group": site.group,
            "subscriptionId": site.subscriptionId,
            "isPrivate": site.isEffectivelyPrivate,
        ]
    }

    private func loadPythonSource(for site: CmsSite) async throws -> String {
        jsHostLock.lock()
        let cached = pythonSourceBySiteKey[site.key]
        jsHostLock.unlock()
        if let cached = cached { return cached }

        let source: String
        if site.api == "csp_LocalScript.py",
           let data = site.ext.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let inline = obj["script"] as? String
        {
            source = inline
        } else if site.isHttpApi {
            source = try await fetchText(from: site.api, headers: site.headers, isPrivate: site.isEffectivelyPrivate)
        } else {
            throw MarcoError.unsupportedSite("无法加载 Python 片源脚本")
        }

        jsHostLock.lock()
        pythonSourceBySiteKey[site.key] = source
        jsHostLock.unlock()
        return source
    }

    private func getOrCreateScriptHost(for site: CmsSite) async throws -> ScriptHost {
        try Task.checkCancellation()
        let extFingerprint = site.ext
        var evictedDrpyHost: DrpySourceHost?
        var evictedJsHost: JsSourceHost?
        var cancelledStaleTask: Task<ScriptHost, Error>?
        let sharedTask: Task<ScriptHost, Error>

        jsHostLock.lock()
        if let drpy = drpyHostsBySiteKey[site.key] {
            if drpy.site.ext == extFingerprint && !drpy.isClosed {
                jsHostLock.unlock()
                return .drpy(drpy)
            }
            evictedDrpyHost = drpyHostsBySiteKey.removeValue(forKey: site.key)
        }
        if let js = jsHostsBySiteKey[site.key] {
            if js.site.ext == extFingerprint && !js.isClosed {
                jsHostLock.unlock()
                return .js(js)
            }
            evictedJsHost = jsHostsBySiteKey.removeValue(forKey: site.key)
        }

        if let existing = inFlightScriptHostTasks[site.key], existing.extFingerprint == extFingerprint {
            sharedTask = existing.task
        } else {
            if let stale = inFlightScriptHostTasks.removeValue(forKey: site.key) {
                cancelledStaleTask = stale.task
            }
            let token = UUID()
            let siteKey = site.key
            let creationTask = Task<ScriptHost, Error> { [self] in
                defer {
                    self.jsHostLock.lock()
                    if self.inFlightScriptHostTasks[siteKey]?.token == token {
                        self.inFlightScriptHostTasks.removeValue(forKey: siteKey)
                    }
                    self.jsHostLock.unlock()
                }
                return try await self.createAndStoreScriptHost(for: site)
            }
            inFlightScriptHostTasks[siteKey] = (
                extFingerprint: extFingerprint,
                token: token,
                task: creationTask
            )
            sharedTask = creationTask
        }
        jsHostLock.unlock()

        cancelledStaleTask?.cancel()
        evictedDrpyHost?.signalImmediateAbort()
        evictedJsHost?.signalImmediateAbort()
        if evictedDrpyHost != nil || evictedJsHost != nil {
            let oldDrpy = evictedDrpyHost
            let oldJs = evictedJsHost
            DispatchQueue.global(qos: .utility).async {
                oldDrpy?.close()
                oldJs?.close()
            }
        }

        let host = try await sharedTask.value
        try Task.checkCancellation()
        return host
    }

    private func createAndStoreScriptHost(for site: CmsSite) async throws -> ScriptHost {
        try Task.checkCancellation()

        if let adapter = site.guardAdapterKey,
           !site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            let fetched = try await GuardPluginExtractor.fetchAndVerifyArtifact(
                reference: site.pluginReference,
                headers: site.headers,
                fetcher: makeBytesFetcher(isPrivate: site.isEffectivelyPrivate)
            )
            try Task.checkCancellation()
            let drpyHost: DrpySourceHost = try await GuardInitLimiter.shared.withPermit {
                try Task.checkCancellation()
                let extracted = try GuardPluginExtractor.extract(
                    artifactBytes: fetched.data,
                    adapter: adapter,
                    extension: site.rawExtension ?? (site.ext.isEmpty ? nil : site.ext)
                )
                try Task.checkCancellation()
                return try DrpySourceHost(
                    site: site,
                    ruleSource: extracted.rule,
                    origin: extracted.origin
                )
            }
            if Task.isCancelled {
                drpyHost.signalImmediateAbort()
                DispatchQueue.global(qos: .utility).async {
                    drpyHost.close()
                }
                throw CancellationError()
            }
            jsHostLock.lock()
            let replacedDrpy = drpyHostsBySiteKey.updateValue(drpyHost, forKey: site.key)
            jsHostLock.unlock()
            if let replaced = replacedDrpy, replaced !== drpyHost {
                replaced.signalImmediateAbort()
                DispatchQueue.global(qos: .utility).async {
                    replaced.close()
                }
            }
            return .drpy(drpyHost)
        }

        let scriptSource: String
        var resolvedOrigin = site.api
        if site.api == "csp_LocalScript.js" || site.api == "csp_LocalRule.js" {
            if let data = site.ext.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let inline = obj["script"] as? String
            {
                scriptSource = inline
                if let orig = obj["origin"] as? String, !orig.isEmpty { resolvedOrigin = orig }
            } else {
                scriptSource = site.ext
            }
        } else if site.isDrpySource && !site.ext.isEmpty {
            let trimmedExt = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
            let isVirtualExt = !site.isEffectivelyPrivate
                && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(trimmedExt)
            if trimmedExt.lowercased().hasPrefix("http://")
                || trimmedExt.lowercased().hasPrefix("https://")
                || isVirtualExt
            {
                scriptSource = try await fetchText(from: trimmedExt, headers: site.headers, isPrivate: site.isEffectivelyPrivate)
                resolvedOrigin = trimmedExt
            } else {
                scriptSource = trimmedExt
            }
        } else {
            scriptSource = try await fetchText(from: site.api, headers: site.headers, isPrivate: site.isEffectivelyPrivate)
        }
        try Task.checkCancellation()

        if DrpySourceHost.looksLikeDrpyRule(scriptSource) || site.isDrpySource {
            let finalOrigin = resolvedOrigin
            let drpyHost: DrpySourceHost = try await GuardInitLimiter.shared.withPermit {
                try Task.checkCancellation()
                return try DrpySourceHost(
                    site: site,
                    ruleSource: scriptSource,
                    origin: finalOrigin
                )
            }
            if Task.isCancelled {
                drpyHost.signalImmediateAbort()
                DispatchQueue.global(qos: .utility).async {
                    drpyHost.close()
                }
                throw CancellationError()
            }
            jsHostLock.lock()
            let replacedDrpy = drpyHostsBySiteKey.updateValue(drpyHost, forKey: site.key)
            jsHostLock.unlock()
            if let replaced = replacedDrpy, replaced !== drpyHost {
                replaced.signalImmediateAbort()
                DispatchQueue.global(qos: .utility).async {
                    replaced.close()
                }
            }
            return .drpy(drpyHost)
        }

        let host = try JsSourceHost(
            site: site,
            scriptSource: scriptSource,
            remoteModuleFetcher: makeTextFetcher(isPrivate: site.isEffectivelyPrivate)
        )
        if Task.isCancelled {
            host.signalImmediateAbort()
            DispatchQueue.global(qos: .utility).async {
                host.close()
            }
            throw CancellationError()
        }
        jsHostLock.lock()
        let replacedJs = jsHostsBySiteKey.updateValue(host, forKey: site.key)
        jsHostLock.unlock()
        if let replaced = replacedJs, replaced !== host {
            replaced.signalImmediateAbort()
            DispatchQueue.global(qos: .utility).async {
                replaced.close()
            }
        }
        return .js(host)
    }

    private func loadM3uVodPayload(site: CmsSite) async throws -> String {
        if !site.ext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return site.ext }
        let origin = m3uOrigin(for: site)
        guard origin.lowercased().hasPrefix("http") else {
            throw MarcoError.invalidFormat("M3U 点播源缺少可读取内容")
        }
        return try await fetchText(
            from: origin,
            headers: Self.effectiveHeaders(for: site),
            isPrivate: site.isEffectivelyPrivate
        )
    }

    private func m3uOrigin(for site: CmsSite) -> String {
        let lower = site.api.lowercased()
        if lower.hasPrefix("m3u_vod://") {
            return String(site.api.dropFirst("m3u_vod://".count))
        }
        return site.api
    }

    private static func buildParseTargetUrl(parseBase: String, rawEpisodeUrl: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        let encoded = rawEpisodeUrl.addingPercentEncoding(withAllowedCharacters: allowed) ?? rawEpisodeUrl
        if parseBase.contains("=") && (parseBase.hasSuffix("=") || parseBase.hasSuffix("&")) {
            return parseBase + encoded
        }
        if parseBase.contains("?") {
            return "\(parseBase)&url=\(encoded)"
        }
        return "\(parseBase)?url=\(encoded)"
    }

    private static let officialVideoPageHosts: [String] = [
        "v.qq.com",
        "film.qq.com",
        "iqiyi.com",
        "youku.com",
        "mgtv.com",
        "bilibili.com",
        "le.com",
        "letv.com",
        "sohu.com",
        "pptv.com",
        "ixigua.com",
        "1905.com",
        "fun.tv",
    ]

    private static let directPlayableMediaExtensions: Set<String> = [
        "m3u8", "m3u", "mp4", "flv", "mkv", "ts", "mpd", "webm", "mov", "m4v", "avi",
        "m4s", "mp3", "m4a", "aac", "flac",
    ]

    private static let htmlWrapperExtensions: Set<String> = [
        "html", "htm", "shtml",
    ]

    private static let dynamicWrapperExtensions: Set<String> = [
        "php", "asp", "aspx", "jsp",
    ]

    /// Returns `true` when `rawUrl` points to a major official video web page or an HTML/script
    /// wrapper page (rather than a direct media container/HLS stream), so playback resolution
    /// routes through Stage 1 JSON parses / Stage 2 static HTML extraction / Stage 3 web sniffer.
    public static func isOfficialVideoPageOrHtmlWrapper(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            return false
        }
        if ResilientHttpClient.isLoopbackHost(host) {
            return false
        }

        let ext = url.pathExtension.lowercased()
        if directPlayableMediaExtensions.contains(ext) {
            return false
        }
        let lowerPath = url.path.lowercased()
        let lowerQuery = (url.query ?? "").lowercased()
        if lowerPath.contains(".m3u8") || lowerPath.contains(".mp4") || lowerPath.contains(".flv") || lowerPath.contains(".mkv") {
            return false
        }

        if officialVideoPageHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
            return true
        }
        if htmlWrapperExtensions.contains(ext) {
            return true
        }
        if dynamicWrapperExtensions.contains(ext) {
            let hasExplicitStreamFormat = lowerQuery.contains("type=m3u8")
                || lowerQuery.contains("format=m3u8")
                || lowerQuery.contains("type=hls")
                || lowerQuery.contains("format=hls")
                || lowerQuery.contains("type=mp4")
                || lowerQuery.contains("format=mp4")
            return !hasExplicitStreamFormat
        }
        if lowerPath.contains("/vodplay/") || lowerPath.contains("/player/") || lowerPath.contains("/embed/") {
            return true
        }
        return false
    }

    private struct JsonParseCandidate: Sendable {
        let url: String
        let headers: [String: String]
        let priority: Int
        let originalIndex: Int
    }

    private struct JsonParseOutcome: Sendable {
        let url: String
        let headers: [String: String]
        let needsSniff: Bool
        let isDirectPlayable: Bool
    }

    private static func prioritizeWebParseCandidates(
        parses: [CmsParse],
        lineName: String,
        effectiveFlag: String
    ) -> [JsonParseCandidate] {
        let targetFlags: [String] = [lineName, effectiveFlag]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        var rawCandidates: [JsonParseCandidate] = []
        var nextOrder = 0
        for p in parses where p.type == 0 || p.type == 2 || p.type == 3 {
            let cleanUrl = p.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanUrl.isEmpty else { continue }
            let cleanFlags = p.flags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }

            let priority: Int
            if !cleanFlags.isEmpty && !targetFlags.isEmpty {
                let matchedFlag = cleanFlags.contains { flag in
                    targetFlags.contains { target in
                        target == flag || target.contains(flag) || flag.contains(target)
                    }
                }
                priority = matchedFlag ? 1 : 3
            } else if cleanFlags.isEmpty {
                priority = 2
            } else {
                priority = 3
            }

            rawCandidates.append(
                JsonParseCandidate(
                    url: cleanUrl,
                    headers: p.headers,
                    priority: priority,
                    originalIndex: nextOrder
                )
            )
            nextOrder += 1
        }

        rawCandidates.sort { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.originalIndex < rhs.originalIndex
        }

        var deduped: [JsonParseCandidate] = []
        var seenUrls = Set<String>()
        for cand in rawCandidates {
            if seenUrls.insert(cand.url).inserted {
                deduped.append(cand)
            }
        }
        return deduped
    }

    private static func prioritizeJsonParseCandidates(
        sitePlayUrl: String,
        siteHeaders: [String: String],
        parses: [CmsParse],
        lineName: String,
        effectiveFlag: String
    ) -> [JsonParseCandidate] {
        let targetFlags: [String] = [lineName, effectiveFlag]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        var rawCandidates: [JsonParseCandidate] = []
        var nextOrder = 0

        let cleanSitePlay = sitePlayUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSitePlay.isEmpty {
            rawCandidates.append(
                JsonParseCandidate(
                    url: cleanSitePlay,
                    headers: siteHeaders,
                    priority: 0,
                    originalIndex: nextOrder
                )
            )
            nextOrder += 1
        }

        for p in parses where p.type == 1 || p.type == 2 || p.type == 3 {
            let cleanUrl = p.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanUrl.isEmpty else { continue }
            let cleanFlags = p.flags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }

            let priority: Int
            if !cleanFlags.isEmpty && !targetFlags.isEmpty {
                let matchedFlag = cleanFlags.contains { flag in
                    targetFlags.contains { target in
                        target == flag || target.contains(flag) || flag.contains(target)
                    }
                }
                priority = matchedFlag ? 1 : 3
            } else if cleanFlags.isEmpty {
                priority = 2
            } else {
                priority = 3
            }

            rawCandidates.append(
                JsonParseCandidate(
                    url: cleanUrl,
                    headers: p.headers,
                    priority: priority,
                    originalIndex: nextOrder
                )
            )
            nextOrder += 1
        }

        rawCandidates.sort { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.originalIndex < rhs.originalIndex
        }

        var deduped: [JsonParseCandidate] = []
        var seenUrls = Set<String>()
        for cand in rawCandidates {
            if seenUrls.insert(cand.url).inserted {
                deduped.append(cand)
            }
        }
        return deduped
    }

    private func raceJsonParseCandidates(
        _ candidates: [JsonParseCandidate],
        rawEpisodeUrl: String,
        episodeName: String
    ) async -> (winner: JsonParseOutcome?, fallback: JsonParseOutcome?) {
        guard !candidates.isEmpty else { return (nil, nil) }
        let batchSize = 4
        let perCandidateTimeoutSeconds: TimeInterval = 4.5
        var directWinner: JsonParseOutcome?
        var sniffFallback: JsonParseOutcome?

        var batchStart = 0
        while batchStart < candidates.count && directWinner == nil {
            if Task.isCancelled { break }
            let batchEnd = min(batchStart + batchSize, candidates.count)
            let batch = Array(candidates[batchStart..<batchEnd])
            batchStart = batchEnd

            await withTaskGroup(of: JsonParseOutcome?.self) { group in
                for candidate in batch {
                    group.addTask { [weak self] in
                        guard let self = self, !Task.isCancelled else { return nil }
                        let parsed = try? await Self.withTimeout(
                            seconds: perCandidateTimeoutSeconds,
                            timeoutMessage: "解析接口超时"
                        ) {
                            await self.tryJsonParseEndpointOutcome(
                                parseBase: candidate.url,
                                rawEpisodeUrl: rawEpisodeUrl,
                                headers: candidate.headers,
                                episodeName: episodeName
                            )
                        }
                        return parsed ?? nil
                    }
                }

                for await outcome in group {
                    guard let outcome = outcome, !outcome.url.isEmpty else { continue }
                    if outcome.isDirectPlayable {
                        directWinner = outcome
                        group.cancelAll()
                        break
                    } else if sniffFallback == nil {
                        sniffFallback = outcome
                    }
                }
            }
        }

        return (directWinner, sniffFallback)
    }

    private func tryJsonParseEndpointOutcome(
        parseBase: String,
        rawEpisodeUrl: String,
        headers: [String: String],
        episodeName: String
    ) async -> JsonParseOutcome? {
        guard let parsed = await tryJsonParseEndpoint(
            parseBase: parseBase,
            rawEpisodeUrl: rawEpisodeUrl,
            headers: headers
        ) else {
            return nil
        }
        let isDirect = !parsed.needsSniff
            && !parsed.url.isEmpty
            && CmsEpisode(name: episodeName, url: parsed.url).isDirectPlayable
            && !Self.isOfficialVideoPageOrHtmlWrapper(parsed.url)
        return JsonParseOutcome(
            url: parsed.url,
            headers: parsed.headers,
            needsSniff: parsed.needsSniff,
            isDirectPlayable: isDirect
        )
    }

    private func tryJsonParseEndpoint(
        parseBase: String,
        rawEpisodeUrl: String,
        headers: [String: String]
    ) async -> (url: String, headers: [String: String], needsSniff: Bool)? {
        let target = Self.buildParseTargetUrl(parseBase: parseBase, rawEpisodeUrl: rawEpisodeUrl)
        guard let body = try? await fetchText(from: target, headers: headers),
              let data = ConfigDecoder.stripJsonComments(body).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return nil
        }
        let resolvedUrl = ((obj["url"] as? String) ?? ((obj["data"] as? [String: Any])?["url"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard resolvedUrl.lowercased().hasPrefix("http://") || resolvedUrl.lowercased().hasPrefix("https://") else {
            return nil
        }
        let extraHeaders = Self.extractHeaderMap(from: obj)
        let needsSniff = Self.indicatesParseOrJx(obj)
        return (resolvedUrl, extraHeaders, needsSniff)
    }

    /// Decodes JavaScript `unescape()` output (`%uXXXX` UTF-16 code units including surrogate pairs
    /// and `%XX` UTF-8 / Latin-1 percent escapes) into a Swift `String`.
    public static func decodeJsUnescape(_ input: String) -> String {
        guard input.contains("%") else { return input }
        let scalars = Array(input.unicodeScalars)
        let count = scalars.count
        var result = ""
        result.reserveCapacity(input.count)
        var pendingBytes: [UInt8] = []

        func hexValue(_ scalar: UnicodeScalar) -> UInt32? {
            switch scalar.value {
            case 48...57: return scalar.value - 48
            case 65...70: return scalar.value - 55
            case 97...102: return scalar.value - 87
            default: return nil
            }
        }

        func flushPendingBytes() {
            guard !pendingBytes.isEmpty else { return }
            if let utf8Str = String(bytes: pendingBytes, encoding: .utf8) {
                result.append(utf8Str)
            } else {
                for b in pendingBytes {
                    result.unicodeScalars.append(UnicodeScalar(b))
                }
            }
            pendingBytes.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < count {
            if scalars[i] == "%" {
                if i + 5 < count,
                   (scalars[i + 1] == "u" || scalars[i + 1] == "U"),
                   let h0 = hexValue(scalars[i + 2]),
                   let h1 = hexValue(scalars[i + 3]),
                   let h2 = hexValue(scalars[i + 4]),
                   let h3 = hexValue(scalars[i + 5])
                {
                    flushPendingBytes()
                    let unit = UInt16((h0 << 12) | (h1 << 8) | (h2 << 4) | h3)
                    if (0xD800...0xDBFF).contains(unit),
                       i + 11 < count,
                       scalars[i + 6] == "%",
                       (scalars[i + 7] == "u" || scalars[i + 7] == "U"),
                       let l0 = hexValue(scalars[i + 8]),
                       let l1 = hexValue(scalars[i + 9]),
                       let l2 = hexValue(scalars[i + 10]),
                       let l3 = hexValue(scalars[i + 11])
                    {
                        let low = UInt16((l0 << 12) | (l1 << 8) | (l2 << 4) | l3)
                        if (0xDC00...0xDFFF).contains(low) {
                            result.append(String(utf16CodeUnits: [unit, low], count: 2))
                            i += 12
                            continue
                        }
                    }
                    if let scalar = UnicodeScalar(unit) {
                        result.unicodeScalars.append(scalar)
                    }
                    i += 6
                    continue
                }
                if i + 2 < count,
                   let hi = hexValue(scalars[i + 1]),
                   let lo = hexValue(scalars[i + 2])
                {
                    pendingBytes.append(UInt8((hi << 4) | lo))
                    i += 3
                    continue
                }
            }
            flushPendingBytes()
            result.unicodeScalars.append(scalars[i])
            i += 1
        }
        flushPendingBytes()
        return result
    }

    private static func decodeBase64Flexible(_ raw: String) -> String? {
        var cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        let rem = cleaned.count % 4
        if rem != 0 {
            cleaned += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: cleaned), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func extractBalancedObjectBlock(named varName: String, in html: String) -> String? {
        let pattern = #"(?:\bvar\s+|\blet\s+|\bconst\s+|window\.)?"# + varName + #"\s*=\s*\{"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let fullRange = NSRange(html.startIndex..., in: html)
        guard let match = re.firstMatch(in: html, range: fullRange),
              let matchRange = Range(match.range, in: html)
        else {
            return nil
        }
        let openBraceIdx = html.index(before: matchRange.upperBound)
        var idx = openBraceIdx
        var depth = 0
        var inQuote: Character? = nil
        var escaped = false
        var scanned = 0
        let maxScan = 32_768

        while idx < html.endIndex && scanned < maxScan {
            let ch = html[idx]
            if let q = inQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == q {
                    inQuote = nil
                }
            } else {
                if ch == "\"" || ch == "'" {
                    inQuote = ch
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let endIdx = html.index(after: idx)
                        return String(html[openBraceIdx..<endIdx])
                    }
                }
            }
            idx = html.index(after: idx)
            scanned += 1
        }
        return nil
    }

    private static func parsePlayerObjectFields(from block: String) -> (url: String, encrypt: Int)? {
        let cleanedJson = ConfigDecoder.stripJsonComments(block)
        if let data = cleanedJson.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]
        {
            let rawUrl = ((obj["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawUrl.isEmpty {
                let encVal: Int = {
                    if let n = obj["encrypt"] as? NSNumber { return n.intValue }
                    if let s = obj["encrypt"] as? String {
                        return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                    }
                    return 0
                }()
                return (rawUrl, encVal)
            }
        }

        // Lenient fallback for non-strict JS object literals (single quotes / unquoted keys)
        let urlPattern = #"["']?url["']?\s*:\s*["']([^"']+)["']"#
        guard let urlRe = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive]),
              let urlMatch = urlRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
              let urlRange = Range(urlMatch.range(at: 1), in: block)
        else {
            return nil
        }
        let rawUrl = String(block[urlRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawUrl.isEmpty else { return nil }

        var encVal = 0
        let encPattern = #"["']?encrypt["']?\s*:\s*["']?(\d+)["']?"#
        if let encRe = try? NSRegularExpression(pattern: encPattern, options: [.caseInsensitive]),
           let encMatch = encRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
           let encRange = Range(encMatch.range(at: 1), in: block)
        {
            encVal = Int(String(block[encRange])) ?? 0
        }
        return (rawUrl, encVal)
    }

    private static func decodePlayerPayloadUrl(_ rawUrl: String, encryptMode: Int) -> String {
        var value = rawUrl
            .replacingOccurrences(of: "\\/", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if encryptMode == 2 {
            if let b64Decoded = decodeBase64Flexible(value) {
                value = decodeJsUnescape(b64Decoded)
            } else {
                value = decodeJsUnescape(value)
            }
        } else if encryptMode == 1 {
            value = decodeJsUnescape(value)
        } else {
            let lower = value.lowercased()
            if lower.hasPrefix("http%3a") || lower.hasPrefix("https%3a") || lower.hasPrefix("%u0068") {
                value = decodeJsUnescape(value)
            }
        }
        return value
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts a playable media URL from a static HTML play page (`player_aaaa`, `player_data`,
    /// `cms_player` with MacCMS `encrypt` modes 0/1/2, `<video>/<source>`, and direct media links).
    public static func extractStaticPlayableUrl(
        fromHtml html: String,
        pageUrl: String,
        ads: [String] = []
    ) -> String? {
        guard !html.isEmpty else { return nil }
        let normalizedAds = ads
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let cleanPageUrl = pageUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonMediaExts: Set<String> = [
            "html", "htm", "shtml", "js", "css", "png", "jpg", "jpeg",
            "gif", "webp", "svg", "ico", "woff", "woff2", "ttf", "json", "xml",
        ]
        let webPlayerPageHosts: [String] = [
            "v.qq.com", "iqiyi.com", "youku.com", "mgtv.com", "bilibili.com", "le.com", "sohu.com",
        ]
        let mediaExts = [".m3u8", ".m3u", ".mp4", ".flv", ".mpd", ".mkv", ".webm", ".mov"]

        func isAdUrl(_ candidate: String) -> Bool {
            let lower = candidate.lowercased()
            let host = URL(string: candidate)?.host?.lowercased() ?? ""
            for ad in normalizedAds {
                if !host.isEmpty && (host == ad || host.hasSuffix("." + ad)) { return true }
                if lower.contains(ad) { return true }
            }
            return false
        }

        func validateCandidate(_ raw: String, allowExtensionlessStream: Bool) -> String? {
            let unescaped = raw
                .replacingOccurrences(of: "\\/", with: "/")
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !unescaped.isEmpty else { return nil }
            let resolved = CmsParser.resolveUrl(base: pageUrl, relative: unescaped)
            let lower = resolved.lowercased()
            guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                  resolved != cleanPageUrl,
                  !isAdUrl(resolved),
                  !CmsEpisode(name: "", url: resolved).isNetdiskUrl
            else {
                return nil
            }
            let pathOnly = (lower.components(separatedBy: "#").first ?? lower)
                .components(separatedBy: "?").first ?? lower
            if mediaExts.contains(where: { pathOnly.hasSuffix($0) }) {
                return resolved
            }
            guard allowExtensionlessStream else { return nil }
            guard let parsedUrl = URL(string: resolved) else { return nil }
            let ext = parsedUrl.pathExtension.lowercased()
            if nonMediaExts.contains(ext) {
                return nil
            }
            let host = (parsedUrl.host ?? "").lowercased()
            if !host.isEmpty,
               webPlayerPageHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) })
            {
                return nil
            }
            if ["php", "asp", "aspx", "jsp"].contains(ext) {
                let lowerFull = lower
                let hasStreamMarker = lowerFull.contains("m3u8")
                    || lowerFull.contains("mp4")
                    || lowerFull.contains("hls")
                    || lowerFull.contains("stream")
                    || lowerFull.contains("token=")
                if !hasStreamMarker {
                    return nil
                }
            }
            return resolved
        }

        // 1. MacCMS player_aaaa / player_data / cms_player JSON objects (encrypt 0 / 1 / 2)
        for varName in ["player_aaaa", "player_data", "cms_player"] {
            if let block = extractBalancedObjectBlock(named: varName, in: html),
               let fields = parsePlayerObjectFields(from: block)
            {
                let decoded = decodePlayerPayloadUrl(fields.url, encryptMode: fields.encrypt)
                if let candidate = validateCandidate(decoded, allowExtensionlessStream: true) {
                    return candidate
                }
            }
        }

        // 2. <video>/<source src="..."> & direct media URL fallbacks
        let patterns = [
            #"<(?:video|source)\b[^>]*\bsrc\s*=\s*["']([^"']+)["']"#,
            #"(https?:\\?/\\?/[^\s"'<>\\]+\.(?:m3u8|mp4|flv|mpd|mkv|webm)(?:\?[^\s"'<>\\]*)?)"#,
        ]
        let nsRange = NSRange(html.startIndex..., in: html)
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in re.matches(in: html, range: nsRange) {
                let capIdx = match.numberOfRanges > 1 ? 1 : 0
                guard let r = Range(match.range(at: capIdx), in: html) else { continue }
                if let candidate = validateCandidate(String(html[r]), allowExtensionlessStream: false) {
                    return candidate
                }
            }
        }
        return nil
    }

    private func tryStaticHtmlExtraction(
        pageUrl: String,
        headers: [String: String],
        ads: [String]
    ) async -> (url: String, headers: [String: String])? {
        guard let fetched = try? await fetchRawData(
            from: pageUrl,
            headers: headers,
            maxBytes: 2 * 1024 * 1024
        ) else {
            return nil
        }
        let mime = (fetched.response?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if mime.contains("mpegurl") || mime.hasPrefix("video/") || mime.contains("dash+xml") {
            return (pageUrl, [:])
        }
        guard let html = try? ConfigDecoder.decodeTextDocument(fetched.data), !html.isEmpty else {
            return nil
        }
        if let candidate = Self.extractStaticPlayableUrl(fromHtml: html, pageUrl: pageUrl, ads: ads) {
            return (candidate, ["Referer": pageUrl])
        }
        return nil
    }

    private func mergeVideoFallback(primary: CmsVideo, fallback: CmsVideo) -> CmsVideo {
        let trimmedPrimaryId = primary.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlaceholderId = trimmedPrimaryId.isEmpty || trimmedPrimaryId == "0" || trimmedPrimaryId == "1"
        let resolvedId = isPlaceholderId && !fallback.id.isEmpty ? fallback.id : (trimmedPrimaryId.isEmpty ? fallback.id : primary.id)
        let primaryPosterUsable = !primary.poster.isEmpty && !CmsParser.isBrokenPosterUrl(primary.poster)
        let resolvedPoster = primaryPosterUsable ? primary.poster : (fallback.poster.isEmpty ? primary.poster : fallback.poster)
        return CmsVideo(
            id: resolvedId,
            title: primary.title.isEmpty ? fallback.title : primary.title,
            poster: resolvedPoster,
            remarks: primary.remarks.isEmpty ? fallback.remarks : primary.remarks,
            year: primary.year.isEmpty ? fallback.year : primary.year,
            area: primary.area.isEmpty ? fallback.area : primary.area,
            actor: primary.actor.isEmpty ? fallback.actor : primary.actor,
            director: primary.director.isEmpty ? fallback.director : primary.director,
            description: primary.description.isEmpty ? fallback.description : primary.description,
            tag: primary.tag.isEmpty ? fallback.tag : primary.tag,
            doubanScore: primary.doubanScore ?? fallback.doubanScore,
            rtScore: primary.rtScore ?? fallback.rtScore,
            lines: primary.lines.isEmpty ? fallback.lines : primary.lines,
            sourceWarnings: primary.sourceWarnings.isEmpty ? fallback.sourceWarnings : primary.sourceWarnings,
            backdropUrl: primary.backdropUrl.isEmpty ? fallback.backdropUrl : primary.backdropUrl,
            logoUrl: primary.logoUrl.isEmpty ? fallback.logoUrl : primary.logoUrl
        )
    }

    private func appendQuery(_ rawBase: String, params: [String: String]) -> String {
        let normalized = CmsParser.normalizeUrl(rawBase)
        guard var comps = URLComponents(string: normalized) else { return normalized }
        var items = comps.queryItems ?? []
        for (k, v) in params.sorted(by: { $0.key < $1.key }) {
            items.removeAll { $0.name == k }
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        return comps.string ?? normalized
    }
}
