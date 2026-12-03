// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Static analysis summary extracted from a user-imported TVBox JAR/APK/DEX plugin
/// without ever executing Dalvik bytecode or native Android libraries.
public struct JarSpiderAnalysis: Codable, Equatable, Sendable {
    public let spiderClassName: String
    public let matchedClassDescriptor: String
    public let superclassDescriptor: String
    public let candidateDomains: [String]
    public let apiPaths: [String]
    public let aesKeys: [String]
    public let aesIvs: [String]
    public let userAgents: [String]
    public let headers: [String: String]
    public let embeddedAssets: [String]
    public let allExtractedUrls: [String]
    public let dexCount: Int

    public init(
        spiderClassName: String = "",
        matchedClassDescriptor: String = "",
        superclassDescriptor: String = "",
        candidateDomains: [String] = [],
        apiPaths: [String] = [],
        aesKeys: [String] = [],
        aesIvs: [String] = [],
        userAgents: [String] = [],
        headers: [String: String] = [:],
        embeddedAssets: [String] = [],
        allExtractedUrls: [String] = [],
        dexCount: Int = 0
    ) {
        self.spiderClassName = spiderClassName
        self.matchedClassDescriptor = matchedClassDescriptor
        self.superclassDescriptor = superclassDescriptor
        self.candidateDomains = candidateDomains
        self.apiPaths = apiPaths
        self.aesKeys = aesKeys
        self.aesIvs = aesIvs
        self.userAgents = userAgents
        self.headers = headers
        self.embeddedAssets = embeddedAssets
        self.allExtractedUrls = allExtractedUrls
        self.dexCount = dexCount
    }
}

/// Pure-Swift static multi-DEX, ZIP/APK, `.guard`, and embedded `assets/` analyzer.
/// Never loads or executes Dalvik bytecode or JNI libraries; reads structural tables,
/// bytecode string constants, `fill-array-data` payloads, and rule JSON assets only.
public enum JarDexAnalyzer {
    public static let maxJarBytes = 48 * 1024 * 1024
    public static let maxDexBytes = 24 * 1024 * 1024
    public static let maxZipEntries = 65_535

    private static let maxMemoryAnalysisEntries = 64
    private static let maxMemoryArchiveEntries = 2
    private static let jarBytesFreshTTLSeconds: TimeInterval = 6 * 3600
    private static let maxMemoryJarBytesEntries = 4
    private static let maxMemoryJarTotalBytes = 64 * 1024 * 1024
    private static let maxDiskJarArchiveFiles = 16
    private static let cacheLock = NSLock()
    private static var analysisCache: [String: JarSpiderAnalysis] = [:]
    private static var analysisOrder: [String] = []
    private static var archiveCache: [String: ParsedJarArchive] = [:]
    private static var archiveOrder: [String] = []

    private static let ftyKnownNativeMasks: [String: UInt8] = [
        "d5d8adee01e1bdc4c18b445e19ce7c94fb296ca6dce6f18a08786504fc961f01": 0x15,
        "fac9e3937d9928e437ebff79bc5164df418a6adb212494ef21c273579b045dcb": 0xB7,
    ]

    private static let standardNonVaryingJarHeaders: Set<String> = [
        "user-agent",
        "accept",
        "accept-language",
        "accept-encoding",
        "referer",
        "origin",
        "cache-control",
        "pragma",
        "connection",
    ]

    private struct JarBytesCacheEntry: Sendable {
        let data: Data
        let md5Hex: String
        let fetchedAt: Date
        let verifiedFreshInSession: Bool
    }

    private struct JarDiskMeta: Codable, Sendable {
        let fetchedAt: Double
        let md5: String
        let url: String
    }

    private final class JarBytesCacheStore: @unchecked Sendable {
        let lock = NSLock()
        var jarBytesCache: [String: JarBytesCacheEntry] = [:]
        var jarBytesOrder: [String] = []
        var jarBytesTotalSize: Int = 0
        var verifiedFreshUrls: Set<String> = []
        var inFlightJarDownloads: [String: (token: UUID, task: Task<JarBytesCacheEntry, Error>)] = [:]

        func clear() {
            lock.lock()
            let pendingTasks = inFlightJarDownloads.values.map(\.task)
            jarBytesCache.removeAll()
            jarBytesOrder.removeAll()
            jarBytesTotalSize = 0
            verifiedFreshUrls.removeAll()
            inFlightJarDownloads.removeAll()
            lock.unlock()
            for task in pendingTasks {
                task.cancel()
            }
        }

        func peekFreshMemory(cacheKey: String, ttl: TimeInterval) -> JarBytesCacheEntry? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = jarBytesCache[cacheKey] else { return nil }
            if Date().timeIntervalSince(entry.fetchedAt) > ttl {
                if let removed = jarBytesCache.removeValue(forKey: cacheKey) {
                    jarBytesTotalSize = max(0, jarBytesTotalSize - removed.data.count)
                }
                jarBytesOrder.removeAll { $0 == cacheKey }
                return nil
            }
            if let idx = jarBytesOrder.firstIndex(of: cacheKey) {
                jarBytesOrder.remove(at: idx)
                jarBytesOrder.append(cacheKey)
            }
            return entry
        }

        func storeMemory(_ entry: JarBytesCacheEntry, forKey key: String, markVerifiedFresh: Bool) {
            lock.lock()
            defer { lock.unlock() }
            if markVerifiedFresh {
                verifiedFreshUrls.insert(key)
            }
            guard entry.data.count <= JarDexAnalyzer.maxMemoryJarTotalBytes else { return }
            if let existing = jarBytesCache.removeValue(forKey: key) {
                jarBytesTotalSize = max(0, jarBytesTotalSize - existing.data.count)
                jarBytesOrder.removeAll { $0 == key }
            }
            while !jarBytesOrder.isEmpty
                && (jarBytesOrder.count >= JarDexAnalyzer.maxMemoryJarBytesEntries
                    || jarBytesTotalSize + entry.data.count > JarDexAnalyzer.maxMemoryJarTotalBytes)
            {
                let evictedKey = jarBytesOrder.removeFirst()
                if let evicted = jarBytesCache.removeValue(forKey: evictedKey) {
                    jarBytesTotalSize = max(0, jarBytesTotalSize - evicted.data.count)
                }
            }
            jarBytesCache[key] = entry
            jarBytesOrder.append(key)
            jarBytesTotalSize += entry.data.count
        }

        func isVerifiedFreshInSession(_ key: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return verifiedFreshUrls.contains(key)
        }
    }

    private static let jarBytesStore = JarBytesCacheStore()

    private static let pureP2PApis: Set<String> = [
        "csp_thunder",
        "csp_xunlei",
        "csp_p2p",
        "csp_magnetp2p",
        "csp_torrent",
        "csp_btclient",
        "csp_p2pplayer",
        "csp_thunderp2p",
        "csp_xunleip2p",
    ]

    private static let noiseHosts: Set<String> = [
        "schemas.android.com",
        "schemas.xmlsoap.org",
        "www.w3.org",
        "w3.org",
        "purl.org",
        "xml.org",
        "ns.adobe.com",
        "apache.org",
        "www.apache.org",
        "github.com",
        "raw.githubusercontent.com",
        "developer.android.com",
        "play.google.com",
        "fonts.googleapis.com",
        "www.googleapis.com",
        "example.com",
        "www.example.com",
        "localhost",
        "127.0.0.1",
        "0.0.0.0",
    ]

    private static let nonSiteDomainHosts: Set<String> = [
        "pan.quark.cn",
        "drive.uc.cn",
        "fast.uc.cn",
        "pan.baidu.com",
        "www.alipan.com",
        "alipan.com",
        "www.aliyundrive.com",
        "aliyundrive.com",
        "115.com",
        "www.115.com",
        "115cdn.com",
        "anxia.com",
        "m.douban.com",
        "movie.douban.com",
        "www.douban.com",
        "img1.doubanio.com",
        "img2.doubanio.com",
        "img3.doubanio.com",
        "dns.alidns.com",
        "cloudflare-dns.com",
        "dns.google",
        "223.5.5.5",
        "1.12.12.12",
        "119.29.29.29",
    ]

    private static let apiPathMarkers: [String] = [
        "/api.php/",
        "/xgapp.php/",
        "/vodshow/",
        "/voddetail/",
        "/api/v1/",
        "/initv119",
        "/qijiappapi",
        "/getappapi",
        "/provide/vod",
        "/v1.vod",
        "/v2.vod",
        "/search",
        "/pansou",
    ]

    private static let cryptoCueTokens: [String] = [
        "aes", "cbc", "pkcs", "secretkeyspec", "ivparameterspec",
        "initv119", "qijiappapi", "getappapi", "datakey", "dataiv",
        "encrypt", "decrypt", "cipher",
    ]

    private static let nonKeyNoiseWords: Set<String> = [
        "content-encoding", "accept-encoding", "x-requested-with", "application/json",
        "application/gzip", "content-language", "proxy-connection", "www-authenticate",
        "transfer-encoding", "java/lang/string", "java/lang/object", "androidx/core/os",
        "dalvik/system/dx", "android/os/build", "0123456789abcdef", "abcdef0123456789",
    ]

    // MARK: - Cache Management

    public static func clearCacheForTesting() {
        cacheLock.lock()
        analysisCache.removeAll()
        analysisOrder.removeAll()
        archiveCache.removeAll()
        archiveOrder.removeAll()
        cacheLock.unlock()

        if let dir = diskCacheDirectory() {
            try? FileManager.default.removeItem(at: dir)
        }
        clearJarBytesCacheForTesting()
    }

    public static func clearJarBytesCacheForTesting() {
        jarBytesStore.clear()
        if let dir = jarArchiveDiskCacheDirectory() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private static func diskCacheDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("MarcoJarAnalysis", isDirectory: true)
    }

    private static func jarArchiveDiskCacheDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("MarcoJarArchives", isDirectory: true)
    }

    private static func jarDownloadCacheKey(normalizedUrl: String, headers: [String: String]) -> String {
        let customPairs = headers.compactMap { rawKey, rawValue -> String? in
            let k = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let v = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty, !v.isEmpty, !standardNonVaryingJarHeaders.contains(k) else {
                return nil
            }
            return "\(k)=\(v)"
        }.sorted()
        guard !customPairs.isEmpty else {
            return normalizedUrl
        }
        return "\(normalizedUrl)|\(customPairs.joined(separator: "&"))"
    }

    private static func loadDiskJarBytes(cacheKey: String, ttl: TimeInterval) -> JarBytesCacheEntry? {
        guard let dir = jarArchiveDiskCacheDirectory() else { return nil }
        let digest = sha256Hex(Data(cacheKey.utf8))
        let jarFile = dir.appendingPathComponent("\(digest).jar")
        let metaFile = dir.appendingPathComponent("\(digest).meta")
        guard let data = try? Data(contentsOf: jarFile),
              !data.isEmpty,
              data.count <= maxJarBytes
        else {
            return nil
        }

        let fetchedAt: Date
        let cachedMd5: String
        if let metaData = try? Data(contentsOf: metaFile),
           let meta = try? JSONDecoder().decode(JarDiskMeta.self, from: metaData),
           meta.fetchedAt > 0
        {
            fetchedAt = Date(timeIntervalSince1970: meta.fetchedAt)
            cachedMd5 = meta.md5.isEmpty ? md5Hex(data) : meta.md5
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: jarFile.path),
                  let modDate = attrs[.modificationDate] as? Date
        {
            fetchedAt = modDate
            cachedMd5 = md5Hex(data)
        } else {
            return nil
        }

        guard Date().timeIntervalSince(fetchedAt) <= ttl else {
            return nil
        }
        return JarBytesCacheEntry(
            data: data,
            md5Hex: cachedMd5,
            fetchedAt: fetchedAt,
            verifiedFreshInSession: jarBytesStore.isVerifiedFreshInSession(cacheKey)
        )
    }

    private static func saveDiskJarBytes(
        _ entry: JarBytesCacheEntry,
        cacheKey: String,
        normalizedUrl: String
    ) {
        guard let dir = jarArchiveDiskCacheDirectory() else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let digest = sha256Hex(Data(cacheKey.utf8))
        let jarFile = dir.appendingPathComponent("\(digest).jar")
        let metaFile = dir.appendingPathComponent("\(digest).meta")
        let meta = JarDiskMeta(
            fetchedAt: entry.fetchedAt.timeIntervalSince1970,
            md5: entry.md5Hex,
            url: normalizedUrl
        )
        try? entry.data.write(to: jarFile, options: [.atomic])
        if let metaData = try? JSONEncoder().encode(meta) {
            try? metaData.write(to: metaFile, options: [.atomic])
        }

        // Bound disk archive count to keep Caches/MarcoJarArchives compact
        if let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let jarFiles = files.filter { $0.pathExtension == "jar" }
            if jarFiles.count > maxDiskJarArchiveFiles {
                let sorted = jarFiles.sorted { lhs, rhs in
                    let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return lDate < rDate
                }
                for oldJar in sorted.prefix(jarFiles.count - maxDiskJarArchiveFiles) {
                    try? fm.removeItem(at: oldJar)
                    let oldMeta = oldJar.deletingPathExtension().appendingPathExtension("meta")
                    try? fm.removeItem(at: oldMeta)
                }
            }
        }
    }

    private static func loadDiskAnalysis(cacheKey: String) -> JarSpiderAnalysis? {
        guard let dir = diskCacheDirectory() else { return nil }
        let file = dir.appendingPathComponent("\(cacheKey).json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(JarSpiderAnalysis.self, from: data)
    }

    private static func saveDiskAnalysis(_ value: JarSpiderAnalysis, cacheKey: String) {
        guard let dir = diskCacheDirectory() else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(cacheKey).json")
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: file, options: [.atomic])
        }
    }

    // MARK: - Pure P2P Classifier

    /// Returns `true` ONLY for pure native P2P/magnet-only spiders that require proprietary
    /// Android `.so` P2P engines. Deliberately returns `false` for hybrid HTTP spiders like `csp_Jianpian`.
    public static func isPureP2POnlyApi(_ api: String) -> Bool {
        let lower = api.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        let stripped = lower.hasSuffix("guard") ? String(lower.dropLast("guard".count)) : lower
        if stripped == "csp_jianpian" || stripped.contains("jianpian") {
            return false
        }
        return pureP2PApis.contains(stripped)
    }

    // MARK: - Resilient Single-Flight `;md5;` JAR Fetcher + LRU & Disk Cache

    /// Synchronously returns fresh memory- or disk-cached JAR bytes for `reference`, or `nil` on cache miss.
    public static func cachedJarBytesIfFresh(
        reference: String,
        headers: [String: String] = [:]
    ) -> Data? {
        guard let parsed = parseJarReference(reference) else { return nil }
        let cacheKey = jarDownloadCacheKey(normalizedUrl: parsed.url, headers: headers)
        if let memHit = jarBytesStore.peekFreshMemory(cacheKey: cacheKey, ttl: jarBytesFreshTTLSeconds) {
            return memHit.data
        }
        if let diskHit = loadDiskJarBytes(cacheKey: cacheKey, ttl: jarBytesFreshTTLSeconds) {
            jarBytesStore.storeMemory(diskHit, forKey: cacheKey, markVerifiedFresh: false)
            return diskHit.data
        }
        return nil
    }

    private static func formatJarFetchResult(
        entry: JarBytesCacheEntry,
        expectedMd5: String?
    ) -> (data: Data, md5Matched: Bool, warning: String?) {
        guard let expected = expectedMd5, !expected.isEmpty else {
            return (entry.data, true, nil)
        }
        if entry.md5Hex == expected {
            return (entry.data, true, nil)
        }
        return (entry.data, false, "JAR MD5 与配置声明不一致，已按最新版本放行解析")
    }

    private static func executeNetworkJarDownload(
        normalizedUrl: String,
        expectedMd5: String?,
        headers: [String: String],
        cacheKey: String,
        allowMd5RefreshRetry: Bool,
        fetcher: @escaping @Sendable (String, [String: String]) async throws -> Data
    ) async throws -> JarBytesCacheEntry {
        let initialData = try await fetcher(normalizedUrl, headers)
        guard !initialData.isEmpty, initialData.count <= maxJarBytes else {
            throw MarcoError.invalidFormat("插件包大小超出限制或内容为空")
        }

        let initialMd5 = md5Hex(initialData)
        var finalData = initialData
        var finalMd5 = initialMd5

        if allowMd5RefreshRetry,
           let expected = expectedMd5,
           !expected.isEmpty,
           initialMd5 != expected,
           !jarBytesStore.isVerifiedFreshInSession(cacheKey)
        {
            // Perform ONE cache-busted refresh retry before proceeding with a warning.
            var retryHeaders = headers
            retryHeaders["Cache-Control"] = "no-cache"
            retryHeaders["Pragma"] = "no-cache"
            let ts = Int(Date().timeIntervalSince1970)
            let separator = normalizedUrl.contains("?") ? "&" : "?"
            let retryUrl = "\(normalizedUrl)\(separator)_r=\(ts)"

            if let refreshed = try? await fetcher(retryUrl, retryHeaders),
               !refreshed.isEmpty,
               refreshed.count <= maxJarBytes
            {
                finalData = refreshed
                finalMd5 = md5Hex(refreshed)
            }
        }

        return JarBytesCacheEntry(
            data: finalData,
            md5Hex: finalMd5,
            fetchedAt: Date(),
            verifiedFreshInSession: true
        )
    }

    /// Parses a TVBox `jar` / `spider` reference (`url;md5;<32hex>`), deduplicates concurrent
    /// downloads via single-flight coalescing, caches bytes in a bounded memory LRU (up to 4 JARs /
    /// 64 MB) plus 6-hour disk cache (`Caches/MarcoJarArchives/`), and retries once with `_r=` when
    /// `;md5;` drifts on a cold fetch before marking the URL verified-fresh for the remainder of the session.
    public static func fetchJarBytes(
        reference: String,
        headers: [String: String] = [:],
        bypassCache: Bool = false,
        fetcher: @escaping @Sendable (String, [String: String]) async throws -> Data
    ) async throws -> (data: Data, md5Matched: Bool, warning: String?) {
        guard let parsed = parseJarReference(reference) else {
            throw MarcoError.invalidFormat("无效的插件包地址：\(reference)")
        }
        let cacheKey = jarDownloadCacheKey(normalizedUrl: parsed.url, headers: headers)

        if bypassCache {
            let entry = try await executeNetworkJarDownload(
                normalizedUrl: parsed.url,
                expectedMd5: parsed.expectedMd5,
                headers: headers,
                cacheKey: cacheKey,
                allowMd5RefreshRetry: true,
                fetcher: fetcher
            )
            return formatJarFetchResult(entry: entry, expectedMd5: parsed.expectedMd5)
        }

        // 1. Fast memory LRU hit
        if let memHit = jarBytesStore.peekFreshMemory(cacheKey: cacheKey, ttl: jarBytesFreshTTLSeconds) {
            return formatJarFetchResult(entry: memHit, expectedMd5: parsed.expectedMd5)
        }

        // 2. Warm disk archive cache hit (`Caches/MarcoJarArchives/`)
        if let diskHit = loadDiskJarBytes(cacheKey: cacheKey, ttl: jarBytesFreshTTLSeconds) {
            jarBytesStore.storeMemory(diskHit, forKey: cacheKey, markVerifiedFresh: false)
            return formatJarFetchResult(entry: diskHit, expectedMd5: parsed.expectedMd5)
        }

        // 3. Global single-flight coalescing for concurrent downloads of the same JAR URL
        let store = jarBytesStore
        let sharedTask: Task<JarBytesCacheEntry, Error>
        store.lock.lock()
        if let memHit = store.jarBytesCache[cacheKey],
           Date().timeIntervalSince(memHit.fetchedAt) <= jarBytesFreshTTLSeconds
        {
            if let idx = store.jarBytesOrder.firstIndex(of: cacheKey) {
                store.jarBytesOrder.remove(at: idx)
                store.jarBytesOrder.append(cacheKey)
            }
            store.lock.unlock()
            return formatJarFetchResult(entry: memHit, expectedMd5: parsed.expectedMd5)
        }
        if let existing = store.inFlightJarDownloads[cacheKey] {
            sharedTask = existing.task
            store.lock.unlock()
        } else {
            let token = UUID()
            let normalizedUrl = parsed.url
            let expectedMd5 = parsed.expectedMd5
            let task = Task<JarBytesCacheEntry, Error> {
                defer {
                    store.lock.lock()
                    if store.inFlightJarDownloads[cacheKey]?.token == token {
                        store.inFlightJarDownloads.removeValue(forKey: cacheKey)
                    }
                    store.lock.unlock()
                }
                let entry = try await executeNetworkJarDownload(
                    normalizedUrl: normalizedUrl,
                    expectedMd5: expectedMd5,
                    headers: headers,
                    cacheKey: cacheKey,
                    allowMd5RefreshRetry: true,
                    fetcher: fetcher
                )
                store.storeMemory(entry, forKey: cacheKey, markVerifiedFresh: true)
                saveDiskJarBytes(entry, cacheKey: cacheKey, normalizedUrl: normalizedUrl)
                return entry
            }
            store.inFlightJarDownloads[cacheKey] = (token: token, task: task)
            sharedTask = task
            store.lock.unlock()
        }

        let downloaded = try await sharedTask.value
        return formatJarFetchResult(entry: downloaded, expectedMd5: parsed.expectedMd5)
    }

    public static func parseJarReference(_ raw: String) -> (url: String, expectedMd5: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.components(separatedBy: ";")
        guard let first = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let lower = first.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }

        var expectedMd5: String?
        if parts.count >= 3 && parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "md5" {
            let candidate = parts[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if candidate.count == 32 && candidate.allSatisfy(\.isHexDigit) {
                expectedMd5 = candidate
            }
        }
        return (CmsParser.normalizeUrl(first), expectedMd5)
    }

    // MARK: - Swift-Native FTY `fty_0_0_` Extension Decryption & ELF Mask Derivation

    private static func readFtyElfRegion(from nativeBytes: Data, vaddr: Int, length: Int) -> [UInt8]? {
        guard length > 0, nativeBytes.count >= vaddr + length || nativeBytes.count >= 64 else {
            return nil
        }
        let raw = [UInt8](nativeBytes)

        func u16(_ off: Int) -> Int {
            Int(raw[off]) | (Int(raw[off + 1]) << 8)
        }
        func u32(_ off: Int) -> UInt32 {
            UInt32(raw[off])
                | (UInt32(raw[off + 1]) << 8)
                | (UInt32(raw[off + 2]) << 16)
                | (UInt32(raw[off + 3]) << 24)
        }
        func u64(_ off: Int) -> UInt64 {
            let lo = UInt64(u32(off))
            let hi = UInt64(u32(off + 4))
            return lo | (hi << 32)
        }

        // Exact ELF64 AArch64 PT_LOAD virtual-address mapping (matching `drpy-t4-extractor.cjs`)
        if raw.count >= 64,
           raw[0] == 0x7F, raw[1] == 0x45, raw[2] == 0x4C, raw[3] == 0x46,
           raw[4] == 2, raw[5] == 1, raw[6] == 1,
           u16(18) == 183, u16(52) == 64
        {
            let phoff = Int(clamping: u64(32))
            let stride = u16(54)
            let count = u16(56)
            if stride == 56, count > 0, count <= 64, phoff >= 0, phoff + stride * count <= raw.count {
                var matchedOffset: Int?
                for i in 0..<count {
                    let p = phoff + i * stride
                    if u32(p) != 1 { continue } // PT_LOAD
                    let fileOff = Int(clamping: u64(p + 8))
                    let va = Int(clamping: u64(p + 16))
                    let fileSize = Int(clamping: u64(p + 32))
                    let memSize = Int(clamping: u64(p + 40))
                    guard fileOff >= 0, fileSize >= 0, fileOff + fileSize <= raw.count, memSize >= fileSize else {
                        continue
                    }
                    if va <= vaddr && vaddr + length <= va + fileSize {
                        let resolved = fileOff + (vaddr - va)
                        if matchedOffset != nil {
                            matchedOffset = nil
                            break
                        }
                        matchedOffset = resolved
                    }
                }
                if let off = matchedOffset, off >= 0, off + length <= raw.count {
                    return Array(raw[off..<(off + length)])
                }
            }
        }

        // Direct file-offset fallback for raw/synthetic buffers
        guard vaddr >= 0, vaddr + length <= raw.count else { return nil }
        return Array(raw[vaddr..<(vaddr + length)])
    }

    /// Derives the 1-byte XOR mask for `assets/ftyguard_v8.so` (fast SHA-256 table lookup first,
    /// followed by dynamic 0...255 printable-ASCII scoring against the 13-byte shifted key at `0x19198`).
    public static func deriveFtyNativeXorMask(from nativeBytes: Data) -> UInt8? {
        guard !nativeBytes.isEmpty else { return nil }
        let digest = sha256Hex(nativeBytes)
        if let known = ftyKnownNativeMasks[digest] {
            return known
        }
        guard let rawRegion = readFtyElfRegion(from: nativeBytes, vaddr: 0x19198, length: 13) else {
            return nil
        }

        var bestMask: UInt8?
        var bestScore = -1
        for cand in 0...255 {
            let mask = UInt8(cand)
            var score = 0
            var valid = true
            for byte in rawRegion {
                let x = byte ^ mask
                guard x >= 0x20 && x <= 0x7E else {
                    valid = false
                    break
                }
                if (x >= 0x30 && x <= 0x39) || (x >= 0x41 && x <= 0x5A) || (x >= 0x61 && x <= 0x7A) {
                    score += 4
                } else if x == 0x2B || x == 0x2D || x == 0x2E || x == 0x2F || x == 0x3D || x == 0x5F {
                    score += 2
                } else if x == 0x20 {
                    score += 0
                } else {
                    score += 1
                }
            }
            if valid && score > bestScore {
                bestScore = score
                bestMask = mask
            }
        }
        return bestMask
    }

    /// Extracts the 13-byte FTY RC4 key from `assets/ftyguard_v8.so` inside `jarData`.
    public static func extractFtyShiftKey(from jarData: Data) -> Data? {
        guard let nativeBytes = extractAssetFile(
            from: jarData,
            matchingCandidates: ["assets/ftyguard_v8.so", "ftyguard_v8.so"]
        ),
              let rawRegion = readFtyElfRegion(from: nativeBytes, vaddr: 0x19198, length: 13),
              let mask = deriveFtyNativeXorMask(from: nativeBytes)
        else {
            return nil
        }
        return Data(rawRegion.map { $0 ^ mask })
    }

    private static func rc4Crypt(_ input: Data, key: Data) -> Data {
        guard !input.isEmpty, !key.isEmpty else { return Data() }
        var state = [UInt8](0...255)
        let keyBytes = [UInt8](key)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(state[i]) + Int(keyBytes[i % keyBytes.count])) & 0xFF
            state.swapAt(i, j)
        }
        let bytes = [UInt8](input)
        var out = [UInt8](repeating: 0, count: bytes.count)
        var i = 0
        j = 0
        for p in 0..<bytes.count {
            i = (i + 1) & 0xFF
            j = (j + Int(state[i])) & 0xFF
            state.swapAt(i, j)
            let k = state[(Int(state[i]) + Int(state[j])) & 0xFF]
            out[p] = bytes[p] ^ k
        }
        return Data(out)
    }

    private static func decodeFtyShiftedPayload(_ base64Text: String, key: Data) -> String? {
        guard let rawBytes = decodeLooseBase64(base64Text), !rawBytes.isEmpty else { return nil }
        let decrypted = rc4Crypt(rawBytes, key: key)
        guard let shiftedUtf8 = String(data: decrypted, encoding: .utf8), !shiftedUtf8.isEmpty else {
            return nil
        }
        // Exact JNI parity: subtract 2 from each UTF-16 code unit
        let plainUnits = shiftedUtf8.utf16.map { ($0 &- 2) & 0xFFFF }
        return String(utf16CodeUnits: plainUnits, count: plainUnits.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeLooseBase64(_ input: String) -> Data? {
        var cleaned = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard !cleaned.isEmpty else { return nil }
        let rem = cleaned.count % 4
        if rem != 0 {
            cleaned.append(String(repeating: "=", count: 4 - rem))
        }
        return Data(base64Encoded: cleaned)
    }

    private static func isReadableGuardDecodedExt(_ candidate: String) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 65_536 else { return false }
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D {
                return false
            }
            if v == 0x7F { return false }
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return true
        }
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
        {
            if let data = ConfigDecoder.stripJsonComments(trimmed).data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil
            {
                return true
            }
        }
        return false
    }

    /// Swift-native decoder for TVBox Guard extensions (`fty_0_0_<shifted-rc4-b64>`,
    /// plain shifted Base64 using `assets/ftyguard_v8.so`, or standard Base64 JSON/URL).
    /// Returns `ext` unchanged if already plaintext or if decryption does not produce readable JSON/URL.
    public static func decodeGuardExtension(_ ext: String, jarData: Data?) -> String {
        let trimmed = ext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 32 * 1024 else { return ext }
        let lower = trimmed.lowercased()
        if trimmed.hasPrefix("{")
            || trimmed.hasPrefix("[")
            || lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
        {
            return ext
        }

        if trimmed.hasPrefix("fty_0_0_") {
            let payload = String(trimmed.dropFirst("fty_0_0_".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let jar = jarData,
               let key = extractFtyShiftKey(from: jar),
               let decoded = decodeFtyShiftedPayload(payload, key: key),
               isReadableGuardDecodedExt(decoded)
            {
                return decoded
            }
            if let raw = decodeLooseBase64(payload),
               let utf8 = String(data: raw, encoding: .utf8)
            {
                let cleanUtf8 = utf8.trimmingCharacters(in: .whitespacesAndNewlines)
                if isReadableGuardDecodedExt(cleanUtf8) {
                    return cleanUtf8
                }
                let shiftedUnits = cleanUtf8.utf16.map { ($0 &- 2) & 0xFFFF }
                let unshifted = String(utf16CodeUnits: shiftedUnits, count: shiftedUnits.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if isReadableGuardDecodedExt(unshifted) {
                    return unshifted
                }
            }
            return ext
        }

        var b64Candidate = trimmed
        if lower.hasPrefix("base64://") {
            b64Candidate = String(trimmed.dropFirst("base64://".count))
        }
        guard b64Candidate.count >= 4,
              b64Candidate.allSatisfy({ ch in
                  ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "/" || ch == "=" || ch == "-" || ch == "_")
              })
        else {
            return ext
        }

        if let raw = decodeLooseBase64(b64Candidate),
           let plain = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           isReadableGuardDecodedExt(plain)
        {
            return plain
        }
        if let jar = jarData,
           let key = extractFtyShiftKey(from: jar),
           let shifted = decodeFtyShiftedPayload(b64Candidate, key: key),
           isReadableGuardDecodedExt(shifted)
        {
            return shifted
        }
        return ext
    }

    // MARK: - Public Asset Extraction APIs

    public static func extractAssetFile(
        from jarData: Data,
        matchingCandidates: [String]
    ) -> Data? {
        guard !jarData.isEmpty, jarData.count <= maxJarBytes, !matchingCandidates.isEmpty else {
            return nil
        }
        let archive = getOrParseArchive(jarData)
        guard !archive.assetEntries.isEmpty else { return nil }

        let normalizedCandidates: [String] = matchingCandidates.compactMap { raw in
            let cleaned = normalizeAssetHint(raw).lowercased()
            return cleaned.isEmpty ? nil : cleaned
        }
        guard !normalizedCandidates.isEmpty else { return nil }

        // Pass 1: exact normalized path match
        for cand in normalizedCandidates {
            if let entry = archive.assetEntries.first(where: { $0.normalizedPath == cand }) {
                if let data = archive.readAsset(entry) { return data }
            }
            if !cand.hasPrefix("assets/") {
                let withAssets = "assets/\(cand)"
                if let entry = archive.assetEntries.first(where: { $0.normalizedPath == withAssets }) {
                    if let data = archive.readAsset(entry) { return data }
                }
            }
        }

        // Pass 2: suffix `/<cand>` match
        for cand in normalizedCandidates {
            let suffix = "/\(cand)"
            if let entry = archive.assetEntries.first(where: { $0.normalizedPath.hasSuffix(suffix) }) {
                if let data = archive.readAsset(entry) { return data }
            }
        }

        // Pass 3: basename match
        for cand in normalizedCandidates {
            let base = cand.components(separatedBy: "/").last ?? cand
            guard !base.isEmpty else { continue }
            if let entry = archive.assetEntries.first(where: { $0.basename == base }) {
                if let data = archive.readAsset(entry) { return data }
            }
        }

        return nil
    }

    public static func extractAssetText(
        from jarData: Data,
        matchingCandidates: [String]
    ) -> String? {
        guard let data = extractAssetFile(from: jarData, matchingCandidates: matchingCandidates),
              !data.isEmpty
        else {
            return nil
        }
        let decoded = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    public static func extractRuleAsset(
        jarData: Data,
        api: String,
        siteKey: String,
        siteName: String,
        extHint: String = ""
    ) -> String? {
        guard !jarData.isEmpty, jarData.count <= maxJarBytes else { return nil }
        var candidates: [String] = []
        var seen = Set<String>()
        func add(_ item: String) {
            let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            let key = t.lowercased()
            if seen.insert(key).inserted {
                candidates.append(t)
            }
        }

        let cleanHint = normalizeAssetHint(extHint)
        if !cleanHint.isEmpty {
            add(cleanHint)
            if !cleanHint.hasPrefix("assets/") {
                add("assets/\(cleanHint)")
            }
            if let base = cleanHint.components(separatedBy: "/").last, !base.isEmpty {
                add(base)
            }
        }

        let cleanKey = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = siteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiNoCsp = stripCspPrefix(api)
        let apiBase = stripGuardSuffix(apiNoCsp)

        for stem in [cleanKey, cleanName, apiNoCsp, apiBase] where !stem.isEmpty {
            add("\(stem).json")
            add("assets/\(stem).json")
            add("assets/json/\(stem).json")
            add("assets/xbpq/\(stem).json")
            add("assets/xyq/\(stem).json")
            add("assets/xpath/\(stem).json")
            add("assets/biubiu/\(stem).json")
        }

        return extractAssetText(from: jarData, matchingCandidates: candidates)
    }

    // MARK: - Multi-DEX Extraction Helper (shared with WoggSource)

    /// Extracts all `classes*.dex` binaries from a JAR/APK (both top-level and inside
    /// any unwrapped `assets/*.guard` archives), naturally sorted (`classes.dex`, `classes2.dex`, ...).
    public static func extractAllDexBuffers(from jarData: Data) -> [Data] {
        guard !jarData.isEmpty, jarData.count <= maxJarBytes else { return [] }
        return getOrParseArchive(jarData).dexBuffers
    }

    // MARK: - Main Structural Static Analysis Entrypoint

    public static func analyze(
        jarData: Data,
        api: String,
        siteKey: String = "",
        siteName: String = ""
    ) -> JarSpiderAnalysis {
        guard !jarData.isEmpty, jarData.count <= maxJarBytes else {
            return JarSpiderAnalysis(spiderClassName: stripCspPrefix(api))
        }

        let jarSha = sha256Hex(jarData)
        let cacheKey = sha256Hex(Data("\(jarSha)|\(api.lowercased())|\(siteKey)|\(siteName)".utf8))

        cacheLock.lock()
        if let cached = analysisCache[cacheKey] {
            if let idx = analysisOrder.firstIndex(of: cacheKey) {
                analysisOrder.remove(at: idx)
                analysisOrder.append(cacheKey)
            }
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        if let diskHit = loadDiskAnalysis(cacheKey: cacheKey) {
            storeMemoryAnalysis(diskHit, forKey: cacheKey)
            return diskHit
        }

        let archive = getOrParseArchive(jarData)
        let result = performAnalysis(
            archive: archive,
            api: api,
            siteKey: siteKey,
            siteName: siteName
        )

        storeMemoryAnalysis(result, forKey: cacheKey)
        saveDiskAnalysis(result, cacheKey: cacheKey)
        return result
    }

    private static func storeMemoryAnalysis(_ value: JarSpiderAnalysis, forKey key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let idx = analysisOrder.firstIndex(of: key) {
            analysisOrder.remove(at: idx)
        } else {
            while analysisOrder.count >= maxMemoryAnalysisEntries {
                let oldest = analysisOrder.removeFirst()
                analysisCache.removeValue(forKey: oldest)
            }
        }
        analysisCache[key] = value
        analysisOrder.append(key)
    }

    // MARK: - ZIP & Guard Archive Unpacking

    private struct ZipEntryMeta: Sendable {
        let name: String
        let normalizedPath: String
        let basename: String
        let method: Int
        let compSize: Int
        let uncompSize: Int
        let localHeaderOff: Int
    }

    private struct AssetPointer: Sendable {
        let normalizedPath: String
        let basename: String
        let sourceArchive: Data
        let entry: ZipEntryMeta
    }

    private final class ParsedJarArchive: @unchecked Sendable {
        let dexBuffers: [Data]
        let assetEntries: [AssetPointer]
        let embeddedAssetPaths: [String]

        init(dexBuffers: [Data], assetEntries: [AssetPointer], embeddedAssetPaths: [String]) {
            self.dexBuffers = dexBuffers
            self.assetEntries = assetEntries
            self.embeddedAssetPaths = embeddedAssetPaths
        }

        func readAsset(_ ptr: AssetPointer) -> Data? {
            JarDexAnalyzer.extractZipEntryBytes(from: ptr.sourceArchive, entry: ptr.entry, maxUncompSize: maxDexBytes)
        }
    }

    private static func getOrParseArchive(_ jarData: Data) -> ParsedJarArchive {
        let jarSha = sha256Hex(jarData)
        cacheLock.lock()
        if let cached = archiveCache[jarSha] {
            if let idx = archiveOrder.firstIndex(of: jarSha) {
                archiveOrder.remove(at: idx)
                archiveOrder.append(jarSha)
            }
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let parsed = unpackJarArchive(jarData)

        cacheLock.lock()
        if let idx = archiveOrder.firstIndex(of: jarSha) {
            archiveOrder.remove(at: idx)
        } else {
            while archiveOrder.count >= maxMemoryArchiveEntries {
                let oldest = archiveOrder.removeFirst()
                archiveCache.removeValue(forKey: oldest)
            }
        }
        archiveCache[jarSha] = parsed
        archiveOrder.append(jarSha)
        cacheLock.unlock()
        return parsed
    }

    private static func unpackJarArchive(_ jarData: Data) -> ParsedJarArchive {
        // Direct raw DEX input support (useful for unit tests or unpacked dex files)
        if looksLikeDexMagic(jarData) && jarData.count <= maxDexBytes {
            return ParsedJarArchive(dexBuffers: [jarData], assetEntries: [], embeddedAssetPaths: [])
        }

        let outerEntries = parseZipCentralDirectory(jarData)
        var dexEntries: [(order: Int, name: String, data: Data)] = []
        var assetPointers: [AssetPointer] = []
        var assetPaths: [String] = []
        var seenAssetPaths = Set<String>()
        var guardEntries: [ZipEntryMeta] = []

        for entry in outerEntries {
            let lower = entry.normalizedPath
            if isDexEntryName(lower) {
                if let dex = extractZipEntryBytes(from: jarData, entry: entry, maxUncompSize: maxDexBytes),
                   looksLikeDexMagic(dex)
                {
                    dexEntries.append((dexNaturalOrder(entry.basename), lower, dex))
                }
            } else if lower.hasSuffix(".guard") {
                guardEntries.append(entry)
            }

            if lower.hasPrefix("assets/") && !lower.hasSuffix("/") {
                if seenAssetPaths.insert(lower).inserted {
                    assetPaths.append(entry.name)
                    assetPointers.append(AssetPointer(
                        normalizedPath: lower,
                        basename: entry.basename,
                        sourceArchive: jarData,
                        entry: entry
                    ))
                }
            }
        }

        // Prioritize canonical guard blobs first (`ftyshinidie.guard`, `wexshinidie.guard`), then others
        guardEntries.sort { lhs, rhs in
            let lPrio = guardPriority(lhs.normalizedPath)
            let rPrio = guardPriority(rhs.normalizedPath)
            if lPrio != rPrio { return lPrio < rPrio }
            return lhs.normalizedPath < rhs.normalizedPath
        }

        var guardDexList: [(order: Int, name: String, data: Data)] = []
        for gEntry in guardEntries {
            guard let rawGuard = extractZipEntryBytes(from: jarData, entry: gEntry, maxUncompSize: maxJarBytes),
                  !rawGuard.isEmpty
            else { continue }

            let candidatePayloads: [Data]
            if gEntry.normalizedPath.contains("wex") {
                candidatePayloads = [unwrapWexGuard(rawGuard), unwrapGuardXor(rawGuard), rawGuard]
            } else {
                candidatePayloads = [unwrapGuardXor(rawGuard), unwrapWexGuard(rawGuard), rawGuard]
            }
            for payload in candidatePayloads {
                if looksLikeDexMagic(payload), payload.count <= maxDexBytes {
                    guardDexList.append((0, gEntry.normalizedPath, payload))
                    break
                }
                if looksLikeZipMagic(payload) {
                    let innerEntries = parseZipCentralDirectory(payload)
                    var foundInner = false
                    for inner in innerEntries {
                        let innerLower = inner.normalizedPath
                        if isDexEntryName(innerLower),
                           let dex = extractZipEntryBytes(from: payload, entry: inner, maxUncompSize: maxDexBytes),
                           looksLikeDexMagic(dex)
                        {
                            guardDexList.append((dexNaturalOrder(inner.basename), "\(gEntry.normalizedPath)!\(innerLower)", dex))
                            foundInner = true
                        } else if innerLower.hasPrefix("assets/") && !innerLower.hasSuffix("/") {
                            if seenAssetPaths.insert(innerLower).inserted {
                                assetPaths.append(inner.name)
                                assetPointers.append(AssetPointer(
                                    normalizedPath: innerLower,
                                    basename: inner.basename,
                                    sourceArchive: payload,
                                    entry: inner
                                ))
                            }
                        }
                    }
                    if foundInner { break }
                }
            }
        }

        dexEntries.sort {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.name < $1.name
        }
        guardDexList.sort {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.name < $1.name
        }

        // Guard-protected DEXes take priority (they contain the real spider classes when outer classes.dex is a stub)
        var allDex: [Data] = []
        var seenDexHashes = Set<String>()
        for item in guardDexList + dexEntries {
            let digest = sha256Hex(item.data)
            if seenDexHashes.insert(digest).inserted {
                allDex.append(item.data)
            }
        }

        return ParsedJarArchive(
            dexBuffers: allDex,
            assetEntries: assetPointers,
            embeddedAssetPaths: assetPaths
        )
    }

    private static func guardPriority(_ normalizedPath: String) -> Int {
        if normalizedPath == "assets/ftyshinidie.guard" { return 0 }
        if normalizedPath == "assets/wexshinidie.guard" { return 1 }
        if normalizedPath.hasPrefix("assets/") { return 2 }
        return 3
    }

    public static func unwrapGuardXor(_ raw: Data) -> Data {
        var bytes = [UInt8](raw)
        for i in 0..<bytes.count {
            let b = bytes[i]
            if b == 1 || b == 2 || b == 5 || b == 6 {
                bytes[i] = b ^ 7
            }
        }
        return Data(bytes)
    }

    private static let wexGuardLookupTable: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for b in 0..<256 {
            let s: UInt8
            switch b {
            case 2: s = 9
            case 9: s = 2
            case 4: s = 8
            case 8: s = 4
            default: s = UInt8(b)
            }
            let x = s ^ 0x5F
            table[b] = (x >> 1) | ((x & 1) << 7)
        }
        return table
    }()

    /// Unwraps WEX `.guard` blobs (e.g. `assets/wexshinidie.guard`): swap bytes `2↔9, 4↔8`, XOR `0x5F`, ROR 1.
    public static func unwrapWexGuard(_ raw: Data) -> Data {
        guard !raw.isEmpty else { return Data() }
        let table = wexGuardLookupTable
        var out = [UInt8](repeating: 0, count: raw.count)
        raw.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<raw.count {
                out[i] = table[Int(ptr[i])]
            }
        }
        return Data(out)
    }

    private static func looksLikeZipMagic(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let s = data.startIndex
        return data[s] == 0x50 && data[s + 1] == 0x4B && data[s + 2] == 0x03 && data[s + 3] == 0x04
    }

    private static func looksLikeDexMagic(_ data: Data) -> Bool {
        guard data.count >= 112 else { return false }
        let s = data.startIndex
        return data[s] == 0x64
            && data[s + 1] == 0x65
            && data[s + 2] == 0x78
            && data[s + 3] == 0x0A
            && data[s + 4] == 0x30
            && (data[s + 5] == 0x33 || data[s + 5] == 0x34)
            && data[s + 6] >= 0x30 && data[s + 6] <= 0x39
            && data[s + 7] == 0x00
    }

    private static func isDexEntryName(_ lowerPath: String) -> Bool {
        let base = lowerPath.components(separatedBy: "/").last ?? lowerPath
        guard base.hasPrefix("classes") && base.hasSuffix(".dex") else { return false }
        // Only root-level `classes*.dex` (avoid `META-INF/...` or nested unrelated dex)
        return !lowerPath.contains("/")
    }

    private static func dexNaturalOrder(_ lowerBasename: String) -> Int {
        if lowerBasename == "classes.dex" { return 1 }
        let middle = lowerBasename
            .replacingOccurrences(of: "classes", with: "")
            .replacingOccurrences(of: ".dex", with: "")
        return Int(middle) ?? 9999
    }

    private static func parseZipCentralDirectory(_ data: Data) -> [ZipEntryMeta] {
        let bytes = [UInt8](data)
        let n = bytes.count
        guard n >= 22 else { return [] }

        func u16(_ off: Int) -> Int {
            Int(bytes[off]) | (Int(bytes[off + 1]) << 8)
        }
        func u32(_ off: Int) -> Int {
            let v = UInt32(bytes[off])
                | (UInt32(bytes[off + 1]) << 8)
                | (UInt32(bytes[off + 2]) << 16)
                | (UInt32(bytes[off + 3]) << 24)
            return Int(v)
        }

        // Locate EOCD (`PK\x05\x06`) scanning backwards up to 65557 + 22 bytes.
        let minPos = max(0, n - 65_579)
        var exactEocd: Int?
        var relaxedEocd: Int?
        var pos = n - 22
        while pos >= minPos {
            if bytes[pos] == 0x50 && bytes[pos + 1] == 0x4B && bytes[pos + 2] == 0x05 && bytes[pos + 3] == 0x06 {
                let commentLen = u16(pos + 20)
                let cdSize = u32(pos + 12)
                let cdOffset = u32(pos + 16)
                if cdOffset >= 0 && cdSize >= 0 && cdOffset + cdSize <= pos {
                    if pos + 22 + commentLen == n {
                        exactEocd = pos
                        break
                    }
                    if relaxedEocd == nil {
                        relaxedEocd = pos
                    }
                }
            }
            pos -= 1
        }

        guard let eocd = exactEocd ?? relaxedEocd else { return [] }
        let declaredEntries = u16(eocd + 10)
        let cdSize = u32(eocd + 12)
        let cdOffset = u32(eocd + 16)
        let cdEnd = cdOffset + cdSize
        guard cdOffset >= 0, cdSize > 0, cdEnd <= n else { return [] }

        var entries: [ZipEntryMeta] = []
        let limit = declaredEntries == 0xFFFF ? maxZipEntries : min(declaredEntries, maxZipEntries)
        var cursor = cdOffset
        var parsedCount = 0

        while cursor + 46 <= cdEnd && parsedCount < limit {
            guard bytes[cursor] == 0x50,
                  bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01,
                  bytes[cursor + 3] == 0x02
            else {
                break
            }

            let method = u16(cursor + 10)
            let compSize = u32(cursor + 20)
            let uncompSize = u32(cursor + 24)
            let nameLen = u16(cursor + 28)
            let extraLen = u16(cursor + 30)
            let commentLen = u16(cursor + 32)
            let localHeaderOff = u32(cursor + 42)

            let nextCursor = cursor + 46 + nameLen + extraLen + commentLen
            guard nextCursor <= cdEnd else { break }

            let nameSlice = Data(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let rawName = String(decoding: nameSlice, as: UTF8.self)
            cursor = nextCursor
            parsedCount += 1

            let safeName = rawName.replacingOccurrences(of: "\\", with: "/")
            guard !safeName.isEmpty,
                  !safeName.contains("\0"),
                  !safeName.hasPrefix("/"),
                  !safeName.split(separator: "/").contains(where: { $0 == ".." })
            else {
                continue
            }

            let normalized = safeName.lowercased()
            let base = normalized.components(separatedBy: "/").last ?? normalized
            entries.append(ZipEntryMeta(
                name: safeName,
                normalizedPath: normalized,
                basename: base,
                method: method,
                compSize: compSize,
                uncompSize: uncompSize,
                localHeaderOff: localHeaderOff
            ))
        }
        return entries
    }

    private static func extractZipEntryBytes(
        from archiveData: Data,
        entry: ZipEntryMeta,
        maxUncompSize: Int
    ) -> Data? {
        guard entry.compSize >= 0,
              entry.uncompSize >= 0,
              entry.uncompSize <= maxUncompSize,
              entry.localHeaderOff >= 0,
              entry.localHeaderOff + 30 <= archiveData.count
        else {
            return nil
        }

        let start = archiveData.startIndex
        let lh = start + entry.localHeaderOff
        guard archiveData[lh] == 0x50,
              archiveData[lh + 1] == 0x4B,
              archiveData[lh + 2] == 0x03,
              archiveData[lh + 3] == 0x04
        else {
            return nil
        }

        let localNameLen = Int(archiveData[lh + 26]) | (Int(archiveData[lh + 27]) << 8)
        let localExtraLen = Int(archiveData[lh + 28]) | (Int(archiveData[lh + 29]) << 8)
        let dataStartOff = entry.localHeaderOff + 30 + localNameLen + localExtraLen
        guard dataStartOff >= 0, dataStartOff + entry.compSize <= archiveData.count else {
            return nil
        }

        let slice = archiveData[(start + dataStartOff)..<(start + dataStartOff + entry.compSize)]
        if entry.method == 0 {
            return Data(slice)
        }
        if entry.method == 8 {
            return ConfigDecoder.decompressDeflate(Data(slice))
        }
        return nil
    }

    // MARK: - Multi-DEX Structural Analysis

    private static func performAnalysis(
        archive: ParsedJarArchive,
        api: String,
        siteKey: String,
        siteName: String
    ) -> JarSpiderAnalysis {
        let rawSpiderName = stripCspPrefix(api)
        let baseSpiderName = stripGuardSuffix(rawSpiderName)
        let candidateSimpleNames = buildCandidateClassNames(
            api: api,
            rawSpiderName: rawSpiderName,
            baseSpiderName: baseSpiderName,
            siteKey: siteKey
        )

        var readers: [DexFileReader] = []
        readers.reserveCapacity(archive.dexBuffers.count)
        for dexData in archive.dexBuffers {
            if let reader = DexFileReader(data: dexData) {
                readers.append(reader)
            }
        }

        guard !readers.isEmpty else {
            return JarSpiderAnalysis(
                spiderClassName: baseSpiderName,
                embeddedAssets: archive.embeddedAssetPaths,
                dexCount: archive.dexBuffers.count
            )
        }

        // Locate target spider class across all DEX files
        var matchedClass: (readerIndex: Int, classIndex: Int, descriptor: String, superclass: String)?
        for cand in candidateSimpleNames {
            let exactTarget = "Lcom/github/catvod/spider/\(cand);".lowercased()
            for (rIdx, reader) in readers.enumerated() {
                if let hit = reader.findClass(exactLowercaseDescriptor: exactTarget) {
                    matchedClass = (rIdx, hit.index, hit.descriptor, hit.superclass)
                    break
                }
            }
            if matchedClass != nil { break }
        }

        // Secondary fuzzy suffix match under `Lcom/github/catvod/spider/`
        if matchedClass == nil {
            for cand in candidateSimpleNames {
                let suffix = "/\(cand);".lowercased()
                for (rIdx, reader) in readers.enumerated() {
                    if let hit = reader.findSpiderClass(endingWithLowercase: suffix) {
                        matchedClass = (rIdx, hit.index, hit.descriptor, hit.superclass)
                        break
                    }
                }
                if matchedClass != nil { break }
            }
        }

        // Pre-index all `Lcom/github/catvod/spider/merge/*` `<clinit>` short[] tables across every DEX
        // so cross-class XOR decoders (`([S,I,I,I)` / `(I,I,I)`) decode cleanly even across multi-DEX archives.
        var globalMergeShortTables: [String: [UInt16]] = [:]
        var globalMergeShortTablesByField: [String: [UInt16]] = [:]
        if matchedClass != nil {
            for reader in readers {
                let indexed = reader.indexMergeShortTables()
                for (clsDesc, table) in indexed.byClass {
                    if let existing = globalMergeShortTables[clsDesc], existing.count >= table.count {
                        continue
                    }
                    globalMergeShortTables[clsDesc] = table
                }
                for (fieldKey, table) in indexed.byField {
                    if let existing = globalMergeShortTablesByField[fieldKey], existing.count >= table.count {
                        continue
                    }
                    globalMergeShortTablesByField[fieldKey] = table
                }
            }
        }

        var collectedStrings: [String] = []
        var cryptoMethodStrings: [String] = []
        var matchedDesc = ""
        var superDesc = ""

        if let hit = matchedClass {
            matchedDesc = hit.descriptor
            superDesc = hit.superclass

            var visitedDescriptors = Set<String>()
            var queue: [(descriptor: String, depth: Int)] = [(hit.descriptor, 0)]
            if hit.superclass.hasPrefix("Lcom/github/catvod/spider/") {
                queue.append((hit.superclass, 1))
            }

            let innerPrefix: String = {
                if hit.descriptor.hasSuffix(";") {
                    return String(hit.descriptor.dropLast()) + "$"
                }
                return ""
            }()

            var companionCount = 0
            let maxCompanions = 16

            while !queue.isEmpty {
                let (desc, depth) = queue.removeFirst()
                guard visitedDescriptors.insert(desc).inserted else { continue }

                for reader in readers {
                    guard let cls = reader.findClass(exactDescriptor: desc) else { continue }
                    let extraction = reader.extractClassConstants(
                        classIndex: cls.index,
                        currentDescriptor: cls.descriptor,
                        globalMergeShortTables: globalMergeShortTables,
                        globalMergeShortTablesByField: globalMergeShortTablesByField
                    )
                    collectedStrings.append(contentsOf: extraction.strings)
                    cryptoMethodStrings.append(contentsOf: extraction.cryptoContextStrings)

                    if depth == 0 && !cls.superclass.isEmpty && cls.superclass.hasPrefix("Lcom/github/catvod/spider/") {
                        queue.append((cls.superclass, 1))
                    }

                    if depth <= 1 && companionCount < maxCompanions {
                        for refDesc in extraction.referencedDescriptors {
                            let isMergeHelper = refDesc.hasPrefix("Lcom/github/catvod/spider/merge/")
                            let isInner = !innerPrefix.isEmpty && refDesc.hasPrefix(innerPrefix)
                            let isParentSpider = refDesc.hasPrefix("Lcom/github/catvod/spider/")
                                && !refDesc.contains("/crawler/")
                                && refDesc == cls.superclass
                            if (isMergeHelper || isInner || isParentSpider), !visitedDescriptors.contains(refDesc) {
                                companionCount += 1
                                queue.append((refDesc, depth + 1))
                                if companionCount >= maxCompanions { break }
                            }
                        }
                    }
                }
            }
        }

        // Expand Base64-encoded strings into additional candidate strings
        var expandedStrings: [String] = []
        expandedStrings.reserveCapacity(collectedStrings.count)
        var seenRawStrings = Set<String>()
        for raw in collectedStrings {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 8192 else { continue }
            if seenRawStrings.insert(trimmed).inserted {
                expandedStrings.append(trimmed)
            }
            if let decoded = tryDecodeInterestingBase64(trimmed),
               seenRawStrings.insert(decoded).inserted
            {
                expandedStrings.append(decoded)
            }
        }

        return classifyStrings(
            spiderClassName: baseSpiderName.isEmpty ? rawSpiderName : baseSpiderName,
            matchedDescriptor: matchedDesc,
            superclassDescriptor: superDesc,
            strings: expandedStrings,
            cryptoContextStrings: cryptoMethodStrings,
            embeddedAssets: archive.embeddedAssetPaths,
            dexCount: archive.dexBuffers.count
        )
    }

    private static func buildCandidateClassNames(
        api: String,
        rawSpiderName: String,
        baseSpiderName: String,
        siteKey: String
    ) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            if seen.insert(cleaned.lowercased()).inserted {
                out.append(cleaned)
            }
        }
        let variantStripped = stripCspPrefix(CmsSite.stripCspVariantSuffixes(api))
        add(baseSpiderName)
        add(rawSpiderName)
        add(variantStripped)

        for stem in [baseSpiderName, variantStripped] where !stem.isEmpty {
            let lowerStem = stem.lowercased()
            if !lowerStem.hasPrefix("wex") {
                add("Wex\(stem)")
                add("WexAi\(stem)")
                add("AiNew\(stem)")
                add("Ai\(stem)")
                add("New\(stem)")
                add("Music\(stem)")
                add("MusicAi\(stem)")
            } else {
                let unprefixed = String(stem.dropFirst(3))
                add(unprefixed)
                if unprefixed.lowercased().hasPrefix("ai") && unprefixed.count > 2 {
                    add(String(unprefixed.dropFirst(2)))
                }
            }
            if lowerStem.hasPrefix("sixv") || lowerStem == "6v" {
                add("SixV")
                add("SixVNew")
                add("Xb6v")
                add("Dy6v")
            }
            if lowerStem.contains("hanquan") || lowerStem.contains("hxq") {
                add("Hanxiaoquan")
                add("Wexhanxiaoquan")
                add("Hanquan")
            }
            if lowerStem.contains("aidj") || lowerStem == "dj" {
                add("AiDj")
                add("Dj")
                add("MusicDj")
            }
        }

        let keyNoCsp = stripGuardSuffix(stripCspPrefix(siteKey))
        if !keyNoCsp.isEmpty && keyNoCsp.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
            add(keyNoCsp)
            add("Wex\(keyNoCsp)")
            add("Ai\(keyNoCsp)")
        }
        return out
    }

    private static func classifyStrings(
        spiderClassName: String,
        matchedDescriptor: String,
        superclassDescriptor: String,
        strings: [String],
        cryptoContextStrings: [String],
        embeddedAssets: [String],
        dexCount: Int
    ) -> JarSpiderAnalysis {
        var allUrls: [String] = []
        var seenUrls = Set<String>()
        var candidateDomains: [String] = []
        var seenDomains = Set<String>()
        var apiPaths: [String] = []
        var seenPaths = Set<String>()
        var aesKeys: [String] = []
        var seenKeys = Set<String>()
        var aesIvs: [String] = []
        var seenIvs = Set<String>()
        var userAgents: [String] = []
        var seenUas = Set<String>()
        var headers: [String: String] = [:]

        let urlRegex = try? NSRegularExpression(
            pattern: #"https?://[^\s"'<>\\`\x00-\x1F]+"#,
            options: [.caseInsensitive]
        )

        func registerUrl(_ rawUrl: String) {
            var cleaned = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = cleaned.last, ",;.)]}\"'".contains(last) {
                cleaned.removeLast()
            }
            guard cleaned.count >= 10, cleaned.count <= 2048,
                  let comps = URLComponents(string: cleaned),
                  let scheme = comps.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = comps.host?.lowercased(),
                  !host.isEmpty,
                  host.contains("."),
                  !noiseHosts.contains(host),
                  !host.hasSuffix(".w3.org"),
                  !host.hasSuffix(".android.com")
            else {
                return
            }

            if seenUrls.insert(cleaned).inserted {
                allUrls.append(cleaned)
            }

            let path = comps.path
            let lowerPath = path.lowercased()
            if apiPathMarkers.contains(where: { lowerPath.contains($0) }) {
                if seenPaths.insert(path).inserted {
                    apiPaths.append(path)
                }
            }

            if !nonSiteDomainHosts.contains(host) {
                let portSuffix: String = {
                    guard let p = comps.port else { return "" }
                    if (scheme == "http" && p == 80) || (scheme == "https" && p == 443) { return "" }
                    return ":\(p)"
                }()
                let origin = "\(scheme)://\(host)\(portSuffix)"
                if seenDomains.insert(origin).inserted {
                    candidateDomains.append(origin)
                }
            }
        }

        for str in strings {
            let lower = str.lowercased()

            // 1. Extract embedded or standalone HTTP(S) URLs
            if lower.contains("http://") || lower.contains("https://"), let re = urlRegex {
                let nsRange = NSRange(str.startIndex..., in: str)
                for m in re.matches(in: str, range: nsRange) {
                    if let r = Range(m.range, in: str) {
                        registerUrl(String(str[r]))
                    }
                }
            }

            // 2. Standalone API paths
            if str.hasPrefix("/") && str.count <= 256 && !str.contains(" ") && !str.contains("\n") {
                if apiPathMarkers.contains(where: { lower.contains($0) }) {
                    if seenPaths.insert(str).inserted {
                        apiPaths.append(str)
                    }
                }
            } else if lower.contains("initv119") || lower.contains("qijiappapi") || lower.contains("getappapi") {
                if str.count <= 256 && !str.contains("\n") && seenPaths.insert(str).inserted {
                    apiPaths.append(str)
                }
            }

            // 3. User-Agents
            if str.count <= 512 && !str.contains("\n") && !str.contains("\r") {
                if str.hasPrefix("Mozilla/") || str.hasPrefix("okhttp/") || str.hasPrefix("Dalvik/") {
                    if seenUas.insert(str).inserted {
                        userAgents.append(str)
                    }
                }
            }

            // 4. Inline header strings (`Key: Value` for Referer/Origin)
            if str.count <= 256 && !str.contains("\n"), let colonIdx = str.firstIndex(of: ":") {
                let hk = String(str[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let hv = String(str[str.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                let lhk = hk.lowercased()
                if ["referer", "origin", "user-agent"].contains(lhk), !hv.isEmpty, headers[hk] == nil {
                    headers[hk] = hv
                }
            }
        }

        // 5. AES Key & IV candidates extracted from crypto-context methods
        let candidateCryptoPool = cryptoContextStrings.isEmpty ? [] : cryptoContextStrings
        var keyCandidates: [String] = []
        for s in candidateCryptoPool {
            guard isLikelyAesKeyOrIv(s) else { continue }
            keyCandidates.append(s)
        }
        // First 16/32-char crypto string -> key; distinct second 16-char string -> iv
        for (idx, cand) in keyCandidates.enumerated() {
            if idx == 0 {
                if seenKeys.insert(cand).inserted { aesKeys.append(cand) }
            } else if cand.count == 16 && idx == 1 {
                if seenIvs.insert(cand).inserted { aesIvs.append(cand) }
                if seenKeys.insert(cand).inserted { aesKeys.append(cand) }
            } else {
                if seenKeys.insert(cand).inserted { aesKeys.append(cand) }
                if cand.count == 16 && seenIvs.insert(cand).inserted { aesIvs.append(cand) }
            }
        }
        if aesIvs.isEmpty, let firstKey = aesKeys.first, firstKey.count == 16 {
            aesIvs.append(firstKey)
        }

        if let firstUa = userAgents.first, headers["User-Agent"] == nil {
            headers["User-Agent"] = firstUa
        }

        return JarSpiderAnalysis(
            spiderClassName: spiderClassName,
            matchedClassDescriptor: matchedDescriptor,
            superclassDescriptor: superclassDescriptor,
            candidateDomains: candidateDomains,
            apiPaths: apiPaths,
            aesKeys: aesKeys,
            aesIvs: aesIvs,
            userAgents: userAgents,
            headers: headers,
            embeddedAssets: embeddedAssets,
            allExtractedUrls: allUrls,
            dexCount: dexCount
        )
    }

    private static func isLikelyAesKeyOrIv(_ value: String) -> Bool {
        let len = value.utf8.count
        guard len == 16 || len == 32 else { return false }
        let lower = value.lowercased()
        if nonKeyNoiseWords.contains(lower) { return false }
        if lower.hasPrefix("http") || lower.contains("/") || lower.contains(" ") || lower.contains("\n") {
            return false
        }
        var hasLetter = false
        var hasDigit = false
        for b in value.utf8 {
            guard b >= 0x21 && b <= 0x7E else { return false }
            if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) { hasLetter = true }
            if b >= 0x30 && b <= 0x39 { hasDigit = true }
        }
        // Require alphanumeric mix or hex/key-like token (avoid pure English words like "UnsupportedClass")
        if hasLetter && hasDigit { return true }
        // Accept pure-hex 16/32 keys or symbol-containing keys
        let hasSymbol = value.utf8.contains { b in
            !((b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39))
        }
        return hasSymbol
    }

    private static func tryDecodeInterestingBase64(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 && trimmed.count <= 4096 else { return nil }
        let hasUrlPrefix = trimmed.hasPrefix("aHR0cDov") || trimmed.hasPrefix("aHR0cHM6")
        guard hasUrlPrefix || trimmed.allSatisfy({ ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "/" || ch == "=" || ch == "-" || ch == "_")
        }) else {
            return nil
        }

        var normalized = trimmed
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = normalized.count % 4
        if rem != 0 {
            normalized.append(String(repeating: "=", count: 4 - rem))
        }
        guard let decodedData = Data(base64Encoded: normalized),
              let text = String(data: decodedData, encoding: .utf8)
        else {
            return nil
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = clean.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || clean.hasPrefix("{") || lower.contains("/api.php/") {
            return clean
        }
        return nil
    }

    // MARK: - String Normalization Helpers

    private static func stripCspPrefix(_ api: String) -> String {
        let trimmed = api.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("csp_") {
            return String(trimmed.dropFirst(4))
        }
        return trimmed
    }

    private static func stripGuardSuffix(_ name: String) -> String {
        if name.lowercased().hasSuffix("guard") && name.count > 5 {
            return String(name.dropLast(5))
        }
        return name
    }

    private static func normalizeAssetHint(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let lower = s.lowercased()
        if lower.hasPrefix("assets://") {
            s = String(s.dropFirst("assets://".count))
        } else if lower.hasPrefix("clan://localhost/") {
            s = String(s.dropFirst("clan://localhost/".count))
        } else if lower.hasPrefix("clan://") {
            s = String(s.dropFirst("clan://".count))
        } else if lower.hasPrefix("file://") {
            s = String(s.dropFirst("file://".count))
        }
        if let qIdx = s.firstIndex(of: "?") { s = String(s[..<qIdx]) }
        if let fIdx = s.firstIndex(of: "#") { s = String(s[..<fIdx]) }
        s = s.replacingOccurrences(of: "\\", with: "/")
        while s.hasPrefix("./") { s = String(s.dropFirst(2)) }
        while s.hasPrefix("/") { s = String(s.dropFirst(1)) }
        return s
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Structural DEX Reader (Zero Execution)

    private final class DexFileReader {
        private let bytes: [UInt8]
        private let stringIdsCount: Int
        private let stringIdsOff: Int
        private let typeIdsCount: Int
        private let typeIdsOff: Int
        private let protoIdsCount: Int
        private let protoIdsOff: Int
        private let fieldIdsCount: Int
        private let fieldIdsOff: Int
        private let methodIdsCount: Int
        private let methodIdsOff: Int
        private let classDefsCount: Int
        private let classDefsOff: Int

        private var stringCache: [Int: String] = [:]
        private var classIndexByLower: [String: (index: Int, descriptor: String, superclass: String)] = [:]
        private var classIndexByExact: [String: (index: Int, descriptor: String, superclass: String)] = [:]
        private var spiderClasses: [(lowerDesc: String, index: Int, descriptor: String, superclass: String)] = []

        struct ClassExtraction {
            var strings: [String] = []
            var cryptoContextStrings: [String] = []
            var referencedDescriptors: Set<String> = []
        }

        init?(data: Data) {
            guard data.count >= 112, data.count <= JarDexAnalyzer.maxDexBytes else { return nil }
            let raw = [UInt8](data)
            guard raw[0] == 0x64, raw[1] == 0x65, raw[2] == 0x78, raw[3] == 0x0A,
                  raw[4] == 0x30, (raw[5] == 0x33 || raw[5] == 0x34),
                  raw[6] >= 0x30, raw[6] <= 0x39, raw[7] == 0x00
            else {
                return nil
            }

            func readU32(_ off: Int) -> Int {
                let v = UInt32(raw[off])
                    | (UInt32(raw[off + 1]) << 8)
                    | (UInt32(raw[off + 2]) << 16)
                    | (UInt32(raw[off + 3]) << 24)
                return Int(v)
            }

            let fileSize = readU32(32)
            let headerSize = readU32(36)
            let endianTag = readU32(40)
            guard fileSize >= 112, fileSize <= raw.count, headerSize >= 112, endianTag == 0x1234_5678 else {
                return nil
            }

            self.bytes = raw
            self.stringIdsCount = readU32(56)
            self.stringIdsOff = readU32(60)
            self.typeIdsCount = readU32(64)
            self.typeIdsOff = readU32(68)
            self.protoIdsCount = readU32(72)
            self.protoIdsOff = readU32(76)
            self.fieldIdsCount = readU32(80)
            self.fieldIdsOff = readU32(84)
            self.methodIdsCount = readU32(88)
            self.methodIdsOff = readU32(92)
            self.classDefsCount = readU32(96)
            self.classDefsOff = readU32(100)

            guard stringIdsCount >= 0, stringIdsCount <= 524_288,
                  stringIdsOff + stringIdsCount * 4 <= raw.count,
                  typeIdsCount >= 0, typeIdsCount <= 262_144,
                  typeIdsOff + typeIdsCount * 4 <= raw.count,
                  classDefsCount >= 0, classDefsCount <= 262_144,
                  classDefsOff + classDefsCount * 32 <= raw.count
            else {
                return nil
            }

            buildClassIndex()
        }

        private func u16(_ off: Int) -> Int? {
            guard off >= 0, off + 2 <= bytes.count else { return nil }
            return Int(bytes[off]) | (Int(bytes[off + 1]) << 8)
        }

        private func u32(_ off: Int) -> Int? {
            guard off >= 0, off + 4 <= bytes.count else { return nil }
            let v = UInt32(bytes[off])
                | (UInt32(bytes[off + 1]) << 8)
                | (UInt32(bytes[off + 2]) << 16)
                | (UInt32(bytes[off + 3]) << 24)
            return Int(v)
        }

        private func s32(_ off: Int) -> Int? {
            guard off >= 0, off + 4 <= bytes.count else { return nil }
            let v = UInt32(bytes[off])
                | (UInt32(bytes[off + 1]) << 8)
                | (UInt32(bytes[off + 2]) << 16)
                | (UInt32(bytes[off + 3]) << 24)
            return Int(Int32(bitPattern: v))
        }

        private func uleb128(_ off: Int) -> (value: Int, next: Int)? {
            var value = 0
            for i in 0..<5 {
                guard off + i < bytes.count else { return nil }
                let b = Int(bytes[off + i])
                if i == 4 && b > 15 { return nil }
                value |= (b & 0x7F) << (i * 7)
                if (b & 0x80) == 0 {
                    return (value, off + i + 1)
                }
            }
            return nil
        }

        private func sleb128(_ off: Int) -> (value: Int, next: Int)? {
            var result = 0
            var shift = 0
            for i in 0..<5 {
                guard off + i < bytes.count else { return nil }
                let b = Int(bytes[off + i])
                result |= (b & 0x7F) << shift
                shift += 7
                if (b & 0x80) == 0 {
                    if shift < 32 && (b & 0x40) != 0 {
                        result |= -(1 << shift)
                    }
                    return (result, off + i + 1)
                }
            }
            return nil
        }

        private func readString(_ idx: Int) -> String? {
            guard idx >= 0, idx < stringIdsCount else { return nil }
            if let cached = stringCache[idx] { return cached }
            guard let strDataOff = u32(stringIdsOff + idx * 4),
                  let hdr = uleb128(strDataOff)
            else { return nil }

            let utf16Len = hdr.value
            guard utf16Len >= 0, utf16Len <= 1_048_576 else { return nil }

            var p = hdr.next
            var rawBytes: [UInt8] = []
            rawBytes.reserveCapacity(min(utf16Len + 16, 4096))
            while p < bytes.count && bytes[p] != 0 {
                rawBytes.append(bytes[p])
                p += 1
                if rawBytes.count > 2_097_152 { return nil }
            }

            let decoded: String
            if let utf8Str = String(bytes: rawBytes, encoding: .utf8) {
                decoded = utf8Str
            } else {
                // MUTF-8 fallback decode
                decoded = decodeMutf8(rawBytes)
            }
            stringCache[idx] = decoded
            return decoded
        }

        private func decodeMutf8(_ raw: [UInt8]) -> String {
            var units: [UInt16] = []
            units.reserveCapacity(raw.count)
            var p = 0
            while p < raw.count {
                let b0 = Int(raw[p]); p += 1
                if b0 < 0x80 {
                    units.append(UInt16(b0))
                } else if (b0 & 0xE0) == 0xC0, p < raw.count {
                    let b1 = Int(raw[p]); p += 1
                    let part0 = (b0 & 0x1F) << 6
                    let part1 = b1 & 0x3F
                    units.append(UInt16(part0 | part1))
                } else if (b0 & 0xF0) == 0xE0, p + 1 < raw.count {
                    let b1 = Int(raw[p]); p += 1
                    let b2 = Int(raw[p]); p += 1
                    let part0 = (b0 & 0x0F) << 12
                    let part1 = (b1 & 0x3F) << 6
                    let part2 = b2 & 0x3F
                    units.append(UInt16(part0 | part1 | part2))
                }
            }
            return String(utf16CodeUnits: units, count: units.count)
        }

        private func readType(_ idx: Int) -> String? {
            guard idx >= 0, idx < typeIdsCount,
                  let strIdx = u32(typeIdsOff + idx * 4)
            else { return nil }
            return readString(strIdx)
        }

        private func readProtoSignature(_ protoIdx: Int) -> String? {
            guard protoIdx >= 0, protoIdx < protoIdsCount else { return nil }
            let pOff = protoIdsOff + protoIdx * 12
            guard let retTypeIdx = u32(pOff + 4),
                  let retType = readType(retTypeIdx),
                  let paramsOff = u32(pOff + 8)
            else { return nil }
            if paramsOff == 0 { return "\(retType)()" }
            guard let count = u32(paramsOff), count >= 0, count <= 128 else { return nil }
            var params: [String] = []
            params.reserveCapacity(count)
            for i in 0..<count {
                guard let tIdx = u16(paramsOff + 4 + i * 2),
                      let t = readType(tIdx)
                else { return nil }
                params.append(t)
            }
            return "\(retType)(\(params.joined(separator: ",")))"
        }

        private func readFieldOwner(_ fieldIdx: Int) -> String? {
            guard fieldIdx >= 0, fieldIdx < fieldIdsCount,
                  let clsIdx = u16(fieldIdsOff + fieldIdx * 8)
            else { return nil }
            return readType(clsIdx)
        }

        private func readFieldInfo(_ fieldIdx: Int) -> (owner: String, type: String, name: String)? {
            guard fieldIdx >= 0, fieldIdx < fieldIdsCount else { return nil }
            let fOff = fieldIdsOff + fieldIdx * 8
            guard let clsIdx = u16(fOff),
                  let typeIdx = u16(fOff + 2),
                  let nameIdx = u32(fOff + 4),
                  let owner = readType(clsIdx),
                  let type = readType(typeIdx),
                  let name = readString(nameIdx)
            else { return nil }
            return (owner, type, name)
        }

        private func readMethodInfo(_ methodIdx: Int) -> (owner: String, protoIdx: Int, name: String)? {
            guard methodIdx >= 0, methodIdx < methodIdsCount else { return nil }
            let mOff = methodIdsOff + methodIdx * 8
            guard let clsIdx = u16(mOff),
                  let protoIdx = u16(mOff + 2),
                  let nameIdx = u32(mOff + 4),
                  let owner = readType(clsIdx),
                  let name = readString(nameIdx)
            else { return nil }
            return (owner, protoIdx, name)
        }

        private func buildClassIndex() {
            for i in 0..<classDefsCount {
                let off = classDefsOff + i * 32
                guard let clsTypeIdx = u32(off),
                      let desc = readType(clsTypeIdx)
                else { continue }

                let superDesc: String = {
                    if let sIdx = u32(off + 8), sIdx != 0xFFFF_FFFF, let st = readType(sIdx) {
                        return st
                    }
                    return ""
                }()

                let entry = (index: i, descriptor: desc, superclass: superDesc)
                classIndexByExact[desc] = entry
                let lower = desc.lowercased()
                if classIndexByLower[lower] == nil {
                    classIndexByLower[lower] = entry
                }
                if lower.hasPrefix("lcom/github/catvod/spider/") {
                    spiderClasses.append((lower, i, desc, superDesc))
                }
            }
        }

        func findClass(exactDescriptor: String) -> (index: Int, descriptor: String, superclass: String)? {
            classIndexByExact[exactDescriptor]
        }

        func findClass(exactLowercaseDescriptor: String) -> (index: Int, descriptor: String, superclass: String)? {
            classIndexByLower[exactLowercaseDescriptor]
        }

        func findSpiderClass(endingWithLowercase suffix: String) -> (index: Int, descriptor: String, superclass: String)? {
            if let hit = spiderClasses.first(where: { $0.lowerDesc.hasSuffix(suffix) }) {
                return (hit.index, hit.descriptor, hit.superclass)
            }
            return nil
        }

        private func decodeFillArrayShortPayload(codeStart: Int, insnsSize: Int, unit: Int) -> [UInt16]? {
            guard let rel = s32(codeStart + unit * 2 + 2) else { return nil }
            let payloadUnit = unit + rel
            guard payloadUnit >= 0, payloadUnit + 4 <= insnsSize else { return nil }
            let pOff = codeStart + payloadUnit * 2
            guard u16(pOff) == 0x0300,
                  let elemWidth = u16(pOff + 2),
                  elemWidth == 2,
                  let elemCount = u32(pOff + 4),
                  elemCount > 0, elemCount <= 16_384,
                  pOff + 8 + elemCount * 2 <= bytes.count
            else { return nil }
            var shorts: [UInt16] = []
            shorts.reserveCapacity(elemCount)
            for i in 0..<elemCount {
                if let sv = u16(pOff + 8 + i * 2) {
                    shorts.append(UInt16(sv))
                }
            }
            return shorts
        }

        private func decodeFillArrayBytePayload(codeStart: Int, insnsSize: Int, unit: Int) -> [UInt8]? {
            guard let rel = s32(codeStart + unit * 2 + 2) else { return nil }
            let payloadUnit = unit + rel
            guard payloadUnit >= 0, payloadUnit + 4 <= insnsSize else { return nil }
            let pOff = codeStart + payloadUnit * 2
            guard u16(pOff) == 0x0300,
                  let elemWidth = u16(pOff + 2),
                  elemWidth == 1,
                  let elemCount = u32(pOff + 4),
                  elemCount > 0, elemCount <= 16_384,
                  pOff + 8 + elemCount <= bytes.count
            else { return nil }
            return Array(bytes[(pOff + 8)..<(pOff + 8 + elemCount)])
        }

        /// Pre-indexes all `<clinit>` `short[]` XOR tables inside `Lcom/github/catvod/spider/merge/*`
        /// classes so cross-class `([S,I,I,I)` and `(I,I,I)` decoders resolve seamlessly.
        func indexMergeShortTables() -> (byClass: [String: [UInt16]], byField: [String: [UInt16]]) {
            var byClass: [String: [UInt16]] = [:]
            var byField: [String: [UInt16]] = [:]

            for item in spiderClasses where item.lowerDesc.hasPrefix("lcom/github/catvod/spider/merge/") {
                let cOff = classDefsOff + item.index * 32
                guard let classDataOff = u32(cOff + 24), classDataOff > 0 else { continue }
                var p = classDataOff
                var counts: [Int] = []
                var valid = true
                for _ in 0..<4 {
                    guard let r = uleb128(p), r.value <= 65_536 else { valid = false; break }
                    counts.append(r.value)
                    p = r.next
                }
                guard valid else { continue }
                for _ in 0..<(counts[0] + counts[1]) {
                    guard let a = uleb128(p), let b = uleb128(a.next) else { valid = false; break }
                    p = b.next
                }
                guard valid else { continue }

                // Direct methods contain `<clinit>`
                var methodIdx = 0
                for _ in 0..<counts[2] {
                    guard let delta = uleb128(p),
                          let access = uleb128(delta.next),
                          let code = uleb128(access.next)
                    else { break }
                    p = code.next
                    methodIdx += delta.value
                    guard code.value != 0,
                          let info = readMethodInfo(methodIdx),
                          info.name == "<clinit>",
                          let insnsSize = u32(code.value + 12),
                          insnsSize > 0, insnsSize <= 65_536,
                          code.value + 16 + insnsSize * 2 <= bytes.count
                    else { continue }

                    let codeStart = code.value + 16
                    var regShorts: [Int: [UInt16]] = [:]
                    var bestTable: [UInt16]?
                    var u = 0
                    while u < insnsSize {
                        guard let width = insnWidth(codeOff: code.value, unit: u, size: insnsSize),
                              let w0 = u16(codeStart + u * 2)
                        else { break }
                        if w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300 {
                            let op = w0 & 0xFF
                            if op == 0x26, let shorts = decodeFillArrayShortPayload(codeStart: codeStart, insnsSize: insnsSize, unit: u) {
                                let dstReg = (w0 >> 8) & 0xFF
                                regShorts[dstReg] = shorts
                                if bestTable == nil || shorts.count > (bestTable?.count ?? 0) {
                                    bestTable = shorts
                                }
                            } else if op == 0x69, let fIdx = u16(codeStart + u * 2 + 2) {
                                let srcReg = (w0 >> 8) & 0xFF
                                if let shorts = regShorts[srcReg], let fInfo = readFieldInfo(fIdx), fInfo.type == "[S" {
                                    byField["\(fInfo.owner)->\(fInfo.name)"] = shorts
                                }
                            }
                        }
                        u += width
                    }
                    if let table = bestTable {
                        byClass[item.descriptor] = table
                    }
                }
            }
            return (byClass, byField)
        }

        func extractClassConstants(
            classIndex: Int,
            currentDescriptor: String = "",
            globalMergeShortTables: [String: [UInt16]] = [:],
            globalMergeShortTablesByField: [String: [UInt16]] = [:]
        ) -> ClassExtraction {
            var out = ClassExtraction()
            let cOff = classDefsOff + classIndex * 32

            // 1. Parse `static_values_off` encoded_array_item for static final String literals
            if let staticValuesOff = u32(cOff + 28), staticValuesOff > 0 {
                let staticStrs = parseEncodedArrayStrings(at: staticValuesOff)
                out.strings.append(contentsOf: staticStrs)
            }

            // 2. Parse `class_data_off` methods and their Dalvik `code_item` instructions
            guard let classDataOff = u32(cOff + 24), classDataOff > 0 else {
                return out
            }

            var p = classDataOff
            var counts: [Int] = []
            for _ in 0..<4 {
                guard let r = uleb128(p), r.value <= 65_536 else { return out }
                counts.append(r.value)
                p = r.next
            }
            // Skip static_fields + instance_fields (2 uleb128 each)
            for _ in 0..<(counts[0] + counts[1]) {
                guard let a = uleb128(p), let b = uleb128(a.next) else { return out }
                p = b.next
            }

            struct MethodCode {
                let name: String
                let protoIdx: Int
                let codeOff: Int
                let insnsSize: Int
            }
            var methods: [MethodCode] = []

            for count in [counts[2], counts[3]] {
                var methodIdx = 0
                for _ in 0..<count {
                    guard let delta = uleb128(p),
                          let access = uleb128(delta.next),
                          let code = uleb128(access.next)
                    else { return out }
                    p = code.next
                    methodIdx += delta.value
                    guard code.value != 0,
                          let info = readMethodInfo(methodIdx),
                          let insnsSize = u32(code.value + 12),
                          insnsSize > 0, insnsSize <= 65_536,
                          code.value + 16 + insnsSize * 2 <= bytes.count
                    else { continue }
                    methods.append(MethodCode(
                        name: info.name,
                        protoIdx: info.protoIdx,
                        codeOff: code.value,
                        insnsSize: insnsSize
                    ))
                }
            }

            // First pass: capture ALL `<clinit>` short[] / byte[] tables (largest primary + per-field map)
            // for Dex2C/FTY XOR & StringFog decoding, plus collect all byte[] / short[] payloads per method.
            var classShortTable: [UInt16]?
            var localShortTablesByField: [String: [UInt16]] = [:]
            var localByteArraysByField: [String: [UInt8]] = [:]
            var allByteArrays: [[UInt8]] = []

            for m in methods {
                let codeStart = m.codeOff + 16
                var initShortRegs: [Int: [UInt16]] = [:]
                var initByteRegs: [Int: [UInt8]] = [:]
                var u = 0
                while u < m.insnsSize {
                    guard let width = insnWidth(codeOff: m.codeOff, unit: u, size: m.insnsSize),
                          let w0 = u16(codeStart + u * 2)
                    else { break }
                    let op = w0 & 0xFF
                    if w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300 {
                        if op == 0x26 {
                            let dstReg = (w0 >> 8) & 0xFF
                            if let shorts = decodeFillArrayShortPayload(codeStart: codeStart, insnsSize: m.insnsSize, unit: u) {
                                initShortRegs[dstReg] = shorts
                                if m.name == "<clinit>" {
                                    if classShortTable == nil || shorts.count > (classShortTable?.count ?? 0) {
                                        classShortTable = shorts
                                    }
                                }
                                extractStringsFromShortArray(shorts, into: &out.strings)
                            } else if let arr = decodeFillArrayBytePayload(codeStart: codeStart, insnsSize: m.insnsSize, unit: u) {
                                initByteRegs[dstReg] = arr
                                allByteArrays.append(arr)
                                extractStringsFromByteArray(arr, into: &out.strings)
                            }
                        } else if m.name == "<clinit>" && op == 0x69, let fIdx = u16(codeStart + u * 2 + 2) {
                            let srcReg = (w0 >> 8) & 0xFF
                            if let fInfo = readFieldInfo(fIdx) {
                                let fieldKey = "\(fInfo.owner)->\(fInfo.name)"
                                if fInfo.type == "[S", let shorts = initShortRegs[srcReg] {
                                    localShortTablesByField[fieldKey] = shorts
                                } else if fInfo.type == "[B", let arr = initByteRegs[srcReg] {
                                    localByteArraysByField[fieldKey] = arr
                                }
                            }
                        }
                    }
                    u += width
                }
            }

            // Pairwise XOR between neighboring byte[] arrays (e.g. encrypted payload + 4..32 byte key)
            if allByteArrays.count >= 2 {
                let smallKeys = allByteArrays.filter { $0.count >= 4 && $0.count <= 32 }
                for payload in allByteArrays where payload.count >= 8 && payload.count <= 2048 {
                    for key in smallKeys where key != payload {
                        var xored = [UInt8](repeating: 0, count: payload.count)
                        for i in 0..<payload.count {
                            xored[i] = payload[i] ^ key[i % key.count]
                        }
                        if let text = validateReadableDecodedAscii(xored) {
                            out.strings.append(text)
                        }
                    }
                }
            }

            // Second pass: walk every method for const-string, referenced helper classes,
            // cross-class Dex2C short[] XOR calls (`([S,I,I,I)` / `(I,I,I)`), StringFog calls,
            // and crypto-context tracking.
            var classHasCryptoCue = false
            for m in methods {
                let codeStart = m.codeOff + 16
                var methodStrings: [String] = []
                var hasCryptoCue = false
                var regs: [Int: Int] = [:]
                var shortArrayRegs: [Int: [UInt16]] = [:]
                var byteArrayRegs: [Int: [UInt8]] = [:]
                var stringRegs: [Int: String] = [:]
                var headerRegs: [Int: Int]?
                var u = 0

                func clearAllRegs(_ r: Int) {
                    regs.removeValue(forKey: r)
                    shortArrayRegs.removeValue(forKey: r)
                    byteArrayRegs.removeValue(forKey: r)
                    stringRegs.removeValue(forKey: r)
                }

                func recordDecodedString(_ decoded: String) {
                    methodStrings.append(decoded)
                    let lower = decoded.lowercased()
                    if JarDexAnalyzer.cryptoCueTokens.contains(where: { lower.contains($0) }) {
                        hasCryptoCue = true
                    }
                }

                while u < m.insnsSize {
                    guard let width = insnWidth(codeOff: m.codeOff, unit: u, size: m.insnsSize),
                          let w0 = u16(codeStart + u * 2)
                    else { break }
                    let ins = codeStart + u * 2
                    let op = w0 & 0xFF

                    if w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300 {
                        switch op {
                        case 0x1A: // const-string vAA, string@BBBB
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let strIdx = u16(ins + 2), let s = readString(strIdx) {
                                stringRegs[dst] = s
                                recordDecodedString(s)
                            }

                        case 0x1B: // const-string/jumbo vAA, string@BBBBBBBB
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let strIdx = u32(ins + 2), let s = readString(strIdx) {
                                stringRegs[dst] = s
                                recordDecodedString(s)
                            }

                        case 0x12: // const/4
                            let dst = (w0 >> 8) & 0xF
                            clearAllRegs(dst)
                            var v = (w0 >> 12) & 0xF
                            if v >= 8 { v -= 16 }
                            regs[dst] = v

                        case 0x13: // const/16
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let raw = u16(ins + 2) {
                                regs[dst] = raw >= 0x8000 ? raw - 0x10000 : raw
                            }

                        case 0x14: // const
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let v = s32(ins + 2) {
                                regs[dst] = v
                            }

                        case 0x15: // const/high16
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let raw = u16(ins + 2) {
                                regs[dst] = Int(Int32(bitPattern: UInt32(raw) << 16))
                            }

                        case 0x01: // move
                            let dst = (w0 >> 8) & 0xF
                            let src = (w0 >> 12) & 0xF
                            clearAllRegs(dst)
                            if let v = regs[src] { regs[dst] = v }

                        case 0x02: // move/from16
                            if let src = u16(ins + 2) {
                                let dst = (w0 >> 8) & 0xFF
                                clearAllRegs(dst)
                                if let v = regs[src] { regs[dst] = v }
                            }

                        case 0x03: // move/16
                            if let dst = u16(ins + 2), let src = u16(ins + 4) {
                                clearAllRegs(dst)
                                if let v = regs[src] { regs[dst] = v }
                            }

                        case 0x07: // move-object
                            let dst = (w0 >> 8) & 0xF
                            let src = (w0 >> 12) & 0xF
                            clearAllRegs(dst)
                            if let v = shortArrayRegs[src] { shortArrayRegs[dst] = v }
                            if let v = byteArrayRegs[src] { byteArrayRegs[dst] = v }
                            if let v = stringRegs[src] { stringRegs[dst] = v }

                        case 0x08: // move-object/from16
                            if let src = u16(ins + 2) {
                                let dst = (w0 >> 8) & 0xFF
                                clearAllRegs(dst)
                                if let v = shortArrayRegs[src] { shortArrayRegs[dst] = v }
                                if let v = byteArrayRegs[src] { byteArrayRegs[dst] = v }
                                if let v = stringRegs[src] { stringRegs[dst] = v }
                            }

                        case 0x09: // move-object/16
                            if let dst = u16(ins + 2), let src = u16(ins + 4) {
                                clearAllRegs(dst)
                                if let v = shortArrayRegs[src] { shortArrayRegs[dst] = v }
                                if let v = byteArrayRegs[src] { byteArrayRegs[dst] = v }
                                if let v = stringRegs[src] { stringRegs[dst] = v }
                            }

                        case 0x0A, 0x0C: // move-result / move-result-object
                            clearAllRegs((w0 >> 8) & 0xFF)

                        case 0x1C, 0x22: // const-class / new-instance
                            if let typeIdx = u16(ins + 2), let desc = readType(typeIdx) {
                                out.referencedDescriptors.insert(desc)
                                if desc.lowercased().contains("crypto") || desc.lowercased().contains("cipher") {
                                    hasCryptoCue = true
                                }
                            }
                            clearAllRegs((w0 >> 8) & 0xFF)

                        case 0x26: // fill-array-data vAA, +BBBBBBBB
                            let dst = (w0 >> 8) & 0xFF
                            if let shorts = decodeFillArrayShortPayload(codeStart: codeStart, insnsSize: m.insnsSize, unit: u) {
                                shortArrayRegs[dst] = shorts
                            } else if let arr = decodeFillArrayBytePayload(codeStart: codeStart, insnsSize: m.insnsSize, unit: u) {
                                byteArrayRegs[dst] = arr
                            }

                        case 0x62: // sget-object vAA, field@BBBB
                            let dst = (w0 >> 8) & 0xFF
                            clearAllRegs(dst)
                            if let fIdx = u16(ins + 2), let fInfo = readFieldInfo(fIdx) {
                                out.referencedDescriptors.insert(fInfo.owner)
                                let fieldKey = "\(fInfo.owner)->\(fInfo.name)"
                                if fInfo.type == "[S" {
                                    if let shorts = localShortTablesByField[fieldKey]
                                        ?? globalMergeShortTablesByField[fieldKey]
                                        ?? globalMergeShortTables[fInfo.owner]
                                        ?? (fInfo.owner == currentDescriptor ? classShortTable : nil)
                                    {
                                        shortArrayRegs[dst] = shorts
                                    }
                                } else if fInfo.type == "[B" {
                                    if let arr = localByteArraysByField[fieldKey] {
                                        byteArrayRegs[dst] = arr
                                    }
                                }
                            }

                        case 0x52...0x61, 0x63...0x6D: // other field ops
                            if let fIdx = u16(ins + 2), let owner = readFieldOwner(fIdx) {
                                out.referencedDescriptors.insert(owner)
                            }
                            if op >= 0x52 && op <= 0x58 {
                                clearAllRegs((w0 >> 8) & 0xF)
                            } else if op >= 0x60 && op <= 0x66 {
                                clearAllRegs((w0 >> 8) & 0xFF)
                            }

                        case 0x2B, 0x2C:
                            if headerRegs == nil { headerRegs = regs }

                        case 0x28, 0x29, 0x2A, 0x0E...0x11, 0x27:
                            if let hr = headerRegs { regs = hr }

                        case 0x6E...0x72, 0x74...0x78: // invoke-*
                            if let mIdx = u16(ins + 2), let mInfo = readMethodInfo(mIdx) {
                                out.referencedDescriptors.insert(mInfo.owner)
                                let lowerOwner = mInfo.owner.lowercased()
                                let lowerName = mInfo.name.lowercased()
                                if lowerOwner.contains("crypto") || lowerOwner.contains("cipher")
                                    || lowerName.contains("aes") || lowerName.contains("decrypt") || lowerName.contains("encrypt")
                                {
                                    hasCryptoCue = true
                                }

                                if (op == 0x71 || op == 0x77), u + 2 < m.insnsSize,
                                   let sig = readProtoSignature(mInfo.protoIdx)
                                {
                                    var argRegs: [Int] = []
                                    if op == 0x71, let w2 = u16(ins + 4) {
                                        let count = (w0 >> 12) & 0xF
                                        let all5 = [
                                            w2 & 0xF,
                                            (w2 >> 4) & 0xF,
                                            (w2 >> 8) & 0xF,
                                            (w2 >> 12) & 0xF,
                                            (w0 >> 8) & 0xF,
                                        ]
                                        if count <= 5 {
                                            argRegs = Array(all5.prefix(count))
                                        }
                                    } else if op == 0x77, let baseReg = u16(ins + 4) {
                                        let count = (w0 >> 8) & 0xFF
                                        if count <= 8 {
                                            argRegs = (0..<count).map { baseReg + $0 }
                                        }
                                    }

                                    // 1. 4-arg Dex2C/FTY/cross-class `short[]` XOR decoder: `Ljava/lang/String;([S,I,I,I)`
                                    if sig == "Ljava/lang/String;([S,I,I,I)", argRegs.count == 4 {
                                        let table = shortArrayRegs[argRegs[0]]
                                            ?? globalMergeShortTables[mInfo.owner]
                                            ?? classShortTable
                                        if let table = table,
                                           let st = regs[argRegs[1]], let ln = regs[argRegs[2]], let rawMk = regs[argRegs[3]],
                                           st >= 0, ln > 0, st + ln <= table.count
                                        {
                                            let mk = UInt16(rawMk & 0xFFFF)
                                            let chars = (st..<(st + ln)).map { table[$0] ^ mk }
                                            let decoded = String(utf16CodeUnits: chars, count: chars.count)
                                            recordDecodedString(decoded)
                                        }
                                    }
                                    // 2. 3-arg cross-class merge helper `short[]` XOR decoder: `Ljava/lang/String;(I,I,I)`
                                    else if sig == "Ljava/lang/String;(I,I,I)", argRegs.count == 3 {
                                        let table = globalMergeShortTables[mInfo.owner]
                                            ?? (mInfo.owner == currentDescriptor ? classShortTable : nil)
                                        if let table = table,
                                           let st = regs[argRegs[0]], let ln = regs[argRegs[1]], let rawMk = regs[argRegs[2]],
                                           st >= 0, ln > 0, st + ln <= table.count
                                        {
                                            let mk = UInt16(rawMk & 0xFFFF)
                                            let chars = (st..<(st + ln)).map { table[$0] ^ mk }
                                            let decoded = String(utf16CodeUnits: chars, count: chars.count)
                                            recordDecodedString(decoded)
                                        }
                                    }
                                    // 3. StringFog static decryptors: `([B,[B)`, `([B,Ljava/lang/String;)`, `(Ljava/lang/String;,Ljava/lang/String;)`
                                    else if sig == "Ljava/lang/String;([B,[B)", argRegs.count == 2 {
                                        if let payload = byteArrayRegs[argRegs[0]],
                                           let key = byteArrayRegs[argRegs[1]],
                                           let decoded = decodeStringFogXor(payload: payload, key: key)
                                        {
                                            recordDecodedString(decoded)
                                        }
                                    } else if sig == "Ljava/lang/String;([B,Ljava/lang/String;)", argRegs.count == 2 {
                                        if let payload = byteArrayRegs[argRegs[0]],
                                           let keyStr = stringRegs[argRegs[1]], !keyStr.isEmpty
                                        {
                                            if let decoded = decodeStringFogXor(payload: payload, key: Array(keyStr.utf8)) {
                                                recordDecodedString(decoded)
                                            } else if let b64Key = Data(base64Encoded: keyStr), !b64Key.isEmpty,
                                                      let decoded = decodeStringFogXor(payload: payload, key: Array(b64Key))
                                            {
                                                recordDecodedString(decoded)
                                            }
                                        }
                                    } else if sig == "Ljava/lang/String;(Ljava/lang/String;,Ljava/lang/String;)", argRegs.count == 2 {
                                        if let payloadStr = stringRegs[argRegs[0]], !payloadStr.isEmpty,
                                           let keyStr = stringRegs[argRegs[1]], !keyStr.isEmpty,
                                           payloadStr.count <= 4096, keyStr.count <= 256
                                        {
                                            var decodedHit: String?
                                            if let b64Payload = Data(base64Encoded: payloadStr), !b64Payload.isEmpty {
                                                let pBytes = Array(b64Payload)
                                                decodedHit = decodeStringFogXor(payload: pBytes, key: Array(keyStr.utf8))
                                                if decodedHit == nil, let b64Key = Data(base64Encoded: keyStr), !b64Key.isEmpty {
                                                    decodedHit = decodeStringFogXor(payload: pBytes, key: Array(b64Key))
                                                }
                                            }
                                            if let hit = decodedHit {
                                                recordDecodedString(hit)
                                            }
                                        }
                                    }
                                }
                            }

                        default:
                            break
                        }
                    }
                    u += width
                }

                out.strings.append(contentsOf: methodStrings)
                if hasCryptoCue {
                    classHasCryptoCue = true
                    out.cryptoContextStrings.append(contentsOf: methodStrings)
                }
            }

            if classHasCryptoCue {
                out.cryptoContextStrings.append(contentsOf: out.strings)
            }

            return out
        }

        private func decodeStringFogXor(payload: [UInt8], key: [UInt8]) -> String? {
            guard !payload.isEmpty, payload.count <= 4096, !key.isEmpty else { return nil }
            var out = [UInt8](repeating: 0, count: payload.count)
            for i in 0..<payload.count {
                out[i] = payload[i] ^ key[i % key.count]
            }
            guard let text = String(bytes: out, encoding: .utf8), !text.isEmpty else { return nil }
            for scalar in text.unicodeScalars {
                let v = scalar.value
                if v == 0xFFFD || v == 0x7F || (v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D) {
                    return nil
                }
            }
            return text
        }

        private func parseEncodedArrayStrings(at offset: Int) -> [String] {
            guard let hdr = uleb128(offset), hdr.value > 0, hdr.value <= 4096 else { return [] }
            var p = hdr.next
            var out: [String] = []
            for _ in 0..<hdr.value {
                guard p < bytes.count else { break }
                let headerByte = bytes[p]; p += 1
                let valueType = headerByte & 0x1F
                let valueArg = Int(headerByte >> 5)
                switch valueType {
                case 0x00, 0x02, 0x03, 0x04, 0x06, 0x10, 0x11, 0x15, 0x16, 0x18, 0x19, 0x1A, 0x1B:
                    p += valueArg + 1
                case 0x17: // VALUE_STRING
                    let byteCount = valueArg + 1
                    guard p + byteCount <= bytes.count else { return out }
                    var idx = 0
                    for k in 0..<byteCount {
                        idx |= Int(bytes[p + k]) << (k * 8)
                    }
                    p += byteCount
                    if let s = readString(idx), !s.isEmpty {
                        out.append(s)
                    }
                case 0x1E, 0x1F: // NULL / BOOLEAN (0 bytes)
                    break
                default:
                    // Complex nested array/annotation -> bail safely
                    return out
                }
            }
            return out
        }

        private func insnWidth(codeOff: Int, unit: Int, size: Int) -> Int? {
            guard unit >= 0, unit < size else { return nil }
            let ins = codeOff + 16 + unit * 2
            guard let w0 = u16(ins) else { return nil }
            let width: Int
            if w0 == 0x0100 {
                guard unit + 4 <= size, let cnt = u16(ins + 2) else { return nil }
                width = 4 + cnt * 2
            } else if w0 == 0x0200 {
                guard unit + 2 <= size, let cnt = u16(ins + 2) else { return nil }
                width = 2 + cnt * 4
            } else if w0 == 0x0300 {
                guard unit + 4 <= size,
                      let elemWidth = u16(ins + 2),
                      let elemCount = u32(ins + 4),
                      elemWidth <= 16, elemCount <= 65_536
                else { return nil }
                width = 4 + ((elemWidth * elemCount + 1) / 2)
            } else {
                let op = w0 & 0xFF
                if op == 0x18 {
                    width = 5
                } else if op == 0x03 || op == 0x06 || op == 0x09 || op == 0x14 || op == 0x17 || op == 0x1B
                    || (op >= 0x24 && op <= 0x26)
                    || (op >= 0x2A && op <= 0x2C)
                    || (op >= 0x6E && op <= 0x72)
                    || (op >= 0x74 && op <= 0x78)
                    || op == 0xFA || op == 0xFB || op == 0xFC || op == 0xFD
                {
                    width = 3
                } else if op == 0x02 || op == 0x05 || op == 0x08 || op == 0x13 || op == 0x15 || op == 0x16
                    || op == 0x19 || op == 0x1A || op == 0x1C || op == 0x1F || op == 0x20 || op == 0x22
                    || op == 0x23 || op == 0x29
                    || (op >= 0x2D && op <= 0x3D)
                    || (op >= 0x44 && op <= 0x6D)
                    || (op >= 0x90 && op <= 0xAF)
                    || (op >= 0xD0 && op <= 0xE2)
                    || op == 0xFE || op == 0xFF
                {
                    width = 2
                } else {
                    width = 1
                }
            }
            guard width >= 1, unit + width <= size else { return nil }
            return width
        }

        private func extractStringsFromByteArray(_ raw: [UInt8], into out: inout [String]) {
            guard raw.count >= 4 else { return }
            if let direct = validateReadableDecodedAscii(raw) {
                out.append(direct)
                return
            }
            // Scan 1-byte XOR keys (0x01...0xFF) for readable URL/API/UA/JSON payloads
            guard raw.count <= 2048 else { return }
            for key in UInt8(1)...UInt8(255) {
                var decoded = [UInt8](repeating: 0, count: raw.count)
                var printable = true
                for i in 0..<raw.count {
                    let b = raw[i] ^ key
                    if b < 0x20 || b > 0x7E {
                        if b != 0x09 && b != 0x0A && b != 0x0D {
                            printable = false
                            break
                        }
                    }
                    decoded[i] = b
                }
                if printable, let text = validateReadableDecodedAscii(decoded) {
                    out.append(text)
                    break
                }
            }
        }

        private func extractStringsFromShortArray(_ raw: [UInt16], into out: inout [String]) {
            guard raw.count >= 4 else { return }
            // Direct UTF-16LE readable check
            if raw.count <= 512, raw.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) {
                let s = String(utf16CodeUnits: raw, count: raw.count)
                if isInterestingPayloadString(s) {
                    out.append(s)
                }
                return
            }
            // Fast 16-bit XOR mask probe for small standalone obfuscated short[] arrays
            guard raw.count <= 256 else { return }
            let probePrefixes: [[UInt16]] = [
                [0x68, 0x74, 0x74, 0x70], // "http"
                [0x4D, 0x6F, 0x7A, 0x69], // "Mozi"
                [0x2F, 0x61, 0x70, 0x69], // "/api"
            ]
            for prefix in probePrefixes {
                let mask = raw[0] ^ prefix[0]
                if mask == 0 { continue }
                if (raw[1] ^ mask) == prefix[1]
                    && (raw[2] ^ mask) == prefix[2]
                    && (raw[3] ^ mask) == prefix[3]
                {
                    let chars = raw.map { $0 ^ mask }
                    if chars.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) {
                        let s = String(utf16CodeUnits: chars, count: chars.count)
                        if isInterestingPayloadString(s) {
                            out.append(s)
                            return
                        }
                    }
                }
            }
        }

        private func validateReadableDecodedAscii(_ bytes: [UInt8]) -> String? {
            guard !bytes.isEmpty else { return nil }
            var nonZero = bytes
            while nonZero.last == 0 { nonZero.removeLast() }
            guard nonZero.count >= 4 else { return nil }
            guard let text = String(bytes: nonZero, encoding: .utf8) else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isInterestingPayloadString(trimmed) else { return nil }
            return trimmed
        }

        private func isInterestingPayloadString(_ text: String) -> Bool {
            guard text.count >= 4 else { return false }
            let lower = text.lowercased()
            return lower.contains("http://")
                || lower.contains("https://")
                || lower.contains("/api.php")
                || lower.contains("/xgapp.php")
                || lower.contains("initv119")
                || lower.contains("qijiappapi")
                || lower.contains("user-agent")
                || lower.contains("mozilla/")
                || lower.contains("okhttp/")
                || (text.hasPrefix("{") && text.hasSuffix("}"))
        }
    }
}
