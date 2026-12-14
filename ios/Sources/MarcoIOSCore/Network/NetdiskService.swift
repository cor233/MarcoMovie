// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

public struct NetdiskDriveInfo: Hashable, Identifiable, Sendable {
    public var id: String { key }
    public let key: String
    public let tvName: String
    public let providerName: String
    public let appHint: String
    public let linePrefix: String
    public let trustedDomains: [String]
    public let defaultOrigin: String

    public init(
        key: String,
        tvName: String,
        providerName: String,
        appHint: String,
        linePrefix: String,
        trustedDomains: [String],
        defaultOrigin: String
    ) {
        self.key = key
        self.tvName = tvName
        self.providerName = providerName
        self.appHint = appHint
        self.linePrefix = linePrefix
        self.trustedDomains = trustedDomains
        self.defaultOrigin = defaultOrigin
    }

    public static let allDrives: [NetdiskDriveInfo] = [
        NetdiskDriveInfo(
            key: "quark",
            tvName: "我的夸父",
            providerName: "夸克网盘",
            appHint: "请使用夸克 App 扫描二维码授权 4K 原画播放",
            linePrefix: "夸父4K",
            trustedDomains: ["quark.cn", "quark.com"],
            defaultOrigin: "https://pan.quark.cn"
        ),
        NetdiskDriveInfo(
            key: "uc",
            tvName: "我的优汐",
            providerName: "UC网盘",
            appHint: "请使用 UC 浏览器 App 扫描二维码登录网盘",
            linePrefix: "优汐4K",
            trustedDomains: ["uc.cn", "ucweb.com"],
            defaultOrigin: "https://drive.uc.cn"
        ),
        NetdiskDriveInfo(
            key: "ali",
            tvName: "我的阿狸",
            providerName: "阿里云盘",
            appHint: "请使用阿里云盘 App 扫描二维码授权",
            linePrefix: "阿狸4K",
            trustedDomains: ["alipan.com", "aliyundrive.com", "aliyundrive.net", "aliyunpds.com", "alicloudccp.com"],
            defaultOrigin: "https://www.alipan.com"
        ),
        NetdiskDriveInfo(
            key: "baidu",
            tvName: "我的嘟嘟",
            providerName: "百度网盘",
            appHint: "请使用百度网盘 App 扫描二维码登录",
            linePrefix: "嘟嘟4K",
            trustedDomains: ["baidu.com", "baidupcs.com"],
            defaultOrigin: "https://pan.baidu.com"
        ),
        NetdiskDriveInfo(
            key: "115",
            tvName: "我的 115",
            providerName: "115 网盘",
            appHint: "请使用 115 生活 App 扫描二维码或粘贴 UID/CID/SEID Cookie 授权",
            linePrefix: "115原画",
            trustedDomains: ["115.com", "115cdn.com", "115cdn.net", "anxia.com"],
            defaultOrigin: "https://115.com"
        ),
        NetdiskDriveInfo(
            key: "xunlei",
            tvName: "我的迅雷",
            providerName: "迅雷云盘",
            appHint: "请使用网页登录迅雷云盘或粘贴会话 Cookie / Token 授权",
            linePrefix: "迅雷4K",
            trustedDomains: ["xunlei.com", "sandai.net", "xunleicdn.com"],
            defaultOrigin: "https://pan.xunlei.com"
        ),
        NetdiskDriveInfo(
            key: "guangya",
            tvName: "我的光鸭",
            providerName: "光鸭云盘",
            appHint: "请使用网页登录光鸭云盘或粘贴会话 Cookie / Token 授权",
            linePrefix: "光鸭4K",
            trustedDomains: ["guangyapan.com"],
            defaultOrigin: "https://pan.guangyapan.com"
        ),
        NetdiskDriveInfo(
            key: "tianyi",
            tvName: "我的天翼",
            providerName: "天翼云盘",
            appHint: "请使用网页登录天翼云盘或粘贴 COOKIE_LOGIN_USER 会话 Cookie 授权",
            linePrefix: "天翼4K",
            trustedDomains: ["189.cn", "cloud.189.cn"],
            defaultOrigin: "https://cloud.189.cn"
        ),
        NetdiskDriveInfo(
            key: "yidong",
            tvName: "我的移动",
            providerName: "中国移动云盘",
            appHint: "请使用网页登录中国移动云盘或粘贴会话 Cookie / Authorization 授权",
            linePrefix: "移动4K",
            trustedDomains: ["139.com", "caiyun.139.com", "mcloud.139.com"],
            defaultOrigin: "https://caiyun.139.com"
        ),
        NetdiskDriveInfo(
            key: "pan123",
            tvName: "我的 123",
            providerName: "123 云盘",
            appHint: "请使用网页登录 123 云盘或粘贴会话 Cookie / Bearer Token 授权",
            linePrefix: "123原画",
            trustedDomains: ["123pan.com", "123pan.cn", "123684.com", "123865.com", "123912.com", "123592.com", "cjjd19.com"],
            defaultOrigin: "https://www.123pan.com"
        ),
        NetdiskDriveInfo(
            key: "pikpak",
            tvName: "我的 PikPak",
            providerName: "PikPak",
            appHint: "请使用网页登录 PikPak 或粘贴 Refresh Token / Bearer Token 授权",
            linePrefix: "PikPak4K",
            trustedDomains: ["mypikpak.com", "mypikpak.net", "pikpakdrive.com"],
            defaultOrigin: "https://mypikpak.com"
        ),
    ]

    public static func info(for driveKey: String) -> NetdiskDriveInfo? {
        let trimmed = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonical = NetdiskProvider.fromKey(trimmed)?.rawValue ?? trimmed
        return allDrives.first { $0.key == canonical }
    }
}

public struct NetdiskQrSession: Hashable, Sendable {
    public let driveKey: String
    public let token: String
    public let qrUrl: String
    public let ck: String
    public let timestampToken: String
    public let gid: String
    public let sign: String
    public let sessionCookies: [String: String]
    public let createdAt: Date

    public init(
        driveKey: String,
        token: String,
        qrUrl: String,
        ck: String = "",
        timestampToken: String = "",
        gid: String = "",
        sign: String = "",
        sessionCookies: [String: String] = [:],
        createdAt: Date = Date()
    ) {
        self.driveKey = driveKey
        self.token = token
        self.qrUrl = qrUrl
        self.ck = ck
        self.timestampToken = timestampToken
        self.gid = gid
        self.sign = sign
        self.sessionCookies = sessionCookies
        self.createdAt = createdAt
    }
}

public enum NetdiskPollState: String, Equatable, Sendable {
    case waiting
    case scanned
    case confirmed
    case expired
    case error
}

public struct NetdiskPollResult: Equatable, Sendable {
    public let state: NetdiskPollState
    public let message: String
    public let credential: String

    public init(state: NetdiskPollState, message: String, credential: String = "") {
        self.state = state
        self.message = message
        self.credential = credential
    }
}

/// Validates and normalizes Netdisk credentials across all 11 supported providers
/// (Quark, UC, AliyunDrive, Baidu, 115, Xunlei, Guangya, Tianyi, Yidong, 123Pan, and PikPak),
/// rejecting CRLF header injection, oversized payloads, and synthetic placeholder tokens.
public enum NetdiskSessionValidator {
    public static let maxCredentialBytes = 65_536

    private static let placeholderPrefixes = [
        "qr_auth_",
        "fallback_",
        "uc_4k_",
        "baidu_qr_auth_",
        "dudu_4k_",
        "ali_refresh_token_",
        "placeholder_",
        "mock_placeholder_",
        "your_",
        "dummy_",
        "fake_",
        "example_",
        "test_placeholder_",
        "todo_",
        "changeme",
    ]

    private static let exactPlaceholders: Set<String> = [
        "token", "cookie", "null", "undefined", "none", "empty", "test", "xxxx", "xxxxxx",
    ]

    internal static func containsForbiddenControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.value == 0x0D || scalar.value == 0x0A || scalar.value == 0x00 || scalar.value == 0x7F
        }
    }

    internal static func isPlaceholderValue(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return true }
        if exactPlaceholders.contains(lower) { return true }
        if placeholderPrefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        if lower.hasPrefix("{{") && lower.hasSuffix("}}") { return true }
        if lower.hasPrefix("http://127.0.0.1:9978/")
            || lower.hasPrefix("https://127.0.0.1:9978/")
            || lower.hasPrefix("http://localhost:9978/")
            || lower.hasPrefix("https://localhost:9978/")
            || lower.hasPrefix("clan://")
        {
            return true
        }
        return false
    }

    internal static func stripCookieHeaderPrefix(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("cookie:") {
            return String(trimmed.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    public static func isUsable(driveKey: String, credential rawCredential: String) -> Bool {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        let trimmed = rawCredential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= maxCredentialBytes,
              !containsForbiddenControl(trimmed),
              !isPlaceholderValue(trimmed)
        else {
            return false
        }

        switch key {
        case "quark":
            let cookieStr = extractCookieHeader(driveKey: key, credential: trimmed)
            guard !cookieStr.isEmpty, !containsForbiddenControl(cookieStr) else { return false }
            let pairs = parseCookiePairs(cookieStr)
            let pus = pairs["__pus"] ?? ""
            let puus = pairs["__puus"] ?? ""
            if pus.isEmpty && puus.isEmpty { return false }
            if (!pus.isEmpty && isPlaceholderValue(pus)) || (!puus.isEmpty && isPlaceholderValue(puus)) {
                return false
            }
            return true

        case "uc":
            let dual = NetdiskService.parseUcDualCredential(trimmed)
            return dual.hasPcCookie || dual.hasTvToken

        case "baidu":
            let cookieStr = extractCookieHeader(driveKey: key, credential: trimmed)
            guard !cookieStr.isEmpty, !containsForbiddenControl(cookieStr) else { return false }
            let pairs = parseCookiePairs(cookieStr)
            guard let bduss = pairs["BDUSS"], bduss.count >= 6 else { return false }
            if isPlaceholderValue(bduss) { return false }
            return true

        case "ali":
            guard let token = extractAliRefreshToken(from: trimmed) else { return false }
            return token.count >= 16

        case "115":
            let cookieStr = extractCookieHeader(driveKey: key, credential: trimmed)
            guard !cookieStr.isEmpty, !containsForbiddenControl(cookieStr) else { return false }
            let pairs = parseCookiePairs(cookieStr)
            let uid = pairs["UID"] ?? pairs["uid"] ?? ""
            let cid = pairs["CID"] ?? pairs["cid"] ?? ""
            let seid = pairs["SEID"] ?? pairs["seid"] ?? ""
            guard uid.count >= 4, cid.count >= 6, seid.count >= 8 else { return false }
            if isPlaceholderValue(uid) || isPlaceholderValue(cid) || isPlaceholderValue(seid) { return false }
            return true

        case "xunlei":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["sessionid", "userid", "xunlei_session", "credentials"],
                tokenPrefixes: ["xunlei_token=", "xl_token=", "xunlei_cookie="]
            )

        case "guangya":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["session", "sessionid", "token", "access_token", "gy_session", "uid"],
                tokenPrefixes: ["guangya_token=", "gy_token=", "guangya_cookie="]
            )

        case "tianyi":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["cookie_login_user", "session_key", "jsessionid", "sson", "cookie_login_update"],
                tokenPrefixes: ["tianyi_token=", "ty_token=", "189_token=", "tianyi_cookie=", "189_cookie="]
            )

        case "yidong":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["orches-c-token", "orches-c-account", "orches-i-account-encrypt", "authorization", "jsessionid"],
                tokenPrefixes: ["yidong_token=", "yd_token=", "139_token=", "yidong_cookie=", "139_cookie="],
                allowBasicAuth: true
            )

        case "pan123":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["authortoken", "ssotoken", "authorization", "uid", "token"],
                tokenPrefixes: ["pan123_token=", "123_token=", "pan123_cookie=", "123_cookie="]
            )

        case "pikpak":
            return validateFlexibleSessionCredential(
                trimmed,
                driveKey: key,
                preferredCookieKeys: ["refresh_token", "access_token", "authorization", "session", "token"],
                tokenPrefixes: ["pikpak_token=", "pikpak_cookie="]
            )

        default:
            return false
        }
    }

    private static func validateFlexibleSessionCredential(
        _ raw: String,
        driveKey: String,
        preferredCookieKeys: Set<String>,
        tokenPrefixes: [String],
        allowBasicAuth: Bool = false
    ) -> Bool {
        let extracted = extractCleanCredential(driveKey: driveKey, credential: raw)
        guard !extracted.isEmpty,
              extracted.utf8.count <= maxCredentialBytes,
              !containsForbiddenControl(extracted),
              !isPlaceholderValue(extracted)
        else {
            return false
        }

        // Check Bearer / Basic Authorization tokens
        let lowerExtracted = extracted.lowercased()
        if lowerExtracted.hasPrefix("bearer ") {
            let tok = String(extracted.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return isUsableOpaqueToken(tok, minLength: 16)
        }
        if allowBasicAuth && lowerExtracted.hasPrefix("basic ") {
            let tok = String(extracted.dropFirst("basic ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return isUsableOpaqueToken(tok, minLength: 12)
        }

        // Strip explicit `<drive>_token=` prefixes
        for prefix in tokenPrefixes {
            if lowerExtracted.hasPrefix(prefix) {
                let rest = String(extracted.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if isUsableOpaqueToken(rest, minLength: 16) {
                    return true
                }
                if hasUsableCookieHeader(rest, preferredKeys: preferredCookieKeys) {
                    return true
                }
                return false
            }
        }

        // Check browser Cookie string (`k1=v1; k2=v2`)
        if hasUsableCookieHeader(extracted, preferredKeys: preferredCookieKeys) {
            return true
        }

        // Check raw refresh / access / JWT token
        return isUsableOpaqueToken(extracted, minLength: 16)
    }

    internal static func looksLikeUrlOrFilePath(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("clan://")
            || lower.hasPrefix("file://")
            || lower.hasPrefix("./")
            || lower.hasPrefix("../")
            || lower.hasPrefix("/")
            || lower.contains("://")
        {
            return true
        }
        let noFrag = lower.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? lower
        let noQuery = noFrag.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? noFrag
        return noQuery.hasSuffix(".json")
            || noQuery.hasSuffix(".txt")
            || noQuery.hasSuffix(".js")
            || noQuery.hasSuffix(".py")
    }

    private static func hasUsableCookieHeader(_ cookieStr: String, preferredKeys: Set<String>) -> Bool {
        let cleaned = stripCookieHeaderPrefix(cookieStr)
        guard !cleaned.isEmpty, !containsForbiddenControl(cleaned), cleaned.contains("=") else { return false }
        let lowerCleaned = cleaned.lowercased()
        if lowerCleaned.hasPrefix("http://")
            || lowerCleaned.hasPrefix("https://")
            || lowerCleaned.hasPrefix("clan://")
            || lowerCleaned.hasPrefix("file://")
            || lowerCleaned.hasPrefix("./")
            || lowerCleaned.hasPrefix("../")
            || lowerCleaned.hasPrefix("/")
        {
            return false
        }
        let pairs = parseCookiePairs(cleaned)
        guard !pairs.isEmpty else { return false }
        for (k, v) in pairs {
            if k.contains("://") || k.contains("/") || k.contains("?") {
                continue
            }
            if isPlaceholderValue(v) || containsForbiddenControl(v) {
                continue
            }
            if preferredKeys.contains(k.lowercased()) && v.count >= 6 {
                return true
            }
        }
        if cleaned.count >= 12 {
            for (k, v) in pairs {
                if k.contains("://") || k.contains("/") || k.contains("?") {
                    continue
                }
                if k.count >= 2 && v.count >= 8 && !isPlaceholderValue(v) && !containsForbiddenControl(v) {
                    return true
                }
            }
        }
        return false
    }

    private static func isUsableOpaqueToken(_ token: String, minLength: Int) -> Bool {
        guard token.count >= minLength,
              token.count <= 16_384,
              !containsForbiddenControl(token),
              !isPlaceholderValue(token),
              !looksLikeUrlOrFilePath(token),
              !token.contains(" "),
              !token.contains("\t"),
              !token.contains(";"),
              !token.contains("\""),
              !token.contains("{"),
              !token.contains("}")
        else {
            return false
        }
        // Reject key=value cookie fragments mistakenly passed as raw tokens, while allowing Base64 `=` suffix padding
        let trimmedPadding = token.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        if trimmedPadding.contains("=") {
            return false
        }
        return !trimmedPadding.isEmpty
    }

    public static func normalizeCredential(driveKey: String, rawCredential: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        let trimmed = rawCredential.trimmingCharacters(in: .whitespacesAndNewlines)
        if key == "ali", let token = extractAliRefreshToken(from: trimmed) {
            return "ali_token=\(token)"
        }
        if trimmed.lowercased().hasPrefix("cookie:") {
            return stripCookieHeaderPrefix(trimmed)
        }
        if trimmed.lowercased().hasPrefix("bearer ") {
            let tok = String(trimmed.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tok.isEmpty { return "Bearer \(tok)" }
        }
        if trimmed.lowercased().hasPrefix("basic ") {
            let tok = String(trimmed.dropFirst("basic ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tok.isEmpty { return "Basic \(tok)" }
        }
        return trimmed
    }

    public static func validateCredential(driveKey: String, rawCredential: String) throws -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let provider = NetdiskProvider.fromKey(rawKey) else {
            throw MarcoError.invalidFormat("不支持的网盘类型：\(driveKey)")
        }
        let canonical = provider.rawValue
        guard isUsable(driveKey: canonical, credential: rawCredential) else {
            throw MarcoError.invalidFormat("网盘凭据格式无效或缺少核心会话字段")
        }
        return normalizeCredential(driveKey: canonical, rawCredential: rawCredential)
    }

    public static func extractCookieHeader(driveKey: String, credential: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        if key == "uc" {
            let dual = NetdiskService.parseUcDualCredential(credential)
            return dual.hasPcCookie ? dual.pcCookie : ""
        }
        let trimmed = stripCookieHeaderPrefix(credential)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let nestedCookie = (json["cookie"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !nestedCookie.isEmpty
        {
            return stripCookieHeaderPrefix(nestedCookie)
        }
        return trimmed
    }

    public static func extractCleanCredential(driveKey: String, credential: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        let trimmed = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if key == "ali" {
            return extractAliRefreshToken(from: trimmed) ?? ""
        }

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            let preferredFields = (key == "pikpak")
                ? ["refresh_token", "refreshToken", "token", "access_token", "accessToken", "authorization", "cookie"]
                : ["cookie", "token", "refresh_token", "refreshToken", "access_token", "accessToken", "authorization"]
            for field in preferredFields {
                if let val = (json[field] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !val.isEmpty
                {
                    return stripCookieHeaderPrefix(val)
                }
            }
        }

        let clean = stripCookieHeaderPrefix(trimmed)
        if key == "pikpak", clean.lowercased().hasPrefix("pikpak_token=") {
            return String(clean.dropFirst("pikpak_token=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return clean
    }

    public static func extractAliRefreshToken(from credential: String) -> String? {
        var token = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.hasPrefix("{"),
           let data = token.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            for field in ["refresh_token", "refreshToken", "token", "ali_token"] {
                if let nested = (json[field] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !nested.isEmpty,
                   !looksLikeUrlOrFilePath(nested)
                {
                    token = nested
                    break
                }
            }
        }
        if token.lowercased().hasPrefix("ali_token=") {
            token = String(token.dropFirst("ali_token=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard token.count >= 16,
              token.count <= 16_384,
              !looksLikeUrlOrFilePath(token),
              !token.contains("="),
              !token.contains(" "),
              !token.contains(";"),
              !token.contains("\""),
              !token.contains("{"),
              !token.contains("}"),
              !token.contains("\r"),
              !token.contains("\n")
        else { return nil }
        if isPlaceholderValue(token) { return nil }
        if isLegacyAliBizExtEnvelope(token) { return nil }
        return token
    }

    private static func isLegacyAliBizExtEnvelope(_ token: String) -> Bool {
        var b64 = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        guard let rawBytes = Data(base64Encoded: b64), !rawBytes.isEmpty else {
            return false
        }
        let decodedString = NetdiskService.decodeAliBizExtBytes(rawBytes)
        guard let jsonData = decodedString.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any]
        else {
            return false
        }
        return obj["pds_login_result"] != nil
    }

    public static func parseCookiePairs(_ header: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !value.isEmpty { out[name] = value }
        }
        return out
    }
}

private final class NetdiskTaskCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var taskId: Int = -1
    private var cancelled = false

    func attachAndResume(_ dataTask: URLSessionDataTask) {
        lock.lock()
        let shouldCancel = cancelled
        task = dataTask
        taskId = dataTask.taskIdentifier
        lock.unlock()
        if shouldCancel {
            dataTask.cancel()
        } else {
            dataTask.resume()
        }
    }

    func currentTaskIdentifier() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return taskId
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }

    func wasCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// Captures `Set-Cookie` headers across every HTTP 301/302/303/307/308 redirect hop while
/// following up to `maxRedirectHops` safe redirects and refusing unsafe `https -> http` downgrades.
public final class RedirectCookieCapturingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public static let defaultMaxRedirectHops = 8

    public let maxRedirectHops: Int
    private let lock = NSLock()
    private var accumulatedCookiesByTask: [Int: [String: String]] = [:]
    private var hopCountByTask: [Int: Int] = [:]

    public init(maxRedirectHops: Int = RedirectCookieCapturingDelegate.defaultMaxRedirectHops) {
        self.maxRedirectHops = max(0, maxRedirectHops)
        super.init()
    }

    public func takeAccumulatedCookies(for taskIdentifier: Int) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        hopCountByTask.removeValue(forKey: taskIdentifier)
        return accumulatedCookiesByTask.removeValue(forKey: taskIdentifier) ?? [:]
    }

    public func peekAccumulatedCookies(for taskIdentifier: Int) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return accumulatedCookiesByTask[taskIdentifier] ?? [:]
    }

    public func clearTaskState(for taskIdentifier: Int) {
        lock.lock()
        defer { lock.unlock() }
        accumulatedCookiesByTask.removeValue(forKey: taskIdentifier)
        hopCountByTask.removeValue(forKey: taskIdentifier)
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let taskId = task.taskIdentifier
        let sourceUrl = response.url ?? task.currentRequest?.url ?? task.originalRequest?.url
        let cookieFallbackUrl = sourceUrl ?? request.url
        let hopCookies: [String: String] = {
            guard let fallback = cookieFallbackUrl else { return [:] }
            return NetdiskService.extractSetCookies(from: response, for: fallback)
        }()

        // Capture Set-Cookie headers from EVERY 301/302/303/307/308 hop before evaluating policy.
        let (mergedAccumulated, currentHop): ([String: String], Int) = {
            lock.lock()
            defer { lock.unlock() }
            var bag = accumulatedCookiesByTask[taskId] ?? [:]
            for (k, v) in hopCookies where !k.isEmpty && !v.isEmpty && !k.hasPrefix("__marco_") {
                bag[k] = v
            }
            accumulatedCookiesByTask[taskId] = bag
            let nextHop = (hopCountByTask[taskId] ?? 0) + 1
            hopCountByTask[taskId] = nextHop
            return (bag, nextHop)
        }()

        let statusCode = response.statusCode
        let isRedirectStatus = statusCode == 301 || statusCode == 302 || statusCode == 303 || statusCode == 307 || statusCode == 308
        guard isRedirectStatus,
              currentHop <= maxRedirectHops,
              let destUrl = request.url,
              let destScheme = destUrl.scheme?.lowercased(),
              destScheme == "https" || destScheme == "http"
        else {
            completionHandler(nil)
            return
        }

        let sourceScheme = sourceUrl?.scheme?.lowercased() ?? ""
        // Strictly refuse unsafe https -> http downgrade.
        if sourceScheme == "https" && destScheme == "http" {
            completionHandler(nil)
            return
        }

        let sourceHost = sourceUrl?.host?.lowercased() ?? ""
        let destHost = destUrl.host?.lowercased() ?? ""
        let sameProvider = Self.isSameProviderOrHost(sourceHost: sourceHost, destHost: destHost)

        // Preserve https scheme or same-provider domain (allowing loopback HTTP tests).
        guard destScheme == "https" || sameProvider else {
            completionHandler(nil)
            return
        }

        var redirectRequest = request
        redirectRequest.httpShouldHandleCookies = false

        if sameProvider || (destScheme == "https" && Self.isTrustedNetdiskDomain(destHost)) {
            var cookieBag: [String: String] = [:]
            if let origCookie = task.originalRequest?.value(forHTTPHeaderField: "Cookie") {
                for (k, v) in NetdiskSessionValidator.parseCookiePairs(origCookie) where !k.hasPrefix("__marco_") {
                    cookieBag[k] = v
                }
            }
            if let curCookie = task.currentRequest?.value(forHTTPHeaderField: "Cookie") {
                for (k, v) in NetdiskSessionValidator.parseCookiePairs(curCookie) where !k.hasPrefix("__marco_") {
                    cookieBag[k] = v
                }
            }
            if let reqCookie = redirectRequest.value(forHTTPHeaderField: "Cookie") {
                for (k, v) in NetdiskSessionValidator.parseCookiePairs(reqCookie) where !k.hasPrefix("__marco_") {
                    cookieBag[k] = v
                }
            }
            for (k, v) in mergedAccumulated where !k.hasPrefix("__marco_") && !v.isEmpty {
                cookieBag[k] = v
            }
            let mergedCookieHeader = NetdiskService.formatCookieHeader(cookieBag)
            if !mergedCookieHeader.isEmpty {
                redirectRequest.setValue(mergedCookieHeader, forHTTPHeaderField: "Cookie")
            }
        } else {
            redirectRequest.setValue(nil, forHTTPHeaderField: "Cookie")
        }

        completionHandler(redirectRequest)
    }

    public static func isSameProviderOrHost(sourceHost: String, destHost: String) -> Bool {
        let src = sourceHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dst = destHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !src.isEmpty, !dst.isEmpty else { return false }
        if src == dst { return true }

        for drive in NetdiskDriveInfo.allDrives {
            let srcMatches = drive.trustedDomains.contains { src == $0 || src.hasSuffix(".\($0)") }
            let dstMatches = drive.trustedDomains.contains { dst == $0 || dst.hasSuffix(".\($0)") }
            if srcMatches && dstMatches { return true }
        }

        let srcParts = src.split(separator: ".")
        let dstParts = dst.split(separator: ".")
        if srcParts.count >= 2 && dstParts.count >= 2 {
            let srcRoot = srcParts.suffix(2).joined(separator: ".")
            let dstRoot = dstParts.suffix(2).joined(separator: ".")
            if srcRoot == dstRoot { return true }
        }
        return false
    }

    private static func isTrustedNetdiskDomain(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !h.isEmpty else { return false }
        return NetdiskDriveInfo.allDrives.contains { drive in
            drive.trustedDomains.contains { h == $0 || h.hasSuffix(".\($0)") }
        }
    }
}

/// Native QR & web-auth service supporting all 11 netdisks:
/// Quark, UC, AliyunDrive, Baidu, 115, Xunlei, Guangya, Tianyi, Yidong, 123Pan, and PikPak.
public final class NetdiskService: @unchecked Sendable {
    public static let shared = NetdiskService()

    public static let desktopChromeUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    public static let aliPassportHosts: [String] = ["passport.alipan.com", "passport.aliyundrive.com"]
    private static let aliHostCookieKey = "__marco_ali_host"

    // UC TV OpenAPI protocol constants (bare host constants; URLs built strictly via URLComponents)
    public static let ucTvOpenApiHost = "open-api-drive.uc.cn"
    public static let ucTvTokenExchangeHost = "api.extscreen.com"
    public static let ucTvClientId = "5acf882d27b74502b7040b0c65519aa7"
    public static let ucTvSignKey = "l3srvtd7p42l0d0x1u8d7yc8ye9kki4d"
    public static let ucTvAppVer = "1.6.8"
    public static let ucTvChannel = "UCTVOFFICIALWEB"
    public static let ucTvUserAgent =
        "Mozilla/5.0 (Linux; U; Android 13; zh-cn; M2004J7AC Build/UKQ1.231108.001) AppleWebKit/533.1 (KHTML, like Gecko) Mobile Safari/533.1"

    /// Structured dual-credential container for UC Netdisk combining PC browser cookie (`__pus`/`__puus`)
    /// with UC TV OpenAPI OAuth token (`access_token`, `refresh_token`, `device_id`) for free original-quality acceleration.
    public struct UcDualCredential: Equatable, Sendable {
        public var pcCookie: String
        public var tvAccessToken: String
        public var tvRefreshToken: String
        public var tvDeviceId: String
        public var tvExpiresAtMs: Int64
        public var tvRawTokenJson: String
        public var hasPcCookie: Bool
        public var hasTvToken: Bool
        public var isDualReady: Bool

        public init(
            pcCookie: String = "",
            tvAccessToken: String = "",
            tvRefreshToken: String = "",
            tvDeviceId: String = "",
            tvExpiresAtMs: Int64 = 0,
            tvRawTokenJson: String = "",
            hasPcCookie: Bool? = nil,
            hasTvToken: Bool? = nil,
            isDualReady: Bool? = nil
        ) {
            self.pcCookie = pcCookie
            self.tvAccessToken = tvAccessToken
            self.tvRefreshToken = tvRefreshToken
            self.tvDeviceId = tvDeviceId
            self.tvExpiresAtMs = tvExpiresAtMs
            self.tvRawTokenJson = tvRawTokenJson
            let computedPc = !pcCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let computedTv = !tvAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !tvRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            self.hasPcCookie = hasPcCookie ?? computedPc
            self.hasTvToken = hasTvToken ?? computedTv
            self.isDualReady = isDualReady ?? (self.hasPcCookie && self.hasTvToken)
        }
    }

    public static func generateUcTvDeviceId() -> String {
        let seed = "\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString)"
        let digest = Insecure.MD5.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func buildUcTvSignedHeaders(
        method: String,
        pathname: String,
        deviceId: String,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> (headers: [String: String], reqId: String, timestamp: String) {
        let normalizedMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let timestamp = String(timestampMs)
        let reqIdDigest = Insecure.MD5.hash(data: Data("\(deviceId)\(timestamp)".utf8))
        let reqId = reqIdDigest.map { String(format: "%02x", $0) }.joined()
        let signInput = "\(normalizedMethod)&\(pathname)&\(timestamp)&\(ucTvSignKey)"
        let tokenDigest = SHA256.hash(data: Data(signInput.utf8))
        let xPanToken = tokenDigest.map { String(format: "%02x", $0) }.joined()
        let headers: [String: String] = [
            "Accept": "application/json, text/plain, */*",
            "User-Agent": ucTvUserAgent,
            "x-pan-tm": timestamp,
            "x-pan-token": xPanToken,
            "x-pan-client-id": ucTvClientId,
        ]
        return (headers: headers, reqId: reqId, timestamp: timestamp)
    }

    public static func buildUcTvOpenApiUrl(pathname: String, queryItems: [URLQueryItem]) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = ucTvOpenApiHost
        comps.path = pathname
        comps.queryItems = queryItems
        return comps.url
    }

    public static func buildUcTvTokenExchangeUrl() -> URL? {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = ucTvTokenExchangeHost
        comps.path = "/ucdrive/token"
        return comps.url
    }

    internal static func buildUcTvTokenRequestBody(
        deviceId: String,
        code: String? = nil,
        refreshToken: String? = nil,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [String: Any] {
        let timestamp = String(timestampMs)
        let reqIdDigest = Insecure.MD5.hash(data: Data("\(deviceId)\(timestamp)".utf8))
        let reqId = reqIdDigest.map { String(format: "%02x", $0) }.joined()
        var body: [String: Any] = [
            "req_id": reqId,
            "app_ver": ucTvAppVer,
            "device_id": deviceId,
            "device_brand": "Xiaomi",
            "platform": "tv",
            "device_name": "M2004J7AC",
            "device_model": "M2004J7AC",
            "build_device": "M2004J7AC",
            "build_product": "M2004J7AC",
            "device_gpu": "Adreno (TM) 550",
            "activity_rect": "{}",
            "channel": ucTvChannel,
        ]
        if let code = code, !code.isEmpty {
            body["code"] = code
        }
        if let refreshToken = refreshToken, !refreshToken.isEmpty {
            body["refresh_token"] = refreshToken
        }
        return body
    }

    internal static func parseUcTvTokenExchangeResponse(
        data: Data,
        deviceId: String,
        fallbackRefreshToken: String = ""
    ) throws -> UcDualCredential {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MarcoError.invalidFormat("UC TV 令牌服务响应不是有效的 JSON 对象")
        }
        let tokenData = (root["data"] as? [String: Any]) ?? root
        func cleanStr(_ any: Any?) -> String {
            guard let any = any, !(any is NSNull) else { return "" }
            if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let n = any as? NSNumber { return n.stringValue }
            return ""
        }
        func toInt64(_ any: Any?) -> Int64 {
            if let i = any as? Int64 { return i }
            if let i = any as? Int { return Int64(i) }
            if let n = any as? NSNumber { return n.int64Value }
            if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
            return 0
        }

        let accessToken = cleanStr(tokenData["access_token"] ?? tokenData["accessToken"])
        let parsedRefresh = cleanStr(tokenData["refresh_token"] ?? tokenData["refreshToken"])
        let refreshToken = parsedRefresh.isEmpty ? fallbackRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines) : parsedRefresh
        let expiresIn = toInt64(tokenData["expires_in"] ?? tokenData["expiresIn"])
        let explicitExpiresAt = toInt64(tokenData["expires_at_ms"] ?? tokenData["expiresAtMs"])
        let expiresAtMs: Int64 = expiresIn > 0
            ? (Int64(Date().timeIntervalSince1970 * 1000) + expiresIn * 1000)
            : explicitExpiresAt

        guard !accessToken.isEmpty || !refreshToken.isEmpty else {
            let errMsg = cleanStr(root["message"] ?? root["error_info"] ?? root["msg"])
            throw MarcoError.netdiskSessionExpired(
                driveKey: "uc",
                message: errMsg.isEmpty ? "UC TV 令牌换取或刷新失败，请重新扫码授权" : errMsg
            )
        }

        var rawTokenObj: [String: Any] = [:]
        if !accessToken.isEmpty { rawTokenObj["access_token"] = accessToken }
        if !refreshToken.isEmpty { rawTokenObj["refresh_token"] = refreshToken }
        if !deviceId.isEmpty { rawTokenObj["device_id"] = deviceId }
        if expiresAtMs > 0 { rawTokenObj["expires_at_ms"] = expiresAtMs }
        let rawJson: String = {
            if let serialized = try? JSONSerialization.data(withJSONObject: rawTokenObj, options: [.sortedKeys]),
               let text = String(data: serialized, encoding: .utf8)
            {
                return text
            }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }()

        return UcDualCredential(
            pcCookie: "",
            tvAccessToken: accessToken,
            tvRefreshToken: refreshToken,
            tvDeviceId: deviceId,
            tvExpiresAtMs: expiresAtMs,
            tvRawTokenJson: rawJson,
            hasPcCookie: false,
            hasTvToken: true,
            isDualReady: false
        )
    }

    public static func parseUcDualCredential(_ raw: String?) -> UcDualCredential {
        guard let raw = raw else { return UcDualCredential() }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= NetdiskSessionValidator.maxCredentialBytes,
              !NetdiskSessionValidator.containsForbiddenControl(trimmed),
              !NetdiskSessionValidator.isPlaceholderValue(trimmed)
        else {
            return UcDualCredential()
        }

        func validatedPcCookie(_ candidate: String) -> String {
            let cleaned = NetdiskSessionValidator.stripCookieHeaderPrefix(candidate)
            guard !cleaned.isEmpty,
                  !cleaned.hasPrefix("{"),
                  !NetdiskSessionValidator.containsForbiddenControl(cleaned),
                  !NetdiskSessionValidator.isPlaceholderValue(cleaned)
            else {
                return ""
            }
            let pairs = NetdiskSessionValidator.parseCookiePairs(cleaned)
            let pus = pairs["__pus"] ?? ""
            let puus = pairs["__puus"] ?? ""
            if pus.isEmpty && puus.isEmpty { return "" }
            if (!pus.isEmpty && NetdiskSessionValidator.isPlaceholderValue(pus))
                || (!puus.isEmpty && NetdiskSessionValidator.isPlaceholderValue(puus))
            {
                return ""
            }
            return cleaned
        }

        func validatedTvToken(_ candidate: String) -> String {
            let s = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty,
                  !(s.hasPrefix("{") && s.hasSuffix("}")),
                  !NetdiskSessionValidator.containsForbiddenControl(s),
                  !NetdiskSessionValidator.isPlaceholderValue(s),
                  !NetdiskSessionValidator.looksLikeUrlOrFilePath(s)
            else {
                return ""
            }
            return s
        }

        func firstString(in dicts: [[String: Any]], keys: [String]) -> String {
            for dict in dicts {
                for key in keys {
                    if let s = dict[key] as? String {
                        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { return t }
                    }
                }
                for key in keys {
                    let lk = key.lowercased()
                    for (dk, dv) in dict where dk.lowercased() == lk {
                        if let s = dv as? String {
                            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { return t }
                        }
                    }
                }
            }
            return ""
        }

        func firstInt64(in dicts: [[String: Any]], keys: [String]) -> Int64 {
            for dict in dicts {
                for key in keys {
                    guard let val = dict[key], !(val is NSNull) else { continue }
                    if let i = val as? Int64, i > 0 { return i }
                    if let i = val as? Int, i > 0 { return Int64(i) }
                    if let n = val as? NSNumber, n.int64Value > 0 { return n.int64Value }
                    if let s = val as? String, let parsed = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                        return parsed
                    }
                }
            }
            return 0
        }

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            var searchDicts: [[String: Any]] = [json]
            var explicitRawTvJson = ""
            if let tvStr = (json["tv_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !tvStr.isEmpty {
                explicitRawTvJson = tvStr
                if tvStr.hasPrefix("{"),
                   let tvData = tvStr.data(using: .utf8),
                   let tvObj = (try? JSONSerialization.jsonObject(with: tvData)) as? [String: Any]
                {
                    searchDicts.append(tvObj)
                }
            } else if let tvObj = json["tv_token"] as? [String: Any] {
                searchDicts.append(tvObj)
                if let tvBytes = try? JSONSerialization.data(withJSONObject: tvObj, options: [.sortedKeys]),
                   let tvStr = String(data: tvBytes, encoding: .utf8)
                {
                    explicitRawTvJson = tvStr
                }
            }
            if let dataObj = json["data"] as? [String: Any] {
                searchDicts.append(dataObj)
            }

            let pcCookie = validatedPcCookie(
                firstString(in: [json], keys: ["cookie", "uc_cookie", "ucCookie", "pc_cookie", "pcCookie"])
            )
            let tvAccessToken = validatedTvToken(
                firstString(in: searchDicts, keys: ["access_token", "accessToken", "tv_access_token", "tvAccessToken"])
            )
            let tvRefreshToken = validatedTvToken(
                firstString(in: searchDicts, keys: ["refresh_token", "refreshToken", "tv_refresh_token", "tvRefreshToken", "uc_refresh_token"])
            )
            let tvDeviceId = validatedTvToken(
                firstString(in: searchDicts, keys: ["device_id", "deviceId", "tv_device_id", "tvDeviceId", "Wex_ucpan_device_id"])
            )
            let tvExpiresAtMs = firstInt64(
                in: searchDicts,
                keys: ["expires_at_ms", "expiresAtMs", "expires_at", "expiresAt"]
            )

            let hasPc = !pcCookie.isEmpty
            let hasTv = !tvAccessToken.isEmpty || !tvRefreshToken.isEmpty
            var tvRawJson = ""
            if hasTv {
                if !explicitRawTvJson.isEmpty {
                    tvRawJson = explicitRawTvJson
                } else {
                    var inner: [String: Any] = [:]
                    if !tvAccessToken.isEmpty { inner["access_token"] = tvAccessToken }
                    if !tvRefreshToken.isEmpty { inner["refresh_token"] = tvRefreshToken }
                    if !tvDeviceId.isEmpty { inner["device_id"] = tvDeviceId }
                    if tvExpiresAtMs > 0 { inner["expires_at_ms"] = tvExpiresAtMs }
                    if let d = try? JSONSerialization.data(withJSONObject: inner, options: [.sortedKeys]),
                       let s = String(data: d, encoding: .utf8)
                    {
                        tvRawJson = s
                    }
                }
            }

            return UcDualCredential(
                pcCookie: pcCookie,
                tvAccessToken: tvAccessToken,
                tvRefreshToken: tvRefreshToken,
                tvDeviceId: tvDeviceId,
                tvExpiresAtMs: tvExpiresAtMs,
                tvRawTokenJson: tvRawJson,
                hasPcCookie: hasPc,
                hasTvToken: hasTv,
                isDualReady: hasPc && hasTv
            )
        }

        let pc = validatedPcCookie(trimmed)
        if !pc.isEmpty {
            return UcDualCredential(
                pcCookie: pc,
                hasPcCookie: true,
                hasTvToken: false,
                isDualReady: false
            )
        }
        return UcDualCredential()
    }

    public static func mergeUcDualCredential(
        existing: String?,
        pcCookie: String? = nil,
        tvAccessToken: String? = nil,
        tvRefreshToken: String? = nil,
        tvDeviceId: String? = nil,
        tvExpiresAtMs: Int64? = nil,
        tvRawTokenJson: String? = nil
    ) -> String {
        let base = parseUcDualCredential(existing)
        let nextPcCookie: String = {
            if let pc = pcCookie {
                return NetdiskSessionValidator.stripCookieHeaderPrefix(pc)
            }
            return base.pcCookie
        }()
        let nextAccess = tvAccessToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? base.tvAccessToken
        let nextRefresh = tvRefreshToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? base.tvRefreshToken
        let nextDevice = tvDeviceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? base.tvDeviceId
        let nextExpires = tvExpiresAtMs ?? base.tvExpiresAtMs
        let tvScalarUpdated = (tvAccessToken != nil || tvRefreshToken != nil || tvDeviceId != nil || tvExpiresAtMs != nil)
        let nextRaw: String = {
            if let explicit = tvRawTokenJson {
                return explicit.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return tvScalarUpdated ? "" : base.tvRawTokenJson
        }()

        let hasTvFields = !nextAccess.isEmpty || !nextRefresh.isEmpty || !nextRaw.isEmpty
        if !hasTvFields {
            return nextPcCookie
        }

        var payload: [String: Any] = [:]
        if !nextPcCookie.isEmpty { payload["cookie"] = nextPcCookie }
        if !nextAccess.isEmpty { payload["access_token"] = nextAccess }
        if !nextRefresh.isEmpty { payload["refresh_token"] = nextRefresh }
        if !nextDevice.isEmpty { payload["device_id"] = nextDevice }
        if nextExpires > 0 { payload["expires_at_ms"] = nextExpires }

        let effectiveRaw: String = {
            if !nextRaw.isEmpty { return nextRaw }
            var inner: [String: Any] = [:]
            if !nextAccess.isEmpty { inner["access_token"] = nextAccess }
            if !nextRefresh.isEmpty { inner["refresh_token"] = nextRefresh }
            if !nextDevice.isEmpty { inner["device_id"] = nextDevice }
            if nextExpires > 0 { inner["expires_at_ms"] = nextExpires }
            if let data = try? JSONSerialization.data(withJSONObject: inner, options: [.sortedKeys]),
               let str = String(data: data, encoding: .utf8)
            {
                return str
            }
            return ""
        }()
        if !effectiveRaw.isEmpty {
            payload["tv_token"] = effectiveRaw
        }

        guard let serialized = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let jsonString = String(data: serialized, encoding: .utf8)
        else {
            return nextPcCookie
        }
        return jsonString
    }

    private let session: URLSession
    private let redirectDelegate: RedirectCookieCapturingDelegate
    private let usesInternalRedirectDelegate: Bool

    public init(session: URLSession) {
        self.session = session
        self.redirectDelegate = (session.delegate as? RedirectCookieCapturingDelegate) ?? RedirectCookieCapturingDelegate()
        self.usesInternalRedirectDelegate = (session.delegate is RedirectCookieCapturingDelegate)
    }

    public init(configuration: URLSessionConfiguration? = nil) {
        let delegate = RedirectCookieCapturingDelegate()
        self.redirectDelegate = delegate
        self.usesInternalRedirectDelegate = true
        let cfg = configuration ?? {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 15
            c.timeoutIntervalForResource = 30
            c.httpShouldSetCookies = false
            c.httpCookieAcceptPolicy = .never
            return c
        }()
        self.session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    public static func canonicalDriveKey(_ driveKey: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch rawKey {
        case "uc_tv", "uctv":
            return "uc_tv"
        case "drive115", "115", "pan115", "115pan":
            return "115"
        case "ali", "alipan", "aliyundrive", "aliyun":
            return "ali"
        case "xunlei", "thunder", "xl", "xunleipan":
            return "xunlei"
        default:
            return NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        }
    }

    public static func supportsNativeAppLaunch(driveKey: String) -> Bool {
        switch canonicalDriveKey(driveKey) {
        case "quark", "uc", "ali", "baidu", "115", "xunlei":
            return true
        default:
            return false
        }
    }

    public static func buildNativeAppDeepLinks(
        driveKey: String,
        qrContent: String,
        isTablet: Bool = false
    ) -> [String] {
        let trimmed = qrContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let key = canonicalDriveKey(driveKey)
        let parsed = URLComponents(string: trimmed)
        let token = parsed?.queryItems?.first(where: { $0.name == "token" })?.value ?? ""

        let targetUrl: String
        if key == "quark" && !token.isEmpty {
            targetUrl = "https://su.quark.cn/4_eMHBJ?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt&token=\(Self.staticQueryEncode(token))&client_id=532&ssb=weblogin&uc_biz_str=S%3Acustom%7COPT%3ASAREA%400%7COPT%3AIMMERSIVE%401%7COPT%3ABACK_BTN_STYLE%400"
        } else if key == "uc" && !token.isEmpty {
            targetUrl = "https://su.uc.cn/1_n0ZCv?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt&token=\(Self.staticQueryEncode(token))&client_id=381&uc_biz_str=S%3Acustom%7CC%3Atitlebar_fix"
        } else {
            targetUrl = trimmed
        }

        let encoded = Self.staticComponentEncode(targetUrl)
        let rawEncoded = Self.staticComponentEncode(trimmed)
        switch key {
        case "quark":
            let phoneLink = "qklink://www.uc.cn/656bdcddd4758b39206a8181c91a7d14?src_pkg=kuake&src_ch=default&action=open_url&url=\(encoded)"
            let padLink = "qklink://www.uc.cn/e7d506280d7f0140e2ee4ba5b030d82d?src_pkg=kuake&src_ch=default&action=open_url&url=\(encoded)"
            let cloudLink = "qkcloudlink://www.uc.cn/ca7b1fad21e741b3a4aa4284ce58d686?src_ch=default&action=open_url&url=\(encoded)"
            let directLink = "quark://open?url=\(encoded)"
            return isTablet
                ? [padLink, phoneLink, cloudLink, directLink, "quark://"]
                : [phoneLink, padLink, cloudLink, directLink, "quark://"]
        case "uc":
            let phoneLink = "uclink://www.uc.cn/f11f7cb5d16fa0969d670c1eccc6053d?src_pkg=kuake&src_ch=default&action=open_url&url=\(encoded)"
            let padLink = "uclink://www.uc.cn/3898f2889dfc4651a3726ffbc5d1e198?src_pkg=kuake&src_ch=default&action=open_url&url=\(encoded)"
            let liteLink = "ucliteioslink://www.uc.cn/8c09be3332aa631fcbad0c5834ef68fd?src_pkg=kuake&src_ch=default&action=open_url&url=\(encoded)"
            let browserLink = "ucbrowser://open?url=\(encoded)"
            return isTablet
                ? [padLink, phoneLink, liteLink, browserLink, "ucbrowser://"]
                : [phoneLink, padLink, liteLink, browserLink, "ucbrowser://"]
        case "ali":
            return [
                "smartdrive://authorize?url=\(rawEncoded)",
                "alipan://authorize?url=\(rawEncoded)",
                "aliyundrive://authorize?url=\(rawEncoded)",
                "smartdrive://",
                "alipan://",
            ]
        case "baidu":
            let netdiskLink = "bdnetdisk://n/action.BROWSER?url=\(rawEncoded)"
            let padLink = "baiduyunipad://open?url=\(rawEncoded)"
            let phoneLink = "baiduyun://open?url=\(rawEncoded)"
            let boxLink = "baiduboxapp://easybrowse?openurl=\(rawEncoded)&opentype=0&isla=0&append=0&minver=5.3.0.0"
            return isTablet
                ? [padLink, netdiskLink, phoneLink, boxLink]
                : [netdiskLink, phoneLink, padLink, boxLink]
        case "115":
            return [
                "oof://scan?url=\(rawEncoded)",
                "115://scan?url=\(rawEncoded)",
                "oof://",
                "115://",
            ]
        case "xunlei":
            return [
                "thunder://open?url=\(rawEncoded)",
                "thunder://",
            ]
        default:
            return []
        }
    }

    public static func buildNativeAppDeepLink(
        driveKey: String,
        qrContent: String,
        isTablet: Bool = false
    ) -> String? {
        buildNativeAppDeepLinks(driveKey: driveKey, qrContent: qrContent, isTablet: isTablet).first
    }

    public static func buildNativeWebAuthUrl(driveKey: String, qrContent: String = "") -> String {
        let key = canonicalDriveKey(driveKey)
        switch key {
        case "baidu":
            return "https://wappass.baidu.com/passport/?login&tpl=netdisk&authsite=1&overseas=1&smsLoginLink=1&display=mobile&realName=1&force=true&u=https%3A%2F%2Fwww.baidu.com"
        case "ali":
            return "https://auth.aliyundrive.com/v2/oauth/authorize?client_id=25dzX3vbYqktVxyX&redirect_uri=https%3A%2F%2Fwww.aliyundrive.com%2Fsign%2Fcallback&response_type=code&login_type=custom&state=%7B%22origin%22%3A%22https%3A%2F%2Fwww.aliyundrive.com%22%7D#/nestedlogin?keepLogin=true&hidePhoneCode=true&isMobile=true"
        case "quark":
            return "https://pan.quark.cn/"
        case "uc":
            return "https://drive.uc.cn/"
        case "115":
            return "https://115.com/"
        case "xunlei":
            return "https://pan.xunlei.com/"
        case "guangya":
            return "https://pan.guangyapan.com/"
        case "tianyi":
            return "https://cloud.189.cn/"
        case "yidong":
            return "https://caiyun.139.com/"
        case "pan123":
            return "https://www.123pan.com/"
        case "pikpak":
            return "https://mypikpak.com/"
        default:
            return qrContent.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public static func buildAliPassportOrigin(host: String) -> String {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        return comps.string ?? ""
    }

    public static func buildAliPassportReferer(host: String) -> String {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/"
        return comps.string ?? ""
    }

    public static func buildAliQrGenerateUrl(host: String, timestampMs: Int64) -> String? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/newlogin/qrcode/generate.do"
        comps.queryItems = [
            URLQueryItem(name: "appName", value: "aliyun_drive"),
            URLQueryItem(name: "fromSite", value: "52"),
            URLQueryItem(name: "appEntrance", value: "web"),
            URLQueryItem(name: "_csrf_token", value: ""),
            URLQueryItem(name: "isMobile", value: "false"),
            URLQueryItem(name: "lang", value: "zh_CN"),
            URLQueryItem(name: "returnUrl", value: ""),
            URLQueryItem(name: "hsbegin", value: String(timestampMs)),
        ]
        return comps.string
    }

    public static func buildAliQrQueryUrl(host: String) -> String? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/newlogin/qrcode/query.do"
        comps.queryItems = [
            URLQueryItem(name: "appName", value: "aliyun_drive"),
            URLQueryItem(name: "fromSite", value: "52"),
            URLQueryItem(name: "_bx-v", value: "2.2.3"),
        ]
        return comps.string
    }

    /// Executes a request while accumulating `Set-Cookie` headers across every redirect hop
    /// handled by `RedirectCookieCapturingDelegate` plus the final `HTTPURLResponse`.
    public func performRequestWithCapturedCookies(
        _ request: URLRequest
    ) async throws -> (data: Data, response: HTTPURLResponse?, capturedCookies: [String: String]) {
        try Task.checkCancellation()
        if !usesInternalRedirectDelegate && !(session.delegate is RedirectCookieCapturingDelegate) {
            let (data, resp) = try await session.marcoData(for: request)
            let http = resp as? HTTPURLResponse
            let captured: [String: String] = {
                guard let http = http, let fallbackUrl = http.url ?? request.url else { return [:] }
                return Self.extractSetCookies(from: http, for: fallbackUrl)
            }()
            return (data, http, captured)
        }

        let activeDelegate = (session.delegate as? RedirectCookieCapturingDelegate) ?? redirectDelegate
        let box = NetdiskTaskCancellationBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let dataTask = self.session.dataTask(with: request) { data, response, error in
                    let taskId = box.currentTaskIdentifier()
                    let hopCookies = taskId >= 0
                        ? activeDelegate.takeAccumulatedCookies(for: taskId)
                        : [:]
                    if let error = error {
                        let nsError = error as NSError
                        if box.wasCancelled()
                            || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
                        {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: error)
                        }
                        return
                    }
                    guard let response = response else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                        return
                    }
                    let http = response as? HTTPURLResponse
                    var merged = hopCookies
                    if let http = http, let fallbackUrl = http.url ?? request.url {
                        for (k, v) in Self.extractSetCookies(from: http, for: fallbackUrl) where !k.hasPrefix("__marco_") && !v.isEmpty {
                            merged[k] = v
                        }
                    }
                    continuation.resume(returning: (data ?? Data(), http, merged))
                }
                box.attachAndResume(dataTask)
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Validates a Quark session cookie against `/1/clouddrive/member` and absorbs rotated `__puus`.
    public func validateQuarkSessionCookie(_ rawCookie: String) async throws -> String {
        let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "quark", credential: rawCookie)
        guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: clean) else {
            throw MarcoError.unsupportedSite("夸克 Cookie 格式无效，请重新扫码登录")
        }
        let memberUrl = "https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home&fetch_identity=true"
        let (memberData, memberResp, capturedCookies) = try await sendRequestWithCookies(
            urlString: memberUrl,
            headers: [
                "User-Agent": "Mozilla/5.0",
                "Accept": "application/json",
                "Referer": "https://pan.quark.cn/",
                "Cookie": clean,
            ]
        )
        if let http = memberResp, http.statusCode != 200 {
            throw MarcoError.unsupportedSite("夸克账号验证失败（HTTP \(http.statusCode)），请重新登录")
        }
        let root = try parseJsonObject(memberData)
        guard intValue(root["status"]) == 200,
              intValue(root["code"]) == 0,
              let dataObj = root["data"] as? [String: Any],
              (dataObj["member_type"] is String || dataObj["total_capacity"] is NSNumber)
        else {
            throw MarcoError.unsupportedSite("夸克账号授权已失效或响应无效，请重新登录")
        }
        var merged = NetdiskSessionValidator.parseCookiePairs(clean)
        let originalPus = merged["__pus"]
        for (k, v) in capturedCookies {
            if k == "__pus", let orig = originalPus, !orig.isEmpty, orig != v { continue }
            if !v.isEmpty { merged[k] = v }
        }
        return formatCookieHeader(merged)
    }

    public func startQrSession(driveKey: String) async throws -> NetdiskQrSession {
        let key = Self.canonicalDriveKey(driveKey)
        switch key {
        case "quark": return try await startQuarkQrSession()
        case "uc": return try await startUcQrSession()
        case "uc_tv": return try await startUcTvQrSession()
        case "baidu": return try await startBaiduQrSession()
        case "ali": return try await startAliQrSession()
        case "115": return try await start115QrSession()
        case "xunlei", "guangya", "tianyi", "yidong", "pan123", "pikpak":
            throw MarcoError.unsupported("该网盘请使用内置网页登录或粘贴会话 Cookie / Token 授权")
        default: throw MarcoError.invalidFormat("不支持的网盘类型：\(driveKey)")
        }
    }

    public func pollQrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        let key = Self.canonicalDriveKey(qrSession.driveKey)
        switch key {
        case "quark": return await pollQuarkQrSession(qrSession)
        case "uc": return await pollUcQrSession(qrSession)
        case "uc_tv":
            do {
                return try await pollUcTvQrSession(qrSession)
            } catch {
                return NetdiskPollResult(state: .error, message: "UC TV 扫码轮询异常：\(error.localizedDescription)")
            }
        case "baidu": return await pollBaiduQrSession(qrSession)
        case "ali": return await pollAliQrSession(qrSession)
        case "115": return await poll115QrSession(qrSession)
        case "xunlei", "guangya", "tianyi", "yidong", "pan123", "pikpak":
            return NetdiskPollResult(state: .error, message: "该网盘请使用网页登录或手动粘贴凭据")
        default: return NetdiskPollResult(state: .error, message: "未知的网盘会话类型")
        }
    }

    // MARK: - 1. Quark

    private func startQuarkQrSession() async throws -> NetdiskQrSession {
        let ts = nowMs()
        let urlStr = "https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin?client_id=532&v=1.2&request_id=\(ts)"
        let (data, _, cookies) = try await sendRequestWithCookies(
            urlString: urlStr,
            headers: [
                "Accept": "application/json, text/plain, */*",
                "Origin": "https://pan.quark.cn",
                "Referer": "https://pan.quark.cn/",
            ]
        )
        let root = try parseJsonObject(data)
        let status = intValue(root["status"])
        let dataMap = (root["data"] as? [String: Any]) ?? [:]
        let members = (dataMap["members"] as? [String: Any]) ?? dataMap
        let token = stringValue(members["token"])
        guard (status == 2_000_000 || status == 0 || status == 200), !token.isEmpty else {
            let msg = stringValue(root["message"])
            throw MarcoError.networkFailure(msg.isEmpty ? "获取夸克扫码令牌失败" : msg)
        }
        let encodedToken = queryEncode(token)
        let qrUrl = "https://su.quark.cn/4_eMHBJ?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt&token=\(encodedToken)&client_id=532&ssb=weblogin&uc_biz_str=S%3Acustom%7COPT%3ASAREA%400%7COPT%3AIMMERSIVE%401%7COPT%3ABACK_BTN_STYLE%400"
        return NetdiskQrSession(driveKey: "quark", token: token, qrUrl: qrUrl, sessionCookies: cookies)
    }

    private func pollQuarkQrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        do {
            let ts = nowMs()
            let encodedToken = queryEncode(qrSession.token)
            let pollUrl = "https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken?client_id=532&v=1.2&token=\(encodedToken)&request_id=\(ts)"
            var pollHeaders = [
                "Accept": "application/json, text/plain, */*",
                "Origin": "https://pan.quark.cn",
                "Referer": "https://pan.quark.cn/",
            ]
            let forwardedCookie = formatCookieHeader(qrSession.sessionCookies)
            if !forwardedCookie.isEmpty { pollHeaders["Cookie"] = forwardedCookie }
            let (data, _, pollCookies) = try await sendRequestWithCookies(urlString: pollUrl, headers: pollHeaders)
            let root = try parseJsonObject(data)
            let status = intValue(root["status"])

            if status == 50_004_001 { return NetdiskPollResult(state: .waiting, message: "等待夸克 App 扫码…") }
            if status == 50_004_002 { return NetdiskPollResult(state: .expired, message: "二维码已过期，请点击刷新") }
            if status == 50_004_003 || status == 2_000_001 { return NetdiskPollResult(state: .scanned, message: "已扫码，请在手机端确认登录") }
            guard status == 2_000_000 else {
                let msg = stringValue(root["message"])
                return NetdiskPollResult(state: .waiting, message: msg.isEmpty ? "等待手机确认…" : msg)
            }

            let dataMap = (root["data"] as? [String: Any]) ?? [:]
            let members = (dataMap["members"] as? [String: Any]) ?? dataMap
            let serviceTicket = stringValue(members["service_ticket"])
            guard !serviceTicket.isEmpty else { return NetdiskPollResult(state: .error, message: "夸克服务票据为空") }

            var mergedCookies = qrSession.sessionCookies
            for (k, v) in pollCookies { mergedCookies[k] = v }

            let encodedSt = queryEncode(serviceTicket)
            let exchangeUrl = "https://pan.quark.cn/account/info?st=\(encodedSt)&lw=scan"
            var exchangeHeaders = ["Accept": "application/json, text/plain, */*", "Referer": "https://pan.quark.cn/"]
            let exchangeCookie = formatCookieHeader(mergedCookies)
            if !exchangeCookie.isEmpty { exchangeHeaders["Cookie"] = exchangeCookie }
            let (infoData, _, infoCookies) = try await sendRequestWithCookies(urlString: exchangeUrl, headers: exchangeHeaders)
            for (k, v) in infoCookies { mergedCookies[k] = v }
            if let infoJson = try? parseJsonObject(infoData), let infoBody = infoJson["data"] as? [String: Any] {
                let pus = stringValue(infoBody["__pus"])
                let puus = stringValue(infoBody["__puus"])
                if !pus.isEmpty { mergedCookies["__pus"] = pus }
                if !puus.isEmpty { mergedCookies["__puus"] = puus }
            }

            let rawCredential = formatCookieHeader(mergedCookies)
            guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: rawCredential) else {
                return NetdiskPollResult(state: .error, message: "夸克登录未返回有效会话 Cookie（__pus / __puus）")
            }

            // Validate exchanged Quark session against official /1/clouddrive/member and absorb rotated __puus
            let verifiedCredential = try await validateQuarkSessionCookie(rawCredential)
            return NetdiskPollResult(state: .confirmed, message: "夸克网盘已登录", credential: verifiedCredential)
        } catch {
            return NetdiskPollResult(state: .error, message: "夸克扫码轮询异常：\(error.localizedDescription)")
        }
    }

    // MARK: - 2. UC

    private func startUcQrSession() async throws -> NetdiskQrSession {
        let ts = nowMs()
        let urlStr = "https://api.open.uc.cn/cas/ajax/getTokenForQrcodeLogin?client_id=381&v=1.2&request_id=\(ts)"
        let (data, _, cookies) = try await sendRequestWithCookies(
            urlString: urlStr,
            headers: [
                "Accept": "application/json, text/plain, */*",
                "Origin": "https://drive.uc.cn",
                "Referer": "https://drive.uc.cn/",
            ]
        )
        let root = try parseJsonObject(data)
        let status = intValue(root["status"])
        let dataMap = (root["data"] as? [String: Any]) ?? [:]
        let members = (dataMap["members"] as? [String: Any]) ?? dataMap
        let token = stringValue(members["token"])
        guard (status == 2_000_000 || status == 0 || status == 200), !token.isEmpty else {
            let msg = stringValue(root["message"])
            throw MarcoError.networkFailure(msg.isEmpty ? "获取 UC 扫码令牌失败" : msg)
        }
        let encodedToken = queryEncode(token)
        let qrUrl = "https://su.uc.cn/1_n0ZCv?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt&token=\(encodedToken)&client_id=381&uc_biz_str=S%3Acustom%7CC%3Atitlebar_fix"
        return NetdiskQrSession(driveKey: "uc", token: token, qrUrl: qrUrl, sessionCookies: cookies)
    }

    private func pollUcQrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        do {
            let ts = nowMs()
            let encodedToken = queryEncode(qrSession.token)
            let pollUrl = "https://api.open.uc.cn/cas/ajax/getServiceTicketByQrcodeToken?client_id=381&v=1.2&token=\(encodedToken)&request_id=\(ts)"
            var pollHeaders = [
                "Accept": "application/json, text/plain, */*",
                "Origin": "https://drive.uc.cn",
                "Referer": "https://drive.uc.cn/",
            ]
            let forwardedCookie = formatCookieHeader(qrSession.sessionCookies)
            if !forwardedCookie.isEmpty { pollHeaders["Cookie"] = forwardedCookie }
            let (data, _, pollCookies) = try await sendRequestWithCookies(
                urlString: pollUrl,
                headers: pollHeaders
            )
            let root = try parseJsonObject(data)
            let status = intValue(root["status"])

            if status == 50_004_001 { return NetdiskPollResult(state: .waiting, message: "等待 UC 浏览器扫码…") }
            if status == 50_004_002 { return NetdiskPollResult(state: .expired, message: "二维码已过期，请刷新重试") }
            if status == 50_004_003 || status == 2_000_001 { return NetdiskPollResult(state: .scanned, message: "已扫码，请在手机端确认登录") }
            guard status == 2_000_000 else { return NetdiskPollResult(state: .waiting, message: "等待 UC 扫码授权…") }

            let dataMap = (root["data"] as? [String: Any]) ?? [:]
            let members = (dataMap["members"] as? [String: Any]) ?? dataMap
            let serviceTicket = stringValue(members["service_ticket"])
            guard !serviceTicket.isEmpty else { return NetdiskPollResult(state: .error, message: "UC 服务票据为空") }

            var mergedCookies = qrSession.sessionCookies
            for (k, v) in pollCookies { mergedCookies[k] = v }

            let encodedSt = queryEncode(serviceTicket)
            let exchangeUrl = "https://drive.uc.cn/account/mobileinfo?pr=UCBrowser&fr=h5&st=\(encodedSt)"
            var exchangeHeaders = ["Accept": "application/json, text/plain, */*", "Referer": "https://drive.uc.cn/"]
            let exchangeCookie = formatCookieHeader(mergedCookies)
            if !exchangeCookie.isEmpty { exchangeHeaders["Cookie"] = exchangeCookie }
            let (exData, _, exCookies) = try await sendRequestWithCookies(urlString: exchangeUrl, headers: exchangeHeaders)
            for (k, v) in exCookies { mergedCookies[k] = v }
            if let exJson = try? parseJsonObject(exData) {
                let inner = (exJson["data"] as? [String: Any]) ?? exJson
                let pus = stringValue(inner["__pus"])
                let puus = stringValue(inner["__puus"])
                if !pus.isEmpty { mergedCookies["__pus"] = pus }
                if !puus.isEmpty { mergedCookies["__puus"] = puus }
            }

            let credential = formatCookieHeader(mergedCookies)
            guard NetdiskSessionValidator.isUsable(driveKey: "uc", credential: credential) else {
                return NetdiskPollResult(state: .error, message: "UC 登录未返回有效会话 Cookie（__pus）")
            }
            return NetdiskPollResult(state: .confirmed, message: "UC 网盘已登录", credential: credential)
        } catch {
            return NetdiskPollResult(state: .error, message: "UC 扫码轮询异常：\(error.localizedDescription)")
        }
    }

    // MARK: - 2B. UC TV OpenAPI QR & Token Refresh

    public func startUcTvQrSession(existingDeviceId: String? = nil) async throws -> NetdiskQrSession {
        let trimmedExisting = (existingDeviceId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceId = trimmedExisting.isEmpty ? Self.generateUcTvDeviceId() : trimmedExisting
        let pathname = "/oauth/authorize"
        let signed = Self.buildUcTvSignedHeaders(method: "GET", pathname: pathname, deviceId: deviceId)
        let queryItems: [URLQueryItem] = [
            URLQueryItem(name: "req_id", value: signed.reqId),
            URLQueryItem(name: "access_token", value: ""),
            URLQueryItem(name: "app_ver", value: Self.ucTvAppVer),
            URLQueryItem(name: "device_id", value: deviceId),
            URLQueryItem(name: "device_brand", value: "Xiaomi"),
            URLQueryItem(name: "platform", value: "tv"),
            URLQueryItem(name: "device_name", value: "M2004J7AC"),
            URLQueryItem(name: "device_model", value: "M2004J7AC"),
            URLQueryItem(name: "build_device", value: "M2004J7AC"),
            URLQueryItem(name: "build_product", value: "M2004J7AC"),
            URLQueryItem(name: "device_gpu", value: "Adreno (TM) 550"),
            URLQueryItem(name: "activity_rect", value: "{}"),
            URLQueryItem(name: "channel", value: Self.ucTvChannel),
            URLQueryItem(name: "auth_type", value: "code"),
            URLQueryItem(name: "client_id", value: Self.ucTvClientId),
            URLQueryItem(name: "scope", value: "netdisk"),
            URLQueryItem(name: "qrcode", value: "1"),
            URLQueryItem(name: "qr_width", value: "460"),
            URLQueryItem(name: "qr_height", value: "460"),
        ]
        guard let url = Self.buildUcTvOpenApiUrl(pathname: pathname, queryItems: queryItems) else {
            throw MarcoError.invalidFormat("无法构造 UC TV 扫码授权地址")
        }
        let (data, resp, cookies) = try await sendRequestWithCookies(
            urlString: url.absoluteString,
            headers: signed.headers
        )
        if let http = resp, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("获取 UC TV 二维码失败（HTTP \(http.statusCode)）")
        }
        let root = try parseJsonObject(data)
        let status = intValue(root["status"], defaultValue: -1)
        let rawQr = stringValue(root["qr_data"])
        let cleanQr = rawQr
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let queryToken = stringValue(root["query_token"])
        guard status == 0, !cleanQr.isEmpty, !queryToken.isEmpty else {
            let errMsg = stringValue(root["error_info"]).isEmpty ? stringValue(root["message"]) : stringValue(root["error_info"])
            throw MarcoError.networkFailure(errMsg.isEmpty ? "获取 UC TV 扫码二维码失败" : errMsg)
        }
        let qrUrl = cleanQr.lowercased().hasPrefix("data:image/")
            ? cleanQr
            : "data:image/png;base64,\(cleanQr)"
        return NetdiskQrSession(
            driveKey: "uc_tv",
            token: queryToken,
            qrUrl: qrUrl,
            ck: deviceId,
            timestampToken: signed.reqId,
            sessionCookies: cookies
        )
    }

    public func pollUcTvQrSession(_ session: NetdiskQrSession) async throws -> NetdiskPollResult {
        let trimmedDevice = session.ck.trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceId = trimmedDevice.isEmpty ? Self.generateUcTvDeviceId() : trimmedDevice
        let pathname = "/oauth/code"
        let signed = Self.buildUcTvSignedHeaders(method: "GET", pathname: pathname, deviceId: deviceId)
        let queryItems: [URLQueryItem] = [
            URLQueryItem(name: "req_id", value: signed.reqId),
            URLQueryItem(name: "access_token", value: ""),
            URLQueryItem(name: "app_ver", value: Self.ucTvAppVer),
            URLQueryItem(name: "device_id", value: deviceId),
            URLQueryItem(name: "device_brand", value: "Xiaomi"),
            URLQueryItem(name: "platform", value: "tv"),
            URLQueryItem(name: "device_name", value: "M2004J7AC"),
            URLQueryItem(name: "device_model", value: "M2004J7AC"),
            URLQueryItem(name: "build_device", value: "M2004J7AC"),
            URLQueryItem(name: "build_product", value: "M2004J7AC"),
            URLQueryItem(name: "device_gpu", value: "Adreno (TM) 550"),
            URLQueryItem(name: "activity_rect", value: "{}"),
            URLQueryItem(name: "channel", value: Self.ucTvChannel),
            URLQueryItem(name: "client_id", value: Self.ucTvClientId),
            URLQueryItem(name: "scope", value: "netdisk"),
            URLQueryItem(name: "query_token", value: session.token),
        ]
        guard let pollUrl = Self.buildUcTvOpenApiUrl(pathname: pathname, queryItems: queryItems) else {
            throw MarcoError.invalidFormat("无法构造 UC TV 扫码轮询地址")
        }
        let (data, resp, _) = try await sendRequestWithCookies(
            urlString: pollUrl.absoluteString,
            headers: signed.headers
        )
        if let http = resp, !(200...299).contains(http.statusCode) {
            return NetdiskPollResult(state: .error, message: "UC TV 扫码状态查询失败（HTTP \(http.statusCode)）")
        }
        let root = try parseJsonObject(data)
        let status = intValue(root["status"], defaultValue: -1)
        let errno = intValue(root["errno"], defaultValue: -1)
        let errorInfo = stringValue(root["error_info"]).isEmpty ? stringValue(root["message"]) : stringValue(root["error_info"])
        let dataObj = root["data"] as? [String: Any]
        let code = stringValue(root["code"]).isEmpty ? stringValue(dataObj?["code"]) : stringValue(root["code"])

        if status == 0 && !code.isEmpty {
            guard let tokenUrl = Self.buildUcTvTokenExchangeUrl() else {
                throw MarcoError.invalidFormat("无法构造 UC TV 令牌换取地址")
            }
            let bodyObj = Self.buildUcTvTokenRequestBody(deviceId: deviceId, code: code)
            let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
            let (tokenData, tokenResp, _) = try await sendRequestWithCookies(
                urlString: tokenUrl.absoluteString,
                method: "POST",
                headers: [
                    "Accept": "application/json, text/plain, */*",
                    "Content-Type": "application/json; charset=utf-8",
                    "User-Agent": Self.ucTvUserAgent,
                ],
                body: bodyData
            )
            if let http = tokenResp, !(200...299).contains(http.statusCode) {
                return NetdiskPollResult(state: .error, message: "UC TV 令牌换取失败（HTTP \(http.statusCode)）")
            }
            let exchanged = try Self.parseUcTvTokenExchangeResponse(data: tokenData, deviceId: deviceId)
            let mergedCredential = Self.mergeUcDualCredential(
                existing: nil,
                pcCookie: nil,
                tvAccessToken: exchanged.tvAccessToken,
                tvRefreshToken: exchanged.tvRefreshToken,
                tvDeviceId: deviceId,
                tvExpiresAtMs: exchanged.tvExpiresAtMs,
                tvRawTokenJson: exchanged.tvRawTokenJson
            )
            return NetdiskPollResult(
                state: .confirmed,
                message: "UC TV 原画极速令牌已授权",
                credential: mergedCredential
            )
        }

        if errno == 11003 || errorInfo.contains("未确认") {
            return NetdiskPollResult(state: .waiting, message: "等待 UC App 扫码确认 TV 极速授权…")
        }
        if errorInfo.contains("过期") || errorInfo.contains("失效") {
            return NetdiskPollResult(state: .expired, message: "UC TV 二维码已过期，请刷新重试")
        }
        return NetdiskPollResult(state: .error, message: errorInfo.isEmpty ? "UC TV 扫码授权失败" : errorInfo)
    }

    public func refreshUcTvToken(refreshToken: String, deviceId: String) async throws -> UcDualCredential {
        let cleanRefresh = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRefresh.isEmpty else {
            throw MarcoError.netdiskAuthRequired(driveKey: "uc", message: "缺少 UC TV 刷新令牌，请重新扫码授权")
        }
        let trimmedDevice = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDeviceId = trimmedDevice.isEmpty ? Self.generateUcTvDeviceId() : trimmedDevice
        guard let tokenUrl = Self.buildUcTvTokenExchangeUrl() else {
            throw MarcoError.invalidFormat("无法构造 UC TV 令牌刷新地址")
        }
        let bodyObj = Self.buildUcTvTokenRequestBody(deviceId: effectiveDeviceId, refreshToken: cleanRefresh)
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        let (tokenData, tokenResp, _) = try await sendRequestWithCookies(
            urlString: tokenUrl.absoluteString,
            method: "POST",
            headers: [
                "Accept": "application/json, text/plain, */*",
                "Content-Type": "application/json; charset=utf-8",
                "User-Agent": Self.ucTvUserAgent,
            ],
            body: bodyData
        )
        if let http = tokenResp, !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("UC TV 令牌刷新失败（HTTP \(http.statusCode)）")
        }
        return try Self.parseUcTvTokenExchangeResponse(
            data: tokenData,
            deviceId: effectiveDeviceId,
            fallbackRefreshToken: cleanRefresh
        )
    }

    // MARK: - 3. Baidu

    private func startBaiduQrSession() async throws -> NetdiskQrSession {
        let ts = nowMs()
        let sec = ts / 1000
        let gid = UUID().uuidString.uppercased()
        let urlStr = "https://passport.baidu.com/v2/api/getqrcode?lp=pc&qrloginfrom=pc&gid=\(gid)&callback=tangram_guid_\(ts)&apiver=v3&tt=\(ts)&tpl=netdisk&_=\(ts)"
        let (data, _, isolatedCookies) = try await sendRequestWithCookies(
            urlString: urlStr,
            headers: ["Referer": "https://pan.baidu.com/"]
        )
        let root = try parseJsonOrJsonpObject(data)
        let sign = stringValue(root["sign"])
        guard !sign.isEmpty else { throw MarcoError.networkFailure("获取百度网盘二维码标识失败") }
        let encodedSign = queryEncode(sign)
        let qrUrl = "https://wappass.baidu.com/wp/?qrlogin&t=\(sec)&error=0&sign=\(encodedSign)&cmd=login&lp=pc&adapter=3&qrloginfrom=pc"
        return NetdiskQrSession(driveKey: "baidu", token: sign, qrUrl: qrUrl, gid: gid, sessionCookies: isolatedCookies)
    }

    private func pollBaiduQrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        do {
            let ts = nowMs()
            let sec = ts / 1000
            let encodedSign = queryEncode(qrSession.token)
            let encodedGid = queryEncode(qrSession.gid)
            let pollUrl = "https://passport.baidu.com/channel/unicast?channel_id=\(encodedSign)&gid=\(encodedGid)&tpl=netdisk&_sdkFrom=1&callback=tangram_guid_\(ts)&apiver=v3&tt=\(ts)&_=\(ts)"
            var pollHeaders = ["Referer": "https://pan.baidu.com/"]
            let forwardedCookie = formatCookieHeader(qrSession.sessionCookies)
            if !forwardedCookie.isEmpty { pollHeaders["Cookie"] = forwardedCookie }
            let (data, _, pollCookies) = try await sendRequestWithCookies(urlString: pollUrl, headers: pollHeaders)
            let root = try parseJsonOrJsonpObject(data)
            let errno = intValue(root["errno"], defaultValue: -1)
            if errno == 1 { return NetdiskPollResult(state: .waiting, message: "等待百度网盘 App 扫码…") }
            guard errno == 0 else { return NetdiskPollResult(state: .waiting, message: "等待百度扫码响应…") }

            let channelMap: [String: Any]
            if let cvStr = root["channel_v"] as? String,
               let cvData = cvStr.data(using: .utf8),
               let parsed = (try? JSONSerialization.jsonObject(with: cvData)) as? [String: Any]
            {
                channelMap = parsed
            } else if let cvObj = root["channel_v"] as? [String: Any] {
                channelMap = cvObj
            } else {
                return NetdiskPollResult(state: .waiting, message: "等待扫码确认…")
            }

            let status = intValue(channelMap["status"], defaultValue: -1)
            if status == 1 { return NetdiskPollResult(state: .scanned, message: "已扫码，请在手机百度网盘上点击确认") }
            if status == 2 { return NetdiskPollResult(state: .expired, message: "百度二维码已过期，请刷新") }
            guard status == 0 else { return NetdiskPollResult(state: .waiting, message: "等待手机确认授权…") }

            let vTicket = stringValue(channelMap["v"])
            guard !vTicket.isEmpty else { return NetdiskPollResult(state: .error, message: "百度授权票据为空") }

            var isolatedJar = qrSession.sessionCookies
            for (k, v) in pollCookies { isolatedJar[k] = v }

            let encodedV = queryEncode(vTicket)
            let loginUrl = "https://passport.baidu.com/v3/login/main/qrbdusslogin?v=\(ts)&bduss=\(encodedV)&u=https%3A%2F%2Fpan.baidu.com%2Fdisk%2Fhome&loginVersion=v4&qrcode=1&tpl=netdisk&apiver=v3&tt=\(ts)&alg=v3&time=\(sec)&callback=bd__cbs__4wi6y6"
            var loginHeaders = ["Referer": "https://pan.baidu.com/"]
            let loginCookie = formatCookieHeader(isolatedJar)
            if !loginCookie.isEmpty { loginHeaders["Cookie"] = loginCookie }
            let (loginData, _, loginCookies) = try await sendRequestWithCookies(urlString: loginUrl, headers: loginHeaders)
            for (k, v) in loginCookies { isolatedJar[k] = v }
            if let loginJson = try? parseJsonOrJsonpObject(loginData) {
                let dataSection = (loginJson["data"] as? [String: Any]) ?? loginJson
                let sessionSection = (dataSection["session"] as? [String: Any]) ?? dataSection
                let bduss = stringValue(sessionSection["bduss"])
                let stoken = stringValue(sessionSection["stoken"])
                let ptoken = stringValue(sessionSection["ptoken"])
                if !bduss.isEmpty && isolatedJar["BDUSS"] == nil { isolatedJar["BDUSS"] = bduss }
                if !stoken.isEmpty && isolatedJar["STOKEN"] == nil { isolatedJar["STOKEN"] = stoken }
                if !ptoken.isEmpty && isolatedJar["PTOKEN"] == nil { isolatedJar["PTOKEN"] = ptoken }
            }

            // Follow multi-hop Baidu passport -> pan.baidu.com redirects to capture STOKEN across every hop.
            if isolatedJar["BDUSS"] != nil && isolatedJar["STOKEN"] == nil {
                if let (_, _, homeCookies) = try? await sendRequestWithCookies(
                    urlString: "https://pan.baidu.com/disk/home",
                    headers: ["Referer": "https://pan.baidu.com/", "Cookie": formatCookieHeader(isolatedJar)]
                ) {
                    for (k, v) in homeCookies { isolatedJar[k] = v }
                }
            }

            let credential = formatCookieHeader(isolatedJar)
            guard NetdiskSessionValidator.isUsable(driveKey: "baidu", credential: credential) else {
                return NetdiskPollResult(state: .error, message: "百度网盘登录未返回有效 BDUSS 凭据")
            }
            return NetdiskPollResult(state: .confirmed, message: "百度网盘已登录", credential: credential)
        } catch {
            return NetdiskPollResult(state: .error, message: "百度扫码轮询异常：\(error.localizedDescription)")
        }
    }

    // MARK: - 4. AliyunDrive / Alipan (Dual-Domain Auto-Fallback)

    private func startAliQrSession() async throws -> NetdiskQrSession {
        let ts = nowMs()
        var lastError: Error?

        for host in Self.aliPassportHosts {
            guard let urlStr = Self.buildAliQrGenerateUrl(host: host, timestampMs: ts) else {
                continue
            }
            let referer = Self.buildAliPassportReferer(host: host)
            do {
                let (data, resp, capturedCookies) = try await sendRequestWithCookies(
                    urlString: urlStr,
                    headers: [
                        "Accept": "application/json, text/plain, */*",
                        "Referer": referer,
                    ]
                )
                if let http = resp, !(200...299).contains(http.statusCode) {
                    lastError = MarcoError.networkFailure("阿里云盘接口返回 HTTP \(http.statusCode)")
                    continue
                }
                let root = try parseJsonObject(data)
                let content = (root["content"] as? [String: Any]) ?? root
                let inner = (content["data"] as? [String: Any]) ?? content
                let codeContent = stringValue(inner["codeContent"])
                let ck = stringValue(inner["ck"])
                let tVal = stringValue(inner["t"])
                guard !codeContent.isEmpty, !ck.isEmpty, !tVal.isEmpty else {
                    lastError = MarcoError.networkFailure("获取阿里云盘二维码参数失败")
                    continue
                }
                var cookies = capturedCookies
                cookies[Self.aliHostCookieKey] = host
                return NetdiskQrSession(
                    driveKey: "ali",
                    token: ck,
                    qrUrl: codeContent,
                    ck: ck,
                    timestampToken: tVal,
                    sessionCookies: cookies
                )
            } catch {
                lastError = error
                continue
            }
        }

        throw lastError ?? MarcoError.networkFailure("获取阿里云盘二维码参数失败")
    }

    private func pollAliQrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        let preferredHost = qrSession.sessionCookies[Self.aliHostCookieKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var candidateHosts: [String] = []
        if !preferredHost.isEmpty {
            candidateHosts.append(preferredHost)
        }
        for host in Self.aliPassportHosts where !candidateHosts.contains(host) {
            candidateHosts.append(host)
        }

        let formBody = [
            "ck=\(queryEncode(qrSession.ck))",
            "t=\(queryEncode(qrSession.timestampToken))",
            "appName=aliyun_drive",
            "appEntrance=web",
            "fromSite=52",
            "isMobile=false",
            "lang=zh_CN",
            "returnUrl=",
            "navlanguage=zh-CN",
        ].joined(separator: "&")
        let cookieHeader = formatCookieHeader(qrSession.sessionCookies)

        var lastError: Error?
        for host in candidateHosts {
            guard let pollUrl = Self.buildAliQrQueryUrl(host: host) else { continue }
            var headers = [
                "Accept": "application/json, text/plain, */*",
                "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
                "Origin": Self.buildAliPassportOrigin(host: host),
                "Referer": Self.buildAliPassportReferer(host: host),
            ]
            if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }

            do {
                let (data, resp, _) = try await sendRequestWithCookies(
                    urlString: pollUrl,
                    method: "POST",
                    headers: headers,
                    body: Data(formBody.utf8)
                )
                if let http = resp, !(200...299).contains(http.statusCode) {
                    lastError = MarcoError.networkFailure("阿里云盘轮询接口返回 HTTP \(http.statusCode)")
                    continue
                }
                let root = try parseJsonObject(data)
                let content = (root["content"] as? [String: Any]) ?? root
                let inner = (content["data"] as? [String: Any]) ?? content
                let qrStatus = stringValue(inner["qrCodeStatus"]).uppercased()

                switch qrStatus {
                case "NEW": return NetdiskPollResult(state: .waiting, message: "等待阿里云盘 App 扫码…")
                case "SCANED", "SCANNED": return NetdiskPollResult(state: .scanned, message: "已扫码，请在手机阿里云盘上点击确认")
                case "EXPIRED", "CANCELED", "CANCELLED": return NetdiskPollResult(state: .expired, message: "阿里云盘二维码已失效，请刷新")
                case "CONFIRMED":
                    let bizExtRaw = stringValue(inner["bizExt"])
                    guard let refreshToken = Self.extractAliRefreshTokenFromBizExt(bizExtRaw) else {
                        return NetdiskPollResult(state: .error, message: "解析阿里云盘授权 bizExt 失败")
                    }
                    let credential = "ali_token=\(refreshToken)"
                    guard NetdiskSessionValidator.isUsable(driveKey: "ali", credential: credential) else {
                        return NetdiskPollResult(state: .error, message: "阿里云盘返回的 refreshToken 格式无效")
                    }
                    return NetdiskPollResult(state: .confirmed, message: "阿里云盘已登录", credential: credential)
                default:
                    return NetdiskPollResult(state: .waiting, message: "等待阿里云盘扫码状态…")
                }
            } catch {
                lastError = error
                continue
            }
        }

        let desc = lastError?.localizedDescription ?? "网络连接失败"
        return NetdiskPollResult(state: .error, message: "阿里云盘轮询异常：\(desc)")
    }

    // MARK: - 5. 115 Cloud Drive

    private func start115QrSession() async throws -> NetdiskQrSession {
        let (data, _, cookies) = try await sendRequestWithCookies(
            urlString: "https://qrcodeapi.115.com/api/1.0/web/1.0/token",
            headers: ["Accept": "application/json, text/plain, */*", "Referer": "https://115.com/"]
        )
        let root = try parseJsonObject(data)
        let inner = (root["data"] as? [String: Any]) ?? root
        let uid = stringValue(inner["uid"])
        let timeStr = stringValue(inner["time"])
        let sign = stringValue(inner["sign"])
        let qrcode = stringValue(inner["qrcode"])
        guard !uid.isEmpty, !timeStr.isEmpty, !sign.isEmpty else {
            throw MarcoError.networkFailure("获取 115 网盘扫码令牌失败")
        }
        let qrUrl = !qrcode.isEmpty ? qrcode : "https://115.com/scan/dg-\(queryEncode(uid))"
        return NetdiskQrSession(
            driveKey: "115",
            token: uid,
            qrUrl: qrUrl,
            timestampToken: timeStr,
            sign: sign,
            sessionCookies: cookies
        )
    }

    private func poll115QrSession(_ qrSession: NetdiskQrSession) async -> NetdiskPollResult {
        do {
            let pollUrl = "https://qrcodeapi.115.com/get/status/?uid=\(queryEncode(qrSession.token))&time=\(queryEncode(qrSession.timestampToken))&sign=\(queryEncode(qrSession.sign))&_=\(nowMs())"
            var pollHeaders = ["Accept": "application/json, text/plain, */*", "Referer": "https://115.com/"]
            let forwardedCookie = formatCookieHeader(qrSession.sessionCookies)
            if !forwardedCookie.isEmpty { pollHeaders["Cookie"] = forwardedCookie }
            let (data, _, pollCookies) = try await sendRequestWithCookies(
                urlString: pollUrl,
                headers: pollHeaders
            )
            let root = try parseJsonObject(data)
            let inner = (root["data"] as? [String: Any]) ?? root
            let status = intValue(inner["status"], defaultValue: -1)
            if status == 0 { return NetdiskPollResult(state: .waiting, message: "等待 115 生活 App 扫码…") }
            if status == 1 { return NetdiskPollResult(state: .scanned, message: "已扫码，请在手机 115 App 确认登录") }
            if status == -1 || status == -2 { return NetdiskPollResult(state: .expired, message: "115 二维码已过期，请刷新") }
            guard status == 2 else { return NetdiskPollResult(state: .waiting, message: "等待 115 扫码状态…") }

            var jar = qrSession.sessionCookies
            for (k, v) in pollCookies { jar[k] = v }

            let formBody = "account=\(queryEncode(qrSession.token))&app=web"
            var loginHeaders = [
                "Accept": "application/json, text/plain, */*",
                "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
                "Referer": "https://115.com/",
            ]
            let loginCookie = formatCookieHeader(jar)
            if !loginCookie.isEmpty { loginHeaders["Cookie"] = loginCookie }
            let (loginData, _, loginCookies) = try await sendRequestWithCookies(
                urlString: "https://passportapi.115.com/app/1.0/web/1.0/login/qrcode",
                method: "POST",
                headers: loginHeaders,
                body: Data(formBody.utf8)
            )
            for (k, v) in loginCookies { jar[k] = v }
            if let loginJson = try? parseJsonObject(loginData),
               let lData = loginJson["data"] as? [String: Any],
               let cookieObj = lData["cookie"] as? [String: Any]
            {
                for (k, v) in cookieObj {
                    let s = stringValue(v)
                    if !s.isEmpty { jar[k] = s }
                }
            }
            let credential = formatCookieHeader(jar)
            guard NetdiskSessionValidator.isUsable(driveKey: "115", credential: credential) else {
                return NetdiskPollResult(state: .error, message: "115 登录未返回有效 UID/CID/SEID 会话 Cookie")
            }
            return NetdiskPollResult(state: .confirmed, message: "115 网盘已登录", credential: credential)
        } catch {
            return NetdiskPollResult(state: .error, message: "115 扫码轮询异常：\(error.localizedDescription)")
        }
    }

    public static func decodeAliBizExtBytes(_ rawBytes: Data) -> String {
        if let utf8 = String(data: rawBytes, encoding: .utf8) {
            return utf8
        }
        let bytes = [UInt8](rawBytes)
        var asciiSafe: [UInt8] = []
        asciiSafe.reserveCapacity(bytes.count)
        var idx = 0
        while idx < bytes.count {
            let b0 = bytes[idx]
            if b0 < 0x80 {
                asciiSafe.append(b0)
                idx += 1
            } else if b0 >= 0x81 && b0 <= 0xFE && idx + 1 < bytes.count {
                let b1 = bytes[idx + 1]
                if b1 >= 0x40 && b1 <= 0xFE && b1 != 0x7F {
                    asciiSafe.append(0x3F)
                    idx += 2
                    continue
                }
                asciiSafe.append(0x3F)
                idx += 1
            } else {
                asciiSafe.append(0x3F)
                idx += 1
            }
        }
        return String(decoding: asciiSafe, as: UTF8.self)
    }

    public static func extractAliRefreshTokenFromBizExt(_ bizExtBase64: String) -> String? {
        var b64 = bizExtBase64.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard !b64.isEmpty else { return nil }
        while b64.count % 4 != 0 { b64.append("=") }
        guard let rawBytes = Data(base64Encoded: b64), !rawBytes.isEmpty else { return nil }

        let decodedString = decodeAliBizExtBytes(rawBytes)

        if let jsonData = decodedString.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any]
        {
            let pds = (obj["pds_login_result"] as? [String: Any]) ?? obj
            let token = ((pds["refreshToken"] as? String) ?? (pds["refresh_token"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty { return token }
        }

        if let regex = try? NSRegularExpression(pattern: #""refresh_?[tT]oken"\s*:\s*"([^"]+)""#),
           let match = regex.firstMatch(in: decodedString, range: NSRange(decodedString.startIndex..., in: decodedString)),
           let range = Range(match.range(at: 1), in: decodedString)
        {
            return String(decodedString[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func staticQueryEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func staticComponentEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":/?#[]@!$&'()*+,;=")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    // MARK: - Internal Transport & Parsing Helpers

    private func sendRequestWithCookies(
        urlString: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse?, [String: String]) {
        guard let url = URL(string: urlString) else {
            throw MarcoError.invalidFormat("无效的网盘接口地址")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = method
        req.httpShouldHandleCookies = false
        req.setValue(Self.desktopChromeUA, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        let result = try await performRequestWithCapturedCookies(req)
        return (result.data, result.response, result.capturedCookies)
    }

    private func parseJsonObject(_ data: Data) throws -> [String: Any] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MarcoError.invalidFormat("网盘服务响应不是有效的 JSON 对象")
        }
        return obj
    }

    private func parseJsonOrJsonpObject(_ data: Data) throws -> [String: Any] {
        var text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.hasPrefix("{"),
           let openParen = text.firstIndex(of: "("),
           let closeParen = text.lastIndex(of: ")"),
           openParen < closeParen
        {
            text = String(text[text.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw MarcoError.invalidFormat("网盘 JSONP 响应格式无效")
        }
        return obj
    }

    public static func extractSetCookies(from response: HTTPURLResponse?, for fallbackUrl: URL) -> [String: String] {
        guard let response = response else { return [:] }
        var out: [String: String] = [:]
        var stringHeaders: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            stringHeaders[String(describing: k)] = String(describing: v)
        }
        let targetUrl = response.url ?? fallbackUrl
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: targetUrl) {
            if !cookie.name.isEmpty && !cookie.value.isEmpty { out[cookie.name] = cookie.value }
        }
        for (k, v) in stringHeaders where k.lowercased() == "set-cookie" {
            let attrNames: Set<String> = [
                "path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "version", "priority",
            ]
            for segment in v.components(separatedBy: CharacterSet(charactersIn: ";\n")) {
                let piece = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = piece.firstIndex(of: "=") else { continue }
                let rawName = String(piece[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanName: String
                if let commaIdx = rawName.lastIndex(of: ",") {
                    cleanName = String(rawName[rawName.index(after: commaIdx)...]).trimmingCharacters(in: .whitespaces)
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

    public static func formatCookieHeader(_ cookies: [String: String]) -> String {
        let filtered = cookies.filter { !$0.key.hasPrefix("__marco_") && !$0.value.isEmpty }
        let priorityOrder = ["__pus", "__puus", "BDUSS", "BDUSS_BFESS", "STOKEN", "PTOKEN", "UID", "CID", "SEID", "KID"]
        var orderedKeys: [String] = []
        for p in priorityOrder where filtered[p] != nil { orderedKeys.append(p) }
        for k in filtered.keys.sorted() where !orderedKeys.contains(k) { orderedKeys.append(k) }
        return orderedKeys.compactMap { k in
            guard let v = filtered[k], !v.isEmpty else { return nil }
            return "\(k)=\(v)"
        }.joined(separator: "; ")
    }

    private func formatCookieHeader(_ cookies: [String: String]) -> String {
        Self.formatCookieHeader(cookies)
    }

    private func queryEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func intValue(_ any: Any?, defaultValue: Int = -1) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let parsed = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return parsed }
        return defaultValue
    }

    private func stringValue(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }
}
