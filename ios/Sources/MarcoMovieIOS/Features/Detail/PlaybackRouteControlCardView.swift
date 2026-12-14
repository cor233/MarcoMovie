// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Unified 52pt Collapsible Playback Route Control Card (Depot · Source · Line)

import MarcoIOSCore
import UIKit

/// Pure UIKit unified compact routing bar shared by Stage 1 (`VideoDetailViewController`)
/// and Stage 2 (`SplitMiniPlayerViewController`).
///
/// - Collapsed state: exact `52pt` height horizontal header bar divided cleanly into 3 interactive segments:
///   `[仓库: xxx ▾] · [片源: xxx (N) ▾] · [线路: ● xxx ▾]`
/// - Tapping any segment smoothly spring-expands an inline drawer right below the 52pt bar with selectable pills.
/// - Selecting any depot / source / line fires its callback, updates the summary label, and auto-collapses back to `52pt`.
public final class PlaybackRouteControlCardView: UIView {
    public static let collapsedBarHeight: CGFloat = 52.0

    public enum Segment: Int, CaseIterable, Sendable {
        case depot = 0
        case source = 1
        case line = 2
    }

    // MARK: - Interactive Segment Control

    private final class SegmentTriggerControl: UIControl, UIPointerInteractionDelegate {
        private let captionLabel = UILabel()
        private let valueRow = UIStackView()
        private let dotLabel = UILabel()
        private let valueLabel = UILabel()
        private let chevronView = UIImageView()
        private let highlightBgView = UIView()

        private var isExpandedSegment: Bool = false
        private var isOverDarkBackdrop: Bool = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
            addInteraction(UIPointerInteraction(delegate: self))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func setup() {
            translatesAutoresizingMaskIntoConstraints = false
            backgroundColor = .clear
            isAccessibilityElement = true
            accessibilityTraits = .button

            highlightBgView.translatesAutoresizingMaskIntoConstraints = false
            highlightBgView.isUserInteractionEnabled = false
            highlightBgView.applyContinuousCorners(11)
            highlightBgView.alpha = 0
            addSubview(highlightBgView)

            captionLabel.translatesAutoresizingMaskIntoConstraints = false
            captionLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
            captionLabel.textAlignment = .center
            captionLabel.numberOfLines = 1
            captionLabel.lineBreakMode = .byTruncatingTail
            captionLabel.isUserInteractionEnabled = false

            dotLabel.translatesAutoresizingMaskIntoConstraints = false
            dotLabel.font = UIFont.systemFont(ofSize: 9.5, weight: .bold)
            dotLabel.isHidden = true
            dotLabel.isUserInteractionEnabled = false
            dotLabel.setContentHuggingPriority(.required, for: .horizontal)
            dotLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            valueLabel.translatesAutoresizingMaskIntoConstraints = false
            valueLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
            valueLabel.textAlignment = .center
            valueLabel.numberOfLines = 1
            valueLabel.lineBreakMode = .byTruncatingTail
            valueLabel.isUserInteractionEnabled = false
            valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            chevronView.translatesAutoresizingMaskIntoConstraints = false
            chevronView.image = MarcoSymbols.image("chevron.down", pointSize: 9.0, weight: .bold)?
                .withRenderingMode(.alwaysTemplate)
            chevronView.contentMode = .scaleAspectFit
            chevronView.isUserInteractionEnabled = false
            chevronView.setContentHuggingPriority(.required, for: .horizontal)
            chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

            valueRow.translatesAutoresizingMaskIntoConstraints = false
            valueRow.axis = .horizontal
            valueRow.alignment = .center
            valueRow.spacing = 3.0
            valueRow.isUserInteractionEnabled = false
            valueRow.addArrangedSubview(dotLabel)
            valueRow.addArrangedSubview(valueLabel)
            valueRow.addArrangedSubview(chevronView)

            let stack = UIStackView(arrangedSubviews: [captionLabel, valueRow])
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 2.0
            stack.isUserInteractionEnabled = false
            addSubview(stack)

            NSLayoutConstraint.activate([
                highlightBgView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                highlightBgView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
                highlightBgView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
                highlightBgView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),

                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),

                valueRow.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
                chevronView.widthAnchor.constraint(equalToConstant: 10),
                chevronView.heightAnchor.constraint(equalToConstant: 10),
            ])

            applyPalette()
        }

        func configure(
            caption: String,
            value: String,
            statusDot: (text: String, color: UIColor)? = nil,
            accessibilitySummary: String
        ) {
            captionLabel.text = caption
            valueLabel.text = value
            if let dot = statusDot {
                dotLabel.text = dot.text
                dotLabel.textColor = dot.color
                dotLabel.isHidden = false
            } else {
                dotLabel.isHidden = true
            }
            accessibilityLabel = accessibilitySummary
        }

        func setExpanded(_ expanded: Bool, animated: Bool) {
            isExpandedSegment = expanded
            let apply = {
                self.chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi) : .identity
                self.highlightBgView.alpha = expanded ? 1.0 : 0.0
                self.applyPalette()
            }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    usingSpringWithDamping: 0.84,
                    initialSpringVelocity: 0.2,
                    options: [.allowUserInteraction, .beginFromCurrentState],
                    animations: apply
                )
            } else {
                apply()
            }
        }

        func setOverDarkBackdrop(_ overDark: Bool) {
            guard isOverDarkBackdrop != overDark else { return }
            isOverDarkBackdrop = overDark
            applyPalette()
        }

        override var isHighlighted: Bool {
            didSet {
                alpha = isHighlighted ? 0.68 : 1.0
            }
        }

        override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
            super.traitCollectionDidChange(previousTraitCollection)
            if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
                applyPalette()
            }
        }

        private func applyPalette() {
            if isOverDarkBackdrop {
                highlightBgView.backgroundColor = UIColor.white.withAlphaComponent(0.18)
                captionLabel.textColor = isExpandedSegment
                    ? .white
                    : UIColor.white.withAlphaComponent(0.76)
                valueLabel.textColor = .white
                chevronView.tintColor = isExpandedSegment
                    ? .white
                    : UIColor.white.withAlphaComponent(0.82)
            } else {
                highlightBgView.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.12)
                captionLabel.textColor = isExpandedSegment
                    ? MarcoColors.accentTint
                    : MarcoColors.secondaryText
                valueLabel.textColor = isExpandedSegment
                    ? MarcoColors.accentTint
                    : MarcoColors.primaryText
                chevronView.tintColor = isExpandedSegment
                    ? MarcoColors.accentTint
                    : MarcoColors.secondaryText
            }
        }

        func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
            UIPointerStyle(effect: .highlight(UITargetedPreview(view: self)))
        }
    }

    // MARK: - Callbacks

    public var onSelectDepot: ((CmsDepot, SubscriptionEntry) -> Void)?
    public var onSelectDepotOption: ((AppStateStore.SelectableDepotOption) -> Void)?
    public var onSelectSource: ((WorkSourceRef) -> Void)?
    public var onSelectLine: ((Int) -> Void)?
    public var onOpenMultiDepotManager: (() -> Void)?
    public var onOpenDrivePriority: (() -> Void)?
    public var onExpansionChanged: ((Bool) -> Void)?

    // MARK: - Data State

    private var activeDepotSubscription: SubscriptionEntry?
    private var visibleDepots: [CmsDepot] = []
    private var depotOptions: [AppStateStore.SelectableDepotOption] = []
    private var selectedDepotOptionId: String = ""
    private var activeDepotName: String = "默认仓库"
    private var activeSiteName: String = ""
    private var isSwitchingDepot: Bool = false

    private var sources: [WorkSourceRef] = []
    private var activeSourceId: String = ""
    private var sourceLineCounts: [String: Int] = [:]
    private var isDiscoveringSources: Bool = false

    private var lines: [CmsLine] = []
    private var selectedLineIndex: Int = 0
    private var isResolvingLines: Bool = false
    private var isLoadingSelectedSourceLines: Bool = false
    private var loadingSourceName: String?
    private var placeholderLineTitle: String?
    private var loggedInDrives: Set<String> = []

    private var activeExpandedSegment: Segment?
    private var isOverDarkBackdrop: Bool = false

    // MARK: - Subviews & Constraints

    private let cardSurface = UIView()
    private let darkBackdropBlurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let headerBar = UIView()
    private let headerRowStack = UIStackView()
    private let depotSegmentControl = SegmentTriggerControl()
    private let dividerHolderOne = UIView()
    private let dividerHairlineOne = UIView()
    private let sourceSegmentControl = SegmentTriggerControl()
    private let dividerHolderTwo = UIView()
    private let dividerHairlineTwo = UIView()
    private let lineSegmentControl = SegmentTriggerControl()

    private let drawerContainer = UIView()
    private let drawerDivider = UIView()
    private let drawerHeaderStack = UIStackView()
    private let drawerSectionLabel = UILabel()
    private let drawerSpinner = UIActivityIndicatorView(style: .medium)
    private let drawerScrollView = UIScrollView()
    private let drawerPillsStack = UIStackView()

    private var drawerCollapsedHeightConstraint: NSLayoutConstraint!
    private var drawerExpandedHeightConstraint: NSLayoutConstraint!

    private static let expandedDrawerHeight: CGFloat = 74.0

    // MARK: - Init

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Testing API

    public var isExpandedForTesting: Bool {
        activeExpandedSegment != nil
    }

    public var activeExpandedSegmentForTesting: Segment? {
        activeExpandedSegment
    }

    public var collapsedBarHeightForTesting: CGFloat {
        headerBar.bounds.height > 1.0 ? headerBar.bounds.height : Self.collapsedBarHeight
    }

    public var renderedDepotOptionIdsForTesting: [String] {
        if !depotOptions.isEmpty {
            return depotOptions.map(\.id)
        }
        return visibleDepots.map(\.id)
    }

    public var renderedSourceIdsForTesting: [String] {
        sources.map(\.id)
    }

    public var renderedLineTitlesForTesting: [String] {
        lines.map(\.name)
    }

    public var isShowingLineLoadingIndicatorForTesting: Bool {
        activeExpandedSegment == .line && (isLoadingSelectedSourceLines || isResolvingLines) && lines.isEmpty
    }

    public func toggleSegmentForTesting(_ segment: Segment) {
        toggleSegment(segment, animated: false)
    }

    public func selectDepotOptionForTesting(at index: Int) {
        if depotOptions.indices.contains(index) {
            handleDepotOptionSelected(depotOptions[index], animated: false)
        } else if let sub = activeDepotSubscription, visibleDepots.indices.contains(index) {
            handleLegacyDepotSelected(visibleDepots[index], subscription: sub, animated: false)
        }
    }

    public func selectSourceForTesting(at index: Int) {
        guard sources.indices.contains(index) else { return }
        handleSourceSelected(sources[index], animated: false)
    }

    public func selectLineForTesting(at index: Int) {
        guard lines.indices.contains(index) else { return }
        selectedLineIndex = index
        refreshHeaderSummaries()
        collapse(animated: false)
        onSelectLine?(index)
    }

    // MARK: - Public Configuration

    private var lastDrawerRenderSignature: String = ""

    private func computeDrawerRenderSignature(for segment: Segment) -> String {
        switch segment {
        case .depot:
            let optSig = depotOptions.prefix(40).map { "\($0.id):\($0.title)" }.joined(separator: "|")
            let legSig = visibleDepots.prefix(40).map { "\($0.name):\($0.url)" }.joined(separator: "|")
            return "depot|\(isOverDarkBackdrop)|\(isSwitchingDepot)|\(selectedDepotOptionId)|\(activeDepotName)|\(optSig)|\(legSig)"
        case .source:
            let srcSig = sources.prefix(40).map { "\($0.id):\($0.sourceLabel):\(sourceLineCounts[$0.id] ?? -1)" }.joined(separator: "|")
            return "source|\(isOverDarkBackdrop)|\(isDiscoveringSources)|\(activeSourceId)|\(srcSig)"
        case .line:
            let lineSig = lines.prefix(40).map { "\($0.id):\($0.name):\($0.episodes.count):\($0.netdiskDriveKey ?? "")" }.joined(separator: "|")
            let drvSig = loggedInDrives.sorted().joined(separator: ",")
            return "line|\(isOverDarkBackdrop)|\(selectedLineIndex)|\(isLoadingSelectedSourceLines)|\(isResolvingLines)|\(loadingSourceName ?? "")|\(placeholderLineTitle ?? "")|\(drvSig)|\(lineSig)"
        }
    }

    public func setOverDarkBackdrop(_ overDark: Bool) {
        guard isOverDarkBackdrop != overDark else { return }
        isOverDarkBackdrop = overDark
        applySurfaceAppearance()
        depotSegmentControl.setOverDarkBackdrop(overDark)
        sourceSegmentControl.setOverDarkBackdrop(overDark)
        lineSegmentControl.setOverDarkBackdrop(overDark)
        if activeExpandedSegment != nil {
            lastDrawerRenderSignature = ""
            rebuildDrawerPills()
        }
    }

    public func configure(
        activeDepotSubscription: SubscriptionEntry?,
        visibleDepots: [CmsDepot],
        activeSiteName: String,
        isSwitchingDepot: Bool,
        sources: [WorkSourceRef],
        activeSourceId: String,
        sourceLineCounts: [String: Int] = [:],
        isDiscoveringSources: Bool,
        lines: [CmsLine],
        selectedLineIndex: Int,
        isResolvingLines: Bool,
        placeholderLineTitle: String? = nil,
        loggedInDrives: Set<String>,
        depotOptions: [AppStateStore.SelectableDepotOption] = [],
        selectedDepotOptionId: String = "",
        onSelectDepotOption: ((AppStateStore.SelectableDepotOption) -> Void)? = nil,
        loadingSourceName: String? = nil,
        isLoadingSelectedSourceLines: Bool = false
    ) {
        self.activeDepotSubscription = activeDepotSubscription
        self.visibleDepots = visibleDepots
        self.depotOptions = depotOptions
        if let onSelectDepotOption = onSelectDepotOption {
            self.onSelectDepotOption = onSelectDepotOption
        }
        self.activeSiteName = activeSiteName
        self.isSwitchingDepot = isSwitchingDepot

        if !depotOptions.isEmpty {
            let matchedOption = depotOptions.first(where: { $0.id == selectedDepotOptionId })
                ?? depotOptions.first(where: { $0.isActive })
                ?? depotOptions.first
            self.selectedDepotOptionId = matchedOption?.id ?? selectedDepotOptionId
            let optionTitle = matchedOption?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.activeDepotName = optionTitle.isEmpty ? "默认仓库" : optionTitle
        } else {
            self.selectedDepotOptionId = selectedDepotOptionId
            let rawDepotName = activeDepotSubscription?.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rawDepotName.isEmpty {
                self.activeDepotName = rawDepotName
            } else if let firstDepot = visibleDepots.first, !firstDepot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.activeDepotName = firstDepot.name
            } else {
                self.activeDepotName = "默认仓库"
            }
        }

        self.sources = sources
        self.activeSourceId = activeSourceId
        self.sourceLineCounts = sourceLineCounts
        self.isDiscoveringSources = isDiscoveringSources
        self.lines = lines
        self.selectedLineIndex = lines.isEmpty ? 0 : min(max(0, selectedLineIndex), lines.count - 1)
        self.isResolvingLines = isResolvingLines
        self.isLoadingSelectedSourceLines = isLoadingSelectedSourceLines
        self.loadingSourceName = loadingSourceName
        self.placeholderLineTitle = placeholderLineTitle
        self.loggedInDrives = loggedInDrives

        refreshHeaderSummaries()
        if let expanded = activeExpandedSegment {
            let nextSig = computeDrawerRenderSignature(for: expanded)
            if nextSig != lastDrawerRenderSignature {
                lastDrawerRenderSignature = nextSig
                rebuildDrawerPills()
            }
        }
    }

    public func collapse(animated: Bool = true) {
        guard activeExpandedSegment != nil else { return }
        setExpandedSegment(nil, animated: animated)
    }

    // MARK: - Hierarchy Setup

    private func setupHierarchy() {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        accessibilityIdentifier = "marco.route_card.container"

        cardSurface.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.applyContinuousCorners(16, clipsToBounds: true)
        addSubview(cardSurface)

        darkBackdropBlurView.translatesAutoresizingMaskIntoConstraints = false
        darkBackdropBlurView.isUserInteractionEnabled = false
        darkBackdropBlurView.isHidden = true
        cardSurface.addSubview(darkBackdropBlurView)

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.backgroundColor = .clear
        cardSurface.addSubview(headerBar)

        depotSegmentControl.accessibilityIdentifier = "marco.route_card.depot_segment"
        depotSegmentControl.addTarget(self, action: #selector(handleDepotSegmentTapped), for: .touchUpInside)

        sourceSegmentControl.accessibilityIdentifier = "marco.route_card.source_segment"
        sourceSegmentControl.addTarget(self, action: #selector(handleSourceSegmentTapped), for: .touchUpInside)

        lineSegmentControl.accessibilityIdentifier = "marco.route_card.line_segment"
        lineSegmentControl.addTarget(self, action: #selector(handleLineSegmentTapped), for: .touchUpInside)

        configureVerticalDivider(holder: dividerHolderOne, line: dividerHairlineOne)
        configureVerticalDivider(holder: dividerHolderTwo, line: dividerHairlineTwo)

        headerRowStack.translatesAutoresizingMaskIntoConstraints = false
        headerRowStack.axis = .horizontal
        headerRowStack.alignment = .fill
        headerRowStack.distribution = .fill
        headerRowStack.spacing = 0
        headerRowStack.addArrangedSubview(depotSegmentControl)
        headerRowStack.addArrangedSubview(dividerHolderOne)
        headerRowStack.addArrangedSubview(sourceSegmentControl)
        headerRowStack.addArrangedSubview(dividerHolderTwo)
        headerRowStack.addArrangedSubview(lineSegmentControl)
        headerBar.addSubview(headerRowStack)

        // Drawer container (0pt when collapsed, 74pt when expanded)
        drawerContainer.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.backgroundColor = .clear
        drawerContainer.clipsToBounds = true
        drawerContainer.isHidden = true
        drawerContainer.alpha = 0
        cardSurface.addSubview(drawerContainer)

        drawerDivider.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.addSubview(drawerDivider)

        drawerSectionLabel.translatesAutoresizingMaskIntoConstraints = false
        drawerSectionLabel.font = UIFont.systemFont(ofSize: 11.0, weight: .semibold)
        drawerSectionLabel.numberOfLines = 1

        drawerSpinner.translatesAutoresizingMaskIntoConstraints = false
        drawerSpinner.hidesWhenStopped = true
        drawerSpinner.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)

        drawerHeaderStack.translatesAutoresizingMaskIntoConstraints = false
        drawerHeaderStack.axis = .horizontal
        drawerHeaderStack.alignment = .center
        drawerHeaderStack.spacing = 6
        drawerHeaderStack.addArrangedSubview(drawerSectionLabel)
        drawerHeaderStack.addArrangedSubview(drawerSpinner)
        drawerHeaderStack.addArrangedSubview(UIView())
        drawerContainer.addSubview(drawerHeaderStack)

        drawerScrollView.translatesAutoresizingMaskIntoConstraints = false
        drawerScrollView.showsHorizontalScrollIndicator = false
        drawerScrollView.showsVerticalScrollIndicator = false
        drawerScrollView.alwaysBounceHorizontal = true
        drawerContainer.addSubview(drawerScrollView)

        drawerPillsStack.translatesAutoresizingMaskIntoConstraints = false
        drawerPillsStack.axis = .horizontal
        drawerPillsStack.alignment = .center
        drawerPillsStack.spacing = 8
        drawerScrollView.addSubview(drawerPillsStack)

        drawerCollapsedHeightConstraint = drawerContainer.heightAnchor.constraint(equalToConstant: 0)
        drawerCollapsedHeightConstraint.priority = .required
        drawerExpandedHeightConstraint = drawerContainer.heightAnchor.constraint(equalToConstant: Self.expandedDrawerHeight)
        drawerExpandedHeightConstraint.priority = .defaultHigh

        let headerHeight = headerBar.heightAnchor.constraint(equalToConstant: Self.collapsedBarHeight)
        headerHeight.priority = .required

        let eqSourceWidth = sourceSegmentControl.widthAnchor.constraint(equalTo: depotSegmentControl.widthAnchor, multiplier: 1.05)
        eqSourceWidth.priority = .defaultHigh
        let eqLineWidth = lineSegmentControl.widthAnchor.constraint(equalTo: depotSegmentControl.widthAnchor, multiplier: 1.12)
        eqLineWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            cardSurface.topAnchor.constraint(equalTo: topAnchor),
            cardSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardSurface.bottomAnchor.constraint(equalTo: bottomAnchor),

            darkBackdropBlurView.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            darkBackdropBlurView.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            darkBackdropBlurView.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            darkBackdropBlurView.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),

            headerBar.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            headerHeight,

            headerRowStack.topAnchor.constraint(equalTo: headerBar.topAnchor),
            headerRowStack.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerRowStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 4),
            headerRowStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -4),

            dividerHolderOne.widthAnchor.constraint(equalToConstant: 1),
            dividerHolderTwo.widthAnchor.constraint(equalToConstant: 1),
            eqSourceWidth,
            eqLineWidth,

            drawerContainer.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            drawerContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            drawerContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            drawerContainer.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),
            drawerCollapsedHeightConstraint,

            drawerDivider.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            drawerDivider.leadingAnchor.constraint(equalTo: drawerContainer.leadingAnchor, constant: 12),
            drawerDivider.trailingAnchor.constraint(equalTo: drawerContainer.trailingAnchor, constant: -12),
            drawerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            drawerHeaderStack.topAnchor.constraint(equalTo: drawerDivider.bottomAnchor, constant: 7),
            drawerHeaderStack.leadingAnchor.constraint(equalTo: drawerContainer.leadingAnchor, constant: 12),
            drawerHeaderStack.trailingAnchor.constraint(equalTo: drawerContainer.trailingAnchor, constant: -12),
            drawerHeaderStack.heightAnchor.constraint(equalToConstant: 16),

            drawerScrollView.topAnchor.constraint(equalTo: drawerHeaderStack.bottomAnchor, constant: 7),
            drawerScrollView.leadingAnchor.constraint(equalTo: drawerContainer.leadingAnchor),
            drawerScrollView.trailingAnchor.constraint(equalTo: drawerContainer.trailingAnchor),
            drawerScrollView.heightAnchor.constraint(equalToConstant: 36),

            drawerPillsStack.topAnchor.constraint(equalTo: drawerScrollView.topAnchor),
            drawerPillsStack.bottomAnchor.constraint(equalTo: drawerScrollView.bottomAnchor),
            drawerPillsStack.leadingAnchor.constraint(equalTo: drawerScrollView.leadingAnchor, constant: 12),
            drawerPillsStack.trailingAnchor.constraint(equalTo: drawerScrollView.trailingAnchor, constant: -12),
            drawerPillsStack.heightAnchor.constraint(equalTo: drawerScrollView.heightAnchor),
        ])

        applySurfaceAppearance()
        refreshHeaderSummaries()
    }

    private func configureVerticalDivider(holder: UIView, line: UIView) {
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.backgroundColor = .clear
        holder.isUserInteractionEnabled = false
        holder.setContentHuggingPriority(.required, for: .horizontal)
        holder.setContentCompressionResistancePriority(.required, for: .horizontal)

        line.translatesAutoresizingMaskIntoConstraints = false
        line.isUserInteractionEnabled = false
        holder.addSubview(line)

        NSLayoutConstraint.activate([
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            line.widthAnchor.constraint(equalToConstant: 0.5),
            line.heightAnchor.constraint(equalToConstant: 24.0),
        ])
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applySurfaceAppearance()
            if activeExpandedSegment != nil {
                rebuildDrawerPills()
            }
        }
    }

    private func applySurfaceAppearance() {
        if isOverDarkBackdrop {
            let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
            darkBackdropBlurView.isHidden = reduceTransparency
            cardSurface.backgroundColor = reduceTransparency
                ? UIColor(white: 0.08, alpha: 0.72)
                : UIColor(white: 1.0, alpha: 0.14)
            cardSurface.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.26))
            dividerHairlineOne.backgroundColor = UIColor.white.withAlphaComponent(0.24)
            dividerHairlineTwo.backgroundColor = UIColor.white.withAlphaComponent(0.24)
            drawerDivider.backgroundColor = UIColor.white.withAlphaComponent(0.18)
            drawerSectionLabel.textColor = UIColor.white.withAlphaComponent(0.82)
            drawerSpinner.color = .white
        } else {
            darkBackdropBlurView.isHidden = true
            cardSurface.backgroundColor = MarcoColors.cardSurface
            cardSurface.applyHairlineBorder(color: MarcoColors.hairlineBorder)
            dividerHairlineOne.backgroundColor = MarcoColors.separator
            dividerHairlineTwo.backgroundColor = MarcoColors.separator
            drawerDivider.backgroundColor = MarcoColors.separator
            drawerSectionLabel.textColor = MarcoColors.secondaryText
            drawerSpinner.color = MarcoColors.secondaryText
        }
    }

    // MARK: - Header Summaries

    private func refreshHeaderSummaries() {
        // Segment 0: Depot
        let depotDisplay = isSwitchingDepot ? "切换中…" : activeDepotName
        let depotCount = !depotOptions.isEmpty ? depotOptions.count : visibleDepots.count
        let depotCaption = depotCount > 1 ? "仓库 (\(depotCount))" : "仓库"
        depotSegmentControl.configure(
            caption: depotCaption,
            value: depotDisplay,
            statusDot: nil,
            accessibilitySummary: "仓库: \(depotDisplay)"
        )

        // Segment 1: Source (strictly scoped to selected depot)
        let activeSourceRef = sources.first(where: { $0.id == activeSourceId }) ?? sources.first
        let sourceName: String = {
            if let ref = activeSourceRef, !ref.sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ref.sourceLabel
            }
            if isDiscoveringSources {
                return "检索中…"
            }
            if !depotOptions.isEmpty && sources.isEmpty {
                return "暂无片源"
            }
            return activeSiteName.isEmpty ? "当前片源" : activeSiteName
        }()
        let sourceCount: Int = {
            if !sources.isEmpty { return sources.count }
            if !depotOptions.isEmpty { return 0 }
            return activeSiteName.isEmpty ? 0 : 1
        }()
        let sourceCaption = sourceCount > 0 ? "片源 (\(sourceCount))" : "片源"
        sourceSegmentControl.configure(
            caption: sourceCaption,
            value: sourceName,
            statusDot: nil,
            accessibilitySummary: "片源: \(sourceName) (\(sourceCount))"
        )

        // Segment 2: Line + netdisk login dot (`●` green if logged in or non-netdisk playable, `○` orange if netdisk not logged in)
        let activeLine: CmsLine? = lines.indices.contains(selectedLineIndex) ? lines[selectedLineIndex] : nil
        let lineDisplayName: String
        let dotSpec: (text: String, color: UIColor)?

        if let line = activeLine {
            lineDisplayName = line.name.isEmpty ? "默认线路" : line.name
            if let dk = line.netdiskDriveKey {
                let loggedIn = loggedInDrives.contains(dk.lowercased())
                dotSpec = loggedIn
                    ? ("●", MarcoColors.success)
                    : ("○", UIColor.systemOrange)
            } else {
                dotSpec = ("●", MarcoColors.success)
            }
        } else if isLoadingSelectedSourceLines {
            lineDisplayName = "加载线路中…"
            dotSpec = ("○", UIColor.systemOrange)
        } else if let placeholder = placeholderLineTitle, !placeholder.isEmpty {
            lineDisplayName = placeholder
            dotSpec = ("○", UIColor.systemOrange)
        } else if isResolvingLines {
            lineDisplayName = "正在展开剧集…"
            dotSpec = ("○", UIColor.systemOrange)
        } else {
            lineDisplayName = "暂无线路"
            dotSpec = nil
        }

        let dotAccessibilityPrefix = dotSpec.map { "\($0.text) " } ?? ""
        lineSegmentControl.configure(
            caption: lines.count > 1 ? "线路 (\(lines.count))" : "线路",
            value: lineDisplayName,
            statusDot: dotSpec,
            accessibilitySummary: "线路: \(dotAccessibilityPrefix)\(lineDisplayName)"
        )
    }

    // MARK: - Expansion / Collapse & Cascading State Machine

    @objc private func handleDepotSegmentTapped() {
        MarcoHaptics.selection()
        toggleSegment(.depot, animated: true)
    }

    @objc private func handleSourceSegmentTapped() {
        MarcoHaptics.selection()
        toggleSegment(.source, animated: true)
    }

    @objc private func handleLineSegmentTapped() {
        MarcoHaptics.selection()
        toggleSegment(.line, animated: true)
    }

    private func handleDepotOptionSelected(_ option: AppStateStore.SelectableDepotOption, animated: Bool) {
        let title = option.title.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedDepotOptionId = option.id
        activeDepotName = title.isEmpty ? "默认仓库" : title
        refreshHeaderSummaries()
        // Smoothly cascade Level 1 (.depot) -> Level 2 (.source) instead of collapsing!
        setExpandedSegment(.source, animated: animated)
        if let onSelectDepotOption = onSelectDepotOption {
            onSelectDepotOption(option)
        } else if let depot = option.depot {
            onSelectDepot?(depot, option.subscription)
        }
    }

    private func handleLegacyDepotSelected(_ depot: CmsDepot, subscription: SubscriptionEntry, animated: Bool) {
        let title = depot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        activeDepotName = title.isEmpty ? "子仓" : title
        refreshHeaderSummaries()
        // Smoothly cascade Level 1 (.depot) -> Level 2 (.source) instead of collapsing!
        setExpandedSegment(.source, animated: animated)
        onSelectDepot?(depot, subscription)
    }

    private func handleSourceSelected(_ ref: WorkSourceRef, animated: Bool) {
        let isDifferentSource = (activeSourceId != ref.id)
        activeSourceId = ref.id
        activeSiteName = ref.sourceLabel
        if isDifferentSource {
            lines = ref.video.lines
            selectedLineIndex = 0
            isLoadingSelectedSourceLines = ref.video.lines.isEmpty
            loadingSourceName = ref.video.lines.isEmpty ? ref.sourceLabel : nil
        }
        refreshHeaderSummaries()
        // Smoothly cascade Level 2 (.source) -> Level 3 (.line) instead of collapsing!
        setExpandedSegment(.line, animated: animated)
        onSelectSource?(ref)
    }

    private func toggleSegment(_ segment: Segment, animated: Bool) {
        if activeExpandedSegment == segment {
            setExpandedSegment(nil, animated: animated)
        } else {
            setExpandedSegment(segment, animated: animated)
        }
    }

    private func setExpandedSegment(_ next: Segment?, animated: Bool) {
        let wasExpanded = (activeExpandedSegment != nil)
        let willExpand = (next != nil)
        let segmentChanged = (activeExpandedSegment != next)
        activeExpandedSegment = next

        depotSegmentControl.setExpanded(next == .depot, animated: animated)
        sourceSegmentControl.setExpanded(next == .source, animated: animated)
        lineSegmentControl.setExpanded(next == .line, animated: animated)

        if let nextSegment = next {
            lastDrawerRenderSignature = computeDrawerRenderSignature(for: nextSegment)
            rebuildDrawerPills()
            if segmentChanged {
                drawerScrollView.setContentOffset(.zero, animated: false)
            }
            drawerContainer.isHidden = false
            drawerCollapsedHeightConstraint.isActive = false
            drawerExpandedHeightConstraint.isActive = true
        } else {
            lastDrawerRenderSignature = ""
            drawerExpandedHeightConstraint.isActive = false
            drawerCollapsedHeightConstraint.isActive = true
        }

        let performLayout = {
            self.drawerContainer.alpha = willExpand ? 1.0 : 0.0
            self.layoutIfNeeded()
            if let grandParent = self.superview?.superview {
                grandParent.layoutIfNeeded()
            } else {
                self.superview?.layoutIfNeeded()
            }
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.84,
                initialSpringVelocity: 0.25,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: performLayout,
                completion: { _ in
                    if self.activeExpandedSegment == nil {
                        self.drawerContainer.isHidden = true
                    }
                }
            )
        } else {
            performLayout()
            if !willExpand {
                drawerContainer.isHidden = true
            }
        }

        if wasExpanded != willExpand {
            onExpansionChanged?(willExpand)
        }
    }

    // MARK: - Inline Drawer Pill Builder

    private func rebuildDrawerPills() {
        for sub in drawerPillsStack.arrangedSubviews {
            drawerPillsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        guard let segment = activeExpandedSegment else {
            drawerSpinner.stopAnimating()
            return
        }

        switch segment {
        case .depot:
            let totalDepots = !depotOptions.isEmpty ? depotOptions.count : visibleDepots.count
            drawerSectionLabel.text = totalDepots == 0
                ? "多仓 / 换仓"
                : "切换仓库（\(totalDepots) 仓）"
            if isSwitchingDepot {
                drawerSpinner.startAnimating()
            } else {
                drawerSpinner.stopAnimating()
            }

            if !depotOptions.isEmpty {
                for (idx, option) in depotOptions.prefix(40).enumerated() {
                    let isSelected = !selectedDepotOptionId.isEmpty
                        ? (option.id == selectedDepotOptionId)
                        : option.isActive
                    let label = option.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "默认仓库"
                        : option.title
                    let pill = makeChipButton(
                        title: label,
                        isSelected: isSelected,
                        accentColor: MarcoColors.accentTint
                    ) { [weak self] in
                        guard let self = self else { return }
                        MarcoHaptics.selection()
                        self.handleDepotOptionSelected(option, animated: true)
                    }
                    pill.accessibilityIdentifier = "marco.route_card.depot_chip.\(idx)"
                    pill.isEnabled = !isSwitchingDepot
                    drawerPillsStack.addArrangedSubview(pill)
                }
            } else if let sub = activeDepotSubscription, !visibleDepots.isEmpty {
                let activeUrl = sub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let activeName = sub.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
                for (idx, depot) in visibleDepots.prefix(20).enumerated() {
                    let isSelected = (!activeUrl.isEmpty && depot.url == activeUrl)
                        || (!activeName.isEmpty && depot.name == activeName)
                    let pill = makeChipButton(
                        title: depot.name.isEmpty ? "子仓" : depot.name,
                        isSelected: isSelected,
                        accentColor: MarcoColors.accentTint
                    ) { [weak self] in
                        guard let self = self else { return }
                        MarcoHaptics.selection()
                        self.handleLegacyDepotSelected(depot, subscription: sub, animated: true)
                    }
                    pill.accessibilityIdentifier = "marco.route_card.depot_chip.\(idx)"
                    pill.isEnabled = !isSwitchingDepot
                    drawerPillsStack.addArrangedSubview(pill)
                }
            } else {
                let defaultPill = makeChipButton(
                    title: activeDepotName,
                    isSelected: true,
                    accentColor: MarcoColors.accentTint
                ) { [weak self] in
                    self?.collapse(animated: true)
                    self?.onOpenMultiDepotManager?()
                }
                drawerPillsStack.addArrangedSubview(defaultPill)
            }

            let managePill = makeUtilityPillButton(title: "多仓管理", symbolName: "folder") { [weak self] in
                MarcoHaptics.selection()
                self?.collapse(animated: true)
                self?.onOpenMultiDepotManager?()
            }
            drawerPillsStack.addArrangedSubview(managePill)

        case .source:
            if isDiscoveringSources {
                drawerSectionLabel.text = sources.isEmpty
                    ? "正在当前仓库检索片源…"
                    : "本仓匹配片源（共 \(sources.count) 源 · 检索中…）"
                drawerSpinner.startAnimating()
            } else {
                drawerSpinner.stopAnimating()
                if sources.isEmpty {
                    drawerSectionLabel.text = "当前仓库暂无匹配片源"
                } else {
                    drawerSectionLabel.text = sources.count > 1
                        ? "切换片源（共 \(sources.count) 源）"
                        : "当前片源"
                }
            }

            if sources.isEmpty {
                if isDiscoveringSources || isSwitchingDepot {
                    let loadingPill = makeInlineLoadingPill(text: "正在当前仓库检索片源…")
                    loadingPill.accessibilityIdentifier = "marco.route_card.source_loading_pill"
                    drawerPillsStack.addArrangedSubview(loadingPill)
                } else if !depotOptions.isEmpty {
                    let emptyChip = makeChipButton(
                        title: "当前仓库暂无匹配片源",
                        isSelected: false,
                        accentColor: MarcoColors.accentTint
                    ) {}
                    emptyChip.isEnabled = false
                    drawerPillsStack.addArrangedSubview(emptyChip)
                } else {
                    let currentChip = makeChipButton(
                        title: activeSiteName.isEmpty ? "检索中…" : activeSiteName,
                        isSelected: true,
                        accentColor: MarcoColors.accentTint
                    ) { [weak self] in
                        self?.setExpandedSegment(.line, animated: true)
                    }
                    drawerPillsStack.addArrangedSubview(currentChip)
                }
            } else {
                for (idx, ref) in sources.enumerated() {
                    let isSelected = ref.id == activeSourceId
                    var title = ref.sourceLabel
                    if let lineCount = sourceLineCounts[ref.id], lineCount > 0 {
                        title += " · \(lineCount)线"
                    } else if !ref.video.remarks.isEmpty {
                        let firstPart = ref.video.remarks.components(separatedBy: "·").first ?? ref.video.remarks
                        let shortRemark = String(firstPart.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
                            .trimmingCharacters(in: CharacterSet(charactersIn: " ·•/|-"))
                        if !shortRemark.isEmpty {
                            title += " · \(shortRemark)"
                        }
                    }
                    let chip = makeChipButton(
                        title: title,
                        isSelected: isSelected,
                        accentColor: MarcoColors.accentTint
                    ) { [weak self] in
                        guard let self = self else { return }
                        MarcoHaptics.selection()
                        self.handleSourceSelected(ref, animated: true)
                    }
                    chip.accessibilityIdentifier = "marco.route_card.source_chip.\(idx)"
                    drawerPillsStack.addArrangedSubview(chip)
                }
            }

        case .line:
            let sourceDisplay: String = {
                if let name = loadingSourceName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    return name
                }
                if let ref = sources.first(where: { $0.id == activeSourceId }), !ref.sourceLabel.isEmpty {
                    return ref.sourceLabel
                }
                return activeSiteName.isEmpty ? "当前片源" : activeSiteName
            }()
            let isLineLoading = (isLoadingSelectedSourceLines || isResolvingLines) && lines.isEmpty

            if isLineLoading {
                drawerSectionLabel.text = "正在加载「\(sourceDisplay)」线路…"
                drawerSpinner.startAnimating()
            } else {
                drawerSectionLabel.text = lines.count > 1
                    ? "选择播放线路（\(lines.count) 条）"
                    : "播放线路"
                if isResolvingLines {
                    drawerSpinner.startAnimating()
                } else {
                    drawerSpinner.stopAnimating()
                }
            }

            if isLineLoading {
                let loadingPill = makeInlineLoadingPill(text: "正在加载「\(sourceDisplay)」线路…")
                loadingPill.accessibilityIdentifier = "marco.route_card.line_loading_pill"
                drawerPillsStack.addArrangedSubview(loadingPill)
            } else if lines.isEmpty {
                let placeholder = makeChipButton(
                    title: placeholderLineTitle ?? "暂无可用线路",
                    isSelected: false,
                    accentColor: MarcoColors.accentTint
                ) {}
                placeholder.isEnabled = false
                drawerPillsStack.addArrangedSubview(placeholder)
            } else {
                for (idx, line) in lines.enumerated() {
                    let isSelected = (idx == selectedLineIndex)
                    let driveKey = line.netdiskDriveKey
                    var labelText = line.name
                    if let dk = driveKey {
                        let shortDrive = IOSDrivePrioritySheetViewController.driveShortName(for: dk)
                        let logged = loggedInDrives.contains(dk.lowercased())
                        let prefix = logged ? "● \(shortDrive)" : "○ \(shortDrive)"
                        if !labelText.contains(shortDrive) {
                            labelText = "\(prefix) · \(labelText)"
                        } else {
                            labelText = "\(logged ? "●" : "○") \(labelText)"
                        }
                    } else {
                        labelText = "● \(labelText)"
                    }
                    if !line.episodes.isEmpty {
                        labelText += "（\(line.episodes.count)集）"
                    }

                    let brandBg = driveKey.map { IOSDrivePrioritySheetViewController.driveBrandColor(for: $0) }
                        ?? MarcoColors.accentTint
                    let chip = makeChipButton(
                        title: labelText,
                        isSelected: isSelected,
                        accentColor: brandBg
                    ) { [weak self] in
                        guard let self = self else { return }
                        MarcoHaptics.selection()
                        self.selectedLineIndex = idx
                        self.refreshHeaderSummaries()
                        self.setExpandedSegment(nil, animated: true)
                        self.onSelectLine?(idx)
                    }
                    chip.accessibilityIdentifier = "marco.route_card.line_chip.\(idx)"
                    drawerPillsStack.addArrangedSubview(chip)
                }
            }

            let driveSortPill = makeUtilityPillButton(title: "网盘排序", symbolName: "arrow.up.arrow.down") { [weak self] in
                MarcoHaptics.selection()
                self?.collapse(animated: true)
                self?.onOpenDrivePriority?()
            }
            drawerPillsStack.addArrangedSubview(driveSortPill)
        }
    }

    private func makeInlineLoadingPill(text: String) -> UIView {
        let pill = UIView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.applyContinuousCorners(15)
        if isOverDarkBackdrop {
            pill.backgroundColor = UIColor.white.withAlphaComponent(0.14)
            pill.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.22))
        } else {
            pill.backgroundColor = MarcoColors.elevatedSurface
            pill.applyHairlineBorder()
        }

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = isOverDarkBackdrop ? .white : MarcoColors.accentTint
        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.startAnimating()

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = isOverDarkBackdrop ? UIColor.white.withAlphaComponent(0.92) : MarcoColors.secondaryText
        label.numberOfLines = 1

        let row = UIStackView(arrangedSubviews: [spinner, label])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        pill.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16),
        ])
        return pill
    }

    private func makeChipButton(
        title: String,
        isSelected: Bool,
        accentColor: UIColor,
        action: @escaping () -> Void
    ) -> UIButton {
        let chip = UIButton(type: .system)
        chip.setTitle(title, for: .normal)
        chip.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: isSelected ? .bold : .medium)
        if isSelected {
            chip.backgroundColor = accentColor
            chip.setTitleColor(.white, for: .normal)
        } else if isOverDarkBackdrop {
            chip.backgroundColor = UIColor.white.withAlphaComponent(0.12)
            chip.setTitleColor(.white, for: .normal)
            chip.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.20))
        } else {
            chip.backgroundColor = MarcoColors.elevatedSurface
            chip.setTitleColor(MarcoColors.primaryText, for: .normal)
            chip.applyHairlineBorder()
        }
        chip.applyContinuousCorners(15)
        chip.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        chip.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return chip
    }

    private func makeUtilityPillButton(
        title: String,
        symbolName: String,
        action: @escaping () -> Void
    ) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        let tint: UIColor = isOverDarkBackdrop ? .white : MarcoColors.accentTint
        btn.setImage(MarcoSymbols.image(symbolName, pointSize: 11.0, weight: .semibold), for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
        btn.tintColor = tint
        btn.setTitleColor(tint, for: .normal)
        btn.backgroundColor = isOverDarkBackdrop
            ? UIColor.white.withAlphaComponent(0.16)
            : MarcoColors.accentTint.withAlphaComponent(0.12)
        btn.applyContinuousCorners(15)
        btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
        btn.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }
}
