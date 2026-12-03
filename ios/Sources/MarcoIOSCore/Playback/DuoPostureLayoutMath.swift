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
}

/// Edge where the Apple HIG iPhone Duo vertical Liquid Glass control bar is docked.
public enum DuoVerticalBarEdge: String, CaseIterable, Hashable, Sendable {
    case none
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

/// Physical or simulated form-factor posture for iPhone, foldable iPhone Duo, and iPadOS.
public enum MarcoDevicePosture: String, CaseIterable, Hashable, Sendable {
    /// Standard single-screen iPhone.
    case compactPhone
    /// iPhone Duo folded wide-short outer cover screen (right vertical Liquid Glass dock).
    case duoOuterCompact
    /// iPhone Duo unfolded inner screen in landscape (`phone + regular×regular`, `width >= height`):
    /// retains right vertical Liquid Glass dock + dual-cabin layout + 4-column crease-avoiding grid.
    case duoInnerLandscape
    /// iPhone Duo unfolded inner screen in portrait (`phone + regular×regular`, `height > width`):
    /// switches back to bottom horizontal floating capsule dock + 4-column even grid.
    case duoInnerPortrait
    /// iPhone Duo partially folded (tent/tabletop horizontal crease OR book vertical hinge,
    /// distinguished by `DuoPostureMetrics.partialFoldMode`).
    case duoPartiallyFolded
    /// Portrait iPad canvas.
    case padPortrait
    /// Landscape iPad canvas.
    case padLandscape
}

/// Launch-argument / environment / Settings preview override for deterministic iPhone Duo postures.
public enum MarcoSimulatedPostureOverride: String, CaseIterable, Hashable, Sendable {
    case duoOuter = "duoOuter"
    case duoInnerLandscape = "duoInnerLandscape"
    case duoInnerPortrait = "duoInnerPortrait"
    case duoTabletop = "duoTabletop"
    case duoBookFolded = "duoBookFolded"
    case compactPhone = "compactPhone"

    // MARK: - Backward-Compatible Legacy Aliases

    public static let iphoneDuoBook: MarcoSimulatedPostureOverride = .duoBookFolded
    public static let iphoneDuoTabletop: MarcoSimulatedPostureOverride = .duoTabletop
    public static let iphoneDuoFolded: MarcoSimulatedPostureOverride = .compactPhone

    /// Parses canonical names (`duoOuter`, `duoInnerLandscape`, `duoInnerPortrait`, `duoTabletop`,
    /// `duoBookFolded`, `compactPhone`) and legacy aliases (`iphoneDuoBook`, `iphoneDuoTabletop`,
    /// `iphoneDuoFolded`) case-insensitively. `"auto"` or empty strings resolve to `nil`.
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
        case "duooutercompact":
            return .duoOuter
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
        evenGridColumns: Int = 0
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
    }

    public var isPad: Bool {
        posture == .padPortrait || posture == .padLandscape
    }

    public var isDuoOuter: Bool {
        posture == .duoOuterCompact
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
        posture == .duoInnerLandscape || isDuoBook
    }

    public var usesVerticalSideDock: Bool {
        verticalBarEdge != .none
    }

    public var usesBottomFloatingDock: Bool {
        posture == .compactPhone || posture == .duoInnerPortrait
    }

    public var usesTopGlassCapsuleNav: Bool {
        posture == .padPortrait || posture == .padLandscape || isDuoBook
    }

    public var hasVerticalHinge: Bool {
        isDuoBook
    }

    public var hasHorizontalCrease: Bool {
        isDuoTabletop
    }
}

/// Deterministic Apple HIG posture resolver and hinge-safe layout math shared across Core tests and UIKit shells.
public enum DuoPostureLayoutMath {
    /// Apple HIG compact width (points) for the right-edge vertical Liquid Glass control bar.
    public static let defaultVerticalDockWidth: Double = 56.0
    /// Trailing edge margin (points) between the vertical Liquid Glass dock and the screen edge.
    public static let defaultVerticalDockTrailingMargin: Double = 10.0
    /// Default vertical hinge occlusion band width in points.
    public static let defaultVerticalHingeWidth: Double = 24.0
    /// Wider center hinge avoidance band width (points) in partially folded Book posture.
    public static let defaultBookFoldedHingeWidth: Double = 36.0
    /// Default centered horizontal crease occlusion band height in points (Tabletop posture).
    public static let defaultHorizontalCreaseHeight: Double = 24.0
    /// Minimum portrait aspect ratio (`width / height`) indicating a wide-short iPhone Duo outer cover display.
    /// Standard iPhone portrait aspect ratio is ~0.46–0.56 so this yields zero false positives.
    public static let duoOuterMinPortraitAspectRatio: Double = 0.62
    /// Legacy reference minimum shorter side (points) for unfolded display heuristics.
    public static let duoBookMinShortSide: Double = 600.0
    /// Legacy reference minimum aspect ratio for unfolded display heuristics.
    public static let duoBookMinAspectRatio: Double = 0.72

    /// Resolves device posture and reserved-region / hinge-safe pane, dock, navigation capsule, and modal geometry.
    public static func resolvePosture(
        boundsWidth: Double,
        boundsHeight: Double,
        isPadIdiom: Bool,
        horizontalRegular: Bool,
        verticalCompact: Bool,
        safeAreaTop: Double = 0.0,
        safeAreaBottom: Double = 0.0,
        safeAreaRight: Double = 0.0,
        hingeWidth: Double = defaultVerticalHingeWidth,
        detectedVerticalBarEdge: DuoVerticalBarEdge? = nil,
        detectedReservedRegions: [DuoReservedRegion] = [],
        simulatedOverride: MarcoSimulatedPostureOverride? = nil
    ) -> DuoPostureMetrics {
        let w = max(0.0, boundsWidth.isFinite ? boundsWidth : 0.0)
        let h = max(0.0, boundsHeight.isFinite ? boundsHeight : 0.0)
        let topSafe = max(0.0, safeAreaTop.isFinite ? safeAreaTop : 0.0)
        let bottomSafe = max(0.0, safeAreaBottom.isFinite ? safeAreaBottom : 0.0)
        let rightSafe = max(0.0, safeAreaRight.isFinite ? safeAreaRight : 0.0)
        let rawHinge = hingeWidth.isFinite ? hingeWidth : defaultVerticalHingeWidth
        let bounds = DuoLayoutRect(x: 0.0, y: 0.0, width: w, height: h)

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

        // Priority 1: Explicit simulated override (CLI / env / Settings preview)
        if let override = simulatedOverride {
            switch override {
            case .compactPhone:
                return makeCompactPhoneMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            case .duoOuter:
                return makeDuoOuterCompactMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaRight: rightSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            case .duoInnerLandscape:
                return makeDuoInnerLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaRight: rightSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            case .duoInnerPortrait:
                return makeDuoInnerPortraitMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            case .duoTabletop:
                return makeDuoTabletopMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeHeight: rawHinge,
                    detectedCreaseRect: detectedHorizontalCrease?.rect,
                    detectedReservedRegions: detectedReservedRegions
                )
            case .duoBookFolded:
                return makeDuoBookFoldedMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeWidth: max(rawHinge, defaultBookFoldedHingeWidth),
                    detectedHingeRect: detectedVerticalHinge?.rect,
                    detectedReservedRegions: detectedReservedRegions
                )
            }
        }

        // Priority 2: Runtime-reflected physical fold crease / hinge regions (non-iPad)
        if !isPadIdiom {
            if let horizontalCrease = detectedHorizontalCrease {
                return makeDuoTabletopMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeHeight: horizontalCrease.rect.height,
                    detectedCreaseRect: horizontalCrease.rect,
                    detectedReservedRegions: detectedReservedRegions
                )
            }
            if let verticalHinge = detectedVerticalHinge {
                return makeDuoBookFoldedMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    hingeWidth: max(verticalHinge.rect.width, defaultBookFoldedHingeWidth),
                    detectedHingeRect: verticalHinge.rect,
                    detectedReservedRegions: detectedReservedRegions
                )
            }
        }

        // Priority 3: iPadOS Portrait / Landscape
        if isPadIdiom {
            return makePadMetrics(
                bounds: bounds,
                safeAreaTop: topSafe,
                safeAreaBottom: bottomSafe,
                detectedReservedRegions: detectedReservedRegions
            )
        }

        // Priority 4: Natural UIKit trait-based iPhone Duo detection (never hardcoded to a single pixel resolution)
        if horizontalRegular && !verticalCompact {
            // Unfolded inner Duo screen (`phone + regular×regular`)
            if w >= h {
                return makeDuoInnerLandscapeMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaRight: rightSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            } else {
                return makeDuoInnerPortraitMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            }
        }

        if !horizontalRegular && !verticalCompact {
            let portraitAspect = h > 0.0 ? (w / h) : 0.0
            let isWideOuterCover = h > 0.0
                && portraitAspect >= duoOuterMinPortraitAspectRatio
                && portraitAspect < 0.96
            if detectedVerticalBarEdge == .trailing || isWideOuterCover {
                return makeDuoOuterCompactMetrics(
                    bounds: bounds,
                    safeAreaTop: topSafe,
                    safeAreaBottom: bottomSafe,
                    safeAreaRight: rightSafe,
                    detectedReservedRegions: detectedReservedRegions
                )
            }
        }

        // Standard tall iPhone portrait or verticalCompact iPhone landscape
        return makeCompactPhoneMetrics(
            bounds: bounds,
            safeAreaTop: topSafe,
            safeAreaBottom: bottomSafe,
            detectedReservedRegions: detectedReservedRegions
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

    // MARK: - Vertical Dock & Camera Clearance Helpers

    private static func resolveTopRightCameraReservedRect(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoLayoutRect {
        if let existing = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        }) {
            return existing.rect
        }
        guard !bounds.isEmpty else { return .zero }
        let camW = min(76.0, bounds.width * 0.20)
        let camH = min(bounds.height, max(safeAreaTop, 44.0))
        return DuoLayoutRect(
            x: max(0.0, bounds.width - camW),
            y: 0.0,
            width: camW,
            height: camH
        )
    }

    private static func resolveVerticalSideDockGeometry(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaRight: Double,
        topRightCameraReservedRect: DuoLayoutRect
    ) -> (dockRect: DuoLayoutRect, contentRightInset: Double) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0.0, h > 0.0 else { return (.zero, 0.0) }

        let dockWidth = defaultVerticalDockWidth
        let trailingMargin = max(safeAreaRight, defaultVerticalDockTrailingMargin)
        let dockX = max(0.0, w - trailingMargin - dockWidth)
        let dockY = max(topRightCameraReservedRect.maxY, safeAreaTop) + 8.0
        let dockHeight = max(180.0, h - dockY - max(safeAreaBottom, 14.0) - 8.0)
        let dockRect = DuoLayoutRect(x: dockX, y: dockY, width: dockWidth, height: dockHeight)
        let contentRightInset = max(0.0, w - dockRect.minX) + 8.0
        return (dockRect, contentRightInset)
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

    // MARK: - Private Posture Builders

    private static func makeCompactPhoneMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let modalHeight = max(0.0, bounds.height - safeAreaTop - safeAreaBottom)
        let modalRect = DuoLayoutRect(
            x: 0.0,
            y: safeAreaTop,
            width: bounds.width,
            height: modalHeight
        )
        let detectedCamera = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        })?.rect ?? .zero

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
            evenGridColumns: 0
        )
    }

    private static func makeDuoOuterCompactMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaRight: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height

        let cameraRect = resolveTopRightCameraReservedRect(
            bounds: bounds,
            safeAreaTop: safeAreaTop,
            detectedReservedRegions: detectedReservedRegions
        )
        let (dockRect, contentRightInset) = resolveVerticalSideDockGeometry(
            bounds: bounds,
            safeAreaTop: safeAreaTop,
            safeAreaBottom: safeAreaBottom,
            safeAreaRight: safeAreaRight,
            topRightCameraReservedRect: cameraRect
        )
        let usableW = max(0.0, w - contentRightInset)
        let leadingRect = DuoLayoutRect(x: 0.0, y: 0.0, width: usableW, height: h)

        let modalHeight = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalRect = DuoLayoutRect(
            x: 0.0,
            y: safeAreaTop,
            width: usableW,
            height: modalHeight
        )
        let regions = mergedReservedRegions(
            base: detectedReservedRegions,
            synthesizing: .topRightCameraOrDynamicIsland,
            rect: cameraRect
        )

        return DuoPostureMetrics(
            posture: .duoOuterCompact,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: leadingRect,
            trailingPaneRect: .zero,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 16.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .none,
            verticalBarEdge: .trailing,
            reservedRegions: regions,
            topRightCameraReservedRect: cameraRect,
            verticalSideDockRect: dockRect,
            contentRightInsetForVerticalDock: contentRightInset,
            evenGridColumns: 0
        )
    }

    private static func makeDuoInnerLandscapeMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        safeAreaRight: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height

        let cameraRect = resolveTopRightCameraReservedRect(
            bounds: bounds,
            safeAreaTop: safeAreaTop,
            detectedReservedRegions: detectedReservedRegions
        )
        let (dockRect, contentRightInset) = resolveVerticalSideDockGeometry(
            bounds: bounds,
            safeAreaTop: safeAreaTop,
            safeAreaBottom: safeAreaBottom,
            safeAreaRight: safeAreaRight,
            topRightCameraReservedRect: cameraRect
        )

        // Divide usable area [0, w - contentRightInsetForVerticalDock] cleanly (~50/50 with 16pt cabin gap)
        // so trailingPaneRect never collides with verticalSideDockRect.
        let usableW = max(0.0, w - contentRightInset)
        let cabinGap = min(16.0, usableW * 0.10)
        let paneW = max(0.0, (usableW - cabinGap) * 0.5)
        let leadingRect = DuoLayoutRect(x: 0.0, y: 0.0, width: paneW, height: h)
        let trailingX = paneW + cabinGap
        let trailingRect = DuoLayoutRect(
            x: trailingX,
            y: 0.0,
            width: max(0.0, usableW - trailingX),
            height: h
        )

        // Single-pane modal anchored strictly inside trailingPaneRect (zero overlap with vertical dock).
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
            synthesizing: .topRightCameraOrDynamicIsland,
            rect: cameraRect
        )

        return DuoPostureMetrics(
            posture: .duoInnerLandscape,
            bounds: bounds,
            hingeOcclusionRect: .zero,
            leadingPaneRect: leadingRect,
            trailingPaneRect: trailingRect,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: .zero,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 2,
            partialFoldMode: .none,
            verticalBarEdge: .trailing,
            reservedRegions: regions,
            topRightCameraReservedRect: cameraRect,
            verticalSideDockRect: dockRect,
            contentRightInsetForVerticalDock: contentRightInset,
            evenGridColumns: 4
        )
    }

    private static func makeDuoInnerPortraitMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalW = max(0.0, min(620.0, w - 32.0))
        let modalH = max(0.0, min(660.0, availableH - 40.0))
        let modalX = (w - modalW) * 0.5
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let detectedCamera = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        })?.rect ?? .zero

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
            duoGridColumnsPerPane: 2,
            partialFoldMode: .none,
            verticalBarEdge: .none,
            reservedRegions: detectedReservedRegions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 4
        )
    }

    private static func makeDuoBookFoldedMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        hingeWidth: Double,
        detectedHingeRect: DuoLayoutRect?,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height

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

        let leadingRect = DuoLayoutRect(x: 0.0, y: 0.0, width: hingeRect.minX, height: h)
        let trailingRect = DuoLayoutRect(
            x: hingeRect.maxX,
            y: 0.0,
            width: max(0.0, w - hingeRect.maxX),
            height: h
        )

        // Anchor floating capsule strictly inside leadingPaneRect so maxX <= hingeOcclusionRect.minX ALWAYS.
        let leadingW = leadingRect.width
        let desiredNavW = min(max(leadingW - 24.0, 180.0), 348.0)
        let clampedNavW = min(desiredNavW, max(0.0, leadingW - 12.0))
        let navX = leadingRect.minX + max(0.0, (leadingW - clampedNavW) * 0.5)
        let navY = safeAreaTop + 8.0
        let topNavRect = DuoLayoutRect(x: navX, y: navY, width: clampedNavW, height: 44.0)

        // Anchor single-pane modal strictly inside trailingPaneRect so minX >= hingeOcclusionRect.maxX ALWAYS.
        let trailingW = trailingRect.width
        let modalInsetX = min(16.0, trailingW * 0.5)
        let modalW = max(0.0, trailingW - modalInsetX * 2.0)
        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let desiredModalH = min(max(availableH - 40.0, 320.0), 660.0)
        let modalH = min(desiredModalH, max(0.0, availableH - 16.0))
        let modalX = trailingRect.minX + modalInsetX
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let detectedCamera = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        })?.rect ?? .zero
        let regions = mergedReservedRegions(
            base: detectedReservedRegions,
            synthesizing: .verticalFoldHinge,
            rect: hingeRect
        )

        return DuoPostureMetrics(
            posture: .duoPartiallyFolded,
            bounds: bounds,
            hingeOcclusionRect: hingeRect,
            leadingPaneRect: leadingRect,
            trailingPaneRect: trailingRect,
            topCinemaPaneRect: bounds,
            bottomDeckPaneRect: .zero,
            topNavAnchorRect: topNavRect,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 2,
            partialFoldMode: .bookVertical,
            verticalBarEdge: .none,
            reservedRegions: regions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 4
        )
    }

    private static func makeDuoTabletopMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        hingeHeight: Double,
        detectedCreaseRect: DuoLayoutRect?,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        _ = safeAreaTop
        let w = bounds.width
        let h = bounds.height

        let hingeRect: DuoLayoutRect
        if let detected = detectedCreaseRect, !detected.isEmpty {
            hingeRect = detected
        } else {
            let desiredCreaseH = min(max(hingeHeight, 12.0), max(12.0, h * 0.08))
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

        // Anchor navigation bar inside bottomDeckPaneRect top, centered horizontally.
        let desiredNavW = min(max(w - 40.0, 220.0), 420.0)
        let navW = min(desiredNavW, max(0.0, w - 24.0))
        let navX = (w - navW) * 0.5
        let navY = bottomDeckRect.minY + 10.0
        let topNavRect = DuoLayoutRect(x: navX, y: navY, width: navW, height: 44.0)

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

        let detectedCamera = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        })?.rect ?? .zero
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
            topNavAnchorRect: topNavRect,
            singlePaneModalRect: modalRect,
            horizontalContentMargin: 20.0,
            duoGridColumnsPerPane: 0,
            partialFoldMode: .tabletopHorizontal,
            verticalBarEdge: .none,
            reservedRegions: regions,
            topRightCameraReservedRect: detectedCamera,
            verticalSideDockRect: .zero,
            contentRightInsetForVerticalDock: 0.0,
            evenGridColumns: 0
        )
    }

    private static func makePadMetrics(
        bounds: DuoLayoutRect,
        safeAreaTop: Double,
        safeAreaBottom: Double,
        detectedReservedRegions: [DuoReservedRegion]
    ) -> DuoPostureMetrics {
        let w = bounds.width
        let h = bounds.height
        let isLandscape = (w > h) || (w >= 920.0 && w >= h)
        let posture: MarcoDevicePosture = isLandscape ? .padLandscape : .padPortrait
        let margin: Double = isLandscape ? 36.0 : 28.0

        let desiredNavW = min(max(w - 280.0, 320.0), 440.0)
        let navW = min(desiredNavW, max(0.0, w - 32.0))
        let navX = (w - navW) * 0.5
        let topNavRect = DuoLayoutRect(x: navX, y: safeAreaTop + 8.0, width: navW, height: 46.0)

        let availableH = max(0.0, h - safeAreaTop - safeAreaBottom)
        let modalW = max(0.0, min(780.0, w - 48.0))
        let modalH = max(0.0, min(660.0, availableH - 48.0))
        let modalX = (w - modalW) * 0.5
        let modalY = safeAreaTop + max(0.0, (availableH - modalH) * 0.5)
        let modalRect = DuoLayoutRect(x: modalX, y: modalY, width: modalW, height: modalH)

        let detectedCamera = detectedReservedRegions.first(where: {
            $0.kind == .topRightCameraOrDynamicIsland && !$0.rect.isEmpty
        })?.rect ?? .zero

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
            evenGridColumns: 0
        )
    }
}
