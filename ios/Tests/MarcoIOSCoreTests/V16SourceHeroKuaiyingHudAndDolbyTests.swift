// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(ImageIO)
import ImageIO
#endif
@testable import MarcoIOSCore

// MARK: - Deterministic Thread-Safe Helpers

private final class V16LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    @discardableResult
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private struct V16MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval

    static func text(
        _ value: String,
        statusCode: Int = 200,
        contentType: String = "text/plain; charset=utf-8",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V16MockHttpReply {
        var h = headers
        if h["Content-Type"] == nil {
            h["Content-Type"] = contentType
        }
        return V16MockHttpReply(
            statusCode: statusCode,
            headers: h,
            body: Data(value.utf8),
            delaySeconds: delaySeconds
        )
    }

    static func json(
        _ obj: Any,
        statusCode: Int = 200,
        delaySeconds: TimeInterval = 0
    ) -> V16MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return V16MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            delaySeconds: delaySeconds
        )
    }

    static func data(
        _ payload: Data,
        statusCode: Int = 200,
        contentType: String = "application/octet-stream",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V16MockHttpReply {
        var h = headers
        if h["Content-Type"] == nil {
            h["Content-Type"] = contentType
        }
        return V16MockHttpReply(
            statusCode: statusCode,
            headers: h,
            body: payload,
            delaySeconds: delaySeconds
        )
    }
}

private final class V16MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> V16MockHttpReply

    private static let lock = NSLock()
    private static var activeHandler: Handler?
    private let cancelLock = NSLock()
    private var cancelled = false

    static func setHandler(_ handler: Handler?) {
        lock.lock()
        activeHandler = handler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.activeHandler
        Self.lock.unlock()

        guard let handler = handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let reply = handler(request)
        let deliver = { [weak self] in
            guard let self = self else { return }
            self.cancelLock.lock()
            let isCancelled = self.cancelled
            self.cancelLock.unlock()
            if isCancelled { return }
            let resp = HTTPURLResponse(
                url: url,
                statusCode: reply.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: reply.headers
            )!
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            if (self.request.httpMethod ?? "GET").uppercased() != "HEAD" && !reply.body.isEmpty {
                self.client?.urlProtocol(self, didLoad: reply.body)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }

        if reply.delaySeconds > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + reply.delaySeconds,
                execute: deliver
            )
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }
}

private final class V16MockCatpawTransport: CatpawNativeBridgeTransport, @unchecked Sendable {
    let port: Int
    let secret: String
    private let lock = NSLock()
    private var startedFlag = false

    init(port: Int = 19516, secret: String = String(repeating: "c", count: 64)) {
        self.port = port
        self.secret = secret
    }

    var isAvailable: Bool { true }

    func start(root: String, script: String, ready: String) throws {
        lock.lock()
        startedFlag = true
        lock.unlock()
        let payload: [String: Any] = [
            "port": port,
            "secret": secret,
            "seq": 1,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        try data.write(to: URL(fileURLWithPath: ready), options: .atomic)
    }

    func status() -> (started: Bool, exited: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (startedFlag, false)
    }
}

// MARK: - V16 Full-Stack Core Regression Suite

final class V16SourceHeroKuaiyingHudAndDolbyTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV16Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        V16MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
    }

    override func tearDownWithError() throws {
        V16MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
        if let root = tempRoot {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V16MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    private func makeTempStorage(name: String = "storage") throws -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
    private func makeCoreTextWordmarkPng(text: String, width: Int = 520, height: Int = 140) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 62.0, nil)
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0]))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): NSNumber(value: -3.0),
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let yScale: CGFloat = 1.45
        let drawX = (CGFloat(width) - lineWidth) / 2.0
        let drawY = ((CGFloat(height) / yScale) - (ascent + descent)) / 2.0 + descent
        ctx.saveGState()
        ctx.scaleBy(x: 1.0, y: yScale)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        let cg = try XCTUnwrap(ctx.makeImage())
        let mutable = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutable as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }
    #endif

    // MARK: 1. Task 1A — CatPaw Legacy Migration, Bundle Install, .md5 Companion, Self-Heal & HTTP T4 GET / mmpaw://play

    func testCatPawMigrationBundleInstallMd5SelfHealAndHttpT4Protocol() async throws {
        let storage = try makeTempStorage(name: "v16_catpaw_storage")
        let catpawRoot = tempRoot.appendingPathComponent("MarcoMovie/catpaw", isDirectory: true)
        let legacyRoot = tempRoot.appendingPathComponent("ApplicationSupport/catpaw", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyRoot, withIntermediateDirectories: true)

        let bundleCode = """
        // Mock CatPawJS bundle
        const catDartServerPort = 0;
        function catServerFactory() { return { ok: true }; }
        module.exports = { catServerFactory, catDartServerPort };
        """
        let bundleData = Data(bundleCode.utf8)
        let bundleHash = CatpawSourceHost.sha256Hex(bundleData)
        let bundleMd5 = CatpawSourceHost.md5Hex(bundleData)
        XCTAssertTrue(CatpawSourceHost.isBundle(bundleCode))
        XCTAssertFalse(CatpawSourceHost.isBundle("function init() {}"))

        // 1A. CmsParser must NEVER misclassify a CatPaw bundle as csp_LocalScript.js
        XCTAssertThrowsError(try CmsParser.parseConfig(bundleCode)) { err in
            guard case MarcoError.invalidFormat = err else {
                XCTFail("Expected invalidFormat for raw CatPaw bundle in CmsParser.parseConfig, got \(err)")
                return
            }
        }

        // 1B. Legacy Application Support/catpaw/<hash>/index.cjs migration with SHA-256 verification
        let validLegacyDir = legacyRoot.appendingPathComponent(bundleHash, isDirectory: true)
        try FileManager.default.createDirectory(at: validLegacyDir.appendingPathComponent("state", isDirectory: true), withIntermediateDirectories: true)
        try bundleData.write(to: validLegacyDir.appendingPathComponent("index.cjs"))
        try Data(#"{"token":"kept"}"#.utf8).write(to: validLegacyDir.appendingPathComponent("state/tokenm.json"))

        let corruptedHash = String(repeating: "d", count: 64)
        let corruptedLegacyDir = legacyRoot.appendingPathComponent(corruptedHash, isDirectory: true)
        try FileManager.default.createDirectory(at: corruptedLegacyDir, withIntermediateDirectories: true)
        try Data("tampered content".utf8).write(to: corruptedLegacyDir.appendingPathComponent("index.cjs"))

        let transport = V16MockCatpawTransport(port: 19516, secret: String(repeating: "b", count: 64))
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let host = CatpawSourceHost(
            transport: transport,
            rootDirectory: catpawRoot,
            session: session,
            legacyBundleRoots: [legacyRoot]
        )

        let migratedCount = await host.migrateLegacyBundlesIfNeeded()
        XCTAssertEqual(migratedCount, 1, "Only SHA-256 verified legacy CatPaw bundle must migrate")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path)
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/state/tokenm.json").path)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(corruptedHash)/index.cjs").path),
            "SHA-256 mismatched legacy bundle must be rejected"
        )

        // 1C. installBundle + CmsClient.fetchConfig (.md5 companion verification & mismatch guard) + HTTP T4 GET full flow
        let activeSecret = transport.secret
        let activeBase = "http://127.0.0.1:\(transport.port)/\(activeSecret)"
        let recordedLoopbackRequests = V16LockedBox<[(method: String, pathAndQuery: String)]>([])

        V16MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("bad url", statusCode: 400) }
            let method = (req.httpMethod ?? "GET").uppercased()
            let hostStr = url.host?.lowercased() ?? ""
            let pathAndQuery = url.path + (url.query.map { "?\($0)" } ?? "")

            // Companion .md5 and bundle hosting
            if hostStr == "catpaw.v16.test" {
                if url.path == "/main/index.js.md5" {
                    return .text("\(bundleMd5)  index.js\n")
                }
                if url.path == "/main/bad.js.md5" {
                    return .text(String(repeating: "0", count: 32))
                }
                if url.path == "/main/index.js" || url.path == "/main/bad.js" {
                    return .data(bundleData, statusCode: 200, contentType: "application/javascript")
                }
            }

            // Mock loopback CatPaw host
            if hostStr == "127.0.0.1" && url.port == transport.port {
                recordedLoopbackRequests.withLock { $0.append((method: method, pathAndQuery: pathAndQuery)) }
                if url.path == "/\(activeSecret)/health" {
                    return .json(["ok": true])
                }
                if url.path == "/\(activeSecret)/\(bundleHash)/t4" {
                    return .json([
                        "sites": [
                            [
                                "key": "wogg_main",
                                "name": "玩偶主力",
                                "type": 4,
                                "api": "\(activeBase)/\(bundleHash)/api/spider/wogg/1",
                                "searchable": 1,
                                "quickSearch": 1,
                                "filterable": 1,
                            ],
                            [
                                "key": "paw_douban",
                                "name": "豆瓣推荐",
                                "type": 4,
                                "api": "/api/spider/douban/1",
                                "searchable": 0,
                            ],
                        ],
                    ])
                }
                if url.path == "/\(activeSecret)/\(bundleHash)/api/spider/wogg/1" {
                    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    let q = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                    if let playId = q["play"], let flag = q["flag"] {
                        return .json([
                            "url": "catpaw://\(bundleHash)/proxy?id=\(playId)&flag=\(flag)",
                            "parse": 0,
                            "header": ["User-Agent": "V16Player/1.0"],
                        ])
                    }
                    if let wd = q["wd"] {
                        return .json([
                            "list": [[
                                "vod_id": "v16_hit_1",
                                "vod_name": "\(wd) 4K",
                                "vod_pic": "https://img1.doubanio.com/view/photo/l/public/p1001.jpg",
                            ]],
                        ])
                    }
                    if let ids = q["ids"] {
                        return .json([
                            "list": [[
                                "vod_id": ids,
                                "vod_name": "多喜一家人",
                                "vod_play_from": "极速主线$$$直连线路",
                                "vod_play_url": "第01集$ep_raw_token_01$$$第01集$https://cdn.v16.test/direct/ep01.m3u8",
                            ]],
                        ])
                    }
                    if q["ac"] == "detail", let tid = q["t"] {
                        return .json([
                            "page": Int(q["pg"] ?? "1") ?? 1,
                            "pagecount": 2,
                            "list": [[
                                "vod_id": "cat_\(tid)_01",
                                "vod_name": "分类影片-\(tid)",
                            ]],
                        ])
                    }
                    // Home returns categories with empty list -> CmsClient must auto-fetch first category!
                    return .json([
                        "class": [
                            ["type_id": "movie_4k", "type_name": "电影"],
                            ["type_id": "drama_4k", "type_name": "剧集"],
                        ],
                        "list": [],
                    ])
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        let cmsClient = CmsClient(
            timeoutSeconds: 8,
            session: session,
            catpawHost: host,
            latencyTracker: SiteLatencyTracker()
        )
        defer { cmsClient.clearDetailCaches() }

        // Valid .md5 companion fetches sibling index.js, verifies MD5, installs bundle & expands /t4 sites!
        let fetched = try await cmsClient.fetchConfig(
            from: "https://catpaw.v16.test/main/index.js.md5",
            subscriptionId: "sub_v16_catpaw",
            storage: storage
        )
        XCTAssertEqual(fetched.config.sites.count, 2)
        let woggSite = try XCTUnwrap(fetched.config.sites.first { $0.name == "玩偶主力" })
        XCTAssertEqual(woggSite.key, "paw_wogg_main", "Installed CatPaw site keys must have paw_ prefix")
        XCTAssertEqual(woggSite.type, 4)
        XCTAssertEqual(woggSite.api, "catpaw://\(bundleHash)/api/spider/wogg/1")
        XCTAssertTrue(woggSite.isCatPaw)
        XCTAssertTrue(CmsClient.isCatPawHttpT4Api(woggSite.api))

        // Corrupted .md5 digest MUST throw invalidFormat (never silently proceed)
        do {
            _ = try await cmsClient.fetchConfig(
                from: "https://catpaw.v16.test/main/bad.js.md5",
                subscriptionId: "sub_v16_bad",
                storage: storage
            )
            XCTFail("Expected MD5 mismatch error for bad.js.md5")
        } catch MarcoError.invalidFormat {
            // Expected
        }

        // sitePayloadDict MUST preserve catpaw:// scheme even if originalApi was overridden
        var overriddenSite = woggSite
        overriddenSite.originalApi = "csp_LegacyOverride"
        overriddenSite.subscriptionId = "sub_v16_catpaw"
        let payloadDict = cmsClient.sitePayloadDict(overriddenSite)
        XCTAssertEqual(payloadDict["api"] as? String, "catpaw://\(bundleHash)/api/spider/wogg/1")
        XCTAssertEqual(payloadDict["subscriptionId"] as? String, "sub_v16_catpaw")

        // 1D. Full HTTP T4 GET protocol verification (zero POST /home calls!)
        recordedLoopbackRequests.withLock { $0.removeAll() }
        let home = try await cmsClient.fetchHome(site: woggSite, storage: storage)
        XCTAssertEqual(home.categories.count, 2)
        XCTAssertEqual(home.listing.videos.first?.id, "cat_movie_4k_01", "Empty home list must auto-fetch first category")

        let catListing = try await cmsClient.fetchCategory(
            site: woggSite,
            categoryId: "drama_4k",
            page: 2,
            filters: ["year": "2026"],
            storage: storage
        )
        XCTAssertEqual(catListing.videos.first?.id, "cat_drama_4k_01")

        let detail = try await cmsClient.fetchDetail(
            site: woggSite,
            video: CmsVideo(id: "v16_duoxi", title: "多喜一家人"),
            storage: storage
        )
        XCTAssertEqual(detail.lines.count, 2)
        let directLine = try XCTUnwrap(detail.lines.first { $0.name.contains("直连线路") })
        XCTAssertEqual(directLine.episodes.first?.url, "https://cdn.v16.test/direct/ep01.m3u8")
        let mainLine = try XCTUnwrap(detail.lines.first { $0.name.contains("极速主线") })
        let mainEp = try XCTUnwrap(mainLine.episodes.first)
        XCTAssertTrue(mainEp.url.hasPrefix("mmpaw://play?"), "Non-direct CatPaw episode must wrap into mmpaw://play?, got \(mainEp.url)")
        XCTAssertTrue(mainEp.isScriptEpisode)

        let searchHits = try await cmsClient.search(site: woggSite, keyword: "多喜", storage: storage)
        XCTAssertEqual(searchHits.first?.id, "v16_hit_1")

        let resolvedPlay = try await cmsClient.resolvePlayableStream(
            site: woggSite,
            lineName: mainLine.name,
            episode: mainEp,
            storage: storage
        )
        XCTAssertTrue(
            resolvedPlay.playableUrl.absoluteString.hasPrefix("\(activeBase)/\(bundleHash)/proxy?"),
            "catpaw:// proxy URL must resolve via CatpawSourceHost.resolveLocalProxyUrl to active loopback URL, got \(resolvedPlay.playableUrl)"
        )

        let loopReqs = recordedLoopbackRequests.value
        XCTAssertFalse(
            loopReqs.contains { $0.method == "POST" && $0.pathAndQuery.contains("/home") },
            "HTTP T4 /api/spider/... sites must NEVER issue POST /home"
        )
        XCTAssertTrue(loopReqs.contains { $0.method == "GET" && $0.pathAndQuery.contains("ac=detail") && $0.pathAndQuery.contains("t=movie_4k") })
        XCTAssertTrue(loopReqs.contains { $0.method == "GET" && $0.pathAndQuery.contains("t=drama_4k") && $0.pathAndQuery.contains("ext=") })
        XCTAssertTrue(loopReqs.contains { $0.method == "GET" && $0.pathAndQuery.contains("wd=") && $0.pathAndQuery.contains("quick=true") })
        XCTAssertTrue(loopReqs.contains { $0.method == "GET" && $0.pathAndQuery.contains("play=ep_raw_token_01") })

        // Douban guide CatPaw site returns graceful fallback on fetchDetail without error
        let doubanGuideSite = try XCTUnwrap(fetched.config.sites.first { $0.key == "paw_douban" })
        let guideDetail = try await cmsClient.fetchDetail(
            site: doubanGuideSite,
            video: CmsVideo(id: "db_123", title: "豆瓣片单"),
            storage: storage
        )
        XCTAssertEqual(guideDetail.title, "豆瓣片单")

        // 1E. Single-flight self-healing reinstall when <hash>/index.cjs is deleted locally
        try FileManager.default.removeItem(at: catpawRoot.appendingPathComponent(bundleHash, isDirectory: true))
        try? FileManager.default.removeItem(at: validLegacyDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path))

        storage.saveSubscriptions([
            SubscriptionEntry(
                id: "sub_v16_heal",
                name: "主力影视",
                url: "https://catpaw.v16.test/main/index.js.md5",
                group: "默认",
                format: "json",
                isPrivate: false,
                enabled: true,
                rawContent: "",
                siteCount: 58,
                liveCount: 0,
                updatedAt: 1_700_000_000
            ),
        ])

        let fetchCount = V16LockedBox<Int>(0)
        let configProbeCount = V16LockedBox<Int>(0)
        await host.setBundleFetcher { requestedUrl in
            if requestedUrl.hasSuffix(".md5") {
                return Data("\(bundleMd5)\n".utf8)
            }
            if requestedUrl.hasSuffix("index.config.js") {
                configProbeCount.withLock { $0 += 1 }
                throw MarcoError.networkFailure("HTTP 404")
            }
            fetchCount.withLock { $0 += 1 }
            try await Task.sleep(nanoseconds: 60_000_000)
            return bundleData
        }

        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    try await host.healMissingBundleIfNeeded(
                        hash: bundleHash,
                        subscriptionId: "sub_v16_heal",
                        storage: storage
                    )
                }
            }
            for try await healedHash in group {
                XCTAssertEqual(healedHash, bundleHash)
            }
        }
        XCTAssertEqual(fetchCount.value, 1, "Single-flight deduplication must fetch missing bundle exactly once across concurrent callers")
        XCTAssertEqual(configProbeCount.value, 1, "Single-flight deduplication must probe optional index.config.js at most once across concurrent callers")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path),
            "Self-healed bundle must be staged on disk"
        )
    }

    // MARK: 2. Task 1B — Guard rawExtension Preservation, Missing *Guard Aliases & Health Probe Budget

    func testGuardRawExtensionPreservationAliasesAndHealthProbeBudget() async throws {
        let storage = try makeTempStorage(name: "v16_guard_storage")
        try storage.setNetdiskCredential("__pus=v16_pus; __puus=v16_puus", for: .quark)

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let cmsClient = CmsClient(timeoutSeconds: 6, session: session, latencyTracker: SiteLatencyTracker())

        // 2A. materializeEffectiveSite MUST preserve original rawExtension for apptt-v1 and t4-v1 even after credential injection
        let appttRawToken = "fty_0_0_eyJ1cmwiOiJodHRwczovL2FwcHR0LnYxNi50ZXN0In0"
        let appttSite = CmsSite(
            key: "guangying_buka",
            name: "🌞 光影 | 不卡",
            type: 3,
            api: "csp_AppTTGuard",
            ext: appttRawToken,
            jar: "https://jar.v16.test/fan.txt"
        )
        XCTAssertEqual(appttSite.guardAdapterKey, "apptt-v1")
        XCTAssertTrue(appttSite.isGuardPortedSource)

        let materializedApptt = await cmsClient.materializeEffectiveSite(appttSite, storage: storage)
        XCTAssertEqual(
            materializedApptt.rawExtension,
            appttRawToken,
            "apptt-v1 must preserve authentic pre-decode rawExtension to prevent guard_artifact_invalid"
        )

        let t4RawToken = "fty_0_0_eyJ1cmwiOiJodHRwczovL3Q0LnYxNi50ZXN0In0"
        let t4Site = CmsSite(
            key: "t4_guard_v16",
            name: "T4 Guard",
            type: 3,
            api: "csp_T4Guard",
            ext: t4RawToken,
            jar: "https://jar.v16.test/fan.txt"
        )
        let materializedT4 = await cmsClient.materializeEffectiveSite(t4Site, storage: storage)
        XCTAssertEqual(materializedT4.rawExtension, t4RawToken)

        // 2B. Complete *Guard alias mapping checks across MarcoModels, CspBridge, MacCmsHtmlFallbackSource & NetdiskSearchSource
        let expectedGuardMap: [(api: String, adapter: String)] = [
            ("csp_HanMi", "wexhanxiaoquan-v1"),
            ("csp_HanMiGuard", "wexhanxiaoquan-v1"),
            ("csp_Hxq", "wexhanxiaoquan-v1"),
            ("csp_HxqGuard", "wexhanxiaoquan-v1"),
            ("csp_HanXiaoQuan", "wexhanxiaoquan-v1"),
            ("csp_HanXiaoQuanGuard", "wexhanxiaoquan-v1"),
            ("csp_YiTing", "yueting-v1"),
            ("csp_YiTingGuard", "yueting-v1"),
            ("csp_WexYiTing", "yueting-v1"),
            ("csp_AiNewLibvio", "libvio-v1"),
            ("csp_AiNewLibvioGuard", "libvio-v1"),
            ("csp_Aipan1me", "ypanso-v1"),
            ("csp_Aipan1meGuard", "ypanso-v1"),
            ("csp_WexAiYueYue", "ypanso-v1"),
            ("csp_WexAiYueYueGuard", "ypanso-v1"),
            ("csp_SoAiPanSoo", "ypanso-v1"),
            ("csp_SoAiPanSooGuard", "ypanso-v1"),
        ]
        for entry in expectedGuardMap {
            let s = CmsSite(key: entry.api.lowercased(), name: entry.api, type: 3, api: entry.api, jar: "https://jar.v16.test/fan.jar")
            XCTAssertEqual(s.guardAdapterKey, entry.adapter, "Missing guardAdapterMap mapping for \(entry.api)")
        }

        // Douban & Bili CspBridge engines
        for api in ["csp_NewDouban", "csp_NewDoubanGuard"] {
            let s = CmsSite(key: api.lowercased(), name: api, type: 3, api: api)
            XCTAssertTrue(CspBridge.isDoubanSite(s), "\(api) must route to CspBridge Douban engine")
        }
        for api in ["csp_BiliYs", "csp_BiliYsGuard", "csp_BiliGuard"] {
            let s = CmsSite(key: api.lowercased(), name: api, type: 3, api: api)
            XCTAssertTrue(CspBridge.isBiliSite(s), "\(api) must route to CspBridge Bilibili engine")
        }

        // MacCmsHtmlFallbackSource aliases (and not hijacked by CspBridge structuredBackends)
        for api in ["csp_AiNewGuanYing", "csp_AiNewGuanYingGuard", "csp_GuanYing", "csp_GuanYingGuard"] {
            let s = CmsSite(key: api.lowercased(), name: api, type: 3, api: api, ext: "https://guanying.v16.test")
            XCTAssertTrue(MacCmsHtmlFallbackSource.supports(s), "\(api) must be supported by MacCmsHtmlFallbackSource")
            XCTAssertTrue(CspBridge.structuredBackendsForSite(s).isEmpty, "CspBridge must not hijack \(api)")
        }

        // NetdiskSearchSource aliases
        for api in ["csp_Aipan1me", "csp_Aipan1meGuard", "csp_WexAiYueYue", "csp_WexAiYueYueGuard", "csp_SoAiPanSoo", "csp_SoAiPanSooGuard"] {
            let s = CmsSite(key: api.lowercased(), name: api, type: 3, api: api)
            XCTAssertTrue(NetdiskSearchSource.supports(s), "\(api) must be supported by NetdiskSearchSource")
        }

        // External media library Guard markers
        for api in ["csp_EmbyGuard", "csp_AlistGuard", "csp_WebdavGuard"] {
            let s = CmsSite(key: api.lowercased(), name: api, type: 3, api: api)
            XCTAssertTrue(s.isExternalLibrarySite, "\(api) must be identified as external library site")
            XCTAssertTrue(CspBridge.isExternalLibrarySite(s))
        }

        // 2C. SourceHealthProbeService >= 10.0s budget for Guard & CatPaw sites + explicit manual verification status
        let regularSite = CmsSite(key: "reg", name: "Regular", type: 1, api: "https://cms.v16.test/api.php/provide/vod/")
        let catpawProbeSite = CmsSite(key: "paw_1", name: "CatPaw", type: 4, api: "catpaw://\(String(repeating: "a", count: 64))/api/spider/wogg/1")
        XCTAssertEqual(SourceHealthProbeService.effectiveProbeTimeout(for: regularSite, requestedTimeout: 5.5), 5.5, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(
            SourceHealthProbeService.effectiveProbeTimeout(for: appttSite, requestedTimeout: 5.5),
            10.0,
            "Guard-ported sites must receive >= 10.0s probe timeout budget"
        )
        XCTAssertGreaterThanOrEqual(
            SourceHealthProbeService.effectiveProbeTimeout(for: catpawProbeSite, requestedTimeout: 5.5),
            10.0,
            "CatPaw sites must receive >= 10.0s probe timeout budget"
        )

        let verifyStatus = SourceHealthProbeService.classifySiteError(
            MarcoError.scriptExecutionFailed("drpy_verification_required")
        )
        XCTAssertTrue(verifyStatus.requiresManualVerification, "drpy_verification_required must expose manual verification flag")
        XCTAssertEqual(verifyStatus.shortBadgeText, "需验证")
    }

    // MARK: 3. Task 2 — ClearLogo < 500ms Hedged Parallel Race & Wikimedia Strict Circuit Breaker

    func testClearLogoHedgedParallelRaceSub500msAndWikimediaCircuitBreaker() async throws {
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoHardTimeoutSeconds, 1.6, accuracy: 0.001)
        XCTAssertEqual(StylizedTitleLogoService.authoritativePriorityWindowSeconds, 0.22, accuracy: 0.001)
        XCTAssertEqual(StylizedTitleLogoService.bingAuthoritativeGraceWaitSeconds, 0.18, accuracy: 0.001)
        XCTAssertEqual(StylizedTitleLogoService.wikimediaHardTimeoutSeconds, 1.6, accuracy: 0.001)

        // Ensure VPN OFF & no recent overseas API success -> overseas unconfirmed -> Wikimedia strictly circuit-broken!
        _ = NetworkPathTransitionCoordinator.shared.simulateTransitionForTesting(
            to: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0"],
                hasActiveSystemProxy: false
            ),
            trigger: "v16_no_vpn_clearlogo_test"
        )
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        XCTAssertFalse(
            TmdbNetworkCoordinator.shared.isOverseasReachableForClearLogo(),
            "Wikimedia must be circuit-broken when VPN is OFF and no recent overseas success exists"
        )

        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO) && canImport(Vision)
        let bingWordmarkPng = try makeCoreTextWordmarkPng(text: "AURORA")
        let tmdbWordmarkPng = try makeCoreTextWordmarkPng(text: "AURORA")
        let wikimediaHits = V16LockedBox<Int>(0)
        let tmdbImageHits = V16LockedBox<Int>(0)

        V16MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == StylizedTitleLogoService.zhWikipediaHost
                || host == StylizedTitleLogoService.enWikipediaHost
                || host == StylizedTitleLogoService.wikimediaCommonsHost
            {
                wikimediaHits.withLock { $0 += 1 }
                return .text("Blocked", statusCode: 503, delaySeconds: 2.0)
            }
            if host == "api.bilibili.com" {
                return .json(["code": 0, "data": ["result": []]])
            }
            if host == "api.themoviedb.org" {
                // Slow TMDB (0.50s search + 0.15s images = ~0.65s) -> Bing must win in < 500ms,
                // while background TMDB still finishes and silently refreshes the cache!
                if url.path.contains("/3/search/multi") {
                    return .json([
                        "results": [[
                            "id": 99016,
                            "media_type": "movie",
                            "title": "AURORA",
                            "original_title": "AURORA",
                            "original_language": "en",
                            "release_date": "2026-01-01",
                            "popularity": 88.0,
                        ]],
                    ], delaySeconds: 0.50)
                }
                if url.path.contains("/3/movie/99016/images") {
                    return .json([
                        "logos": [[
                            "file_path": "/v16_aurora_tmdb.png",
                            "iso_639_1": "en",
                            "width": 520,
                            "height": 140,
                            "vote_average": 9.5,
                        ]],
                    ], delaySeconds: 0.15)
                }
            }
            if host == "image.tmdb.org", url.path.hasSuffix("/v16_aurora_tmdb.png") {
                tmdbImageHits.withLock { $0 += 1 }
                return .data(tmdbWordmarkPng, statusCode: 200, contentType: "image/png")
            }
            if host == "cn.bing.com" {
                let html = #"<a m="{&quot;murl&quot;:&quot;https://cdn.v16.test/bing/aurora_logo.png&quot;,&quot;t&quot;:&quot;AURORA transparent clearlogo&quot;}"></a>"#
                return .text(html, contentType: "text/html; charset=utf-8", delaySeconds: 0.015)
            }
            if host == "cdn.v16.test", url.path == "/bing/aurora_logo.png" {
                return .data(bingWordmarkPng, statusCode: 200, contentType: "image/png", delaySeconds: 0.01)
            }
            return .text("Not Found", statusCode: 404)
        }

        // Pre-warm Vision OCR model once so first-run framework initialization on virtualized macOS CI
        // does not skew the hedged parallel race latency assertion.
        let warmupOutcome = LogoTitleContentVerifier.verify(
            imageData: bingWordmarkPng,
            targetTitle: "AURORA"
        )
        XCTAssertTrue(warmupOutcome.accepted, "Synthetic AURORA wordmark must pass Vision OCR verification")

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let logoService = StylizedTitleLogoService(
            cacheDirectory: tempRoot.appendingPathComponent("v16_clearlogo_cache", isDirectory: true)
        )
        defer { logoService.clearAllCaches() }

        let video = CmsVideo(id: "v16_aurora", title: "AURORA", year: "2026", area: "美国")
        let started = Date()
        let resolved = await logoService.resolveLogo(
            for: video,
            tmdbApiKey: "v16_mock_key",
            isPrivate: false,
            session: session
        )
        let elapsed = Date().timeIntervalSince(started)

        let fastLogo = try XCTUnwrap(resolved, "Hedged parallel race must resolve domestic Bing transparent ClearLogo when TMDB is slow")
        XCTAssertEqual(fastLogo.tier, 3)
        XCTAssertEqual(fastLogo.sourceUrl, "https://cdn.v16.test/bing/aurora_logo.png")
        XCTAssertEqual(wikimediaHits.value, 0, "Wikimedia MUST receive 0 requests when overseas/VPN reachability is unconfirmed")
        XCTAssertLessThan(elapsed, 0.55, "Bing hedged ClearLogo must complete near < 450ms (actual=\(elapsed)s)")

        // Wait briefly for in-flight background TMDB task to silently refresh cache
        try await Task.sleep(nanoseconds: 750_000_000)
        if tmdbImageHits.value > 0 {
            let refreshed = logoService.cachedLogo(title: "AURORA", year: "2026", isPrivate: false)
            XCTAssertEqual(refreshed?.tier, 2, "Background TMDB completion must silently refresh cached ClearLogo to authoritative tier 2")
        }
        #endif
    }

    // MARK: 4. Task 3 — Smart Initial Line Priority & NetdiskRangeProxyServer Concurrency / 429-503 Degradation

    func testKuaiyingSmartLinePriorityAndRangeProxyConcurrencyDegradation() async throws {
        // 4A. 《多喜一家人》 smart line ordering:
        // Logged-in Netdisk (0) > Guest-playable UC/123 (1) > Direct VOD (2) > Unlogged Auth-Required Netdisk (3)
        let lines: [CmsLine] = [
            CmsLine(name: "百度网盘", episodes: [CmsEpisode(name: "01_4K_1.mp4", url: "https://pan.baidu.com/s/1duoxi")]),
            CmsLine(name: "阿里网盘", episodes: [CmsEpisode(name: "01_4K_1.mp4", url: "https://www.alipan.com/s/duoxi")]),
            CmsLine(name: "直连4K", episodes: [CmsEpisode(name: "第01集", url: "https://cdn.v16.test/duoxi/01.m3u8")]),
            CmsLine(name: "UC网盘", episodes: [CmsEpisode(name: "01_4K_1.mp4", url: "https://drive.uc.cn/s/duoxi")]),
            CmsLine(name: "夸克网盘", episodes: [CmsEpisode(name: "01_4K_1.mp4", url: "https://pan.quark.cn/s/duoxi")]),
        ]

        // Case 1: Quark logged in -> Quark (0) > UC (1) > Direct VOD (2) > Baidu/Ali (3)
        let sortedWithQuark = CmsClient.sortLinesByNetdiskPreference(
            lines,
            driveOrder: ["baidu", "ali", "quark", "uc"],
            loggedInDrives: ["quark"],
            prioritizeLoggedIn: true,
            preferredQuality: "auto"
        )
        XCTAssertEqual(sortedWithQuark.map(\.name), ["夸克网盘", "UC网盘", "直连4K", "百度网盘", "阿里网盘"])
        XCTAssertEqual(CmsClient.netdiskLinePlayabilityTier(sortedWithQuark[0], loggedInDrives: ["quark"]), 0)
        XCTAssertEqual(CmsClient.netdiskLinePlayabilityTier(sortedWithQuark[1], loggedInDrives: ["quark"]), 1)
        XCTAssertEqual(CmsClient.netdiskLinePlayabilityTier(sortedWithQuark[2], loggedInDrives: ["quark"]), 2)
        XCTAssertEqual(CmsClient.netdiskLinePlayabilityTier(sortedWithQuark[3], loggedInDrives: ["quark"]), 3)

        // Case 2: Zero drives logged in -> Guest-playable UC (1) > Direct VOD (2) > Unlogged Baidu/Ali/Quark (3)
        let sortedNoLogin = CmsClient.sortLinesByNetdiskPreference(
            lines,
            driveOrder: ["baidu", "ali", "quark", "uc"],
            loggedInDrives: [],
            prioritizeLoggedIn: true,
            preferredQuality: "auto"
        )
        XCTAssertEqual(sortedNoLogin[0].name, "UC网盘", "Guest-playable UC must beat unlogged Baidu Pan when no drives are logged in")
        XCTAssertEqual(sortedNoLogin[1].name, "直连4K")
        XCTAssertTrue(CmsClient.isGuestPlayableNetdiskDrive("uc"))
        XCTAssertTrue(CmsClient.isGuestPlayableNetdiskDrive("pan123"))
        XCTAssertFalse(CmsClient.isGuestPlayableNetdiskDrive("baidu"))

        // 4B. NetdiskRangeProxyServer per-resource concurrency cap <= 2 for quark/baidu/uc/ali
        let quarkUrl = try XCTUnwrap(URL(string: "https://drive-pc.quark.cn/dl/01_4K_1.mp4"))
        let quarkOriginUrl = try XCTUnwrap(URL(string: "https://pan.quark.cn/s/duoxi"))
        let quarkPolicy = NetdiskHeaderPolicy(
            originUrl: quarkOriginUrl,
            baseHeaders: ["Referer": "https://pan.quark.cn/"],
            cookieDomains: ["quark.cn", "quark.com"]
        )
        for drive in ["quark", "baidu", "uc", "ali"] {
            XCTAssertLessThanOrEqual(
                NetdiskRangeProxyServer.recommendedMaxWorkers(
                    for: quarkUrl,
                    policy: quarkPolicy,
                    driveKey: drive,
                    configuredWorkers: 6
                ),
                2,
                "\(drive) must cap concurrency to <= 2 per resource"
            )
        }
        let genericUrl = try XCTUnwrap(URL(string: "https://cdn.v16.test/vod/movie.mp4"))
        let genericPolicy = NetdiskHeaderPolicy(originUrl: genericUrl, baseHeaders: [:], cookieDomains: [])
        XCTAssertEqual(
            NetdiskRangeProxyServer.recommendedMaxWorkers(for: genericUrl, policy: genericPolicy, driveKey: nil, configuredWorkers: 6),
            6
        )

        // 4C. Live loopback NetdiskRangeProxyServer: 429 throttle triggers single-connection sequential degradation (effectiveWorkers == 1)
        let fullPayload = Data((0..<4096).map { UInt8($0 & 0xFF) })
        let rangeHitCount = V16LockedBox<Int>(0)

        V16MockURLProtocol.setHandler { req in
            let rangeHdr = req.value(forHTTPHeaderField: "Range") ?? ""
            if rangeHdr == "bytes=0-0" {
                return .data(
                    fullPayload.prefix(1),
                    statusCode: 206,
                    contentType: "video/mp4",
                    headers: [
                        "Content-Range": "bytes 0-0/\(fullPayload.count)",
                        "Content-Length": "1",
                        "Accept-Ranges": "bytes",
                    ]
                )
            }
            let hit = rangeHitCount.withLock { c -> Int in
                c += 1
                return c
            }
            if hit == 1 && !rangeHdr.isEmpty {
                // First chunk Range request returns 429 Too Many Requests -> proxy must degrade to single-connection!
                return .text("Rate Limited", statusCode: 429)
            }
            if rangeHdr.hasPrefix("bytes="),
               let dash = rangeHdr.dropFirst(6).split(separator: "-", maxSplits: 1).first,
               let start = Int(dash)
            {
                let endPart = rangeHdr.dropFirst(6).split(separator: "-", maxSplits: 1).dropFirst().first
                let end = min(fullPayload.count - 1, endPart.flatMap { Int($0) } ?? (fullPayload.count - 1))
                let slice = fullPayload[start...end]
                return .data(
                    Data(slice),
                    statusCode: 206,
                    contentType: "video/mp4",
                    headers: [
                        "Content-Range": "bytes \(start)-\(end)/\(fullPayload.count)",
                        "Content-Length": "\(slice.count)",
                        "Accept-Ranges": "bytes",
                    ]
                )
            }
            return .data(
                fullPayload,
                statusCode: 200,
                contentType: "video/mp4",
                headers: ["Content-Length": "\(fullPayload.count)"]
            )
        }

        let upstreamCfg = URLSessionConfiguration.ephemeral
        upstreamCfg.protocolClasses = [V16MockURLProtocol.self]
        let proxy = NetdiskRangeProxyServer(
            workers: 6,
            chunkSize: 1024,
            memoryLimit: 64 * 1024,
            sessionConfiguration: upstreamCfg
        )
        defer { proxy.stop() }

        let reg = try await proxy.registerStream(
            url: quarkUrl,
            policy: quarkPolicy,
            originalFileName: "01_4K_1.mp4",
            driveKey: "quark"
        )
        let initialWorkers = await proxy.effectiveWorkers(forResourceId: reg.resourceId)
        XCTAssertEqual(initialWorkers, 2, "Quark stream must start capped at <= 2 workers")

        var clientReq = URLRequest(url: reg.proxyUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        clientReq.setValue("bytes=0-\(fullPayload.count - 1)", forHTTPHeaderField: "Range")
        let clientSession = URLSession(configuration: .ephemeral)
        defer { clientSession.invalidateAndCancel() }
        let (receivedData, receivedResp) = try await clientSession.marcoData(for: clientReq)
        let httpResp = try XCTUnwrap(receivedResp as? HTTPURLResponse)
        XCTAssertTrue([200, 206].contains(httpResp.statusCode))
        XCTAssertEqual(receivedData, fullPayload, "Degraded single-connection recovery must still deliver intact media bytes")

        let finalWorkers = await proxy.effectiveWorkers(forResourceId: reg.resourceId)
        let isDegraded = await proxy.isDegradedToSingleSequential(forResourceId: reg.resourceId)
        let metrics = await proxy.metricsSnapshot()
        XCTAssertEqual(finalWorkers, 1, "HTTP 429 must degrade resource concurrency to 1")
        XCTAssertTrue(isDegraded)
        XCTAssertGreaterThanOrEqual(metrics.singleConnectionDegradedCount, 1)
    }

    // MARK: 5. Task 5 — Dolby Vision .mp4 AVPlayer Routing & .mkv Profile 5 IPT-PQ-C2 Shader Math Precision

    func testDolbyVisionRoutingAndProfile5IptPqC2ShaderMathPrecision() {
        let hwPro = DeviceHardwareProfile(
            physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
            maxPotentialEdrHeadroom: 3.0,
            thermalState: .nominal,
            isLowPowerModeEnabled: false
        )

        // 5A. Apple-native containers (.mp4/.m4v/.mov/.m3u8) + netdisk proxy MP4 + EAC3/AC3/Atmos/FLAC/ALAC -> AVPlayer Tier 1!
        let kuaiyingDvMp4 = StreamFeatureProfile(
            url: "http://127.0.0.1:18888/proxy/res01/01_4K_1.mp4",
            episodeName: "01_4K_1.mp4 杜比视界 EAC3 Atmos",
            lineName: "夸克网盘",
            videoRemarks: "4K Dolby Vision Atmos"
        )
        let dvMp4Decision = StreamQualityAutoRouter.route(stream: kuaiyingDvMp4, hardware: hwPro, mpvAvailable: true)
        XCTAssertEqual(dvMp4Decision.tier, .avPlayerHardware, "Netdisk 01_4K_1.mp4 Dolby Vision + Atmos must route to native AVPlayer EDR")
        XCTAssertEqual(dvMp4Decision.engineMode, .avplayer)

        for nativeAudio in ["EAC3 5.1", "AC3", "Dolby Atmos", "FLAC 24bit", "ALAC"] {
            let decision = StreamQualityAutoRouter.route(
                stream: StreamFeatureProfile(url: "https://cdn.v16.test/vod/movie.mp4", episodeName: nativeAudio),
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .avPlayerHardware, "\(nativeAudio) in .mp4 must stay on Tier 1 AVPlayer")
        }

        // 5B. .mkv Dolby Vision (e.g. 04_4K_1.mkv) & non-Apple codecs (DTS / TrueHD / MLP / APE / WavPack) -> Tier 3 mpvMetalHardware
        let kuaiyingDvMkv = StreamFeatureProfile(
            url: "http://127.0.0.1:18888/proxy/res04/04_4K_1.mkv",
            episodeName: "04_4K_1.mkv 杜比视界",
            lineName: "夸克网盘",
            containerHint: "mkv"
        )
        let dvMkvDecision = StreamQualityAutoRouter.route(stream: kuaiyingDvMkv, hardware: hwPro, mpvAvailable: true)
        XCTAssertEqual(dvMkvDecision.tier, .mpvMetalHardware, "04_4K_1.mkv must route to Tier 3 libmpv Metal")

        for mpvOnlyAudio in ["DTS-HD MA", "DTS:X", "TrueHD 7.1", "MLP", "APE", "WavPack"] {
            let decision = StreamQualityAutoRouter.route(
                stream: StreamFeatureProfile(url: "https://cdn.v16.test/vod/movie.mp4", episodeName: mpvOnlyAudio),
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .mpvMetalHardware, "\(mpvOnlyAudio) must route to Tier 3 mpvMetalHardware")
        }

        // 5C. DolbyVisionProfile5ColorMath mathematical precision (matching marcoMpvFragment 1:1)
        // Step 1: Exact Rec.2020-NCL round-trip
        let sampleIpt = DolbyVisionProfile5ColorMath.IPT(i: 0.52, ct: -0.04, cp: 0.06)
        let encodedBt2020 = DolbyVisionProfile5ColorMath.encodeBt2020RgbFromIpt(sampleIpt)
        let recoveredIpt = DolbyVisionProfile5ColorMath.recoverIptFromBt2020Rgb(
            encodedBt2020,
            colorLevels: .full,
            gammaMode: .linear
        )
        XCTAssertEqual(recoveredIpt.i, sampleIpt.i, accuracy: 1e-6)
        XCTAssertEqual(recoveredIpt.ct, sampleIpt.ct, accuracy: 1e-6)
        XCTAssertEqual(recoveredIpt.cp, sampleIpt.cp, accuracy: 1e-6)

        // Step 2: Official Dolby IPT-PQ-C2 -> LMS' matrix precision
        let lmsPq = DolbyVisionProfile5ColorMath.iptPqC2ToLmsPq(
            DolbyVisionProfile5ColorMath.IPT(i: 0.5, ct: 0.1, cp: -0.05)
        )
        XCTAssertEqual(lmsPq.l, 0.5 + 0.0097569 - 0.0102613, accuracy: 1e-9)
        XCTAssertEqual(lmsPq.m, 0.5 - 0.0113880 - 0.00666085, accuracy: 1e-9)
        XCTAssertEqual(lmsPq.s, 0.5 + 0.0032615 + 0.0338445, accuracy: 1e-9)

        // Step 3: ST.2084 PQ EOTF / OETF round-trip & 203-nit SDR reference white (~0.580688)
        let refWhitePq = DolbyVisionProfile5ColorMath.pqOetf(203.0 / 10_000.0)
        XCTAssertEqual(refWhitePq, 0.580688, accuracy: 1e-4)
        XCTAssertEqual(DolbyVisionProfile5ColorMath.pqEotf(refWhitePq), 203.0 / 10_000.0, accuracy: 1e-6)

        // Step 4 & 5: Neutral gray-axis preservation (< 1e-3 across all intensities, gamuts, and gamma modes)
        for gamut in [DolbyVisionProfile5ColorMath.OutputGamut.displayP3, .rec709] {
            for gammaMode in [DolbyVisionProfile5ColorMath.InputGammaMode.linear, .srgbInverse, .pqInverse] {
                for level in [0.20, 0.40, 0.50, 0.65, 0.80] {
                    let grayOut = DolbyVisionProfile5ColorMath.reconstructFromRaGlRgb(
                        DolbyVisionProfile5ColorMath.RGB(r: level, g: level, b: level),
                        colorLevels: .full,
                        outputGamut: gamut,
                        edrHeadroom: 2.0,
                        gammaMode: gammaMode
                    )
                    XCTAssertEqual(grayOut.r, grayOut.g, accuracy: 1e-3, "Gray axis drift R!=G for gamut=\(gamut) gamma=\(gammaMode) I=\(level)")
                    XCTAssertEqual(grayOut.g, grayOut.b, accuracy: 1e-3, "Gray axis drift G!=B for gamut=\(gamut) gamma=\(gammaMode) I=\(level)")
                    XCTAssertGreaterThanOrEqual(grayOut.r, 0.0)
                    XCTAssertLessThanOrEqual(grayOut.r, 1.0)
                }
            }
        }

        // DV5 magenta/purple skin-tone reconstruction (P=+0.0645, T=+0.0779 looks purple in Rec.2020)
        // produces natural warm skin (R > G > B, in [0, 1]), and green-tinted sky restores to blue (B > G > R)
        let purpleSkinInput = DolbyVisionProfile5ColorMath.encodeBt2020RgbFromIpt(
            DolbyVisionProfile5ColorMath.IPT(i: 0.4454, ct: 0.0645, cp: 0.0779)
        )
        XCTAssertGreaterThan(purpleSkinInput.r, purpleSkinInput.g, "Unconverted DV5 skin looks magenta/purple (R > G)")
        XCTAssertGreaterThan(purpleSkinInput.b, purpleSkinInput.g, "Unconverted DV5 skin looks magenta/purple (B > G)")
        let warmSkinP3 = DolbyVisionProfile5ColorMath.reconstructFromRaGlRgb(
            purpleSkinInput,
            colorLevels: .full,
            outputGamut: .displayP3,
            edrHeadroom: 2.0,
            gammaMode: .linear
        )
        XCTAssertGreaterThan(warmSkinP3.r, warmSkinP3.g, "Restored DV5 skin tone must be warm (R > G), got \(warmSkinP3)")
        XCTAssertGreaterThan(warmSkinP3.g, warmSkinP3.b, "Restored DV5 skin tone must not invert purple/blue (G > B), got \(warmSkinP3)")
        XCTAssertLessThanOrEqual(warmSkinP3.r, 1.0)
        XCTAssertGreaterThanOrEqual(warmSkinP3.b, 0.0)

        let greenSkyInput = DolbyVisionProfile5ColorMath.encodeBt2020RgbFromIpt(
            DolbyVisionProfile5ColorMath.IPT(i: 0.3427, ct: -0.1669, cp: -0.2718)
        )
        XCTAssertGreaterThan(greenSkyInput.g, greenSkyInput.b, "Unconverted DV5 blue sky looks green (G > B)")
        let blueSkyP3 = DolbyVisionProfile5ColorMath.reconstructFromRaGlRgb(
            greenSkyInput,
            colorLevels: .full,
            outputGamut: .displayP3,
            edrHeadroom: 2.0,
            gammaMode: .linear
        )
        XCTAssertGreaterThan(blueSkyP3.b, blueSkyP3.g, "Restored DV5 blue sky must recover blue (B > G), got \(blueSkyP3)")
        XCTAssertGreaterThan(blueSkyP3.b, blueSkyP3.r, "Restored DV5 blue sky must recover blue (B > R), got \(blueSkyP3)")

        // Smooth highlight knee roll-off monotonicity without clipping/NaN
        let midPeak = DolbyVisionProfile5ColorMath.reconstructFromIpt(
            DolbyVisionProfile5ColorMath.IPT(i: 0.60, ct: 0.0, cp: 0.0),
            outputGamut: .displayP3,
            edrHeadroom: 2.0
        )
        let highPeak = DolbyVisionProfile5ColorMath.reconstructFromIpt(
            DolbyVisionProfile5ColorMath.IPT(i: 0.85, ct: 0.0, cp: 0.0),
            outputGamut: .displayP3,
            edrHeadroom: 2.0
        )
        XCTAssertGreaterThan(highPeak.r, midPeak.r, "Highlight knee roll-off must remain monotonically increasing")
        XCTAssertLessThanOrEqual(highPeak.r, 1.0)
        XCTAssertTrue(highPeak.r.isFinite && highPeak.g.isFinite && highPeak.b.isFinite)
    }

    // MARK: 6. CatVodSpiderios .js.md5 / index.js / index.config.js Full-Chain Compatibility

    func testCatVodSpideriosThreeEntryModesMd5FormatsCompanionConfigAndImageProxy() async throws {
        // 6A. All 4 MD5 digest formats + tamper rejection with exact Chinese message
        let sampleDigest = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
        XCTAssertEqual(ChecksumSource.parseMd5Digest(sampleDigest), sampleDigest)
        XCTAssertEqual(ChecksumSource.parseMd5Digest("  \(sampleDigest.uppercased())  index.js\n"), sampleDigest)
        XCTAssertEqual(ChecksumSource.parseMd5Digest("\(sampleDigest) *index.js"), sampleDigest)
        XCTAssertEqual(ChecksumSource.parseMd5Digest("MD5 (index.js) = \(sampleDigest.uppercased())"), sampleDigest)
        XCTAssertEqual(ChecksumSource.parseMd5Digest(#"{"md5": "\#(sampleDigest.uppercased())", "file": "index.js"}"#), sampleDigest)
        XCTAssertNil(ChecksumSource.parseMd5Digest("<html>404</html>"))
        XCTAssertNil(ChecksumSource.parseMd5Digest("not-a-digest"))

        XCTAssertEqual(ChecksumSource.classifyEntryUrl("https://cat.v16.test/cat/index.js.md5"), .md5Checksum)
        XCTAssertEqual(ChecksumSource.classifyEntryUrl("https://cat.v16.test/cat/index.js"), .scriptBundleOrFile)
        XCTAssertEqual(ChecksumSource.classifyEntryUrl("https://cat.v16.test/cat/index.config.js"), .companionConfig)
        XCTAssertEqual(ChecksumSource.classifyEntryUrl("https://cat.v16.test/cat/tvbox.json"), .standard)

        // Basic Auth userinfo preserved when deriving sibling URLs
        func makeAuthUrl(path: String, query: String? = nil) throws -> String {
            var comps = URLComponents()
            comps.scheme = "https"
            comps.user = "alice"
            comps.password = "secret"
            comps.host = "cat.v16.test"
            comps.path = path
            comps.query = query
            return try XCTUnwrap(comps.string)
        }
        let authMd5Url = try makeAuthUrl(path: "/cat/index.js.md5", query: "v=2")
        XCTAssertEqual(
            ChecksumSource.deriveScriptUrlFromMd5(authMd5Url),
            try makeAuthUrl(path: "/cat/index.js", query: "v=2")
        )
        XCTAssertEqual(
            ChecksumSource.deriveCompanionConfigUrl(from: authMd5Url),
            try makeAuthUrl(path: "/cat/index.config.js")
        )
        XCTAssertEqual(
            ChecksumSource.deriveCompanionBundleCandidates(fromConfigUrl: try makeAuthUrl(path: "/cat/index.config.js")),
            [
                try makeAuthUrl(path: "/cat/index.js.md5"),
                try makeAuthUrl(path: "/cat/index.js"),
            ]
        )

        // 6B. CatVodSpiderios detection (has catServerFactory WITHOUT catDartServerPort, plus CatVodSpider+/full-config)
        let padding66Mb = String(repeating: " ", count: 6_600_000)
        let catVodBundleHeader = """
        // CatVodSpiderios mock bundle without catDartServerPort
        function Ott(e = { defaultAlist: true }) { return global.catServerFactory(() => {}); }
        module.exports = { start: Ott, stop: async () => {} };
        """
        let catVodBundleCode = catVodBundleHeader + "\n/*" + padding66Mb + "*/\n"
        let catVodBundleData = Data(catVodBundleCode.utf8)
        XCTAssertGreaterThan(catVodBundleData.count, ChecksumSource.maxStandaloneScriptBytes)
        XCTAssertLessThan(catVodBundleData.count, ChecksumSource.maxBundleBytes)
        XCTAssertTrue(CatpawSourceHost.isBundle(catVodBundleCode), "CatVodSpiderios without catDartServerPort must be detected as CatPaw bundle")
        XCTAssertTrue(
            CatpawSourceHost.isBundle("const CatVodSpider = {}; app.get('/full-config', fn); exports.start = () => {};"),
            "CatVodSpider + /full-config bundle must be detected"
        )

        let companionConfigCode = """
        module.exports = {
          video: { sites: [] },
          pan: { quark: { cookie: '' } },
          music: { sites: [] }
        };
        """
        XCTAssertTrue(ChecksumSource.looksLikeCompanionConfigScript(companionConfigCode))
        XCTAssertFalse(ChecksumSource.looksLikeCompanionConfigScript("module.exports = { homeContent() { return '{}'; } };"))

        let standaloneScriptCode = """
        // Standalone non-bundle JS spider
        function init(ext) {}
        function home(filter) { return JSON.stringify({ class: [], list: [] }); }
        module.exports = { init, home };
        """
        let standaloneScriptData = Data(standaloneScriptCode.utf8)
        let standaloneScriptMd5 = CatpawSourceHost.md5Hex(standaloneScriptData)
        XCTAssertFalse(CatpawSourceHost.isBundle(standaloneScriptCode))

        // Verify exact Chinese error on MD5 mismatch
        do {
            try ChecksumSource.verifyMd5(data: standaloneScriptData, expectedHex: String(repeating: "0", count: 32))
            XCTFail("Expected MD5 mismatch error")
        } catch MarcoError.invalidFormat(let message) {
            XCTAssertEqual(message, "脚本 MD5 校验不一致，请稍后重试")
        }

        // 6C. Full 9-key CatVodSpiderios pan.* credential schema in NetdiskCredentialSyncBridge
        let storage = try makeTempStorage(name: "v16_catvod_storage")
        try storage.setNetdiskCredential("__pus=q1_valid_token_01; __puus=q2_valid_token_01", for: .quark)
        try storage.setNetdiskCredential(#"{"cookie":"__pus=u1_valid_token_01; __puus=u2_valid_token_01","token":"uc_tok_valid_0001","refreshToken":"uc_rt_valid_0001","ut":"uc_ut_valid_0001"}"#, for: .uc)
        try storage.setNetdiskCredential("BDUSS=bd_secret_valid_0001; STOKEN=st1_valid_0001", for: .baidu)
        try storage.setNetdiskCredential("UID=115_u_valid_01; CID=115_c_valid_01; SEID=115_s_valid_01", for: .drive115)
        try storage.setNetdiskCredential("auth_123_secret_v16_token_01", for: .pan123)
        try storage.setNetdiskCredential("COOKIE_LOGIN_USER=ty189_valid_session_01", for: .tianyi)
        try storage.setNetdiskCredential("session_139_val_v16_token_01", for: .yidong)
        try storage.setNetdiskCredential("gy_token_val_v16_token_01", for: .guangya)
        try storage.setNetdiskCredential("xl_thunder_cfg_v16_token_01", for: .xunlei)

        let combinedCfg = NetdiskCredentialSyncBridge.buildCombinedConfigObject(isPrivate: false, storage: storage)
        let panObj = try XCTUnwrap(combinedCfg["pan"] as? [String: [String: String]])
        XCTAssertFalse((panObj["quark"]?["cookie"] ?? "").isEmpty)
        XCTAssertEqual(panObj["uc"]?["token"], "uc_tok_valid_0001")
        XCTAssertEqual(panObj["uc"]?["refreshToken"], "uc_rt_valid_0001")
        XCTAssertEqual(panObj["uc"]?["ut"], "uc_ut_valid_0001")
        XCTAssertFalse((panObj["baidu"]?["cookie"] ?? "").isEmpty)
        XCTAssertFalse((panObj["pan115"]?["cookie"] ?? "").isEmpty)
        XCTAssertEqual(panObj["pan123"]?["auth"], "auth_123_secret_v16_token_01")
        XCTAssertFalse((panObj["pan189"]?["cookie"] ?? "").isEmpty)
        XCTAssertEqual(panObj["new139"]?["session"], "session_139_val_v16_token_01")
        XCTAssertEqual(panObj["guangya"]?["token"], "gy_token_val_v16_token_01")
        XCTAssertEqual(panObj["thunder"]?["config"], "xl_thunder_cfg_v16_token_01")

        // 6D. Durable catpaw://<hash> rewrite & /imageProxy unwrap + local proxy URL resolution
        let bundleHash = CatpawSourceHost.sha256Hex(catVodBundleData)
        let bundleMd5 = CatpawSourceHost.md5Hex(catVodBundleData)
        let activeSecret = String(repeating: "e", count: 64)
        let activeBase = "http://127.0.0.1:19517/\(activeSecret)"
        let rawLoopbackPayload = """
        {"list":[{"vod_pic":"\(activeBase)/\(bundleHash)/imageProxy?url=https%3A%2F%2Fimg1.doubanio.com%2Fview%2Fphoto%2Fs_ratio_poster%2Fpublic%2Fp2886.jpg","local":"http://127.0.0.1:9978/file/token.json"}]}
        """
        let durableRewritten = CatpawSourceHost.rewriteLoopbackToDurableCatpaw(rawLoopbackPayload, fallbackHash: bundleHash)
        XCTAssertTrue(durableRewritten.contains("catpaw://\(bundleHash)/imageProxy?url="))
        XCTAssertTrue(durableRewritten.contains("http://127.0.0.1:9978/file/token.json"), "Virtual :9978/file/ URL must stay untouched")

        let proxyImgUrl = "catpaw://\(bundleHash)/imageProxy?url=https%3A%2F%2Fimg1.doubanio.com%2Fview%2Fphoto%2Fl%2Fpublic%2Fp9988.jpg&headers=%7B%22Referer%22%3A%22https%3A%2F%2Fmovie.douban.com%2F%22%7D"
        let unwrappedImg = try XCTUnwrap(CatpawSourceHost.unwrapImageProxyUrl(proxyImgUrl))
        XCTAssertEqual(unwrappedImg.url, "https://img1.doubanio.com/view/photo/l/public/p9988.jpg")
        XCTAssertEqual(unwrappedImg.headers["Referer"], "https://movie.douban.com/")

        let resolvedImgProxy = CatpawSourceHost.resolveLocalProxyUrlSync(
            proxyImgUrl,
            activeBaseUrl: try XCTUnwrap(URL(string: activeBase))
        )
        XCTAssertEqual(
            resolvedImgProxy,
            "\(activeBase)/\(bundleHash)/imageProxy?url=https%3A%2F%2Fimg1.doubanio.com%2Fview%2Fphoto%2Fl%2Fpublic%2Fp9988.jpg&headers=%7B%22Referer%22%3A%22https%3A%2F%2Fmovie.douban.com%2F%22%7D"
        )
        let resolvedLrcProxy = CatpawSourceHost.resolveLocalProxyUrlSync(
            "catpaw://\(bundleHash)/lrcproxy/song42",
            activeBaseUrl: try XCTUnwrap(URL(string: activeBase))
        )
        XCTAssertEqual(resolvedLrcProxy, "\(activeBase)/\(bundleHash)/lrcproxy/song42")

        // 6E. End-to-end 3 entry modes (302-redirected .js.md5, direct index.js, direct index.config.js)
        //     + standalone non-bundle .js.md5 + self-healing recovery from .js.md5 subscription URL
        let catpawRoot = tempRoot.appendingPathComponent("MarcoMovie/catpaw_v16_catvod", isDirectory: true)
        let transport = V16MockCatpawTransport(port: 19517, secret: activeSecret)
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let host = CatpawSourceHost(
            transport: transport,
            rootDirectory: catpawRoot,
            session: session
        )
        let cmsClient = CmsClient(
            timeoutSeconds: 8,
            session: session,
            catpawHost: host,
            latencyTracker: SiteLatencyTracker()
        )
        defer { cmsClient.clearDetailCaches() }

        let sawRedirectTargetScript = V16LockedBox<Bool>(false)
        let sawCompanionProbe = V16LockedBox<Bool>(false)

        V16MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("bad url", statusCode: 400) }
            let hostStr = url.host?.lowercased() ?? ""

            if hostStr == "cat.v16.test" {
                // 302 redirect on entry .js.md5
                if url.path == "/short/index.js.md5" {
                    return .text("", statusCode: 302, headers: ["Location": "https://cat.v16.test/realcat/index.js.md5"])
                }
                if url.path == "/realcat/index.js.md5" {
                    return .text("MD5 (index.js) = \(bundleMd5)\n")
                }
                if url.path == "/realcat/index.js" {
                    sawRedirectTargetScript.withLock { $0 = true }
                    return .data(catVodBundleData, statusCode: 200, contentType: "application/javascript")
                }
                if url.path == "/realcat/index.config.js" {
                    sawCompanionProbe.withLock { $0 = true }
                    return .text(companionConfigCode, contentType: "application/javascript")
                }
                if url.path == "/standalone/rule.js.md5" {
                    return .text(#"{"md5":"\#(standaloneScriptMd5)"}"#)
                }
                if url.path == "/standalone/rule.js" {
                    return .data(standaloneScriptData, statusCode: 200, contentType: "application/javascript")
                }
            }

            if hostStr == "127.0.0.1" && url.port == transport.port {
                if url.path == "/\(activeSecret)/health" {
                    return .json(["ok": true])
                }
                if url.path == "/\(activeSecret)/\(bundleHash)/t4" {
                    return .json([
                        "sites": [
                            [
                                "key": "catvod_video",
                                "name": "影视主站",
                                "type": 4,
                                "api": "\(activeBase)/\(bundleHash)/api/spider/video/1",
                            ],
                            [
                                "key": "catvod_pan",
                                "name": "网盘聚合",
                                "type": 4,
                                "api": "\(activeBase)/\(bundleHash)/api/spider/pan/1",
                            ],
                        ],
                    ])
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        // Mode 1: 302-redirected .js.md5 -> 6.6MB CatVodSpiderios bundle + companion index.config.cjs
        let fromMd5 = try await cmsClient.fetchConfig(
            from: "https://cat.v16.test/short/index.js.md5",
            subscriptionId: "sub_catvod_md5",
            storage: storage
        )
        XCTAssertTrue(sawRedirectTargetScript.value, "302 redirect on .js.md5 must resolve sibling index.js in redirected directory")
        XCTAssertTrue(sawCompanionProbe.value, "installBundle must concurrently probe sibling index.config.js")
        XCTAssertEqual(fromMd5.config.sites.count, 2)
        XCTAssertEqual(fromMd5.config.sites[0].key, "paw_catvod_video")
        XCTAssertEqual(fromMd5.config.sites[0].api, "catpaw://\(bundleHash)/api/spider/video/1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.config.cjs").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("wexfnwconfig.json").path))
        // index.cjs SHA-256 must remain untouched by companion index.config.cjs
        let stagedBytes = try Data(contentsOf: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs"))
        XCTAssertEqual(CatpawSourceHost.sha256Hex(stagedBytes), bundleHash)

        // Mode 2: Direct index.js entry (with optional sibling .js.md5 validation)
        let fromDirectJs = try await cmsClient.fetchConfig(
            from: "https://cat.v16.test/realcat/index.js",
            subscriptionId: "sub_catvod_js",
            storage: storage
        )
        XCTAssertEqual(fromDirectJs.config.sites.count, 2)
        XCTAssertEqual(fromDirectJs.config.sites[1].api, "catpaw://\(bundleHash)/api/spider/pan/1")

        // Mode 3: Direct index.config.js entry -> discovers sibling index.js.md5/index.js & stages itself as index.config.cjs
        try? FileManager.default.removeItem(at: catpawRoot.appendingPathComponent("\(bundleHash)/index.config.cjs"))
        let fromConfigJs = try await cmsClient.fetchConfig(
            from: "https://cat.v16.test/realcat/index.config.js",
            subscriptionId: "sub_catvod_cfg",
            storage: storage
        )
        XCTAssertEqual(fromConfigJs.config.sites.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.config.cjs").path))

        // Non-bundle .js.md5 routes cleanly to standalone csp_LocalScript.js
        let fromStandaloneMd5 = try await cmsClient.fetchConfig(
            from: "https://cat.v16.test/standalone/rule.js.md5",
            subscriptionId: "sub_standalone_md5",
            storage: storage
        )
        XCTAssertEqual(fromStandaloneMd5.config.sites.count, 1)
        XCTAssertEqual(fromStandaloneMd5.config.sites[0].api, "csp_LocalScript.js")

        // Self-healing from .js.md5 subscription when local <hash>/index.cjs is deleted
        try FileManager.default.removeItem(at: catpawRoot.appendingPathComponent(bundleHash, isDirectory: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path))
        storage.saveSubscriptions([
            SubscriptionEntry(
                id: "sub_catvod_heal",
                name: "CatVod 主站",
                url: "https://cat.v16.test/realcat/index.js.md5",
                group: "默认",
                format: "json",
                isPrivate: false,
                enabled: true,
                rawContent: "",
                siteCount: 2,
                liveCount: 0,
                updatedAt: 1_700_000_100
            ),
        ])
        let healedHash = try await host.healMissingBundleIfNeeded(
            hash: bundleHash,
            subscriptionId: "sub_catvod_heal",
            storage: storage
        )
        XCTAssertEqual(healedHash, bundleHash)
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.cjs").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: catpawRoot.appendingPathComponent("\(bundleHash)/index.config.cjs").path))
    }
}
