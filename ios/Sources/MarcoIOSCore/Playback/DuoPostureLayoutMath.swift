// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — Pure-Swift iPhone Duo & iPad Form-Factor Posture Geometry

import Foundation

/// Pure-Foundation rectangle expressed in points (`Double`) for foldable Duo & iPad posture math.
/// Intentionally avoids `UIKit` / `CoreGraphics` so `MarcoIOSCore` builds cleanly on macOS `swift test`.
public struct DuoLayoutRect: Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public static let zero = DuoLayoutRect(x: 0.0, y: 0.0, width: 0.0, height: 0.0)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var isEmpty: Bool { width <= 0.0 || height <= 0.0 }

    /// Strict interior overlap check matching `CGRect.intersects` (touching edges do not intersect).
    public func intersects(_ other: DuoLayoutRect) -> Bool {
        guard !isEmpty, !other.isEmpty else { return false }
        return minX < other.maxX
            && maxX > other.minX
            && minY < other.maxY
            && maxY > other.minY
    }

    /// Bounding box union of two rectangles, returning the non-empty operand when one is empty.
    public func union(_ other: DuoLayoutRect) -> DuoLayoutRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let uMinX = min(minX, other.minX)
        let uMinY = min(minY, other.minY)
        let uMaxX = max(maxX, other.maxX)
        let uMaxY = max(maxY, other.maxY)
        return DuoLayoutRect(
            x: uMinX,
            y: uMinY,
            width: max(0.0, uMaxX - uMinX),
            height: max(0.0, uMaxY - uMinY)
        )
    }
}

/// Platform-agnostic interface orientation policy resolved from device idiom and Duo posture.
/// Maps directly onto `UIInterfaceOrientationMask` in `RootNavigationCoordinator`:
/// - `.all`: iPadOS & Apple Silicon Mac
/// - `.allButUpsideDown`: All 6 iPhone Duo postures (including folded outer portrait/landscape rotation)
/// - `.portrait`: Standard single-screen straight iPhone
public enum DuoSupportedOrientationPolicy: String, CaseIterable, Hashable, Sendable {
    case portrait
    case allButUpsideDown
    case all
}

/// Platform-agnostic interface orientation hint mapped from `UIWindowScene.interfaceOrientation`
/// so `MarcoIOSCore` can detect hardware bottom-right camera avoidance on rotated/hovering iPhone Duo
/// without importing `UIKit`.
public enum DuoInterfaceOrientationHint: String, CaseIterable, Hashable, Sendable {
    case unknown
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight
}

/// Calibrated iOS 27.1+ iPhone Duo top status-bar, camera-axis, and vertical rail geometry ruler.
public struct DuoStatusHeaderGeometry: Equatable, Hashable, Sendable {
    /// Target centerY (points from physical top edge) aligned with hardware camera / Wi-Fi / clock status axis
    /// (`48pt` outer portrait, unfolded inner & hover — symmetric with the `48pt` right vertical rail axis; `40pt` compact outer landscape).
    public let rowCenterY: Double
    /// Status / camera band height (`54pt` outer portrait, `46pt` outer landscape, `44pt` inner & hover).
    public let statusBandHeight: Double
    /// Row-1 leading edge avoidance from physical leading edge (`20pt` standard; mirrored when `verticalRailEdge == .leading`).
    public let topRowLeadingAvoidance: Double
    /// Row-1 trailing edge avoidance from physical trailing edge (`208pt` outer portrait, `156pt` inner/hover, `100pt` outer landscape dock edge, or wider from `.occlusion` union).
    public let topRowTrailingAvoidance: Double
    /// Vertical side rail width (`56pt` standard, `52pt` compact outer landscape, `0pt` when no vertical rail).
    public let verticalRailWidth: Double
    /// Physical center axis distance (points from attached screen edge) locking vertical rails to the `48pt` camera axis.
    public let verticalRailCenterAxisFromEdge: Double
    /// Outer margin from attached physical edge (`20pt` for 56pt rail, `22pt` for 52pt rail).
    public let verticalRailEdgeOffset: Double
    /// Lower-weighted thumb-zone vertical bias inside the safe vertical rail band (`0.62` standard, `0.58` compact outer landscape, `0.38` when avoiding bottom-right camera).
    public let verticalRailLowerBias: Double
    /// Minimum top clearance (points from physical top edge) for vertical rails (`182pt` outer portrait, `96pt` outer landscape, `136pt` inner/book, expanded by `.occlusion` union).
    public let verticalRailTopClearance: Double
    /// Top-left `<` back button diameter (`48pt` outer portrait, `44pt` outer landscape & inner/hover).
    public let leadingBackButtonSize: Double
    /// Minimum Y (points from physical top edge) below the status/camera band for search bars & secondary content (`88pt` outer portrait, `76pt` outer landscape, `78pt` inner/hover, expanded by `.occlusion` union).
    public let contentBelowStatusMinY: Double
    /// Bounding union of ALL active top-edge `.occlusion` reserved regions (`.zero` when none reported).
    public let topEdgeOcclusionUnionRect: DuoLayoutRect
    /// Physical edge (`.leading` / `.trailing` / `.none`) hosting the vertical camera/status rail.
    public let verticalRailEdge: DuoVerticalBarEdge
    /// Whether the posture uses compact outer-landscape rail density (`52pt` width, `0.58` lower bias).
    public let isCompactRailDensity: Bool
    /// Minimum bottom clearance (points from physical bottom edge) for vertical rails (`>= 104pt` inner/book, `>= 90pt` outer landscape when avoiding bottom-right camera, expanded by bottom `.occlusion` union).
    public let verticalRailBottomClearance: Double
    /// Bounding union of ALL active lower-half (`.bottomEdgeCameraOcclusion`) reserved regions (`.zero` when none reported).
    public let bottomEdgeOcclusionUnionRect: DuoLayoutRect
    /// Whether bottom-right hardware camera avoidance is active (either live bottom `.occlusion` or rotated landscape-left trailing-rail orientation).
    public let hasBottomRightCameraAvoidance: Bool

    public static let standardNone = DuoStatusHeaderGeometry(
        rowCenterY: 0.0,
        statusBandHeight: 44.0,
        topRowLeadingAvoidance: 16.0,
        topRowTrailingAvoidance: 16.0,
        verticalRailWidth: 0.0,
        verticalRailCenterAxisFromEdge: 48.0,
        verticalRailEdgeOffset: 0.0,
        verticalRailLowerBias: 0.62,
        verticalRailTopClearance: 0.0,
        leadingBackButtonSize: 40.0,
        contentBelowStatusMinY: 0.0,
        topEdgeOcclusionUnionRect: .zero,
        verticalRailEdge: .none,
        isCompactRailDensity: false,
        verticalRailBottomClearance: 0.0,
        bottomEdgeOcclusionUnionRect: .zero,
        hasBottomRightCameraAvoidance: false
    )

    public init(
        rowCenterY: Double,
        statusBandHeight: Double,
        topRowLeadingAvoidance: Double,
        topRowTrailingAvoidance: Double,
        verticalRailWidth: Double,
        verticalRailCenterAxisFromEdge: Double = 48.0,
        verticalRailEdgeOffset: Double,
        verticalRailLowerBias: Double,
        verticalRailTopClearance: Double,
        leadingBackButtonSize: Double,
        contentBelowStatusMinY: Double,
        topEdgeOcclusionUnionRect: DuoLayoutRect = .zero,
        verticalRailEdge: DuoVerticalBarEdge = .none,
        isCompactRailDensity: Bool = false,
        verticalRailBottomClearance: Double = 0.0,
        bottomEdgeOcclusionUnionRect: DuoLayoutRect = .zero,
        hasBottomRightCameraAvoidance: Bool = false
    ) {
        self.rowCenterY = rowCenterY
        self.statusBandHeight = statusBandHeight
        self.topRowLeadingAvoidance = topRowLeadingAvoidance
        self.topRowTrailingAvoidance = topRowTrailingAvoidance
        self.verticalRailWidth = verticalRailWidth
        self.verticalRailCenterAxisFromEdge = verticalRailCenterAxisFromEdge
        self.verticalRailEdgeOffset = verticalRailEdgeOffset
        self.verticalRailLowerBias = verticalRailLowerBias
        self.verticalRailTopClearance = verticalRailTopClearance
        self.leadingBackButtonSize = leadingBackButtonSize
        self.contentBelowStatusMinY = contentBelowStatusMinY
        self.topEdgeOcclusionUnionRect = topEdgeOcclusionUnionRect
        self.verticalRailEdge = verticalRailEdge
        self.isCompactRailDensity = isCompactRailDensity
        self.verticalRailBottomClearance = verticalRailBottomClearance
        self.bottomEdgeOcclusionUnionRect = bottomEdgeOcclusionUnionRect
        self.hasBottomRightCameraAvoidance = hasBottomRightCameraAvoidance
    }
}

/// Edge where the Apple HIG iPhone Duo vertical Liquid Glass control bar is docked.
public enum DuoVerticalBarEdge: String, CaseIterable, Hashable, Sendable {
    case none
    case leading
    case trailing
}

/// Fold split orientation when an iPhone Duo is in `.duoPartiallyFolded` posture.
public enum DuoPartialFoldSplitMode: String, CaseIterable, Hashable, Sendable {
    case none
    case tabletopHorizontal
    case bookVertical
}

/// Semantic classification of hardware reserved/occlusion regions reported by foldable displays.
public enum DuoReservedRegionKind: String, CaseIterable, Hashable, Sendable {
    case topRightCameraOrDynamicIsland
    case bottomEdgeCameraOcclusion
    case horizontalFoldCrease
    case verticalFoldHinge
}

/// Geometry descriptor for a display-reserved region (camera cutout, Dynamic Island, fold crease, or hinge).
public struct DuoReservedRegion: Equatable, Hashable, Sendable {
    public let kind: DuoReservedRegionKind
    public let rect: DuoLayoutRect

    public init(kind: DuoReservedRegionKind, rect: DuoLayoutRect) {
        self.kind = kind
        self.rect = rect
    }
}

/// Pure-Swift editorial Hero typography and page-indicator alignment contract across iPhone,
/// foldable iPhone Duo (all 6 postures), and iPadOS.
public struct DuoHeroEditorialLayoutSpec: Equatable, Hashable, Sendable {
    public let isLeftAligned: Bool
    public let leadingMargin: Double
    public let trailingMargin: Double
    public let maxTitleWidth: Double
    public let maxTitleHeight: Double
    public let fallbackMaxFontSize: Double
    public let alignPageIndicatorLeading: Bool

    public init(
        isLeftAligned: Bool,
        leadingMargin: Double,
        trailingMargin: Double,
        maxTitleWidth: Double,
        maxTitleHeight: Double,
        fallbackMaxFontSize: Double,
        alignPageIndicatorLeading: Bool
    ) {
        self.isLeftAligned = isLeftAligned
        self.leadingMargin = leadingMargin
        self.trailingMargin = trailingMargin
        self.maxTitleWidth = maxTitleWidth
        self.maxTitleHeight = maxTitleHeight
        self.fallbackMaxFontSize = fallbackMaxFontSize
        self.alignPageIndicatorLeading = alignPageIndicatorLeading
    }
}

/// Physical or simulated form-factor posture for iPhone, foldable iPhone Duo (6 postures), and iPadOS.
public enum MarcoDevicePosture: String, CaseIterable, Hashable, Sendable {
    /// Standard single-screen iPhone.
    case compactPhone
    /// 1. iPhone Duo folded outer cover screen in portrait (vertical Liquid Glass dock along 48pt status axis).
    case duoOuterCompact
    /// 2. iPhone Duo folded outer cover screen in landscape (compact 52pt vertical dock mirrored to `.leading`/`.trailing`).
    case duoOuterLandscape
    /// 3. iPhone Duo unfolded inner screen in landscape (`phone + regular×regular`, `width >= height`):
    /// vertical Liquid Glass dock aligned to 48pt status axis + full-bleed Hero + 4-column grid.
    case duoInnerLandscape
    /// 4. iPhone Duo unfolded inner screen in portrait (`phone + regular×regular`, `height > width`):
    /// centered bottom floating capsule dock (maxWidth 430pt) + 2:3 non-collage portrait Hero + 148pt top-right avoidance.
    case duoInnerPortrait
    /// 5 & 6. iPhone Duo partially folded (Tabletop horizontal crease `y=455..495pt` OR Book vertical hinge `x=455..495pt`,
    /// distinguished by `DuoPostureMetrics.partialFoldMode`).
    case duoPartiallyFolded
    /// Portrait iPad canvas.
    case padPortrait
    /// Landscape iPad canvas.
    case padLandscape
}

/// Launch-argument / environment / test-harness override for deterministic iPhone Duo postures.
public enum MarcoSimulatedPostureOverride: String, CaseIterable, Hashable, Sendable {
    case duoOuter = "duoOuter"
    case duoOuterLandscape = "duoOuterLandscape"
    case duoInnerLandscape = "duoInnerLandscape"
    case duoInnerPortrait = "duoInnerPortrait"
    case duoTabletop = "duoTabletop"
    case duoBookFolded = "duoBookFolded"
    case compactPhone = "compactPhone"

    // MARK: - Backward-Compatible Legacy Aliases

    public static let iphoneDuoBook: MarcoSimulatedPostureOverride = .duoBookFolded
    public static let iphoneDuoTabletop: MarcoSimulatedPostureOverride = .duoTabletop
    public static let iphoneDuoFolded: MarcoSimulatedPostureOverride = .compactPhone
    public static let duoOuterCompact: MarcoSimulatedPostureOverride = .duoOuter

    /// Parses canonical names (`duoOuter`, `duoOuterLandscape`, `duoInnerLandscape`, `duoInnerPortrait`,
    /// `duoTabletop`, `duoBookFolded`, `compactPhone`) and legacy aliases (`iphoneDuoBook`, `iphoneDuoTabletop`,
    /// `iphoneDuoFolded`, `duoOuterCompact`) case-insensitively. `"auto"` or empty strings resolve to `nil`.
    public static func parse(rawValue: String) -> MarcoSimulatedPostureOverride? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if lowered == "auto" {
            return nil
        }
        if let exact = MarcoSimulatedPostureOverride(rawValue: trimmed) {
            return exact
        }
        for candidate in Self.allCases {
            if candidate.rawValue.lowercased() == lowered {
                return candidate
            }
        }
        switch lowered {
        case "iphoneduobook", "duobook", "duobookdualvertical":
            return .duoBookFolded
        case "iphoneduotabletop", "duotabletophorizontal":
            return .duoTabletop
        case "iphoneduofolded":
            return .compactPhone
        case "duooutercompact", "duoouterportrait", "outerportrait":
            return .duoOuter
        case "duoouterland", "outerlandscape", "duoouterhorizontal":
            return .duoOuterLandscape
        default:
            return nil
        }
    }

    /// Parses `-MarcoSimPosture <val>`, `-MarcoSimPosture=<val>`, or `MARCO_SIM_POSTURE` environment variable.
    /// Command-line arguments take precedence over environment variables. Matching is case-insensitive.
    public static func parse(
        arguments: [String],
        environment: [String: String] = [:]
    ) -> MarcoSimulatedPostureOverride? {
        var resolvedFromArgs: MarcoSimulatedPostureOverride?
        var explicitAutoFromArgs = false
        var idx = 0

        func consumeArgValue(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased() == "auto" {
                explicitAutoFromArgs = true
                resolvedFromArgs = nil
                return
            }
            if let parsed = parse(rawValue: trimmed) {
                explicitAutoFromArgs = false
                resolvedFromArgs = parsed
            }
        }

        while idx < arguments.count {
            let arg = arguments[idx]
            if arg == "-MarcoSimPosture" || arg == "--MarcoSimPosture" {
                if idx + 1 < arguments.count {
                    consumeArgValue(arguments[idx + 1])
                    idx += 2
                    continue
                }
            } else if arg.hasPrefix("-MarcoSimPosture=") {
                let raw = String(arg.dropFirst("-MarcoSimPosture=".count))
                consumeArgValue(raw)
            } else if arg.hasPrefix("--MarcoSimPosture=") {
                let raw = String(arg.dropFirst("--MarcoSimPosture=".count))
                consumeArgValue(raw)
            } else if let eqIndex = arg.firstIndex(of: "=") {
                let flag = String(arg[..<eqIndex]).lowercased()
                if flag == "-marcosimposture" || flag == "--marcosimposture" {
                    let raw = String(arg[arg.index(after: eqIndex)...])
                    consumeArgValue(raw)
                }
            } else {
                let loweredFlag = arg.lowercased()
                if loweredFlag == "-marcosimposture" || loweredFlag == "--marcosimposture" {
                    if idx + 1 < arguments.count {
                        consumeArgValue(arguments[idx + 1])
                        idx += 2
                        continue
                    }
                }
            }
            idx += 1
        }

        if explicitAutoFromArgs {
            return nil
        }
        if let resolvedFromArgs {
            return resolvedFromArgs
        }

        if let envVal = environment["MARCO_SIM_POSTURE"] {
            if envVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "auto" {
                return nil
            }
            if let parsed = parse(rawValue: envVal) {
                return parsed
            }
        }
        for (key, value) in environment where key.uppercased() == "MARCO_SIM_POSTURE" {
            if value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "auto" {
                return nil
            }
            if let parsed = parse(rawValue: value) {
                return parsed
            }
        }
        return nil
    }
}

/// Complete resolved geometry snapshot for a given window size, idiom, safe areas, reserved regions, and posture.
public struct DuoPostureMetrics: Equatable, Hashable, Sendable {
    public let posture: MarcoDevicePosture
    public let bounds: DuoLayoutRect
    public let hingeOcclusionRect: DuoLayoutRect
    public let leadingPaneRect: DuoLayoutRect
    public let trailingPaneRect: DuoLayoutRect
    public let topCinemaPaneRect: DuoLayoutRect
    public let bottomDeckPaneRect: DuoLayoutRect
    public let topNavAnchorRect: DuoLayoutRect
    public let singlePaneModalRect: DuoLayoutRect
    public let horizontalContentMargin: Double
    public let duoGridColumnsPerPane: Int
    public let partialFoldMode: DuoPartialFoldSplitMode
    public let verticalBarEdge: DuoVerticalBarEdge
    public let reservedRegions: [DuoReservedRegion]
    public let topRightCameraReservedRect: DuoLayoutRect
    public let verticalSideDockRect: DuoLayoutRect
    public let contentRightInsetForVerticalDock: Double
    public let evenGridColumns: Int
    /// Leading-side effective clearance (`max(safeLeft, 84) + 16`) when `verticalBarEdge == .leading`.
    public let contentLeftInsetForVerticalDock: Double
    /// Required vertical dock top clearance (`y >= 182` outer portrait, `>= 96` outer landscape, `>= 136` inner landscape/book).
    public let verticalSideDockTopClearance: Double
    /// Compact density mode (`true` on `.duoOuterLandscape`: 52pt dock width, 36pt buttons, total height <= 310pt).
    public let verticalSideDockCompactMode: Bool
    /// Vertical dock center-axis distance from its attached physical screen edge (48pt).
    public let verticalSideDockCenterAxisFromEdge: Double
    /// Row-1 controls target centerY from physical top edge aligned with calibrated hardware camera/status axis (`46`/`40`/`43pt`).
    public let topRowCenterY: Double
    /// Row-1 leading edge avoidance from physical leading edge (`20pt` standard; mirrored when `verticalBarEdge == .leading`).
    public let topRowLeadingAvoidance: Double
    /// Row-1 trailing edge avoidance from physical trailing edge (`208pt` outer portrait / `156pt` inner & hover / `100pt` outer landscape dock edge).
    public let topRowTrailingAvoidance: Double
    /// Book mode right pane rect when the right vertical dock is collapsed (e.g. VideoDetail `495..927pt`).
    public let detailTrailingPaneRect: DuoLayoutRect
    /// Calibrated iOS 27.1+ Duo status header, camera-axis, and vertical rail geometry ruler.
    public let statusHeaderGeometry: DuoStatusHeaderGeometry
    /// Required vertical dock bottom clearance (points from physical bottom edge; `>= 104pt` inner/book, `>= 90pt` outer landscape under bottom-right camera avoidance).
    public let verticalSideDockBottomClearance: Double
    /// Bounding union of active lower-half (`.bottomEdgeCameraOcclusion`) hardware camera occlusions (`.zero` when none reported).
    public let bottomEdgeCameraReservedRect: DuoLayoutRect
    /// Interface orientation hint captured from `UIWindowScene.interfaceOrientation` (`.unknown` when unavailable).
    public let interfaceOrientationHint: DuoInterfaceOrientationHint

    public init(
        posture: MarcoDevicePosture,
        bounds: DuoLayoutRect,
        hingeOcclusionRect: DuoLayoutRect,
        leadingPaneRect: DuoLayoutRect,
        trailingPaneRect: DuoLayoutRect,
        topCinemaPaneRect: DuoLayoutRect,
        bottomDeckPaneRect: DuoLayoutRect,
        topNavAnchorRect: DuoLayoutRect,
        singlePaneModalRect: DuoLayoutRect,
        horizontalContentMargin: Double,
        duoGridColumnsPerPane: Int,
        partialFoldMode: DuoPartialFoldSplitMode = .none,
        verticalBarEdge: DuoVerticalBarEdge = .none,
        reservedRegions: [DuoReservedRegion] = [],
        topRightCameraReservedRect: DuoLayoutRect = .zero,
        verticalSideDockRect: DuoLayoutRect = .zero,
        contentRightInsetForVerticalDock: Double = 0.0,
        evenGridColumns: Int = 0,
        contentLeftInsetForVerticalDock: Double = 0.0,
        verticalSideDockTopClearance: Double = 0.0,
        verticalSideDockCompactMode: Bool = false,
        verticalSideDockCenterAxisFromEdge: Double = DuoPostureLayoutMath.verticalDockCenterAxisFromEdge,
        topRowCenterY: Double = 0.0,
        topRowLeadingAvoidance: Double = 0.0,
        topRowTrailingAvoidance: Double = 0.0,
        detailTrailingPaneRect: DuoLayoutRect = .zero,
        statusHeaderGeometry: DuoStatusHeaderGeometry? = nil,
        verticalSideDockBottomClearance: Double = 0.0,
        bottomEdgeCameraReservedRect: DuoLayoutRect = .zero,
        interfaceOrientationHint: DuoInterfaceOrientationHint = .unknown
    ) {
        self.posture = posture
        self.bounds = bounds
        self.hingeOcclusionRect = hingeOcclusionRect
        self.leadingPaneRect = leadingPaneRect
        self.trailingPaneRect = trailingPaneRect
        self.topCinemaPaneRect = topCinemaPaneRect
        self.bottomDeckPaneRect = bottomDeckPaneRect
        self.topNavAnchorRect = topNavAnchorRect
        self.singlePaneModalRect = singlePaneModalRect
        self.horizontalContentMargin = horizontalContentMargin
        self.duoGridColumnsPerPane = duoGridColumnsPerPane
        self.partialFoldMode = partialFoldMode
        self.verticalBarEdge = verticalBarEdge
        self.reservedRegions = reservedRegions
        self.topRightCameraReservedRect = topRightCameraReservedRect
        self.verticalSideDockRect = verticalSideDockRect
        self.contentRightInsetForVerticalDock = contentRightInsetForVerticalDock
        self.evenGridColumns = evenGridColumns
        self.contentLeftInsetForVerticalDock = contentLeftInsetForVerticalDock
        self.verticalSideDockTopClearance = verticalSideDockTopClearance
        self.verticalSideDockCompactMode = verticalSideDockCompactMode
        self.verticalSideDockCenterAxisFromEdge = verticalSideDockCenterAxisFromEdge
        let resolvedStatusHeader = statusHeaderGeometry ?? DuoPostureLayoutMath.makeStatusHeaderGeometry(
            posture: posture,
            partialFoldMode: partialFoldMode,
            bounds: bounds,
            verticalBarEdge: verticalBarEdge,
            topRowCenterY: topRowCenterY,
            topRowLeadingAvoidance: topRowLeadingAvoidance,
            topRowTrailingAvoidance: topRowTrailingAvoidance,
            verticalSideDockTopClearance: verticalSideDockTopClearance,
            verticalSideDockCompactMode: verticalSideDockCompactMode,
            topEdgeOcclusionUnionRect: topRightCameraReservedRect,
            verticalSideDockBottomClearance: verticalSideDockBottomClearance,
            bottomEdgeOcclusionUnionRect: bottomEdgeCameraReservedRect,
            interfaceOrientation: interfaceOrientationHint,
            reservedRegions: reservedRegions
        )
        self.topRowCenterY = resolvedStatusHeader.rowCenterY > 0.0 ? resolvedStatusHeader.rowCenterY : topRowCenterY
        self.topRowLeadingAvoidance = topRowLeadingAvoidance
        self.topRowTrailingAvoidance = topRowTrailingAvoidance
        self.detailTrailingPaneRect = detailTrailingPaneRect
        self.statusHeaderGeometry = resolvedStatusHeader
        self.verticalSideDockBottomClearance = resolvedStatusHeader.verticalRailBottomClearance > 0.0
            ? max(verticalSideDockBottomClearance, resolvedStatusHeader.verticalRailBottomClearance)
            : verticalSideDockBottomClearance
        self.bottomEdgeCameraReservedRect = bottomEdgeCameraReservedRect
        self.interfaceOrientationHint = interfaceOrientationHint
    }

    public var isPad: Bool {
        posture == .padPortrait || posture == .padLandscape
    }

    public var isDuoOuter: Bool {
        posture == .duoOuterCompact || posture == .duoOuterLandscape
    }

    public var isDuoOuterCompact: Bool {
        posture == .duoOuterCompact
    }

    public var isDuoOuterLandscape: Bool {
        posture == .duoOuterLandscape
    }

    public var isDuoInnerLandscape: Bool {
        posture == .duoInnerLandscape
    }

    public var isDuoInnerPortrait: Bool {
        posture == .duoInnerPortrait
    }

    public var isDuoPartiallyFolded: Bool {
        posture == .duoPartiallyFolded
    }

    public var isDuoBook: Bool {
        posture == .duoPartiallyFolded && partialFoldMode == .bookVertical
    }

    public var isDuoTabletop: Bool {
        posture == .duoPartiallyFolded && partialFoldMode == .tabletopHorizontal
    }

    public var isDuoUnfoldedDualCabin: Bool {
        isDuoBook
    }

    public var isAnyDuoPosture: Bool {
        isDuoOuter || isDuoInnerLandscape || isDuoInnerPortrait || isDuoPartiallyFolded
    }

    /// V22/V23: Outer portrait, outer landscape, inner landscape, and Book folded all anchor the vertical side dock
    /// along the 48pt status-bar / camera axis (`.leading` or `.trailing`).
    public var usesVerticalSideDock: Bool {
        posture == .duoOuterCompact
            || posture == .duoOuterLandscape
            || posture == .duoInnerLandscape
            || isDuoBook
    }

    /// V22/V23: Standard compact iPhone, unfolded inner portrait, and Tabletop (laptop hover) use the centered
    /// bottom floating dock (maxWidth 430pt). Outer portrait/landscape NEVER show the bottom floating dock.
    public var usesBottomFloatingDock: Bool {
        posture == .compactPhone
            || posture == .duoInnerPortrait
            || isDuoTabletop
    }

    /// V22/V23: Top floating glass capsule navigation belongs exclusively to iPadOS (`padPortrait` / `padLandscape`).
    public var usesTopGlassCapsuleNav: Bool {
        posture == .padPortrait || posture == .padLandscape
    }

    public var hasVerticalHinge: Bool {
        isDuoBook
    }

    public var hasHorizontalCrease: Bool {
        isDuoTabletop
    }

    /// Distance from the attached physical screen edge to the outer edge of the vertical dock
    /// (`20pt` for standard 56pt dock, `22pt` for compact 52pt dock -> exact 48pt center axis).
    public var verticalSideDockEdgeOffset: Double {
        guard usesVerticalSideDock, verticalSideDockRect.width > 0.0 else { return 0.0 }
        return max(4.0, verticalSideDockCenterAxisFromEdge - verticalSideDockRect.width * 0.5)
    }

    /// Non-double-indented leading inset inside `safeAreaLayoutGuide` so total physical clearance equals
    /// `max(physicalSafeLeft, 84) + 16` when `verticalBarEdge == .leading`.
    public func additionalLeadingInsetInsideSafeArea(
        physicalSafeLeft: Double,
        defaultMargin: Double? = nil
    ) -> Double {
        let baseMargin = defaultMargin ?? horizontalContentMargin
        let safeLeft = max(0.0, physicalSafeLeft.isFinite ? physicalSafeLeft : 0.0)
        guard usesVerticalSideDock, verticalBarEdge == .leading else {
            return baseMargin
        }
        let targetPhysical = max(contentLeftInsetForVerticalDock, max(safeLeft, DuoPostureLayoutMath.defaultVerticalDockPhysicalBandWidth) + DuoPostureLayoutMath.defaultVerticalDockContentGap)
        return max(DuoPostureLayoutMath.defaultVerticalDockContentGap, targetPhysical - safeLeft)
    }

    /// Non-double-indented trailing inset inside `safeAreaLayoutGuide` so total physical clearance equals
    /// `max(physicalSafeRight, 84) + 16` when `verticalBarEdge == .trailing`.
    public func additionalTrailingInsetInsideSafeArea(
        physicalSafeRight: Double,
        defaultMargin: Double? = nil
    ) -> Double {
        let baseMargin = defaultMargin ?? horizontalContentMargin
        let safeRight = max(0.0, physicalSafeRight.isFinite ? physicalSafeRight : 0.0)
        guard usesVerticalSideDock, verticalBarEdge == .trailing else {
            return baseMargin
        }
        let targetPhysical = max(contentRightInsetForVerticalDock, max(safeRight, DuoPostureLayoutMath.defaultVerticalDockPhysicalBandWidth) + DuoPostureLayoutMath.defaultVerticalDockContentGap)
        return max(DuoPostureLayoutMath.defaultVerticalDockContentGap, targetPhysical - safeRight)
    }
}

/// Deterministic Apple HIG posture resolver and calibrated V23 iOS 27.1+ iPhone Duo 6-posture layout math
/// shared across Core tests and UIKit shells.
public enum DuoPostureLayoutMath {
    /// Standard width (points) for the iPhone Duo vertical Liquid Glass control bar (`20 + 56/2 = 48pt` axis).
    public static let defaultVerticalDockWidth: Double = 56.0
    /// Compact density width (points) for `.duoOuterLandscape` (`22 + 52/2 = 48pt` axis).
    public static let compactOuterLandscapeVerticalDockWidth: Double = 52.0
    /// Compact button dimension (points) for `.duoOuterLandscape`.
    public static let compactOuterLandscapeVerticalDockButtonSize: Double = 36.0
    /// Maximum total cluster height (points) for `.duoOuterLandscape` compact vertical dock.
    public static let compactOuterLandscapeVerticalDockMaxHeight: Double = 310.0
    /// Physical center axis (points from the attached edge) aligning the vertical dock to the hardware camera / status column.
    public static let verticalDockCenterAxisFromEdge: Double = 48.0
    /// Edge offset (points) from the physical edge for standard 56pt vertical dock (`trailing = -20pt` / `leading = +20pt`).
    public static let defaultVerticalDockTrailingMargin: Double = 20.0
    /// Edge offset (points) from the physical edge for compact 52pt vertical dock (`trailing = -22pt` / `leading = +22pt`).
    public static let compactOuterLandscapeVerticalDockEdgeMargin: Double = 22.0
    /// Physical hardware status-bar & vertical-dock band width (points).
    public static let defaultVerticalDockPhysicalBandWidth: Double = 84.0
    /// Standard breathing gap (points) between the 84pt vertical-dock band and scrollable content (`84 + 16 = 100pt`).
    public static let defaultVerticalDockContentGap: Double = 16.0
    /// Minimum asymmetric safeAreaInset threshold (points) distinguishing a hardware vertical bar edge from standard insets.
    public static let asymmetricSafeEdgeThreshold: Double = 56.0
    /// Minimum left/right delta (points) ensuring symmetric Dynamic Island landscape insets (`59/59`) never trigger Duo edge detection.
    public static let asymmetricSafeEdgeMinDelta: Double = 20.0

    /// Per-posture minimum top clearance (points from physical top) for vertical side rails.
    public static let duoOuterPortraitDockTopClearance: Double = 182.0
    public static let duoOuterLandscapeDockTopClearance: Double = 96.0
    public static let duoInnerLandscapeDockTopClearance: Double = 136.0

    /// V23 calibrated vertical rail lower-weighted thumb-zone bias (`0.62` standard, `0.58` compact outer landscape).
    public static let duoDefaultVerticalRailLowerBias: Double = 0.62
    public static let duoOuterLandscapeVerticalRailLowerBias: Double = 0.58

    /// V25 bottom-right hardware camera avoidance floors (points from physical bottom edge),
    /// elevated center-of-gravity rail lower bias (`0.38`), and lower-half `.occlusion` Y-fraction (`0.55`).
    public static let duoInnerBottomCameraRailClearance: Double = 104.0
    public static let duoOuterLandscapeBottomCameraRailClearance: Double = 90.0
    public static let duoBottomCameraVerticalRailLowerBias: Double = 0.38
    public static let duoBottomEdgeOcclusionMinYFraction: Double = 0.55

    /// V24 calibrated Row-1 controls centerY (points from physical top) aligned strictly with hardware Wi-Fi / clock axis:
    /// `48.0pt` across outer portrait, unfolded inner landscape/portrait & hover postures (symmetric with the `48.0pt` vertical rail axis);
    /// `40.0pt` for compact outer landscape.
    public static let duoOuterPortraitRow1CenterY: Double = 48.0
    public static let duoOuterLandscapeRow1CenterY: Double = 40.0
    public static let duoInnerLandscapeRow1CenterY: Double = 48.0
    public static let duoInnerPortraitRow1CenterY: Double = 48.0

    /// V24 official horizontal wordmark (`BrandHorizontalDark`/`BrandHorizontalLight`) optical baseline
    /// centerY compensation (points) applied to `leftHeaderDuoCenterYConstraint` (`+2.5pt` compact / `+3.0pt` standard)
    /// so the `MarcoMovie` wordmark optical midline sits within `< 0.5pt` of `[多仓][源管理][配置]` and system Wi-Fi / clock.
    public static let duoBrandLogoCompactOpticalCenterYOffset: Double = 2.5
    public static let duoBrandLogoStandardOpticalCenterYOffset: Double = 3.0

    /// V23 calibrated status / camera band heights (`54`/`46`/`44pt`).
    public static let duoOuterPortraitStatusBandHeight: Double = 54.0
    public static let duoOuterLandscapeStatusBandHeight: Double = 46.0
    public static let duoInnerStatusBandHeight: Double = 44.0

    /// V23 calibrated top-left `<` back button diameters (`48pt` outer portrait, `44pt` outer landscape & inner/hover).
    public static let duoOuterPortraitBackButtonSize: Double = 48.0
    public static let duoDefaultBackButtonSize: Double = 44.0

    /// V26 calibrated compact content / search bar minimum Y below top status/camera band (~76pt across postures,
    /// eliminating the 110pt+ top void caused by side-rail vertical occlusion bleed).
    public static let duoOuterPortraitContentBelowStatusMinY: Double = 76.0
    public static let duoOuterLandscapeContentBelowStatusMinY: Double = 76.0
    public static let duoInnerContentBelowStatusMinY: Double = 76.0

    /// V26 side-rail vertical occlusion edge band (points from physical left/right edge):
    /// any top-half `.occlusion` with `minX >= W - 92` or `maxX <= 92` belongs strictly to the vertical rail
    /// and drives `verticalRailTopClearance` ONLY — never pushing down full-width `contentBelowStatusMinY`.
    public static let duoSideRailOcclusionEdgeBand: Double = 92.0
    /// V26 dynamic Row-1 breathing gap (points) added around horizontal `.occlusion` Wi-Fi / clock / Dynamic Island (`(W - occ.minX) + 10pt`).
    public static let duoRow1OcclusionPadding: Double = 10.0

    /// V26 Curated discovery stage compact vertical rail net clearance (`68pt` compact outer landscape, `80pt` standard rail)
    /// and tightened Duo stage top target (`~124pt`).
    public static let duoCuratedCompactRailClearance: Double = 68.0
    public static let duoCuratedStandardRailClearance: Double = 80.0
    public static let duoCuratedStageTopTarget: Double = 124.0

    /// V24 outer-portrait (`.duoOuterCompact`) left-aligned editorial typography leading anchor (`20.0pt`,
    /// collinear with top-left Logo & `<` back button) and vertical rail breathing buffer (`12.0pt`).
    public static let duoOuterCompactEditorialLeadingMargin: Double = 20.0
    public static let duoOuterCompactEditorialRailBuffer: Double = 12.0

    /// Maximum width (points) of the centered bottom floating Liquid Glass dock on `.duoInnerPortrait`, `.duoTabletop` & compact phones.
    public static let duoInnerPortraitBottomDockMaxWidth: Double = 430.0
    /// V26 tightened Row-1 camera-hugging trailing avoidance baseline on folded outer display (`88pt`),
    /// expanding dynamically via `(W - occ.minX) + 10pt` when Row-1 `.occlusion` covers Wi-Fi / clock / Dynamic Island.
    public static let duoOuterPortraitTopRightAvoidance: Double = 88.0
    /// V26 tightened Row-1 camera-hugging avoidance baseline on folded outer landscape (`88pt`).
    public static let duoOuterLandscapeTopRightAvoidance: Double = 88.0
    /// V26 tightened Row-1 camera-hugging trailing avoidance baseline on unfolded inner & hover postures (`116pt`),
    /// expanding dynamically via `(W - occ.minX) + 10pt` for Row-1 `.occlusion`.
    public static let duoInnerTopRightAvoidance: Double = 116.0
    /// V26 calibrated Row-1 trailing avoidance alias retained for `.duoInnerPortrait` / `.duoTabletop` (`116pt`).
    public static let duoInnerPortraitTopRightAvoidance: Double = 116.0
    /// Target safe-zone width (points) for outer portrait Row-1 (`482 - 88 = 394pt`).
    public static let duoOuterPortraitSafeZoneMaxWidth: Double = 394.0
    /// Standard leading margin (points) for Row-1 controls on Duo (`20pt`).
    public static let duoDefaultTopRowLeadingAvoidance: Double = 20.0
    /// Legacy alias constants retained for source compatibility.
    public static let duoTopRightStatusAvoidanceDefault: Double = 116.0
    public static let duoTopRightStatusAvoidanceMin: Double = 88.0
    public static let duoTopRightStatusAvoidanceMax: Double = 248.0

    /// Returns the optical centerY compensation (points) for the official horizontal `MarcoMovie` wordmark
    /// lockup on Duo Row-1 (`+2.5pt` compact, `+3.0pt` standard, `0.0pt` for icon-only fallback).
    public static func duoBrandLogoOpticalCenterYOffset(
        isCompact: Bool,
        usesOfficialWordmark: Bool = true
    ) -> Double {
        guard usesOfficialWordmark else { return 0.0 }
        return isCompact ? duoBrandLogoCompactOpticalCenterYOffset : duoBrandLogoStandardOpticalCenterYOffset
    }

    /// Computes horizontal insets for `.duoOuterCompact` left-aligned editorial typography:
    /// leading edge locked to `20.0pt` (collinear with top-left Logo & `<` back button), opposite edge clearing
    /// the `56pt` vertical control rail band (`max(edgeOffset + railWidth, 84pt, physicalSafe) + 12pt` buffer).
    public static func duoOuterCompactEditorialHorizontalInsets(
        for metrics: DuoPostureMetrics,
        safeAreaLeft: Double = 0.0,
        safeAreaRight: Double = 0.0
    ) -> (leading: Double, trailing: Double, maxContentWidth: Double) {
        let header = metrics.statusHeaderGeometry
        let clampedLeft = max(0.0, safeAreaLeft.isFinite ? safeAreaLeft : 0.0)
        let clampedRight = max(0.0, safeAreaRight.isFinite ? safeAreaRight : 0.0)
        let railWidth = header.verticalRailWidth > 0.0 ? header.verticalRailWidth : defaultVerticalDockWidth
        let railEdgeOffset = header.verticalRailEdgeOffset > 0.0 ? header.verticalRailEdgeOffset : defaultVerticalDockTrailingMargin
        let railBand = max(railEdgeOffset + railWidth, defaultVerticalDockPhysicalBandWidth)
        let isLeadingRail = (metrics.verticalBarEdge == .leading)
        let railClearance = max(railBand, isLeadingRail ? clampedLeft : clampedRight) + duoOuterCompactEditorialRailBuffer
        let leading: Double = isLeadingRail ? railClearance : duoOuterCompactEditorialLeadingMargin
        let trailing: Double = isLeadingRail ? duoOuterCompactEditorialLeadingMargin : railClearance
        let maxContentWidth = max(160.0, metrics.bounds.width - leading - trailing)
        return (leading: leading, trailing: trailing, maxContentWidth: maxContentWidth)
    }

    /// Resolves V25 Hero editorial alignment, horizontal margins, title sizing (`maxTitleWidth`, `maxTitleHeight`,
    /// `fallbackMaxFontSize`), and page-indicator leading alignment across all iPhone, Duo, and iPad postures.
    public static func heroEditorialLayoutSpec(
        for metrics: DuoPostureMetrics,
        containerWidth: Double? = nil,
        safeAreaLeft: Double = 0.0,
        safeAreaRight: Double = 0.0,
        clearsVerticalRail: Bool = true
    ) -> DuoHeroEditorialLayoutSpec {
        let w: Double = {
            if let cw = containerWidth, cw.isFinite, cw > 1.0 {
                return cw
            }
            return max(0.0, metrics.bounds.width.isFinite ? metrics.bounds.width : 0.0)
        }()
        let clampedLeft = max(0.0, safeAreaLeft.isFinite ? safeAreaLeft : 0.0)
        let clampedRight = max(0.0, safeAreaRight.isFinite ? safeAreaRight : 0.0)

        switch metrics.posture {
        case .duoOuterCompact:
            let insets = duoOuterCompactEditorialHorizontalInsets(
                for: metrics,
                safeAreaLeft: clampedLeft,
                safeAreaRight: clampedRight
            )
            let usableW = max(160.0, w - insets.leading - insets.trailing)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: true,
                leadingMargin: insets.leading,
                trailingMargin: insets.trailing,
                maxTitleWidth: min(max(usableW, 160.0), 356.0),
                maxTitleHeight: 96.0,
                fallbackMaxFontSize: 38.0,
                alignPageIndicatorLeading: true
            )

        case .duoInnerLandscape:
            let leadingMargin: Double
            let trailingMargin: Double
            if clearsVerticalRail && metrics.usesVerticalSideDock {
                let insets = duoOuterCompactEditorialHorizontalInsets(
                    for: metrics,
                    safeAreaLeft: clampedLeft,
                    safeAreaRight: clampedRight
                )
                leadingMargin = insets.leading
                trailingMargin = insets.trailing
            } else {
                leadingMargin = duoDetailSymmetricalContentMargin
                trailingMargin = duoDetailSymmetricalContentMargin
            }
            let usableW = max(160.0, w - leadingMargin - trailingMargin)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: true,
                leadingMargin: leadingMargin,
                trailingMargin: trailingMargin,
                maxTitleWidth: min(max(usableW, 280.0), 560.0),
                maxTitleHeight: 104.0,
                fallbackMaxFontSize: 42.0,
                alignPageIndicatorLeading: true
            )

        case .duoOuterLandscape:
            let leadingMargin: Double
            let trailingMargin: Double
            if clearsVerticalRail && metrics.usesVerticalSideDock {
                let insets = duoOuterCompactEditorialHorizontalInsets(
                    for: metrics,
                    safeAreaLeft: clampedLeft,
                    safeAreaRight: clampedRight
                )
                leadingMargin = insets.leading
                trailingMargin = insets.trailing
            } else {
                leadingMargin = duoOuterCompactEditorialLeadingMargin
                trailingMargin = duoOuterCompactEditorialLeadingMargin
            }
            let usableW = max(160.0, w - leadingMargin - trailingMargin)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: true,
                leadingMargin: leadingMargin,
                trailingMargin: trailingMargin,
                maxTitleWidth: min(max(usableW, 220.0), 440.0),
                maxTitleHeight: 104.0,
                fallbackMaxFontSize: 42.0,
                alignPageIndicatorLeading: true
            )

        case .padLandscape:
            let margin = 36.0
            let usableW = max(280.0, w - margin * 2.0)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: true,
                leadingMargin: margin,
                trailingMargin: margin,
                maxTitleWidth: min(580.0, usableW),
                maxTitleHeight: 104.0,
                fallbackMaxFontSize: 42.0,
                alignPageIndicatorLeading: false
            )

        case .padPortrait:
            let margin = 28.0
            let usableW = max(260.0, w - margin * 2.0)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: true,
                leadingMargin: margin,
                trailingMargin: margin,
                maxTitleWidth: min(540.0, usableW),
                maxTitleHeight: 96.0,
                fallbackMaxFontSize: 38.0,
                alignPageIndicatorLeading: false
            )

        case .duoInnerPortrait:
            let margin = 20.0
            let usableW = max(260.0, w - margin * 2.0)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: false,
                leadingMargin: margin,
                trailingMargin: margin,
                maxTitleWidth: min(usableW, 480.0),
                maxTitleHeight: 88.0,
                fallbackMaxFontSize: 36.0,
                alignPageIndicatorLeading: false
            )

        case .duoPartiallyFolded:
            let margin = 20.0
            if metrics.isDuoBook {
                let usableW = max(160.0, w - margin * 2.0)
                return DuoHeroEditorialLayoutSpec(
                    isLeftAligned: false,
                    leadingMargin: margin,
                    trailingMargin: margin,
                    maxTitleWidth: min(usableW, 380.0),
                    maxTitleHeight: 84.0,
                    fallbackMaxFontSize: 34.0,
                    alignPageIndicatorLeading: false
                )
            }
            let usableW = max(240.0, w - margin * 2.0)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: false,
                leadingMargin: margin,
                trailingMargin: margin,
                maxTitleWidth: min(usableW, 420.0),
                maxTitleHeight: 72.0,
                fallbackMaxFontSize: 34.0,
                alignPageIndicatorLeading: false
            )

        case .compactPhone:
            let margin = 20.0
            let usableW = max(260.0, w - margin * 2.0)
            return DuoHeroEditorialLayoutSpec(
                isLeftAligned: false,
                leadingMargin: margin,
                trailingMargin: margin,
                maxTitleWidth: min(usableW, 350.0),
                maxTitleHeight: 74.0,
                fallbackMaxFontSize: 32.0,
                alignPageIndicatorLeading: false
            )
        }
    }

    /// Physical 40pt active `.division` fold band width/height on iPhone Duo (`455..495pt` on 950pt long edge).
    public static let defaultFoldDivisionBandSize: Double = 40.0
    /// Default vertical hinge occlusion band width in points.
    public static let defaultVerticalHingeWidth: Double = 40.0
    /// Center hinge avoidance band width (points) in partially folded Book posture (`x = 455..495pt`).
    public static let defaultBookFoldedHingeWidth: Double = 40.0
    /// Default centered horizontal crease occlusion band height in points in Tabletop posture (`y = 455..495pt`).
    public static let defaultHorizontalCreaseHeight: Double = 40.0
    /// Symmetric body horizontal margin (points) on VideoDetail in expanded landscape & Book detail trailing pane (`y >= 124pt`).
    public static let duoDetailSymmetricalContentMargin: Double = 24.0
    /// Minimum Y (points) below which VideoDetail body content spans physical full width symmetrically on expanded landscape.
    public static let duoDetailBodyMinY: Double = 124.0

    /// Minimum portrait aspect ratio (`width / height`) indicating a wide-short iPhone Duo outer cover display.
    /// Standard iPhone portrait aspect ratio is ~0.46–0.56 so this yields zero false positives.
    public static let duoOuterMinPortraitAspectRatio: Double = 0.62
    /// Legacy reference minimum shorter side (points) for unfolded display heuristics.
    public static let duoBookMinShortSide: Double = 600.0
    /// Legacy reference minimum aspect ratio for unfolded display heuristics.
    public static let duoBookMinAspectRatio: Double = 0.72

    /// Resolves supported interface orientation policy for a given posture and idiom:
    /// - iPad / Mac: `.all`
    /// - Any of the 6 iPhone Duo postures (including folded outer portrait/landscape): `.allButUpsideDown`
    /// - Standard single-screen straight iPhone (`.compactPhone`): `.portrait`
    public static func supportedOrientationPolicy(
        for metrics: DuoPostureMetrics,
        isPadIdiom: Bool = false
    ) -> DuoSupportedOrientationPolicy {
        if isPadIdiom || metrics.isPad {
            return .all
        }
        if metrics.isAnyDuoPosture {
            return .allButUpsideDown
        }
        return .portrait
    }

    /// Computes the bounding union of ALL active top-edge `.occlusion` (`topRightCameraOrDynamicIsland`)
    /// reserved regions instead of taking only `.first` (so split iOS 27.1+ camera punch-hole + top status/clock
    /// occlusion clusters are avoided as one complete bounding box).
    public static func topEdgeOcclusionUnion(
        from regions: [DuoReservedRegion],
        boundsHeight: Double
    ) -> DuoLayoutRect {
        let clampedH = boundsHeight.isFinite ? max(0.0, boundsHeight) : 0.0
        let maxTopMinY = clampedH > 0.0 ? max(180.0, clampedH * 0.28) : Double.greatestFiniteMagnitude
        let maxTopMaxY = clampedH > 0.0 ? max(200.0, clampedH * 0.45) : Double.greatestFiniteMagnitude
        var combined = DuoLayoutRect.zero
        for region in regions where region.kind == .topRightCameraOrDynamicIsland && !region.rect.isEmpty {
            let r = region.rect
            guard r.minY <= maxTopMinY && r.maxY <= maxTopMaxY else { continue }
            combined = combined.union(r)
        }
        return combined
    }

    /// Returns `true` when an `.occlusion` rect sits strictly inside the left or right vertical side-rail band
    /// (`minX >= W - 92` or `maxX <= 92`). Side-rail vertical occlusions drive `verticalRailTopClearance` ONLY
    /// and MUST NEVER push down full-width `contentBelowStatusMinY`.
    public static func isSideRailVerticalOcclusion(
        _ rect: DuoLayoutRect,
        boundsWidth: Double
    ) -> Bool {
        guard !rect.isEmpty, boundsWidth.isFinite, boundsWidth > 0.0 else { return false }
        return rect.minX >= (boundsWidth - duoSideRailOcclusionEdgeBand)
            || rect.maxX <= duoSideRailOcclusionEdgeBand
    }

    /// Bounding union of side-rail vertical `.occlusion` rects (`minX >= W - 92 || maxX <= 92`).
    public static func sideRailVerticalOcclusionUnion(
        from regions: [DuoReservedRegion],
        boundsWidth: Double,
        boundsHeight: Double
    ) -> DuoLayoutRect {
        let clampedH = boundsHeight.isFinite ? max(0.0, boundsHeight) : 0.0
        let maxTopMinY = clampedH > 0.0 ? max(180.0, clampedH * 0.28) : Double.greatestFiniteMagnitude
        let maxTopMaxY = clampedH > 0.0 ? max(200.0, clampedH * 0.45) : Double.greatestFiniteMagnitude
        var combined = DuoLayoutRect.zero
        for region in regions where region.kind == .topRightCameraOrDynamicIsland && !region.rect.isEmpty {
            let r = region.rect
            guard r.minY <= maxTopMinY && r.maxY <= maxTopMaxY else { continue }
            guard isSideRailVerticalOcclusion(r, boundsWidth: boundsWidth) else { continue }
            combined = combined.union(r)
        }
        return combined
    }

    /// Bounding union of top-bar horizontal `.occlusion` rects (Wi-Fi / clock / Dynamic Island extending beyond the 92pt side-rail strip).
    public static func topBarHorizontalOcclusionUnion(
        from regions: [DuoReservedRegion],
        boundsWidth: Double,
        boundsHeight: Double
    ) -> DuoLayoutRect {
        let clampedH = boundsHeight.isFinite ? max(0.0, boundsHeight) : 0.0
        let maxTopMinY = clampedH > 0.0 ? max(180.0, clampedH * 0.28) : Double.greatestFiniteMagnitude
        let maxTopMaxY = clampedH > 0.0 ? max(200.0, clampedH * 0.45) : Double.greatestFiniteMagnitude
        var combined = DuoLayoutRect.zero
        for region in regions where region.kind == .topRightCameraOrDynamicIsland && !region.rect.isEmpty {
            let r = region.rect
            guard r.minY <= maxTopMinY && r.maxY <= maxTopMaxY else { continue }
            guard !isSideRailVerticalOcclusion(r, boundsWidth: boundsWidth) else { continue }
            combined = combined.union(r)
        }
        return combined
    }

    /// Dynamically computes Row-1 leading & trailing horizontal avoidance (`(W - occ.minX) + 10pt` on right,
    /// `occ.maxX + 10pt` on left) from Row-1 `.occlusion` rects so top bar controls wrap tightly around Wi-Fi / clock / Dynamic Island.
    public static func row1DynamicEdgeAvoidances(
        from regions: [DuoReservedRegion],
        fallbackTopOcclusionUnion: DuoLayoutRect,
        boundsWidth: Double,
        boundsHeight: Double
    ) -> (leading: Double, trailing: Double) {
        guard boundsWidth.isFinite, boundsWidth > 0.0 else { return (0.0, 0.0) }
        let maxRow1MinY: Double = boundsHeight > 0.0 ? max(96.0, min(110.0, boundsHeight * 0.22)) : 110.0
        var leading: Double = 0.0
        var trailing: Double = 0.0
        var inspectedAny = false
        for region in regions where region.kind == .topRightCameraOrDynamicIsland && !region.rect.isEmpty {
            let r = region.rect
            guard r.minY <= maxRow1MinY else { continue }
            inspectedAny = true
            let edge = occlusionEdgeAvoidances(rect: r, boundsWidth: boundsWidth)
            leading = max(leading, edge.leading)
            trailing = max(trailing, edge.trailing)
        }
        if !inspectedAny, !fallbackTopOcclusionUnion.isEmpty, fallbackTopOcclusionUnion.minY <= maxRow1MinY {
            let edge = occlusionEdgeAvoidances(rect: fallbackTopOcclusionUnion, boundsWidth: boundsWidth)
            leading = max(leading, edge.leading)
            trailing = max(trailing, edge.trailing)
        }
        return (leading, trailing)
    }

    /// Computes the bounding union of ALL active lower-half `.occlusion` (`.bottomEdgeCameraOcclusion`)
    /// reserved regions whose `minY >= boundsHeight * duoBottomEdgeOcclusionMinYFraction` (`0.55`).
    public static func bottomEdgeOcclusionUnion(
        from regions: [DuoReservedRegion],
        boundsHeight: Double
    ) -> DuoLayoutRect {
        let clampedH = boundsHeight.isFinite ? max(0.0, boundsHeight) : 0.0
        let minBottomY = clampedH > 0.0 ? (clampedH * duoBottomEdgeOcclusionMinYFraction) : 0.0
        var combined = DuoLayoutRect.zero
        for region in regions where region.kind == .bottomEdgeCameraOcclusion && !region.rect.isEmpty {
            let r = region.rect
            guard r.x.isFinite, r.y.isFinite, r.width.isFinite, r.height.isFinite else { continue }
            guard r.width > 0.0, r.height > 0.0 else { continue }
            if clampedH > 0.0 {
                guard r.minY >= minBottomY else { continue }
            }
            combined = combined.union(r)
        }
        return combined
    }

    /// Determines whether bottom-right hardware camera avoidance must lift vertical rails / docks:
    /// - `true` unconditionally whenever any active lower-half `.bottomEdgeCameraOcclusion` rect is reported;
    /// - `true` whenever rotated/hovering in `.landscapeLeft` with a non-leading vertical rail on
    ///   `.duoInnerLandscape`, `.duoOuterLandscape`, or `.duoPartiallyFolded` (`.bookVertical`);
    /// - `false` otherwise (preserving 100% V22/V23/V24 defaults when orientation is `.unknown` and no bottom occlusion exists).
    public static func hasBottomRightCameraAvoidance(
        posture: MarcoDevicePosture,
        partialFoldMode: DuoPartialFoldSplitMode,
        verticalBarEdge: DuoVerticalBarEdge,
        interfaceOrientation: DuoInterfaceOrientationHint,
        bottomEdgeOcclusionRect: DuoLayoutRect
    ) -> Bool {
        if !bottomEdgeOcclusionRect.isEmpty {
            return true
        }
        guard interfaceOrientation == .landscapeLeft, verticalBarEdge != .leading else {
            return false
        }
        switch posture {
        case .duoInnerLandscape, .duoOuterLandscape:
            return true
        case .duoPartiallyFolded:
            return partialFoldMode == .bookVertical
        case .compactPhone, .duoOuterCompact, .duoInnerPortrait, .padPortrait, .padLandscape:
            return false
        }
    }

    /// Computes bottom margin (points from physical bottom edge) for the centered bottom floating capsule dock
    /// (`.compactPhone`, `.duoInnerPortrait`, `.duoTabletop`). Preserves exact baseline margins when no bottom
    /// occlusion is present, and lifts cleanly above any active `.bottomEdgeCameraOcclusion` rect.
    public static func bottomFloatingDockBottomMargin(
        for metrics: DuoPostureMetrics,
        safeAreaBottom: Double,
        isCompactLandscape: Bool
    ) -> Double {
        let clampedBottom = max(0.0, safeAreaBottom.isFinite ? safeAreaBottom : 0.0)
        let baseMargin: Double = isCompactLandscape
            ? max(clampedBottom - 6.0, 10.0)
            : max(clampedBottom - 14.0, 12.0)
        let bottomOcc = !metrics.bottomEdgeCameraReservedRect.isEmpty
            ? metrics.bottomEdgeCameraReservedRect
            : metrics.statusHeaderGeometry.bottomEdgeOcclusionUnionRect
        guard !bottomOcc.isEmpty, metrics.bounds.height > 0.0 else {
            return baseMargin
        }
        let occLift = max(0.0, metrics.bounds.height - bottomOcc.minY) + 12.0
        return max(baseMargin, occLift)
    }

    /// Returns the calibrated V23/V26 `DuoStatusHeaderGeometry` for a resolved `DuoPostureMetrics` snapshot.
    public static func statusHeaderGeometry(for metrics: DuoPostureMetrics) -> DuoStatusHeaderGeometry {
        metrics.statusHeaderGeometry
    }

    /// Builds calibrated V26 `DuoStatusHeaderGeometry` separating side-rail vertical `.occlusion`
    /// (`minX >= W - 92` or `maxX <= 92`) from top-bar horizontal `.occlusion` so side-rail occlusions
    /// drive `verticalRailTopClearance` ONLY without creating a 110pt+ void above full-width content.
    public static func makeStatusHeaderGeometry(
        posture: MarcoDevicePosture,
        partialFoldMode: DuoPartialFoldSplitMode,
        bounds: DuoLayoutRect,
        verticalBarEdge: DuoVerticalBarEdge,
        topRowCenterY: Double,
        topRowLeadingAvoidance: Double,
        topRowTrailingAvoidance: Double,
        verticalSideDockTopClearance: Double,
        verticalSideDockCompactMode: Bool,
        topEdgeOcclusionUnionRect: DuoLayoutRect,
        verticalSideDockBottomClearance: Double = 0.0,
        bottomEdgeOcclusionUnionRect: DuoLayoutRect = .zero,
        interfaceOrientation: DuoInterfaceOrientationHint = .unknown,
        reservedRegions: [DuoReservedRegion] = []
    ) -> DuoStatusHeaderGeometry {
        let isBook = (posture == .duoPartiallyFolded && partialFoldMode == .bookVertical)
        let isTabletop = (posture == .duoPartiallyFolded && partialFoldMode == .tabletopHorizontal)
        let isDuo = posture == .duoOuterCompact
            || posture == .duoOuterLandscape
            || posture == .duoInnerLandscape
            || posture == .duoInnerPortrait
            || posture == .duoPartiallyFolded
        guard isDuo else {
            return DuoStatusHeaderGeometry(
                rowCenterY: topRowCenterY,
                statusBandHeight: 44.0,
                topRowLeadingAvoidance: topRowLeadingAvoidance > 0.0 ? topRowLeadingAvoidance : 16.0,
                topRowTrailingAvoidance: topRowTrailingAvoidance > 0.0 ? topRowTrailingAvoidance : 16.0,
                verticalRailWidth: 0.0,
                verticalRailCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
                verticalRailEdgeOffset: 0.0,
                verticalRailLowerBias: duoDefaultVerticalRailLowerBias,
                verticalRailTopClearance: 0.0,
                leadingBackButtonSize: 40.0,
                contentBelowStatusMinY: 0.0,
                topEdgeOcclusionUnionRect: topEdgeOcclusionUnionRect,
                verticalRailEdge: .none,
                isCompactRailDensity: false,
                verticalRailBottomClearance: 0.0,
                bottomEdgeOcclusionUnionRect: bottomEdgeOcclusionUnionRect,
                hasBottomRightCameraAvoidance: !bottomEdgeOcclusionUnionRect.isEmpty
            )
        }

        let isOuterPortrait = (posture == .duoOuterCompact)
        let isOuterLandscape = (posture == .duoOuterLandscape)
        let usesVerticalRail = isOuterPortrait || isOuterLandscape || posture == .duoInnerLandscape || isBook
        let isCompactRail = isOuterLandscape || verticalSideDockCompactMode

        let calibratedCenterY: Double
        let calibratedBandHeight: Double
        let calibratedBelowStatusMinY: Double
        let calibratedBackSize: Double
        let calibratedDockTop: Double

        if isOuterPortrait {
            calibratedCenterY = duoOuterPortraitRow1CenterY
            calibratedBandHeight = duoOuterPortraitStatusBandHeight
            calibratedBelowStatusMinY = duoOuterPortraitContentBelowStatusMinY
            calibratedBackSize = duoOuterPortraitBackButtonSize
            calibratedDockTop = duoOuterPortraitDockTopClearance
        } else if isOuterLandscape {
            calibratedCenterY = duoOuterLandscapeRow1CenterY
            calibratedBandHeight = duoOuterLandscapeStatusBandHeight
            calibratedBelowStatusMinY = duoOuterLandscapeContentBelowStatusMinY
            calibratedBackSize = duoDefaultBackButtonSize
            calibratedDockTop = duoOuterLandscapeDockTopClearance
        } else {
            calibratedCenterY = (posture == .duoInnerPortrait || isTabletop)
                ? duoInnerPortraitRow1CenterY
                : duoInnerLandscapeRow1CenterY
            calibratedBandHeight = duoInnerStatusBandHeight
            calibratedBelowStatusMinY = duoInnerContentBelowStatusMinY
            calibratedBackSize = duoDefaultBackButtonSize
            calibratedDockTop = usesVerticalRail ? duoInnerLandscapeDockTopClearance : 0.0
        }

        let w = bounds.width
        let h = bounds.height
        let hasTopRegions = reservedRegions.contains { $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty }
        let sideRailOcc: DuoLayoutRect
        let topBarHorizOcc: DuoLayoutRect
        if hasTopRegions {
            sideRailOcc = sideRailVerticalOcclusionUnion(from: reservedRegions, boundsWidth: w, boundsHeight: h)
            topBarHorizOcc = topBarHorizontalOcclusionUnion(from: reservedRegions, boundsWidth: w, boundsHeight: h)
        } else if !topEdgeOcclusionUnionRect.isEmpty {
            if isSideRailVerticalOcclusion(topEdgeOcclusionUnionRect, boundsWidth: w) {
                sideRailOcc = topEdgeOcclusionUnionRect
                topBarHorizOcc = .zero
            } else {
                sideRailOcc = .zero
                topBarHorizOcc = topEdgeOcclusionUnionRect
            }
        } else {
            sideRailOcc = .zero
            topBarHorizOcc = .zero
        }

        let baseCenterY = topRowCenterY > 0.0 ? max(topRowCenterY, calibratedCenterY) : calibratedCenterY
        let occlusionMidY: Double
        if !topBarHorizOcc.isEmpty && topBarHorizOcc.minY <= 64.0 && topBarHorizOcc.maxY <= 110.0 {
            occlusionMidY = topBarHorizOcc.midY
        } else if !sideRailOcc.isEmpty && sideRailOcc.minY <= 64.0 && sideRailOcc.maxY <= 84.0 {
            occlusionMidY = sideRailOcc.midY
        } else {
            occlusionMidY = 0.0
        }
        let resolvedCenterY = max(baseCenterY, occlusionMidY)

        // V26 separation: side-rail vertical occlusion (`minX >= W - 92` or `maxX <= 92`) ONLY drives
        // `verticalRailTopClearance`; it NEVER pushes down full-width `contentBelowStatusMinY`.
        let maxTopOccBound = max(h * 0.45, 200.0)
        let topBarHorizBelowY: Double = (!topBarHorizOcc.isEmpty && topBarHorizOcc.maxY <= 110.0)
            ? (topBarHorizOcc.maxY + duoRow1OcclusionPadding)
            : 0.0
        let resolvedBelowStatusMinY = max(calibratedBelowStatusMinY, topBarHorizBelowY)

        let sideRailBelowY: Double = (!sideRailOcc.isEmpty && sideRailOcc.maxY <= maxTopOccBound)
            ? (sideRailOcc.maxY + 12.0)
            : 0.0
        let allTopOccBelowY: Double = (!topEdgeOcclusionUnionRect.isEmpty && topEdgeOcclusionUnionRect.maxY <= maxTopOccBound)
            ? (topEdgeOcclusionUnionRect.maxY + 12.0)
            : 0.0

        let railWidth: Double = usesVerticalRail
            ? (isCompactRail ? compactOuterLandscapeVerticalDockWidth : defaultVerticalDockWidth)
            : 0.0
        let railEdgeOffset: Double = usesVerticalRail
            ? max(4.0, verticalDockCenterAxisFromEdge - railWidth * 0.5)
            : 0.0
        let resolvedRailEdge: DuoVerticalBarEdge = usesVerticalRail
            ? (verticalBarEdge == .leading ? .leading : .trailing)
            : .none
        let bottomAvoidance = hasBottomRightCameraAvoidance(
            posture: posture,
            partialFoldMode: partialFoldMode,
            verticalBarEdge: resolvedRailEdge,
            interfaceOrientation: interfaceOrientation,
            bottomEdgeOcclusionRect: bottomEdgeOcclusionUnionRect
        )
        let lowerBias: Double
        let resolvedRailBottomClearance: Double
        if usesVerticalRail && bottomAvoidance {
            let occClearance: Double = bottomEdgeOcclusionUnionRect.isEmpty
                ? 0.0
                : (max(0.0, h - bottomEdgeOcclusionUnionRect.minY) + 12.0)
            let minCameraFloor: Double = isCompactRail
                ? duoOuterLandscapeBottomCameraRailClearance
                : duoInnerBottomCameraRailClearance
            resolvedRailBottomClearance = max(verticalSideDockBottomClearance, minCameraFloor, occClearance)
            lowerBias = duoBottomCameraVerticalRailLowerBias
        } else {
            resolvedRailBottomClearance = usesVerticalRail ? max(0.0, verticalSideDockBottomClearance) : 0.0
            lowerBias = isCompactRail
                ? duoOuterLandscapeVerticalRailLowerBias
                : duoDefaultVerticalRailLowerBias
        }
        let resolvedRailTopClearance: Double = usesVerticalRail
            ? max(verticalSideDockTopClearance, calibratedDockTop, sideRailBelowY, allTopOccBelowY)
            : 0.0

        let dynAvoid = row1DynamicEdgeAvoidances(
            from: reservedRegions,
            fallbackTopOcclusionUnion: topEdgeOcclusionUnionRect,
            boundsWidth: w,
            boundsHeight: h
        )
        let cameraBaseline: Double = (isOuterPortrait || isOuterLandscape)
            ? duoOuterPortraitTopRightAvoidance
            : duoInnerTopRightAvoidance

        let resolvedLeadingAvoid: Double
        let resolvedTrailingAvoid: Double
        if usesVerticalRail && verticalBarEdge == .leading {
            resolvedLeadingAvoid = max(cameraBaseline, topRowLeadingAvoidance, dynAvoid.leading)
            resolvedTrailingAvoid = max(duoDefaultTopRowLeadingAvoidance, topRowTrailingAvoidance, dynAvoid.trailing)
        } else {
            resolvedLeadingAvoid = max(duoDefaultTopRowLeadingAvoidance, topRowLeadingAvoidance, dynAvoid.leading)
            resolvedTrailingAvoid = max(cameraBaseline, topRowTrailingAvoidance, dynAvoid.trailing)
        }

        return DuoStatusHeaderGeometry(
            rowCenterY: resolvedCenterY,
            statusBandHeight: calibratedBandHeight,
            topRowLeadingAvoidance: resolvedLeadingAvoid,
            topRowTrailingAvoidance: resolvedTrailingAvoid,
            verticalRailWidth: railWidth,
            verticalRailCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            verticalRailEdgeOffset: railEdgeOffset,
            verticalRailLowerBias: lowerBias,
            verticalRailTopClearance: resolvedRailTopClearance,
            leadingBackButtonSize: calibratedBackSize,
            contentBelowStatusMinY: resolvedBelowStatusMinY,
            topEdgeOcclusionUnionRect: topEdgeOcclusionUnionRect,
            verticalRailEdge: resolvedRailEdge,
            isCompactRailDensity: isCompactRail,
            verticalRailBottomClearance: resolvedRailBottomClearance,
            bottomEdgeOcclusionUnionRect: bottomEdgeOcclusionUnionRect,
            hasBottomRightCameraAvoidance: bottomAvoidance
        )
    }

    /// Infers an asymmetric hardware vertical bar edge (`.leading` / `.trailing`) from `traitCollection.verticalBarEdge`
    /// and asymmetric physical `safeAreaInsets` (`safeLeft >= 56` -> `.leading`, `safeRight >= 56` -> `.trailing`).
    /// Symmetric landscape safe areas (e.g. standard iPhone 59/59) return `nil`.
    public static func inferAsymmetricVerticalBarEdge(
        detectedVerticalBarEdge: DuoVerticalBarEdge? = nil,
        safeAreaLeft: Double,
        safeAreaRight: Double
    ) -> DuoVerticalBarEdge? {
        let left = max(0.0, safeAreaLeft.isFinite ? safeAreaLeft : 0.0)
        let right = max(0.0, safeAreaRight.isFinite ? safeAreaRight : 0.0)

        // Asymmetric physical hardware safe-area insets are authoritative for rotated outer/inner Duo orientation.
        if left >= asymmetricSafeEdgeThreshold && (left - right) >= asymmetricSafeEdgeMinDelta {
            return .leading
        }
        if right >= asymmetricSafeEdgeThreshold && (right - left) >= asymmetricSafeEdgeMinDelta {
            return .trailing
        }
        if let detected = detectedVerticalBarEdge, detected != .none {
            return detected
        }
        return nil
    }

    /// Resolves device posture and reserved-region / hinge-safe pane, dock, navigation capsule, and modal geometry.
    public static func resolvePosture(
        boundsWidth: Double,
        boundsHeight: Double,
        isPadIdiom: Bool,
        horizontalRegular: Bool,
        verticalCompact: Bool,
        safeAreaTop: Double = 0.0,
        safeAreaBottom: Double = 0.0,
        safeAreaLeft: Double = 0.0,
        safeAreaRight: Double = 0.0,
        hingeWidth: Double = defaultVerticalHingeWidth,
        detectedVerticalBarEdge: DuoVerticalBarEdge? = nil,
        detectedReservedRegions: [DuoReservedRegion] = [],
        simulatedOverride: MarcoSimulatedPostureOverride? = nil,
        confirmedDuoHardwareSession: Bool = false,
        interfaceOrientation: DuoInterfaceOrientationHint = .unknown
    ) -> DuoPostureMetrics {
        let w = max(0.0, boundsWidth.isFinite ? boundsWidth : 0.0)
        let h = max(0.0, boundsHeight.isFinite ? boundsHeight : 0.0)
        let topSafe = max(0.0, safeAreaTop.isFinite ? safeAreaTop : 0.0)
        let bottomSafe = max(0.0, safeAreaBottom.isFinite ? safeAreaBottom : 0.0)
        let leftSafe = max(0.0, safeAreaLeft.isFinite ? safeAreaLeft : 0.0)
        let rightSafe = max(0.0, safeAreaRight.isFinite ? safeAreaRight : 0.0)
        let rawHinge = hingeWidth.isFinite ? hingeWidth : defaultVerticalHingeWidth
        let bounds = DuoLayoutRect(x: 0.0, y: 0.0, width: w, height: h)

        let asymmetricEdge = inferAsymmetricVerticalBarEdge(
            detectedVerticalBarEdge: detectedVerticalBarEdge,
            safeAreaLeft: leftSafe,
            safeAreaRight: rightSafe
        )

        let detectedHorizontalCrease = detectedReservedRegions.first { region in
            region.kind == .horizontalFoldCrease
                && !region.rect.isEmpty
                && region.rect.minY > 0.0
                && region.rect.maxY < h
        }
        let detectedVerticalHinge = detectedReservedRegions.first { region in
            region.kind == .verticalFoldHinge
                && !region.rect.isEmpty
                && region.rect.minX > 0.0
                && region.rect.maxX < w
        }

        // Priority 1: Explicit simulated override (CLI / env / automated tests)
        if let override = simulatedOverride {
            switch override {
            case .compactPhone:
                return makeCompactPhoneMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoOuter:
                return makeDuoOuterCompactMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoOuterLandscape:
                return makeDuoOuterLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoInnerLandscape:
                return makeDuoInnerLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoInnerPortrait:
                return makeDuoInnerPortraitMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoTabletop:
                return makeDuoTabletopMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeHeight: max(rawHinge, defaultHorizontalCreaseHeight),
                    detectedCreaseRect: detectedHorizontalCrease?.rect,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            case .duoBookFolded:
                return makeDuoBookFoldedMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    hingeWidth: max(rawHinge, defaultBookFoldedHingeWidth),
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedHingeRect: detectedVerticalHinge?.rect,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
        }

        // Priority 2: Runtime-reflected active `.division` fold crease / hinge regions (non-iPad)
        if !isPadIdiom {
            if let horizontalCrease = detectedHorizontalCrease {
                return makeDuoTabletopMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeHeight: horizontalCrease.rect.height,
                    detectedCreaseRect: horizontalCrease.rect,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
            if let verticalHinge = detectedVerticalHinge {
                return makeDuoBookFoldedMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    hingeWidth: max(verticalHinge.rect.width, defaultBookFoldedHingeWidth),
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedHingeRect: verticalHinge.rect,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
        }

        // Priority 3: iPadOS Portrait / Landscape
        if isPadIdiom {
            return makePadMetrics(
                bounds: bounds,
                safeAreaTop: topSafe,
                safeAreaBottom: bottomSafe,
                detectedReservedRegions: detectedReservedRegions,
                interfaceOrientation: interfaceOrientation
            )
        }

        // Priority 4: Natural UIKit trait + hardware edge detection for iPhone Duo 6 postures.
        // Every straight slab iPhone ever manufactured (including 16:9 iPhone SE 375x667 = 0.5622,
        // Display Zoom 320x568 = 0.5634, and modern 9:19.5 iPhones 0.460..0.462) has short/long <= 0.5634,
        // whereas every iPhone Duo display (folded outer cover ~482x678 = 0.711, unfolded inner ~678x950 = 0.714
        // or ~780x820 = 0.951, and every mid-rotation intermediate frame up to 1.0) has short/long >= 0.62.
        let shortSide = min(w, h)
        let longSide = max(w, h)
        let shortToLongRatio = longSide > 0.0 ? (shortSide / longSide) : 0.0
        let hasDuoScreenAspect = shortToLongRatio >= duoOuterMinPortraitAspectRatio

        if hasDuoScreenAspect && horizontalRegular && !verticalCompact {
            // Unfolded inner Duo display (`phone + regular×regular`)
            if w >= h {
                return makeDuoInnerLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            } else {
                return makeDuoInnerPortraitMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
        }

        // Folded outer cover display in landscape:
        // Requires wide-short Duo screen geometry (`hasDuoScreenAspect`: `h/w >= 0.62`, guaranteeing zero false
        // positives on straight slab iPhones whose `h/w <= 0.5634` even if stray asymmetric insets, landscape
        // Dynamic Island occlusion, or a stale foldable latch are present!), combined with:
        // - explicit vertical bar edge or asymmetric physical safe-area inset (`safeLeft >= 56` or `safeRight >= 56`),
        // - OR wide-short outer cover ratio (`0.62 <= h/w < 0.96`),
        // - OR confirmed foldable hardware session (`confirmedDuoHardwareSession == true`) preventing mid-rotation
        //   near-square intermediate frames (`0.96 <= h/w <= 1.0`) or transient trait lags from dropping to `.compactPhone`.
        if w > h && hasDuoScreenAspect {
            if let edge = asymmetricEdge {
                return makeDuoOuterLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: edge,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
            let landscapeShortRatio = shortToLongRatio
            let isWideOuterLandscape = !horizontalRegular
                && (confirmedDuoHardwareSession ? landscapeShortRatio <= 1.0 : landscapeShortRatio < 0.96)
            if isWideOuterLandscape || confirmedDuoHardwareSession {
                return makeDuoOuterLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
        }

        // Folded outer cover display in portrait (`w <= h`), strictly gated on Duo screen aspect (`w/h >= 0.62`)
        // so tall straight iPhones (`0.460..0.5634`) NEVER misclassify as `.duoOuterCompact`.
        if hasDuoScreenAspect {
            if !horizontalRegular && !verticalCompact {
                let portraitAspect = shortToLongRatio
                let isWideOuterCover = confirmedDuoHardwareSession ? (portraitAspect <= 1.0) : (portraitAspect < 0.96)
                if asymmetricEdge != nil || isWideOuterCover || confirmedDuoHardwareSession {
                    return makeDuoOuterCompactMetrics(
                        bounds: bounds,
                        safeAreaTop: topSafe,
                        safeAreaBottom: bottomSafe,
                        safeAreaLeft: leftSafe,
                        safeAreaRight: rightSafe,
                        verticalBarEdge: asymmetricEdge ?? .trailing,
                        detectedReservedRegions: detectedReservedRegions,
                        interfaceOrientation: interfaceOrientation
                    )
                }
            } else if confirmedDuoHardwareSession && w <= h {
                // Mid-rotation transient portrait frame on confirmed foldable hardware where UIKit traits lag bounds:
                // keep Duo portrait posture instead of transiently dropping to `.compactPhone`.
                if horizontalRegular {
                    return makeDuoInnerPortraitMetrics(
                        bounds: bounds,
                        safeAreaTop: topSafe,
                        safeAreaBottom: bottomSafe,
                        detectedReservedRegions: detectedReservedRegions,
                        interfaceOrientation: interfaceOrientation
                    )
                }
                return makeDuoOuterCompactMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaLeft: leftSafe,
                    safeAreaRight: rightSafe,
                    verticalBarEdge: asymmetricEdge ?? .trailing,
                    detectedReservedRegions: detectedReservedRegions,
                    interfaceOrientation: interfaceOrientation
                )
            }
        }

        // Standard tall iPhone portrait or standard symmetric-safe-area iPhone landscape
        return makeCompactPhoneMetrics(
            bounds: bounds,
            safeAreaTop: topSafe,
            safeAreaBottom: bottomSafe,
            detectedReservedRegions: detectedReservedRegions,
            interfaceOrientation: interfaceOrientation
        )
    }

    /// Computes symmetric per-column item width inside one Duo pane (left or right of the center hinge/gap).
    public static func splitDualGridColumnWidth(
        paneWidth: Double,
        outerMargin: Double,
        interItemSpacing: Double,
        columnsPerPane: Int = 2
    ) -> Double {
        let cols = max(1, columnsPerPane)
        let clampedPane = max(0.0, paneWidth.isFinite ? paneWidth : 0.0)
        let clampedMargin = max(0.0, outerMargin.isFinite ? outerMargin : 0.0)
        let clampedSpacing = max(0.0, interItemSpacing.isFinite ? interItemSpacing : 0.0)
        let totalSpacing = clampedSpacing * Double(cols - 1)
        let available = clampedPane - clampedMargin * 2.0 - totalSpacing
        return max(0.0, available / Double(cols))
    }

    /// Bottom safe-area offset for video subtitles.
    /// In Tabletop posture (`metrics.isDuoTabletop`), lifts subtitles strictly into `topCinemaPaneRect`
    /// at least `16pt` above `hingeOcclusionRect.minY` (measured relative to `safeAreaLayoutGuide.bottomAnchor`).
    public static func subtitleSafeBottomOffset(
        for metrics: DuoPostureMetrics,
        safeAreaBottom: Double,
        isHudVisible: Bool
    ) -> Double {
        let clampedBottom = max(0.0, safeAreaBottom.isFinite ? safeAreaBottom : 0.0)
        if metrics.isDuoTabletop {
            let offsetFromWindowBottom = (metrics.bounds.height - metrics.hingeOcclusionRect.minY) + 16.0
            return max(16.0, offsetFromWindowBottom - clampedBottom)
        }
        return isHudVisible ? 128.0 : 32.0
    }

    /// Resolves iPad top status bar clearance (points) from physical top safe area and system status bar height.
    /// Guarantees at least `24pt` clearance whenever the status bar is visible so floating top chrome never collides with clock/date/battery.
    public static func padStatusBarClearance(
        physicalSafeAreaTop: Double,
        statusBarFrameHeight: Double,
        isStatusBarHidden: Bool
    ) -> Double {
        let safeTop = max(0.0, physicalSafeAreaTop.isFinite ? physicalSafeAreaTop : 0.0)
        guard !isStatusBarHidden else {
            return safeTop
        }
        let barHeight = max(0.0, statusBarFrameHeight.isFinite ? statusBarFrameHeight : 0.0)
        return max(safeTop, barHeight, 24.0)
    }

    /// Minimum top offset (from physical view top edge) for the centered iPad / regular-width top floating glass capsule.
    /// Always `>= 32pt` when the status bar is visible.
    public static func padTopCapsuleMinY(statusBarClearance: Double) -> Double {
        let clearance = max(0.0, statusBarClearance.isFinite ? statusBarClearance : 0.0)
        return clearance + 8.0
    }

    /// Target Row-1 controls centerY (points from physical top edge) aligned with the system Wi-Fi / clock axis
    /// across all 6 iPhone Duo postures (`48.0pt` standard, `40.0pt` compact outer landscape, expanded by top occlusion midY).
    public static func duoTopRowTargetCenterY(for metrics: DuoPostureMetrics) -> Double {
        if metrics.statusHeaderGeometry.rowCenterY > 0.0 {
            return metrics.statusHeaderGeometry.rowCenterY
        }
        if metrics.topRowCenterY > 0.0 {
            return metrics.topRowCenterY
        }
        switch metrics.posture {
        case .duoInnerLandscape:
            return duoInnerLandscapeRow1CenterY
        case .duoInnerPortrait:
            return duoInnerPortraitRow1CenterY
        case .duoOuterCompact:
            return duoOuterPortraitRow1CenterY
        case .duoOuterLandscape:
            return duoOuterLandscapeRow1CenterY
        case .duoPartiallyFolded:
            return metrics.isDuoBook ? duoInnerLandscapeRow1CenterY : duoInnerPortraitRow1CenterY
        case .compactPhone, .padPortrait, .padLandscape:
            return 0.0
        }
    }

    /// Leading edge clearance (points from physical leading edge) for Row-1 floating controls on all 6 Duo postures.
    /// Mirrors to tightened camera-hugging avoidance (`88pt` outer / `116pt` inner & Book) whenever `verticalBarEdge == .leading`,
    /// dynamically expanding via `occ.maxX + 10pt` around Row-1 `.occlusion`.
    public static func duoTopRowLeadingAvoidance(
        for metrics: DuoPostureMetrics,
        safeAreaLeft: Double = 0.0
    ) -> Double {
        _ = safeAreaLeft
        guard metrics.isAnyDuoPosture else {
            return metrics.topRowLeadingAvoidance > 0.0 ? metrics.topRowLeadingAvoidance : metrics.horizontalContentMargin
        }
        let headerLeading = metrics.statusHeaderGeometry.topRowLeadingAvoidance
        let dyn = row1DynamicEdgeAvoidances(
            from: metrics.reservedRegions,
            fallbackTopOcclusionUnion: metrics.topRightCameraReservedRect,
            boundsWidth: metrics.bounds.width,
            boundsHeight: metrics.bounds.height
        )
        if metrics.usesVerticalSideDock && metrics.verticalBarEdge == .leading {
            let baseline = (metrics.isDuoOuterCompact || metrics.isDuoOuterLandscape)
                ? duoOuterPortraitTopRightAvoidance
                : duoInnerTopRightAvoidance
            return max(baseline, headerLeading, metrics.topRowLeadingAvoidance, dyn.leading)
        }
        return max(headerLeading, metrics.topRowLeadingAvoidance, duoDefaultTopRowLeadingAvoidance, dyn.leading)
    }

    /// Trailing edge clearance (points from physical trailing edge) for Row-1 floating controls across all 6 Duo postures:
    /// - Outer Portrait & Outer Landscape (`.trailing`): `>= 88pt` (camera-hugging baseline, dynamically expanded by `(W - occ.minX) + 10pt`)
    /// - Inner Landscape, Book, Inner Portrait & Tabletop: `>= 116pt` (camera-hugging baseline, dynamically expanded by `(W - occ.minX) + 10pt`)
    /// - Mirrored `.leading` vertical rail: `>= 20pt` (unless trailing Row-1 `.occlusion` is present)
    public static func duoTopRowTrailingAvoidance(
        for metrics: DuoPostureMetrics,
        boundsWidth: Double? = nil,
        safeAreaRight: Double = 0.0
    ) -> Double {
        _ = safeAreaRight
        guard metrics.isAnyDuoPosture else {
            return metrics.horizontalContentMargin
        }
        let w = max(boundsWidth ?? metrics.bounds.width, metrics.bounds.width)
        let headerTrailing = metrics.statusHeaderGeometry.topRowTrailingAvoidance
        let dyn = row1DynamicEdgeAvoidances(
            from: metrics.reservedRegions,
            fallbackTopOcclusionUnion: metrics.topRightCameraReservedRect,
            boundsWidth: w,
            boundsHeight: metrics.bounds.height
        )

        if metrics.isDuoInnerPortrait || metrics.isDuoTabletop {
            return max(duoInnerTopRightAvoidance, headerTrailing, metrics.topRowTrailingAvoidance, dyn.trailing)
        }

        if metrics.usesVerticalSideDock {
            if metrics.verticalBarEdge == .leading {
                // Mirrored: vertical status/dock bar is on the leading edge, so trailing uses clean margin unless occluded.
                return max(duoDefaultTopRowLeadingAvoidance, headerTrailing, metrics.topRowTrailingAvoidance, dyn.trailing)
            }
            let baseline = (metrics.isDuoOuterCompact || metrics.isDuoOuterLandscape)
                ? duoOuterPortraitTopRightAvoidance
                : duoInnerTopRightAvoidance
            return max(baseline, headerTrailing, metrics.topRowTrailingAvoidance, dyn.trailing)
        }

        return max(metrics.horizontalContentMargin, headerTrailing, dyn.trailing)
    }

    /// Physical top offset (points from view top edge) anchoring Row-1 controls strictly level with the
    /// hardware status bar / camera axis (`48/40pt`) across all 6 iPhone Duo postures.
    public static func duoTopRowPhysicalTop(
        for metrics: DuoPostureMetrics,
        safeAreaTop: Double,
        controlHeight: Double = 40.0
    ) -> Double {
        let topSafe = max(0.0, safeAreaTop.isFinite ? safeAreaTop : 0.0)
        let h = max(24.0, controlHeight.isFinite ? controlHeight : 40.0)
        if metrics.isAnyDuoPosture {
            let targetCenterY = duoTopRowTargetCenterY(for: metrics)
            if targetCenterY > 0.0 {
                return max(6.0, targetCenterY - h * 0.5)
            }
        }
        let cameraRect = metrics.topRightCameraReservedRect
        if !cameraRect.isEmpty {
            return max(6.0, cameraRect.midY - h * 0.5)
        }
        if topSafe > h + 8.0 {
            return min(14.0, max(6.0, (topSafe - h) * 0.5))
        }
        return 6.0
    }

    /// Computes whether the Home floating header (`MarcoMovie` left + `[多仓][源管理][配置]` right) fits on a single row
    /// alongside the centered top floating capsule or drops cleanly onto a second row below the capsule.
    ///
    /// On iPad Portrait (`700pt..979pt`, covering iPad mini 744pt through iPad Pro 13" 1032pt),
    /// `MarcoPadTopTabBarView` switches into its compact portrait dock (`~316pt` total width while keeping
    /// standard `46pt` height & `4pt` concentric inset), allowing Logo, Center Dock, and Right Pills
    /// to sit on ONE single level top row (`齐平`). Narrow Split View windows (`< 700pt`) fall back to row 2.
    public static func homeHeaderLayout(
        isPad: Bool,
        effectiveWidth: Double,
        statusBarClearance: Double,
        padCapsuleMaxWidth: Double = 440.0,
        estimatedLeftWidth: Double = 152.0,
        estimatedRightWidth: Double = 186.0
    ) -> (isSingleRow: Bool, topFromPhysicalEdge: Double) {
        let w = max(0.0, effectiveWidth.isFinite ? effectiveWidth : 0.0)
        let clearance = max(0.0, statusBarClearance.isFinite ? statusBarClearance : 0.0)
        guard isPad else {
            return (isSingleRow: true, topFromPhysicalEdge: max(clearance, 6.0))
        }
        let isPortraitCompactPad = w >= 700.0 && w < 980.0
        let capsuleW: Double = {
            let base = max(0.0, padCapsuleMaxWidth.isFinite ? padCapsuleMaxWidth : 440.0)
            return isPortraitCompactPad ? min(base, 316.0) : base
        }()
        let leftW: Double = {
            let base = max(0.0, estimatedLeftWidth.isFinite ? estimatedLeftWidth : 152.0)
            return isPortraitCompactPad ? min(base, 138.0) : base
        }()
        let rightW = max(0.0, estimatedRightWidth.isFinite ? estimatedRightWidth : 186.0)
        let sideClearance = (w - capsuleW) * 0.5
        let edgePad: Double = isPortraitCompactPad ? 14.0 : 28.0
        let minRequiredSide = max(leftW, rightW) + edgePad
        if (w >= 980.0 && sideClearance >= minRequiredSide)
            || (isPortraitCompactPad && sideClearance >= minRequiredSide)
        {
            // Align top offset so 40pt/36pt brand logo and 34pt right pills share the same centerY
            // as MarcoPadTopTabBarView (dockTop = clearance + 8, height = 46 -> centerY = clearance + 31).
            return (isSingleRow: true, topFromPhysicalEdge: clearance + 11.0)
        }
        return (isSingleRow: false, topFromPhysicalEdge: clearance + 58.0)
    }

    /// Computes exact physical-top Y offset so a header view of `itemHeight` shares the exact vertical
    /// midline (`centerY`) with the centered iPad top dock (`dockTop + dockHeight * 0.5`).
    public static func padHeaderAlignedTopOffset(
        dockTop: Double,
        dockHeight: Double = 46.0,
        itemHeight: Double
    ) -> Double {
        let dTop = max(0.0, dockTop.isFinite ? dockTop : 0.0)
        let dH = max(24.0, dockHeight.isFinite ? dockHeight : 46.0)
        let iH = max(16.0, itemHeight.isFinite ? itemHeight : 34.0)
        return max(4.0, (dTop + dH * 0.5 - iH * 0.5).rounded())
    }

    /// Responsive column count for the Home curated widescreen topic bento shelf (`光影风向标`).
    public static func curatedTopicBentoColumns(usableWidth: Double) -> Int {
        let w = max(0.0, usableWidth.isFinite ? usableWidth : 0.0)
        if w >= 960.0 {
            return 4
        }
        if w >= 680.0 {
            return 3
        }
        return 2
    }

    /// Responsive card width for the iPad Home Continue Watching (`继续观看`) horizontal shelf.
    public static func continueWatchingCardWidth(usableWidth: Double, isLandscape: Bool) -> Double {
        let w = max(0.0, usableWidth.isFinite ? usableWidth : 0.0)
        if isLandscape {
            return min(max(w / 4.25, 236.0), 276.0)
        }
        return min(max(w / 3.25, 220.0), 260.0)
    }

    // MARK: - iPad Curated Section Full-Row Adaptive Metrics

    public struct PadCuratedGridMetrics: Equatable, Sendable {
        public let columns: Int
        public let cardWidth: Double
        public let cardHeight: Double
        public let interItemSpacing: Double
        public let interRowSpacing: Double
        public let isHorizontalScroll: Bool

        public init(
            columns: Int,
            cardWidth: Double,
            cardHeight: Double,
            interItemSpacing: Double,
            interRowSpacing: Double,
            isHorizontalScroll: Bool
        ) {
            self.columns = columns
            self.cardWidth = cardWidth
            self.cardHeight = cardHeight
            self.interItemSpacing = interItemSpacing
            self.interRowSpacing = interRowSpacing
            self.isHorizontalScroll = isHorizontalScroll
        }
    }

    /// Adaptive full-row layout metrics for iPad `口碑严选` & `制片厂画廊` (`CuratedEditorialCardCell`).
    /// - 1..3 items (e.g. `制片厂画廊` 3 cards): ALWAYS 1 single full-width row filling 100% of `usableWidth`
    ///   in BOTH Landscape and Portrait (zero premature wrapping!).
    /// - 4 items (e.g. `口碑严选` 4 cards): 4-col single full-width row in Landscape (`usableWidth >= 900`),
    ///   2×2 full-width grid in Portrait (`usableWidth < 900`).
    /// - 5+ items: 4-col rows in Landscape, 2-col rows in Portrait.
    public static func padEditorialOrStudioMetrics(
        usableWidth: Double,
        itemCount: Int
    ) -> PadCuratedGridMetrics {
        let w = max(320.0, usableWidth.isFinite ? usableWidth : 768.0)
        let count = max(1, itemCount)
        let spacing: Double = w >= 900.0 ? 14.0 : 12.0
        let cols: Int
        if count <= 3 {
            cols = count
        } else if w >= 900.0 {
            cols = min(count, 4)
        } else {
            cols = 2
        }
        let cardW = floor((w - spacing * Double(cols - 1)) / Double(cols))
        let cardH: Double = cardW >= 300.0 ? 132.0 : 126.0
        return PadCuratedGridMetrics(
            columns: cols,
            cardWidth: cardW,
            cardHeight: cardH,
            interItemSpacing: spacing,
            interRowSpacing: spacing,
            isHorizontalScroll: false
        )
    }

    /// Adaptive full-row layout metrics for iPad `精选海报墙` (`CuratedMosaicCardCell`).
    /// 3-item mosaic always fills 100% of ONE single row in both Landscape and Portrait.
    public static func padMosaicMetrics(
        usableWidth: Double,
        itemCount: Int
    ) -> PadCuratedGridMetrics {
        let w = max(320.0, usableWidth.isFinite ? usableWidth : 768.0)
        let count = max(1, itemCount)
        let spacing: Double = w >= 900.0 ? 14.0 : 12.0
        let cols = min(count, 3)
        let cardW = floor((w - spacing * Double(cols - 1)) / Double(cols))
        let cardH = min(max((cardW * 0.56).rounded(), 176.0), 214.0)
        return PadCuratedGridMetrics(
            columns: cols,
            cardWidth: cardW,
            cardHeight: cardH,
            interItemSpacing: spacing,
            interRowSpacing: spacing,
            isHorizontalScroll: false
        )
    }

    /// Adaptive full-row layout metrics for iPad `心情胶囊` (`CuratedMoodCardCell`).
    /// Landscape fits up to 6 equal-width cards in 1 full row; Portrait uses a clean 3×2 full-width grid.
    public static func padMoodCapsuleMetrics(
        usableWidth: Double,
        itemCount: Int
    ) -> PadCuratedGridMetrics {
        let w = max(320.0, usableWidth.isFinite ? usableWidth : 768.0)
        let count = max(1, itemCount)
        let spacing: Double = w >= 900.0 ? 12.0 : 10.0
        let cols: Int
        if count <= 3 {
            cols = count
        } else if w >= 920.0 {
            cols = min(count, 6)
        } else {
            cols = min(count, 3)
        }
        let cardW = floor((w - spacing * Double(cols - 1)) / Double(cols))
        let cardH: Double = w >= 920.0 ? 84.0 : 80.0
        return PadCuratedGridMetrics(
            columns: cols,
            cardWidth: cardW,
            cardHeight: cardH,
            interItemSpacing: spacing,
            interRowSpacing: spacing,
            isHorizontalScroll: false
        )
    }

    /// Adaptive single-row horizontal shelf metrics for iPad `热播剧影榜` (`CuratedHotPosterCell`)
    /// so TOP 1, 2, 3, 4... flow naturally left-to-right and fill exact columns across the viewport.
    public static func padHotStreamMetrics(
        usableWidth: Double,
        isLandscape: Bool
    ) -> PadCuratedGridMetrics {
        let w = max(320.0, usableWidth.isFinite ? usableWidth : 768.0)
        let spacing: Double = isLandscape ? 14.0 : 12.0
        let visibleCols: Int = {
            if isLandscape {
                return w >= 1180.0 ? 6 : 5
            }
            return w >= 780.0 ? 4 : 3
        }()
        let cardW = floor((w - spacing * Double(visibleCols - 1)) / Double(visibleCols))
        let cardH = (cardW * 1.5).rounded() + 74.0
        return PadCuratedGridMetrics(
            columns: visibleCols,
            cardWidth: cardW,
            cardHeight: cardH,
            interItemSpacing: spacing,
            interRowSpacing: spacing,
            isHorizontalScroll: true
        )
    }

    // MARK: - iPad Video Detail Tailored Landscape & Portrait Layout Math

    public struct PadDetailEpisodeLayoutMetrics: Equatable, Sendable {
        public let columns: Int
        public let cardWidth: Double
        public let cardHeight: Double
        public let stillHeight: Double
        public let interItemSpacing: Double
        public let isSingleMovieCard: Bool

        public init(
            columns: Int,
            cardWidth: Double,
            cardHeight: Double,
            stillHeight: Double,
            interItemSpacing: Double,
            isSingleMovieCard: Bool
        ) {
            self.columns = columns
            self.cardWidth = cardWidth
            self.cardHeight = cardHeight
            self.stillHeight = stillHeight
            self.interItemSpacing = interItemSpacing
            self.isSingleMovieCard = isSingleMovieCard
        }
    }

    /// Tailored hero height for iPad `VideoDetailViewController` in Landscape vs Portrait:
    /// - Landscape: compact cinema header (`50%` height, clamped `370..450pt`) so Route Deck + first episode row
    ///   are immediately visible above the fold without wasting screen space.
    /// - Portrait: widescreen-friendly hero (`44%` height, clamped `400..490pt`) so 16:9 backdrops frame cleanly
    ///   without excessive vertical crop.
    public static func padDetailHeroHeight(
        containerWidth: Double,
        containerHeight: Double,
        isLandscape: Bool
    ) -> Double {
        let w = max(320.0, containerWidth.isFinite ? containerWidth : 768.0)
        let h = max(480.0, containerHeight.isFinite ? containerHeight : 1024.0)
        if isLandscape {
            return min(max((h * 0.50).rounded(), 370.0), 450.0)
        }
        let targetFromWidth = (w / 1.72).rounded()
        let targetFromHeight = (h * 0.44).rounded()
        return min(max(min(targetFromWidth, targetFromHeight), 390.0), 490.0)
    }

    /// Whether iPad Detail arranges `routeControlCard` and `sourceResourceTitleBar + noticeBannerCard`
    /// side-by-side in a compact 2-column horizontal control deck instead of 3 stretched full-width strips.
    public static func padDetailUsesHorizontalControlDeck(
        containerWidth: Double,
        isPad: Bool
    ) -> Bool {
        guard isPad else { return false }
        let w = max(0.0, containerWidth.isFinite ? containerWidth : 0.0)
        return w >= 700.0
    }

    /// Tailored episode grid sizing for iPad Detail:
    /// - Single-episode movie (`episodeCount == 1`): sleek horizontal cinema card (`height = 128pt`, `width <= 680pt`),
    ///   avoiding an awkward half-screen oversized empty box.
    /// - Multi-episode series: 4-col (or 5-col on 13") in Landscape, 3-col (or 4-col wide) in Portrait,
    ///   with `stillHeight` strictly matched to `round(cardWidth * 9 / 16)` so zero internal black void appears!
    public static func padDetailEpisodeMetrics(
        usableWidth: Double,
        isLandscape: Bool,
        episodeCount: Int
    ) -> PadDetailEpisodeLayoutMetrics {
        let w = max(320.0, usableWidth.isFinite ? usableWidth : 768.0)
        let spacing: Double = 12.0
        if episodeCount == 1 {
            let cardW = min(w, isLandscape ? 680.0 : w)
            return PadDetailEpisodeLayoutMetrics(
                columns: 1,
                cardWidth: cardW,
                cardHeight: 128.0,
                stillHeight: 128.0,
                interItemSpacing: spacing,
                isSingleMovieCard: true
            )
        }
        let cols: Int
        if isLandscape {
            cols = w >= 1200.0 ? 5 : 4
        } else {
            cols = w >= 920.0 ? 4 : 3
        }
        let cardW = max(176.0, floor((w - spacing * Double(cols - 1)) / Double(cols)))
        let stillH = (cardW * 9.0 / 16.0).rounded()
        let footerH: Double = 78.0
        return PadDetailEpisodeLayoutMetrics(
            columns: cols,
            cardWidth: cardW,
            cardHeight: stillH + footerH,
            stillHeight: stillH,
            interItemSpacing: spacing,
            isSingleMovieCard: false
        )
    }

    // MARK: - Reserved Region & Vertical Side Dock Geometry Helpers

    private static func occlusionEdgeAvoidances(
        rect: DuoLayoutRect,
        boundsWidth: Double
    ) -> (leading: Double, trailing: Double) {
        guard !rect.isEmpty, boundsWidth > 0.0 else { return (0.0, 0.0) }
        let trailingAvoid: Double = (rect.maxX >= boundsWidth * 0.5)
            ? (max(0.0, boundsWidth - rect.minX) + duoRow1OcclusionPadding)
            : 0.0
        let leadingAvoid: Double = (rect.minX <= boundsWidth * 0.5 && rect.maxX <= boundsWidth * 0.65)
            ? (max(0.0, rect.maxX) + duoRow1OcclusionPadding)
            : 0.0
        return (leadingAvoid, trailingAvoid)
    }

    private static func mergedReservedRegions(
        base: [DuoReservedRegion],
        synthesizing kind: DuoReservedRegionKind,
        rect: DuoLayoutRect
    ) -> [DuoReservedRegion] {
        guard !rect.isEmpty else { return base }
        if base.contains(where: { $0.kind == kind && !$0.rect.isEmpty }) {
            return base
        }
        return base + [DuoReservedRegion(kind: kind, rect: rect)]
    }

    private struct VerticalDockGeometry {
        let dockRect: DuoLayoutRect
        let topClearance: Double
        let bottomClearance: Double
        let leftContentInset: Double
        let rightContentInset: Double
        let compactMode: Bool
    }

    private static func makeVerticalSideDockGeometry(
        posture: MarcoDevicePosture,
        partialFoldMode: DuoPartialFoldSplitMode,
        boundsWidth w: Double,
        boundsHeight h: Double,
        edge: DuoVerticalBarEdge,
        compact: Bool,
        minimumTopClearance: Double,
        safeAreaLeft: Double,
        safeAreaRight: Double,
        safeAreaBottom: Double,
        cameraRect: DuoLayoutRect,
        bottomEdgeOcclusionRect: DuoLayoutRect,
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> VerticalDockGeometry {
        let effectiveEdge: DuoVerticalBarEdge = (edge == .leading) ? .leading : .trailing
        let targetDockW = compact ? compactOuterLandscapeVerticalDockWidth : defaultVerticalDockWidth
        let dockW = min(targetDockW, w)
        // Align vertical dock center axis strictly to 48pt from the attached physical screen edge:
        // - Standard 56pt dock: edgeOffset = 48 - 28 = 20pt (`trailing = -20pt` or `leading = +20pt`)
        // - Compact 52pt dock:  edgeOffset = 48 - 26 = 22pt (`trailing = -22pt` or `leading = +22pt`)
        // NEVER subtract safeRight=84pt which pushes the dock into page content!
        let edgeOffset = max(4.0, verticalDockCenterAxisFromEdge - dockW * 0.5)
        let dockX: Double
        if effectiveEdge == .leading {
            dockX = min(edgeOffset, max(0.0, w - dockW))
        } else {
            dockX = max(0.0, w - edgeOffset - dockW)
        }

        let cameraAvoidY: Double = (!cameraRect.isEmpty && cameraRect.maxY <= h * 0.45)
            ? (cameraRect.maxY + 12.0)
            : 0.0
        let topClearance = max(minimumTopClearance, cameraAvoidY)
        let baseBottomMargin = compact
            ? (max(safeAreaBottom, 12.0) + 8.0)
            : (max(safeAreaBottom, 16.0) + 12.0)
        let needsBottomAvoidance = hasBottomRightCameraAvoidance(
            posture: posture,
            partialFoldMode: partialFoldMode,
            verticalBarEdge: effectiveEdge,
            interfaceOrientation: interfaceOrientation,
            bottomEdgeOcclusionRect: bottomEdgeOcclusionRect
        )
        let bottomMargin: Double
        let lowerBias: Double
        if needsBottomAvoidance {
            let occClearance: Double = bottomEdgeOcclusionRect.isEmpty
                ? 0.0
                : (max(0.0, h - bottomEdgeOcclusionRect.minY) + 12.0)
            let minCameraFloor: Double = (posture == .duoOuterLandscape || compact)
                ? duoOuterLandscapeBottomCameraRailClearance
                : duoInnerBottomCameraRailClearance
            bottomMargin = max(baseBottomMargin, minCameraFloor, occClearance)
            lowerBias = duoBottomCameraVerticalRailLowerBias
        } else {
            bottomMargin = baseBottomMargin
            lowerBias = compact ? duoOuterLandscapeVerticalRailLowerBias : duoDefaultVerticalRailLowerBias
        }
        let availableBandH = max(0.0, h - topClearance - bottomMargin)
        let maxDockH = compact ? compactOuterLandscapeVerticalDockMaxHeight : 310.0
        let dockH = min(maxDockH, availableBandH)
        let dockY = topClearance + max(0.0, (availableBandH - dockH) * lowerBias)

        let dockRect = DuoLayoutRect(x: dockX, y: dockY, width: dockW, height: dockH)
        let physicalEdgeSafe = (effectiveEdge == .leading) ? safeAreaLeft : safeAreaRight
        let effectiveContentClearance = w > 0.0
            ? (max(physicalEdgeSafe, defaultVerticalDockPhysicalBandWidth) + defaultVerticalDockContentGap)
            : 0.0

        return VerticalDockGeometry(
            dockRect: dockRect,
            topClearance: topClearance,
            bottomClearance: bottomMargin,
            leftContentInset: effectiveEdge == .leading ? effectiveContentClearance : 0.0,
            rightContentInset: effectiveEdge == .trailing ? effectiveContentClearance : 0.0,
            compactMode: compact
        )
    }

    // MARK: - Private Posture Builders

    private static func makeCompactPhoneMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let modalHeight = max(0.0, bounds.height - safeAreaTop - safeAreaBottom)
        let modalRect = DuoLayoutRect(
            x: 0.0,
            y: safeAreaTop,
            width: bounds.width,
            height: modalHeight
        )
        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: bounds.height
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: bounds.height
        )

        return DuoPostureMetrics(
            posture: .compactPhone,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 16.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: .none,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 0,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 1: Folded Outer Cover Portrait (`.duoOuterCompact`)
    /// - Vertical side dock (56pt, center axis 48pt -> edgeOffset 20pt, lower bias 0.62), top clearance >= 182pt, bottom dock HIDDEN
    /// - Row-1 centerY = 46pt, statusBandHeight = 54pt, trailing avoidance >= 208pt (mirrored when `.leading`)
    private static func makeDuoOuterCompactMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaLeft: Double,
        safeAreaRight: Double,
        verticalBarEdge: DuoVerticalBarEdge,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let edge: DuoVerticalBarEdge = (verticalBarEdge == .leading) ? .leading : .trailing

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )

        let dock = makeVerticalSideDockGeometry(
            posture: .duoOuterCompact,
            partialFoldMode: .none,
            boundsWidth: w,
            boundsHeight: h,
            edge: edge,
            compact: false,
            minimumTopClearance: duoOuterPortraitDockTopClearance,
            safeAreaLeft: safeAreaLeft,
            safeAreaRight: safeAreaRight,
            safeAreaBottom: safeAreaBottom,
            cameraRect: detectedCamera,
            bottomEdgeOcclusionRect: detectedBottomCamera,
            interfaceOrientation: interfaceOrientation
        )

        let modalHeight = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalX = edge == .leading ? dock.leftContentInset : 0.0
        let modalW = max(0.0, w - dock.leftContentInset - dock.rightContentInset)
        let modalRect = DuoLayoutRect(
            x: modalX,
            y: safeAreaTop,
            width: modalW,
            height: modalHeight
        )

        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )
        let topLeading = edge == .leading
            ? max(duoOuterPortraitTopRightAvoidance, occ.leading)
            : max(duoDefaultTopRowLeadingAvoidance, occ.leading)
        let topTrailing = edge == .trailing
            ? max(duoOuterPortraitTopRightAvoidance, occ.trailing)
            : max(duoDefaultTopRowLeadingAvoidance, occ.trailing)

        return DuoPostureMetrics(
            posture: .duoOuterCompact,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 16.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: edge,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: dock.dockRect,
            contentRightInsetForVerticalDock: dock.rightContentInset,
            evenGridColumns: 0,
            contentLeftInsetForVerticalDock: dock.leftContentInset,
            verticalSideDockTopClearance: dock.topClearance,
            verticalSideDockCompactMode: false,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoOuterPortraitRow1CenterY,
            topRowLeadingAvoidance: topLeading,
            topRowTrailingAvoidance: topTrailing,
            verticalSideDockBottomClearance: dock.bottomClearance,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 2: Folded Outer Cover Landscape (`.duoOuterLandscape`)
    /// - Compact vertical side dock (52pt width, 36pt buttons, total height <= 310pt, center axis 48pt -> edgeOffset 22pt, lower bias 0.58)
    /// - Top clearance >= 96pt; supports both `.leading` and `.trailing` rotation mirroring; bottom dock HIDDEN
    /// - Row-1 centerY = 40pt, statusBandHeight = 46pt with mirrored camera-hugging clearance (`88pt`)
    private static func makeDuoOuterLandscapeMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaLeft: Double,
        safeAreaRight: Double,
        verticalBarEdge: DuoVerticalBarEdge,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let edge: DuoVerticalBarEdge = (verticalBarEdge == .leading) ? .leading : .trailing

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )

        let dock = makeVerticalSideDockGeometry(
            posture: .duoOuterLandscape,
            partialFoldMode: .none,
            boundsWidth: w,
            boundsHeight: h,
            edge: edge,
            compact: true,
            minimumTopClearance: duoOuterLandscapeDockTopClearance,
            safeAreaLeft: safeAreaLeft,
            safeAreaRight: safeAreaRight,
            safeAreaBottom: safeAreaBottom,
            cameraRect: detectedCamera,
            bottomEdgeOcclusionRect: detectedBottomCamera,
            interfaceOrientation: interfaceOrientation
        )

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let usableW = max(0.0, w - dock.leftContentInset - dock.rightContentInset)
        let modalW = max(0.0, min(520.0, usableW - 24.0))
        let modalH = max(0.0, min(420.0, availableH - 24.0))
        let modalX = dock.leftContentInset + max(12.0, (usableW - modalW) * 0.5)
        let modalY = safeAreaTop + max(12.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )
        let topLeading = edge == .leading
            ? max(duoOuterLandscapeTopRightAvoidance, occ.leading)
            : max(duoDefaultTopRowLeadingAvoidance, occ.leading)
        let topTrailing = edge == .trailing
            ? max(duoOuterLandscapeTopRightAvoidance, occ.trailing)
            : max(duoDefaultTopRowLeadingAvoidance, occ.trailing)

        return DuoPostureMetrics(
            posture: .duoOuterLandscape,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 16.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: edge,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: dock.dockRect,
            contentRightInsetForVerticalDock: dock.rightContentInset,
            evenGridColumns: 0,
            contentLeftInsetForVerticalDock: dock.leftContentInset,
            verticalSideDockTopClearance: dock.topClearance,
            verticalSideDockCompactMode: true,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoOuterLandscapeRow1CenterY,
            topRowLeadingAvoidance: topLeading,
            topRowTrailingAvoidance: topTrailing,
            verticalSideDockBottomClearance: dock.bottomClearance,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 5: Unfolded Inner Landscape (`.duoInnerLandscape`)
    /// - Standard 56pt vertical side dock aligned to 48pt status axis (`trailing = -20pt` / `leading = +20pt`, lower bias 0.62), top clearance >= 136pt
    /// - Row-1 centerY = 48pt, statusBandHeight = 44pt, camera-side avoidance >= 116pt (expanded by Row-1 `.occlusion`)
    /// - Full-bleed Hero extending beneath smoked glass dock; content clears dock without double inset
    private static func makeDuoInnerLandscapeMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaLeft: Double,
        safeAreaRight: Double,
        verticalBarEdge: DuoVerticalBarEdge,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let edge: DuoVerticalBarEdge = (verticalBarEdge == .leading) ? .leading : .trailing

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )

        let dock = makeVerticalSideDockGeometry(
            posture: .duoInnerLandscape,
            partialFoldMode: .none,
            boundsWidth: w,
            boundsHeight: h,
            edge: edge,
            compact: false,
            minimumTopClearance: duoInnerLandscapeDockTopClearance,
            safeAreaLeft: safeAreaLeft,
            safeAreaRight: safeAreaRight,
            safeAreaBottom: safeAreaBottom,
            cameraRect: detectedCamera,
            bottomEdgeOcclusionRect: detectedBottomCamera,
            interfaceOrientation: interfaceOrientation
        )

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let usableW = max(0.0, w - dock.leftContentInset - dock.rightContentInset)
        let modalW = max(0.0, min(620.0, usableW - 32.0))
        let modalH = max(0.0, min(660.0, availableH - 40.0))
        let modalX = dock.leftContentInset + max(16.0, (usableW - modalW) * 0.5)
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )
        let topLeading = edge == .leading
            ? max(duoInnerTopRightAvoidance, occ.leading)
            : max(duoDefaultTopRowLeadingAvoidance, occ.leading)
        let topTrailing = edge == .trailing
            ? max(duoInnerTopRightAvoidance, occ.trailing)
            : max(duoDefaultTopRowLeadingAvoidance, occ.trailing)

        return DuoPostureMetrics(
            posture: .duoInnerLandscape,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: edge,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: dock.dockRect,
            contentRightInsetForVerticalDock: dock.rightContentInset,
            evenGridColumns: 4,
            contentLeftInsetForVerticalDock: dock.leftContentInset,
            verticalSideDockTopClearance: dock.topClearance,
            verticalSideDockCompactMode: false,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoInnerLandscapeRow1CenterY,
            topRowLeadingAvoidance: topLeading,
            topRowTrailingAvoidance: topTrailing,
            verticalSideDockBottomClearance: dock.bottomClearance,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 6: Unfolded Inner Portrait (`.duoInnerPortrait`)
    /// - Centered bottom floating Liquid Glass dock (`maxWidth 430pt`), ZERO vertical dock, ZERO top glass capsule
    /// - Row-1 centerY = 48pt, statusBandHeight = 44pt, right camera-hugging avoidance >= 116pt
    /// - 2:3 non-collage portrait Hero + 4-column grid
    private static func makeDuoInnerPortraitMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalW = max(0.0, min(620.0, w - 32.0))
        let modalH = max(0.0, min(660.0, availableH - 40.0))
        let modalX = (w - modalW) * 0.5
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )

        return DuoPostureMetrics(
            posture: .duoInnerPortrait,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: .none,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 4,
            contentLeftInsetForVerticalDock: 0.0,
            verticalSideDockTopClearance: 0.0,
            verticalSideDockCompactMode: false,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoInnerPortraitRow1CenterY,
            topRowLeadingAvoidance: max(duoDefaultTopRowLeadingAvoidance, occ.leading),
            topRowTrailingAvoidance: max(duoInnerTopRightAvoidance, occ.trailing),
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 4: Partially Folded Book Vertical (`.duoPartiallyFolded` + `.bookVertical`)
    /// - 40pt vertical division crease (`x = 455..495pt` on 950pt width) with ZERO controls/text
    /// - Left page `0..455pt`; right page `495..867pt` (with right 84pt vertical dock), or `495..927pt` on Detail (no right dock)
    /// - Retains right 84pt vertical side dock (`56pt` centered at 48pt axis -> `trailing = -20pt`, lower bias 0.62, top clearance >= 136pt)
    /// - Row-1 centerY = 48pt, camera-hugging trailing avoidance >= 116pt, top bar split across left & right pages without crossing crease
    private static func makeDuoBookFoldedMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaLeft: Double,
        safeAreaRight: Double,
        hingeWidth: Double,
        verticalBarEdge: DuoVerticalBarEdge,
        detectedHingeRect: DuoLayoutRect?,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let edge: DuoVerticalBarEdge = (verticalBarEdge == .leading) ? .leading : .trailing

        let hingeRect: DuoLayoutRect
        if let detected = detectedHingeRect, !detected.isEmpty {
            let widenedW = min(w, max(detected.width, defaultBookFoldedHingeWidth))
            let clampedX = min(max(0.0, detected.midX - widenedW * 0.5), max(0.0, w - widenedW))
            hingeRect = DuoLayoutRect(x: clampedX, y: 0.0, width: widenedW, height: h)
        } else {
            let baseHingeW = max(hingeWidth, defaultBookFoldedHingeWidth)
            let maxAllowedW = max(defaultBookFoldedHingeWidth, w * 0.12)
            let hingeW = min(w, min(baseHingeW, maxAllowedW))
            let hingeX = (w - hingeW) * 0.5
            hingeRect = DuoLayoutRect(x: hingeX, y: 0.0, width: hingeW, height: h)
        }

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )

        let dock = makeVerticalSideDockGeometry(
            posture: .duoPartiallyFolded,
            partialFoldMode: .bookVertical,
            boundsWidth: w,
            boundsHeight: h,
            edge: edge,
            compact: false,
            minimumTopClearance: duoInnerLandscapeDockTopClearance,
            safeAreaLeft: safeAreaLeft,
            safeAreaRight: safeAreaRight,
            safeAreaBottom: safeAreaBottom,
            cameraRect: detectedCamera,
            bottomEdgeOcclusionRect: detectedBottomCamera,
            interfaceOrientation: interfaceOrientation
        )

        let dockBand = max(edge == .leading ? safeAreaLeft : safeAreaRight, defaultVerticalDockPhysicalBandWidth)
        let leadingRect: DuoLayoutRect
        let trailingRect: DuoLayoutRect
        let detailTrailingRect: DuoLayoutRect
        if edge == .leading {
            let leadingStart = min(dockBand, hingeRect.minX)
            leadingRect = DuoLayoutRect(
                x: leadingStart,
                y: 0.0,
                width: max(0.0, hingeRect.minX - leadingStart),
                height: h
            )
            trailingRect = DuoLayoutRect(
                x: hingeRect.maxX,
                y: 0.0,
                width: max(0.0, w - hingeRect.maxX),
                height: h
            )
            detailTrailingRect = DuoLayoutRect(
                x: hingeRect.maxX,
                y: 0.0,
                width: max(0.0, w - duoDetailSymmetricalContentMargin - hingeRect.maxX),
                height: h
            )
        } else {
            leadingRect = DuoLayoutRect(x: 0.0, y: 0.0, width: hingeRect.minX, height: h)
            let rightUsableLimit = max(hingeRect.maxX, w - dockBand)
            trailingRect = DuoLayoutRect(
                x: hingeRect.maxX,
                y: 0.0,
                width: max(0.0, rightUsableLimit - hingeRect.maxX),
                height: h
            )
            let detailRightLimit = max(hingeRect.maxX, w - duoDetailSymmetricalContentMargin)
            detailTrailingRect = DuoLayoutRect(
                x: hingeRect.maxX,
                y: 0.0,
                width: max(0.0, detailRightLimit - hingeRect.maxX),
                height: h
            )
        }

        // Single-pane modal strictly inside trailingPaneRect (clears BOTH the 40pt vertical hinge AND the 84pt vertical dock).
        let trailingW = trailingRect.width
        let modalInsetX = min(16.0, trailingW * 0.5)
        let modalW = max(0.0, trailingW - modalInsetX * 2.0)
        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let desiredModalH = min(max(availableH - 40.0, 320.0), 660.0)
        let modalH = min(desiredModalH, max(0.0, availableH - 16.0))
        let modalX = trailingRect.minX + modalInsetX
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let regions = mergedReservedRegions(
            base: detectedReservedRegions,
            synthesizing: .verticalFoldHinge,
            rect: hingeRect
        )

        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )
        let topLeading = edge == .leading
            ? max(duoInnerTopRightAvoidance, occ.leading)
            : max(duoDefaultTopRowLeadingAvoidance, occ.leading)
        let topTrailing = edge == .trailing
            ? max(duoInnerTopRightAvoidance, occ.trailing)
            : max(duoDefaultTopRowLeadingAvoidance, occ.trailing)

        return DuoPostureMetrics(
            posture: .duoPartiallyFolded,
            bounds: bounds,
            hingeOcclusionRect: hingeRect,
            leadingPaneRect: leadingRect,
            trailingPaneRect: trailingRect,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 2,
            partialFoldMode: .bookVertical,
            verticalBarEdge: edge,
            reservedRegions: regions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: dock.dockRect,
            contentRightInsetForVerticalDock: dock.rightContentInset,
            evenGridColumns: 4,
            contentLeftInsetForVerticalDock: dock.leftContentInset,
            verticalSideDockTopClearance: dock.topClearance,
            verticalSideDockCompactMode: false,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoInnerLandscapeRow1CenterY,
            topRowLeadingAvoidance: topLeading,
            topRowTrailingAvoidance: topTrailing,
            detailTrailingPaneRect: detailTrailingRect,
            verticalSideDockBottomClearance: dock.bottomClearance,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    /// Posture 3: Partially Folded Tabletop Horizontal (`.duoPartiallyFolded` + `.tabletopHorizontal`)
    /// - 40pt horizontal division crease (`y = 455..495pt` on 950pt height) with ZERO controls/text
    /// - Upper pane (`0..455pt`): pure showcase (455pt Home Hero / Detail Poster+Title+Play / 16:9 Player)
    /// - Lower pane (`495..950pt`): independent scrollable console + centered bottom `MarcoFloatingDockView` (maxWidth 430pt; NO `MarcoPadTopTabBarView`)
    /// - Row-1 centerY = 48pt, right camera-hugging avoidance >= 116pt
    private static func makeDuoTabletopMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        hingeHeight: Double,
        detectedCreaseRect: DuoLayoutRect?,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        _ = safeAreaTop
        let w = bounds.width
        let h = bounds.height

        let hingeRect: DuoLayoutRect
        if let detected = detectedCreaseRect, !detected.isEmpty {
            hingeRect = detected
        } else {
            let desiredCreaseH = min(max(hingeHeight, defaultHorizontalCreaseHeight), max(defaultHorizontalCreaseHeight, h * 0.08))
            let creaseH = min(h, desiredCreaseH)
            let creaseY = (h - creaseH) * 0.5
            hingeRect = DuoLayoutRect(x: 0.0, y: creaseY, width: w, height: creaseH)
        }

        let topCinemaRect = DuoLayoutRect(x: 0.0, y: 0.0, width: w, height: hingeRect.minY)
        let bottomDeckRect = DuoLayoutRect(
            x: 0.0,
            y: hingeRect.maxY,
            width: w,
            height: max(0.0, h - hingeRect.maxY)
        )

        // Anchor single-pane modal strictly inside bottomDeckPaneRect (inset 12pt, minY >= hingeRect.maxY).
        let modalInsetX = min(12.0, w * 0.5)
        let modalInsetTop = 12.0
        let modalInsetBottom = max(12.0, safeAreaBottom + 8.0)
        let modalW = max(0.0, w - modalInsetX * 2.0)
        let modalH = max(0.0, bottomDeckRect.height - modalInsetTop - modalInsetBottom)
        let modalRect = DuoLayoutRect(
            x: modalInsetX,
            y: bottomDeckRect.minY + modalInsetTop,
            width: modalW,
            height: modalH
        )

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let occ = row1DynamicEdgeAvoidances(
            from: detectedReservedRegions,
            fallbackTopOcclusionUnion: detectedCamera,
            boundsWidth: w,
            boundsHeight: h
        )
        let regions = mergedReservedRegions(
            base: detectedReservedRegions,
            synthesizing: .horizontalFoldCrease,
            rect: hingeRect
        )

        return DuoPostureMetrics(
            posture: .duoPartiallyFolded,
            bounds: bounds,
            hingeOcclusionRect: hingeRect,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: topCinemaRect,
            bottomDeckPaneRect: bottomDeckRect,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .tabletopHorizontal,
            verticalBarEdge: .none,
            reservedRegions: regions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 0,
            contentLeftInsetForVerticalDock: 0.0,
            verticalSideDockTopClearance: 0.0,
            verticalSideDockCompactMode: false,
            verticalSideDockCenterAxisFromEdge: verticalDockCenterAxisFromEdge,
            topRowCenterY: duoInnerPortraitRow1CenterY,
            topRowLeadingAvoidance: max(duoDefaultTopRowLeadingAvoidance, occ.leading),
            topRowTrailingAvoidance: max(duoInnerTopRightAvoidance, occ.trailing),
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    private static func makePadMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion],
        interfaceOrientation: DuoInterfaceOrientationHint
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let isLandscape = (w > h) || (w >= 920.0 && w >= h)
        let posture: MarcoDevicePosture = isLandscape ? .padLandscape : .padPortrait
        let margin: Double = isLandscape ? 36.0 : 28.0

        let clearance = padStatusBarClearance(
            physicalSafeAreaTop: safeAreaTop,
            statusBarFrameHeight: 24.0,
            isStatusBarHidden: false
        )
        let desiredNavW = min(max(w - 280.0, 320.0), 440.0)
        let navW = min(desiredNavW, max(0.0, w - 32.0))
        let navX = (w - navW) * 0.5
        let topNavRect = DuoLayoutRect(
            x: navX,
            y: padTopCapsuleMinY(statusBarClearance: clearance),
            width: navW,
            height: 46.0
        )

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalW = max(0.0, min(780.0, w - 48.0))
        let modalH = max(0.0, min(660.0, availableH - 48.0))
        let modalX = (w - modalW) * 0.5
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let detectedCamera = topEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )
        let detectedBottomCamera = bottomEdgeOcclusionUnion(
            from: detectedReservedRegions,
            boundsHeight: h
        )

        return DuoPostureMetrics(
            posture: posture,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: bounds,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: topNavRect,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: margin,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: .none,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 0,
            bottomEdgeCameraReservedRect: detectedBottomCamera,
            interfaceOrientationHint: interfaceOrientation
        )
    }

    // MARK: - V26 Curated Discovery Full-Bleed Coaxial Stage & 3D Perspective Math

    /// Coaxial Duo layout metrics for `CuratedPosterWallViewController` keeping the title stack
    /// and full-bleed `stageHostContainer` aligned on the exact same vertical center axis while
    /// clearing only the compact vertical rail net width (`68pt` outer landscape / `80pt` standard).
    public struct DuoCuratedStageLayoutSpec: Equatable, Hashable, Sendable {
        public let railNetClearance: Double
        public let stageLeadingInset: Double
        public let stageTrailingInset: Double
        public let stageTop: Double
        public let captionTop: Double
        public let captionLeadingInset: Double
        public let captionTrailingInset: Double
        public let captionCenterXOffset: Double
        public let stageCenterX: Double
        public let captionCenterX: Double

        public init(
            railNetClearance: Double,
            stageLeadingInset: Double,
            stageTrailingInset: Double,
            stageTop: Double,
            captionTop: Double,
            captionLeadingInset: Double,
            captionTrailingInset: Double,
            captionCenterXOffset: Double,
            stageCenterX: Double,
            captionCenterX: Double
        ) {
            self.railNetClearance = railNetClearance
            self.stageLeadingInset = stageLeadingInset
            self.stageTrailingInset = stageTrailingInset
            self.stageTop = stageTop
            self.captionTop = captionTop
            self.captionLeadingInset = captionLeadingInset
            self.captionTrailingInset = captionTrailingInset
            self.captionCenterXOffset = captionCenterXOffset
            self.stageCenterX = stageCenterX
            self.captionCenterX = captionCenterX
        }
    }

    /// Computes V26 coaxial title + full-bleed stage layout for Curated Discovery on iPhone Duo:
    /// - Clears only the compact vertical rail net width (`68pt` outer landscape / `80pt` standard rail / `0pt` non-rail).
    /// - Aligns title `captionStack` and `stageHostContainer` on the exact same horizontal center axis.
    /// - Tightens `stageTop` to `~124pt` (or tighter when subtitle hides in outer landscape).
    public static func curatedDuoStageLayout(
        for metrics: DuoPostureMetrics,
        boundsWidth: Double,
        captionHeight: Double = 42.0
    ) -> DuoCuratedStageLayoutSpec {
        let w = max(0.0, boundsWidth.isFinite ? boundsWidth : metrics.bounds.width)
        let header = metrics.statusHeaderGeometry
        let useVerticalRail = metrics.usesVerticalSideDock && header.verticalRailWidth > 0.0
        let isLeadingEdge = useVerticalRail && (header.verticalRailEdge == .leading)
        let railNetClearance: Double
        if useVerticalRail {
            railNetClearance = header.isCompactRailDensity
                ? duoCuratedCompactRailClearance
                : duoCuratedStandardRailClearance
        } else {
            railNetClearance = 0.0
        }

        let stageLeadingInset = isLeadingEdge ? railNetClearance : 0.0
        let stageTrailingInset = (useVerticalRail && !isLeadingEdge) ? railNetClearance : 0.0
        let stageCenterX = stageLeadingInset + max(0.0, w - stageLeadingInset - stageTrailingInset) * 0.5
        let captionCenterXOffset = stageCenterX - w * 0.5

        let horizontalPad = 16.0
        let captionLeadingInset = stageLeadingInset + horizontalPad
        let captionTrailingInset = stageTrailingInset + horizontalPad

        let baseBelow = header.contentBelowStatusMinY > 0.0
            ? header.contentBelowStatusMinY
            : duoInnerContentBelowStatusMinY
        let captionTop = max(68.0, min(baseBelow, 88.0))
        let effectiveCaptionH = max(20.0, captionHeight.isFinite ? captionHeight : 42.0)
        let rawStageTop = captionTop + effectiveCaptionH + 6.0
        let stageTop = min(max(rawStageTop, 102.0), max(duoCuratedStageTopTarget, baseBelow + effectiveCaptionH + 6.0))

        return DuoCuratedStageLayoutSpec(
            railNetClearance: railNetClearance,
            stageLeadingInset: stageLeadingInset,
            stageTrailingInset: stageTrailingInset,
            stageTop: stageTop,
            captionTop: captionTop,
            captionLeadingInset: captionLeadingInset,
            captionTrailingInset: captionTrailingInset,
            captionCenterXOffset: captionCenterXOffset,
            stageCenterX: stageCenterX,
            captionCenterX: w * 0.5 + captionCenterXOffset
        )
    }

    /// Computes perspective-safe card width and centered X for `CuratedGoldChronicleStageView` so
    /// the focused card at `posZ = +44pt` (`persp = 1000 / 956 ≈ 1.046`) NEVER clips left or right edges.
    public static func curatedGoldChronicleCardLayout(
        stageWidth: Double,
        perspectiveDistance: Double = 1000.0,
        focusZ: Double = 44.0,
        horizontalBreathingMargin: Double = 24.0
    ) -> (cardWidth: Double, projectedFocusWidth: Double, centerX: Double) {
        let w = max(120.0, stageWidth.isFinite ? stageWidth : 320.0)
        let dist = max(240.0, perspectiveDistance.isFinite ? perspectiveDistance : 1000.0)
        let z = min(max(0.0, focusZ.isFinite ? focusZ : 44.0), dist - 180.0)
        let maxFocusPersp = dist / max(dist - z, 180.0)
        let maxAllowedProjected = max(w - max(12.0, horizontalBreathingMargin), 100.0)
        let cardWidth = min(floor(maxAllowedProjected / maxFocusPersp), 500.0)
        let projectedFocusWidth = cardWidth * maxFocusPersp
        return (cardWidth: cardWidth, projectedFocusWidth: projectedFocusWidth, centerX: w * 0.5)
    }

    /// Computes horizontal cascade spacing and symmetric centering for `CuratedHardcoverDeckStageView`
    /// so narrow displays (compact phones / Duo outer cover) stay strictly centered without right-edge overflow.
    public static func curatedHardcoverDeckHorizontalLayout(
        stageWidth: Double,
        cardWidth: Double,
        stackSpread: Double,
        itemCount: Int
    ) -> (visibleCascadeCount: Int, cascadeStepX: Double, leadGap: Double, startLeftX: Double, activeCenterX: Double, totalGroupWidth: Double) {
        let w = max(120.0, stageWidth.isFinite ? stageWidth : 320.0)
        let cw = min(max(80.0, cardWidth.isFinite ? cardWidth : 160.0), max(80.0, w - 24.0))
        let spread = min(max(stackSpread.isFinite ? stackSpread : 0.0, 0.0), 1.0)
        let isVeryNarrow = w < 380.0
        let maxCascade = isVeryNarrow ? 3 : 4
        let visibleCascadeCount = min(maxCascade, max(0, itemCount - 1))
        let desiredLeadGap: Double = visibleCascadeCount > 0 ? (w < 460.0 ? 10.0 : 18.0) : 0.0
        let desiredStepX = cw * (0.20 + spread * 0.22)
        let maxGroupSpan = max(cw, w - 24.0)
        let availableCascadeSpan = max(0.0, maxGroupSpan - cw - desiredLeadGap)
        let clampedStepX: Double
        if visibleCascadeCount > 0 {
            clampedStepX = min(desiredStepX, availableCascadeSpan / Double(visibleCascadeCount))
        } else {
            clampedStepX = 0.0
        }
        let totalCascadeSpan = clampedStepX * Double(visibleCascadeCount)
        let totalGroupWidth = cw + desiredLeadGap + totalCascadeSpan
        let startLeftX = max(12.0, (w - totalGroupWidth) * 0.5)
        let activeCenterX = startLeftX + cw * 0.5
        return (
            visibleCascadeCount: visibleCascadeCount,
            cascadeStepX: clampedStepX,
            leadGap: desiredLeadGap,
            startLeftX: startLeftX,
            activeCenterX: activeCenterX,
            totalGroupWidth: totalGroupWidth
        )
    }

    // MARK: - V26 Player Transparent ClearLogo Overlay Math (HUD-Independent + Fine-Tuning)

    /// Computes a stable, collision-safe frame inside `stageRect` for the transparent stylized title ClearLogo overlay
    /// across all iPhone, iPad, and iPhone Duo postures:
    /// - **HUD-Independent**: intentionally does NOT shift when HUD bars fade in/out (`isHudVisible`, `topHudMaxY`,
    ///   `bottomHudMinY` are retained only for source compatibility), eliminating jarring logo jumps.
    /// - **Comfortable Non-Edge Insets**: insets cleanly inward (`>= 30pt` iPhone / `>= 36pt` iPad) so `.topLeft`
    ///   and bottom corners never hug bare screen bezels.
    /// - **User Tuning**: supports smooth scale (`0.5...1.8`) and manual X/Y fine-tuning offsets (`-140...140pt`),
    ///   while still clearing Dynamic Island / camera occlusions, Book vertical hinge, and active bottom subtitles.
    public static func playerClearLogoOverlayRect(
        position: PlayerClearLogoPosition,
        stageRect: DuoLayoutRect,
        logoAspectRatio: Double,
        isPad: Bool,
        safeAreaTop: Double = 0.0,
        safeAreaBottom: Double = 0.0,
        safeAreaLeft: Double = 0.0,
        safeAreaRight: Double = 0.0,
        isHudVisible: Bool = false,
        topHudMaxY: Double = 0.0,
        bottomHudMinY: Double = .greatestFiniteMagnitude,
        subtitleRect: DuoLayoutRect = .zero,
        topOcclusionRect: DuoLayoutRect = .zero,
        bottomOcclusionRect: DuoLayoutRect = .zero,
        hingeOcclusionRect: DuoLayoutRect = .zero,
        alwaysClockRect: DuoLayoutRect = .zero,
        scale: Double = 1.0,
        manualOffsetX: Double = 0.0,
        manualOffsetY: Double = 0.0
    ) -> DuoLayoutRect {
        _ = isHudVisible
        _ = topHudMaxY
        _ = bottomHudMinY

        guard stageRect.width > 40.0, stageRect.height > 40.0 else { return .zero }
        let safeAspect = (logoAspectRatio.isFinite && logoAspectRatio > 0.2)
            ? min(max(logoAspectRatio, 0.8), 8.0)
            : 3.0
        let clampedScale = PlaybackPreferences.clampPlayerClearLogoScale(scale)
        let clampedOffsetX = PlaybackPreferences.clampPlayerClearLogoOffset(manualOffsetX)
        let clampedOffsetY = PlaybackPreferences.clampPlayerClearLogoOffset(manualOffsetY)

        let baseMaxW = isPad ? 220.0 : 164.0
        let baseMaxH = isPad ? 62.0 : 46.0
        let maxW = min(baseMaxW * clampedScale, stageRect.width * 0.62)
        let maxH = min(baseMaxH * clampedScale, stageRect.height * 0.36)
        var drawW = maxW
        var drawH = drawW / safeAspect
        if drawH > maxH {
            drawH = maxH
            drawW = drawH * safeAspect
        }
        drawW = max(36.0, min(drawW, maxW))
        drawH = max(16.0, min(drawH, maxH))

        // Comfortable cinema watermark inset (kept nicely inward away from raw bezel edge).
        let horizBezelPad = isPad ? 38.0 : 32.0
        let horizSafePad = isPad ? 28.0 : 22.0
        let topBezelPad = isPad ? 42.0 : 34.0
        let topSafePad = isPad ? 28.0 : 22.0
        let bottomBezelPad = isPad ? 34.0 : 28.0
        let bottomSafePad = isPad ? 24.0 : 20.0

        let leftEdge = max(stageRect.minX + horizBezelPad, safeAreaLeft + horizSafePad)
        let rightLimit = min(
            stageRect.maxX - horizBezelPad,
            stageRect.maxX - max(0.0, safeAreaRight) - horizSafePad
        )
        let stableTop = max(stageRect.minY + topBezelPad, safeAreaTop + topSafePad)
        let stableBottom = min(
            stageRect.maxY - bottomBezelPad,
            stageRect.maxY - max(0.0, safeAreaBottom) - bottomSafePad
        )

        let minYBound = min(stableTop, max(stageRect.minY + 10.0, stableBottom - drawH))
        let maxYBound = max(minYBound + drawH, stableBottom)

        var x: Double
        var y: Double
        switch position {
        case .topLeft:
            x = leftEdge
            y = minYBound
        case .bottomLeft:
            x = leftEdge
            y = max(minYBound, maxYBound - drawH)
        case .bottomRight:
            x = max(leftEdge, rightLimit - drawW)
            y = max(minYBound, maxYBound - drawH)
        }

        // Avoid vertical hinge crease in Duo Book mode by clamping strictly to the target side pane.
        let isVerticalHinge = !hingeOcclusionRect.isEmpty && hingeOcclusionRect.height >= hingeOcclusionRect.width
        if isVerticalHinge {
            if position == .bottomRight {
                let rightPaneMinX = hingeOcclusionRect.maxX + 12.0
                if x < rightPaneMinX && (rightLimit - rightPaneMinX) >= drawW {
                    x = max(rightPaneMinX, rightLimit - drawW)
                }
            } else {
                let leftPaneMaxX = hingeOcclusionRect.minX - 12.0
                if (x + drawW) > leftPaneMaxX && leftPaneMaxX > leftEdge + 40.0 {
                    drawW = min(drawW, leftPaneMaxX - leftEdge)
                    drawH = min(maxH, max(16.0, drawW / safeAspect))
                    x = leftEdge
                }
            }
        }

        // Avoid active subtitle pill on bottom corners by lifting cleanly above the subtitle backdrop.
        if (position == .bottomLeft || position == .bottomRight), !subtitleRect.isEmpty {
            let candidate = DuoLayoutRect(x: x, y: y, width: drawW, height: drawH)
            let paddedSub = DuoLayoutRect(
                x: subtitleRect.x - 8.0,
                y: subtitleRect.y - 8.0,
                width: subtitleRect.width + 16.0,
                height: subtitleRect.height + 16.0
            )
            if candidate.intersects(paddedSub) {
                y = max(minYBound, subtitleRect.minY - drawH - 10.0)
            }
        }

        // Avoid top hardware camera / Dynamic Island occlusion (especially mirrored `.leading` Duo camera).
        if !topOcclusionRect.isEmpty {
            let candidate = DuoLayoutRect(x: x, y: y, width: drawW, height: drawH)
            if candidate.intersects(topOcclusionRect) {
                let shiftedX = topOcclusionRect.maxX + 12.0
                if position == .topLeft && shiftedX + drawW <= rightLimit {
                    x = shiftedX
                } else {
                    y = min(max(minYBound, topOcclusionRect.maxY + 10.0), max(minYBound, maxYBound - drawH))
                }
            }
        }

        // Avoid bottom-right / bottom hardware camera occlusion (Duo landscapeLeft camera cluster).
        if !bottomOcclusionRect.isEmpty {
            let candidate = DuoLayoutRect(x: x, y: y, width: drawW, height: drawH)
            if candidate.intersects(bottomOcclusionRect) {
                let shiftedLeftX = bottomOcclusionRect.minX - drawW - 12.0
                if position == .bottomRight && shiftedLeftX >= leftEdge {
                    x = shiftedLeftX
                } else {
                    y = max(minYBound, bottomOcclusionRect.minY - drawH - 10.0)
                }
            }
        }

        // Avoid always-on clock pill if present.
        if !alwaysClockRect.isEmpty {
            let candidate = DuoLayoutRect(x: x, y: y, width: drawW, height: drawH)
            if candidate.intersects(alwaysClockRect) {
                y = min(max(minYBound, alwaysClockRect.maxY + 8.0), max(minYBound, maxYBound - drawH))
            }
        }

        // Apply user's manual X/Y fine-tuning offsets, clamped safely inside stageRect.
        x += clampedOffsetX
        y += clampedOffsetY

        let clampedX = min(max(stageRect.minX + 8.0, x), max(stageRect.minX + 8.0, stageRect.maxX - drawW - 8.0))
        let clampedY = min(max(stageRect.minY + 8.0, y), max(stageRect.minY + 8.0, stageRect.maxY - drawH - 8.0))
        return DuoLayoutRect(x: clampedX, y: clampedY, width: drawW, height: drawH)
    }

    // MARK: - V26.1 iPhone Duo Outer-Landscape Camera Corner, Player HUD, Detail & MiniPlayer Split Math

    /// Hardware camera corner when folded iPhone Duo outer display is held in landscape (`.duoOuterLandscape`).
    public enum DuoOuterLandscapeCameraCorner: String, CaseIterable, Hashable, Sendable {
        case topLeft
        case bottomRight
    }

    /// Resolves whether a `.duoOuterLandscape` display has its hardware camera cutout in the top-left corner
    /// (`verticalBarEdge == .leading` or top-left `.occlusion`) vs bottom-right corner (default `.trailing` / `.landscapeLeft`).
    public static func outerLandscapeCameraCorner(for metrics: DuoPostureMetrics) -> DuoOuterLandscapeCameraCorner {
        if metrics.verticalBarEdge == .leading {
            return .topLeft
        }
        let topOcc = !metrics.topRightCameraReservedRect.isEmpty
            ? metrics.topRightCameraReservedRect
            : metrics.statusHeaderGeometry.topEdgeOcclusionUnionRect
        let bottomOcc = !metrics.bottomEdgeCameraReservedRect.isEmpty
            ? metrics.bottomEdgeCameraReservedRect
            : metrics.statusHeaderGeometry.bottomEdgeOcclusionUnionRect
        if !topOcc.isEmpty && bottomOcc.isEmpty && metrics.bounds.width > 0.0 && topOcc.midX < metrics.bounds.width * 0.45 {
            return .topLeft
        }
        return .bottomRight
    }

    /// Fullscreen `CinemaPlayerViewController` Duo HUD layout mode covering:
    /// - `.standard`: Standard iPhone / iPad / Duo Inner Portrait / Book / Tabletop
    /// - `.duoRightVerticalAxis`: Unfolded `.duoInnerLandscape` & Folded `.duoOuterCompact` (right-edge vertical
    ///   3-button capsule + AI button aligned with 48pt Wi-Fi/time axis, top-left Back+Title aligned to 48pt system time,
    ///   elongated bottom toolbar with symmetric left/right margins)
    /// - `.duoOuterLandscapeBottomRightCamera`: Folded `.duoOuterLandscape` camera bottom-right (top-right capsule & AI
    ///   button shifted right to mirror left Back & Lock symmetrically, shorter bottom toolbar clearing bottom-right camera
    ///   with equal left/right margins)
    /// - `.duoOuterLandscapeTopLeftCamera`: Folded `.duoOuterLandscape` camera top-left (Back + Lock stacked vertically
    ///   hugging left edge; right top 3 buttons fused into 1 More button stacked vertically with AI hugging right edge
    ///   in exact symmetry; elongated bottom toolbar with equal left/right margins)
    public enum DuoPlayerHudLayoutMode: String, CaseIterable, Hashable, Sendable {
        case standard
        case duoRightVerticalAxis
        case duoOuterLandscapeBottomRightCamera
        case duoOuterLandscapeTopLeftCamera
    }

    public struct DuoPlayerHudLayoutSpec: Equatable, Hashable, Sendable {
        public let mode: DuoPlayerHudLayoutMode
        /// Top primary row centerY from physical `view.topAnchor` (e.g. `48pt` aligned with system time on Inner Landscape & Outer Portrait, `40pt` Outer Landscape).
        public let topPrimaryRowCenterY: Double
        /// Physical leading inset for `topHudContainer` / `backButtonGlass` in top row.
        public let topHudLeading: Double
        /// Physical trailing inset for `topHudContainer` (clears right vertical axis or hugs right edge symmetrically).
        public let topHudTrailing: Double
        /// When `true`, `topRightGlassCapsule` switches to vertical 3-button layout centered on `rightVerticalAxisFromTrailing` with `aiFloatingButton` stacked directly beneath it.
        public let usesRightVerticalCapsuleAndAi: Bool
        /// Physical centerX distance from trailing edge for right vertical capsule & AI button (`48pt` Wi-Fi/time axis).
        public let rightVerticalAxisFromTrailing: Double
        /// Minimum top Y for the right vertical capsule (clears Wi-Fi / system time / camera).
        public let rightVerticalTopClearance: Double
        /// Width of the right vertical capsule (`52pt`).
        public let rightVerticalCapsuleWidth: Double
        /// When `true`, top-right 3 buttons are fused into a single circular `mergedTopRightMoreButton` stacked vertically with `aiFloatingButton`.
        public let usesMergedTopRightMoreButton: Bool
        /// When `true`, `backButtonGlass` detaches from top row and stacks vertically above `lockToggleButton` hugging left physical edge.
        public let backButtonDockedVerticallyWithLock: Bool
        /// Leading inset for `topTitleRowStack` when `backButtonDockedVerticallyWithLock == true` (clears top-left camera).
        public let detachedTitleLeading: Double
        /// Physical leading inset for `lockToggleButton` (and docked `backButtonGlass` when stacked vertically).
        public let leftEdgeButtonLeading: Double
        /// Physical trailing inset for `aiFloatingButton` (and `mergedTopRightMoreButton` / horizontal `topRightGlassCapsule`).
        public let rightEdgeButtonTrailing: Double
        /// CenterY for the upper pair (`backButton` & `mergedMoreButton`) when `backButtonDockedVerticallyWithLock == true`.
        public let symmetricSidePairTopCenterY: Double
        /// CenterY for the lower pair (`lockButton` & `aiButton`) when `backButtonDockedVerticallyWithLock == true`.
        public let symmetricSidePairBottomCenterY: Double
        /// Equal physical leading & trailing margins for `bottomBarSurface` (`minX == W - maxX`).
        public let bottomBarLeading: Double
        public let bottomBarTrailing: Double
        /// Bottom physical margin for `bottomBarSurface` from `view.bottomAnchor`.
        public let bottomBarBottom: Double

        public init(
            mode: DuoPlayerHudLayoutMode,
            topPrimaryRowCenterY: Double,
            topHudLeading: Double,
            topHudTrailing: Double,
            usesRightVerticalCapsuleAndAi: Bool,
            rightVerticalAxisFromTrailing: Double,
            rightVerticalTopClearance: Double,
            rightVerticalCapsuleWidth: Double,
            usesMergedTopRightMoreButton: Bool,
            backButtonDockedVerticallyWithLock: Bool,
            detachedTitleLeading: Double,
            leftEdgeButtonLeading: Double,
            rightEdgeButtonTrailing: Double,
            symmetricSidePairTopCenterY: Double,
            symmetricSidePairBottomCenterY: Double,
            bottomBarLeading: Double,
            bottomBarTrailing: Double,
            bottomBarBottom: Double
        ) {
            self.mode = mode
            self.topPrimaryRowCenterY = topPrimaryRowCenterY
            self.topHudLeading = topHudLeading
            self.topHudTrailing = topHudTrailing
            self.usesRightVerticalCapsuleAndAi = usesRightVerticalCapsuleAndAi
            self.rightVerticalAxisFromTrailing = rightVerticalAxisFromTrailing
            self.rightVerticalTopClearance = rightVerticalTopClearance
            self.rightVerticalCapsuleWidth = rightVerticalCapsuleWidth
            self.usesMergedTopRightMoreButton = usesMergedTopRightMoreButton
            self.backButtonDockedVerticallyWithLock = backButtonDockedVerticallyWithLock
            self.detachedTitleLeading = detachedTitleLeading
            self.leftEdgeButtonLeading = leftEdgeButtonLeading
            self.rightEdgeButtonTrailing = rightEdgeButtonTrailing
            self.symmetricSidePairTopCenterY = symmetricSidePairTopCenterY
            self.symmetricSidePairBottomCenterY = symmetricSidePairBottomCenterY
            self.bottomBarLeading = bottomBarLeading
            self.bottomBarTrailing = bottomBarTrailing
            self.bottomBarBottom = bottomBarBottom
        }
    }

    /// Computes calibrated Duo fullscreen player HUD coordinates across all 4 Duo player postures (Requirements 3, 4, 5).
    public static func duoPlayerHudLayout(
        for metrics: DuoPostureMetrics,
        boundsWidth: Double,
        boundsHeight: Double,
        safeAreaBottom: Double = 0.0
    ) -> DuoPlayerHudLayoutSpec {
        let w = max(1.0, boundsWidth.isFinite ? boundsWidth : metrics.bounds.width)
        let h = max(1.0, boundsHeight.isFinite ? boundsHeight : metrics.bounds.height)
        let safeBottom = max(0.0, safeAreaBottom.isFinite ? safeAreaBottom : 0.0)
        let header = metrics.statusHeaderGeometry
        let bottomPad = max(safeBottom + 10.0, 14.0)

        switch metrics.posture {
        case .duoInnerLandscape, .duoOuterCompact:
            // Req #3 & #4a: Right-edge vertical 3-button capsule + AI button aligned with 48pt Wi-Fi/time axis;
            // top-left Back + Title aligned to 48pt system time; elongated bottom progress toolbar with equal left/right margins.
            let isOuter = (metrics.posture == .duoOuterCompact)
            let row1CenterY = max(header.rowCenterY > 0.0 ? header.rowCenterY : duoInnerLandscapeRow1CenterY, 48.0)
            let rightAxis = verticalDockCenterAxisFromEdge // 48.0pt
            let defaultRailTop = isOuter ? duoOuterPortraitDockTopClearance : duoInnerLandscapeDockTopClearance
            let railTop = max(header.verticalRailTopClearance, defaultRailTop)
            let symmetricBottomMargin = 20.0
            let effectiveBottomPad: Double = {
                if header.hasBottomRightCameraAvoidance && !header.bottomEdgeOcclusionUnionRect.isEmpty {
                    return max(bottomPad, max(0.0, h - header.bottomEdgeOcclusionUnionRect.minY) + 10.0)
                }
                return bottomPad
            }()
            return DuoPlayerHudLayoutSpec(
                mode: .duoRightVerticalAxis,
                topPrimaryRowCenterY: row1CenterY,
                topHudLeading: 20.0,
                topHudTrailing: 88.0,
                usesRightVerticalCapsuleAndAi: true,
                rightVerticalAxisFromTrailing: rightAxis,
                rightVerticalTopClearance: railTop,
                rightVerticalCapsuleWidth: 52.0,
                usesMergedTopRightMoreButton: false,
                backButtonDockedVerticallyWithLock: false,
                detachedTitleLeading: 20.0,
                leftEdgeButtonLeading: 20.0,
                rightEdgeButtonTrailing: max(4.0, rightAxis - 22.0),
                symmetricSidePairTopCenterY: 0.0,
                symmetricSidePairBottomCenterY: 0.0,
                bottomBarLeading: symmetricBottomMargin,
                bottomBarTrailing: symmetricBottomMargin,
                bottomBarBottom: effectiveBottomPad
            )

        case .duoOuterLandscape:
            let corner = outerLandscapeCameraCorner(for: metrics)
            if corner == .topLeft {
                // Req #5: Camera at top-left -> Back + Lock stacked vertically hugging left edge (16pt);
                // Top-right 3 buttons fused into 1 More button stacked vertically with AI hugging right edge (16pt)
                // at exact matching Y coordinates; bottom progress bar elongated with equal 20pt left/right margins.
                let topOcc = !metrics.topRightCameraReservedRect.isEmpty
                    ? metrics.topRightCameraReservedRect
                    : header.topEdgeOcclusionUnionRect
                let topCameraBottom = (!topOcc.isEmpty && topOcc.maxY <= h * 0.45) ? topOcc.maxY : 58.0
                let topCameraRight = (!topOcc.isEmpty && topOcc.maxX <= w * 0.45) ? topOcc.maxX : 76.0
                let pairSpan = 58.0 // 44pt button + 14pt spacing
                let minTopCenterY = max(topCameraBottom + 12.0 + 22.0, 96.0)
                let idealMidY = max(h * 0.44, minTopCenterY + pairSpan * 0.5)
                let maxBottomCenterY = max(minTopCenterY + pairSpan, h - bottomPad - 116.0 - 22.0)
                let topPairCenterY = min(max(minTopCenterY, idealMidY - pairSpan * 0.5), max(minTopCenterY, maxBottomCenterY - pairSpan))
                let bottomPairCenterY = topPairCenterY + pairSpan
                let titleLead = max(duoOuterLandscapeTopRightAvoidance, topCameraRight + 12.0)

                return DuoPlayerHudLayoutSpec(
                    mode: .duoOuterLandscapeTopLeftCamera,
                    topPrimaryRowCenterY: max(header.rowCenterY > 0.0 ? header.rowCenterY : duoOuterLandscapeRow1CenterY, 40.0),
                    topHudLeading: titleLead,
                    topHudTrailing: 20.0,
                    usesRightVerticalCapsuleAndAi: false,
                    rightVerticalAxisFromTrailing: 38.0,
                    rightVerticalTopClearance: 0.0,
                    rightVerticalCapsuleWidth: 44.0,
                    usesMergedTopRightMoreButton: true,
                    backButtonDockedVerticallyWithLock: true,
                    detachedTitleLeading: titleLead,
                    leftEdgeButtonLeading: 16.0,
                    rightEdgeButtonTrailing: 16.0,
                    symmetricSidePairTopCenterY: topPairCenterY,
                    symmetricSidePairBottomCenterY: bottomPairCenterY,
                    bottomBarLeading: 20.0,
                    bottomBarTrailing: 20.0,
                    bottomBarBottom: bottomPad
                )
            } else {
                // Req #4b: Camera at bottom-right -> shorter progress bar clearing bottom-right camera with EQUAL
                // left & right margins; top-right buttons & AI button shifted RIGHT (20pt physical trailing) to
                // match left Back & Lock buttons (20pt physical leading) symmetrically!
                let bottomOcc = !metrics.bottomEdgeCameraReservedRect.isEmpty
                    ? metrics.bottomEdgeCameraReservedRect
                    : header.bottomEdgeOcclusionUnionRect
                let cameraSideClearance: Double = {
                    if !bottomOcc.isEmpty && bottomOcc.minX > w * 0.5 {
                        return max(88.0, min(140.0, (w - bottomOcc.minX) + 12.0))
                    }
                    return 88.0
                }()
                // Ensure progress bar stays comfortably usable even on narrower screens
                let clampedSymmetricBottomMargin = min(cameraSideClearance, max(64.0, (w - 360.0) * 0.5))
                let row1CenterY = max(header.rowCenterY > 0.0 ? header.rowCenterY : duoOuterLandscapeRow1CenterY, 40.0)
                return DuoPlayerHudLayoutSpec(
                    mode: .duoOuterLandscapeBottomRightCamera,
                    topPrimaryRowCenterY: row1CenterY,
                    topHudLeading: 20.0,
                    topHudTrailing: 20.0,
                    usesRightVerticalCapsuleAndAi: false,
                    rightVerticalAxisFromTrailing: 42.0,
                    rightVerticalTopClearance: 0.0,
                    rightVerticalCapsuleWidth: 0.0,
                    usesMergedTopRightMoreButton: false,
                    backButtonDockedVerticallyWithLock: false,
                    detachedTitleLeading: 20.0,
                    leftEdgeButtonLeading: 20.0,
                    rightEdgeButtonTrailing: 20.0,
                    symmetricSidePairTopCenterY: 0.0,
                    symmetricSidePairBottomCenterY: 0.0,
                    bottomBarLeading: clampedSymmetricBottomMargin,
                    bottomBarTrailing: clampedSymmetricBottomMargin,
                    bottomBarBottom: bottomPad
                )
            }

        default:
            return DuoPlayerHudLayoutSpec(
                mode: .standard,
                topPrimaryRowCenterY: 0.0,
                topHudLeading: 14.0,
                topHudTrailing: 14.0,
                usesRightVerticalCapsuleAndAi: false,
                rightVerticalAxisFromTrailing: 0.0,
                rightVerticalTopClearance: 0.0,
                rightVerticalCapsuleWidth: 0.0,
                usesMergedTopRightMoreButton: false,
                backButtonDockedVerticallyWithLock: false,
                detachedTitleLeading: 14.0,
                leftEdgeButtonLeading: 16.0,
                rightEdgeButtonTrailing: 16.0,
                symmetricSidePairTopCenterY: 0.0,
                symmetricSidePairBottomCenterY: 0.0,
                bottomBarLeading: 14.0,
                bottomBarTrailing: 14.0,
                bottomBarBottom: bottomPad
            )
        }
    }

    /// Requirement #6: Folded outer landscape Detail layout when the 3-button vertical action rail sits on the
    /// leading (left) edge (`camera top-left` / `verticalBarEdge == .leading`):
    /// - Aligns `<` back button directly onto the left `48pt` rail vertical axis beneath the top-left camera & above the 3-button rail.
    /// - Shifts all lower detail content rightward to cleanly clear the left vertical buttons.
    public struct DuoDetailOuterLandscapeLayoutSpec: Equatable, Hashable, Sendable {
        public let alignsBackButtonWithLeftRail: Bool
        public let backButtonSize: Double
        public let backButtonLeading: Double
        public let backButtonCenterY: Double
        public let verticalRailTopY: Double
        public let lowerContentLeadingMargin: Double
        public let lowerContentTrailingMargin: Double

        public init(
            alignsBackButtonWithLeftRail: Bool,
            backButtonSize: Double,
            backButtonLeading: Double,
            backButtonCenterY: Double,
            verticalRailTopY: Double,
            lowerContentLeadingMargin: Double,
            lowerContentTrailingMargin: Double
        ) {
            self.alignsBackButtonWithLeftRail = alignsBackButtonWithLeftRail
            self.backButtonSize = backButtonSize
            self.backButtonLeading = backButtonLeading
            self.backButtonCenterY = backButtonCenterY
            self.verticalRailTopY = verticalRailTopY
            self.lowerContentLeadingMargin = lowerContentLeadingMargin
            self.lowerContentTrailingMargin = lowerContentTrailingMargin
        }
    }

    public static func duoDetailOuterLandscapeLayout(
        for metrics: DuoPostureMetrics,
        baseMargin: Double = 16.0
    ) -> DuoDetailOuterLandscapeLayoutSpec {
        let header = metrics.statusHeaderGeometry
        guard metrics.posture == .duoOuterLandscape,
              outerLandscapeCameraCorner(for: metrics) == .topLeft
        else {
            return DuoDetailOuterLandscapeLayoutSpec(
                alignsBackButtonWithLeftRail: false,
                backButtonSize: header.leadingBackButtonSize,
                backButtonLeading: max(20.0, header.topRowLeadingAvoidance),
                backButtonCenterY: header.rowCenterY > 0.0 ? header.rowCenterY : duoOuterLandscapeRow1CenterY,
                verticalRailTopY: header.verticalRailTopClearance,
                lowerContentLeadingMargin: baseMargin,
                lowerContentTrailingMargin: baseMargin
            )
        }

        let railW = header.verticalRailWidth > 0.0 ? header.verticalRailWidth : compactOuterLandscapeVerticalDockWidth
        let railEdgeOffset = header.verticalRailEdgeOffset > 0.0 ? header.verticalRailEdgeOffset : compactOuterLandscapeVerticalDockEdgeMargin
        let railCenterAxis = railEdgeOffset + railW * 0.5 // 48.0pt
        let backSize = 44.0
        let backLeading = max(4.0, railCenterAxis - backSize * 0.5) // 26.0pt -> midX == 48.0pt!

        let topOcc = !metrics.topRightCameraReservedRect.isEmpty
            ? metrics.topRightCameraReservedRect
            : header.topEdgeOcclusionUnionRect
        let cameraBottomY = (!topOcc.isEmpty && topOcc.maxY <= max(metrics.bounds.height * 0.45, 160.0))
            ? topOcc.maxY
            : 60.0
        let backTopY = max(cameraBottomY + 10.0, 72.0)
        let backCenterY = backTopY + backSize * 0.5
        let railTopY = backTopY + backSize + 10.0
        let lowerLeading = max(baseMargin, railEdgeOffset + railW + 14.0) // 22 + 52 + 14 = 88.0pt

        return DuoDetailOuterLandscapeLayoutSpec(
            alignsBackButtonWithLeftRail: true,
            backButtonSize: backSize,
            backButtonLeading: backLeading,
            backButtonCenterY: backCenterY,
            verticalRailTopY: railTopY,
            lowerContentLeadingMargin: lowerLeading,
            lowerContentTrailingMargin: baseMargin
        )
    }

    /// Requirement #7: Folded outer landscape (`SplitMiniPlayerViewController`) left/right dual-column split math:
    /// - Left column (`52%`): 16:9 mini-player stage (flush `x=0, y=0`, ZERO camera avoidance when camera is top-left)
    ///   + scrollable title & synopsis.
    /// - Right column (`48%`): route card (depot/source/line) + resource info bar + episodes selector.
    /// - When camera is top-left, back button moves directly below the top-left camera on the left edge.
    public struct DuoMiniPlayerOuterLandscapeLayoutSpec: Equatable, Hashable, Sendable {
        public let usesDualColumnSplit: Bool
        public let cameraCorner: DuoOuterLandscapeCameraCorner
        public let leftColumnWidth: Double
        public let rightColumnWidth: Double
        public let miniStageHeight: Double
        public let miniStageAvoidsTopLeftCamera: Bool
        public let backButtonLeading: Double
        public let backButtonCenterY: Double
        public let backButtonSize: Double
        public let rightDrawerBottomExtraInset: Double

        public init(
            usesDualColumnSplit: Bool,
            cameraCorner: DuoOuterLandscapeCameraCorner,
            leftColumnWidth: Double,
            rightColumnWidth: Double,
            miniStageHeight: Double,
            miniStageAvoidsTopLeftCamera: Bool,
            backButtonLeading: Double,
            backButtonCenterY: Double,
            backButtonSize: Double,
            rightDrawerBottomExtraInset: Double
        ) {
            self.usesDualColumnSplit = usesDualColumnSplit
            self.cameraCorner = cameraCorner
            self.leftColumnWidth = leftColumnWidth
            self.rightColumnWidth = rightColumnWidth
            self.miniStageHeight = miniStageHeight
            self.miniStageAvoidsTopLeftCamera = miniStageAvoidsTopLeftCamera
            self.backButtonLeading = backButtonLeading
            self.backButtonCenterY = backButtonCenterY
            self.backButtonSize = backButtonSize
            self.rightDrawerBottomExtraInset = rightDrawerBottomExtraInset
        }
    }

    public static func duoMiniPlayerOuterLandscapeLayout(
        for metrics: DuoPostureMetrics,
        boundsWidth: Double,
        boundsHeight: Double
    ) -> DuoMiniPlayerOuterLandscapeLayoutSpec {
        let w = max(1.0, boundsWidth.isFinite ? boundsWidth : metrics.bounds.width)
        let h = max(1.0, boundsHeight.isFinite ? boundsHeight : metrics.bounds.height)
        let corner = outerLandscapeCameraCorner(for: metrics)

        guard metrics.posture == .duoOuterLandscape, w >= 540.0 else {
            return DuoMiniPlayerOuterLandscapeLayoutSpec(
                usesDualColumnSplit: false,
                cameraCorner: corner,
                leftColumnWidth: w,
                rightColumnWidth: 0.0,
                miniStageHeight: min(max((h * 0.42).rounded(), 148.0), 184.0),
                miniStageAvoidsTopLeftCamera: false,
                backButtonLeading: 16.0,
                backButtonCenterY: 40.0,
                backButtonSize: 40.0,
                rightDrawerBottomExtraInset: 0.0
            )
        }

        let leftW = floor(w * 0.52)
        let rightW = max(220.0, w - leftW)
        let ideal16x9H = (leftW * 9.0 / 16.0).rounded()
        let stageH = min(max(ideal16x9H, 172.0), (h * 0.48).rounded())
        let backSize = 38.0

        if corner == .topLeft {
            let topOcc = !metrics.topRightCameraReservedRect.isEmpty
                ? metrics.topRightCameraReservedRect
                : metrics.statusHeaderGeometry.topEdgeOcclusionUnionRect
            let cameraBottomY = (!topOcc.isEmpty && topOcc.maxY <= h * 0.45) ? topOcc.maxY : 56.0
            let rawBackCenterY = cameraBottomY + 8.0 + backSize * 0.5
            // Keep back button safely above the bottom mini-player controls bar (height 34 + 10 bottom + 10 gap = 54pt)
            let clampedBackCenterY = min(rawBackCenterY, max(68.0, stageH - 54.0))
            return DuoMiniPlayerOuterLandscapeLayoutSpec(
                usesDualColumnSplit: true,
                cameraCorner: .topLeft,
                leftColumnWidth: leftW,
                rightColumnWidth: rightW,
                miniStageHeight: stageH,
                miniStageAvoidsTopLeftCamera: false,
                backButtonLeading: 14.0,
                backButtonCenterY: clampedBackCenterY,
                backButtonSize: backSize,
                rightDrawerBottomExtraInset: 0.0
            )
        } else {
            let bottomExtra = max(metrics.statusHeaderGeometry.verticalRailBottomClearance, 88.0)
            return DuoMiniPlayerOuterLandscapeLayoutSpec(
                usesDualColumnSplit: true,
                cameraCorner: .bottomRight,
                leftColumnWidth: leftW,
                rightColumnWidth: rightW,
                miniStageHeight: stageH,
                miniStageAvoidsTopLeftCamera: false,
                backButtonLeading: 14.0,
                backButtonCenterY: 34.0,
                backButtonSize: backSize,
                rightDrawerBottomExtraInset: bottomExtra
            )
        }
    }
}

