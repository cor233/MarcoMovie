// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

// MARK: - Core Error Domain

public enum MarcoError: LocalizedError, Equatable, Sendable {
    case emptyConfiguration
    case invalidFormat(String)
    case networkFailure(String)
    case unsupportedSite(String)
    case unsupported(String)
    case scriptExecutionFailed(String)
    case webdavError(String)
    case storageError(String)
    case netdiskAuthRequired(driveKey: String, message: String)
    case netdiskSessionExpired(driveKey: String, message: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .emptyConfiguration:
            return "配置内容为空"
        case .invalidFormat(let detail):
            return detail
        case .networkFailure(let detail):
            return detail
        case .unsupportedSite(let detail):
            return detail
        case .unsupported(let detail):
            return detail
        case .scriptExecutionFailed(let detail):
            return detail
        case .webdavError(let detail):
            return detail
        case .storageError(let detail):
            return detail
        case .netdiskAuthRequired(_, let message):
            return message
        case .netdiskSessionExpired(_, let message):
            return message
        case .cancelled:
            return "操作已取消"
        }
    }

    /// Returns structured netdisk authentication metadata `(driveKey, isExpired, message)`
    /// for typed netdisk auth errors and falls back to inspecting legacy localized strings.
    public var netdiskAuthIssue: (driveKey: String, isExpired: Bool, message: String)? {
        switch self {
        case .netdiskAuthRequired(let driveKey, let message):
            let canonical = NetdiskProvider.fromKey(driveKey)?.rawValue
                ?? driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (canonical, false, message)
        case .netdiskSessionExpired(let driveKey, let message):
            let canonical = NetdiskProvider.fromKey(driveKey)?.rawValue
                ?? driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (canonical, true, message)
        default:
            guard let desc = errorDescription else { return nil }
            return Self.inferNetdiskAuthIssue(from: desc)
        }
    }

    public static func inferNetdiskAuthIssue(
        from rawMessage: String
    ) -> (driveKey: String, isExpired: Bool, message: String)? {
        let message = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return nil }
        let lower = message.lowercased()

        let expiredMarkers = [
            "授权已过期",
            "登录已失效",
            "登录会话已失效",
            "授权已失效",
            "会话已失效",
            "重新扫码",
            "重新登录",
            "重新授权",
            "重新验证账号",
            "token expired",
            "session expired",
            "login expired",
            "unauthorized",
            "cookie已过期",
            "cookie 已过期",
            "cookie失效",
            "cookie 失效",
        ]
        let requiredMarkers = [
            "请先登录",
            "请先在",
            "需要已登录账号",
            "未登录",
            "4k 网盘账号",
            "4k网盘账号",
            "扫码登录",
            "登录网盘",
            "请登录",
            "login required",
            "auth required",
        ]

        let isExpired = expiredMarkers.contains { lower.contains($0) }
        let isRequired = requiredMarkers.contains { lower.contains($0) }
        guard isExpired || isRequired else { return nil }

        let detectedDrive = detectDriveKeyFromAuthMessage(message)
        guard !detectedDrive.isEmpty else { return nil }
        return (detectedDrive, isExpired, message)
    }

    private static func detectDriveKeyFromAuthMessage(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("夸克") || lower.contains("夸父") || lower.contains("quark") { return "quark" }
        if lower.contains("优汐")
            || lower.contains("uc网盘")
            || lower.contains("uc 网盘")
            || lower.contains("uc视频")
            || lower.contains("uc 视频")
            || lower.contains("uc账号")
            || lower.contains("uc 账号")
            || lower.contains("uc 登录")
            || lower.contains("uc登录")
        {
            return "uc"
        }
        if lower.contains("阿里") || lower.contains("阿狸") || lower.contains("alipan") || lower.contains("aliyundrive") {
            return "ali"
        }
        if lower.contains("百度") || lower.contains("嘟嘟") || lower.contains("baidu") { return "baidu" }
        if lower.contains("115") { return "115" }
        if lower.contains("迅雷") || lower.contains("xunlei") { return "xunlei" }
        if lower.contains("光鸭") || lower.contains("guangya") { return "guangya" }
        if lower.contains("天翼") || lower.contains("tianyi") || lower.contains("189") { return "tianyi" }
        if lower.contains("移动") || lower.contains("彩云") || lower.contains("yidong") || lower.contains("139") {
            return "yidong"
        }
        if lower.contains("123云盘")
            || lower.contains("123 云盘")
            || lower.contains("123网盘")
            || lower.contains("我的 123")
            || lower.contains("我的123")
            || lower.contains("123pan")
            || lower.contains("pan123")
        {
            return "pan123"
        }
        if lower.contains("pikpak") { return "pikpak" }
        return ""
    }
}

public extension Error {
    /// Returns structured netdisk authentication metadata `(driveKey, isExpired, message)`
    /// for either typed `MarcoError` netdisk auth cases or legacy localized auth messages.
    var marcoNetdiskAuthIssue: (driveKey: String, isExpired: Bool, message: String)? {
        if let marcoErr = self as? MarcoError {
            return marcoErr.netdiskAuthIssue
        }
        return MarcoError.inferNetdiskAuthIssue(from: localizedDescription)
    }
}

// MARK: - Subscriptions, Depots & Sites

public struct CmsDepot: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(subscriptionId)|\(name)|\(url)" }
    public var name: String
    public var url: String
    public var subscriptionId: String
    public var isPrivate: Bool

    private enum CodingKeys: String, CodingKey {
        case name
        case url
        case subscriptionId
        case isPrivate
    }

    public init(name: String, url: String, subscriptionId: String = "", isPrivate: Bool = false) {
        self.name = name
        self.url = url
        self.subscriptionId = subscriptionId
        self.isPrivate = isPrivate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.subscriptionId = try container.decodeIfPresent(String.self, forKey: .subscriptionId) ?? ""
        self.isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
    }
}

public struct SubscriptionEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var group: String
    public var format: String
    public var isPrivate: Bool
    public var enabled: Bool
    public var rawContent: String
    public var siteCount: Int
    public var liveCount: Int
    public var updatedAt: Int64
    public var warehouseUrl: String
    public var activeDepotUrl: String
    public var activeDepotName: String
    public var depots: [CmsDepot]

    private enum CodingKeys: String, CodingKey {
        case id, name, url, group, format, isPrivate, enabled, rawContent
        case siteCount, liveCount, updatedAt, warehouseUrl, activeDepotUrl, activeDepotName, depots
    }

    public init(
        id: String,
        name: String,
        url: String = "",
        group: String = "默认分组",
        format: String = "JSON",
        isPrivate: Bool = false,
        enabled: Bool = true,
        rawContent: String = "",
        siteCount: Int = 0,
        liveCount: Int = 0,
        updatedAt: Int64 = 0,
        warehouseUrl: String = "",
        activeDepotUrl: String = "",
        activeDepotName: String = "",
        depots: [CmsDepot] = []
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.group = group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "默认分组" : group
        self.format = format.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "JSON" : format
        self.isPrivate = isPrivate
        self.enabled = enabled
        self.rawContent = rawContent
        self.siteCount = siteCount
        self.liveCount = liveCount
        self.updatedAt = updatedAt
        self.warehouseUrl = warehouseUrl
        self.activeDepotUrl = activeDepotUrl
        self.activeDepotName = activeDepotName
        self.depots = depots
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawGroup = try c.decodeIfPresent(String.self, forKey: .group) ?? "默认分组"
        let rawFmt = try c.decodeIfPresent(String.self, forKey: .format) ?? "JSON"
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "订阅源"
        self.url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.group = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "默认分组" : rawGroup
        self.format = rawFmt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "JSON" : rawFmt
        self.isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.rawContent = try c.decodeIfPresent(String.self, forKey: .rawContent) ?? ""
        self.siteCount = try c.decodeIfPresent(Int.self, forKey: .siteCount) ?? 0
        self.liveCount = try c.decodeIfPresent(Int.self, forKey: .liveCount) ?? 0
        self.updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        self.warehouseUrl = try c.decodeIfPresent(String.self, forKey: .warehouseUrl) ?? ""
        self.activeDepotUrl = try c.decodeIfPresent(String.self, forKey: .activeDepotUrl) ?? ""
        self.activeDepotName = try c.decodeIfPresent(String.self, forKey: .activeDepotName) ?? ""
        self.depots = try c.decodeIfPresent([CmsDepot].self, forKey: .depots) ?? []
    }

    public var isEffectivelyPrivate: Bool {
        isPrivate || group.contains("隐私") || group.contains("私密")
    }

    public func sanitizedForPublicExport() -> SubscriptionEntry? {
        guard !isEffectivelyPrivate else { return nil }
        var copy = self
        copy.isPrivate = false
        copy.depots = depots.filter { !$0.isPrivate }
        let sanitizedRaw = CmsParser.sanitizePublicRawConfig(rawContent, defaultGroup: group)
        if !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && sanitizedRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && copy.depots.isEmpty
        {
            return nil
        }
        if sanitizedRaw != rawContent {
            copy.rawContent = sanitizedRaw
            if let parsed = try? CmsParser.parseConfig(
                sanitizedRaw,
                origin: url,
                defaultGroup: group,
                isPrivate: false,
                subscriptionId: id,
                defaultName: name
            ) {
                copy.siteCount = parsed.sites.count
                copy.liveCount = parsed.lives.count
            } else {
                copy.siteCount = 0
                copy.liveCount = 0
            }
        }
        return copy
    }

    public func toDictionary() -> [String: Any] {
        var out: [String: Any] = [
            "id": id,
            "name": name,
            "url": url,
            "group": group,
            "format": format,
            "isPrivate": isEffectivelyPrivate,
            "enabled": enabled,
            "rawContent": rawContent,
            "siteCount": siteCount,
            "liveCount": liveCount,
            "updatedAt": updatedAt,
            "warehouseUrl": warehouseUrl,
            "activeDepotName": activeDepotName,
            "depots": depots.map { [
                "name": $0.name,
                "url": $0.url,
                "subscriptionId": $0.subscriptionId,
            ] },
        ]
        if !activeDepotUrl.isEmpty {
            out["activeDepotUrl"] = activeDepotUrl
        }
        return out
    }

    public static func fromDictionary(_ dict: [String: Any]) -> SubscriptionEntry {
        let rawGroup = Self.cleanString(dict["group"])
        let cleanGroup = rawGroup.isEmpty ? "默认分组" : rawGroup
        let rawFmt = Self.cleanString(dict["format"])
        let cleanFmt = rawFmt.isEmpty ? "JSON" : rawFmt
        let space = Self.cleanString(dict["space"]).lowercased()
        let priv = Self.cleanBool(dict["isPrivate"], fallback: false)
            || Self.cleanBool(dict["private"], fallback: false)
            || Self.cleanBool(dict["hidden"], fallback: false)
            || space == "private"
            || cleanGroup.contains("隐私")
            || cleanGroup.contains("私密")
        let depotsRaw = dict["depots"] as? [[String: Any]] ?? []
        let depots = depotsRaw.map { d in
            CmsDepot(
                name: Self.cleanString(d["name"]),
                url: Self.cleanString(d["url"]),
                subscriptionId: Self.cleanString(d["subscriptionId"]),
                isPrivate: priv || Self.cleanBool(d["isPrivate"], fallback: false)
            )
        }
        let parsedName = Self.cleanString(dict["name"])
        return SubscriptionEntry(
            id: Self.cleanString(dict["id"]),
            name: parsedName.isEmpty ? "订阅源" : parsedName,
            url: Self.cleanString(dict["url"]),
            group: cleanGroup,
            format: cleanFmt,
            isPrivate: priv,
            enabled: Self.cleanBool(dict["enabled"], fallback: true),
            rawContent: Self.rawString(dict["rawContent"]),
            siteCount: Int(Self.cleanInt64(dict["siteCount"], fallback: 0)),
            liveCount: Int(Self.cleanInt64(dict["liveCount"], fallback: 0)),
            updatedAt: Self.cleanInt64(dict["updatedAt"], fallback: 0),
            warehouseUrl: Self.cleanString(dict["warehouseUrl"]),
            activeDepotUrl: Self.cleanString(dict["activeDepotUrl"]),
            activeDepotName: Self.cleanString(dict["activeDepotName"]),
            depots: depots
        )
    }

    private static func rawString(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func cleanString(_ any: Any?) -> String {
        rawString(any).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanBool(_ any: Any?, fallback: Bool) -> Bool {
        guard let any = any, !(any is NSNull) else { return fallback }
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.intValue != 0 }
        if let s = any as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["1", "true", "yes"].contains(lower) { return true }
            if ["0", "false", "no"].contains(lower) { return false }
        }
        return fallback
    }

    private static func cleanInt64(_ any: Any?, fallback: Int64) -> Int64 {
        guard let any = any, !(any is NSNull) else { return fallback }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return v
        }
        return fallback
    }
}

public struct SiteOverride: Codable, Hashable, Sendable {
    public var name: String?
    public var group: String?
    public var api: String?
    public var playUrl: String?
    public var ext: String?
    public var searchable: Bool?
    public var jar: String?
    public var hidden: Bool?
    public var isPrivate: Bool?

    private enum CodingKeys: String, CodingKey {
        case name, group, api, playUrl, ext, searchable, jar, hidden, isPrivate
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case isHidden
        case legacyPrivate = "private"
    }

    public init(
        name: String? = nil,
        group: String? = nil,
        api: String? = nil,
        playUrl: String? = nil,
        ext: String? = nil,
        searchable: Bool? = nil,
        jar: String? = nil,
        hidden: Bool? = nil,
        isPrivate: Bool? = nil
    ) {
        self.name = name
        self.group = group
        self.api = api
        self.playUrl = playUrl
        self.ext = ext
        self.searchable = searchable
        self.jar = jar
        self.hidden = hidden
        self.isPrivate = isPrivate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name)
        self.group = try c.decodeIfPresent(String.self, forKey: .group)
        self.api = try c.decodeIfPresent(String.self, forKey: .api)
        self.playUrl = try c.decodeIfPresent(String.self, forKey: .playUrl)
        self.ext = try c.decodeIfPresent(String.self, forKey: .ext)
        self.searchable = try c.decodeIfPresent(Bool.self, forKey: .searchable)
        self.jar = try c.decodeIfPresent(String.self, forKey: .jar)
        let rawHidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        let legacyHidden = try lc.decodeIfPresent(Bool.self, forKey: .isHidden)
        self.hidden = rawHidden ?? legacyHidden
        let rawPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate)
        let legacyPrivate = try lc.decodeIfPresent(Bool.self, forKey: .legacyPrivate)
        self.isPrivate = rawPrivate ?? legacyPrivate
    }

    public static func fromDictionary(_ dict: [String: Any]) -> SiteOverride {
        func optStr(_ key: String, allowEmpty: Bool = false) -> String? {
            guard let raw = dict[key], !(raw is NSNull) else { return nil }
            let str: String
            if let s = raw as? String {
                str = s
            } else if let n = raw as? NSNumber {
                str = n.stringValue
            } else {
                return nil
            }
            if allowEmpty { return str }
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func optBool(_ keys: [String]) -> Bool? {
            for key in keys {
                guard let raw = dict[key], !(raw is NSNull) else { continue }
                if let b = raw as? Bool { return b }
                if let n = raw as? NSNumber { return n.intValue != 0 }
                if let s = raw as? String {
                    let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if ["1", "true", "yes"].contains(lower) { return true }
                    if ["0", "false", "no"].contains(lower) { return false }
                }
            }
            return nil
        }
        return SiteOverride(
            name: optStr("name"),
            group: optStr("group"),
            api: optStr("api"),
            playUrl: optStr("playUrl", allowEmpty: true),
            ext: optStr("ext", allowEmpty: true),
            searchable: optBool(["searchable"]),
            jar: optStr("jar"),
            hidden: optBool(["hidden", "isHidden"]),
            isPrivate: optBool(["isPrivate", "private"])
        )
    }

    public var isEmpty: Bool {
        name == nil
            && group == nil
            && api == nil
            && playUrl == nil
            && ext == nil
            && searchable == nil
            && jar == nil
            && hidden == nil
            && isPrivate == nil
    }

    public func applyTo(_ site: CmsSite) -> CmsSite {
        guard !isEmpty else { return site }
        var nextType = site.type
        let nextApiTrimmed = api?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nextApi = nextApiTrimmed, !nextApi.isEmpty, nextApi != site.api {
            let lower = nextApi.lowercased()
            if (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
                && !lower.hasSuffix(".js")
                && !lower.hasSuffix(".mjs")
                && !lower.hasSuffix(".py")
                && !lower.hasSuffix(".jar")
                && nextType != 0
                && nextType != 1
                && nextType != 4
            {
                nextType = lower.contains("xml") ? 0 : 1
            }
        }
        let nextPlayUrl = playUrl.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? site.playUrl
        let nextExt = ext ?? site.ext
        let nextName: String = {
            if let n = name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { return n }
            return site.name
        }()
        let nextGroup: String = {
            if let g = group?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty { return g }
            return site.group
        }()
        let nextJar: String = {
            if let j = jar?.trimmingCharacters(in: .whitespacesAndNewlines), !j.isEmpty { return j }
            return site.jar
        }()
        let nextPrivate = isPrivate ?? site.isPrivate
        return CmsSite(
            key: site.key,
            rawKey: site.rawKey,
            originalKey: site.sourceKey,
            originalApi: site.sourceApi,
            name: nextName,
            type: nextType,
            api: (nextApiTrimmed != nil && !nextApiTrimmed!.isEmpty) ? nextApiTrimmed! : site.api,
            playUrl: nextPlayUrl,
            searchable: searchable ?? site.searchable,
            ext: nextExt,
            extTooLarge: ext != nil ? (nextExt.utf16.count > CmsSite.maxExtSize) : site.extTooLarge,
            requiresParser: playUrl != nil ? !nextPlayUrl.isEmpty : site.requiresParser,
            rawExtension: ext != nil ? (nextExt.isEmpty ? nil : nextExt) : site.rawExtension,
            jar: nextJar,
            spider: site.spider,
            headers: site.headers,
            ua: site.ua,
            categories: site.categories,
            group: nextGroup,
            isPrivate: nextPrivate,
            subscriptionId: site.subscriptionId
        )
    }
}

private struct CmsParseLegacyExtObject: Decodable {
    let flag: [String]?
    let flags: [String]?
    let header: [String: String]?
    let headers: [String: String]?
}

public struct CmsParse: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(name)|\(type)|\(url)" }
    public var name: String
    public var url: String
    public var type: Int
    public var headers: [String: String]
    public var flags: [String]
    public var ext: String

    private enum CodingKeys: String, CodingKey {
        case name, url, type, headers, flags, ext
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case header, flag
    }

    public init(
        name: String = "",
        url: String = "",
        type: Int = 0,
        headers: [String: String] = [:],
        flags: [String] = [],
        ext: String = ""
    ) {
        self.name = name
        self.url = url
        self.type = type
        self.headers = headers
        self.flags = flags
        self.ext = ext
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.url = (try? c.decode(String.self, forKey: .url)) ?? ""
        if let intType = try? c.decode(Int.self, forKey: .type) {
            self.type = intType
        } else if let strType = try? c.decode(String.self, forKey: .type),
                  let parsed = Int(strType.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            self.type = parsed
        } else {
            self.type = 0
        }

        var decodedHeaders = (try? c.decode([String: String].self, forKey: .headers))
            ?? (try? lc.decode([String: String].self, forKey: .header))
            ?? [:]
        var decodedFlags = (try? c.decode([String].self, forKey: .flags))
            ?? (try? lc.decode([String].self, forKey: .flag))
            ?? []
        var decodedExt = ""
        if let extStr = try? c.decode(String.self, forKey: .ext) {
            decodedExt = extStr
        } else if let extObj = try? c.decode(CmsParseLegacyExtObject.self, forKey: .ext) {
            if decodedHeaders.isEmpty {
                decodedHeaders = extObj.headers ?? extObj.header ?? [:]
            }
            if decodedFlags.isEmpty {
                decodedFlags = extObj.flags ?? extObj.flag ?? []
            }
        }
        self.headers = decodedHeaders
        self.flags = decodedFlags
        self.ext = decodedExt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(url, forKey: .url)
        try c.encode(type, forKey: .type)
        try c.encode(headers, forKey: .headers)
        if !flags.isEmpty {
            try c.encode(flags, forKey: .flags)
        }
        if !ext.isEmpty {
            try c.encode(ext, forKey: .ext)
        }
    }
}

public struct CmsSniffRule: Codable, Hashable, Sendable {
    public var name: String
    public var hosts: [String]
    public var regex: [String]
    public var exclude: [String]
    public var script: String
    public var click: String

    private enum CodingKeys: String, CodingKey {
        case name, hosts, regex, exclude, script, click
    }

    public init(
        name: String = "",
        hosts: [String] = [],
        regex: [String] = [],
        exclude: [String] = [],
        script: String = "",
        click: String = ""
    ) {
        self.name = name
        self.hosts = hosts
        self.regex = regex
        self.exclude = exclude
        self.script = script
        self.click = click
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.hosts = try c.decodeIfPresent([String].self, forKey: .hosts) ?? []
        self.regex = try c.decodeIfPresent([String].self, forKey: .regex) ?? []
        self.exclude = try c.decodeIfPresent([String].self, forKey: .exclude) ?? []
        self.script = try c.decodeIfPresent(String.self, forKey: .script) ?? ""
        self.click = try c.decodeIfPresent(String.self, forKey: .click) ?? ""
    }

    public var isEmpty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && hosts.isEmpty
            && regex.isEmpty
            && exclude.isEmpty
            && script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && click.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var effectiveScript: String {
        let c = click.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? script.trimmingCharacters(in: .whitespacesAndNewlines) : c
    }

    public var combinedClickScript: String {
        let s = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = click.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedClick = c.isEmpty ? "" : Self.normalizeClickSnippet(c)
        if !s.isEmpty && !normalizedClick.isEmpty {
            return s == normalizedClick ? s : "\(s)\n\(normalizedClick)"
        }
        return !s.isEmpty ? s : normalizedClick
    }

    private static func normalizeClickSnippet(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let looksLikeJs = trimmed.contains("(")
            || trimmed.contains(";")
            || trimmed.contains("=")
            || trimmed.contains("{")
            || trimmed.contains("=>")
            || trimmed.contains("\n")
        if looksLikeJs { return trimmed }
        if let jsonData = try? JSONSerialization.data(withJSONObject: [trimmed]),
           let arr = String(data: jsonData, encoding: .utf8),
           arr.count >= 2
        {
            let quoted = String(arr.dropFirst().dropLast())
            return "try{var _el=document.querySelector(\(quoted));if(_el)_el.click();}catch(_){}"
        }
        return ""
    }

    public func matchesHost(_ host: String) -> Bool {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedHost.isEmpty, !hosts.isEmpty else { return false }
        for rawPattern in hosts {
            let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !pattern.isEmpty else { continue }
            if pattern == "*" { return true }
            if pattern.hasPrefix("*.") {
                let suffix = String(pattern.dropFirst(2))
                if !suffix.isEmpty && (normalizedHost == suffix || normalizedHost.hasSuffix(".\(suffix)")) {
                    return true
                }
                continue
            }
            if pattern.hasPrefix(".") {
                let suffix = String(pattern.dropFirst())
                if !suffix.isEmpty && (normalizedHost == suffix || normalizedHost.hasSuffix(".\(suffix)")) {
                    return true
                }
                continue
            }
            if pattern.contains("*") {
                let escaped = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*")
                if let re = try? NSRegularExpression(pattern: "^\(escaped)$", options: [.caseInsensitive]),
                   re.firstMatch(in: normalizedHost, range: NSRange(normalizedHost.startIndex..., in: normalizedHost)) != nil
                {
                    return true
                }
                continue
            }
            if normalizedHost == pattern || normalizedHost.hasSuffix(".\(pattern)") {
                return true
            }
        }
        return false
    }

    public static func fromDictionary(_ dict: [String: Any]) -> CmsSniffRule {
        func strList(_ raw: Any?) -> [String] {
            if let arr = raw as? [Any] {
                return arr.compactMap { item -> String? in
                    guard !(item is NSNull) else { return nil }
                    let s = String(describing: item).trimmingCharacters(in: .whitespacesAndNewlines)
                    return s.isEmpty ? nil : s
                }
            }
            if let s = raw as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? [] : [trimmed]
            }
            return []
        }
        return CmsSniffRule(
            name: (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            hosts: strList(dict["hosts"] ?? dict["host"]),
            regex: strList(dict["regex"]),
            exclude: strList(dict["exclude"] ?? dict["excludes"]),
            script: (dict["script"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            click: (dict["click"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )
    }

    public func toDictionary() -> [String: Any] {
        var out: [String: Any] = [:]
        if !name.isEmpty { out["name"] = name }
        if !hosts.isEmpty { out["hosts"] = hosts }
        if !regex.isEmpty { out["regex"] = regex }
        if !exclude.isEmpty { out["exclude"] = exclude }
        if !script.isEmpty { out["script"] = script }
        if !click.isEmpty { out["click"] = click }
        return out
    }
}

public struct CmsSite: Codable, Hashable, Identifiable, Sendable {
    public static let statusOk = "ok"
    public static let statusNeedsJar = "needs-jar"
    public static let statusUnsupportedType = "unsupported-type"
    public static let statusAdapterMissing = "adapter-missing"
    public static let statusExtTooLarge = "ext-too-large"
    public static let statusCustomSiteUrl = "custom-site-url"
    public static let statusParserRequired = "parser-required"
    public static let statusCatPawNodeRequired = "catpaw-node-required"
    public static let statusPythonRuntimeRequired = "python-runtime-required"
    public static let maxExtSize = 128 * 1024

    public static let scopedSiteKeyPrefix = "sub::"

    public static func canonicalScopedKey(rawKey: String, subscriptionId: String) -> String {
        let cleanRaw = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSub = subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSub.isEmpty else { return cleanRaw }
        if cleanRaw.hasPrefix(scopedSiteKeyPrefix) { return cleanRaw }
        return "\(scopedSiteKeyPrefix)\(cleanSub)::\(cleanRaw)"
    }

    public static func parseScopedKey(_ siteKey: String) -> (subscriptionId: String, rawKey: String)? {
        guard siteKey.hasPrefix(scopedSiteKeyPrefix) else { return nil }
        let rest = siteKey.dropFirst(scopedSiteKeyPrefix.count)
        guard let sep = rest.range(of: "::") else { return nil }
        let subId = String(rest[..<sep.lowerBound])
        let raw = String(rest[sep.upperBound...])
        guard !subId.isEmpty, !raw.isEmpty else { return nil }
        return (subId, raw)
    }

    public var id: String { key }
    public var key: String
    public var rawKey: String
    public var originalKey: String?
    public var originalApi: String?
    public var name: String
    public var type: Int
    public var api: String
    public var playUrl: String
    public var searchable: Bool
    public var ext: String
    public var extTooLarge: Bool
    public var requiresParser: Bool
    public var rawExtension: String?
    public var jar: String
    public var spider: String
    public var headers: [String: String]
    public var ua: String
    public var categories: [String]
    public var group: String
    public var isPrivate: Bool
    public var subscriptionId: String

    public var sourceKey: String { originalKey ?? rawKey }
    public var sourceApi: String { originalApi ?? api }

    private enum CodingKeys: String, CodingKey {
        case key, rawKey, originalKey, originalApi, name, type, api, playUrl, searchable
        case ext, extTooLarge, requiresParser, rawExtension, jar, spider, headers, ua
        case categories, group, isPrivate, subscriptionId
    }

    public init(
        key: String,
        rawKey: String? = nil,
        originalKey: String? = nil,
        originalApi: String? = nil,
        name: String,
        type: Int,
        api: String,
        playUrl: String = "",
        searchable: Bool = true,
        ext: String = "",
        extTooLarge: Bool = false,
        requiresParser: Bool = false,
        rawExtension: String? = nil,
        jar: String = "",
        spider: String = "",
        headers: [String: String] = [:],
        ua: String = "",
        categories: [String] = [],
        group: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = ""
    ) {
        self.key = key
        self.rawKey = rawKey ?? CmsSite.parseScopedKey(key)?.rawKey ?? key
        self.originalKey = originalKey
        self.originalApi = originalApi
        self.name = name
        self.type = type
        self.api = api
        self.playUrl = playUrl
        self.searchable = searchable
        self.ext = ext
        self.extTooLarge = extTooLarge
        self.requiresParser = requiresParser
        self.rawExtension = rawExtension
        self.jar = jar
        self.spider = spider
        self.headers = headers
        self.ua = ua
        self.categories = categories
        self.group = group
        self.isPrivate = isPrivate
        self.subscriptionId = subscriptionId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKey = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        self.key = decodedKey
        self.rawKey = try c.decodeIfPresent(String.self, forKey: .rawKey)
            ?? CmsSite.parseScopedKey(decodedKey)?.rawKey
            ?? decodedKey
        self.originalKey = try c.decodeIfPresent(String.self, forKey: .originalKey)
        self.originalApi = try c.decodeIfPresent(String.self, forKey: .originalApi)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        if let intType = try? c.decode(Int.self, forKey: .type) {
            self.type = intType
        } else if let strType = try? c.decode(String.self, forKey: .type),
                  let parsed = Int(strType.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            self.type = parsed
        } else {
            self.type = 1
        }
        self.api = try c.decodeIfPresent(String.self, forKey: .api) ?? ""
        self.playUrl = try c.decodeIfPresent(String.self, forKey: .playUrl) ?? ""
        self.searchable = try c.decodeIfPresent(Bool.self, forKey: .searchable) ?? true
        self.ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? ""
        self.extTooLarge = try c.decodeIfPresent(Bool.self, forKey: .extTooLarge) ?? false
        self.requiresParser = try c.decodeIfPresent(Bool.self, forKey: .requiresParser) ?? false
        self.rawExtension = try c.decodeIfPresent(String.self, forKey: .rawExtension)
        self.jar = try c.decodeIfPresent(String.self, forKey: .jar) ?? ""
        self.spider = try c.decodeIfPresent(String.self, forKey: .spider) ?? ""
        self.headers = (try? c.decode([String: String].self, forKey: .headers)) ?? [:]
        self.ua = try c.decodeIfPresent(String.self, forKey: .ua) ?? ""
        self.categories = (try? c.decode([String].self, forKey: .categories)) ?? []
        self.group = try c.decodeIfPresent(String.self, forKey: .group) ?? "默认分组"
        self.isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        self.subscriptionId = try c.decodeIfPresent(String.self, forKey: .subscriptionId) ?? ""
    }

    public var pluginReference: String {
        !jar.isEmpty ? jar : spider
    }

    public var isExtTooLarge: Bool {
        extTooLarge || ext.utf16.count > Self.maxExtSize
    }

    public var isHttpApi: Bool {
        let lower = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    public var isM3uVodApi: Bool {
        api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("m3u_vod://")
    }

    public var isCatPaw: Bool {
        api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("catpaw://")
    }

    public var isExternalMediaLibrary: Bool {
        let lower = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefixes = [
            "emby://account/",
            "jellyfin://account/",
            "plex://account/",
            "webdavlib://account/",
            "alist://account/",
            "smbnas://account/",
            "localfile://account/",
            "cloudlib://account/",
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    /// True when `site` is either a configured native external media library (`emby://account/...`,
    /// `alist://account/...`, `webdavlib://account/...`, etc.) OR a TVBox CSP external media library
    /// marker (`csp_Emby`, `csp_EmbyGuard`, `csp_AList`, `csp_AListGuard`, `csp_WebDAV`, `csp_WebDAVGuard`).
    public var isExternalLibrarySite: Bool {
        if isExternalMediaLibrary { return true }
        let candidates = Self.cspVariantCandidates(api)
        return candidates.contains { cand in
            cand == "csp_emby"
                || cand == "csp_alist"
                || cand == "csp_webdav"
                || cand == "csp_embyguard"
                || cand == "csp_alistguard"
                || cand == "csp_webdavguard"
                || cand.hasPrefix("csp_emby")
                || cand.hasPrefix("csp_alist")
                || cand.hasPrefix("csp_webdav")
        }
    }

    private var cleanApiPath: String {
        let trimmed = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let noFragment = trimmed.components(separatedBy: "#").first ?? trimmed
        let noQuery = noFragment.components(separatedBy: "?").first ?? noFragment
        return noQuery
    }

    public var isJavaScriptSource: Bool {
        api == "csp_LocalScript.js"
            || (type == 3 && isHttpApi && (cleanApiPath.hasSuffix(".js") || cleanApiPath.hasSuffix(".mjs")))
    }

    public var isPythonSource: Bool {
        api == "csp_LocalScript.py"
            || (type == 3 && isHttpApi && cleanApiPath.hasSuffix(".py"))
    }

    public var isRemoteScriptSource: Bool {
        type == 3
            && isHttpApi
            && !cleanApiPath.hasSuffix(".jar")
            && !cleanApiPath.hasSuffix(".py")
    }

    /// Canonical `csp_*` base APIs whose trailing token (`v2`/`v3`/`2`/`lite`) is part of
    /// the core protocol identifier and must NOT be stripped further.
    private static let protectedCspBaseApis: Set<String> = [
        "csp_appv2",
        "csp_appv3",
        "csp_appysv2",
        "csp_xbiubiu2",
        "csp_biubiu2",
        "csp_liteapple",
        "csp_appget2",
        "csp_appgetv2",
    ]

    private static let cspVariantSuffixes: [String] = [
        "guard", "ultra", "plus", "lite", "uhd", "pro", "max", "new", "vip", "4k", "v2", "v3", "hd",
    ]

    /// Iteratively strips common TVBox community variant suffixes (`Guard`, `4K`, `Pro`, `Max`,
    /// `Plus`, `V2`, `V3`, `New`, `VIP`, `HD`, `UHD`, `Ultra`, `Lite`, with optional `_`/`-`
    /// separators) from `csp_*` APIs while preserving canonical base identifiers such as
    /// `csp_appv2`, `csp_appysv2`, `csp_xbiubiu2`, and `csp_liteapple`.
    public static func stripCspVariantSuffixes(_ rawApi: String) -> String {
        cspVariantCandidates(rawApi).last
            ?? rawApi.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Returns ordered `csp_*` lookup candidates starting with the exact lowercased API,
    /// followed by each progressively stripped variant down to `stripCspVariantSuffixes`.
    public static func cspVariantCandidates(_ rawApi: String) -> [String] {
        let exact = rawApi.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !exact.isEmpty else { return [] }
        guard exact.hasPrefix("csp_") else { return [exact] }

        var candidates: [String] = [exact]
        var seen: Set<String> = [exact]
        var current = exact

        for _ in 0..<8 {
            if protectedCspBaseApis.contains(current) {
                break
            }
            var strippedNext: String?
            for suffix in cspVariantSuffixes {
                if current.hasSuffix(suffix) {
                    var candidate = String(current.dropLast(suffix.count))
                    while candidate.hasSuffix("_") || candidate.hasSuffix("-") {
                        candidate.removeLast()
                    }
                    if candidate.count > 4 {
                        strippedNext = candidate
                        break
                    }
                }
            }
            guard let next = strippedNext, next != current else { break }
            current = next
            if seen.insert(next).inserted {
                candidates.append(next)
            }
        }
        return candidates
    }

    public var isDrpySource: Bool {
        let lower = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return api == "csp_LocalRule.js"
            || lower == "csp_drpy"
            || Self.stripCspVariantSuffixes(lower) == "csp_drpy"
            || (type == 3 && isHttpApi && (cleanApiPath.hasSuffix("drpy2.min.js") || cleanApiPath.hasSuffix("drpy2.js")))
    }

    public var isCspRuleEngine: Bool {
        CspRuleEngines.supports(self)
    }

    public var isWoggSource: Bool {
        WoggSource.supports(self)
    }

    public var isWoggNetdiskSource: Bool {
        WoggNetdiskSource.supports(self) || WoggSource.supports(self)
    }

    public var isAppGetNativeSource: Bool {
        AppGetNativeClient.supports(self)
    }

    public var isNetdiskSearchSource: Bool {
        NetdiskSearchSource.supports(self)
    }

    public var isMacCmsHtmlFallbackSource: Bool {
        MacCmsHtmlFallbackSource.supports(self)
    }

    public var isPureP2PMagnetApi: Bool {
        JarDexAnalyzer.isPureP2POnlyApi(api)
    }

    public var hasJarDexFallback: Bool {
        !pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (type == 3 || isScriptOrJarApi)
            && !isPureP2PMagnetApi
            && !isExternalLibrarySite
    }

    public var isCspBridgeBuiltin: Bool {
        CspBridge.hasBuiltinAdapter(self)
    }

    public var guardAdapterKey: String? {
        guard type == 3 else { return nil }
        for candidate in Self.cspVariantCandidates(api) {
            if let mapped = Self.guardAdapterMap[candidate] {
                return mapped
            }
        }
        return nil
    }

    public var isGuardPortedSource: Bool {
        guardAdapterKey != nil && !pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static let guardAdapterMap: [String: String] = [
        "csp_dm84guard": "dm84-v1",
        "csp_dm84": "dm84-v1",
        "csp_aueteguard": "auete-v1",
        "csp_auete": "auete-v1",
        "csp_bttwooguard": "bttwoo-v1",
        "csp_bttwoo": "bttwoo-v1",
        "csp_appgzguard": "appgz-v1",
        "csp_appgz": "appgz-v1",
        "csp_t4guard": "t4-v1",
        "csp_t4": "t4-v1",
        "csp_appttguard": "apptt-v1",
        "csp_apptt": "apptt-v1",
        "csp_fyguard": "fy-v1",
        "csp_fy": "fy-v1",
        "csp_jpysguard": "jpys-v1",
        "csp_jpys": "jpys-v1",
        "csp_jpjguard": "jpj-v1",
        "csp_jpj": "jpj-v1",
        "csp_jianpianguard": "wexjianpian-v1",
        "csp_jianpian": "wexjianpian-v1",
        "csp_nmyswvguard": "nmyswv-v1",
        "csp_nmyswv": "nmyswv-v1",
        "csp_hmysguard": "hmys-v1",
        "csp_hmys": "hmys-v1",
        "csp_app99guard": "app99-v1",
        "csp_app99": "app99-v1",
        "csp_appsxguard": "appsx-v1",
        "csp_appsx": "appsx-v1",
        "csp_newczguard": "newcz-v1",
        "csp_newcz": "newcz-v1",
        "csp_libvioguard": "libvio-v1",
        "csp_libvio": "libvio-v1",
        "csp_ygpguard": "ygp-v1",
        "csp_ygp": "ygp-v1",
        "csp_kanqiuguard": "kanqiu-v1",
        "csp_kanqiu": "kanqiu-v1",
        "csp_doubaoguard": "doubao-v1",
        "csp_doubao": "doubao-v1",
        "csp_livegzguard": "livegz-v1",
        "csp_livegz": "livegz-v1",
        "csp_allliveguard": "alllive-v1",
        "csp_alllive": "alllive-v1",
        "csp_tingshu275guard": "tingshu275-v1",
        "csp_tingshu275": "tingshu275-v1",
        "csp_yuetingguard": "yueting-v1",
        "csp_yueting": "yueting-v1",
        "csp_yitingguard": "yueting-v1",
        "csp_yiting": "yueting-v1",
        "csp_wexyitingguard": "yueting-v1",
        "csp_wexyiting": "yueting-v1",
        "csp_seedhubguard": "seedhub-v1",
        "csp_seedhub": "seedhub-v1",
        "csp_s_zpsguard": "szps-v1",
        "csp_s_zps": "szps-v1",
        "csp_ypansoguard": "ypanso-v1",
        "csp_ypanso": "ypanso-v1",
        "csp_aipan1meguard": "ypanso-v1",
        "csp_aipan1me": "ypanso-v1",
        "csp_wexaiyueyueguard": "ypanso-v1",
        "csp_wexaiyueyue": "ypanso-v1",
        "csp_soaipansooguard": "ypanso-v1",
        "csp_soaipansoo": "ypanso-v1",
        "csp_bpansoguard": "bpanso-v1",
        "csp_bpanso": "bpanso-v1",
        "csp_kkssguard": "kkss-v1",
        "csp_kkss": "kkss-v1",
        "csp_uussguard": "uuss-v1",
        "csp_uuss": "uuss-v1",
        "csp_wexappv7guard": "wexappv7-v1",
        "csp_wexappv7": "wexappv7-v1",
        "csp_wexaiguaziguard": "wexguazi-v1",
        "csp_wexaiguazi": "wexguazi-v1",
        "csp_wexaidubokuguard": "wexduboku-v1",
        "csp_wexaiduboku": "wexduboku-v1",
        "csp_wexaiwencaiguard": "wexwencai-v1",
        "csp_wexaiwencai": "wexwencai-v1",
        "csp_wexfengye4kguard": "wexfengye-v1",
        "csp_wexfengye4k": "wexfengye-v1",
        "csp_wexaifengyeguard": "wexfengye-v1",
        "csp_wexaifengye": "wexfengye-v1",
        "csp_wexaijianpianguard": "wexjianpian-v1",
        "csp_wexaijianpian": "wexjianpian-v1",
        "csp_wexaijuxiafanguard": "wexjuxiafan-v1",
        "csp_wexaijuxiafan": "wexjuxiafan-v1",
        "csp_wexaireboguard": "wexrebo-v1",
        "csp_wexairebo": "wexrebo-v1",
        "csp_wexaiboboguard": "wexbobo-v1",
        "csp_wexaibobo": "wexbobo-v1",
        "csp_wexaiikanbotguard": "wexikanbot-v1",
        "csp_wexaiikanbot": "wexikanbot-v1",
        "csp_ainewikanbotguard": "wexikanbot-v1",
        "csp_ainewikanbot": "wexikanbot-v1",
        "csp_wexaiyiysguard": "wexyiys-v1",
        "csp_wexaiyiys": "wexyiys-v1",
        "csp_ainewyiysguard": "wexyiys-v1",
        "csp_ainewyiys": "wexyiys-v1",
        "csp_wexaihanxiaoquanguard": "wexhanxiaoquan-v1",
        "csp_wexaihanxiaoquan": "wexhanxiaoquan-v1",
        "csp_hanxiaoquanguard": "wexhanxiaoquan-v1",
        "csp_hanxiaoquan": "wexhanxiaoquan-v1",
        "csp_hanmiguard": "wexhanxiaoquan-v1",
        "csp_hanmi": "wexhanxiaoquan-v1",
        "csp_hxqguard": "wexhanxiaoquan-v1",
        "csp_hxq": "wexhanxiaoquan-v1",
        "csp_ainewlibvioguard": "libvio-v1",
        "csp_ainewlibvio": "libvio-v1",
        "csp_ainewduoduoguard": "wexduoduo-v1",
        "csp_ainewduoduo": "wexduoduo-v1",
        "csp_ainewhubanguard": "wexhuban-v1",
        "csp_ainewhuban": "wexhuban-v1",
        "csp_ainewkuaiyingguard": "wexkuaiying-v1",
        "csp_ainewkuaiying": "wexkuaiying-v1",
        "csp_ainewlabiguard": "wexlabi-v1",
        "csp_ainewlabi": "wexlabi-v1",
        "csp_ainewmuouguard": "wexmuou-v1",
        "csp_ainewmuou": "wexmuou-v1",
        "csp_ainewshandianguard": "wexshandian-v1",
        "csp_ainewshandian": "wexshandian-v1",
        "csp_ainewxiaopanguard": "wexxiaopan-v1",
        "csp_ainewxiaopan": "wexxiaopan-v1",
        "csp_ainewzhizhenguard": "wexzhizhen-v1",
        "csp_ainewzhizhen": "wexzhizhen-v1",
        "csp_ainewwoggguard": "wexwogg-v1",
        "csp_ainewwogg": "wexwogg-v1",
        "csp_ainewhuajuanguard": "wexhuajuan-v1",
        "csp_ainewhuajuan": "wexhuajuan-v1",
        "csp_ainewjutouguard": "wexjutou-v1",
        "csp_ainewjutou": "wexjutou-v1",
        "csp_ainewzhinan4kguard": "wexzhinan-v1",
        "csp_ainewzhinan4k": "wexzhinan-v1",
        "csp_ainewwoniu4kguard": "wexwoniu-v1",
        "csp_ainewwoniu4k": "wexwoniu-v1",
        "csp_ainewpiankuguard": "wexpianku-v1",
        "csp_ainewpianku": "wexpianku-v1",
        "csp_aiqwmkvguard": "wexqiwei-v1",
        "csp_aiqwmkv": "wexqiwei-v1",
        "csp_ainewyidong4kguard": "wexyidong-v1",
        "csp_ainewyidong4k": "wexyidong-v1",
        "csp_soaiaipansoguard": "wexaipanso-v1",
        "csp_soaiaipanso": "wexaipanso-v1",
        "csp_soaihaiyinguard": "wexhaiyin-v1",
        "csp_soaihaiyin": "wexhaiyin-v1",
        "csp_soaiquanpanguard": "wexquanpan-v1",
        "csp_soaiquanpan": "wexquanpan-v1",
        "csp_sokakaguard": "wexkaka-v1",
        "csp_sokaka": "wexkaka-v1",
        "csp_jumitvguard": "jumitv-v1",
        "csp_jumitv": "jumitv-v1",
        "csp_animeaimoduguard": "wexmodu-v1",
        "csp_animeaimodu": "wexmodu-v1",
        "csp_duanjuaihaokanguard": "wexhaokan-v1",
        "csp_duanjuaihaokan": "wexhaokan-v1",
        "csp_duanjuaiqimiaoguard": "wexqimiao-v1",
        "csp_duanjuaiqimiao": "wexqimiao-v1",
        "csp_musicaikuwoaguard": "wexkuwoa-v1",
        "csp_musicaikuwoa": "wexkuwoa-v1",
        "csp_musicaiqingtingguard": "wexqingting-v1",
        "csp_musicaiqingting": "wexqingting-v1",
        "csp_sportaiguaziguard": "wexsportguazi-v1",
        "csp_sportaiguazi": "wexsportguazi-v1",
        "csp_sportaikafeiguard": "wexkafei-v1",
        "csp_sportaikafei": "wexkafei-v1",
        "csp_sportaikanqiutongguard": "wexkanqiutong-v1",
        "csp_sportaikanqiutong": "wexkanqiutong-v1",
        "csp_sportaikanqiuguard": "wexkanqiu-v1",
        "csp_sportaikanqiu": "wexkanqiu-v1",
        "csp_sportaiwweguard": "wexwwe-v1",
        "csp_sportaiwwe": "wexwwe-v1",
    ]

    public var isScriptOrJarApi: Bool {
        let lower = cleanApiPath
        return isRemoteScriptSource
            || lower.hasPrefix("csp_")
            || lower.hasSuffix(".js")
            || lower.hasSuffix(".mjs")
            || lower.hasSuffix(".jar")
            || lower.hasSuffix(".py")
    }

    private static let liveRoomGuardAdapterKeys: Set<String> = [
        "alllive-v1",
        "livegz-v1",
        "kanqiu-v1",
        "doubao-v1",
        "wexsportguazi-v1",
        "wexkafei-v1",
        "wexkanqiutong-v1",
        "wexkanqiu-v1",
        "wexwwe-v1",
    ]

    public var isLiveRoomSource: Bool {
        if let adapter = guardAdapterKey, Self.liveRoomGuardAdapterKeys.contains(adapter) {
            return true
        }
        let lowerApi = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let liveApiTokens = ["alllive", "livegz", "kanqiu", "doubao", "huya", "douyu", "csp_live"]
        if liveApiTokens.contains(where: { lowerApi.contains($0) }) {
            return true
        }
        let lowerName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let liveNameTokens = ["综合直播", "虎牙", "斗鱼", "看球", "体育直播", "电视直播", "alllive"]
        if liveNameTokens.contains(where: { lowerName.contains($0) }) {
            return true
        }
        return false
    }

    public var isNetdiskSite: Bool {
        let lower = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let netdiskPrefixes = [
            "csp_wogg", "csp_wobg", "csp_ali", "csp_alipan", "csp_quark", "csp_uc",
            "csp_baidu", "csp_pan", "csp_tudou", "csp_wanou", "csp_mogg", "csp_115",
            "csp_muou", "csp_zhizhen", "csp_mihdr", "csp_shandian", "csp_xiaomi",
            "csp_erxiao", "csp_ouge", "csp_labi", "csp_duoduo", "csp_huban",
            "csp_huajuan", "csp_xiaopan", "csp_kuaiying", "csp_qingying", "csp_woniu",
            "csp_zhinan", "csp_yidong", "csp_fengye", "csp_ainew",
            "csp_xunlei", "csp_guangya", "csp_tianyi", "csp_189", "csp_139",
            "csp_123", "csp_pan123", "csp_pikpak",
        ]
        return netdiskPrefixes.contains { lower.hasPrefix($0) }
    }

    public var hasQuickJsAdapter: Bool {
        isJavaScriptSource || isRemoteScriptSource || isDrpySource || isGuardPortedSource
    }

    public var isEffectivelyPrivate: Bool {
        isPrivate || group.contains("隐私") || group.contains("私密")
    }

    public var capabilityStatus: String {
        if isExtTooLarge {
            return Self.statusExtTooLarge
        }
        if isExternalMediaLibrary {
            return Self.statusOk
        }
        if isCatPaw {
            return MarcoBuildCapabilities.hasCatpaw ? Self.statusOk : Self.statusCatPawNodeRequired
        }
        if isPythonSource {
            return MarcoBuildCapabilities.hasCPython ? Self.statusOk : Self.statusPythonRuntimeRequired
        }
        if isCspRuleEngine
            || isWoggNetdiskSource
            || isAppGetNativeSource
            || isNetdiskSearchSource
            || isMacCmsHtmlFallbackSource
            || isCspBridgeBuiltin
        {
            return Self.statusOk
        }
        if (type == 3 || isScriptOrJarApi) && hasQuickJsAdapter {
            return Self.statusOk
        }
        if isM3uVodApi || (type == 4 && isHttpApi) {
            return Self.statusOk
        }
        if SpiderPluginRegistry.shared.hasPluginOrGatewaySupport(for: self) {
            return Self.statusOk
        }
        if key == "mydrive" {
            return Self.statusUnsupportedType
        }
        if isPureP2PMagnetApi {
            return Self.statusNeedsJar
        }
        if hasJarDexFallback {
            return Self.statusOk
        }
        if (type == 3 || isScriptOrJarApi) && isNetdiskSite {
            return Self.statusAdapterMissing
        }
        if type == 3 || isScriptOrJarApi {
            return Self.statusNeedsJar
        }
        if type != 0 && type != 1 && type != 4 && !(type == -1 && isHttpApi) {
            return Self.statusUnsupportedType
        }
        if !isHttpApi {
            return Self.statusCustomSiteUrl
        }
        return Self.statusOk
    }

    public var supported: Bool {
        capabilityStatus == Self.statusOk
    }

    public static func capabilityReason(_ status: String) -> String {
        switch status {
        case statusOk:
            return "正常可用"
        case statusCatPawNodeRequired:
            return "当前构建未包含 CatPaw Node.js 本机运行时，请安装完整版 IPA"
        case statusPythonRuntimeRequired:
            return "当前轻量模式未嵌入 CPython 运行时，请安装完整版 IPA"
        case statusNeedsJar:
            return "此来源依赖 Android JAR / 原生插件运行环境，可配置蜘蛛网关运行"
        case statusUnsupportedType:
            return "暂不支持此类型来源，已保留在列表中"
        case statusAdapterMissing:
            return "此网盘源插件尚未适配当前设备"
        case statusExtTooLarge:
            return "扩展参数超过 128 KB 上限，无法加载"
        case statusCustomSiteUrl:
            return "此来源不是可直接请求的 HTTP(S) CMS"
        case statusParserRequired:
            return "需要解析器，当前环境缺少可用解析配置"
        default:
            return "此来源暂不可用"
        }
    }

    public var unsupportedReason: String {
        let status = capabilityStatus
        if status == Self.statusNeedsJar && isPureP2PMagnetApi {
            return "此来源依赖 Android 私有 P2P / 磁力底层库，iOS 沙盒暂不支持直连，可配置蜘蛛网关运行"
        }
        return Self.capabilityReason(status)
    }

    public var isBannerNoticeSite: Bool {
        CspBridge.isBannerNoticeSite(self)
    }

    public var isPickerHiddenUtilitySite: Bool {
        CspBridge.isPickerHiddenUtilitySite(self)
    }

    public var isDoubanSearchUtilitySite: Bool {
        CspBridge.isDoubanSearchUtilitySite(self)
    }

    public var isGuideOrDirectorySite: Bool {
        CspBridge.isGuideOrDirectorySite(self)
    }

    public var isPrimaryPlayableVodSite: Bool {
        CspBridge.isPrimaryPlayableVodSite(self)
    }
}

public struct CmsCategory: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var parentId: String

    public init(id: String, name: String, parentId: String = "") {
        self.id = id
        self.name = name
        self.parentId = parentId
    }

    public var isTopLevel: Bool {
        parentId.isEmpty || parentId == "0"
    }
}

public struct CmsFilterOption: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct CmsFilterGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: String { key }
    public var key: String
    public var name: String
    public var options: [CmsFilterOption]

    public init(key: String, name: String, options: [CmsFilterOption] = []) {
        self.key = key
        self.name = name
        self.options = options
    }
}

public struct ExternalSubtitleTrack: Codable, Hashable, Sendable {
    public var title: String
    public var language: String
    public var format: String
    public var url: String
    public var headers: [String: String]
    public var isDefault: Bool
    public var allowInvalidCert: Bool

    private enum CodingKeys: String, CodingKey {
        case title, language, format, url, headers, isDefault, allowInvalidCert
    }

    public init(
        title: String,
        language: String = "",
        format: String = "",
        url: String,
        headers: [String: String] = [:],
        isDefault: Bool = false,
        allowInvalidCert: Bool = false
    ) {
        self.title = title
        self.language = language
        self.format = format
        self.url = url
        self.headers = headers
        self.isDefault = isDefault
        self.allowInvalidCert = allowInvalidCert
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
        self.format = try c.decodeIfPresent(String.self, forKey: .format) ?? ""
        self.url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        self.isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        self.allowInvalidCert = try c.decodeIfPresent(Bool.self, forKey: .allowInvalidCert) ?? false
    }
}

public struct EmbyPlaybackSessionMetadata: Codable, Hashable, Sendable {
    public var accountKey: String
    public var isJellyfin: Bool
    public var baseUrl: String
    public var userId: String
    public var accessToken: String
    public var deviceId: String
    public var allowInvalidCert: Bool
    public var itemId: String
    public var mediaSourceId: String
    public var playSessionId: String
    public var playMethod: String
    public var canSeek: Bool
    public var resumePositionMs: Int64

    private enum CodingKeys: String, CodingKey {
        case accountKey, isJellyfin, baseUrl, userId, accessToken, deviceId, allowInvalidCert
        case itemId, mediaSourceId, playSessionId, playMethod, canSeek, resumePositionMs
    }

    public init(
        accountKey: String,
        isJellyfin: Bool = false,
        baseUrl: String,
        userId: String,
        accessToken: String,
        deviceId: String,
        allowInvalidCert: Bool = false,
        itemId: String,
        mediaSourceId: String,
        playSessionId: String,
        playMethod: String = "DirectStream",
        canSeek: Bool = true,
        resumePositionMs: Int64 = 0
    ) {
        self.accountKey = accountKey
        self.isJellyfin = isJellyfin
        self.baseUrl = baseUrl
        self.userId = userId
        self.accessToken = accessToken
        self.deviceId = deviceId
        self.allowInvalidCert = allowInvalidCert
        self.itemId = itemId
        self.mediaSourceId = mediaSourceId
        self.playSessionId = playSessionId
        self.playMethod = playMethod
        self.canSeek = canSeek
        self.resumePositionMs = max(0, resumePositionMs)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.accountKey = try c.decodeIfPresent(String.self, forKey: .accountKey) ?? ""
        self.isJellyfin = try c.decodeIfPresent(Bool.self, forKey: .isJellyfin) ?? false
        self.baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
        self.userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        self.accessToken = try c.decodeIfPresent(String.self, forKey: .accessToken) ?? ""
        self.deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        self.allowInvalidCert = try c.decodeIfPresent(Bool.self, forKey: .allowInvalidCert) ?? false
        self.itemId = try c.decodeIfPresent(String.self, forKey: .itemId) ?? ""
        self.mediaSourceId = try c.decodeIfPresent(String.self, forKey: .mediaSourceId) ?? ""
        self.playSessionId = try c.decodeIfPresent(String.self, forKey: .playSessionId) ?? ""
        self.playMethod = try c.decodeIfPresent(String.self, forKey: .playMethod) ?? "DirectStream"
        self.canSeek = try c.decodeIfPresent(Bool.self, forKey: .canSeek) ?? true
        self.resumePositionMs = max(0, try c.decodeIfPresent(Int64.self, forKey: .resumePositionMs) ?? 0)
    }
}

public struct LocalImportedMediaFile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var path: String
    public var bookmarkBase64: String
    public var sizeBytes: Int64
    public var addedAt: Int64

    public init(
        id: String = UUID().uuidString,
        name: String,
        path: String,
        bookmarkBase64: String = "",
        sizeBytes: Int64 = 0,
        addedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.bookmarkBase64 = bookmarkBase64
        self.sizeBytes = max(0, sizeBytes)
        self.addedAt = max(0, addedAt)
    }
}

public struct CmsEpisode: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(name)|\(url)" }
    public var name: String
    public var url: String
    public var headers: [String: String]
    public var originalFileName: String
    public var directoryPath: String
    public var nameIsGenerated: Bool
    public var subtitleUrls: [String]
    public var allowInvalidCert: Bool
    public var externalSubtitles: [ExternalSubtitleTrack]
    public var containerHint: String
    public var audioCodecHint: String
    public var embyPlaybackSession: EmbyPlaybackSessionMetadata?

    private enum CodingKeys: String, CodingKey {
        case name, url, headers, originalFileName, directoryPath, nameIsGenerated, subtitleUrls
        case allowInvalidCert, externalSubtitles, containerHint, audioCodecHint, embyPlaybackSession
    }

    public init(
        name: String,
        url: String,
        headers: [String: String] = [:],
        originalFileName: String = "",
        directoryPath: String = "",
        nameIsGenerated: Bool = false,
        subtitleUrls: [String] = [],
        allowInvalidCert: Bool = false,
        externalSubtitles: [ExternalSubtitleTrack] = [],
        containerHint: String = "",
        audioCodecHint: String = "",
        embyPlaybackSession: EmbyPlaybackSessionMetadata? = nil
    ) {
        self.name = name
        self.url = url
        self.headers = headers
        self.originalFileName = originalFileName
        self.directoryPath = directoryPath
        self.nameIsGenerated = nameIsGenerated
        self.subtitleUrls = subtitleUrls
        self.allowInvalidCert = allowInvalidCert
        self.externalSubtitles = externalSubtitles
        self.containerHint = containerHint
        self.audioCodecHint = audioCodecHint
        self.embyPlaybackSession = embyPlaybackSession
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decode(String.self, forKey: .name)
        self.url = try c.decode(String.self, forKey: .url)
        self.headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        self.originalFileName = try c.decodeIfPresent(String.self, forKey: .originalFileName) ?? ""
        self.directoryPath = try c.decodeIfPresent(String.self, forKey: .directoryPath) ?? ""
        self.nameIsGenerated = try c.decodeIfPresent(Bool.self, forKey: .nameIsGenerated) ?? false
        self.subtitleUrls = try c.decodeIfPresent([String].self, forKey: .subtitleUrls) ?? []
        self.allowInvalidCert = try c.decodeIfPresent(Bool.self, forKey: .allowInvalidCert) ?? false
        self.externalSubtitles = try c.decodeIfPresent([ExternalSubtitleTrack].self, forKey: .externalSubtitles) ?? []
        self.containerHint = try c.decodeIfPresent(String.self, forKey: .containerHint) ?? ""
        self.audioCodecHint = try c.decodeIfPresent(String.self, forKey: .audioCodecHint) ?? ""
        self.embyPlaybackSession = try c.decodeIfPresent(EmbyPlaybackSessionMetadata.self, forKey: .embyPlaybackSession)
    }

    public var isScriptEpisode: Bool {
        url.hasPrefix("mmjs://play?")
            || url.hasPrefix("mmpy://play?")
            || url.hasPrefix("mmcsp://play?")
            || url.hasPrefix("mmt4://play?")
            || url.hasPrefix("mmgw://play?")
            || url.hasPrefix("mmpaw://play?")
    }

    public var isExternalLibraryUrl: Bool {
        let lower = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("mmemby://")
            || lower.hasPrefix("mmjellyfin://")
            || lower.hasPrefix("mmplex://")
            || lower.hasPrefix("mmwebdav://")
            || lower.hasPrefix("mmalist://")
            || lower.hasPrefix("mmsmb://")
            || lower.hasPrefix("mmlocal://")
            || lower.hasPrefix("mmcloudlib://")
    }

    public var isNetdiskUrl: Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = URL(string: trimmed),
           let scheme = parsed.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = parsed.host?.lowercased(),
           (host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]")
        {
            return false
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmquark://")
            || lower.hasPrefix("mmuc://")
            || lower.hasPrefix("mmali://")
            || lower.hasPrefix("mmbaidu://")
            || lower.hasPrefix("mmwogg://")
            || lower.hasPrefix("mmcloud://")
            || lower.hasPrefix("mmshare://")
            || lower.hasPrefix("mm115://")
            || lower.hasPrefix("mmxunlei://")
            || lower.hasPrefix("mmguangya://")
            || lower.hasPrefix("mmtianyi://")
            || lower.hasPrefix("mmyidong://")
            || lower.hasPrefix("mmpan123://")
            || lower.hasPrefix("mm123://")
            || lower.hasPrefix("mmpikpak://")
            || lower.hasPrefix("push://")
        {
            return true
        }
        let sharePatterns = [
            "pan.quark.cn/s/",
            "drive.quark.cn/s/",
            "pan.quark.com/s/",
            "quark.cn/s/",
            "drive.uc.cn/s/",
            "fast.uc.cn/s/",
            "pan.baidu.com/s/",
            "pan.baidu.com/share/init",
            "alipan.com/s/",
            "aliyundrive.com/s/",
            "115.com/s/",
            "115cdn.com/s/",
            "anxia.com/s/",
            "pan.xunlei.com/s/",
            "guangyapan.com/",
            "cloud.189.cn/",
            "189.cn/",
            "caiyun.139.com/",
            "yun.139.com/",
            "123pan.com/s/",
            "123pan.cn/s/",
            "123684.com/s/",
            "123865.com/s/",
            "123912.com/s/",
            "123592.com/s/",
            "mypikpak.com/s/",
            "mypikpak.net/s/",
        ]
        return sharePatterns.contains { lower.contains($0) }
    }

    public var isDirectPlayable: Bool {
        if isNetdiskUrl || isExternalLibraryUrl || isScriptEpisode {
            return false
        }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") || trimmed.lowercased().hasPrefix("file://") {
            return true
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("rtmp://")
            || lower.hasPrefix("rtsp://")
        else {
            return false
        }
        // These endpoints return HTML or JSON wrappers and MUST pass through CspBridge/CmsClient play resolution.
        if lower.contains("tuxiaobei.com/play/")
            || lower.contains("youlai.cn/jijiu/article/")
            || lower.contains("api.bilibili.com/x/player/playurl")
        {
            return false
        }
        let noFragment = lower.components(separatedBy: "#").first ?? lower
        let pathOnly = noFragment.components(separatedBy: "?").first ?? noFragment
        if pathOnly.hasSuffix(".html") || pathOnly.hasSuffix(".htm") || pathOnly.contains("/share/") {
            return false
        }
        if pathOnly.contains("/play/") {
            let directExts = [".m3u8", ".m3u", ".mp4", ".flv", ".mkv", ".ts", ".webm", ".mpd", ".mov", ".avi"]
            if !directExts.contains(where: { pathOnly.hasSuffix($0) }) {
                return false
            }
        }
        return true
    }
}

public struct CmsLine: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var episodes: [CmsEpisode]

    private enum CodingKeys: String, CodingKey {
        case id, name, episodes
    }

    public init(id: String? = nil, name: String, episodes: [CmsEpisode]) {
        self.id = id ?? name
        self.name = name
        self.episodes = episodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? name
        self.name = name
        self.episodes = try c.decodeIfPresent([CmsEpisode].self, forKey: .episodes) ?? []
    }

    public var isM3u8Preferred: Bool {
        name.lowercased().contains("m3u8")
            || (episodes.first?.url.lowercased().contains(".m3u8") ?? false)
    }

    public var netdiskDriveKey: String? {
        let lowerName = name.lowercased()
        let firstUrl = episodes.first?.url.lowercased() ?? ""
        if firstUrl.hasPrefix("mmquark://") || firstUrl.hasPrefix("mmwogg://quark") || firstUrl.hasPrefix("mmcloud://quark")
            || firstUrl.contains("quark.cn") || firstUrl.contains("pan.quark.com")
            || lowerName.contains("夸父") || lowerName.contains("夸克") || lowerName.contains("quark")
        {
            return "quark"
        }
        if firstUrl.hasPrefix("mmuc://") || firstUrl.hasPrefix("mmwogg://uc") || firstUrl.hasPrefix("mmcloud://uc")
            || firstUrl.contains("drive.uc.cn") || firstUrl.contains("fast.uc.cn")
            || lowerName.contains("优汐") || lowerName.contains("uc网盘") || lowerName.contains("uc原画") || lowerName.contains("uc ") || lowerName == "uc"
        {
            return "uc"
        }
        if firstUrl.hasPrefix("mmbaidu://") || firstUrl.hasPrefix("mmwogg://baidu") || firstUrl.hasPrefix("mmcloud://baidu")
            || firstUrl.contains("pan.baidu.com")
            || lowerName.contains("嘟嘟") || lowerName.contains("百度") || lowerName.contains("baidu")
        {
            return "baidu"
        }
        if firstUrl.hasPrefix("mmali://") || firstUrl.hasPrefix("mmwogg://ali") || firstUrl.hasPrefix("mmcloud://ali")
            || firstUrl.contains("alipan.com") || firstUrl.contains("aliyundrive.com")
            || lowerName.contains("阿狸") || lowerName.contains("阿里") || lowerName.contains("alipan") || lowerName.contains("aliyundrive")
        {
            return "ali"
        }
        if firstUrl.hasPrefix("mm115://") || firstUrl.hasPrefix("mmwogg://115") || firstUrl.hasPrefix("mmcloud://115")
            || firstUrl.contains("115.com/s/") || firstUrl.contains("115cdn.com/s/") || firstUrl.contains("anxia.com/s/")
            || lowerName.contains("115")
        {
            return "115"
        }
        if firstUrl.hasPrefix("mmxunlei://") || firstUrl.hasPrefix("mmwogg://xunlei") || firstUrl.hasPrefix("mmcloud://xunlei")
            || firstUrl.contains("pan.xunlei.com")
            || lowerName.contains("迅雷") || lowerName.contains("xunlei") || lowerName.contains("thunder")
        {
            return "xunlei"
        }
        if firstUrl.hasPrefix("mmguangya://") || firstUrl.hasPrefix("mmwogg://guangya") || firstUrl.hasPrefix("mmcloud://guangya")
            || firstUrl.contains("guangyapan.com")
            || lowerName.contains("光鸭") || lowerName.contains("guangya")
        {
            return "guangya"
        }
        if firstUrl.hasPrefix("mmtianyi://") || firstUrl.hasPrefix("mmwogg://tianyi") || firstUrl.hasPrefix("mmcloud://tianyi")
            || firstUrl.contains("cloud.189.cn") || firstUrl.contains("189.cn/")
            || lowerName.contains("天翼") || lowerName.contains("tianyi") || lowerName.contains("189云") || lowerName.contains("189网盘")
        {
            return "tianyi"
        }
        if firstUrl.hasPrefix("mmyidong://") || firstUrl.hasPrefix("mmwogg://yidong") || firstUrl.hasPrefix("mmcloud://yidong")
            || firstUrl.contains("caiyun.139.com") || firstUrl.contains("yun.139.com")
            || lowerName.contains("移动云") || lowerName.contains("移动网盘") || lowerName.contains("和彩云")
            || lowerName.contains("彩云") || lowerName.contains("yidong") || lowerName.contains("caiyun")
            || lowerName.contains("139云") || lowerName.contains("139网盘") || lowerName.contains("我的移动")
            || lowerName.contains("4k 网盘 · 移动")
        {
            return "yidong"
        }
        if firstUrl.hasPrefix("mmpan123://") || firstUrl.hasPrefix("mm123://")
            || firstUrl.hasPrefix("mmwogg://pan123") || firstUrl.hasPrefix("mmcloud://pan123")
            || firstUrl.hasPrefix("mmwogg://123") || firstUrl.hasPrefix("mmcloud://123")
            || firstUrl.contains("123pan.com") || firstUrl.contains("123pan.cn")
            || firstUrl.contains("123684.com") || firstUrl.contains("123865.com")
            || firstUrl.contains("123912.com") || firstUrl.contains("123592.com")
            || lowerName.contains("123云盘") || lowerName.contains("123 云盘") || lowerName.contains("123网盘")
            || lowerName.contains("123pan") || lowerName.contains("pan123") || lowerName.contains("123原画")
            || lowerName.contains("我的 123") || lowerName.contains("我的123") || lowerName.contains("4k 网盘 · 123")
        {
            return "pan123"
        }
        if firstUrl.hasPrefix("mmpikpak://") || firstUrl.hasPrefix("mmwogg://pikpak") || firstUrl.hasPrefix("mmcloud://pikpak")
            || firstUrl.contains("mypikpak.com") || firstUrl.contains("mypikpak.net")
            || lowerName.contains("pikpak")
        {
            return "pikpak"
        }
        return nil
    }

    public var isNetdiskLine: Bool {
        netdiskDriveKey != nil || (episodes.first?.isNetdiskUrl ?? false)
    }
}

public struct SourceVerificationChallenge: Hashable, Sendable {
    public var id: String
    public var mime: String
    public var imageData: Data
    public var hint: String

    public init(id: String, mime: String = "image/png", imageData: Data, hint: String = "") {
        self.id = id
        self.mime = mime
        self.imageData = imageData
        self.hint = hint
    }
}

public enum SourceVerificationError: LocalizedError, Equatable, Sendable {
    case required(siteKey: String, siteName: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .required(_, let siteName, let message):
            return message.isEmpty ? "「\(siteName)」需要完成人机验证后继续" : message
        }
    }
}

public struct CmsVideo: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var poster: String
    public var remarks: String
    public var year: String
    public var area: String
    public var actor: String
    public var director: String
    public var description: String
    public var tag: String
    public var doubanScore: Double?
    public var rtScore: Int?
    public var lines: [CmsLine]
    public var sourceWarnings: [String]
    public var backdropUrl: String
    public var logoUrl: String

    private enum CodingKeys: String, CodingKey {
        case id, title, poster, remarks, year, area, actor, director
        case description, tag, doubanScore, rtScore, lines, sourceWarnings
        case backdropUrl, logoUrl
    }

    public init(
        id: String,
        title: String,
        poster: String = "",
        remarks: String = "",
        year: String = "",
        area: String = "",
        actor: String = "",
        director: String = "",
        description: String = "",
        tag: String = "",
        doubanScore: Double? = nil,
        rtScore: Int? = nil,
        lines: [CmsLine] = [],
        sourceWarnings: [String] = [],
        backdropUrl: String = "",
        logoUrl: String = ""
    ) {
        self.id = id
        self.title = title
        self.poster = poster
        self.remarks = remarks
        self.year = year
        self.area = area
        self.actor = actor
        self.director = director
        self.description = description
        self.tag = tag
        self.doubanScore = doubanScore
        self.rtScore = rtScore
        self.lines = lines
        self.sourceWarnings = sourceWarnings
        self.backdropUrl = backdropUrl
        self.logoUrl = logoUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        self.remarks = try c.decodeIfPresent(String.self, forKey: .remarks) ?? ""
        self.year = try c.decodeIfPresent(String.self, forKey: .year) ?? ""
        self.area = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        self.actor = try c.decodeIfPresent(String.self, forKey: .actor) ?? ""
        self.director = try c.decodeIfPresent(String.self, forKey: .director) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? ""
        self.doubanScore = try c.decodeIfPresent(Double.self, forKey: .doubanScore)
        self.rtScore = try c.decodeIfPresent(Int.self, forKey: .rtScore)
        self.lines = try c.decodeIfPresent([CmsLine].self, forKey: .lines) ?? []
        self.sourceWarnings = try c.decodeIfPresent([String].self, forKey: .sourceWarnings) ?? []
        self.backdropUrl = try c.decodeIfPresent(String.self, forKey: .backdropUrl) ?? ""
        self.logoUrl = try c.decodeIfPresent(String.self, forKey: .logoUrl) ?? ""
    }

    /// Lowercased placeholder labels emitted by some spider/NAS sources for non-directory items
    /// that must never leak into Home poster card badges or subtitles.
    public static let nonDirectoryDirtyRemarkTokens: Set<String> = [
        "folder",
        "dir",
        "directory",
    ]

    /// True when this video entry represents a browsable directory/folder item rather than a playable title.
    public var isDirectoryItem: Bool {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "media-folder"
    }

    /// Strips dirty `"folder"` / `"dir"` / `"directory"` labels from non-directory video remarks or subtitles.
    public static func sanitizeNonDirectoryLabel(_ raw: String, isDirectory: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if !isDirectory && nonDirectoryDirtyRemarkTokens.contains(trimmed.lowercased()) {
            return ""
        }
        return trimmed
    }

    /// Remarks string with non-directory `"folder"` / `"dir"` / `"directory"` dirty values removed.
    public var sanitizedRemarks: String {
        Self.sanitizeNonDirectoryLabel(remarks, isDirectory: isDirectoryItem)
    }

    /// Tag string with non-directory `"folder"` / `"dir"` / `"directory"` dirty values removed.
    public var sanitizedTag: String {
        Self.sanitizeNonDirectoryLabel(tag, isDirectory: isDirectoryItem)
    }
}

public struct CmsListing: Codable, Hashable, Sendable {
    public var page: Int
    public var pageCount: Int
    public var videos: [CmsVideo]
    public var sourceFiltered: Bool
    public var filters: [String: [CmsFilterGroup]]

    private enum CodingKeys: String, CodingKey {
        case page, pageCount, videos, sourceFiltered, filters
    }

    public init(
        page: Int = 1,
        pageCount: Int = 1,
        videos: [CmsVideo] = [],
        sourceFiltered: Bool = false,
        filters: [String: [CmsFilterGroup]] = [:]
    ) {
        self.page = max(1, page)
        self.pageCount = max(1, pageCount)
        self.videos = videos
        self.sourceFiltered = sourceFiltered
        self.filters = filters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.page = max(1, try c.decodeIfPresent(Int.self, forKey: .page) ?? 1)
        self.pageCount = max(1, try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1)
        self.videos = try c.decodeIfPresent([CmsVideo].self, forKey: .videos) ?? []
        self.sourceFiltered = try c.decodeIfPresent(Bool.self, forKey: .sourceFiltered) ?? false
        self.filters = try c.decodeIfPresent([String: [CmsFilterGroup]].self, forKey: .filters) ?? [:]
    }
}

// MARK: - Live TV

public enum LiveStreamHealth: String, Codable, Hashable, Sendable {
    case unknown
    case reachable
    case fast
    case smooth
    case slow
    case unreachable
    case checking

    public var isReachable: Bool {
        switch self {
        case .reachable, .fast, .smooth, .slow:
            return true
        case .unknown, .unreachable, .checking:
            return false
        }
    }

    public var sortRank: Int {
        switch self {
        case .fast: return 0
        case .smooth, .reachable: return 1
        case .slow: return 2
        case .unknown, .checking: return 3
        case .unreachable: return 4
        }
    }
}

public struct LiveSource: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(subscriptionId)|\(name)|\(url)" }
    public var name: String
    public var url: String
    public var headers: [String: String]
    public var group: String
    public var isPrivate: Bool
    public var subscriptionId: String
    public var origin: String
    public var inlineContent: String
    public var plugin: CmsSite?

    public init(
        name: String,
        url: String,
        headers: [String: String] = [:],
        group: String = "默认分组",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        origin: String = "",
        inlineContent: String = "",
        plugin: CmsSite? = nil
    ) {
        self.name = name
        self.url = url
        self.headers = headers
        self.group = group
        self.isPrivate = isPrivate
        self.subscriptionId = subscriptionId
        self.origin = origin
        self.inlineContent = inlineContent
        self.plugin = plugin
    }

    public var isEffectivelyPrivate: Bool {
        isPrivate || group.contains("隐私") || group.contains("私密")
    }

    public var supported: Bool {
        if !inlineContent.isEmpty { return true }
        if let plugin = plugin { return plugin.hasQuickJsAdapter || plugin.isPythonSource }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return false }
        if u.hasPrefix("data:") { return u.contains("base64,") }
        guard let parsed = URL(string: u),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = parsed.host,
              !host.isEmpty
        else {
            return false
        }
        return true
    }
}

public struct StandaloneLiveSource: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var inlineContent: String
    public var userAgent: String
    public var logoTemplate: String
    public var autoCategorize: Bool
    public var enabled: Bool
    public var updatedAt: Int64
    public var isPrivate: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, url, inlineContent, userAgent, logoTemplate, autoCategorize, enabled, updatedAt, isPrivate
    }

    public init(
        id: String,
        name: String,
        url: String = "",
        inlineContent: String = "",
        userAgent: String = "",
        logoTemplate: String = "",
        autoCategorize: Bool = true,
        enabled: Bool = true,
        updatedAt: Int64 = 0,
        isPrivate: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.inlineContent = inlineContent
        self.userAgent = userAgent
        self.logoTemplate = logoTemplate
        self.autoCategorize = autoCategorize
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.isPrivate = isPrivate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.inlineContent = try c.decodeIfPresent(String.self, forKey: .inlineContent) ?? ""
        self.userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent) ?? ""
        self.logoTemplate = try c.decodeIfPresent(String.self, forKey: .logoTemplate) ?? ""
        self.autoCategorize = try c.decodeIfPresent(Bool.self, forKey: .autoCategorize) ?? true
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        self.isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
    }

    public func toLiveSource() -> LiveSource {
        let trimmedUa = userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        return LiveSource(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自建直播源" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            headers: trimmedUa.isEmpty ? [:] : ["User-Agent": trimmedUa],
            group: isPrivate ? "隐私直播" : "电视直播",
            isPrivate: isPrivate,
            subscriptionId: "standalone_live:\(id)",
            origin: url.trimmingCharacters(in: .whitespacesAndNewlines),
            inlineContent: inlineContent
        )
    }

    public static func fromDictionary(_ dict: [String: Any]) -> StandaloneLiveSource? {
        func parseBool(_ raw: Any?, fallback: Bool) -> Bool {
            guard let raw = raw, !(raw is NSNull) else { return fallback }
            if let b = raw as? Bool { return b }
            if let n = raw as? NSNumber { return n.intValue != 0 }
            if let s = raw as? String {
                let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["1", "true", "yes"].contains(lower) { return true }
                if ["0", "false", "no"].contains(lower) { return false }
            }
            return fallback
        }
        let id = (dict["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let url = (dict["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let inline = (dict["inlineContent"] as? String) ?? ""
        guard !id.isEmpty, (!url.isEmpty || !inline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
            return nil
        }
        let rawName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isPriv = parseBool(dict["isPrivate"], fallback: false) || parseBool(dict["private"], fallback: false)
        return StandaloneLiveSource(
            id: id,
            name: rawName.isEmpty ? "自建直播源" : rawName,
            url: url,
            inlineContent: inline,
            userAgent: (dict["userAgent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            logoTemplate: (dict["logoTemplate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            autoCategorize: parseBool(dict["autoCategorize"], fallback: true),
            enabled: parseBool(dict["enabled"], fallback: true),
            updatedAt: (dict["updatedAt"] as? NSNumber)?.int64Value ?? 0,
            isPrivate: isPriv
        )
    }
}

public struct LiveChannel: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(group)|\(name)" }
    public var name: String
    public var group: String
    public var urls: [String]
    public var logo: String
    public var streams: [CmsEpisode]
    public var health: LiveStreamHealth
    public var latencyMs: Int?
    public var reachableCount: Int?
    public var tvgId: String
    public var tvgName: String
    public var qualityBadge: String
    public var catchupSource: String

    private enum CodingKeys: String, CodingKey {
        case name, group, urls, logo, streams, health, latencyMs, reachableCount
        case tvgId, tvgName, qualityBadge, catchupSource
    }

    public init(
        name: String,
        group: String,
        urls: [String],
        logo: String = "",
        streams: [CmsEpisode] = [],
        health: LiveStreamHealth = .unknown,
        latencyMs: Int? = nil,
        reachableCount: Int? = nil,
        tvgId: String = "",
        tvgName: String = "",
        qualityBadge: String = "",
        catchupSource: String = ""
    ) {
        self.name = name
        self.group = group
        self.urls = urls
        self.logo = logo
        self.streams = streams
        self.health = health
        self.latencyMs = latencyMs
        self.reachableCount = reachableCount
        self.tvgId = tvgId
        self.tvgName = tvgName
        self.qualityBadge = qualityBadge
        self.catchupSource = catchupSource
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decode(String.self, forKey: .name)
        self.group = try c.decode(String.self, forKey: .group)
        self.urls = try c.decodeIfPresent([String].self, forKey: .urls) ?? []
        self.logo = try c.decodeIfPresent(String.self, forKey: .logo) ?? ""
        self.streams = try c.decodeIfPresent([CmsEpisode].self, forKey: .streams) ?? []
        self.health = try c.decodeIfPresent(LiveStreamHealth.self, forKey: .health) ?? .unknown
        self.latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
        self.reachableCount = try c.decodeIfPresent(Int.self, forKey: .reachableCount)
        self.tvgId = try c.decodeIfPresent(String.self, forKey: .tvgId) ?? ""
        self.tvgName = try c.decodeIfPresent(String.self, forKey: .tvgName) ?? ""
        self.qualityBadge = try c.decodeIfPresent(String.self, forKey: .qualityBadge) ?? ""
        self.catchupSource = try c.decodeIfPresent(String.self, forKey: .catchupSource) ?? ""
    }

    public var episodes: [CmsEpisode] {
        if !streams.isEmpty { return streams }
        return urls.enumerated().map { idx, u in
            CmsEpisode(name: "线路 \(idx + 1)", url: u)
        }
    }
}

public struct LiveGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var channels: [LiveChannel]

    public init(name: String, channels: [LiveChannel]) {
        self.name = name
        self.channels = channels
    }
}

// MARK: - Ownership & Aggregated CmsConfig

public struct SiteOwnershipRecord: Codable, Hashable, Sendable {
    public var canonicalKey: String
    public var rawKey: String
    public var subscriptionId: String
    public var subscriptionName: String
    public var siteName: String
    public var isEnabled: Bool
    public var isPrivate: Bool
    public var isSupported: Bool
    public var unsupportedReason: String

    public init(
        canonicalKey: String,
        rawKey: String,
        subscriptionId: String,
        subscriptionName: String = "",
        siteName: String,
        isEnabled: Bool,
        isPrivate: Bool,
        isSupported: Bool,
        unsupportedReason: String = ""
    ) {
        self.canonicalKey = canonicalKey
        self.rawKey = rawKey
        self.subscriptionId = subscriptionId
        self.subscriptionName = subscriptionName
        self.siteName = siteName
        self.isEnabled = isEnabled
        self.isPrivate = isPrivate
        self.isSupported = isSupported
        self.unsupportedReason = unsupportedReason
    }
}

public struct CmsConfig: Codable, Hashable, Sendable {
    private final class LookupIndexBox: Sendable {
        let effectiveOwners: [SiteOwnershipRecord]
        let availableSites: [CmsSite]
        let publicAvailableSites: [CmsSite]
        let privateAvailableSites: [CmsSite]
        let unsupportedSites: [CmsSite]
        let allSupportedLives: [LiveSource]
        let publicSupportedLives: [LiveSource]
        let privateSupportedLives: [LiveSource]
        let publicDepots: [CmsDepot]
        let ownerPrivateByCanonical: [String: Bool]
        let ownerPrivateByLegacy: [String: Bool]
        let ownerPrivateBySubAndRaw: [String: Bool]
        let rawHasPrivate: Set<String>
        let publicOnlyRawKeys: Set<String>
        let privateSubscriptionSuffixes: [String]
        let publicSiteKeySet: Set<String>
        let privateSiteKeySet: Set<String>
        let publicDisplayAllowedKeySet: Set<String>
        let ambiguousRawKeys: Set<String>
        let siteByKey: [String: CmsSite]
        let headersBySiteKey: [String: [String: String]]

        init(
            effectiveOwners: [SiteOwnershipRecord],
            availableSites: [CmsSite],
            publicAvailableSites: [CmsSite],
            privateAvailableSites: [CmsSite],
            unsupportedSites: [CmsSite],
            allSupportedLives: [LiveSource],
            publicSupportedLives: [LiveSource],
            privateSupportedLives: [LiveSource],
            publicDepots: [CmsDepot],
            ownerPrivateByCanonical: [String: Bool],
            ownerPrivateByLegacy: [String: Bool],
            ownerPrivateBySubAndRaw: [String: Bool],
            rawHasPrivate: Set<String>,
            publicOnlyRawKeys: Set<String>,
            privateSubscriptionSuffixes: [String],
            publicSiteKeySet: Set<String>,
            privateSiteKeySet: Set<String>,
            publicDisplayAllowedKeySet: Set<String>,
            ambiguousRawKeys: Set<String>,
            siteByKey: [String: CmsSite],
            headersBySiteKey: [String: [String: String]]
        ) {
            self.effectiveOwners = effectiveOwners
            self.availableSites = availableSites
            self.publicAvailableSites = publicAvailableSites
            self.privateAvailableSites = privateAvailableSites
            self.unsupportedSites = unsupportedSites
            self.allSupportedLives = allSupportedLives
            self.publicSupportedLives = publicSupportedLives
            self.privateSupportedLives = privateSupportedLives
            self.publicDepots = publicDepots
            self.ownerPrivateByCanonical = ownerPrivateByCanonical
            self.ownerPrivateByLegacy = ownerPrivateByLegacy
            self.ownerPrivateBySubAndRaw = ownerPrivateBySubAndRaw
            self.rawHasPrivate = rawHasPrivate
            self.publicOnlyRawKeys = publicOnlyRawKeys
            self.privateSubscriptionSuffixes = privateSubscriptionSuffixes
            self.publicSiteKeySet = publicSiteKeySet
            self.privateSiteKeySet = privateSiteKeySet
            self.publicDisplayAllowedKeySet = publicDisplayAllowedKeySet
            self.ambiguousRawKeys = ambiguousRawKeys
            self.siteByKey = siteByKey
            self.headersBySiteKey = headersBySiteKey
        }
    }

    public var sites: [CmsSite] {
        didSet { rebuildIndices() }
    }
    public var lives: [LiveSource] {
        didSet { rebuildIndices() }
    }
    public var depots: [CmsDepot] {
        didSet { rebuildIndices() }
    }
    public var parses: [CmsParse]
    public var rules: [CmsSniffRule]
    public var ads: [String]
    public var spider: String
    public var siteOwners: [SiteOwnershipRecord] {
        didSet { rebuildIndices() }
    }
    public var privateSubscriptionIds: Set<String> {
        didSet { rebuildIndices() }
    }
    public var publicSubscriptionIds: Set<String>
    public var unhydratedPublicSubscriptionIds: Set<String> {
        didSet { rebuildIndices() }
    }
    public var knownPrivateSiteKeys: Set<String> {
        didSet { rebuildIndices() }
    }
    public var ambiguousLegacyRawKeys: Set<String> {
        didSet { rebuildIndices() }
    }

    private var indexBox: LookupIndexBox

    public var publicSiteKeySet: Set<String> { indexBox.publicSiteKeySet }
    public var privateSiteKeySet: Set<String> { indexBox.privateSiteKeySet }
    public var headersBySiteKey: [String: [String: String]] { indexBox.headersBySiteKey }
    public var siteByKey: [String: CmsSite] { indexBox.siteByKey }
    public var publicDisplayAllowedKeySet: Set<String> { indexBox.publicDisplayAllowedKeySet }
    public var ambiguousRawKeys: Set<String> { indexBox.ambiguousRawKeys }

    private enum CodingKeys: String, CodingKey {
        case sites, lives, depots, parses, rules, ads, spider, siteOwners, privateSubscriptionIds
        case publicSubscriptionIds, unhydratedPublicSubscriptionIds, knownPrivateSiteKeys, ambiguousLegacyRawKeys
    }

    public init(
        sites: [CmsSite] = [],
        lives: [LiveSource] = [],
        depots: [CmsDepot] = [],
        parses: [CmsParse] = [],
        rules: [CmsSniffRule] = [],
        ads: [String] = [],
        spider: String = "",
        siteOwners: [SiteOwnershipRecord] = [],
        privateSubscriptionIds: Set<String> = [],
        publicSubscriptionIds: Set<String> = [],
        unhydratedPublicSubscriptionIds: Set<String> = [],
        knownPrivateSiteKeys: Set<String> = [],
        ambiguousLegacyRawKeys: Set<String> = []
    ) {
        self.sites = sites
        self.lives = lives
        self.depots = depots
        self.parses = parses
        self.rules = rules
        self.ads = ads
        self.spider = spider
        self.siteOwners = siteOwners
        self.privateSubscriptionIds = privateSubscriptionIds
        self.publicSubscriptionIds = publicSubscriptionIds
        self.unhydratedPublicSubscriptionIds = unhydratedPublicSubscriptionIds
        self.knownPrivateSiteKeys = knownPrivateSiteKeys
        self.ambiguousLegacyRawKeys = ambiguousLegacyRawKeys
        self.indexBox = Self.buildIndexBox(
            sites: sites,
            lives: lives,
            depots: depots,
            siteOwners: siteOwners,
            privateSubscriptionIds: privateSubscriptionIds,
            unhydratedPublicSubscriptionIds: unhydratedPublicSubscriptionIds,
            knownPrivateSiteKeys: knownPrivateSiteKeys,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeys
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSites = try c.decodeIfPresent([CmsSite].self, forKey: .sites) ?? []
        let decodedLives = try c.decodeIfPresent([LiveSource].self, forKey: .lives) ?? []
        let decodedDepots = try c.decodeIfPresent([CmsDepot].self, forKey: .depots) ?? []
        let decodedParses = try c.decodeIfPresent([CmsParse].self, forKey: .parses) ?? []
        let decodedRules = try c.decodeIfPresent([CmsSniffRule].self, forKey: .rules) ?? []
        let decodedAds = try c.decodeIfPresent([String].self, forKey: .ads) ?? []
        let decodedSpider = try c.decodeIfPresent(String.self, forKey: .spider) ?? ""
        let decodedOwners = try c.decodeIfPresent([SiteOwnershipRecord].self, forKey: .siteOwners) ?? []
        let decodedPrivSubIds = try c.decodeIfPresent(Set<String>.self, forKey: .privateSubscriptionIds) ?? []
        let decodedPubSubIds = try c.decodeIfPresent(Set<String>.self, forKey: .publicSubscriptionIds) ?? []
        let decodedUnhydratedPub = try c.decodeIfPresent(Set<String>.self, forKey: .unhydratedPublicSubscriptionIds) ?? []
        let decodedKnownPrivKeys = try c.decodeIfPresent(Set<String>.self, forKey: .knownPrivateSiteKeys) ?? []
        let decodedAmbiguousRaw = try c.decodeIfPresent(Set<String>.self, forKey: .ambiguousLegacyRawKeys) ?? []
        self.init(
            sites: decodedSites,
            lives: decodedLives,
            depots: decodedDepots,
            parses: decodedParses,
            rules: decodedRules,
            ads: decodedAds,
            spider: decodedSpider,
            siteOwners: decodedOwners,
            privateSubscriptionIds: decodedPrivSubIds,
            publicSubscriptionIds: decodedPubSubIds,
            unhydratedPublicSubscriptionIds: decodedUnhydratedPub,
            knownPrivateSiteKeys: decodedKnownPrivKeys,
            ambiguousLegacyRawKeys: decodedAmbiguousRaw
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sites, forKey: .sites)
        try c.encode(lives, forKey: .lives)
        try c.encode(depots, forKey: .depots)
        try c.encode(parses, forKey: .parses)
        try c.encode(rules, forKey: .rules)
        try c.encode(ads, forKey: .ads)
        try c.encode(spider, forKey: .spider)
        try c.encode(siteOwners, forKey: .siteOwners)
        try c.encode(privateSubscriptionIds, forKey: .privateSubscriptionIds)
        try c.encode(publicSubscriptionIds, forKey: .publicSubscriptionIds)
        try c.encode(unhydratedPublicSubscriptionIds, forKey: .unhydratedPublicSubscriptionIds)
        try c.encode(knownPrivateSiteKeys, forKey: .knownPrivateSiteKeys)
        try c.encode(ambiguousLegacyRawKeys, forKey: .ambiguousLegacyRawKeys)
    }

    public static func == (lhs: CmsConfig, rhs: CmsConfig) -> Bool {
        lhs.sites == rhs.sites
            && lhs.lives == rhs.lives
            && lhs.depots == rhs.depots
            && lhs.parses == rhs.parses
            && lhs.rules == rhs.rules
            && lhs.ads == rhs.ads
            && lhs.spider == rhs.spider
            && lhs.siteOwners == rhs.siteOwners
            && lhs.privateSubscriptionIds == rhs.privateSubscriptionIds
            && lhs.publicSubscriptionIds == rhs.publicSubscriptionIds
            && lhs.unhydratedPublicSubscriptionIds == rhs.unhydratedPublicSubscriptionIds
            && lhs.knownPrivateSiteKeys == rhs.knownPrivateSiteKeys
            && lhs.ambiguousLegacyRawKeys == rhs.ambiguousLegacyRawKeys
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(sites)
        hasher.combine(lives)
        hasher.combine(depots)
        hasher.combine(parses)
        hasher.combine(rules)
        hasher.combine(ads)
        hasher.combine(spider)
        hasher.combine(siteOwners)
        hasher.combine(privateSubscriptionIds)
        hasher.combine(publicSubscriptionIds)
        hasher.combine(unhydratedPublicSubscriptionIds)
        hasher.combine(knownPrivateSiteKeys)
        hasher.combine(ambiguousLegacyRawKeys)
    }

    private mutating func rebuildIndices() {
        indexBox = Self.buildIndexBox(
            sites: sites,
            lives: lives,
            depots: depots,
            siteOwners: siteOwners,
            privateSubscriptionIds: privateSubscriptionIds,
            unhydratedPublicSubscriptionIds: unhydratedPublicSubscriptionIds,
            knownPrivateSiteKeys: knownPrivateSiteKeys,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeys
        )
    }

    private static func stripIntraSubDisambiguator(_ rawKey: String) -> String {
        guard let hashIdx = rawKey.lastIndex(of: "#") else { return rawKey }
        let suffix = rawKey[rawKey.index(after: hashIdx)...]
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isNumber }) else { return rawKey }
        let base = String(rawKey[..<hashIdx])
        return base.isEmpty ? rawKey : base
    }

    private static func insertWithLowercased(_ key: String, into set: inout Set<String>) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        set.insert(clean)
        let lower = clean.lowercased()
        if lower != clean {
            set.insert(lower)
        }
    }

    private static func buildIndexBox(
        sites: [CmsSite],
        lives: [LiveSource],
        depots: [CmsDepot],
        siteOwners: [SiteOwnershipRecord],
        privateSubscriptionIds: Set<String>,
        unhydratedPublicSubscriptionIds: Set<String>,
        knownPrivateSiteKeys: Set<String>,
        ambiguousLegacyRawKeys: Set<String>
    ) -> LookupIndexBox {
        var available: [CmsSite] = []
        var publicAvailable: [CmsSite] = []
        var privateAvailable: [CmsSite] = []
        var unsupported: [CmsSite] = []
        var synthesizedOwners: [SiteOwnershipRecord] = []
        available.reserveCapacity(sites.count)
        publicAvailable.reserveCapacity(sites.count)
        let needsSynthesizedOwners = siteOwners.isEmpty
        if needsSynthesizedOwners {
            synthesizedOwners.reserveCapacity(sites.count)
        }

        for site in sites {
            let isPriv = site.isEffectivelyPrivate
            let status = site.capabilityStatus
            let isSupp = (status == CmsSite.statusOk)
            if isSupp {
                available.append(site)
                if isPriv {
                    privateAvailable.append(site)
                } else {
                    publicAvailable.append(site)
                }
            } else {
                unsupported.append(site)
            }
            if needsSynthesizedOwners {
                let reason: String
                if status == CmsSite.statusNeedsJar && site.isPureP2PMagnetApi {
                    reason = "此来源依赖 Android 私有 P2P / 磁力底层库，iOS 沙盒暂不支持直连，可配置蜘蛛网关运行"
                } else {
                    reason = CmsSite.capabilityReason(status)
                }
                synthesizedOwners.append(
                    SiteOwnershipRecord(
                        canonicalKey: site.key,
                        rawKey: site.rawKey,
                        subscriptionId: site.subscriptionId,
                        subscriptionName: "",
                        siteName: site.name,
                        isEnabled: true,
                        isPrivate: isPriv,
                        isSupported: isSupp,
                        unsupportedReason: reason
                    )
                )
            }
        }
        let effectiveOwners = needsSynthesizedOwners ? synthesizedOwners : siteOwners

        var allLives: [LiveSource] = []
        var pubLives: [LiveSource] = []
        var privLives: [LiveSource] = []
        allLives.reserveCapacity(lives.count)
        for live in lives where live.supported {
            allLives.append(live)
            if live.isEffectivelyPrivate {
                privLives.append(live)
            } else {
                pubLives.append(live)
            }
        }
        let pubDepots = depots.filter { !$0.isPrivate }

        var ownerPrivateByCanonical: [String: Bool] = [:]
        var ownerPrivateByLegacy: [String: Bool] = [:]
        var ownerPrivateBySubAndRaw: [String: Bool] = [:]
        var rawOwnerCount: [String: Int] = [:]
        var rawHasPrivate = Set<String>()
        var rawHasPublic = Set<String>()
        ownerPrivateByCanonical.reserveCapacity(effectiveOwners.count)
        ownerPrivateByLegacy.reserveCapacity(effectiveOwners.count)
        ownerPrivateBySubAndRaw.reserveCapacity(effectiveOwners.count)

        for owner in effectiveOwners {
            if ownerPrivateByCanonical[owner.canonicalKey] == nil {
                ownerPrivateByCanonical[owner.canonicalKey] = owner.isPrivate
            }
            if !owner.subscriptionId.isEmpty {
                let legacy = "\(owner.rawKey)_\(owner.subscriptionId)"
                if ownerPrivateByLegacy[legacy] == nil {
                    ownerPrivateByLegacy[legacy] = owner.isPrivate
                }
            }
            let pairKey = "\(owner.subscriptionId)\u{0}\(owner.rawKey)"
            if ownerPrivateBySubAndRaw[pairKey] == nil {
                ownerPrivateBySubAndRaw[pairKey] = owner.isPrivate
            }
            rawOwnerCount[owner.rawKey, default: 0] += 1
            if owner.isPrivate {
                rawHasPrivate.insert(owner.rawKey)
            } else {
                rawHasPublic.insert(owner.rawKey)
            }
        }

        let publicOnlyRawKeys = rawHasPublic.subtracting(rawHasPrivate)
        var ambiguousRaw = ambiguousLegacyRawKeys
        for (rawKey, count) in rawOwnerCount where count > 1 {
            ambiguousRaw.insert(rawKey)
        }
        let privSubSuffixes = privateSubscriptionIds
            .filter { !$0.isEmpty }
            .map { "_\($0)" }

        var allowedExactKeys = Set<String>()
        allowedExactKeys.reserveCapacity(effectiveOwners.count * 2)
        for owner in effectiveOwners where !owner.isPrivate {
            if !owner.canonicalKey.isEmpty,
               !knownPrivateSiteKeys.contains(owner.canonicalKey),
               ownerPrivateByCanonical[owner.canonicalKey] == false
            {
                allowedExactKeys.insert(owner.canonicalKey)
            }
            if !owner.subscriptionId.isEmpty {
                let legacy = "\(owner.rawKey)_\(owner.subscriptionId)"
                if !knownPrivateSiteKeys.contains(legacy),
                   ownerPrivateByCanonical[legacy] == nil,
                   ownerPrivateByLegacy[legacy] == false
                {
                    allowedExactKeys.insert(legacy)
                }
            }
        }
        for rawKey in publicOnlyRawKeys where !rawKey.isEmpty {
            if !knownPrivateSiteKeys.contains(rawKey),
               ownerPrivateByCanonical[rawKey] == nil,
               ownerPrivateByLegacy[rawKey] == nil,
               CmsSite.parseScopedKey(rawKey) == nil,
               !privSubSuffixes.contains(where: { rawKey.hasSuffix($0) })
            {
                allowedExactKeys.insert(rawKey)
            }
        }

        var privateKeys = Set<String>()
        privateKeys.reserveCapacity(knownPrivateSiteKeys.count * 2 + sites.count)
        for k in knownPrivateSiteKeys {
            insertWithLowercased(k, into: &privateKeys)
        }
        for owner in effectiveOwners where owner.isPrivate {
            insertWithLowercased(owner.canonicalKey, into: &privateKeys)
            insertWithLowercased(owner.rawKey, into: &privateKeys)
            if !owner.subscriptionId.isEmpty && !owner.rawKey.isEmpty {
                insertWithLowercased("\(owner.rawKey)_\(owner.subscriptionId)", into: &privateKeys)
                insertWithLowercased(
                    CmsSite.canonicalScopedKey(rawKey: owner.rawKey, subscriptionId: owner.subscriptionId),
                    into: &privateKeys
                )
            }
        }
        for site in sites where site.isEffectivelyPrivate {
            insertWithLowercased(site.key, into: &privateKeys)
            insertWithLowercased(site.rawKey, into: &privateKeys)
            insertWithLowercased(site.sourceKey, into: &privateKeys)
            let subId = site.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let src = site.sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subId.isEmpty {
                if !raw.isEmpty {
                    insertWithLowercased("\(raw)_\(subId)", into: &privateKeys)
                    insertWithLowercased(CmsSite.canonicalScopedKey(rawKey: raw, subscriptionId: subId), into: &privateKeys)
                }
                if !src.isEmpty {
                    insertWithLowercased("\(src)_\(subId)", into: &privateKeys)
                    insertWithLowercased(CmsSite.canonicalScopedKey(rawKey: src, subscriptionId: subId), into: &privateKeys)
                }
            }
            if let parsed = CmsSite.parseScopedKey(site.key) {
                insertWithLowercased(parsed.rawKey, into: &privateKeys)
                insertWithLowercased("\(parsed.rawKey)_\(parsed.subscriptionId)", into: &privateKeys)
                let baseRaw = stripIntraSubDisambiguator(parsed.rawKey)
                if baseRaw != parsed.rawKey && !baseRaw.isEmpty {
                    insertWithLowercased(baseRaw, into: &privateKeys)
                    insertWithLowercased("\(baseRaw)_\(parsed.subscriptionId)", into: &privateKeys)
                    insertWithLowercased(
                        CmsSite.canonicalScopedKey(rawKey: baseRaw, subscriptionId: parsed.subscriptionId),
                        into: &privateKeys
                    )
                }
            }
        }

        var publicKeys = Set<String>()
        publicKeys.reserveCapacity(sites.count * 4 + effectiveOwners.count * 2)
        for owner in effectiveOwners where !owner.isPrivate {
            insertWithLowercased(owner.canonicalKey, into: &publicKeys)
            if !owner.subscriptionId.isEmpty && !owner.rawKey.isEmpty {
                insertWithLowercased("\(owner.rawKey)_\(owner.subscriptionId)", into: &publicKeys)
                insertWithLowercased(
                    CmsSite.canonicalScopedKey(rawKey: owner.rawKey, subscriptionId: owner.subscriptionId),
                    into: &publicKeys
                )
            }
            if !owner.rawKey.isEmpty && !rawHasPrivate.contains(owner.rawKey) {
                insertWithLowercased(owner.rawKey, into: &publicKeys)
            }
        }
        for site in sites where !site.isEffectivelyPrivate {
            insertWithLowercased(site.key, into: &publicKeys)
            let subId = site.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let src = site.sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subId.isEmpty {
                if !raw.isEmpty {
                    insertWithLowercased("\(raw)_\(subId)", into: &publicKeys)
                    insertWithLowercased(CmsSite.canonicalScopedKey(rawKey: raw, subscriptionId: subId), into: &publicKeys)
                }
                if !src.isEmpty {
                    insertWithLowercased("\(src)_\(subId)", into: &publicKeys)
                    insertWithLowercased(CmsSite.canonicalScopedKey(rawKey: src, subscriptionId: subId), into: &publicKeys)
                }
            }
            if !raw.isEmpty && !rawHasPrivate.contains(raw) {
                insertWithLowercased(raw, into: &publicKeys)
            }
            if !src.isEmpty && !rawHasPrivate.contains(src) {
                insertWithLowercased(src, into: &publicKeys)
            }
            if let parsed = CmsSite.parseScopedKey(site.key) {
                if !rawHasPrivate.contains(parsed.rawKey) {
                    insertWithLowercased(parsed.rawKey, into: &publicKeys)
                }
                insertWithLowercased("\(parsed.rawKey)_\(parsed.subscriptionId)", into: &publicKeys)
                let baseRaw = stripIntraSubDisambiguator(parsed.rawKey)
                if baseRaw != parsed.rawKey && !baseRaw.isEmpty {
                    if !rawHasPrivate.contains(baseRaw) {
                        insertWithLowercased(baseRaw, into: &publicKeys)
                    }
                    insertWithLowercased("\(baseRaw)_\(parsed.subscriptionId)", into: &publicKeys)
                    insertWithLowercased(
                        CmsSite.canonicalScopedKey(rawKey: baseRaw, subscriptionId: parsed.subscriptionId),
                        into: &publicKeys
                    )
                }
            }
        }
        publicKeys.subtract(privateKeys)

        var siteMap: [String: CmsSite] = [:]
        var headerMap: [String: [String: String]] = [:]
        siteMap.reserveCapacity(sites.count * 3)
        headerMap.reserveCapacity(sites.count * 3)

        // Pass 1: exact canonical site keys take highest precedence
        for site in sites {
            let k = site.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty else { continue }
            if siteMap[k] == nil { siteMap[k] = site }
            if headerMap[k] == nil { headerMap[k] = site.headers }
        }
        // Pass 2: scoped/suffixed aliases, then rawKey and sourceKey
        for site in sites {
            let sub = site.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let src = site.sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sub.isEmpty {
                for base in [raw, src] where !base.isEmpty {
                    let suffixed = "\(base)_\(sub)"
                    let scoped = CmsSite.canonicalScopedKey(rawKey: base, subscriptionId: sub)
                    if siteMap[suffixed] == nil { siteMap[suffixed] = site }
                    if headerMap[suffixed] == nil { headerMap[suffixed] = site.headers }
                    if siteMap[scoped] == nil { siteMap[scoped] = site }
                    if headerMap[scoped] == nil { headerMap[scoped] = site.headers }
                }
            }
            if !raw.isEmpty {
                if siteMap[raw] == nil { siteMap[raw] = site }
                if headerMap[raw] == nil { headerMap[raw] = site.headers }
            }
            if !src.isEmpty {
                if siteMap[src] == nil { siteMap[src] = site }
                if headerMap[src] == nil { headerMap[src] = site.headers }
            }
        }
        // Pass 3: lowercased fallbacks (never overriding exact-case entries)
        for site in sites {
            let sub = site.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
            for candidate in [site.key, site.rawKey, site.sourceKey] {
                let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let lower = clean.lowercased()
                if siteMap[lower] == nil { siteMap[lower] = site }
                if headerMap[lower] == nil { headerMap[lower] = site.headers }
            }
            if !sub.isEmpty {
                for base in [site.rawKey, site.sourceKey] {
                    let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { continue }
                    let lowerSuff = "\(clean)_\(sub)".lowercased()
                    if siteMap[lowerSuff] == nil { siteMap[lowerSuff] = site }
                    if headerMap[lowerSuff] == nil { headerMap[lowerSuff] = site.headers }
                    let lowerScoped = CmsSite.canonicalScopedKey(rawKey: clean, subscriptionId: sub).lowercased()
                    if siteMap[lowerScoped] == nil { siteMap[lowerScoped] = site }
                    if headerMap[lowerScoped] == nil { headerMap[lowerScoped] = site.headers }
                }
            }
        }

        return LookupIndexBox(
            effectiveOwners: effectiveOwners,
            availableSites: available,
            publicAvailableSites: publicAvailable,
            privateAvailableSites: privateAvailable,
            unsupportedSites: unsupported,
            allSupportedLives: allLives,
            publicSupportedLives: pubLives,
            privateSupportedLives: privLives,
            publicDepots: pubDepots,
            ownerPrivateByCanonical: ownerPrivateByCanonical,
            ownerPrivateByLegacy: ownerPrivateByLegacy,
            ownerPrivateBySubAndRaw: ownerPrivateBySubAndRaw,
            rawHasPrivate: rawHasPrivate,
            publicOnlyRawKeys: publicOnlyRawKeys,
            privateSubscriptionSuffixes: privSubSuffixes,
            publicSiteKeySet: publicKeys,
            privateSiteKeySet: privateKeys,
            publicDisplayAllowedKeySet: allowedExactKeys,
            ambiguousRawKeys: ambiguousRaw,
            siteByKey: siteMap,
            headersBySiteKey: headerMap
        )
    }

    public var effectiveSiteOwners: [SiteOwnershipRecord] {
        indexBox.effectiveOwners
    }

    public func headers(forSiteKey key: String) -> [String: String] {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [:] }
        if let exact = indexBox.headersBySiteKey[clean] {
            return exact
        }
        if let lower = indexBox.headersBySiteKey[clean.lowercased()] {
            return lower
        }
        return [:]
    }

    public func isPrivateSiteKey(_ recordSiteKey: String) -> Bool {
        let clean = recordSiteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }

        if knownPrivateSiteKeys.contains(clean) {
            return true
        }
        if let exactPrivate = indexBox.ownerPrivateByCanonical[clean] {
            return exactPrivate
        }
        if let legacyPrivate = indexBox.ownerPrivateByLegacy[clean] {
            return legacyPrivate
        }
        if let parsed = CmsSite.parseScopedKey(clean) {
            if privateSubscriptionIds.contains(parsed.subscriptionId) {
                return true
            }
            if let pairPrivate = indexBox.ownerPrivateBySubAndRaw["\(parsed.subscriptionId)\u{0}\(parsed.rawKey)"] {
                return pairPrivate
            }
            return false
        }
        if !indexBox.privateSubscriptionSuffixes.isEmpty {
            for suffix in indexBox.privateSubscriptionSuffixes where clean.hasSuffix(suffix) {
                return true
            }
        }
        if indexBox.rawHasPrivate.contains(clean) {
            return true
        }
        return false
    }

    public func isPublicDisplayAllowed(_ recordSiteKey: String) -> Bool {
        let clean = recordSiteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }

        if knownPrivateSiteKeys.contains(clean) {
            return false
        }
        if let exactPrivate = indexBox.ownerPrivateByCanonical[clean] {
            return !exactPrivate
        }
        if let legacyPrivate = indexBox.ownerPrivateByLegacy[clean] {
            return !legacyPrivate
        }
        if let parsed = CmsSite.parseScopedKey(clean) {
            if privateSubscriptionIds.contains(parsed.subscriptionId) {
                return false
            }
            if let pairPrivate = indexBox.ownerPrivateBySubAndRaw["\(parsed.subscriptionId)\u{0}\(parsed.rawKey)"] {
                return !pairPrivate
            }
            return unhydratedPublicSubscriptionIds.contains(parsed.subscriptionId)
        }
        if !indexBox.privateSubscriptionSuffixes.isEmpty {
            for suffix in indexBox.privateSubscriptionSuffixes where clean.hasSuffix(suffix) {
                return false
            }
        }
        return indexBox.publicOnlyRawKeys.contains(clean)
    }

    public var availableSites: [CmsSite] {
        indexBox.availableSites
    }

    public var publicAvailableSites: [CmsSite] {
        indexBox.publicAvailableSites
    }

    public var privateAvailableSites: [CmsSite] {
        indexBox.privateAvailableSites
    }

    public var unsupportedSites: [CmsSite] {
        indexBox.unsupportedSites
    }

    public var allSupportedLives: [LiveSource] {
        indexBox.allSupportedLives
    }

    public var publicSupportedLives: [LiveSource] {
        indexBox.publicSupportedLives
    }

    public var privateSupportedLives: [LiveSource] {
        indexBox.privateSupportedLives
    }

    public var supportedLives: [LiveSource] {
        indexBox.publicSupportedLives
    }

    public var publicDepots: [CmsDepot] {
        indexBox.publicDepots
    }

    public var isMultiDepotOnly: Bool {
        sites.isEmpty && lives.isEmpty && !depots.isEmpty
    }
}

// MARK: - Watch History, Favorites & Skip Records

public struct WatchHistoryItem: Codable, Hashable, Identifiable, Sendable {
    public static let mediaIdPrefix = "mid:v1:"

    private static let safeIdentityQueryKeys: Set<String> = [
        "id", "fid", "file_id", "fileid", "vid", "item_id", "itemid",
        "share_id", "shareid", "fs_id", "fsid", "path", "name", "ep",
        "episode", "sid", "v", "p", "cid", "bvid", "aid", "playid",
        "media_id", "mediaid", "file", "dir", "folder", "drive_id",
        "driveid", "pan_id", "panid", "uk", "surl", "pwd_id", "vod_id",
        "nid", "part", "part_id", "partid", "ratingkey", "rating_key",
        "episode_id", "episodeid", "stream_id", "streamid", "asset_id",
        "assetid", "provider", "drive", "ref", "account", "fids",
        "channel_id", "channelid",
    ]

    public var id: String
    public var site: String
    public var title: String
    public var poster: String
    public var line: String
    public var lineId: String
    public var episode: String
    public var episodeMediaId: String
    public var audioTrackId: String
    public var subtitleTrackId: String
    public var subtitleOffsetMs: Int
    public var subscriptionId: String
    public var sourceKey: String
    public var sourceApi: String
    public var sourceExt: String
    public var index: Int
    public var position: Int
    public var duration: Int
    public var updated: Int64

    private enum CodingKeys: String, CodingKey {
        case id, site, title, poster, line, lineId, episode, episodeMediaId
        case audioTrackId, subtitleTrackId, subtitleOffsetMs
        case subscriptionId, sourceKey, sourceApi, sourceExt
        case index, position, duration, updated
    }

    public init(
        site: String,
        id: String,
        title: String,
        poster: String = "",
        line: String = "",
        lineId: String = "",
        episode: String = "",
        episodeMediaId: String = "",
        audioTrackId: String = "",
        subtitleTrackId: String = "",
        subtitleOffsetMs: Int = 0,
        subscriptionId: String = "",
        sourceKey: String = "",
        sourceApi: String = "",
        sourceExt: String = "",
        index: Int = 0,
        position: Int = 0,
        duration: Int = 0,
        updated: Int64 = 0
    ) {
        self.site = site
        self.id = id
        self.title = title
        self.poster = poster
        self.line = line
        self.lineId = lineId
        self.episode = episode
        self.episodeMediaId = Self.normalizeMediaId(episodeMediaId)
        self.audioTrackId = audioTrackId
        self.subtitleTrackId = subtitleTrackId
        self.subtitleOffsetMs = subtitleOffsetMs
        self.subscriptionId = subscriptionId
        self.sourceKey = sourceKey
        self.sourceApi = sourceApi
        self.sourceExt = sourceExt
        self.index = max(0, index)
        self.position = max(0, position)
        self.duration = max(0, duration)
        self.updated = updated
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case episodeUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.site = try c.decodeIfPresent(String.self, forKey: .site) ?? ""
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        self.line = try c.decodeIfPresent(String.self, forKey: .line) ?? ""
        self.lineId = try c.decodeIfPresent(String.self, forKey: .lineId) ?? ""
        self.episode = try c.decodeIfPresent(String.self, forKey: .episode) ?? ""
        let rawMid = (try c.decodeIfPresent(String.self, forKey: .episodeMediaId) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyEpUrl = (try lc.decodeIfPresent(String.self, forKey: .episodeUrl) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.episodeMediaId = !rawMid.isEmpty
            ? Self.normalizeMediaId(rawMid)
            : Self.mediaIdentityForUrl(legacyEpUrl)
        self.audioTrackId = try c.decodeIfPresent(String.self, forKey: .audioTrackId) ?? ""
        self.subtitleTrackId = try c.decodeIfPresent(String.self, forKey: .subtitleTrackId) ?? ""
        self.subtitleOffsetMs = try c.decodeIfPresent(Int.self, forKey: .subtitleOffsetMs) ?? 0
        self.subscriptionId = try c.decodeIfPresent(String.self, forKey: .subscriptionId) ?? ""
        self.sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey) ?? ""
        self.sourceApi = try c.decodeIfPresent(String.self, forKey: .sourceApi) ?? ""
        self.sourceExt = try c.decodeIfPresent(String.self, forKey: .sourceExt) ?? ""
        self.index = max(0, try c.decodeIfPresent(Int.self, forKey: .index) ?? 0)
        self.position = max(0, try c.decodeIfPresent(Int.self, forKey: .position) ?? 0)
        self.duration = max(0, try c.decodeIfPresent(Int.self, forKey: .duration) ?? 0)
        self.updated = max(0, try c.decodeIfPresent(Int64.self, forKey: .updated) ?? 0)
    }

    public static func isCanonicalMediaId(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(mediaIdPrefix) else { return false }
        let hex = trimmed.dropFirst(mediaIdPrefix.count)
        guard hex.count == 32 else { return false }
        return hex.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
        }
    }

    public static func normalizeMediaId(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if isCanonicalMediaId(trimmed) { return trimmed }
        return mediaIdentityForUrl(trimmed)
    }

    public static func mediaIdentityForUrl(_ rawUrl: String) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if isCanonicalMediaId(trimmed) { return trimmed }

        var canonical = trimmed
        if let comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased(), !scheme.isEmpty {
            let host = (comps.host ?? "").lowercased()
            let explicitPort: String
            if let p = comps.port, !((scheme == "http" && p == 80) || (scheme == "https" && p == 443)) {
                explicitPort = ":\(p)"
            } else {
                explicitPort = ""
            }
            var keptPairs: [(String, String)] = []
            if let qItems = comps.queryItems {
                let sorted = qItems.sorted { $0.name.lowercased() < $1.name.lowercased() }
                for item in sorted {
                    let lk = item.name.lowercased()
                    if safeIdentityQueryKeys.contains(lk) {
                        keptPairs.append((lk, item.value ?? ""))
                    }
                }
            }
            var built = "\(scheme):"
            if !host.isEmpty {
                built += "//\(host)\(explicitPort)"
            }
            built += comps.percentEncodedPath
            if !keptPairs.isEmpty {
                var allowed = CharacterSet.urlQueryAllowed
                allowed.remove(charactersIn: "&+=?#/")
                let qs = keptPairs.map { k, v in
                    let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
                    let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
                    return "\(ek)=\(ev)"
                }.joined(separator: "&")
                built += "?\(qs)"
            }
            canonical = built
        } else if let re = try? NSRegularExpression(
            pattern: #"([?&|;\s])(token|sign|sig|signature|auth|auth_key|access_token|secret|pass|password|pwd|cookie|session|expires|expire|exp|key|api_key|apikey)=[^&|;\s]*"#,
            options: [.caseInsensitive]
        ) {
            canonical = re.stringByReplacingMatches(
                in: trimmed,
                range: NSRange(trimmed.startIndex..., in: trimmed),
                withTemplate: "$1"
            )
        }

        let digestHex = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(mediaIdPrefix)\(digestHex.prefix(32))"
    }

    public static func matchesEpisodeUrl(_ storedIdOrUrl: String, _ candidateEpisodeUrl: String) -> Bool {
        let storedId = mediaIdentityForUrl(storedIdOrUrl)
        let candidateId = mediaIdentityForUrl(candidateEpisodeUrl)
        return !storedId.isEmpty && storedId == candidateId
    }

    public var effectiveMediaId: String {
        let clean = episodeMediaId.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "" : Self.normalizeMediaId(clean)
    }

    public var key: String {
        "\(site)\n\(id)"
    }

    public var complete: Bool {
        guard duration >= 60_000 else { return false }
        let threshold = min(max(Int((Double(duration) * 0.05).rounded()), 15_000), 120_000)
        return position >= duration - threshold
    }

    public var resumePosition: Int {
        complete ? 0 : max(0, position)
    }

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(Double(position) / Double(duration), 0.0), 1.0)
    }

    public func toDictionary() -> [String: Any] {
        var out: [String: Any] = [
            "site": site,
            "id": id,
            "title": title,
            "poster": poster,
            "line": line,
            "episode": episode,
            "index": max(0, index),
            "position": max(0, position),
            "duration": max(0, duration),
            "updated": updated,
        ]
        if !lineId.isEmpty { out["lineId"] = lineId }
        let mid = effectiveMediaId
        if !mid.isEmpty { out["episodeMediaId"] = mid }
        if !audioTrackId.isEmpty { out["audioTrackId"] = audioTrackId }
        if !subtitleTrackId.isEmpty { out["subtitleTrackId"] = subtitleTrackId }
        if subtitleOffsetMs != 0 { out["subtitleOffsetMs"] = subtitleOffsetMs }
        if !subscriptionId.isEmpty { out["subscriptionId"] = subscriptionId }
        if !sourceKey.isEmpty { out["sourceKey"] = sourceKey }
        if !sourceApi.isEmpty { out["sourceApi"] = sourceApi }
        if !sourceExt.isEmpty { out["sourceExt"] = sourceExt }
        return out
    }

    public static func fromDictionary(_ dict: [String: Any]) -> WatchHistoryItem {
        let pos = Int(Self.num(dict["position"]))
        let dur = Int(Self.num(dict["duration"]))
        let idx = Int(Self.num(dict["index"]))
        let upd = Self.num(dict["updated"])
        let storedMid = Self.str(dict["episodeMediaId"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyUrl = Self.str(dict["episodeUrl"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedMid = !storedMid.isEmpty ? normalizeMediaId(storedMid) : mediaIdentityForUrl(legacyUrl)
        return WatchHistoryItem(
            site: Self.str(dict["site"]),
            id: Self.str(dict["id"]),
            title: Self.str(dict["title"]),
            poster: Self.str(dict["poster"]),
            line: Self.str(dict["line"]),
            lineId: Self.str(dict["lineId"]),
            episode: Self.str(dict["episode"]),
            episodeMediaId: resolvedMid,
            audioTrackId: Self.str(dict["audioTrackId"]),
            subtitleTrackId: Self.str(dict["subtitleTrackId"]),
            subtitleOffsetMs: Int(Self.num(dict["subtitleOffsetMs"])),
            subscriptionId: Self.str(dict["subscriptionId"]),
            sourceKey: Self.str(dict["sourceKey"]),
            sourceApi: Self.str(dict["sourceApi"]),
            sourceExt: Self.str(dict["sourceExt"]),
            index: max(0, idx),
            position: max(0, pos),
            duration: max(0, dur),
            updated: max(0, upd)
        )
    }

    private static func str(_ v: Any?) -> String {
        guard let v = v, !(v is NSNull) else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func num(_ v: Any?) -> Int64 {
        guard let v = v, !(v is NSNull) else { return 0 }
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String, let parsed = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return 0
    }
}

public typealias WatchHistoryEntry = WatchHistoryItem

public struct FavoriteItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var site: String
    public var title: String
    public var poster: String
    public var remarks: String
    public var updated: Int64

    private enum CodingKeys: String, CodingKey {
        case id, site, title, poster, remarks, updated
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case addedAt
    }

    public init(
        site: String,
        id: String,
        title: String,
        poster: String = "",
        remarks: String = "",
        updated: Int64 = 0
    ) {
        self.site = site
        self.id = id
        self.title = title
        self.poster = poster
        self.remarks = remarks
        self.updated = updated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.site = try c.decodeIfPresent(String.self, forKey: .site) ?? ""
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        self.remarks = try c.decodeIfPresent(String.self, forKey: .remarks) ?? ""
        let rawUpdated = try c.decodeIfPresent(Int64.self, forKey: .updated)
        let rawAddedAt = try lc.decodeIfPresent(Int64.self, forKey: .addedAt)
        let upd = rawUpdated ?? rawAddedAt ?? 0
        self.updated = max(0, upd)
    }

    public var key: String {
        "\(site)\n\(id)"
    }

    public func toDictionary() -> [String: Any] {
        [
            "site": site,
            "id": id,
            "title": title,
            "poster": poster,
            "remarks": remarks,
            "updated": updated,
        ]
    }

    public static func fromDictionary(_ dict: [String: Any]) -> FavoriteItem {
        let upd = Self.num(dict["updated"] ?? dict["addedAt"])
        return FavoriteItem(
            site: Self.str(dict["site"]),
            id: Self.str(dict["id"]),
            title: Self.str(dict["title"]),
            poster: Self.str(dict["poster"]),
            remarks: Self.str(dict["remarks"]),
            updated: max(0, upd)
        )
    }

    private static func str(_ v: Any?) -> String {
        guard let v = v, !(v is NSNull) else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func num(_ v: Any?) -> Int64 {
        guard let v = v, !(v is NSNull) else { return 0 }
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String, let parsed = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return 0
    }
}

public typealias FavoriteEntry = FavoriteItem

public struct VideoSkipRecord: Codable, Hashable, Sendable {
    public var intro: Int
    public var outro: Int
    public var updated: Int64

    private enum CodingKeys: String, CodingKey {
        case intro, outro, updated
    }

    public init(intro: Int = 0, outro: Int = 0, updated: Int64 = 0) {
        self.intro = min(max(0, intro), 600)
        self.outro = min(max(0, outro), 600)
        self.updated = max(0, updated)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            intro: try c.decodeIfPresent(Int.self, forKey: .intro) ?? 0,
            outro: try c.decodeIfPresent(Int.self, forKey: .outro) ?? 0,
            updated: try c.decodeIfPresent(Int64.self, forKey: .updated) ?? 0
        )
    }
}

// MARK: - Episode & Series Scrape Overrides

public struct EpisodeScrapeOverride: Codable, Hashable, Sendable {
    public var customTitle: String
    public var episodeOffset: Int
    public var sortByEpisodeNumber: Bool
    public var hideSpecials: Bool
    public var enabled: Bool
    public var manualEpisodeMap: [String: Int]
    public var rawJson: String

    private enum CodingKeys: String, CodingKey {
        case customTitle, episodeOffset, sortByEpisodeNumber, hideSpecials, enabled, manualEpisodeMap, rawJson
    }

    public init(
        customTitle: String = "",
        episodeOffset: Int = 0,
        sortByEpisodeNumber: Bool = false,
        hideSpecials: Bool = false,
        enabled: Bool = false,
        manualEpisodeMap: [String: Int] = [:],
        rawJson: String = ""
    ) {
        self.customTitle = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.episodeOffset = min(max(episodeOffset, -500), 500)
        self.sortByEpisodeNumber = sortByEpisodeNumber
        self.hideSpecials = hideSpecials
        self.enabled = enabled
        self.manualEpisodeMap = manualEpisodeMap
        self.rawJson = rawJson
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            customTitle: try c.decodeIfPresent(String.self, forKey: .customTitle) ?? "",
            episodeOffset: try c.decodeIfPresent(Int.self, forKey: .episodeOffset) ?? 0,
            sortByEpisodeNumber: try c.decodeIfPresent(Bool.self, forKey: .sortByEpisodeNumber) ?? false,
            hideSpecials: try c.decodeIfPresent(Bool.self, forKey: .hideSpecials) ?? false,
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            manualEpisodeMap: (try? c.decode([String: Int].self, forKey: .manualEpisodeMap)) ?? [:],
            rawJson: try c.decodeIfPresent(String.self, forKey: .rawJson) ?? ""
        )
    }

    public var isDefault: Bool {
        customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && episodeOffset == 0
            && !sortByEpisodeNumber
            && !hideSpecials
            && !enabled
            && manualEpisodeMap.isEmpty
            && rawJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func fromDictionary(_ dict: [String: Any], rawJson: String = "") -> EpisodeScrapeOverride {
        var manual: [String: Int] = [:]
        if let rawMap = dict["manualEpisodeMap"] as? [String: Any] {
            for (k, v) in rawMap {
                let parsedVal: Int? = (v as? NSNumber)?.intValue
                    ?? (v as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                if let val = parsedVal, val > 0 {
                    manual[k] = val
                }
            }
        }
        let offset: Int = (dict["episodeOffset"] as? NSNumber)?.intValue
            ?? (dict["episodeOffset"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? 0
        let resolvedRaw: String = {
            if !rawJson.isEmpty { return rawJson }
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]) {
                return String(decoding: data, as: UTF8.self)
            }
            return ""
        }()
        return EpisodeScrapeOverride(
            customTitle: (dict["customTitle"] as? String) ?? "",
            episodeOffset: offset,
            sortByEpisodeNumber: (dict["sortByEpisodeNumber"] as? Bool) ?? false,
            hideSpecials: (dict["hideSpecials"] as? Bool) ?? false,
            enabled: (dict["enabled"] as? Bool) ?? false,
            manualEpisodeMap: manual,
            rawJson: resolvedRaw
        )
    }
}

public struct EpisodeManualCalibration: Codable, Hashable, Sendable {
    public var seasonNumber: Int?
    public var episodeNumber: Int?
    public var isSpecial: Bool
    public var workTitle: String
    public var danmuBoundEpisodeId: String
    public var danmuSourceOrigin: String
    public var danmuAnimeId: String
    public var danmuAnimeTitle: String
    public var danmuEpisodeTitle: String
    public var updatedAtMs: Int64

    private enum CodingKeys: String, CodingKey {
        case seasonNumber, episodeNumber, isSpecial, workTitle
        case danmuBoundEpisodeId, danmuSourceOrigin, danmuAnimeId, danmuAnimeTitle, danmuEpisodeTitle, updatedAtMs
    }

    public init(
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        isSpecial: Bool = false,
        workTitle: String = "",
        danmuBoundEpisodeId: String = "",
        danmuSourceOrigin: String = "",
        danmuAnimeId: String = "",
        danmuAnimeTitle: String = "",
        danmuEpisodeTitle: String = "",
        updatedAtMs: Int64 = 0
    ) {
        self.seasonNumber = (seasonNumber ?? 0) > 0 ? seasonNumber : nil
        self.episodeNumber = (episodeNumber ?? 0) > 0 ? episodeNumber : nil
        self.isSpecial = isSpecial
        self.workTitle = workTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuBoundEpisodeId = danmuBoundEpisodeId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuSourceOrigin = danmuSourceOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuAnimeId = danmuAnimeId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuAnimeTitle = danmuAnimeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuEpisodeTitle = danmuEpisodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.updatedAtMs = max(0, updatedAtMs)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            seasonNumber: try c.decodeIfPresent(Int.self, forKey: .seasonNumber),
            episodeNumber: try c.decodeIfPresent(Int.self, forKey: .episodeNumber),
            isSpecial: try c.decodeIfPresent(Bool.self, forKey: .isSpecial) ?? false,
            workTitle: try c.decodeIfPresent(String.self, forKey: .workTitle) ?? "",
            danmuBoundEpisodeId: try c.decodeIfPresent(String.self, forKey: .danmuBoundEpisodeId) ?? "",
            danmuSourceOrigin: try c.decodeIfPresent(String.self, forKey: .danmuSourceOrigin) ?? "",
            danmuAnimeId: try c.decodeIfPresent(String.self, forKey: .danmuAnimeId) ?? "",
            danmuAnimeTitle: try c.decodeIfPresent(String.self, forKey: .danmuAnimeTitle) ?? "",
            danmuEpisodeTitle: try c.decodeIfPresent(String.self, forKey: .danmuEpisodeTitle) ?? "",
            updatedAtMs: try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
        )
    }

    public static func fromDictionary(_ dict: [String: Any]) -> EpisodeManualCalibration {
        let s: Int? = (dict["seasonNumber"] as? NSNumber)?.intValue
            ?? (dict["seasonNumber"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let e: Int? = (dict["episodeNumber"] as? NSNumber)?.intValue
            ?? (dict["episodeNumber"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return EpisodeManualCalibration(
            seasonNumber: s,
            episodeNumber: e,
            isSpecial: (dict["isSpecial"] as? Bool) ?? false,
            workTitle: (dict["workTitle"] as? String) ?? "",
            danmuBoundEpisodeId: (dict["danmuBoundEpisodeId"] as? String) ?? "",
            danmuSourceOrigin: (dict["danmuSourceOrigin"] as? String) ?? "",
            danmuAnimeId: (dict["danmuAnimeId"] as? String) ?? "",
            danmuAnimeTitle: (dict["danmuAnimeTitle"] as? String) ?? "",
            danmuEpisodeTitle: (dict["danmuEpisodeTitle"] as? String) ?? "",
            updatedAtMs: (dict["updatedAtMs"] as? NSNumber)?.int64Value ?? 0
        )
    }
}

public struct SeriesScrapeOverride: Codable, Hashable, Sendable {
    public var matchedTitle: String
    public var matchedYear: String
    public var source: String
    public var subjectId: String
    public var isTv: Bool
    public var isMotionComic: Bool
    public var posterUrl: String
    public var backdropUrl: String
    public var logoUrl: String
    public var synopsis: String
    public var doubanScore: Double?
    public var episodeOffset: Int
    public var sortByScrapedEpisode: Bool?
    public var hideSpecials: Bool
    public var danmuTitleOverride: String
    public var danmuAnimeId: String
    public var danmuOrigin: String
    public var episodeNumberOverrides: [String: Int]
    public var episodeCalibrations: [String: EpisodeManualCalibration]
    public var updatedAtMs: Int64
    public var rawJson: String

    private enum CodingKeys: String, CodingKey {
        case matchedTitle, matchedYear, source, subjectId, isTv, isMotionComic
        case posterUrl, backdropUrl, logoUrl, synopsis, doubanScore, episodeOffset, sortByScrapedEpisode
        case hideSpecials, danmuTitleOverride, danmuAnimeId, danmuOrigin
        case episodeNumberOverrides, episodeCalibrations, updatedAtMs, rawJson
    }

    public init(
        matchedTitle: String = "",
        matchedYear: String = "",
        source: String = "",
        subjectId: String = "",
        isTv: Bool = true,
        isMotionComic: Bool = false,
        posterUrl: String = "",
        backdropUrl: String = "",
        logoUrl: String = "",
        synopsis: String = "",
        doubanScore: Double? = nil,
        episodeOffset: Int = 0,
        sortByScrapedEpisode: Bool? = nil,
        hideSpecials: Bool = false,
        danmuTitleOverride: String = "",
        danmuAnimeId: String = "",
        danmuOrigin: String = "",
        episodeNumberOverrides: [String: Int] = [:],
        episodeCalibrations: [String: EpisodeManualCalibration] = [:],
        updatedAtMs: Int64 = 0,
        rawJson: String = ""
    ) {
        self.matchedTitle = matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.matchedYear = matchedYear.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        self.subjectId = subjectId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isTv = isTv
        self.isMotionComic = isMotionComic
        self.posterUrl = posterUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.backdropUrl = backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.logoUrl = logoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.synopsis = synopsis
        self.doubanScore = doubanScore
        self.episodeOffset = episodeOffset
        self.sortByScrapedEpisode = sortByScrapedEpisode
        self.hideSpecials = hideSpecials
        self.danmuTitleOverride = danmuTitleOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuAnimeId = danmuAnimeId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.danmuOrigin = danmuOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        self.episodeNumberOverrides = episodeNumberOverrides
        self.episodeCalibrations = episodeCalibrations
        self.updatedAtMs = max(0, updatedAtMs)
        self.rawJson = rawJson
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            matchedTitle: try c.decodeIfPresent(String.self, forKey: .matchedTitle) ?? "",
            matchedYear: try c.decodeIfPresent(String.self, forKey: .matchedYear) ?? "",
            source: try c.decodeIfPresent(String.self, forKey: .source) ?? "",
            subjectId: try c.decodeIfPresent(String.self, forKey: .subjectId) ?? "",
            isTv: try c.decodeIfPresent(Bool.self, forKey: .isTv) ?? true,
            isMotionComic: try c.decodeIfPresent(Bool.self, forKey: .isMotionComic) ?? false,
            posterUrl: try c.decodeIfPresent(String.self, forKey: .posterUrl) ?? "",
            backdropUrl: try c.decodeIfPresent(String.self, forKey: .backdropUrl) ?? "",
            logoUrl: try c.decodeIfPresent(String.self, forKey: .logoUrl) ?? "",
            synopsis: try c.decodeIfPresent(String.self, forKey: .synopsis) ?? "",
            doubanScore: try c.decodeIfPresent(Double.self, forKey: .doubanScore),
            episodeOffset: try c.decodeIfPresent(Int.self, forKey: .episodeOffset) ?? 0,
            sortByScrapedEpisode: try c.decodeIfPresent(Bool.self, forKey: .sortByScrapedEpisode),
            hideSpecials: try c.decodeIfPresent(Bool.self, forKey: .hideSpecials) ?? false,
            danmuTitleOverride: try c.decodeIfPresent(String.self, forKey: .danmuTitleOverride) ?? "",
            danmuAnimeId: try c.decodeIfPresent(String.self, forKey: .danmuAnimeId) ?? "",
            danmuOrigin: try c.decodeIfPresent(String.self, forKey: .danmuOrigin) ?? "",
            episodeNumberOverrides: (try? c.decode([String: Int].self, forKey: .episodeNumberOverrides)) ?? [:],
            episodeCalibrations: (try? c.decode([String: EpisodeManualCalibration].self, forKey: .episodeCalibrations)) ?? [:],
            updatedAtMs: try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0,
            rawJson: try c.decodeIfPresent(String.self, forKey: .rawJson) ?? ""
        )
    }

    public var isEmpty: Bool {
        matchedTitle.isEmpty
            && subjectId.isEmpty
            && posterUrl.isEmpty
            && backdropUrl.isEmpty
            && logoUrl.isEmpty
            && episodeOffset == 0
            && sortByScrapedEpisode == nil
            && !hideSpecials
            && episodeNumberOverrides.isEmpty
            && episodeCalibrations.isEmpty
            && danmuTitleOverride.isEmpty
            && danmuAnimeId.isEmpty
            && rawJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func fromDictionary(_ dict: [String: Any], rawJson: String = "") -> SeriesScrapeOverride {
        var epNums: [String: Int] = [:]
        if let rawNums = dict["episodeNumberOverrides"] as? [String: Any] {
            for (k, v) in rawNums {
                if let n = (v as? NSNumber)?.intValue { epNums[k] = n }
            }
        }
        var calibs: [String: EpisodeManualCalibration] = [:]
        if let rawCalibs = dict["episodeCalibrations"] as? [String: Any] {
            for (k, v) in rawCalibs {
                if let map = v as? [String: Any] {
                    calibs[k] = EpisodeManualCalibration.fromDictionary(map)
                }
            }
        }
        let resolvedRaw: String = {
            if !rawJson.isEmpty { return rawJson }
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]) {
                return String(decoding: data, as: UTF8.self)
            }
            return ""
        }()
        let camelLogo = (dict["logoUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedLogoUrl = !camelLogo.isEmpty ? camelLogo : ((dict["logo_url"] as? String) ?? "")
        return SeriesScrapeOverride(
            matchedTitle: (dict["matchedTitle"] as? String) ?? "",
            matchedYear: (dict["matchedYear"] as? String) ?? "",
            source: (dict["source"] as? String) ?? "",
            subjectId: (dict["subjectId"] as? String) ?? "",
            isTv: (dict["isTv"] as? Bool) ?? true,
            isMotionComic: (dict["isMotionComic"] as? Bool) ?? false,
            posterUrl: (dict["posterUrl"] as? String) ?? "",
            backdropUrl: (dict["backdropUrl"] as? String) ?? "",
            logoUrl: resolvedLogoUrl,
            synopsis: (dict["synopsis"] as? String) ?? "",
            doubanScore: (dict["doubanScore"] as? NSNumber)?.doubleValue,
            episodeOffset: (dict["episodeOffset"] as? NSNumber)?.intValue ?? 0,
            sortByScrapedEpisode: dict["sortByScrapedEpisode"] as? Bool,
            hideSpecials: (dict["hideSpecials"] as? Bool) ?? false,
            danmuTitleOverride: (dict["danmuTitleOverride"] as? String) ?? "",
            danmuAnimeId: (dict["danmuAnimeId"] as? String) ?? "",
            danmuOrigin: (dict["danmuOrigin"] as? String) ?? "",
            episodeNumberOverrides: epNums,
            episodeCalibrations: calibs,
            updatedAtMs: (dict["updatedAtMs"] as? NSNumber)?.int64Value ?? 0,
            rawJson: resolvedRaw
        )
    }
}

// MARK: - Playback & Appearance Preferences

public enum IosPlaybackEngineMode: String, Codable, CaseIterable, Hashable, Sendable {
    case avplayer
    case mpv

    public var labelZh: String {
        switch self {
        case .avplayer: return "Apple 原生 (AVPlayer 低功耗)"
        case .mpv: return "MPV 全能解码"
        }
    }

    public var shortLabel: String {
        switch self {
        case .avplayer: return "AVPlayer"
        case .mpv: return "MPV"
        }
    }

    public static func fromId(_ raw: String?) -> IosPlaybackEngineMode {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "mpv": return .mpv
        case "avplayer", "avkit", "mdk": return .avplayer
        default: return .avplayer
        }
    }
}

public enum IosDecoderTier: String, Codable, CaseIterable, Hashable, Sendable {
    case avPlayerHardware = "av_hw"
    case avPlayerProxyWash = "av_proxy_wash"
    case mpvMetalHardware = "mpv_hw"
    case mpvMultiCoreSoftware = "mpv_sw"

    public var title: String {
        switch self {
        case .avPlayerHardware:
            return "AVPlayer 原生硬解"
        case .avPlayerProxyWash:
            return "AVPlayer 代理洗流"
        case .mpvMetalHardware:
            return "libmpv Metal 硬解"
        case .mpvMultiCoreSoftware:
            return "libmpv 多核软解"
        }
    }

    public var shortLabel: String {
        switch self {
        case .avPlayerHardware:
            return "AV硬解"
        case .avPlayerProxyWash:
            return "AV洗流"
        case .mpvMetalHardware:
            return "MPV硬解"
        case .mpvMultiCoreSoftware:
            return "MPV软解"
        }
    }

    public var subtitle: String {
        switch self {
        case .avPlayerHardware:
            return "原生超清硬解 · 低功耗与原彩 EDR"
        case .avPlayerProxyWash:
            return "自动补齐请求头并剥离伪装分片垃圾头"
        case .mpvMetalHardware:
            return "VideoToolbox 零拷贝硬解 · 4K Remux / 多声道 / ASS"
        case .mpvMultiCoreSoftware:
            return "全格式多核软解兼容（Hi10P / AV1 / VC-1 / RMVB）"
        }
    }

    public var engineMode: IosPlaybackEngineMode {
        switch self {
        case .avPlayerHardware, .avPlayerProxyWash:
            return .avplayer
        case .mpvMetalHardware, .mpvMultiCoreSoftware:
            return .mpv
        }
    }

    public var requiresProxyWash: Bool {
        self == .avPlayerProxyWash
    }

    public var mpvHwdecValue: String {
        switch self {
        case .mpvMultiCoreSoftware:
            return "no"
        case .mpvMetalHardware, .avPlayerHardware, .avPlayerProxyWash:
            return "videotoolbox"
        }
    }

    public var mpvLavcThreadsValue: String {
        switch self {
        case .mpvMultiCoreSoftware:
            return "auto"
        case .mpvMetalHardware, .avPlayerHardware, .avPlayerProxyWash:
            return "0"
        }
    }

    public var badgeLabel: String {
        shortLabel
    }

    public static func fromId(_ raw: String?) -> IosDecoderTier? {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !norm.isEmpty, norm != "auto" else { return nil }
        switch norm {
        case "av_hw", "avplayer_hw", "avplayerhardware", "tier1", "1":
            return .avPlayerHardware
        case "av_proxy_wash", "av_wash", "avplayer_proxy_wash", "avplayerproxywash", "tier2", "2":
            return .avPlayerProxyWash
        case "mpv_hw", "mpv_metal_hw", "mpvmetalhardware", "tier3", "3":
            return .mpvMetalHardware
        case "mpv_sw", "mpv_software", "mpvmulticoresoftware", "tier4", "4":
            return .mpvMultiCoreSoftware
        default:
            return IosDecoderTier(rawValue: norm)
        }
    }
}

public enum IosHdrToneMappingMode: String, Codable, CaseIterable, Hashable, Sendable {
    case auto
    case bt2390 = "bt.2390"
    case bt2446a = "bt.2446a"
    case hable
    case clip

    public var labelZh: String {
        switch self {
        case .auto: return "自动 (BT.2390 动态)"
        case .bt2390: return "BT.2390 电影动态映射"
        case .bt2446a: return "BT.2446a 高亮保留"
        case .hable: return "Hable 柔和映射"
        case .clip: return "原生高光直出 (Clip)"
        }
    }

    public var mpvToneMapping: String {
        switch self {
        case .auto, .bt2390: return "bt.2390"
        case .bt2446a: return "bt.2446a"
        case .hable: return "hable"
        case .clip: return "clip"
        }
    }

    public var computePeak: String {
        // Align with macOS OpenGL / iOS OpenGL ES 3.0 (no compute shaders in ra_gl): always disable hdr-compute-peak.
        "no"
    }

    public static func fromId(_ raw: String?) -> IosHdrToneMappingMode {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "bt.2390", "bt2390": return .bt2390
        case "bt.2446a", "bt2446a": return .bt2446a
        case "hable": return .hable
        case "clip": return .clip
        default: return .auto
        }
    }
}

public enum VocalLoudnessPreset: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case light
    case standard
    case cinemaVocal = "cinema_vocal"

    public var labelZh: String {
        switch self {
        case .off: return "关闭"
        case .light: return "轻度"
        case .standard: return "标准"
        case .cinemaVocal: return "影院人声"
        }
    }

    public var volumeMax: Int {
        switch self {
        case .off: return 100
        case .light: return 150
        case .standard, .cinemaVocal: return 200
        }
    }

    public var audioFilter: String {
        switch self {
        case .off:
            return ""
        case .light:
            return "lavfi=[dynaudnorm=f=150:g=15:p=0.90:m=3.0]"
        case .standard:
            return "lavfi=[dynaudnorm=f=150:g=15:p=0.95:m=6.0]"
        case .cinemaVocal:
            return "lavfi=[highpass=f=90,equalizer=f=1800:t=q:w=1.2:g=3.5,dynaudnorm=f=120:g=11:p=0.95:m=8.0]"
        }
    }

    public static func fromId(_ raw: String?) -> VocalLoudnessPreset {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "light": return .light
        case "standard": return .standard
        case "cinema_vocal", "cinemavocal": return .cinemaVocal
        default: return .off
        }
    }
}

public enum AppThemeMode: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case light
    case dark

    public static func fromId(_ raw: String?) -> AppThemeMode {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "light": return .light
        case "dark": return .dark
        default: return .system
        }
    }
}

public enum DoubleTapZoneAction: String, Codable, CaseIterable, Hashable, Sendable {
    case seekBackward10 = "seek_back_10"
    case seekBackward15 = "seek_back_15"
    case togglePlayPause = "play_pause"
    case seekForward10 = "seek_fwd_10"
    case seekForward15 = "seek_fwd_15"
    case cycleAspectRatio = "cycle_aspect"
    case toggleDanmu = "toggle_danmu"
    case toggleSubtitle = "toggle_subtitle"
    case nextEpisode = "next_episode"
    case toggleScreenLock = "toggle_lock"
    case none = "none"

    public static func fromId(_ raw: String?) -> DoubleTapZoneAction {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty
        else {
            return .none
        }
        return DoubleTapZoneAction(rawValue: trimmed) ?? .none
    }

    public var title: String {
        switch self {
        case .seekBackward10: return "快退 10 秒"
        case .seekBackward15: return "快退 15 秒"
        case .togglePlayPause: return "播放 / 暂停"
        case .seekForward10: return "快进 10 秒"
        case .seekForward15: return "快进 15 秒"
        case .cycleAspectRatio: return "切换画面比例"
        case .toggleDanmu: return "开关弹幕"
        case .toggleSubtitle: return "开关字幕"
        case .nextEpisode: return "下一集"
        case .toggleScreenLock: return "锁屏 / 解锁"
        case .none: return "无操作"
        }
    }

    public var symbolName: String {
        switch self {
        case .seekBackward10: return "gobackward.10"
        case .seekBackward15: return "gobackward.15"
        case .togglePlayPause: return "playpause.fill"
        case .seekForward10: return "goforward.10"
        case .seekForward15: return "goforward.15"
        case .cycleAspectRatio: return "aspectratio"
        case .toggleDanmu: return "text.bubble"
        case .toggleSubtitle: return "captions.bubble"
        case .nextEpisode: return "forward.end.fill"
        case .toggleScreenLock: return "lock.fill"
        case .none: return "nosign"
        }
    }
}

/// Overlay corner position for the transparent stylized title ClearLogo in CinemaPlayerViewController.
public enum PlayerClearLogoPosition: String, Codable, CaseIterable, Hashable, Sendable {
    case topLeft = "top_left"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"

    public static func fromId(_ raw: String?) -> PlayerClearLogoPosition {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "bottom_left", "bottomleft", "bl":
            return .bottomLeft
        case "bottom_right", "bottomright", "br":
            return .bottomRight
        case "top_left", "topleft", "tl":
            return .topLeft
        default:
            return .topLeft
        }
    }

    public var labelZh: String {
        switch self {
        case .topLeft: return "左上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        }
    }

    public var symbolName: String {
        switch self {
        case .topLeft: return "arrow.up.left.square"
        case .bottomLeft: return "arrow.down.left.square"
        case .bottomRight: return "arrow.down.right.square"
        }
    }
}

/// Visibility lifecycle mode for the transparent stylized title ClearLogo in CinemaPlayerViewController.
public enum PlayerClearLogoVisibilityMode: String, Codable, CaseIterable, Hashable, Sendable {
    case alwaysVisible = "always"
    case fadeWithHud = "fade_with_hud"
    case hidden = "hidden"

    public static func fromId(_ raw: String?) -> PlayerClearLogoVisibilityMode {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "always", "always_visible", "alwaysvisible", "on":
            return .alwaysVisible
        case "hidden", "off", "none", "disabled":
            return .hidden
        case "fade_with_hud", "fadewithhud", "fade", "auto_hide", "autohide":
            return .fadeWithHud
        default:
            return .fadeWithHud
        }
    }

    public var labelZh: String {
        switch self {
        case .alwaysVisible: return "常显"
        case .fadeWithHud: return "渐隐"
        case .hidden: return "不显"
        }
    }

    public var shortLabel: String {
        labelZh
    }

    public var symbolName: String {
        switch self {
        case .alwaysVisible: return "eye.fill"
        case .fadeWithHud: return "sparkles.rectangle.stack"
        case .hidden: return "eye.slash"
        }
    }
}

public struct UserProfile: Codable, Hashable, Sendable {
    public static let presetAvatarIds: [String] = [
        "cinema_prism",
        "film_reel",
        "neon_director",
        "starlight_cat",
        "retro_projector",
        "midnight_owl",
    ]

    public var nickname: String
    public var bio: String
    public var presetAvatarId: String
    public var customAvatarFileName: String?
    public var updatedAtMs: Int64

    public init(
        nickname: String = "影迷用户",
        bio: String = "私人影院 · 原生沉浸体验",
        presetAvatarId: String = "cinema_prism",
        customAvatarFileName: String? = nil,
        updatedAtMs: Int64 = 0
    ) {
        let cleanNick = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.nickname = cleanNick.isEmpty ? "影迷用户" : cleanNick
        let cleanBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bio = cleanBio.isEmpty ? "私人影院 · 原生沉浸体验" : cleanBio
        self.presetAvatarId = Self.presetAvatarIds.contains(presetAvatarId) ? presetAvatarId : "cinema_prism"
        let cleanFile = customAvatarFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customAvatarFileName = (cleanFile?.isEmpty == false) ? cleanFile : nil
        self.updatedAtMs = updatedAtMs
    }
}

public struct PlaybackPreferences: Codable, Hashable, Sendable {
    public static let supportedAmbientThemes = ["aurora", "twilight", "ocean", "amber", "nebula", "frost"]
    public static let supportedAmbientIntensities = ["soft", "standard", "vivid"]
    public static let defaultToolbarItems: [String] = [
        "episodes", "lines", "speed", "engine", "danmu_subtitle", "aspect", "fullscreen", "more",
    ]
    public static let allToolbarItemIds: [String] = [
        "episodes", "lines", "speed", "engine", "danmu_subtitle", "aspect", "fullscreen",
        "audio", "skip_intro_outro", "loudness", "anime4k", "sleep_timer", "pip", "more",
    ]
    public static let defaultHomeSectionOrder: [String] = [
        "mounted_libraries",
        "watch_history",
        "disc_widescreen_radar",
        "disc_editorial_picks",
        "disc_hot_stream",
        "disc_mood_capsules",
        "disc_studio_galleries",
        "disc_poster_mosaics",
        "source_updates",
    ]

    public var skipIntroSec: Int
    public var skipOutroSec: Int
    public var playSpeed: Double
    public var autoNext: Bool
    public var episodesDescending: Bool
    public var repeatMode: String
    public var selectedSiteKey: String
    public var preferredSiteKey: String
    public var preferredLine: String
    public var netdiskQuality: String {
        didSet {
            if Self.normalizeNetdiskQuality(preferredQuality) != netdiskQuality {
                preferredQuality = netdiskQuality
            }
        }
    }
    public var preferredQuality: String {
        didSet {
            let mapped = Self.normalizeNetdiskQuality(preferredQuality)
            if netdiskQuality != mapped {
                netdiskQuality = mapped
            }
        }
    }
    public var playerKernel: String
    public var iosEngineMode: IosPlaybackEngineMode
    public var preferredDecoderTier: IosDecoderTier?
    public var hdrToneMapping: IosHdrToneMappingMode
    public var experimentalHdr10NativeEdr: Bool
    public var vocalLoudness: VocalLoudnessPreset
    public var anime4kLightweight: Bool
    public var iosMpvLargeBuffer: Bool
    public var appThemeMode: AppThemeMode
    public var ambientGlowEnabled: Bool
    public var ambientTheme: String
    public var ambientIntensity: String
    public var ambientPosterSync: Bool
    public var hlsAdStripEnabled: Bool
    public var diskCacheMaxMb: Int
    public var defaultAspectMode: String
    public var playerAlwaysShowClock: Bool
    public var gridDensity: String
    public var cardSubtitleMode: String
    public var showHeroBanner: Bool
    public var showContinueWatching: Bool
    public var showCuratedDiscovery: Bool
    public var showMountedLibraries: Bool
    public var homeSectionOrder: [String]
    public var homeSectionHidden: [String]
    public var iosPlayerToolbarItems: [String]
    public var netdiskDriveOrder: [String]
    public var prioritizeLoggedInDrives: Bool
    public var liveAutoCategorize: Bool
    public var liveHideUnreachable: Bool
    public var doubleTapLeftAction: DoubleTapZoneAction
    public var doubleTapCenterAction: DoubleTapZoneAction
    public var doubleTapRightAction: DoubleTapZoneAction
    public var tmdbApiMirror: String
    public var tmdbImageMirror: String
    public var duoPosturePreviewMode: String
    public var playerClearLogoPosition: PlayerClearLogoPosition
    public var playerClearLogoVisibilityMode: PlayerClearLogoVisibilityMode
    public var playerClearLogoScale: Double
    public var playerClearLogoOffsetX: Double
    public var playerClearLogoOffsetY: Double

    public static let playerClearLogoMinScale: Double = 0.5
    public static let playerClearLogoMaxScale: Double = 1.8
    public static let playerClearLogoMaxOffsetPt: Double = 140.0

    public static func clampPlayerClearLogoScale(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1.0 }
        return min(max(raw, playerClearLogoMinScale), playerClearLogoMaxScale)
    }

    public static func clampPlayerClearLogoOffset(_ raw: Double) -> Double {
        guard raw.isFinite else { return 0.0 }
        return min(max(raw, -playerClearLogoMaxOffsetPt), playerClearLogoMaxOffsetPt)
    }

    public static let supportedDuoPosturePreviewModes: [String] = [
        "auto",
        "duoOuter",
        "duoInnerLandscape",
        "duoInnerPortrait",
        "duoTabletop",
        "duoBookFolded",
    ]

    public static func normalizeDuoPosturePreviewMode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "auto" }
        switch trimmed.lowercased() {
        case "auto":
            return "auto"
        case "duoouter", "duooutercompact":
            return "duoOuter"
        case "duoinnerlandscape":
            return "duoInnerLandscape"
        case "duoinnerportrait":
            return "duoInnerPortrait"
        case "duotabletop", "iphoneduotabletop", "duotabletophorizontal":
            return "duoTabletop"
        case "duobookfolded", "iphoneduobook", "duobook", "duobookdualvertical":
            return "duoBookFolded"
        case "compactphone", "iphoneduofolded":
            return "compactPhone"
        default:
            return "auto"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case skipIntroSec, skipOutroSec, playSpeed, autoNext, episodesDescending, repeatMode
        case selectedSiteKey, preferredSiteKey, preferredLine, netdiskQuality, preferredQuality, playerKernel
        case iosEngineMode, preferredDecoderTier, hdrToneMapping, experimentalHdr10NativeEdr, vocalLoudness, anime4kLightweight, iosMpvLargeBuffer
        case appThemeMode, ambientGlowEnabled, ambientTheme, ambientIntensity, ambientPosterSync
        case hlsAdStripEnabled, diskCacheMaxMb, defaultAspectMode, playerAlwaysShowClock
        case gridDensity, cardSubtitleMode
        case showHeroBanner, showContinueWatching, showCuratedDiscovery, showMountedLibraries
        case homeSectionOrder, homeSectionHidden, iosPlayerToolbarItems
        case netdiskDriveOrder, prioritizeLoggedInDrives, liveAutoCategorize, liveHideUnreachable
        case doubleTapLeftAction, doubleTapCenterAction, doubleTapRightAction
        case tmdbApiMirror, tmdbImageMirror, duoPosturePreviewMode
        case playerClearLogoPosition, playerClearLogoVisibilityMode
        case playerClearLogoScale, playerClearLogoOffsetX, playerClearLogoOffsetY
    }

    public static func normalizeNetdiskQuality(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "4k_hdr", "4k_netdisk", "4k", "hdr", "uhd", "2160p", "original":
            return "4k_hdr"
        case "1080p", "fhd", "hd":
            return "1080p"
        default:
            return "auto"
        }
    }

    /// Validates against all 14 toolbar IDs, deduplicates, defaults to `defaultToolbarItems` when empty,
    /// and always keeps `"more"` pinned at the end.
    public static func normalizeToolbarItems(_ raw: [String]) -> [String] {
        let validSet = Set(allToolbarItemIds)
        var seen = Set<String>()
        var out: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard validSet.contains(trimmed), trimmed != "more", seen.insert(trimmed).inserted else {
                continue
            }
            out.append(trimmed)
        }
        if out.isEmpty {
            out = defaultToolbarItems.filter { $0 != "more" }
        }
        out.append("more")
        return out
    }

    /// Returns the effective ordered section IDs for rendering on Home without mutating `homeSectionOrder`.
    /// Preserves user ordering and inserts `"mounted_libraries"` at its default slot (before `"watch_history"`
    /// or index 0) when upgrading from a legacy saved order that omitted it.
    public func effectiveHomeSectionOrder() -> [String] {
        let base = homeSectionOrder.isEmpty ? Self.defaultHomeSectionOrder : homeSectionOrder
        var result: [String] = []
        var seen = Set<String>()
        for id in base where seen.insert(id).inserted {
            result.append(id)
        }
        if !seen.contains("mounted_libraries") {
            if let watchIdx = result.firstIndex(of: "watch_history") {
                result.insert("mounted_libraries", at: watchIdx)
            } else {
                result.insert("mounted_libraries", at: 0)
            }
            seen.insert("mounted_libraries")
        }
        return result
    }

    /// Returns a normalized full list of all known Home section IDs for the reorder editor UI,
    /// placing missing `"mounted_libraries"` before `"watch_history"` (or index 0) and appending
    /// any other missing default section IDs at the end.
    public func normalizedHomeSectionOrderForEditor() -> [String] {
        let defaults = Self.defaultHomeSectionOrder
        let defaultSet = Set(defaults)
        var merged: [String] = []
        var seen = Set<String>()
        for id in homeSectionOrder where defaultSet.contains(id) && seen.insert(id).inserted {
            merged.append(id)
        }
        if !seen.contains("mounted_libraries") {
            if let watchIdx = merged.firstIndex(of: "watch_history") {
                merged.insert("mounted_libraries", at: watchIdx)
            } else {
                merged.insert("mounted_libraries", at: 0)
            }
            seen.insert("mounted_libraries")
        }
        for id in defaults where seen.insert(id).inserted {
            merged.append(id)
        }
        return merged
    }

    /// Unified Home visibility check for `"mounted_libraries"`, honoring both `showMountedLibraries`
    /// and `homeSectionHidden`.
    public var isMountedLibrariesVisibleOnHome: Bool {
        showMountedLibraries && !homeSectionHidden.contains("mounted_libraries")
    }

    /// Symmetrically updates both `showMountedLibraries` and `homeSectionHidden` so the Settings switch,
    /// Home section header menu, and `HomeSectionsOrderViewController` remain strictly synchronized.
    public mutating func setMountedLibrariesVisibleOnHome(_ visible: Bool) {
        showMountedLibraries = visible
        var hidden = Set(homeSectionHidden)
        if visible {
            hidden.remove("mounted_libraries")
        } else {
            hidden.insert("mounted_libraries")
        }
        homeSectionHidden = hidden.sorted()
    }

    public init(
        skipIntroSec: Int = 0,
        skipOutroSec: Int = 0,
        playSpeed: Double = 1.0,
        autoNext: Bool = true,
        episodesDescending: Bool = false,
        repeatMode: String = "off",
        selectedSiteKey: String = "",
        preferredSiteKey: String = "",
        preferredLine: String = "",
        netdiskQuality: String = "auto",
        playerKernel: String = "range_proxy",
        iosEngineMode: IosPlaybackEngineMode = .avplayer,
        hdrToneMapping: IosHdrToneMappingMode = .auto,
        experimentalHdr10NativeEdr: Bool = false,
        vocalLoudness: VocalLoudnessPreset = .off,
        anime4kLightweight: Bool = false,
        appThemeMode: AppThemeMode = .dark,
        ambientGlowEnabled: Bool = true,
        ambientTheme: String = "aurora",
        ambientIntensity: String = "standard",
        ambientPosterSync: Bool = true,
        hlsAdStripEnabled: Bool = true,
        diskCacheMaxMb: Int = 512,
        defaultAspectMode: String = "contain",
        playerAlwaysShowClock: Bool = true,
        showHeroBanner: Bool = true,
        showContinueWatching: Bool = true,
        showCuratedDiscovery: Bool = true,
        showMountedLibraries: Bool = true,
        homeSectionOrder: [String] = PlaybackPreferences.defaultHomeSectionOrder,
        homeSectionHidden: [String] = [],
        iosPlayerToolbarItems: [String] = PlaybackPreferences.defaultToolbarItems,
        netdiskDriveOrder: [String] = NetdiskProvider.defaultOrder.map(\.rawValue),
        prioritizeLoggedInDrives: Bool = true,
        liveAutoCategorize: Bool = true,
        liveHideUnreachable: Bool = false,
        iosMpvLargeBuffer: Bool = false,
        gridDensity: String = "standard",
        cardSubtitleMode: String = "remarks",
        preferredQuality: String? = nil,
        preferredDecoderTier: IosDecoderTier? = nil,
        doubleTapLeftAction: DoubleTapZoneAction = .seekBackward10,
        doubleTapCenterAction: DoubleTapZoneAction = .togglePlayPause,
        doubleTapRightAction: DoubleTapZoneAction = .seekForward10,
        tmdbApiMirror: String = "",
        tmdbImageMirror: String = "",
        duoPosturePreviewMode: String = "auto",
        playerClearLogoPosition: PlayerClearLogoPosition = .topLeft,
        playerClearLogoVisibilityMode: PlayerClearLogoVisibilityMode = .fadeWithHud,
        playerClearLogoScale: Double = 1.0,
        playerClearLogoOffsetX: Double = 0.0,
        playerClearLogoOffsetY: Double = 0.0
    ) {
        self.skipIntroSec = min(max(skipIntroSec, 0), 600)
        self.skipOutroSec = min(max(skipOutroSec, 0), 600)
        self.playSpeed = min(max(playSpeed, 0.5), 3.0)
        self.autoNext = autoNext
        self.episodesDescending = episodesDescending
        self.repeatMode = ["off", "one", "all"].contains(repeatMode) ? repeatMode : "off"
        self.selectedSiteKey = selectedSiteKey
        self.preferredSiteKey = preferredSiteKey
        self.preferredLine = preferredLine
        let cleanPrefQuality = preferredQuality?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanPrefQuality.isEmpty {
            self.preferredQuality = cleanPrefQuality
            let explicitNetdisk = Self.normalizeNetdiskQuality(netdiskQuality)
            self.netdiskQuality = (netdiskQuality != "auto")
                ? explicitNetdisk
                : Self.normalizeNetdiskQuality(cleanPrefQuality)
        } else {
            let normNetdisk = Self.normalizeNetdiskQuality(netdiskQuality)
            self.netdiskQuality = normNetdisk
            self.preferredQuality = normNetdisk
        }
        let cleanKernel = playerKernel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.playerKernel = cleanKernel.isEmpty ? "range_proxy" : cleanKernel
        self.iosEngineMode = iosEngineMode
        self.preferredDecoderTier = preferredDecoderTier
        self.hdrToneMapping = hdrToneMapping
        self.experimentalHdr10NativeEdr = experimentalHdr10NativeEdr
        self.vocalLoudness = vocalLoudness
        self.anime4kLightweight = anime4kLightweight
        self.iosMpvLargeBuffer = iosMpvLargeBuffer
        self.appThemeMode = appThemeMode
        self.ambientGlowEnabled = ambientGlowEnabled
        self.ambientTheme = Self.supportedAmbientThemes.contains(ambientTheme) ? ambientTheme : "aurora"
        self.ambientIntensity = Self.supportedAmbientIntensities.contains(ambientIntensity) ? ambientIntensity : "standard"
        self.ambientPosterSync = ambientPosterSync
        self.hlsAdStripEnabled = hlsAdStripEnabled
        self.diskCacheMaxMb = max(0, min(diskCacheMaxMb, 4096))
        self.defaultAspectMode = defaultAspectMode.isEmpty ? "contain" : defaultAspectMode
        self.playerAlwaysShowClock = playerAlwaysShowClock
        let cleanGrid = gridDensity.trimmingCharacters(in: .whitespacesAndNewlines)
        self.gridDensity = cleanGrid.isEmpty ? "standard" : cleanGrid
        let cleanSub = cardSubtitleMode.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cardSubtitleMode = cleanSub.isEmpty ? "remarks" : cleanSub
        self.showHeroBanner = showHeroBanner
        self.showContinueWatching = showContinueWatching
        self.showCuratedDiscovery = showCuratedDiscovery
        self.showMountedLibraries = showMountedLibraries
        self.homeSectionOrder = homeSectionOrder.isEmpty ? Self.defaultHomeSectionOrder : homeSectionOrder
        self.homeSectionHidden = homeSectionHidden
        self.iosPlayerToolbarItems = Self.normalizeToolbarItems(iosPlayerToolbarItems)
        self.netdiskDriveOrder = netdiskDriveOrder.isEmpty ? NetdiskProvider.defaultOrder.map(\.rawValue) : netdiskDriveOrder
        self.prioritizeLoggedInDrives = prioritizeLoggedInDrives
        self.liveAutoCategorize = liveAutoCategorize
        self.liveHideUnreachable = liveHideUnreachable
        self.doubleTapLeftAction = doubleTapLeftAction
        self.doubleTapCenterAction = doubleTapCenterAction
        self.doubleTapRightAction = doubleTapRightAction
        self.tmdbApiMirror = tmdbApiMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tmdbImageMirror = tmdbImageMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        self.duoPosturePreviewMode = Self.normalizeDuoPosturePreviewMode(duoPosturePreviewMode)
        self.playerClearLogoPosition = playerClearLogoPosition
        self.playerClearLogoVisibilityMode = playerClearLogoVisibilityMode
        self.playerClearLogoScale = Self.clampPlayerClearLogoScale(playerClearLogoScale)
        self.playerClearLogoOffsetX = Self.clampPlayerClearLogoOffset(playerClearLogoOffsetX)
        self.playerClearLogoOffsetY = Self.clampPlayerClearLogoOffset(playerClearLogoOffsetY)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedNetdisk = try c.decodeIfPresent(String.self, forKey: .netdiskQuality) ?? "auto"
        let decodedPreferred = try c.decodeIfPresent(String.self, forKey: .preferredQuality)
        let decodedTierRaw = (try? c.decodeIfPresent(String.self, forKey: .preferredDecoderTier)) ?? nil
        let decodedTier = IosDecoderTier.fromId(decodedTierRaw)
        let decodedLeft = (try? c.decodeIfPresent(DoubleTapZoneAction.self, forKey: .doubleTapLeftAction)) ?? .seekBackward10
        let decodedCenter = (try? c.decodeIfPresent(DoubleTapZoneAction.self, forKey: .doubleTapCenterAction)) ?? .togglePlayPause
        let decodedRight = (try? c.decodeIfPresent(DoubleTapZoneAction.self, forKey: .doubleTapRightAction)) ?? .seekForward10
        let decodedTmdbApiMirror = try c.decodeIfPresent(String.self, forKey: .tmdbApiMirror) ?? ""
        let decodedTmdbImageMirror = try c.decodeIfPresent(String.self, forKey: .tmdbImageMirror) ?? ""
        let decodedDuoPosturePreviewMode = try c.decodeIfPresent(String.self, forKey: .duoPosturePreviewMode) ?? "auto"
        let decodedClearLogoPosRaw = try? c.decodeIfPresent(String.self, forKey: .playerClearLogoPosition)
        let decodedClearLogoPos = PlayerClearLogoPosition.fromId(decodedClearLogoPosRaw)
        let decodedClearLogoVisRaw = try? c.decodeIfPresent(String.self, forKey: .playerClearLogoVisibilityMode)
        let decodedClearLogoVis = PlayerClearLogoVisibilityMode.fromId(decodedClearLogoVisRaw)
        let decodedClearLogoScale = (try? c.decodeIfPresent(Double.self, forKey: .playerClearLogoScale)) ?? 1.0
        let decodedClearLogoOffsetX = (try? c.decodeIfPresent(Double.self, forKey: .playerClearLogoOffsetX)) ?? 0.0
        let decodedClearLogoOffsetY = (try? c.decodeIfPresent(Double.self, forKey: .playerClearLogoOffsetY)) ?? 0.0
        self.init(
            skipIntroSec: try c.decodeIfPresent(Int.self, forKey: .skipIntroSec) ?? 0,
            skipOutroSec: try c.decodeIfPresent(Int.self, forKey: .skipOutroSec) ?? 0,
            playSpeed: try c.decodeIfPresent(Double.self, forKey: .playSpeed) ?? 1.0,
            autoNext: try c.decodeIfPresent(Bool.self, forKey: .autoNext) ?? true,
            episodesDescending: try c.decodeIfPresent(Bool.self, forKey: .episodesDescending) ?? false,
            repeatMode: try c.decodeIfPresent(String.self, forKey: .repeatMode) ?? "off",
            selectedSiteKey: try c.decodeIfPresent(String.self, forKey: .selectedSiteKey) ?? "",
            preferredSiteKey: try c.decodeIfPresent(String.self, forKey: .preferredSiteKey) ?? "",
            preferredLine: try c.decodeIfPresent(String.self, forKey: .preferredLine) ?? "",
            netdiskQuality: decodedNetdisk,
            playerKernel: try c.decodeIfPresent(String.self, forKey: .playerKernel) ?? "range_proxy",
            iosEngineMode: (try? c.decode(IosPlaybackEngineMode.self, forKey: .iosEngineMode)) ?? .avplayer,
            hdrToneMapping: (try? c.decode(IosHdrToneMappingMode.self, forKey: .hdrToneMapping)) ?? .auto,
            experimentalHdr10NativeEdr: try c.decodeIfPresent(Bool.self, forKey: .experimentalHdr10NativeEdr) ?? false,
            vocalLoudness: (try? c.decode(VocalLoudnessPreset.self, forKey: .vocalLoudness)) ?? .off,
            anime4kLightweight: try c.decodeIfPresent(Bool.self, forKey: .anime4kLightweight) ?? false,
            appThemeMode: (try? c.decode(AppThemeMode.self, forKey: .appThemeMode)) ?? .dark,
            ambientGlowEnabled: try c.decodeIfPresent(Bool.self, forKey: .ambientGlowEnabled) ?? true,
            ambientTheme: try c.decodeIfPresent(String.self, forKey: .ambientTheme) ?? "aurora",
            ambientIntensity: try c.decodeIfPresent(String.self, forKey: .ambientIntensity) ?? "standard",
            ambientPosterSync: try c.decodeIfPresent(Bool.self, forKey: .ambientPosterSync) ?? true,
            hlsAdStripEnabled: try c.decodeIfPresent(Bool.self, forKey: .hlsAdStripEnabled) ?? true,
            diskCacheMaxMb: try c.decodeIfPresent(Int.self, forKey: .diskCacheMaxMb) ?? 512,
            defaultAspectMode: try c.decodeIfPresent(String.self, forKey: .defaultAspectMode) ?? "contain",
            playerAlwaysShowClock: try c.decodeIfPresent(Bool.self, forKey: .playerAlwaysShowClock) ?? true,
            showHeroBanner: try c.decodeIfPresent(Bool.self, forKey: .showHeroBanner) ?? true,
            showContinueWatching: try c.decodeIfPresent(Bool.self, forKey: .showContinueWatching) ?? true,
            showCuratedDiscovery: try c.decodeIfPresent(Bool.self, forKey: .showCuratedDiscovery) ?? true,
            showMountedLibraries: try c.decodeIfPresent(Bool.self, forKey: .showMountedLibraries) ?? true,
            homeSectionOrder: try c.decodeIfPresent([String].self, forKey: .homeSectionOrder) ?? Self.defaultHomeSectionOrder,
            homeSectionHidden: try c.decodeIfPresent([String].self, forKey: .homeSectionHidden) ?? [],
            iosPlayerToolbarItems: try c.decodeIfPresent([String].self, forKey: .iosPlayerToolbarItems) ?? Self.defaultToolbarItems,
            netdiskDriveOrder: try c.decodeIfPresent([String].self, forKey: .netdiskDriveOrder) ?? NetdiskProvider.defaultOrder.map(\.rawValue),
            prioritizeLoggedInDrives: try c.decodeIfPresent(Bool.self, forKey: .prioritizeLoggedInDrives) ?? true,
            liveAutoCategorize: try c.decodeIfPresent(Bool.self, forKey: .liveAutoCategorize) ?? true,
            liveHideUnreachable: try c.decodeIfPresent(Bool.self, forKey: .liveHideUnreachable) ?? false,
            iosMpvLargeBuffer: try c.decodeIfPresent(Bool.self, forKey: .iosMpvLargeBuffer) ?? false,
            gridDensity: try c.decodeIfPresent(String.self, forKey: .gridDensity) ?? "standard",
            cardSubtitleMode: try c.decodeIfPresent(String.self, forKey: .cardSubtitleMode) ?? "remarks",
            preferredQuality: decodedPreferred,
            preferredDecoderTier: decodedTier,
            doubleTapLeftAction: decodedLeft,
            doubleTapCenterAction: decodedCenter,
            doubleTapRightAction: decodedRight,
            tmdbApiMirror: decodedTmdbApiMirror,
            tmdbImageMirror: decodedTmdbImageMirror,
            duoPosturePreviewMode: decodedDuoPosturePreviewMode,
            playerClearLogoPosition: decodedClearLogoPos,
            playerClearLogoVisibilityMode: decodedClearLogoVis,
            playerClearLogoScale: decodedClearLogoScale,
            playerClearLogoOffsetX: decodedClearLogoOffsetX,
            playerClearLogoOffsetY: decodedClearLogoOffsetY
        )
    }
}

// MARK: - Netdisk & External Media Libraries

public enum NetdiskProvider: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case quark = "quark"
    case uc = "uc"
    case ali = "ali"
    case baidu = "baidu"
    case drive115 = "115"
    case xunlei = "xunlei"
    case guangya = "guangya"
    case tianyi = "tianyi"
    case yidong = "yidong"
    case pan123 = "pan123"
    case pikpak = "pikpak"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .uc: return "UC 网盘"
        case .ali: return "阿里云盘"
        case .baidu: return "百度网盘"
        case .drive115: return "115 网盘"
        case .xunlei: return "迅雷云盘"
        case .guangya: return "光鸭云盘"
        case .tianyi: return "天翼云盘"
        case .yidong: return "中国移动云盘"
        case .pan123: return "123 云盘"
        case .pikpak: return "PikPak"
        }
    }

    public var tvName: String {
        switch self {
        case .quark: return "我的夸父"
        case .uc: return "我的优汐"
        case .ali: return "我的阿狸"
        case .baidu: return "我的嘟嘟"
        case .drive115: return "我的 115"
        case .xunlei: return "我的迅雷"
        case .guangya: return "我的光鸭"
        case .tianyi: return "我的天翼"
        case .yidong: return "我的移动"
        case .pan123: return "我的 123"
        case .pikpak: return "我的 PikPak"
        }
    }

    public var keychainKey: String {
        switch self {
        case .quark: return "netdisk_quark_cookie"
        case .uc: return "netdisk_uc_cookie"
        case .ali: return "netdisk_ali_token"
        case .baidu: return "netdisk_baidu_cookie"
        case .drive115: return "netdisk_115_cookie"
        case .xunlei: return "netdisk_xunlei_cookie"
        case .guangya: return "netdisk_guangya_cookie"
        case .tianyi: return "netdisk_tianyi_cookie"
        case .yidong: return "netdisk_yidong_cookie"
        case .pan123: return "netdisk_pan123_cookie"
        case .pikpak: return "netdisk_pikpak_token"
        }
    }

    public var rootFolderId: String {
        switch self {
        case .quark, .uc, .drive115, .guangya, .pan123: return "0"
        case .baidu: return "/"
        case .ali, .xunlei, .pikpak: return "root"
        case .tianyi: return "-11"
        case .yidong: return "00019700101000000001"
        }
    }

    public var trustedDomains: [String] {
        switch self {
        case .quark: return ["quark.cn", "quark.com"]
        case .uc: return ["uc.cn", "ucweb.com"]
        case .ali: return ["alipan.com", "aliyundrive.com", "aliyundrive.net", "aliyunpds.com", "alicloudccp.com"]
        case .baidu: return ["baidu.com", "baidupcs.com"]
        case .drive115: return ["115.com", "115cdn.com", "115cdn.net", "anxia.com"]
        case .xunlei: return ["xunlei.com", "sandai.net", "xunleicdn.com"]
        case .guangya: return ["guangyapan.com"]
        case .tianyi: return ["189.cn", "cloud.189.cn"]
        case .yidong: return ["139.com", "caiyun.139.com", "mcloud.139.com"]
        case .pan123: return ["123pan.com", "123pan.cn", "123684.com", "123865.com", "123912.com", "123592.com", "cjjd19.com"]
        case .pikpak: return ["mypikpak.com", "mypikpak.net", "pikpakdrive.com"]
        }
    }

    public static let defaultOrder: [NetdiskProvider] = [
        .quark, .uc, .ali, .baidu, .drive115,
        .xunlei, .guangya, .tianyi, .yidong, .pan123, .pikpak,
    ]

    public static func fromKey(_ raw: String) -> NetdiskProvider? {
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "quark", "kuake", "kuafu", "qk":
            return .quark
        case "uc", "ucpan", "ucdrive", "youxi":
            return .uc
        case "ali", "alipan", "aliyundrive", "aliyun":
            return .ali
        case "baidu", "bd", "baidupan", "dudu":
            return .baidu
        case "115", "drive115", "pan115", "115pan":
            return .drive115
        case "xunlei", "xl", "thunder", "xunleipan":
            return .xunlei
        case "guangya", "gy", "guangyapan":
            return .guangya
        case "tianyi", "ty", "189", "cloud189", "pan189", "tianyi189":
            return .tianyi
        case "yidong", "yd", "139", "caiyun", "yun139", "mcloud", "cmcc":
            return .yidong
        case "pan123", "123", "123pan", "drive123", "123yunpan":
            return .pan123
        case "pikpak", "mypikpak", "pp":
            return .pikpak
        default:
            return nil
        }
    }
}

public struct PersonalCloudAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var provider: NetdiskProvider
    public var label: String
    public var rootFolderId: String
    public var rootFolderName: String
    public var driveId: String
    public var accountId: String
    public var cookieAccountId: String
    public var legacyAccountId: String
    public var verifiedCookieAccountIds: [String]
    public var updatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case id, provider, label, rootFolderId, rootFolderName, driveId, accountId
        case cookieAccountId, legacyAccountId, verifiedCookieAccountIds, updatedAt
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case folderId, folderName
    }

    public init(
        id: String,
        provider: NetdiskProvider,
        label: String,
        rootFolderId: String? = nil,
        rootFolderName: String = "",
        driveId: String = "",
        accountId: String = "",
        updatedAt: Int64 = 0,
        cookieAccountId: String = "",
        legacyAccountId: String = "",
        verifiedCookieAccountIds: [String] = []
    ) {
        self.id = id
        self.provider = provider
        self.label = label
        let cleanFolder = rootFolderId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.rootFolderId = cleanFolder.isEmpty ? provider.rootFolderId : cleanFolder
        self.rootFolderName = rootFolderName
        self.driveId = driveId
        self.accountId = accountId
        self.cookieAccountId = cookieAccountId
        self.legacyAccountId = legacyAccountId
        self.verifiedCookieAccountIds = verifiedCookieAccountIds
        self.updatedAt = max(0, updatedAt)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let rawProviderStr = (try? c.decode(String.self, forKey: .provider)) ?? "quark"
        let resolvedProvider = NetdiskProvider.fromKey(rawProviderStr) ?? .quark
        let folderId = (try? c.decode(String.self, forKey: .rootFolderId))
            ?? (try? lc.decode(String.self, forKey: .folderId))
            ?? resolvedProvider.rootFolderId
        let folderName = (try? c.decode(String.self, forKey: .rootFolderName))
            ?? (try? lc.decode(String.self, forKey: .folderName))
            ?? ""
        let decodedLabel = (try? c.decode(String.self, forKey: .label)) ?? ""
        self.init(
            id: (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString,
            provider: resolvedProvider,
            label: decodedLabel.isEmpty ? (folderName.isEmpty ? resolvedProvider.displayName : "\(resolvedProvider.displayName) · \(folderName)") : decodedLabel,
            rootFolderId: folderId,
            rootFolderName: folderName,
            driveId: (try? c.decode(String.self, forKey: .driveId)) ?? "",
            accountId: (try? c.decode(String.self, forKey: .accountId)) ?? "",
            updatedAt: (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0,
            cookieAccountId: (try? c.decode(String.self, forKey: .cookieAccountId)) ?? "",
            legacyAccountId: (try? c.decode(String.self, forKey: .legacyAccountId)) ?? "",
            verifiedCookieAccountIds: (try? c.decode([String].self, forKey: .verifiedCookieAccountIds)) ?? []
        )
    }

    public static func fromDictionary(_ dict: [String: Any], key fallbackKey: String = "") -> PersonalCloudAccount? {
        func str(_ v: Any?) -> String {
            guard let v = v, !(v is NSNull) else { return "" }
            if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let n = v as? NSNumber { return n.stringValue }
            return ""
        }
        let rawProvider = str(dict["provider"])
        guard let provider = NetdiskProvider.fromKey(rawProvider) else { return nil }
        let idCandidates = [str(dict["id"]), str(dict["key"]), fallbackKey.trimmingCharacters(in: .whitespacesAndNewlines)]
        let resolvedId = idCandidates.first(where: { !$0.isEmpty }) ?? ""
        guard !resolvedId.isEmpty else { return nil }
        let folderId = [str(dict["folderId"]), str(dict["rootFolderId"])].first(where: { !$0.isEmpty })
        let folderName = [str(dict["folderName"]), str(dict["rootFolderName"])].first(where: { !$0.isEmpty }) ?? ""
        let rawLabel = [str(dict["label"]), str(dict["name"])].first(where: { !$0.isEmpty }) ?? ""
        let resolvedLabel = !rawLabel.isEmpty
            ? rawLabel
            : (folderName.isEmpty ? provider.displayName : "\(provider.displayName) · \(folderName)")
        let verifiedList: [String] = (dict["verifiedCookieAccountIds"] as? [Any])?.compactMap { item in
            let s = str(item)
            return s.isEmpty ? nil : s
        } ?? []
        let updatedAt: Int64 = (dict["updatedAt"] as? NSNumber)?.int64Value ?? 0
        return PersonalCloudAccount(
            id: resolvedId,
            provider: provider,
            label: resolvedLabel,
            rootFolderId: folderId,
            rootFolderName: folderName,
            driveId: str(dict["driveId"]),
            accountId: str(dict["accountId"]),
            updatedAt: updatedAt,
            cookieAccountId: str(dict["cookieAccountId"]),
            legacyAccountId: str(dict["legacyAccountId"]),
            verifiedCookieAccountIds: verifiedList
        )
    }
}

public struct PersonalCloudFile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var provider: NetdiskProvider
    public var name: String
    public var isDir: Bool
    public var size: Int64
    public var thumbnail: String
    public var driveId: String
    public var path: String
    public var pickCode: String
    public var rawRef: String

    public init(
        id: String,
        provider: NetdiskProvider,
        name: String,
        isDir: Bool,
        size: Int64 = 0,
        thumbnail: String = "",
        driveId: String = "",
        path: String = "",
        pickCode: String = "",
        rawRef: String = ""
    ) {
        self.id = id
        self.provider = provider
        self.name = name
        self.isDir = isDir
        self.size = size
        self.thumbnail = thumbnail
        self.driveId = driveId
        self.path = path
        self.pickCode = pickCode
        self.rawRef = rawRef
    }
}

public struct EmbyAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var baseUrl: String
    public var rawRoot: String
    public var username: String
    public var userId: String
    public var accessToken: String
    public var deviceId: String
    public var allowCloudSync: Bool
    public var allowInvalidCert: Bool
    public var updatedAt: Int64
    public var isPrivate: Bool

    private enum CodingKeys: String, CodingKey {
        case key, label, baseUrl, rawRoot, username, userId, accessToken, deviceId
        case allowCloudSync, allowInvalidCert, updatedAt, isPrivate
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case name, base, serverUrl, url, user, token, device
        case legacyPrivate = "private"
    }

    public init(
        key: String,
        label: String,
        baseUrl: String,
        username: String = "",
        userId: String = "",
        accessToken: String = "",
        deviceId: String = "",
        allowCloudSync: Bool = true,
        allowInvalidCert: Bool = false,
        updatedAt: Int64 = 0,
        rawRoot: String = "",
        isPrivate: Bool = false
    ) {
        self.key = key
        self.label = label
        self.baseUrl = baseUrl
        self.rawRoot = rawRoot
        self.username = username
        self.userId = userId
        self.accessToken = accessToken
        self.deviceId = deviceId
        self.isPrivate = isPrivate
        self.allowCloudSync = isPrivate ? false : allowCloudSync
        self.allowInvalidCert = allowInvalidCert
        self.updatedAt = max(0, updatedAt)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let decodedKey = (try? c.decode(String.self, forKey: .key)) ?? ""
        let decodedRawRoot = (try? c.decode(String.self, forKey: .rawRoot)) ?? ""
        let decodedBase = [
            try? c.decode(String.self, forKey: .baseUrl),
            try? lc.decode(String.self, forKey: .base),
            try? lc.decode(String.self, forKey: .serverUrl),
            try? lc.decode(String.self, forKey: .url),
            decodedRawRoot.isEmpty ? nil : decodedRawRoot,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty }) ?? ""
        let decodedLabel = [
            try? c.decode(String.self, forKey: .label),
            try? lc.decode(String.self, forKey: .name),
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty }) ?? decodedKey
        let decodedUserId = [
            try? c.decode(String.self, forKey: .userId),
            try? lc.decode(String.self, forKey: .user),
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty }) ?? ""
        let decodedToken = [
            try? c.decode(String.self, forKey: .accessToken),
            try? lc.decode(String.self, forKey: .token),
        ].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? ""
        let decodedDevice = [
            try? c.decode(String.self, forKey: .deviceId),
            try? lc.decode(String.self, forKey: .device),
        ].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? ""
        let decodedPrivate = (try c.decodeIfPresent(Bool.self, forKey: .isPrivate))
            ?? (try? lc.decodeIfPresent(Bool.self, forKey: .legacyPrivate))
            ?? false
        self.init(
            key: decodedKey,
            label: decodedLabel,
            baseUrl: decodedBase,
            username: (try? c.decode(String.self, forKey: .username)) ?? "",
            userId: decodedUserId,
            accessToken: decodedToken,
            deviceId: decodedDevice,
            allowCloudSync: decodedPrivate ? false : ((try? c.decode(Bool.self, forKey: .allowCloudSync)) ?? true),
            allowInvalidCert: (try? c.decode(Bool.self, forKey: .allowInvalidCert)) ?? false,
            updatedAt: (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0,
            rawRoot: decodedRawRoot,
            isPrivate: decodedPrivate
        )
    }

    public func toCloudSyncDictionary() -> [String: Any] {
        [
            "key": key,
            "label": label,
            "baseUrl": baseUrl,
            "username": username,
            "userId": userId,
            "deviceId": deviceId,
            "allowCloudSync": isPrivate ? false : allowCloudSync,
            "allowInvalidCert": allowInvalidCert,
            "updatedAt": updatedAt,
        ]
    }

    public static func fromDictionary(_ dict: [String: Any]) -> EmbyAccount? {
        func cleanStr(_ any: Any?) -> String {
            guard let any = any, !(any is NSNull) else { return "" }
            if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let n = any as? NSNumber { return n.stringValue }
            return ""
        }
        func cleanBool(_ any: Any?, fallback: Bool) -> Bool {
            guard let any = any, !(any is NSNull) else { return fallback }
            if let b = any as? Bool { return b }
            if let n = any as? NSNumber { return n.intValue != 0 }
            if let s = any as? String {
                let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["1", "true", "yes"].contains(lower) { return true }
                if ["0", "false", "no"].contains(lower) { return false }
            }
            return fallback
        }
        func cleanInt64(_ any: Any?, fallback: Int64) -> Int64 {
            guard let any = any, !(any is NSNull) else { return fallback }
            if let n = any as? NSNumber { return n.int64Value }
            if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return v
            }
            return fallback
        }

        let key = cleanStr(dict["key"])
        let rawRoot = cleanStr(dict["rawRoot"])
        let base = [
            dict["baseUrl"],
            dict["serverUrl"],
            dict["url"],
            dict["base"],
            dict["rawRoot"],
        ].lazy.map(cleanStr).first(where: { !$0.isEmpty }) ?? ""
        guard !key.isEmpty, !base.isEmpty else { return nil }
        let label = [dict["label"], dict["name"]].lazy.map(cleanStr).first(where: { !$0.isEmpty }) ?? key
        let userId = [dict["userId"], dict["user"]].lazy.map(cleanStr).first(where: { !$0.isEmpty }) ?? ""
        let username = cleanStr(dict["username"])
        let accessToken = [dict["accessToken"], dict["token"]].lazy.map(cleanStr).first(where: { !$0.isEmpty }) ?? ""
        let deviceId = [dict["deviceId"], dict["device"]].lazy.map(cleanStr).first(where: { !$0.isEmpty }) ?? ""
        let isPriv = cleanBool(dict["isPrivate"], fallback: false) || cleanBool(dict["private"], fallback: false)
        return EmbyAccount(
            key: key,
            label: label,
            baseUrl: base,
            username: username,
            userId: userId,
            accessToken: accessToken,
            deviceId: deviceId,
            allowCloudSync: isPriv ? false : cleanBool(dict["allowCloudSync"], fallback: true),
            allowInvalidCert: cleanBool(dict["allowInvalidCert"], fallback: false),
            updatedAt: cleanInt64(dict["updatedAt"], fallback: 0),
            rawRoot: rawRoot,
            isPrivate: isPriv
        )
    }
}

public enum MediaLibraryKind: String, Codable, CaseIterable, Hashable, Sendable {
    case emby
    case jellyfin
    case plex
    case webdav
    case alist
    case smb2
    case local
    case personalCloud = "cloudlib"

    /// Convenience alias for `.smb2` so callers referencing `.smb` compile cleanly.
    public static let smb: MediaLibraryKind = .smb2

    public var displayName: String {
        switch self {
        case .emby: return "Emby"
        case .jellyfin: return "Jellyfin"
        case .plex: return "Plex"
        case .webdav: return "WebDAV 媒体库"
        case .alist: return "AList / OpenList"
        case .smb2: return "SMB2 / NAS 共享"
        case .local: return "本机媒体文件夹"
        case .personalCloud: return "个人网盘库"
        }
    }
}

public struct MediaLibraryAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue):\(key)" }
    public var kind: MediaLibraryKind
    public var key: String
    public var label: String
    public var baseUrl: String
    public var host: String
    public var port: Int?
    public var path: String
    public var shareName: String
    public var username: String
    public var domain: String
    public var userId: String
    public var deviceId: String
    public var allowInvalidCert: Bool
    public var allowCloudSync: Bool
    public var extra: [String: String]
    public var updatedAt: Int64
    public var isPrivate: Bool

    private enum CodingKeys: String, CodingKey {
        case kind, key, label, baseUrl, host, port, path, shareName
        case username, domain, userId, deviceId, allowInvalidCert, allowCloudSync, extra, updatedAt, isPrivate
    }

    public init(
        kind: MediaLibraryKind,
        key: String,
        label: String,
        baseUrl: String = "",
        host: String = "",
        port: Int? = nil,
        path: String = "",
        shareName: String = "",
        username: String = "",
        domain: String = "",
        userId: String = "",
        deviceId: String = "",
        allowInvalidCert: Bool = false,
        allowCloudSync: Bool = false,
        extra: [String: String] = [:],
        updatedAt: Int64 = 0,
        isPrivate: Bool = false
    ) {
        self.kind = kind
        self.key = key
        self.label = label
        self.baseUrl = baseUrl
        self.host = host
        self.port = port
        self.path = path
        self.shareName = shareName
        self.username = username
        self.domain = domain
        self.userId = userId
        self.deviceId = deviceId
        self.allowInvalidCert = allowInvalidCert
        self.isPrivate = isPrivate
        self.allowCloudSync = isPrivate ? false : allowCloudSync
        self.extra = extra
        self.updatedAt = max(0, updatedAt)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedKind: MediaLibraryKind = {
            if let k = try? c.decode(MediaLibraryKind.self, forKey: .kind) {
                return k
            }
            if let raw = (try? c.decode(String.self, forKey: .kind))?.lowercased() {
                if raw == "smb" || raw == "smbnas" { return .smb2 }
                if let k = MediaLibraryKind(rawValue: raw) { return k }
            }
            return .local
        }()
        let decodedKey = (try? c.decode(String.self, forKey: .key)) ?? ""
        let decodedLabel = (try? c.decode(String.self, forKey: .label)) ?? decodedKey
        let decodedPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        self.init(
            kind: resolvedKind,
            key: decodedKey,
            label: decodedLabel,
            baseUrl: (try? c.decode(String.self, forKey: .baseUrl)) ?? "",
            host: (try? c.decode(String.self, forKey: .host)) ?? "",
            port: try? c.decode(Int.self, forKey: .port),
            path: (try? c.decode(String.self, forKey: .path)) ?? "",
            shareName: (try? c.decode(String.self, forKey: .shareName)) ?? "",
            username: (try? c.decode(String.self, forKey: .username)) ?? "",
            domain: (try? c.decode(String.self, forKey: .domain)) ?? "",
            userId: (try? c.decode(String.self, forKey: .userId)) ?? "",
            deviceId: (try? c.decode(String.self, forKey: .deviceId)) ?? "",
            allowInvalidCert: (try? c.decode(Bool.self, forKey: .allowInvalidCert)) ?? false,
            allowCloudSync: decodedPrivate ? false : ((try? c.decode(Bool.self, forKey: .allowCloudSync)) ?? false),
            extra: (try? c.decode([String: String].self, forKey: .extra)) ?? [:],
            updatedAt: (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0,
            isPrivate: decodedPrivate
        )
    }

    public var secretKeychainKey: String {
        "medialib_secret_\(kind.rawValue)_\(key)"
    }
}

// MARK: - Offline Downloads

public enum DownloadTaskStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case queued
    case downloading
    case paused
    case completed
    case failed
}

public struct DownloadTask: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var siteKey: String
    public var siteName: String
    public var siteApi: String
    public var siteType: Int
    public var videoId: String
    public var title: String
    public var poster: String
    public var lineName: String
    public var episodeName: String
    public var episodeIndex: Int
    public var sourceUrl: String
    public var headers: [String: String]
    public var sourceSite: CmsSite?
    public var sourceParses: [CmsParse]
    public var createdAt: Int64
    public var status: DownloadTaskStatus
    public var progress: Double
    public var receivedBytes: Int64
    public var totalBytes: Int64
    public var filePath: String
    public var error: String
    public var isPrivate: Bool
    public var subscriptionId: String
    public var sourceKey: String
    public var sourceApi: String

    private enum CodingKeys: String, CodingKey {
        case id, siteKey, siteName, siteApi, siteType, videoId, title, poster
        case lineName, episodeName, episodeIndex, sourceUrl, headers, sourceSite
        case sourceParses, createdAt, status, progress, receivedBytes, totalBytes
        case filePath, error, isPrivate, subscriptionId, sourceKey, sourceApi
    }

    public init(
        id: String,
        siteKey: String,
        siteName: String,
        siteApi: String = "",
        siteType: Int = 1,
        videoId: String,
        title: String,
        poster: String = "",
        lineName: String = "",
        episodeName: String = "",
        episodeIndex: Int = 0,
        sourceUrl: String = "",
        headers: [String: String] = [:],
        sourceSite: CmsSite? = nil,
        sourceParses: [CmsParse] = [],
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        status: DownloadTaskStatus = .queued,
        progress: Double = 0,
        receivedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        filePath: String = "",
        error: String = "",
        isPrivate: Bool = false,
        subscriptionId: String = "",
        sourceKey: String = "",
        sourceApi: String = ""
    ) {
        self.id = id
        self.siteKey = siteKey
        self.siteName = siteName
        self.siteApi = siteApi
        self.siteType = siteType
        self.videoId = videoId
        self.title = title
        self.poster = poster
        self.lineName = lineName
        self.episodeName = episodeName
        self.episodeIndex = episodeIndex
        self.sourceUrl = sourceUrl
        self.headers = headers
        self.sourceSite = sourceSite
        self.sourceParses = sourceParses
        self.createdAt = createdAt
        self.status = status
        self.progress = progress
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
        self.filePath = filePath
        self.error = error
        self.isPrivate = isPrivate || (sourceSite?.isEffectivelyPrivate ?? false)
        self.subscriptionId = subscriptionId.isEmpty ? (sourceSite?.subscriptionId ?? "") : subscriptionId
        self.sourceKey = sourceKey.isEmpty ? (sourceSite?.sourceKey ?? siteKey) : sourceKey
        self.sourceApi = sourceApi.isEmpty ? (sourceSite?.sourceApi ?? siteApi) : sourceApi
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case localPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lc = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let siteKey = (try? c.decode(String.self, forKey: .siteKey)) ?? ""
        let siteApi = (try? c.decode(String.self, forKey: .siteApi)) ?? ""
        let sourceSite = try? c.decode(CmsSite.self, forKey: .sourceSite)
        let decodedPrivate = (try? c.decode(Bool.self, forKey: .isPrivate)) ?? false
        let decodedSubId = (try? c.decode(String.self, forKey: .subscriptionId)) ?? ""
        let decodedSrcKey = (try? c.decode(String.self, forKey: .sourceKey)) ?? ""
        let decodedSrcApi = (try? c.decode(String.self, forKey: .sourceApi)) ?? ""

        self.id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        self.siteKey = siteKey
        self.siteName = (try? c.decode(String.self, forKey: .siteName)) ?? ""
        self.siteApi = siteApi
        self.siteType = (try? c.decode(Int.self, forKey: .siteType)) ?? 1
        self.videoId = (try? c.decode(String.self, forKey: .videoId)) ?? ""
        self.title = (try? c.decode(String.self, forKey: .title)) ?? ""
        self.poster = (try? c.decode(String.self, forKey: .poster)) ?? ""
        self.lineName = (try? c.decode(String.self, forKey: .lineName)) ?? ""
        self.episodeName = (try? c.decode(String.self, forKey: .episodeName)) ?? ""
        self.episodeIndex = (try? c.decode(Int.self, forKey: .episodeIndex)) ?? 0
        self.sourceUrl = (try? c.decode(String.self, forKey: .sourceUrl)) ?? ""
        self.headers = (try? c.decode([String: String].self, forKey: .headers)) ?? [:]
        self.sourceSite = sourceSite
        self.sourceParses = (try? c.decode([CmsParse].self, forKey: .sourceParses)) ?? []
        self.createdAt = (try? c.decode(Int64.self, forKey: .createdAt)) ?? 0
        self.status = (try? c.decode(DownloadTaskStatus.self, forKey: .status)) ?? .paused
        self.progress = (try? c.decode(Double.self, forKey: .progress)) ?? 0
        self.receivedBytes = (try? c.decode(Int64.self, forKey: .receivedBytes)) ?? 0
        self.totalBytes = (try? c.decode(Int64.self, forKey: .totalBytes)) ?? 0
        let decodedFilePath = (try? c.decode(String.self, forKey: .filePath)) ?? ""
        let decodedLocalPath = (try? lc.decode(String.self, forKey: .localPath)) ?? ""
        self.filePath = decodedFilePath.isEmpty ? decodedLocalPath : decodedFilePath
        self.error = (try? c.decode(String.self, forKey: .error)) ?? ""
        self.isPrivate = decodedPrivate || (sourceSite?.isEffectivelyPrivate ?? false)
        self.subscriptionId = decodedSubId.isEmpty ? (sourceSite?.subscriptionId ?? "") : decodedSubId
        self.sourceKey = decodedSrcKey.isEmpty ? (sourceSite?.sourceKey ?? siteKey) : decodedSrcKey
        self.sourceApi = decodedSrcApi.isEmpty ? (sourceSite?.sourceApi ?? siteApi) : decodedSrcApi
    }

    public var isActive: Bool {
        status == .queued || status == .downloading
    }
}

// MARK: - Danmaku

public enum DanmuMode: Int, Codable, CaseIterable, Hashable, Sendable {
    case scroll = 1
    case bottom = 4
    case top = 5
}

public struct DanmuComment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var timeMs: Int
    public var mode: DanmuMode
    public var colorRgb: UInt32
    public var text: String

    public init(
        id: String = UUID().uuidString,
        timeMs: Int,
        mode: DanmuMode = .scroll,
        colorRgb: UInt32 = 0xFFFFFF,
        text: String
    ) {
        self.id = id
        self.timeMs = max(0, timeMs)
        self.mode = mode
        self.colorRgb = colorRgb & 0x00FF_FFFF
        self.text = text
    }
}

public struct DanmuSettings: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var serverUrls: String
    public var appId: String
    public var appSecret: String
    public var opacity: Double
    public var displayArea: Double
    public var fontSize: Double
    public var speedMultiplier: Double
    public var timeOffsetMs: Int
    public var showScroll: Bool
    public var showTop: Bool
    public var showBottom: Bool
    public var maxRows: Int
    public var blockRules: [String]
    public var authorizedCredentialOrigins: [String]
    public var pendingAuthOrigins: [String]
    public var dismissedAuthOrigins: [String]

    private enum CodingKeys: String, CodingKey {
        case enabled, serverUrls, appId, appSecret, opacity, displayArea, fontSize
        case speedMultiplier, timeOffsetMs, showScroll, showTop, showBottom, maxRows
        case blockRules, authorizedCredentialOrigins, pendingAuthOrigins, dismissedAuthOrigins
    }

    public init(
        enabled: Bool = false,
        serverUrls: String = "",
        appId: String = "",
        appSecret: String = "",
        opacity: Double = 0.85,
        displayArea: Double = 0.50,
        fontSize: Double = 20.0,
        speedMultiplier: Double = 1.0,
        timeOffsetMs: Int = 0,
        showScroll: Bool = true,
        showTop: Bool = true,
        showBottom: Bool = true,
        maxRows: Int = 14,
        blockRules: [String] = [],
        authorizedCredentialOrigins: [String] = [],
        pendingAuthOrigins: [String] = [],
        dismissedAuthOrigins: [String] = []
    ) {
        self.enabled = enabled
        self.serverUrls = serverUrls.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.opacity = min(max(opacity, 0.20), 1.00)
        self.displayArea = min(max(displayArea, 0.25), 1.00)
        self.fontSize = min(max(fontSize, 14.0), 32.0)
        self.speedMultiplier = min(max(speedMultiplier, 0.75), 1.50)
        self.timeOffsetMs = min(max(timeOffsetMs, -30_000), 30_000)
        self.showScroll = showScroll
        self.showTop = showTop
        self.showBottom = showBottom
        self.maxRows = min(max(maxRows, 2), 14)
        self.blockRules = blockRules
        self.authorizedCredentialOrigins = authorizedCredentialOrigins
        self.pendingAuthOrigins = pendingAuthOrigins
        self.dismissedAuthOrigins = dismissedAuthOrigins
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            serverUrls: try c.decodeIfPresent(String.self, forKey: .serverUrls) ?? "",
            appId: try c.decodeIfPresent(String.self, forKey: .appId) ?? "",
            appSecret: try c.decodeIfPresent(String.self, forKey: .appSecret) ?? "",
            opacity: try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.85,
            displayArea: try c.decodeIfPresent(Double.self, forKey: .displayArea) ?? 0.50,
            fontSize: try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 20.0,
            speedMultiplier: try c.decodeIfPresent(Double.self, forKey: .speedMultiplier) ?? 1.0,
            timeOffsetMs: try c.decodeIfPresent(Int.self, forKey: .timeOffsetMs) ?? 0,
            showScroll: try c.decodeIfPresent(Bool.self, forKey: .showScroll) ?? true,
            showTop: try c.decodeIfPresent(Bool.self, forKey: .showTop) ?? true,
            showBottom: try c.decodeIfPresent(Bool.self, forKey: .showBottom) ?? true,
            maxRows: try c.decodeIfPresent(Int.self, forKey: .maxRows) ?? 14,
            blockRules: (try? c.decode([String].self, forKey: .blockRules)) ?? [],
            authorizedCredentialOrigins: (try? c.decode([String].self, forKey: .authorizedCredentialOrigins)) ?? [],
            pendingAuthOrigins: (try? c.decode([String].self, forKey: .pendingAuthOrigins)) ?? [],
            dismissedAuthOrigins: (try? c.decode([String].self, forKey: .dismissedAuthOrigins)) ?? []
        )
    }
}

public struct DanmuSourceEntry: Codable, Hashable, Sendable {
    public var url: String
    public var requiresAuth: Bool

    private enum CodingKeys: String, CodingKey {
        case url, requiresAuth
    }

    public init(url: String, requiresAuth: Bool = false) {
        self.url = url
        self.requiresAuth = requiresAuth
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawUrl = try? single.decode(String.self)
        {
            self.url = rawUrl
            self.requiresAuth = false
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.requiresAuth = try c.decodeIfPresent(Bool.self, forKey: .requiresAuth) ?? false
    }
}

public struct DanmuSourceSyncDocument: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var updatedAt: Int64
    public var revision: Int
    public var clearedAt: Int64
    public var initialized: Bool
    public var sources: [DanmuSourceEntry]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, revision, clearedAt, initialized, sources
    }

    public init(
        schemaVersion: Int = DanmuSourceSyncDocument.currentSchemaVersion,
        updatedAt: Int64 = 0,
        revision: Int = 0,
        clearedAt: Int64 = 0,
        initialized: Bool = false,
        sources: [DanmuSourceEntry] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = max(0, updatedAt)
        self.revision = max(0, revision)
        self.clearedAt = max(0, clearedAt)
        self.initialized = initialized
        self.sources = sources
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.updatedAt = max(0, try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0)
        self.revision = max(0, try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0)
        self.clearedAt = max(0, try c.decodeIfPresent(Int64.self, forKey: .clearedAt) ?? 0)
        self.sources = try c.decodeIfPresent([DanmuSourceEntry].self, forKey: .sources) ?? []
        let initFlag = try c.decodeIfPresent(Bool.self, forKey: .initialized)
        self.initialized = initFlag ?? (self.updatedAt > 0 || self.revision > 0 || !self.sources.isEmpty)
    }

    public var isFreshUninitialized: Bool {
        !initialized && updatedAt <= 0 && revision <= 0 && sources.isEmpty
    }

    public func toPayloadDictionary() -> [String: Any] {
        [
            "schemaVersion": schemaVersion,
            "updatedAt": updatedAt,
            "revision": revision,
            "clearedAt": clearedAt,
            "sources": sources.map { ["url": $0.url, "requiresAuth": $0.requiresAuth] },
        ]
    }
}

// MARK: - AI Assistant

/// Coarse authentication category for an AI provider instance (clean-room model).
public enum AiProviderAuthKind: String, Codable, CaseIterable, Hashable, Sendable {
    case apiKey = "api_key"
    case oauth = "oauth"
    case localNoAuth = "local_no_auth"
}

public enum AiAuthMode: String, Codable, CaseIterable, Hashable, Sendable {
    case apiKey = "api_key"
    case oauth = "oauth"
    case codexOAuth = "codex_oauth"
    case openRouterOAuth = "openrouter_oauth"
    case githubCopilotDeviceFlow = "github_copilot_device"
    case kimiOAuth = "kimi_oauth"
    case claudeOAuth = "claude_oauth"
    case geminiOAuth = "gemini_oauth"
    case localNoAuth = "local_no_auth"

    public static func fromId(_ raw: String?) -> AiAuthMode {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AiAuthMode(rawValue: norm) ?? .apiKey
    }

    public var authKind: AiProviderAuthKind {
        switch self {
        case .apiKey:
            return .apiKey
        case .localNoAuth:
            return .localNoAuth
        case .oauth, .codexOAuth, .openRouterOAuth, .githubCopilotDeviceFlow, .kimiOAuth, .claudeOAuth, .geminiOAuth:
            return .oauth
        }
    }

    public var isOAuthMode: Bool {
        authKind == .oauth
    }

    /// Subscription login modes that require an explicit user Terms-of-Service risk confirmation before login.
    public var requiresTermsRiskConfirmation: Bool {
        switch self {
        case .kimiOAuth, .codexOAuth, .claudeOAuth, .geminiOAuth:
            return true
        case .apiKey, .oauth, .openRouterOAuth, .githubCopilotDeviceFlow, .localNoAuth:
            return false
        }
    }

    public var displayLabelZh: String {
        switch self {
        case .apiKey: return "API Key (BYOK)"
        case .oauth: return "OAuth 订阅登录"
        case .openRouterOAuth: return "OpenRouter PKCE 授权"
        case .githubCopilotDeviceFlow: return "GitHub Copilot 设备码"
        case .kimiOAuth: return "Kimi 订阅登录"
        case .codexOAuth: return "ChatGPT / Codex 订阅登录"
        case .claudeOAuth: return "Claude 订阅登录"
        case .geminiOAuth: return "Gemini 订阅登录"
        case .localNoAuth: return "本地模型（免密钥）"
        }
    }
}

public enum AiApiProtocol: String, Codable, CaseIterable, Hashable, Sendable {
    case openaiCompatible = "openai_compatible"
    case anthropicMessages = "anthropic_messages"
    case geminiGenerateContent = "gemini_generate_content"

    public static func fromId(_ raw: String?) -> AiApiProtocol {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AiApiProtocol(rawValue: norm) ?? .openaiCompatible
    }
}

/// Clean-room multi-instance AI provider configuration with backward-compatible Codable schema.
/// Secrets (API keys and OAuth token bundles) are never stored in JSON; they live strictly in
/// per-instance Keychain entries keyed by `secretKeychainKey` and `oauthTokenKeychainKey`.
public struct AiProviderInstance: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var presetId: String
    public var protocolType: AiApiProtocol
    public var authMode: AiAuthMode
    public var baseUrl: String
    public var model: String
    public var fastModel: String
    public var accountLabel: String
    public var appendV1Suffix: Bool
    public var customUserAgent: String
    public var oauthProviderId: String
    public var oauthClientId: String
    public var oauthTermsAcceptedAtMs: Int64
    public var createdAtMs: Int64
    public var updatedAtMs: Int64

    private enum CodingKeys: String, CodingKey {
        case id, name, presetId
        case protocolType = "protocol"
        case authMode, baseUrl, model, fastModel, accountLabel
        case appendV1Suffix, customUserAgent, oauthProviderId, oauthClientId, oauthTermsAcceptedAtMs
        case createdAtMs, updatedAtMs
    }

    public init(
        id: String,
        name: String,
        presetId: String = "custom",
        protocolType: AiApiProtocol = .openaiCompatible,
        authMode: AiAuthMode = .apiKey,
        baseUrl: String = "",
        model: String = "",
        fastModel: String = "",
        accountLabel: String = "",
        appendV1Suffix: Bool = true,
        customUserAgent: String = "",
        oauthProviderId: String = "",
        oauthClientId: String = "",
        oauthTermsAcceptedAtMs: Int64 = 0,
        createdAtMs: Int64 = 0,
        updatedAtMs: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.presetId = presetId
        self.protocolType = protocolType
        self.authMode = authMode
        self.baseUrl = baseUrl
        self.model = model
        self.fastModel = fastModel
        self.accountLabel = accountLabel
        self.appendV1Suffix = appendV1Suffix
        self.customUserAgent = customUserAgent
        self.oauthProviderId = oauthProviderId
        self.oauthClientId = oauthClientId
        self.oauthTermsAcceptedAtMs = oauthTermsAcceptedAtMs
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "AI 服务"
        self.presetId = try c.decodeIfPresent(String.self, forKey: .presetId) ?? "custom"
        let rawProto = try c.decodeIfPresent(String.self, forKey: .protocolType)
        self.protocolType = AiApiProtocol.fromId(rawProto)
        let rawAuth = try c.decodeIfPresent(String.self, forKey: .authMode)
        self.authMode = AiAuthMode.fromId(rawAuth)
        self.baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        self.fastModel = try c.decodeIfPresent(String.self, forKey: .fastModel) ?? ""
        self.accountLabel = try c.decodeIfPresent(String.self, forKey: .accountLabel) ?? ""
        self.appendV1Suffix = try c.decodeIfPresent(Bool.self, forKey: .appendV1Suffix) ?? true
        self.customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent) ?? ""
        self.oauthProviderId = try c.decodeIfPresent(String.self, forKey: .oauthProviderId) ?? ""
        self.oauthClientId = try c.decodeIfPresent(String.self, forKey: .oauthClientId) ?? ""
        self.oauthTermsAcceptedAtMs = try c.decodeIfPresent(Int64.self, forKey: .oauthTermsAcceptedAtMs) ?? 0
        self.createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        self.updatedAtMs = try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
    }

    public var secretKeychainKey: String {
        "marco_ai_profile_secret_\(id)"
    }

    public var oauthTokenKeychainKey: String {
        "marco_ai_instance_oauth_\(id)"
    }

    /// Resolves the normalized base URL, honoring `appendV1Suffix` for OpenAI-compatible endpoints
    /// without duplicating existing `/v1`, `/v1beta`, `/v2`, `/v3`, `/v4`, or `/chat/completions` paths.
    public func resolvedBaseUrlString(overrideBaseUrl: String? = nil) -> String {
        let raw = (overrideBaseUrl ?? baseUrl).trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmed = raw
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }
        guard protocolType == .openaiCompatible && appendV1Suffix else {
            return trimmed
        }
        let lower = trimmed.lowercased()
        if lower.hasSuffix("/chat/completions")
            || lower.hasSuffix("/v1")
            || lower.hasSuffix("/v1beta")
            || lower.hasSuffix("/v2")
            || lower.hasSuffix("/v3")
            || lower.hasSuffix("/v4")
            || lower.contains("/api/paas/v4")
            || lower.contains("api.githubcopilot.com")
        {
            return trimmed
        }
        return "\(trimmed)/v1"
    }
}

/// Backward-compatible alias so existing storage, migration, and tests compile seamlessly.
public typealias AiProviderProfile = AiProviderInstance

/// Per-instance OAuth / subscription token payload stored exclusively inside Keychain.
public struct AiOAuthTokenBundle: Codable, Equatable, Hashable, Sendable {
    public var providerId: String
    public var accessToken: String
    public var refreshToken: String
    public var expiresAtEpochSec: Int64
    public var tokenType: String
    public var scope: String
    public var accountLabel: String
    public var apiBaseUrlOverride: String
    public var updatedAtEpochSec: Int64

    public init(
        providerId: String,
        accessToken: String,
        refreshToken: String = "",
        expiresAtEpochSec: Int64 = 0,
        tokenType: String = "Bearer",
        scope: String = "",
        accountLabel: String = "",
        apiBaseUrlOverride: String = "",
        updatedAtEpochSec: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.providerId = providerId
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAtEpochSec = expiresAtEpochSec
        self.tokenType = tokenType
        self.scope = scope
        self.accountLabel = accountLabel
        self.apiBaseUrlOverride = apiBaseUrlOverride
        self.updatedAtEpochSec = updatedAtEpochSec
    }

    public var hasAccessToken: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasRefreshToken: Bool {
        !refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func isExpiredOrExpiringSoon(at now: Date = Date(), leewaySeconds: Int64 = 90) -> Bool {
        guard expiresAtEpochSec > 0 else { return false }
        let nowSec = Int64(now.timeIntervalSince1970)
        return nowSec >= (expiresAtEpochSec - leewaySeconds)
    }
}

/// Remote model metadata returned by `GET /models` (OpenAI / OpenRouter / Copilot / Anthropic / Gemini / Ollama).
public struct AiRemoteModelInfo: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let ownedBy: String

    public init(id: String, displayName: String = "", ownedBy: String = "") {
        self.id = id
        self.displayName = displayName.isEmpty ? id : displayName
        self.ownedBy = ownedBy
    }
}

/// Structured result for BYOK / OAuth connectivity testing.
public struct AiConnectivityTestResult: Equatable, Sendable {
    public let instanceName: String
    public let resolvedModel: String
    public let latencyMs: Int
    public let replyPreview: String

    public init(instanceName: String, resolvedModel: String, latencyMs: Int, replyPreview: String) {
        self.instanceName = instanceName
        self.resolvedModel = resolvedModel
        self.latencyMs = latencyMs
        self.replyPreview = replyPreview
    }
}

public enum AiSubtitleRefinementMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off = "off"
    case replaceMatched = "replace_matched"
    case overwriteIncomplete = "overwrite_incomplete"
    case alwaysRefine = "always_refine"

    public static func fromId(_ raw: String?) -> AiSubtitleRefinementMode {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty
        else {
            return .overwriteIncomplete
        }
        return AiSubtitleRefinementMode(rawValue: trimmed) ?? .overwriteIncomplete
    }

    public var title: String {
        switch self {
        case .off: return "关闭"
        case .replaceMatched: return "精译替换匹配字幕"
        case .overwriteIncomplete: return "残缺字幕直接覆盖"
        case .alwaysRefine: return "始终启用 AI 精译"
        }
    }

    public var summaryZh: String {
        switch self {
        case .off: return "仅显示原字幕轨，不调用 AI 精译"
        case .replaceMatched: return "已有匹配字幕时可一键替换为 AI 精译版本"
        case .overwriteIncomplete: return "检测到残缺/未译/乱码字幕时自动用 AI 精译直接覆盖"
        case .alwaysRefine: return "全部匹配及外挂字幕均自动升级为 AI 精译版本"
        }
    }
}

public enum AiSubtitleDisplayStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case chineseOnly = "zh_only"
    case bilingualZhTop = "bilingual_zh_top"
    case bilingualOrigTop = "bilingual_orig_top"

    public static func fromId(_ raw: String?) -> AiSubtitleDisplayStyle {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty
        else {
            return .bilingualZhTop
        }
        return AiSubtitleDisplayStyle(rawValue: trimmed) ?? .bilingualZhTop
    }

    public var title: String {
        switch self {
        case .chineseOnly: return "纯中文精译"
        case .bilingualZhTop: return "中英双语（中文在上）"
        case .bilingualOrigTop: return "双语对照（原文在上）"
        }
    }
}

public struct AiConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var authMode: AiAuthMode
    public var protocolType: AiApiProtocol
    public var baseUrl: String
    public var model: String
    public var fastModel: String
    public var activeProfileId: String
    public var timeoutSeconds: Int
    public var monthlyTokenBudget: Int
    public var nlSearchEnabled: Bool
    public var titleCleanupEnabled: Bool
    public var subtitleTranslateEnabled: Bool
    public var subtitleRefinementMode: AiSubtitleRefinementMode
    public var subtitleDisplayStyle: AiSubtitleDisplayStyle
    public var autoOverwriteIncompleteSubtitles: Bool
    public var spoilerFreeRecapEnabled: Bool
    public var moodCurationEnabled: Bool
    public var smartDiagnosticsEnabled: Bool
    public var danmuMatchEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case enabled, authMode
        case protocolType = "protocol"
        case baseUrl, model, fastModel, activeProfileId, timeoutSeconds, monthlyTokenBudget
        case nlSearchEnabled, titleCleanupEnabled, subtitleTranslateEnabled
        case subtitleRefinementMode, subtitleDisplayStyle, autoOverwriteIncompleteSubtitles
        case spoilerFreeRecapEnabled, moodCurationEnabled, smartDiagnosticsEnabled, danmuMatchEnabled
    }

    public init(
        enabled: Bool = false,
        authMode: AiAuthMode = .apiKey,
        protocolType: AiApiProtocol = .openaiCompatible,
        baseUrl: String = "",
        model: String = "",
        fastModel: String = "",
        activeProfileId: String = "",
        timeoutSeconds: Int = 25,
        monthlyTokenBudget: Int = 500_000,
        nlSearchEnabled: Bool = true,
        titleCleanupEnabled: Bool = true,
        subtitleTranslateEnabled: Bool = true,
        subtitleRefinementMode: AiSubtitleRefinementMode = .overwriteIncomplete,
        subtitleDisplayStyle: AiSubtitleDisplayStyle = .bilingualZhTop,
        autoOverwriteIncompleteSubtitles: Bool = true,
        spoilerFreeRecapEnabled: Bool = true,
        moodCurationEnabled: Bool = true,
        smartDiagnosticsEnabled: Bool = true,
        danmuMatchEnabled: Bool = true
    ) {
        self.enabled = enabled
        self.authMode = authMode
        self.protocolType = protocolType
        self.baseUrl = baseUrl
        self.model = model
        self.fastModel = fastModel
        self.activeProfileId = activeProfileId
        self.timeoutSeconds = min(max(timeoutSeconds, 5), 120)
        self.monthlyTokenBudget = max(0, monthlyTokenBudget)
        self.nlSearchEnabled = nlSearchEnabled
        self.titleCleanupEnabled = titleCleanupEnabled
        self.subtitleTranslateEnabled = subtitleTranslateEnabled
        self.subtitleRefinementMode = subtitleRefinementMode
        self.subtitleDisplayStyle = subtitleDisplayStyle
        self.autoOverwriteIncompleteSubtitles = autoOverwriteIncompleteSubtitles
        self.spoilerFreeRecapEnabled = spoilerFreeRecapEnabled
        self.moodCurationEnabled = moodCurationEnabled
        self.smartDiagnosticsEnabled = smartDiagnosticsEnabled
        self.danmuMatchEnabled = danmuMatchEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            authMode: AiAuthMode.fromId(try c.decodeIfPresent(String.self, forKey: .authMode)),
            protocolType: AiApiProtocol.fromId(try c.decodeIfPresent(String.self, forKey: .protocolType)),
            baseUrl: try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? "",
            model: try c.decodeIfPresent(String.self, forKey: .model) ?? "",
            fastModel: try c.decodeIfPresent(String.self, forKey: .fastModel) ?? "",
            activeProfileId: try c.decodeIfPresent(String.self, forKey: .activeProfileId) ?? "",
            timeoutSeconds: try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 25,
            monthlyTokenBudget: try c.decodeIfPresent(Int.self, forKey: .monthlyTokenBudget) ?? 500_000,
            nlSearchEnabled: try c.decodeIfPresent(Bool.self, forKey: .nlSearchEnabled) ?? true,
            titleCleanupEnabled: try c.decodeIfPresent(Bool.self, forKey: .titleCleanupEnabled) ?? true,
            subtitleTranslateEnabled: try c.decodeIfPresent(Bool.self, forKey: .subtitleTranslateEnabled) ?? true,
            subtitleRefinementMode: AiSubtitleRefinementMode.fromId(try c.decodeIfPresent(String.self, forKey: .subtitleRefinementMode)),
            subtitleDisplayStyle: AiSubtitleDisplayStyle.fromId(try c.decodeIfPresent(String.self, forKey: .subtitleDisplayStyle)),
            autoOverwriteIncompleteSubtitles: try c.decodeIfPresent(Bool.self, forKey: .autoOverwriteIncompleteSubtitles) ?? true,
            spoilerFreeRecapEnabled: try c.decodeIfPresent(Bool.self, forKey: .spoilerFreeRecapEnabled) ?? true,
            moodCurationEnabled: try c.decodeIfPresent(Bool.self, forKey: .moodCurationEnabled) ?? true,
            smartDiagnosticsEnabled: try c.decodeIfPresent(Bool.self, forKey: .smartDiagnosticsEnabled) ?? true,
            danmuMatchEnabled: try c.decodeIfPresent(Bool.self, forKey: .danmuMatchEnabled) ?? true
        )
    }
}

public struct AiSearchSuggestion: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(title)|\(year)" }
    public var title: String
    public var year: String
    public var reason: String
    public var keywords: [String]

    public init(title: String, year: String = "", reason: String = "", keywords: [String] = []) {
        self.title = title
        self.year = year
        self.reason = reason
        self.keywords = keywords
    }
}

public struct AiUsageSummary: Codable, Hashable, Sendable {
    public var monthKey: String
    public var promptTokens: Int
    public var completionTokens: Int
    public var requestCount: Int
    public var updatedAtMs: Int64

    private enum CodingKeys: String, CodingKey {
        case monthKey, promptTokens, completionTokens, requestCount, updatedAtMs
    }

    public init(
        monthKey: String = "",
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        requestCount: Int = 0,
        updatedAtMs: Int64 = 0
    ) {
        self.monthKey = monthKey
        self.promptTokens = max(0, promptTokens)
        self.completionTokens = max(0, completionTokens)
        self.requestCount = max(0, requestCount)
        self.updatedAtMs = max(0, updatedAtMs)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            monthKey: try c.decodeIfPresent(String.self, forKey: .monthKey) ?? "",
            promptTokens: try c.decodeIfPresent(Int.self, forKey: .promptTokens) ?? 0,
            completionTokens: try c.decodeIfPresent(Int.self, forKey: .completionTokens) ?? 0,
            requestCount: try c.decodeIfPresent(Int.self, forKey: .requestCount) ?? 0,
            updatedAtMs: try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
        )
    }

    public var totalTokens: Int {
        promptTokens + completionTokens
    }
}

// MARK: - Discovery, Metadata, Casting, Updates, Backup, Playback, Migration

public struct CuratedModule: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var layout: String
    public var items: [CmsVideo]
    public var updatedAt: Int64

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        layout: String = "poster_row",
        items: [CmsVideo] = [],
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.layout = layout
        self.items = items
        self.updatedAt = updatedAt
    }
}

public struct EpisodeRichMetadata: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(seasonNumber)x\(episodeNumber)|\(title)" }
    public var seasonNumber: Int
    public var episodeNumber: Int
    public var title: String
    public var overview: String
    public var stillUrl: String
    public var airDate: String
    public var runtimeMinutes: Int?
    public var voteAverage: Double?

    public init(
        seasonNumber: Int = 1,
        episodeNumber: Int,
        title: String,
        overview: String = "",
        stillUrl: String = "",
        airDate: String = "",
        runtimeMinutes: Int? = nil,
        voteAverage: Double? = nil
    ) {
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.title = title
        self.overview = overview
        self.stillUrl = stillUrl
        self.airDate = airDate
        self.runtimeMinutes = runtimeMinutes
        self.voteAverage = voteAverage
    }
}

public struct CastDevice: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var host: String
    public var controlUrl: String
    public var serviceType: String
    public var protocolKind: String

    public init(
        id: String,
        name: String,
        host: String,
        controlUrl: String = "",
        serviceType: String = "urn:schemas-upnp-org:service:AVTransport:1",
        protocolKind: String = "dlna"
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.controlUrl = controlUrl
        self.serviceType = serviceType
        self.protocolKind = protocolKind
    }
}

public struct AppUpdateRelease: Codable, Hashable, Sendable {
    public var version: String
    public var buildNumber: Int
    public var releaseNotes: String
    public var downloadUrl: String
    public var sha256: String
    public var mandatory: Bool
    public var publishedAt: String

    public init(
        version: String,
        buildNumber: Int = 0,
        releaseNotes: String = "",
        downloadUrl: String = "",
        sha256: String = "",
        mandatory: Bool = false,
        publishedAt: String = ""
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.releaseNotes = releaseNotes
        self.downloadUrl = downloadUrl
        self.sha256 = sha256
        self.mandatory = mandatory
        self.publishedAt = publishedAt
    }
}

public struct BackupPayload: Codable, Hashable, Sendable {
    public static let backupFormat = "MarcoMovie-1"
    public static let backupSchema = "marco-movie-backup"
    public static let currentVersion = 1

    public var format: String
    public var schema: String
    public var version: Int
    public var exportedAt: Int64
    public var origin: String
    public var rawConfig: String
    public var subscriptions: [SubscriptionEntry]
    public var watchHistory: [WatchHistoryItem]
    public var favorites: [FavoriteItem]
    public var searchHistory: [String]
    public var preferences: PlaybackPreferences

    public init(
        format: String = Self.backupFormat,
        schema: String = Self.backupSchema,
        version: Int = Self.currentVersion,
        exportedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        origin: String = "",
        rawConfig: String = "",
        subscriptions: [SubscriptionEntry] = [],
        watchHistory: [WatchHistoryItem] = [],
        favorites: [FavoriteItem] = [],
        searchHistory: [String] = [],
        preferences: PlaybackPreferences = PlaybackPreferences()
    ) {
        self.format = format
        self.schema = schema
        self.version = version
        self.exportedAt = exportedAt
        self.origin = origin
        self.rawConfig = rawConfig
        self.subscriptions = subscriptions
        self.watchHistory = watchHistory
        self.favorites = favorites
        self.searchHistory = searchHistory
        self.preferences = preferences
    }
}

public struct ResolvedPlayback: Hashable, Sendable {
    public var originalUrl: String
    public var playableUrl: URL
    public var headers: [String: String]
    public var isProxied: Bool
    public var kernelLabel: String
    public var resolutionBadge: String
    public var rangeProxyResourceId: String?
    public var headerProxySessionId: String?
    public var allowInvalidCert: Bool
    public var subtitleUrls: [String]
    public var externalSubtitles: [ExternalSubtitleTrack]
    public var containerHint: String
    public var audioCodecHint: String
    public var embyPlaybackSession: EmbyPlaybackSessionMetadata?

    public init(
        originalUrl: String,
        playableUrl: URL,
        headers: [String: String] = [:],
        isProxied: Bool = false,
        kernelLabel: String = "AVPlayer 硬解",
        resolutionBadge: String = "",
        rangeProxyResourceId: String? = nil,
        headerProxySessionId: String? = nil,
        allowInvalidCert: Bool = false,
        subtitleUrls: [String] = [],
        externalSubtitles: [ExternalSubtitleTrack] = [],
        containerHint: String = "",
        audioCodecHint: String = "",
        embyPlaybackSession: EmbyPlaybackSessionMetadata? = nil
    ) {
        self.originalUrl = originalUrl
        self.playableUrl = playableUrl
        self.headers = headers
        self.isProxied = isProxied
        self.kernelLabel = kernelLabel
        self.resolutionBadge = resolutionBadge
        self.rangeProxyResourceId = rangeProxyResourceId
        self.headerProxySessionId = headerProxySessionId
        self.allowInvalidCert = allowInvalidCert
        self.subtitleUrls = subtitleUrls
        self.externalSubtitles = externalSubtitles
        self.containerHint = containerHint
        self.audioCodecHint = audioCodecHint
        self.embyPlaybackSession = embyPlaybackSession
    }
}

public struct LegacyMigrationReport: Codable, Hashable, Sendable {
    public var performed: Bool
    public var alreadyCompleted: Bool
    public var subscriptionsMigrated: Int
    public var watchHistoryMigrated: Int
    public var favoritesMigrated: Int
    public var privateFavoritesMigrated: Int
    public var standaloneLivesMigrated: Int
    public var downloadsMigrated: Int
    public var credentialsMigrated: Int
    public var mediaAccountsMigrated: Int
    public var aiProfilesMigrated: Int
    public var privacyPinMigrated: Bool
    public var warnings: [String]

    public init(
        performed: Bool = false,
        alreadyCompleted: Bool = false,
        subscriptionsMigrated: Int = 0,
        watchHistoryMigrated: Int = 0,
        favoritesMigrated: Int = 0,
        privateFavoritesMigrated: Int = 0,
        standaloneLivesMigrated: Int = 0,
        downloadsMigrated: Int = 0,
        credentialsMigrated: Int = 0,
        mediaAccountsMigrated: Int = 0,
        aiProfilesMigrated: Int = 0,
        privacyPinMigrated: Bool = false,
        warnings: [String] = []
    ) {
        self.performed = performed
        self.alreadyCompleted = alreadyCompleted
        self.subscriptionsMigrated = subscriptionsMigrated
        self.watchHistoryMigrated = watchHistoryMigrated
        self.favoritesMigrated = favoritesMigrated
        self.privateFavoritesMigrated = privateFavoritesMigrated
        self.standaloneLivesMigrated = standaloneLivesMigrated
        self.downloadsMigrated = downloadsMigrated
        self.credentialsMigrated = credentialsMigrated
        self.mediaAccountsMigrated = mediaAccountsMigrated
        self.aiProfilesMigrated = aiProfilesMigrated
        self.privacyPinMigrated = privacyPinMigrated
        self.warnings = warnings
    }
}

// MARK: - Dual-Profile Privacy Space & Outer Import Models

public enum StorageProfileScope: String, Sendable, Equatable {
    case publicSpace
    case privateSpace
}

public enum PrivacyOuterImportScope: String, Sendable, CaseIterable, Equatable {
    case allSettingsOnly
    case allSettingsAndCloneSources
    case appearanceAndHomeOnly
    case playbackDanmuAndNetdiskOnly
    case resetPrivacyDefaults
}

public struct PrivacyOuterImportResult: Sendable, Equatable {
    public let scope: PrivacyOuterImportScope
    public let copiedNetdiskCount: Int
    public let copiedTmdbKey: Bool
    public let clonedSubscriptionCount: Int
    public let clonedLiveCount: Int
    public let clonedMediaLibraryCount: Int

    public init(
        scope: PrivacyOuterImportScope,
        copiedNetdiskCount: Int = 0,
        copiedTmdbKey: Bool = false,
        clonedSubscriptionCount: Int = 0,
        clonedLiveCount: Int = 0,
        clonedMediaLibraryCount: Int = 0
    ) {
        self.scope = scope
        self.copiedNetdiskCount = copiedNetdiskCount
        self.copiedTmdbKey = copiedTmdbKey
        self.clonedSubscriptionCount = clonedSubscriptionCount
        self.clonedLiveCount = clonedLiveCount
        self.clonedMediaLibraryCount = clonedMediaLibraryCount
    }
}

