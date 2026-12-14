// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation
import Network
import Security

/// System DNS first with bounded DoH fallback on resolution failure or DNS poisoning.
/// Preserves TLS SNI (`sec_protocol_options_set_tls_server_name`) and HTTP `Host` header
/// when dialing bootstrap DoH servers or resolved IP addresses directly.
public final class DohResolver: @unchecked Sendable {
    public typealias SystemLookupHandler = @Sendable (_ host: String) async throws -> [String]
    public typealias DohQueryHandler = @Sendable (_ endpointUrl: URL, _ bootstrapIp: String) async throws -> Data
    public typealias DirectIpFetchHandler = @Sendable (
        _ request: URLRequest,
        _ ips: [String],
        _ timeoutSeconds: TimeInterval
    ) async throws -> (Data, HTTPURLResponse)

    public struct DohProvider: Hashable, Sendable {
        public let endpoint: String
        public let bootstrapIp: String
        public let isDomestic: Bool

        public init(endpoint: String, bootstrapIp: String, isDomestic: Bool = false) {
            self.endpoint = endpoint
            self.bootstrapIp = bootstrapIp
            self.isDomestic = isDomestic
        }
    }

    public static let shared = DohResolver()

    /// Fast timeout applied when racing domestic DoH resolvers in parallel.
    public static let domesticRaceTimeoutSeconds: TimeInterval = 1.5
    /// Strict total wall-clock cap for `resolveViaDohOnly(host:)` across all tiers.
    public static let dohOnlyTotalCapSeconds: TimeInterval = 1.5
    /// Maximum number of resolved IP literals raced concurrently during Happy-Eyeballs fallback.
    public static let happyEyeballsMaxIps: Int = 3
    /// Stagger interval (in milliseconds) between concurrent Happy-Eyeballs IP connection attempts.
    public static let happyEyeballsStaggerMs: UInt64 = 200
    /// Per-IP connection/read timeout cap during Happy-Eyeballs fallback.
    public static let happyEyeballsPerIpCapSeconds: TimeInterval = 3.5

    /// Multi-provider DoH merge window after first valid answer so a single poisoned/flaky resolver
    /// cannot shadow clean answers from peer resolvers (mirrors Android Cms.resolveViaDoh merge window).
    public static let multiProviderMergeWindowSeconds: TimeInterval = 0.22
    /// TTL for pinning a verified responsive direct IP per host.
    public static let goodIpTtlSeconds: TimeInterval = 600
    /// Cooldown TTL for demoting a failed/poisoned direct IP per host.
    public static let badIpTtlSeconds: TimeInterval = 300

    /// Constructs an IP-literal DoH / HTTP-DNS endpoint URL cleanly via `URLComponents`.
    public static func makeIpDohEndpointUrl(
        bootstrapIp: String,
        path: String,
        scheme: String = "https"
    ) -> String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = bootstrapIp
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        return components.url?.absoluteString ?? ""
    }

    /// Domestic fast DoH & public HTTP-DNS tier (Alibaba 223.5.5.5 + Tencent DNSPod 1.12.12.12 / 119.29.29.29).
    /// Encrypted HTTPS DoH providers (RFC 8484 wire `/dns-query` + JSON `/resolve`) launch immediately;
    /// cleartext HTTP-DNS (`119.29.29.29/d`) is staggered behind encrypted DoH so it never shadows clean answers.
    public static let domesticProviders: [DohProvider] = [
        DohProvider(
            endpoint: makeIpDohEndpointUrl(bootstrapIp: "223.5.5.5", path: "/dns-query"),
            bootstrapIp: "223.5.5.5",
            isDomestic: true
        ),
        DohProvider(
            endpoint: makeIpDohEndpointUrl(bootstrapIp: "223.5.5.5", path: "/resolve"),
            bootstrapIp: "223.5.5.5",
            isDomestic: true
        ),
        DohProvider(
            endpoint: "https://dns.alidns.com/resolve",
            bootstrapIp: "223.5.5.5",
            isDomestic: true
        ),
        DohProvider(
            endpoint: makeIpDohEndpointUrl(bootstrapIp: "1.12.12.12", path: "/dns-query"),
            bootstrapIp: "1.12.12.12",
            isDomestic: true
        ),
        DohProvider(
            endpoint: makeIpDohEndpointUrl(bootstrapIp: "1.12.12.12", path: "/resolve"),
            bootstrapIp: "1.12.12.12",
            isDomestic: true
        ),
        DohProvider(
            endpoint: makeIpDohEndpointUrl(bootstrapIp: "119.29.29.29", path: "/d", scheme: "http"),
            bootstrapIp: "119.29.29.29",
            isDomestic: true
        ),
    ]

    /// Secondary international DoH fallback tier.
    public static let secondaryProviders: [DohProvider] = [
        DohProvider(
            endpoint: "https://cloudflare-dns.com/dns-query",
            bootstrapIp: "1.1.1.1",
            isDomestic: false
        ),
        DohProvider(
            endpoint: "https://dns.google/resolve",
            bootstrapIp: "8.8.8.8",
            isDomestic: false
        ),
    ]

    public static let defaultProviders: [DohProvider] = domesticProviders + secondaryProviders

    private static let maxCacheEntries = 128
    private static let maxDohResponseBytes = 65_536
    private static let maxHttpResponseBytes = 16 * 1024 * 1024
    private static let maxTtlSeconds: TimeInterval = 300

    private struct CacheEntry {
        let ips: [String]
        let expiresAt: Date
    }

    private struct GoodIpEntry {
        let ip: String
        let expiresAt: Date
    }

    internal struct DohQueryOutcome: Sendable {
        let ips: [String]
        let minTtl: TimeInterval
        let sawRecord: Bool
    }

    private let systemLookup: SystemLookupHandler
    private let dohQuery: DohQueryHandler?
    private let directIpFetch: DirectIpFetchHandler?
    private let providers: [DohProvider]
    private let lookupTimeoutSeconds: TimeInterval
    private let queryTimeoutSeconds: TimeInterval
    private let now: @Sendable () -> Date

    private let cacheLock = NSLock()
    private var cache: [String: CacheEntry] = [:]
    private var cacheOrder: [String] = []
    private var goodIpByHost: [String: GoodIpEntry] = [:]
    private var badIpsByHost: [String: [String: Date]] = [:]
    private let inFlightLock = NSLock()
    private var inFlightLookups: [String: (token: UUID, task: Task<[String], Never>)] = [:]
    private let networkQueue = DispatchQueue(label: "com.pilipala.marcomovie.doh", qos: .utility, attributes: .concurrent)

    public init(
        systemLookup: SystemLookupHandler? = nil,
        dohQuery: DohQueryHandler? = nil,
        directIpFetch: DirectIpFetchHandler? = nil,
        providers: [DohProvider] = DohResolver.defaultProviders,
        lookupTimeoutSeconds: TimeInterval = 2.0,
        queryTimeoutSeconds: TimeInterval = 3.0,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.systemLookup = systemLookup ?? { host in
            try await Self.performSystemGetAddrInfo(host: host, timeoutSeconds: lookupTimeoutSeconds)
        }
        self.dohQuery = dohQuery
        self.directIpFetch = directIpFetch
        self.providers = providers
        self.lookupTimeoutSeconds = max(0.2, lookupTimeoutSeconds)
        self.queryTimeoutSeconds = max(0.2, queryTimeoutSeconds)
        self.now = now
    }

    public func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheOrder.removeAll()
        goodIpByHost.removeAll()
        badIpsByHost.removeAll()
        cacheLock.unlock()

        inFlightLock.lock()
        let staleTasks = inFlightLookups.values.map(\.task)
        inFlightLookups.removeAll()
        inFlightLock.unlock()

        for task in staleTasks {
            task.cancel()
        }
    }

    /// Pins a responsive IP for `host` (clearing any bad-IP mark) so subsequent direct-IP
    /// requests reuse the verified fast edge immediately.
    public func recordGoodIp(_ ip: String, forHost host: String) {
        let cleanIp = Self.stripHostBrackets(ip.trimmingCharacters(in: .whitespacesAndNewlines))
        let normalizedHost = Self.normalizeDnsName(host)
        guard !cleanIp.isEmpty, !normalizedHost.isEmpty, Self.isIpLiteral(cleanIp) else { return }
        let expiry = now().addingTimeInterval(Self.goodIpTtlSeconds)
        cacheLock.lock()
        goodIpByHost[normalizedHost] = GoodIpEntry(ip: cleanIp, expiresAt: expiry)
        badIpsByHost[normalizedHost]?.removeValue(forKey: cleanIp)
        cacheLock.unlock()
    }

    /// Temporarily demotes a failed/poisoned IP for `host` for `badIpTtlSeconds` so Happy-Eyeballs
    /// prioritizes healthy peer IPs on follow-up requests.
    public func recordBadIp(_ ip: String, forHost host: String) {
        let cleanIp = Self.stripHostBrackets(ip.trimmingCharacters(in: .whitespacesAndNewlines))
        let normalizedHost = Self.normalizeDnsName(host)
        guard !cleanIp.isEmpty, !normalizedHost.isEmpty, Self.isIpLiteral(cleanIp) else { return }
        let expiry = now().addingTimeInterval(Self.badIpTtlSeconds)
        cacheLock.lock()
        if goodIpByHost[normalizedHost]?.ip == cleanIp {
            goodIpByHost.removeValue(forKey: normalizedHost)
        }
        var hostBad = badIpsByHost[normalizedHost] ?? [:]
        hostBad[cleanIp] = expiry
        badIpsByHost[normalizedHost] = hostBad
        cacheLock.unlock()
    }

    /// Reorders candidate IP literals for `host`: pinned good IP first, then non-blacklisted IPv4s,
    /// then non-blacklisted IPv6s, falling back to IPv4-first order of all candidates if every IP was demoted.
    public func prioritizeIpsForHost(_ ips: [String], host: String) -> [String] {
        let deduped = Self.dedupePreservingOrder(
            ips.map { Self.stripHostBrackets($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { Self.isIpLiteral($0) }
        )
        guard !deduped.isEmpty else { return [] }
        let normalizedHost = Self.normalizeDnsName(host)
        guard !normalizedHost.isEmpty else {
            return Self.orderIpsIpv4First(deduped)
        }

        let currentNow = now()
        cacheLock.lock()
        var pinnedGood: String?
        if let entry = goodIpByHost[normalizedHost] {
            if currentNow < entry.expiresAt {
                pinnedGood = entry.ip
            } else {
                goodIpByHost.removeValue(forKey: normalizedHost)
            }
        }
        var activeBad = Set<String>()
        if var hostBad = badIpsByHost[normalizedHost] {
            var pruned = false
            for (badIp, exp) in hostBad {
                if currentNow < exp {
                    activeBad.insert(badIp)
                } else {
                    hostBad.removeValue(forKey: badIp)
                    pruned = true
                }
            }
            if pruned {
                if hostBad.isEmpty {
                    badIpsByHost.removeValue(forKey: normalizedHost)
                } else {
                    badIpsByHost[normalizedHost] = hostBad
                }
            }
        }
        cacheLock.unlock()

        var healthy: [String] = []
        var demoted: [String] = []
        for ip in deduped {
            if activeBad.contains(ip) {
                demoted.append(ip)
            } else {
                healthy.append(ip)
            }
        }

        var ordered: [String] = []
        var seen = Set<String>()
        if let good = pinnedGood, !activeBad.contains(good), seen.insert(good).inserted {
            ordered.append(good)
        }
        for ip in Self.orderIpsIpv4First(healthy) where seen.insert(ip).inserted {
            ordered.append(ip)
        }
        if ordered.isEmpty {
            for ip in Self.orderIpsIpv4First(demoted) where seen.insert(ip).inserted {
                ordered.append(ip)
            }
        }
        return ordered
    }

    // MARK: - Resolution Entrypoint

    /// Resolves `host` to valid IP literals:
    /// 1. IP literal fast-path.
    /// 2. System DNS via `getaddrinfo` (2s timeout), rejecting bogon/poisoned IPs for public hosts.
    /// 3. Private/LAN leak guard (skips public DoH for single-label / `.local` / `.localhost` / `.lan` / `.invalid` / `.test` / `.example`).
    /// 4. FIFO cache (128 entries, TTL clamped 0...300s) + in-flight coalescing.
    /// 5. Parallel domestic DoH race (1.5s fast timeout) before falling back to secondary international DoH providers.
    public func resolve(host: String) async -> [String] {
        let cleanHost = Self.stripHostBrackets(host.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cleanHost.isEmpty else { return [] }

        if Self.isIpLiteral(cleanHost) {
            return [cleanHost]
        }

        let normalized = Self.normalizeDnsName(cleanHost)
        let isPrivate = Self.isPrivateOrLocalHost(normalized)

        return await coalesceInFlight(key: "sys|\(normalized)") { [self] in
            // 1. System DNS first (bounded timeout)
            if let systemIps = try? await self.runWithTimeout(seconds: self.lookupTimeoutSeconds, operation: { [systemLookup = self.systemLookup] in
                try await systemLookup(cleanHost)
            }) {
                if isPrivate {
                    let valid = Self.dedupePreservingOrder(systemIps.filter { Self.isIpLiteral($0) })
                    if !valid.isEmpty { return valid }
                } else {
                    let valid = Self.dedupePreservingOrder(systemIps.filter {
                        Self.isIpLiteral($0) && !Self.isPoisonedIp($0, forHost: normalized)
                    })
                    if !valid.isEmpty { return valid }
                }
            }

            // 2. Private/LAN names must never leak to public DoH resolvers.
            if isPrivate {
                return []
            }

            // 3. Public DoH resolution (with FIFO cache & in-flight coalescing)
            return await self.resolveViaDohOnly(host: normalized)
        }
    }

    /// Queries public DoH providers directly (bypassing system DNS), respecting the
    /// private/LAN leak guard, FIFO cache, in-flight coalescing, and domestic-first parallel racing.
    public func resolveViaDohOnly(host: String) async -> [String] {
        let cleanHost = Self.stripHostBrackets(host.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cleanHost.isEmpty else { return [] }
        if Self.isIpLiteral(cleanHost) {
            return [cleanHost]
        }
        let normalized = Self.normalizeDnsName(cleanHost)
        if Self.isPrivateOrLocalHost(normalized) {
            return []
        }

        if let cached = readCache(for: normalized) {
            return cached
        }

        return await coalesceInFlight(key: "doh|\(normalized)") { [self] in
            await self.performResolveViaDohOnly(normalized: normalized)
        }
    }

    private enum DohRaceEvent: Sendable {
        case outcome(providerIndex: Int, bootstrapIp: String, isPlaintext: Bool, result: DohQueryOutcome?)
        case mergeWindowExpired
        case deadlineExpired
    }

    private enum RecordQueryEvent: Sendable {
        case answer(isIPv4: Bool, payload: Data?)
        case aaaaGraceExpired
    }

    private struct DirectIpFetchOutcome: @unchecked Sendable {
        let ip: String
        let data: Data
        let response: HTTPURLResponse
    }

    private static func isPlaintextHttpDnsProvider(_ provider: DohProvider) -> Bool {
        let lower = provider.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http://")
    }

    internal static func usesDnsWireFormat(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        let path = url.path.lowercased()
        return path == "/dns-query" || path.hasSuffix("/dns-query")
    }

    internal static func orderIpsIpv4First(_ ips: [String]) -> [String] {
        var v4: [String] = []
        var v6: [String] = []
        var seen = Set<String>()
        for raw in ips {
            let ip = stripHostBrackets(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !ip.isEmpty, seen.insert(ip).inserted else { continue }
            if isIPv4Literal(ip) {
                v4.append(ip)
            } else if isIPv6Literal(ip) {
                v6.append(ip)
            }
        }
        return v4 + v6
    }

    /// Merges valid outcomes across multiple DoH providers:
    /// 1. Prefers encrypted HTTPS DoH answers ahead of cleartext HTTP-DNS answers.
    /// 2. Promotes IPs agreed upon by >= 2 distinct bootstrap resolvers (consensus).
    /// 3. Round-robin interleaves unique IPs across providers (IPv4-first) so a single poisoned/flaky
    ///    resolver can never occupy all Happy-Eyeballs slots.
    internal static func mergeMultiProviderOutcomes(
        _ entries: [(providerIndex: Int, bootstrapIp: String, isPlaintext: Bool, outcome: DohQueryOutcome)]
    ) -> DohQueryOutcome? {
        guard !entries.isEmpty else { return nil }
        let sorted = entries.sorted { lhs, rhs in
            if lhs.isPlaintext != rhs.isPlaintext {
                return !lhs.isPlaintext && rhs.isPlaintext
            }
            return lhs.providerIndex < rhs.providerIndex
        }

        // Collapse multiple endpoints sharing the same bootstrap resolver IP into one ordered bucket per resolver.
        var resolverOrder: [String] = []
        var ipsByResolver: [String: [String]] = [:]
        var resolverPlaintext: [String: Bool] = [:]
        var minTtl = maxTtlSeconds
        var sawRecord = false

        for entry in sorted {
            let key = entry.bootstrapIp.isEmpty ? "idx:\(entry.providerIndex)" : "\(entry.isPlaintext ? "plain:" : "tls:")\(entry.bootstrapIp)"
            if ipsByResolver[key] == nil {
                resolverOrder.append(key)
                ipsByResolver[key] = []
                resolverPlaintext[key] = entry.isPlaintext
            }
            var bucket = ipsByResolver[key] ?? []
            var bucketSeen = Set(bucket)
            for ip in orderIpsIpv4First(entry.outcome.ips) where bucketSeen.insert(ip).inserted {
                bucket.append(ip)
            }
            ipsByResolver[key] = bucket
            if entry.outcome.sawRecord {
                sawRecord = true
                if entry.outcome.minTtl < minTtl {
                    minTtl = entry.outcome.minTtl
                }
            }
        }

        var supportCount: [String: Int] = [:]
        for key in resolverOrder {
            guard resolverPlaintext[key] == false else { continue }
            for ip in Set(ipsByResolver[key] ?? []) {
                supportCount[ip, default: 0] += 1
            }
        }

        // Interleave encrypted buckets first, then plaintext buckets
        let encryptedKeys = resolverOrder.filter { resolverPlaintext[$0] == false }
        let plaintextKeys = resolverOrder.filter { resolverPlaintext[$0] == true }

        func interleave(keys: [String]) -> [String] {
            var out: [String] = []
            var seen = Set<String>()
            let lists = keys.map { ipsByResolver[$0] ?? [] }
            let maxLen = lists.map(\.count).max() ?? 0
            for idx in 0..<maxLen {
                for list in lists where idx < list.count {
                    let ip = list[idx]
                    if seen.insert(ip).inserted {
                        out.append(ip)
                    }
                }
            }
            return out
        }

        let interleavedEncrypted = interleave(keys: encryptedKeys)
        let interleavedPlaintext = interleave(keys: plaintextKeys)
        let combined = dedupePreservingOrder(interleavedEncrypted + interleavedPlaintext)

        let consensus = combined.filter { (supportCount[$0] ?? 0) >= 2 }
        let nonConsensus = combined.filter { (supportCount[$0] ?? 0) < 2 }
        let finalOrdered = orderIpsIpv4First(consensus) + orderIpsIpv4First(nonConsensus)
        let dedupedFinal = dedupePreservingOrder(finalOrdered)
        guard !dedupedFinal.isEmpty else { return nil }
        return DohQueryOutcome(ips: dedupedFinal, minTtl: minTtl, sawRecord: sawRecord)
    }

    private func performResolveViaDohOnly(normalized: String) async -> [String] {
        if let cached = readCache(for: normalized) {
            return cached
        }

        let indexedProviders = Array(providers.enumerated())
        let encryptedDomestic = indexedProviders.filter { $0.element.isDomestic && !Self.isPlaintextHttpDnsProvider($0.element) }
        let plaintextDomestic = indexedProviders.filter { $0.element.isDomestic && Self.isPlaintextHttpDnsProvider($0.element) }
        let secondaryTier = indexedProviders.filter { !$0.element.isDomestic }
        let totalProviders = indexedProviders.count
        guard totalProviders > 0 else { return [] }

        let totalTimeout = min(max(queryTimeoutSeconds, 0.2), Self.dohOnlyTotalCapSeconds)
        let totalTimeoutNs = UInt64(totalTimeout * 1_000_000_000)
        let staggerSec: TimeInterval = !encryptedDomestic.isEmpty
            ? min(0.35, totalTimeout * 0.4)
            : 0.0
        let staggerNs = UInt64(staggerSec * 1_000_000_000)
        let secondaryStaggerSec: TimeInterval = (!encryptedDomestic.isEmpty || !plaintextDomestic.isEmpty)
            ? min(0.35, totalTimeout * 0.4)
            : 0.0
        let secondaryStaggerNs = UInt64(secondaryStaggerSec * 1_000_000_000)
        let startTime = CFAbsoluteTimeGetCurrent()

        let outcome: DohQueryOutcome? = await withTaskGroup(of: DohRaceEvent.self) { group in
            for (idx, provider) in encryptedDomestic {
                group.addTask { [self] in
                    let res = await self.querySingleProvider(
                        provider,
                        normalized: normalized,
                        timeoutSeconds: totalTimeout
                    )
                    return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: false, result: res)
                }
            }

            for (idx, provider) in plaintextDomestic {
                group.addTask { [self] in
                    if staggerNs > 0 {
                        do {
                            try await Task.sleep(nanoseconds: staggerNs)
                        } catch {
                            return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: true, result: nil)
                        }
                        if Task.isCancelled {
                            return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: true, result: nil)
                        }
                    }
                    let remaining = max(0.1, totalTimeout - staggerSec)
                    let res = await self.querySingleProvider(
                        provider,
                        normalized: normalized,
                        timeoutSeconds: remaining
                    )
                    return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: true, result: res)
                }
            }

            for (idx, provider) in secondaryTier {
                let isPlain = Self.isPlaintextHttpDnsProvider(provider)
                group.addTask { [self] in
                    if secondaryStaggerNs > 0 {
                        do {
                            try await Task.sleep(nanoseconds: secondaryStaggerNs)
                        } catch {
                            return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: isPlain, result: nil)
                        }
                        if Task.isCancelled {
                            return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: isPlain, result: nil)
                        }
                    }
                    let remaining = max(0.1, totalTimeout - secondaryStaggerSec)
                    let res = await self.querySingleProvider(
                        provider,
                        normalized: normalized,
                        timeoutSeconds: remaining
                    )
                    return .outcome(providerIndex: idx, bootstrapIp: provider.bootstrapIp, isPlaintext: isPlain, result: res)
                }
            }

            group.addTask {
                try? await Task.sleep(nanoseconds: totalTimeoutNs)
                return .deadlineExpired
            }

            var completedProviders = 0
            var collected: [(providerIndex: Int, bootstrapIp: String, isPlaintext: Bool, outcome: DohQueryOutcome)] = []
            var distinctEncryptedBootstraps = Set<String>()
            var mergeTimerStarted = false

            while let event = await group.next() {
                switch event {
                case .deadlineExpired, .mergeWindowExpired:
                    group.cancelAll()
                    return Self.mergeMultiProviderOutcomes(collected)

                case .outcome(let providerIndex, let bootstrapIp, let isPlaintext, let candidate):
                    completedProviders += 1
                    if let valid = candidate, !valid.ips.isEmpty {
                        collected.append((providerIndex, bootstrapIp, isPlaintext, valid))
                        if !isPlaintext {
                            let tag = bootstrapIp.isEmpty ? "idx:\(providerIndex)" : bootstrapIp
                            distinctEncryptedBootstraps.insert(tag)
                        }
                        // Return immediately once single-provider finishes, all providers finish,
                        // or >= 2 distinct encrypted resolvers have answered.
                        if totalProviders <= 1
                            || completedProviders >= totalProviders
                            || distinctEncryptedBootstraps.count >= 2
                        {
                            group.cancelAll()
                            return Self.mergeMultiProviderOutcomes(collected)
                        }
                        if !mergeTimerStarted {
                            mergeTimerStarted = true
                            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
                            let remaining = max(0.02, totalTimeout - elapsed)
                            let mergeWait = min(Self.multiProviderMergeWindowSeconds, remaining)
                            let mergeNs = UInt64(mergeWait * 1_000_000_000)
                            group.addTask {
                                try? await Task.sleep(nanoseconds: mergeNs)
                                return .mergeWindowExpired
                            }
                        }
                    } else if completedProviders >= totalProviders {
                        group.cancelAll()
                        return Self.mergeMultiProviderOutcomes(collected)
                    }
                }
            }
            return Self.mergeMultiProviderOutcomes(collected)
        }

        if let outcome = outcome, !outcome.ips.isEmpty {
            if outcome.sawRecord && outcome.minTtl > 0 {
                writeCache(for: normalized, ips: outcome.ips, ttlSeconds: outcome.minTtl)
            }
            return prioritizeIpsForHost(outcome.ips, host: normalized)
        }

        return []
    }

    private func querySingleProvider(
        _ provider: DohProvider,
        normalized: String,
        timeoutSeconds: TimeInterval
    ) async -> DohQueryOutcome? {
        if Task.isCancelled { return nil }
        guard let baseEndpoint = URL(string: provider.endpoint) else { return nil }

        // Tencent DNSPod public HTTP-DNS (`119.29.29.29/d?dn=<host>&ttl=1`) plaintext fallback
        if baseEndpoint.path == "/d" {
            guard let dnspodUrl = Self.buildDnspodHttpDnsQueryUrl(base: baseEndpoint, name: normalized),
                  let raw = try? await self.executeDohQuery(
                      url: dnspodUrl,
                      bootstrapIp: provider.bootstrapIp,
                      timeoutSeconds: timeoutSeconds,
                      acceptHeader: "text/plain, */*;q=0.5"
                  ),
                  !Task.isCancelled
            else {
                return nil
            }
            let parsed = Self.parseDnspodHttpDnsResponse(raw, queriedName: normalized)
            guard !parsed.isEmpty else { return nil }
            var resolvedIps: [String] = []
            var seen = Set<String>()
            var minTtl = Self.maxTtlSeconds
            for item in parsed {
                if seen.insert(item.ip).inserted {
                    resolvedIps.append(item.ip)
                }
                let clamped = min(max(0, item.ttl), Self.maxTtlSeconds)
                if clamped < minTtl {
                    minTtl = clamped
                }
            }
            guard !resolvedIps.isEmpty else { return nil }
            return DohQueryOutcome(ips: Self.orderIpsIpv4First(resolvedIps), minTtl: minTtl, sawRecord: true)
        }

        // Use RFC 8484 binary DNS wire format on real `/dns-query` HTTPS endpoints (e.g. AliDNS 223.5.5.5
        // and DNSPod 1.12.12.12), while preserving JSON `?name=&type=` when an injected `dohQuery` test stub is used.
        let useWire = (dohQuery == nil) && Self.usesDnsWireFormat(url: baseEndpoint)
        let queryA: URL?
        let queryAAAA: URL?
        let acceptHeader: String
        if useWire {
            queryA = Self.buildDohWireQueryUrl(base: baseEndpoint, name: normalized, qtype: 1)
            queryAAAA = Self.buildDohWireQueryUrl(base: baseEndpoint, name: normalized, qtype: 28)
            acceptHeader = "application/dns-message, application/dns-json;q=0.8"
        } else {
            queryA = Self.buildDohQueryUrl(base: baseEndpoint, name: normalized, recordType: "A")
            queryAAAA = Self.buildDohQueryUrl(base: baseEndpoint, name: normalized, recordType: "AAAA")
            acceptHeader = "application/dns-json, application/json"
        }

        // Race A and AAAA concurrently without allowing a slow/stalled AAAA query to block a fast A answer.
        let (v4Payload, v6Payload): (Data?, Data?) = await withTaskGroup(of: RecordQueryEvent.self) { group in
            group.addTask { [self] in
                guard let url = queryA else { return .answer(isIPv4: true, payload: nil) }
                let raw = try? await self.executeDohQuery(
                    url: url,
                    bootstrapIp: provider.bootstrapIp,
                    timeoutSeconds: timeoutSeconds,
                    acceptHeader: acceptHeader
                )
                return .answer(isIPv4: true, payload: raw)
            }
            group.addTask { [self] in
                guard let url = queryAAAA else { return .answer(isIPv4: false, payload: nil) }
                let raw = try? await self.executeDohQuery(
                    url: url,
                    bootstrapIp: provider.bootstrapIp,
                    timeoutSeconds: timeoutSeconds,
                    acceptHeader: acceptHeader
                )
                return .answer(isIPv4: false, payload: raw)
            }

            var dataA: Data?
            var dataAAAA: Data?
            var finishedA = false
            var finishedAAAA = false
            var graceScheduled = false

            while let ev = await group.next() {
                switch ev {
                case .aaaaGraceExpired:
                    group.cancelAll()
                    return (dataA, dataAAAA)
                case .answer(let isIPv4, let payload):
                    if isIPv4 {
                        finishedA = true
                        dataA = payload
                        if let validA = payload, !validA.isEmpty, !finishedAAAA, !graceScheduled {
                            graceScheduled = true
                            let graceNs = UInt64(min(0.12, max(0.02, timeoutSeconds * 0.2)) * 1_000_000_000)
                            group.addTask {
                                try? await Task.sleep(nanoseconds: graceNs)
                                return .aaaaGraceExpired
                            }
                        }
                    } else {
                        finishedAAAA = true
                        dataAAAA = payload
                    }
                    if finishedA && finishedAAAA {
                        group.cancelAll()
                        return (dataA, dataAAAA)
                    }
                }
            }
            return (dataA, dataAAAA)
        }

        let payloads = [v4Payload, v6Payload].compactMap { $0 }
        if Task.isCancelled || payloads.isEmpty { return nil }

        var resolvedIps: [String] = []
        var seen = Set<String>()
        var minTtl = Self.maxTtlSeconds
        var sawRecord = false

        for payload in payloads {
            let parsed = Self.parseDohAutoResponse(payload, queriedName: normalized)
            for item in parsed {
                sawRecord = true
                if seen.insert(item.ip).inserted {
                    resolvedIps.append(item.ip)
                }
                let clamped = min(max(0, item.ttl), Self.maxTtlSeconds)
                if clamped < minTtl {
                    minTtl = clamped
                }
            }
        }

        let orderedIps = Self.orderIpsIpv4First(resolvedIps)
        guard !orderedIps.isEmpty else { return nil }
        return DohQueryOutcome(ips: orderedIps, minTtl: minTtl, sawRecord: sawRecord)
    }

    private func coalesceInFlight(
        key: String,
        operation: @escaping @Sendable () async -> [String]
    ) async -> [String] {
        let task: Task<[String], Never>
        inFlightLock.lock()
        if let existing = inFlightLookups[key] {
            task = existing.task
            inFlightLock.unlock()
        } else {
            let token = UUID()
            let newTask = Task<[String], Never> { [weak self] in
                let result = await operation()
                self?.removeInFlight(key: key, token: token)
                return result
            }
            inFlightLookups[key] = (token: token, task: newTask)
            task = newTask
            inFlightLock.unlock()
        }

        let resolved = await task.value
        return Task.isCancelled ? [] : resolved
    }

    private func removeInFlight(key: String, token: UUID) {
        inFlightLock.lock()
        if let existing = inFlightLookups[key], existing.token == token {
            inFlightLookups.removeValue(forKey: key)
        }
        inFlightLock.unlock()
    }

    // MARK: - Direct IP HTTP/1.1 Fetch Over NWConnection (TLS SNI + Host Header)

    /// Executes an HTTP/1.1 request by connecting directly to resolved `ips` using `Network.framework`
    /// with Happy-Eyeballs staggered concurrent racing (up to 3 prioritized IPs, 200ms stagger, 3.5s per-IP cap),
    /// preserving original TLS SNI (`sec_protocol_options_set_tls_server_name`) and HTTP `Host:` header,
    /// and updating per-host good/bad IP reputation on success or transport failure.
    /// Supports chunked transfer decoding, content-length framing, and gzip/deflate decompression.
    public func fetchOverResolvedIp(
        request: URLRequest,
        ips: [String],
        timeoutSeconds: TimeInterval = 12
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let rawHost = url.host,
              !rawHost.isEmpty
        else {
            throw MarcoError.invalidFormat("无效的 DoH 回退请求地址")
        }

        let host = Self.stripHostBrackets(rawHost)
        let isHttps = scheme == "https"
        let portNumber = UInt16(clamping: url.port ?? (isHttps ? 443 : 80))
        guard let nwPort = NWEndpoint.Port(rawValue: portNumber) else {
            throw MarcoError.invalidFormat("无效的目标端口")
        }

        let prioritized = prioritizeIpsForHost(ips, host: host)
        let candidates = Array(prioritized.prefix(Self.happyEyeballsMaxIps))
        guard !candidates.isEmpty else {
            throw MarcoError.networkFailure("DoH 未解析出可用的目标 IP 地址")
        }

        if let customDirectFetch = directIpFetch {
            return try await customDirectFetch(request, candidates, timeoutSeconds)
        }

        let wireRequest = Self.buildHttp11RequestData(request: request, url: url, host: host, isHttps: isHttps, port: Int(portNumber))
        let isHead = (request.httpMethod ?? "GET").uppercased() == "HEAD"
        let perAttemptTimeout = min(max(0.5, timeoutSeconds), Self.happyEyeballsPerIpCapSeconds)

        if candidates.count == 1 {
            let ip = candidates[0]
            do {
                let rawResponse = try await sendOverSingleIp(
                    ip: ip,
                    port: nwPort,
                    useTls: isHttps,
                    sniHost: isHttps ? host : nil,
                    wireRequest: wireRequest,
                    maxBytes: Self.maxHttpResponseBytes,
                    timeoutSeconds: perAttemptTimeout,
                    isHead: isHead
                )
                let parsed = try Self.parseHttp11Response(rawResponse, requestUrl: url, isHead: isHead)
                recordGoodIp(ip, forHost: host)
                return parsed
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                recordBadIp(ip, forHost: host)
                throw error
            }
        }

        return try await withThrowingTaskGroup(of: DirectIpFetchOutcome.self) { group in
            for (idx, ip) in candidates.enumerated() {
                let staggerNs = UInt64(idx) * Self.happyEyeballsStaggerMs * 1_000_000
                group.addTask { [self] in
                    if staggerNs > 0 {
                        try await Task.sleep(nanoseconds: staggerNs)
                    }
                    try Task.checkCancellation()
                    do {
                        let rawResponse = try await self.sendOverSingleIp(
                            ip: ip,
                            port: nwPort,
                            useTls: isHttps,
                            sniHost: isHttps ? host : nil,
                            wireRequest: wireRequest,
                            maxBytes: Self.maxHttpResponseBytes,
                            timeoutSeconds: perAttemptTimeout,
                            isHead: isHead
                        )
                        let (data, http) = try Self.parseHttp11Response(rawResponse, requestUrl: url, isHead: isHead)
                        return DirectIpFetchOutcome(ip: ip, data: data, response: http)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        self.recordBadIp(ip, forHost: host)
                        throw error
                    }
                }
            }

            var lastError: Error = MarcoError.networkFailure("DoH 直连目标服务器失败")
            while true {
                do {
                    guard let outcome = try await group.next() else {
                        break
                    }
                    group.cancelAll()
                    recordGoodIp(outcome.ip, forHost: host)
                    return (outcome.data, outcome.response)
                } catch is CancellationError {
                    if Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    lastError = CancellationError()
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
    }

    // MARK: - Classification & Validation Helpers

    public static func stripHostBrackets(_ host: String) -> String {
        if host.hasPrefix("[") && host.hasSuffix("]") && host.count >= 2 {
            return String(host.dropFirst().dropLast())
        }
        return host
    }

    public static func normalizeDnsName(_ host: String) -> String {
        var name = stripHostBrackets(host).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while name.hasSuffix(".") {
            name.removeLast()
        }
        return name
    }

    public static func isPrivateOrLocalHost(_ host: String) -> Bool {
        let name = normalizeDnsName(host)
        if name.isEmpty || !name.contains(".") {
            return true
        }
        let blockedSuffixes = [".local", ".localhost", ".lan", ".invalid", ".test", ".example"]
        return blockedSuffixes.contains { name.hasSuffix($0) }
    }

    public static func isIpLiteral(_ text: String) -> Bool {
        isIPv4Literal(text) || isIPv6Literal(text)
    }

    public static func isIPv4Literal(_ text: String) -> Bool {
        var addr = in_addr()
        return text.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    public static func isIPv6Literal(_ text: String) -> Bool {
        let stripped = stripHostBrackets(text)
        var addr = in6_addr()
        return stripped.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }

    /// Returns `true` if `ip` is an RFC 2544 `198.18.0.0/15` Fake-IP address
    /// (commonly allocated by Clash / Shadowrocket / Surge TUN engines) or its IPv4-mapped IPv6 form.
    public static func isFakeIp(_ ip: String) -> Bool {
        let clean = stripHostBrackets(ip.trimmingCharacters(in: .whitespacesAndNewlines))
        var v4 = in_addr()
        if clean.withCString({ inet_pton(AF_INET, $0, &v4) == 1 }) {
            let hostOrder = UInt32(bigEndian: v4.s_addr)
            let b0 = UInt8((hostOrder >> 24) & 0xFF)
            let b1 = UInt8((hostOrder >> 16) & 0xFF)
            return b0 == 198 && (b1 == 18 || b1 == 19)
        }
        var v6 = in6_addr()
        if clean.withCString({ inet_pton(AF_INET6, $0, &v6) == 1 }) {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            if bytes.count == 16,
               bytes[0..<10].allSatisfy({ $0 == 0 }),
               bytes[10] == 0xFF, bytes[11] == 0xFF
            {
                return bytes[12] == 198 && (bytes[13] == 18 || bytes[13] == 19)
            }
        }
        return false
    }

    internal static func buildDnspodHttpDnsQueryUrl(base: URL, name: String) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "dn", value: name))
        items.append(URLQueryItem(name: "ttl", value: "1"))
        comps.queryItems = items
        return comps.url
    }

    /// Parses Tencent DNSPod public HTTP-DNS (`119.29.29.29/d?dn=<host>&ttl=1`) plaintext answers
    /// such as `1.2.3.4;5.6.7.8,600`, strictly rejecting bogon / Fake-IP / poisoned results.
    internal static func parseDnspodHttpDnsResponse(
        _ data: Data,
        queriedName: String
    ) -> [(ip: String, ttl: TimeInterval)] {
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }
        let ttlSplit = raw.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        let ipListPart = String(ttlSplit[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        let ttlSeconds: TimeInterval
        if ttlSplit.count > 1,
           let parsedTtl = TimeInterval(String(ttlSplit[1]).trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedTtl >= 0
        {
            ttlSeconds = parsedTtl
        } else {
            ttlSeconds = 60
        }
        let normalizedQuery = normalizeDnsName(queriedName)
        var out: [(ip: String, ttl: TimeInterval)] = []
        var seen = Set<String>()
        for rawIp in ipListPart.split(separator: ";") {
            let ip = String(rawIp).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ip.isEmpty,
                  isIpLiteral(ip),
                  !isPoisonedIp(ip, forHost: normalizedQuery),
                  seen.insert(ip).inserted
            else {
                continue
            }
            out.append((ip: ip, ttl: ttlSeconds))
        }
        return out
    }

    /// Rejects bogon, private/RFC1918, link-local, CGNAT, multicast, reserved, and known GFW
    /// DNS-poisoning blackhole IP answers (plus IPv4-mapped IPv6 equivalents).
    public static func isBogonOrPoisonedIp(_ ip: String) -> Bool {
        isPoisonedIp(ip, forHost: "")
    }

    /// Evaluates whether `ip` is bogon, non-globally-routable, a known DNS-poisoning blackhole,
    /// or a Meta/Twitter/Dropbox sinkhole IP returned for an unrelated `host`.
    public static func isPoisonedIp(_ ip: String, forHost host: String = "") -> Bool {
        let clean = stripHostBrackets(ip.trimmingCharacters(in: .whitespacesAndNewlines))
        let normalizedHost = normalizeDnsName(host)

        var v4 = in_addr()
        if clean.withCString({ inet_pton(AF_INET, $0, &v4) == 1 }) {
            let hostOrder = UInt32(bigEndian: v4.s_addr)
            let b0 = UInt8((hostOrder >> 24) & 0xFF)
            let b1 = UInt8((hostOrder >> 16) & 0xFF)
            let b2 = UInt8((hostOrder >> 8) & 0xFF)
            let b3 = UInt8(hostOrder & 0xFF)
            return isPoisonedIPv4(b0: b0, b1: b1, b2: b2, b3: b3, normalizedHost: normalizedHost)
        }

        var v6 = in6_addr()
        if clean.withCString({ inet_pton(AF_INET6, $0, &v6) == 1 }) {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            guard bytes.count == 16 else { return true }
            let allZero = bytes.allSatisfy { $0 == 0 }
            if allZero { return true } // ::
            let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            if isLoopback { return true } // ::1
            if (bytes[0] & 0xFE) == 0xFC { return true } // fc00::/7 (ULA)
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true } // fe80::/10 (link-local)
            if bytes[0] == 0xFF { return true } // ff00::/8 (multicast)
            // IPv4-mapped IPv6 (::ffff:a.b.c.d)
            let isV4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            if isV4Mapped {
                return isPoisonedIPv4(
                    b0: bytes[12],
                    b1: bytes[13],
                    b2: bytes[14],
                    b3: bytes[15],
                    normalizedHost: normalizedHost
                )
            }
            return false
        }
        return true
    }

    private static let knownGfwSinkholeIPv4s: Set<UInt32> = [
        packIPv4(4, 36, 66, 178),
        packIPv4(8, 7, 198, 45),
        packIPv4(37, 61, 54, 158),
        packIPv4(46, 82, 174, 68),
        packIPv4(59, 24, 3, 173),
        packIPv4(64, 33, 88, 161),
        packIPv4(64, 33, 99, 47),
        packIPv4(64, 66, 163, 251),
        packIPv4(65, 104, 202, 252),
        packIPv4(65, 160, 219, 113),
        packIPv4(66, 45, 252, 237),
        packIPv4(72, 14, 205, 99),
        packIPv4(72, 14, 205, 104),
        packIPv4(74, 86, 151, 162),
        packIPv4(78, 16, 49, 15),
        packIPv4(93, 46, 8, 89),
        packIPv4(128, 121, 126, 139),
        packIPv4(159, 106, 121, 75),
        packIPv4(169, 132, 13, 103),
        packIPv4(192, 67, 198, 6),
        packIPv4(202, 106, 1, 2),
        packIPv4(202, 160, 128, 195),
        packIPv4(202, 181, 7, 85),
        packIPv4(203, 98, 7, 65),
        packIPv4(203, 161, 230, 171),
        packIPv4(207, 12, 88, 98),
        packIPv4(208, 56, 31, 43),
        packIPv4(209, 36, 73, 33),
        packIPv4(209, 145, 54, 50),
        packIPv4(209, 220, 30, 174),
        packIPv4(211, 94, 66, 147),
        packIPv4(213, 169, 251, 35),
        packIPv4(216, 221, 188, 182),
        packIPv4(216, 234, 179, 13),
        packIPv4(243, 185, 187, 39),
    ]

    private static let metaTrustedSuffixes: [String] = [
        "facebook.com", "fbcdn.net", "instagram.com", "cdninstagram.com",
        "whatsapp.com", "whatsapp.net", "meta.com", "threads.net",
    ]
    private static let twitterTrustedSuffixes: [String] = [
        "twitter.com", "twimg.com", "t.co", "x.com",
    ]
    private static let dropboxTrustedSuffixes: [String] = [
        "dropbox.com", "dropboxapi.com", "dropboxusercontent.com",
    ]

    private static func packIPv4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> UInt32 {
        (UInt32(a) << 24) | (UInt32(b) << 16) | (UInt32(c) << 8) | UInt32(d)
    }

    private static func hostMatchesAnySuffix(_ normalizedHost: String, suffixes: [String]) -> Bool {
        guard !normalizedHost.isEmpty else { return false }
        for suffix in suffixes {
            if normalizedHost == suffix || normalizedHost.hasSuffix(".\(suffix)") {
                return true
            }
        }
        return false
    }

    private static func isPoisonedIPv4(
        b0: UInt8,
        b1: UInt8,
        b2: UInt8,
        b3: UInt8,
        normalizedHost: String
    ) -> Bool {
        // Non-globally-routable / bogon / private / link-local / CGNAT / multicast / reserved
        if b0 == 0 { return true } // 0.0.0.0/8
        if b0 == 10 { return true } // 10.0.0.0/8 (RFC1918 class A)
        if b0 == 100 && (b1 & 0xC0) == 64 { return true } // 100.64.0.0/10 (CGNAT)
        if b0 == 127 { return true } // 127.0.0.0/8 (loopback)
        if b0 == 169 && b1 == 254 { return true } // 169.254.0.0/16 (link-local)
        if b0 == 172 && (b1 & 0xF0) == 16 { return true } // 172.16.0.0/12 (RFC1918 class B)
        if b0 == 192 && b1 == 168 { return true } // RFC1918 class C /16 private block
        if b0 == 198 && (b1 == 18 || b1 == 19) { return true } // 198.18.0.0/15 (benchmarking)
        if b0 >= 224 { return true } // 224.0.0.0/4 (multicast) & 240.0.0.0/4 (reserved)

        // Known GFW DNS poisoning single blackhole IPv4 addresses
        let packed = packIPv4(b0, b1, b2, b3)
        if knownGfwSinkholeIPv4s.contains(packed) {
            return true
        }

        // Meta sinkhole subnets (31.13.64.0/18, 66.220.144.0/20, 69.63.176.0/20, 69.171.224.0/19, 157.240.0.0/16, 185.60.216.0/22)
        let isMetaRange = (b0 == 31 && b1 == 13 && (b2 & 0xC0) == 64)
            || (b0 == 66 && b1 == 220 && (b2 & 0xF0) == 144)
            || (b0 == 69 && b1 == 63 && (b2 & 0xF0) == 176)
            || (b0 == 69 && b1 == 171 && (b2 & 0xE0) == 224)
            || (b0 == 157 && b1 == 240)
            || (b0 == 185 && b1 == 60 && (b2 & 0xFC) == 216)
        if isMetaRange && !hostMatchesAnySuffix(normalizedHost, suffixes: metaTrustedSuffixes) {
            return true
        }

        // Twitter/X sinkhole subnets (199.59.148.0/22, 199.16.156.0/22, 104.244.42.0/24)
        let isTwitterRange = (b0 == 199 && b1 == 59 && (b2 & 0xFC) == 148)
            || (b0 == 199 && b1 == 16 && (b2 & 0xFC) == 156)
            || (b0 == 104 && b1 == 244 && b2 == 42)
        if isTwitterRange && !hostMatchesAnySuffix(normalizedHost, suffixes: twitterTrustedSuffixes) {
            return true
        }

        // Dropbox / common sinkhole subnets (108.160.160.0/20, 162.125.0.0/16)
        let isDropboxRange = (b0 == 108 && b1 == 160 && (b2 & 0xF0) == 160)
            || (b0 == 162 && b1 == 125)
        if isDropboxRange && !hostMatchesAnySuffix(normalizedHost, suffixes: dropboxTrustedSuffixes) {
            return true
        }

        return false
    }

    // MARK: - DoH JSON & RFC 8484 Wire Format Parsing

    internal static func base64UrlNoPad(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    internal static func buildDnsWireQuery(name: String, qtype: UInt16) -> Data? {
        let normalized = normalizeDnsName(name)
        guard !normalized.isEmpty else { return nil }
        var out = Data(capacity: 64)
        // RFC 8484 §4.1 header: ID=0, RD=1 (0x0100), QDCOUNT=1, AN/NS/AR=0
        out.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        for rawLabel in normalized.split(separator: ".", omittingEmptySubsequences: false) {
            let labelBytes = Array(String(rawLabel).utf8)
            guard !labelBytes.isEmpty, labelBytes.count <= 63 else { return nil }
            out.append(UInt8(labelBytes.count))
            out.append(contentsOf: labelBytes)
        }
        out.append(0x00)
        out.append(UInt8((qtype >> 8) & 0xFF))
        out.append(UInt8(qtype & 0xFF))
        out.append(0x00)
        out.append(0x01) // QCLASS = IN
        return out
    }

    internal static func buildDohWireQueryUrl(base: URL, name: String, qtype: UInt16) -> URL? {
        guard let wire = buildDnsWireQuery(name: name, qtype: qtype),
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else {
            return nil
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "dns", value: base64UrlNoPad(wire)))
        comps.queryItems = items
        return comps.url
    }

    private static func readDnsWireName(in bytes: [UInt8], offset: Int) -> (name: String, nextOffset: Int)? {
        guard offset >= 0, offset < bytes.count else { return nil }
        var cursor = offset
        var returnOffset = offset
        var jumped = false
        var hops = 0
        var labels: [String] = []

        while cursor < bytes.count {
            let length = bytes[cursor]
            if length == 0 {
                if !jumped {
                    returnOffset = cursor + 1
                }
                return (labels.joined(separator: "."), returnOffset)
            }
            if (length & 0xC0) == 0xC0 {
                guard cursor + 1 < bytes.count, hops < 16 else { return nil }
                let ptr = (Int(length & 0x3F) << 8) | Int(bytes[cursor + 1])
                guard ptr < bytes.count else { return nil }
                if !jumped {
                    returnOffset = cursor + 2
                    jumped = true
                }
                cursor = ptr
                hops += 1
                continue
            }
            guard (length & 0xC0) == 0 else { return nil }
            let labelLen = Int(length)
            let start = cursor + 1
            let end = start + labelLen
            guard end <= bytes.count else { return nil }
            let label = String(decoding: bytes[start..<end], as: UTF8.self)
            labels.append(label)
            cursor = end
            if !jumped {
                returnOffset = cursor
            }
        }
        return nil
    }

    /// Parses an RFC 1035 / RFC 8484 binary DNS wire response, following CNAME chains up to 8 hops
    /// and strictly rejecting bogon / Fake-IP / GFW-poisoned answers.
    internal static func parseDnsWireResponse(
        _ data: Data,
        queriedName: String
    ) -> [(ip: String, ttl: TimeInterval)] {
        let bytes = Array(data)
        guard bytes.count >= 12 else { return [] }
        let flags = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
        let rcode = flags & 0x000F
        let truncated = (flags & 0x0200) != 0
        guard rcode == 0, !truncated else { return [] }

        let qdCount = Int((UInt16(bytes[4]) << 8) | UInt16(bytes[5]))
        let anCount = Int((UInt16(bytes[6]) << 8) | UInt16(bytes[7]))
        guard anCount > 0, anCount <= 128 else { return [] }

        var cursor = 12
        for _ in 0..<qdCount {
            guard let (_, nextPos) = readDnsWireName(in: bytes, offset: cursor),
                  nextPos + 4 <= bytes.count
            else {
                return []
            }
            cursor = nextPos + 4
        }

        struct RawWireRecord {
            let owner: String
            let type: UInt16
            let ttl: TimeInterval
            let cnameTarget: String?
            let ip: String?
        }

        var records: [RawWireRecord] = []
        records.reserveCapacity(anCount)

        for _ in 0..<anCount {
            guard let (rawOwner, afterName) = readDnsWireName(in: bytes, offset: cursor),
                  afterName + 10 <= bytes.count
            else {
                break
            }
            let rrType = (UInt16(bytes[afterName]) << 8) | UInt16(bytes[afterName + 1])
            let rrClass = (UInt16(bytes[afterName + 2]) << 8) | UInt16(bytes[afterName + 3])
            let ttlRaw = (UInt32(bytes[afterName + 4]) << 24)
                | (UInt32(bytes[afterName + 5]) << 16)
                | (UInt32(bytes[afterName + 6]) << 8)
                | UInt32(bytes[afterName + 7])
            let rdLen = Int((UInt16(bytes[afterName + 8]) << 8) | UInt16(bytes[afterName + 9]))
            let rdataStart = afterName + 10
            guard rdataStart + rdLen <= bytes.count else { break }
            cursor = rdataStart + rdLen

            guard rrClass == 1 else { continue }
            let owner = normalizeDnsName(rawOwner)
            if rrType == 5 {
                if let (rawTarget, _) = readDnsWireName(in: bytes, offset: rdataStart) {
                    let target = normalizeDnsName(rawTarget)
                    if !target.isEmpty {
                        records.append(RawWireRecord(owner: owner, type: 5, ttl: TimeInterval(ttlRaw), cnameTarget: target, ip: nil))
                    }
                }
            } else if rrType == 1, rdLen == 4 {
                let ip = "\(bytes[rdataStart]).\(bytes[rdataStart + 1]).\(bytes[rdataStart + 2]).\(bytes[rdataStart + 3])"
                records.append(RawWireRecord(owner: owner, type: 1, ttl: TimeInterval(ttlRaw), cnameTarget: nil, ip: ip))
            } else if rrType == 28, rdLen == 16 {
                var v6 = in6_addr()
                withUnsafeMutableBytes(of: &v6) { dst in
                    for i in 0..<16 {
                        dst[i] = bytes[rdataStart + i]
                    }
                }
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if inet_ntop(AF_INET6, &v6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                    let ip = String(cString: buf)
                    records.append(RawWireRecord(owner: owner, type: 28, ttl: TimeInterval(ttlRaw), cnameTarget: nil, ip: ip))
                }
            }
        }

        let normalizedQuery = normalizeDnsName(queriedName)
        var owners: Set<String> = [normalizedQuery]
        for _ in 0..<8 {
            var added = false
            for rec in records where rec.type == 5 {
                if owners.contains(rec.owner), let target = rec.cnameTarget, owners.insert(target).inserted {
                    added = true
                }
            }
            if !added { break }
        }

        var results: [(ip: String, ttl: TimeInterval)] = []
        var seen = Set<String>()
        for rec in records where rec.type == 1 || rec.type == 28 {
            guard owners.contains(rec.owner),
                  let ip = rec.ip,
                  !ip.isEmpty,
                  !isPoisonedIp(ip, forHost: normalizedQuery),
                  seen.insert(ip).inserted
            else {
                continue
            }
            results.append((ip: ip, ttl: rec.ttl))
        }
        return results
    }

    internal static func parseDohAutoResponse(
        _ data: Data,
        queriedName: String
    ) -> [(ip: String, ttl: TimeInterval)] {
        guard !data.isEmpty else { return [] }
        let firstNonSpace = data.first { byte in
            byte != 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D
        }
        if firstNonSpace == 0x7B { // '{'
            let jsonRes = parseDohJsonResponse(data, queriedName: queriedName)
            if !jsonRes.isEmpty { return jsonRes }
            return parseDnsWireResponse(data, queriedName: queriedName)
        }
        let wireRes = parseDnsWireResponse(data, queriedName: queriedName)
        if !wireRes.isEmpty { return wireRes }
        return parseDohJsonResponse(data, queriedName: queriedName)
    }

    internal static func parseDohJsonResponse(_ data: Data, queriedName: String) -> [(ip: String, ttl: TimeInterval)] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return []
        }
        let status = (root["Status"] as? NSNumber)?.intValue ?? -1
        let truncated = (root["TC"] as? Bool) ?? false
        guard status == 0, !truncated, let answers = root["Answer"] as? [[String: Any]] else {
            return []
        }

        let normalizedQuery = normalizeDnsName(queriedName)
        var owners: Set<String> = [normalizedQuery]
        // Follow CNAME chains up to 8 hops
        for _ in 0..<8 {
            var addedAny = false
            for record in answers {
                let recordType = (record["type"] as? NSNumber)?.intValue ?? 0
                guard recordType == 5 else { continue }
                let recName = normalizeDnsName(stringValue(record["name"]))
                guard owners.contains(recName) else { continue }
                let target = normalizeDnsName(stringValue(record["data"]))
                if !target.isEmpty && owners.insert(target).inserted {
                    addedAny = true
                }
            }
            if !addedAny { break }
        }

        var results: [(ip: String, ttl: TimeInterval)] = []
        var seen = Set<String>()
        for record in answers {
            let recordType = (record["type"] as? NSNumber)?.intValue ?? 0
            guard recordType == 1 || recordType == 28 else { continue }
            let recName = normalizeDnsName(stringValue(record["name"]))
            guard owners.contains(recName) else { continue }

            let rawIp = stripHostBrackets(stringValue(record["data"]))
            guard !rawIp.isEmpty else { continue }
            if recordType == 1 && !isIPv4Literal(rawIp) { continue }
            if recordType == 28 && !isIPv6Literal(rawIp) { continue }
            if isPoisonedIp(rawIp, forHost: normalizedQuery) { continue }

            let ttlValue: TimeInterval
            if let num = record["TTL"] as? NSNumber {
                ttlValue = num.doubleValue
            } else if let s = record["TTL"] as? String, let parsed = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                ttlValue = parsed
            } else {
                ttlValue = 0
            }
            if seen.insert(rawIp).inserted {
                results.append((ip: rawIp, ttl: ttlValue))
            }
        }
        return results
    }

    // MARK: - Internal Transport & Cache Helpers

    private func executeDohQuery(
        url: URL,
        bootstrapIp: String,
        timeoutSeconds: TimeInterval,
        acceptHeader: String = "application/dns-json, application/json"
    ) async throws -> Data {
        if let dohQuery = dohQuery {
            return try await runWithTimeout(seconds: timeoutSeconds) {
                try await dohQuery(url, bootstrapIp)
            }
        }

        guard let host = url.host, !host.isEmpty else {
            throw MarcoError.invalidFormat("DoH 服务端点地址无效")
        }
        let isHttps = url.scheme?.lowercased() == "https"
        let portVal = UInt16(clamping: url.port ?? (isHttps ? 443 : 80))
        guard let nwPort = NWEndpoint.Port(rawValue: portVal) else {
            throw MarcoError.invalidFormat("DoH 端口无效")
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        req.setValue(acceptHeader, forHTTPHeaderField: "Accept")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let wire = Self.buildHttp11RequestData(request: req, url: url, host: host, isHttps: isHttps, port: Int(portVal))

        let raw = try await sendOverSingleIp(
            ip: bootstrapIp,
            port: nwPort,
            useTls: isHttps,
            sniHost: isHttps ? host : nil,
            wireRequest: wire,
            maxBytes: Self.maxDohResponseBytes + 8192,
            timeoutSeconds: timeoutSeconds,
            isHead: false
        )
        let (body, http) = try Self.parseHttp11Response(raw, requestUrl: url, isHead: false)
        guard http.statusCode == 200, body.count <= Self.maxDohResponseBytes else {
            throw MarcoError.networkFailure("DoH 响应无效（HTTP \(http.statusCode)）")
        }
        return body
    }

    /// Inspects raw HTTP/1.1 response bytes and returns `true` as soon as the complete response
    /// has arrived (HEAD / 1xx / 204 / 304 headers, `Content-Length` satisfied, or `Transfer-Encoding: chunked`
    /// zero-length terminator + trailing CRLF/LF received), avoiding unnecessary waits for TCP FIN.
    public static func isHttp11ResponseComplete(_ data: Data, isHead: Bool = false) -> Bool {
        guard !data.isEmpty else { return false }
        let crlfDelimiter = Data("\r\n\r\n".utf8)
        let lfDelimiter = Data("\n\n".utf8)
        let crlfRange = data.range(of: crlfDelimiter)
        let lfRange = data.range(of: lfDelimiter)

        let headerRange: Range<Data.Index>
        let lineSep: String
        switch (crlfRange, lfRange) {
        case (let r1?, let r2?):
            if r1.lowerBound <= r2.lowerBound {
                headerRange = r1
                lineSep = "\r\n"
            } else {
                headerRange = r2
                lineSep = "\n"
            }
        case (let r1?, nil):
            headerRange = r1
            lineSep = "\r\n"
        case (nil, let r2?):
            headerRange = r2
            lineSep = "\n"
        case (nil, nil):
            return false
        }

        let headerText = String(decoding: data[data.startIndex..<headerRange.lowerBound], as: UTF8.self)
        let headerLines = headerText.components(separatedBy: lineSep)
        guard let statusLine = headerLines.first else { return false }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            return false
        }

        if isHead || (100...199).contains(statusCode) || statusCode == 204 || statusCode == 304 {
            return true
        }

        var transferEncoding = ""
        var contentLengthValue: Int?
        for line in headerLines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if key == "transfer-encoding" {
                transferEncoding = transferEncoding.isEmpty ? val.lowercased() : "\(transferEncoding), \(val.lowercased())"
            } else if key == "content-length", contentLengthValue == nil {
                let firstToken = val.split(separator: ",", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: .whitespaces) } ?? val
                if let parsed = Int(firstToken), parsed >= 0 {
                    contentLengthValue = parsed
                }
            }
        }

        let bodyStart = headerRange.upperBound
        let bodyCount = data.endIndex - bodyStart

        if transferEncoding.contains("chunked") {
            var cursor = bodyStart
            while cursor < data.endIndex {
                guard let lfIdx = data[cursor..<data.endIndex].firstIndex(of: 0x0A) else {
                    return false
                }
                let lineEnd = (lfIdx > cursor && data[lfIdx - 1] == 0x0D) ? (lfIdx - 1) : lfIdx
                let sizeLine = String(decoding: data[cursor..<lineEnd], as: UTF8.self)
                let hexPart = (sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init) ?? "")
                    .trimmingCharacters(in: .whitespaces)
                guard !hexPart.isEmpty, let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else {
                    return false
                }
                cursor = lfIdx + 1
                if chunkSize == 0 {
                    while cursor < data.endIndex {
                        guard let trailerLf = data[cursor..<data.endIndex].firstIndex(of: 0x0A) else {
                            return false
                        }
                        let trailerEnd = (trailerLf > cursor && data[trailerLf - 1] == 0x0D) ? (trailerLf - 1) : trailerLf
                        if trailerEnd == cursor {
                            return true
                        }
                        cursor = trailerLf + 1
                    }
                    return false
                }
                guard chunkSize <= data.endIndex - cursor else {
                    return false
                }
                cursor += chunkSize
                if cursor + 2 <= data.endIndex && data[cursor] == 0x0D && data[cursor + 1] == 0x0A {
                    cursor += 2
                } else if cursor < data.endIndex && data[cursor] == 0x0A {
                    cursor += 1
                } else {
                    return false
                }
            }
            return false
        }

        if let expectedLength = contentLengthValue {
            return bodyCount >= expectedLength
        }

        return false
    }

    private final class DirectSocketTransfer: @unchecked Sendable {
        private let connection: NWConnection
        private let transferQueue: DispatchQueue
        private let wireRequest: Data
        private let maxBytes: Int
        private let timeoutSeconds: TimeInterval
        private let isHead: Bool
        private let continuation: CheckedContinuation<Data, Error>
        private let once = MarcoOnceFlag()
        private let sendOnce = MarcoOnceFlag()
        private let bufferLock = NSLock()
        private let timer: DispatchSourceTimer
        private var buffer = Data()

        init(
            connection: NWConnection,
            queue: DispatchQueue,
            wireRequest: Data,
            maxBytes: Int,
            timeoutSeconds: TimeInterval,
            isHead: Bool,
            continuation: CheckedContinuation<Data, Error>
        ) {
            self.connection = connection
            let serialQueue = DispatchQueue(
                label: "com.pilipala.marcomovie.doh.transfer",
                qos: .utility,
                target: queue
            )
            self.transferQueue = serialQueue
            self.wireRequest = wireRequest
            self.maxBytes = maxBytes
            self.timeoutSeconds = timeoutSeconds
            self.isHead = isHead
            self.continuation = continuation
            self.timer = DispatchSource.makeTimerSource(queue: serialQueue)
        }

        func start() {
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                self.finish(.failure(MarcoError.networkFailure("直连请求超时")))
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard self.sendOnce.tryClaim() else { return }
                    self.connection.send(content: self.wireRequest, completion: .contentProcessed { sendErr in
                        if let sendErr = sendErr {
                            self.finish(.failure(sendErr))
                        } else {
                            self.receiveNextChunk()
                        }
                    })
                case .failed(let err):
                    self.finish(.failure(err))
                case .waiting:
                    // Ignore transient `.waiting(_)` path states; deadline timer handles true stalls.
                    break
                case .cancelled:
                    self.finish(.failure(CancellationError()))
                default:
                    break
                }
            }
            connection.start(queue: transferQueue)
        }

        private func receiveNextChunk() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { content, _, isComplete, error in
                var snapshot: Data?
                var tooLarge = false
                var responseReady = false

                self.bufferLock.lock()
                if let content = content, !content.isEmpty {
                    if self.buffer.count + content.count > self.maxBytes {
                        tooLarge = true
                    } else {
                        self.buffer.append(content)
                    }
                }
                if !tooLarge {
                    if isComplete || DohResolver.isHttp11ResponseComplete(self.buffer, isHead: self.isHead) {
                        responseReady = true
                        snapshot = self.buffer
                    } else if error != nil && !self.buffer.isEmpty {
                        snapshot = self.buffer
                    }
                }
                self.bufferLock.unlock()

                if tooLarge {
                    self.finish(.failure(MarcoError.networkFailure("直连响应超过大小上限")))
                    return
                }
                if responseReady, let data = snapshot {
                    self.finish(.success(data))
                    return
                }
                if let error = error {
                    if let data = snapshot {
                        self.finish(.success(data))
                    } else {
                        self.finish(.failure(error))
                    }
                    return
                }
                self.receiveNextChunk()
            }
        }

        private func finish(_ result: Result<Data, Error>) {
            guard once.tryClaim() else { return }
            timer.setEventHandler(handler: nil)
            timer.cancel()
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation.resume(with: result)
        }
    }

    private func sendOverSingleIp(
        ip: String,
        port: NWEndpoint.Port,
        useTls: Bool,
        sniHost: String?,
        wireRequest: Data,
        maxBytes: Int,
        timeoutSeconds: TimeInterval,
        isHead: Bool = false
    ) async throws -> Data {
        try Task.checkCancellation()
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = max(1, Int(ceil(timeoutSeconds)))

        let parameters: NWParameters
        if useTls {
            let tlsOptions = NWProtocolTLS.Options()
            if let sniHost = sniHost, !sniHost.isEmpty, !Self.isIpLiteral(sniHost) {
                sniHost.withCString { cHost in
                    sec_protocol_options_set_tls_server_name(tlsOptions.securityProtocolOptions, cHost)
                }
            }
            parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            parameters = NWParameters(tls: nil, tcp: tcpOptions)
        }

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(ip), port: port)
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = self.networkQueue

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let transfer = DirectSocketTransfer(
                    connection: connection,
                    queue: queue,
                    wireRequest: wireRequest,
                    maxBytes: maxBytes,
                    timeoutSeconds: timeoutSeconds,
                    isHead: isHead,
                    continuation: continuation
                )
                transfer.start()
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private static func buildDohQueryUrl(base: URL, name: String, recordType: String) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "name", value: name))
        items.append(URLQueryItem(name: "type", value: recordType))
        comps.queryItems = items
        return comps.url
    }

    private static func buildHttp11RequestData(
        request: URLRequest,
        url: URL,
        host: String,
        isHttps: Bool,
        port: Int
    ) -> Data {
        let method = (request.httpMethod ?? "GET").uppercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var target = comps?.percentEncodedPath ?? url.path
        if target.isEmpty { target = "/" }
        if let query = comps?.percentEncodedQuery, !query.isEmpty {
            target += "?\(query)"
        }

        let isDefaultPort = (isHttps && port == 443) || (!isHttps && port == 80)
        let formattedHost = host.contains(":") ? "[\(host)]" : host
        let hostHeader = isDefaultPort ? formattedHost : "\(formattedHost):\(port)"

        var lines: [String] = ["\(method) \(target) HTTP/1.1", "Host: \(hostHeader)"]
        var hasAcceptEncoding = false
        var hasUserAgent = false

        if let fields = request.allHTTPHeaderFields {
            for (k, v) in fields {
                let cleanK = k.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
                let cleanV = v.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
                guard !cleanK.isEmpty else { continue }
                let lower = cleanK.lowercased()
                if lower == "host" || lower == "connection" || lower == "content-length" { continue }
                if lower == "accept-encoding" { hasAcceptEncoding = true }
                if lower == "user-agent" { hasUserAgent = true }
                lines.append("\(cleanK): \(cleanV)")
            }
        }
        if !hasUserAgent {
            lines.append("User-Agent: Mozilla/5.0")
        }
        if !hasAcceptEncoding {
            lines.append("Accept-Encoding: gzip, identity")
        }
        let body = request.httpBody ?? Data()
        if !body.isEmpty || method == "POST" || method == "PUT" || method == "PATCH" {
            lines.append("Content-Length: \(body.count)")
        }
        lines.append("Connection: close")
        lines.append("")
        lines.append("")

        var wire = Data(lines.joined(separator: "\r\n").utf8)
        if !body.isEmpty {
            wire.append(body)
        }
        return wire
    }

    internal static func parseHttp11Response(
        _ raw: Data,
        requestUrl: URL,
        isHead: Bool
    ) throws -> (Data, HTTPURLResponse) {
        let crlfDelimiter = Data("\r\n\r\n".utf8)
        let lfDelimiter = Data("\n\n".utf8)
        let headerRange: Range<Data.Index>
        let lineSep: String
        if let r = raw.range(of: crlfDelimiter) {
            headerRange = r
            lineSep = "\r\n"
        } else if let r = raw.range(of: lfDelimiter) {
            headerRange = r
            lineSep = "\n"
        } else {
            throw MarcoError.networkFailure("HTTP/1.1 响应头不完整")
        }

        let headerText = String(decoding: raw.subdata(in: raw.startIndex..<headerRange.lowerBound), as: UTF8.self)
        let headerLines = headerText.components(separatedBy: lineSep)
        guard let statusLine = headerLines.first else {
            throw MarcoError.networkFailure("HTTP/1.1 缺少状态行")
        }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            throw MarcoError.networkFailure("HTTP/1.1 状态码无效")
        }

        var headers: [String: String] = [:]
        var lowerHeaders: [String: String] = [:]
        for line in headerLines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            let lower = key.lowercased()
            if let existing = lowerHeaders[lower] {
                let joined = "\(existing), \(value)"
                lowerHeaders[lower] = joined
                if let existingKey = headers.keys.first(where: { $0.lowercased() == lower }) {
                    headers[existingKey] = joined
                } else {
                    headers[key] = joined
                }
            } else {
                headers[key] = value
                lowerHeaders[lower] = value
            }
        }

        var bodyData = isHead ? Data() : raw.subdata(in: headerRange.upperBound..<raw.endIndex)
        if !isHead {
            let transferEncoding = (lowerHeaders["transfer-encoding"] ?? "").lowercased()
            if transferEncoding.contains("chunked") {
                bodyData = decodeChunkedBody(bodyData)
            } else if let clStr = lowerHeaders["content-length"],
                      let contentLength = Int(clStr.trimmingCharacters(in: .whitespaces)),
                      contentLength >= 0,
                      bodyData.count > contentLength
            {
                bodyData = bodyData.prefix(contentLength)
            }

            let contentEncoding = (lowerHeaders["content-encoding"] ?? "").lowercased()
            if contentEncoding.contains("gzip") || contentEncoding.contains("deflate") {
                let inflated = ConfigDecoder.gunzipIfNeeded(bodyData)
                if inflated.count != bodyData.count || !contentEncoding.contains("deflate") {
                    bodyData = inflated
                } else if let rawDeflate = ConfigDecoder.decompressDeflate(bodyData) {
                    bodyData = rawDeflate
                }
            }
        }

        guard let response = HTTPURLResponse(
            url: requestUrl,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            throw MarcoError.networkFailure("无法构造 HTTPURLResponse")
        }
        return (bodyData, response)
    }

    internal static func decodeChunkedBody(_ data: Data) -> Data {
        var out = Data()
        var cursor = data.startIndex
        let crlf = Data("\r\n".utf8)

        while cursor < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: cursor..<data.endIndex) else {
                break
            }
            let sizeLine = String(decoding: data.subdata(in: cursor..<lineEnd.lowerBound), as: UTF8.self)
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            guard let chunkSize = Int(hexPart.trimmingCharacters(in: .whitespacesAndNewlines), radix: 16) else {
                break
            }
            cursor = lineEnd.upperBound
            if chunkSize == 0 {
                break
            }
            guard cursor + chunkSize <= data.endIndex else {
                out.append(data.subdata(in: cursor..<data.endIndex))
                break
            }
            out.append(data.subdata(in: cursor..<(cursor + chunkSize)))
            cursor += chunkSize
            if cursor + 2 <= data.endIndex && data[cursor] == 0x0D && data[cursor + 1] == 0x0A {
                cursor += 2
            }
        }
        return out
    }

    private static func performSystemGetAddrInfo(host: String, timeoutSeconds: TimeInterval) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            let once = MarcoOnceFlag()
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                guard once.tryClaim() else { return }
                timer.cancel()
                continuation.resume(throwing: MarcoError.networkFailure("系统 DNS 查询超时"))
            }
            timer.resume()

            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var resultPtr: UnsafeMutablePointer<addrinfo>?
                let rc = getaddrinfo(host, nil, &hints, &resultPtr)
                guard rc == 0, let head = resultPtr else {
                    if once.tryClaim() {
                        timer.cancel()
                        continuation.resume(throwing: MarcoError.networkFailure("系统 DNS 解析失败"))
                    }
                    return
                }
                defer { freeaddrinfo(head) }

                var ips: [String] = []
                var seen = Set<String>()
                var current: UnsafeMutablePointer<addrinfo>? = head
                while let ptr = current {
                    let info = ptr.pointee
                    if let sockaddr = info.ai_addr {
                        if info.ai_family == AF_INET {
                            var sin = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                            if inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                                let ip = String(cString: buf)
                                if seen.insert(ip).inserted { ips.append(ip) }
                            }
                        } else if info.ai_family == AF_INET6 {
                            var sin6 = sockaddr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                            if inet_ntop(AF_INET6, &sin6.sin6_addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                                let ip = String(cString: buf)
                                if seen.insert(ip).inserted { ips.append(ip) }
                            }
                        }
                    }
                    current = info.ai_next
                }
                if once.tryClaim() {
                    timer.cancel()
                    continuation.resume(returning: ips)
                }
            }
        }
    }

    private func runWithTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let ns = UInt64(max(100_000_000, seconds * 1_000_000_000))
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: ns)
                throw MarcoError.networkFailure("DNS 查询超时")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw MarcoError.networkFailure("DNS 查询已取消")
            }
            return first
        }
    }

    private func readCache(for host: String) -> [String]? {
        cacheLock.lock()
        guard let entry = cache[host] else {
            cacheLock.unlock()
            return nil
        }
        if now() < entry.expiresAt {
            let ips = entry.ips
            cacheLock.unlock()
            return prioritizeIpsForHost(ips, host: host)
        }
        cache.removeValue(forKey: host)
        cacheOrder.removeAll { $0 == host }
        cacheLock.unlock()
        return nil
    }

    private func writeCache(for host: String, ips: [String], ttlSeconds: TimeInterval) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cache[host] == nil {
            while cacheOrder.count >= Self.maxCacheEntries {
                let oldest = cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
            cacheOrder.append(host)
        }
        cache[host] = CacheEntry(ips: ips, expiresAt: now().addingTimeInterval(ttlSeconds))
    }

    private static func dedupePreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items where seen.insert(item).inserted {
            out.append(item)
        }
        return out
    }

    private static func stringValue(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }
}
