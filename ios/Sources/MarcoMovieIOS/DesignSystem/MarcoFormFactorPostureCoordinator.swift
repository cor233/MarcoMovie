// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Centralized Main-Actor Form-Factor & iPhone Duo Posture Coordinator

import MarcoIOSCore
import UIKit

/// Centralized main-actor coordinator resolving live UIKit form-factor snapshots for iPhone,
/// foldable iPhone Duo (Outer Cover / Inner Landscape / Inner Portrait / Tabletop / Book),
/// and iPadOS Portrait / Landscape canvases.
///
/// Supports CLI / environment launch overrides (`-MarcoSimPosture` / `MARCO_SIM_POSTURE`),
/// in-app Settings preview overrides (`PlaybackPreferences.duoPosturePreviewMode`), and
/// runtime-safe ObjC reflection for future foldable SDK `verticalBarEdge` / `reservedRegions`.
@MainActor
public final class MarcoFormFactorPostureCoordinator {
    public static let shared = MarcoFormFactorPostureCoordinator()

    /// Launch-argument / test-driven posture override. Always takes precedence over `userPreferenceOverride`.
    public private(set) var simulatedOverride: MarcoSimulatedPostureOverride?

    /// User-selected Settings preview posture override (`"auto"` resolves to `nil`).
    public private(set) var userPreferenceOverride: MarcoSimulatedPostureOverride?

    /// Active posture override applied during geometry resolution.
    public var effectiveOverride: MarcoSimulatedPostureOverride? {
        simulatedOverride ?? userPreferenceOverride
    }

    private init() {
        self.simulatedOverride = MarcoSimulatedPostureOverride.parse(
            arguments: ProcessInfo.processInfo.arguments,
            environment: ProcessInfo.processInfo.environment
        )
        self.userPreferenceOverride = nil
    }

    /// Sets or clears a runtime simulated Duo posture override and broadcasts `.marcoDevicePostureDidChange`.
    public func setSimulatedOverride(_ override: MarcoSimulatedPostureOverride?) {
        simulatedOverride = override
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    /// Resets any simulated posture override back to `nil` and broadcasts `.marcoDevicePostureDidChange`.
    public func clearSimulatedOverride() {
        simulatedOverride = nil
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    /// Applies the user's Settings preview mode string (`"auto"`, `"duoOuter"`, `"duoInnerLandscape"`,
    /// `"duoInnerPortrait"`, `"duoTabletop"`, `"duoBookFolded"`) and broadcasts `.marcoDevicePostureDidChange`.
    public func applyUserPreviewMode(_ rawMode: String) {
        userPreferenceOverride = MarcoSimulatedPostureOverride.parse(rawValue: rawMode)
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    // MARK: - Snapshot Resolution

    /// Resolves a `MarcoPostureSnapshot` directly from explicit window bounds, trait collection,
    /// safe areas, and optional scene/window handles for runtime-safe foldable SDK reflection.
    public func snapshot(
        for size: CGSize,
        traitCollection: UITraitCollection,
        safeAreaInsets: UIEdgeInsets = .zero,
        windowScene: UIWindowScene? = nil,
        window: UIWindow? = nil
    ) -> MarcoPostureSnapshot {
        let isPadIdiom: Bool = {
            switch traitCollection.userInterfaceIdiom {
            case .pad:
                return true
            case .unspecified:
                return UIDevice.current.userInterfaceIdiom == .pad
            default:
                return false
            }
        }()

        let resolvedWindowScene = windowScene ?? window?.windowScene
        let detectedBarEdge = probeVerticalBarEdge(
            from: traitCollection,
            windowScene: resolvedWindowScene
        )
        let detectedRegions = probeReservedRegions(
            from: resolvedWindowScene,
            window: window,
            bounds: size
        )

        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: Double(size.width),
            boundsHeight: Double(size.height),
            isPadIdiom: isPadIdiom,
            horizontalRegular: traitCollection.horizontalSizeClass == .regular,
            verticalCompact: traitCollection.verticalSizeClass == .compact,
            safeAreaTop: Double(safeAreaInsets.top),
            safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaRight: Double(safeAreaInsets.right),
            hingeWidth: DuoPostureLayoutMath.defaultVerticalHingeWidth,
            detectedVerticalBarEdge: detectedBarEdge,
            detectedReservedRegions: detectedRegions,
            simulatedOverride: effectiveOverride
        )
        return MarcoPostureSnapshot(metrics: metrics)
    }

    /// Resolves a `MarcoPostureSnapshot` for a `UIViewController`, automatically extracting its
    /// owning `UIWindow`, `UIWindowScene`, and `safeAreaInsets`, with clean fallbacks before layout.
    public func snapshot(
        for viewController: UIViewController,
        overrideSize: CGSize? = nil
    ) -> MarcoPostureSnapshot {
        let resolvedWindow: UIWindow? = {
            if viewController.isViewLoaded, let attachedWindow = viewController.view.window {
                return attachedWindow
            }
            let activeWindows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            return activeWindows.first(where: { $0.isKeyWindow }) ?? activeWindows.first
        }()
        let resolvedWindowScene = resolvedWindow?.windowScene

        let resolvedSize: CGSize = {
            if let overrideSize, overrideSize.width > 0, overrideSize.height > 0 {
                return overrideSize
            }
            if viewController.isViewLoaded {
                let viewSize = viewController.view.bounds.size
                if viewSize.width > 0, viewSize.height > 0 {
                    return viewSize
                }
            }
            if let windowSize = resolvedWindow?.bounds.size,
               windowSize.width > 0, windowSize.height > 0 {
                return windowSize
            }
            if let sceneBounds = resolvedWindowScene?.screen.bounds.size,
               sceneBounds.width > 0, sceneBounds.height > 0 {
                return sceneBounds
            }
            return UIScreen.main.bounds.size
        }()

        // Always read the physical window safeAreaInsets (excluding any app-injected
        // `additionalSafeAreaInsets.right` from RootNavigationCoordinator) so vertical dock
        // clearance never feeds back into itself across nested view controllers.
        let resolvedSafeAreaInsets: UIEdgeInsets = {
            if let windowInsets = resolvedWindow?.safeAreaInsets {
                return windowInsets
            }
            if viewController.isViewLoaded {
                let vInsets = viewController.view.safeAreaInsets
                let add = viewController.additionalSafeAreaInsets
                return UIEdgeInsets(
                    top: max(0, vInsets.top - add.top),
                    left: max(0, vInsets.left - add.left),
                    bottom: max(0, vInsets.bottom - add.bottom),
                    right: max(0, vInsets.right - add.right)
                )
            }
            return .zero
        }()

        return snapshot(
            for: resolvedSize,
            traitCollection: viewController.traitCollection,
            safeAreaInsets: resolvedSafeAreaInsets,
            windowScene: resolvedWindowScene,
            window: resolvedWindow
        )
    }

    // MARK: - Runtime-Safe ObjC Reflection Helpers (Zero Private Header Dependencies)

    /// Safely inspects `traitCollection` and `windowScene` via `responds(to:)` + `value(forKey:)`
    /// for a foldable SDK `verticalBarEdge` hint without referencing any private headers.
    public func probeVerticalBarEdge(
        from traitCollection: UITraitCollection,
        windowScene: UIWindowScene?
    ) -> DuoVerticalBarEdge? {
        let candidateTargets: [NSObject] = [traitCollection] + (windowScene.map { [$0] } ?? [])
        let candidateKeys = ["verticalBarEdge", "preferredVerticalBarEdge"]

        for target in candidateTargets {
            for key in candidateKeys {
                let selector = NSSelectorFromString(key)
                guard target.responds(to: selector) else { continue }
                guard let raw = target.value(forKey: key) else { continue }
                if let edge = parseVerticalBarEdge(raw) {
                    return edge
                }
            }
        }
        return nil
    }

    /// Safely inspects `windowScene` and `window` via `responds(to:)` + `value(forKey:)` for
    /// foldable display `reservedRegions` / `foldingReservedRegions` and classifies each rect by geometry.
    public func probeReservedRegions(
        from windowScene: UIWindowScene?,
        window: UIWindow?,
        bounds: CGSize
    ) -> [DuoReservedRegion] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }

        var targets: [NSObject] = []
        if let windowScene {
            targets.append(windowScene)
        }
        if let window {
            targets.append(window)
        }
        guard !targets.isEmpty else { return [] }

        let candidateKeys = [
            "reservedRegions",
            "foldingReservedRegions",
            "displayReservedRegions",
        ]

        var collected: [DuoReservedRegion] = []
        var seen = Set<DuoReservedRegion>()

        for target in targets {
            for key in candidateKeys {
                let selector = NSSelectorFromString(key)
                guard target.responds(to: selector) else { continue }
                guard let raw = target.value(forKey: key) else { continue }
                let elements = extractSequenceElements(from: raw)
                for element in elements {
                    guard let rect = extractCGRect(from: element) else { continue }
                    guard let region = classifyReservedRegion(
                        rect: rect,
                        sourceObject: element as? NSObject,
                        bounds: bounds
                    ) else { continue }
                    if seen.insert(region).inserted {
                        collected.append(region)
                    }
                }
            }
        }
        return collected
    }

    // MARK: - Private Reflection Parsing

    private func parseVerticalBarEdge(_ raw: Any) -> DuoVerticalBarEdge? {
        if let text = raw as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "trailing", "right":
                return .trailing
            case "none":
                return .none
            default:
                return nil
            }
        }
        if let number = raw as? NSNumber {
            let value = number.intValue
            if value == 0 {
                return .none
            }
            if value > 0 {
                return .trailing
            }
        }
        return nil
    }

    private func extractSequenceElements(from raw: Any) -> [Any] {
        if let array = raw as? [Any] {
            return array
        }
        if let nsArray = raw as? NSArray {
            return nsArray.map { $0 }
        }
        if let nsSet = raw as? NSSet {
            return nsSet.allObjects
        }
        return []
    }

    private func extractCGRect(from element: Any) -> CGRect? {
        if let value = element as? NSValue, let rect = cgRect(from: value) {
            return rect
        }
        if let obj = element as? NSObject {
            for rectKey in ["rect", "frame", "bounds", "cgRect"] {
                let sel = NSSelectorFromString(rectKey)
                guard obj.responds(to: sel), let rawVal = obj.value(forKey: rectKey) else {
                    continue
                }
                if let value = rawVal as? NSValue, let rect = cgRect(from: value) {
                    return rect
                }
            }
        }
        if let dict = element as? [String: Any],
           let x = numericDouble(dict["x"]),
           let y = numericDouble(dict["y"]),
           let width = numericDouble(dict["width"]),
           let height = numericDouble(dict["height"]) {
            return CGRect(x: x, y: y, width: width, height: height)
        }
        return nil
    }

    private func cgRect(from value: NSValue) -> CGRect? {
        let encoding = String(cString: value.objCType)
        guard encoding.hasPrefix("{CGRect=") else { return nil }
        let rect = value.cgRectValue
        guard rect.origin.x.isFinite,
              rect.origin.y.isFinite,
              rect.size.width.isFinite,
              rect.size.height.isFinite,
              rect.size.width > 0,
              rect.size.height > 0
        else {
            return nil
        }
        return rect
    }

    private func numericDouble(_ raw: Any?) -> Double? {
        if let num = raw as? NSNumber {
            let d = num.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private func classifyReservedRegion(
        rect: CGRect,
        sourceObject: NSObject?,
        bounds: CGSize
    ) -> DuoReservedRegion? {
        let w = Double(bounds.width)
        let h = Double(bounds.height)
        guard w > 0.0, h > 0.0 else { return nil }

        let layoutRect = DuoLayoutRect(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
        guard !layoutRect.isEmpty else { return nil }

        // Optional semantic hint if the reflected object exposes a kind/type string.
        if let obj = sourceObject {
            for kindKey in ["kind", "type", "regionKind", "identifier"] {
                let sel = NSSelectorFromString(kindKey)
                guard obj.responds(to: sel), let rawKind = obj.value(forKey: kindKey) as? String else {
                    continue
                }
                let lowered = rawKind.lowercased()
                if lowered.contains("camera") || lowered.contains("island") || lowered.contains("cutout") {
                    return DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: layoutRect)
                }
                if lowered.contains("horizontal") || lowered.contains("tabletop") || lowered.contains("crease") {
                    return DuoReservedRegion(kind: .horizontalFoldCrease, rect: layoutRect)
                }
                if lowered.contains("vertical") || lowered.contains("hinge") || lowered.contains("book") {
                    return DuoReservedRegion(kind: .verticalFoldHinge, rect: layoutRect)
                }
            }
        }

        // Geometry-based classification:
        // 1. Horizontal mid-band crease splitting height
        if layoutRect.width >= w * 0.50
            && layoutRect.height < h * 0.25
            && layoutRect.minY > h * 0.15
            && layoutRect.maxY < h * 0.85 {
            return DuoReservedRegion(kind: .horizontalFoldCrease, rect: layoutRect)
        }

        // 2. Vertical mid-band hinge splitting width
        if layoutRect.height >= h * 0.50
            && layoutRect.width < w * 0.25
            && layoutRect.minX > w * 0.15
            && layoutRect.maxX < w * 0.85 {
            return DuoReservedRegion(kind: .verticalFoldHinge, rect: layoutRect)
        }

        // 3. Top-right camera cutout / Dynamic Island reserved area
        if layoutRect.minY <= max(64.0, h * 0.15)
            && layoutRect.maxX >= w * 0.65 {
            return DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: layoutRect)
        }

        return nil
    }
}
