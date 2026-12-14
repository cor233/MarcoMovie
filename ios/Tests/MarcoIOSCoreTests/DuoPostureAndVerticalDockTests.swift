// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — Apple HIG iPhone Duo 5-Posture, Vertical Side Dock & Preview Mode Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

final class DuoPostureAndVerticalDockTests: XCTestCase {

    // MARK: - 1. Outer Cover Screen (duoOuterCompact) vs Standard iPhone

    func testDuoOuterCompactVerticalDockAndZeroStandardPhoneFalsePositive() {
        // Wide-short iPhone Duo outer cover display (e.g. 482x678, aspect ~0.71 >= 0.62)
        // Under V22 6-posture pixel-perfect layout, outer portrait activates the 56pt vertical side dock
        // centered at 48pt from the physical edge (`trailing = -20pt`), clears y >= 182pt, and hides bottom dock.
        let outer = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 482.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0
        )

        XCTAssertEqual(outer.posture, .duoOuterCompact)
        XCTAssertEqual(outer.partialFoldMode, .none)
        XCTAssertEqual(outer.verticalBarEdge, .trailing)
        XCTAssertTrue(outer.isDuoOuter)
        XCTAssertTrue(outer.usesVerticalSideDock)
        XCTAssertFalse(outer.usesBottomFloatingDock)
        XCTAssertFalse(outer.usesTopGlassCapsuleNav)
        XCTAssertFalse(outer.isDuoUnfoldedDualCabin)
        XCTAssertEqual(outer.evenGridColumns, 0)
        XCTAssertEqual(outer.verticalSideDockRect.width, DuoPostureLayoutMath.defaultVerticalDockWidth, accuracy: 1e-6)
        XCTAssertEqual(482.0 - outer.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(outer.verticalSideDockRect.minY, 182.0)
        XCTAssertEqual(outer.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)

        // Runtime-reflected verticalBarEdge == .trailing on a genuine wide-short Duo outer screen
        // (`460x720`, aspect ~0.639 >= 0.62) classifies .duoOuterCompact and keeps vertical side dock
        let reflectedOuter = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 460.0,
            boundsHeight: 720.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 48.0,
            safeAreaBottom: 20.0,
            detectedVerticalBarEdge: .trailing
        )
        XCTAssertEqual(reflectedOuter.posture, .duoOuterCompact)
        XCTAssertEqual(reflectedOuter.verticalBarEdge, .trailing)
        XCTAssertTrue(reflectedOuter.usesVerticalSideDock)
        XCTAssertFalse(reflectedOuter.usesBottomFloatingDock)
        XCTAssertEqual(reflectedOuter.verticalSideDockRect.width, DuoPostureLayoutMath.defaultVerticalDockWidth, accuracy: 1e-6)
        XCTAssertEqual(reflectedOuter.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)

        // Explicit top-right camera reserved region from reflection is preserved alongside vertical dock top clearance
        let customCamera = DuoLayoutRect(x: 400.0, y: 0.0, width: 80.0, height: 68.0)
        let withCameraRegion = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 480.0,
            boundsHeight: 680.0,
            isPadIdiom: false,
            horizontalRegular: false,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: 20.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: customCamera),
            ]
        )
        XCTAssertEqual(withCameraRegion.topRightCameraReservedRect, customCamera)
        XCTAssertTrue(withCameraRegion.usesVerticalSideDock)
        XCTAssertGreaterThanOrEqual(withCameraRegion.verticalSideDockRect.minY, 182.0)
        XCTAssertEqual(withCameraRegion.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)

        // Standard single-screen iPhones MUST remain .compactPhone with usesVerticalSideDock == false
        let standardPhones: [(Double, Double)] = [
            (393.0, 852.0), // iPhone 15/16 Pro (~0.461)
            (375.0, 667.0), // iPhone SE (~0.562)
            (440.0, 956.0), // iPhone 16 Pro Max (~0.460)
            (414.0, 896.0), // iPhone 11 (~0.462)
        ]
        for (w, h) in standardPhones {
            let phone = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: false,
                verticalCompact: false,
                safeAreaTop: 59.0,
                safeAreaBottom: 34.0
            )
            XCTAssertEqual(phone.posture, .compactPhone, "Standard iPhone \(w)x\(h) must stay .compactPhone")
            XCTAssertFalse(phone.usesVerticalSideDock)
            XCTAssertEqual(phone.verticalBarEdge, .none)
            XCTAssertTrue(phone.usesBottomFloatingDock)
            XCTAssertFalse(phone.usesTopGlassCapsuleNav)
            XCTAssertEqual(phone.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
        }
    }

    // MARK: - 2. Unfolded Inner Landscape (duoInnerLandscape)

    func testDuoInnerLandscapeKeepsRightVerticalDockAndDualCabinAvoidsDock() {
        let landscapeSizes: [(Double, Double)] = [
            (950.0, 678.0),
            (840.0, 680.0),
            (780.0, 780.0), // square w >= h stays inner landscape per Apple HIG
        ]

        for (w, h) in landscapeSizes {
            let metrics = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: w,
                boundsHeight: h,
                isPadIdiom: false,
                horizontalRegular: true,
                verticalCompact: false,
                safeAreaTop: 44.0,
                safeAreaBottom: 20.0,
                safeAreaRight: 0.0
            )

            XCTAssertEqual(metrics.posture, .duoInnerLandscape)
            XCTAssertEqual(metrics.partialFoldMode, .none)
            XCTAssertEqual(metrics.verticalBarEdge, .trailing)
            XCTAssertTrue(metrics.isDuoInnerLandscape)
            XCTAssertFalse(metrics.isDuoUnfoldedDualCabin, "Flat unfolded .duoInnerLandscape must render 100% full-bleed single stage (only isDuoBook splits)")
            XCTAssertTrue(metrics.usesVerticalSideDock, ".duoInnerLandscape must activate right-edge vertical dock")
            XCTAssertFalse(metrics.usesBottomFloatingDock)
            XCTAssertFalse(metrics.usesTopGlassCapsuleNav, ".duoInnerLandscape must never use top glass capsule nav")
            XCTAssertFalse(metrics.hasVerticalHinge)
            XCTAssertEqual(metrics.evenGridColumns, 4)
            XCTAssertEqual(metrics.topNavAnchorRect, .zero)

            // Right-edge 56pt vertical dock aligned to 48pt axis (`trailing = -20pt`), y >= 136pt
            XCTAssertEqual(metrics.verticalSideDockRect.width, DuoPostureLayoutMath.defaultVerticalDockWidth, accuracy: 1e-6)
            XCTAssertEqual(w - metrics.verticalSideDockRect.midX, 48.0, accuracy: 1e-6)
            XCTAssertGreaterThan(metrics.verticalSideDockRect.height, 120.0)
            XCTAssertGreaterThanOrEqual(metrics.verticalSideDockRect.minY, 136.0)
            XCTAssertLessThanOrEqual(metrics.verticalSideDockRect.maxX, w - DuoPostureLayoutMath.defaultVerticalDockTrailingMargin + 1e-6)
            XCTAssertEqual(metrics.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)

            // Full-bleed single stage (leadingPaneRect == bounds, trailingPaneRect == .zero)
            XCTAssertEqual(metrics.leadingPaneRect, metrics.bounds)
            XCTAssertEqual(metrics.trailingPaneRect, .zero)

            // Top-row trailing avoidance reserves V26 camera-hugging 116pt inner clearance
            let trailingAvoid = DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics)
            XCTAssertEqual(trailingAvoid, 116.0, accuracy: 1e-6)
        }
    }

    // MARK: - 3. Unfolded Inner Portrait (duoInnerPortrait)

    func testDuoInnerPortraitSwitchesBackToBottomFloatingDockWithEvenGrid() {
        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 680.0,
            boundsHeight: 840.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: 24.0
        )

        XCTAssertEqual(metrics.posture, .duoInnerPortrait)
        XCTAssertEqual(metrics.partialFoldMode, .none)
        XCTAssertEqual(metrics.verticalBarEdge, .none)
        XCTAssertTrue(metrics.isDuoInnerPortrait)
        XCTAssertFalse(metrics.usesTopGlassCapsuleNav, ".duoInnerPortrait must never use top glass capsule nav")
        XCTAssertTrue(metrics.usesBottomFloatingDock, ".duoInnerPortrait must use centered bottom floating dock (maxWidth 430pt)")
        XCTAssertFalse(metrics.usesVerticalSideDock)
        XCTAssertFalse(metrics.isDuoUnfoldedDualCabin)
        XCTAssertEqual(metrics.evenGridColumns, 4)
        XCTAssertEqual(metrics.verticalSideDockRect, .zero)
        XCTAssertEqual(metrics.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
        XCTAssertEqual(metrics.topNavAnchorRect, .zero)
        XCTAssertEqual(DuoPostureLayoutMath.duoInnerPortraitBottomDockMaxWidth, 430.0, accuracy: 1e-6)
        XCTAssertEqual(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(for: metrics), 116.0, accuracy: 1e-6)
    }

    // MARK: - 4. Partially Folded Tabletop (Simulated & Runtime-Reflected Horizontal Crease)

    func testDuoPartiallyFoldedTabletopSimulatedAndRuntimeReflectedCrease() {
        // 4A. Simulated duoTabletop
        let simulated = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: 20.0,
            simulatedOverride: .duoTabletop
        )
        XCTAssertEqual(simulated.posture, .duoPartiallyFolded)
        XCTAssertEqual(simulated.partialFoldMode, .tabletopHorizontal)
        XCTAssertTrue(simulated.isDuoPartiallyFolded)
        XCTAssertTrue(simulated.isDuoTabletop)
        XCTAssertTrue(simulated.hasHorizontalCrease)
        XCTAssertFalse(simulated.usesVerticalSideDock)
        XCTAssertTrue(simulated.usesBottomFloatingDock, "V22 Tabletop must mount centered bottom MarcoFloatingDockView")
        XCTAssertFalse(simulated.usesTopGlassCapsuleNav)

        let simSubOffset = DuoPostureLayoutMath.subtitleSafeBottomOffset(
            for: simulated,
            safeAreaBottom: 20.0,
            isHudVisible: true
        )
        let simSubBottomY = simulated.bounds.height - 20.0 - simSubOffset
        XCTAssertLessThanOrEqual(simSubBottomY, simulated.hingeOcclusionRect.minY - 16.0 + 1e-6)

        // 4B. Runtime-reflected horizontalFoldCrease region (NO simulatedOverride!)
        let reflectedCrease = DuoLayoutRect(x: 0.0, y: 455.0, width: 678.0, height: 40.0)
        let reflected = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 678.0,
            boundsHeight: 950.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 44.0,
            safeAreaBottom: 20.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .horizontalFoldCrease, rect: reflectedCrease),
            ]
        )
        XCTAssertEqual(reflected.posture, .duoPartiallyFolded)
        XCTAssertEqual(reflected.partialFoldMode, .tabletopHorizontal)
        XCTAssertTrue(reflected.isDuoTabletop)
        XCTAssertTrue(reflected.usesBottomFloatingDock)
        XCTAssertEqual(reflected.hingeOcclusionRect, reflectedCrease)
        XCTAssertEqual(reflected.topCinemaPaneRect.maxY, 455.0, accuracy: 1e-6)
        XCTAssertEqual(reflected.bottomDeckPaneRect.minY, 495.0, accuracy: 1e-6)

        let reflectedSubOffset = DuoPostureLayoutMath.subtitleSafeBottomOffset(
            for: reflected,
            safeAreaBottom: 20.0,
            isHudVisible: false
        )
        let reflectedSubBottomY = reflected.bounds.height - 20.0 - reflectedSubOffset
        XCTAssertLessThanOrEqual(reflectedSubBottomY, reflectedCrease.minY - 16.0 + 1e-6)
        XCTAssertLessThan(reflectedSubBottomY, reflected.topCinemaPaneRect.maxY)
    }

    // MARK: - 5. Partially Folded Book (Simulated & Runtime-Reflected Wider Vertical Hinge)

    func testDuoPartiallyFoldedBookVerticalSimulatedAndRuntimeReflectedHinge() {
        // 5A. Simulated duoBookFolded
        let simulated = DuoPostureLayoutMath.resolvePosture(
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
        XCTAssertEqual(simulated.posture, .duoPartiallyFolded)
        XCTAssertEqual(simulated.partialFoldMode, .bookVertical)
        XCTAssertTrue(simulated.isDuoBook)
        XCTAssertTrue(simulated.isDuoUnfoldedDualCabin)
        XCTAssertTrue(simulated.hasVerticalHinge)
        XCTAssertFalse(simulated.usesTopGlassCapsuleNav, "V22 Book posture retains vertical side dock instead of iPad top capsule")
        XCTAssertTrue(simulated.usesVerticalSideDock)
        XCTAssertEqual(simulated.verticalBarEdge, .trailing)
        XCTAssertEqual(simulated.evenGridColumns, 4)
        XCTAssertGreaterThanOrEqual(simulated.hingeOcclusionRect.width, 40.0)
        XCTAssertEqual(simulated.topNavAnchorRect, .zero)
        XCTAssertGreaterThanOrEqual(simulated.singlePaneModalRect.minX, simulated.trailingPaneRect.minX)
        XCTAssertLessThanOrEqual(simulated.singlePaneModalRect.maxX, simulated.trailingPaneRect.maxX)
        XCTAssertFalse(simulated.singlePaneModalRect.intersects(simulated.hingeOcclusionRect))
        XCTAssertFalse(simulated.singlePaneModalRect.intersects(simulated.verticalSideDockRect))

        // 5B. Runtime-reflected narrow verticalFoldHinge region (widened to at least 40pt!)
        let rawFoldHinge = DuoLayoutRect(x: 465.0, y: 0.0, width: 20.0, height: 678.0)
        let reflected = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: 950.0,
            boundsHeight: 678.0,
            isPadIdiom: false,
            horizontalRegular: true,
            verticalCompact: false,
            safeAreaTop: 0.0,
            safeAreaBottom: 20.0,
            safeAreaRight: 84.0,
            detectedReservedRegions: [
                DuoReservedRegion(kind: .verticalFoldHinge, rect: rawFoldHinge),
            ]
        )
        XCTAssertEqual(reflected.posture, .duoPartiallyFolded)
        XCTAssertEqual(reflected.partialFoldMode, .bookVertical)
        XCTAssertTrue(reflected.isDuoBook)
        XCTAssertTrue(reflected.usesVerticalSideDock)
        XCTAssertGreaterThanOrEqual(reflected.hingeOcclusionRect.width, 40.0)
        XCTAssertEqual(reflected.hingeOcclusionRect.midX, rawFoldHinge.midX, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(reflected.singlePaneModalRect.minX, reflected.hingeOcclusionRect.maxX)
        XCTAssertLessThanOrEqual(reflected.singlePaneModalRect.maxX, reflected.trailingPaneRect.maxX)
    }

    // MARK: - 6. All 6 Canonical -MarcoSimPosture CLI Arguments + Legacy Aliases

    func testAllFiveCanonicalSimPostureCLIArgsAndLegacyAliases() {
        let canonicalCases: [(String, MarcoSimulatedPostureOverride, MarcoDevicePosture)] = [
            ("duoOuter", .duoOuter, .duoOuterCompact),
            ("duoOuterLandscape", .duoOuterLandscape, .duoOuterLandscape),
            ("duoInnerLandscape", .duoInnerLandscape, .duoInnerLandscape),
            ("duoInnerPortrait", .duoInnerPortrait, .duoInnerPortrait),
            ("duoTabletop", .duoTabletop, .duoPartiallyFolded),
            ("duoBookFolded", .duoBookFolded, .duoPartiallyFolded),
        ]

        for (rawArg, expectedOverride, expectedPosture) in canonicalCases {
            XCTAssertEqual(
                MarcoSimulatedPostureOverride.parse(
                    arguments: ["MarcoMovieIOS", "-MarcoSimPosture", rawArg]
                ),
                expectedOverride
            )
            XCTAssertEqual(
                MarcoSimulatedPostureOverride.parse(
                    arguments: ["MarcoMovieIOS", "-MarcoSimPosture=\(rawArg.uppercased())"]
                ),
                expectedOverride
            )
            XCTAssertEqual(
                MarcoSimulatedPostureOverride.parse(rawValue: rawArg),
                expectedOverride
            )

            let resolved = DuoPostureLayoutMath.resolvePosture(
                boundsWidth: 482.0,
                boundsHeight: 678.0,
                isPadIdiom: false,
                horizontalRegular: false,
                verticalCompact: false,
                safeAreaTop: 0.0,
                safeAreaBottom: 20.0,
                simulatedOverride: expectedOverride
            )
            XCTAssertEqual(resolved.posture, expectedPosture)
        }

        // Legacy compatibility aliases
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoBook"), .duoBookFolded)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoTabletop"), .duoTabletop)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "iphoneDuoFolded"), .compactPhone)
        XCTAssertEqual(MarcoSimulatedPostureOverride.parse(rawValue: "compactPhone"), .compactPhone)
        XCTAssertNil(MarcoSimulatedPostureOverride.parse(rawValue: "auto"))
    }

    // MARK: - 7. PlaybackPreferences.duoPosturePreviewMode Codable & Legacy JSON Compatibility

    func testPlaybackPreferencesDuoPosturePreviewModeCodableAndLegacyDecode() throws {
        // Default is "auto"
        let defaults = PlaybackPreferences()
        XCTAssertEqual(defaults.duoPosturePreviewMode, "auto")

        // Round-trip every canonical Settings preview mode
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for mode in PlaybackPreferences.supportedDuoPosturePreviewModes {
            let prefs = PlaybackPreferences(duoPosturePreviewMode: mode)
            XCTAssertEqual(prefs.duoPosturePreviewMode, mode)
            let data = try encoder.encode(prefs)
            let decoded = try decoder.decode(PlaybackPreferences.self, from: data)
            XCTAssertEqual(decoded.duoPosturePreviewMode, mode)
        }

        // Legacy JSON missing duoPosturePreviewMode cleanly defaults to "auto"
        let legacyJson = """
        {
          "playSpeed": 1.25,
          "autoNext": false,
          "defaultAspectMode": "fill"
        }
        """
        let legacyDecoded = try decoder.decode(
            PlaybackPreferences.self,
            from: Data(legacyJson.utf8)
        )
        XCTAssertEqual(legacyDecoded.playSpeed, 1.25, accuracy: 1e-6)
        XCTAssertFalse(legacyDecoded.autoNext)
        XCTAssertEqual(legacyDecoded.defaultAspectMode, "fill")
        XCTAssertEqual(legacyDecoded.duoPosturePreviewMode, "auto")

        // Invalid or empty value safely normalizes to "auto"
        let normalizedInvalid = PlaybackPreferences(duoPosturePreviewMode: "invalidMode")
        XCTAssertEqual(normalizedInvalid.duoPosturePreviewMode, "auto")
    }
}
