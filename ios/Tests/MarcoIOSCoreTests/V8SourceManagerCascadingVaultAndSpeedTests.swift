// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V8 Source Management Batch Ops, DoH Happy-Eyeballs & HTTP Framing,
// QuickJS Single-Op Cancel, Python Sandbox Fingerprint Cache, Bing Domestic CDN & 680px Logo Fast-Path,
// TMDB Shared /images Cache & Strict Depot->Source->Line Scoping Tests

import Foundation
import Network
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

// MARK: - Isolated Offline Mocks & Helpers

private final class V8LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private enum V8MockOutcome: Sendable {
    case reply(statusCode: Int, headers: [String: String], body: Data, delaySeconds: TimeInterval)
    case fail(URLError.Code)
}

private final class V8MockURLProtocol: URLProtocol {
    private static let stateLock = NSLock()
    private static var requestHandler: (@Sendable (URLRequest) -> V8MockOutcome)?
    private static var capturedRequests: [URLRequest] = []

    static func setHandler(_ handler: (@Sendable (URLRequest) -> V8MockOutcome)?) {
        stateLock.lock()
        requestHandler = handler
        capturedRequests.removeAll()
        stateLock.unlock()
    }

    static func reset() {
        setHandler(nil)
    }

    static func allRequests() -> [URLRequest] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return capturedRequests
    }

    private let cancelledBox = V8LockedBox<Bool>(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        V8MockURLProtocol.stateLock.lock()
        V8MockURLProtocol.capturedRequests.append(request)
        let handler = V8MockURLProtocol.requestHandler
        V8MockURLProtocol.stateLock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let outcome = handler?(request) ?? .reply(statusCode: 404, headers: [:], body: Data(), delaySeconds: 0)
        switch outcome {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .reply(let statusCode, let headers, let body, let delaySeconds):
            let deliver = { [weak self] in
                guard let self = self, !self.cancelledBox.value else { return }
                guard let httpResp = HTTPURLResponse(
                    url: url,
                    statusCode: statusCode,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                ) else {
                    self.client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                    return
                }
                self.client?.urlProtocol(self, didReceive: httpResp, cacheStoragePolicy: .notAllowed)
                if !body.isEmpty {
                    self.client?.urlProtocol(self, didLoad: body)
                }
                self.client?.urlProtocolDidFinishLoading(self)
            }
            if delaySeconds > 0 {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + delaySeconds,
                    execute: deliver
                )
            } else {
                deliver()
            }
        }
    }

    override func stopLoading() {
        cancelledBox.value = true
    }
}

/// Local loopback TCP server that sends a complete HTTP/1.1 response and intentionally
/// keeps the TCP socket open WITHOUT sending FIN to verify immediate HTTP frame completion.
private final class V8KeepAliveLoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.pilipala.marcomovie.v8.keepalive.server")
    private let responseProvider: @Sendable (String) -> Data
    private let lock = NSLock()
    private var openConnections: [NWConnection] = []
    public private(set) var port: UInt16 = 0

    init(responseProvider: @escaping @Sendable (String) -> Data) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        self.listener = try NWListener(using: params, on: .any)
        self.responseProvider = responseProvider
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let once = V8LockedBox<Bool>(false)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    let boundPort = self.listener.port?.rawValue ?? 0
                    self.port = boundPort
                    let claimed = once.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    if claimed {
                        continuation.resume(returning: boundPort)
                    }
                case .failed(let err):
                    let claimed = once.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    if claimed {
                        continuation.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            listener.start(queue: queue)
        }
    }

    private func handleConnection(_ conn: NWConnection) {
        lock.lock()
        openConnections.append(conn)
        lock.unlock()

        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self = self else { return }
            let reqText = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let payload = self.responseProvider(reqText)
            // Send HTTP response and intentionally do NOT close socket (no TCP FIN)
            conn.send(content: payload, completion: .contentProcessed { _ in })
        }
    }

    func stop() {
        listener.cancel()
        lock.lock()
        let conns = openConnections
        openConnections.removeAll()
        lock.unlock()
        for c in conns {
            c.cancel()
        }
    }
}

// MARK: - V8 Regression Test Suite

final class V8SourceManagerCascadingVaultAndSpeedTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV8Tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        V8MockURLProtocol.reset()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        if let dir = tempRoot {
            try? FileManager.default.removeItem(at: dir)
        }
        super.tearDown()
    }

    private func makeIsolatedStorage(name: String) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suiteName = "com.pilipala.marcoMovie.v8test.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        return IOSStorageManager(
            storageDirectory: dir,
            keychain: InMemoryKeychainStore(),
            defaults: defaults
        )
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V8MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 12
        return URLSession(configuration: cfg)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeSyntheticRgbaPng(
        width: Int,
        height: Int,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)]
    ) throws -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        for rect in opaqueRects {
            let x0 = max(0, rect.x)
            let y0 = max(0, rect.y)
            let x1 = min(width, rect.x + rect.w)
            let y1 = min(height, rect.y + rect.h)
            for y in y0..<y1 {
                let row = y * bytesPerRow
                for x in x0..<x1 {
                    let offset = row + x * 4
                    pixels[offset] = 255
                    pixels[offset + 1] = 255
                    pixels[offset + 2] = 255
                    pixels[offset + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              )
        else {
            throw NSError(domain: "V8Tests", code: 1)
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil) else {
            throw NSError(domain: "V8Tests", code: 2)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "V8Tests", code: 3)
        }
        return out as Data
    }
    #endif

    // MARK: - 1. Source Manager Multi-Select Batch Enable / Disable / Delete & Restore

    func testSourceManagerBatchEnableDisableDeleteAndRestore() throws {
        let storage = makeIsolatedStorage(name: "batch_source_mgr")
        let rawConfig = """
        {
          "sites": [
            { "key": "site_alpha", "name": "极速片源 A", "type": 1, "api": "https://alpha.marco.test/api.php/provide/vod/", "searchable": 1 },
            { "key": "site_beta",  "name": "高清片源 B", "type": 1, "api": "https://beta.marco.test/api.php/provide/vod/", "searchable": 1 },
            { "key": "site_gamma", "name": "蓝光片源 C", "type": 1, "api": "https://gamma.marco.test/api.php/provide/vod/", "searchable": 1 }
          ]
        }
        """
        _ = try storage.upsertSubscription(
            name: "测试主仓",
            url: "https://sub.marco.test/main.json",
            rawContent: rawConfig,
            group: "主力分组"
        )

        let initialSites = storage.mergedConfig().sites
        XCTAssertEqual(initialSites.count, 3)
        let alpha = try XCTUnwrap(initialSites.first(where: { $0.rawKey == "site_alpha" }))
        let beta = try XCTUnwrap(initialSites.first(where: { $0.rawKey == "site_beta" }))
        let gamma = try XCTUnwrap(initialSites.first(where: { $0.rawKey == "site_gamma" }))

        // Pin alpha & beta first
        storage.savePickerSiteOrder([beta.key, alpha.key])
        XCTAssertEqual(storage.mergedConfig().sites.first?.key, beta.key)

        // Batch disable alpha + beta while preserving metadata (name/group/isPrivate)
        var overrides = storage.siteOverrides()
        for site in [alpha, beta] {
            var ov = overrides[site.key] ?? SiteOverride()
            ov.hidden = true
            ov.name = site.name
            ov.group = site.group
            ov.isPrivate = site.isEffectivelyPrivate
            overrides[site.key] = ov
        }
        storage.saveSiteOverrides(overrides)

        let afterDisable = storage.mergedConfig().sites
        XCTAssertEqual(afterDisable.map(\.rawKey), ["site_gamma"])
        XCTAssertEqual(storage.siteOverrides()[alpha.key]?.name, "极速片源 A")
        XCTAssertEqual(storage.siteOverrides()[beta.key]?.group, "主力分组")

        // Batch re-enable alpha only
        var reenabledOverrides = storage.siteOverrides()
        if var ov = reenabledOverrides[alpha.key] {
            ov.hidden = nil
            ov.name = nil
            ov.group = nil
            ov.isPrivate = nil
            if ov.isEmpty {
                reenabledOverrides.removeValue(forKey: alpha.key)
            } else {
                reenabledOverrides[alpha.key] = ov
            }
        }
        storage.saveSiteOverrides(reenabledOverrides)

        let afterReenable = storage.mergedConfig().sites
        XCTAssertEqual(Set(afterReenable.map(\.rawKey)), Set(["site_alpha", "site_gamma"]))

        // Batch delete beta + gamma persisting full sitePickerIdentities and cleaning overrides/order
        let toDeleteIdentities = Set(
            IOSStorageManager.sitePickerIdentities(for: beta)
                + IOSStorageManager.sitePickerIdentities(for: gamma)
        )
        storage.savePickerRemovedSites(Array(toDeleteIdentities))

        var cleanedOverrides = storage.siteOverrides()
        for id in toDeleteIdentities {
            cleanedOverrides.removeValue(forKey: id)
        }
        storage.saveSiteOverrides(cleanedOverrides)

        let cleanedOrder = storage.pickerSiteOrder().filter { !toDeleteIdentities.contains($0) }
        storage.savePickerSiteOrder(cleanedOrder)

        let afterDelete = storage.mergedConfig().sites
        XCTAssertEqual(afterDelete.map(\.rawKey), ["site_alpha"])
        XCTAssertFalse(storage.pickerRemovedSites().isEmpty)
        XCTAssertNil(storage.siteOverrides()[beta.key])
        XCTAssertFalse(storage.pickerSiteOrder().contains(beta.key))

        // Restore all deleted sites
        storage.savePickerRemovedSites([])
        let afterRestore = storage.mergedConfig().sites
        XCTAssertEqual(Set(afterRestore.map(\.rawKey)), Set(["site_alpha", "site_beta", "site_gamma"]))
    }

    // MARK: - 2. ResilientHttpClient DNS Classification, DoH 1.5s Cap, Happy-Eyeballs & Immediate HTTP Framing

    func testDohResolverTimeoutCapHappyEyeballsAndImmediateHttpFraming() async throws {
        // 2A. ResilientHttpClient.isDnsResolutionError excludes NSURLErrorCannotConnectToHost
        XCTAssertFalse(
            ResilientHttpClient.isDnsResolutionError(URLError(.cannotConnectToHost)),
            "NSURLErrorCannotConnectToHost must NOT trigger DoH fallback"
        )
        XCTAssertTrue(ResilientHttpClient.isDnsResolutionError(URLError(.cannotFindHost)))
        XCTAssertTrue(ResilientHttpClient.isDnsResolutionError(URLError(.dnsLookupFailed)))

        // 2B. DohResolver.resolveViaDohOnly total elapsed time strictly capped <= 1.5s even with stalled secondary
        let domestic = DohResolver.DohProvider(
            endpoint: "https://domestic-doh.marco.test/resolve",
            bootstrapIp: "223.5.5.5",
            isDomestic: true
        )
        let overseasBlocked = DohResolver.DohProvider(
            endpoint: "https://overseas-doh.marco.test/dns-query",
            bootstrapIp: "1.1.1.1",
            isDomestic: false
        )
        let resolver = DohResolver(
            systemLookup: { _ in [] },
            dohQuery: { url, _ in
                if url.host == "domestic-doh.marco.test" {
                    try await Task.sleep(nanoseconds: 50_000_000)
                    throw MarcoError.networkFailure("domestic-empty")
                }
                // Simulate blocked overseas DoH hanging for 6 seconds
                try await Task.sleep(nanoseconds: 6_000_000_000)
                return Data()
            },
            providers: [domestic, overseasBlocked],
            lookupTimeoutSeconds: 0.5,
            queryTimeoutSeconds: 3.0
        )

        let capStart = Date()
        let emptyResult = await resolver.resolveViaDohOnly(host: "stalled-doh-check.cdn.org")
        let capElapsed = Date().timeIntervalSince(capStart)
        XCTAssertTrue(emptyResult.isEmpty)
        XCTAssertLessThan(
            capElapsed,
            2.2,
            "DohResolver.resolveViaDohOnly must cap total latency at ~1.5s (actual: \(capElapsed)s)"
        )

        // 2C. Pure HTTP/1.1 framing completeness checks (Content-Length + Chunked 0\r\n\r\n + HEAD)
        XCTAssertFalse(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhi".utf8)))
        XCTAssertTrue(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello".utf8)))
        XCTAssertTrue(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nContent-Length: 999\r\n\r\n".utf8), isHead: true))
        XCTAssertTrue(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 204 No Content\r\n\r\n".utf8)))
        XCTAssertFalse(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n".utf8)))
        XCTAssertTrue(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n".utf8)))
        // Ensure literal "0\r\n\r\n" inside a chunk payload does NOT falsely terminate framing!
        XCTAssertFalse(DohResolver.isHttp11ResponseComplete(Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n8\r\n0\r\n\r\nxxx\r\n".utf8)))

        // 2D. Live keep-alive loopback server (ZERO TCP FIN sent!) proves DirectSocketTransfer finishes immediately
        // on Content-Length and Chunked 0\r\n\r\n AND Happy-Eyeballs races past an unreachable first IP
        let server = try V8KeepAliveLoopbackServer { reqText in
            if reqText.contains("/chunked") {
                let raw = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: keep-alive\r\n\r\n5\r\nmarco\r\n0\r\n\r\n"
                return Data(raw.utf8)
            } else {
                let body = "{\"ok\":true}"
                let raw = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: keep-alive\r\n\r\n\(body)"
                return Data(raw.utf8)
            }
        }
        let port = try await server.start()
        defer { server.stop() }

        let liveResolver = DohResolver()

        // Content-Length keep-alive + Happy-Eyeballs racing past a non-listening first IP (192.0.2.1 RFC5737 TEST-NET)
        var clReq = URLRequest(url: URL(string: "http://loopback.marco.test:\(port)/cl")!)
        clReq.httpMethod = "GET"
        let clStart = Date()
        let (clData, clHttp) = try await liveResolver.fetchOverResolvedIp(
            request: clReq,
            ips: ["192.0.2.1", "127.0.0.1"],
            timeoutSeconds: 3.5
        )
        let clElapsed = Date().timeIntervalSince(clStart)
        XCTAssertEqual(clHttp.statusCode, 200)
        XCTAssertEqual(String(decoding: clData, as: UTF8.self), "{\"ok\":true}")
        XCTAssertLessThan(
            clElapsed,
            2.0,
            "Happy-Eyeballs + Content-Length immediate framing must return without waiting for TCP FIN (actual: \(clElapsed)s)"
        )

        // Chunked keep-alive immediate termination on 0\r\n\r\n
        var chReq = URLRequest(url: URL(string: "http://loopback.marco.test:\(port)/chunked")!)
        chReq.httpMethod = "GET"
        let chStart = Date()
        let (chData, chHttp) = try await liveResolver.fetchOverResolvedIp(
            request: chReq,
            ips: ["127.0.0.1"],
            timeoutSeconds: 3.5
        )
        let chElapsed = Date().timeIntervalSince(chStart)
        XCTAssertEqual(chHttp.statusCode, 200)
        XCTAssertEqual(String(decoding: chData, as: UTF8.self), "marco")
        XCTAssertLessThan(
            chElapsed,
            1.5,
            "Chunked 0\\r\\n\\r\\n framing must complete immediately without waiting for TCP FIN (actual: \(chElapsed)s)"
        )
    }

    // MARK: - 3. QuickJSBridge Per-Operation Cancel (Zero Host Poisoning) & CmsClient Defaults

    func testQuickJSBridgePerOperationCancelDoesNotPoisonHost() async throws {
        let bridge = try QuickJSBridge(memoryLimitBytes: 16 * 1024 * 1024)
        defer { bridge.close() }

        // Start an infinite loop via async non-blocking evaluateAsync and cancel ONLY this operation
        let cancelStart = Date()
        let loopTask = Task<String, Error> {
            try await bridge.evaluateAsync("while (true) {}", filename: "<v8_loop>", timeoutSeconds: 8.0)
        }
        try await Task.sleep(nanoseconds: 120_000_000)
        loopTask.cancel()

        do {
            _ = try await loopTask.value
            XCTFail("Cancelled QuickJS infinite loop must throw")
        } catch {
            // Expected cancellation / abort error
        }
        let cancelElapsed = Date().timeIntervalSince(cancelStart)
        XCTAssertLessThan(
            cancelElapsed,
            1.5,
            "QuickJSBridge per-operation cancellation must interrupt promptly (actual: \(cancelElapsed)s)"
        )

        // Subsequent operation on the EXACT SAME QuickJSBridge instance MUST still succeed cleanly!
        let nextResult = try await bridge.evaluateAsync("String(20 + 22)", filename: "<v8_recovery>", timeoutSeconds: 4.0)
        XCTAssertEqual(nextResult, "42", "Per-operation cancel must NOT poison cached QuickJSBridge")

        // Verify global function async invocation also works cleanly after cancellation
        _ = try await bridge.evaluateAsync("globalThis.__v8Add = function(a, b) { return String(a + b); };", timeoutSeconds: 4.0)
        let fnResult = try await bridge.callGlobalFunctionAsync("__v8Add", arguments: [19, 23], timeoutSeconds: 4.0)
        XCTAssertEqual(fnResult, "42")
    }

    // MARK: - 4. PythonSourceHost Credential Fingerprint Cache

    func testPythonSourceHostNetdiskSandboxFingerprintSkipsRedundantWrites() async throws {
        let storage = makeIsolatedStorage(name: "py_sandbox_fp")
        try storage.setNetdiskCredential("__pus=v8_quark_pus_alpha; __puus=v8_quark_puus_alpha", for: "quark")

        let host = PythonSourceHost()
        await host.syncNetdiskSandboxFiles(from: storage)

        let sandboxDir = try XCTUnwrap(PythonSourceHost.sandboxStateDirectory())
        let tokenFile = sandboxDir.appendingPathComponent("tokenm.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tokenFile.path))

        let firstAttrs = try FileManager.default.attributesOfItem(atPath: tokenFile.path)
        let firstMtime = try XCTUnwrap(firstAttrs[.modificationDate] as? Date)

        // Sleep slightly so any rewrite would visibly advance file modification timestamp
        try await Task.sleep(nanoseconds: 1_100_000_000)
        await host.syncNetdiskSandboxFiles(from: storage)
        let secondAttrs = try FileManager.default.attributesOfItem(atPath: tokenFile.path)
        let secondMtime = try XCTUnwrap(secondAttrs[.modificationDate] as? Date)
        XCTAssertEqual(
            firstMtime.timeIntervalSinceReferenceDate,
            secondMtime.timeIntervalSinceReferenceDate,
            accuracy: 0.001,
            "Unchanged netdisk credentials must skip disk rewrite in 0ms via fingerprint cache"
        )

        // Mutate credentials -> MUST rewrite sandbox file
        try storage.setNetdiskCredential("__pus=v8_quark_pus_beta; __puus=v8_quark_puus_beta", for: "quark")
        await host.syncNetdiskSandboxFiles(from: storage)
        let updatedText = try String(contentsOf: tokenFile, encoding: .utf8)
        XCTAssertTrue(updatedText.contains("v8_quark_pus_beta"))
    }

    // MARK: - 5. Bing Domestic CDN turl Extraction, 680px Downsampling, Dual-Key Alias & TMDB Shared /images

    func testBingDomesticTurl680pxDownsamplingDualKeyAliasAndTmdbSharedImages() async throws {
        // 5A. Bing domestic CDN `turl` extraction + high-res upgrade + spam rejection
        let bingHtml = """
        <a m="{&quot;murl&quot;:&quot;https://cdn.marco.test/edu_spam_logo.png&quot;,&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th?id=OIP.spamEdu&amp;pid=ImgRaw&quot;,&quot;t&quot;:&quot;星际教育培训有限公司 LOGO&quot;}"></a>
        <a m="{&quot;murl&quot;:&quot;https://cdn.marco.test/wandering_earth_clearlogo.png&quot;,&quot;turl&quot;:&quot;https://tse2-mm.cn.bing.net/th?id=OIP.wanderingEarthLogo&amp;pid=ImgRaw&quot;,&quot;t&quot;:&quot;流浪地球 电影 clearlogo 透明PNG&quot;,&quot;desc&quot;:&quot;科幻电影片名透明logo&quot;}"></a>
        """
        let candidates = StylizedTitleLogoService.parseBingTransparentLogoCandidates(
            html: bingHtml,
            targetTitle: "流浪地球"
        )
        XCTAssertGreaterThanOrEqual(candidates.count, 2)
        let firstCand = try XCTUnwrap(candidates.first)
        XCTAssertTrue(
            firstCand.contains("tse2-mm.cn.bing.net/th?") && firstCand.contains("w=1200"),
            "Domestic Bing CDN turl upgraded to w=1200 must lead candidates (got: \(firstCand))"
        )
        XCTAssertTrue(candidates.contains("https://cdn.marco.test/wandering_earth_clearlogo.png"))
        XCTAssertFalse(candidates.contains(where: { $0.contains("spam") }))

        #if canImport(CoreGraphics) && canImport(ImageIO)
        // 5B. TransparentLogoValidator 1280px ImageIO thumbnail downsampling fast-path on large 1600x480 PNG
        let largePng = try makeSyntheticRgbaPng(
            width: 1600,
            height: 480,
            opaqueRects: [(x: 200, y: 80, w: 1200, h: 320)]
        )
        let valStart = Date()
        let largeValidation = TransparentLogoValidator.validate(imageData: largePng, strict: true)
        let valElapsed = Date().timeIntervalSince(valStart)
        XCTAssertTrue(largeValidation.isValid, "Large 1600x480 transparent PNG must validate via 1280px downsample (reason: \(largeValidation.reason))")
        XCTAssertLessThanOrEqual(largeValidation.trimmedWidth, TransparentLogoValidator.validationMaxPixelSize, "Validation must operate on <= 1280px downsampled image")
        XCTAssertLessThan(valElapsed, 0.5)

        // 5C. StylizedTitleLogoService dual-key alias (year + yearless) across RAM and Disk
        let logoCacheDir = tempRoot.appendingPathComponent("V8DualKeyLogos", isDirectory: true)
        let logoService = StylizedTitleLogoService(cacheDirectory: logoCacheDir)
        let smallPng = try makeSyntheticRgbaPng(
            width: 400,
            height: 120,
            opaqueRects: [(x: 50, y: 20, w: 300, h: 80)]
        )
        V8MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .fail(.badURL) }
            if url.absoluteString.contains("dual_key_logo.png") {
                return .reply(statusCode: 200, headers: ["Content-Type": "image/png"], body: smallPng, delaySeconds: 0)
            }
            return .reply(statusCode: 404, headers: [:], body: Data(), delaySeconds: 0)
        }
        let session = makeMockSession()
        let videoWithYear = CmsVideo(
            id: "v8_dual_1",
            title: "沙丘2",
            year: "2024",
            logoUrl: "https://cdn.marco.test/dual_key_logo.png"
        )
        let resolved = await logoService.resolveLogo(for: videoWithYear, isPrivate: false, session: session)
        XCTAssertNotNil(resolved)
        XCTAssertNotNil(logoService.cachedLogo(title: "沙丘2", year: "2024"))
        XCTAssertNotNil(logoService.cachedLogo(title: "沙丘2", year: nil), "Dual-key alias must populate yearless RAM key")

        // Brand-new service instance reading ONLY from disk (no network allowed!) hits yearless disk alias!
        V8MockURLProtocol.setHandler { _ in .fail(.notConnectedToInternet) }
        let coldService = StylizedTitleLogoService(cacheDirectory: logoCacheDir)
        let videoWithoutYear = CmsVideo(id: "v8_dual_2", title: "沙丘2", year: "")
        let diskAliasHit = await coldService.resolveLogo(for: videoWithoutYear, isPrivate: false, session: session)
        XCTAssertNotNil(diskAliasHit, "Yearless lookup on cold service must hit dual-key disk cache without network")

        // 5D. TmdbNetworkCoordinator shares ONE /search/multi + ONE /images response across key-art & ClearLogo
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: "https://tmdb-api.marco.test", imageMirror: "https://tmdb-img.marco.test")

        let searchJson: [String: Any] = [
            "results": [
                ["id": 693134, "media_type": "movie", "title": "三体", "release_date": "2024-03-01", "popularity": 98.5],
            ],
        ]
        let imagesJson: [String: Any] = [
            "posters": [
                ["file_path": "/clean_textless_v8.jpg", "iso_639_1": NSNull(), "width": 2000, "height": 3000, "vote_average": 8.9, "vote_count": 50],
            ],
            "logos": [
                ["file_path": "/santi_zh_logo.png", "iso_639_1": "zh", "iso_3166_1": "CN", "width": 500, "height": 150, "aspect_ratio": 3.33, "vote_average": 9.2],
            ],
        ]
        let searchData = try JSONSerialization.data(withJSONObject: searchJson)
        let imagesData = try JSONSerialization.data(withJSONObject: imagesJson)

        let santiWordmarkPng: Data = try {
            #if canImport(CoreText)
            let w = 520
            let h = 180
            let cs = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            let ctx = try XCTUnwrap(
                CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bitmapInfo)
            )
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 104.0, nil)
            let fg = try XCTUnwrap(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 1.0]))
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
                NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fg,
                NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: 28.0),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "三体", attributes: attrs) as CFAttributedString)
            var asc: CGFloat = 0
            var desc: CGFloat = 0
            var lead: CGFloat = 0
            let lw = CGFloat(CTLineGetTypographicBounds(line, &asc, &desc, &lead))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: (CGFloat(w) - lw) * 0.5, y: (CGFloat(h) - (asc + desc)) * 0.5 + desc)
            CTLineDraw(line, ctx)
            let cg = try XCTUnwrap(ctx.makeImage())
            let mutable = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(mutable as CFMutableData, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, cg, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return mutable as Data
            #else
            return smallPng
            #endif
        }()

        V8MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .fail(.badURL) }
            if url.path.contains("/3/search/multi") {
                return .reply(statusCode: 200, headers: ["Content-Type": "application/json"], body: searchData, delaySeconds: 0)
            }
            if url.path.contains("/3/movie/693134/images") {
                return .reply(statusCode: 200, headers: ["Content-Type": "application/json"], body: imagesData, delaySeconds: 0)
            }
            if url.path.contains("/santi_zh_logo.png") {
                return .reply(statusCode: 200, headers: ["Content-Type": "image/png"], body: santiWordmarkPng, delaySeconds: 0)
            }
            return .reply(statusCode: 404, headers: [:], body: Data(), delaySeconds: 0)
        }

        let keyArtUrl = await TmdbNetworkCoordinator.shared.fetchTmdbCleanTextlessKeyArtUrl(
            title: "三体",
            year: "2024",
            preferPortrait: true,
            apiKey: "v8_test_key",
            session: session
        )
        XCTAssertEqual(keyArtUrl, "https://tmdb-img.marco.test/t/p/w1280/clean_textless_v8.jpg")

        let sharedLogoDir = tempRoot.appendingPathComponent("V8TmdbSharedLogos", isDirectory: true)
        let sharedLogoService = StylizedTitleLogoService(cacheDirectory: sharedLogoDir)
        let tmdbLogo = await sharedLogoService.resolveLogo(
            for: CmsVideo(id: "tmdb_v8_1", title: "三体", year: "2024"),
            tmdbApiKey: "v8_test_key",
            isPrivate: false,
            session: session
        )
        XCTAssertNotNil(tmdbLogo)
        let tmdbSearchHits = V8MockURLProtocol.allRequests().filter { $0.url?.path.contains("/3/search/multi") == true }
        let tmdbImageApiHits = V8MockURLProtocol.allRequests().filter { $0.url?.path.contains("/3/movie/693134/images") == true }
        XCTAssertEqual(tmdbSearchHits.count, 1, "Key-Art and ClearLogo must share ONE /3/search/multi call")
        XCTAssertEqual(tmdbImageApiHits.count, 1, "Key-Art and ClearLogo must share ONE /images call")

        // 5E. V25 3-strike policy: 1-2 consecutive TCP timeouts leave TMDB breaker closed; 3rd opens it
        let isolatedCoord = TmdbNetworkCoordinator(enablePathMonitor: false)
        V8MockURLProtocol.setHandler { _ in .fail(.timedOut) }
        for attempt in 1...TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            let failedData = await isolatedCoord.fetchApiData(
                urlString: "https://api.themoviedb.org/3/search/multi?api_key=k&query=test\(attempt)",
                session: session
            )
            XCTAssertNil(failedData)
            XCTAssertEqual(isolatedCoord.consecutiveFailureCount(for: .api), attempt)
            if attempt < TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
                XCTAssertFalse(
                    isolatedCoord.isCircuitOpen(for: .api),
                    "TCP timeout #\(attempt) must NOT prematurely open TMDB API circuit breaker"
                )
            } else {
                XCTAssertTrue(
                    isolatedCoord.isCircuitOpen(for: .api),
                    "3rd consecutive TCP timeout must open TMDB API circuit breaker"
                )
            }
        }
        #endif
    }

    // MARK: - 6. Strict Depot -> Source -> Line Scoping Invariant

    func testStrictDepotSourceLineCascadingFiltering() throws {
        let storage = makeIsolatedStorage(name: "depot_cascade")
        let depotAJson = """
        {
          "sites": [
            { "key": "a_fast", "name": "A仓极速源", "type": 1, "api": "https://a1.marco.test/api.php/provide/vod/", "searchable": 1 },
            { "key": "a_uhd",  "name": "A仓4K源",   "type": 1, "api": "https://a2.marco.test/api.php/provide/vod/", "searchable": 1 }
          ]
        }
        """
        let depotBJson = """
        {
          "sites": [
            { "key": "b_main", "name": "B仓蓝光源", "type": 1, "api": "https://b1.marco.test/api.php/provide/vod/", "searchable": 1 }
          ]
        }
        """
        let subA = try storage.upsertSubscription(
            name: "仓库 A",
            url: "https://sub-a.marco.test/a.json",
            rawContent: depotAJson,
            group: "A组"
        ).entry
        let subB = try storage.upsertSubscription(
            name: "仓库 B",
            url: "https://sub-b.marco.test/b.json",
            rawContent: depotBJson,
            group: "B组"
        ).entry

        let allSites = storage.mergedConfig().sites
        let siteA1 = try XCTUnwrap(allSites.first(where: { $0.rawKey == "a_fast" }))
        let siteA2 = try XCTUnwrap(allSites.first(where: { $0.rawKey == "a_uhd" }))
        let siteB1 = try XCTUnwrap(allSites.first(where: { $0.rawKey == "b_main" }))

        let videoA1 = CmsVideo(
            id: "va1",
            title: "星际穿越",
            year: "2014",
            lines: [CmsLine(name: "A1直连线路", episodes: [CmsEpisode(name: "正片", url: "https://cdn.marco.test/a1.m3u8")])]
        )
        let videoA2 = CmsVideo(
            id: "va2",
            title: "星际穿越",
            year: "2014",
            lines: [
                CmsLine(name: "夸克原盘", episodes: [CmsEpisode(name: "4K", url: "https://pan.quark.cn/s/v8test")]),
                CmsLine(name: "A2备用线", episodes: [CmsEpisode(name: "1080P", url: "https://cdn.marco.test/a2.m3u8")]),
            ]
        )
        let videoB1 = CmsVideo(
            id: "vb1",
            title: "星际穿越",
            year: "2014",
            lines: [CmsLine(name: "B1独享线", episodes: [CmsEpisode(name: "正片", url: "https://cdn.marco.test/b1.m3u8")])]
        )

        let id = WorkAggregationService.extractIdentity(from: videoA1)
        let allRefs = [
            WorkSourceRef(site: siteA1, video: videoA1, identity: id),
            WorkSourceRef(site: siteA2, video: videoA2, identity: id),
            WorkSourceRef(site: siteB1, video: videoB1, identity: id),
        ]

        // Strict Depot A filter must ONLY yield sites from subA (ZERO leakage from subB)
        let depotASites = Set(allSites.filter { $0.subscriptionId == subA.id }.map(\.key))
        let depotARefs = allRefs.filter { depotASites.contains($0.site.key) && $0.site.subscriptionId == subA.id }
        XCTAssertEqual(Set(depotARefs.map(\.site.rawKey)), Set(["a_fast", "a_uhd"]))
        XCTAssertFalse(depotARefs.contains(where: { $0.site.subscriptionId == subB.id }))

        // Strict Depot B filter must ONLY yield sites from subB (ZERO leakage from subA)
        let depotBSites = Set(allSites.filter { $0.subscriptionId == subB.id }.map(\.key))
        let depotBRefs = allRefs.filter { depotBSites.contains($0.site.key) && $0.site.subscriptionId == subB.id }
        XCTAssertEqual(depotBRefs.map(\.site.rawKey), ["b_main"])
        XCTAssertEqual(depotBRefs[0].video.lines.map(\.name), ["B1独享线"])
    }
}
