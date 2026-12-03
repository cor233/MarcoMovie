// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — Pure-Swift Dynamic Island & Favorite Capsule Docking Geometry

import Foundation

/// Pure-Foundation rectangle expressed in points (`Double`) for Dynamic Island docking math.
/// Intentionally avoids `UIKit` / `CoreGraphics` so `MarcoIOSCore` builds cleanly on macOS `swift test`.
public struct DynamicIslandDockingRect: Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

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
}

/// Deterministic Dynamic Island / status-bar geometry shared by favorite postcard flight,
/// unified OLED Dynamic Island capsule expansion, and split-detail Dynamic Island transition origin.
public enum DynamicIslandDockingMath {
    /// Minimum top safe area inset (in points) indicating a Dynamic Island hardware cutout.
    public static let dynamicIslandSafeAreaThreshold: Double = 50.0
    /// Physical Dynamic Island top Y coordinate in points.
    public static let dynamicIslandTopY: Double = 11.0
    /// Physical Dynamic Island pill dimensions (126 x 37, corner radius 18.5).
    public static let dynamicIslandPillWidth: Double = 126.0
    public static let dynamicIslandPillHeight: Double = 37.0
    public static let dynamicIslandPillCornerRadius: Double = 18.5
    /// V6 unified expanded Dynamic Island capsule dimensions (356 x 96).
    public static let expandedDynamicIslandWidth: Double = 356.0
    public static let expandedDynamicIslandHeight: Double = 96.0
    /// Pure-black top chamber clearance (0..38pt) avoiding the hardware camera/sensor cutout.
    public static let expandedTopChamberClearance: Double = 38.0
    /// Lower visible content chamber bounds inside the expanded 96pt OLED capsule (42..88pt).
    public static let expandedLowerChamberTop: Double = 42.0
    public static let expandedLowerChamberBottom: Double = 88.0

    public static func hasDynamicIsland(safeAreaTop: Double) -> Bool {
        safeAreaTop >= dynamicIslandSafeAreaThreshold
    }

    /// Dynamic Island pill rect for postcard entry & favorite capsule collapse/retract target.
    /// Hardware pill on Dynamic Island devices: `(midX - 63, 11, 126, 37)` (`r = 18.5`).
    public static func islandPillRect(windowWidth: Double, safeAreaTop: Double) -> DynamicIslandDockingRect {
        let clampedWindowWidth = max(0.0, windowWidth)
        let pillWidth = min(dynamicIslandPillWidth, clampedWindowWidth)
        let pillHeight = dynamicIslandPillHeight
        let topY = hasDynamicIsland(safeAreaTop: safeAreaTop)
            ? dynamicIslandTopY
            : max(10.0, safeAreaTop + 6.0)
        let originX = (clampedWindowWidth - pillWidth) * 0.5
        return DynamicIslandDockingRect(x: originX, y: topY, width: pillWidth, height: pillHeight)
    }

    /// V6 unified OLED Dynamic Island expanded favorite capsule rect.
    /// - On Dynamic Island devices (`safeAreaTop >= 50`): locks `minY == 11.0pt` and expands directly
    ///   out of the physical cutout to `356 x 96` (clamped horizontally to `windowWidth - 24`),
    ///   reserving `0..38pt` pure `#000000` top chamber clearance and rendering content in `42..88pt`.
    /// - On non-Dynamic Island devices (`safeAreaTop < 50`): floats neatly below the status bar.
    public static func favoriteExpandedCapsuleRect(
        windowWidth: Double,
        safeAreaTop: Double,
        capsuleHeight: Double = 96.0
    ) -> DynamicIslandDockingRect {
        let clampedWindowWidth = max(0.0, windowWidth)
        if hasDynamicIsland(safeAreaTop: safeAreaTop) {
            let availableWidth = max(0.0, clampedWindowWidth - 24.0)
            let capsuleWidth = min(expandedDynamicIslandWidth, availableWidth)
            let resolvedHeight = max(expandedDynamicIslandHeight, capsuleHeight)
            let originX = (clampedWindowWidth - capsuleWidth) * 0.5
            return DynamicIslandDockingRect(
                x: originX,
                y: dynamicIslandTopY,
                width: capsuleWidth,
                height: resolvedHeight
            )
        } else {
            let availableWidth = max(0.0, clampedWindowWidth - 28.0)
            let capsuleWidth = min(332.0, availableWidth)
            let resolvedHeight = min(max(58.0, capsuleHeight), 72.0)
            let originX = (clampedWindowWidth - capsuleWidth) * 0.5
            let originY = max(safeAreaTop + 6.0, 14.0)
            return DynamicIslandDockingRect(
                x: originX,
                y: originY,
                width: capsuleWidth,
                height: resolvedHeight
            )
        }
    }

    /// Safe lower content frame relative to the expanded capsule's local coordinate space.
    /// On Dynamic Island devices, strictly occupies `y = 42..88pt` (0% overlap with `0..38pt` cutout).
    public static func favoriteExpandedContentLocalRect(
        capsuleWidth: Double,
        capsuleHeight: Double,
        safeAreaTop: Double
    ) -> DynamicIslandDockingRect {
        let horizontalInset = hasDynamicIsland(safeAreaTop: safeAreaTop) ? 16.0 : 14.0
        let contentW = max(0.0, capsuleWidth - horizontalInset * 2.0)
        if hasDynamicIsland(safeAreaTop: safeAreaTop) {
            let top = expandedLowerChamberTop
            let bottom = min(capsuleHeight - 8.0, expandedLowerChamberBottom)
            return DynamicIslandDockingRect(
                x: horizontalInset,
                y: top,
                width: contentW,
                height: max(0.0, bottom - top)
            )
        } else {
            let top = 8.0
            let height = max(0.0, capsuleHeight - 16.0)
            return DynamicIslandDockingRect(
                x: horizontalInset,
                y: top,
                width: contentW,
                height: height
            )
        }
    }

    /// Split detail transition origin rect matching Dynamic Island (x: midX - 63, y: 11, w: 126, h: 37).
    public static func detailTransitionOriginRect(
        windowWidth: Double,
        safeAreaTop: Double
    ) -> DynamicIslandDockingRect {
        let clampedWindowWidth = max(0.0, windowWidth)
        let originWidth = min(dynamicIslandPillWidth, clampedWindowWidth)
        let originHeight = dynamicIslandPillHeight
        let originX = clampedWindowWidth * 0.5 - originWidth * 0.5
        let originY = hasDynamicIsland(safeAreaTop: safeAreaTop)
            ? dynamicIslandTopY
            : max(11.0, safeAreaTop + 6.0)
        return DynamicIslandDockingRect(x: originX, y: originY, width: originWidth, height: originHeight)
    }
}
