// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Shared file entry model returned by anonymous/authenticated cloud share listing
/// across Quark, UC, Baidu, AliyunDrive, and 115.
public struct CloudShareFileEntry: Hashable, Sendable {
    public var provider: String
    public var fid: String
    public var fileName: String
    public var parentDirId: String
    public var directoryPath: String
    public var size: Int64
    public var shareFidToken: String
    public var passcode: String
    public var shareUrl: String
    public var sha1: String
    public var playUrl: String
    public var subtitleUrls: [String]
    public var specTags: [String]
    public var isSpecial: Bool

    public init(
        provider: String,
        fid: String,
        fileName: String,
        parentDirId: String = "0",
        directoryPath: String = "",
        size: Int64 = 0,
        shareFidToken: String = "",
        passcode: String = "",
        shareUrl: String = "",
        sha1: String = "",
        playUrl: String = "",
        subtitleUrls: [String] = [],
        specTags: [String] = [],
        isSpecial: Bool = false
    ) {
        self.provider = provider
        self.fid = fid
        self.fileName = fileName
        self.parentDirId = parentDirId
        self.directoryPath = directoryPath
        self.size = size
        self.shareFidToken = shareFidToken
        self.passcode = passcode
        self.shareUrl = shareUrl
        self.sha1 = sha1
        self.playUrl = playUrl
        self.subtitleUrls = subtitleUrls
        self.specTags = specTags
        self.isSpecial = isSpecial
    }
}

/// Shared listing result returned by cloud share clients.
public struct CloudShareListResult: Sendable {
    public var provider: String
    public var normalizedShareUrl: String
    public var shareTitle: String
    public var files: [CloudShareFileEntry]
    public var subtitles: [CloudShareFileEntry]
    public var warnings: [String]

    public init(
        provider: String,
        normalizedShareUrl: String,
        shareTitle: String = "",
        files: [CloudShareFileEntry] = [],
        subtitles: [CloudShareFileEntry] = [],
        warnings: [String] = []
    ) {
        self.provider = provider
        self.normalizedShareUrl = normalizedShareUrl
        self.shareTitle = shareTitle
        self.files = files
        self.subtitles = subtitles
        self.warnings = warnings
    }
}

/// Native Quark Cloud Drive client supporting anonymous public share tree listing
/// (without requiring login) and authenticated single-file playback resolution with
/// `0000temp` non-destructive save and `__puus` cookie rotation.
public final class QuarkDriveClient: @unchecked Sendable {
    public static let shared = QuarkDriveClient()

    public static let electronUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch"
    public static let referer = "https://pan.quark.cn/"
    public static let origin = "https://pan.quark.cn"
    public static let incompleteListingWarning = "目录返回不完整或总数不一致，已保留原网盘实际返回的视频，请稍后重试"

    private static let mobileH5UserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let h5FallbackHost = "drive-h.quark.cn"
    private static let rfc3986UnreservedAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
    private static let maxResponseBytes = 4 * 1024 * 1024
    private static let pageSize = 200
    private static let maxDirectories = 128
    private static let maxRequests = 256
    private static let maxFiles = 5000
    private static let mp3MinAudioBookBytes: Int64 = 15 * 1024 * 1024

    internal static let videoExtensions: Set<String> = [
        "mp4", "mkv", "ts", "m3u8", "mov", "avi", "flv", "wmv",
        "webm", "m4v", "m2ts", "mts", "rmvb", "mpg", "mpeg", "iso",
    ]
    internal static let subtitleExtensions: Set<String> = [
        "srt", "ass", "ssa", "vtt", "sub", "sup",
    ]
    internal static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "001", "z01",
    ]

    private static let cacheTtlSeconds: TimeInterval = 600.0

    private struct CachedShareFileToken {
        let stoken: String
        let shareFidToken: String
        let pdirFid: String
        let fileName: String
        let subtitleUrls: [String]
        let cachedAt: Date
    }

    private struct CachedValidatedSession {
        let cookie: String
        let memberType: String
        let expiresAt: Date
    }

    private struct CachedTempDirFid {
        let fid: String
        let expiresAt: Date
    }

    private let httpClient: ResilientHttpClient
    private let apiBaseUrl: String
    private let resolveFlightLock = NSLock()
    private var inFlightResolveTasks: [String: Task<ResolvedPlayback, Error>] = [:]
    private var inFlightResolveTokens: [String: UUID] = [:]
    private var inFlightCookieCallbacks: [String: [(String) -> Void]] = [:]
    private let cacheLock = NSLock()
    private var shareFileTokenCache: [String: CachedShareFileToken] = [:]
    private var validatedSessionCache: [String: CachedValidatedSession] = [:]
    private var tempDirFidCache: [String: CachedTempDirFid] = [:]

    /// Clears all in-memory session, `0000temp`, and share-file token caches (useful for account switch or test isolation).
    public func clearCaches() {
        cacheLock.lock()
        shareFileTokenCache.removeAll()
        validatedSessionCache.removeAll()
        tempDirFidCache.removeAll()
        cacheLock.unlock()
    }

    private static func accountIdentityKey(for cookie: String) -> String {
        let pairs = NetdiskSessionValidator.parseCookiePairs(cookie)
        if let pus = pairs["__pus"], !pus.isEmpty {
            return "pus:\(cookieFingerprint(pus))"
        }
        return "ck:\(cookieFingerprint(cookie))"
    }

    private func storeShareFileToken(
        pwdId: String,
        fid: String,
        stoken: String,
        shareFidToken: String,
        pdirFid: String,
        fileName: String,
        subtitleUrls: [String] = []
    ) {
        guard !pwdId.isEmpty, !fid.isEmpty, !stoken.isEmpty, !shareFidToken.isEmpty else { return }
        let key = "\(pwdId)|\(fid)"
        let now = Date()
        cacheLock.lock()
        let preservedSubtitles: [String]
        if subtitleUrls.isEmpty, let existing = shareFileTokenCache[key],
           now.timeIntervalSince(existing.cachedAt) <= Self.cacheTtlSeconds
        {
            preservedSubtitles = existing.subtitleUrls
        } else {
            preservedSubtitles = subtitleUrls
        }
        shareFileTokenCache[key] = CachedShareFileToken(
            stoken: stoken,
            shareFidToken: shareFidToken,
            pdirFid: pdirFid,
            fileName: fileName,
            subtitleUrls: preservedSubtitles,
            cachedAt: now
        )
        cacheLock.unlock()
    }

    private func getCachedShareFileToken(pwdId: String, fid: String) -> CachedShareFileToken? {
        guard !pwdId.isEmpty, !fid.isEmpty else { return nil }
        let key = "\(pwdId)|\(fid)"
        let now = Date()
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let entry = shareFileTokenCache[key] else { return nil }
        if now.timeIntervalSince(entry.cachedAt) > Self.cacheTtlSeconds {
            shareFileTokenCache.removeValue(forKey: key)
            return nil
        }
        return entry
    }

    private func invalidateShareFileToken(pwdId: String, fid: String) {
        guard !pwdId.isEmpty, !fid.isEmpty else { return }
        let key = "\(pwdId)|\(fid)"
        cacheLock.lock()
        shareFileTokenCache.removeValue(forKey: key)
        cacheLock.unlock()
    }

    private func invalidateSessionCache(for cookie: String) {
        let acctKey = Self.accountIdentityKey(for: cookie)
        cacheLock.lock()
        validatedSessionCache.removeValue(forKey: acctKey)
        cacheLock.unlock()
    }

    private func updateSessionCacheCookie(_ rotatedCookie: String) {
        let acctKey = Self.accountIdentityKey(for: rotatedCookie)
        let now = Date()
        cacheLock.lock()
        if let existing = validatedSessionCache[acctKey], now < existing.expiresAt {
            validatedSessionCache[acctKey] = CachedValidatedSession(
                cookie: rotatedCookie,
                memberType: existing.memberType,
                expiresAt: existing.expiresAt
            )
        }
        cacheLock.unlock()
    }

    private func invalidateTempDirCache(for cookie: String) {
        let acctKey = Self.accountIdentityKey(for: cookie)
        cacheLock.lock()
        tempDirFidCache.removeValue(forKey: acctKey)
        cacheLock.unlock()
    }

    /// Strict RFC 3986 query component percent-encoding.
    /// Escapes `+` (`%2B`), `/` (`%2F`), `=` (`%3D`), `&` (`%26`), `?` (`%3F`), `#` (`%23`),
    /// space (`%20`), and all non-ASCII UTF-8 bytes so Base64 tokens (such as Quark `stoken`)
    /// are never corrupted by `URLComponents.queryItems`.
    public static func rfc3986EncodeQueryComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: Self.rfc3986UnreservedAllowed) ?? value
    }

    internal static func buildRfc3986EncodedQuery(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            "\(rfc3986EncodeQueryComponent(key))=\(rfc3986EncodeQueryComponent(value))"
        }.joined(separator: "&")
    }

    private static func cookieFingerprint(_ cookie: String) -> String {
        let digest = SHA256.hash(data: Data(cookie.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public init(
        httpClient: ResilientHttpClient = .shared,
        apiBaseUrl: String = "https://drive-pc.quark.cn"
    ) {
        self.httpClient = httpClient
        self.apiBaseUrl = apiBaseUrl.hasSuffix("/") ? String(apiBaseUrl.dropLast()) : apiBaseUrl
    }

    public convenience init(
        session: URLSession,
        apiBaseUrl: String = "https://drive-pc.quark.cn"
    ) {
        self.init(httpClient: ResilientHttpClient(session: session), apiBaseUrl: apiBaseUrl)
    }

    // MARK: - Share URL Parsing

    public struct ParsedQuarkShare: Hashable, Sendable {
        public let pwdId: String
        public let passcode: String
        public let initialPdirFid: String
        public let fid: String
        public let normalizedShareUrl: String
        public let stoken: String
        public let shareFidToken: String
        public let fileName: String

        public init(
            pwdId: String,
            passcode: String,
            initialPdirFid: String,
            fid: String,
            normalizedShareUrl: String,
            stoken: String = "",
            shareFidToken: String = "",
            fileName: String = ""
        ) {
            self.pwdId = pwdId
            self.passcode = passcode
            self.initialPdirFid = initialPdirFid
            self.fid = fid
            self.normalizedShareUrl = normalizedShareUrl
            self.stoken = stoken
            self.shareFidToken = shareFidToken
            self.fileName = fileName
        }
    }

    public static func parseShareUrl(_ rawUrl: String) -> ParsedQuarkShare? {
        parseShareUrlInternal(rawUrl, depth: 0)
    }

    private static func percentDecodeUrlIfNeeded(_ raw: String) -> String {
        var current = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            let lower = current.lowercased()
            let looksEncoded = lower.hasPrefix("http%3a")
                || lower.hasPrefix("https%3a")
                || lower.hasPrefix("mmwogg%3a")
                || lower.hasPrefix("mmcloud%3a")
                || lower.hasPrefix("mmquark%3a")
                || lower.hasPrefix("mmshare%3a")
                || lower.hasPrefix("push%3a")
                || lower.contains("%3a%2f%2f")
            guard looksEncoded,
                  let decoded = current.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !decoded.isEmpty,
                  decoded != current
            else {
                break
            }
            current = decoded
        }
        return current
    }

    private static let quarkPasscodeQueryKeys: [String] = [
        "passcode", "pwd", "password", "code", "share_pwd", "sharepwd", "accesscode", "pass_code",
    ]

    private static func parseShareUrlInternal(_ rawUrl: String, depth: Int) -> ParsedQuarkShare? {
        guard depth < 6 else { return nil }
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()

        // 1. Unwrap mmshare:// and push:// wrappers (supporting raw, percent-encoded, and query-wrapped forms)
        if lower.hasPrefix("mmshare://") || lower.hasPrefix("push://") {
            let prefixLen = lower.hasPrefix("mmshare://") ? "mmshare://".count : "push://".count
            let body = String(trimmed.dropFirst(prefixLen)).trimmingCharacters(in: .whitespacesAndNewlines)
            let decodedBody = percentDecodeUrlIfNeeded(body)

            if let comps = URLComponents(string: trimmed),
               let items = comps.queryItems,
               !decodedBody.lowercased().hasPrefix("http://"),
               !decodedBody.lowercased().hasPrefix("https://")
            {
                func qVal(_ names: [String]) -> String {
                    for name in names {
                        if let v = items.first(where: { $0.name.lowercased() == name })?.value?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !v.isEmpty
                        {
                            return v
                        }
                    }
                    return ""
                }
                let inner = qVal(["share", "url"])
                if !inner.isEmpty,
                   let base = parseShareUrlInternal(percentDecodeUrlIfNeeded(inner), depth: depth + 1)
                {
                    let outerFid = qVal(["fid", "file_id"])
                    let outerPdir = qVal(["pdir_fid", "parent", "parent_fid", "folder_id"])
                    let outerPass = qVal(quarkPasscodeQueryKeys)
                    let outerStoken = qVal(["stoken"])
                    let outerFidToken = qVal(["fid_token", "share_fid_token"])
                    let outerName = qVal(["name", "file_name", "filename"])
                    let effPass = outerPass.isEmpty ? base.passcode : outerPass
                    let effPdir = isValidIdentifier(outerPdir) ? outerPdir : base.initialPdirFid
                    let effFid = isValidIdentifier(outerFid) ? outerFid : base.fid
                    let effStoken = outerStoken.isEmpty ? base.stoken : outerStoken
                    let effFidToken = outerFidToken.isEmpty ? base.shareFidToken : outerFidToken
                    let effName = outerName.isEmpty ? base.fileName : outerName
                    var canonical = "https://pan.quark.cn/s/\(base.pwdId)"
                    if !effPass.isEmpty { canonical += "?pwd=\(effPass)" }
                    return ParsedQuarkShare(
                        pwdId: base.pwdId,
                        passcode: effPass,
                        initialPdirFid: effPdir,
                        fid: effFid,
                        normalizedShareUrl: canonical,
                        stoken: effStoken,
                        shareFidToken: effFidToken,
                        fileName: effName
                    )
                }
            }

            if !decodedBody.isEmpty && decodedBody != trimmed {
                return parseShareUrlInternal(decodedBody, depth: depth + 1)
            }
        }

        // 2. Handle mmwogg://quark, mmcloud://quark, and mmquark:// URIs
        if lower.hasPrefix("mmquark://") {
            let body = String(trimmed.dropFirst("mmquark://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            let decodedBody = percentDecodeUrlIfNeeded(body)
            let lowerDecoded = decodedBody.lowercased()
            if lowerDecoded.hasPrefix("http://")
                || lowerDecoded.hasPrefix("https://")
                || lowerDecoded.hasPrefix("mmwogg://")
                || lowerDecoded.hasPrefix("mmcloud://")
                || lowerDecoded.hasPrefix("mmshare://")
                || lowerDecoded.hasPrefix("push://")
            {
                return parseShareUrlInternal(decodedBody, depth: depth + 1)
            }
        }

        if let comps = URLComponents(string: trimmed),
           let scheme = comps.scheme?.lowercased(),
           (scheme == "mmwogg" || scheme == "mmcloud" || scheme == "mmquark")
        {
            if (scheme == "mmwogg" || scheme == "mmcloud") && comps.host?.lowercased() != "quark" {
                return nil
            }
            let q = comps.queryItems ?? []
            func qVal(_ names: [String]) -> String {
                for name in names {
                    if let v = q.first(where: { $0.name.lowercased() == name })?.value?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !v.isEmpty
                    {
                        return v
                    }
                }
                return ""
            }
            let outerFid = qVal(["fid", "file_id"])
            let outerPdir = qVal(["pdir_fid", "parent", "parent_fid", "folder_id"])
            let outerPasscode = qVal(quarkPasscodeQueryKeys)
            let outerStoken = qVal(["stoken"])
            let outerFidToken = qVal(["fid_token", "share_fid_token"])
            let outerName = qVal(["name", "file_name", "filename"])
            let innerShare = qVal(["share", "url"])

            if !innerShare.isEmpty,
               let base = parseShareUrlInternal(percentDecodeUrlIfNeeded(innerShare), depth: depth + 1)
            {
                let effPasscode = outerPasscode.isEmpty ? base.passcode : outerPasscode
                let effPdir = isValidIdentifier(outerPdir) ? outerPdir : base.initialPdirFid
                let effFid = isValidIdentifier(outerFid) ? outerFid : base.fid
                let effStoken = outerStoken.isEmpty ? base.stoken : outerStoken
                let effFidToken = outerFidToken.isEmpty ? base.shareFidToken : outerFidToken
                let effName = outerName.isEmpty ? base.fileName : outerName
                var canonical = "https://pan.quark.cn/s/\(base.pwdId)"
                if !effPasscode.isEmpty { canonical += "?pwd=\(effPasscode)" }
                return ParsedQuarkShare(
                    pwdId: base.pwdId,
                    passcode: effPasscode,
                    initialPdirFid: effPdir,
                    fid: effFid,
                    normalizedShareUrl: canonical,
                    stoken: effStoken,
                    shareFidToken: effFidToken,
                    fileName: effName
                )
            }

            var pwdId = qVal(["pwd_id", "share_id", "id"])
            if pwdId.isEmpty && scheme == "mmquark" {
                let pathParts = comps.path.split(separator: "/").map(String.init)
                if let idx = pathParts.firstIndex(where: { ["s", "share"].contains($0.lowercased()) }),
                   idx + 1 < pathParts.count
                {
                    pwdId = pathParts[idx + 1]
                } else if let last = pathParts.last, !last.isEmpty {
                    pwdId = last
                } else if let host = comps.host,
                          !["quark", "share", "play", "file"].contains(host.lowercased())
                {
                    pwdId = host
                }
            }
            guard isValidIdentifier(pwdId) else { return nil }
            var canonical = "https://pan.quark.cn/s/\(pwdId)"
            if !outerPasscode.isEmpty { canonical += "?pwd=\(outerPasscode)" }
            return ParsedQuarkShare(
                pwdId: pwdId,
                passcode: outerPasscode,
                initialPdirFid: isValidIdentifier(outerPdir) ? outerPdir : "0",
                fid: isValidIdentifier(outerFid) ? outerFid : "",
                normalizedShareUrl: canonical,
                stoken: outerStoken,
                shareFidToken: outerFidToken,
                fileName: outerName
            )
        }

        // 3. Standard HTTP(S) Quark share URL
        let cleaned = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(trimmed)) ?? trimmed
        let quarkHosts: Set<String> = ["pan.quark.cn", "drive.quark.cn", "pan.quark.com", "quark.cn"]
        guard let comps = URLComponents(string: cleaned),
              let host = comps.host?.lowercased(),
              quarkHosts.contains(host)
        else {
            return nil
        }

        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == "s", isValidIdentifier(parts[1]) else {
            return nil
        }
        let pwdId = parts[1]

        let q = comps.queryItems ?? []
        var initialRoot = "0"
        if parts.count >= 4, parts[2].lowercased() == "folder", isValidIdentifier(parts[3]) {
            initialRoot = parts[3]
        } else if let qPdir = q.first(where: { ["pdir_fid", "parent", "folder_id"].contains($0.name.lowercased()) })?.value,
                  isValidIdentifier(qPdir)
        {
            initialRoot = qPdir
        } else if let fragment = comps.fragment, !fragment.isEmpty {
            if let re = try? NSRegularExpression(
                pattern: #"/list/share/([A-Za-z0-9_-]{1,128}?)(?:-[^/?&#]*)?(?:[/?&#]|$)"#,
                options: [.caseInsensitive]
            ),
               let m = re.firstMatch(in: fragment, range: NSRange(fragment.startIndex..., in: fragment)),
               let r = Range(m.range(at: 1), in: fragment)
            {
                let candidate = String(fragment[r])
                if isValidIdentifier(candidate) {
                    initialRoot = candidate
                }
            }
        }

        var passcode = ""
        for key in quarkPasscodeQueryKeys {
            if let v = q.first(where: { $0.name.lowercased() == key })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !v.isEmpty
            {
                passcode = v
                break
            }
        }
        if passcode.isEmpty {
            passcode = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: trimmed)
                ?? ""
        }
        let finalNormalized = passcode.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(passcode)")
        let queryFid = q.first(where: { ["fid", "file_id"].contains($0.name.lowercased()) })?.value ?? ""
        let queryStoken = q.first(where: { $0.name.lowercased() == "stoken" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let queryFidToken = q.first(where: { ["fid_token", "share_fid_token"].contains($0.name.lowercased()) })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let queryName = q.first(where: { ["name", "file_name", "filename"].contains($0.name.lowercased()) })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return ParsedQuarkShare(
            pwdId: pwdId,
            passcode: passcode,
            initialPdirFid: initialRoot,
            fid: isValidIdentifier(queryFid) ? queryFid : "",
            normalizedShareUrl: finalNormalized,
            stoken: queryStoken,
            shareFidToken: queryFidToken,
            fileName: queryName
        )
    }

    public static func buildStablePlayUri(
        pwdId: String,
        fid: String,
        pdirFid: String,
        passcode: String,
        stoken: String = "",
        shareFidToken: String = "",
        fileName: String = ""
    ) -> String {
        var comps = URLComponents()
        comps.scheme = "mmwogg"
        comps.host = "quark"
        var pairs: [(String, String)] = [
            ("v", "1"),
            ("pwd_id", pwdId),
            ("fid", fid),
            ("pdir_fid", pdirFid),
        ]
        if !passcode.isEmpty {
            pairs.append(("passcode", passcode))
        }
        if !stoken.isEmpty {
            pairs.append(("stoken", stoken))
        }
        if !shareFidToken.isEmpty {
            pairs.append(("fid_token", shareFidToken))
        }
        if !fileName.isEmpty {
            pairs.append(("name", fileName))
        }
        pairs.sort { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1 < rhs.1
        }
        comps.percentEncodedQuery = Self.buildRfc3986EncodedQuery(pairs)
        return comps.string ?? "mmwogg://quark?fid=\(Self.rfc3986EncodeQueryComponent(fid))&pdir_fid=\(Self.rfc3986EncodeQueryComponent(pdirFid))&pwd_id=\(Self.rfc3986EncodeQueryComponent(pwdId))&v=1"
    }

    // MARK: - 1. Public / Dual-Mode Share Listing

    private final class OptionalCookieBox: @unchecked Sendable {
        var value: String?
        var preferH5Fallback: Bool = false
        init(_ value: String?) { self.value = value }
    }

    public func listShare(
        shareUrl: String,
        maxDepth: Int = 12,
        cookieProvider: ((String) -> String?)? = nil,
        anonymousFirst: Bool = false
    ) async throws -> CloudShareListResult {
        guard let parsed = Self.parseShareUrl(shareUrl) else {
            throw MarcoError.invalidFormat("夸克分享地址格式无效")
        }
        let initialCookie: String? = {
            guard let raw = cookieProvider?("quark") else { return nil }
            let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: raw)
            return clean.isEmpty ? nil : clean
        }()
        let shareCookieBox = OptionalCookieBox(initialCookie)

        let stoken = try await fetchShareToken(
            pwdId: parsed.pwdId,
            passcode: parsed.passcode,
            shareCookieBox: shareCookieBox,
            anonymousFirst: anonymousFirst
        )

        var walkOut = try await walkShare(
            pwdId: parsed.pwdId,
            stoken: stoken,
            passcode: parsed.passcode,
            normalizedShareUrl: parsed.normalizedShareUrl,
            rootPdirFid: parsed.initialPdirFid,
            targetFid: nil,
            maxDepth: max(1, maxDepth),
            shareCookieBox: shareCookieBox,
            anonymousFirst: anonymousFirst
        )

        // If a sub-folder URL yielded zero videos, retry from share root "0"
        if walkOut.files.isEmpty && parsed.initialPdirFid != "0" {
            walkOut = try await walkShare(
                pwdId: parsed.pwdId,
                stoken: stoken,
                passcode: parsed.passcode,
                normalizedShareUrl: parsed.normalizedShareUrl,
                rootPdirFid: "0",
                targetFid: nil,
                maxDepth: max(1, maxDepth),
                shareCookieBox: shareCookieBox,
                anonymousFirst: anonymousFirst
            )
        }

        if walkOut.files.isEmpty && walkOut.archiveSeen {
            throw MarcoError.unsupported("原夸克分享内仅含压缩包（防和谐打包），暂无可直播视频")
        }
        if walkOut.files.isEmpty, let st = walkOut.shareStatus, st != 1 {
            throw MarcoError.networkFailure("原夸克分享链接已取消或已失效")
        }
        if walkOut.files.isEmpty && walkOut.incomplete {
            throw MarcoError.networkFailure("夸克分享目录尚未返回完整文件，请稍后重试")
        }

        var warnings: [String] = []
        if walkOut.incomplete {
            warnings.append(Self.incompleteListingWarning)
        }
        let result = CloudShareListResult(
            provider: "quark",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: walkOut.shareTitle,
            files: walkOut.files,
            subtitles: walkOut.subtitles,
            warnings: warnings
        )
        if !walkOut.subtitles.isEmpty {
            let processed = CloudShareClient.postProcessListResult(result)
            for item in processed.files where !item.subtitleUrls.isEmpty && !item.shareFidToken.isEmpty {
                storeShareFileToken(
                    pwdId: parsed.pwdId,
                    fid: item.fid,
                    stoken: stoken,
                    shareFidToken: item.shareFidToken,
                    pdirFid: item.parentDirId,
                    fileName: item.fileName,
                    subtitleUrls: item.subtitleUrls
                )
            }
        }
        return result
    }

    // MARK: - 2. Session Validation & Cookie Rotation

    private static let authExpiredCodes: Set<Int> = [31001, 31002, 40100, 40101, 41001]
    private static let quarkSessionExpiredMessage = "夸克网盘授权已过期，请重新扫码或授权登录"

    private static func isQuarkAuthExpiredPayload(code: Int?, status: Int?, message: String) -> Bool {
        if status == 401 { return true }
        if let code = code, authExpiredCodes.contains(code) { return true }
        let lower = message.lowercased()
        return lower.contains("未登录")
            || lower.contains("登录已失效")
            || lower.contains("登录失效")
            || lower.contains("授权已过期")
            || lower.contains("授权已失效")
            || lower.contains("请登录")
            || lower.contains("请重新登录")
            || lower.contains("unauthorized")
            || lower.contains("token expired")
            || lower.contains("session expired")
            || lower.contains("not login")
    }

    private static func isQuotaFullError(_ error: Error) -> Bool {
        let lower = error.localizedDescription.lowercased()
        return lower.contains("空间不足")
            || lower.contains("容量不足")
            || lower.contains("quota")
            || lower.contains("capacity")
            || lower.contains("31003")
            || lower.contains("41016")
    }

    private static func isFatalAuthOrCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let marcoErr = error as? MarcoError {
            switch marcoErr {
            case .cancelled, .netdiskAuthRequired, .netdiskSessionExpired:
                return true
            default:
                return false
            }
        }
        return false
    }

    public func validateSession(cookie: String) async throws -> (cookie: String, memberType: String) {
        let cleanCookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: cookie)
        guard !cleanCookie.isEmpty else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "quark",
                message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
            )
        }
        let acctKey = Self.accountIdentityKey(for: cleanCookie)
        let now = Date()
        cacheLock.lock()
        if let cached = validatedSessionCache[acctKey], now < cached.expiresAt {
            cacheLock.unlock()
            return (cached.cookie, cached.memberType)
        }
        cacheLock.unlock()

        let urlStr = "\(apiBaseUrl)/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home&fetch_identity=true"
        guard let url = URL(string: urlStr) else {
            throw MarcoError.invalidFormat("夸克会员验证地址无效")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue(Self.referer, forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(cleanCookie, forHTTPHeaderField: "Cookie")

        let (data, http, _) = try await httpClient.send(req, followRedirects: false)
        if http.statusCode == 401 {
            invalidateSessionCache(for: cleanCookie)
            throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
        }
        guard http.statusCode == 200 else {
            throw MarcoError.networkFailure("夸克账号验证失败（HTTP \(http.statusCode)）")
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            invalidateSessionCache(for: cleanCookie)
            throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
        }
        let rootStatus = Self.optInt(root["status"])
        let rootCode = Self.optInt(root["code"])
        let rootMsg = Self.str(root["message"]).isEmpty ? Self.str(root["msg"]) : Self.str(root["message"])
        if Self.isQuarkAuthExpiredPayload(code: rootCode, status: rootStatus, message: rootMsg) {
            invalidateSessionCache(for: cleanCookie)
            throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
        }
        guard rootStatus == 200,
              rootCode == 0,
              let dataObj = root["data"] as? [String: Any],
              (dataObj["member_type"] is String || dataObj["total_capacity"] is NSNumber)
        else {
            invalidateSessionCache(for: cleanCookie)
            throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
        }
        let rotatedCookie = Self.refreshCookieHeader(cleanCookie, from: http)
        let memberType = Self.str(dataObj["member_type"])
        cacheLock.lock()
        validatedSessionCache[acctKey] = CachedValidatedSession(
            cookie: rotatedCookie,
            memberType: memberType,
            expiresAt: Date().addingTimeInterval(Self.cacheTtlSeconds)
        )
        cacheLock.unlock()
        return (rotatedCookie, memberType)
    }

    public static func refreshCookieHeader(_ current: String, from response: HTTPURLResponse) -> String {
        var pairs = NetdiskSessionValidator.parseCookiePairs(current)
        let originalPus = pairs["__pus"]
        let updated = extractSetCookies(from: response)
        guard !updated.isEmpty else { return current }
        for (name, value) in updated {
            // Never allow a response to replace the account identity cookie `__pus` with another account
            if name == "__pus", let orig = originalPus, !orig.isEmpty, orig != value {
                continue
            }
            if !value.isEmpty {
                pairs[name] = value
            }
        }
        let orderedKeys = ["__pus", "__puus"] + pairs.keys.filter { $0 != "__pus" && $0 != "__puus" }.sorted()
        return orderedKeys.compactMap { k in
            guard let v = pairs[k], !v.isEmpty else { return nil }
            return "\(k)=\(v)"
        }.joined(separator: "; ")
    }

    // MARK: - 3. Authenticated Playback Resolution

    private final class CookieBox {
        var value: String
        init(_ value: String) { self.value = value }
    }

    private final class WalkState {
        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var shareTitle = ""
        var shareStatus: Int?
        var incomplete = false
        var archiveSeen = false
        var visitedDirs = Set<String>()
        var seenFileIds = Set<String>()
        var requestCount = 0
    }

    /// Lists ONLY files strictly inside `0000temp` ordered by `updated_at:asc`,
    /// deletes ONLY the oldest batch inside `0000temp` (never touching root or other user folders),
    /// and returns the number of deleted files.
    public func cleanOldestTempFiles(
        tempDirFid: String,
        cookie: String,
        onCookieRotated: ((String) -> Void)? = nil
    ) async throws -> Int {
        let initialCookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: cookie)
        guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: initialCookie) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "quark",
                message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
            )
        }
        let cookieBox = CookieBox(initialCookie)
        return try await cleanOldestTempFilesInternal(
            tempDirFid: tempDirFid,
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
    }

    private func cleanOldestTempFilesInternal(
        tempDirFid: String,
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> Int {
        guard Self.isValidIdentifier(tempDirFid), tempDirFid != "0" else {
            return 0
        }
        let listing = try await authedRequest(
            path: "/1/clouddrive/file/sort",
            query: [
                "pdir_fid": tempDirFid,
                "_page": "1",
                "_size": "50",
                "_sort": "updated_at:asc",
            ],
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
        guard let dataObj = listing["data"] as? [String: Any],
              let rows = dataObj["list"] as? [[String: Any]]
        else {
            return 0
        }

        var candidates: [(fid: String, updatedAt: Int64, order: Int)] = []
        var seenFids = Set<String>()
        for (idx, row) in rows.enumerated() {
            let fid = Self.str(row["fid"])
            guard Self.isValidIdentifier(fid), fid != tempDirFid, fid != "0" else { continue }
            let rowParent = Self.str(row["pdir_fid"])
            if !rowParent.isEmpty && rowParent != tempDirFid {
                continue
            }
            guard seenFids.insert(fid).inserted else { continue }
            let updatedAt = Self.int64Val(row["updated_at"] ?? row["l_updated_at"] ?? row["created_at"])
            candidates.append((fid: fid, updatedAt: updatedAt, order: idx))
        }
        guard !candidates.isEmpty else { return 0 }

        let hasTimestamp = candidates.contains { $0.updatedAt > 0 }
        if hasTimestamp {
            candidates.sort { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt < rhs.updatedAt
                }
                return lhs.order < rhs.order
            }
        }

        let deleteCount = candidates.count == 1 ? 1 : max(1, min(candidates.count, candidates.count / 2))
        let toDelete = Array(candidates.prefix(deleteCount).map(\.fid))
        guard !toDelete.isEmpty else { return 0 }

        _ = try await authedRequest(
            path: "/1/clouddrive/file/delete",
            body: [
                "action_type": 2,
                "filelist": toDelete,
                "exclude_fids": [] as [String],
            ],
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
        return toDelete.count
    }

    private static func parseTranscodeVariants(
        from payload: [String: Any]
    ) -> [(rank: Int, tier: String, badge: String, url: URL)] {
        guard let dataObj = payload["data"] as? [String: Any],
              let list = dataObj["video_list"] as? [[String: Any]]
        else {
            return []
        }
        let rankMap: [String: Int] = ["4k": 6, "2k": 5, "super": 4, "high": 3, "low": 2, "normal": 1]
        let badgeMap: [String: String] = ["4k": "4K HDR", "2k": "2K", "super": "1080P", "high": "720P", "low": "标清", "normal": "流畅"]
        var variants: [(rank: Int, tier: String, badge: String, url: URL)] = []
        for choice in list {
            if (choice["available"] as? Bool) == false { continue }
            guard let vInfo = choice["video_info"] as? [String: Any] else { continue }
            if (vInfo["available"] as? Bool) == false { continue }
            guard let url = Self.validMediaUrl(Self.str(vInfo["url"])) else { continue }
            let res = Self.str(choice["resolution"]).lowercased()
            let height = Self.intVal(vInfo["height"])
            let rank = rankMap[res] ?? (height / 360)
            let badge = badgeMap[res] ?? (height > 0 ? "\(height)P" : "转码")
            variants.append((rank, res, badge, url))
        }
        variants.sort { $0.rank > $1.rank }
        return variants
    }

    private final class CallerCookieTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var lastCookie: String
        private let callback: ((String) -> Void)?

        init(initialCookie: String, callback: ((String) -> Void)?) {
            self.lastCookie = initialCookie
            self.callback = callback
        }

        func notifyIfChanged(_ newCookie: String) {
            let trimmed = newCookie.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            lock.lock()
            let changed = (trimmed != lastCookie)
            if changed {
                lastCookie = trimmed
            }
            lock.unlock()
            if changed {
                callback?(trimmed)
            }
        }
    }

    public func resolvePlayback(
        shareUrl: String,
        fid: String,
        pdirFid: String = "0",
        passcode: String = "",
        cookie: String,
        preferredQuality: String = "auto",
        onCookieRotated: ((String) -> Void)? = nil
    ) async throws -> ResolvedPlayback {
        let initialCookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: cookie)
        guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: initialCookie) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "quark",
                message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
            )
        }

        let parsed = Self.parseShareUrl(shareUrl)
        let shareKey = parsed?.pwdId
            ?? parsed?.normalizedShareUrl
            ?? shareUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePasscode = passcode.isEmpty ? (parsed?.passcode ?? "") : passcode
        let effectiveFid = fid.isEmpty ? (parsed?.fid ?? "") : fid
        let effectivePdir = (pdirFid.isEmpty || pdirFid == "0") ? (parsed?.initialPdirFid ?? "0") : pdirFid
        let qualityKey = preferredQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let flightKey = "\(shareKey)|\(effectiveFid)|\(effectivePdir)|\(effectivePasscode)|\(qualityKey)|\(Self.cookieFingerprint(initialCookie))"

        let tracker = CallerCookieTracker(initialCookie: initialCookie, callback: onCookieRotated)

        resolveFlightLock.lock()
        if onCookieRotated != nil {
            inFlightCookieCallbacks[flightKey, default: []].append { rotated in
                tracker.notifyIfChanged(rotated)
            }
        }
        let sharedTask: Task<ResolvedPlayback, Error>
        if let existing = inFlightResolveTasks[flightKey] {
            sharedTask = existing
        } else {
            let flightToken = UUID()
            let created = Task<ResolvedPlayback, Error> {
                defer {
                    self.resolveFlightLock.lock()
                    if self.inFlightResolveTokens[flightKey] == flightToken {
                        self.inFlightResolveTasks.removeValue(forKey: flightKey)
                        self.inFlightResolveTokens.removeValue(forKey: flightKey)
                        self.inFlightCookieCallbacks.removeValue(forKey: flightKey)
                    }
                    self.resolveFlightLock.unlock()
                }
                return try await self.resolvePlaybackUncoalesced(
                    shareUrl: shareUrl,
                    fid: fid,
                    pdirFid: pdirFid,
                    passcode: passcode,
                    initialCookie: initialCookie,
                    preferredQuality: preferredQuality,
                    onCookieRotated: { [weak self] rotated in
                        guard let self = self else { return }
                        self.resolveFlightLock.lock()
                        let callbacks = self.inFlightCookieCallbacks[flightKey] ?? []
                        self.resolveFlightLock.unlock()
                        for cb in callbacks {
                            cb(rotated)
                        }
                    }
                )
            }
            inFlightResolveTasks[flightKey] = created
            inFlightResolveTokens[flightKey] = flightToken
            sharedTask = created
        }
        resolveFlightLock.unlock()

        let result = try await sharedTask.value
        if let finalCookie = result.headers["Cookie"], !finalCookie.isEmpty {
            tracker.notifyIfChanged(finalCookie)
        }
        return result
    }

    /// Resolves a Quark companion subtitle file inside a share into a direct downloadable `ExternalSubtitleTrack`
    /// reusing cached session, `0000temp`, and `stoken`/`share_fid_token` whenever available.
    public func resolveSubtitleDownload(
        shareUrl: String,
        fid: String,
        pdirFid: String = "0",
        passcode: String = "",
        stokenHint: String = "",
        shareFidTokenHint: String = "",
        fileNameHint: String = "",
        cookie: String,
        onCookieRotated: ((String) -> Void)? = nil
    ) async throws -> ExternalSubtitleTrack? {
        let initialCookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: cookie)
        guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: initialCookie) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "quark",
                message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
            )
        }
        guard let parsed = Self.parseShareUrl(shareUrl) else {
            return nil
        }

        let validated = try await validateSession(cookie: initialCookie)
        let cookieBox = CookieBox(validated.cookie)
        if cookieBox.value != initialCookie {
            onCookieRotated?(cookieBox.value)
        }

        let effectivePasscode = passcode.isEmpty ? parsed.passcode : passcode
        var effectiveFid = fid.isEmpty ? parsed.fid : fid
        var effectivePdir = (pdirFid.isEmpty || pdirFid == "0") ? parsed.initialPdirFid : pdirFid
        let cached = effectiveFid.isEmpty ? nil : getCachedShareFileToken(pwdId: parsed.pwdId, fid: effectiveFid)
        var effectiveStoken = !stokenHint.isEmpty ? stokenHint : (!parsed.stoken.isEmpty ? parsed.stoken : (cached?.stoken ?? ""))
        var effectiveShareFidToken = !shareFidTokenHint.isEmpty ? shareFidTokenHint : (!parsed.shareFidToken.isEmpty ? parsed.shareFidToken : (cached?.shareFidToken ?? ""))
        var effectiveFileName = !fileNameHint.isEmpty ? fileNameHint : (!parsed.fileName.isEmpty ? parsed.fileName : (cached?.fileName ?? ""))
        if (effectivePdir.isEmpty || effectivePdir == "0"), let cp = cached?.pdirFid, !cp.isEmpty {
            effectivePdir = cp
        }

        func fetchSubtitleEntryFromShare() async throws -> (stoken: String, entry: CloudShareFileEntry)? {
            let shareCookieBox = OptionalCookieBox(cookieBox.value)
            let freshStoken = try await fetchShareToken(
                pwdId: parsed.pwdId,
                passcode: effectivePasscode,
                shareCookieBox: shareCookieBox,
                anonymousFirst: true
            )
            var walk = try await walkShare(
                pwdId: parsed.pwdId,
                stoken: freshStoken,
                passcode: effectivePasscode,
                normalizedShareUrl: parsed.normalizedShareUrl,
                rootPdirFid: effectivePdir,
                targetFid: nil,
                maxDepth: 12,
                shareCookieBox: shareCookieBox,
                anonymousFirst: true
            )
            if walk.subtitles.isEmpty && effectivePdir != "0" {
                walk = try await walkShare(
                    pwdId: parsed.pwdId,
                    stoken: freshStoken,
                    passcode: effectivePasscode,
                    normalizedShareUrl: parsed.normalizedShareUrl,
                    rootPdirFid: "0",
                    targetFid: nil,
                    maxDepth: 12,
                    shareCookieBox: shareCookieBox,
                    anonymousFirst: true
                )
            }
            let matched: CloudShareFileEntry?
            if !effectiveFid.isEmpty {
                matched = walk.subtitles.first(where: { $0.fid == effectiveFid })
            } else if !effectiveFileName.isEmpty {
                let lowerHint = effectiveFileName.lowercased()
                matched = walk.subtitles.first(where: { $0.fileName.lowercased() == lowerHint })
                    ?? walk.subtitles.first(where: { $0.fileName.lowercased().contains(lowerHint) })
                    ?? walk.subtitles.first
            } else {
                matched = walk.subtitles.first
            }
            guard let sub = matched, !sub.shareFidToken.isEmpty else { return nil }
            return (freshStoken, sub)
        }

        var usedFastPath = false
        if !effectiveFid.isEmpty && !effectiveStoken.isEmpty && !effectiveShareFidToken.isEmpty {
            usedFastPath = true
        } else {
            guard let fetched = try await fetchSubtitleEntryFromShare() else { return nil }
            effectiveStoken = fetched.stoken
            effectiveFid = fetched.entry.fid
            effectiveShareFidToken = fetched.entry.shareFidToken
            effectivePdir = fetched.entry.parentDirId
            if effectiveFileName.isEmpty { effectiveFileName = fetched.entry.fileName }
        }

        var (tempDirFid, tempDirFromCache) = try await ensureTempDirectoryWithCacheFlag(
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )

        var ownedFid: String?
        do {
            let outcome = try await saveWithQuotaRecovery(
                shareFid: effectiveFid,
                shareFidToken: effectiveShareFidToken,
                toPdirFid: tempDirFid,
                pwdId: parsed.pwdId,
                stoken: effectiveStoken,
                pdirFid: effectivePdir,
                cookieBox: cookieBox,
                onCookieRotated: onCookieRotated
            )
            ownedFid = outcome.ownedFid
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            if usedFastPath {
                invalidateShareFileToken(pwdId: parsed.pwdId, fid: effectiveFid)
                if tempDirFromCache { invalidateTempDirCache(for: cookieBox.value) }
                guard let refreshed = try await fetchSubtitleEntryFromShare() else { return nil }
                effectiveStoken = refreshed.stoken
                effectiveFid = refreshed.entry.fid
                effectiveShareFidToken = refreshed.entry.shareFidToken
                effectivePdir = refreshed.entry.parentDirId
                if effectiveFileName.isEmpty { effectiveFileName = refreshed.entry.fileName }
                let ensured = try await ensureTempDirectoryWithCacheFlag(cookieBox: cookieBox, onCookieRotated: onCookieRotated)
                tempDirFid = ensured.fid
                tempDirFromCache = ensured.fromCache
                let outcome = try await saveWithQuotaRecovery(
                    shareFid: effectiveFid,
                    shareFidToken: effectiveShareFidToken,
                    toPdirFid: tempDirFid,
                    pwdId: parsed.pwdId,
                    stoken: effectiveStoken,
                    pdirFid: effectivePdir,
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                ownedFid = outcome.ownedFid
            } else if tempDirFromCache {
                invalidateTempDirCache(for: cookieBox.value)
                let ensured = try await ensureTempDirectoryWithCacheFlag(cookieBox: cookieBox, onCookieRotated: onCookieRotated)
                tempDirFid = ensured.fid
                let outcome = try await saveWithQuotaRecovery(
                    shareFid: effectiveFid,
                    shareFidToken: effectiveShareFidToken,
                    toPdirFid: tempDirFid,
                    pwdId: parsed.pwdId,
                    stoken: effectiveStoken,
                    pdirFid: effectivePdir,
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                ownedFid = outcome.ownedFid
            } else {
                throw error
            }
        }

        guard let savedFid = ownedFid, !savedFid.isEmpty else { return nil }
        let dlPayload = try await authedRequest(
            path: "/1/clouddrive/file/download",
            body: ["fids": [savedFid]],
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
        var downloadUrl: URL?
        if let files = dlPayload["data"] as? [[String: Any]] {
            for item in files {
                let itemFid = Self.str(item["fid"])
                if !itemFid.isEmpty && itemFid != savedFid { continue }
                if let candidate = Self.validMediaUrl(Self.str(item["download_url"])) {
                    downloadUrl = candidate
                    break
                }
            }
        }
        guard let finalUrl = downloadUrl else { return nil }

        let mediaHeaders: [String: String] = [
            "Cookie": cookieBox.value,
            "User-Agent": Self.electronUserAgent,
            "Referer": Self.referer,
            "Origin": Self.origin,
        ]
        return CloudShareClient.makeExternalSubtitleTrack(
            url: finalUrl,
            fileName: effectiveFileName,
            titleHint: fileNameHint.isEmpty ? nil : fileNameHint,
            headers: mediaHeaders
        )
    }

    private func saveWithQuotaRecovery(
        shareFid: String,
        shareFidToken: String,
        toPdirFid: String,
        pwdId: String,
        stoken: String,
        pdirFid: String,
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> (ownedFid: String?, quotaError: Error?) {
        do {
            let saved = try await saveSingleFileToTemp(
                shareFid: shareFid,
                shareFidToken: shareFidToken,
                toPdirFid: toPdirFid,
                pwdId: pwdId,
                stoken: stoken,
                pdirFid: pdirFid,
                cookieBox: cookieBox,
                onCookieRotated: onCookieRotated
            )
            return (saved, nil)
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            if Self.isQuotaFullError(error) {
                let deletedCount: Int
                do {
                    deletedCount = try await cleanOldestTempFilesInternal(
                        tempDirFid: toPdirFid,
                        cookieBox: cookieBox,
                        onCookieRotated: onCookieRotated
                    )
                } catch {
                    if Self.isFatalAuthOrCancellation(error) { throw error }
                    invalidateTempDirCache(for: cookieBox.value)
                    deletedCount = 0
                }
                if deletedCount > 0 {
                    do {
                        let retried = try await saveSingleFileToTemp(
                            shareFid: shareFid,
                            shareFidToken: shareFidToken,
                            toPdirFid: toPdirFid,
                            pwdId: pwdId,
                            stoken: stoken,
                            pdirFid: pdirFid,
                            cookieBox: cookieBox,
                            onCookieRotated: onCookieRotated
                        )
                        return (retried, nil)
                    } catch {
                        if Self.isFatalAuthOrCancellation(error) { throw error }
                        if Self.isQuotaFullError(error) {
                            return (nil, error)
                        }
                        throw error
                    }
                }
                return (nil, error)
            }
            throw error
        }
    }

    private func resolvePlaybackUncoalesced(
        shareUrl: String,
        fid: String,
        pdirFid: String,
        passcode: String,
        initialCookie: String,
        preferredQuality: String,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> ResolvedPlayback {
        // Step 1: Validate session & absorb rotated __puus (cached 10 min per __pus)
        let validated = try await validateSession(cookie: initialCookie)
        let cookieBox = CookieBox(validated.cookie)
        if cookieBox.value != initialCookie {
            onCookieRotated?(cookieBox.value)
        }

        // Step 2: Parse share descriptor; reuse stoken + share_fid_token from URI or 10-min cache when present
        guard let parsed = Self.parseShareUrl(shareUrl) else {
            throw MarcoError.invalidFormat("夸克分享播放标识无效")
        }
        let effectivePasscode = passcode.isEmpty ? parsed.passcode : passcode
        let effectiveFid = fid.isEmpty ? parsed.fid : fid
        let effectivePdir = (pdirFid.isEmpty || pdirFid == "0") ? parsed.initialPdirFid : pdirFid

        func fetchFreshShareSelection() async throws -> (stoken: String, selected: CloudShareFileEntry) {
            let shareCookieBox = OptionalCookieBox(cookieBox.value)
            let freshStoken = try await fetchShareToken(
                pwdId: parsed.pwdId,
                passcode: effectivePasscode,
                shareCookieBox: shareCookieBox,
                anonymousFirst: true
            )
            var walk = try await walkShare(
                pwdId: parsed.pwdId,
                stoken: freshStoken,
                passcode: effectivePasscode,
                normalizedShareUrl: parsed.normalizedShareUrl,
                rootPdirFid: effectivePdir,
                targetFid: effectiveFid.isEmpty ? nil : effectiveFid,
                maxDepth: 12,
                shareCookieBox: shareCookieBox,
                anonymousFirst: true
            )
            if walk.files.isEmpty && effectivePdir != "0" {
                walk = try await walkShare(
                    pwdId: parsed.pwdId,
                    stoken: freshStoken,
                    passcode: effectivePasscode,
                    normalizedShareUrl: parsed.normalizedShareUrl,
                    rootPdirFid: "0",
                    targetFid: effectiveFid.isEmpty ? nil : effectiveFid,
                    maxDepth: 12,
                    shareCookieBox: shareCookieBox,
                    anonymousFirst: true
                )
            }

            let syntheticListing = CloudShareListResult(
                provider: "quark",
                normalizedShareUrl: parsed.normalizedShareUrl,
                shareTitle: walk.shareTitle,
                files: walk.files,
                subtitles: walk.subtitles,
                warnings: []
            )
            guard let picked = CloudShareClient.selectPlaybackFile(
                from: syntheticListing,
                preferredFid: effectiveFid,
                rawUrl: shareUrl
            ) else {
                throw MarcoError.networkFailure("原夸克分享中已找不到此视频")
            }
            guard !picked.shareFidToken.isEmpty else {
                throw MarcoError.invalidFormat("夸克未返回此分享文件的有效凭据")
            }
            storeShareFileToken(
                pwdId: parsed.pwdId,
                fid: picked.fid,
                stoken: freshStoken,
                shareFidToken: picked.shareFidToken,
                pdirFid: picked.parentDirId,
                fileName: picked.fileName,
                subtitleUrls: picked.subtitleUrls
            )
            return (freshStoken, picked)
        }

        var stoken: String
        var selected: CloudShareFileEntry
        var usedFastPath = false
        if !effectiveFid.isEmpty {
            let cachedToken = getCachedShareFileToken(pwdId: parsed.pwdId, fid: effectiveFid)
            let hintedStoken = !parsed.stoken.isEmpty ? parsed.stoken : (cachedToken?.stoken ?? "")
            let hintedShareFidToken = !parsed.shareFidToken.isEmpty ? parsed.shareFidToken : (cachedToken?.shareFidToken ?? "")
            if !hintedStoken.isEmpty && !hintedShareFidToken.isEmpty {
                let hintedPdir = (effectivePdir != "0" && !effectivePdir.isEmpty) ? effectivePdir : (cachedToken?.pdirFid ?? "0")
                let hintedName = !parsed.fileName.isEmpty ? parsed.fileName : (cachedToken?.fileName ?? "")
                let hintedSubs = cachedToken?.subtitleUrls ?? []
                stoken = hintedStoken
                selected = CloudShareFileEntry(
                    provider: "quark",
                    fid: effectiveFid,
                    fileName: hintedName,
                    parentDirId: hintedPdir,
                    shareFidToken: hintedShareFidToken,
                    passcode: effectivePasscode,
                    shareUrl: parsed.normalizedShareUrl,
                    subtitleUrls: hintedSubs
                )
                usedFastPath = true
            } else {
                let fresh = try await fetchFreshShareSelection()
                stoken = fresh.stoken
                selected = fresh.selected
            }
        } else {
            let fresh = try await fetchFreshShareSelection()
            stoken = fresh.stoken
            selected = fresh.selected
        }

        // Step 3: Ensure `0000temp` folder (cached 10 min; NEVER touch user files outside `0000temp`)
        var (tempDirFid, tempDirFromCache) = try await ensureTempDirectoryWithCacheFlag(
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )

        // Step 4: Save single file to `0000temp`; auto-recover quota-full or expired fast-path stoken/tempDir ONCE
        var ownedFid: String?
        var saveError: Error?
        do {
            let outcome = try await saveWithQuotaRecovery(
                shareFid: selected.fid,
                shareFidToken: selected.shareFidToken,
                toPdirFid: tempDirFid,
                pwdId: parsed.pwdId,
                stoken: stoken,
                pdirFid: selected.parentDirId,
                cookieBox: cookieBox,
                onCookieRotated: onCookieRotated
            )
            ownedFid = outcome.ownedFid
            saveError = outcome.quotaError
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            if usedFastPath {
                invalidateShareFileToken(pwdId: parsed.pwdId, fid: effectiveFid)
                if tempDirFromCache {
                    invalidateTempDirCache(for: cookieBox.value)
                }
                let fresh = try await fetchFreshShareSelection()
                stoken = fresh.stoken
                selected = fresh.selected
                let ensured = try await ensureTempDirectoryWithCacheFlag(
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                tempDirFid = ensured.fid
                tempDirFromCache = ensured.fromCache
                let outcome = try await saveWithQuotaRecovery(
                    shareFid: selected.fid,
                    shareFidToken: selected.shareFidToken,
                    toPdirFid: tempDirFid,
                    pwdId: parsed.pwdId,
                    stoken: stoken,
                    pdirFid: selected.parentDirId,
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                ownedFid = outcome.ownedFid
                saveError = outcome.quotaError
            } else if tempDirFromCache {
                invalidateTempDirCache(for: cookieBox.value)
                let ensured = try await ensureTempDirectoryWithCacheFlag(
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                tempDirFid = ensured.fid
                let outcome = try await saveWithQuotaRecovery(
                    shareFid: selected.fid,
                    shareFidToken: selected.shareFidToken,
                    toPdirFid: tempDirFid,
                    pwdId: parsed.pwdId,
                    stoken: stoken,
                    pdirFid: selected.parentDirId,
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                ownedFid = outcome.ownedFid
                saveError = outcome.quotaError
            } else {
                throw error
            }
        }

        // Step 5: Fetch original download URL AND transcode variants (`available != false`)
        var originalUrl: URL?
        var transcodeVariants: [(rank: Int, tier: String, badge: String, url: URL)] = []
        var downloadError: Error?
        var transcodeError: Error?

        if let savedFid = ownedFid {
            do {
                let dlPayload = try await authedRequest(
                    path: "/1/clouddrive/file/download",
                    body: ["fids": [savedFid]],
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                if let files = dlPayload["data"] as? [[String: Any]] {
                    for item in files {
                        let itemFid = Self.str(item["fid"])
                        if !itemFid.isEmpty && itemFid != savedFid { continue }
                        if let candidate = Self.validMediaUrl(Self.str(item["download_url"])) {
                            originalUrl = candidate
                            break
                        }
                    }
                }
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                downloadError = error
            }

            do {
                let playPayload = try await authedRequest(
                    path: "/1/clouddrive/file/v2/play",
                    body: [
                        "fid": savedFid,
                        "resolutions": "normal,low,high,super,2k,4k",
                        "supports": "fmp4,m3u8",
                    ],
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                transcodeVariants = Self.parseTranscodeVariants(from: playPayload)
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                transcodeError = error
            }
        }

        // Share transcode fallback when quota-full prevented saving or owned download/play returned no stream
        if originalUrl == nil && transcodeVariants.isEmpty {
            do {
                let sharePlayPayload = try await authedRequest(
                    path: "/1/clouddrive/file/v2/play",
                    body: [
                        "fid": selected.fid,
                        "pwd_id": parsed.pwdId,
                        "stoken": stoken,
                        "share_fid_token": selected.shareFidToken,
                        "resolutions": "normal,low,high,super,2k,4k",
                        "supports": "fmp4,m3u8",
                    ],
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                transcodeVariants = Self.parseTranscodeVariants(from: sharePlayPayload)
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                if transcodeError == nil { transcodeError = error }
            }
        }

        let chosenUrl: URL
        let chosenBadge: String
        let usedTranscode: Bool
        let prefLower = preferredQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if prefLower == "1080p",
           let match1080 = transcodeVariants.first(where: { $0.tier == "super" })
               ?? transcodeVariants.first(where: { $0.tier == "high" })
               ?? transcodeVariants.first(where: { $0.tier == "2k" })
        {
            chosenUrl = match1080.url
            chosenBadge = match1080.badge
            usedTranscode = true
        } else if let orig = originalUrl {
            chosenUrl = orig
            let inferred = NetdiskShareResolver.inferResolutionBadge(from: selected.fileName, fallbackQuality: "4k_hdr")
            chosenBadge = inferred.isEmpty ? "原画" : inferred
            usedTranscode = false
        } else if let bestTranscode = transcodeVariants.first {
            chosenUrl = bestTranscode.url
            chosenBadge = bestTranscode.badge
            usedTranscode = true
        } else {
            throw saveError ?? downloadError ?? transcodeError ?? MarcoError.networkFailure("夸克未返回可用的原画或转码地址")
        }

        let chosenAbsLower = chosenUrl.absoluteString.lowercased()
        let isHlsUrl = chosenUrl.pathExtension.lowercased() == "m3u8"
            || chosenAbsLower.contains(".m3u8")
            || chosenAbsLower.contains("type=m3u8")
            || chosenAbsLower.contains("format=m3u8")
        let inferredContainer: String = {
            if isHlsUrl { return "m3u8" }
            if let ext = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
                contentTypeHint: nil,
                upstreamContentType: nil,
                contentDisposition: nil,
                url: chosenUrl,
                originalFileName: selected.fileName
            ).fileExtension {
                return ext
            }
            return (selected.fileName as NSString).pathExtension.lowercased()
        }()

        let mediaHeaders: [String: String] = [
            "Cookie": cookieBox.value,
            "User-Agent": Self.electronUserAgent,
            "Referer": Self.referer,
            "Origin": Self.origin,
        ]
        return ResolvedPlayback(
            originalUrl: chosenUrl.absoluteString,
            playableUrl: chosenUrl,
            headers: mediaHeaders,
            isProxied: false,
            kernelLabel: usedTranscode ? "夸克转码" : "夸克原画",
            resolutionBadge: chosenBadge,
            subtitleUrls: selected.subtitleUrls,
            containerHint: inferredContainer
        )
    }

    // MARK: - Internal API Operations

    private func fetchShareToken(
        pwdId: String,
        passcode: String,
        shareCookieBox: OptionalCookieBox? = nil,
        anonymousFirst: Bool = false
    ) async throws -> String {
        let payload = try await sharePublicRequest(
            path: "/1/clouddrive/share/sharepage/token",
            body: ["pwd_id": pwdId, "passcode": passcode],
            shareCookieBox: shareCookieBox,
            anonymousFirst: anonymousFirst
        )
        let dataObj = (payload["data"] as? [String: Any]) ?? [:]
        let stoken = Self.str(dataObj["stoken"])
        guard !stoken.isEmpty, stoken.count <= 16_384 else {
            throw MarcoError.networkFailure("夸克分享暂未返回访问令牌或需要提取码")
        }
        return stoken
    }

    private struct WalkOutcome {
        var files: [CloudShareFileEntry]
        var subtitles: [CloudShareFileEntry]
        var shareTitle: String
        var shareStatus: Int?
        var incomplete: Bool
        var archiveSeen: Bool
    }

    private func walkShare(
        pwdId: String,
        stoken: String,
        passcode: String,
        normalizedShareUrl: String,
        rootPdirFid: String,
        targetFid: String?,
        maxDepth: Int,
        shareCookieBox: OptionalCookieBox? = nil,
        anonymousFirst: Bool = false
    ) async throws -> WalkOutcome {
        let state = WalkState()
        _ = try await walkShareDirectory(
            pwdId: pwdId,
            stoken: stoken,
            passcode: passcode,
            normalizedShareUrl: normalizedShareUrl,
            rootPdirFid: rootPdirFid,
            parent: rootPdirFid,
            folderPath: "",
            depth: 0,
            targetFid: targetFid,
            maxDepth: maxDepth,
            state: state,
            shareCookieBox: shareCookieBox,
            anonymousFirst: anonymousFirst
        )
        return WalkOutcome(
            files: state.files,
            subtitles: state.subtitles,
            shareTitle: state.shareTitle,
            shareStatus: state.shareStatus,
            incomplete: state.incomplete,
            archiveSeen: state.archiveSeen
        )
    }

    private func walkShareDirectory(
        pwdId: String,
        stoken: String,
        passcode: String,
        normalizedShareUrl: String,
        rootPdirFid: String,
        parent: String,
        folderPath: String,
        depth: Int,
        targetFid: String?,
        maxDepth: Int,
        state: WalkState,
        shareCookieBox: OptionalCookieBox? = nil,
        anonymousFirst: Bool = false
    ) async throws -> Bool {
        try Task.checkCancellation()
        if state.visitedDirs.contains(parent) { return false }
        if depth > maxDepth || state.visitedDirs.count >= Self.maxDirectories {
            throw MarcoError.networkFailure("夸克分享目录过大，请打开较小的分享目录")
        }
        state.visitedDirs.insert(parent)

        var childDirs: [(fid: String, name: String)] = []
        var fetched = 0
        var previousPageCount = 0
        var advertisedTotal: Int?
        var pageFingerprints = Set<String>()

        var page = 1
        while true {
            try Task.checkCancellation()
            state.requestCount += 1
            if page > 100 || state.requestCount > Self.maxRequests {
                throw MarcoError.networkFailure("夸克分享目录超过读取限制，请打开较小的分享目录")
            }

            let payload = try await sharePublicRequest(
                path: "/1/clouddrive/share/sharepage/detail",
                query: [
                    "pwd_id": pwdId,
                    "stoken": stoken,
                    "pdir_fid": parent,
                    "force": "0",
                    "_page": "\(page)",
                    "_size": "\(Self.pageSize)",
                    "_fetch_banner": "0",
                    "_fetch_share": (parent == rootPdirFid && page == 1) ? "1" : "0",
                    "_fetch_total": "1",
                    "_sort": "file_type:asc,file_name:asc",
                ],
                shareCookieBox: shareCookieBox,
                anonymousFirst: anonymousFirst
            )
            guard let dataObj = payload["data"] as? [String: Any],
                  let rows = dataObj["list"] as? [[String: Any]]
            else {
                throw MarcoError.invalidFormat("夸克未返回有效分享目录")
            }

            if let shareMeta = dataObj["share"] as? [String: Any] {
                if state.shareTitle.isEmpty {
                    state.shareTitle = Self.str(shareMeta["title"])
                }
                if state.shareStatus == nil, let st = Self.optInt(shareMeta["status"]) {
                    state.shareStatus = st
                }
            }

            let metadata = payload["metadata"] as? [String: Any]
            if let total = Self.optInt(metadata?["_total"] ?? dataObj["total"]), total >= 0 {
                if let prev = advertisedTotal, prev != total {
                    state.incomplete = true
                }
                if advertisedTotal == nil || total > advertisedTotal! {
                    advertisedTotal = total
                }
            }

            if !rows.isEmpty {
                let fingerprint = rows.map { Self.str($0["fid"]) }.joined(separator: "|")
                if !pageFingerprints.insert(fingerprint).inserted {
                    throw MarcoError.networkFailure("夸克分享分页返回重复内容，请稍后重试")
                }
            }

            fetched += rows.count
            var foundTargetOnPage = false
            for row in rows {
                let fid = Self.str(row["fid"])
                let fileName = Self.str(row["file_name"])
                guard Self.isValidIdentifier(fid), !fileName.isEmpty else {
                    throw MarcoError.invalidFormat("夸克分享目录数据无效")
                }
                let isDir = ((row["dir"] as? Bool) == true) || (Self.optInt(row["file_type"]) == 0)
                let size = Self.int64Val(row["size"])
                let shareFidToken = Self.str(row["share_fid_token"])
                let sha1 = Self.str(row["sha1"])
                let ext = (fileName as NSString).pathExtension.lowercased()

                if isDir {
                    childDirs.append((fid, fileName))
                } else if Self.optInt(row["category"]) == 1
                    || Self.videoExtensions.contains(ext)
                    || (ext == "mp3" && size >= Self.mp3MinAudioBookBytes)
                {
                    if let target = targetFid, fid != target { continue }
                    if state.seenFileIds.insert(fid).inserted {
                        if state.files.count >= Self.maxFiles {
                            throw MarcoError.networkFailure("夸克分享视频超过读取限制，请打开较小的分享目录")
                        }
                        storeShareFileToken(
                            pwdId: pwdId,
                            fid: fid,
                            stoken: stoken,
                            shareFidToken: shareFidToken,
                            pdirFid: parent,
                            fileName: fileName
                        )
                        let playUri = Self.buildStablePlayUri(
                            pwdId: pwdId,
                            fid: fid,
                            pdirFid: parent,
                            passcode: passcode,
                            stoken: stoken,
                            shareFidToken: shareFidToken,
                            fileName: fileName
                        )
                        state.files.append(CloudShareFileEntry(
                            provider: "quark",
                            fid: fid,
                            fileName: fileName,
                            parentDirId: parent,
                            directoryPath: folderPath,
                            size: size,
                            shareFidToken: shareFidToken,
                            passcode: passcode,
                            shareUrl: normalizedShareUrl,
                            sha1: sha1,
                            playUrl: playUri
                        ))
                    }
                    if targetFid != nil {
                        foundTargetOnPage = true
                    }
                } else if Self.subtitleExtensions.contains(ext) {
                    if state.seenFileIds.insert("sub:\(fid)").inserted {
                        storeShareFileToken(
                            pwdId: pwdId,
                            fid: fid,
                            stoken: stoken,
                            shareFidToken: shareFidToken,
                            pdirFid: parent,
                            fileName: fileName
                        )
                        let subUri = Self.buildStablePlayUri(
                            pwdId: pwdId,
                            fid: fid,
                            pdirFid: parent,
                            passcode: passcode,
                            stoken: stoken,
                            shareFidToken: shareFidToken,
                            fileName: fileName
                        )
                        state.subtitles.append(CloudShareFileEntry(
                            provider: "quark",
                            fid: fid,
                            fileName: fileName,
                            parentDirId: parent,
                            directoryPath: folderPath,
                            size: size,
                            shareFidToken: shareFidToken,
                            passcode: passcode,
                            shareUrl: normalizedShareUrl,
                            sha1: sha1,
                            playUrl: subUri
                        ))
                    }
                } else if Self.archiveExtensions.contains(ext) {
                    state.archiveSeen = true
                }
            }
            if foundTargetOnPage {
                return true
            }

            if let total = advertisedTotal, fetched > total {
                state.incomplete = true
            }
            if rows.isEmpty {
                if let total = advertisedTotal, fetched < total, (fetched == 0 || previousPageCount >= 100) {
                    state.incomplete = true
                }
                break
            }
            previousPageCount = rows.count
            if rows.count < Self.pageSize && (advertisedTotal == nil || fetched >= advertisedTotal!) {
                break
            }
            page += 1
        }

        for child in childDirs {
            let nextPath = folderPath.isEmpty ? child.name : "\(folderPath)/\(child.name)"
            if try await walkShareDirectory(
                pwdId: pwdId,
                stoken: stoken,
                passcode: passcode,
                normalizedShareUrl: normalizedShareUrl,
                rootPdirFid: rootPdirFid,
                parent: child.fid,
                folderPath: nextPath,
                depth: depth + 1,
                targetFid: targetFid,
                maxDepth: maxDepth,
                state: state,
                shareCookieBox: shareCookieBox,
                anonymousFirst: anonymousFirst
            ) {
                return true
            }
        }
        return false
    }

    private func ensureTempDirectory(
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> String {
        let ensured = try await ensureTempDirectoryWithCacheFlag(
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
        return ensured.fid
    }

    private func ensureTempDirectoryWithCacheFlag(
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> (fid: String, fromCache: Bool) {
        let acctKey = Self.accountIdentityKey(for: cookieBox.value)
        let now = Date()
        cacheLock.lock()
        let cached = tempDirFidCache[acctKey]
        if let entry = cached, now < entry.expiresAt, Self.isValidIdentifier(entry.fid) {
            cacheLock.unlock()
            return (entry.fid, true)
        }
        if cached != nil {
            tempDirFidCache.removeValue(forKey: acctKey)
        }
        cacheLock.unlock()

        func cacheAndReturn(_ fid: String) -> (fid: String, fromCache: Bool) {
            let finalKey = Self.accountIdentityKey(for: cookieBox.value)
            let expiry = Date().addingTimeInterval(Self.cacheTtlSeconds)
            cacheLock.lock()
            tempDirFidCache[finalKey] = CachedTempDirFid(fid: fid, expiresAt: expiry)
            if finalKey != acctKey {
                tempDirFidCache[acctKey] = CachedTempDirFid(fid: fid, expiresAt: expiry)
            }
            cacheLock.unlock()
            return (fid, false)
        }

        for page in 1...100 {
            let rootList = try await authedRequest(
                path: "/1/clouddrive/file/sort",
                query: [
                    "pdir_fid": "0",
                    "_page": "\(page)",
                    "_size": "100",
                    "_fetch_total": "1",
                    "_fetch_sub_dirs": "0",
                    "_sort": "file_type:asc,updated_at:desc",
                ],
                cookieBox: cookieBox,
                onCookieRotated: onCookieRotated
            )
            guard let dataObj = rootList["data"] as? [String: Any],
                  let rows = dataObj["list"] as? [[String: Any]]
            else {
                throw MarcoError.invalidFormat("夸克未返回有效账户目录")
            }
            for row in rows {
                let isDir = ((row["dir"] as? Bool) == true) || (Self.optInt(row["file_type"]) == 0)
                if isDir && Self.str(row["file_name"]) == "0000temp" {
                    let fid = Self.str(row["fid"])
                    if Self.isValidIdentifier(fid) {
                        return cacheAndReturn(fid)
                    }
                }
            }
            if rows.count < 100 { break }
            if page == 100 {
                throw MarcoError.networkFailure("夸克根目录过大，无法确认转存目录")
            }
        }

        let created = try await authedRequest(
            path: "/1/clouddrive/file",
            body: [
                "pdir_fid": "0",
                "file_name": "0000temp",
                "dir_path": "",
                "dir_init_lock": false,
            ],
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )
        let dataObj = (created["data"] as? [String: Any]) ?? [:]
        let newFid = Self.str(dataObj["fid"])
        guard Self.isValidIdentifier(newFid) else {
            throw MarcoError.networkFailure("创建夸克临时转存目录 0000temp 失败")
        }
        return cacheAndReturn(newFid)
    }

    private func saveSingleFileToTemp(
        shareFid: String,
        shareFidToken: String,
        toPdirFid: String,
        pwdId: String,
        stoken: String,
        pdirFid: String,
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> String {
        let saved = try await authedRequest(
            path: "/1/clouddrive/share/sharepage/save",
            body: [
                "fid_list": [shareFid],
                "fid_token_list": [shareFidToken],
                "to_pdir_fid": toPdirFid,
                "pwd_id": pwdId,
                "stoken": stoken,
                "pdir_fid": pdirFid,
                "scene": "link",
            ],
            cookieBox: cookieBox,
            onCookieRotated: onCookieRotated
        )

        var owned = Self.extractSavedFid(saved["data"])
        let dataObj = (saved["data"] as? [String: Any]) ?? [:]
        let taskId = Self.str(dataObj["task_id"])

        if owned.isEmpty && !taskId.isEmpty {
            for retryIdx in 0..<10 {
                try Task.checkCancellation()
                let task = try await authedRequest(
                    path: "/1/clouddrive/task",
                    query: ["task_id": taskId, "retry_index": "\(retryIdx)"],
                    cookieBox: cookieBox,
                    onCookieRotated: onCookieRotated
                )
                owned = Self.extractSavedFid(task["data"])
                if !owned.isEmpty { break }
                let tData = (task["data"] as? [String: Any]) ?? [:]
                let status = Self.optInt(tData["status"])
                if status != 0 && status != 1 { break }
                if retryIdx < 9 {
                    try await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }

        guard !owned.isEmpty else {
            throw MarcoError.networkFailure("夸克分享转存尚未完成，请稍后到网盘查看")
        }
        return owned
    }

    private static func extractSavedFid(_ data: Any?) -> String {
        guard let dict = data as? [String: Any] else { return "" }
        if let saveAs = dict["save_as"] as? [String: Any],
           let fids = saveAs["save_as_top_fids"] as? [Any],
           let first = fids.first
        {
            let fidStr = str(first)
            if isValidIdentifier(fidStr) { return fidStr }
        }
        if let taskResp = dict["task_resp"] as? [String: Any] {
            return extractSavedFid(taskResp["data"])
        }
        return ""
    }

    private func sharePublicRequest(
        path: String,
        query: [String: String] = [:],
        body: [String: Any]? = nil,
        shareCookieBox: OptionalCookieBox? = nil,
        anonymousFirst: Bool = false
    ) async throws -> [String: Any] {
        let primaryUrl = try buildApiUrl(path: path, query: query)
        let h5FallbackUrl = buildH5FallbackUrl(path: path, query: query)
        let bodyData = try body.map { try JSONSerialization.data(withJSONObject: $0) }

        var useH5Fallback = (shareCookieBox?.preferH5Fallback == true) && (h5FallbackUrl != nil)
        var didFailoverOrTransientRetry = false
        var didStripStaleCookie = false
        var useCookieForAttempt = !anonymousFirst
        var didTryAuthedAfterAnon = false
        var attemptCount = 0
        let maxAttempts = 5

        while attemptCount < maxAttempts {
            attemptCount += 1
            try Task.checkCancellation()
            let targetUrl = (useH5Fallback ? h5FallbackUrl : nil) ?? primaryUrl
            let sentCookie: String? = {
                guard useCookieForAttempt,
                      let raw = shareCookieBox?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty
                else { return nil }
                return raw
            }()
            var req = URLRequest(url: targetUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = bodyData == nil ? "GET" : "POST"
            req.setValue(
                useH5Fallback ? Self.mobileH5UserAgent : Self.electronUserAgent,
                forHTTPHeaderField: "User-Agent"
            )
            if useH5Fallback || sentCookie != nil {
                req.setValue(Self.origin, forHTTPHeaderField: "Origin")
            }
            req.setValue(Self.referer, forHTTPHeaderField: "Referer")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bodyData = bodyData {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData
            }
            if let sentCookie = sentCookie {
                req.setValue(sentCookie, forHTTPHeaderField: "Cookie")
            }

            let data: Data
            let http: HTTPURLResponse
            do {
                let response = try await httpClient.send(req, followRedirects: false)
                data = response.0
                http = response.1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if !didFailoverOrTransientRetry {
                    didFailoverOrTransientRetry = true
                    if h5FallbackUrl != nil {
                        useH5Fallback = true
                        shareCookieBox?.preferH5Fallback = true
                    }
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                throw MarcoError.networkFailure("夸克接口临时限流或网络波动（\(error.localizedDescription)）")
            }

            guard data.count <= Self.maxResponseBytes else {
                throw MarcoError.networkFailure("夸克响应超过大小限制")
            }
            let decoded = data.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = decoded.flatMap { Self.optInt($0["code"]) }
            let status = decoded.flatMap { Self.optInt($0["status"]) }
            let msg: String = {
                guard let map = decoded else { return "" }
                let m = Self.str(map["message"])
                return m.isEmpty ? Self.str(map["msg"]) : m
            }()

            // Genuine dead-share vs genuine passcode classification (never mask dead links or wrong passcodes)
            if decoded != nil {
                if (code != nil && [41006, 41010, 41011, 41012].contains(code!))
                    || status == 404
                    || msg.contains("已失效") || msg.contains("已取消") || msg.contains("不存在") || msg.contains("已删除")
                {
                    throw MarcoError.networkFailure("原夸克分享链接已取消或已失效")
                }
                if (code != nil && [41008, 41009].contains(code!)) || msg.contains("提取码") {
                    throw MarcoError.invalidFormat("原夸克分享需要提取码或提取码错误")
                }
            }

            let isAuthChallenge = http.statusCode == 401
                || Self.isQuarkAuthExpiredPayload(code: code, status: status, message: msg)

            // Anonymous-first escalation: retry with caller's cookie ONLY when anonymous query explicitly demands auth
            if sentCookie == nil,
               isAuthChallenge,
               !didTryAuthedAfterAnon,
               let availableCookie = shareCookieBox?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !availableCookie.isEmpty
            {
                didTryAuthedAfterAnon = true
                useCookieForAttempt = true
                continue
            }

            // Dual-mode stale-cookie recovery: strip stale Cookie and silently retry anonymously once
            if sentCookie != nil,
               !didStripStaleCookie,
               isAuthChallenge
            {
                shareCookieBox?.value = nil
                useCookieForAttempt = false
                didStripStaleCookie = true
                continue
            }

            // HTTP 400 recovery: strip any stale Cookie AND failover to drive-h.quark.cn (`fr=h5` + mobileH5UserAgent)
            if http.statusCode == 400 {
                let canStripCookie = sentCookie != nil && !didStripStaleCookie
                let canFailoverH5 = !didFailoverOrTransientRetry
                if canStripCookie || canFailoverH5 {
                    if canStripCookie {
                        shareCookieBox?.value = nil
                        useCookieForAttempt = false
                        didStripStaleCookie = true
                    }
                    if canFailoverH5 {
                        didFailoverOrTransientRetry = true
                        if h5FallbackUrl != nil {
                            useH5Fallback = true
                            shareCookieBox?.preferH5Fallback = true
                        }
                    }
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                throw MarcoError.networkFailure("夸克接口临时限流或网络波动（HTTP 400）")
            }

            // Host failover (`drive-pc.quark.cn` -> `drive-h.quark.cn`, `pr=ucpro&fr=h5`) on 401(anon) / 403 / 429 / 5xx
            if http.statusCode == 401
                || http.statusCode == 403
                || http.statusCode == 429
                || (500...599).contains(http.statusCode)
            {
                if !didFailoverOrTransientRetry {
                    didFailoverOrTransientRetry = true
                    if h5FallbackUrl != nil {
                        useH5Fallback = true
                        shareCookieBox?.preferH5Fallback = true
                    }
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                throw MarcoError.networkFailure("夸克接口临时限流或网络波动（HTTP \(http.statusCode)）")
            }

            if http.statusCode == 404 {
                throw MarcoError.networkFailure("原夸克分享链接已取消或已失效")
            }
            guard (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("夸克接口临时限流或网络波动（HTTP \(http.statusCode)）")
            }
            guard let map = decoded else {
                throw MarcoError.invalidFormat("夸克接口返回格式无效")
            }
            guard code == 0 && (status == nil || status == 200) else {
                throw MarcoError.networkFailure("夸克接口临时限流或网络波动（code=\(code ?? status ?? -1)）")
            }
            return map
        }
        throw MarcoError.networkFailure("夸克接口临时限流或网络波动")
    }

    private func authedRequest(
        path: String,
        query: [String: String] = [:],
        body: [String: Any]? = nil,
        cookieBox: CookieBox,
        onCookieRotated: ((String) -> Void)?
    ) async throws -> [String: Any] {
        let primaryUrl = try buildApiUrl(path: path, query: query)
        let h5FallbackUrl = buildH5FallbackUrl(path: path, query: query)
        let bodyData = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let safeForTransportRetry = bodyData == nil
            || path == "/1/clouddrive/file/download"
            || path == "/1/clouddrive/file/v2/play"

        var useH5Fallback = false
        var didTransientRetry = false

        while true {
            try Task.checkCancellation()
            let targetUrl = (useH5Fallback ? h5FallbackUrl : nil) ?? primaryUrl
            var req = URLRequest(url: targetUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = bodyData == nil ? "GET" : "POST"
            req.setValue(cookieBox.value, forHTTPHeaderField: "Cookie")
            req.setValue(
                useH5Fallback ? Self.mobileH5UserAgent : Self.electronUserAgent,
                forHTTPHeaderField: "User-Agent"
            )
            req.setValue(Self.origin, forHTTPHeaderField: "Origin")
            req.setValue(Self.referer, forHTTPHeaderField: "Referer")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bodyData = bodyData {
                req.httpBody = bodyData
            }

            let data: Data
            let http: HTTPURLResponse
            do {
                let response = try await httpClient.send(req, followRedirects: false)
                data = response.0
                http = response.1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if safeForTransportRetry && !didTransientRetry {
                    didTransientRetry = true
                    if h5FallbackUrl != nil {
                        useH5Fallback = true
                    }
                    try await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                throw error
            }

            if (300...399).contains(http.statusCode) {
                invalidateSessionCache(for: cookieBox.value)
                throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
            }
            if http.statusCode == 401 {
                invalidateSessionCache(for: cookieBox.value)
                throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
            }

            guard data.count <= Self.maxResponseBytes else {
                throw MarcoError.networkFailure("夸克响应超过大小限制")
            }
            let parsedMap = data.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if let map = parsedMap {
                let status = Self.optInt(map["status"])
                let code = Self.optInt(map["code"])
                let rawMsg = Self.str(map["message"]).isEmpty ? Self.str(map["msg"]) : Self.str(map["message"])
                if Self.isQuarkAuthExpiredPayload(code: code, status: status, message: rawMsg) {
                    invalidateSessionCache(for: cookieBox.value)
                    throw MarcoError.netdiskSessionExpired(driveKey: "quark", message: Self.quarkSessionExpiredMessage)
                }
                let lowerMsg = rawMsg.lowercased()
                if code == 31003 || code == 41016
                    || lowerMsg.contains("capacity") || lowerMsg.contains("space") || lowerMsg.contains("quota")
                    || lowerMsg.contains("空间不足") || lowerMsg.contains("容量不足")
                {
                    throw MarcoError.networkFailure("夸克网盘剩余空间不足，请清理网盘空间（如 0000temp 目录）后重试")
                }
            }

            if (http.statusCode == 400
                || http.statusCode == 403
                || http.statusCode == 429
                || (500...599).contains(http.statusCode))
                && !didTransientRetry
            {
                didTransientRetry = true
                if h5FallbackUrl != nil {
                    useH5Fallback = true
                }
                try await Task.sleep(nanoseconds: 250_000_000)
                continue
            }

            guard (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("夸克暂时无法提供此文件（HTTP \(http.statusCode)）")
            }
            guard let map = parsedMap else {
                throw MarcoError.invalidFormat("夸克接口返回格式无效")
            }
            let status = Self.optInt(map["status"])
            let code = Self.optInt(map["code"])
            if code != 0 || (status != nil && status != 200) {
                throw MarcoError.networkFailure("夸克暂时无法提供此文件")
            }
            let rotated = Self.refreshCookieHeader(cookieBox.value, from: http)
            if rotated != cookieBox.value {
                cookieBox.value = rotated
                updateSessionCacheCookie(rotated)
                onCookieRotated?(rotated)
            }
            return map
        }
    }

    private func buildApiUrl(path: String, query: [String: String]) throws -> URL {
        guard var comps = URLComponents(string: "\(apiBaseUrl)\(path)") else {
            throw MarcoError.invalidFormat("无效的夸克接口路径")
        }
        var merged = query
        merged["pr"] = "ucpro"
        merged["fr"] = "pc"
        merged["uc_param_str"] = ""
        let sortedPairs = merged.keys.sorted().map { ($0, merged[$0] ?? "") }
        comps.percentEncodedQuery = Self.buildRfc3986EncodedQuery(sortedPairs)
        guard let url = comps.url else {
            throw MarcoError.invalidFormat("无法构造夸克接口地址")
        }
        return url
    }

    private func buildH5FallbackUrl(path: String, query: [String: String]) -> URL? {
        guard let baseComps = URLComponents(string: apiBaseUrl),
              baseComps.host?.lowercased() == "drive-pc.quark.cn"
        else {
            return nil
        }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = Self.h5FallbackHost
        comps.path = path
        var merged = query
        merged["pr"] = "ucpro"
        merged["fr"] = "h5"
        merged["uc_param_str"] = ""
        let sortedPairs = merged.keys.sorted().map { ($0, merged[$0] ?? "") }
        comps.percentEncodedQuery = Self.buildRfc3986EncodedQuery(sortedPairs)
        return comps.url
    }

    // MARK: - Helpers

    private static func isValidIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
                || scalar.value == 95 // _
                || scalar.value == 45 // -
        }
    }

    private static func validMediaUrl(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil
        else {
            return nil
        }
        let lowerPath = url.path.lowercased()
        let blocked = [".webp", ".png", ".jpg", ".jpeg", ".gif", ".svg", ".html", ".htm"]
        if blocked.contains(where: { lowerPath.hasSuffix($0) }) { return nil }
        return url
    }

    private static func extractSetCookies(from response: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        var stringHeaders: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            stringHeaders[String(describing: k)] = String(describing: v)
        }
        if let url = response.url {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: url) {
                if !cookie.name.isEmpty && !cookie.value.isEmpty {
                    out[cookie.name] = cookie.value
                }
            }
        }
        let attrNames: Set<String> = [
            "path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "version", "priority", "partitioned",
        ]
        for (k, v) in stringHeaders where k.lowercased() == "set-cookie" {
            for seg in v.components(separatedBy: CharacterSet(charactersIn: ";\n")) {
                let piece = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = piece.firstIndex(of: "=") else { continue }
                let rawName = String(piece[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanName: String
                if let comma = rawName.lastIndex(of: ",") {
                    cleanName = String(rawName[rawName.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                } else {
                    cleanName = rawName
                }
                let val = String(piece[piece.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanName.isEmpty && !val.isEmpty && !attrNames.contains(cleanName.lowercased()) {
                    if out[cleanName] == nil { out[cleanName] = val }
                }
            }
        }
        return out
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func optInt(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func intVal(_ any: Any?) -> Int {
        optInt(any) ?? 0
    }

    private static func int64Val(_ any: Any?) -> Int64 {
        if let i = any as? Int64 { return i }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return 0
    }
}
