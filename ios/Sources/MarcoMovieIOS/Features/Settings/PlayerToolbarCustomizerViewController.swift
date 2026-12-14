// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — 14-Item Player Bottom Toolbar Drag/Add/Remove Customizer

import MarcoIOSCore
import UIKit

// MARK: - 14-Item Player Toolbar Catalog (1:1 Parity with Flutter ios_player_toolbar_sheet.dart)

public struct PlayerToolbarItemDescriptor: Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbolName: String
    public let lockedRequired: Bool

    public static let allItems: [PlayerToolbarItemDescriptor] = [
        PlayerToolbarItemDescriptor(
            id: "episodes",
            title: "选集",
            subtitle: "剧集选集或电影多清晰度版本切换",
            symbolName: "square.grid.2x2.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "lines",
            title: "线路 / 换源",
            subtitle: "切换不同站点或网盘播放线路",
            symbolName: "square.3.stack.3d",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "speed",
            title: "倍速",
            subtitle: "0.5× – 3.0× 播放倍速调节",
            symbolName: "speedometer",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "engine",
            title: "播放器 / 软硬解",
            subtitle: "四档解码内核（AV硬解 / AV洗流 / MPV硬解 / MPV软解）",
            symbolName: "play.rectangle.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "danmu_subtitle",
            title: "字幕/弹幕",
            subtitle: "内封/外挂字幕轨、AI 精译与弹幕开关设置",
            symbolName: "captions.bubble.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "aspect",
            title: "画面比例",
            subtitle: "画面铺满、裁切比例与缩放模式",
            symbolName: "slider.horizontal.3",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "fullscreen",
            title: "竖屏 / 全屏",
            subtitle: "原生竖屏影院模式与横屏全屏一键切换",
            symbolName: "arrow.up.left.and.arrow.down.right",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "audio",
            title: "音轨",
            subtitle: "切换国语、粤语、原声或多声道音轨",
            symbolName: "speaker.wave.2.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "skip_intro_outro",
            title: "片头片尾",
            subtitle: "快捷标记或微调跳过片头与片尾时长",
            symbolName: "forward.end.alt.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "loudness",
            title: "人声响度",
            subtitle: "夜间防炸耳与影院对白增强",
            symbolName: "waveform.path.ecg",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "anime4k",
            title: "超分画质",
            subtitle: "Anime4K 实时轻量化超分着色器",
            symbolName: "wand.and.stars",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "sleep_timer",
            title: "定时关闭",
            subtitle: "播完本集或倒计时自动暂停",
            symbolName: "moon.zzz.fill",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "pip",
            title: "画中画",
            subtitle: "一键悬浮小窗播放",
            symbolName: "pip",
            lockedRequired: false
        ),
        PlayerToolbarItemDescriptor(
            id: "more",
            title: "更多",
            subtitle: "完整播放设置与工具栏自定义入口（固定末尾）",
            symbolName: "ellipsis.circle.fill",
            lockedRequired: true
        ),
    ]

    public static let byId: [String: PlayerToolbarItemDescriptor] = Dictionary(
        uniqueKeysWithValues: allItems.map { ($0.id, $0) }
    )

    public static let allIds: [String] = allItems.map(\.id)

    public static func descriptor(for id: String) -> PlayerToolbarItemDescriptor {
        byId[id] ?? PlayerToolbarItemDescriptor(
            id: id,
            title: id,
            subtitle: "",
            symbolName: "circle",
            lockedRequired: id == "more"
        )
    }

    /// Normalizes a toolbar item list: deduplicates valid IDs and always locks `"more"` at the end.
    public static func normalize(_ raw: [String]) -> [String] {
        PlaybackPreferences.normalizeToolbarItems(raw)
    }
}

// MARK: - Live Toolbar Preview Strip Cell

private final class PlayerToolbarPreviewCell: UITableViewCell {
    static let reuseIdentifier = "PlayerToolbarPreviewCell"

    private let previewSurface = UIView()
    private let scrollView = UIScrollView()
    private let pillStack = UIStackView()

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

        previewSurface.translatesAutoresizingMaskIntoConstraints = false
        previewSurface.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
        previewSurface.applyContinuousCorners(14)
        contentView.addSubview(previewSurface)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        previewSurface.addSubview(scrollView)

        pillStack.translatesAutoresizingMaskIntoConstraints = false
        pillStack.axis = .horizontal
        pillStack.spacing = 8
        pillStack.alignment = .center
        scrollView.addSubview(pillStack)

        NSLayoutConstraint.activate([
            previewSurface.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            previewSurface.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            previewSurface.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            previewSurface.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            previewSurface.heightAnchor.constraint(equalToConstant: 52),

            scrollView.topAnchor.constraint(equalTo: previewSurface.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: previewSurface.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: previewSurface.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: previewSurface.bottomAnchor),

            pillStack.topAnchor.constraint(equalTo: scrollView.topAnchor),
            pillStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            pillStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 12),
            pillStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -12),
            pillStack.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
        ])
    }

    func configure(enabledIds: [String]) {
        for sub in pillStack.arrangedSubviews {
            pillStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for id in enabledIds {
            let meta = PlayerToolbarItemDescriptor.descriptor(for: id)
            let pill = UIView()
            pill.backgroundColor = UIColor(white: 1.0, alpha: meta.lockedRequired ? 0.20 : 0.12)
            pill.applyContinuousCorners(15)

            let icon = UIImageView(image: MarcoSymbols.image(
                meta.symbolName,
                pointSize: 11.5,
                weight: .semibold,
                hierarchicalColor: .white
            ))
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.contentMode = .scaleAspectFit

            let lbl = UILabel()
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.text = meta.title.components(separatedBy: " ").first ?? meta.title
            lbl.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
            lbl.textColor = .white

            pill.addSubview(icon)
            pill.addSubview(lbl)
            NSLayoutConstraint.activate([
                pill.heightAnchor.constraint(equalToConstant: 30),
                icon.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 9),
                icon.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 14),
                icon.heightAnchor.constraint(equalToConstant: 14),

                lbl.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
                lbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
                lbl.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            ])
            pillStack.addArrangedSubview(pill)
        }
    }
}

// MARK: - Player Toolbar Customizer View Controller

/// 14-item drag-to-reorder / add / remove customizer wired directly to
/// `PlaybackPreferences.iosPlayerToolbarItems` with `"more"` locked at the end.
public final class PlayerToolbarCustomizerViewController: UITableViewController {
    private let store: AppStateStore
    private let onChanged: (([String]) -> Void)?
    private var enabledIds: [String] = []

    public init(store: AppStateStore = .shared, onChanged: (([String]) -> Void)? = nil) {
        self.store = store
        self.onChanged = onChanged
        super.init(style: .insetGrouped)
        self.title = "自定义播放器工具栏"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public static func presentSheet(
        from presenter: UIViewController,
        store: AppStateStore = .shared,
        onChanged: (([String]) -> Void)? = nil
    ) {
        let vc = PlayerToolbarCustomizerViewController(store: store, onChanged: onChanged)
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: vc,
            action: #selector(closePresentedSheet)
        )
        let options = MarcoModalOptions(
            detents: [.large],
            preferredFormSheetSize: CGSize(width: 520, height: 660),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    private var availableToAddIds: [String] {
        let activeSet = Set(enabledIds)
        return PlayerToolbarItemDescriptor.allIds.filter { !activeSet.contains($0) }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "自定义播放器工具栏"
        navigationItem.largeTitleDisplayMode = .never
        tableView.backgroundColor = MarcoColors.canvasBackground
        tableView.contentInset.bottom = 24
        tableView.verticalScrollIndicatorInsets.bottom = 24
        tableView.register(PlayerToolbarPreviewCell.self, forCellReuseIdentifier: PlayerToolbarPreviewCell.reuseIdentifier)
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(resetDefaultsTapped)
        )

        enabledIds = PlayerToolbarItemDescriptor.normalize(store.storage.preferences().iosPlayerToolbarItems)
        tableView.reloadData()
    }

    @objc private func closePresentedSheet() {
        dismiss(animated: true)
    }

    private func persist(_ next: [String]) {
        let normalized = PlayerToolbarItemDescriptor.normalize(next)
        enabledIds = normalized
        store.storage.updatePreferences { prefs in
            prefs.iosPlayerToolbarItems = normalized
        }
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        onChanged?(normalized)
    }

    @objc private func resetDefaultsTapped() {
        MarcoHaptics.medium()
        persist(PlaybackPreferences.defaultToolbarItems)
        tableView.reloadData()
    }

    private func addToolbarItem(_ id: String) {
        guard !enabledIds.contains(id) else { return }
        MarcoHaptics.selection()
        var next = enabledIds
        if let moreIdx = next.firstIndex(of: "more") {
            next.insert(id, at: moreIdx)
        } else {
            next.append(id)
        }
        persist(next)
        tableView.reloadData()
    }

    private func removeToolbarItem(at index: Int) {
        guard index >= 0, index < enabledIds.count else { return }
        let id = enabledIds[index]
        guard !PlayerToolbarItemDescriptor.descriptor(for: id).lockedRequired else { return }
        guard enabledIds.count > 2 else {
            MarcoHaptics.warning()
            return
        }
        MarcoHaptics.selection()
        var next = enabledIds
        next.remove(at: index)
        persist(next)
        tableView.reloadData()
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int { 4 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "工具栏实时预览"
        case 1: return "已启用按钮（\(enabledIds.count) 项 · 拖动调整顺序）"
        case 2: return availableToAddIds.isEmpty ? "已添加全部 14 项按钮" : "可添加按钮（\(availableToAddIds.count) 项）"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 {
            return "「更多」按钮固定在最右侧，确保随时可访问完整播放面板与设置。"
        }
        return nil
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return enabledIds.count
        case 2: return availableToAddIds.count
        case 3: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: PlayerToolbarPreviewCell.reuseIdentifier,
                for: indexPath
            ) as! PlayerToolbarPreviewCell
            cell.configure(enabledIds: enabledIds)
            return cell

        case 1:
            let id = enabledIds[indexPath.row]
            let meta = PlayerToolbarItemDescriptor.descriptor(for: id)
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.backgroundColor = MarcoColors.cardSurface
            cell.selectionStyle = .none
            cell.textLabel?.text = meta.title
            cell.textLabel?.font = MarcoTypography.cardTitle
            cell.textLabel?.textColor = MarcoColors.primaryText
            cell.detailTextLabel?.text = meta.subtitle
            cell.detailTextLabel?.font = MarcoTypography.caption
            cell.detailTextLabel?.textColor = MarcoColors.secondaryText
            cell.detailTextLabel?.numberOfLines = 0
            cell.imageView?.image = MarcoSymbols.image(
                meta.symbolName,
                pointSize: 17,
                weight: .semibold,
                hierarchicalColor: meta.lockedRequired ? MarcoColors.tertiaryText : MarcoColors.accentTint
            )
            if meta.lockedRequired {
                let lockIcon = UIImageView(image: MarcoSymbols.image(
                    "lock.fill",
                    pointSize: 14,
                    weight: .medium,
                    hierarchicalColor: MarcoColors.tertiaryText
                ))
                cell.accessoryView = lockIcon
            }
            return cell

        case 2:
            let id = availableToAddIds[indexPath.row]
            let meta = PlayerToolbarItemDescriptor.descriptor(for: id)
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.backgroundColor = MarcoColors.cardSurface
            cell.textLabel?.text = meta.title
            cell.textLabel?.font = MarcoTypography.cardTitle
            cell.textLabel?.textColor = MarcoColors.primaryText
            cell.detailTextLabel?.text = meta.subtitle
            cell.detailTextLabel?.font = MarcoTypography.caption
            cell.detailTextLabel?.textColor = MarcoColors.secondaryText
            cell.detailTextLabel?.numberOfLines = 0
            cell.imageView?.image = MarcoSymbols.image(
                meta.symbolName,
                pointSize: 17,
                weight: .medium,
                hierarchicalColor: MarcoColors.secondaryText
            )
            return cell

        default:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.backgroundColor = MarcoColors.cardSurface
            cell.textLabel?.text = "恢复默认工具栏"
            cell.textLabel?.font = MarcoTypography.bodySemibold
            cell.textLabel?.textColor = MarcoColors.accentTint
            cell.textLabel?.textAlignment = .center
            return cell
        }
    }

    // MARK: - Editing, Drag Reorder & Add/Remove

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        if indexPath.section == 1 {
            guard indexPath.row < enabledIds.count else { return false }
            let id = enabledIds[indexPath.row]
            return !PlayerToolbarItemDescriptor.descriptor(for: id).lockedRequired
        }
        return indexPath.section == 2
    }

    public override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        guard indexPath.section == 1, indexPath.row < enabledIds.count else { return false }
        let id = enabledIds[indexPath.row]
        return !PlayerToolbarItemDescriptor.descriptor(for: id).lockedRequired
    }

    public override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        if indexPath.section == 1 {
            guard indexPath.row < enabledIds.count else { return .none }
            let id = enabledIds[indexPath.row]
            if PlayerToolbarItemDescriptor.descriptor(for: id).lockedRequired || enabledIds.count <= 2 {
                return .none
            }
            return .delete
        }
        if indexPath.section == 2 {
            return .insert
        }
        return .none
    }

    public override func tableView(_ tableView: UITableView, titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath) -> String? {
        "移除"
    }

    public override func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        if editingStyle == .delete && indexPath.section == 1 {
            removeToolbarItem(at: indexPath.row)
        } else if editingStyle == .insert && indexPath.section == 2 && indexPath.row < availableToAddIds.count {
            addToolbarItem(availableToAddIds[indexPath.row])
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        // Lock "more" at the very last row of section 1.
        let maxMovableRow = max(0, enabledIds.count - 2)
        if proposedDestinationIndexPath.section < 1 {
            return IndexPath(row: 0, section: 1)
        }
        if proposedDestinationIndexPath.section > 1 {
            return IndexPath(row: maxMovableRow, section: 1)
        }
        return IndexPath(row: min(proposedDestinationIndexPath.row, maxMovableRow), section: 1)
    }

    public override func tableView(
        _ tableView: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        guard sourceIndexPath.section == 1,
              destinationIndexPath.section == 1,
              sourceIndexPath.row < enabledIds.count
        else { return }
        let id = enabledIds[sourceIndexPath.row]
        guard !PlayerToolbarItemDescriptor.descriptor(for: id).lockedRequired else { return }

        let maxDest = max(0, enabledIds.count - 2)
        let clampedDest = min(max(0, destinationIndexPath.row), maxDest)
        var next = enabledIds
        let moved = next.remove(at: sourceIndexPath.row)
        next.insert(moved, at: clampedDest)
        MarcoHaptics.selection()
        persist(next)
        tableView.reloadSections(IndexSet(integer: 0), with: .none)
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 2 && indexPath.row < availableToAddIds.count {
            addToolbarItem(availableToAddIds[indexPath.row])
        } else if indexPath.section == 3 {
            resetDefaultsTapped()
        }
    }
}
