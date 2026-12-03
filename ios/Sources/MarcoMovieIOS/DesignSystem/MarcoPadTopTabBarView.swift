// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Apple TV+ / iPadOS & iPhone Duo Top Floating Liquid Glass Capsule Navigation Bar

import UIKit

/// Floating Liquid Glass top capsule navigation bar for iPadOS (Portrait / Landscape) and
/// unfolded iPhone Duo Book posture (anchored strictly inside the leading pane).
///
/// Built directly on `MarcoGlassContainerView` with two sibling `MarcoGlassSurfaceView` capsules
/// (`tabCapsuleSurface` + paired `searchCapsuleSurface`) so iOS 26 optical Liquid Glass merging
/// remains intact while iOS 14–25 renders crisp system chrome materials.
public final class MarcoPadTopTabBarView: UIView, UIPointerInteractionDelegate {
    public static let standardHeight: CGFloat = 46.0
    public static let compactDuoHeight: CGFloat = 42.0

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
            accessibilityIdentifier: "marco.pad_nav.tab.home"
        ),
        TabSpec(
            section: .live,
            title: "直播",
            symbolName: "tv.fill",
            accessibilityIdentifier: "marco.pad_nav.tab.live"
        ),
        TabSpec(
            section: .library,
            title: "我的",
            symbolName: "person.crop.circle.fill",
            accessibilityIdentifier: "marco.pad_nav.tab.library"
        ),
        TabSpec(
            section: .settings,
            title: "设置",
            symbolName: "gearshape.fill",
            accessibilityIdentifier: "marco.pad_nav.tab.settings"
        ),
    ]

    private static let indicatorFillColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 0.14),
        dark: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 0.16)
    )

    private static let indicatorBorderColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 0.18),
        dark: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 0.18)
    )

    private static let activeForegroundColor: UIColor = MarcoColors.dynamic(
        light: UIColor(red: 0.000, green: 0.443, blue: 0.890, alpha: 1.0),
        dark: UIColor.white
    )

    // MARK: - Public Callbacks & State

    public var onSelectTab: ((AppSection) -> Void)?
    public var onSelectSearch: (() -> Void)?

    public private(set) var selectedSection: AppSection = .home

    /// Tightens tab padding/font and switches the paired search capsule to an icon-only circle
    /// so total width fits comfortably within `<= 340pt` inside a single iPhone Duo Book pane.
    public var isCompactDuoLayout: Bool = false {
        didSet {
            guard isCompactDuoLayout != oldValue else { return }
            applyLayoutMode()
        }
    }

    // MARK: - Testing Hooks

    public var isVisuallyHiddenForTesting: Bool {
        isHiddenForPushedContent || isHidden || alpha < 0.05
    }

    public var tabButtonsForTesting: [AppSection: UIButton] {
        tabButtons
    }

    public var searchButtonForTesting: UIButton {
        searchButton
    }

    public var selectionIndicatorFrameForTesting: CGRect {
        selectionIndicatorView.frame
    }

    // MARK: - Subviews & Constraints

    private let glassContainerView = MarcoGlassContainerView(spacing: 10.0)
    private let tabCapsuleSurface = MarcoGlassSurfaceView(
        style: .capsule,
        cornerRadius: 23.0,
        isInteractive: true
    )
    private let searchCapsuleSurface = MarcoGlassSurfaceView(
        style: .capsule,
        cornerRadius: 23.0,
        isInteractive: true
    )

    private let selectionIndicatorView = UIView()
    private let tabsStackView = UIStackView()
    private var tabButtons: [AppSection: UIButton] = [:]
    private var orderedButtons: [(AppSection, UIButton)] = []
    private let searchButton = UIButton(type: .custom)

    private var capsuleGapConstraint: NSLayoutConstraint?
    private var tabsStackTopConstraint: NSLayoutConstraint?
    private var tabsStackBottomConstraint: NSLayoutConstraint?
    private var tabsStackLeadingConstraint: NSLayoutConstraint?
    private var tabsStackTrailingConstraint: NSLayoutConstraint?
    private var searchSquareWidthConstraint: NSLayoutConstraint?
    private var searchRegularMinWidthConstraint: NSLayoutConstraint?

    private var isHiddenForPushedContent: Bool = false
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
        accessibilityIdentifier = "marco.pad_nav.container"
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        setContentCompressionResistancePriority(.defaultHigh, for: .vertical)

        glassContainerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassContainerView)
        NSLayoutConstraint.activate([
            glassContainerView.topAnchor.constraint(equalTo: topAnchor),
            glassContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // Mount both glass capsules directly on glassContainerView.contentView for iOS 26 optical merging.
        tabCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        tabCapsuleSurface.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tabCapsuleSurface.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        searchCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        searchCapsuleSurface.setContentHuggingPriority(.required, for: .horizontal)
        searchCapsuleSurface.setContentCompressionResistancePriority(.required, for: .horizontal)

        glassContainerView.contentView.addSubview(tabCapsuleSurface)
        glassContainerView.contentView.addSubview(searchCapsuleSurface)

        // Sliding capsule selection highlight inside tabCapsuleSurface.contentView (below tab buttons).
        selectionIndicatorView.isUserInteractionEnabled = false
        selectionIndicatorView.backgroundColor = Self.indicatorFillColor
        selectionIndicatorView.layer.cornerCurve = .continuous
        selectionIndicatorView.clipsToBounds = true
        tabCapsuleSurface.contentView.addSubview(selectionIndicatorView)

        tabsStackView.translatesAutoresizingMaskIntoConstraints = false
        tabsStackView.axis = .horizontal
        tabsStackView.alignment = .fill
        tabsStackView.distribution = .fillEqually
        tabsStackView.spacing = 2.0
        tabCapsuleSurface.contentView.addSubview(tabsStackView)

        for spec in Self.tabSpecs {
            let button = UIButton(type: .custom)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tag = spec.section.rawValue
            button.accessibilityIdentifier = spec.accessibilityIdentifier
            button.accessibilityLabel = spec.title
            button.adjustsImageWhenHighlighted = false
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.80
            button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            button.addTarget(self, action: #selector(handleTabTap(_:)), for: .touchUpInside)
            button.addInteraction(UIPointerInteraction(delegate: self))
            tabButtons[spec.section] = button
            orderedButtons.append((spec.section, button))
            tabsStackView.addArrangedSubview(button)
        }

        // Paired Search capsule button.
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.accessibilityIdentifier = "marco.pad_nav.search"
        searchButton.accessibilityLabel = "搜索"
        searchButton.adjustsImageWhenHighlighted = false
        searchButton.setContentHuggingPriority(.required, for: .horizontal)
        searchButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        searchButton.addTarget(self, action: #selector(handleSearchTap), for: .touchUpInside)
        searchButton.addInteraction(UIPointerInteraction(delegate: self))
        searchCapsuleSurface.contentView.addSubview(searchButton)

        let gap = searchCapsuleSurface.leadingAnchor.constraint(
            equalTo: tabCapsuleSurface.trailingAnchor,
            constant: 10.0
        )
        let stackTop = tabsStackView.topAnchor.constraint(
            equalTo: tabCapsuleSurface.contentView.topAnchor,
            constant: 4.0
        )
        let stackBottom = tabsStackView.bottomAnchor.constraint(
            equalTo: tabCapsuleSurface.contentView.bottomAnchor,
            constant: -4.0
        )
        let stackLeading = tabsStackView.leadingAnchor.constraint(
            equalTo: tabCapsuleSurface.contentView.leadingAnchor,
            constant: 5.0
        )
        let stackTrailing = tabsStackView.trailingAnchor.constraint(
            equalTo: tabCapsuleSurface.contentView.trailingAnchor,
            constant: -5.0
        )
        let searchSquare = searchCapsuleSurface.widthAnchor.constraint(
            equalTo: searchCapsuleSurface.heightAnchor
        )
        let searchMinW = searchCapsuleSurface.widthAnchor.constraint(greaterThanOrEqualToConstant: 82.0)

        capsuleGapConstraint = gap
        tabsStackTopConstraint = stackTop
        tabsStackBottomConstraint = stackBottom
        tabsStackLeadingConstraint = stackLeading
        tabsStackTrailingConstraint = stackTrailing
        searchSquareWidthConstraint = searchSquare
        searchRegularMinWidthConstraint = searchMinW

        NSLayoutConstraint.activate([
            tabCapsuleSurface.topAnchor.constraint(equalTo: glassContainerView.contentView.topAnchor),
            tabCapsuleSurface.bottomAnchor.constraint(equalTo: glassContainerView.contentView.bottomAnchor),
            tabCapsuleSurface.leadingAnchor.constraint(equalTo: glassContainerView.contentView.leadingAnchor),

            gap,
            searchCapsuleSurface.topAnchor.constraint(equalTo: glassContainerView.contentView.topAnchor),
            searchCapsuleSurface.bottomAnchor.constraint(equalTo: glassContainerView.contentView.bottomAnchor),
            searchCapsuleSurface.trailingAnchor.constraint(equalTo: glassContainerView.contentView.trailingAnchor),
            searchMinW,

            stackTop,
            stackBottom,
            stackLeading,
            stackTrailing,

            searchButton.topAnchor.constraint(equalTo: searchCapsuleSurface.contentView.topAnchor),
            searchButton.leadingAnchor.constraint(equalTo: searchCapsuleSurface.contentView.leadingAnchor),
            searchButton.trailingAnchor.constraint(equalTo: searchCapsuleSurface.contentView.trailingAnchor),
            searchButton.bottomAnchor.constraint(equalTo: searchCapsuleSurface.contentView.bottomAnchor),
        ])

        refreshAllButtonStyles()
        refreshIndicatorBorder()
    }

    // MARK: - Public API

    /// Updates the active section and slides the glass selection capsule highlight to the target tab.
    public func setSelectedSection(_ section: AppSection, animated: Bool) {
        selectedSection = section
        refreshAllButtonStyles()
        updateSelectionIndicator(animated: animated)
    }

    /// Smoothly hides or restores the floating top capsule bar when detail/pushed views take over.
    public func setHiddenForPushedContent(_ hidden: Bool, animated: Bool) {
        visibilityAnimator?.stopAnimation(true)
        visibilityAnimator = nil

        isHiddenForPushedContent = hidden
        isUserInteractionEnabled = !hidden
        accessibilityElementsHidden = hidden

        let travelY = -(max(bounds.height, Self.standardHeight) + 36.0)
        let targetTransform: CGAffineTransform = hidden
            ? CGAffineTransform(translationX: 0.0, y: travelY)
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

    // MARK: - Layout & Hit Testing

    public override var intrinsicContentSize: CGSize {
        if isCompactDuoLayout {
            return CGSize(width: 296.0, height: Self.compactDuoHeight)
        }
        return CGSize(width: 404.0, height: Self.standardHeight)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if !isAnimatingSelectionIndicator {
            applySelectionIndicatorFrameImmediately()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            refreshIndicatorBorder()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshAllButtonStyles()
            refreshIndicatorBorder()
        }
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, !isHiddenForPushedContent, alpha > 0.01, isUserInteractionEnabled else {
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
        // Settings opens as a modal/single-pane sheet on iPad & Duo, so keep the underlying
        // active tab highlight intact unless the coordinator explicitly updates `selectedSection`.
        if section != .settings {
            setSelectedSection(section, animated: true)
        }
        onSelectTab?(section)
    }

    @objc private func handleSearchTap() {
        MarcoHaptics.selection()
        onSelectSearch?()
    }

    // MARK: - Layout Mode & Styling

    private func applyLayoutMode() {
        let gap: CGFloat = isCompactDuoLayout ? 8.0 : 10.0
        let vPad: CGFloat = isCompactDuoLayout ? 3.0 : 4.0
        let hPad: CGFloat = isCompactDuoLayout ? 4.0 : 5.0
        let radius: CGFloat = (isCompactDuoLayout ? Self.compactDuoHeight : Self.standardHeight) * 0.5

        glassContainerView.spacing = gap
        capsuleGapConstraint?.constant = gap
        tabsStackTopConstraint?.constant = vPad
        tabsStackBottomConstraint?.constant = -vPad
        tabsStackLeadingConstraint?.constant = hPad
        tabsStackTrailingConstraint?.constant = -hPad

        tabCapsuleSurface.cornerRadius = radius
        searchCapsuleSurface.cornerRadius = radius

        searchSquareWidthConstraint?.isActive = isCompactDuoLayout
        searchRegularMinWidthConstraint?.isActive = !isCompactDuoLayout

        refreshAllButtonStyles()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        if bounds.width > 1 && bounds.height > 1 {
            layoutIfNeeded()
            applySelectionIndicatorFrameImmediately()
        }
    }

    private func refreshAllButtonStyles() {
        let highlightedTab = effectiveHighlightedTabSection()
        for spec in Self.tabSpecs {
            guard let button = tabButtons[spec.section] else { continue }
            let isSelected = (spec.section == highlightedTab)
            configureTabButton(button, spec: spec, isSelected: isSelected)
        }
        configureSearchButton(isSelected: selectedSection == .search)
    }

    private func configureTabButton(_ button: UIButton, spec: TabSpec, isSelected: Bool) {
        let foreground: UIColor = isSelected ? Self.activeForegroundColor : MarcoColors.secondaryText
        let fontSize: CGFloat = isCompactDuoLayout ? 12.0 : 13.5
        let iconSize: CGFloat = isCompactDuoLayout ? 12.0 : 13.5
        let font = UIFont.systemFont(ofSize: fontSize, weight: isSelected ? .semibold : .medium)
        let imagePadding: CGFloat = isCompactDuoLayout ? 3.5 : 5.0
        let horizontalInset: CGFloat = isCompactDuoLayout ? 7.0 : 12.0
        let symbol = MarcoSymbols.image(
            spec.symbolName,
            pointSize: iconSize,
            weight: isSelected ? .semibold : .medium
        )

        button.isSelected = isSelected
        button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]

        if #available(iOS 15.0, *) {
            var attrTitle = AttributedString(spec.title)
            attrTitle.font = font
            var cfg = UIButton.Configuration.plain()
            cfg.attributedTitle = attrTitle
            cfg.titleLineBreakMode = .byClipping
            cfg.image = symbol
            cfg.imagePadding = imagePadding
            cfg.baseForegroundColor = foreground
            cfg.contentInsets = NSDirectionalEdgeInsets(
                top: 0.0,
                leading: horizontalInset,
                bottom: 0.0,
                trailing: horizontalInset
            )
            button.configuration = cfg
        } else {
            button.setTitle(spec.title, for: .normal)
            button.setTitleColor(foreground, for: .normal)
            button.tintColor = foreground
            button.titleLabel?.font = font
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.lineBreakMode = .byClipping
            button.setImage(symbol?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.contentEdgeInsets = UIEdgeInsets(
                top: 0.0,
                left: horizontalInset,
                bottom: 0.0,
                right: horizontalInset
            )
            let halfGap = imagePadding * 0.5
            button.imageEdgeInsets = UIEdgeInsets(top: 0.0, left: -halfGap, bottom: 0.0, right: halfGap)
            button.titleEdgeInsets = UIEdgeInsets(top: 0.0, left: halfGap, bottom: 0.0, right: -halfGap)
        }
    }

    private func configureSearchButton(isSelected: Bool) {
        let foreground: UIColor = isSelected ? Self.activeForegroundColor : MarcoColors.primaryText
        let iconSize: CGFloat = isCompactDuoLayout ? 14.5 : 14.0
        let font = UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .semibold : .medium)
        let symbol = MarcoSymbols.image(
            "magnifyingglass",
            pointSize: iconSize,
            weight: .semibold
        )
        let showTitle = !isCompactDuoLayout

        searchButton.isSelected = isSelected
        searchButton.accessibilityTraits = isSelected ? [.button, .selected] : [.button]

        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            if showTitle {
                var attrTitle = AttributedString("搜索")
                attrTitle.font = font
                cfg.attributedTitle = attrTitle
                cfg.titleLineBreakMode = .byClipping
            } else {
                cfg.attributedTitle = nil
            }
            cfg.image = symbol
            cfg.imagePadding = showTitle ? 5.0 : 0.0
            cfg.baseForegroundColor = foreground
            cfg.contentInsets = showTitle
                ? NSDirectionalEdgeInsets(top: 0.0, leading: 14.0, bottom: 0.0, trailing: 14.0)
                : .zero
            searchButton.configuration = cfg
        } else {
            searchButton.setTitle(showTitle ? "搜索" : nil, for: .normal)
            searchButton.setTitleColor(foreground, for: .normal)
            searchButton.tintColor = foreground
            searchButton.titleLabel?.font = font
            searchButton.titleLabel?.numberOfLines = 1
            searchButton.titleLabel?.lineBreakMode = .byClipping
            searchButton.setImage(symbol?.withRenderingMode(.alwaysTemplate), for: .normal)
            searchButton.contentEdgeInsets = showTitle
                ? UIEdgeInsets(top: 0.0, left: 14.0, bottom: 0.0, right: 14.0)
                : .zero
            if showTitle {
                searchButton.imageEdgeInsets = UIEdgeInsets(top: 0.0, left: -2.5, bottom: 0.0, right: 2.5)
                searchButton.titleEdgeInsets = UIEdgeInsets(top: 0.0, left: 2.5, bottom: 0.0, right: -2.5)
            } else {
                searchButton.imageEdgeInsets = .zero
                searchButton.titleEdgeInsets = .zero
            }
        }
    }

    private func refreshIndicatorBorder() {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        selectionIndicatorView.layer.borderWidth = 1.0 / max(scale, 1.0)
        selectionIndicatorView.layer.borderColor = Self.indicatorBorderColor
            .resolvedColor(with: traitCollection)
            .cgColor
    }

    // MARK: - Selection Indicator Geometry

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
        let frame = button.convert(button.bounds, to: tabCapsuleSurface.contentView)
        return (frame, frame.width > 1.0 && frame.height > 1.0 ? 1.0 : 0.0)
    }

    private func applySelectionIndicatorFrameImmediately() {
        let target = targetIndicatorFrame()
        selectionIndicatorView.frame = target.frame
        selectionIndicatorView.layer.cornerRadius = target.frame.height * 0.5
        selectionIndicatorView.alpha = target.alpha
    }

    private func updateSelectionIndicator(animated: Bool) {
        selectionAnimator?.stopAnimation(true)
        selectionAnimator = nil
        isAnimatingSelectionIndicator = false

        tabCapsuleSurface.contentView.layoutIfNeeded()
        let target = targetIndicatorFrame()

        let canAnimate = animated
            && !UIAccessibility.isReduceMotionEnabled
            && selectionIndicatorView.bounds.width > 1.0
            && target.frame.width > 1.0

        if canAnimate {
            isAnimatingSelectionIndicator = true
            let animator = UIViewPropertyAnimator(duration: 0.30, dampingRatio: 0.84) { [weak self] in
                guard let self else { return }
                self.selectionIndicatorView.frame = target.frame
                self.selectionIndicatorView.layer.cornerRadius = target.frame.height * 0.5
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
            selectionIndicatorView.layer.cornerRadius = target.frame.height * 0.5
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
