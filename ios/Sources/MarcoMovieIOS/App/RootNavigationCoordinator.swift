// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Unified Persistent UITabBarController Shell with iPad/Duo Top Floating Liquid Glass Capsule & iPhone Bottom Dock

import MarcoIOSCore
import ObjectiveC
import UIKit

// MARK: - Primary App Sections

public enum AppSection: Int, CaseIterable, Hashable, Sendable {
    case home = 0
    case discover = 1
    case search = 2
    case live = 3
    case library = 4
    case settings = 5

    public var title: String {
        switch self {
        case .home: return "主页"
        case .discover: return "精选"
        case .search: return "搜索"
        case .live: return "直播"
        case .library: return "我的"
        case .settings: return "设置"
        }
    }

    public var sidebarTitle: String {
        switch self {
        case .home: return "主页"
        case .discover: return "精选发现"
        case .search: return "搜索"
        case .live: return "电视直播"
        case .library: return "我的"
        case .settings: return "设置"
        }
    }

    public var symbolName: String {
        switch self {
        case .home: return "house"
        case .discover: return "sparkles"
        case .search: return "magnifyingglass"
        case .live: return "play.tv"
        case .library: return "person.crop.circle"
        case .settings: return "gearshape"
        }
    }

    public var selectedSymbolName: String {
        switch self {
        case .home: return "house.fill"
        case .discover: return "sparkles"
        case .search: return "magnifyingglass"
        case .live: return "play.tv.fill"
        case .library: return "person.crop.circle.fill"
        case .settings: return "gearshape.fill"
        }
    }

    /// Strictly 4 primary compact-width iPhone tabs (`主页 / 直播 / 我的 / 设置`).
    /// Search lives in the detached right circular glass button; `.discover` is a pushed route alias ONLY.
    public static let compactTabs: [AppSection] = [.home, .live, .library, .settings]

    /// Primary iPad / iPhone Duo top floating Liquid Glass capsule tabs (`主页 / 直播 / 我的 / 设置`).
    /// Search lives in the paired sibling Liquid Glass pill inside `MarcoPadTopTabBarView`.
    public static let padTopTabs: [AppSection] = [.home, .live, .library, .settings]

    /// Alias of `padTopTabs` driving `MarcoPadTopTabBarView`.
    public static let padTopBarItems: [AppSection] = [.home, .live, .library, .settings]

    /// Legacy compatibility array preserved for tests inspecting the 5 primary top-level destinations.
    public static let regularSidebarItems: [AppSection] = [.home, .search, .live, .library, .settings]
}

// MARK: - Compact Floating Dock Ownership

public enum MarcoDockOwner: Equatable, Sendable {
    case home
    case rootTab
    case curated
    case hidden
}

// MARK: - UIViewController Ancestor Lookup

public extension UIViewController {
    /// Walks the parent/presenting chain to find the owning `RootNavigationCoordinator`.
    var marcoRootCoordinator: RootNavigationCoordinator? {
        var current: UIViewController? = self
        while let vc = current {
            if let coordinator = vc as? RootNavigationCoordinator {
                return coordinator
            }
            current = vc.parent ?? vc.presentingViewController
        }
        return nil
    }
}

// MARK: - Left-Edge Interactive Pop Gesture Coordinator (Supports Hidden Navigation Bars)

private var marcoInteractivePopDelegateKey: UInt8 = 0

/// Enables reliable left-edge interactive swipe-back across every `UINavigationController`,
/// including screens whose navigation bar is intentionally hidden (`VideoDetail`, `CuratedPosterWall`,
/// `StudioRibbonHelix`) while yielding cleanly to horizontal carousels & 3D Ribbon Helix pans away from the edge.
private final class MarcoInteractivePopDelegate: NSObject, UIGestureRecognizerDelegate {
    private weak var navigationController: UINavigationController?

    init(navigationController: UINavigationController) {
        self.navigationController = navigationController
        super.init()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav = navigationController,
              gestureRecognizer === nav.interactivePopGestureRecognizer
        else { return true }
        return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let nav = navigationController,
              gestureRecognizer === nav.interactivePopGestureRecognizer,
              nav.viewControllers.count > 1
        else { return false }

        let edgeX: CGFloat? = {
            if gestureRecognizer.numberOfTouches > 0 {
                return gestureRecognizer.location(in: nav.view).x
            }
            if otherGestureRecognizer.numberOfTouches > 0 {
                return otherGestureRecognizer.location(in: nav.view).x
            }
            return nil
        }()

        if let x = edgeX {
            if x <= 28.0 {
                return true
            }
            if otherGestureRecognizer is UIPanGestureRecognizer, x <= 36.0 {
                return true
            }
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let nav = navigationController,
              gestureRecognizer === nav.interactivePopGestureRecognizer
        else { return false }
        return false
    }
}

// MARK: - Root Navigation Coordinator (Unified Persistent UITabBarController Shell)

/// Unified zero-state-loss Apple native application shell:
/// - Mounts a SINGLE persistent `UITabBarController` (with default `tabBar` hidden) hosting the 4 persistent
///   `UINavigationController` stacks (`.home`, `.live`, `.library`, `.settings`), NEVER destroying the shell
///   or child view controllers across rotations, size-class transitions, or iPhone Duo fold/unfold transitions.
/// - **iPhone / Duo Inner Portrait (`.compactPhone` / `.duoInnerPortrait`)**: Bottom floating Liquid Glass `MarcoFloatingDockView`.
/// - **iPhone Duo Outer Cover / Inner Landscape (`.duoOuterCompact` / `.duoInnerLandscape`)**: Right-edge vertical
///   Liquid Glass control bar `MarcoVerticalSideDockView` with full-bleed artwork underneath and `additionalSafeAreaInsets.right`
///   clearance (`additionalSafeAreaInsets.left == 0` guaranteed).
/// - **iPad (`.padPortrait` / `.padLandscape`)**: Centered top floating Liquid Glass capsule `MarcoPadTopTabBarView`
///   with `.formSheet` (`780x660`) two-column Settings modal and `additionalSafeAreaInsets.left == 0` guaranteed.
/// - **iPhone Duo Partially Folded Book (`.duoPartiallyFolded` / `.bookVertical`)**: Compact top floating Liquid Glass capsule
///   strictly inside `leadingPaneRect` (`maxX <= hingeOcclusionRect.minX`) and single-pane Settings modal inside `singlePaneModalRect`.
/// - **iPhone Duo Partially Folded Tabletop (`.duoPartiallyFolded` / `.tabletopHorizontal`)**: Navigation capsule docked in
///   `bottomDeckPaneRect` avoiding the horizontal crease, automatically hiding on pushed media / player views.
public final class RootNavigationCoordinator: UIViewController,
    UINavigationControllerDelegate
{
    public static let compactDockSafeAreaInset: CGFloat = 78

    public private(set) var activeSection: AppSection = .home
    public private(set) var dockOwner: MarcoDockOwner = .home

    private var embeddedShellController: UIViewController?
    private var rootTabBarController: UITabBarController?
    private var sectionNavControllers: [AppSection: UINavigationController] = [:]

    // Bottom floating dock (`.compactPhone`, `.duoInnerPortrait`)
    private var floatingDockView: MarcoFloatingDockView?
    private var compactDockBottomConstraint: NSLayoutConstraint?

    // Right-edge vertical Liquid Glass control bar (`.duoOuterCompact`, `.duoInnerLandscape`)
    private let verticalSideDockView = MarcoVerticalSideDockView()
    private var verticalSideDockTrailingConstraint: NSLayoutConstraint?

    // Top floating Liquid Glass capsule (`.padPortrait`, `.padLandscape`, `.duoPartiallyFolded`)
    private var padTopTabBarView: MarcoPadTopTabBarView?
    private var padTopBarCenterXConstraint: NSLayoutConstraint?
    private var padTopBarTopConstraint: NSLayoutConstraint?
    private var padTopBarMaxWidthConstraint: NSLayoutConstraint?
    private var padTopBarHeightConstraint: NSLayoutConstraint?
    private var padTopBarTrailingGuardConstraint: NSLayoutConstraint?

    // Presented Settings modal state (iPad / Duo Inner Landscape `.formSheet`, Duo Book single-pane popover)
    private weak var presentedSettingsNav: UINavigationController?
    private weak var presentedSettingsController: SettingsSplitViewController?

    // Shared chrome visibility, scroll collapse, posture tracking & prewarm state
    private var dockHideReasons = Set<String>()
    private var homeDockCollapseProgress: CGFloat = 0
    private var lastHomeScrollOffsetY: CGFloat = 0
    private var lastAppliedDockHidden: Bool?
    private var lastAppliedDockCollapseTarget: CGFloat?
    private var lastAppliedTopBarHidden: Bool?
    private var lastAppliedVerticalDockHidden: Bool?
    private var lastAppliedPostureKey: String = ""
    private var hasScheduledTabPrewarm = false

    // Persistent cached root pages (NEVER wiped across posture or orientation transitions)
    private var cachedControllers: [AppSection: UIViewController] = [:]

    // MARK: - Testing Hooks

    /// Exposes active shell chrome posture across iPhone, iPhone Duo, and iPadOS form factors.
    public var currentShellModeDescriptionForTesting: String {
        guard embeddedShellController != nil else { return "none" }
        let snapshot = resolveCurrentPostureSnapshot()
        switch snapshot.posture {
        case .compactPhone:
            return "compactDock"
        case .duoOuterCompact:
            return "duoOuterVerticalDock"
        case .duoInnerLandscape:
            return "duoInnerLandscapeVerticalDock"
        case .duoInnerPortrait:
            return "duoInnerPortraitBottomDock"
        case .duoPartiallyFolded:
            return snapshot.isDuoTabletop ? "duoTabletop" : "duoBookTopCapsule"
        case .padPortrait, .padLandscape:
            return "padTopCapsule"
        }
    }

    public var padTopTabBarViewForTesting: MarcoPadTopTabBarView? {
        padTopTabBarView
    }

    public var floatingDockViewForTesting: MarcoFloatingDockView? {
        floatingDockView
    }

    public var verticalSideDockViewForTesting: MarcoVerticalSideDockView? {
        verticalSideDockView
    }

    public var currentPostureSnapshotForTesting: MarcoPostureSnapshot {
        resolveCurrentPostureSnapshot()
    }

    public var activeSectionForTesting: AppSection {
        activeSection
    }

    // MARK: - Lifecycle

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = MarcoColors.canvasBackground
        installPersistentShellIfNeeded()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDevicePostureDidChange),
            name: .marcoDevicePostureDidChange,
            object: nil
        )
        applyPostureChrome(overrideSize: nil, traits: traitCollection, animated: false, force: true)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scheduleTabPrewarmIfNeeded()
        let snapshot = resolveCurrentPostureSnapshot()
        if snapshot.usesVerticalSideDock {
            applyChromeVisibility(for: snapshot, animated: animated)
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let snapshot = resolveCurrentPostureSnapshot()
        if snapshot.usesVerticalSideDock && isFullscreenCinemaPlayerPresented() {
            applyChromeVisibility(for: snapshot, animated: animated)
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyPostureChrome(overrideSize: nil, traits: traitCollection, animated: false, force: false)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyPostureChrome(overrideSize: nil, traits: traitCollection, animated: false, force: false)
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
            || previousTraitCollection?.userInterfaceIdiom != traitCollection.userInterfaceIdiom
        {
            applyPostureChrome(overrideSize: nil, traits: traitCollection, animated: false, force: true)
        }
    }

    public override func willTransition(
        to newCollection: UITraitCollection,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.willTransition(to: newCollection, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.applyPostureChrome(overrideSize: nil, traits: newCollection, animated: false, force: true)
            self?.view.layoutIfNeeded()
        }) { [weak self] _ in
            self?.applyPostureChrome(overrideSize: nil, traits: newCollection, animated: false, force: true)
        }
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self else { return }
            self.applyPostureChrome(overrideSize: size, traits: self.traitCollection, animated: false, force: true)
            self.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self = self else { return }
            self.applyPostureChrome(overrideSize: nil, traits: self.traitCollection, animated: false, force: true)
        }
    }

    @objc private func handleDevicePostureDidChange() {
        guard isViewLoaded, view.window != nil else { return }
        applyPostureChrome(overrideSize: nil, traits: traitCollection, animated: false, force: true)
        view.setNeedsLayout()
    }

    // MARK: - Orientation Policy

    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return .all
        }
        let posture = resolveCurrentPostureSnapshot()
        if posture.isDuoBook || posture.isDuoTabletop || posture.isDuoInnerLandscape || posture.isDuoInnerPortrait {
            return .all
        }
        return .portrait
    }

    public override var shouldAutorotate: Bool {
        true
    }

    public override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        .portrait
    }

    // MARK: - Magic Keyboard Shortcuts

    public override var canBecomeFirstResponder: Bool { true }

    public override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "搜索影片", action: #selector(shortcutSearch), input: "f", modifierFlags: .command),
            UIKeyCommand(title: "打开设置", action: #selector(shortcutSettings), input: ",", modifierFlags: .command),
            UIKeyCommand(title: "主页", action: #selector(shortcutTab1), input: "1", modifierFlags: .command),
            UIKeyCommand(title: "电视直播", action: #selector(shortcutTab2), input: "2", modifierFlags: .command),
            UIKeyCommand(title: "我的", action: #selector(shortcutTab3), input: "3", modifierFlags: .command),
            UIKeyCommand(title: "设置", action: #selector(shortcutTab4), input: "4", modifierFlags: .command),
            UIKeyCommand(title: "关闭弹窗或锁定隐私", action: #selector(shortcutEscape), input: UIKeyCommand.inputEscape, modifierFlags: []),
        ]
    }

    @objc private func shortcutSearch() { openSearch(withQuery: nil) }
    @objc private func shortcutSettings() { selectSection(.settings) }
    @objc private func shortcutTab1() { selectSection(.home) }
    @objc private func shortcutTab2() { selectSection(.live) }
    @objc private func shortcutTab3() { selectSection(.library) }
    @objc private func shortcutTab4() { selectSection(.settings) }

    @objc private func shortcutEscape() {
        if let presented = presentedViewController {
            presented.dismiss(animated: true)
        } else if AppStateStore.shared.isPrivacySpaceUnlocked {
            AppStateStore.shared.lockPrivacySpace()
        }
    }

    // MARK: - Public Navigation API

    /// Backwards-compatible alias forwarding to `selectSection(_:)`.
    public func navigate(to section: AppSection) {
        selectSection(section)
    }

    public func selectSection(_ section: AppSection) {
        if section == .discover {
            pushCuratedPosterWall(initialPresetId: nil, animated: true)
            return
        }

        if section == .search {
            pushSearch(query: nil, animated: true)
            return
        }

        let snapshot = resolveCurrentPostureSnapshot()
        if section == .settings && (snapshot.usesTopGlassCapsuleNav || snapshot.isDuoInnerLandscape) {
            // iPad, Duo Book, and Duo Inner Landscape: open Settings as modal sheet while keeping the underlying active tab intact.
            let visualTab: AppSection = (activeSection == .discover || activeSection == .settings) ? .home : activeSection
            padTopTabBarView?.setSelectedSection(visualTab, animated: false)
            verticalSideDockView.setSelectedSection(visualTab, animated: false)
            presentPadSettingsFormSheet(initialCategory: nil, animated: true)
            return
        }

        if let settingsNav = presentedSettingsNav, settingsNav.presentingViewController != nil {
            settingsNav.dismiss(animated: true)
        }

        let previousSection = activeSection
        activeSection = section
        switchTab(
            to: section,
            popIfSameTab: previousSection == section || (section == .home && previousSection == .discover)
        )
    }

    public func openSearch(withQuery query: String? = nil) {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let settingsNav = presentedSettingsNav, settingsNav.presentingViewController != nil {
            settingsNav.dismiss(animated: false)
        }
        pushSearch(query: (trimmed?.isEmpty == false) ? trimmed : nil, animated: true)
    }

    public func setDockHidden(_ hidden: Bool, reason: String) {
        if hidden {
            dockHideReasons.insert(reason)
        } else {
            dockHideReasons.remove(reason)
        }
        let snapshot = resolveCurrentPostureSnapshot()
        applyChromeVisibility(for: snapshot, animated: true)
        NotificationCenter.default.post(
            name: .marcoDockVisibilityDidChange,
            object: self,
            userInfo: ["hidden": !dockHideReasons.isEmpty, "reason": reason]
        )
    }

    public func setDockOwner(_ owner: MarcoDockOwner, animated: Bool = true) {
        dockOwner = owner
        let snapshot = resolveCurrentPostureSnapshot()
        applyChromeVisibility(for: snapshot, animated: animated)
    }

    /// 120Hz zero-allocation scroll update: NEVER spawns spring animations during dragging or inertia!
    public func updateHomeScrollOffset(_ offsetY: CGFloat, isDragging: Bool) {
        lastHomeScrollOffsetY = offsetY
        guard resolveCurrentPostureSnapshot().usesBottomFloatingDock, dockOwner == .home else { return }

        let targetProgress: CGFloat
        if offsetY <= 24 {
            targetProgress = 0
        } else if offsetY >= 172 {
            targetProgress = 1
        } else {
            targetProgress = (offsetY - 24) / (172 - 24)
        }
        homeDockCollapseProgress = targetProgress
        lastAppliedDockCollapseTarget = targetProgress
        floatingDockView?.updateScrollCollapseProgress(targetProgress)
    }

    /// Executes a single `UIViewPropertyAnimator` settle snap once dragging/deceleration ends.
    public func settleHomeDockAfterDrag() {
        guard resolveCurrentPostureSnapshot().usesBottomFloatingDock, dockOwner == .home else { return }
        let snapped: CGFloat = (homeDockCollapseProgress >= 0.45 && lastHomeScrollOffsetY > 64) ? 1.0 : 0.0
        homeDockCollapseProgress = snapped
        lastAppliedDockCollapseTarget = snapped
        floatingDockView?.settleCollapseProgress(snapped, animated: true)
    }

    /// Pushes `CuratedPosterWallViewController` onto Home's navigation stack (never a separate tab).
    public func pushCuratedPosterWall(
        initialPresetId: String? = nil,
        customTitle: String? = nil,
        customSubtitle: String? = nil,
        initialVideos: [CmsVideo]? = nil,
        sourceViewProvider: (() -> UIView?)? = nil,
        animated: Bool = true
    ) {
        if activeSection != .home && activeSection != .discover {
            selectSection(.home)
        }
        activeSection = .discover

        let wall = CuratedPosterWallViewController(
            store: AppStateStore.shared,
            initialPresetId: initialPresetId,
            customTitle: customTitle,
            customSubtitle: customSubtitle,
            initialVideos: initialVideos
        )
        wall.onRequestSearch = { [weak self] keyword in
            self?.openSearch(withQuery: keyword)
        }

        if let homeNav = homeNavigationController() {
            if homeNav.topViewController is CuratedPosterWallViewController {
                var stack = homeNav.viewControllers
                stack.removeLast()
                stack.append(wall)
                homeNav.setViewControllers(stack, animated: animated)
            } else if let provider = sourceViewProvider {
                MarcoZoomTransitionHelper.push(wall, on: homeNav, from: provider, animated: animated)
            } else {
                homeNav.pushViewController(wall, animated: animated)
            }
            setDockOwner(.curated, animated: animated)
        } else {
            MarcoModalPresenter.present(
                wall,
                from: self,
                options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true),
                animated: animated
            )
        }
    }

    /// Pushes `StudioRibbonHelixViewController` onto Home's navigation stack with optional zoom transition
    /// and hides floating navigation chrome cleanly while inside the immersive 3D Ribbon Helix.
    public func pushStudioRibbonHelix(
        initialPresetId: String = "marvel",
        customTitle: String? = nil,
        customSubtitle: String? = nil,
        initialVideos: [CmsVideo]? = nil,
        sourceViewProvider: (() -> UIView?)? = nil,
        animated: Bool = true
    ) {
        if activeSection != .home && activeSection != .discover {
            selectSection(.home)
        }
        activeSection = .discover

        let helix = StudioRibbonHelixViewController(
            store: AppStateStore.shared,
            initialPresetId: initialPresetId,
            initialTitle: customTitle,
            initialSubtitle: customSubtitle,
            initialVideos: initialVideos ?? []
        )

        if let homeNav = homeNavigationController() {
            if let provider = sourceViewProvider {
                MarcoZoomTransitionHelper.push(helix, on: homeNav, from: provider, animated: animated)
            } else {
                homeNav.pushViewController(helix, animated: animated)
            }
            setDockOwner(.hidden, animated: animated)
        } else {
            MarcoModalPresenter.present(
                helix,
                from: self,
                options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true),
                animated: animated
            )
        }
    }

    /// Deterministic routing hook for `SimulatorVerificationHook` and hosted UI tests.
    public func presentDemoScreen(_ rawScreen: String) {
        let screen = rawScreen.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if screen != "settings", let presented = presentedViewController {
            presented.dismiss(animated: false) { [weak self] in
                self?.presentedSettingsNav = nil
                self?.presentedSettingsController = nil
                self?.executeDemoScreen(screen)
            }
            return
        }
        executeDemoScreen(screen)
    }

    private func executeDemoScreen(_ screen: String) {
        switch screen {
        case "home":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            homeNavigationController()?.popToRootViewController(animated: false)
        case "discover", "curated":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            homeNavigationController()?.popToRootViewController(animated: false)
            pushCuratedPosterWall(initialPresetId: nil, animated: false)
        case "studio", "helix":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            homeNavigationController()?.popToRootViewController(animated: false)
            pushStudioRibbonHelix(initialPresetId: "marvel", animated: false)
        case "search":
            pushSearch(query: nil, animated: false)
        case "live":
            selectSection(.live)
        case "library":
            selectSection(.library)
        case "settings":
            let snapshot = resolveCurrentPostureSnapshot()
            if snapshot.usesTopGlassCapsuleNav || snapshot.isDuoInnerLandscape {
                let visualTab: AppSection = (activeSection == .discover || activeSection == .settings) ? .home : activeSection
                padTopTabBarView?.setSelectedSection(visualTab, animated: false)
                verticalSideDockView.setSelectedSection(visualTab, animated: false)
                presentPadSettingsFormSheet(initialCategory: nil, animated: false)
            } else {
                selectSection(.settings)
            }
        case "detail":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            homeNavigationController()?.popToRootViewController(animated: false)
            #if DEBUG || targetEnvironment(simulator)
            let detail = VideoDetailViewController(
                store: AppStateStore.shared,
                site: SimulatorDemoFixtures.demoSite,
                video: SimulatorDemoFixtures.featuredVideo,
                initialSources: [],
                autoResumeHistory: nil
            )
            if let nav = currentActiveNavigationController() {
                nav.pushViewController(detail, animated: false)
            } else {
                MarcoModalPresenter.present(
                    detail,
                    from: self,
                    options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true),
                    animated: false
                )
            }
            #endif
        case "split_detail", "stage2":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            homeNavigationController()?.popToRootViewController(animated: false)
            #if DEBUG || targetEnvironment(simulator)
            let stage2Site = SimulatorDemoFixtures.sites.first ?? SimulatorDemoFixtures.demoSite
            let stage2 = SplitMiniPlayerViewController(
                store: AppStateStore.shared,
                site: stage2Site,
                video: SimulatorDemoFixtures.featuredVideo,
                onActorSearch: { [weak self] keyword in
                    self?.openSearch(withQuery: keyword)
                }
            )
            if let nav = currentActiveNavigationController() {
                nav.pushViewController(stage2, animated: false)
            } else {
                MarcoModalPresenter.present(
                    stage2,
                    from: self,
                    options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true),
                    animated: false
                )
            }
            #endif
        case "player":
            activeSection = .home
            switchTab(to: .home, popIfSameTab: false)
            #if DEBUG || targetEnvironment(simulator)
            UIView.performWithoutAnimation {
                AppStateStore.shared.presentPlayer(
                    from: self,
                    video: SimulatorDemoFixtures.featuredVideo,
                    site: SimulatorDemoFixtures.demoSite,
                    lines: SimulatorDemoFixtures.featuredVideo.lines,
                    initialLineIndex: 0,
                    initialEpisodeIndex: 0,
                    startPositionMs: 185_000,
                    isLive: false,
                    demoPreviewMode: true
                )
            }
            #endif
        default:
            selectSection(.home)
        }
    }

    // MARK: - iPad / Duo Inner Landscape Centered .formSheet & Duo Book Single-Pane Settings Modal

    private func presentPadSettingsFormSheet(initialCategory: SettingsCategory?, animated: Bool) {
        if let existingNav = presentedSettingsNav, existingNav.presentingViewController != nil {
            if let category = initialCategory {
                presentedSettingsController?.openCategory(category)
            }
            return
        }

        let snapshot = resolveCurrentPostureSnapshot()
        let settingsVC = SettingsSplitViewController(store: AppStateStore.shared)
        settingsVC.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(dismissPresentedSettingsModal)
        )
        if let category = initialCategory {
            settingsVC.openCategory(category)
        }

        let modalNav = makeStyledNavigationController(root: settingsVC, prefersLargeTitles: false)
        if snapshot.isDuoBook, snapshot.singlePaneModalRect.width > 120 {
            let paneRect = snapshot.singlePaneModalRect
            settingsVC.prefersTwoColumnModalLayout = paneRect.width >= 540
            MarcoModalPresenter.configureDuoBookSinglePanePopover(
                for: modalNav,
                in: view,
                modalRect: paneRect,
                preferredSize: paneRect.size,
                forwardingDelegate: nil
            )
            settingsVC.preferredContentSize = modalNav.preferredContentSize
        } else {
            settingsVC.prefersTwoColumnModalLayout = true
            modalNav.modalPresentationStyle = .formSheet
            let modalSize: CGSize
            if snapshot.isDuoInnerLandscape, view.bounds.width > 120, view.bounds.height > 120 {
                let maxW = max(560.0, view.bounds.width - snapshot.contentRightInsetForVerticalDock - 32.0)
                let maxH = max(460.0, view.bounds.height - 48.0)
                modalSize = CGSize(width: min(780.0, maxW), height: min(660.0, maxH))
            } else {
                modalSize = CGSize(width: 780, height: 660)
            }
            modalNav.preferredContentSize = modalSize
            settingsVC.preferredContentSize = modalSize
        }

        presentedSettingsNav = modalNav
        presentedSettingsController = settingsVC

        // Present cleanly without disturbing the underlying active tab content.
        if let existing = presentedViewController {
            existing.dismiss(animated: false) { [weak self] in
                self?.present(modalNav, animated: animated)
            }
        } else {
            present(modalNav, animated: animated)
        }
    }

    @objc private func dismissPresentedSettingsModal() {
        MarcoHaptics.light()
        presentedSettingsNav?.dismiss(animated: true)
    }

    // MARK: - Persistent Zero-State-Loss UITabBarController Shell Construction

    private func installPersistentShellIfNeeded() {
        guard embeddedShellController == nil else { return }

        let tabController = UITabBarController()
        tabController.view.backgroundColor = MarcoColors.canvasBackground
        // Hide default UITabBar chrome (including iPadOS 18+/26 floating top tab bar); native Liquid Glass Dock
        // (iPhone) and floating Top Capsule (iPad / Duo) serve as the sole visual chrome while UITabBarController
        // maintains persistent zero-state-loss navigation stacks.
        tabController.tabBar.isHidden = true
        tabController.tabBar.alpha = 0
        tabController.tabBar.isUserInteractionEnabled = false
        if #available(iOS 18.0, *) {
            tabController.isTabBarHidden = true
            tabController.setTabBarHidden(true, animated: false)
        }

        var tabNavs: [UINavigationController] = []
        for section in AppSection.compactTabs {
            let nav = makeTabNavigationController(for: section)
            nav.tabBarItem = UITabBarItem(
                title: section.title,
                image: MarcoSymbols.image(section.symbolName, pointSize: 18),
                selectedImage: MarcoSymbols.image(section.selectedSymbolName, pointSize: 18)
            )
            sectionNavControllers[section] = nav
            tabNavs.append(nav)
        }
        tabController.setViewControllers(tabNavs, animated: false)

        // 1. Mount iPhone / Folded Duo Bottom Floating Liquid Glass Dock
        let dock = MarcoFloatingDockView()
        dock.translatesAutoresizingMaskIntoConstraints = false
        dock.isCompactLandscape = isCompactLandscape()
        dock.onSelectTab = { [weak self] section in
            self?.selectSection(section)
        }
        dock.onSelectSearch = { [weak self] in
            self?.openSearch(withQuery: nil)
        }
        dock.onScrollToTop = { [weak self] in
            self?.handleLogoMenuScrollToTop()
        }
        dock.onMenuAction = { [weak self] action in
            self?.handleDockMenuAction(action)
        }
        tabController.view.addSubview(dock)

        let safeGuide = tabController.view.safeAreaLayoutGuide
        let preferredDockWidth = dock.widthAnchor.constraint(lessThanOrEqualToConstant: 430)
        preferredDockWidth.priority = .required
        let fillDockWidth = dock.widthAnchor.constraint(equalTo: safeGuide.widthAnchor, constant: -32)
        fillDockWidth.priority = .defaultHigh
        let bottomC = dock.bottomAnchor.constraint(
            equalTo: tabController.view.bottomAnchor,
            constant: -dockBottomMarginForCurrentSafeArea()
        )
        compactDockBottomConstraint = bottomC

        NSLayoutConstraint.activate([
            dock.centerXAnchor.constraint(equalTo: safeGuide.centerXAnchor),
            dock.leadingAnchor.constraint(greaterThanOrEqualTo: safeGuide.leadingAnchor, constant: 16),
            dock.trailingAnchor.constraint(lessThanOrEqualTo: safeGuide.trailingAnchor, constant: -16),
            preferredDockWidth,
            fillDockWidth,
            bottomC,
        ])

        // 2. Mount iPad & iPhone Duo Top Floating Liquid Glass Capsule Bar
        let topBar = MarcoPadTopTabBarView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.onSelectTab = { [weak self] section in
            self?.selectSection(section)
        }
        topBar.onSelectSearch = { [weak self] in
            self?.openSearch(withQuery: nil)
        }
        tabController.view.addSubview(topBar)

        let topCenterX = topBar.centerXAnchor.constraint(
            equalTo: tabController.view.leadingAnchor,
            constant: max(view.bounds.width * 0.5, 200.0)
        )
        topCenterX.priority = .defaultHigh
        let topY = topBar.topAnchor.constraint(
            equalTo: tabController.view.topAnchor,
            constant: max(view.safeAreaInsets.top, 20.0) + 8.0
        )
        let topMaxW = topBar.widthAnchor.constraint(lessThanOrEqualToConstant: 440.0)
        topMaxW.priority = .required
        let topHeight = topBar.heightAnchor.constraint(equalToConstant: MarcoPadTopTabBarView.standardHeight)
        let topLeadingGuard = topBar.leadingAnchor.constraint(
            greaterThanOrEqualTo: tabController.view.leadingAnchor,
            constant: 8.0
        )
        let topTrailingGuard = topBar.trailingAnchor.constraint(
            lessThanOrEqualTo: tabController.view.leadingAnchor,
            constant: max(view.bounds.width - 8.0, 320.0)
        )

        padTopBarCenterXConstraint = topCenterX
        padTopBarTopConstraint = topY
        padTopBarMaxWidthConstraint = topMaxW
        padTopBarHeightConstraint = topHeight
        padTopBarTrailingGuardConstraint = topTrailingGuard

        NSLayoutConstraint.activate([
            topCenterX,
            topY,
            topMaxW,
            topHeight,
            topLeadingGuard,
            topTrailingGuard,
        ])

        // 3. Mount iPhone Duo Right-Edge Vertical Liquid Glass Control Bar (`.duoOuterCompact`, `.duoInnerLandscape`)
        verticalSideDockView.translatesAutoresizingMaskIntoConstraints = false
        verticalSideDockView.isHidden = true
        verticalSideDockView.onSelectSection = { [weak self] section in
            self?.selectSection(section)
        }
        verticalSideDockView.onTapBack = { [weak self] in
            self?.currentActiveNavigationController()?.popViewController(animated: true)
        }
        verticalSideDockView.onTapSearch = { [weak self] in
            self?.openSearch(withQuery: nil)
        }
        verticalSideDockView.onTapFavorite = { [weak self] in
            guard let self else { return }
            if let handler = self.currentActiveNavigationController()?.topViewController as? MarcoVerticalDockContextActionHandler {
                handler.verticalDockDidTapFavorite()
                self.refreshVerticalDockContext(for: self.currentActiveNavigationController())
            }
        }
        verticalSideDockView.onTapDownload = { [weak self] in
            guard let self else { return }
            if let handler = self.currentActiveNavigationController()?.topViewController as? MarcoVerticalDockContextActionHandler {
                handler.verticalDockDidTapDownload()
                self.refreshVerticalDockContext(for: self.currentActiveNavigationController())
            }
        }
        tabController.view.addSubview(verticalSideDockView)

        let vDockTrailing = verticalSideDockView.trailingAnchor.constraint(
            equalTo: tabController.view.trailingAnchor,
            constant: -MarcoVerticalSideDockView.trailingEdgeMargin
        )
        verticalSideDockTrailingConstraint = vDockTrailing
        NSLayoutConstraint.activate([
            vDockTrailing,
            verticalSideDockView.topAnchor.constraint(equalTo: tabController.view.topAnchor),
            verticalSideDockView.bottomAnchor.constraint(equalTo: tabController.view.bottomAnchor),
            verticalSideDockView.widthAnchor.constraint(equalToConstant: MarcoVerticalSideDockView.dockWidth),
        ])

        addChild(tabController)
        tabController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabController.view)
        NSLayoutConstraint.activate([
            tabController.view.topAnchor.constraint(equalTo: view.topAnchor),
            tabController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        tabController.didMove(toParent: self)

        embeddedShellController = tabController
        rootTabBarController = tabController
        floatingDockView = dock
        padTopTabBarView = topBar

        let initialTab: AppSection = AppSection.compactTabs.contains(activeSection) ? activeSection : .home
        activeSection = initialTab
        switchTab(to: initialTab, popIfSameTab: false)
        refreshVerticalDockContext(for: currentActiveNavigationController())

        if view.window != nil {
            scheduleTabPrewarmIfNeeded()
        }
    }

    private func makeTabNavigationController(for section: AppSection) -> UINavigationController {
        let page = rootPageForSection(section)
        let nav = makeStyledNavigationController(
            root: page,
            prefersLargeTitles: false
        )
        nav.delegate = self
        nav.setNavigationBarHidden(true, animated: false)
        nav.additionalSafeAreaInsets.left = 0
        nav.additionalSafeAreaInsets.right = 0
        return nav
    }

    /// Staggers lightweight view-hierarchy prewarming for secondary tabs after the initial
    /// Home frame settles so the first tab tap is instant without delaying launch or disturbing Simulator tests.
    private func scheduleTabPrewarmIfNeeded() {
        guard !hasScheduledTabPrewarm,
              embeddedShellController != nil,
              !ProcessInfo.processInfo.arguments.contains("-MarcoSimVerifyMode")
        else { return }
        hasScheduledTabPrewarm = true

        let schedule: [(AppSection, TimeInterval)] = [
            (.live, 0.35),
            (.library, 0.55),
            (.settings, 0.75),
        ]
        for (section, delay) in schedule {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self,
                      self.view.window != nil,
                      let controller = self.cachedControllers[section],
                      !controller.isViewLoaded
                else { return }
                controller.loadViewIfNeeded()
            }
        }
    }

    // MARK: - Posture Resolution & Adaptive Chrome Layout

    private func resolveCurrentPostureSnapshot(
        overrideSize: CGSize? = nil,
        traits: UITraitCollection? = nil
    ) -> MarcoPostureSnapshot {
        if let traits {
            let resolvedSize: CGSize = {
                if let overrideSize, overrideSize.width > 0, overrideSize.height > 0 {
                    return overrideSize
                }
                if isViewLoaded, view.bounds.width > 0, view.bounds.height > 0 {
                    return view.bounds.size
                }
                if isViewLoaded, let winSize = view.window?.bounds.size, winSize.width > 0, winSize.height > 0 {
                    return winSize
                }
                return UIScreen.main.bounds.size
            }()
            let insets: UIEdgeInsets = isViewLoaded
                ? (view.window?.safeAreaInsets ?? view.safeAreaInsets)
                : .zero
            return MarcoFormFactorPostureCoordinator.shared.snapshot(
                for: resolvedSize,
                traitCollection: traits,
                safeAreaInsets: insets
            )
        }
        return MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: overrideSize)
    }

    private func applyPostureChrome(
        overrideSize: CGSize?,
        traits: UITraitCollection,
        animated: Bool,
        force: Bool
    ) {
        guard let tabController = rootTabBarController,
              let dock = floatingDockView,
              let topBar = padTopTabBarView
        else { return }

        if #available(iOS 18.0, *), !tabController.isTabBarHidden {
            tabController.isTabBarHidden = true
            tabController.setTabBarHidden(true, animated: false)
        }

        let snapshot = resolveCurrentPostureSnapshot(overrideSize: overrideSize, traits: traits)
        let boundsW = max(overrideSize?.width ?? view.bounds.width, snapshot.bounds.width)
        let boundsH = max(overrideSize?.height ?? view.bounds.height, snapshot.bounds.height)
        let physicalInsets = view.window?.safeAreaInsets ?? view.safeAreaInsets
        let safeTop = physicalInsets.top
        let safeBottom = physicalInsets.bottom
        let safeRight = physicalInsets.right
        let postureKey = "\(snapshot.posture.rawValue)|\(snapshot.partialFoldMode.rawValue)|\(Int(boundsW.rounded()))x\(Int(boundsH.rounded()))|\(Int(safeTop.rounded()))|\(Int(safeBottom.rounded()))|\(Int(safeRight.rounded()))|\(traits.verticalSizeClass.rawValue)"

        if !force && postureKey == lastAppliedPostureKey {
            if snapshot.usesVerticalSideDock {
                verticalSideDockView.applyPostureSnapshot(snapshot)
            }
            syncPostureAdditionalSafeAreaInsets(snapshot: snapshot, traits: traits)
            return
        }
        lastAppliedPostureKey = postureKey

        // Update compact floating dock geometry
        dock.isCompactLandscape = isCompactLandscape(for: traits)
        let dockMargin = dockBottomMarginForCurrentSafeArea(for: traits)
        if let bottomC = compactDockBottomConstraint, abs(bottomC.constant - (-dockMargin)) > 0.5 {
            bottomC.constant = -dockMargin
        }

        // Update active navigation chrome across all 7 form-factor postures without recreating root shell
        switch snapshot.posture {
        case .compactPhone, .duoInnerPortrait:
            dock.isHidden = false
            topBar.isHidden = true
            topBar.setHiddenForPushedContent(true, animated: false)
            lastAppliedTopBarHidden = true
            verticalSideDockView.isHidden = true
            verticalSideDockView.setHiddenForImmersiveContent(true, animated: false)
            lastAppliedVerticalDockHidden = true
            if tabController.view.subviews.last !== dock {
                tabController.view.bringSubviewToFront(dock)
            }

        case .duoOuterCompact, .duoInnerLandscape:
            dock.isHidden = true
            dock.alpha = 0
            dock.isUserInteractionEnabled = false
            lastAppliedDockHidden = true

            topBar.isHidden = true
            topBar.setHiddenForPushedContent(true, animated: false)
            lastAppliedTopBarHidden = true

            verticalSideDockView.isHidden = false
            let trailingMargin = max(safeRight, MarcoVerticalSideDockView.trailingEdgeMargin)
            if let vTrailing = verticalSideDockTrailingConstraint, abs(vTrailing.constant - (-trailingMargin)) > 0.5 {
                vTrailing.constant = -trailingMargin
            }
            verticalSideDockView.applyPostureSnapshot(snapshot)
            if tabController.view.subviews.last !== verticalSideDockView {
                tabController.view.bringSubviewToFront(verticalSideDockView)
            }

        case .padPortrait, .padLandscape:
            dock.isHidden = true
            dock.alpha = 0
            dock.isUserInteractionEnabled = false
            lastAppliedDockHidden = true

            verticalSideDockView.isHidden = true
            verticalSideDockView.setHiddenForImmersiveContent(true, animated: false)
            lastAppliedVerticalDockHidden = true

            topBar.isHidden = false
            topBar.isCompactDuoLayout = false
            let maxW = max(240.0, min(440.0, max(boundsW - 32.0, 240.0)))
            padTopBarHeightConstraint?.constant = MarcoPadTopTabBarView.standardHeight
            padTopBarMaxWidthConstraint?.constant = maxW
            padTopBarCenterXConstraint?.constant = max(boundsW * 0.5, maxW * 0.5 + 8.0)
            padTopBarTopConstraint?.constant = safeTop + 8.0
            padTopBarTrailingGuardConstraint?.constant = max(boundsW - 8.0, 248.0)
            if tabController.view.subviews.last !== topBar {
                tabController.view.bringSubviewToFront(topBar)
            }

        case .duoPartiallyFolded:
            dock.isHidden = true
            dock.alpha = 0
            dock.isUserInteractionEnabled = false
            lastAppliedDockHidden = true

            verticalSideDockView.isHidden = true
            verticalSideDockView.setHiddenForImmersiveContent(true, animated: false)
            lastAppliedVerticalDockHidden = true

            topBar.isHidden = false
            if snapshot.isDuoTabletop {
                let bottomPane = snapshot.bottomDeckPaneRect
                let useCompact = boundsW < 460.0
                topBar.isCompactDuoLayout = useCompact
                let maxW = max(180.0, min(440.0, max(bottomPane.width - 24.0, 180.0)))
                let barHeight = useCompact ? MarcoPadTopTabBarView.compactDuoHeight : MarcoPadTopTabBarView.standardHeight
                let topOffset = bottomPane.minY > 0 ? (bottomPane.minY + 10.0) : (safeTop + 8.0)
                padTopBarHeightConstraint?.constant = barHeight
                padTopBarMaxWidthConstraint?.constant = maxW
                padTopBarCenterXConstraint?.constant = max(bottomPane.midX, boundsW * 0.5)
                padTopBarTopConstraint?.constant = topOffset
                padTopBarTrailingGuardConstraint?.constant = max(boundsW - 8.0, 188.0)
            } else {
                topBar.isCompactDuoLayout = true
                // Strictly anchor inside leadingPaneRect so maxX <= hingeOcclusionRect.minX ALWAYS.
                let leadingRect = snapshot.leadingPaneRect
                let hingeMinX = snapshot.hingeOcclusionRect.minX > 0 ? snapshot.hingeOcclusionRect.minX : leadingRect.maxX
                let maxAllowedRightX = max(120.0, hingeMinX - 8.0)
                let maxW = max(112.0, min(leadingRect.width - 16.0, maxAllowedRightX - 8.0))
                let targetCenterX = min(max(leadingRect.midX, maxW * 0.5 + 8.0), maxAllowedRightX - maxW * 0.5)
                padTopBarHeightConstraint?.constant = MarcoPadTopTabBarView.compactDuoHeight
                padTopBarMaxWidthConstraint?.constant = maxW
                padTopBarCenterXConstraint?.constant = targetCenterX
                padTopBarTopConstraint?.constant = safeTop + 8.0
                padTopBarTrailingGuardConstraint?.constant = maxAllowedRightX
            }
            if tabController.view.subviews.last !== topBar {
                tabController.view.bringSubviewToFront(topBar)
            }
        }

        // Sync active section highlight onto top capsule bar and vertical side dock
        let visualTab: AppSection = (activeSection == .discover) ? .home : activeSection
        if snapshot.usesTopGlassCapsuleNav && visualTab == .settings {
            topBar.setSelectedSection(.home, animated: false)
        } else if topBar.selectedSection != visualTab {
            topBar.setSelectedSection(visualTab, animated: false)
        }
        if snapshot.usesVerticalSideDock {
            let dockTab: AppSection = (snapshot.isDuoInnerLandscape && visualTab == .settings) ? .home : visualTab
            verticalSideDockView.setSelectedSection(dockTab, animated: false)
        }

        if let activeNav = currentActiveNavigationController() {
            reconcileNavigationChrome(for: activeNav, animated: animated)
        } else {
            applyChromeVisibility(for: snapshot, animated: animated)
        }
        syncPostureAdditionalSafeAreaInsets(snapshot: snapshot, traits: traits)
    }

    private func isCompactLandscape(for traits: UITraitCollection? = nil) -> Bool {
        let resolved = traits ?? traitCollection
        return resolved.verticalSizeClass == .compact
    }

    private func dockBottomMarginForCurrentSafeArea(for traits: UITraitCollection? = nil) -> CGFloat {
        if isCompactLandscape(for: traits) {
            return max(view.safeAreaInsets.bottom - 6.0, 10.0)
        }
        return max(view.safeAreaInsets.bottom - 14.0, 12.0)
    }

    // MARK: - Tab Switching & Search Push

    private func switchTab(to section: AppSection, popIfSameTab: Bool) {
        guard let tabController = rootTabBarController,
              let idx = AppSection.compactTabs.firstIndex(of: section),
              let targetNav = sectionNavControllers[section]
        else { return }

        let wasSameTab = (tabController.selectedIndex == idx)
        if wasSameTab {
            if popIfSameTab {
                if targetNav.viewControllers.count > 1 {
                    targetNav.popToRootViewController(animated: true)
                } else if section == .home {
                    (cachedControllers[.home] as? HomeViewController)?.scrollToTop(animated: true)
                }
            }
        } else {
            tabController.selectedIndex = idx
        }

        let snapshot = resolveCurrentPostureSnapshot()
        if let dock = floatingDockView {
            if snapshot.usesBottomFloatingDock, tabController.view.subviews.last !== dock {
                tabController.view.bringSubviewToFront(dock)
            }
            if dock.selectedTab != section || dock.isSearchSelected {
                dock.setSelectedTab(section, animated: true)
            }
        }
        if let topBar = padTopTabBarView {
            if (snapshot.usesTopGlassCapsuleNav || snapshot.isDuoTabletop), tabController.view.subviews.last !== topBar {
                tabController.view.bringSubviewToFront(topBar)
            }
            if topBar.selectedSection != section {
                topBar.setSelectedSection(section, animated: !wasSameTab)
            }
        }
        if snapshot.usesVerticalSideDock {
            if tabController.view.subviews.last !== verticalSideDockView {
                tabController.view.bringSubviewToFront(verticalSideDockView)
            }
            let dockTab: AppSection = (snapshot.isDuoInnerLandscape && section == .settings) ? .home : section
            if verticalSideDockView.selectedSection != dockTab {
                verticalSideDockView.setSelectedSection(dockTab, animated: !wasSameTab)
            }
        }

        refreshVerticalDockContext(for: targetNav)
        reconcileNavigationChrome(for: targetNav, animated: !wasSameTab)
    }

    private func pushSearch(query: String?, animated: Bool) {
        guard let nav = currentActiveNavigationController() else { return }
        if let existing = nav.topViewController as? SearchViewController {
            if let q = query, !q.isEmpty {
                existing.applySearchQuery(q)
            }
            reconcileNavigationChrome(for: nav, animated: animated)
            return
        }
        let searchVC = SearchViewController(store: AppStateStore.shared, initialQuery: query)
        nav.setNavigationBarHidden(false, animated: animated)
        nav.pushViewController(searchVC, animated: animated)
        reconcileNavigationChrome(for: nav, animated: animated)
    }

    private func isPushedOrImmersiveContent(in nav: UINavigationController) -> Bool {
        if nav.viewControllers.count > 1 {
            return true
        }
        guard let top = nav.topViewController else { return false }
        return (top is StudioRibbonHelixViewController)
            || (top is VideoDetailViewController)
            || (top is SplitMiniPlayerViewController)
            || (top is DynamicIslandSplitStageTransitionable)
            || (top is SearchViewController)
            || (top is CuratedPosterWallViewController)
    }

    private func isFullscreenCinemaPlayerPresented() -> Bool {
        var current = presentedViewController
        while let vc = current {
            if !vc.isBeingDismissed, vc is CinemaPlayerViewController {
                return true
            }
            current = vc.presentedViewController
        }
        return false
    }

    /// Refreshes the top contextual action pill of `MarcoVerticalSideDockView` from the active page.
    public func refreshVerticalDockContext() {
        refreshVerticalDockContext(for: currentActiveNavigationController())
    }

    private func refreshVerticalDockContext(
        for nav: UINavigationController?,
        topViewController explicitTop: UIViewController? = nil
    ) {
        let resolvedNav = nav ?? currentActiveNavigationController()
        let topVC = explicitTop ?? resolvedNav?.topViewController
        let showsBack: Bool
        if let resolvedNav {
            if let explicitTop {
                if let idx = resolvedNav.viewControllers.firstIndex(of: explicitTop) {
                    showsBack = idx > 0
                } else {
                    showsBack = !resolvedNav.viewControllers.isEmpty
                }
            } else {
                showsBack = resolvedNav.viewControllers.count > 1
            }
        } else {
            showsBack = false
        }

        let handler = topVC as? MarcoVerticalDockContextActionHandler
        verticalSideDockView.configureContext(showsBackButton: showsBack, handler: handler)
        if handler == nil {
            verticalSideDockView.setOverflowMenuActions(makeDefaultVerticalDockOverflowActions())
        }
    }

    private func makeDefaultVerticalDockOverflowActions() -> [UIAction] {
        [
            UIAction(
                title: "搜索",
                image: MarcoSymbols.image("magnifyingglass", pointSize: 15.0, weight: .medium)
            ) { [weak self] _ in
                self?.openSearch(withQuery: nil)
            },
            UIAction(
                title: "配置中心",
                image: MarcoSymbols.image("slider.horizontal.3", pointSize: 15.0, weight: .medium)
            ) { [weak self] _ in
                guard let self else { return }
                ConfigCenterViewController.presentSheet(from: self, store: AppStateStore.shared)
            },
            UIAction(
                title: "站点切换",
                image: MarcoSymbols.image("globe", pointSize: 15.0, weight: .medium)
            ) { [weak self] _ in
                self?.handleDockMenuAction(.switchSource)
            },
        ]
    }

    private func reconcileNavigationChrome(for nav: UINavigationController, animated: Bool) {
        if nav.topViewController is CuratedPosterWallViewController {
            dockOwner = .curated
        } else if isPushedOrImmersiveContent(in: nav) {
            dockOwner = .hidden
        } else if nav === sectionNavControllers[.home] {
            dockOwner = .home
        } else {
            dockOwner = .rootTab
        }

        let snapshot = resolveCurrentPostureSnapshot()
        applyChromeVisibility(for: snapshot, animated: animated)
    }

    private func syncPostureAdditionalSafeAreaInsets(
        snapshot: MarcoPostureSnapshot,
        traits: UITraitCollection? = nil
    ) {
        let compactLandscape = isCompactLandscape(for: traits)
        let margin = dockBottomMarginForCurrentSafeArea(for: traits)
        let dockHeight = floatingDockView?.currentDockHeight
            ?? (compactLandscape ? MarcoFloatingDockView.compactLandscapeHeight : MarcoFloatingDockView.expandedHeight)
        let dockTopFromBottom = margin + dockHeight
        let safeBottom = view.safeAreaInsets.bottom
        let minExtra: CGFloat = compactLandscape ? 54.0 : 62.0
        let extraPadding: CGFloat = compactLandscape ? 10.0 : 16.0
        let neededCompactDockExtra = max(dockTopFromBottom - safeBottom + extraPadding, minExtra)
        let isChromeGloballyHidden = !dockHideReasons.isEmpty || dockOwner == .hidden
        let targetRightInset: CGFloat = (snapshot.usesVerticalSideDock && !verticalSideDockView.isVisuallyHiddenForTesting)
            ? snapshot.contentRightInsetForVerticalDock
            : 0.0

        for (section, nav) in sectionNavControllers {
            let isPushed = nav.viewControllers.count > 1

            // GUARANTEE additionalSafeAreaInsets.left == 0 on every navigation controller & child in EVERY posture!
            if abs(nav.additionalSafeAreaInsets.left) > 0.01 {
                nav.additionalSafeAreaInsets.left = 0
            }
            if let rootVC = nav.viewControllers.first, abs(rootVC.additionalSafeAreaInsets.left) > 0.01 {
                rootVC.additionalSafeAreaInsets.left = 0
            }

            // Right clearance for MarcoVerticalSideDockView (0 on all non-vertical-dock postures or immersive player)
            if abs(nav.additionalSafeAreaInsets.right - targetRightInset) > 0.5 {
                nav.additionalSafeAreaInsets.right = targetRightInset
            }

            // Top floating Liquid Glass capsule clearance on non-Home root tabs (`.live`, `.library`, `.settings`)
            let targetTop: CGFloat
            if snapshot.usesTopGlassCapsuleNav
                && section != .home
                && !isPushed
                && dockHideReasons.isEmpty
            {
                targetTop = snapshot.isDuoBook ? 50.0 : 56.0
            } else {
                targetTop = 0.0
            }
            if abs(nav.additionalSafeAreaInsets.top - targetTop) > 0.5 {
                nav.additionalSafeAreaInsets.top = targetTop
            }

            // Bottom floating dock clearance on compactPhone / duoInnerPortrait non-Home root tabs
            let targetBottom: CGFloat
            if snapshot.usesBottomFloatingDock {
                if section == .home || isChromeGloballyHidden || isPushed {
                    targetBottom = 0.0
                } else {
                    targetBottom = neededCompactDockExtra
                }
            } else {
                targetBottom = 0.0
            }
            if abs(nav.additionalSafeAreaInsets.bottom - targetBottom) > 0.5 {
                nav.additionalSafeAreaInsets.bottom = targetBottom
            }
        }
    }

    private func applyChromeVisibility(for snapshot: MarcoPostureSnapshot, animated: Bool) {
        if snapshot.usesVerticalSideDock {
            if let dock = floatingDockView, !dock.isHidden || dock.alpha > 0.005 {
                dock.isHidden = true
                dock.alpha = 0
                dock.isUserInteractionEnabled = false
                lastAppliedDockHidden = true
            }
            if let topBar = padTopTabBarView, !topBar.isHidden {
                topBar.isHidden = true
                topBar.setHiddenForPushedContent(true, animated: false)
                lastAppliedTopBarHidden = true
            }

            // Keep right vertical dock visible on pushed secondary pages (VideoDetail, Search, Curated)
            // so `< 返回` / Favorite / Download / `...` stay reachable; hide ONLY for fullscreen immersive CinemaPlayer.
            verticalSideDockView.isHidden = false
            verticalSideDockView.applyPostureSnapshot(snapshot)
            let shouldHideVerticalDock = isFullscreenCinemaPlayerPresented() || !dockHideReasons.isEmpty
            if lastAppliedVerticalDockHidden != shouldHideVerticalDock
                || verticalSideDockView.isVisuallyHiddenForTesting != shouldHideVerticalDock
            {
                lastAppliedVerticalDockHidden = shouldHideVerticalDock
                verticalSideDockView.setHiddenForImmersiveContent(shouldHideVerticalDock, animated: animated)
            }
            refreshVerticalDockContext(for: currentActiveNavigationController())
            syncPostureAdditionalSafeAreaInsets(snapshot: snapshot)
            return
        }

        // Hide vertical side dock on non-vertical-dock postures
        if !verticalSideDockView.isHidden || !verticalSideDockView.isVisuallyHiddenForTesting {
            verticalSideDockView.isHidden = true
            verticalSideDockView.setHiddenForImmersiveContent(true, animated: false)
            lastAppliedVerticalDockHidden = true
        }

        if snapshot.usesBottomFloatingDock {
            applyCompactDockPresentation(animated: animated)
            if let topBar = padTopTabBarView, !topBar.isHidden {
                topBar.isHidden = true
                topBar.setHiddenForPushedContent(true, animated: false)
                lastAppliedTopBarHidden = true
            }
            syncPostureAdditionalSafeAreaInsets(snapshot: snapshot)
            return
        }

        // iPad Portrait / Landscape / Duo Book / Duo Tabletop: top floating capsule owns visibility
        if let dock = floatingDockView, !dock.isHidden || dock.alpha > 0.005 {
            dock.isHidden = true
            dock.alpha = 0
            dock.isUserInteractionEnabled = false
            lastAppliedDockHidden = true
        }

        guard let topBar = padTopTabBarView else {
            syncPostureAdditionalSafeAreaInsets(snapshot: snapshot)
            return
        }
        topBar.isHidden = false
        let activeNav = currentActiveNavigationController()
        let isPushedOrImmersive = activeNav.map { isPushedOrImmersiveContent(in: $0) } ?? false
        let shouldHideTopBar = !dockHideReasons.isEmpty || dockOwner == .hidden || isPushedOrImmersive
        if lastAppliedTopBarHidden != shouldHideTopBar || topBar.isVisuallyHiddenForTesting != shouldHideTopBar {
            lastAppliedTopBarHidden = shouldHideTopBar
            topBar.setHiddenForPushedContent(shouldHideTopBar, animated: animated)
        }
        syncPostureAdditionalSafeAreaInsets(snapshot: snapshot)
    }

    private func applyCompactDockPresentation(animated: Bool) {
        guard let dock = floatingDockView else { return }
        dock.isHidden = false
        let isHiddenNow = !dockHideReasons.isEmpty || dockOwner == .hidden

        let targetCollapse: CGFloat
        switch dockOwner {
        case .curated:
            targetCollapse = 1.0
        case .home:
            targetCollapse = homeDockCollapseProgress
        case .rootTab, .hidden:
            targetCollapse = 0.0
        }

        let collapseNeedsUpdate = (lastAppliedDockCollapseTarget == nil)
            || abs((lastAppliedDockCollapseTarget ?? -1) - targetCollapse) > 0.002
            || abs(dock.collapseProgress - targetCollapse) > 0.002
        if collapseNeedsUpdate {
            lastAppliedDockCollapseTarget = targetCollapse
            dock.settleCollapseProgress(targetCollapse, animated: animated)
        }

        let expectedAlpha: CGFloat = isHiddenNow ? 0.0 : 1.0
        let visibilityAlreadyMatches = (lastAppliedDockHidden == isHiddenNow)
            && abs(dock.alpha - expectedAlpha) < 0.005
            && dock.isUserInteractionEnabled == !isHiddenNow
        if visibilityAlreadyMatches {
            return
        }
        lastAppliedDockHidden = isHiddenNow

        let applyVisibility = {
            dock.alpha = expectedAlpha
            dock.transform = isHiddenNow ? CGAffineTransform(translationX: 0, y: 28) : .identity
            dock.isUserInteractionEnabled = !isHiddenNow
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.15,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: applyVisibility
            )
        } else {
            applyVisibility()
        }
    }

    /// Invoked explicitly from the collapsed Logo bubble menu's "回到顶部" item (never on bare tap).
    private func handleLogoMenuScrollToTop() {
        homeDockCollapseProgress = 0
        floatingDockView?.settleCollapseProgress(0, animated: true)
        if let nav = currentActiveNavigationController() {
            if let home = nav.topViewController as? HomeViewController {
                home.scrollToTop(animated: true)
            } else if let scrollView = findPrimaryScrollView(in: nav.topViewController?.view) {
                let topY = -scrollView.adjustedContentInset.top
                scrollView.setContentOffset(CGPoint(x: 0, y: topY), animated: true)
            }
        }
    }

    private func findPrimaryScrollView(in view: UIView?) -> UIScrollView? {
        guard let root = view else { return nil }
        if let sv = root as? UIScrollView { return sv }
        for sub in root.subviews {
            if let found = findPrimaryScrollView(in: sub) { return found }
        }
        return nil
    }

    // MARK: - Dock Long-Press Menu Action Router

    private func handleDockMenuAction(_ action: MarcoDockMenuAction) {
        MarcoHaptics.selection()
        let store = AppStateStore.shared

        switch action {
        case .refreshHome:
            selectSection(.home)
            homeNavigationController()?.popToRootViewController(animated: false)
            (cachedControllers[.home] as? HomeViewController)?.refreshHomeContent()

        case .switchSource:
            selectSection(.home)
            homeNavigationController()?.popToRootViewController(animated: false)
            (cachedControllers[.home] as? HomeViewController)?.presentSitePicker()

        case .switchDepot:
            selectSection(.home)
            homeNavigationController()?.popToRootViewController(animated: false)
            (cachedControllers[.home] as? HomeViewController)?.presentMultiDepotPicker()

        case .scrollToTop:
            selectSection(.home)
            homeNavigationController()?.popToRootViewController(animated: false)
            (cachedControllers[.home] as? HomeViewController)?.scrollToTop(animated: true)

        case .importLive:
            selectSection(.live)
            if let liveVC = cachedControllers[.live] as? LiveTvViewController {
                liveVC.loadViewIfNeeded()
                liveVC.presentImportLiveSource()
            }

        case .manageLive:
            selectSection(.live)
            if let liveVC = cachedControllers[.live] as? LiveTvViewController {
                liveVC.loadViewIfNeeded()
                liveVC.presentManageLiveSources()
            }

        case .refreshLive:
            selectSection(.live)
            if let liveVC = cachedControllers[.live] as? LiveTvViewController {
                liveVC.loadViewIfNeeded()
                liveVC.refreshActiveLivePlaylist()
            }

        case .toggleHideUnreachable:
            selectSection(.live)
            if let liveVC = cachedControllers[.live] as? LiveTvViewController {
                liveVC.loadViewIfNeeded()
                liveVC.toggleHideUnreachable()
            }

        case .libraryFavorites:
            selectSection(.library)
            if let libVC = cachedControllers[.library] as? LibraryViewController {
                libVC.loadViewIfNeeded()
                libVC.selectSegment(0)
            }

        case .libraryHistory:
            selectSection(.library)
            if let libVC = cachedControllers[.library] as? LibraryViewController {
                libVC.loadViewIfNeeded()
                libVC.selectSegment(1)
            }

        case .libraryDownloads:
            selectSection(.library)
            if let libVC = cachedControllers[.library] as? LibraryViewController {
                libVC.loadViewIfNeeded()
                libVC.selectSegment(2)
            }

        case .libraryPersonal:
            selectSection(.library)
            if let libVC = cachedControllers[.library] as? LibraryViewController {
                libVC.loadViewIfNeeded()
                libVC.selectSegment(3)
            }

        case .libraryAdd:
            selectSection(.library)
            if let libVC = cachedControllers[.library] as? LibraryViewController {
                libVC.loadViewIfNeeded()
                libVC.presentAddResourceLibrary()
            }

        case .openConfigCenter:
            ConfigCenterViewController.presentSheet(from: self, store: store)

        case .settingsSources:
            openSettingsCategory(.sources)

        case .settingsNetdisk:
            openSettingsCategory(.netdisk)

        case .settingsCloudSync:
            openSettingsCategory(.cloudSync)

        case .settingsAiLab:
            openSettingsCategory(.aiLab)

        case .searchAggregate:
            openSearch(withQuery: nil)

        case .searchSwitchSource:
            selectSection(.home)
            if let homeVC = cachedControllers[.home] as? HomeViewController {
                homeVC.loadViewIfNeeded()
                homeVC.presentSitePicker()
            }

        case .searchClearHistory:
            store.storage.clearSearchHistory(isPrivateSpace: store.isPrivacySpaceUnlocked)
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        }
    }

    private func openSettingsCategory(_ category: SettingsCategory) {
        let snapshot = resolveCurrentPostureSnapshot()
        if snapshot.usesTopGlassCapsuleNav || snapshot.isDuoInnerLandscape {
            presentPadSettingsFormSheet(initialCategory: category, animated: true)
            return
        }
        selectSection(.settings)
        if let settingsVC = cachedControllers[.settings] as? SettingsSplitViewController {
            settingsVC.loadViewIfNeeded()
            settingsVC.openCategory(category)
        }
    }

    // MARK: - UINavigationControllerDelegate

    public func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        if #available(iOS 18.0, *) {
            if toVC is DynamicIslandSplitStageTransitionable {
                toVC.preferredTransition = nil
            }
            if fromVC is DynamicIslandSplitStageTransitionable {
                fromVC.preferredTransition = nil
            }
        }
        if operation == .push, toVC is DynamicIslandSplitStageTransitionable {
            return DynamicIslandSplitDetailTransitionAnimator(operation: .push)
        }
        if operation == .pop, fromVC is DynamicIslandSplitStageTransitionable {
            let popState = navigationController.interactivePopGestureRecognizer?.state
            if popState != .began && popState != .changed {
                return DynamicIslandSplitDetailTransitionAnimator(operation: .pop)
            }
        }
        return MarcoZoomTransitionHelper.animationController(
            for: navigationController,
            operation: operation,
            from: fromVC,
            to: toVC
        )
    }

    public func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        if #available(iOS 18.0, *), viewController is DynamicIslandSplitStageTransitionable {
            viewController.preferredTransition = nil
        }
        // Localize system back button across all pushed screens (never show English "< Back").
        viewController.navigationItem.backButtonTitle = "返回"
        viewController.navigationItem.backButtonDisplayMode = .minimal

        let isRootTabPage = (viewController === navigationController.viewControllers.first)
            && (
                (viewController is LiveTvViewController)
                || (viewController is LibraryViewController)
                || (viewController is SettingsSplitViewController)
            )

        let shouldHideNavBar = (viewController is HomeViewController)
            || (viewController is CuratedPosterWallViewController)
            || (viewController is StudioRibbonHelixViewController)
            || (viewController is VideoDetailViewController)
            || (viewController is SplitMiniPlayerViewController)
            || (viewController is DynamicIslandSplitStageTransitionable)
            || isRootTabPage
        navigationController.setNavigationBarHidden(shouldHideNavBar, animated: animated)
        if !shouldHideNavBar {
            navigationController.navigationBar.prefersLargeTitles = false
        }

        if navigationController === currentActiveNavigationController() {
            if viewController is CuratedPosterWallViewController {
                dockOwner = .curated
            } else if (viewController is StudioRibbonHelixViewController)
                || (viewController is VideoDetailViewController)
                || (viewController is SplitMiniPlayerViewController)
                || (viewController is DynamicIslandSplitStageTransitionable)
                || navigationController.viewControllers.count > 1
                || (viewController is SearchViewController)
            {
                dockOwner = .hidden
            } else if navigationController === sectionNavControllers[.home] {
                dockOwner = .home
            } else {
                dockOwner = .rootTab
            }
            let snapshot = resolveCurrentPostureSnapshot()
            applyChromeVisibility(for: snapshot, animated: animated)
            refreshVerticalDockContext(for: navigationController, topViewController: viewController)
        }
    }

    public func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        navigationController.interactivePopGestureRecognizer?.isEnabled = navigationController.viewControllers.count > 1
        if navigationController === currentActiveNavigationController() {
            reconcileNavigationChrome(for: navigationController, animated: animated)
            refreshVerticalDockContext(for: navigationController, topViewController: viewController)
        }
        if viewController is HomeViewController {
            activeSection = .home
            padTopTabBarView?.setSelectedSection(.home, animated: false)
            verticalSideDockView.setSelectedSection(.home, animated: false)
        } else if viewController is CuratedPosterWallViewController
            || viewController is StudioRibbonHelixViewController
        {
            activeSection = .discover
        }
    }

    // MARK: - Styled Navigation & Section Factory

    private func makeStyledNavigationController(
        root: UIViewController,
        prefersLargeTitles: Bool
    ) -> UINavigationController {
        root.navigationItem.backButtonTitle = "返回"
        root.navigationItem.backButtonDisplayMode = .minimal

        let nav = UINavigationController(rootViewController: root)
        nav.navigationBar.prefersLargeTitles = prefersLargeTitles
        nav.navigationBar.tintColor = MarcoColors.accentTint

        let popDelegate = MarcoInteractivePopDelegate(navigationController: nav)
        objc_setAssociatedObject(
            nav,
            &marcoInteractivePopDelegateKey,
            popDelegate,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        nav.interactivePopGestureRecognizer?.delegate = popDelegate
        nav.interactivePopGestureRecognizer?.isEnabled = true

        let standard = UINavigationBarAppearance()
        standard.configureWithDefaultBackground()
        standard.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        standard.titleTextAttributes = [.foregroundColor: MarcoColors.primaryText]
        standard.largeTitleTextAttributes = [.foregroundColor: MarcoColors.primaryText]
        standard.shadowColor = MarcoColors.separator

        let scrollEdge = UINavigationBarAppearance()
        scrollEdge.configureWithTransparentBackground()
        scrollEdge.titleTextAttributes = [.foregroundColor: MarcoColors.primaryText]
        scrollEdge.largeTitleTextAttributes = [.foregroundColor: MarcoColors.primaryText]

        nav.navigationBar.standardAppearance = standard
        nav.navigationBar.compactAppearance = standard
        nav.navigationBar.scrollEdgeAppearance = scrollEdge
        return nav
    }

    private func rootPageForSection(_ section: AppSection) -> UIViewController {
        if let cached = cachedControllers[section] {
            return cached
        }
        let store = AppStateStore.shared
        let page: UIViewController
        switch section {
        case .home:
            let home = HomeViewController(store: store)
            home.onRequestSearch = { [weak self] in self?.openSearch(withQuery: nil) }
            home.onRequestOpenSettings = { [weak self] in self?.selectSection(.settings) }
            home.onRequestOpenCurated = { [weak self] in self?.pushCuratedPosterWall() }
            page = home
        case .discover:
            let discover = CuratedPosterWallViewController(store: store)
            discover.onRequestSearch = { [weak self] keyword in
                self?.openSearch(withQuery: keyword)
            }
            page = discover
        case .search:
            page = SearchViewController(store: store, initialQuery: nil)
        case .live:
            page = LiveTvViewController(store: store)
        case .library:
            page = LibraryViewController(store: store)
        case .settings:
            page = SettingsSplitViewController(store: store)
        }
        cachedControllers[section] = page
        return page
    }

    private func homeNavigationController() -> UINavigationController? {
        sectionNavControllers[.home]
    }

    public func currentActiveNavigationController() -> UINavigationController? {
        if let selected = rootTabBarController?.selectedViewController as? UINavigationController {
            return selected
        }
        return sectionNavControllers[activeSection] ?? sectionNavControllers[.home]
    }
}
