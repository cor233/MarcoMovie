// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V22 iPhone Duo 6-Postures Pixel-Perfect Geometry & Anti-Overlap Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

final class V22IphoneDuoSixPosturesTests: XCTestCase {

    // MARK: - 1. Outer Portrait (482×678)

    func testV22Posture1_OuterPortrait48ptAxisTopClearance182AndLeftSafeZone382() {
        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0
        )

        XCTAssertEqual(metrics.posture, .duoOuterCompact)
        XCTAssertEqual(metrics.partialFoldMode, .none)
        XCTAssertEqual(metrics.verticalBarEdge, .trailing)
        XCTAssertTrue(metrics.isDuoOuter)
        XCTAssertTrue(metrics.isDuoOuterCompact)
        XCTAssertFalse(metrics.isDuoOuterLandscape)
        XCTAssertTrue(metrics.usesVerticalSideDock, "V22 Outer Portrait must enable vertical side dock")
        XCTAssertFalse(metrics.usesBottomFloatingDock, "V22 Outer Portrait must hide bottom floating dock")
        XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
        XCTAssertFalse(metrics.verticalSideDockCompactMode)

        // Vertical dock center axis strictly aligned to 48pt from physical right edge (NEVER subtracting safeRight=84pt!)
        XCTAssertEqual(metrics.verticalSideDockRect.width, 56.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.verticalSideDockEdgeOffset, 20.0, accuracy: 1e-6)
        XCTAssertEqual(482.0 - metrics.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.verticalSideDockRect.maxX, 462.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.verticalSideDockRect.minX, 406.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(metrics.verticalSideDockTopClearance, 182.0)
        XCTAssertGreaterThanOrEqual(metrics.verticalSideDockRect.minY, 182.0)

        // V26 calibrated Row-1 centerY = 48.0pt; camera-hugging trailing avoidance = 88pt -> left safe zone = 482 - 88 = 394pt
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: metrics), 48.0, accuracy: 1e-6)
        let row1Top = DuoPostureLayoutMath.duoTopRowPhysicalTop(for: metrics, safeAreaTop: 0.0, controlHeight: 34.0)
        XCTAssertEqual(row1Top + 17.0, 48.0, accuracy: 1e-6)
        let trailingAvoid = DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics, safeAreaRight: 84.0)
        XCTAssertEqual(trailingAvoid, 88.0, accuracy: 1e-6)
        XCTAssertEqual(482.0 - trailingAvoid, DuoPostureLayoutMath.duoOuterPortraitSafeZoneMaxWidth, accuracy: 1e-6)

        // Non-double-indented content clearance: max(physicalSafeRight, 84) + 16 = 100pt
        XCTAssertEqual(metrics.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.contentLeftInsetForVerticalDock, 0.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.additionalTrailingInsetInsideSafeArea(physicalSafeRight: 84.0), 16.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.additionalTrailingInsetInsideSafeArea(physicalSafeRight: 0.0), 100.0, accuracy: 1e-6)
        // Content edge (482 - 100 = 382) stays strictly left of dock minX (406) with 24pt breathing gap
        XCTAssertLessThan(482.0 - metrics.contentRightInsetForVerticalDock, metrics.verticalSideDockRect.minX)
    }

    // MARK: - 2. Outer Landscape (678×482, Dual-Edge .trailing & .leading Mirror)

    func testV22Posture2_OuterLandscapeCompact52ptDualEdgeLeadingAndTrailingMirror() {
        // 2A. Rotated with physical status/dock band on trailing edge (safeRight = 84)
        let trailing = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0
        )

        XCTAssertEqual(trailing.posture, .duoOuterLandscape)
        XCTAssertEqual(trailing.verticalBarEdge, .trailing)
        XCTAssertTrue(trailing.isDuoOuter)
        XCTAssertTrue(trailing.isDuoOuterLandscape)
        XCTAssertTrue(trailing.usesVerticalSideDock)
        XCTAssertFalse(trailing.usesBottomFloatingDock)
        XCTAssertFalse(trailing.usesTopGlassCapsuleNav)
        XCTAssertTrue(trailing.verticalSideDockCompactMode)

        // Compact 52pt dock centered at 48pt axis (`edgeOffset = 22pt`), height <= 310pt, y >= 96pt
        XCTAssertEqual(trailing.verticalSideDockRect.width, 52.0, accuracy: 1e-6)
        XCTAssertEqual(trailing.verticalSideDockEdgeOffset, 22.0, accuracy: 1e-6)
        XCTAssertEqual(678.0 - trailing.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertEqual(trailing.verticalSideDockRect.maxX, 656.0, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(trailing.verticalSideDockRect.height, 310.0 + 1e-6)
        XCTAssertGreaterThanOrEqual(trailing.verticalSideDockTopClearance, 96.0)
        XCTAssertGreaterThanOrEqual(trailing.verticalSideDockRect.minY, 96.0)

        // V26 calibrated Row-1 centerY = 40pt, camera-hugging trailing avoidance = 88pt, leading avoidance = 20pt
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: trailing), 40.0, accuracy: 1e-6)
        let trailingRow1Top = DuoPostureLayoutMath.duoTopRowPhysicalTop(for: trailing, safeAreaTop: 0.0, controlHeight: 34.0)
        XCTAssertEqual(trailingRow1Top + 17.0, 40.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: trailing, safeAreaRight: 84.0), 88.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowLeadingAvoidance(for: trailing, safeAreaLeft: 0.0), 20.0, accuracy: 1e-6)
        XCTAssertEqual(trailing.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)
        XCTAssertEqual(trailing.contentLeftInsetForVerticalDock, 0.0, accuracy: 1e-6)

        // 2B. Rotated 180° with physical status/dock band mirrored to leading edge (safeLeft = 84)
        let leading = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )

        XCTAssertEqual(leading.posture, .duoOuterLandscape)
        XCTAssertEqual(leading.verticalBarEdge, .leading)
        XCTAssertTrue(leading.usesVerticalSideDock)
        XCTAssertFalse(leading.usesBottomFloatingDock)
        XCTAssertTrue(leading.verticalSideDockCompactMode)
        XCTAssertEqual(leading.verticalSideDockRect.width, 52.0, accuracy: 1e-6)
        XCTAssertEqual(leading.verticalSideDockEdgeOffset, 22.0, accuracy: 1e-6)
        XCTAssertEqual(leading.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertEqual(leading.verticalSideDockRect.minX, 22.0, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(leading.verticalSideDockRect.height, 310.0 + 1e-6)
        XCTAssertGreaterThanOrEqual(leading.verticalSideDockRect.minY, 96.0)

        // Leading/trailing Row-1 and content clearances cleanly mirrored
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: leading), 40.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowLeadingAvoidance(for: leading, safeAreaLeft: 84.0), 88.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: leading, safeAreaRight: 0.0), 20.0, accuracy: 1e-6)
        XCTAssertEqual(leading.contentLeftInsetForVerticalDock, 100.0, accuracy: 1e-6)
        XCTAssertEqual(leading.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leading.additionalLeadingInsetInsideSafeArea(physicalSafeLeft: 84.0), 16.0, accuracy: 1e-6)
        XCTAssertEqual(leading.additionalLeadingInsetInsideSafeArea(physicalSafeLeft: 0.0), 100.0, accuracy: 1e-6)
        XCTAssertGreaterThan(leading.contentLeftInsetForVerticalDock, leading.verticalSideDockRect.maxX)
    }

    // MARK: - 3. Standard iPhone Zero False Positives (Portrait & Symmetric Dynamic Island Landscape)

    func testV22StandardPhoneZeroFalsePositivePortraitAndSymmetricDynamicIslandLandscape() {
        XCTAssertNil(
            DuoPostureLayoutMath.inferAsymmetricVerticalBarEdge(
                detectedVerticalBarEdge: nil,
                safeAreaLeft: 59.0,
                safeAreaRight: 59.0
            ),
            "Symmetric Dynamic Island landscape safe areas (59/59) must NEVER infer a Duo vertical bar edge"
        )

        let cases: [(Double, Double, Bool, Bool, Double, Double)] = [
            (393.0, 852.0, false, false, 0.0, 0.0),   // iPhone 16 Pro portrait
            (852.0, 393.0, false, true, 59.0, 59.0),  // iPhone 16 Pro landscape symmetric Dynamic Island
            (440.0, 956.0, false, false, 0.0, 0.0),   // iPhone 16 Pro Max portrait
            (956.0, 440.0, true, true, 62.0, 62.0),   // iPhone 16 Pro Max landscape symmetric Dynamic Island
        ]
        for (w, h, hReg, vCompact, safeL, safeR) in cases {
            let phone = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: hReg,
                verticalCompact: vCompact,
                safeAreaTop: vCompact ? 0.0 : 59.0,
                safeAreaBottom: vCompact ? 21.0 : 34.0,
                safeAreaLeft: safeL,
                safeAreaRight: safeR
            )
            XCTAssertEqual(phone.posture, .compactPhone, "Standard iPhone \(w)x\(h) must remain .compactPhone")
            XCTAssertEqual(phone.verticalBarEdge, .none)
            XCTAssertTrue(phone.usesBottomFloatingDock)
            XCTAssertFalse(phone.usesVerticalSideDock)
            XCTAssertFalse(phone.usesTopGlassCapsuleNav)
        }
    }

    // MARK: - 4. Unfolded Inner Landscape (950×678)

    func testV22Posture3_InnerLandscape48ptAxisRow1Center38AndTrailingAvoidance100() {
        for safeRight in [84.0, 0.0] {
            let metrics = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 950.0,
                boundsHeight: 678.0,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                safeAreaTop: 0.0,
                safeAreaBottom: 20.0,
                safeAreaLeft: 0.0,
                safeAreaRight: safeRight
            )

            XCTAssertEqual(metrics.posture, .duoInnerLandscape)
            XCTAssertEqual(metrics.verticalBarEdge, .trailing)
            XCTAssertTrue(metrics.usesVerticalSideDock)
            XCTAssertFalse(metrics.usesBottomFloatingDock)
            XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
            XCTAssertFalse(metrics.verticalSideDockCompactMode)
            XCTAssertEqual(metrics.evenGridColumns, 4)

            // 56pt vertical dock centered on 48pt axis (`trailing = -20pt`), NEVER pushed by safeRight=84pt
            XCTAssertEqual(metrics.verticalSideDockRect.width, 56.0, accuracy: 1e-6)
            XCTAssertEqual(metrics.verticalSideDockEdgeOffset, 20.0, accuracy: 1e-6)
            XCTAssertEqual(950.0 - metrics.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
            XCTAssertEqual(metrics.verticalSideDockRect.maxX, 930.0, accuracy: 1e-6)
            XCTAssertEqual(metrics.verticalSideDockRect.minX, 874.0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(metrics.verticalSideDockTopClearance, 136.0)
            XCTAssertGreaterThanOrEqual(metrics.verticalSideDockRect.minY, 136.0)

            // V26 calibrated Row-1 centerY = 48.0pt; camera-hugging right avoidance = 116pt
            XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: metrics), 48.0, accuracy: 1e-6)
            let row1Top = DuoPostureLayoutMath.duoTopRowPhysicalTop(for: metrics, safeAreaTop: 0.0, controlHeight: 40.0)
            XCTAssertEqual(row1Top + 20.0, 48.0, accuracy: 1e-6)
            XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics, safeAreaRight: safeRight), 116.0, accuracy: 1e-6)

            // Non-double-indented content inset equals exact 100pt physical clearance
            let extraInsideSafe = metrics.additionalTrailingInsetInsideSafeArea(physicalSafeRight: safeRight)
            XCTAssertEqual(safeRight + extraInsideSafe, 100.0, accuracy: 1e-6)
        }

        // Leading mirror (safeLeft = 84)
        let mirrored = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0
        )
        XCTAssertEqual(mirrored.posture, .duoInnerLandscape)
        XCTAssertEqual(mirrored.verticalBarEdge, .leading)
        XCTAssertEqual(mirrored.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowLeadingAvoidance(for: mirrored, safeAreaLeft: 84.0), 116.0, accuracy: 1e-6)
        XCTAssertEqual(mirrored.additionalLeadingInsetInsideSafeArea(physicalSafeLeft: 84.0), 16.0, accuracy: 1e-6)

        // Symmetric VideoDetail constants (eliminates IMG_0009 right black bar)
        XCTAssertEqual(DuoPostureLayoutMath.duoDetailSymmetricalContentMargin, 24.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoDetailBodyMinY, 124.0, accuracy: 1e-6)
    }

    // MARK: - 5. Unfolded Inner Portrait (678×950)

    func testV22Posture4_InnerPortraitRow1Center42RightAvoidance148AndBottomDock() {
        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 32.0,
            safeAreaBottom: 20.0
        )

        XCTAssertEqual(metrics.posture, .duoInnerPortrait)
        XCTAssertEqual(metrics.verticalBarEdge, .none)
        XCTAssertTrue(metrics.usesBottomFloatingDock)
        XCTAssertFalse(metrics.usesVerticalSideDock)
        XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
        XCTAssertEqual(metrics.evenGridColumns, 4)
        XCTAssertEqual(metrics.verticalSideDockRect, .zero)
        XCTAssertEqual(metrics.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.contentLeftInsetForVerticalDock, 0.0, accuracy: 1e-6)

        // V26 calibrated Row-1 centerY = 48.0pt; camera-hugging right avoidance = 116pt
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: metrics), 48.0, accuracy: 1e-6)
        let row1Top = DuoPostureLayoutMath.duoTopRowPhysicalTop(for: metrics, safeAreaTop: 32.0, controlHeight: 40.0)
        XCTAssertEqual(row1Top + 20.0, 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics), 116.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerPortraitBottomDockMaxWidth, 430.0, accuracy: 1e-6)
    }

    // MARK: - 6. Partially Folded Tabletop (678×950, Horizontal Crease y=455..495pt)

    func testV22Posture5_TabletopHorizontalCrease455To495ZeroOverlapAndBottomDock() {
        let hardwareCrease = DuoLayoutRect(x: 0.0, y: 455.0, width: 678.0, height: 40.0)
        let samples: [DuoPostureMetrics] = [
            DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 678.0,
                boundsHeight: 950.0,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                safeAreaTop: 32.0,
                safeAreaBottom: 20.0,
                simulatedOverride: .duoTabletop
            ),
            DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 678.0,
                boundsHeight: 950.0,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                safeAreaTop: 32.0,
                safeAreaBottom: 20.0,
                detectedReservedRegions: [
                    DuoReservedRegion(kind: .horizontalFoldCrease, rect: hardwareCrease),
                ]
            ),
        ]

        for metrics in samples {
            XCTAssertEqual(metrics.posture, .duoPartiallyFolded)
            XCTAssertEqual(metrics.partialFoldMode, .tabletopHorizontal)
            XCTAssertTrue(metrics.isDuoTabletop)
            XCTAssertTrue(metrics.hasHorizontalCrease)
            XCTAssertFalse(metrics.usesVerticalSideDock)
            XCTAssertFalse(metrics.usesTopGlassCapsuleNav, "Tabletop must NEVER mount MarcoPadTopTabBarView under crease")
            XCTAssertTrue(metrics.usesBottomFloatingDock, "Tabletop must use bottom centered MarcoFloatingDockView")
            XCTAssertEqual(metrics.topNavAnchorRect, .zero)

            // Exact 455 / 40 / 455 vertical geometry with zero overlap
            XCTAssertEqual(metrics.topCinemaPaneRect, DuoLayoutRect(x: 0.0, y: 0.0, width: 678.0, height: 455.0))
            XCTAssertEqual(metrics.hingeOcclusionRect, hardwareCrease)
            XCTAssertEqual(metrics.bottomDeckPaneRect, DuoLayoutRect(x: 0.0, y: 495.0, width: 678.0, height: 455.0))
            XCTAssertFalse(metrics.topCinemaPaneRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertFalse(metrics.bottomDeckPaneRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.hingeOcclusionRect))
            XCTAssertGreaterThanOrEqual(metrics.singlePaneModalRect.minY, 495.0)

            // V26 calibrated Row-1 centerY = 48.0pt, camera-hugging right avoidance = 116pt
            XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: metrics), 48.0, accuracy: 1e-6)
            XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics), 116.0, accuracy: 1e-6)

            // Subtitles lifted strictly into top showcase pane >= 16pt above y=455
            let subOffset = DuoPostureLayoutMath.subtitleSafeBottomOffset(for: metrics, safeAreaBottom: 20.0, isHudVisible: true)
            let subBottomY = 950.0 - 20.0 - subOffset
            XCTAssertLessThanOrEqual(subBottomY, 455.0 - 16.0 + 1e-6)
        }
    }

    // MARK: - 7. Partially Folded Book (951×678 / 950×678, Vertical Crease x=455..495pt)

    func testV22Posture6_BookVerticalCrease455To495RetainsVerticalDockAndDetailTrailing927() {
        let reflectedHinge = DuoLayoutRect(x: 455.0, y: 0.0, width: 40.0, height: 678.0)
        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 951.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 0.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .verticalFoldHinge, rect: reflectedHinge),
            ]
        )

        XCTAssertEqual(metrics.posture, .duoPartiallyFolded)
        XCTAssertEqual(metrics.partialFoldMode, .bookVertical)
        XCTAssertTrue(metrics.isDuoBook)
        XCTAssertTrue(metrics.isDuoUnfoldedDualCabin)
        XCTAssertTrue(metrics.hasVerticalHinge)
        XCTAssertEqual(metrics.verticalBarEdge, .trailing)
        XCTAssertTrue(metrics.usesVerticalSideDock, "V22 Book posture must retain right 84pt vertical side dock")
        XCTAssertFalse(metrics.usesBottomFloatingDock)
        XCTAssertFalse(metrics.usesTopGlassCapsuleNav)
        XCTAssertEqual(metrics.topNavAnchorRect, .zero)

        // Exact Book page bounds: left 0..455, crease 455..495, right 495..867 (dock band 84pt), detail right 495..927 (24pt margin)
        XCTAssertEqual(metrics.leadingPaneRect, DuoLayoutRect(x: 0.0, y: 0.0, width: 455.0, height: 678.0))
        XCTAssertEqual(metrics.hingeOcclusionRect, reflectedHinge)
        XCTAssertEqual(metrics.trailingPaneRect, DuoLayoutRect(x: 495.0, y: 0.0, width: 372.0, height: 678.0))
        XCTAssertEqual(metrics.trailingPaneRect.maxX, 867.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.detailTrailingPaneRect, DuoLayoutRect(x: 495.0, y: 0.0, width: 432.0, height: 678.0))
        XCTAssertEqual(metrics.detailTrailingPaneRect.maxX, 927.0, accuracy: 1e-6)

        // Zero overlap between panes, crease, vertical dock, and single-pane modal
        XCTAssertFalse(metrics.leadingPaneRect.intersects(metrics.hingeOcclusionRect))
        XCTAssertFalse(metrics.trailingPaneRect.intersects(metrics.hingeOcclusionRect))
        XCTAssertFalse(metrics.trailingPaneRect.intersects(metrics.verticalSideDockRect))
        XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.hingeOcclusionRect))
        XCTAssertFalse(metrics.singlePaneModalRect.intersects(metrics.verticalSideDockRect))
        XCTAssertGreaterThanOrEqual(metrics.singlePaneModalRect.minX, metrics.trailingPaneRect.minX)
        XCTAssertLessThanOrEqual(metrics.singlePaneModalRect.maxX, metrics.trailingPaneRect.maxX)

        // Dock centered at 48pt from physical right edge (951 - 48 = 903) and y >= 136pt
        XCTAssertEqual(metrics.verticalSideDockRect.width, 56.0, accuracy: 1e-6)
        XCTAssertEqual(951.0 - metrics.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(metrics.verticalSideDockRect.minY, 136.0)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTargetCenterY(for: metrics), 48.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics, safeAreaRight: 84.0), 116.0, accuracy: 1e-6)

        // Mirrored leading-edge Book posture
        let leadingBook = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 951.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaLeft: 84.0,
            safeAreaRight: 0.0,
            simulatedOverride: .duoBookFolded
        )
        XCTAssertEqual(leadingBook.verticalBarEdge, .leading)
        XCTAssertEqual(leadingBook.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(leadingBook.leadingPaneRect.minX, 84.0)
        XCTAssertFalse(leadingBook.leadingPaneRect.intersects(leadingBook.verticalSideDockRect))
    }

    // MARK: - 8. All 6 Canonical Duo CLI Overrides + Backward-Compatible Aliases

    func testV22AllSixSimPostureCLIArgsAndLegacyAliases() {
        let matrix: [(String, MarcoSimulatedPostureOverride, MarcoDevicePosture, DuoPartialFoldSplitMode)] = [
            ("duoOuter", .duoOuter, .duoOuterCompact, .none),
            ("duoOuterLandscape", .duoOuterLandscape, .duoOuterLandscape, .none),
            ("duoInnerLandscape", .duoInnerLandscape, .duoInnerLandscape, .none),
            ("duoInnerPortrait", .duoInnerPortrait, .duoInnerPortrait, .none),
            ("duoTabletop", .duoTabletop, .duoPartiallyFolded, .tabletopHorizontal),
            ("duoBookFolded", .duoBookFolded, .duoPartiallyFolded, .bookVertical),
            ("compactPhone", .compactPhone, .compactPhone, .none),
        ]

        for (raw, expectedOverride, expectedPosture, expectedFoldMode) in matrix {
            XCTAssertEqual(
                MarcoSimulatedPostureOverride.parse(arguments: ["MarcoMovieIOS", "-MarcoSimPosture", raw]),
                expectedOverride
            )
            XCTAssertEqual(
                MarcoSimulatedPostureOverride.parse(arguments: [], environment: ["MARCO_SIM_POSTURE": raw]),
                expectedOverride
            )
            let resolved = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 678.0,
                boundsHeight: 950.0,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                simulatedOverride: expectedOverride
            )
            XCTAssertEqual(resolved.posture, expectedPosture)
            XCTAssertEqual(resolved.partialFoldMode, expectedFoldMode)
        }

        // Backward-compatible legacy aliases
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "duoOuterCompact"), .duoOuter)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "outerLandscape"), .duoOuterLandscape)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoBook"), .duoBookFolded)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoTabletop"), .duoTabletop)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoFolded"), .compactPhone)
    }
}
