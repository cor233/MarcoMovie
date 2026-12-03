// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Complete Functional Settings Detail View Controllers (All 10 Categories Upgraded)

import MarcoIOSCore
import UIKit

// MARK: - Shared Settings Table Base

public class MarcoBaseSettingsTableController: UITableViewController {
    public let store: AppStateStore

    public init(pageTitle: String, store: AppStateStore = .shared) {
        self.store = store
        super.init(style: .insetGrouped)
        self.title = pageTitle
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = MarcoColors.canvasBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52
        tableView.contentInset.bottom = 24
        tableView.verticalScrollIndicatorInsets.bottom = 24
        navigationItem.largeTitleDisplayMode = .never
    }

    private static var settingsRowTitleFont: UIFont {
        let base = UIFont.systemFont(ofSize: 15, weight: .medium)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base, maximumPointSize: 21)
    }

    func makeValueCell(title: String, detail: String? = nil, accessory: UITableViewCell.AccessoryType = .none) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.preservesSuperviewLayoutMargins = false
        cell.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cell.contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cell.textLabel?.text = title
        cell.textLabel?.font = Self.settingsRowTitleFont
        cell.textLabel?.textColor = MarcoColors.primaryText
        cell.detailTextLabel?.text = detail
        cell.detailTextLabel?.font = MarcoTypography.monospacedDigits(size: 13.5, weight: .regular, textStyle: .footnote)
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.accessoryType = accessory
        return cell
    }

    func makeSubtitleCell(title: String, subtitle: String, accessory: UITableViewCell.AccessoryType = .none) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.preservesSuperviewLayoutMargins = false
        cell.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cell.contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        cell.textLabel?.text = title
        cell.textLabel?.font = Self.settingsRowTitleFont
        cell.textLabel?.textColor = MarcoColors.primaryText
        cell.detailTextLabel?.text = subtitle
        cell.detailTextLabel?.font = MarcoTypography.cardSubtitle
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.detailTextLabel?.numberOfLines = 0
        cell.accessoryType = accessory
        return cell
    }

    func makeToggleCell(title: String, subtitle: String? = nil, isOn: Bool, onChange: @escaping (Bool) -> Void) -> UITableViewCell {
        let cell = subtitle == nil
            ? makeValueCell(title: title)
            : makeSubtitleCell(title: title, subtitle: subtitle!)
        cell.selectionStyle = .none
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.onTintColor = MarcoColors.accentTint
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle = toggle else { return }
            MarcoHaptics.selection()
            onChange(toggle.isOn)
        }, for: .valueChanged)
        cell.accessoryView = toggle
        return cell
    }

    func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        present(alert, animated: true)
    }

    /// Anchors an `.actionSheet` alert cleanly to the tapped cell on iPadOS instead of screen center.
    func anchorActionSheet(_ sheet: UIAlertController, to sourceView: UIView?) {
        guard let popover = sheet.popoverPresentationController else { return }
        let anchor = sourceView ?? view
        popover.sourceView = anchor
        popover.sourceRect = anchor?.bounds ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = [.up, .down]
    }
}

// MARK: - 1. 片源与订阅管理

public final class SourcesSettingsViewController: MarcoBaseSettingsTableController {
    private var subscriptions: [SubscriptionEntry] = []
    private var gatewayHealthNote: String = "点击检测与自建蜘蛛网关的连通性及延迟"
    private var isCheckingGateway = false

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "订阅与片源管理", store: store)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handlePrivacyOrStateChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handlePrivacyOrStateChanged), name: .marcoStateDidChange, object: nil)
        reloadList()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadList()
    }

    @objc private func handlePrivacyOrStateChanged() {
        reloadList()
    }

    private func reloadList() {
        subscriptions = store.storage.subscriptions().filter {
            $0.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
        }
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 5 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "资源库与片源管理"
        case 1: return "导入订阅源"
        case 2: return "已配置订阅（\(subscriptions.count)）"
        case 3: return "蜘蛛网关（BYO Spider Gateway）"
        case 4: return "本机内置脚本与解码运行时状态"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "网盘账号授权请在「网盘账号」或首页右上角云盘入口管理。"
        case 3: return "启用后可将 Android JAR 类型的片源转发至您自建的蜘蛛网关节点。"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return 2
        case 2: return max(subscriptions.count, 1)
        case 3: return 3
        case 4: return 4
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                return makeSubtitleCell(
                    title: "添加资源库向导",
                    subtitle: "一键添加 Emby / Jellyfin / Plex / WebDAV / SMB / AList / 本地文件",
                    accessory: .disclosureIndicator
                )
            }
            let cell = makeSubtitleCell(
                title: "片源与线路批量管理",
                subtitle: "多选批量开启/停用、置顶、删除与恢复已删线路",
                accessory: .disclosureIndicator
            )
            cell.imageView?.image = MarcoSymbols.image(
                "slider.horizontal.3",
                pointSize: 18,
                weight: .medium,
                hierarchicalColor: MarcoColors.accentTint
            )
            cell.imageView?.tintColor = MarcoColors.accentTint
            cell.accessibilityIdentifier = "marco.settings.sources.batch_site_manager"
            return cell

        case 1:
            if indexPath.row == 0 {
                return makeSubtitleCell(
                    title: "添加远程 URL 订阅",
                    subtitle: "支持 TVBox / CatVod JSON、多仓地址与 Base64/隐写配置",
                    accessory: .disclosureIndicator
                )
            }
            return makeSubtitleCell(
                title: "粘贴本地 JSON 配置",
                subtitle: "直接导入文本格式的片源配置",
                accessory: .disclosureIndicator
            )

        case 2:
            if subscriptions.isEmpty {
                let cell = makeValueCell(title: "暂未导入任何订阅源")
                cell.selectionStyle = .none
                cell.textLabel?.textColor = MarcoColors.secondaryText
                return cell
            }
            let sub = subscriptions[indexPath.row]
            let depotNote: String = {
                if !sub.depots.isEmpty {
                    let activePart = sub.activeDepotName.isEmpty ? "" : " · 当前：\(sub.activeDepotName)"
                    return " · 多仓(\(sub.depots.count))\(activePart)"
                }
                return sub.activeDepotName.isEmpty ? "" : " · 仓：\(sub.activeDepotName)"
            }()
            let privNote = sub.isEffectivelyPrivate ? " · 隐私" : ""
            return makeSubtitleCell(
                title: sub.name,
                subtitle: "\(sub.siteCount) 站点 / \(sub.liveCount) 直播\(depotNote)\(privNote)",
                accessory: .disclosureIndicator
            )

        case 3:
            let gw = store.storage.spiderGatewayConfig()
            if indexPath.row == 0 {
                return makeToggleCell(title: "启用蜘蛛网关", isOn: gw.enabled) { [weak self] on in
                    guard let self = self else { return }
                    var next = self.store.storage.spiderGatewayConfig()
                    next.enabled = on
                    try? self.store.storage.saveSpiderGatewayConfig(next)
                    self.tableView.reloadSections(IndexSet(integer: 3), with: .none)
                }
            }
            if indexPath.row == 1 {
                return makeValueCell(
                    title: "网关地址与密钥",
                    detail: gw.baseUrl.isEmpty ? "未配置" : gw.baseUrl,
                    accessory: .disclosureIndicator
                )
            }
            return makeSubtitleCell(
                title: isCheckingGateway ? "正在检测网关连通性…" : "连通性检测",
                subtitle: gatewayHealthNote,
                accessory: .disclosureIndicator
            )

        default:
            let runtimes: [(String, Bool, String)] = [
                ("QuickJS 引擎（DRPY2 / JS 源）", MarcoBuildCapabilities.hasQuickJS, "已内置"),
                ("CatPaw Node.js 运行时", MarcoBuildCapabilities.hasCatpaw, MarcoBuildCapabilities.hasCatpaw ? "完整版已嵌入" : "轻量模拟器模式"),
                ("CPython 3 原生运行时", MarcoBuildCapabilities.hasCPython, MarcoBuildCapabilities.hasCPython ? "完整版已嵌入" : "轻量模拟器模式"),
                ("libmpv 全能播放内核", MarcoBuildCapabilities.hasMpv, MarcoBuildCapabilities.hasMpv ? "完整版已嵌入" : "轻量模拟器模式"),
            ]
            let info = runtimes[indexPath.row]
            let cell = makeValueCell(title: info.0, detail: info.2)
            cell.detailTextLabel?.textColor = info.1 ? MarcoColors.success : MarcoColors.secondaryText
            cell.selectionStyle = .none
            return cell
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let tappedCell = tableView.cellForRow(at: indexPath)
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                AddResourceLibraryViewController.presentSheet(from: self, store: store)
            } else {
                let picker = SitePickerViewController(store: store)
                if let nav = navigationController {
                    nav.pushViewController(picker, animated: true)
                } else {
                    SitePickerViewController.presentSheet(from: self, store: store)
                }
            }
        case 1:
            indexPath.row == 0 ? promptAddUrlSubscription() : promptAddJsonSubscription()
        case 2:
            guard indexPath.row < subscriptions.count else { return }
            presentSubscriptionActions(subscriptions[indexPath.row], sourceView: tappedCell)
        case 3 where indexPath.row == 1:
            promptConfigureGateway()
        case 3 where indexPath.row == 2:
            checkSpiderGatewayHealth()
        default:
            break
        }
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 2 && !subscriptions.isEmpty
    }

    public override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, indexPath.section == 2, indexPath.row < subscriptions.count else { return }
        let target = subscriptions[indexPath.row]
        store.storage.removeSubscription(id: target.id)
        store.reloadConfig()
        if !target.isEffectivelyPrivate {
            store.scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
        }
        reloadList()
    }

    private func promptAddUrlSubscription() {
        let baseMessage = "输入您的自有合规订阅 URL（支持单仓、多仓 /dc 与 Base64/隐写配置）。"
        let message = store.isPrivacySpaceUnlocked
            ? "当前处于隐私空间 · 新增片源仅保存在隐私空间内，退出后自动隐藏且绝不云同步。\n\n\(baseMessage)"
            : baseMessage
        let alert = UIAlertController(
            title: "添加远程订阅源",
            message: message,
            preferredStyle: .alert
        )
        alert.addTextField { $0.placeholder = "名称（选填）" }
        alert.addTextField {
            $0.placeholder = "https://source.example/config.json"
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "导入", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let name = alert?.textFields?.first?.text ?? ""
            let url = alert?.textFields?.last?.text ?? ""
            guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            Task { [weak self] in
                guard let self = self else { return }
                do {
                    let saved = try await self.store.addSubscriptionFromUrl(
                        url,
                        name: name,
                        isPrivate: self.store.isPrivacySpaceUnlocked
                    )
                    self.reloadList()
                    if !saved.depots.isEmpty {
                        let active = saved.activeDepotName.isEmpty ? "默认仓" : saved.activeDepotName
                        self.showMessage(
                            title: "多仓导入成功",
                            message: "已解析 \(saved.depots.count) 个子仓库，当前默认：\(active)（\(saved.siteCount) 站点 / \(saved.liveCount) 直播）。"
                        )
                    }
                } catch {
                    self.showMessage(title: "导入失败", message: error.localizedDescription)
                }
            }
        })
        present(alert, animated: true)
    }

    private func promptAddJsonSubscription() {
        let baseMessage = "粘贴完整单仓或多仓 JSON 文本内容。"
        let message = store.isPrivacySpaceUnlocked
            ? "当前处于隐私空间 · 新增片源仅保存在隐私空间内，退出后自动隐藏且绝不云同步。\n\n\(baseMessage)"
            : baseMessage
        let alert = UIAlertController(title: "导入本地 JSON 配置", message: message, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "订阅名称" }
        alert.addTextField { $0.placeholder = "粘贴 JSON 文本" }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let name = alert?.textFields?.first?.text ?? "本地订阅"
            let raw = alert?.textFields?.last?.text ?? ""
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            Task { [weak self] in
                guard let self = self else { return }
                do {
                    let saved = try await self.store.addSubscriptionFromRawInput(
                        raw,
                        name: name,
                        isPrivate: self.store.isPrivacySpaceUnlocked
                    )
                    self.reloadList()
                    if !saved.depots.isEmpty {
                        let active = saved.activeDepotName.isEmpty ? "默认仓" : saved.activeDepotName
                        self.showMessage(title: "多仓导入成功", message: "已解析 \(saved.depots.count) 个子仓库，当前默认：\(active)。")
                    }
                } catch {
                    self.showMessage(title: "解析失败", message: error.localizedDescription)
                }
            }
        })
        present(alert, animated: true)
    }

    private func presentSubscriptionActions(_ sub: SubscriptionEntry, sourceView: UIView?) {
        let detailMsg: String = {
            if !sub.warehouseUrl.isEmpty {
                let active = sub.activeDepotName.isEmpty ? "默认仓" : sub.activeDepotName
                return "多仓（\(sub.depots.count) 仓）· 当前：\(active)\n\(sub.warehouseUrl)"
            }
            return sub.url.isEmpty ? "本地 JSON 配置" : sub.url
        }()
        let sheet = UIAlertController(title: sub.name, message: detailMsg, preferredStyle: .actionSheet)
        anchorActionSheet(sheet, to: sourceView)

        if !sub.depots.isEmpty {
            sheet.addAction(UIAlertAction(title: "切换 / 合并子仓库（共 \(sub.depots.count) 个）…", style: .default) { [weak self] _ in
                guard let self = self else { return }
                let picker = MultiDepotPickerViewController(subscription: sub) { [weak self] _ in
                    self?.reloadList()
                }
                if let nav = self.navigationController {
                    nav.pushViewController(picker, animated: true)
                } else {
                    MultiDepotPickerViewController.presentSheet(from: self, subscription: sub) { [weak self] _ in
                        self?.reloadList()
                    }
                }
            })
        }

        if !sub.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !sub.warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            sheet.addAction(UIAlertAction(title: "刷新更新", style: .default) { [weak self] _ in
                Task { [weak self] in
                    guard let self = self else { return }
                    do {
                        let updated = try await self.store.refreshSubscription(sub)
                        self.reloadList()
                        let depotInfo = updated.depots.isEmpty ? "" : " · 共 \(updated.depots.count) 仓"
                        self.showMessage(
                            title: "订阅已刷新",
                            message: "「\(updated.name)」已更新（\(updated.siteCount) 站点 / \(updated.liveCount) 直播\(depotInfo)）。"
                        )
                    } catch {
                        self.showMessage(title: "刷新失败", message: error.localizedDescription)
                    }
                }
            })
        }

        sheet.addAction(UIAlertAction(title: sub.enabled ? "禁用此订阅" : "启用此订阅", style: .default) { [weak self] _ in
            guard let self = self else { return }
            var all = self.store.storage.subscriptions()
            if let idx = all.firstIndex(where: { $0.id == sub.id }) {
                all[idx].enabled.toggle()
                self.store.storage.saveSubscriptions(all)
                self.store.reloadConfig()
                if !sub.isEffectivelyPrivate {
                    self.store.scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
                }
                self.reloadList()
            }
        })
        sheet.addAction(UIAlertAction(title: "删除订阅", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.store.storage.removeSubscription(id: sub.id)
            self.store.reloadConfig()
            if !sub.isEffectivelyPrivate {
                self.store.scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
            }
            self.reloadList()
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func promptConfigureGateway() {
        let gw = store.storage.spiderGatewayConfig()
        let alert = UIAlertController(title: "配置蜘蛛网关", message: "输入您自建的网关地址与鉴权 Token。", preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = "https://gateway.example"
            $0.text = gw.baseUrl
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
        }
        alert.addTextField {
            $0.placeholder = "网关密钥 Token（存入钥匙串）"
            $0.text = gw.token
            $0.isSecureTextEntry = true
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            var next = gw
            next.baseUrl = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            next.token = alert?.textFields?.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try? self.store.storage.saveSpiderGatewayConfig(next)
            self.tableView.reloadSections(IndexSet(integer: 3), with: .none)
        })
        present(alert, animated: true)
    }

    private func checkSpiderGatewayHealth() {
        guard !isCheckingGateway else { return }
        let gw = store.storage.spiderGatewayConfig()
        isCheckingGateway = true
        gatewayHealthNote = "正在连接 \(gw.normalizedBaseUrl.isEmpty ? "蜘蛛网关" : gw.normalizedBaseUrl)…"
        tableView.reloadSections(IndexSet(integer: 3), with: .none)

        Task { [weak self] in
            guard let self = self else { return }
            let client = SpiderGatewayClient()
            let health = await client.checkHealth(config: gw)
            self.isCheckingGateway = false
            self.gatewayHealthNote = health.message
            self.tableView.reloadSections(IndexSet(integer: 3), with: .none)
            self.showMessage(
                title: health.ok ? "蜘蛛网关连接正常" : "蜘蛛网关不可用",
                message: health.message
            )
        }
    }
}

// MARK: - 2. 网盘账号（11 大网盘）

public final class NetdiskAccountsSettingsViewController: MarcoBaseSettingsTableController {
    private var orderedDrives: [NetdiskProvider] = NetdiskProvider.defaultOrder

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "网盘授权与配置中心", store: store)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        loadDriveOrder()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadDriveOrder()
    }

    private func loadDriveOrder() {
        let raw = store.storage.preferences().netdiskDriveOrder
        let mapped = raw.compactMap { NetdiskProvider.fromKey($0) }
        var result = mapped
        for p in NetdiskProvider.defaultOrder where !result.contains(p) {
            result.append(p)
        }
        orderedDrives = result
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "统一配置中心与线路优先级"
        case 1: return "11 大网盘授权状态"
        case 2: return "选线策略"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 1: return "网盘凭据采用 Apple Keychain 加密存储，一次授权即可全片源复用。"
        case 2: return "开启后，多网盘分享线路并存时将自动优先排列已登录网盘。"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return orderedDrives.count
        case 2: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            if indexPath.row == 0 {
                return makeSubtitleCell(
                    title: "打开统一配置中心",
                    subtitle: "已授权 \(store.loggedInNetdiskCount)/\(NetdiskProvider.defaultOrder.count) · 支持网页登录、内嵌扫码与一键校验",
                    accessory: .disclosureIndicator
                )
            }
            let orderChain = orderedDrives.map(\.tvName).joined(separator: " > ")
            return makeSubtitleCell(
                title: "调整网盘线路优先级",
                subtitle: "当前顺序：\(orderChain)",
                accessory: .disclosureIndicator
            )
        }
        if indexPath.section == 1 {
            let provider = orderedDrives[indexPath.row]
            let loggedIn = store.storage.isNetdiskLoggedIn(provider.rawValue)
            let cell = makeValueCell(
                title: provider.displayName,
                detail: loggedIn ? "已登录" : "未登录",
                accessory: .disclosureIndicator
            )
            cell.detailTextLabel?.textColor = loggedIn ? MarcoColors.success : MarcoColors.secondaryText
            return cell
        }
        let prefs = store.storage.preferences()
        return makeToggleCell(
            title: "优先选择已登录网盘线路",
            isOn: prefs.prioritizeLoggedInDrives
        ) { [weak self] on in
            guard let self = self else { return }
            self.store.storage.updatePreferences { $0.prioritizeLoggedInDrives = on }
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            if indexPath.row == 0 {
                let center = ConfigCenterViewController(store: store)
                navigationController?.pushViewController(center, animated: true)
            } else {
                IOSDrivePrioritySheetViewController.presentSheet(from: self, store: store) { [weak self] in
                    self?.loadDriveOrder()
                }
            }
        } else if indexPath.section == 1 {
            let provider = orderedDrives[indexPath.row]
            let center = ConfigCenterViewController(store: store, initialDriveFilter: provider)
            navigationController?.pushViewController(center, animated: true)
        }
    }
}

// MARK: - 3. 媒体库与局域网（Emby / Jellyfin / Plex / WebDAV / AList / SMB2）

public final class MediaLibrarySettingsViewController: MarcoBaseSettingsTableController {
    private var embyAccounts: [EmbyAccount] = []
    private var otherAccounts: [MediaLibraryAccount] = []

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "媒体库与局域网", store: store)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handlePrivacyOrStateChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handlePrivacyOrStateChanged), name: .marcoStateDidChange, object: nil)
        reloadAccounts()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadAccounts()
    }

    @objc private func handlePrivacyOrStateChanged() {
        reloadAccounts()
    }

    private func reloadAccounts() {
        let isPriv = store.isPrivacySpaceUnlocked
        embyAccounts = store.storage.embyAccounts(isPrivate: isPriv)
        otherAccounts = store.storage.mediaLibraryAccounts(isPrivate: isPriv)
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "添加媒体服务器或局域网共享"
        case 1: return "Emby 服务器（\(embyAccounts.count)）"
        case 2: return "Jellyfin / Plex / WebDAV / AList / SMB2（\(otherAccounts.count)）"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return max(embyAccounts.count, 1)
        case 2: return max(otherAccounts.count, 1)
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            return makeSubtitleCell(
                title: "打开资源库添加向导",
                subtitle: "支持 Emby、Jellyfin、Plex、WebDAV、SMB、AList、本地文件夹",
                accessory: .disclosureIndicator
            )
        }
        if indexPath.section == 1 {
            if embyAccounts.isEmpty {
                let c = makeValueCell(title: "未添加 Emby 账号")
                c.selectionStyle = .none
                c.textLabel?.textColor = MarcoColors.secondaryText
                return c
            }
            let acc = embyAccounts[indexPath.row]
            return makeSubtitleCell(title: acc.label.isEmpty ? "Emby" : acc.label, subtitle: "\(acc.baseUrl) · 点击进入浏览（左滑编辑/测速/移除）", accessory: .disclosureIndicator)
        }
        if otherAccounts.isEmpty {
            let c = makeValueCell(title: "未添加其他媒体库或 SMB 共享")
            c.selectionStyle = .none
            c.textLabel?.textColor = MarcoColors.secondaryText
            return c
        }
        let acc = otherAccounts[indexPath.row]
        let addr = acc.baseUrl.isEmpty ? (acc.host.isEmpty ? acc.path : "\(acc.host)/\(acc.shareName)") : acc.baseUrl
        return makeSubtitleCell(title: "[\(acc.kind.displayName)] \(acc.label)", subtitle: "\(addr) · 点击进入浏览（左滑编辑/测速/移除）", accessory: .disclosureIndicator)
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            AddResourceLibraryViewController.presentSheet(from: self, store: store) { [weak self] in
                self?.reloadAccounts()
            }
        } else if indexPath.section == 1, indexPath.row < embyAccounts.count {
            let acc = embyAccounts[indexPath.row]
            let browser = store.makeBrowserViewController(for: .emby(acc))
            navigationController?.pushViewController(browser, animated: true)
        } else if indexPath.section == 2, indexPath.row < otherAccounts.count {
            let acc = otherAccounts[indexPath.row]
            let browser = store.makeBrowserViewController(for: .mediaAccount(acc))
            navigationController?.pushViewController(browser, animated: true)
        }
    }

    public override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        (indexPath.section == 1 && !embyAccounts.isEmpty) || (indexPath.section == 2 && !otherAccounts.isEmpty)
    }

    public override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        if indexPath.section == 1, indexPath.row < embyAccounts.count {
            let acc = embyAccounts[indexPath.row]
            return makeSwipeActions(
                onDelete: { [weak self] in self?.removeEmbyAccount(acc) },
                onTest: { [weak self] in
                    guard let self = self else { return }
                    self.testConnection(site: self.store.makeMediaLibrarySite(forEmby: acc))
                },
                onEdit: { [weak self] in
                    guard let self = self else { return }
                    AddResourceLibraryViewController.presentEditSheet(from: self, store: self.store, emby: acc) { [weak self] in
                        self?.reloadAccounts()
                    }
                }
            )
        }
        if indexPath.section == 2, indexPath.row < otherAccounts.count {
            let acc = otherAccounts[indexPath.row]
            return makeSwipeActions(
                onDelete: { [weak self] in self?.removeMediaAccount(acc) },
                onTest: { [weak self] in
                    guard let self = self else { return }
                    self.testConnection(site: self.store.makeMediaLibrarySite(forMediaAccount: acc))
                },
                onEdit: (acc.kind == .local || acc.kind == .personalCloud) ? nil : { [weak self] in
                    guard let self = self else { return }
                    AddResourceLibraryViewController.presentEditSheet(from: self, store: self.store, mediaAccount: acc) { [weak self] in
                        self?.reloadAccounts()
                    }
                }
            )
        }
        return nil
    }

    public override func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        if indexPath.section == 1, indexPath.row < embyAccounts.count {
            let acc = embyAccounts[indexPath.row]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self = self else { return nil }
                return UIMenu(title: acc.label, children: [
                    UIAction(title: "进入浏览", image: UIImage(systemName: "play.rectangle.on.rectangle")) { [weak self] _ in
                        guard let self = self else { return }
                        self.navigationController?.pushViewController(self.store.makeBrowserViewController(for: .emby(acc)), animated: true)
                    },
                    UIAction(title: "编辑参数", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                        guard let self = self else { return }
                        AddResourceLibraryViewController.presentEditSheet(from: self, store: self.store, emby: acc) { [weak self] in
                            self?.reloadAccounts()
                        }
                    },
                    UIAction(title: "测试连通性", image: UIImage(systemName: "bolt.horizontal")) { [weak self] _ in
                        guard let self = self else { return }
                        self.testConnection(site: self.store.makeMediaLibrarySite(forEmby: acc))
                    },
                    UIAction(title: "移除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        self?.removeEmbyAccount(acc)
                    },
                ])
            }
        }
        if indexPath.section == 2, indexPath.row < otherAccounts.count {
            let acc = otherAccounts[indexPath.row]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self = self else { return nil }
                var actions: [UIAction] = [
                    UIAction(title: "进入浏览", image: UIImage(systemName: "folder.fill")) { [weak self] _ in
                        guard let self = self else { return }
                        self.navigationController?.pushViewController(self.store.makeBrowserViewController(for: .mediaAccount(acc)), animated: true)
                    },
                ]
                if acc.kind != .local && acc.kind != .personalCloud {
                    actions.append(UIAction(title: "编辑参数", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                        guard let self = self else { return }
                        AddResourceLibraryViewController.presentEditSheet(from: self, store: self.store, mediaAccount: acc) { [weak self] in
                            self?.reloadAccounts()
                        }
                    })
                }
                actions.append(UIAction(title: "测试连通性", image: UIImage(systemName: "bolt.horizontal")) { [weak self] _ in
                    guard let self = self else { return }
                    self.testConnection(site: self.store.makeMediaLibrarySite(forMediaAccount: acc))
                })
                actions.append(UIAction(title: "移除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.removeMediaAccount(acc)
                })
                return UIMenu(title: acc.label, children: actions)
            }
        }
        return nil
    }

    private func makeSwipeActions(
        onDelete: @escaping () -> Void,
        onTest: @escaping () -> Void,
        onEdit: (() -> Void)?
    ) -> UISwipeActionsConfiguration {
        var actions: [UIContextualAction] = []
        let del = UIContextualAction(style: .destructive, title: "移除") { _, _, done in
            onDelete()
            done(true)
        }
        actions.append(del)
        let test = UIContextualAction(style: .normal, title: "测速") { _, _, done in
            onTest()
            done(true)
        }
        test.backgroundColor = MarcoColors.accentTint
        actions.append(test)
        if let onEdit = onEdit {
            let edit = UIContextualAction(style: .normal, title: "编辑") { _, _, done in
                onEdit()
                done(true)
            }
            edit.backgroundColor = .systemOrange
            actions.append(edit)
        }
        let cfg = UISwipeActionsConfiguration(actions: actions)
        cfg.performsFirstActionWithFullSwipe = false
        return cfg
    }

    private func removeEmbyAccount(_ acc: EmbyAccount) {
        store.storage.deleteEmbyAccount(key: acc.key)
        store.reloadConfig()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        reloadAccounts()
    }

    private func removeMediaAccount(_ acc: MediaLibraryAccount) {
        store.storage.deleteMediaLibraryAccount(kind: acc.kind, key: acc.key)
        store.reloadConfig()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        reloadAccounts()
    }

    private func testConnection(site: CmsSite) {
        Task { [weak self] in
            guard let self = self else { return }
            let started = Date()
            do {
                let home = try await self.store.cmsClient.fetchHome(site: site, storage: self.store.storage)
                let ms = max(1, Int(Date().timeIntervalSince(started) * 1000))
                self.showMessage(
                    title: "连接成功（\(ms) ms）",
                    message: "检测到 \(home.categories.count) 个分区，\(home.listing.videos.count) 项媒体条目。"
                )
            } catch {
                self.showMessage(title: "连接失败", message: error.localizedDescription)
            }
        }
    }
}

// MARK: - 4. 播放与解码内核

public final class PlaybackSettingsViewController: MarcoBaseSettingsTableController {
    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "播放与解码内核", store: store)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private func updatePlaybackPreference(_ mutation: (inout PlaybackPreferences) -> Void) {
        store.storage.updatePreferences(mutation)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: nil)
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 5 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "工具栏与线路策略"
        case 1: return "全屏播放双击手势自定义"
        case 2: return "双解码内核与画质音效"
        case 3: return "播放行为、HUD 与片头片尾"
        case 4: return "网络缓冲、缓存上限与去广告"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 {
            return "全屏播放时双击屏幕左 / 中 / 右区域可触发对应快捷操作，修改后立即同步至播放器。"
        }
        return nil
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return 3
        case 2: return 5
        case 3: return 6
        case 4: return 3
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let prefs = store.storage.preferences()

        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                let count = PlayerToolbarItemDescriptor.normalize(prefs.iosPlayerToolbarItems).count
                return makeValueCell(title: "自定义播放器工具栏", detail: "已启用 \(count) 项", accessory: .disclosureIndicator)
            }
            return makeValueCell(title: "网盘线路与来源优先级", detail: "排序与偏好", accessory: .disclosureIndicator)

        case 1:
            switch indexPath.row {
            case 0:
                let cell = makeValueCell(
                    title: "左区双击（< 33%）",
                    detail: prefs.doubleTapLeftAction.title,
                    accessory: .disclosureIndicator
                )
                cell.accessibilityIdentifier = "marco.settings.double_tap.left"
                return cell
            case 1:
                let cell = makeValueCell(
                    title: "中区双击（33%–67%）",
                    detail: prefs.doubleTapCenterAction.title,
                    accessory: .disclosureIndicator
                )
                cell.accessibilityIdentifier = "marco.settings.double_tap.center"
                return cell
            default:
                let cell = makeValueCell(
                    title: "右区双击（> 67%）",
                    detail: prefs.doubleTapRightAction.title,
                    accessory: .disclosureIndicator
                )
                cell.accessibilityIdentifier = "marco.settings.double_tap.right"
                return cell
            }

        case 2:
            switch indexPath.row {
            case 0:
                let mpvHint = MarcoBuildCapabilities.hasMpv ? "" : "（仅 AVPlayer 可用）"
                return makeValueCell(title: "默认播放内核", detail: "\(prefs.iosEngineMode.shortLabel)\(mpvHint)", accessory: .disclosureIndicator)
            case 1:
                return makeValueCell(title: "HDR 色调映射", detail: prefs.hdrToneMapping.labelZh, accessory: .disclosureIndicator)
            case 2:
                return makeToggleCell(title: "Anime4K 轻量化超分", subtitle: "在 libmpv 模式下启用低功耗动漫锐化着色器", isOn: prefs.anime4kLightweight) { [weak self] on in
                    self?.updatePlaybackPreference { $0.anime4kLightweight = on }
                }
            case 3:
                return makeToggleCell(
                    title: "libmpv 高内存大缓冲 (256 MiB)",
                    subtitle: "在 6 GB 及以上内存设备的 libmpv 模式下增大预读缓存，减少 4K 卡顿",
                    isOn: prefs.iosMpvLargeBuffer
                ) { [weak self] on in
                    self?.updatePlaybackPreference { $0.iosMpvLargeBuffer = on }
                }
            default:
                return makeValueCell(title: "人声增强预设", detail: prefs.vocalLoudness.labelZh, accessory: .disclosureIndicator)
            }

        case 3:
            switch indexPath.row {
            case 0:
                return makeToggleCell(title: "自动连播下一集", isOn: prefs.autoNext) { [weak self] on in
                    self?.updatePlaybackPreference { $0.autoNext = on }
                }
            case 1:
                return makeValueCell(title: "默认播放倍速", detail: String(format: "%.2gx", prefs.playSpeed), accessory: .disclosureIndicator)
            case 2:
                return makeValueCell(title: "默认画面缩放", detail: MarcoVideoAspectMode.fromPreference(prefs.defaultAspectMode).displayTitle, accessory: .disclosureIndicator)
            case 3:
                return makeStepperCell(title: "默认跳过片头", valueSec: prefs.skipIntroSec) { [weak self] sec in
                    self?.updatePlaybackPreference { $0.skipIntroSec = sec }
                }
            case 4:
                return makeStepperCell(title: "默认跳过片尾", valueSec: prefs.skipOutroSec) { [weak self] sec in
                    self?.updatePlaybackPreference { $0.skipOutroSec = sec }
                }
            default:
                return makeToggleCell(
                    title: "常驻显示系统时间 HUD",
                    subtitle: "全屏播放时在顶栏持续显示当前系统时钟",
                    isOn: prefs.playerAlwaysShowClock
                ) { [weak self] on in
                    self?.updatePlaybackPreference { $0.playerAlwaysShowClock = on }
                }
            }

        default:
            switch indexPath.row {
            case 0:
                return makeToggleCell(
                    title: "网盘 4K 并发分片缓冲代理",
                    subtitle: "启用本地 Range Proxy 以提升高码率网盘拖动与起播速度",
                    isOn: prefs.playerKernel == "range_proxy"
                ) { [weak self] on in
                    self?.updatePlaybackPreference { $0.playerKernel = on ? "range_proxy" : "avkit" }
                }
            case 1:
                return makeToggleCell(
                    title: "HLS 切片去广告过滤",
                    subtitle: "自动剥离 M3U8 中混入的第三方插播广告切片",
                    isOn: prefs.hlsAdStripEnabled
                ) { [weak self] on in
                    self?.updatePlaybackPreference { $0.hlsAdStripEnabled = on }
                }
            default:
                let capText = prefs.diskCacheMaxMb == 0 ? "关闭磁盘预缓" : "\(prefs.diskCacheMaxMb) MB"
                return makeValueCell(title: "磁盘流媒体缓存上限", detail: capText, accessory: .disclosureIndicator)
            }
        }
    }

    private func makeStepperCell(title: String, valueSec: Int, onChange: @escaping (Int) -> Void) -> UITableViewCell {
        let cell = makeValueCell(title: title, detail: "\(valueSec) 秒")
        cell.selectionStyle = .none
        let stepper = UIStepper()
        stepper.minimumValue = 0
        stepper.maximumValue = 300
        stepper.stepValue = 5
        stepper.value = Double(valueSec)
        stepper.addAction(UIAction { [weak stepper, weak cell] _ in
            guard let stepper = stepper else { return }
            MarcoHaptics.light()
            let sec = Int(stepper.value)
            cell?.detailTextLabel?.text = "\(sec) 秒"
            onChange(sec)
        }, for: .valueChanged)
        cell.accessoryView = stepper
        return cell
    }

    private func presentDoubleTapActionPicker(forZone zone: Int, indexPath: IndexPath, sourceView: UIView?) {
        let prefs = store.storage.preferences()
        let currentAction: DoubleTapZoneAction
        let title: String
        switch zone {
        case 0:
            currentAction = prefs.doubleTapLeftAction
            title = "左区双击（< 33%）"
        case 1:
            currentAction = prefs.doubleTapCenterAction
            title = "中区双击（33%–67%）"
        default:
            currentAction = prefs.doubleTapRightAction
            title = "右区双击（> 67%）"
        }

        let sheet = UIAlertController(
            title: title,
            message: "选择全屏播放时双击该区域执行的快捷操作",
            preferredStyle: .actionSheet
        )
        anchorActionSheet(sheet, to: sourceView)

        for action in DoubleTapZoneAction.allCases {
            let label = (action == currentAction) ? "✓ \(action.title)" : action.title
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                guard let self = self else { return }
                MarcoHaptics.selection()
                self.updatePlaybackPreference { next in
                    switch zone {
                    case 0: next.doubleTapLeftAction = action
                    case 1: next.doubleTapCenterAction = action
                    default: next.doubleTapRightAction = action
                    }
                }
                self.tableView.reloadRows(at: [indexPath], with: .none)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let tappedCell = tableView.cellForRow(at: indexPath)

        switch (indexPath.section, indexPath.row) {
        case (0, 0):
            let vc = PlayerToolbarCustomizerViewController(store: store) { [weak self] _ in
                NotificationCenter.default.post(name: .marcoStateDidChange, object: nil)
                self?.tableView.reloadData()
            }
            navigationController?.pushViewController(vc, animated: true)

        case (0, 1):
            IOSDrivePrioritySheetViewController.presentSheet(from: self, store: store)

        case (1, 0), (1, 1), (1, 2):
            presentDoubleTapActionPicker(forZone: indexPath.row, indexPath: indexPath, sourceView: tappedCell)

        case (2, 0):
            let sheet = UIAlertController(title: "选择默认播放内核", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for mode in IosPlaybackEngineMode.allCases {
                sheet.addAction(UIAlertAction(title: mode.labelZh, style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.iosEngineMode = mode }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (2, 1):
            let sheet = UIAlertController(title: "HDR 色调映射算法", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for mode in IosHdrToneMappingMode.allCases {
                sheet.addAction(UIAlertAction(title: mode.labelZh, style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.hdrToneMapping = mode }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (2, 4):
            let sheet = UIAlertController(title: "人声增强预设", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for preset in VocalLoudnessPreset.allCases {
                sheet.addAction(UIAlertAction(title: preset.labelZh, style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.vocalLoudness = preset }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (3, 1):
            let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
            let sheet = UIAlertController(title: "默认播放倍速", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for sp in speeds {
                sheet.addAction(UIAlertAction(title: String(format: "%.2gx", sp), style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.playSpeed = sp }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (3, 2):
            let sheet = UIAlertController(title: "默认画面缩放", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for mode in MarcoVideoAspectMode.allCases {
                sheet.addAction(UIAlertAction(title: mode.displayTitle, style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.defaultAspectMode = mode.rawValue }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (4, 2):
            let options: [(Int, String)] = [(0, "关闭磁盘预缓"), (256, "256 MB"), (512, "512 MB（推荐）"), (1024, "1024 MB"), (2048, "2048 MB")]
            let sheet = UIAlertController(title: "磁盘流媒体缓存上限", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for (mb, label) in options {
                sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                    self?.updatePlaybackPreference { $0.diskCacheMaxMb = mb }
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        default:
            break
        }
    }
}

// MARK: - 5. 弹幕设置（三轨道 + 速度字号透明度 + 独立屏蔽词管理器 + 弹弹服务器）

private final class DanmuBlockRulesViewController: MarcoBaseSettingsTableController {
    private var rules: [String] = []

    init(store: AppStateStore) {
        super.init(pageTitle: "弹幕屏蔽词管理", store: store)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: MarcoSymbols.image("plus", pointSize: 16, weight: .semibold),
            style: .plain,
            target: self,
            action: #selector(addRuleTapped)
        )
        reloadRules()
    }

    private func reloadRules() {
        rules = store.storage.danmuSettings().blockRules
        tableView.reloadData()
    }

    private func saveRules() {
        var next = store.storage.danmuSettings()
        next.blockRules = rules
        store.storage.saveDanmuSettings(next)
        tableView.reloadData()
    }

    @objc private func addRuleTapped() {
        let alert = UIAlertController(
            title: "添加屏蔽规则",
            message: "支持纯关键词（如：剧透）或 /正则/ 表达式（如：/广告\\d+/）。",
            preferredStyle: .alert
        )
        alert.addTextField { $0.placeholder = "关键词或 /正则/" }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "添加", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let rule = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isEmpty, !self.rules.contains(rule) else { return }
            self.rules.append(rule)
            self.saveRules()
        })
        present(alert, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { rules.isEmpty ? 1 : 2 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "已生效规则（\(rules.count) 条）" : nil
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? "左滑任意规则可删除，支持关键词或 /正则/ 表达式。" : nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return max(rules.count, 1) }
        return 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            if rules.isEmpty {
                let c = makeValueCell(title: "暂无屏蔽规则，轻点右上角「+」添加")
                c.selectionStyle = .none
                c.textLabel?.textColor = MarcoColors.secondaryText
                return c
            }
            let rule = rules[indexPath.row]
            let isRegex = rule.hasPrefix("/") && rule.hasSuffix("/") && rule.count > 2
            let c = makeValueCell(title: rule, detail: isRegex ? "正则" : "关键词")
            c.selectionStyle = .none
            return c
        }
        let clearCell = UITableViewCell(style: .default, reuseIdentifier: nil)
        clearCell.backgroundColor = MarcoColors.cardSurface
        clearCell.textLabel?.text = "清空全部屏蔽规则"
        clearCell.textLabel?.font = MarcoTypography.bodySemibold
        clearCell.textLabel?.textColor = MarcoColors.destructive
        clearCell.textLabel?.textAlignment = .center
        return clearCell
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 0 && !rules.isEmpty
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, indexPath.section == 0, indexPath.row < rules.count else { return }
        rules.remove(at: indexPath.row)
        saveRules()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            rules.removeAll()
            saveRules()
        }
    }
}

public final class DanmuSettingsViewController: MarcoBaseSettingsTableController {
    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "弹幕与字幕", store: store)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private func updateDanmuSettings(_ mutation: (inout DanmuSettings) -> Void) {
        var next = store.storage.danmuSettings()
        mutation(&next)
        store.storage.saveDanmuSettings(next)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: nil)
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 5 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "弹弹服务器"
        case 1: return "三轨道过滤开关"
        case 2: return "屏蔽词与正则规则（\(store.storage.danmuSettings().blockRules.count) 条）"
        case 3: return "弹幕显示与排版参数"
        case 4: return "AI 字幕精译与残缺覆盖"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 0 {
            return "不内置任何默认地址，请自行添加兼容 DandanPlay 协议的自有服务器。"
        }
        if section == 4 {
            return "播放已有匹配字幕时可一键替换为 AI 精译版本；检测到未译、乱码或截断类残缺字幕时支持直接覆盖修正。"
        }
        return nil
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 3
        case 1: return 3
        case 2: return 1
        case 3: return 6
        case 4: return 4
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let ds = store.storage.danmuSettings()
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                return makeToggleCell(title: "启用弹幕渲染", isOn: ds.enabled) { [weak self] on in
                    self?.updateDanmuSettings { $0.enabled = on }
                }
            }
            if indexPath.row == 1 {
                let count = DanmuService.parseConfiguredOrigins(ds.serverUrls).count
                return makeValueCell(title: "自定义弹弹服务器", detail: count == 0 ? "未配置" : "\(count) 个来源", accessory: .disclosureIndicator)
            }
            return makeValueCell(title: "AppId / AppSecret（选填）", detail: ds.appId.isEmpty ? "未填写" : ds.appId, accessory: .disclosureIndicator)

        case 1:
            switch indexPath.row {
            case 0:
                return makeToggleCell(title: "滚动弹幕轨道", isOn: ds.showScroll) { [weak self] on in
                    self?.updateDanmuSettings { $0.showScroll = on }
                }
            case 1:
                return makeToggleCell(title: "顶部固定弹幕轨道", isOn: ds.showTop) { [weak self] on in
                    self?.updateDanmuSettings { $0.showTop = on }
                }
            default:
                return makeToggleCell(title: "底部固定弹幕轨道", isOn: ds.showBottom) { [weak self] on in
                    self?.updateDanmuSettings { $0.showBottom = on }
                }
            }

        case 2:
            let preview = ds.blockRules.isEmpty ? "暂无屏蔽规则 · 轻点添加关键词或 /正则/" : ds.blockRules.prefix(4).joined(separator: "、")
            return makeSubtitleCell(title: "管理屏蔽关键词与正则（\(ds.blockRules.count) 条）", subtitle: preview, accessory: .disclosureIndicator)

        case 3:
            switch indexPath.row {
            case 0:
                return makeSliderCell(title: "不透明度", value: Float(ds.opacity), min: 0.2, max: 1.0, format: { "\(Int($0 * 100))%" }) { [weak self] v in
                    self?.updateDanmuSettings { $0.opacity = Double(v) }
                }
            case 1:
                return makeSliderCell(title: "字体大小", value: Float(ds.fontSize), min: 14, max: 32, format: { "\(Int($0)) pt" }) { [weak self] v in
                    self?.updateDanmuSettings { $0.fontSize = Double(Int(v)) }
                }
            case 2:
                return makeSliderCell(title: "滚动速度", value: Float(ds.speedMultiplier), min: 0.75, max: 1.5, format: { String(format: "%.2fx", $0) }) { [weak self] v in
                    self?.updateDanmuSettings { $0.speedMultiplier = Double(v) }
                }
            case 3:
                return makeSliderCell(title: "显示区域", value: Float(ds.displayArea), min: 0.25, max: 1.0, format: { "\(Int($0 * 100))%" }) { [weak self] v in
                    self?.updateDanmuSettings { $0.displayArea = Double(v) }
                }
            case 4:
                return makeSliderCell(title: "最大同屏行数", value: Float(ds.maxRows), min: 2, max: 14, format: { "\(Int($0)) 行" }) { [weak self] v in
                    self?.updateDanmuSettings { $0.maxRows = Int(v) }
                }
            default:
                let secOffset = Double(ds.timeOffsetMs) / 1000.0
                let cell = makeValueCell(title: "默认弹幕时间轴偏移", detail: String(format: "%+.1f 秒", secOffset))
                cell.selectionStyle = .none
                let stepper = UIStepper()
                stepper.minimumValue = -30.0
                stepper.maximumValue = 30.0
                stepper.stepValue = 0.5
                stepper.value = secOffset
                stepper.addAction(UIAction { [weak self, weak stepper, weak cell] _ in
                    guard let self = self, let stepper = stepper else { return }
                    MarcoHaptics.light()
                    let val = stepper.value
                    cell?.detailTextLabel?.text = String(format: "%+.1f 秒", val)
                    self.updateDanmuSettings { $0.timeOffsetMs = Int((val * 1000).rounded()) }
                }, for: .valueChanged)
                cell.accessoryView = stepper
                return cell
            }

        default:
            let aiCfg = store.storage.aiConfig()
            switch indexPath.row {
            case 0:
                return makeToggleCell(
                    title: "启用 AI 字幕精译",
                    subtitle: "将原匹配字幕润色精译为地道中文字幕",
                    isOn: aiCfg.subtitleTranslateEnabled
                ) { [weak self] on in
                    self?.updateAiSubtitleConfig { $0.subtitleTranslateEnabled = on }
                }
            case 1:
                return makeValueCell(
                    title: "精译替换策略",
                    detail: aiCfg.subtitleRefinementMode.title,
                    accessory: .disclosureIndicator
                )
            case 2:
                return makeToggleCell(
                    title: "残缺字幕自动直接覆盖",
                    subtitle: "检测到未译/乱码/中途截断字幕时直接覆盖修正",
                    isOn: aiCfg.autoOverwriteIncompleteSubtitles
                ) { [weak self] on in
                    self?.updateAiSubtitleConfig { $0.autoOverwriteIncompleteSubtitles = on }
                }
            default:
                return makeValueCell(
                    title: "精译字幕显示样式",
                    detail: aiCfg.subtitleDisplayStyle.title,
                    accessory: .disclosureIndicator
                )
            }
        }
    }

    private func updateAiSubtitleConfig(_ mutation: (inout AiConfig) -> Void) {
        var next = store.storage.aiConfig()
        mutation(&next)
        store.storage.saveAiConfig(next)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
    }

    private func makeSliderCell(
        title: String,
        value: Float,
        min: Float,
        max: Float,
        format: @escaping (Float) -> String,
        onChange: @escaping (Float) -> Void
    ) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.selectionStyle = .none

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.font = MarcoTypography.cardTitle
        label.textColor = MarcoColors.primaryText

        let valLabel = UILabel()
        valLabel.translatesAutoresizingMaskIntoConstraints = false
        valLabel.text = format(value)
        valLabel.font = MarcoTypography.monospacedDigits(size: 13, weight: .medium)
        valLabel.textColor = MarcoColors.secondaryText

        let slider = UISlider()
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.minimumValue = min
        slider.maximumValue = max
        slider.value = value
        slider.minimumTrackTintColor = MarcoColors.accentTint
        slider.addAction(UIAction { [weak slider, weak valLabel] _ in
            guard let slider = slider else { return }
            valLabel?.text = format(slider.value)
            onChange(slider.value)
        }, for: .valueChanged)

        cell.contentView.addSubview(label)
        cell.contentView.addSubview(valLabel)
        cell.contentView.addSubview(slider)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            label.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            valLabel.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            valLabel.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            slider.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            slider.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
            slider.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            slider.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
        ])
        return cell
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 && indexPath.row == 1 {
            let current = store.storage.danmuSettings().serverUrls
            let alert = UIAlertController(title: "配置自定义弹弹服务器", message: "输入兼容 DandanPlay 协议的自有服务器地址（多个可用逗号或换行分隔）。", preferredStyle: .alert)
            alert.addTextField {
                $0.placeholder = "https://danmu.example"
                $0.text = current
                $0.keyboardType = .URL
                $0.autocapitalizationType = .none
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
                guard let self = self else { return }
                let raw = (alert?.textFields?.first?.text ?? "").replacingOccurrences(of: ",", with: "\n")
                var next = self.store.storage.danmuSettings()
                next.serverUrls = raw
                self.store.storage.saveDanmuSettings(next)
                if !self.store.isPrivacySpaceUnlocked {
                    let origins = DanmuService.parseConfiguredOrigins(raw).map { DanmuSourceEntry(url: $0) }
                    let doc = DanmuSourceSyncDocument(
                        updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
                        revision: self.store.storage.danmuSyncDocument().revision + 1,
                        initialized: true,
                        sources: origins
                    )
                    self.store.storage.saveDanmuSyncDocuments(current: doc)
                }
                self.tableView.reloadData()
            })
            present(alert, animated: true)
        } else if indexPath.section == 0 && indexPath.row == 2 {
            let ds = store.storage.danmuSettings()
            let alert = UIAlertController(title: "弹幕鉴权信息（选填）", message: "仅当您的私有弹幕服务器需要签名鉴权时填写。", preferredStyle: .alert)
            alert.addTextField { $0.placeholder = "AppId"; $0.text = ds.appId }
            alert.addTextField { $0.placeholder = "AppSecret（存入钥匙串）"; $0.text = ds.appSecret; $0.isSecureTextEntry = true }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
                guard let self = self else { return }
                var next = self.store.storage.danmuSettings()
                next.appId = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                next.appSecret = alert?.textFields?.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                self.store.storage.saveDanmuSettings(next)
                self.tableView.reloadData()
            })
            present(alert, animated: true)
        } else if indexPath.section == 2 {
            let rulesVC = DanmuBlockRulesViewController(store: store)
            navigationController?.pushViewController(rulesVC, animated: true)
        } else if indexPath.section == 4 && indexPath.row == 1 {
            let current = store.storage.aiConfig().subtitleRefinementMode
            let sheet = UIAlertController(title: "AI 字幕精译策略", message: "选择匹配字幕与残缺字幕的精译覆盖方式", preferredStyle: .actionSheet)
            for mode in AiSubtitleRefinementMode.allCases {
                let mark = mode == current ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "\(mode.title)\(mark)", style: .default) { [weak self] _ in
                    self?.updateAiSubtitleConfig { $0.subtitleRefinementMode = mode }
                    self?.tableView.reloadSections(IndexSet(integer: 4), with: .none)
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            anchorActionSheet(sheet, to: tableView.cellForRow(at: indexPath))
            present(sheet, animated: true)
        } else if indexPath.section == 4 && indexPath.row == 3 {
            let current = store.storage.aiConfig().subtitleDisplayStyle
            let sheet = UIAlertController(title: "精译字幕显示样式", message: nil, preferredStyle: .actionSheet)
            for style in AiSubtitleDisplayStyle.allCases {
                let mark = style == current ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "\(style.title)\(mark)", style: .default) { [weak self] _ in
                    self?.updateAiSubtitleConfig { $0.subtitleDisplayStyle = style }
                    self?.tableView.reloadSections(IndexSet(integer: 4), with: .none)
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            anchorActionSheet(sheet, to: tableView.cellForRow(at: indexPath))
            present(sheet, animated: true)
        }
    }
}

// MARK: - 6. 云同步与扫码快传（WebDAV Presets + Connectivity Test + LanConfigServer + QR Bind）

public final class CloudSyncAndLanSettingsViewController: MarcoBaseSettingsTableController {
    private static let webDavPresets: [(name: String, url: String, hint: String)] = [
        ("坚果云（Jianguoyun）", "https://dav.jianguoyun.com/dav/MarcoMovie/", "请填写注册邮箱与坚果云「应用专用密码」"),
        ("Nextcloud", "https://nextcloud.example/remote.php/dav/files/username/MarcoMovie/", "替换域名与 username 为您的 Nextcloud 路径"),
        ("群晖 Synology NAS", "https://nas.example:5006/MarcoMovie/", "群晖 WebDAV Server 默认 HTTPS 端口 5006"),
        ("AList / OpenList WebDAV", "http://alist.example:5244/dav/MarcoMovie/", "使用 AList 具备写入权限的账号密码"),
        ("自定义 WebDAV 地址", "", "填写任意兼容 WebDAV 的 HTTPS/HTTP 目录地址"),
    ]

    private var activeLanBindUrl: String?
    private var activeLanWebUrl: String?
    private var syncStatusNote: String = ""
    private var testStatusNote: String = "点击一键验证 WebDAV 连通性与账号权限"
    private var isTestingWebDav = false

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "云同步与局域网快传", store: store)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent {
            store.lanServer.stop()
        }
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "WebDAV 跨端双向云同步"
        case 1: return "局域网扫码快传与接收码"
        case 2: return "本地备份与恢复"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 6
        case 1: return activeLanBindUrl == nil ? 2 : 3
        case 2: return 2
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cfg = store.storage.loadWebDavConfig()

        switch indexPath.section {
        case 0:
            switch indexPath.row {
            case 0:
                return makeSubtitleCell(
                    title: "常用 WebDAV 预设模板",
                    subtitle: "坚果云 / Nextcloud / 群晖 NAS / AList / 自定义",
                    accessory: .disclosureIndicator
                )
            case 1:
                return makeValueCell(title: "WebDAV 地址与账号", detail: cfg.isConfigured ? cfg.url : "未配置", accessory: .disclosureIndicator)
            case 2:
                return makeSubtitleCell(
                    title: isTestingWebDav ? "正在测试 WebDAV 连通性…" : "一键测试 WebDAV 连通性",
                    subtitle: testStatusNote,
                    accessory: .disclosureIndicator
                )
            case 3:
                return makeToggleCell(title: "自动同步", subtitle: "启动及收藏、观看记录、订阅变动时自动与 WebDAV 双向同步", isOn: cfg.autoSync) { [weak self] on in
                    guard let self = self else { return }
                    var next = self.store.storage.loadWebDavConfig()
                    next.autoSync = on
                    try? self.store.storage.saveWebDavConfig(next)
                    if on {
                        self.store.scheduleAutoSyncIfEnabled(delaySeconds: 0.5)
                    }
                }
            case 4:
                return makeToggleCell(title: "同步弹幕源清单（.danmu.json）", isOn: cfg.syncDanmu) { [weak self] on in
                    guard let self = self else { return }
                    var next = self.store.storage.loadWebDavConfig()
                    next.syncDanmu = on
                    try? self.store.storage.saveWebDavConfig(next)
                }
            default:
                let status = !syncStatusNote.isEmpty ? syncStatusNote : (cfg.lastSyncStatus.isEmpty ? "就绪" : cfg.lastSyncStatus)
                return makeSubtitleCell(title: "立即同步到 WebDAV", subtitle: status, accessory: .disclosureIndicator)
            }

        case 1:
            if indexPath.row == 0 {
                return makeSubtitleCell(
                    title: activeLanBindUrl == nil ? "启动局域网快传与接收码" : "刷新局域网接收码",
                    subtitle: activeLanWebUrl ?? "开启本机临时 HTTP 服务，支持电视/电脑扫码互传配置",
                    accessory: .disclosureIndicator
                )
            }
            if indexPath.row == 1 && activeLanBindUrl != nil, let qrPayload = activeLanBindUrl {
                let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
                cell.backgroundColor = MarcoColors.cardSurface
                cell.selectionStyle = .none

                let qrImg = MarcoQrCodeGenerator.image(for: qrPayload, size: CGSize(width: 180, height: 180))
                let iv = UIImageView(image: qrImg)
                iv.translatesAutoresizingMaskIntoConstraints = false
                iv.contentMode = .scaleAspectFit
                iv.applyContinuousCorners(12)

                let hint = UILabel()
                hint.translatesAutoresizingMaskIntoConstraints = false
                hint.text = "使用另一台 Marco Movie 扫描此加密绑定码\n浏览器访问：\(activeLanWebUrl ?? "")"
                hint.font = MarcoTypography.caption
                hint.textColor = MarcoColors.secondaryText
                hint.textAlignment = .center
                hint.numberOfLines = 0

                cell.contentView.addSubview(iv)
                cell.contentView.addSubview(hint)
                NSLayoutConstraint.activate([
                    iv.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 16),
                    iv.centerXAnchor.constraint(equalTo: cell.contentView.centerXAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 176),
                    iv.heightAnchor.constraint(equalToConstant: 176),

                    hint.topAnchor.constraint(equalTo: iv.bottomAnchor, constant: 10),
                    hint.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
                    hint.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                    hint.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -14),
                ])
                return cell
            }
            return makeSubtitleCell(
                title: "扫描电视 / 电脑端绑定二维码",
                subtitle: "调用原生相机扫码绑定 WebDAV 或接收配置",
                accessory: .disclosureIndicator
            )

        default:
            if indexPath.row == 0 {
                return makeValueCell(title: "导出公开备份 JSON 到剪贴板", accessory: .disclosureIndicator)
            }
            return makeValueCell(title: "从剪贴板恢复备份 JSON", accessory: .disclosureIndicator)
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let tappedCell = tableView.cellForRow(at: indexPath)
        switch indexPath.section {
        case 0 where indexPath.row == 0:
            presentWebDavPresetPicker(sourceView: tappedCell)
        case 0 where indexPath.row == 1:
            promptWebDavConfig(prefillUrl: nil, hint: nil)
        case 0 where indexPath.row == 2:
            testWebDavConnectivity()
        case 0 where indexPath.row == 5:
            runSyncNow()
        case 1 where indexPath.row == 0:
            startLanTransferServer()
        case 1:
            if (activeLanBindUrl == nil && indexPath.row == 1) || (activeLanBindUrl != nil && indexPath.row == 2) {
                openQrBinder()
            }
        case 2 where indexPath.row == 0:
            do {
                let json = try store.storage.exportBackupJson()
                UIPasteboard.general.string = json
                let message = store.isPrivacySpaceUnlocked
                    ? "公开备份（自动剥离隐私数据）已复制到剪贴板。"
                    : "备份已复制到剪贴板。"
                showMessage(title: "已导出", message: message)
            } catch {
                showMessage(title: "导出失败", message: error.localizedDescription)
            }
        case 2 where indexPath.row == 1:
            let raw = UIPasteboard.general.string ?? ""
            do {
                _ = try store.storage.importBackupJson(raw)
                store.reloadConfig()
                showMessage(title: "恢复成功", message: "已从剪贴板恢复订阅、收藏与历史记录。")
            } catch {
                showMessage(title: "恢复失败", message: error.localizedDescription)
            }
        default:
            break
        }
    }

    private func presentWebDavPresetPicker(sourceView: UIView?) {
        let sheet = UIAlertController(title: "选择常用 WebDAV 预设", message: "选择模板后填入您的服务器地址与应用密码。", preferredStyle: .actionSheet)
        anchorActionSheet(sheet, to: sourceView)
        for preset in Self.webDavPresets {
            sheet.addAction(UIAlertAction(title: preset.name, style: .default) { [weak self] _ in
                self?.promptWebDavConfig(prefillUrl: preset.url.isEmpty ? nil : preset.url, hint: preset.hint)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func promptWebDavConfig(prefillUrl: String?, hint: String?) {
        let cfg = store.storage.loadWebDavConfig()
        let message = hint ?? "密码存入 Apple Keychain，不以明文落盘。"
        let alert = UIAlertController(title: "WebDAV 配置", message: message, preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = "https://dav.example/MarcoMovie/"
            $0.text = prefillUrl ?? cfg.url
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
        }
        alert.addTextField {
            $0.placeholder = "用户名"
            $0.text = cfg.username
            $0.autocapitalizationType = .none
        }
        alert.addTextField {
            $0.placeholder = "应用密码"
            $0.text = cfg.password
            $0.isSecureTextEntry = true
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self, let fields = alert?.textFields, fields.count == 3 else { return }
            var next = cfg
            next.url = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            next.username = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            next.password = fields[2].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try? self.store.storage.saveWebDavConfig(next)
            self.tableView.reloadData()
        })
        present(alert, animated: true)
    }

    private func testWebDavConnectivity() {
        guard !isTestingWebDav else { return }
        let cfg = store.storage.loadWebDavConfig()
        guard cfg.isConfigured else {
            showMessage(title: "尚未配置 WebDAV", message: "请先选择预设或填写 WebDAV 地址与账号密码。")
            return
        }

        isTestingWebDav = true
        testStatusNote = "正在连接 \(cfg.url)…"
        tableView.reloadSections(IndexSet(integer: 0), with: .none)

        Task { [weak self] in
            guard let self = self else { return }
            defer {
                self.isTestingWebDav = false
                self.tableView.reloadSections(IndexSet(integer: 0), with: .none)
            }
            let start = Date()
            do {
                let targetStr = try WebDavSyncService.resolveWebdavFileUrl(cfg.url)
                guard let url = URL(string: targetStr) else {
                    throw MarcoError.invalidFormat("无效的 WebDAV 目标地址")
                }
                var headers: [String: String] = ["Accept": "application/json,*/*;q=0.8"]
                if !cfg.username.isEmpty || !cfg.password.isEmpty {
                    let rawAuth = "\(cfg.username):\(cfg.password)"
                    let b64 = Data(rawAuth.utf8).base64EncodedString()
                    headers["Authorization"] = "Basic \(b64)"
                }
                let transport = URLSessionWebDavTransport(timeoutSeconds: 10)
                let resp = try await transport.send(method: "GET", url: url, headers: headers, body: nil)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))

                if (200...299).contains(resp.statusCode) {
                    MarcoHaptics.success()
                    self.testStatusNote = "连接成功（\(ms) ms · 已检测到远端同步文件）"
                    self.showMessage(title: "WebDAV 连通正常", message: "响应耗时 \(ms) ms，已发现现有同步文件（HTTP \(resp.statusCode)）。")
                } else if resp.statusCode == 404 {
                    MarcoHaptics.success()
                    self.testStatusNote = "连接与认证通过（\(ms) ms · 首次同步将自动创建文件）"
                    self.showMessage(title: "WebDAV 连通正常", message: "认证通过（耗时 \(ms) ms），目标同步文件尚未创建，点击「立即同步」将自动生成。")
                } else if resp.statusCode == 401 || resp.statusCode == 403 {
                    MarcoHaptics.error()
                    self.testStatusNote = "认证失败（HTTP \(resp.statusCode)）：请检查账号与应用专用密码"
                    self.showMessage(title: "WebDAV 认证失败", message: "服务器返回 HTTP \(resp.statusCode)，请检查用户名及应用专用密码。")
                } else {
                    MarcoHaptics.error()
                    self.testStatusNote = "服务器响应异常（HTTP \(resp.statusCode)）"
                    self.showMessage(title: "连接异常", message: "WebDAV 服务器返回 HTTP \(resp.statusCode)。")
                }
            } catch {
                MarcoHaptics.error()
                self.testStatusNote = "连接失败：\(error.localizedDescription)"
                self.showMessage(title: "连接失败", message: error.localizedDescription)
            }
        }
    }

    private func runSyncNow() {
        syncStatusNote = "正在与 WebDAV 双向合并同步…"
        tableView.reloadData()
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let summary = try await self.store.webDavSync.syncNow()
                self.store.reloadConfig()
                self.syncStatusNote = "同步完成：\(summary.subscriptionCount) 订阅 / \(summary.favoriteCount) 收藏 / \(summary.historyCount) 历史"
                self.tableView.reloadData()
                MarcoHaptics.success()
            } catch {
                self.syncStatusNote = "同步失败：\(error.localizedDescription)"
                self.tableView.reloadData()
                MarcoHaptics.error()
            }
        }
    }

    private func startLanTransferServer() {
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let server = self.store.freshLanServer()
                _ = try await server.start(loopbackOnly: false)
                let host = LanConfigServer.discoverLanAddresses().first ?? "127.0.0.1"
                self.activeLanWebUrl = server.configureUrl(forHost: host)
                self.activeLanBindUrl = server.bindQrUrl(forHost: host)
                self.tableView.reloadData()
            } catch {
                self.showMessage(title: "启动失败", message: error.localizedDescription)
            }
        }
    }

    private func openQrBinder() {
        QrScannerViewController.present(
            from: self,
            title: "扫码绑定 WebDAV",
            subtitle: "对准电视或电脑端接收码二维码自动绑定"
        ) { [weak self] raw in
            guard let self = self,
                  let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cleaned.isEmpty
            else { return }

            if let parsed = WebdavBindCrypto.parseBindQrInput(cleaned) {
                self.syncStatusNote = "正在与对端执行加密绑定同步…"
                self.tableView.reloadData()
                Task { [weak self] in
                    guard let self = self else { return }
                    do {
                        let msg = try await self.store.executeBindTarget(parsed)
                        self.syncStatusNote = msg
                        self.tableView.reloadData()
                        self.showMessage(title: "扫码绑定完成", message: msg)
                    } catch {
                        self.syncStatusNote = "绑定失败：\(error.localizedDescription)"
                        self.tableView.reloadData()
                        self.showMessage(title: "扫码绑定失败", message: error.localizedDescription)
                    }
                }
            } else if let url = URL(string: cleaned), url.scheme?.lowercased() == "marcomovie" {
                Task { [weak self] in
                    guard let self = self else { return }
                    do {
                        if let msg = try await self.store.handleDeepLink(url) {
                            self.syncStatusNote = msg
                            self.tableView.reloadData()
                            self.showMessage(title: "绑定完成", message: msg)
                        } else {
                            self.showMessage(title: "已读取二维码", message: cleaned)
                        }
                    } catch {
                        self.showMessage(title: "绑定失败", message: error.localizedDescription)
                    }
                }
            } else {
                self.showMessage(title: "已读取二维码", message: cleaned)
            }
        }
    }
}

// MARK: - 7. AI 观影实验室（Connectivity Test + 13 Model Presets + Ed25519 Passcode）

public final class AiLabSettingsViewController: MarcoBaseSettingsTableController {
    private var isTestingAi = false
    private var aiTestNote = "点击向当前配置的 AI 模型发送连通性探测请求"

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "AI 观影实验室", store: store)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePrivacyDidChange),
            name: .marcoPrivacyDidChange,
            object: nil
        )
    }

    @objc private func handlePrivacyDidChange() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 4 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "实验室通行证（Ed25519）"
        case 1: return "模型服务商与密钥（共 \(AiService.presets.count) 组预设）"
        case 2: return "AI 观影能力开关"
        case 3: return "本月用量统计"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0, store.isPrivacySpaceUnlocked else { return nil }
        return "隐私空间安全硬熔断生效中：当前处于隐私空间，所有外部 AI 联网请求已被强制拦截。"
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return 5
        case 2: return 9
        case 3: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cfg = store.storage.aiConfig()

        switch indexPath.section {
        case 0:
            let unlocked = store.isAiLabUnlocked
            let sub = unlocked
                ? "已解锁（\(store.cachedAiLabClaims?.subject ?? "AI Lab")）· 点击清除或更换"
                : "输入 MMAILAB1 离线 Ed25519 口令以解锁全部实验特性"
            return makeSubtitleCell(
                title: unlocked ? "AI 实验室已解锁" : "输入 Ed25519 口令解锁",
                subtitle: sub,
                accessory: .disclosureIndicator
            )

        case 1:
            switch indexPath.row {
            case 0:
                let currentName = AiService.presets.first(where: { $0.defaultBaseUrl == cfg.baseUrl && !$0.defaultBaseUrl.isEmpty })?.name ?? "自定义 / 选择预设"
                return makeValueCell(title: "服务商预设（\(AiService.presets.count) 家）", detail: currentName, accessory: .disclosureIndicator)
            case 1:
                let hasKey = !store.storage.aiSecret().isEmpty
                return makeValueCell(title: "API Key（Keychain）", detail: hasKey ? "已配置" : "未填写", accessory: .disclosureIndicator)
            case 2:
                return makeValueCell(title: "主模型 / 接口地址", detail: cfg.model.isEmpty ? "未配置" : cfg.model, accessory: .disclosureIndicator)
            case 3:
                return makeValueCell(title: "轻量快模型（fastModel）", detail: cfg.fastModel.isEmpty ? "跟随主模型" : cfg.fastModel, accessory: .disclosureIndicator)
            default:
                return makeSubtitleCell(
                    title: isTestingAi ? "正在测试 AI 接口连通性…" : "测试 AI 接口连通性",
                    subtitle: aiTestNote,
                    accessory: .disclosureIndicator
                )
            }

        case 2:
            let unlocked = store.isAiLabUnlocked
            switch indexPath.row {
            case 0:
                return makeToggleCell(title: "启用 AI 观影能力", subtitle: unlocked ? nil : "需先输入 Ed25519 口令解锁实验室", isOn: unlocked && cfg.enabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.enabled = on }
                }
            case 1:
                return makeToggleCell(title: "AI 自然语言语义找片", isOn: unlocked && cfg.nlSearchEnabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.nlSearchEnabled = on }
                }
            case 2:
                return makeToggleCell(title: "智能弹幕剧集匹配", isOn: unlocked && cfg.danmuMatchEnabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.danmuMatchEnabled = on }
                }
            case 3:
                return makeToggleCell(
                    title: "AI 字幕精译（替换 / 残缺覆盖）",
                    subtitle: "已有匹配字幕可替换为 AI 精译版，残缺字幕直接覆盖",
                    isOn: unlocked && cfg.subtitleTranslateEnabled
                ) { [weak self] on in
                    self?.updateAiToggle(on) { $0.subtitleTranslateEnabled = on }
                }
            case 4:
                return makeValueCell(
                    title: "AI 字幕精译策略",
                    detail: cfg.subtitleRefinementMode.title,
                    accessory: .disclosureIndicator
                )
            case 5:
                return makeToggleCell(
                    title: "残缺字幕自动直接覆盖",
                    isOn: unlocked && cfg.autoOverwriteIncompleteSubtitles
                ) { [weak self] on in
                    self?.updateAiToggle(on) { $0.autoOverwriteIncompleteSubtitles = on }
                }
            case 6:
                return makeToggleCell(title: "无剧透观影导览", isOn: unlocked && cfg.spoilerFreeRecapEnabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.spoilerFreeRecapEnabled = on }
                }
            case 7:
                return makeToggleCell(title: "AI 情绪片单策展", isOn: unlocked && cfg.moodCurationEnabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.moodCurationEnabled = on }
                }
            default:
                return makeToggleCell(title: "AI 播放异常智能诊断", isOn: unlocked && cfg.smartDiagnosticsEnabled) { [weak self] on in
                    self?.updateAiToggle(on) { $0.smartDiagnosticsEnabled = on }
                }
            }

        default:
            let usage = store.storage.aiUsage()
            let c = makeValueCell(
                title: "累计消耗 Tokens",
                detail: "\(usage.totalTokens)（\(usage.requestCount) 次请求）"
            )
            c.selectionStyle = .none
            return c
        }
    }

    private func updateAiToggle(_ on: Bool, mutation: (inout AiConfig) -> Void) {
        guard store.isAiLabUnlocked else {
            tableView.reloadSections(IndexSet(integer: 2), with: .none)
            promptPasscodeUnlock()
            return
        }
        var next = store.storage.aiConfig()
        mutation(&next)
        store.storage.saveAiConfig(next)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 && indexPath.row == 0 {
            promptPasscodeUnlock()
        } else if indexPath.section == 1 && indexPath.row == 0 {
            presentPresetPicker(sourceView: tableView.cellForRow(at: indexPath))
        } else if indexPath.section == 1 && indexPath.row == 1 {
            promptApiKey()
        } else if indexPath.section == 1 && (indexPath.row == 2 || indexPath.row == 3) {
            promptModelEndpoints()
        } else if indexPath.section == 1 && indexPath.row == 4 {
            testAiConnectivity()
        } else if indexPath.section == 2 && indexPath.row == 4 {
            let current = store.storage.aiConfig().subtitleRefinementMode
            let sheet = UIAlertController(title: "AI 字幕精译策略", message: "选择已有匹配字幕与残缺字幕的处理策略", preferredStyle: .actionSheet)
            for mode in AiSubtitleRefinementMode.allCases {
                let mark = mode == current ? " ✓" : ""
                sheet.addAction(UIAlertAction(title: "\(mode.title)\(mark)", style: .default) { [weak self] _ in
                    self?.updateAiToggle(true) { $0.subtitleRefinementMode = mode }
                    self?.tableView.reloadSections(IndexSet(integer: 2), with: .none)
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            anchorActionSheet(sheet, to: tableView.cellForRow(at: indexPath))
            present(sheet, animated: true)
        }
    }

    private func testAiConnectivity() {
        guard !isTestingAi else { return }
        guard !store.isPrivacySpaceUnlocked else {
            showMessage(title: "隐私空间已熔断", message: "隐私空间解锁期间，为保护观影隐私所有 AI 外部请求均被拦截。")
            return
        }
        let cfg = store.storage.aiConfig()
        guard !cfg.baseUrl.isEmpty, !cfg.model.isEmpty else {
            showMessage(title: "配置不完整", message: "请先选择模型预设或填写 Base URL 与主模型名称。")
            return
        }

        let originallyEnabled = cfg.enabled
        if !originallyEnabled {
            var temp = cfg
            temp.enabled = true
            store.storage.saveAiConfig(temp)
        }

        let testedModel = cfg.fastModel.isEmpty ? cfg.model : cfg.fastModel
        isTestingAi = true
        aiTestNote = "正在向 \(testedModel) 发送测试请求…"
        tableView.reloadSections(IndexSet(integer: 1), with: .none)

        Task { [weak self] in
            guard let self = self else { return }
            let start = Date()
            defer {
                if !originallyEnabled {
                    var restore = self.store.storage.aiConfig()
                    restore.enabled = false
                    self.store.storage.saveAiConfig(restore)
                }
                self.isTestingAi = false
                self.tableView.reloadSections(IndexSet(integersIn: 1...3), with: .none)
            }
            do {
                let res = try await self.store.aiService.complete(
                    systemPrompt: "Reply with OK only.",
                    userPrompt: "ping",
                    preferFastModel: true,
                    isPrivateSpace: self.store.isPrivacySpaceUnlocked
                )
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let preview = res.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32)
                self.aiTestNote = "连通正常（\(ms) ms · 模型 \(testedModel) · 返回：\(preview)）"
                MarcoHaptics.success()
                self.showMessage(title: "AI 接口连通正常", message: "响应耗时 \(ms) ms\n模型：\(testedModel)\n返回：\(preview)")
            } catch {
                self.aiTestNote = "测试失败：\(error.localizedDescription)"
                MarcoHaptics.error()
                self.showMessage(title: "AI 连通性测试失败", message: error.localizedDescription)
            }
        }
    }

    private func promptPasscodeUnlock() {
        let alert = UIAlertController(
            title: "Ed25519 AI 实验室口令",
            message: "粘贴 MMAILAB1.<payload>.<signature> 口令进行离线验签。",
            preferredStyle: .alert
        )
        alert.addTextField { $0.placeholder = "MMAILAB1..." }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if store.isAiLabUnlocked {
            alert.addAction(UIAlertAction(title: "清除口令", style: .destructive) { [weak self] _ in
                self?.store.clearAiLabPasscode()
                self?.tableView.reloadData()
            })
        }
        alert.addAction(UIAlertAction(title: "验签解锁", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let token = alert?.textFields?.first?.text ?? ""
            switch self.store.unlockAiLab(passcode: token) {
            case .success(let claims):
                self.tableView.reloadData()
                self.showMessage(title: "解锁成功", message: "欢迎使用 AI 观影实验室（\(claims.subject)）。")
            case .failure(let err):
                self.showMessage(title: "验签失败", message: err.localizedDescription)
            }
        })
        present(alert, animated: true)
    }

    private func presentPresetPicker(sourceView: UIView?) {
        let sheet = UIAlertController(title: "选择 AI 模型预设（\(AiService.presets.count) 家）", message: nil, preferredStyle: .actionSheet)
        anchorActionSheet(sheet, to: sourceView)
        for preset in AiService.presets {
            sheet.addAction(UIAlertAction(title: preset.name, style: .default) { [weak self] _ in
                guard let self = self else { return }
                var cfg = self.store.storage.aiConfig()
                cfg.protocolType = preset.protocolType
                cfg.authMode = preset.authMode
                if !preset.defaultBaseUrl.isEmpty { cfg.baseUrl = preset.defaultBaseUrl }
                if !preset.defaultModel.isEmpty { cfg.model = preset.defaultModel }
                cfg.fastModel = preset.defaultFastModel
                self.store.storage.saveAiConfig(cfg)
                self.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func promptApiKey() {
        let alert = UIAlertController(title: "配置 API Key", message: "密钥加密存储于系统 Keychain，不随 WebDAV 导出。", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "输入 API Key"; $0.isSecureTextEntry = true }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let key = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try? self.store.storage.setAiSecret(key)
            self.tableView.reloadData()
        })
        present(alert, animated: true)
    }

    private func promptModelEndpoints() {
        let cfg = store.storage.aiConfig()
        let alert = UIAlertController(title: "接口与模型配置", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "Base URL"; $0.text = cfg.baseUrl; $0.keyboardType = .URL; $0.autocapitalizationType = .none }
        alert.addTextField { $0.placeholder = "主模型名称"; $0.text = cfg.model; $0.autocapitalizationType = .none }
        alert.addTextField { $0.placeholder = "快速模型（选填）"; $0.text = cfg.fastModel; $0.autocapitalizationType = .none }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self, let f = alert?.textFields, f.count == 3 else { return }
            var next = cfg
            next.baseUrl = f[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            next.model = f[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            next.fastModel = f[2].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.store.storage.saveAiConfig(next)
            self.tableView.reloadData()
        })
        present(alert, animated: true)
    }
}

// MARK: - 8. 外观与主题（Grid Density + Card Subtitle Mode + HomeSectionsOrder + TMDB + Cache）

public final class AppearanceSettingsViewController: MarcoBaseSettingsTableController {
    private static let gridDensityLabels: [(id: String, title: String)] = [
        ("compact", "紧凑（高密度海报）"),
        ("standard", "标准（推荐）"),
        ("comfortable", "舒展（大海报视图）"),
    ]

    private static let cardSubtitleLabels: [(id: String, title: String)] = [
        ("remarks", "更新状态 / 集数"),
        ("year_area", "年份与地区"),
        ("site", "所属片源名称"),
        ("none", "隐藏副标题（极简）"),
    ]

    private static let duoPosturePreviewModes: [(id: String, title: String)] = [
        ("auto", "自动跟随设备姿态"),
        ("duoOuter", "iPhone Duo 合盖外屏（右侧竖栏）"),
        ("duoInnerLandscape", "iPhone Duo 横屏内屏（右侧竖栏 + 双舱）"),
        ("duoInnerPortrait", "iPhone Duo 竖屏内屏（底部胶囊）"),
        ("duoTabletop", "iPhone Duo 半折悬停帐篷态"),
        ("duoBookFolded", "iPhone Duo 半折书本分栏态"),
    ]

    private var cacheSizeText = "计算中…"

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "外观与首页定制", store: store)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        refreshCacheSize()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private func refreshCacheSize() {
        PosterImageLoader.shared.diskCacheByteCount { [weak self] bytes in
            self?.cacheSizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            self?.tableView.reloadData()
        }
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 5 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "深浅外观模式"
        case 1: return "首页排版与海报网格"
        case 2: return "片方艺术字标与高清剧照"
        case 3: return "显示姿态与折叠屏预览"
        case 4: return "图像与规则缓存"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 2:
            return "可选填写个人 TMDB v3 API Key 及自建 API / 图片镜像以加速高清 clearlogo 透明片名与分集剧照加载；留空默认官方直连（1.8 秒快速熔断），绝不内置第三方密钥。"
        case 3:
            return "用于实时预览 iPhone Duo 合盖外屏、展开横/竖屏与半折分栏布局，即时生效且跨启动持久保存；选择「自动跟随设备姿态」可恢复自动硬件姿态识别。"
        default:
            return nil
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 3
        case 1: return 3
        case 2: return 3
        case 3: return Self.duoPosturePreviewModes.count
        case 4: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let prefs = store.storage.preferences()

        switch indexPath.section {
        case 0:
            let modes: [(AppThemeMode, String)] = [
                (.system, "跟随系统"),
                (.light, "浅色外观（纯白卡片）"),
                (.dark, "深色影院（曜石黑）"),
            ]
            let entry = modes[indexPath.row]
            return makeValueCell(title: entry.1, accessory: prefs.appThemeMode == entry.0 ? .checkmark : .none)

        case 1:
            switch indexPath.row {
            case 0:
                let visibleCount = max(0, prefs.homeSectionOrder.count - prefs.homeSectionHidden.count)
                return makeValueCell(title: "首页板块开关与顺序", detail: "已显示 \(visibleCount) 项", accessory: .disclosureIndicator)
            case 1:
                let label = Self.gridDensityLabels.first(where: { $0.id == prefs.gridDensity })?.title ?? "标准（推荐）"
                return makeValueCell(title: "海报网格密度", detail: label, accessory: .disclosureIndicator)
            default:
                let label = Self.cardSubtitleLabels.first(where: { $0.id == prefs.cardSubtitleMode })?.title ?? "更新状态 / 集数"
                return makeValueCell(title: "卡片副标题模式", detail: label, accessory: .disclosureIndicator)
            }

        case 2:
            switch indexPath.row {
            case 0:
                let configured = store.storage.hasTmdbApiKey
                let cell = makeValueCell(
                    title: "个人 TMDB API Key（可选）",
                    detail: configured ? "已配置" : "未填写（免 Key 模式）",
                    accessory: .disclosureIndicator
                )
                cell.detailTextLabel?.textColor = configured ? MarcoColors.success : MarcoColors.secondaryText
                return cell

            case 1:
                let apiMirror = store.storage.tmdbApiMirror()
                let cell = makeValueCell(
                    title: "TMDB API 镜像（可选）",
                    detail: apiMirror.isEmpty ? "官方直连（1.8s 熔断）" : apiMirror,
                    accessory: .disclosureIndicator
                )
                cell.detailTextLabel?.lineBreakMode = .byTruncatingMiddle
                cell.detailTextLabel?.textColor = apiMirror.isEmpty ? MarcoColors.secondaryText : MarcoColors.success
                return cell

            default:
                let imageMirror = store.storage.tmdbImageMirror()
                let cell = makeValueCell(
                    title: "TMDB 图片镜像（可选）",
                    detail: imageMirror.isEmpty ? "官方直连（w1280/w500）" : imageMirror,
                    accessory: .disclosureIndicator
                )
                cell.detailTextLabel?.lineBreakMode = .byTruncatingMiddle
                cell.detailTextLabel?.textColor = imageMirror.isEmpty ? MarcoColors.secondaryText : MarcoColors.success
                return cell
            }

        case 3:
            let entry = Self.duoPosturePreviewModes[indexPath.row]
            let currentMode = PlaybackPreferences.normalizeDuoPosturePreviewMode(prefs.duoPosturePreviewMode)
            let cell = makeValueCell(
                title: entry.title,
                accessory: currentMode == entry.id ? .checkmark : .none
            )
            cell.accessibilityIdentifier = "marco.settings.duo_posture.\(entry.id)"
            return cell

        default:
            return makeValueCell(title: "清理海报与广告拦截缓存", detail: cacheSizeText, accessory: .disclosureIndicator)
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let tappedCell = tableView.cellForRow(at: indexPath)

        switch (indexPath.section, indexPath.row) {
        case (0, _):
            let modes: [AppThemeMode] = [.system, .light, .dark]
            store.applyThemeMode(modes[indexPath.row], animated: true)
            tableView.reloadData()

        case (1, 0):
            let orderVC = HomeSectionsOrderViewController(store: store)
            navigationController?.pushViewController(orderVC, animated: true)

        case (1, 1):
            let sheet = UIAlertController(title: "选择海报网格密度", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for item in Self.gridDensityLabels {
                sheet.addAction(UIAlertAction(title: item.title, style: .default) { [weak self] _ in
                    guard let self = self else { return }
                    self.store.storage.updatePreferences { $0.gridDensity = item.id }
                    NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
                    self.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (1, 2):
            let sheet = UIAlertController(title: "选择卡片副标题模式", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for item in Self.cardSubtitleLabels {
                sheet.addAction(UIAlertAction(title: item.title, style: .default) { [weak self] _ in
                    guard let self = self else { return }
                    self.store.storage.updatePreferences { $0.cardSubtitleMode = item.id }
                    NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
                    self.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case (2, 0):
            promptTmdbApiKey()

        case (2, 1):
            promptTmdbApiMirror()

        case (2, 2):
            promptTmdbImageMirror()

        case (3, let row):
            guard row >= 0 && row < Self.duoPosturePreviewModes.count else { break }
            let mode = Self.duoPosturePreviewModes[row].id
            store.savePlaybackPreferences { $0.duoPosturePreviewMode = mode }
            MarcoFormFactorPostureCoordinator.shared.applyUserPreviewMode(mode)
            MarcoHaptics.selection()
            tableView.reloadSections(IndexSet(integer: 3), with: .none)

        case (4, 0):
            StylizedTitleLogoService.shared.clearAllCaches()
            PosterImageLoader.shared.clearAllCaches { [weak self] in
                HeadlessMediaWebSniffer.clearAdBlockCache {
                    self?.refreshCacheSize()
                    self?.showMessage(title: "已清理", message: "海报磁盘缓存、艺术字标缓存与广告拦截规则缓存已清空。")
                }
            }

        default:
            break
        }
    }

    private func validatedMirrorBaseUrl(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return ""
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              let parsed = URL(string: trimmed),
              let host = parsed.host,
              !host.isEmpty
        else {
            return nil
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private func promptTmdbApiKey() {
        let hasKey = store.storage.hasTmdbApiKey
        let alert = UIAlertController(
            title: "个人 TMDB API Key（可选）",
            message: "可选填写个人 TMDB v3 API Key 以优先拉取高清官方 clearlogo 透明片名与分集剧照；密钥仅加密存储于系统 Keychain，留空也可免 Key 自动匹配。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = hasKey ? "已配置（重新输入以覆盖）" : "输入 TMDB v3 API Key"
            field.isSecureTextEntry = true
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if hasKey {
            alert.addAction(UIAlertAction(title: "清除", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                self.store.storage.saveTmdbApiKey("")
                TmdbNetworkCoordinator.shared.resetCircuitBreakers()
                StylizedTitleLogoService.shared.clearAllCaches()
                NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
                self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
            })
        }
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.store.storage.saveTmdbApiKey(raw)
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
            self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
        })
        present(alert, animated: true)
    }

    private func promptTmdbApiMirror() {
        let current = store.storage.tmdbApiMirror()
        let alert = UIAlertController(
            title: "TMDB API 镜像（可选）",
            message: "填写您自建的 TMDB API 反向代理根地址（留空恢复官方直连与 1.8s 自动熔断）。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "https://tmdb-api.example"
            field.text = current
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if !current.isEmpty {
            alert.addAction(UIAlertAction(title: "恢复官方直连", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                self.store.storage.setTmdbMirrors(
                    apiMirror: "",
                    imageMirror: self.store.storage.tmdbImageMirror()
                )
                TmdbNetworkCoordinator.shared.resetCircuitBreakers()
                StylizedTitleLogoService.shared.clearAllCaches()
                NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
                self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
            })
        }
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text ?? ""
            guard let normalized = self.validatedMirrorBaseUrl(raw) else {
                self.showMessage(
                    title: "镜像地址格式无效",
                    message: "请输入以 http:// 或 https:// 开头的完整镜像地址，或留空恢复官方直连。"
                )
                return
            }
            self.store.storage.setTmdbMirrors(
                apiMirror: normalized,
                imageMirror: self.store.storage.tmdbImageMirror()
            )
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
            self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
        })
        present(alert, animated: true)
    }

    private func promptTmdbImageMirror() {
        let current = store.storage.tmdbImageMirror()
        let alert = UIAlertController(
            title: "TMDB 图片镜像（可选）",
            message: "填写您自建的 TMDB 图片反向代理根地址以加速高清剧照与透明片名加载（留空恢复官方直连 w1280/w500）。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "https://tmdb-img.example"
            field.text = current
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if !current.isEmpty {
            alert.addAction(UIAlertAction(title: "恢复官方直连", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                self.store.storage.setTmdbMirrors(
                    apiMirror: self.store.storage.tmdbApiMirror(),
                    imageMirror: ""
                )
                TmdbNetworkCoordinator.shared.resetCircuitBreakers()
                StylizedTitleLogoService.shared.clearAllCaches()
                PosterImageLoader.shared.clearAllCaches { [weak self] in
                    self?.refreshCacheSize()
                }
                NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
                self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
            })
        }
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text ?? ""
            guard let normalized = self.validatedMirrorBaseUrl(raw) else {
                self.showMessage(
                    title: "镜像地址格式无效",
                    message: "请输入以 http:// 或 https:// 开头的完整镜像地址，或留空恢复官方直连。"
                )
                return
            }
            self.store.storage.setTmdbMirrors(
                apiMirror: self.store.storage.tmdbApiMirror(),
                imageMirror: normalized
            )
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
            PosterImageLoader.shared.clearAllCaches { [weak self] in
                self?.refreshCacheSize()
            }
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
            self.tableView.reloadSections(IndexSet(integer: 2), with: .none)
        })
        present(alert, animated: true)
    }
}

// MARK: - 9. 隐私空间（Auto-Lock Timeout + PIN Length + Biometrics + Lock/Unlock）

public final class PrivacySpaceSettingsViewController: MarcoBaseSettingsTableController {
    private static let autoLockSecondsKey = "marco_ios_privacy_autolock_sec"
    private static let pinLengthKey = "marco_ios_privacy_pin_length"

    private static let autoLockOptions: [(seconds: Int, label: String)] = [
        (0, "切入后台立即锁定"),
        (60, "1 分钟后自动锁定"),
        (300, "5 分钟后自动锁定"),
        (900, "15 分钟后自动锁定"),
        (-1, "仅手动锁定"),
    ]

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "隐私空间", store: store)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleSpaceOrStateChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSpaceOrStateChanged), name: .marcoStateDidChange, object: nil)
    }

    @objc private func handleSpaceOrStateChanged() {
        tableView.reloadData()
    }

    private var selectedAutoLockSeconds: Int {
        get {
            if store.storage.defaults.object(forKey: Self.autoLockSecondsKey) == nil { return 0 }
            return store.storage.defaults.integer(forKey: Self.autoLockSecondsKey)
        }
        set {
            store.storage.defaults.set(newValue, forKey: Self.autoLockSecondsKey)
        }
    }

    private var preferredPinLength: Int {
        get {
            let stored = store.storage.defaults.integer(forKey: Self.pinLengthKey)
            if stored == 6 { return 6 }
            if stored == 4 { return 4 }
            if store.storage.hasPrivacyPin() {
                return store.storage.privacyPinExpectedLength() >= 6 ? 6 : 4
            }
            return 4
        }
        set {
            store.storage.defaults.set(newValue, forKey: Self.pinLengthKey)
        }
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "独立空间配置同步"
        default: return "身份锁、自动锁定与生物识别"
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0:
            return "隐私空间拥有独立的外观主题、首页板块、播放解码、弹幕、网盘授权与片源列表；一键读取外部设置后，隐私空间内的后续修改仍完全独立，绝不影响外部空间。"
        default:
            return "五连击品牌 Logo 隐蔽切换：在首页左上角连续点击 5 次 Marco Movie 标志（1.8 秒内）即可唤起隐私空间验证；锁定后立即清空内存海报缓存并自动与 WebDAV 云端隔离。"
        }
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        default: return 5
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let cell = makeSubtitleCell(
                title: "一键读取外部空间设置",
                subtitle: "读取外部外观、首页板块、播放、弹幕、网盘授权与 TMDB，或克隆片源副本",
                accessory: .disclosureIndicator
            )
            cell.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
            cell.textLabel?.font = MarcoTypography.bodySemibold
            cell.textLabel?.textColor = MarcoColors.ratingGold
            cell.imageView?.image = MarcoSymbols.image(
                "square.and.arrow.down",
                pointSize: 18,
                weight: .semibold,
                hierarchicalColor: MarcoColors.ratingGold
            )
            cell.imageView?.tintColor = MarcoColors.ratingGold
            return cell
        }

        switch indexPath.row {
        case 0:
            let title = store.isPrivacySpaceUnlocked ? "立即锁定隐私空间" : "解锁进入隐私空间"
            let detail = store.isPrivacySpaceUnlocked ? "当前已解锁" : "当前已锁定"
            let cell = makeValueCell(title: title, detail: detail, accessory: .disclosureIndicator)
            cell.detailTextLabel?.textColor = store.isPrivacySpaceUnlocked ? MarcoColors.ratingGold : MarcoColors.secondaryText
            return cell
        case 1:
            let autoLabel = Self.autoLockOptions.first(where: { $0.seconds == selectedAutoLockSeconds })?.label ?? "切入后台立即锁定"
            return makeValueCell(title: "自动锁定超时", detail: autoLabel, accessory: .disclosureIndicator)
        case 2:
            return makeValueCell(title: "PIN 密码位数", detail: "\(preferredPinLength) 位数字", accessory: .disclosureIndicator)
        case 3:
            let hasPin = store.storage.hasPrivacyPin()
            return makeValueCell(
                title: hasPin ? "修改 PBKDF2 PIN 密码" : "设置 PBKDF2 PIN 密码",
                detail: hasPin ? "已设置" : "未设置",
                accessory: .disclosureIndicator
            )
        default:
            let bio = BiometricPrivacyAuth.availableBiometry()
            return makeToggleCell(
                title: "使用 \(bio.displayName) 快速解锁",
                subtitle: bio == .none ? "当前设备未启用生物识别" : "验证 PIN 时自动触发 \(bio.displayName)",
                isOn: store.isBiometricUnlockEnabled && bio != .none
            ) { [weak self] on in
                self?.store.isBiometricUnlockEnabled = on
            }
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let tappedCell = tableView.cellForRow(at: indexPath)

        if indexPath.section == 0 {
            MarcoHaptics.selection()
            store.presentImportOuterSettingsSheet(from: self, sourceView: tappedCell) { [weak self] _ in
                self?.tableView.reloadData()
            }
            return
        }

        guard indexPath.section == 1 else { return }

        switch indexPath.row {
        case 0:
            if store.isPrivacySpaceUnlocked {
                store.lockPrivacySpace()
                tableView.reloadData()
            } else {
                store.promptUnlockPrivacySpace(from: self) { [weak self] _ in
                    self?.tableView.reloadData()
                }
            }

        case 1:
            let sheet = UIAlertController(title: "隐私空间自动锁定超时", message: nil, preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for opt in Self.autoLockOptions {
                sheet.addAction(UIAlertAction(title: opt.label, style: .default) { [weak self] _ in
                    self?.selectedAutoLockSeconds = opt.seconds
                    self?.tableView.reloadData()
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case 2:
            let sheet = UIAlertController(title: "选择 PIN 密码长度", message: "更换位数后将引导重新设置 PBKDF2 PIN 密码。", preferredStyle: .actionSheet)
            anchorActionSheet(sheet, to: tappedCell)
            for len in [4, 6] {
                sheet.addAction(UIAlertAction(title: "\(len) 位数字 PIN", style: .default) { [weak self] _ in
                    guard let self = self else { return }
                    self.preferredPinLength = len
                    self.tableView.reloadData()
                    if self.store.storage.hasPrivacyPin() {
                        self.presentPinSetup(length: len)
                    }
                })
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, animated: true)

        case 3:
            presentPinSetup(length: preferredPinLength)

        default:
            break
        }
    }

    private func presentPinSetup(length: Int) {
        PrivacyPinViewController.present(
            from: self,
            mode: .setup,
            pinLength: length,
            allowsBiometrics: false,
            autoPromptBiometrics: false
        ) { [weak self] result in
            guard let self = self else { return }
            if case .created(let pin) = result {
                try? self.store.storage.setPrivacyPin(pin)
                self.tableView.reloadData()
                self.showMessage(title: "PIN 已更新", message: "\(length) 位隐私密码已采用 PBKDF2-SHA256 加密存入 Keychain。")
            }
        }
    }
}

// MARK: - 10. 检查更新与关于

public final class AboutAndUpdateSettingsViewController: MarcoBaseSettingsTableController {
    private var updateStatusText = "点击检查 GitHub Releases 最新版本"

    public init(store: AppStateStore = .shared) {
        super.init(pageTitle: "关于与检查更新", store: store)
    }

    private var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.8.0"
    }

    private var currentBuildNumber: Int {
        if let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, let n = Int(raw) {
            return n
        }
        return 107
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "应用版本与更新通道"
        case 1: return "旧版 Flutter 数据无损迁移摘要"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 1 else { return nil }
        return "免责与合规工具声明（GPL-3.0）：本应用为纯原生 UIKit 本地播放器与媒体库客户端，不内置、不提供、不托管任何影视内容或片源。"
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                let c = makeValueCell(
                    title: "Marco Movie iOS / iPadOS 原生版",
                    detail: "v\(currentVersionString) (\(currentBuildNumber))"
                )
                c.selectionStyle = .none
                return c
            }
            return makeSubtitleCell(title: "检查版本更新", subtitle: updateStatusText, accessory: .disclosureIndicator)

        default:
            let report = store.lastMigrationReport
            let summary: String
            if let r = report, r.performed {
                summary = "已自动迁移：\(r.subscriptionsMigrated) 订阅 · \(r.watchHistoryMigrated) 历史 · \(r.favoritesMigrated) 收藏 · \(r.credentialsMigrated) 密钥凭证 · \(r.downloadsMigrated) 离线记录"
            } else {
                summary = "已完成首次启动检测，老版本订阅、收藏、网盘及 WebDAV 凭证均无缝保留。"
            }
            let c = makeSubtitleCell(title: "覆盖升级无损迁移引擎", subtitle: summary)
            c.selectionStyle = .none
            return c
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 0 && indexPath.row == 1 else { return }
        checkUpdatesNow()
    }

    private func checkUpdatesNow() {
        updateStatusText = "正在查询 updates/ios.json…"
        tableView.reloadData()
        let ver = currentVersionString
        let build = currentBuildNumber
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let outcome = try await self.store.appUpdateService.checkForUpdate(
                    currentVersion: ver,
                    currentBuild: build
                )
                switch outcome.relation {
                case .updateAvailable:
                    self.updateStatusText = "发现新版本 v\(outcome.release.version) (\(outcome.release.buildNumber))"
                    self.tableView.reloadData()
                    self.presentUpdatePrompt(outcome.release)
                case .upToDate, .aheadOfChannel:
                    self.updateStatusText = "当前已是最新版本 v\(ver) (\(build))"
                    self.tableView.reloadData()
                }
            } catch {
                self.updateStatusText = "检查失败：\(error.localizedDescription)"
                self.tableView.reloadData()
            }
        }
    }

    private func presentUpdatePrompt(_ release: AppUpdateRelease) {
        let alert = UIAlertController(
            title: "发现新版本 v\(release.version)",
            message: release.releaseNotes.isEmpty ? "包含最新性能优化与功能修复。" : release.releaseNotes,
            preferredStyle: .alert
        )
        if !release.downloadUrl.isEmpty,
           let encoded = release.downloadUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let trollUrl = URL(string: "apple-magnifier://install?url=\(encoded)"),
           UIApplication.shared.canOpenURL(trollUrl)
        {
            alert.addAction(UIAlertAction(title: "通过 TrollStore 安装", style: .default) { _ in
                UIApplication.shared.open(trollUrl)
            })
        }
        if let directUrl = URL(string: release.downloadUrl) {
            alert.addAction(UIAlertAction(title: "浏览器下载 IPA", style: .default) { _ in
                UIApplication.shared.open(directUrl)
            })
        }
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        present(alert, animated: true)
    }
}
