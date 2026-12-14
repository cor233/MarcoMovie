// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V23 iOS 27.1+ iPhone Duo Official Alignment, Multi-Occlusion Union & Outer Rotation Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

final class V23DuoOfficialAlignmentAndRotationTests: XCTestCase {

    // MARK: - 1. Outer Screen Rotation Unlock Policy

    func testV23SupportedOrientationPolicyAcrossPadAllSixDuoPosturesAndStraightPhone() {
        // 1A. Standard single-screen straight iPhones stay portrait-locked
        let straightPhones: [(Double, Double)] = [
            (393.0, 852.0), // iPhone 16 Pro
            (440.0, 956.0), // iPhone 16 Pro Max
            (375.0, 667.0), // iPhone SE
        ]
        for (w, h) in straightPhones {
            let phone = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: false,
                verticalCompact: false,
                safeAreaTop: 59.0,
                safeAreaBottom: 34.0
            )
            XCTAssertEqual(phone.posture, .compactPhone)
            XCTAssertEqual(
                DuoPostureLayoutMath.supportedOrientationPolicy(for: phone, isPadIdiom: false),
                .portrait,
                "Straight single-screen iPhone \(w)x\(h) must remain .portrait"
            )
        }

        // 1B. ALL 6 iPhone Duo postures (including folded outer cover portrait & landscape!) unlock .allButUpsideDown
        let duoSamples: [(String, DuoPostureMetrics)] = [
            (
                "outerPortrait",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 482.0,
                    boundsHeight: 678.0,
                    isPadIdiom: false,
                    horizontalRegular: false,
                    verticalCompact: false,
                    safeAreaRight: 84.0
                )
            ),
            (
                "outerLandscape",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678.0,
                    boundsHeight: 482.0,
                    isPadIdiom: false,
                    horizontalRegular: false,
                    verticalCompact: true,
                    safeAreaRight: 84.0
                )
            ),
            (
                "innerLandscape",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 950.0,
                    boundsHeight: 678.0,
                    isPadIdiom: false,
                    horizontalRegular: true,
                    verticalCompact: false,
                    safeAreaRight: 84.0
                )
            ),
            (
                "innerPortrait",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678.0,
                    boundsHeight: 950.0,
                    isPadIdiom: false,
                    horizontalRegular: true,
                    verticalCompact: false,
                    safeAreaTop: 32.0
                )
            ),
            (
                "tabletop",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678.0,
                    boundsHeight: 950.0,
                    isPadIdiom: false,
                    horizontalRegular: true,
                    verticalCompact: false,
                    simulatedOverride: .duoTabletop
                )
            ),
            (
                "book",
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 951.0,
                    boundsHeight: 678.0,
                    isPadIdiom: false,
                    horizontalRegular: true,
                    verticalCompact: false,
                    safeAreaRight: 84.0,
                    simulatedOverride: .duoBookFolded
                )
            ),
        ]

        for (label, metrics) in duoSamples {
            XCTAssertTrue(metrics.isAnyDuoPosture, "\(label) must resolve as a Duo posture")
            XCTAssertEqual(
                DuoPostureLayoutMath.supportedOrientationPolicy(for: metrics, isPadIdiom: false),
                .allButUpsideDown,
                "Duo posture '\(label)' must unlock .allButUpsideDown rotation"
            )
        }

        // 1C. iPad portrait & landscape (or explicit isPadIdiom == true) return .all
        let padPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 820.0,
            boundsHeight: 1180.0,
            isPadIdiom: true,
            horizontalRegular: true,
            verticalCompact: false
        )
        let padLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 1180.0,
            boundsHeight: 820.0,
            isPadIdiom: true,
            horizontalRegular: true,
            verticalCompact: false
        )
        XCTAssertEqual(DuoPostureLayoutMath.supportedOrientationPolicy(for: padPortrait, isPadIdiom: true), .all)
        XCTAssertEqual(DuoPostureLayoutMath.supportedOrientationPolicy(for: padLandscape, isPadIdiom: true), .all)

        let compactSlideOverPad = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 393.0,
            boundsHeight: 852.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.supportedOrientationPolicy(for: compactSlideOverPad, isPadIdiom: true),
            .all,
            "Explicit iPad idiom must always resolve to .all"
        )
    }

    // MARK: - 2. Multi-Rect `.occlusion` Bounding Union (Replacing `.first`)

    func testV23DuoLayoutRectUnionAndTopEdgeMultiOcclusionAggregation() {
        let a = DuoLayoutRect(x: 274.0, y: 20.0, width: 88.0, height: 48.0) // maxX = 362, maxY = 68
        let b = DuoLayoutRect(x: 410.0, y: 18.0, width: 64.0, height: 56.0) // maxX = 474, maxY = 74

        XCTAssertEqual(DuoLayoutRect.zero.union(a), a)
        XCTAssertEqual(a.union(.zero), a)

        let ab = a.union(b)
        XCTAssertEqual(ab.x, 274.0, accuracy: 1e-6)
        XCTAssertEqual(ab.y, 18.0, accuracy: 1e-6)
        XCTAssertEqual(ab.maxX, 474.0, accuracy: 1e-6)
        XCTAssertEqual(ab.maxY, 74.0, accuracy: 1e-6)
        XCTAssertEqual(ab.width, 200.0, accuracy: 1e-6)
        XCTAssertEqual(ab.height, 56.0, accuracy: 1e-6)

        // Multiple split top-edge .occlusion rects + hinge + bottom exclusion -> union covers ONLY top-edge .occlusion rects
        let hinge = DuoLayoutRect(x: 455.0, y: 0.0, width: 40.0, height: 678.0)
        let lowerOverlay = DuoLayoutRect(x: 380.0, y: 540.0, width: 90.0, height: 48.0)
        let regions: [DuoReservedRegion] = [
            DuoReservedRegion(kind: .verticalFoldHinge, rect: hinge),
            DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: b),
            DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: a),
            DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: lowerOverlay),
        ]

        let unionRect = DuoPostureLayoutMath.topEdgeOcclusionUnion(from: regions, boundsHeight: 678.0)
        XCTAssertEqual(unionRect, ab, "topEdgeOcclusionUnion must aggregate all top-edge .occlusion rects instead of taking only .first")

        // Verify resolvePosture feeds the FULL union into topRightCameraReservedRect and expands avoidances/clearances
        let outerWithSplitOcclusion = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: DuoLayoutRect(x: 420.0, y: 18.0, width: 52.0, height: 54.0)),
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: DuoLayoutRect(x: 248.0, y: 20.0, width: 120.0, height: 60.0)),
            ]
        )
        let expectedUnion = DuoLayoutRect(x: 248.0, y: 18.0, width: 224.0, height: 62.0) // maxX = 472, maxY = 80
        XCTAssertEqual(outerWithSplitOcclusion.topRightCameraReservedRect, expectedUnion)
        XCTAssertEqual(outerWithSplitOcclusion.statusHeaderGeometry.topEdgeOcclusionUnionRect, expectedUnion)

        // Trailing avoidance must clear the leftmost split occlusion (482 - 248 + 10 = 244pt > baseline 88pt)
        let expectedTrailingAvoid = (482.0 - 248.0) + 10.0
        XCTAssertEqual(
            outerWithSplitOcclusion.statusHeaderGeometry.topRowTrailingAvoidance,
            expectedTrailingAvoid,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: outerWithSplitOcclusion, safeAreaRight: 84.0),
            expectedTrailingAvoid,
            accuracy: 1e-6
        )

        // contentBelowStatusMinY must clear top-bar horizontal occlusion bottom + 10pt (80 + 10 = 90pt > baseline 76pt)
        XCTAssertEqual(
            outerWithSplitOcclusion.statusHeaderGeometry.contentBelowStatusMinY,
            90.0,
            accuracy: 1e-6
        )

        // Zero-intersection verification against the full union box
        let leftSafeBar = DuoLayoutRect(
            x: outerWithSplitOcclusion.statusHeaderGeometry.topRowLeadingAvoidance,
            y: outerWithSplitOcclusion.statusHeaderGeometry.rowCenterY - 22.0,
            width: 482.0 - outerWithSplitOcclusion.statusHeaderGeometry.topRowLeadingAvoidance - outerWithSplitOcclusion.statusHeaderGeometry.topRowTrailingAvoidance,
            height: 44.0
        )
        let searchBar = DuoLayoutRect(
            x: 12.0,
            y: outerWithSplitOcclusion.statusHeaderGeometry.contentBelowStatusMinY,
            width: 482.0 - 112.0,
            height: 38.0
        )
        XCTAssertFalse(leftSafeBar.intersects(expectedUnion), "Row-1 safe band must not intersect split .occlusion union")
        XCTAssertFalse(searchBar.intersects(expectedUnion), "Lowered search bar must not intersect split .occlusion union")
        XCTAssertFalse(outerWithSplitOcclusion.verticalSideDockRect.intersects(expectedUnion), "Vertical rail must not intersect split .occlusion union")
    }

    // MARK: - 3. Official iOS 27.1+ DuoStatusHeaderGeometry Across All 6 Postures & Zero-Overlap Invariants

    func testV23AllSixDuoPosturesStatusHeaderGeometryAndZeroOverlapAssertions() {
        // 3A. Outer Portrait (482 × 678)
        let outerPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )
        let opGeo = DuoPostureLayoutMath.statusHeaderGeometry(for: outerPortrait)
        XCTAssertEqual(opGeo.rowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.statusBandHeight, 54.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.topRowLeadingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.topRowTrailingAvoidance, 88.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailWidth, 56.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailEdgeOffset, 20.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailEdgeOffset + opGeo.verticalRailWidth * 0.5, 48.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailLowerBias, 0.62, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailTopClearance, 182.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.leadingBackButtonSize, 48.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(opGeo.verticalRailEdge, .trailing)
        XCTAssertFalse(opGeo.isCompactRailDensity)

        let opBackButton = DuoLayoutRect(
            x: opGeo.topRowLeadingAvoidance,
            y: opGeo.rowCenterY - opGeo.leadingBackButtonSize * 0.5,
            width: opGeo.leadingBackButtonSize,
            height: opGeo.leadingBackButtonSize
        )
        let opCameraCluster = DuoLayoutRect(x: 482.0 - 78.0, y: 21.0, width: 66.0, height: 54.0) // centerY = 48, height = 54
        let opSearchBar = DuoLayoutRect(x: 12.0, y: opGeo.contentBelowStatusMinY, width: 482.0 - 112.0, height: 38.0)
        XCTAssertEqual(opBackButton.midY, opCameraCluster.midY, accuracy: 1e-6)
        XCTAssertFalse(opBackButton.intersects(opCameraCluster))
        XCTAssertFalse(opSearchBar.intersects(opCameraCluster))
        XCTAssertFalse(opSearchBar.intersects(outerPortrait.verticalSideDockRect))
        XCTAssertFalse(outerPortrait.verticalSideDockRect.intersects(opCameraCluster))

        // 3B. Outer Landscape (678 × 482) — Trailing & Leading Mirrored
        let outerLandTrailing = DuoPostureLayoutMath.resolvePosture(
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
        let olTrailGeo = outerLandTrailing.statusHeaderGeometry
        XCTAssertEqual(olTrailGeo.rowCenterY, 40.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.statusBandHeight, 46.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.topRowLeadingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.topRowTrailingAvoidance, 88.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailWidth, 52.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailEdgeOffset, 22.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailEdgeOffset + olTrailGeo.verticalRailWidth * 0.5, 48.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailLowerBias, 0.58, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailTopClearance, 96.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.leadingBackButtonSize, 44.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(olTrailGeo.verticalRailEdge, .trailing)
        XCTAssertTrue(olTrailGeo.isCompactRailDensity)

        let outerLandLeading = DuoPostureLayoutMath.resolvePosture(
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
        let olLeadGeo = outerLandLeading.statusHeaderGeometry
        XCTAssertEqual(olLeadGeo.rowCenterY, 40.0, accuracy: 1e-6)
        XCTAssertEqual(olLeadGeo.topRowLeadingAvoidance, 88.0, accuracy: 1e-6)
        XCTAssertEqual(olLeadGeo.topRowTrailingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(olLeadGeo.verticalRailEdge, .leading)
        XCTAssertEqual(outerLandLeading.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)

        // 3C. Inner Landscape (950 × 678)
        let innerLand = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )
        let ilGeo = innerLand.statusHeaderGeometry
        XCTAssertEqual(ilGeo.rowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.statusBandHeight, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.topRowLeadingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.topRowTrailingAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.verticalRailWidth, 56.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.verticalRailEdgeOffset, 20.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.verticalRailLowerBias, 0.62, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.verticalRailTopClearance, 136.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.leadingBackButtonSize, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(ilGeo.verticalRailEdge, .trailing)
        XCTAssertFalse(ilGeo.isCompactRailDensity)

        let ilTopRightPills = DuoLayoutRect(x: 950.0 - ilGeo.topRowTrailingAvoidance - 180.0, y: ilGeo.rowCenterY - 20.0, width: 180.0, height: 40.0)
        let ilCameraStatus = DuoLayoutRect(x: 950.0 - 106.0, y: 26.0, width: 94.0, height: 44.0) // centerY = 48
        let ilRightDetailPane = DuoLayoutRect(x: 300.0, y: ilGeo.contentBelowStatusMinY, width: 550.0, height: 600.0)
        XCTAssertEqual(ilTopRightPills.midY, ilCameraStatus.midY, accuracy: 1e-6)
        XCTAssertFalse(ilTopRightPills.intersects(ilCameraStatus))
        XCTAssertFalse(ilRightDetailPane.intersects(ilCameraStatus))
        XCTAssertFalse(ilRightDetailPane.intersects(innerLand.verticalSideDockRect))

        // 3D. Inner Portrait (678 × 950)
        let innerPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 32.0,
            safeAreaBottom: 20.0
        )
        let ipGeo = innerPortrait.statusHeaderGeometry
        XCTAssertEqual(ipGeo.rowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.statusBandHeight, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.topRowLeadingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.topRowTrailingAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.verticalRailWidth, 0.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.verticalRailEdge, .none)
        XCTAssertEqual(ipGeo.leadingBackButtonSize, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ipGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)

        // 3E. Tabletop Hover (678 × 950, Horizontal Crease 455..495)
        let tabletop = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 32.0,
            safeAreaBottom: 20.0,
            simulatedOverride: .duoTabletop
        )
        let ttGeo = tabletop.statusHeaderGeometry
        XCTAssertEqual(ttGeo.rowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(ttGeo.statusBandHeight, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ttGeo.topRowTrailingAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(ttGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(ttGeo.leadingBackButtonSize, 44.0, accuracy: 1e-6)
        XCTAssertEqual(ttGeo.verticalRailEdge, .none)

        let ttSearchBar = DuoLayoutRect(x: 16.0, y: ttGeo.contentBelowStatusMinY, width: 646.0, height: 38.0)
        XCTAssertFalse(ttSearchBar.intersects(tabletop.hingeOcclusionRect))

        // 3F. Book Hover (951 × 678, Vertical Hinge 455..495)
        let book = DuoPostureLayoutMath.resolvePosture(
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
        let bkGeo = book.statusHeaderGeometry
        XCTAssertEqual(bkGeo.rowCenterY, 48.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.statusBandHeight, 44.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.topRowLeadingAvoidance, 20.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.topRowTrailingAvoidance, 116.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.verticalRailWidth, 56.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.verticalRailEdgeOffset, 20.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.verticalRailLowerBias, 0.62, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.leadingBackButtonSize, 44.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.contentBelowStatusMinY, 76.0, accuracy: 1e-6)
        XCTAssertEqual(bkGeo.verticalRailEdge, .trailing)

        let bookRightDetail = DuoLayoutRect(
            x: book.trailingPaneRect.minX,
            y: bkGeo.contentBelowStatusMinY,
            width: book.trailingPaneRect.width,
            height: 678.0 - bkGeo.contentBelowStatusMinY
        )
        let bookCameraCluster = DuoLayoutRect(x: 951.0 - 106.0, y: 26.0, width: 94.0, height: 44.0)
        XCTAssertFalse(bookRightDetail.intersects(book.hingeOcclusionRect))
        XCTAssertFalse(bookRightDetail.intersects(bookCameraCluster))
        XCTAssertFalse(bookRightDetail.intersects(book.verticalSideDockRect))
    }

    // MARK: - 4. Lower-Biased Vertical Rail Placement (0.62 Standard / 0.58 Compact Outer Landscape)

    func testV23VerticalSideDockLowerBiasPlacementSitsStrictlyBelowGeometricMidpoint() {
        let outerPortrait = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )
        // availableBand = 678 - 182 - (20 + 12) = 464pt; dockH = 310pt; spare = 154pt
        let opExpectedY = 182.0 + (464.0 - 310.0) * 0.62
        let opMidpointY = 182.0 + (464.0 - 310.0) * 0.50
        XCTAssertEqual(outerPortrait.verticalSideDockRect.minY, opExpectedY, accuracy: 1e-6)
        XCTAssertGreaterThan(outerPortrait.verticalSideDockRect.minY, opMidpointY)
        XCTAssertLessThanOrEqual(outerPortrait.verticalSideDockRect.maxY, 678.0 - 32.0 + 1e-6)

        let outerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 482.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: true,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )
        // availableBand = 482 - 96 - (20 + 8) = 358pt; dockH = 310pt; spare = 48pt
        let olExpectedY = 96.0 + (358.0 - 310.0) * 0.58
        let olMidpointY = 96.0 + (358.0 - 310.0) * 0.50
        XCTAssertEqual(outerLandscape.verticalSideDockRect.minY, olExpectedY, accuracy: 1e-6)
        XCTAssertGreaterThan(outerLandscape.verticalSideDockRect.minY, olMidpointY)
        XCTAssertLessThanOrEqual(outerLandscape.verticalSideDockRect.maxY, 482.0 - 28.0 + 1e-6)

        let innerLandscape = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )
        // availableBand = 678 - 136 - (20 + 12) = 510pt; dockH = 310pt; spare = 200pt
        let ilExpectedY = 136.0 + (510.0 - 310.0) * 0.62
        let ilMidpointY = 136.0 + (510.0 - 310.0) * 0.50
        XCTAssertEqual(innerLandscape.verticalSideDockRect.minY, ilExpectedY, accuracy: 1e-6)
        XCTAssertGreaterThan(innerLandscape.verticalSideDockRect.minY, ilMidpointY)
    }

    // MARK: - 5. Non-Duo Straight iPhone & iPad Zero Regression

    func testV23NonDuoPosturesKeepNeutralStatusHeaderGeometry() {
        let phone = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 393.0,
            boundsHeight: 852.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 59.0,
            safeAreaBottom: 34.0
        )
        XCTAssertEqual(phone.statusHeaderGeometry.verticalRailWidth, 0.0, accuracy: 1e-6)
        XCTAssertEqual(phone.statusHeaderGeometry.verticalRailEdge, .none)
        XCTAssertEqual(phone.statusHeaderGeometry.contentBelowStatusMinY, 0.0, accuracy: 1e-6)

        let pad = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 1180.0,
            boundsHeight: 820.0,
            isPadIdiom: true,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 24.0,
            safeAreaBottom: 20.0
        )
        XCTAssertEqual(pad.statusHeaderGeometry.verticalRailWidth, 0.0, accuracy: 1e-6)
        XCTAssertEqual(pad.statusHeaderGeometry.verticalRailEdge, .none)
        XCTAssertEqual(pad.statusHeaderGeometry.contentBelowStatusMinY, 0.0, accuracy: 1e-6)
    }
}
