// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Pure-core thread-safe playback stream prewarmer and in-flight resolution deduplicator.
/// Pre-resolves `ResolvedPlayback` streams (and warms `LocalHeaderProxyServer` loopback RAM buffers)
/// with a bounded LRU cache (default 16 entries, 120s TTL) so detail mini-players and fullscreen
/// players share a single resolution and start playback with zero redundant network hops.
public final class PlaybackStreamPrewarmer: @unchecked Sendable {
    public static let shared = PlaybackStreamPrewarmer()

    public static let defaultTTLSeconds: TimeInterval = 120.0
    public static let defaultMaxEntries: Int = 16

    private struct CachedEntry {
        let playback: ResolvedPlayback
        let storedAt: Date
        let headerProxy: LocalHeaderProxyServer?
        let rangeProxy: NetdiskRangeProxyServer?
    }

    private struct InFlightEntry {
        let token: UUID
        let task: Task<ResolvedPlayback?, Never>
        let headerProxy: LocalHeaderProxyServer?
        let rangeProxy: NetdiskRangeProxyServer?
    }

    private let ttlSeconds: TimeInterval
    private let maxEntries: Int
    private let lock = NSLock()
    private var cache: [String: CachedEntry] = [:]
    private var lruOrder: [String] = []
    private var inFlight: [String: InFlightEntry] = [:]
    private var swallowedFailureCountStorage: Int = 0
    private var lastSwallowedFailureDescriptionStorage: String?

    public init(
        ttlSeconds: TimeInterval = PlaybackStreamPrewarmer.defaultTTLSeconds,
        maxEntries: Int = PlaybackStreamPrewarmer.defaultMaxEntries
    ) {
        self.ttlSeconds = max(1.0, ttlSeconds)
        self.maxEntries = max(1, maxEntries)
    }

    deinit {
        invalidateAll()
    }

    public static func makeKey(siteKey: String, lineId: String, episodeUrl: String) -> String {
        let cleanSite = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLine = lineId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUrl = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(cleanSite)|\(cleanLine)|\(cleanUrl)"
    }

    public func makeKey(siteKey: String, lineId: String, episodeUrl: String) -> String {
        Self.makeKey(siteKey: siteKey, lineId: lineId, episodeUrl: episodeUrl)
    }

    /// Returns `true` when the episode points to a netdisk share / transfer stream that must not be
    /// speculatively prewarmed in the background (avoids unnecessary cloud transfers, temp quota usage,
    /// and rate-limit burn before the user actually plays the episode).
    public static func isNetdiskTransferStream(url: String, lineName: String = "") -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if CmsClient.isMarcoNativeNetdiskUri(trimmed) {
            return true
        }
        if NetdiskShareResolver.isSharePageOrCustomScheme(trimmed) {
            return true
        }
        if CloudShareUrlNormalizer.extendedCloudProviderForUrl(trimmed) != nil {
            return true
        }
        if NetdiskShareResolver.detectDriveKey(for: trimmed, lineName: "") != nil {
            return true
        }
        // Opaque spider play tokens (non-HTTP/HTTPS or spider /proxy URLs) on a netdisk-named line
        // trigger server-side cloud transfers when resolved and must not be speculatively prewarmed,
        // whereas already-resolved direct HTTP(S) CDN media URLs require no cloud transfer.
        let lower = trimmed.lowercased()
        let isHttpUrl = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        let isProxyOrSpiderToken = !isHttpUrl
            || lower.contains("/proxy?")
            || lower.contains("/spider/")
        if isProxyOrSpiderToken,
           !lineName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           NetdiskShareResolver.detectDriveKey(for: "", lineName: lineName) != nil
        {
            return true
        }
        return false
    }

    /// Launches a deduplicated background task to pre-resolve `episode` via `cmsClient`, caches the
    /// resulting `ResolvedPlayback`, and warms `headerProxy` RAM when a proxy session is registered.
    public func prewarm(
        site: CmsSite,
        line: CmsLine,
        episode: CmsEpisode,
        cmsClient: CmsClient,
        parses: [CmsParse] = [],
        storage: IOSStorageManager? = nil,
        headerProxy: LocalHeaderProxyServer? = nil,
        rangeProxy: NetdiskRangeProxyServer? = nil
    ) {
        let trimmedUrl = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUrl.isEmpty else { return }
        guard !Self.isNetdiskTransferStream(url: trimmedUrl, lineName: line.name) else { return }

        let key = Self.makeKey(siteKey: site.key, lineId: line.id, episodeUrl: episode.url)
        let now = Date()

        var entriesToRevoke: [(ResolvedPlayback, LocalHeaderProxyServer?, NetdiskRangeProxyServer?)] = []
        var leaseCandidate: CachedEntry?

        lock.lock()
        if let existing = cache[key] {
            if now.timeIntervalSince(existing.storedAt) > ttlSeconds {
                if let expired = removeCacheLocked(key) {
                    entriesToRevoke.append((expired.playback, expired.headerProxy, expired.rangeProxy))
                }
            } else if !hasProxyLease(existing.playback) {
                touchLruLocked(key)
                lock.unlock()
                return
            } else {
                leaseCandidate = existing
            }
        }

        if let candidate = leaseCandidate {
            lock.unlock()
            let effectiveHeaderProxy = headerProxy ?? candidate.headerProxy
            let effectiveRangeProxy = rangeProxy ?? candidate.rangeProxy
            let alive = isProxyLeaseAlive(
                candidate.playback,
                headerProxy: effectiveHeaderProxy,
                rangeProxy: effectiveRangeProxy
            )
            lock.lock()
            if alive {
                if let current = cache[key], current.playback == candidate.playback {
                    touchLruLocked(key)
                    lock.unlock()
                    return
                }
            } else if let current = cache[key], current.playback == candidate.playback {
                _ = removeCacheLocked(key)
                entriesToRevoke.append((current.playback, effectiveHeaderProxy, effectiveRangeProxy))
            }
        }

        if inFlight[key] != nil {
            lock.unlock()
            for item in entriesToRevoke {
                Self.revokeProxyLeases(playback: item.0, headerProxy: item.1, rangeProxy: item.2)
            }
            return
        }

        let token = UUID()
        let task = Task<ResolvedPlayback?, Never> { [weak self] in
            guard !Task.isCancelled else {
                self?.clearInFlight(key: key, token: token)
                return nil
            }
            do {
                let resolved = try await cmsClient.resolvePlayableStream(
                    site: site,
                    lineName: line.name,
                    episode: episode,
                    parses: parses,
                    storage: storage,
                    headerProxy: headerProxy,
                    rangeProxy: rangeProxy
                )
                guard !Task.isCancelled else {
                    self?.clearInFlight(key: key, token: token)
                    Self.revokeProxyLeases(
                        playback: resolved,
                        headerProxy: headerProxy,
                        rangeProxy: rangeProxy
                    )
                    return nil
                }
                self?.storeCached(
                    key: key,
                    playback: resolved,
                    headerProxy: headerProxy,
                    rangeProxy: rangeProxy
                )
                self?.clearInFlight(key: key, token: token)
                if let sessionId = resolved.headerProxySessionId,
                   !sessionId.isEmpty,
                   let proxy = headerProxy
                {
                    Task {
                        await proxy.prewarmSession(sessionId)
                    }
                }
                return resolved
            } catch {
                self?.recordSwallowedFailure(error, key: key, token: token)
                return nil
            }
        }
        inFlight[key] = InFlightEntry(
            token: token,
            task: task,
            headerProxy: headerProxy,
            rangeProxy: rangeProxy
        )
        lock.unlock()

        for item in entriesToRevoke {
            Self.revokeProxyLeases(playback: item.0, headerProxy: item.1, rangeProxy: item.2)
        }
    }

    /// Returns a fresh cached `ResolvedPlayback` immediately (`0ms`), or awaits a deduplicated
    /// in-flight prewarm task up to `timeoutSeconds` without cancelling shared background work.
    /// Streams owning a local proxy lease are validated for liveness and handed off with
    /// single-ownership semantics (removed from cache) so no proxy session is reused or revoked
    /// out from under an active player.
    public func takeOrAwaitPrewarmed(
        siteKey: String,
        lineId: String,
        episodeUrl: String,
        timeoutSeconds: TimeInterval = 3.0,
        headerProxy: LocalHeaderProxyServer? = nil,
        rangeProxy: NetdiskRangeProxyServer? = nil
    ) async -> ResolvedPlayback? {
        let key = Self.makeKey(siteKey: siteKey, lineId: lineId, episodeUrl: episodeUrl)
        let now = Date()

        let activeInFlight: InFlightEntry?
        switch takeCachedEntry(
            key: key,
            now: now,
            headerProxy: headerProxy,
            rangeProxy: rangeProxy
        ) {
        case .hit(let playback):
            return playback
        case .deadLeaseDiscarded:
            return nil
        case .miss(let pending):
            activeInFlight = pending
        }

        guard let inFlightEntry = activeInFlight else {
            return nil
        }

        let clampedTimeout = max(0.05, timeoutSeconds)
        let awaitedResult: ResolvedPlayback? = await withTaskGroup(of: ResolvedPlayback?.self) { group in
            group.addTask {
                await inFlightEntry.task.value
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                return nil
            }
            defer { group.cancelAll() }
            if let first = await group.next() {
                return first
            }
            return nil
        }

        if let resolved = awaitedResult {
            if hasProxyLease(resolved) {
                let claimedEntry: CachedEntry?
                lock.lock()
                if let current = cache[key], current.playback == resolved {
                    claimedEntry = removeCacheLocked(key)
                } else {
                    claimedEntry = nil
                }
                lock.unlock()

                guard let claimed = claimedEntry else {
                    return nil
                }
                let finalHeaderProxy = headerProxy ?? claimed.headerProxy ?? inFlightEntry.headerProxy
                let finalRangeProxy = rangeProxy ?? claimed.rangeProxy ?? inFlightEntry.rangeProxy
                if !isProxyLeaseAlive(
                    claimed.playback,
                    headerProxy: finalHeaderProxy,
                    rangeProxy: finalRangeProxy
                ) {
                    Self.revokeProxyLeases(
                        playback: claimed.playback,
                        headerProxy: finalHeaderProxy,
                        rangeProxy: finalRangeProxy
                    )
                    return nil
                }
                return claimed.playback
            }

            lock.lock()
            if cache[key] != nil {
                touchLruLocked(key)
            }
            lock.unlock()
            return resolved
        }

        switch takeCachedEntry(
            key: key,
            now: Date(),
            headerProxy: headerProxy,
            rangeProxy: rangeProxy
        ) {
        case .hit(let playback):
            return playback
        case .deadLeaseDiscarded, .miss(_):
            return nil
        }
    }

    /// Synchronously returns a fresh cached `ResolvedPlayback` if present and within TTL.
    /// Evicts and returns `nil` when a cached proxy lease has already been revoked.
    public func cachedPlayback(siteKey: String, lineId: String, episodeUrl: String) -> ResolvedPlayback? {
        let key = Self.makeKey(siteKey: siteKey, lineId: lineId, episodeUrl: episodeUrl)
        let now = Date()
        var expiredEntry: CachedEntry?
        var leaseCandidate: CachedEntry?

        lock.lock()
        if let existing = cache[key] {
            if now.timeIntervalSince(existing.storedAt) > ttlSeconds {
                expiredEntry = removeCacheLocked(key)
            } else if !hasProxyLease(existing.playback) {
                touchLruLocked(key)
                lock.unlock()
                return existing.playback
            } else {
                leaseCandidate = existing
            }
        }
        lock.unlock()

        if let expired = expiredEntry {
            Self.revokeProxyLeases(
                playback: expired.playback,
                headerProxy: expired.headerProxy,
                rangeProxy: expired.rangeProxy
            )
            return nil
        }
        guard let candidate = leaseCandidate else {
            return nil
        }
        if !isProxyLeaseAlive(
            candidate.playback,
            headerProxy: candidate.headerProxy,
            rangeProxy: candidate.rangeProxy
        ) {
            var evicted: CachedEntry?
            lock.lock()
            if let current = cache[key], current.playback == candidate.playback {
                evicted = removeCacheLocked(key)
            }
            lock.unlock()
            if let evicted = evicted {
                Self.revokeProxyLeases(
                    playback: evicted.playback,
                    headerProxy: evicted.headerProxy,
                    rangeProxy: evicted.rangeProxy
                )
            }
            return nil
        }

        lock.lock()
        if let current = cache[key], current.playback == candidate.playback {
            touchLruLocked(key)
            lock.unlock()
            return current.playback
        }
        lock.unlock()
        return nil
    }

    /// Cancels all in-flight prewarm tasks, clears all cached playback entries, and revokes any
    /// orphaned local proxy leases captured by those entries.
    public func invalidateAll() {
        lock.lock()
        let activeTasks = inFlight.values.map(\.task)
        let clearedEntries = Array(cache.values)
        inFlight.removeAll()
        cache.removeAll()
        lruOrder.removeAll()
        lock.unlock()

        for task in activeTasks {
            task.cancel()
        }
        for entry in clearedEntries {
            Self.revokeProxyLeases(
                playback: entry.playback,
                headerProxy: entry.headerProxy,
                rangeProxy: entry.rangeProxy
            )
        }
    }

    public func cachedEntryCount() -> Int {
        let now = Date()
        lock.lock()
        let expired = purgeExpiredLocked(now: now)
        let count = cache.count
        lock.unlock()

        for entry in expired {
            Self.revokeProxyLeases(
                playback: entry.playback,
                headerProxy: entry.headerProxy,
                rangeProxy: entry.rangeProxy
            )
        }
        return count
    }

    /// Number of non-cancellation background prewarm errors silently swallowed since init or last reset.
    public func swallowedFailureCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return swallowedFailureCountStorage
    }

    /// Diagnostic description of the most recent silently swallowed background prewarm error.
    public func lastSwallowedFailureDescription() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return lastSwallowedFailureDescriptionStorage
    }

    /// Resets background failure diagnostics without disturbing active cache entries or leases.
    public func resetDiagnostics() {
        lock.lock()
        swallowedFailureCountStorage = 0
        lastSwallowedFailureDescriptionStorage = nil
        lock.unlock()
    }

    // MARK: - Private Cache, Lease Liveness & In-Flight State Helpers

    private func recordSwallowedFailure(_ error: Error, key: String, token: UUID) {
        let isCancellation: Bool
        if error is CancellationError {
            isCancellation = true
        } else if let marcoErr = error as? MarcoError, case .cancelled = marcoErr {
            isCancellation = true
        } else {
            isCancellation = false
        }

        lock.lock()
        if let current = inFlight[key], current.token == token {
            inFlight.removeValue(forKey: key)
        }
        if !isCancellation {
            swallowedFailureCountStorage += 1
            lastSwallowedFailureDescriptionStorage = error.localizedDescription
        }
        lock.unlock()
    }

    private enum CacheTakeOutcome {
        case hit(ResolvedPlayback)
        case deadLeaseDiscarded
        case miss(inFlight: InFlightEntry?)
    }

    private func hasProxyLease(_ playback: ResolvedPlayback) -> Bool {
        !(playback.headerProxySessionId?.isEmpty ?? true)
            || !(playback.rangeProxyResourceId?.isEmpty ?? true)
    }

    private func isProxyLeaseAlive(
        _ playback: ResolvedPlayback,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?
    ) -> Bool {
        if let sid = playback.headerProxySessionId, !sid.isEmpty {
            if let hp = headerProxy, !hp.hasActiveSession(sid) {
                return false
            }
        }
        if let rid = playback.rangeProxyResourceId, !rid.isEmpty {
            if let rp = rangeProxy, !rp.hasActiveResource(rid) {
                return false
            }
        }
        return true
    }

    private static func revokeProxyLeases(
        playback: ResolvedPlayback,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?
    ) {
        if let sid = playback.headerProxySessionId, !sid.isEmpty, let hp = headerProxy {
            hp.revokeSession(sid)
        }
        if let rid = playback.rangeProxyResourceId, !rid.isEmpty, let rp = rangeProxy {
            Task {
                await rp.revokeResource(rid)
            }
        }
    }

    private func takeCachedEntry(
        key: String,
        now: Date,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?
    ) -> CacheTakeOutcome {
        var expiredEntry: CachedEntry?
        var leasedEntry: CachedEntry?
        var pendingInFlight: InFlightEntry?

        lock.lock()
        if let existing = cache[key] {
            if now.timeIntervalSince(existing.storedAt) > ttlSeconds {
                expiredEntry = removeCacheLocked(key)
                pendingInFlight = inFlight[key]
            } else if hasProxyLease(existing.playback) {
                // Single-ownership handoff: atomically remove before checking liveness
                // so no second caller can receive the same proxy lease.
                leasedEntry = removeCacheLocked(key)
            } else {
                touchLruLocked(key)
                lock.unlock()
                return .hit(existing.playback)
            }
        } else {
            pendingInFlight = inFlight[key]
        }
        lock.unlock()

        if let expired = expiredEntry {
            Self.revokeProxyLeases(
                playback: expired.playback,
                headerProxy: expired.headerProxy,
                rangeProxy: expired.rangeProxy
            )
            return .miss(inFlight: pendingInFlight)
        }

        guard let claimed = leasedEntry else {
            return .miss(inFlight: pendingInFlight)
        }

        let effectiveHeaderProxy = headerProxy ?? claimed.headerProxy
        let effectiveRangeProxy = rangeProxy ?? claimed.rangeProxy
        if !isProxyLeaseAlive(
            claimed.playback,
            headerProxy: effectiveHeaderProxy,
            rangeProxy: effectiveRangeProxy
        ) {
            Self.revokeProxyLeases(
                playback: claimed.playback,
                headerProxy: effectiveHeaderProxy,
                rangeProxy: effectiveRangeProxy
            )
            return .deadLeaseDiscarded
        }
        return .hit(claimed.playback)
    }

    private func storeCached(
        key: String,
        playback: ResolvedPlayback,
        headerProxy: LocalHeaderProxyServer?,
        rangeProxy: NetdiskRangeProxyServer?
    ) {
        let now = Date()
        lock.lock()
        var evictedEntries = purgeExpiredLocked(now: now)
        if let replaced = cache[key], replaced.playback != playback {
            evictedEntries.append(replaced)
        }
        cache[key] = CachedEntry(
            playback: playback,
            storedAt: now,
            headerProxy: headerProxy,
            rangeProxy: rangeProxy
        )
        touchLruLocked(key)
        while lruOrder.count > maxEntries {
            let evictedKey = lruOrder.removeFirst()
            if let evicted = cache.removeValue(forKey: evictedKey) {
                evictedEntries.append(evicted)
            }
        }
        lock.unlock()

        for entry in evictedEntries {
            Self.revokeProxyLeases(
                playback: entry.playback,
                headerProxy: entry.headerProxy,
                rangeProxy: entry.rangeProxy
            )
        }
    }

    private func clearInFlight(key: String, token: UUID) {
        lock.lock()
        if let current = inFlight[key], current.token == token {
            inFlight.removeValue(forKey: key)
        }
        lock.unlock()
    }

    private func touchLruLocked(_ key: String) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    @discardableResult
    private func removeCacheLocked(_ key: String) -> CachedEntry? {
        let removed = cache.removeValue(forKey: key)
        lruOrder.removeAll { $0 == key }
        return removed
    }

    private func purgeExpiredLocked(now: Date) -> [CachedEntry] {
        var expiredKeys: [String] = []
        for (key, entry) in cache where now.timeIntervalSince(entry.storedAt) > ttlSeconds {
            expiredKeys.append(key)
        }
        var removed: [CachedEntry] = []
        removed.reserveCapacity(expiredKeys.count)
        for key in expiredKeys {
            if let entry = removeCacheLocked(key) {
                removed.append(entry)
            }
        }
        return removed
    }
}
