// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — UIKit Form-Factor & iPhone Duo Posture Snapshot Projection

import MarcoIOSCore
import UIKit

public extension Notification.Name {
    static let marcoDevicePostureDidChange = Notification.Name("marco.device.posture.didChange")
}

/// UIKit-friendly `CGFloat` / `CGRect` projection of `DuoPostureMetrics`.
public struct MarcoPostureSnapshot: Equatable, Hashable, Sendable {
    public let metrics: DuoPostureMetrics

    public init(metrics: DuoPostureMetrics) {
        self.metrics = metrics
    }

    public var posture: MarcoDevicePosture { metrics.posture }
    public var partialFoldMode: DuoPartialFoldSplitMode { metrics.partialFoldMode }
    public var verticalBarEdge: DuoVerticalBarEdge { metrics.verticalBarEdge }
    public var reservedRegions: [DuoReservedRegion] { metrics.reservedRegions }

    public var bounds: CGRect { Self.cgRect(metrics.bounds) }
    public var hingeOcclusionRect: CGRect { Self.cgRect(metrics.hingeOcclusionRect) }
    public var leadingPaneRect: CGRect { Self.cgRect(metrics.leadingPaneRect) }
    public var trailingPaneRect: CGRect { Self.cgRect(metrics.trailingPaneRect) }
    public var detailTrailingPaneRect: CGRect { Self.cgRect(metrics.detailTrailingPaneRect) }
    public var topCinemaPaneRect: CGRect { Self.cgRect(metrics.topCinemaPaneRect) }
    public var bottomDeckPaneRect: CGRect { Self.cgRect(metrics.bottomDeckPaneRect) }
    public var topNavAnchorRect: CGRect { Self.cgRect(metrics.topNavAnchorRect) }
    public var singlePaneModalRect: CGRect { Self.cgRect(metrics.singlePaneModalRect) }
    public var topRightCameraReservedRect: CGRect { Self.cgRect(metrics.topRightCameraReservedRect) }
    public var bottomEdgeCameraReservedRect: CGRect { Self.cgRect(metrics.bottomEdgeCameraReservedRect) }
    public var verticalSideDockRect: CGRect { Self.cgRect(metrics.verticalSideDockRect) }

    public var horizontalContentMargin: CGFloat { CGFloat(metrics.horizontalContentMargin) }
    public var contentLeftInsetForVerticalDock: CGFloat { CGFloat(metrics.contentLeftInsetForVerticalDock) }
    public var contentRightInsetForVerticalDock: CGFloat { CGFloat(metrics.contentRightInsetForVerticalDock) }
    public var verticalSideDockTopClearance: CGFloat { CGFloat(metrics.verticalSideDockTopClearance) }
    public var verticalSideDockBottomClearance: CGFloat { CGFloat(metrics.verticalSideDockBottomClearance) }
    public var verticalSideDockCompactMode: Bool { metrics.verticalSideDockCompactMode }
    public var verticalSideDockCenterAxisFromEdge: CGFloat { CGFloat(metrics.verticalSideDockCenterAxisFromEdge) }
    public var verticalSideDockEdgeOffset: CGFloat { CGFloat(metrics.verticalSideDockEdgeOffset) }
    public var interfaceOrientationHint: DuoInterfaceOrientationHint { metrics.interfaceOrientationHint }
    public var topRowCenterY: CGFloat { CGFloat(metrics.topRowCenterY) }
    public var topRowLeadingAvoidance: CGFloat { CGFloat(metrics.topRowLeadingAvoidance) }
    public var topRowTrailingAvoidance: CGFloat { CGFloat(metrics.topRowTrailingAvoidance) }
    public var statusHeaderGeometry: DuoStatusHeaderGeometry { metrics.statusHeaderGeometry }
    public var statusBandHeight: CGFloat { CGFloat(metrics.statusHeaderGeometry.statusBandHeight) }
    public var verticalRailWidth: CGFloat { CGFloat(metrics.statusHeaderGeometry.verticalRailWidth) }
    public var verticalRailEdgeOffset: CGFloat { CGFloat(metrics.statusHeaderGeometry.verticalRailEdgeOffset) }
    public var verticalRailLowerBias: CGFloat { CGFloat(metrics.statusHeaderGeometry.verticalRailLowerBias) }
    public var verticalRailTopClearance: CGFloat { CGFloat(metrics.statusHeaderGeometry.verticalRailTopClearance) }
    public var verticalRailBottomClearance: CGFloat { CGFloat(metrics.statusHeaderGeometry.verticalRailBottomClearance) }
    public var leadingBackButtonSize: CGFloat { CGFloat(metrics.statusHeaderGeometry.leadingBackButtonSize) }
    public var contentBelowStatusMinY: CGFloat { CGFloat(metrics.statusHeaderGeometry.contentBelowStatusMinY) }
    public var topEdgeOcclusionUnionRect: CGRect { Self.cgRect(metrics.statusHeaderGeometry.topEdgeOcclusionUnionRect) }
    public var bottomEdgeOcclusionUnionRect: CGRect { Self.cgRect(metrics.statusHeaderGeometry.bottomEdgeOcclusionUnionRect) }
    public var hasBottomRightCameraAvoidance: Bool { metrics.statusHeaderGeometry.hasBottomRightCameraAvoidance }
    public var duoGridColumnsPerPane: Int { metrics.duoGridColumnsPerPane }
    public var evenGridColumns: Int { metrics.evenGridColumns }

    public var isPad: Bool { metrics.isPad }
    public var isDuoOuter: Bool { metrics.isDuoOuter }
    public var isDuoOuterCompact: Bool { metrics.isDuoOuterCompact }
    public var isDuoOuterLandscape: Bool { metrics.isDuoOuterLandscape }
    public var isDuoInnerLandscape: Bool { metrics.isDuoInnerLandscape }
    public var isDuoInnerPortrait: Bool { metrics.isDuoInnerPortrait }
    public var isDuoPartiallyFolded: Bool { metrics.isDuoPartiallyFolded }
    public var isDuoBook: Bool { metrics.isDuoBook }
    public var isDuoTabletop: Bool { metrics.isDuoTabletop }
    public var isDuoUnfoldedDualCabin: Bool { metrics.isDuoUnfoldedDualCabin }
    public var isAnyDuoPosture: Bool { metrics.isAnyDuoPosture }
    public var usesVerticalSideDock: Bool { metrics.usesVerticalSideDock }
    public var usesTopGlassCapsuleNav: Bool { metrics.usesTopGlassCapsuleNav }
    public var usesBottomFloatingDock: Bool { metrics.usesBottomFloatingDock }
    public var hasVerticalHinge: Bool { metrics.hasVerticalHinge }
    public var hasHorizontalCrease: Bool { metrics.hasHorizontalCrease }

    public func additionalLeadingInsetInsideSafeArea(
        physicalSafeLeft: CGFloat,
        defaultMargin: CGFloat? = nil
    ) -> CGFloat {
        CGFloat(
            metrics.additionalLeadingInsetInsideSafeArea(
                physicalSafeLeft: Double(physicalSafeLeft),
                defaultMargin: defaultMargin.map { Double($0) }
            )
        )
    }

    public func additionalTrailingInsetInsideSafeArea(
        physicalSafeRight: CGFloat,
        defaultMargin: CGFloat? = nil
    ) -> CGFloat {
        CGFloat(
            metrics.additionalTrailingInsetInsideSafeArea(
                physicalSafeRight: Double(physicalSafeRight),
                defaultMargin: defaultMargin.map { Double($0) }
            )
        )
    }

    private static func cgRect(_ rect: DuoLayoutRect) -> CGRect {
        CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}
