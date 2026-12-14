// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Adaptive iPhone/iPadOS Modal Presentation & iOS 18+ Zoom Transitions

import ObjectiveC
import UIKit

// MARK: - Modal Sheet Configuration

public enum MarcoModalDetent: Equatable, Sendable {
    case medium
    case large
    /// Custom height fraction (`0.2...1.0`); uses iOS 16+ `.custom` detent and falls back to `.medium` on iOS 15.
    case fraction(CGFloat)
    /// Fixed point height; uses iOS 16+ `.custom` detent and falls back to `.medium` on iOS 15.
    case fixedHeight(CGFloat)
}

public struct MarcoModalOptions {
    /// Compact-width (iPhone) sheet detents on iOS 15+.
    public var detents: [MarcoModalDetent]
    /// Optional initial detent selected on iOS 15+ compact sheets (defaults to the first entry in `detents`).
    public var initialDetent: MarcoModalDetent?
    /// Compact centered `.formSheet` size used on iPad / regular horizontal size class.
    public var preferredFormSheetSize: CGSize
    public var prefersGrabberVisible: Bool
    public var preferredCornerRadius: CGFloat
    public var prefersScrollingExpandsWhenScrolledToEdge: Bool
    public var largestUndimmedDetent: MarcoModalDetent?

    /// Optional popover anchor on iPad. When `sourceView` or `barButtonItem` is set on regular width,
    /// presentation automatically upgrades to a crisp `UIPopoverPresentationController`.
    public var sourceView: UIView?
    public var sourceRect: CGRect?
    public var barButtonItem: UIBarButtonItem?
    public var permittedArrowDirections: UIPopoverArrowDirection

    /// Optional convenience wrapper to embed the presented controller inside a `UINavigationController`.
    public var wrapInNavigationController: Bool

    /// Optional adaptive presentation delegate attached *after* `modalPresentationStyle` is configured,
    /// guaranteeing swipe-to-dismiss callbacks fire reliably on `.formSheet`, `.pageSheet`, and `.popover`.
    public weak var presentationDelegate: UIAdaptivePresentationControllerDelegate?

    public init(
        detents: [MarcoModalDetent] = [.medium, .large],
        initialDetent: MarcoModalDetent? = nil,
        preferredFormSheetSize: CGSize = CGSize(width: 540, height: 620),
        prefersGrabberVisible: Bool = true,
        preferredCornerRadius: CGFloat = MarcoRadii.sheet,
        prefersScrollingExpandsWhenScrolledToEdge: Bool = true,
        largestUndimmedDetent: MarcoModalDetent? = nil,
        sourceView: UIView? = nil,
        sourceRect: CGRect? = nil,
        barButtonItem: UIBarButtonItem? = nil,
        permittedArrowDirections: UIPopoverArrowDirection = .any,
        wrapInNavigationController: Bool = false,
        presentationDelegate: UIAdaptivePresentationControllerDelegate? = nil
    ) {
        self.detents = detents
        self.initialDetent = initialDetent
        self.preferredFormSheetSize = preferredFormSheetSize
        self.prefersGrabberVisible = prefersGrabberVisible
        self.preferredCornerRadius = preferredCornerRadius
        self.prefersScrollingExpandsWhenScrolledToEdge = prefersScrollingExpandsWhenScrolledToEdge
        self.largestUndimmedDetent = largestUndimmedDetent
        self.sourceView = sourceView
        self.sourceRect = sourceRect
        self.barButtonItem = barButtonItem
        self.permittedArrowDirections = permittedArrowDirections
        self.wrapInNavigationController = wrapInNavigationController
        self.presentationDelegate = presentationDelegate
    }
}

// MARK: - Duo Book Single-Pane Non-Adapting Popover Delegate

private var marcoDuoPopoverDelegateAssocKey: UInt8 = 0

/// Prevents UIKit from collapsing a Duo Book single-pane `.popover` into a full-width `.pageSheet`
/// that would straddle the vertical center hinge when `horizontalSizeClass == .compact`, while
/// forwarding all dismissal lifecycle callbacks to any caller-supplied delegate.
private final class MarcoDuoNonAdaptingPopoverDelegate: NSObject, UIPopoverPresentationControllerDelegate {
    private weak var wrappedDelegate: UIAdaptivePresentationControllerDelegate?

    init(wrappedDelegate: UIAdaptivePresentationControllerDelegate?) {
        self.wrappedDelegate = wrappedDelegate
        super.init()
    }

    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        .none
    }

    func adaptivePresentationStyle(
        for controller: UIPresentationController,
        traitCollection: UITraitCollection
    ) -> UIModalPresentationStyle {
        .none
    }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        wrappedDelegate?.presentationControllerShouldDismiss?(presentationController) ?? true
    }

    func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        wrappedDelegate?.presentationControllerWillDismiss?(presentationController)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        wrappedDelegate?.presentationControllerDidDismiss?(presentationController)
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        wrappedDelegate?.presentationControllerDidAttemptToDismiss?(presentationController)
    }
}

// MARK: - Adaptive Modal Presenter

public enum MarcoModalPresenter {
    /// Resolves the topmost currently visible controller from a host root.
    public static func topPresenter(from root: UIViewController) -> UIViewController {
        var current = root
        while let presented = current.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }

    /// Configures `target` as a non-adapting `.popover` anchored strictly inside a single Duo Book pane
    /// (`modalRect`, typically `posture.singlePaneModalRect`) so modals never straddle the center hinge.
    internal static func configureDuoBookSinglePanePopover(
        for target: UIViewController,
        in sourceView: UIView,
        modalRect: CGRect,
        preferredSize: CGSize? = nil,
        forwardingDelegate: UIAdaptivePresentationControllerDelegate? = nil
    ) {
        let clampedW = max(180.0, modalRect.width)
        let clampedH = max(240.0, modalRect.height)
        let resolvedSize: CGSize
        if let preferredSize {
            resolvedSize = CGSize(
                width: min(max(180.0, preferredSize.width), clampedW),
                height: min(max(240.0, preferredSize.height), clampedH)
            )
        } else {
            resolvedSize = CGSize(width: clampedW, height: clampedH)
        }

        target.modalPresentationStyle = .popover
        target.preferredContentSize = resolvedSize
        if let popover = target.popoverPresentationController {
            popover.permittedArrowDirections = []
            popover.sourceView = sourceView
            popover.sourceRect = CGRect(
                x: modalRect.midX,
                y: modalRect.minY + 12.0,
                width: 2.0,
                height: 2.0
            )
            let delegateProxy = MarcoDuoNonAdaptingPopoverDelegate(wrappedDelegate: forwardingDelegate)
            objc_setAssociatedObject(
                target,
                &marcoDuoPopoverDelegateAssocKey,
                delegateProxy,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
            popover.delegate = delegateProxy
        }
    }

    /// Smoothly expands the enclosing iOS 15+ compact sheet to `.large` when navigating into
    /// a secondary detail or connection form from a medium/custom-fraction sheet.
    public static func expandSheetToLarge(for viewController: UIViewController) {
        if #available(iOS 15.0, *) {
            let sheet = viewController.sheetPresentationController
                ?? viewController.navigationController?.sheetPresentationController
                ?? sequence(first: viewController, next: { $0.parent })
                    .compactMap { $0.sheetPresentationController }
                    .first
            guard let sheet = sheet else { return }
            if sheet.selectedDetentIdentifier == .large {
                return
            }
            sheet.animateChanges {
                let hasLarge: Bool
                if #available(iOS 16.0, *) {
                    hasLarge = sheet.detents.contains { $0.identifier == .large }
                } else {
                    hasLarge = sheet.detents.contains(.large())
                }
                if !hasLarge {
                    sheet.detents.append(.large())
                }
                sheet.selectedDetentIdentifier = .large
            }
        }
    }

    /// Presents `viewController` with true iPhone, iPhone Duo, and iPadOS ergonomics:
    /// - iPhone Duo Book (`posture.isDuoBook`, `.duoPartiallyFolded` / `.bookVertical`): single-pane `.popover` anchored strictly inside
    ///   `posture.singlePaneModalRect` (`trailingPaneRect`) so modals never straddle the wider center hinge.
    /// - iPhone Duo Tabletop (`posture.isDuoTabletop`, `.duoPartiallyFolded` / `.tabletopHorizontal`): bottom-deck `.pageSheet` clamped to
    ///   `posture.bottomDeckPaneRect.height - 24` so sheets stay strictly below the horizontal crease.
    /// - iPad / `.regular`: anchored `UIPopoverPresentationController` (when anchor provided) or centered `.formSheet` (`540x620` default).
    /// - iPhone / `.compact`: iOS 15+ `UISheetPresentationController` with configurable detents (and iOS 16+ custom detents), falling back cleanly to `.pageSheet` on iOS 14.
    @discardableResult
    public static func present(
        _ viewController: UIViewController,
        from presenter: UIViewController,
        options: MarcoModalOptions = MarcoModalOptions(),
        animated: Bool = true,
        completion: (() -> Void)? = nil
    ) -> UIViewController {
        var host = topPresenter(from: presenter)
        while host.isBeingDismissed, let parentPresenter = host.presentingViewController {
            host = parentPresenter
        }
        let target: UIViewController
        if options.wrapInNavigationController && !(viewController is UINavigationController) {
            let nav = UINavigationController(rootViewController: viewController)
            MarcoInteractivePopCoordinator.install(on: nav)
            target = nav
        } else {
            target = viewController
        }

        let desiredStyle = MarcoThemeManager.shared.currentInterfaceStyle
        if let hostWindow = host.viewIfLoaded?.window,
           hostWindow.overrideUserInterfaceStyle == desiredStyle
        {
            // Inherit live from window so open modals never hold a stale locked interface style.
            target.overrideUserInterfaceStyle = .unspecified
        } else {
            target.overrideUserInterfaceStyle = desiredStyle
        }

        let posture = MainActor.assumeIsolated {
            MarcoFormFactorPostureCoordinator.shared.snapshot(for: host)
        }
        let isRegularWidth = host.traitCollection.horizontalSizeClass == .regular

        if posture.isDuoBook, posture.singlePaneModalRect.width > 120, let hostView = host.view {
            configureDuoBookSinglePanePopover(
                for: target,
                in: hostView,
                modalRect: posture.singlePaneModalRect,
                preferredSize: options.preferredFormSheetSize,
                forwardingDelegate: options.presentationDelegate
            )
            presentSafely(target, on: host, animated: animated, completion: completion)
            return target
        }

        if posture.isDuoTabletop, posture.bottomDeckPaneRect.height > 120 {
            let maxBottomHeight = max(220.0, posture.bottomDeckPaneRect.height - 24.0)
            target.modalPresentationStyle = .pageSheet
            target.preferredContentSize = CGSize(
                width: min(options.preferredFormSheetSize.width, max(260.0, posture.bottomDeckPaneRect.width - 24.0)),
                height: maxBottomHeight
            )
            if #available(iOS 15.0, *), let sheet = target.sheetPresentationController {
                if #available(iOS 16.0, *) {
                    let id = UISheetPresentationController.Detent.Identifier("marco.duo.tabletop.\(Int(maxBottomHeight))")
                    let clampedDetent = UISheetPresentationController.Detent.custom(identifier: id) { context in
                        min(maxBottomHeight, context.maximumDetentValue)
                    }
                    sheet.detents = [clampedDetent]
                    sheet.selectedDetentIdentifier = id
                } else {
                    sheet.detents = [.medium()]
                    sheet.selectedDetentIdentifier = .medium
                }
                sheet.prefersGrabberVisible = options.prefersGrabberVisible
                sheet.preferredCornerRadius = options.preferredCornerRadius
                sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            }
            if let delegate = options.presentationDelegate {
                target.presentationController?.delegate = delegate
            }
            presentSafely(target, on: host, animated: animated, completion: completion)
            return target
        }

        if isRegularWidth {
            if options.barButtonItem != nil || options.sourceView != nil {
                target.modalPresentationStyle = .popover
                target.preferredContentSize = options.preferredFormSheetSize
                if let popover = target.popoverPresentationController {
                    popover.permittedArrowDirections = options.permittedArrowDirections
                    if let barButtonItem = options.barButtonItem {
                        popover.barButtonItem = barButtonItem
                    } else if let sourceView = options.sourceView {
                        popover.sourceView = sourceView
                        popover.sourceRect = options.sourceRect ?? sourceView.bounds
                    }
                }
            } else {
                target.modalPresentationStyle = .formSheet
                target.preferredContentSize = options.preferredFormSheetSize
            }
        } else {
            target.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *), let sheet = target.sheetPresentationController {
                let mappedDetents = options.detents.map { makeSheetDetent(for: $0) }
                sheet.detents = mappedDetents.isEmpty ? [.medium(), .large()] : mappedDetents
                if let initialDetent = options.initialDetent {
                    sheet.selectedDetentIdentifier = sheetIdentifier(for: initialDetent)
                }
                sheet.prefersGrabberVisible = options.prefersGrabberVisible
                sheet.preferredCornerRadius = options.preferredCornerRadius
                sheet.prefersScrollingExpandsWhenScrolledToEdge = options.prefersScrollingExpandsWhenScrolledToEdge
                if let undimmed = options.largestUndimmedDetent {
                    sheet.largestUndimmedDetentIdentifier = sheetIdentifier(for: undimmed)
                }
            }
        }

        if let delegate = options.presentationDelegate {
            target.presentationController?.delegate = delegate
        }

        presentSafely(target, on: host, animated: animated, completion: completion)
        return target
    }

    private static func presentSafely(
        _ target: UIViewController,
        on presenter: UIViewController,
        animated: Bool,
        retriesRemaining: Int = 25,
        completion: (() -> Void)?
    ) {
        var host = topPresenter(from: presenter)
        while host.isBeingDismissed, let parentPresenter = host.presentingViewController {
            host = parentPresenter
        }
        if let dismissing = host.presentedViewController, dismissing.isBeingDismissed {
            if let coordinator = dismissing.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    DispatchQueue.main.async {
                        presentSafely(
                            target,
                            on: host,
                            animated: animated,
                            retriesRemaining: max(0, retriesRemaining - 1),
                            completion: completion
                        )
                    }
                }
                return
            }
            if retriesRemaining > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                    presentSafely(
                        target,
                        on: host,
                        animated: animated,
                        retriesRemaining: retriesRemaining - 1,
                        completion: completion
                    )
                }
                return
            }
        }
        guard target.presentingViewController == nil else {
            completion?()
            return
        }
        if let alreadyPresented = host.presentedViewController {
            if !alreadyPresented.isBeingDismissed {
                alreadyPresented.present(target, animated: animated, completion: completion)
            }
            return
        }
        host.present(target, animated: animated, completion: completion)
    }

    @available(iOS 15.0, *)
    private static func makeSheetDetent(for detent: MarcoModalDetent) -> UISheetPresentationController.Detent {
        switch detent {
        case .medium:
            return .medium()
        case .large:
            return .large()
        case .fraction(let value):
            let clamped = min(max(value, 0.2), 1.0)
            if #available(iOS 16.0, *) {
                let id = UISheetPresentationController.Detent.Identifier("marco.fraction.\(Int(clamped * 100))")
                return .custom(identifier: id) { context in
                    context.maximumDetentValue * clamped
                }
            }
            return clamped >= 0.78 ? .large() : .medium()
        case .fixedHeight(let height):
            let clampedHeight = max(height, 220)
            if #available(iOS 16.0, *) {
                let id = UISheetPresentationController.Detent.Identifier("marco.height.\(Int(clampedHeight))")
                return .custom(identifier: id) { context in
                    min(clampedHeight, context.maximumDetentValue)
                }
            }
            return clampedHeight >= 560 ? .large() : .medium()
        }
    }

    @available(iOS 15.0, *)
    private static func sheetIdentifier(for detent: MarcoModalDetent) -> UISheetPresentationController.Detent.Identifier {
        switch detent {
        case .medium:
            return .medium
        case .large:
            return .large
        case .fraction(let value):
            let clamped = min(max(value, 0.2), 1.0)
            if #available(iOS 16.0, *) {
                return UISheetPresentationController.Detent.Identifier("marco.fraction.\(Int(clamped * 100))")
            }
            return clamped >= 0.78 ? .large : .medium
        case .fixedHeight(let height):
            let clampedHeight = max(height, 220)
            if #available(iOS 16.0, *) {
                return UISheetPresentationController.Detent.Identifier("marco.height.\(Int(clampedHeight))")
            }
            return clampedHeight >= 560 ? .large : .medium
        }
    }
}

// MARK: - iOS 18+ Native Zoom & iOS 14–17 120Hz Spring Card Transition Helper

private var marcoZoomSourceProviderAssocKey: UInt8 = 0

private final class MarcoZoomSourceProviderBox: NSObject {
    let sourceViewProvider: () -> UIView?
    let dimmingColor: UIColor?

    init(sourceViewProvider: @escaping () -> UIView?, dimmingColor: UIColor?) {
        self.sourceViewProvider = sourceViewProvider
        self.dimmingColor = dimmingColor
    }
}

/// 120Hz spring shared-card expand/collapse transition animator for iOS 14–17 when native iOS 18+
/// `.zoom` transitions are unavailable. Respects Reduce Motion with a clean 0.20s cross-dissolve.
private final class MarcoSpringCardTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let operation: UINavigationController.Operation
    private weak var sourceView: UIView?
    private let dimmingColor: UIColor

    init(operation: UINavigationController.Operation, sourceView: UIView, dimmingColor: UIColor?) {
        self.operation = operation
        self.sourceView = sourceView
        self.dimmingColor = dimmingColor ?? UIColor.black.withAlphaComponent(0.28)
        super.init()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        UIAccessibility.isReduceMotionEnabled ? 0.20 : 0.42
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let toVC = transitionContext.viewController(forKey: .to),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view,
              let toView = transitionContext.view(forKey: .to) ?? toVC.view
        else {
            transitionContext.completeTransition(false)
            return
        }

        let containerView = transitionContext.containerView
        let finalFrame = transitionContext.finalFrame(for: toVC)
        let duration = transitionDuration(using: transitionContext)

        if UIAccessibility.isReduceMotionEnabled {
            animateReduceMotionCrossDissolve(
                containerView: containerView,
                fromView: fromView,
                toView: toView,
                finalFrame: finalFrame,
                duration: duration,
                context: transitionContext
            )
            return
        }

        guard let sourceView = sourceView,
              sourceView.window != nil,
              sourceView.bounds.width > 1,
              sourceView.bounds.height > 1
        else {
            animateReduceMotionCrossDissolve(
                containerView: containerView,
                fromView: fromView,
                toView: toView,
                finalFrame: finalFrame,
                duration: 0.22,
                context: transitionContext
            )
            return
        }

        let rawSourceFrame = sourceView.convert(sourceView.bounds, to: containerView)
        guard rawSourceFrame.width > 1,
              rawSourceFrame.height > 1,
              rawSourceFrame.intersects(containerView.bounds.insetBy(dx: -80, dy: -80))
        else {
            animateReduceMotionCrossDissolve(
                containerView: containerView,
                fromView: fromView,
                toView: toView,
                finalFrame: finalFrame,
                duration: 0.22,
                context: transitionContext
            )
            return
        }

        let sourceRadius = sourceView.layer.cornerRadius > 0 ? sourceView.layer.cornerRadius : MarcoRadii.card

        switch operation {
        case .push:
            animatePush(
                containerView: containerView,
                toView: toView,
                finalFrame: finalFrame,
                sourceView: sourceView,
                sourceFrame: rawSourceFrame,
                sourceRadius: sourceRadius,
                duration: duration,
                context: transitionContext
            )
        case .pop:
            animatePop(
                containerView: containerView,
                fromView: fromView,
                toView: toView,
                finalFrame: finalFrame,
                sourceView: sourceView,
                sourceFrame: rawSourceFrame,
                sourceRadius: sourceRadius,
                duration: duration,
                context: transitionContext
            )
        default:
            transitionContext.completeTransition(false)
        }
    }

    private func animateReduceMotionCrossDissolve(
        containerView: UIView,
        fromView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        toView.frame = finalFrame
        toView.alpha = 0.0
        if operation == .pop {
            containerView.insertSubview(toView, belowSubview: fromView)
            toView.alpha = 1.0
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseInOut],
                animations: {
                    fromView.alpha = 0.0
                },
                completion: { _ in
                    fromView.alpha = 1.0
                    context.completeTransition(!context.transitionWasCancelled)
                }
            )
        } else {
            containerView.addSubview(toView)
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseInOut],
                animations: {
                    toView.alpha = 1.0
                },
                completion: { _ in
                    context.completeTransition(!context.transitionWasCancelled)
                }
            )
        }
    }

    private func animatePush(
        containerView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        sourceView: UIView,
        sourceFrame: CGRect,
        sourceRadius: CGFloat,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        let dimmingView = UIView(frame: containerView.bounds)
        dimmingView.backgroundColor = dimmingColor
        dimmingView.alpha = 0.0
        containerView.addSubview(dimmingView)

        let sourceSnapshot = sourceView.snapshotView(afterScreenUpdates: false)
        let originalSourceAlpha = sourceView.alpha
        sourceView.alpha = 0.0

        let morphContainer = UIView(frame: sourceFrame)
        morphContainer.backgroundColor = .clear
        morphContainer.clipsToBounds = true
        morphContainer.layer.cornerRadius = sourceRadius
        morphContainer.layer.cornerCurve = .continuous
        containerView.addSubview(morphContainer)

        toView.frame = CGRect(origin: .zero, size: finalFrame.size)
        toView.layoutIfNeeded()

        let scaleX = sourceFrame.width / max(finalFrame.width, 1.0)
        let scaleY = sourceFrame.height / max(finalFrame.height, 1.0)
        toView.center = CGPoint(x: morphContainer.bounds.midX, y: morphContainer.bounds.midY)
        toView.transform = CGAffineTransform(scaleX: scaleX, y: scaleY)
        toView.alpha = 0.0
        morphContainer.addSubview(toView)

        if let snapshot = sourceSnapshot {
            snapshot.frame = morphContainer.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            morphContainer.addSubview(snapshot)
        }

        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.86) {
            dimmingView.alpha = 1.0
            morphContainer.frame = finalFrame
            morphContainer.layer.cornerRadius = 0.0
            toView.transform = .identity
            toView.frame = morphContainer.bounds
            toView.alpha = 1.0
            sourceSnapshot?.alpha = 0.0
        }

        animator.addCompletion { _ in
            let cancelled = context.transitionWasCancelled
            sourceView.alpha = originalSourceAlpha
            dimmingView.removeFromSuperview()
            sourceSnapshot?.removeFromSuperview()
            toView.transform = .identity
            toView.alpha = 1.0

            if !cancelled {
                toView.removeFromSuperview()
                toView.frame = finalFrame
                containerView.addSubview(toView)
            } else {
                toView.removeFromSuperview()
            }
            morphContainer.removeFromSuperview()
            context.completeTransition(!cancelled)
        }
        animator.startAnimation()
    }

    private func animatePop(
        containerView: UIView,
        fromView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        sourceView: UIView,
        sourceFrame: CGRect,
        sourceRadius: CGFloat,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        toView.frame = finalFrame
        containerView.insertSubview(toView, belowSubview: fromView)

        let dimmingView = UIView(frame: containerView.bounds)
        dimmingView.backgroundColor = dimmingColor
        dimmingView.alpha = 1.0
        containerView.insertSubview(dimmingView, aboveSubview: toView)

        let sourceSnapshot = sourceView.snapshotView(afterScreenUpdates: false)
        let originalSourceAlpha = sourceView.alpha
        sourceView.alpha = 0.0

        let initialFrame = fromView.frame
        let morphContainer = UIView(frame: initialFrame)
        morphContainer.backgroundColor = .clear
        morphContainer.clipsToBounds = true
        morphContainer.layer.cornerRadius = 0.0
        morphContainer.layer.cornerCurve = .continuous
        containerView.addSubview(morphContainer)

        fromView.removeFromSuperview()
        fromView.frame = morphContainer.bounds
        morphContainer.addSubview(fromView)

        if let snapshot = sourceSnapshot {
            snapshot.frame = morphContainer.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            snapshot.alpha = 0.0
            morphContainer.addSubview(snapshot)
        }

        let targetScaleX = sourceFrame.width / max(initialFrame.width, 1.0)
        let targetScaleY = sourceFrame.height / max(initialFrame.height, 1.0)

        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.86) {
            dimmingView.alpha = 0.0
            morphContainer.frame = sourceFrame
            morphContainer.layer.cornerRadius = sourceRadius
            fromView.transform = CGAffineTransform(scaleX: targetScaleX, y: targetScaleY)
            fromView.center = CGPoint(x: sourceFrame.width * 0.5, y: sourceFrame.height * 0.5)
            fromView.alpha = 0.0
            sourceSnapshot?.alpha = 1.0
        }

        animator.addCompletion { _ in
            let cancelled = context.transitionWasCancelled
            sourceView.alpha = originalSourceAlpha
            dimmingView.removeFromSuperview()
            sourceSnapshot?.removeFromSuperview()
            fromView.transform = .identity
            fromView.alpha = 1.0

            if cancelled {
                fromView.removeFromSuperview()
                fromView.frame = initialFrame
                containerView.addSubview(fromView)
                toView.removeFromSuperview()
            } else {
                fromView.removeFromSuperview()
            }
            morphContainer.removeFromSuperview()
            context.completeTransition(!cancelled)
        }
        animator.startAnimation()
    }
}

/// Attaches fluid iOS 18+ Apple TV-style poster zoom transitions and 120Hz spring card transitions on iOS 14–17.
public enum MarcoZoomTransitionHelper {
    /// Configures `destination.preferredTransition = .zoom(...)` on iOS 18+ so the detail screen zooms
    /// directly out of the tapped poster card, and retains the source view provider for iOS 14–17 spring transitions.
    public static func configureZoomTransition(
        for destination: UIViewController,
        dimmingColor: UIColor? = nil,
        sourceViewProvider: @escaping () -> UIView?
    ) {
        let box = MarcoZoomSourceProviderBox(
            sourceViewProvider: sourceViewProvider,
            dimmingColor: dimmingColor
        )
        objc_setAssociatedObject(
            destination,
            &marcoZoomSourceProviderAssocKey,
            box,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )

        if #available(iOS 18.0, *) {
            let options = UIViewController.Transition.ZoomOptions()
            if let dimmingColor = dimmingColor {
                options.dimmingColor = dimmingColor
            }
            destination.preferredTransition = .zoom(options: options) { _ in
                sourceViewProvider()
            }
        }
    }

    /// Supplies a 120Hz spring shared-card expand/collapse animator on iOS 14–17 for non-interactive push/pop.
    /// Returns `nil` on iOS 18+ (where native `.zoom` runs), during interactive left-edge swipe pops, or
    /// when no visible source view is available in the window.
    public static func animationController(
        for navigationController: UINavigationController,
        operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        if #available(iOS 18.0, *) {
            return nil
        }

        if operation == .pop,
           let popState = navigationController.interactivePopGestureRecognizer?.state,
           popState == .began || popState == .changed
        {
            return nil
        }

        let targetVC: UIViewController
        switch operation {
        case .push:
            targetVC = toVC
        case .pop:
            targetVC = fromVC
        default:
            return nil
        }

        guard let box = objc_getAssociatedObject(targetVC, &marcoZoomSourceProviderAssocKey) as? MarcoZoomSourceProviderBox,
              let sourceView = box.sourceViewProvider(),
              sourceView.window != nil,
              !sourceView.isHidden,
              sourceView.alpha > 0.01,
              sourceView.bounds.width > 1,
              sourceView.bounds.height > 1
        else {
            return nil
        }

        return MarcoSpringCardTransitionAnimator(
            operation: operation,
            sourceView: sourceView,
            dimmingColor: box.dimmingColor
        )
    }

    /// Configures zoom transition on iOS 18+ (and spring card transition on iOS 14–17) and pushes `destination`.
    public static func push(
        _ destination: UIViewController,
        on navigationController: UINavigationController?,
        from sourceViewProvider: @escaping () -> UIView?,
        animated: Bool = true
    ) {
        configureZoomTransition(for: destination, sourceViewProvider: sourceViewProvider)
        navigationController?.pushViewController(destination, animated: animated)
    }

    /// Configures zoom transition on iOS 18+ and presents `destination` modally from `presenter`.
    public static func present(
        _ destination: UIViewController,
        from presenter: UIViewController,
        sourceViewProvider: @escaping () -> UIView?,
        animated: Bool = true,
        completion: (() -> Void)? = nil
    ) {
        configureZoomTransition(for: destination, sourceViewProvider: sourceViewProvider)
        MarcoModalPresenter.topPresenter(from: presenter).present(
            destination,
            animated: animated,
            completion: completion
        )
    }
}
