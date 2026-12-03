// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Dynamic Island Split-Screen Push/Pop Transition for Stage 2 SplitMiniPlayerViewController

import MarcoIOSCore
import UIKit

/// Protocol adopted by Stage 2 split-screen mini-player detail controllers (`SplitMiniPlayerViewController`)
/// so `DynamicIslandSplitDetailTransitionAnimator` can expand/retract the upper mini-player stage directly
/// out of and back into the physical Dynamic Island pill while sliding the lower sheet cleanly in sync.
@MainActor
public protocol DynamicIslandSplitStageTransitionable: UIViewController {
    var miniPlayerStageContainer: UIView { get }
    var lowerDetailContainer: UIView { get }
    var miniPlayerOverlayControlsView: UIView { get }
}

/// Custom `UIViewControllerAnimatedTransitioning` driving the V6 Dynamic Island split-screen
/// presentation of `any DynamicIslandSplitStageTransitionable` across iOS 14–26:
/// - **Push**: Upper `miniPlayerStageContainer` springs downward and outward from the exact
///   Dynamic Island pill rect `(midX - 63, 11, 126, 37)` (`cornerRadius = 18.5`) to its upper
///   half-screen 16:9 cinema frame while `lowerDetailContainer` simultaneously rises from below
///   the bottom edge (`24pt` rounded top corners) to dock seamlessly beneath the mini-player.
/// - **Pop**: Smoothly contracts `miniPlayerStageContainer` back into the Dynamic Island pill
///   while `lowerDetailContainer` glides off the bottom edge.
@MainActor
public final class DynamicIslandSplitDetailTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    public let operation: UINavigationController.Operation

    public init(operation: UINavigationController.Operation) {
        self.operation = operation
        super.init()
    }

    public func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        UIAccessibility.isReduceMotionEnabled ? 0.22 : 0.54
    }

    public func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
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
            animateReduceMotion(
                containerView: containerView,
                fromView: fromView,
                toView: toView,
                finalFrame: finalFrame,
                duration: duration,
                context: transitionContext
            )
            return
        }

        let safeTop = resolvedSafeAreaTop(containerView: containerView, toView: toView, fromView: fromView)
        let originMathRect = DynamicIslandDockingMath.detailTransitionOriginRect(
            windowWidth: Double(containerView.bounds.width),
            safeAreaTop: Double(safeTop)
        )
        let islandRect = CGRect(
            x: CGFloat(originMathRect.x),
            y: CGFloat(originMathRect.y),
            width: CGFloat(originMathRect.width),
            height: CGFloat(originMathRect.height)
        )

        switch operation {
        case .push:
            if let splitVC = toVC as? any DynamicIslandSplitStageTransitionable {
                animatePush(
                    detailVC: splitVC,
                    containerView: containerView,
                    toView: toView,
                    finalFrame: finalFrame,
                    islandRect: islandRect,
                    duration: duration,
                    context: transitionContext
                )
            } else {
                animateReduceMotion(
                    containerView: containerView,
                    fromView: fromView,
                    toView: toView,
                    finalFrame: finalFrame,
                    duration: 0.24,
                    context: transitionContext
                )
            }

        case .pop:
            if let splitVC = fromVC as? any DynamicIslandSplitStageTransitionable {
                animatePop(
                    detailVC: splitVC,
                    containerView: containerView,
                    fromView: fromView,
                    toView: toView,
                    finalFrame: finalFrame,
                    islandRect: islandRect,
                    duration: duration,
                    context: transitionContext
                )
            } else {
                animateReduceMotion(
                    containerView: containerView,
                    fromView: fromView,
                    toView: toView,
                    finalFrame: finalFrame,
                    duration: 0.24,
                    context: transitionContext
                )
            }

        default:
            transitionContext.completeTransition(false)
        }
    }

    private func resolvedSafeAreaTop(
        containerView: UIView,
        toView: UIView,
        fromView: UIView
    ) -> CGFloat {
        let candidates = [
            containerView.safeAreaInsets.top,
            containerView.window?.safeAreaInsets.top ?? 0,
            toView.safeAreaInsets.top,
            fromView.safeAreaInsets.top,
        ]
        return candidates.max() ?? 0
    }

    private func animateReduceMotion(
        containerView: UIView,
        fromView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        toView.frame = finalFrame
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
                    let cancelled = context.transitionWasCancelled
                    if cancelled {
                        toView.removeFromSuperview()
                    }
                    context.completeTransition(!cancelled)
                }
            )
        } else {
            toView.alpha = 0.0
            containerView.addSubview(toView)
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseInOut],
                animations: {
                    toView.alpha = 1.0
                },
                completion: { _ in
                    let cancelled = context.transitionWasCancelled
                    if cancelled {
                        toView.removeFromSuperview()
                    }
                    context.completeTransition(!cancelled)
                }
            )
        }
    }

    private func animatePush(
        detailVC: any DynamicIslandSplitStageTransitionable,
        containerView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        islandRect: CGRect,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        let dimmingView = UIView(frame: containerView.bounds)
        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        dimmingView.alpha = 0.0
        dimmingView.isUserInteractionEnabled = false
        containerView.addSubview(dimmingView)

        toView.frame = finalFrame
        containerView.addSubview(toView)
        toView.setNeedsLayout()
        toView.layoutIfNeeded()

        let stageView = detailVC.miniPlayerStageContainer
        let lowerView = detailVC.lowerDetailContainer
        let controlsOverlay = detailVC.miniPlayerOverlayControlsView
        let originalToBg = toView.backgroundColor

        let finalStageFrame = stageView.frame
        let finalLowerFrame = lowerView.frame
        let lowerDropY = max(160.0, containerView.bounds.height - finalLowerFrame.minY)

        toView.backgroundColor = .clear

        // Upper mini-player originates from Dynamic Island pill rect.
        stageView.frame = islandRect
        stageView.clipsToBounds = true
        stageView.layer.cornerCurve = .continuous
        stageView.layer.cornerRadius = 18.5
        stageView.alpha = 0.90
        controlsOverlay.alpha = 0.0

        // Lower detail sheet rises smoothly from off-screen bottom with rounded top corners.
        lowerView.clipsToBounds = true
        lowerView.layer.cornerCurve = .continuous
        lowerView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        lowerView.layer.cornerRadius = 24.0
        lowerView.alpha = 0.92
        lowerView.transform = CGAffineTransform(translationX: 0, y: lowerDropY)

        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.84) {
            dimmingView.alpha = 1.0

            stageView.frame = finalStageFrame
            stageView.layer.cornerRadius = 0.0
            stageView.alpha = 1.0
            controlsOverlay.alpha = 1.0

            lowerView.transform = .identity
            lowerView.layer.cornerRadius = 0.0
            lowerView.alpha = 1.0
        }

        animator.addCompletion { _ in
            let cancelled = context.transitionWasCancelled
            dimmingView.removeFromSuperview()
            toView.backgroundColor = originalToBg

            stageView.frame = finalStageFrame
            stageView.layer.cornerRadius = 0.0
            stageView.alpha = 1.0
            controlsOverlay.alpha = 1.0

            lowerView.transform = .identity
            lowerView.layer.cornerRadius = 0.0
            lowerView.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]
            lowerView.alpha = 1.0

            if cancelled {
                toView.removeFromSuperview()
            } else {
                toView.setNeedsLayout()
                toView.layoutIfNeeded()
            }
            context.completeTransition(!cancelled)
        }

        animator.startAnimation()
    }

    private func animatePop(
        detailVC: any DynamicIslandSplitStageTransitionable,
        containerView: UIView,
        fromView: UIView,
        toView: UIView,
        finalFrame: CGRect,
        islandRect: CGRect,
        duration: TimeInterval,
        context: UIViewControllerContextTransitioning
    ) {
        toView.frame = finalFrame
        containerView.insertSubview(toView, belowSubview: fromView)

        let dimmingView = UIView(frame: containerView.bounds)
        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        dimmingView.alpha = 1.0
        dimmingView.isUserInteractionEnabled = false
        containerView.insertSubview(dimmingView, aboveSubview: toView)

        let stageView = detailVC.miniPlayerStageContainer
        let lowerView = detailVC.lowerDetailContainer
        let controlsOverlay = detailVC.miniPlayerOverlayControlsView
        let originalFromBg = fromView.backgroundColor

        let initialStageFrame = stageView.frame
        let initialLowerFrame = lowerView.frame
        let lowerDropY = max(160.0, containerView.bounds.height - initialLowerFrame.minY)

        fromView.backgroundColor = .clear
        stageView.clipsToBounds = true
        stageView.layer.cornerCurve = .continuous
        lowerView.clipsToBounds = true
        lowerView.layer.cornerCurve = .continuous
        lowerView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.84) {
            dimmingView.alpha = 0.0

            stageView.frame = islandRect
            stageView.layer.cornerRadius = 18.5
            stageView.alpha = 0.0
            controlsOverlay.alpha = 0.0

            lowerView.transform = CGAffineTransform(translationX: 0, y: lowerDropY)
            lowerView.layer.cornerRadius = 24.0
            lowerView.alpha = 0.0
        }

        animator.addCompletion { _ in
            let cancelled = context.transitionWasCancelled
            dimmingView.removeFromSuperview()
            fromView.backgroundColor = originalFromBg

            stageView.frame = initialStageFrame
            stageView.layer.cornerRadius = 0.0
            stageView.alpha = 1.0
            controlsOverlay.alpha = 1.0

            lowerView.transform = .identity
            lowerView.layer.cornerRadius = 0.0
            lowerView.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]
            lowerView.alpha = 1.0

            if cancelled {
                toView.removeFromSuperview()
                fromView.setNeedsLayout()
                fromView.layoutIfNeeded()
            } else {
                fromView.removeFromSuperview()
            }
            context.completeTransition(!cancelled)
        }

        animator.startAnimation()
    }
}
