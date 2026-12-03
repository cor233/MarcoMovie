// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

public typealias CspTextFetcher = @Sendable (_ url: String, _ headers: [String: String]) async throws -> String
public typealias CspBytesFetcher = @Sendable (_ url: String, _ headers: [String: String]) async throws -> Data

/// Declarative data-only rule engine for TVBox `csp_XBPQ*`, `csp_XYQ*` (`XYQHiker`/`XYQBiu`),
/// `csp_XPath*`, `csp_XBiubiu*`, and `csp_Hiker*` subscription sources. Evaluates HTML/JSON
/// extraction templates from `site.ext` or embedded JAR `assets/` without executing third-party
/// code or bypassing verification challenges.
public final class CspRuleEngines: @unchecked Sendable {
    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    private static let mobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static let maxCacheEntries = 64
    private static let cacheLock = NSLock()
    private static var ruleCache: [String: [String: Any]] = [:]
    private static var cacheOrder: [String] = []

    // MARK: - Site Classifiers

    public static func isXbpqSite(_ site: CmsSite) -> Bool {
        let allowed: Set<String> = [
            "csp_xbpq", "csp_xbpqguard",
            "csp_xbpqfilter", "csp_xbpqfilterguard",
        ]
        return CmsSite.cspVariantCandidates(site.api).contains { allowed.contains($0) }
    }

    public static func isXyqSite(_ site: CmsSite) -> Bool {
        let allowed: Set<String> = [
            "csp_xyq", "csp_xyqguard",
            "csp_xyqhiker", "csp_xyqhikerguard",
            "csp_xyqbiu", "csp_xyqbiuguard",
        ]
        return CmsSite.cspVariantCandidates(site.api).contains { allowed.contains($0) }
    }

    public static func isXpathSite(_ site: CmsSite) -> Bool {
        let allowed: Set<String> = [
            "csp_xpath", "csp_xpathguard",
            "csp_xpathfilter", "csp_xpathfilterguard",
            "csp_xpathmac", "csp_xpathmacguard",
            "csp_xpathmacfilter", "csp_xpathmacfilterguard",
        ]
        return CmsSite.cspVariantCandidates(site.api).contains { allowed.contains($0) }
    }

    public static func isXbiubiuSite(_ site: CmsSite) -> Bool {
        let allowed: Set<String> = [
            "csp_xbiubiu", "csp_biubiu",
            "csp_xbiubiuguard", "csp_biubiuguard",
            "csp_xbiubiu2", "csp_xbiubiu2guard",
            "csp_biubiu2", "csp_biubiu2guard",
        ]
        return CmsSite.cspVariantCandidates(site.api).contains { allowed.contains($0) }
    }

    public static func isHikerSite(_ site: CmsSite) -> Bool {
        let allowed: Set<String> = ["csp_hiker", "csp_hikerguard"]
        return CmsSite.cspVariantCandidates(site.api).contains { allowed.contains($0) }
    }

    public static func supports(_ site: CmsSite) -> Bool {
        let hasExt = !site.ext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasPlugin = !site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasExt || hasPlugin else { return false }
        return isXbpqSite(site)
            || isXyqSite(site)
            || isXpathSite(site)
            || isXbiubiuSite(site)
            || isHikerSite(site)
    }

    public static func clearCacheForTesting() {
        cacheLock.lock()
        ruleCache.removeAll()
        cacheOrder.removeAll()
        cacheLock.unlock()
    }

    /// Strips UTF-8 BOM, `//` and `/* ... */` comments, and trailing commas outside string
    /// literals, which are commonplace in community XBPQ / XYQ / XPath / XBiubiu / Hiker rules.
    public static func parseLenientJsonObject(_ raw: String) throws -> [String: Any] {
        let strippedBom = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        let trimmed = strippedBom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MarcoError.invalidFormat("规则内容为空")
        }
        if let directData = trimmed.data(using: .utf8),
           let direct = try? JSONSerialization.jsonObject(with: directData, options: [.fragmentsAllowed]) as? [String: Any]
        {
            return direct
        }
        let cleaned = ConfigDecoder.stripJsonComments(trimmed)
        guard !cleaned.isEmpty,
              let data = cleaned.data(using: .utf8),
              let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any]
        else {
            throw MarcoError.invalidFormat("规则格式不是有效的 JSON 对象")
        }
        return decoded
    }

    // MARK: - Deterministic SHA-256 LRU Rule Cache

    private static func cacheKey(for site: CmsSite) -> String {
        let material = "\(site.subscriptionId)|\(site.sourceKey)|\(site.isEffectivelyPrivate)|\(site.api.lowercased())|\(site.ext)|\(site.pluginReference)"
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func cachedRule(forKey key: String) -> [String: Any]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let value = ruleCache[key] else { return nil }
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
            cacheOrder.append(key)
        }
        return value
    }

    private static func storeCachedRule(_ rule: [String: Any], forKey key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        } else {
            while cacheOrder.count >= maxCacheEntries {
                let oldest = cacheOrder.removeFirst()
                ruleCache.removeValue(forKey: oldest)
            }
        }
        ruleCache[key] = rule
        cacheOrder.append(key)
    }

    private static func looksLikeJarAssetExt(_ ext: String) -> Bool {
        if ext.isEmpty { return true }
        let lower = ext.lowercased()
        if lower.hasPrefix("assets://")
            || lower.hasPrefix("clan://")
            || lower.hasPrefix("file://")
            || ext.hasPrefix("./")
        {
            return true
        }
        if !ext.hasPrefix("{")
            && !lower.hasPrefix("http://")
            && !lower.hasPrefix("https://")
            && !lower.hasPrefix("base64://")
            && (lower.hasSuffix(".json") || lower.contains(".json?"))
        {
            return true
        }
        return false
    }

    private static func loadRuleFromJarAsset(
        site: CmsSite,
        extHint: String,
        jarBytesFetcher: CspBytesFetcher?
    ) async -> [String: Any]? {
        guard let bytesFetcher = jarBytesFetcher else { return nil }
        let pluginRef = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pluginRef.isEmpty else { return nil }
        guard let fetched = try? await JarDexAnalyzer.fetchJarBytes(
            reference: pluginRef,
            headers: site.headers,
            fetcher: bytesFetcher
        ) else {
            return nil
        }
        guard let ruleText = JarDexAnalyzer.extractRuleAsset(
            jarData: fetched.data,
            api: site.api,
            siteKey: site.sourceKey,
            siteName: site.name,
            extHint: extHint
        ) else {
            return nil
        }
        return try? parseLenientJsonObject(ruleText)
    }

    private static func loadRule(
        site rawSite: CmsSite,
        fetchText: CspTextFetcher,
        jarBytesFetcher: CspBytesFetcher? = nil
    ) async throws -> [String: Any] {
        let site = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: rawSite)
        let key = cacheKey(for: site)
        if let cached = cachedRule(forKey: key) {
            return cached
        }

        func fetchTextOrVirtual(_ url: String, _ headers: [String: String]) async throws -> String {
            if !site.isEffectivelyPrivate,
               let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: url)
            {
                return ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
            }
            return try await fetchText(url, headers)
        }

        let ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        var loaded: [String: Any]?

        if !site.isEffectivelyPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: ext)
        {
            let text = ConfigDecoder.decodeText(virtual.data, contentType: virtual.contentType)
            if let parsed = try? parseLenientJsonObject(text) {
                loaded = parsed
            }
        }

        if loaded == nil && looksLikeJarAssetExt(ext) {
            if let fromJar = await loadRuleFromJarAsset(site: site, extHint: ext, jarBytesFetcher: jarBytesFetcher) {
                loaded = fromJar
            }
        }

        if loaded == nil && !ext.isEmpty {
            if ext.hasPrefix("{") {
                let parsed = try parseLenientJsonObject(ext)
                let remoteUrl = firstString(parsed, keys: ["url", "rule", "json"])
                let lowerRemote = remoteUrl.lowercased()
                let isVirtualRemote = !site.isEffectivelyPrivate
                    && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(remoteUrl)
                let hasInlineRuleKeys = parsed["分类url"] != nil
                    || parsed["分类链接"] != nil
                    || parsed["cateUrl"] != nil
                    || parsed["fenlei"] != nil
                    || parsed["jiequshuzuqian"] != nil
                    || parsed["zhuyejiequshuzuqian"] != nil
                    || parsed["数组"] != nil
                    || parsed["列表数组规则"] != nil
                    || parsed["首页片单列表数组规则"] != nil
                    || parsed["分类列表数组规则"] != nil
                    || parsed["homeVodNode"] != nil
                    || parsed["find_rule"] != nil
                    || parsed["class_name"] != nil
                if (lowerRemote.hasPrefix("http://") || lowerRemote.hasPrefix("https://") || isVirtualRemote)
                    && parsed.count <= 3
                    && !hasInlineRuleKeys
                {
                    if let remoteRaw = try? await fetchTextOrVirtual(remoteUrl, site.headers),
                       var merged = try? parseLenientJsonObject(remoteRaw)
                    {
                        for (k, v) in parsed { merged[k] = v }
                        loaded = merged
                    } else if let fromJar = await loadRuleFromJarAsset(site: site, extHint: remoteUrl, jarBytesFetcher: jarBytesFetcher) {
                        var merged = fromJar
                        for (k, v) in parsed { merged[k] = v }
                        loaded = merged
                    } else {
                        let remoteRaw = try await fetchTextOrVirtual(remoteUrl, site.headers)
                        var merged = try parseLenientJsonObject(remoteRaw)
                        for (k, v) in parsed { merged[k] = v }
                        loaded = merged
                    }
                } else {
                    loaded = parsed
                }
            } else if ext.lowercased().hasPrefix("http://") || ext.lowercased().hasPrefix("https://") {
                do {
                    let remoteRaw = try await fetchTextOrVirtual(ext, site.headers)
                    loaded = try parseLenientJsonObject(remoteRaw)
                } catch {
                    if let fromJar = await loadRuleFromJarAsset(site: site, extHint: ext, jarBytesFetcher: jarBytesFetcher) {
                        loaded = fromJar
                    } else {
                        throw error
                    }
                }
            } else {
                var b64Raw = ext
                if b64Raw.lowercased().hasPrefix("base64://") {
                    b64Raw = String(b64Raw.dropFirst("base64://".count))
                }
                if let data = decodeBase64Flexible(b64Raw) {
                    let decoded = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
                    if decoded.hasPrefix("{") {
                        loaded = try parseLenientJsonObject(decoded)
                    } else if decoded.lowercased().hasPrefix("http://")
                        || decoded.lowercased().hasPrefix("https://")
                        || (!site.isEffectivelyPrivate && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(decoded))
                    {
                        let remoteRaw = try await fetchTextOrVirtual(decoded, site.headers)
                        loaded = try parseLenientJsonObject(remoteRaw)
                    }
                }
            }
        }

        if loaded == nil {
            loaded = await loadRuleFromJarAsset(site: site, extHint: ext, jarBytesFetcher: jarBytesFetcher)
        }

        guard let rule = loaded else {
            throw MarcoError.invalidFormat(ext.isEmpty ? "缺少规则扩展配置" : "无法解析规则扩展配置")
        }

        storeCachedRule(rule, forKey: key)
        return rule
    }

    private enum RuleFamily {
        case xbpq
        case xyq
        case xpath
        case xbiubiu
        case hiker
    }

    private static func resolveRuleFamily(site: CmsSite, rule: [String: Any]) -> RuleFamily? {
        if isXbpqSite(site) { return .xbpq }
        if isXyqSite(site) { return .xyq }
        if isXpathSite(site) { return .xpath }
        if isXbiubiuSite(site) { return .xbiubiu }
        if isHikerSite(site) { return .hiker }

        // Infer family from rule JSON keys for dynamic JAR-asset fallback
        if rule["homeVodNode"] != nil || rule["cateNode"] != nil || rule["dtUrlNode"] != nil || rule["cateManual"] != nil {
            return .xpath
        }
        if rule["列表数组规则"] != nil || rule["分类列表数组规则"] != nil || rule["首页片单列表数组规则"] != nil
            || rule["分类链接"] != nil || rule["片单标题"] != nil
        {
            return .xyq
        }
        if rule["jiequshuzuqian"] != nil || rule["zhuyejiequshuzuqian"] != nil || rule["fenlei"] != nil || rule["bfjiequshuzuqian"] != nil {
            return .xbiubiu
        }
        if rule["find_rule"] != nil || rule["sdetail_find_rule"] != nil || rule["class_name"] != nil {
            return .hiker
        }
        if rule["数组"] != nil || rule["分类url"] != nil || rule["主页url"] != nil || rule["分类"] != nil {
            return .xbpq
        }
        return nil
    }

    // MARK: - Public CMS Operations

    public static func homeContent(
        site: CmsSite,
        jarBytesFetcher: CspBytesFetcher? = nil,
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let rule = try await loadRule(site: site, fetchText: fetchText, jarBytesFetcher: jarBytesFetcher)
        return try await homeContent(site: site, preloadedRule: rule, fetchText: fetchText)
    }

    public static func homeContent(
        site: CmsSite,
        preloadedRule rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        switch resolveRuleFamily(site: site, rule: rule) {
        case .xbpq:
            return try await xbpqHome(site: site, rule: rule, fetchText: fetchText)
        case .xyq:
            return try await xyqHome(site: site, rule: rule, fetchText: fetchText)
        case .xpath:
            return try await xpathHome(site: site, rule: rule, fetchText: fetchText)
        case .xbiubiu:
            return try await xbiubiuHome(site: site, rule: rule, fetchText: fetchText)
        case .hiker:
            return try await hikerHome(site: site, rule: rule, fetchText: fetchText)
        case nil:
            throw MarcoError.unsupportedSite("不支持的规则类型: \(site.api)")
        }
    }

    public static func categoryContent(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        jarBytesFetcher: CspBytesFetcher? = nil,
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let rule = try await loadRule(site: site, fetchText: fetchText, jarBytesFetcher: jarBytesFetcher)
        return try await categoryContent(
            site: site,
            preloadedRule: rule,
            categoryId: categoryId,
            page: page,
            filters: filters,
            fetchText: fetchText
        )
    }

    public static func categoryContent(
        site: CmsSite,
        preloadedRule rule: [String: Any],
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        switch resolveRuleFamily(site: site, rule: rule) {
        case .xbpq:
            return try await xbpqCategory(
                site: site,
                rule: rule,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: fetchText
            )
        case .xyq:
            return try await xyqCategory(
                site: site,
                rule: rule,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: fetchText
            )
        case .xpath:
            return try await xpathCategory(
                site: site,
                rule: rule,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: fetchText
            )
        case .xbiubiu:
            return try await xbiubiuCategory(
                site: site,
                rule: rule,
                categoryId: categoryId,
                page: page,
                fetchText: fetchText
            )
        case .hiker:
            return try await hikerCategory(
                site: site,
                rule: rule,
                categoryId: categoryId,
                page: page,
                filters: filters,
                fetchText: fetchText
            )
        case nil:
            return CmsListing(page: max(1, page), pageCount: 1, videos: [])
        }
    }

    public static func searchContent(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        jarBytesFetcher: CspBytesFetcher? = nil,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rule = try await loadRule(site: site, fetchText: fetchText, jarBytesFetcher: jarBytesFetcher)
        return try await searchContent(site: site, preloadedRule: rule, keyword: trimmed, page: page, fetchText: fetchText)
    }

    public static func searchContent(
        site: CmsSite,
        preloadedRule rule: [String: Any],
        keyword: String,
        page: Int = 1,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        switch resolveRuleFamily(site: site, rule: rule) {
        case .xbpq:
            return try await xbpqSearch(site: site, rule: rule, keyword: trimmed, page: page, fetchText: fetchText)
        case .xyq:
            return try await xyqSearch(site: site, rule: rule, keyword: trimmed, page: page, fetchText: fetchText)
        case .xpath:
            return try await xpathSearch(site: site, rule: rule, keyword: trimmed, page: page, fetchText: fetchText)
        case .xbiubiu:
            return try await xbiubiuSearch(site: site, rule: rule, keyword: trimmed, page: page, fetchText: fetchText)
        case .hiker:
            return try await hikerSearch(site: site, rule: rule, keyword: trimmed, page: page, fetchText: fetchText)
        case nil:
            return []
        }
    }

    public static func detailContent(
        site: CmsSite,
        video: CmsVideo,
        jarBytesFetcher: CspBytesFetcher? = nil,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let rule = try await loadRule(site: site, fetchText: fetchText, jarBytesFetcher: jarBytesFetcher)
        return try await detailContent(site: site, preloadedRule: rule, video: video, fetchText: fetchText)
    }

    public static func detailContent(
        site: CmsSite,
        preloadedRule rule: [String: Any],
        video: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        switch resolveRuleFamily(site: site, rule: rule) {
        case .xbpq:
            return try await xbpqDetail(site: site, rule: rule, fallback: video, fetchText: fetchText)
        case .xyq:
            return try await xyqDetail(site: site, rule: rule, fallback: video, fetchText: fetchText)
        case .xpath:
            return try await xpathDetail(site: site, rule: rule, fallback: video, fetchText: fetchText)
        case .xbiubiu:
            return try await xbiubiuDetail(site: site, rule: rule, fallback: video, fetchText: fetchText)
        case .hiker:
            return try await hikerDetail(site: site, rule: rule, fallback: video, fetchText: fetchText)
        case nil:
            return video
        }
    }

    public static func resolvePlayUrl(
        site: CmsSite,
        episodeUrl: String,
        jarBytesFetcher: CspBytesFetcher? = nil,
        fetchText: CspTextFetcher
    ) async throws -> (url: String, headers: [String: String]) {
        let rule = (try? await loadRule(site: site, fetchText: fetchText, jarBytesFetcher: jarBytesFetcher)) ?? [:]
        return try await resolvePlayUrl(site: site, preloadedRule: rule, episodeUrl: episodeUrl, fetchText: fetchText)
    }

    public static func resolvePlayUrl(
        site: CmsSite,
        preloadedRule rule: [String: Any],
        episodeUrl: String,
        fetchText: CspTextFetcher
    ) async throws -> (url: String, headers: [String: String]) {
        let rawEpisode = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let directPlayPrefix = firstString(rule, keys: ["直接播放链接加前缀"])
        let directPlaySuffix = firstString(rule, keys: ["直接播放链接加后缀"])
        let targetUrl = resolveHref(
            baseOrigin: origin,
            raw: rawEpisode,
            prefix: firstString(rule, keys: ["链接是否直接播放"]) == "1" ? directPlayPrefix : "",
            suffix: firstString(rule, keys: ["链接是否直接播放"]) == "1" ? directPlaySuffix : ""
        )

        // Skip HTML fetch when URL is already a direct media stream.
        if isDirectStreamUrl(targetUrl) {
            return (targetUrl, headers)
        }

        let lowerTarget = targetUrl.lowercased()
        guard lowerTarget.hasPrefix("http://") || lowerTarget.hasPrefix("https://") else {
            return (rawEpisode, headers)
        }

        let html = try await fetchText(targetUrl, headers)
        try checkChallenge(html, site: site)

        let extracted = extractPlayerMediaUrl(html: html, origin: origin)
        if !extracted.isEmpty {
            return (extracted, headers)
        }

        return (targetUrl, headers)
    }

    // MARK: - Playback Stream Extraction & Challenge Detection

    private static func isDirectStreamUrl(_ url: String) -> Bool {
        guard let re = try? NSRegularExpression(
            pattern: #"^https?://[^?#]+\.(?:m3u8?|mp4|flv|mkv|webm|ts|mpd)(?:[?#]|$)"#,
            options: [.caseInsensitive]
        ) else {
            return false
        }
        return re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    private static func extractPlayerMediaUrl(html: String, origin: String) -> String {
        // 1. Standard MacCMS `player_aaaa` / `player_data` JSON block
        if let playerRegex = try? NSRegularExpression(
            pattern: #"(?:var\s+)?player_(?:aaaa|data)\s*=\s*(\{[\s\S]*?\})\s*(?:;|</script>|<)"#,
            options: [.caseInsensitive]
        ) {
            let matches = playerRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for match in matches {
                guard let r1 = Range(match.range(at: 1), in: html) else { continue }
                let jsonStr = String(html[r1])
                guard let data = jsonStr.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any]
                else {
                    continue
                }
                let rawUrl = stringVal(obj["url"])
                guard !rawUrl.isEmpty else { continue }
                var decodedUrl = rawUrl
                let encryptMode: Int = {
                    if let n = obj["encrypt"] as? NSNumber { return n.intValue }
                    if let s = obj["encrypt"] as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        return v
                    }
                    return 0
                }()
                if encryptMode == 1 {
                    decodedUrl = decodePercentOrUnescape(decodedUrl)
                } else if encryptMode == 2 {
                    if let b64 = decodeBase64Flexible(decodedUrl) {
                        let s = ConfigDecoder.decodeText(b64)
                        decodedUrl = decodePercentOrUnescape(s)
                    }
                }
                decodedUrl = decodedUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = decodedUrl.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//") {
                    return resolveHref(baseOrigin: origin, raw: decodedUrl)
                }
            }
        }

        // 2. Quoted or JSON-escaped direct stream URL (e.g. escaped slash `.m3u8` / `.mp4`)
        if let escapedRe = try? NSRegularExpression(
            pattern: #"["'](https?:\\/\\/|https?://)([^"'\s<>]+\.(?:m3u8|mp4|flv|mkv|webm|mpd)[^"'\s<>]*)["']"#,
            options: [.caseInsensitive]
        ),
           let m = escapedRe.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r1 = Range(m.range(at: 1), in: html),
           let r2 = Range(m.range(at: 2), in: html)
        {
            let combined = (String(html[r1]) + String(html[r2])).replacingOccurrences(of: "\\/", with: "/")
            return combined
        }

        // 3. Unquoted direct stream URL
        if let directRe = try? NSRegularExpression(
            pattern: #"https?://[^\s"'<>\\]+?\.(?:m3u8|mp4|flv|mkv|webm|mpd)(?:\?[^\s"'<>\\]*)?"#,
            options: [.caseInsensitive]
        ),
           let match = directRe.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r = Range(match.range, in: html)
        {
            return String(html[r]).replacingOccurrences(of: "\\/", with: "/")
        }

        // 4. Protocol-relative media URL (`//cdn.../video.m3u8`)
        if let protoRelRe = try? NSRegularExpression(
            pattern: #"["'](//[^\s"'<>\\]+?\.(?:m3u8|mp4|flv|mkv|webm|mpd)(?:\?[^\s"'<>\\]*)?)["']"#,
            options: [.caseInsensitive]
        ),
           let m = protoRelRe.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r1 = Range(m.range(at: 1), in: html)
        {
            return resolveHref(baseOrigin: origin, raw: String(html[r1]))
        }

        return ""
    }

    private static func checkChallenge(_ html: String, site: CmsSite) throws {
        guard !html.isEmpty else { return }
        let challengePattern =
            #"(?:SafeLineChallenge|__cdn_pow|sl-challenge-jwt|Checking your browser|challenges\.cloudflare\.com|<title>\s*Just a moment\.\.\.\s*</title>|cf-turnstile|系统安全验证|正在验证您的浏览器|人机验证|verify you are human|请完成滑块验证)"#
        let inputPattern = #"<input[^>]+(?:name|id)=["']?(?:verify|validate|captcha)"#
        if matchesRegex(html, pattern: challengePattern) || matchesRegex(html, pattern: inputPattern) {
            throw SourceVerificationError.required(
                siteKey: site.key,
                siteName: site.name,
                message: "该站点启用了人机验证，请稍后重试或切换其他片源"
            )
        }
    }

    private static func validateRuleDetailHtml(_ html: String, site: CmsSite) throws {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MarcoError.invalidFormat("规则详情页内容为空")
        }
        try checkChallenge(trimmed, site: site)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data),
               decoded is [String: Any] || decoded is [Any]
            {
                throw MarcoError.invalidFormat("规则详情页返回了 JSON 错误而非 HTML 页面")
            }
        }
        if !matchesRegex(trimmed, pattern: #"<[a-zA-Z!/?][^>]*>"#, caseInsensitive: false) {
            throw MarcoError.invalidFormat("规则详情页未返回有效的 HTML 内容")
        }
        let errorTitlePattern =
            #"<title[^>]*>\s*(?:(?:403|404|500|502|503|504)\b|[^<]*(?:bad\s+gateway|service\s+(?:temporarily\s+)?unavailable|internal\s+server\s+error))"#
        if matchesRegex(trimmed, pattern: errorTitlePattern) {
            throw MarcoError.invalidFormat("规则详情页返回了源站错误页")
        }
    }

    // MARK: - Shared Headers, Origin, URL Expansion & Filters

    private static func headersForRule(
        site: CmsSite,
        rule: [String: Any],
        refererOrigin: String
    ) -> [String: String] {
        let siteUa = site.ua.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [String: String] = ["User-Agent": siteUa.isEmpty ? desktopUA : siteUa]
        for (k, v) in site.headers { out[k] = v }

        // Parse dictionary `headers` / `header` (JSON object or serialized JSON string)
        for hKey in ["headers", "header", "请求头字典"] {
            if let dict = rule[hKey] as? [String: Any] {
                for (k, v) in dict {
                    let hk = k.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hv = stringVal(v)
                    if !hk.isEmpty && !hv.isEmpty { out[hk] = hv }
                }
            } else if let str = rule[hKey] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("{"), let dict = try? parseLenientJsonObject(trimmed) {
                    for (k, v) in dict {
                        let hk = k.trimmingCharacters(in: .whitespacesAndNewlines)
                        let hv = stringVal(v)
                        if !hk.isEmpty && !hv.isEmpty { out[hk] = hv }
                    }
                }
            }
        }

        let rawUa = firstString(rule, keys: ["请求头", "请求头参数", "ua", "User-Agent", "User"])
        let lowerUa = rawUa.lowercased()
        if rawUa == "手机" || lowerUa == "mobile" || rawUa == "MOBILE_UA" {
            out["User-Agent"] = mobileUA
        } else if rawUa == "电脑" || lowerUa == "pc" || rawUa == "PC_UA" {
            out["User-Agent"] = desktopUA
        } else if rawUa.hasPrefix("{"), let dict = try? parseLenientJsonObject(rawUa) {
            for (k, v) in dict {
                let hk = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let hv = stringVal(v)
                if !hk.isEmpty && !hv.isEmpty { out[hk] = hv }
            }
        } else if rawUa.contains("#") {
            for part in rawUa.components(separatedBy: "#") {
                if let sep = part.firstIndex(of: "$") {
                    let hk = String(part[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let hv = String(part[part.index(after: sep)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !hk.isEmpty && !hv.isEmpty { out[hk] = hv }
                }
            }
        } else if rawUa.hasPrefix("Mozilla/") || rawUa.hasPrefix("okhttp/") || rawUa.hasPrefix("Dalvik/") {
            out["User-Agent"] = rawUa
        }

        if refererOrigin.lowercased().hasPrefix("http"),
           out.keys.allSatisfy({ $0.lowercased() != "referer" })
        {
            out["Referer"] = refererOrigin.hasSuffix("/") ? refererOrigin : "\(refererOrigin)/"
        }
        return out
    }

    private static func originOf(_ rule: [String: Any]) -> String {
        let keys = [
            "主页url", "首页推荐链接", "homeUrl", "shouye",
            "分类url", "分类链接", "cateUrl", "filterUrl",
            "搜索url", "搜索链接", "searchUrl",
            "url", "class_url",
        ]
        guard let re = try? NSRegularExpression(pattern: #"^(https?://[^/?#\s\[]+)"#, options: [.caseInsensitive]) else {
            return ""
        }
        for k in keys {
            let raw = stringVal(rule[k])
            if let m = re.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
               let r = Range(m.range(at: 1), in: raw)
            {
                return String(raw[r])
            }
        }
        return ""
    }

    private static func resolveHref(
        baseOrigin: String,
        raw: String,
        prefix: String = "",
        suffix: String = ""
    ) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return "" }
        let lowerV = v.lowercased()
        if !prefix.isEmpty && !lowerV.hasPrefix("http://") && !lowerV.hasPrefix("https://") && !v.hasPrefix("//") {
            v = prefix + v
        }
        if !suffix.isEmpty && !v.hasSuffix(suffix) {
            v = v + suffix
        }
        if v.hasPrefix("//") {
            return "https:\(v)"
        }
        let lowerAfter = v.lowercased()
        if lowerAfter.hasPrefix("http://") || lowerAfter.hasPrefix("https://") {
            return v
        }
        return CmsParser.resolveUrl(base: baseOrigin, relative: v)
    }

    private static func safePic(baseOrigin: String, raw: String) -> String {
        let resolved = resolveHref(baseOrigin: baseOrigin, raw: raw)
        let cleaned = CmsParser.cleanPosterUrl(resolved)
        guard !cleaned.isEmpty else { return "" }
        return cleaned
    }

    private static func expandUrlTemplate(
        _ template: String,
        cateId: String = "",
        page: Int = 1,
        keyword: String = "",
        filters: [String: String] = [:],
        allowZeroPage: Bool = false
    ) -> String {
        var raw = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let safePage = allowZeroPage ? max(0, page) : max(1, page)

        // 1. Handle `[firstPage=...]` alternative template
        var firstPageAlt: String?
        if let fpRe = try? NSRegularExpression(pattern: #"\[firstPage=([^\]]+)\]"#),
           let fpMatch = fpRe.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
           let fullRange = Range(fpMatch.range, in: raw),
           let altRange = Range(fpMatch.range(at: 1), in: raw)
        {
            firstPageAlt = String(raw[altRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            raw.replaceSubrange(fullRange, with: "")
        }
        if (allowZeroPage ? safePage == 0 : safePage == 1), let alt = firstPageAlt, !alt.isEmpty {
            raw = alt
        }

        // 2. Strip XBPQ `;;...` suffix flags
        if let semiRange = raw.range(of: ";;") {
            raw = String(raw[..<semiRange.lowerBound])
        }

        // 3. Handle optional page-1 brackets like `[-{catePg}]`, `[/{catePg}]`, `[-{pg}]`
        if let brRe = try? NSRegularExpression(pattern: #"\[([^\[\]]*\{(?:catePg|pg)\}[^\[\]]*)\]"#) {
            let matches = brRe.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).reversed()
            for m in matches {
                guard let fullR = Range(m.range, in: raw),
                      let innerR = Range(m.range(at: 1), in: raw)
                else { continue }
                if safePage <= (allowZeroPage ? 0 : 1) {
                    raw.replaceSubrange(fullR, with: "")
                } else {
                    let expandedInner = String(raw[innerR])
                        .replacingOccurrences(of: "{catePg}", with: "\(safePage)")
                        .replacingOccurrences(of: "{pg}", with: "\(safePage)")
                    raw.replaceSubrange(fullR, with: expandedInner)
                }
            }
        }

        func filterValue(_ keys: [String]) -> String {
            for k in keys {
                if let val = filters[k]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !val.isEmpty, val != "全部"
                {
                    return val
                }
            }
            return ""
        }

        let areaVal = filterValue(["area", "地区"])
        let yearVal = filterValue(["year", "年份"])
        let byVal = filterValue(["by", "sort", "排序"])
        let classVal = filterValue(["class", "cate", "genre", "剧情", "类型"])
        let langVal = filterValue(["lang", "语言"])
        let letterVal = filterValue(["letter", "字母"])

        raw = raw
            .replacingOccurrences(of: "{cateId}", with: pathComponentEncode(cateId))
            .replacingOccurrences(of: "fyclass", with: pathComponentEncode(cateId))
            .replacingOccurrences(of: "{catePg}", with: "\(safePage)")
            .replacingOccurrences(of: "{pg}", with: "\(safePage)")
            .replacingOccurrences(of: "fypage", with: "\(safePage)")
            .replacingOccurrences(of: "{wd}", with: queryEncode(keyword))
            .replacingOccurrences(of: "**", with: queryEncode(keyword))
            .replacingOccurrences(of: "{area}", with: pathComponentEncode(areaVal))
            .replacingOccurrences(of: "fyarea", with: pathComponentEncode(areaVal))
            .replacingOccurrences(of: "{year}", with: pathComponentEncode(yearVal))
            .replacingOccurrences(of: "fyyear", with: pathComponentEncode(yearVal))
            .replacingOccurrences(of: "{by}", with: pathComponentEncode(byVal))
            .replacingOccurrences(of: "fysort", with: pathComponentEncode(byVal))
            .replacingOccurrences(of: "{class}", with: pathComponentEncode(classVal))
            .replacingOccurrences(of: "{lang}", with: pathComponentEncode(langVal))
            .replacingOccurrences(of: "{letter}", with: pathComponentEncode(letterVal))

        // Substitute any remaining custom filter keys `{key}`
        for (k, v) in filters {
            let trimmedVal = v.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = "{\(k)}"
            if raw.contains(token) {
                raw = raw.replacingOccurrences(
                    of: token,
                    with: (trimmedVal.isEmpty || trimmedVal == "全部") ? "" : pathComponentEncode(trimmedVal)
                )
            }
        }

        // Strip any remaining unexpanded `{placeholder}` tokens
        if let re = try? NSRegularExpression(pattern: #"\{[a-zA-Z0-9_]+\}"#) {
            raw = re.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "")
        }

        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasActiveFilters(_ filters: [String: String]) -> Bool {
        filters.values.contains {
            let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && t != "全部"
        }
    }

    private static func extractRuleFilters(
        _ rule: [String: Any],
        categories: [CmsCategory]
    ) -> [String: [CmsFilterGroup]] {
        var result: [String: [CmsFilterGroup]] = [:]

        // 1. Direct JSON object `筛选数据` (XBPQ) or `filter` / `filters` (XPathFilter / XPathMacFilter)
        for key in ["筛选数据", "filter", "filters"] {
            if let dict = rule[key] as? [String: Any] {
                let parsed = parseFilterDictionary(dict)
                if !parsed.isEmpty {
                    for (k, v) in parsed { result[k] = v }
                }
            } else if let str = rule[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("{"), let obj = try? parseLenientJsonObject(trimmed) {
                    let parsed = parseFilterDictionary(obj)
                    if !parsed.isEmpty {
                        for (k, v) in parsed { result[k] = v }
                    }
                }
            }
        }
        if !result.isEmpty {
            return result
        }

        // 2. XBPQ shorthand filter fields (`剧情`/`剧情值`, `地区`/`地区值`, `年份`/`年份值`, `语言`/`语言值`, `字母`/`字母值`, `排序`/`排序值`)
        let xbpqDims: [(key: String, label: String, nameKey: String, valKey: String)] = [
            ("class", "剧情", "剧情", "剧情值"),
            ("area", "地区", "地区", "地区值"),
            ("year", "年份", "年份", "年份值"),
            ("lang", "语言", "语言", "语言值"),
            ("letter", "字母", "字母", "字母值"),
            ("by", "排序", "排序", "排序值"),
        ]
        // 3. XYQ shorthand filter fields (`筛选类型名称`/`筛选类型替换词`, etc.)
        let xyqDims: [(key: String, label: String, nameKey: String, valKey: String)] = [
            ("class", "剧情", "筛选剧情名称", "筛选剧情替换词"),
            ("class", "类型", "筛选类型名称", "筛选类型替换词"),
            ("area", "地区", "筛选地区名称", "筛选地区替换词"),
            ("year", "年份", "筛选年份名称", "筛选年份替换词"),
            ("lang", "语言", "筛选语言名称", "筛选语言替换词"),
            ("by", "排序", "筛选排序名称", "筛选排序替换词"),
        ]

        let targetCategories = categories.isEmpty ? [CmsCategory(id: "all", name: "全部")] : categories
        let allDims = xbpqDims + xyqDims

        for (catIdx, cat) in targetCategories.enumerated() {
            var groups: [CmsFilterGroup] = []
            var seenKeys = Set<String>()
            for dim in allDims {
                if seenKeys.contains(dim.key) { continue }
                let rawNames = stringVal(rule[dim.nameKey])
                guard !rawNames.isEmpty else { continue }
                let rawVals = stringVal(rule[dim.valKey])

                let nameSegment = selectCategorySegment(rawNames, index: catIdx)
                guard !nameSegment.isEmpty, nameSegment != "空", nameSegment != "*" else { continue }
                let valSegment = rawVals.isEmpty ? "" : selectCategorySegment(rawVals, index: catIdx)

                let options = parseShorthandFilterOptions(names: nameSegment, values: valSegment)
                if !options.isEmpty {
                    seenKeys.insert(dim.key)
                    groups.append(CmsFilterGroup(key: dim.key, name: dim.label, options: options))
                }
            }
            if !groups.isEmpty {
                result[cat.id] = groups
            }
        }
        return result
    }

    private static func parseFilterDictionary(_ dict: [String: Any]) -> [String: [CmsFilterGroup]] {
        var out: [String: [CmsFilterGroup]] = [:]
        for (typeId, rawGroups) in dict {
            guard let arr = rawGroups as? [Any] else { continue }
            var groups: [CmsFilterGroup] = []
            for item in arr {
                guard let map = item as? [String: Any] else { continue }
                let key = stringVal(map["key"])
                let name = stringVal(map["name"])
                guard !key.isEmpty else { continue }
                var opts: [CmsFilterOption] = []
                if let vals = map["value"] as? [Any] {
                    for vAny in vals {
                        guard let vMap = vAny as? [String: Any] else { continue }
                        let n = firstString(vMap, keys: ["n", "name"])
                        let v = firstString(vMap, keys: ["v", "value"])
                        if !n.isEmpty {
                            opts.append(CmsFilterOption(name: n, value: v))
                        }
                    }
                }
                if !opts.isEmpty {
                    groups.append(CmsFilterGroup(key: key, name: name.isEmpty ? key : name, options: opts))
                }
            }
            if !groups.isEmpty {
                out[typeId] = groups
            }
        }
        return out
    }

    private static func selectCategorySegment(_ raw: String, index: Int) -> String {
        if raw.contains("||") {
            let parts = raw.components(separatedBy: "||")
            guard index < parts.count else { return "" }
            return parts[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseShorthandFilterOptions(names: String, values: String) -> [CmsFilterOption] {
        var options: [CmsFilterOption] = []
        if names.contains("$") {
            let sep = names.contains("#") ? "#" : "&"
            for item in names.components(separatedBy: sep) {
                let seg = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let dollar = seg.firstIndex(of: "$") else { continue }
                let n = String(seg[..<dollar]).trimmingCharacters(in: .whitespacesAndNewlines)
                let v = String(seg[seg.index(after: dollar)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !n.isEmpty {
                    options.append(CmsFilterOption(name: n, value: v == "空" ? "" : v))
                }
            }
            return options
        }

        let nameList = names.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let valList: [String] = {
            if values.isEmpty || values == "*" { return [] }
            return values.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }()

        for (idx, n) in nameList.enumerated() {
            guard !n.isEmpty, n != "空", n != "*" else { continue }
            let rawV = idx < valList.count ? valList[idx] : (n == "全部" ? "" : n)
            let finalV = (rawV == "空" || rawV == "*") ? "" : rawV
            options.append(CmsFilterOption(name: n, value: finalV))
        }
        return options
    }

    // =========================================================================
    // MARK: - 1. XBPQ Engine (`before&&after` + chained `&&` + modifiers)
    // =========================================================================

    private struct XbpqModifiers {
        var core: String
        var replacements: [(String, String)] = []
        var excludes: [String] = []
        var includes: [String] = []
        var reverseOrder: Bool = false
    }

    private static func parseXbpqModifiers(_ rule: String) -> XbpqModifiers {
        var out = XbpqModifiers(core: rule)
        guard rule.contains("[") else { return out }

        var working = rule
        if let re = try? NSRegularExpression(pattern: #"\[([^\[\]]+)\]"#) {
            let matches = re.matches(in: working, range: NSRange(working.startIndex..., in: working))
            for m in matches {
                guard let innerR = Range(m.range(at: 1), in: working) else { continue }
                let token = String(working[innerR])
                if token.hasPrefix("替换:") {
                    let body = String(token.dropFirst("替换:".count))
                    for seg in body.components(separatedBy: "#") {
                        if let arrow = seg.range(of: ">>") {
                            let oldVal = String(seg[..<arrow.lowerBound])
                            var newVal = String(seg[arrow.upperBound...])
                            if newVal == "空" { newVal = "" }
                            if !oldVal.isEmpty {
                                out.replacements.append((oldVal, newVal))
                            }
                        }
                    }
                } else if token.hasPrefix("不包含:") {
                    let body = String(token.dropFirst("不包含:".count))
                    for seg in body.components(separatedBy: "#") where !seg.isEmpty {
                        out.excludes.append(seg)
                    }
                } else if token.hasPrefix("包含:") {
                    let body = String(token.dropFirst("包含:".count))
                    for seg in body.components(separatedBy: "#") where !seg.isEmpty {
                        out.includes.append(seg)
                    }
                } else if token == "排序:倒序" || token == "倒序" {
                    out.reverseOrder = true
                }
            }
            working = re.stringByReplacingMatches(
                in: working,
                range: NSRange(working.startIndex..., in: working),
                withTemplate: ""
            )
        }
        out.core = working
        return out
    }

    private static func xbpqBetween(_ source: String, rule: String, stripTags: Bool = false) -> String {
        guard !source.isEmpty, !rule.isEmpty else { return "" }
        for alt in rule.components(separatedBy: "||") {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let val = xbpqSingleBetween(source, rule: trimmed)
            if !val.isEmpty {
                return stripTags ? stripHtml(val) : val.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private static func xbpqSingleBetween(_ source: String, rule: String) -> String {
        let mod = parseXbpqModifiers(rule)
        let parts = mod.core.components(separatedBy: "&&")
        var extracted = ""

        if parts.count == 1 {
            extracted = source
        } else if parts.count == 2 {
            let left = parts[0]
            let right = parts[1]
            if left.isEmpty {
                if right.isEmpty {
                    extracted = source
                } else if let er = source.range(of: right) {
                    extracted = String(source[..<er.lowerBound])
                }
            } else {
                var searchStart = source.startIndex
                while searchStart < source.endIndex {
                    guard let sr = source.range(of: left, range: searchStart..<source.endIndex) else { break }
                    let afterLeft = sr.upperBound
                    if right.isEmpty {
                        extracted = String(source[afterLeft...])
                        break
                    }
                    guard let er = source.range(of: right, range: afterLeft..<source.endIndex) else { break }
                    let candidate = String(source[afterLeft..<er.lowerBound])
                    if !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        extracted = candidate
                        break
                    }
                    searchStart = afterLeft
                }
            }
        } else {
            // 3+ chained `&&` segments: progressively narrow until final pair
            var cur = source
            for i in 0..<(parts.count - 1) {
                let left = parts[i]
                let right = parts[i + 1]
                let afterLeft: String.Index
                if left.isEmpty {
                    afterLeft = cur.startIndex
                } else {
                    guard let sr = cur.range(of: left) else {
                        extracted = ""
                        break
                    }
                    afterLeft = sr.upperBound
                }
                if i == parts.count - 2 {
                    if right.isEmpty {
                        extracted = String(cur[afterLeft...])
                    } else if let er = cur.range(of: right, range: afterLeft..<cur.endIndex) {
                        extracted = String(cur[afterLeft..<er.lowerBound])
                    } else {
                        extracted = ""
                    }
                } else {
                    cur = String(cur[afterLeft...])
                }
            }
        }

        if !mod.excludes.isEmpty && mod.excludes.contains(where: { extracted.contains($0) }) {
            return ""
        }
        if !mod.includes.isEmpty && !mod.includes.contains(where: { extracted.contains($0) }) {
            return ""
        }
        for (oldVal, newVal) in mod.replacements {
            extracted = extracted.replacingOccurrences(of: oldVal, with: newVal)
        }
        return extracted
    }

    private static func xbpqSplitArray(_ source: String, rule arrayRule: String) -> [String] {
        guard !source.isEmpty else { return [] }
        if arrayRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return xbpqSplitByPair(source, left: "<li", right: "</li>")
        }
        for alt in arrayRule.components(separatedBy: "||") {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let mod = parseXbpqModifiers(trimmed)
            let clean = mod.core.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let parts = clean.components(separatedBy: "&&")
            let left = parts[0]
            let right = parts.count > 1 ? parts[1] : ""
            var items = xbpqSplitByPair(source, left: left, right: right)
            if !mod.excludes.isEmpty {
                items = items.filter { item in
                    !mod.excludes.contains(where: { item.contains($0) })
                }
            }
            if !mod.includes.isEmpty {
                items = items.filter { item in
                    mod.includes.contains(where: { item.contains($0) })
                }
            }
            if !mod.replacements.isEmpty {
                items = items.map { item in
                    var updated = item
                    for (o, n) in mod.replacements {
                        updated = updated.replacingOccurrences(of: o, with: n)
                    }
                    return updated
                }
            }
            if mod.reverseOrder {
                items.reverse()
            }
            if !items.isEmpty { return items }
        }
        return []
    }

    private static func xbpqSplitByPair(_ source: String, left: String, right: String) -> [String] {
        guard !left.isEmpty else { return [source] }
        var out: [String] = []
        var pos = source.startIndex
        while pos < source.endIndex {
            guard let sr = source.range(of: left, range: pos..<source.endIndex) else { break }
            let contentStart = sr.upperBound
            if right.isEmpty {
                if let nextSr = source.range(of: left, range: contentStart..<source.endIndex) {
                    out.append(String(source[sr.lowerBound..<nextSr.lowerBound]))
                    pos = nextSr.lowerBound
                } else {
                    out.append(String(source[sr.lowerBound...]))
                    pos = source.endIndex
                }
            } else {
                guard let er = source.range(of: right, range: contentStart..<source.endIndex) else { break }
                out.append(String(source[sr.lowerBound..<er.upperBound]))
                pos = er.upperBound
            }
            if out.count >= 200 { break }
        }
        return out
    }

    private static func xbpqParseCategories(_ rule: [String: Any], homeHtml: String) -> [CmsCategory] {
        var cats: [CmsCategory] = []
        let manual = firstString(rule, keys: ["分类", "手工分类"])
        if !manual.isEmpty {
            if manual.contains("$") {
                for seg in manual.components(separatedBy: "#") {
                    let trimmed = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let dollar = trimmed.firstIndex(of: "$") else { continue }
                    let name = String(trimmed[..<dollar]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let cid = String(trimmed[trimmed.index(after: dollar)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty && !cid.isEmpty {
                        cats.append(CmsCategory(id: cid, name: name))
                    }
                }
            } else if manual.contains("&") {
                let valsStr = firstString(rule, keys: ["分类值", "分类名称替换词"])
                if !valsStr.isEmpty {
                    let names = manual.components(separatedBy: "&")
                    let vals = valsStr.components(separatedBy: "&")
                    for i in 0..<min(names.count, vals.count) {
                        let n = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
                        let cid = vals[i].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !n.isEmpty && !cid.isEmpty {
                            cats.append(CmsCategory(id: cid, name: n))
                        }
                    }
                }
            }
        }

        if cats.isEmpty {
            let namesStr = firstString(rule, keys: ["分类名称"])
            let valsStr = firstString(rule, keys: ["分类名称替换词", "分类值"])
            if !namesStr.isEmpty && !valsStr.isEmpty {
                let names = namesStr.components(separatedBy: "&")
                let vals = valsStr.components(separatedBy: "&")
                for i in 0..<min(names.count, vals.count) {
                    let n = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    let cid = vals[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !n.isEmpty && !cid.isEmpty {
                        cats.append(CmsCategory(id: cid, name: n))
                    }
                }
            }
        }

        if cats.isEmpty && !homeHtml.isEmpty {
            let secondR = firstString(rule, keys: ["分类二次截取"])
            let scope = secondR.isEmpty ? homeHtml : xbpqBetween(homeHtml, rule: secondR).nonEmptyOr(homeHtml)
            let arrRule = firstString(rule, keys: ["分类数组"])
            if !arrRule.isEmpty {
                let blocks = xbpqSplitArray(scope, rule: arrRule)
                let titleR = firstString(rule, keys: ["分类标题"]).nonEmptyOr(">&&</a||>&&<")
                let idR = firstString(rule, keys: ["分类ID"]).nonEmptyOr("href=\"&&\"")
                for b in blocks {
                    let name = xbpqBetween(b, rule: titleR, stripTags: true)
                    let cid = xbpqBetween(b, rule: idR)
                    if !name.isEmpty && !cid.isEmpty {
                        cats.append(CmsCategory(id: cid, name: name))
                    }
                }
            }
        }

        if cats.isEmpty {
            return [
                CmsCategory(id: "1", name: "电影"),
                CmsCategory(id: "2", name: "电视剧"),
                CmsCategory(id: "3", name: "综艺"),
                CmsCategory(id: "4", name: "动漫"),
            ]
        }
        return cats
    }

    private static func xbpqParseVideos(
        _ html: String,
        rule: [String: Any],
        origin: String,
        isSearch: Bool = false
    ) -> [CmsVideo] {
        var scope = html
        let secondR = isSearch
            ? firstString(rule, keys: ["搜索二次截取", "二次截取"])
            : firstString(rule, keys: ["二次截取"])
        if !secondR.isEmpty {
            let sub = xbpqBetween(scope, rule: secondR)
            if !sub.isEmpty { scope = sub }
        }

        let arrR: String = {
            if isSearch {
                return firstString(rule, keys: ["搜索数组", "数组"]).nonEmptyOr("<a&&</a>")
            }
            return firstString(rule, keys: ["数组"]).nonEmptyOr("class=\"module-item\"&&</div>||<li&&</li>")
        }()
        let titleR = (isSearch ? firstString(rule, keys: ["搜索标题", "标题"]) : firstString(rule, keys: ["标题"]))
            .nonEmptyOr("title=\"&&\"||alt=\"&&\"")
        let picR = (isSearch ? firstString(rule, keys: ["搜索图片", "图片"]) : firstString(rule, keys: ["图片"]))
            .nonEmptyOr("data-original=\"&&\"||data-src=\"&&\"||src=\"&&\"")
        let remR: String = {
            if isSearch {
                return firstString(rule, keys: ["搜索副标题", "副标题"])
            }
            return firstString(rule, keys: ["副标题"]).nonEmptyOr("module-item-note\">&&<||pic-text\">&&<")
        }()
        let linkR = (isSearch ? firstString(rule, keys: ["搜索链接", "链接"]) : firstString(rule, keys: ["链接"]))
            .nonEmptyOr("href=\"&&\"")
        let linkPre = isSearch ? firstString(rule, keys: ["搜索链接前缀", "链接前缀"]) : firstString(rule, keys: ["链接前缀"])
        let linkSuf = isSearch ? firstString(rule, keys: ["搜索链接后缀", "链接后缀"]) : firstString(rule, keys: ["链接后缀"])

        let blocks = xbpqSplitArray(scope, rule: arrR)
        var out: [CmsVideo] = []
        var seen = Set<String>()
        for b in blocks {
            let title = xbpqBetween(b, rule: titleR, stripTags: true)
            let rawLink = xbpqBetween(b, rule: linkR)
            guard !title.isEmpty, !rawLink.isEmpty else { continue }
            if rawLink.lowercased().hasPrefix("javascript:") || rawLink == "#" { continue }
            let vid = resolveHref(baseOrigin: origin, raw: rawLink, prefix: linkPre, suffix: linkSuf)
            guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let pic = safePic(baseOrigin: origin, raw: xbpqBetween(b, rule: picR))
            let rem = remR.isEmpty ? "" : xbpqBetween(b, rule: remR, stripTags: true)
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xbpqHome(
        site: CmsSite,
        rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let homeUrl = resolveHref(baseOrigin: origin, raw: firstString(rule, keys: ["主页url"]).nonEmptyOr(origin))
        var homeHtml = ""
        if homeUrl.lowercased().hasPrefix("http") {
            do {
                homeHtml = try await fetchText(homeUrl, headers)
                try checkChallenge(homeHtml, site: site)
            } catch let verifyErr as SourceVerificationError {
                throw verifyErr
            } catch let marcoErr as MarcoError {
                throw marcoErr
            } catch {
                // Allow fallback to first category when home URL fails transiently
            }
        }
        let cats = xbpqParseCategories(rule, homeHtml: homeHtml)
        let filters = extractRuleFilters(rule, categories: cats)
        var videos = homeHtml.isEmpty ? [] : xbpqParseVideos(homeHtml, rule: rule, origin: origin)
        if videos.isEmpty, let firstCat = cats.first {
            let firstListing = try await xbpqCategory(
                site: site,
                rule: rule,
                categoryId: firstCat.id,
                page: 1,
                filters: [:],
                fetchText: fetchText
            )
            videos = firstListing.videos
        }
        return SiteHomePayload(
            categories: cats,
            listing: CmsListing(
                page: 1,
                pageCount: videos.isEmpty ? 1 : 2,
                videos: videos,
                filters: filters
            )
        )
    }

    private static func xbpqCategory(
        site: CmsSite,
        rule: [String: Any],
        categoryId: String,
        page: Int,
        filters: [String: String],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let tpl = firstString(rule, keys: ["分类url"])
        let cats = xbpqParseCategories(rule, homeHtml: "")
        let ruleFilters = extractRuleFilters(rule, categories: cats)
        guard !tpl.isEmpty else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let expanded = expandUrlTemplate(tpl, cateId: categoryId, page: safePage, filters: filters)
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let html = try await fetchText(url, headers)
        try checkChallenge(html, site: site)
        let videos = xbpqParseVideos(html, rule: rule, origin: origin)
        return CmsListing(
            page: safePage,
            pageCount: videos.isEmpty ? safePage : safePage + 1,
            videos: videos,
            sourceFiltered: hasActiveFilters(filters),
            filters: ruleFilters
        )
    }

    private static func xbpqSearch(
        site: CmsSite,
        rule: [String: Any],
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        var tpl = firstString(rule, keys: ["搜索url"])
        if tpl.isEmpty && !origin.isEmpty {
            tpl = "\(origin)/index.php/vod/search.html?wd={wd}"
        }
        guard !tpl.isEmpty else { return [] }
        let cleanTpl = tpl.components(separatedBy: ";").first ?? tpl
        let url = resolveHref(
            baseOrigin: origin,
            raw: expandUrlTemplate(cleanTpl, page: safePage, keyword: keyword)
        )
        guard url.lowercased().hasPrefix("http") else { return [] }
        let raw = try await fetchText(url, headers)
        try checkChallenge(raw, site: site)

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if stringVal(rule["搜索模式"]) == "0" || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let jsonVideos = parseMacCmsJsonSearch(
                trimmed,
                origin: origin,
                prefix: firstString(rule, keys: ["搜索链接前缀", "链接前缀"]).nonEmptyOr("\(origin)/index.php/vod/detail/id/"),
                suffix: firstString(rule, keys: ["搜索链接后缀", "链接后缀"]).nonEmptyOr(".html")
            )
            if !jsonVideos.isEmpty {
                return jsonVideos
            }
        }
        return xbpqParseVideos(raw, rule: rule, origin: origin, isSearch: true)
    }

    private static func xbpqDetail(
        site: CmsSite,
        rule: [String: Any],
        fallback: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let detailUrl = resolveHref(baseOrigin: origin, raw: fallback.id)
        guard detailUrl.lowercased().hasPrefix("http") else {
            return fallback
        }
        let html = try await fetchText(detailUrl, headers)
        try validateRuleDetailHtml(html, site: site)

        let tabScopeR = firstString(rule, keys: ["线路二次截取"])
        let tabScope = tabScopeR.isEmpty ? html : xbpqBetween(html, rule: tabScopeR).nonEmptyOr(html)
        let tabR = firstString(rule, keys: ["线路数组"])
            .nonEmptyOr("class=\"module-tab-item&&</div>||data-dropdown-value=&&</div>")
        let tabTitleR = firstString(rule, keys: ["线路标题"]).nonEmptyOr("<span>&&</span>||>&&<")
        let tabBlocks = xbpqSplitArray(tabScope, rule: tabR)
        let tabNames = tabBlocks
            .map { xbpqBetween($0, rule: tabTitleR, stripTags: true) }
            .filter { !$0.isEmpty }

        let playScopeR = firstString(rule, keys: ["播放二次截取"])
        let playScope = playScopeR.isEmpty ? html : xbpqBetween(html, rule: playScopeR).nonEmptyOr(html)
        let playArrR = firstString(rule, keys: ["播放数组"])
            .nonEmptyOr("class=\"module-play-list\"&&</div>||class=\"stui-content__playlist&&</ul>")
        let epItemR = firstString(rule, keys: ["播放列表"]).nonEmptyOr("<a&&/a>")
        let epTitleR = firstString(rule, keys: ["播放标题"]).nonEmptyOr(">&&<")
        let epLinkR = firstString(rule, keys: ["播放链接"]).nonEmptyOr("href=\"&&\"")
        let epPre = firstString(rule, keys: ["播放链接前缀", "链接前缀"])
        let epSuf = firstString(rule, keys: ["播放链接后缀", "链接后缀"])

        let playBlocks = xbpqSplitArray(playScope, rule: playArrR)
        var lines: [CmsLine] = []
        for (i, block) in playBlocks.enumerated() {
            let epBlocks = xbpqSplitArray(block, rule: epItemR)
            var episodes: [CmsEpisode] = []
            for (j, epBlock) in epBlocks.enumerated() {
                let rawHref = xbpqBetween(epBlock, rule: epLinkR)
                let lowerHref = rawHref.lowercased()
                if rawHref.isEmpty
                    || rawHref == "#"
                    || lowerHref.hasPrefix("javascript:")
                    || lowerHref.hasPrefix("magnet:")
                {
                    continue
                }
                let epName = xbpqBetween(epBlock, rule: epTitleR, stripTags: true)
                let epUrl = resolveHref(baseOrigin: origin, raw: rawHref, prefix: epPre, suffix: epSuf)
                guard !epUrl.isEmpty else { continue }
                episodes.append(CmsEpisode(
                    name: epName.isEmpty ? "第\(j + 1)集" : epName,
                    url: epUrl,
                    headers: headers
                ))
            }
            if !episodes.isEmpty {
                let lineName = i < tabNames.count ? tabNames[i] : "线路 \(lines.count + 1)"
                lines.append(CmsLine(name: lineName, episodes: episodes))
            }
        }

        let titleR = firstString(rule, keys: ["影片名称"])
        let descR = firstString(rule, keys: ["简介", "剧情简介"])
            .nonEmptyOr("class=\"video-info-content\">&&</div>||name=\"description\" content=\"&&\"")
        let yearR = firstString(rule, keys: ["影片年代"])
        let areaR = firstString(rule, keys: ["影片地区"])
        let actorR = firstString(rule, keys: ["主演"])
        let directorR = firstString(rule, keys: ["导演"])

        let title = titleR.isEmpty ? "" : xbpqBetween(html, rule: titleR, stripTags: true)
        let desc = xbpqBetween(html, rule: descR, stripTags: true)
        let year = yearR.isEmpty ? "" : xbpqBetween(html, rule: yearR, stripTags: true)
        let area = areaR.isEmpty ? "" : xbpqBetween(html, rule: areaR, stripTags: true)
        let actor = actorR.isEmpty ? "" : xbpqBetween(html, rule: actorR, stripTags: true)
        let director = directorR.isEmpty ? "" : xbpqBetween(html, rule: directorR, stripTags: true)

        return CmsVideo(
            id: fallback.id,
            title: title.nonEmptyOr(fallback.title),
            poster: fallback.poster,
            remarks: fallback.remarks,
            year: year.nonEmptyOr(fallback.year),
            area: area.nonEmptyOr(fallback.area),
            actor: actor.nonEmptyOr(fallback.actor),
            director: director.nonEmptyOr(fallback.director),
            description: desc.nonEmptyOr(fallback.description),
            tag: fallback.tag,
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    // =========================================================================
    // MARK: - 2. XYQ / XYQHiker / XYQBiu Engine (CSS Selector + JSoup + Hybrid)
    // =========================================================================

    private static func splitCommaIndex(_ raw: String) -> (selector: String, index: Int?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }
        var bracketDepth = 0
        var parenDepth = 0
        var quote: Character?
        var lastTopComma: String.Index?

        for idx in trimmed.indices {
            let ch = trimmed[idx]
            if let q = quote {
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                continue
            }
            if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
            else if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
            else if ch == "," && bracketDepth == 0 && parenDepth == 0 {
                lastTopComma = idx
            }
        }

        guard let comma = lastTopComma else { return (trimmed, nil) }
        let suffix = String(trimmed[trimmed.index(after: comma)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty, let index = Int(suffix) else {
            return (trimmed, nil)
        }
        let mainSel = String(trimmed[..<comma]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (mainSel, index)
    }

    private static func applyIndexFilter(_ nodes: [SimpleHtmlNode], index: Int?) -> [SimpleHtmlNode] {
        guard let rawIdx = index else { return nodes }
        guard !nodes.isEmpty else { return [] }
        let resolved = rawIdx < 0 ? nodes.count + rawIdx : rawIdx
        guard resolved >= 0 && resolved < nodes.count else { return [] }
        return [nodes[resolved]]
    }

    private static func jsoupSelectAll(_ root: SimpleHtmlNode, expr: String) -> [SimpleHtmlNode] {
        guard !expr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        for alt in expr.components(separatedBy: "||") {
            var clean = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.hasPrefix("body&&") {
                clean = String(clean.dropFirst("body&&".count))
            }
            guard !clean.isEmpty else { continue }
            let parts = clean.components(separatedBy: "&&")
            var current: [SimpleHtmlNode] = [root]
            for part in parts {
                let (selWithIdx, excludes) = splitExclusionSelector(part)
                let (sel, commaIdx) = splitCommaIndex(selWithIdx)
                if sel.isEmpty {
                    current = applyIndexFilter(current, index: commaIdx)
                    continue
                }
                var next: [SimpleHtmlNode] = []
                var seen = Set<ObjectIdentifier>()
                for el in current {
                    var matched = SimpleCssSelector.selectAll(in: el, selector: sel, includeSelf: true)
                    if !excludes.isEmpty {
                        matched = matched.filter { !matchesAnyExclusion($0, excludes: excludes) }
                    }
                    matched = applyIndexFilter(matched, index: commaIdx)
                    for node in matched {
                        if seen.insert(ObjectIdentifier(node)).inserted {
                            next.append(node)
                        }
                    }
                }
                current = next
                if current.isEmpty { break }
            }
            if !current.isEmpty { return current }
        }
        return []
    }

    private static func jsoupSelectValue(_ root: SimpleHtmlNode, expr: String) -> String {
        guard !expr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        for alt in expr.components(separatedBy: "||") {
            let clean = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let parts = clean.components(separatedBy: "&&")
            var candidates: [SimpleHtmlNode] = [root]
            var activeExcludes: [String] = []

            if parts.count > 1 {
                for i in 0..<(parts.count - 1) {
                    let (selWithIdx, excludes) = splitExclusionSelector(parts[i])
                    if !excludes.isEmpty { activeExcludes.append(contentsOf: excludes) }
                    let (sel, commaIdx) = splitCommaIndex(selWithIdx)
                    if sel.isEmpty {
                        candidates = applyIndexFilter(candidates, index: commaIdx)
                        continue
                    }
                    var next: [SimpleHtmlNode] = []
                    for cur in candidates {
                        var matched = SimpleCssSelector.selectAll(in: cur, selector: sel, includeSelf: true)
                        matched = applyIndexFilter(matched, index: commaIdx)
                        next.append(contentsOf: matched)
                    }
                    candidates = next
                    if candidates.isEmpty { break }
                }
            }
            guard let resolved = candidates.first else { continue }

            let (rawAttrWithBang, tailExcludes) = splitExclusionSelector(parts.last ?? "")
            if !tailExcludes.isEmpty { activeExcludes.append(contentsOf: tailExcludes) }

            let attrPart: String
            let stripPattern: String
            if let bangIdx = rawAttrWithBang.firstIndex(of: "!") {
                attrPart = String(rawAttrWithBang[..<bangIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                stripPattern = String(rawAttrWithBang[rawAttrWithBang.index(after: bangIdx)...])
            } else {
                attrPart = rawAttrWithBang.trimmingCharacters(in: .whitespacesAndNewlines)
                stripPattern = ""
            }
            let lowerAttr = attrPart.lowercased()

            var val: String
            if attrPart.isEmpty || lowerAttr == "text" {
                val = resolved.textContent(excludingSelectors: activeExcludes)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if lowerAttr == "html" {
                val = resolved.innerHtml.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                val = (resolved.attributes[lowerAttr] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if !stripPattern.isEmpty && !val.isEmpty {
                if let re = try? NSRegularExpression(pattern: stripPattern, options: []) {
                    val = re.stringByReplacingMatches(in: val, range: NSRange(val.startIndex..., in: val), withTemplate: "")
                } else {
                    val = val.replacingOccurrences(of: stripPattern, with: "")
                }
                val = val.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if !val.isEmpty { return val }
        }
        return ""
    }

    private static func splitExclusionSelector(_ raw: String) -> (selector: String, excludes: [String]) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("--") else { return (trimmed, []) }
        let pieces = trimmed.components(separatedBy: "--")
        let main = pieces[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let excludes = pieces.dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (main, excludes)
    }

    private static func matchesAnyExclusion(_ node: SimpleHtmlNode, excludes: [String]) -> Bool {
        for ex in excludes {
            if SimpleCssSelector.matchesSingle(node, selector: ex) {
                return true
            }
        }
        return false
    }

    private static func xyqParseCategories(_ rule: [String: Any]) -> [CmsCategory] {
        var cats: [CmsCategory] = []
        let names = firstString(rule, keys: ["分类名称"]).components(separatedBy: "&")
        let vals = firstString(rule, keys: ["分类值", "分类名称替换词"]).components(separatedBy: "&")
        for i in 0..<min(names.count, vals.count) {
            let n = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
            let v = vals[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty && !v.isEmpty {
                cats.append(CmsCategory(id: v, name: n))
            }
        }
        if cats.isEmpty {
            return [
                CmsCategory(id: "1", name: "电影"),
                CmsCategory(id: "2", name: "电视剧"),
                CmsCategory(id: "3", name: "综艺"),
                CmsCategory(id: "4", name: "动漫"),
            ]
        }
        return cats
    }

    private static func xyqIsJsoupEnabled(_ rule: [String: Any], modeKeys: [String]) -> Bool {
        for k in modeKeys + ["是否Jsoup写法"] {
            let flag = stringVal(rule[k]).lowercased()
            if flag == "0" || flag == "false" || flag == "否" {
                return false
            }
            if flag == "1" || flag == "true" || flag == "是" {
                return true
            }
        }
        return true
    }

    private static func xyqParseJsonVideos(
        _ rawJson: String,
        rule: [String: Any],
        origin: String,
        isHome: Bool = false,
        isSearch: Bool = false
    ) -> [CmsVideo] {
        guard let data = rawJson.data(using: .utf8),
              let rootObj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            return []
        }

        let listPath: String = {
            if isSearch { return firstString(rule, keys: ["搜索列表数组规则", "列表数组规则"]) }
            if isHome { return firstString(rule, keys: ["首页片单列表数组规则", "首页列表数组规则", "列表数组规则"]) }
            return firstString(rule, keys: ["分类列表数组规则", "列表数组规则"])
        }()

        var items: [[String: Any]] = []
        if !listPath.isEmpty {
            let cleanPath = listPath.hasPrefix("json:") ? String(listPath.dropFirst(5)) : listPath
            if let resolved = extractJsonPath(rootObj, path: cleanPath) as? [Any] {
                items = resolved.compactMap { $0 as? [String: Any] }
            }
        }
        if items.isEmpty, let obj = rootObj as? [String: Any] {
            if let arr = (obj["list"] ?? obj["data"] ?? obj["items"]) as? [Any] {
                items = arr.compactMap { $0 as? [String: Any] }
            } else if let dataMap = obj["data"] as? [String: Any],
                      let arr = (dataMap["list"] ?? dataMap["items"] ?? dataMap["vod_list"]) as? [Any]
            {
                items = arr.compactMap { $0 as? [String: Any] }
            }
        } else if items.isEmpty, let arr = rootObj as? [Any] {
            items = arr.compactMap { $0 as? [String: Any] }
        }

        let titleField = isSearch
            ? firstString(rule, keys: ["搜索片单标题", "片单标题", "标题规则"])
            : firstString(rule, keys: ["分类片单标题", "片单标题", "标题规则"])
        let linkField = isSearch
            ? firstString(rule, keys: ["搜索片单链接", "片单链接", "链接规则"])
            : firstString(rule, keys: ["分类片单链接", "片单链接", "链接规则"])
        let picField = isSearch
            ? firstString(rule, keys: ["搜索片单图片", "片单图片", "图片规则"])
            : firstString(rule, keys: ["分类片单图片", "片单图片", "图片规则"])
        let remField = isSearch
            ? firstString(rule, keys: ["搜索片单副标题", "片单副标题", "集数规则"])
            : firstString(rule, keys: ["分类片单副标题", "片单副标题", "集数规则"])
        let pre = isSearch
            ? firstString(rule, keys: ["搜索片单链接加前缀", "片单链接加前缀", "链接前缀"])
            : firstString(rule, keys: ["分类片单链接加前缀", "片单链接加前缀", "链接前缀"])
        let suf = isSearch
            ? firstString(rule, keys: ["搜索片单链接加后缀", "片单链接加后缀", "链接后缀"])
            : firstString(rule, keys: ["分类片单链接加后缀", "片单链接加后缀", "链接后缀"])
        let picPre = isSearch
            ? firstString(rule, keys: ["搜索片单图片加前缀", "片单图片加前缀"])
            : firstString(rule, keys: ["分类片单图片加前缀", "片单图片加前缀"])
        let picSuf = isSearch
            ? firstString(rule, keys: ["搜索片单图片加后缀", "片单图片加后缀"])
            : firstString(rule, keys: ["分类片单图片加后缀", "片单图片加后缀"])

        if items.isEmpty {
            return parseMacCmsJsonSearch(rawJson, origin: origin, prefix: pre, suffix: suf)
        }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for item in items {
            let title = (!titleField.isEmpty && !titleField.contains("&&") ? stringVal(extractJsonPath(item, path: titleField)) : "")
                .nonEmptyOr(firstString(item, keys: ["vod_name", "name", "title"]))
            let rawLink = (!linkField.isEmpty && !linkField.contains("&&") ? stringVal(extractJsonPath(item, path: linkField)) : "")
                .nonEmptyOr(firstString(item, keys: ["vod_id", "id", "url"]))
            guard !title.isEmpty, !rawLink.isEmpty else { continue }
            let vid = resolveHref(baseOrigin: origin, raw: rawLink, prefix: pre, suffix: suf)
            guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let rawPic = (!picField.isEmpty && !picField.contains("&&") ? stringVal(extractJsonPath(item, path: picField)) : "")
                .nonEmptyOr(firstString(item, keys: ["vod_pic", "pic", "img"]))
            let pic = safePic(baseOrigin: origin, raw: resolveHref(baseOrigin: origin, raw: rawPic, prefix: picPre, suffix: picSuf))
            let rem = (!remField.isEmpty && !remField.contains("&&") ? stringVal(extractJsonPath(item, path: remField)) : "")
                .nonEmptyOr(firstString(item, keys: ["vod_remarks", "remarks", "note"]))
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xyqParseVideos(
        _ html: String,
        rule: [String: Any],
        origin: String,
        isHome: Bool = false,
        isSearch: Bool = false
    ) -> [CmsVideo] {
        let trimmedBody = html.trimmingCharacters(in: .whitespacesAndNewlines)
        let jsonModeFlag: String = {
            if isSearch { return firstString(rule, keys: ["搜索截取模式"]) }
            if isHome { return firstString(rule, keys: ["首页截取模式"]) }
            return firstString(rule, keys: ["分类截取模式"])
        }()
        if jsonModeFlag == "0" || trimmedBody.hasPrefix("{") || trimmedBody.hasPrefix("[") {
            let jsonVideos = xyqParseJsonVideos(trimmedBody, rule: rule, origin: origin, isHome: isHome, isSearch: isSearch)
            if !jsonVideos.isEmpty {
                return jsonVideos
            }
        }

        let listSel: String = {
            if isSearch {
                return firstString(rule, keys: ["搜索列表数组规则", "分类列表数组规则", "列表数组规则"])
            }
            if isHome {
                return firstString(rule, keys: ["首页片单列表数组规则", "首页列表数组规则", "分类列表数组规则", "列表数组规则"])
            }
            return firstString(rule, keys: ["分类列表数组规则", "列表数组规则", "首页片单列表数组规则"])
        }()
        guard !listSel.isEmpty else { return [] }

        let titleR = (isSearch
            ? firstString(rule, keys: ["搜索片单标题", "片单标题", "分类片单标题", "标题规则"])
            : firstString(rule, keys: ["分类片单标题", "片单标题", "标题规则"]))
            .nonEmptyOr("a&&title||a&&Text")
        let picR = (isSearch
            ? firstString(rule, keys: ["搜索片单图片", "片单图片", "分类片单图片", "图片规则"])
            : firstString(rule, keys: ["分类片单图片", "片单图片", "图片规则"]))
            .nonEmptyOr("img&&data-original||img&&data-src||img&&src")
        let remR = isSearch
            ? firstString(rule, keys: ["搜索片单副标题", "片单副标题", "分类片单副标题", "集数规则"])
            : firstString(rule, keys: ["分类片单副标题", "片单副标题", "集数规则"])
        let linkR = (isSearch
            ? firstString(rule, keys: ["搜索片单链接", "片单链接", "分类片单链接", "链接规则"])
            : firstString(rule, keys: ["分类片单链接", "片单链接", "链接规则"]))
            .nonEmptyOr("a&&href")
        let pre = isSearch
            ? firstString(rule, keys: ["搜索片单链接加前缀", "片单链接加前缀", "分类片单链接加前缀", "链接前缀"])
            : firstString(rule, keys: ["分类片单链接加前缀", "片单链接加前缀", "链接前缀"])
        let suf = isSearch
            ? firstString(rule, keys: ["搜索片单链接加后缀", "片单链接加后缀", "分类片单链接加后缀", "链接后缀"])
            : firstString(rule, keys: ["分类片单链接加后缀", "片单链接加后缀", "链接后缀"])
        let picPre = isSearch
            ? firstString(rule, keys: ["搜索片单图片加前缀", "片单图片加前缀", "分类片单图片加前缀"])
            : firstString(rule, keys: ["分类片单图片加前缀", "片单图片加前缀"])
        let picSuf = isSearch
            ? firstString(rule, keys: ["搜索片单图片加后缀", "片单图片加后缀", "分类片单图片加后缀"])
            : firstString(rule, keys: ["分类片单图片加后缀", "片单图片加后缀"])

        let jsoupModeKeys: [String] = isSearch
            ? ["搜索片单是否Jsoup写法"]
            : (isHome ? ["首页片单是否Jsoup写法", "分类片单是否Jsoup写法"] : ["分类片单是否Jsoup写法"])
        let useJsoup = xyqIsJsoupEnabled(rule, modeKeys: jsoupModeKeys)

        if !useJsoup {
            // Hybrid non-JSoup string-slicing mode (XYQHiker / XYQBiu `*是否Jsoup写法 == "0"`)
            let blocks = xbpqSplitArray(html, rule: listSel)
            var out: [CmsVideo] = []
            var seen = Set<String>()
            for block in blocks {
                let title = xbpqBetween(block, rule: titleR, stripTags: true)
                let rawHref = xbpqBetween(block, rule: linkR)
                guard !title.isEmpty, !rawHref.isEmpty else { continue }
                if rawHref.lowercased().hasPrefix("javascript:") || rawHref == "#" { continue }
                let vid = resolveHref(baseOrigin: origin, raw: rawHref, prefix: pre, suffix: suf)
                guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
                let rawPic = xbpqBetween(block, rule: picR)
                let pic = safePic(baseOrigin: origin, raw: resolveHref(baseOrigin: origin, raw: rawPic, prefix: picPre, suffix: picSuf))
                let rem = remR.isEmpty ? "" : xbpqBetween(block, rule: remR, stripTags: true)
                out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
            }
            return out
        }

        let doc = SimpleHtmlParser.parse(html)
        let body = doc.bodyOrSelf()
        let nodes = jsoupSelectAll(body, expr: listSel)
        guard !nodes.isEmpty else { return [] }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for el in nodes {
            let title = stripHtml(jsoupSelectValue(el, expr: titleR))
            let rawHref = jsoupSelectValue(el, expr: linkR)
            guard !title.isEmpty, !rawHref.isEmpty else { continue }
            if rawHref.lowercased().hasPrefix("javascript:") || rawHref == "#" { continue }
            let vid = resolveHref(baseOrigin: origin, raw: rawHref, prefix: pre, suffix: suf)
            guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let rawPic = jsoupSelectValue(el, expr: picR)
            let pic = safePic(baseOrigin: origin, raw: resolveHref(baseOrigin: origin, raw: rawPic, prefix: picPre, suffix: picSuf))
            let rem = remR.isEmpty ? "" : stripHtml(jsoupSelectValue(el, expr: remR))
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xyqHome(
        site: CmsSite,
        rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let cats = xyqParseCategories(rule)
        let ruleFilters = extractRuleFilters(rule, categories: cats)

        var videos: [CmsVideo] = []
        let fetchHomeEnabled = firstString(rule, keys: ["是否开启获取首页数据"]).lowercased() != "0"
        let homeUrl = resolveHref(baseOrigin: origin, raw: firstString(rule, keys: ["首页推荐链接"]).nonEmptyOr(origin))
        if fetchHomeEnabled && homeUrl.lowercased().hasPrefix("http") {
            do {
                let html = try await fetchText(homeUrl, headers)
                try checkChallenge(html, site: site)
                videos = xyqParseVideos(html, rule: rule, origin: origin, isHome: true)
            } catch let verifyErr as SourceVerificationError {
                throw verifyErr
            } catch let marcoErr as MarcoError {
                throw marcoErr
            } catch {
                // Fallback to first category
            }
        }
        if videos.isEmpty, let firstCat = cats.first {
            let listing = try await xyqCategory(
                site: site,
                rule: rule,
                categoryId: firstCat.id,
                page: 1,
                filters: [:],
                fetchText: fetchText
            )
            videos = listing.videos
        }
        return SiteHomePayload(
            categories: cats,
            listing: CmsListing(
                page: 1,
                pageCount: videos.isEmpty ? 1 : 2,
                videos: videos,
                filters: ruleFilters
            )
        )
    }

    private static func xyqCategory(
        site: CmsSite,
        rule: [String: Any],
        categoryId: String,
        page: Int,
        filters: [String: String],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let safePage = max(1, page)
        let startPage = Int(firstString(rule, keys: ["分类起始页码"])) ?? 1
        let effectivePage = startPage == 0 ? (safePage - 1) : (safePage + startPage - 1)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let cats = xyqParseCategories(rule)
        let ruleFilters = extractRuleFilters(rule, categories: cats)
        let tpl = firstString(rule, keys: ["分类链接"])
        guard !tpl.isEmpty else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let expanded = expandUrlTemplate(
            tpl,
            cateId: categoryId,
            page: effectivePage,
            filters: filters,
            allowZeroPage: startPage == 0
        )
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let html = try await fetchText(url, headers)
        try checkChallenge(html, site: site)
        let videos = xyqParseVideos(html, rule: rule, origin: origin)
        return CmsListing(
            page: safePage,
            pageCount: videos.isEmpty ? safePage : safePage + 1,
            videos: videos,
            sourceFiltered: hasActiveFilters(filters),
            filters: ruleFilters
        )
    }

    private static func xyqSearch(
        site: CmsSite,
        rule: [String: Any],
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let tpl = firstString(rule, keys: ["搜索链接"])
        guard !tpl.isEmpty else { return [] }
        let cleanTpl = tpl.components(separatedBy: ";").first ?? tpl
        let url = resolveHref(
            baseOrigin: origin,
            raw: expandUrlTemplate(cleanTpl, page: safePage, keyword: keyword)
        )
        guard url.lowercased().hasPrefix("http") else { return [] }
        let body = try await fetchText(url, headers)
        try checkChallenge(body, site: site)
        return xyqParseVideos(body, rule: rule, origin: origin, isSearch: true)
    }

    private static func xyqDetail(
        site: CmsSite,
        rule: [String: Any],
        fallback: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)

        // Direct-play link mode (`链接是否直接播放 == "1"`)
        if firstString(rule, keys: ["链接是否直接播放"]) == "1" {
            let directPrefix = firstString(rule, keys: ["直接播放链接加前缀"])
            let directSuffix = firstString(rule, keys: ["直接播放链接加后缀"])
            let playTarget = resolveHref(baseOrigin: origin, raw: fallback.id, prefix: directPrefix, suffix: directSuffix)
            let epTitle = fallback.title.isEmpty ? "正片" : fallback.title
            let directLine = CmsLine(
                name: "直连播放",
                episodes: [CmsEpisode(name: epTitle, url: playTarget, headers: headers)]
            )
            return CmsVideo(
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
                lines: [directLine]
            )
        }

        let url = resolveHref(baseOrigin: origin, raw: fallback.id)
        guard url.lowercased().hasPrefix("http") else { return fallback }
        let html = try await fetchText(url, headers)
        try validateRuleDetailHtml(html, site: site)

        let reverseEpisodes: Bool = {
            let v = firstString(rule, keys: ["是否反转选集序列", "选集倒序"]).lowercased()
            return v == "1" || v == "true" || v == "是"
        }()

        let tabSel = firstString(rule, keys: ["线路列表数组规则"]).nonEmptyOr(".module-tab-item")
        let tabTitleR = firstString(rule, keys: ["线路标题"]).nonEmptyOr("Text")
        let playSel = firstString(rule, keys: ["播放列表数组规则"]).nonEmptyOr(".module-play-list")
        let epSel = firstString(rule, keys: ["选集列表数组规则"]).nonEmptyOr("a")
        let epTitleR = firstString(rule, keys: ["选集标题"]).nonEmptyOr("a&&Text")
        let epLinkR = firstString(rule, keys: ["选集链接"]).nonEmptyOr("a&&href")
        let epPre = firstString(rule, keys: ["选集链接加前缀"])
        let epSuf = firstString(rule, keys: ["选集链接加后缀"])

        let useDetailJsoup = xyqIsJsoupEnabled(rule, modeKeys: ["详情是否Jsoup写法"])
        let useEpJsoup = xyqIsJsoupEnabled(rule, modeKeys: ["选集是否Jsoup写法", "详情是否Jsoup写法"])

        var lines: [CmsLine] = []
        if !useEpJsoup {
            let tabBlocks = xbpqSplitArray(html, rule: tabSel)
            let tabNames = tabBlocks.map { xbpqBetween($0, rule: tabTitleR, stripTags: true) }.filter { !$0.isEmpty }
            let playBlocks = xbpqSplitArray(html, rule: playSel)
            for (i, block) in playBlocks.enumerated() {
                let epBlocks = xbpqSplitArray(block, rule: epSel)
                var episodes: [CmsEpisode] = []
                for (j, epBlock) in epBlocks.enumerated() {
                    let rawHref = xbpqBetween(epBlock, rule: epLinkR)
                    let lowerHref = rawHref.lowercased()
                    if rawHref.isEmpty || rawHref == "#" || lowerHref.hasPrefix("javascript:") || lowerHref.hasPrefix("magnet:") {
                        continue
                    }
                    let epName = xbpqBetween(epBlock, rule: epTitleR, stripTags: true)
                    let epUrl = resolveHref(baseOrigin: origin, raw: rawHref, prefix: epPre, suffix: epSuf)
                    guard !epUrl.isEmpty else { continue }
                    episodes.append(CmsEpisode(
                        name: epName.isEmpty ? "第\(j + 1)集" : epName,
                        url: epUrl,
                        headers: headers
                    ))
                }
                if reverseEpisodes { episodes.reverse() }
                if !episodes.isEmpty {
                    let name = i < tabNames.count ? tabNames[i] : "线路 \(lines.count + 1)"
                    lines.append(CmsLine(name: name, episodes: episodes))
                }
            }
        } else {
            let doc = SimpleHtmlParser.parse(html)
            let body = doc.bodyOrSelf()
            let tabEls = jsoupSelectAll(body, expr: tabSel)
            let tabNames = tabEls
                .map { stripHtml(jsoupSelectValue($0, expr: tabTitleR)) }
                .filter { !$0.isEmpty }

            let playEls = jsoupSelectAll(body, expr: playSel)
            for (i, playEl) in playEls.enumerated() {
                let epEls = jsoupSelectAll(playEl, expr: epSel)
                var episodes: [CmsEpisode] = []
                for (j, epEl) in epEls.enumerated() {
                    let rawHref = jsoupSelectValue(epEl, expr: epLinkR)
                    let lowerHref = rawHref.lowercased()
                    if rawHref.isEmpty
                        || rawHref == "#"
                        || lowerHref.hasPrefix("javascript:")
                        || lowerHref.hasPrefix("magnet:")
                    {
                        continue
                    }
                    let epName = stripHtml(jsoupSelectValue(epEl, expr: epTitleR))
                    let epUrl = resolveHref(baseOrigin: origin, raw: rawHref, prefix: epPre, suffix: epSuf)
                    guard !epUrl.isEmpty else { continue }
                    episodes.append(CmsEpisode(
                        name: epName.isEmpty ? "第\(j + 1)集" : epName,
                        url: epUrl,
                        headers: headers
                    ))
                }
                if reverseEpisodes { episodes.reverse() }
                if !episodes.isEmpty {
                    let name = i < tabNames.count ? tabNames[i] : "线路 \(lines.count + 1)"
                    lines.append(CmsLine(name: name, episodes: episodes))
                }
            }
        }

        let doc = SimpleHtmlParser.parse(html)
        let body = doc.bodyOrSelf()
        func extractDetailField(_ keys: [String], defaultSelector: String = "") -> String {
            let expr = firstString(rule, keys: keys).nonEmptyOr(defaultSelector)
            guard !expr.isEmpty else { return "" }
            if !useDetailJsoup {
                return xbpqBetween(html, rule: expr, stripTags: true)
            }
            return stripHtml(jsoupSelectValue(body, expr: expr))
        }

        let desc = extractDetailField(["简介详情", "详情内容", "简介"], defaultSelector: ".video-info-content&&Text")
        let actor = extractDetailField(["演员详情", "详情演员", "主演"])
        let director = extractDetailField(["导演详情", "详情导演", "导演"])
        let year = extractDetailField(["年代详情", "详情年代", "年份"])
        let area = extractDetailField(["地区详情", "详情地区", "地区"])
        let tag = extractDetailField(["类型详情", "详情类型", "类型"])

        return CmsVideo(
            id: fallback.id,
            title: fallback.title,
            poster: fallback.poster,
            remarks: fallback.remarks,
            year: year.nonEmptyOr(fallback.year),
            area: area.nonEmptyOr(fallback.area),
            actor: actor.nonEmptyOr(fallback.actor),
            director: director.nonEmptyOr(fallback.director),
            description: desc.nonEmptyOr(fallback.description),
            tag: tag.nonEmptyOr(fallback.tag),
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    // =========================================================================
    // MARK: - 3. XPath Engine (Pure-Swift XPath + `json:` dot-path)
    // =========================================================================

    private static func xpathParseCategories(_ rule: [String: Any], homeHtml: String) -> [CmsCategory] {
        var cats: [CmsCategory] = []
        if let manual = rule["cateManual"] as? [String: Any], !manual.isEmpty {
            let pairs: [(name: String, cid: String)] = manual.compactMap { k, v in
                let n = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let cid = stringVal(v)
                guard !n.isEmpty, !cid.isEmpty else { return nil }
                return (n, cid)
            }
            let sorted = pairs.sorted { lhs, rhs in
                let li = Int(lhs.cid)
                let ri = Int(rhs.cid)
                if let a = li, let b = ri, a != b { return a < b }
                if (li != nil) != (ri != nil) { return li != nil }
                if lhs.cid != rhs.cid { return lhs.cid < rhs.cid }
                return lhs.name < rhs.name
            }
            cats = sorted.map { CmsCategory(id: $0.cid, name: $0.name) }
        }
        if cats.isEmpty && !homeHtml.isEmpty {
            let cateNodeXp = firstString(rule, keys: ["cateNode"])
            if !cateNodeXp.isEmpty {
                let doc = SimpleHtmlParser.parse(homeHtml)
                let body = doc.bodyOrSelf()
                let nodes = SimpleXPathEvaluator.selectNodes(from: body, xpath: cateNodeXp)
                let nameXp = firstString(rule, keys: ["cateName"]).nonEmptyOr("/text()")
                let nameR = firstString(rule, keys: ["cateNameR"])
                let idXp = firstString(rule, keys: ["cateId"]).nonEmptyOr("/@href")
                let idR = firstString(rule, keys: ["cateIdR"])
                for node in nodes {
                    let name = stripHtml(SimpleXPathEvaluator.selectString(from: node, xpath: nameXp, regexGroup: nameR))
                    let cid = SimpleXPathEvaluator.selectString(from: node, xpath: idXp, regexGroup: idR)
                    if !name.isEmpty && !cid.isEmpty {
                        cats.append(CmsCategory(id: cid, name: name))
                    }
                }
            }
        }
        return cats
    }

    private static func xpathParseVideos(
        _ html: String,
        rule: [String: Any],
        origin: String,
        prefixKey: String
    ) -> [CmsVideo] {
        let nodeXp = firstString(rule, keys: ["\(prefixKey)VodNode", "scVodNode", "homeVodNode"])
        guard !nodeXp.isEmpty else { return [] }

        let doc = SimpleHtmlParser.parse(html)
        let body = doc.bodyOrSelf()
        let nodes = SimpleXPathEvaluator.selectNodes(from: body, xpath: nodeXp)
        guard !nodes.isEmpty else { return [] }

        let nameXp = firstString(rule, keys: ["\(prefixKey)VodName", "scVodName", "homeVodName"])
        let nameR = firstString(rule, keys: ["\(prefixKey)VodNameR", "scVodNameR", "homeVodNameR"])
        let idXp = firstString(rule, keys: ["\(prefixKey)VodId", "scVodId", "homeVodId"])
        let idR = firstString(rule, keys: ["\(prefixKey)VodIdR", "scVodIdR", "homeVodIdR"])
        let imgXp = firstString(rule, keys: ["\(prefixKey)VodImg", "scVodImg", "homeVodImg"])
        let imgR = firstString(rule, keys: ["\(prefixKey)VodImgR", "scVodImgR", "homeVodImgR"])
        let markXp = firstString(rule, keys: ["\(prefixKey)VodMark", "scVodMark", "homeVodMark"])
        let markR = firstString(rule, keys: ["\(prefixKey)VodMarkR", "scVodMarkR", "homeVodMarkR"])

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for el in nodes {
            let title = stripHtml(SimpleXPathEvaluator.selectString(from: el, xpath: nameXp, regexGroup: nameR))
            let vid = SimpleXPathEvaluator.selectString(from: el, xpath: idXp, regexGroup: idR)
            guard !title.isEmpty, !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let rawPic = SimpleXPathEvaluator.selectString(from: el, xpath: imgXp, regexGroup: imgR)
            let pic = safePic(baseOrigin: origin, raw: rawPic)
            let rem = markXp.isEmpty
                ? ""
                : stripHtml(SimpleXPathEvaluator.selectString(from: el, xpath: markXp, regexGroup: markR))
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xpathParseJsonVideos(
        _ rawJson: String,
        rule: [String: Any],
        origin: String,
        prefixKey: String
    ) -> [CmsVideo] {
        guard let data = rawJson.data(using: .utf8),
              let rootObj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            return []
        }

        let nodeSpec = firstString(rule, keys: ["\(prefixKey)VodNode", "scVodNode"])
        var items: [[String: Any]] = []
        if nodeSpec.lowercased().hasPrefix("json:") {
            let path = String(nodeSpec.dropFirst("json:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let resolved = extractJsonPath(rootObj, path: path) as? [Any] {
                items = resolved.compactMap { $0 as? [String: Any] }
            }
        }
        if items.isEmpty, let dict = rootObj as? [String: Any] {
            if let arr = (dict["list"] ?? dict["data"]) as? [Any] {
                items = arr.compactMap { $0 as? [String: Any] }
            }
        } else if items.isEmpty, let arr = rootObj as? [Any] {
            items = arr.compactMap { $0 as? [String: Any] }
        }
        guard !items.isEmpty else { return [] }

        let nameField = firstString(rule, keys: ["\(prefixKey)VodName", "scVodName"])
        let idField = firstString(rule, keys: ["\(prefixKey)VodId", "scVodId"])
        let imgField = firstString(rule, keys: ["\(prefixKey)VodImg", "scVodImg"])
        let markField = firstString(rule, keys: ["\(prefixKey)VodMark", "scVodMark"])

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for item in items {
            let title = (!nameField.isEmpty ? stringVal(extractJsonPath(item, path: nameField)) : "")
                .nonEmptyOr(firstString(item, keys: ["name", "vod_name", "title"]))
            let vid = (!idField.isEmpty ? stringVal(extractJsonPath(item, path: idField)) : "")
                .nonEmptyOr(firstString(item, keys: ["id", "vod_id"]))
            guard !title.isEmpty, !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let rawPic = (!imgField.isEmpty ? stringVal(extractJsonPath(item, path: imgField)) : "")
                .nonEmptyOr(firstString(item, keys: ["pic", "vod_pic", "img"]))
            let pic = safePic(baseOrigin: origin, raw: rawPic)
            let rem = (!markField.isEmpty ? stringVal(extractJsonPath(item, path: markField)) : "")
                .nonEmptyOr(firstString(item, keys: ["note", "vod_remarks", "remarks"]))
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xpathHome(
        site: CmsSite,
        rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let homeUrl = resolveHref(baseOrigin: origin, raw: firstString(rule, keys: ["homeUrl"]).nonEmptyOr(origin))
        var homeHtml = ""
        var videos: [CmsVideo] = []

        if homeUrl.lowercased().hasPrefix("http") {
            do {
                homeHtml = try await fetchText(homeUrl, headers)
                try checkChallenge(homeHtml, site: site)
                videos = xpathParseVideos(homeHtml, rule: rule, origin: origin, prefixKey: "home")
            } catch let verifyErr as SourceVerificationError {
                throw verifyErr
            } catch let marcoErr as MarcoError {
                throw marcoErr
            } catch {
                // Fallback to first category
            }
        }

        let cats = xpathParseCategories(rule, homeHtml: homeHtml)
        let ruleFilters = extractRuleFilters(rule, categories: cats)
        if videos.isEmpty, let firstCat = cats.first {
            let listing = try await xpathCategory(
                site: site,
                rule: rule,
                categoryId: firstCat.id,
                page: 1,
                filters: [:],
                fetchText: fetchText
            )
            videos = listing.videos
        }

        return SiteHomePayload(
            categories: cats,
            listing: CmsListing(
                page: 1,
                pageCount: videos.isEmpty ? 1 : 2,
                videos: videos,
                filters: ruleFilters
            )
        )
    }

    private static func xpathCategory(
        site: CmsSite,
        rule: [String: Any],
        categoryId: String,
        page: Int,
        filters: [String: String],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let cats = xpathParseCategories(rule, homeHtml: "")
        let ruleFilters = extractRuleFilters(rule, categories: cats)
        let activeFilter = hasActiveFilters(filters)
        let tpl = activeFilter
            ? firstString(rule, keys: ["filterUrl", "cateUrl"])
            : firstString(rule, keys: ["cateUrl", "filterUrl"])
        guard !tpl.isEmpty else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let expanded = expandUrlTemplate(tpl, cateId: categoryId, page: safePage, filters: filters)
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else {
            return CmsListing(page: safePage, pageCount: 1, videos: [], filters: ruleFilters)
        }
        let html = try await fetchText(url, headers)
        try checkChallenge(html, site: site)
        let videos = xpathParseVideos(html, rule: rule, origin: origin, prefixKey: "cate")
        return CmsListing(
            page: safePage,
            pageCount: videos.isEmpty ? safePage : safePage + 1,
            videos: videos,
            sourceFiltered: activeFilter,
            filters: ruleFilters
        )
    }

    private static func xpathSearch(
        site: CmsSite,
        rule: [String: Any],
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        var tpl = firstString(rule, keys: ["searchUrl"])
        if tpl.isEmpty && !origin.isEmpty {
            // Standard XPathMac / MacCMS suggest fallback when `searchUrl` is omitted
            tpl = "\(origin)/index.php/ajax/suggest?mid=1&wd={wd}"
        }
        guard !tpl.isEmpty else { return [] }
        let expanded = expandUrlTemplate(tpl, page: safePage, keyword: keyword)
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else { return [] }
        let raw = try await fetchText(url, headers)
        try checkChallenge(raw, site: site)

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let scNode = firstString(rule, keys: ["scVodNode"])
        if scNode.lowercased().hasPrefix("json:") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let jsonVideos = xpathParseJsonVideos(trimmed, rule: rule, origin: origin, prefixKey: "sc")
            if !jsonVideos.isEmpty {
                return jsonVideos
            }
        }
        return xpathParseVideos(raw, rule: rule, origin: origin, prefixKey: "sc")
    }

    private static func xpathDetail(
        site: CmsSite,
        rule: [String: Any],
        fallback: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let dtTpl = firstString(rule, keys: ["dtUrl"]).nonEmptyOr("{vid}")
        let detailUrl = resolveHref(baseOrigin: origin, raw: dtTpl.replacingOccurrences(of: "{vid}", with: fallback.id))
        guard detailUrl.lowercased().hasPrefix("http") else { return fallback }
        let html = try await fetchText(detailUrl, headers)
        try validateRuleDetailHtml(html, site: site)

        let doc = SimpleHtmlParser.parse(html)
        let body = doc.bodyOrSelf()

        let fromNodes = SimpleXPathEvaluator.selectNodes(from: body, xpath: firstString(rule, keys: ["dtFromNode"]))
        let fromNameXp = firstString(rule, keys: ["dtFromName"]).nonEmptyOr("/text()")
        let fromNameR = firstString(rule, keys: ["dtFromNameR"])
        let tabNames = fromNodes
            .map { stripHtml(SimpleXPathEvaluator.selectString(from: $0, xpath: fromNameXp, regexGroup: fromNameR)) }
            .filter { !$0.isEmpty }

        let urlNodes = SimpleXPathEvaluator.selectNodes(from: body, xpath: firstString(rule, keys: ["dtUrlNode"]))
        let subXp = firstString(rule, keys: ["dtUrlSubNode"]).nonEmptyOr("//a")
        let idXp = firstString(rule, keys: ["dtUrlId"]).nonEmptyOr("/@href")
        let idR = firstString(rule, keys: ["dtUrlIdR"])
        let epNameXp = firstString(rule, keys: ["dtUrlName"]).nonEmptyOr("/text()")
        let epNameR = firstString(rule, keys: ["dtUrlNameR"])
        let playTpl = firstString(rule, keys: ["playUrl"]).nonEmptyOr("{playUrl}")

        var lines: [CmsLine] = []
        for (i, urlNode) in urlNodes.enumerated() {
            let epEls = SimpleXPathEvaluator.selectNodes(from: urlNode, xpath: subXp)
            var episodes: [CmsEpisode] = []
            for (j, epEl) in epEls.enumerated() {
                let pid = SimpleXPathEvaluator.selectString(from: epEl, xpath: idXp, regexGroup: idR)
                let lowerPid = pid.lowercased()
                if pid.isEmpty || pid == "#" || lowerPid.hasPrefix("javascript:") || lowerPid.hasPrefix("magnet:") {
                    continue
                }
                let epName = stripHtml(SimpleXPathEvaluator.selectString(from: epEl, xpath: epNameXp, regexGroup: epNameR))
                let epUrl = resolveHref(baseOrigin: origin, raw: playTpl.replacingOccurrences(of: "{playUrl}", with: pid))
                guard !epUrl.isEmpty else { continue }
                episodes.append(CmsEpisode(
                    name: epName.isEmpty ? "第\(j + 1)集" : epName,
                    url: epUrl,
                    headers: headers
                ))
            }
            if !episodes.isEmpty {
                let name = i < tabNames.count ? tabNames[i] : "线路 \(lines.count + 1)"
                lines.append(CmsLine(name: name, episodes: episodes))
            }
        }

        let title = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtName"]),
            regexGroup: firstString(rule, keys: ["dtNameR"])
        ))
        let desc = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtDesc"]),
            regexGroup: firstString(rule, keys: ["dtDescR"])
        ))
        let actor = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtActor"]),
            regexGroup: firstString(rule, keys: ["dtActorR"])
        ))
        let director = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtDirector"]),
            regexGroup: firstString(rule, keys: ["dtDirectorR"])
        ))
        let year = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtYear"]),
            regexGroup: firstString(rule, keys: ["dtYearR"])
        ))
        let area = stripHtml(SimpleXPathEvaluator.selectString(
            from: body,
            xpath: firstString(rule, keys: ["dtArea"]),
            regexGroup: firstString(rule, keys: ["dtAreaR"])
        ))

        return CmsVideo(
            id: fallback.id,
            title: title.nonEmptyOr(fallback.title),
            poster: fallback.poster,
            remarks: fallback.remarks,
            year: year.nonEmptyOr(fallback.year),
            area: area.nonEmptyOr(fallback.area),
            actor: actor.nonEmptyOr(fallback.actor),
            director: director.nonEmptyOr(fallback.director),
            description: desc.nonEmptyOr(fallback.description),
            tag: fallback.tag,
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    // =========================================================================
    // MARK: - 4. XBiubiu Engine (`csp_XBiubiu` / `csp_Biubiu`)
    // =========================================================================

    private static func xbiubiuCategories(_ rule: [String: Any]) -> [CmsCategory] {
        let raw = firstString(rule, keys: ["fenlei", "分类"])
        var cats: [CmsCategory] = []
        for seg in raw.components(separatedBy: "#") {
            let trimmed = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let dollar = trimmed.firstIndex(of: "$") else { continue }
            let name = String(trimmed[..<dollar]).trimmingCharacters(in: .whitespacesAndNewlines)
            let cid = String(trimmed[trimmed.index(after: dollar)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !cid.isEmpty {
                cats.append(CmsCategory(id: cid, name: name))
            }
        }
        return cats
    }

    private static func xbiubiuSlice(
        _ text: String,
        enabledFlag: String,
        startMarker: String,
        endMarker: String
    ) -> String {
        guard enabledFlag == "1", !startMarker.isEmpty || !endMarker.isEmpty else {
            return text
        }
        let sub = xbpqSingleBetween(text, rule: "\(startMarker)&&\(endMarker)")
        return sub.isEmpty ? text : sub
    }

    private static func xbiubiuParseVideos(
        _ html: String,
        rule: [String: Any],
        origin: String,
        isSearch: Bool = false,
        isHome: Bool = false
    ) -> [CmsVideo] {
        func xKey(_ searchKeys: [String], _ homeKeys: [String], _ catKeys: [String]) -> String {
            if isSearch {
                return firstString(rule, keys: searchKeys)
            }
            if isHome {
                return firstString(rule, keys: homeKeys)
            }
            return firstString(rule, keys: catKeys)
        }

        let secondFlag = xKey(
            ["ssshifouercijiequ", "shifouercijiequ"],
            ["zhuyeshifouercijiequ", "shifouercijiequ"],
            ["fenleishifouercijiequ", "shifouercijiequ"]
        )
        let secondStart = xKey(
            ["ssjiequqian", "jiequqian"],
            ["zhuyejiequqian", "jiequqian"],
            ["fenleijiequqian", "jiequqian"]
        )
        let secondEnd = xKey(
            ["ssjiequhou", "jiequhou"],
            ["zhuyejiequhou", "jiequhou"],
            ["fenleijiequhou", "jiequhou"]
        )
        let scope = xbiubiuSlice(html, enabledFlag: secondFlag, startMarker: secondStart, endMarker: secondEnd)

        let arrStart = xKey(
            ["ssjiequshuzuqian", "jiequshuzuqian"],
            ["zhuyejiequshuzuqian", "jiequshuzuqian"],
            ["fenleijiequshuzuqian", "jiequshuzuqian"]
        )
        let arrEnd = xKey(
            ["ssjiequshuzuhou", "jiequshuzuhou"],
            ["zhuyejiequshuzuhou", "jiequshuzuhou"],
            ["fenleijiequshuzuhou", "jiequshuzuhou"]
        )
        guard !arrStart.isEmpty else { return [] }

        let titleStart = xKey(["ssbiaotiqian", "biaotiqian"], ["zhuyebiaotiqian", "biaotiqian"], ["fenleibiaotiqian", "biaotiqian"])
        let titleEnd = xKey(["ssbiaotihou", "biaotihou"], ["zhuyebiaotihou", "biaotihou"], ["fenleibiaotihou", "biaotihou"])
        let picStart = xKey(["sstupianqian", "tupianqian"], ["zhuyetupianqian", "tupianqian"], ["fenleitupianqian", "tupianqian"])
        let picEnd = xKey(["sstupianhou", "tupianhou"], ["zhuyetupianhou", "tupianhou"], ["fenleitupianhou", "tupianhou"])
        let linkStart = xKey(["sslianjieqian", "lianjieqian"], ["zhuyelianjieqian", "lianjieqian"], ["fenleilianjieqian", "lianjieqian"])
        let linkEnd = xKey(["sslianjiehou", "lianjiehou"], ["zhuyelianjiehou", "lianjiehou"], ["fenleilianjiehou", "lianjiehou"])
        let remStart = xKey(["ssfubiaotiqian", "fubiaotiqian"], ["zhuyefubiaotiqian", "fubiaotiqian"], ["fenleifubiaotiqian", "fubiaotiqian"])
        let remEnd = xKey(["ssfubiaotihou", "fubiaotihou"], ["zhuyefubiaotihou", "fubiaotihou"], ["fenleifubiaotihou", "fubiaotihou"])
        let linkPrefix = xKey(
            ["sslianjieqianzhui", "sousuohouzhui", "lianjieqianzhui"],
            ["zhuyelianjieqianzhui", "lianjieqianzhui"],
            ["fenleilianjieqianzhui", "lianjieqianzhui"]
        )
        let linkSuffix = xKey(
            ["sslianjiehouzhui", "ssljhouzhui", "lianjiehouzhui"],
            ["zhuyelianjiehouzhui", "lianjiehouzhui"],
            ["fenleilianjiehouzhui", "lianjiehouzhui"]
        )
        let picPrefix = xKey(
            ["sstupianqianzhui", "tupianqianzhui"],
            ["zhuyetupianqianzhui", "tupianqianzhui"],
            ["fenleitupianqianzhui", "tupianqianzhui"]
        )
        let picSuffix = xKey(
            ["sstupianhouzhui", "tupianhouzhui"],
            ["zhuyetupianhouzhui", "tupianhouzhui"],
            ["fenleitupianhouzhui", "tupianhouzhui"]
        )

        let chunks = xbpqSplitByPair(scope, left: arrStart, right: arrEnd)
        var out: [CmsVideo] = []
        var seen = Set<String>()
        for chunk in chunks {
            let title = stripHtml(xbpqSingleBetween(chunk, rule: "\(titleStart)&&\(titleEnd)"))
            let rawLink = xbpqSingleBetween(chunk, rule: "\(linkStart)&&\(linkEnd)")
            guard !title.isEmpty, !rawLink.isEmpty else { continue }
            if rawLink.lowercased().hasPrefix("javascript:") || rawLink == "#" { continue }
            let vid = resolveHref(baseOrigin: origin, raw: rawLink, prefix: linkPrefix, suffix: linkSuffix)
            guard !vid.isEmpty, seen.insert(vid).inserted else { continue }
            let rawPic = (!picStart.isEmpty || !picEnd.isEmpty)
                ? xbpqSingleBetween(chunk, rule: "\(picStart)&&\(picEnd)")
                : ""
            let pic = safePic(
                baseOrigin: origin,
                raw: resolveHref(baseOrigin: origin, raw: rawPic, prefix: picPrefix, suffix: picSuffix)
            )
            let rem = (!remStart.isEmpty || !remEnd.isEmpty)
                ? stripHtml(xbpqSingleBetween(chunk, rule: "\(remStart)&&\(remEnd)"))
                : ""
            out.append(CmsVideo(id: vid, title: title, poster: pic, remarks: rem))
        }
        return out
    }

    private static func xbiubiuHome(
        site: CmsSite,
        rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let cats = xbiubiuCategories(rule)
        var videos: [CmsVideo] = []

        let rawHome = firstString(rule, keys: ["shouye", "url"]).nonEmptyOr(origin)
        let homeUrl = resolveHref(baseOrigin: origin, raw: rawHome)
        if homeUrl.lowercased().hasPrefix("http") {
            do {
                let html = try await fetchText(homeUrl, headers)
                try checkChallenge(html, site: site)
                videos = xbiubiuParseVideos(html, rule: rule, origin: origin, isHome: true)
            } catch let verifyErr as SourceVerificationError {
                throw verifyErr
            } catch let marcoErr as MarcoError {
                throw marcoErr
            } catch {
                // Fallback to first category
            }
        }
        if videos.isEmpty, let firstCat = cats.first {
            let listing = try await xbiubiuCategory(
                site: site,
                rule: rule,
                categoryId: firstCat.id,
                page: 1,
                fetchText: fetchText
            )
            videos = listing.videos
        }
        return SiteHomePayload(
            categories: cats,
            listing: CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos)
        )
    }

    private static func xbiubiuCategory(
        site: CmsSite,
        rule: [String: Any],
        categoryId: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let suffix = firstString(rule, keys: ["fenleihouzhui", "houzhui"])
        let startPage = Int(firstString(rule, keys: ["qishiye"])) ?? 1
        let effectivePage = startPage == 0 ? (safePage - 1) : safePage

        let rawPath: String
        if categoryId.contains("{catePg}") || categoryId.contains("{pg}") || categoryId.contains("fypage") {
            rawPath = expandUrlTemplate(
                categoryId,
                cateId: categoryId,
                page: effectivePage,
                allowZeroPage: startPage == 0
            )
        } else if !suffix.isEmpty && categoryId.hasSuffix(suffix) {
            rawPath = categoryId
        } else {
            rawPath = "\(categoryId)\(effectivePage)\(suffix)"
        }

        let url = resolveHref(baseOrigin: origin, raw: rawPath)
        guard url.lowercased().hasPrefix("http") else {
            return CmsListing(page: safePage, pageCount: 1, videos: [])
        }
        let html = try await fetchText(url, headers)
        try checkChallenge(html, site: site)
        let videos = xbiubiuParseVideos(html, rule: rule, origin: origin)
        return CmsListing(page: safePage, pageCount: videos.isEmpty ? safePage : safePage + 1, videos: videos)
    }

    private static func xbiubiuSearch(
        site: CmsSite,
        rule: [String: Any],
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let pre = firstString(rule, keys: ["sousuoqian"])
        let suf = firstString(rule, keys: ["sousuohou"])
        guard !pre.isEmpty else { return [] }

        let encodedKw = queryEncode(keyword)
        let rawUrl = "\(pre)\(encodedKw)\(suf)"
        let url = resolveHref(baseOrigin: origin, raw: rawUrl)
        guard url.lowercased().hasPrefix("http") else { return [] }
        let body = try await fetchText(url, headers)
        try checkChallenge(body, site: site)

        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = firstString(rule, keys: ["sousuomoshi"])
        if mode == "0" || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let detailPrefix = firstString(rule, keys: ["sousuohouzhui", "sslianjieqianzhui"])
            let detailSuffix = firstString(rule, keys: ["sslianjiehouzhui", "ssljhouzhui", "houzhui"])
            let jsonVideos = parseMacCmsJsonSearch(
                trimmed,
                origin: origin,
                prefix: detailPrefix,
                suffix: detailSuffix
            )
            if !jsonVideos.isEmpty {
                return jsonVideos
            }
        }
        return xbiubiuParseVideos(body, rule: rule, origin: origin, isSearch: true)
    }

    private static func xbiubiuDetail(
        site: CmsSite,
        rule: [String: Any],
        fallback: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let detailUrl = resolveHref(baseOrigin: origin, raw: fallback.id)
        guard detailUrl.lowercased().hasPrefix("http") else { return fallback }
        let html = try await fetchText(detailUrl, headers)
        try validateRuleDetailHtml(html, site: site)

        // Optional line names (`xl*`)
        var tabNames: [String] = []
        let xlArrStart = firstString(rule, keys: ["xljiequshuzuqian"])
        let xlArrEnd = firstString(rule, keys: ["xljiequshuzuhou"])
        if !xlArrStart.isEmpty {
            let xlScope = xbiubiuSlice(
                html,
                enabledFlag: firstString(rule, keys: ["xlshifouercijiequ"]),
                startMarker: firstString(rule, keys: ["xljiequqian"]),
                endMarker: firstString(rule, keys: ["xljiequhou"])
            )
            let xlTitleStart = firstString(rule, keys: ["xlbiaotiqian"]).nonEmptyOr(">")
            let xlTitleEnd = firstString(rule, keys: ["xlbiaotihou"]).nonEmptyOr("<")
            tabNames = xbpqSplitByPair(xlScope, left: xlArrStart, right: xlArrEnd)
                .map { stripHtml(xbpqSingleBetween($0, rule: "\(xlTitleStart)&&\(xlTitleEnd)")) }
                .filter { !$0.isEmpty }
        }

        // Play list blocks (`bf*`) and episodes (`bfy*`)
        let bfScope = xbiubiuSlice(
            html,
            enabledFlag: firstString(rule, keys: ["bfshifouercijiequ"]),
            startMarker: firstString(rule, keys: ["bfjiequqian"]),
            endMarker: firstString(rule, keys: ["bfjiequhou"])
        )
        let bfArrStart = firstString(rule, keys: ["bfjiequshuzuqian"])
        let bfArrEnd = firstString(rule, keys: ["bfjiequshuzuhou"])
        let playBlocks = bfArrStart.isEmpty
            ? [bfScope]
            : xbpqSplitByPair(bfScope, left: bfArrStart, right: bfArrEnd)

        let bfyArrStart = firstString(rule, keys: ["bfyjiequshuzuqian"]).nonEmptyOr("<a")
        let bfyArrEnd = firstString(rule, keys: ["bfyjiequshuzuhou"]).nonEmptyOr("</a>")
        let epTitleStart = firstString(rule, keys: ["bfbiaotiqian"]).nonEmptyOr(">")
        let epTitleEnd = firstString(rule, keys: ["bfbiaotihou"]).nonEmptyOr("<")
        let epLinkStart = firstString(rule, keys: ["bflianjieqian"]).nonEmptyOr("href=\"")
        let epLinkEnd = firstString(rule, keys: ["bflianjiehou"]).nonEmptyOr("\"")
        let epPrefix = firstString(rule, keys: ["bfqianzhui", "bflianjieqianzhui"])
        let epSuffix = firstString(rule, keys: ["bflianjiehouzhui", "bfhouzhui"])
        let reverseEpisodes = firstString(rule, keys: ["daoxu", "bfdaoxu", "shifoudaoxu"]) == "1"

        var lines: [CmsLine] = []
        for (i, block) in playBlocks.enumerated() {
            let bfyScope = xbiubiuSlice(
                block,
                enabledFlag: firstString(rule, keys: ["bfyshifouercijiequ"]),
                startMarker: firstString(rule, keys: ["bfyjiequqian"]),
                endMarker: firstString(rule, keys: ["bfyjiequhou"])
            )
            let epChunks = xbpqSplitByPair(bfyScope, left: bfyArrStart, right: bfyArrEnd)
            var episodes: [CmsEpisode] = []
            for (j, epChunk) in epChunks.enumerated() {
                let rawHref = xbpqSingleBetween(epChunk, rule: "\(epLinkStart)&&\(epLinkEnd)")
                let lowerHref = rawHref.lowercased()
                if rawHref.isEmpty
                    || rawHref == "#"
                    || lowerHref.hasPrefix("javascript:")
                    || lowerHref.hasPrefix("magnet:")
                {
                    continue
                }
                let epName = stripHtml(xbpqSingleBetween(epChunk, rule: "\(epTitleStart)&&\(epTitleEnd)"))
                let epUrl = resolveHref(baseOrigin: origin, raw: rawHref, prefix: epPrefix, suffix: epSuffix)
                guard !epUrl.isEmpty else { continue }
                episodes.append(CmsEpisode(
                    name: epName.isEmpty ? "第\(j + 1)集" : epName,
                    url: epUrl,
                    headers: headers
                ))
            }
            if reverseEpisodes {
                episodes.reverse()
            }
            if !episodes.isEmpty {
                let name = i < tabNames.count ? tabNames[i] : "线路 \(lines.count + 1)"
                lines.append(CmsLine(name: name, episodes: episodes))
            }
        }

        func extractMeta(_ startKey: String, _ endKey: String) -> String {
            let s = firstString(rule, keys: [startKey])
            let e = firstString(rule, keys: [endKey])
            guard !s.isEmpty || !e.isEmpty else { return "" }
            return stripHtml(xbpqSingleBetween(html, rule: "\(s)&&\(e)"))
        }

        let remarks = extractMeta("zhuangtaiqian", "zhuangtaihou")
        let year = extractMeta("niandaiqian", "niandaihou")
        let area = extractMeta("diquqian", "diquhou")
        let tag = extractMeta("leixingqian", "leixinghou")
        let director = extractMeta("daoyanqian", "daoyanhou")
        let actor = extractMeta("zhuyanqian", "zhuyanhou")
        let desc = extractMeta("juqingqian", "juqinghou")

        return CmsVideo(
            id: fallback.id,
            title: fallback.title,
            poster: fallback.poster,
            remarks: remarks.nonEmptyOr(fallback.remarks),
            year: year.nonEmptyOr(fallback.year),
            area: area.nonEmptyOr(fallback.area),
            actor: actor.nonEmptyOr(fallback.actor),
            director: director.nonEmptyOr(fallback.director),
            description: desc.nonEmptyOr(fallback.description),
            tag: tag.nonEmptyOr(fallback.tag),
            doubanScore: fallback.doubanScore,
            rtScore: fallback.rtScore,
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    // =========================================================================
    // MARK: - 5. Hiker Engine (`csp_Hiker` / `csp_HikerGuard`)
    // =========================================================================

    private static func hikerIsScriptRule(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("js:") || lower.hasPrefix("x5rule:")
    }

    private static func hikerCategories(_ rule: [String: Any]) -> [CmsCategory] {
        let namesRaw = firstString(rule, keys: ["class_name", "分类名称"])
        let urlsRaw = firstString(rule, keys: ["class_url", "分类值"])
        if !namesRaw.isEmpty && !urlsRaw.isEmpty {
            let names = namesRaw.components(separatedBy: "&")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let ids = urlsRaw.components(separatedBy: "&")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var cats: [CmsCategory] = []
            for i in 0..<min(names.count, ids.count) {
                cats.append(CmsCategory(id: ids[i], name: names[i]))
            }
            if !cats.isEmpty { return cats }
        }
        return xbiubiuCategories(rule)
    }

    private static func hikerExpandUrl(
        _ template: String,
        cateId: String = "",
        page: Int = 1,
        keyword: String = "",
        filters: [String: String] = [:]
    ) -> String {
        var out = template
        // Strip optional Hiker page-1 conditional blocks like `[;page=fypage]` when page == 1
        if page <= 1, let re = try? NSRegularExpression(pattern: #"\[[^\]]*fypage[^\]]*\]"#, options: [.caseInsensitive]) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        } else {
            out = out.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        }
        // Strip `;get;utf-8;{...}` Hiker request suffix if present
        if let semiRange = out.range(of: ";get;", options: [.caseInsensitive])
            ?? out.range(of: ";post;", options: [.caseInsensitive])
        {
            out = String(out[..<semiRange.lowerBound])
        }
        if !keyword.isEmpty {
            out = out.replacingOccurrences(of: "**", with: queryEncode(keyword))
        }
        return expandUrlTemplate(
            out,
            cateId: cateId,
            page: page,
            keyword: keyword,
            filters: filters
        )
    }

    private static func hikerExtractField(
        _ node: SimpleHtmlNode,
        selector: String,
        defaultAttr: String,
        origin: String,
        isUrl: Bool = false
    ) -> String {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "*", !hikerIsScriptRule(trimmed) else { return "" }
        let parts = trimmed.components(separatedBy: "&&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lastLower = (parts.last ?? "").lowercased()
        let hasTerminalToken = lastLower == "text"
            || lastLower.hasPrefix("text!")
            || lastLower == "html"
            || lastLower == "href"
            || lastLower == "src"
            || lastLower == "title"
            || lastLower == "alt"
            || lastLower.hasPrefix("data-")
        let effectiveSelector = hasTerminalToken ? trimmed : "\(trimmed)&&\(defaultAttr)"
        let raw = jsoupSelectValue(node, expr: effectiveSelector)
        if isUrl {
            return resolveHref(baseOrigin: origin, raw: raw)
        }
        return stripHtml(raw)
    }

    private static func hikerParseVideos(
        _ html: String,
        findRule: String,
        origin: String
    ) -> [CmsVideo] {
        let trimmedRule = findRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRule.isEmpty, !hikerIsScriptRule(trimmedRule) else { return [] }
        let parts = trimmedRule.components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count >= 2 else { return [] }

        let listSel = parts[0]
        let titleSel = parts.count > 1 ? parts[1] : ""
        let picSel: String
        let descSel: String
        let urlSel: String
        if parts.count >= 5 {
            picSel = parts[2]
            descSel = parts[3]
            urlSel = parts[4]
        } else if parts.count == 4 {
            picSel = parts[2]
            descSel = ""
            urlSel = parts[3]
        } else if parts.count == 3 {
            picSel = ""
            descSel = ""
            urlSel = parts[2]
        } else {
            picSel = ""
            descSel = ""
            urlSel = "a&&href"
        }

        let doc = SimpleHtmlParser.parse(html)
        let body = doc.bodyOrSelf()
        let items = jsoupSelectAll(body, expr: listSel)
        var out: [CmsVideo] = []
        var seen = Set<String>()
        for itemNode in items {
            let title = hikerExtractField(itemNode, selector: titleSel, defaultAttr: "Text", origin: origin)
            let link = hikerExtractField(itemNode, selector: urlSel, defaultAttr: "href", origin: origin, isUrl: true)
            guard !title.isEmpty, !link.isEmpty else { continue }
            if link.lowercased().hasPrefix("javascript:") || link == "#" { continue }
            guard seen.insert(link).inserted else { continue }
            let picRaw = hikerExtractField(itemNode, selector: picSel, defaultAttr: "src", origin: origin, isUrl: true)
            let pic = safePic(baseOrigin: origin, raw: picRaw)
            let desc = hikerExtractField(itemNode, selector: descSel, defaultAttr: "Text", origin: origin)
            out.append(CmsVideo(id: link, title: title, poster: pic, remarks: desc))
        }
        return out
    }

    private static func hikerHome(
        site: CmsSite,
        rule: [String: Any],
        fetchText: CspTextFetcher
    ) async throws -> SiteHomePayload {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let cats = hikerCategories(rule)
        let findRule = firstString(rule, keys: ["home_find_rule", "find_rule"])
        var videos: [CmsVideo] = []

        let rawTemplate = firstString(rule, keys: ["homeUrl", "home_url", "url"])
        let firstCid = cats.first?.id ?? ""
        let expanded = rawTemplate.isEmpty ? origin : hikerExpandUrl(rawTemplate, cateId: firstCid, page: 1)
        let homeUrl = resolveHref(baseOrigin: origin, raw: expanded)
        if homeUrl.lowercased().hasPrefix("http"), !hikerIsScriptRule(findRule), !findRule.isEmpty {
            do {
                let html = try await fetchText(homeUrl, headers)
                try checkChallenge(html, site: site)
                videos = hikerParseVideos(html, findRule: findRule, origin: origin)
            } catch let verifyErr as SourceVerificationError {
                throw verifyErr
            } catch let marcoErr as MarcoError {
                throw marcoErr
            } catch {
                // Fallback to first category below
            }
        }
        if videos.isEmpty, let firstCat = cats.first {
            let listing = try await hikerCategory(
                site: site,
                rule: rule,
                categoryId: firstCat.id,
                page: 1,
                filters: [:],
                fetchText: fetchText
            )
            videos = listing.videos
        }
        return SiteHomePayload(
            categories: cats,
            listing: CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos)
        )
    }

    private static func hikerCategory(
        site: CmsSite,
        rule: [String: Any],
        categoryId: String,
        page: Int,
        filters: [String: String],
        fetchText: CspTextFetcher
    ) async throws -> CmsListing {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let findRule = firstString(rule, keys: ["find_rule"])
        guard !findRule.isEmpty, !hikerIsScriptRule(findRule) else {
            return CmsListing(page: safePage, pageCount: 1, videos: [])
        }
        let template = firstString(rule, keys: ["url", "class_url_template"])
        guard !template.isEmpty else {
            return CmsListing(page: safePage, pageCount: 1, videos: [])
        }
        let expanded = hikerExpandUrl(template, cateId: categoryId, page: safePage, filters: filters)
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else {
            return CmsListing(page: safePage, pageCount: 1, videos: [])
        }
        let html = try await fetchText(url, headers)
        try checkChallenge(html, site: site)
        let videos = hikerParseVideos(html, findRule: findRule, origin: origin)
        return CmsListing(page: safePage, pageCount: videos.isEmpty ? safePage : safePage + 1, videos: videos)
    }

    private static func hikerSearch(
        site: CmsSite,
        rule: [String: Any],
        keyword: String,
        page: Int,
        fetchText: CspTextFetcher
    ) async throws -> [CmsVideo] {
        let safePage = max(1, page)
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let searchTpl = firstString(rule, keys: ["search_url", "searchUrl"])
        guard !searchTpl.isEmpty else { return [] }
        let expanded = hikerExpandUrl(searchTpl, page: safePage, keyword: keyword)
        let url = resolveHref(baseOrigin: origin, raw: expanded)
        guard url.lowercased().hasPrefix("http") else { return [] }
        let body = try await fetchText(url, headers)
        try checkChallenge(body, site: site)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let jsonVideos = parseMacCmsJsonSearch(trimmed, origin: origin, prefix: "", suffix: "")
            if !jsonVideos.isEmpty { return jsonVideos }
        }
        let searchRule = firstString(rule, keys: ["searchFind", "search_find_rule", "find_rule"])
        return hikerParseVideos(body, findRule: searchRule, origin: origin)
    }

    private static func hikerDetail(
        site: CmsSite,
        rule: [String: Any],
        fallback: CmsVideo,
        fetchText: CspTextFetcher
    ) async throws -> CmsVideo {
        let origin = originOf(rule)
        let headers = headersForRule(site: site, rule: rule, refererOrigin: origin)
        let detailUrl = resolveHref(baseOrigin: origin, raw: fallback.id)
        guard detailUrl.lowercased().hasPrefix("http") else { return fallback }
        let html = try await fetchText(detailUrl, headers)
        try validateRuleDetailHtml(html, site: site)

        var lines: [CmsLine] = []
        let detailRule = firstString(rule, keys: ["sdetail_find_rule", "detail_find_rule"])
        if !detailRule.isEmpty && !hikerIsScriptRule(detailRule) && detailRule != "*" {
            let parsed = hikerParseVideos(html, findRule: detailRule, origin: origin)
            if !parsed.isEmpty {
                let eps = parsed.enumerated().map { idx, item in
                    CmsEpisode(
                        name: item.title.isEmpty ? "第\(idx + 1)集" : item.title,
                        url: item.id,
                        headers: headers
                    )
                }
                lines.append(CmsLine(name: "默认线路", episodes: eps))
            }
        }

        if lines.isEmpty {
            // Declarative fallback: harvest common play links from anchor tags
            let doc = SimpleHtmlParser.parse(html)
            let anchors = jsoupSelectAll(doc.bodyOrSelf(), expr: "a")
            var episodes: [CmsEpisode] = []
            var seen = Set<String>()
            for a in anchors {
                let rawHref = jsoupSelectValue(a, expr: "a&&href")
                let lower = rawHref.lowercased()
                guard !rawHref.isEmpty,
                      lower.contains("/vodplay/") || lower.contains("/play/") || lower.contains(".m3u8") || lower.contains(".mp4")
                else { continue }
                let fullUrl = resolveHref(baseOrigin: origin, raw: rawHref)
                guard !fullUrl.isEmpty, seen.insert(fullUrl).inserted else { continue }
                let title = stripHtml(jsoupSelectValue(a, expr: "a&&Text"))
                episodes.append(CmsEpisode(
                    name: title.isEmpty ? "第\(episodes.count + 1)集" : title,
                    url: fullUrl,
                    headers: headers
                ))
            }
            if !episodes.isEmpty {
                lines.append(CmsLine(name: "默认线路", episodes: episodes))
            }
        }

        return CmsVideo(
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
            lines: lines.isEmpty ? fallback.lines : lines
        )
    }

    // MARK: - Shared JSON / String Utilities

    private static func parseMacCmsJsonSearch(
        _ trimmedBody: String,
        origin: String,
        prefix: String,
        suffix: String
    ) -> [CmsVideo] {
        if let listing = try? CmsParser.parseListing(trimmedBody), !listing.videos.isEmpty {
            return listing.videos
        }
        guard let data = trimmedBody.data(using: .utf8),
              let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            return []
        }
        let items: [[String: Any]]
        if let obj = decoded as? [String: Any] {
            if let list = obj["list"] as? [[String: Any]] {
                items = list
            } else if let dataArr = obj["data"] as? [[String: Any]] {
                items = dataArr
            } else if let listAny = (obj["list"] ?? obj["data"]) as? [Any] {
                items = listAny.compactMap { $0 as? [String: Any] }
            } else {
                items = []
            }
        } else if let arr = decoded as? [Any] {
            items = arr.compactMap { $0 as? [String: Any] }
        } else {
            items = []
        }

        var out: [CmsVideo] = []
        var seen = Set<String>()
        for item in items {
            let rawId = firstString(item, keys: ["id", "vod_id"])
            let name = firstString(item, keys: ["name", "vod_name", "title"])
            guard !rawId.isEmpty, !name.isEmpty else { continue }
            let fullId = resolveHref(baseOrigin: origin, raw: rawId, prefix: prefix, suffix: suffix)
            guard !fullId.isEmpty, seen.insert(fullId).inserted else { continue }
            let pic = safePic(baseOrigin: origin, raw: firstString(item, keys: ["pic", "vod_pic", "img"]))
            let rem = firstString(item, keys: ["vod_remarks", "remarks", "note"])
            out.append(CmsVideo(id: fullId, title: name, poster: pic, remarks: rem))
        }
        return out
    }

    private static func extractJsonPath(_ root: Any, path: String) -> Any? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return root }
        var current: Any? = root
        for rawSeg in trimmed.components(separatedBy: ".") {
            let seg = rawSeg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seg.isEmpty else { continue }
            if let dict = current as? [String: Any] {
                current = dict[seg]
            } else if let arr = current as? [Any], let idx = Int(seg), idx >= 0, idx < arr.count {
                current = arr[idx]
            } else {
                return nil
            }
        }
        return current
    }

    private static func matchesRegex(_ text: String, pattern: String, caseInsensitive: Bool = true) -> Bool {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let re = try? NSRegularExpression(pattern: pattern, options: opts) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func stripHtml(_ input: String) -> String {
        var s = input
        if let re = try? NSRegularExpression(pattern: #"<[^>]*>"#) {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        }
        s = decodeHtmlEntities(s)
        if let ws = try? NSRegularExpression(pattern: #"\s+"#) {
            s = ws.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func decodeHtmlEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var s = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")

        if s.contains("&#"),
           let re = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|\d+);"#)
        {
            let matches = re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for m in matches {
                guard let fullR = Range(m.range, in: s),
                      let codeR = Range(m.range(at: 1), in: s)
                else { continue }
                let token = String(s[codeR])
                let codePoint: UInt32?
                if token.hasPrefix("x") || token.hasPrefix("X") {
                    codePoint = UInt32(token.dropFirst(), radix: 16)
                } else {
                    codePoint = UInt32(token, radix: 10)
                }
                if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                    s.replaceSubrange(fullR, with: String(scalar))
                }
            }
        }
        return s
    }

    private static func decodeBase64Flexible(_ raw: String) -> Data? {
        var b64 = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        b64 = b64.components(separatedBy: .whitespacesAndNewlines).joined()
        let rem = b64.count % 4
        if rem != 0 {
            b64.append(String(repeating: "=", count: 4 - rem))
        }
        return Data(base64Encoded: b64)
    }

    private static func decodePercentOrUnescape(_ input: String) -> String {
        if let decoded = input.removingPercentEncoding {
            return decoded
        }
        return input
    }

    private static func firstString(_ dict: [String: Any], keys: [String]) -> String {
        for k in keys {
            let v = stringVal(dict[k])
            if !v.isEmpty { return v }
        }
        return ""
    }

    private static func stringVal(_ any: Any?) -> String {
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

    private static func pathComponentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

// =============================================================================
// MARK: - Pure-Swift Lightweight HTML DOM Parser
// =============================================================================

private final class SimpleHtmlNode {
    let tag: String
    let isText: Bool
    var textValue: String
    var attributes: [String: String]
    var children: [SimpleHtmlNode] = []
    weak var parent: SimpleHtmlNode?
    var rawInnerHtml: String = ""

    init(tag: String, isText: Bool = false, textValue: String = "", attributes: [String: String] = [:]) {
        self.tag = tag
        self.isText = isText
        self.textValue = textValue
        self.attributes = attributes
    }

    var elementChildren: [SimpleHtmlNode] {
        children.filter { !$0.isText }
    }

    var classes: [String] {
        guard let raw = attributes["class"], !raw.isEmpty else { return [] }
        return raw.split { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }.map(String.init)
    }

    var textContent: String {
        textContent(excludingSelectors: [])
    }

    func textContent(excludingSelectors excludes: [String]) -> String {
        if isText { return textValue }
        var parts: [String] = []
        collectText(into: &parts, excludes: excludes, isRoot: true)
        return parts.joined()
    }

    var directTextContent: String {
        if isText { return textValue }
        return children.filter { $0.isText }.map { $0.textValue }.joined()
    }

    private func collectText(into out: inout [String], excludes: [String], isRoot: Bool) {
        if isText {
            out.append(textValue)
            return
        }
        if !isRoot {
            if tag == "script" || tag == "style" { return }
            for ex in excludes {
                if SimpleCssSelector.matchesSingle(self, selector: ex) {
                    return
                }
            }
        }
        for child in children {
            child.collectText(into: &out, excludes: excludes, isRoot: false)
        }
    }

    var innerHtml: String {
        if !rawInnerHtml.isEmpty { return rawInnerHtml }
        var out = ""
        for child in children {
            if child.isText {
                out.append(child.textValue)
            } else {
                out.append("<\(child.tag)")
                for (k, v) in child.attributes {
                    out.append(" \(k)=\"\(v)\"")
                }
                out.append(">\(child.innerHtml)</\(child.tag)>")
            }
        }
        return out
    }

    func bodyOrSelf() -> SimpleHtmlNode {
        if let body = findFirstTag("body") {
            return body
        }
        return self
    }

    func findFirstTag(_ targetTag: String) -> SimpleHtmlNode? {
        if !isText && tag == targetTag { return self }
        for child in children where !child.isText {
            if let hit = child.findFirstTag(targetTag) { return hit }
        }
        return nil
    }

    func appendChild(_ child: SimpleHtmlNode) {
        child.parent = self
        children.append(child)
    }

    func allDescendants(includeSelf: Bool) -> [SimpleHtmlNode] {
        var result: [SimpleHtmlNode] = []
        func walk(_ node: SimpleHtmlNode, addSelf: Bool) {
            if addSelf && !node.isText && node.tag != "#document" {
                result.append(node)
            }
            for child in node.children where !child.isText {
                walk(child, addSelf: true)
            }
        }
        walk(self, addSelf: includeSelf)
        return result
    }
}

private enum SimpleHtmlParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img",
        "input", "link", "meta", "param", "source", "track", "wbr",
    ]
    private static let rawTextTags: Set<String> = ["script", "style", "textarea", "title"]
    private static let maxDepth = 256

    static func parse(_ html: String) -> SimpleHtmlNode {
        let root = SimpleHtmlNode(tag: "#document")
        let scalars = Array(html.unicodeScalars)
        let n = scalars.count
        var i = 0

        // Stack entries track (node, innerHtmlStartIndex)
        var stack: [(node: SimpleHtmlNode, contentStart: Int)] = [(root, 0)]

        func slice(_ start: Int, _ end: Int) -> String {
            guard start < end, start >= 0, end <= n else { return "" }
            return String(String.UnicodeScalarView(scalars[start..<end]))
        }

        func isSpace(_ s: UnicodeScalar) -> Bool {
            s == " " || s == "\t" || s == "\n" || s == "\r" || s == "\u{000C}"
        }

        func isAsciiAlpha(_ s: UnicodeScalar) -> Bool {
            (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122)
        }

        func isTagNameChar(_ s: UnicodeScalar) -> Bool {
            isAsciiAlpha(s) || (s.value >= 48 && s.value <= 57) || s == "-" || s == "_" || s == ":"
        }

        func popToTag(_ closeTag: String, closeTagStart: Int) {
            let limit = max(1, stack.count - 24)
            var idx = stack.count - 1
            while idx >= limit {
                if stack[idx].node.tag == closeTag {
                    for popIdx in stride(from: stack.count - 1, through: idx, by: -1) {
                        let entry = stack.removeLast()
                        if popIdx == idx {
                            entry.node.rawInnerHtml = slice(entry.contentStart, closeTagStart)
                        }
                    }
                    return
                }
                idx -= 1
            }
        }

        func autoCloseIfNeeded(for openingTag: String, at pos: Int) {
            guard stack.count > 1 else { return }
            let topTag = stack.last!.node.tag
            if openingTag == "li" && topTag == "li" {
                let entry = stack.removeLast()
                entry.node.rawInnerHtml = slice(entry.contentStart, pos)
            } else if openingTag == "p" && topTag == "p" {
                let entry = stack.removeLast()
                entry.node.rawInnerHtml = slice(entry.contentStart, pos)
            } else if (openingTag == "dt" || openingTag == "dd") && (topTag == "dt" || topTag == "dd") {
                let entry = stack.removeLast()
                entry.node.rawInnerHtml = slice(entry.contentStart, pos)
            } else if openingTag == "tr" && topTag == "tr" {
                let entry = stack.removeLast()
                entry.node.rawInnerHtml = slice(entry.contentStart, pos)
            } else if (openingTag == "td" || openingTag == "th") && (topTag == "td" || topTag == "th") {
                let entry = stack.removeLast()
                entry.node.rawInnerHtml = slice(entry.contentStart, pos)
            }
        }

        while i < n {
            if scalars[i] == "<" {
                let tagStart = i

                // HTML Comment `<!-- ... -->`
                if i + 3 < n && scalars[i + 1] == "!" && scalars[i + 2] == "-" && scalars[i + 3] == "-" {
                    i += 4
                    while i + 2 < n {
                        if scalars[i] == "-" && scalars[i + 1] == "-" && scalars[i + 2] == ">" {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    if i + 2 >= n { i = n }
                    continue
                }

                // Declaration / PI `<!...>` or `<?...>`
                if i + 1 < n && (scalars[i + 1] == "!" || scalars[i + 1] == "?") {
                    i += 2
                    while i < n && scalars[i] != ">" { i += 1 }
                    if i < n { i += 1 }
                    continue
                }

                // Closing tag `</tag>`
                if i + 1 < n && scalars[i + 1] == "/" {
                    i += 2
                    while i < n && isSpace(scalars[i]) { i += 1 }
                    let nameStart = i
                    while i < n && isTagNameChar(scalars[i]) { i += 1 }
                    let closeName = slice(nameStart, i).lowercased()
                    while i < n && scalars[i] != ">" { i += 1 }
                    if i < n { i += 1 }
                    if !closeName.isEmpty {
                        popToTag(closeName, closeTagStart: tagStart)
                    }
                    continue
                }

                // Opening tag `<tag ...>`
                if i + 1 < n && isAsciiAlpha(scalars[i + 1]) {
                    i += 1
                    let nameStart = i
                    while i < n && isTagNameChar(scalars[i]) { i += 1 }
                    let tagName = slice(nameStart, i).lowercased()

                    var attrs: [String: String] = [:]
                    var selfClosing = false

                    while i < n {
                        while i < n && isSpace(scalars[i]) { i += 1 }
                        if i >= n { break }
                        if scalars[i] == ">" {
                            i += 1
                            break
                        }
                        if scalars[i] == "/" {
                            selfClosing = true
                            i += 1
                            if i < n && scalars[i] == ">" {
                                i += 1
                                break
                            }
                            continue
                        }

                        let attrStart = i
                        while i < n && !isSpace(scalars[i]) && scalars[i] != "=" && scalars[i] != ">" && scalars[i] != "/" {
                            i += 1
                        }
                        let attrName = slice(attrStart, i).lowercased()
                        while i < n && isSpace(scalars[i]) { i += 1 }

                        var attrVal = ""
                        if i < n && scalars[i] == "=" {
                            i += 1
                            while i < n && isSpace(scalars[i]) { i += 1 }
                            if i < n && (scalars[i] == "\"" || scalars[i] == "'") {
                                let quote = scalars[i]
                                i += 1
                                let valStart = i
                                while i < n && scalars[i] != quote { i += 1 }
                                attrVal = CspRuleEngines.decodeHtmlEntities(slice(valStart, i))
                                if i < n { i += 1 }
                            } else {
                                let valStart = i
                                while i < n && !isSpace(scalars[i]) && scalars[i] != ">" { i += 1 }
                                attrVal = CspRuleEngines.decodeHtmlEntities(slice(valStart, i))
                            }
                        }
                        if !attrName.isEmpty {
                            attrs[attrName] = attrVal
                        }
                    }

                    autoCloseIfNeeded(for: tagName, at: tagStart)
                    let node = SimpleHtmlNode(tag: tagName, attributes: attrs)
                    stack.last?.node.appendChild(node)

                    if rawTextTags.contains(tagName) && !selfClosing {
                        let rawStart = i
                        let closingNeedle = Array("</\(tagName)".unicodeScalars)
                        let needleLen = closingNeedle.count
                        var foundEnd = n
                        var scan = i
                        while scan + needleLen <= n {
                            var matched = true
                            for k in 0..<needleLen {
                                let s1 = scalars[scan + k]
                                let lower1 = (s1.value >= 65 && s1.value <= 90)
                                    ? UnicodeScalar(s1.value + 32)!
                                    : s1
                                if lower1 != closingNeedle[k] {
                                    matched = false
                                    break
                                }
                            }
                            if matched {
                                foundEnd = scan
                                break
                            }
                            scan += 1
                        }
                        let rawBody = slice(rawStart, foundEnd)
                        node.rawInnerHtml = rawBody
                        if !rawBody.isEmpty {
                            node.appendChild(SimpleHtmlNode(
                                tag: "",
                                isText: true,
                                textValue: CspRuleEngines.decodeHtmlEntities(rawBody)
                            ))
                        }
                        i = foundEnd
                        if i < n {
                            while i < n && scalars[i] != ">" { i += 1 }
                            if i < n { i += 1 }
                        }
                    } else if !selfClosing && !voidTags.contains(tagName) && stack.count < maxDepth {
                        stack.append((node, i))
                    }
                    continue
                }

                // Stray `<` as literal text
                stack.last?.node.appendChild(SimpleHtmlNode(tag: "", isText: true, textValue: "<"))
                i += 1
            } else {
                let textStart = i
                while i < n && scalars[i] != "<" { i += 1 }
                let rawText = slice(textStart, i)
                if !rawText.isEmpty {
                    let decoded = CspRuleEngines.decodeHtmlEntities(rawText)
                    stack.last?.node.appendChild(SimpleHtmlNode(tag: "", isText: true, textValue: decoded))
                }
            }
        }

        return root
    }
}

// =============================================================================
// MARK: - Pure-Swift CSS Selector Engine (JSoup-compatible)
// =============================================================================

private enum SimpleCssSelector {
    enum Combinator {
        case descendant
        case child
        case adjacentSibling
        case generalSibling
    }

    enum AttrOperator {
        case exists
        case equals
        case contains
        case prefix
        case suffix
        case word
        case dashPrefix
    }

    struct AttrMatcher {
        let name: String
        let op: AttrOperator
        let value: String
    }

    enum PseudoMatcher {
        case firstChild
        case lastChild
        case firstOfType
        case lastOfType
        case nthChild(String)
        case nthOfType(String)
        case eq(Int)
        case gt(Int)
        case lt(Int)
        case notSelector(String)
        case containsText(String)
        case containsOwn(String)
        case empty
    }

    struct CompoundSelector {
        var tag: String? // nil or "*" means any tag
        var id: String?
        var classes: [String] = []
        var attrs: [AttrMatcher] = []
        var pseudos: [PseudoMatcher] = []
    }

    struct SelectorStep {
        let combinator: Combinator? // nil for first step
        let compound: CompoundSelector
    }

    static func selectFirst(in root: SimpleHtmlNode, selector: String, includeSelf: Bool) -> SimpleHtmlNode? {
        selectAll(in: root, selector: selector, includeSelf: includeSelf).first
    }

    static func selectAll(in root: SimpleHtmlNode, selector: String, includeSelf: Bool) -> [SimpleHtmlNode] {
        let groups = splitTopLevel(selector, separator: ",")
        guard !groups.isEmpty else { return [] }

        var allResults: [SimpleHtmlNode] = []
        var seen = Set<ObjectIdentifier>()

        for group in groups {
            let steps = parseSteps(group)
            guard !steps.isEmpty else { continue }
            let matched = evaluate(steps: steps, root: root, includeSelf: includeSelf)
            for node in matched {
                if seen.insert(ObjectIdentifier(node)).inserted {
                    allResults.append(node)
                }
            }
        }
        return allResults
    }

    static func matchesSingle(_ node: SimpleHtmlNode, selector: String) -> Bool {
        let groups = splitTopLevel(selector, separator: ",")
        for group in groups {
            let steps = parseSteps(group)
            guard let last = steps.last else { continue }
            if steps.count == 1 {
                if matchesCompound(node, last.compound) { return true }
            } else {
                if matchesStepsUpward(node: node, steps: steps, stepIndex: steps.count - 1) {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesStepsUpward(node: SimpleHtmlNode, steps: [SelectorStep], stepIndex: Int) -> Bool {
        guard matchesCompound(node, steps[stepIndex].compound) else { return false }
        if stepIndex == 0 { return true }
        guard let comb = steps[stepIndex].combinator else { return true }
        let prevIdx = stepIndex - 1

        switch comb {
        case .child:
            guard let parent = node.parent, parent.tag != "#document" else { return false }
            return matchesStepsUpward(node: parent, steps: steps, stepIndex: prevIdx)
        case .descendant:
            var ancestor = node.parent
            while let a = ancestor, a.tag != "#document" {
                if matchesStepsUpward(node: a, steps: steps, stepIndex: prevIdx) { return true }
                ancestor = a.parent
            }
            return false
        case .adjacentSibling:
            guard let parent = node.parent else { return false }
            let siblings = parent.elementChildren
            guard let idx = siblings.firstIndex(where: { $0 === node }), idx > 0 else { return false }
            return matchesStepsUpward(node: siblings[idx - 1], steps: steps, stepIndex: prevIdx)
        case .generalSibling:
            guard let parent = node.parent else { return false }
            let siblings = parent.elementChildren
            guard let idx = siblings.firstIndex(where: { $0 === node }), idx > 0 else { return false }
            for i in stride(from: idx - 1, through: 0, by: -1) {
                if matchesStepsUpward(node: siblings[i], steps: steps, stepIndex: prevIdx) { return true }
            }
            return false
        }
    }

    private static func evaluate(
        steps: [SelectorStep],
        root: SimpleHtmlNode,
        includeSelf: Bool
    ) -> [SimpleHtmlNode] {
        guard let first = steps.first else { return [] }
        let initialPool = root.allDescendants(includeSelf: includeSelf)
        var current = filterByStep(candidates: initialPool, compound: first.compound)

        for idx in 1..<steps.count {
            guard !current.isEmpty else { return [] }
            let step = steps[idx]
            let comb = step.combinator ?? .descendant
            var nextCandidates: [SimpleHtmlNode] = []
            var seen = Set<ObjectIdentifier>()

            for anchor in current {
                let rawList: [SimpleHtmlNode]
                switch comb {
                case .descendant:
                    rawList = anchor.allDescendants(includeSelf: false)
                case .child:
                    rawList = anchor.elementChildren
                case .adjacentSibling:
                    if let parent = anchor.parent {
                        let sibs = parent.elementChildren
                        if let pos = sibs.firstIndex(where: { $0 === anchor }), pos + 1 < sibs.count {
                            rawList = [sibs[pos + 1]]
                        } else {
                            rawList = []
                        }
                    } else {
                        rawList = []
                    }
                case .generalSibling:
                    if let parent = anchor.parent {
                        let sibs = parent.elementChildren
                        if let pos = sibs.firstIndex(where: { $0 === anchor }), pos + 1 < sibs.count {
                            rawList = Array(sibs[(pos + 1)...])
                        } else {
                            rawList = []
                        }
                    } else {
                        rawList = []
                    }
                }

                for cand in rawList {
                    if seen.insert(ObjectIdentifier(cand)).inserted {
                        nextCandidates.append(cand)
                    }
                }
            }
            current = filterByStep(candidates: nextCandidates, compound: step.compound)
        }
        return current
    }

    private static func filterByStep(
        candidates: [SimpleHtmlNode],
        compound: CompoundSelector
    ) -> [SimpleHtmlNode] {
        var matched = candidates.filter { matchesCompound($0, compound) }
        for pseudo in compound.pseudos {
            switch pseudo {
            case .eq(let rawIdx):
                let idx = rawIdx < 0 ? matched.count + rawIdx : rawIdx
                if idx >= 0 && idx < matched.count {
                    matched = [matched[idx]]
                } else {
                    matched = []
                }
            case .gt(let rawIdx):
                if rawIdx + 1 < matched.count {
                    matched = Array(matched[max(0, rawIdx + 1)...])
                } else {
                    matched = []
                }
            case .lt(let rawIdx):
                if rawIdx > 0 {
                    matched = Array(matched.prefix(rawIdx))
                } else {
                    matched = []
                }
            default:
                break
            }
        }
        return matched
    }

    private static func matchesCompound(_ node: SimpleHtmlNode, _ c: CompoundSelector) -> Bool {
        if node.isText || node.tag == "#document" { return false }
        if let tag = c.tag, !tag.isEmpty, tag != "*", node.tag != tag.lowercased() {
            return false
        }
        if let id = c.id, node.attributes["id"] != id {
            return false
        }
        if !c.classes.isEmpty {
            let nodeClasses = Set(node.classes)
            for cls in c.classes where !nodeClasses.contains(cls) {
                return false
            }
        }
        for attr in c.attrs {
            let val = node.attributes[attr.name]
            switch attr.op {
            case .exists:
                if val == nil { return false }
            case .equals:
                if val != attr.value { return false }
            case .contains:
                guard let v = val, v.contains(attr.value) else { return false }
            case .prefix:
                guard let v = val, v.hasPrefix(attr.value) else { return false }
            case .suffix:
                guard let v = val, v.hasSuffix(attr.value) else { return false }
            case .word:
                guard let v = val else { return false }
                let words = v.split { $0.isWhitespace }.map(String.init)
                if !words.contains(attr.value) { return false }
            case .dashPrefix:
                guard let v = val, v == attr.value || v.hasPrefix("\(attr.value)-") else { return false }
            }
        }
        for pseudo in c.pseudos {
            switch pseudo {
            case .eq, .gt, .lt:
                // Handled at list level in `filterByStep`
                continue
            case .firstChild:
                guard let siblings = node.parent?.elementChildren, siblings.first === node else { return false }
            case .lastChild:
                guard let siblings = node.parent?.elementChildren, siblings.last === node else { return false }
            case .firstOfType:
                guard let siblings = node.parent?.elementChildren.filter({ $0.tag == node.tag }),
                      siblings.first === node
                else { return false }
            case .lastOfType:
                guard let siblings = node.parent?.elementChildren.filter({ $0.tag == node.tag }),
                      siblings.last === node
                else { return false }
            case .nthChild(let expr):
                guard let siblings = node.parent?.elementChildren,
                      let pos = siblings.firstIndex(where: { $0 === node })
                else { return false }
                if !matchesNthExpression(expr, index1Based: pos + 1, total: siblings.count) {
                    return false
                }
            case .nthOfType(let expr):
                guard let siblings = node.parent?.elementChildren.filter({ $0.tag == node.tag }),
                      let pos = siblings.firstIndex(where: { $0 === node })
                else { return false }
                if !matchesNthExpression(expr, index1Based: pos + 1, total: siblings.count) {
                    return false
                }
            case .notSelector(let inner):
                if matchesSingle(node, selector: inner) { return false }
            case .containsText(let needle):
                if !node.textContent.contains(needle) { return false }
            case .containsOwn(let needle):
                if !node.directTextContent.contains(needle) { return false }
            case .empty:
                if !node.elementChildren.isEmpty || !node.textContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return false
                }
            }
        }
        return true
    }

    private static func matchesNthExpression(_ raw: String, index1Based: Int, total: Int) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s == "odd" { return index1Based % 2 == 1 }
        if s == "even" { return index1Based % 2 == 0 }
        if s == "last" { return index1Based == total }
        if let exact = Int(s) {
            return index1Based == exact
        }
        // `an+b` / `an-b` / `an` / `n+b`
        let compact = s.replacingOccurrences(of: " ", with: "")
        if let nIdx = compact.firstIndex(of: "n") {
            let aPart = String(compact[..<nIdx])
            let bPart = String(compact[compact.index(after: nIdx)...])
            let a: Int
            if aPart.isEmpty || aPart == "+" {
                a = 1
            } else if aPart == "-" {
                a = -1
            } else if let parsedA = Int(aPart) {
                a = parsedA
            } else {
                return false
            }
            let b = bPart.isEmpty ? 0 : (Int(bPart) ?? 0)
            if a == 0 { return index1Based == b }
            let diff = index1Based - b
            return diff % a == 0 && (diff / a) >= 0
        }
        return false
    }

    // MARK: CSS Selector Tokenizer & Parser

    private static func splitTopLevel(_ input: String, separator: Character) -> [String] {
        var out: [String] = []
        var current = ""
        var bracketDepth = 0
        var parenDepth = 0
        var quote: Character?

        for ch in input {
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
                continue
            }
            if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
            else if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth = max(0, parenDepth - 1) }

            if ch == separator && bracketDepth == 0 && parenDepth == 0 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { out.append(trimmed) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { out.append(trimmed) }
        return out
    }

    private static func parseSteps(_ selector: String) -> [SelectorStep] {
        let chars = Array(selector.trimmingCharacters(in: .whitespacesAndNewlines))
        let n = chars.count
        var i = 0
        var steps: [SelectorStep] = []
        var pendingCombinator: Combinator?

        while i < n {
            // Collect whitespace and explicit combinators (`>`, `+`, `~`)
            var sawSpace = false
            while i < n && chars[i].isWhitespace {
                sawSpace = true
                i += 1
            }
            if i >= n { break }

            if !steps.isEmpty {
                if chars[i] == ">" {
                    pendingCombinator = .child
                    i += 1
                    while i < n && chars[i].isWhitespace { i += 1 }
                } else if chars[i] == "+" {
                    pendingCombinator = .adjacentSibling
                    i += 1
                    while i < n && chars[i].isWhitespace { i += 1 }
                } else if chars[i] == "~" {
                    pendingCombinator = .generalSibling
                    i += 1
                    while i < n && chars[i].isWhitespace { i += 1 }
                } else if sawSpace {
                    pendingCombinator = .descendant
                }
            }

            if i >= n { break }

            // Read one compound token until top-level whitespace or combinator
            let start = i
            var bracketDepth = 0
            var parenDepth = 0
            var quote: Character?
            while i < n {
                let ch = chars[i]
                if let q = quote {
                    if ch == q { quote = nil }
                    i += 1
                    continue
                }
                if ch == "\"" || ch == "'" {
                    quote = ch
                    i += 1
                    continue
                }
                if ch == "[" {
                    bracketDepth += 1
                    i += 1
                    continue
                }
                if ch == "]" {
                    bracketDepth = max(0, bracketDepth - 1)
                    i += 1
                    continue
                }
                if ch == "(" {
                    parenDepth += 1
                    i += 1
                    continue
                }
                if ch == ")" {
                    parenDepth = max(0, parenDepth - 1)
                    i += 1
                    continue
                }
                if bracketDepth == 0 && parenDepth == 0 {
                    if ch.isWhitespace || ch == ">" || ch == "+" || ch == "~" {
                        break
                    }
                }
                i += 1
            }

            if i == start {
                i += 1
                continue
            }
            let rawCompound = String(chars[start..<i])
            let parsed = parseCompound(rawCompound)
            steps.append(SelectorStep(combinator: steps.isEmpty ? nil : (pendingCombinator ?? .descendant), compound: parsed))
            pendingCombinator = nil
        }

        return steps
    }

    private static func parseCompound(_ token: String) -> CompoundSelector {
        var result = CompoundSelector()
        let chars = Array(token)
        let n = chars.count
        var i = 0

        func readIdent() -> String {
            let s = i
            while i < n {
                let ch = chars[i]
                if ch == "." || ch == "#" || ch == "[" || ch == ":" || ch.isWhitespace {
                    break
                }
                i += 1
            }
            return String(chars[s..<i])
        }

        // Optional leading tag or `*`
        if i < n && chars[i] != "." && chars[i] != "#" && chars[i] != "[" && chars[i] != ":" {
            result.tag = readIdent().lowercased()
        }

        while i < n {
            let ch = chars[i]
            if ch == "#" {
                i += 1
                let idVal = readIdent()
                if !idVal.isEmpty { result.id = idVal }
            } else if ch == "." {
                i += 1
                let cls = readIdent()
                if !cls.isEmpty { result.classes.append(cls) }
            } else if ch == "[" {
                i += 1
                let start = i
                var quote: Character?
                while i < n {
                    if let q = quote {
                        if chars[i] == q { quote = nil }
                    } else if chars[i] == "\"" || chars[i] == "'" {
                        quote = chars[i]
                    } else if chars[i] == "]" {
                        break
                    }
                    i += 1
                }
                let inner = String(chars[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if i < n && chars[i] == "]" { i += 1 }
                if let attr = parseAttrMatcher(inner) {
                    result.attrs.append(attr)
                }
            } else if ch == ":" {
                i += 1
                if i < n && chars[i] == ":" { i += 1 } // ignore `::`
                let nameStart = i
                while i < n && chars[i] != "(" && chars[i] != "." && chars[i] != "#" && chars[i] != "[" && chars[i] != ":" {
                    i += 1
                }
                let pseudoName = String(chars[nameStart..<i]).lowercased()
                var arg = ""
                if i < n && chars[i] == "(" {
                    i += 1
                    let argStart = i
                    var depth = 1
                    var quote: Character?
                    while i < n && depth > 0 {
                        let c = chars[i]
                        if let q = quote {
                            if c == q { quote = nil }
                        } else if c == "\"" || c == "'" {
                            quote = c
                        } else if c == "(" {
                            depth += 1
                        } else if c == ")" {
                            depth -= 1
                            if depth == 0 { break }
                        }
                        i += 1
                    }
                    arg = String(chars[argStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if i < n && chars[i] == ")" { i += 1 }
                }
                if let p = buildPseudo(name: pseudoName, arg: arg) {
                    result.pseudos.append(p)
                }
            } else {
                i += 1
            }
        }
        return result
    }

    private static func parseAttrMatcher(_ inner: String) -> AttrMatcher? {
        guard !inner.isEmpty else { return nil }
        let ops: [(String, AttrOperator)] = [
            ("*=", .contains),
            ("^=", .prefix),
            ("$=", .suffix),
            ("~=", .word),
            ("|=", .dashPrefix),
            ("=", .equals),
        ]
        for (sym, op) in ops {
            if let r = inner.range(of: sym) {
                let name = String(inner[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                var val = String(inner[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                    if val.count >= 2 {
                        val = String(val.dropFirst().dropLast())
                    }
                }
                guard !name.isEmpty else { return nil }
                return AttrMatcher(name: name, op: op, value: val)
            }
        }
        return AttrMatcher(name: inner.lowercased(), op: .exists, value: "")
    }

    private static func buildPseudo(name: String, arg: String) -> PseudoMatcher? {
        let unquotedArg: String = {
            if (arg.hasPrefix("\"") && arg.hasSuffix("\"")) || (arg.hasPrefix("'") && arg.hasSuffix("'")),
               arg.count >= 2
            {
                return String(arg.dropFirst().dropLast())
            }
            return arg
        }()
        switch name {
        case "first-child": return .firstChild
        case "last-child": return .lastChild
        case "first-of-type": return .firstOfType
        case "last-of-type": return .lastOfType
        case "nth-child": return .nthChild(unquotedArg)
        case "nth-of-type": return .nthOfType(unquotedArg)
        case "eq":
            if let idx = Int(unquotedArg) { return .eq(idx) }
            return nil
        case "gt":
            if let idx = Int(unquotedArg) { return .gt(idx) }
            return nil
        case "lt":
            if let idx = Int(unquotedArg) { return .lt(idx) }
            return nil
        case "not":
            return unquotedArg.isEmpty ? nil : .notSelector(unquotedArg)
        case "contains":
            return .containsText(unquotedArg)
        case "containsown":
            return .containsOwn(unquotedArg)
        case "empty":
            return .empty
        default:
            return nil
        }
    }
}

// =============================================================================
// MARK: - Pure-Swift XPath Evaluator (TVBox `csp_XPath*` subset)
// =============================================================================

private enum SimpleXPathEvaluator {
    enum Axis {
        case descendant   // `//`
        case child        // `/`
        case selfNode     // `.`
        case parent       // `..`
        case attribute(String) // `@attr`
        case text         // `text()`
    }

    struct Step {
        let axis: Axis
        let tag: String // lowercased or `*`
        let predicates: [String]
    }

    static func selectNodes(from root: SimpleHtmlNode, xpath rawXpath: String) -> [SimpleHtmlNode] {
        let xp = rawXpath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !xp.isEmpty else { return [] }

        let unions = splitTopLevel(xp, separator: "|")
        var out: [SimpleHtmlNode] = []
        var seen = Set<ObjectIdentifier>()

        for branch in unions {
            let steps = parseSteps(branch)
            let matched = evalNodeSteps(steps, from: root)
            for node in matched {
                if seen.insert(ObjectIdentifier(node)).inserted {
                    out.append(node)
                }
            }
        }
        return out
    }

    static func selectString(
        from root: SimpleHtmlNode,
        xpath rawXpath: String,
        regexGroup: String = ""
    ) -> String {
        let xp = rawXpath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !xp.isEmpty else { return "" }

        var result = ""
        if let concatArgs = extractFunctionArgs(xp, functionName: "concat") {
            var pieces: [String] = []
            for arg in concatArgs {
                let t = arg.trimmingCharacters(in: .whitespacesAndNewlines)
                if let literal = unquoteLiteral(t) {
                    pieces.append(literal)
                } else {
                    pieces.append(evalSingleStringExpression(t, from: root))
                }
            }
            result = pieces.joined()
        } else {
            for branch in splitTopLevel(xp, separator: "|") {
                let val = evalSingleStringExpression(branch, from: root)
                if !val.isEmpty {
                    result = val
                    break
                }
            }
        }

        let trimmedRegex = regexGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        if !result.isEmpty && !trimmedRegex.isEmpty,
           let re = try? NSRegularExpression(pattern: trimmedRegex),
           let m = re.firstMatch(in: result, range: NSRange(result.startIndex..., in: result))
        {
            let groupIdx = m.numberOfRanges > 1 ? 1 : 0
            if let r = Range(m.range(at: groupIdx), in: result) {
                result = String(result[r])
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func evalSingleStringExpression(_ expr: String, from root: SimpleHtmlNode) -> String {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let literal = unquoteLiteral(trimmed) { return literal }
        if trimmed == "text()" || trimmed == "./text()" || trimmed == "/text()" {
            let direct = root.directTextContent.trimmingCharacters(in: .whitespacesAndNewlines)
            return direct.isEmpty ? root.textContent.trimmingCharacters(in: .whitespacesAndNewlines) : direct
        }
        if trimmed == "//text()" || trimmed == ".//text()" || trimmed == "." {
            return root.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("@") {
            let attr = String(trimmed.dropFirst()).lowercased()
            return (root.attributes[attr] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let steps = parseSteps(trimmed)
        guard !steps.isEmpty else { return "" }

        if let last = steps.last {
            switch last.axis {
            case .attribute(let attrName):
                let parentSteps = Array(steps.dropLast())
                let targets = parentSteps.isEmpty ? [root] : evalNodeSteps(parentSteps, from: root)
                for node in targets {
                    if let val = node.attributes[attrName.lowercased()]?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !val.isEmpty
                    {
                        return val
                    }
                }
                return ""
            case .text:
                let parentSteps = Array(steps.dropLast())
                let targets = parentSteps.isEmpty ? [root] : evalNodeSteps(parentSteps, from: root)
                let isDeepText = trimmed.hasSuffix("//text()")
                for node in targets {
                    let rawText = isDeepText
                        ? node.textContent
                        : (node.directTextContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? node.textContent
                            : node.directTextContent)
                    let t = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { return t }
                }
                return ""
            default:
                break
            }
        }

        let targets = evalNodeSteps(steps, from: root)
        for node in targets {
            let t = node.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return ""
    }

    private static func evalNodeSteps(_ steps: [Step], from root: SimpleHtmlNode) -> [SimpleHtmlNode] {
        var current: [SimpleHtmlNode] = [root]

        for step in steps {
            guard !current.isEmpty else { return [] }
            var next: [SimpleHtmlNode] = []
            var seen = Set<ObjectIdentifier>()

            for ctx in current {
                let rawCandidates: [SimpleHtmlNode]
                switch step.axis {
                case .selfNode:
                    rawCandidates = [ctx]
                case .parent:
                    rawCandidates = ctx.parent.map { [$0] } ?? []
                case .child:
                    rawCandidates = ctx.elementChildren.filter { step.tag == "*" || $0.tag == step.tag }
                case .descendant:
                    rawCandidates = ctx.allDescendants(includeSelf: false).filter { step.tag == "*" || $0.tag == step.tag }
                case .attribute, .text:
                    rawCandidates = []
                }

                // Apply predicates relative to this context node's candidate list
                var filtered = rawCandidates
                for pred in step.predicates {
                    filtered = applyPredicate(pred, to: filtered)
                }

                for node in filtered {
                    if seen.insert(ObjectIdentifier(node)).inserted {
                        next.append(node)
                    }
                }
            }
            current = next
        }
        return current
    }

    private static func applyPredicate(_ predicate: String, to candidates: [SimpleHtmlNode]) -> [SimpleHtmlNode] {
        let p = predicate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !candidates.isEmpty else { return candidates }

        // Direct 1-based positional index `[1]`, `[last()]`, `[last()-1]`
        if let idx = Int(p) {
            return (idx >= 1 && idx <= candidates.count) ? [candidates[idx - 1]] : []
        }
        if p == "last()" {
            return [candidates[candidates.count - 1]]
        }
        if p.hasPrefix("last()-"), let offset = Int(String(p.dropFirst("last()-".count)).trimmingCharacters(in: .whitespaces)) {
            let idx = candidates.count - 1 - offset
            return (idx >= 0 && idx < candidates.count) ? [candidates[idx]] : []
        }

        var out: [SimpleHtmlNode] = []
        let total = candidates.count
        for (zeroIdx, node) in candidates.enumerated() {
            if evalBooleanPredicate(p, node: node, position1Based: zeroIdx + 1, total: total) {
                out.append(node)
            }
        }
        return out
    }

    private static func evalBooleanPredicate(
        _ expr: String,
        node: SimpleHtmlNode,
        position1Based: Int,
        total: Int
    ) -> Bool {
        let p = unwrapOuterParens(expr.trimmingCharacters(in: .whitespacesAndNewlines))

        // Split on top-level ` or `
        let orParts = splitTopLevelWord(p, keyword: "or")
        if orParts.count > 1 {
            return orParts.contains { evalBooleanPredicate($0, node: node, position1Based: position1Based, total: total) }
        }
        // Split on top-level ` and `
        let andParts = splitTopLevelWord(p, keyword: "and")
        if andParts.count > 1 {
            return andParts.allSatisfy { evalBooleanPredicate($0, node: node, position1Based: position1Based, total: total) }
        }

        // `not(...)`
        if let notArgs = extractFunctionArgs(p, functionName: "not"), let first = notArgs.first {
            return !evalBooleanPredicate(first, node: node, position1Based: position1Based, total: total)
        }

        // `contains(lhs, rhs)`
        if let args = extractFunctionArgs(p, functionName: "contains"), args.count == 2 {
            let lhs = evalPredicateValue(args[0], node: node)
            let rhs = evalPredicateValue(args[1], node: node)
            return lhs.contains(rhs)
        }

        // `starts-with(lhs, rhs)`
        if let args = extractFunctionArgs(p, functionName: "starts-with"), args.count == 2 {
            let lhs = evalPredicateValue(args[0], node: node)
            let rhs = evalPredicateValue(args[1], node: node)
            return lhs.hasPrefix(rhs)
        }

        // `position()` comparisons
        if p.hasPrefix("position()") {
            let rest = String(p.dropFirst("position()".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.hasPrefix(">="), let v = Int(rest.dropFirst(2).trimmingCharacters(in: .whitespaces)) {
                return position1Based >= v
            }
            if rest.hasPrefix("<="), let v = Int(rest.dropFirst(2).trimmingCharacters(in: .whitespaces)) {
                return position1Based <= v
            }
            if rest.hasPrefix("!="), let v = Int(rest.dropFirst(2).trimmingCharacters(in: .whitespaces)) {
                return position1Based != v
            }
            if rest.hasPrefix(">"), let v = Int(rest.dropFirst(1).trimmingCharacters(in: .whitespaces)) {
                return position1Based > v
            }
            if rest.hasPrefix("<"), let v = Int(rest.dropFirst(1).trimmingCharacters(in: .whitespaces)) {
                return position1Based < v
            }
            if rest.hasPrefix("="), let v = Int(rest.dropFirst(1).trimmingCharacters(in: .whitespaces)) {
                return position1Based == v
            }
        }

        // `!=` comparison
        if let (lhs, rhs) = splitTopLevelOperator(p, op: "!=") {
            return evalPredicateValue(lhs, node: node) != evalPredicateValue(rhs, node: node)
        }
        // `=` comparison
        if let (lhs, rhs) = splitTopLevelOperator(p, op: "=") {
            return evalPredicateValue(lhs, node: node) == evalPredicateValue(rhs, node: node)
        }

        // Positional integer inside compound predicate
        if let idx = Int(p) {
            return position1Based == idx
        }
        if p == "last()" {
            return position1Based == total
        }

        // Attribute presence `[@href]`
        if p.hasPrefix("@") {
            let attrName = String(p.dropFirst()).lowercased()
            return !(node.attributes[attrName] ?? "").isEmpty
        }

        // Child/sub-path existence `[a]` or `[./img]`
        let subNodes = selectNodes(from: node, xpath: p)
        return !subNodes.isEmpty
    }

    private static func evalPredicateValue(_ expr: String, node: SimpleHtmlNode) -> String {
        let t = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        if let lit = unquoteLiteral(t) { return lit }
        if t == "." || t == "text()" {
            return node.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if t.hasPrefix("@") {
            return node.attributes[String(t.dropFirst()).lowercased()] ?? ""
        }
        return selectString(from: node, xpath: t)
    }

    // MARK: XPath Tokenizer & Helpers

    private static func parseSteps(_ raw: String) -> [Step] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return [] }

        // Normalize leading `.//` -> `//` and `./` -> `/`
        if s.hasPrefix(".//") {
            s = String(s.dropFirst(1))
        } else if s.hasPrefix("./") {
            s = String(s.dropFirst(1))
        }

        let chars = Array(s)
        let n = chars.count
        var i = 0
        var steps: [Step] = []

        while i < n {
            var axis: Axis = .child
            if chars[i] == "/" {
                if i + 1 < n && chars[i + 1] == "/" {
                    axis = .descendant
                    i += 2
                } else {
                    axis = .child
                    i += 1
                }
            } else if !steps.isEmpty {
                axis = .child
            } else {
                // Relative leading step without slash (e.g. `div/a` or `@href` or `text()`)
                axis = .child
            }

            if i >= n { break }

            // Read node test up to `/`, `[`, or end
            let testStart = i
            var parenDepth = 0
            while i < n {
                let ch = chars[i]
                if ch == "(" { parenDepth += 1 }
                else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
                else if parenDepth == 0 && (ch == "/" || ch == "[") { break }
                i += 1
            }
            let nodeTest = String(chars[testStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)

            // Read zero or more `[...]` predicates
            var predicates: [String] = []
            while i < n && chars[i] == "[" {
                i += 1
                let predStart = i
                var bracketDepth = 1
                var quote: Character?
                while i < n && bracketDepth > 0 {
                    let ch = chars[i]
                    if let q = quote {
                        if ch == q { quote = nil }
                    } else if ch == "\"" || ch == "'" {
                        quote = ch
                    } else if ch == "[" {
                        bracketDepth += 1
                    } else if ch == "]" {
                        bracketDepth -= 1
                        if bracketDepth == 0 { break }
                    }
                    i += 1
                }
                let pred = String(chars[predStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if i < n && chars[i] == "]" { i += 1 }
                if !pred.isEmpty { predicates.append(pred) }
            }

            if nodeTest.isEmpty { continue }
            if nodeTest == "." {
                steps.append(Step(axis: .selfNode, tag: "*", predicates: predicates))
            } else if nodeTest == ".." {
                steps.append(Step(axis: .parent, tag: "*", predicates: predicates))
            } else if nodeTest.hasPrefix("@") {
                let attr = String(nodeTest.dropFirst())
                steps.append(Step(axis: .attribute(attr), tag: "*", predicates: predicates))
            } else if nodeTest == "text()" {
                steps.append(Step(axis: .text, tag: "*", predicates: predicates))
            } else {
                // Strip optional axis prefix like `child::` or `descendant::`
                let cleanTag: String
                var resolvedAxis = axis
                if nodeTest.hasPrefix("descendant::") || nodeTest.hasPrefix("descendant-or-self::") {
                    resolvedAxis = .descendant
                    cleanTag = nodeTest.components(separatedBy: "::").last?.lowercased() ?? "*"
                } else if nodeTest.hasPrefix("child::") {
                    resolvedAxis = .child
                    cleanTag = String(nodeTest.dropFirst("child::".count)).lowercased()
                } else {
                    cleanTag = nodeTest.lowercased()
                }
                steps.append(Step(axis: resolvedAxis, tag: cleanTag, predicates: predicates))
            }
        }
        return steps
    }

    private static func splitTopLevel(_ input: String, separator: Character) -> [String] {
        var out: [String] = []
        var cur = ""
        var bracketDepth = 0
        var parenDepth = 0
        var quote: Character?
        for ch in input {
            if let q = quote {
                cur.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                cur.append(ch)
                continue
            }
            if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
            else if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth = max(0, parenDepth - 1) }

            if ch == separator && bracketDepth == 0 && parenDepth == 0 {
                let trimmed = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { out.append(trimmed) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let trimmed = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { out.append(trimmed) }
        return out
    }

    private static func splitTopLevelWord(_ input: String, keyword: String) -> [String] {
        let chars = Array(input)
        let kw = Array(keyword)
        let n = chars.count
        let m = kw.count
        var out: [String] = []
        var segStart = 0
        var i = 0
        var parenDepth = 0
        var bracketDepth = 0
        var quote: Character?

        while i < n {
            let ch = chars[i]
            if let q = quote {
                if ch == q { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                i += 1
                continue
            }
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
            else if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }

            if parenDepth == 0 && bracketDepth == 0 && i > 0 && i + m < n
                && chars[i - 1].isWhitespace && chars[i + m].isWhitespace
            {
                var matched = true
                for k in 0..<m {
                    if chars[i + k].lowercased() != String(kw[k]) {
                        matched = false
                        break
                    }
                }
                if matched {
                    let part = String(chars[segStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !part.isEmpty { out.append(part) }
                    i += m
                    segStart = i
                    continue
                }
            }
            i += 1
        }
        let tail = String(chars[segStart..<n]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { out.append(tail) }
        return out
    }

    private static func splitTopLevelOperator(_ input: String, op: String) -> (String, String)? {
        let chars = Array(input)
        let opChars = Array(op)
        let n = chars.count
        let m = opChars.count
        var parenDepth = 0
        var bracketDepth = 0
        var quote: Character?
        var i = 0
        while i + m <= n {
            let ch = chars[i]
            if let q = quote {
                if ch == q { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                i += 1
                continue
            }
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
            else if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }

            if parenDepth == 0 && bracketDepth == 0 {
                var matched = true
                for k in 0..<m {
                    if chars[i + k] != opChars[k] {
                        matched = false
                        break
                    }
                }
                if matched {
                    // Avoid matching `=` inside `!=`, `>=`, `<=`
                    if op == "=" && i > 0 && (chars[i - 1] == "!" || chars[i - 1] == "<" || chars[i - 1] == ">") {
                        i += 1
                        continue
                    }
                    let lhs = String(chars[0..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let rhs = String(chars[(i + m)..<n]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return (lhs, rhs)
                }
            }
            i += 1
        }
        return nil
    }

    private static func extractFunctionArgs(_ expr: String, functionName: String) -> [String]? {
        let prefix = "\(functionName)("
        guard expr.hasPrefix(prefix), expr.hasSuffix(")") else { return nil }
        // Verify opening paren matches the very last `)`
        let chars = Array(expr)
        var depth = 0
        var quote: Character?
        for idx in (prefix.count - 1)..<chars.count {
            let ch = chars[idx]
            if let q = quote {
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                continue
            }
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth == 0 && idx < chars.count - 1 {
                    return nil
                }
            }
        }
        guard depth == 0 else { return nil }
        let inner = String(expr.dropFirst(prefix.count).dropLast())
        return splitTopLevel(inner, separator: ",")
    }

    private static func unwrapOuterParens(_ expr: String) -> String {
        var s = expr
        while s.hasPrefix("(") && s.hasSuffix(")") {
            let chars = Array(s)
            var depth = 0
            var quote: Character?
            var wrapsAll = true
            for idx in 0..<chars.count {
                let ch = chars[idx]
                if let q = quote {
                    if ch == q { quote = nil }
                    continue
                }
                if ch == "\"" || ch == "'" {
                    quote = ch
                    continue
                }
                if ch == "(" { depth += 1 }
                else if ch == ")" {
                    depth -= 1
                    if depth == 0 && idx < chars.count - 1 {
                        wrapsAll = false
                        break
                    }
                }
            }
            if wrapsAll && depth == 0 {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }
        return s
    }

    private static func unquoteLiteral(_ s: String) -> String? {
        guard s.count >= 2 else { return nil }
        if (s.hasPrefix("'") && s.hasSuffix("'")) || (s.hasPrefix("\"") && s.hasSuffix("\"")) {
            return String(s.dropFirst().dropLast())
        }
        return nil
    }
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
