// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import XCTest
@testable import MarcoIOSCore

#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(Vision)
import Vision
#endif

// MARK: - Concurrency & Mock Transport Helpers

private final class V26LockedBox<Value>: @unchecked Sendable {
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
            defer { lock.unlock() }
            storage = newValue
        }
    }

    @discardableResult
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private struct V26MockHTTPResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data

    static func json(_ obj: Any, statusCode: Int = 200) -> V26MockHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return V26MockHTTPResponse(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data
        )
    }
}

private final class V26MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let handlerBox = V26LockedBox<(@Sendable (URLRequest) -> V26MockHTTPResponse)?>(nil)

    static func setHandler(_ handler: (@Sendable (URLRequest) -> V26MockHTTPResponse)?) {
        handlerBox.value = handler
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let responseSpec = Self.handlerBox.value?(request) ?? V26MockHTTPResponse(
            statusCode: 404,
            headers: [:],
            body: Data()
        )
        let http = HTTPURLResponse(
            url: url,
            statusCode: responseSpec.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: responseSpec.headers
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseSpec.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - V26 Comprehensive Core Regression Suite

final class V26DuoHeaderCuratedPosterClearLogoAndAiWorkshopTests: XCTestCase {

    override func tearDown() {
        V26MockURLProtocol.setHandler(nil)
        super.tearDown()
    }

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V26MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }

    private func makeUnlockedAiEnvironment(
        tempDir: URL,
        session: URLSession? = nil,
        configureModel: Bool = false
    ) throws -> (storage: IOSStorageManager, aiService: AiService) {
        let storage = IOSStorageManager(
            storageDirectory: tempDir,
            keychain: InMemoryKeychainStore()
        )
        if configureModel {
            storage.saveAiConfig(
                AiConfig(
                    enabled: true,
                    authMode: .apiKey,
                    protocolType: .openaiCompatible,
                    baseUrl: "https://ai-v26.marco.test/v1",
                    model: "marco-v26-test",
                    fastModel: "marco-v26-test",
                    subtitleTranslateEnabled: true,
                    subtitleRefinementMode: .alwaysRefine,
                    subtitleDisplayStyle: .bilingualZhTop,
                    autoOverwriteIncompleteSubtitles: true
                )
            )
            try storage.setAiSecret("sk-v26-unit-secret")
        }

        let aiService = AiService(storage: storage, session: session)
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyHex = privateKey.publicKey.rawRepresentation
            .map { String(format: "%02x", $0) }
            .joined()
        aiService.labPasscodePublicKeyHex = publicKeyHex
        let token = try AiLabPasscodeVerifier.signForTesting(
            payload: ["v": 1, "tag": "v26-unit", "plat": "ios", "exp_oauth": true],
            privateKey: privateKey
        )
        _ = try aiService.saveLabPasscode(token, publicKeyHex: publicKeyHex)
        return (storage, aiService)
    }

    private func makeStoredGzipPayload(for payload: Data) -> Data {
        precondition(payload.count <= 65_535)
        var out = Data([
            0x1F, 0x8B, // GZIP magic
            0x08,       // DEFLATE
            0x00,       // FLG
            0x00, 0x00, 0x00, 0x00, // MTIME
            0x00,       // XFL
            0xFF,       // OS (unknown)
        ])
        // Single final stored DEFLATE block (BFINAL=1, BTYPE=00 -> 0x01)
        out.append(0x01)
        let len = UInt16(payload.count)
        let nlen = ~len
        out.append(UInt8(len & 0xFF))
        out.append(UInt8((len >> 8) & 0xFF))
        out.append(UInt8(nlen & 0xFF))
        out.append(UInt8((nlen >> 8) & 0xFF))
        out.append(payload)
        let crc = MarcoZipArchiveReader.crc32(payload)
        out.append(UInt8(crc & 0xFF))
        out.append(UInt8((crc >> 8) & 0xFF))
        out.append(UInt8((crc >> 16) & 0xFF))
        out.append(UInt8((crc >> 24) & 0xFF))
        let isize = UInt32(truncatingIfNeeded: payload.count)
        out.append(UInt8(isize & 0xFF))
        out.append(UInt8((isize >> 8) & 0xFF))
        out.append(UInt8((isize >> 16) & 0xFF))
        out.append(UInt8((isize >> 24) & 0xFF))
        return out
    }

    private func makeHttpResponse(url: URL, statusCode: Int = 200, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    private func extractRequestBody(_ request: URLRequest) -> Data {
        if let direct = request.httpBody {
            return direct
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let readCount = stream.read(&buffer, maxLength: buffer.count)
            if readCount <= 0 { break }
            out.append(buffer, count: readCount)
        }
        return out
    }

    #if canImport(CoreGraphics) && canImport(CoreText)
    private func makeSyntheticPosterImage(
        lines: [String],
        width: Int = 540,
        height: Int = 780
    ) throws -> CGImage {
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
        // High-contrast light poster background for reliable Vision OCR
        ctx.setFillColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 48.0, nil)
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [0.05, 0.05, 0.08, 1.0]))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
        ]

        ctx.textMatrix = .identity
        for (idx, text) in lines.enumerated() {
            let ctLine = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: attrs) as CFAttributedString
            )
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            let drawX = max(20.0, (CGFloat(width) - lineWidth) * 0.5)
            let drawY = CGFloat(height) - 160.0 - CGFloat(idx) * 100.0
            ctx.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(ctLine, ctx)
        }

        return try XCTUnwrap(ctx.makeImage())
    }
    #endif

    // MARK: - 1. Home Non-Directory Dirty "folder"/"dir"/"directory" Label Sanitization

    func testHomeNonDirectoryDirtyFolderRemarksAndTagsAreSanitized() {
        XCTAssertEqual(CmsVideo.nonDirectoryDirtyRemarkTokens, ["folder", "dir", "directory"])

        let dirtyPlayables: [(remarks: String, tag: String)] = [
            ("folder", "dir"),
            ("  FOLDER  ", "Directory"),
            ("Dir", "folder"),
            ("DIRECTORY", "directory"),
        ]
        for pair in dirtyPlayables {
            let video = CmsVideo(
                id: "v1",
                title: "繁花",
                remarks: pair.remarks,
                tag: pair.tag
            )
            XCTAssertFalse(video.isDirectoryItem)
            XCTAssertEqual(video.sanitizedRemarks, "", "Non-directory dirty remarks '\(pair.remarks)' must be stripped")
            XCTAssertEqual(video.sanitizedTag, "", "Non-directory dirty tag '\(pair.tag)' must be stripped")
        }

        // Legitimate playable remarks & tags must remain intact
        let normalVideo = CmsVideo(
            id: "v2",
            title: "三体",
            remarks: "全30集",
            tag: "科幻"
        )
        XCTAssertFalse(normalVideo.isDirectoryItem)
        XCTAssertEqual(normalVideo.sanitizedRemarks, "全30集")
        XCTAssertEqual(normalVideo.sanitizedTag, "科幻")

        // Directory items (tag == "media-folder") must keep directory semantics intact
        let dirItem = CmsVideo(
            id: "d1",
            title: "4K 原盘目录",
            remarks: "folder",
            tag: "media-folder"
        )
        XCTAssertTrue(dirItem.isDirectoryItem)
        XCTAssertEqual(dirItem.sanitizedRemarks, "folder")
        XCTAssertEqual(dirItem.sanitizedTag, "media-folder")
        XCTAssertEqual(CmsVideo.sanitizeNonDirectoryLabel("dir", isDirectory: true), "dir")
        XCTAssertEqual(CmsVideo.sanitizeNonDirectoryLabel("dir", isDirectory: false), "")
    }

    // MARK: - 2. Duo Top Header Tight Camera Avoidance & Side-Rail Occlusion Separation

    func testDuoTopHeaderTightCameraAvoidanceAndSideRailOcclusionSeparation() {
        // V26 tightened baselines
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterPortraitTopRightAvoidance, 88.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterLandscapeTopRightAvoidance, 88.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerTopRightAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerPortraitTopRightAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterPortraitContentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerContentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoSideRailOcclusionEdgeBand, 92.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoRow1OcclusionPadding, 10.0, accuracy: 1e-6)

        // Side-rail vertical occlusion on right edge (minX = 414 >= 482 - 92 = 390, maxY = 172):
        // MUST expand verticalRailTopClearance, and MUST NOT inflate full-width contentBelowStatusMinY!
        let rightRailOcc = DuoLayoutRect(x: 414.0, y: 8.0, width: 62.0, height: 164.0)
        XCTAssertTrue(DuoPostureLayoutMath.isSideRailVerticalOcclusion(rightRailOcc, boundsWidth: 482.0))

        let outerWithRightRailOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 716.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: rightRailOcc)],
            simulatedOverride: .duoOuter
        )
        let outerHeader = outerWithRightRailOcc.statusHeaderGeometry
        XCTAssertEqual(
            outerHeader.contentBelowStatusMinY,
            76.0,
            accuracy: 1e-6,
            "Side-rail vertical occlusion (minX >= W-92) must NEVER push full-width contentBelowStatusMinY into a 110pt void"
        )
        XCTAssertGreaterThanOrEqual(
            outerHeader.verticalRailTopClearance,
            182.0,
            "Side-rail vertical occlusion must still protect verticalRailTopClearance"
        )
        XCTAssertEqual(
            outerHeader.topRowTrailingAvoidance,
            88.0,
            accuracy: 1e-6,
            "With only side-rail occlusion (minX=414 -> 482-414+10=78 <= 88), outer Row-1 hugs camera at 88pt"
        )

        // Mirror check: left-edge side-rail vertical occlusion (maxX = 82 <= 92, maxY = 170)
        let leftRailOcc = DuoLayoutRect(x: 12.0, y: 8.0, width: 70.0, height: 162.0)
        XCTAssertTrue(DuoPostureLayoutMath.isSideRailVerticalOcclusion(leftRailOcc, boundsWidth: 716.0))
        let outerLandLeadingOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 716.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0,
            detectedReservedRegions: [DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: leftRailOcc)],
            simulatedOverride: .duoOuterLandscape
        )
        XCTAssertEqual(
            outerLandLeadingOcc.statusHeaderGeometry.contentBelowStatusMinY,
            76.0,
            accuracy: 1e-6,
            "Leading side-rail vertical occlusion (maxX <= 92) must NEVER inflate contentBelowStatusMinY"
        )
        XCTAssertGreaterThanOrEqual(
            outerLandLeadingOcc.statusHeaderGeometry.verticalRailTopClearance,
            leftRailOcc.maxY + 12.0
        )

        // Wide horizontal Row-1 occlusion (Wi-Fi / clock / Dynamic Island: minX = 760 < 950 - 92 = 858, maxY = 66):
        // MUST trigger dynamic Row-1 trailing avoidance = (W - occ.minX) + 10pt = (950 - 760) + 10 = 200pt!
        let wideRow1Occ = DuoLayoutRect(x: 760.0, y: 20.0, width: 170.0, height: 46.0)
        XCTAssertFalse(DuoPostureLayoutMath.isSideRailVerticalOcclusion(wideRow1Occ, boundsWidth: 950.0))

        let innerWithWideOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: wideRow1Occ)],
            simulatedOverride: .duoInnerLandscape
        )
        XCTAssertEqual(
            innerWithWideOcc.statusHeaderGeometry.topRowTrailingAvoidance,
            (950.0 - 760.0) + 10.0,
            accuracy: 1e-6,
            "Wide Row-1 horizontal occlusion must compute dynamic (W - occ.minX) + 10pt trailing avoidance"
        )
        XCTAssertEqual(
            innerWithWideOcc.statusHeaderGeometry.contentBelowStatusMinY,
            76.0,
            accuracy: 1e-6,
            "Row-1 occlusion at maxY=66 (+8=74 <= 76) keeps compact 76pt content top"
        )

        // Inner without wide occlusion stays tightly at 116pt baseline
        let innerClean = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            simulatedOverride: .duoInnerLandscape
        )
        XCTAssertEqual(innerClean.statusHeaderGeometry.topRowTrailingAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(innerClean.statusHeaderGeometry.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
    }

    // MARK: - 3. Curated Discovery Full-Bleed Coaxial Centering & 3D Perspective Anti-Clipping

    func testCuratedDuoCoaxialStageLayoutAnd3DDeckAntiClipping() {
        // Inner landscape (trailing standard vertical rail -> 80pt net clearance)
        let innerMetrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            simulatedOverride: .duoInnerLandscape
        )
        let innerStage = DuoPostureLayoutMath.curatedDuoStageLayout(
            for: innerMetrics,
            boundsWidth: 950.0,
            captionHeight: 42.0
        )
        XCTAssertEqual(innerStage.railNetClearance, 80.0, accuracy: 1e-6)
        XCTAssertEqual(innerStage.stageLeadingInset, 0.0, accuracy: 1e-6)
        XCTAssertEqual(innerStage.stageTrailingInset, 80.0, accuracy: 1e-6)
        XCTAssertEqual(innerStage.stageCenterX, innerStage.captionCenterX, accuracy: 1e-6)
        XCTAssertEqual(innerStage.stageCenterX, (950.0 - 80.0) * 0.5, accuracy: 1e-6)
        XCTAssertEqual(innerStage.stageTop, 124.0, accuracy: 1e-6)

        // Outer landscape with mirrored leading compact rail -> 68pt net clearance on leading edge
        let outerLandLeading = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 716.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0,
            simulatedOverride: .duoOuterLandscape
        )
        let outerLandStage = DuoPostureLayoutMath.curatedDuoStageLayout(
            for: outerLandLeading,
            boundsWidth: 716.0,
            captionHeight: 30.0
        )
        XCTAssertEqual(outerLandStage.railNetClearance, 68.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandStage.stageLeadingInset, 68.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandStage.stageTrailingInset, 0.0, accuracy: 1e-6)
        XCTAssertEqual(outerLandStage.stageCenterX, outerLandStage.captionCenterX, accuracy: 1e-6)
        XCTAssertEqual(outerLandStage.stageCenterX, 68.0 + (716.0 - 68.0) * 0.5, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(outerLandStage.stageTop, 124.0)

        // Gold Chronicle 3D perspective width guard (posZ = +44pt, persp = 1000/956):
        // projectedFocusWidth must NEVER clip left/right stage edges even on narrow screens.
        for stageW in [320.0, 390.0, 402.0, 482.0, 870.0] {
            let gold = DuoPostureLayoutMath.curatedGoldChronicleCardLayout(
                stageWidth: stageW,
                perspectiveDistance: 1000.0,
                focusZ: 44.0,
                horizontalBreathingMargin: 24.0
            )
            XCTAssertEqual(gold.centerX, stageW * 0.5, accuracy: 1e-6)
            XCTAssertLessThanOrEqual(
                gold.projectedFocusWidth,
                stageW - 24.0 + 0.01,
                "Gold Chronicle 3D projected width must never clip stageWidth=\(stageW)"
            )
            XCTAssertLessThan(gold.cardWidth, gold.projectedFocusWidth)
        }

        // Hardcover Deck narrow-screen symmetric centering & overflow guard
        for stageW in [320.0, 360.0, 402.0, 648.0] {
            let deck = DuoPostureLayoutMath.curatedHardcoverDeckHorizontalLayout(
                stageWidth: stageW,
                cardWidth: 190.0,
                stackSpread: 0.65,
                itemCount: 8
            )
            XCTAssertLessThanOrEqual(
                deck.totalGroupWidth,
                stageW - 24.0 + 0.01,
                "Hardcover deck group width must fit inside stageWidth=\(stageW) with >=24pt horizontal breathing"
            )
            let expectedLeft = max(12.0, (stageW - deck.totalGroupWidth) * 0.5)
            XCTAssertEqual(deck.startLeftX, expectedLeft, accuracy: 1e-6)
            XCTAssertLessThanOrEqual(deck.startLeftX + deck.totalGroupWidth, stageW - 11.99)
            if stageW < 380.0 {
                XCTAssertLessThanOrEqual(deck.visibleCascadeCount, 3)
            }
        }
    }

    // MARK: - 4. Official Poster Purity Gate & Anti-Corporate ClearLogo Verification

    func testBaiduBaikeFilmTvEntityGateAndPolysemyJump() {
        // 1. Reject Chinese idiom / pinyin / dictionary Baike page
        let idiomHtml = """
        <html><head>
        <meta name="description" content="风声鹤唳，汉语成语，拼音是 fēng shēng hè lì，释义为形容惊慌失措，出处《晋书·谢玄传》，近义词草木皆兵。">
        </head><body><div class="lemma-summary">成语词典 基本解释 米字格 田字格 造句</div></body></html>
        """
        XCTAssertFalse(
            BookCoverArtworkFilter.isBaiduBaikeFilmTvEntityPage(
                pageTitle: "风声鹤唳（汉语成语）_百度百科",
                htmlPrefix: idiomHtml
            ),
            "Baidu Baike Chinese idiom/pinyin entry must be rejected"
        )

        // 2. Accept genuine film/TV Baike page
        let filmHtml = """
        <html><head>
        <meta name="description" content="《风声》是由陈国富、高群书联合执导，周迅、李冰冰、张涵予领衔主演的谍战电影，于2009年9月30日上映。">
        </head><body><dl><dt>导演</dt><dd>陈国富</dd><dt>上映时间</dt><dd>2009年</dd><dt>片长</dt><dd>118分钟</dd></dl></body></html>
        """
        XCTAssertTrue(
            BookCoverArtworkFilter.isBaiduBaikeFilmTvEntityPage(
                pageTitle: "风声（2009年陈国富执导电影）_百度百科",
                htmlPrefix: filmHtml
            ),
            "Genuine film/TV Baidu Baike entry must pass positive entity validation"
        )

        // 3. Extract film/TV polysemy jump URL from disambiguation HTML (ignoring novel/idiom links)
        let polysemyHtml = """
        <html><body>
        <div class="polysemantList-wrapper">
          <a href="/item/%E7%8B%82%E9%A3%99/10001" title="狂飙（汉语词语）">狂飙（汉语词语）</a>
          <a href="/item/%E7%8B%82%E9%A3%99/10002" title="狂飙（同名长篇小说）">狂飙（长篇小说）</a>
          <a href="/item/%E7%8B%82%E9%A3%99/62019888" title="狂飙（2023年徐纪周执导的电视剧）">狂飙（2023年电视剧）</a>
        </div>
        </body></html>
        """
        let jumped = BookCoverArtworkFilter.extractBaiduBaikeFilmTvPolysemyUrl(
            from: polysemyHtml,
            targetTitle: "狂飙",
            year: "2023"
        )
        XCTAssertEqual(jumped, "https://baike.baidu.com/item/%E7%8B%82%E9%A3%99/62019888")

        // 4. SSR JSON polysemantList extraction fallback
        let ssrJsonHtml = """
        <script>window.__DATA__ = {"polysemantList":[
          {"isCurrent":true,"lemmaTitle":"长相思","lemmaDesc":"汉语词语","lemmaId":"11111"},
          {"isCurrent":false,"lemmaTitle":"长相思","lemmaDesc":"桐华创作长篇小说","lemmaId":"22222"},
          {"isCurrent":false,"lemmaTitle":"长相思","lemmaDesc":"2023年杨紫主演的古装电视剧","lemmaId":"33333"}
        ]};</script>
        """
        let ssrJump = BookCoverArtworkFilter.extractBaiduBaikeFilmTvPolysemyUrl(
            from: ssrJsonHtml,
            targetTitle: "长相思",
            year: "2023"
        )
        XCTAssertNotNil(ssrJump)
        XCTAssertTrue(ssrJump?.hasSuffix("/33333") == true, "SSR JSON polysemy must pick film/TV lemmaId 33333")
    }

    func testSocialGossipWeiboXiaohongshuUrlAndVisionOcrPurityGate() throws {
        // Dynamically assembled blocked social-media URLs (avoids static host literals)
        let weiboHost = "wx2." + "sinaimg.cn"
        let xhsHost = "sns-webpic." + "xhscdn.com"
        let weiboUrl = "https://" + weiboHost + "/mw690/007testposter.jpg"
        let xhsUrl = "https://" + xhsHost + "/1040g00830abc_poster.webp"
        let gossipQueryUrl = "https://cdn.marco.test/img?tag=%E5%BE%AE%E5%8D%9A%E8%BF%BD%E5%89%A7%E5%9B%A2_%E8%B7%AF%E9%80%8F%E7%94%9F%E5%9B%BE.jpg"
        let idiomUrl = "https://cdn.marco.test/sheet/米字格_汉语成语_拼音.png"
        let cleanUrl = "https://cdn.marco.test/official/poster_2025_vertical.jpg"

        XCTAssertTrue(BookCoverArtworkFilter.isSocialGossipOrIdiomUrl(weiboUrl))
        XCTAssertTrue(BookCoverArtworkFilter.isSocialGossipOrIdiomUrl(xhsUrl))
        XCTAssertTrue(BookCoverArtworkFilter.isSocialGossipOrIdiomUrl(gossipQueryUrl))
        XCTAssertTrue(BookCoverArtworkFilter.isSocialGossipOrIdiomUrl(idiomUrl))
        XCTAssertFalse(BookCoverArtworkFilter.isSocialGossipOrIdiomUrl(cleanUrl))

        // Text marker verification
        XCTAssertTrue(BookCoverArtworkFilter.containsSocialGossipOrIdiomMarker(in: "微博追剧团 现场路透生图"))
        XCTAssertTrue(BookCoverArtworkFilter.containsSocialGossipOrIdiomMarker(in: "新剧发布会 红毯"))
        XCTAssertTrue(BookCoverArtworkFilter.containsSocialGossipOrIdiomMarker(in: "汉语成语 拼音 米字格"))
        XCTAssertTrue(BookCoverArtworkFilter.containsImpurePosterOcrMarker(in: "人民文学出版社 精装版"))
        XCTAssertFalse(BookCoverArtworkFilter.containsImpurePosterOcrMarker(in: "繁花 2023 王家卫作品"))

        XCTAssertTrue(BookCoverArtworkFilter.bingGossipAndIdiomNegativeQuerySuffix.contains("-微博"))
        XCTAssertTrue(BookCoverArtworkFilter.bingGossipAndIdiomNegativeQuerySuffix.contains("-小红书"))
        XCTAssertTrue(BookCoverArtworkFilter.bingGossipAndIdiomNegativeQuerySuffix.contains("-米字格"))

        // Live Vision OCR test on synthetic PNGs (macOS / iOS CoreGraphics + CoreText + Vision)
        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(Vision)
        let gossipPoster = try makeSyntheticPosterImage(lines: ["微博追剧团", "路透生图", "发布会"])
        XCTAssertTrue(
            BookCoverArtworkFilter.isImpurePosterByVisionOcr(cgImage: gossipPoster),
            "Vision OCR must reject Weibo fan-still / press-event gossip poster"
        )

        let idiomPoster = try makeSyntheticPosterImage(lines: ["汉语成语", "拼音释义", "米字格"])
        XCTAssertTrue(
            BookCoverArtworkFilter.isImpurePosterByVisionOcr(cgImage: idiomPoster),
            "Vision OCR must reject Chinese idiom / pinyin / writing-grid sheet"
        )

        let cleanFilmPoster = try makeSyntheticPosterImage(lines: ["繁花", "王家卫作品", "2023"])
        XCTAssertFalse(
            BookCoverArtworkFilter.isImpurePosterByVisionOcr(cgImage: cleanFilmPoster),
            "Vision OCR must NOT reject a clean official film/TV poster"
        )
        #endif
    }

    func testClearLogoShortTitleZeroUnknownIndustryWordAndCorporateAntiHijack() {
        // 1. Short <=2-word title: ZERO tolerance for unknown extra industry words ("FJORD MARITIME" for "Fjord")
        let fjordMaritime = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "FJORD MARITIME",
            targetTitle: "Fjord"
        )
        XCTAssertFalse(fjordMaritime.accepted, "'FJORD MARITIME' must be rejected for short title 'Fjord'")
        XCTAssertTrue(
            fjordMaritime.reason.contains("corporate_trademark_rejected")
                || fjordMaritime.reason.contains("short_title_unknown_extra_word"),
            "Unexpected rejection reason: \(fjordMaritime.reason)"
        )

        let fjordCustomWord = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "FJORD NORDICS",
            targetTitle: "Fjord"
        )
        XCTAssertFalse(fjordCustomWord.accepted, "Unknown extra word 'NORDICS' must be rejected for 1-word title 'Fjord'")
        XCTAssertTrue(fjordCustomWord.reason.contains("short_title_unknown_extra_word"))

        // Clean exact short title & genuine film/TV qualifier must pass
        let fjordExact = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "FJORD",
            targetTitle: "Fjord"
        )
        XCTAssertTrue(fjordExact.accepted)

        let fjordSeries = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "FJORD SERIES",
            targetTitle: "Fjord"
        )
        XCTAssertTrue(fjordSeries.accepted, "Whitelisted film/TV qualifier 'SERIES' should remain allowed")

        // 2. Corporate trademark blacklist (EN + ZH)
        let holdings = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "DARK HOLDINGS",
            targetTitle: "Dark"
        )
        XCTAssertFalse(holdings.accepted)

        let zhCorp = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "狂飙科技有限公司",
            targetTitle: "狂飙"
        )
        XCTAssertFalse(zhCorp.accepted, "Chinese corporate entity '有限公司' must be rejected")
        XCTAssertTrue(zhCorp.reason.contains("corporate_trademark_rejected"))

        let zhGroup = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "三体集团",
            targetTitle: "三体"
        )
        XCTAssertFalse(zhGroup.accepted, "Chinese corporate entity '集团' must be rejected")

        // 3. Word-boundary safety & target-title exception
        let inception = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "INCEPTION",
            targetTitle: "Inception"
        )
        XCTAssertTrue(inception.accepted, "'INCEPTION' must NOT be falsely flagged by corporate term 'inc'")

        let monstersInc = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "MONSTERS, INC.",
            targetTitle: "Monsters, Inc."
        )
        XCTAssertTrue(monstersInc.accepted, "'Monsters, Inc.' contains 'inc' in target title and must be allowed")

        // 4. Wikimedia film/TV disambiguated page titles & Commons search qualifiers
        let zhWikiCandidates = StylizedTitleLogoService.buildWikimediaWikipediaTitleCandidates(
            for: "狂飙",
            isChineseWiki: true,
            year: "2023"
        )
        XCTAssertTrue(zhWikiCandidates.contains("狂飙 (电视剧)"))
        XCTAssertTrue(zhWikiCandidates.contains("狂飙 (电影)"))
        XCTAssertTrue(zhWikiCandidates.contains("狂飙 (2023年电视剧)"))

        let enWikiCandidates = StylizedTitleLogoService.buildWikimediaWikipediaTitleCandidates(
            for: "Fjord",
            isChineseWiki: false,
            year: "2024"
        )
        XCTAssertTrue(enWikiCandidates.contains("Fjord (film)"))
        XCTAssertTrue(enWikiCandidates.contains("Fjord (TV series)"))

        let commonsQuery = StylizedTitleLogoService.buildWikimediaCommonsSearchQuery(
            for: "Fjord",
            wantMotionComic: false,
            englishOnlyQualifiers: true
        )
        XCTAssertTrue(commonsQuery.contains("film"))
        XCTAssertTrue(commonsQuery.contains("series"))
    }

    // MARK: - 5. Player Transparent ClearLogo Overlay Enums, Preferences & Collision Avoidance

    func testPlayerClearLogoEnumsPreferencesAndOverlayAvoidanceMath() throws {
        // Enum parsing & Chinese labels
        XCTAssertEqual(PlayerClearLogoPosition.allCases, [.topLeft, .bottomLeft, .bottomRight])
        XCTAssertEqual(PlayerClearLogoPosition.fromId("top_left"), .topLeft)
        XCTAssertEqual(PlayerClearLogoPosition.fromId("bottom_left"), .bottomLeft)
        XCTAssertEqual(PlayerClearLogoPosition.fromId("bottom_right"), .bottomRight)
        XCTAssertEqual(PlayerClearLogoPosition.fromId("unknown"), .topLeft)
        XCTAssertFalse(PlayerClearLogoPosition.topLeft.labelZh.isEmpty)
        XCTAssertFalse(PlayerClearLogoPosition.bottomLeft.labelZh.isEmpty)
        XCTAssertFalse(PlayerClearLogoPosition.bottomRight.labelZh.isEmpty)

        XCTAssertEqual(PlayerClearLogoVisibilityMode.allCases, [.alwaysVisible, .fadeWithHud, .hidden])
        XCTAssertEqual(PlayerClearLogoVisibilityMode.fromId("always"), .alwaysVisible)
        XCTAssertEqual(PlayerClearLogoVisibilityMode.fromId("fade_with_hud"), .fadeWithHud)
        XCTAssertEqual(PlayerClearLogoVisibilityMode.fromId("hidden"), .hidden)
        XCTAssertEqual(PlayerClearLogoVisibilityMode.fromId(nil), .fadeWithHud)
        XCTAssertFalse(PlayerClearLogoVisibilityMode.alwaysVisible.labelZh.isEmpty)
        XCTAssertFalse(PlayerClearLogoVisibilityMode.fadeWithHud.labelZh.isEmpty)
        XCTAssertFalse(PlayerClearLogoVisibilityMode.hidden.labelZh.isEmpty)

        // Legacy `{}` JSON decode must default safely to (.topLeft, .fadeWithHud, scale=1.0, offset=0/0)
        let legacyDecoded = try JSONDecoder().decode(PlaybackPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(legacyDecoded.playerClearLogoPosition, .topLeft)
        XCTAssertEqual(legacyDecoded.playerClearLogoVisibilityMode, .fadeWithHud)
        XCTAssertEqual(legacyDecoded.playerClearLogoScale, 1.0, accuracy: 1e-6)
        XCTAssertEqual(legacyDecoded.playerClearLogoOffsetX, 0.0, accuracy: 1e-6)
        XCTAssertEqual(legacyDecoded.playerClearLogoOffsetY, 0.0, accuracy: 1e-6)

        // Scale & offset clamping guards
        XCTAssertEqual(PlaybackPreferences.clampPlayerClearLogoScale(0.1), PlaybackPreferences.playerClearLogoMinScale, accuracy: 1e-6)
        XCTAssertEqual(PlaybackPreferences.clampPlayerClearLogoScale(4.0), PlaybackPreferences.playerClearLogoMaxScale, accuracy: 1e-6)
        XCTAssertEqual(PlaybackPreferences.clampPlayerClearLogoOffset(-500.0), -PlaybackPreferences.playerClearLogoMaxOffsetPt, accuracy: 1e-6)
        XCTAssertEqual(PlaybackPreferences.clampPlayerClearLogoOffset(500.0), PlaybackPreferences.playerClearLogoMaxOffsetPt, accuracy: 1e-6)

        // Full Codable round-trip including scale & manual offsets
        var prefs = PlaybackPreferences()
        prefs.playerClearLogoPosition = .bottomRight
        prefs.playerClearLogoVisibilityMode = .alwaysVisible
        prefs.playerClearLogoScale = 1.35
        prefs.playerClearLogoOffsetX = 24.0
        prefs.playerClearLogoOffsetY = -18.0
        let encoded = try JSONEncoder().encode(prefs)
        let roundTripped = try JSONDecoder().decode(PlaybackPreferences.self, from: encoded)
        XCTAssertEqual(roundTripped.playerClearLogoPosition, .bottomRight)
        XCTAssertEqual(roundTripped.playerClearLogoVisibilityMode, .alwaysVisible)
        XCTAssertEqual(roundTripped.playerClearLogoScale, 1.35, accuracy: 1e-6)
        XCTAssertEqual(roundTripped.playerClearLogoOffsetX, 24.0, accuracy: 1e-6)
        XCTAssertEqual(roundTripped.playerClearLogoOffsetY, -18.0, accuracy: 1e-6)

        // Req #2: ClearLogo MUST NOT jump/move when HUD toggles on/off, sits comfortably away from raw screen edge,
        // and responds cleanly to display size slider (`scale`) & manual X/Y offset fine-tuning!
        let stage = DuoLayoutRect(x: 0.0, y: 0.0, width: 852.0, height: 393.0)
        let topHudMaxY = 74.0
        let bottomHudMinY = 292.0
        let topLeftWithHud = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 21.0,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            isHudVisible: true,
            topHudMaxY: topHudMaxY,
            bottomHudMinY: bottomHudMinY
        )
        let topLeftWithoutHud = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 21.0,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            isHudVisible: false,
            topHudMaxY: 0.0,
            bottomHudMinY: stage.height
        )
        XCTAssertEqual(topLeftWithHud, topLeftWithoutHud, "ClearLogo position MUST remain 100% motionless when HUD shows/hides")
        XCTAssertGreaterThanOrEqual(topLeftWithHud.minY, 32.0, "Top-left ClearLogo must sit comfortably inside the frame, never stuck on top bezel")
        XCTAssertGreaterThanOrEqual(topLeftWithHud.minX, 59.0 + 22.0 - 0.01, "Top-left ClearLogo must clear safeAreaLeft with comfortable inward breathing")

        // Scale slider resizing (`0.6x` smaller, `1.5x` larger) & manual X/Y fine-tuning offset
        let topLeftSmall = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            scale: 0.6
        )
        let topLeftLarge = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            scale: 1.5
        )
        XCTAssertLessThan(topLeftSmall.width, topLeftWithHud.width)
        XCTAssertGreaterThan(topLeftLarge.width, topLeftWithHud.width)

        let topLeftShifted = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            manualOffsetX: 40.0,
            manualOffsetY: 25.0
        )
        XCTAssertEqual(topLeftShifted.minX, topLeftWithHud.minX + 40.0, accuracy: 0.5)
        XCTAssertEqual(topLeftShifted.minY, topLeftWithHud.minY + 25.0, accuracy: 0.5)

        // Top-left Duo camera occlusion avoidance
        let topCameraOcc = DuoLayoutRect(x: 12.0, y: 12.0, width: 92.0, height: 54.0)
        let topLeftAvoidCam = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .topLeft,
            stageRect: stage,
            logoAspectRatio: 3.0,
            isPad: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 0.0,
            isHudVisible: false,
            topHudMaxY: 0.0,
            bottomHudMinY: stage.height,
            topOcclusionRect: topCameraOcc
        )
        XCTAssertFalse(topLeftAvoidCam.intersects(topCameraOcc), "Top-left ClearLogo must clear top camera occlusion")

        // Bottom-left avoids active subtitle box (lifts cleanly above subtitleRect)
        let subtitleBox = DuoLayoutRect(x: 40.0, y: 318.0, width: 772.0, height: 48.0)
        let bottomLeftAvoidSub = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .bottomLeft,
            stageRect: stage,
            logoAspectRatio: 3.2,
            isPad: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 21.0,
            safeAreaLeft: 59.0,
            safeAreaRight: 59.0,
            isHudVisible: false,
            topHudMaxY: 0.0,
            bottomHudMinY: stage.height,
            subtitleRect: subtitleBox
        )
        XCTAssertFalse(bottomLeftAvoidSub.intersects(subtitleBox), "Bottom-left ClearLogo must avoid subtitle rect")
        XCTAssertLessThanOrEqual(bottomLeftAvoidSub.maxY, subtitleBox.minY - 10.0 + 0.01)

        // Bottom-right avoids Duo bottom-right camera occlusion & vertical Book hinge
        let bookStage = DuoLayoutRect(x: 0.0, y: 0.0, width: 950.0, height: 678.0)
        let bottomCamOcc = DuoLayoutRect(x: 848.0, y: 580.0, width: 92.0, height: 84.0)
        let verticalHinge = DuoLayoutRect(x: 455.0, y: 0.0, width: 40.0, height: 678.0)
        let bottomRightAvoidCam = DuoPostureLayoutMath.playerClearLogoOverlayRect(
            position: .bottomRight,
            stageRect: bookStage,
            logoAspectRatio: 3.0,
            isPad: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 0.0,
            isHudVisible: false,
            topHudMaxY: 0.0,
            bottomHudMinY: bookStage.height,
            bottomOcclusionRect: bottomCamOcc,
            hingeOcclusionRect: verticalHinge
        )
        XCTAssertFalse(bottomRightAvoidCam.intersects(bottomCamOcc), "Bottom-right ClearLogo must avoid bottom camera occlusion")
        XCTAssertFalse(bottomRightAvoidCam.intersects(verticalHinge), "Bottom-right ClearLogo must stay clear of Book vertical hinge")
        XCTAssertGreaterThanOrEqual(bottomRightAvoidCam.minX, verticalHinge.maxX)
    }

    // MARK: - 5B. V26.1 Duo Fullscreen Player HUD, Detail Left-Rail & Outer Landscape Split Mini-Player Math (Req #3–#7)

    func testDuoPlayerHudDetailLeftRailAndOuterLandscapeMiniPlayerSplitMath() {
        // 1. Req #3: Unfolded Inner Landscape (950x678) -> right-edge vertical 3-button capsule + AI on 48pt axis,
        //    top-left Back+Title aligned to 48pt system time, elongated bottom bar with equal left/right margins (20/20).
        let innerMetrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            simulatedOverride: .duoInnerLandscape
        )
        let innerHud = DuoPostureLayoutMath.duoPlayerHudLayout(
            for: innerMetrics,
            boundsWidth: 950.0,
            boundsHeight: 678.0
        )
        XCTAssertEqual(innerHud.mode, .duoRightVerticalAxis)
        XCTAssertTrue(innerHud.usesRightVerticalCapsuleAndAi)
        XCTAssertFalse(innerHud.usesMergedTopRightMoreButton)
        XCTAssertEqual(innerHud.rightVerticalAxisFromTrailing, 48.0, accuracy: 1e-6)
        XCTAssertEqual(innerHud.topPrimaryRowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(innerHud.bottomBarLeading, innerHud.bottomBarTrailing, accuracy: 1e-6)
        XCTAssertEqual(innerHud.bottomBarLeading, 20.0, accuracy: 1e-6)

        // 2. Req #4a: Folded Outer Portrait (482x720) -> identical vertical right-axis HUD design to Unfolded Inner Landscape
        let outerPortraitMetrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 720.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            simulatedOverride: .duoOuter
        )
        let outerPortraitHud = DuoPostureLayoutMath.duoPlayerHudLayout(
            for: outerPortraitMetrics,
            boundsWidth: 482.0,
            boundsHeight: 720.0
        )
        XCTAssertEqual(outerPortraitHud.mode, .duoRightVerticalAxis)
        XCTAssertTrue(outerPortraitHud.usesRightVerticalCapsuleAndAi)
        XCTAssertEqual(outerPortraitHud.rightVerticalAxisFromTrailing, 48.0, accuracy: 1e-6)
        XCTAssertEqual(outerPortraitHud.topPrimaryRowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(outerPortraitHud.bottomBarLeading, outerPortraitHud.bottomBarTrailing, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(outerPortraitHud.rightVerticalTopClearance, 182.0)

        // 3. Req #4b: Folded Outer Landscape (720x482) with camera at bottom-right -> shorter symmetric bottom bar
        //    clearing bottom-right camera; top-right & AI shifted right (20pt) flush & symmetric with left Back & Lock (20pt).
        let bottomRightCamOcc = DuoLayoutRect(x: 642.0, y: 398.0, width: 64.0, height: 64.0)
        let outerLandBottomRight = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 720.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: bottomRightCamOcc)],
            simulatedOverride: .duoOuterLandscape,
            interfaceOrientation: .landscapeLeft
        )
        XCTAssertEqual(DuoPostureLayoutMath.outerLandscapeCameraCorner(for: outerLandBottomRight), .bottomRight)
        let outerBRHud = DuoPostureLayoutMath.duoPlayerHudLayout(
            for: outerLandBottomRight,
            boundsWidth: 720.0,
            boundsHeight: 482.0
        )
        XCTAssertEqual(outerBRHud.mode, .duoOuterLandscapeBottomRightCamera)
        XCTAssertEqual(outerBRHud.bottomBarLeading, outerBRHud.bottomBarTrailing, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(outerBRHud.bottomBarLeading, 88.0, "Bottom bar must shorten symmetrically to clear bottom-right camera")
        XCTAssertEqual(outerBRHud.topHudLeading, outerBRHud.topHudTrailing, accuracy: 1e-6)
        XCTAssertEqual(outerBRHud.leftEdgeButtonLeading, outerBRHud.rightEdgeButtonTrailing, accuracy: 1e-6)
        XCTAssertEqual(outerBRHud.rightEdgeButtonTrailing, 20.0, accuracy: 1e-6)

        // 4. Req #5: Folded Outer Landscape (720x482) with camera at top-left -> Back + Lock stacked vertically on left (16pt),
        //    merged More + AI stacked vertically on right (16pt) at identical Y coordinates, elongated symmetric bottom bar (20/20).
        let topLeftCamOcc = DuoLayoutRect(x: 16.0, y: 14.0, width: 60.0, height: 46.0)
        let outerLandTopLeft = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 720.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 0.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0,
            detectedReservedRegions: [DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: topLeftCamOcc)],
            simulatedOverride: .duoOuterLandscape,
            interfaceOrientation: .landscapeRight
        )
        XCTAssertEqual(DuoPostureLayoutMath.outerLandscapeCameraCorner(for: outerLandTopLeft), .topLeft)
        let outerTLHud = DuoPostureLayoutMath.duoPlayerHudLayout(
            for: outerLandTopLeft,
            boundsWidth: 720.0,
            boundsHeight: 482.0
        )
        XCTAssertEqual(outerTLHud.mode, .duoOuterLandscapeTopLeftCamera)
        XCTAssertTrue(outerTLHud.backButtonDockedVerticallyWithLock)
        XCTAssertTrue(outerTLHud.usesMergedTopRightMoreButton)
        XCTAssertEqual(outerTLHud.leftEdgeButtonLeading, outerTLHud.rightEdgeButtonTrailing, accuracy: 1e-6)
        XCTAssertEqual(outerTLHud.leftEdgeButtonLeading, 16.0, accuracy: 1e-6)
        XCTAssertGreaterThan(outerTLHud.symmetricSidePairTopCenterY, topLeftCamOcc.maxY)
        XCTAssertEqual(outerTLHud.symmetricSidePairBottomCenterY - outerTLHud.symmetricSidePairTopCenterY, 58.0, accuracy: 1e-6)
        XCTAssertEqual(outerTLHud.bottomBarLeading, outerTLHud.bottomBarTrailing, accuracy: 1e-6)
        XCTAssertEqual(outerTLHud.bottomBarLeading, 20.0, accuracy: 1e-6)

        // 5. Req #6: Detail page in Folded Outer Landscape with left vertical rail -> Back button coaxial on left 48pt axis
        //    directly beneath top-left camera & above 3-button rail; lower content shifted right (`>= 88pt`).
        let detailSpec = DuoPostureLayoutMath.duoDetailOuterLandscapeLayout(for: outerLandTopLeft, baseMargin: 16.0)
        XCTAssertTrue(detailSpec.alignsBackButtonWithLeftRail)
        XCTAssertEqual(detailSpec.backButtonLeading + detailSpec.backButtonSize * 0.5, 48.0, accuracy: 1e-6)
        XCTAssertGreaterThan(detailSpec.backButtonCenterY - detailSpec.backButtonSize * 0.5, topLeftCamOcc.maxY)
        XCTAssertGreaterThan(detailSpec.verticalRailTopY, detailSpec.backButtonCenterY + detailSpec.backButtonSize * 0.5)
        XCTAssertGreaterThanOrEqual(detailSpec.lowerContentLeadingMargin, 88.0)

        // 6. Req #7: SplitMiniPlayer in Folded Outer Landscape -> 52/48 dual-column split; zero top-left camera avoidance
        //    for mini-player window; back button moves below top-left camera on left edge.
        let miniTL = DuoPostureLayoutMath.duoMiniPlayerOuterLandscapeLayout(
            for: outerLandTopLeft,
            boundsWidth: 720.0,
            boundsHeight: 482.0
        )
        XCTAssertTrue(miniTL.usesDualColumnSplit)
        XCTAssertEqual(miniTL.cameraCorner, .topLeft)
        XCTAssertFalse(miniTL.miniStageAvoidsTopLeftCamera)
        XCTAssertEqual(miniTL.leftColumnWidth + miniTL.rightColumnWidth, 720.0, accuracy: 1e-6)
        XCTAssertEqual(miniTL.leftColumnWidth, floor(720.0 * 0.52), accuracy: 1e-6)
        XCTAssertGreaterThan(miniTL.backButtonCenterY - miniTL.backButtonSize * 0.5, topLeftCamOcc.maxY)

        let miniBR = DuoPostureLayoutMath.duoMiniPlayerOuterLandscapeLayout(
            for: outerLandBottomRight,
            boundsWidth: 720.0,
            boundsHeight: 482.0
        )
        XCTAssertTrue(miniBR.usesDualColumnSplit)
        XCTAssertEqual(miniBR.cameraCorner, .bottomRight)
        XCTAssertGreaterThanOrEqual(miniBR.rightDrawerBottomExtraInset, 88.0)
    }

    // MARK: - 6. AI Lab Gates + Smart Danmu Hunter + Smart Subtitle Hunter + Multi-Format Source Workshop

    func testAllThreeAiServicesEnforceEd25519PasscodeAndPrivacySpaceMeltdown() async throws {
        let tempDir = try makeTempDirectory(prefix: "marco_v26_gates")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Locked (no Ed25519 passcode) -> all 3 services must throw immediately
        let lockedStorage = IOSStorageManager(storageDirectory: tempDir, keychain: InMemoryKeychainStore())
        let lockedAi = AiService(storage: lockedStorage)
        let lockedDanmu = AiSmartDanmuHunterService(aiService: lockedAi)
        let lockedSub = AiSmartSubtitleHunterService(aiService: lockedAi, outputDirectory: tempDir)
        let lockedWorkshop = AiMultiFormatSourceBuilderService(
            aiService: lockedAi,
            storage: lockedStorage,
            sandboxBaseDirectory: tempDir
        )

        do {
            _ = try await lockedDanmu.normalizeQuery(rawTitle: "三体", episodeIndex: 1)
            XCTFail("Locked AiSmartDanmuHunterService must reject calls without valid Ed25519 passcode")
        } catch {}

        do {
            _ = try await lockedSub.buildQuery(rawTitle: "Dune", year: "2024")
            XCTFail("Locked AiSmartSubtitleHunterService must reject calls without valid Ed25519 passcode")
        } catch {}

        do {
            _ = try await lockedWorkshop.ingestAndMaterialize(files: [], pastedText: "https://sub.marco.test/api.json")
            XCTFail("Locked AiMultiFormatSourceBuilderService must reject calls without valid Ed25519 passcode")
        } catch {}

        // 2. Unlocked Ed25519, but Privacy Space meltdown active -> all 3 services MUST still reject!
        let (unlockedStorage, unlockedAi) = try makeUnlockedAiEnvironment(tempDir: tempDir)
        let unlockedDanmu = AiSmartDanmuHunterService(aiService: unlockedAi)
        let unlockedSub = AiSmartSubtitleHunterService(aiService: unlockedAi, outputDirectory: tempDir)
        let unlockedWorkshop = AiMultiFormatSourceBuilderService(
            aiService: unlockedAi,
            storage: unlockedStorage,
            sandboxBaseDirectory: tempDir
        )

        do {
            _ = try await unlockedDanmu.normalizeQuery(rawTitle: "三体", episodeIndex: 1, isPrivateSpace: true)
            XCTFail("Privacy Space meltdown must block AiSmartDanmuHunterService")
        } catch {}

        do {
            _ = try await unlockedSub.buildQuery(rawTitle: "Dune", year: "2024", isPrivateSpace: true)
            XCTFail("Privacy Space meltdown must block AiSmartSubtitleHunterService")
        } catch {}

        do {
            _ = try await unlockedWorkshop.ingestAndMaterialize(
                files: [],
                pastedText: "https://sub.marco.test/api.json",
                isPrivateSpace: true
            )
            XCTFail("Privacy Space meltdown must block AiMultiFormatSourceBuilderService")
        } catch {}
    }

    func testAiSmartDanmuHunterMultiSourceHuntAndCommentMounting() async throws {
        let tempDir = try makeTempDirectory(prefix: "marco_v26_danmu")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (_, aiService) = try makeUnlockedAiEnvironment(tempDir: tempDir)
        let publicDandanHadAuthHeader = V26LockedBox(false)

        let hunter = AiSmartDanmuHunterService(
            aiService: aiService,
            httpFetcher: { [self] req in
                let url = req.url ?? URL(string: "https://api.dandanplay.net/")!
                let urlStr = url.absoluteString
                if urlStr.contains("api.dandanplay.net") {
                    if req.value(forHTTPHeaderField: "X-AppId") != nil
                        || req.value(forHTTPHeaderField: "X-Signature") != nil
                    {
                        publicDandanHadAuthHeader.value = true
                    }
                    if urlStr.contains("/api/v2/search/episodes") {
                        let payload: [String: Any] = [
                            "animes": [[
                                "animeTitle": "凡人修仙传",
                                "episodes": [
                                    ["episodeId": "10001", "episodeTitle": "第1集 七玄门", "commentCount": 820],
                                    ["episodeId": "10002", "episodeTitle": "第2集 墨大夫", "commentCount": 1450],
                                ],
                            ]]
                        ]
                        let data = try JSONSerialization.data(withJSONObject: payload)
                        return (data, makeHttpResponse(url: url))
                    }
                    if urlStr.contains("/api/v2/comment/10002") {
                        let payload: [String: Any] = [
                            "comments": [
                                ["p": "12.5,1,16777215,u1", "m": "韩老魔上线了"],
                                ["p": "28.0,5,16711680,u2", "m": "高能预警"],
                                ["p": "35.0,1,16777215,u3", "m": "剧透屏蔽词测试"],
                            ]
                        ]
                        let data = try JSONSerialization.data(withJSONObject: payload)
                        return (data, makeHttpResponse(url: url))
                    }
                }
                if urlStr.contains("api.bilibili.com") {
                    if urlStr.contains("/x/web-interface/search/type") {
                        let payload: [String: Any] = [
                            "data": [
                                "result": [[
                                    "title": "<em class=\"keyword\">凡人修仙传</em>",
                                    "season_id": "28747",
                                    "eps": [
                                        ["id": "501", "cid": "90001", "title": "1", "long_title": "第1集 七玄门", "dm": 500],
                                        ["id": "502", "cid": "90002", "title": "2", "long_title": "第2集 墨大夫", "dm": 900],
                                    ],
                                ]]
                            ]
                        ]
                        let data = try JSONSerialization.data(withJSONObject: payload)
                        return (data, makeHttpResponse(url: url))
                    }
                    if urlStr.contains("/x/v1/dm/list.so?oid=90002") {
                        let xml = """
                        <?xml version="1.0" encoding="UTF-8"?><i>
                        <d p="15.0,1,25,16777215,1700000000,0,abc,1">B站番剧弹幕来打卡</d>
                        <d p="42.5,4,25,65280,1700000001,0,def,2">名场面</d>
                        </i>
                        """
                        return (Data(xml.utf8), makeHttpResponse(url: url))
                    }
                }
                return (Data("{}".utf8), makeHttpResponse(url: url, statusCode: 404))
            }
        )

        var danmuSettings = DanmuSettings()
        danmuSettings.blockRules = ["剧透屏蔽词"]

        let result = try await hunter.huntAndMountComments(
            rawTitle: "凡人修仙传.S01E02.4K.HDR.2024",
            episodeIndex: 2,
            episodeName: "第2集 墨大夫",
            year: "2024",
            settings: danmuSettings,
            includePublicFallback: true
        )

        XCTAssertEqual(result.plan.canonicalTitle, "凡人修仙传")
        XCTAssertEqual(result.plan.episodeIndex, 2)
        XCTAssertFalse(result.candidates.isEmpty)
        XCTAssertTrue(
            result.candidates.contains(where: { $0.sourceKind == .publicDandan })
                && result.candidates.contains(where: { $0.sourceKind == .bilibiliPgc }),
            "Multi-source hunt should collect candidates from both public DandanPlay and Bilibili PGC"
        )
        XCTAssertFalse(publicDandanHadAuthHeader.value, "Public DandanPlay fallback must stay strictly credential-free")
        XCTAssertFalse(result.comments.isEmpty)
        XCTAssertFalse(
            result.comments.contains(where: { $0.text.contains("剧透屏蔽词") }),
            "Block keyword filter must be applied to mounted comments"
        )

        // Verify explicit Bilibili XML fetch path too
        let biliEp2 = try XCTUnwrap(result.candidates.first(where: { $0.sourceKind == .bilibiliPgc && $0.cid == "90002" }))
        let biliComments = try await hunter.fetchComments(for: biliEp2, settings: danmuSettings)
        XCTAssertEqual(biliComments.count, 2)
        XCTAssertEqual(biliComments.first?.text, "B站番剧弹幕来打卡")
    }

    func testMarcoZipArchiveReaderAndAiSmartSubtitleHunterUnpackTranscodeAndRefine() async throws {
        let tempDir = try makeTempDirectory(prefix: "marco_v26_sub")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. MarcoZipArchiveReader Stored + Deflate round-trip and path-traversal rejection
        let samplePayload = Data("1\n00:00:01,000 --> 00:00:03,000\nHello Marco Movie\n".utf8)
        let deflatedZip = MarcoZipArchiveReader.makeDeflatedZip(entries: [
            "subs/ep02.srt": samplePayload,
            "__MACOSX/._ep02.srt": Data([0x00, 0x01, 0x02]),
        ])
        XCTAssertTrue(MarcoZipArchiveReader.isZipData(deflatedZip))
        let extracted = try MarcoZipArchiveReader.extractAll(from: deflatedZip)
        XCTAssertEqual(extracted.count, 1, "__MACOSX metadata entries must be skipped")
        XCTAssertEqual(extracted.first?.name, "subs/ep02.srt")
        XCTAssertEqual(extracted.first?.data, samplePayload)

        let traversalZip = MarcoZipArchiveReader.makeStoredZip(entries: [
            "../../etc/evil.srt": samplePayload
        ])
        XCTAssertThrowsError(try MarcoZipArchiveReader.extractAll(from: traversalZip))

        // 2. Non-UTF-8 GB18030 Chinese SRT + English SRT inside Deflated ZIP + standalone GZIP subtitle decoding
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let gbChineseSrt = """
        1
        00:00:01,000 --> 00:00:03,000
        沙丘第二部 中文字幕测试

        2
        00:00:04,000 --> 00:00:06,500
        欢迎来到马可影院
        """
        let gbChineseBytes = try XCTUnwrap(gbChineseSrt.data(using: gbEncoding))
        XCTAssertNil(String(data: gbChineseBytes, encoding: .utf8), "GB18030 bytes must be genuine non-UTF-8")

        let enSrtText = """
        1
        00:00:01,000 --> 00:00:03,000
        Hello world from episode two

        2
        00:00:04,000 --> 00:00:06,500
        Welcome back to Marco Cinema
        """
        let gbZipBytes = MarcoZipArchiveReader.makeDeflatedZip(entries: [
            "Dune.S01E01.srt": Data("1\n00:00:01,000 --> 00:00:02,000\nEpisode one\n".utf8),
            "Dune.S01E02.EN.srt": Data(enSrtText.utf8),
        ])

        // Configure mock OpenAI-compatible bilingual refinement response
        V26MockURLProtocol.setHandler { [self] req in
            let bodyData = extractRequestBody(req)
            var userContent = String(decoding: bodyData, as: UTF8.self)
            if let reqObj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
               let messages = reqObj["messages"] as? [[String: Any]],
               let lastMsg = messages.last?["content"] as? String
            {
                userContent = lastMsg
            }
            var items: [[String: Any]] = []
            if let startBracket = userContent.firstIndex(of: "["),
               let endBracket = userContent.lastIndex(of: "]"),
               startBracket <= endBracket
            {
                let jsonSlice = String(userContent[startBracket...endBracket])
                if let parsed = (try? JSONSerialization.jsonObject(with: Data(jsonSlice.utf8))) as? [[String: Any]] {
                    for entry in parsed {
                        if let idxVal = (entry["i"] as? NSNumber)?.intValue {
                            items.append(["i": idxVal, "t": "AI精译双语第\(idxVal + 1)句"])
                        }
                    }
                }
            }
            let contentJson = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data("{\"items\":[]}".utf8)
            return .json([
                "choices": [["message": ["content": String(decoding: contentJson, as: UTF8.self)]]],
                "usage": ["prompt_tokens": 30, "completion_tokens": 25],
            ])
        }

        let (_, aiService) = try makeUnlockedAiEnvironment(
            tempDir: tempDir,
            session: makeMockSession(),
            configureModel: true
        )

        let subtitleHunter = AiSmartSubtitleHunterService(
            aiService: aiService,
            httpFetcher: { [self] req in
                let url = req.url ?? URL(string: "https://sub.marco.test/ep02.zip")!
                return (gbZipBytes, makeHttpResponse(url: url))
            },
            customSearchProvider: { _ in
                [
                    AiSubtitleRemoteCandidate(
                        id: "sub-zip-ep2",
                        provider: "ASSRT",
                        title: "Dune.Part.Two.S01E02.zip",
                        language: "zh-en",
                        format: "zip",
                        downloadUrl: "https://sub.marco.test/ep02.zip",
                        score: 0.95
                    )
                ]
            },
            outputDirectory: tempDir
        )

        // Verify genuine GB18030 ZIP transcode to UTF-8
        let gbOnlyZip = MarcoZipArchiveReader.makeDeflatedZip(entries: [
            "Dune.GB18030.srt": gbChineseBytes
        ])
        let gbUnpacked = try subtitleHunter.unpackAndDecodeSubtitlePayload(
            data: gbOnlyZip,
            fileNameHint: "dune_gb.zip"
        )
        XCTAssertTrue(gbUnpacked.wasArchiveUnpacked)
        XCTAssertTrue(
            gbUnpacked.detectedEncoding.uppercased().contains("GB"),
            "Expected GB18030/GBK encoding label, got \(gbUnpacked.detectedEncoding)"
        )
        XCTAssertEqual(gbUnpacked.cues.count, 2)
        XCTAssertTrue(gbUnpacked.rawText.contains("沙丘第二部"))

        // Verify standalone .gz subtitle unpack path
        let gzPayload = makeStoredGzipPayload(for: Data(enSrtText.utf8))
        let gzUnpacked = try subtitleHunter.unpackAndDecodeSubtitlePayload(
            data: gzPayload,
            fileNameHint: "dune.srt.gz"
        )
        XCTAssertTrue(gzUnpacked.wasArchiveUnpacked)
        XCTAssertEqual(gzUnpacked.cues.count, 2)
        XCTAssertEqual(gzUnpacked.format, "srt")

        // End-to-end hunt -> ZIP unpack (picking S01E02!) -> AI bilingual refine -> local UTF-8 file
        let huntResult = try await subtitleHunter.huntAndRefineSubtitle(
            rawTitle: "Dune Part Two",
            year: "2024",
            seasonNumber: 1,
            episodeIndex: 2,
            episodeName: "S01E02",
            videoDurationMs: 120_000,
            enableBilingualRefinement: true,
            displayStyle: .bilingualZhTop,
            refinementMode: .alwaysRefine
        )

        XCTAssertTrue(huntResult.wasArchiveUnpacked)
        XCTAssertTrue(huntResult.wasAiRefined)
        XCTAssertEqual(huntResult.cues.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: huntResult.localUtf8FileUrl.path))
        let persistedText = try String(contentsOf: huntResult.localUtf8FileUrl, encoding: .utf8)
        XCTAssertTrue(persistedText.contains("AI精译双语第1句"))
        XCTAssertTrue(persistedText.contains("Hello world from episode two"))
        XCTAssertEqual(huntResult.track.url, huntResult.localUtf8FileUrl.absoluteString)
    }

    func testAiMultiFormatSourceWorkshopIngestConcurrency6ProbeAndImport() async throws {
        let tempDir = try makeTempDirectory(prefix: "marco_v26_workshop")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (storage, aiService) = try makeUnlockedAiEnvironment(tempDir: tempDir)

        // Prepare multi-format bundle: .zip (with .py + .js), .json, .m3u, .md, .txt
        let pyScript = Data("class Spider:\n    def getName(self): return 'DemoPySpider'\n".utf8)
        let jsScript = Data("export default { init() {}, home() { return { class: [] }; } };\n".utf8)
        let bundleZip = MarcoZipArchiveReader.makeDeflatedZip(entries: [
            "spiders/demo_spider.py": pyScript,
            "js/demo_rule.js": jsScript,
        ])

        let jsonConfig = Data("""
        {
          "sites": [
            {"key":"vod_fast_1","name":"极速一号线","type":1,"api":"https://vod1.marco.test/api.php/provide/vod/"},
            {"key":"vod_fast_2","name":"极速二号线","type":1,"api":"https://vod2.marco.test/api.php/provide/vod/"},
            {"key":"vod_fast_3","name":"极速三号线","type":1,"api":"https://vod3.marco.test/api.php/provide/vod/"},
            {"key":"vod_fast_4","name":"极速四号线","type":1,"api":"https://vod4.marco.test/api.php/provide/vod/"},
            {"key":"vod_fast_5","name":"极速五号线","type":1,"api":"https://vod5.marco.test/api.php/provide/vod/"},
            {"key":"vod_fast_6","name":"极速六号线","type":1,"api":"https://vod6.marco.test/api.php/provide/vod/"},
            {"key":"vod_slow_7","name":"慢速七号线","type":1,"api":"https://vod7.marco.test/api.php/provide/vod/"},
            {"key":"vod_dead_8","name":"失效八号线","type":1,"api":"https://vod8.marco.test/api.php/provide/vod/"}
          ]
        }
        """.utf8)

        let m3uPlaylist = Data("""
        #EXTM3U
        #EXTINF:-1 group-title="央视",CCTV-1 综合
        https://live.marco.test/cctv1.m3u8
        #EXTINF:-1 group-title="卫视",湖南卫视
        https://live.marco.test/hunan.m3u8
        """.utf8)

        let mdNotes = Data("""
        # 观影源笔记
        - 备用源接口：https://note-vod.marco.test/api.php/provide/vod/
        """.utf8)

        let txtNotes = Data("直播备用,https://live.marco.test/extra.m3u8\n".utf8)

        // Track peak active concurrency across 12+ candidates to prove strict <= 6 sliding window
        let activeCount = V26LockedBox(0)
        let peakConcurrency = V26LockedBox(0)

        let builder = AiMultiFormatSourceBuilderService(
            aiService: aiService,
            storage: storage,
            probeHandler: { candidate in
                activeCount.withLock { current in
                    current += 1
                    peakConcurrency.withLock { peak in
                        if current > peak { peak = current }
                    }
                }
                defer {
                    activeCount.withLock { $0 -= 1 }
                }
                try? await Task.sleep(nanoseconds: 25_000_000)

                if candidate.key == "vod_dead_8" {
                    return AiWorkshopProbeOutcome(
                        candidateId: candidate.id,
                        reachable: false,
                        latencyMs: 3200,
                        itemCount: 0,
                        statusLabel: "不可达",
                        errorDetail: "HTTP 502"
                    )
                }
                let latency: Int
                if candidate.key == "vod_fast_2" {
                    latency = 38
                } else if candidate.key == "vod_slow_7" {
                    latency = 680
                } else {
                    latency = 120
                }
                return AiWorkshopProbeOutcome(
                    candidateId: candidate.id,
                    reachable: true,
                    latencyMs: latency,
                    itemCount: 18,
                    statusLabel: "可用 (\(latency)ms)"
                )
            },
            sandboxBaseDirectory: tempDir
        )

        let ingest = try await builder.ingestAndMaterialize(
            files: [
                AiSourceWorkshopInputFile(fileName: "pack.zip", data: bundleZip),
                AiSourceWorkshopInputFile(fileName: "sites.json", data: jsonConfig),
                AiSourceWorkshopInputFile(fileName: "tv.m3u", data: m3uPlaylist),
                AiSourceWorkshopInputFile(fileName: "notes.md", data: mdNotes),
                AiSourceWorkshopInputFile(fileName: "backup.txt", data: txtNotes),
            ],
            enableAiSemanticExtraction: false
        )

        XCTAssertGreaterThanOrEqual(ingest.materializedScriptPaths.count, 2, "Both .py and .js scripts must materialize to sandbox disk")
        for scriptPath in ingest.materializedScriptPaths {
            XCTAssertTrue(FileManager.default.fileExists(atPath: scriptPath), "Materialized sandbox script missing: \(scriptPath)")
        }
        XCTAssertGreaterThanOrEqual(ingest.candidates.count, 10)
        XCTAssertTrue(ingest.candidates.contains(where: { $0.kind == .pythonScript }))
        XCTAssertTrue(ingest.candidates.contains(where: { $0.kind == .jsScript || $0.kind == .drpyRule }))
        XCTAssertTrue(ingest.candidates.contains(where: { $0.kind == .livePlaylist }))

        // Probe with maxConcurrency requested as 12 -> service MUST cap strictly at 6!
        let probed = try await builder.probeCandidatesConcurrently(
            ingest.candidates,
            maxConcurrency: 12,
            perCandidateTimeoutSeconds: 3.0
        )

        XCTAssertEqual(probed.count, ingest.candidates.count)
        XCTAssertGreaterThanOrEqual(peakConcurrency.value, 2, "Probe must run concurrently")
        XCTAssertLessThanOrEqual(
            peakConcurrency.value,
            AiMultiFormatSourceBuilderService.maxProbeConcurrency,
            "Concurrent probe peak must NEVER exceed 6"
        )
        // Fastest reachable candidate (vod_fast_2, 38ms) must rank first, dead candidate must rank last & auto-deselect
        XCTAssertEqual(probed.first?.candidate.key, "vod_fast_2")
        let deadItem = try XCTUnwrap(probed.first(where: { $0.candidate.key == "vod_dead_8" }))
        XCTAssertFalse(deadItem.outcome.reachable)
        XCTAssertFalse(deadItem.candidate.selected, "Unreachable candidates should be auto-deselected")

        // Synthesize MarcoMovie JSON & import into IOSStorageManager
        let synthesis = try builder.synthesizeAndImport(
            probedCandidates: probed,
            subscriptionName: "V26 工坊自有源",
            sandboxDirectory: ingest.sandboxDirectory
        )
        storage.flushPendingDiskWrites()

        XCTAssertGreaterThanOrEqual(synthesis.siteCount, 8)
        XCTAssertGreaterThanOrEqual(synthesis.liveCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: synthesis.outputFileUrl.path))
        XCTAssertTrue(synthesis.configJson.contains("vod_fast_2"))
        XCTAssertFalse(synthesis.configJson.contains("vod_dead_8"))

        let merged = storage.mergedConfig()
        XCTAssertTrue(merged.sites.contains(where: { $0.rawKey == "vod_fast_2" || $0.key == "vod_fast_2" }))
        XCTAssertTrue(merged.sites.contains(where: { $0.api.hasSuffix("demo_spider.py") || $0.ext.contains("demo_spider.py") || $0.name.contains("demo_spider") }))
        XCTAssertFalse(merged.lives.isEmpty, "Imported M3U live channels must be present in mergedConfig().lives")
    }

    // MARK: - 7. Version Propagation 0.8.12 (119)

    func testVersion087PropagationInClientUserAgentsAndCopilotHeaders() {
        let bundled = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expectedClientVersion = bundled.isEmpty ? "0.8.12" : bundled
        XCTAssertEqual(ExternalMediaLibraryDispatcher.clientAppVersion, expectedClientVersion)
        let copilot = AiOAuthCoordinator.copilotHeaders()
        XCTAssertEqual(copilot["Editor-Version"], "MarcoMovie/0.8.12")
        XCTAssertEqual(copilot["Editor-Plugin-Version"], "MarcoMovie/0.8.12")
    }

    // MARK: - 8. V26.2 Real-Device Idiom/Pinyin ClearLogo Rejection, Schema v5 Migration & Targeted Cache Invalidation

    func testV26_2IdiomPinyinClearLogoRejectionSchemaV5AndRefreshInvalidation() throws {
        // 8A. Schema bumped to v5 so upgraded devices (e.g. iPhone 17 Pro Max) automatically purge pre-V26 polluted ClearLogos
        XCTAssertEqual(StylizedTitleLogoService.currentCacheSchemaVersion, 5)

        // 8B. Tone-marked Mandarin pinyin diacritics (`jí fēng jìn cǎo 疾风劲草`) & idiom dictionary cues MUST be rejected
        XCTAssertTrue(LogoTitleContentVerifier.containsChinesePinyinDiacritic("jí fēng jìn cǎo 疾风劲草"))
        XCTAssertFalse(LogoTitleContentVerifier.containsChinesePinyinDiacritic("疾风劲草"))

        let pinyinCardOutcome = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "jí fēng jìn cǎo 疾风劲草",
            targetTitle: "疾风劲草"
        )
        XCTAssertFalse(pinyinCardOutcome.accepted, "Idiom card with tone-marked pinyin must be rejected")
        XCTAssertTrue(pinyinCardOutcome.reason.hasPrefix("idiom_pinyin_or_dictionary_rejected"))
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                pinyinCardOutcome,
                imageData: Data(),
                allowCalligraphyEmptyOcrBypass: true,
                targetTitle: "疾风劲草",
                allowHighConfidenceExplicitOriginalOrEnglishBypass: true
            ),
            "shouldAcceptTitleVerificationOutcome must never bypass idiom/pinyin rejections"
        )

        let mizhigeOutcome = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "疾风劲草 汉语成语 米字格",
            targetTitle: "疾风劲草"
        )
        XCTAssertFalse(mizhigeOutcome.accepted, "Idiom/米字格 dictionary text must be rejected")
        XCTAssertTrue(mizhigeOutcome.reason.hasPrefix("idiom_pinyin_or_dictionary_rejected"))

        XCTAssertFalse(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "jí fēng jìn cǎo 疾风劲草",
                targetTitle: "疾风劲草"
            ),
            "Calligraphy subset bypass must reject tone-marked pinyin"
        )

        let tmdbPinyinEval = StylizedTitleLogoService.evaluateTmdbOfficialLogoOcr(
            recognizedText: "jí fēng jìn cǎo 疾风劲草",
            hasGlyphStructure: true,
            hasExplicitLanguageTag: true,
            requireChineseScript: true,
            targetTitle: "疾风劲草"
        )
        XCTAssertFalse(tmdbPinyinEval.accepted)
        XCTAssertTrue(tmdbPinyinEval.reason.hasPrefix("tmdb_idiom_pinyin_rejected"))

        let cleanDramaEval = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "疾风劲草",
            targetTitle: "疾风劲草"
        )
        XCTAssertTrue(cleanDramaEval.accepted, "Clean Chinese ClearLogo matching drama title must remain accepted")

        // 8C. Bing fallback queries must include negative idiom/pinyin/grid qualifiers & parser must reject idiom/gossip cards
        let queries = StylizedTitleLogoService.buildBingFallbackQueries(cleanedTitle: "疾风劲草", year: "2026")
        XCTAssertFalse(queries.isEmpty)
        XCTAssertTrue(queries[0].contains("-成语"))
        XCTAssertTrue(queries[0].contains("-拼音"))
        XCTAssertTrue(queries[0].contains("-米字格"))
        XCTAssertTrue(queries[0].contains("-田字格"))

        let poisonedBingHtml = """
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://dict.marco.test/jifengjincao_pinyin.png&quot;,&quot;turl&quot;:&quot;https://thumb1.marco.test/th?id=OIP.idiom1&quot;,&quot;t&quot;:&quot;疾风劲草 拼音 米字格 成语&quot;,&quot;desc&quot;:&quot;汉语成语释义&quot;,&quot;purl&quot;:&quot;https://dict.marco.test/chengyu&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://cdn.marco.test/sinaimg.cn/jifengjincao_loutou.png&quot;,&quot;turl&quot;:&quot;https://thumb1.marco.test/th?id=OIP.weibo1&quot;,&quot;t&quot;:&quot;疾风劲草 微博追剧团 路透&quot;,&quot;desc&quot;:&quot;发布会生图&quot;,&quot;purl&quot;:&quot;https://social.marco.test/123&quot;}"></a>
        <a class="iusc" m="{&quot;murl&quot;:&quot;https://media.marco.test/jifengjincao_drama_clearlogo.png&quot;,&quot;turl&quot;:&quot;https://thumb2.marco.test/th?id=OIP.drama1&quot;,&quot;t&quot;:&quot;疾风劲草 电视剧 官方片名 clearlogo&quot;,&quot;desc&quot;:&quot;电视剧 2026&quot;,&quot;purl&quot;:&quot;https://media.marco.test/drama&quot;}"></a>
        """
        let parsedCandidates = StylizedTitleLogoService.parseBingTransparentLogoCandidates(
            html: poisonedBingHtml,
            targetTitle: "疾风劲草"
        )
        XCTAssertFalse(parsedCandidates.contains(where: { $0.contains("pinyin") || $0.contains("OIP.idiom1") }))
        XCTAssertFalse(parsedCandidates.contains(where: { $0.contains("sinaimg.cn") || $0.contains("OIP.weibo1") }))
        XCTAssertTrue(parsedCandidates.contains(where: { $0.contains("jifengjincao_drama_clearlogo.png") }))

        // 8D. Targeted `invalidateCachedLogo` clears stale disk cache without wiping unrelated cached titles
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v26_2_logo_invalidate_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = StylizedTitleLogoService(cacheDirectory: tempDir)
        let videoA = CmsVideo(id: "curated:douban:1001", title: "疾风劲草", year: "2026")
        let videoB = CmsVideo(id: "curated:douban:1002", title: "两京十五日", year: "2026")
        let nameA = try XCTUnwrap(StylizedTitleLogoService.diskCachePngFilenameForTesting(for: videoA))
        let nameB = try XCTUnwrap(StylizedTitleLogoService.diskCachePngFilenameForTesting(for: videoB))
        let pngA = tempDir.appendingPathComponent(nameA)
        let pngB = tempDir.appendingPathComponent(nameB)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: pngA)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: pngB)

        service.invalidateCachedLogo(for: videoA, override: nil, isPrivate: false)
        // Allow async diskWriteQueue removal to complete
        let deadline = Date().addingTimeInterval(2.0)
        while FileManager.default.fileExists(atPath: pngA.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: pngA.path), "Invalidated Hero ClearLogo disk file must be deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pngB.path), "Unrelated cached ClearLogo disk file must survive")
    }

    // MARK: - 9. Straight Slab iPhone Zero-False-Positive Duo Guard (iOS 27.1+ UIHingeInteraction & Asymmetric/Landscape Occlusion)

    func testStraightSlabIPhonesNeverMisclassifyAsDuoEvenWithLatchOrAsymmetricEdges() {
        // Every real straight slab iPhone model (Standard & Display Zoom, portrait & landscape, short/long <= 0.5634)
        // must ALWAYS resolve to `.compactPhone` even when adversarial signals are injected (such as a stale
        // `confirmedDuoHardwareSession == true`, a stray `detectedVerticalBarEdge`, asymmetric landscape safe areas,
        // or landscape Dynamic Island occlusion hugging the left/right edge).
        let straightPhones: [(label: String, w: Double, h: Double, hReg: Bool, vCompact: Bool)] = [
            ("iPhone SE Zoom Portrait", 320.0, 568.0, false, false),
            ("iPhone SE Zoom Landscape", 568.0, 320.0, false, true),
            ("iPhone SE Portrait", 375.0, 667.0, false, false),
            ("iPhone SE Landscape", 667.0, 375.0, false, true),
            ("iPhone 13 mini Portrait", 375.0, 812.0, false, false),
            ("iPhone 14 Portrait", 390.0, 844.0, false, false),
            ("iPhone 16 Portrait", 393.0, 852.0, false, false),
            ("iPhone 16 Landscape", 852.0, 393.0, false, true),
            ("iPhone 17 Pro Portrait", 402.0, 874.0, false, false),
            ("iPhone 17 Pro Landscape", 874.0, 402.0, false, true),
            ("iPhone 17 Air Portrait", 420.0, 912.0, false, false),
            ("iPhone 16 Plus Portrait", 430.0, 932.0, false, false),
            ("iPhone 17 Pro Max Portrait", 440.0, 956.0, false, false),
            ("iPhone 17 Pro Max Landscape", 956.0, 440.0, true, true),
        ]

        let landscapeDynamicIslandLeft = DuoReservedRegion(
            kind: .topRightCameraOrDynamicIsland,
            rect: DuoLayoutRect(x: 0.0, y: 157.0, width: 59.0, height: 125.0)
        )

        for item in straightPhones {
            for edge in [DuoVerticalBarEdge.trailing, DuoVerticalBarEdge.leading, DuoVerticalBarEdge.none] {
                let metrics = DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: item.w,
                    boundsHeight: item.h,
                    isPadIdiom: false,
                    horizontalRegular: item.hReg,
                    verticalCompact: item.vCompact,
                    safeAreaTop: item.vCompact ? 0.0 : 59.0,
                    safeAreaBottom: item.vCompact ? 21.0 : 34.0,
                    safeAreaLeft: item.vCompact ? 59.0 : 0.0,
                    safeAreaRight: item.vCompact ? 0.0 : 84.0,
                    detectedVerticalBarEdge: edge == .none ? nil : edge,
                    detectedReservedRegions: [landscapeDynamicIslandLeft],
                    confirmedDuoHardwareSession: true
                )
                XCTAssertEqual(
                    metrics.posture,
                    .compactPhone,
                    "\(item.label) (\(item.w)x\(item.h), edge=\(edge)) must NEVER misclassify as Duo even with confirmedDuoHardwareSession==true"
                )
                XCTAssertEqual(metrics.verticalBarEdge, .none)
                XCTAssertFalse(metrics.usesVerticalSideDock)
                XCTAssertTrue(metrics.usesBottomFloatingDock)
                XCTAssertEqual(
                    DuoPostureLayoutMath.supportedOrientationPolicy(for: metrics, isPadIdiom: false),
                    .portrait
                )
            }
        }

        // Real iPhone Duo folded/unfolded/mid-rotation geometries (short/long >= 0.62) must remain 100% intact.
        let duoOuterPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaRight: 84.0,
            confirmedDuoHardwareSession: true
        )
        XCTAssertEqual(duoOuterPortrait.posture, .duoOuterCompact)
        XCTAssertTrue(duoOuterPortrait.usesVerticalSideDock)

        let duoOuterMidRotation = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 580.0,
            boundsHeight: 580.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            confirmedDuoHardwareSession: true
        )
        XCTAssertEqual(duoOuterMidRotation.posture, .duoOuterCompact)
        XCTAssertTrue(duoOuterMidRotation.usesVerticalSideDock)

        let duoInnerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            confirmedDuoHardwareSession: true
        )
        XCTAssertEqual(duoInnerLandscape.posture, .duoInnerLandscape)
        XCTAssertTrue(duoInnerLandscape.usesVerticalSideDock)
    }

    // MARK: - 10. Clean Uninstall + Reinstall Orphaned Keychain Purge vs In-Place Upgrade Preservation

    func testFreshInstallPurgesOrphanedKeychainWhileInPlaceUpgradesPreserveCredentials() throws {
        let fm = FileManager.default
        let quarkCookie = "__pus=test_pus_fixture_001; __puus=test_puus_fixture_001"
        let baiduCookie = "BDUSS=test_bduss_fixture_123456; STOKEN=test_stoken_fixture_001"

        func makeIsolatedSuite() -> (suiteName: String, defaults: UserDefaults, rootDir: URL, storageDir: URL) {
            let id = UUID().uuidString
            let suiteName = "com.pilipala.marcoMovie.test.reinstall.\(id)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let rootDir = fm.temporaryDirectory.appendingPathComponent("marco_reinstall_\(id)", isDirectory: true)
            let storageDir = rootDir.appendingPathComponent("MarcoMovie", isDirectory: true)
            return (suiteName, defaults, rootDir, storageDir)
        }

        // Scenario 1: Fresh reinstall after deleting the app — iOS wiped sandbox & UserDefaults,
        // leaving orphaned cookies in BOTH native Keychain and legacy Flutter Keychain.
        // Startup purge MUST wipe both Keychains cleanly and stamp both install sentinels.
        do {
            let env = makeIsolatedSuite()
            defer {
                env.defaults.removePersistentDomain(forName: env.suiteName)
                try? fm.removeItem(at: env.rootDir)
            }
            let orphanedNativeKc = InMemoryKeychainStore(initial: [
                NetdiskProvider.quark.keychainKey: Data(quarkCookie.utf8),
                IOSStorageManager.privateNetdiskKeychainAccount(for: "quark"): Data(quarkCookie.utf8),
                "marco_tmdb_api_key_v1": Data("orphaned_tmdb_key".utf8),
            ])
            let orphanedFlutterKc = InMemoryKeychainStore(initial: [
                "netdisk_quark_cookie": Data(quarkCookie.utf8),
                "netdisk_baidu_cookie": Data(baiduCookie.utf8),
            ])

            let storage = IOSStorageManager(
                storageDirectory: env.storageDir,
                keychain: orphanedNativeKc,
                defaults: env.defaults,
                purgeOrphanedKeychainIfFreshInstall: true,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: orphanedFlutterKc
            )

            XCTAssertFalse(storage.isNetdiskLoggedIn(.quark, isPrivate: false), "Reinstall must purge orphaned public Quark cookie")
            XCTAssertFalse(storage.isNetdiskLoggedIn(.quark, isPrivate: true), "Reinstall must purge orphaned private Quark cookie")
            XCTAssertEqual(storage.publicTmdbApiKey(), "", "Reinstall must purge orphaned TMDB API key")
            XCTAssertTrue(orphanedNativeKc.allAccounts().isEmpty, "All orphaned native Keychain records must be purged")
            XCTAssertTrue(orphanedFlutterKc.allAccounts().isEmpty, "All orphaned legacy Flutter Keychain records must be purged")
            XCTAssertTrue(env.defaults.bool(forKey: IOSStorageManager.installSentinelDefaultsKey))
            XCTAssertTrue(fm.fileExists(atPath: env.storageDir.appendingPathComponent(IOSStorageManager.installSentinelFilename).path))

            // LegacyFlutterMigrator running right after reinstall must NOT resurrect any deleted cookies.
            let report = LegacyFlutterMigrator.migrateIfNeeded(
                into: storage,
                defaults: env.defaults,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: orphanedFlutterKc
            )
            XCTAssertEqual(report.credentialsMigrated, 0)
            XCTAssertFalse(storage.isNetdiskLoggedIn(.quark))
            XCTAssertFalse(storage.isNetdiskLoggedIn(.baidu))

            // Scenario 2: Subsequent launch after user logs into Quark — sentinel exists so cookies MUST survive!
            try storage.setPublicNetdiskCredential(quarkCookie, for: .quark)
            XCTAssertTrue(storage.isNetdiskLoggedIn(.quark))

            let relaunched = IOSStorageManager(
                storageDirectory: env.storageDir,
                keychain: orphanedNativeKc,
                defaults: env.defaults,
                purgeOrphanedKeychainIfFreshInstall: true,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: orphanedFlutterKc
            )
            XCTAssertEqual(relaunched.publicNetdiskCredential(for: "quark"), quarkCookie, "Subsequent launch must preserve newly saved cookies")
        }

        // Scenario 3: In-place overwrite upgrade from existing native 0.8.0–0.8.7 install
        // (no new install sentinel yet, but `marco_ios_native_migrated_v1 == true` or existing `.json` files).
        // MUST preserve 100% of existing Keychain netdisk cookies and stamp the new sentinel!
        do {
            let env = makeIsolatedSuite()
            defer {
                env.defaults.removePersistentDomain(forName: env.suiteName)
                try? fm.removeItem(at: env.rootDir)
            }
            env.defaults.set(true, forKey: LegacyFlutterMigrator.migrationFlagKey)
            let nativeKc = InMemoryKeychainStore(initial: [
                NetdiskProvider.quark.keychainKey: Data(quarkCookie.utf8),
                NetdiskProvider.baidu.keychainKey: Data(baiduCookie.utf8),
            ])
            let legacyKc = InMemoryKeychainStore()

            let upgraded = IOSStorageManager(
                storageDirectory: env.storageDir,
                keychain: nativeKc,
                defaults: env.defaults,
                purgeOrphanedKeychainIfFreshInstall: true,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: legacyKc
            )
            XCTAssertEqual(upgraded.publicNetdiskCredential(for: "quark"), quarkCookie, "In-place 0.8.7 -> newer upgrade must keep Quark cookie")
            XCTAssertEqual(upgraded.publicNetdiskCredential(for: "baidu"), baiduCookie, "In-place 0.8.7 -> newer upgrade must keep Baidu cookie")
            XCTAssertTrue(env.defaults.bool(forKey: IOSStorageManager.installSentinelDefaultsKey))
        }

        // Scenario 4: In-place overwrite upgrade from legacy Flutter <= 0.7.13 (`flutter.*` defaults present).
        // MUST preserve legacy Keychain so `LegacyFlutterMigrator` migrates credentials without loss!
        do {
            let env = makeIsolatedSuite()
            defer {
                env.defaults.removePersistentDomain(forName: env.suiteName)
                try? fm.removeItem(at: env.rootDir)
            }
            env.defaults.set("demo_site", forKey: "flutter.active_site")
            let nativeKc = InMemoryKeychainStore()
            let legacyKc = InMemoryKeychainStore(initial: [
                "netdisk_quark_cookie": Data(quarkCookie.utf8),
            ])

            let upgraded = IOSStorageManager(
                storageDirectory: env.storageDir,
                keychain: nativeKc,
                defaults: env.defaults,
                purgeOrphanedKeychainIfFreshInstall: true,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: legacyKc
            )
            XCTAssertFalse(legacyKc.allAccounts().isEmpty, "In-place legacy Flutter upgrade must NOT wipe legacy Keychain")
            let report = LegacyFlutterMigrator.migrateIfNeeded(
                into: upgraded,
                defaults: env.defaults,
                legacyApplicationSupportDir: env.rootDir,
                legacyKeychain: legacyKc
            )
            XCTAssertGreaterThan(report.credentialsMigrated, 0)
            XCTAssertEqual(upgraded.publicNetdiskCredential(for: "quark"), quarkCookie)
        }

        // Scenario 5: SystemKeychainStore encrypted local fallback vault `removeAllData()` clears all stored items.
        do {
            let fallbackDir = fm.temporaryDirectory.appendingPathComponent("marco_kc_fallback_\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: fallbackDir) }
            let store = SystemKeychainStore(
                service: "com.pilipala.marcoMovie.test.fallback",
                fallbackDirectory: fallbackDir,
                forceEncryptedFallback: true
            )
            try store.setData(Data(quarkCookie.utf8), forAccount: NetdiskProvider.quark.keychainKey)
            try store.setData(Data(baiduCookie.utf8), forAccount: NetdiskProvider.baidu.keychainKey)
            XCTAssertEqual(try store.data(forAccount: NetdiskProvider.quark.keychainKey), Data(quarkCookie.utf8))

            try store.removeAllData()
            XCTAssertNil(try store.data(forAccount: NetdiskProvider.quark.keychainKey))
            XCTAssertNil(try store.data(forAccount: NetdiskProvider.baidu.keychainKey))
        }
    }

    // MARK: - 10. Dolby Vision RPU Reshaping, Startup Anti-Distortion & BT.2390 Live EDR Tone-Mapping

    private struct V26RpuBitWriter {
        private(set) var bytes: [UInt8] = []
        private var currentByte: UInt8 = 0
        private var bitCount: Int = 0

        mutating func writeBit(_ bit: Bool) {
            currentByte = (currentByte << 1) | (bit ? 1 : 0)
            bitCount += 1
            if bitCount == 8 {
                bytes.append(currentByte)
                currentByte = 0
                bitCount = 0
            }
        }

        mutating func writeUInt(_ value: UInt64, bits: Int) {
            guard bits > 0 else { return }
            for shift in stride(from: bits - 1, through: 0, by: -1) {
                writeBit(((value >> UInt64(shift)) & 1) != 0)
            }
        }

        mutating func writeInt16(_ value: Int16) {
            writeUInt(UInt64(UInt16(bitPattern: value)), bits: 16)
        }

        mutating func writeUInt32(_ value: UInt32) {
            writeUInt(UInt64(value), bits: 32)
        }

        mutating func writeUE(_ value: Int) {
            let codeNum = UInt64(max(0, value)) + 1
            var leadingZeros = 0
            var tmp = codeNum
            while tmp > 1 {
                tmp >>= 1
                leadingZeros += 1
            }
            for _ in 0..<leadingZeros {
                writeBit(false)
            }
            writeUInt(codeNum, bits: leadingZeros + 1)
        }

        mutating func writeSE(_ value: Int) {
            if value == 0 {
                writeUE(0)
            } else if value > 0 {
                writeUE(2 * value - 1)
            } else {
                writeUE(-2 * value)
            }
        }

        mutating func writeFixedCoef(_ value: Double, log2Denom: Int = 14) {
            let scale = Double(1 << log2Denom)
            let ipart = Int(floor(value))
            let frac = value - Double(ipart)
            let fpart = UInt64(max(0, min((1 << log2Denom) - 1, Int((frac * scale).rounded()))))
            writeSE(ipart)
            writeUInt(fpart, bits: log2Denom)
        }

        mutating func finishBytes() -> [UInt8] {
            if bitCount > 0 {
                bytes.append(currentByte << (8 - bitCount))
                currentByte = 0
                bitCount = 0
            }
            return bytes
        }
    }

    private func insertHevcEpb(_ rbsp: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(rbsp.count + 16)
        var zeroCount = 0
        for b in rbsp {
            if zeroCount == 2 && b <= 0x03 {
                out.append(0x03)
                zeroCount = 0
            }
            out.append(b)
            zeroCount = (b == 0x00) ? (zeroCount + 1) : 0
        }
        return out
    }

    private func buildSyntheticDv5RpuWithReshaping(
        vdrRpuId: Int = 0,
        usePrevRpuId: Int? = nil,
        lumaPivots: [Int] = [0, 512, 1023],
        lumaPieces: [[Double]] = [
            [0.06, 0.64],
            [0.015, 0.80, -0.14],
        ],
        chromaPieces: [[Double]] = [[0.10, 0.80]],
        includeDmData: Bool = true,
        sourceMinPq: UInt64 = 7,
        sourceMaxPq: UInt64 = 3079
    ) -> [UInt8] {
        var w = V26RpuBitWriter()
        w.writeUInt(2, bits: 6)     // rpu_type = 2
        w.writeUInt(18, bits: 11)   // rpu_format = 18
        w.writeUInt(0, bits: 4)     // vdr_rpu_profile = 0 (Profile 5 with fullRange + disableResidual)
        w.writeUInt(0, bits: 4)     // vdr_rpu_level = 0
        w.writeBit(true)            // vdr_seq_info_present_flag
        w.writeBit(false)           // chroma_resampling_explicit_filter_flag
        w.writeUInt(0, bits: 2)     // coefficient_data_type = 0 (fixed-point)
        w.writeUE(14)               // coefficient_log2_denom = 14
        w.writeUInt(1, bits: 2)     // vdr_rpu_normalized_idc = 1
        w.writeBit(true)            // bl_video_full_range_flag = 1
        w.writeUE(2)                // bl_bit_depth_minus8 = 2 (10-bit)
        w.writeUE(2)                // el_bit_depth_minus8 = 2 (10-bit)
        w.writeUE(4)                // vdr_bit_depth_minus8 = 4 (12-bit)
        w.writeBit(false)           // spatial_resampling_filter_flag
        w.writeUInt(0, bits: 3)     // reserved_zero_3bits
        w.writeBit(false)           // el_spatial_resampling_filter_flag
        w.writeBit(true)            // disable_residual_flag = 1
        w.writeBit(includeDmData)   // vdr_dm_metadata_present_flag

        if let prevId = usePrevRpuId {
            w.writeBit(true)        // use_prev_vdr_rpu_flag = 1
            w.writeUE(prevId)       // prev_vdr_rpu_id
        } else {
            w.writeBit(false)       // use_prev_vdr_rpu_flag = 0
            w.writeUE(vdrRpuId)     // vdr_rpu_id
            w.writeUE(0)            // mapping_color_space
            w.writeUE(0)            // mapping_chroma_format_idc

            let allPivots: [[Int]] = [lumaPivots, [0, 1023], [0, 1023]]
            for pivots in allPivots {
                w.writeUE(pivots.count - 2)
                var prev = 0
                for p in pivots {
                    w.writeUInt(UInt64(max(0, p - prev)), bits: 10)
                    prev = p
                }
            }
            w.writeUE(0)            // num_x_partitions_minus1
            w.writeUE(0)            // num_y_partitions_minus1

            let allPieces: [[[Double]]] = [lumaPieces, chromaPieces, chromaPieces]
            for pieces in allPieces {
                for coefs in pieces {
                    w.writeUE(0) // mapping_idc = 0 (polynomial)
                    let order = coefs.count - 1
                    w.writeUE(order - 1) // poly_order_minus1
                    if order == 1 {
                        w.writeBit(false) // linear_interp_flag = 0
                    }
                    for c in coefs {
                        w.writeFixedCoef(c, log2Denom: 14)
                    }
                }
            }
        }

        if includeDmData {
            w.writeUE(0) // affected_dm_metadata_id
            w.writeUE(0) // current_dm_metadata_id
            w.writeUE(1) // scene_refresh_flag
            let yccCoefs: [Int16] = [8192, 799, 1681, 8192, -933, 1091, 8192, 267, -5545]
            let yccOffsets: [UInt32] = [0, 134_217_728, 134_217_728]
            let rgbToLms: [Int16] = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
            for c in yccCoefs { w.writeInt16(c) }
            for o in yccOffsets { w.writeUInt32(o) }
            for c in rgbToLms { w.writeInt16(c) }
            w.writeUInt(65535, bits: 16) // signal_eotf
            w.writeUInt(0, bits: 16)     // signal_eotf_param0
            w.writeUInt(0, bits: 16)     // signal_eotf_param1
            w.writeUInt32(0)             // signal_eotf_param2
            w.writeUInt(12, bits: 5)     // signal_bit_depth
            w.writeUInt(2, bits: 2)      // signal_color_space = 2 (IPT-PQ-C2)
            w.writeUInt(0, bits: 2)      // signal_chroma_format
            w.writeUInt(1, bits: 2)      // signal_full_range_flag
            w.writeUInt(sourceMinPq, bits: 12)
            w.writeUInt(sourceMaxPq, bits: 12)
            w.writeUInt(42, bits: 10)    // source_diagonal
        }
        w.writeUInt32(0x12345678) // CRC32
        w.writeUInt(0x80, bits: 8) // stop byte

        let rbsp = w.finishBytes()
        return [0x00, 0x00, 0x01, 0x7C, 0x01, 0x19] + insertHevcEpb(rbsp)
    }

    func testDolbyVisionRpuReshapingCurveExtractionValidationAndInheritance() {
        // 1. Direct extraction of 2-piece quadratic luma reshaping (including negative fixed-point ipart=-1),
        //    neutral-preserving chroma P/T reshaping, OLED pure-black floor, and 1000-nit source_max_pq.
        let rpu1000 = buildSyntheticDv5RpuWithReshaping(sourceMaxPq: 3079)
        let parsed = DolbyVisionStreamProbe.probeData(Data([0x1A, 0x45, 0xDF, 0xA3, 0x81, 0x00] + rpu1000))
        XCTAssertTrue(parsed.isDolbyVision)
        XCTAssertTrue(parsed.isProfile5)
        XCTAssertTrue(parsed.rpuDetected)
        XCTAssertTrue(parsed.rpuDmDataExtracted)
        XCTAssertTrue(parsed.reshaping.hasLumaReshaping, "Profile 5 polynomial reshaping curve must be extracted")
        XCTAssertTrue(parsed.reshaping.hasChromaReshaping, "Neutral-preserving chroma reshaping curve must be extracted")
        XCTAssertEqual(parsed.reshaping.lumaLut.first ?? -1, 0.0, accuracy: 1e-6, "Sample 0 must stay exact 0.0 for OLED pure black")
        XCTAssertGreaterThan(parsed.reshaping.evaluateLuma(0.08), 0.11, "Reshaping must lift crushed dark shadows from 0.08 to >0.11 PQ")
        XCTAssertLessThan(parsed.reshaping.evaluateLuma(0.90), 0.72, "Reshaping must compress 0.90 stretched code down below 0.72 PQ")
        XCTAssertEqual(Double(parsed.reshaping.sourceMaxNits), 1000.0, accuracy: 20.0, "source_max_pq=3079 must decode to ~1000 nits")
        XCTAssertEqual(parsed.reshaping.chromaPLut[8], 0.5, accuracy: 0.01, "Chroma P reshaping must keep neutral gray at 0.5")
        XCTAssertEqual(parsed.reshaping.chromaTLut[8], 0.5, accuracy: 0.01, "Chroma T reshaping must keep neutral gray at 0.5")

        // 2. Degenerate black fade-in intro RPU (maxPq = 0.05) must be rejected, while subsequent scene RPU
        //    + use_prev_vdr_rpu_flag inheritance with 4000-nit DM metadata succeeds cleanly.
        let degenerateBlackIntro = buildSyntheticDv5RpuWithReshaping(
            vdrRpuId: 0,
            lumaPivots: [0, 1023],
            lumaPieces: [[0.0, 0.05]],
            includeDmData: false
        )
        let validSceneRpu = buildSyntheticDv5RpuWithReshaping(
            vdrRpuId: 1,
            includeDmData: false
        )
        let inheritedDmRpu4000 = buildSyntheticDv5RpuWithReshaping(
            usePrevRpuId: 1,
            includeDmData: true,
            sourceMaxPq: 3696
        )
        let sequence = Data(degenerateBlackIntro + validSceneRpu + inheritedDmRpu4000)
        let parsedSeq = DolbyVisionStreamProbe.probeData(sequence)
        XCTAssertTrue(parsedSeq.isProfile5)
        XCTAssertTrue(parsedSeq.rpuDmDataExtracted)
        XCTAssertTrue(parsedSeq.reshaping.hasLumaReshaping, "Inherited RPU id=1 must preserve validated scene reshaping")
        XCTAssertEqual(Double(parsedSeq.reshaping.sourceMaxNits), 4000.0, accuracy: 60.0, "source_max_pq=3696 must decode to ~4000 nits")
    }

    func testDolbyVisionStartupHintDetectionAndEmptyVuiProfile5Guard() {
        // Explicit DV markers trigger bounded pre-load Range sniff
        XCTAssertTrue(DolbyVisionStreamProbe.hasDolbyVisionHint(title: "沙丘2.2160p.DV.MKV", originalUrl: "", remarks: ""))
        XCTAssertTrue(DolbyVisionStreamProbe.hasDolbyVisionHint(title: "Dune", originalUrl: "https://cdn.marco.test/movie.DoVi.mp4", remarks: ""))
        XCTAssertTrue(DolbyVisionStreamProbe.hasDolbyVisionHint(title: "电影", originalUrl: "", remarks: "杜比视界 4K"))
        XCTAssertTrue(DolbyVisionStreamProbe.hasDolbyVisionHint(title: "Show.S01E01.Dolby.Vision.2160p", originalUrl: "", remarks: ""))

        // Ordinary SDR / HDR10 / DVD / "adventure" titles must NOT trigger pre-load DV delay
        XCTAssertFalse(DolbyVisionStreamProbe.hasDolbyVisionHint(title: "Adventure.2025.2160p.HDR10.mkv", originalUrl: "https://cdn.marco.test/dvdrip.mp4", remarks: "4K HDR"))

        // Empty VUI (before libmpv emits video-params/*) must NEVER prematurely force DV5 mode
        // (protects DV Profile 7/8 MKVs from startup green/magenta color flash).
        XCTAssertFalse(
            DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "hevc",
                videoFormat: "yuv420p10",
                colormatrix: "",
                gamma: "",
                primaries: "",
                title: "Movie.2025.2160p.DV.MKV",
                originalUrl: "https://cdn.marco.test/movie.dv.mkv",
                remarks: "杜比视界"
            ),
            "Must wait until at least one VUI color parameter is observed before heuristic DV5 pre-activation"
        )
    }

    func testDolbyVisionBt2390EdrToneMappingShadowsMidtonesAndLiveHeadroomCap() {
        let headrooms: [Double] = [1.0, 1.5, 2.0, 4.0]
        let sourcePeaks: [Double] = [1000.0, 4000.0]

        for sourcePeak in sourcePeaks {
            for headroom in headrooms {
                // 1. Exact pure black preservation (zero milky lift)
                let black = DolbyVisionProfile5ColorMath.bt2390ToneMapBt2020ToLinear203(
                    DolbyVisionProfile5ColorMath.RGB(r: 0.0, g: 0.0, b: 0.0),
                    sourcePeakNits: sourcePeak,
                    edrHeadroom: headroom
                )
                XCTAssertEqual(black.r, 0.0, accuracy: 1e-6)
                XCTAssertEqual(black.g, 0.0, accuracy: 1e-6)
                XCTAssertEqual(black.b, 0.0, accuracy: 1e-6)

                // 2. Dark shadow detail (10 nits = 0.001 norm) must stay accurate (~10/203 = 0.0493) without crushing
                let shadow = DolbyVisionProfile5ColorMath.bt2390ToneMapBt2020ToLinear203(
                    DolbyVisionProfile5ColorMath.RGB(r: 0.001, g: 0.001, b: 0.001),
                    sourcePeakNits: sourcePeak,
                    edrHeadroom: headroom
                )
                XCTAssertGreaterThan(shadow.r, 0.035, "10-nit shadow must not be crushed (peak=\(sourcePeak), headroom=\(headroom))")
                XCTAssertLessThan(shadow.r, 0.065)

                // 3. BT.2408 diffuse white (203 nits = 0.0203 norm) stays anchored at/below 1.0 (never overexposed)
                let diffuseWhite = DolbyVisionProfile5ColorMath.bt2390ToneMapBt2020ToLinear203(
                    DolbyVisionProfile5ColorMath.RGB(r: 0.0203, g: 0.0203, b: 0.0203),
                    sourcePeakNits: sourcePeak,
                    edrHeadroom: headroom
                )
                XCTAssertGreaterThan(diffuseWhite.r, 0.55)
                XCTAssertLessThanOrEqual(diffuseWhite.r, 1.01)

                // 4. Highlights stay strictly bounded <= live edrHeadroom AND preserve smooth monotonic gradation
                let nitsLadder: [Double] = sourcePeak >= 3000.0
                    ? [203.0, 500.0, 1000.0, 2000.0, 4000.0]
                    : [203.0, 400.0, 700.0, 1000.0]
                var prevOut = -1.0
                for nits in nitsLadder {
                    let norm = nits / 10_000.0
                    let out = DolbyVisionProfile5ColorMath.bt2390ToneMapBt2020ToLinear203(
                        DolbyVisionProfile5ColorMath.RGB(r: norm, g: norm, b: norm),
                        sourcePeakNits: sourcePeak,
                        edrHeadroom: headroom
                    ).r
                    XCTAssertLessThanOrEqual(
                        out,
                        headroom + 1e-3,
                        "Output at \(nits) nits must never exceed live EDR headroom \(headroom)"
                    )
                    XCTAssertGreaterThan(
                        out,
                        prevOut,
                        "BT.2390 roll-off must remain strictly monotonic (no flat-white clipping) at \(nits) nits"
                    )
                    prevOut = out
                }
            }
        }
    }
}


