// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

// MARK: - Site Health Models

/// Classified health outcome for a single CMS source site probe.
public enum SiteHealthStatus: Codable, Equatable, Sendable {
    case healthy(latencyMs: Int, count: Int)
    case slow(latencyMs: Int, count: Int)
    case empty(latencyMs: Int)
    case parseFailed(reason: String)
    case unreachable(reason: String)
    case unsupported(reason: String)

    private enum CodingKeys: String, CodingKey {
        case kind
        case latencyMs
        case count
        case reason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "healthy":
            let ms = try c.decodeIfPresent(Int.self, forKey: .latencyMs) ?? 1
            let count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
            self = .healthy(latencyMs: ms, count: count)
        case "slow":
            let ms = try c.decodeIfPresent(Int.self, forKey: .latencyMs) ?? SourceHealthProbeService.defaultSlowThresholdMs
            let count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
            self = .slow(latencyMs: ms, count: count)
        case "empty":
            let ms = try c.decodeIfPresent(Int.self, forKey: .latencyMs) ?? 1
            self = .empty(latencyMs: ms)
        case "parseFailed":
            let reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? "解析异常"
            self = .parseFailed(reason: reason)
        case "unsupported":
            let reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? "当前端暂不支持"
            self = .unsupported(reason: reason)
        default:
            let reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? "连接失败"
            self = .unreachable(reason: reason)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .healthy(let latencyMs, let count):
            try c.encode("healthy", forKey: .kind)
            try c.encode(latencyMs, forKey: .latencyMs)
            try c.encode(count, forKey: .count)
        case .slow(let latencyMs, let count):
            try c.encode("slow", forKey: .kind)
            try c.encode(latencyMs, forKey: .latencyMs)
            try c.encode(count, forKey: .count)
        case .empty(let latencyMs):
            try c.encode("empty", forKey: .kind)
            try c.encode(latencyMs, forKey: .latencyMs)
        case .parseFailed(let reason):
            try c.encode("parseFailed", forKey: .kind)
            try c.encode(reason, forKey: .reason)
        case .unreachable(let reason):
            try c.encode("unreachable", forKey: .kind)
            try c.encode(reason, forKey: .reason)
        case .unsupported(let reason):
            try c.encode("unsupported", forKey: .kind)
            try c.encode(reason, forKey: .reason)
        }
    }

    public var isHealthyOrSlow: Bool {
        switch self {
        case .healthy, .slow:
            return true
        case .empty, .parseFailed, .unreachable, .unsupported:
            return false
        }
    }

    public var isCleanableFailure: Bool {
        switch self {
        case .empty, .parseFailed, .unreachable:
            return true
        case .healthy, .slow, .unsupported:
            return false
        }
    }

    public var isDeadOrParseFailed: Bool {
        switch self {
        case .parseFailed, .unreachable:
            return true
        case .healthy, .slow, .empty, .unsupported:
            return false
        }
    }

    public var isEmpty: Bool {
        if case .empty = self { return true }
        return false
    }

    public var isSlow: Bool {
        if case .slow = self { return true }
        return false
    }

    public var isUnsupported: Bool {
        if case .unsupported = self { return true }
        return false
    }

    public var latencyMs: Int? {
        switch self {
        case .healthy(let ms, _), .slow(let ms, _), .empty(let ms):
            return ms
        case .parseFailed, .unreachable, .unsupported:
            return nil
        }
    }

    public var videoCount: Int? {
        switch self {
        case .healthy(_, let count), .slow(_, let count):
            return count
        case .empty:
            return 0
        case .parseFailed, .unreachable, .unsupported:
            return nil
        }
    }

    public var failureReason: String? {
        switch self {
        case .parseFailed(let reason), .unreachable(let reason), .unsupported(let reason):
            return reason
        case .healthy, .slow, .empty:
            return nil
        }
    }

    public var requiresManualVerification: Bool {
        if case .unreachable(let reason) = self {
            return SourceHealthProbeService.looksLikeVerificationText(reason)
        }
        return false
    }

    public var shortBadgeText: String {
        switch self {
        case .healthy(let ms, _):
            return "\(max(1, ms))ms"
        case .slow(let ms, _):
            return "慢 \(max(1, ms))ms"
        case .empty:
            return "空源"
        case .parseFailed:
            return "解析异常"
        case .unreachable(let reason):
            return SourceHealthProbeService.looksLikeVerificationText(reason) ? "需验证" : "失效"
        case .unsupported:
            return "受限"
        }
    }
}

/// Persisted health probe result for a single CMS site.
public struct SiteHealthProbeResult: Codable, Equatable, Sendable {
    public let siteKey: String
    public let status: SiteHealthStatus
    public let checkedAtMs: Int64

    public init(
        siteKey: String,
        status: SiteHealthStatus,
        checkedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.siteKey = siteKey
        self.status = status
        self.checkedAtMs = checkedAtMs
    }
}

/// Live progress snapshot emitted while concurrently probing CMS sites.
public struct SiteHealthProbeProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let healthyCount: Int
    public let issueCount: Int
    public let latestResult: SiteHealthProbeResult?

    public init(
        completed: Int,
        total: Int,
        healthyCount: Int,
        issueCount: Int,
        latestResult: SiteHealthProbeResult? = nil
    ) {
        self.completed = completed
        self.total = total
        self.healthyCount = healthyCount
        self.issueCount = issueCount
        self.latestResult = latestResult
    }

    public var fraction: Double {
        guard total > 0 else { return 0.0 }
        return min(max(Double(completed) / Double(total), 0.0), 1.0)
    }
}

// MARK: - Multi-Depot Health Models

/// Classified health outcome for a single sub-depot endpoint probe.
public enum DepotHealthStatus: Codable, Equatable, Sendable {
    case healthy(latencyMs: Int, siteCount: Int)
    case dead(reason: String)

    private enum CodingKeys: String, CodingKey {
        case kind
        case latencyMs
        case siteCount
        case reason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "healthy":
            let ms = try c.decodeIfPresent(Int.self, forKey: .latencyMs) ?? 1
            let count = try c.decodeIfPresent(Int.self, forKey: .siteCount) ?? 0
            self = .healthy(latencyMs: ms, siteCount: count)
        default:
            let reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? "子仓连接失败"
            self = .dead(reason: reason)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .healthy(let latencyMs, let siteCount):
            try c.encode("healthy", forKey: .kind)
            try c.encode(latencyMs, forKey: .latencyMs)
            try c.encode(siteCount, forKey: .siteCount)
        case .dead(let reason):
            try c.encode("dead", forKey: .kind)
            try c.encode(reason, forKey: .reason)
        }
    }

    public var isHealthy: Bool {
        if case .healthy = self { return true }
        return false
    }

    public var latencyMs: Int? {
        if case .healthy(let ms, _) = self { return ms }
        return nil
    }

    public var siteCount: Int? {
        if case .healthy(_, let count) = self { return count }
        return nil
    }

    public var failureReason: String? {
        if case .dead(let reason) = self { return reason }
        return nil
    }

    public var shortBadgeText: String {
        switch self {
        case .healthy(let ms, let siteCount):
            return "\(siteCount)源 · \(max(1, ms))ms"
        case .dead:
            return "失效"
        }
    }
}

/// Persisted health probe result for a single multi-depot sub-warehouse.
public struct DepotHealthProbeResult: Codable, Equatable, Sendable {
    public let depotUrl: String
    public let depotName: String
    public let status: DepotHealthStatus
    public let checkedAtMs: Int64

    public init(
        depotUrl: String,
        depotName: String,
        status: DepotHealthStatus,
        checkedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.depotUrl = depotUrl
        self.depotName = depotName
        self.status = status
        self.checkedAtMs = checkedAtMs
    }
}

/// Live progress snapshot emitted while concurrently probing multi-depot sub-warehouses.
public struct DepotHealthProbeProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let healthyCount: Int
    public let deadCount: Int
    public let latestResult: DepotHealthProbeResult?

    public init(
        completed: Int,
        total: Int,
        healthyCount: Int,
        deadCount: Int,
        latestResult: DepotHealthProbeResult? = nil
    ) {
        self.completed = completed
        self.total = total
        self.healthyCount = healthyCount
        self.deadCount = deadCount
        self.latestResult = latestResult
    }

    public var fraction: Double {
        guard total > 0 else { return 0.0 }
        return min(max(Double(completed) / Double(total), 0.0), 1.0)
    }
}

// MARK: - Bounded-Concurrency Health Probe Engine

/// Cancellable, bounded-concurrency health probe service for CMS source sites and multi-depot
/// sub-warehouses. Records EWMA latencies into `SiteLatencyTracker` and optionally persists
/// probe results via `IOSStorageManager`.
public final class SourceHealthProbeService: @unchecked Sendable {
    public static let defaultSiteConcurrency: Int = 8
    public static let defaultSiteTimeoutSeconds: TimeInterval = 5.5
    public static let defaultHeavyRuntimeTimeoutSeconds: TimeInterval = 10.0
    public static let defaultSlowThresholdMs: Int = 2200
    public static let defaultDepotConcurrency: Int = 6
    public static let defaultDepotTimeoutSeconds: TimeInterval = 5.0

    public typealias SiteProbeHandler = @Sendable (CmsSite) async -> SiteHealthStatus
    public typealias DepotProbeHandler = @Sendable (CmsDepot) async -> DepotHealthStatus

    private let cmsClient: CmsClient
    private let storage: IOSStorageManager?
    private let latencyTracker: SiteLatencyTracker

    public init(
        cmsClient: CmsClient = CmsClient(),
        storage: IOSStorageManager? = nil,
        latencyTracker: SiteLatencyTracker? = nil
    ) {
        self.cmsClient = cmsClient
        self.storage = storage
        self.latencyTracker = latencyTracker ?? cmsClient.latencyTracker
    }

    /// Computes the effective per-site timeout budget for real network probing (`customHandler == nil`).
    /// Guard-ported and CatPaw sites frequently perform multi-domain failover or local runtime cold-starts,
    /// so they receive at least `10.0s` to prevent false timeouts on live networks.
    public static func effectiveProbeTimeout(
        for site: CmsSite,
        requestedTimeout: TimeInterval
    ) -> TimeInterval {
        let clamped = max(0.2, requestedTimeout)
        if site.isGuardPortedSource || site.isCatPaw {
            return max(clamped, defaultHeavyRuntimeTimeoutSeconds)
        }
        return clamped
    }

    /// Concurrently probes the given `sites` with bounded worker concurrency, streams progress
    /// callbacks, updates `SiteLatencyTracker`, and optionally merges/persists results to storage.
    public func probeSites(
        sites: [CmsSite],
        maxConcurrency: Int = SourceHealthProbeService.defaultSiteConcurrency,
        perSiteTimeoutSeconds: TimeInterval = SourceHealthProbeService.defaultSiteTimeoutSeconds,
        persistResults: Bool = true,
        customHandler: SiteProbeHandler? = nil,
        onProgress: (@Sendable (SiteHealthProbeProgress) -> Void)? = nil
    ) async -> [String: SiteHealthProbeResult] {
        var uniqueSites: [CmsSite] = []
        uniqueSites.reserveCapacity(sites.count)
        var seenKeys = Set<String>()
        for site in sites where !site.key.isEmpty && seenKeys.insert(site.key).inserted {
            uniqueSites.append(site)
        }
        guard !uniqueSites.isEmpty else { return [:] }

        let workerCount = min(max(maxConcurrency, 1), 12)
        let clampedTimeout = max(0.2, perSiteTimeoutSeconds)

        // Prewarm deduplicated plugin JAR archives BEFORE per-site timeout timers begin so
        // cold 15-40MB JAR downloads never cause false timeouts on Guard/DEX-backed sites.
        // Skip prewarm when a custom mock handler is supplied so unit tests stay deterministic and 0ms.
        if customHandler == nil && !Task.isCancelled {
            await prewarmPluginJars(for: uniqueSites)
        }

        let coordinator = SiteProbeCoordinator(sites: uniqueSites)

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<min(workerCount, uniqueSites.count) {
                group.addTask { [self] in
                    while !Task.isCancelled {
                        guard let site = await coordinator.nextSite() else { return }
                        if Task.isCancelled { return }

                        let effectiveTimeout: TimeInterval
                        let status: SiteHealthStatus
                        if let custom = customHandler {
                            effectiveTimeout = clampedTimeout
                            status = await custom(site)
                        } else {
                            effectiveTimeout = Self.effectiveProbeTimeout(for: site, requestedTimeout: clampedTimeout)
                            status = await self.probeSingleSite(site, timeoutSeconds: effectiveTimeout)
                        }
                        if Task.isCancelled { return }

                        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                        let result = SiteHealthProbeResult(
                            siteKey: site.key,
                            status: status,
                            checkedAtMs: nowMs
                        )
                        let recordedMs = Double(status.latencyMs ?? Int(effectiveTimeout * 1000.0))
                        self.latencyTracker.record(
                            siteKey: site.key,
                            latencyMs: recordedMs,
                            succeeded: status.isHealthyOrSlow
                        )

                        await coordinator.record(result, onProgress: onProgress)
                    }
                }
            }
        }

        let finalResults = await coordinator.allResults()
        if persistResults, let storage = storage, !finalResults.isEmpty {
            var merged = storage.siteHealthResults()
            for (key, value) in finalResults {
                merged[key] = value
            }
            storage.saveSiteHealthResults(merged)
        }
        return finalResults
    }

    private struct JarPrewarmTarget: Sendable {
        let normalizedUrl: String
        let reference: String
        let headers: [String: String]
        let isPrivate: Bool
    }

    private func prewarmPluginJars(for sites: [CmsSite]) async {
        var targets: [JarPrewarmTarget] = []
        var seenUrls = Set<String>()
        for site in sites where site.supported {
            let ref = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ref.isEmpty,
                  let parsed = GuardPluginExtractor.parsePluginReference(ref)
            else { continue }
            if seenUrls.insert(parsed.url).inserted {
                targets.append(JarPrewarmTarget(
                    normalizedUrl: parsed.url,
                    reference: ref,
                    headers: site.headers,
                    isPrivate: site.isEffectivelyPrivate
                ))
            }
        }
        guard !targets.isEmpty else { return }

        let clientRef = cmsClient
        let storageRef = storage ?? .shared
        let prewarmConcurrency = min(4, targets.count)
        let queue = JarPrewarmCoordinator(targets: targets)

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<prewarmConcurrency {
                group.addTask {
                    while !Task.isCancelled {
                        guard let target = await queue.next() else { return }
                        if Task.isCancelled { return }
                        let _: Bool? = try? await Self.withTimeout(
                            seconds: 8.0,
                            timeoutMessage: "插件包预热超时"
                        ) {
                            _ = try await JarDexAnalyzer.fetchJarBytes(
                                reference: target.reference,
                                headers: target.headers,
                                fetcher: { urlStr, headers in
                                    let (data, _) = try await clientRef.fetchRawData(
                                        from: urlStr,
                                        headers: headers,
                                        maxBytes: JarDexAnalyzer.maxJarBytes,
                                        isPrivate: target.isPrivate,
                                        timeoutOverride: 8.0,
                                        storage: storageRef
                                    )
                                    return data
                                }
                            )
                            return true
                        }
                    }
                }
            }
        }
    }

    /// Concurrently probes the given multi-depot `depots` with bounded worker concurrency,
    /// streams progress callbacks, and optionally merges/persists results to storage.
    public func probeDepots(
        depots: [CmsDepot],
        maxConcurrency: Int = SourceHealthProbeService.defaultDepotConcurrency,
        perDepotTimeoutSeconds: TimeInterval = SourceHealthProbeService.defaultDepotTimeoutSeconds,
        persistResults: Bool = true,
        customHandler: DepotProbeHandler? = nil,
        onProgress: (@Sendable (DepotHealthProbeProgress) -> Void)? = nil
    ) async -> [String: DepotHealthProbeResult] {
        var uniqueDepots: [CmsDepot] = []
        uniqueDepots.reserveCapacity(depots.count)
        var seenUrls = Set<String>()
        for depot in depots {
            let cleanUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanUrl.isEmpty, seenUrls.insert(cleanUrl).inserted else { continue }
            uniqueDepots.append(depot)
        }
        guard !uniqueDepots.isEmpty else { return [:] }

        let workerCount = min(max(maxConcurrency, 1), 12)
        let clampedTimeout = max(0.2, perDepotTimeoutSeconds)
        let coordinator = DepotProbeCoordinator(depots: uniqueDepots)

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<min(workerCount, uniqueDepots.count) {
                group.addTask { [self] in
                    while !Task.isCancelled {
                        guard let depot = await coordinator.nextDepot() else { return }
                        if Task.isCancelled { return }

                        let status: DepotHealthStatus
                        if let custom = customHandler {
                            status = await custom(depot)
                        } else {
                            status = await self.probeSingleDepot(depot, timeoutSeconds: clampedTimeout)
                        }
                        if Task.isCancelled { return }

                        let cleanUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
                        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                        let result = DepotHealthProbeResult(
                            depotUrl: cleanUrl,
                            depotName: depot.name,
                            status: status,
                            checkedAtMs: nowMs
                        )

                        await coordinator.record(result, onProgress: onProgress)
                    }
                }
            }
        }

        let finalResults = await coordinator.allResults()
        if persistResults, let storage = storage, !finalResults.isEmpty {
            var merged = storage.depotHealthResults()
            for (url, value) in finalResults {
                merged[url] = value
            }
            storage.saveDepotHealthResults(merged)
        }
        return finalResults
    }

    // MARK: - Default Probe Logic & Error Classification

    /// Deterministically maps an error thrown during a site probe into a `SiteHealthStatus`.
    public static func classifySiteError(_ error: Error) -> SiteHealthStatus {
        if let marcoErr = error as? MarcoError {
            switch marcoErr {
            case .invalidFormat(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if looksLikeVerificationText(trimmed) {
                    return .unreachable(reason: "需要网页验证码验证")
                }
                return .parseFailed(reason: trimmed.isEmpty ? "返回格式解析异常" : trimmed)
            case .emptyConfiguration:
                return .parseFailed(reason: "响应配置为空")
            case .unsupportedSite(let detail), .unsupported(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return .unsupported(reason: trimmed.isEmpty ? "当前端暂不支持" : trimmed)
            case .scriptExecutionFailed(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if looksLikeVerificationText(trimmed) {
                    return .unreachable(reason: "需要网页验证码验证")
                }
                if looksLikeParseFailureText(trimmed) {
                    return .parseFailed(reason: trimmed.isEmpty ? "脚本解析异常" : trimmed)
                }
                return .unreachable(reason: trimmed.isEmpty ? "脚本执行失败" : trimmed)
            case .networkFailure(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if looksLikeVerificationText(trimmed) {
                    return .unreachable(reason: "需要网页验证码验证")
                }
                return .unreachable(reason: trimmed.isEmpty ? "网络请求失败" : trimmed)
            case .storageError(let detail), .webdavError(let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return .unreachable(reason: trimmed.isEmpty ? "请求异常" : trimmed)
            case .netdiskAuthRequired(_, let detail), .netdiskSessionExpired(_, let detail):
                let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return .unsupported(reason: trimmed.isEmpty ? "需要网盘授权登录" : trimmed)
            case .cancelled:
                return .unreachable(reason: "已取消")
            }
        }

        if error is DecodingError {
            return .parseFailed(reason: "JSON 数据解码失败")
        }

        let desc = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikeVerificationText(desc) {
            return .unreachable(reason: "需要网页验证码验证")
        }
        if looksLikeParseFailureText(desc) {
            return .parseFailed(reason: desc.isEmpty ? "数据解析异常" : desc)
        }
        return .unreachable(reason: desc.isEmpty ? "无法连接片源或请求超时" : desc)
    }

    public static func looksLikeVerificationText(_ text: String) -> Bool {
        let lower = text.lowercased()
        let tokens = [
            "drpy_verification_required",
            "安全验证",
            "验证码",
            "人机验证",
            "captcha",
            "safelinechallenge",
            "checking your browser",
        ]
        return tokens.contains { lower.contains($0) }
    }

    private static func looksLikeParseFailureText(_ text: String) -> Bool {
        let lower = text.lowercased()
        let parseTokens = [
            "json",
            "parse",
            "syntax",
            "decode",
            "decoding",
            "invalid format",
            "malformed",
            "unexpected token",
            "解析",
            "格式",
        ]
        return parseTokens.contains { lower.contains($0) }
    }

    private func probeSingleSite(_ site: CmsSite, timeoutSeconds: TimeInterval) async -> SiteHealthStatus {
        if !site.supported {
            let reason = site.unsupportedReason.trimmingCharacters(in: .whitespacesAndNewlines)
            return .unsupported(reason: reason.isEmpty ? "当前端暂不支持" : reason)
        }

        let startNs = DispatchTime.now().uptimeNanoseconds
        let clientRef = cmsClient
        let storageRef = storage
        let isHeavyRuntime = site.isGuardPortedSource || site.isCatPaw
        let secondaryCap: TimeInterval = isHeavyRuntime ? 4.5 : 3.0

        do {
            let home = try await Self.withTimeout(
                seconds: timeoutSeconds,
                timeoutMessage: "片源响应超时"
            ) {
                try await clientRef.fetchHome(site: site, storage: storageRef)
            }

            let elapsedMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            let homeCount = home.listing.videos.count
            if homeCount > 0 {
                return elapsedMs >= Self.defaultSlowThresholdMs
                    ? .slow(latencyMs: elapsedMs, count: homeCount)
                    : .healthy(latencyMs: elapsedMs, count: homeCount)
            }

            if !home.categories.isEmpty || site.searchable {
                var secondaryError: Error?
                let elapsedSec = Double(elapsedMs) / 1000.0
                let searchBudget = min(secondaryCap, max(0.8, timeoutSeconds - elapsedSec))

                if site.searchable {
                    do {
                        let searchResults = try await Self.withTimeout(
                            seconds: searchBudget,
                            timeoutMessage: "搜索校验超时"
                        ) {
                            try await clientRef.search(site: site, keyword: "电影", page: 1, storage: storageRef)
                        }
                        let totalMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
                        if !searchResults.isEmpty {
                            return totalMs >= Self.defaultSlowThresholdMs
                                ? .slow(latencyMs: totalMs, count: searchResults.count)
                                : .healthy(latencyMs: totalMs, count: searchResults.count)
                        }
                    } catch is CancellationError {
                        return .unreachable(reason: "已取消")
                    } catch {
                        secondaryError = error
                    }
                }

                if let firstCategory = home.categories.first {
                    let afterSearchSec = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000_000.0
                    let categoryBudget = min(secondaryCap, max(0.8, timeoutSeconds - afterSearchSec))
                    do {
                        let catListing = try await Self.withTimeout(
                            seconds: categoryBudget,
                            timeoutMessage: "分类校验超时"
                        ) {
                            try await clientRef.fetchCategory(
                                site: site,
                                categoryId: firstCategory.id,
                                page: 1,
                                storage: storageRef
                            )
                        }
                        let totalMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
                        if !catListing.videos.isEmpty {
                            return totalMs >= Self.defaultSlowThresholdMs
                                ? .slow(latencyMs: totalMs, count: catListing.videos.count)
                                : .healthy(latencyMs: totalMs, count: catListing.videos.count)
                        }
                    } catch is CancellationError {
                        return .unreachable(reason: "已取消")
                    } catch {
                        if secondaryError == nil || Self.looksLikeVerificationText(error.localizedDescription) {
                            secondaryError = error
                        }
                    }
                }

                if let err = secondaryError {
                    return Self.classifySiteError(err)
                }
                let finalMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
                return .empty(latencyMs: finalMs)
            }

            return .empty(latencyMs: elapsedMs)
        } catch is CancellationError {
            return .unreachable(reason: "已取消")
        } catch {
            return Self.classifySiteError(error)
        }
    }

    private func probeSingleDepot(_ depot: CmsDepot, timeoutSeconds: TimeInterval) async -> DepotHealthStatus {
        let startNs = DispatchTime.now().uptimeNanoseconds
        let clientRef = cmsClient

        do {
            let config: CmsConfig = try await Self.withTimeout(
                seconds: timeoutSeconds,
                timeoutMessage: "子仓响应超时"
            ) {
                try await clientRef.fetchDepotConfig(depot).config
            }
            let elapsedMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            let siteCount = config.sites.count
            if siteCount > 0 || !config.lives.isEmpty {
                return .healthy(latencyMs: elapsedMs, siteCount: siteCount)
            }
            return .dead(reason: "仓内无可用片源")
        } catch is CancellationError {
            return .dead(reason: "已取消")
        } catch {
            let desc = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            return .dead(reason: desc.isEmpty ? "子仓连接失败或超时" : desc)
        }
    }

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        timeoutMessage: String,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clamped = max(0.05, seconds)
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
                throw MarcoError.networkFailure(timeoutMessage)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw MarcoError.networkFailure(timeoutMessage)
            }
            return first
        }
    }

    private actor JarPrewarmCoordinator {
        private let targets: [JarPrewarmTarget]
        private var nextIndex: Int = 0

        init(targets: [JarPrewarmTarget]) {
            self.targets = targets
        }

        func next() -> JarPrewarmTarget? {
            guard nextIndex < targets.count else { return nil }
            let target = targets[nextIndex]
            nextIndex += 1
            return target
        }
    }
}

// MARK: - Internal Concurrency Coordinators

private actor SiteProbeCoordinator {
    private let sites: [CmsSite]
    private var nextIndex: Int = 0
    private var completed: Int = 0
    private var healthyCount: Int = 0
    private var issueCount: Int = 0
    private var results: [String: SiteHealthProbeResult] = [:]

    init(sites: [CmsSite]) {
        self.sites = sites
        self.results.reserveCapacity(sites.count)
    }

    func nextSite() -> CmsSite? {
        guard nextIndex < sites.count else { return nil }
        let site = sites[nextIndex]
        nextIndex += 1
        return site
    }

    func record(
        _ result: SiteHealthProbeResult,
        onProgress: (@Sendable (SiteHealthProbeProgress) -> Void)?
    ) {
        results[result.siteKey] = result
        completed += 1
        if result.status.isHealthyOrSlow {
            healthyCount += 1
        } else {
            issueCount += 1
        }
        let progress = SiteHealthProbeProgress(
            completed: completed,
            total: sites.count,
            healthyCount: healthyCount,
            issueCount: issueCount,
            latestResult: result
        )
        onProgress?(progress)
    }

    func allResults() -> [String: SiteHealthProbeResult] {
        results
    }
}

private actor DepotProbeCoordinator {
    private let depots: [CmsDepot]
    private var nextIndex: Int = 0
    private var completed: Int = 0
    private var healthyCount: Int = 0
    private var deadCount: Int = 0
    private var results: [String: DepotHealthProbeResult] = [:]

    init(depots: [CmsDepot]) {
        self.depots = depots
        self.results.reserveCapacity(depots.count)
    }

    func nextDepot() -> CmsDepot? {
        guard nextIndex < depots.count else { return nil }
        let depot = depots[nextIndex]
        nextIndex += 1
        return depot
    }

    func record(
        _ result: DepotHealthProbeResult,
        onProgress: (@Sendable (DepotHealthProbeProgress) -> Void)?
    ) {
        results[result.depotUrl] = result
        completed += 1
        if result.status.isHealthy {
            healthyCount += 1
        } else {
            deadCount += 1
        }
        let progress = DepotHealthProbeProgress(
            completed: completed,
            total: depots.count,
            healthyCount: healthyCount,
            deadCount: deadCount,
            latestResult: result
        )
        onProgress?(progress)
    }

    func allResults() -> [String: DepotHealthProbeResult] {
        results
    }
}
