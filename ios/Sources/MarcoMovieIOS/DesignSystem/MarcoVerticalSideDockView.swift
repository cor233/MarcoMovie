// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Apple HIG iPhone Duo Right-Edge Vertical Liquid Glass Control Bar

import MarcoIOSCore
import UIKit

// MARK: - Generic Vertical Dock Action Item

/// Declarative icon/menu item mounted inside the top vertical glass capsule of `MarcoVerticalSideDockView`
/// (e.g. Home outer-cover actions: `多仓 / 源管理 / 配置 / 搜索` on portrait, compact `源管理 / 搜索 / 更多` on landscape).
public struct MarcoVerticalDockActionItem {
    public let id: String
    public let symbolName: String
    public let accessibilityLabel: String
    public let accessibilityIdentifier: String
    public let tintColor: UIColor?
    public let menu: UIMenu?
    public let onTap: (() -> Void)?

    public init(
        id: String,
        symbolName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        tintColor: UIColor? = nil,
        menu: UIMenu? = nil,
        onTap: (() -> Void)? = nil
    ) {
        self.id = id
        self.symbolName = symbolName
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.tintColor = tintColor
        self.menu = menu
        self.onTap = onTap
    }
}

// MARK: - Contextual Action Handler Protocol

/// Implemented by content view controllers (e.g., Home outer screen, Video Detail) to surface page-scoped
/// actions (custom top items, favorite, download, overflow menu items) inside the top action capsule of
/// `MarcoVerticalSideDockView` on iPhone Duo outer cover & inner landscape postures.
@MainActor
public protocol MarcoVerticalDockContextActionHandler: AnyObject {
    var verticalDockSupportsFavorite: Bool { get }
    var verticalDockIsFavorited: Bool { get }
    var verticalDockSupportsDownload: Bool { get }
    func verticalDockDidTapFavorite()
    func verticalDockDidTapDownload()
    func verticalDockOverflowMenuActions() -> [UIAction]
    func verticalDockCustomTopActionItems(for snapshot: MarcoPostureSnapshot) -> [MarcoVerticalDockActionItem]
}

public extension MarcoVerticalDockContextActionHandler {
    var verticalDockSupportsFavorite: Bool { false }
    var verticalDockIsFavorited: Bool { false }
    var verticalDockSupportsDownload: Bool { false }
    func verticalDockDidTapFavorite() {}
    func verticalDockDidTapDownload() {}
    func verticalDockOverflowMenuActions() -> [UIAction] { [] }
    func verticalDockCustomTopActionItems(for snapshot: MarcoPostureSnapshot) -> [MarcoVerticalDockActionItem] {
        _ = snapshot
        return []
    }
}

// MARK: - Vertical Liquid Glass Side Dock View

/// Apple HIG right-edge vertical Liquid Glass control bar (`56pt` standard / `52pt` compact outer landscape)
/// locked to the `48pt` camera/status axis with lower-weighted thumb-zone bias (`0.62` / `0.58`) for
/// iPhone Duo `.duoOuterCompact`, `.duoOuterLandscape`, `.duoInnerLandscape`, and Book postures.
///
/// Built on `MarcoGlassContainerView(spacing: 10.0)` hosting two sibling vertical
/// `MarcoGlassSurfaceView(style: .chrome, cornerRadius: 26)` capsules:
/// 1. `topActionsSurface`: compact top contextual & overflow action pill (or custom `MarcoVerticalDockActionItem`
///    buttons injected by the active page) strictly clearing the top-right front camera / Dynamic Island reserved region.
/// 2. `navCapsuleSurface`: lower-middle thumb-zone 4-tab vertical navigation pill with a
///    Y-axis spring-animated Liquid Glass selection highlight capsule.
public final class MarcoVerticalSideDockView: UIView, UIPointerInteractionDelegate {
    public static let dockWidth: CGFloat = 56.0
    public static let compactDockWidth: CGFloat = 52.0
    public static let centerAxisFromPhysicalEdge: CGFloat = 48.0
    public static let trailingEdgeMargin: CGFloat = 20.0
    public static let compactEdgeMargin: CGFloat = 22.0
    public static let compactMaxTotalHeight: CGFloat = 310.0

    private static let buttonSize: CGFloat = 40.0
    private static let compactButtonSize: CGFloat = 36.0
    private static let capsuleCornerRadius: CGFloat = 26.0
    private static let compactCapsuleCornerRadius: CGFloat = 24.0
    private static let minimumCapsuleSpacing: CGFloat = 10.0
    private static let compactCapsuleSpacing: CGFloat = 8.0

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
    public private(set) var dockEdge: DuoVerticalBarEdge = .trailing
    public private(set) var isCompactDensity: Bool = false
    public private(set) var lowerBias: CGFloat = CGFloat(DuoPostureLayoutMath.duoDefaultVerticalRailLowerBias)

    public var currentDockWidth: CGFloat {
        isCompactDensity ? Self.compactDockWidth : Self.dockWidth
    }

    public var currentEdgeMargin: CGFloat {
        max(4.0, Self.centerAxisFromPhysicalEdge - currentDockWidth * 0.5)
    }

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

    public var dockEdgeForTesting: DuoVerticalBarEdge {
        dockEdge
    }

    public var isCompactDensityForTesting: Bool {
        isCompactDensity
    }

    public var lowerBiasForTesting: CGFloat {
        lowerBias
    }

    public var bottomClearanceForTesting: CGFloat {
        abs(navBottomLimitConstraint?.constant ?? 0.0)
    }

    public var customTopActionButtonsForTesting: [UIButton] {
        customTopActionButtons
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

    public var totalClusterHeightForTesting: CGFloat {
        let topRect = topActionSurfaceFrameInSelfForTesting
        let navRect = navCapsuleSurfaceFrameInSelfForTesting
        guard !topRect.isEmpty, !navRect.isEmpty else { return 0.0 }
        return max(0.0, navRect.maxY - topRect.minY)
    }

    public var backButtonForTesting: UIButton { backButton }
    public var searchButtonForTesting: UIButton { searchButton }
    public var favoriteButtonForTesting: UIButton { favoriteButton }
    public var downloadButtonForTesting: UIButton { downloadButton }
    public var moreButtonForTesting: UIButton { moreButton }

    public var selectionIndicatorFrameForTesting: CGRect {
        selectionIndicatorView.frame
    }

    public var selectionIndicatorViewForTesting: UIView {
        selectionIndicatorView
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
    private var customTopActionItems: [MarcoVerticalDockActionItem] = []
    private var customTopActionButtons: [UIButton] = []
    private var customTopActionButtonSizeConstraints: [NSLayoutConstraint] = []
    private var customTopActionButtonHeightConstraints: [NSLayoutConstraint] = []
    private var customTopActionTapHandlers: [Int: () -> Void] = [:]

    private let selectionIndicatorView = UIView()
    private let navStackView = UIStackView()
    private var tabButtons: [AppSection: UIButton] = [:]

    private let topSpacerGuide = UILayoutGuide()
    private let bottomSpacerGuide = UILayoutGuide()
    private var topClearanceConstraint: NSLayoutConstraint?
    private var navBottomLimitConstraint: NSLayoutConstraint?
    private var clusterLowerBiasConstraint: NSLayoutConstraint?
    private var capsuleMinGapConstraint: NSLayoutConstraint?
    private var capsulePreferredGapConstraint: NSLayoutConstraint?
    private var buttonSizeConstraints: [NSLayoutConstraint] = []
    private var buttonHeightConstraints: [NSLayoutConstraint] = []
    private var stackInsetConstraints: [(constraint: NSLayoutConstraint, isVertical: Bool, isNegative: Bool)] = []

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
        overrideUserInterfaceStyle = .dark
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
        selectionIndicatorView.layer.masksToBounds = true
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
            button.isSelected = false
            button.backgroundColor = .clear
            button.adjustsImageWhenHighlighted = false
            if #available(iOS 15.0, *) {
                button.automaticallyUpdatesConfiguration = false
            }
            button.addTarget(self, action: #selector(handleTabTap(_:)), for: .touchUpInside)
            button.addInteraction(UIPointerInteraction(delegate: self))
            let widthC = button.widthAnchor.constraint(equalToConstant: Self.buttonSize)
            let heightC = button.heightAnchor.constraint(equalToConstant: Self.buttonSize)
            heightC.priority = UILayoutPriority(999)
            buttonSizeConstraints.append(contentsOf: [widthC, heightC])
            buttonHeightConstraints.append(heightC)
            NSLayoutConstraint.activate([widthC, heightC])
            tabButtons[spec.section] = button
            navStackView.addArrangedSubview(button)
        }

        let availableBandGuide = UILayoutGuide()
        let dockClusterGuide = UILayoutGuide()
        glassContainerView.contentView.addLayoutGuide(availableBandGuide)
        glassContainerView.contentView.addLayoutGuide(dockClusterGuide)
        glassContainerView.contentView.addLayoutGuide(topSpacerGuide)
        glassContainerView.contentView.addLayoutGuide(bottomSpacerGuide)

        let topClearance = availableBandGuide.topAnchor.constraint(
            equalTo: glassContainerView.contentView.topAnchor,
            constant: CGFloat(DuoPostureLayoutMath.duoInnerLandscapeDockTopClearance)
        )
        topClearance.priority = UILayoutPriority(999)
        let navBottomLimit = availableBandGuide.bottomAnchor.constraint(
            equalTo: glassContainerView.contentView.bottomAnchor,
            constant: -24.0
        )
        let initialBias = max(0.05, min(0.95, lowerBias))
        let biasConstraint = topSpacerGuide.heightAnchor.constraint(
            equalTo: bottomSpacerGuide.heightAnchor,
            multiplier: initialBias / (1.0 - initialBias)
        )
        biasConstraint.priority = .defaultHigh
        let capsuleMinGap = navCapsuleSurface.topAnchor.constraint(
            greaterThanOrEqualTo: topActionsSurface.bottomAnchor,
            constant: Self.minimumCapsuleSpacing
        )
        let capsuleGap = navCapsuleSurface.topAnchor.constraint(
            equalTo: topActionsSurface.bottomAnchor,
            constant: Self.minimumCapsuleSpacing
        )
        capsuleGap.priority = .defaultHigh

        topClearanceConstraint = topClearance
        navBottomLimitConstraint = navBottomLimit
        clusterLowerBiasConstraint = biasConstraint
        capsuleMinGapConstraint = capsuleMinGap
        capsulePreferredGapConstraint = capsuleGap

        let topTopInset = topActionsStackView.topAnchor.constraint(equalTo: topActionsSurface.contentView.topAnchor, constant: 6.0)
        let topBottomInset = topActionsStackView.bottomAnchor.constraint(equalTo: topActionsSurface.contentView.bottomAnchor, constant: -6.0)
        let topLeadInset = topActionsStackView.leadingAnchor.constraint(equalTo: topActionsSurface.contentView.leadingAnchor, constant: 6.0)
        let topTrailInset = topActionsStackView.trailingAnchor.constraint(equalTo: topActionsSurface.contentView.trailingAnchor, constant: -6.0)
        let navTopInset = navStackView.topAnchor.constraint(equalTo: navCapsuleSurface.contentView.topAnchor, constant: 6.0)
        let navBottomInset = navStackView.bottomAnchor.constraint(equalTo: navCapsuleSurface.contentView.bottomAnchor, constant: -6.0)
        let navLeadInset = navStackView.leadingAnchor.constraint(equalTo: navCapsuleSurface.contentView.leadingAnchor, constant: 6.0)
        let navTrailInset = navStackView.trailingAnchor.constraint(equalTo: navCapsuleSurface.contentView.trailingAnchor, constant: -6.0)

        stackInsetConstraints = [
            (topTopInset, true, false),
            (topBottomInset, true, true),
            (topLeadInset, false, false),
            (topTrailInset, false, true),
            (navTopInset, true, false),
            (navBottomInset, true, true),
            (navLeadInset, false, false),
            (navTrailInset, false, true),
        ]

        NSLayoutConstraint.activate([
            topClearance,
            navBottomLimit,
            availableBandGuide.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            availableBandGuide.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),

            dockClusterGuide.topAnchor.constraint(equalTo: topActionsSurface.topAnchor),
            dockClusterGuide.bottomAnchor.constraint(equalTo: navCapsuleSurface.bottomAnchor),
            dockClusterGuide.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            dockClusterGuide.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),

            topSpacerGuide.topAnchor.constraint(equalTo: availableBandGuide.topAnchor),
            topSpacerGuide.bottomAnchor.constraint(equalTo: dockClusterGuide.topAnchor),
            topSpacerGuide.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            topSpacerGuide.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),

            bottomSpacerGuide.topAnchor.constraint(equalTo: dockClusterGuide.bottomAnchor),
            bottomSpacerGuide.bottomAnchor.constraint(equalTo: availableBandGuide.bottomAnchor),
            bottomSpacerGuide.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            bottomSpacerGuide.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),
            biasConstraint,

            topActionsSurface.topAnchor.constraint(greaterThanOrEqualTo: availableBandGuide.topAnchor),
            topActionsSurface.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            topActionsSurface.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),

            topTopInset,
            topBottomInset,
            topLeadInset,
            topTrailInset,

            capsuleMinGap,
            capsuleGap,
            navCapsuleSurface.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),
            navCapsuleSurface.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),
            navCapsuleSurface.bottomAnchor.constraint(lessThanOrEqualTo: availableBandGuide.bottomAnchor),

            navTopInset,
            navBottomInset,
            navLeadInset,
            navTrailInset,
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
        button.isSelected = false
        button.backgroundColor = .clear
        button.adjustsImageWhenHighlighted = false
        if #available(iOS 15.0, *) {
            button.automaticallyUpdatesConfiguration = false
        }
        button.addTarget(self, action: action, for: .touchUpInside)
        button.addInteraction(UIPointerInteraction(delegate: self))
        let widthC = button.widthAnchor.constraint(equalToConstant: Self.buttonSize)
        let heightC = button.heightAnchor.constraint(equalToConstant: Self.buttonSize)
        heightC.priority = UILayoutPriority(999)
        buttonSizeConstraints.append(contentsOf: [widthC, heightC])
        buttonHeightConstraints.append(heightC)
        NSLayoutConstraint.activate([widthC, heightC])
    }

    private func configureOverflowButton() {
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.accessibilityIdentifier = "marco.vertical_dock.more"
        moreButton.accessibilityLabel = "更多操作"
        moreButton.isSelected = false
        moreButton.backgroundColor = .clear
        moreButton.adjustsImageWhenHighlighted = false
        if #available(iOS 15.0, *) {
            moreButton.automaticallyUpdatesConfiguration = false
        }
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.addInteraction(UIPointerInteraction(delegate: self))
        let widthC = moreButton.widthAnchor.constraint(equalToConstant: Self.buttonSize)
        let heightC = moreButton.heightAnchor.constraint(equalToConstant: Self.buttonSize)
        heightC.priority = UILayoutPriority(999)
        buttonSizeConstraints.append(contentsOf: [widthC, heightC])
        buttonHeightConstraints.append(heightC)
        NSLayoutConstraint.activate([widthC, heightC])
    }

    // MARK: - Public API

    /// Updates dock edge (`.leading`/`.trailing`), compact outer-landscape density mode (52pt width, 36pt buttons,
    /// total height <= 310pt), lower-weighted thumb-zone bias (`0.62` / `0.58`), custom contextual top buttons,
    /// and posture-specific top clearances (`182pt` outer portrait, `96pt` outer landscape, `136pt` inner landscape & book).
    public func applyPostureSnapshot(_ snapshot: MarcoPostureSnapshot) {
        lastPostureSnapshot = snapshot
        let resolvedEdge: DuoVerticalBarEdge = (snapshot.verticalBarEdge == .leading) ? .leading : .trailing
        dockEdge = resolvedEdge
        setCompactDensity(snapshot.verticalSideDockCompactMode)
        setLowerBias(snapshot.verticalRailLowerBias)
        syncCustomTopActionsFromHandler()
        recomputeVerticalClearance()
    }

    /// Updates the lower-weighted vertical thumb-zone bias (`0.62` standard / `0.58` compact outer landscape).
    public func setLowerBias(_ rawBias: CGFloat) {
        let clamped = max(0.05, min(0.95, rawBias.isFinite ? rawBias : CGFloat(DuoPostureLayoutMath.duoDefaultVerticalRailLowerBias)))
        guard abs(lowerBias - clamped) > 0.001 else { return }
        lowerBias = clamped
        clusterLowerBiasConstraint?.isActive = false
        let updated = topSpacerGuide.heightAnchor.constraint(
            equalTo: bottomSpacerGuide.heightAnchor,
            multiplier: clamped / (1.0 - clamped)
        )
        updated.priority = .defaultHigh
        updated.isActive = true
        clusterLowerBiasConstraint = updated
        setNeedsLayout()
    }

    /// Switches between standard 56pt / 40pt-button mode and compact outer-landscape 52pt / 36pt-button mode (`<= 310pt` height).
    public func setCompactDensity(_ compact: Bool) {
        guard isCompactDensity != compact else { return }
        isCompactDensity = compact

        let btnSize = compact ? Self.compactButtonSize : Self.buttonSize
        for c in buttonSizeConstraints {
            if abs(c.constant - btnSize) > 0.1 {
                c.constant = btnSize
            }
        }
        for c in customTopActionButtonSizeConstraints {
            if abs(c.constant - btnSize) > 0.1 {
                c.constant = btnSize
            }
        }
        let stackPad: CGFloat = compact ? 5.0 : 6.0
        for entry in stackInsetConstraints {
            let target = entry.isNegative ? -stackPad : stackPad
            if abs(entry.constraint.constant - target) > 0.1 {
                entry.constraint.constant = target
            }
        }
        let itemSpacing: CGFloat = compact ? 3.0 : 4.0
        topActionsStackView.spacing = itemSpacing
        navStackView.spacing = itemSpacing

        let gap = compact ? Self.compactCapsuleSpacing : Self.minimumCapsuleSpacing
        capsuleMinGapConstraint?.constant = gap
        capsulePreferredGapConstraint?.constant = gap

        let radius = compact ? Self.compactCapsuleCornerRadius : Self.capsuleCornerRadius
        topActionsSurface.cornerRadius = radius
        navCapsuleSurface.cornerRadius = radius

        if lastPostureSnapshot == nil {
            let fallbackBias = compact
                ? DuoPostureLayoutMath.duoOuterLandscapeVerticalRailLowerBias
                : DuoPostureLayoutMath.duoDefaultVerticalRailLowerBias
            setLowerBias(CGFloat(fallbackBias))
        }

        recomputeVerticalClearance()
        refreshAllButtonStyles()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Replaces custom top-capsule action buttons (e.g. Home outer cover vertical rail actions).
    /// Passing an empty array restores the default contextual search/favorite/download/overflow buttons.
    public func setCustomTopActionItems(_ items: [MarcoVerticalDockActionItem]) {
        NSLayoutConstraint.deactivate(customTopActionButtonSizeConstraints)
        customTopActionButtonSizeConstraints.removeAll(keepingCapacity: true)
        customTopActionButtonHeightConstraints.removeAll(keepingCapacity: true)
        for button in customTopActionButtons {
            topActionsStackView.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        customTopActionButtons.removeAll(keepingCapacity: true)
        customTopActionTapHandlers.removeAll(keepingCapacity: true)
        customTopActionItems = items

        let btnSize = isCompactDensity ? Self.compactButtonSize : Self.buttonSize
        for (index, item) in items.enumerated() {
            let button = UIButton(type: .custom)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tag = index
            button.accessibilityIdentifier = item.accessibilityIdentifier
            button.accessibilityLabel = item.accessibilityLabel
            button.isSelected = false
            button.backgroundColor = .clear
            button.adjustsImageWhenHighlighted = false
            if #available(iOS 15.0, *) {
                button.automaticallyUpdatesConfiguration = false
            }
            if let menu = item.menu {
                button.menu = menu
                button.showsMenuAsPrimaryAction = true
            } else if let onTap = item.onTap {
                customTopActionTapHandlers[index] = onTap
                button.addTarget(self, action: #selector(handleCustomTopActionTap(_:)), for: .touchUpInside)
            }
            button.addInteraction(UIPointerInteraction(delegate: self))
            let widthC = button.widthAnchor.constraint(equalToConstant: btnSize)
            let heightC = button.heightAnchor.constraint(equalToConstant: btnSize)
            heightC.priority = UILayoutPriority(999)
            customTopActionButtonSizeConstraints.append(contentsOf: [widthC, heightC])
            customTopActionButtonHeightConstraints.append(heightC)
            NSLayoutConstraint.activate([widthC, heightC])

            let insertIndex = min(1 + index, topActionsStackView.arrangedSubviews.count)
            topActionsStackView.insertArrangedSubview(button, at: insertIndex)
            customTopActionButtons.append(button)
        }

        refreshCustomTopActionButtonStyles()
        updateTopActionVisibility()
        recomputeVerticalClearance()
        setNeedsLayout()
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
        syncCustomTopActionsFromHandler()
        updateTopActionVisibility()
    }

    private func syncCustomTopActionsFromHandler() {
        let items: [MarcoVerticalDockActionItem]
        if let handler = contextHandler, let snapshot = lastPostureSnapshot {
            items = handler.verticalDockCustomTopActionItems(for: snapshot)
        } else {
            items = []
        }
        if !items.isEmpty || !customTopActionItems.isEmpty {
            setCustomTopActionItems(items)
        }
    }

    /// Dynamically populates the `UIMenu` attached to the `ellipsis` overflow button.
    public func setOverflowMenuActions(_ actions: [UIAction]) {
        overflowMenuActions = actions
    }

    /// Smoothly hides or restores the vertical dock (sliding off its attached `.leading` or `.trailing` edge + fading alpha to 0)
    /// when immersive fullscreen playback, pushed Detail, or modal sheets take over.
    public func setHiddenForImmersiveContent(_ hidden: Bool, animated: Bool) {
        visibilityAnimator?.stopAnimation(true)
        visibilityAnimator = nil

        isHiddenForImmersiveContent = hidden
        isUserInteractionEnabled = !hidden
        accessibilityElementsHidden = hidden

        let magnitude = currentDockWidth + currentEdgeMargin + 24.0
        let travelX: CGFloat = (dockEdge == .leading) ? -magnitude : magnitude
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
        CGSize(width: currentDockWidth, height: UIView.noIntrinsicMetric)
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
            refreshAllButtonStyles()
            refreshIndicatorBorder()
            recomputeVerticalClearance()
            if !isAnimatingSelectionIndicator {
                applySelectionIndicatorFrameImmediately()
            }
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let styleChanged = previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
        let scaleChanged = previousTraitCollection?.displayScale != traitCollection.displayScale
        if styleChanged || scaleChanged {
            if styleChanged {
                refreshAllButtonStyles()
            }
            refreshIndicatorBorder()
            if !isAnimatingSelectionIndicator {
                applySelectionIndicatorFrameImmediately()
            }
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

    @objc private func handleCustomTopActionTap(_ sender: UIButton) {
        MarcoHaptics.selection()
        customTopActionTapHandlers[sender.tag]?()
    }

    // MARK: - Clearance & Visibility

    private func visibleTopActionButtonCount() -> Int {
        topActionsStackView.arrangedSubviews.reduce(into: 0) { count, view in
            if !view.isHidden {
                count += 1
            }
        }
    }

    private func estimatedRequiredClusterHeight(
        buttonSize: CGFloat,
        stackPad: CGFloat,
        itemSpacing: CGFloat,
        capsuleGap: CGFloat
    ) -> CGFloat {
        let topCount = visibleTopActionButtonCount()
        let navCount = Self.tabSpecs.count
        let topHeight: CGFloat = topCount > 0
            ? (stackPad * 2.0 + CGFloat(topCount) * buttonSize + CGFloat(max(0, topCount - 1)) * itemSpacing)
            : (stackPad * 2.0)
        let navHeight: CGFloat = navCount > 0
            ? (stackPad * 2.0 + CGFloat(navCount) * buttonSize + CGFloat(max(0, navCount - 1)) * itemSpacing)
            : (stackPad * 2.0)
        return topHeight + capsuleGap + navHeight
    }

    private func applyVerticalAdaptiveMetrics(
        buttonHeight: CGFloat,
        stackPad: CGFloat,
        itemSpacing: CGFloat,
        capsuleGap: CGFloat
    ) {
        for c in buttonHeightConstraints {
            if abs(c.constant - buttonHeight) > 0.1 {
                c.constant = buttonHeight
            }
        }
        for c in customTopActionButtonHeightConstraints {
            if abs(c.constant - buttonHeight) > 0.1 {
                c.constant = buttonHeight
            }
        }
        for entry in stackInsetConstraints where entry.isVertical {
            let target = entry.isNegative ? -stackPad : stackPad
            if abs(entry.constraint.constant - target) > 0.1 {
                entry.constraint.constant = target
            }
        }
        if abs(topActionsStackView.spacing - itemSpacing) > 0.1 {
            topActionsStackView.spacing = itemSpacing
        }
        if abs(navStackView.spacing - itemSpacing) > 0.1 {
            navStackView.spacing = itemSpacing
        }
        if let minGap = capsuleMinGapConstraint, abs(minGap.constant - capsuleGap) > 0.1 {
            minGap.constant = capsuleGap
        }
        if let prefGap = capsulePreferredGapConstraint, abs(prefGap.constant - capsuleGap) > 0.1 {
            prefGap.constant = capsuleGap
        }
    }

    private func recomputeVerticalClearance() {
        let cameraMaxY = lastPostureSnapshot?.topEdgeOcclusionUnionRect.maxY
            ?? lastPostureSnapshot?.topRightCameraReservedRect.maxY
            ?? 0.0
        let postureMinimumTop: CGFloat
        if let snapshot = lastPostureSnapshot {
            if snapshot.verticalRailTopClearance > 0.0 {
                postureMinimumTop = snapshot.verticalRailTopClearance
            } else if snapshot.verticalSideDockTopClearance > 0.0 {
                postureMinimumTop = snapshot.verticalSideDockTopClearance
            } else {
                switch snapshot.posture {
                case .duoOuterCompact:
                    postureMinimumTop = CGFloat(DuoPostureLayoutMath.duoOuterPortraitDockTopClearance)
                case .duoOuterLandscape:
                    postureMinimumTop = CGFloat(DuoPostureLayoutMath.duoOuterLandscapeDockTopClearance)
                case .duoInnerLandscape, .duoPartiallyFolded:
                    postureMinimumTop = CGFloat(DuoPostureLayoutMath.duoInnerLandscapeDockTopClearance)
                default:
                    postureMinimumTop = max(safeAreaInsets.top, 28.0) + 24.0
                }
            }
        } else {
            postureMinimumTop = CGFloat(DuoPostureLayoutMath.duoInnerLandscapeDockTopClearance)
        }
        let cameraAvoidY: CGFloat = (cameraMaxY > 0.0 && cameraMaxY <= max(bounds.height * 0.45, 220.0))
            ? (cameraMaxY + 12.0)
            : 0.0
        let requiredWindowTopY = max(postureMinimumTop, cameraAvoidY)

        // If mounted starting below y == 0 (e.g. framed directly at verticalSideDockRect),
        // avoid double-offsetting while still preserving >= 8pt clearance.
        let originOffsetY = (superview != nil && frame.minY > 0.5) ? frame.minY : 0.0
        var localTopClearance = max(8.0, requiredWindowTopY - originOffsetY)

        let baseBottomClearance = isCompactDensity
            ? (max(safeAreaInsets.bottom, 12.0) + 8.0)
            : (max(safeAreaInsets.bottom, 16.0) + 12.0)
        let snapshotBottomClearance = max(
            lastPostureSnapshot?.verticalRailBottomClearance ?? 0.0,
            lastPostureSnapshot?.verticalSideDockBottomClearance ?? 0.0
        )
        let requiredWindowBottomClearance = max(baseBottomClearance, snapshotBottomClearance)
        let bottomOriginOffset: CGFloat = {
            guard let superview, superview.bounds.height > 1.0, frame.maxY > 0.5 else { return 0.0 }
            let trailingBottom = superview.bounds.height - frame.maxY
            return trailingBottom > 0.5 ? trailingBottom : 0.0
        }()
        let localBottomClearance = max(8.0, requiredWindowBottomClearance - bottomOriginOffset)

        let nominalButtonSize = isCompactDensity ? Self.compactButtonSize : Self.buttonSize
        let nominalStackPad: CGFloat = isCompactDensity ? 5.0 : 6.0
        let nominalItemSpacing: CGFloat = isCompactDensity ? 3.0 : 4.0
        let nominalCapsuleGap = isCompactDensity ? Self.compactCapsuleSpacing : Self.minimumCapsuleSpacing
        let nominalClusterH = estimatedRequiredClusterHeight(
            buttonSize: nominalButtonSize,
            stackPad: nominalStackPad,
            itemSpacing: nominalItemSpacing,
            capsuleGap: nominalCapsuleGap
        )

        var targetButtonHeight = nominalButtonSize
        var targetStackPad = nominalStackPad
        var targetItemSpacing = nominalItemSpacing
        var targetCapsuleGap = nominalCapsuleGap

        if bounds.height > 1.0 {
            if cameraAvoidY == 0.0,
               localTopClearance + localBottomClearance + nominalClusterH > bounds.height {
                localTopClearance = max(8.0, bounds.height - localBottomClearance - nominalClusterH)
            }

            let availableBandH = bounds.height - localTopClearance - localBottomClearance
            if availableBandH < nominalClusterH {
                let compressedStackPad: CGFloat = isCompactDensity ? 4.0 : 5.0
                let compressedItemSpacing: CGFloat = isCompactDensity ? 2.0 : 3.0
                let compressedCapsuleGap: CGFloat = isCompactDensity ? 6.0 : 8.0
                let topCount = visibleTopActionButtonCount()
                let navCount = Self.tabSpecs.count
                let totalButtons = max(1, topCount + navCount)
                let padsAndGaps = compressedStackPad * 4.0
                    + CGFloat(max(0, topCount - 1)) * compressedItemSpacing
                    + CGFloat(max(0, navCount - 1)) * compressedItemSpacing
                    + compressedCapsuleGap
                let fittedButtonHeight = floor((availableBandH - padsAndGaps) / CGFloat(totalButtons))
                targetButtonHeight = min(nominalButtonSize, max(28.0, fittedButtonHeight))
                targetStackPad = compressedStackPad
                targetItemSpacing = compressedItemSpacing
                targetCapsuleGap = compressedCapsuleGap
            }
        }

        if let topConstraint = topClearanceConstraint,
           abs(topConstraint.constant - localTopClearance) > 0.1 {
            topConstraint.constant = localTopClearance
        }
        if let bottomLimit = navBottomLimitConstraint,
           abs(bottomLimit.constant - (-localBottomClearance)) > 0.1 {
            bottomLimit.constant = -localBottomClearance
        }
        applyVerticalAdaptiveMetrics(
            buttonHeight: targetButtonHeight,
            stackPad: targetStackPad,
            itemSpacing: targetItemSpacing,
            capsuleGap: targetCapsuleGap
        )
    }

    private func updateTopActionVisibility() {
        let hasCustomTopActions = !customTopActionItems.isEmpty
        let contextualActive = showsFavoriteButton || showsDownloadButton
        let hideBack = !showsBackButton
        let hideSearch = hasCustomTopActions || !showsSearchButton || contextualActive
        let hideFavorite = hasCustomTopActions || !showsFavoriteButton
        let hideDownload = hasCustomTopActions || !showsDownloadButton
        let hideMore = hasCustomTopActions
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
        if moreButton.isHidden != hideMore {
            moreButton.isHidden = hideMore
            changed = true
        }
        if changed {
            recomputeVerticalClearance()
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
        let primarySize: CGFloat = isCompactDensity ? 15.5 : 17.0
        let secondarySize: CGFloat = isCompactDensity ? 15.0 : 16.5
        applyIconStyle(to: backButton, symbolName: "chevron.left", pointSize: primarySize, weight: .semibold, foreground: MarcoColors.primaryText)
        applyIconStyle(to: searchButton, symbolName: "magnifyingglass", pointSize: secondarySize, weight: .semibold, foreground: MarcoColors.primaryText)
        configureFavoriteButton()
        applyIconStyle(to: downloadButton, symbolName: "arrow.down.circle", pointSize: primarySize, weight: .medium, foreground: MarcoColors.primaryText)
        applyIconStyle(to: moreButton, symbolName: "ellipsis", pointSize: secondarySize, weight: .semibold, foreground: MarcoColors.primaryText)
        refreshCustomTopActionButtonStyles()
        refreshTabButtonStyles()
    }

    private func refreshCustomTopActionButtonStyles() {
        let iconSize: CGFloat = isCompactDensity ? 15.0 : 16.5
        for (index, button) in customTopActionButtons.enumerated() {
            guard index < customTopActionItems.count else { continue }
            let item = customTopActionItems[index]
            applyIconStyle(
                to: button,
                symbolName: item.symbolName,
                pointSize: iconSize,
                weight: .semibold,
                foreground: item.tintColor ?? MarcoColors.primaryText
            )
        }
    }

    private func configureFavoriteButton() {
        let symbolName = isFavorited ? "heart.fill" : "heart"
        let foreground = isFavorited ? Self.favoritedForegroundColor : MarcoColors.primaryText
        favoriteButton.isSelected = false
        favoriteButton.accessibilityLabel = isFavorited ? "取消收藏" : "收藏"
        favoriteButton.accessibilityTraits = isFavorited ? [.button, .selected] : [.button]
        applyIconStyle(
            to: favoriteButton,
            symbolName: symbolName,
            pointSize: isCompactDensity ? 15.5 : 17.0,
            weight: isFavorited ? .semibold : .medium,
            foreground: foreground
        )
    }

    private func refreshTabButtonStyles() {
        let highlighted = effectiveHighlightedTabSection()
        let iconSize: CGFloat = isCompactDensity ? 15.5 : 17.0
        for spec in Self.tabSpecs {
            guard let button = tabButtons[spec.section] else { continue }
            let isSelected = (spec.section == highlighted)
            let foreground = isSelected ? Self.activeForegroundColor : MarcoColors.secondaryText
            button.isSelected = false
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            applyIconStyle(
                to: button,
                symbolName: spec.symbolName,
                pointSize: iconSize,
                weight: isSelected ? .semibold : .medium,
                foreground: foreground
            )
        }
    }

    @available(iOS 15.0, *)
    private static func makeTransparentButtonBackground() -> UIBackgroundConfiguration {
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = .clear
        bg.strokeWidth = 0
        bg.strokeColor = .clear
        bg.backgroundColorTransformer = UIConfigurationColorTransformer { _ in .clear }
        return bg
    }

    @available(iOS 15.0, *)
    private static func applyLockedConfiguration(
        _ cfg: UIButton.Configuration,
        to button: UIButton
    ) {
        button.automaticallyUpdatesConfiguration = true
        button.configuration = cfg
        button.updateConfiguration()
        button.automaticallyUpdatesConfiguration = false
    }

    private func applyIconStyle(
        to button: UIButton,
        symbolName: String,
        pointSize: CGFloat,
        weight: UIImage.SymbolWeight,
        foreground: UIColor
    ) {
        let resolvedForeground = foreground.resolvedColor(with: traitCollection)
        let symbol = MarcoSymbols.image(symbolName, pointSize: pointSize, weight: weight)
        button.isSelected = false
        button.backgroundColor = .clear
        button.tintColor = resolvedForeground
        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            cfg.automaticallyUpdateForSelection = false
            cfg.image = symbol
            cfg.baseForegroundColor = resolvedForeground
            cfg.imageColorTransformer = UIConfigurationColorTransformer { _ in resolvedForeground }
            cfg.background = Self.makeTransparentButtonBackground()
            cfg.contentInsets = .zero
            Self.applyLockedConfiguration(cfg, to: button)
        } else {
            button.setTitle(nil, for: .normal)
            button.tintColor = resolvedForeground
            button.setImage(symbol?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.contentEdgeInsets = .zero
            button.imageEdgeInsets = .zero
            button.titleEdgeInsets = .zero
        }
    }

    private var currentDisplayScale: CGFloat {
        if let screenScale = window?.screen.scale, screenScale > 0 {
            return screenScale
        }
        if traitCollection.displayScale > 0 {
            return traitCollection.displayScale
        }
        return max(UIScreen.main.scale, 1.0)
    }

    private static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        guard scale > 0, rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite else {
            return rect
        }
        let minX = (rect.minX * scale).rounded() / scale
        let minY = (rect.minY * scale).rounded() / scale
        let maxX = (rect.maxX * scale).rounded() / scale
        let maxY = (rect.maxY * scale).rounded() / scale
        return CGRect(
            x: minX,
            y: minY,
            width: max(0.0, maxX - minX),
            height: max(0.0, maxY - minY)
        )
    }

    private func refreshIndicatorBorder() {
        let scale = currentDisplayScale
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
        let rawFrame = button.convert(button.bounds, to: navCapsuleSurface.contentView)
        let aligned = Self.pixelAligned(rawFrame, scale: currentDisplayScale)
        return (aligned, aligned.width > 1.0 && aligned.height > 1.0 ? 1.0 : 0.0)
    }

    private static func layoutSubtreeIfNeeded(_ view: UIView) {
        view.layoutIfNeeded()
        for subview in view.subviews {
            layoutSubtreeIfNeeded(subview)
        }
    }

    private func ensureDockSubtreeLayoutIfNeeded() {
        guard bounds.width > 1.0 && bounds.height > 1.0 else { return }
        Self.layoutSubtreeIfNeeded(glassContainerView)
    }

    private func applySelectionIndicatorFrameImmediately() {
        ensureDockSubtreeLayoutIfNeeded()
        let target = targetIndicatorFrame()
        selectionIndicatorView.frame = target.frame
        selectionIndicatorView.layer.cornerRadius = min(target.frame.width, target.frame.height) * 0.5
        selectionIndicatorView.alpha = target.alpha
    }

    private func updateSelectionIndicator(animated: Bool) {
        selectionAnimator?.stopAnimation(true)
        selectionAnimator = nil
        isAnimatingSelectionIndicator = false

        ensureDockSubtreeLayoutIfNeeded()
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
        let radius = targetView.bounds.height * 0.5
        params.visiblePath = UIBezierPath(roundedRect: targetView.bounds, cornerRadius: radius)
        let preview = UITargetedPreview(view: targetView, parameters: params)
        return UIPointerStyle(effect: .highlight(preview))
    }
}
