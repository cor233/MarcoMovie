// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Locates SHA-256-verified DRPY2 and Guard extractor/adapter scripts bundled
/// into `MarcoIOSCore` (`Resources/catpaw/`).
public enum CatPawAssetLoader {
    private static let allowedFileRegex = try! NSRegularExpression(
        pattern: #"^[a-zA-Z0-9][a-zA-Z0-9_.-]*\.(js|cjs)$"#
    )

    public static func candidateDirectories() -> [URL] {
        var dirs: [URL] = []
        var seen = Set<String>()
        func appendIfNew(_ url: URL) {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted {
                dirs.append(url)
            }
        }
        #if SWIFT_PACKAGE
        if let resURL = Bundle.module.resourceURL {
            appendIfNew(resURL.appendingPathComponent("catpaw", isDirectory: true))
            appendIfNew(resURL.appendingPathComponent("js-host", isDirectory: true))
        }
        #endif
        if let mainRes = Bundle.main.resourceURL {
            appendIfNew(mainRes.appendingPathComponent("catpaw", isDirectory: true))
            appendIfNew(mainRes.appendingPathComponent("js-host", isDirectory: true))
        }
        if let frameworkRes = Bundle(for: DrpySourceHost.self).resourceURL {
            appendIfNew(frameworkRes.appendingPathComponent("catpaw", isDirectory: true))
            appendIfNew(frameworkRes.appendingPathComponent("js-host", isDirectory: true))
        }
        return dirs
    }

    /// Returns the first existing bundled `catpaw/` resource directory (`Bundle.module` in SwiftPM or `Bundle.main` in app builds).
    public static func bundledCatpawDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        #if SWIFT_PACKAGE
        if let resURL = Bundle.module.resourceURL {
            candidates.append(resURL.appendingPathComponent("catpaw", isDirectory: true))
        }
        #endif
        if let mainRes = Bundle.main.resourceURL {
            candidates.append(mainRes.appendingPathComponent("catpaw", isDirectory: true))
        }
        if let frameworkRes = Bundle(for: DrpySourceHost.self).resourceURL {
            candidates.append(frameworkRes.appendingPathComponent("catpaw", isDirectory: true))
        }
        for dir in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue {
                return dir
            }
        }
        return nil
    }

    public static func loadAsset(named rawName: String) -> String? {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("./") {
            name = String(name.dropFirst(2))
        }
        let range = NSRange(name.startIndex..., in: name)
        guard allowedFileRegex.firstMatch(in: name, range: range) != nil else {
            return nil
        }
        for dir in candidateDirectories() {
            let fileURL = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: fileURL.path),
               let content = try? String(contentsOf: fileURL, encoding: .utf8)
            {
                return content
            }
        }
        return nil
    }
}

/// Bounded async concurrency limiter for heavy Guard plugin extraction and QuickJS
/// DRPY host bootstrap so concurrent health probes never starve CPU/RAM.
public actor GuardInitLimiter {
    public static let shared = GuardInitLimiter(maxConcurrency: 3)

    private let maxConcurrency: Int
    private var activeCount: Int = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    public init(maxConcurrency: Int = 3) {
        self.maxConcurrency = max(1, maxConcurrency)
    }

    public func acquire() async throws {
        try Task.checkCancellation()
        if activeCount < maxConcurrency {
            activeCount += 1
            return
        }
        let waiterId = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if activeCount < maxConcurrency {
                    activeCount += 1
                    continuation.resume()
                    return
                }
                waiters.append((id: waiterId, continuation: continuation))
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterId)
            }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: idx)
            entry.continuation.resume(throwing: CancellationError())
        }
    }

    public func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
        } else if activeCount > 0 {
            activeCount -= 1
        }
    }

    /// Runs `operation` with a bounded permit outside the limiter actor's executor so up to
    /// `maxConcurrency` heavy QuickJS extractions/bootstraps execute in parallel without starving the system.
    public nonisolated func withPermit<T>(
        _ operation: () async throws -> T
    ) async throws -> T {
        try await acquire()
        do {
            let result = try await operation()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }
}

/// Runs the verbatim `shared/catpaw/drpy-*-extractor.cjs` & `drpy-*-adapter.cjs`
/// pipeline inside a short-lived `QuickJSBridge` (`CQuickJS`) on iOS & macOS.
public enum GuardPluginExtractor {
    public static let maxArtifactBytes = 48 * 1024 * 1024
    private static let extractCacheVersion = "v2"

    public struct ExtractedRule: Codable, Equatable, Sendable {
        public let rule: String
        public let origin: String

        public init(rule: String, origin: String) {
            self.rule = rule
            self.origin = origin
        }
    }

    private final class ExtractCacheStore: @unchecked Sendable {
        private let lock = NSLock()
        private var memory: [String: ExtractedRule] = [:]
        private var order: [String] = []
        private let maxMemoryEntries = 64
        private let maxDiskFiles = 128

        private func diskCacheDirectory() -> URL? {
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                return nil
            }
            let dir = caches.appendingPathComponent("MarcoGuardExtracts", isDirectory: true)
            if !FileManager.default.fileExists(atPath: dir.path) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            return dir
        }

        func get(forKey key: String) -> ExtractedRule? {
            lock.lock()
            if let hit = memory[key] {
                if let idx = order.firstIndex(of: key) {
                    order.remove(at: idx)
                    order.append(key)
                }
                lock.unlock()
                return hit
            }
            lock.unlock()

            guard let dir = diskCacheDirectory() else { return nil }
            let fileURL = dir.appendingPathComponent("\(key).json")
            guard let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode(ExtractedRule.self, from: data),
                  !decoded.rule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  decoded.origin.lowercased().hasPrefix("http://") || decoded.origin.lowercased().hasPrefix("https://")
            else {
                return nil
            }
            setMemoryOnly(decoded, forKey: key)
            return decoded
        }

        func set(_ value: ExtractedRule, forKey key: String) {
            setMemoryOnly(value, forKey: key)
            guard let dir = diskCacheDirectory() else { return }
            let fileURL = dir.appendingPathComponent("\(key).json")
            if let encoded = try? JSONEncoder().encode(value) {
                try? encoded.write(to: fileURL, options: .atomic)
                pruneDiskIfNeeded(in: dir)
            }
        }

        private func setMemoryOnly(_ value: ExtractedRule, forKey key: String) {
            lock.lock()
            defer { lock.unlock() }
            if let idx = order.firstIndex(of: key) {
                order.remove(at: idx)
            } else {
                while order.count >= maxMemoryEntries {
                    let oldest = order.removeFirst()
                    memory.removeValue(forKey: oldest)
                }
            }
            memory[key] = value
            order.append(key)
        }

        private func pruneDiskIfNeeded(in dir: URL) {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ), files.count > maxDiskFiles else {
                return
            }
            let sorted = files.sorted { lhs, rhs in
                let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lDate < rDate
            }
            let overflow = sorted.count - maxDiskFiles
            for url in sorted.prefix(overflow) {
                try? fm.removeItem(at: url)
            }
        }

        func clear() {
            lock.lock()
            memory.removeAll()
            order.removeAll()
            lock.unlock()
            if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                let dir = caches.appendingPathComponent("MarcoGuardExtracts", isDirectory: true)
                try? FileManager.default.removeItem(at: dir)
            }
        }
    }

    private static let extractCache = ExtractCacheStore()

    public static func clearExtractCacheForTesting() {
        extractCache.clear()
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func makeExtractCacheKey(artifactBytes: Data, adapter: String, extValue: String?) -> String {
        let jarSha = sha256Hex(artifactBytes)
        let extSha = sha256Hex(Data((extValue ?? "").utf8))
        return sha256Hex(Data("\(extractCacheVersion)|\(jarSha)|\(adapter)|\(extSha)".utf8))
    }

    /// Parses a TVBox `jar` / `spider` reference such as `https://fixture.invalid/spider.jar;md5;abcdef...`.
    public static func parsePluginReference(_ raw: String) -> (url: String, expectedMd5: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.components(separatedBy: ";")
        guard let first = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              first.lowercased().hasPrefix("http://") || first.lowercased().hasPrefix("https://")
        else {
            return nil
        }
        var expectedMd5: String?
        if parts.count >= 3 && parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "md5" {
            let candidate = parts[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if candidate.count == 32 && candidate.allSatisfy({ $0.isHexDigit }) {
                expectedMd5 = candidate
            }
        }
        return (CmsParser.normalizeUrl(first), expectedMd5)
    }

    public static func verifyOptionalMd5(data: Data, expectedMd5: String?) throws {
        guard let expected = expectedMd5, !expected.isEmpty else { return }
        let actual = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else {
            throw MarcoError.scriptExecutionFailed("插件文件 MD5 校验失败")
        }
    }

    /// Resiliently downloads a `;md5;`-annotated plugin artifact using `JarDexAnalyzer.fetchJarBytes`:
    /// performs one cache-busted refresh on MD5 mismatch, then warns and proceeds with the latest bytes.
    public static func fetchAndVerifyArtifact(
        reference: String,
        headers: [String: String] = [:],
        fetcher: @escaping CspBytesFetcher
    ) async throws -> (data: Data, md5Matched: Bool, warning: String?) {
        try await JarDexAnalyzer.fetchJarBytes(reference: reference, headers: headers, fetcher: fetcher)
    }

    /// Minimal defensive in-memory fallback when bundled `catpaw/*.cjs` assets were NOT pre-patched
    /// by `ios/prepare_ios.py` (`MARCO_IOS_CATPAW_PATCHED_V2`). When the patch marker is present,
    /// returns `source` untouched.
    private static func patchGuardExtractorSource(named rawName: String, source: String) -> String {
        if source.contains("MARCO_IOS_CATPAW_PATCHED_V2") {
            return source
        }
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("./") { name = String(name.dropFirst(2)) }
        var patched = source

        if name == "drpy-guard-extractor.cjs" {
            patched = patched.replacingOccurrences(
                of: "const MAX = 16 * 1024 * 1024;",
                with: "const MAX = 48 * 1024 * 1024;"
            )
            patched = patched.replacingOccurrences(
                of: "if (count !== bytes.readUInt16LE(end + 8) || !count || count > 2048 || central + centralSize !== end) fail();",
                with: "if (count !== bytes.readUInt16LE(end + 8) || !count || count > 65535 || central + centralSize > end) fail();"
            )
            patched = patched.replacingOccurrences(
                of: "if ((budget.entries += count) > 2048) fail();",
                with: "if ((budget.entries += count) > 65535) fail();"
            )
            patched = patched.replacingOccurrences(
                of: "if ((budget.bytes += size) > 64 * 1024 * 1024) fail();",
                with: "if ((budget.bytes += size) > 128 * 1024 * 1024) fail();"
            )
            patched = patched.replacingOccurrences(
                of: "if (p !== end || !chosen) fail();",
                with: "if (p !== central + centralSize || !chosen) fail();"
            )
        } else if name == "drpy-fty-extractor.cjs" {
            patched = patched.replacingOccurrences(
                of: "const key = elfBytes(native, 0x19198, 13).map(v => v ^ mask);",
                with: "const key = (native && native.length >= 0x191a5) ? elfBytes(native, 0x19198, 13).map(v => v ^ mask) : Buffer.alloc(13);"
            )
        } else if name == "drpy-t4-extractor.cjs" || name == "drpy-apptt-extractor.cjs" {
            patched = patched.replacingOccurrences(
                of: "const key = elfBytes(native, 0x19198, 13).map(value => value ^ mask);",
                with: "const key = (native && native.length >= 0x191a5) ? elfBytes(native, 0x19198, 13).map(value => value ^ mask) : Buffer.alloc(13);"
            )
        }
        return patched
    }

    public static func extractAsync(
        artifactBytes: Data,
        adapter: String,
        extension extValue: String? = nil
    ) async throws -> ExtractedRule {
        guard !artifactBytes.isEmpty, artifactBytes.count <= maxArtifactBytes else {
            throw MarcoError.scriptExecutionFailed("插件包文件大小无效")
        }
        let cacheKey = makeExtractCacheKey(artifactBytes: artifactBytes, adapter: adapter, extValue: extValue)
        if let cached = extractCache.get(forKey: cacheKey) {
            return cached
        }
        return try await GuardInitLimiter.shared.withPermit {
            try extract(artifactBytes: artifactBytes, adapter: adapter, extension: extValue)
        }
    }

    public static func extract(
        artifactBytes: Data,
        adapter: String,
        extension extValue: String? = nil
    ) throws -> ExtractedRule {
        guard !artifactBytes.isEmpty, artifactBytes.count <= maxArtifactBytes else {
            throw MarcoError.scriptExecutionFailed("插件包文件大小无效")
        }
        let cacheKey = makeExtractCacheKey(artifactBytes: artifactBytes, adapter: adapter, extValue: extValue)
        if let cached = extractCache.get(forKey: cacheKey) {
            return cached
        }

        let bridge = try QuickJSBridge(
            memoryLimitBytes: 160 * 1024 * 1024,
            maxStackBytes: 2 * 1024 * 1024
        )
        defer { bridge.close() }

        bridge.configureBootstrapContext(
            artifactBytes: artifactBytes,
            assetReader: { name in
                guard let raw = CatPawAssetLoader.loadAsset(named: name) else { return nil }
                return patchGuardExtractorSource(named: name, source: raw)
            }
        )

        let runner = #"""
        (function() {
            function toArrayBuffer(v) {
                if (v instanceof ArrayBuffer) return v;
                if (ArrayBuffer.isView(v)) {
                    if (v.byteOffset === 0 && v.byteLength === v.buffer.byteLength) return v.buffer;
                    return v.buffer.slice(v.byteOffset, v.byteOffset + v.byteLength);
                }
                return Buffer.from(String(v)).buffer;
            }
            var nodeCrypto = {
                createHash: function(algo) {
                    var chunks = [];
                    return {
                        update: function(data, encoding) {
                            if (typeof data === "string") chunks.push(Buffer.from(data, encoding || "utf8"));
                            else if (data instanceof Buffer) chunks.push(data);
                            else if (ArrayBuffer.isView(data)) chunks.push(Buffer.from(data));
                            else if (data instanceof ArrayBuffer) chunks.push(Buffer.from(data));
                            else chunks.push(Buffer.from(String(data)));
                            return this;
                        },
                        digest: function(encoding) {
                            var all = chunks.length === 1 ? chunks[0] : Buffer.concat(chunks);
                            var out = Buffer.from(__hostHash(String(algo), toArrayBuffer(all)));
                            return encoding ? out.toString(encoding) : out;
                        }
                    };
                }
            };
            var nodeZlib = {
                inflateRawSync: function(buf, opts) {
                    var requested = (opts && typeof opts.maxOutputLength === "number") ? opts.maxOutputLength : (48 * 1024 * 1024);
                    var maxOut = Math.min(Math.max(1, requested), 48 * 1024 * 1024);
                    var b = Buffer.isBuffer(buf) ? buf : Buffer.from(buf);
                    return Buffer.from(__hostZlib("inflateRaw", toArrayBuffer(b), maxOut));
                }
            };
            var moduleCache = Object.create(null);
            function customRequire(spec) {
                if (spec === "node:crypto" || spec === "crypto") return nodeCrypto;
                if (spec === "node:zlib" || spec === "zlib") return nodeZlib;
                if (spec === "buffer" || spec === "node:buffer") return { Buffer: Buffer, kMaxLength: 0x7fffffff };
                var name = String(spec);
                if (name.startsWith("./")) name = name.slice(2);
                if (Object.prototype.hasOwnProperty.call(moduleCache, name)) return moduleCache[name].exports;
                var source = __hostReadAsset(name);
                var mod = { exports: {} };
                moduleCache[name] = mod;
                var fn = new Function("require", "module", "exports", source);
                fn(customRequire, mod, mod.exports);
                return mod.exports;
            }
            globalThis.__runGuardBootstrap = function(adapter, extArg) {
                try {
                    var data = Buffer.from(__hostReadArtifact());
                    var guardMod = customRequire("./drpy-guard-extractor.cjs");
                    var ftyMod = customRequire("./drpy-fty-extractor.cjs");
                    var wexMod = customRequire("./drpy-wex-extractor.cjs");
                    var VOD_FTY = new Set(["jpys-v1", "jpj-v1", "nmyswv-v1", "hmys-v1", "app99-v1", "appsx-v1", "newcz-v1", "libvio-v1", "ygp-v1", "jumitv-v1"]);
                    var LIVE_FTY = new Set(["kanqiu-v1", "doubao-v1", "livegz-v1", "alllive-v1", "tingshu275-v1", "yueting-v1"]);
                    var VOD_WEX = new Set(wexMod.VOD_WEX_ADAPTERS);
                    var isFty = ftyMod.FTY_ADAPTERS.includes(adapter);
                    var isWex = wexMod.WEX_ADAPTERS.includes(adapter);
                    if (!isFty && !isWex && !["dm84-v1", "auete-v1", "bttwoo-v1", "appgz-v1", "t4-v1", "apptt-v1", "fy-v1"].includes(adapter)) {
                        throw new Error("guard_artifact_invalid: unknown adapter " + String(adapter));
                    }
                    var extVal = (extArg === null || extArg === undefined) ? undefined : String(extArg);
                    var config = isFty ? ftyMod.extractFty(data, adapter, extVal)
                        : isWex ? wexMod.extractWex(data, adapter, extVal)
                        : adapter === "t4-v1" ? customRequire("./drpy-t4-extractor.cjs").extractT4(data, extVal)
                        : adapter === "apptt-v1" ? customRequire("./drpy-apptt-extractor.cjs").extractAppTT(data, extVal)
                        : adapter === "fy-v1" ? customRequire("./drpy-fy-extractor.cjs").extractFy(data)
                        : guardMod.extractKnownPlugin(data, adapter);
                    var factory = isFty
                        ? (VOD_FTY.has(adapter) ? "./drpy-fty-vod-adapter.cjs" : LIVE_FTY.has(adapter) ? "./drpy-fty-live-adapter.cjs" : "./drpy-fty-pan-adapter.cjs")
                        : isWex
                            ? (VOD_WEX.has(adapter) ? "./drpy-wex-vod-adapter.cjs" : "./drpy-wex-pan-adapter.cjs")
                            : {
                                "dm84-v1": "./drpy-dm84-adapter.cjs",
                                "auete-v1": "./drpy-auete-adapter.cjs",
                                "bttwoo-v1": "./drpy-bttwoo-adapter.cjs",
                                "appgz-v1": "./drpy-appgz-adapter.cjs",
                                "t4-v1": "./drpy-t4-adapter.cjs",
                                "apptt-v1": "./drpy-apptt-adapter.cjs",
                                "fy-v1": "./drpy-fy-adapter.cjs"
                            }[adapter];
                    var rule = customRequire(factory)(config);
                    return JSON.stringify({ version: 1, rule: rule, origin: config.origin });
                } catch (err) {
                    var msg = err && err.message ? String(err.message) : String(err || "");
                    var code = "guard_artifact_invalid";
                    var detail = "";
                    if (msg === "guard_artifact_unsupported" || msg.indexOf("guard_artifact_unsupported:") === 0) {
                        code = "guard_artifact_unsupported";
                        detail = msg.indexOf(":") > 0 ? msg.slice(msg.indexOf(":") + 1).trim() : "";
                    } else if (msg === "guard_artifact_integrity" || msg.indexOf("guard_artifact_integrity:") === 0) {
                        code = "guard_artifact_integrity";
                        detail = msg.indexOf(":") > 0 ? msg.slice(msg.indexOf(":") + 1).trim() : "";
                    } else if (msg === "guard_artifact_invalid" || msg.indexOf("guard_artifact_invalid:") === 0) {
                        code = "guard_artifact_invalid";
                        detail = msg.indexOf(":") > 0 ? msg.slice(msg.indexOf(":") + 1).trim() : "";
                    } else {
                        detail = msg.trim();
                    }
                    if (!detail && err && err.detail) detail = String(err.detail).trim();
                    if (detail.length > 240) detail = detail.slice(0, 240);
                    return JSON.stringify({ error: code, detail: detail });
                }
            };
        })();
        """#
        _ = try bridge.evaluate(runner, filename: "ios-guard-bootstrap.js", timeoutSeconds: 4.0)

        let extArg: Any = extValue ?? NSNull()
        let raw = try bridge.callGlobalFunction(
            "__runGuardBootstrap",
            arguments: [adapter, extArg],
            timeoutSeconds: 6.0
        )
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else {
            throw MarcoError.scriptExecutionFailed("插件解析结果格式无效")
        }
        if let errCode = obj["error"] as? String {
            let detail = (obj["detail"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let suffix = detail.isEmpty ? errCode : "\(errCode): \(detail)"
            switch errCode {
            case "guard_artifact_unsupported":
                throw MarcoError.scriptExecutionFailed("当前插件版本尚未完成本机移植（\(suffix)）")
            case "guard_artifact_integrity":
                throw MarcoError.scriptExecutionFailed("插件文件校验失败（\(suffix)）")
            default:
                throw MarcoError.scriptExecutionFailed("插件包格式无效（\(suffix)）")
            }
        }
        guard let rule = obj["rule"] as? String,
              let origin = obj["origin"] as? String,
              !rule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              origin.lowercased().hasPrefix("http://") || origin.lowercased().hasPrefix("https://")
        else {
            throw MarcoError.scriptExecutionFailed("插件解析结果缺少规则或源站地址")
        }
        let extracted = ExtractedRule(rule: rule, origin: origin)
        extractCache.set(extracted, forKey: cacheKey)
        return extracted
    }
}

/// Native QuickJS-NG host for DRPY2 rules (`var rule = {...}`) and Guard-ported
/// TVBox plugins on iOS (`iOS 14+` & `macOS 13+`).
public final class DrpySourceHost: @unchecked Sendable {
    public let site: CmsSite
    public let ruleSource: String
    public let origin: String
    private let bridge: QuickJSBridge
    private let stateLock = NSLock()
    private var initialized = false
    private var closed = false
    private var lastHomeProbedFirstCategory = false

    public var isClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    internal var didProbeFirstCategoryInLastHome: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastHomeProbedFirstCategory
    }

    public init(
        site: CmsSite,
        ruleSource: String,
        origin: String,
        localModules: [String: String] = [:],
        httpTransport: JsHttpTransport? = nil
    ) throws {
        self.site = site
        self.ruleSource = ruleSource
        self.origin = origin

        let stateUrl: URL? = {
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                return nil
            }
            let keyHash = SHA256.hash(data: Data("\(site.key)|\(origin)".utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            return caches
                .appendingPathComponent("MarcoMovieIOS/drpy-state/\(keyHash)", isDirectory: true)
                .appendingPathComponent("local.json")
        }()

        self.bridge = try QuickJSBridge(
            memoryLimitBytes: 128 * 1024 * 1024,
            maxStackBytes: 2 * 1024 * 1024,
            httpTransport: httpTransport,
            storageFileUrl: stateUrl,
            isPrivate: site.isEffectivelyPrivate
        )
        var mergedHeaders = site.headers
        let siteUa = site.ua.trimmingCharacters(in: .whitespacesAndNewlines)
        if !siteUa.isEmpty, !mergedHeaders.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            mergedHeaders["User-Agent"] = siteUa
        }
        self.bridge.configureSourceContext(
            origin: origin,
            headers: mergedHeaders,
            localModules: localModules,
            userAgent: site.ua
        )
        try loadDrpyRuntime()
    }

    deinit {
        close()
    }

    public func signalImmediateAbort() {
        bridge.signalImmediateAbort()
    }

    /// Cancels only in-flight DRPY operations and rotates underlying `URLSession` pools on VPN switch
    /// without destroying or poisoning the live QuickJS VM.
    public func cancelInFlightOperationsAndRotateSessions() {
        bridge.cancelInFlightOperationsAndRotateSessions()
    }

    public var isClosedForTesting: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    public func close() {
        stateLock.lock()
        let alreadyClosed = closed
        closed = true
        stateLock.unlock()
        bridge.signalImmediateAbort()
        guard !alreadyClosed else { return }
        let bridgeRef = self.bridge
        if Thread.isMainThread {
            DispatchQueue.global(qos: .utility).async {
                bridgeRef.close()
            }
        } else {
            bridgeRef.close()
        }
    }

    public static func looksLikeDrpyRule(_ source: String) -> Bool {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return false
        }
        return JsSourceSyntax.inspect(source).hasDrpyRule
    }

    private func loadDrpyRuntime() throws {
        guard let deps = CatPawAssetLoader.loadAsset(named: "drpy-dependencies.js") else {
            throw MarcoError.scriptExecutionFailed("缺少 DRPY 运行依赖（drpy-dependencies.js）")
        }
        guard let core = CatPawAssetLoader.loadAsset(named: "drpy-core.js") else {
            throw MarcoError.scriptExecutionFailed("缺少 DRPY 运行核心（drpy-core.js）")
        }

        let drpyLocalShim = #"""
        (function() {
            globalThis.local = {
                get: function(ns, key) {
                    var raw = __hostStorage("get", String(ns || ""), String(key || ""), "");
                    if (!raw) return null;
                    try { return JSON.parse(raw); } catch (_) { return raw; }
                },
                set: function(ns, key, val) {
                    __hostStorage("set", String(ns || ""), String(key || ""), JSON.stringify(val));
                    return null;
                },
                delete: function(ns, key) {
                    __hostStorage("delete", String(ns || ""), String(key || ""), "");
                    return null;
                }
            };
        })();
        """#
        _ = try bridge.evaluate(drpyLocalShim, filename: "drpy-local-shim.js", timeoutSeconds: 4.0)
        _ = try bridge.evaluate(deps, filename: "drpy-dependencies.js", timeoutSeconds: 10.0)

        let selectorsJs = #"""
        function selectHtml(html, parts) {
            var $ = DRPYDeps.cheerio.load(String(html));
            var selected = $.root();
            for (var i = 0; i < parts.length; i++) {
                var step = parts[i];
                if (!step) continue;
                var cuts = step.split("--");
                var selector = cuts.shift().trim();
                if (selector && selector !== "*") selected = selected.find(selector);
                if (cuts.length) {
                    selected = selected.clone();
                    for (var j = 0; j < cuts.length; j++) selected.find(cuts[j]).remove();
                }
            }
            return { $: $, selected: selected };
        }
        globalThis.pdfa = function(html, expression) {
            var res = selectHtml(html, String(expression).split("&&"));
            return res.selected.toArray().map(function(node) { return res.$.html(node); });
        };
        globalThis.pdfl = globalThis.pdfa;
        globalThis.pdfh = function(html, expression) {
            var parts = String(expression).split("&&");
            var field = parts.pop();
            var res = selectHtml(html, parts);
            var first = res.selected.first();
            if (field === "Text") return first.text().trim();
            if (field === "Html") return first.html() || "";
            return first.attr(field) || "";
        };
        globalThis.pd = function(html, expression, base) {
            var value = pdfh(html, expression);
            return value ? joinUrl(base, value) : "";
        };
        """#
        _ = try bridge.evaluate(selectorsJs, filename: "drpy-selectors.js", timeoutSeconds: 4.0)
        _ = try bridge.evaluate(core, filename: "drpy-core.js", timeoutSeconds: 10.0)

        let harness = #"""
        globalThis.__marcoInitDrpy = function(ruleCode, originStr) {
            globalThis.__drpyOrigin = String(originStr || "");
            globalThis.__drpyUnsupported = null;
            var fn = new Function(
                String(ruleCode || "") + "\n;if(typeof rule!==\"object\"||rule===null)throw new Error(\"drpy_rule_missing\");return rule;"
            );
            __drpy.init(fn());
            if (globalThis.__drpyUnsupported) throw new Error(globalThis.__drpyUnsupported);
            return "ok";
        };
        globalThis.__marcoCallDrpy = function(methodName, argsArray) {
            globalThis.__drpyUnsupported = null;
            var fn = __drpy[methodName];
            if (typeof fn !== "function") throw new Error("drpy_method_arguments");
            var out = fn.apply(__drpy, Array.isArray(argsArray) ? argsArray : []);
            if (globalThis.__drpyUnsupported) throw new Error(globalThis.__drpyUnsupported);
            if (out && typeof out.then === "function") throw new Error("drpy_async_result");
            return typeof out === "string" ? out : JSON.stringify(out || {});
        };
        """#
        _ = try bridge.evaluate(harness, filename: "drpy-ios-harness.js", timeoutSeconds: 4.0)
    }

    public func initialize() async throws {
        stateLock.lock()
        let isReady = initialized
        let wasClosed = closed
        stateLock.unlock()
        if wasClosed {
            throw MarcoError.scriptExecutionFailed("DRPY 片源宿主已关闭")
        }
        guard !isReady else { return }
        do {
            _ = try await bridge.callGlobalFunctionAsync(
                "__marcoInitDrpy",
                arguments: [ruleSource, origin],
                timeoutSeconds: 10.0
            )
            stateLock.lock()
            initialized = true
            stateLock.unlock()
        } catch {
            throw translateDrpyError(error)
        }
    }

    private func invoke(
        _ method: String,
        arguments: [Any],
        timeoutSeconds: TimeInterval = 12.0
    ) async throws -> String {
        try await initialize()
        do {
            return try await bridge.callGlobalFunctionAsync(
                "__marcoCallDrpy",
                arguments: [method, arguments],
                timeoutSeconds: timeoutSeconds
            )
        } catch {
            throw translateDrpyError(error)
        }
    }

    public func homeContent(filter: Bool = true) async throws -> SiteHomePayload {
        try await initialize()
        let startTime = Date()
        let totalBudget: TimeInterval = 7.5
        var probedFirstCategory = false
        defer {
            stateLock.lock()
            lastHomeProbedFirstCategory = probedFirstCategory
            stateLock.unlock()
        }

        let rawHome = try await invoke("home", arguments: [filter], timeoutSeconds: 4.5)
        var categories = CmsParser.parseCategories(rawHome)
        let homeFilters = CmsParser.parseFilters(rawHome)
        var listing = try CmsParser.parseListing(rawHome)
        let effectiveHomeFilters = homeFilters.isEmpty ? listing.filters : homeFilters

        if listing.videos.isEmpty {
            try Task.checkCancellation()
            let remainingForHomeVod = totalBudget - Date().timeIntervalSince(startTime)
            if remainingForHomeVod > 1.0,
               let rawHomeVod = try? await invoke(
                   "homeVod",
                   arguments: [],
                   timeoutSeconds: min(2.0, remainingForHomeVod)
               ),
               !rawHomeVod.isEmpty,
               let vodListing = try? CmsParser.parseListing(rawHomeVod),
               !vodListing.videos.isEmpty
            {
                let mergedFilters = effectiveHomeFilters.isEmpty ? vodListing.filters : effectiveHomeFilters
                listing = CmsListing(
                    page: vodListing.page,
                    pageCount: vodListing.pageCount,
                    videos: vodListing.videos,
                    sourceFiltered: vodListing.sourceFiltered,
                    filters: mergedFilters
                )
            }

            if listing.videos.isEmpty, let firstCat = categories.first {
                try Task.checkCancellation()
                let remainingForCategory = totalBudget - Date().timeIntervalSince(startTime)
                if remainingForCategory > 1.0 {
                    probedFirstCategory = true
                    if let catListing = try? await fetchCategoryContent(
                        tid: firstCat.id,
                        page: 1,
                        filter: true,
                        extend: [:],
                        timeoutSeconds: min(2.5, remainingForCategory)
                    ), !catListing.videos.isEmpty {
                        let mergedFilters = effectiveHomeFilters.isEmpty ? catListing.filters : effectiveHomeFilters
                        listing = CmsListing(
                            page: catListing.page,
                            pageCount: catListing.pageCount,
                            videos: catListing.videos,
                            sourceFiltered: catListing.sourceFiltered,
                            filters: mergedFilters
                        )
                    }
                }
            }
        }
        if categories.isEmpty && !listing.videos.isEmpty {
            categories = [CmsCategory(id: "all", name: "精选")]
        }
        let finalFilters = effectiveHomeFilters.isEmpty ? listing.filters : effectiveHomeFilters
        if listing.filters.isEmpty && !finalFilters.isEmpty {
            listing.filters = finalFilters
        }
        return SiteHomePayload(categories: categories, listing: listing, filters: finalFilters)
    }

    public func categoryContent(
        tid: String,
        page: Int = 1,
        filter: Bool = true,
        extend: [String: String] = [:]
    ) async throws -> CmsListing {
        try await fetchCategoryContent(
            tid: tid,
            page: page,
            filter: filter,
            extend: extend,
            timeoutSeconds: 12.0
        )
    }

    private func fetchCategoryContent(
        tid: String,
        page: Int,
        filter: Bool,
        extend: [String: String],
        timeoutSeconds: TimeInterval
    ) async throws -> CmsListing {
        let raw = try await invoke(
            "category",
            arguments: [tid, max(1, page), filter, extend],
            timeoutSeconds: timeoutSeconds
        )
        let listing = try CmsParser.parseListing(raw)
        if listing.videos.count == 1,
           let first = listing.videos.first,
           first.id == "no_data" && first.title == "无数据,防无限请求"
        {
            return CmsListing(page: listing.page, pageCount: listing.pageCount, videos: [])
        }
        return listing
    }

    public func detailContent(ids: [String]) async throws -> CmsVideo? {
        guard let firstId = ids.first, !firstId.isEmpty else { return nil }
        let raw = try await invoke("detail", arguments: [firstId])
        let listing = try CmsParser.parseListing(raw)
        return listing.videos.first
    }

    public func searchContent(keyword: String, quick: Bool = false, page: Int = 1) async throws -> [CmsVideo] {
        let raw = try await invoke("search", arguments: [keyword, quick, max(1, page)])
        let listing = try CmsParser.parseListing(raw)
        return listing.videos
    }

    public func playerContent(flag: String, id: String, vipFlags: [String] = []) async throws -> JsResolvedPlayStream {
        let raw = try await invoke("play", arguments: [flag, id, vipFlags])
        let cleaned = ConfigDecoder.stripJsonComments(raw)
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(cleaned.utf8))) as? [String: Any] else {
            return JsResolvedPlayStream(url: id)
        }
        let url: String = {
            if let direct = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !direct.isEmpty {
                return direct
            }
            if let arr = obj["url"] as? [Any] {
                let strings = arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                for idx in stride(from: 1, to: strings.count, by: 2) {
                    let cand = strings[idx]
                    if cand.contains("://") { return cand }
                }
                if let anyUrl = strings.first(where: { $0.contains("://") }) {
                    return anyUrl
                }
                if let first = strings.first {
                    return first
                }
            }
            return id
        }()
        let rawParse = (obj["parse"] as? NSNumber)?.intValue
            ?? (obj["parse"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? 0
        let rawJx = (obj["jx"] as? NSNumber)?.intValue
            ?? (obj["jx"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? 0
        let parseFlag = rawParse != 0 ? rawParse : (rawJx != 0 ? 1 : 0)
        var hdrs: [String: String] = [:]
        if let hMap = (obj["header"] ?? obj["headers"]) as? [String: Any] {
            for (k, v) in hMap where !(v is NSNull) {
                hdrs[k] = String(describing: v)
            }
        } else if let hStr = (obj["header"] ?? obj["headers"]) as? String,
                  let hData = hStr.data(using: .utf8),
                  let hMap = (try? JSONSerialization.jsonObject(with: hData)) as? [String: Any]
        {
            for (k, v) in hMap where !(v is NSNull) {
                hdrs[k] = String(describing: v)
            }
        }
        return JsResolvedPlayStream(url: url, headers: hdrs, parse: parseFlag)
    }

    private func translateDrpyError(_ error: Error) -> Error {
        let text = error.localizedDescription
        let map: [String: String] = [
            "drpy_verification_required": "此片源需要完成网站验证码，暂时无法加载",
            "drpy_authentication_required": "此站点需要登录账号后才能查看网盘或播放链接，请切换其他片源",
            "drpy_source_unavailable": "此片源暂时无法访问",
            "drpy_source_response": "此片源返回了无法识别的数据",
            "drpy_crypto_invalid": "此片源的加密响应暂不兼容",
            "drpy_media_unresolved": "此片源暂未解析出可播放地址",
            "drpy_media_protocol": "此片源返回的播放地址协议暂不支持",
            "drpy_execution_timeout": "片源脚本加载超时，请重试或切换其他片源",
        ]
        for (code, message) in map where text.contains(code) {
            return MarcoError.scriptExecutionFailed(message)
        }
        return error
    }
}
