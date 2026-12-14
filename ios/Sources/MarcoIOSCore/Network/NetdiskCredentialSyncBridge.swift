// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

public struct VirtualLocalConfigPayload: Equatable, Sendable {
    public let data: Data
    public let contentType: String
    public let virtualPath: String

    public init(data: Data, contentType: String, virtualPath: String) {
        self.data = data
        self.contentType = contentType
        self.virtualPath = virtualPath
    }
}

public struct NetdiskSyncAuditReport: Equatable, Sendable {
    public let loggedInDriveCount: Int
    public let loggedInDriveKeys: [String]
    public let matchedSiteCount: Int
    public let syncedFileCount: Int
    public let timestamp: Int64

    public init(
        loggedInDriveCount: Int,
        loggedInDriveKeys: [String],
        matchedSiteCount: Int,
        syncedFileCount: Int,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.loggedInDriveCount = loggedInDriveCount
        self.loggedInDriveKeys = loggedInDriveKeys
        self.matchedSiteCount = matchedSiteCount
        self.syncedFileCount = syncedFileCount
        self.timestamp = timestamp
    }
}

/// Bridges logged-in Keychain credentials across all 11 mainstream netdisk providers into:
/// 1) Virtual TVBox local config URLs (`http(s)://127.0.0.1:9978/file/...`, `http(s)://localhost:9978/file/...`, `clan://localhost/...`),
/// 2) Combined multi-drive config JSON payloads (`token.json`, `tokentemplate.json`, `wexfnwconfig.json`, `config_center.json`, etc.), and
/// 3) Lossless non-private `CmsSite.ext` credential injection (JSON objects, `base64://` / raw Base64 JSON, `{{...}}` placeholders, and pipe-delimited `token|domain` refs).
public enum NetdiskCredentialSyncBridge {
    private static let combinedJsonFileNames: Set<String> = [
        "token.json",
        "tokentemplate.json",
        "tokenm.json",
        "config.json",
        "wexfnwconfig.json",
        "config_center.json",
        "pan_config.json",
        "netdisk.json",
        "pan.json",
        "cloud.json",
    ]

    private static let orderTextFileNames: Set<String> = [
        "pan_order.txt",
        "panorder.txt",
        "drive_order.txt",
    ]

    private static let remoteConfigTemplateFileNames: Set<String> = [
        "tokenm.json",
        "token.json",
        "tokentemplate.json",
        "wexfnwconfig.json",
        "config_center.json",
    ]

    private static let singleDriveFileMap: [String: String] = [
        // AliyunDrive
        "ali_token.txt": "ali",
        "alitoken.txt": "ali",
        "token.txt": "ali",
        "open_token.txt": "ali",
        "ali_open_token.txt": "ali",
        "aliyundrive_token.txt": "ali",
        "alipan_token.txt": "ali",
        "ali.txt": "ali",
        // Quark
        "quark_cookie.txt": "quark",
        "quarkcookie.txt": "quark",
        "quark_token.txt": "quark",
        "quark.txt": "quark",
        "qk_cookie.txt": "quark",
        "cookie.txt": "quark",
        // UC
        "uc_cookie.txt": "uc",
        "uccookie.txt": "uc",
        "uc.txt": "uc",
        "uc_token.txt": "uc",
        "uc_ut.txt": "uc",
        // Baidu
        "baidu_cookie.txt": "baidu",
        "baiducookie.txt": "baidu",
        "baidu_token.txt": "baidu",
        "baidu.txt": "baidu",
        "bd_cookie.txt": "baidu",
        // 115
        "115_cookie.txt": "115",
        "cookie115.txt": "115",
        "115_token.txt": "115",
        "115.txt": "115",
        "pan115_cookie.txt": "115",
        "drive115_cookie.txt": "115",
        // Xunlei
        "xunlei_cookie.txt": "xunlei",
        "xl_cookie.txt": "xunlei",
        "xunlei_token.txt": "xunlei",
        "xl_token.txt": "xunlei",
        "thunder_cookie.txt": "xunlei",
        "thunder_token.txt": "xunlei",
        "xunlei.txt": "xunlei",
        // Guangya
        "guangya_cookie.txt": "guangya",
        "gy_cookie.txt": "guangya",
        "guangya_token.txt": "guangya",
        "gy_token.txt": "guangya",
        "guangya.txt": "guangya",
        // Tianyi (189)
        "189_cookie.txt": "tianyi",
        "tianyi_cookie.txt": "tianyi",
        "ty_cookie.txt": "tianyi",
        "ty_token.txt": "tianyi",
        "cloud189_cookie.txt": "tianyi",
        "189_token.txt": "tianyi",
        "tianyi_token.txt": "tianyi",
        "tianyi.txt": "tianyi",
        "189.txt": "tianyi",
        // Yidong (139)
        "139_cookie.txt": "yidong",
        "yidong_cookie.txt": "yidong",
        "yd_cookie.txt": "yidong",
        "yd_token.txt": "yidong",
        "caiyun_cookie.txt": "yidong",
        "caiyun_token.txt": "yidong",
        "yun139_cookie.txt": "yidong",
        "mcloud_cookie.txt": "yidong",
        "139_token.txt": "yidong",
        "yidong_token.txt": "yidong",
        "yidong.txt": "yidong",
        "139.txt": "yidong",
        // 123Pan
        "123_cookie.txt": "pan123",
        "pan123_cookie.txt": "pan123",
        "123pan_cookie.txt": "pan123",
        "pan123_token.txt": "pan123",
        "123_token.txt": "pan123",
        "123pan_token.txt": "pan123",
        "pan123.txt": "pan123",
        "123.txt": "pan123",
        // PikPak
        "pikpak_token.txt": "pikpak",
        "pikpak_cookie.txt": "pikpak",
        "mypikpak_token.txt": "pikpak",
        "pikpak.txt": "pikpak",
    ]

    /// Explicit drive-specific JSON credential keys (always eligible for lossless sync when that drive is logged in).
    /// Looked up via lowercased key name, covering snake_case and camelCase variants across PG / FTY / OK / WEX / T4.
    private static let explicitJsonKeyToDrive: [String: String] = [
        // AliyunDrive
        "ali_token": "ali",
        "alitoken": "ali",
        "ali_cookie": "ali",
        "alicookie": "ali",
        "open_token": "ali",
        "opentoken": "ali",
        "ali_open_token": "ali",
        "aliopentoken": "ali",
        "ali_refresh_token": "ali",
        "alirefreshtoken": "ali",
        "refresh_token": "ali",
        "refreshtoken": "ali",
        "aliyun_token": "ali",
        "aliyuntoken": "ali",
        "aliyundrive_token": "ali",
        "aliyundrivetoken": "ali",
        "alipan_token": "ali",
        "alipantoken": "ali",
        // Quark
        "quark_cookie": "quark",
        "quarkcookie": "quark",
        "quark_token": "quark",
        "quarktoken": "quark",
        "qk_cookie": "quark",
        "qkcookie": "quark",
        "qk_token": "quark",
        "qktoken": "quark",
        "kuake_cookie": "quark",
        "kuakecookie": "quark",
        // UC
        "uc_cookie": "uc",
        "uccookie": "uc",
        "uc_token": "uc",
        "uctoken": "uc",
        "uc_ut": "uc",
        "ucut": "uc",
        "wex_ucpan_token": "uc",
        "wex_ucpan_device_id": "uc",
        "uc_refresh_token": "uc",
        "uc_tv_token": "uc",
        // Baidu
        "baidu_cookie": "baidu",
        "baiducookie": "baidu",
        "bd_cookie": "baidu",
        "bdcookie": "baidu",
        "baidu_token": "baidu",
        "baidutoken": "baidu",
        "bduss": "baidu",
        // 115
        "115_cookie": "115",
        "cookie115": "115",
        "cookie_115": "115",
        "115_token": "115",
        "token115": "115",
        "token_115": "115",
        "pan115_cookie": "115",
        "pan115cookie": "115",
        "pan115_token": "115",
        "pan115token": "115",
        "drive115_cookie": "115",
        "drive115cookie": "115",
        "drive115_token": "115",
        "drive115token": "115",
        // Xunlei
        "xunlei_cookie": "xunlei",
        "xunleicookie": "xunlei",
        "xunlei_token": "xunlei",
        "xunleitoken": "xunlei",
        "xl_cookie": "xunlei",
        "xlcookie": "xunlei",
        "xl_token": "xunlei",
        "xltoken": "xunlei",
        "thunder_cookie": "xunlei",
        "thundercookie": "xunlei",
        "thunder_token": "xunlei",
        "thundertoken": "xunlei",
        // Guangya
        "guangya_cookie": "guangya",
        "guangyacookie": "guangya",
        "guangya_token": "guangya",
        "guangyatoken": "guangya",
        "gy_cookie": "guangya",
        "gycookie": "guangya",
        "gy_token": "guangya",
        "gytoken": "guangya",
        // Tianyi (189)
        "ty_cookie": "tianyi",
        "tycookie": "tianyi",
        "ty_token": "tianyi",
        "tytoken": "tianyi",
        "tianyi_cookie": "tianyi",
        "tianyicookie": "tianyi",
        "tianyi_token": "tianyi",
        "tianyitoken": "tianyi",
        "cloud189_cookie": "tianyi",
        "cloud189cookie": "tianyi",
        "cloud189_token": "tianyi",
        "cloud189token": "tianyi",
        "189_cookie": "tianyi",
        "189cookie": "tianyi",
        "cookie189": "tianyi",
        "189_token": "tianyi",
        "189token": "tianyi",
        "token189": "tianyi",
        // Yidong (139)
        "yd_cookie": "yidong",
        "ydcookie": "yidong",
        "yd_token": "yidong",
        "ydtoken": "yidong",
        "yidong_cookie": "yidong",
        "yidongcookie": "yidong",
        "yidong_token": "yidong",
        "yidongtoken": "yidong",
        "139_cookie": "yidong",
        "139cookie": "yidong",
        "cookie139": "yidong",
        "139_token": "yidong",
        "139token": "yidong",
        "token139": "yidong",
        "yun139_cookie": "yidong",
        "yun139cookie": "yidong",
        "yun139_token": "yidong",
        "yun139token": "yidong",
        "mcloud_cookie": "yidong",
        "mcloudcookie": "yidong",
        "mcloud_token": "yidong",
        "mcloudtoken": "yidong",
        "caiyun_cookie": "yidong",
        "caiyuncookie": "yidong",
        "caiyun_token": "yidong",
        "caiyuntoken": "yidong",
        // 123Pan
        "pan123_cookie": "pan123",
        "pan123cookie": "pan123",
        "pan123_token": "pan123",
        "pan123token": "pan123",
        "123_cookie": "pan123",
        "123cookie": "pan123",
        "cookie123": "pan123",
        "123_token": "pan123",
        "123token": "pan123",
        "token123": "pan123",
        "123pan_cookie": "pan123",
        "123pancookie": "pan123",
        "123pan_token": "pan123",
        "123pantoken": "pan123",
        // PikPak
        "pikpak_token": "pikpak",
        "pikpaktoken": "pikpak",
        "pikpak_cookie": "pikpak",
        "pikpakcookie": "pikpak",
        "mypikpak_token": "pikpak",
        "mypikpaktoken": "pikpak",
        "mypikpak_cookie": "pikpak",
        "mypikpakcookie": "pikpak",
        "pikpak_refresh_token": "pikpak",
        "pikpakrefreshtoken": "pikpak",
    ]

    /// Generic JSON credential keys that should only be replaced when empty, placeholder, virtual URL, or already a drive token/cookie.
    private static let genericJsonKeyToDrive: [String: String] = [
        "token": "ali",
        "cookie": "quark",
        "ali": "ali",
        "aliyun": "ali",
        "alipan": "ali",
        "aliyundrive": "ali",
        "quark": "quark",
        "uc": "uc",
        "baidu": "baidu",
        "115": "115",
        "xunlei": "xunlei",
        "thunder": "xunlei",
        "guangya": "guangya",
        "tianyi": "tianyi",
        "189": "tianyi",
        "yidong": "yidong",
        "139": "yidong",
        "caiyun": "yidong",
        "pan123": "pan123",
        "123": "pan123",
        "123pan": "pan123",
        "pikpak": "pikpak",
        "mypikpak": "pikpak",
    ]

    private static let placeholderTokenToDrive: [String: String] = [
        "ali_token": "ali",
        "alitoken": "ali",
        "open_token": "ali",
        "ali_open_token": "ali",
        "ali_refresh_token": "ali",
        "ali": "ali",
        "token": "ali",
        "quark_cookie": "quark",
        "quarkcookie": "quark",
        "quark_token": "quark",
        "qk_cookie": "quark",
        "quark": "quark",
        "cookie": "quark",
        "uc_cookie": "uc",
        "uccookie": "uc",
        "uc_token": "uc",
        "uc_ut": "uc",
        "wex_ucpan_token": "uc",
        "wex_ucpan_device_id": "uc",
        "uc_refresh_token": "uc",
        "uc_tv_token": "uc",
        "uc": "uc",
        "baidu_cookie": "baidu",
        "baiducookie": "baidu",
        "baidu_token": "baidu",
        "bd_cookie": "baidu",
        "baidu": "baidu",
        "115_cookie": "115",
        "cookie115": "115",
        "115_token": "115",
        "pan115_cookie": "115",
        "115": "115",
        "xunlei_cookie": "xunlei",
        "xunleicookie": "xunlei",
        "xl_cookie": "xunlei",
        "xunlei_token": "xunlei",
        "thunder_cookie": "xunlei",
        "thunder_token": "xunlei",
        "xunlei": "xunlei",
        "guangya_cookie": "guangya",
        "guangyacookie": "guangya",
        "gy_cookie": "guangya",
        "guangya_token": "guangya",
        "guangya": "guangya",
        "tianyi_cookie": "tianyi",
        "tianyicookie": "tianyi",
        "tianyi_token": "tianyi",
        "ty_cookie": "tianyi",
        "ty_token": "tianyi",
        "189_cookie": "tianyi",
        "189_token": "tianyi",
        "cloud189_cookie": "tianyi",
        "tianyi": "tianyi",
        "189": "tianyi",
        "yidong_cookie": "yidong",
        "yidongcookie": "yidong",
        "yidong_token": "yidong",
        "yd_cookie": "yidong",
        "yd_token": "yidong",
        "139_cookie": "yidong",
        "139_token": "yidong",
        "yun139_cookie": "yidong",
        "mcloud_cookie": "yidong",
        "caiyun_cookie": "yidong",
        "caiyun_token": "yidong",
        "yidong": "yidong",
        "139": "yidong",
        "pan123_cookie": "pan123",
        "pan123cookie": "pan123",
        "123_cookie": "pan123",
        "123pan_cookie": "pan123",
        "pan123_token": "pan123",
        "123_token": "pan123",
        "pan123": "pan123",
        "123": "pan123",
        "pikpak_token": "pikpak",
        "pikpaktoken": "pikpak",
        "pikpak_cookie": "pikpak",
        "mypikpak_token": "pikpak",
        "pikpak_refresh_token": "pikpak",
        "pikpak": "pikpak",
    ]

    private static let templatePlaceholderRegex = try! NSRegularExpression(
        pattern: #"\{\{\s*([A-Za-z0-9_]+)\s*\}\}"#,
        options: []
    )

    private static let shortTokenBoundaryRegex = try! NSRegularExpression(
        pattern: #"(?:^|[^a-z])(?:uc|ali)(?:[^a-z]|$)"#,
        options: [.caseInsensitive]
    )

    // MARK: - 1. Virtual Local Config URL Detection & Serving

    public static func isVirtualLocalConfigUrl(_ urlString: String) -> Bool {
        let lower = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return lower.hasPrefix("http://127.0.0.1:9978/file/")
            || lower.hasPrefix("https://127.0.0.1:9978/file/")
            || lower.hasPrefix("http://localhost:9978/file/")
            || lower.hasPrefix("https://localhost:9978/file/")
            || lower.hasPrefix("clan://localhost/")
    }

    public static func isRemoteNetdiskConfigUrl(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
              !isVirtualLocalConfigUrl(trimmed)
        else {
            return false
        }
        let fileName = normalizedPathFileName(from: trimmed)
        return remoteConfigTemplateFileNames.contains(fileName)
    }

    public static func isCompoundConfigReferenceUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("{"),
              !trimmed.contains("}"),
              !trimmed.contains(" "),
              !trimmed.contains("\n"),
              !trimmed.contains("\r")
        else {
            return false
        }
        if singleDriveTarget(forVirtualUrl: trimmed) != nil || isOrderVirtualUrl(trimmed) {
            return false
        }
        if isVirtualLocalConfigUrl(trimmed) {
            return true
        }
        if isRemoteNetdiskConfigUrl(trimmed) {
            return true
        }
        let lower = trimmed.lowercased()
        let isRelativeOrPathRef = lower.hasPrefix("./")
            || lower.hasPrefix("../")
            || lower.hasPrefix("/")
            || lower.hasPrefix("file://")
            || lower.contains("/")
            || remoteConfigTemplateFileNames.contains(lower)
        guard isRelativeOrPathRef else { return false }
        let fileName = normalizedPathFileName(from: trimmed)
        return remoteConfigTemplateFileNames.contains(fileName)
    }

    public static func overlayRemoteConfigData(
        _ data: Data,
        urlString: String,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) -> Data {
        if isPrivate && !storage.isPrivateSpaceActive {
            return data
        }
        guard isRemoteNetdiskConfigUrl(urlString) else {
            return data
        }
        let creds = activeCredentialMap(isPrivate: isPrivate, storage: storage)
        guard !creds.isEmpty else {
            return data
        }
        let decodedText = ConfigDecoder.decodeText(data)
        let stripped = ConfigDecoder.stripJsonComments(decodedText)
        guard let strippedData = stripped.data(using: .utf8),
              let jsonObj = (try? JSONSerialization.jsonObject(with: strippedData)) as? [String: Any]
        else {
            return data
        }
        var (merged, _) = injectIntoJsonObject(jsonObj, creds: creds, isPrivate: isPrivate, storage: storage)
        _ = overlayAllLoggedInDriveFields(
            into: &merged,
            creds: creds,
            isPrivate: isPrivate,
            storage: storage,
            includeGenericFallbacks: true
        )
        guard JSONSerialization.isValidJSONObject(merged),
              let serialized = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys])
        else {
            return data
        }
        return serialized
    }

    public static func activeCredentialMap(
        isPrivate: Bool,
        storage: IOSStorageManager = .shared
    ) -> [String: String] {
        var out: [String: String] = [:]
        for provider in NetdiskProvider.defaultOrder {
            let raw = storage.netdiskCredential(for: provider.rawValue, isPrivate: isPrivate)
            guard !raw.isEmpty else { continue }
            let clean = NetdiskSessionValidator.extractCleanCredential(driveKey: provider.rawValue, credential: raw)
            if !clean.isEmpty {
                out[provider.rawValue] = clean
            }
        }
        return out
    }

    public static func activeCredentialMap(storage: IOSStorageManager = .shared) -> [String: String] {
        activeCredentialMap(isPrivate: storage.isPrivateSpaceActive, storage: storage)
    }

    /// Extracts structured UC netdisk credential fields (`cookie`, `token`, `refreshToken`, `ut`)
    /// from JSON wrappers or `k=v` cookie/field strings, falling back cleanly to `cookie` or `""`.
    public static func extractUcCredentialFields(
        _ raw: String
    ) -> (cookie: String, token: String, refreshToken: String, ut: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "", "", "") }

        func cleanScalar(_ val: String?) -> String {
            let s = (val ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty || (s.hasPrefix("{") && s.hasSuffix("}")) {
                return ""
            }
            return s
        }

        func parseKvFields(from text: String) -> (token: String, refreshToken: String, ut: String) {
            var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.lowercased().hasPrefix("cookie:") {
                cleaned = String(cleaned.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let separators: CharacterSet = (cleaned.contains(";") || cleaned.contains("\n") || cleaned.contains("\r"))
                ? CharacterSet(charactersIn: ";\r\n")
                : CharacterSet(charactersIn: "&;\r\n")
            var tok = ""
            var rt = ""
            var ut = ""
            for part in cleaned.components(separatedBy: separators) {
                let seg = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = seg.firstIndex(of: "=") else { continue }
                let k = String(seg[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let v = cleanScalar(String(seg[seg.index(after: eq)...]))
                guard !v.isEmpty else { continue }
                switch k {
                case "token", "uc_token", "uctoken", "access_token", "accesstoken":
                    if tok.isEmpty { tok = v }
                case "refreshtoken", "refresh_token", "uc_refresh_token":
                    if rt.isEmpty { rt = v }
                case "ut", "uc_ut", "ucut":
                    if ut.isEmpty { ut = v }
                default:
                    break
                }
            }
            return (tok, rt, ut)
        }

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            func jsonStr(_ keys: [String]) -> String {
                for key in keys {
                    if let s = json[key] as? String {
                        let cleaned = cleanScalar(s)
                        if !cleaned.isEmpty { return cleaned }
                    }
                }
                for key in keys {
                    let lk = key.lowercased()
                    for (jk, jv) in json where jk.lowercased() == lk {
                        if let s = jv as? String {
                            let cleaned = cleanScalar(s)
                            if !cleaned.isEmpty { return cleaned }
                        }
                    }
                }
                return ""
            }

            var cookie = jsonStr(["cookie", "uc_cookie", "ucCookie"])
            var token = jsonStr(["token", "uc_token", "ucToken", "access_token", "accessToken"])
            var refreshToken = jsonStr(["refreshToken", "refresh_token", "uc_refresh_token"])
            var ut = jsonStr(["ut", "uc_ut", "ucUt"])
            if !cookie.isEmpty {
                cookie = NetdiskSessionValidator.extractCleanCredential(driveKey: "uc", credential: cookie)
                let kv = parseKvFields(from: cookie)
                if token.isEmpty { token = kv.token }
                if refreshToken.isEmpty { refreshToken = kv.refreshToken }
                if ut.isEmpty { ut = kv.ut }
            }
            if cookie.isEmpty {
                cookie = !token.isEmpty ? token : (!refreshToken.isEmpty ? refreshToken : ut)
            }
            if token.isEmpty {
                token = cookie
            }
            return (cookie, token, refreshToken, ut)
        }

        var cookie = NetdiskSessionValidator.extractCleanCredential(driveKey: "uc", credential: trimmed)
        if cookie.hasPrefix("{") && cookie.hasSuffix("}") {
            cookie = ""
        }
        let kv = parseKvFields(from: cookie.isEmpty ? trimmed : cookie)
        let token = kv.token.isEmpty ? cookie : kv.token
        return (cookie, token, kv.refreshToken, kv.ut)
    }

    /// Extracts full UC dual-credential sync fields (`cookie`, `token`, `refreshToken`, `accessToken`,
    /// `deviceId`, `rawTvToken`, `ut`) delegating directly to `NetdiskService.parseUcDualCredential`.
    public static func extractUcDualSyncFields(
        _ raw: String
    ) -> (cookie: String, token: String, refreshToken: String, accessToken: String, deviceId: String, rawTvToken: String, ut: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "", "", "", "", "", "") }

        let dual = NetdiskService.parseUcDualCredential(trimmed)
        let legacy = extractUcCredentialFields(trimmed)

        let pcCookie: String = {
            if dual.hasPcCookie { return dual.pcCookie }
            if !dual.hasTvToken && !legacy.cookie.isEmpty && legacy.cookie.contains("=") {
                return legacy.cookie
            }
            return ""
        }()
        let accessToken = dual.tvAccessToken
        let refreshToken = !dual.tvRefreshToken.isEmpty ? dual.tvRefreshToken : legacy.refreshToken
        let deviceId = dual.tvDeviceId
        let rawTvToken = dual.tvRawTokenJson
        let ut = legacy.ut

        let explicitLegacyToken: String = {
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
                  let data = trimmed.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { return "" }
            for key in ["token", "uc_token", "ucToken"] {
                if let val = obj[key] as? String {
                    let clean = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { return clean }
                }
            }
            return ""
        }()

        let token: String = {
            if !explicitLegacyToken.isEmpty && explicitLegacyToken != pcCookie { return explicitLegacyToken }
            if !refreshToken.isEmpty { return refreshToken }
            if !accessToken.isEmpty { return accessToken }
            if !legacy.token.isEmpty && legacy.token != legacy.cookie { return legacy.token }
            return pcCookie
        }()

        return (pcCookie, token, refreshToken, accessToken, deviceId, rawTvToken, ut)
    }

    private static func ucWexPanToken(
        from ucDual: (cookie: String, token: String, refreshToken: String, accessToken: String, deviceId: String, rawTvToken: String, ut: String)
    ) -> String {
        if !ucDual.rawTvToken.isEmpty { return ucDual.rawTvToken }
        if !ucDual.refreshToken.isEmpty { return ucDual.refreshToken }
        return ucDual.accessToken
    }

    private static func ucFieldValue(
        forLowerKey lowerKey: String,
        ucDual: (cookie: String, token: String, refreshToken: String, accessToken: String, deviceId: String, rawTvToken: String, ut: String)
    ) -> String {
        switch lowerKey {
        case "wex_ucpan_device_id":
            return ucDual.deviceId
        case "wex_ucpan_token", "uc_tv_token":
            return ucWexPanToken(from: ucDual)
        case "uc_refresh_token":
            return ucDual.refreshToken
        case "uc_token", "uctoken":
            return ucDual.token
        case "uc_ut", "ucut":
            return ucDual.ut.isEmpty ? ucDual.cookie : ucDual.ut
        case "uc_cookie", "uccookie":
            return ucDual.cookie
        default:
            return !ucDual.cookie.isEmpty ? ucDual.cookie : ucDual.token
        }
    }

    public static func buildCombinedConfigObject(storage: IOSStorageManager = .shared) -> [String: Any] {
        buildCombinedConfigObject(isPrivate: storage.isPrivateSpaceActive, storage: storage)
    }

    public static func buildCombinedConfigObject(
        isPrivate: Bool,
        storage: IOSStorageManager = .shared
    ) -> [String: Any] {
        let creds = activeCredentialMap(isPrivate: isPrivate, storage: storage)
        let ali = creds["ali"] ?? ""
        let quark = creds["quark"] ?? ""
        let uc = creds["uc"] ?? ""
        let baidu = creds["baidu"] ?? ""
        let d115 = creds["115"] ?? ""
        let xunlei = creds["xunlei"] ?? ""
        let guangya = creds["guangya"] ?? ""
        let tianyi = creds["tianyi"] ?? ""
        let yidong = creds["yidong"] ?? ""
        let pan123 = creds["pan123"] ?? ""
        let pikpak = creds["pikpak"] ?? ""

        let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivate)
        let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? uc : rawUcStored)
        let ucCookie = ucDual.cookie
        let ucToken = ucDual.token.isEmpty ? ucCookie : ucDual.token
        let ucRefreshToken = ucDual.refreshToken
        let ucAccessToken = ucDual.accessToken
        let ucDeviceId = ucDual.deviceId
        let ucWexToken = ucWexPanToken(from: ucDual)
        let ucUt = ucDual.ut

        let order = normalizedDriveOrder(isPrivate: isPrivate, storage: storage)

        var panDict: [String: [String: String]] = [:]
        for provider in NetdiskProvider.defaultOrder {
            let val = creds[provider.rawValue] ?? ""
            panDict[provider.rawValue] = [
                "cookie": val,
                "token": val,
            ]
        }
        // Full 9-key CatVodSpiderios `pan.*` schema alongside existing canonical and alias keys
        panDict["quark"] = ["cookie": quark, "token": quark]
        panDict["uc"] = [
            "cookie": ucCookie,
            "token": ucToken,
            "refreshToken": ucRefreshToken,
            "accessToken": ucAccessToken,
            "deviceId": ucDeviceId,
            "ut": ucUt,
        ]
        panDict["baidu"] = ["cookie": baidu, "token": baidu]
        panDict["115"] = ["cookie": d115, "token": d115]
        panDict["pan115"] = ["cookie": d115, "token": d115]
        panDict["pan123"] = ["cookie": pan123, "token": pan123, "auth": pan123]
        panDict["pan189"] = ["cookie": tianyi, "token": tianyi]
        panDict["new139"] = ["cookie": yidong, "token": yidong, "session": yidong]
        panDict["guangya"] = ["cookie": guangya, "token": guangya]
        panDict["thunder"] = ["cookie": xunlei, "token": xunlei, "config": xunlei]

        if !ali.isEmpty {
            panDict["aliyun"] = ["cookie": ali, "token": ali]
            panDict["alipan"] = ["cookie": ali, "token": ali]
        }
        if !tianyi.isEmpty {
            panDict["189"] = ["cookie": tianyi, "token": tianyi]
        }
        if !yidong.isEmpty {
            panDict["139"] = ["cookie": yidong, "token": yidong]
        }
        if !pan123.isEmpty {
            panDict["123"] = ["cookie": pan123, "token": pan123]
        }

        var obj: [String: Any] = [:]
        // AliyunDrive
        obj["token"] = ali
        obj["ali_token"] = ali
        obj["aliToken"] = ali
        obj["open_token"] = ali
        obj["ali_open_token"] = ali
        obj["ali_refresh_token"] = ali
        obj["aliyun_token"] = ali
        obj["aliyundrive_token"] = ali
        obj["alipan_token"] = ali
        // Quark
        obj["cookie"] = quark
        obj["quark_cookie"] = quark
        obj["quarkCookie"] = quark
        obj["quark_token"] = quark
        obj["qk_cookie"] = quark
        // UC
        obj["uc_cookie"] = ucCookie
        obj["ucCookie"] = ucCookie
        obj["uc_token"] = ucToken
        obj["Wex_ucpan_token"] = ucWexToken
        obj["Wex_ucpan_device_id"] = ucDeviceId
        obj["uc_ut"] = ucUt.isEmpty ? ucCookie : ucUt
        // Baidu
        obj["baidu_cookie"] = baidu
        obj["baiduCookie"] = baidu
        obj["bd_cookie"] = baidu
        obj["baidu_token"] = baidu
        // 115
        obj["115_cookie"] = d115
        obj["cookie115"] = d115
        obj["115_token"] = d115
        obj["pan115_cookie"] = d115
        obj["drive115_cookie"] = d115
        // Xunlei
        obj["xunlei_cookie"] = xunlei
        obj["xunleiCookie"] = xunlei
        obj["xl_cookie"] = xunlei
        obj["xunlei_token"] = xunlei
        obj["xunleiToken"] = xunlei
        obj["thunder_cookie"] = xunlei
        obj["thunder_token"] = xunlei
        // Guangya
        obj["guangya_cookie"] = guangya
        obj["guangyaCookie"] = guangya
        obj["gy_cookie"] = guangya
        obj["guangya_token"] = guangya
        obj["guangyaToken"] = guangya
        // Tianyi (189)
        obj["ty_cookie"] = tianyi
        obj["tianyi_cookie"] = tianyi
        obj["tianyiCookie"] = tianyi
        obj["cloud189_cookie"] = tianyi
        obj["189_cookie"] = tianyi
        obj["tianyi_token"] = tianyi
        obj["tianyiToken"] = tianyi
        obj["189_token"] = tianyi
        // Yidong (139)
        obj["yd_cookie"] = yidong
        obj["yidong_cookie"] = yidong
        obj["yidongCookie"] = yidong
        obj["139_cookie"] = yidong
        obj["yidong_token"] = yidong
        obj["yidongToken"] = yidong
        obj["139_token"] = yidong
        obj["yun139_cookie"] = yidong
        obj["mcloud_cookie"] = yidong
        obj["caiyun_cookie"] = yidong
        obj["caiyun_token"] = yidong
        // 123Pan
        obj["pan123_cookie"] = pan123
        obj["pan123Cookie"] = pan123
        obj["123_cookie"] = pan123
        obj["123pan_cookie"] = pan123
        obj["pan123_token"] = pan123
        obj["pan123Token"] = pan123
        obj["123_token"] = pan123
        // PikPak
        obj["pikpak_token"] = pikpak
        obj["pikpakToken"] = pikpak
        obj["pikpak_cookie"] = pikpak
        obj["pikpakCookie"] = pikpak
        obj["mypikpak_token"] = pikpak
        obj["pikpak_refresh_token"] = pikpak
        // Order & nested pan map
        obj["order"] = order
        obj["panOrder"] = order.joined(separator: ",")
        obj["pan"] = panDict
        return obj
    }

    public static func virtualLocalConfigResponse(
        for urlString: String,
        storage: IOSStorageManager = .shared
    ) -> VirtualLocalConfigPayload? {
        guard isVirtualLocalConfigUrl(urlString),
              let virtualPath = extractVirtualPath(from: urlString)
        else {
            return nil
        }

        let fileName = (virtualPath as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !fileName.isEmpty else { return nil }

        let isPrivActive = storage.isPrivateSpaceActive
        if combinedJsonFileNames.contains(fileName) {
            let obj = buildCombinedConfigObject(isPrivate: isPrivActive, storage: storage)
            guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else {
                return nil
            }
            return VirtualLocalConfigPayload(
                data: data,
                contentType: "application/json; charset=utf-8",
                virtualPath: virtualPath
            )
        }

        if orderTextFileNames.contains(fileName) {
            let orderStr = normalizedDriveOrder(isPrivate: isPrivActive, storage: storage).joined(separator: ",")
            return VirtualLocalConfigPayload(
                data: Data(orderStr.utf8),
                contentType: "text/plain; charset=utf-8",
                virtualPath: virtualPath
            )
        }

        if let driveKey = singleDriveFileMap[fileName] {
            let creds = activeCredentialMap(isPrivate: isPrivActive, storage: storage)
            var value = creds[driveKey] ?? ""
            if driveKey == "uc" {
                let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivActive)
                let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? value : rawUcStored)
                if fileName == "uc_token.txt" {
                    let tvTok = ucWexPanToken(from: ucDual)
                    value = !tvTok.isEmpty ? tvTok : ucDual.cookie
                } else if fileName == "uc_ut.txt" {
                    value = ucDual.ut.isEmpty ? ucDual.cookie : ucDual.ut
                } else {
                    value = ucDual.cookie
                }
            }
            return VirtualLocalConfigPayload(
                data: Data(value.utf8),
                contentType: "text/plain; charset=utf-8",
                virtualPath: virtualPath
            )
        }

        return nil
    }

    // MARK: - 2. Lossless Credential Injection (Strict Privacy Isolation)

    public static func injectNetdiskCredentials(
        into site: CmsSite,
        storage: IOSStorageManager = .shared
    ) -> CmsSite {
        let targetIsPrivate = site.isEffectivelyPrivate
        if targetIsPrivate && !storage.isPrivateSpaceActive {
            return site
        }
        let injectedExt = injectNetdiskCredentials(intoRawExt: site.ext, isPrivate: targetIsPrivate, storage: storage)
        let injectedRawExt = site.rawExtension.map {
            injectNetdiskCredentials(intoRawExt: $0, isPrivate: targetIsPrivate, storage: storage)
        }
        if injectedExt == site.ext && injectedRawExt == site.rawExtension {
            return site
        }
        var copy = site
        copy.ext = injectedExt
        copy.rawExtension = injectedRawExt
        copy.extTooLarge = copy.ext.utf16.count > CmsSite.maxExtSize
        return copy
    }

    public static func injectNetdiskCredentials(
        intoRawExt rawExt: String,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) -> String {
        if isPrivate && !storage.isPrivateSpaceActive {
            return rawExt
        }
        let creds = activeCredentialMap(isPrivate: isPrivate, storage: storage)
        guard !creds.isEmpty else { return rawExt }

        let trimmed = rawExt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return rawExt }

        // 1. JSON object string (`{...}`)
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}"),
           let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
           let jsonObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            let (updated, changed) = injectIntoJsonObject(jsonObj, creds: creds, isPrivate: isPrivate, storage: storage)
            guard changed,
                  let serialized = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys]),
                  let output = String(data: serialized, encoding: .utf8)
            else {
                return rawExt
            }
            return output
        }

        // 2. `base64://...` or raw Base64-encoded JSON object
        if let base64Injected = tryInjectBase64Json(trimmed, creds: creds, isPrivate: isPrivate, storage: storage) {
            return base64Injected
        }

        // 3. Template placeholders (`{{...}}`) and pipe-delimited / virtual local config URLs (`token|domain`)
        var working = replaceTemplatePlaceholders(in: rawExt, creds: creds, isPrivate: isPrivate, storage: storage)

        if working.contains("|") {
            let parts = working.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            var mutated = false
            let nextParts = parts.map { segment -> String in
                if let replaced = resolveSingleSegmentVirtualUrl(
                    segment,
                    creds: creds,
                    isPrivate: isPrivate,
                    storage: storage
                ) {
                    mutated = true
                    return replaced
                }
                return segment
            }
            if mutated {
                working = nextParts.joined(separator: "|")
            }
        } else if let replaced = resolveSingleSegmentVirtualUrl(
            working,
            creds: creds,
            isPrivate: isPrivate,
            storage: storage
        ) {
            working = replaced
        }

        return working
    }

    // MARK: - 3. Bidirectional Non-Private Credential Extraction (csp_Config / 配置中心)

    @discardableResult
    public static func extractAndImportMissingCredentials(
        fromNonPrivateJsonObject obj: [String: Any],
        storage: IOSStorageManager = .shared
    ) -> Int {
        var explicitCandidates: [String: String] = [:]
        var genericCandidates: [String: String] = [:]
        collectCredentialsFromJsonObject(
            obj,
            depth: 0,
            explicitCandidates: &explicitCandidates,
            genericCandidates: &genericCandidates
        )

        var imported = 0
        for provider in NetdiskProvider.defaultOrder {
            let drive = provider.rawValue
            guard !storage.isNetdiskLoggedIn(drive, isPrivate: false) else { continue }
            guard let candidate = explicitCandidates[drive] ?? genericCandidates[drive],
                  !candidate.isEmpty,
                  NetdiskSessionValidator.isUsable(driveKey: drive, credential: candidate)
            else {
                continue
            }
            if (try? storage.setPublicNetdiskCredential(candidate, for: drive)) != nil {
                imported += 1
            }
        }
        return imported
    }

    @discardableResult
    public static func extractAndImportMissingCredentials(
        fromNonPrivateConfig config: CmsConfig,
        storage: IOSStorageManager = .shared
    ) -> Int {
        var totalImported = 0
        for site in config.sites {
            if site.isEffectivelyPrivate { continue }
            if !site.subscriptionId.isEmpty && config.privateSubscriptionIds.contains(site.subscriptionId) {
                continue
            }
            if config.knownPrivateSiteKeys.contains(site.key) {
                continue
            }
            guard isConfigCenterSite(site) else { continue }
            var candidates: [String] = []
            if let rawExt = site.rawExtension, !rawExt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidates.append(rawExt)
            }
            if !site.ext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && site.ext != site.rawExtension {
                candidates.append(site.ext)
            }
            for raw in candidates {
                if let obj = decodeJsonObjectFromExt(raw) {
                    totalImported += extractAndImportMissingCredentials(fromNonPrivateJsonObject: obj, storage: storage)
                }
            }
        }
        return totalImported
    }

    // MARK: - 4. Matching Site Counter & Audit Report

    public static func countMatchingSites(
        in sites: [CmsSite],
        storage: IOSStorageManager = .shared
    ) -> Int {
        let wantPrivate = storage.isPrivateSpaceActive
        var count = 0
        for site in sites where site.isEffectivelyPrivate == wantPrivate {
            if isNetdiskRelevantSite(site) {
                count += 1
            }
        }
        return count
    }

    public static func buildAuditReport(
        for sites: [CmsSite],
        syncedFileCount: Int = 0,
        storage: IOSStorageManager = .shared
    ) -> NetdiskSyncAuditReport {
        let loggedInKeys = storage.loggedInNetdiskDrives()
        return NetdiskSyncAuditReport(
            loggedInDriveCount: loggedInKeys.count,
            loggedInDriveKeys: loggedInKeys,
            matchedSiteCount: countMatchingSites(in: sites, storage: storage),
            syncedFileCount: syncedFileCount
        )
    }

    // MARK: - Internal Helpers

    private static func normalizedPathFileName(from raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<fIdx])
        }
        if let qIdx = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<qIdx])
        }
        cleaned = cleaned.removingPercentEncoding ?? cleaned
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return "" }
        return (cleaned as NSString).lastPathComponent.lowercased()
    }

    private static func isRemoteOrRelativeJsonUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("{"),
              !trimmed.contains("}"),
              !trimmed.contains(" "),
              !trimmed.contains("\n"),
              !trimmed.contains("\r")
        else {
            return false
        }
        if isPlaceholderTextOnly(trimmed) {
            return false
        }
        let lower = trimmed.lowercased()
        let hasPathOrScheme = lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("clan://")
            || lower.hasPrefix("file://")
            || lower.hasPrefix("./")
            || lower.hasPrefix("../")
            || lower.hasPrefix("/")
            || lower.contains("/")
        guard hasPathOrScheme else { return false }
        return normalizedPathFileName(from: trimmed).hasSuffix(".json")
    }

    private static func isConfigCenterSite(_ site: CmsSite) -> Bool {
        let combined = "\(site.api) \(site.key) \(site.name)".lowercased()
        let patterns = [
            "csp_config",
            "configcenter",
            "config_center",
            "wexconfig",
            "配置中心",
            "网盘配置",
            "token",
        ]
        return patterns.contains(where: { combined.contains($0) })
    }

    private static func decodeJsonObjectFromExt(_ rawExt: String) -> [String: Any]? {
        let trimmed = rawExt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}"),
           let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            return obj
        }
        let lower = trimmed.lowercased()
        let hasPrefix = lower.hasPrefix("base64://")
        let payload = hasPrefix ? String(trimmed.dropFirst("base64://".count)) : trimmed
        guard payload.count >= 8,
              !payload.contains(" "),
              !payload.contains("|"),
              !payload.contains("\n"),
              !payload.contains("\r"),
              !lower.hasPrefix("http://"),
              !lower.hasPrefix("https://"),
              !lower.hasPrefix("clan://")
        else {
            return nil
        }
        var b64 = payload
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 {
            b64.append("=")
        }
        guard let decoded = Data(base64Encoded: b64),
              let text = String(data: decoded, encoding: .utf8)
        else {
            return nil
        }
        let stripped = ConfigDecoder.stripJsonComments(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.hasPrefix("{") && stripped.hasSuffix("}"),
              let jsonData = stripped.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any]
        else {
            return nil
        }
        return obj
    }

    private static func collectCredentialsFromJsonObject(
        _ dict: [String: Any],
        depth: Int,
        explicitCandidates: inout [String: String],
        genericCandidates: inout [String: String]
    ) {
        guard depth <= 6 else { return }
        for (rawKey, rawVal) in dict {
            let lk = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if lk == "pan", let panDict = rawVal as? [String: Any] {
                for (panKey, panVal) in panDict {
                    guard let provider = NetdiskProvider.fromKey(panKey) else { continue }
                    let drive = provider.rawValue
                    if let subDict = panVal as? [String: Any] {
                        let preferredFields = (drive == "ali" || drive == "pikpak")
                            ? ["refresh_token", "refreshToken", "token", "access_token", "cookie", "authorization"]
                            : ["cookie", "token", "refresh_token", "refreshToken", "access_token", "authorization"]
                        for field in preferredFields {
                            if let str = subDict[field] as? String {
                                recordCandidateCredential(
                                    rawValue: str,
                                    keyLower: field.lowercased(),
                                    drive: drive,
                                    isExplicit: true,
                                    explicitCandidates: &explicitCandidates,
                                    genericCandidates: &genericCandidates
                                )
                            }
                        }
                    } else if let str = panVal as? String {
                        recordCandidateCredential(
                            rawValue: str,
                            keyLower: panKey.lowercased(),
                            drive: drive,
                            isExplicit: true,
                            explicitCandidates: &explicitCandidates,
                            genericCandidates: &genericCandidates
                        )
                    }
                }
                continue
            }

            if let nestedDict = rawVal as? [String: Any] {
                collectCredentialsFromJsonObject(
                    nestedDict,
                    depth: depth + 1,
                    explicitCandidates: &explicitCandidates,
                    genericCandidates: &genericCandidates
                )
                continue
            }

            guard let strVal = rawVal as? String else { continue }
            if let drive = explicitJsonKeyToDrive[lk] {
                recordCandidateCredential(
                    rawValue: strVal,
                    keyLower: lk,
                    drive: drive,
                    isExplicit: true,
                    explicitCandidates: &explicitCandidates,
                    genericCandidates: &genericCandidates
                )
            } else if let drive = genericJsonKeyToDrive[lk] {
                recordCandidateCredential(
                    rawValue: strVal,
                    keyLower: lk,
                    drive: drive,
                    isExplicit: false,
                    explicitCandidates: &explicitCandidates,
                    genericCandidates: &genericCandidates
                )
            }
        }
    }

    private static func recordCandidateCredential(
        rawValue: String,
        keyLower: String,
        drive: String,
        isExplicit: Bool,
        explicitCandidates: inout [String: String],
        genericCandidates: inout [String: String]
    ) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !isCompoundConfigReferenceUrl(trimmed),
              !isRemoteOrRelativeJsonUrl(trimmed),
              !isVirtualLocalConfigUrl(trimmed),
              !isPlaceholderTextOnly(trimmed)
        else {
            return
        }
        var candidate = trimmed
        if keyLower == "bduss", drive == "baidu", !candidate.contains("="), candidate.count >= 6 {
            candidate = "BDUSS=\(candidate)"
        }
        guard NetdiskSessionValidator.isUsable(driveKey: drive, credential: candidate) else {
            return
        }
        if isExplicit {
            if explicitCandidates[drive] == nil {
                explicitCandidates[drive] = candidate
            }
        } else {
            if genericCandidates[drive] == nil {
                genericCandidates[drive] = candidate
            }
        }
    }

    private static func normalizedDriveOrder(
        isPrivate: Bool,
        storage: IOSStorageManager
    ) -> [String] {
        let saved = (isPrivate ? storage.privatePreferences() : storage.publicPreferences()).netdiskDriveOrder
        var ordered: [String] = []
        var seen = Set<String>()
        for raw in saved {
            if let provider = NetdiskProvider.fromKey(raw), seen.insert(provider.rawValue).inserted {
                ordered.append(provider.rawValue)
            }
        }
        for provider in NetdiskProvider.defaultOrder where seen.insert(provider.rawValue).inserted {
            ordered.append(provider.rawValue)
        }
        return ordered
    }

    private static func extractVirtualPath(from urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let prefixLen: Int
        if lower.hasPrefix("http://127.0.0.1:9978") {
            prefixLen = "http://127.0.0.1:9978".count
        } else if lower.hasPrefix("https://127.0.0.1:9978") {
            prefixLen = "https://127.0.0.1:9978".count
        } else if lower.hasPrefix("http://localhost:9978") {
            prefixLen = "http://localhost:9978".count
        } else if lower.hasPrefix("https://localhost:9978") {
            prefixLen = "https://localhost:9978".count
        } else if lower.hasPrefix("clan://localhost") {
            prefixLen = "clan://localhost".count
        } else {
            return nil
        }

        let startIdx = trimmed.index(trimmed.startIndex, offsetBy: prefixLen)
        var remainder = String(trimmed[startIdx...])
        if let qIdx = remainder.firstIndex(of: "?") {
            remainder = String(remainder[..<qIdx])
        }
        if let fIdx = remainder.firstIndex(of: "#") {
            remainder = String(remainder[..<fIdx])
        }
        let decoded = remainder.removingPercentEncoding ?? remainder
        let clean = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return clean.hasPrefix("/") ? clean : "/\(clean)"
    }

    private static func singleDriveTarget(forVirtualUrl urlString: String) -> String? {
        guard isVirtualLocalConfigUrl(urlString),
              let virtualPath = extractVirtualPath(from: urlString)
        else {
            return nil
        }
        let fileName = (virtualPath as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return singleDriveFileMap[fileName]
    }

    private static func isOrderVirtualUrl(_ urlString: String) -> Bool {
        guard isVirtualLocalConfigUrl(urlString),
              let virtualPath = extractVirtualPath(from: urlString)
        else {
            return false
        }
        let fileName = (virtualPath as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return orderTextFileNames.contains(fileName)
    }

    private static func resolveSingleSegmentVirtualUrl(
        _ segment: String,
        creds: [String: String],
        isPrivate: Bool,
        storage: IOSStorageManager
    ) -> String? {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isVirtualLocalConfigUrl(trimmed) else { return nil }
        if let driveKey = singleDriveTarget(forVirtualUrl: trimmed) {
            if driveKey == "uc", let virtualPath = extractVirtualPath(from: trimmed) {
                let fileName = (virtualPath as NSString).lastPathComponent
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivate)
                let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? (creds["uc"] ?? "") : rawUcStored)
                let resolved: String
                if fileName == "uc_token.txt" {
                    let tvTok = ucWexPanToken(from: ucDual)
                    resolved = !tvTok.isEmpty ? tvTok : ucDual.cookie
                } else if fileName == "uc_ut.txt" {
                    resolved = ucDual.ut.isEmpty ? ucDual.cookie : ucDual.ut
                } else {
                    resolved = ucDual.cookie
                }
                if !resolved.isEmpty {
                    return resolved
                }
            }
            if let value = creds[driveKey], !value.isEmpty {
                return value
            }
        }
        if isOrderVirtualUrl(trimmed) {
            return normalizedDriveOrder(isPrivate: isPrivate, storage: storage).joined(separator: ",")
        }
        return nil
    }

    private static func replaceTemplatePlaceholders(
        in text: String,
        creds: [String: String],
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) -> String {
        guard text.contains("{{") else { return text }
        let nsText = text as NSString
        let matches = templatePlaceholderRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivate)
        let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? (creds["uc"] ?? "") : rawUcStored)

        var result = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let keyRange = Range(match.range(at: 1), in: result)
            else { continue }
            let tokenName = String(result[keyRange]).lowercased()
            if let driveKey = placeholderTokenToDrive[tokenName] {
                let value = (driveKey == "uc")
                    ? ucFieldValue(forLowerKey: tokenName, ucDual: ucDual)
                    : (creds[driveKey] ?? "")
                if !value.isEmpty {
                    result.replaceSubrange(fullRange, with: value)
                }
            }
        }
        return result
    }

    private static func tryInjectBase64Json(
        _ trimmed: String,
        creds: [String: String],
        isPrivate: Bool,
        storage: IOSStorageManager
    ) -> String? {
        let lower = trimmed.lowercased()
        let hasPrefix = lower.hasPrefix("base64://")
        let prefix = hasPrefix ? String(trimmed.prefix("base64://".count)) : ""
        let payload = hasPrefix ? String(trimmed.dropFirst("base64://".count)) : trimmed

        guard payload.count >= 8,
              !payload.contains(" "),
              !payload.contains("|"),
              !payload.contains("\n"),
              !payload.contains("\r"),
              !lower.hasPrefix("http://"),
              !lower.hasPrefix("https://"),
              !lower.hasPrefix("clan://")
        else {
            return nil
        }

        var normalizedB64 = payload
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while normalizedB64.count % 4 != 0 {
            normalizedB64.append("=")
        }
        guard let decodedData = Data(base64Encoded: normalizedB64),
              let decodedText = String(data: decodedData, encoding: .utf8)
        else {
            return nil
        }

        let decodedTrimmed = decodedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard decodedTrimmed.hasPrefix("{") && decodedTrimmed.hasSuffix("}"),
              let jsonData = ConfigDecoder.stripJsonComments(decodedTrimmed).data(using: .utf8),
              let jsonObj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any]
        else {
            return nil
        }

        let (updated, changed) = injectIntoJsonObject(jsonObj, creds: creds, isPrivate: isPrivate, storage: storage)
        guard changed,
              let serialized = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys])
        else {
            return nil
        }
        return prefix + serialized.base64EncodedString()
    }

    private static func isPlaceholderTextOnly(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("{{") && lower.hasSuffix("}}") { return true }
        let markers = [
            "placeholder", "your_", "dummy_", "fake_", "example_", "todo_",
            "changeme", "xxxx", "请填入", "请输入", "替换为你", "你的cookie", "你的token",
        ]
        if markers.contains(where: { lower.contains($0) }) { return true }
        if ["token", "cookie", "null", "none", "empty"].contains(lower) { return true }
        return false
    }

    private static func isPlaceholderOrVirtualString(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if isCompoundConfigReferenceUrl(trimmed) { return false }
        if isVirtualLocalConfigUrl(trimmed) { return true }
        return isPlaceholderTextOnly(trimmed)
    }

    private static func overlayAllLoggedInDriveFields(
        into result: inout [String: Any],
        creds: [String: String],
        isPrivate: Bool,
        storage: IOSStorageManager,
        includeGenericFallbacks: Bool
    ) -> Bool {
        var changed = false

        func setIfSafe(_ key: String, value: String) {
            guard !value.isEmpty else { return }
            if let existing = result[key] as? String {
                let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                if isCompoundConfigReferenceUrl(trimmed) || isRemoteOrRelativeJsonUrl(trimmed) {
                    return
                }
                if existing == value {
                    return
                }
            }
            result[key] = value
            changed = true
        }

        let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivate)
        let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? (creds["uc"] ?? "") : rawUcStored)
        let ucWexToken = ucWexPanToken(from: ucDual)

        let siblingKeysByDrive: [(drive: String, keys: [String])] = [
            ("ali", ["ali_token", "aliToken", "ali_refresh_token", "open_token"]),
            ("quark", ["quark_cookie", "quarkCookie"]),
            ("baidu", ["baidu_cookie", "baiduCookie"]),
            ("115", ["115_cookie", "cookie115"]),
            ("xunlei", ["xunlei_cookie", "xunlei_token"]),
            ("guangya", ["guangya_cookie", "guangya_token"]),
            ("tianyi", ["tianyi_cookie", "189_cookie", "tianyi_token"]),
            ("yidong", ["yidong_cookie", "139_cookie", "yidong_token"]),
            ("pan123", ["pan123_cookie", "123_cookie", "pan123_token"]),
            ("pikpak", ["pikpak_token", "pikpak_cookie"]),
        ]

        for entry in siblingKeysByDrive {
            guard let activeCred = creds[entry.drive], !activeCred.isEmpty else { continue }
            for key in entry.keys {
                setIfSafe(key, value: activeCred)
            }
        }
        if !ucDual.cookie.isEmpty || !ucDual.token.isEmpty || !ucWexToken.isEmpty || !ucDual.deviceId.isEmpty {
            setIfSafe("uc_cookie", value: ucDual.cookie)
            setIfSafe("ucCookie", value: ucDual.cookie)
            setIfSafe("uc_token", value: ucDual.token)
            setIfSafe("Wex_ucpan_token", value: ucWexToken)
            setIfSafe("Wex_ucpan_device_id", value: ucDual.deviceId)
            setIfSafe("uc_ut", value: ucDual.ut.isEmpty ? ucDual.cookie : ucDual.ut)
        }

        if includeGenericFallbacks {
            if let ali = creds["ali"], !ali.isEmpty {
                if let existing = result["token"] as? String {
                    let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !isCompoundConfigReferenceUrl(trimmed) && !isRemoteOrRelativeJsonUrl(trimmed) && existing != ali {
                        result["token"] = ali
                        changed = true
                    }
                } else if result["token"] == nil || result["token"] is NSNull {
                    result["token"] = ali
                    changed = true
                }
            }
            if let quark = creds["quark"], !quark.isEmpty {
                if let existing = result["cookie"] as? String {
                    let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !isCompoundConfigReferenceUrl(trimmed) && !isRemoteOrRelativeJsonUrl(trimmed) && existing != quark {
                        result["cookie"] = quark
                        changed = true
                    }
                } else if result["cookie"] == nil || result["cookie"] is NSNull {
                    result["cookie"] = quark
                    changed = true
                }
            }
        }

        var panDict = (result["pan"] as? [String: Any]) ?? [:]
        var panChanged = false

        func buildPanEntry(alias: String, drive: String, activeCred: String) -> [String: String] {
            switch alias.lowercased() {
            case "uc":
                let tok = ucDual.token.isEmpty ? ucDual.cookie : ucDual.token
                return [
                    "cookie": ucDual.cookie,
                    "token": tok,
                    "refreshToken": ucDual.refreshToken,
                    "accessToken": ucDual.accessToken,
                    "deviceId": ucDual.deviceId,
                    "ut": ucDual.ut,
                ]
            case "pan123":
                return ["cookie": activeCred, "token": activeCred, "auth": activeCred]
            case "new139":
                return ["cookie": activeCred, "token": activeCred, "session": activeCred]
            case "thunder":
                return ["cookie": activeCred, "token": activeCred, "config": activeCred]
            default:
                return ["cookie": activeCred, "token": activeCred]
            }
        }

        for provider in NetdiskProvider.defaultOrder {
            guard let activeCred = creds[provider.rawValue], !activeCred.isEmpty else { continue }
            let desired = buildPanEntry(alias: provider.rawValue, drive: provider.rawValue, activeCred: activeCred)
            if var subDict = panDict[provider.rawValue] as? [String: Any] {
                for (dk, dv) in desired {
                    if (subDict[dk] as? String) != dv {
                        subDict[dk] = dv
                        panChanged = true
                    }
                }
                panDict[provider.rawValue] = subDict
            } else if let strVal = panDict[provider.rawValue] as? String {
                let trimmed = strVal.trimmingCharacters(in: .whitespacesAndNewlines)
                let targetVal = (provider == .uc) ? (!ucDual.cookie.isEmpty ? ucDual.cookie : ucDual.token) : activeCred
                if !isCompoundConfigReferenceUrl(trimmed) && !isRemoteOrRelativeJsonUrl(trimmed) && !targetVal.isEmpty && strVal != targetVal {
                    panDict[provider.rawValue] = targetVal
                    panChanged = true
                }
            } else {
                panDict[provider.rawValue] = desired
                panChanged = true
            }
        }
        let panAliases: [(alias: String, drive: String)] = [
            ("aliyun", "ali"),
            ("alipan", "ali"),
            ("pan115", "115"),
            ("189", "tianyi"),
            ("pan189", "tianyi"),
            ("139", "yidong"),
            ("new139", "yidong"),
            ("123", "pan123"),
            ("thunder", "xunlei"),
        ]
        for pair in panAliases {
            guard let activeCred = creds[pair.drive], !activeCred.isEmpty else { continue }
            let desired = buildPanEntry(alias: pair.alias, drive: pair.drive, activeCred: activeCred)
            if var existingSub = panDict[pair.alias] as? [String: Any] {
                for (dk, dv) in desired {
                    if (existingSub[dk] as? String) != dv {
                        existingSub[dk] = dv
                        panChanged = true
                    }
                }
                panDict[pair.alias] = existingSub
            } else if panDict[pair.alias] == nil {
                panDict[pair.alias] = desired
                panChanged = true
            }
        }
        if panChanged {
            result["pan"] = panDict
            changed = true
        }

        if result["panOrder"] == nil {
            result["panOrder"] = normalizedDriveOrder(isPrivate: isPrivate, storage: storage).joined(separator: ",")
            changed = true
        }

        return changed
    }

    private static func injectIntoJsonObject(
        _ dict: [String: Any],
        creds: [String: String],
        isPrivate: Bool,
        storage: IOSStorageManager
    ) -> ([String: Any], Bool) {
        var result = dict
        var changed = false
        var sawCompoundConfigRef = false
        let rawUcStored = storage.netdiskCredential(for: "uc", isPrivate: isPrivate)
        let ucDual = extractUcDualSyncFields(rawUcStored.isEmpty ? (creds["uc"] ?? "") : rawUcStored)

        for (rawKey, rawVal) in dict {
            let lk = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            // Handle nested `pan` dictionary cleanly for all 11 drives + CatVodSpiderios aliases
            if lk == "pan", var panDict = rawVal as? [String: Any] {
                var panChanged = false
                for (panKey, panVal) in panDict {
                    let driveKey: String
                    if let provider = NetdiskProvider.fromKey(panKey) {
                        driveKey = provider.rawValue
                    } else if panKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "new139" {
                        driveKey = "yidong"
                    } else {
                        continue
                    }
                    guard let activeCred = creds[driveKey], !activeCred.isEmpty else { continue }
                    if var subDict = panVal as? [String: Any] {
                        let lowerPanKey = panKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let fieldsToSet: [(String, String)]
                        switch lowerPanKey {
                        case "uc":
                            let tok = ucDual.token.isEmpty ? ucDual.cookie : ucDual.token
                            fieldsToSet = [
                                ("cookie", ucDual.cookie),
                                ("token", tok),
                                ("refreshToken", ucDual.refreshToken),
                                ("accessToken", ucDual.accessToken),
                                ("deviceId", ucDual.deviceId),
                                ("ut", ucDual.ut),
                            ]
                        case "pan123":
                            fieldsToSet = [("cookie", activeCred), ("token", activeCred), ("auth", activeCred)]
                        case "new139":
                            fieldsToSet = [("cookie", activeCred), ("token", activeCred), ("session", activeCred)]
                        case "thunder":
                            fieldsToSet = [("cookie", activeCred), ("token", activeCred), ("config", activeCred)]
                        default:
                            fieldsToSet = [("cookie", activeCred), ("token", activeCred)]
                        }
                        for (fieldName, fieldVal) in fieldsToSet {
                            if let existing = subDict[fieldName] as? String {
                                let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !isCompoundConfigReferenceUrl(trimmed) && !isRemoteOrRelativeJsonUrl(trimmed) && existing != fieldVal {
                                    subDict[fieldName] = fieldVal
                                    panChanged = true
                                }
                            } else {
                                subDict[fieldName] = fieldVal
                                panChanged = true
                            }
                        }
                        panDict[panKey] = subDict
                    } else if let strVal = panVal as? String {
                        let trimmed = strVal.trimmingCharacters(in: .whitespacesAndNewlines)
                        let targetVal = (driveKey == "uc") ? (!ucDual.cookie.isEmpty ? ucDual.cookie : ucDual.token) : activeCred
                        if !isCompoundConfigReferenceUrl(trimmed) && !isRemoteOrRelativeJsonUrl(trimmed) && !targetVal.isEmpty && strVal != targetVal {
                            panDict[panKey] = targetVal
                            panChanged = true
                        }
                    }
                }
                for provider in NetdiskProvider.defaultOrder {
                    guard let activeCred = creds[provider.rawValue], !activeCred.isEmpty else { continue }
                    if panDict[provider.rawValue] == nil {
                        if provider == .uc {
                            let tok = ucDual.token.isEmpty ? ucDual.cookie : ucDual.token
                            panDict[provider.rawValue] = [
                                "cookie": ucDual.cookie,
                                "token": tok,
                                "refreshToken": ucDual.refreshToken,
                                "accessToken": ucDual.accessToken,
                                "deviceId": ucDual.deviceId,
                                "ut": ucDual.ut,
                            ]
                        } else if provider == .pan123 {
                            panDict[provider.rawValue] = [
                                "cookie": activeCred,
                                "token": activeCred,
                                "auth": activeCred,
                            ]
                        } else {
                            panDict[provider.rawValue] = [
                                "cookie": activeCred,
                                "token": activeCred,
                            ]
                        }
                        panChanged = true
                    }
                }
                if panChanged {
                    result[rawKey] = panDict
                    changed = true
                }
                continue
            }

            // Recurse into nested configuration containers without clobbering unrelated fields
            if let nestedDict = rawVal as? [String: Any] {
                let (updatedNested, nestedChanged) = injectIntoJsonObject(
                    nestedDict,
                    creds: creds,
                    isPrivate: isPrivate,
                    storage: storage
                )
                if nestedChanged {
                    result[rawKey] = updatedNested
                    changed = true
                }
                continue
            }

            if rawVal is NSNull {
                if let driveKey = explicitJsonKeyToDrive[lk] ?? genericJsonKeyToDrive[lk] {
                    let targetVal = (driveKey == "uc")
                        ? ucFieldValue(forLowerKey: lk, ucDual: ucDual)
                        : (creds[driveKey] ?? "")
                    if !targetVal.isEmpty {
                        result[rawKey] = targetVal
                        changed = true
                    }
                }
                continue
            }

            guard let strVal = rawVal as? String else { continue }
            let trimmedVal = strVal.trimmingCharacters(in: .whitespacesAndNewlines)

            // 1) Explicit single-drive virtual URL takes precedence regardless of field name
            if let resolvedVirtual = resolveSingleSegmentVirtualUrl(
                trimmedVal,
                creds: creds,
                isPrivate: isPrivate,
                storage: storage
            ), !isOrderVirtualUrl(trimmedVal) {
                if strVal != resolvedVirtual {
                    result[rawKey] = resolvedVirtual
                    changed = true
                }
                continue
            }

            // 2) `pan_order.txt` virtual URL
            if isOrderVirtualUrl(trimmedVal) {
                let orderStr = normalizedDriveOrder(isPrivate: isPrivate, storage: storage).joined(separator: ",")
                if strVal != orderStr {
                    result[rawKey] = orderStr
                    changed = true
                }
                continue
            }

            // 3) Compound config URL (`tokenm.json`, `token.json`, `:9978/file/...`, `clan://localhost/...`)
            //    NEVER overwrite this field with a single raw drive token; preserve the URL untouched
            //    and inject sibling explicit drive fields + `pan` map for all logged-in drives.
            if isCompoundConfigReferenceUrl(trimmedVal) {
                sawCompoundConfigRef = true
                continue
            }

            // 4) Template placeholders inside string value (`{{quark_cookie}}`, etc.)
            let templateResolved = replaceTemplatePlaceholders(in: strVal, creds: creds, isPrivate: isPrivate, storage: storage)
            if templateResolved != strVal {
                result[rawKey] = templateResolved
                changed = true
                continue
            }

            // 5) Explicit drive-specific credential key (always update when logged in,
            //    unless holding a remote/relative `.json` config reference URL)
            if let driveKey = explicitJsonKeyToDrive[lk] {
                let targetVal = (driveKey == "uc")
                    ? ucFieldValue(forLowerKey: lk, ucDual: ucDual)
                    : (creds[driveKey] ?? "")
                if !targetVal.isEmpty {
                    if isRemoteOrRelativeJsonUrl(trimmedVal) {
                        continue
                    }
                    if strVal != targetVal {
                        result[rawKey] = targetVal
                        changed = true
                    }
                    continue
                }
            }

            // 6) Generic credential key (`token`, `cookie`, or drive short name) — update if empty/placeholder/virtual-url
            //    or already holding a recognizable credential for that drive (without clobbering URLs or unrelated values).
            if let driveKey = genericJsonKeyToDrive[lk] {
                let targetVal = (driveKey == "uc")
                    ? ucFieldValue(forLowerKey: lk, ucDual: ucDual)
                    : (creds[driveKey] ?? "")
                if !targetVal.isEmpty {
                    if isRemoteOrRelativeJsonUrl(trimmedVal) {
                        continue
                    }
                    let shouldReplace = isPlaceholderOrVirtualString(trimmedVal)
                        || NetdiskSessionValidator.isUsable(driveKey: driveKey, credential: trimmedVal)
                    if shouldReplace && strVal != targetVal {
                        result[rawKey] = targetVal
                        changed = true
                    }
                    continue
                }
            }

            // 7) Order keys
            if (lk == "panorder" || lk == "pan_order"), trimmedVal.isEmpty {
                result[rawKey] = normalizedDriveOrder(isPrivate: isPrivate, storage: storage).joined(separator: ",")
                changed = true
            }
        }

        if sawCompoundConfigRef {
            if overlayAllLoggedInDriveFields(
                into: &result,
                creds: creds,
                isPrivate: isPrivate,
                storage: storage,
                includeGenericFallbacks: false
            ) {
                changed = true
            }
        }

        return (result, changed)
    }

    private static func isNetdiskRelevantSite(_ site: CmsSite) -> Bool {
        if site.isNetdiskSite || site.isWoggNetdiskSource || site.isNetdiskSearchSource {
            return true
        }
        let lowerApi = site.api.lowercased()
        let lowerName = site.name.lowercased()
        let lowerExt = site.ext.lowercased()
        let combined = "\(lowerApi) \(lowerName) \(lowerExt)"

        let directTokens = [
            "wogg", "wobg", "wex", "fty", "pan", "quark", "alipan", "aliyundrive",
            "baidu", "115", "xunlei", "guangya", "tianyi", "189", "yidong", "139",
            "123", "pikpak", "9978", "clan://", "token", "cookie",
            "网盘", "云盘", "夸克", "夸父", "优汐", "阿里", "阿狸", "百度", "嘟嘟",
            "迅雷", "光鸭", "天翼", "移动", "彩云", "玩偶", "盘搜",
        ]
        if directTokens.contains(where: { combined.contains($0) }) {
            return true
        }

        let range = NSRange(combined.startIndex..., in: combined)
        return shortTokenBoundaryRegex.firstMatch(in: combined, range: range) != nil
    }
}
