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
public final class CinemaCascadingRouteSheetController: UIViewController {
    // MARK: - Dependencies & State

    private let store: AppStateStore
    private let cmsClient: CmsClient
    private let storage: IOSStorageManager
    private let demoPreviewMode: Bool
    private let onSelectRoute: (CinemaCascadingRouteSelection) -> Void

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
        onSelectRoute: @escaping (CinemaCascadingRouteSelection) -> Void
    ) {
        self.store = store
        self.cmsClient = cmsClient
        self.storage = storage
        self.demoPreviewMode = demoPreviewMode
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
        selectedDepotOptionId = option.id
        depotSwitchTask?.cancel()
        depotSearchTask?.cancel()
        lineDetailTask?.cancel()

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
        renderAllSections()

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
                            self.renderAllSections()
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
                            self.renderAllSections()
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSwitchingDepot = false
                    self.isDiscoveringSources = false
                    self.renderAllSections()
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
            renderSourceSection()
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
            renderSourceSection()
            return
        }

        isDiscoveringSources = true
        renderSourceSection()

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
                            var firstNew: WorkSourceRef?
                            for ref in refs {
                                if self.recordSourceIntoDepotPools(ref, preferredDepotOptionId: targetDepotId),
                                   firstNew == nil
                                {
                                    firstNew = ref
                                }
                            }
                            self.renderSourceSection()
                            if shouldPickFirst, let candidate = firstNew ?? self.sourcesBelongingToSelectedDepot().first {
                                self.handleSelectSource(candidate)
                                return true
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
                    self.renderSourceSection()
                }
            }
        }
    }

    private func handleSelectSource(_ ref: WorkSourceRef) {
        MarcoHaptics.selection()
        lineDetailTask?.cancel()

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
                            self.renderSourceSection()
                            self.renderLineSection()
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
                self.renderSourceSection()
                self.renderLineSection()
            }
        }
    }

    private func handleSelectLine(at index: Int, animatedDismiss: Bool) {
        guard displayedLines.indices.contains(index),
              let site = selectedSite ?? activeSite
        else { return }
        MarcoHaptics.medium()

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

    // MARK: - Section Rendering

    private func renderAllSections() {
        renderDepotSection()
        renderSourceSection()
        renderLineSection()
    }

    private func renderDepotSection() {
        for sub in depotChipsStack.arrangedSubviews {
            depotChipsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        depotCountLabel.text = depotOptions.isEmpty ? "默认" : "\(depotOptions.count) 仓"
        if isSwitchingDepot {
            depotSpinner.startAnimating()
        } else {
            depotSpinner.stopAnimating()
        }

        if depotOptions.isEmpty {
            let fallbackName = activeSite?.group.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let chip = makeGlassChip(
                title: fallbackName.isEmpty ? "默认仓库" : fallbackName,
                isSelected: true,
                accentColor: MarcoColors.accentTint
            ) {}
            depotChipsStack.addArrangedSubview(chip)
            return
        }

        for (idx, option) in depotOptions.prefix(40).enumerated() {
            let isSelected = option.id == selectedDepotOptionId
            let chip = makeGlassChip(
                title: option.title.isEmpty ? "默认仓库" : option.title,
                isSelected: isSelected,
                accentColor: MarcoColors.accentTint
            ) { [weak self] in
                self?.handleSelectDepotOption(option)
            }
            chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.depot.\(idx)"
            chip.isEnabled = !isSwitchingDepot
            depotChipsStack.addArrangedSubview(chip)
        }
    }

    private func renderSourceSection() {
        for sub in sourceChipsStack.arrangedSubviews {
            sourceChipsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let scopedSources = sourcesBelongingToSelectedDepot()
        if isDiscoveringSources || isSwitchingDepot {
            sourceSpinner.startAnimating()
            sourceCountLabel.text = scopedSources.isEmpty ? "检索中…" : "\(scopedSources.count) 源 · 检索中…"
        } else {
            sourceSpinner.stopAnimating()
            sourceCountLabel.text = "\(scopedSources.count) 源"
        }

        if scopedSources.isEmpty {
            if isDiscoveringSources || isSwitchingDepot {
                let loadingPill = makeInlineLoadingPill(text: "正在当前仓库检索片源…")
                sourceChipsStack.addArrangedSubview(loadingPill)
            } else {
                let emptyChip = makeGlassChip(
                    title: "当前仓库暂无匹配片源",
                    isSelected: false,
                    accentColor: MarcoColors.accentTint
                ) {}
                emptyChip.isEnabled = false
                sourceChipsStack.addArrangedSubview(emptyChip)
            }
            return
        }

        for (idx, ref) in scopedSources.enumerated() {
            let isSelected = ref.id == selectedSourceId
            var title = ref.sourceLabel
            if let cached = sourceDetailCache[ref.id], !cached.lines.isEmpty {
                title += " · \(cached.lines.count)线"
            }
            let chip = makeGlassChip(
                title: title,
                isSelected: isSelected,
                accentColor: MarcoColors.accentTint
            ) { [weak self] in
                self?.handleSelectSource(ref)
            }
            chip.accessibilityIdentifier = "marco.player.cascading_route_sheet.source.\(idx)"
            sourceChipsStack.addArrangedSubview(chip)
        }
    }

    private func renderLineSection() {
        for sub in lineListStack.arrangedSubviews {
            lineListStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let sourceTitle = loadingSourceName.isEmpty
            ? (selectedSite?.name ?? activeSite?.name ?? "当前片源")
            : loadingSourceName

        if isLoadingLines && displayedLines.isEmpty {
            lineSpinner.startAnimating()
            lineCountLabel.text = "正在加载「\(sourceTitle)」线路…"
            let loadingCard = makeLineLoadingCard(text: "正在加载「\(sourceTitle)」线路…")
            loadingCard.accessibilityIdentifier = "marco.player.cascading_route_sheet.line_loading"
            lineListStack.addArrangedSubview(loadingCard)
            return
        }

        lineSpinner.stopAnimating()
        lineCountLabel.text = displayedLines.isEmpty ? "0 条" : "\(displayedLines.count) 条"

        if displayedLines.isEmpty {
            let emptyCard = makeEmptyLineCard(text: "当前片源暂未返回可用播放线路，可切换上方片源或仓库")
            lineListStack.addArrangedSubview(emptyCard)
            return
        }

        let loggedInDrives = Set(storage.loggedInNetdiskDrives().map { $0.lowercased() })
        let isSameSourceAsActive = (selectedSourceId == activeSourceId)

        for (idx, line) in displayedLines.enumerated() {
            let isCurrentPlaying = isSameSourceAsActive && (idx == activeLineIndex)
            let row = makeLineRowButton(
                line: line,
                isPlaying: isCurrentPlaying,
                loggedInDrives: loggedInDrives
            ) { [weak self] in
                self?.handleSelectLine(at: idx, animatedDismiss: true)
            }
            row.accessibilityIdentifier = "marco.player.cascading_route_sheet.line.\(idx)"
            lineListStack.addArrangedSubview(row)
        }
    }

    // MARK: - Obsidian Glass Component Builders

    private func makeGlassChip(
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
        } else {
            chip.backgroundColor = UIColor.white.withAlphaComponent(0.11)
            chip.setTitleColor(UIColor.white.withAlphaComponent(0.92), for: .normal)
            chip.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.20))
        }
        chip.applyContinuousCorners(16)
        chip.contentEdgeInsets = UIEdgeInsets(top: 7, left: 13, bottom: 7, right: 13)
        chip.addAction(UIAction { _ in action() }, for: .touchUpInside)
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

    private func makeLineRowButton(
        line: CmsLine,
        isPlaying: Bool,
        loggedInDrives: Set<String>,
        action: @escaping () -> Void
    ) -> UIControl {
        let control = UIControl()
        control.translatesAutoresizingMaskIntoConstraints = false
        control.applyContinuousCorners(14)
        let driveKey = line.netdiskDriveKey
        let brandColor = driveKey.map { IOSDrivePrioritySheetViewController.driveBrandColor(for: $0) }
            ?? MarcoColors.accentTint

        if isPlaying {
            control.backgroundColor = brandColor.withAlphaComponent(0.26)
            control.applyHairlineBorder(color: brandColor.withAlphaComponent(0.75), width: 1.0)
        } else {
            control.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            control.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.14))
        }

        let dotLabel = UILabel()
        dotLabel.translatesAutoresizingMaskIntoConstraints = false
        dotLabel.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        dotLabel.isUserInteractionEnabled = false
        if let dk = driveKey {
            let logged = loggedInDrives.contains(dk.lowercased())
            dotLabel.text = logged ? "●" : "○"
            dotLabel.textColor = logged ? MarcoColors.success : .systemOrange
        } else {
            dotLabel.text = "●"
            dotLabel.textColor = MarcoColors.success
        }
        dotLabel.setContentHuggingPriority(.required, for: .horizontal)
        dotLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 14.0, weight: isPlaying ? .bold : .semibold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var displayTitle = line.name.isEmpty ? "默认线路" : line.name
        if let dk = driveKey {
            let shortDrive = IOSDrivePrioritySheetViewController.driveShortName(for: dk)
            if !displayTitle.contains(shortDrive) {
                displayTitle = "\(shortDrive) · \(displayTitle)"
            }
        }
        titleLabel.text = displayTitle

        let epBadge = UILabel()
        epBadge.translatesAutoresizingMaskIntoConstraints = false
        epBadge.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .semibold)
        epBadge.textColor = UIColor.white.withAlphaComponent(0.78)
        epBadge.text = "\(line.episodes.count) 集"
        epBadge.isUserInteractionEnabled = false
        epBadge.setContentHuggingPriority(.required, for: .horizontal)
        epBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let statusIcon = UIImageView()
        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.image = MarcoSymbols.image(
            isPlaying ? "checkmark.circle.fill" : "play.circle.fill",
            pointSize: 16,
            weight: .semibold
        )?.withRenderingMode(.alwaysTemplate)
        statusIcon.tintColor = isPlaying ? brandColor : UIColor.white.withAlphaComponent(0.45)
        statusIcon.contentMode = .scaleAspectFit
        statusIcon.isUserInteractionEnabled = false
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [dotLabel, titleLabel, epBadge, statusIcon])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 9
        row.isUserInteractionEnabled = false
        control.addSubview(row)

        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        control.accessibilityLabel = "\(displayTitle)，共 \(line.episodes.count) 集"
        control.addAction(UIAction { _ in action() }, for: .touchUpInside)

        NSLayoutConstraint.activate([
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            row.topAnchor.constraint(equalTo: control.topAnchor, constant: 11),
            row.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -11),
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -14),
            statusIcon.widthAnchor.constraint(equalToConstant: 18),
            statusIcon.heightAnchor.constraint(equalToConstant: 18),
        ])
        return control
    }

    @objc private func handleCloseTapped() {
        MarcoHaptics.light()
        dismiss(animated: true)
    }
}
