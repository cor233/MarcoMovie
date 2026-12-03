// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Apple HIG iPhone Duo Right-Edge Vertical Liquid Glass Control Bar

import MarcoIOSCore
import UIKit

// MARK: - Contextual Action Handler Protocol

/// Implemented by content view controllers (e.g., Video Detail) to surface page-scoped
/// actions (favorite, download, overflow menu items) inside the top action capsule of
/// `MarcoVerticalSideDockView` on iPhone Duo outer cover & inner landscape postures.
@MainActor
public protocol MarcoVerticalDockContextActionHandler: AnyObject {
    var verticalDockSupportsFavorite: Bool { get }
    var verticalDockIsFavorited: Bool { get }
    var verticalDockSupportsDownload: Bool { get }
    func verticalDockDidTapFavorite()
    func verticalDockDidTapDownload()
    func verticalDockOverflowMenuActions() -> [UIAction]
}

public extension MarcoVerticalDockContextActionHandler {
    var verticalDockSupportsFavorite: Bool { false }
    var verticalDockIsFavorited: Bool { false }
    var verticalDockSupportsDownload: Bool { false }
    func verticalDockDidTapFavorite() {}
    func verticalDockDidTapDownload() {}
    func verticalDockOverflowMenuActions() -> [UIAction] { [] }
}

// MARK: - Vertical Liquid Glass Side Dock View

/// Apple HIG right-edge vertical Liquid Glass control bar (`56pt` compact width) for
/// iPhone Duo `.duoOuterCompact` (outer cover screen) and `.duoInnerLandscape` (unfolded inner landscape).
///
/// Built on `MarcoGlassContainerView(spacing: 10.0)` hosting two sibling vertical
/// `MarcoGlassSurfaceView(style: .chrome, cornerRadius: 26)` capsules:
/// 1. `topActionsSurface`: compact top contextual & overflow action pill strictly clearing
///    the top-right front camera / Dynamic Island reserved region.
/// 2. `navCapsuleSurface`: lower-middle thumb-zone 4-tab vertical navigation pill with a
///    Y-axis spring-animated Liquid Glass selection highlight capsule.
public final class MarcoVerticalSideDockView: UIView, UIPointerInteractionDelegate {
    public static let dockWidth: CGFloat = 56.0
    public static let trailingEdgeMargin: CGFloat = 10.0

    private static let buttonSize: CGFloat = 40.0
    private static let capsuleCornerRadius: CGFloat = 26.0
    private static let minimumCapsuleSpacing: CGFloat = 10.0

    private struct TabSpec {
        let section: AppSection
        let title: String
        let symbolName: String
        let accessibilityIdentifier: String
    }

    private static let tabSpecs: [TabSpec] = [
        TabSpec(
            section: .home,
            title: "主页",
            symbolName: "house.fill",
            accessibilityIdentifier: "marco.vertical_dock.tab.home"
        ),
        TabSpec(
            section: .live,
            title: "直播",
            symbolName: "tv.fill",
            accessibilityIdentifier: "marco.vertical_dock.tab.live"
        ),
        TabSpec(
            section: .library,
            title: "我的",
            symbolName: "rectangle.stack.fill",
            accessibilityIdentifier: "marco.vertical_dock.tab.library"
        ),
        TabSpec(
            section: .settings,
            title: "设置",
            symbolName: "gearshape.fill",
            accessibilityIdentifier: "marco.vertical_dock.tab.settings"
        ),
    ]

    private static let indicatorFillColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 0.14),
        dark: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 0.18)
    )

    private static let indicatorBorderColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 0.20),
        dark: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 0.20)
    )

    private static let activeForegroundColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 1.0),
        dark: UIColor.white
    )

    private static let favoritedForegroundColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.890, green: 0.180, blue: 0.280, alpha: 1.0),
        dark: UIColor(red: 1.000, green: 0.340, blue: 0.420, alpha: 1.0)
    )

    // MARK: - Public Callbacks

    public var onSelectSection: ((AppSection) -> Void)?
    public var onTapBack: (() -> Void)?
    public var onTapSearch: (() -> Void)?
    public var onTapFavorite: (() -> Void)?
    public var onTapDownload: (() -> Void)?

    // MARK: - Public State

    public private(set) var selectedSection: AppSection = .home

    public var showsBackButton: Bool = false {
        didSet {
            guard showsBackButton != oldValue else { return }
            updateTopActionVisibility()
        }
    }

    public var showsSearchButton: Bool = true {
        didSet {
            guard showsSearchButton != oldValue else { return }
            updateTopActionVisibility()
        }
    }

    public var showsFavoriteButton: Bool = false {
        didSet {
            guard showsFavoriteButton != oldValue else { return }
            updateTopActionVisibility()
        }
    }

    public var isFavorited: Bool = false {
        didSet {
            guard isFavorited != oldValue else { return }
            configureFavoriteButton()
        }
    }

    public var showsDownloadButton: Bool = false {
        didSet {
            guard showsDownloadButton != oldValue else { return }
            updateTopActionVisibility()
        }
    }

    public var overflowMenuActions: [UIAction] = [] {
        didSet {
            rebuildOverflowMenu()
        }
    }

    // MARK: - Testing Hooks

    public var selectedSectionForTesting: AppSection {
        selectedSection
    }

    public var isVisuallyHiddenForTesting: Bool {
        isHiddenForImmersiveContent || isHidden || alpha < 0.05
    }

    public var tabButtonsForTesting: [AppSection: UIButton] {
        tabButtons
    }

    public var topActionSurfaceFrameInSelfForTesting: CGRect {
        topActionsSurface.convert(topActionsSurface.bounds, to: self)
    }

    public var navCapsuleSurfaceFrameInSelfForTesting: CGRect {
        navCapsuleSurface.convert(navCapsuleSurface.bounds, to: self)
    }

    public var backButtonForTesting: UIButton { backButton }
    public var searchButtonForTesting: UIButton { searchButton }
    public var favoriteButtonForTesting: UIButton { favoriteButton }
    public var downloadButtonForTesting: UIButton { downloadButton }
    public var moreButtonForTesting: UIButton { moreButton }

    public var selectionIndicatorFrameForTesting: CGRect {
        selectionIndicatorView.frame
    }

    // MARK: - Subviews & Constraints

    private let glassContainerView = MarcoGlassContainerView(spacing: 10.0)
    private let topActionsSurface = MarcoGlassSurfaceView(
        style: .chrome,
        cornerRadius: 26.0,
        isInteractive: true
    )
    private let navCapsuleSurface = MarcoGlassSurfaceView(
        style: .chrome,
        cornerRadius: 26.0,
        isInteractive: true
    )

    private let topActionsStackView = UIStackView()
    private let backButton = UIButton(type: .custom)
    private let searchButton = UIButton(type: .custom)
    private let favoriteButton = UIButton(type: .custom)
    private let downloadButton = UIButton(type: .custom)
    private let moreButton = UIButton(type: .custom)

    private let selectionIndicatorView = UIView()
    private let navStackView = UIStackView()
    private var tabButtons: [AppSection: UIButton] = [:]

    private var topClearanceConstraint: NSLayoutConstraint?
    private var navBottomLimitConstraint: NSLayoutConstraint?
    private var navThumbZoneBottomConstraint: NSLayoutConstraint?

    private weak var contextHandler: MarcoVerticalDockContextActionHandler?
    private var lastPostureSnapshot: MarcoPostureSnapshot?
    private var isHiddenForImmersiveContent: Bool = false
    private var isAnimatingSelectionIndicator: Bool = false
    private var selectionAnimator: UIViewPropertyAnimator?
    private var visibilityAnimator: UIViewPropertyAnimator?

    // MARK: - Initialization

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setupHierarchy() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        accessibilityIdentifier = "marco.vertical_dock.container"
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        glassContainerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassContainerView)
        NSLayoutConstraint.activate([
            glassContainerView.topAnchor.constraint(equalTo: topAnchor),
            glassContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // Mount both vertical Liquid Glass capsules as direct siblings for iOS 26 optical merging.
        topActionsSurface.translatesAutoresizingMaskIntoConstraints = false
        topActionsSurface.cornerRadius = Self.capsuleCornerRadius
        topActionsSurface.accessibilityIdentifier = "marco.vertical_dock.top_actions_surface"

        navCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        navCapsuleSurface.cornerRadius = Self.capsuleCornerRadius
        navCapsuleSurface.accessibilityIdentifier = "marco.vertical_dock.nav_capsule_surface"

        glassContainerView.contentView.addSubview(topActionsSurface)
        glassContainerView.contentView.addSubview(navCapsuleSurface)

        // 1. Top Contextual Actions Capsule
        topActionsStackView.translatesAutoresizingMaskIntoConstraints = false
        topActionsStackView.axis = .vertical
        topActionsStackView.alignment = .center
        topActionsStackView.distribution = .equalSpacing
        topActionsStackView.spacing = 4.0
        topActionsSurface.contentView.addSubview(topActionsStackView)

        configureActionButton(
            backButton,
            accessibilityIdentifier: "marco.vertical_dock.back",
            accessibilityLabel: "返回",
            action: #selector(handleBackTap)
        )
        configureActionButton(
            searchButton,
            accessibilityIdentifier: "marco.vertical_dock.search",
            accessibilityLabel: "搜索",
            action: #selector(handleSearchTap)
        )
        configureActionButton(
            favoriteButton,
            accessibilityIdentifier: "marco.vertical_dock.favorite",
            accessibilityLabel: "收藏",
            action: #selector(handleFavoriteTap)
        )
        configureActionButton(
            downloadButton,
            accessibilityIdentifier: "marco.vertical_dock.download",
            accessibilityLabel: "缓存下载",
            action: #selector(handleDownloadTap)
        )
        configureOverflowButton()

        for button in [backButton, searchButton, favoriteButton, downloadButton, moreButton] {
            topActionsStackView.addArrangedSubview(button)
        }

        // 2. Lower-Middle Thumb-Zone Main Navigation Capsule
        selectionIndicatorView.isUserInteractionEnabled = false
        selectionIndicatorView.backgroundColor = Self.indicatorFillColor
        selectionIndicatorView.layer.cornerCurve = .continuous
        selectionIndicatorView.clipsToBounds = true
        navCapsuleSurface.contentView.addSubview(selectionIndicatorView)

        navStackView.translatesAutoresizingMaskIntoConstraints = false
        navStackView.axis = .vertical
        navStackView.alignment = .center
        navStackView.distribution = .equalSpacing
        navStackView.spacing = 4.0
        navCapsuleSurface.contentView.addSubview(navStackView)

        for spec in Self.tabSpecs {
            let button = UIButton(type: .custom)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tag = spec.section.rawValue
            button.accessibilityIdentifier = spec.accessibilityIdentifier
            button.accessibilityLabel = spec.title
            button.adjustsImageWhenHighlighted = false
            button.addTarget(self, action: #selector(handleTabTap(_:)), for: .touchUpInside)
            button.addInteraction(UIPointerInteraction(delegate: self))
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: Self.buttonSize),
                button.heightAnchor.constraint(equalToConstant: Self.buttonSize),
            ])
            tabButtons[spec.section] = button
            navStackView.addArrangedSubview(button)
        }

        let topClearance = topActionsSurface.topAnchor.constraint(
            equalTo: glassContainerView.contentView.topAnchor,
            constant: 52.0
        )
        let navBottomLimit = navCapsuleSurface.bottomAnchor.constraint(
            lessThanOrEqualTo: glassContainerView.contentView.bottomAnchor,
            constant: -18.0
        )
        let navThumbBottom = navCapsuleSurface.bottomAnchor.constraint(
            equalTo: glassContainerView.contentView.bottomAnchor,
            constant: -36.0
        )
        navThumbBottom.priority = .defaultHigh

        topClearanceConstraint = topClearance
        navBottomLimitConstraint = navBottomLimit
        navThumbZoneBottomConstraint = navThumbBottom

        NSLayoutConstraint.activate([
            topClearance,
            topActionsSurface.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            topActionsSurface.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),

            topActionsStackView.topAnchor.constraint(
                equalTo: topActionsSurface.contentView.topAnchor,
                constant: 6.0
            ),
            topActionsStackView.bottomAnchor.constraint(
                equalTo: topActionsSurface.contentView.bottomAnchor,
                constant: -6.0
            ),
            topActionsStackView.leadingAnchor.constraint(
                equalTo: topActionsSurface.contentView.leadingAnchor,
                constant: 6.0
            ),
            topActionsStackView.trailingAnchor.constraint(
                equalTo: topActionsSurface.contentView.trailingAnchor,
                constant: -6.0
            ),

            navCapsuleSurface.topAnchor.constraint(
                greaterThanOrEqualTo: topActionsSurface.bottomAnchor,
                constant: Self.minimumCapsuleSpacing
            ),
            navCapsuleSurface.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            navCapsuleSurface.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),
            navBottomLimit,
            navThumbBottom,

            navStackView.topAnchor.constraint(
                equalTo: navCapsuleSurface.contentView.topAnchor,
                constant: 6.0
            ),
            navStackView.bottomAnchor.constraint(
                equalTo: navCapsuleSurface.contentView.bottomAnchor,
                constant: -6.0
            ),
            navStackView.leadingAnchor.constraint(
                equalTo: navCapsuleSurface.contentView.leadingAnchor,
                constant: 6.0
            ),
            navStackView.trailingAnchor.constraint(
                equalTo: navCapsuleSurface.contentView.trailingAnchor,
                constant: -6.0
            ),
        ])

        updateTopActionVisibility()
        refreshAllButtonStyles()
        rebuildOverflowMenu()
        refreshIndicatorBorder()
    }

    private func configureActionButton(
        _ button: UIButton,
        accessibilityIdentifier: String,
        accessibilityLabel: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = accessibilityIdentifier
        button.accessibilityLabel = accessibilityLabel
        button.adjustsImageWhenHighlighted = false
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addInteraction(UIPointerInteraction(delegate: self))
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            button.heightAnchor.constraint(equalToConstant: Self.buttonSize),
        ])
    }

    private func configureOverflowButton() {
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.accessibilityIdentifier = "marco.vertical_dock.more"
        moreButton.accessibilityLabel = "更多操作"
        moreButton.adjustsImageWhenHighlighted = false
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.addInteraction(UIPointerInteraction(delegate: self))
        NSLayoutConstraint.activate([
            moreButton.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            moreButton.heightAnchor.constraint(equalToConstant: Self.buttonSize),
        ])
    }

    // MARK: - Public API

    /// Updates top and bottom clearance constraints so the top action capsule starts strictly
    /// below `max(snapshot.topRightCameraReservedRect.maxY, safeAreaInsets.top) + 8.0`,
    /// guaranteeing zero overlap with the top-right front camera or Dynamic Island.
    public func applyPostureSnapshot(_ snapshot: MarcoPostureSnapshot) {
        lastPostureSnapshot = snapshot
        recomputeVerticalClearance()
    }

    /// Updates the active main section and smoothly springs the vertical highlight capsule along Y.
    public func setSelectedSection(_ section: AppSection, animated: Bool) {
        selectedSection = section
        refreshTabButtonStyles()
        updateSelectionIndicator(animated: animated)
    }

    /// Syncs top action capsule state from a content controller's `MarcoVerticalDockContextActionHandler`.
    public func configureContext(
        showsBackButton: Bool,
        handler: MarcoVerticalDockContextActionHandler?
    ) {
        contextHandler = handler
        let supportsFavorite = handler?.verticalDockSupportsFavorite ?? false
        let favorited = handler?.verticalDockIsFavorited ?? false
        let supportsDownload = handler?.verticalDockSupportsDownload ?? false
        let actions = handler?.verticalDockOverflowMenuActions() ?? []

        self.showsBackButton = showsBackButton
        self.showsFavoriteButton = supportsFavorite
        self.isFavorited = favorited
        self.showsDownloadButton = supportsDownload
        self.showsSearchButton = !supportsFavorite && !supportsDownload
        self.overflowMenuActions = actions
        updateTopActionVisibility()
    }

    /// Dynamically populates the `UIMenu` attached to the `ellipsis` overflow button.
    public func setOverflowMenuActions(_ actions: [UIAction]) {
        overflowMenuActions = actions
    }

    /// Smoothly hides or restores the vertical dock (sliding off the right edge + fading alpha to 0)
    /// when immersive fullscreen playback or modal sheets take over.
    public func setHiddenForImmersiveContent(_ hidden: Bool, animated: Bool) {
        visibilityAnimator?.stopAnimation(true)
        visibilityAnimator = nil

        isHiddenForImmersiveContent = hidden
        isUserInteractionEnabled = !hidden
        accessibilityElementsHidden = hidden

        let travelX = Self.dockWidth + Self.trailingEdgeMargin + 24.0
        let targetTransform: CGAffineTransform = hidden
            ? CGAffineTransform(translationX: travelX, y: 0.0)
            : .identity
        let targetAlpha: CGFloat = hidden ? 0.0 : 1.0

        if animated && !UIAccessibility.isReduceMotionEnabled {
            let animator = UIViewPropertyAnimator(
                duration: hidden ? 0.24 : 0.30,
                dampingRatio: 0.86
            ) { [weak self] in
                guard let self else { return }
                self.transform = targetTransform
                self.alpha = targetAlpha
            }
            visibilityAnimator = animator
            animator.startAnimation()
        } else {
            transform = targetTransform
            alpha = targetAlpha
        }
    }

    // MARK: - Layout, Safe Areas & Pass-Through Hit Testing

    public override var intrinsicContentSize: CGSize {
        CGSize(width: Self.dockWidth, height: UIView.noIntrinsicMetric)
    }

    public override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        recomputeVerticalClearance()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        recomputeVerticalClearance()
        if !isAnimatingSelectionIndicator {
            applySelectionIndicatorFrameImmediately()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            refreshIndicatorBorder()
            recomputeVerticalClearance()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshAllButtonStyles()
            refreshIndicatorBorder()
        }
    }

    /// Transparent empty gaps outside `topActionsSurface` and `navCapsuleSurface` pass touches
    /// directly through to full-bleed posters and content underneath.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, !isHiddenForImmersiveContent, alpha > 0.01, isUserInteractionEnabled else {
            return nil
        }
        guard let hit = super.hitTest(point, with: event) else {
            return nil
        }
        if hit === self || hit === glassContainerView || hit === glassContainerView.contentView {
            return nil
        }
        return hit
    }

    // MARK: - Actions

    @objc private func handleTabTap(_ sender: UIButton) {
        guard let section = AppSection(rawValue: sender.tag) else { return }
        MarcoHaptics.selection()
        setSelectedSection(section, animated: true)
        onSelectSection?(section)
    }

    @objc private func handleBackTap() {
        MarcoHaptics.selection()
        onTapBack?()
    }

    @objc private func handleSearchTap() {
        MarcoHaptics.selection()
        onTapSearch?()
    }

    @objc private func handleFavoriteTap() {
        MarcoHaptics.selection()
        if let onTapFavorite {
            onTapFavorite()
        } else {
            contextHandler?.verticalDockDidTapFavorite()
        }
    }

    @objc private func handleDownloadTap() {
        MarcoHaptics.selection()
        if let onTapDownload {
            onTapDownload()
        } else {
            contextHandler?.verticalDockDidTapDownload()
        }
    }

    // MARK: - Clearance & Visibility

    private func recomputeVerticalClearance() {
        let cameraMaxY = lastPostureSnapshot?.topRightCameraReservedRect.maxY ?? 0.0
        let requiredWindowTopY = max(cameraMaxY, safeAreaInsets.top) + 8.0
        // If mounted starting below y == 0 (e.g. framed directly at verticalSideDockRect),
        // avoid double-offsetting while still preserving >= 8pt clearance.
        let originOffsetY = (superview != nil && frame.minY > 0.5) ? frame.minY : 0.0
        let localTopClearance = max(8.0, requiredWindowTopY - originOffsetY)

        if let topConstraint = topClearanceConstraint,
           abs(topConstraint.constant - localTopClearance) > 0.5 {
            topConstraint.constant = localTopClearance
        }

        let minBottomClearance = max(safeAreaInsets.bottom, 16.0) + 8.0
        let preferredThumbBottom = max(safeAreaInsets.bottom, 18.0) + 28.0
        if let bottomLimit = navBottomLimitConstraint,
           abs(bottomLimit.constant - (-minBottomClearance)) > 0.5 {
            bottomLimit.constant = -minBottomClearance
        }
        if let thumbBottom = navThumbZoneBottomConstraint,
           abs(thumbBottom.constant - (-preferredThumbBottom)) > 0.5 {
            thumbBottom.constant = -preferredThumbBottom
        }
    }

    private func updateTopActionVisibility() {
        let contextualActive = showsFavoriteButton || showsDownloadButton
        let hideBack = !showsBackButton
        let hideSearch = !showsSearchButton || contextualActive
        let hideFavorite = !showsFavoriteButton
        let hideDownload = !showsDownloadButton
        var changed = false
        if backButton.isHidden != hideBack {
            backButton.isHidden = hideBack
            changed = true
        }
        if searchButton.isHidden != hideSearch {
            searchButton.isHidden = hideSearch
            changed = true
        }
        if favoriteButton.isHidden != hideFavorite {
            favoriteButton.isHidden = hideFavorite
            changed = true
        }
        if downloadButton.isHidden != hideDownload {
            downloadButton.isHidden = hideDownload
            changed = true
        }
        if moreButton.isHidden {
            moreButton.isHidden = false
            changed = true
        }
        if changed {
            setNeedsLayout()
        }
    }

    private func rebuildOverflowMenu() {
        if !overflowMenuActions.isEmpty {
            moreButton.menu = UIMenu(title: "", children: overflowMenuActions)
            return
        }
        let fallbackActions: [UIAction] = [
            UIAction(
                title: "搜索影视",
                image: MarcoSymbols.image("magnifyingglass", pointSize: 15.0, weight: .medium)
            ) { [weak self] _ in
                self?.onTapSearch?()
            },
            UIAction(
                title: "应用设置",
                image: MarcoSymbols.image("gearshape.fill", pointSize: 15.0, weight: .medium)
            ) { [weak self] _ in
                self?.onSelectSection?(.settings)
            },
        ]
        moreButton.menu = UIMenu(title: "", children: fallbackActions)
    }

    // MARK: - Styling (iOS 14–26 Safe)

    private func refreshAllButtonStyles() {
        applyIconStyle(to: backButton, symbolName: "chevron.left", pointSize: 17.0, weight: .semibold, foreground: MarcoColors.primaryText)
        applyIconStyle(to: searchButton, symbolName: "magnifyingglass", pointSize: 16.5, weight: .semibold, foreground: MarcoColors.primaryText)
        configureFavoriteButton()
        applyIconStyle(to: downloadButton, symbolName: "arrow.down.circle", pointSize: 17.0, weight: .medium, foreground: MarcoColors.primaryText)
        applyIconStyle(to: moreButton, symbolName: "ellipsis", pointSize: 16.5, weight: .semibold, foreground: MarcoColors.primaryText)
        refreshTabButtonStyles()
    }

    private func configureFavoriteButton() {
        let symbolName = isFavorited ? "heart.fill" : "heart"
        let foreground = isFavorited ? Self.favoritedForegroundColor : MarcoColors.primaryText
        favoriteButton.isSelected = isFavorited
        favoriteButton.accessibilityLabel = isFavorited ? "取消收藏" : "收藏"
        favoriteButton.accessibilityTraits = isFavorited ? [.button, .selected] : [.button]
        applyIconStyle(
            to: favoriteButton,
            symbolName: symbolName,
            pointSize: 17.0,
            weight: isFavorited ? .semibold : .medium,
            foreground: foreground
        )
    }

    private func refreshTabButtonStyles() {
        let highlighted = effectiveHighlightedTabSection()
        for spec in Self.tabSpecs {
            guard let button = tabButtons[spec.section] else { continue }
            let isSelected = (spec.section == highlighted)
            let foreground = isSelected ? Self.activeForegroundColor : MarcoColors.secondaryText
            button.isSelected = isSelected
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            applyIconStyle(
                to: button,
                symbolName: spec.symbolName,
                pointSize: 17.0,
                weight: isSelected ? .semibold : .medium,
                foreground: foreground
            )
        }
    }

    private func applyIconStyle(
        to button: UIButton,
        symbolName: String,
        pointSize: CGFloat,
        weight: UIImage.SymbolWeight,
        foreground: UIColor
    ) {
        let symbol = MarcoSymbols.image(symbolName, pointSize: pointSize, weight: weight)
        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            cfg.image = symbol
            cfg.baseForegroundColor = foreground
            cfg.contentInsets = .zero
            button.configuration = cfg
        } else {
            button.setTitle(nil, for: .normal)
            button.tintColor = foreground
            button.setImage(symbol?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.contentEdgeInsets = .zero
            button.imageEdgeInsets = .zero
            button.titleEdgeInsets = .zero
        }
    }

    private func refreshIndicatorBorder() {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        selectionIndicatorView.layer.borderWidth = 1.0 / max(scale, 1.0)
        selectionIndicatorView.layer.borderColor = Self.indicatorBorderColor
            .resolvedColor(with: traitCollection)
            .cgColor
    }

    // MARK: - Vertical Selection Indicator Geometry

    private func effectiveHighlightedTabSection() -> AppSection? {
        switch selectedSection {
        case .home, .discover:
            return .home
        case .live, .library, .settings:
            return selectedSection
        case .search:
            return nil
        }
    }

    private func targetIndicatorFrame() -> (frame: CGRect, alpha: CGFloat) {
        guard let highlighted = effectiveHighlightedTabSection(),
              let button = tabButtons[highlighted] else {
            return (selectionIndicatorView.frame, 0.0)
        }
        let frame = button.convert(button.bounds, to: navCapsuleSurface.contentView)
        return (frame, frame.width > 1.0 && frame.height > 1.0 ? 1.0 : 0.0)
    }

    private func applySelectionIndicatorFrameImmediately() {
        let target = targetIndicatorFrame()
        selectionIndicatorView.frame = target.frame
        selectionIndicatorView.layer.cornerRadius = min(target.frame.width, target.frame.height) * 0.5
        selectionIndicatorView.alpha = target.alpha
    }

    private func updateSelectionIndicator(animated: Bool) {
        selectionAnimator?.stopAnimation(true)
        selectionAnimator = nil
        isAnimatingSelectionIndicator = false

        navCapsuleSurface.contentView.layoutIfNeeded()
        let target = targetIndicatorFrame()

        let canAnimate = animated
            && !UIAccessibility.isReduceMotionEnabled
            && selectionIndicatorView.bounds.height > 1.0
            && target.frame.height > 1.0

        if canAnimate {
            isAnimatingSelectionIndicator = true
            let animator = UIViewPropertyAnimator(duration: 0.30, dampingRatio: 0.84) { [weak self] in
                guard let self else { return }
                self.selectionIndicatorView.frame = target.frame
                self.selectionIndicatorView.layer.cornerRadius = min(target.frame.width, target.frame.height) * 0.5
                self.selectionIndicatorView.alpha = target.alpha
            }
            animator.addCompletion { [weak self] _ in
                self?.isAnimatingSelectionIndicator = false
                self?.selectionAnimator = nil
            }
            selectionAnimator = animator
            animator.startAnimation()
        } else {
            selectionIndicatorView.frame = target.frame
            selectionIndicatorView.layer.cornerRadius = min(target.frame.width, target.frame.height) * 0.5
            selectionIndicatorView.alpha = target.alpha
        }
    }

    // MARK: - UIPointerInteractionDelegate

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard let targetView = interaction.view else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        let radius = min(targetView.bounds.width, targetView.bounds.height) * 0.5
        params.visiblePath = UIBezierPath(roundedRect: targetView.bounds, cornerRadius: radius)
        let preview = UITargetedPreview(view: targetView, parameters: params)
        return UIPointerStyle(effect: .highlight(preview))
    }
}
