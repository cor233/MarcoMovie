// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Centralized Main-Actor Form-Factor & iPhone Duo 6-Posture Coordinator

import MarcoIOSCore
#if canImport(MarcoNativeBridges)
import MarcoNativeBridges
#endif
import ObjectiveC.runtime
import UIKit

/// Centralized main-actor coordinator resolving live UIKit form-factor snapshots for iPhone,
/// foldable iPhone Duo (all 6 hardware postures), and iPadOS canvases.
///
/// Delegates all iOS 27.1+ foldable runtime bridging (`UIView.reservedRegionsOfKind:` with
/// `UIViewReservedRegionKind.divisionRegionKind` / `occlusionRegionKind`, `UITraitCollection.verticalBarEdge`,
/// and `UIHingeInteraction.initWithUpdateHandler:`) to the Objective-C++ `@try/@catch` bridge
/// `MMFoldableDisplayBridge` — zero private header imports, zero unavailable `UIHingeInteraction.init()`,
/// zero raw Swift IMP casts, and zero unprotected KVC. Never caches empty `reservedRegions` results.
@MainActor
public final class MarcoFormFactorPostureCoordinator {
    public static let shared = MarcoFormFactorPostureCoordinator()

    private static var hingeInteractionAssociatedKey: UInt8 = 0

    /// Coalesced follow-up refresh timers triggered after `UIHingeInteraction` updates so
    /// `UIView.reservedRegionsOfKind:` is re-read once the real-device hinge finishes settling.
    private var hingeFollowUpWorkItems: [DispatchWorkItem] = []

    /// Launch-argument / automated test-driven posture override.
    public private(set) var simulatedOverride: MarcoSimulatedPostureOverride?

    /// Process-level hardware foldable session latch: once real iPhone Duo hardware is positively confirmed
    /// (live `UIHingeInteraction`, active `.division` fold crease/hinge, asymmetric vertical bar edge, or natural
    /// Duo outer/inner screen geometry without a `simulatedOverride`), stays `true` for the session so mid-rotation
    /// near-square intermediate frames never drop transiently to `.compactPhone`.
    public private(set) var hasConfirmedFoldableHardwareSession: Bool = false

    /// Active posture override applied during geometry resolution (test/CLI harness only; never user preference).
    public var effectiveOverride: MarcoSimulatedPostureOverride? {
        simulatedOverride
    }

    private init() {
        self.simulatedOverride = MarcoSimulatedPostureOverride.parse(
            arguments: ProcessInfo.processInfo.arguments,
            environment: ProcessInfo.processInfo.environment
        )
    }

    /// Resets the process-level foldable hardware session latch (strictly for deterministic unit & simulator tests).
    public func resetConfirmedFoldableHardwareSessionForTesting() {
        hasConfirmedFoldableHardwareSession = false
    }

    /// Explicitly toggles the foldable hardware session latch in simulator / hosted UI tests.
    public func setConfirmedFoldableHardwareSessionForTesting(_ confirmed: Bool) {
        hasConfirmedFoldableHardwareSession = confirmed
    }

    /// Sets or clears a runtime simulated posture override (automated simulator tests) and broadcasts `.marcoDevicePostureDidChange`.
    public func setSimulatedOverride(_ override: MarcoSimulatedPostureOverride?) {
        simulatedOverride = override
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    /// Resets any simulated posture override back to `nil` and broadcasts `.marcoDevicePostureDidChange`.
    public func clearSimulatedOverride() {
        simulatedOverride = nil
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    /// Broadcasts a live hardware posture re-evaluation signal (called by `UIHingeInteraction`,
    /// `updateViewConstraints`, `viewDidLayoutSubviews`, and trait change callbacks — never skips due to cached empty probes).
    public func notifyHardwarePostureMayHaveChanged(from view: UIView? = nil) {
        _ = view
        NotificationCenter.default.post(name: .marcoDevicePostureDidChange, object: self)
    }

    // MARK: - Live Hardware Hinge Interaction & UIKit Reserved-Region Tracking

    /// Attaches a crash-proof iOS 27.1+ `UIHingeInteraction` (initialized strictly via `initWithUpdateHandler:`
    /// inside Objective-C `@try/@catch`) to `view` whenever running on foldable hardware. Idempotent per view.
    public func attachLivePostureMonitoring(to view: UIView) {
        if objc_getAssociatedObject(view, &Self.hingeInteractionAssociatedKey) != nil {
            return
        }
        #if canImport(MarcoNativeBridges)
        let attached = MMFoldableAttachHingeInteraction(view) { [weak self, weak view] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleHingeUpdate(from: view)
                }
            }
        }
        if let attached {
            // Do NOT set `hasConfirmedFoldableHardwareSession = true` here!
            // `UIHingeInteraction` is a standard UIKit class present on ALL iOS 27.1+ devices
            // (including straight slab iPhones and iPads), so successfully attaching the interaction
            // only subscribes to hinge callbacks and NEVER proves foldable Duo hardware.
            objc_setAssociatedObject(
                view,
                &Self.hingeInteractionAssociatedKey,
                attached,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
        #else
        _ = view
        #endif
    }

    /// Reads `UIView.reservedRegionsOfKind:` inside `updateViewConstraints()` so iOS 27.1+ UIKit
    /// automatically tracks active/inactive fold & occlusion regions and re-invokes constraints on transitions.
    public func touchReservedRegionsForUIKitTracking(on view: UIView) {
        #if canImport(MarcoNativeBridges)
        _ = MMFoldableQueryActiveReservedRegions(view)
        #else
        _ = view
        #endif
    }

    private func handleHingeUpdate(from view: UIView?) {
        // On real iPhone Duo hardware (iOS 27.1+), `UIView.reservedRegionsOfKind:` can lag `UIHingeInteraction`
        // by 3–14ms when flattening and up to ~1.0s when folding to rest without changing view bounds.
        // Emit an immediate refresh PLUS coalesced follow-up re-probes so fold transitions always settle cleanly.
        for item in hingeFollowUpWorkItems {
            item.cancel()
        }
        hingeFollowUpWorkItems.removeAll(keepingCapacity: true)

        notifyHardwarePostureMayHaveChanged(from: view)

        let delays: [TimeInterval] = [0.05, 0.30, 1.10]
        for delay in delays {
            let workItem = DispatchWorkItem { [weak self, weak view] in
                MainActor.assumeIsolated {
                    self?.notifyHardwarePostureMayHaveChanged(from: view)
                }
            }
            hingeFollowUpWorkItems.append(workItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    // MARK: - Snapshot Resolution

    /// Maps `UIInterfaceOrientation` onto UIKit-free `DuoInterfaceOrientationHint`.
    public static func interfaceOrientationHint(
        from orientation: UIInterfaceOrientation?
    ) -> DuoInterfaceOrientationHint {
        guard let orientation else { return .unknown }
        switch orientation {
        case .portrait:
            return .portrait
        case .portraitUpsideDown:
            return .portraitUpsideDown
        case .landscapeLeft:
            return .landscapeLeft
        case .landscapeRight:
            return .landscapeRight
        case .unknown:
            return .unknown
        @unknown default:
            return .unknown
        }
    }

    /// Resolves a live `MarcoPostureSnapshot` directly from explicit window bounds, trait collection,
    /// safe areas, and optional scene/window/rootView handles via `MMFoldableDisplayBridge`.
    /// Never caches empty `reservedRegions` results.
    public func snapshot(
        for size: CGSize,
        traitCollection: UITraitCollection,
        safeAreaInsets: UIEdgeInsets = .zero,
        windowScene: UIWindowScene? = nil,
        window: UIWindow? = nil,
        rootView: UIView? = nil,
        interfaceOrientation: UIInterfaceOrientation? = nil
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
        let effectiveInterfaceOrientation = interfaceOrientation ?? resolvedWindowScene?.interfaceOrientation
        let orientationHint = Self.interfaceOrientationHint(from: effectiveInterfaceOrientation)
        let screenSize = resolvedWindowScene?.screen.bounds.size ?? UIScreen.main.bounds.size
        let screenShort = min(screenSize.width, screenSize.height)
        let screenLong = max(screenSize.width, screenSize.height)
        let screenIsNaturallyFoldableGeometry = screenLong > 0.0
            && Double(screenShort / screenLong) >= DuoPostureLayoutMath.duoOuterMinPortraitAspectRatio
        let matchesFullWindowBounds: Bool = {
            guard let winSize = window?.bounds.size, winSize.width > 1.0, winSize.height > 1.0 else {
                return true
            }
            return abs(size.width - winSize.width) <= 24.0 && abs(size.height - winSize.height) <= 24.0
        }()

        let detectedRegions = probeReservedRegions(
            from: resolvedWindowScene,
            window: window,
            rootView: rootView ?? window?.rootViewController?.view,
            bounds: size
        )
        let hasFoldDivision = detectedRegions.contains {
            $0.kind == .horizontalFoldCrease || $0.kind == .verticalFoldHinge
        }

        let activeOverride = effectiveOverride
        // Any non-iPad device without a simulated override, without an active `.division` fold crease,
        // and whose physical screen aspect ratio is tall slab (`short/long < 0.62`, covering ALL straight
        // iPhones from iPhone SE 0.562 / Display Zoom 0.563 through iPhone 17 Pro Max 0.460) is definitively
        // a straight iPhone — never probe side-edge occlusion as a Duo vertical bar, never latch foldable
        // hardware session, and keep even near-square `.medium` sheets strictly `.compactPhone`.
        let isDefinitiveStraightPhoneHardware = activeOverride == nil
            && !isPadIdiom
            && !hasFoldDivision
            && !screenIsNaturallyFoldableGeometry

        let detectedVerticalBarEdge: DuoVerticalBarEdge? = isDefinitiveStraightPhoneHardware
            ? nil
            : probeVerticalBarEdge(
                from: traitCollection,
                windowScene: resolvedWindowScene,
                safeAreaInsets: safeAreaInsets,
                detectedRegions: detectedRegions,
                bounds: size
            )

        if activeOverride == nil && !isPadIdiom {
            let hasHardwareBarEdge = (detectedVerticalBarEdge != nil && detectedVerticalBarEdge != .none)
            if hasFoldDivision || (hasHardwareBarEdge && screenIsNaturallyFoldableGeometry && matchesFullWindowBounds) {
                hasConfirmedFoldableHardwareSession = true
            }
        }

        let effectiveConfirmedDuoSession = (activeOverride == nil && !isDefinitiveStraightPhoneHardware)
            ? hasConfirmedFoldableHardwareSession
            : false
        let effectiveOverrideForMath: MarcoSimulatedPostureOverride? = activeOverride
            ?? (isDefinitiveStraightPhoneHardware ? .compactPhone : nil)

        let metrics = DuoPostureLayoutMath.resolvePosture(
            boundsWidth: Double(size.width),
            boundsHeight: Double(size.height),
            isPadIdiom: isPadIdiom,
            horizontalRegular: traitCollection.horizontalSizeClass == .regular,
            verticalCompact: traitCollection.verticalSizeClass == .compact,
            safeAreaTop: Double(safeAreaInsets.top),
            safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaLeft: Double(safeAreaInsets.left),
            safeAreaRight: Double(safeAreaInsets.right),
            hingeWidth: DuoPostureLayoutMath.defaultVerticalHingeWidth,
            detectedVerticalBarEdge: detectedVerticalBarEdge,
            detectedReservedRegions: detectedRegions,
            simulatedOverride: effectiveOverrideForMath,
            confirmedDuoHardwareSession: effectiveConfirmedDuoSession,
            interfaceOrientation: orientationHint
        )
        if activeOverride == nil && !isPadIdiom && metrics.isAnyDuoPosture && matchesFullWindowBounds && screenIsNaturallyFoldableGeometry {
            hasConfirmedFoldableHardwareSession = true
        }
        return MarcoPostureSnapshot(metrics: metrics)
    }

    /// Resolves a live `MarcoPostureSnapshot` for a `UIViewController`, automatically extracting its
    /// owning `UIWindow`, `UIWindowScene`, root `UIView`, and physical `safeAreaInsets`.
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

        // Always read physical window safeAreaInsets (excluding app-injected additionalSafeAreaInsets)
        // so vertical dock and top/bottom clearances never feed back into themselves.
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

        let resolvedRootView: UIView? = {
            if let root = resolvedWindow?.rootViewController?.view {
                return root
            }
            return viewController.isViewLoaded ? viewController.view : nil
        }()

        return snapshot(
            for: resolvedSize,
            traitCollection: viewController.traitCollection,
            safeAreaInsets: resolvedSafeAreaInsets,
            windowScene: resolvedWindowScene,
            window: resolvedWindow,
            rootView: resolvedRootView
        )
    }

    // MARK: - Crash-Proof Foldable Bridge Queries (iOS 27.1+ via MMFoldableDisplayBridge)

    /// Safely resolves the hardware vertical status/dock bar edge (`.leading` / `.trailing` / `nil`)
    /// by combining authoritative physical asymmetric `safeAreaInsets` (`>= asymmetricSafeEdgeThreshold`)
    /// with the Objective-C++ bridged `UITraitCollection.verticalBarEdge` (`UIVerticalBarEdge`) and
    /// active side-edge occlusion regions.
    public func probeVerticalBarEdge(
        from traitCollection: UITraitCollection,
        windowScene: UIWindowScene?,
        safeAreaInsets: UIEdgeInsets = .zero,
        detectedRegions: [DuoReservedRegion] = [],
        bounds: CGSize = .zero
    ) -> DuoVerticalBarEdge? {
        // 1. Authoritative physical asymmetric safe-area check (`safeLeft >= 56 -> .leading`, `safeRight >= 56 -> .trailing`;
        //    distinguishes outer landscape left vs right rotation and rejects symmetric 59/59 standard iPhone Dynamic Island).
        let threshold = DuoPostureLayoutMath.asymmetricSafeEdgeThreshold
        if Double(safeAreaInsets.left) >= threshold || Double(safeAreaInsets.right) >= threshold {
            if let physicalEdge = DuoPostureLayoutMath.inferAsymmetricVerticalBarEdge(
                safeAreaLeft: Double(safeAreaInsets.left),
                safeAreaRight: Double(safeAreaInsets.right)
            ) {
                return physicalEdge
            }
        }

        // 2. Crash-proof iOS 27.1+ `UITraitCollection.verticalBarEdge` (`UIVerticalBarEdge`: 0=Unspecified, 1=Leading, 2=Trailing).
        #if canImport(MarcoNativeBridges)
        let rawVerticalBarEdge = MMFoldableQueryVerticalBarEdge(traitCollection, windowScene)
        if rawVerticalBarEdge == 0 {
            return nil
        }
        let isRTL = (traitCollection.layoutDirection == .rightToLeft)
        if rawVerticalBarEdge == 1 {
            return isRTL ? .trailing : .leading
        }
        if rawVerticalBarEdge == 2 {
            return isRTL ? .leading : .trailing
        }
        #else
        _ = windowScene
        #endif

        // 3. Active occlusion region side-edge hint (ONLY valid on wide Duo screen geometry >= 0.62;
        //    on straight slab iPhones in landscape `h/w <= 0.5634`, Dynamic Island / notch sits on
        //    the left or right edge with height ~125pt and must NEVER be mistaken for a Duo bar!).
        if bounds.width > 0.0, bounds.height > 0.0 {
            let w = Double(bounds.width)
            let h = Double(bounds.height)
            let shortToLong = min(w, h) / max(w, h)
            if shortToLong >= DuoPostureLayoutMath.duoOuterMinPortraitAspectRatio {
                for region in detectedRegions where region.kind == .topRightCameraOrDynamicIsland {
                    let r = region.rect
                    if r.minX <= 8.0 && r.maxX <= min(124.0, w * 0.35) && r.height >= 40.0 {
                        return .leading
                    }
                    if r.maxX >= w - 8.0 && r.minX >= max(w - 124.0, w * 0.65) && r.height >= 40.0 {
                        return .trailing
                    }
                }
            }
        }

        return nil
    }

    /// Computes the bounding union `CGRect` across all active top-edge `.occlusion` reserved regions
    /// (instead of collapsing to `.first`), matching `DuoPostureLayoutMath.topEdgeOcclusionUnion`.
    public func topEdgeOcclusionUnionRect(
        from regions: [DuoReservedRegion],
        bounds: CGSize
    ) -> CGRect {
        let unionRect = DuoPostureLayoutMath.topEdgeOcclusionUnion(
            from: regions,
            boundsHeight: Double(bounds.height)
        )
        return CGRect(x: unionRect.x, y: unionRect.y, width: unionRect.width, height: unionRect.height)
    }

    /// Computes the bounding union `CGRect` across all active lower-half (`.bottomEdgeCameraOcclusion`)
    /// reserved regions, matching `DuoPostureLayoutMath.bottomEdgeOcclusionUnion`.
    public func bottomEdgeOcclusionUnionRect(
        from regions: [DuoReservedRegion],
        bounds: CGSize
    ) -> CGRect {
        let unionRect = DuoPostureLayoutMath.bottomEdgeOcclusionUnion(
            from: regions,
            boundsHeight: Double(bounds.height)
        )
        return CGRect(x: unionRect.x, y: unionRect.y, width: unionRect.width, height: unionRect.height)
    }

    /// Live-probes ALL active iOS 27.1+ `UIView.reservedRegionsOfKind:` on BOTH `window` and `rootView`
    /// via `MMFoldableQueryActiveReservedRegions`, preserving every active `.occlusion` rect (for bounding
    /// union in `DuoPostureLayoutMath.topEdgeOcclusionUnion` & `bottomEdgeOcclusionUnion`) and `.division` 40pt fold creases.
    /// NEVER caches empty probe results.
    public func probeReservedRegions(
        from windowScene: UIWindowScene?,
        window: UIWindow?,
        rootView: UIView? = nil,
        bounds: CGSize
    ) -> [DuoReservedRegion] {
        _ = windowScene
        guard bounds.width > 0, bounds.height > 0 else { return [] }

        #if canImport(MarcoNativeBridges)
        var collected: [DuoReservedRegion] = []
        var seen = Set<DuoReservedRegion>()

        var candidateViews: [UIView] = []
        if let window {
            candidateViews.append(window)
        }
        if let root = rootView ?? window?.rootViewController?.view,
           !candidateViews.contains(where: { $0 === root }) {
            candidateViews.append(root)
        }

        for view in candidateViews {
            let bridgeRegions = MMFoldableQueryActiveReservedRegions(view)
            for info in bridgeRegions {
                guard info.active else { continue }
                let rawRect = info.frame
                let windowRect: CGRect
                if let window, view !== window {
                    windowRect = view.convert(rawRect, to: window)
                } else {
                    windowRect = rawRect
                }
                guard let region = classifyBridgeReservedRegion(
                    rect: windowRect,
                    kindCode: info.kindCode,
                    identifierText: info.identifierText,
                    bounds: bounds
                ) else { continue }
                if seen.insert(region).inserted {
                    collected.append(region)
                }
            }
        }

        return collected
        #else
        return []
        #endif
    }

    #if canImport(MarcoNativeBridges)
    private func classifyBridgeReservedRegion(
        rect: CGRect,
        kindCode: MMFoldableReservedRegionKindCode,
        identifierText: String?,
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

        switch kindCode {
        case .occlusion:
            if layoutRect.minY >= h * DuoPostureLayoutMath.duoBottomEdgeOcclusionMinYFraction {
                return DuoReservedRegion(kind: .bottomEdgeCameraOcclusion, rect: layoutRect)
            }
            if layoutRect.minY <= max(180.0, h * 0.28)
                || layoutRect.minX <= 8.0
                || layoutRect.maxX >= w - 8.0 {
                return DuoReservedRegion(kind: .topRightCameraOrDynamicIsland, rect: layoutRect)
            }
            return nil

        case .division:
            // Active horizontal fold crease splitting height (e.g. Tabletop 40pt at y=455..495pt)
            if layoutRect.width >= layoutRect.height
                && layoutRect.width >= w * 0.35
                && layoutRect.height >= 12.0
                && layoutRect.height < h * 0.25
                && layoutRect.minY > h * 0.15
                && layoutRect.maxY < h * 0.85 {
                return DuoReservedRegion(kind: .horizontalFoldCrease, rect: layoutRect)
            }
            // Active vertical fold hinge splitting width (e.g. Book 40pt at x=455..495pt)
            if layoutRect.height > layoutRect.width
                && layoutRect.height >= h * 0.35
                && layoutRect.width >= 12.0
                && layoutRect.width < w * 0.25
                && layoutRect.minX > w * 0.15
                && layoutRect.maxX < w * 0.85 {
                return DuoReservedRegion(kind: .verticalFoldHinge, rect: layoutRect)
            }
            if let lowered = identifierText?.lowercased() {
                if lowered.contains("horizontal") || lowered.contains("tabletop") {
                    return DuoReservedRegion(kind: .horizontalFoldCrease, rect: layoutRect)
                }
                if lowered.contains("vertical") || lowered.contains("book") {
                    return DuoReservedRegion(kind: .verticalFoldHinge, rect: layoutRect)
                }
            }
            return nil

        @unknown default:
            return nil
        }
    }
    #endif
}
