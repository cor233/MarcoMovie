// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V25 (0.8.6 / build 113) TMDB ClearLogo Repair, Poster-First Anti-Still Key-Art,
// Duo Outer/Landscape Left-Aligned Hero, Bottom-Right Camera Avoidance & Version Sync Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(ImageIO)
import ImageIO
#endif

private final class V25LockedBox<Value>: @unchecked Sendable {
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

    @discardableResult
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private struct V25MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?

    static func json(_ object: Any, statusCode: Int = 200) -> V25MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return V25MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            error: nil
        )
    }

    static func data(_ payload: Data, statusCode: Int = 200, contentType: String = "image/png") -> V25MockHttpReply {
        V25MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: payload,
            error: nil
        )
    }

    static func text(_ body: String, statusCode: Int = 404) -> V25MockHttpReply {
        V25MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data(body.utf8),
            error: nil
        )
    }

    static func fail(_ code: URLError.Code) -> V25MockHttpReply {
        V25MockHttpReply(
            statusCode: 0,
            headers: [:],
            body: Data(),
            error: code
        )
    }
}

private final class V25MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V25MockHttpReply)?
    private static var recordedURLs: [URL] = []

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V25MockHttpReply)?) {
        lock.lock()
        handler = newHandler
        recordedURLs.removeAll()
        lock.unlock()
    }

    static func snapshotRecordedURLs() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
        if let url = request.url {
            Self.recordedURLs.append(url)
        }
        Self.lock.unlock()

        let reply = activeHandler?(request) ?? V25MockHttpReply.text("Not Found", statusCode: 404)
        if let errCode = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(errCode))
            return
        }
        let url = request.url ?? URL(string: "https://mock.v25.test/")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: reply.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty {
            client?.urlProtocol(self, didLoad: reply.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class V25ClearLogoAntiStillLandscapeLeftAndBottomCameraTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSCoreV25Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        V25MockURLProtocol.setHandler(nil)
        StylizedTitleLogoService.clearDoubanFastMetadataCache()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
    }

    override func tearDownWithError() throws {
        V25MockURLProtocol.setHandler(nil)
        StylizedTitleLogoService.clearDoubanFastMetadataCache()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession(timeout: TimeInterval = 8.0) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V25MockURLProtocol.self]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStorage(name: String) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeSyntheticTransparentLogoPng(
        width: Int = 480,
        height: Int = 140,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)] = [
            (40, 24, 56, 92),
            (116, 24, 56, 92),
            (192, 24, 56, 92),
            (268, 24, 56, 92),
            (344, 24, 56, 92),
        ]
    ) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for rect in opaqueRects {
            for y in max(0, rect.y)..<min(height, rect.y + rect.h) {
                for x in max(0, rect.x)..<min(width, rect.x + rect.w) {
                    let offset = (y * width + x) * 4
                    pixels[offset] = 248
                    pixels[offset + 1] = 240
                    pixels[offset + 2] = 225
                    pixels[offset + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let cg: CGImage = try pixels.withUnsafeMutableBytes { rawBuf in
            let ctx = try XCTUnwrap(
                CGContext(
                    data: rawBuf.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )
            return try XCTUnwrap(ctx.makeImage())
        }
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    #if canImport(CoreText)
    private func makeCoreTextWordmarkPng(
        text: String,
        fontName: String = "PingFangSC-Semibold",
        fontSize: CGFloat = 88.0,
        kern: CGFloat = 10.0,
        width: Int = 620,
        height: Int = 180
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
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
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0]))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: Double(kern)),
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attrs) as CFAttributedString
        )
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let drawX = max(16.0, (CGFloat(width) - lineWidth) * 0.5)
        let drawY = max(16.0, (CGFloat(height) - (ascent + descent)) * 0.5 + descent)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)

        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
    #endif
    #endif

    // MARK: - 1A. TMDB 3-Strike Circuit Breaker, 4xx Reset, 30s Keyed Cooldown, Timeouts & Shared Save Reset

    func testV25TmdbThreeStrikeBreaker4xxReset30sKeyedCooldownTimeoutsAndSharedSaveReset() async throws {
        // Exact V25 TMDB timeout & circuit breaker constants
        XCTAssertEqual(TmdbNetworkCoordinator.noVpnDirectProbeTimeoutSeconds, 3.2, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.directProbeTimeoutSeconds, 4.5, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoMetadataTimeoutSeconds, 6.0, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoImageDownloadTimeoutSeconds, 6.0, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.circuitBreakerDurationSeconds, 120.0, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.configuredCircuitBreakerDurationSeconds, 30.0, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.circuitBreakerFailureThreshold, 3)
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoHardTimeoutSeconds, 1.6, accuracy: 1e-6)

        // Isolated network environment (VPN OFF) & isolated storage
        let isolatedNet = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        isolatedNet.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "none",
                hasActiveSystemProxy: false
            ),
            resetGeneration: true
        )
        let storage = makeIsolatedStorage(name: "v25_tmdb_breaker_storage")
        let coord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedNet
        )
        coord.setMirrorOverrides(apiMirror: "", imageMirror: "")

        // Direct probe timeout: 3.2s keyless VPN off vs 4.5s keyed even with VPN off vs 4.5s VPN active
        XCTAssertEqual(
            coord.effectiveDirectProbeTimeoutSeconds(
                hasConfiguredApiKey: false,
                includeRecentApiSuccess: false,
                storage: storage
            ),
            3.2,
            accuracy: 1e-6,
            "Keyless no-VPN direct probe must use 3.2s"
        )
        XCTAssertEqual(
            coord.effectiveDirectProbeTimeoutSeconds(
                hasConfiguredApiKey: true,
                includeRecentApiSuccess: false,
                storage: storage
            ),
            4.5,
            accuracy: 1e-6,
            "Configured TMDB API key must elevate direct probe timeout to 4.5s even with VPN off"
        )
        storage.savePublicTmdbApiKey("v25_isolated_storage_key")
        XCTAssertEqual(
            coord.effectiveDirectProbeTimeoutSeconds(
                hasConfiguredApiKey: false,
                includeRecentApiSuccess: false,
                storage: storage
            ),
            4.5,
            accuracy: 1e-6,
            "Saved storage TMDB API key must also elevate direct probe timeout to 4.5s when VPN is off"
        )
        storage.savePublicTmdbApiKey("")

        // 3-strike consecutive failure breaker & 2xx / 4xx reset semantics (unit clock test)
        let baseTime = Date()
        let initialEvents = coord.failureEventCount
        coord.recordFailure(for: .api, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 1)
        XCTAssertEqual(coord.failureEventCount, initialEvents + 1)
        XCTAssertFalse(coord.isCircuitOpen(for: .api, now: baseTime.addingTimeInterval(5)))

        coord.recordFailure(for: .api, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 2)
        XCTAssertEqual(coord.failureEventCount, initialEvents + 2)
        XCTAssertFalse(coord.isCircuitOpen(for: .api, now: baseTime.addingTimeInterval(5)), "2nd failure must keep breaker closed")

        // ANY 4xx reachable HTTP response resets consecutive failures to 0
        coord.recordReachableHttpResponse(for: .api)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0)
        XCTAssertFalse(coord.hasRecentApiSuccess(now: baseTime.addingTimeInterval(1)), "4xx reset must not mark recent 2xx success")

        // Next 2 consecutive failures still stay closed; 3rd opens breaker for 120s (keyless)
        coord.recordFailure(for: .api, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        coord.recordFailure(for: .api, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 2)
        XCTAssertFalse(coord.isCircuitOpen(for: .api, now: baseTime.addingTimeInterval(5)))

        coord.recordFailure(for: .api, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 3)
        XCTAssertTrue(coord.isCircuitOpen(for: .api, now: baseTime.addingTimeInterval(60)), "Keyless breaker must stay open at +60s")
        XCTAssertFalse(coord.isCircuitOpen(for: .api, now: baseTime.addingTimeInterval(121)), "Keyless breaker must close at +121s")
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "Breaker expiry must reset consecutive failure counter to 0")

        // 2xx recordSuccess also resets consecutive failures & open breaker
        coord.recordFailure(for: .image, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        coord.recordFailure(for: .image, now: baseTime, storage: storage, hasConfiguredApiKey: false)
        coord.recordSuccess(for: .image)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .image), 0)
        XCTAssertFalse(coord.isCircuitOpen(for: .image, now: baseTime))

        // Cooldown: 30.0s when TMDB API key OR custom API/image mirror is configured
        XCTAssertEqual(
            coord.effectiveCircuitBreakerDuration(storage: storage, hasConfiguredApiKey: false),
            120.0,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            coord.effectiveCircuitBreakerDuration(storage: storage, hasConfiguredApiKey: true),
            30.0,
            accuracy: 1e-6
        )

        let keyedStart = Date()
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            coord.recordFailure(for: .api, now: keyedStart, storage: storage, hasConfiguredApiKey: true)
        }
        XCTAssertTrue(coord.isCircuitOpen(for: .api, now: keyedStart.addingTimeInterval(20)), "Keyed 30s breaker must stay open at +20s")
        XCTAssertFalse(coord.isCircuitOpen(for: .api, now: keyedStart.addingTimeInterval(31)), "Keyed 30s breaker must close at +31s")
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "Keyed breaker expiry must reset consecutive count to 0")

        // Custom API mirror configured in storage also yields 30s cooldown (even without explicit key)
        let mirrorCoord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedNet
        )
        storage.setTmdbMirrors(apiMirror: "https://tmdb-api.v25.test", imageMirror: "")
        XCTAssertEqual(
            mirrorCoord.effectiveCircuitBreakerDuration(storage: storage, hasConfiguredApiKey: false),
            30.0,
            accuracy: 1e-6,
            "Custom API mirror must shorten circuit breaker cooldown to 30.0s"
        )
        let mirrorTrip = Date()
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            mirrorCoord.recordFailure(for: .image, now: mirrorTrip, storage: storage, hasConfiguredApiKey: false)
        }
        XCTAssertTrue(mirrorCoord.isCircuitOpen(for: .image, now: mirrorTrip.addingTimeInterval(20)))
        XCTAssertFalse(mirrorCoord.isCircuitOpen(for: .image, now: mirrorTrip.addingTimeInterval(31)))
        storage.setTmdbMirrors(apiMirror: "", imageMirror: "https://tmdb-img.v25.test")
        XCTAssertEqual(
            mirrorCoord.effectiveCircuitBreakerDuration(storage: storage, hasConfiguredApiKey: false),
            30.0,
            accuracy: 1e-6,
            "Custom image mirror must shorten circuit breaker cooldown to 30.0s"
        )
        storage.setTmdbMirrors(apiMirror: "", imageMirror: "")

        // End-to-end mock-HTTP 2 failures -> 404/401/429 -> 2 failures stays CLOSED, 3rd opens breaker (.api & .image)
        coord.resetCircuitBreakers()
        let session = makeMockSession(timeout: 5.0)
        defer { session.invalidateAndCancel() }

        let nextApiReply = V25LockedBox<V25MockHttpReply>(.fail(.timedOut))
        V25MockURLProtocol.setHandler { _ in
            nextApiReply.value
        }

        let probeApiUrl = "https://api.themoviedb.org/3/search/multi?api_key=v25_key&query=v25_probe"
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 1)
        XCTAssertFalse(coord.isCircuitOpen(for: .api))

        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 2)
        XCTAssertFalse(coord.isCircuitOpen(for: .api))

        // HTTP 404 resets consecutive failures to 0
        nextApiReply.value = .text("Not Found", statusCode: 404)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "HTTP 404 from TMDB API must reset consecutive failure count")
        XCTAssertFalse(coord.isCircuitOpen(for: .api))

        // 1 timeout then HTTP 401 resets to 0
        nextApiReply.value = .fail(.timedOut)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 1)
        nextApiReply.value = .text("Unauthorized", statusCode: 401)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "HTTP 401 from TMDB API must reset consecutive failure count")

        // 2 timeouts then HTTP 429 resets to 0
        nextApiReply.value = .fail(.timedOut)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 2)
        nextApiReply.value = .text("Rate Limited", statusCode: 429)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "HTTP 429 from TMDB API must reset consecutive failure count")

        // 3 consecutive timeouts open the breaker
        nextApiReply.value = .fail(.timedOut)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 2)
        XCTAssertFalse(coord.isCircuitOpen(for: .api))
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 3)
        XCTAssertTrue(coord.isCircuitOpen(for: .api), "3rd consecutive API timeout must open .api circuit breaker")

        // Same 4xx reset verification for .image channel
        let nextImgReply = V25LockedBox<V25MockHttpReply>(.fail(.timedOut))
        V25MockURLProtocol.setHandler { _ in
            nextImgReply.value
        }
        let probeImgUrl = "https://image.tmdb.org/t/p/w500/v25_probe.png"
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .image), 2)
        XCTAssertFalse(coord.isCircuitOpen(for: .image))
        nextImgReply.value = .text("Not Found", statusCode: 404)
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .image), 0, "HTTP 404 on TMDB image CDN must reset .image failure count")
        nextImgReply.value = .fail(.timedOut)
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        XCTAssertFalse(coord.isCircuitOpen(for: .image), "2 timeouts after 404 reset must keep .image breaker closed")
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        XCTAssertTrue(coord.isCircuitOpen(for: .image), "3rd consecutive image timeout must trip .image circuit breaker")

        // Direct post-expiry recordFailure (without intervening isCircuitOpen) must reset cleanly to strike 1 and stay closed
        coord.resetCircuitBreakers()
        let directExpiryStart = Date()
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            coord.recordFailure(for: .api, now: directExpiryStart, storage: storage, hasConfiguredApiKey: true)
            coord.recordFailure(for: .image, now: directExpiryStart, storage: storage, hasConfiguredApiKey: true)
        }
        let postExpiryTime = directExpiryStart.addingTimeInterval(31)
        coord.recordFailure(for: .api, now: postExpiryTime, storage: storage, hasConfiguredApiKey: true)
        coord.recordFailure(for: .image, now: postExpiryTime, storage: storage, hasConfiguredApiKey: true)
        XCTAssertEqual(
            coord.consecutiveFailureCount(for: .api),
            1,
            "Direct post-expiry recordFailure(.api) must reset expired counter cleanly to strike 1"
        )
        XCTAssertEqual(
            coord.consecutiveFailureCount(for: .image),
            1,
            "Direct post-expiry recordFailure(.image) must reset expired counter cleanly to strike 1"
        )
        XCTAssertFalse(
            coord.isCircuitOpen(for: .api, now: postExpiryTime.addingTimeInterval(1)),
            "Single post-expiry failure must NOT immediately re-open .api breaker"
        )
        XCTAssertFalse(
            coord.isCircuitOpen(for: .image, now: postExpiryTime.addingTimeInterval(1)),
            "Single post-expiry failure must NOT immediately re-open .image breaker"
        )

        // Explicit hasConfiguredApiKey: false in fetchImageData must use 3.2s primary & backup timeouts
        // even when storage.tmdbApiKey() is non-empty, while nil inherits storage key (4.5s)
        coord.resetCircuitBreakers()
        storage.savePublicTmdbApiKey("v25_explicit_false_override_key")
        let timeoutSession = makeMockSession(timeout: 8.0)
        defer { timeoutSession.invalidateAndCancel() }
        let observedImageTimeouts = V25LockedBox<[(String, TimeInterval)]>([])
        V25MockURLProtocol.setHandler { req in
            let host = req.url?.host?.lowercased() ?? ""
            let timeout = req.timeoutInterval
            observedImageTimeouts.withLock { $0.append((host, timeout)) }
            return .fail(.timedOut)
        }
        _ = await coord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v25_explicit_false_probe.png",
            preferredSize: .card,
            session: timeoutSession,
            storage: storage,
            hasConfiguredApiKey: false
        )
        let explicitFalseSnapshots = observedImageTimeouts.value
        XCTAssertEqual(
            explicitFalseSnapshots.first(where: { $0.0 == "image.tmdb.org" })?.1 ?? -1.0,
            TmdbNetworkCoordinator.noVpnDirectProbeTimeoutSeconds,
            accuracy: 1e-6,
            "Explicit hasConfiguredApiKey: false must force 3.2s primary probe timeout even with saved storage key"
        )
        XCTAssertEqual(
            explicitFalseSnapshots.first(where: { $0.0 == "media.themoviedb.org" })?.1 ?? -1.0,
            TmdbNetworkCoordinator.noVpnDirectProbeTimeoutSeconds,
            accuracy: 1e-6,
            "Explicit hasConfiguredApiKey: false must force 3.2s backup probe timeout even with saved storage key"
        )

        observedImageTimeouts.value = []
        coord.resetCircuitBreakers()
        _ = await coord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v25_inherited_key_probe.png",
            preferredSize: .card,
            session: timeoutSession,
            storage: storage,
            hasConfiguredApiKey: nil
        )
        let inheritedKeySnapshots = observedImageTimeouts.value
        XCTAssertEqual(
            inheritedKeySnapshots.first(where: { $0.0 == "image.tmdb.org" })?.1 ?? -1.0,
            TmdbNetworkCoordinator.directProbeTimeoutSeconds,
            accuracy: 1e-6,
            "Omitted hasConfiguredApiKey (nil) must inherit saved storage key and use 4.5s primary probe timeout"
        )
        storage.savePublicTmdbApiKey("")

        // Direct official host HTTP 503 must increment failureEventCount (protecting ClearLogo missCache)
        // WITHOUT incrementing consecutive failures or opening circuit breakers
        coord.resetCircuitBreakers()
        V25MockURLProtocol.setHandler { _ in .text("Service Unavailable", statusCode: 503) }
        let apiEventsBefore503 = coord.failureEventCount
        _ = await coord.fetchApiData(urlString: probeApiUrl, session: session, storage: storage)
        XCTAssertEqual(
            coord.failureEventCount,
            apiEventsBefore503 + 1,
            "Direct official TMDB API HTTP 503 must increment failureEventCount"
        )
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0, "Direct HTTP 503 must not add consecutive breaker strike")
        XCTAssertFalse(coord.isCircuitOpen(for: .api), "Direct HTTP 503 must never open .api breaker")

        let imgEventsBefore503 = coord.failureEventCount
        _ = await coord.fetchImageData(rawUrl: probeImgUrl, preferredSize: .card, session: session, storage: storage, hasConfiguredApiKey: true)
        XCTAssertEqual(
            coord.failureEventCount,
            imgEventsBefore503 + 1,
            "Direct official TMDB image HTTP 503 must increment failureEventCount"
        )
        XCTAssertEqual(coord.consecutiveFailureCount(for: .image), 0, "Direct image HTTP 503 must not add consecutive breaker strike")
        XCTAssertFalse(coord.isCircuitOpen(for: .image), "Direct image HTTP 503 must never open .image breaker")

        // Shared storage save reset: saving TMDB API key or mirrors on IOSStorageManager.shared resets shared breakers & clears logo caches
        let originalSharedKey = IOSStorageManager.shared.publicTmdbApiKey()
        let originalSharedApiMirror = IOSStorageManager.shared.tmdbApiMirror()
        let originalSharedImageMirror = IOSStorageManager.shared.tmdbImageMirror()
        defer {
            IOSStorageManager.shared.savePublicTmdbApiKey(originalSharedKey)
            IOSStorageManager.shared.setTmdbMirrors(
                apiMirror: originalSharedApiMirror,
                imageMirror: originalSharedImageMirror
            )
            TmdbNetworkCoordinator.shared.clearMirrorOverrides()
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
        }

        #if canImport(CoreGraphics) && canImport(ImageIO)
        let directLogoPng = try makeSyntheticTransparentLogoPng()
        let directLogoUrl = "https://tmdb-img.v25.test/shared_reset_logo.png"
        V25MockURLProtocol.setHandler { req in
            if req.url?.absoluteString == directLogoUrl {
                return .data(directLogoPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }
        let directVideo = CmsVideo(
            id: "v25_shared_reset_vid",
            title: "缓存重置测试片",
            year: "2026",
            logoUrl: directLogoUrl
        )
        let seeded = await StylizedTitleLogoService.shared.resolveLogo(
            for: directVideo,
            isPrivate: false,
            session: session
        )
        XCTAssertNotNil(seeded)
        XCTAssertNotNil(StylizedTitleLogoService.shared.cachedLogo(for: directVideo, isPrivate: false))
        #endif

        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
            TmdbNetworkCoordinator.shared.recordFailure(for: .image)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image))

        IOSStorageManager.shared.savePublicTmdbApiKey("v25_shared_save_key")
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api), "Saving TMDB API key must reset .api breaker")
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image), "Saving TMDB API key must reset .image breaker")
        XCTAssertEqual(TmdbNetworkCoordinator.shared.consecutiveFailureCount(for: .api), 0)
        XCTAssertEqual(TmdbNetworkCoordinator.shared.consecutiveFailureCount(for: .image), 0)
        #if canImport(CoreGraphics) && canImport(ImageIO)
        XCTAssertNil(
            StylizedTitleLogoService.shared.cachedLogo(for: directVideo, isPrivate: false),
            "Saving TMDB API key must clear StylizedTitleLogoService.shared caches"
        )
        #endif

        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
            TmdbNetworkCoordinator.shared.recordFailure(for: .image)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image))

        IOSStorageManager.shared.setTmdbMirrors(
            apiMirror: "https://tmdb-api.v25.test",
            imageMirror: "https://tmdb-img.v25.test"
        )
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api), "Saving TMDB mirrors must reset .api breaker")
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image), "Saving TMDB mirrors must reset .image breaker")
        XCTAssertEqual(TmdbNetworkCoordinator.shared.consecutiveFailureCount(for: .api), 0)
        XCTAssertEqual(TmdbNetworkCoordinator.shared.consecutiveFailureCount(for: .image), 0)
    }

    // MARK: - 1B. Relaxed TransparentLogoValidator, Lightweight TMDB Official OCR & Rescue Query Builders

    func testV25ClearLogoValidatorRelaxedBoundsLightweightOcrAndRescueQueryBuilders() throws {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        // 1. Vertical / stacked official logo (trimmed 240x400 -> aspect 0.60, transparentRatio ~ 0.513)
        let verticalStackedPng = try makeSyntheticTransparentLogoPng(
            width: 300,
            height: 460,
            opaqueRects: [
                (30, 30, 240, 140),
                (30, 290, 240, 140),
            ]
        )
        let verticalRelaxed = TransparentLogoValidator.validate(imageData: verticalStackedPng, strict: false)
        let verticalStrict = TransparentLogoValidator.validate(imageData: verticalStackedPng, strict: true)
        XCTAssertTrue(
            verticalRelaxed.isValid,
            "strict: false must accept vertical/stacked official logo at aspect 0.60 (reason: \(verticalRelaxed.reason))"
        )
        XCTAssertEqual(verticalRelaxed.trimmedAspectRatio, 0.60, accuracy: 0.01)
        XCTAssertFalse(verticalStrict.isValid, "strict: true must still reject aspect 0.60 (< 1.05)")
        XCTAssertEqual(verticalStrict.reason, "trimmed-aspect-out-of-range")

        // Verify 5-column vertical scanline check detects glyph structure on stacked vertical logo
        #if canImport(Vision)
        let verticalOcr = LogoTitleContentVerifier.recognizeLightweightTextForOfficialLogo(imageData: verticalStackedPng)
        XCTAssertTrue(verticalOcr.hasGlyphStructure, "Vertically separated stacked blocks must register hasGlyphStructure == true")
        #endif

        // 2. Square / two-line official logo (trimmed 240x300 -> aspect 0.80)
        let twoLineSquarePng = try makeSyntheticTransparentLogoPng(
            width: 300,
            height: 360,
            opaqueRects: [
                (30, 30, 240, 110),
                (30, 220, 240, 110),
            ]
        )
        let squareRelaxed = TransparentLogoValidator.validate(imageData: twoLineSquarePng, strict: false)
        let squareStrict = TransparentLogoValidator.validate(imageData: twoLineSquarePng, strict: true)
        XCTAssertTrue(squareRelaxed.isValid, "strict: false must accept square/two-line logo at aspect 0.80")
        XCTAssertEqual(squareRelaxed.trimmedAspectRatio, 0.80, accuracy: 0.01)
        XCTAssertFalse(squareStrict.isValid, "strict: true must still reject aspect 0.80 (< 1.05)")
        XCTAssertEqual(squareStrict.reason, "trimmed-aspect-out-of-range")

        // 3. Bold low-transparency official logo (transparentRatio ~ 0.126, clean corners, aspect ~ 2.64)
        let boldLowAlphaPng = try makeSyntheticTransparentLogoPng(
            width: 600,
            height: 240,
            opaqueRects: [
                (10, 10, 286, 220),
                (304, 10, 286, 220),
            ]
        )
        let boldRelaxed = TransparentLogoValidator.validate(imageData: boldLowAlphaPng, strict: false)
        let boldStrict = TransparentLogoValidator.validate(imageData: boldLowAlphaPng, strict: true)
        XCTAssertGreaterThanOrEqual(boldRelaxed.transparentRatio, 0.10)
        XCTAssertLessThan(boldRelaxed.transparentRatio, 0.20)
        XCTAssertTrue(
            boldRelaxed.isValid,
            "strict: false must accept bold official logo with transparentRatio ~ 0.126 (reason: \(boldRelaxed.reason))"
        )
        XCTAssertFalse(boldStrict.isValid, "strict: true must still reject transparentRatio < 0.20")
        XCTAssertEqual(boldStrict.reason, "transparent-ratio-out-of-range")

        // 4. Adversarial boundaries: below 0.55 aspect and below 0.10 transparent ratio still rejected even in strict: false
        let tooTallPng = try makeSyntheticTransparentLogoPng(
            width: 200,
            height: 460,
            opaqueRects: [(20, 30, 160, 400)]
        )
        let tooTallResult = TransparentLogoValidator.validate(imageData: tooTallPng, strict: false)
        XCTAssertFalse(tooTallResult.isValid, "Aspect 0.40 (< 0.55) must still be rejected even with strict: false")
        XCTAssertEqual(tooTallResult.reason, "trimmed-aspect-out-of-range")

        let tooSolidPng = try makeSyntheticTransparentLogoPng(
            width: 600,
            height: 240,
            opaqueRects: [(4, 4, 592, 232)]
        )
        let tooSolidResult = TransparentLogoValidator.validate(imageData: tooSolidPng, strict: false)
        XCTAssertFalse(tooSolidResult.isValid, "transparentRatio ~ 0.046 (< 0.10) must still be rejected even with strict: false")
        XCTAssertEqual(tooSolidResult.reason, "transparent-ratio-out-of-range")

        // Single uniform solid rectangle retains hasGlyphStructure == false (preserving V10 untagged solid-box rejection)
        let singleSolidBoxPng = try makeSyntheticTransparentLogoPng(
            width: 480,
            height: 160,
            opaqueRects: [(60, 30, 360, 100)]
        )
        #if canImport(Vision)
        let solidBoxOcr = LogoTitleContentVerifier.recognizeLightweightTextForOfficialLogo(imageData: singleSolidBoxPng)
        XCTAssertFalse(solidBoxOcr.hasGlyphStructure, "Single uniform solid rectangle must keep hasGlyphStructure == false")
        #endif
        #endif

        // 5. StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr deterministic gate
        // Calligraphy / 3D official TMDB logo with empty OCR & valid glyph structure -> accepted (both tagged & untagged)
        let calligraphyTagged = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "唐朝诡事录"
        )
        XCTAssertTrue(calligraphyTagged.accepted, "Official TMDB calligraphy with empty OCR must be accepted")

        let calligraphyUntagged = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: false,
            requireChineseScript: true,
            targetTitle: "唐朝诡事录"
        )
        XCTAssertTrue(calligraphyUntagged.accepted, "Untagged official TMDB calligraphy with real glyph structure must be accepted")

        // Cross-strait Chinese title differences (HK/TW translation vs CN title) -> accepted
        let crossStraitInception = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "全面啟動",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "盗梦空间",
            originalTitle: "Inception"
        )
        XCTAssertTrue(crossStraitInception.accepted, "Cross-strait Chinese title difference ('全面啟動' for '盗梦空间') must be accepted")

        // Untagged blank solid box (hasGlyphStructure: false, empty OCR, no language tag) -> rejected!
        let untaggedBlankBox = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "",
            hasGlyphStructure: false,
            hasExplicitLanguageTag: false,
            requireChineseScript: true,
            targetTitle: "速度与激情"
        )
        XCTAssertFalse(untaggedBlankBox.accepted, "Untagged featureless blank box must remain strictly rejected")
        XCTAssertEqual(untaggedBlankBox.reason, "untagged_blank_graphic_rejected")

        // Festival laurels & watermarks -> strictly rejected
        let festivalCannes = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "OFFICIAL SELECTION CANNES",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: false,
            targetTitle: "寄生虫",
            originalTitle: "Parasite"
        )
        XCTAssertFalse(festivalCannes.accepted, "Cannes festival laurel must be rejected")
        XCTAssertTrue(festivalCannes.reason.hasPrefix("tmdb_watermark_or_festival_rejected:"))

        let festivalBeijing = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "北京国际电影节",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "流浪地球"
        )
        XCTAssertFalse(festivalBeijing.accepted, "Chinese festival laurel '北京国际电影节' must be rejected")
        XCTAssertTrue(festivalBeijing.reason.hasPrefix("tmdb_watermark_or_festival_rejected:"))

        let watermarkSpam = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "千图网免抠素材",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "流浪地球"
        )
        XCTAssertFalse(watermarkSpam.accepted, "Watermark spam must be rejected")
        XCTAssertTrue(watermarkSpam.reason.hasPrefix("tmdb_watermark_or_festival_rejected:"))

        // Genuine title containing a festival token must NOT be falsely rejected
        let genuineFestivalTitle = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "戛纳电影节物语",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "戛纳电影节物语"
        )
        XCTAssertTrue(genuineFestivalTitle.accepted, "Target title legitimately containing festival keyword must not be falsely blocked")

        // Excessive non-title text block (> 64 chars / > 12 words) -> rejected
        let longTextBlock = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "THIS IS AN EXCESSIVELY LONG PROMOTIONAL SYNOPSIS PARAGRAPH WITH MORE THAN TWELVE DISTINCT WORDS ON A BANNER",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: false,
            targetTitle: "沙丘"
        )
        XCTAssertFalse(longTextBlock.accepted)
        XCTAssertEqual(longTextBlock.reason, "tmdb_excessive_non_title_text")

        // English-only OCR rejected in Phase-1 (requireChineseScript: true), accepted in Phase-2 (requireChineseScript: false)
        let enPhase1 = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "INCEPTION",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "盗梦空间",
            originalTitle: "Inception"
        )
        XCTAssertFalse(enPhase1.accepted, "English-only OCR must be rejected during Phase-1 Chinese preference")
        XCTAssertEqual(enPhase1.reason, "tmdb_phase1_english_only")

        let enPhase2 = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "INCEPTION",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: false,
            targetTitle: "盗梦空间",
            originalTitle: "Inception"
        )
        XCTAssertTrue(enPhase2.accepted, "English-only OCR must be accepted during Phase-2 fallback")

        // 6. Subtitle-stripped title & TMDB rescue query builders
        XCTAssertEqual(StylizedTitleLogoService.deriveSubtitleStrippedTitle(from: "唐朝诡事录：西行"), "唐朝诡事录")
        XCTAssertEqual(StylizedTitleLogoService.deriveSubtitleStrippedTitle(from: "阿凡达 - 水之道"), "阿凡达")
        XCTAssertEqual(StylizedTitleLogoService.deriveSubtitleStrippedTitle(from: "神雕侠侣之襄阳大战"), "神雕侠侣")
        XCTAssertNil(StylizedTitleLogoService.deriveSubtitleStrippedTitle(from: "天空之城"), "'天空之城' has 1-char suffix and must stay intact")
        XCTAssertNil(StylizedTitleLogoService.deriveSubtitleStrippedTitle(from: "鬼灭之刃"), "'鬼灭之刃' has 1-char suffix and must stay intact")

        let doubanMeta = StylizedTitleLogoService.DoubanFastMetadataResult(
            subjectId: "3625001",
            canonicalTitle: "后室",
            originalTitle: "Backrooms",
            akaTitles: ["The Backrooms", "幕后房间"],
            year: "2026",
            area: "美国"
        )
        let rescueForBackrooms = StylizedTitleLogoService.buildTmdbRescueQueryTitles(
            cleanedTitle: "后室",
            originalTitle: nil,
            akaTitles: [],
            doubanMetadata: doubanMeta
        )
        XCTAssertEqual(rescueForBackrooms.first, "Backrooms")
        XCTAssertTrue(rescueForBackrooms.contains("The Backrooms"))

        let rescueForTang = StylizedTitleLogoService.buildTmdbRescueQueryTitles(
            cleanedTitle: "唐朝诡事录：西行",
            originalTitle: "Strange Tales of Tang Dynasty"
        )
        XCTAssertEqual(rescueForTang.first, "唐朝诡事录")
        XCTAssertTrue(rescueForTang.contains("Strange Tales of Tang Dynasty"))
    }

    // MARK: - 1B (E2E Mock HTTP). Universal Phase-2 Chinese Fallback, Secondary Rescue & Miss-Cache Hygiene

    #if canImport(CoreGraphics) && canImport(ImageIO) && canImport(CoreText) && canImport(Vision)
    func testV25EndToEndUniversalPhase2ChineseWorkRescueQueriesAndMissCacheHygiene() async throws {
        let englishWordmarkPng = try makeCoreTextWordmarkPng(
            text: "BACKROOMS",
            fontName: "HelveticaNeue-Bold",
            fontSize: 72.0,
            kern: 2.0,
            width: 640,
            height: 180
        )
        let chineseTangPng = try makeCoreTextWordmarkPng(
            text: "唐朝诡事录",
            fontName: "PingFangSC-Semibold",
            fontSize: 80.0,
            kern: 8.0,
            width: 620,
            height: 180
        )
        let cnDramaEnFallbackPng = try makeCoreTextWordmarkPng(
            text: "NIRVANA",
            fontName: "HelveticaNeue-Bold",
            fontSize: 72.0,
            kern: 2.0,
            width: 640,
            height: 180
        )

        // Test A: Universal Phase-2 non-Chinese fallback works for Chinese-origin works (original_language: "zh", origin_country: ["CN"], area: "中国大陆")
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(
            apiMirror: "https://tmdb-api.v25.test",
            imageMirror: "https://tmdb-img.v25.test"
        )
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 25001,
                        "media_type": "tv",
                        "name": "风起长林",
                        "original_name": "风起长林",
                        "original_language": "zh",
                        "origin_country": ["CN"],
                        "first_air_date": "2024-03-01",
                        "popularity": 82.0,
                    ]],
                ])
            }
            if url.path.contains("/3/tv/25001/images") {
                return .json([
                    "logos": [[
                        "file_path": "/cn_origin_en_fallback.png",
                        "iso_639_1": "en",
                        "width": 640,
                        "height": 180,
                        "aspect_ratio": 3.55,
                        "vote_average": 6.4,
                        "vote_count": 18,
                    ]],
                ])
            }
            if url.path.hasSuffix("/cn_origin_en_fallback.png") {
                return .data(cnDramaEnFallbackPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionA = makeMockSession()
        defer { sessionA.invalidateAndCancel() }
        let serviceA = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v25_cn_phase2", isDirectory: true))
        defer { serviceA.clearAllCaches() }

        let resolvedCnPhase2 = await serviceA.resolveLogo(
            for: CmsVideo(id: "v25_cn_phase2", title: "风起长林", year: "2024", area: "中国大陆", tag: "古装"),
            tmdbApiKey: "v25_test_key",
            isPrivate: false,
            session: sessionA
        )
        XCTAssertNotNil(
            resolvedCnPhase2,
            "V25 universal Phase-2 fallback must resolve EN logo for Chinese-origin work when no valid Chinese logo exists"
        )
        XCTAssertTrue(
            resolvedCnPhase2?.sourceUrl.contains("/cn_origin_en_fallback.png") == true,
            "Expected /cn_origin_en_fallback.png, got \(resolvedCnPhase2?.sourceUrl ?? "nil")"
        )

        // Test B: Subtitle-stripped secondary TMDB rescue ("唐朝诡事录：西行" empty -> rescues via "唐朝诡事录")
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        let tangQueries = V25LockedBox<[String]>([])
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                let queryVal = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name == "query" })?
                    .value ?? ""
                tangQueries.withLock { $0.append(queryVal) }
                if queryVal == "唐朝诡事录" {
                    return .json([
                        "results": [[
                            "id": 25002,
                            "media_type": "tv",
                            "name": "唐朝诡事录",
                            "original_name": "唐朝诡事录",
                            "original_language": "zh",
                            "origin_country": ["CN"],
                            "first_air_date": "2024-07-18",
                            "popularity": 90.0,
                        ]],
                    ])
                }
                return .json(["results": []])
            }
            if url.path.contains("/3/tv/25002/images") {
                return .json([
                    "logos": [[
                        "file_path": "/tang_rescued_zh_cn.png",
                        "iso_639_1": "zh",
                        "iso_3166_1": "CN",
                        "width": 620,
                        "height": 180,
                        "aspect_ratio": 3.44,
                        "vote_average": 7.0,
                        "vote_count": 16,
                    ]],
                ])
            }
            if url.path.hasSuffix("/tang_rescued_zh_cn.png") {
                return .data(chineseTangPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionB = makeMockSession()
        defer { sessionB.invalidateAndCancel() }
        let serviceB = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v25_tang_rescue", isDirectory: true))
        defer { serviceB.clearAllCaches() }

        let resolvedTang = await serviceB.resolveLogo(
            for: CmsVideo(id: "v25_tang_sub", title: "唐朝诡事录：西行", year: "2024", area: "中国大陆", tag: "悬疑"),
            tmdbApiKey: "v25_test_key",
            isPrivate: false,
            session: sessionB
        )
        XCTAssertNotNil(resolvedTang, "Subtitle-stripped rescue must resolve logo when full subtitle TMDB search is empty")
        XCTAssertTrue(resolvedTang?.sourceUrl.contains("/tang_rescued_zh_cn.png") == true)
        XCTAssertTrue(tangQueries.value.contains("唐朝诡事录：西行"))
        XCTAssertTrue(tangQueries.value.contains("唐朝诡事录"))

        // Test C: Douban originalTitle rescue ("后室" empty -> rescues via Douban originalTitle "Backrooms")
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        StylizedTitleLogoService.clearDoubanFastMetadataCache()
        StylizedTitleLogoService.storeDoubanFastMetadata(
            StylizedTitleLogoService.DoubanFastMetadataResult(
                subjectId: "3625009",
                canonicalTitle: "后室",
                originalTitle: "Backrooms",
                akaTitles: ["The Backrooms"],
                year: "2026",
                area: "美国"
            ),
            forTitle: "后室",
            year: "2026"
        )
        defer { StylizedTitleLogoService.clearDoubanFastMetadataCache() }

        let backroomsQueries = V25LockedBox<[String]>([])
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                let queryVal = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name == "query" })?
                    .value ?? ""
                backroomsQueries.withLock { $0.append(queryVal) }
                if queryVal == "Backrooms" {
                    return .json([
                        "results": [[
                            "id": 25003,
                            "media_type": "movie",
                            "title": "后室",
                            "original_title": "Backrooms",
                            "original_language": "en",
                            "origin_country": ["US"],
                            "release_date": "2026-05-01",
                            "popularity": 88.0,
                        ]],
                    ])
                }
                return .json(["results": []])
            }
            if url.path.contains("/3/movie/25003/images") {
                return .json([
                    "logos": [[
                        "file_path": "/backrooms_douban_rescued.png",
                        "iso_639_1": "en",
                        "width": 640,
                        "height": 180,
                        "aspect_ratio": 3.55,
                        "vote_average": 6.6,
                        "vote_count": 22,
                    ]],
                ])
            }
            if url.path.hasSuffix("/backrooms_douban_rescued.png") {
                return .data(englishWordmarkPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionC = makeMockSession()
        defer { sessionC.invalidateAndCancel() }
        let serviceC = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v25_douban_rescue", isDirectory: true))
        defer { serviceC.clearAllCaches() }

        let resolvedBackrooms = await serviceC.resolveLogo(
            for: CmsVideo(id: "v25_backrooms_douban", title: "后室", year: "2026", area: "", tag: "科幻"),
            tmdbApiKey: "v25_test_key",
            isPrivate: false,
            session: sessionC
        )
        XCTAssertNotNil(resolvedBackrooms, "Douban originalTitle rescue ('后室' -> 'Backrooms') must resolve TMDB logo")
        XCTAssertTrue(resolvedBackrooms?.sourceUrl.contains("/backrooms_douban_rescued.png") == true)
        XCTAssertTrue(backroomsQueries.value.contains("后室"))
        XCTAssertTrue(backroomsQueries.value.contains("Backrooms"))

        // Test D1: 1st-strike non-tripping TMDB timeout NEVER pollutes missCache
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: "", imageMirror: "")
        let timeoutPhase = V25LockedBox<Bool>(true)
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            let host = url.host?.lowercased() ?? ""
            if host == "api.themoviedb.org" || host == "api.tmdb.org" {
                if timeoutPhase.value {
                    return .fail(.timedOut)
                }
                if url.path.contains("/3/search/multi") {
                    return .json([
                        "results": [[
                            "id": 25004,
                            "media_type": "movie",
                            "title": "霜月归途",
                            "original_title": "Backrooms",
                            "original_language": "en",
                            "origin_country": ["US"],
                            "release_date": "2025-09-01",
                            "popularity": 80.0,
                        ]],
                    ])
                }
                if url.path.contains("/3/movie/25004/images") {
                    return .json([
                        "logos": [[
                            "file_path": "/timeout_recovered.png",
                            "iso_639_1": "en",
                            "width": 640,
                            "height": 180,
                            "aspect_ratio": 3.55,
                            "vote_average": 6.5,
                            "vote_count": 20,
                        ]],
                    ])
                }
            }
            if host == "image.tmdb.org" || host == "media.themoviedb.org" {
                if url.path.hasSuffix("/timeout_recovered.png") {
                    return .data(englishWordmarkPng, statusCode: 200, contentType: "image/png")
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionD = makeMockSession()
        defer { sessionD.invalidateAndCancel() }
        let serviceD = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v25_timeout_hygiene", isDirectory: true))
        defer { serviceD.clearAllCaches() }

        let timeoutVideo = CmsVideo(id: "v25_timeout_strike1", title: "霜月归途", year: "2025", area: "美国", tag: "科幻")
        let firstTimeoutRes = await serviceD.resolveLogo(
            for: timeoutVideo,
            tmdbApiKey: "v25_key_timeout",
            isPrivate: false,
            session: sessionD,
            ignoreMissCache: false
        )
        XCTAssertNil(firstTimeoutRes)
        XCTAssertEqual(TmdbNetworkCoordinator.shared.consecutiveFailureCount(for: .api), 1, "Single timeout must record strike 1")
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api), "1st-strike timeout must not trip breaker")

        timeoutPhase.value = false
        let recoveredAfterTimeout = await serviceD.resolveLogo(
            for: timeoutVideo,
            tmdbApiKey: "v25_key_timeout",
            isPrivate: false,
            session: sessionD,
            ignoreMissCache: false
        )
        XCTAssertNotNil(
            recoveredAfterTimeout,
            "1st-strike non-tripping TMDB timeout must NEVER pollute missCache; immediate retry with ignoreMissCache: false must succeed"
        )
        XCTAssertTrue(recoveredAfterTimeout?.sourceUrl.contains("/timeout_recovered.png") == true)

        // Test D2: Already-open TMDB circuit breaker NEVER pollutes missCache
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: "", imageMirror: "")
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))

        let openBreakerVideo = CmsVideo(id: "v25_open_breaker", title: "云海孤舟", year: "2025", area: "美国", tag: "剧情")
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            let host = url.host?.lowercased() ?? ""
            if host == "api.themoviedb.org" {
                if url.path.contains("/3/search/multi") {
                    return .json([
                        "results": [[
                            "id": 25005,
                            "media_type": "movie",
                            "title": "云海孤舟",
                            "original_title": "Backrooms",
                            "original_language": "en",
                            "origin_country": ["US"],
                            "release_date": "2025-10-01",
                            "popularity": 75.0,
                        ]],
                    ])
                }
                if url.path.contains("/3/movie/25005/images") {
                    return .json([
                        "logos": [[
                            "file_path": "/breaker_recovered.png",
                            "iso_639_1": "en",
                            "width": 640,
                            "height": 180,
                            "aspect_ratio": 3.55,
                            "vote_average": 6.5,
                            "vote_count": 20,
                        ]],
                    ])
                }
            }
            if host == "image.tmdb.org", url.path.hasSuffix("/breaker_recovered.png") {
                return .data(englishWordmarkPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let whileOpenRes = await serviceD.resolveLogo(
            for: openBreakerVideo,
            tmdbApiKey: "v25_key_breaker",
            isPrivate: false,
            session: sessionD,
            ignoreMissCache: false
        )
        XCTAssertNil(whileOpenRes)

        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        let afterResetRes = await serviceD.resolveLogo(
            for: openBreakerVideo,
            tmdbApiKey: "v25_key_breaker",
            isPrivate: false,
            session: sessionD,
            ignoreMissCache: false
        )
        XCTAssertNotNil(
            afterResetRes,
            "Open TMDB circuit breaker must NEVER pollute missCache; retry after breaker reset must succeed"
        )
        XCTAssertTrue(afterResetRes?.sourceUrl.contains("/breaker_recovered.png") == true)

        // Test E: Genuine empty miss -> API key change ("" -> key) auto-clears missCache & ignoreMissCache: true retries immediately
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(
            apiMirror: "https://tmdb-api.v25.test",
            imageMirror: "https://tmdb-img.v25.test"
        )
        let serveLogoNow = V25LockedBox<Bool>(false)
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                if !serveLogoNow.value {
                    return .json(["results": []])
                }
                return .json([
                    "results": [[
                        "id": 25006,
                        "media_type": "movie",
                        "title": "孤城迷雾",
                        "original_title": "Backrooms",
                        "original_language": "en",
                        "origin_country": ["US"],
                        "release_date": "2025-11-01",
                        "popularity": 85.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/25006/images") {
                return .json([
                    "logos": [[
                        "file_path": "/key_upgrade_success.png",
                        "iso_639_1": "en",
                        "width": 640,
                        "height": 180,
                        "aspect_ratio": 3.55,
                        "vote_average": 6.5,
                        "vote_count": 20,
                    ]],
                ])
            }
            if url.path.hasSuffix("/key_upgrade_success.png") {
                return .data(englishWordmarkPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionE = makeMockSession()
        defer { sessionE.invalidateAndCancel() }
        let serviceE = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v25_key_change_miss", isDirectory: true))
        defer { serviceE.clearAllCaches() }

        let keyUpgradeVideo = CmsVideo(id: "v25_key_upgrade", title: "孤城迷雾", year: "2025", area: "美国", tag: "悬疑")
        // 1) Genuine empty miss with empty key caches miss
        let missFirst = await serviceE.resolveLogo(
            for: keyUpgradeVideo,
            tmdbApiKey: "",
            isPrivate: false,
            session: sessionE,
            ignoreMissCache: false
        )
        XCTAssertNil(missFirst)

        // 2) Flip mock to serve valid logo; same empty key + ignoreMissCache: false still hits missCache
        serveLogoNow.value = true
        let cachedMissHit = await serviceE.resolveLogo(
            for: keyUpgradeVideo,
            tmdbApiKey: "",
            isPrivate: false,
            session: sessionE,
            ignoreMissCache: false
        )
        XCTAssertNil(cachedMissHit, "Unchanged key with ignoreMissCache: false should honor genuine empty missCache")

        // 3) API key change ("" -> "v25_new_api_key") automatically bypasses & clears missCache
        let afterKeyChange = await serviceE.resolveLogo(
            for: keyUpgradeVideo,
            tmdbApiKey: "v25_new_api_key",
            isPrivate: false,
            session: sessionE,
            ignoreMissCache: false
        )
        XCTAssertNotNil(afterKeyChange, "Changing TMDB API key from empty to configured must immediately retry and succeed")
        XCTAssertTrue(afterKeyChange?.sourceUrl.contains("/key_upgrade_success.png") == true)

        // 4) Same key + ignoreMissCache: true also immediately retries past a cached miss
        let ignoreMissVideo = CmsVideo(id: "v25_ignore_miss", title: "星尘回响", year: "2025", area: "美国", tag: "科幻")
        serveLogoNow.value = false
        V25MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                if !serveLogoNow.value {
                    return .json(["results": []])
                }
                return .json([
                    "results": [[
                        "id": 25007,
                        "media_type": "movie",
                        "title": "星尘回响",
                        "original_title": "Backrooms",
                        "original_language": "en",
                        "origin_country": ["US"],
                        "release_date": "2025-12-01",
                        "popularity": 85.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/25007/images") {
                return .json([
                    "logos": [[
                        "file_path": "/ignore_miss_success.png",
                        "iso_639_1": "en",
                        "width": 640,
                        "height": 180,
                        "aspect_ratio": 3.55,
                        "vote_average": 6.5,
                        "vote_count": 20,
                    ]],
                ])
            }
            if url.path.hasSuffix("/ignore_miss_success.png") {
                return .data(englishWordmarkPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }
        let missSameKey = await serviceE.resolveLogo(
            for: ignoreMissVideo,
            tmdbApiKey: "v25_new_api_key",
            isPrivate: false,
            session: sessionE,
            ignoreMissCache: false
        )
        XCTAssertNil(missSameKey)
        serveLogoNow.value = true
        let forcedRetry = await serviceE.resolveLogo(
            for: ignoreMissVideo,
            tmdbApiKey: "v25_new_api_key",
            isPrivate: false,
            session: sessionE,
            ignoreMissCache: true
        )
        XCTAssertNotNil(forcedRetry, "ignoreMissCache: true must immediately bypass missCache and succeed")
        XCTAssertTrue(forcedRetry?.sourceUrl.contains("/ignore_miss_success.png") == true)
    }
    #endif

    // MARK: - 2. Poster-First Anti-Still Key-Art, Bayesian Popularity & HeroPosterSelectionWindow

    func testV25PosterFirstAntiStillNearSquareBayesianKeyArtAndHeroSelectionWindow() async {
        // 2A. .nearSquare (0.90, 0.96, 1.10) STRICTLY prefers rawPosters over 4K textless rawBackdrops
        let postersVs4kStillsJson: [String: Any] = [
            "posters": [
                [
                    "file_path": "/official_poster_2x3.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1000,
                    "height": 1500,
                    "aspect_ratio": 0.667,
                    "vote_average": 6.2,
                    "vote_count": 5,
                ],
            ],
            "backdrops": [
                [
                    "file_path": "/still_4k_4x3.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3200,
                    "height": 2400,
                    "aspect_ratio": 1.333,
                    "vote_average": 9.8,
                    "vote_count": 60,
                ],
                [
                    "file_path": "/still_4k_16x9.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3840,
                    "height": 2160,
                    "aspect_ratio": 1.778,
                    "vote_average": 9.5,
                    "vote_count": 40,
                ],
            ],
        ]
        for nearSquareAspect in [0.90, 0.96, 1.10] {
            XCTAssertEqual(
                TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                    fromImagesJson: postersVs4kStillsJson,
                    preferPortrait: nearSquareAspect < 1.0,
                    targetAspectRatio: nearSquareAspect
                ),
                "/official_poster_2x3.jpg",
                ".nearSquare (\(nearSquareAspect)) must strictly pick rawPosters over 4K textless rawBackdrops"
            )
        }

        // Even when rawPosters only has tagged posters, .nearSquare still picks rawPosters before rawBackdrops
        let taggedPosterVsBackdropJson: [String: Any] = [
            "posters": [
                [
                    "file_path": "/official_tagged_zh_poster.jpg",
                    "iso_639_1": "zh",
                    "width": 1000,
                    "height": 1500,
                    "aspect_ratio": 0.667,
                    "vote_average": 6.0,
                    "vote_count": 4,
                ],
            ],
            "backdrops": [
                [
                    "file_path": "/still_4k_fallback.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3840,
                    "height": 2160,
                    "aspect_ratio": 1.778,
                    "vote_average": 9.0,
                    "vote_count": 30,
                ],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: taggedPosterVsBackdropJson,
                preferPortrait: false,
                targetAspectRatio: 1.10
            ),
            "/official_tagged_zh_poster.jpg",
            ".nearSquare must prefer official rawPosters even when only tagged posters exist"
        )

        // Falls back to rawBackdrops ONLY when rawPosters is empty
        let emptyPostersFallbackJson: [String: Any] = [
            "posters": [],
            "backdrops": [
                [
                    "file_path": "/fallback_backdrop_4x3.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1600,
                    "height": 1200,
                    "aspect_ratio": 1.333,
                    "vote_average": 7.2,
                    "vote_count": 12,
                ],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: emptyPostersFallbackJson,
                preferPortrait: true,
                targetAspectRatio: 0.96
            ),
            "/fallback_backdrop_4x3.jpg",
            ".nearSquare must fall back to rawBackdrops ONLY when rawPosters is empty"
        )

        // 2B. Bayesian vote_count popularity scoring defeats 0-vote & 1-vote 10.0 4K stills while preserving V24 1.46 aspect test
        let score20 = TmdbNetworkCoordinator.tmdbKeyArtBayesianPopularityScore(voteAverage: 5.5, voteCount: 20)
        let score8 = TmdbNetworkCoordinator.tmdbKeyArtBayesianPopularityScore(voteAverage: 5.3, voteCount: 8)
        let score1At10 = TmdbNetworkCoordinator.tmdbKeyArtBayesianPopularityScore(voteAverage: 10.0, voteCount: 1)
        let score0At10 = TmdbNetworkCoordinator.tmdbKeyArtBayesianPopularityScore(voteAverage: 10.0, voteCount: 0)
        let score0At0 = TmdbNetworkCoordinator.tmdbKeyArtBayesianPopularityScore(voteAverage: 0.0, voteCount: 0)
        XCTAssertGreaterThan(score20, score8)
        XCTAssertGreaterThan(score8, score1At10)
        XCTAssertGreaterThan(score1At10, score0At10)
        XCTAssertGreaterThan(score0At10, score0At0)

        // 8-vote 5.3 1080p official Key-Art beats 0-vote 4K random still
        let keyArt8VotesVs0Vote4k: [String: Any] = [
            "backdrops": [
                [
                    "file_path": "/random_still_4k_0vote.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3840,
                    "height": 2160,
                    "aspect_ratio": 1.778,
                    "vote_average": 0.0,
                    "vote_count": 0,
                ],
                [
                    "file_path": "/official_keyart_1080p_8votes.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1920,
                    "height": 1080,
                    "aspect_ratio": 1.778,
                    "vote_average": 5.3,
                    "vote_count": 8,
                ],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: keyArt8VotesVs0Vote4k,
                preferPortrait: false,
                targetAspectRatio: 1.78
            ),
            "/official_keyart_1080p_8votes.jpg",
            "8-vote 5.3 1080p official Key-Art must beat 0-vote 4K still"
        )

        // 20-vote 5.5 1080p official Key-Art beats BOTH 0-vote 4K still AND 1-vote 10.0 4K still
        let keyArt20VotesVs1Vote4k: [String: Any] = [
            "backdrops": [
                [
                    "file_path": "/random_still_4k_0vote.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3840,
                    "height": 2160,
                    "aspect_ratio": 1.778,
                    "vote_average": 10.0,
                    "vote_count": 0,
                ],
                [
                    "file_path": "/noise_still_4k_1vote_10.jpg",
                    "iso_639_1": NSNull(),
                    "width": 3840,
                    "height": 2160,
                    "aspect_ratio": 1.778,
                    "vote_average": 10.0,
                    "vote_count": 1,
                ],
                [
                    "file_path": "/official_keyart_1080p_20votes.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1920,
                    "height": 1080,
                    "aspect_ratio": 1.778,
                    "vote_average": 5.5,
                    "vote_count": 20,
                ],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: keyArt20VotesVs1Vote4k,
                preferPortrait: false,
                targetAspectRatio: 1.78
            ),
            "/official_keyart_1080p_20votes.jpg",
            "20-vote 5.5 1080p official Key-Art must beat 1-vote 10.0 4K still"
        )

        // Preserve V24 1.46 aspect-fit preference (4:3 10 votes vs 16:9 18 votes)
        let v24AspectPreservedJson: [String: Any] = [
            "backdrops": [
                [
                    "file_path": "/backdrop_4x3.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1600,
                    "height": 1200,
                    "aspect_ratio": 1.333,
                    "vote_average": 8.2,
                    "vote_count": 10,
                ],
                [
                    "file_path": "/backdrop_16x9.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1920,
                    "height": 1080,
                    "aspect_ratio": 1.778,
                    "vote_average": 8.9,
                    "vote_count": 18,
                ],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: v24AspectPreservedJson,
                preferPortrait: false,
                targetAspectRatio: 1.46
            ),
            "/backdrop_4x3.jpg",
            "V24 1.46 aspect fit (4:3 10 votes vs 16:9 18 votes) must remain preserved"
        )

        // 2C. HeroPosterSelectionWindow constants, priority ranks & concurrent bounded selection
        XCTAssertEqual(HeroPosterSelectionWindow.defaultWindowSeconds, 1.4, accuracy: 1e-6)
        XCTAssertEqual(HeroPosterChannel.tmdb.priorityRank, 500)
        XCTAssertEqual(HeroPosterChannel.doubanOfficial.priorityRank, 400)
        XCTAssertEqual(HeroPosterChannel.bilibili.priorityRank, 300)
        XCTAssertEqual(HeroPosterChannel.tencent.priorityRank, 300)
        XCTAssertEqual(HeroPosterChannel.iqiyi.priorityRank, 300)
        XCTAssertEqual(HeroPosterChannel.baiduBaike.priorityRank, 200)
        XCTAssertEqual(HeroPosterChannel.doubanStill.priorityRank, 100)
        XCTAssertGreaterThan(HeroPosterChannel.tmdb.priorityRank, HeroPosterChannel.doubanOfficial.priorityRank)
        XCTAssertGreaterThan(HeroPosterChannel.doubanOfficial.priorityRank, HeroPosterChannel.bilibili.priorityRank)
        XCTAssertGreaterThan(HeroPosterChannel.iqiyi.priorityRank, HeroPosterChannel.baiduBaike.priorityRank)
        XCTAssertGreaterThan(HeroPosterChannel.baiduBaike.priorityRank, HeroPosterChannel.doubanStill.priorityRank)

        // Empty channels -> nil
        let emptyChannels: [(HeroPosterChannel, @Sendable () async -> String?)] = []
        let emptyWinner = await HeroPosterSelectionWindow.selectBest(windowSeconds: 0.2, channels: emptyChannels)
        XCTAssertNil(emptyWinner)

        // Fast .tmdb short-circuits immediately without waiting full 1.4s window
        let tmdbStart = CFAbsoluteTimeGetCurrent()
        let fastTmdbChannels: [(HeroPosterChannel, @Sendable () async -> String?)] = [
            (.tmdb, {
                try? await Task.sleep(nanoseconds: 20_000_000)
                return "tmdb_poster"
            }),
            (.doubanOfficial, {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return "douban_slow"
            }),
        ]
        let fastTmdbWinner = await HeroPosterSelectionWindow.selectBest(
            windowSeconds: HeroPosterSelectionWindow.defaultWindowSeconds,
            channels: fastTmdbChannels
        )
        let tmdbElapsed = CFAbsoluteTimeGetCurrent() - tmdbStart
        XCTAssertEqual(fastTmdbWinner?.channel, .tmdb)
        XCTAssertEqual(fastTmdbWinner?.value, "tmdb_poster")
        XCTAssertLessThan(tmdbElapsed, 0.6, "Fast .tmdb must short-circuit immediately without waiting full 1.4s window")

        // Slower .doubanOfficial beats immediate .baiduBaike & .doubanStill inside window
        let windowRaceChannels: [(HeroPosterChannel, @Sendable () async -> String?)] = [
            (.tmdb, {
                try? await Task.sleep(nanoseconds: 40_000_000)
                return nil
            }),
            (.doubanStill, { "douban_still_instant" }),
            (.baiduBaike, { "baike_instant" }),
            (.doubanOfficial, {
                try? await Task.sleep(nanoseconds: 120_000_000)
                return "douban_official_winner"
            }),
        ]
        let windowSelector = HeroPosterSelectionWindow(windowSeconds: 0.6)
        let windowWinner = await windowSelector.selectBest(channels: windowRaceChannels)
        XCTAssertEqual(windowWinner?.channel, .doubanOfficial, "Higher-priority .doubanOfficial must beat faster .baiduBaike and .doubanStill")
        XCTAssertEqual(windowWinner?.value, "douban_official_winner")

        // Post-window wait: when fast channels return nil before window expires, late valid winner still resolves
        let postWindowChannels: [(HeroPosterChannel, @Sendable () async -> String?)] = [
            (.tmdb, { nil }),
            (.baiduBaike, { nil }),
            (.doubanOfficial, {
                try? await Task.sleep(nanoseconds: 220_000_000)
                return "late_douban_official"
            }),
        ]
        let postWindowWinner = await HeroPosterSelectionWindow.selectBest(
            windowSeconds: 0.08,
            channels: postWindowChannels
        )
        XCTAssertEqual(postWindowWinner?.channel, .doubanOfficial, "Post-window wait must resolve late valid candidate when fast channels return nil")
        XCTAssertEqual(postWindowWinner?.value, "late_douban_official")
    }

    // MARK: - 3. Duo Outer Large Left-Aligned & Landscape Full Left-Aligned Hero Editorial Spec

    func testV25HeroEditorialLayoutSpecAcrossAllDuoAndStandardPostures() {
        // 3A. .duoOuterCompact (trailing rail & mirrored leading rail)
        let outerTrailing = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaRight: 84.0
        )
        XCTAssertEqual(outerTrailing.posture, .duoOuterCompact)
        let outerTrailingSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
            for: outerTrailing,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0
        )
        XCTAssertTrue(outerTrailingSpec.isLeftAligned)
        XCTAssertTrue(outerTrailingSpec.alignPageIndicatorLeading)
        XCTAssertEqual(outerTrailingSpec.leadingMargin, 20.0, accuracy: 1e-6)
        XCTAssertEqual(outerTrailingSpec.trailingMargin, 96.0, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(outerTrailingSpec.maxTitleWidth, 356.0 + 1e-6)
        XCTAssertEqual(outerTrailingSpec.maxTitleWidth, 356.0, accuracy: 1e-6) // usableW = 482 - 20 - 96 = 366 -> capped to 356
        XCTAssertEqual(outerTrailingSpec.maxTitleHeight, 96.0, accuracy: 1e-6)
        XCTAssertEqual(outerTrailingSpec.fallbackMaxFontSize, 38.0, accuracy: 1e-6)

        // Mirrored leading rail on .duoOuterCompact
        let outerLeading = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )
        let outerLeadingSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
            for: outerLeading,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )
        XCTAssertTrue(outerLeadingSpec.isLeftAligned)
        XCTAssertTrue(outerLeadingSpec.alignPageIndicatorLeading)
        XCTAssertEqual(outerLeadingSpec.leadingMargin, 96.0, accuracy: 1e-6)
        XCTAssertEqual(outerLeadingSpec.trailingMargin, 20.0, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(outerLeadingSpec.maxTitleWidth, 356.0 + 1e-6)
        XCTAssertEqual(outerLeadingSpec.maxTitleHeight, 96.0, accuracy: 1e-6)
        XCTAssertEqual(outerLeadingSpec.fallbackMaxFontSize, 38.0, accuracy: 1e-6)

        // 3B. .duoInnerLandscape (Home clearsVerticalRail: true vs Detail clearsVerticalRail: false)
        let innerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0
        )
        XCTAssertEqual(innerLandscape.posture, .duoInnerLandscape)
        let innerHomeSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
            for: innerLandscape,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            clearsVerticalRail: true
        )
        XCTAssertTrue(innerHomeSpec.isLeftAligned)
        XCTAssertTrue(innerHomeSpec.alignPageIndicatorLeading)
        XCTAssertEqual(innerHomeSpec.leadingMargin, 20.0, accuracy: 1e-6)
        XCTAssertEqual(innerHomeSpec.trailingMargin, 96.0, accuracy: 1e-6)
        XCTAssertEqual(innerHomeSpec.maxTitleWidth, 560.0, accuracy: 1e-6)
        XCTAssertEqual(innerHomeSpec.maxTitleHeight, 104.0, accuracy: 1e-6)
        XCTAssertEqual(innerHomeSpec.fallbackMaxFontSize, 42.0, accuracy: 1e-6)

        let innerDetailSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
            for: innerLandscape,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            clearsVerticalRail: false
        )
        XCTAssertTrue(innerDetailSpec.isLeftAligned)
        XCTAssertTrue(innerDetailSpec.alignPageIndicatorLeading)
        XCTAssertEqual(innerDetailSpec.leadingMargin, 24.0, accuracy: 1e-6, "Detail clearsVerticalRail: false must use 24.0pt leadingMargin")
        XCTAssertEqual(innerDetailSpec.trailingMargin, 24.0, accuracy: 1e-6)
        XCTAssertEqual(innerDetailSpec.maxTitleWidth, 560.0, accuracy: 1e-6)
        XCTAssertEqual(innerDetailSpec.maxTitleHeight, 104.0, accuracy: 1e-6)
        XCTAssertEqual(innerDetailSpec.fallbackMaxFontSize, 42.0, accuracy: 1e-6)

        // 3C. .duoOuterLandscape (Home clearsVerticalRail: true & Detail clearsVerticalRail: false)
        let outerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaRight: 84.0
        )
        XCTAssertEqual(outerLandscape.posture, .duoOuterLandscape)
        let outerLandHomeSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
            for: outerLandscape,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            clearsVerticalRail: true
        )
        XCTAssertTrue(outerLandHomeSpec.isLeftAligned)
        XCTAssertTrue(outerLandHomeSpec.alignPageIndicatorLeading)
        XCTAssertEqual(outerLandHomeSpec.leadingMargin, 20.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandHomeSpec.trailingMargin, 96.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandHomeSpec.maxTitleWidth, 440.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandHomeSpec.maxTitleHeight, 104.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandHomeSpec.fallbackMaxFontSize, 42.0, accuracy: 1e-6)

        // 3D. Portrait, Tabletop, Book & Straight Phone MUST remain centered
        let innerPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false
        )
        XCTAssertEqual(innerPortrait.posture, .duoInnerPortrait)
        let innerPortraitSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(for: innerPortrait)
        XCTAssertFalse(innerPortraitSpec.isLeftAligned, ".duoInnerPortrait must stay centered")
        XCTAssertFalse(innerPortraitSpec.alignPageIndicatorLeading)

        let tabletop = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            simulatedOverride: .duoTabletop
        )
        XCTAssertTrue(tabletop.isDuoTabletop)
        let tabletopSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(for: tabletop)
        XCTAssertFalse(tabletopSpec.isLeftAligned, ".duoTabletop must stay centered")
        XCTAssertFalse(tabletopSpec.alignPageIndicatorLeading)

        let book = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            simulatedOverride: .duoBookFolded
        )
        XCTAssertTrue(book.isDuoBook)
        let bookSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(for: book)
        XCTAssertFalse(bookSpec.isLeftAligned, ".duoBookFolded must stay centered")
        XCTAssertFalse(bookSpec.alignPageIndicatorLeading)

        let straightPhone = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 393.0,
            boundsHeight: 852.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 59.0,
            safeAreaBottom: 34.0
        )
        XCTAssertEqual(straightPhone.posture, .compactPhone)
        let phoneSpec = DuoPostureLayoutMath.heroEditorialLayoutSpec(for: straightPhone)
        XCTAssertFalse(phoneSpec.isLeftAligned, ".compactPhone must stay centered")
        XCTAssertFalse(phoneSpec.alignPageIndicatorLeading)
    }

    // MARK: - 4. Bottom-Right Camera Occlusion, Orientation Hint & Dock Lift

    func testV25BottomEdgeCameraOcclusionOrientationHintAndDockElevation() {
        // Exact V25 bottom-camera constants
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerBottomCameraRailClearance, 104.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterLandscapeBottomCameraRailClearance, 90.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoBottomCameraVerticalRailLowerBias, 0.38, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoBottomEdgeOcclusionMinYFraction, 0.55, accuracy: 1e-6)

        // 4A. bottomEdgeOcclusionUnion captures lower-half (minY >= h * 0.55) .bottomEdgeCameraOcclusion & ignores upper-half;
        //     topEdgeOcclusionUnion ignores .bottomEdgeCameraOcclusion
        let upperInvalidBottom = DuoLayoutRect(x: 860.0, y: 120.0, width: 64.0, height: 48.0) // minY = 120 < 678 * 0.55 (372.9)
        let lowerCamA = DuoLayoutRect(x: 874.0, y: 586.0, width: 56.0, height: 56.0)
        let lowerCamB = DuoLayoutRect(x: 840.0, y: 610.0, width: 44.0, height: 40.0)
        let topCam = DuoLayoutRect(x: 860.0, y: 20.0, width: 64.0, height: 48.0)
        let mixedRegions: [DuoReservedRegion] = [
            DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: topCam),
            DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: upperInvalidBottom),
            DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: lowerCamA),
            DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: lowerCamB),
        ]
        let bottomUnion = DuoPostureLayoutMath.bottomEdgeOcclusionUnion(from: mixedRegions, boundsHeight: 678.0)
        XCTAssertEqual(bottomUnion, lowerCamA.union(lowerCamB), "bottomEdgeOcclusionUnion must merge only lower-half .bottomEdgeCameraOcclusion rects")
        let topUnion = DuoPostureLayoutMath.topEdgeOcclusionUnion(from: mixedRegions, boundsHeight: 678.0)
        XCTAssertEqual(topUnion, topCam, "topEdgeOcclusionUnion must ignore .bottomEdgeCameraOcclusion rects")

        // 4B. Explicit .bottomEdgeCameraOcclusion across Inner Landscape, Book, Outer Landscape & Outer Compact -> zero overlap
        let innerBottomCam = DuoLayoutRect(x: 870.0, y: 578.0, width: 64.0, height: 64.0) // h - minY + 12 = 112 >= 104
        let innerWithBottomOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: innerBottomCam),
            ]
        )
        XCTAssertEqual(innerWithBottomOcc.posture, .duoInnerLandscape)
        XCTAssertTrue(innerWithBottomOcc.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertEqual(innerWithBottomOcc.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(innerWithBottomOcc.statusHeaderGeometry.verticalRailBottomClearance, 104.0)
        XCTAssertEqual(innerWithBottomOcc.statusHeaderGeometry.verticalRailBottomClearance, (678.0 - 578.0) + 12.0, accuracy: 1e-6)
        XCTAssertFalse(
            innerWithBottomOcc.verticalSideDockRect.intersects(innerBottomCam),
            "Inner landscape vertical dock must NEVER intersect bottom-right camera occlusion"
        )
        XCTAssertLessThanOrEqual(
            innerWithBottomOcc.verticalSideDockRect.maxY,
            innerBottomCam.minY - 12.0 + 1e-6,
            "Inner landscape vertical dock maxY must keep >= 12pt margin above bottom camera"
        )

        // Book vertical fold with explicit bottom-right camera occlusion
        let bookWithBottomOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: innerBottomCam),
            ],
            simulatedOverride: .duoBookFolded
        )
        XCTAssertTrue(bookWithBottomOcc.isDuoBook)
        XCTAssertTrue(bookWithBottomOcc.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertEqual(bookWithBottomOcc.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(bookWithBottomOcc.statusHeaderGeometry.verticalRailBottomClearance, 104.0)
        XCTAssertFalse(bookWithBottomOcc.verticalSideDockRect.intersects(innerBottomCam))
        XCTAssertLessThanOrEqual(bookWithBottomOcc.verticalSideDockRect.maxY, innerBottomCam.minY - 12.0 + 1e-6)

        // Outer Landscape with explicit bottom-right camera occlusion (compact floor >= 90pt)
        let outerLandBottomCam = DuoLayoutRect(x: 604.0, y: 400.0, width: 56.0, height: 56.0) // 482 - 400 + 12 = 94 >= 90
        let outerLandWithBottomOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: outerLandBottomCam),
            ]
        )
        XCTAssertEqual(outerLandWithBottomOcc.posture, .duoOuterLandscape)
        XCTAssertTrue(outerLandWithBottomOcc.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertEqual(outerLandWithBottomOcc.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(outerLandWithBottomOcc.statusHeaderGeometry.verticalRailBottomClearance, 90.0)
        XCTAssertFalse(outerLandWithBottomOcc.verticalSideDockRect.intersects(outerLandBottomCam))
        XCTAssertLessThanOrEqual(outerLandWithBottomOcc.verticalSideDockRect.maxY, outerLandBottomCam.minY - 12.0 + 1e-6)

        // Outer Compact with explicit bottom-right camera occlusion
        let outerCompactBottomCam = DuoLayoutRect(x: 410.0, y: 586.0, width: 56.0, height: 56.0)
        let outerCompactWithBottomOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: outerCompactBottomCam),
            ]
        )
        XCTAssertEqual(outerCompactWithBottomOcc.posture, .duoOuterCompact)
        XCTAssertTrue(outerCompactWithBottomOcc.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertEqual(outerCompactWithBottomOcc.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(outerCompactWithBottomOcc.statusHeaderGeometry.verticalRailBottomClearance, 104.0)
        XCTAssertFalse(outerCompactWithBottomOcc.verticalSideDockRect.intersects(outerCompactBottomCam))
        XCTAssertLessThanOrEqual(outerCompactWithBottomOcc.verticalSideDockRect.maxY, outerCompactBottomCam.minY - 12.0 + 1e-6)

        // 4C. Orientation hint .landscapeLeft (trailing rail, empty detectedReservedRegions) elevates clearance & 0.38 bias,
        //     while .landscapeRight & .unknown preserve V23/V24 baseline 0.62 / 0.58
        let innerLandscapeLeft = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            interfaceOrientation: .landscapeLeft
        )
        XCTAssertTrue(innerLandscapeLeft.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertGreaterThanOrEqual(innerLandscapeLeft.statusHeaderGeometry.verticalRailBottomClearance, 104.0)
        XCTAssertEqual(innerLandscapeLeft.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)

        let outerLandscapeLeft = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaRight: 84.0,
            interfaceOrientation: .landscapeLeft
        )
        XCTAssertTrue(outerLandscapeLeft.statusHeaderGeometry.hasBottomRightCameraAvoidance)
        XCTAssertGreaterThanOrEqual(outerLandscapeLeft.statusHeaderGeometry.verticalRailBottomClearance, 90.0)
        XCTAssertEqual(outerLandscapeLeft.statusHeaderGeometry.verticalRailLowerBias, 0.38, accuracy: 1e-6)

        // .landscapeRight & .unknown preserve baseline 0.62 (inner) & 0.58 (outer landscape)
        for nonAvoidOrientation in [DuoInterfaceOrientationHint.landscapeRight, .unknown] {
            let innerBaseline = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 950.0,
                boundsHeight: 678.0,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                safeAreaRight: 84.0,
                interfaceOrientation: nonAvoidOrientation
            )
            XCTAssertFalse(innerBaseline.statusHeaderGeometry.hasBottomRightCameraAvoidance)
            XCTAssertEqual(innerBaseline.statusHeaderGeometry.verticalRailLowerBias, 0.62, accuracy: 1e-6)

            let outerLandBaseline = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 678.0,
                boundsHeight: 482.0,
                isPadIdiom: false,
                horizontalRegular: false,
                verticalCompact: true,
                safeAreaRight: 84.0,
                interfaceOrientation: nonAvoidOrientation
            )
            XCTAssertFalse(outerLandBaseline.statusHeaderGeometry.hasBottomRightCameraAvoidance)
            XCTAssertEqual(outerLandBaseline.statusHeaderGeometry.verticalRailLowerBias, 0.58, accuracy: 1e-6)
        }

        // Mirrored leading rail with .landscapeLeft does NOT trigger trailing bottom-right avoidance
        XCTAssertFalse(
            DuoPostureLayoutMath.hasBottomRightCameraAvoidance(
                posture: .duoInnerLandscape,
                partialFoldMode: .none,
                verticalBarEdge: .leading,
                interfaceOrientation: .landscapeLeft,
                bottomEdgeOcclusionRect: .zero
            )
        )

        // 4D. bottomFloatingDockBottomMargin lifts centered bottom dock strictly above .bottomEdgeCameraOcclusion
        let tabletopCam = DuoLayoutRect(x: 290.0, y: 866.0, width: 98.0, height: 54.0) // lift = (950 - 866) + 12 = 96pt
        let tabletopWithOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaBottom: 20.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: tabletopCam),
            ],
            simulatedOverride: .duoTabletop
        )
        let tabletopLift = DuoPostureLayoutMath.bottomFloatingDockBottomMargin(
            for: tabletopWithOcc,
            safeAreaBottom: 20.0,
            isCompactLandscape: false
        )
        XCTAssertEqual(tabletopLift, (950.0 - 866.0) + 12.0, accuracy: 1e-6)
        XCTAssertGreaterThan(tabletopLift, 950.0 - tabletopCam.minY)

        let innerPortraitWithOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaBottom: 20.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: tabletopCam),
            ]
        )
        let innerPortraitLift = DuoPostureLayoutMath.bottomFloatingDockBottomMargin(
            for: innerPortraitWithOcc,
            safeAreaBottom: 20.0,
            isCompactLandscape: false
        )
        XCTAssertEqual(innerPortraitLift, (950.0 - 866.0) + 12.0, accuracy: 1e-6)

        // Without bottom occlusion, exact baseline margins are preserved
        let innerPortraitClean = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaBottom: 34.0
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.bottomFloatingDockBottomMargin(
                for: innerPortraitClean,
                safeAreaBottom: 34.0,
                isCompactLandscape: false
            ),
            20.0,
            accuracy: 1e-6,
            "Baseline regular bottom floating dock margin must remain max(safeBottom - 14, 12)"
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.bottomFloatingDockBottomMargin(
                for: innerPortraitClean,
                safeAreaBottom: 20.0,
                isCompactLandscape: true
            ),
            14.0,
            accuracy: 1e-6,
            "Baseline compact landscape bottom floating dock margin must remain max(safeBottom - 6, 10)"
        )
    }

    // MARK: - 6. Version 0.8.6 Consistency Across MediaLibraryConnectors & AiOAuthCoordinator

    func testV25Version086FallbacksAndCopilotHeaders() {
        let bundled = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let version = ExternalMediaLibraryDispatcher.clientAppVersion
        if bundled.isEmpty {
            XCTAssertEqual(version, "0.8.12", "CLI/SwiftPM fallback clientAppVersion must be 0.8.12")
        } else {
            XCTAssertEqual(version, bundled, "clientAppVersion must match host Bundle.main CFBundleShortVersionString")
            if Bundle.main.bundleIdentifier == "com.pilipala.marcoMovie" {
                XCTAssertEqual(version, "0.8.12", "Hosted MarcoMovieIOS Info.plist version must be 0.8.12")
            }
        }

        let authHeader = ExternalMediaLibraryDispatcher.embyAuthorizationHeader(
            deviceId: "v25-duo-device",
            token: "v25-emby-tok"
        )
        XCTAssertTrue(authHeader.contains("Version=\"\(version)\""))
        if bundled.isEmpty || Bundle.main.bundleIdentifier == "com.pilipala.marcoMovie" {
            XCTAssertTrue(authHeader.contains("Version=\"0.8.12\""))
            XCTAssertFalse(authHeader.contains("Version=\"0.8.9\""))
        }

        let copilot = AiOAuthCoordinator.copilotHeaders()
        XCTAssertEqual(copilot["Editor-Version"], "MarcoMovie/0.8.12")
        XCTAssertEqual(copilot["Editor-Plugin-Version"], "MarcoMovie/0.8.12")
        XCTAssertEqual(copilot["Copilot-Integration-Id"], "vscode-chat")
    }
}
