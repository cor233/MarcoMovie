// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — iPhone Duo & iPad Form-Factor Posture Geometry Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

final class DuoPostureLayoutMathTests: XCTestCase {

    // MARK: - DuoLayoutRect Primitives

    func testDuoLayoutRectGeometryAndIntersection() {
        let a = DuoLayoutRect(x: 10.0, y: 20.0, width: 100.0, height: 50.0)
        XCTAssertEqual(a.minX, 10.0, accuracy: 1e-6)
        XCTAssertEqual(a.maxX, 110.0, accuracy: 1e-6)
        XCTAssertEqual(a.minY, 20.0, accuracy: 1e-6)
        XCTAssertEqual(a.maxY, 70.0, accuracy: 1e-6)
        XCTAssertEqual(a.midX, 60.0, accuracy: 1e-6)
        XCTAssertEqual(a.midY, 45.0, accuracy: 1e-6)
        XCTAssertFalse(a.isEmpty)

        XCTAssertTrue(DuoLayoutRect.zero.isEmpty)
        XCTAssertFalse(a.intersects(.zero))

        // Strictly overlapping rect intersects.
        let overlapping = DuoLayoutRect(x: 90.0, y: 40.0, width: 40.0, height: 40.0)
        XCTAssertTrue(a.intersects(overlapping))
        XCTAssertTrue(overlapping.intersects(a))

        // Adjacent touching edge does NOT intersect.
        let adjacentRight = DuoLayoutRect(x: 110.0, y: 20.0, width: 50.0, height: 50.0)
        XCTAssertFalse(a.intersects(adjacentRight))
        XCTAssertFalse(adjacentRight.intersects(a))

        let adjacentBottom = DuoLayoutRect(x: 10.0, y: 70.0, width: 100.0, height: 30.0)
        XCTAssertFalse(a.intersects(adjacentBottom))
    }

    // MARK: - Compact Phone & Folded Duo Override

    func testCompactPhoneStandardPortraitLandscapeAndFoldedOverride() {
        // 1. Standard iPhone portrait (iPhone 15/16 Pro)
        let portrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 393.0,
            boundsHeight: 852.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 59.0,
            safeAreaBottom: 34.0
        )
        XCTAssertEqual(portrait.posture, .compactPhone)
        XCTAssertEqual(portrait.partialFoldMode, .none)
        XCTAssertEqual(portrait.verticalBarEdge, .none)
        XCTAssertEqual(portrait.hingeOcclusionRect, .zero)
        XCTAssertEqual(portrait.horizontalContentMargin, 16.0, accuracy: 1e-6)
        XCTAssertEqual(portrait.duoGridColumnsPerPane, 0)
        XCTAssertEqual(portrait.evenGridColumns, 0)
        XCTAssertTrue(portrait.usesBottomFloatingDock)
        XCTAssertFalse(portrait.usesVerticalSideDock)
        XCTAssertFalse(portrait.usesTopGlassCapsuleNav)
        XCTAssertFalse(portrait.isPad)
        XCTAssertFalse(portrait.isDuoBook)
        XCTAssertFalse(portrait.isDuoTabletop)
        XCTAssertFalse(portrait.hasVerticalHinge)
        XCTAssertFalse(portrait.hasHorizontalCrease)

        // 2. iPhone Pro Max landscape (regular horizontal, compact vertical)
        let proMaxLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 932.0,
            boundsHeight: 430.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 21.0
        )
        XCTAssertEqual(proMaxLandscape.posture, .compactPhone)
        XCTAssertEqual(proMaxLandscape.hingeOcclusionRect, .zero)
        XCTAssertEqual(proMaxLandscape.horizontalContentMargin, 16.0, accuracy: 1e-6)
        XCTAssertTrue(proMaxLandscape.usesBottomFloatingDock)
        XCTAssertFalse(proMaxLandscape.usesVerticalSideDock)
        XCTAssertFalse(proMaxLandscape.usesTopGlassCapsuleNav)

        // 3. Explicit legacy -MarcoSimPosture iphoneDuoFolded forces compactPhone even on large unfolded bounds
        let folded = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 760.0,
            boundsHeight: 820.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: 20.0,
            simulatedOverride: .iphoneDuoFolded
        )
        XCTAssertEqual(folded.posture, .compactPhone)
        XCTAssertEqual(folded.hingeOcclusionRect, .zero)
        XCTAssertEqual(folded.horizontalContentMargin, 16.0, accuracy: 1e-6)
        XCTAssertEqual(folded.duoGridColumnsPerPane, 0)
        XCTAssertTrue(folded.usesBottomFloatingDock)
        XCTAssertFalse(folded.usesVerticalSideDock)
        XCTAssertFalse(folded.usesTopGlassCapsuleNav)

        // 4. verticalCompact iPhone landscape must never misclassify as unfolded Duo
        let compactVerticalPhone = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 804.0,
            boundsHeight: 600.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 21.0
        )
        XCTAssertEqual(compactVerticalPhone.posture, .compactPhone)
        XCTAssertEqual(compactVerticalPhone.hingeOcclusionRect, .zero)
        XCTAssertFalse(compactVerticalPhone.usesVerticalSideDock)
    }

    // MARK: - iPhone Duo Partially Folded Book (Left-Right Dual Vertical Hinge)

    func testDuoBookDualVerticalPartiallyFoldedAndLegacyOverride() {
        let cases: [(Double, Double, MarcoSimulatedPostureOverride)] = [
            (951.0, 678.0, .duoBookFolded),
            (820.0, 678.0, .duoBookFolded),
            (951.0, 678.0, .iphoneDuoBook),
            (393.0, 852.0, .iphoneDuoBook),
        ]

        for (width, height, overrideMode) in cases {
            let metrics = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: width,
                boundsHeight: height,
                isPadIdiom: false,
                horizontalRegular: width >= 600.0,
                verticalCompact: false,
                safeAreaTop: 44.0,
                safeAreaBottom: 20.0,
                safeAreaRight: 84.0,
                simulatedOverride: overrideMode
            )

            XCTAssertEqual(metrics.posture, .duoPartiallyFolded)
            XCTAssertEqual(metrics.partialFoldMode, .bookVertical)
            XCTAssertEqual(metrics.verticalBarEdge, .trailing)
            XCTAssertTrue(metrics.isDuoPartiallyFolded)
            XCTAssertTrue(metrics.isDuoBook)
            XCTAssertTrue(metrics.isDuoUnfoldedDualCabin)
            XCTAssertTrue(metrics.hasVerticalHinge)
            XCTAssertFalse(metrics.hasHorizontalCrease)
            XCTAssertFalse(metrics.isPad)
            XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
            XCTAssertFalse(metrics.usesBottomFloatingDock)
            XCTAssertTrue(metrics.usesVerticalSideDock)
            XCTAssertEqual(metrics.horizontalContentMargin, 20.0, accuracy: 1e-6)
            XCTAssertEqual(metrics.duoGridColumnsPerPane, 2)
            XCTAssertEqual(metrics.evenGridColumns, 4)

            // 40pt center vertical hinge centered at bounds.midX
            XCTAssertGreaterThanOrEqual(metrics.hingeOcclusionRect.width, DuoPostureLayoutMath.defaultBookFoldedHingeWidth)
            XCTAssertEqual(metrics.hingeOcclusionRect.height, height, accuracy: 1e-6)
            XCTAssertEqual(metrics.hingeOcclusionRect.midX, metrics.bounds.midX, accuracy: 1e-6)

            // Panes strictly flush against the hinge with zero overlap; trailing pane clears right 84pt dock band
            XCTAssertEqual(metrics.leadingPaneRect.minX, 0.0, accuracy: 1e-6)
            XCTAssertEqual(metrics.leadingPaneRect.maxX, metrics.hingeOcclusionRect.minX, accuracy: 1e-6)
            XCTAssertEqual(metrics.trailingPaneRect.minX, metrics.hingeOcclusionRect.maxX, accuracy: 1e-6)
            XCTAssertEqual(metrics.trailingPaneRect.maxX, max(metrics.hingeOcclusionRect.maxX, width - 84.0), accuracy: 1e-6)
            XCTAssertEqual(metrics.detailTrailingPaneRect.minX, metrics.hingeOcclusionRect.maxX, accuracy: 1e-6)
            XCTAssertEqual(metrics.detailTrailingPaneRect.maxX, max(metrics.hingeOcclusionRect.maxX, width - 24.0), accuracy: 1e-6)
            XCTAssertFalse(metrics.leadingPaneRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertFalse(metrics.trailingPaneRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertFalse(metrics.leadingPaneRect.intersects(metrics.trailingPaneRect))
            XCTAssertFalse(metrics.trailingPaneRect.intersects(metrics.verticalSideDockRect))
            XCTAssertEqual(metrics.topNavAnchorRect, .zero)

            // Single-pane modal strictly inside trailingPaneRect and NEVER crosses hinge or vertical dock
            XCTAssertGreaterThanOrEqual(metrics.singlePaneModalRect.minX, metrics.hingeOcclusionRect.maxX)
            XCTAssertLessThanOrEqual(metrics.singlePaneModalRect.maxX, metrics.trailingPaneRect.maxX)
            XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.verticalSideDockRect))
            XCTAssertGreaterThan(metrics.singlePaneModalRect.width, 0.0)
            XCTAssertGreaterThan(metrics.singlePaneModalRect.height, 0.0)

            // Dual-pane grid column math inside leading & trailing panes
            let spacing = 12.0
            let leadingColW = DuoPostureLayoutMath.splitDualGridColumnWidth(
                paneWidth: metrics.leadingPaneRect.width,
                outerMargin: metrics.horizontalContentMargin,
                interItemSpacing: spacing,
                columnsPerPane: metrics.duoGridColumnsPerPane
            )
            let trailingColW = DuoPostureLayoutMath.splitDualGridColumnWidth(
                paneWidth: metrics.trailingPaneRect.width,
                outerMargin: metrics.horizontalContentMargin,
                interItemSpacing: spacing,
                columnsPerPane: metrics.duoGridColumnsPerPane
            )
            XCTAssertGreaterThan(leadingColW, 0.0)
            XCTAssertGreaterThan(trailingColW, 0.0)
            let reconstructedPaneW = leadingColW * 2.0 + spacing + metrics.horizontalContentMargin * 2.0
            XCTAssertEqual(reconstructedPaneW, metrics.leadingPaneRect.width, accuracy: 1e-6)
        }
    }

    // MARK: - iPhone Duo Tabletop (Top Cinema + Horizontal Crease + Bottom Control Deck)

    func testDuoTabletopHorizontalPostureAndSubtitleSafeClearance() {
        let safeBottom = 20.0
        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: safeBottom,
            simulatedOverride: .iphoneDuoTabletop
        )

        XCTAssertEqual(metrics.posture, .duoPartiallyFolded)
        XCTAssertEqual(metrics.partialFoldMode, .tabletopHorizontal)
        XCTAssertEqual(metrics.verticalBarEdge, .none)
        XCTAssertTrue(metrics.isDuoPartiallyFolded)
        XCTAssertTrue(metrics.isDuoTabletop)
        XCTAssertTrue(metrics.hasHorizontalCrease)
        XCTAssertFalse(metrics.hasVerticalHinge)
        XCTAssertFalse(metrics.isPad)
        XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
        XCTAssertTrue(metrics.usesBottomFloatingDock, "V22 Tabletop uses centered bottom floating dock instead of top glass capsule")
        XCTAssertFalse(metrics.usesVerticalSideDock)
        XCTAssertEqual(metrics.horizontalContentMargin, 20.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.duoGridColumnsPerPane, 0)
        XCTAssertEqual(metrics.evenGridColumns, 0)

        // 40pt horizontal crease centered at bounds.midY (y = 455..495)
        XCTAssertEqual(metrics.hingeOcclusionRect.width, 678.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.hingeOcclusionRect.height, 40.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.hingeOcclusionRect.midY, metrics.bounds.midY, accuracy: 1e-6)

        // Top cinema pane and bottom deck pane flush against crease with zero overlap
        XCTAssertEqual(metrics.topCinemaPaneRect.minY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.topCinemaPaneRect.maxY, metrics.hingeOcclusionRect.minY, accuracy: 1e-6)
        XCTAssertEqual(metrics.bottomDeckPaneRect.minY, metrics.hingeOcclusionRect.maxY, accuracy: 1e-6)
        XCTAssertEqual(metrics.bottomDeckPaneRect.maxY, 950.0, accuracy: 1e-6)
        XCTAssertFalse(metrics.topCinemaPaneRect.intersects(metrics.hingeOcclusionRect))
        XCTAssertFalse(metrics.bottomDeckPaneRect.intersects(metrics.hingeOcclusionRect))

        // No top nav capsule under crease; modal anchored strictly inside bottomDeckPaneRect below crease
        XCTAssertEqual(metrics.topNavAnchorRect, .zero)
        XCTAssertGreaterThanOrEqual(metrics.singlePaneModalRect.minY, metrics.hingeOcclusionRect.maxY)
        XCTAssertLessThanOrEqual(metrics.singlePaneModalRect.maxY, metrics.bottomDeckPaneRect.maxY)
        XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.hingeOcclusionRect))

        // Subtitle bottom offset lifts subtitles strictly inside topCinemaPaneRect >= 16pt above crease
        let expectedOffset = (metrics.bounds.height - metrics.hingeOcclusionRect.minY) + 16.0 - safeBottom
        let offsetHudHidden = DuoPostureLayoutMath.subtitleSafeBottomOffset(
            for: metrics,
            safeAreaBottom: safeBottom,
            isHudVisible: false
        )
        let offsetHudVisible = DuoPostureLayoutMath.subtitleSafeBottomOffset(
            for: metrics,
            safeAreaBottom: safeBottom,
            isHudVisible: true
        )
        XCTAssertEqual(offsetHudHidden, expectedOffset, accuracy: 1e-6)
        XCTAssertEqual(offsetHudVisible, expectedOffset, accuracy: 1e-6)

        let subtitleBottomY = metrics.bounds.height - safeBottom - offsetHudHidden
        XCTAssertLessThanOrEqual(subtitleBottomY, metrics.hingeOcclusionRect.minY - 16.0 + 1e-6)
        XCTAssertLessThan(subtitleBottomY, metrics.topCinemaPaneRect.maxY)

        // Non-tabletop postures use standard HUD-aware offsets (128pt / 32pt)
        let phone = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 393.0,
            boundsHeight: 852.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.subtitleSafeBottomOffset(for: phone, safeAreaBottom: 34.0, isHudVisible: true),
            128.0,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.subtitleSafeBottomOffset(for: phone, safeAreaBottom: 34.0, isHudVisible: false),
            32.0,
            accuracy: 1e-6
        )
    }

    // MARK: - iPad Portrait & Landscape

    func testPadPortraitAndLandscapePostures() {
        // iPad Portrait (820 x 1180)
        let padPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 820.0,
            boundsHeight: 1180.0,
            isPadIdiom: true,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 24.0,
            safeAreaBottom: 20.0
        )
        XCTAssertEqual(padPortrait.posture, .padPortrait)
        XCTAssertEqual(padPortrait.partialFoldMode, .none)
        XCTAssertEqual(padPortrait.verticalBarEdge, .none)
        XCTAssertTrue(padPortrait.isPad)
        XCTAssertFalse(padPortrait.isDuoBook)
        XCTAssertFalse(padPortrait.isDuoTabletop)
        XCTAssertTrue(padPortrait.usesTopGlassCapsuleNav)
        XCTAssertFalse(padPortrait.usesBottomFloatingDock)
        XCTAssertFalse(padPortrait.usesVerticalSideDock)
        XCTAssertEqual(padPortrait.hingeOcclusionRect, .zero)
        XCTAssertEqual(padPortrait.horizontalContentMargin, 28.0, accuracy: 1e-6)
        XCTAssertEqual(padPortrait.duoGridColumnsPerPane, 0)
        XCTAssertEqual(padPortrait.evenGridColumns, 0)
        XCTAssertEqual(padPortrait.topNavAnchorRect.midX, padPortrait.bounds.midX, accuracy: 1e-6)
        XCTAssertEqual(padPortrait.topNavAnchorRect.height, 46.0, accuracy: 1e-6)
        XCTAssertEqual(padPortrait.topNavAnchorRect.minY, 32.0, accuracy: 1e-6)
        XCTAssertEqual(padPortrait.singlePaneModalRect.midX, padPortrait.bounds.midX, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(padPortrait.singlePaneModalRect.width, 780.0)
        XCTAssertLessThanOrEqual(padPortrait.singlePaneModalRect.height, 660.0)

        // iPad Landscape (1180 x 820)
        let padLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 1180.0,
            boundsHeight: 820.0,
            isPadIdiom: true,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 24.0,
            safeAreaBottom: 20.0
        )
        XCTAssertEqual(padLandscape.posture, .padLandscape)
        XCTAssertEqual(padLandscape.partialFoldMode, .none)
        XCTAssertEqual(padLandscape.verticalBarEdge, .none)
        XCTAssertTrue(padLandscape.isPad)
        XCTAssertTrue(padLandscape.usesTopGlassCapsuleNav)
        XCTAssertFalse(padLandscape.usesBottomFloatingDock)
        XCTAssertFalse(padLandscape.usesVerticalSideDock)
        XCTAssertEqual(padLandscape.hingeOcclusionRect, .zero)
        XCTAssertEqual(padLandscape.horizontalContentMargin, 36.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.duoGridColumnsPerPane, 0)
        XCTAssertEqual(padLandscape.evenGridColumns, 0)
        XCTAssertEqual(padLandscape.topNavAnchorRect.midX, padLandscape.bounds.midX, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.topNavAnchorRect.height, 46.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.topNavAnchorRect.minY, 32.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.singlePaneModalRect.width, 780.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.singlePaneModalRect.height, 660.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.singlePaneModalRect.midX, padLandscape.bounds.midX, accuracy: 1e-6)
        XCTAssertEqual(padPortrait.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
        XCTAssertEqual(padLandscape.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)

        // V17 iPad status-bar clearance & responsive Home chrome / shelf math
        let minVisibleClearance = DuoPostureLayoutMath.padStatusBarClearance(
            physicalSafeAreaTop: 0.0,
            statusBarFrameHeight: 20.0,
            isStatusBarHidden: false
        )
        XCTAssertEqual(minVisibleClearance, 24.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.padTopCapsuleMinY(statusBarClearance: minVisibleClearance), 32.0, accuracy: 1e-6)

        let landscapeHeader = DuoPostureLayoutMath.homeHeaderLayout(
            isPad: true,
            effectiveWidth: 1180.0,
            statusBarClearance: minVisibleClearance
        )
        XCTAssertTrue(landscapeHeader.isSingleRow)
        XCTAssertGreaterThanOrEqual(landscapeHeader.topFromPhysicalEdge, 34.0)

        let portraitHeader = DuoPostureLayoutMath.homeHeaderLayout(
            isPad: true,
            effectiveWidth: 820.0,
            statusBarClearance: minVisibleClearance
        )
        XCTAssertTrue(portraitHeader.isSingleRow, "Full-screen iPad Portrait must keep Logo, Dock, and Right Pills on one top row")
        XCTAssertGreaterThanOrEqual(portraitHeader.topFromPhysicalEdge, 34.0)

        let narrowSplitHeader = DuoPostureLayoutMath.homeHeaderLayout(
            isPad: true,
            effectiveWidth: 600.0,
            statusBarClearance: minVisibleClearance
        )
        XCTAssertFalse(narrowSplitHeader.isSingleRow, "Narrow iPad Split View must drop cleanly onto row 2")
        XCTAssertGreaterThanOrEqual(narrowSplitHeader.topFromPhysicalEdge, 82.0)

        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 1100.0), 4)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 760.0), 3)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 500.0), 2)
        let cwLandscape = DuoPostureLayoutMath.continueWatchingCardWidth(usableWidth: 1108.0, isLandscape: true)
        XCTAssertGreaterThanOrEqual(cwLandscape, 236.0)
        XCTAssertLessThanOrEqual(cwLandscape, 276.0)
        let cwPortrait = DuoPostureLayoutMath.continueWatchingCardWidth(usableWidth: 764.0, isLandscape: false)
        XCTAssertGreaterThanOrEqual(cwPortrait, 220.0)
        XCTAssertLessThanOrEqual(cwPortrait, 260.0)
    }

    // MARK: - Launch Arguments & Environment Parsing (Canonical + Legacy Aliases)

    func testSimulatedPostureOverrideArgumentAndEnvironmentParsing() {
        // Legacy aliases still map identically to canonical cases
        XCTAssertEqual(MarcoSimulatedPostureOverride.iphoneDuoBook, .duoBookFolded)
        XCTAssertEqual(MarcoSimulatedPostureOverride.iphoneDuoTabletop, .duoTabletop)
        XCTAssertEqual(MarcoSimulatedPostureOverride.iphoneDuoFolded, .compactPhone)

        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture", "iphoneDuoBook"]
            ),
            .iphoneDuoBook
        )

        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture=iphoneDuoTabletop"]
            ),
            .iphoneDuoTabletop
        )

        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS"],
                environment: ["MARCO_SIM_POSTURE": "iphoneDuoFolded"]
            ),
            .iphoneDuoFolded
        )

        // Case-insensitive matching
        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture=IPHONEDUOBOOK"]
            ),
            .duoBookFolded
        )
        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: [],
                environment: ["MARCO_SIM_POSTURE": "IphoneDuoTabletop"]
            ),
            .duoTabletop
        )

        // CLI argument overrides environment variable
        XCTAssertEqual(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture", "iphoneDuoBook"],
                environment: ["MARCO_SIM_POSTURE": "iphoneDuoFolded"]
            ),
            .duoBookFolded
        )

        // Explicit "auto" resolves to nil (and overrides environment)
        XCTAssertNil(MarcoSimulatedPostureOverride.parse(rawValue: "auto"))
        XCTAssertNil(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture", "auto"],
                environment: ["MARCO_SIM_POSTURE": "duoOuter"]
            )
        )

        // Trailing flag without value or unknown string safely resolves to nil
        XCTAssertNil(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture"]
            )
        )
        XCTAssertNil(
            MarcoSimulatedPostureOverride.parse(
                arguments: ["MarcoMovieIOS", "-MarcoSimPosture", "unknownPosture"],
                environment: ["MARCO_SIM_POSTURE": "notReal"]
            )
        )
    }
}
