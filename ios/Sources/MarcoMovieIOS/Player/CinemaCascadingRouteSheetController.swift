// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Immersive Obsidian Liquid Glass Cascading Route Sheet (Depot -> Source -> Line)

import Foundation
import MarcoIOSCore
import UIKit

// MARK: - Selection Result Contract

public struct CinemaCascadingRouteSelection {
    public let depotOptionId: String
    public let site: CmsSite
    public let video: CmsVideo
    public let lines: [CmsLine]
    public let lineIndex: Int
    public let aggregatedSources: [WorkSourceRef]

    public init(
        depotOptionId: String,
        site: CmsSite,
        video: CmsVideo,
        lines: [CmsLine],
        lineIndex: Int,
        aggregatedSources: [WorkSourceRef]
    ) {
        self.depotOptionId = depotOptionId
        self.site = site
        self.video = video
        self.lines = lines
        self.lineIndex = lineIndex
        self.aggregatedSources = aggregatedSources
    }
}

// MARK: - Fullscreen Player Immersive Cascading Route Sheet

/// Immersive obsidian liquid glass modal sheet for `CinemaPlayerViewController` displaying all 3
/// strictly cascading levels on one unified cinema panel:
/// 1. **仓库（Depot）** — all enabled subscriptions & visible multi-depot sub-depots (`AppStateStore.SelectableDepotOption`)
/// 2. **本仓匹配片源（Source）** — strictly filtered to the selected depot (with bounded-concurrency-6 live search)
/// 3. **当前源对应线路（Line）** — strictly belonging to the selected source (with inline spinner while loading detail)
public final class CinemaCascadingRouteSheetController: UIViewController, UIScrollViewDelegate {
    // MARK: - Dependencies & State

    private let store: AppStateStore
    private let cmsClient: CmsClient
    private let storage: IOSStorageManager
    private let demoPreviewMode: Bool
    private let onSelectRoute: (CinemaCascadingRouteSelection) -> Void
    private let onDismiss: (() -> Void)?
    private var didNotifyDismiss: Bool = false

    private var depotOptions: [AppStateStore.SelectableDepotOption] = []
    private var selectedDepotOptionId: String
    private var depotSourcePools: [String: [WorkSourceRef]] = [:]
    private var searchedDepotOptionIds: Set<String> = []
    private var aggregatedSources: [WorkSourceRef]

    private var activeSite: CmsSite?
    private var activeVideo: CmsVideo
    private var activeSourceId: String
    private var activeLineIndex: Int
    private var sourceDetailCache: [String: CmsVideo] = [:]

    private var selectedSite: CmsSite?
    private var selectedVideo: CmsVideo
    private var selectedSourceId: String
    private var displayedLines: [CmsLine]

    private var isSwitchingDepot: Bool = false
    private var isDiscoveringSources: Bool = false
    private var isLoadingLines: Bool = false
    private var loadingSourceName: String = ""

    private var depotSwitchTask: Task<Void, Never>?
    private var depotSearchTask: Task<Void, Never>?
    private var lineDetailTask: Task<Void, Never>?

    // MARK: - Persistent View Maps & Incremental Render State

    private var depotChipButtonsById: [String: UIButton] = [:]
    private var renderedDepotIds: [String] = []
    private var depotPlaceholderChip: UIButton?

    private var sourceChipButtonsById: [String: UIButton] = [:]
    private var renderedSourceIds: [String] = []
    private var sourceRefsById: [String: WorkSourceRef] = [:]
    private var sourcePlaceholderView: UIView?
    private enum SourcePlaceholderKind: Equatable {
        case none
        case loading
        case empty
    }
    private var sourcePlaceholderKind: SourcePlaceholderKind = .none

    private var lineRowViewsByIndex: [Int: UIControl] = [:]
    private var linePlaceholderView: UIView?
    private enum LinePlaceholderKind: Equatable {
        case none
        case loading(String)
        case empty
    }
    private var linePlaceholderKind: LinePlaceholderKind = .none

    // MARK: - 350ms Coalesced Throttling & Scroll-State Deferral

    private static let backgroundCoalesceInterval: TimeInterval = 0.35
    private var backgroundUpdateCoalesceWorkItem: DispatchWorkItem?
    private var hasPendingCoalescedSourceUpdate: Bool = false
    private var hasPendingCoalescedLineUpdate: Bool = false
    private var hasPendingScrollDeferredSourceUpdate: Bool = false
    private var hasPendingScrollDeferredLineUpdate: Bool = false
    private var pendingDeferredAutoSelectSource: WorkSourceRef?

    private var isAnyScrollViewInteracting: Bool {
        scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
            || depotScrollView.isTracking || depotScrollView.isDragging || depotScrollView.isDecelerating
            || sourceScrollView.isTracking || sourceScrollView.isDragging || sourceScrollView.isDecelerating
    }

    // MARK: - UI Hierarchy

    private let glassBackdrop = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 0)
    private let obsidianTintView = UIView()
    private let headerBar = UIView()
    private let headerIconView = UIImageView()
    private let headerTitleLabel = UILabel()
    private let headerSubtitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let headerDivider = UIView()

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Section 1: Depot
    private let depotSectionView = UIView()
    private let depotHeaderLabel = UILabel()
    private let depotCountLabel = UILabel()
    private let depotSpinner = UIActivityIndicatorView(style: .medium)
    private let depotScrollView = UIScrollView()
    private let depotChipsStack = UIStackView()

    // Section 2: Source
    private let sourceSectionView = UIView()
    private let sourceHeaderLabel = UILabel()
    private let sourceCountLabel = UILabel()
    private let sourceSpinner = UIActivityIndicatorView(style: .medium)
    private let sourceScrollView = UIScrollView()
    private let sourceChipsStack = UIStackView()

    // Section 3: Line
    private let lineSectionView = UIView()
    private let lineHeaderLabel = UILabel()
    private let lineCountLabel = UILabel()
    private let lineSpinner = UIActivityIndicatorView(style: .medium)
    private let lineListStack = UIStackView()

    // MARK: - Init

    public init(
        store: AppStateStore = .shared,
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        currentVideo: CmsVideo,
        currentSite: CmsSite?,
        currentLines: [CmsLine],
        currentLineIndex: Int,
        aggregatedSources: [WorkSourceRef] = [],
        activeDepotIdentifier: String = "",
        demoPreviewMode: Bool = false,
        onDismiss: (() -> Void)? = nil,
        onSelectRoute: @escaping (CinemaCascadingRouteSelection) -> Void
    ) {
        self.store = store
        self.cmsClient = cmsClient
        self.storage = storage
        self.demoPreviewMode = demoPreviewMode
        self.onDismiss = onDismiss
        self.onSelectRoute = onSelectRoute

        var hydratedVideo = currentVideo
        if hydratedVideo.lines.isEmpty && !currentLines.isEmpty {
            hydratedVideo.lines = currentLines
        }
        self.activeSite = currentSite
        self.activeVideo = hydratedVideo
        self.selectedSite = currentSite
        self.selectedVideo = hydratedVideo
        self.displayedLines = hydratedVideo.lines
        self.activeLineIndex = hydratedVideo.lines.isEmpty
            ? 0
            : min(max(0, currentLineIndex), hydratedVideo.lines.count - 1)

        var mergedSources = aggregatedSources
        var initialSourceId = ""
        if let site = currentSite {
            let identity = WorkAggregationService.extractIdentity(from: hydratedVideo)
            let currentRef = WorkSourceRef(site: site, video: hydratedVideo, identity: identity)
            initialSourceId = currentRef.id
            if !mergedSources.contains(where: { $0.id == currentRef.id }) {
                mergedSources.insert(currentRef, at: 0)
            }
            if !hydratedVideo.lines.isEmpty {
                self.sourceDetailCache[currentRef.id] = hydratedVideo
            }
        }
        self.aggregatedSources = mergedSources
        self.activeSourceId = initialSourceId
        self.selectedSourceId = initialSourceId

        let allDepots = store.allSelectableDepotOptions()
        self.depotOptions = allDepots
        let resolvedDepotId: String = {
            if !activeDepotIdentifier.isEmpty, allDepots.contains(where: { $0.id == activeDepotIdentifier }) {
                return activeDepotIdentifier
            }
            if let site = currentSite, let opt = store.activeDepotOption(for: site) {
                return opt.id
            }
            return allDepots.first(where: { $0.isActive })?.id ?? allDepots.first?.id ?? ""
        }()
        self.selectedDepotOptionId = resolvedDepotId

        if !resolvedDepotId.isEmpty,
           let opt = allDepots.first(where: { $0.id == resolvedDepotId })
        {
            let depotSites = store.sitesInDepotOption(opt)
            let keys = Set(depotSites.map(\.key))
            let rawKeys = Set(depotSites.map(\.rawKey))
            let matched = mergedSources.filter { ref in
                if !keys.isEmpty {
                    return keys.contains(ref.site.key)
                        || (ref.site.subscriptionId == opt.subscriptionId && rawKeys.contains(ref.site.rawKey))
                }
                return ref.site.subscriptionId == opt.subscriptionId
            }
            if !matched.isEmpty {
                self.depotSourcePools[resolvedDepotId] = matched
            }
        }

        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        depotSwitchTask?.cancel()
        depotSearchTask?.cancel()
        lineDetailTask?.cancel()
        backgroundUpdateCoalesceWorkItem?.cancel()
    }

    // MARK: - Testing Hooks

    public var renderedDepotOptionIdsForTesting: [String] {
        depotOptions.map(\.id)
    }

    public var renderedSourceIdsForTesting: [String] {
        sourcesBelongingToSelectedDepot().map(\.id)
    }

    public var renderedLineTitlesForTesting: [String] {
        displayedLines.map(\.name)
    }

    public var isShowingLineLoadingIndicatorForTesting: Bool {
        isLoadingLines && displayedLines.isEmpty
    }

    public var depotChipViewIdentityCountForTesting: Int {
        depotChipButtonsById.count
    }

    public func depotChipObjectIdentifierForTesting(id: String) -> ObjectIdentifier? {
        depotChipButtonsById[id].map(ObjectIdentifier.init)
    }

    public func sourceChipObjectIdentifierForTesting(id: String) -> ObjectIdentifier? {
        sourceChipButtonsById[id].map(ObjectIdentifier.init)
    }

    public func lineRowObjectIdentifierForTesting(index: Int) -> ObjectIdentifier? {
        lineRowViewsByIndex[index].map(ObjectIdentifier.init)
    }

    public var hasDeferredScrollUpdatesForTesting: Bool {
        hasPendingScrollDeferredSourceUpdate || hasPendingScrollDeferredLineUpdate
    }

    public func selectDepotOptionForTesting(at index: Int) {
        loadViewIfNeeded()
        guard depotOptions.indices.contains(index) else { return }
        handleSelectDepotOption(depotOptions[index])
    }

    public func selectSourceForTesting(at index: Int) {
        loadViewIfNeeded()
        let scoped = sourcesBelongingToSelectedDepot()
        guard scoped.indices.contains(index) else { return }
        handleSelectSource(scoped[index])
    }

    public func selectLineForTesting(at index: Int) {
        loadViewIfNeeded()
        guard displayedLines.indices.contains(index) else { return }
        handleSelectLine(at: index, animatedDismiss: false)
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.accessibilityIdentifier = "marco.player.cascading_route_sheet"
        view.backgroundColor = .clear

        setupHierarchy()
        renderAllSections()
        triggerInitialDepotDiscoveryIfNeeded()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        overrideUserInterfaceStyle = .dark
        navigationController?.overrideUserInterfaceStyle = .dark
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || (navigationController?.isBeingDismissed ?? false) {
            backgroundUpdateCoalesceWorkItem?.cancel()
            backgroundUpdateCoalesceWorkItem = nil
            notifyDismissIfNeeded()
        }
    }

    private func notifyDismissIfNeeded() {
        guard !didNotifyDismiss else { return }
        didNotifyDismiss = true
        onDismiss?()
    }

    // MARK: - Hierarchy Setup

    private func setupHierarchy() {
        obsidianTintView.translatesAutoresizingMaskIntoConstraints = false
        obsidianTintView.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 0.90)
        view.addSubview(obsidianTintView)

        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        glassBackdrop.overrideUserInterfaceStyle = .dark
        view.addSubview(glassBackdrop)

        // Header Bar
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.backgroundColor = .clear
        view.addSubview(headerBar)

        headerIconView.translatesAutoresizingMaskIntoConstraints = false
        headerIconView.image = MarcoSymbols.image("square.3.stack.3d", pointSize: 16, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        headerIconView.tintColor = MarcoColors.accentTint
        headerIconView.contentMode = .scaleAspectFit

        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTitleLabel.text = "换仓 · 换源 · 换线"
        headerTitleLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        headerTitleLabel.textColor = .white

        headerSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerSubtitleLabel.text = activeVideo.title
        headerSubtitleLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        headerSubtitleLabel.textColor = UIColor.white.withAlphaComponent(0.64)
        headerSubtitleLabel.numberOfLines = 1
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail

        let titleStack = UIStackView(arrangedSubviews: [headerTitleLabel, headerSubtitleLabel])
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.axis = .vertical
        titleStack.spacing = 1

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityIdentifier = "marco.player.cascading_route_sheet.close"
        closeButton.accessibilityLabel = "关闭"
        closeButton.setImage(MarcoSymbols.image("xmark", pointSize: 13, weight: .bold), for: .normal)
        closeButton.tintColor = UIColor.white.withAlphaComponent(0.90)
        closeButton.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        closeButton.layer.cornerCurve = .continuous
        closeButton.layer.cornerRadius = 16
        closeButton.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)

        headerBar.addSubview(headerIconView)
        headerBar.addSubview(titleStack)
        headerBar.addSubview(closeButton)

        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        headerDivider.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        view.addSubview(headerDivider)

        // Scrollable 3-Section Body
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 18
        contentStack.alignment = .fill
        scrollView.addSubview(contentStack)

        setupDepotSection()
        setupSourceSection()
        setupLineSection()

        contentStack.addArrangedSubview(depotSectionView)
        contentStack.addArrangedSubview(sourceSectionView)
        contentStack.addArrangedSubview(lineSectionView)

        let contentWidth = contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        contentWidth.priority = .required

        NSLayoutConstraint.activate([
            obsidianTintView.topAnchor.constraint(equalTo: view.topAnchor),
            obsidianTintView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            obsidianTintView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            obsidianTintView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            glassBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
            glassBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            glassBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            glassBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            headerBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 52),

            headerIconView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 18),
            headerIconView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerIconView.widthAnchor.constraint(equalToConstant: 20),
            headerIconView.heightAnchor.constraint(equalToConstant: 20),

            titleStack.leadingAnchor.constraint(equalTo: headerIconView.trailingAnchor, constant: 10),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),
            titleStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -16),
            closeButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentWidth,
        ])
    }

    private func makeSectionHeader(
        titleLabel: UILabel,
        titleText: String,
        countLabel: UILabel,
        spinner: UIActivityIndicatorView
    ) -> UIStackView {
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = titleText
        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLabel.textColor = .white

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        countLabel.textColor = UIColor.white.withAlphaComponent(0.60)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.68, y: 0.68)

        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: [titleLabel, countLabel, spinner, spacer])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        return row
    }

    private func setupDepotSection() {
        depotSectionView.translatesAutoresizingMaskIntoConstraints = false
        depotSectionView.accessibilityIdentifier = "marco.player.cascading_route_sheet.depots"

        let header = makeSectionHeader(
            titleLabel: depotHeaderLabel,
            titleText: "1 · 仓库",
            countLabel: depotCountLabel,
            spinner: depotSpinner
        )

        depotScrollView.translatesAutoresizingMaskIntoConstraints = false
        depotScrollView.showsHorizontalScrollIndicator = false
        depotScrollView.alwaysBounceHorizontal = true
        depotScrollView.delegate = self

        depotChipsStack.translatesAutoresizingMaskIntoConstraints = false
        depotChipsStack.axis = .horizontal
        depotChipsStack.alignment = .center
        depotChipsStack.spacing = 8
        depotScrollView.addSubview(depotChipsStack)

        depotSectionView.addSubview(header)
        depotSectionView.addSubview(depotScrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: depotSectionView.topAnchor),
            header.leadingAnchor.constraint(equalTo: depotSectionView.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: depotSectionView.trailingAnchor, constant: -18),
            header.heightAnchor.constraint(equalToConstant: 20),

            depotScrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 9),
            depotScrollView.leadingAnchor.constraint(equalTo: depotSectionView.leadingAnchor),
            depotScrollView.trailingAnchor.constraint(equalTo: depotSectionView.trailingAnchor),
            depotScrollView.bottomAnchor.constraint(equalTo: depotSectionView.bottomAnchor),
            depotScrollView.heightAnchor.constraint(equalToConstant: 36),

            depotChipsStack.topAnchor.constraint(equalTo: depotScrollView.contentLayoutGuide.topAnchor),
            depotChipsStack.bottomAnchor.constraint(equalTo: depotScrollView.contentLayoutGuide.bottomAnchor),
            depotChipsStack.leadingAnchor.constraint(equalTo: depotScrollView.contentLayoutGuide.leadingAnchor, constant: 18),
            depotChipsStack.trailingAnchor.constraint(equalTo: depotScrollView.contentLayoutGuide.trailingAnchor, constant: -18),
            depotChipsStack.heightAnchor.constraint(equalTo: depotScrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    private func setupSourceSection() {
        sourceSectionView.translatesAutoresizingMaskIntoConstraints = false
        sourceSectionView.accessibilityIdentifier = "marco.player.cascading_route_sheet.sources"

        let header = makeSectionHeader(
            titleLabel: sourceHeaderLabel,
            titleText: "2 · 本仓匹配片源",
            countLabel: sourceCountLabel,
            spinner: sourceSpinner
        )

        sourceScrollView.translatesAutoresizingMaskIntoConstraints = false
        sourceScrollView.showsHorizontalScrollIndicator = false
        sourceScrollView.alwaysBounceHorizontal = true
        sourceScrollView.delegate = self

        sourceChipsStack.translatesAutoresizingMaskIntoConstraints = false
        sourceChipsStack.axis = .horizontal
        sourceChipsStack.alignment = .center
        sourceChipsStack.spacing = 8
        sourceScrollView.addSubview(sourceChipsStack)

        sourceSectionView.addSubview(header)
        sourceSectionView.addSubview(sourceScrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: sourceSectionView.topAnchor),
            header.leadingAnchor.constraint(equalTo: sourceSectionView.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: sourceSectionView.trailingAnchor, constant: -18),
            header.heightAnchor.constraint(equalToConstant: 20),

            sourceScrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 9),
            sourceScrollView.leadingAnchor.constraint(equalTo: sourceSectionView.leadingAnchor),
            sourceScrollView.trailingAnchor.constraint(equalTo: sourceSectionView.trailingAnchor),
            sourceScrollView.bottomAnchor.constraint(equalTo: sourceSectionView.bottomAnchor),
            sourceScrollView.heightAnchor.constraint(equalToConstant: 36),

            sourceChipsStack.topAnchor.constraint(equalTo: sourceScrollView.contentLayoutGuide.topAnchor),
            sourceChipsStack.bottomAnchor.constraint(equalTo: sourceScrollView.contentLayoutGuide.bottomAnchor),
            sourceChipsStack.leadingAnchor.constraint(equalTo: sourceScrollView.contentLayoutGuide.leadingAnchor, constant: 18),
            sourceChipsStack.trailingAnchor.constraint(equalTo: sourceScrollView.contentLayoutGuide.trailingAnchor, constant: -18),
            sourceChipsStack.heightAnchor.constraint(equalTo: sourceScrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    private func setupLineSection() {
        lineSectionView.translatesAutoresizingMaskIntoConstraints = false
        lineSectionView.accessibilityIdentifier = "marco.player.cascading_route_sheet.lines"

        let header = makeSectionHeader(
            titleLabel: lineHeaderLabel,
            titleText: "3 · 当前源对应线路",
            countLabel: lineCountLabel,
            spinner: lineSpinner
        )

        lineListStack.translatesAutoresizingMaskIntoConstraints = false
        lineListStack.axis = .vertical
        lineListStack.spacing = 8
        lineListStack.alignment = .fill

        lineSectionView.addSubview(header)
        lineSectionView.addSubview(lineListStack)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: lineSectionView.topAnchor),
            header.leadingAnchor.constraint(equalTo: lineSectionView.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: lineSectionView.trailingAnchor, constant: -18),
            header.heightAnchor.constraint(equalToConstant: 20),

            lineListStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            lineListStack.leadingAnchor.constraint(equalTo: lineSectionView.leadingAnchor, constant: 18),
            lineListStack.trailingAnchor.constraint(equalTo: lineSectionView.trailingAnchor, constant: -18),
            lineListStack.bottomAnchor.constraint(equalTo: lineSectionView.bottomAnchor),
        ])
    }

    // MARK: - Strict Depot Filtering & Cascading State Machine

    private func resolvedSelectedDepotOption() -> AppStateStore.SelectableDepotOption? {
        guard !depotOptions.isEmpty else { return nil }
        if !selectedDepotOptionId.isEmpty,
           let matched = depotOptions.first(where: { $0.id == selectedDepotOptionId })
        {
            return matched
        }
        if let site = selectedSite ?? activeSite, let activeOpt = store.activeDepotOption(for: site) {
            selectedDepotOptionId = activeOpt.id
            return activeOpt
        }
        let fallback = depotOptions.first(where: { $0.isActive }) ?? depotOptions.first
        if let id = fallback?.id {
            selectedDepotOptionId = id
        }
        return fallback
    }

    private func sourcesBelongingToSelectedDepot() -> [WorkSourceRef] {
        guard let option = resolvedSelectedDepotOption() else {
            if aggregatedSources.isEmpty, let site = activeSite {
                let id = WorkAggregationService.extractIdentity(from: activeVideo)
                return [WorkSourceRef(site: site, video: activeVideo, identity: id)]
            }
            return aggregatedSources
        }

        let depotSites = store.sitesInDepotOption(option)
        let depotSiteKeys = Set(depotSites.map(\.key))
        let depotRawKeys = Set(depotSites.map(\.rawKey))

        var combined: [WorkSourceRef] = []
        var seenIds = Set<String>()
        if let pooled = depotSourcePools[option.id] {
            for ref in pooled where seenIds.insert(ref.id).inserted {
                combined.append(ref)
            }
        }
        for ref in aggregatedSources where seenIds.insert(ref.id).inserted {
            combined.append(ref)
        }

        return combined.filter { ref in
            if !depotSiteKeys.isEmpty {
                if depotSiteKeys.contains(ref.site.key) { return true }
                if ref.site.subscriptionId == option.subscriptionId && depotRawKeys.contains(ref.site.rawKey) {
                    return true
                }
                return false
            }
            if option.depot != nil && !option.isActive {
                return depotSourcePools[option.id]?.contains(where: { $0.id == ref.id }) ?? false
            }
            return ref.site.subscriptionId == option.subscriptionId
        }
    }

    @discardableResult
    private func recordSourceIntoDepotPools(
        _ ref: WorkSourceRef,
        preferredDepotOptionId: String? = nil
    ) -> Bool {
        var changed = false
        if !aggregatedSources.contains(where: { $0.id == ref.id }) {
            aggregatedSources.append(ref)
            changed = true
        }
        let targetId: String? = {
            if let preferred = preferredDepotOptionId, !preferred.isEmpty { return preferred }
            if let matched = store.activeDepotOption(for: ref.site) { return matched.id }
            return selectedDepotOptionId.isEmpty ? nil : selectedDepotOptionId
        }()
        if let depotId = targetId, !depotId.isEmpty {
            var pool = depotSourcePools[depotId] ?? []
            if !pool.contains(where: { $0.id == ref.id }) {
                pool.append(ref)
                depotSourcePools[depotId] = pool
                changed = true
            }
        }
        return changed
    }

    private func triggerInitialDepotDiscoveryIfNeeded() {
        guard !demoPreviewMode else { return }
        guard let option = resolvedSelectedDepotOption() else { return }
        let currentSources = sourcesBelongingToSelectedDepot()
        if currentSources.count <= 1 && !searchedDepotOptionIds.contains(option.id) {
            let depotSites = store.sitesInDepotOption(option)
            if !depotSites.isEmpty {
                searchSourcesInDepot(option: option, depotSites: depotSites, autoSelectFirstHit: currentSources.isEmpty)
            }
        }
    }

    private func handleSelectDepotOption(_ option: AppStateStore.SelectableDepotOption) {
        MarcoHaptics.selection()
        let didChangeDepot = (selectedDepotOptionId != option.id)
        selectedDepotOptionId = option.id
        depotSwitchTask?.cancel()
        depotSearchTask?.cancel()
        lineDetailTask?.cancel()
        cancelPendingBackgroundCoalescing(clearDeferred: true)

        let cachedSites = store.sitesInDepotOption(option)
        let existingSources = sourcesBelongingToSelectedDepot()
        isSwitchingDepot = cachedSites.isEmpty && !option.isActive
        if existingSources.isEmpty && !demoPreviewMode {
            isDiscoveringSources = true
            displayedLines = []
            selectedSourceId = ""
            selectedSite = nil
            isLoadingLines = false
        }
        renderDepotSection()
        renderSourceSection(resetScrollPositionIfRebuilt: didChangeDepot)
        renderLineSection()

        let storeRef = store
        depotSwitchTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let depotSites = try await marcoWithHardTimeout(
                    seconds: 6.5,
                    timeoutError: MarcoError.networkFailure("切换仓库超时（6.5s），请稍后重试或检查网络。")
                ) {
                    try await storeRef.activateDepotOption(option)
                }
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self, self.selectedDepotOptionId == option.id else { return }
                    self.isSwitchingDepot = false
                    let scoped = self.sourcesBelongingToSelectedDepot()
                    if !scoped.isEmpty {
                        self.depotSourcePools[option.id] = scoped
                    }
                    self.renderDepotSection()
                    self.renderSourceSection()

                    if self.demoPreviewMode {
                        self.isDiscoveringSources = false
                        if let first = scoped.first {
                            self.handleSelectSource(first)
                        } else {
                            self.renderSourceSection()
                            self.renderLineSection()
                        }
                        return
                    }

                    if scoped.isEmpty || !self.searchedDepotOptionIds.contains(option.id) {
                        self.searchSourcesInDepot(
                            option: option,
                            depotSites: depotSites,
                            autoSelectFirstHit: scoped.isEmpty || !scoped.contains(where: { $0.id == self.selectedSourceId })
                        )
                    } else {
                        self.isDiscoveringSources = false
                        if !scoped.contains(where: { $0.id == self.selectedSourceId }), let first = scoped.first {
                            self.handleSelectSource(first)
                        } else {
                            self.renderSourceSection()
                            self.renderLineSection()
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSwitchingDepot = false
                    self.isDiscoveringSources = false
                    self.renderDepotSection()
                    self.renderSourceSection()
                    self.renderLineSection()
                    let alert = UIAlertController(
                        title: "切换仓库失败",
                        message: error.localizedDescription,
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "好的", style: .default))
                    MarcoModalPresenter.topPresenter(from: self).present(alert, animated: true)
                }
            }
        }
    }

    private func searchSourcesInDepot(
        option: AppStateStore.SelectableDepotOption,
        depotSites: [CmsSite],
        autoSelectFirstHit: Bool
    ) {
        let query = CspBridge.searchTitleForVideo(activeVideo)
        guard !query.isEmpty else {
            isDiscoveringSources = false
            renderSourceSectionIfNotScrolling()
            return
        }

        let targetIdentity = WorkAggregationService.extractIdentity(from: activeVideo)
        let existingKeys = Set((depotSourcePools[option.id] ?? []).map(\.siteIdentityKey))
        let searchableSites = depotSites.filter { site in
            site.supported
                && site.searchable
                && !site.isBannerNoticeSite
                && !site.isPickerHiddenUtilitySite
                && !site.isDoubanSearchUtilitySite
                && !CuratedDiscoveryService.isCuratedSite(site)
                && (site.isEffectivelyPrivate == store.isPrivacySpaceUnlocked)
                && !existingKeys.contains("\(site.subscriptionId):\(site.key)")
        }

        guard !searchableSites.isEmpty else {
            searchedDepotOptionIds.insert(option.id)
            isDiscoveringSources = false
            renderSourceSectionIfNotScrolling()
            return
        }

        isDiscoveringSources = true
        renderSourceSectionIfNotScrolling()

        let cappedSites = Array(searchableSites.prefix(18))
        let client = cmsClient
        let storageRef = storage
        let targetDepotId = option.id

        depotSearchTask?.cancel()
        depotSearchTask = Task { [weak self] in
            var didSelectInitial = !autoSelectFirstHit
            await withTaskGroup(of: [WorkSourceRef].self) { group in
                var nextIdx = 0
                let maxConcurrent = 6

                func enqueue() {
                    guard nextIdx < cappedSites.count else { return }
                    let site = cappedSites[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        guard let hits = await Self.searchSiteWithTimeout(
                            site: site,
                            keyword: query,
                            timeoutSeconds: 3.5,
                            cmsClient: client,
                            storage: storageRef
                        ) else {
                            return []
                        }
                        var refs: [WorkSourceRef] = []
                        for hit in hits {
                            let candId = WorkAggregationService.extractIdentity(from: hit)
                            if WorkAggregationService.isSameWorkIdentity(targetIdentity, candId) {
                                refs.append(WorkSourceRef(site: site, video: hit, identity: candId))
                            }
                        }
                        return refs
                    }
                }

                for _ in 0..<min(maxConcurrent, cappedSites.count) { enqueue() }

                for await refs in group {
                    if Task.isCancelled { break }
                    if !refs.isEmpty {
                        let shouldPickFirst = !didSelectInitial
                        let pickedNow: Bool = await MainActor.run { [weak self] in
                            guard let self = self, self.selectedDepotOptionId == targetDepotId else { return false }
                            var addedAny = false
                            var firstNew: WorkSourceRef?
                            for ref in refs {
                                if self.recordSourceIntoDepotPools(ref, preferredDepotOptionId: targetDepotId) {
                                    addedAny = true
                                    if firstNew == nil {
                                        firstNew = ref
                                    }
                                }
                            }
                            if shouldPickFirst, let candidate = firstNew ?? self.sourcesBelongingToSelectedDepot().first {
                                if self.isAnyScrollViewInteracting {
                                    self.hasPendingScrollDeferredSourceUpdate = true
                                    self.hasPendingScrollDeferredLineUpdate = true
                                    self.pendingDeferredAutoSelectSource = candidate
                                } else {
                                    self.handleSelectSource(candidate)
                                }
                                return true
                            }
                            if addedAny {
                                self.scheduleCoalescedBackgroundUpdate(sourceChanged: true, lineChanged: false)
                            }
                            return false
                        }
                        if pickedNow {
                            didSelectInitial = true
                        }
                    }
                    enqueue()
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if !Task.isCancelled {
                    self.searchedDepotOptionIds.insert(targetDepotId)
                }
                if self.selectedDepotOptionId == targetDepotId {
                    self.isDiscoveringSources = false
                    if self.isAnyScrollViewInteracting {
                        self.hasPendingScrollDeferredSourceUpdate = true
                        self.hasPendingCoalescedSourceUpdate = false
                    } else {
                        self.hasPendingCoalescedSourceUpdate = false
                        self.hasPendingScrollDeferredSourceUpdate = false
                        self.renderSourceSection()
                    }
                }
            }
        }
    }

    private func handleSelectSource(_ ref: WorkSourceRef) {
        MarcoHaptics.selection()
        lineDetailTask?.cancel()
        hasPendingCoalescedLineUpdate = false
        hasPendingScrollDeferredLineUpdate = false
        pendingDeferredAutoSelectSource = nil

        selectedSourceId = ref.id
        selectedSite = ref.site
        loadingSourceName = ref.sourceLabel

        let cachedDetail = sourceDetailCache[ref.id]
        let candidateVideo = cachedDetail ?? ref.video
        if !candidateVideo.lines.isEmpty {
            let sorted = sortLinesByPreference(candidateVideo.lines)
            var hydrated = candidateVideo
            hydrated.lines = sorted
            selectedVideo = hydrated
            sourceDetailCache[ref.id] = hydrated
            displayedLines = sorted
            isLoadingLines = false
            renderSourceSection()
            renderLineSection()
            return
        }

        selectedVideo = candidateVideo
        displayedLines = []
        isLoadingLines = true
        renderSourceSection()
        renderLineSection()

        let targetSourceId = ref.id
        let targetSite = ref.site
        let targetVideo = ref.video
        let client = cmsClient
        let storageRef = storage

        lineDetailTask = Task { [weak self] in
            var stage1: CmsVideo?
            do {
                stage1 = try await client.fetchDetailFastTwoStage(
                    site: targetSite,
                    video: targetVideo,
                    storage: storageRef,
                    primaryLimit: 1,
                    stage1TimeoutSeconds: 1.4,
                    onRemainingExpanded: { [weak self] merged in
                        Task { @MainActor [weak self] in
                            guard let self = self, self.selectedSourceId == targetSourceId else { return }
                            var sortedVideo = merged
                            sortedVideo.lines = self.sortLinesByPreference(merged.lines)
                            self.sourceDetailCache[targetSourceId] = sortedVideo
                            self.selectedVideo = sortedVideo
                            self.displayedLines = sortedVideo.lines
                            self.isLoadingLines = false
                            self.scheduleCoalescedBackgroundUpdate(sourceChanged: true, lineChanged: true)
                        }
                    }
                )
            } catch {
                stage1 = nil
            }

            if stage1 == nil || stage1?.lines.isEmpty == true {
                if let recovered = try? await client.fetchDetailWithSameSiteRecovery(
                    site: targetSite,
                    video: targetVideo,
                    storage: storageRef
                ) {
                    stage1 = recovered
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self, self.selectedSourceId == targetSourceId else { return }
                self.isLoadingLines = false
                if var hydrated = stage1, !hydrated.lines.isEmpty {
                    hydrated.lines = self.sortLinesByPreference(hydrated.lines)
                    self.sourceDetailCache[targetSourceId] = hydrated
                    self.selectedVideo = hydrated
                    self.displayedLines = hydrated.lines
                }
                if self.isAnyScrollViewInteracting {
                    self.hasPendingScrollDeferredSourceUpdate = true
                    self.hasPendingScrollDeferredLineUpdate = true
                } else {
                    self.hasPendingCoalescedLineUpdate = false
                    self.hasPendingScrollDeferredLineUpdate = false
                    self.renderSourceSection()
                    self.renderLineSection()
                }
            }
        }
    }

    private func handleSelectLine(at index: Int, animatedDismiss: Bool) {
        guard displayedLines.indices.contains(index),
              let site = selectedSite ?? activeSite
        else { return }
        MarcoHaptics.medium()

        activeSourceId = selectedSourceId
        activeLineIndex = index
        renderLineSection()

        var finalVideo = selectedVideo
        finalVideo.lines = displayedLines
        let selection = CinemaCascadingRouteSelection(
            depotOptionId: selectedDepotOptionId,
            site: site,
            video: finalVideo,
            lines: displayedLines,
            lineIndex: index,
            aggregatedSources: aggregatedSources
        )
        onSelectRoute(selection)
        if presentingViewController != nil {
            dismiss(animated: animatedDismiss)
        }
    }

    // MARK: - 350ms Coalesced Throttling & UIScrollViewDelegate Deferral

    private func cancelPendingBackgroundCoalescing(clearDeferred: Bool) {
        backgroundUpdateCoalesceWorkItem?.cancel()
        backgroundUpdateCoalesceWorkItem = nil
        hasPendingCoalescedSourceUpdate = false
        hasPendingCoalescedLineUpdate = false
        if clearDeferred {
            hasPendingScrollDeferredSourceUpdate = false
            hasPendingScrollDeferredLineUpdate = false
            pendingDeferredAutoSelectSource = nil
        }
    }

    private func renderSourceSectionIfNotScrolling() {
        if isAnyScrollViewInteracting {
            hasPendingScrollDeferredSourceUpdate = true
        } else {
            renderSourceSection()
        }
    }

    private func scheduleCoalescedBackgroundUpdate(sourceChanged: Bool, lineChanged: Bool) {
        if sourceChanged {
            hasPendingCoalescedSourceUpdate = true
        }
        if lineChanged {
            hasPendingCoalescedLineUpdate = true
        }
        guard backgroundUpdateCoalesceWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.backgroundUpdateCoalesceWorkItem = nil
            self.flushCoalescedBackgroundUpdates()
        }
        backgroundUpdateCoalesceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.backgroundCoalesceInterval, execute: work)
    }

    private func flushCoalescedBackgroundUpdates() {
        let pendingSource = hasPendingCoalescedSourceUpdate || hasPendingScrollDeferredSourceUpdate
        let pendingLine = hasPendingCoalescedLineUpdate || hasPendingScrollDeferredLineUpdate
        guard pendingSource || pendingLine || pendingDeferredAutoSelectSource != nil else { return }

        if isAnyScrollViewInteracting {
            if pendingSource {
                hasPendingScrollDeferredSourceUpdate = true
            }
            if pendingLine {
                hasPendingScrollDeferredLineUpdate = true
            }
            hasPendingCoalescedSourceUpdate = false
            hasPendingCoalescedLineUpdate = false
            return
        }

        hasPendingCoalescedSourceUpdate = false
        hasPendingCoalescedLineUpdate = false
        hasPendingScrollDeferredSourceUpdate = false
        hasPendingScrollDeferredLineUpdate = false

        if let deferredPick = pendingDeferredAutoSelectSource {
            pendingDeferredAutoSelectSource = nil
            handleSelectSource(deferredPick)
            return
        }

        if pendingSource {
            renderSourceSection()
        }
        if pendingLine {
            renderLineSection()
        }
    }

    private func flushScrollDeferredUpdatesIfReady() {
        guard !isAnyScrollViewInteracting else { return }
        guard hasPendingScrollDeferredSourceUpdate
            || hasPendingScrollDeferredLineUpdate
            || pendingDeferredAutoSelectSource != nil
        else { return }
        let needSource = hasPendingScrollDeferredSourceUpdate
        let needLine = hasPendingScrollDeferredLineUpdate
        hasPendingScrollDeferredSourceUpdate = false
        hasPendingScrollDeferredLineUpdate = false
        if let deferredPick = pendingDeferredAutoSelectSource {
            pendingDeferredAutoSelectSource = nil
            handleSelectSource(deferredPick)
            return
        }
        if needSource {
            renderSourceSection()
        }
        if needLine {
            renderLineSection()
        }
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate && !isAnyScrollViewInteracting {
            flushScrollDeferredUpdatesIfReady()
        }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if !isAnyScrollViewInteracting {
            flushScrollDeferredUpdatesIfReady()
        }
    }

    private func sortLinesByPreference(_ rawLines: [CmsLine]) -> [CmsLine] {
        let prefs = storage.preferences()
        let loggedIn = Set(storage.loggedInNetdiskDrives().map { $0.lowercased() })
        return CmsClient.sortLinesByNetdiskPreference(
            rawLines,
            driveOrder: prefs.netdiskDriveOrder,
            loggedInDrives: loggedIn,
            prioritizeLoggedIn: prefs.prioritizeLoggedInDrives,
            preferredQuality: prefs.preferredQuality
        )
    }

    private nonisolated static func searchSiteWithTimeout(
        site: CmsSite,
        keyword: String,
        timeoutSeconds: Double,
        cmsClient: CmsClient,
        storage: IOSStorageManager
    ) async -> [CmsVideo]? {
        try? await marcoWithHardTimeout(
            seconds: max(0.5, timeoutSeconds),
            timeoutError: URLError(.timedOut)
        ) {
            try await cmsClient.search(site: site, keyword: keyword, page: 1, storage: storage)
        }
    }

    // MARK: - In-Place Incremental Section Rendering

    private func renderAllSections() {
        renderDepotSection()
        renderSourceSection()
        renderLineSection()
    }

    private func renderDepotSection() {
        let nextCountText = depotOptions.isEmpty ? "默认" : "\(depotOptions.count) 仓"
        if depotCountLabel.text != nextCountText {
            depotCountLabel.text = nextCountText
        }
        if isSwitchingDepot {
            if !depotSpinner.isAnimating { depotSpinner.startAnimating() }
        } else if depotSpinner.isAnimating {
            depotSpinner.stopAnimating()
        }

        UIView.performWithoutAnimation {
            if depotOptions.isEmpty {
                if !renderedDepotIds.isEmpty {
                    for id in renderedDepotIds {
                        if let btn = depotChipButtonsById[id] {
                            depotChipsStack.removeArrangedSubview(btn)
                            btn.removeFromSuperview()
                        }
                    }
                    depotChipButtonsById.removeAll()
                    renderedDepotIds.removeAll()
                }
                let fallbackName = activeSite?.group.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let fallbackTitle = fallbackName.isEmpty ? "默认仓库" : fallbackName
                if let existingPlaceholder = depotPlaceholderChip {
                    applyChipAppearance(
                        button: existingPlaceholder,
                        isSelected: true,
                        isEnabled: true,
                        title: fallbackTitle
                    )
                } else {
                    let chip = makeGlassChip(
                        title: fallbackTitle,
                        isSelected: true,
                        isEnabled: true
                    ) {}
                    depotPlaceholderChip = chip
                    depotChipsStack.addArrangedSubview(chip)
                }
                return
            }

            if let placeholder = depotPlaceholderChip {
                depotChipsStack.removeArrangedSubview(placeholder)
                placeholder.removeFromSuperview()
                depotPlaceholderChip = nil
            }

            let visibleOptions = Array(depotOptions.prefix(40))
            let targetIds = visibleOptions.map(\.id)

            if targetIds == renderedDepotIds {
                // Pure in-place visual update — zero view teardown or recreation.
                for (idx, option) in visibleOptions.enumerated() {
                    guard let chip = depotChipButtonsById[option.id] else { continue }
                    applyChipAppearance(
                        button: chip,
                        isSelected: option.id == selectedDepotOptionId,
                        isEnabled: !isSwitchingDepot,
                        title: option.title.isEmpty ? "默认仓库" : option.title
                    )
                    let targetA11y = "marco.player.cascading_route_sheet.depot.\(idx)"
                    if chip.accessibilityIdentifier != targetA11y {
                        chip.accessibilityIdentifier = targetA11y
                    }
                }
                return
            }

            if targetIds.count > renderedDepotIds.count && targetIds.starts(with: renderedDepotIds) {
                // Incremental tail-append path.
                for idx in 0..<renderedDepotIds.count {
                    let option = visibleOptions[idx]
                    if let chip = depotChipButtonsById[option.id] {
                        applyChipAppearance(
                            button: chip,
                            isSelected: option.id == selectedDepotOptionId,
                            isEnabled: !isSwitchingDepot,
                            title: option.title.isEmpty ? "默认仓库" : option.title
                        )
                    }
                }
                for idx in renderedDepotIds.count..<visibleOptions.count {
                    let option = visibleOptions[idx]
                    let optionId = option.id
                    let chip = makeGlassChip(
                        title: option.title.isEmpty ? "默认仓库" : option.title,
                        isSelected: optionId == selectedDepotOptionId,
                        isEnabled: !isSwitchingDepot
                    ) { [weak self] in
                        guard let self = self,
                              let resolved = self.depotOptions.first(where: { $0.id == optionId })
                        else { return }
                        self.handleSelectDepotOption(resolved)
                    }
                    chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.depot.\(idx)"
                    depotChipButtonsById[optionId] = chip
                    renderedDepotIds.append(optionId)
                    depotChipsStack.addArrangedSubview(chip)
                }
                return
            }

            // Structural reconciliation when depot list order/membership changed.
            let targetIdSet = Set(targetIds)
            for (oldId, oldBtn) in depotChipButtonsById where !targetIdSet.contains(oldId) {
                depotChipsStack.removeArrangedSubview(oldBtn)
                oldBtn.removeFromSuperview()
                depotChipButtonsById.removeValue(forKey: oldId)
            }
            for sub in depotChipsStack.arrangedSubviews {
                depotChipsStack.removeArrangedSubview(sub)
            }
            renderedDepotIds.removeAll(keepingCapacity: true)
            for (idx, option) in visibleOptions.enumerated() {
                let optionId = option.id
                let title = option.title.isEmpty ? "默认仓库" : option.title
                let chip: UIButton
                if let reused = depotChipButtonsById[optionId] {
                    applyChipAppearance(
                        button: reused,
                        isSelected: optionId == selectedDepotOptionId,
                        isEnabled: !isSwitchingDepot,
                        title: title
                    )
                    chip = reused
                } else {
                    chip = makeGlassChip(
                        title: title,
                        isSelected: optionId == selectedDepotOptionId,
                        isEnabled: !isSwitchingDepot
                    ) { [weak self] in
                        guard let self = self,
                              let resolved = self.depotOptions.first(where: { $0.id == optionId })
                        else { return }
                        self.handleSelectDepotOption(resolved)
                    }
                    depotChipButtonsById[optionId] = chip
                }
                chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.depot.\(idx)"
                renderedDepotIds.append(optionId)
                depotChipsStack.addArrangedSubview(chip)
            }
        }
    }

    private func sourceChipTitle(for ref: WorkSourceRef) -> String {
        var title = ref.sourceLabel
        if let cached = sourceDetailCache[ref.id], !cached.lines.isEmpty {
            title += " · \(cached.lines.count)线"
        }
        return title
    }

    private func renderSourceSection(resetScrollPositionIfRebuilt: Bool = false) {
        let scopedSources = sourcesBelongingToSelectedDepot()
        let isBusy = isDiscoveringSources || isSwitchingDepot
        if isBusy {
            if !sourceSpinner.isAnimating { sourceSpinner.startAnimating() }
            let nextText = scopedSources.isEmpty ? "检索中…" : "\(scopedSources.count) 源 · 检索中…"
            if sourceCountLabel.text != nextText { sourceCountLabel.text = nextText }
        } else {
            if sourceSpinner.isAnimating { sourceSpinner.stopAnimating() }
            let nextText = "\(scopedSources.count) 源"
            if sourceCountLabel.text != nextText { sourceCountLabel.text = nextText }
        }

        UIView.performWithoutAnimation {
            if scopedSources.isEmpty {
                if !renderedSourceIds.isEmpty {
                    for id in renderedSourceIds {
                        if let btn = sourceChipButtonsById[id] {
                            sourceChipsStack.removeArrangedSubview(btn)
                            btn.removeFromSuperview()
                        }
                    }
                    sourceChipButtonsById.removeAll()
                    renderedSourceIds.removeAll()
                }
                let desiredKind: SourcePlaceholderKind = isBusy ? .loading : .empty
                if sourcePlaceholderKind != desiredKind {
                    if let existing = sourcePlaceholderView {
                        sourceChipsStack.removeArrangedSubview(existing)
                        existing.removeFromSuperview()
                        sourcePlaceholderView = nil
                    }
                    let placeholder: UIView
                    if desiredKind == .loading {
                        placeholder = makeInlineLoadingPill(text: "正在当前仓库检索片源…")
                    } else {
                        placeholder = makeGlassChip(
                            title: "当前仓库暂无匹配片源",
                            isSelected: false,
                            isEnabled: false
                        ) {}
                    }
                    sourcePlaceholderView = placeholder
                    sourcePlaceholderKind = desiredKind
                    sourceChipsStack.addArrangedSubview(placeholder)
                }
                if resetScrollPositionIfRebuilt {
                    sourceScrollView.setContentOffset(.zero, animated: false)
                }
                return
            }

            if let placeholder = sourcePlaceholderView {
                sourceChipsStack.removeArrangedSubview(placeholder)
                placeholder.removeFromSuperview()
                sourcePlaceholderView = nil
                sourcePlaceholderKind = .none
            }

            for ref in scopedSources {
                sourceRefsById[ref.id] = ref
            }
            let targetIds = scopedSources.map(\.id)

            if targetIds == renderedSourceIds {
                // Pure in-place update on tap / line-count refresh — zero view teardown.
                for (idx, ref) in scopedSources.enumerated() {
                    guard let chip = sourceChipButtonsById[ref.id] else { continue }
                    applyChipAppearance(
                        button: chip,
                        isSelected: ref.id == selectedSourceId,
                        isEnabled: true,
                        title: sourceChipTitle(for: ref)
                    )
                    let targetA11y = "marco.player.cascading_route_sheet.source.\(idx)"
                    if chip.accessibilityIdentifier != targetA11y {
                        chip.accessibilityIdentifier = targetA11y
                    }
                }
                return
            }

            if targetIds.count > renderedSourceIds.count && targetIds.starts(with: renderedSourceIds) {
                // Incremental tail-append path — preserves contentOffset and existing chip identities.
                for idx in 0..<renderedSourceIds.count {
                    let ref = scopedSources[idx]
                    if let chip = sourceChipButtonsById[ref.id] {
                        applyChipAppearance(
                            button: chip,
                            isSelected: ref.id == selectedSourceId,
                            isEnabled: true,
                            title: sourceChipTitle(for: ref)
                        )
                    }
                }
                for idx in renderedSourceIds.count..<scopedSources.count {
                    let ref = scopedSources[idx]
                    let sourceId = ref.id
                    let chip = makeGlassChip(
                        title: sourceChipTitle(for: ref),
                        isSelected: sourceId == selectedSourceId,
                        isEnabled: true
                    ) { [weak self] in
                        guard let self = self, let resolved = self.sourceRefsById[sourceId] else { return }
                        self.handleSelectSource(resolved)
                    }
                    chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.source.\(idx)"
                    sourceChipButtonsById[sourceId] = chip
                    renderedSourceIds.append(sourceId)
                    sourceChipsStack.addArrangedSubview(chip)
                }
                return
            }

            // Structural reconciliation when switching to a genuinely different depot.
            let targetIdSet = Set(targetIds)
            for (oldId, oldBtn) in sourceChipButtonsById where !targetIdSet.contains(oldId) {
                sourceChipsStack.removeArrangedSubview(oldBtn)
                oldBtn.removeFromSuperview()
                sourceChipButtonsById.removeValue(forKey: oldId)
            }
            for sub in sourceChipsStack.arrangedSubviews {
                sourceChipsStack.removeArrangedSubview(sub)
            }
            renderedSourceIds.removeAll(keepingCapacity: true)
            for (idx, ref) in scopedSources.enumerated() {
                let sourceId = ref.id
                let chip: UIButton
                if let reused = sourceChipButtonsById[sourceId] {
                    applyChipAppearance(
                        button: reused,
                        isSelected: sourceId == selectedSourceId,
                        isEnabled: true,
                        title: sourceChipTitle(for: ref)
                    )
                    chip = reused
                } else {
                    chip = makeGlassChip(
                        title: sourceChipTitle(for: ref),
                        isSelected: sourceId == selectedSourceId,
                        isEnabled: true
                    ) { [weak self] in
                        guard let self = self, let resolved = self.sourceRefsById[sourceId] else { return }
                        self.handleSelectSource(resolved)
                    }
                    sourceChipButtonsById[sourceId] = chip
                }
                chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.source.\(idx)"
                renderedSourceIds.append(sourceId)
                sourceChipsStack.addArrangedSubview(chip)
            }
            if resetScrollPositionIfRebuilt {
                sourceScrollView.setContentOffset(.zero, animated: false)
            }
        }
    }

    private func renderLineSection() {
        let sourceTitle = loadingSourceName.isEmpty
            ? (selectedSite?.name ?? activeSite?.name ?? "当前片源")
            : loadingSourceName

        UIView.performWithoutAnimation {
            if isLoadingLines && displayedLines.isEmpty {
                if !lineSpinner.isAnimating { lineSpinner.startAnimating() }
                let loadingText = "正在加载「\(sourceTitle)」线路…"
                if lineCountLabel.text != loadingText { lineCountLabel.text = loadingText }

                clearRenderedLineRows()
                let desiredKind = LinePlaceholderKind.loading(loadingText)
                if linePlaceholderKind != desiredKind {
                    clearLinePlaceholder()
                    let loadingCard = makeLineLoadingCard(text: loadingText)
                    loadingCard.accessibilityIdentifier = "marco.player.cascading_route_sheet.line_loading"
                    linePlaceholderView = loadingCard
                    linePlaceholderKind = desiredKind
                    lineListStack.addArrangedSubview(loadingCard)
                }
                return
            }

            if lineSpinner.isAnimating { lineSpinner.stopAnimating() }
            let nextCountText = displayedLines.isEmpty ? "0 条" : "\(displayedLines.count) 条"
            if lineCountLabel.text != nextCountText { lineCountLabel.text = nextCountText }

            if displayedLines.isEmpty {
                clearRenderedLineRows()
                if linePlaceholderKind != .empty {
                    clearLinePlaceholder()
                    let emptyCard = makeEmptyLineCard(text: "当前片源暂未返回可用播放线路，可切换上方片源或仓库")
                    linePlaceholderView = emptyCard
                    linePlaceholderKind = .empty
                    lineListStack.addArrangedSubview(emptyCard)
                }
                return
            }

            clearLinePlaceholder()

            let loggedInDrives = Set(storage.loggedInNetdiskDrives().map { $0.lowercased() })
            let isSameSourceAsActive = (selectedSourceId == activeSourceId)

            // Reuse existing row controls in-place; only tail-append new rows when count grows.
            for (idx, line) in displayedLines.enumerated() {
                let isCurrentPlaying = isSameSourceAsActive && (idx == activeLineIndex)
                let isLoggedIn = line.netdiskDriveKey.map { loggedInDrives.contains($0.lowercased()) } ?? true
                let rowControl: CinemaCascadingLineRowControl
                if let existing = lineRowViewsByIndex[idx] as? CinemaCascadingLineRowControl {
                    existing.rowIndex = idx
                    rowControl = existing
                } else {
                    let created = CinemaCascadingLineRowControl()
                    created.rowIndex = idx
                    created.onTap = { [weak self] tappedIdx in
                        self?.handleSelectLine(at: tappedIdx, animatedDismiss: true)
                    }
                    lineRowViewsByIndex[idx] = created
                    lineListStack.addArrangedSubview(created)
                    rowControl = created
                }
                let targetA11y = "marco.player.cascading_route_sheet.line.\(idx)"
                if rowControl.accessibilityIdentifier != targetA11y {
                    rowControl.accessibilityIdentifier = targetA11y
                }
                applyLineRowAppearance(
                    row: rowControl,
                    line: line,
                    isSelected: isCurrentPlaying,
                    isLoggedIn: isLoggedIn
                )
            }

            // Trim only excess tail rows if a newly selected source has fewer lines than before.
            let staleIndices = lineRowViewsByIndex.keys.filter { $0 >= displayedLines.count }.sorted(by: >)
            for idx in staleIndices {
                if let row = lineRowViewsByIndex.removeValue(forKey: idx) {
                    lineListStack.removeArrangedSubview(row)
                    row.removeFromSuperview()
                }
            }
        }
    }

    private func clearRenderedLineRows() {
        guard !lineRowViewsByIndex.isEmpty else { return }
        for idx in lineRowViewsByIndex.keys.sorted(by: >) {
            if let row = lineRowViewsByIndex.removeValue(forKey: idx) {
                lineListStack.removeArrangedSubview(row)
                row.removeFromSuperview()
            }
        }
    }

    private func clearLinePlaceholder() {
        if let placeholder = linePlaceholderView {
            lineListStack.removeArrangedSubview(placeholder)
            placeholder.removeFromSuperview()
            linePlaceholderView = nil
            linePlaceholderKind = .none
        }
    }

    // MARK: - In-Place Appearance Helpers & Obsidian Glass Component Builders

    private func applyChipAppearance(
        button: UIButton,
        isSelected: Bool,
        isEnabled: Bool,
        title: String,
        accentColor: UIColor = MarcoColors.accentTint
    ) {
        if button.title(for: .normal) != title {
            button.setTitle(title, for: .normal)
        }
        let targetFont = UIFont.systemFont(ofSize: 12.5, weight: isSelected ? .bold : .medium)
        if button.titleLabel?.font != targetFont {
            button.titleLabel?.font = targetFont
        }
        if isSelected {
            button.backgroundColor = accentColor
            button.setTitleColor(.white, for: .normal)
            button.layer.borderWidth = 0
            button.layer.borderColor = nil
        } else {
            button.backgroundColor = UIColor.white.withAlphaComponent(0.11)
            button.setTitleColor(UIColor.white.withAlphaComponent(0.92), for: .normal)
            button.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.20))
        }
        if button.isEnabled != isEnabled {
            button.isEnabled = isEnabled
        }
    }

    private func applyLineRowAppearance(
        row: CinemaCascadingLineRowControl,
        line: CmsLine,
        isSelected: Bool,
        isLoggedIn: Bool
    ) {
        let driveKey = line.netdiskDriveKey
        var displayTitle = line.name.isEmpty ? "默认线路" : line.name
        if let dk = driveKey {
            let shortDrive = IOSDrivePrioritySheetViewController.driveShortName(for: dk)
            if !displayTitle.contains(shortDrive) {
                displayTitle = "\(shortDrive) · \(displayTitle)"
            }
        }
        row.applyAppearance(
            lineId: line.id,
            displayTitle: displayTitle,
            subtitleText: nil,
            episodeCount: line.episodes.count,
            driveKey: driveKey,
            isSelected: isSelected,
            isLoggedIn: isLoggedIn
        )
    }

    private func makeGlassChip(
        title: String,
        isSelected: Bool,
        isEnabled: Bool = true,
        accentColor: UIColor = MarcoColors.accentTint,
        action: @escaping () -> Void
    ) -> UIButton {
        let chip = UIButton(type: .system)
        chip.applyContinuousCorners(16)
        chip.contentEdgeInsets = UIEdgeInsets(top: 7, left: 13, bottom: 7, right: 13)
        chip.addAction(UIAction { _ in action() }, for: .touchUpInside)
        applyChipAppearance(
            button: chip,
            isSelected: isSelected,
            isEnabled: isEnabled,
            title: title,
            accentColor: accentColor
        )
        return chip
    }

    private func makeInlineLoadingPill(text: String) -> UIView {
        let pill = UIView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        pill.applyContinuousCorners(16)
        pill.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.18))

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.startAnimating()

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = UIColor.white.withAlphaComponent(0.88)

        let row = UIStackView(arrangedSubviews: [spinner, label])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        pill.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -14),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16),
        ])
        return pill
    }

    private func makeLineLoadingCard(text: String) -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        card.applyContinuousCorners(14)
        card.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.16))

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.startAnimating()

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = UIColor.white.withAlphaComponent(0.90)
        label.numberOfLines = 2

        let row = UIStackView(arrangedSubviews: [spinner, label])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        card.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        ])
        return card
    }

    private func makeEmptyLineCard(text: String) -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        card.applyContinuousCorners(14)
        card.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.12))

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
        label.textColor = UIColor.white.withAlphaComponent(0.68)
        label.numberOfLines = 0
        card.addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        ])
        return card
    }

    @objc private func handleCloseTapped() {
        MarcoHaptics.light()
        dismiss(animated: true)
    }
}

// MARK: - Persistent In-Place Line Row Control

private final class CinemaCascadingLineRowControl: UIControl {
    let dotLabel = UILabel()
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let epBadgeLabel = UILabel()
    let statusIconView = UIImageView()

    var rowIndex: Int = 0
    var onTap: ((Int) -> Void)?

    private var renderedLineId: String?
    private var renderedDisplayTitle: String?
    private var renderedSubtitleText: String?
    private var renderedEpisodeCount: Int = -1
    private var renderedDriveKey: String?
    private var renderedIsSelected: Bool?
    private var renderedIsLoggedIn: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        applyContinuousCorners(14)
        isAccessibilityElement = true
        accessibilityTraits = .button

        dotLabel.translatesAutoresizingMaskIntoConstraints = false
        dotLabel.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        dotLabel.isUserInteractionEnabled = false
        dotLabel.setContentHuggingPriority(.required, for: .horizontal)
        dotLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.62)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isUserInteractionEnabled = false
        subtitleLabel.isHidden = true

        let textColumn = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        textColumn.axis = .vertical
        textColumn.alignment = .fill
        textColumn.spacing = 2
        textColumn.isUserInteractionEnabled = false
        textColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        epBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        epBadgeLabel.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .semibold)
        epBadgeLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        epBadgeLabel.isUserInteractionEnabled = false
        epBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        epBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusIconView.contentMode = .scaleAspectFit
        statusIconView.isUserInteractionEnabled = false
        statusIconView.setContentHuggingPriority(.required, for: .horizontal)

        let rowStack = UIStackView(arrangedSubviews: [dotLabel, textColumn, epBadgeLabel, statusIconView])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 9
        rowStack.isUserInteractionEnabled = false
        addSubview(rowStack)

        addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            statusIconView.widthAnchor.constraint(equalToConstant: 18),
            statusIconView.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.72 : 1.0
        }
    }

    func applyAppearance(
        lineId: String,
        displayTitle: String,
        subtitleText: String?,
        episodeCount: Int,
        driveKey: String?,
        isSelected: Bool,
        isLoggedIn: Bool
    ) {
        guard renderedLineId != lineId
            || renderedDisplayTitle != displayTitle
            || renderedSubtitleText != subtitleText
            || renderedEpisodeCount != episodeCount
            || renderedDriveKey != driveKey
            || renderedIsSelected != isSelected
            || renderedIsLoggedIn != isLoggedIn
        else {
            return
        }

        renderedLineId = lineId
        renderedDisplayTitle = displayTitle
        renderedSubtitleText = subtitleText
        renderedEpisodeCount = episodeCount
        renderedDriveKey = driveKey
        renderedIsSelected = isSelected
        renderedIsLoggedIn = isLoggedIn

        let brandColor = driveKey.map { IOSDrivePrioritySheetViewController.driveBrandColor(for: $0) }
            ?? MarcoColors.accentTint

        if isSelected {
            backgroundColor = brandColor.withAlphaComponent(0.26)
            applyHairlineBorder(color: brandColor.withAlphaComponent(0.75), width: 1.0)
        } else {
            backgroundColor = UIColor.white.withAlphaComponent(0.08)
            applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.14))
        }

        if driveKey != nil {
            dotLabel.text = isLoggedIn ? "●" : "○"
            dotLabel.textColor = isLoggedIn ? MarcoColors.success : .systemOrange
        } else {
            dotLabel.text = "●"
            dotLabel.textColor = MarcoColors.success
        }

        titleLabel.font = UIFont.systemFont(ofSize: 14.0, weight: isSelected ? .bold : .semibold)
        titleLabel.text = displayTitle

        if let sub = subtitleText, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        epBadgeLabel.text = "\(episodeCount) 集"

        statusIconView.image = MarcoSymbols.image(
            isSelected ? "checkmark.circle.fill" : "play.circle.fill",
            pointSize: 16,
            weight: .semibold
        )?.withRenderingMode(.alwaysTemplate)
        statusIconView.tintColor = isSelected ? brandColor : UIColor.white.withAlphaComponent(0.45)

        accessibilityLabel = "\(displayTitle)，共 \(episodeCount) 集"
    }

    @objc private func handleTouchUpInside() {
        onTap?(rowIndex)
    }
}
