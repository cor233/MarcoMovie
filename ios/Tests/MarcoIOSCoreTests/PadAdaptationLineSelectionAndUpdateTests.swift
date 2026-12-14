// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Unit Tests for iPad Adaptation, Line Selection Preservation,
// TV-Style Clock Preference Defaults & Verified IPA Download Progress

import Foundation
import XCTest
@testable import MarcoIOSCore

final class PadAdaptationLineSelectionAndUpdateTests: XCTestCase {
    // MARK: - 1. PlaybackLineSelectionResolver (Zero Snap-Back Across Devices)

    func testExplicitUserLineSelectionOverridesWatchHistoryPreferredLineAndUnloggedTier() {
        let lines = [
            CmsLine(id: "line_direct", name: "直链高速", episodes: [CmsEpisode(name: "第1集", url: "https://stream.marco.invalid/1.m3u8")]),
            CmsLine(id: "line_quark", name: "夸克原画", episodes: [CmsEpisode(name: "第1集", url: "mmquark://share?shareUrl=https://pan.quark.cn.invalid/s/abc123")]),
            CmsLine(id: "line_115", name: "115网盘", episodes: [CmsEpisode(name: "第1集", url: "mm115://share?shareUrl=https://115cdn.com.invalid/s/xyz999")]),
        ]

        // User explicitly tapped unlogged 115网盘 (index 2) while watch history points to 直链高速 and preferredLine is 夸克原画.
        let snapshot = SelectedLineSnapshot.capture(from: lines, index: 2)
        let resolved = PlaybackLineSelectionResolver.resolveLineIndex(
            in: lines,
            currentIndex: 2,
            userExplicitlySelected: true,
            explicitSnapshot: snapshot,
            preferredInitialSnapshot: nil,
            historyLineId: "line_direct",
            historyLineName: "直链高速",
            preferredLineKeyword: "夸克原画",
            loggedInDrives: ["quark"]
        )
        XCTAssertEqual(resolved, 2, "Explicitly tapped line must NEVER snap back to watch history, preferredLine, or logged-in line 0")
        XCTAssertFalse(
            PlaybackLineSelectionResolver.shouldAutoFailoverOnPlaybackError(userExplicitlySelectedLine: true),
            "Explicitly selected line must NOT trigger automatic silent failover back to line 0 on error"
        )
        XCTAssertTrue(
            PlaybackLineSelectionResolver.shouldAutoFailoverOnPlaybackError(userExplicitlySelectedLine: false),
            "Automatic initial launch may still fail over cleanly if default line fails"
        )
    }

    func testStage1ToStage2ExpansionAndResortingPreservesUserSelectedLine() {
        // Stage 1 placeholder lines before share expansion
        let stage1Lines = [
            CmsLine(id: "quark_raw", name: "夸克", episodes: [CmsEpisode(name: "展开中", url: "https://pan.quark.cn.invalid/s/aaa111")]),
            CmsLine(id: "115_raw", name: "115网盘", episodes: [CmsEpisode(name: "展开中", url: "https://115cdn.com.invalid/s/bbb222")]),
        ]
        let userTapSnap = SelectedLineSnapshot.capture(from: stage1Lines, index: 1)

        // Stage 2 expands IDs to `<rawId>|<canonicalUrl>`, appends numeric suffixes, and re-sorts logged-in drives to front.
        let stage2SortedLines = [
            CmsLine(id: "quark_raw|https://pan.quark.cn.invalid/s/aaa111", name: "夸克 1", episodes: [CmsEpisode(name: "第1集", url: "mmquark://file/1")]),
            CmsLine(id: "quark_raw|https://pan.quark.cn.invalid/s/ccc333", name: "夸克 2", episodes: [CmsEpisode(name: "第1集", url: "mmquark://file/2")]),
            CmsLine(id: "115_raw|https://115cdn.com.invalid/s/bbb222", name: "115网盘 1", episodes: [CmsEpisode(name: "第1集", url: "mm115://file/3")]),
        ]

        let resolved = PlaybackLineSelectionResolver.resolveLineIndex(
            in: stage2SortedLines,
            currentIndex: 1,
            userExplicitlySelected: true,
            explicitSnapshot: userTapSnap,
            preferredInitialSnapshot: userTapSnap,
            historyLineId: nil,
            historyLineName: nil,
            preferredLineKeyword: nil,
            loggedInDrives: ["quark"]
        )
        XCTAssertEqual(resolved, 2, "Stage 2 expanded/renamed line (`115_raw|...`, `115网盘 1`) must remain selected instead of snapping back to index 0")
    }

    func testNormalizedBaseLineNameStripsExpansionSuffixes() {
        XCTAssertEqual(PlaybackLineSelectionResolver.normalizedBaseLineName("夸克 1"), "夸克")
        XCTAssertEqual(PlaybackLineSelectionResolver.normalizedBaseLineName("115网盘#2"), "115网盘")
        XCTAssertEqual(PlaybackLineSelectionResolver.normalizedBaseLineName("百度网盘（3）"), "百度网盘")
        XCTAssertEqual(PlaybackLineSelectionResolver.normalizedBaseLineName("直链高清"), "直链高清")
    }

    // MARK: - 2. iPad Portrait Single-Row Top Bar Alignment Math

    func testPadHeaderAlignedTopOffsetCentersLogoDockAndRightPillsExactly() {
        let clearance = 24.0
        let dockTop = DuoPostureLayoutMath.padTopCapsuleMinY(statusBarClearance: clearance) // 32.0
        let dockHeight = 46.0
        let dockCenterY = dockTop + dockHeight * 0.5 // 55.0

        let compactLogoTop = DuoPostureLayoutMath.padHeaderAlignedTopOffset(
            dockTop: dockTop,
            dockHeight: dockHeight,
            itemHeight: 36.0
        )
        let standardLogoTop = DuoPostureLayoutMath.padHeaderAlignedTopOffset(
            dockTop: dockTop,
            dockHeight: dockHeight,
            itemHeight: 40.0
        )
        let pillsTop = DuoPostureLayoutMath.padHeaderAlignedTopOffset(
            dockTop: dockTop,
            dockHeight: dockHeight,
            itemHeight: 34.0
        )

        XCTAssertEqual(compactLogoTop + 18.0, dockCenterY, accuracy: 0.5)
        XCTAssertEqual(standardLogoTop + 20.0, dockCenterY, accuracy: 0.5)
        XCTAssertEqual(pillsTop + 17.0, dockCenterY, accuracy: 0.5)
    }

    // MARK: - 3. iPad Curated Sections Full-Row Adaptive Sizing

    func testPadCuratedThreeCardSectionsFillFullSingleRowInPortraitAndLandscape() {
        for usableW in [772.0, 1124.0] {
            let studio = DuoPostureLayoutMath.padEditorialOrStudioMetrics(usableWidth: usableW, itemCount: 3)
            XCTAssertEqual(studio.columns, 3, "3-card studio gallery must fill 1 single row at width \(usableW)")
            XCTAssertFalse(studio.isHorizontalScroll)
            let studioSpan = Double(studio.columns) * studio.cardWidth + Double(studio.columns - 1) * studio.interItemSpacing
            XCTAssertLessThanOrEqual(usableW - studioSpan, Double(studio.columns), "3 cards must fill ~100% of usable row width")

            let mosaic = DuoPostureLayoutMath.padMosaicMetrics(usableWidth: usableW, itemCount: 3)
            XCTAssertEqual(mosaic.columns, 3, "3-card poster mosaic must fill 1 single row at width \(usableW)")
            let mosaicSpan = Double(mosaic.columns) * mosaic.cardWidth + Double(mosaic.columns - 1) * mosaic.interItemSpacing
            XCTAssertLessThanOrEqual(usableW - mosaicSpan, Double(mosaic.columns))
        }

        // 4-card Editorial Picks: 4-col single row in Landscape, 2x2 grid in Portrait
        let edLand = DuoPostureLayoutMath.padEditorialOrStudioMetrics(usableWidth: 1124.0, itemCount: 4)
        XCTAssertEqual(edLand.columns, 4)
        let edPort = DuoPostureLayoutMath.padEditorialOrStudioMetrics(usableWidth: 772.0, itemCount: 4)
        XCTAssertEqual(edPort.columns, 2)

        // 6-card Mood Capsules: 6-col single row in Landscape, 3x2 grid in Portrait
        let moodLand = DuoPostureLayoutMath.padMoodCapsuleMetrics(usableWidth: 1124.0, itemCount: 6)
        XCTAssertEqual(moodLand.columns, 6)
        let moodPort = DuoPostureLayoutMath.padMoodCapsuleMetrics(usableWidth: 772.0, itemCount: 6)
        XCTAssertEqual(moodPort.columns, 3)

        // Hot Stream: horizontal single row (TOP 1, 2, 3...)
        let hotLand = DuoPostureLayoutMath.padHotStreamMetrics(usableWidth: 1124.0, isLandscape: true)
        XCTAssertTrue(hotLand.isHorizontalScroll)
        XCTAssertGreaterThanOrEqual(hotLand.columns, 5)
    }

    // MARK: - 4. iPad Detail Tailored Landscape & Portrait Metrics

    func testPadDetailHeroControlDeckAndEpisodeGridMetrics() {
        let landHero = DuoPostureLayoutMath.padDetailHeroHeight(containerWidth: 1180.0, containerHeight: 820.0, isLandscape: true)
        XCTAssertGreaterThanOrEqual(landHero, 370.0)
        XCTAssertLessThanOrEqual(landHero, 450.0)

        let portHero = DuoPostureLayoutMath.padDetailHeroHeight(containerWidth: 820.0, containerHeight: 1180.0, isLandscape: false)
        XCTAssertGreaterThanOrEqual(portHero, 390.0)
        XCTAssertLessThanOrEqual(portHero, 490.0)

        XCTAssertTrue(DuoPostureLayoutMath.padDetailUsesHorizontalControlDeck(containerWidth: 820.0, isPad: true))
        XCTAssertTrue(DuoPostureLayoutMath.padDetailUsesHorizontalControlDeck(containerWidth: 1180.0, isPad: true))
        XCTAssertFalse(DuoPostureLayoutMath.padDetailUsesHorizontalControlDeck(containerWidth: 430.0, isPad: false))

        // Multi-episode series: 4 cols Landscape, 3 cols Portrait, exact 16:9 still height
        let landEps = DuoPostureLayoutMath.padDetailEpisodeMetrics(usableWidth: 1124.0, isLandscape: true, episodeCount: 16)
        XCTAssertEqual(landEps.columns, 4)
        XCTAssertFalse(landEps.isSingleMovieCard)
        XCTAssertEqual(landEps.stillHeight, (landEps.cardWidth * 9.0 / 16.0).rounded(), accuracy: 0.5)

        let portEps = DuoPostureLayoutMath.padDetailEpisodeMetrics(usableWidth: 772.0, isLandscape: false, episodeCount: 16)
        XCTAssertEqual(portEps.columns, 3)
        XCTAssertFalse(portEps.isSingleMovieCard)

        // Single-episode movie: sleek horizontal cinema card
        let singleMovie = DuoPostureLayoutMath.padDetailEpisodeMetrics(usableWidth: 1124.0, isLandscape: true, episodeCount: 1)
        XCTAssertTrue(singleMovie.isSingleMovieCard)
        XCTAssertEqual(singleMovie.columns, 1)
        XCTAssertEqual(singleMovie.cardHeight, 128.0, accuracy: 0.5)
        XCTAssertLessThanOrEqual(singleMovie.cardWidth, 680.0)
    }

    // MARK: - 5. AppUpdateService Download Progress & TV-Style Clock Preference Default

    func testUpdateDownloadProgressAndTrollStoreLocalFileUrl() throws {
        let pMid = UpdateDownloadProgress(bytesWritten: 25_000_000, totalBytesExpected: 50_000_000)
        XCTAssertEqual(pMid.fractionCompleted ?? -1.0, 0.5, accuracy: 1e-6)
        let pUnknown = UpdateDownloadProgress(bytesWritten: 1024, totalBytesExpected: -1)
        XCTAssertNil(pUnknown.fractionCompleted)

        let localIpa = URL(fileURLWithPath: "/tmp/MarcoMovie-0.8.12-ios-unsigned.ipa")
        let trollLocal = try AppUpdateService.trollStoreInstallUrl(for: localIpa)
        XCTAssertTrue(trollLocal.absoluteString.hasPrefix("apple-magnifier://install?url="))
        XCTAssertTrue(AppUpdateService.officialDownloadPageUrl.hasPrefix("https://marcotv.wlj9919.top/movie"))
    }

    func testPlayerAlwaysShowClockDefaultsToTrueAndPreservesExplicitFalse() throws {
        let fresh = PlaybackPreferences()
        XCTAssertTrue(fresh.playerAlwaysShowClock, "TV-style playback time & current clock overlay should default to enabled")

        let decodedEmpty = try JSONDecoder().decode(PlaybackPreferences.self, from: Data("{}".utf8))
        XCTAssertTrue(decodedEmpty.playerAlwaysShowClock)

        var disabled = PlaybackPreferences()
        disabled.playerAlwaysShowClock = false
        let encoded = try JSONEncoder().encode(disabled)
        let decodedDisabled = try JSONDecoder().decode(PlaybackPreferences.self, from: encoded)
        XCTAssertFalse(decodedDisabled.playerAlwaysShowClock, "Explicit user opt-out must round-trip cleanly")
    }
}
