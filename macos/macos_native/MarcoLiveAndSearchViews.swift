// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import CoreFoundation
import Foundation
import SwiftUI
import UniformTypeIdentifiers

private func marcoLiveSearchGlassFill(isDark: Bool, hovered: Bool = false) -> Color {
  if isDark {
    return Color.white.opacity(hovered ? 0.125 : 0.075)
  }
  return Color.black.opacity(hovered ? 0.075 : 0.045)
}

private func marcoLiveSearchGlassBorder(isDark: Bool, hovered: Bool = false) -> Color {
  if isDark {
    return Color.white.opacity(hovered ? 0.32 : 0.14)
  }
  return Color.black.opacity(hovered ? 0.18 : 0.09)
}

private struct MarcoLiveIndexedChannel: Identifiable {
  let id: String
  let index: Int
  let channel: MarcoLiveChannel
}

private struct MarcoSearchIndexedVideo: Identifiable {
  let id: String
  let video: MarcoVideo
}

// MARK: - Spatial Glass Live TV View

@MainActor
struct MarcoLiveView: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  @Namespace private var liveGroupNamespace

  @State private var selectedGroupName: String = ""
  @State private var channelFilter: String = ""
  @State private var showImportLiveSheet = false

  private var currentLiveSource: MarcoLiveSource? {
    store.lives.first(where: { $0.id == store.selectedLiveSourceId }) ?? store.lives.first
  }

  private var allChannelsFlat: [MarcoLiveChannel] {
    store.liveGroups.flatMap { $0.channels }
  }

  private var visibleChannels: [MarcoLiveChannel] {
    let base: [MarcoLiveChannel]
    if selectedGroupName.isEmpty {
      base = allChannelsFlat
    } else {
      base = store.liveGroups.first(where: { $0.name == selectedGroupName })?.channels ?? []
    }
    let query = channelFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return base.filter { ch in
      if store.settings.liveHideUnreachable && ch.health.lowercased() == "unreachable" {
        return false
      }
      if query.isEmpty { return true }
      return ch.name.lowercased().contains(query) || ch.group.lowercased().contains(query)
    }
  }

  var body: some View {
    VStack(spacing: 12) {
      floatingLiveControlDeck
        .padding(.top, MarcoCinemaMetrics.topBarClearance)

      if !store.liveGroups.isEmpty {
        groupPillBar
      }

      channelContentArea
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task {
      if !store.lives.isEmpty && store.liveGroups.isEmpty && !store.isLoadingLive {
        await store.loadLiveGroups(forceRefresh: false)
      }
    }
    .sheet(isPresented: $showImportLiveSheet) {
      MarcoImportStandaloneLiveSheet(store: store)
    }
  }

  // MARK: - Floating Spatial Glass Control Deck

  private var floatingLiveControlDeck: some View {
    HStack(spacing: 10) {
      if !store.lives.isEmpty {
        Menu {
          ForEach(store.lives) { source in
            let isCurrent = source.id == (currentLiveSource?.id ?? "")
            Button {
              guard source.id != store.selectedLiveSourceId else { return }
              store.selectedLiveSourceId = source.id
              selectedGroupName = ""
              Task { await store.loadLiveGroups(sourceId: source.id, forceRefresh: false) }
            } label: {
              let label = source.name.isEmpty ? source.id : source.name
              if isCurrent {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "dot.radiowaves.left.and.right")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(Color.cyan)
            Text(currentLiveSource?.name ?? "直播源")
              .font(.system(size: 12.5, weight: .semibold))
              .lineLimit(1)
              .frame(maxWidth: 168, alignment: .leading)
            Image(systemName: "chevron.down")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 14)
          .frame(height: 34)
          .background(.ultraThinMaterial, in: Capsule())
          .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()

        if let currentSource = currentLiveSource, currentSource.isStandalone {
          Button {
            Task { await store.deleteStandaloneLive(id: currentSource.id) }
          } label: {
            Image(systemName: "trash")
              .font(.system(size: 12))
              .foregroundStyle(Color.red.opacity(0.9))
              .frame(width: 34, height: 34)
              .background(.ultraThinMaterial, in: Circle())
              .overlay(Circle().strokeBorder(Color.red.opacity(0.28), lineWidth: 0.8))
          }
          .buttonStyle(.plain)
          .help("删除独立直播源")
        }
      }

      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
        TextField("搜索电视台或分组…", text: $channelFilter)
          .textFieldStyle(.plain)
          .font(.system(size: 13))
        if !channelFilter.isEmpty {
          Button {
            channelFilter = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 14)
      .frame(minWidth: 180, maxWidth: 250, minHeight: 34, maxHeight: 34)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))

      Spacer(minLength: 8)

      if store.isProbingLive && !store.liveProbeProgressText.isEmpty {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text(store.liveProbeProgressText)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(.ultraThinMaterial, in: Capsule())
      }

      Button {
        Task { await store.probeCurrentLiveSource() }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: store.isProbingLive ? "stop.circle.fill" : "speedometer")
            .font(.system(size: 12, weight: .semibold))
          Text(store.isProbingLive ? "停止测速" : "频道测速")
            .font(.system(size: 12.5, weight: .medium))
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.8))
      }
      .buttonStyle(.plain)
      .disabled(store.lives.isEmpty || store.liveGroups.isEmpty)

      Button {
        let nextVal = !store.settings.liveHideUnreachable
        Task { await store.updateSettings(["liveHideUnreachable": nextVal]) }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: store.settings.liveHideUnreachable ? "eye.slash.fill" : "eye")
            .font(.system(size: 11.5, weight: .semibold))
          Text("隐藏失效")
            .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(store.settings.liveHideUnreachable ? Color.cyan : Color.secondary)
        .padding(.horizontal, 13)
        .frame(height: 34)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(
              store.settings.liveHideUnreachable ? Color.cyan.opacity(0.42) : Color.white.opacity(0.14),
              lineWidth: 0.8
            )
        )
      }
      .buttonStyle(.plain)

      Button {
        showImportLiveSheet = true
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "plus")
            .font(.system(size: 11.5, weight: .bold))
          Text("导入直播源")
            .font(.system(size: 12.5, weight: .semibold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Color.white, in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
  }

  // MARK: - Group Pills

  private var groupPillBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 7) {
        groupPillButton(title: "全部频道", count: allChannelsFlat.count, groupKey: "")
        ForEach(store.liveGroups) { group in
          groupPillButton(
            title: group.name.isEmpty ? "未分组" : group.name,
            count: group.channels.count,
            groupKey: group.name
          )
        }
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
      .padding(.vertical, 4)
    }
    .scrollClipDisabled()
  }

  private func groupPillButton(title: String, count: Int, groupKey: String) -> some View {
    let isSelected = selectedGroupName == groupKey
    let isDark = colorScheme == .dark
    return Button {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
        selectedGroupName = groupKey
      }
    } label: {
      HStack(spacing: 5) {
        Text(title)
          .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
        Text("\(count)")
          .font(.system(size: 10.5, weight: .bold, design: .rounded))
          .opacity(isSelected ? 0.85 : 0.60)
      }
      .foregroundStyle(isSelected ? Color.black : Color.primary)
      .padding(.horizontal, 14)
      .padding(.vertical, 7)
      .background {
        if isSelected {
          Capsule()
            .fill(Color.white)
            .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
            .matchedGeometryEffect(id: "marcoActiveLiveGroup", in: liveGroupNamespace)
        } else {
          Capsule()
            .fill(marcoLiveSearchGlassFill(isDark: isDark))
            .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.8))
        }
      }
    }
    .buttonStyle(.plain)
  }

  // MARK: - Channel Grid

  @ViewBuilder
  private var channelContentArea: some View {
    if store.lives.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "dot.radiowaves.left.and.right",
          title: "尚未配置电视直播源",
          message: "您可以通过导入多仓/单仓订阅自动带入直播列表，或直接导入独立的 M3U / TXT 直播源文件。",
          actionTitle: "导入独立直播源"
        ) {
          showImportLiveSheet = true
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if let err = store.liveError, !err.isEmpty, store.liveGroups.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "exclamationmark.triangle",
          title: "直播频道加载失败",
          message: err,
          actionTitle: "重新加载"
        ) {
          Task { await store.loadLiveGroups(forceRefresh: true) }
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if store.isLoadingLive && store.liveGroups.isEmpty {
      VStack(spacing: 12) {
        Spacer()
        ProgressView("正在解析直播频道列表…")
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if visibleChannels.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "tv.slash",
          title: "没有符合条件的频道",
          message: channelFilter.isEmpty
            ? "当前分组暂无可用频道，可尝试关闭「隐藏失效」或切换其他直播源。"
            : "未找到包含「\(channelFilter)」的频道。",
          actionTitle: channelFilter.isEmpty ? nil : "清除筛选"
        ) {
          channelFilter = ""
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView(.vertical, showsIndicators: false) {
        let indexedChannels = visibleChannels.enumerated().map { idx, ch in
          MarcoLiveIndexedChannel(id: "\(ch.id)|\(ch.group)|\(idx)", index: idx, channel: ch)
        }
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 232, maximum: 300), spacing: 16)],
          spacing: 16
        ) {
          ForEach(indexedChannels) { entry in
            MarcoLiveChannelCard(
              channel: entry.channel,
              onPlayStream: { streamIdx in
                playLiveChannel(entry.channel, channelIndex: entry.index, streamIndex: streamIdx)
              }
            )
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
        .padding(.top, 14)
        .padding(.bottom, 42)
      }
    }
  }

  private func episodesForChannel(_ channel: MarcoLiveChannel) -> [MarcoEpisode] {
    if !channel.streams.isEmpty {
      return channel.streams
    }
    return channel.urls.enumerated().map { idx, url in
      MarcoEpisode(name: "线路 \(idx + 1)", url: url)
    }
  }

  private func playLiveChannel(_ channel: MarcoLiveChannel, channelIndex: Int, streamIndex: Int) {
    let episodes = episodesForChannel(channel)
    guard !episodes.isEmpty else {
      store.showToast("该频道暂无可播放的直播流地址", isError: true)
      return
    }
    let clampedIndex = max(0, min(streamIndex, episodes.count - 1))
    let request = MarcoPlaybackRequest(
      siteKey: store.selectedLiveSourceId,
      siteName: currentLiveSource?.name ?? "电视直播",
      videoId: channel.id,
      title: channel.name,
      poster: channel.logo,
      lineName: channel.group.isEmpty ? "直播" : channel.group,
      episodes: episodes,
      initialEpisodeIndex: clampedIndex,
      isLive: true,
      liveChannels: visibleChannels,
      initialLiveChannelIndex: channelIndex
    )
    store.startPlayback(request: request)
  }
}

// MARK: - Spatial Glass Live Channel Card

@MainActor
private struct MarcoLiveChannelCard: View {
  let channel: MarcoLiveChannel
  let onPlayStream: (Int) -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false
  @State private var channelAccent: Color? = nil

  private var streamList: [MarcoEpisode] {
    if !channel.streams.isEmpty {
      return channel.streams
    }
    return channel.urls.enumerated().map { idx, url in
      MarcoEpisode(name: "线路 \(idx + 1)", url: url)
    }
  }

  private var healthColor: Color {
    switch channel.health.lowercased() {
    case "fast": return .green
    case "smooth": return .cyan
    case "slow": return .orange
    case "unreachable": return .red
    default: return .secondary.opacity(0.45)
    }
  }

  private var healthLabel: String {
    switch channel.health.lowercased() {
    case "fast":
      if let ms = channel.latencyMs { return "\(ms)ms" }
      return "极速"
    case "smooth":
      if let ms = channel.latencyMs { return "\(ms)ms" }
      return "流畅"
    case "slow":
      if let ms = channel.latencyMs { return "\(ms)ms" }
      return "偏慢"
    case "unreachable":
      return "失效"
    default:
      if let ms = channel.latencyMs { return "\(ms)ms" }
      return ""
    }
  }

  private var stationInitial: String {
    let trimmed = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "TV" }
    return String(first).uppercased()
  }

  var body: some View {
    let isDark = colorScheme == .dark
    HStack(spacing: 13) {
      ZStack {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(Color.white.opacity(0.08))
          .frame(width: 46, height: 46)

        if !channel.logo.isEmpty {
          MarcoPosterImageView(
            urlString: channel.logo,
            title: channel.name,
            videoId: channel.id,
            siteKey: "live",
            cornerRadius: 11,
            contentMode: .fit,
            placeholderSymbol: "tv",
            decodeTier: .card
          )
          .frame(width: 46, height: 46)
        } else {
          Text(stationInitial)
            .font(.system(size: 16, weight: .bold, design: .rounded))
            .foregroundStyle(Color.cyan)
        }
      }

      VStack(alignment: .leading, spacing: 4) {
        Text(channel.name.isEmpty ? "未命名频道" : channel.name)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        HStack(spacing: 6) {
          if !channel.group.isEmpty {
            Text(channel.group)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }

          let totalStreams = max(channel.streams.count, channel.urls.count)
          if totalStreams > 0 {
            Text("\(totalStreams) 路")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(Color.primary.opacity(0.08), in: Capsule())
          }
        }
      }

      Spacer(minLength: 4)

      VStack(alignment: .trailing, spacing: 5) {
        HStack(spacing: 4) {
          Circle()
            .fill(healthColor)
            .frame(width: 6.5, height: 6.5)
          if !healthLabel.isEmpty {
            Text(healthLabel)
              .font(.system(size: 10.5, weight: .medium, design: .monospaced))
              .foregroundStyle(healthColor)
          }
        }
        Image(systemName: "play.fill")
          .font(.system(size: 10.5, weight: .bold))
          .foregroundStyle(isHovered ? Color.primary : Color.secondary.opacity(0.40))
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(
      marcoLiveSearchGlassFill(isDark: isDark, hovered: isHovered),
      in: RoundedRectangle(cornerRadius: 16, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.85)
    )
    .marcoSpatialHoverCard(
      cornerRadius: 16,
      maxTilt: 5.5,
      liftScale: 1.03,
      liftY: -4,
      glowColor: channelAccent ?? healthColor
    ) { hovering in
      withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
        isHovered = hovering
      }
      if hovering && !channel.logo.isEmpty {
        if channelAccent == nil,
           let cached = MarcoPosterImageCache.shared.cachedDominantColor(
             siteKey: "live",
             videoId: channel.id,
             title: channel.name,
             rawUrl: channel.logo
           ) {
          channelAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: "live",
          videoId: channel.id,
          title: channel.name,
          rawUrl: channel.logo
        )
      }
    }
    .zIndex(isHovered ? 25 : 0)
    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .onTapGesture {
      onPlayStream(0)
    }
    .contextMenu {
      Button {
        onPlayStream(0)
      } label: {
        Label("立即播放默认线路", systemImage: "play.fill")
      }

      if streamList.count > 1 {
        Divider()
        Menu("选择直播线路（共 \(streamList.count) 路）") {
          ForEach(Array(streamList.enumerated()), id: \.offset) { idx, ep in
            Button {
              onPlayStream(idx)
            } label: {
              Text(ep.name.isEmpty ? "线路 \(idx + 1)" : ep.name)
            }
          }
        }
      }
    }
  }
}

// MARK: - Inline Standalone Live Source Import Sheet

@MainActor
private struct MarcoImportStandaloneLiveSheet: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.dismiss) private var dismiss

  @State private var name = ""
  @State private var url = ""
  @State private var inlineContent = ""
  @State private var userAgent = ""
  @State private var isSubmitting = false

  private var canSubmit: Bool {
    !isSubmitting
      && (!url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !inlineContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("导入独立直播源", systemImage: "dot.radiowaves.left.and.right")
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
        TextField("直播源名称（可选）", text: $name, prompt: Text("例如：我的 M3U 直播列表"))
        TextField("订阅链接（M3U / TXT）", text: $url, prompt: Text("支持 HTTP / HTTPS 直播源地址"))
        TextField("自定义 User-Agent（可选）", text: $userAgent, prompt: Text("留空则使用默认桌面端 UA"))

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("或粘贴直播源文本内容 / 从本地导入")
              .font(.caption)
              .foregroundStyle(.secondary)
            Spacer()
            Button("选择本地文件…") {
              pickLocalLiveFile()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }

          TextEditor(text: $inlineContent)
            .font(.system(size: 12, design: .monospaced))
            .frame(height: 118)
            .overlay(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.8)
            )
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
          submitImport()
        } label: {
          if isSubmitting {
            ProgressView().controlSize(.small)
          } else {
            Text("导入直播源")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSubmit)
        .keyboardShortcut(.defaultAction)
      }
      .padding(16)
    }
    .frame(width: 520, height: 430)
  }

  private func pickLocalLiveFile() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.plainText, .data]
    panel.message = "选择本地 M3U / M3U8 / TXT 直播源文件"
    if panel.runModal() == .OK, let fileUrl = panel.url {
      let accessed = fileUrl.startAccessingSecurityScopedResource()
      defer {
        if accessed {
          fileUrl.stopAccessingSecurityScopedResource()
        }
      }
      do {
        let data = try Data(contentsOf: fileUrl)
        let gb18030 = String.Encoding(
          rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
          )
        )
        if let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030) {
          inlineContent = content
          if name.isEmpty {
            name = fileUrl.deletingPathExtension().lastPathComponent
          }
        } else {
          store.showToast("无法解码所选直播源文件（支持 UTF-8 / GB18030）", isError: true)
        }
      } catch {
        store.showToast("读取直播源文件失败：\(error.localizedDescription)", isError: true)
      }
    }
  }

  private func submitImport() {
    isSubmitting = true
    Task {
      let ok = await store.importStandaloneLive(
        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
        url: url.trimmingCharacters(in: .whitespacesAndNewlines),
        inlineContent: inlineContent,
        userAgent: userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
      )
      isSubmitting = false
      if ok {
        dismiss()
      }
    }
  }
}

// MARK: - Spotlight-Caliber Spatial Glass Global Search View (Decoupled MarcoSearchStore)

@MainActor
struct MarcoSearchView: View {
  let store: MarcoAppStore

  var body: some View {
    MarcoSearchContentView(store: store, searchStore: store.searchStore)
  }
}

@MainActor
private struct MarcoSearchHistoryStripView: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  let onSelectTerm: (String) -> Void

  var body: some View {
    if !store.searchHistory.isEmpty {
      let isDark = colorScheme == .dark
      HStack(spacing: 10) {
        Text("最近搜索")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(.secondary)
          .fixedSize()

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 7) {
            ForEach(Array(store.searchHistory.prefix(16).enumerated()), id: \.offset) { _, term in
              Button {
                onSelectTerm(term)
              } label: {
                Text(term)
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(.primary.opacity(0.86))
                  .padding(.horizontal, 12)
                  .padding(.vertical, 5)
                  .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
                  .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.8))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.vertical, 2)
        }
        .clipped()

        Button {
          Task { await store.clearSearchHistory() }
        } label: {
          Text("清空")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .fixedSize()
      }
    }
  }
}

@MainActor
private struct MarcoSearchIdleSurfaceView: View {
  @ObservedObject var store: MarcoAppStore

  private struct MarcoSearchTrendingEntry: Identifiable {
    let id: String
    let video: MarcoVideo
    let isCurated: Bool
  }

  private var searchableSiteCount: Int {
    store.sites.filter { $0.searchable && $0.supported }.count
  }

  private var trendingSearchPicks: [MarcoSearchTrendingEntry] {
    var out: [MarcoSearchTrendingEntry] = []
    var seen = Set<String>()
    for module in store.curatedModules.prefix(2) {
      for video in module.videos.prefix(8) {
        let key = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !seen.contains(key) else { continue }
        seen.insert(key)
        out.append(MarcoSearchTrendingEntry(id: "c:\(video.siteKey):\(video.id):\(key)", video: video, isCurated: true))
        if out.count >= 12 { return out }
      }
    }
    for video in store.homeVideos.prefix(12) {
      let key = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !seen.contains(key) else { continue }
      seen.insert(key)
      out.append(MarcoSearchTrendingEntry(id: "h:\(video.siteKey):\(video.id):\(key)", video: video, isCurated: false))
      if out.count >= 12 { return out }
    }
    return out
  }

  var body: some View {
    if store.sites.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "magnifyingglass",
          title: "尚未配置片源",
          message: "导入配置源或连接 Emby 媒体库后，即可跨所有可搜索片源并行检索影片。",
          actionTitle: "导入配置源"
        ) {
          store.showImportConfigSheet = true
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      let picks = trendingSearchPicks
      if picks.isEmpty {
        VStack {
          Spacer()
          MarcoEmptyStateCard(
            symbol: "sparkle.magnifyingglass",
            title: "输入关键词开启全网并行聚合搜索",
            message: "Marco Movie 将并发请求已启用的 \(searchableSiteCount) 个片源，实时汇总 4K 网盘与直连线路。"
          )
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 26) {
            HStack {
              Spacer()
              MarcoEmptyStateCard(
                symbol: "sparkle.magnifyingglass",
                title: "输入关键词开启全网并行聚合搜索",
                message: "Marco Movie 将并发请求已启用的 \(searchableSiteCount) 个片源，实时汇总 4K 网盘与直连线路。"
              )
              Spacer()
            }
            .padding(.top, 12)

            VStack(alignment: .leading, spacing: 14) {
              HStack(spacing: 8) {
                Image(systemName: "flame.fill")
                  .font(.system(size: 15, weight: .semibold))
                  .foregroundStyle(Color.orange)
                Text("热门探索推荐")
                  .font(.system(size: 19, weight: .bold))
                  .foregroundStyle(.primary)
                Text("点击直达影片详情 · 悬停同步氛围光效")
                  .font(.system(size: 12))
                  .foregroundStyle(.secondary)
                Spacer()
              }

              LazyVGrid(
                columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
                spacing: 24
              ) {
                ForEach(picks) { entry in
                  MarcoVideoCardView(
                    store: store,
                    video: entry.video,
                    resolveCurated: entry.isCurated,
                    subtitleMode: store.settings.cardSubtitleMode
                  )
                }
              }
              .padding(.top, 6)
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.bottom, 42)
        }
      }
    }
  }
}

@MainActor
private struct MarcoSearchSourceRailRow: View {
  let title: String
  let count: Int
  let symbolName: String?
  let isSelected: Bool
  let hasExactHit: Bool
  let onSelect: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered: Bool = false

  var body: some View {
    let isDark = colorScheme == .dark
    let selectedBg = isDark ? Color.white : Color.accentColor
    let selectedFg = isDark ? Color.black : Color.white
    let restingBg = isHovered ? Color.primary.opacity(isDark ? 0.075 : 0.055) : Color.clear
    let badgeBg = isSelected
      ? (isDark ? Color.black.opacity(0.10) : Color.white.opacity(0.22))
      : Color.primary.opacity(isDark ? 0.085 : 0.065)
    let badgeFg = isSelected
      ? (isDark ? Color.black.opacity(0.74) : Color.white.opacity(0.95))
      : Color.secondary

    Button(action: onSelect) {
      HStack(spacing: 7) {
        if let symbolName = symbolName {
          Image(systemName: symbolName)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(isSelected ? selectedFg : Color.secondary)
            .frame(width: 14)
        } else if hasExactHit {
          Circle()
            .fill(isSelected ? (isDark ? Color.cyan : Color.white) : Color.cyan)
            .frame(width: 5.5, height: 5.5)
        }

        Text(title)
          .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? selectedFg : Color.primary.opacity(isHovered ? 0.94 : 0.76))
          .lineLimit(1)
          .truncationMode(.tail)

        Spacer(minLength: 6)

        Text("\(count)")
          .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(badgeFg)
          .padding(.horizontal, 6.5)
          .padding(.vertical, 2)
          .background(badgeBg, in: Capsule())
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        isSelected ? selectedBg : restingBg,
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    .buttonStyle(.plain)
    .help(title)
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

@MainActor
private struct MarcoSearchSourceListPanel: View {
  let batches: [MarcoSearchResultBatch]
  let totalResultCount: Int
  let normalizedQuery: String
  @Binding var selectedSiteKey: String
  @Binding var filterText: String
  let isPopover: Bool
  var onSelectionCommit: (() -> Void)? = nil

  @Environment(\.colorScheme) private var colorScheme

  private var visibleBatches: [MarcoSearchResultBatch] {
    let keyword = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !keyword.isEmpty else { return batches }
    return batches.filter { batch in
      let name = (batch.siteName.isEmpty ? batch.siteKey : batch.siteName).lowercased()
      return name.contains(keyword) || batch.siteKey.lowercased().contains(keyword)
    }
  }

  private func hasExactTitleHit(_ batch: MarcoSearchResultBatch) -> Bool {
    guard !normalizedQuery.isEmpty else { return false }
    return batch.videos.contains { video in
      MarcoSearchStore.titleRelevanceTier(title: video.title, normalizedQuery: normalizedQuery) == 0
    }
  }

  var body: some View {
    let isDark = colorScheme == .dark
    let filtered = visibleBatches
    let trimmedFilter = filterText.trimmingCharacters(in: .whitespacesAndNewlines)

    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text("命中片源 (\(batches.count))")
          .font(.system(size: 12.5, weight: .bold))
          .foregroundStyle(.primary.opacity(0.88))
          .lineLimit(1)

        Spacer(minLength: 4)

        if !selectedSiteKey.isEmpty {
          Button {
            selectedSiteKey = ""
            onSelectionCommit?()
          } label: {
            Text("清除筛选")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(Color.cyan)
              .padding(.horizontal, 7.5)
              .padding(.vertical, 2.5)
              .background(Color.cyan.opacity(isDark ? 0.14 : 0.10), in: Capsule())
          }
          .buttonStyle(.plain)
          .help("清除来源筛选，显示全部片源结果")
        }
      }
      .padding(.horizontal, 4)

      if batches.count > 6 {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)

          TextField("筛选来源…", text: $filterText)
            .textFieldStyle(.plain)
            .font(.system(size: 12))

          if !filterText.isEmpty {
            Button {
              filterText = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(
          Color.primary.opacity(isDark ? 0.075 : 0.055),
          in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.75)
        )
      }

      ScrollView(.vertical, showsIndicators: true) {
        LazyVStack(alignment: .leading, spacing: 4) {
          if trimmedFilter.isEmpty {
            MarcoSearchSourceRailRow(
              title: "全部来源",
              count: totalResultCount,
              symbolName: "square.grid.2x2.fill",
              isSelected: selectedSiteKey.isEmpty,
              hasExactHit: false
            ) {
              selectedSiteKey = ""
              onSelectionCommit?()
            }

            if !filtered.isEmpty {
              Divider()
                .opacity(isDark ? 0.22 : 0.35)
                .padding(.vertical, 3)
                .padding(.horizontal, 4)
            }
          }

          if filtered.isEmpty {
            Text("无匹配片源")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .center)
              .padding(.vertical, 20)
          } else {
            ForEach(filtered) { batch in
              let displayName = batch.siteName.isEmpty ? batch.siteKey : batch.siteName
              MarcoSearchSourceRailRow(
                title: displayName,
                count: batch.videos.count,
                symbolName: nil,
                isSelected: selectedSiteKey == batch.siteKey,
                hasExactHit: hasExactTitleHit(batch)
              ) {
                selectedSiteKey = batch.siteKey
                onSelectionCommit?()
              }
            }
          }
        }
        .padding(.vertical, 2)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(isPopover ? 14 : 12)
  }
}

@MainActor
struct MarcoSearchContentView: View {
  let store: MarcoAppStore
  @ObservedObject var searchStore: MarcoSearchStore
  @Environment(\.colorScheme) private var colorScheme

  @State private var inputText: String = ""
  @State private var groupBySite: Bool = false
  @State private var showSourceRail: Bool = true
  @State private var showSourcePopover: Bool = false
  @State private var railFilterText: String = ""
  @FocusState private var isSearchFieldFocused: Bool

  private var totalResultCount: Int {
    searchStore.batches.reduce(0) { $0 + $1.videos.count }
  }

  private var filteredBatches: [MarcoSearchResultBatch] {
    if searchStore.selectedSiteKey.isEmpty {
      return searchStore.batches
    }
    return searchStore.batches.filter { $0.siteKey == searchStore.selectedSiteKey }
  }

  private var flattenedVideos: [MarcoVideo] {
    filteredBatches.flatMap { $0.videos }
  }

  private var activeSiteDisplayName: String {
    if searchStore.selectedSiteKey.isEmpty {
      return "全部来源"
    }
    if let hit = searchStore.batches.first(where: { $0.siteKey == searchStore.selectedSiteKey }) {
      return hit.siteName.isEmpty ? hit.siteKey : hit.siteName
    }
    return searchStore.selectedSiteKey
  }

  private var normalizedSearchQuery: String {
    searchStore.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  private var trimmedInputQuery: String {
    inputText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var activeRefreshTargetQuery: String {
    searchStore.query.isEmpty ? trimmedInputQuery : searchStore.query
  }

  private var formattedElapsed: String {
    let ms = max(0, searchStore.elapsedMs)
    if ms < 1000 {
      return "\(ms)ms"
    }
    return String(format: "%.2fs", Double(ms) / 1000.0)
  }

  private var telemetryProgressFraction: Double {
    let denom = max(1, max(searchStore.totalSites, searchStore.completedSites))
    return min(1.0, max(0.0, Double(searchStore.completedSites) / Double(denom)))
  }

  var body: some View {
    GeometryReader { proxy in
      let isWideLayout = proxy.size.width >= 860
      VStack(spacing: 12) {
        floatingSearchDeck(isWideLayout: isWideLayout)
          .padding(.top, MarcoCinemaMetrics.topBarClearance)

        searchResultsArea(isWideLayout: isWideLayout)
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear {
      if inputText.isEmpty && !searchStore.query.isEmpty {
        inputText = searchStore.query
      }
      isSearchFieldFocused = true
    }
    .onChange(of: searchStore.query) { _, newValue in
      if inputText != newValue {
        inputText = newValue
      }
      railFilterText = ""
      showSourcePopover = false
    }
    .onChange(of: showSourceRail) { _, open in
      if open {
        showSourcePopover = false
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MarcoFocusSearchField"))) { _ in
      isSearchFieldFocused = true
    }
  }

  // MARK: - Level 1 & Level 2 Top Search Deck (Zero Overlap)

  private func floatingSearchDeck(isWideLayout: Bool) -> some View {
    let isDark = colorScheme == .dark
    let canSubmit = !trimmedInputQuery.isEmpty
    let canRefresh = !activeRefreshTargetQuery.isEmpty
    let showToolbarRow = searchStore.isSearching || !searchStore.query.isEmpty || !searchStore.batches.isEmpty

    return VStack(alignment: .leading, spacing: 11) {
      // Level 1: Hero Spotlight Search Entry (46pt)
      HStack(spacing: 10) {
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isSearchFieldFocused ? Color.cyan : Color.secondary)

          TextField("跨全站多仓片源检索电影、剧集、动漫、演员…", text: $inputText)
            .textFieldStyle(.plain)
            .font(.system(size: 15.5, weight: .medium))
            .focused($isSearchFieldFocused)
            .onSubmit {
              submitSearch(forceRefresh: false)
            }

          if !inputText.isEmpty {
            Button {
              inputText = ""
              railFilterText = ""
              showSourcePopover = false
              Task { await store.cancelGlobalSearch() }
              searchStore.clearAll()
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 14.5))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("清空搜索词")
          }
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(
              isSearchFieldFocused
                ? Color.cyan.opacity(isDark ? 0.55 : 0.65)
                : marcoLiveSearchGlassBorder(isDark: isDark),
              lineWidth: isSearchFieldFocused ? 1.2 : 0.85
            )
        )

        Button {
          submitSearch(forceRefresh: false)
        } label: {
          Text("搜索")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(isDark ? Color.black : Color.white)
            .padding(.horizontal, 24)
            .frame(height: 46)
            .background(
              (isDark ? Color.white : Color.primary).opacity(canSubmit ? 1.0 : 0.38),
              in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)

        if canRefresh {
          Button {
            let target = activeRefreshTargetQuery
            guard !target.isEmpty else { return }
            inputText = target
            Task { await store.startGlobalSearch(target, forceRefresh: true) }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "arrow.clockwise")
                .font(.system(size: 12.5, weight: .semibold))
              Text("刷新")
                .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.primary.opacity(0.88))
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
            .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.85))
          }
          .buttonStyle(.plain)
          .help("跳过 5 分钟结果缓存，强制重新检索全网片源")
        }

        if searchStore.isSearching {
          Button {
            Task { await store.cancelGlobalSearch() }
          } label: {
            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.small)
              Text("停止")
                .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.primary.opacity(0.90))
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
            .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.85))
          }
          .buttonStyle(.plain)
        }
      }

      // Row 2: Clipped Recent Search History Strip
      MarcoSearchHistoryStripView(store: store) { term in
        inputText = term
        Task { await store.startGlobalSearch(term, forceRefresh: false) }
      }

      // Level 2: Quiet Utility Toolbar (Zero Horizontal ScrollView -> Zero Overlap)
      if showToolbarRow {
        searchUtilityToolbar(isWideLayout: isWideLayout)
      }
    }
    .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
  }

  private func searchUtilityToolbar(isWideLayout: Bool) -> some View {
    let isDark = colorScheme == .dark
    let totalCount = max(searchStore.totalSites, searchStore.completedSites)
    let hasResults = !searchStore.batches.isEmpty

    return HStack(spacing: 10) {
      // Left: Compact Telemetry Pill + Inline Progress
      HStack(spacing: 8) {
        if searchStore.isSearching {
          ProgressView()
            .controlSize(.mini)
            .scaleEffect(0.74)
        } else {
          Image(systemName: "bolt.horizontal.circle.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.cyan)
        }

        Text(
          "已检索 \(searchStore.completedSites)/\(totalCount) 源 · 命中 \(searchStore.hitSiteCount) 源 · \(totalResultCount) 条 · \(formattedElapsed)"
        )
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)

        if searchStore.isSearching {
          ProgressView(value: telemetryProgressFraction, total: 1.0)
            .progressViewStyle(.linear)
            .tint(Color.cyan)
            .frame(width: 56, height: 3)
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
      .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.75))

      // Left-Adjacent: Source Rail Toggle (Wide) or Source Filter Popover Button (Narrow / Collapsed Rail)
      if hasResults {
        if isWideLayout {
          Button {
            withAnimation(.easeInOut(duration: 0.2)) {
              showSourceRail.toggle()
            }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "sidebar.left")
                .font(.system(size: 12, weight: .semibold))
              Text("片源列表")
                .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(
              showSourceRail
                ? (isDark ? Color.white : Color.accentColor)
                : Color.secondary
            )
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(
              showSourceRail
                ? Color.accentColor.opacity(isDark ? 0.22 : 0.12)
                : marcoLiveSearchGlassFill(isDark: isDark),
              in: Capsule()
            )
            .overlay(
              Capsule().strokeBorder(
                showSourceRail
                  ? Color.accentColor.opacity(isDark ? 0.45 : 0.35)
                  : marcoLiveSearchGlassBorder(isDark: isDark),
                lineWidth: 0.75
              )
            )
          }
          .buttonStyle(.plain)
          .fixedSize()
          .help(showSourceRail ? "收起左侧片源筛选栏" : "展开左侧片源筛选栏")

          if !showSourceRail {
            sourceFilterPopoverButton(isDark: isDark)
          }
        } else {
          sourceFilterPopoverButton(isDark: isDark)
        }
      }

      Spacer(minLength: 16)

      // Right: Cleanly Isolated Layout Segmented Control
      if hasResults {
        HStack(spacing: 3) {
          ForEach([(false, "统一网格"), (true, "按源分组")], id: \.0) { mode, label in
            let isSelected = groupBySite == mode
            Button {
              groupBySite = mode
            } label: {
              Text(label)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(
                  isSelected
                    ? (isDark ? Color.black : Color.white)
                    : Color.secondary
                )
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(
                  isSelected ? (isDark ? Color.white : Color.primary) : Color.clear,
                  in: Capsule()
                )
            }
            .buttonStyle(.plain)
          }
        }
        .padding(3)
        .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
        .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.8))
        .fixedSize()
        .layoutPriority(2)
      }
    }
  }

  private func sourceFilterPopoverButton(isDark: Bool) -> some View {
    let hasFilter = !searchStore.selectedSiteKey.isEmpty
    return Button {
      showSourcePopover.toggle()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: hasFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
          .font(.system(size: 12, weight: .semibold))
        Text(hasFilter ? activeSiteDisplayName : "来源筛选 (\(searchStore.batches.count))")
          .font(.system(size: 12, weight: .semibold))
          .lineLimit(1)
          .truncationMode(.tail)
        Image(systemName: "chevron.down")
          .font(.system(size: 9.5, weight: .bold))
          .opacity(0.75)
      }
      .foregroundStyle(hasFilter ? (isDark ? Color.white : Color.accentColor) : Color.primary.opacity(0.86))
      .padding(.horizontal, 11)
      .frame(height: 32)
      .frame(maxWidth: 200)
      .background(
        hasFilter
          ? Color.accentColor.opacity(isDark ? 0.24 : 0.12)
          : marcoLiveSearchGlassFill(isDark: isDark),
        in: Capsule()
      )
      .overlay(
        Capsule().strokeBorder(
          hasFilter
            ? Color.accentColor.opacity(isDark ? 0.48 : 0.36)
            : marcoLiveSearchGlassBorder(isDark: isDark),
          lineWidth: 0.75
        )
      )
    }
    .buttonStyle(.plain)
    .layoutPriority(1)
    .help("选择或检索命中片源")
    .popover(isPresented: $showSourcePopover, arrowEdge: .bottom) {
      MarcoSearchSourceListPanel(
        batches: searchStore.batches,
        totalResultCount: totalResultCount,
        normalizedQuery: normalizedSearchQuery,
        selectedSiteKey: $searchStore.selectedSiteKey,
        filterText: $railFilterText,
        isPopover: true
      ) {
        showSourcePopover = false
      }
      .frame(width: 280, height: 380)
    }
  }

  // MARK: - Level 3 Two-Column Desktop Results Workspace

  @ViewBuilder
  private func searchResultsArea(isWideLayout: Bool) -> some View {
    if searchStore.query.isEmpty && searchStore.batches.isEmpty {
      MarcoSearchIdleSurfaceView(store: store)
    } else if searchStore.isSearching && searchStore.batches.isEmpty {
      if !searchStore.localPreviewVideos.isEmpty {
        ScrollView(.vertical, showsIndicators: false) {
          let isDark = colorScheme == .dark
          let indexedLocal = searchStore.localPreviewVideos.enumerated().map { idx, video in
            MarcoSearchIndexedVideo(id: "local:\(video.siteKey)|\(video.id)|\(idx)", video: video)
          }
          VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
              Image(systemName: "bolt.fill")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(Color.yellow)
              Text("本地片库秒出匹配 · 正在并行检索全网片源…")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.primary)
              Text("\(searchStore.localPreviewVideos.count) 条即时命中")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.cyan)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.32), lineWidth: 0.75))
              Spacer()
              ProgressView()
                .controlSize(.small)
            }

            LazyVGrid(
              columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
              spacing: 24
            ) {
              ForEach(indexedLocal) { entry in
                MarcoVideoCardView(
                  store: store,
                  video: entry.video,
                  showSiteBadge: true,
                  subtitleMode: store.settings.cardSubtitleMode
                )
              }
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.top, 14)
          .padding(.bottom, 42)
        }
      } else {
        VStack(spacing: 12) {
          Spacer()
          ProgressView("正在跨片源并行搜索「\(searchStore.query)」…")
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    } else if !searchStore.isSearching && searchStore.batches.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "doc.text.magnifyingglass",
          title: "未找到「\(searchStore.query)」的相关影片",
          message: "建议尝试精简片名关键词，或在右上角「多仓」合并更多子仓片源后再试。"
        )
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      let isDark = colorScheme == .dark
      let showRailColumn = isWideLayout && showSourceRail

      HStack(alignment: .top, spacing: 14) {
        if showRailColumn {
          // Recessed 224pt Vertical Source Navigation Rail
          MarcoSearchSourceListPanel(
            batches: searchStore.batches,
            totalResultCount: totalResultCount,
            normalizedQuery: normalizedSearchQuery,
            selectedSiteKey: $searchStore.selectedSiteKey,
            filterText: $railFilterText,
            isPopover: false
          )
          .frame(width: 224)
          .frame(maxHeight: .infinity)
          .background(
            Color.white.opacity(isDark ? 0.045 : 0.62),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.8)
          )
          .clipped()
          .padding(.leading, MarcoCinemaMetrics.horizontalGutter)
          .padding(.top, 6)
          .padding(.bottom, 22)
        }

        // Spacious Full-Height Results Content Stage
        resultsContentScrollView(hasLeadingRail: showRailColumn)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func resultsContentScrollView(hasLeadingRail: Bool) -> some View {
    let isDark = colorScheme == .dark
    let subtitleMode = store.settings.cardSubtitleMode
    let leadingInset: CGFloat = hasLeadingRail ? 8 : MarcoCinemaMetrics.horizontalGutter

    return ScrollView(.vertical, showsIndicators: false) {
      if groupBySite && searchStore.selectedSiteKey.isEmpty {
        LazyVStack(alignment: .leading, spacing: 28) {
          ForEach(filteredBatches) { batch in
            let indexedBatchVideos = batch.videos.enumerated().map { idx, video in
              MarcoSearchIndexedVideo(id: "b:\(batch.siteKey)|\(video.id)|\(idx)", video: video)
            }
            VStack(alignment: .leading, spacing: 14) {
              HStack(spacing: 9) {
                Text(batch.siteName.isEmpty ? batch.siteKey : batch.siteName)
                  .font(.system(size: 17, weight: .bold))
                  .foregroundStyle(.primary)
                  .lineLimit(1)

                Text("\(batch.videos.count) 条结果")
                  .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 9)
                  .padding(.vertical, 3)
                  .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
                  .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.75))

                Spacer()

                Button {
                  searchStore.selectedSiteKey = batch.siteKey
                } label: {
                  Text("只看此源")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
              }

              LazyVGrid(
                columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
                spacing: 24
              ) {
                ForEach(indexedBatchVideos) { entry in
                  MarcoVideoCardView(
                    store: store,
                    video: entry.video,
                    showSiteBadge: false,
                    subtitleMode: subtitleMode
                  )
                }
              }
            }
          }
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, MarcoCinemaMetrics.horizontalGutter)
        .padding(.top, 10)
        .padding(.bottom, 42)
      } else {
        let indexedFlattened = flattenedVideos.enumerated().map { idx, video in
          MarcoSearchIndexedVideo(id: "f:\(video.siteKey)|\(video.id)|\(idx)", video: video)
        }
        VStack(alignment: .leading, spacing: 16) {
          if !searchStore.selectedSiteKey.isEmpty {
            HStack(spacing: 9) {
              Text(activeSiteDisplayName)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

              Text("\(flattenedVideos.count) 条结果")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(marcoLiveSearchGlassFill(isDark: isDark), in: Capsule())
                .overlay(Capsule().strokeBorder(marcoLiveSearchGlassBorder(isDark: isDark), lineWidth: 0.75))

              Spacer()

              Button {
                searchStore.selectedSiteKey = ""
              } label: {
                Text("查看全部来源")
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(Color.cyan)
              }
              .buttonStyle(.plain)
            }
          }

          LazyVGrid(
            columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
            spacing: 24
          ) {
            ForEach(indexedFlattened) { entry in
              MarcoVideoCardView(
                store: store,
                video: entry.video,
                showSiteBadge: searchStore.selectedSiteKey.isEmpty,
                subtitleMode: subtitleMode
              )
            }
          }
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, MarcoCinemaMetrics.horizontalGutter)
        .padding(.top, 10)
        .padding(.bottom, 42)
      }
    }
  }

  private func submitSearch(forceRefresh: Bool) {
    let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    Task { await store.startGlobalSearch(trimmed, forceRefresh: forceRefresh) }
  }
}
