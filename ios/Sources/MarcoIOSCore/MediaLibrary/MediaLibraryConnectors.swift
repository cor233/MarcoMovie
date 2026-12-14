// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

private final class AllowInvalidCertSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

private final class ManualRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowInvalidCert: Bool

    init(allowInvalidCert: Bool) {
        self.allowInvalidCert = allowInvalidCert
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInvalidCert,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Handle redirects manually so POST bodies and Emby auth headers are preserved on same-host hops.
        completionHandler(nil)
    }
}

/// Retains active Security-Scoped local file / folder URLs across asynchronous player handoffs.
private final class LocalSecurityScopeRetention: @unchecked Sendable {
    static let shared = LocalSecurityScopeRetention()

    private let lock = NSLock()
    private var entries: [(key: String, stop: () -> Void)] = []
    private let maxEntries = 24

    func retain(key: String, stop: @escaping () -> Void) {
        lock.lock()
        if let idx = entries.firstIndex(where: { $0.key == key }) {
            let old = entries.remove(at: idx)
            entries.append((key, stop))
            lock.unlock()
            old.stop()
            return
        }
        entries.append((key, stop))
        var evicted: (() -> Void)?
        if entries.count > maxEntries {
            evicted = entries.removeFirst().stop
        }
        lock.unlock()
        evicted?()
    }
}

public typealias EmbyAuthResult = ExternalMediaLibraryDispatcher.EmbyAuthResult

public struct EmbyConnectionSpec: Equatable, Hashable, Sendable {
    public let useHttps: Bool
    public let host: String
    public let path: String
    public let port: Int?

    public init(useHttps: Bool, host: String, path: String = "", port: Int? = nil) {
        self.useHttps = useHttps
        self.host = host
        self.path = path
        self.port = port
    }

    public var portText: String {
        if let p = port, p > 0 { return "\(p)" }
        return useHttps ? "443" : "8096"
    }
}

public struct PlexServerConnection: Codable, Equatable, Hashable, Sendable {
    public let uri: String
    public let local: Bool
    public let relay: Bool
    public let protocolName: String

    public init(uri: String, local: Bool, relay: Bool, protocolName: String = "https") {
        self.uri = uri
        self.local = local
        self.relay = relay
        self.protocolName = protocolName
    }
}

public struct PlexDiscoveredServer: Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let clientIdentifier: String
    public let accessToken: String
    public let owned: Bool
    public let bestUri: String
    public let connections: [PlexServerConnection]

    public init(
        name: String,
        clientIdentifier: String,
        accessToken: String,
        owned: Bool,
        bestUri: String,
        connections: [PlexServerConnection]
    ) {
        self.name = name
        self.clientIdentifier = clientIdentifier
        self.accessToken = accessToken
        self.owned = owned
        self.bestUri = bestUri
        self.connections = connections
    }
}

/// Unified external media library protocol dispatcher supporting Emby, Jellyfin, Plex,
/// WebDAV media folders, AList/OpenList NAS, SMB2 NAS shares, local on-device folders/files,
/// and mounted personal cloud netdisk folders.
public enum ExternalMediaLibraryDispatcher {
    public struct EmbyAuthResult: Equatable, Sendable {
        public let userId: String
        public let accessToken: String
        public let serverName: String?
        public let resolvedBaseUrl: String
        public let deviceId: String

        public init(
            userId: String,
            accessToken: String,
            serverName: String? = nil,
            resolvedBaseUrl: String = "",
            deviceId: String = ""
        ) {
            self.userId = userId
            self.accessToken = accessToken
            self.serverName = serverName
            self.resolvedBaseUrl = resolvedBaseUrl
            self.deviceId = deviceId
        }
    }

    public static let embyPrefix = "emby://account/"
    public static let jellyfinPrefix = "jellyfin://account/"
    public static let plexPrefix = "plex://account/"
    public static let webdavPrefix = "webdavlib://account/"
    public static let alistPrefix = "alist://account/"
    public static let smbPrefix = "smbnas://account/"
    public static let localPrefix = "localfile://account/"
    public static let cloudPrefix = "cloudlib://account/"
    public static let folderTag = "media-folder"

    public static let embyResumeCategoryId = "__emby_resume__"
    public static let embyLatestCategoryId = "__emby_latest__"
    public static let plexRecentlyAddedCategoryId = "__plex_recently_added__"

    public static let videoExtensions: Set<String> = [
        "mp4", "mkv", "mov", "m4v", "avi", "ts", "m2ts", "flv", "webm", "wmv", "rmvb", "m3u8", "iso",
    ]

    public static let subtitleExtensions: Set<String> = [
        "ass", "ssa", "srt", "vtt",
    ]

    private static let defaultConnectorSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }()

    private static let invalidCertDelegate = AllowInvalidCertSessionDelegate()
    private static let insecureTlsSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg, delegate: invalidCertDelegate, delegateQueue: nil)
    }()

    private static let strictManualRedirectDelegate = ManualRedirectSessionDelegate(allowInvalidCert: false)
    private static let strictManualRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg, delegate: strictManualRedirectDelegate, delegateQueue: nil)
    }()

    private static let insecureManualRedirectDelegate = ManualRedirectSessionDelegate(allowInvalidCert: true)
    private static let insecureManualRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg, delegate: insecureManualRedirectDelegate, delegateQueue: nil)
    }()

    private static func hasCustomURLProtocol(_ session: URLSession) -> Bool {
        (session.configuration.protocolClasses ?? []).contains { cls in
            let name = NSStringFromClass(cls)
            if name.hasPrefix("_Tt") { return true }
            return !name.hasPrefix("_") && !name.hasPrefix("NS")
        }
    }

    /// Returns a URLSession trusting self-signed TLS certificates when `allowInvalidCert == true`,
    /// while preserving custom test `URLProtocol` sessions when injected.
    public static func sessionFor(allowInvalidCert: Bool, fallback: URLSession? = nil) -> URLSession {
        let base = fallback ?? defaultConnectorSession
        guard allowInvalidCert else { return base }
        if hasCustomURLProtocol(base) {
            return base
        }
        return insecureTlsSession
    }

    private static func resolvedEmbyToken(for account: EmbyAccount, storage: IOSStorageManager) -> String {
        let inlineToken = account.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !inlineToken.isEmpty {
            return inlineToken
        }
        return storage.embyAccessToken(forAccountId: account.id)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Resolves the dynamic client version from `Bundle.main` (`CFBundleShortVersionString`),
    /// falling back to `"0.8.12"` in CLI/unit-test environments without a host app bundle.
    public static var clientAppVersion: String {
        let bundled = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return bundled.isEmpty ? "0.8.12" : bundled
    }

    public static func embyAuthorizationHeader(deviceId: String, token: String = "") -> String {
        let cleanDevice = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDevice = cleanDevice.isEmpty ? "marco-ios-v12" : cleanDevice
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenPart = cleanToken.isEmpty ? "" : ", Token=\"\(cleanToken)\""
        return "MediaBrowser Client=\"Marco Movie\", Device=\"iOS\", DeviceId=\"\(effectiveDevice)\", Version=\"\(clientAppVersion)\"\(tokenPart)"
    }

    public static func isVideoFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return videoExtensions.contains(ext)
    }

    public static func isSubtitleFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return subtitleExtensions.contains(ext)
    }

    public static func cleanMediaTitle(_ fileName: String) -> String {
        let decoded = fileName.removingPercentEncoding ?? fileName
        let leaf = (decoded as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (leaf as NSString).pathExtension.lowercased()
        if videoExtensions.contains(ext) {
            return (leaf as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return leaf
    }

    // MARK: - Emby / Jellyfin Structured Address Parsing & Normalization

    private static func cleanUserAddressInput(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{200D}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "／", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanEmbySubPath(_ rawPath: String) -> String {
        var clean = cleanUserAddressInput(rawPath)
        if clean.isEmpty || clean == "/" { return "" }
        if !clean.hasPrefix("/") { clean = "/\(clean)" }
        while clean.hasSuffix("/") { clean.removeLast() }
        let lower = clean.lowercased()
        if let webRange = lower.range(of: "/web/") {
            clean = String(clean[..<webRange.lowerBound])
            while clean.hasSuffix("/") { clean.removeLast() }
        } else if lower == "/web" || lower.hasSuffix("/web") {
            clean = String(clean.dropLast(4))
            while clean.hasSuffix("/") { clean.removeLast() }
        }
        return clean
    }

    /// Parses either a pasted web console URL (`https://emby.example:8443/emby/web/index.html#!/home`),
    /// full-width punctuation input, or bare host/IP into structured Emby/Jellyfin form components.
    public static func parseEmbyAddress(_ raw: String, defaultHttps: Bool = false) -> EmbyConnectionSpec {
        var cleaned = cleanUserAddressInput(raw)
        if cleaned.isEmpty {
            return EmbyConnectionSpec(useHttps: defaultHttps, host: "", path: "", port: defaultHttps ? 443 : 8096)
        }
        if let hashIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIdx])
        }
        if let qIdx = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<qIdx])
        }
        let lower = cleaned.lowercased()
        let hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        let probeStr = hasScheme ? cleaned : "\(defaultHttps ? "https" : "http")://\(cleaned)"
        guard let comps = URLComponents(string: probeStr), let host = comps.host, !host.isEmpty else {
            return EmbyConnectionSpec(useHttps: defaultHttps, host: cleaned, path: "", port: defaultHttps ? 443 : 8096)
        }
        let useHttps = hasScheme ? (comps.scheme?.lowercased() == "https") : defaultHttps
        let cleanPath = cleanEmbySubPath(comps.path)
        let resolvedPort: Int? = {
            if let p = comps.port, p > 0 { return p }
            if hasScheme { return useHttps ? 443 : 80 }
            return useHttps ? 443 : 8096
        }()
        return EmbyConnectionSpec(useHttps: useHttps, host: host, path: cleanPath, port: resolvedPort)
    }

    /// Composes a normalized HTTP(S) root URL from structured host, port, subpath, and HTTPS toggle.
    public static func composeEmbyAddress(
        useHttps: Bool,
        host: String,
        port: String = "",
        path: String = ""
    ) throws -> String {
        var trimmedHost = cleanUserAddressInput(host)
        guard !trimmedHost.isEmpty else {
            throw MarcoError.invalidFormat("请输入服务器主机地址")
        }
        if let hashIdx = trimmedHost.firstIndex(of: "#") {
            trimmedHost = String(trimmedHost[..<hashIdx])
        }
        if let qIdx = trimmedHost.firstIndex(of: "?") {
            trimmedHost = String(trimmedHost[..<qIdx])
        }
        let lowerHost = trimmedHost.lowercased()
        let hasScheme = lowerHost.contains("://")
        let defaultScheme = useHttps ? "https" : "http"
        let probeStr = hasScheme ? trimmedHost : "\(defaultScheme)://\(trimmedHost)"
        guard let parsed = URLComponents(string: probeStr),
              let parsedHost = parsed.host,
              !parsedHost.isEmpty
        else {
            throw MarcoError.invalidFormat("服务器地址格式无效，请填写域名或 IP")
        }
        if let scheme = parsed.scheme?.lowercased(), scheme != "http" && scheme != "https" {
            throw MarcoError.invalidFormat("仅支持 HTTP 或 HTTPS 协议")
        }

        let trimmedPort = cleanUserAddressInput(port)
        var resolvedPort: Int?
        if !trimmedPort.isEmpty {
            guard let p = Int(trimmedPort), (1...65535).contains(p) else {
                throw MarcoError.invalidFormat("端口号需为 1–65535 之间的数字")
            }
            resolvedPort = p
        } else if let p = parsed.port {
            resolvedPort = p
        }

        let mergedPath = path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? cleanEmbySubPath(parsed.path)
            : cleanEmbySubPath(path)

        let finalScheme = useHttps ? "https" : "http"
        let omitPort = resolvedPort == nil
            || (useHttps && resolvedPort == 443)
            || (!useHttps && resolvedPort == 80)

        var out = URLComponents()
        out.scheme = finalScheme
        out.host = parsedHost
        out.port = omitPort ? nil : resolvedPort
        out.path = mergedPath
        guard let built = out.string, !built.isEmpty else {
            throw MarcoError.invalidFormat("无法组合有效的服务器地址")
        }
        return built
    }

    private static func normalizeEmbyRootUrl(_ rawAddress: String) throws -> (url: URL, rawHadScheme: Bool, rawHadPort: Bool) {
        var cleaned = cleanUserAddressInput(rawAddress)
        guard !cleaned.isEmpty else {
            throw MarcoError.invalidFormat("请输入 Emby / Jellyfin 服务器地址")
        }
        if let hashIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIdx])
        }
        if let qIdx = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<qIdx])
        }
        let lower = cleaned.lowercased()
        let rawHadScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        let probeStr = rawHadScheme ? cleaned : "http://\(cleaned)"
        guard var comps = URLComponents(string: probeStr),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host,
              !host.isEmpty
        else {
            throw MarcoError.invalidFormat("请输入含有效域名或 IP 的服务器地址")
        }
        let rawHadPort = (comps.port != nil)
        comps.scheme = scheme
        comps.path = cleanEmbySubPath(comps.path)
        comps.query = nil
        comps.fragment = nil
        guard let finalUrl = comps.url else {
            throw MarcoError.invalidFormat("无效的服务器地址")
        }
        return (finalUrl, rawHadScheme, rawHadPort)
    }

    private static func effectivePort(for url: URL) -> Int {
        if let p = url.port { return p }
        return url.scheme?.lowercased() == "https" ? 443 : 80
    }

    private static func originString(for url: URL) -> String {
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()
        let port = effectivePort(for: url)
        return "\(scheme)://\(host):\(port)"
    }

    private static func isAllowedSameHostRedirect(origin: URL, next: URL) -> Bool {
        guard let origScheme = origin.scheme?.lowercased(),
              let nextScheme = next.scheme?.lowercased(),
              (nextScheme == "http" || nextScheme == "https"),
              let origHost = origin.host?.lowercased(),
              let nextHost = next.host?.lowercased(),
              origHost == nextHost
        else {
            return false
        }
        if origScheme == nextScheme {
            return effectivePort(for: origin) == effectivePort(for: next)
        }
        // Allow HTTP -> HTTPS upgrade on same host; strictly forbid HTTPS -> HTTP downgrade with credentials.
        return origScheme == "http" && nextScheme == "https"
    }

    private static func isTlsHandshakeError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            let tlsCodes: Set<Int> = [
                NSURLErrorSecureConnectionFailed,
                NSURLErrorServerCertificateHasBadDate,
                NSURLErrorServerCertificateUntrusted,
                NSURLErrorServerCertificateHasUnknownRoot,
                NSURLErrorServerCertificateNotYetValid,
                NSURLErrorClientCertificateRejected,
                NSURLErrorClientCertificateRequired,
            ]
            return tlsCodes.contains(ns.code)
        }
        return false
    }

    private static func probeHttpEmbyHint(forHttpsBase httpsBase: URL, isJellyfin: Bool) async -> String {
        let basePath = httpsBase.path == "/" ? "" : httpsBase.path
        let fallbackPort = (httpsBase.port != nil && httpsBase.port != 443) ? (httpsBase.port ?? 8096) : 8096
        var candidateUris: [URL] = []
        if var c1 = URLComponents(url: httpsBase, resolvingAgainstBaseURL: false) {
            c1.scheme = "http"
            c1.port = fallbackPort
            c1.path = "\(basePath)/System/Info/Public"
            c1.query = nil
            c1.fragment = nil
            if let u = c1.url { candidateUris.append(u) }
        }
        if fallbackPort != 8096, var c2 = URLComponents(url: httpsBase, resolvingAgainstBaseURL: false) {
            c2.scheme = "http"
            c2.port = 8096
            c2.path = isJellyfin ? "/System/Info/Public" : "/emby/System/Info/Public"
            c2.query = nil
            c2.fragment = nil
            if let u = c2.url { candidateUris.append(u) }
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 4
        cfg.httpShouldSetCookies = false
        let probeSession = URLSession(configuration: cfg)
        defer { probeSession.invalidateAndCancel() }

        for probeUrl in candidateUris {
            var req = URLRequest(url: probeUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (data, resp) = try? await probeSession.marcoData(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               (obj["Id"] != nil || obj["ServerName"] != nil)
            {
                let serverName = (obj["ServerName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = serverName.isEmpty ? (isJellyfin ? "Jellyfin 服务" : "Emby 服务") : "「\(serverName)」"
                let host = probeUrl.host ?? ""
                let port = probeUrl.port ?? 8096
                return "该服务器未开启 HTTPS，已在 http://\(host):\(port) 检测到 \(title)，请关闭 HTTPS 开关并改用端口 \(port) 重试"
            }
        }
        return ""
    }

    private struct EmbyHttpStatusError: LocalizedError {
        let statusCode: Int
        let message: String
        var errorDescription: String? { message }
    }

    /// Sends an Emby/Jellyfin API request with manual same-host redirect handling that preserves
    /// `POST` bodies and `Authorization` / `X-Emby-Authorization` / `X-Emby-Token` headers.
    private static func embyApiRequest(
        baseUrl: URL,
        path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        token: String,
        deviceId: String,
        allowInvalidCert: Bool,
        injectedSession: URLSession? = nil
    ) async throws -> (resolvedBase: URL, json: [String: Any]) {
        let basePath = baseUrl.path == "/" ? "" : (baseUrl.path.hasSuffix("/") ? String(baseUrl.path.dropLast()) : baseUrl.path)
        let normPath = path.hasPrefix("/") ? path : "/\(path)"
        let cleanBaseStr: String = {
            var c = URLComponents(url: baseUrl, resolvingAgainstBaseURL: false)
            c?.path = basePath
            c?.query = nil
            c?.fragment = nil
            return c?.string ?? baseUrl.absoluteString
        }()
        guard let initialUrl = URL(string: "\(cleanBaseStr)\(normPath)") else {
            throw MarcoError.invalidFormat("无效的 Emby 请求路径")
        }

        let useCustomProtocol = injectedSession.map(hasCustomURLProtocol) ?? false
        let requestSession: URLSession
        var ephemeralSession: URLSession?
        if useCustomProtocol, let injected = injectedSession {
            let delegate = ManualRedirectSessionDelegate(allowInvalidCert: allowInvalidCert)
            let ephemeral = URLSession(configuration: injected.configuration, delegate: delegate, delegateQueue: nil)
            requestSession = ephemeral
            ephemeralSession = ephemeral
        } else {
            requestSession = allowInvalidCert ? insecureManualRedirectSession : strictManualRedirectSession
        }
        defer { ephemeralSession?.finishTasksAndInvalidate() }

        let authHeader = embyAuthorizationHeader(deviceId: deviceId, token: token)
        var currentMethod = body != nil ? "POST" : method
        var currentBodyData: Data? = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        var currentUrl = initialUrl
        var activeBase = baseUrl

        for _ in 0..<6 {
            var req = URLRequest(url: currentUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = currentMethod
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(authHeader, forHTTPHeaderField: "X-Emby-Authorization")
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
            if !token.isEmpty {
                req.setValue(token, forHTTPHeaderField: "X-Emby-Token")
            }
            if let data = currentBodyData {
                req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                req.httpBody = data
            }

            let (data, resp) = try await requestSession.marcoData(for: req)
            guard let http = resp as? HTTPURLResponse else {
                let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                return (activeBase, parsed)
            }
            let status = http.statusCode
            if [301, 302, 303, 307, 308].contains(status) {
                guard let rawLocation = http.value(forHTTPHeaderField: "Location")?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    !rawLocation.isEmpty,
                    let nextUrl = URL(string: rawLocation, relativeTo: currentUrl)?.absoluteURL
                else {
                    throw MarcoError.networkFailure("Emby 重定向地址缺失（HTTP \(status)）")
                }
                guard isAllowedSameHostRedirect(origin: activeBase, next: nextUrl) else {
                    throw MarcoError.networkFailure("拒绝跨源或降级重定向，请检查服务器地址配置")
                }
                if nextUrl.scheme?.lowercased() != activeBase.scheme?.lowercased() {
                    var updated = URLComponents(url: activeBase, resolvingAgainstBaseURL: false)
                    updated?.scheme = nextUrl.scheme?.lowercased()
                    updated?.port = nextUrl.port
                    if let u = updated?.url { activeBase = u }
                }
                if status == 303 {
                    currentMethod = "GET"
                    currentBodyData = nil
                }
                currentUrl = nextUrl
                continue
            }

            if status == 401 || status == 403 {
                throw EmbyHttpStatusError(statusCode: status, message: "认证失败或权限不足（HTTP \(status)），请检查用户名、密码或 API Token")
            }
            if !(200...299).contains(status) {
                throw EmbyHttpStatusError(statusCode: status, message: "服务器返回 HTTP \(status)")
            }
            if data.isEmpty {
                return (activeBase, [:])
            }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw MarcoError.invalidFormat("服务器返回的不是有效的 JSON 数据")
            }
            return (activeBase, json)
        }
        throw MarcoError.networkFailure("Emby 重定向次数过多")
    }

    // MARK: - Top-Level Dispatchers (home / list / detail / resolve)

    public static func home(
        site: CmsSite,
        storage: IOSStorageManager,
        session: URLSession
    ) async throws -> SiteHomePayload {
        if site.api.hasPrefix(embyPrefix) {
            let key = String(site.api.dropFirst(embyPrefix.count))
            guard let account = storage.embyAccounts().first(where: { $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 Emby 账号配置")
            }
            let token = resolvedEmbyToken(for: account, storage: storage)
            let deviceId = account.deviceId.isEmpty ? storage.embyDeviceId() : account.deviceId
            return try await embyOrJellyfinHome(
                baseUrl: account.baseUrl,
                userId: account.userId,
                token: token,
                deviceId: deviceId,
                isJellyfin: false,
                allowInvalidCert: account.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(jellyfinPrefix) {
            let key = String(site.api.dropFirst(jellyfinPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .jellyfin && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 Jellyfin 账号配置")
            }
            let token = storage.mediaLibrarySecret(for: acc)
            let deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
            return try await embyOrJellyfinHome(
                baseUrl: acc.baseUrl,
                userId: acc.userId,
                token: token,
                deviceId: deviceId,
                isJellyfin: true,
                allowInvalidCert: acc.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(plexPrefix) {
            let key = String(site.api.dropFirst(plexPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .plex && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 Plex 账号配置")
            }
            let token = storage.mediaLibrarySecret(for: acc)
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            return try await plexHome(
                account: acc,
                token: token,
                clientIdentifier: storage.plexClientIdentifier(),
                session: effectiveSession
            )
        }
        if site.api.hasPrefix(webdavPrefix) {
            let key = String(site.api.dropFirst(webdavPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .webdav && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 WebDAV 媒体库配置")
            }
            let pass = storage.mediaLibrarySecret(for: acc)
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            let listing = try await webdavList(account: acc, password: pass, subPath: acc.path, query: "", session: effectiveSession)
            return SiteHomePayload(categories: [CmsCategory(id: acc.path, name: "根目录")], listing: listing)
        }
        if site.api.hasPrefix(alistPrefix) {
            let key = String(site.api.dropFirst(alistPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .alist && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 AList 媒体库配置")
            }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            let rootPath = acc.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : acc.path
            let listing = try await alistList(
                account: acc,
                storage: storage,
                path: rootPath,
                query: "",
                page: 1,
                session: effectiveSession
            )
            return SiteHomePayload(categories: [CmsCategory(id: rootPath, name: "根目录")], listing: listing)
        }
        if site.api.hasPrefix(smbPrefix) {
            let key = String(site.api.dropFirst(smbPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的 SMB 共享配置")
            }
            let pass = storage.mediaLibrarySecret(for: acc)
            let listing = try await smbList(account: acc, password: pass, relativePath: acc.path)
            return SiteHomePayload(categories: [CmsCategory(id: acc.path, name: acc.shareName.isEmpty ? "共享目录" : acc.shareName)], listing: listing)
        }
        if site.api.hasPrefix(localPrefix) {
            let key = String(site.api.dropFirst(localPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .local && $0.key == key }) else {
                throw MarcoError.unsupportedSite("未找到对应的本机媒体目录配置")
            }
            let listing = localList(account: acc, subPath: "", storage: storage)
            return SiteHomePayload(categories: [CmsCategory(id: "", name: acc.label)], listing: listing)
        }
        if site.api.hasPrefix(cloudPrefix) {
            let key = String(site.api.dropFirst(cloudPrefix.count))
            guard let acc = resolveCloudAccount(key: key, storage: storage) else {
                throw MarcoError.unsupportedSite("未找到对应的个人网盘配置")
            }
            let lib = PersonalNetdiskLibrary(storage: storage, session: session)
            let pageResult = try await lib.listFolder(
                provider: acc.provider,
                folderId: acc.rootFolderId,
                page: 1,
                driveId: acc.driveId
            )
            let listing = cloudPageToListing(pageResult, query: "")
            return SiteHomePayload(
                categories: [CmsCategory(id: acc.rootFolderId, name: acc.displayName)],
                listing: listing
            )
        }
        throw MarcoError.unsupportedSite("不支持的外部媒体库协议")
    }

    public static func list(
        site: CmsSite,
        categoryId: String,
        query: String,
        page: Int,
        storage: IOSStorageManager,
        session: URLSession
    ) async throws -> CmsListing {
        if site.api.hasPrefix(embyPrefix) {
            let key = String(site.api.dropFirst(embyPrefix.count))
            guard let acc = storage.embyAccounts().first(where: { $0.key == key }) else { return CmsListing() }
            let token = resolvedEmbyToken(for: acc, storage: storage)
            let deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
            return try await embyOrJellyfinList(
                baseUrl: acc.baseUrl,
                userId: acc.userId,
                token: token,
                deviceId: deviceId,
                parentId: categoryId,
                query: query,
                page: page,
                allowInvalidCert: acc.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(jellyfinPrefix) {
            let key = String(site.api.dropFirst(jellyfinPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .jellyfin && $0.key == key }) else { return CmsListing() }
            let deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
            return try await embyOrJellyfinList(
                baseUrl: acc.baseUrl,
                userId: acc.userId,
                token: storage.mediaLibrarySecret(for: acc),
                deviceId: deviceId,
                parentId: categoryId,
                query: query,
                page: page,
                allowInvalidCert: acc.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(plexPrefix) {
            let key = String(site.api.dropFirst(plexPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .plex && $0.key == key }) else { return CmsListing() }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            return try await plexList(
                account: acc,
                token: storage.mediaLibrarySecret(for: acc),
                clientIdentifier: storage.plexClientIdentifier(),
                sectionKey: categoryId,
                query: query,
                page: max(1, page),
                session: effectiveSession
            )
        }
        if site.api.hasPrefix(webdavPrefix) {
            let key = String(site.api.dropFirst(webdavPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .webdav && $0.key == key }) else { return CmsListing() }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            return try await webdavList(
                account: acc,
                password: storage.mediaLibrarySecret(for: acc),
                subPath: categoryId,
                query: query,
                session: effectiveSession
            )
        }
        if site.api.hasPrefix(alistPrefix) {
            let key = String(site.api.dropFirst(alistPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .alist && $0.key == key }) else { return CmsListing() }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            let effectivePath = categoryId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (acc.path.isEmpty ? "/" : acc.path)
                : categoryId
            return try await alistList(
                account: acc,
                storage: storage,
                path: effectivePath,
                query: query,
                page: max(1, page),
                session: effectiveSession
            )
        }
        if site.api.hasPrefix(smbPrefix) {
            let key = String(site.api.dropFirst(smbPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == key }) else { return CmsListing() }
            var listing = try await smbList(
                account: acc,
                password: storage.mediaLibrarySecret(for: acc),
                relativePath: categoryId
            )
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmedQuery.isEmpty {
                listing.videos = listing.videos.filter { $0.title.lowercased().contains(trimmedQuery) }
            }
            return listing
        }
        if site.api.hasPrefix(localPrefix) {
            let key = String(site.api.dropFirst(localPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .local && $0.key == key }) else { return CmsListing() }
            var listing = localList(account: acc, subPath: categoryId, storage: storage)
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmedQuery.isEmpty {
                listing.videos = listing.videos.filter { $0.title.lowercased().contains(trimmedQuery) }
            }
            return listing
        }
        if site.api.hasPrefix(cloudPrefix) {
            let key = String(site.api.dropFirst(cloudPrefix.count))
            guard let acc = resolveCloudAccount(key: key, storage: storage) else { return CmsListing() }
            let targetFolder = categoryId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? acc.rootFolderId
                : categoryId.trimmingCharacters(in: .whitespacesAndNewlines)
            let lib = PersonalNetdiskLibrary(storage: storage, session: session)
            let pageResult = try await lib.listFolder(
                provider: acc.provider,
                folderId: targetFolder,
                page: max(1, page),
                driveId: acc.driveId
            )
            return cloudPageToListing(pageResult, query: query)
        }
        return CmsListing()
    }

    public static func detail(
        site: CmsSite,
        fallback: CmsVideo,
        storage: IOSStorageManager,
        session: URLSession
    ) async throws -> CmsVideo {
        if site.api.hasPrefix(embyPrefix) {
            let key = String(site.api.dropFirst(embyPrefix.count))
            guard let acc = storage.embyAccounts().first(where: { $0.key == key }) else { return fallback }
            let token = resolvedEmbyToken(for: acc, storage: storage)
            let deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
            return try await embyOrJellyfinDetail(
                baseUrl: acc.baseUrl,
                userId: acc.userId,
                token: token,
                deviceId: deviceId,
                fallback: fallback,
                scheme: "mmemby",
                accountKey: key,
                allowInvalidCert: acc.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(jellyfinPrefix) {
            let key = String(site.api.dropFirst(jellyfinPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .jellyfin && $0.key == key }) else { return fallback }
            let deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
            return try await embyOrJellyfinDetail(
                baseUrl: acc.baseUrl,
                userId: acc.userId,
                token: storage.mediaLibrarySecret(for: acc),
                deviceId: deviceId,
                fallback: fallback,
                scheme: "mmjellyfin",
                accountKey: key,
                allowInvalidCert: acc.allowInvalidCert,
                session: session
            )
        }
        if site.api.hasPrefix(plexPrefix) {
            let key = String(site.api.dropFirst(plexPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .plex && $0.key == key }) else { return fallback }
            let token = storage.mediaLibrarySecret(for: acc)
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            return try await plexDetail(
                account: acc,
                token: token,
                clientIdentifier: storage.plexClientIdentifier(),
                fallback: fallback,
                session: effectiveSession
            )
        }
        if site.api.hasPrefix(webdavPrefix) {
            if !fallback.lines.isEmpty && fallback.lines.contains(where: { !$0.episodes.isEmpty }) {
                return fallback
            }
            let key = String(site.api.dropFirst(webdavPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .webdav && $0.key == key }),
                  !fallback.id.isEmpty
            else { return fallback }
            let pass = storage.mediaLibrarySecret(for: acc)
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            var authHeaders: [String: String] = [:]
            if !acc.username.isEmpty || !pass.isEmpty {
                authHeaders["Authorization"] = "Basic \(Data("\(acc.username):\(pass)".utf8).base64EncodedString())"
            }
            // Attempt to re-enumerate parent directory so sibling episodes & subtitles are reconstructed.
            if let parentSub = webdavParentSubPath(forItemId: fallback.id, baseUrl: acc.baseUrl),
               let listing = try? await webdavList(account: acc, password: pass, subPath: parentSub, query: "", session: effectiveSession),
               let matched = listing.videos.first(where: { $0.id == fallback.id })
            {
                return matched
            }
            let leaf = (fallback.id as NSString).lastPathComponent
            let ext = (leaf as NSString).pathExtension.lowercased()
            let ep = CmsEpisode(
                name: fallback.title.isEmpty ? cleanMediaTitle(leaf) : fallback.title,
                url: fallback.id,
                headers: authHeaders,
                originalFileName: leaf,
                allowInvalidCert: acc.allowInvalidCert,
                containerHint: ext
            )
            return copyVideo(fallback, lines: [CmsLine(name: "WebDAV 原画", episodes: [ep])])
        }
        if site.api.hasPrefix(alistPrefix) {
            if !fallback.lines.isEmpty && fallback.lines.contains(where: { !$0.episodes.isEmpty }) {
                return fallback
            }
            let key = String(site.api.dropFirst(alistPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .alist && $0.key == key }),
                  !fallback.id.isEmpty
            else { return fallback }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            let parentDir = parentDirectoryPath(of: fallback.id, leadingSlash: true)
            if let listing = try? await alistList(account: acc, storage: storage, path: parentDir, query: "", page: 1, session: effectiveSession),
               let matched = listing.videos.first(where: { $0.id == fallback.id })
            {
                return matched
            }
            let leaf = (fallback.id as NSString).lastPathComponent
            let playUrl = "mmalist://play?key=\(qEnc(acc.key))&path=\(qEnc(fallback.id))"
            let ep = CmsEpisode(
                name: fallback.title.isEmpty ? cleanMediaTitle(leaf) : fallback.title,
                url: playUrl,
                originalFileName: leaf,
                directoryPath: parentDir,
                allowInvalidCert: acc.allowInvalidCert,
                containerHint: (leaf as NSString).pathExtension.lowercased()
            )
            return copyVideo(fallback, lines: [CmsLine(name: "AList 原画", episodes: [ep])])
        }
        if site.api.hasPrefix(smbPrefix) {
            if !fallback.lines.isEmpty && fallback.lines.contains(where: { !$0.episodes.isEmpty }) {
                return fallback
            }
            let key = String(site.api.dropFirst(smbPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == key }),
                  !fallback.id.isEmpty
            else { return fallback }
            let pass = storage.mediaLibrarySecret(for: acc)
            let parentDir = parentDirectoryPath(of: fallback.id, leadingSlash: false)
            if let listing = try? await smbList(account: acc, password: pass, relativePath: parentDir),
               let matched = listing.videos.first(where: { $0.id == fallback.id })
            {
                return matched
            }
            let leaf = (fallback.id as NSString).lastPathComponent
            let playUrl = "mmsmb://play?key=\(qEnc(acc.key))&path=\(qEnc(fallback.id))"
            let ep = CmsEpisode(
                name: fallback.title.isEmpty ? cleanMediaTitle(leaf) : fallback.title,
                url: playUrl,
                originalFileName: leaf,
                directoryPath: parentDir,
                containerHint: (leaf as NSString).pathExtension.lowercased()
            )
            return copyVideo(fallback, lines: [CmsLine(name: "SMB2 直连", episodes: [ep])])
        }
        if site.api.hasPrefix(localPrefix) {
            if !fallback.lines.isEmpty && fallback.lines.contains(where: { !$0.episodes.isEmpty }) {
                return fallback
            }
            let key = String(site.api.dropFirst(localPrefix.count))
            guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .local && $0.key == key }),
                  !fallback.id.isEmpty
            else { return fallback }
            let listing = localList(account: acc, subPath: "", storage: storage)
            if let matched = listing.videos.first(where: { $0.id == fallback.id }) {
                return matched
            }
            let leaf = (fallback.id as NSString).lastPathComponent
            let playUrl = "mmlocal://play?key=\(qEnc(acc.key))&path=\(qEnc(fallback.id))"
            let ep = CmsEpisode(
                name: fallback.title.isEmpty ? cleanMediaTitle(leaf) : fallback.title,
                url: playUrl,
                originalFileName: leaf,
                containerHint: (leaf as NSString).pathExtension.lowercased()
            )
            return copyVideo(fallback, lines: [CmsLine(name: "本地原画", episodes: [ep])])
        }
        if site.api.hasPrefix(cloudPrefix) {
            if !fallback.lines.isEmpty && fallback.lines.contains(where: { !$0.episodes.isEmpty }) {
                return fallback
            }
            let key = String(site.api.dropFirst(cloudPrefix.count))
            guard let acc = resolveCloudAccount(key: key, storage: storage), !fallback.id.isEmpty else {
                return fallback
            }
            let playUrl = buildCloudEpisodeUrl(
                provider: acc.provider,
                fileId: fallback.id,
                name: fallback.title,
                driveId: acc.driveId
            )
            let epTitle = fallback.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let line = CmsLine(
                name: "\(acc.provider.displayName)原画",
                episodes: [CmsEpisode(name: epTitle.isEmpty ? "正片" : epTitle, url: playUrl)]
            )
            return copyVideo(fallback, lines: [line])
        }
        return fallback
    }

    public static func resolve(
        site: CmsSite,
        episode: CmsEpisode,
        storage: IOSStorageManager,
        session: URLSession,
        rangeProxy: NetdiskRangeProxyServer? = nil,
        headerProxy: LocalHeaderProxyServer? = nil
    ) async throws -> CmsEpisode {
        let lower = episode.url.lowercased()
        if lower.hasPrefix("mmemby://play?") || lower.hasPrefix("mmjellyfin://play?") {
            let isJf = lower.hasPrefix("mmjellyfin://")
            guard let comps = URLComponents(string: episode.url),
                  let key = comps.queryItems?.first(where: { $0.name == "key" })?.value,
                  let itemId = comps.queryItems?.first(where: { $0.name == "id" })?.value
            else { return episode }
            let wantedSourceId = comps.queryItems?.first(where: { $0.name == "source" })?.value ?? ""
            let baseUrl: String
            let userId: String
            let token: String
            let deviceId: String
            let allowInvalidCert: Bool
            if isJf {
                guard let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .jellyfin && $0.key == key }) else { return episode }
                baseUrl = acc.baseUrl
                userId = acc.userId
                token = storage.mediaLibrarySecret(for: acc)
                deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
                allowInvalidCert = acc.allowInvalidCert
            } else {
                guard let acc = storage.embyAccounts().first(where: { $0.key == key }) else { return episode }
                baseUrl = acc.baseUrl
                userId = acc.userId
                token = resolvedEmbyToken(for: acc, storage: storage)
                deviceId = acc.deviceId.isEmpty ? storage.embyDeviceId() : acc.deviceId
                allowInvalidCert = acc.allowInvalidCert
            }
            return try await resolveEmbyOrJellyfinEpisode(
                episode: episode,
                accountKey: key,
                isJellyfin: isJf,
                baseUrl: baseUrl,
                userId: userId,
                token: token,
                deviceId: deviceId,
                itemId: itemId,
                wantedSourceId: wantedSourceId,
                allowInvalidCert: allowInvalidCert,
                session: session
            )
        }
        if lower.hasPrefix("mmplex://play?") || lower.hasPrefix("mmplex://transcode?") {
            guard let comps = URLComponents(string: episode.url),
                  let key = comps.queryItems?.first(where: { $0.name == "key" })?.value,
                  let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .plex && $0.key == key })
            else { return episode }
            let token = storage.mediaLibrarySecret(for: acc)
            let cleanBase = normalizeHttpBaseUrl(acc.baseUrl)
            let headers: [String: String] = token.isEmpty ? [:] : ["X-Plex-Token": token]
            let ratingKey = comps.queryItems?.first(where: { $0.name == "ratingKey" })?.value ?? ""
            let partKey = comps.queryItems?.first(where: { $0.name == "partKey" })?.value ?? ""
            let mediaIndex = comps.queryItems?.first(where: { $0.name == "mediaIndex" })?.value ?? "0"
            let forceTranscode = lower.hasPrefix("mmplex://transcode?")
            let finalUrl: String
            if !forceTranscode && !partKey.isEmpty {
                let sep = partKey.contains("?") ? "&" : "?"
                let tokenPart = token.isEmpty ? "" : "\(sep)X-Plex-Token=\(qEnc(token))"
                finalUrl = "\(cleanBase)\(partKey)\(tokenPart)"
            } else if !ratingKey.isEmpty {
                let clientId = storage.plexClientIdentifier()
                finalUrl = plexUniversalTranscodeUrl(
                    cleanBase: cleanBase,
                    ratingKey: ratingKey,
                    mediaIndex: mediaIndex,
                    token: token,
                    clientIdentifier: clientId
                )
            } else {
                return episode
            }
            return CmsEpisode(
                name: episode.name,
                url: finalUrl,
                headers: headers,
                originalFileName: episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: episode.subtitleUrls,
                allowInvalidCert: acc.allowInvalidCert,
                externalSubtitles: episode.externalSubtitles,
                containerHint: forceTranscode ? "m3u8" : episode.containerHint,
                audioCodecHint: episode.audioCodecHint
            )
        }
        if lower.hasPrefix("mmalist://play?") {
            guard let comps = URLComponents(string: episode.url),
                  let key = comps.queryItems?.first(where: { $0.name == "key" })?.value,
                  let path = comps.queryItems?.first(where: { $0.name == "path" })?.value,
                  let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .alist && $0.key == key })
            else { return episode }
            let effectiveSession = sessionFor(allowInvalidCert: acc.allowInvalidCert, fallback: session)
            return try await resolveAListEpisode(
                episode: episode,
                account: acc,
                path: path,
                storage: storage,
                session: effectiveSession
            )
        }
        if lower.hasPrefix("mmsmb://play?") {
            guard let comps = URLComponents(string: episode.url),
                  let key = comps.queryItems?.first(where: { $0.name == "key" })?.value,
                  let path = comps.queryItems?.first(where: { $0.name == "path" })?.value,
                  let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == key })
            else {
                throw MarcoError.unsupportedSite("未找到对应的 SMB 共享配置")
            }
            let password = storage.mediaLibrarySecret(for: acc)
            let parsed = Smb2Client.parseAddress(
                acc.host.isEmpty ? acc.baseUrl : acc.host,
                shareName: acc.shareName,
                port: acc.port,
                username: acc.username,
                domain: acc.domain
            )
            let registered = try await SmbMediaStreamProxy.shared.registerFile(
                host: parsed.host,
                port: parsed.port,
                share: parsed.share,
                username: parsed.username,
                password: password,
                domain: parsed.domain,
                relativePath: path
            )
            // Register any sibling SMB external subtitles on the loopback proxy too.
            var resolvedSubUrls: [String] = []
            var resolvedSubs: [ExternalSubtitleTrack] = []
            for sub in episode.externalSubtitles {
                if sub.url.lowercased().hasPrefix("mmsmb://sub?"),
                   let subComps = URLComponents(string: sub.url),
                   let subPath = subComps.queryItems?.first(where: { $0.name == "path" })?.value,
                   let subReg = try? await SmbMediaStreamProxy.shared.registerFile(
                       host: parsed.host,
                       port: parsed.port,
                       share: parsed.share,
                       username: parsed.username,
                       password: password,
                       domain: parsed.domain,
                       relativePath: subPath
                   )
                {
                    let subHttpUrl = subReg.proxyUrl.absoluteString
                    resolvedSubUrls.append(subHttpUrl)
                    var copy = sub
                    copy.url = subHttpUrl
                    resolvedSubs.append(copy)
                } else {
                    resolvedSubUrls.append(sub.url)
                    resolvedSubs.append(sub)
                }
            }
            let ext = (path as NSString).pathExtension.lowercased()
            return CmsEpisode(
                name: episode.name,
                url: registered.proxyUrl.absoluteString,
                headers: [:],
                originalFileName: episode.originalFileName.isEmpty ? (path as NSString).lastPathComponent : episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: resolvedSubUrls.isEmpty ? episode.subtitleUrls : resolvedSubUrls,
                externalSubtitles: resolvedSubs,
                containerHint: episode.containerHint.isEmpty ? ext : episode.containerHint,
                audioCodecHint: episode.audioCodecHint
            )
        }
        if lower.hasPrefix("mmlocal://play?") {
            if let comps = URLComponents(string: episode.url),
               let rawPath = comps.queryItems?.first(where: { $0.name == "path" })?.value
            {
                let accountKey = comps.queryItems?.first(where: { $0.name == "key" })?.value ?? ""
                var resolvedFileUrl = URL(fileURLWithPath: rawPath)
                if !accountKey.isEmpty,
                   let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .local && $0.key == accountKey })
                {
                    if acc.extra["mode"] == "files" {
                        if let imported = storage.localImportedFiles(for: acc).first(where: { $0.path == rawPath }),
                           !imported.bookmarkBase64.isEmpty,
                           let resolved = storage.resolveSecurityScopedBookmark(base64: imported.bookmarkBase64)
                        {
                            resolvedFileUrl = resolved.url
                            LocalSecurityScopeRetention.shared.retain(key: resolved.url.path, stop: resolved.stopAccess)
                        }
                    } else if let resolved = storage.resolveLocalAccountUrl(acc) {
                        LocalSecurityScopeRetention.shared.retain(key: acc.key, stop: resolved.stopAccess)
                        if !FileManager.default.fileExists(atPath: rawPath) {
                            let leaf = (rawPath as NSString).lastPathComponent
                            let candidate = resolved.url.appendingPathComponent(leaf)
                            if FileManager.default.fileExists(atPath: candidate.path) {
                                resolvedFileUrl = candidate
                            }
                        }
                    }
                }
                let ext = resolvedFileUrl.pathExtension.lowercased()
                var resolvedSubUrls = episode.subtitleUrls
                var resolvedExtSubs = episode.externalSubtitles
                if resolvedSubUrls.isEmpty && resolvedExtSubs.isEmpty {
                    let parentDir = resolvedFileUrl.deletingLastPathComponent()
                    let videoStem = resolvedFileUrl.deletingPathExtension().lastPathComponent.lowercased()
                    if let siblings = try? FileManager.default.contentsOfDirectory(atPath: parentDir.path) {
                        for name in siblings.sorted() where !name.hasPrefix(".") && isSubtitleFileName(name) {
                            let subUrl = parentDir.appendingPathComponent(name)
                            let subStem = subUrl.deletingPathExtension().lastPathComponent.lowercased()
                            if subStem == videoStem || subStem.hasPrefix(videoStem + ".") || subStem.hasPrefix(videoStem + "_") || subStem.hasPrefix(videoStem + "-") || subStem.hasPrefix(videoStem + " ") {
                                let urlStr = subUrl.absoluteString
                                resolvedSubUrls.append(urlStr)
                                resolvedExtSubs.append(
                                    ExternalSubtitleTrack(
                                        title: name,
                                        format: subUrl.pathExtension.lowercased(),
                                        url: urlStr,
                                        isDefault: resolvedExtSubs.isEmpty
                                    )
                                )
                            }
                        }
                    }
                }
                return CmsEpisode(
                    name: episode.name,
                    url: resolvedFileUrl.absoluteString,
                    originalFileName: episode.originalFileName.isEmpty ? resolvedFileUrl.lastPathComponent : episode.originalFileName,
                    directoryPath: episode.directoryPath,
                    subtitleUrls: resolvedSubUrls,
                    externalSubtitles: resolvedExtSubs,
                    containerHint: episode.containerHint.isEmpty ? ext : episode.containerHint,
                    audioCodecHint: episode.audioCodecHint
                )
            }
        }
        if lower.hasPrefix("mmcloudlib://") || site.api.hasPrefix(cloudPrefix) {
            if let parsed = parseCloudEpisodeUrl(episode.url, fallbackName: episode.name) {
                let lib = PersonalNetdiskLibrary(storage: storage, session: session)
                let resolved = try await lib.resolveFile(
                    parsed,
                    rangeProxy: rangeProxy,
                    headerProxy: headerProxy
                )
                return CmsEpisode(
                    name: episode.name,
                    url: resolved.playableUrl.absoluteString,
                    headers: resolved.headers,
                    originalFileName: episode.originalFileName.isEmpty ? parsed.name : episode.originalFileName,
                    directoryPath: episode.directoryPath,
                    subtitleUrls: episode.subtitleUrls,
                    externalSubtitles: episode.externalSubtitles,
                    containerHint: episode.containerHint.isEmpty ? (parsed.name as NSString).pathExtension.lowercased() : episode.containerHint,
                    audioCodecHint: episode.audioCodecHint
                )
            }
            if lower.hasPrefix("mmcloudlib://") {
                throw MarcoError.invalidFormat("无效的个人网盘播放地址")
            }
        }
        return episode
    }

    // MARK: - Production Authentication & Connectivity Verification Helpers

    private static func normalizeHttpBaseUrl(_ raw: String) -> String {
        let trimmed = cleanUserAddressInput(raw)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    /// Authenticates against an Emby or Jellyfin server using smart base path probing
    /// (`/emby` / `/jellyfin` / `:8096`), persistent `DeviceId`, same-host safe redirects,
    /// and HTTP-vs-HTTPS TLS handshake diagnostics.
    public static func authenticateEmbyOrJellyfin(
        baseUrl: String,
        username: String,
        password: String,
        isJellyfin: Bool = false,
        allowInvalidCert: Bool = false,
        deviceId: String = "",
        session: URLSession? = nil
    ) async throws -> EmbyAuthResult {
        let serviceLabel = isJellyfin ? "Jellyfin" : "Emby"
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty else {
            throw MarcoError.invalidFormat("请输入 \(serviceLabel) 用户名")
        }
        let normalized = try normalizeEmbyRootUrl(baseUrl)
        let bareRoot = normalized.url
        let effectiveDevice = deviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "marco-ios-v12"
            : deviceId.trimmingCharacters(in: .whitespacesAndNewlines)

        let suffix = isJellyfin ? "/jellyfin" : "/emby"
        let userSpecifiedSuffix = bareRoot.path.lowercased().hasSuffix(suffix)
        var candidates: [URL] = []
        func appendCandidate(scheme: String? = nil, port: Int? = nil, extraPath: String = "") {
            guard var c = URLComponents(url: bareRoot, resolvingAgainstBaseURL: false) else { return }
            if let s = scheme { c.scheme = s }
            if let p = port { c.port = p }
            let baseP = c.path == "/" ? "" : c.path
            c.path = baseP + extraPath
            if let u = c.url, !candidates.contains(u) {
                candidates.append(u)
            }
        }

        if userSpecifiedSuffix {
            appendCandidate()
        } else if isJellyfin {
            appendCandidate()
            appendCandidate(extraPath: "/jellyfin")
        } else {
            appendCandidate(extraPath: "/emby")
            appendCandidate()
        }

        if !normalized.rawHadScheme && !normalized.rawHadPort && bareRoot.scheme?.lowercased() == "http" {
            if isJellyfin {
                appendCandidate(port: 8096)
                appendCandidate(port: 8096, extraPath: "/jellyfin")
            } else {
                appendCandidate(port: 8096, extraPath: "/emby")
                appendCandidate(port: 8096)
            }
        }

        var lastError: Error?
        var resolvedBase = bareRoot
        var authObj: [String: Any]?

        for (index, candidate) in candidates.enumerated() {
            do {
                let res = try await embyApiRequest(
                    baseUrl: candidate,
                    path: "/Users/AuthenticateByName",
                    method: "POST",
                    body: ["Username": cleanUser, "Pw": password],
                    token: "",
                    deviceId: effectiveDevice,
                    allowInvalidCert: allowInvalidCert,
                    injectedSession: session
                )
                resolvedBase = res.resolvedBase
                authObj = res.json
                break
            } catch let httpErr as EmbyHttpStatusError {
                lastError = httpErr
                if httpErr.statusCode == 401 || httpErr.statusCode == 403 {
                    throw MarcoError.networkFailure("\(serviceLabel) 认证失败（HTTP \(httpErr.statusCode)），请检查用户名或密码")
                }
                let hasMore = index + 1 < candidates.count
                if hasMore && (httpErr.statusCode == 404 || httpErr.statusCode == 405) {
                    continue
                }
                throw MarcoError.networkFailure("\(serviceLabel) 认证接口返回 HTTP \(httpErr.statusCode)")
            } catch {
                lastError = error
                if isTlsHandshakeError(error) && candidate.scheme?.lowercased() == "https" {
                    let hint = await probeHttpEmbyHint(forHttpsBase: candidate, isJellyfin: isJellyfin)
                    if !hint.isEmpty {
                        throw MarcoError.networkFailure(hint)
                    }
                    throw MarcoError.networkFailure(
                        "TLS 握手失败：该服务器端口可能使用的是 HTTP 协议，请关闭「HTTPS」并确认端口号（如 8096）；若为自签名 HTTPS 证书请开启「允许自签名证书」"
                    )
                }
                let hasMore = index + 1 < candidates.count
                if hasMore {
                    continue
                }
                throw error
            }
        }

        guard let obj = authObj else {
            throw lastError ?? MarcoError.networkFailure("无法连接到 \(serviceLabel) 服务器")
        }
        let accessToken = (obj["AccessToken"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let userObj = obj["User"] as? [String: Any]
        let userId = (userObj?["Id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !accessToken.isEmpty, !userId.isEmpty else {
            throw MarcoError.networkFailure("\(serviceLabel) 认证响应缺少 AccessToken 或 User.Id")
        }

        let serverNameCandidates: [String?] = [
            obj["ServerName"] as? String,
            obj["ServerId"] as? String,
            userObj?["Name"] as? String,
        ]
        let serverName = serverNameCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        let cleanResolvedBase = normalizeHttpBaseUrl(resolvedBase.absoluteString)
        return EmbyAuthResult(
            userId: userId,
            accessToken: accessToken,
            serverName: serverName,
            resolvedBaseUrl: cleanResolvedBase,
            deviceId: effectiveDevice
        )
    }

    /// Authenticates against the official Plex cloud sign-in endpoint (`POST /users/sign_in.json`) via `URLComponents`
    /// and returns the account `authToken`.
    public static func authenticatePlexAccount(
        username: String,
        password: String,
        clientIdentifier: String,
        session: URLSession? = nil
    ) async throws -> String {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !password.isEmpty else {
            throw MarcoError.invalidFormat("请输入 Plex 账号与密码")
        }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "plex.tv"
        comps.path = "/users/sign_in.json"
        guard let url = comps.url else {
            throw MarcoError.invalidFormat("无法构造 Plex 登录地址")
        }
        let effectiveSession = session ?? defaultConnectorSession
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Marco Movie", forHTTPHeaderField: "X-Plex-Product")
        req.setValue(clientAppVersion, forHTTPHeaderField: "X-Plex-Version")
        req.setValue("iOS", forHTTPHeaderField: "X-Plex-Platform")
        req.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        let form = "user%5Blogin%5D=\(qEnc(cleanUser))&user%5Bpassword%5D=\(qEnc(password))"
        req.httpBody = Data(form.utf8)

        let (data, resp) = try await effectiveSession.marcoData(for: req)
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw MarcoError.networkFailure("Plex 账号或密码错误（HTTP \(http.statusCode)）")
            }
            if !(200...299).contains(http.statusCode) {
                throw MarcoError.networkFailure("Plex 登录接口返回 HTTP \(http.statusCode)")
            }
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MarcoError.networkFailure("Plex 登录响应格式无效")
        }
        let userMap = obj["user"] as? [String: Any]
        let token = ((userMap?["authToken"] as? String)
            ?? (userMap?["authentication_token"] as? String)
            ?? (obj["authToken"] as? String)
            ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw MarcoError.networkFailure("Plex 登录未返回有效认证令牌")
        }
        return token
    }

    /// Discovers Plex Media Servers owned by or shared with the authenticated Plex account,
    /// preferring LAN direct non-relay connections.
    public static func discoverPlexServers(
        authToken: String,
        clientIdentifier: String,
        session: URLSession? = nil
    ) async throws -> [PlexDiscoveredServer] {
        let cleanToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw MarcoError.invalidFormat("缺少 Plex 认证令牌")
        }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "plex.tv"
        comps.path = "/api/v2/resources"
        comps.queryItems = [
            URLQueryItem(name: "includeHttps", value: "1"),
            URLQueryItem(name: "includeRelay", value: "1"),
            URLQueryItem(name: "includeIPv6", value: "1"),
        ]
        guard let url = comps.url else {
            throw MarcoError.invalidFormat("无法构造 Plex 资源发现地址")
        }
        let effectiveSession = session ?? defaultConnectorSession
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(cleanToken, forHTTPHeaderField: "X-Plex-Token")
        req.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        req.setValue("Marco Movie", forHTTPHeaderField: "X-Plex-Product")
        req.setValue(clientAppVersion, forHTTPHeaderField: "X-Plex-Version")
        req.setValue("iOS", forHTTPHeaderField: "X-Plex-Platform")

        let (data, resp) = try await effectiveSession.marcoData(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("Plex 服务器发现返回 HTTP \(http.statusCode)")
        }
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw MarcoError.networkFailure("Plex 资源发现响应格式无效")
        }

        var servers: [PlexDiscoveredServer] = []
        for row in arr {
            let provides = ((row["provides"] as? String) ?? "").lowercased()
            guard provides.contains("server") else { continue }
            let name = ((row["name"] as? String) ?? "Plex Server").trimmingCharacters(in: .whitespacesAndNewlines)
            let cid = ((row["clientIdentifier"] as? String) ?? UUID().uuidString).trimmingCharacters(in: .whitespacesAndNewlines)
            let srvToken = ((row["accessToken"] as? String) ?? cleanToken).trimmingCharacters(in: .whitespacesAndNewlines)
            let owned = (row["owned"] as? Bool) ?? ((row["owned"] as? NSNumber)?.intValue == 1)
            let rawConns = (row["connections"] as? [[String: Any]]) ?? []
            var connections: [PlexServerConnection] = []
            for c in rawConns {
                guard let uri = (c["uri"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !uri.isEmpty
                else { continue }
                let local = (c["local"] as? Bool) ?? ((c["local"] as? NSNumber)?.intValue == 1)
                let relay = (c["relay"] as? Bool) ?? ((c["relay"] as? NSNumber)?.intValue == 1)
                let proto = ((c["protocol"] as? String) ?? (uri.lowercased().hasPrefix("https") ? "https" : "http")).lowercased()
                connections.append(PlexServerConnection(uri: uri, local: local, relay: relay, protocolName: proto))
            }
            guard !connections.isEmpty else { continue }
            // Score: LAN direct > Remote direct > Relay (with HTTPS slightly preferred within same tier).
            let sortedConns = connections.sorted { lhs, rhs in
                func score(_ c: PlexServerConnection) -> Int {
                    if c.local && !c.relay { return c.protocolName == "http" ? 100 : 95 }
                    if !c.local && !c.relay { return c.protocolName == "https" ? 70 : 65 }
                    return 20
                }
                return score(lhs) > score(rhs)
            }
            servers.append(
                PlexDiscoveredServer(
                    name: name,
                    clientIdentifier: cid,
                    accessToken: srvToken.isEmpty ? cleanToken : srvToken,
                    owned: owned,
                    bestUri: sortedConns[0].uri,
                    connections: sortedConns
                )
            )
        }
        servers.sort { lhs, rhs in
            if lhs.owned != rhs.owned { return lhs.owned }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return servers
    }

    /// Authenticates against an AList / OpenList server using `POST /api/auth/login` and extracts `data.token`.
    public static func authenticateAList(
        baseUrl: String,
        username: String,
        password: String,
        allowInvalidCert: Bool = false,
        session: URLSession? = nil
    ) async throws -> String {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        guard !cleanBase.isEmpty,
              let url = URL(string: "\(cleanBase)/api/auth/login"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的 AList 服务器地址")
        }
        let effectiveSession = sessionFor(allowInvalidCert: allowInvalidCert, fallback: session)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
        ])
        let (data, resp) = try await effectiveSession.marcoData(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("AList 登录返回 HTTP \(http.statusCode)")
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MarcoError.networkFailure("AList 登录响应不是有效 JSON")
        }
        guard let code = (obj["code"] as? NSNumber)?.intValue, code == 200 else {
            let codeVal = (obj["code"] as? NSNumber)?.intValue ?? -1
            let msg = (obj["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw MarcoError.networkFailure(msg.isEmpty ? "AList 登录失败（错误码 \(codeVal)）" : msg)
        }
        let token = ((obj["data"] as? [String: Any])?["token"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            throw MarcoError.networkFailure("AList 登录未返回有效 Token")
        }
        return token
    }

    /// Verifies live connectivity & credentials for any supported external media library backend.
    public static func testConnectivity(
        kind: MediaLibraryKind,
        hostUrl: String,
        username: String,
        secret: String,
        shareName: String = "",
        rootPath: String = "/",
        port: Int = 445,
        domain: String = "",
        dirPassword: String = "",
        allowInvalidCert: Bool = false,
        session: URLSession? = nil
    ) async throws -> String {
        let effectiveSession = sessionFor(allowInvalidCert: allowInvalidCert, fallback: session)
        let cleanBase = normalizeHttpBaseUrl(hostUrl)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)

        switch kind {
        case .emby, .jellyfin:
            let label = (kind == .jellyfin) ? "Jellyfin" : "Emby"
            guard !cleanBase.isEmpty else {
                throw MarcoError.invalidFormat("请输入 \(label) 服务器地址")
            }
            if !cleanUser.isEmpty && !cleanSecret.isEmpty {
                do {
                    let auth = try await authenticateEmbyOrJellyfin(
                        baseUrl: cleanBase,
                        username: cleanUser,
                        password: secret,
                        isJellyfin: kind == .jellyfin,
                        allowInvalidCert: allowInvalidCert,
                        session: effectiveSession
                    )
                    let resolvedBase = auth.resolvedBaseUrl.isEmpty ? cleanBase : auth.resolvedBaseUrl
                    let viewsObj = try await getJson(
                        urlString: "\(resolvedBase)/Users/\(qEnc(auth.userId))/Views",
                        headers: [
                            "X-Emby-Token": auth.accessToken,
                            "X-Emby-Authorization": embyAuthorizationHeader(deviceId: auth.deviceId, token: auth.accessToken),
                            "Authorization": embyAuthorizationHeader(deviceId: auth.deviceId, token: auth.accessToken),
                        ],
                        session: effectiveSession
                    )
                    let items = (viewsObj["Items"] as? [[String: Any]]) ?? []
                    return "连接成功 · 发现 \(items.count) 个媒体库"
                } catch let authError {
                    if let viewsObj = try? await getJson(
                        urlString: "\(cleanBase)/Users/\(qEnc(cleanUser))/Views",
                        headers: ["X-Emby-Token": cleanSecret],
                        session: effectiveSession
                    ),
                        let items = viewsObj["Items"] as? [[String: Any]]
                    {
                        return "连接成功 · 发现 \(items.count) 个媒体库"
                    }
                    throw authError
                }
            } else if !cleanSecret.isEmpty {
                let infoObj = try await getJson(
                    urlString: "\(cleanBase)/System/Info/Public",
                    headers: ["X-Emby-Token": cleanSecret],
                    session: effectiveSession
                )
                let serverName = (infoObj["ServerName"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if let foldersUrl = URL(string: "\(cleanBase)/Library/VirtualFolders") {
                    var req = URLRequest(url: foldersUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                    req.httpMethod = "GET"
                    req.setValue(cleanSecret, forHTTPHeaderField: "X-Emby-Token")
                    if let (fData, fResp) = try? await effectiveSession.marcoData(for: req),
                       let fHttp = fResp as? HTTPURLResponse,
                       (200...299).contains(fHttp.statusCode),
                       let parsed = try? JSONSerialization.jsonObject(with: fData)
                    {
                        if let arr = parsed as? [[String: Any]] {
                            return "连接成功 · 发现 \(arr.count) 个媒体库"
                        }
                        if let dict = parsed as? [String: Any], let items = dict["Items"] as? [[String: Any]] {
                            return "连接成功 · 发现 \(items.count) 个媒体库"
                        }
                    }
                }
                return serverName.isEmpty ? "连接成功 · \(label) 服务在线" : "连接成功 · \(serverName)"
            } else {
                let infoObj = try await getJson(
                    urlString: "\(cleanBase)/System/Info/Public",
                    headers: [:],
                    session: effectiveSession
                )
                let serverName = (infoObj["ServerName"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return serverName.isEmpty ? "连接成功 · \(label) 服务在线" : "连接成功 · \(serverName)"
            }

        case .plex:
            guard !cleanBase.isEmpty else {
                throw MarcoError.invalidFormat("请输入 Plex 服务器地址")
            }
            let obj = try await getJson(
                urlString: "\(cleanBase)/library/sections",
                headers: [
                    "X-Plex-Token": cleanSecret,
                    "Accept": "application/json",
                ],
                session: effectiveSession
            )
            let mc = (obj["MediaContainer"] as? [String: Any]) ?? [:]
            let dirs = ((mc["Directory"] as? [[String: Any]]) ?? []).filter(isPlexVideoSection)
            return "连接成功 · 发现 \(dirs.count) 个影视媒体库"

        case .webdav:
            guard !cleanBase.isEmpty else {
                throw MarcoError.invalidFormat("请输入 WebDAV 服务器地址")
            }
            let probeAccount = MediaLibraryAccount(
                kind: .webdav,
                key: "probe",
                label: "WebDAV",
                baseUrl: cleanBase,
                path: rootPath,
                username: cleanUser,
                allowInvalidCert: allowInvalidCert
            )
            let listing = try await webdavList(
                account: probeAccount,
                password: secret,
                subPath: rootPath,
                query: "",
                session: effectiveSession
            )
            return "WebDAV 连接成功 · 发现 \(listing.videos.count) 项"

        case .alist:
            guard !cleanBase.isEmpty else {
                throw MarcoError.invalidFormat("请输入 AList 服务器地址")
            }
            let effectiveToken: String
            if !cleanUser.isEmpty && !cleanSecret.isEmpty {
                effectiveToken = try await authenticateAList(
                    baseUrl: cleanBase,
                    username: cleanUser,
                    password: secret,
                    allowInvalidCert: allowInvalidCert,
                    session: effectiveSession
                )
            } else {
                effectiveToken = cleanSecret
            }
            let targetPath = rootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : rootPath
            let obj = try await postJson(
                urlString: "\(cleanBase)/api/fs/list",
                headers: effectiveToken.isEmpty ? [:] : ["Authorization": effectiveToken],
                payload: [
                    "path": targetPath,
                    "password": dirPassword,
                    "page": 1,
                    "per_page": 100,
                    "refresh": false,
                ],
                session: effectiveSession
            )
            guard let code = (obj["code"] as? NSNumber)?.intValue, code == 200 else {
                let codeVal = (obj["code"] as? NSNumber)?.intValue ?? -1
                let msg = (obj["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw MarcoError.networkFailure(msg.isEmpty ? "AList 目录访问失败（错误码 \(codeVal)）" : msg)
            }
            let dataMap = (obj["data"] as? [String: Any]) ?? [:]
            let content = (dataMap["content"] as? [[String: Any]]) ?? []
            return "AList 连接成功 · 发现 \(content.count) 项"

        case .smb2:
            let parsed = Smb2Client.parseAddress(
                cleanBase,
                shareName: shareName,
                subPath: rootPath,
                port: port > 0 ? port : 445,
                username: cleanUser,
                domain: domain
            )
            guard !parsed.host.isEmpty else {
                throw MarcoError.invalidFormat("请输入 SMB 服务器主机地址")
            }
            guard !parsed.share.isEmpty else {
                throw MarcoError.invalidFormat("请输入 SMB 共享名称")
            }
            let client = try await Smb2Client.connect(
                host: parsed.host,
                port: parsed.port,
                share: parsed.share,
                username: parsed.username,
                password: secret,
                domain: parsed.domain
            )
            let entries: [Smb2Entry]
            do {
                entries = try await client.listDirectory(parsed.subPath)
                await client.close()
            } catch {
                await client.close()
                throw error
            }
            return "SMB2 连接成功 · 发现 \(entries.count) 项"

        case .local:
            let path = rootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanBase : rootPath
            var isDir: ObjCBool = false
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                throw MarcoError.invalidFormat("本地媒体目录不存在或不可访问")
            }
            let listing = localList(rootPath: path, subPath: "", accountKey: "")
            return "本地目录可用 · 发现 \(listing.videos.count) 项"

        case .personalCloud:
            return "个人网盘库就绪"
        }
    }

    // MARK: - Emby / Jellyfin

    public static func embyImageUrl(
        baseUrl: String,
        itemId: String,
        imageType: String = "Primary",
        maxHeight: Int = 600,
        token: String
    ) -> String {
        let cleanBase = baseUrl.hasSuffix("/") ? String(baseUrl.dropLast()) : baseUrl
        let tokenParam = token.isEmpty ? "" : "&api_key=\(qEnc(token))"
        return "\(cleanBase)/Items/\(itemId)/Images/\(imageType)?maxHeight=\(maxHeight)\(tokenParam)"
    }

    private static func embyOrJellyfinHome(
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        isJellyfin: Bool,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> SiteHomePayload {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        guard let rootUrl = URL(string: cleanBase) else {
            throw MarcoError.invalidFormat("无效的媒体库服务器地址")
        }
        let viewsRes = try await embyApiRequest(
            baseUrl: rootUrl,
            path: "/Users/\(qEnc(userId))/Views",
            token: token,
            deviceId: deviceId,
            allowInvalidCert: allowInvalidCert,
            injectedSession: session
        )
        let activeBase = normalizeHttpBaseUrl(viewsRes.resolvedBase.absoluteString)
        let items = (viewsRes.json["Items"] as? [[String: Any]]) ?? []
        var viewCats: [CmsCategory] = items.compactMap { item in
            guard let id = item["Id"] as? String, let name = item["Name"] as? String else { return nil }
            let colType = ((item["CollectionType"] as? String) ?? "").lowercased()
            if ["music", "books", "photos", "playlists"].contains(colType) { return nil }
            return CmsCategory(id: id, name: name)
        }
        if viewCats.isEmpty {
            viewCats = items.compactMap { item in
                guard let id = item["Id"] as? String, let name = item["Name"] as? String else { return nil }
                return CmsCategory(id: id, name: name)
            }
        }

        // Best-effort probe of Resume and Latest endpoints so real Emby/Jellyfin servers get
        // `[继续观看, 最近添加] + Views` while minimal mocks without those endpoints stay seamless.
        var leadingCats: [CmsCategory] = []
        var cachedResumeListing: CmsListing?
        var cachedLatestListing: CmsListing?

        if let resume = try? await embyOrJellyfinResumeList(
            baseUrl: activeBase,
            userId: userId,
            token: token,
            deviceId: deviceId,
            page: 1,
            allowInvalidCert: allowInvalidCert,
            session: session
        ), !resume.videos.isEmpty {
            leadingCats.append(CmsCategory(id: embyResumeCategoryId, name: "继续观看"))
            cachedResumeListing = resume
        }

        if let latest = try? await embyOrJellyfinLatestList(
            baseUrl: activeBase,
            userId: userId,
            token: token,
            deviceId: deviceId,
            allowInvalidCert: allowInvalidCert,
            session: session
        ), !latest.videos.isEmpty {
            leadingCats.append(CmsCategory(id: embyLatestCategoryId, name: "最近添加"))
            cachedLatestListing = latest
        }

        let cats = leadingCats + viewCats
        let firstListing: CmsListing
        if let first = cats.first {
            if first.id == embyResumeCategoryId, let cached = cachedResumeListing {
                firstListing = cached
            } else if first.id == embyLatestCategoryId, let cached = cachedLatestListing {
                firstListing = cached
            } else {
                firstListing = try await embyOrJellyfinList(
                    baseUrl: activeBase,
                    userId: userId,
                    token: token,
                    deviceId: deviceId,
                    parentId: first.id,
                    query: "",
                    page: 1,
                    allowInvalidCert: allowInvalidCert,
                    session: session
                )
            }
        } else {
            firstListing = CmsListing()
        }
        return SiteHomePayload(categories: cats, listing: firstListing)
    }

    private static func embyEnsureApiKey(_ url: String, cleanBase: String, token: String) -> String {
        guard !url.isEmpty else { return "" }
        if !token.isEmpty && !url.lowercased().contains("api_key=") && url.hasPrefix(cleanBase) {
            let sep = url.contains("?") ? "&" : "?"
            return "\(url)\(sep)api_key=\(qEnc(token))"
        }
        return url
    }

    private static func embyBackdropAndLogo(
        item: [String: Any],
        itemId: String,
        cleanBase: String,
        token: String,
        fallbackBackdrop: String = "",
        fallbackLogo: String = ""
    ) -> (backdropUrl: String, logoUrl: String) {
        let imageTags = item["ImageTags"] as? [String: Any]
        let hasBackdrop = ((item["BackdropImageTags"] as? [String])?.isEmpty == false)
        let parentBackdropId = (item["ParentBackdropItemId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let backdropUrl: String
        if hasBackdrop {
            backdropUrl = embyImageUrl(
                baseUrl: cleanBase,
                itemId: itemId,
                imageType: "Backdrop",
                maxHeight: 1080,
                token: token
            )
        } else if !parentBackdropId.isEmpty {
            backdropUrl = embyImageUrl(
                baseUrl: cleanBase,
                itemId: parentBackdropId,
                imageType: "Backdrop",
                maxHeight: 1080,
                token: token
            )
        } else {
            backdropUrl = embyEnsureApiKey(fallbackBackdrop, cleanBase: cleanBase, token: token)
        }

        let hasLogo = (imageTags?["Logo"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
        let parentLogoId = (item["ParentLogoItemId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let logoUrl: String
        if hasLogo {
            logoUrl = embyImageUrl(
                baseUrl: cleanBase,
                itemId: itemId,
                imageType: "Logo",
                maxHeight: 400,
                token: token
            )
        } else if !parentLogoId.isEmpty {
            logoUrl = embyImageUrl(
                baseUrl: cleanBase,
                itemId: parentLogoId,
                imageType: "Logo",
                maxHeight: 400,
                token: token
            )
        } else {
            logoUrl = embyEnsureApiKey(fallbackLogo, cleanBase: cleanBase, token: token)
        }

        return (backdropUrl, logoUrl)
    }

    private static func embyVideoCard(from item: [String: Any], cleanBase: String, token: String) -> CmsVideo? {
        guard let id = item["Id"] as? String, let name = item["Name"] as? String else { return nil }
        let typeName = (item["Type"] as? String) ?? ""
        let seriesId = (item["SeriesId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetId = (typeName == "Episode" && !seriesId.isEmpty) ? seriesId : id
        let seriesName = (item["SeriesName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayTitle = (typeName == "Episode" && !seriesName.isEmpty) ? seriesName : name

        let imageTags = item["ImageTags"] as? [String: Any]
        let hasPrimary = (imageTags?["Primary"] as? String)?.isEmpty == false
        let hasBackdrop = ((item["BackdropImageTags"] as? [String])?.isEmpty == false)
        let imageType = (!hasPrimary && hasBackdrop) ? "Backdrop" : "Primary"
        let posterItemId = (typeName == "Episode" && !seriesId.isEmpty) ? seriesId : id
        let poster = embyImageUrl(baseUrl: cleanBase, itemId: posterItemId, imageType: imageType, maxHeight: 600, token: token)
        let artwork = embyBackdropAndLogo(item: item, itemId: targetId, cleanBase: cleanBase, token: token)
        let year = (item["ProductionYear"] as? NSNumber)?.stringValue ?? ""
        let overview = (item["Overview"] as? String) ?? ""
        let score = (item["CommunityRating"] as? NSNumber)?.doubleValue

        var remarks = typeName == "Series" ? "剧集" : (typeName == "Episode" ? name : "电影")
        if let userData = item["UserData"] as? [String: Any],
           let posTicks = (userData["PlaybackPositionTicks"] as? NSNumber)?.int64Value,
           posTicks > 0
        {
            let mins = max(1, Int(posTicks / 10_000 / 60_000))
            if typeName == "Episode",
               let sNum = (item["ParentIndexNumber"] as? NSNumber)?.intValue,
               let eNum = (item["IndexNumber"] as? NSNumber)?.intValue
            {
                remarks = "S\(sNum)E\(eNum) · 已看 \(mins) 分钟"
            } else {
                remarks = "已看 \(mins) 分钟"
            }
        }

        return CmsVideo(
            id: targetId,
            title: displayTitle,
            poster: poster,
            remarks: remarks,
            year: year,
            description: overview,
            doubanScore: score,
            backdropUrl: artwork.backdropUrl,
            logoUrl: artwork.logoUrl
        )
    }

    private static func embyOrJellyfinResumeList(
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        page: Int,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> CmsListing {
        guard let rootUrl = URL(string: normalizeHttpBaseUrl(baseUrl)) else { return CmsListing() }
        let limit = 40
        let startIdx = max(0, (page - 1) * limit)
        let res = try await embyApiRequest(
            baseUrl: rootUrl,
            path: "/Users/\(qEnc(userId))/Items/Resume?Recursive=true&MediaTypes=Video&Fields=Overview,ProductionYear,CommunityRating,UserData&Limit=\(limit)&StartIndex=\(startIdx)",
            token: token,
            deviceId: deviceId,
            allowInvalidCert: allowInvalidCert,
            injectedSession: session
        )
        let cleanBase = normalizeHttpBaseUrl(res.resolvedBase.absoluteString)
        let total = (res.json["TotalRecordCount"] as? NSNumber)?.intValue ?? 0
        let items = (res.json["Items"] as? [[String: Any]]) ?? []
        let videos = items.compactMap { embyVideoCard(from: $0, cleanBase: cleanBase, token: token) }
        return CmsListing(page: max(1, page), pageCount: max(1, (total + limit - 1) / limit), videos: videos)
    }

    private static func embyOrJellyfinLatestList(
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> CmsListing {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        guard let url = URL(string: "\(cleanBase)/Users/\(qEnc(userId))/Items/Latest?IncludeItemTypes=Movie,Series&Fields=Overview,ProductionYear,CommunityRating,UserData&Limit=40") else {
            return CmsListing()
        }
        let effectiveSession = sessionFor(allowInvalidCert: allowInvalidCert, fallback: session)
        let authHeader = embyAuthorizationHeader(deviceId: deviceId, token: token)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(authHeader, forHTTPHeaderField: "X-Emby-Authorization")
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        }
        let (data, resp) = try await effectiveSession.marcoData(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("Emby Latest 返回 HTTP \(http.statusCode)")
        }
        let parsed = try? JSONSerialization.jsonObject(with: data)
        let items: [[String: Any]]
        if let arr = parsed as? [[String: Any]] {
            items = arr
        } else if let dict = parsed as? [String: Any], let arr = dict["Items"] as? [[String: Any]] {
            items = arr
        } else {
            items = []
        }
        let videos = items.compactMap { embyVideoCard(from: $0, cleanBase: cleanBase, token: token) }
        return CmsListing(page: 1, pageCount: 1, videos: videos)
    }

    private static func embyOrJellyfinList(
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        parentId: String,
        query: String,
        page: Int,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> CmsListing {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        if query.isEmpty && parentId == embyResumeCategoryId {
            return try await embyOrJellyfinResumeList(
                baseUrl: cleanBase,
                userId: userId,
                token: token,
                deviceId: deviceId,
                page: page,
                allowInvalidCert: allowInvalidCert,
                session: session
            )
        }
        if query.isEmpty && parentId == embyLatestCategoryId {
            return try await embyOrJellyfinLatestList(
                baseUrl: cleanBase,
                userId: userId,
                token: token,
                deviceId: deviceId,
                allowInvalidCert: allowInvalidCert,
                session: session
            )
        }
        guard let rootUrl = URL(string: cleanBase) else { return CmsListing() }
        let limit = 40
        let startIdx = max(0, (page - 1) * limit)
        var path = "/Users/\(qEnc(userId))/Items?Recursive=true&IncludeItemTypes=Movie,Series&Fields=Overview,ProductionYear,CommunityRating,UserData&Limit=\(limit)&StartIndex=\(startIdx)&SortBy=DateCreated&SortOrder=Descending"
        if !parentId.isEmpty && parentId != embyResumeCategoryId && parentId != embyLatestCategoryId {
            path += "&ParentId=\(qEnc(parentId))"
        }
        if !query.isEmpty {
            path += "&SearchTerm=\(qEnc(query))"
        }

        let res = try await embyApiRequest(
            baseUrl: rootUrl,
            path: path,
            token: token,
            deviceId: deviceId,
            allowInvalidCert: allowInvalidCert,
            injectedSession: session
        )
        let activeBase = normalizeHttpBaseUrl(res.resolvedBase.absoluteString)
        let total = (res.json["TotalRecordCount"] as? NSNumber)?.intValue ?? 0
        let items = (res.json["Items"] as? [[String: Any]]) ?? []
        let videos = items.compactMap { embyVideoCard(from: $0, cleanBase: activeBase, token: token) }
        return CmsListing(page: max(1, page), pageCount: max(1, (total + limit - 1) / limit), videos: videos)
    }

    private static func embyMediaSourceLabel(_ source: [String: Any], index: Int) -> String {
        var parts: [String] = []
        if let name = (source["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let short = (name as NSString).deletingPathExtension
            if short.count <= 28 {
                parts.append(short)
            }
        }
        let streams = (source["MediaStreams"] as? [[String: Any]]) ?? []
        if let videoStream = streams.first(where: { (($0["Type"] as? String) ?? "").lowercased() == "video" }) {
            let height = (videoStream["Height"] as? NSNumber)?.intValue ?? 0
            let width = (videoStream["Width"] as? NSNumber)?.intValue ?? 0
            let rangeType = ((videoStream["VideoRangeType"] as? String) ?? (videoStream["VideoRange"] as? String) ?? "").uppercased()
            let codec = ((videoStream["Codec"] as? String) ?? "").uppercased()
            var resTag = ""
            if width >= 3600 || height >= 2000 { resTag = "4K" }
            else if width >= 1800 || height >= 1000 { resTag = "1080P" }
            else if height >= 700 { resTag = "720P" }
            var hdrTag = ""
            if rangeType.contains("DOVI") { hdrTag = "DoVi" }
            else if rangeType.contains("HDR") { hdrTag = "HDR" }
            let tech = [resTag, hdrTag, codec].filter { !$0.isEmpty }.joined(separator: " ")
            if !tech.isEmpty && !parts.contains(where: { $0.uppercased().contains(resTag) && !resTag.isEmpty }) {
                parts.append(tech)
            }
        }
        if let bitrate = (source["Bitrate"] as? NSNumber)?.doubleValue, bitrate > 0 {
            let mbps = bitrate / 1_000_000.0
            if mbps >= 1.0 {
                parts.append(String(format: "%.1f Mbps", mbps))
            }
        }
        if parts.isEmpty {
            let container = ((source["Container"] as? String) ?? "").uppercased()
            return container.isEmpty ? "版本 \(index + 1)" : "版本 \(index + 1) · \(container)"
        }
        return parts.joined(separator: " · ")
    }

    private static func embyContainerAndAudioHints(from source: [String: Any]) -> (container: String, audioCodec: String) {
        var container = ((source["Container"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let first = container.split(separator: ",").first {
            container = String(first)
        }
        if container.isEmpty, let path = source["Path"] as? String {
            container = ((path.replacingOccurrences(of: "\\", with: "/")) as NSString).pathExtension.lowercased()
        }
        let streams = (source["MediaStreams"] as? [[String: Any]]) ?? []
        let audioCodecs = streams
            .filter { (($0["Type"] as? String) ?? "").lowercased() == "audio" }
            .compactMap { ($0["Codec"] as? String)?.lowercased() }
        let preferredAudio = audioCodecs.first(where: { ["dts", "truehd", "ac3", "eac3", "flac", "dca"].contains($0) })
            ?? audioCodecs.first ?? ""
        return (container, preferredAudio)
    }

    private static func embyOrJellyfinDetail(
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        fallback: CmsVideo,
        scheme: String,
        accountKey: String,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> CmsVideo {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        guard let rootUrl = URL(string: cleanBase) else { return fallback }
        let itemRes: (resolvedBase: URL, json: [String: Any])
        do {
            itemRes = try await embyApiRequest(
                baseUrl: rootUrl,
                path: "/Users/\(qEnc(userId))/Items/\(qEnc(fallback.id))?Fields=Overview,People,Genres,MediaSources,UserData,ProductionYear,CommunityRating,OfficialRating,Studios",
                token: token,
                deviceId: deviceId,
                allowInvalidCert: allowInvalidCert,
                injectedSession: session
            )
        } catch let httpErr as EmbyHttpStatusError where httpErr.statusCode == 404 || httpErr.statusCode == 405 {
            itemRes = try await embyApiRequest(
                baseUrl: rootUrl,
                path: "/Users/\(qEnc(userId))/Items/\(qEnc(fallback.id))",
                token: token,
                deviceId: deviceId,
                allowInvalidCert: allowInvalidCert,
                injectedSession: session
            )
        }
        let activeBase = normalizeHttpBaseUrl(itemRes.resolvedBase.absoluteString)
        let item = itemRes.json
        let itemType = (item["Type"] as? String) ?? ""

        // Extract cast, director, genres, and UserData resume hints.
        let people = (item["People"] as? [[String: Any]]) ?? []
        let directors = people
            .filter { (($0["Type"] as? String) ?? "").caseInsensitiveCompare("Director") == .orderedSame }
            .compactMap { ($0["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let actors = people
            .filter { (($0["Type"] as? String) ?? "").caseInsensitiveCompare("Actor") == .orderedSame }
            .compactMap { ($0["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let genres = ((item["Genres"] as? [String]) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var lines: [CmsLine] = []
        if itemType == "Series" {
            // Paginate through all episodes (>200 supported) up to 10,000 cap.
            var allEpisodes: [[String: Any]] = []
            var startIndex = 0
            let pageLimit = 200
            while startIndex < 10_000 {
                let epsRes: (resolvedBase: URL, json: [String: Any])
                do {
                    epsRes = try await embyApiRequest(
                        baseUrl: itemRes.resolvedBase,
                        path: "/Shows/\(qEnc(fallback.id))/Episodes?UserId=\(qEnc(userId))&Fields=Overview,MediaSources,UserData&Limit=\(pageLimit)&StartIndex=\(startIndex)",
                        token: token,
                        deviceId: deviceId,
                        allowInvalidCert: allowInvalidCert,
                        injectedSession: session
                    )
                } catch let httpErr as EmbyHttpStatusError where startIndex == 0 && (httpErr.statusCode == 404 || httpErr.statusCode == 405) {
                    epsRes = try await embyApiRequest(
                        baseUrl: itemRes.resolvedBase,
                        path: "/Shows/\(qEnc(fallback.id))/Episodes?UserId=\(qEnc(userId))",
                        token: token,
                        deviceId: deviceId,
                        allowInvalidCert: allowInvalidCert,
                        injectedSession: session
                    )
                    let rows = (epsRes.json["Items"] as? [[String: Any]]) ?? []
                    allEpisodes.append(contentsOf: rows)
                    break
                }
                let rows = (epsRes.json["Items"] as? [[String: Any]]) ?? []
                allEpisodes.append(contentsOf: rows)
                startIndex += rows.count
                let totalCount = (epsRes.json["TotalRecordCount"] as? NSNumber)?.intValue ?? startIndex
                if rows.isEmpty || startIndex >= totalCount {
                    break
                }
            }

            // Group episodes by season; if any episode has multiple MediaSources, offer multi-version lines too.
            var bySeason: [Int: [CmsEpisode]] = [:]
            var maxVersionCount = 1
            for ep in allEpisodes {
                if let srcs = ep["MediaSources"] as? [[String: Any]], srcs.count > maxVersionCount {
                    maxVersionCount = srcs.count
                }
            }
            if maxVersionCount > 1 {
                for versionIdx in 0..<maxVersionCount {
                    var versionSeasonMap: [Int: [CmsEpisode]] = [:]
                    var sampleLabel = "版本 \(versionIdx + 1)"
                    for ep in allEpisodes {
                        guard let epId = ep["Id"] as? String else { continue }
                        let srcs = (ep["MediaSources"] as? [[String: Any]]) ?? []
                        guard versionIdx < srcs.count else { continue }
                        let src = srcs[versionIdx]
                        let sourceId = (src["Id"] as? String) ?? epId
                        if versionSeasonMap.isEmpty {
                            sampleLabel = embyMediaSourceLabel(src, index: versionIdx)
                        }
                        let seasonNum = (ep["ParentIndexNumber"] as? NSNumber)?.intValue ?? 1
                        let epNum = (ep["IndexNumber"] as? NSNumber)?.intValue ?? 0
                        let epTitle = (ep["Name"] as? String) ?? "第 \(epNum) 集"
                        let label = epNum > 0 ? "第\(epNum)集 \(epTitle)" : epTitle
                        let hints = embyContainerAndAudioHints(from: src)
                        let playUrl = "\(scheme)://play?key=\(qEnc(accountKey))&id=\(qEnc(epId))&source=\(qEnc(sourceId))"
                        versionSeasonMap[seasonNum, default: []].append(
                            CmsEpisode(
                                name: label,
                                url: playUrl,
                                allowInvalidCert: allowInvalidCert,
                                containerHint: hints.container,
                                audioCodecHint: hints.audioCodec
                            )
                        )
                    }
                    for seasonNum in versionSeasonMap.keys.sorted() {
                        lines.append(CmsLine(name: "第 \(seasonNum) 季 · \(sampleLabel)", episodes: versionSeasonMap[seasonNum] ?? []))
                    }
                }
            } else {
                for ep in allEpisodes {
                    guard let epId = ep["Id"] as? String else { continue }
                    let seasonNum = (ep["ParentIndexNumber"] as? NSNumber)?.intValue ?? 1
                    let epNum = (ep["IndexNumber"] as? NSNumber)?.intValue ?? 0
                    let epTitle = (ep["Name"] as? String) ?? "第 \(epNum) 集"
                    let label = epNum > 0 ? "第\(epNum)集 \(epTitle)" : epTitle
                    let firstSrc = (ep["MediaSources"] as? [[String: Any]])?.first
                    let sourceId = (firstSrc?["Id"] as? String) ?? ""
                    let hints = firstSrc.map(embyContainerAndAudioHints) ?? (container: "", audioCodec: "")
                    let sourcePart = sourceId.isEmpty ? "" : "&source=\(qEnc(sourceId))"
                    let playUrl = "\(scheme)://play?key=\(qEnc(accountKey))&id=\(qEnc(epId))\(sourcePart)"
                    bySeason[seasonNum, default: []].append(
                        CmsEpisode(
                            name: label,
                            url: playUrl,
                            allowInvalidCert: allowInvalidCert,
                            containerHint: hints.container,
                            audioCodecHint: hints.audioCodec
                        )
                    )
                }
                for seasonNum in bySeason.keys.sorted() {
                    lines.append(CmsLine(name: "第 \(seasonNum) 季", episodes: bySeason[seasonNum] ?? []))
                }
            }
        } else {
            let sources = (item["MediaSources"] as? [[String: Any]]) ?? []
            if sources.count > 1 {
                for (idx, src) in sources.enumerated() {
                    let sourceId = (src["Id"] as? String) ?? fallback.id
                    let lineName = embyMediaSourceLabel(src, index: idx)
                    let hints = embyContainerAndAudioHints(from: src)
                    let playUrl = "\(scheme)://play?key=\(qEnc(accountKey))&id=\(qEnc(fallback.id))&source=\(qEnc(sourceId))"
                    lines.append(
                        CmsLine(
                            name: lineName,
                            episodes: [
                                CmsEpisode(
                                    name: "正片",
                                    url: playUrl,
                                    allowInvalidCert: allowInvalidCert,
                                    containerHint: hints.container,
                                    audioCodecHint: hints.audioCodec
                                ),
                            ]
                        )
                    )
                }
            } else {
                let firstSrc = sources.first
                let sourceId = (firstSrc?["Id"] as? String) ?? ""
                let hints = firstSrc.map(embyContainerAndAudioHints) ?? (container: "", audioCodec: "")
                let sourcePart = sourceId.isEmpty ? "" : "&source=\(qEnc(sourceId))"
                let playUrl = "\(scheme)://play?key=\(qEnc(accountKey))&id=\(qEnc(fallback.id))\(sourcePart)"
                lines = [
                    CmsLine(
                        name: "直连原画",
                        episodes: [
                            CmsEpisode(
                                name: "正片",
                                url: playUrl,
                                allowInvalidCert: allowInvalidCert,
                                containerHint: hints.container,
                                audioCodecHint: hints.audioCodec
                            ),
                        ]
                    ),
                ]
            }
        }

        let poster: String = {
            if !fallback.poster.isEmpty {
                return embyEnsureApiKey(fallback.poster, cleanBase: activeBase, token: token)
            }
            return embyImageUrl(baseUrl: activeBase, itemId: fallback.id, imageType: "Primary", maxHeight: 600, token: token)
        }()
        let artwork = embyBackdropAndLogo(
            item: item,
            itemId: fallback.id,
            cleanBase: activeBase,
            token: token,
            fallbackBackdrop: fallback.backdropUrl,
            fallbackLogo: fallback.logoUrl
        )

        var remarks = fallback.remarks
        if let userData = item["UserData"] as? [String: Any],
           let posTicks = (userData["PlaybackPositionTicks"] as? NSNumber)?.int64Value,
           posTicks > 0
        {
            let mins = max(1, Int(posTicks / 10_000 / 60_000))
            if !remarks.contains("已看") {
                remarks = remarks.isEmpty ? "已看 \(mins) 分钟" : "\(remarks) · 已看 \(mins) 分钟"
            }
        }

        return CmsVideo(
            id: fallback.id,
            title: (item["Name"] as? String) ?? fallback.title,
            poster: poster,
            remarks: remarks,
            year: (item["ProductionYear"] as? NSNumber)?.stringValue ?? fallback.year,
            area: genres.isEmpty ? fallback.area : genres.prefix(4).joined(separator: " / "),
            actor: actors.isEmpty ? fallback.actor : actors.prefix(8).joined(separator: " / "),
            director: directors.isEmpty ? fallback.director : directors.prefix(3).joined(separator: " / "),
            description: (item["Overview"] as? String) ?? fallback.description,
            tag: fallback.tag,
            doubanScore: (item["CommunityRating"] as? NSNumber)?.doubleValue ?? fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines,
            sourceWarnings: fallback.sourceWarnings,
            backdropUrl: artwork.backdropUrl,
            logoUrl: artwork.logoUrl
        )
    }

    private static func resolveEmbyOrJellyfinEpisode(
        episode: CmsEpisode,
        accountKey: String,
        isJellyfin: Bool,
        baseUrl: String,
        userId: String,
        token: String,
        deviceId: String,
        itemId: String,
        wantedSourceId: String,
        allowInvalidCert: Bool,
        session: URLSession
    ) async throws -> CmsEpisode {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        guard let rootUrl = URL(string: cleanBase) else { return episode }

        var body: [String: Any] = [
            "UserId": userId,
            "IsPlayback": true,
            "AutoOpenLiveStream": false,
            "EnableDirectPlay": true,
            "EnableDirectStream": true,
            "EnableTranscoding": true,
            "MaxStreamingBitrate": 120_000_000,
            "DeviceProfile": [
                "Name": "Marco Movie iOS",
                "MaxStreamingBitrate": 120_000_000,
                "DirectPlayProfiles": [
                    [
                        "Type": "Video",
                        "Container": "mp4,m4v,mkv,mov,ts,m2ts,webm,avi,flv,wmv,rmvb",
                        "VideoCodec": "h264,hevc,h265,vp9,av1,mpeg4,mpeg2video,vc1",
                        "AudioCodec": "aac,mp3,ac3,eac3,dts,dca,truehd,flac,alac,opus,pcm,vorbis",
                    ],
                ],
                "TranscodingProfiles": [
                    [
                        "Type": "Video",
                        "Container": "ts",
                        "Protocol": "hls",
                        "VideoCodec": "h264",
                        "AudioCodec": "aac",
                        "Context": "Streaming",
                        "MaxAudioChannels": "2",
                        "MinSegments": 1,
                    ],
                ],
                "SubtitleProfiles": [
                    ["Format": "ass", "Method": "External"],
                    ["Format": "ssa", "Method": "External"],
                    ["Format": "srt", "Method": "External"],
                    ["Format": "vtt", "Method": "External"],
                ],
            ],
        ]
        if !wantedSourceId.isEmpty {
            body["MediaSourceId"] = wantedSourceId
        }

        let playbackRes: (resolvedBase: URL, json: [String: Any])
        do {
            playbackRes = try await embyApiRequest(
                baseUrl: rootUrl,
                path: "/Items/\(qEnc(itemId))/PlaybackInfo",
                method: "POST",
                body: body,
                token: token,
                deviceId: deviceId,
                allowInvalidCert: allowInvalidCert,
                injectedSession: session
            )
        } catch let httpErr as EmbyHttpStatusError where httpErr.statusCode == 404 || httpErr.statusCode == 405 {
            // Graceful fallback for legacy/minimal servers that do not expose /PlaybackInfo.
            let tokenQuery = token.isEmpty ? "" : "&api_key=\(qEnc(token))"
            let direct = "\(cleanBase)/Videos/\(itemId)/stream?static=true\(tokenQuery)"
            return CmsEpisode(
                name: episode.name,
                url: direct,
                headers: token.isEmpty ? [:] : ["X-Emby-Token": token],
                originalFileName: episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: episode.subtitleUrls,
                allowInvalidCert: allowInvalidCert,
                externalSubtitles: episode.externalSubtitles,
                containerHint: episode.containerHint,
                audioCodecHint: episode.audioCodecHint
            )
        }

        let activeBaseUrl = playbackRes.resolvedBase
        let activeBaseStr = normalizeHttpBaseUrl(activeBaseUrl.absoluteString)
        let info = playbackRes.json
        if let errCode = (info["ErrorCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !errCode.isEmpty {
            throw MarcoError.networkFailure("Emby 无法提供播放方案（\(errCode)）")
        }
        let sources = (info["MediaSources"] as? [[String: Any]]) ?? []
        let selectedSource: [String: Any]? = {
            if !wantedSourceId.isEmpty, let matched = sources.first(where: { ($0["Id"] as? String) == wantedSourceId }) {
                return matched
            }
            return sources.first
        }()
        guard let source = selectedSource else {
            throw MarcoError.networkFailure("Emby PlaybackInfo 未返回可用媒体源")
        }

        let sourceId = ((source["Id"] as? String) ?? itemId).trimmingCharacters(in: .whitespacesAndNewlines)
        let playSessionId = ((info["PlaySessionId"] as? String) ?? UUID().uuidString.replacingOccurrences(of: "-", with: ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let supportsDirect = ((source["SupportsDirectStream"] as? Bool) ?? false)
            || ((source["SupportsDirectPlay"] as? Bool) ?? false)
        let supportsTranscoding = (source["SupportsTranscoding"] as? Bool) ?? false
        let hints = embyContainerAndAudioHints(from: source)

        // (d) Extract external subtitles (.ass/.ssa/.srt/.vtt) from MediaStreams.
        let embySubHeaders: [String: String] = token.isEmpty ? [:] : [
            "X-Emby-Token": token,
            "X-Emby-Authorization": embyAuthorizationHeader(deviceId: deviceId, token: token),
        ]
        var externalSubs: [ExternalSubtitleTrack] = []
        var subUrls: [String] = []
        let streams = (source["MediaStreams"] as? [[String: Any]]) ?? []
        for stream in streams {
            guard ((stream["Type"] as? String) ?? "").caseInsensitiveCompare("Subtitle") == .orderedSame else { continue }
            let codec = ((stream["Codec"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalizedFmt: String = {
                switch codec {
                case "subrip", "srt": return "srt"
                case "ass": return "ass"
                case "ssa": return "ssa"
                case "webvtt", "vtt": return "vtt"
                default: return codec
                }
            }()
            let isExternal = (stream["IsExternal"] as? Bool) ?? false
            let deliveryMethod = ((stream["DeliveryMethod"] as? String) ?? "").lowercased()
            let rawDeliveryUrl = ((stream["DeliveryUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard isExternal || deliveryMethod == "external" || !rawDeliveryUrl.isEmpty else { continue }
            guard subtitleExtensions.contains(normalizedFmt) else { continue }

            let streamIndex = (stream["Index"] as? NSNumber)?.intValue ?? -1
            let resolvedSubUrl: String
            if !rawDeliveryUrl.isEmpty {
                let candidate = resolveEmbyRelativeUrl(rawDeliveryUrl, activeBaseUrl: activeBaseUrl, activeBaseStr: activeBaseStr)
                resolvedSubUrl = embyEnsureApiKey(candidate, cleanBase: activeBaseStr, token: token)
            } else if streamIndex >= 0 {
                let tokenQ = token.isEmpty ? "" : "?api_key=\(qEnc(token))"
                resolvedSubUrl = "\(activeBaseStr)/Videos/\(qEnc(itemId))/\(qEnc(sourceId))/Subtitles/\(streamIndex)/0/Stream.\(normalizedFmt)\(tokenQ)"
            } else {
                continue
            }
            let title = ((stream["DisplayTitle"] as? String)
                ?? (stream["Title"] as? String)
                ?? (stream["Language"] as? String)
                ?? "外挂字幕").trimmingCharacters(in: .whitespacesAndNewlines)
            let lang = ((stream["Language"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isDefault = (stream["IsDefault"] as? Bool) ?? false
            let isSameOrigin = URL(string: resolvedSubUrl).map { originString(for: $0) == originString(for: activeBaseUrl) } ?? false
            externalSubs.append(
                ExternalSubtitleTrack(
                    title: title,
                    language: lang,
                    format: normalizedFmt,
                    url: resolvedSubUrl,
                    headers: isSameOrigin ? embySubHeaders : [:],
                    isDefault: isDefault,
                    allowInvalidCert: isSameOrigin ? allowInvalidCert : false
                )
            )
            subUrls.append(resolvedSubUrl)
        }

        // Parse RequiredHttpHeaders if provided by Emby/STRM backend.
        var requiredHeaders: [String: String] = [:]
        if let reqMap = source["RequiredHttpHeaders"] as? [String: Any] {
            for (k, v) in reqMap {
                let str = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !k.isEmpty && !str.isEmpty { requiredHeaders[k] = str }
            }
        }

        let authHeaders: [String: String] = {
            var h = requiredHeaders
            if !token.isEmpty {
                h["X-Emby-Token"] = token
                h["X-Emby-Authorization"] = embyAuthorizationHeader(deviceId: deviceId, token: token)
            }
            return h
        }()

        // (a) STRM / external HTTP(S) direct playback — NEVER leak X-Emby-Token to third-party origins!
        let sourceProtocol = ((source["Protocol"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawSourcePath = ((source["Path"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDirectStreamUrl = ((source["DirectStreamUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let externalCandidateStr: String? = {
            if sourceProtocol == "http", let u = URL(string: rawSourcePath),
               let sc = u.scheme?.lowercased(), sc == "http" || sc == "https"
            {
                return rawSourcePath
            }
            if !rawDirectStreamUrl.isEmpty, let u = URL(string: rawDirectStreamUrl),
               let sc = u.scheme?.lowercased(), sc == "http" || sc == "https",
               originString(for: u) != originString(for: activeBaseUrl)
            {
                return rawDirectStreamUrl
            }
            return nil
        }()

        let sessionMetaBase = { (playMethod: String) -> EmbyPlaybackSessionMetadata in
            EmbyPlaybackSessionMetadata(
                accountKey: accountKey,
                isJellyfin: isJellyfin,
                baseUrl: activeBaseStr,
                userId: userId,
                accessToken: token,
                deviceId: deviceId,
                allowInvalidCert: allowInvalidCert,
                itemId: itemId,
                mediaSourceId: sourceId,
                playSessionId: playSessionId,
                playMethod: playMethod,
                canSeek: true
            )
        }

        if supportsDirect, let extUrlStr = externalCandidateStr, let extUrl = URL(string: extUrlStr) {
            let sameOrigin = originString(for: extUrl) == originString(for: activeBaseUrl)
            // Strip any Emby auth headers when targeting a third-party STRM CDN origin.
            var safeHeaders: [String: String] = [:]
            for (k, v) in requiredHeaders {
                let lk = k.lowercased()
                if !sameOrigin && (lk == "x-emby-token" || lk == "x-emby-authorization" || lk == "authorization") {
                    continue
                }
                safeHeaders[k] = v
            }
            if sameOrigin && !token.isEmpty {
                safeHeaders["X-Emby-Token"] = token
            }
            return CmsEpisode(
                name: episode.name,
                url: extUrl.absoluteString,
                headers: safeHeaders,
                originalFileName: episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: subUrls,
                allowInvalidCert: sameOrigin ? allowInvalidCert : false,
                externalSubtitles: externalSubs,
                containerHint: hints.container.isEmpty ? extUrl.pathExtension.lowercased() : hints.container,
                audioCodecHint: hints.audioCodec,
                embyPlaybackSession: sessionMetaBase("DirectPlay")
            )
        }

        // (b) Same-server DirectStream preserving true container extension for native decoder routing.
        if supportsDirect {
            let containerExt = hints.container.isEmpty ? "" : ".\(hints.container)"
            var queryParts = [
                "Static=true",
                "MediaSourceId=\(qEnc(sourceId))",
                "PlaySessionId=\(qEnc(playSessionId))",
                "DeviceId=\(qEnc(deviceId))",
            ]
            if !token.isEmpty {
                queryParts.append("api_key=\(qEnc(token))")
            }
            let directUrl = "\(activeBaseStr)/Videos/\(qEnc(itemId))/stream\(containerExt)?\(queryParts.joined(separator: "&"))"
            return CmsEpisode(
                name: episode.name,
                url: directUrl,
                headers: authHeaders,
                originalFileName: episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: subUrls,
                allowInvalidCert: allowInvalidCert,
                externalSubtitles: externalSubs,
                containerHint: hints.container,
                audioCodecHint: hints.audioCodec,
                embyPlaybackSession: sessionMetaBase("DirectStream")
            )
        }

        // (c) Server-side TranscodingUrl HLS fallback.
        let rawTranscode = ((source["TranscodingUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if supportsTranscoding && !rawTranscode.isEmpty {
            let resolvedTranscode = resolveEmbyRelativeUrl(rawTranscode, activeBaseUrl: activeBaseUrl, activeBaseStr: activeBaseStr)
            guard var comps = URLComponents(string: resolvedTranscode),
                  let parsedUrl = comps.url,
                  originString(for: parsedUrl) == originString(for: activeBaseUrl)
            else {
                throw MarcoError.invalidFormat("Emby 转码地址与服务器源不匹配")
            }
            var qItems = (comps.queryItems ?? []).filter { item in
                let lk = item.name.lowercased()
                return lk != "api_key" && lk != "x-emby-token" && lk != "mediasourceid" && lk != "playsessionid" && lk != "deviceid"
            }
            qItems.append(URLQueryItem(name: "MediaSourceId", value: sourceId))
            qItems.append(URLQueryItem(name: "PlaySessionId", value: playSessionId))
            qItems.append(URLQueryItem(name: "DeviceId", value: deviceId))
            if !token.isEmpty {
                qItems.append(URLQueryItem(name: "api_key", value: token))
            }
            comps.queryItems = qItems
            comps.fragment = nil
            let finalTranscode = comps.string ?? resolvedTranscode
            return CmsEpisode(
                name: episode.name,
                url: finalTranscode,
                headers: authHeaders,
                originalFileName: episode.originalFileName,
                directoryPath: episode.directoryPath,
                subtitleUrls: subUrls,
                allowInvalidCert: allowInvalidCert,
                externalSubtitles: externalSubs,
                containerHint: "m3u8",
                audioCodecHint: "aac",
                embyPlaybackSession: sessionMetaBase("Transcode")
            )
        }

        throw MarcoError.networkFailure("Emby 未提供可用的直连或转码播放方案")
    }

    private static func resolveEmbyRelativeUrl(_ raw: String, activeBaseUrl: URL, activeBaseStr: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return raw
        }
        let basePath = activeBaseUrl.path == "/" ? "" : (activeBaseUrl.path.hasSuffix("/") ? String(activeBaseUrl.path.dropLast()) : activeBaseUrl.path)
        if raw.hasPrefix("/") {
            if !basePath.isEmpty && !raw.hasPrefix(basePath + "/") {
                return "\(activeBaseStr)\(raw)"
            }
            var c = URLComponents(url: activeBaseUrl, resolvingAgainstBaseURL: false)
            c?.path = ""
            c?.query = nil
            c?.fragment = nil
            let origin = c?.string ?? activeBaseStr
            return "\(origin)\(raw)"
        }
        return "\(activeBaseStr)/\(raw)"
    }

    // MARK: - Plex

    private static func isPlexVideoSection(_ directory: [String: Any]) -> Bool {
        let rawType = ((directory["type"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if rawType.isEmpty { return true }
        return ["movie", "show", "video"].contains(rawType)
    }

    private static func plexUniversalTranscodeUrl(
        cleanBase: String,
        ratingKey: String,
        mediaIndex: String,
        token: String,
        clientIdentifier: String
    ) -> String {
        var params = [
            "path=\(qEnc("/library/metadata/\(ratingKey)"))",
            "mediaIndex=\(qEnc(mediaIndex))",
            "partIndex=0",
            "protocol=hls",
            "fastSeek=1",
            "directPlay=0",
            "directStream=1",
            "subtitleSize=100",
            "audioBoost=100",
            "X-Plex-Platform=iOS",
            "X-Plex-Product=Marco%20Movie",
            "X-Plex-Client-Identifier=\(qEnc(clientIdentifier))",
        ]
        if !token.isEmpty {
            params.append("X-Plex-Token=\(qEnc(token))")
        }
        return "\(cleanBase)/video/:/transcode/universal/start.m3u8?\(params.joined(separator: "&"))"
    }

    private static func plexHome(
        account: MediaLibraryAccount,
        token: String,
        clientIdentifier: String,
        session: URLSession
    ) async throws -> SiteHomePayload {
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)
        let obj = try await getJson(
            urlString: "\(cleanBase)/library/sections",
            headers: [
                "X-Plex-Token": token,
                "X-Plex-Client-Identifier": clientIdentifier,
                "Accept": "application/json",
            ],
            session: session
        )
        let mc = (obj["MediaContainer"] as? [String: Any]) ?? [:]
        let dirs = ((mc["Directory"] as? [[String: Any]]) ?? []).filter(isPlexVideoSection)
        var cats: [CmsCategory] = dirs.compactMap { d in
            guard let k = d["key"] as? String, let t = d["title"] as? String else { return nil }
            return CmsCategory(id: k, name: t)
        }
        let firstListing = cats.first != nil
            ? (try await plexList(
                account: account,
                token: token,
                clientIdentifier: clientIdentifier,
                sectionKey: cats[0].id,
                query: "",
                page: 1,
                session: session
            ))
            : CmsListing()
        if !cats.isEmpty {
            cats.append(CmsCategory(id: plexRecentlyAddedCategoryId, name: "最近添加"))
        }
        return SiteHomePayload(categories: cats, listing: firstListing)
    }

    private static func plexImageUrl(cleanBase: String, rawPath: String, token: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        let full: String
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            full = trimmed
        } else if trimmed.hasPrefix("/") {
            full = "\(cleanBase)\(trimmed)"
        } else {
            full = "\(cleanBase)/\(trimmed)"
        }
        guard !token.isEmpty,
              full.hasPrefix(cleanBase),
              !full.lowercased().contains("x-plex-token=")
        else {
            return full
        }
        let sep = full.contains("?") ? "&" : "?"
        return "\(full)\(sep)X-Plex-Token=\(qEnc(token))"
    }

    private static func plexBackdropUrl(from item: [String: Any], cleanBase: String, token: String) -> String {
        guard let art = item["art"] as? String else { return "" }
        return plexImageUrl(cleanBase: cleanBase, rawPath: art, token: token)
    }

    private static func plexLogoUrl(from item: [String: Any], cleanBase: String, token: String) -> String {
        if let images = item["Image"] as? [[String: Any]] {
            for img in images {
                let kind = ((img["type"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if kind == "clearlogo", let rawUrl = img["url"] as? String {
                    let resolved = plexImageUrl(cleanBase: cleanBase, rawPath: rawUrl, token: token)
                    if !resolved.isEmpty { return resolved }
                }
            }
        }
        if let direct = (item["clearLogo"] as? String) ?? (item["clearlogo"] as? String) {
            return plexImageUrl(cleanBase: cleanBase, rawPath: direct, token: token)
        }
        return ""
    }

    private static func plexExternalSubtitles(
        from part: [String: Any],
        cleanBase: String,
        token: String,
        allowInvalidCert: Bool
    ) -> [ExternalSubtitleTrack] {
        let streams = (part["Stream"] as? [[String: Any]]) ?? []
        let headers: [String: String] = token.isEmpty ? [:] : ["X-Plex-Token": token]
        var result: [ExternalSubtitleTrack] = []
        for st in streams {
            let streamType = (st["streamType"] as? NSNumber)?.intValue ?? 0
            guard streamType == 3 else { continue }
            guard let subKey = (st["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !subKey.isEmpty
            else { continue }
            let codec = ((st["codec"] as? String) ?? "").lowercased()
            let fmt = codec == "subrip" ? "srt" : codec
            guard subtitleExtensions.contains(fmt) || fmt.isEmpty else { continue }
            let subUrl = plexImageUrl(cleanBase: cleanBase, rawPath: subKey, token: token)
            let title = ((st["displayTitle"] as? String)
                ?? (st["extendedDisplayTitle"] as? String)
                ?? (st["language"] as? String)
                ?? "Plex 字幕").trimmingCharacters(in: .whitespacesAndNewlines)
            let lang = ((st["languageCode"] as? String) ?? (st["language"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isDefault = (st["selected"] as? Bool) ?? ((st["selected"] as? NSNumber)?.intValue == 1)
            result.append(
                ExternalSubtitleTrack(
                    title: title,
                    language: lang,
                    format: fmt.isEmpty ? "srt" : fmt,
                    url: subUrl,
                    headers: headers,
                    isDefault: isDefault,
                    allowInvalidCert: allowInvalidCert
                )
            )
        }
        return result
    }

    private static func plexMediaLabel(_ media: [String: Any], index: Int) -> String {
        let res = ((media["videoResolution"] as? String) ?? "").uppercased()
        let vCodec = ((media["videoCodec"] as? String) ?? "").uppercased()
        let bitrate = (media["bitrate"] as? NSNumber)?.doubleValue ?? 0
        var parts: [String] = []
        if !res.isEmpty { parts.append(res == "4K" ? "4K" : (res.hasSuffix("P") ? res : "\(res)P")) }
        if !vCodec.isEmpty { parts.append(vCodec) }
        if bitrate >= 1000 {
            parts.append(String(format: "%.1f Mbps", bitrate / 1000.0))
        }
        return parts.isEmpty ? "Plex 版本 \(index + 1)" : "Plex \(parts.joined(separator: " · "))"
    }

    private static func plexList(
        account: MediaLibraryAccount,
        token: String,
        clientIdentifier: String,
        sectionKey: String,
        query: String,
        page: Int,
        session: URLSession
    ) async throws -> CmsListing {
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)
        let pageSize = 40
        let start = max(0, (page - 1) * pageSize)
        var urlStr: String
        if !query.isEmpty {
            urlStr = "\(cleanBase)/search?query=\(qEnc(query))"
        } else if sectionKey == plexRecentlyAddedCategoryId {
            urlStr = "\(cleanBase)/library/recentlyAdded"
        } else {
            urlStr = "\(cleanBase)/library/sections/\(sectionKey)/all"
        }
        if page > 1 {
            let sep = urlStr.contains("?") ? "&" : "?"
            urlStr += "\(sep)X-Plex-Container-Start=\(start)&X-Plex-Container-Size=\(pageSize)"
        }
        let obj = try await getJson(
            urlString: urlStr,
            headers: [
                "X-Plex-Token": token,
                "X-Plex-Client-Identifier": clientIdentifier,
                "X-Plex-Container-Start": "\(start)",
                "X-Plex-Container-Size": "\(pageSize)",
                "Accept": "application/json",
            ],
            session: session
        )
        let mc = (obj["MediaContainer"] as? [String: Any]) ?? [:]
        let items = (mc["Metadata"] as? [[String: Any]]) ?? []
        let totalSize = (mc["totalSize"] as? NSNumber)?.intValue
            ?? (mc["size"] as? NSNumber)?.intValue
            ?? items.count
        let plexHeaders: [String: String] = token.isEmpty ? [:] : ["X-Plex-Token": token]
        let videos: [CmsVideo] = items.compactMap { item in
            guard let rk = item["ratingKey"] as? String, let title = item["title"] as? String else { return nil }
            let itemType = ((item["type"] as? String) ?? "").lowercased()
            if ["artist", "album", "track", "photo"].contains(itemType) { return nil }
            let thumb = (item["thumb"] as? String).map { "\(cleanBase)\($0)?X-Plex-Token=\(qEnc(token))" } ?? ""
            let backdropUrl = plexBackdropUrl(from: item, cleanBase: cleanBase, token: token)
            let logoUrl = plexLogoUrl(from: item, cleanBase: cleanBase, token: token)
            var lines: [CmsLine] = []
            if let medias = item["Media"] as? [[String: Any]],
               let firstMedia = medias.first,
               let firstPart = (firstMedia["Part"] as? [[String: Any]])?.first,
               let partKey = firstPart["key"] as? String
            {
                let playUrl = "\(cleanBase)\(partKey)?X-Plex-Token=\(qEnc(token))"
                let subs = plexExternalSubtitles(from: firstPart, cleanBase: cleanBase, token: token, allowInvalidCert: account.allowInvalidCert)
                let container = ((firstMedia["container"] as? String) ?? (partKey as NSString).pathExtension).lowercased()
                let audioCodec = ((firstMedia["audioCodec"] as? String) ?? "").lowercased()
                lines = [
                    CmsLine(
                        name: "Plex 原画",
                        episodes: [
                            CmsEpisode(
                                name: "正片",
                                url: playUrl,
                                headers: plexHeaders,
                                subtitleUrls: subs.map(\.url),
                                allowInvalidCert: account.allowInvalidCert,
                                externalSubtitles: subs,
                                containerHint: container,
                                audioCodecHint: audioCodec
                            ),
                        ]
                    ),
                ]
            }
            let leafCount = (item["leafCount"] as? NSNumber)?.intValue ?? 0
            let remarks: String = {
                if itemType == "show" { return leafCount > 0 ? "共 \(leafCount) 集" : "剧集" }
                if itemType == "season" { return leafCount > 0 ? "共 \(leafCount) 集" : "季" }
                return "电影"
            }()
            return CmsVideo(
                id: rk,
                title: title,
                poster: thumb,
                remarks: remarks,
                year: (item["year"] as? NSNumber)?.stringValue ?? "",
                description: (item["summary"] as? String) ?? "",
                doubanScore: (item["audienceRating"] as? NSNumber)?.doubleValue ?? (item["rating"] as? NSNumber)?.doubleValue,
                lines: lines,
                backdropUrl: backdropUrl,
                logoUrl: logoUrl
            )
        }
        let pageCount = max(page, (totalSize + pageSize - 1) / pageSize)
        return CmsListing(page: max(1, page), pageCount: max(1, pageCount), videos: videos)
    }

    private static func plexDetail(
        account: MediaLibraryAccount,
        token: String,
        clientIdentifier: String,
        fallback: CmsVideo,
        session: URLSession
    ) async throws -> CmsVideo {
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)
        let reqHeaders = [
            "X-Plex-Token": token,
            "X-Plex-Client-Identifier": clientIdentifier,
            "Accept": "application/json",
        ]
        let playHeaders: [String: String] = token.isEmpty ? [:] : ["X-Plex-Token": token]

        let metaObj = try await getJson(
            urlString: "\(cleanBase)/library/metadata/\(qEnc(fallback.id))",
            headers: reqHeaders,
            session: session
        )
        let mc = (metaObj["MediaContainer"] as? [String: Any]) ?? [:]
        let meta = (mc["Metadata"] as? [[String: Any]])?.first ?? [:]
        let itemType = ((meta["type"] as? String) ?? "").lowercased()
        let childCount = (meta["childCount"] as? NSNumber)?.intValue ?? 0
        let leafCount = (meta["leafCount"] as? NSNumber)?.intValue ?? 0
        let isSeriesOrContainer = itemType == "show" || itemType == "season" || childCount > 0 || leafCount > 0

        let genres = ((meta["Genre"] as? [[String: Any]]) ?? []).compactMap { $0["tag"] as? String }
        let directors = ((meta["Director"] as? [[String: Any]]) ?? []).compactMap { $0["tag"] as? String }
        let actors = ((meta["Role"] as? [[String: Any]]) ?? []).compactMap { $0["tag"] as? String }

        var lines: [CmsLine] = []
        if isSeriesOrContainer {
            let leavesObj = try await getJson(
                urlString: "\(cleanBase)/library/metadata/\(qEnc(fallback.id))/allLeaves",
                headers: reqHeaders,
                session: session
            )
            let leavesMc = (leavesObj["MediaContainer"] as? [String: Any]) ?? [:]
            let episodes = (leavesMc["Metadata"] as? [[String: Any]]) ?? []
            var bySeason: [Int: [(epIndex: Int, episode: CmsEpisode)]] = [:]

            for ep in episodes {
                let seasonNum = (ep["parentIndex"] as? NSNumber)?.intValue ?? 1
                let epNum = (ep["index"] as? NSNumber)?.intValue ?? 0
                let epTitle = (ep["title"] as? String) ?? "第 \(epNum) 集"
                let label = epNum > 0 ? "第\(epNum)集 \(epTitle)" : epTitle
                let epRatingKey = (ep["ratingKey"] as? String) ?? ""

                if let medias = ep["Media"] as? [[String: Any]],
                   let firstMedia = medias.first,
                   let firstPart = (firstMedia["Part"] as? [[String: Any]])?.first,
                   let partKey = firstPart["key"] as? String
                {
                    let playUrl = "\(cleanBase)\(partKey)?X-Plex-Token=\(qEnc(token))"
                    let subs = plexExternalSubtitles(from: firstPart, cleanBase: cleanBase, token: token, allowInvalidCert: account.allowInvalidCert)
                    let container = ((firstMedia["container"] as? String) ?? (partKey as NSString).pathExtension).lowercased()
                    let audioCodec = ((firstMedia["audioCodec"] as? String) ?? "").lowercased()
                    bySeason[seasonNum, default: []].append(
                        (
                            epNum,
                            CmsEpisode(
                                name: label,
                                url: playUrl,
                                headers: playHeaders,
                                subtitleUrls: subs.map(\.url),
                                allowInvalidCert: account.allowInvalidCert,
                                externalSubtitles: subs,
                                containerHint: container,
                                audioCodecHint: audioCodec
                            )
                        )
                    )
                } else if !epRatingKey.isEmpty {
                    let transcodeUrl = "mmplex://transcode?key=\(qEnc(account.key))&ratingKey=\(qEnc(epRatingKey))&mediaIndex=0"
                    bySeason[seasonNum, default: []].append(
                        (
                            epNum,
                            CmsEpisode(
                                name: label,
                                url: transcodeUrl,
                                headers: playHeaders,
                                allowInvalidCert: account.allowInvalidCert,
                                containerHint: "m3u8"
                            )
                        )
                    )
                }
            }

            for seasonNum in bySeason.keys.sorted() {
                let sortedEps = (bySeason[seasonNum] ?? [])
                    .sorted { lhs, rhs in
                        if lhs.epIndex != rhs.epIndex { return lhs.epIndex < rhs.epIndex }
                        return lhs.episode.name < rhs.episode.name
                    }
                    .map(\.episode)
                if !sortedEps.isEmpty {
                    lines.append(CmsLine(name: "第 \(seasonNum) 季", episodes: sortedEps))
                }
            }
        }

        if lines.isEmpty, let medias = meta["Media"] as? [[String: Any]], !medias.isEmpty {
            for (idx, media) in medias.enumerated() {
                let lineName = medias.count > 1 ? plexMediaLabel(media, index: idx) : "Plex 原画"
                let container = ((media["container"] as? String) ?? "").lowercased()
                let audioCodec = ((media["audioCodec"] as? String) ?? "").lowercased()
                if let firstPart = (media["Part"] as? [[String: Any]])?.first,
                   let partKey = firstPart["key"] as? String
                {
                    let playUrl = "\(cleanBase)\(partKey)?X-Plex-Token=\(qEnc(token))"
                    let subs = plexExternalSubtitles(from: firstPart, cleanBase: cleanBase, token: token, allowInvalidCert: account.allowInvalidCert)
                    lines.append(
                        CmsLine(
                            name: lineName,
                            episodes: [
                                CmsEpisode(
                                    name: "正片",
                                    url: playUrl,
                                    headers: playHeaders,
                                    subtitleUrls: subs.map(\.url),
                                    allowInvalidCert: account.allowInvalidCert,
                                    externalSubtitles: subs,
                                    containerHint: container.isEmpty ? (partKey as NSString).pathExtension.lowercased() : container,
                                    audioCodecHint: audioCodec
                                ),
                            ]
                        )
                    )
                } else {
                    let transcodeUrl = "mmplex://transcode?key=\(qEnc(account.key))&ratingKey=\(qEnc(fallback.id))&mediaIndex=\(idx)"
                    lines.append(
                        CmsLine(
                            name: "\(lineName) (HLS 转码)",
                            episodes: [
                                CmsEpisode(
                                    name: "正片",
                                    url: transcodeUrl,
                                    headers: playHeaders,
                                    allowInvalidCert: account.allowInvalidCert,
                                    containerHint: "m3u8"
                                ),
                            ]
                        )
                    )
                }
            }
            // Offer Universal Transcode HLS fallback line for single/multi-version movies as well.
            if !fallback.id.isEmpty && !lines.contains(where: { $0.name.contains("转码") }) {
                let transcodeUrl = "mmplex://transcode?key=\(qEnc(account.key))&ratingKey=\(qEnc(fallback.id))&mediaIndex=0"
                lines.append(
                    CmsLine(
                        name: "Plex HLS 转码",
                        episodes: [
                            CmsEpisode(
                                name: "正片",
                                url: transcodeUrl,
                                headers: playHeaders,
                                allowInvalidCert: account.allowInvalidCert,
                                containerHint: "m3u8"
                            ),
                        ]
                    )
                )
            }
        }
        if lines.isEmpty {
            lines = fallback.lines
        }

        let poster = (meta["thumb"] as? String).map { "\(cleanBase)\($0)?X-Plex-Token=\(qEnc(token))" } ?? fallback.poster
        let parsedBackdrop = plexBackdropUrl(from: meta, cleanBase: cleanBase, token: token)
        let backdropUrl = !parsedBackdrop.isEmpty ? parsedBackdrop : fallback.backdropUrl
        let parsedLogo = plexLogoUrl(from: meta, cleanBase: cleanBase, token: token)
        let logoUrl = !parsedLogo.isEmpty ? parsedLogo : fallback.logoUrl
        let title = (meta["title"] as? String) ?? fallback.title
        let year = (meta["year"] as? NSNumber)?.stringValue ?? fallback.year
        let summary = (meta["summary"] as? String) ?? fallback.description
        let score = (meta["audienceRating"] as? NSNumber)?.doubleValue
            ?? (meta["rating"] as? NSNumber)?.doubleValue
            ?? fallback.doubanScore

        return CmsVideo(
            id: fallback.id,
            title: title,
            poster: poster,
            remarks: fallback.remarks,
            year: year,
            area: genres.isEmpty ? fallback.area : genres.prefix(4).joined(separator: " / "),
            actor: actors.isEmpty ? fallback.actor : actors.prefix(8).joined(separator: " / "),
            director: directors.isEmpty ? fallback.director : directors.prefix(3).joined(separator: " / "),
            description: summary,
            tag: fallback.tag,
            doubanScore: score,
            rtScore: fallback.rtScore,
            lines: lines,
            sourceWarnings: fallback.sourceWarnings,
            backdropUrl: backdropUrl,
            logoUrl: logoUrl
        )
    }

    // MARK: - Directory Episode Grouping & Sibling Subtitle Pairing

    private struct DirectoryVideoItem {
        let id: String
        let fileName: String
        let title: String
        let poster: String
        let sizeBytes: Int64
        let playUrl: String
        let headers: [String: String]
        let directoryPath: String
        let allowInvalidCert: Bool
    }

    private struct DirectorySubtitleItem {
        let fileName: String
        let url: String
        let headers: [String: String]
        let allowInvalidCert: Bool
    }

    private static func subtitleStem(_ fileName: String) -> String {
        let decoded = (fileName.removingPercentEncoding ?? fileName)
        let leaf = (decoded as NSString).lastPathComponent
        return (leaf as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func pairDirectoryVideosAndSubtitles(
        videos: [DirectoryVideoItem],
        subtitles: [DirectorySubtitleItem],
        lineName: String
    ) -> [CmsVideo] {
        let sortedVideos = videos.sorted { lhs, rhs in
            lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }

        // Map each video index to its matched sibling external subtitles.
        var matchedSubsByIdx: [[ExternalSubtitleTrack]] = Array(repeating: [], count: sortedVideos.count)
        for (idx, v) in sortedVideos.enumerated() {
            let vStem = subtitleStem(v.fileName)
            var tracks: [ExternalSubtitleTrack] = []
            for sub in subtitles {
                let sStem = subtitleStem(sub.fileName)
                let isMatch = sortedVideos.count == 1
                    || sStem == vStem
                    || sStem.hasPrefix(vStem + ".")
                    || sStem.hasPrefix(vStem + "_")
                    || sStem.hasPrefix(vStem + "-")
                    || sStem.hasPrefix(vStem + " ")
                if isMatch {
                    let ext = (sub.fileName as NSString).pathExtension.lowercased()
                    tracks.append(
                        ExternalSubtitleTrack(
                            title: sub.fileName,
                            language: "",
                            format: ext,
                            url: sub.url,
                            headers: sub.headers,
                            isDefault: tracks.isEmpty,
                            allowInvalidCert: sub.allowInvalidCert
                        )
                    )
                }
            }
            matchedSubsByIdx[idx] = tracks
        }

        // Build full sibling episode list for multi-episode folders (natural episode grouping).
        let allEpisodes: [CmsEpisode] = sortedVideos.enumerated().map { idx, v in
            let subs = matchedSubsByIdx[idx]
            let ext = (v.fileName as NSString).pathExtension.lowercased()
            return CmsEpisode(
                name: sortedVideos.count > 1 ? v.title : "正片",
                url: v.playUrl,
                headers: v.headers,
                originalFileName: v.fileName,
                directoryPath: v.directoryPath,
                subtitleUrls: subs.map(\.url),
                allowInvalidCert: v.allowInvalidCert,
                externalSubtitles: subs,
                containerHint: ext
            )
        }

        return sortedVideos.enumerated().map { idx, v in
            let extUpper = (v.fileName as NSString).pathExtension.uppercased()
            let sizeStr = formatByteSize(v.sizeBytes)
            let remarks = sizeStr.isEmpty ? extUpper : "\(extUpper) · \(sizeStr)"
            // Rotate episodes so the tapped video plays cleanly while all sibling episodes stay in the drawer.
            let lineEpisodes: [CmsEpisode]
            if allEpisodes.count > 1 {
                let selectedFirst = allEpisodes[idx]
                let restBefore = Array(allEpisodes[..<idx])
                let restAfter = Array(allEpisodes[(idx + 1)...])
                // Preserve natural order when starting from ep 0, otherwise keep full natural order with tapped item first if single-play fallback.
                lineEpisodes = idx == 0 ? allEpisodes : ([selectedFirst] + restAfter + restBefore)
            } else {
                lineEpisodes = [allEpisodes[idx]]
            }
            return CmsVideo(
                id: v.id,
                title: v.title,
                poster: v.poster,
                remarks: remarks,
                lines: [CmsLine(name: lineName, episodes: lineEpisodes)]
            )
        }
    }

    // MARK: - WebDAV Media Folder

    private static func webdavBuildTargetUrl(baseUrl: String, subPath: String) -> (targetStr: String, normalizedSub: String) {
        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        let basePath = normalizeDavPath(URL(string: cleanBase)?.path ?? "")
        var cleanSub = normalizeDavPath(subPath)
        // Prevent double-concatenation when `subPath` repeats `baseUrl`'s Chinese/encoded prefix!
        if !basePath.isEmpty {
            if cleanSub == basePath {
                cleanSub = ""
            } else if cleanSub.hasPrefix(basePath + "/") {
                cleanSub = String(cleanSub.dropFirst(basePath.count + 1))
            }
        }
        let encodedSub: String = cleanSub
            .split(separator: "/")
            .map { seg -> String in
                let raw = String(seg)
                let decoded = decodePercentIteratively(raw)
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "/?#")
                return decoded.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
            }
            .joined(separator: "/")
        let targetStr = encodedSub.isEmpty ? "\(cleanBase)/" : "\(cleanBase)/\(encodedSub)/"
        return (targetStr, cleanSub)
    }

    private static func webdavParentSubPath(forItemId itemId: String, baseUrl: String) -> String? {
        guard let itemUrl = URL(string: itemId) else { return nil }
        let fullPath = normalizeDavPath(itemUrl.path)
        let basePath = normalizeDavPath(URL(string: normalizeHttpBaseUrl(baseUrl))?.path ?? "")
        var relative = fullPath
        if !basePath.isEmpty && relative.hasPrefix(basePath + "/") {
            relative = String(relative.dropFirst(basePath.count + 1))
        }
        let parent = parentDirectoryPath(of: relative, leadingSlash: false)
        return parent
    }

    private static func webdavList(
        account: MediaLibraryAccount,
        password: String,
        subPath: String,
        query: String,
        session: URLSession
    ) async throws -> CmsListing {
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)
        let target = webdavBuildTargetUrl(baseUrl: cleanBase, subPath: subPath)
        guard let url = URL(string: target.targetStr) else {
            throw MarcoError.invalidFormat("无效的 WebDAV 目录地址")
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(
            """
            <?xml version="1.0" encoding="utf-8"?>
            <D:propfind xmlns:D="DAV:"><D:prop><D:displayname/><D:resourcetype/><D:getcontentlength/></D:prop></D:propfind>
            """.utf8
        )
        var authHeaders: [String: String] = [:]
        if !account.username.isEmpty || !password.isEmpty {
            let auth = "Basic \(Data("\(account.username):\(password)".utf8).base64EncodedString())"
            req.setValue(auth, forHTTPHeaderField: "Authorization")
            authHeaders["Authorization"] = auth
        }
        let (data, resp) = try await session.marcoData(for: req)
        let xml = String(decoding: data, as: UTF8.self)
        let lowerXml = xml.lowercased()
        let hasMultistatus = lowerXml.contains("<multistatus") || lowerXml.contains(":multistatus")
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw MarcoError.networkFailure("WebDAV 认证失败（HTTP \(http.statusCode)），请检查用户名或密码")
            }
            if http.statusCode != 207 {
                if lowerXml.contains("<html") || lowerXml.contains("<!doctype html") || !hasMultistatus {
                    throw MarcoError.networkFailure("WebDAV 服务器返回了网页登录页或非标准响应（HTTP \(http.statusCode)），请检查 WebDAV 路径与权限")
                }
                if !(200...299).contains(http.statusCode) {
                    throw MarcoError.networkFailure("WebDAV PROPFIND 返回 HTTP \(http.statusCode)")
                }
            }
        }
        guard hasMultistatus else {
            throw MarcoError.networkFailure("WebDAV 响应缺少 <multistatus> 节点，服务器可能返回了 HTML 登录页或未开启 WebDAV 服务")
        }
        var videos = webdavParsePropfindXml(
            xml,
            baseUrl: cleanBase,
            targetUrlString: target.targetStr,
            currentSubPath: target.normalizedSub,
            authHeaders: authHeaders,
            allowInvalidCert: account.allowInvalidCert
        )
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmedQuery.isEmpty {
            videos = videos.filter { $0.title.lowercased().contains(trimmedQuery) }
        }
        return CmsListing(page: 1, pageCount: 1, videos: videos)
    }

    /// Parses a WebDAV `PROPFIND` XML multistatus response with namespace-agnostic `<*:collection`,
    /// `<*:displayname>`, `<*:getcontentlength>`, Chinese percent-encoding safety, and sibling subtitle pairing.
    public static func webdavParsePropfindXml(
        _ xml: String,
        baseUrl: String,
        targetUrlString: String,
        currentSubPath: String,
        authHeaders: [String: String],
        allowInvalidCert: Bool = false
    ) -> [CmsVideo] {
        guard let responseRe = try? NSRegularExpression(
            pattern: #"<(?:[a-zA-Z0-9_-]+:)?response\b[^>]*>([\s\S]*?)</(?:[a-zA-Z0-9_-]+:)?response>"#,
            options: [.caseInsensitive]
        ),
            let hrefRe = try? NSRegularExpression(
                pattern: #"<(?:[a-zA-Z0-9_-]+:)?href\b[^>]*>([^<]+)</(?:[a-zA-Z0-9_-]+:)?href>"#,
                options: [.caseInsensitive]
            ),
            let collectionRe = try? NSRegularExpression(
                pattern: #"<(?:[a-zA-Z0-9_-]+:)?collection\b[^>]*/?>"#,
                options: [.caseInsensitive]
            ),
            let displayNameRe = try? NSRegularExpression(
                pattern: #"<(?:[a-zA-Z0-9_-]+:)?displayname\b[^>]*>([^<]*)</(?:[a-zA-Z0-9_-]+:)?displayname>"#,
                options: [.caseInsensitive]
            ),
            let contentLengthRe = try? NSRegularExpression(
                pattern: #"<(?:[a-zA-Z0-9_-]+:)?getcontentlength\b[^>]*>(\d+)</(?:[a-zA-Z0-9_-]+:)?getcontentlength>"#,
                options: [.caseInsensitive]
            )
        else {
            return []
        }

        let cleanBase = normalizeHttpBaseUrl(baseUrl)
        let basePath = normalizeDavPath(URL(string: cleanBase)?.path ?? "")
        let targetPath = normalizeDavPath(URL(string: targetUrlString)?.path ?? "")

        var folders: [CmsVideo] = []
        var videoItems: [DirectoryVideoItem] = []
        var subtitleItems: [DirectorySubtitleItem] = []
        var seenIds = Set<String>()

        let matches = responseRe.matches(in: xml, range: NSRange(xml.startIndex..., in: xml))
        let blocks: [String]
        if !matches.isEmpty {
            blocks = matches.compactMap { m in
                Range(m.range(at: 1), in: xml).map { String(xml[$0]) }
            }
        } else {
            blocks = hrefRe.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).compactMap { m in
                Range(m.range, in: xml).map { String(xml[$0]) }
            }
        }

        for block in blocks {
            guard let hrefMatch = hrefRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let hrefRange = Range(hrefMatch.range(at: 1), in: block)
            else { continue }

            let rawHref = decodeXmlEntities(String(block[hrefRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawHref.isEmpty else { continue }

            let fullUrl = CmsParser.resolveUrl(base: targetUrlString, relative: rawHref)
            let fullPath = normalizeDavPath(URL(string: fullUrl)?.path ?? rawHref)

            // Skip self directory entry (handles both encoded and decoded Chinese path equality).
            if fullPath == targetPath
                || fullUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == targetUrlString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            {
                continue
            }

            let decodedLeaf = (fullPath as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !decodedLeaf.isEmpty, decodedLeaf != ".", decodedLeaf != ".." else { continue }

            let displayName: String = {
                if let dnMatch = displayNameRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                   let dnRange = Range(dnMatch.range(at: 1), in: block)
                {
                    let val = decodeXmlEntities(String(block[dnRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty && val != "/" { return val }
                }
                return decodedLeaf
            }()

            let byteLength: Int64 = {
                if let clMatch = contentLengthRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                   let clRange = Range(clMatch.range(at: 1), in: block),
                   let parsed = Int64(block[clRange])
                {
                    return parsed
                }
                return 0
            }()

            let isCollection = collectionRe.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)) != nil
                || rawHref.hasSuffix("/")

            if isCollection {
                let childSubPath: String = {
                    if !basePath.isEmpty && fullPath.hasPrefix(basePath + "/") {
                        return String(fullPath.dropFirst(basePath.count + 1))
                    }
                    if basePath.isEmpty && !fullPath.isEmpty {
                        return fullPath
                    }
                    return currentSubPath.isEmpty ? decodedLeaf : "\(currentSubPath)/\(decodedLeaf)"
                }()
                guard !childSubPath.isEmpty, seenIds.insert("dir:\(childSubPath)").inserted else { continue }
                folders.append(
                    CmsVideo(
                        id: childSubPath,
                        title: displayName,
                        remarks: "WebDAV 文件夹",
                        tag: folderTag
                    )
                )
            } else if isVideoFileName(decodedLeaf) || isVideoFileName(displayName) {
                guard seenIds.insert("file:\(fullUrl)").inserted else { continue }
                let effectiveFileName = isVideoFileName(displayName) ? displayName : decodedLeaf
                videoItems.append(
                    DirectoryVideoItem(
                        id: fullUrl,
                        fileName: effectiveFileName,
                        title: cleanMediaTitle(effectiveFileName),
                        poster: "",
                        sizeBytes: byteLength,
                        playUrl: fullUrl,
                        headers: authHeaders,
                        directoryPath: currentSubPath,
                        allowInvalidCert: allowInvalidCert
                    )
                )
            } else if isSubtitleFileName(decodedLeaf) || isSubtitleFileName(displayName) {
                let effectiveSubName = isSubtitleFileName(displayName) ? displayName : decodedLeaf
                subtitleItems.append(
                    DirectorySubtitleItem(
                        fileName: effectiveSubName,
                        url: fullUrl,
                        headers: authHeaders,
                        allowInvalidCert: allowInvalidCert
                    )
                )
            }
        }

        folders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let pairedFiles = pairDirectoryVideosAndSubtitles(
            videos: videoItems,
            subtitles: subtitleItems,
            lineName: "WebDAV 原画"
        )
        return folders + pairedFiles
    }

    private static func decodePercentIteratively(_ raw: String) -> String {
        var current = raw
        for _ in 0..<2 {
            guard let next = current.removingPercentEncoding, next != current else { break }
            current = next
        }
        return current
    }

    private static func normalizeDavPath(_ raw: String) -> String {
        let decoded = decodePercentIteratively(raw)
        return decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func decodeXmlEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    // MARK: - AList / OpenList

    private static func alistPostWithAutoRefresh(
        endpoint: String,
        account: MediaLibraryAccount,
        storage: IOSStorageManager,
        payload: [String: Any],
        session: URLSession
    ) async throws -> [String: Any] {
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)
        var token = storage.mediaLibrarySecret(for: account)

        func runOnce(activeToken: String) async throws -> (httpCode: Int, json: [String: Any]) {
            guard let url = URL(string: "\(cleanBase)\(endpoint)") else {
                throw MarcoError.invalidFormat("无效的 AList 接口地址")
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if !activeToken.isEmpty {
                req.setValue(activeToken, forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, resp) = try await session.marcoData(for: req)
            let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 200
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return (statusCode, json)
        }

        var result = try await runOnce(activeToken: token)
        let jsonCode = (result.json["code"] as? NSNumber)?.intValue ?? result.httpCode
        if (result.httpCode == 401 || jsonCode == 401),
           !account.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let savedPass = storage.mediaAListPassword(forAccountId: account.key),
           !savedPass.isEmpty
        {
            if let freshToken = try? await authenticateAList(
                baseUrl: cleanBase,
                username: account.username,
                password: savedPass,
                allowInvalidCert: account.allowInvalidCert,
                session: session
            ) {
                token = freshToken
                try? storage.setMediaLibrarySecret(freshToken, for: account)
                result = try await runOnce(activeToken: freshToken)
            }
        }

        if !(200...299).contains(result.httpCode) {
            throw MarcoError.networkFailure("AList 接口返回 HTTP \(result.httpCode)")
        }
        guard let code = (result.json["code"] as? NSNumber)?.intValue, code == 200 else {
            let codeVal = (result.json["code"] as? NSNumber)?.intValue ?? -1
            let msg = (result.json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw MarcoError.networkFailure(msg.isEmpty ? "AList 请求失败（错误码 \(codeVal)）" : msg)
        }
        return result.json
    }

    private static func alistList(
        account: MediaLibraryAccount,
        storage: IOSStorageManager,
        path: String,
        query: String,
        page: Int,
        session: URLSession
    ) async throws -> CmsListing {
        let dirPassword = account.extra["dirPassword"] ?? ""
        let perPage = 100
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // When searching, prefer server-side `/api/fs/search` and fall back to local filtering on failure.
        if !trimmedQuery.isEmpty,
           let searchObj = try? await alistPostWithAutoRefresh(
               endpoint: "/api/fs/search",
               account: account,
               storage: storage,
               payload: [
                   "parent": path,
                   "keywords": trimmedQuery,
                   "scope": 0,
                   "page": max(1, page),
                   "per_page": perPage,
                   "password": dirPassword,
               ],
               session: session
           )
        {
            let dataMap = (searchObj["data"] as? [String: Any]) ?? [:]
            let content = (dataMap["content"] as? [[String: Any]]) ?? []
            let total = (dataMap["total"] as? NSNumber)?.intValue ?? content.count
            var folders: [CmsVideo] = []
            var videoItems: [DirectoryVideoItem] = []
            for entry in content {
                guard let name = entry["name"] as? String, !name.isEmpty else { continue }
                let parent = ((entry["parent"] as? String) ?? path)
                let cleanParent = parent == "/" ? "" : (parent.hasSuffix("/") ? String(parent.dropLast()) : parent)
                let fullPath = "\(cleanParent)/\(name)"
                let isDir = (entry["is_dir"] as? Bool) ?? false
                if isDir {
                    folders.append(CmsVideo(id: fullPath, title: name, remarks: "文件夹", tag: folderTag))
                } else if isVideoFileName(name) {
                    let sizeBytes = (entry["size"] as? NSNumber)?.int64Value ?? 0
                    let playUrl = "mmalist://play?key=\(qEnc(account.key))&path=\(qEnc(fullPath))"
                    videoItems.append(
                        DirectoryVideoItem(
                            id: fullPath,
                            fileName: name,
                            title: cleanMediaTitle(name),
                            poster: (entry["thumb"] as? String) ?? "",
                            sizeBytes: sizeBytes,
                            playUrl: playUrl,
                            headers: [:],
                            directoryPath: parent,
                            allowInvalidCert: account.allowInvalidCert
                        )
                    )
                }
            }
            let videos = folders + pairDirectoryVideosAndSubtitles(videos: videoItems, subtitles: [], lineName: "AList 原画")
            let pageCount = max(page, (total + perPage - 1) / perPage)
            return CmsListing(page: max(1, page), pageCount: max(1, pageCount), videos: videos)
        }

        let obj = try await alistPostWithAutoRefresh(
            endpoint: "/api/fs/list",
            account: account,
            storage: storage,
            payload: [
                "path": path,
                "password": dirPassword,
                "page": max(1, page),
                "per_page": perPage,
                "refresh": false,
            ],
            session: session
        )
        let dataMap = (obj["data"] as? [String: Any]) ?? [:]
        let content = (dataMap["content"] as? [[String: Any]]) ?? []
        let total = (dataMap["total"] as? NSNumber)?.intValue ?? content.count
        let cleanParent = path == "/" ? "" : (path.hasSuffix("/") ? String(path.dropLast()) : path)
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)

        var folders: [CmsVideo] = []
        var videoItems: [DirectoryVideoItem] = []
        var subtitleItems: [DirectorySubtitleItem] = []
        for entry in content {
            guard let name = entry["name"] as? String, !name.isEmpty else { continue }
            let isDir = (entry["is_dir"] as? Bool) ?? false
            let fullPath = "\(cleanParent)/\(name)"
            if isDir {
                folders.append(CmsVideo(id: fullPath, title: name, remarks: "文件夹", tag: folderTag))
            } else if isVideoFileName(name) {
                let sizeBytes = (entry["size"] as? NSNumber)?.int64Value ?? 0
                let playUrl = "mmalist://play?key=\(qEnc(account.key))&path=\(qEnc(fullPath))"
                videoItems.append(
                    DirectoryVideoItem(
                        id: fullPath,
                        fileName: name,
                        title: cleanMediaTitle(name),
                        poster: (entry["thumb"] as? String) ?? "",
                        sizeBytes: sizeBytes,
                        playUrl: playUrl,
                        headers: [:],
                        directoryPath: path,
                        allowInvalidCert: account.allowInvalidCert
                    )
                )
            } else if isSubtitleFileName(name) {
                let sign = ((entry["sign"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let subUrl = alistDirectDownloadUrl(cleanBase: cleanBase, path: fullPath, sign: sign)
                subtitleItems.append(
                    DirectorySubtitleItem(
                        fileName: name,
                        url: subUrl,
                        headers: [:],
                        allowInvalidCert: account.allowInvalidCert
                    )
                )
            }
        }
        folders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var videos = folders + pairDirectoryVideosAndSubtitles(
            videos: videoItems,
            subtitles: subtitleItems,
            lineName: "AList 原画"
        )
        if !trimmedQuery.isEmpty {
            let lq = trimmedQuery.lowercased()
            videos = videos.filter { $0.title.lowercased().contains(lq) }
        }
        let pageCount = max(page, (total + perPage - 1) / perPage)
        return CmsListing(page: max(1, page), pageCount: max(1, pageCount), videos: videos)
    }

    private static func resolveAListEpisode(
        episode: CmsEpisode,
        account: MediaLibraryAccount,
        path: String,
        storage: IOSStorageManager,
        session: URLSession
    ) async throws -> CmsEpisode {
        let dirPassword = account.extra["dirPassword"] ?? ""
        let obj = try await alistPostWithAutoRefresh(
            endpoint: "/api/fs/get",
            account: account,
            storage: storage,
            payload: ["path": path, "password": dirPassword],
            session: session
        )
        let dataMap = (obj["data"] as? [String: Any]) ?? [:]
        let cleanBase = normalizeHttpBaseUrl(account.baseUrl)

        var forwardedHeaders: [String: String] = [:]
        if let rawHeaders = dataMap["header"] as? [String: Any] {
            for (k, v) in rawHeaders {
                if let s = v as? String, !s.isEmpty {
                    forwardedHeaders[k] = s
                } else if let arr = v as? [String], let first = arr.first, !first.isEmpty {
                    forwardedHeaders[k] = arr.joined(separator: ", ")
                }
            }
        }

        let resolvedUrl: String
        if let rawUrl = (dataMap["raw_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawUrl.isEmpty {
            resolvedUrl = rawUrl
        } else {
            let sign = ((dataMap["sign"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedUrl = alistDirectDownloadUrl(cleanBase: cleanBase, path: path, sign: sign)
        }
        let sameOrigin: Bool = {
            guard let u1 = URL(string: resolvedUrl), let u2 = URL(string: cleanBase) else { return false }
            return originString(for: u1) == originString(for: u2)
        }()
        let ext = (path as NSString).pathExtension.lowercased()
        return CmsEpisode(
            name: episode.name,
            url: resolvedUrl,
            headers: forwardedHeaders,
            originalFileName: episode.originalFileName.isEmpty ? (path as NSString).lastPathComponent : episode.originalFileName,
            directoryPath: episode.directoryPath,
            subtitleUrls: episode.subtitleUrls,
            allowInvalidCert: sameOrigin ? account.allowInvalidCert : false,
            externalSubtitles: episode.externalSubtitles,
            containerHint: episode.containerHint.isEmpty ? ext : episode.containerHint,
            audioCodecHint: episode.audioCodecHint
        )
    }

    private static func alistDirectDownloadUrl(cleanBase: String, path: String, sign: String) -> String {
        let encodedPath = path
            .split(separator: "/")
            .map { seg -> String in
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "/?#")
                return String(seg).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(seg)
            }
            .joined(separator: "/")
        let signQuery = sign.isEmpty ? "" : "?sign=\(qEnc(sign))"
        return "\(cleanBase)/d/\(encodedPath)\(signQuery)"
    }

    // MARK: - SMB2 & Local

    private static func smbList(account: MediaLibraryAccount, password: String, relativePath: String) async throws -> CmsListing {
        let parsed = Smb2Client.parseAddress(
            account.host.isEmpty ? account.baseUrl : account.host,
            shareName: account.shareName,
            subPath: account.path,
            port: account.port,
            username: account.username,
            domain: account.domain
        )
        let effectiveRelPath = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\")).isEmpty
            ? parsed.subPath
            : relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        let client = try await Smb2Client.connect(
            host: parsed.host,
            port: parsed.port,
            share: parsed.share,
            username: parsed.username,
            password: password,
            domain: parsed.domain
        )
        let entries: [Smb2Entry]
        do {
            entries = try await client.listDirectory(effectiveRelPath)
            await client.close()
        } catch {
            await client.close()
            throw error
        }

        var folders: [CmsVideo] = []
        var videoItems: [DirectoryVideoItem] = []
        var subtitleItems: [DirectorySubtitleItem] = []
        for entry in entries {
            if entry.isDir {
                folders.append(CmsVideo(id: entry.relativePath, title: entry.name, remarks: "SMB 文件夹", tag: folderTag))
            } else if isVideoFileName(entry.name) {
                let playUrl = "mmsmb://play?key=\(qEnc(account.key))&path=\(qEnc(entry.relativePath))"
                videoItems.append(
                    DirectoryVideoItem(
                        id: entry.relativePath,
                        fileName: entry.name,
                        title: cleanMediaTitle(entry.name),
                        poster: "",
                        sizeBytes: entry.size,
                        playUrl: playUrl,
                        headers: [:],
                        directoryPath: effectiveRelPath,
                        allowInvalidCert: false
                    )
                )
            } else if isSubtitleFileName(entry.name) {
                let subUrl = "mmsmb://sub?key=\(qEnc(account.key))&path=\(qEnc(entry.relativePath))"
                subtitleItems.append(
                    DirectorySubtitleItem(
                        fileName: entry.name,
                        url: subUrl,
                        headers: [:],
                        allowInvalidCert: false
                    )
                )
            }
        }
        folders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let files = pairDirectoryVideosAndSubtitles(
            videos: videoItems,
            subtitles: subtitleItems,
            lineName: "SMB2 直连"
        )
        return CmsListing(page: 1, pageCount: 1, videos: folders + files)
    }

    private static func localList(account: MediaLibraryAccount, subPath: String, storage: IOSStorageManager) -> CmsListing {
        if account.extra["mode"] == "files" {
            let imported = storage.localImportedFiles(for: account)
            var videoItems: [DirectoryVideoItem] = []
            var subtitleItems: [DirectorySubtitleItem] = []
            var scannedDirs = Set<String>()
            for item in imported {
                var resolvedPath = item.path
                var fileSize = item.sizeBytes
                if !item.bookmarkBase64.isEmpty,
                   let resolved = storage.resolveSecurityScopedBookmark(base64: item.bookmarkBase64)
                {
                    resolvedPath = resolved.url.path
                    if fileSize <= 0,
                       let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedPath),
                       let sz = (attrs[.size] as? NSNumber)?.int64Value
                    {
                        fileSize = sz
                    }
                    resolved.stopAccess()
                }
                guard isVideoFileName(item.name) else { continue }
                let parentDir = (resolvedPath as NSString).deletingLastPathComponent
                if !parentDir.isEmpty && scannedDirs.insert(parentDir).inserted,
                   let siblings = try? FileManager.default.contentsOfDirectory(atPath: parentDir)
                {
                    for name in siblings.sorted() where !name.hasPrefix(".") && isSubtitleFileName(name) {
                        let subFull = (parentDir as NSString).appendingPathComponent(name)
                        subtitleItems.append(
                            DirectorySubtitleItem(
                                fileName: name,
                                url: URL(fileURLWithPath: subFull).absoluteString,
                                headers: [:],
                                allowInvalidCert: false
                            )
                        )
                    }
                }
                let playUrl = "mmlocal://play?key=\(qEnc(account.key))&path=\(qEnc(resolvedPath))"
                videoItems.append(
                    DirectoryVideoItem(
                        id: resolvedPath,
                        fileName: item.name,
                        title: cleanMediaTitle(item.name),
                        poster: "",
                        sizeBytes: fileSize,
                        playUrl: playUrl,
                        headers: [:],
                        directoryPath: parentDir,
                        allowInvalidCert: false
                    )
                )
            }
            let videos = pairDirectoryVideosAndSubtitles(videos: videoItems, subtitles: subtitleItems, lineName: "本地原画")
            return CmsListing(page: 1, pageCount: 1, videos: videos)
        }

        if let resolved = storage.resolveLocalAccountUrl(account) {
            defer { resolved.stopAccess() }
            return localList(rootPath: resolved.url.path, subPath: subPath, accountKey: account.key)
        }
        return localList(rootPath: account.path, subPath: subPath, accountKey: account.key)
    }

    private static func localList(rootPath: String, subPath: String, accountKey: String) -> CmsListing {
        let targetDir = subPath.isEmpty ? rootPath : (rootPath as NSString).appendingPathComponent(subPath)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: targetDir) else {
            return CmsListing()
        }
        var folders: [CmsVideo] = []
        var videoItems: [DirectoryVideoItem] = []
        var subtitleItems: [DirectorySubtitleItem] = []

        for name in names.sorted() where !name.hasPrefix(".") {
            let full = (targetDir as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue {
                let rel = subPath.isEmpty ? name : "\(subPath)/\(name)"
                folders.append(CmsVideo(id: rel, title: name, remarks: "本地文件夹", tag: folderTag))
            } else if isVideoFileName(name) {
                let attrs = try? FileManager.default.attributesOfItem(atPath: full)
                let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let keyParam = accountKey.isEmpty ? "" : "key=\(qEnc(accountKey))&"
                let playUrl = "mmlocal://play?\(keyParam)path=\(qEnc(full))"
                videoItems.append(
                    DirectoryVideoItem(
                        id: full,
                        fileName: name,
                        title: cleanMediaTitle(name),
                        poster: "",
                        sizeBytes: sizeBytes,
                        playUrl: playUrl,
                        headers: [:],
                        directoryPath: subPath,
                        allowInvalidCert: false
                    )
                )
            } else if isSubtitleFileName(name) {
                subtitleItems.append(
                    DirectorySubtitleItem(
                        fileName: name,
                        url: URL(fileURLWithPath: full).absoluteString,
                        headers: [:],
                        allowInvalidCert: false
                    )
                )
            }
        }
        folders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let files = pairDirectoryVideosAndSubtitles(
            videos: videoItems,
            subtitles: subtitleItems,
            lineName: "本地原画"
        )
        return CmsListing(page: 1, pageCount: 1, videos: folders + files)
    }

    // MARK: - Personal Cloud Netdisk Library

    private static func resolveCloudAccount(
        key rawKey: String,
        storage: IOSStorageManager
    ) -> (provider: NetdiskProvider, rootFolderId: String, displayName: String, driveId: String)? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if let acc = storage.personalCloudAccounts().first(where: { $0.id == key }) {
            let root = acc.rootFolderId.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                provider: acc.provider,
                rootFolderId: root.isEmpty ? acc.provider.rootFolderId : root,
                displayName: acc.label.isEmpty ? acc.provider.displayName : acc.label,
                driveId: acc.driveId
            )
        }
        if let provider = NetdiskProvider.fromKey(key) {
            return (
                provider: provider,
                rootFolderId: provider.rootFolderId,
                displayName: provider.displayName,
                driveId: ""
            )
        }
        if let acc = storage.mediaLibraryAccounts().first(where: { $0.kind == .personalCloud && $0.key == key }) {
            let providerRaw = acc.extra["provider"] ?? acc.key
            if let provider = NetdiskProvider.fromKey(providerRaw) {
                let root = acc.path.trimmingCharacters(in: .whitespacesAndNewlines)
                return (
                    provider: provider,
                    rootFolderId: root.isEmpty ? provider.rootFolderId : root,
                    displayName: acc.label.isEmpty ? provider.displayName : acc.label,
                    driveId: acc.extra["driveId"] ?? ""
                )
            }
        }
        return nil
    }

    private static func cloudPageToListing(_ pageResult: PersonalCloudPageResult, query: String) -> CmsListing {
        var folders: [CmsVideo] = []
        var videoItems: [DirectoryVideoItem] = []
        var providerDisplay = "网盘"
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for file in pageResult.items {
            providerDisplay = file.provider.displayName
            if file.isDir {
                if !trimmedQuery.isEmpty && !file.name.lowercased().contains(trimmedQuery) {
                    continue
                }
                let folderId = (file.provider == .baidu && !file.path.isEmpty) ? file.path : file.id
                folders.append(
                    CmsVideo(
                        id: folderId,
                        title: file.name,
                        poster: CmsParser.cleanPosterUrl(file.thumbnail),
                        remarks: "\(file.provider.displayName)文件夹",
                        tag: folderTag
                    )
                )
            } else if isVideoFileName(file.name) {
                let displayTitle = cleanMediaTitle(file.name)
                if !trimmedQuery.isEmpty
                    && !displayTitle.lowercased().contains(trimmedQuery)
                    && !file.name.lowercased().contains(trimmedQuery)
                {
                    continue
                }
                let effectiveDriveId = file.driveId.isEmpty ? pageResult.driveId : file.driveId
                let playUrl = buildCloudEpisodeUrl(
                    provider: file.provider,
                    fileId: file.id,
                    name: file.name,
                    driveId: effectiveDriveId,
                    path: file.path,
                    pickCode: file.pickCode
                )
                videoItems.append(
                    DirectoryVideoItem(
                        id: file.id,
                        fileName: file.name,
                        title: displayTitle,
                        poster: CmsParser.cleanPosterUrl(file.thumbnail),
                        sizeBytes: file.size,
                        playUrl: playUrl,
                        headers: [:],
                        directoryPath: file.path,
                        allowInvalidCert: false
                    )
                )
            }
        }

        let videos = pairDirectoryVideosAndSubtitles(
            videos: videoItems,
            subtitles: [],
            lineName: "\(providerDisplay)原画"
        )
        let currentPage = max(1, pageResult.page)
        let pageCount = pageResult.hasMore ? max(currentPage + 1, 2) : currentPage
        return CmsListing(page: currentPage, pageCount: pageCount, videos: folders + videos)
    }

    internal static func buildCloudEpisodeUrl(
        provider: NetdiskProvider,
        fileId: String,
        name: String,
        driveId: String = "",
        path: String = "",
        pickCode: String = ""
    ) -> String {
        var queryParts: [String] = []
        if !name.isEmpty { queryParts.append("name=\(qEnc(name))") }
        if !driveId.isEmpty { queryParts.append("driveId=\(qEnc(driveId))") }
        if !path.isEmpty { queryParts.append("path=\(qEnc(path))") }
        if !pickCode.isEmpty { queryParts.append("pickCode=\(qEnc(pickCode))") }
        let base = "mmcloudlib://\(provider.rawValue)/\(qEnc(fileId))"
        return queryParts.isEmpty ? base : "\(base)?\(queryParts.joined(separator: "&"))"
    }

    internal static func parseCloudEpisodeUrl(_ rawUrl: String, fallbackName: String) -> PersonalCloudFile? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("mmcloudlib://") else { return nil }
        let rest = String(trimmed.dropFirst("mmcloudlib://".count))
        let querySplit = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart = String(querySplit[0])
        let queryPart = querySplit.count > 1 ? String(querySplit[1]) : ""

        var queryMap: [String: String] = [:]
        for pair in queryPart.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
            let v = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            if !k.isEmpty { queryMap[k] = v }
        }

        let slashParts = pathPart.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let rawHost = slashParts.first.map(String.init) ?? ""
        let rawPathId = slashParts.count > 1
            ? (String(slashParts[1]).removingPercentEncoding ?? String(slashParts[1]))
            : ""

        let providerKey = rawHost.lowercased() == "play" ? (queryMap["provider"] ?? "") : rawHost
        guard let provider = NetdiskProvider.fromKey(providerKey) else { return nil }

        let fileId = !rawPathId.isEmpty ? rawPathId : (queryMap["id"] ?? "")
        let pickCode = queryMap["pickCode"] ?? ""
        let path = queryMap["path"] ?? ""
        let driveId = queryMap["driveId"] ?? ""
        guard !fileId.isEmpty || !pickCode.isEmpty || !path.isEmpty else { return nil }

        let fileName = (queryMap["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return PersonalCloudFile(
            id: fileId.isEmpty ? pickCode : fileId,
            provider: provider,
            name: fileName.isEmpty ? fallbackName : fileName,
            isDir: false,
            driveId: driveId,
            path: path,
            pickCode: pickCode
        )
    }

    // MARK: - Formatting & Utilities

    private static func copyVideo(_ fallback: CmsVideo, lines: [CmsLine]) -> CmsVideo {
        CmsVideo(
            id: fallback.id,
            title: fallback.title,
            poster: fallback.poster,
            remarks: fallback.remarks,
            year: fallback.year,
            area: fallback.area,
            actor: fallback.actor,
            director: fallback.director,
            description: fallback.description,
            tag: fallback.tag,
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines,
            sourceWarnings: fallback.sourceWarnings,
            backdropUrl: fallback.backdropUrl,
            logoUrl: fallback.logoUrl
        )
    }

    private static func parentDirectoryPath(of path: String, leadingSlash: Bool) -> String {
        let norm = path.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let slash = norm.lastIndex(of: "/") else {
            return leadingSlash ? "/" : ""
        }
        let parent = String(norm[..<slash])
        return leadingSlash ? "/\(parent)" : parent
    }

    private static func formatByteSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let kb: Double = 1024
        let mb = kb * 1024
        let gb = mb * 1024
        let val = Double(bytes)
        if val >= gb { return String(format: "%.2f GB", val / gb) }
        if val >= mb { return String(format: "%.1f MB", val / mb) }
        if val >= kb { return String(format: "%.0f KB", val / kb) }
        return "\(bytes) B"
    }

    // MARK: - HTTP Helpers

    private static func getJson(urlString: String, headers: [String: String], session: URLSession) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw MarcoError.invalidFormat("无效的媒体库请求地址") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "GET"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.marcoData(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("媒体库返回 HTTP \(http.statusCode)")
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func postJson(urlString: String, headers: [String: String], payload: [String: Any], session: URLSession) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw MarcoError.invalidFormat("无效的媒体库请求地址") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await session.marcoData(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("媒体库返回 HTTP \(http.statusCode)")
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func qEnc(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
