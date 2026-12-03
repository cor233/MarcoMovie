// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif

/// Pure-Swift native client for encrypted AppGet / Qiji / App3Q TVBox JSON APIs
/// (`csp_AppGet`, `csp_GetApp`, `csp_AppQi`, `csp_QiJi`, `csp_App3Q`, `csp_AppGet2`,
/// `csp_AppGetV2`, and `*Guard` variants) on iOS 14+ and macOS 13+.
///
/// Strictly data-only: contains zero hardcoded third-party VOD domains. All target origins
/// and AES keys/IVs are derived from user-imported `site.ext` or static `JarDexAnalyzer`
/// extraction of user-imported `site.pluginReference` JAR/DEX bytes.
public final class AppGetNativeClient: @unchecked Sendable {
    public typealias RequestFetcher = @Sendable (
        _ url: String,
        _ method: String,
        _ body: Data?,
        _ headers: [String: String]
    ) async throws -> String

    public enum ApiFlavor: String, Hashable, Sendable {
        case getApp
        case qiji
        case app3q
    }

    public struct AppGetConfig: Hashable, Sendable {
        public var origin: String
        public var dataKey: String
        public var dataIv: String
        public var flavor: ApiFlavor
        public var ua: String
        public var token: String
        public var parseApi: String
        public var isDomainPool: Bool

        public init(
            origin: String,
            dataKey: String = "",
            dataIv: String = "",
            flavor: ApiFlavor = .getApp,
            ua: String = "",
            token: String = "",
            parseApi: String = "",
            isDomainPool: Bool = false
        ) {
            self.origin = origin
            self.dataKey = dataKey
            self.dataIv = dataIv.isEmpty ? dataKey : dataIv
            self.flavor = flavor
            self.ua = ua
            self.token = token
            self.parseApi = parseApi
            self.isDomainPool = isDomainPool
        }
    }

    public static let shared = AppGetNativeClient()

    private static let defaultOkHttpUa = "okhttp/3.14.9"

    private static let supportedApiRegex = try! NSRegularExpression(
        pattern: #"^csp_(?:appget|getapp|appqi|qiji|app3q|appget2|appgetv2)[a-z0-9_]*(?:guard)?$"#,
        options: [.caseInsensitive]
    )

    private let httpClient: ResilientHttpClient
    private let customRequestFetcher: RequestFetcher?
    private let customJarBytesFetcher: CspBytesFetcher?
    private let stateLock = NSLock()
    private var resolvedConfigBySite: [String: AppGetConfig] = [:]
    private var domainPoolCache: [String: [String]] = [:]

    public init(
        session: URLSession? = nil,
        requestFetcher: RequestFetcher? = nil,
        jarBytesFetcher: CspBytesFetcher? = nil,
        httpClient: ResilientHttpClient? = nil
    ) {
        if let httpClient = httpClient {
            self.httpClient = httpClient
        } else if let session = session {
            self.httpClient = ResilientHttpClient(session: session)
        } else {
            self.httpClient = .shared
        }
        self.customRequestFetcher = requestFetcher
        self.customJarBytesFetcher = jarBytesFetcher
    }

    // MARK: - Static Classifier (Cross-Worker Contract)

    public static func supports(_ site: CmsSite) -> Bool {
        let candidates = CmsSite.cspVariantCandidates(site.api)
        guard !candidates.isEmpty else { return false }
        return candidates.contains { candidate in
            let range = NSRange(candidate.startIndex..., in: candidate)
            return supportedApiRegex.firstMatch(in: candidate, range: range) != nil
        }
    }

    public static func preferredFlavor(for site: CmsSite) -> ApiFlavor {
        let lower = site.api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("csp_app3q") {
            return .app3q
        }
        if lower.hasPrefix("csp_appqi") || lower.hasPrefix("csp_qiji") {
            return .qiji
        }
        return .getApp
    }

    // MARK: - AES-CBC PKCS7 Base64 Helpers

    /// Encrypts UTF-8 plaintext with AES-CBC (PKCS7) and returns Base64 string.
    /// Supports 16-byte (AES-128), 24-byte (AES-192), and 32-byte (AES-256) keys.
    public static func aesCbcEncryptBase64(_ plaintext: String, key: String, iv: String) -> String? {
        #if canImport(CommonCrypto)
        guard let plainData = plaintext.data(using: .utf8),
              let keyBytes = normalizedAesKey(key),
              let ivBytes = normalizedAesIv(iv.isEmpty ? key : iv)
        else { return nil }

        let outCapacity = plainData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status = plainData.withUnsafeBytes { plainPtr in
            keyBytes.withUnsafeBytes { keyPtr in
                ivBytes.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        keyBytes.count,
                        ivPtr.baseAddress,
                        plainPtr.baseAddress,
                        plainData.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(outBytes.prefix(outLength)).base64EncodedString()
        #else
        return nil
        #endif
    }

    /// Decrypts Base64 (or hex) AES-CBC PKCS7 ciphertext into UTF-8 string.
    /// Automatically retries with `iv == key` when `iv != key` fails decryption.
    public static func aesCbcDecryptBase64(_ encodedCiphertext: String, key: String, iv: String) -> String? {
        let trimmed = encodedCiphertext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !key.isEmpty else { return nil }
        guard let cipherData = decodeBase64OrHex(trimmed), !cipherData.isEmpty else { return nil }

        let primaryIv = iv.isEmpty ? key : iv
        if let decoded = aesCbcDecryptData(cipherData, key: key, iv: primaryIv) {
            return decoded
        }
        if primaryIv != key, let fallbackDecoded = aesCbcDecryptData(cipherData, key: key, iv: key) {
            return fallbackDecoded
        }
        return nil
    }

    private static func aesCbcDecryptData(_ cipherData: Data, key: String, iv: String) -> String? {
        #if canImport(CommonCrypto)
        guard let keyBytes = normalizedAesKey(key),
              let ivBytes = normalizedAesIv(iv)
        else { return nil }

        let outCapacity = cipherData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status = cipherData.withUnsafeBytes { cipherPtr in
            keyBytes.withUnsafeBytes { keyPtr in
                ivBytes.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        keyBytes.count,
                        ivPtr.baseAddress,
                        cipherPtr.baseAddress,
                        cipherData.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        let outData = Data(outBytes.prefix(outLength))
        return String(data: outData, encoding: .utf8)
        #else
        return nil
        #endif
    }

    private static func normalizedAesKey(_ rawKey: String) -> [UInt8]? {
        let rawBytes = [UInt8](rawKey.utf8)
        guard !rawBytes.isEmpty else { return nil }
        if rawBytes.count == 16 || rawBytes.count == 24 || rawBytes.count == 32 {
            return rawBytes
        }
        if rawBytes.count < 16 {
            return rawBytes + [UInt8](repeating: 0, count: 16 - rawBytes.count)
        }
        if rawBytes.count < 32 {
            return Array(rawBytes.prefix(16))
        }
        return Array(rawBytes.prefix(32))
    }

    private static func normalizedAesIv(_ rawIv: String) -> [UInt8]? {
        let rawBytes = [UInt8](rawIv.utf8)
        guard !rawBytes.isEmpty else { return nil }
        if rawBytes.count == 16 { return rawBytes }
        if rawBytes.count < 16 {
            return rawBytes + [UInt8](repeating: 0, count: 16 - rawBytes.count)
        }
        return Array(rawBytes.prefix(16))
    }

    private static func decodeBase64OrHex(_ raw: String) -> Data? {
        var b64 = raw.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        let rem = b64.count % 4
        if rem != 0 {
            b64.append(String(repeating: "=", count: 4 - rem))
        }
        if let data = Data(base64Encoded: b64), !data.isEmpty {
            return data
        }
        let cleanHex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanHex.count >= 32 && cleanHex.count % 2 == 0 && cleanHex.allSatisfy(\.isHexDigit) {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(cleanHex.count / 2)
            var idx = cleanHex.startIndex
            while idx < cleanHex.endIndex {
                let next = cleanHex.index(idx, offsetBy: 2)
                guard let byte = UInt8(cleanHex[idx..<next], radix: 16) else { return nil }
                bytes.append(byte)
                idx = next
            }
            return Data(bytes)
        }
        return nil
    }

    // MARK: - Config Parsing (`site.ext` + `JarDexAnalyzer`)

    public static func parseConfigs(from site: CmsSite) -> [AppGetConfig] {
        let defaultFlavor = preferredFlavor(for: site)
        let ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ext.isEmpty else { return [] }

        var configs: [AppGetConfig] = []
        var seen = Set<String>()

        func appendConfig(
            rawUrl: String,
            key: String,
            iv: String,
            flavor: ApiFlavor? = nil,
            ua: String = "",
            token: String = "",
            parseApi: String = ""
        ) {
            let trimmedUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmedUrl.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
                  !trimmedUrl.contains(" "),
                  !trimmedUrl.contains("|")
            else { return }
            let pathNoQuery = lower.components(separatedBy: "?").first ?? lower
            if pathNoQuery.hasSuffix(".jar") || pathNoQuery.hasSuffix(".js") || pathNoQuery.hasSuffix(".py") {
                return
            }
            let isPool = pathNoQuery.hasSuffix(".txt") || pathNoQuery.hasSuffix(".json")
            let normalizedOrigin = isPool ? trimmedUrl : cleanBaseOrigin(trimmedUrl)
            let resolvedFlavor = flavor ?? inferFlavor(from: trimmedUrl, fallback: defaultFlavor)
            let resolvedIv = iv.isEmpty ? key : iv
            let resolvedUa = ua.isEmpty ? site.ua : ua
            let dedup = "\(normalizedOrigin)|\(key)|\(resolvedIv)|\(resolvedFlavor.rawValue)"
            if seen.insert(dedup).inserted {
                configs.append(
                    AppGetConfig(
                        origin: normalizedOrigin,
                        dataKey: key,
                        dataIv: resolvedIv,
                        flavor: resolvedFlavor,
                        ua: resolvedUa,
                        token: token,
                        parseApi: parseApi,
                        isDomainPool: isPool
                    )
                )
            }
        }

        func parseJson(_ obj: [String: Any]) {
            let key = str(obj["dataKey"] ?? obj["key"] ?? obj["aesKey"] ?? obj["data_key"])
            let iv = str(obj["dataIv"] ?? obj["iv"] ?? obj["aesIv"] ?? obj["data_iv"])
            let ua = str(obj["ua"] ?? obj["userAgent"] ?? obj["User-Agent"])
            let token = str(obj["token"])
            let parseApi = str(obj["parseApi"] ?? obj["parse_api"] ?? obj["parse"])
            let apiHint = str(obj["api"] ?? obj["type"] ?? obj["apiPrefix"]).lowercased()
            let explicitFlavor: ApiFlavor? = {
                if apiHint.contains("qiji") { return .qiji }
                if apiHint.contains("3q") { return .app3q }
                if apiHint.contains("getapp") { return .getApp }
                return nil
            }()

            for k in ["url", "host", "site", "domain", "apiUrl", "server", "api"] {
                if let v = obj[k] as? String, !v.isEmpty {
                    if v.contains("|") {
                        parsePipe(v, fallbackKey: key, fallbackIv: iv, fallbackUa: ua, fallbackToken: token)
                    } else {
                        appendConfig(
                            rawUrl: v,
                            key: key,
                            iv: iv,
                            flavor: explicitFlavor,
                            ua: ua,
                            token: token,
                            parseApi: parseApi
                        )
                    }
                }
            }
            for arrKey in ["urls", "domains", "hosts", "servers"] {
                if let arr = obj[arrKey] as? [Any] {
                    for item in arr {
                        if let s = item as? String {
                            appendConfig(
                                rawUrl: s,
                                key: key,
                                iv: iv,
                                flavor: explicitFlavor,
                                ua: ua,
                                token: token,
                                parseApi: parseApi
                            )
                        }
                    }
                }
            }
        }

        func parsePipe(
            _ raw: String,
            fallbackKey: String = "",
            fallbackIv: String = "",
            fallbackUa: String = "",
            fallbackToken: String = ""
        ) {
            let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let first = parts.first,
                  first.lowercased().hasPrefix("http://") || first.lowercased().hasPrefix("https://")
            else { return }
            var key = fallbackKey
            var iv = fallbackIv
            var ua = fallbackUa
            var token = fallbackToken
            for p in parts.dropFirst() where !p.isEmpty {
                let lower = p.lowercased()
                if lower.contains("mozilla/") || lower.contains("okhttp/") || lower.contains("dalvik/") || p.contains(" ") {
                    if ua.isEmpty { ua = p }
                } else if key.isEmpty && (p.count == 16 || p.count == 24 || p.count == 32) {
                    key = p
                } else if !key.isEmpty && iv.isEmpty && (p.count == 16 || p.count == 24 || p.count == 32) {
                    iv = p
                } else if key.isEmpty {
                    key = p
                } else if iv.isEmpty {
                    iv = p
                } else if token.isEmpty {
                    token = p
                }
            }
            appendConfig(rawUrl: first, key: key, iv: iv, ua: ua, token: token)
        }

        if ext.hasPrefix("{") {
            if let data = ConfigDecoder.stripJsonComments(ext).data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            {
                parseJson(obj)
            }
        } else if ext.lowercased().contains("http://") || ext.lowercased().contains("https://") {
            for line in ext.components(separatedBy: CharacterSet(charactersIn: "\r\n#;")) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if trimmed.contains("|") {
                    parsePipe(trimmed)
                } else {
                    appendConfig(rawUrl: trimmed, key: "", iv: "")
                }
            }
        } else {
            var b64 = ext
            if b64.lowercased().hasPrefix("base64://") {
                b64 = String(b64.dropFirst("base64://".count))
            }
            if let data = decodeBase64OrHex(b64) {
                let decoded = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
                if decoded.hasPrefix("{"),
                   let obj = (try? JSONSerialization.jsonObject(with: Data(ConfigDecoder.stripJsonComments(decoded).utf8))) as? [String: Any]
                {
                    parseJson(obj)
                } else if decoded.contains("|") {
                    parsePipe(decoded)
                } else {
                    appendConfig(rawUrl: decoded, key: "", iv: "")
                }
            }
        }
        return configs
    }

    private func resolveConfigs(for site: CmsSite, overrideConfig: AppGetConfig? = nil) async -> [AppGetConfig] {
        if let overrideConfig = overrideConfig {
            return await expandDomainPools([overrideConfig], site: site)
        }
        let cacheKey = Self.siteScopeKey(site)
        stateLock.lock()
        let bound = resolvedConfigBySite[cacheKey]
        stateLock.unlock()

        var seeds: [AppGetConfig] = []
        if let bound = bound {
            seeds.append(bound)
        }
        for cfg in Self.parseConfigs(from: site) where !seeds.contains(cfg) {
            seeds.append(cfg)
        }

        if seeds.isEmpty {
            let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pluginRef.isEmpty,
               let fetched = try? await JarDexAnalyzer.fetchJarBytes(
                   reference: pluginRef,
                   headers: site.headers,
                   fetcher: makeJarBytesFetcher()
               )
            {
                let analysis = JarDexAnalyzer.analyze(
                    jarData: fetched.data,
                    api: site.api,
                    siteKey: site.sourceKey,
                    siteName: site.name
                )
                let detectedFlavor: ApiFlavor = {
                    if analysis.apiPaths.contains(where: { $0.lowercased().contains("qijiappapi") }) {
                        return .qiji
                    }
                    if analysis.apiPaths.contains(where: { $0.lowercased().contains("getappapi") || $0.lowercased().contains("initv119") }) {
                        return .getApp
                    }
                    return Self.preferredFlavor(for: site)
                }()
                let key = analysis.aesKeys.first ?? ""
                let iv = analysis.aesIvs.first ?? key
                let ua = analysis.userAgents.first ?? site.ua
                let poolUrls = analysis.allExtractedUrls.filter { url in
                    let p = url.lowercased().components(separatedBy: "?").first ?? url.lowercased()
                    return p.hasSuffix(".txt") || p.hasSuffix(".json")
                }
                for u in poolUrls {
                    seeds.append(
                        AppGetConfig(
                            origin: u,
                            dataKey: key,
                            dataIv: iv,
                            flavor: detectedFlavor,
                            ua: ua,
                            isDomainPool: true
                        )
                    )
                }
                for origin in analysis.candidateDomains {
                    seeds.append(
                        AppGetConfig(
                            origin: origin,
                            dataKey: key,
                            dataIv: iv,
                            flavor: detectedFlavor,
                            ua: ua,
                            isDomainPool: false
                        )
                    )
                }
            }
        }
        return await expandDomainPools(seeds, site: site)
    }

    private func expandDomainPools(_ seeds: [AppGetConfig], site: CmsSite) async -> [AppGetConfig] {
        var out: [AppGetConfig] = []
        var seen = Set<String>()
        for cfg in seeds {
            if cfg.isDomainPool {
                let urls = await fetchDomainPoolUrls(poolUrl: cfg.origin, headers: site.headers)
                for u in urls {
                    let origin = Self.cleanBaseOrigin(u)
                    let item = AppGetConfig(
                        origin: origin,
                        dataKey: cfg.dataKey,
                        dataIv: cfg.dataIv,
                        flavor: cfg.flavor,
                        ua: cfg.ua,
                        token: cfg.token,
                        parseApi: cfg.parseApi,
                        isDomainPool: false
                    )
                    if seen.insert("\(item.origin)|\(item.dataKey)|\(item.flavor.rawValue)").inserted {
                        out.append(item)
                    }
                }
            } else if seen.insert("\(cfg.origin)|\(cfg.dataKey)|\(cfg.flavor.rawValue)").inserted {
                out.append(cfg)
            }
        }
        return out
    }

    private func fetchDomainPoolUrls(poolUrl: String, headers: [String: String]) async -> [String] {
        stateLock.lock()
        let cached = domainPoolCache[poolUrl]
        stateLock.unlock()
        if let cached = cached { return cached }

        guard let raw = try? await performRequest(url: poolUrl, method: "GET", body: nil, headers: headers) else {
            return []
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var urls: [String] = []
        var seen = Set<String>()

        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let l = t.lowercased()
            guard l.hasPrefix("http://") || l.hasPrefix("https://"), !t.contains(" "), !t.contains("|") else { return }
            if seen.insert(t).inserted { urls.append(t) }
        }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data)
            {
                if let arr = obj as? [Any] {
                    for item in arr {
                        if let s = item as? String { add(s) }
                    }
                } else if let dict = obj as? [String: Any] {
                    for k in ["url", "host", "api", "domain"] {
                        if let s = dict[k] as? String { add(s) }
                    }
                    for arrKey in ["urls", "domains", "hosts", "list", "data"] {
                        if let arr = dict[arrKey] as? [Any] {
                            for item in arr {
                                if let s = item as? String { add(s) }
                            }
                        }
                    }
                }
            }
        } else {
            for line in trimmed.components(separatedBy: CharacterSet(charactersIn: "\r\n,;#")) {
                add(line.components(separatedBy: "|").first ?? line)
            }
        }

        if !urls.isEmpty {
            stateLock.lock()
            if domainPoolCache.count >= 64, let oldest = domainPoolCache.keys.first {
                domainPoolCache.removeValue(forKey: oldest)
            }
            domainPoolCache[poolUrl] = urls
            stateLock.unlock()
        }
        return urls
    }

    // MARK: - Public CMS Operations

    public func fetchHome(
        site: CmsSite,
        overrideConfig: AppGetConfig? = nil
    ) async throws -> SiteHomePayload {
        let configs = await resolveConfigs(for: site, overrideConfig: overrideConfig)
        guard !configs.isEmpty else {
            throw MarcoError.invalidFormat("未在配置或插件包中解析到有效的 AppGet 接口地址")
        }

        var lastError: Error?
        for cfg in configs.prefix(4) {
            let flavorsToTry: [ApiFlavor] = {
                switch cfg.flavor {
                case .app3q: return [.app3q, .getApp]
                case .qiji: return [.qiji, .getApp]
                case .getApp: return [.getApp, .qiji]
                }
            }()
            for flavor in flavorsToTry {
                let candidate = AppGetConfig(
                    origin: cfg.origin,
                    dataKey: cfg.dataKey,
                    dataIv: cfg.dataIv,
                    flavor: flavor,
                    ua: cfg.ua,
                    token: cfg.token,
                    parseApi: cfg.parseApi
                )
                do {
                    let payload: SiteHomePayload
                    if flavor == .app3q {
                        payload = try await fetchApp3QHome(site: site, config: candidate)
                    } else {
                        payload = try await fetchGetAppOrQijiHome(site: site, config: candidate)
                    }
                    if !payload.categories.isEmpty || !payload.listing.videos.isEmpty {
                        stateLock.lock()
                        resolvedConfigBySite[Self.siteScopeKey(site)] = candidate
                        stateLock.unlock()
                        return payload
                    }
                } catch {
                    lastError = error
                    continue
                }
            }
        }
        throw lastError ?? MarcoError.networkFailure("AppGet 站点首页请求失败")
    }

    public func fetchCategory(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        overrideConfig: AppGetConfig? = nil
    ) async throws -> CmsListing {
        let configs = await resolveConfigs(for: site, overrideConfig: overrideConfig)
        guard let config = configs.first else {
            throw MarcoError.invalidFormat("未解析到 AppGet 接口地址")
        }
        let safePage = max(1, page)
        if config.flavor == .app3q {
            return try await fetchApp3QCategory(
                site: site,
                config: config,
                categoryId: categoryId,
                page: safePage,
                filters: filters
            )
        }
        var form: [String: String] = [
            "type_id": categoryId,
            "page": "\(safePage)",
        ]
        for (k, v) in filters where !v.isEmpty && v != "全部" {
            let mappedKey = k == "by" ? "sort" : k
            form[mappedKey] = v
        }
        let endpoint = "\(config.origin)\(Self.apiPrefix(for: config.flavor))typeFilterVodList"
        let payload = try await postAppGetJson(url: endpoint, form: form, site: site, config: config)
        let videos = Self.parseVideos(from: payload)
        return CmsListing(
            page: safePage,
            pageCount: videos.isEmpty ? safePage : safePage + 1,
            videos: videos,
            sourceFiltered: !filters.isEmpty
        )
    }

    public func fetchDetail(
        site: CmsSite,
        video fallback: CmsVideo,
        overrideConfig: AppGetConfig? = nil
    ) async throws -> CmsVideo {
        let configs = await resolveConfigs(for: site, overrideConfig: overrideConfig)
        guard let config = configs.first else { return fallback }
        if config.flavor == .app3q {
            return try await fetchApp3QDetail(site: site, config: config, fallback: fallback)
        }
        let prefix = Self.apiPrefix(for: config.flavor)
        let payload: [String: Any]
        if let first = try? await postAppGetJson(
            url: "\(config.origin)\(prefix)vodDetail",
            form: ["vod_id": fallback.id],
            site: site,
            config: config
        ), !first.isEmpty {
            payload = first
        } else {
            payload = try await postAppGetJson(
                url: "\(config.origin)\(prefix)vodDetail2",
                form: ["vod_id": fallback.id],
                site: site,
                config: config
            )
        }
        return Self.parseDetailVideo(from: payload, fallback: fallback, config: config)
    }

    public func search(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        overrideConfig: AppGetConfig? = nil
    ) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let configs = await resolveConfigs(for: site, overrideConfig: overrideConfig)
        guard let config = configs.first else { return [] }
        let safePage = max(1, page)

        if config.flavor == .app3q {
            let url = "\(config.origin)/api.php/web/search/index?wd=\(Self.queryEncode(trimmed))&page=\(safePage)&limit=20"
            let raw = try await performRequest(
                url: url,
                method: "GET",
                body: nil,
                headers: Self.buildHeaders(site: site, config: config, encryptedTimestamp: false)
            )
            if let decoded = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv) {
                return Self.parseVideos(from: decoded)
            }
            return (try? CmsParser.parseListing(raw).videos) ?? []
        }

        let endpoint = "\(config.origin)\(Self.apiPrefix(for: config.flavor))searchList"
        let payload = try await postAppGetJson(
            url: endpoint,
            form: [
                "keywords": trimmed,
                "type_id": "0",
                "page": "\(safePage)",
            ],
            site: site,
            config: config
        )
        return Self.parseVideos(from: payload)
    }

    public func resolvePlayUrl(
        site: CmsSite,
        episodeUrl: String,
        overrideConfig: AppGetConfig? = nil
    ) async throws -> (url: String, headers: [String: String])? {
        let trimmed = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let rawTargetUrl: String
        let parseApi: String
        let token: String
        let flag: String
        let nid: String

        if trimmed.lowercased().hasPrefix("mmappget://play?"),
           let comps = URLComponents(string: trimmed)
        {
            var q: [String: String] = [:]
            for item in comps.queryItems ?? [] {
                q[item.name] = item.value ?? ""
            }
            rawTargetUrl = q["url"] ?? ""
            parseApi = q["parse_api"] ?? ""
            token = q["token"] ?? ""
            flag = q["flag"] ?? ""
            nid = q["nid"] ?? ""
        } else {
            rawTargetUrl = trimmed
            parseApi = ""
            token = ""
            flag = ""
            nid = ""
        }

        guard !rawTargetUrl.isEmpty else { return nil }

        let configs = await resolveConfigs(for: site, overrideConfig: overrideConfig)
        guard let config = configs.first else {
            if Self.isDirectStreamUrl(rawTargetUrl) {
                return (rawTargetUrl, site.headers)
            }
            return nil
        }

        if Self.isDirectStreamUrl(rawTargetUrl) && parseApi.isEmpty && token.isEmpty {
            return (rawTargetUrl, Self.playHeaders(site: site, config: config))
        }

        if config.flavor == .app3q {
            var comps = URLComponents(string: "\(config.origin)/api.php/web/vod/get_show")
            comps?.queryItems = [
                URLQueryItem(name: "url", value: rawTargetUrl),
                URLQueryItem(name: "from", value: flag),
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "nid", value: nid),
            ].filter { !($0.value ?? "").isEmpty }
            if let playApiUrl = comps?.url?.absoluteString,
               let raw = try? await performRequest(
                   url: playApiUrl,
                   method: "GET",
                   body: nil,
                   headers: Self.buildHeaders(site: site, config: config, encryptedTimestamp: false)
               ),
               let obj = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv),
               let extracted = Self.extractStreamFromPlayObject(obj, baseHeaders: Self.playHeaders(site: site, config: config))
            {
                return extracted
            }
        } else {
            let effectiveParseApi = parseApi.isEmpty ? config.parseApi : parseApi
            let effectiveToken = token.isEmpty ? config.token : token
            let encryptedUrl = !config.dataKey.isEmpty
                ? (Self.aesCbcEncryptBase64(rawTargetUrl, key: config.dataKey, iv: config.dataIv) ?? rawTargetUrl)
                : rawTargetUrl
            let form: [String: String] = [
                "parse_api": effectiveParseApi,
                "url": encryptedUrl,
                "token": effectiveToken,
            ]
            let endpoint = "\(config.origin)\(Self.apiPrefix(for: config.flavor))vodParse"
            if let obj = try? await postAppGetJson(url: endpoint, form: form, site: site, config: config),
               let extracted = Self.extractStreamFromPlayObject(obj, baseHeaders: Self.playHeaders(site: site, config: config))
            {
                return extracted
            }
            // Retry with plaintext URL if server expects unencrypted url parameter
            if encryptedUrl != rawTargetUrl {
                let plainForm: [String: String] = [
                    "parse_api": effectiveParseApi,
                    "url": rawTargetUrl,
                    "token": effectiveToken,
                ]
                if let obj = try? await postAppGetJson(url: endpoint, form: plainForm, site: site, config: config),
                   let extracted = Self.extractStreamFromPlayObject(obj, baseHeaders: Self.playHeaders(site: site, config: config))
                {
                    return extracted
                }
            }
            // Direct HTTP JSON parser fallback when `parse_api` itself is a full URL
            if effectiveParseApi.lowercased().hasPrefix("http://") || effectiveParseApi.lowercased().hasPrefix("https://") {
                let parseUrl = effectiveParseApi + Self.queryEncode(rawTargetUrl)
                if let raw = try? await performRequest(
                    url: parseUrl,
                    method: "GET",
                    body: nil,
                    headers: Self.playHeaders(site: site, config: config)
                ),
                   let obj = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv),
                   let extracted = Self.extractStreamFromPlayObject(obj, baseHeaders: Self.playHeaders(site: site, config: config))
                {
                    return extracted
                }
            }
        }

        if rawTargetUrl.lowercased().hasPrefix("http://") || rawTargetUrl.lowercased().hasPrefix("https://") {
            return (rawTargetUrl, Self.playHeaders(site: site, config: config))
        }
        return nil
    }

    // MARK: - Internal Protocol Implementations

    private static func apiPrefix(for flavor: ApiFlavor) -> String {
        switch flavor {
        case .qiji: return "/api.php/qijiappapi.index/"
        case .getApp: return "/api.php/getappapi.index/"
        case .app3q: return "/api.php/web/"
        }
    }

    private func fetchGetAppOrQijiHome(site: CmsSite, config: AppGetConfig) async throws -> SiteHomePayload {
        let prefix = Self.apiPrefix(for: config.flavor)
        var payload: [String: Any] = [:]
        var lastErr: Error?
        for initMethod in ["initV119", "initV120", "init"] {
            do {
                let decoded = try await postAppGetJson(
                    url: "\(config.origin)\(prefix)\(initMethod)",
                    form: [:],
                    site: site,
                    config: config
                )
                if !decoded.isEmpty {
                    payload = decoded
                    break
                }
            } catch {
                lastErr = error
            }
        }
        if payload.isEmpty, let err = lastErr {
            throw err
        }

        let (categories, filters) = Self.parseCategoriesAndFilters(from: payload)
        let videos = Self.parseVideos(from: payload)
        return SiteHomePayload(
            categories: categories,
            listing: CmsListing(
                page: 1,
                pageCount: videos.isEmpty ? 1 : 2,
                videos: videos,
                filters: filters
            )
        )
    }

    private func fetchApp3QHome(site: CmsSite, config: AppGetConfig) async throws -> SiteHomePayload {
        let raw = try await performRequest(
            url: "\(config.origin)/api.php/web/index/home",
            method: "GET",
            body: nil,
            headers: Self.buildHeaders(site: site, config: config, encryptedTimestamp: false)
        )
        guard let decoded = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv) else {
            throw MarcoError.invalidFormat("App3Q 首页响应格式无效")
        }
        let (categories, filters) = Self.parseCategoriesAndFilters(from: decoded)
        let videos = Self.parseVideos(from: decoded)
        return SiteHomePayload(
            categories: categories,
            listing: CmsListing(
                page: 1,
                pageCount: videos.isEmpty ? 1 : 2,
                videos: videos,
                filters: filters
            )
        )
    }

    private func fetchApp3QCategory(
        site: CmsSite,
        config: AppGetConfig,
        categoryId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CmsListing {
        var comps = URLComponents(string: "\(config.origin)/api.php/web/filter/vod")
        var items = [
            URLQueryItem(name: "type_id", value: categoryId),
            URLQueryItem(name: "type_name", value: categoryId),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "limit", value: "20"),
        ]
        for (k, v) in filters where !v.isEmpty && v != "全部" {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps?.queryItems = items
        guard let url = comps?.url?.absoluteString else {
            return CmsListing(page: page, pageCount: 1, videos: [])
        }
        let raw = try await performRequest(
            url: url,
            method: "GET",
            body: nil,
            headers: Self.buildHeaders(site: site, config: config, encryptedTimestamp: false)
        )
        let videos: [CmsVideo]
        if let decoded = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv) {
            videos = Self.parseVideos(from: decoded)
        } else {
            videos = (try? CmsParser.parseListing(raw).videos) ?? []
        }
        return CmsListing(
            page: page,
            pageCount: videos.isEmpty ? page : page + 1,
            videos: videos,
            sourceFiltered: !filters.isEmpty
        )
    }

    private func fetchApp3QDetail(
        site: CmsSite,
        config: AppGetConfig,
        fallback: CmsVideo
    ) async throws -> CmsVideo {
        let url = "\(config.origin)/api.php/web/vod/get_detail?vod_id=\(Self.queryEncode(fallback.id))"
        let raw = try await performRequest(
            url: url,
            method: "GET",
            body: nil,
            headers: Self.buildHeaders(site: site, config: config, encryptedTimestamp: false)
        )
        guard let decoded = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv) else {
            return fallback
        }
        return Self.parseDetailVideo(from: decoded, fallback: fallback, config: config)
    }

    // MARK: - Envelope & JSON Decoding

    private func postAppGetJson(
        url: String,
        form: [String: String],
        site: CmsSite,
        config: AppGetConfig
    ) async throws -> [String: Any] {
        var headers = Self.buildHeaders(site: site, config: config, encryptedTimestamp: true)
        headers["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
        let encodedBody = form
            .sorted(by: { $0.key < $1.key })
            .map { "\(Self.queryEncode($0.key))=\(Self.queryEncode($0.value))" }
            .joined(separator: "&")
        let raw = try await performRequest(
            url: url,
            method: "POST",
            body: encodedBody.data(using: .utf8),
            headers: headers
        )
        guard let decoded = Self.decodeResponseEnvelope(raw, key: config.dataKey, iv: config.dataIv) else {
            throw MarcoError.invalidFormat("AppGet 响应解码失败")
        }
        return decoded
    }

    /// Decodes a GetApp / Qiji / App3Q JSON or AES-encrypted response payload into a dictionary.
    public static func decodeResponseEnvelope(
        _ rawText: String,
        key: String,
        iv: String
    ) -> [String: Any]? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let cleaned = ConfigDecoder.stripJsonComments(trimmed)
            guard let data = cleaned.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data)
            else { return nil }

            if let arr = obj as? [Any] {
                return ["list": arr]
            }
            guard let dict = obj as? [String: Any] else { return nil }
            if let dataField = dict["data"] {
                if let innerDict = dataField as? [String: Any] {
                    return innerDict
                }
                if let innerArr = dataField as? [Any] {
                    return ["list": innerArr]
                }
                if let dataStr = dataField as? String {
                    let innerTrim = dataStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if innerTrim.hasPrefix("{") || innerTrim.hasPrefix("[") {
                        if let d = innerTrim.data(using: .utf8),
                           let parsed = try? JSONSerialization.jsonObject(with: d)
                        {
                            if let parsedDict = parsed as? [String: Any] { return parsedDict }
                            if let parsedArr = parsed as? [Any] { return ["list": parsedArr] }
                        }
                    } else if !key.isEmpty,
                              let decrypted = aesCbcDecryptBase64(innerTrim, key: key, iv: iv),
                              let decData = decrypted.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
                              let parsed = try? JSONSerialization.jsonObject(with: decData)
                    {
                        if let parsedDict = parsed as? [String: Any] { return parsedDict }
                        if let parsedArr = parsed as? [Any] { return ["list": parsedArr] }
                    }
                }
            }
            return dict
        }

        // Raw encrypted string body without outer JSON wrapper
        if !key.isEmpty,
           let decrypted = aesCbcDecryptBase64(trimmed, key: key, iv: iv),
           let decData = decrypted.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: decData)
        {
            if let parsedDict = parsed as? [String: Any] { return parsedDict }
            if let parsedArr = parsed as? [Any] { return ["list": parsedArr] }
        }
        return nil
    }

    private static func parseCategoriesAndFilters(
        from payload: [String: Any]
    ) -> ([CmsCategory], [String: [CmsFilterGroup]]) {
        let typeList: [[String: Any]] = {
            for key in ["type_list", "typelist", "class", "classes", "categories", "types"] {
                if let arr = payload[key] as? [[String: Any]], !arr.isEmpty {
                    return arr
                }
            }
            return []
        }()

        var categories: [CmsCategory] = []
        var filters: [String: [CmsFilterGroup]] = [:]
        var seen = Set<String>()

        for item in typeList {
            let cid = str(item["type_id"] ?? item["id"] ?? item["type"])
            let name = str(item["type_name"] ?? item["name"] ?? item["title"])
            guard !cid.isEmpty, !name.isEmpty, seen.insert(cid).inserted else { continue }
            categories.append(CmsCategory(id: cid, name: name))

            if let filterList = item["filter_type_list"] as? [[String: Any]] {
                var groups: [CmsFilterGroup] = []
                for fg in filterList {
                    let key = str(fg["name"] ?? fg["key"])
                    guard !key.isEmpty else { continue }
                    let label: String = {
                        switch key.lowercased() {
                        case "class": return "类型"
                        case "area": return "地区"
                        case "lang": return "语言"
                        case "year": return "年份"
                        case "sort", "by": return "排序"
                        default: return key
                        }
                    }()
                    if let vals = fg["list"] as? [Any] {
                        var opts = [CmsFilterOption(name: "全部", value: "")]
                        for v in vals {
                            let s = str(v)
                            if !s.isEmpty && s != "全部" {
                                opts.append(CmsFilterOption(name: s, value: s))
                            }
                        }
                        if opts.count > 1 {
                            groups.append(CmsFilterGroup(key: key, name: label, options: opts))
                        }
                    }
                }
                if !groups.isEmpty {
                    filters[cid] = groups
                }
            } else if let extObj = item["type_extend"] as? [String: Any] {
                var groups: [CmsFilterGroup] = []
                for (k, label) in [("class", "类型"), ("area", "地区"), ("lang", "语言"), ("year", "年份"), ("sort", "排序")] {
                    let rawVals = str(extObj[k])
                    guard !rawVals.isEmpty else { continue }
                    var opts = [CmsFilterOption(name: "全部", value: "")]
                    for p in rawVals.components(separatedBy: ",") {
                        let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty && t != "全部" {
                            opts.append(CmsFilterOption(name: t, value: t))
                        }
                    }
                    if opts.count > 1 {
                        groups.append(CmsFilterGroup(key: k, name: label, options: opts))
                    }
                }
                if !groups.isEmpty {
                    filters[cid] = groups
                }
            }
        }
        return (categories, filters)
    }

    private static func parseVideos(from payload: [String: Any]) -> [CmsVideo] {
        var rawItems: [[String: Any]] = []
        for key in ["recommend_list", "search_list", "vod_list", "list", "videos", "items", "banner_list"] {
            if let arr = payload[key] as? [[String: Any]], !arr.isEmpty {
                rawItems.append(contentsOf: arr)
            }
        }
        if rawItems.isEmpty, let sections = payload["type_list"] as? [[String: Any]] {
            for sec in sections {
                for key in ["recommend_list", "vod_list", "list"] {
                    if let arr = sec[key] as? [[String: Any]] {
                        rawItems.append(contentsOf: arr)
                    }
                }
            }
        }

        var videos: [CmsVideo] = []
        var seen = Set<String>()
        for item in rawItems {
            let vid = str(item["vod_id"] ?? item["id"])
            let title = str(item["vod_name"] ?? item["name"] ?? item["title"])
            guard !vid.isEmpty, !title.isEmpty, seen.insert(vid).inserted else { continue }
            let pic = CmsParser.cleanPosterUrl(str(item["vod_pic"] ?? item["pic"] ?? item["cover"]))
            let remarks = str(item["vod_remarks"] ?? item["remarks"] ?? item["note"])
            let year = str(item["vod_year"] ?? item["year"])
            let area = str(item["vod_area"] ?? item["area"])
            let actor = str(item["vod_actor"] ?? item["actor"])
            let director = str(item["vod_director"] ?? item["director"])
            let desc = CmsParser.cleanHtml(str(item["vod_content"] ?? item["vod_blurb"] ?? item["desc"]))
            videos.append(
                CmsVideo(
                    id: vid,
                    title: title,
                    poster: pic,
                    remarks: remarks,
                    year: year,
                    area: area,
                    actor: actor,
                    director: director,
                    description: desc
                )
            )
        }
        return videos
    }

    private static func parseDetailVideo(
        from payload: [String: Any],
        fallback: CmsVideo,
        config: AppGetConfig
    ) -> CmsVideo {
        let vod = (payload["vod"] as? [String: Any])
            ?? (payload["vod_info"] as? [String: Any])
            ?? payload

        let vid = str(vod["vod_id"] ?? vod["id"]).isEmpty ? fallback.id : str(vod["vod_id"] ?? vod["id"])
        let title = str(vod["vod_name"] ?? vod["name"]).isEmpty ? fallback.title : str(vod["vod_name"] ?? vod["name"])
        let rawPic = CmsParser.cleanPosterUrl(str(vod["vod_pic"] ?? vod["pic"]))
        let poster = rawPic.isEmpty ? fallback.poster : rawPic
        let remarks = str(vod["vod_remarks"]).isEmpty ? fallback.remarks : str(vod["vod_remarks"])
        let year = str(vod["vod_year"]).isEmpty ? fallback.year : str(vod["vod_year"])
        let area = str(vod["vod_area"]).isEmpty ? fallback.area : str(vod["vod_area"])
        let actor = str(vod["vod_actor"]).isEmpty ? fallback.actor : str(vod["vod_actor"])
        let director = str(vod["vod_director"]).isEmpty ? fallback.director : str(vod["vod_director"])
        let desc = CmsParser.cleanHtml(str(vod["vod_content"] ?? vod["vod_blurb"]))
        let finalDesc = desc.isEmpty ? fallback.description : desc

        var lines: [CmsLine] = []
        let playList = (payload["vod_play_list"] as? [[String: Any]])
            ?? (vod["vod_play_list"] as? [[String: Any]])
            ?? []

        for (i, group) in playList.enumerated() {
            let playerInfo = (group["player_info"] as? [String: Any]) ?? [:]
            let showName = str(playerInfo["show"] ?? group["show"] ?? group["name"] ?? playerInfo["from"] ?? group["from"])
            let lineName = showName.isEmpty ? "线路 \(i + 1)" : showName
            let lineFlag = str(playerInfo["from"] ?? group["from"] ?? lineName)
            let lineParseApi = str(playerInfo["parse"] ?? playerInfo["parse_api"] ?? group["parse_api"] ?? config.parseApi)
            let lineToken = str(playerInfo["token"] ?? group["token"] ?? config.token)

            var episodes: [CmsEpisode] = []
            if let urls = (group["urls"] as? [[String: Any]]) ?? (group["url_list"] as? [[String: Any]]) {
                for (idx, u) in urls.enumerated() {
                    let epName = str(u["name"] ?? u["title"] ?? u["key"])
                    let rawUrl = str(u["url"] ?? u["play_url"])
                    guard !rawUrl.isEmpty else { continue }
                    let epParseApi = str(u["parse_api_url"] ?? u["parse_api"]).isEmpty
                        ? lineParseApi
                        : str(u["parse_api_url"] ?? u["parse_api"])
                    let epToken = str(u["token"]).isEmpty ? lineToken : str(u["token"])
                    let epNid = str(u["nid"] ?? u["index"])
                    let finalEpUrl: String
                    if isDirectStreamUrl(rawUrl) && epParseApi.isEmpty && epToken.isEmpty {
                        finalEpUrl = rawUrl
                    } else {
                        finalEpUrl = buildAppGetPlayScheme(
                            url: rawUrl,
                            parseApi: epParseApi,
                            token: epToken,
                            flag: lineFlag,
                            nid: epNid,
                            vid: vid
                        )
                    }
                    episodes.append(
                        CmsEpisode(
                            name: epName.isEmpty ? "第\(idx + 1)集" : epName,
                            url: finalEpUrl
                        )
                    )
                }
            } else if let rawUrlStr = group["url"] as? String, !rawUrlStr.isEmpty {
                for (idx, seg) in rawUrlStr.components(separatedBy: "#").enumerated() {
                    let pair = seg.components(separatedBy: "$")
                    guard pair.count >= 2 else { continue }
                    let epName = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    let epRaw = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !epRaw.isEmpty else { continue }
                    let finalEpUrl = (isDirectStreamUrl(epRaw) && lineParseApi.isEmpty)
                        ? epRaw
                        : buildAppGetPlayScheme(url: epRaw, parseApi: lineParseApi, token: lineToken, flag: lineFlag, nid: "\(idx + 1)", vid: vid)
                    episodes.append(CmsEpisode(name: epName.isEmpty ? "第\(idx + 1)集" : epName, url: finalEpUrl))
                }
            }
            if !episodes.isEmpty {
                lines.append(CmsLine(name: lineName, episodes: episodes))
            }
        }

        // Fallback to classic `vod_play_from` + `vod_play_url` strings
        if lines.isEmpty {
            let playFrom = str(vod["vod_play_from"])
            let playUrl = str(vod["vod_play_url"])
            if !playUrl.isEmpty {
                let froms = playFrom.components(separatedBy: "$$$")
                let groups = playUrl.components(separatedBy: "$$$")
                for (i, groupStr) in groups.enumerated() {
                    let lineName = i < froms.count && !froms[i].isEmpty ? froms[i] : "线路 \(i + 1)"
                    var eps: [CmsEpisode] = []
                    for (idx, seg) in groupStr.components(separatedBy: "#").enumerated() {
                        let pair = seg.components(separatedBy: "$")
                        let epName = pair.count >= 2 ? pair[0].trimmingCharacters(in: .whitespacesAndNewlines) : "第\(idx + 1)集"
                        let epRaw = (pair.count >= 2 ? pair[1] : pair[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !epRaw.isEmpty else { continue }
                        let finalEpUrl = isDirectStreamUrl(epRaw)
                            ? epRaw
                            : buildAppGetPlayScheme(url: epRaw, parseApi: config.parseApi, token: config.token, flag: lineName, nid: "\(idx + 1)", vid: vid)
                        eps.append(CmsEpisode(name: epName.isEmpty ? "第\(idx + 1)集" : epName, url: finalEpUrl))
                    }
                    if !eps.isEmpty {
                        lines.append(CmsLine(name: lineName, episodes: eps))
                    }
                }
            }
        }

        return CmsVideo(
            id: vid,
            title: title,
            poster: poster,
            remarks: remarks,
            year: year,
            area: area,
            actor: actor,
            director: director,
            description: finalDesc,
            tag: fallback.tag,
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    private static func buildAppGetPlayScheme(
        url: String,
        parseApi: String,
        token: String,
        flag: String,
        nid: String,
        vid: String
    ) -> String {
        var comps = URLComponents()
        comps.scheme = "mmappget"
        comps.host = "play"
        var items = [URLQueryItem(name: "url", value: url)]
        if !parseApi.isEmpty { items.append(URLQueryItem(name: "parse_api", value: parseApi)) }
        if !token.isEmpty { items.append(URLQueryItem(name: "token", value: token)) }
        if !flag.isEmpty { items.append(URLQueryItem(name: "flag", value: flag)) }
        if !nid.isEmpty { items.append(URLQueryItem(name: "nid", value: nid)) }
        if !vid.isEmpty { items.append(URLQueryItem(name: "vid", value: vid)) }
        comps.queryItems = items
        return comps.url?.absoluteString ?? url
    }

    private static func extractStreamFromPlayObject(
        _ obj: [String: Any],
        baseHeaders: [String: String]
    ) -> (url: String, headers: [String: String])? {
        var mergedHeaders = baseHeaders
        func absorbHeaders(_ raw: Any?) {
            if let dict = raw as? [String: Any] {
                for (k, v) in dict where !(v is NSNull) {
                    let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { mergedHeaders[k] = s }
                }
            } else if let s = raw as? String,
                      let d = s.data(using: .utf8),
                      let dict = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            {
                absorbHeaders(dict)
            }
        }

        absorbHeaders(obj["header"] ?? obj["headers"])

        // `json` field may hold a nested JSON string from upstream parser
        if let nestedStr = obj["json"] as? String {
            let trim = nestedStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trim.hasPrefix("{"),
               let d = trim.data(using: .utf8),
               let nestedObj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            {
                if let nested = extractStreamFromPlayObject(nestedObj, baseHeaders: mergedHeaders) {
                    return nested
                }
            }
        } else if let nestedObj = obj["json"] as? [String: Any] {
            if let nested = extractStreamFromPlayObject(nestedObj, baseHeaders: mergedHeaders) {
                return nested
            }
        }

        for k in ["url", "play_url", "playUrl", "stream_url", "src"] {
            let candidate = str(obj[k])
            let lower = candidate.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                return (candidate, mergedHeaders)
            }
        }
        return nil
    }

    // MARK: - HTTP Transport (strictly via `session.marcoData`)

    private func performRequest(
        url urlString: String,
        method: String,
        body: Data?,
        headers: [String: String]
    ) async throws -> String {
        if let customRequestFetcher = customRequestFetcher {
            return try await customRequestFetcher(urlString, method, body, headers)
        }
        guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的 AppGet 请求地址：\(urlString)")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.defaultOkHttpUa, forHTTPHeaderField: "User-Agent")
        }
        let (data, http, _) = try await httpClient.send(
            request,
            retryUaFallback: true
        )
        if !(200...299).contains(http.statusCode) {
            throw MarcoError.networkFailure("HTTP \(http.statusCode)")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        return ConfigDecoder.decodeText(ConfigDecoder.gunzipIfNeeded(data), contentType: contentType)
    }

    private func makeJarBytesFetcher() -> CspBytesFetcher {
        return { [weak self] urlStr, headers in
            guard let self = self else { throw MarcoError.cancelled }
            if let custom = self.customJarBytesFetcher {
                return try await custom(urlStr, headers)
            }
            guard let parsed = URL(string: CmsParser.normalizeUrl(urlStr)),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else {
                throw MarcoError.invalidFormat("无效的插件地址：\(urlStr)")
            }
            var request = URLRequest(url: parsed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            request.httpMethod = "GET"
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
            let (data, http, _) = try await self.httpClient.send(
                request,
                retryUaFallback: true
            )
            if !(200...299).contains(http.statusCode) {
                throw MarcoError.networkFailure("HTTP \(http.statusCode)")
            }
            return data
        }
    }

    // MARK: - Helpers

    private static func buildHeaders(
        site: CmsSite,
        config: AppGetConfig,
        encryptedTimestamp: Bool
    ) -> [String: String] {
        var headers = site.headers
        let ua = config.ua.isEmpty ? (site.ua.isEmpty ? defaultOkHttpUa : site.ua) : config.ua
        headers["User-Agent"] = headers["User-Agent"] ?? ua
        if encryptedTimestamp {
            let ts = "\(Int(Date().timeIntervalSince1970))"
            let deviceHash = Insecure.MD5.hash(data: Data((site.sourceKey + config.origin).utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            headers["app-user-device-id"] = deviceHash
            headers["app-version-code"] = "140"
            headers["app-ui-mode"] = "light"
            headers["app-api-verify-time"] = ts
            if !config.dataKey.isEmpty,
               let sign = aesCbcEncryptBase64(ts, key: config.dataKey, iv: config.dataIv)
            {
                headers["app-api-verify-sign"] = sign
            }
        }
        return headers
    }

    private static func playHeaders(site: CmsSite, config: AppGetConfig) -> [String: String] {
        var headers = site.headers
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = config.ua.isEmpty ? (site.ua.isEmpty ? defaultOkHttpUa : site.ua) : config.ua
        }
        return headers
    }

    private static func siteScopeKey(_ site: CmsSite) -> String {
        "\(site.subscriptionId)|\(site.sourceKey)|\(site.api)|\(site.ext)|\(site.pluginReference)"
    }

    private static func cleanBaseOrigin(_ raw: String) -> String {
        guard let url = URL(string: CmsParser.normalizeUrl(raw)),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    private static func inferFlavor(from urlStr: String, fallback: ApiFlavor) -> ApiFlavor {
        let lower = urlStr.lowercased()
        if lower.contains("qijiappapi") { return .qiji }
        if lower.contains("getappapi") { return .getApp }
        if lower.contains("/api.php/web/") { return .app3q }
        return fallback
    }

    private static func isDirectStreamUrl(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        let pathOnly = (lower.components(separatedBy: "#").first ?? lower)
            .components(separatedBy: "?").first ?? lower
        let exts = [".m3u8", ".m3u", ".mp4", ".flv", ".mkv", ".ts", ".webm", ".mpd", ".mov", ".avi"]
        return exts.contains { pathOnly.hasSuffix($0) }
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func queryEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
