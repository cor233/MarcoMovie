// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Netdisk Playback Quality & 11-Drive Priority Reorder Sheet

import MarcoIOSCore
import UIKit

/// Native UIKit Netdisk Quality & Priority Reorder Sheet:
/// - Top section: 3 playback quality mode pills (`原画优先`, `智能均衡`, `流畅省流`).
/// - Adaptive quick-pin drive chips for all 11 mainstream drives with brand colors & login status.
/// - Reorderable `UITableView` (`isEditing = true`) editing `prefs.netdiskDriveOrder`.
/// - Switch for `prefs.prioritizeLoggedInDrives` ("优先展示已登录网盘线路").
/// - Persists immediately via `store.storage.updatePreferences { ... }`, invokes `store.syncAllNetdiskCredentials()`, and triggers `onSaved?()`.
public final class IOSDrivePrioritySheetViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum QualityMode: CaseIterable {
        case original
        case auto
        case smooth

        var title: String {
            switch self {
            case .original: return "原画优先"
            case .auto: return "智能均衡"
            case .smooth: return "流畅省流"
            }
        }

        var subtitle: String {
            switch self {
            case .original: return "优先 4K / HDR 网盘原画直出"
            case .auto: return "按网络与登录态智能匹配"
            case .smooth: return "优先 1080P 流畅秒播省流量"
            }
        }

        var symbolName: String {
            switch self {
            case .original: return "tv.fill"
            case .auto: return "wand.and.stars"
            case .smooth: return "bolt.horizontal.circle.fill"
            }
        }

        /// Canonical value persisted into `PlaybackPreferences.netdiskQuality` / `preferredQuality`.
        var storageQualityValue: String {
            switch self {
            case .original: return "4k_hdr"
            case .auto: return "auto"
            case .smooth: return "1080p"
            }
        }

        var storagePreferredQualityValue: String {
            switch self {
            case .original: return "4k_netdisk"
            case .auto: return "auto"
            case .smooth: return "1080p"
            }
        }

        static func from(preferences: PlaybackPreferences) -> QualityMode {
            let norm = preferences.netdiskQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let pref = preferences.preferredQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if norm == "4k_hdr" || norm == "original" || pref == "4k_netdisk" || pref == "4k_hdr" {
                return .original
            }
            if norm == "1080p" || norm == "smooth" || pref == "1080p" || pref == "1080p_direct" {
                return .smooth
            }
            return .auto
        }
    }

    private let store: AppStateStore
    private let onSaved: (() -> Void)?

    private var driveOrder: [String] = []
    private var selectedQualityMode: QualityMode = .auto
    private var prioritizeLoggedIn: Bool = true
    private var lastChipColumns: Int = 0

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let qualityStack = UIStackView()
    private let quickChipGrid = UIStackView()
    private let reorderTableView = UITableView(frame: .zero, style: .plain)
    private let effectiveOrderLabel = UILabel()
    private let loggedInSwitch = UISwitch()
    private var tableHeightConstraint: NSLayoutConstraint?

    private static var allDriveKeys: [String] {
        NetdiskProvider.defaultOrder.map(\.rawValue)
    }

    // MARK: - Required Static Presenter

    public static func presentSheet(
        from presenter: UIViewController,
        store: AppStateStore = .shared,
        onSaved: (() -> Void)? = nil
    ) {
        let vc = IOSDrivePrioritySheetViewController(store: store, onSaved: onSaved)
        let options = MarcoModalOptions(
            detents: [.large],
            preferredFormSheetSize: CGSize(width: 540, height: 680),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    // MARK: - Init

    public init(store: AppStateStore = .shared, onSaved: (() -> Void)? = nil) {
        self.store = store
        self.onSaved = onSaved
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "默认播放来源与盘序"
        view.backgroundColor = MarcoColors.canvasBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(handleResetDefault)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleClose)
        )

        loadFromPreferences()
        setupUI()
        refreshAllSections()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let cols = resolvedChipColumnCount()
        if cols != lastChipColumns {
            rebuildQuickPinChips()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
        {
            refreshAllSections()
        }
    }

    private func resolvedChipColumnCount() -> Int {
        if traitCollection.horizontalSizeClass == .regular || view.bounds.width >= 480 {
            return 4
        }
        return 3
    }

    private func loadFromPreferences() {
        let prefs = store.storage.preferences()
        selectedQualityMode = QualityMode.from(preferences: prefs)
        prioritizeLoggedIn = prefs.prioritizeLoggedInDrives
        driveOrder = Self.normalizedDriveOrder(prefs.netdiskDriveOrder)
    }

    private static func normalizedDriveOrder(_ raw: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for key in raw {
            if let provider = NetdiskProvider.fromKey(key), seen.insert(provider.rawValue).inserted {
                result.append(provider.rawValue)
            }
        }
        for key in allDriveKeys where seen.insert(key).inserted {
            result.append(key)
        }
        return result
    }

    // MARK: - UI Setup

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 16
        contentStack.alignment = .fill
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 14),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -28),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),
        ])

        // Section 1: 3 Playback Quality Mode Pills
        contentStack.addArrangedSubview(makeSectionHeader("画质与解码偏好"))
        qualityStack.axis = .horizontal
        qualityStack.spacing = 8
        qualityStack.distribution = .fillEqually
        contentStack.addArrangedSubview(qualityStack)

        // Section 2: Quick-Pin 11 Drives (Adaptive Wrapping Grid)
        contentStack.addArrangedSubview(makeSectionHeader("快速置顶首选网盘（轻点直接排第 1）"))
        quickChipGrid.axis = .vertical
        quickChipGrid.spacing = 8
        contentStack.addArrangedSubview(quickChipGrid)

        // Section 3: Reorderable UITableView
        contentStack.addArrangedSubview(makeSectionHeader("网盘优先顺序（拖拽右侧手柄排序）"))
        let tableCard = UIView()
        tableCard.backgroundColor = MarcoColors.cardSurface
        tableCard.applyContinuousCorners(MarcoRadii.card)
        tableCard.applyHairlineBorder()

        reorderTableView.translatesAutoresizingMaskIntoConstraints = false
        reorderTableView.backgroundColor = .clear
        reorderTableView.isScrollEnabled = false
        reorderTableView.isEditing = true
        reorderTableView.allowsSelectionDuringEditing = false
        reorderTableView.rowHeight = 58
        reorderTableView.separatorInset = UIEdgeInsets(top: 0, left: 52, bottom: 0, right: 0)
        reorderTableView.dataSource = self
        reorderTableView.delegate = self
        tableCard.addSubview(reorderTableView)

        let th = reorderTableView.heightAnchor.constraint(equalToConstant: CGFloat(driveOrder.count) * 58)
        tableHeightConstraint = th
        NSLayoutConstraint.activate([
            reorderTableView.topAnchor.constraint(equalTo: tableCard.topAnchor),
            reorderTableView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            reorderTableView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            reorderTableView.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),
            th,
        ])
        contentStack.addArrangedSubview(tableCard)

        effectiveOrderLabel.font = MarcoTypography.caption
        effectiveOrderLabel.textColor = MarcoColors.secondaryText
        effectiveOrderLabel.numberOfLines = 0
        contentStack.addArrangedSubview(effectiveOrderLabel)

        // Section 4: Prioritize Logged-in Drives Switch
        let switchCard = UIView()
        switchCard.backgroundColor = MarcoColors.cardSurface
        switchCard.applyContinuousCorners(MarcoRadii.card)
        switchCard.applyHairlineBorder()

        let iconWrap = UIView()
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.backgroundColor = MarcoColors.success.withAlphaComponent(0.16)
        iconWrap.applyContinuousCorners(8)
        let iconIv = UIImageView(image: MarcoSymbols.image("checkmark.shield.fill", pointSize: 16, weight: .semibold, hierarchicalColor: MarcoColors.success))
        iconIv.translatesAutoresizingMaskIntoConstraints = false
        iconIv.contentMode = .scaleAspectFit
        iconWrap.addSubview(iconIv)

        let switchTitle = UILabel()
        switchTitle.translatesAutoresizingMaskIntoConstraints = false
        switchTitle.text = "优先展示已登录网盘线路"
        switchTitle.font = MarcoTypography.bodySemibold
        switchTitle.textColor = MarcoColors.primaryText

        loggedInSwitch.translatesAutoresizingMaskIntoConstraints = false
        loggedInSwitch.onTintColor = MarcoColors.accentTint
        loggedInSwitch.addTarget(self, action: #selector(handleTogglePrioritizeLoggedIn), for: .valueChanged)

        switchCard.addSubview(iconWrap)
        switchCard.addSubview(switchTitle)
        switchCard.addSubview(loggedInSwitch)

        NSLayoutConstraint.activate([
            iconWrap.leadingAnchor.constraint(equalTo: switchCard.leadingAnchor, constant: 14),
            iconWrap.centerYAnchor.constraint(equalTo: switchCard.centerYAnchor),
            iconWrap.widthAnchor.constraint(equalToConstant: 30),
            iconWrap.heightAnchor.constraint(equalToConstant: 30),

            iconIv.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            iconIv.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),

            switchTitle.leadingAnchor.constraint(equalTo: iconWrap.trailingAnchor, constant: 12),
            switchTitle.trailingAnchor.constraint(lessThanOrEqualTo: loggedInSwitch.leadingAnchor, constant: -10),
            switchTitle.topAnchor.constraint(equalTo: switchCard.topAnchor, constant: 15),
            switchTitle.bottomAnchor.constraint(equalTo: switchCard.bottomAnchor, constant: -15),

            loggedInSwitch.trailingAnchor.constraint(equalTo: switchCard.trailingAnchor, constant: 14 * -1),
            loggedInSwitch.centerYAnchor.constraint(equalTo: switchCard.centerYAnchor),
        ])
        contentStack.addArrangedSubview(switchCard)

        let footerLabel = UILabel()
        footerLabel.text = "开启后，已登录网盘会自动排在未登录网盘之前，同时在各自组内严格保持上方您设定的先后盘序。"
        footerLabel.font = MarcoTypography.caption
        footerLabel.textColor = MarcoColors.tertiaryText
        footerLabel.numberOfLines = 0
        contentStack.addArrangedSubview(footerLabel)
    }

    private func makeSectionHeader(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = MarcoTypography.caption
        label.textColor = MarcoColors.secondaryText
        return label
    }

    // MARK: - Refresh Rendering

    private func refreshAllSections() {
        rebuildQualityPills()
        rebuildQuickPinChips()
        tableHeightConstraint?.constant = CGFloat(driveOrder.count) * 58
        reorderTableView.reloadData()
        loggedInSwitch.isOn = prioritizeLoggedIn
        updateEffectiveSummaryLabel()
    }

    private func rebuildQualityPills() {
        for sub in qualityStack.arrangedSubviews {
            qualityStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for mode in QualityMode.allCases {
            let isSelected = (mode == selectedQualityMode)
            let pill = UIButton(type: .system)
            pill.backgroundColor = isSelected
                ? MarcoColors.accentTint.withAlphaComponent(0.16)
                : MarcoColors.cardSurface
            pill.applyContinuousCorners(14)
            pill.applyHairlineBorder(
                color: isSelected ? MarcoColors.accentTint.withAlphaComponent(0.75) : MarcoColors.hairlineBorder,
                width: isSelected ? 1.25 : nil
            )

            let stack = UIStackView()
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 4
            stack.isUserInteractionEnabled = false
            stack.translatesAutoresizingMaskIntoConstraints = false

            let icon = UIImageView(image: MarcoSymbols.image(
                mode.symbolName,
                pointSize: 18,
                weight: .semibold,
                hierarchicalColor: isSelected ? MarcoColors.accentTint : MarcoColors.secondaryText
            ))
            icon.contentMode = .scaleAspectFit

            let titleLbl = UILabel()
            titleLbl.text = mode.title
            titleLbl.font = UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .bold : .semibold)
            titleLbl.textColor = isSelected ? MarcoColors.accentTint : MarcoColors.primaryText

            let subLbl = UILabel()
            subLbl.text = mode.subtitle
            subLbl.font = UIFont.systemFont(ofSize: 10.5, weight: .regular)
            subLbl.textColor = MarcoColors.secondaryText
            subLbl.textAlignment = .center
            subLbl.numberOfLines = 2

            stack.addArrangedSubview(icon)
            stack.addArrangedSubview(titleLbl)
            stack.addArrangedSubview(subLbl)

            pill.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: pill.topAnchor, constant: 11),
                stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -11),
                stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            ])

            pill.addAction(UIAction { [weak self] _ in
                self?.selectQualityMode(mode)
            }, for: .touchUpInside)
            qualityStack.addArrangedSubview(pill)
        }
    }

    private func rebuildQuickPinChips() {
        for sub in quickChipGrid.arrangedSubviews {
            quickChipGrid.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let columns = resolvedChipColumnCount()
        lastChipColumns = columns
        let keys = Self.allDriveKeys
        var index = 0
        while index < keys.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8
            row.distribution = .fillEqually

            let end = min(index + columns, keys.count)
            for idx in index..<end {
                row.addArrangedSubview(makeQuickPinChip(for: keys[idx]))
            }
            let remaining = columns - (end - index)
            if remaining > 0 {
                for _ in 0..<remaining {
                    let spacer = UIView()
                    spacer.isUserInteractionEnabled = false
                    row.addArrangedSubview(spacer)
                }
            }
            quickChipGrid.addArrangedSubview(row)
            index = end
        }
    }

    private func makeQuickPinChip(for driveKey: String) -> UIButton {
        let isTop = driveOrder.first == driveKey
        let isLoggedIn = store.storage.isNetdiskLoggedIn(driveKey)
        let brand = Self.driveBrandColor(for: driveKey)
        let shortName = Self.driveShortName(for: driveKey)

        let btn = UIButton(type: .system)
        btn.backgroundColor = isTop ? brand.withAlphaComponent(0.16) : MarcoColors.cardSurface
        btn.applyContinuousCorners(12)
        btn.applyHairlineBorder(
            color: isTop ? brand.withAlphaComponent(0.80) : MarcoColors.hairlineBorder,
            width: isTop ? 1.2 : nil
        )

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 5
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false

        let statusDot = UIView()
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.backgroundColor = isLoggedIn ? MarcoColors.success : MarcoColors.tertiaryText
        statusDot.layer.cornerRadius = 3.5
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
        ])

        let label = UILabel()
        label.text = isTop ? "\(shortName) · 首选" : shortName
        label.font = UIFont.systemFont(ofSize: 12.5, weight: isTop ? .bold : .semibold)
        label.textColor = isTop ? brand : MarcoColors.primaryText
        label.lineBreakMode = .byTruncatingTail
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.82

        row.addArrangedSubview(statusDot)
        row.addArrangedSubview(label)
        btn.addSubview(row)

        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
            row.topAnchor.constraint(equalTo: btn.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: btn.bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: btn.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(lessThanOrEqualTo: btn.trailingAnchor, constant: -6),
        ])

        btn.addAction(UIAction { [weak self] _ in
            self?.promoteDriveToTop(driveKey)
        }, for: .touchUpInside)
        return btn
    }

    private func updateEffectiveSummaryLabel() {
        let loggedSet = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })
        let effective: [String]
        if prioritizeLoggedIn {
            let logged = driveOrder.filter { loggedSet.contains($0) }
            let unlogged = driveOrder.filter { !loggedSet.contains($0) }
            effective = logged + unlogged
        } else {
            effective = driveOrder
        }
        let chain = effective.map { Self.driveShortName(for: $0) }.joined(separator: " > ")
        effectiveOrderLabel.text = "当前实际匹配顺序：\(chain)"
    }

    // MARK: - Persistence Mutations

    private func persistChanges() {
        let orderSnapshot = driveOrder
        let qualityMode = selectedQualityMode
        let prioritize = prioritizeLoggedIn
        store.storage.updatePreferences { prefs in
            prefs.netdiskDriveOrder = orderSnapshot
            prefs.prioritizeLoggedInDrives = prioritize
            prefs.netdiskQuality = qualityMode.storageQualityValue
            prefs.preferredQuality = qualityMode.storagePreferredQualityValue
        }
        _ = store.syncAllNetdiskCredentials()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        let storage = store.storage
        Task {
            if MarcoBuildCapabilities.hasCatpaw {
                await CatpawSourceHost.shared.syncNetdiskConfig(from: storage)
            }
        }
        onSaved?()
    }

    private func selectQualityMode(_ mode: QualityMode) {
        MarcoHaptics.selection()
        selectedQualityMode = mode
        persistChanges()
        refreshAllSections()
    }

    private func promoteDriveToTop(_ driveKey: String) {
        MarcoHaptics.selection()
        var next = [driveKey]
        next.append(contentsOf: driveOrder.filter { $0 != driveKey })
        driveOrder = next
        persistChanges()
        refreshAllSections()
    }

    @objc private func handleTogglePrioritizeLoggedIn() {
        MarcoHaptics.selection()
        prioritizeLoggedIn = loggedInSwitch.isOn
        persistChanges()
        updateEffectiveSummaryLabel()
    }

    @objc private func handleResetDefault() {
        MarcoHaptics.light()
        driveOrder = Self.allDriveKeys
        selectedQualityMode = .auto
        prioritizeLoggedIn = true
        persistChanges()
        refreshAllSections()
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    // MARK: - UITableViewDataSource & UITableViewDelegate

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        driveOrder.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let reuseId = "DrivePriorityRow"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseId)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: reuseId)

        let driveKey = driveOrder[indexPath.row]
        let isLoggedIn = store.storage.isNetdiskLoggedIn(driveKey)
        let brand = Self.driveBrandColor(for: driveKey)
        let providerName = NetdiskProvider.fromKey(driveKey)?.displayName ?? driveKey.uppercased()

        cell.backgroundColor = .clear
        cell.selectionStyle = .none

        let badge = makeRankBadgeImage(rank: indexPath.row + 1, color: brand, isFirst: indexPath.row == 0)
        cell.imageView?.image = badge
        cell.textLabel?.text = "\(providerName)  \(isLoggedIn ? "● 已登录" : "○ 未登录")"
        cell.textLabel?.font = MarcoTypography.cardTitle
        cell.textLabel?.textColor = MarcoColors.primaryText

        cell.detailTextLabel?.text = "匹配线路：\(Self.driveLineHints(for: driveKey))"
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = isLoggedIn ? MarcoColors.success : MarcoColors.secondaryText
        cell.showsReorderControl = true
        return cell
    }

    public func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        .none
    }

    public func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        false
    }

    public func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        true
    }

    public func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        guard sourceIndexPath.row != destinationIndexPath.row else { return }
        let moved = driveOrder.remove(at: sourceIndexPath.row)
        driveOrder.insert(moved, at: destinationIndexPath.row)
        MarcoHaptics.selection()
        persistChanges()
        refreshAllSections()
    }

    private func makeRankBadgeImage(rank: Int, color: UIColor, isFirst: Bool) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 8)
            (isFirst ? color : color.withAlphaComponent(0.16)).setFill()
            path.fill()
            let text = "\(rank)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .heavy),
                .foregroundColor: isFirst ? UIColor.white : color,
            ]
            let textSize = text.size(withAttributes: attrs)
            text.draw(
                at: CGPoint(x: (size.width - textSize.width) * 0.5, y: (size.height - textSize.height) * 0.5),
                withAttributes: attrs
            )
        }
    }

    // MARK: - Brand Color & Label Helpers

    private static func canonicalDriveKey(_ driveKey: String) -> String {
        NetdiskProvider.fromKey(driveKey)?.rawValue
            ?? driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func driveBrandColor(for driveKey: String) -> UIColor {
        switch canonicalDriveKey(driveKey) {
        case "quark": return UIColor(red: 0.169, green: 0.482, blue: 1.000, alpha: 1.0)
        case "uc": return UIColor(red: 1.000, green: 0.541, blue: 0.000, alpha: 1.0)
        case "baidu": return UIColor(red: 0.200, green: 0.400, blue: 1.000, alpha: 1.0)
        case "ali": return UIColor(red: 0.431, green: 0.337, blue: 0.812, alpha: 1.0)
        case "115": return UIColor(red: 0.102, green: 0.620, blue: 0.459, alpha: 1.0)
        case "xunlei": return UIColor(red: 0.008, green: 0.518, blue: 0.780, alpha: 1.0)
        case "guangya": return UIColor(red: 0.918, green: 0.345, blue: 0.047, alpha: 1.0)
        case "tianyi": return UIColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)
        case "yidong": return UIColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1.0)
        case "pan123": return UIColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 1.0)
        case "pikpak": return UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1.0)
        default: return MarcoColors.accentTint
        }
    }

    public static func driveShortName(for driveKey: String) -> String {
        switch canonicalDriveKey(driveKey) {
        case "quark": return "夸克"
        case "uc": return "UC"
        case "baidu": return "百度"
        case "ali": return "阿里"
        case "115": return "115"
        case "xunlei": return "迅雷"
        case "guangya": return "光鸭"
        case "tianyi": return "天翼"
        case "yidong": return "移动"
        case "pan123": return "123"
        case "pikpak": return "PikPak"
        default: return driveKey.uppercased()
        }
    }

    private static func driveLineHints(for driveKey: String) -> String {
        switch canonicalDriveKey(driveKey) {
        case "quark": return "夸克 / 夸父 / Quark"
        case "uc": return "UC / 优汐 / UC原画"
        case "baidu": return "百度 / 嘟嘟 / Baidu"
        case "ali": return "阿里 / 阿狸 / Alipan"
        case "115": return "115 / 115原画"
        case "xunlei": return "迅雷 / 迅雷云盘 / Thunder"
        case "guangya": return "光鸭 / 光鸭网盘 / Guangya"
        case "tianyi": return "天翼 / 189 / Cloud189"
        case "yidong": return "移动 / 139 / 和彩云"
        case "pan123": return "123 / 123云盘 / 123Pan"
        case "pikpak": return "PikPak / MyPikPak"
        default: return driveKey
        }
    }
}
