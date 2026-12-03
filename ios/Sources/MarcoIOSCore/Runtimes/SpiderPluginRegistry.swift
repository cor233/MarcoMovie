// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Execution kind for a user-installed hot-pluggable cross-platform spider
/// adapter rule (`marco-adapter-pack-v1`).
public enum SpiderAdapterKind: String, Codable, Hashable, CaseIterable, Sendable {
    case js
    case drpy
    case python
    case t4

    public static func parse(_ raw: String) -> SpiderAdapterKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "js", "javascript", "catvod":
            return .js
        case "drpy", "drpy2":
            return .drpy
        case "py", "python":
            return .python
        case "t4", "http_t4", "http":
            return .t4
        default:
            return nil
        }
    }

    public var displayName: String {
        switch self {
        case .js: return "JS 脚本"
        case .drpy: return "DRPY2 规则"
        case .python: return "Python 蜘蛛"
        case .t4: return "T4 接口"
        }
    }
}

/// Resolution tier used for a TVBox / CatVod spider site under Marco Movie's
/// strict **Local-First** priority order:
/// 1. `nativeLocal` — built-in cross-platform Swift/JS/DRPY/Python/T4 adapter.
/// 2. `adapterPack` — user-installed pure-script adapter pack running locally.
/// 3. `gateway` — optional user-owned BYO Spider Gateway (LAN Android / self-hosted Docker).
/// 4. `unsupported` — requires Android native `.so` with no adapter or gateway configured.
public enum SpiderResolutionMode: String, Codable, Hashable, Sendable {
    case nativeLocal
    case adapterPack
    case gateway
    case unsupported
}

/// One mapping rule inside a `SpiderAdapterPack` that maps one or more
/// `csp_*` API identifiers (or site name patterns) to a cross-platform script
/// or T4 endpoint.
public struct SpiderAdapterRule: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var matchApis: [String]
    public var matchNamePattern: String
    public var kind: SpiderAdapterKind
    public var scriptUrl: String
    public var inlineScript: String
    public var extOverride: String?
    public var headers: [String: String]
    public var sha256: String
    public var description: String

    public init(
        id: String,
        matchApis: [String],
        matchNamePattern: String = "",
        kind: SpiderAdapterKind,
        scriptUrl: String = "",
        inlineScript: String = "",
        extOverride: String? = nil,
        headers: [String: String] = [:],
        sha256: String = "",
        description: String = ""
    ) {
        self.id = id
        self.matchApis = matchApis
        self.matchNamePattern = matchNamePattern
        self.kind = kind
        self.scriptUrl = scriptUrl
        self.inlineScript = inlineScript
        self.extOverride = extOverride
        self.headers = headers
        self.sha256 = sha256
        self.description = description
    }

    public var hasTarget: Bool {
        !scriptUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !inlineScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func validateHttpUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil
        else {
            return nil
        }
        return url.absoluteString
    }

    /// Whether this rule matches `site` by `api` / `sourceApi` (exact or
    /// trailing-wildcard prefix like `csp_manjuai*`) or optional name pattern.
    public func matchesSite(_ site: CmsSite) -> Bool {
        guard hasTarget else { return false }
        var candidates = Set<String>()
        let apiLower = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sourceApiLower = site.sourceApi.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !apiLower.isEmpty { candidates.insert(apiLower) }
        if !sourceApiLower.isEmpty { candidates.insert(sourceApiLower) }

        if !matchApis.isEmpty {
            for rawPattern in matchApis {
                let pat = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if pat.isEmpty { continue }
                if pat == "*" { return true }
                if pat.hasSuffix("*") {
                    let prefix = String(pat.dropLast())
                    if !prefix.isEmpty && candidates.contains(where: { $0.hasPrefix(prefix) }) {
                        return true
                    }
                } else if candidates.contains(pat) {
                    return true
                }
            }
        }

        let namePat = matchNamePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if !namePat.isEmpty {
            if let re = try? NSRegularExpression(pattern: namePat, options: [.caseInsensitive]),
               re.firstMatch(in: site.name, range: NSRange(site.name.startIndex..., in: site.name)) != nil
            {
                return true
            }
            if site.name.lowercased().contains(namePat.lowercased()) {
                return true
            }
        }
        return false
    }

    /// Converts an unadapted `csp_*` site into an executable cross-platform
    /// `CmsSite` targeting Marco Movie's local QuickJS, DRPY2, Python, or HTTP T4 runtimes.
    public func materializeSite(_ original: CmsSite) -> CmsSite {
        let effectiveExt: String = {
            if let ov = extOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !ov.isEmpty {
                return ov
            }
            return original.ext
        }()
        var mergedHeaders = original.headers
        for (k, v) in headers {
            mergedHeaders[k] = v
        }
        let safeId = id.replacingOccurrences(
            of: #"[^a-zA-Z0-9._-]"#,
            with: "_",
            options: .regularExpression
        )

        var copy = original
        if copy.originalKey == nil { copy.originalKey = original.sourceKey }
        if copy.originalApi == nil { copy.originalApi = original.sourceApi }
        copy.headers = mergedHeaders

        switch kind {
        case .t4:
            copy.type = 4
            copy.api = scriptUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.ext = effectiveExt
            copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
            return copy
        case .js:
            copy.type = 3
            if !inlineScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copy.api = "csp_LocalScript.js"
                let payload: [String: Any] = [
                    "script": inlineScript,
                    "origin": "pkg://adapter/\(safeId)/index.js",
                    "ext": effectiveExt,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload) {
                    copy.ext = String(decoding: data, as: UTF8.self)
                }
                copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
                return copy
            }
            copy.api = scriptUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.ext = effectiveExt
            copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
            return copy
        case .drpy:
            copy.type = 3
            if !inlineScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copy.api = "csp_LocalRule.js"
                let payload: [String: Any] = [
                    "script": inlineScript,
                    "origin": "pkg://adapter/\(safeId)/rule.js",
                    "ext": effectiveExt,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload) {
                    copy.ext = String(decoding: data, as: UTF8.self)
                }
                copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
                return copy
            }
            copy.api = "csp_drpy"
            copy.ext = scriptUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.rawExtension = copy.ext
            return copy
        case .python:
            copy.type = 3
            if !inlineScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copy.api = "csp_LocalScript.py"
                let payload: [String: Any] = [
                    "script": inlineScript,
                    "origin": "pkg://adapter/\(safeId)/spider.py",
                    "ext": effectiveExt,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload) {
                    copy.ext = String(decoding: data, as: UTF8.self)
                }
                copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
                return copy
            }
            copy.api = scriptUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.ext = effectiveExt
            copy.rawExtension = effectiveExt.isEmpty ? nil : effectiveExt
            return copy
        }
    }

    public func toDictionary() -> [String: Any] {
        var out: [String: Any] = [
            "id": id,
            "matchApis": matchApis,
            "kind": kind.rawValue,
        ]
        if !matchNamePattern.isEmpty { out["matchNamePattern"] = matchNamePattern }
        if !scriptUrl.isEmpty { out["scriptUrl"] = scriptUrl }
        if !inlineScript.isEmpty { out["inlineScript"] = inlineScript }
        if let extOverride = extOverride, !extOverride.isEmpty { out["extOverride"] = extOverride }
        if !headers.isEmpty { out["headers"] = headers }
        if !sha256.isEmpty { out["sha256"] = sha256 }
        if !description.isEmpty { out["description"] = description }
        return out
    }

    public static func fromDictionary(_ dict: [String: Any], index: Int = 0) throws -> SpiderAdapterRule {
        let kindRaw = stringValue(dict["kind"] ?? dict["engine"] ?? "js")
        guard let kind = SpiderAdapterKind.parse(kindRaw) else {
            throw MarcoError.invalidFormat("插件规则 #\(index + 1) 使用了不支持的引擎类型：\(kindRaw)")
        }

        var apis: [String] = []
        let rawApis = dict["matchApis"] ?? dict["apis"] ?? dict["matchApi"]
        if let str = rawApis as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { apis.append(trimmed) }
        } else if let arr = rawApis as? [Any] {
            for item in arr {
                let s = stringValue(item).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { apis.append(s) }
            }
        }

        let namePattern = stringValue(dict["matchNamePattern"] ?? dict["namePattern"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if apis.isEmpty && namePattern.isEmpty {
            throw MarcoError.invalidFormat("插件规则 #\(index + 1) 缺少 matchApis 或 matchNamePattern")
        }

        let rawUrl = stringValue(dict["scriptUrl"] ?? dict["url"] ?? dict["t4Url"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let validatedUrl = validateHttpUrl(rawUrl) else {
            throw MarcoError.invalidFormat("插件规则 #\(index + 1) 的脚本地址无效（仅允许 HTTP/HTTPS）")
        }

        let inline = stringValue(dict["inlineScript"] ?? dict["script"])
        if validatedUrl.isEmpty && inline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw MarcoError.invalidFormat("插件规则 #\(index + 1) 缺少 scriptUrl 或 inlineScript")
        }
        if kind == .t4 && validatedUrl.isEmpty {
            throw MarcoError.invalidFormat("T4 规则 #\(index + 1) 必须提供有效的 HTTP(S) scriptUrl")
        }

        var headersMap: [String: String] = [:]
        if let hDict = dict["headers"] as? [String: Any] {
            for (k, v) in hDict where !(v is NSNull) {
                let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty {
                    headersMap[key] = stringValue(v)
                }
            }
        }

        let rawId = stringValue(dict["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let extOv: String? = {
            guard let v = dict["extOverride"], !(v is NSNull) else { return nil }
            return stringValue(v)
        }()

        return SpiderAdapterRule(
            id: rawId.isEmpty ? "rule_\(index + 1)" : rawId,
            matchApis: apis,
            matchNamePattern: namePattern,
            kind: kind,
            scriptUrl: validatedUrl,
            inlineScript: inline,
            extOverride: extOv,
            headers: headersMap,
            sha256: stringValue(dict["sha256"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            description: stringValue(dict["description"]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func stringValue(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return String(describing: raw)
    }
}

/// User-installed hot-pluggable adapter pack (`marco-adapter-pack-v1`) that maps
/// unadapted `csp_*` routes onto local cross-platform JS/DRPY/Python/T4 scripts
/// without requiring an app rebuild or any central server.
public struct SpiderAdapterPack: Codable, Hashable, Identifiable, Sendable {
    public static let schemaId = "marco-adapter-pack-v1"
    public static let maxPackBytes = 2 * 1024 * 1024
    public static let maxRulesPerPack = 256

    public var id: String
    public var name: String
    public var version: String
    public var author: String
    public var description: String
    public var sourceUrl: String
    public var enabled: Bool
    public var updatedAt: Int64
    public var rules: [SpiderAdapterRule]

    public init(
        id: String,
        name: String,
        version: String = "1.0.0",
        author: String = "",
        description: String = "",
        sourceUrl: String = "",
        enabled: Bool = true,
        updatedAt: Int64 = 0,
        rules: [SpiderAdapterRule]
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.sourceUrl = sourceUrl
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.rules = rules
    }

    public func toDictionary() -> [String: Any] {
        var out: [String: Any] = [
            "schema": Self.schemaId,
            "id": id,
            "name": name,
            "version": version,
            "enabled": enabled,
            "updatedAt": updatedAt,
            "rules": rules.map { $0.toDictionary() },
        ]
        if !author.isEmpty { out["author"] = author }
        if !description.isEmpty { out["description"] = description }
        if !sourceUrl.isEmpty { out["sourceUrl"] = sourceUrl }
        return out
    }

    public static func fromDictionary(
        _ dict: [String: Any],
        fallbackSourceUrl: String = ""
    ) throws -> SpiderAdapterPack {
        let schema = ((dict["schema"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !schema.isEmpty && schema != Self.schemaId {
            throw MarcoError.invalidFormat("不支持的插件包协议版本：\(schema)（需要 \(Self.schemaId)）")
        }
        guard let rawRules = (dict["rules"] ?? dict["adapters"]) as? [Any], !rawRules.isEmpty else {
            throw MarcoError.invalidFormat("插件包中未包含任何有效的 rules 规则")
        }
        if rawRules.count > Self.maxRulesPerPack {
            throw MarcoError.invalidFormat("单个插件包规则数不能超过 256 条")
        }

        var parsedRules: [SpiderAdapterRule] = []
        parsedRules.reserveCapacity(rawRules.count)
        for (i, entry) in rawRules.enumerated() {
            guard let ruleDict = entry as? [String: Any] else {
                throw MarcoError.invalidFormat("插件规则 #\(i + 1) 格式无效")
            }
            parsedRules.append(try SpiderAdapterRule.fromDictionary(ruleDict, index: i))
        }

        let name = ((dict["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = name.isEmpty ? "自定义扩展插件包" : name
        let rawId = ((dict["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let effectiveId = rawId.isEmpty ? "pack_\(nowMs)" : rawId
        let rawSource = ((dict["sourceUrl"] as? String) ?? fallbackSourceUrl)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let validSource = SpiderAdapterRule.validateHttpUrl(rawSource) ?? ""
        let enabledVal: Bool = {
            if let b = dict["enabled"] as? Bool { return b }
            if let n = dict["enabled"] as? NSNumber { return n.boolValue }
            return true
        }()
        let updatedVal: Int64 = {
            if let n = dict["updatedAt"] as? NSNumber { return n.int64Value }
            return nowMs
        }()

        return SpiderAdapterPack(
            id: effectiveId,
            name: effectiveName,
            version: ((dict["version"] as? String) ?? "1.0.0").trimmingCharacters(in: .whitespacesAndNewlines),
            author: ((dict["author"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            description: ((dict["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            sourceUrl: validSource,
            enabled: enabledVal,
            updatedAt: updatedVal,
            rules: parsedRules
        )
    }

    public static func parseJsonString(
        _ rawJson: String,
        fallbackSourceUrl: String = ""
    ) throws -> SpiderAdapterPack {
        let utf8Data = Data(rawJson.utf8)
        if utf8Data.count > Self.maxPackBytes {
            throw MarcoError.invalidFormat("插件包体积超过 2 MB 上限")
        }
        let cleaned = ConfigDecoder.stripJsonComments(rawJson)
        guard let decoded = try? JSONSerialization.jsonObject(with: Data(cleaned.utf8)),
              let dict = decoded as? [String: Any]
        else {
            throw MarcoError.invalidFormat("插件包 JSON 根节点必须为对象")
        }
        return try fromDictionary(dict, fallbackSourceUrl: fallbackSourceUrl)
    }
}

/// Global thread-safe runtime registry for user-installed cross-platform Spider
/// Adapter Packs and optional BYO Spider Gateway fallback.
public final class SpiderPluginRegistry: @unchecked Sendable {
    public static let shared = SpiderPluginRegistry()

    private let lock = NSLock()
    private var _packs: [SpiderAdapterPack] = []
    private var _gatewayConfig = SpiderGatewayConfig()

    private init() {}

    public var packs: [SpiderAdapterPack] {
        lock.lock()
        defer { lock.unlock() }
        return _packs
    }

    public var gatewayConfig: SpiderGatewayConfig {
        lock.lock()
        defer { lock.unlock() }
        return _gatewayConfig
    }

    public var enabledPackCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _packs.filter(\.enabled).count
    }

    public var enabledRuleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _packs.filter(\.enabled).reduce(0) { $0 + $1.rules.count }
    }

    public func configure(packs: [SpiderAdapterPack], gateway: SpiderGatewayConfig) {
        lock.lock()
        _packs = packs
        _gatewayConfig = gateway
        lock.unlock()
    }

    public func setPacks(_ packs: [SpiderAdapterPack]) {
        lock.lock()
        _packs = packs
        lock.unlock()
    }

    public func setGatewayConfig(_ config: SpiderGatewayConfig) {
        lock.lock()
        _gatewayConfig = config
        lock.unlock()
    }

    public func resetForTesting() {
        lock.lock()
        _packs = []
        _gatewayConfig = SpiderGatewayConfig()
        lock.unlock()
    }

    /// Finds the first matching rule across enabled user-installed adapter packs.
    public func matchAdapterRule(for site: CmsSite) -> SpiderAdapterRule? {
        lock.lock()
        let snapshot = _packs
        lock.unlock()
        guard !snapshot.isEmpty else { return nil }
        for pack in snapshot where pack.enabled {
            for rule in pack.rules where rule.matchesSite(site) {
                return rule
            }
        }
        return nil
    }

    private static func isGatewayExcludedApi(_ lowerApi: String) -> Bool {
        lowerApi.hasPrefix("csp_sixv")
            || lowerApi.hasPrefix("csp_emby")
            || lowerApi.hasPrefix("csp_alist")
            || lowerApi.hasPrefix("csp_webdav")
            || lowerApi.hasPrefix("csp_diyvod")
            || lowerApi.hasPrefix("csp_fakeai115")
            || lowerApi.hasPrefix("csp_push")
            || lowerApi == "csp_config"
            || lowerApi == "csp_configcenter"
    }

    /// Whether the user's optional BYO Spider Gateway can execute `site`
    /// (typically Android `.jar` + `.so` `csp_*` spiders).
    public func canGatewayHandle(_ site: CmsSite) -> Bool {
        lock.lock()
        let active = _gatewayConfig.isActive
        lock.unlock()
        guard active else { return false }
        if site.key == "mydrive" || site.isExtTooLarge { return false }
        let lowerApi = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lowerApi.hasPrefix("csp_") else { return false }
        if lowerApi.hasPrefix("csp_local") { return false }
        if Self.isGatewayExcludedApi(lowerApi) { return false }
        return true
    }

    /// Whether either an installed script adapter pack OR the user's opt-in BYO
    /// gateway can handle `site`.
    public func hasPluginOrGatewaySupport(for site: CmsSite) -> Bool {
        if site.key == "mydrive" || site.isExtTooLarge { return false }
        return matchAdapterRule(for: site) != nil || canGatewayHandle(site)
    }

    /// Resolves the strict Local-First execution tier for `site`.
    public func resolveMode(
        for site: CmsSite,
        hasNativeLocalAdapter: Bool? = nil
    ) -> SpiderResolutionMode {
        let nativeLocal: Bool
        if let explicit = hasNativeLocalAdapter {
            nativeLocal = explicit
        } else {
            nativeLocal = Self.inferNativeLocalSupport(for: site)
        }
        if nativeLocal { return .nativeLocal }
        if matchAdapterRule(for: site) != nil { return .adapterPack }
        if canGatewayHandle(site) { return .gateway }
        return .unsupported
    }

    private static func inferNativeLocalSupport(for site: CmsSite) -> Bool {
        if site.isExtTooLarge || site.key == "mydrive" {
            return false
        }
        if site.isExternalMediaLibrary { return true }
        if site.isCatPaw { return MarcoBuildCapabilities.hasCatpaw }
        if site.isPythonSource { return MarcoBuildCapabilities.hasCPython }
        if site.isCspRuleEngine || site.isWoggNetdiskSource || site.isCspBridgeBuiltin {
            return true
        }
        if (site.type == 3 || site.isScriptOrJarApi) && site.hasQuickJsAdapter {
            return true
        }
        if site.isM3uVodApi || (site.type == 4 && site.isHttpApi) {
            return true
        }
        if !site.isScriptOrJarApi && site.isHttpApi && (site.type == 0 || site.type == 1 || site.type == -1) {
            return true
        }
        return false
    }

    /// Copyable JSON starter template for community / personal pure-script
    /// adapter packs (`marco-adapter-pack-v1`).
    public static func samplePackTemplateJson() -> String {
        let obj: [String: Any] = [
            "schema": SpiderAdapterPack.schemaId,
            "id": "community-sample-pack",
            "name": "跨平台脚本扩展包示例",
            "version": "1.0.0",
            "author": "YourName",
            "description": "将依赖 Android .so 的 csp_* 线路映射为纯本地 JS / DRPY2 / Python / T4 脚本，全平台通用。",
            "rules": [
                [
                    "id": "example-js-adapter",
                    "matchApis": ["csp_ExampleSpider", "csp_ExampleSpiderGuard"],
                    "kind": "js",
                    "scriptUrl": "https://plugins.example/adapters/example_spider.js",
                    "description": "使用纯 JavaScript 替代原 Android .so 蜘蛛",
                ],
                [
                    "id": "example-t4-adapter",
                    "matchApis": ["csp_ExampleT4*"],
                    "kind": "t4",
                    "scriptUrl": "https://plugins.example/t4/example",
                    "description": "映射为标准 HTTP T4 元数据接口",
                ],
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            return String(decoding: data, as: UTF8.self)
        }
        return "{}"
    }
}
