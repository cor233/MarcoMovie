// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Reorderable Home Sections Visibility & Order Customizer

import MarcoIOSCore
import UIKit

// MARK: - Section Metadata Descriptor

private struct HomeSectionDescriptor {
    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let badgeColor: UIColor

    static let catalog: [HomeSectionDescriptor] = [
        HomeSectionDescriptor(
            id: "mounted_libraries",
            title: "我的资源库",
            subtitle: "Emby / Jellyfin / Plex / WebDAV / SMB / AList 与个人网盘入口",
            symbolName: "externaldrive.connected.to.line.below",
            badgeColor: UIColor(red: 0.14, green: 0.56, blue: 0.86, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "watch_history",
            title: "继续观看",
            subtitle: "最近观看进度与续播卡片",
            symbolName: "clock.fill",
            badgeColor: UIColor(red: 0.04, green: 0.48, blue: 0.92, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_widescreen_radar",
            title: "光影风向标",
            subtitle: "16:9 横版宽银幕热点剧影推荐",
            symbolName: "film.fill",
            badgeColor: UIColor(red: 0.34, green: 0.34, blue: 0.84, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_editorial_picks",
            title: "月度策划",
            subtitle: "精选主题合集大卡（剧集 / 综艺 / 口碑）",
            symbolName: "sparkles",
            badgeColor: UIColor(red: 0.14, green: 0.62, blue: 0.64, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_hot_stream",
            title: "热播剧影榜",
            subtitle: "2:3 竖版精排热播榜单",
            symbolName: "flame.fill",
            badgeColor: UIColor(red: 0.92, green: 0.48, blue: 0.12, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_mood_capsules",
            title: "灵感片单",
            subtitle: "斜叠迷你影票情绪与题材分组",
            symbolName: "square.stack.fill",
            badgeColor: UIColor(red: 0.88, green: 0.24, blue: 0.48, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_studio_galleries",
            title: "影业档案室",
            subtitle: "品牌厂牌与工作室经典折扇卡",
            symbolName: "rectangle.stack.fill",
            badgeColor: UIColor(red: 0.54, green: 0.34, blue: 0.86, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "disc_poster_mosaics",
            title: "口碑典藏馆",
            subtitle: "三排交错海报墙马赛克专题",
            symbolName: "square.grid.3x2.fill",
            badgeColor: UIColor(red: 0.16, green: 0.64, blue: 0.38, alpha: 1.0)
        ),
        HomeSectionDescriptor(
            id: "source_updates",
            title: "片源最新更新",
            subtitle: "当前已选片源的最新片库与分类筛选栏",
            symbolName: "square.3.stack.3d",
            badgeColor: UIColor(red: 0.84, green: 0.24, blue: 0.28, alpha: 1.0)
        ),
    ]

    static let byId: [String: HomeSectionDescriptor] = Dictionary(
        uniqueKeysWithValues: catalog.map { ($0.id, $0) }
    )

    static func descriptor(for id: String) -> HomeSectionDescriptor {
        byId[id] ?? HomeSectionDescriptor(
            id: id,
            title: id,
            subtitle: "首页内容模块",
            symbolName: "square.grid.2x2.fill",
            badgeColor: MarcoColors.accentTint
        )
    }
}

// MARK: - Section Row Cell with Icon Badge & Visibility Switch

private final class HomeSectionOrderCell: UITableViewCell {
    static let reuseIdentifier = "HomeSectionOrderCell"

    private let iconBadge = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggleSwitch = UISwitch()
    private var onToggle: ((Bool) -> Void)?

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
        selectionStyle = .none

        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.applyContinuousCorners(8)
        contentView.addSubview(iconBadge)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconBadge.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        contentView.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 2
        contentView.addSubview(subtitleLabel)

        toggleSwitch.translatesAutoresizingMaskIntoConstraints = false
        toggleSwitch.onTintColor = MarcoColors.accentTint
        toggleSwitch.addTarget(self, action: #selector(handleSwitchChanged), for: .valueChanged)
        contentView.addSubview(toggleSwitch)

        NSLayoutConstraint.activate([
            iconBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            iconBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 30),
            iconBadge.heightAnchor.constraint(equalToConstant: 30),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            toggleSwitch.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            toggleSwitch.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggleSwitch.leadingAnchor, constant: -10),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggleSwitch.leadingAnchor, constant: -10),
            subtitleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    func configure(descriptor: HomeSectionDescriptor, isVisible: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        iconBadge.backgroundColor = descriptor.badgeColor
        iconView.image = MarcoSymbols.image(
            descriptor.symbolName,
            pointSize: 14,
            weight: .semibold,
            hierarchicalColor: .white
        )
        titleLabel.text = descriptor.title
        subtitleLabel.text = descriptor.subtitle
        toggleSwitch.isOn = isVisible
        titleLabel.alpha = isVisible ? 1.0 : 0.55
        subtitleLabel.alpha = isVisible ? 1.0 : 0.55
        iconBadge.alpha = isVisible ? 1.0 : 0.45
    }

    @objc private func handleSwitchChanged() {
        MarcoHaptics.selection()
        let on = toggleSwitch.isOn
        titleLabel.alpha = on ? 1.0 : 0.55
        subtitleLabel.alpha = on ? 1.0 : 0.55
        iconBadge.alpha = on ? 1.0 : 0.45
        onToggle?(on)
    }
}

// MARK: - Home Sections Order View Controller

/// Reorderable & toggleable editor for `PlaybackPreferences.homeSectionOrder`,
/// `homeSectionHidden`, and `showHeroBanner` with immediate `.marcoStateDidChange` sync.
public final class HomeSectionsOrderViewController: UITableViewController {
    private let store: AppStateStore
    private var orderedIds: [String] = []
    private var hiddenSet: Set<String> = []
    private var showHeroBanner: Bool = true
    private var lastHeaderLayoutWidth: CGFloat = 0

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(style: .insetGrouped)
        self.title = "首页板块排序"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public static func presentSheet(from presenter: UIViewController, store: AppStateStore = .shared) {
        let vc = HomeSectionsOrderViewController(store: store)
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: vc,
            action: #selector(closePresentedSheet)
        )
        let options = MarcoModalOptions(
            detents: [.large],
            preferredFormSheetSize: CGSize(width: 520, height: 640),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "首页板块排序"
        navigationItem.largeTitleDisplayMode = .never
        tableView.backgroundColor = MarcoColors.canvasBackground
        tableView.contentInset.bottom = 24
        tableView.verticalScrollIndicatorInsets.bottom = 24
        tableView.register(HomeSectionOrderCell.self, forCellReuseIdentifier: HomeSectionOrderCell.reuseIdentifier)
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(resetToDefaultsTapped)
        )

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleSpaceOrStateChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSpaceOrStateChanged), name: .marcoStateDidChange, object: nil)

        loadFromPreferences()
        updatePrivacyImportBanner(force: true)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = tableView.bounds.width
        if store.isPrivacySpaceUnlocked && w > 0 && abs(w - lastHeaderLayoutWidth) > 0.5 {
            updatePrivacyImportBanner(force: false)
        }
    }

    @objc private func closePresentedSheet() {
        dismiss(animated: true)
    }

    @objc private func handleSpaceOrStateChanged() {
        loadFromPreferences()
        updatePrivacyImportBanner(force: true)
    }

    @objc private func importOuterSettingsTapped(_ sender: UIButton) {
        MarcoHaptics.selection()
        store.presentImportOuterSettingsSheet(from: self, sourceView: sender) { [weak self] _ in
            self?.loadFromPreferences()
        }
    }

    private func updatePrivacyImportBanner(force: Bool) {
        guard store.isPrivacySpaceUnlocked else {
            if tableView.tableHeaderView != nil {
                tableView.tableHeaderView = nil
            }
            lastHeaderLayoutWidth = 0
            return
        }
        let targetWidth = max(tableView.bounds.width, 320)
        if !force && tableView.tableHeaderView != nil && abs(targetWidth - lastHeaderLayoutWidth) <= 0.5 {
            return
        }
        lastHeaderLayoutWidth = targetWidth

        let wrapper = UIView(frame: CGRect(x: 0, y: 0, width: targetWidth, height: 96))
        wrapper.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.12)
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.45))
        wrapper.addSubview(card)

        let iconView = UIImageView(image: MarcoSymbols.image(
            "lock.fill",
            pointSize: 15,
            weight: .semibold,
            hierarchicalColor: MarcoColors.ratingGold
        ))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "隐私空间独立首页板块"
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.ratingGold

        let subtitleLabel = UILabel()
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.text = "当前板块开关与顺序仅在隐私空间生效，也可一键读取外部设置"
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 0

        let importBtn = UIButton(type: .system)
        importBtn.translatesAutoresizingMaskIntoConstraints = false
        importBtn.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
        importBtn.setTitle(" 读取外部设置", for: .normal)
        importBtn.setTitleColor(.black, for: .normal)
        importBtn.tintColor = .black
        importBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        importBtn.setImage(
            MarcoSymbols.image("square.and.arrow.down", pointSize: 13, weight: .semibold, hierarchicalColor: .black),
            for: .normal
        )
        importBtn.backgroundColor = MarcoColors.ratingGold
        importBtn.applyContinuousCorners(10)
        importBtn.contentEdgeInsets = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        importBtn.addTarget(self, action: #selector(importOuterSettingsTapped(_:)), for: .touchUpInside)

        card.addSubview(iconView)
        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)
        card.addSubview(importBtn)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 10),
            card.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -2),

            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            iconView.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            subtitleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            importBtn.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 10),
            importBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            importBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            importBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            importBtn.heightAnchor.constraint(equalToConstant: 36),
        ])

        let fitted = wrapper.systemLayoutSizeFitting(
            CGSize(width: targetWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        wrapper.frame = CGRect(x: 0, y: 0, width: targetWidth, height: ceil(fitted.height))
        tableView.tableHeaderView = wrapper
    }

    private func loadFromPreferences() {
        let prefs = store.storage.preferences()
        orderedIds = prefs.normalizedHomeSectionOrderForEditor()
        var nextHidden = Set(prefs.homeSectionHidden)
        if !prefs.showMountedLibraries {
            nextHidden.insert("mounted_libraries")
        }
        hiddenSet = nextHidden
        showHeroBanner = prefs.showHeroBanner
        tableView.reloadData()
    }

    private func persistChanges() {
        let discoveryIds: Set<String> = [
            "disc_widescreen_radar",
            "disc_editorial_picks",
            "disc_hot_stream",
            "disc_mood_capsules",
            "disc_studio_galleries",
            "disc_poster_mosaics",
        ]
        let anyDiscoveryVisible = discoveryIds.contains { !hiddenSet.contains($0) }
        let historyVisible = !hiddenSet.contains("watch_history")
        let mountedLibrariesVisible = !hiddenSet.contains("mounted_libraries")

        store.storage.updatePreferences { prefs in
            prefs.homeSectionOrder = orderedIds
            prefs.homeSectionHidden = Array(hiddenSet).sorted()
            prefs.showHeroBanner = showHeroBanner
            prefs.showContinueWatching = historyVisible
            prefs.showCuratedDiscovery = anyDiscoveryVisible
            prefs.showMountedLibraries = mountedLibrariesVisible
        }
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
    }

    @objc private func resetToDefaultsTapped() {
        MarcoHaptics.medium()
        orderedIds = PlaybackPreferences.defaultHomeSectionOrder
        hiddenSet = []
        showHeroBanner = true
        persistChanges()
        tableView.reloadData()
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "顶部影院焦点"
        case 1: return "首页板块开关与顺序（按住右侧三横线拖动排序）"
        case 2: return nil
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "控制首页顶部全幅高清焦点海报横幅的展示状态。"
        case 1: return "可单独开关每个板块并自由调整上下顺序，修改将实时同步至首页。"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return orderedIds.count
        case 2: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: HomeSectionOrderCell.reuseIdentifier,
                for: indexPath
            ) as! HomeSectionOrderCell
            let heroDesc = HomeSectionDescriptor(
                id: "hero_banner",
                title: "沉浸首推海报",
                subtitle: "顶部高清影院横幅与环境光晕",
                symbolName: "star.fill",
                badgeColor: UIColor(red: 0.94, green: 0.56, blue: 0.14, alpha: 1.0)
            )
            cell.configure(descriptor: heroDesc, isVisible: showHeroBanner) { [weak self] on in
                self?.showHeroBanner = on
                self?.persistChanges()
            }
            return cell

        case 1:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: HomeSectionOrderCell.reuseIdentifier,
                for: indexPath
            ) as! HomeSectionOrderCell
            let id = orderedIds[indexPath.row]
            let desc = HomeSectionDescriptor.descriptor(for: id)
            let isVisible = !hiddenSet.contains(id)
            cell.configure(descriptor: desc, isVisible: isVisible) { [weak self] on in
                guard let self = self else { return }
                if on {
                    self.hiddenSet.remove(id)
                } else {
                    self.hiddenSet.insert(id)
                }
                self.persistChanges()
            }
            return cell

        default:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.backgroundColor = MarcoColors.cardSurface
            cell.textLabel?.text = "恢复默认顺序"
            cell.textLabel?.font = MarcoTypography.bodySemibold
            cell.textLabel?.textColor = MarcoColors.accentTint
            cell.textLabel?.textAlignment = .center
            return cell
        }
    }

    // MARK: - Reordering & Selection

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 1
    }

    public override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 1
    }

    public override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        .none
    }

    public override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        false
    }

    public override func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        if proposedDestinationIndexPath.section < 1 {
            return IndexPath(row: 0, section: 1)
        }
        if proposedDestinationIndexPath.section > 1 {
            return IndexPath(row: max(0, orderedIds.count - 1), section: 1)
        }
        return proposedDestinationIndexPath
    }

    public override func tableView(
        _ tableView: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        guard sourceIndexPath.section == 1,
              destinationIndexPath.section == 1,
              sourceIndexPath.row < orderedIds.count,
              destinationIndexPath.row < orderedIds.count
        else { return }
        let moved = orderedIds.remove(at: sourceIndexPath.row)
        orderedIds.insert(moved, at: destinationIndexPath.row)
        MarcoHaptics.selection()
        persistChanges()
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 2 {
            resetToDefaultsTapped()
        }
    }
}
