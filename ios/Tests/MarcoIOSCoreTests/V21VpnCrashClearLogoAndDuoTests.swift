// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V21 (0.8.2 / 109) Regression Suite:
// 1. VPN Switch Crash Prevention (QuickJS VM preservation, timer/interrupt safe close, main-thread path notification, graceful session invalidation, single-flight runtime reset)
// 2. Drama ClearLogo Hit-Rate & Book Cover Artwork Filter (decoupled TMDB budgets, w500-first, 25s missCache + transient failure exclusion, season stripping, calligraphy subset tolerance, Tencent 2-hop, Youku titleImg, book-cover filter)
// 3. Smoked Liquid Glass Default Dark Polarity (PlaybackPreferences default .dark)
// 4. iPhone Duo Native Full-Pipeline Posture Math (.duoInnerLandscape right vertical dock, .duoInnerPortrait bottom dock, top-row status alignment & avoidance, dual-cabin only on isDuoBook)

import Foundation
import XCTest
@testable import MarcoIOSCore

#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

private final class V21LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    var value: T {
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
}

final class V21VpnCrashClearLogoAndDuoTests: XCTestCase {

    // MARK: - 1. VPN Switch Crash Root-Cause Prevention

    func testV21QuickJSBridgeCancelInFlightPreservesLiveVmRotatesSessionsAndClosesSafelyAfterTimers() throws {
        let bridge = try QuickJSBridge()
        let sessionBefore = bridge.defaultSessionIdentityForTesting
        XCTAssertNotNil(sessionBefore)

        // Schedule timers inside JS, then simulate a VPN transition cancelling in-flight ops & rotating URLSessions
        // WITHOUT tearing down the active QuickJS runtime.
        let armed = try bridge.evaluate(
            """
            globalThis.__v21_fired = 0;
            setTimeout(function() { globalThis.__v21_fired += 1; }, 5000);
            setTimeout(function() { globalThis.__v21_fired += 10; }, 8000);
            "armed";
            """,
            filename: "v21_timer_probe.js"
        )
        XCTAssertEqual(armed, "armed")

        bridge.cancelInFlightOperationsAndRotateSessions()

        let sessionAfter = bridge.defaultSessionIdentityForTesting
        XCTAssertNotNil(sessionAfter)
        XCTAssertNotEqual(sessionBefore, sessionAfter, "VPN transition must rotate QuickJSBridge URLSession pool")

        // The live VM must STILL be usable after VPN transition without re-instantiation!
        let evalAfterVpn = try bridge.evaluate("1 + 41", filename: "v21_post_vpn.js")
        XCTAssertEqual(evalAfterVpn, "42", "Active QuickJS VM must stay healthy across VPN transitions")

        // Repeated close() with residual closures/timers must never crash or assert in JS_FreeRuntime
        bridge.close()
        bridge.close()
    }

    func testV21NetworkPathTransitionCoordinatorPostsNotificationStrictlyOnMainThread() {
        let coordinator = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        coordinator.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0"]
            )
        )

        let delivered = expectation(description: "Network transition delivered on main thread")
        let deliveredOnMain = V21LockedBox(false)
        let observer = NotificationCenter.default.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: coordinator,
            queue: nil
        ) { _ in
            deliveredOnMain.value = Thread.isMainThread
            delivered.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Trigger VPN toggle from a background queue
        DispatchQueue.global(qos: .userInitiated).async {
            coordinator.simulateTransitionForTesting(
                to: NetworkEnvironmentSnapshot(
                    isSatisfied: true,
                    activeTunnelInterfaces: ["utun4"],
                    primaryInterfaceNames: ["en0"]
                ),
                trigger: "v21_vpn_toggle_test"
            )
        }

        wait(for: [delivered], timeout: 3.0)
        XCTAssertTrue(
            deliveredOnMain.value,
            ".marcoNetworkEnvironmentDidChange MUST be posted on DispatchQueue.main so @MainActor UIKit controllers never crash"
        )
    }

    func testV21UrlSessionGracefulInvalidationCancelsInFlightTasksWithoutCrashing() {
        let cfg = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: cfg)
        let task = session.dataTask(with: URL(string: "https://127.0.0.1:1/v21-cancel-probe")!)
        task.resume()
        session.marcoCancelTasksAndGracefullyInvalidate(delaySeconds: 0.05)

        let done = expectation(description: "Graceful invalidation settles")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            done.fulfill()
        }
        wait(for: [done], timeout: 2.0)
    }

    func testV21PythonAndCatpawRuntimeHostResetSingleFlightCoalescing() async {
        let pythonHost = PythonSourceHost()
        let catpawHost = CatpawSourceHost()

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask { await pythonHost.resetNetworkPools() }
                group.addTask { await catpawHost.resetNetworkPools() }
            }
        }
    }

    // MARK: - 2. Drama ClearLogo Hit-Rate & Book Cover Artwork Filter

    func testV21TmdbClearLogoBudgetConstantsAndLanguageExpansion() {
        XCTAssertEqual(TmdbNetworkCoordinator.sharedIncludeImageLanguage, "zh,cn,tw,hk,null,en,ja,ko")
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoMetadataTimeoutSeconds, 6.0, accuracy: 1e-6)
        XCTAssertEqual(TmdbNetworkCoordinator.clearLogoImageDownloadTimeoutSeconds, 6.0, accuracy: 1e-6)
        XCTAssertEqual(StylizedTitleLogoService.missCacheTtlSeconds, 25.0, accuracy: 1e-6)
    }

    func testV21DeriveSeasonStrippedRootTitleForChineseAndForeignDramas() {
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "庆余年 第二季"), "庆余年")
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "唐朝诡事录之西行 第2季"), "唐朝诡事录之西行")
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "Stranger Things Season 4"), "Stranger Things")
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "Severance S02"), "Severance")
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "Dune Part 2"), "Dune")
        XCTAssertEqual(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "大奉打更人 第1部"), "大奉打更人")
        XCTAssertNil(StylizedTitleLogoService.deriveSeasonStrippedRootTitle(from: "漫长的季节"))
    }

    func testV21CalligraphySubsetZeroConflictToleranceAndConflictRejection() {
        // Partial calligraphy subset with zero conflicting characters -> ACCEPT
        XCTAssertTrue(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "繁花",
                targetTitle: "繁花"
            )
        )
        XCTAssertTrue(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "庆余",
                targetTitle: "庆余年"
            )
        )
        XCTAssertTrue(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "唐诡",
                targetTitle: "唐朝诡事录"
            )
        )
        // Korean Hangul original title matching
        XCTAssertTrue(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "오징어",
                targetTitle: "鱿鱼游戏",
                originalTitle: "오징어 게임"
            )
        )
        // Conflicting foreign character -> REJECT
        XCTAssertFalse(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "三体",
                targetTitle: "庆余年"
            )
        )
        XCTAssertFalse(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "庆余年 戛纳电影节",
                targetTitle: "庆余年"
            )
        )
        // Single-character OCR noise on multi-char title -> REJECT (< 2 chars)
        XCTAssertFalse(
            LogoTitleContentVerifier.isSubsetZeroConflictCalligraphyMatch(
                recognizedText: "庆",
                targetTitle: "庆余年"
            )
        )
    }

    func testV21TencentTwoHopCoverExtractionAndYoukuOfficialTitleImgParser() {
        let tencentSearchHtml = """
        <html><body>
        <div class="result_item">
          <a href="//v.qq.com/x/cover/mzc00200xyz1234.html" title="庆余年">庆余年 第一季</a>
          <a href="https://v.qq.com/x/cover/unrelated999999.html" title="三体">三体</a>
        </div>
        </body></html>
        """
        let coverUrls = StylizedTitleLogoService.extractTencentCoverPageUrls(
            html: tencentSearchHtml,
            targetTitle: "庆余年"
        )
        XCTAssertEqual(coverUrls.first, "https://v.qq.com/x/cover/mzc00200xyz1234.html")
        XCTAssertFalse(coverUrls.contains(where: { $0.contains("unrelated999999") }))

        let youkuHtml = """
        <script>
        window.__INITIAL_DATA__ = {
          "title": "藏海传",
          "showName": "藏海传",
          "titleImg": "https:\\/\\/cdn.ykimg.test\\/05840000668899AABBCCDD.png"
        };
        </script>
        """
        let youkuLogos = StylizedTitleLogoService.parseYoukuOfficialLogoUrls(
            html: youkuHtml,
            targetTitle: "藏海传"
        )
        XCTAssertEqual(youkuLogos, ["https://cdn.ykimg.test/05840000668899AABBCCDD.png"])
    }

    func testV21BookCoverArtworkFilterBlocksBookCoversAcrossSourcesAndAllowsFilmDramaPosters() {
        // Keyword markers
        XCTAssertTrue(BookCoverArtworkFilter.containsBookCoverMarker(in: "大奉打更人 人民文学出版社 精装小说"))
        XCTAssertTrue(BookCoverArtworkFilter.containsBookCoverMarker(in: "三体 青少版 文库 原著"))
        XCTAssertTrue(BookCoverArtworkFilter.containsBookCoverMarker(in: "世界名著 ISBN 978-7-5366-9293-0"))
        XCTAssertFalse(BookCoverArtworkFilter.containsBookCoverMarker(in: "三体 2023 科幻电视剧 高清无字海报"))

        // OCR markers
        XCTAssertTrue(BookCoverArtworkFilter.containsBookCoverOcrMarker(in: "人民文学出版社 青少版"))
        XCTAssertTrue(BookCoverArtworkFilter.containsBookCoverOcrMarker(in: "ISBN 9787536692930"))
        XCTAssertFalse(BookCoverArtworkFilter.containsBookCoverOcrMarker(in: "庆余年 第二季 5月16日开播"))

        // URLs
        var bookComps = URLComponents()
        bookComps.scheme = "https"
        bookComps.host = "book.douban.com"
        bookComps.path = "/subject/2567698/"
        let bookUrl = bookComps.url?.absoluteString ?? ""
        XCTAssertTrue(BookCoverArtworkFilter.isBookCoverUrl(bookUrl))
        XCTAssertTrue(BookCoverArtworkFilter.isBookCoverUrl("https://img1.doubanio.com/view/subject/l/public/s2768378.jpg"))
        XCTAssertFalse(BookCoverArtworkFilter.isBookCoverUrl("https://img1.doubanio.com/view/photo/l/public/p2901234567.jpg"))

        // Baidu Baike disambiguation: book lemma vs TV drama lemma
        let bookBaikeHtml = """
        <html><head><title>三体（刘慈欣创作的长篇科幻小说）_百度百科</title></head>
        <body><dt>出版社</dt><dd>重庆出版社</dd><dt>ISBN</dt><dd>9787536692930</dd><dt>页数</dt><dd>302页</dd></body></html>
        """
        XCTAssertTrue(
            BookCoverArtworkFilter.isLikelyBaiduBaikeBookPage(
                pageTitle: "三体（刘慈欣创作的长篇科幻小说）_百度百科",
                htmlPrefix: bookBaikeHtml
            )
        )

        let dramaBaikeHtml = """
        <html><head><title>三体（2023年杨磊执导的电视剧）_百度百科</title></head>
        <body><dt>导演</dt><dd>杨磊</dd><dt>主演</dt><dd>张鲁一、于和伟</dd><dt>集数</dt><dd>30集</dd></body></html>
        """
        XCTAssertFalse(
            BookCoverArtworkFilter.isLikelyBaiduBaikeBookPage(
                pageTitle: "三体（2023年杨磊执导的电视剧）_百度百科",
                htmlPrefix: dramaBaikeHtml
            )
        )

        // Douban Rexxar / Suggest item filtering
        XCTAssertTrue(
            BookCoverArtworkFilter.isBlockedDoubanItem(
                targetType: "book",
                itemUrl: bookUrl,
                coverUrl: "https://img1.doubanio.com/view/subject/l/public/s2768378.jpg",
                title: "三体",
                subtitle: "刘慈欣 / 重庆出版社"
            )
        )
        XCTAssertFalse(
            BookCoverArtworkFilter.isBlockedDoubanItem(
                targetType: "tv",
                itemUrl: "https://movie.douban.com/subject/26647087/",
                coverUrl: "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p2886495023.jpg",
                title: "三体",
                subtitle: "2023 / 中国大陆 / 科幻"
            )
        )
    }

    // MARK: - 3. Smoked Liquid Glass Default Dark Polarity

    func testV21PlaybackPreferencesDefaultsToFixedDarkCinemaTheme() throws {
        let fresh = PlaybackPreferences()
        XCTAssertEqual(fresh.appThemeMode, .dark, "V21 first-install PlaybackPreferences must default to .dark")

        // Legacy JSON missing appThemeMode must also decode to .dark
        let decoded = try JSONDecoder().decode(PlaybackPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded.appThemeMode, .dark)
    }

    // MARK: - 4. iPhone Duo Native Posture Layout Math Matrix

    func testV21DuoPostureMatrixTopRowAvoidanceAndVerticalDockCentering() {
        let cameraRect = DuoLayoutRect(x: 696.0, y: 12.0, width: 112.0, height: 28.0)
        let innerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 820.0,
            boundsHeight: 740.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 32.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 0.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: cameraRect),
            ]
        )

        XCTAssertEqual(innerLandscape.posture, .duoInnerLandscape)
        XCTAssertTrue(innerLandscape.usesVerticalSideDock)
        XCTAssertFalse(innerLandscape.usesBottomFloatingDock)
        XCTAssertFalse(innerLandscape.usesTopGlassCapsuleNav)
        XCTAssertFalse(innerLandscape.isDuoUnfoldedDualCabin)
        XCTAssertEqual(innerLandscape.verticalSideDockRect.width, 56.0, accuracy: 1e-6)
        XCTAssertGreaterThan(innerLandscape.verticalSideDockRect.minY, cameraRect.maxY)

        // Trailing avoidance honors topRightCameraReservedRect (+10pt safety margin)
        let avoidanceWithCamera = DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: innerLandscape)
        XCTAssertGreaterThanOrEqual(avoidanceWithCamera, (820.0 - cameraRect.minX) + 10.0 - 1e-6)

        // Row-1 physical top aligns horizontally level with V24 Inner Landscape status/camera axis (centerY = 48.0pt)
        let row1Top = DuoPostureLayoutMath.duoTopRowPhysicalTop(
            for: innerLandscape,
            safeAreaTop: 32.0,
            controlHeight: 40.0
        )
        XCTAssertEqual(row1Top + 20.0, 48.0, accuracy: 1.0)

        // Flat unfolded Duo Inner Portrait: bottom dock (maxWidth 430pt), no top capsule, no vertical dock, V26 116pt camera-hugging right avoidance
        let innerPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 32.0,
            safeAreaBottom: 20.0
        )
        XCTAssertEqual(innerPortrait.posture, .duoInnerPortrait)
        XCTAssertTrue(innerPortrait.usesBottomFloatingDock)
        XCTAssertFalse(innerPortrait.usesVerticalSideDock)
        XCTAssertFalse(innerPortrait.usesTopGlassCapsuleNav)
        XCTAssertFalse(innerPortrait.isDuoUnfoldedDualCabin)
        let defaultAvoidance = DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: innerPortrait)
        XCTAssertEqual(defaultAvoidance, 116.0, accuracy: 1e-6)

        // Physical half-folded Book retains dual-cabin split AND right 84pt vertical side dock
        let bookFolded = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 951.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0,
            simulatedOverride: .duoBookFolded
        )
        XCTAssertTrue(bookFolded.isDuoBook)
        XCTAssertTrue(bookFolded.isDuoUnfoldedDualCabin)
        XCTAssertFalse(bookFolded.usesTopGlassCapsuleNav)
        XCTAssertTrue(bookFolded.usesVerticalSideDock)
    }
}
