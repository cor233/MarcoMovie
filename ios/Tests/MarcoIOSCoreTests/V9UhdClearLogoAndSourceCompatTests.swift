// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — V9 UHD ClearLogo, Chinese Script Gate, Source Health Probe & 7x Source Compatibility Tests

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

// MARK: - Isolated V9 Mock URLProtocol

private struct V9MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?
    let customError: NSError?

    static func json(_ object: Any, statusCode: Int = 200) -> V9MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return V9MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            error: nil,
            customError: nil
        )
    }

    static func text(
        _ text: String,
        statusCode: Int = 200,
        contentType: String = "text/html; charset=utf-8"
    ) -> V9MockHttpReply {
        V9MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: Data(text.utf8),
            error: nil,
            customError: nil
        )
    }

    static func data(
        _ body: Data,
        statusCode: Int = 200,
        contentType: String = "image/png"
    ) -> V9MockHttpReply {
        V9MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: body,
            error: nil,
            customError: nil
        )
    }

    static func fail(_ code: URLError.Code) -> V9MockHttpReply {
        V9MockHttpReply(statusCode: 0, headers: [:], body: Data(), error: code, customError: nil)
    }
}

private final class V9MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V9MockHttpReply)?
    private static var recordedRequests: [URLRequest] = []

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V9MockHttpReply)?) {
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

        let reply = activeHandler?(request) ?? V9MockHttpReply.text("Not Found", statusCode: 404)
        if let customError = reply.customError {
            client?.urlProtocol(self, didFailWithError: customError)
            return
        }
        if let errCode = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(errCode))
            return
        }
        let url = request.url ?? URL(string: "https://mock.v9.test/")!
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

private final class V9LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ value: T) { self.storage = value }
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

// MARK: - V9 Core Test Suite

final class V9UhdClearLogoAndSourceCompatTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV9Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        V9MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        if let dir = tempRoot {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V9MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStorage(name: String) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        let suiteName = "com.pilipala.marcoMovie.v9.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        return IOSStorageManager(
            storageDirectory: dir,
            keychain: InMemoryKeychainStore(),
            defaults: defaults
        )
    }

    /// Builds a test URL via URLComponents from bare host and path components.
    private func makeTestUrl(
        scheme: String = "https",
        host: String,
        path: String,
        query: String? = nil,
        fragment: String? = nil
    ) -> String {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.path = path
        comps.percentEncodedQuery = query
        comps.fragment = fragment
        return comps.url?.absoluteString ?? ""
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeSyntheticTransparentLogoPng(
        width: Int = 400,
        height: Int = 120,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)] = [(50, 20, 300, 80)]
    ) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for rect in opaqueRects {
            for y in max(0, rect.y)..<min(height, rect.y + rect.h) {
                for x in max(0, rect.x)..<min(width, rect.x + rect.w) {
                    let offset = (y * width + x) * 4
                    pixels[offset] = 245
                    pixels[offset + 1] = 225
                    pixels[offset + 2] = 175
                    pixels[offset + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try XCTUnwrap(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        let cg = try XCTUnwrap(ctx.makeImage())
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
        fontSize: CGFloat = 96.0,
        kern: CGFloat = 14.0,
        width: Int = 520,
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
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(
            x: (CGFloat(width) - lineWidth) * 0.5,
            y: (CGFloat(height) - (ascent + descent)) * 0.5 + descent
        )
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

    // MARK: - 1. TMDB Portrait Gate, Backup Host Recovery, Season Fallback & Origin Metadata

    func testTmdbStrictPortraitGateBackupDomainRecoveryAndSeasonFallback() async throws {
        // 1A. Verify TMDB constants (V25 raised directProbeTimeoutSeconds to 4.5s; keyless cooldown stays 120.0s)
        XCTAssertEqual(TmdbNetworkCoordinator.directProbeTimeoutSeconds, 4.5, accuracy: 0.001)
        XCTAssertEqual(TmdbNetworkCoordinator.circuitBreakerDurationSeconds, 120.0, accuracy: 0.001)

        // 1B. selectBestTextlessKeyArtPath strict portrait gate: NEVER falls back to horizontal backdrops
        let horizontalBackdrop: [String: Any] = [
            "file_path": "/wide_16x9.jpg",
            "iso_639_1": NSNull(),
            "width": 1920,
            "height": 1080,
            "aspect_ratio": 1.778,
            "vote_average": 9.9,
            "vote_count": 200,
        ]
        let zhTaggedPoster: [String: Any] = [
            "file_path": "/zh_portrait_poster.jpg",
            "iso_639_1": "zh",
            "width": 1200,
            "height": 1800,
            "aspect_ratio": 0.667,
            "vote_average": 8.0,
            "vote_count": 40,
        ]
        let enTaggedPoster: [String: Any] = [
            "file_path": "/en_portrait_poster.jpg",
            "iso_639_1": "en",
            "width": 1200,
            "height": 1800,
            "aspect_ratio": 0.667,
            "vote_average": 9.5,
            "vote_count": 150,
        ]
        let onlyBackdropsJson: [String: Any] = [
            "posters": [[String: Any]](),
            "backdrops": [horizontalBackdrop],
        ]
        XCTAssertNil(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: onlyBackdropsJson,
                preferPortrait: true
            ),
            "preferPortrait == true must return nil when only horizontal backdrops exist"
        )
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: onlyBackdropsJson,
                preferPortrait: false
            ),
            "/wide_16x9.jpg",
            "preferPortrait == false must pick landscape textless backdrop"
        )

        let taggedPostersWithBackdrop: [String: Any] = [
            "posters": [enTaggedPoster, zhTaggedPoster],
            "backdrops": [horizontalBackdrop],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: taggedPostersWithBackdrop,
                preferPortrait: true
            ),
            "/zh_portrait_poster.jpg",
            "preferPortrait == true must rank tagged zh poster ahead of en poster and never fall back to horizontal backdrop"
        )

        // 1C. Season suffix stripping helper
        XCTAssertEqual(TmdbNetworkCoordinator.stripSeasonSuffix(from: "庆余年 第二季"), "庆余年")
        XCTAssertEqual(TmdbNetworkCoordinator.stripSeasonSuffix(from: "庆余年第二季"), "庆余年")
        XCTAssertEqual(TmdbNetworkCoordinator.stripSeasonSuffix(from: "权力的游戏 Season 2"), "权力的游戏")
        XCTAssertEqual(TmdbNetworkCoordinator.stripSeasonSuffix(from: "三体 S02"), "三体")
        XCTAssertNil(TmdbNetworkCoordinator.stripSeasonSuffix(from: "狂飙"))

        // 1D. Primary host timeout recovers via official backup api.tmdb.org without opening breaker
        let coord = TmdbNetworkCoordinator(enablePathMonitor: false)
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let storage = makeIsolatedStorage(name: "tmdb_backup_fallback")

        V9MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Bad", statusCode: 400)
            }
            if host == "api.themoviedb.org" {
                return .fail(.timedOut)
            }
            if host == "api.tmdb.org", url.path == "/3/search/multi" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "query" })?.value ?? ""
                if query.contains("第二季") {
                    return .json(["results": [[String: Any]]()])
                }
                return .json([
                    "results": [[
                        "media_type": "tv",
                        "id": 88088,
                        "name": "庆余年",
                        "original_name": "庆余年",
                        "original_language": "zh",
                        "origin_country": ["CN"],
                        "first_air_date": "2019-11-26",
                        "popularity": 150.0,
                    ]],
                ])
            }
            if host == "api.tmdb.org", url.path == "/3/tv/88088/images" {
                let lang = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "include_image_language" })?.value
                XCTAssertEqual(lang, "zh,cn,tw,hk,null,en,ja,ko")
                return .json([
                    "id": 88088,
                    "posters": [zhTaggedPoster],
                    "logos": [[
                        "file_path": "/qingyunian_zh.svg",
                        "iso_639_1": "zh",
                        "iso_3166_1": "CN",
                        "width": 600,
                        "height": 200,
                        "aspect_ratio": 3.0,
                        "vote_average": 9.0,
                    ]],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let sharedImages = await coord.fetchSharedImagesJson(
            title: "庆余年 第二季",
            year: "2024",
            apiKey: "v9_unit_key",
            session: session,
            storage: storage
        )
        let images = try XCTUnwrap(sharedImages, "Season fallback + official backup domain should recover /images payload")
        XCTAssertFalse(coord.isCircuitOpen(for: .api), "Backup host recovery must call recordSuccess and keep circuit closed")
        XCTAssertEqual(images["_marco_original_language"] as? String, "zh")
        XCTAssertEqual(images["_marco_origin_country"] as? [String], ["CN"])
        let logos = try XCTUnwrap(images["logos"] as? [[String: Any]])
        XCTAssertEqual(logos.count, 1)
    }

    // MARK: - 2. ClearLogo SVG->PNG Rasterization, Chinese Script Gate, Vision Verifier & Domestic Channels

    func testClearLogoSvgPngChineseScriptGateVisionVerifierAndDomesticChannels() async throws {
        // 2A. Chinese work language gate
        XCTAssertTrue(
            StylizedTitleLogoService.expectsChineseScript(
                title: "庆余年",
                area: "中国大陆",
                tag: "古装/权谋"
            )
        )
        XCTAssertTrue(
            StylizedTitleLogoService.expectsChineseScript(
                title: "长相思",
                tmdbOriginalLanguage: "zh",
                tmdbOriginCountries: ["CN"]
            )
        )
        XCTAssertTrue(
            StylizedTitleLogoService.expectsChineseScript(
                title: "唐朝诡事录",
                area: "",
                tag: "古装悬疑"
            )
        )
        XCTAssertFalse(
            StylizedTitleLogoService.expectsChineseScript(
                title: "复仇者联盟",
                area: "美国",
                tag: "漫威/科幻",
                tmdbOriginalLanguage: "en",
                tmdbOriginCountries: ["US"]
            )
        )
        XCTAssertFalse(
            StylizedTitleLogoService.expectsChineseScript(
                title: "蝙蝠侠",
                area: "美国",
                tag: "DC",
                tmdbOriginalLanguage: "en",
                tmdbOriginCountries: ["US"]
            )
        )

        // 2B. rankTmdbLogoFilePaths with expectsChineseScript == true MUST exclude en/ja/ko logos & include .svg
        let logos: [[String: Any]] = [
            ["file_path": "/en_only.png", "iso_639_1": "en", "width": 800, "height": 200, "vote_average": 9.9],
            ["file_path": "/ja_only.png", "iso_639_1": "ja", "width": 800, "height": 200, "vote_average": 9.8],
            ["file_path": "/ko_only.png", "iso_639_1": "ko", "width": 800, "height": 200, "vote_average": 9.7],
            ["file_path": "/null_unknown.png", "iso_639_1": NSNull(), "width": 700, "height": 200, "vote_average": 8.0],
            ["file_path": "/zh_vector.svg", "iso_639_1": "zh", "iso_3166_1": "CN", "width": 600, "height": 200, "vote_average": 9.2],
        ]
        let zhOnlyPaths = StylizedTitleLogoService.rankTmdbLogoFilePaths(from: logos, expectsChineseScript: true)
        XCTAssertEqual(zhOnlyPaths, ["/zh_vector.svg", "/null_unknown.png"])
        XCTAssertFalse(zhOnlyPaths.contains("/en_only.png"))
        XCTAssertFalse(zhOnlyPaths.contains("/ja_only.png"))
        XCTAssertFalse(zhOnlyPaths.contains("/ko_only.png"))
        XCTAssertEqual(StylizedTitleLogoService.rewriteTmdbLogoPathForCdn("/zh_vector.svg"), "/zh_vector.png")
        XCTAssertEqual(StylizedTitleLogoService.rewriteTmdbLogoPathForCdn("/zh_vector.SVG"), "/zh_vector.png")

        // 2C. LogoScriptVerifier deterministic text & image checks
        let rejectedEn = LogoScriptVerifier.evaluateRecognizedText("JOY OF LIFE", expectsChineseScript: true)
        XCTAssertFalse(rejectedEn.accepted, "English-only logo text must be rejected for Chinese/costume drama")
        XCTAssertEqual(rejectedEn.hanCount, 0)
        XCTAssertGreaterThanOrEqual(rejectedEn.latinCount, 3)

        let acceptedZh = LogoScriptVerifier.evaluateRecognizedText("庆余年", expectsChineseScript: true)
        XCTAssertTrue(acceptedZh.accepted)
        XCTAssertEqual(acceptedZh.hanCount, 3)

        let acceptedBilingual = LogoScriptVerifier.evaluateRecognizedText("庆余年 JOY OF LIFE", expectsChineseScript: true)
        XCTAssertTrue(acceptedBilingual.accepted, "Bilingual Chinese+English logo must be accepted")

        let acceptedForeign = LogoScriptVerifier.evaluateRecognizedText("AVENGERS", expectsChineseScript: false)
        XCTAssertTrue(acceptedForeign.accepted, "English logo must remain accepted for non-Chinese work")

        #if canImport(CoreGraphics) && canImport(ImageIO)
        let validLogoPng = try makeSyntheticTransparentLogoPng()
        let syntheticVerify = LogoScriptVerifier.verify(imageData: validLogoPng, expectsChineseScript: true)
        XCTAssertTrue(syntheticVerify.accepted, "Graphic/calligraphy PNG with zero Latin OCR should not be false-rejected")

        // 2D. End-to-end TMDB .svg -> .png rasterization download (with V17 100% Vision OCR verification)
        #if canImport(CoreText) && canImport(Vision)
        let zanghaiLogoPng = try makeCoreTextWordmarkPng(
            text: "藏海传",
            fontName: "PingFangSC-Semibold",
            fontSize: 96.0,
            kern: 14.0,
            width: 520,
            height: 180
        )
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(
            apiMirror: "https://tmdb-api.v9.test",
            imageMirror: "https://tmdb-img.v9.test"
        )
        let sawRasterizedPngRequest = V9LockedBox<Bool>(false)
        V9MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .fail(.badURL) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 9001,
                        "media_type": "tv",
                        "name": "藏海传",
                        "original_language": "zh",
                        "origin_country": ["CN"],
                        "first_air_date": "2025-05-01",
                        "popularity": 95.0,
                    ]],
                ])
            }
            if url.path.contains("/3/tv/9001/images") {
                return .json([
                    "logos": [
                        ["file_path": "/zanghai_en.png", "iso_639_1": "en", "width": 800, "height": 200, "vote_average": 9.9],
                        ["file_path": "/zanghai_zh.svg", "iso_639_1": "zh", "iso_3166_1": "CN", "width": 600, "height": 180, "vote_average": 8.5],
                    ],
                ])
            }
            if url.path.hasSuffix("/t/p/original/zanghai_zh.png") {
                sawRasterizedPngRequest.withLock { $0 = true }
                return .data(zanghaiLogoPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let logoService = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v9_svg_logo_cache", isDirectory: true))
        defer { logoService.clearAllCaches() }

        let resolved = await logoService.resolveLogo(
            for: CmsVideo(id: "v9_zanghai", title: "藏海传", year: "2025", area: "中国大陆", tag: "古装"),
            tmdbApiKey: "v9_key",
            isPrivate: false,
            session: session
        )
        XCTAssertNotNil(resolved, "TMDB .svg logo must be rasterized to .png and resolved cleanly")
        XCTAssertTrue(sawRasterizedPngRequest.withLock { $0 }, "TMDB CDN fetch must rewrite .svg -> .png at original")
        XCTAssertTrue(resolved?.sourceUrl.hasSuffix("/t/p/original/zanghai_zh.png") == true)
        #endif
        #endif

        // 2E. Bing turl upgrade must NOT include c=7 (preserves PNG alpha channel) and upgrades to w=1200
        let bingHtml = """
        <a m="{&quot;murl&quot;:&quot;https://cdn.v9.test/clearlogo.png&quot;,&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th?id=OIP.testAlpha&amp;c=7&amp;pid=ImgRaw&quot;,&quot;t&quot;:&quot;繁花 电影 clearlogo 透明PNG&quot;}"></a>
        """
        let bingCandidates = StylizedTitleLogoService.parseBingTransparentLogoCandidates(html: bingHtml, targetTitle: "繁花")
        let firstBing = try XCTUnwrap(bingCandidates.first)
        XCTAssertTrue(firstBing.contains("w=1200"))
        XCTAssertFalse(firstBing.contains("c=7"), "upgradeBingTurlForHighRes must strip c=7 so PNG alpha is preserved")

        // 2F. V10 Authoritative Bilibili explicit logo whitelist & Vision OCR title consistency gate
        let bilibiliItem: [String: Any] = [
            "title": "<em>繁花</em>",
            "season_id": 44556,
            "pubtime": 1703635200,
            "title_logo": "https://cdn.v9.test/fanhua_title_logo.png",
            "horizontal_logo": "https://cdn.v9.test/fanhua_horizontal_logo.png",
            "cover": "https://cdn.v9.test/fanhua_cover.png",
            "square_cover": "https://cdn.v9.test/fanhua_square_cover.png",
            "badge": "https://cdn.v9.test/fanhua_badge.png",
            "images": ["large": "https://cdn.v9.test/fanhua_images_large.png"],
        ]
        let bilibiliPayload: [String: Any] = [
            "data": [
                "result": [bilibiliItem],
            ],
        ]
        let bilibiliJson = try JSONSerialization.data(withJSONObject: bilibiliPayload)
        let bilibiliCandidates = StylizedTitleLogoService.parseBilibiliSearchExplicitLogoUrls(
            data: bilibiliJson,
            targetTitle: "繁花",
            year: "2023"
        )
        XCTAssertEqual(
            bilibiliCandidates,
            [
                "https://cdn.v9.test/fanhua_title_logo.png",
                "https://cdn.v9.test/fanhua_horizontal_logo.png",
            ],
            "parseBilibiliSearchExplicitLogoUrls must extract ONLY explicit title_logo/horizontal_logo fields and reject cover/square_cover/badge"
        )

        let emptyOcr = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "", targetTitle: "繁花")
        XCTAssertFalse(emptyOcr.accepted, "Empty OCR text must be rejected")
        XCTAssertEqual(emptyOcr.reason, "empty_ocr_no_text")

        let spamJianMo = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "3D JianMo", targetTitle: "繁花")
        XCTAssertFalse(spamJianMo.accepted, "Watermark '3D JianMo' must be rejected")
        XCTAssertTrue(spamJianMo.reason.hasPrefix("watermark_or_spam_rejected"))

        let spamQunYin = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "群音殿", targetTitle: "繁花")
        XCTAssertFalse(spamQunYin.accepted, "Watermark '群音殿' must be rejected")
        XCTAssertTrue(spamQunYin.reason.hasPrefix("watermark_or_spam_rejected"))

        let wrongTitle = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "笑到懵", targetTitle: "繁花")
        XCTAssertFalse(wrongTitle.accepted, "Unrelated OCR text '笑到懵' must be rejected")

        let matchedTitle = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "繁花", targetTitle: "繁花")
        XCTAssertTrue(matchedTitle.accepted, "Exact title '繁花' must be accepted by LogoTitleContentVerifier")
    }

    // MARK: - 3. Seven Third-Party Source Compatibility Root-Cause Fixes

    func testSevenThirdPartySourceCompatibilityFixes() async throws {
        // 3A. TLS error classification & strict-vs-relaxed host boundary
        for code in [-1201, -1202, -1203, -1204, -1205, -1206] {
            let err = NSError(domain: NSURLErrorDomain, code: code)
            XCTAssertTrue(ResilientHttpClient.isTlsCertificateError(err), "Code \(code) must be recognized as TLS cert error")
            let wrapped = NSError(domain: "MarcoWrapper", code: 1, userInfo: [NSUnderlyingErrorKey: err])
            XCTAssertTrue(ResilientHttpClient.isTlsCertificateError(wrapped), "Wrapped TLS code \(code) must be recognized")
        }
        XCTAssertFalse(ResilientHttpClient.isTlsCertificateError(URLError(.timedOut)))

        XCTAssertTrue(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://cms.thirdparty.example/api.php/provide/vod/")!))
        XCTAssertFalse(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://github.com/org/repo")!))
        XCTAssertFalse(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://raw.githubusercontent.com/org/repo/main/a.json")!))
        XCTAssertFalse(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://dav.jianguoyun.com/dav/")!))
        XCTAssertFalse(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://pan.quark.cn/s/abc")!))
        XCTAssertFalse(ResilientHttpClient.allowsRelaxedTls(for: URL(string: "https://api.openai.com/v1/chat/completions")!))

        // 3B. TVBox UA smart adaptation & automatic okhttp/3.15 retry on HTML anti-bot block page
        XCTAssertEqual(ResilientHttpClient.fallbackUserAgents.first, "okhttp/3.15")
        XCTAssertTrue(ResilientHttpClient.fallbackUserAgents.contains("okhttp/4.12.0"))
        XCTAssertTrue(CmsClient.looksLikeAntiBotHtmlBlock("<!DOCTYPE html><html><title>Just a moment...</title><body>人机验证</body></html>"))
        XCTAssertFalse(CmsClient.looksLikeAntiBotHtmlBlock(#"{"code":1,"list":[]}"#))

        let siteWithUa = CmsSite(
            key: "ua_gated_v9",
            name: "UA 鉴权站",
            type: 1,
            api: "https://ua-gate.v9.test/api.php/provide/vod/",
            ua: "CustomTvBoxUA/2.0"
        )
        let effHeaders = CmsClient.effectiveHeaders(for: siteWithUa)
        XCTAssertEqual(effHeaders["User-Agent"], "CustomTvBoxUA/2.0")

        let seenUAs = V9LockedBox<[String]>([])
        V9MockURLProtocol.setHandler { req in
            let ua = req.value(forHTTPHeaderField: "User-Agent") ?? ""
            seenUAs.withLock { $0.append(ua) }
            if ua.lowercased().contains("okhttp") {
                return .json([
                    "code": 1,
                    "class": [["type_id": 1, "type_name": "电影"]],
                    "list": [[
                        "vod_id": "101",
                        "vod_name": "测试影片",
                        "vod_pic": "https://cdn.v9.test/p.jpg",
                    ]],
                ])
            }
            return .text("<html><title>安全验证</title><body>Access Denied</body></html>", statusCode: 200)
        }
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let client = CmsClient(timeoutSeconds: 5, session: session, latencyTracker: SiteLatencyTracker())
        let homePayload = try await client.fetchHome(site: siteWithUa)
        XCTAssertEqual(homePayload.listing.videos.count, 1)
        let capturedUAs = seenUAs.withLock { $0 }
        XCTAssertTrue(capturedUAs.contains("CustomTvBoxUA/2.0"), "First attempt must carry site.ua")
        XCTAssertTrue(capturedUAs.contains("okhttp/3.15"), "HTML anti-bot block must auto-retry with okhttp/3.15")

        // 3C. MacCMS player_aaaa & player_data encrypt=0 / encrypt=1 / encrypt=2 decoding
        let rawStream = "https://stream.v9.test/hls/live_token?auth=abc&fmt=m3u8"
        let enc1Url = rawStream.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? rawStream
        let htmlEnc1 = #"<script>var player_aaaa={"flag":"play","encrypt":1,"url":"\#(enc1Url)"};</script>"#
        XCTAssertEqual(
            CmsClient.extractStaticPlayableUrl(fromHtml: htmlEnc1, pageUrl: "https://site.v9.test/play/1.html"),
            rawStream
        )

        let enc2Base64 = Data(enc1Url.utf8).base64EncodedString()
        let htmlEnc2 = #"<script>var player_data={"encrypt":"2","url":"\#(enc2Base64)"};</script>"#
        XCTAssertEqual(
            CmsClient.extractStaticPlayableUrl(fromHtml: htmlEnc2, pageUrl: "https://site.v9.test/play/2.html"),
            rawStream
        )

        // 3D. 123Pan mirror domains, Quark & Tianyi variants + no-fid raw share playback resolution
        for mirrorHost in ["www.123684.com", "www.123865.com", "www.123912.com", "www.123pan.cn"] {
            let mirrorUrl = makeTestUrl(host: mirrorHost, path: "/s/abcd-1234")
            XCTAssertEqual(
                CloudShareUrlNormalizer.cloudProviderForShare(mirrorUrl),
                "pan123",
                "123Pan mirror \(mirrorHost) must map to pan123"
            )
            XCTAssertNotNil(
                try CloudShareUrlNormalizer.normalizeCloudShareUrl(mirrorUrl),
                "123Pan mirror \(mirrorHost) must normalize cleanly"
            )
        }
        let quarkDriveVariant = makeTestUrl(host: "drive.quark.cn", path: "/s/1234567890ab")
        XCTAssertEqual(CloudShareUrlNormalizer.cloudProviderForShare(quarkDriveVariant), "quark")
        XCTAssertNotNil(QuarkDriveClient.parseShareUrl(quarkDriveVariant))

        let tianyiH5Variant = makeTestUrl(host: "h5.cloud.189.cn", path: "/t/abcDEF123")
        XCTAssertEqual(CloudShareUrlNormalizer.cloudProviderForShare(tianyiH5Variant), "tianyi")

        let shareFiles = CloudShareListResult(
            provider: "quark",
            normalizedShareUrl: quarkDriveVariant,
            shareTitle: "测试合集",
            files: [
                CloudShareFileEntry(provider: "quark", fid: "f1", fileName: "S01E01.4K.mkv", size: 2_000_000_000, shareFidToken: "tok1"),
                CloudShareFileEntry(provider: "quark", fid: "f2", fileName: "S01E02.4K.mkv", size: 2_100_000_000, shareFidToken: "tok2"),
            ]
        )
        XCTAssertEqual(
            CloudShareClient.selectPlaybackFile(from: shareFiles, preferredFid: "", rawUrl: "mmshare://quark?share=abc")?.fid,
            "f1",
            "Missing fid must select first valid video file"
        )
        XCTAssertEqual(
            CloudShareClient.selectPlaybackFile(from: shareFiles, preferredFid: "", rawUrl: "mmshare://quark?share=abc&ep=S01E02")?.fid,
            "f2",
            "Episode hint in query must pick matching file when fid is absent"
        )

        // 3E. csp_* variant suffix normalization (Guard / 4K / Pro / Max / V2 / New)
        XCTAssertEqual(CmsSite.stripCspVariantSuffixes("csp_XBPQ4K"), "csp_xbpq")
        XCTAssertEqual(CmsSite.stripCspVariantSuffixes("csp_WoggMaxGuard"), "csp_wogg")
        XCTAssertEqual(CmsSite.stripCspVariantSuffixes("csp_AppFoxPro"), "csp_appfox")
        XCTAssertEqual(CmsSite.stripCspVariantSuffixes("csp_AppV2"), "csp_appv2")
        XCTAssertEqual(CmsSite.stripCspVariantSuffixes("csp_LiteApple"), "csp_liteapple")

        let xbpq4k = CmsSite(key: "x4k", name: "XBPQ 4K", type: 3, api: "csp_XBPQ4K", ext: #"{"站名":"测试"}"#)
        let woggMax = CmsSite(key: "wmax", name: "玩偶 Max", type: 3, api: "csp_WoggMax", ext: #"{"siteUrl":"https://wogg.v9.test"}"#, jar: "https://wogg.v9.test/spider.jar")
        let nanguaPro = CmsSite(key: "ngpro", name: "南瓜 Pro", type: 3, api: "csp_NanguaPro", ext: "https://ng.v9.test")
        XCTAssertTrue(xbpq4k.supported, "csp_XBPQ4K must be recognized as supported")
        XCTAssertTrue(woggMax.supported, "csp_WoggMax must be recognized as supported")
        XCTAssertTrue(nanguaPro.supported, "csp_NanguaPro must be recognized as supported")

        // 3F. Anti-hotlink & extensionless HLS auto-proxy routing
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/api/hls/channel1?token=abc")!,
                headers: [:],
                stripHlsAds: true
            ),
            "Extensionless HLS stream must route through LocalHeaderProxyServer"
        )
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/play?id=123&format=hls")!,
                headers: [:],
                stripHlsAds: true
            ),
            "Query format=hls extensionless stream must route through LocalHeaderProxyServer"
        )
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/video/12345")!,
                headers: ["Referer": "https://site.v9.test/"],
                stripHlsAds: false
            ),
            "Non-container stream carrying Referer must route through LocalHeaderProxyServer"
        )
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/movie.mp4")!,
                headers: ["Origin": "https://player.v9.test"],
                stripHlsAds: false
            ),
            "Stream carrying anti-hotlink Origin must route through LocalHeaderProxyServer"
        )
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/movie.mp4")!,
                headers: ["Cookie": "session=xyz"],
                stripHlsAds: false
            ),
            "Stream carrying Cookie must route through LocalHeaderProxyServer"
        )
        XCTAssertFalse(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://stream.v9.test/movie.mp4")!,
                headers: ["User-Agent": "MarcoTest/1.0"],
                stripHlsAds: false
            ),
            "Plain MP4 without anti-hotlink headers must stay direct"
        )

        // 3G. PlaybackSessionCoordinator TLS / 403 error detection
        XCTAssertTrue(PlaybackSessionCoordinator.isTlsOrForbiddenFailureMessage("avplayer_error_log_-1202"))
        XCTAssertTrue(PlaybackSessionCoordinator.isTlsOrForbiddenFailureMessage("SSL server certificate untrusted (code=-1203)"))
        XCTAssertTrue(PlaybackSessionCoordinator.isTlsOrForbiddenFailureMessage("avplayer_error_log_403"))
        XCTAssertFalse(PlaybackSessionCoordinator.isTlsOrForbiddenFailureMessage("EOF reached"))
    }

    // MARK: - 4. SourceHealthProbeService, Latency Tracker, Storage Persistence & Depot Removal

    func testSourceHealthProbeServicePersistenceAndDepotCleanup() async throws {
        let storage = makeIsolatedStorage(name: "v9_health_probe")
        let tracker = SiteLatencyTracker()
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let cmsClient = CmsClient(timeoutSeconds: 4, session: session, latencyTracker: tracker)
        let probeService = SourceHealthProbeService(cmsClient: cmsClient, storage: storage, latencyTracker: tracker)

        // 4A. Site probe covering all 6 health states + latency sync + disk persistence
        let sites = [
            CmsSite(key: "s_fast", name: "极速源", type: 1, api: "https://fast.v9.test/vod/"),
            CmsSite(key: "s_slow", name: "慢速源", type: 1, api: "https://slow.v9.test/vod/"),
            CmsSite(key: "s_empty", name: "空列表源", type: 1, api: "https://empty.v9.test/vod/"),
            CmsSite(key: "s_parse", name: "解析异常源", type: 1, api: "https://parse.v9.test/vod/"),
            CmsSite(key: "s_dead", name: "失效源", type: 1, api: "https://dead.v9.test/vod/"),
            CmsSite(key: "s_unsup", name: "受限源", type: 3, api: "csp_UnknownCustomOnly"),
        ]

        let progressEvents = V9LockedBox<[SiteHealthProbeProgress]>([])
        let siteResults = await probeService.probeSites(
            sites: sites,
            maxConcurrency: 4,
            perSiteTimeoutSeconds: 3.0,
            persistResults: true,
            customHandler: { site in
                switch site.key {
                case "s_fast": return .healthy(latencyMs: 136, count: 24)
                case "s_slow": return .slow(latencyMs: 2650, count: 12)
                case "s_empty": return .empty(latencyMs: 210)
                case "s_parse": return .parseFailed(reason: "JSON 格式错误")
                case "s_dead": return .unreachable(reason: "HTTP 502")
                default: return .unsupported(reason: "需要 JAR")
                }
            },
            onProgress: { prog in
                progressEvents.withLock { $0.append(prog) }
            }
        )

        XCTAssertEqual(siteResults.count, 6)
        XCTAssertEqual(siteResults["s_fast"]?.status.shortBadgeText, "136ms")
        XCTAssertEqual(siteResults["s_slow"]?.status.shortBadgeText, "慢 2650ms")
        XCTAssertEqual(siteResults["s_empty"]?.status.shortBadgeText, "空源")
        XCTAssertEqual(siteResults["s_parse"]?.status.shortBadgeText, "解析异常")
        XCTAssertEqual(siteResults["s_dead"]?.status.shortBadgeText, "失效")
        XCTAssertEqual(siteResults["s_unsup"]?.status.shortBadgeText, "受限")

        let lastProgress = try XCTUnwrap(progressEvents.withLock { $0.last })
        XCTAssertEqual(lastProgress.completed, 6)
        XCTAssertEqual(lastProgress.total, 6)
        XCTAssertEqual(lastProgress.healthyCount, 2)
        XCTAssertEqual(lastProgress.issueCount, 4)

        XCTAssertLessThan(
            tracker.score(for: "s_fast"),
            tracker.score(for: "s_dead"),
            "SiteLatencyTracker must score healthy fast site far better than unreachable site"
        )

        storage.flushPendingDiskWrites()
        let persistedSites = storage.siteHealthResults()
        XCTAssertEqual(persistedSites["s_fast"]?.status, .healthy(latencyMs: 136, count: 24))
        XCTAssertEqual(persistedSites["s_dead"]?.status, .unreachable(reason: "HTTP 502"))

        // 4B. Real home-empty -> search verification fallback path
        let emptyHomeSite = CmsSite(
            key: "s_search_only",
            name: "搜索可用源",
            type: 1,
            api: "https://search-only.v9.test/api.php/provide/vod/",
            searchable: true
        )
        V9MockURLProtocol.setHandler { req in
            let q = req.url?.query ?? ""
            if q.contains("wd=") {
                return .json([
                    "code": 1,
                    "list": [["vod_id": "99", "vod_name": "电影测试"]],
                ])
            }
            return .json([
                "code": 1,
                "class": [["type_id": 1, "type_name": "电影"]],
                "list": [[String: Any]](),
            ])
        }
        let liveSearchOnly = await probeService.probeSites(
            sites: [emptyHomeSite],
            maxConcurrency: 2,
            perSiteTimeoutSeconds: 4.0,
            persistResults: false
        )
        XCTAssertTrue(
            liveSearchOnly["s_search_only"]?.status.isHealthyOrSlow == true,
            "Site with empty home list but working search must probe healthy"
        )

        // 4C. Multi-depot probe + storage persistence + active-depot fallback & last-depot protection
        let subDepots = [
            CmsDepot(name: "主仓", url: "https://depot-main.v9.test/tv.json", subscriptionId: "sub_v9"),
            CmsDepot(name: "备用仓", url: "https://depot-backup.v9.test/tv.json", subscriptionId: "sub_v9"),
            CmsDepot(name: "失效仓", url: "https://depot-dead.v9.test/tv.json", subscriptionId: "sub_v9"),
        ]
        let depotResults = await probeService.probeDepots(
            depots: subDepots,
            maxConcurrency: 3,
            perDepotTimeoutSeconds: 3.0,
            persistResults: true,
            customHandler: { depot in
                if depot.url.contains("dead") {
                    return .dead(reason: "HTTP 404")
                }
                return .healthy(latencyMs: 180, siteCount: 32)
            }
        )
        XCTAssertEqual(depotResults.count, 3)
        XCTAssertEqual(depotResults["https://depot-main.v9.test/tv.json"]?.status.shortBadgeText, "32源 · 180ms")
        XCTAssertEqual(depotResults["https://depot-dead.v9.test/tv.json"]?.status.shortBadgeText, "失效")
        XCTAssertEqual(storage.depotHealthResults().count, 3)

        let rawMultiJson = #"{"sites":[{"key":"k1","name":"测试源","type":1,"api":"https://fast.v9.test/vod/"}]}"#
        let upserted = try storage.upsertSubscription(
            id: "sub_v9",
            name: "测试多仓",
            url: "https://warehouse.v9.test/dc.json",
            rawContent: rawMultiJson,
            group: "默认分组",
            warehouseUrl: "https://warehouse.v9.test/dc.json",
            activeDepotUrl: "https://depot-main.v9.test/tv.json",
            activeDepotName: "主仓",
            depots: subDepots
        ).entry

        // Deleting dead + active depot removes 2 depots and picks remaining "备用仓" as fallback
        let removal = try XCTUnwrap(
            storage.removeDepots(
                urls: ["https://depot-dead.v9.test/tv.json", "https://depot-main.v9.test/tv.json"],
                fromSubscriptionId: upserted.id
            )
        )
        XCTAssertTrue(removal.removedActiveDepot)
        XCTAssertEqual(removal.updatedEntry.depots.count, 1)
        XCTAssertEqual(removal.fallbackDepot?.url, "https://depot-backup.v9.test/tv.json")

        // Attempting to delete the VERY LAST depot must protect it
        let protectLast = try XCTUnwrap(
            storage.removeDepots(
                urls: ["https://depot-backup.v9.test/tv.json"],
                fromSubscriptionId: upserted.id
            )
        )
        XCTAssertEqual(protectLast.updatedEntry.depots.count, 1, "Must always protect at least 1 depot")
    }
}
