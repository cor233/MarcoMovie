// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — Franchise Attribution Engine, v2 Curated Cache & TMDB ClearLogo/Backdrop Tests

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
#if canImport(Vision)
import Vision
#endif

// MARK: - Isolated Offline Mock URLProtocol

private struct FranchiseTmdbMockReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?

    static func json(_ object: Any, statusCode: Int = 200) -> FranchiseTmdbMockReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return FranchiseTmdbMockReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            error: nil
        )
    }

    static func text(
        _ text: String,
        statusCode: Int = 200,
        contentType: String = "text/html; charset=utf-8"
    ) -> FranchiseTmdbMockReply {
        FranchiseTmdbMockReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: Data(text.utf8),
            error: nil
        )
    }

    static func data(
        _ body: Data,
        statusCode: Int = 200,
        contentType: String = "image/png"
    ) -> FranchiseTmdbMockReply {
        FranchiseTmdbMockReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: body,
            error: nil
        )
    }

    static func fail(_ code: URLError.Code) -> FranchiseTmdbMockReply {
        FranchiseTmdbMockReply(statusCode: 0, headers: [:], body: Data(), error: code)
    }
}

private final class FranchiseTmdbMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> FranchiseTmdbMockReply)?
    private static var recordedURLs: [String] = []

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> FranchiseTmdbMockReply)?) {
        lock.lock()
        handler = newHandler
        recordedURLs = []
        lock.unlock()
    }

    static func allRecordedURLs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        if let abs = request.url?.absoluteString {
            Self.recordedURLs.append(abs)
        }
        let activeHandler = Self.handler
        Self.lock.unlock()

        let reply = activeHandler?(request) ?? FranchiseTmdbMockReply.text("Not Found", statusCode: 404)
        if let errCode = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(errCode))
            return
        }
        let fallbackUrl = URL(string: "https://mock.franchise.test/")!
        let url = request.url ?? fallbackUrl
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

private final class FranchiseLockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var valueStorage: T

    init(_ value: T) {
        self.valueStorage = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&valueStorage)
    }
}

// MARK: - Franchise Attribution & TMDB ClearLogo / Backdrop Test Suite

final class FranchiseAttributionAndTmdbClearLogoTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSFranchiseTmdbTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        FranchiseTmdbMockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        CuratedDiscoveryService.resetCache()
    }

    override func tearDownWithError() throws {
        FranchiseTmdbMockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        CuratedDiscoveryService.resetCache()
        if let root = tempRoot {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FranchiseTmdbMockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeTransparentLogoPng(width: Int, height: Int) throws -> Data {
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
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        let padX = CGFloat(width) * 0.1
        let padY = CGFloat(height) * 0.22
        ctx.fill(CGRect(x: padX, y: padY, width: CGFloat(width) - padX * 2, height: CGFloat(height) - padY * 2))
        let cg = try XCTUnwrap(ctx.makeImage())
        let mutable = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutable as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }

    #if canImport(CoreText)
    private func makeCoreTextWordmarkPng(
        lines: [String],
        fontSize: CGFloat = 62.0,
        yScale: CGFloat = 1.45,
        width: Int = 520,
        height: Int = 140
    ) throws -> Data {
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
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0]))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): NSNumber(value: -3.0),
        ]

        let ctLines = lines.map {
            CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attrs) as CFAttributedString)
        }
        var lineMetrics: [(line: CTLine, width: CGFloat, ascent: CGFloat, descent: CGFloat)] = []
        for line in ctLines {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            lineMetrics.append((line, w, ascent, descent))
        }

        ctx.saveGState()
        ctx.scaleBy(x: 1.0, y: yScale)
        ctx.textMatrix = .identity
        let scaledH = CGFloat(height) / yScale
        if lineMetrics.count == 1, let single = lineMetrics.first {
            let drawX = (CGFloat(width) - single.width) * 0.5
            let drawY = (scaledH - (single.ascent + single.descent)) * 0.5 + single.descent
            ctx.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(single.line, ctx)
        } else if !lineMetrics.isEmpty {
            let lineGap: CGFloat = fontSize * 0.25
            let totalH = lineMetrics.reduce(CGFloat(0)) { $0 + $1.ascent + $1.descent }
                + lineGap * CGFloat(max(0, lineMetrics.count - 1))
            var cursorTop = (scaledH + totalH) * 0.5
            for item in lineMetrics {
                let baselineY = cursorTop - item.ascent
                let drawX = (CGFloat(width) - item.width) * 0.5
                ctx.textPosition = CGPoint(x: drawX, y: baselineY)
                CTLineDraw(item.line, ctx)
                cursorTop = baselineY - item.descent - lineGap
            }
        }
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
    #endif

    // MARK: - 1. TMDB ClearLogo Original Primary, 400/404 -> w500 Fallback & Zero Breaker Trip

    func testTmdbClearLogoPrefersOriginalFallsBackToW500On400And404WithoutTrippingBreaker() async throws {
        XCTAssertEqual(TransparentLogoValidator.validationMaxPixelSize, 1280)

        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO) && canImport(Vision)
        let retinaLogoPng = try makeCoreTextWordmarkPng(
            lines: ["BLADE RUNNER", "2049"],
            fontSize: 72.0,
            yScale: 1.0,
            width: 800,
            height: 220
        )
        let w500BladeRunnerPng = try makeCoreTextWordmarkPng(
            lines: ["BLADE RUNNER", "2049"],
            fontSize: 48.0,
            yScale: 1.0,
            width: 520,
            height: 150
        )

        // 1A. Primary ClearLogo requests /t/p/original/ (NEVER /t/p/w1280/)
        let sawW1280 = FranchiseLockedBox(false)
        let sawOriginal = FranchiseLockedBox(false)
        let sawW500 = FranchiseLockedBox(false)

        FranchiseTmdbMockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Not Found", statusCode: 404) }
            if url.path.contains("/t/p/w1280/") {
                sawW1280.withLock { $0 = true }
                return .text("Bad Request", statusCode: 400)
            }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 60101,
                        "media_type": "movie",
                        "title": "银翼杀手2049",
                        "original_title": "Blade Runner 2049",
                        "original_language": "en",
                        "release_date": "2017-10-06",
                        "popularity": 90.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/60101/images") {
                return .json([
                    "logos": [
                        ["file_path": "/br2049_logo.png", "iso_639_1": "zh", "width": 1000, "height": 260, "vote_average": 9.1],
                    ],
                ])
            }
            if url.path.hasSuffix("/t/p/original/br2049_logo.png") {
                sawOriginal.withLock { $0 = true }
                return .data(retinaLogoPng, statusCode: 200, contentType: "image/png")
            }
            if url.path.hasSuffix("/t/p/w500/br2049_logo.png") {
                sawW500.withLock { $0 = true }
                return .data(w500BladeRunnerPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionA = makeMockSession()
        defer { sessionA.invalidateAndCancel() }
        let serviceA = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("tmdb_orig_ok", isDirectory: true))
        defer { serviceA.clearAllCaches() }

        let resolvedA = await serviceA.resolveLogo(
            for: CmsVideo(id: "t1", title: "银翼杀手2049", year: "2017", area: "美国", tag: "科幻"),
            tmdbApiKey: "unit_test_key",
            isPrivate: false,
            session: sessionA
        )
        XCTAssertNotNil(resolvedA)
        XCTAssertFalse(sawW1280.withLock { $0 }, "TMDB ClearLogo must NEVER request invalid /t/p/w1280/ bucket")
        XCTAssertTrue(sawW500.withLock { $0 }, "V21 TMDB ClearLogo must request fast /t/p/w500/ first")
        XCTAssertFalse(sawOriginal.withLock { $0 }, "When w500 succeeds, slow /t/p/original/ fallback should not be needed")
        XCTAssertEqual(resolvedA?.sourceUrl, "https://image.tmdb.org/t/p/w500/br2049_logo.png")
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image))

        // 1B. When /t/p/w500/ returns HTTP 400/404, NEVER trip .image breaker & immediately fall back to /t/p/original/
        for statusCode in [400, 404] {
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            let sawW500Fail = FranchiseLockedBox(false)
            let sawFallbackOriginal = FranchiseLockedBox(false)
            let movieId = 60200 + statusCode
            let title = statusCode == 400 ? "降临" : "火星救援"
            let originalTitle = statusCode == 400 ? "Arrival" : "The Martian"
            let fallbackLogoPng = try makeCoreTextWordmarkPng(
                lines: statusCode == 400 ? ["ARRIVAL"] : ["THE", "MARTIAN"],
                fontSize: statusCode == 400 ? 64.0 : 56.0,
                yScale: 1.0,
                width: 520,
                height: statusCode == 400 ? 150 : 180
            )
            let preVal = TransparentLogoValidator.validate(imageData: fallbackLogoPng, strict: false)
            XCTAssertTrue(preVal.isValid, "Fixture geometry invalid for \(originalTitle): \(preVal.reason)")
            let preOcr = LogoTitleContentVerifier.verify(
                imageData: fallbackLogoPng,
                targetTitle: title,
                originalTitle: originalTitle
            )
            XCTAssertTrue(preOcr.accepted, "Fixture OCR mismatch for \(originalTitle): \(preOcr.reason) recognized=\(preOcr.recognizedText)")

            FranchiseTmdbMockURLProtocol.setHandler { req in
                guard let url = req.url else { return .text("Not Found", statusCode: 404) }
                if url.path.contains("/3/search/multi") {
                    return .json([
                        "results": [[
                            "id": movieId,
                            "media_type": "movie",
                            "title": title,
                            "original_title": originalTitle,
                            "original_language": "en",
                            "release_date": "2016-11-11",
                            "popularity": 85.0,
                        ]],
                    ])
                }
                if url.path.contains("/3/movie/\(movieId)/images") {
                    return .json([
                        "logos": [
                            ["file_path": "/fb_\(statusCode).png", "iso_639_1": "zh", "width": 800, "height": 200, "vote_average": 8.9],
                        ],
                    ])
                }
                if url.path.hasSuffix("/t/p/w500/fb_\(statusCode).png") {
                    sawW500Fail.withLock { $0 = true }
                    return .text("Client Error \(statusCode)", statusCode: statusCode)
                }
                if url.path.hasSuffix("/t/p/original/fb_\(statusCode).png") {
                    sawFallbackOriginal.withLock { $0 = true }
                    return .data(fallbackLogoPng, statusCode: 200, contentType: "image/png")
                }
                return .text("Not Found", statusCode: 404)
            }

            let session = makeMockSession()
            defer { session.invalidateAndCancel() }
            let service = StylizedTitleLogoService(
                cacheDirectory: tempRoot.appendingPathComponent("tmdb_fb_\(statusCode)", isDirectory: true)
            )
            defer { service.clearAllCaches() }

            let resolved = await service.resolveLogo(
                for: CmsVideo(id: "fb_\(statusCode)", title: title, year: "2016", area: "美国", tag: "科幻"),
                tmdbApiKey: "unit_test_key",
                isPrivate: false,
                session: session
            )
            XCTAssertNotNil(resolved, "HTTP \(statusCode) on /t/p/w500/ must immediately fall back to /t/p/original/")
            XCTAssertTrue(sawW500Fail.withLock { $0 })
            XCTAssertTrue(sawFallbackOriginal.withLock { $0 })
            XCTAssertEqual(resolved?.sourceUrl, "https://image.tmdb.org/t/p/original/fb_\(statusCode).png")
            XCTAssertFalse(
                TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image),
                "HTTP \(statusCode) must NEVER trip .image circuit breaker"
            )
            XCTAssertTrue(TmdbNetworkCoordinator.shared.isImageLikelyReachable())
        }
        #endif

        // 1C. Even when direct image.tmdb.org fails with transport error and media.themoviedb.org returns HTTP 400/404,
        //     the 4xx client response proves CDN reachability and MUST NOT trip .image breaker!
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
        let coord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedNet
        )
        coord.setMirrorOverrides(apiMirror: "", imageMirror: "")
        coord.recordSuccess(for: .api)

        let backupHost = ["media", "themoviedb.org"].joined(separator: ".")
        for statusCode in [400, 404] {
            let sawBackup4xx = FranchiseLockedBox(false)
            FranchiseTmdbMockURLProtocol.setHandler { req in
                let host = req.url?.host?.lowercased() ?? ""
                if host == "image.tmdb.org" {
                    return .fail(.cannotConnectToHost)
                }
                if host == backupHost {
                    sawBackup4xx.withLock { $0 = true }
                    return .text("Client Error \(statusCode)", statusCode: statusCode)
                }
                return .text("Not Found", statusCode: 404)
            }

            let session = makeMockSession()
            defer { session.invalidateAndCancel() }
            let result = await coord.fetchImageData(
                rawUrl: "https://image.tmdb.org/t/p/original/missing_\(statusCode).png",
                preferredSize: .heroOriginal,
                session: session
            )
            XCTAssertNil(result)
            XCTAssertTrue(sawBackup4xx.withLock { $0 }, "Must reach backup image host before concluding")
            XCTAssertFalse(
                coord.isCircuitOpen(for: .image),
                "Backup HTTP \(statusCode) proves CDN reachability and must NOT trip .image breaker"
            )
            XCTAssertTrue(coord.isImageLikelyReachable())
        }
    }

    // MARK: - 2. LiveContainer (isVpnOrProxyActive == false) media.themoviedb.org Fallback

    func testLiveContainerNoVpnFlagFallsBackToMediaBackupWithRecentApiSuccessOrFastFailure() async throws {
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
        XCTAssertFalse(isolatedNet.isVpnOrProxyActive, "Simulate LiveContainer sandbox where VPN flag reads false")

        let backupHost = ["media", "themoviedb.org"].joined(separator: ".")
        let samplePayload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        // 2A. Recent `.api` success enables media.themoviedb.org fallback even after primary timeout
        let coordA = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedNet
        )
        coordA.setMirrorOverrides(apiMirror: "", imageMirror: "")
        coordA.recordSuccess(for: .api)
        XCTAssertTrue(coordA.hasRecentApiSuccess())

        let sawBackupA = FranchiseLockedBox(false)
        FranchiseTmdbMockURLProtocol.setHandler { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "image.tmdb.org" {
                return .fail(.timedOut)
            }
            if host == backupHost {
                sawBackupA.withLock { $0 = true }
                return .data(samplePayload, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionA = makeMockSession()
        defer { sessionA.invalidateAndCancel() }
        let recoveredA = await coordA.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/original/livecontainer_logo.png",
            preferredSize: .heroOriginal,
            session: sessionA
        )
        XCTAssertNotNil(recoveredA, "LiveContainer with recent .api success must recover via backup image host")
        XCTAssertEqual(recoveredA?.0, samplePayload)
        XCTAssertTrue(sawBackupA.withLock { $0 })
        XCTAssertFalse(coordA.isCircuitOpen(for: .image))

        // 2B. Fast direct transport failure (remainingNoVpnBudget >= 0.25s) also recovers via backup host
        let coordB = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedNet
        )
        coordB.setMirrorOverrides(apiMirror: "", imageMirror: "")
        XCTAssertFalse(coordB.hasRecentApiSuccess())

        let sawBackupB = FranchiseLockedBox(false)
        FranchiseTmdbMockURLProtocol.setHandler { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "image.tmdb.org" {
                return .fail(.cannotFindHost)
            }
            if host == backupHost {
                sawBackupB.withLock { $0 = true }
                return .data(samplePayload, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionB = makeMockSession()
        defer { sessionB.invalidateAndCancel() }
        let recoveredB = await coordB.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/fast_dns_fail_logo.png",
            preferredSize: .card,
            session: sessionB
        )
        XCTAssertNotNil(recoveredB, "Fast direct DNS failure within no-VPN budget must recover via backup image host")
        XCTAssertEqual(recoveredB?.0, samplePayload)
        XCTAssertTrue(sawBackupB.withLock { $0 })
        XCTAssertFalse(coordB.isCircuitOpen(for: .image))
    }

    // MARK: - 3. TMDB Backdrops Upgrade (search/multi backdrop_path, Composite Web Regex & 1.35 Aspect Gate)

    func testTmdbBackdropsSearchMultiFallbackCompositeWebRegexDetailScrapeAndAspectGate() async throws {
        // 3A. Composite web size paths (`w1920_and_h800_multi_faces`, `w1066_and_h600_bestv2`) parsed cleanly
        let compositeImagesHtml = """
        <ul class="images">
          <li class="card">
            <a href="https://image.tmdb.org/t/p/w1920_and_h800_multi_faces/hero_wide_240.jpg">No Language</a>
          </li>
          <li class="card">
            <a href="https://image.tmdb.org/t/p/w1066_and_h600_bestv2/hero_bestv2_169.jpg">English</a>
          </li>
        </ul>
        """
        let parsedComposite = TmdbNetworkCoordinator.parseReadOnlyTmdbImagesPage(
            html: compositeImagesHtml,
            kind: "backdrops"
        )
        XCTAssertEqual(parsedComposite.count, 2)
        XCTAssertEqual(parsedComposite[0]["file_path"] as? String, "/hero_wide_240.jpg")
        XCTAssertEqual(parsedComposite[0]["width"] as? Int, 1920)
        XCTAssertEqual(parsedComposite[0]["height"] as? Int, 800)
        XCTAssertEqual(parsedComposite[1]["file_path"] as? String, "/hero_bestv2_169.jpg")
        XCTAssertEqual(parsedComposite[1]["width"] as? Int, 1066)
        XCTAssertEqual(parsedComposite[1]["height"] as? Int, 600)

        // 3B. Detail-page backdrop scraper extracts landscape hero paths & rejects portrait w300_and_h450 posters
        let detailHtml = """
        <html>
          <head>
            <meta property="og:image" content="https://image.tmdb.org/t/p/w1280/og_landscape_bg.jpg" />
          </head>
          <body>
            <img src="https://image.tmdb.org/t/p/w300_and_h450_bestv2/portrait_poster_skip.jpg" />
            <div style="background-image: url('/t/p/w1920_and_h800_multi_faces/detail_hero_bg.jpg')"></div>
          </body>
        </html>
        """
        let detailBackdrops = TmdbNetworkCoordinator.parseReadOnlyTmdbDetailPageBackdrops(html: detailHtml)
        let detailPaths = detailBackdrops.compactMap { $0["file_path"] as? String }
        XCTAssertTrue(detailPaths.contains("/detail_hero_bg.jpg"))
        XCTAssertTrue(detailPaths.contains("/og_landscape_bg.jpg"))
        XCTAssertFalse(detailPaths.contains("/portrait_poster_skip.jpg"), "Portrait composite poster must be excluded")

        // 3C. Strict landscape aspect ratio >= 1.35 in selectBestTextlessKeyArtPath(preferPortrait: false)
        let aspectFilteredJson: [String: Any] = [
            "posters": [
                ["file_path": "/portrait_only.jpg", "iso_639_1": NSNull(), "width": 2000, "height": 3000, "vote_average": 9.9],
            ],
            "backdrops": [
                ["file_path": "/almost_square.jpg", "iso_639_1": NSNull(), "width": 1200, "height": 1000, "vote_average": 9.9],
                ["file_path": "/valid_16x9_en.jpg", "iso_639_1": "en", "width": 1920, "height": 1080, "vote_average": 8.0],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: aspectFilteredJson,
                preferPortrait: false
            ),
            "/valid_16x9_en.jpg",
            "Must reject backdrop with width < height * 1.35 and pick valid >= 1.35 landscape backdrop"
        )

        // 3D. `/3/search/multi` `backdrop_path` fallback when `/images` returns `backdrops: []`
        let coord = TmdbNetworkCoordinator(enablePathMonitor: false)
        coord.setMirrorOverrides(apiMirror: "", imageMirror: "")
        FranchiseTmdbMockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Not Found", statusCode: 404) }
            if url.path == "/3/search/multi" {
                return .json([
                    "results": [[
                        "id": 77501,
                        "media_type": "movie",
                        "title": "新蝙蝠侠",
                        "original_title": "The Batman",
                        "original_language": "en",
                        "release_date": "2022-03-04",
                        "backdrop_path": "/search_multi_fallback_bg.jpg",
                        "popularity": 120.0,
                    ]],
                ])
            }
            if url.path == "/3/movie/77501/images" {
                return .json([
                    "id": 77501,
                    "logos": [[String: Any]](),
                    "posters": [
                        ["file_path": "/only_poster.jpg", "iso_639_1": NSNull(), "width": 1000, "height": 1500],
                    ],
                    "backdrops": [[String: Any]](),
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let synthesizedUrl = await coord.fetchTmdbCleanTextlessKeyArtUrl(
            title: "新蝙蝠侠",
            year: "2022",
            preferPortrait: false,
            preferredImageSize: .heroOriginal,
            apiKey: "unit_test_key",
            session: session
        )
        XCTAssertEqual(
            synthesizedUrl,
            "https://image.tmdb.org/t/p/original/search_multi_fallback_bg.jpg",
            "When /images returns empty backdrops[], search/multi backdrop_path must synthesize landscape fallback"
        )

        // 3E. Read-only web scrape falls back to detail page `/movie/<id>` when `/images/backdrops` is empty
        let sawDetailPage = FranchiseLockedBox(false)
        let uniqueWebTitle = "WebDetailFallback_\(UUID().uuidString.prefix(6))"
        FranchiseTmdbMockURLProtocol.setHandler { req in
            guard let url = req.url, url.host?.lowercased() == "www.themoviedb.org" else {
                return .text("Not Found", statusCode: 404)
            }
            if url.path.hasPrefix("/search") {
                return .text("""
                <div class="card v4 tight">
                  <a class="result" href="/movie/88321-detail-fallback"><h2>\(uniqueWebTitle)</h2></a>
                  <span class="release_date">2025</span>
                </div>
                """)
            }
            if url.path == "/movie/88321/images/logos" || url.path == "/movie/88321/images/posters" || url.path == "/movie/88321/images/backdrops" {
                return .text("<html><body></body></html>")
            }
            if url.path == "/movie/88321" {
                sawDetailPage.withLock { $0 = true }
                return .text("""
                <section class="header" style="background-image: url('/t/p/w1920_and_h800_multi_faces/web_detail_hero_bg.jpg')"></section>
                """)
            }
            return .text("Not Found", statusCode: 404)
        }

        let webCoord = TmdbNetworkCoordinator(enablePathMonitor: false)
        webCoord.setMirrorOverrides(apiMirror: "", imageMirror: "")
        let detailFallbackUrl = await webCoord.fetchTmdbCleanTextlessKeyArtUrl(
            title: uniqueWebTitle,
            year: "2025",
            preferPortrait: false,
            preferredImageSize: .heroOriginal,
            apiKey: "",
            session: session
        )
        XCTAssertTrue(sawDetailPage.withLock { $0 }, "Empty /images/backdrops must trigger detail page fallback scrape")
        XCTAssertEqual(detailFallbackUrl, "https://image.tmdb.org/t/p/original/web_detail_hero_bg.jpg")
    }

    // MARK: - 4. FranchiseAttributionEngine Strict Matrix (DC vs Marvel vs Disney Dual Attribution)

    func testFranchiseAttributionEngineStrictDcMarvelAndDisneyRules() {
        // 4A. DC module MUST REJECT all Marvel / Sony-Marvel & non-DC Douban tag pollution
        let dcRejected = [
            "毒液",
            "毒液：致命守护者",
            "蜘蛛侠：英雄无归",
            "复仇者联盟4：终局之战",
            "死侍与金刚狼",
            "X战警",
            "洛基",
            "名侦探柯南",
            "Detective Conan",
            "钢铁侠",
            "雷神",
            "美国队长",
            "奇异博士",
            "黑豹",
            "银河护卫队3",
            "蚁人",
            "某某电影（导演剪辑版）",
            "华盛顿邮报",
            "Venom",
            "Spider-Man: No Way Home",
            "Avengers: Endgame",
            "超人总动员",
            "小丑回魂",
            "泰坦尼克号",
        ]
        for title in dcRejected {
            let verdict = FranchiseAttributionEngine.evaluate(title: title, forModule: "dc")
            XCTAssertNotEqual(verdict, .allow, "dc module MUST reject '\(title)' (got \(verdict))")
        }

        // 4B. DC module MUST ALLOW verified DC Universe titles
        let dcAllowed = [
            "小丑",
            "新蝙蝠侠",
            "正义联盟",
            "扎克·施奈德版正义联盟",
            "海王",
            "企鹅人",
            "神奇女侠",
            "和平使者",
            "睡魔",
            "超人",
            "超人：钢铁之躯",
            "蝙蝠侠：黑暗骑士",
            "闪电侠",
            "守望者",
            "自杀小队",
            "沙赞",
            "黑亚当",
            "哥谭",
            "康斯坦丁",
            "绿箭侠",
            "泰坦",
            "末日巡逻队",
            "超女",
            "蓝甲虫",
            "路西法",
            "V字仇杀队",
            "绿灯侠",
            "猫女",
            "超人与露易丝",
            "少年正义联盟",
            "蝙蝠女侠",
        ]
        for title in dcAllowed {
            XCTAssertEqual(
                FranchiseAttributionEngine.evaluate(title: title, forModule: "dc"),
                .allow,
                "dc module MUST allow verified DC title '\(title)'"
            )
            XCTAssertTrue(FranchiseAttributionEngine.isDcTitle(title))
        }

        // 4C. False-positive safety: Pixar's The Incredibles (`超人总动员`) is NOT DC and IS allowed in Disney
        XCTAssertFalse(FranchiseAttributionEngine.isDcTitle("超人总动员"))
        XCTAssertTrue(FranchiseAttributionEngine.isDisneyOrPixarOrStarWarsTitle("超人总动员"))
        XCTAssertEqual(FranchiseAttributionEngine.evaluate(title: "超人总动员", forModule: "disney"), .allow)

        // 4D. Non-exclusive dual attribution: BOTH `disney` AND `marvel` ALLOW Spider-Man & flagship Marvel titles
        let dualAllowedInDisneyAndMarvel = [
            "蜘蛛侠：英雄归来",
            "蜘蛛侠：英雄远征",
            "蜘蛛侠：英雄无归",
            "蜘蛛侠：平行宇宙",
            "蜘蛛侠：纵横宇宙",
            "友好邻居蜘蛛侠",
            "复仇者联盟4：终局之战",
            "死侍与金刚狼",
            "银河护卫队3",
            "洛基",
        ]
        for title in dualAllowedInDisneyAndMarvel {
            XCTAssertEqual(
                FranchiseAttributionEngine.evaluate(title: title, forModule: "disney"),
                .allow,
                "disney module MUST allow '\(title)' via dual attribution"
            )
            XCTAssertEqual(
                FranchiseAttributionEngine.evaluate(title: title, forModule: "marvel"),
                .allow,
                "marvel module MUST allow '\(title)'"
            )
        }
        XCTAssertTrue(FranchiseAttributionEngine.isSpiderManTitle("蜘蛛侠：纵横宇宙"))
        XCTAssertTrue(FranchiseAttributionEngine.isSpiderManTitle("友好邻居蜘蛛侠"))
        XCTAssertTrue(FranchiseAttributionEngine.isMarvelTitle("蜘蛛侠：英雄无归"))

        // 4E. BOTH `disney` AND `marvel` 100% REJECT DC titles
        let dcRejectedInDisneyAndMarvel = [
            "蝙蝠侠",
            "小丑",
            "超人",
            "海王",
            "企鹅人",
            "正义联盟",
            "神奇女侠",
        ]
        for title in dcRejectedInDisneyAndMarvel {
            XCTAssertNotEqual(
                FranchiseAttributionEngine.evaluate(title: title, forModule: "disney"),
                .allow,
                "disney module MUST reject DC title '\(title)'"
            )
            XCTAssertNotEqual(
                FranchiseAttributionEngine.evaluate(title: title, forModule: "marvel"),
                .allow,
                "marvel module MUST reject DC title '\(title)'"
            )
        }

        // 4F. All curated seeds for dc, marvel, and disney must pass 100% and maintain dual Spider-Man coverage
        for moduleId in ["dc", "marvel", "disney"] {
            let spec = CuratedDiscoveryService.modules.first(where: { $0.id == moduleId })
            XCTAssertNotNil(spec)
            let seeds = spec?.seedItems ?? []
            XCTAssertGreaterThanOrEqual(seeds.count, 8)
            let filtered = FranchiseAttributionEngine.filterItems(seeds, forModule: moduleId)
            XCTAssertEqual(filtered.count, seeds.count, "Every seed in '\(moduleId)' must pass FranchiseAttributionEngine")
        }
        let disneySeedTitles = Set(CuratedDiscoveryService.modules.first(where: { $0.id == "disney" })?.seedItems.map(\.title) ?? [])
        let marvelSeedTitles = Set(CuratedDiscoveryService.modules.first(where: { $0.id == "marvel" })?.seedItems.map(\.title) ?? [])
        for requiredDual in ["蜘蛛侠：英雄无归", "蜘蛛侠：纵横宇宙", "蜘蛛侠：平行宇宙", "蜘蛛侠：英雄归来", "蜘蛛侠：英雄远征", "友好邻居蜘蛛侠", "复仇者联盟4：终局之战"] {
            XCTAssertTrue(disneySeedTitles.contains(requiredDual), "disney seeds must contain '\(requiredDual)'")
            XCTAssertTrue(marvelSeedTitles.contains(requiredDual), "marvel seeds must contain '\(requiredDual)'")
        }
    }

    // MARK: - 5. CuratedDiscoveryService v2 Disk Cache, Pollution Purging & Multi-Source Live Merge

    func testCuratedDiscoveryV2DiskCacheFiltersPollutionAndMultiSourceRefreshBackfillsSeeds() async throws {
        XCTAssertEqual(CuratedDiscoveryService.snapshotFileName, "marco_curated_discovery_v2.json")

        let snapDir = tempRoot.appendingPathComponent("curated_v2_cache", isDirectory: true)
        try FileManager.default.createDirectory(at: snapDir, withIntermediateDirectories: true)

        // 5A. Legacy v1 snapshot is deleted/ignored on warmFromDisk
        let legacyV1Url = snapDir.appendingPathComponent("marco_curated_discovery_v1.json")
        let legacyPayload = try JSONSerialization.data(withJSONObject: [
            "v": 1,
            "modules": [
                "dc": [
                    "savedAtMs": 1_700_000_000_000,
                    "items": [["id": "old1", "title": "毒液"]],
                ],
            ],
        ])
        try legacyPayload.write(to: legacyV1Url)
        XCTAssertFalse(CuratedDiscoveryService.warmFromDisk(snapshotDirectory: snapDir))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: legacyV1Url.path),
            "warmFromDisk must remove legacy v1 snapshot file"
        )

        // 5B. v2 snapshot containing polluted DC entries MUST be sanitized by FranchiseAttributionEngine on warmFromDisk
        let v2Url = CuratedDiscoveryService.defaultSnapshotFileURL(directory: snapDir)
        XCTAssertEqual(v2Url.lastPathComponent, "marco_curated_discovery_v2.json")
        let pollutedV2Payload = try JSONSerialization.data(withJSONObject: [
            "v": 2,
            "modules": [
                "dc": [
                    "savedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
                    "items": [
                        ["id": "bad1", "title": "毒液", "poster": "https://img1.doubanio.com/p/bad1.jpg"],
                        ["id": "bad2", "title": "蜘蛛侠：英雄无归", "poster": "https://img1.doubanio.com/p/bad2.jpg"],
                        ["id": "bad3", "title": "名侦探柯南", "poster": "https://img1.doubanio.com/p/bad3.jpg"],
                        ["id": "ok1", "title": "小丑", "poster": "https://img1.doubanio.com/p/joker.jpg"],
                        ["id": "ok2", "title": "新蝙蝠侠", "poster": "https://img1.doubanio.com/p/batman.jpg"],
                    ],
                ],
            ],
        ])
        try pollutedV2Payload.write(to: v2Url)

        CuratedDiscoveryService.resetCache()
        XCTAssertTrue(CuratedDiscoveryService.warmFromDisk(snapshotDirectory: snapDir))
        let warmedDc = CuratedDiscoveryService.peekModule(id: "dc")
        XCTAssertEqual(warmedDc.map(\.title), ["小丑", "新蝙蝠侠"], "warmFromDisk must purge polluted Marvel/Conan items from DC module")

        // 5C. Multi-source live refresh (Douban + Bilibili PGC + TMDB /3/discover) deduplicates, filters & backfills to >= 8
        CuratedDiscoveryService.resetCache()
        FranchiseTmdbMockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "movie.douban.com", url.path.contains("/j/new_search_subjects") {
                return .json([
                    "data": [
                        ["id": "1", "title": "毒液", "rate": "7.2", "cover": "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg"],
                        ["id": "2", "title": "名侦探柯南", "rate": "8.0", "cover": "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p2.jpg"],
                        ["id": "3", "title": "小丑", "rate": "8.7", "cover": "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p3.jpg"],
                    ],
                ])
            }
            if host == "api.bilibili.com", url.path.contains("/x/web-interface/search/type") {
                return .json([
                    "code": 0,
                    "data": [
                        "result": [
                            [
                                "season_id": 55001,
                                "title": "<em class=\"keyword\">新蝙蝠侠</em>",
                                "org_title": "The Batman",
                                "cover": "//i0.hdslb.com/bfs/bangumi/batman.jpg",
                                "styles": "动作 / 悬疑",
                                "areas": "美国",
                                "pubtime": 1_646_352_000,
                                "media_score": ["score": 9.1],
                            ],
                            [
                                "season_id": 55002,
                                "title": "复仇者联盟4：终局之战",
                                "org_title": "Avengers: Endgame",
                                "cover": "//i0.hdslb.com/bfs/bangumi/avengers.jpg",
                            ],
                        ],
                    ],
                ])
            }
            if host == "api.themoviedb.org", url.path.contains("/3/discover/movie") {
                return .json([
                    "results": [
                        [
                            "id": 297762,
                            "title": "神奇女侠",
                            "original_title": "Wonder Woman",
                            "release_date": "2017-05-30",
                            "vote_average": 7.2,
                            "poster_path": "/ww_poster.jpg",
                            "backdrop_path": "/ww_backdrop.jpg",
                        ],
                        [
                            "id": 999999,
                            "title": "小丑",
                            "original_title": "Joker",
                            "release_date": "2019-10-04",
                            "vote_average": 8.2,
                            "poster_path": "/joker_dup.jpg",
                        ],
                    ],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let dcSpec = try XCTUnwrap(CuratedDiscoveryService.modules.first(where: { $0.id == "dc" }))
        let liveDc = await CuratedDiscoveryService.fetchModule(
            dcSpec,
            forceRefresh: true,
            session: session,
            snapshotDirectory: snapDir,
            tmdbApiKey: "unit_tmdb_discover_key"
        )
        let titles = liveDc.map(\.title)
        XCTAssertGreaterThanOrEqual(liveDc.count, 8, "Multi-source live merge must backfill verified seeds when count < 8")
        XCTAssertTrue(titles.contains("小丑"))
        XCTAssertTrue(titles.contains("新蝙蝠侠"))
        XCTAssertTrue(titles.contains("神奇女侠"))
        XCTAssertFalse(titles.contains("毒液"), "Douban Marvel pollution must be filtered out of DC")
        XCTAssertFalse(titles.contains("名侦探柯南"), "Douban Conan pollution must be filtered out of DC")
        XCTAssertFalse(titles.contains("复仇者联盟4：终局之战"), "Bilibili Marvel item must be filtered out of DC")

        // Verify canonical deduplication: `小丑` appeared in Douban + TMDB + seeds, must appear exactly ONCE
        let jokerCount = titles.filter { CanonicalTitleCleaner.normalizeIdentityKey($0) == CanonicalTitleCleaner.normalizeIdentityKey("小丑") }.count
        XCTAssertEqual(jokerCount, 1, "Multi-source merge must deduplicate by CanonicalTitleCleaner.normalizeIdentityKey")
    }
}
