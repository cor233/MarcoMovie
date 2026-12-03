// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network

/// Preferred TMDB image width buckets, including `.heroOriginal` (`original`) for true Retina iPad / UHD hero canvases.
public enum TmdbImageSize: String, Sendable {
    case card = "w500"
    case still = "w780"
    case hero = "w1280"
    case heroOriginal = "original"
}

/// Official TMDB host kinds tracked with independent reachability circuit breakers.
public enum TmdbHostKind: String, Sendable {
    case api
    case image

    public var officialHost: String {
        switch self {
        case .api:
            return "api.themoviedb.org"
        case .image:
            return "image.tmdb.org"
        }
    }
}

/// Coordinates TMDB API and image requests with:
/// - Optional user-configured reverse-proxy mirrors (`tmdbApiMirror` / `tmdbImageMirror`)
/// - 2.6s direct probe timeout + bounded DoH direct-IP & official `api.tmdb.org` fallback before tripping breaker
/// - Independent 2-minute reachability circuit breakers for `api.themoviedb.org` and `image.tmdb.org`
/// - Automatic circuit-breaker reset on network interface/status transitions via `NWPathMonitor`
public final class TmdbNetworkCoordinator: @unchecked Sendable {
    public static let shared = TmdbNetworkCoordinator()

    public static let coldStartProbeTimeoutSeconds: TimeInterval = 0.8
    public static let noVpnDirectProbeTimeoutSeconds: TimeInterval = 0.9
    public static let directProbeTimeoutSeconds: TimeInterval = 2.6
    public static let customMirrorTimeoutSeconds: TimeInterval = 3.0
    public static let circuitBreakerDurationSeconds: TimeInterval = 120.0

    private static let dohFallbackTimeoutSeconds: TimeInterval = 3.0
    private static let recentApiSuccessWindowSeconds: TimeInterval = 300.0
    private static let sharedImagesCacheLimit = 64
    private static let sharedImagesCacheTtlSeconds: TimeInterval = 900.0
    private static let sharedIncludeImageLanguage = "zh,cn,null,en,ja"
    private static let officialApiBaseUrl = "https://api.themoviedb.org"
    private static let officialApiBackupHost = "api.tmdb.org"
    private static let officialImageBaseUrl = "https://image.tmdb.org"
    private static let officialImageBackupHost = "media.themoviedb.org"
    private static let officialWebHost = "www.themoviedb.org"
    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    private static let seasonSuffixRegexes: [NSRegularExpression] = [
        try! NSRegularExpression(
            pattern: #"[\s·\-_:：\(\[\（【]*第\s*[一二三四五六七八九十百千万零两0-9]+\s*[季部][\s\)\]\）】]*$"#,
            options: []
        ),
        try! NSRegularExpression(
            pattern: #"[\s·\-_:：\(\[\（【]*Season\s*0?\d+[\s\)\]\）】]*$"#,
            options: [.caseInsensitive]
        ),
        try! NSRegularExpression(
            pattern: #"(?:[\s·\-_:：\(\[\（【]+|(?<=[\u4e00-\u9fff]))S0?\d+[\s\)\]\）】]*$"#,
            options: [.caseInsensitive]
        ),
    ]

    private static let webSearchLinkRegex = try! NSRegularExpression(
        pattern: #"href\s*=\s*["']/(movie|tv)/(\d+)(?:-[^"'?#]*)?(?:[?#][^"']*)?["']"#,
        options: [.caseInsensitive]
    )
    private static let webTitleHeadingRegex = try! NSRegularExpression(
        pattern: #"<h2[^>]*>(.*?)</h2>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let webOriginalTitleSpanRegex = try! NSRegularExpression(
        pattern: #"<span[^>]*class\s*=\s*["'][^"']*title[^"']*["'][^>]*>\s*\(([^)]+)\)\s*</span>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let webReleaseDateSpanRegex = try! NSRegularExpression(
        pattern: #"<span[^>]*class\s*=\s*["'][^"']*release_date[^"']*["'][^>]*>(.*?)</span>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let webAttrTitleRegex = try! NSRegularExpression(
        pattern: #"\b(?:title|alt)\s*=\s*["']([^"']{1,120})["']"#,
        options: [.caseInsensitive]
    )
    private static let webImageFilePathRegex = try! NSRegularExpression(
        pattern: #"/t/p/(original|w\d+(?:_and_h\d+_[A-Za-z0-9_]+)?)/([A-Za-z0-9_\-]+\.(?:png|svg|jpg|jpeg|webp))"#,
        options: [.caseInsensitive]
    )
    private static let webCompositeSizeRegex = try! NSRegularExpression(
        pattern: #"^w(\d+)_and_h(\d+)(?:_[A-Za-z0-9_]+)?$"#,
        options: [.caseInsensitive]
    )
    private static let webJsonBackdropPathRegex = try! NSRegularExpression(
        pattern: #""backdrop_path"\s*:\s*"(\/?[A-Za-z0-9_\-]+\.(?:jpg|jpeg|png|webp))""#,
        options: [.caseInsensitive]
    )
    private static let webOgImageMetaRegex = try! NSRegularExpression(
        pattern: #"<meta[^>]+(?:property|name)\s*=\s*["']og:image["'][^>]+content\s*=\s*["']([^"']+)["']|<meta[^>]+content\s*=\s*["']([^"']+)["'][^>]+(?:property|name)\s*=\s*["']og:image["']"#,
        options: [.caseInsensitive]
    )
    private static let webDimensionRegex = try! NSRegularExpression(
        pattern: #"\b(\d{2,4})\s*[x×X]\s*(\d{2,4})\b"#,
        options: []
    )
    private static let webSelectedOptionRegex = try! NSRegularExpression(
        pattern: #"<option[^>]*value\s*=\s*["']([^"']*)["'][^>]*selected|<option[^>]*selected[^>]*value\s*=\s*["']([^"']*)["']"#,
        options: [.caseInsensitive]
    )
    private static let webDataLangAttrRegex = try! NSRegularExpression(
        pattern: #"data-(?:language|iso-639-1)\s*=\s*["']([^"']*)["']"#,
        options: [.caseInsensitive]
    )
    private static let webHtmlTagRegex = try! NSRegularExpression(
        pattern: #"<[^>]+>"#,
        options: []
    )
    private static let webIsoWordTokenRegex = try! NSRegularExpression(
        pattern: #"\b(zh-cn|zh-sg|zh-tw|zh-hk|zh|en-us|en-gb|en|ja|ko)\b"#,
        options: [.caseInsensitive]
    )

    private struct CachedImagesJsonEntry: Sendable {
        let data: Data
        let storedAt: Date
    }

    private final class CoalescedTaskEntry<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var completed = false
        private var abandoned = false
        private var result: Value?
        private var activeCallers = 1
        private var waiters: [(id: UUID, continuation: CheckedContinuation<Value?, Never>)] = []
        private var cancelledWaiterIds: Set<UUID> = []
        private var task: Task<Void, Never>?

        func tryJoin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !abandoned else { return false }
            activeCallers += 1
            return true
        }

        func start(_ work: @escaping @Sendable () async -> Value?) {
            let launched = Task<Void, Never> { [weak self] in
                let value = await work()
                self?.finish(with: value)
            }
            lock.lock()
            if completed || abandoned {
                lock.unlock()
                launched.cancel()
            } else {
                task = launched
                lock.unlock()
            }
        }

        func finish(with value: Value?) {
            lock.lock()
            guard !completed else {
                lock.unlock()
                return
            }
            completed = true
            result = value
            let pending = waiters
            waiters.removeAll()
            activeCallers = max(0, activeCallers - pending.count)
            task = nil
            lock.unlock()
            for waiter in pending {
                waiter.continuation.resume(returning: value)
            }
        }

        func cancelAll() {
            lock.lock()
            abandoned = true
            let activeTask = task
            task = nil
            let wasCompleted = completed
            completed = true
            let pending = waiters
            waiters.removeAll()
            activeCallers = 0
            lock.unlock()
            activeTask?.cancel()
            if !wasCompleted {
                for waiter in pending {
                    waiter.continuation.resume(returning: nil)
                }
            }
        }

        func wait() async -> Value? {
            let waiterId = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<Value?, Never>) in
                    lock.lock()
                    if completed {
                        let val = result
                        activeCallers = max(0, activeCallers - 1)
                        lock.unlock()
                        cont.resume(returning: val)
                        return
                    }
                    if cancelledWaiterIds.remove(waiterId) != nil || Task.isCancelled {
                        activeCallers = max(0, activeCallers - 1)
                        var taskToCancel: Task<Void, Never>?
                        if activeCallers == 0 {
                            abandoned = true
                            taskToCancel = task
                            task = nil
                        }
                        lock.unlock()
                        taskToCancel?.cancel()
                        cont.resume(returning: nil)
                        return
                    }
                    waiters.append((waiterId, cont))
                    lock.unlock()
                }
            } onCancel: {
                self.cancelWaiter(id: waiterId)
            }
        }

        private func cancelWaiter(id: UUID) {
            lock.lock()
            if let idx = waiters.firstIndex(where: { $0.id == id }) {
                let removed = waiters.remove(at: idx)
                activeCallers = max(0, activeCallers - 1)
                var taskToCancel: Task<Void, Never>?
                if activeCallers == 0 && !completed {
                    abandoned = true
                    taskToCancel = task
                    task = nil
                }
                lock.unlock()
                removed.continuation.resume(returning: nil)
                taskToCancel?.cancel()
                return
            }
            if !completed {
                cancelledWaiterIds.insert(id)
            }
            lock.unlock()
        }
    }

    private let lock = NSLock()
    private var apiCircuitOpenUntil: Date?
    private var imageCircuitOpenUntil: Date?
    private var lastApiSuccessAt: Date?
    private var _overrideApiMirror: String?
    private var _overrideImageMirror: String?
    private var _supportsReadOnlyFallback: Bool = true
    private var imagesJsonCache: [String: CachedImagesJsonEntry] = [:]
    private var imagesJsonCacheOrder: [String] = []
    private var inFlightImagesTasks: [String: CoalescedTaskEntry<Data>] = [:]

    private let dohResolver: DohResolver
    private let allowDohFallbackWithCustomProtocol: Bool
    private let enablePathMonitor: Bool
    private let networkCoordinator: NetworkPathTransitionCoordinator
    private var networkTransitionToken: UUID?
    private var pathMonitor: NWPathMonitor?
    private var pathMonitorStarted = false
    private var lastPathFingerprint: String?
    private let pathMonitorQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.tmdb.pathmonitor",
        qos: .utility
    )

    public init(
        dohResolver: DohResolver = .shared,
        enablePathMonitor: Bool = true,
        allowDohFallbackWithCustomProtocol: Bool = false,
        networkCoordinator: NetworkPathTransitionCoordinator = .shared
    ) {
        self.dohResolver = dohResolver
        self.enablePathMonitor = enablePathMonitor
        self.allowDohFallbackWithCustomProtocol = allowDohFallbackWithCustomProtocol
        self.networkCoordinator = networkCoordinator
        self.networkTransitionToken = networkCoordinator.registerTransitionHandler { [weak self] _ in
            self?.resetCircuitBreakers()
        }
    }

    deinit {
        if let token = networkTransitionToken {
            networkCoordinator.unregisterTransitionHandler(token)
        }
        lock.lock()
        let monitor = pathMonitor
        pathMonitor = nil
        let imageEntries = Array(inFlightImagesTasks.values)
        inFlightImagesTasks.removeAll()
        lock.unlock()
        monitor?.cancel()
        for entry in imageEntries {
            entry.cancelAll()
        }
    }

    // MARK: - Runtime / Testing Mirror Overrides

    public var overrideApiMirror: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _overrideApiMirror
        }
        set {
            let entriesToCancel: [CoalescedTaskEntry<Data>]
            lock.lock()
            _overrideApiMirror = newValue
            imagesJsonCache.removeAll()
            imagesJsonCacheOrder.removeAll()
            entriesToCancel = Array(inFlightImagesTasks.values)
            inFlightImagesTasks.removeAll()
            lock.unlock()
            for entry in entriesToCancel {
                entry.cancelAll()
            }
        }
    }

    public var overrideImageMirror: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _overrideImageMirror
        }
        set {
            let entriesToCancel: [CoalescedTaskEntry<Data>]
            lock.lock()
            _overrideImageMirror = newValue
            imagesJsonCache.removeAll()
            imagesJsonCacheOrder.removeAll()
            entriesToCancel = Array(inFlightImagesTasks.values)
            inFlightImagesTasks.removeAll()
            lock.unlock()
            for entry in entriesToCancel {
                entry.cancelAll()
            }
        }
    }

    public func setMirrorOverrides(apiMirror: String? = nil, imageMirror: String? = nil) {
        let entriesToCancel: [CoalescedTaskEntry<Data>]
        lock.lock()
        _overrideApiMirror = apiMirror
        _overrideImageMirror = imageMirror
        imagesJsonCache.removeAll()
        imagesJsonCacheOrder.removeAll()
        entriesToCancel = Array(inFlightImagesTasks.values)
        inFlightImagesTasks.removeAll()
        lock.unlock()
        for entry in entriesToCancel {
            entry.cancelAll()
        }
    }

    public func clearMirrorOverrides() {
        let entriesToCancel: [CoalescedTaskEntry<Data>]
        lock.lock()
        _overrideApiMirror = nil
        _overrideImageMirror = nil
        imagesJsonCache.removeAll()
        imagesJsonCacheOrder.removeAll()
        entriesToCancel = Array(inFlightImagesTasks.values)
        inFlightImagesTasks.removeAll()
        lock.unlock()
        for entry in entriesToCancel {
            entry.cancelAll()
        }
    }

    /// Enables the built-in read-only `www.themoviedb.org` public web fallback channel when no
    /// `tmdbApiKey` is configured (and no custom API mirror returned data). Defaults to `true`;
    /// can be disabled for deterministic unit testing.
    public var supportsReadOnlyFallback: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _supportsReadOnlyFallback
        }
        set {
            lock.lock()
            _supportsReadOnlyFallback = newValue
            lock.unlock()
        }
    }

    /// Returns `true` when `apiKey` is a TMDB v4 Read Access Token (length >= 64) that must be
    /// sent via `Authorization: Bearer <token>` instead of a v3 `api_key=` query parameter.
    public static func isV4BearerToken(_ apiKey: String) -> Bool {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines).count >= 64
    }

    // MARK: - Mirror & URL Resolution

    public func effectiveApiBaseUrl(storage: IOSStorageManager = .shared) -> String {
        let raw: String
        lock.lock()
        if let override = _overrideApiMirror {
            raw = override
            lock.unlock()
        } else {
            lock.unlock()
            raw = storage.tmdbApiMirror()
        }
        let normalized = Self.normalizeMirrorBaseUrl(raw, officialBase: Self.officialApiBaseUrl)
        return normalized.isEmpty ? Self.officialApiBaseUrl : normalized
    }

    public func effectiveImageBaseUrl(storage: IOSStorageManager = .shared) -> String {
        let raw: String
        lock.lock()
        if let override = _overrideImageMirror {
            raw = override
            lock.unlock()
        } else {
            lock.unlock()
            raw = storage.tmdbImageMirror()
        }
        let normalized = Self.normalizeMirrorBaseUrl(raw, officialBase: Self.officialImageBaseUrl)
        return normalized.isEmpty ? Self.officialImageBaseUrl : normalized
    }

    public func hasCustomApiMirror(storage: IOSStorageManager = .shared) -> Bool {
        effectiveApiBaseUrl(storage: storage).lowercased() != Self.officialApiBaseUrl
    }

    public func hasCustomImageMirror(storage: IOSStorageManager = .shared) -> Bool {
        effectiveImageBaseUrl(storage: storage).lowercased() != Self.officialImageBaseUrl
    }

    /// Rewrites any `image.tmdb.org/t/p/<size>/...` (including `/original/`) to
    /// `/t/p/<preferredSize>/...` and swaps the origin to the configured `tmdbImageMirror` if present.
    /// Non-TMDB URLs are returned unchanged.
    public func normalizeTmdbImageUrl(
        _ rawUrl: String,
        preferredSize: TmdbImageSize,
        storage: IOSStorageManager = .shared
    ) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let candidate = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
        guard let comps = URLComponents(string: candidate),
              let host = comps.host?.lowercased(),
              !host.isEmpty
        else {
            return trimmed
        }

        let imageBase = effectiveImageBaseUrl(storage: storage)
        let mirrorHost = URLComponents(string: imageBase)?.host?.lowercased() ?? ""
        let isOfficialTmdbImageHost = (host == TmdbHostKind.image.officialHost)
            || (host == Self.officialImageBackupHost && comps.path.contains("/t/p/"))
            || (host == Self.officialWebHost && comps.path.contains("/t/p/"))
        let isConfiguredMirrorHost = !mirrorHost.isEmpty
            && mirrorHost != TmdbHostKind.image.officialHost
            && host == mirrorHost
            && comps.path.contains("/t/p/")

        guard isOfficialTmdbImageHost || isConfiguredMirrorHost else {
            return trimmed
        }

        let path = comps.path
        let querySuffix: String
        if let encodedQuery = comps.percentEncodedQuery, !encodedQuery.isEmpty {
            querySuffix = "?\(encodedQuery)"
        } else {
            querySuffix = ""
        }

        if let tpRange = path.range(of: "/t/p/") {
            let afterTp = path[tpRange.upperBound...]
            if let slashIdx = afterTp.firstIndex(of: "/") {
                let filePart = afterTp[afterTp.index(after: slashIdx)...]
                if !filePart.isEmpty {
                    return "\(imageBase)/t/p/\(preferredSize.rawValue)/\(filePart)\(querySuffix)"
                }
            }
        }

        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return "\(imageBase)\(normalizedPath)\(querySuffix)"
    }

    /// Rewrites an `api.themoviedb.org` URL onto the configured custom `tmdbApiMirror` when set.
    public func rewriteApiUrl(_ rawUrl: String, storage: IOSStorageManager = .shared) -> URL? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let comps = URLComponents(string: trimmed),
              let host = comps.host?.lowercased()
        else {
            return URL(string: trimmed)
        }

        guard host == TmdbHostKind.api.officialHost, hasCustomApiMirror(storage: storage) else {
            return URL(string: trimmed)
        }

        let base = effectiveApiBaseUrl(storage: storage)
        let encodedPath = comps.percentEncodedPath
        let normalizedPath = encodedPath.isEmpty
            ? ""
            : (encodedPath.hasPrefix("/") ? encodedPath : "/\(encodedPath)")
        let querySuffix: String
        if let encodedQuery = comps.percentEncodedQuery, !encodedQuery.isEmpty {
            querySuffix = "?\(encodedQuery)"
        } else {
            querySuffix = ""
        }
        return URL(string: "\(base)\(normalizedPath)\(querySuffix)")
    }

    // MARK: - Circuit Breaker State

    public func isCircuitOpen(for host: TmdbHostKind, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        switch host {
        case .api:
            guard let until = apiCircuitOpenUntil else { return false }
            if now < until { return true }
            apiCircuitOpenUntil = nil
            return false
        case .image:
            guard let until = imageCircuitOpenUntil else { return false }
            if now < until { return true }
            imageCircuitOpenUntil = nil
            return false
        }
    }

    public func canAttemptDirect(host: TmdbHostKind, now: Date = Date()) -> Bool {
        !isCircuitOpen(for: host, now: now)
    }

    public func canAttemptApi(storage: IOSStorageManager = .shared, now: Date = Date()) -> Bool {
        hasCustomApiMirror(storage: storage) || canAttemptDirect(host: .api, now: now)
    }

    public func isImageLikelyReachable(storage: IOSStorageManager = .shared, now: Date = Date()) -> Bool {
        hasCustomImageMirror(storage: storage) || canAttemptDirect(host: .image, now: now)
    }

    public func hasRecentApiSuccess(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let ts = lastApiSuccessAt else { return false }
        let elapsed = now.timeIntervalSince(ts)
        return elapsed >= 0 && elapsed <= Self.recentApiSuccessWindowSeconds
    }

    private static func isReachableHttpClientStatus(_ statusCode: Int) -> Bool {
        (400..<500).contains(statusCode) && statusCode != 408 && statusCode != 429
    }

    private struct ApiFallbackOutcome: Sendable {
        let data: Data?
        let sawReachableClientStatus: Bool
    }

    private struct ImageFallbackOutcome: @unchecked Sendable {
        let response: (Data, URLResponse)?
        let sawReachableClientStatus: Bool
    }

    public func recordFailure(for host: TmdbHostKind, now: Date = Date()) {
        let openUntil = now.addingTimeInterval(Self.circuitBreakerDurationSeconds)
        lock.lock()
        switch host {
        case .api:
            apiCircuitOpenUntil = openUntil
        case .image:
            imageCircuitOpenUntil = openUntil
        }
        lock.unlock()
        ensurePathMonitorStarted()
    }

    public func recordSuccess(for host: TmdbHostKind) {
        let now = Date()
        lock.lock()
        switch host {
        case .api:
            apiCircuitOpenUntil = nil
            lastApiSuccessAt = now
        case .image:
            imageCircuitOpenUntil = nil
        }
        lock.unlock()
    }

    public func resetCircuitBreakers() {
        let imageEntriesToCancel: [CoalescedTaskEntry<Data>]
        lock.lock()
        apiCircuitOpenUntil = nil
        imageCircuitOpenUntil = nil
        lastApiSuccessAt = nil
        imagesJsonCache.removeAll()
        imagesJsonCacheOrder.removeAll()
        imageEntriesToCancel = Array(inFlightImagesTasks.values)
        inFlightImagesTasks.removeAll()
        lock.unlock()
        for entry in imageEntriesToCancel {
            entry.cancelAll()
        }
    }

    // MARK: - Coordinated API & Image Fetches

    /// Fetches TMDB API JSON payload with custom mirror routing, 2.6s direct fetch, DoH direct-IP +
    /// official `api.tmdb.org` backup-domain fallback before tripping the 2-minute `.api` circuit breaker,
    /// and 0ms short-circuit when the `.api` circuit is already open.
    public func fetchApiData(
        urlString: String,
        session: URLSession,
        storage: IOSStorageManager = .shared
    ) async -> Data? {
        await fetchApiData(
            urlString: urlString,
            bearerToken: nil,
            session: session,
            storage: storage
        )
    }

    /// Fetches TMDB API JSON payload with optional v4 `Authorization: Bearer <token>` header,
    /// custom mirror routing, 2.6s direct fetch, and DoH direct-IP + `api.tmdb.org` backup recovery.
    public func fetchApiData(
        urlString: String,
        bearerToken: String?,
        session: URLSession,
        storage: IOSStorageManager = .shared
    ) async -> Data? {
        if Task.isCancelled { return nil }

        let trimmedBearer = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let customMirror = hasCustomApiMirror(storage: storage)
        if customMirror {
            guard let mirrorUrl = rewriteApiUrl(urlString, storage: storage) else {
                return nil
            }
            var req = URLRequest(
                url: mirrorUrl,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: Self.customMirrorTimeoutSeconds
            )
            req.httpMethod = "GET"
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if !trimmedBearer.isEmpty {
                req.setValue("Bearer \(trimmedBearer)", forHTTPHeaderField: "Authorization")
            }

            do {
                let (data, resp) = try await Self.performTimedRequest(
                    req,
                    session: session,
                    timeoutSeconds: Self.customMirrorTimeoutSeconds
                )
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    return data
                }
                return nil
            } catch {
                return nil
            }
        }

        guard canAttemptDirect(host: .api) else {
            return nil
        }
        ensurePathMonitorStarted()

        guard let directUrl = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        let vpnActive = networkCoordinator.isVpnOrProxyActive
        let probeTimeout = vpnActive ? Self.directProbeTimeoutSeconds : Self.noVpnDirectProbeTimeoutSeconds
        let directStart = CFAbsoluteTimeGetCurrent()
        var req = URLRequest(
            url: directUrl,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: probeTimeout
        )
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !trimmedBearer.isEmpty {
            req.setValue("Bearer \(trimmedBearer)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, resp) = try await Self.performTimedRequest(
                req,
                session: session,
                timeoutSeconds: probeTimeout
            )
            if let http = resp as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    recordSuccess(for: .api)
                    return data
                }
                // Server responded (e.g. 401/404): network is reachable, do not trip breaker.
                return nil
            }
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            if Task.isCancelled { return nil }

            let directElapsed = CFAbsoluteTimeGetCurrent() - directStart
            let allowSecondaryDoh = vpnActive || allowDohFallbackWithCustomProtocol
            let canUseDoh = allowSecondaryDoh && shouldAttemptDohFallback(for: session)
            let directHost = directUrl.host?.lowercased() ?? ""
            // When VPN is OFF: if the primary probe actually hung until ~0.9s, trip the breaker
            // immediately without stalling further; if it failed fast (<0.75s, e.g. instant RST or
            // offline mock), allow `api.tmdb.org` strictly within the remaining 0.9s budget.
            let remainingNoVpnBudget = probeTimeout - directElapsed
            let canTryBackupApi: Bool = (directHost == TmdbHostKind.api.officialHost)
                && (vpnActive || allowDohFallbackWithCustomProtocol || remainingNoVpnBudget >= 0.2)
            let backupUrl: URL? = canTryBackupApi ? Self.makeBackupApiUrl(from: directUrl) : nil
            let backupTimeout = vpnActive
                ? Self.directProbeTimeoutSeconds
                : max(0.2, min(probeTimeout, remainingNoVpnBudget))
            let eligible = Self.isFallbackEligibleError(error) || allowDohFallbackWithCustomProtocol

            var sawReachableApiClientStatus = false
            if eligible && (canUseDoh || backupUrl != nil) {
                let directRequest = req
                let bearerForBackup = trimmedBearer
                let (recoveredData, sawClientStatus): (Data?, Bool) = await withTaskGroup(of: ApiFallbackOutcome.self) { group in
                    if canUseDoh && !directHost.isEmpty {
                        group.addTask { [self] in
                            guard let (fallbackData, fallbackHttp) = await self.fetchViaDohFallback(
                                request: directRequest,
                                host: directHost,
                                connectTimeoutSeconds: Self.dohFallbackTimeoutSeconds
                            ) else {
                                return ApiFallbackOutcome(data: nil, sawReachableClientStatus: false)
                            }
                            if (200...299).contains(fallbackHttp.statusCode) {
                                return ApiFallbackOutcome(data: fallbackData, sawReachableClientStatus: false)
                            }
                            return ApiFallbackOutcome(
                                data: nil,
                                sawReachableClientStatus: Self.isReachableHttpClientStatus(fallbackHttp.statusCode)
                            )
                        }
                    }

                    if let backupUrl = backupUrl {
                        group.addTask { [self] in
                            var backupReq = URLRequest(
                                url: backupUrl,
                                cachePolicy: .reloadIgnoringLocalCacheData,
                                timeoutInterval: backupTimeout
                            )
                            backupReq.httpMethod = "GET"
                            backupReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                            backupReq.setValue("application/json", forHTTPHeaderField: "Accept")
                            if !bearerForBackup.isEmpty {
                                backupReq.setValue("Bearer \(bearerForBackup)", forHTTPHeaderField: "Authorization")
                            }

                            do {
                                let (backupData, backupResp) = try await Self.performTimedRequest(
                                    backupReq,
                                    session: session,
                                    timeoutSeconds: backupTimeout
                                )
                                if let http = backupResp as? HTTPURLResponse {
                                    if (200...299).contains(http.statusCode) {
                                        return ApiFallbackOutcome(data: backupData, sawReachableClientStatus: false)
                                    }
                                    return ApiFallbackOutcome(
                                        data: nil,
                                        sawReachableClientStatus: Self.isReachableHttpClientStatus(http.statusCode)
                                    )
                                }
                                return ApiFallbackOutcome(data: nil, sawReachableClientStatus: false)
                            } catch is CancellationError {
                                return ApiFallbackOutcome(data: nil, sawReachableClientStatus: false)
                            } catch {
                                guard !Task.isCancelled, canUseDoh else {
                                    return ApiFallbackOutcome(data: nil, sawReachableClientStatus: false)
                                }
                                guard let (dohBackupData, dohBackupHttp) = await self.fetchViaDohFallback(
                                    request: backupReq,
                                    host: Self.officialApiBackupHost,
                                    connectTimeoutSeconds: Self.dohFallbackTimeoutSeconds
                                ) else {
                                    return ApiFallbackOutcome(data: nil, sawReachableClientStatus: false)
                                }
                                if (200...299).contains(dohBackupHttp.statusCode) {
                                    return ApiFallbackOutcome(data: dohBackupData, sawReachableClientStatus: false)
                                }
                                return ApiFallbackOutcome(
                                    data: nil,
                                    sawReachableClientStatus: Self.isReachableHttpClientStatus(dohBackupHttp.statusCode)
                                )
                            }
                        }
                    }

                    var sawClient = false
                    while let outcome = await group.next() {
                        if let validData = outcome.data {
                            group.cancelAll()
                            return (validData, false)
                        }
                        if outcome.sawReachableClientStatus {
                            sawClient = true
                        }
                    }
                    return (nil, sawClient)
                }

                sawReachableApiClientStatus = sawClientStatus
                if let recoveredData = recoveredData {
                    recordSuccess(for: .api)
                    return recoveredData
                }
            }

            if !sawReachableApiClientStatus && !Task.isCancelled {
                recordFailure(for: .api)
            }
            return nil
        }
    }

    /// Fetches a TMDB image after normalizing it to `preferredSize` and swapping to any configured
    /// custom image mirror, applying a 0.9s fast probe when VPN is inactive with no recent API
    /// reachability (or 2.6s direct fetch + concurrent `media.themoviedb.org` / DoH recovery while
    /// VPN is active, `.api` succeeded recently such as inside LiveContainer/transparent router VPN,
    /// or direct transport failed fast within budget). HTTP 4xx client responses (e.g. 400/404)
    /// prove CDN reachability and NEVER trip the `.image` circuit breaker.
    public func fetchImageData(
        rawUrl: String,
        preferredSize: TmdbImageSize,
        session: URLSession,
        storage: IOSStorageManager = .shared
    ) async -> (Data, URLResponse)? {
        if Task.isCancelled { return nil }

        let normalized = normalizeTmdbImageUrl(rawUrl, preferredSize: preferredSize, storage: storage)
        guard let url = URL(string: normalized),
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            return nil
        }

        let customMirror = hasCustomImageMirror(storage: storage)
        let mirrorBase = effectiveImageBaseUrl(storage: storage).lowercased()
        let isUsingCustomMirror = customMirror && normalized.lowercased().hasPrefix(mirrorBase)
        let isOfficialImageHost = host == TmdbHostKind.image.officialHost

        if isUsingCustomMirror {
            var req = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: Self.customMirrorTimeoutSeconds
            )
            req.httpMethod = "GET"
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
            do {
                let (data, resp) = try await Self.performTimedRequest(
                    req,
                    session: session,
                    timeoutSeconds: Self.customMirrorTimeoutSeconds
                )
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty {
                    return (data, resp)
                }
            } catch {
                return nil
            }
            return nil
        }

        if isOfficialImageHost {
            guard canAttemptDirect(host: .image) else {
                return nil
            }
            ensurePathMonitorStarted()

            let vpnActive = networkCoordinator.isVpnOrProxyActive
            let recentApiSuccess = hasRecentApiSuccess()
            let probeTimeout = (vpnActive || recentApiSuccess)
                ? Self.directProbeTimeoutSeconds
                : Self.noVpnDirectProbeTimeoutSeconds
            let directStart = CFAbsoluteTimeGetCurrent()
            var req = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: probeTimeout
            )
            req.httpMethod = "GET"
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")

            do {
                let (data, resp) = try await Self.performTimedRequest(
                    req,
                    session: session,
                    timeoutSeconds: probeTimeout
                )
                if let http = resp as? HTTPURLResponse {
                    if (200...299).contains(http.statusCode), !data.isEmpty {
                        recordSuccess(for: .image)
                        return (data, resp)
                    }
                    // HTTP 400/404 (and other non-timeout server responses) prove the image CDN
                    // is reachable over the network; return nil WITHOUT tripping `.image` breaker.
                    return nil
                }
                return nil
            } catch is CancellationError {
                return nil
            } catch {
                if Task.isCancelled { return nil }

                let directElapsed = CFAbsoluteTimeGetCurrent() - directStart
                let remainingNoVpnBudget = probeTimeout - directElapsed
                // Allow concurrent `media.themoviedb.org` + DoH fallback whenever:
                // 1) VPN/proxy is active, OR
                // 2) `.api` succeeded recently (LiveContainer / transparent router VPN where
                //    `isVpnOrProxyActive` reads false), OR
                // 3) Direct probe failed fast with a network/DNS/TLS error leaving >= 0.25s budget
                //    (whereas a slow blackholed hang with VPN off & no API success trips breaker in ~0.9s).
                let allowSecondaryFallback = vpnActive
                    || recentApiSuccess
                    || allowDohFallbackWithCustomProtocol
                    || remainingNoVpnBudget >= 0.25
                let canUseDoh = allowSecondaryFallback && shouldAttemptDohFallback(for: session)
                let backupImageUrl = allowSecondaryFallback ? Self.makeBackupImageUrl(from: url) : nil
                let backupTimeout: TimeInterval = (vpnActive || recentApiSuccess)
                    ? Self.directProbeTimeoutSeconds
                    : max(0.25, min(Self.directProbeTimeoutSeconds, remainingNoVpnBudget))
                let dohTimeout: TimeInterval = (vpnActive || recentApiSuccess)
                    ? Self.dohFallbackTimeoutSeconds
                    : max(0.25, min(Self.dohFallbackTimeoutSeconds, remainingNoVpnBudget))
                let eligible = Self.isFallbackEligibleError(error) || allowDohFallbackWithCustomProtocol

                var sawReachableHttpClientStatus = false
                if eligible && (canUseDoh || backupImageUrl != nil) {
                    let directRequest = req
                    let (recovered, sawClientStatus): ((Data, URLResponse)?, Bool) = await withTaskGroup(
                        of: ImageFallbackOutcome.self
                    ) { group in
                        if canUseDoh {
                            group.addTask { [self] in
                                guard let (fallbackData, fallbackHttp) = await self.fetchViaDohFallback(
                                    request: directRequest,
                                    host: TmdbHostKind.image.officialHost,
                                    connectTimeoutSeconds: dohTimeout
                                ) else {
                                    return ImageFallbackOutcome(response: nil, sawReachableClientStatus: false)
                                }
                                if (200...299).contains(fallbackHttp.statusCode), !fallbackData.isEmpty {
                                    return ImageFallbackOutcome(
                                        response: (fallbackData, fallbackHttp as URLResponse),
                                        sawReachableClientStatus: false
                                    )
                                }
                                return ImageFallbackOutcome(
                                    response: nil,
                                    sawReachableClientStatus: Self.isReachableHttpClientStatus(fallbackHttp.statusCode)
                                )
                            }
                        }

                        if let backupImageUrl = backupImageUrl {
                            group.addTask { [self] in
                                var backupReq = URLRequest(
                                    url: backupImageUrl,
                                    cachePolicy: .reloadIgnoringLocalCacheData,
                                    timeoutInterval: backupTimeout
                                )
                                backupReq.httpMethod = "GET"
                                backupReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                                backupReq.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")

                                do {
                                    let (backupData, backupResp) = try await Self.performTimedRequest(
                                        backupReq,
                                        session: session,
                                        timeoutSeconds: backupTimeout
                                    )
                                    if let http = backupResp as? HTTPURLResponse {
                                        if (200...299).contains(http.statusCode), !backupData.isEmpty {
                                            return ImageFallbackOutcome(
                                                response: (backupData, backupResp),
                                                sawReachableClientStatus: false
                                            )
                                        }
                                        return ImageFallbackOutcome(
                                            response: nil,
                                            sawReachableClientStatus: Self.isReachableHttpClientStatus(http.statusCode)
                                        )
                                    }
                                    return ImageFallbackOutcome(response: nil, sawReachableClientStatus: false)
                                } catch is CancellationError {
                                    return ImageFallbackOutcome(response: nil, sawReachableClientStatus: false)
                                } catch {
                                    guard !Task.isCancelled, canUseDoh else {
                                        return ImageFallbackOutcome(response: nil, sawReachableClientStatus: false)
                                    }
                                    guard let (dohData, dohHttp) = await self.fetchViaDohFallback(
                                        request: backupReq,
                                        host: Self.officialImageBackupHost,
                                        connectTimeoutSeconds: dohTimeout
                                    ) else {
                                        return ImageFallbackOutcome(response: nil, sawReachableClientStatus: false)
                                    }
                                    if (200...299).contains(dohHttp.statusCode), !dohData.isEmpty {
                                        return ImageFallbackOutcome(
                                            response: (dohData, dohHttp as URLResponse),
                                            sawReachableClientStatus: false
                                        )
                                    }
                                    return ImageFallbackOutcome(
                                        response: nil,
                                        sawReachableClientStatus: Self.isReachableHttpClientStatus(dohHttp.statusCode)
                                    )
                                }
                            }
                        }

                        var sawClient = false
                        while let outcome = await group.next() {
                            if let valid = outcome.response {
                                group.cancelAll()
                                return (valid, false)
                            }
                            if outcome.sawReachableClientStatus {
                                sawClient = true
                            }
                        }
                        return (nil, sawClient)
                    }

                    sawReachableHttpClientStatus = sawClientStatus
                    if let recovered = recovered {
                        recordSuccess(for: .image)
                        return recovered
                    }
                }

                if !sawReachableHttpClientStatus && !Task.isCancelled {
                    recordFailure(for: .image)
                }
                return nil
            }
        }

        // Non-TMDB image URL fallback
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6.0)
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await Self.performTimedRequest(req, session: session, timeoutSeconds: 6.0)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty {
                return (data, resp)
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: - Shared TMDB `/images` Cache & Clean Textless Key-Art Selection

    /// Strips trailing season / installment suffixes (`第二季`, `第2部`, `Season 2`, `S2`, etc.)
    /// to derive the parent series title for TMDB fallback lookup. Returns `nil` if no suffix matched.
    public static func stripSeasonSuffix(from title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidate = trimmed
        var strippedAny = false
        for regex in seasonSuffixRegexes {
            let range = NSRange(candidate.startIndex..., in: candidate)
            if let match = regex.firstMatch(in: candidate, options: [], range: range),
               let swiftRange = Range(match.range, in: candidate)
            {
                let updated = String(candidate[..<swiftRange.lowerBound])
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—_:：·")))
                if !updated.isEmpty && updated != candidate {
                    candidate = updated
                    strippedAny = true
                    break
                }
            }
        }
        guard strippedAny, !candidate.isEmpty, candidate != trimmed else {
            return nil
        }
        return candidate
    }

    /// Fetches and caches TMDB `/3/search/multi` + `/3/{movie|tv}/{id}/images` JSON once across
    /// both ClearLogo (`logos[]`) and Clean Textless Key-Art (`posters[]` / `backdrops[]`) callers,
    /// supporting:
    /// - User-configured v3 `api_key` or v4 Bearer token (`length >= 64`)
    /// - Keyless custom reverse-proxy mirrors (`tmdbApiKey.isEmpty && hasCustomApiMirror`)
    /// - Built-in read-only `www.themoviedb.org` web fallback when `tmdbApiKey.isEmpty`
    /// with 64-entry 15-minute bounded LRU memory caching, in-flight coalescing, origin metadata
    /// propagation (`_marco_original_language`, `_marco_origin_country`, `_marco_original_title`),
    /// and season-suffix fallback.
    public func fetchSharedImagesJson(
        title: String,
        year: String? = nil,
        apiKey: String,
        session: URLSession,
        storage: IOSStorageManager = .shared
    ) async -> [String: Any]? {
        await fetchSharedImagesJsonInternal(
            title: title,
            year: year,
            apiKey: apiKey,
            session: session,
            storage: storage,
            includeImageLanguage: Self.sharedIncludeImageLanguage
        )
    }

    /// Built-in read-only public `www.themoviedb.org` web fallback channel:
    /// - Step 1: Searches `www.themoviedb.org/search?query=<title>` with `Accept-Language: zh-CN,zh;q=0.9,en;q=0.8`
    ///   and picks the best `/movie/<id>` or `/tv/<id>` match (with DoH direct-IP recovery on direct failure).
    /// - Step 2: Fetches `/images/logos` (and `/images/posters` + `/images/backdrops` when `includePosters == true`),
    ///   parses official `/t/p/original/<file_path>` entries and language badges (`zh`, `en`, `No Language` -> `NSNull()`),
    ///   synthesizing standard TMDB `/images` JSON (`{"logos": [...], "posters": [...], "backdrops": [...]}`) into `imagesJsonCache`.
    public func fetchReadOnlyTmdbWebImagesJson(
        title: String,
        year: String? = nil,
        includePosters: Bool = true,
        session: URLSession
    ) async -> [String: Any]? {
        if Task.isCancelled { return nil }
        guard supportsReadOnlyFallback,
              canAttemptDirect(host: .api)
        else {
            return nil
        }

        let cleaned = EpisodeScraperService.cleanSeriesTitle(title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleaned.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        guard !effectiveTitle.isEmpty else { return nil }

        let normTitleRaw = CuratedDiscoveryService.normalizeMatchKey(effectiveTitle)
        let normTitle = normTitleRaw.isEmpty ? effectiveTitle.lowercased() : normTitleRaw
        let yearKey = Self.extractFourDigitYear(year).map(String.init) ?? ""
        let cacheKey = "\(Self.officialApiBaseUrl)|web-readonly|\(normTitle)|\(yearKey)"

        if let cachedData = readSharedImagesCache(forKey: cacheKey),
           let cachedRoot = (try? JSONSerialization.jsonObject(with: cachedData)) as? [String: Any]
        {
            if !includePosters
                || !((cachedRoot["posters"] as? [[String: Any]]) ?? []).isEmpty
                || !((cachedRoot["backdrops"] as? [[String: Any]]) ?? []).isEmpty
            {
                return cachedRoot
            }
        }

        let sharedEntry: CoalescedTaskEntry<Data>
        let shouldStart: Bool
        lock.lock()
        if let existing = inFlightImagesTasks[cacheKey], existing.tryJoin() {
            sharedEntry = existing
            shouldStart = false
        } else {
            let newEntry = CoalescedTaskEntry<Data>()
            inFlightImagesTasks[cacheKey] = newEntry
            sharedEntry = newEntry
            shouldStart = true
        }
        lock.unlock()

        if shouldStart {
            sharedEntry.start { [weak self] in
                guard let self = self else { return nil }
                defer { self.removeInFlightImagesTask(forKey: cacheKey, entry: sharedEntry) }
                let resolved = await self.performWithSeasonFallback(
                    effectiveTitle: effectiveTitle,
                    year: year
                ) { queryTitle, queryYear in
                    await self.performReadOnlyWebSearchAndFetchImages(
                        queryTitle: queryTitle,
                        year: queryYear,
                        includePosters: includePosters,
                        session: session
                    )
                }
                guard let dataToStore = resolved else { return nil }
                self.writeSharedImagesCache(dataToStore, forKey: cacheKey)
                return dataToStore
            }
        }

        let resolvedData = await sharedEntry.wait()
        guard !Task.isCancelled, let data = resolvedData else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func fetchSharedImagesJsonInternal(
        title: String,
        year: String?,
        apiKey: String,
        session: URLSession,
        storage: IOSStorageManager,
        includeImageLanguage: String
    ) async -> [String: Any]? {
        if Task.isCancelled { return nil }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomMirror = hasCustomApiMirror(storage: storage)
        let allowReadOnly = supportsReadOnlyFallback

        guard canAttemptApi(storage: storage) else {
            return nil
        }
        if trimmedKey.isEmpty && !hasCustomMirror && !allowReadOnly {
            return nil
        }

        let cleaned = EpisodeScraperService.cleanSeriesTitle(title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleaned.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        guard !effectiveTitle.isEmpty else { return nil }

        let normTitleRaw = CuratedDiscoveryService.normalizeMatchKey(effectiveTitle)
        let normTitle = normTitleRaw.isEmpty ? effectiveTitle.lowercased() : normTitleRaw
        let yearKey = Self.extractFourDigitYear(year).map(String.init) ?? ""
        let apiBase = effectiveApiBaseUrl(storage: storage).lowercased()
        let modeTag: String
        if !trimmedKey.isEmpty {
            modeTag = "api"
        } else if hasCustomMirror {
            modeTag = "keyless-mirror"
        } else {
            modeTag = "web-readonly"
        }
        let cacheKey = "\(apiBase)|\(modeTag)|\(normTitle)|\(yearKey)"

        if let cachedData = readSharedImagesCache(forKey: cacheKey) {
            return (try? JSONSerialization.jsonObject(with: cachedData)) as? [String: Any]
        }

        let sharedEntry: CoalescedTaskEntry<Data>
        let shouldStart: Bool
        lock.lock()
        if let existing = inFlightImagesTasks[cacheKey], existing.tryJoin() {
            sharedEntry = existing
            shouldStart = false
        } else {
            let newEntry = CoalescedTaskEntry<Data>()
            inFlightImagesTasks[cacheKey] = newEntry
            sharedEntry = newEntry
            shouldStart = true
        }
        lock.unlock()

        if shouldStart {
            sharedEntry.start { [weak self] in
                guard let self = self else { return nil }
                defer { self.removeInFlightImagesTask(forKey: cacheKey, entry: sharedEntry) }

                var finalData: Data?
                if !trimmedKey.isEmpty {
                    finalData = await self.performWithSeasonFallback(
                        effectiveTitle: effectiveTitle,
                        year: year
                    ) { queryTitle, queryYear in
                        await self.performSearchAndFetchImages(
                            queryTitle: queryTitle,
                            year: queryYear,
                            apiKey: trimmedKey,
                            session: session,
                            storage: storage,
                            includeImageLanguage: includeImageLanguage
                        )
                    }
                } else if hasCustomMirror {
                    // Keyless reverse-proxy mirror path (server injects API key)
                    finalData = await self.performWithSeasonFallback(
                        effectiveTitle: effectiveTitle,
                        year: year
                    ) { queryTitle, queryYear in
                        await self.performSearchAndFetchImages(
                            queryTitle: queryTitle,
                            year: queryYear,
                            apiKey: "",
                            session: session,
                            storage: storage,
                            includeImageLanguage: includeImageLanguage
                        )
                    }
                    // If keyless custom mirror returned no data, fall back to built-in read-only web channel
                    if finalData == nil,
                       !Task.isCancelled,
                       self.supportsReadOnlyFallback,
                       self.canAttemptDirect(host: .api)
                    {
                        finalData = await self.performWithSeasonFallback(
                            effectiveTitle: effectiveTitle,
                            year: year
                        ) { queryTitle, queryYear in
                            await self.performReadOnlyWebSearchAndFetchImages(
                                queryTitle: queryTitle,
                                year: queryYear,
                                includePosters: true,
                                session: session
                            )
                        }
                    }
                } else if self.supportsReadOnlyFallback && self.canAttemptDirect(host: .api) {
                    finalData = await self.performWithSeasonFallback(
                        effectiveTitle: effectiveTitle,
                        year: year
                    ) { queryTitle, queryYear in
                        await self.performReadOnlyWebSearchAndFetchImages(
                            queryTitle: queryTitle,
                            year: queryYear,
                            includePosters: true,
                            session: session
                        )
                    }
                }

                guard let dataToStore = finalData else { return nil }
                self.writeSharedImagesCache(dataToStore, forKey: cacheKey)
                return dataToStore
            }
        }

        let resolvedData = await sharedEntry.wait()
        guard !Task.isCancelled, let data = resolvedData else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func performWithSeasonFallback(
        effectiveTitle: String,
        year: String?,
        fetcher: @Sendable (String, String?) async -> Data?
    ) async -> Data? {
        let primaryData = await fetcher(effectiveTitle, year)
        guard !Task.isCancelled else { return nil }

        let primaryRoot = primaryData.flatMap {
            (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
        }
        let primaryLogosEmpty = ((primaryRoot?["logos"] as? [[String: Any]]) ?? []).isEmpty
        let primaryBackdropsEmpty = ((primaryRoot?["backdrops"] as? [[String: Any]]) ?? []).isEmpty

        var finalData: Data? = primaryData

        if (primaryData == nil || primaryLogosEmpty || primaryBackdropsEmpty),
           let parentTitle = Self.stripSeasonSuffix(from: effectiveTitle),
           !Task.isCancelled
        {
            if let parentData = await fetcher(parentTitle, nil) {
                if var mergedRoot = primaryRoot,
                   let parentRoot = (try? JSONSerialization.jsonObject(with: parentData)) as? [String: Any]
                {
                    if primaryLogosEmpty,
                       let parentLogos = parentRoot["logos"] as? [[String: Any]],
                       !parentLogos.isEmpty
                    {
                        mergedRoot["logos"] = parentLogos
                    }
                    if ((mergedRoot["posters"] as? [[String: Any]]) ?? []).isEmpty,
                       let parentPosters = parentRoot["posters"] as? [[String: Any]],
                       !parentPosters.isEmpty
                    {
                        mergedRoot["posters"] = parentPosters
                    }
                    if ((mergedRoot["backdrops"] as? [[String: Any]]) ?? []).isEmpty,
                       let parentBackdrops = parentRoot["backdrops"] as? [[String: Any]],
                       !parentBackdrops.isEmpty
                    {
                        mergedRoot["backdrops"] = parentBackdrops
                    }
                    let curOrigLang = (mergedRoot["_marco_original_language"] as? String) ?? ""
                    if curOrigLang.isEmpty,
                       let parentOrigLang = parentRoot["_marco_original_language"] as? String,
                       !parentOrigLang.isEmpty
                    {
                        mergedRoot["_marco_original_language"] = parentOrigLang
                    }
                    let curCountries = (mergedRoot["_marco_origin_country"] as? [String]) ?? []
                    if curCountries.isEmpty,
                       let parentCountries = parentRoot["_marco_origin_country"] as? [String],
                       !parentCountries.isEmpty
                    {
                        mergedRoot["_marco_origin_country"] = parentCountries
                    }
                    let curOrigTitle = (mergedRoot["_marco_original_title"] as? String) ?? ""
                    if curOrigTitle.isEmpty,
                       let parentOrigTitle = parentRoot["_marco_original_title"] as? String,
                       !parentOrigTitle.isEmpty
                    {
                        mergedRoot["_marco_original_title"] = parentOrigTitle
                    }
                    if let mergedData = try? JSONSerialization.data(withJSONObject: mergedRoot) {
                        finalData = mergedData
                    }
                } else {
                    finalData = parentData
                }
            }
        }
        return finalData
    }

    private func performSearchAndFetchImages(
        queryTitle: String,
        year: String?,
        apiKey: String,
        session: URLSession,
        storage: IOSStorageManager,
        includeImageLanguage: String
    ) async -> Data? {
        guard !Task.isCancelled,
              var searchComps = URLComponents(string: "\(Self.officialApiBaseUrl)/3/search/multi")
        else {
            return nil
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let bearerToken: String? = Self.isV4BearerToken(trimmedKey) ? trimmedKey : nil

        var searchQueryItems: [URLQueryItem] = []
        if !trimmedKey.isEmpty && bearerToken == nil {
            searchQueryItems.append(URLQueryItem(name: "api_key", value: trimmedKey))
        }
        searchQueryItems.append(contentsOf: [
            URLQueryItem(name: "query", value: queryTitle),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "include_adult", value: "false"),
        ])
        searchComps.queryItems = searchQueryItems
        guard let searchUrlString = searchComps.url?.absoluteString else { return nil }

        guard let searchData = await self.fetchApiData(
            urlString: searchUrlString,
            bearerToken: bearerToken,
            session: session,
            storage: storage
        ), !Task.isCancelled else {
            return nil
        }

        guard let match = Self.pickBestMultiSearchMatch(
            from: searchData,
            title: queryTitle,
            year: year
        ) else {
            return nil
        }

        guard var imagesComps = URLComponents(
            string: "\(Self.officialApiBaseUrl)/3/\(match.mediaType)/\(match.id)/images"
        ) else {
            return nil
        }
        var imagesQueryItems: [URLQueryItem] = []
        if !trimmedKey.isEmpty && bearerToken == nil {
            imagesQueryItems.append(URLQueryItem(name: "api_key", value: trimmedKey))
        }
        imagesQueryItems.append(URLQueryItem(name: "include_image_language", value: includeImageLanguage))
        imagesComps.queryItems = imagesQueryItems
        guard let imagesUrlString = imagesComps.url?.absoluteString else { return nil }

        guard let imagesData = await self.fetchApiData(
            urlString: imagesUrlString,
            bearerToken: bearerToken,
            session: session,
            storage: storage
        ), !Task.isCancelled else {
            return nil
        }

        guard var root = (try? JSONSerialization.jsonObject(with: imagesData)) as? [String: Any] else {
            return nil
        }
        let existingBackdrops = (root["backdrops"] as? [[String: Any]]) ?? []
        if existingBackdrops.isEmpty && !match.backdropPath.isEmpty {
            root["backdrops"] = [[
                "file_path": match.backdropPath,
                "iso_639_1": NSNull(),
                "aspect_ratio": 1.778,
                "width": 1920,
                "height": 1080,
                "vote_average": 5.0,
                "vote_count": 1,
            ]]
        }
        root["_marco_original_language"] = match.originalLanguage
        root["_marco_origin_country"] = match.originCountries
        if !match.originalTitle.isEmpty {
            root["_marco_original_title"] = match.originalTitle
        }
        return (try? JSONSerialization.data(withJSONObject: root)) ?? imagesData
    }

    private func performReadOnlyWebSearchAndFetchImages(
        queryTitle: String,
        year: String?,
        includePosters: Bool,
        session: URLSession
    ) async -> Data? {
        guard !Task.isCancelled, canAttemptDirect(host: .api) else { return nil }

        guard let searchUrl = Self.makeOfficialWebUrl(
            path: "/search",
            queryItems: [URLQueryItem(name: "query", value: queryTitle)]
        ) else {
            return nil
        }

        guard let searchHtml = await fetchReadOnlyWebHtml(url: searchUrl, session: session),
              !Task.isCancelled
        else {
            return nil
        }

        guard let match = Self.parseReadOnlyTmdbSearchMatch(
            from: searchHtml,
            title: queryTitle,
            year: year
        ) else {
            return nil
        }

        let logosUrl = Self.makeOfficialWebUrl(path: "/\(match.mediaType)/\(match.id)/images/logos")
        let postersUrl = includePosters
            ? Self.makeOfficialWebUrl(path: "/\(match.mediaType)/\(match.id)/images/posters")
            : nil
        let backdropsUrl = includePosters
            ? Self.makeOfficialWebUrl(path: "/\(match.mediaType)/\(match.id)/images/backdrops")
            : nil

        let (logosHtml, postersHtml, backdropsHtml): (String?, String?, String?) = await withTaskGroup(
            of: (String, String?).self
        ) { group in
            if let lUrl = logosUrl {
                group.addTask { [self] in
                    let html = await self.fetchReadOnlyWebHtml(url: lUrl, session: session)
                    return ("logos", html)
                }
            }
            if let pUrl = postersUrl {
                group.addTask { [self] in
                    let html = await self.fetchReadOnlyWebHtml(url: pUrl, session: session)
                    return ("posters", html)
                }
            }
            if let bUrl = backdropsUrl {
                group.addTask { [self] in
                    let html = await self.fetchReadOnlyWebHtml(url: bUrl, session: session)
                    return ("backdrops", html)
                }
            }
            var lRes: String?
            var pRes: String?
            var bRes: String?
            for await (kind, html) in group {
                if kind == "logos" { lRes = html }
                if kind == "posters" { pRes = html }
                if kind == "backdrops" { bRes = html }
            }
            return (lRes, pRes, bRes)
        }

        guard !Task.isCancelled else { return nil }

        let logos: [[String: Any]] = logosHtml.map { Self.parseReadOnlyTmdbImagesPage(html: $0, kind: "logos") } ?? []
        let posters: [[String: Any]] = postersHtml.map { Self.parseReadOnlyTmdbImagesPage(html: $0, kind: "posters") } ?? []
        var backdrops: [[String: Any]] = backdropsHtml.map { Self.parseReadOnlyTmdbImagesPage(html: $0, kind: "backdrops") } ?? []

        if includePosters && backdrops.isEmpty && !Task.isCancelled {
            if let detailUrl = Self.makeOfficialWebUrl(path: "/\(match.mediaType)/\(match.id)"),
               let detailHtml = await self.fetchReadOnlyWebHtml(url: detailUrl, session: session),
               !Task.isCancelled
            {
                backdrops = Self.parseReadOnlyTmdbDetailPageBackdrops(html: detailHtml)
            }
        }

        guard !logos.isEmpty || !posters.isEmpty || !backdrops.isEmpty else {
            return nil
        }

        var synthesized: [String: Any] = [
            "id": match.id,
            "logos": logos,
            "posters": posters,
            "backdrops": backdrops,
        ]
        if !match.originalTitle.isEmpty {
            synthesized["_marco_original_title"] = match.originalTitle
        }
        return try? JSONSerialization.data(withJSONObject: synthesized)
    }

    private func fetchReadOnlyWebHtml(
        url: URL,
        session: URLSession
    ) async -> String? {
        if Task.isCancelled { return nil }
        guard canAttemptDirect(host: .api) else { return nil }
        ensurePathMonitorStarted()

        let vpnActive = networkCoordinator.isVpnOrProxyActive
        let probeTimeout = vpnActive ? Self.directProbeTimeoutSeconds : Self.noVpnDirectProbeTimeoutSeconds
        var req = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: probeTimeout
        )
        req.httpMethod = "GET"
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        do {
            let (data, resp) = try await Self.performTimedRequest(
                req,
                session: session,
                timeoutSeconds: probeTimeout
            )
            if let http = resp as? HTTPURLResponse {
                if (200...299).contains(http.statusCode), !data.isEmpty {
                    recordSuccess(for: .api)
                    return String(decoding: data, as: UTF8.self)
                }
                return nil
            }
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            if Task.isCancelled { return nil }

            let allowSecondaryFallback = vpnActive || allowDohFallbackWithCustomProtocol
            let eligible = Self.isFallbackEligibleError(error) || allowDohFallbackWithCustomProtocol
            if allowSecondaryFallback && eligible && shouldAttemptDohFallback(for: session) {
                if let (fallbackData, fallbackHttp) = await fetchViaDohFallback(
                    request: req,
                    host: Self.officialWebHost,
                    connectTimeoutSeconds: Self.dohFallbackTimeoutSeconds
                ), (200...299).contains(fallbackHttp.statusCode), !fallbackData.isEmpty {
                    recordSuccess(for: .api)
                    return String(decoding: fallbackData, as: UTF8.self)
                }
            }

            if !Task.isCancelled {
                recordFailure(for: .api)
            }
            return nil
        }
    }

    /// Parses a `www.themoviedb.org/search?query=...` HTML page to pick the best `/movie/<id>` or `/tv/<id>` match.
    public static func parseReadOnlyTmdbSearchMatch(
        from html: String,
        title: String,
        year: String? = nil
    ) -> (mediaType: String, id: Int, originalTitle: String)? {
        guard !html.isEmpty else { return nil }
        let fullRange = NSRange(html.startIndex..., in: html)
        let matches = webSearchLinkRegex.matches(in: html, range: fullRange)
        guard !matches.isEmpty else { return nil }

        let targetYear = extractFourDigitYear(year)
        var cardOrder: [String] = []
        var candidatesByKey: [String: (mediaType: String, id: Int, snippets: [String])] = [:]

        for match in matches {
            guard let typeRange = Range(match.range(at: 1), in: html),
                  let idRange = Range(match.range(at: 2), in: html),
                  let id = Int(html[idRange]),
                  id > 0
            else {
                continue
            }
            let mediaType = String(html[typeRange]).lowercased()
            let key = "\(mediaType)|\(id)"

            let matchStart = Range(match.range, in: html)?.lowerBound ?? html.startIndex
            let matchEnd = Range(match.range, in: html)?.upperBound ?? html.endIndex
            let windowStart = html.index(matchStart, offsetBy: -220, limitedBy: html.startIndex) ?? html.startIndex
            let windowEnd = html.index(matchEnd, offsetBy: 680, limitedBy: html.endIndex) ?? html.endIndex
            let snippet = String(html[windowStart..<windowEnd])

            if var existing = candidatesByKey[key] {
                if existing.snippets.count < 3 {
                    existing.snippets.append(snippet)
                    candidatesByKey[key] = existing
                }
            } else {
                cardOrder.append(key)
                candidatesByKey[key] = (mediaType, id, [snippet])
            }
        }

        var best: (mediaType: String, id: Int, originalTitle: String, score: Double)?

        for (idx, key) in cardOrder.prefix(16).enumerated() {
            guard let entry = candidatesByKey[key] else { continue }
            let combinedSnippet = entry.snippets.joined(separator: "\n")
            let snippetRange = NSRange(combinedSnippet.startIndex..., in: combinedSnippet)

            var candidateTitles: [String] = []
            var parsedOriginalTitle = ""

            for h2Match in webTitleHeadingRegex.matches(in: combinedSnippet, range: snippetRange) {
                if let innerRange = Range(h2Match.range(at: 1), in: combinedSnippet) {
                    let rawH2 = String(combinedSnippet[innerRange])
                    let rawH2Range = NSRange(rawH2.startIndex..., in: rawH2)
                    if let origMatch = webOriginalTitleSpanRegex.firstMatch(in: rawH2, range: rawH2Range),
                       let origRange = Range(origMatch.range(at: 1), in: rawH2)
                    {
                        let origText = decodeBasicHtmlEntities(stripWebHtmlTags(String(rawH2[origRange])))
                        if !origText.isEmpty {
                            candidateTitles.append(origText)
                            if parsedOriginalTitle.isEmpty {
                                parsedOriginalTitle = origText
                            }
                        }
                    }
                    let cleanedH2 = decodeBasicHtmlEntities(stripWebHtmlTags(rawH2))
                    if !cleanedH2.isEmpty {
                        candidateTitles.append(cleanedH2)
                    }
                }
            }

            for attrMatch in webAttrTitleRegex.matches(in: combinedSnippet, range: snippetRange) {
                if let attrRange = Range(attrMatch.range(at: 1), in: combinedSnippet) {
                    let val = decodeBasicHtmlEntities(String(combinedSnippet[attrRange]))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty {
                        candidateTitles.append(val)
                    }
                }
            }

            var titleScore = 0
            for candTitle in candidateTitles {
                let s = CuratedDiscoveryService.titleMatchScore(
                    targetTitle: title,
                    candidateTitle: candTitle
                )
                if s > titleScore {
                    titleScore = s
                }
            }

            var candYear: Int?
            if let dateMatch = webReleaseDateSpanRegex.firstMatch(in: combinedSnippet, range: snippetRange),
               let dateRange = Range(dateMatch.range(at: 1), in: combinedSnippet)
            {
                candYear = extractFourDigitYear(stripWebHtmlTags(String(combinedSnippet[dateRange])))
            }

            var yearBonus = 0.0
            if let ty = targetYear, let cy = candYear {
                let delta = abs(cy - ty)
                if delta == 0 {
                    yearBonus = 50.0
                } else if delta == 1 {
                    yearBonus = 15.0
                } else if delta > 2 {
                    if titleScore == 0 {
                        continue
                    }
                    yearBonus = -25.0
                }
            }

            let orderBonus = max(0.0, 6.0 - Double(idx) * 0.5)
            let totalScore = Double(titleScore) + yearBonus + orderBonus

            if best == nil || totalScore > best!.score {
                best = (entry.mediaType, entry.id, parsedOriginalTitle, totalScore)
            }
        }

        guard let winner = best else { return nil }
        return (winner.mediaType, winner.id, winner.originalTitle)
    }

    /// Parses a `www.themoviedb.org/{movie|tv}/{id}/images/{logos|posters|backdrops}` HTML page and synthesizes
    /// standard TMDB `/images` JSON entries (`file_path`, `iso_639_1`, optional `iso_3166_1`, `width`, `height`).
    public static func parseReadOnlyTmdbImagesPage(
        html: String,
        kind: String
    ) -> [[String: Any]] {
        guard !html.isEmpty else { return [] }
        let kindLower = kind.lowercased()
        let skipVectorAssets = (kindLower == "posters" || kindLower == "backdrops")

        let fullRange = NSRange(html.startIndex..., in: html)
        let rawMatches = webImageFilePathRegex.matches(in: html, range: fullRange)
        guard !rawMatches.isEmpty else { return [] }

        // Group occurrences by normalized file_path while preserving discovery order,
        // preferring `/t/p/original/` over `/t/p/w.../` and merging surrounding card metadata.
        var orderedPaths: [String] = []
        var byPath: [String: (isOriginal: Bool, snippet: String, compositeDims: (Int, Int)?)] = [:]

        for (matchIdx, match) in rawMatches.enumerated() {
            guard let sizeRange = Range(match.range(at: 1), in: html),
                  let fileRange = Range(match.range(at: 2), in: html),
                  let wholeRange = Range(match.range, in: html)
            else {
                continue
            }
            let sizeBucket = String(html[sizeRange]).lowercased()
            let fileName = String(html[fileRange])
            let normalizedPath = "/\(fileName)"
            if skipVectorAssets && normalizedPath.lowercased().hasSuffix(".svg") {
                continue
            }

            let rawPrevFloor: String.Index
            if matchIdx > 0, let prevWhole = Range(rawMatches[matchIdx - 1].range, in: html) {
                let prevFileSame: Bool = {
                    guard let pfRange = Range(rawMatches[matchIdx - 1].range(at: 2), in: html) else { return false }
                    return "/\(html[pfRange])" == normalizedPath
                }()
                if prevFileSame {
                    rawPrevFloor = html.index(wholeRange.lowerBound, offsetBy: -220, limitedBy: html.startIndex) ?? html.startIndex
                } else {
                    rawPrevFloor = max(
                        prevWhole.upperBound,
                        html.index(wholeRange.lowerBound, offsetBy: -220, limitedBy: html.startIndex) ?? html.startIndex
                    )
                }
            } else {
                rawPrevFloor = html.index(wholeRange.lowerBound, offsetBy: -220, limitedBy: html.startIndex) ?? html.startIndex
            }
            let prefixSlice = html[rawPrevFloor..<wholeRange.lowerBound]
            let prevBoundary: String.Index = {
                for marker in ["<li", "<article", "class=\"card", "class='card"] {
                    if let r = prefixSlice.range(of: marker, options: [.backwards, .caseInsensitive]) {
                        return r.lowerBound
                    }
                }
                if let closeLi = prefixSlice.range(of: "</li>", options: [.backwards, .caseInsensitive]) {
                    return closeLi.upperBound
                }
                if let tagOpen = prefixSlice.range(of: "<", options: .backwards) {
                    return tagOpen.lowerBound
                }
                return wholeRange.lowerBound
            }()

            let rawNextCeil: String.Index
            if matchIdx + 1 < rawMatches.count, let nextWhole = Range(rawMatches[matchIdx + 1].range, in: html) {
                let candidateNext = html.index(wholeRange.upperBound, offsetBy: 900, limitedBy: html.endIndex) ?? html.endIndex
                let nextFileSame: Bool = {
                    guard let nfRange = Range(rawMatches[matchIdx + 1].range(at: 2), in: html) else { return false }
                    return "/\(html[nfRange])" == normalizedPath
                }()
                if nextFileSame {
                    rawNextCeil = candidateNext
                } else {
                    let beforeNextFile = html[wholeRange.upperBound..<min(candidateNext, nextWhole.lowerBound)]
                    if let nextTagOpen = beforeNextFile.range(of: "<", options: .backwards) {
                        rawNextCeil = nextTagOpen.lowerBound
                    } else {
                        rawNextCeil = min(candidateNext, nextWhole.lowerBound)
                    }
                }
            } else {
                rawNextCeil = html.index(wholeRange.upperBound, offsetBy: 900, limitedBy: html.endIndex) ?? html.endIndex
            }
            let suffixSlice = html[wholeRange.upperBound..<rawNextCeil]
            let nextBoundary: String.Index = {
                var earliest = rawNextCeil
                for marker in ["</li>", "</article>", "<li ", "<li>", "<article"] {
                    if let r = suffixSlice.range(of: marker, options: .caseInsensitive), r.lowerBound < earliest {
                        earliest = r.lowerBound
                    }
                }
                return earliest
            }()

            let snippet = prevBoundary <= nextBoundary ? String(html[prevBoundary..<nextBoundary]) : ""
            let isOriginal = (sizeBucket == "original")
            let bucketDims = parseCompositeSizeBucketDimensions(sizeBucket)

            if let existing = byPath[normalizedPath] {
                let mergedSnippet = existing.snippet.count < 1600
                    ? (existing.snippet + "\n" + snippet)
                    : existing.snippet
                let mergedDims: (Int, Int)?
                switch (existing.compositeDims, bucketDims) {
                case let (a?, b?):
                    mergedDims = (b.0 * b.1 > a.0 * a.1) ? b : a
                case let (a?, nil):
                    mergedDims = a
                case let (nil, b?):
                    mergedDims = b
                case (nil, nil):
                    mergedDims = nil
                }
                byPath[normalizedPath] = (existing.isOriginal || isOriginal, mergedSnippet, mergedDims)
            } else {
                orderedPaths.append(normalizedPath)
                byPath[normalizedPath] = (isOriginal, snippet, bucketDims)
            }
        }

        var entries: [[String: Any]] = []
        entries.reserveCapacity(orderedPaths.count)

        for path in orderedPaths {
            guard let info = byPath[path] else { continue }
            let lang = extractReadOnlyImageLanguage(from: info.snippet)
            let dims = extractReadOnlyImageDimensions(from: info.snippet) ?? info.compositeDims

            var entry: [String: Any] = [
                "file_path": path,
                "iso_639_1": lang.iso639 ?? NSNull(),
                "vote_average": 5.0,
                "vote_count": 1,
            ]
            if let region = lang.iso3166, !region.isEmpty {
                entry["iso_3166_1"] = region
            }
            if let (w, h) = dims {
                entry["width"] = w
                entry["height"] = h
                entry["aspect_ratio"] = Double(w) / Double(h)
            }
            entries.append(entry)
        }
        return entries
    }

    /// Extracts landscape backdrop candidates from a `www.themoviedb.org/{movie|tv}/{id}` detail page
    /// when `/images/backdrops` returns empty, checking inline `"backdrop_path"`, composite landscape
    /// hero paths (`w1920_and_h800_multi_faces`, `w1066_and_h600_bestv2`, etc.), and landscape `og:image`.
    public static func parseReadOnlyTmdbDetailPageBackdrops(html: String) -> [[String: Any]] {
        guard !html.isEmpty else { return [] }
        let fullRange = NSRange(html.startIndex..., in: html)
        var seen = Set<String>()
        var entries: [[String: Any]] = []

        func appendBackdrop(rawPath: String, width: Int, height: Int) {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let lower = trimmed.lowercased()
            guard !lower.hasSuffix(".svg") else { return }
            guard width > 0, height > 0, Double(width) >= Double(height) * 1.35 else { return }
            let normalizedPath = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
            guard seen.insert(normalizedPath).inserted else { return }
            entries.append([
                "file_path": normalizedPath,
                "iso_639_1": NSNull(),
                "width": width,
                "height": height,
                "aspect_ratio": Double(width) / Double(height),
                "vote_average": 5.0,
                "vote_count": 1,
            ])
        }

        // 1. Inline JSON `"backdrop_path": "/..."`
        for match in webJsonBackdropPathRegex.matches(in: html, range: fullRange) {
            if let pathRange = Range(match.range(at: 1), in: html) {
                appendBackdrop(rawPath: String(html[pathRange]), width: 1920, height: 1080)
            }
        }

        // 2. Composite landscape backdrop paths such as `w1920_and_h800_multi_faces` / `w1066_and_h600_bestv2`
        for match in webImageFilePathRegex.matches(in: html, range: fullRange) {
            guard let sizeRange = Range(match.range(at: 1), in: html),
                  let fileRange = Range(match.range(at: 2), in: html)
            else {
                continue
            }
            let sizeBucket = String(html[sizeRange]).lowercased()
            guard let (w, h) = parseCompositeSizeBucketDimensions(sizeBucket),
                  Double(w) >= Double(h) * 1.35
            else {
                continue
            }
            appendBackdrop(rawPath: "/\(html[fileRange])", width: w, height: h)
        }

        // 3. Landscape `og:image` meta tag fallback (rejects portrait sizes like w300_and_h450 / w500)
        for match in webOgImageMetaRegex.matches(in: html, range: fullRange) {
            let capRange = match.range(at: 1).location != NSNotFound
                ? match.range(at: 1)
                : match.range(at: 2)
            guard let contentRange = Range(capRange, in: html) else { continue }
            let contentUrl = decodeBasicHtmlEntities(String(html[contentRange]))
            let contentNsRange = NSRange(contentUrl.startIndex..., in: contentUrl)
            guard let imgMatch = webImageFilePathRegex.firstMatch(in: contentUrl, range: contentNsRange),
                  let sizeRange = Range(imgMatch.range(at: 1), in: contentUrl),
                  let fileRange = Range(imgMatch.range(at: 2), in: contentUrl)
            else {
                continue
            }
            let sizeBucket = String(contentUrl[sizeRange]).lowercased()
            if let (w, h) = parseCompositeSizeBucketDimensions(sizeBucket) {
                if Double(w) >= Double(h) * 1.35 {
                    appendBackdrop(rawPath: "/\(contentUrl[fileRange])", width: w, height: h)
                }
            } else if sizeBucket == "w1280" || sizeBucket == "original" || sizeBucket == "w780" {
                appendBackdrop(rawPath: "/\(contentUrl[fileRange])", width: 1920, height: 1080)
            }
        }

        return entries
    }

    private static func parseCompositeSizeBucketDimensions(_ sizeBucket: String) -> (Int, Int)? {
        let range = NSRange(sizeBucket.startIndex..., in: sizeBucket)
        guard let match = webCompositeSizeRegex.firstMatch(in: sizeBucket, range: range),
              let wRange = Range(match.range(at: 1), in: sizeBucket),
              let hRange = Range(match.range(at: 2), in: sizeBucket),
              let w = Int(sizeBucket[wRange]),
              let h = Int(sizeBucket[hRange]),
              w >= 100, h >= 40, w <= 8192, h <= 8192
        else {
            return nil
        }
        return (w, h)
    }

    private static func extractReadOnlyImageLanguage(
        from snippet: String
    ) -> (iso639: String?, iso3166: String?) {
        let range = NSRange(snippet.startIndex..., in: snippet)

        if let optMatch = webSelectedOptionRegex.firstMatch(in: snippet, range: range) {
            let capRange = optMatch.range(at: 1).location != NSNotFound
                ? optMatch.range(at: 1)
                : optMatch.range(at: 2)
            if let swiftRange = Range(capRange, in: snippet) {
                return mapLanguageTag(String(snippet[swiftRange]))
            }
        }

        if let attrMatch = webDataLangAttrRegex.firstMatch(in: snippet, range: range),
           let swiftRange = Range(attrMatch.range(at: 1), in: snippet)
        {
            return mapLanguageTag(String(snippet[swiftRange]))
        }

        let plainLower = decodeBasicHtmlEntities(stripWebHtmlTags(snippet)).lowercased()
        if plainLower.contains("no language") || plainLower.contains("无语言") {
            return (nil, nil)
        }
        if plainLower.contains("zh-cn") || plainLower.contains("zh_cn") || plainLower.contains("简体中文") {
            return ("zh", "CN")
        }
        if plainLower.contains("zh-sg") || plainLower.contains("zh_sg") {
            return ("zh", "SG")
        }
        if plainLower.contains("zh-tw") || plainLower.contains("zh_tw") || plainLower.contains("繁体中文") {
            return ("zh", "TW")
        }
        if plainLower.contains("zh-hk") || plainLower.contains("zh_hk") || plainLower.contains("cantonese") || plainLower.contains("粤语") {
            return ("zh", "HK")
        }
        if plainLower.contains("chinese") || plainLower.contains("mandarin") || plainLower.contains("中文") {
            return ("zh", nil)
        }
        if plainLower.contains("english") || plainLower.contains("英语") {
            return ("en", nil)
        }
        if plainLower.contains("japanese") || plainLower.contains("日语") {
            return ("ja", nil)
        }
        if plainLower.contains("korean") || plainLower.contains("韩语") {
            return ("ko", nil)
        }

        let plainRange = NSRange(plainLower.startIndex..., in: plainLower)
        if let tokenMatch = webIsoWordTokenRegex.firstMatch(in: plainLower, range: plainRange),
           let tokenRange = Range(tokenMatch.range(at: 1), in: plainLower)
        {
            return mapLanguageTag(String(plainLower[tokenRange]))
        }
        return (nil, nil)
    }

    private static func mapLanguageTag(_ raw: String) -> (iso639: String?, iso3166: String?) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.isEmpty || cleaned == "xx" || cleaned == "null" || cleaned == "none"
            || cleaned == "no language" || cleaned == "无语言"
        {
            return (nil, nil)
        }
        if cleaned == "zh-cn" || cleaned == "zh_cn" || cleaned == "cn" {
            return ("zh", "CN")
        }
        if cleaned == "zh-sg" || cleaned == "zh_sg" {
            return ("zh", "SG")
        }
        if cleaned == "zh-tw" || cleaned == "zh_tw" || cleaned == "tw" {
            return ("zh", "TW")
        }
        if cleaned == "zh-hk" || cleaned == "zh_hk" || cleaned == "hk" || cleaned == "yue" {
            return ("zh", "HK")
        }
        if cleaned == "zh" || cleaned.hasPrefix("zh-") || cleaned == "chinese" || cleaned == "mandarin" {
            return ("zh", nil)
        }
        if cleaned == "en" || cleaned.hasPrefix("en-") || cleaned == "english" {
            return ("en", nil)
        }
        if cleaned == "ja" || cleaned.hasPrefix("ja-") || cleaned == "japanese" {
            return ("ja", nil)
        }
        if cleaned == "ko" || cleaned.hasPrefix("ko-") || cleaned == "korean" {
            return ("ko", nil)
        }
        if cleaned.count == 2 && cleaned.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return (cleaned, nil)
        }
        return (nil, nil)
    }

    private static func extractReadOnlyImageDimensions(from snippet: String) -> (Int, Int)? {
        let range = NSRange(snippet.startIndex..., in: snippet)
        for match in webDimensionRegex.matches(in: snippet, range: range) {
            if let wRange = Range(match.range(at: 1), in: snippet),
               let hRange = Range(match.range(at: 2), in: snippet),
               let w = Int(snippet[wRange]),
               let h = Int(snippet[hRange]),
               w >= 100, h >= 40, w <= 8192, h <= 8192
            {
                return (w, h)
            }
        }
        return nil
    }

    private static func makeOfficialWebUrl(
        path: String,
        queryItems: [URLQueryItem]? = nil
    ) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = officialWebHost
        comps.path = path.hasPrefix("/") ? path : "/\(path)"
        if let queryItems = queryItems, !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        return comps.url
    }

    private static func stripWebHtmlTags(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        return webHtmlTagRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(raw.startIndex..., in: raw),
            withTemplate: " "
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeBasicHtmlEntities(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private func readSharedImagesCache(forKey key: String) -> Data? {
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        guard let entry = imagesJsonCache[key] else { return nil }
        if now.timeIntervalSince(entry.storedAt) >= Self.sharedImagesCacheTtlSeconds {
            imagesJsonCache.removeValue(forKey: key)
            imagesJsonCacheOrder.removeAll { $0 == key }
            return nil
        }
        imagesJsonCacheOrder.removeAll { $0 == key }
        imagesJsonCacheOrder.append(key)
        return entry.data
    }

    private func writeSharedImagesCache(_ data: Data, forKey key: String) {
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        imagesJsonCache[key] = CachedImagesJsonEntry(data: data, storedAt: now)
        imagesJsonCacheOrder.removeAll { $0 == key }
        imagesJsonCacheOrder.append(key)
        while imagesJsonCacheOrder.count > Self.sharedImagesCacheLimit {
            let oldest = imagesJsonCacheOrder.removeFirst()
            imagesJsonCache.removeValue(forKey: oldest)
        }
    }

    private func removeInFlightImagesTask(forKey key: String, entry: CoalescedTaskEntry<Data>) {
        lock.lock()
        if let existing = inFlightImagesTasks[key], existing === entry {
            inFlightImagesTasks.removeValue(forKey: key)
        }
        lock.unlock()
    }

    /// Pure, deterministic selector for clean textless TMDB key-art (`posters` & `backdrops`)
    /// with strict orientation gating:
    /// - When `preferPortrait == true && requirePureTextlessPortrait == true`: ONLY selects entries
    ///   in `posters[]` where `iso_639_1` is `nil`/`NSNull`/empty (pure textless) AND
    ///   `Double(height) >= Double(width) * 1.12` (never returns text-bearing posters or landscape stills).
    /// - When `preferPortrait == true && requirePureTextlessPortrait == false`: strictly selects portrait
    ///   posters (`textlessPosters` -> `taggedPosters` ordered by `zh`/`cn` -> `en` -> other), NEVER falling
    ///   back to horizontal backdrops.
    /// - When `preferPortrait == false`: strictly selects landscape backdrops (`textlessBackdrops` ->
    ///   `taggedBackdrops`), NEVER falling back to portrait posters.
    public static func selectBestTextlessKeyArtPath(
        fromImagesJson root: [String: Any],
        preferPortrait: Bool,
        requirePureTextlessPortrait: Bool = false
    ) -> String? {
        let rawPosters = (root["posters"] as? [[String: Any]]) ?? []
        let rawBackdrops = (root["backdrops"] as? [[String: Any]]) ?? []

        let posterCandidates = extractKeyArtCandidates(from: rawPosters, isBackdrop: false)
        let backdropCandidates = extractKeyArtCandidates(from: rawBackdrops, isBackdrop: true)

        let textlessPosters = posterCandidates.filter { $0.isTextless }
        let textlessBackdrops = backdropCandidates.filter { $0.isTextless }
        let taggedPosters = posterCandidates.filter { !$0.isTextless }
        let taggedBackdrops = backdropCandidates.filter { !$0.isTextless }

        if preferPortrait {
            if requirePureTextlessPortrait {
                let strictTextlessPosters = textlessPosters.filter { $0.isStrictPortraitAspect }
                return pickHighestQualityCandidate(in: strictTextlessPosters)?.filePath
            }
            if let best = pickHighestQualityCandidate(in: textlessPosters) {
                return best.filePath
            }
            if let best = pickBestTaggedCandidate(in: taggedPosters) {
                return best.filePath
            }
            return nil
        } else {
            if let best = pickHighestQualityCandidate(in: textlessBackdrops) {
                return best.filePath
            }
            if let best = pickBestTaggedCandidate(in: taggedBackdrops) {
                return best.filePath
            }
            return nil
        }
    }

    /// Queries TMDB `/3/search/multi` + `/3/{movie|tv}/{id}/images?include_image_language=zh,cn,null,en,ja`
    /// (or built-in read-only web fallback / keyless custom mirror when `apiKey` is empty)
    /// via the shared `/images` cache and returns a `/t/p/<preferredImageSize>` clean textless key-art URL
    /// (mirror-rewritten when configured). Immediately returns `nil` in 0ms when either `.api`/`.image`
    /// circuit is open (and no custom mirror overrides it).
    public func fetchTmdbCleanTextlessKeyArtUrl(
        title: String,
        year: String? = nil,
        preferPortrait: Bool = true,
        requirePureTextlessPortrait: Bool = false,
        preferredImageSize: TmdbImageSize = .hero,
        apiKey: String,
        session: URLSession,
        storage: IOSStorageManager = .shared
    ) async -> String? {
        if Task.isCancelled { return nil }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let canUseKeyless = hasCustomApiMirror(storage: storage) || supportsReadOnlyFallback
        guard (!trimmedKey.isEmpty || canUseKeyless),
              canAttemptApi(storage: storage),
              isImageLikelyReachable(storage: storage)
        else {
            return nil
        }

        guard let imagesRoot = await fetchSharedImagesJson(
            title: title,
            year: year,
            apiKey: trimmedKey,
            session: session,
            storage: storage
        ), !Task.isCancelled else {
            return nil
        }

        guard let filePath = Self.selectBestTextlessKeyArtPath(
            fromImagesJson: imagesRoot,
            preferPortrait: preferPortrait,
            requirePureTextlessPortrait: requirePureTextlessPortrait
        ) else {
            return nil
        }

        let normalizedPath = filePath.hasPrefix("/") ? filePath : "/\(filePath)"
        let rawHeroUrl = "\(Self.officialImageBaseUrl)/t/p/\(preferredImageSize.rawValue)\(normalizedPath)"
        let normalizedUrl = normalizeTmdbImageUrl(rawHeroUrl, preferredSize: preferredImageSize, storage: storage)
        return normalizedUrl.isEmpty ? nil : normalizedUrl
    }

    private struct KeyArtCandidate {
        let filePath: String
        let language: String?
        let isTextless: Bool
        let isStrictPortraitAspect: Bool
        let width: Int
        let qualityScore: Double
        let index: Int
    }

    private struct MultiSearchMatch {
        let mediaType: String
        let id: Int
        let originalLanguage: String
        let originCountries: [String]
        let originalTitle: String
        let backdropPath: String
    }

    private static func normalizedIso639Language(_ raw: Any?) -> String? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        guard let str = raw as? String else { return nil }
        let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.isEmpty || cleaned == "xx" || cleaned == "null" {
            return nil
        }
        return cleaned
    }

    private static func keyArtLanguageFallbackRank(_ language: String?) -> Int {
        guard let lang = language else { return 0 }
        if lang == "zh" || lang == "cn" || lang == "tw" || lang.hasPrefix("zh-") {
            return 3
        }
        if lang == "en" || lang.hasPrefix("en-") {
            return 2
        }
        return 1
    }

    private static func extractKeyArtCandidates(
        from entries: [[String: Any]],
        isBackdrop: Bool
    ) -> [KeyArtCandidate] {
        let targetAspect: Double = isBackdrop ? (16.0 / 9.0) : (2.0 / 3.0)
        let pixelCap: Double = 4_000_000.0
        var seen = Set<String>()
        var out: [KeyArtCandidate] = []

        for (idx, entry) in entries.enumerated() {
            guard let rawPath = entry["file_path"] as? String else { continue }
            let trimmedPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else { continue }
            let lowerPath = trimmedPath.lowercased()
            guard !lowerPath.hasSuffix(".svg") else { continue }

            let normalizedPath = trimmedPath.hasPrefix("/") ? trimmedPath : "/\(trimmedPath)"
            guard seen.insert(normalizedPath).inserted else { continue }

            let lang = normalizedIso639Language(entry["iso_639_1"])
            let isTextless = (lang == nil)

            let width = max(0, (entry["width"] as? NSNumber)?.intValue ?? 0)
            let height = max(0, (entry["height"] as? NSNumber)?.intValue ?? 0)
            let explicitAspect = (entry["aspect_ratio"] as? NSNumber)?.doubleValue ?? 0.0

            // Strict orientation filter whenever geometry metadata is provided:
            // Backdrops MUST satisfy widescreen landscape ratio `width >= height * 1.35`.
            if isBackdrop {
                if width > 0 && height > 0 {
                    guard Double(width) >= Double(height) * 1.35 else { continue }
                } else if explicitAspect > 0.0 {
                    guard explicitAspect >= 1.35 else { continue }
                }
            } else {
                if width > 0 && height > 0 {
                    guard height > width else { continue }
                } else if explicitAspect > 0.0 {
                    guard explicitAspect < 1.0 else { continue }
                }
            }

            let isStrictPortraitAspect: Bool
            if isBackdrop {
                isStrictPortraitAspect = false
            } else if width > 0 && height > 0 {
                isStrictPortraitAspect = Double(height) >= Double(width) * 1.12
            } else if explicitAspect > 0.0 {
                isStrictPortraitAspect = (1.0 / explicitAspect) >= 1.12
            } else {
                isStrictPortraitAspect = false
            }

            let pixels = Double(width) * Double(height)
            let cappedPixels = min(pixels, pixelCap)
            let resolutionScore: Double = (cappedPixels / pixelCap) * 40.0

            let computedAspect: Double
            if explicitAspect > 0.0 {
                computedAspect = explicitAspect
            } else if width > 0 && height > 0 {
                computedAspect = Double(width) / Double(height)
            } else {
                computedAspect = 0.0
            }

            let aspectScore: Double
            if computedAspect > 0.0 {
                let aspectDiff = abs(computedAspect - targetAspect)
                aspectScore = max(0.0, 25.0 - aspectDiff * 35.0)
            } else {
                aspectScore = 0.0
            }

            let rawVoteAvg = (entry["vote_average"] as? NSNumber)?.doubleValue ?? 0.0
            let clampedVoteAvg = min(max(rawVoteAvg, 0.0), 10.0)
            let voteAvgScore: Double = clampedVoteAvg * 2.5

            let rawVoteCount = max(0, (entry["vote_count"] as? NSNumber)?.intValue ?? 0)
            let voteCountScore: Double = min(log10(Double(rawVoteCount) + 1.0) * 6.0, 12.0)

            let qualityScore = resolutionScore + aspectScore + voteAvgScore + voteCountScore
            out.append(
                KeyArtCandidate(
                    filePath: normalizedPath,
                    language: lang,
                    isTextless: isTextless,
                    isStrictPortraitAspect: isStrictPortraitAspect,
                    width: width,
                    qualityScore: qualityScore,
                    index: idx
                )
            )
        }
        return out
    }

    private static func pickHighestQualityCandidate(in candidates: [KeyArtCandidate]) -> KeyArtCandidate? {
        candidates.min { lhs, rhs in
            if lhs.qualityScore != rhs.qualityScore {
                return lhs.qualityScore > rhs.qualityScore
            }
            if lhs.width != rhs.width {
                return lhs.width > rhs.width
            }
            return lhs.index < rhs.index
        }
    }

    private static func pickBestTaggedCandidate(in candidates: [KeyArtCandidate]) -> KeyArtCandidate? {
        candidates.min { lhs, rhs in
            let lhsRank = keyArtLanguageFallbackRank(lhs.language)
            let rhsRank = keyArtLanguageFallbackRank(rhs.language)
            if lhsRank != rhsRank {
                return lhsRank > rhsRank
            }
            if lhs.qualityScore != rhs.qualityScore {
                return lhs.qualityScore > rhs.qualityScore
            }
            if lhs.width != rhs.width {
                return lhs.width > rhs.width
            }
            return lhs.index < rhs.index
        }
    }

    private static func pickBestMultiSearchMatch(
        from data: Data,
        title: String,
        year: String?
    ) -> MultiSearchMatch? {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = decoded["results"] as? [[String: Any]]
        else {
            return nil
        }

        let targetYear = extractFourDigitYear(year)
        var best: (match: MultiSearchMatch, score: Double)?

        for (idx, item) in results.enumerated() {
            let mediaType = ((item["media_type"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard mediaType == "movie" || mediaType == "tv",
                  let id = (item["id"] as? NSNumber)?.intValue,
                  id > 0
            else {
                continue
            }

            let candidateTitles = [
                item["title"] as? String,
                item["name"] as? String,
                item["original_title"] as? String,
                item["original_name"] as? String,
            ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

            var titleScore = 0
            for candTitle in candidateTitles {
                let score = CuratedDiscoveryService.titleMatchScore(
                    targetTitle: title,
                    candidateTitle: candTitle
                )
                if score > titleScore {
                    titleScore = score
                }
            }

            let rawDate = (item["release_date"] as? String) ?? (item["first_air_date"] as? String)
            let candYear = extractFourDigitYear(rawDate)
            var yearBonus = 0.0
            if let ty = targetYear, let cy = candYear {
                let delta = abs(cy - ty)
                if delta == 0 {
                    yearBonus = 50.0
                } else if delta == 1 {
                    yearBonus = 15.0
                } else if delta > 2 {
                    if titleScore == 0 {
                        continue
                    }
                    yearBonus = -25.0
                }
            }

            let popularity = max(0.0, (item["popularity"] as? NSNumber)?.doubleValue ?? 0.0)
            let popularityBonus = min(popularity, 200.0) * 0.05
            let orderBonus = max(0.0, 4.0 - Double(idx) * 0.4)
            let totalScore = Double(titleScore) + yearBonus + popularityBonus + orderBonus

            if best == nil || totalScore > best!.score {
                let origLang = ((item["original_language"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                let originCountries = ((item["origin_country"] as? [String]) ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                    .filter { !$0.isEmpty }
                let origTitle = (
                    (item["original_title"] as? String)
                        ?? (item["original_name"] as? String)
                        ?? ""
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                let rawBackdrop = ((item["backdrop_path"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedBackdrop = rawBackdrop.isEmpty
                    ? ""
                    : (rawBackdrop.hasPrefix("/") ? rawBackdrop : "/\(rawBackdrop)")
                let match = MultiSearchMatch(
                    mediaType: mediaType,
                    id: id,
                    originalLanguage: origLang,
                    originCountries: originCountries,
                    originalTitle: origTitle,
                    backdropPath: normalizedBackdrop
                )
                best = (match, totalScore)
            }
        }

        return best?.match
    }

    private static func extractFourDigitYear(_ raw: String?) -> Int? {
        guard let raw = raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.count >= 4 else { return nil }
        var i = 0
        while i + 3 < chars.count {
            if chars[i].isASCII && chars[i].isNumber,
               chars[i + 1].isASCII && chars[i + 1].isNumber,
               chars[i + 2].isASCII && chars[i + 2].isNumber,
               chars[i + 3].isASCII && chars[i + 3].isNumber
            {
                let yearStr = String(chars[i...(i + 3)])
                if let parsed = Int(yearStr), (1900...2099).contains(parsed) {
                    return parsed
                }
            }
            i += 1
        }
        return nil
    }

    // MARK: - Private Network & Path Monitor Helpers

    private func ensurePathMonitorStarted() {
        guard enablePathMonitor else { return }
        lock.lock()
        if pathMonitorStarted {
            lock.unlock()
            return
        }
        pathMonitorStarted = true
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        lock.unlock()

        monitor.pathUpdateHandler = { [weak self] path in
            self?.handleNetworkPathUpdate(path)
        }
        monitor.start(queue: pathMonitorQueue)
    }

    private func handleNetworkPathUpdate(_ path: NWPath) {
        let fingerprint = Self.pathFingerprint(for: path)
        lock.lock()
        guard let previous = lastPathFingerprint else {
            // Ignore first initial path callback.
            lastPathFingerprint = fingerprint
            lock.unlock()
            return
        }
        if previous != fingerprint {
            lastPathFingerprint = fingerprint
            apiCircuitOpenUntil = nil
            imageCircuitOpenUntil = nil
            lastApiSuccessAt = nil
        }
        lock.unlock()
    }

    private static func makeBackupApiUrl(from originalUrl: URL) -> URL? {
        guard var comps = URLComponents(url: originalUrl, resolvingAgainstBaseURL: false) else {
            return nil
        }
        comps.scheme = "https"
        comps.host = officialApiBackupHost
        return comps.url
    }

    private static func makeBackupImageUrl(from originalUrl: URL) -> URL? {
        guard var comps = URLComponents(url: originalUrl, resolvingAgainstBaseURL: false) else {
            return nil
        }
        comps.scheme = "https"
        comps.host = officialImageBackupHost
        return comps.url
    }

    private static func isFallbackEligibleError(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if ResilientHttpClient.isDnsResolutionError(error) {
            return true
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled, .notConnectedToInternet:
                return false
            case .timedOut,
                 .cannotConnectToHost,
                 .networkConnectionLost,
                 .cannotFindHost,
                 .dnsLookupFailed,
                 .secureConnectionFailed,
                 .serverCertificateHasBadDate,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid,
                 .clientCertificateRejected,
                 .clientCertificateRequired,
                 .cannotLoadFromNetwork:
                return true
            default:
                return false
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCancelled, NSURLErrorNotConnectedToInternet:
                return false
            case NSURLErrorTimedOut,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorSecureConnectionFailed,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorClientCertificateRejected,
                 NSURLErrorClientCertificateRequired,
                 NSURLErrorCannotLoadFromNetwork:
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func pathFingerprint(for path: NWPath) -> String {
        let statusTag: String
        switch path.status {
        case .satisfied:
            statusTag = "satisfied"
        case .unsatisfied:
            statusTag = "unsatisfied"
        case .requiresConnection:
            statusTag = "requiresConnection"
        @unknown default:
            statusTag = "unknown"
        }
        let interfaces = path.availableInterfaces
            .map { "\($0.name):\($0.type)" }
            .sorted()
            .joined(separator: ",")
        return "\(statusTag)|\(interfaces)|exp:\(path.isExpensive)"
    }

    private func shouldAttemptDohFallback(for session: URLSession) -> Bool {
        if allowDohFallbackWithCustomProtocol {
            return true
        }
        return !Self.hasCustomProtocolClasses(session)
    }

    private static func hasCustomProtocolClasses(_ session: URLSession) -> Bool {
        guard let classes = session.configuration.protocolClasses, !classes.isEmpty else {
            return false
        }
        for cls in classes {
            let name = NSStringFromClass(cls)
            if !name.hasPrefix("NS")
                && !name.hasPrefix("_NS")
                && !name.hasPrefix("CF")
                && !name.hasPrefix("_CF")
            {
                return true
            }
        }
        return false
    }

    private func fetchViaDohFallback(
        request: URLRequest,
        host: String,
        connectTimeoutSeconds: TimeInterval
    ) async -> (Data, HTTPURLResponse)? {
        guard !Task.isCancelled else { return nil }
        let resolver = self.dohResolver
        // Step 1: DoH resolution has its own independent bounded 1.5s cap (`DohResolver.dohOnlyTotalCapSeconds`).
        let ips = await resolver.resolveViaDohOnly(host: host)
        guard !ips.isEmpty, !Task.isCancelled else { return nil }

        // Step 2: Direct-IP TLS/HTTP fetch gets its full dedicated connect/read timeout budget.
        let timeoutNs = UInt64(max(0.2, connectTimeoutSeconds) * 1_000_000_000)
        return await withTaskGroup(of: (Data, HTTPURLResponse)?.self) { group in
            group.addTask {
                try? await resolver.fetchOverResolvedIp(
                    request: request,
                    ips: ips,
                    timeoutSeconds: connectTimeoutSeconds
                )
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNs)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = await group.next() else { return nil }
            return first
        }
    }

    private static func performTimedRequest(
        _ request: URLRequest,
        session: URLSession,
        timeoutSeconds: TimeInterval
    ) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        var timedRequest = request
        timedRequest.timeoutInterval = timeoutSeconds
        let reqCopy = timedRequest
        return try await marcoWithHardTimeout(
            seconds: max(0.1, timeoutSeconds),
            timeoutError: { URLError(.timedOut) }
        ) {
            try await session.marcoData(for: reqCopy)
        }
    }

    private static func normalizeMirrorBaseUrl(_ raw: String, officialBase: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var candidate = trimmed
        if !candidate.contains("://") {
            candidate = "https://\(candidate)"
        }
        guard let comps = URLComponents(string: candidate),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host,
              !host.isEmpty
        else {
            return ""
        }
        while candidate.hasSuffix("/") {
            candidate.removeLast()
        }
        if candidate.lowercased() == officialBase.lowercased() {
            return ""
        }
        return candidate
    }
}
