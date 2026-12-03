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
    public var topCinemaPaneRect: CGRect { Self.cgRect(metrics.topCinemaPaneRect) }
    public var bottomDeckPaneRect: CGRect { Self.cgRect(metrics.bottomDeckPaneRect) }
    public var topNavAnchorRect: CGRect { Self.cgRect(metrics.topNavAnchorRect) }
    public var singlePaneModalRect: CGRect { Self.cgRect(metrics.singlePaneModalRect) }
    public var topRightCameraReservedRect: CGRect { Self.cgRect(metrics.topRightCameraReservedRect) }
    public var verticalSideDockRect: CGRect { Self.cgRect(metrics.verticalSideDockRect) }

    public var horizontalContentMargin: CGFloat { CGFloat(metrics.horizontalContentMargin) }
    public var contentRightInsetForVerticalDock: CGFloat { CGFloat(metrics.contentRightInsetForVerticalDock) }
    public var duoGridColumnsPerPane: Int { metrics.duoGridColumnsPerPane }
    public var evenGridColumns: Int { metrics.evenGridColumns }

    public var isPad: Bool { metrics.isPad }
    public var isDuoOuter: Bool { metrics.isDuoOuter }
    public var isDuoInnerLandscape: Bool { metrics.isDuoInnerLandscape }
    public var isDuoInnerPortrait: Bool { metrics.isDuoInnerPortrait }
    public var isDuoPartiallyFolded: Bool { metrics.isDuoPartiallyFolded }
    public var isDuoBook: Bool { metrics.isDuoBook }
    public var isDuoTabletop: Bool { metrics.isDuoTabletop }
    public var isDuoUnfoldedDualCabin: Bool { metrics.isDuoUnfoldedDualCabin }
    public var usesVerticalSideDock: Bool { metrics.usesVerticalSideDock }
    public var usesTopGlassCapsuleNav: Bool { metrics.usesTopGlassCapsuleNav }
    public var usesBottomFloatingDock: Bool { metrics.usesBottomFloatingDock }
    public var hasVerticalHinge: Bool { metrics.hasVerticalHinge }
    public var hasHorizontalCrease: Bool { metrics.hasHorizontalCrease }

    private static func cgRect(_ rect: DuoLayoutRect) -> CGRect {
        CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}
