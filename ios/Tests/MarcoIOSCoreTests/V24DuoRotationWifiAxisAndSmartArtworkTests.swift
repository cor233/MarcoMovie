// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V24 (0.8.5 / build 112) Duo 48pt Wi-Fi Axis, Outer Rotation Stability,
// Folded Outer Left Editorial Typography, Aspect-Matched Smart Artwork & Simplified-First Title Logo Tests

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

private struct V24MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?

    static func json(_ object: Any, statusCode: Int = 200) -> V24MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        return V24MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            error: nil
        )
    }

    static func data(_ payload: Data, statusCode: Int = 200, contentType: String = "image/png") -> V24MockHttpReply {
        V24MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: payload,
            error: nil
        )
    }

    static func text(_ body: String, statusCode: Int = 404) -> V24MockHttpReply {
        V24MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data(body.utf8),
            error: nil
        )
    }
}

private final class V24MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V24MockHttpReply)?

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V24MockHttpReply)?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
        Self.lock.unlock()

        let reply = activeHandler?(request) ?? V24MockHttpReply.text("Not Found", statusCode: 404)
        if let errCode = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(errCode))
            return
        }
        let url = request.url ?? URL(string: "https://mock.v24.test/")!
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

final class V24DuoRotationWifiAxisAndSmartArtworkTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSCoreV24Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        V24MockURLProtocol.setHandler(nil)
    }

    override func tearDownWithError() throws {
        V24MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: nil, imageMirror: nil)
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V24MockURLProtocol.self]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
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

    // MARK: - 1. Wi-Fi/Clock 48.0pt Axis Calibration + Wordmark Optical Compensation

    func testV24WifiClock48ptAxisCalibrationOcclusionFloorAndLogoOpticalOffset() {
        // Symmetric 48.0pt hardware grid constants
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerLandscapeRow1CenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerPortraitRow1CenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterPortraitRow1CenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterLandscapeRow1CenterY, 40.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerContentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoOuterPortraitContentBelowStatusMinY, 76.0, accuracy: 1e-6)

        // Official wordmark optical centerY compensation (+2.5pt compact, +3.0pt standard, 0.0pt icon-only)
        XCTAssertEqual(DuoPostureLayoutMath.duoBrandLogoCompactOpticalCenterYOffset, 2.5, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoBrandLogoStandardOpticalCenterYOffset, 3.0, accuracy: 1e-6)
        XCTAssertEqual(
            DuoPostureLayoutMath.duoBrandLogoOpticalCenterYOffset(isCompact: true, usesOfficialWordmark: true),
            2.5,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.duoBrandLogoOpticalCenterYOffset(isCompact: false, usesOfficialWordmark: true),
            3.0,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.duoBrandLogoOpticalCenterYOffset(isCompact: false, usesOfficialWordmark: false),
            0.0,
            accuracy: 1e-6
        )

        // makeStatusHeaderGeometry rowCenterY = max(calibratedCenterY, occlusionMidY):
        // A slightly higher system occlusion (midY = 44pt) must NEVER pull rowCenterY above calibrated 48.0pt.
        let highOcclusion = DuoLayoutRect(x: 810.0, y: 22.0, width: 120.0, height: 44.0) // midY = 44.0
        let innerWithHighOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: highOcclusion),
            ]
        )
        XCTAssertEqual(
            innerWithHighOcc.statusHeaderGeometry.rowCenterY,
            48.0,
            accuracy: 1e-6,
            "Higher .occlusion (midY=44pt) must never pull Row-1 center above 48.0pt floor"
        )
        XCTAssertEqual(innerWithHighOcc.topRowCenterY, 48.0, accuracy: 1e-6)

        // A lower system occlusion (midY = 52pt) lowers rowCenterY to 52.0pt so controls stay level with hardware status.
        let lowOcclusion = DuoLayoutRect(x: 810.0, y: 26.0, width: 120.0, height: 52.0) // midY = 52.0, maxY = 78.0
        let innerWithLowOcc = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: lowOcclusion),
            ]
        )
        XCTAssertEqual(innerWithLowOcc.statusHeaderGeometry.rowCenterY, 52.0, accuracy: 1e-6)
        XCTAssertEqual(innerWithLowOcc.topRowCenterY, 52.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(innerWithLowOcc.statusHeaderGeometry.contentBelowStatusMinY, lowOcclusion.maxY + 10.0 - 1e-6)
    }

    // MARK: - 2. Folded Outer Screen Rotation Stability & Hardware Session Latch

    func testV24OuterRotationWithoutVerticalCompactBugAndConfirmedHardwareSessionPreventsCompactPhoneDrop() {
        // 2A. Folded outer landscape (678x482, h/w = 0.711) with verticalCompact == true and ZERO safeAreaLeft/Right
        //     (mid-rotation frame before system reports asymmetric safeAreaRight = 84) must STILL resolve .duoOuterLandscape!
        let outerLandNoSafe = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 0.0
        )
        XCTAssertEqual(
            outerLandNoSafe.posture,
            .duoOuterLandscape,
            "Wide-short folded outer landscape (h/w=0.711 >= 0.62) must resolve .duoOuterLandscape even when verticalCompact==true and safeRight==0"
        )
        XCTAssertTrue(outerLandNoSafe.usesVerticalSideDock)
        XCTAssertTrue(outerLandNoSafe.verticalSideDockCompactMode)

        // 2B. Mid-rotation near-square interpolation frame (580x580 / 600x580) with confirmedDuoHardwareSession == true
        //     must NEVER momentarily drop to .compactPhone (which caused portrait lock / tab-bar flicker).
        let midRotationFrames: [(Double, Double, Bool)] = [
            (580.0, 580.0, false),
            (600.0, 580.0, true),
            (540.0, 560.0, false),
            (678.0, 482.0, false), // lagging verticalCompact==false while bounds already rotated
        ]
        for (w, h, vCompact) in midRotationFrames {
            let metrics = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: false,
                verticalCompact: vCompact,
                safeAreaTop: 0.0,
                safeAreaBottom: 20.0,
                safeAreaLeft: 0.0,
                safeAreaRight: 0.0,
                confirmedDuoHardwareSession: true
            )
            XCTAssertNotEqual(
                metrics.posture,
                .compactPhone,
                "Mid-rotation frame \(w)x\(h) on confirmed Duo hardware must never drop to .compactPhone"
            )
            XCTAssertTrue(metrics.isAnyDuoPosture)
            XCTAssertEqual(
                DuoPostureLayoutMath.supportedOrientationPolicy(for: metrics, isPadIdiom: false),
                .allButUpsideDown
            )
        }

        // 2C. Straight single-screen iPhones (all generations, portrait & landscape, h/w <= 0.5625 < 0.62)
        //     must have ZERO false positives when confirmedDuoHardwareSession == false.
        let straightPhones: [(Double, Double, Bool, Bool, Double, Double)] = [
            (375.0, 667.0, false, false, 0.0, 0.0),   // iPhone SE portrait (0.5622)
            (667.0, 375.0, false, true, 0.0, 0.0),    // iPhone SE landscape (0.5622)
            (393.0, 852.0, false, false, 0.0, 0.0),   // iPhone 16 Pro portrait (0.4613)
            (852.0, 393.0, false, true, 59.0, 59.0),  // iPhone 16 Pro landscape (0.4613)
            (440.0, 956.0, false, false, 0.0, 0.0),   // iPhone 16 Pro Max portrait (0.4603)
            (956.0, 440.0, true, true, 62.0, 62.0),   // iPhone 16 Pro Max landscape (0.4603)
        ]
        for (w, h, hReg, vCompact, sL, sR) in straightPhones {
            let phone = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: hReg,
                verticalCompact: vCompact,
                safeAreaTop: vCompact ? 0.0 : 59.0,
                safeAreaBottom: vCompact ? 21.0 : 34.0,
                safeAreaLeft: sL,
                safeAreaRight: sR,
                confirmedDuoHardwareSession: false
            )
            XCTAssertEqual(phone.posture, .compactPhone, "Straight iPhone \(w)x\(h) must stay .compactPhone")
            XCTAssertEqual(DuoPostureLayoutMath.supportedOrientationPolicy(for: phone, isPadIdiom: false), .portrait)
        }
    }

    // MARK: - 3. Folded Outer Portrait (.duoOuterCompact) Left-Aligned Editorial Insets

    func testV24DuoOuterCompactLeftAlignedEditorialInsetsClearVerticalRailWithZeroOverlap() {
        // Standard trailing rail (482x678, safeRight = 84)
        let trailingOuter = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaRight: 84.0
        )
        XCTAssertEqual(trailingOuter.posture, .duoOuterCompact)
        let trailingInsets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
            for: trailingOuter,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0
        )
        XCTAssertEqual(trailingInsets.leading, 20.0, accuracy: 1e-6, "Leading edge must align collinearly with top-left Logo/< at 20.0pt")
        XCTAssertEqual(trailingInsets.trailing, 96.0, accuracy: 1e-6, "Trailing edge must clear 84pt rail band + 12pt buffer = 96.0pt")
        XCTAssertEqual(trailingInsets.maxContentWidth, 482.0 - 20.0 - 96.0, accuracy: 1e-6)

        let editorialRect = DuoLayoutRect(
            x: trailingInsets.leading,
            y: 420.0,
            width: trailingInsets.maxContentWidth,
            height: 180.0
        )
        XCTAssertFalse(
            editorialRect.intersects(trailingOuter.verticalSideDockRect),
            "Left-aligned editorial stack must never intersect trailing vertical control rail"
        )
        XCTAssertGreaterThanOrEqual(
            trailingOuter.verticalSideDockRect.minX - editorialRect.maxX,
            12.0 - 1e-6,
            "Right side of editorial stack must preserve >= 12pt buffer before vertical rail"
        )

        // Mirrored leading rail (482x678, safeLeft = 84)
        let leadingOuter = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )
        let leadingInsets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
            for: leadingOuter,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )
        XCTAssertEqual(leadingInsets.leading, 96.0, accuracy: 1e-6)
        XCTAssertEqual(leadingInsets.trailing, 20.0, accuracy: 1e-6)
        let mirroredRect = DuoLayoutRect(
            x: leadingInsets.leading,
            y: 420.0,
            width: leadingInsets.maxContentWidth,
            height: 180.0
        )
        XCTAssertFalse(mirroredRect.intersects(leadingOuter.verticalSideDockRect))
    }

    // MARK: - 4. Aspect-Matched Smart Hero Artwork (HeroArtworkAspectBucket & Logarithmic Crop Loss)

    func testV24HeroArtworkAspectBucketClassificationLogCropLossAndTmdbSelection() {
        // 4A. Bucket threshold verification
        XCTAssertEqual(HeroArtworkAspectBucket.portraitUpperBound, 0.82, accuracy: 1e-6)
        XCTAssertEqual(HeroArtworkAspectBucket.landscapeLowerBound, 1.22, accuracy: 1e-6)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 0.61), .portrait)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 0.819), .portrait)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 0.82), .nearSquare)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 0.96), .nearSquare)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 1.10), .nearSquare)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 1.22), .nearSquare)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 1.221), .landscape)
        XCTAssertEqual(HeroArtworkAspectBucket.classify(aspectRatio: 1.47), .landscape)

        // 4B. Real device stage HeroArtworkAspectSpec verification
        let tabletopSpec = HeroArtworkAspectSpec(stageWidth: 667.0, stageHeight: 455.0) // 1.47
        XCTAssertEqual(tabletopSpec.bucket, .landscape)
        XCTAssertFalse(tabletopSpec.preferPortrait)

        let padPortraitHomeSpec = HeroArtworkAspectSpec(stageWidth: 820.0, stageHeight: 560.0) // 1.46
        XCTAssertEqual(padPortraitHomeSpec.bucket, .landscape)
        XCTAssertFalse(padPortraitHomeSpec.preferPortrait)

        let bookDetailSpec = HeroArtworkAspectSpec(stageWidth: 455.0, stageHeight: 414.0) // 1.10
        XCTAssertEqual(bookDetailSpec.bucket, .nearSquare)
        XCTAssertFalse(bookDetailSpec.preferPortrait)

        let duoInnerPortraitSpec = HeroArtworkAspectSpec(stageWidth: 678.0, stageHeight: 700.0) // 0.97
        XCTAssertEqual(duoInnerPortraitSpec.bucket, .nearSquare)
        XCTAssertTrue(duoInnerPortraitSpec.preferPortrait)

        let duoOuterPortraitSpec = HeroArtworkAspectSpec(stageWidth: 488.0, stageHeight: 542.0) // 0.90
        XCTAssertEqual(duoOuterPortraitSpec.bucket, .nearSquare)
        XCTAssertTrue(duoOuterPortraitSpec.preferPortrait)

        let bookHomeSpec = HeroArtworkAspectSpec(stageWidth: 455.0, stageHeight: 678.0) // 0.67
        XCTAssertEqual(bookHomeSpec.bucket, .portrait)
        XCTAssertTrue(bookHomeSpec.preferPortrait)

        let straightPhoneSpec = HeroArtworkAspectSpec(stageWidth: 393.0, stageHeight: 647.0) // 0.61
        XCTAssertEqual(straightPhoneSpec.bucket, .portrait)
        XCTAssertTrue(straightPhoneSpec.preferPortrait)

        // 4C. Logarithmic crop loss symmetry & exact zero on aspect match
        XCTAssertEqual(HeroArtworkAspectBucket.logarithmicCropLoss(imageAspect: 1.5, targetAspect: 1.5), 0.0, accuracy: 1e-9)
        XCTAssertEqual(
            HeroArtworkAspectBucket.logarithmicCropLoss(imageAspect: 2.0, targetAspect: 1.0),
            HeroArtworkAspectBucket.logarithmicCropLoss(imageAspect: 0.5, targetAspect: 1.0),
            accuracy: 1e-9
        )
        XCTAssertLessThan(
            HeroArtworkAspectBucket.logarithmicCropLoss(imageAspect: 1.0, targetAspect: 0.96),
            HeroArtworkAspectBucket.logarithmicCropLoss(imageAspect: 1.778, targetAspect: 0.96)
        )

        // 4D. TMDB selectBestTextlessKeyArtPath with targetAspectRatio across P / S / L buckets
        let mixedImagesJson: [String: Any] = [
            "posters": [
                [
                    "file_path": "/poster_2x3.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1000,
                    "height": 1500,
                    "aspect_ratio": 0.667,
                    "vote_average": 8.8,
                    "vote_count": 15,
                ],
                [
                    "file_path": "/poster_square.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1000,
                    "height": 1000,
                    "aspect_ratio": 1.0,
                    "vote_average": 8.4,
                    "vote_count": 12,
                ],
            ],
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

        // Near-square stage (Duo outer/inner portrait 0.96): must select closest square cover (/poster_square.jpg)
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: mixedImagesJson,
                preferPortrait: true,
                targetAspectRatio: 0.96
            ),
            "/poster_square.jpg"
        )

        // Book Detail near-square stage (1.10): square (loss 0.095) beats 4:3 (loss 0.192) & 16:9 (loss 0.480)
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: mixedImagesJson,
                preferPortrait: false,
                targetAspectRatio: 1.10
            ),
            "/poster_square.jpg"
        )

        // Tabletop / iPad Portrait Home landscape stage (1.46): 4:3 backdrop (loss 0.091) beats 16:9 (loss 0.197)
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: mixedImagesJson,
                preferPortrait: false,
                targetAspectRatio: 1.46
            ),
            "/backdrop_4x3.jpg"
        )

        // Wide landscape stage (1.90): 16:9 backdrop wins cleanly
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: mixedImagesJson,
                preferPortrait: false,
                targetAspectRatio: 1.90
            ),
            "/backdrop_16x9.jpg"
        )

        // Straight iPhone portrait stage (0.61): strict 2:3 poster wins cleanly
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: mixedImagesJson,
                preferPortrait: true,
                targetAspectRatio: 0.61
            ),
            "/poster_2x3.jpg"
        )
    }

    // MARK: - 5. Simplified-First Chinese Logo, Bayesian Popularity & Phase 2 Unblocked Fallback

    func testV24BayesianPopularityDefeatsOneVoteNoiseAndEnforcesSimplifiedChineseFirst() {
        // 5A. Bayesian popularity score: 20-vote 5.5 official logo MUST strictly beat 1-vote 10.0 noise outlier
        let popularScore = StylizedTitleLogoService.tmdbLogoBayesianPopularityScore(voteAverage: 5.5, voteCount: 20)
        let noiseScore = StylizedTitleLogoService.tmdbLogoBayesianPopularityScore(voteAverage: 10.0, voteCount: 1)
        XCTAssertGreaterThan(
            popularScore,
            noiseScore,
            "20-vote 5.5 logo (\(popularScore)) must beat 1-vote 10.0 noise outlier (\(noiseScore))"
        )

        let logosWithNoise: [[String: Any]] = [
            [
                "file_path": "/zh_cn_noise_1vote.png",
                "iso_639_1": "zh",
                "iso_3166_1": "CN",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 10.0,
                "vote_count": 1,
            ],
            [
                "file_path": "/zh_cn_popular_20votes.png",
                "iso_639_1": "zh",
                "iso_3166_1": "CN",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 5.5,
                "vote_count": 20,
            ],
            [
                "file_path": "/zh_hans_explicit.png",
                "iso_639_1": "zh-Hans",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 5.2,
                "vote_count": 10,
            ],
            [
                "file_path": "/zh_regionless.png",
                "iso_639_1": "zh",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 9.0,
                "vote_count": 30,
            ],
            [
                "file_path": "/zh_tw_traditional.png",
                "iso_639_1": "zh",
                "iso_3166_1": "TW",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 9.8,
                "vote_count": 50,
            ],
            [
                "file_path": "/zh_hant_traditional.png",
                "iso_639_1": "zh-Hant",
                "width": 800,
                "height": 220,
                "aspect_ratio": 3.6,
                "vote_average": 8.0,
                "vote_count": 10,
            ],
        ]

        let ranked = StylizedTitleLogoService.rankTmdbLogoFilePaths(from: logosWithNoise)
        XCTAssertEqual(
            ranked.first,
            "/zh_cn_popular_20votes.png",
            "20-vote zh-CN official logo must beat 1-vote 10.0 noise outlier"
        )
        let idxRegionless = try! XCTUnwrap(ranked.firstIndex(of: "/zh_regionless.png"))
        let idxTw = try! XCTUnwrap(ranked.firstIndex(of: "/zh_tw_traditional.png"))
        let idxHant = try! XCTUnwrap(ranked.firstIndex(of: "/zh_hant_traditional.png"))
        let idxHans = try! XCTUnwrap(ranked.firstIndex(of: "/zh_hans_explicit.png"))
        XCTAssertLessThan(idxHans, idxRegionless, "Explicit zh-Hans must outrank regionless zh")
        XCTAssertLessThan(idxRegionless, idxTw, "Regionless zh must outrank zh-TW")
        XCTAssertLessThan(idxRegionless, idxHant, "Regionless zh must outrank zh-Hant")

        // 5B. CFStringTransform Simplified vs Traditional Chinese OCR script classifier
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("星际穿越"), .simplified)
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("星際穿越"), .traditional)
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("庆余年"), .simplified)
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("慶餘年"), .traditional)
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("山河令"), .neutral)
        XCTAssertEqual(LogoScriptVerifier.classifyChineseScriptVariant("BACKROOMS"), .neutral)

        // 5C. Phase 2 fallback ranker: international English & high-vote original language without noise dominance
        let fallbackPool: [[String: Any]] = [
            [
                "file_path": "/en_noise_1vote.png",
                "iso_639_1": "en",
                "width": 800,
                "height": 200,
                "aspect_ratio": 4.0,
                "vote_average": 10.0,
                "vote_count": 1,
            ],
            [
                "file_path": "/en_official_35votes.png",
                "iso_639_1": "en",
                "width": 800,
                "height": 200,
                "aspect_ratio": 4.0,
                "vote_average": 6.2,
                "vote_count": 35,
            ],
            [
                "file_path": "/fr_original_18votes.png",
                "iso_639_1": "fr",
                "width": 800,
                "height": 200,
                "aspect_ratio": 4.0,
                "vote_average": 6.0,
                "vote_count": 18,
            ],
            [
                "file_path": "/de_unrelated.png",
                "iso_639_1": "de",
                "width": 800,
                "height": 200,
                "aspect_ratio": 4.0,
                "vote_average": 5.5,
                "vote_count": 3,
            ],
        ]
        let fallbackRanked = StylizedTitleLogoService.rankTmdbFallbackLogoFilePaths(
            from: fallbackPool,
            originalLanguage: "fr",
            isAnime: false
        )
        XCTAssertEqual(
            fallbackRanked.first,
            "/en_official_35votes.png",
            "High-vote international English logo must rank first in Phase 2 fallback over 1-vote 10.0 noise"
        )
        XCTAssertTrue(fallbackRanked.contains("/fr_original_18votes.png"))
        XCTAssertEqual(
            fallbackRanked.firstIndex(of: "/en_official_35votes.png")! < fallbackRanked.firstIndex(of: "/en_noise_1vote.png")!,
            true
        )
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    func testV24ExplicitOriginalOrEnglishOcrBypassAcceptsConciseWordmarkAndRejectsSpam() throws {
        let wordmarkPng = try makeSyntheticTransparentLogoPng()

        // Concise English/original TMDB logo when Chinese title doesn't text-match Latin OCR -> accepted
        let enMismatch = LogoTitleVerificationResult(
            accepted: false,
            recognizedText: "BACKROOMS",
            matchedRatio: 0.0,
            reason: "title_mismatch"
        )
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                enMismatch,
                imageData: wordmarkPng,
                allowCalligraphyEmptyOcrBypass: false,
                allowHighConfidenceExplicitOriginalOrEnglishBypass: false
            ),
            "Without explicit Phase-2 bypass flag, title_mismatch must remain strictly rejected"
        )
        XCTAssertTrue(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                enMismatch,
                imageData: wordmarkPng,
                allowCalligraphyEmptyOcrBypass: false,
                allowHighConfidenceExplicitOriginalOrEnglishBypass: true
            ),
            "High-confidence explicit TMDB English/original wordmark must pass Phase-2 bypass"
        )

        // Watermark / festival laurel / excessive text / ocr_unavailable MUST remain strictly rejected!
        let rejectedCases: [LogoTitleVerificationResult] = [
            LogoTitleVerificationResult(accepted: false, recognizedText: "爱奇艺独播", matchedRatio: 0.0, reason: "watermark_or_spam_rejected:爱奇艺"),
            LogoTitleVerificationResult(accepted: false, recognizedText: "OFFICIAL SELECTION CANNES FESTIVAL", matchedRatio: 0.0, reason: "title_mismatch"),
            LogoTitleVerificationResult(
                accepted: false,
                recognizedText: "THIS IS WAY TOO LONG TO BE A CONCISE TITLE WORDMARK AND HAS MANY WORDS BEYOND LIMIT",
                matchedRatio: 0.0,
                reason: "title_mismatch"
            ),
            LogoTitleVerificationResult(accepted: false, recognizedText: "", matchedRatio: 0.0, reason: "ocr_unavailable"),
            LogoTitleVerificationResult(accepted: false, recognizedText: "", matchedRatio: 0.0, reason: "empty_ocr_no_text"),
        ]
        for rejected in rejectedCases {
            XCTAssertFalse(
                StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                    rejected,
                    imageData: wordmarkPng,
                    allowCalligraphyEmptyOcrBypass: false,
                    allowHighConfidenceExplicitOriginalOrEnglishBypass: true
                ),
                "Rejected case '\(rejected.recognizedText)' (\(rejected.reason)) must NEVER pass explicit English/original bypass"
            )
        }
    }
    #endif

    #if canImport(CoreGraphics) && canImport(ImageIO) && canImport(CoreText) && canImport(Vision)
    func testV24EndToEndTmdbPhase2FallbackWithoutOriginCountryAndSimplifiedOverTraditionalRegionlessZh() async throws {
        // Test A: Foreign work missing origin_country & lacking Chinese logos -> Phase 2 resolves high-vote EN logo
        let backroomsPng = try makeCoreTextWordmarkPng(
            text: "BACKROOMS",
            fontName: "HelveticaNeue-Bold",
            fontSize: 72.0,
            kern: 2.0,
            width: 640,
            height: 180
        )
        let backroomsValidation = TransparentLogoValidator.validate(imageData: backroomsPng, strict: false)
        XCTAssertTrue(
            backroomsValidation.isValid,
            "Synthetic BACKROOMS wordmark PNG must pass non-strict TransparentLogoValidator (reason: \(backroomsValidation.reason), aspect: \(backroomsValidation.trimmedAspectRatio))"
        )
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(
            apiMirror: "https://tmdb-api.v24.test",
            imageMirror: "https://tmdb-img.v24.test"
        )
        V24MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 24001,
                        "media_type": "movie",
                        "title": "后室",
                        "original_title": "Backrooms",
                        "original_language": "en",
                        // Intentionally omit origin_country to verify V24 Phase 2 is not blocked by missing origin_country
                        "release_date": "2026-05-01",
                        "popularity": 88.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/24001/images") {
                return .json([
                    "logos": [
                        [
                            "file_path": "/backrooms_en_noise.png",
                            "iso_639_1": "en",
                            "width": 640,
                            "height": 160,
                            "aspect_ratio": 4.0,
                            "vote_average": 10.0,
                            "vote_count": 1,
                        ],
                        [
                            "file_path": "/backrooms_en_popular.png",
                            "iso_639_1": "en",
                            "width": 640,
                            "height": 160,
                            "aspect_ratio": 4.0,
                            "vote_average": 6.0,
                            "vote_count": 24,
                        ],
                    ],
                ])
            }
            if url.path.hasSuffix("/backrooms_en_popular.png") {
                return .data(backroomsPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionA = makeMockSession()
        defer { sessionA.invalidateAndCancel() }
        let serviceA = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v24_phase2_en", isDirectory: true))
        defer { serviceA.clearAllCaches() }

        let resolvedEn = await serviceA.resolveLogo(
            for: CmsVideo(id: "v24_backrooms", title: "后室", year: "2026", area: "", tag: "科幻"),
            tmdbApiKey: "v24_test_key",
            isPrivate: false,
            session: sessionA
        )
        XCTAssertNotNil(resolvedEn, "Phase 2 must resolve high-vote EN logo even when origin_country is missing and CMS area is empty")
        XCTAssertTrue(
            resolvedEn?.sourceUrl.contains("/backrooms_en_popular.png") == true,
            "Phase 2 must prefer 24-vote popular EN logo over 1-vote noise outlier (got: \(resolvedEn?.sourceUrl ?? "nil"))"
        )

        // Test B: Regionless zh Traditional (higher votes) vs regionless zh Simplified -> Phase 1 buffers Traditional and selects Simplified!
        let tradInterstellarPng = try makeCoreTextWordmarkPng(
            text: "星際穿越",
            fontName: "PingFangTC-Semibold",
            fontSize: 88.0,
            kern: 12.0,
            width: 560,
            height: 180
        )
        let simpInterstellarPng = try makeCoreTextWordmarkPng(
            text: "星际穿越",
            fontName: "PingFangSC-Semibold",
            fontSize: 88.0,
            kern: 12.0,
            width: 560,
            height: 180
        )
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        V24MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad URL", statusCode: 400) }
            if url.path.contains("/3/search/multi") {
                return .json([
                    "results": [[
                        "id": 24002,
                        "media_type": "movie",
                        "title": "星际穿越",
                        "original_title": "Interstellar",
                        "original_language": "en",
                        "origin_country": ["US"],
                        "release_date": "2014-11-07",
                        "popularity": 95.0,
                    ]],
                ])
            }
            if url.path.contains("/3/movie/24002/images") {
                return .json([
                    "logos": [
                        [
                            "file_path": "/interstellar_zh_trad_regionless.png",
                            "iso_639_1": "zh",
                            "width": 560,
                            "height": 180,
                            "aspect_ratio": 3.11,
                            "vote_average": 7.5,
                            "vote_count": 20,
                        ],
                        [
                            "file_path": "/interstellar_zh_simp_regionless.png",
                            "iso_639_1": "zh",
                            "width": 560,
                            "height": 180,
                            "aspect_ratio": 3.11,
                            "vote_average": 6.8,
                            "vote_count": 12,
                        ],
                    ],
                ])
            }
            if url.path.hasSuffix("/interstellar_zh_trad_regionless.png") {
                return .data(tradInterstellarPng, statusCode: 200, contentType: "image/png")
            }
            if url.path.hasSuffix("/interstellar_zh_simp_regionless.png") {
                return .data(simpInterstellarPng, statusCode: 200, contentType: "image/png")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sessionB = makeMockSession()
        defer { sessionB.invalidateAndCancel() }
        let serviceB = StylizedTitleLogoService(cacheDirectory: tempRoot.appendingPathComponent("v24_simp_pref", isDirectory: true))
        defer { serviceB.clearAllCaches() }

        let resolvedZh = await serviceB.resolveLogo(
            for: CmsVideo(id: "v24_interstellar", title: "星际穿越", year: "2014", area: "美国", tag: "科幻"),
            tmdbApiKey: "v24_test_key",
            isPrivate: false,
            session: sessionB
        )
        XCTAssertNotNil(resolvedZh, "Phase 1 must resolve Chinese ClearLogo")
        XCTAssertTrue(
            resolvedZh?.sourceUrl.contains("/interstellar_zh_simp_regionless.png") == true,
            "Phase 1 must buffer Traditional regionless zh and pick Simplified Chinese logo (got: \(resolvedZh?.sourceUrl ?? "nil"))"
        )
    }
    #endif
}
