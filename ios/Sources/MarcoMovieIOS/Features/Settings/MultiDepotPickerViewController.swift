// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Full Searchable Multi-Depot Switcher & Multi-Merge Sheet (Supports 24–256+ Sub-Depots)

import MarcoIOSCore
import UIKit

// MARK: - Management Mode Subscription Row Cell

private final class MultiDepotSubscriptionRowCell: UITableViewCell {
    static let reuseIdentifier = "MultiDepotSubscriptionRowCell"

    private let iconView = UIImageView()
    private let contentStack = UIStackView()
    private let headerRow = UIStackView()
    private let titleLabel = UILabel()
    private let badgeContainer = UIView()
    private let badgeLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionsRow = UIStackView()
    private let manageButton = UIButton(type: .system)
    private let mergeAllButton = UIButton(type: .system)

    var onManageTapped: (() -> Void)?
    var onMergeAllTapped: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .default

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        contentView.addSubview(iconView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 6
        contentStack.alignment = .fill
        contentView.addSubview(contentStack)

        headerRow.axis = .horizontal
        headerRow.spacing = 8
        headerRow.alignment = .center

        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.applyContinuousCorners(6)
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        badgeLabel.numberOfLines = 1
        badgeContainer.addSubview(badgeLabel)

        headerRow.addArrangedSubview(titleLabel)
        headerRow.addArrangedSubview(badgeContainer)

        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 2
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        actionsRow.axis = .horizontal
        actionsRow.spacing = 8
        actionsRow.alignment = .center
        actionsRow.isHidden = true

        configurePillButton(
            manageButton,
            title: "管理仓库",
            backgroundColor: MarcoColors.subtleFill,
            titleColor: MarcoColors.accentTint
        )
        manageButton.accessibilityIdentifier = "marco.multidepot.manage_sub_button"
        manageButton.addTarget(self, action: #selector(handleManageTapped), for: .touchUpInside)

        configurePillButton(
            mergeAllButton,
            title: "全选合并",
            backgroundColor: MarcoColors.accentTint,
            titleColor: .white
        )
        mergeAllButton.accessibilityIdentifier = "marco.multidepot.sub_merge_all_button"
        mergeAllButton.addTarget(self, action: #selector(handleMergeAllTapped), for: .touchUpInside)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionsRow.addArrangedSubview(manageButton)
        actionsRow.addArrangedSubview(mergeAllButton)
        actionsRow.addArrangedSubview(spacer)

        contentStack.addArrangedSubview(headerRow)
        contentStack.addArrangedSubview(subtitleLabel)
        contentStack.addArrangedSubview(actionsRow)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            contentStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            contentStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -11),

            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 3),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -3),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),

            manageButton.heightAnchor.constraint(equalToConstant: 28),
            mergeAllButton.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    private func configurePillButton(
        _ button: UIButton,
        title: String,
        backgroundColor: UIColor,
        titleColor: UIColor
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(title, for: .normal)
        button.setTitleColor(titleColor, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        button.backgroundColor = backgroundColor
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        button.applyContinuousCorners(14)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    func configure(subscription: SubscriptionEntry, isBusy: Bool) {
        let isMulti = !subscription.depots.isEmpty
        let iconName = isMulti ? "square.stack.3d.up.fill" : "doc.text.fill"
        let iconTint = isMulti ? MarcoColors.accentTint : MarcoColors.secondaryText
        iconView.image = MarcoSymbols.image(iconName, pointSize: 18, weight: .semibold, hierarchicalColor: iconTint)
        iconView.tintColor = iconTint

        titleLabel.text = subscription.name
        titleLabel.textColor = subscription.enabled ? MarcoColors.primaryText : MarcoColors.secondaryText

        if isMulti {
            badgeLabel.text = "多仓 \(subscription.depots.count) 仓"
            badgeLabel.textColor = MarcoColors.accentTint
            badgeContainer.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
        } else {
            badgeLabel.text = "单仓"
            badgeLabel.textColor = MarcoColors.secondaryText
            badgeContainer.backgroundColor = MarcoColors.subtleFill
        }

        let enabledSuffix = subscription.enabled ? "" : " · 已停用"
        if isMulti {
            let activeName = subscription.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
            let activeLabel = activeName.isEmpty ? "默认仓库" : activeName
            subtitleLabel.text = "当前：\(activeLabel) · \(subscription.siteCount) 站点 / \(subscription.liveCount) 直播\(enabledSuffix)"
        } else {
            let cleanUrl = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let stats = "\(subscription.siteCount) 站点 / \(subscription.liveCount) 直播\(enabledSuffix)"
            subtitleLabel.text = cleanUrl.isEmpty ? stats : "\(stats)\n\(cleanUrl)"
        }

        actionsRow.isHidden = !isMulti
        manageButton.isEnabled = !isBusy
        mergeAllButton.isHidden = subscription.depots.count < 2
        mergeAllButton.isEnabled = !isBusy
        accessoryType = isMulti ? .none : .disclosureIndicator
    }

    @objc private func handleManageTapped() {
        MarcoHaptics.selection()
        onManageTapped?()
    }

    @objc private func handleMergeAllTapped() {
        MarcoHaptics.medium()
        onMergeAllTapped?()
    }
}

// MARK: - Sub-Depot Row Cell with Health Capsule

private final class MultiDepotRowCell: UITableViewCell {
    static let reuseIdentifier = "MultiDepotRowCell"

    private let selectIconView = UIImageView()
    private let textStack = UIStackView()
    private let titleRow = UIStackView()
    private let titleLabel = UILabel()
    private let healthBadgeContainer = UIView()
    private let healthBadgeLabel = UILabel()
    private let subtitleLabel = UILabel()

    private var textLeadingNormalConstraint: NSLayoutConstraint!
    private var textLeadingMultiSelectConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .default

        selectIconView.translatesAutoresizingMaskIntoConstraints = false
        selectIconView.contentMode = .scaleAspectFit
        selectIconView.isHidden = true
        contentView.addSubview(selectIconView)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.alignment = .fill
        contentView.addSubview(textStack)

        titleRow.axis = .horizontal
        titleRow.spacing = 6
        titleRow.alignment = .center

        titleLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: UIFont.systemFont(ofSize: 15, weight: .medium),
            maximumPointSize: 21
        )
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        healthBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
        healthBadgeContainer.applyContinuousCorners(6)
        healthBadgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        healthBadgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        healthBadgeContainer.isHidden = true
        healthBadgeContainer.accessibilityIdentifier = "marco.multidepot.health_badge"

        healthBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        healthBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        healthBadgeLabel.numberOfLines = 1
        healthBadgeContainer.addSubview(healthBadgeLabel)

        let titleSpacer = UIView()
        titleSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(healthBadgeContainer)
        titleRow.addArrangedSubview(titleSpacer)

        subtitleLabel.font = MarcoTypography.cardSubtitle
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        textStack.addArrangedSubview(titleRow)
        textStack.addArrangedSubview(subtitleLabel)

        textLeadingNormalConstraint = textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        textLeadingMultiSelectConstraint = textStack.leadingAnchor.constraint(equalTo: selectIconView.trailingAnchor, constant: 10)

        NSLayoutConstraint.activate([
            selectIconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            selectIconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            selectIconView.widthAnchor.constraint(equalToConstant: 20),
            selectIconView.heightAnchor.constraint(equalToConstant: 20),

            textLeadingNormalConstraint,
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),

            healthBadgeLabel.topAnchor.constraint(equalTo: healthBadgeContainer.topAnchor, constant: 2.5),
            healthBadgeLabel.bottomAnchor.constraint(equalTo: healthBadgeContainer.bottomAnchor, constant: -2.5),
            healthBadgeLabel.leadingAnchor.constraint(equalTo: healthBadgeContainer.leadingAnchor, constant: 6),
            healthBadgeLabel.trailingAnchor.constraint(equalTo: healthBadgeContainer.trailingAnchor, constant: -6),
        ])
    }

    func configure(
        depot: CmsDepot,
        isActive: Bool,
        isLoading: Bool,
        isMultiSelectMode: Bool,
        isSelected: Bool,
        healthResult: DepotHealthProbeResult?
    ) {
        titleLabel.text = depot.name
        titleLabel.textColor = (isActive || isLoading) ? MarcoColors.accentTint : MarcoColors.primaryText

        if let health = healthResult {
            let color: UIColor = health.status.isHealthy ? MarcoColors.success : MarcoColors.destructive
            healthBadgeLabel.text = health.status.shortBadgeText
            healthBadgeLabel.textColor = color
            healthBadgeContainer.backgroundColor = color.withAlphaComponent(0.15)
            healthBadgeContainer.isHidden = false

            if case .dead(let reason) = health.status {
                let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                subtitleLabel.text = cleanReason.isEmpty ? depot.url : "\(cleanReason) · \(depot.url)"
                subtitleLabel.textColor = MarcoColors.destructive.withAlphaComponent(0.85)
            } else {
                subtitleLabel.text = depot.url
                subtitleLabel.textColor = MarcoColors.secondaryText
            }
        } else {
            healthBadgeLabel.text = nil
            healthBadgeContainer.isHidden = true
            subtitleLabel.text = depot.url
            subtitleLabel.textColor = MarcoColors.secondaryText
        }

        selectIconView.isHidden = !isMultiSelectMode
        textLeadingNormalConstraint.isActive = !isMultiSelectMode
        textLeadingMultiSelectConstraint.isActive = isMultiSelectMode

        if isLoading {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            accessoryView = spinner
            accessoryType = .none
            backgroundColor = MarcoColors.cardSurface
            selectionStyle = .none
        } else if isMultiSelectMode {
            accessoryView = nil
            accessoryType = .none
            let symbol = isSelected ? "checkmark.circle.fill" : "circle"
            let color = isSelected ? MarcoColors.accentTint : MarcoColors.tertiaryText
            selectIconView.image = MarcoSymbols.image(symbol, pointSize: 20, weight: .medium, hierarchicalColor: color)
            selectIconView.tintColor = color
            backgroundColor = isSelected ? MarcoColors.accentTint.withAlphaComponent(0.10) : MarcoColors.cardSurface
            selectionStyle = .none
        } else {
            accessoryView = nil
            accessoryType = isActive ? .checkmark : .none
            tintColor = MarcoColors.accentTint
            backgroundColor = MarcoColors.cardSurface
            selectionStyle = .default
        }
    }
}

/// Native iOS / iPadOS multi-depot warehouse browser & management sheet supporting unlimited sub-depots,
/// instant search filtering, single-tap switching, multi-depot merge, warehouse directory refresh,
/// health probing, one-click dead depot cleanup, and multi-select / swipe depot deletion.
public final class MultiDepotPickerViewController: MarcoBaseSettingsTableController, UISearchResultsUpdating {
    private var subscription: SubscriptionEntry?
    private let startedInManagementMode: Bool
    private var searchQuery: String = ""
    private var cachedFilteredDepots: [CmsDepot] = []
    private var isMultiSelectMode: Bool = false
    private var selectedUrls = Set<String>()
    private var busyDepotUrl: String?
    private var isBusyGlobal: Bool = false
    private var isProbingDepots: Bool = false
    private var depotProbeProgress: DepotHealthProbeProgress?
    private var depotHealthByUrl: [String: DepotHealthProbeResult] = [:]
    private var hasInjectedDepotHealthForTesting: Bool = false
    private var mergeProgressText: String?
    private var activeTask: Task<Void, Never>?
    private var activeOperationID: UInt64 = 0
    private let probeService: SourceHealthProbeService
    private let dismissOnSwitch: Bool
    private let onDepotUpdated: ((SubscriptionEntry) -> Void)?
    private let onManagementUpdated: (() -> Void)?

    private let searchController = UISearchController(searchResultsController: nil)

    public var depotSwitchUiTimeoutSeconds: TimeInterval = 6.5
    public var depotSwitchOverrideForTesting: (@Sendable (CmsDepot, SubscriptionEntry) async throws -> SubscriptionEntry)?

    // MARK: - Testing Hooks

    public var busyDepotUrlForTesting: String? {
        busyDepotUrl
    }

    public func triggerDepotSwitchForTesting(_ depot: CmsDepot) {
        switchToDepot(depot)
    }

    public var visibleDepotUrlsForTesting: [String] {
        cachedFilteredDepots.map(\.url)
    }

    public var activeDepotUrlForTesting: String {
        subscription?.activeDepotUrl ?? ""
    }

    public func injectDepotHealthResultsForTesting(_ results: [String: DepotHealthProbeResult]) {
        loadViewIfNeeded()
        hasInjectedDepotHealthForTesting = true
        depotHealthByUrl = results
        tableView.reloadData()
    }

    public func startDepotProbeForTesting(handler: SourceHealthProbeService.DepotProbeHandler?) async {
        loadViewIfNeeded()
        await runDepotProbeAndWait(handler: handler)
    }

    public func performOneClickCleanDeadDepotsForTesting() async throws -> Int {
        loadViewIfNeeded()
        guard let sub = subscription else { return 0 }
        let deadDepots = sub.depots.filter { healthResult(for: $0)?.status.isHealthy == false }
        guard !deadDepots.isEmpty else { return 0 }
        let result = try await performDeleteDepotsCore(deadDepots)
        return result.deletedCount
    }

    public func setDepotMultiSelectModeForTesting(_ enabled: Bool) {
        loadViewIfNeeded()
        isMultiSelectMode = enabled
        selectedUrls.removeAll()
        rebuildNavBarItems()
        tableView.reloadData()
    }

    public func toggleDepotSelectionForTesting(url: String) {
        loadViewIfNeeded()
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedUrl = subscription?.depots.first(where: {
            $0.url.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(clean) == .orderedSame
        })?.url ?? clean
        if selectedUrls.contains(matchedUrl) {
            selectedUrls.remove(matchedUrl)
        } else {
            selectedUrls.insert(matchedUrl)
        }
        rebuildNavBarItems()
        tableView.reloadData()
    }

    public func performDeleteSelectedDepotsWithoutAlertForTesting() async throws -> Int {
        loadViewIfNeeded()
        guard let sub = subscription else { return 0 }
        let chosen = sub.depots.filter { selectedUrls.contains($0.url) }
        guard !chosen.isEmpty else { return 0 }
        let result = try await performDeleteDepotsCore(chosen)
        return result.deletedCount
    }

    public init(
        subscription: SubscriptionEntry,
        dismissOnSwitch: Bool = false,
        onDepotUpdated: ((SubscriptionEntry) -> Void)? = nil
    ) {
        self.subscription = subscription
        self.startedInManagementMode = false
        self.dismissOnSwitch = dismissOnSwitch
        self.onDepotUpdated = onDepotUpdated
        self.onManagementUpdated = nil
        let sharedStore = AppStateStore.shared
        self.probeService = SourceHealthProbeService(
            cmsClient: sharedStore.cmsClient,
            storage: sharedStore.storage,
            latencyTracker: sharedStore.cmsClient.latencyTracker
        )
        self.depotHealthByUrl = sharedStore.storage.depotHealthResults()
        super.init(pageTitle: "切换子仓库", store: sharedStore)
        rebuildFilteredDepots()
    }

    public init(
        store: AppStateStore,
        subscription: SubscriptionEntry?,
        dismissOnSwitch: Bool = true,
        onManagementUpdated: (() -> Void)? = nil
    ) {
        self.subscription = subscription
        self.startedInManagementMode = (subscription == nil)
        self.dismissOnSwitch = dismissOnSwitch
        self.onDepotUpdated = nil
        self.onManagementUpdated = onManagementUpdated
        self.probeService = SourceHealthProbeService(
            cmsClient: store.cmsClient,
            storage: store.storage,
            latencyTracker: store.cmsClient.latencyTracker
        )
        self.depotHealthByUrl = store.storage.depotHealthResults()
        super.init(pageTitle: subscription == nil ? "多仓管理" : "切换子仓库", store: store)
        rebuildFilteredDepots()
    }

    deinit {
        activeTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    /// Presents the picker in an adaptive iPad `.formSheet` or iPhone iOS 15+ detent sheet
    /// (falling back to `.pageSheet` on iOS 14) with synchronized theme and sheet radii.
    public static func presentSheet(
        from presenter: UIViewController,
        subscription: SubscriptionEntry,
        onUpdated: ((SubscriptionEntry) -> Void)? = nil
    ) {
        let picker = MultiDepotPickerViewController(
            subscription: subscription,
            dismissOnSwitch: true,
            onDepotUpdated: onUpdated
        )
        presentAdaptiveSheet(picker, from: presenter)
    }

    /// Unified multi-depot management entrypoint: opens the active multi-depot switcher directly
    /// if a multi-depot subscription is active, or opens the `"多仓管理"` panel when single-depot / unimported.
    public static func presentManagementSheet(
        from presenter: UIViewController,
        store: AppStateStore = .shared,
        onUpdated: (() -> Void)? = nil
    ) {
        if let activeSub = store.activeMultiDepotSubscription() {
            MultiDepotPickerViewController.presentSheet(from: presenter, subscription: activeSub) { _ in
                onUpdated?()
            }
            return
        }
        let picker = MultiDepotPickerViewController(
            store: store,
            subscription: nil,
            dismissOnSwitch: true,
            onManagementUpdated: onUpdated
        )
        presentAdaptiveSheet(picker, from: presenter)
    }

    private static func presentAdaptiveSheet(
        _ picker: MultiDepotPickerViewController,
        from presenter: UIViewController
    ) {
        let host = MarcoModalPresenter.topPresenter(from: presenter)
        let nav = UINavigationController(rootViewController: picker)
        nav.overrideUserInterfaceStyle = MarcoThemeManager.shared.currentInterfaceStyle

        let isPadRegular = UIDevice.current.userInterfaceIdiom == .pad
            && host.traitCollection.horizontalSizeClass == .regular
        if isPadRegular {
            nav.modalPresentationStyle = .formSheet
            nav.preferredContentSize = CGSize(width: 580, height: 660)
            picker.preferredContentSize = CGSize(width: 580, height: 660)
        } else {
            nav.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *), let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.preferredCornerRadius = MarcoRadii.sheet
                sheet.selectedDetentIdentifier = .large
            }
        }
        host.present(nav, animated: true)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = MarcoThemeManager.shared.currentInterfaceStyle
        tableView.isUserInteractionEnabled = true
        tableView.register(
            MultiDepotSubscriptionRowCell.self,
            forCellReuseIdentifier: MultiDepotSubscriptionRowCell.reuseIdentifier
        )
        tableView.register(
            MultiDepotRowCell.self,
            forCellReuseIdentifier: MultiDepotRowCell.reuseIdentifier
        )

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        rebuildFilteredDepots()
        applyCurrentModeChrome()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreStateChanged),
            name: .marcoStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePrivacyDidChange),
            name: .marcoPrivacyDidChange,
            object: nil
        )
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.isUserInteractionEnabled = true
        if !isProbingDepots && !hasInjectedDepotHealthForTesting {
            depotHealthByUrl = store.storage.depotHealthResults()
        }
        if isManagementMode && !isBusyGlobal {
            tableView.reloadData()
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let hadActiveOperation = (activeTask != nil || busyDepotUrl != nil || isBusyGlobal || isProbingDepots)
        activeTask?.cancel()
        if hadActiveOperation {
            cancelActiveOperation(resetState: true)
            rebuildNavBarItems()
            tableView.reloadData()
        }
    }

    private func cancelActiveOperation(resetState: Bool = true) {
        activeOperationID &+= 1
        activeTask?.cancel()
        activeTask = nil
        if resetState {
            busyDepotUrl = nil
            isBusyGlobal = false
            isProbingDepots = false
            depotProbeProgress = nil
            mergeProgressText = nil
        }
    }

    private func dismissPickerCleanly(animated: Bool) {
        if searchController.isActive {
            searchController.searchBar.resignFirstResponder()
            searchController.isActive = false
        }
        if let containerPresenter = navigationController?.presentingViewController ?? presentingViewController {
            containerPresenter.dismiss(animated: animated)
        } else if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: animated)
        } else {
            dismiss(animated: animated)
        }
    }

    private func presentAlertCleanly(_ alert: UIAlertController) {
        if searchController.isActive {
            searchController.searchBar.resignFirstResponder()
            searchController.isActive = false
            if presentedViewController === searchController {
                searchController.dismiss(animated: false) { [weak self] in
                    self?.present(alert, animated: true)
                }
                return
            }
        }
        if let existing = presentedViewController {
            if existing is UISearchController {
                existing.dismiss(animated: false) { [weak self] in
                    self?.present(alert, animated: true)
                }
            } else {
                existing.present(alert, animated: true)
            }
            return
        }
        present(alert, animated: true)
    }

    override func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        presentAlertCleanly(alert)
    }

    private var isManagementMode: Bool {
        subscription == nil
    }

    private func visibleSubscriptions() -> [SubscriptionEntry] {
        store.storage.subscriptions().filter {
            $0.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
        }
    }

    private func rebuildFilteredDepots() {
        guard let sub = subscription else {
            cachedFilteredDepots = []
            return
        }
        let scopedDepots = sub.depots.filter {
            (sub.isEffectivelyPrivate || $0.isPrivate) == store.isPrivacySpaceUnlocked
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            cachedFilteredDepots = scopedDepots
            return
        }
        cachedFilteredDepots = scopedDepots.filter {
            $0.name.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
    }

    private func applyCurrentModeChrome() {
        if let sub = subscription {
            title = "切换子仓库"
            navigationItem.title = "切换子仓库"
            searchController.searchBar.placeholder = "搜索子仓库名称或地址（共 \(sub.depots.count) 个）"
            navigationItem.searchController = searchController
        } else {
            title = "多仓管理"
            navigationItem.title = "多仓管理"
            searchQuery = ""
            cachedFilteredDepots = []
            isMultiSelectMode = false
            selectedUrls.removeAll()
            if searchController.isActive {
                searchController.isActive = false
            }
            searchController.searchBar.text = nil
            navigationItem.searchController = nil
        }
        rebuildNavBarItems()
    }

    private func enterDepotListMode(for target: SubscriptionEntry, autoMergeAll: Bool = false) {
        subscription = target
        searchQuery = ""
        isMultiSelectMode = false
        selectedUrls.removeAll()
        rebuildFilteredDepots()
        applyCurrentModeChrome()
        tableView.reloadData()
        if autoMergeAll && target.depots.count >= 2 {
            handleMergeAllDepots()
        }
    }

    private func exitDepotListMode() {
        cancelActiveOperation(resetState: true)
        subscription = nil
        searchQuery = ""
        rebuildFilteredDepots()
        applyCurrentModeChrome()
        tableView.reloadData()
    }

    @objc private func handlePrivacyDidChange() {
        cancelActiveOperation(resetState: true)
        if let currentSub = subscription,
           currentSub.isEffectivelyPrivate != store.isPrivacySpaceUnlocked
        {
            if startedInManagementMode {
                exitDepotListMode()
            } else if let nextMulti = store.activeMultiDepotSubscription() {
                enterDepotListMode(for: nextMulti)
            } else {
                dismissPickerCleanly(animated: true)
            }
            return
        }
        handleStoreStateChanged()
    }

    @objc private func handleStoreStateChanged() {
        guard !isBusyGlobal && busyDepotUrl == nil else { return }
        if let currentSub = subscription {
            if currentSub.isEffectivelyPrivate != store.isPrivacySpaceUnlocked {
                handlePrivacyDidChange()
                return
            }
            if let latest = store.storage.subscriptions().first(where: { $0.id == currentSub.id }) {
                subscription = latest
            }
            rebuildFilteredDepots()
            applyCurrentModeChrome()
            tableView.reloadData()
        } else {
            tableView.reloadData()
        }
    }

    private var selectAllTargetDepots: [CmsDepot] {
        guard let sub = subscription else { return [] }
        return cachedFilteredDepots.isEmpty ? sub.depots : cachedFilteredDepots
    }

    private var areAllTargetDepotsSelected: Bool {
        let targets = selectAllTargetDepots
        guard !targets.isEmpty else { return false }
        let targetUrls = Set(targets.map(\.url))
        return targetUrls.isSubset(of: selectedUrls)
    }

    private func isActiveDepot(_ depot: CmsDepot) -> Bool {
        guard let sub = subscription else { return false }
        let activeUrl = sub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !activeUrl.isEmpty && depot.url == activeUrl {
            return true
        }
        let activeName = sub.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !activeName.isEmpty && depot.name == activeName
    }

    private func rebuildNavBarItems() {
        if isManagementMode {
            if presentingViewController != nil && navigationController?.viewControllers.first === self {
                let closeItem = UIBarButtonItem(
                    title: "关闭",
                    style: .plain,
                    target: self,
                    action: #selector(handleLeftBarTapped)
                )
                closeItem.isEnabled = true
                navigationItem.leftBarButtonItem = closeItem
            } else {
                navigationItem.leftBarButtonItem = nil
            }
            navigationItem.rightBarButtonItems = nil
            return
        }

        guard let sub = subscription else { return }

        if isMultiSelectMode {
            let cancelMulti = UIBarButtonItem(
                title: "取消多选",
                style: .plain,
                target: self,
                action: #selector(handleLeftBarTapped)
            )
            cancelMulti.isEnabled = true
            navigationItem.leftBarButtonItem = cancelMulti
        } else if startedInManagementMode {
            let backItem = UIBarButtonItem(
                title: "返回多仓",
                style: .plain,
                target: self,
                action: #selector(handleLeftBarTapped)
            )
            backItem.isEnabled = true
            navigationItem.leftBarButtonItem = backItem
        } else if presentingViewController != nil && navigationController?.viewControllers.first === self {
            let closeItem = UIBarButtonItem(
                title: "关闭",
                style: .plain,
                target: self,
                action: #selector(handleLeftBarTapped)
            )
            closeItem.isEnabled = true
            navigationItem.leftBarButtonItem = closeItem
        } else {
            navigationItem.leftBarButtonItem = nil
        }

        if isMultiSelectMode {
            let mergeBtn = UIBarButtonItem(
                title: selectedUrls.isEmpty ? "合并已选" : "合并已选 (\(selectedUrls.count))",
                style: .done,
                target: self,
                action: #selector(handleConfirmMerge)
            )
            mergeBtn.isEnabled = !isBusyGlobal && selectedUrls.count >= 2

            let deleteBtn = UIBarButtonItem(
                image: MarcoSymbols.image("trash", pointSize: 15, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
                style: .plain,
                target: self,
                action: #selector(handleDeleteSelectedDepots)
            )
            deleteBtn.tintColor = MarcoColors.destructive
            deleteBtn.accessibilityLabel = "删除已选子仓"
            deleteBtn.accessibilityIdentifier = "marco.multidepot.nav_delete_selected_button"
            deleteBtn.isEnabled = !isBusyGlobal && !selectedUrls.isEmpty && sub.depots.count >= 2

            let toggleAllBtn = UIBarButtonItem(
                title: areAllTargetDepotsSelected ? "取消全选" : "全选",
                style: .plain,
                target: self,
                action: #selector(handleToggleSelectAll)
            )
            toggleAllBtn.accessibilityIdentifier = "marco.multidepot.toggle_select_all_button"
            toggleAllBtn.isEnabled = !isBusyGlobal && !selectAllTargetDepots.isEmpty

            navigationItem.rightBarButtonItems = [mergeBtn, deleteBtn, toggleAllBtn]
        } else {
            var items: [UIBarButtonItem] = []
            if sub.depots.count >= 2 {
                let multiBtn = UIBarButtonItem(
                    title: "多选管理",
                    style: .plain,
                    target: self,
                    action: #selector(handleEnterMultiSelect)
                )
                multiBtn.isEnabled = !isBusyGlobal
                items.append(multiBtn)
            }
            if !sub.warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let refreshBtn = UIBarButtonItem(
                    image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium),
                    style: .plain,
                    target: self,
                    action: #selector(handleRefreshDirectory)
                )
                refreshBtn.accessibilityLabel = "刷新多仓目录"
                refreshBtn.isEnabled = !isBusyGlobal
                items.append(refreshBtn)
            }
            navigationItem.rightBarButtonItems = items
        }
    }

    private func syncSubscriptionFromStore() {
        guard let sub = subscription else {
            rebuildFilteredDepots()
            rebuildNavBarItems()
            tableView.reloadData()
            return
        }
        if let latest = store.storage.subscriptions().first(where: { $0.id == sub.id }) {
            subscription = latest
        }
        rebuildFilteredDepots()
        let count = subscription?.depots.count ?? 0
        searchController.searchBar.placeholder = "搜索子仓库名称或地址（共 \(count) 个）"
        rebuildNavBarItems()
        tableView.reloadData()
    }

    private func healthResult(for depot: CmsDepot) -> DepotHealthProbeResult? {
        let clean = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
        return depotHealthByUrl[clean] ?? depotHealthByUrl[depot.url]
    }

    private func deadDepotsInSubscription() -> [CmsDepot] {
        guard let sub = subscription else { return [] }
        return sub.depots.filter { healthResult(for: $0)?.status.isHealthy == false }
    }

    private func depotHealthSummaryCounts() -> (probed: Int, healthy: Int, dead: Int) {
        guard let sub = subscription else { return (0, 0, 0) }
        var probed = 0
        var healthy = 0
        var dead = 0
        for depot in sub.depots {
            guard let res = healthResult(for: depot) else { continue }
            probed += 1
            if res.status.isHealthy {
                healthy += 1
            } else {
                dead += 1
            }
        }
        return (probed, healthy, dead)
    }

    private func summarySubtitleText() -> String {
        guard let sub = subscription else { return "" }
        let activeText = sub.activeDepotName.isEmpty ? "默认仓库" : sub.activeDepotName
        let whText = sub.warehouseUrl.isEmpty ? sub.url : sub.warehouseUrl
        let statusPrefix: String
        if isProbingDepots, let progress = depotProbeProgress {
            statusPrefix = "正在核验子仓（\(progress.completed)/\(progress.total)）· 可用 \(progress.healthyCount) · 失效 \(progress.deadCount)"
        } else if isBusyGlobal, let progress = mergeProgressText, !progress.isEmpty {
            statusPrefix = progress
        } else if isBusyGlobal {
            statusPrefix = "正在同步多仓…"
        } else {
            let counts = depotHealthSummaryCounts()
            let healthSuffix = counts.probed > 0 ? " · 核验：可用 \(counts.healthy) / 失效 \(counts.dead)" : ""
            statusPrefix = "当前：\(activeText)（\(sub.siteCount) 站点 / \(sub.liveCount) 直播）\(healthSuffix)"
        }
        return "\(statusPrefix)\n\(whText)"
    }

    private func updateSummaryProgressRowInPlace() {
        guard !isManagementMode else { return }
        let summaryIndexPath = IndexPath(row: 0, section: 0)
        if let cell = tableView.cellForRow(at: summaryIndexPath) {
            cell.detailTextLabel?.text = summarySubtitleText()
            cell.detailTextLabel?.textColor = (isBusyGlobal || isProbingDepots) ? MarcoColors.accentTint : MarcoColors.secondaryText
        }
    }

    private func refreshVisibleDepotRow(forUrl url: String) {
        guard !isManagementMode, let visible = tableView.indexPathsForVisibleRows else { return }
        let cleanTarget = url.trimmingCharacters(in: .whitespacesAndNewlines)
        for ip in visible where ip.section == 1 && ip.row < cachedFilteredDepots.count {
            let cleanRowUrl = cachedFilteredDepots[ip.row].url.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanRowUrl == cleanTarget {
                UIView.performWithoutAnimation {
                    tableView.reloadRows(at: [ip], with: .none)
                }
                return
            }
        }
    }

    // MARK: - Depot Health Probing & Deletion Core

    @MainActor
    private func runDepotProbeAndWait(handler: SourceHealthProbeService.DepotProbeHandler?) async {
        guard let currentSub = subscription, !currentSub.depots.isEmpty else { return }
        cancelActiveOperation(resetState: true)
        let operationID = activeOperationID
        isBusyGlobal = true
        isProbingDepots = true
        depotProbeProgress = DepotHealthProbeProgress(
            completed: 0,
            total: currentSub.depots.count,
            healthyCount: 0,
            deadCount: 0,
            latestResult: nil
        )
        mergeProgressText = "正在核验子仓（0/\(currentSub.depots.count)）· 可用 0 · 失效 0"
        rebuildNavBarItems()
        tableView.reloadData()

        let results = await probeService.probeDepots(
            depots: currentSub.depots,
            persistResults: true,
            customHandler: handler
        ) { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeOperationID == operationID else { return }
                if let latest = progress.latestResult {
                    self.depotHealthByUrl[latest.depotUrl] = latest
                    self.refreshVisibleDepotRow(forUrl: latest.depotUrl)
                }
                if progress.completed >= (self.depotProbeProgress?.completed ?? 0) {
                    self.depotProbeProgress = progress
                    self.mergeProgressText = "正在核验子仓（\(progress.completed)/\(progress.total)）· 可用 \(progress.healthyCount) · 失效 \(progress.deadCount)"
                }
                self.updateSummaryProgressRowInPlace()
            }
        }

        guard activeOperationID == operationID else { return }
        for (url, res) in results {
            depotHealthByUrl[url] = res
        }
        isProbingDepots = false
        isBusyGlobal = false
        depotProbeProgress = nil
        mergeProgressText = nil
        activeTask = nil
        rebuildNavBarItems()
        tableView.reloadData()
        MarcoHaptics.success()
    }

    @MainActor
    private func performDeleteDepotsCore(
        _ depotsToDelete: [CmsDepot]
    ) async throws -> (entry: SubscriptionEntry, deletedCount: Int, switchedToFallback: CmsDepot?) {
        guard let currentSub = subscription else {
            throw MarcoError.invalidFormat("未选择多仓订阅")
        }
        cancelActiveOperation(resetState: true)
        isBusyGlobal = true
        defer {
            if isBusyGlobal {
                isBusyGlobal = false
                rebuildNavBarItems()
                tableView.reloadData()
            }
        }

        let result = try await store.deleteDepots(depotsToDelete, from: currentSub)
        let remainingLower = Set(
            result.entry.depots.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        depotHealthByUrl = depotHealthByUrl.filter { key, _ in
            remainingLower.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        subscription = result.entry
        selectedUrls.removeAll()
        isMultiSelectMode = false
        isBusyGlobal = false
        syncSubscriptionFromStore()
        onDepotUpdated?(result.entry)
        onManagementUpdated?()
        MarcoHaptics.success()
        return result
    }

    private func executeInteractiveDelete(_ depotsToDelete: [CmsDepot], failureTitle: String) {
        guard !depotsToDelete.isEmpty else { return }
        activeTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                _ = try await self.performDeleteDepotsCore(depotsToDelete)
            } catch {
                self.showMessage(title: failureTitle, message: error.localizedDescription)
            }
        }
    }

    // MARK: - Actions

    @objc private func handleLeftBarTapped() {
        activeTask?.cancel()
        cancelActiveOperation(resetState: true)
        if isMultiSelectMode {
            isMultiSelectMode = false
            selectedUrls.removeAll()
            rebuildNavBarItems()
            tableView.reloadData()
            return
        }
        if startedInManagementMode && !isManagementMode {
            exitDepotListMode()
            return
        }
        dismissPickerCleanly(animated: true)
    }

    @objc private func handleEnterMultiSelect() {
        guard subscription != nil, !isBusyGlobal else { return }
        if activeTask != nil || busyDepotUrl != nil {
            cancelActiveOperation(resetState: true)
        }
        MarcoHaptics.selection()
        isMultiSelectMode = true
        selectedUrls.removeAll()
        rebuildNavBarItems()
        tableView.reloadData()
    }

    @objc private func handleToggleSelectAll() {
        guard !isManagementMode, !isBusyGlobal else { return }
        MarcoHaptics.selection()
        let targetUrls = Set(selectAllTargetDepots.map(\.url))
        if targetUrls.isSubset(of: selectedUrls) {
            selectedUrls.subtract(targetUrls)
        } else {
            selectedUrls.formUnion(targetUrls)
        }
        rebuildNavBarItems()
        UIView.performWithoutAnimation {
            tableView.reloadSections(IndexSet([0, 1]), with: .none)
        }
    }

    @objc private func handleMergeAllDepots() {
        guard let sub = subscription, !isBusyGlobal else { return }
        let allDepots = sub.depots
        guard allDepots.count >= 2 else { return }
        executeDepotMerge(allDepots, isMergeAll: true)
    }

    @objc private func handleVerifyAllDepots() {
        if isProbingDepots {
            handleStopDepotProbe()
            return
        }
        guard let sub = subscription, !sub.depots.isEmpty, !isBusyGlobal else { return }
        MarcoHaptics.selection()
        activeTask = Task { @MainActor [weak self] in
            await self?.runDepotProbeAndWait(handler: nil)
        }
    }

    @objc private func handleStopDepotProbe() {
        guard isProbingDepots else { return }
        MarcoHaptics.selection()
        cancelActiveOperation(resetState: true)
        rebuildNavBarItems()
        tableView.reloadData()
    }

    @objc private func handleCleanDeadDepots() {
        guard let sub = subscription, !isBusyGlobal else { return }
        MarcoHaptics.selection()
        let counts = depotHealthSummaryCounts()
        guard counts.probed > 0 else {
            let alert = UIAlertController(
                title: "尚未核验子仓库",
                message: "请先点击「一键核验」检测全部子仓连通状态，再一键清理失效子仓。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "立即一键核验", style: .default) { [weak self] _ in
                self?.handleVerifyAllDepots()
            })
            presentAlertCleanly(alert)
            return
        }

        let deadDepots = deadDepotsInSubscription()
        guard !deadDepots.isEmpty else {
            showMessage(title: "暂无失效子仓", message: "当前所有已核验的子仓库均可正常连通。")
            return
        }
        guard sub.depots.count >= 2 else {
            showMessage(title: "无法清理", message: "多仓订阅至少需保留 1 个有效子仓库。")
            return
        }

        let willProtectActive = (deadDepots.count >= sub.depots.count)
        let detailMessage = willProtectActive
            ? "所有子仓均显示失效，将自动保留当前启用的子仓并清理其余 \(sub.depots.count - 1) 个子仓。"
            : "将删除 \(deadDepots.count) 个失效子仓；若包含当前启用子仓，将自动切换至首个可用子仓。"

        let alert = UIAlertController(
            title: "一键清理失效子仓？",
            message: detailMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确认清理", style: .destructive) { [weak self] _ in
            self?.executeInteractiveDelete(deadDepots, failureTitle: "清理失效子仓失败")
        })
        presentAlertCleanly(alert)
    }

    @objc private func handleDeleteSelectedDepots() {
        guard let sub = subscription, !isBusyGlobal else { return }
        let chosen = sub.depots.filter { selectedUrls.contains($0.url) }
        guard !chosen.isEmpty else { return }
        guard sub.depots.count >= 2 else {
            showMessage(title: "无法删除", message: "至少需保留 1 个有效子仓库。")
            return
        }
        MarcoHaptics.warning()
        let willProtectOne = (chosen.count >= sub.depots.count)
        let message = willProtectOne
            ? "多仓订阅至少需保留 1 个子仓，系统将保留当前启用子仓并删除其余 \(sub.depots.count - 1) 个已选子仓。"
            : "确定从当前多仓中删除已选的 \(chosen.count) 个子仓库？若包含当前启用子仓，系统将自动切换至首个剩余子仓。"

        let alert = UIAlertController(
            title: "删除已选子仓库？",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.executeInteractiveDelete(chosen, failureTitle: "删除子仓库失败")
        })
        presentAlertCleanly(alert)
    }

    @objc private func handleRefreshDirectory() {
        guard let currentSub = subscription, !isBusyGlobal else { return }
        MarcoHaptics.selection()
        cancelActiveOperation(resetState: true)
        let operationID = activeOperationID
        isBusyGlobal = true
        mergeProgressText = "正在刷新多仓目录…"
        rebuildNavBarItems()
        tableView.reloadData()

        activeTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let updated = try await self.store.refreshSubscription(currentSub)
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.subscription = updated
                self.isBusyGlobal = false
                self.mergeProgressText = nil
                self.activeTask = nil
                self.syncSubscriptionFromStore()
                self.onDepotUpdated?(updated)
                self.onManagementUpdated?()
                MarcoHaptics.success()
            } catch {
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.isBusyGlobal = false
                self.mergeProgressText = nil
                self.activeTask = nil
                self.rebuildNavBarItems()
                self.tableView.reloadData()
                self.showMessage(title: "刷新多仓失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func handleConfirmMerge() {
        guard let sub = subscription, !isBusyGlobal else { return }
        let chosen = sub.depots.filter { selectedUrls.contains($0.url) }
        guard chosen.count >= 2 else {
            showMessage(title: "请至少选择 2 个子仓库", message: "勾选 2 个及以上子仓库即可合并并自动按仓库分组。")
            return
        }
        executeDepotMerge(chosen, isMergeAll: false)
    }

    private func executeDepotMerge(_ depots: [CmsDepot], isMergeAll: Bool) {
        guard let currentSub = subscription, !isBusyGlobal else { return }
        let requestedCount = depots.count
        MarcoHaptics.medium()
        cancelActiveOperation(resetState: true)
        let operationID = activeOperationID
        isBusyGlobal = true
        mergeProgressText = "正在并发合并子仓（0/\(requestedCount)）…"
        rebuildNavBarItems()
        tableView.reloadData()

        activeTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let updated = try await self.store.mergeDepots(
                    depots,
                    for: currentSub
                ) { [weak self] done, total, name in
                    Task { @MainActor [weak self] in
                        guard let self = self,
                              self.isBusyGlobal,
                              self.activeOperationID == operationID
                        else { return }
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let suffix = cleanName.isEmpty ? "" : "：\(cleanName)"
                        self.mergeProgressText = "正在并发合并子仓（\(done)/\(total)）\(suffix)…"
                        self.updateSummaryProgressRowInPlace()
                    }
                }
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.subscription = updated
                self.isBusyGlobal = false
                self.mergeProgressText = nil
                self.activeTask = nil
                self.isMultiSelectMode = false
                self.selectedUrls.removeAll()
                self.syncSubscriptionFromStore()
                self.onDepotUpdated?(updated)
                self.onManagementUpdated?()
                MarcoHaptics.success()

                let activeSummary = updated.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "合并线路"
                    : updated.activeDepotName
                let receiptTitle = isMergeAll ? "一键全选合并完成" : "多仓合并完成"
                let receiptMessage = "已并发处理 \(requestedCount) 个子仓库（失效或超时子仓已自动跳过）。\n当前线路：\(activeSummary)\n共聚合 \(updated.siteCount) 个站点 / \(updated.liveCount) 条直播源，并已按仓库自动分组。"
                let alert = UIAlertController(title: receiptTitle, message: receiptMessage, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好的", style: .default) { [weak self] _ in
                    guard let self = self, self.dismissOnSwitch else { return }
                    self.dismissPickerCleanly(animated: true)
                })
                self.presentAlertCleanly(alert)
            } catch {
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.isBusyGlobal = false
                self.mergeProgressText = nil
                self.activeTask = nil
                self.rebuildNavBarItems()
                self.tableView.reloadData()
                self.showMessage(title: "合并子仓库失败", message: error.localizedDescription)
            }
        }
    }

    private func switchToDepot(_ depot: CmsDepot) {
        guard let currentSub = subscription else { return }
        if busyDepotUrl == depot.url && activeTask != nil {
            return
        }
        MarcoHaptics.selection()
        cancelActiveOperation(resetState: true)
        let operationID = activeOperationID
        busyDepotUrl = depot.url
        tableView.isUserInteractionEnabled = true
        rebuildNavBarItems()
        tableView.reloadData()

        let timeoutSeconds = max(0.2, depotSwitchUiTimeoutSeconds)
        let overrideHandler = depotSwitchOverrideForTesting
        let storeRef = store

        activeTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let updated: SubscriptionEntry = try await marcoWithHardTimeout(
                    seconds: timeoutSeconds,
                    timeoutError: MarcoError.networkFailure("子仓库切换超时（\(String(format: "%.1f", timeoutSeconds))s），请检查网络或尝试其他线路。")
                ) {
                    if let overrideHandler {
                        return try await overrideHandler(depot, currentSub)
                    }
                    return try await storeRef.switchDepot(depot, for: currentSub)
                }
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.subscription = updated
                self.busyDepotUrl = nil
                self.activeTask = nil
                self.syncSubscriptionFromStore()
                self.onDepotUpdated?(updated)
                self.onManagementUpdated?()
                MarcoHaptics.success()
                if self.dismissOnSwitch {
                    self.dismissPickerCleanly(animated: true)
                }
            } catch {
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.busyDepotUrl = nil
                self.activeTask = nil
                self.rebuildNavBarItems()
                self.tableView.reloadData()
                self.showMessage(
                    title: "切换子仓库失败",
                    message: "「\(depot.name)」暂不可用，已保留当前线路。\n原因：\(error.localizedDescription)"
                )
            }
        }
    }

    private func openImportSubscriptionSheet() {
        MarcoHaptics.selection()
        AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: store) { [weak self] in
            guard let self = self else { return }
            self.onManagementUpdated?()
            if let multiSub = self.store.activeMultiDepotSubscription() {
                self.enterDepotListMode(for: multiSub)
            } else {
                self.tableView.reloadData()
            }
        }
    }

    private func openConfigCenter() {
        MarcoHaptics.selection()
        ConfigCenterViewController.presentSheet(from: self, store: store)
    }

    private func refreshSingleDepotSubscription(_ sub: SubscriptionEntry) {
        guard !isBusyGlobal else { return }
        MarcoHaptics.selection()
        cancelActiveOperation(resetState: true)
        let operationID = activeOperationID
        isBusyGlobal = true
        rebuildNavBarItems()
        tableView.reloadData()

        activeTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let updated = try await self.store.refreshSubscription(sub)
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.isBusyGlobal = false
                self.activeTask = nil
                self.onManagementUpdated?()
                MarcoHaptics.success()
                if !updated.depots.isEmpty {
                    self.enterDepotListMode(for: updated)
                } else {
                    self.rebuildNavBarItems()
                    self.tableView.reloadData()
                    self.showMessage(
                        title: "订阅已刷新",
                        message: "「\(updated.name)」当前为单仓订阅，共 \(updated.siteCount) 个站点 / \(updated.liveCount) 条直播源。"
                    )
                }
            } catch {
                guard !Task.isCancelled, self.activeOperationID == operationID else { return }
                self.isBusyGlobal = false
                self.activeTask = nil
                self.rebuildNavBarItems()
                self.tableView.reloadData()
                self.showMessage(title: "刷新订阅失败", message: error.localizedDescription)
            }
        }
    }

    private func presentSingleDepotOptions(for sub: SubscriptionEntry, sourceCell: UITableViewCell?) {
        let sheet = UIAlertController(
            title: sub.name,
            message: "当前订阅为单仓配置（\(sub.siteCount) 站点 / \(sub.liveCount) 直播），不包含多仓子仓库列表。",
            preferredStyle: .actionSheet
        )
        if !sub.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sheet.addAction(UIAlertAction(title: "刷新此订阅", style: .default) { [weak self] _ in
                self?.refreshSingleDepotSubscription(sub)
            })
        }
        sheet.addAction(UIAlertAction(title: "导入多仓 / 订阅配置", style: .default) { [weak self] _ in
            self?.openImportSubscriptionSheet()
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        anchorActionSheet(sheet, to: sourceCell)
        present(sheet, animated: true)
    }

    // MARK: - UISearchResultsUpdating

    public func updateSearchResults(for searchController: UISearchController) {
        guard !isManagementMode, isViewLoaded else { return }
        let nextQuery = searchController.searchBar.text ?? ""
        guard nextQuery != searchQuery else { return }
        searchQuery = nextQuery
        rebuildFilteredDepots()
        if isMultiSelectMode {
            rebuildNavBarItems()
        }
        if viewIfLoaded?.window != nil {
            tableView.reloadSections(IndexSet(integer: 1), with: .none)
        } else {
            tableView.reloadData()
        }
    }

    // MARK: - UITableViewDataSource & Delegate

    public override func numberOfSections(in tableView: UITableView) -> Int {
        isManagementMode ? 3 : 2
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isManagementMode {
            switch section {
            case 0:
                return "快捷操作"
            case 1:
                let count = visibleSubscriptions().count
                return count > 0 ? "已导入订阅（共 \(count) 个）" : "已导入订阅"
            default:
                return "多仓与合并说明"
            }
        }

        if section == 0 {
            return "多仓订阅信息"
        }
        let totalDepots = subscription?.depots.count ?? 0
        let filteredCount = cachedFilteredDepots.count
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return isMultiSelectMode
                ? "勾选子仓库进行合并或删除（共 \(filteredCount) 个）"
                : "全部子仓库（共 \(filteredCount) 个）"
        }
        return "搜索结果（\(filteredCount) / \(totalDepots)）"
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if isManagementMode {
            if section == 1 {
                return "点击多仓订阅即可进入子仓库切换与全选合并界面；也可随时导入新的多仓配置。"
            }
            return nil
        }
        if section == 1 {
            return "若某个上游子仓库临时失效或超时，可点击「一键核验」检测连通性并一键清理失效子仓，或左滑单条删除、进入「多选管理」批量合并或删除。"
        }
        return nil
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if isManagementMode {
            switch section {
            case 0:
                return 2
            case 1:
                return max(visibleSubscriptions().count, 1)
            default:
                return 1
            }
        }
        if section == 0 {
            let depotCount = subscription?.depots.count ?? 0
            if depotCount >= 2 { return 3 }
            if depotCount == 1 { return 2 }
            return 1
        }
        return max(cachedFilteredDepots.count, 1)
    }

    private func makeMergeAllActionCell() -> UITableViewCell {
        let depotCount = subscription?.depots.count ?? 0
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.selectionStyle = .none

        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "marco.multidepot.merge_all_button"
        let title = isBusyGlobal
            ? (isProbingDepots ? "正在核验子仓…" : "正在并发合并（共 \(depotCount) 仓）…")
            : "一键全选合并（共 \(depotCount) 仓）"
        button.setTitle(title, for: .normal)
        button.setImage(
            MarcoSymbols.image("square.stack.3d.up.fill", pointSize: 15, weight: .semibold, hierarchicalColor: .white),
            for: .normal
        )
        button.titleLabel?.font = MarcoTypography.bodySemibold
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
        button.tintColor = .white
        button.setTitleColor(.white, for: .normal)
        button.setTitleColor(UIColor.white.withAlphaComponent(0.75), for: .disabled)
        button.imageEdgeInsets = UIEdgeInsets(top: 0, left: -4, bottom: 0, right: 4)
        button.contentEdgeInsets = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        button.applyContinuousCorners(MarcoRadii.poster)
        let enabled = !isBusyGlobal
        button.isEnabled = enabled
        button.backgroundColor = enabled
            ? MarcoColors.accentTint
            : MarcoColors.accentTint.withAlphaComponent(0.50)
        button.addTarget(self, action: #selector(handleMergeAllDepots), for: .touchUpInside)

        cell.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            button.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
            button.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
            button.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
        ])
        return cell
    }

    private func makeMultiSelectActionCell() -> UITableViewCell {
        let selectedCount = selectedUrls.count
        let depotCount = subscription?.depots.count ?? 0
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.selectionStyle = .none

        let mergeButton = UIButton(type: .system)
        mergeButton.translatesAutoresizingMaskIntoConstraints = false
        mergeButton.accessibilityIdentifier = "marco.multidepot.merge_all_button"
        mergeButton.setTitle(selectedCount > 0 ? "合并已选 (\(selectedCount))" : "合并已选", for: .normal)
        mergeButton.setImage(
            MarcoSymbols.image("square.stack.3d.up.fill", pointSize: 13.5, weight: .semibold, hierarchicalColor: .white),
            for: .normal
        )
        mergeButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        mergeButton.titleLabel?.adjustsFontSizeToFitWidth = true
        mergeButton.titleLabel?.minimumScaleFactor = 0.82
        mergeButton.tintColor = .white
        mergeButton.setTitleColor(.white, for: .normal)
        mergeButton.setTitleColor(UIColor.white.withAlphaComponent(0.75), for: .disabled)
        mergeButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        mergeButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        mergeButton.applyContinuousCorners(MarcoRadii.poster)
        let mergeEnabled = !isBusyGlobal && selectedCount >= 2
        mergeButton.isEnabled = mergeEnabled
        mergeButton.backgroundColor = mergeEnabled
            ? MarcoColors.accentTint
            : MarcoColors.accentTint.withAlphaComponent(0.45)
        mergeButton.addTarget(self, action: #selector(handleConfirmMerge), for: .touchUpInside)

        let deleteButton = UIButton(type: .system)
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.accessibilityIdentifier = "marco.multidepot.delete_selected_button"
        deleteButton.setTitle(selectedCount > 0 ? "删除已选 (\(selectedCount))" : "删除已选", for: .normal)
        deleteButton.setImage(
            MarcoSymbols.image("trash", pointSize: 13.5, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
            for: .normal
        )
        deleteButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        deleteButton.titleLabel?.adjustsFontSizeToFitWidth = true
        deleteButton.titleLabel?.minimumScaleFactor = 0.82
        deleteButton.tintColor = MarcoColors.destructive
        deleteButton.setTitleColor(MarcoColors.destructive, for: .normal)
        deleteButton.setTitleColor(MarcoColors.destructive.withAlphaComponent(0.45), for: .disabled)
        deleteButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        deleteButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        deleteButton.applyContinuousCorners(MarcoRadii.poster)
        let deleteEnabled = !isBusyGlobal && selectedCount >= 1 && depotCount >= 2
        deleteButton.isEnabled = deleteEnabled
        deleteButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(deleteEnabled ? 0.14 : 0.07)
        deleteButton.addTarget(self, action: #selector(handleDeleteSelectedDepots), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [mergeButton, deleteButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        cell.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 42),
        ])
        return cell
    }

    private func makeHealthActionsCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.selectionStyle = .none

        let deadCount = deadDepotsInSubscription().count
        let depotCount = subscription?.depots.count ?? 0

        let verifyButton = UIButton(type: .system)
        verifyButton.translatesAutoresizingMaskIntoConstraints = false
        verifyButton.accessibilityIdentifier = "marco.multidepot.verify_all_button"
        if isProbingDepots {
            verifyButton.setTitle("停止核验", for: .normal)
            verifyButton.setImage(
                MarcoSymbols.image("stop.circle", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
                for: .normal
            )
            verifyButton.tintColor = MarcoColors.destructive
            verifyButton.setTitleColor(MarcoColors.destructive, for: .normal)
            verifyButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(0.14)
            verifyButton.isEnabled = true
        } else {
            verifyButton.setTitle("一键核验", for: .normal)
            verifyButton.setImage(
                MarcoSymbols.image("checkmark.shield", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.accentTint),
                for: .normal
            )
            verifyButton.tintColor = MarcoColors.accentTint
            verifyButton.setTitleColor(MarcoColors.accentTint, for: .normal)
            verifyButton.setTitleColor(MarcoColors.accentTint.withAlphaComponent(0.45), for: .disabled)
            verifyButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
            verifyButton.isEnabled = !isBusyGlobal && depotCount > 0
        }
        verifyButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        verifyButton.titleLabel?.adjustsFontSizeToFitWidth = true
        verifyButton.titleLabel?.minimumScaleFactor = 0.82
        verifyButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        verifyButton.contentEdgeInsets = UIEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        verifyButton.applyContinuousCorners(12)
        verifyButton.addTarget(self, action: #selector(handleVerifyAllDepots), for: .touchUpInside)

        let cleanButton = UIButton(type: .system)
        cleanButton.translatesAutoresizingMaskIntoConstraints = false
        cleanButton.accessibilityIdentifier = "marco.multidepot.clean_dead_button"
        let cleanTitle = deadCount > 0 ? "清理失效 (\(deadCount))" : "一键清理失效子仓"
        cleanButton.setTitle(cleanTitle, for: .normal)
        cleanButton.setImage(
            MarcoSymbols.image("trash", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
            for: .normal
        )
        cleanButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        cleanButton.titleLabel?.adjustsFontSizeToFitWidth = true
        cleanButton.titleLabel?.minimumScaleFactor = 0.80
        cleanButton.tintColor = MarcoColors.destructive
        cleanButton.setTitleColor(MarcoColors.destructive, for: .normal)
        cleanButton.setTitleColor(MarcoColors.destructive.withAlphaComponent(0.45), for: .disabled)
        cleanButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        cleanButton.contentEdgeInsets = UIEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        cleanButton.applyContinuousCorners(12)
        let cleanEnabled = !isBusyGlobal && depotCount >= 2
        cleanButton.isEnabled = cleanEnabled
        cleanButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(cleanEnabled ? 0.12 : 0.06)
        cleanButton.addTarget(self, action: #selector(handleCleanDeadDepots), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [verifyButton, cleanButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        cell.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
        return cell
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if isManagementMode {
            return makeManagementCell(tableView: tableView, indexPath: indexPath)
        }
        guard let sub = subscription else {
            return makeValueCell(title: "未选择多仓订阅")
        }

        if indexPath.section == 0 {
            if sub.depots.count >= 2 {
                if indexPath.row == 1 {
                    return isMultiSelectMode ? makeMultiSelectActionCell() : makeMergeAllActionCell()
                }
                if indexPath.row == 2 {
                    return makeHealthActionsCell()
                }
            } else if indexPath.row == 1 && sub.depots.count == 1 {
                return makeHealthActionsCell()
            }

            let cell = makeSubtitleCell(
                title: "\(sub.name) · \(sub.depots.count) 仓",
                subtitle: summarySubtitleText()
            )
            cell.detailTextLabel?.numberOfLines = 4
            cell.detailTextLabel?.textColor = (isBusyGlobal || isProbingDepots) ? MarcoColors.accentTint : MarcoColors.secondaryText
            cell.selectionStyle = .none
            if isProbingDepots {
                let stopBtn = UIButton(type: .system)
                stopBtn.setTitle("停止", for: .normal)
                stopBtn.setImage(
                    MarcoSymbols.image("stop.circle", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
                    for: .normal
                )
                stopBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
                stopBtn.tintColor = MarcoColors.destructive
                stopBtn.setTitleColor(MarcoColors.destructive, for: .normal)
                stopBtn.backgroundColor = MarcoColors.destructive.withAlphaComponent(0.14)
                stopBtn.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
                stopBtn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 9, bottom: 5, right: 9)
                stopBtn.applyContinuousCorners(11)
                stopBtn.sizeToFit()
                stopBtn.accessibilityIdentifier = "marco.multidepot.probe_stop_button"
                stopBtn.addTarget(self, action: #selector(handleStopDepotProbe), for: .touchUpInside)
                cell.accessoryView = stopBtn
            } else if isBusyGlobal {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                cell.accessoryView = spinner
            } else {
                cell.accessoryView = nil
            }
            return cell
        }

        let depots = cachedFilteredDepots
        if depots.isEmpty || indexPath.row >= depots.count {
            let empty = makeValueCell(title: "未找到匹配的子仓库")
            empty.textLabel?.textColor = MarcoColors.secondaryText
            empty.selectionStyle = .none
            return empty
        }

        let depot = depots[indexPath.row]
        let isActive = isActiveDepot(depot)
        let isLoadingThis = (busyDepotUrl == depot.url)
        let cell = tableView.dequeueReusableCell(
            withIdentifier: MultiDepotRowCell.reuseIdentifier,
            for: indexPath
        ) as! MultiDepotRowCell
        cell.configure(
            depot: depot,
            isActive: isActive,
            isLoading: isLoadingThis,
            isMultiSelectMode: isMultiSelectMode,
            isSelected: selectedUrls.contains(depot.url),
            healthResult: healthResult(for: depot)
        )
        return cell
    }

    private func makeManagementCell(tableView: UITableView, indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                let cell = makeSubtitleCell(
                    title: "导入多仓 / 订阅配置",
                    subtitle: "支持多仓目录链接、单仓 JSON 订阅及本地配置",
                    accessory: .disclosureIndicator
                )
                cell.imageView?.image = MarcoSymbols.image(
                    "plus.circle.fill",
                    pointSize: 20,
                    weight: .semibold,
                    hierarchicalColor: MarcoColors.accentTint
                )
                cell.accessibilityIdentifier = "marco.multidepot.import_action"
                return cell
            }
            let cell = makeSubtitleCell(
                title: "前往配置与网盘中心",
                subtitle: "管理个人网盘授权、优先级排序与局域网配置快传",
                accessory: .disclosureIndicator
            )
            cell.imageView?.image = MarcoSymbols.image(
                "slider.horizontal.3",
                pointSize: 18,
                weight: .semibold,
                hierarchicalColor: MarcoColors.accentTint
            )
            cell.accessibilityIdentifier = "marco.multidepot.config_center_action"
            return cell

        case 1:
            let subs = visibleSubscriptions()
            if subs.isEmpty {
                let cell = makeSubtitleCell(
                    title: "暂未导入多仓或订阅配置",
                    subtitle: "点击上方「导入多仓 / 订阅配置」即可添加多仓目录或单仓订阅。"
                )
                cell.textLabel?.textColor = MarcoColors.secondaryText
                cell.selectionStyle = .none
                return cell
            }
            let sub = subs[indexPath.row]
            let cell = tableView.dequeueReusableCell(
                withIdentifier: MultiDepotSubscriptionRowCell.reuseIdentifier,
                for: indexPath
            ) as! MultiDepotSubscriptionRowCell
            cell.configure(subscription: sub, isBusy: isBusyGlobal)
            cell.onManageTapped = { [weak self] in
                self?.enterDepotListMode(for: sub, autoMergeAll: false)
            }
            cell.onMergeAllTapped = { [weak self] in
                self?.enterDepotListMode(for: sub, autoMergeAll: true)
            }
            return cell

        default:
            let cell = makeSubtitleCell(
                title: "什么是多仓与全选合并？",
                subtitle: "• 多仓订阅包含多个独立子仓库线路，导入后可在此快速搜索与切换子仓库。\n• 开启「一键全选合并」或「多选管理」后，客户端会并发拉取所选子仓、自动跳过失效或超时线路，并按仓库名称自动分组。\n• 点击「一键核验」可并发检测各子仓连通性与片源数量，支持一键清理失效子仓、左滑单删与多选批量删除。"
            )
            cell.imageView?.image = MarcoSymbols.image(
                "info.circle",
                pointSize: 18,
                weight: .medium,
                hierarchicalColor: MarcoColors.secondaryText
            )
            cell.selectionStyle = .none
            return cell
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        if isManagementMode {
            switch indexPath.section {
            case 0:
                if indexPath.row == 0 {
                    openImportSubscriptionSheet()
                } else {
                    openConfigCenter()
                }
            case 1:
                let subs = visibleSubscriptions()
                guard indexPath.row < subs.count else { return }
                let sub = subs[indexPath.row]
                if !sub.depots.isEmpty {
                    MarcoHaptics.selection()
                    enterDepotListMode(for: sub, autoMergeAll: false)
                } else {
                    presentSingleDepotOptions(for: sub, sourceCell: tableView.cellForRow(at: indexPath))
                }
            default:
                break
            }
            return
        }

        guard indexPath.section == 1 else { return }
        let depots = cachedFilteredDepots
        guard indexPath.row < depots.count else { return }
        let depot = depots[indexPath.row]

        if isMultiSelectMode {
            guard !isBusyGlobal else { return }
            MarcoHaptics.selection()
            if selectedUrls.contains(depot.url) {
                selectedUrls.remove(depot.url)
            } else {
                selectedUrls.insert(depot.url)
            }
            rebuildNavBarItems()
            UIView.performWithoutAnimation {
                if (subscription?.depots.count ?? 0) >= 2 {
                    tableView.reloadRows(at: [IndexPath(row: 1, section: 0), indexPath], with: .none)
                } else {
                    tableView.reloadRows(at: [indexPath], with: .none)
                }
            }
            return
        }

        switchToDepot(depot)
    }

    public override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard !isManagementMode,
              !isMultiSelectMode,
              !isBusyGlobal,
              indexPath.section == 1,
              let sub = subscription,
              sub.depots.count >= 2,
              indexPath.row < cachedFilteredDepots.count
        else {
            return nil
        }

        let depot = cachedFilteredDepots[indexPath.row]
        let deleteAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            self?.executeInteractiveDelete([depot], failureTitle: "删除子仓库失败")
            done(true)
        }
        deleteAction.image = UIImage(systemName: "trash")

        let cfg = UISwipeActionsConfiguration(actions: [deleteAction])
        cfg.performsFirstActionWithFullSwipe = false
        return cfg
    }
}
