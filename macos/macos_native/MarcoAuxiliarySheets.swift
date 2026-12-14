// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreFoundation
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Import Config Sheet

@MainActor
struct MarcoImportConfigSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  private enum ImportMode: String, CaseIterable, Identifiable {
    case url
    case text
    case file

    var id: String { rawValue }

    var title: String {
      switch self {
      case .url: return "订阅链接"
      case .text: return "粘贴内容"
      case .file: return "本地文件"
      }
    }
  }

  @State private var mode: ImportMode = .url
  @State private var urlText = ""
  @State private var rawText = ""
  @State private var selectedFilePath = ""
  @State private var selectedFileText = ""
  @State private var stagedTempFilePath = ""
  @State private var nameText = ""
  @State private var groupText = "默认分组"
  @State private var isPrivate = false
  @State private var isSubmitting = false

  private var canSubmit: Bool {
    guard !isSubmitting else { return false }
    switch mode {
    case .url:
      return !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .text:
      return !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .file:
      return !selectedFileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !stagedTempFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("导入配置源", systemImage: "plus.circle.fill")
          .font(.headline)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(18)

      Divider()

      VStack(alignment: .leading, spacing: 16) {
        Picker("导入方式", selection: $mode) {
          ForEach(ImportMode.allCases) { item in
            Text(item.title).tag(item)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()

        switch mode {
        case .url:
          VStack(alignment: .leading, spacing: 6) {
            Text("配置源订阅地址")
              .font(.subheadline.weight(.medium))
            TextField("输入 HTTP / HTTPS 订阅链接（支持单仓与多仓）", text: $urlText)
              .textFieldStyle(.roundedBorder)
            Text("支持标准 JSON、TVBox 接口与多仓配置源。")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        case .text:
          VStack(alignment: .leading, spacing: 6) {
            Text("粘贴 JSON / 配置文本")
              .font(.subheadline.weight(.medium))
            TextEditor(text: $rawText)
              .font(.system(size: 12, design: .monospaced))
              .frame(height: 150)
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
              )
          }
        case .file:
          VStack(alignment: .leading, spacing: 10) {
            Text("选择本地配置文件")
              .font(.subheadline.weight(.medium))
            HStack(spacing: 10) {
              TextField("尚未选择文件", text: $selectedFilePath)
                .textFieldStyle(.roundedBorder)
                .disabled(true)
              Button("浏览文件…") {
                openLocalConfigPanel()
              }
              .buttonStyle(.bordered)
            }
            Text("支持本地 JSON、纯文本、M3U 或 ZIP 配置文件，直接读取解析而不上传。")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }

        Divider()

        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
          GridRow {
            Text("备注名称")
              .foregroundStyle(.secondary)
            TextField("可选，留空自动识别", text: $nameText)
              .textFieldStyle(.roundedBorder)
          }
          GridRow {
            Text("所属分组")
              .foregroundStyle(.secondary)
            TextField("默认分组", text: $groupText)
              .textFieldStyle(.roundedBorder)
          }
          GridRow {
            Text("空间归属")
              .foregroundStyle(.secondary)
            Toggle("导入至隐私空间（仅解锁隐私空间后可见）", isOn: $isPrivate)
              .toggleStyle(.checkbox)
          }
        }
      }
      .padding(20)

      Spacer(minLength: 0)

      Divider()

      HStack {
        Button {
          dismiss()
          store.showEmbyConnectSheet = true
        } label: {
          Label("连接 Emby 媒体库…", systemImage: "server.rack")
        }
        .buttonStyle(.borderless)

        Spacer()

        Button("取消") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button {
          submitImport()
        } label: {
          if isSubmitting {
            ProgressView().controlSize(.small)
          } else {
            Text("导入配置源")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSubmit)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 540, height: 470)
    .onAppear {
      if store.privacyStatus.unlocked {
        isPrivate = true
      }
    }
    .onDisappear {
      if !isSubmitting {
        cleanupStagedTempFile()
      }
    }
  }

  private func cleanupStagedTempFile() {
    let path = stagedTempFilePath
    stagedTempFilePath = ""
    guard !path.isEmpty else { return }
    try? FileManager.default.removeItem(atPath: path)
  }

  private func openLocalConfigPanel() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.json, .plainText, .zip, .data]
    panel.message = "选择本地 JSON / 文本 / ZIP 配置源文件"
    if panel.runModal() == .OK, let url = panel.url {
      cleanupStagedTempFile()
      selectedFileText = ""
      let accessed = url.startAccessingSecurityScopedResource()
      defer {
        if accessed {
          url.stopAccessingSecurityScopedResource()
        }
      }
      let ext = url.pathExtension.lowercased()
      let textExtensions: Set<String> = ["json", "txt", "m3u", "m3u8"]
      do {
        let data = try Data(contentsOf: url)
        if textExtensions.contains(ext) {
          let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
              CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
          )
          guard let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
          }
          selectedFileText = decoded
          rawText = decoded
          selectedFilePath = url.path
        } else {
          let safeName = "\(UUID().uuidString)-\(url.lastPathComponent)"
          let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
          try data.write(to: tempUrl, options: .atomic)
          stagedTempFilePath = tempUrl.path
          selectedFilePath = url.path
        }
        if nameText.isEmpty {
          nameText = url.deletingPathExtension().lastPathComponent
        }
      } catch {
        selectedFilePath = ""
        selectedFileText = ""
        cleanupStagedTempFile()
        store.showToast("读取本地配置文件失败：\(error.localizedDescription)", isError: true)
      }
    }
  }

  private func submitImport() {
    isSubmitting = true
    let group = groupText.trimmingCharacters(in: .whitespacesAndNewlines)
    let finalGroup = group.isEmpty ? "默认分组" : group
    let finalName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
    let effectiveUrl = mode == .url ? urlText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    let effectiveRawText: String
    let effectiveFilePath: String
    switch mode {
    case .url:
      effectiveRawText = ""
      effectiveFilePath = ""
    case .text:
      effectiveRawText = rawText
      effectiveFilePath = ""
    case .file:
      if !selectedFileText.isEmpty {
        effectiveRawText = selectedFileText
        effectiveFilePath = ""
      } else {
        effectiveRawText = ""
        effectiveFilePath = stagedTempFilePath
      }
    }
    Task {
      let ok = await store.importConfig(
        url: effectiveUrl,
        rawText: effectiveRawText,
        filePath: effectiveFilePath,
        group: finalGroup,
        isPrivate: isPrivate,
        name: finalName
      )
      isSubmitting = false
      if ok {
        cleanupStagedTempFile()
        dismiss()
      }
    }
  }
}

// MARK: - 2. Emby Connect Sheet

@MainActor
struct MarcoEmbyConnectSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  @State private var useHttps = true
  @State private var host = ""
  @State private var port = ""
  @State private var subPath = ""
  @State private var username = ""
  @State private var password = ""
  @State private var label = ""
  @State private var group = "媒体库"
  @State private var isPrivate = false
  @State private var isConnecting = false

  private var canConnect: Bool {
    !isConnecting
      && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("连接 Emby 媒体库", systemImage: "server.rack")
          .font(.headline)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(18)

      Divider()

      Form {
        Section("服务器地址") {
          Picker("传输协议", selection: $useHttps) {
            Text("HTTPS").tag(true)
            Text("HTTP").tag(false)
          }
          .pickerStyle(.segmented)
          .onChange(of: useHttps) { _, nextHttps in
            let trimmed = port.trimmingCharacters(in: .whitespacesAndNewlines)
            if nextHttps && trimmed == "8096" {
              port = ""
            } else if !nextHttps && trimmed == "443" {
              port = ""
            }
          }

          TextField("主机地址", text: $host, prompt: Text("例如：media.local 或完整 https:// 域名"))
          TextField("端口", text: $port, prompt: Text(useHttps ? "留空默认 443（HTTPS 常见 443 / 8920）" : "留空默认 8096"))
          TextField("子路径（可选）", text: $subPath, prompt: Text("例如：/emby，无则留空"))
        }

        Section("账号凭据") {
          TextField("用户名", text: $username)
          SecureField("密码", text: $password)
        }

        Section("显示与分组") {
          TextField("自定义名称（可选）", text: $label, prompt: Text("例如：客厅 Emby"))
          TextField("分组", text: $group)
          Toggle("保存至隐私空间", isOn: $isPrivate)
        }
      }
      .formStyle(.grouped)

      Divider()

      HStack {
        Spacer()
        Button("取消") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button {
          submitConnect()
        } label: {
          if isConnecting {
            ProgressView().controlSize(.small)
          } else {
            Text("连接媒体库")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canConnect)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 500, height: 520)
    .onAppear {
      if store.privacyStatus.unlocked {
        isPrivate = true
      }
    }
  }

  private func submitConnect() {
    isConnecting = true
    let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
    Task {
      let ok = await store.connectEmby(
        useHttps: useHttps,
        host: host.trimmingCharacters(in: .whitespacesAndNewlines),
        port: trimmedPort.isEmpty ? (useHttps ? "443" : "8096") : trimmedPort,
        path: subPath.trimmingCharacters(in: .whitespacesAndNewlines),
        username: username.trimmingCharacters(in: .whitespacesAndNewlines),
        password: password,
        group: trimmedGroup.isEmpty ? "媒体库" : trimmedGroup,
        isPrivate: isPrivate,
        label: label.trimmingCharacters(in: .whitespacesAndNewlines)
      )
      isConnecting = false
      if ok {
        dismiss()
      }
    }
  }
}

// MARK: - 3. Subscription Manager Sheet

@MainActor
private struct MarcoSubscriptionProbeBanner: View {
  @ObservedObject var store: MarcoAppStore
  @ObservedObject var probeStore: MarcoSiteProbeStore
  let onOpenAudit: () -> Void

  var body: some View {
    if probeStore.isProbing || probeStore.unreachableCount > 0 || !probeStore.lastCleanupMessage.isEmpty {
      HStack(spacing: 12) {
        if probeStore.isProbing {
          ProgressView()
            .controlSize(.small)
          VStack(alignment: .leading, spacing: 2) {
            Text("正在并发核验片源联通性（\(probeStore.completed)/\(max(probeStore.total, store.sites.count))）")
              .font(.system(size: 12.5, weight: .semibold))
            Text("联通 \(probeStore.reachableCount) · 失联 \(probeStore.unreachableCount)")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }
          Spacer()
          Button("查看实时明细") {
            onOpenAudit()
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        } else if probeStore.unreachableCount > 0 {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.red)
          VStack(alignment: .leading, spacing: 2) {
            Text("检测到 \(probeStore.unreachableCount) 个无法联通片源")
              .font(.system(size: 13, weight: .semibold))
            Text("联通正常 \(probeStore.reachableCount) 个 · 清理后会安全隐藏，可随时一键还原")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }
          Spacer()
          Button("查看明细") {
            onOpenAudit()
          }
          .buttonStyle(.bordered)
          .controlSize(.small)

          Button {
            let keys = probeStore.unreachableResults.map(\.siteKey)
            Task { await store.removeUnreachableSites(siteKeys: keys) }
          } label: {
            if probeStore.isCleaning {
              ProgressView().controlSize(.small)
            } else {
              Label("一键清理 (\(probeStore.unreachableCount))", systemImage: "trash")
            }
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)
          .controlSize(.small)
          .disabled(probeStore.isCleaning)
        } else if !probeStore.lastCleanupMessage.isEmpty {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.green)
          Text(probeStore.lastCleanupMessage)
            .font(.system(size: 12.5, weight: .medium))
          Spacer()
          Button("查看核验结果") {
            onOpenAudit()
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(
            probeStore.unreachableCount > 0
              ? Color.red.opacity(0.10)
              : (probeStore.isProbing ? Color.cyan.opacity(0.10) : Color.green.opacity(0.10))
          )
      )
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(
            probeStore.unreachableCount > 0
              ? Color.red.opacity(0.30)
              : (probeStore.isProbing ? Color.cyan.opacity(0.28) : Color.green.opacity(0.28)),
            lineWidth: 0.85
          )
      )
    }
  }
}

@MainActor
struct MarcoEditSubscriptionSheet: View {
  @ObservedObject var store: MarcoAppStore
  let subscription: MarcoSubscription
  @Environment(\.dismiss) private var dismiss

  @State private var nameText: String
  @State private var urlText: String
  @State private var groupText: String
  @State private var isPrivate: Bool
  @State private var isSaving = false

  private var isEmby: Bool {
    subscription.format.lowercased() == "emby"
  }

  private var initialSourceUrl: String {
    !subscription.warehouseUrl.isEmpty ? subscription.warehouseUrl : subscription.url
  }

  private var canSave: Bool {
    guard !isSaving else { return false }
    let trimmedName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedUrl = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    if isEmby {
      return !trimmedName.isEmpty
    }
    return !trimmedName.isEmpty || !trimmedUrl.isEmpty
  }

  init(store: MarcoAppStore, subscription: MarcoSubscription) {
    _store = ObservedObject(wrappedValue: store)
    self.subscription = subscription
    let sourceUrl = !subscription.warehouseUrl.isEmpty ? subscription.warehouseUrl : subscription.url
    _nameText = State(initialValue: subscription.name)
    _urlText = State(initialValue: sourceUrl)
    _groupText = State(initialValue: subscription.group.isEmpty ? "默认分组" : subscription.group)
    _isPrivate = State(initialValue: subscription.isPrivate)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("编辑配置订阅", systemImage: "pencil.circle.fill")
          .font(.headline)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(18)

      Divider()

      Form {
        Section("基本信息") {
          TextField("订阅名称", text: $nameText, prompt: Text("输入自定义显示名称"))
          TextField("所属分组", text: $groupText, prompt: Text("默认分组"))
          Toggle("保存至隐私空间（仅解锁隐私空间后可见）", isOn: $isPrivate)
        }

        if !isEmby {
          Section("在线订阅链接") {
            TextField(
              "订阅地址（HTTP / HTTPS）",
              text: $urlText,
              prompt: Text("输入新的配置源链接，留空则仅修改名称与分组")
            )
            Text("修改在线链接后会自动重新拉取并解析新配置；若拉取失败，原订阅内容将保持不变。")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }
      .formStyle(.grouped)

      Divider()

      HStack {
        Spacer()
        Button("取消") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button {
          submitSave()
        } label: {
          if isSaving {
            ProgressView().controlSize(.small)
          } else {
            Text("保存修改")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSave)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 520, height: isEmby ? 320 : 410)
  }

  private func submitSave() {
    isSaving = true
    let trimmedName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedUrl = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedGroup = groupText.trimmingCharacters(in: .whitespacesAndNewlines)
    let urlParam: String? = (!isEmby && !trimmedUrl.isEmpty && trimmedUrl != initialSourceUrl)
      ? trimmedUrl
      : nil
    Task {
      let ok = await store.updateSubscription(
        id: subscription.id,
        name: trimmedName.isEmpty ? nil : trimmedName,
        url: urlParam,
        group: trimmedGroup.isEmpty ? "默认分组" : trimmedGroup,
        isPrivate: isPrivate
      )
      isSaving = false
      if ok {
        dismiss()
      }
    }
  }
}

@MainActor
struct MarcoSubscriptionManagerSheet: View {
  @ObservedObject var store: MarcoAppStore
  @ObservedObject private var probeStore: MarcoSiteProbeStore
  @Environment(\.dismiss) private var dismiss

  @State private var isRefreshingAll = false
  @State private var refreshingId: String?
  @State private var activeTab: String = "subscriptions"
  @State private var editingSubscription: MarcoSubscription?
  @State private var isSelectionMode = false
  @State private var selectedIds: Set<String> = []
  @State private var showBatchDeleteConfirm = false
  @State private var isBatchDeleting = false

  init(store: MarcoAppStore) {
    _store = ObservedObject(wrappedValue: store)
    _probeStore = ObservedObject(wrappedValue: store.siteProbeStore)
  }

  private var groupedSubscriptions: [(group: String, items: [MarcoSubscription])] {
    var order: [String] = []
    var map: [String: [MarcoSubscription]] = [:]
    for sub in store.subscriptions {
      let key = sub.group.isEmpty ? "默认分组" : sub.group
      if map[key] == nil {
        order.append(key)
        map[key] = []
      }
      map[key]?.append(sub)
    }
    return order.compactMap { g in
      guard let list = map[g], !list.isEmpty else { return nil }
      return (group: g, items: list)
    }
  }

  private var allSelected: Bool {
    !store.subscriptions.isEmpty && store.subscriptions.allSatisfy { selectedIds.contains($0.id) }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Label("订阅与配置源管理", systemImage: "square.stack.3d.up")
            .font(.system(size: 16, weight: .bold))

          Text("\(store.subscriptions.count) 个订阅 · \(store.sites.count) 个活跃片源")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }

        Spacer()

        if activeTab != "connectivity" && !store.subscriptions.isEmpty {
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              isSelectionMode.toggle()
              if !isSelectionMode {
                selectedIds.removeAll()
              }
            }
          } label: {
            Label(
              isSelectionMode ? "退出多选" : "多选",
              systemImage: isSelectionMode ? "checkmark.circle.fill" : "checklist"
            )
          }
          .buttonStyle(.bordered)
        }

        Button {
          let nextTab = activeTab == "connectivity" ? "subscriptions" : "connectivity"
          withAnimation(.easeInOut(duration: 0.16)) {
            activeTab = nextTab
            if nextTab == "connectivity" {
              isSelectionMode = false
              selectedIds.removeAll()
            }
          }
          if nextTab == "connectivity"
              && probeStore.results.isEmpty
              && !probeStore.isProbing
              && !store.sites.isEmpty {
            Task { await store.startSitesConnectivityProbe() }
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: activeTab == "connectivity" ? "list.bullet.rectangle" : "antenna.radiowaves.left.and.right")
            Text(activeTab == "connectivity" ? "返回订阅列表" : "核验失联源")
            if activeTab != "connectivity" && probeStore.unreachableCount > 0 {
              Text("\(probeStore.unreachableCount)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1)
                .background(Color.red, in: Capsule())
            }
          }
        }
        .buttonStyle(.bordered)
        .disabled(store.sites.isEmpty && activeTab != "connectivity")

        Button {
          Task {
            isRefreshingAll = true
            await store.refreshSubscriptions(subscriptionId: nil)
            isRefreshingAll = false
          }
        } label: {
          if isRefreshingAll {
            ProgressView().controlSize(.small)
          } else {
            Label("全部安全刷新", systemImage: "arrow.triangle.2.circlepath")
          }
        }
        .buttonStyle(.bordered)
        .disabled(isRefreshingAll || store.subscriptions.isEmpty)

        Button {
          dismiss()
          store.showImportConfigSheet = true
        } label: {
          Label("导入配置源", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 15)

      Divider()

      if activeTab == "connectivity" {
        MarcoSiteConnectivityAuditView(store: store, compactHeader: true)
      } else if store.subscriptions.isEmpty {
        VStack {
          Spacer()
          MarcoEmptyStateCard(
            symbol: "square.stack.3d.up",
            title: "暂无配置源订阅",
            message: "点击右上角「导入配置源」添加订阅链接、多仓或本地配置文件。",
            actionTitle: "导入配置源"
          ) {
            dismiss()
            store.showImportConfigSheet = true
          }
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 18) {
            MarcoSubscriptionProbeBanner(store: store, probeStore: probeStore) {
              withAnimation(.easeInOut(duration: 0.16)) {
                activeTab = "connectivity"
              }
            }

            ForEach(groupedSubscriptions, id: \.group) { bucket in
              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                  Text(bucket.group)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.secondary)
                  Text("\(bucket.items.count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)

                ForEach(bucket.items) { sub in
                  subscriptionRow(sub)
                }
              }
            }
          }
          .padding(18)
        }
      }

      Divider()

      HStack {
        if isSelectionMode && activeTab != "connectivity" {
          Button(allSelected ? "取消全选" : "全选 (\(store.subscriptions.count))") {
            if allSelected {
              selectedIds.removeAll()
            } else {
              selectedIds = Set(store.subscriptions.map(\.id))
            }
          }
          .buttonStyle(.bordered)

          Button(role: .destructive) {
            showBatchDeleteConfirm = true
          } label: {
            if isBatchDeleting {
              ProgressView().controlSize(.small)
            } else {
              Label("批量删除 (\(selectedIds.count))", systemImage: "trash")
            }
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)
          .disabled(selectedIds.isEmpty || isBatchDeleting)
        } else if !store.removedSiteKeys.isEmpty {
          Button("恢复已隐藏片源 (\(store.removedSiteKeys.count))") {
            Task { await store.restoreAllRemovedSites() }
          }
          .buttonStyle(.bordered)
        }
        Spacer()
        Button("完成") {
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 740, height: 580)
    .sheet(item: $editingSubscription) { sub in
      MarcoEditSubscriptionSheet(store: store, subscription: sub)
    }
    .alert("确认批量删除所选订阅？", isPresented: $showBatchDeleteConfirm) {
      Button("取消", role: .cancel) {}
      Button("删除 \(selectedIds.count) 项", role: .destructive) {
        let targets = Array(selectedIds)
        isBatchDeleting = true
        Task {
          let ok = await store.deleteSubscriptions(ids: targets)
          isBatchDeleting = false
          if ok {
            selectedIds.removeAll()
            isSelectionMode = false
          }
        }
      }
    } message: {
      Text("将永久删除选中的 \(selectedIds.count) 个配置源订阅，并同步更新本地片源列表。")
    }
  }

  private func subscriptionRow(_ sub: MarcoSubscription) -> some View {
    let enabledBinding = Binding<Bool>(
      get: { sub.enabled },
      set: { val in
        Task { await store.updateSubscription(id: sub.id, enabled: val) }
      }
    )
    let privateBinding = Binding<Bool>(
      get: { sub.isPrivate },
      set: { val in
        Task { await store.updateSubscription(id: sub.id, isPrivate: val) }
      }
    )
    let isSelected = selectedIds.contains(sub.id)

    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 12) {
        if isSelectionMode {
          Button {
            if isSelected {
              selectedIds.remove(sub.id)
            } else {
              selectedIds.insert(sub.id)
            }
          } label: {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.system(size: 18))
              .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
          }
          .buttonStyle(.plain)
          .padding(.top, 2)
        }

        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text(sub.name.isEmpty ? "未命名订阅" : sub.name)
              .font(.system(size: 14, weight: .semibold))
              .lineLimit(1)

            if !sub.format.isEmpty {
              Text(sub.format)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            if sub.isPrivate {
              Text("隐私")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.purple.opacity(0.14), in: Capsule())
            }

            Text(
              sub.depots.isEmpty
                ? "\(sub.siteCount) 片源 · \(sub.liveCount) 直播"
                : "\(sub.depots.count) 子仓 · 当前 \(sub.siteCount) 片源 · \(sub.liveCount) 直播"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }

          if !sub.warehouseUrl.isEmpty && sub.warehouseUrl != sub.url {
            Text("多仓总入口：\(sub.warehouseUrl)")
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }

          if !sub.url.isEmpty {
            Text(sub.depots.isEmpty ? sub.url : "当前子仓：\(sub.url)")
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }

          let updatedText = MarcoDateFormatterHelper.formatTimestamp(sub.updatedAt)
          if !updatedText.isEmpty {
            Text("更新于 \(updatedText)")
              .font(.caption2)
              .foregroundStyle(.tertiary)
          }
        }

        Spacer(minLength: 8)

        Toggle("启用", isOn: enabledBinding)
          .toggleStyle(.switch)
          .controlSize(.small)
      }

      HStack(spacing: 10) {
        Toggle("隐私空间", isOn: privateBinding)
          .toggleStyle(.checkbox)
          .font(.caption)

        if !sub.depots.isEmpty {
          Menu {
            ForEach(sub.depots) { depot in
              let isActive = (!sub.url.isEmpty && depot.url == sub.url)
                || (sub.url.isEmpty && depot.name == sub.activeDepotName)
              Button {
                Task { await store.switchDepot(depot) }
              } label: {
                HStack {
                  Text(depot.name)
                  if isActive {
                    Image(systemName: "checkmark")
                  }
                }
              }
            }
          } label: {
            Label(
              sub.activeDepotName.isEmpty ? "切换子仓 (\(sub.depots.count))" : "当前仓：\(sub.activeDepotName)",
              systemImage: "shippingbox"
            )
            .font(.caption)
          }
          .menuStyle(.button)
          .controlSize(.small)
          .disabled(store.isSwitchingDepot)

          Button {
            dismiss()
            store.openMultiDepotManager(subscriptionId: sub.id)
          } label: {
            Label("搜索/合并子仓…", systemImage: "checklist")
              .font(.caption)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(store.isSwitchingDepot)
        }

        Spacer()

        Button {
          editingSubscription = sub
        } label: {
          Label("编辑", systemImage: "pencil")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("编辑订阅名称与在线链接")

        Button {
          Task {
            refreshingId = sub.id
            await store.refreshSubscriptions(subscriptionId: sub.id)
            refreshingId = nil
          }
        } label: {
          if refreshingId == sub.id {
            ProgressView().controlSize(.small)
          } else {
            Label("刷新", systemImage: "arrow.clockwise")
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(refreshingId != nil || isRefreshingAll)

        Button(role: .destructive) {
          Task { await store.deleteSubscription(id: sub.id) }
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("删除此订阅")
      }
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(
          isSelected
            ? Color.accentColor.opacity(0.09)
            : Color(nsColor: .controlBackgroundColor).opacity(0.75)
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .stroke(
          isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
          lineWidth: isSelected ? 1.2 : 0.8
        )
    )
  }
}

// MARK: - 4. Modern Card-Grid 4K Netdisk Center Sheet (10 Drives + One-Click Source Sync)

@MainActor
struct MarcoNetdiskCenterSheet: View {
  @ObservedObject var store: MarcoAppStore
  var initialDrive: String = ""
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme

  @State private var selectedDrive: String? = nil
  @State private var qrSession: MarcoNetdiskQrSession?
  @State private var qrImage: NSImage?
  @State private var qrStatusText = ""
  @State private var isLoadingQr = false
  @State private var qrPollTask: Task<Void, Never>?
  @State private var qrGeneration: UInt64 = 0
  @State private var pollingDrive: String?
  @State private var manualCredential = ""
  @State private var customPortalUrl = ""
  @State private var isSavingCredential = false
  @State private var showPriorityOrder = false

  private let drives = MarcoCloudDriveCardMeta.all

  private var loggedInCount: Int {
    store.netdiskStatus.filter(\.loggedIn).count
  }

  private var effectiveDriveOrder: [String] {
    var result = store.driveOrder.filter { id in drives.contains(where: { $0.id == id }) }
    for item in drives where !result.contains(item.id) {
      result.append(item.id)
    }
    return result
  }

  private func statusForDrive(_ id: String) -> MarcoNetdiskDriveStatus {
    store.netdiskStatus.first(where: { $0.drive == id })
      ?? MarcoNetdiskDriveStatus(
        drive: id,
        name: MarcoCloudDriveCardMeta.meta(for: id).name,
        loggedIn: false,
        hint: ""
      )
  }

  var body: some View {
    VStack(spacing: 0) {
      // Top Spatial Header
      HStack(spacing: 12) {
        if let activeId = selectedDrive {
          let meta = MarcoCloudDriveCardMeta.meta(for: activeId)
          Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
              selectedDrive = nil
            }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "chevron.left")
                .font(.system(size: 11.5, weight: .bold))
              Text("全部网盘")
                .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(0.08), in: Capsule())
          }
          .buttonStyle(.plain)

          HStack(spacing: 8) {
            Image(systemName: meta.symbol)
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(meta.accent)
            Text("\(meta.name) · 账号配置")
              .font(.system(size: 16, weight: .bold))
          }
        } else {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
              Image(systemName: "externaldrive.badge.icloud")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.cyan)
              Text("4K 网盘中心")
                .font(.system(size: 17, weight: .bold))
              Text("\(loggedInCount) / \(drives.count) 已配置")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(loggedInCount > 0 ? Color.green : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background((loggedInCount > 0 ? Color.green : Color.primary).opacity(0.12), in: Capsule())
            }
            Text("选择任意网盘卡片进入配置，或一键将全部网盘 Cookie 同步至所有已添加片源与多仓子仓的配置中心")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }
        }

        Spacer()

        Button {
          Task { _ = await store.auditNetdiskSync() }
        } label: {
          HStack(spacing: 5) {
            if store.isAuditingNetdisk {
              ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.72)
            } else {
              Image(systemName: "checkmark.shield")
                .font(.system(size: 11.5, weight: .semibold))
            }
            Text(store.isAuditingNetdisk ? "核验中…" : "核验全源")
              .font(.system(size: 12, weight: .semibold))
          }
          .foregroundStyle(.primary)
          .padding(.horizontal, 12)
          .frame(height: 32)
          .background(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07), in: Capsule())
          .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(store.isAuditingNetdisk || store.isSyncingNetdisk)
        .help("实时核验网盘凭据在 CatPaw 磁盘、JS/DRPY、Python、Wogg 与云盘直连各引擎中的同步一致性")

        Button {
          Task { _ = await store.syncNetdiskToAllSources() }
        } label: {
          HStack(spacing: 6) {
            if store.isSyncingNetdisk {
              ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.72)
            } else {
              Image(systemName: "arrow.triangle.2.circlepath.icloud.fill")
                .font(.system(size: 12, weight: .bold))
            }
            Text(store.isSyncingNetdisk ? "同步中…" : "一键同步至全部片源")
              .font(.system(size: 12, weight: .bold))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 14)
          .frame(height: 32)
          .background(
            LinearGradient(
              colors: [Color(red: 0.16, green: 0.54, blue: 0.98), Color(red: 0.36, green: 0.38, blue: 0.96)],
              startPoint: .leading,
              endPoint: .trailing
            ),
            in: Capsule()
          )
        }
        .buttonStyle(.plain)
        .disabled(store.isSyncingNetdisk)

        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 18))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 16)

      Divider().opacity(0.6)

      if let audit = store.lastNetdiskSyncAudit {
        MarcoNetdiskAuditSummaryView(audit: audit, compact: false)
          .padding(.horizontal, 18)
          .padding(.vertical, 10)
        Divider().opacity(0.45)
      } else if !store.lastNetdiskSyncMessage.isEmpty {
        HStack(spacing: 8) {
          Image(systemName: "checkmark.seal.fill")
            .foregroundStyle(Color.green)
          Text(store.lastNetdiskSyncMessage)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(2)
          Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.green.opacity(0.11))
      }

      if let activeId = selectedDrive {
        driveDetailConfigView(driveId: activeId)
      } else {
        driveCardsOverview
      }

      Divider().opacity(0.6)

      HStack {
        Text("所有网盘 Cookie / Token 仅加密保存在本机，同步时仅写入本机片源与多仓配置中心。")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        Button("完成") {
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 13)
    }
    .frame(width: 820, height: 640)
    .onAppear {
      if !initialDrive.isEmpty && drives.contains(where: { $0.id == initialDrive }) {
        selectedDrive = initialDrive
      }
    }
    .onChange(of: selectedDrive) { _, _ in
      stopQrPolling()
      qrSession = nil
      qrImage = nil
      qrStatusText = ""
      manualCredential = ""
      customPortalUrl = ""
    }
    .onDisappear {
      stopQrPolling()
    }
  }

  // MARK: - Card-Grid Overview of All 10 Cloud Drives

  private var driveCardsOverview: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: 20) {
        LazyVGrid(
          columns: [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
          ],
          spacing: 14
        ) {
          ForEach(drives) { meta in
            MarcoCloudDriveTileCard(meta: meta, status: statusForDrive(meta.id)) {
              withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                selectedDrive = meta.id
              }
            }
          }
        }

        // Collapsible Drive Priority Ordering Panel
        VStack(alignment: .leading, spacing: 10) {
          Button {
            withAnimation(.easeInOut(duration: 0.20)) {
              showPriorityOrder.toggle()
            }
          } label: {
            HStack {
              Label("网盘解析优先级排序", systemImage: "arrow.up.arrow.down")
                .font(.system(size: 13.5, weight: .semibold))
              Spacer()
              Text(showPriorityOrder ? "收起" : "调整顺序")
                .font(.caption)
                .foregroundStyle(.secondary)
              Image(systemName: showPriorityOrder ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if showPriorityOrder {
            drivePriorityRows
          }
        }
        .padding(14)
        .background(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
      }
      .padding(20)
    }
  }

  // MARK: - Drill-Down Single Drive Configuration View

  private func driveDetailConfigView(driveId: String) -> some View {
    let meta = MarcoCloudDriveCardMeta.meta(for: driveId)
    let st = statusForDrive(driveId)

    return ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: 16) {
        // Status Banner Card
        HStack(spacing: 14) {
          ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(meta.accent.opacity(0.18))
              .frame(width: 46, height: 46)
            Image(systemName: meta.symbol)
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(meta.accent)
          }

          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
              Text(meta.name)
                .font(.system(size: 16, weight: .bold))
              Text(st.loggedIn ? "已授权连接" : "尚未配置")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(st.loggedIn ? Color.green : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background((st.loggedIn ? Color.green : Color.primary).opacity(0.12), in: Capsule())
            }
            Text(
              st.loggedIn
                ? (st.hint.isEmpty ? "凭据已生效，点击右上角「一键同步至全部片源」即可推送至全部源与多仓子仓。" : st.hint)
                : "可通过下方扫码、内置浏览器或手动粘贴 Cookie / Token 完成授权。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }

          Spacer()

          if st.loggedIn {
            Button(role: .destructive) {
              Task { await store.clearNetdiskCredential(drive: driveId) }
            } label: {
              Text("清除凭据")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }
        }
        .padding(16)
        .background(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(st.loggedIn ? meta.accent.opacity(0.42) : Color.primary.opacity(0.08), lineWidth: 0.9)
        )

        if meta.supportsQr {
          qrLoginSection(driveId: driveId, meta: meta)
        }

        webAuthSection(driveId: driveId, meta: meta)
        manualCredentialSection(driveId: driveId, meta: meta)
      }
      .padding(20)
    }
  }

  private func qrLoginSection(driveId: String, meta: MarcoCloudDriveCardMeta) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("手机 App 扫码登录", systemImage: "qrcode")
          .font(.subheadline.weight(.semibold))
        Spacer()
        Button {
          requestQrCode(for: driveId)
        } label: {
          if isLoadingQr {
            ProgressView().controlSize(.small)
          } else {
            Text(qrSession == nil ? "获取登录二维码" : "刷新二维码")
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isLoadingQr)
      }

      if let img = qrImage {
        HStack(spacing: 18) {
          Image(nsImage: img)
            .interpolation(.none)
            .resizable()
            .frame(width: 164, height: 164)
            .padding(8)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.8)
            )

          VStack(alignment: .leading, spacing: 8) {
            Text("请使用手机端 \(meta.name) App 扫描左侧二维码")
              .font(.callout.weight(.medium))
            if !qrStatusText.isEmpty {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.small)
                Text(qrStatusText)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
            Button("取消扫码轮询") {
              stopQrPolling()
              qrSession = nil
              qrImage = nil
              qrStatusText = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }
          Spacer()
        }
      } else if !qrStatusText.isEmpty {
        Text(qrStatusText)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
    )
  }

  private func webAuthSection(driveId: String, meta: MarcoCloudDriveCardMeta) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Label("内置 macOS 浏览器授权", systemImage: "safari")
            .font(.subheadline.weight(.semibold))
          Text(
            meta.supportsQr
              ? "在独立安全窗口中登录网页版 \(meta.name)，登录完成后自动捕获凭据。"
              : "输入 \(meta.name) 官方网页登录地址后，在内置浏览器中登录并点击顶部「提取 Cookie」即可自动导入。"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        Spacer()
        if meta.supportsQr {
          Button("使用内置浏览器登录") {
            let urlString = MarcoNetdiskWebAuthWindow.defaultAuthUrl(for: driveId)
            launchWebAuth(driveId: driveId, urlString: urlString)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.regular)
        }
      }

      if !meta.supportsQr {
        HStack(spacing: 8) {
          TextField("输入 \(meta.name) 网页端登录地址（https://…）", text: $customPortalUrl)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))

          Button("打开网页提取 Cookie") {
            var target = customPortalUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !target.isEmpty && !target.lowercased().hasPrefix("http") {
              target = "https://" + target
            }
            guard !target.isEmpty else { return }
            launchWebAuth(driveId: driveId, urlString: target)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
          .disabled(customPortalUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
    )
  }

  private func launchWebAuth(driveId: String, urlString: String) {
    MarcoNetdiskWebAuthWindow.present(drive: driveId, urlString: urlString) { cred in
      guard let rawCred = cred else { return }
      let trimmed = rawCred.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      Task { @MainActor in
        let ok = await store.saveNetdiskCredential(drive: driveId, credential: trimmed)
        if ok {
          _ = await store.syncNetdiskToAllSources()
        }
      }
    }
  }

  private func manualCredentialSection(driveId: String, meta: MarcoCloudDriveCardMeta) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("手动粘贴 Cookie / Token", systemImage: "key.horizontal")
        .font(.subheadline.weight(.semibold))

      TextEditor(text: $manualCredential)
        .font(.system(size: 12, design: .monospaced))
        .frame(height: 82)
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
        )

      HStack(spacing: 10) {
        Text(meta.placeholder)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer()
        Button {
          saveManualCredential(for: driveId, syncImmediately: false)
        } label: {
          if isSavingCredential {
            ProgressView().controlSize(.small)
          } else {
            Text("仅保存")
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isSavingCredential || manualCredential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        Button {
          saveManualCredential(for: driveId, syncImmediately: true)
        } label: {
          Text("保存并同步全部片源")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(isSavingCredential || manualCredential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(14)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
    )
  }

  private var drivePriorityRows: some View {
    let order = effectiveDriveOrder
    return VStack(spacing: 6) {
      ForEach(Array(order.enumerated()), id: \.element) { idx, driveId in
        let meta = MarcoCloudDriveCardMeta.meta(for: driveId)
        HStack {
          Text("\(idx + 1).")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 24, alignment: .leading)
          Image(systemName: meta.symbol)
            .font(.system(size: 12))
            .foregroundStyle(meta.accent)
          Text(meta.name)
            .font(.system(size: 13, weight: .medium))
          Spacer()
          Button {
            moveDrive(at: idx, delta: -1)
          } label: {
            Image(systemName: "chevron.up")
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
          .disabled(idx == 0)

          Button {
            moveDrive(at: idx, delta: 1)
          } label: {
            Image(systemName: "chevron.down")
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
          .disabled(idx >= order.count - 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.04))
        )
      }
    }
  }

  private func moveDrive(at index: Int, delta: Int) {
    var list = effectiveDriveOrder
    let target = index + delta
    guard index >= 0 && index < list.count && target >= 0 && target < list.count else { return }
    list.swapAt(index, target)
    Task { await store.setDriveOrder(list) }
  }

  private func saveManualCredential(for driveId: String, syncImmediately: Bool) {
    let trimmed = manualCredential.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isSavingCredential = true
    Task {
      let ok = await store.saveNetdiskCredential(drive: driveId, credential: trimmed)
      if ok {
        manualCredential = ""
        if syncImmediately {
          _ = await store.syncNetdiskToAllSources()
        }
      }
      isSavingCredential = false
    }
  }

  private func requestQrCode(for driveId: String) {
    stopQrPolling()
    qrGeneration &+= 1
    let requestGen = qrGeneration
    isLoadingQr = true
    qrStatusText = "正在生成二维码…"
    Task {
      do {
        let session = try await store.startNetdiskQr(drive: driveId)
        guard requestGen == qrGeneration, driveId == selectedDrive else {
          isLoadingQr = false
          return
        }
        qrSession = session
        qrImage = decodeQrImage(session: session)
        qrStatusText = session.statusText.isEmpty ? "等待手机扫码…" : session.statusText
        isLoadingQr = false
        startPolling(drive: driveId, sessionJson: session.sessionJson, generation: requestGen)
      } catch {
        guard requestGen == qrGeneration else { return }
        isLoadingQr = false
        qrStatusText = "获取二维码失败：\(error.localizedDescription)"
      }
    }
  }

  private func decodeQrImage(session: MarcoNetdiskQrSession) -> NSImage? {
    let b64 = session.qrImageBase64.trimmingCharacters(in: .whitespacesAndNewlines)
    if !b64.isEmpty {
      let cleaned: String
      if let commaIdx = b64.firstIndex(of: ","), b64.hasPrefix("data:") {
        cleaned = String(b64[b64.index(after: commaIdx)...])
      } else {
        cleaned = b64
      }
      if let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
         let img = NSImage(data: data), img.isValid {
        return img
      }
    }
    if !session.qrUrl.isEmpty {
      return MarcoQRCodeGenerator.image(from: session.qrUrl, dimension: 200)
    }
    return nil
  }

  private func startPolling(drive: String, sessionJson: String, generation: UInt64) {
    qrPollTask?.cancel()
    pollingDrive = drive
    qrPollTask = Task { @MainActor in
      while !Task.isCancelled && generation == qrGeneration {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if Task.isCancelled || generation != qrGeneration { break }
        do {
          let result = try await store.pollNetdiskQr(drive: drive, sessionJson: sessionJson)
          if Task.isCancelled || generation != qrGeneration { break }
          let status = result.status.lowercased()
          if !result.message.isEmpty {
            qrStatusText = result.message
          }
          if status == "confirmed" {
            let trimmedCred = result.credential.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCred.isEmpty else {
              pollingDrive = nil
              qrStatusText = "未取得有效登录凭据，请点击刷新二维码重试"
              break
            }
            let saved = await store.saveNetdiskCredential(drive: drive, credential: trimmedCred)
            if Task.isCancelled || generation != qrGeneration { break }
            guard saved else {
              pollingDrive = nil
              qrStatusText = "扫码凭据校验未通过，请点击刷新二维码重试"
              break
            }
            _ = await store.syncNetdiskToAllSources()
            pollingDrive = nil
            qrSession = nil
            qrImage = nil
            qrStatusText = "扫码登录成功，已同步至全部片源"
            break
          } else if status == "expired" {
            pollingDrive = nil
            if result.message.isEmpty {
              qrStatusText = "二维码已过期，请点击刷新"
            }
            break
          } else if status == "error" {
            pollingDrive = nil
            if result.message.isEmpty {
              qrStatusText = "扫码登录出现错误，请刷新重试"
            }
            break
          } else if status == "scanned" && result.message.isEmpty {
            qrStatusText = "已扫描二维码，请在手机上点击确认登录…"
          }
        } catch {
          if generation != qrGeneration { break }
          pollingDrive = nil
          if !Task.isCancelled {
            qrStatusText = "状态查询失败：\(error.localizedDescription)"
          }
          break
        }
      }
    }
  }

  private func stopQrPolling() {
    qrGeneration &+= 1
    let driveToAbort = pollingDrive ?? qrSession?.drive ?? selectedDrive ?? ""
    let shouldAbort = pollingDrive != nil || qrPollTask != nil || qrSession != nil
    pollingDrive = nil
    qrPollTask?.cancel()
    qrPollTask = nil
    if shouldAbort && !driveToAbort.isEmpty {
      Task { await store.abortNetdiskPoll(drive: driveToAbort) }
    }
  }
}

// MARK: - 4b. Netdisk Cookie Sync Verification Summary View

@MainActor
struct MarcoNetdiskAuditSummaryView: View {
  let audit: MarcoNetdiskSyncAudit
  let compact: Bool
  @Environment(\.colorScheme) private var colorScheme
  @State private var isExpanded: Bool

  init(audit: MarcoNetdiskSyncAudit, compact: Bool = false) {
    self.audit = audit
    self.compact = compact
    self._isExpanded = State(initialValue: !compact)
  }

  private var accentColor: Color {
    if audit.allSynced {
      return .green
    }
    if audit.configuredDriveCount == 0 {
      return .secondary
    }
    return .orange
  }

  private var verdictIcon: String {
    if audit.allSynced {
      return "checkmark.shield.fill"
    }
    if audit.configuredDriveCount == 0 {
      return "info.circle.fill"
    }
    return "exclamationmark.triangle.fill"
  }

  private var verdictTitle: String {
    if audit.allSynced {
      return "全源同步核验通过"
    }
    if audit.configuredDriveCount == 0 {
      return "尚未配置网盘凭据"
    }
    return "检测到待同步项"
  }

  private var headlineSummary: String {
    let trimmed = audit.summaryMessage.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty {
      return trimmed
    }
    return "已配置 \(audit.configuredDriveCount) 个网盘 · 已核验 \(audit.verifiedSiteCount)/\(audit.activeSiteCount) 个活跃片源 · \(audit.syncedSubscriptionCount)/\(audit.subscriptionCount) 个订阅"
  }

  private var configuredDrives: [MarcoNetdiskAuditDrive] {
    audit.drives.filter(\.configured)
  }

  private func canonicalEngineLabel(_ engine: MarcoNetdiskAuditEngine) -> String {
    let raw = engine.label.trimmingCharacters(in: .whitespacesAndNewlines)
    if !raw.isEmpty { return raw }
    switch engine.engine.lowercased() {
    case "catpaw": return "CatPaw 磁盘"
    case "drpy", "js", "js_drpy": return "JS/DRPY"
    case "python", "py": return "Python"
    case "wogg", "netdisk": return "Wogg/网盘"
    case "direct", "cloud", "cloud_direct": return "云盘直连"
    default: return engine.engine.isEmpty ? "片源引擎" : engine.engine
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Image(systemName: verdictIcon)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(accentColor)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verdictTitle)
              .font(.system(size: 12.5, weight: .bold))
              .foregroundStyle(.primary)

            Text("\(audit.verifiedSiteCount)/\(audit.activeSiteCount) 源已核验")
              .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
              .foregroundStyle(accentColor)
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(accentColor.opacity(0.14), in: Capsule())

            if audit.subscriptionCount > 0 {
              Text("\(audit.syncedSubscriptionCount)/\(audit.subscriptionCount) 订阅")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }
          }

          Text(headlineSummary)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }

        Spacer(minLength: 6)

        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            isExpanded.toggle()
          }
        } label: {
          HStack(spacing: 4) {
            Text(isExpanded ? "收起明细" : "展开明细")
              .font(.system(size: 11, weight: .semibold))
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
              .font(.system(size: 9.5, weight: .bold))
          }
          .foregroundStyle(.secondary)
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
      }

      if isExpanded {
        VStack(alignment: .leading, spacing: 8) {
          // Engine Coverage Badges (CatPaw 磁盘 / JS/DRPY / Python / Wogg/网盘 / 云盘直连)
          engineCoverageRow

          // Masked Drive Fingerprints
          if !configuredDrives.isEmpty {
            driveFingerprintsRow
          }

          // Per-Subscription Sync Breakdown
          if !audit.subscriptions.isEmpty {
            subscriptionBreakdownRows
          }
        }
        .padding(.top, 2)
      }
    }
    .padding(compact ? 10 : 12)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(accentColor.opacity(colorScheme == .dark ? 0.10 : 0.08))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.85)
    )
  }

  private var engineCoverageRow: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        // Explicit CatPaw Disk Status Badge
        HStack(spacing: 5) {
          Circle()
            .fill(audit.catpawStatus.rootMatched || !audit.catpawStatus.initialized ? Color.green : Color.orange)
            .frame(width: 6, height: 6)
          Text("CatPaw 磁盘")
            .font(.system(size: 11, weight: .semibold))
          if audit.catpawStatus.stateDirCount > 0 {
            Text("\(audit.catpawStatus.matchedStateDirs)/\(audit.catpawStatus.stateDirCount)")
              .font(.system(size: 10, weight: .bold, design: .monospaced))
              .foregroundStyle(.secondary)
          } else if !audit.catpawStatus.initialized {
            Text("待初始化")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), in: Capsule())
        .help(audit.catpawStatus.message.isEmpty ? "CatPaw 本地配置中心磁盘状态" : audit.catpawStatus.message)

        ForEach(audit.engines) { engine in
          HStack(spacing: 5) {
            Circle()
              .fill(engine.synced ? Color.green : Color.orange)
              .frame(width: 6, height: 6)
            Text(canonicalEngineLabel(engine))
              .font(.system(size: 11, weight: .semibold))
            if engine.siteCount > 0 {
              Text("\(engine.siteCount)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
            }
            if !engine.mode.isEmpty {
              Text(engine.mode)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), in: Capsule())
        }
      }
    }
  }

  private var driveFingerprintsRow: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(configuredDrives) { drive in
          let meta = MarcoCloudDriveCardMeta.meta(for: drive.drive)
          HStack(spacing: 5) {
            Image(systemName: meta.symbol)
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(meta.accent)
            Text(meta.name)
              .font(.system(size: 11, weight: .semibold))
            if !drive.maskedPreview.isEmpty {
              Text(drive.maskedPreview)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            if !drive.fingerprint.isEmpty {
              Text("#\(String(drive.fingerprint.prefix(8)))")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
      }
    }
  }

  private var subscriptionBreakdownRows: some View {
    VStack(alignment: .leading, spacing: 5) {
      ForEach(audit.subscriptions.prefix(compact ? 4 : 8)) { sub in
        HStack(spacing: 8) {
          Image(systemName: sub.allDrivesMatched ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(sub.allDrivesMatched ? Color.green : Color.orange)

          Text(sub.name.isEmpty ? sub.id : sub.name)
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)

          if sub.isMultiDepot && sub.depotCount > 0 {
            Text("\(sub.depotCount) 仓")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(Color.cyan)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(Color.cyan.opacity(0.14), in: Capsule())
          }

          if sub.configHasCommonConfig {
            Text("配置中心")
              .font(.system(size: 9.5, weight: .medium))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 5)
              .padding(.vertical, 1.5)
              .background(Color.primary.opacity(0.07), in: Capsule())
          }

          Spacer(minLength: 4)

          if !sub.missingDrives.isEmpty {
            Text("缺: \(sub.missingDrives.joined(separator: ","))")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(Color.orange)
              .lineLimit(1)
          }

          Text(
            sub.runtimeInjectedSites > 0
              ? "\(sub.syncedSites)/\(sub.siteCount) 源 · \(sub.runtimeInjectedSites) 运行时注入"
              : "\(sub.syncedSites)/\(sub.siteCount) 源"
          )
          .font(.system(size: 10.5, design: .monospaced))
          .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      }
    }
  }
}

// MARK: - 5. Privacy Space PIN Sheet

@MainActor
struct MarcoPrivacyPinSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  @State private var pin = ""
  @State private var confirmPin = ""
  @State private var localError: String?
  @State private var isSubmitting = false

  private var isSettingNewPin: Bool {
    !store.privacyStatus.hasPin
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 10) {
        ZStack {
          Circle()
            .fill(Color.purple.opacity(0.16))
            .frame(width: 52, height: 52)
          Image(systemName: isSettingNewPin ? "lock.badge.plus" : "lock.shield.fill")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Color.purple)
        }

        Text(isSettingNewPin ? "设置隐私空间 PIN 码" : "解锁隐私空间")
          .font(.title3.weight(.bold))

        Text(
          isSettingNewPin
            ? "请输入 4–6 位数字密码，用于隔离管理隐私订阅源与独立观看历史。"
            : "请输入 4–6 位隐私空间密码以显示隐私片源与历史记录。"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      }
      .padding(.top, 22)
      .padding(.horizontal, 24)

      VStack(alignment: .leading, spacing: 12) {
        SecureField("输入 4–6 位数字 PIN 码", text: $pin)
          .textFieldStyle(.roundedBorder)
          .onSubmit {
            if !isSettingNewPin { submitPin() }
          }

        if isSettingNewPin {
          SecureField("再次输入以确认 PIN 码", text: $confirmPin)
            .textFieldStyle(.roundedBorder)
            .onSubmit {
              submitPin()
            }
        }

        if let err = localError, !err.isEmpty {
          Text(err)
            .font(.caption)
            .foregroundStyle(Color.red)
        }
      }
      .padding(22)

      Divider()

      HStack {
        Spacer()
        Button("取消") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button {
          submitPin()
        } label: {
          if isSubmitting {
            ProgressView().controlSize(.small)
          } else {
            Text(isSettingNewPin ? "设置并进入" : "解锁")
          }
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.purple)
        .disabled(isSubmitting || pin.isEmpty)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 390)
  }

  private func submitPin() {
    let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 4 && trimmed.count <= 6 && trimmed.allSatisfy({ $0.isNumber }) else {
      localError = "请输入 4 至 6 位纯数字 PIN 码"
      return
    }
    if isSettingNewPin && trimmed != confirmPin.trimmingCharacters(in: .whitespacesAndNewlines) {
      localError = "两次输入的 PIN 码不一致"
      return
    }
    localError = nil
    isSubmitting = true
    Task {
      let ok = await store.unlockPrivacySpace(pin: trimmed)
      isSubmitting = false
      if ok {
        dismiss()
      }
    }
  }
}

// MARK: - 6. Official Author Notice Sheet

@MainActor
struct MarcoOfficialNoticeSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss
  @State private var copiedOfficialHandle = false

  private let officialHandle = "PILIPALA来信"
  private let officialWebsite = "https://marcotv.wlj9919.top"

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 12) {
        MarcoBrandLogoGlyph(size: 56)
          .shadow(color: .black.opacity(0.24), radius: 12, y: 5)

        Text("Marco Movie 官方声明与安全提示")
          .font(.title3.weight(.bold))

        Text("当前版本 v\(store.appVersion) (\(store.buildNumber))")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .padding(.top, 22)
      .padding(.bottom, 14)

      Divider()

      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          noticeBox(
            symbol: "checkmark.seal.fill",
            tint: Color.accentColor,
            title: "官方唯一作者渠道",
            bodyText: "Marco Movie 作者在小红书、B站、抖音、微信公众号、视频号的官方统一账号均为「\(officialHandle)」，官方网站为 \(officialWebsite)。"
          )

          noticeBox(
            symbol: "exclamationmark.shield.fill",
            tint: Color.orange,
            title: "防范二次打包与恶意软件风险",
            bodyText: "本软件完全免费开源，请务必仅从官网或作者官方发布渠道下载安装包，切勿购买来路不明的付费转卖版本或下载被篡改的第三方打包程序，以免遭遇木马或凭据泄露。"
          )

          noticeBox(
            symbol: "info.circle.fill",
            tint: Color.green,
            title: "工具中立性声明",
            bodyText: "本软件仅提供通用媒体目录解析与本地播放能力，不内置、不提供、不托管任何影视或直播内容，所有配置源均由用户自行导入与管理。"
          )
        }
        .padding(20)
      }

      Divider()

      HStack(spacing: 10) {
        Button {
          if let url = URL(string: officialWebsite) {
            NSWorkspace.shared.open(url)
          }
        } label: {
          Label("访问官方网站", systemImage: "safari")
        }
        .buttonStyle(.bordered)

        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(officialHandle, forType: .string)
          copiedOfficialHandle = true
          store.showToast("已复制官方账号名：\(officialHandle)")
          Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copiedOfficialHandle = false
          }
        } label: {
          Label(
            copiedOfficialHandle ? "已复制官方账号名" : "复制官方账号名",
            systemImage: copiedOfficialHandle ? "checkmark" : "doc.on.doc"
          )
        }
        .buttonStyle(.bordered)

        Spacer()

        Button("我已知晓") {
          Task {
            await store.acknowledgeOfficialNotice()
            dismiss()
          }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 540, height: 470)
    .interactiveDismissDisabled(true)
  }

  private func noticeBox(symbol: String, tint: Color, title: String, bodyText: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: symbol)
        .font(.system(size: 18))
        .foregroundStyle(tint)
        .frame(width: 24)
        .padding(.top, 2)

      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.subheadline.weight(.semibold))
        Text(bodyText)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
    )
  }
}

// MARK: - 7. Software Update Sheet

@MainActor
struct MarcoUpdateSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  private let officialWebsite = "https://marcotv.wlj9919.top"

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("检查软件更新", systemImage: "arrow.down.app")
          .font(.headline)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(18)

      Divider()

      Group {
        if store.isCheckingUpdate && store.updateInfo == nil {
          VStack(spacing: 12) {
            Spacer()
            ProgressView("正在检查 macOS 最新版本…")
            Spacer()
          }
        } else if let info = store.updateInfo {
          updateInfoBody(info)
        } else {
          VStack(spacing: 12) {
            Spacer()
            if let err = store.updateCheckError, !err.isEmpty {
              HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundStyle(Color.orange)
                Text(err)
                  .font(.callout)
                  .foregroundStyle(Color.orange)
                  .multilineTextAlignment(.center)
              }
              .padding(.horizontal, 24)
            } else {
              Text("点击下方按钮检查是否有可用的 macOS 更新版本。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Button("立即检查更新") {
              Task { await store.checkForUpdates(presentSheet: false) }
            }
            .buttonStyle(.borderedProminent)
            Spacer()
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Divider()

      HStack {
        Button {
          let targetUrl = (store.updateInfo?.releaseUrl.isEmpty == false)
            ? (store.updateInfo?.releaseUrl ?? officialWebsite)
            : officialWebsite
          if let url = URL(string: targetUrl) {
            NSWorkspace.shared.open(url)
          }
        } label: {
          Label("前往官网", systemImage: "safari")
        }
        .buttonStyle(.bordered)

        Button("重新检查") {
          Task { await store.checkForUpdates(presentSheet: false) }
        }
        .buttonStyle(.bordered)
        .disabled(store.isCheckingUpdate)

        Spacer()

        if store.updateDownloadedFilePath != nil {
          Button {
            store.revealDownloadedUpdateInFinder()
          } label: {
            Label("在访达中显示安装包", systemImage: "folder")
          }
          .buttonStyle(.bordered)
        }

        if let info = store.updateInfo, info.hasUpdate, !info.downloadUrl.isEmpty {
          Button {
            Task { await store.downloadUpdatePackage() }
          } label: {
            Label("下载并校验", systemImage: "arrow.down.circle.fill")
          }
          .buttonStyle(.borderedProminent)
          .disabled(store.updateDownloadProgress != nil && (store.updateDownloadProgress ?? 0) < 1.0)
        }

        Button("关闭") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
      }
      .padding(16)
    }
    .frame(width: 560, height: 470)
  }

  private func updateInfoBody(_ info: MarcoUpdateInfo) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let err = store.updateCheckError, !err.isEmpty {
          HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(Color.orange)
            Text(err)
              .font(.caption)
              .foregroundStyle(Color.orange)
              .fixedSize(horizontal: false, vertical: true)
            Spacer()
          }
          .padding(10)
          .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(Color.orange.opacity(0.12))
          )
        }

        HStack(spacing: 12) {
          Image(systemName: info.hasUpdate ? "sparkles" : "checkmark.circle.fill")
            .font(.system(size: 28))
            .foregroundStyle(info.hasUpdate ? Color.accentColor : Color.green)

          VStack(alignment: .leading, spacing: 3) {
            Text(
              info.hasUpdate
                ? "发现新版本 v\(info.remoteVersion)"
                : (info.isLocalNewer ? "当前为最新预览版本" : "当前已是最新版本")
            )
            .font(.title3.weight(.bold))

            Text("当前版本：v\(info.currentVersion.isEmpty ? store.appVersion : info.currentVersion)  ·  远程版本：v\(info.remoteVersion)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer()
        }

        if !info.notes.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Text("更新日志")
              .font(.subheadline.weight(.semibold))
            Text(info.notes)
              .font(.callout)
              .foregroundStyle(.primary)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
              .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
              )
          }
        }

        if info.sizeBytes > 0 || !info.checksum.isEmpty || !info.packageFileName.isEmpty {
          VStack(alignment: .leading, spacing: 5) {
            if !info.packageFileName.isEmpty {
              Text("安装包：\(info.packageFileName)")
            }
            if info.sizeBytes > 0 {
              Text("文件大小：\(MarcoFormatters.byteSize(info.sizeBytes))")
            }
            if !info.checksum.isEmpty {
              Text("SHA-256：\(info.checksum)")
                .textSelection(.enabled)
            }
          }
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(.secondary)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(Color.primary.opacity(0.04))
          )
        }

        if let progress = store.updateDownloadProgress {
          VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: min(1.0, max(0.0, progress)))
              .progressViewStyle(.linear)
            HStack {
              if !store.updateDownloadStatus.isEmpty {
                Text(store.updateDownloadStatus)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
              }
              Spacer()
              if store.updateDownloadedFilePath != nil {
                Button("在访达中显示安装包") {
                  store.revealDownloadedUpdateInFinder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
              }
            }
          }
          .padding(12)
          .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(Color.accentColor.opacity(0.08))
          )
        }
      }
      .padding(20)
    }
  }
}

// MARK: - 8. Author Contact Sheet

@MainActor
struct MarcoAuthorContactSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var copied = false

  private let authorHandle = "PILIPALA来信"
  private let officialWebsite = "https://marcotv.wlj9919.top"

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 14) {
        MarcoBrandLogoGlyph(size: 62)
          .shadow(color: .black.opacity(0.24), radius: 14, y: 6)

        VStack(spacing: 4) {
          Text("联系作者")
            .font(.title3.weight(.bold))
          Text(authorHandle)
            .font(.title2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .textSelection(.enabled)
        }

        Text("全平台唯一官方账号：小红书 · B站 · 抖音 · 微信公众号 · 视频号")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)

        HStack(spacing: 10) {
          Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(authorHandle, forType: .string)
            copied = true
            Task { @MainActor in
              try? await Task.sleep(nanoseconds: 2_000_000_000)
              copied = false
            }
          } label: {
            Label(copied ? "已复制账号名" : "复制账号名", systemImage: copied ? "checkmark" : "doc.on.doc")
          }
          .buttonStyle(.borderedProminent)

          Button {
            if let url = URL(string: officialWebsite) {
              NSWorkspace.shared.open(url)
            }
          } label: {
            Label("访问官网", systemImage: "safari")
          }
          .buttonStyle(.bordered)
        }
        .padding(.top, 4)

        Text(officialWebsite)
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(.tertiary)
      }
      .padding(26)

      Divider()

      HStack {
        Spacer()
        Button("关闭") {
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
      .padding(14)
    }
    .frame(width: 430)
  }
}

// MARK: - 9. Multi-Depot Explorer & Batch Merge Sheet

@MainActor
struct MarcoMultiDepotSheet: View {
  @ObservedObject var store: MarcoAppStore
  var explicitSubscriptionId: String? = nil
  @Environment(\.dismiss) private var dismiss

  @State private var searchText = ""
  @State private var selectedDepotUrls: Set<String> = []
  @State private var switchingDepotUrl: String? = nil
  @State private var isMerging = false

  private var targetSubscriptionId: String? {
    explicitSubscriptionId ?? store.multiDepotTargetSubId
  }

  private var targetSubscription: MarcoSubscription? {
    if let sid = targetSubscriptionId, !sid.isEmpty {
      return store.subscriptions.first(where: { $0.id == sid })
    }
    return store.subscriptions.first(where: { !$0.depots.isEmpty })
  }

  private var allCandidateDepots: [MarcoDepot] {
    if let sub = targetSubscription, !sub.depots.isEmpty {
      return sub.depots
    }
    return store.depots
  }

  private var filteredDepots: [MarcoDepot] {
    let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return allCandidateDepots }
    return allCandidateDepots.filter { depot in
      depot.name.lowercased().contains(q) || depot.url.lowercased().contains(q)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      headerBar

      Divider()

      toolbarFilterBar

      Divider()

      if filteredDepots.isEmpty {
        VStack {
          Spacer()
          MarcoEmptyStateCard(
            symbol: "shippingbox",
            title: allCandidateDepots.isEmpty ? "暂无多仓目录" : "未找到匹配的子仓库",
            message: allCandidateDepots.isEmpty
              ? "请先导入包含 urls / storeHouse 的多仓配置链接。"
              : "请尝试更换关键词，或清空搜索框查看全部 \(allCandidateDepots.count) 个子仓库。"
          )
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(Array(filteredDepots.enumerated()), id: \.element.id) { idx, depot in
              depotRow(depot, index: idx + 1)
            }
          }
          .padding(16)
        }
      }

      Divider()

      footerBar
    }
    .frame(width: 680, height: 560)
  }

  private var headerBar: some View {
    HStack(spacing: 10) {
      Label("多仓目录管理与合并导入", systemImage: "shippingbox.fill")
        .font(.headline)

      Text("共 \(allCandidateDepots.count) 个子仓库")
        .font(.caption)
        .foregroundStyle(.secondary)

      if let sub = targetSubscription, !sub.activeDepotName.isEmpty {
        Text("当前：\(sub.activeDepotName)")
          .font(.caption.weight(.medium))
          .foregroundStyle(Color.accentColor)
          .padding(.horizontal, 8)
          .padding(.vertical, 2)
          .background(Color.accentColor.opacity(0.12), in: Capsule())
          .lineLimit(1)
      }

      Spacer()

      Button {
        dismiss()
      } label: {
        Image(systemName: "xmark.circle.fill")
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
    }
    .padding(16)
  }

  private var toolbarFilterBar: some View {
    HStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
        TextField("搜索子仓库名称或链接（如：饭太硬、肥猫、多多、动漫、短剧）", text: $searchText)
          .textFieldStyle(.plain)
        if !searchText.isEmpty {
          Button {
            searchText = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(.tertiary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color(nsColor: .controlBackgroundColor))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 0.8)
      )

      Button("优选前 4 仓") {
        let top = filteredDepots.prefix(4).map(\.url)
        for u in top {
          selectedDepotUrls.insert(u)
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(filteredDepots.isEmpty || isMerging || store.isSwitchingDepot)

      Button("清空勾选") {
        selectedDepotUrls.removeAll()
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(selectedDepotUrls.isEmpty || isMerging || store.isSwitchingDepot)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private func depotRow(_ depot: MarcoDepot, index: Int) -> some View {
    let isActive = store.isDepotActive(depot)
    let isChecked = selectedDepotUrls.contains(depot.url)
    let isRowSwitching = switchingDepotUrl == depot.url

    return HStack(spacing: 12) {
      Toggle(
        "",
        isOn: Binding<Bool>(
          get: { isChecked },
          set: { checked in
            if checked {
              selectedDepotUrls.insert(depot.url)
            } else {
              selectedDepotUrls.remove(depot.url)
            }
          }
        )
      )
      .toggleStyle(.checkbox)
      .labelsHidden()
      .disabled(isMerging || store.isSwitchingDepot)

      Text(String(format: "%02d", index))
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(.tertiary)
        .frame(width: 22, alignment: .trailing)

      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(depot.name.isEmpty ? "子仓库 \(index)" : depot.name)
            .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
            .lineLimit(1)

          if isActive {
            Text("当前使用")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(Color.green)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(Color.green.opacity(0.14), in: Capsule())
          }
        }

        Text(depot.url)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 8)

      Button {
        switchingDepotUrl = depot.url
        Task {
          let ok = await store.switchDepot(depot)
          switchingDepotUrl = nil
          if ok {
            dismiss()
          }
        }
      } label: {
        if isRowSwitching {
          ProgressView().controlSize(.small)
        } else {
          Text(isActive ? "重新载入" : "切换至此仓")
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(store.isSwitchingDepot || isMerging)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(
          isActive
            ? Color.accentColor.opacity(0.09)
            : Color(nsColor: .controlBackgroundColor).opacity(0.72)
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(
          isActive ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
          lineWidth: 0.8
        )
    )
  }

  private var footerBar: some View {
    HStack(spacing: 12) {
      Text("提示：可随时点「切换至此仓」单仓浏览，也可勾选多个常用子仓一键合并并按仓名自动分组。")
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(2)

      Spacer(minLength: 8)

      Button("关闭") {
        dismiss()
      }
      .keyboardShortcut(.cancelAction)

      Button {
        let chosen = allCandidateDepots.filter { selectedDepotUrls.contains($0.url) }
        guard !chosen.isEmpty else { return }
        isMerging = true
        let isPrivate = targetSubscription?.isPrivate ?? store.privacyStatus.unlocked
        Task {
          let ok = await store.mergeDepots(chosen, isPrivate: isPrivate)
          isMerging = false
          if ok {
            selectedDepotUrls.removeAll()
            dismiss()
          }
        }
      } label: {
        if isMerging {
          HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("合并中…")
          }
        } else {
          Text(
            selectedDepotUrls.isEmpty
              ? "合并导入所选子仓"
              : "合并导入所选 (\(selectedDepotUrls.count))"
          )
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(selectedDepotUrls.isEmpty || isMerging || store.isSwitchingDepot)
      .keyboardShortcut(.defaultAction)
    }
    .padding(16)
  }
}

// MARK: - 11. Site Connectivity Verification & One-Click Unreachable Cleanup

@MainActor
struct MarcoSiteConnectivityAuditView: View {
  @ObservedObject var store: MarcoAppStore
  @ObservedObject private var probeStore: MarcoSiteProbeStore
  var compactHeader: Bool = false
  var onDismiss: (() -> Void)? = nil

  @State private var filterMode: String = "all"
  @State private var userPickedFilter: Bool = false
  @State private var cleaningSingleKey: String? = nil

  init(
    store: MarcoAppStore,
    compactHeader: Bool = false,
    onDismiss: (() -> Void)? = nil
  ) {
    _store = ObservedObject(wrappedValue: store)
    _probeStore = ObservedObject(wrappedValue: store.siteProbeStore)
    self.compactHeader = compactHeader
    self.onDismiss = onDismiss
  }

  private var displayTotal: Int {
    probeStore.total > 0 ? probeStore.total : store.sites.count
  }

  private var elapsedText: String {
    guard probeStore.elapsedMs > 0 else { return "0.0s" }
    let sec = Double(probeStore.elapsedMs) / 1000.0
    return String(format: "%.1fs", sec)
  }

  private var summarySubtitle: String {
    if probeStore.results.isEmpty && !probeStore.isProbing {
      return "共 \(store.sites.count) 源 · 点击右侧按钮开始并发检测联通性"
    }
    return "共 \(displayTotal) 源 · 联通 \(probeStore.reachableCount) · 失联 \(probeStore.unreachableCount) · 耗时 \(elapsedText)"
  }

  private var displayedResults: [MarcoSiteConnectivityResult] {
    switch filterMode {
    case "unreachable":
      return probeStore.unreachableResults
    case "reachable":
      return probeStore.reachableResults
    default:
      return probeStore.results
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      auditHeaderBar

      if probeStore.isProbing {
        probingProgressBar
      }

      if !probeStore.lastCleanupMessage.isEmpty {
        cleanupConfirmationBanner
      }

      if !probeStore.results.isEmpty || probeStore.isProbing {
        filterSegmentedBar
      }

      Divider().opacity(0.6)

      auditResultsBody

      if onDismiss != nil || !compactHeader {
        Divider().opacity(0.6)
      }

      auditFooterBar
    }
    .onAppear {
      if probeStore.unreachableCount > 0 && !userPickedFilter {
        filterMode = "unreachable"
      }
    }
    .onChange(of: probeStore.unreachableCount) { _, nextCount in
      if nextCount > 0 && !userPickedFilter {
        filterMode = "unreachable"
      } else if nextCount == 0 && filterMode == "unreachable" && !probeStore.results.isEmpty {
        filterMode = "all"
      }
    }
  }

  private var auditHeaderBar: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        if !compactHeader {
          Label("片源联通性核验", systemImage: "antenna.radiowaves.left.and.right")
            .font(.system(size: 16, weight: .bold))
        } else {
          Text("片源联通性并发核验")
            .font(.system(size: 14, weight: .bold))
        }

        Text(summarySubtitle)
          .font(.system(size: 12, design: .rounded))
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }

      Spacer(minLength: 8)

      if probeStore.isProbing {
        Button {
          Task { await store.cancelSitesConnectivityProbe() }
        } label: {
          Label("停止核验", systemImage: "stop.fill")
        }
        .buttonStyle(.bordered)
      } else {
        Button {
          userPickedFilter = false
          Task { await store.startSitesConnectivityProbe() }
        } label: {
          Label("一键核验全部片源", systemImage: "antenna.radiowaves.left.and.right")
        }
        .buttonStyle(.borderedProminent)
        .disabled(store.sites.isEmpty || probeStore.isCleaning)
      }

      Button {
        let keys = probeStore.unreachableResults.map(\.siteKey)
        Task { await store.removeUnreachableSites(siteKeys: keys) }
      } label: {
        if probeStore.isCleaning {
          HStack(spacing: 5) {
            ProgressView().controlSize(.small)
            Text("清理中…")
          }
        } else {
          Label("一键清理失联源 (\(probeStore.unreachableCount))", systemImage: "trash")
        }
      }
      .buttonStyle(.borderedProminent)
      .tint(.red)
      .disabled(probeStore.unreachableCount == 0 || probeStore.isCleaning)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, compactHeader ? 12 : 16)
  }

  private var probingProgressBar: some View {
    VStack(alignment: .leading, spacing: 6) {
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(Color.primary.opacity(0.10))
          Capsule()
            .fill(
              LinearGradient(
                colors: [Color.cyan, Color.accentColor],
                startPoint: .leading,
                endPoint: .trailing
              )
            )
            .frame(width: max(12, geo.size.width * CGFloat(probeStore.progressFraction)))
            .animation(.easeOut(duration: 0.22), value: probeStore.progressFraction)
        }
      }
      .frame(height: 5)

      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.mini)
        Text("正在并发核验 \(probeStore.completed)/\(displayTotal) 个片源…")
          .font(.system(size: 11.5, weight: .medium, design: .rounded))
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Spacer()
        Text("联通 \(probeStore.reachableCount) · 失联 \(probeStore.unreachableCount)")
          .font(.system(size: 11.5, weight: .semibold, design: .rounded))
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
    }
    .padding(.horizontal, 18)
    .padding(.bottom, 10)
  }

  private var cleanupConfirmationBanner: some View {
    HStack(spacing: 8) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 13.5, weight: .semibold))
        .foregroundStyle(Color.green)
      Text(probeStore.lastCleanupMessage)
        .font(.system(size: 12.5, weight: .medium))
      Spacer()
      if !store.removedSiteKeys.isEmpty {
        Button("恢复已隐藏片源 (\(store.removedSiteKeys.count))") {
          Task { await store.restoreAllRemovedSites() }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(Color.green.opacity(0.28), lineWidth: 0.75)
    )
    .padding(.horizontal, 18)
    .padding(.bottom, 10)
  }

  private var filterSegmentedBar: some View {
    HStack(spacing: 8) {
      Picker(
        "筛选状态",
        selection: Binding(
          get: { filterMode },
          set: { next in
            userPickedFilter = true
            filterMode = next
          }
        )
      ) {
        Text("无法联通 (\(probeStore.unreachableCount))").tag("unreachable")
        Text("全部 (\(probeStore.results.count))").tag("all")
        Text("联通正常 (\(probeStore.reachableCount))").tag("reachable")
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .frame(maxWidth: 400)

      Spacer()

      if probeStore.unreachableCount > 0 {
        Text("失联源已置顶排列")
          .font(.system(size: 11))
          .foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 18)
    .padding(.bottom, 10)
  }

  @ViewBuilder
  private var auditResultsBody: some View {
    if probeStore.results.isEmpty && !probeStore.isProbing {
      VStack(spacing: 12) {
        Spacer()
        Image(systemName: "antenna.radiowaves.left.and.right")
          .font(.system(size: 32, weight: .light))
          .foregroundStyle(Color.cyan.opacity(0.85))
        Text("一键核验全部片源联通性")
          .font(.system(size: 15, weight: .bold))
        Text("并发检测当前 \(store.sites.count) 个片源的真实网络可达性与响应延迟，快速定位超时、失联或 HTTP 报错站点并一键清理。")
          .font(.system(size: 12.5))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 440)
        Button {
          userPickedFilter = false
          Task { await store.startSitesConnectivityProbe() }
        } label: {
          Label("立即开始核验", systemImage: "play.fill")
        }
        .buttonStyle(.borderedProminent)
        .disabled(store.sites.isEmpty)
        .padding(.top, 4)
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(24)
    } else if displayedResults.isEmpty {
      VStack(spacing: 10) {
        Spacer()
        Image(systemName: filterMode == "unreachable" ? "checkmark.seal.fill" : "magnifyingglass")
          .font(.system(size: 30, weight: .light))
          .foregroundStyle(filterMode == "unreachable" ? Color.green : Color.secondary)
        Text(
          filterMode == "unreachable"
            ? (probeStore.isProbing ? "暂未发现无法联通片源…" : "当前没有无法联通的片源")
            : "该筛选条件下暂无结果"
        )
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.secondary)
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(20)
    } else {
      ScrollView {
        LazyVStack(spacing: 8) {
          ForEach(displayedResults) { item in
            MarcoSiteProbeResultRow(
              item: item,
              isCleaningRow: cleaningSingleKey == item.siteKey || probeStore.isCleaning
            ) {
              cleaningSingleKey = item.siteKey
              Task {
                _ = await store.removeUnreachableSites(siteKeys: [item.siteKey])
                cleaningSingleKey = nil
              }
            }
          }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
      }
    }
  }

  private var auditFooterBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "shield.lefthalf.filled")
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
      Text("清理的失联源会被安全隐藏，随时可通过「恢复已隐藏片源」一键还原。")
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .lineLimit(1)

      Spacer(minLength: 8)

      if let onDismiss = onDismiss {
        if !store.removedSiteKeys.isEmpty {
          Button("恢复已隐藏片源 (\(store.removedSiteKeys.count))") {
            Task { await store.restoreAllRemovedSites() }
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        Button("完成") {
          onDismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
  }
}

@MainActor
private struct MarcoSiteProbeResultRow: View {
  let item: MarcoSiteConnectivityResult
  let isCleaningRow: Bool
  let onCleanSingle: () -> Void

  private var hostOrApiLabel: String {
    let raw = item.api.trimmingCharacters(in: .whitespacesAndNewlines)
    if let url = URL(string: raw), let host = url.host, !host.isEmpty {
      return host
    }
    return raw.isEmpty ? item.siteKey : raw
  }

  var body: some View {
    HStack(spacing: 12) {
      Circle()
        .fill(item.reachable ? Color.green : Color.red)
        .frame(width: 8, height: 8)

      VStack(alignment: .leading, spacing: 2.5) {
        HStack(spacing: 6) {
          Text(item.siteName.isEmpty ? item.siteKey : item.siteName)
            .font(.system(size: 13.5, weight: .semibold))
            .lineLimit(1)

          if !item.category.isEmpty {
            Text(item.category)
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(Color.primary.opacity(0.06), in: Capsule())
          }
        }

        Text(hostOrApiLabel)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 8)

      if item.reachable {
        Text(item.latencyMs > 0 ? "\(item.latencyMs)ms" : "联通正常")
          .font(.system(size: 11.5, weight: .bold, design: .monospaced))
          .foregroundStyle(Color.green)
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(Color.green.opacity(0.12), in: Capsule())
          .overlay(Capsule().strokeBorder(Color.green.opacity(0.28), lineWidth: 0.7))
      } else {
        Text(item.conciseFailureReason)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(Color.red)
          .lineLimit(1)
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(Color.red.opacity(0.12), in: Capsule())
          .overlay(Capsule().strokeBorder(Color.red.opacity(0.28), lineWidth: 0.7))

        Button(role: .destructive) {
          onCleanSingle()
        } label: {
          if isCleaningRow {
            ProgressView().controlSize(.mini)
          } else {
            Text("清理")
              .font(.system(size: 11.5, weight: .semibold))
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isCleaningRow)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(
          item.reachable
            ? Color(nsColor: .controlBackgroundColor).opacity(0.68)
            : Color.red.opacity(0.055)
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(
          item.reachable ? Color.primary.opacity(0.07) : Color.red.opacity(0.18),
          lineWidth: 0.8
        )
    )
  }
}

@MainActor
struct MarcoSiteConnectivityAuditSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    MarcoSiteConnectivityAuditView(store: store, compactHeader: false) {
      dismiss()
    }
    .frame(width: 740, height: 580)
    .onAppear {
      if store.siteProbeStore.results.isEmpty
          && !store.siteProbeStore.isProbing
          && !store.sites.isEmpty {
        Task { await store.startSitesConnectivityProbe() }
      }
    }
  }
}
