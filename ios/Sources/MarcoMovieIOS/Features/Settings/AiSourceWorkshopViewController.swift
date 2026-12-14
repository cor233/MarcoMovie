// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — AI Multi-Format Source Builder Workshop (4-Stage Ingest / AI Extract / 6-Way Probe / Synthesize)

import Foundation
import MarcoIOSCore
import UIKit
import UniformTypeIdentifiers

public final class AiSourceWorkshopViewController: MarcoBaseSettingsTableController, UIDocumentPickerDelegate {
    private let onDismissed: (() -> Void)?
    private lazy var builderService = AiMultiFormatSourceBuilderService(
        aiService: store.aiService,
        storage: store.storage,
        cmsClient: store.cmsClient
    )

    private var lastIngestResult: AiWorkshopIngestResult?
    private var probedCandidates: [AiWorkshopProbedCandidate] = []
    private var isRunningPipeline: Bool = false
    private var isReprobing: Bool = false
    private var isSynthesizing: Bool = false
    private var pipelineStatusSummary: String = "尚未导入素材 · 支持选择多格式文件或粘贴配置"
    private var pipelineDetailSummary: String = "流水线：沙盒脚本物化 → AI 语义提取 → 6 路并发探活排序 → 合成导入"
    private var pipelineTask: Task<Void, Never>?

    public init(
        store: AppStateStore = .shared,
        onDismissed: (() -> Void)? = nil
    ) {
        self.onDismissed = onDismissed
        super.init(pageTitle: "AI 多格式智能造源工坊", store: store)
    }

    deinit {
        pipelineTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStateOrPrivacyDidChange),
            name: .marcoPrivacyDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStateOrPrivacyDidChange),
            name: .marcoStateDidChange,
            object: nil
        )
        if presentingViewController != nil, navigationController?.viewControllers.first === self {
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: "完成",
                style: .done,
                target: self,
                action: #selector(handleModalDoneTapped)
            )
        }
    }

    @objc private func handleModalDoneTapped() {
        let cb = onDismissed
        dismiss(animated: true) {
            cb?()
        }
    }

    @objc private func handleStateOrPrivacyDidChange() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    override func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        presentAlertSafely(alert)
    }

    // MARK: - Formatting Helpers

    private static func shortBadge(for kind: AiWorkshopCandidateKind) -> String {
        switch kind {
        case .pythonScript: return "Python"
        case .jsScript: return "JS"
        case .drpyRule: return "DRPY"
        case .vodSite: return "VOD"
        case .livePlaylist: return "直播"
        case .remoteConfigUrl: return "配置"
        }
    }

    private var selectedCandidateCount: Int {
        probedCandidates.filter { $0.candidate.selected }.count
    }

    private var reachableCandidateCount: Int {
        probedCandidates.filter { $0.outcome.reachable }.count
    }

    private func ensureUnlockedAndAllowed() -> Bool {
        guard store.isAiLabUnlocked else {
            promptAiLabPasscodeUnlock { [weak self] in
                self?.tableView.reloadData()
            }
            return false
        }
        guard !store.isPrivacySpaceUnlocked else {
            showMessage(
                title: "隐私空间已熔断",
                message: "隐私空间解锁期间，为保护观影隐私已禁用 AI 造源工坊与外部网络探活。"
            )
            return false
        }
        return true
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int { 4 }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "导入多格式素材（支持 .zip / .py / .js / .json / .txt / .m3u / .md）"
        case 1: return "AI 处理流水线状态"
        case 2: return "6 路并发探活优选候选（点击勾选/取消）"
        case 3: return "一键合成并导入 MarcoMovie"
        default: return nil
        }
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 0 {
            guard store.isPrivacySpaceUnlocked else { return nil }
            return "隐私空间安全硬熔断生效中：当前处于隐私空间，AI 造源工坊的语义提取与网络探活已被强制拦截。"
        }
        if section == 2 && !probedCandidates.isEmpty {
            return "已按可达性与延迟自动排序（并发上限 \(AiMultiFormatSourceBuilderService.maxProbeConcurrency) 路）。点击任意候选条目可切换勾选状态。"
        }
        return nil
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return 1
        case 2: return probedCandidates.isEmpty ? 1 : (probedCandidates.count + 1)
        case 3: return 1
        default: return 0
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let unlocked = store.isAiLabUnlocked

        switch indexPath.section {
        case 0:
            if indexPath.row == 0 {
                let cell = makeSubtitleCell(
                    title: isRunningPipeline ? "正在解析与 6 路并发探活…" : "选择本地文件（支持多选）",
                    subtitle: unlocked
                        ? "自动解包 .zip 并物化 .py / .js 沙盒脚本，提取影视、直播与订阅候选"
                        : "需先输入 Ed25519 口令解锁 AI 实验室",
                    accessory: .disclosureIndicator
                )
                cell.accessibilityIdentifier = "marco.settings.ai.workshop.pick_files"
                if !unlocked { applyAiLockedRowAppearance(to: cell) }
                return cell
            } else {
                let cell = makeSubtitleCell(
                    title: "粘贴文本 / Markdown / JSON / M3U",
                    subtitle: unlocked
                        ? "支持自由笔记、接口清单、M3U 直播列表或 JSON 订阅片段，AI 自动结构化提炼"
                        : "需先输入 Ed25519 口令解锁 AI 实验室",
                    accessory: .disclosureIndicator
                )
                cell.accessibilityIdentifier = "marco.settings.ai.workshop.paste_text"
                if !unlocked { applyAiLockedRowAppearance(to: cell) }
                return cell
            }

        case 1:
            let cell = makeSubtitleCell(
                title: pipelineStatusSummary,
                subtitle: pipelineDetailSummary,
                accessory: .none
            )
            cell.selectionStyle = .none
            cell.accessibilityIdentifier = "marco.settings.ai.workshop.pipeline_status"
            return cell

        case 2:
            if probedCandidates.isEmpty {
                let empty = makeSubtitleCell(
                    title: isRunningPipeline ? "正在执行 6 路并发探活…" : "暂无探活候选源",
                    subtitle: "请先在上方选择本地文件或粘贴配置文本启动 4 阶段造源流水线",
                    accessory: .none
                )
                empty.selectionStyle = .none
                empty.textLabel?.textColor = MarcoColors.secondaryText
                return empty
            }
            if indexPath.row < probedCandidates.count {
                let item = probedCandidates[indexPath.row]
                let cand = item.candidate
                let outcome = item.outcome
                let badge = Self.shortBadge(for: cand.kind)
                let countPart = outcome.itemCount > 0 ? " · \(outcome.itemCount) 项" : ""
                let sourcePart = cand.sourceFileName.isEmpty ? "" : " · \(cand.sourceFileName)"
                let errorPart: String = {
                    guard !outcome.reachable, let err = outcome.errorDetail, !err.isEmpty else { return "" }
                    return "\n\(err)"
                }()
                let subtitle = "[\(badge)] \(outcome.latencyMs)ms · \(outcome.statusLabel)\(countPart)\(sourcePart)\(errorPart)"
                let cell = makeSubtitleCell(
                    title: cand.name.isEmpty ? cand.key : cand.name,
                    subtitle: subtitle,
                    accessory: cand.selected ? .checkmark : .none
                )
                cell.tintColor = MarcoColors.accentTint
                if !outcome.reachable {
                    cell.textLabel?.textColor = MarcoColors.secondaryText
                }
                if !unlocked { applyAiLockedRowAppearance(to: cell) }
                return cell
            }
            let reprobeCell = makeValueCell(
                title: isReprobing ? "正在重新 6 路并发探活测速…" : "重新 6 路并发探活测速",
                detail: "\(reachableCandidateCount)/\(probedCandidates.count) 可达",
                accessory: .disclosureIndicator
            )
            reprobeCell.accessibilityIdentifier = "marco.settings.ai.workshop.reprobe"
            if unlocked {
                reprobeCell.textLabel?.textColor = MarcoColors.accentTint
            } else {
                applyAiLockedRowAppearance(to: reprobeCell)
            }
            return reprobeCell

        default:
            let selectedCount = selectedCandidateCount
            let subtitle: String
            if !unlocked {
                subtitle = "需先输入 Ed25519 口令解锁 AI 实验室"
            } else if isSynthesizing {
                subtitle = "正在合成 MarcoMovie JSON 订阅并刷新片源配置…"
            } else if selectedCount > 0 {
                subtitle = "已勾选 \(selectedCount) 个候选源，将合成自有 MarcoMovie JSON 订阅并立即导入生效"
            } else {
                subtitle = "请先导入素材并至少勾选 1 个候选源后再合成导入"
            }
            let cell = makeSubtitleCell(
                title: "一键合成自有 MarcoMovie 源并导入生效",
                subtitle: subtitle,
                accessory: .disclosureIndicator
            )
            cell.accessibilityIdentifier = "marco.settings.ai.workshop.synthesize_import"
            if !unlocked {
                applyAiLockedRowAppearance(to: cell)
            } else if selectedCount > 0 {
                cell.textLabel?.textColor = MarcoColors.accentTint
            } else {
                cell.textLabel?.textColor = MarcoColors.secondaryText
            }
            return cell
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch indexPath.section {
        case 0:
            guard ensureUnlockedAndAllowed() else { return }
            guard !isRunningPipeline && !isReprobing && !isSynthesizing else {
                showMessage(title: "任务进行中", message: "当前造源流水线正在运行，请稍候完成。")
                return
            }
            if indexPath.row == 0 {
                presentMultiFormatDocumentPicker()
            } else {
                promptPasteSourceText()
            }

        case 2:
            guard !probedCandidates.isEmpty else { return }
            guard ensureUnlockedAndAllowed() else { return }
            if indexPath.row < probedCandidates.count {
                probedCandidates[indexPath.row].candidate.selected.toggle()
                MarcoHaptics.selection()
                refreshPipelineSummaryFromCurrentState()
                tableView.reloadRows(at: [indexPath], with: .none)
                tableView.reloadSections(IndexSet([1, 3]), with: .none)
            } else {
                triggerReprobeCandidates()
            }

        case 3:
            guard ensureUnlockedAndAllowed() else { return }
            promptSynthesizeAndImport()

        default:
            break
        }
    }

    // MARK: - Stage 1 Input Pickers

    private func presentMultiFormatDocumentPicker() {
        var contentTypes: [UTType] = [.item, .zip, .json, .plainText]
        for ext in ["py", "js", "cjs", "m3u", "m3u8", "md", "txt"] {
            if let ut = UTType(filenameExtension: ext), !contentTypes.contains(ut) {
                contentTypes.append(ut)
            }
        }
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: false
        )
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard ensureUnlockedAndAllowed() else { return }

        var loadedFiles: [AiSourceWorkshopInputFile] = []
        loadedFiles.reserveCapacity(urls.count)
        for url in urls {
            let secured = url.startAccessingSecurityScopedResource()
            defer {
                if secured {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
                loadedFiles.append(
                    AiSourceWorkshopInputFile(
                        fileName: name.isEmpty ? "uploaded_source.txt" : name,
                        data: data
                    )
                )
            }
        }

        guard !loadedFiles.isEmpty else {
            showMessage(title: "未读取到有效文件", message: "所选文件为空或无读取权限，请重新选择。")
            return
        }
        runWorkshopPipeline(files: loadedFiles, pastedText: "")
    }

    private func promptPasteSourceText() {
        let alert = UIAlertController(
            title: "粘贴文本 / Markdown / JSON / M3U",
            message: "可在下方直接粘贴单行内容，或点击「从剪贴板导入」一键读取多行 Markdown / JSON / M3U 完整文本。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "粘贴接口链接、JSON、M3U 或说明文本"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "从剪贴板导入", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let clip = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clip.isEmpty else {
                self.showMessage(title: "剪贴板为空", message: "请先复制文本、Markdown、JSON 或 M3U 内容后再试。")
                return
            }
            self.runWorkshopPipeline(files: [], pastedText: clip)
        })
        alert.addAction(UIAlertAction(title: "开始解析与探活", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else {
                self.showMessage(title: "内容为空", message: "请输入或从剪贴板导入有效内容。")
                return
            }
            self.runWorkshopPipeline(files: [], pastedText: raw)
        })
        presentAlertSafely(alert)
    }

    // MARK: - Stage 1-3 Pipeline Execution

    private func runWorkshopPipeline(files: [AiSourceWorkshopInputFile], pastedText: String) {
        guard ensureUnlockedAndAllowed() else { return }

        pipelineTask?.cancel()
        isRunningPipeline = true
        probedCandidates = []
        lastIngestResult = nil

        let inputLabel: String = {
            if !files.isEmpty {
                return "\(files.count) 个本地文件"
            }
            return "粘贴文本（\(pastedText.count) 字）"
        }()
        pipelineStatusSummary = "阶段 1/3：正在解包与物化沙盒脚本（\(inputLabel)）…"
        pipelineDetailSummary = "正在提取 .zip / .py / .js / .json / .m3u / .md 并执行 AI 语义结构化识别…"
        tableView.reloadData()

        let isPriv = store.isPrivacySpaceUnlocked
        let builder = builderService
        pipelineTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let ingest = try await builder.ingestAndMaterialize(
                    files: files,
                    pastedText: pastedText,
                    enableAiSemanticExtraction: true,
                    isPrivateSpace: isPriv
                )
                guard !Task.isCancelled else { return }
                self.lastIngestResult = ingest

                if ingest.candidates.isEmpty {
                    self.isRunningPipeline = false
                    self.pipelineStatusSummary = "未识别到可用候选源"
                    self.pipelineDetailSummary = "已物化 \(ingest.materializedScriptPaths.count) 个沙盒脚本，但未发现有效影视片源、直播或配置订阅。"
                    self.tableView.reloadData()
                    self.showMessage(title: "未发现候选源", message: self.pipelineDetailSummary)
                    return
                }

                let aiTag = ingest.usedAiSemanticExtraction ? "AI 语义提取已启用" : "本地规则提取"
                self.pipelineStatusSummary = "阶段 3/3：正在 6 路并发探活 \(ingest.candidates.count) 个候选源…"
                self.pipelineDetailSummary = "\(ingest.extractedSummary) · \(aiTag)"
                self.tableView.reloadSections(IndexSet([1, 2]), with: .none)

                let probed = try await builder.probeCandidatesConcurrently(
                    ingest.candidates,
                    maxConcurrency: AiMultiFormatSourceBuilderService.maxProbeConcurrency,
                    isPrivateSpace: isPriv
                )
                guard !Task.isCancelled else { return }
                self.probedCandidates = probed
                self.isRunningPipeline = false
                self.refreshPipelineSummaryFromCurrentState()
                MarcoHaptics.success()
                self.tableView.reloadData()
            } catch is CancellationError {
                self.isRunningPipeline = false
                if self.isViewLoaded {
                    self.tableView.reloadData()
                }
            } catch {
                self.isRunningPipeline = false
                let msg = AiService.redactSecret(error.localizedDescription)
                self.pipelineStatusSummary = "造源流水线执行失败"
                self.pipelineDetailSummary = msg
                MarcoHaptics.error()
                if self.isViewLoaded {
                    self.tableView.reloadData()
                    self.showMessage(title: "AI 造源解析失败", message: msg)
                }
            }
        }
    }

    private func triggerReprobeCandidates() {
        guard !isRunningPipeline && !isReprobing && !isSynthesizing else { return }
        guard !probedCandidates.isEmpty else { return }
        guard ensureUnlockedAndAllowed() else { return }

        pipelineTask?.cancel()
        isReprobing = true
        let candidates = probedCandidates.map(\.candidate)
        pipelineStatusSummary = "正在重新 6 路并发探活 \(candidates.count) 个候选源…"
        tableView.reloadSections(IndexSet([1, 2]), with: .none)

        let isPriv = store.isPrivacySpaceUnlocked
        let builder = builderService
        pipelineTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let reprobed = try await builder.probeCandidatesConcurrently(
                    candidates,
                    maxConcurrency: AiMultiFormatSourceBuilderService.maxProbeConcurrency,
                    isPrivateSpace: isPriv
                )
                guard !Task.isCancelled else { return }
                self.probedCandidates = reprobed
                self.isReprobing = false
                self.refreshPipelineSummaryFromCurrentState()
                MarcoHaptics.success()
                self.tableView.reloadData()
            } catch is CancellationError {
                self.isReprobing = false
                if self.isViewLoaded {
                    self.tableView.reloadData()
                }
            } catch {
                self.isReprobing = false
                let msg = AiService.redactSecret(error.localizedDescription)
                MarcoHaptics.error()
                if self.isViewLoaded {
                    self.tableView.reloadData()
                    self.showMessage(title: "重新探活失败", message: msg)
                }
            }
        }
    }

    private func refreshPipelineSummaryFromCurrentState() {
        guard let ingest = lastIngestResult else { return }
        let total = probedCandidates.count
        let healthy = reachableCandidateCount
        let selected = selectedCandidateCount
        let aiTag = ingest.usedAiSemanticExtraction ? "AI 语义提取" : "规则解析"
        pipelineStatusSummary = "探活完成：\(healthy)/\(total) 可达 · 已勾选 \(selected) 项"
        pipelineDetailSummary = "沙盒物化脚本 \(ingest.materializedScriptPaths.count) 个 · \(aiTag) · 6 路并发测速优选完成"
    }

    // MARK: - Stage 4 Synthesis & Import

    private func promptSynthesizeAndImport() {
        guard !isRunningPipeline && !isReprobing && !isSynthesizing else {
            showMessage(title: "请稍候", message: "请等待当前解析或探活任务完成后再合成导入。")
            return
        }
        guard let ingest = lastIngestResult, selectedCandidateCount > 0 else {
            showMessage(title: "未勾选候选源", message: "请先导入素材并至少勾选 1 个候选源。")
            return
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM-dd HH:mm"
        let defaultName = "AI 造源工坊 \(df.string(from: Date()))"

        let alert = UIAlertController(
            title: "合成并导入 MarcoMovie",
            message: "将为已勾选的 \(selectedCandidateCount) 个候选源生成自有 MarcoMovie JSON 订阅，并立即写入本地配置生效。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "订阅名称"
            field.text = defaultName
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "合成并导入", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let chosen = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let subName = chosen.isEmpty ? defaultName : chosen
            self.executeSynthesizeAndImport(subscriptionName: subName, sandboxDirectory: ingest.sandboxDirectory)
        })
        presentAlertSafely(alert)
    }

    private func executeSynthesizeAndImport(subscriptionName: String, sandboxDirectory: URL) {
        guard ensureUnlockedAndAllowed() else { return }
        isSynthesizing = true
        tableView.reloadSections(IndexSet(integer: 3), with: .none)

        do {
            let result = try builderService.synthesizeAndImport(
                probedCandidates: probedCandidates,
                subscriptionName: subscriptionName,
                sandboxDirectory: sandboxDirectory,
                isPrivateSpace: store.isPrivacySpaceUnlocked
            )
            isSynthesizing = false
            store.reloadConfig(postNotification: true)
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: store)
            store.scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
            MarcoHaptics.success()

            pipelineStatusSummary = "已合成导入「\(result.subscriptionName)」"
            pipelineDetailSummary = "影视片源 \(result.siteCount) 个 · 直播源 \(result.liveCount) 个 · 沙盒脚本 \(result.sandboxScriptPaths.count) 个"
            tableView.reloadData()

            showMessage(
                title: "合成并导入成功",
                message: "订阅名称：\(result.subscriptionName)\n导入片源：\(result.siteCount) 个\n导入直播：\(result.liveCount) 个\n沙盒脚本：\(result.sandboxScriptPaths.count) 个\n配置文件：\(result.outputFileUrl.lastPathComponent)\n\n新片源已立即同步生效，可前往首页或片源切换中使用。"
            )
        } catch {
            isSynthesizing = false
            let msg = AiService.redactSecret(error.localizedDescription)
            MarcoHaptics.error()
            tableView.reloadSections(IndexSet(integer: 3), with: .none)
            showMessage(title: "合成导入失败", message: msg)
        }
    }
}
