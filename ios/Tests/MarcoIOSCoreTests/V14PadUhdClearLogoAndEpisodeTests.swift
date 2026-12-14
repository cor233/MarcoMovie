// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — V14 iPad True Retina UHD Poster Pipeline, Zero-VPN Transparent ClearLogo
// (TMDB original + Wikimedia Stage A + Bing Cookie Warmup/w=1200) & Netdisk Direct Libmpv Tests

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

// MARK: - Isolated V14 Mock URLProtocol

private struct V14MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?

    static func json(_ object: Any, statusCode: Int = 200) -> V14MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return V14MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            error: nil
        )
    }

    static func text(
        _ text: String,
        statusCode: Int = 200,
        contentType: String = "text/html; charset=utf-8",
        extraHeaders: [String: String] = [:]
    ) -> V14MockHttpReply {
        var hdrs = extraHeaders
        hdrs["Content-Type"] = contentType
        return V14MockHttpReply(
            statusCode: statusCode,
            headers: hdrs,
            body: Data(text.utf8),
            error: nil
        )
    }

    static func data(
        _ body: Data,
        statusCode: Int = 200,
        contentType: String = "image/png"
    ) -> V14MockHttpReply {
        V14MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: body,
            error: nil
        )
    }

    static func fail(_ code: URLError.Code) -> V14MockHttpReply {
        V14MockHttpReply(statusCode: 0, headers: [:], body: Data(), error: code)
    }
}

private final class V14MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V14MockHttpReply)?
    private static var recordedRequests: [URLRequest] = []

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V14MockHttpReply)?) {
        lock.lock()
        handler = newHandler
        recordedRequests = []
        lock.unlock()
    }

    static func allRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recordedRequests.append(request)
        let activeHandler = Self.handler
        Self.lock.unlock()

        let reply = activeHandler?(request) ?? V14MockHttpReply.text("Not Found", statusCode: 404)
        if let errCode = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(errCode))
            return
        }
        let fallbackUrl = URL(string: "https://mock.v14.test/")!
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

private final class V14LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ value: T) { self.storage = value }
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

// MARK: - V14 Core Test Suite

final class V14PadUhdClearLogoAndEpisodeTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV14Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        V14MockURLProtocol.setHandler(nil)
    }

    override func tearDownWithError() throws {
        V14MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        if let root = tempRoot {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V14MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// Generates a synthetic transparent PNG with wide-aspect centered white band for resolution & geometry tests.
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
        // Wide logo band covering ~40% opaque area with transparent margins (passes strict TransparentLogoValidator)
        let padX = CGFloat(width) * 0.08
        let padY = CGFloat(height) * 0.22
        ctx.fill(CGRect(x: padX, y: padY, width: CGFloat(width) - padX * 2, height: CGFloat(height) - padY * 2))
        let cg = try XCTUnwrap(ctx.makeImage())
        return try encodePng(cg)
    }

    /// Generates an opaque rectangular banner PNG (0% alpha) to verify strict transparency rejection.
    private func makeOpaqueRectanglePng(width: Int, height: Int) throws -> Data {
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
        ctx.setFillColor(red: 0.12, green: 0.14, blue: 0.20, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        return try encodePng(cg)
    }

    private func encodePng(_ cgImage: CGImage) throws -> Data {
        let mutable = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutable as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }
    #endif

    #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
    /// Generates a crisp transparent wordmark PNG rendered via CoreText so Vision OCR & strict validator both pass.
    private func makeCoreTextWordmarkPng(
        text: String,
        width: Int = 520,
        height: Int = 140,
        fontSize: CGFloat = 62.0,
        kern: CGFloat = 0.0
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
        let whiteComponents: [CGFloat] = [1.0, 1.0, 1.0, 1.0]
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: whiteComponents))
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): NSNumber(value: -3.0),
        ]
        if kern != 0.0 {
            attrs[NSAttributedString.Key(rawValue: kCTKernAttributeName as String)] = NSNumber(value: Double(kern))
        }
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
        return try encodePng(cg)
    }
    #endif

    // MARK: 1. TmdbImageSize.heroOriginal & Normalization

    func testTmdbImageSizeHeroOriginalAndNormalization() {
        XCTAssertEqual(TmdbImageSize.card.rawValue, "w500")
        XCTAssertEqual(TmdbImageSize.still.rawValue, "w780")
        XCTAssertEqual(TmdbImageSize.hero.rawValue, "w1280")
        XCTAssertEqual(TmdbImageSize.heroOriginal.rawValue, "original")

        let coordinator = TmdbNetworkCoordinator.shared
        coordinator.clearMirrorOverrides()

        let upgradedFromW500 = coordinator.normalizeTmdbImageUrl(
            "https://image.tmdb.org/t/p/w500/ipad_uhd_hero.jpg",
            preferredSize: .heroOriginal
        )
        XCTAssertEqual(upgradedFromW500, "https://image.tmdb.org/t/p/original/ipad_uhd_hero.jpg")

        let preservedOriginal = coordinator.normalizeTmdbImageUrl(
            "https://image.tmdb.org/t/p/original/ipad_uhd_backdrop.jpg",
            preferredSize: .heroOriginal
        )
        XCTAssertEqual(preservedOriginal, "https://image.tmdb.org/t/p/original/ipad_uhd_backdrop.jpg")
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl("/ipad_uhd_backdrop.jpg", preferredSize: .heroOriginal),
            "/ipad_uhd_backdrop.jpg"
        )

        let upgradedFromW1280 = coordinator.normalizeTmdbImageUrl(
            "https://image.tmdb.org/t/p/w1280/ipad_uhd_hero.jpg",
            preferredSize: .heroOriginal
        )
        XCTAssertEqual(upgradedFromW1280, "https://image.tmdb.org/t/p/original/ipad_uhd_hero.jpg")

        // Custom image mirror preserves /t/p/original/
        coordinator.setMirrorOverrides(apiMirror: nil, imageMirror: "https://mirror-img.v14.test")
        let mirroredOriginal = coordinator.normalizeTmdbImageUrl(
            "https://image.tmdb.org/t/p/w500/ipad_uhd_hero.jpg",
            preferredSize: .heroOriginal
        )
        XCTAssertEqual(mirroredOriginal, "https://mirror-img.v14.test/t/p/original/ipad_uhd_hero.jpg")
    }

    // MARK: 2. Keyless TMDB Read-Only /images/backdrops & Strict Landscape Key-Art Selection

    func testKeylessTmdbReadOnlyBackdropScrapingAndStrictLandscapeSelection() async {
        // 2A. When preferPortrait == false, NEVER fall back to portrait posters!
        let portraitOnlyJson: [String: Any] = [
            "posters": [
                ["file_path": "/portrait_only.jpg", "iso_639_1": NSNull(), "width": 2000, "height": 3000, "vote_average": 9.5],
            ],
            "backdrops": [],
        ]
        XCTAssertNil(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: portraitOnlyJson,
                preferPortrait: false
            ),
            "Landscape Hero selection (preferPortrait == false) must NEVER fall back to portrait posters"
        )

        // 2B. When both backdrops & posters exist and preferPortrait == false, prefer textless landscape backdrop -> tagged backdrop
        let mixedJson: [String: Any] = [
            "posters": [
                ["file_path": "/portrait_top.jpg", "iso_639_1": NSNull(), "width": 2000, "height": 3000, "vote_average": 10.0],
            ],
            "backdrops": [
                ["file_path": "/tagged_en_backdrop.jpg", "iso_639_1": "en", "width": 3840, "height": 2160, "vote_average": 9.2],
                ["file_path": "/clean_4k_backdrop.jpg", "iso_639_1": NSNull(), "width": 3840, "height": 2160, "vote_average": 8.4],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(fromImagesJson: mixedJson, preferPortrait: false),
            "/clean_4k_backdrop.jpg"
        )

        let taggedBackdropOnlyJson: [String: Any] = [
            "posters": [
                ["file_path": "/portrait_top.jpg", "iso_639_1": NSNull(), "width": 2000, "height": 3000, "vote_average": 10.0],
            ],
            "backdrops": [
                ["file_path": "/tagged_en_backdrop.jpg", "iso_639_1": "en", "width": 1920, "height": 1080, "vote_average": 8.0],
                ["file_path": "/tagged_zh_backdrop.jpg", "iso_639_1": "zh", "width": 1920, "height": 1080, "vote_average": 7.5],
            ],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(fromImagesJson: taggedBackdropOnlyJson, preferPortrait: false),
            "/tagged_zh_backdrop.jpg"
        )

        // 2C. Keyless read-only web scrape must also fetch /images/backdrops & return /t/p/original/... when heroOriginal requested
        let sawBackdropsFetch = V14LockedBox(false)
        let sawPostersFetch = V14LockedBox(false)
        let uniqueTitle = "V14BackdropQuest_\(UUID().uuidString.prefix(6))"
        V14MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "www.themoviedb.org" {
                if url.path.hasPrefix("/search") {
                    let html = """
                    <div class="card v4 tight">
                      <a class="result" href="/tv/84140-v14-backdrop-quest"><h2>\(uniqueTitle)</h2></a>
                      <span class="release_date">2025</span>
                    </div>
                    """
                    return .text(html)
                }
                if url.path == "/tv/84140/images/logos" {
                    return .text("<html></html>")
                }
                if url.path == "/tv/84140/images/posters" {
                    sawPostersFetch.withLock { $0 = true }
                    let html = """
                    <div class="image_content"><a href="https://image.tmdb.org/t/p/original/v14_portrait_poster.jpg">No Language</a></div>
                    """
                    return .text(html)
                }
                if url.path == "/tv/84140/images/backdrops" {
                    sawBackdropsFetch.withLock { $0 = true }
                    let html = """
                    <div class="image_content"><a href="https://image.tmdb.org/t/p/original/v14_landscape_4k.jpg">No Language</a></div>
                    """
                    return .text(html)
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }

        let coordinator = TmdbNetworkCoordinator.shared
        XCTAssertTrue(coordinator.supportsReadOnlyFallback)
        let landscapeUrl = await coordinator.fetchTmdbCleanTextlessKeyArtUrl(
            title: uniqueTitle,
            year: "2025",
            preferPortrait: false,
            preferredImageSize: .heroOriginal,
            apiKey: "",
            session: session
        )
        XCTAssertTrue(sawPostersFetch.withLock { $0 }, "Read-only web fetch must still scrape /images/posters")
        XCTAssertTrue(sawBackdropsFetch.withLock { $0 }, "Read-only web fetch must scrape /images/backdrops for keyless landscape Hero")
        XCTAssertEqual(landscapeUrl, "https://image.tmdb.org/t/p/original/v14_landscape_4k.jpg")
    }

    // MARK: 3. TMDB ClearLogo Original Upgrade, Automatic w500 Fallback & 1280px Retina Cap

    func testTmdbClearLogoW1280UpgradeFallbackAndRetinaValidationCap() async throws {
        XCTAssertGreaterThanOrEqual(
            TransparentLogoValidator.validationMaxPixelSize,
            1200,
            "TransparentLogoValidator must preserve Retina ClearLogo width up to 1280px"
        )

        #if canImport(CoreGraphics) && canImport(ImageIO)
        // Verify 1160x260 retina logo is NOT crushed down to 680px
        let retinaLogoPng = try makeTransparentLogoPng(width: 1160, height: 260)
        let validation = TransparentLogoValidator.validate(imageData: retinaLogoPng, strict: true)
        XCTAssertTrue(validation.isValid, "Retina transparent logo should pass strict validator: \(validation.reason)")
        XCTAssertGreaterThan(
            validation.trimmedWidth,
            800,
            "Trimmed retina ClearLogo width must remain > 800px instead of being downscaled to 680px"
        )

        // 3A. TMDB original primary fetch succeeds directly (TMDB logo_sizes has no w1280 bucket)
        #if canImport(CoreText) && canImport(Vision)
        let interstellarRetinaPng = try makeCoreTextWordmarkPng(
            text: "INTERSTELLAR",
            width: 1160,
            height: 260,
            fontSize: 112.0,
            kern: 6.0
        )
        let sawOriginal = V14LockedBox(false)
        let sawW500 = V14LockedBox(false)
        V14MockURLProtocol.setHandler { request in
            guard let url = request.url else { return .text("Not Found", statusCode: 404) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 91401,
                        "media_type": "movie",
                        "title": "星际穿越",
                        "original_title": "Interstellar",
                        "original_language": "en",
                        "release_date": "2014-11-07",
                        "popularity": 98.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/91401/images") {
                return .json([
                    "logos": [
                        ["file_path": "/v14_retina_logo.png", "iso_639_1": "zh", "width": 1280, "height": 300, "vote_average": 9.4],
                    ],
                ])
            }
            if url.path.hasSuffix("/t/p/original/v14_retina_logo.png") {
                sawOriginal.withLock { $0 = true }
                return .data(interstellarRetinaPng, statusCode: 200, contentType: "image/png")
            }
            if url.path.hasSuffix("/t/p/w500/v14_retina_logo.png") {
                sawW500.withLock { $0 = true }
                return .data(interstellarRetinaPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionA = makeMockSession()
        defer { sessionA.invalidateAndCancel() }
        let serviceA = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v14_tmdb_original", isDirectory: true))
        defer { serviceA.clearAllCaches() }

        let resolvedA = await serviceA.resolveLogo(
            for: CmsVideo(id: "v14_m1", title: "星际穿越", year: "2014", area: "美国", tag: "科幻"),
            tmdbApiKey: "v14_test_key",
            isPrivate: false,
            session: sessionA
        )
        XCTAssertNotNil(resolvedA)
        XCTAssertTrue(sawW500.withLock { $0 }, "V21 TMDB ClearLogo must request fast /t/p/w500/ first")
        XCTAssertFalse(sawOriginal.withLock { $0 }, "When w500 succeeds, /t/p/original/ fallback should not be needed")
        XCTAssertTrue(resolvedA?.sourceUrl.contains("/t/p/w500/v14_retina_logo.png") == true)
        XCTAssertGreaterThan(resolvedA?.pixelWidth ?? 0, 800)

        // 3B. When w500 returns 404, TMDB ClearLogo must automatically fall back to original
        let sawFallbackOriginal = V14LockedBox(false)
        let sawFallbackW500 = V14LockedBox(false)
        let sdLogoPng = try makeCoreTextWordmarkPng(text: "INCEPTION", width: 520, height: 140, fontSize: 62.0)
        V14MockURLProtocol.setHandler { request in
            guard let url = request.url else { return .text("Not Found", statusCode: 404) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 91402,
                        "media_type": "movie",
                        "title": "盗梦空间",
                        "original_title": "Inception",
                        "original_language": "en",
                        "release_date": "2010-07-16",
                        "popularity": 95.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/91402/images") {
                return .json([
                    "logos": [
                        ["file_path": "/v14_fallback_logo.png", "iso_639_1": "zh", "width": 500, "height": 140, "vote_average": 9.0],
                    ],
                ])
            }
            if url.path.hasSuffix("/t/p/w500/v14_fallback_logo.png") {
                sawFallbackW500.withLock { $0 = true }
                return .text("Not Found", statusCode: 404)
            }
            if url.path.hasSuffix("/t/p/original/v14_fallback_logo.png") {
                sawFallbackOriginal.withLock { $0 = true }
                return .data(sdLogoPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionB = makeMockSession()
        defer { sessionB.invalidateAndCancel() }
        let serviceB = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v14_tmdb_w500_fb", isDirectory: true))
        defer { serviceB.clearAllCaches() }

        let resolvedB = await serviceB.resolveLogo(
            for: CmsVideo(id: "v14_m2", title: "盗梦空间", year: "2010", area: "美国", tag: "科幻"),
            tmdbApiKey: "v14_test_key",
            isPrivate: false,
            session: sessionB
        )
        XCTAssertNotNil(resolvedB)
        XCTAssertTrue(sawFallbackW500.withLock { $0 }, "V21 TMDB ClearLogo must try fast /t/p/w500/ first")
        XCTAssertTrue(sawFallbackOriginal.withLock { $0 }, "V21 TMDB ClearLogo must fall back to /t/p/original/ when w500 returns 404")
        XCTAssertTrue(resolvedB?.sourceUrl.contains("/t/p/original/v14_fallback_logo.png") == true)
        #endif
        #endif
    }

    // MARK: 4. Stage A Wikimedia / Wikipedia Zero-VPN Transparent ClearLogo Channel

    func testStageAWikimediaZeroVpnTransparentLogoChannel() async throws {
        // 4A. Strict wiki icon / non-logo file filtering
        XCTAssertTrue(StylizedTitleLogoService.isEligibleWikimediaLogoFileTitle("File:Starfall_logo.svg"))
        XCTAssertTrue(StylizedTitleLogoService.isEligibleWikimediaLogoFileTitle("File:Starfall_wordmark.png"))
        XCTAssertTrue(StylizedTitleLogoService.isEligibleWikimediaLogoFileTitle("File:Starfall_title_card.png"))

        let rejectedIcons = [
            "File:Commons-logo.svg",
            "File:Wiki_letter_w.svg",
            "File:Ambox_important.svg",
            "File:Flag_of_the_People's_Republic_of_China.svg",
            "File:Padlock-silver.svg",
            "File:Question_book-new.svg",
            "File:Edit-clear.svg",
            "File:Star_full.svg",
            "File:Disambig_gray.svg",
            "File:Portal-puzzle.svg",
            "File:Starfall_poster_logo.jpg",
            "File:Starfall_cast_photo.png",
        ]
        for icon in rejectedIcons {
            XCTAssertFalse(
                StylizedTitleLogoService.isEligibleWikimediaLogoFileTitle(icon),
                "Wikimedia filter must reject non-logo/system icon file: \(icon)"
            )
        }

        // 4B. Page images & Commons search JSON parsing + ranking
        let pageImagesData = try JSONSerialization.data(withJSONObject: [
            "query": [
                "pages": [
                    "101": [
                        "title": "STARFALL",
                        "images": [
                            ["title": "File:Commons-logo.svg"],
                            ["title": "File:Flag_of_China.svg"],
                            ["title": "File:Other_series_logo.png"],
                            ["title": "File:STARFALL_wordmark.svg"],
                        ],
                    ],
                ],
            ],
        ])
        let pageFiles = StylizedTitleLogoService.parseWikimediaPageImagesFileTitles(data: pageImagesData)
        XCTAssertEqual(pageFiles, ["File:Other_series_logo.png", "File:STARFALL_wordmark.svg"])

        let commonsSearchData = try JSONSerialization.data(withJSONObject: [
            "query": [
                "search": [
                    ["title": "File:Wiki_portal_logo.svg"],
                    ["title": "File:STARFALL_title_logo.png"],
                ],
            ],
        ])
        let commonsFiles = StylizedTitleLogoService.parseWikimediaCommonsSearchFileTitles(data: commonsSearchData)
        XCTAssertEqual(commonsFiles, ["File:STARFALL_title_logo.png"])

        let ranked = StylizedTitleLogoService.rankWikimediaCandidateFileTitles(
            pageFiles + commonsFiles,
            targetTitle: "STARFALL",
            originalTitle: nil,
            expectsChineseScript: false
        )
        XCTAssertEqual(ranked.first, "File:STARFALL_wordmark.svg")

        // 4C. imageinfo URL selection: SVG prefers 1280px rasterized PNG thumburl, PNG prefers direct url, JPG/portrait rejected
        let imageInfoData = try JSONSerialization.data(withJSONObject: [
            "query": [
                "pages": [
                    "1": [
                        "title": "File:STARFALL_wordmark.svg",
                        "imageinfo": [[
                            "url": "https://cdn.v14.test/wikimedia/STARFALL_wordmark.svg",
                            "thumburl": "https://cdn.v14.test/wikimedia/thumb/1280px-STARFALL_wordmark.svg.png",
                            "mime": "image/svg+xml",
                            "width": 1200,
                            "height": 300,
                        ]],
                    ],
                    "2": [
                        "title": "File:STARFALL_logo.png",
                        "imageinfo": [[
                            "url": "https://cdn.v14.test/wikimedia/STARFALL_logo.png",
                            "thumburl": "https://cdn.v14.test/wikimedia/thumb/1280px-STARFALL_logo.png",
                            "mime": "image/png",
                            "width": 1000,
                            "height": 280,
                        ]],
                    ],
                    "3": [
                        "title": "File:Tall_portrait_logo.png",
                        "imageinfo": [[
                            "url": "https://cdn.v14.test/wikimedia/Tall_portrait_logo.png",
                            "mime": "image/png",
                            "width": 300,
                            "height": 600,
                        ]],
                    ],
                    "4": [
                        "title": "File:Photo_logo.jpg",
                        "imageinfo": [[
                            "url": "https://cdn.v14.test/wikimedia/Photo_logo.jpg",
                            "mime": "image/jpeg",
                            "width": 1000,
                            "height": 300,
                        ]],
                    ],
                ],
            ],
        ])
        let resolvedImageUrls = StylizedTitleLogoService.parseWikimediaImageInfoUrls(data: imageInfoData)
        XCTAssertEqual(
            resolvedImageUrls,
            [
                "https://cdn.v14.test/wikimedia/thumb/1280px-STARFALL_wordmark.svg.png",
                "https://cdn.v14.test/wikimedia/STARFALL_logo.png",
            ]
        )

        // 4D. End-to-end Stage A zero-VPN Wikimedia rescue (TMDB breaker open, Bilibili empty)
        // Verifies opaque candidate & wrong-title candidate are rejected while matching CoreText PNG passes!
        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO) && canImport(Vision)
        let validStarfallPng = try makeCoreTextWordmarkPng(text: "STARFALL")
        let wrongTitlePng = try makeCoreTextWordmarkPng(text: "OBLIVION")
        let opaqueBannerPng = try makeOpaqueRectanglePng(width: 520, height: 140)

        let geomCheck = TransparentLogoValidator.validate(imageData: validStarfallPng, strict: true)
        XCTAssertTrue(geomCheck.isValid, "CoreText STARFALL PNG must pass strict transparency validation: \(geomCheck.reason)")

        // Enable VPN/overseas reachability (V16 strictly circuit-breaks Wikimedia when overseas/VPN is unconfirmed)
        // while keeping TMDB endpoints returning 404 in mock so Wikimedia channel is exercised end-to-end.
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        _ = NetworkPathTransitionCoordinator.shared.simulateTransitionForTesting(
            to: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: ["utun9"],
                primaryInterfaceNames: ["en0"],
                hasActiveSystemProxy: false
            ),
            trigger: "v14_wikimedia_overseas_test"
        )
        defer {
            NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        }

        let sawWikimediaDiscovery = V14LockedBox(false)
        let sawImageInfo1280 = V14LockedBox(false)
        let sawBingRequest = V14LockedBox(false)

        V14MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.bilibili.com" {
                return .json(["code": 0, "data": ["result": []]])
            }
            if host == "cn.bing.com" {
                sawBingRequest.withLock { $0 = true }
                return .text("<html></html>")
            }
            let query = url.query ?? ""
            if host == StylizedTitleLogoService.zhWikipediaHost
                || host == StylizedTitleLogoService.enWikipediaHost
                || host == StylizedTitleLogoService.wikimediaCommonsHost
            {
                if query.contains("prop=images") || query.contains("list=search") {
                    sawWikimediaDiscovery.withLock { $0 = true }
                    if host == StylizedTitleLogoService.enWikipediaHost {
                        return .json([
                            "query": [
                                "pages": [
                                    "55": [
                                        "title": "STARFALL",
                                        "images": [
                                            ["title": "File:Commons-logo.svg"],
                                            ["title": "File:STARFALL_opaque_logo.png"],
                                            ["title": "File:STARFALL_wrong_logo.png"],
                                            ["title": "File:STARFALL_official_wordmark.svg"],
                                        ],
                                    ],
                                ],
                            ],
                        ])
                    }
                    return .json(["query": ["pages": [:], "search": []]])
                }
                if query.contains("prop=imageinfo") {
                    if query.contains("iiurlwidth=1280") {
                        sawImageInfo1280.withLock { $0 = true }
                    }
                    return .json([
                        "query": [
                            "pages": [
                                "1": [
                                    "title": "File:STARFALL_opaque_logo.png",
                                    "imageinfo": [[
                                        "url": "https://cdn.v14.test/wiki/opaque.png",
                                        "mime": "image/png",
                                        "width": 520,
                                        "height": 140,
                                    ]],
                                ],
                                "2": [
                                    "title": "File:STARFALL_wrong_logo.png",
                                    "imageinfo": [[
                                        "url": "https://cdn.v14.test/wiki/wrong.png",
                                        "mime": "image/png",
                                        "width": 520,
                                        "height": 140,
                                    ]],
                                ],
                                "3": [
                                    "title": "File:STARFALL_official_wordmark.svg",
                                    "imageinfo": [[
                                        "url": "https://cdn.v14.test/wiki/STARFALL_official_wordmark.svg",
                                        "thumburl": "https://cdn.v14.test/wiki/1280px-STARFALL_official_wordmark.svg.png",
                                        "mime": "image/svg+xml",
                                        "width": 1280,
                                        "height": 340,
                                    ]],
                                ],
                            ],
                        ],
                    ])
                }
            }
            if host == "cdn.v14.test" {
                if url.path.hasSuffix("/opaque.png") {
                    return .data(opaqueBannerPng, statusCode: 200, contentType: "image/png")
                }
                if url.path.hasSuffix("/wrong.png") {
                    return .data(wrongTitlePng, statusCode: 200, contentType: "image/png")
                }
                if url.path.hasSuffix("/1280px-STARFALL_official_wordmark.svg.png") {
                    return .data(validStarfallPng, statusCode: 200, contentType: "image/png")
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let service = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v14_wiki_stage_a", isDirectory: true))
        defer { service.clearAllCaches() }

        let resolved = await service.resolveLogo(
            for: CmsVideo(id: "v14_starfall", title: "STARFALL", year: "2025", area: "美国", tag: "科幻"),
            tmdbApiKey: "",
            isPrivate: false,
            session: session
        )
        XCTAssertTrue(sawWikimediaDiscovery.withLock { $0 }, "Wikimedia channel must be queried when overseas/VPN reachability is confirmed")
        XCTAssertTrue(sawImageInfo1280.withLock { $0 }, "Wikimedia imageinfo must request iiurlwidth=1280")
        XCTAssertNotNil(resolved, "Wikimedia channel must resolve verified transparent STARFALL wordmark")
        XCTAssertEqual(resolved?.sourceUrl, "https://cdn.v14.test/wiki/1280px-STARFALL_official_wordmark.svg.png")
        _ = sawBingRequest.withLock { $0 }
        #endif
    }

    // MARK: 5. Stage B Bing Cookie Warmup, w=1200 Upgrade & Expanded Fallback Queries

    func testStageBBingCookieWarmupRetryW1200AndExpandedQueries() async throws {
        // 5A. Expanded query variants & deduplication
        let queries = StylizedTitleLogoService.buildBingFallbackQueries(
            cleanedTitle: "星际穿越",
            year: "2014",
            originalTitle: "Interstellar"
        )
        XCTAssertEqual(queries.count, 4)
        XCTAssertTrue(queries[0].contains("2014") && queries[0].contains("-教育"))
        XCTAssertTrue(queries[1].contains("剧名 logo 透明 png"))
        XCTAssertTrue(queries[2].contains("clearlogo transparent png"))
        XCTAssertTrue(queries[3].contains("\"Interstellar\" clearlogo png"))

        let dedupQueries = StylizedTitleLogoService.buildBingFallbackQueries(
            cleanedTitle: "STARFALL",
            year: "",
            originalTitle: "starfall"
        )
        XCTAssertEqual(dedupQueries.count, 3, "Identical originalTitle must not produce duplicate 4th query")

        // 5B. Bing turl high-res upgrade targets w=1200 and omits c=7
        let sampleHtml = """
        <a m="{&quot;murl&quot;:&quot;https://cdn.v14.test/starfall.png&quot;,&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th?id=OIP.v14Alpha&amp;c=7&amp;pid=ImgRaw&quot;,&quot;t&quot;:&quot;STARFALL clearlogo 透明PNG&quot;}"></a>
        """
        let parsedUrls = StylizedTitleLogoService.parseBingTransparentLogoCandidates(html: sampleHtml, targetTitle: "STARFALL")
        let upgradedTurl = try XCTUnwrap(parsedUrls.first)
        XCTAssertTrue(upgradedTurl.contains("w=1200"), "Bing turl must upgrade to w=1200 (got: \(upgradedTurl))")
        XCTAssertFalse(upgradedTurl.contains("c=7"), "Bing turl must strip c=7 to preserve PNG alpha")

        // 5C. End-to-end cookie warmup retry: cold first Bing query returns empty -> warms up cn.bing.com/ -> retry succeeds!
        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO) && canImport(Vision)
        let starfallPng = try makeCoreTextWordmarkPng(text: "STARFALL")
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
            TmdbNetworkCoordinator.shared.recordFailure(for: .image)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .image))

        let sawWarmupHome = V14LockedBox(false)
        let bingAsyncAttempts = V14LockedBox(0)

        V14MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.bilibili.com" {
                return .json(["code": 0, "data": ["result": []]])
            }
            if host == StylizedTitleLogoService.zhWikipediaHost
                || host == StylizedTitleLogoService.enWikipediaHost
                || host == StylizedTitleLogoService.wikimediaCommonsHost
            {
                return .json(["query": ["pages": [:], "search": []]])
            }
            if host == "cn.bing.com" {
                if url.path == "/" || url.path.isEmpty {
                    sawWarmupHome.withLock { $0 = true }
                    return .text(
                        "<html><body>Bing Home</body></html>",
                        statusCode: 200,
                        extraHeaders: ["Set-Cookie": "MUID=V14WARMUP; Path=/"]
                    )
                }
                if url.path.hasPrefix("/images/async") {
                    let attempt = bingAsyncAttempts.withLock { count -> Int in
                        count += 1
                        return count
                    }
                    if attempt == 1 {
                        // Cold un-warmed Bing query returns empty body -> triggers warmup & retry
                        return .text("<html><body></body></html>", statusCode: 200)
                    }
                    let html = """
                    <a m="{&quot;murl&quot;:&quot;https://cdn.v14.test/bing_starfall_warmed.png&quot;,&quot;t&quot;:&quot;STARFALL clearlogo transparent png&quot;}"></a>
                    """
                    return .text(html, statusCode: 200)
                }
            }
            if host == "cdn.v14.test" && url.path.hasSuffix("/bing_starfall_warmed.png") {
                return .data(starfallPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let service = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v14_bing_warmup", isDirectory: true))
        defer { service.clearAllCaches() }

        let resolved = await service.resolveLogo(
            for: CmsVideo(id: "v14_bing_starfall", title: "STARFALL", year: "2025", area: "美国", tag: "科幻"),
            tmdbApiKey: "",
            isPrivate: false,
            session: session
        )
        XCTAssertTrue(sawWarmupHome.withLock { $0 }, "Empty initial Bing query must trigger automatic GET https://cn.bing.com/ cookie warmup")
        XCTAssertGreaterThanOrEqual(bingAsyncAttempts.withLock { $0 }, 2, "Bing must retry the query after cookie warmup")
        XCTAssertNotNil(resolved, "Stage B Bing must resolve verified transparent logo after cookie warmup retry")
        XCTAssertEqual(resolved?.sourceUrl, "https://cdn.v14.test/bing_starfall_warmed.png")
        XCTAssertEqual(resolved?.tier, 3)
        #endif
    }

    // MARK: 6. StreamQualityAutoRouter 0ms Direct Libmpv Routing for Netdisk 4K & Legacy Streams

    func testStreamQualityAutoRouterDirectLibmpvRoutingForNetdisk4KAndLegacyStreams() {
        let mkv4k = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.v14.test/movies/Dune.2160p.REMUX.mkv",
                videoRemarks: "4K REMUX",
                containerHint: "mkv"
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(mkv4k.tier, .mpvMetalHardware)
        XCTAssertFalse(mkv4k.requiresProxyWash)

        let tsStream = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.v14.test/live/broadcast_4k.ts",
                containerHint: "ts"
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(tsStream.tier, .mpvMetalHardware)

        let m2tsStream = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.v14.test/bdmv/00001.m2ts",
                containerHint: "m2ts"
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(m2tsStream.tier, .mpvMetalHardware)

        for codec in ["dts", "truehd", "mlp", "ape", "wavpack"] {
            let decision = StreamQualityAutoRouter.route(
                stream: StreamFeatureProfile(
                    url: "https://nas.v14.test/movies/audio_\(codec).mp4",
                    audioCodecHint: codec
                ),
                mpvAvailable: true
            )
            XCTAssertEqual(
                decision.tier,
                .mpvMetalHardware,
                "Non-Apple cinema audio (\(codec)) must route directly to .mpvMetalHardware"
            )
        }

        for nativeCodec in ["eac3", "ac3", "flac", "alac"] {
            let decision = StreamQualityAutoRouter.route(
                stream: StreamFeatureProfile(
                    url: "https://nas.v14.test/movies/audio_\(nativeCodec).mp4",
                    audioCodecHint: nativeCodec
                ),
                mpvAvailable: true
            )
            XCTAssertEqual(
                decision.tier,
                .avPlayerHardware,
                "Apple-native hardware audio (\(nativeCodec)) in MP4 must stay on Tier 1 AVPlayer"
            )
        }

        let aviStream = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.v14.test/archive/classic_film.avi",
                containerHint: "avi"
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(aviStream.tier, .mpvMultiCoreSoftware)
    }
}
