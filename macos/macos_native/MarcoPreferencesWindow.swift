// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Standalone Native macOS Preferences Window Controller (⌘,)

@MainActor
final class MarcoPreferencesWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
  static let shared = MarcoPreferencesWindowController()

  private var window: NSWindow?
  private var toolbar: NSToolbar?
  private var hostingController: NSHostingController<MarcoPreferencesPaneRootView>?
  private var currentPane: MarcoPreferencesPane = .general
  private weak var store: MarcoAppStore?

  private override init() {
    super.init()
  }

  private static func toolbarItemIdentifier(for pane: MarcoPreferencesPane) -> NSToolbarItem.Identifier {
    NSToolbarItem.Identifier("marco.pref.\(pane.rawValue)")
  }

  private static func pane(for identifier: NSToolbarItem.Identifier) -> MarcoPreferencesPane? {
    MarcoPreferencesPane.allCases.first { toolbarItemIdentifier(for: $0) == identifier }
  }

  func show(store: MarcoAppStore, pane: MarcoPreferencesPane = .general) {
    self.store = store
    if let existingWindow = self.window {
      selectPane(pane, animated: existingWindow.isVisible)
      existingWindow.makeKeyAndOrderFront(nil)
      NSApp.activate()
      return
    }

    let contentRect = NSRect(x: 0, y: 0, width: pane.preferredWidth, height: pane.preferredHeight)
    let win = NSWindow(
      contentRect: contentRect,
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    win.toolbarStyle = .preference
    win.title = pane.title
    win.isReleasedWhenClosed = false
    win.isRestorable = false
    win.tabbingMode = .disallowed
    win.delegate = self

    let tb = NSToolbar(identifier: NSToolbar.Identifier("MarcoPreferencesToolbar"))
    tb.delegate = self
    tb.displayMode = .iconAndLabel
    tb.allowsUserCustomization = false
    tb.autosavesConfiguration = false
    tb.selectedItemIdentifier = Self.toolbarItemIdentifier(for: pane)
    win.toolbar = tb

    let rootView = MarcoPreferencesPaneRootView(store: store, pane: pane)
    let host = NSHostingController(rootView: rootView)
    win.contentViewController = host
    win.setContentSize(NSSize(width: pane.preferredWidth, height: pane.preferredHeight))
    win.center()

    self.window = win
    self.toolbar = tb
    self.hostingController = host
    self.currentPane = pane

    win.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func selectPane(_ pane: MarcoPreferencesPane, animated: Bool) {
    guard let store = self.store, let win = self.window else { return }
    currentPane = pane
    toolbar?.selectedItemIdentifier = Self.toolbarItemIdentifier(for: pane)
    win.title = pane.title
    hostingController?.rootView = MarcoPreferencesPaneRootView(store: store, pane: pane)

    let targetContentSize = NSSize(width: pane.preferredWidth, height: pane.preferredHeight)
    let currentFrame = win.frame
    let newFrameSize = win.frameRect(
      forContentRect: NSRect(origin: .zero, size: targetContentSize)
    ).size
    var targetFrame = NSRect(
      x: currentFrame.origin.x,
      y: currentFrame.maxY - newFrameSize.height,
      width: newFrameSize.width,
      height: newFrameSize.height
    )

    if let visible = (win.screen ?? NSScreen.main)?.visibleFrame {
      if targetFrame.minY < visible.minY {
        targetFrame.origin.y = visible.minY
      }
      if targetFrame.maxY > visible.maxY {
        targetFrame.origin.y = max(visible.minY, visible.maxY - targetFrame.height)
      }
    }

    win.setFrame(targetFrame, display: true, animate: animated && win.isVisible)
  }

  @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
    guard let pane = Self.pane(for: sender.itemIdentifier) else { return }
    selectPane(pane, animated: true)
  }

  // MARK: - NSToolbarDelegate

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    MarcoPreferencesPane.allCases.map { Self.toolbarItemIdentifier(for: $0) }
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    MarcoPreferencesPane.allCases.map { Self.toolbarItemIdentifier(for: $0) }
  }

  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    MarcoPreferencesPane.allCases.map { Self.toolbarItemIdentifier(for: $0) }
  }

  func toolbar(
    _ toolbar: NSToolbar,
    itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let pane = Self.pane(for: itemIdentifier) else { return nil }
    let item = NSToolbarItem(itemIdentifier: itemIdentifier)
    item.label = pane.title
    item.paletteLabel = pane.title
    item.toolTip = pane.title
    item.image = NSImage(systemSymbolName: pane.symbolName, accessibilityDescription: pane.title)
    item.target = self
    item.action = #selector(toolbarItemClicked(_:))
    return item
  }

  // MARK: - NSWindowDelegate

  func windowWillClose(_ notification: Notification) {
    // Keep window reusable with isReleasedWhenClosed = false so reopening restores position.
  }
}

// MARK: - Standalone Native macOS About Window Controller

@MainActor
final class MarcoAboutWindowController: NSObject, NSWindowDelegate {
  static let shared = MarcoAboutWindowController()

  private var window: NSWindow?
  private var hostingController: NSHostingController<MarcoAboutPreferencesPane>?

  private override init() {
    super.init()
  }

  func show(store: MarcoAppStore) {
    if let existingWindow = self.window {
      hostingController?.rootView = MarcoAboutPreferencesPane(store: store)
      existingWindow.makeKeyAndOrderFront(nil)
      NSApp.activate()
      return
    }

    let contentSize = NSSize(width: 480, height: 540)
    let win = NSWindow(
      contentRect: NSRect(origin: .zero, size: contentSize),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    win.title = "关于 Marco Movie"
    win.isReleasedWhenClosed = false
    win.isRestorable = false
    win.tabbingMode = .disallowed
    win.delegate = self

    let host = NSHostingController(rootView: MarcoAboutPreferencesPane(store: store))
    win.contentViewController = host
    win.setContentSize(contentSize)
    win.center()

    self.window = win
    self.hostingController = host

    win.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }
}

// MARK: - Root Pane Switcher

@MainActor
struct MarcoPreferencesPaneRootView: View {
  @ObservedObject var store: MarcoAppStore
  let pane: MarcoPreferencesPane

  var body: some View {
    Group {
      switch pane {
      case .general:
        MarcoGeneralPreferencesPane(store: store)
      case .playback:
        MarcoPlaybackPreferencesPane(store: store)
      case .danmaku:
        MarcoDanmakuPreferencesPane(store: store)
      case .sources:
        MarcoSourcesPreferencesPane(store: store)
      case .netdisk:
        MarcoNetdiskPreferencesPane(store: store)
      case .sync:
        MarcoSyncPreferencesPane(store: store)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// MARK: - Helper Utilities

private func marcoNearestDouble(_ value: Double, in options: [Double], fallback: Double) -> Double {
  guard let best = options.min(by: { abs($0 - value) < abs($1 - value) }) else {
    return fallback
  }
  return best
}

private func marcoNearestInt(_ value: Int, in options: [Int], fallback: Int) -> Int {
  guard let best = options.min(by: { abs($0 - value) < abs($1 - value) }) else {
    return fallback
  }
  return best
}

private func marcoFormatTimestampMs(_ ms: Int) -> String {
  guard ms > 0 else { return "暂无记录" }
  let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "zh_CN")
  formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
  return formatter.string(from: date)
}

// MARK: - 1. 通用 (General)

@MainActor
struct MarcoGeneralPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore
  @State private var isClearingCache = false
  @State private var showLocalUpdateSheet = false

  @State private var tmdbEnabledDraft = true
  @State private var tmdbApiKeyDraft = ""
  @State private var tmdbApiBaseDraft = ""
  @State private var tmdbImageBaseDraft = ""
  @State private var tmdbLanguageDraft = "zh-CN"

  private var themeModeBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.appThemeMode.lowercased()
        return MarcoThemeMode.allCases.contains(where: { $0.rawValue == raw }) ? raw : "system"
      },
      set: { newValue in
        store.settings.appThemeMode = newValue
        store.applyThemeModeToApp(newValue)
        Task { await store.updateSettings(["appThemeMode": newValue]) }
      }
    )
  }

  private var gridDensityBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.gridDensity
        return ["comfortable", "standard", "compact"].contains(raw) ? raw : "standard"
      },
      set: { newValue in
        store.settings.gridDensity = newValue
        Task { await store.updateSettings(["gridDensity": newValue]) }
      }
    )
  }

  private var cardSubtitleBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.cardSubtitleMode
        return ["remarks", "year_area", "site", "none"].contains(raw) ? raw : "remarks"
      },
      set: { newValue in
        store.settings.cardSubtitleMode = newValue
        Task { await store.updateSettings(["cardSubtitleMode": newValue]) }
      }
    )
  }

  private func syncTmdbDraftsFromStore() {
    let cfg = store.tmdbConfig
    tmdbEnabledDraft = cfg.enabled
    let apiTrim = cfg.apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    tmdbApiBaseDraft = (apiTrim.isEmpty || apiTrim == "https://api.themoviedb.org") ? "" : apiTrim
    let imgTrim = cfg.imageBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    tmdbImageBaseDraft = (imgTrim.isEmpty || imgTrim == "https://image.tmdb.org") ? "" : imgTrim
    let lang = cfg.language.trimmingCharacters(in: .whitespacesAndNewlines)
    tmdbLanguageDraft = ["zh-CN", "zh-TW", "en-US"].contains(lang) ? lang : "zh-CN"
  }

  var body: some View {
    Form {
      Section("外观与布局") {
        Picker("外观模式", selection: themeModeBinding) {
          ForEach(MarcoThemeMode.allCases) { mode in
            Text(mode.title).tag(mode.rawValue)
          }
        }
        Picker("海报网格密度", selection: gridDensityBinding) {
          Text("舒适").tag("comfortable")
          Text("标准").tag("standard")
          Text("紧凑").tag("compact")
        }
        Picker("卡片副标题", selection: cardSubtitleBinding) {
          Text("备注").tag("remarks")
          Text("年份地区").tag("year_area")
          Text("来源名称").tag("site")
          Text("隐藏").tag("none")
        }
      }

      Section("首页板块") {
        Toggle(
          "显示首推横幅",
          isOn: Binding(
            get: { store.settings.showHeroBanner },
            set: { newValue in
              store.settings.showHeroBanner = newValue
              Task { await store.updateSettings(["showHeroBanner": newValue]) }
            }
          )
        )
        Toggle(
          "显示继续观看",
          isOn: Binding(
            get: { store.settings.showContinueWatching },
            set: { newValue in
              store.settings.showContinueWatching = newValue
              Task { await store.updateSettings(["showContinueWatching": newValue]) }
            }
          )
        )
        Toggle(
          "显示精选发现",
          isOn: Binding(
            get: { store.settings.showCuratedDiscovery },
            set: { newValue in
              store.settings.showCuratedDiscovery = newValue
              Task {
                await store.updateSettings(["showCuratedDiscovery": newValue])
                if newValue {
                  await store.loadCuratedModules(forceRefresh: false)
                }
              }
            }
          )
        )
      }

      Section("TMDB 剧集海报刮削") {
        Toggle("优先获取 TMDB 高清剧集海报与剧照", isOn: $tmdbEnabledDraft)

        LabeledContent("凭据状态") {
          HStack(spacing: 8) {
            Text(store.tmdbConfig.configured ? "已配置" : "未配置")
              .font(.caption2.weight(.semibold))
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(
                (store.tmdbConfig.configured ? Color.green : Color.secondary).opacity(0.16),
                in: Capsule()
              )
              .foregroundStyle(store.tmdbConfig.configured ? Color.green : Color.secondary)

            if store.tmdbConfig.configured && !store.tmdbConfig.apiKeyMasked.isEmpty {
              Text(store.tmdbConfig.apiKeyMasked)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            }
          }
        }

        SecureField(
          "TMDB API Key (v3) 或 Read Access Token (v4)",
          text: $tmdbApiKeyDraft,
          prompt: Text(store.tmdbConfig.configured ? "已保存（留空保持不变）" : "输入 v3 API Key 或 v4 Token")
        )

        TextField(
          "API 镜像地址（留空使用 api.themoviedb.org）",
          text: $tmdbApiBaseDraft,
          prompt: Text("https://api.themoviedb.org")
        )

        TextField(
          "图片镜像地址（留空使用 image.tmdb.org）",
          text: $tmdbImageBaseDraft,
          prompt: Text("https://image.tmdb.org")
        )

        Picker("首选语言", selection: $tmdbLanguageDraft) {
          Text("简体中文 (zh-CN)").tag("zh-CN")
          Text("繁体中文 (zh-TW)").tag("zh-TW")
          Text("English (en-US)").tag("en-US")
        }

        HStack(spacing: 8) {
          Button {
            Task {
              let ok = await store.saveTmdbConfig(
                enabled: tmdbEnabledDraft,
                apiKey: tmdbApiKeyDraft,
                clearApiKey: false,
                apiBaseUrl: tmdbApiBaseDraft,
                imageBaseUrl: tmdbImageBaseDraft,
                language: tmdbLanguageDraft
              )
              if ok {
                tmdbApiKeyDraft = ""
              }
            }
          } label: {
            if store.isSavingTmdbConfig {
              HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("保存中…")
              }
            } else {
              Text("保存 TMDB 配置")
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(store.isSavingTmdbConfig)

          Button {
            Task {
              _ = await store.testTmdbConnection(
                apiKey: tmdbApiKeyDraft,
                apiBaseUrl: tmdbApiBaseDraft,
                imageBaseUrl: tmdbImageBaseDraft,
                language: tmdbLanguageDraft
              )
            }
          } label: {
            if store.isTestingTmdb {
              HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("测试中…")
              }
            } else {
              Text("测试连接")
            }
          }
          .disabled(
            store.isTestingTmdb
              || (!store.tmdbConfig.configured
                && tmdbApiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          )

          if store.tmdbConfig.configured {
            Button("清除 Key", role: .destructive) {
              Task {
                let ok = await store.saveTmdbConfig(
                  enabled: tmdbEnabledDraft,
                  apiKey: "",
                  clearApiKey: true,
                  apiBaseUrl: tmdbApiBaseDraft,
                  imageBaseUrl: tmdbImageBaseDraft,
                  language: tmdbLanguageDraft
                )
                if ok {
                  tmdbApiKeyDraft = ""
                }
              }
            }
            .disabled(store.isSavingTmdbConfig)
          }

          Spacer()

          Button("清空 TMDB 缓存 (\(store.tmdbConfig.cacheCount))") {
            Task { await store.clearTmdbCache() }
          }
          .disabled(store.tmdbConfig.cacheCount <= 0)
        }

        if let testResult = store.lastTmdbTestResult {
          HStack(spacing: 7) {
            Image(systemName: testResult.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
              .foregroundStyle(testResult.ok ? Color.green : Color.red)
            Text(
              testResult.message.isEmpty
                ? (testResult.ok ? "TMDB 接口连通正常" : "TMDB 接口连接失败")
                : testResult.message
            )
            .font(.caption)
            .foregroundStyle(testResult.ok ? Color.green : Color.red)
            .lineLimit(2)
            Spacer()
            if testResult.latencyMs > 0 {
              Text("\(testResult.latencyMs) ms")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
            }
          }
        }

        Text("配置后将自动为首页巨幕、剧集详情与缺失封面的影片补充 TMDB 高清海报与 16:9 剧照，凭据仅加密保存在本机沙盒保险库。")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Section("缓存管理") {
        LabeledContent("磁盘缓存占用", value: MarcoFormatters.byteSize(store.cacheStats.diskCacheBytes))
        LabeledContent(
          "搜索历史记录",
          value: "\(max(store.searchHistory.count, store.cacheStats.searchHistoryCount)) 条"
        )
        HStack(spacing: 10) {
          Button("清理海报缓存") {
            isClearingCache = true
            Task {
              await store.clearCache(scope: "poster")
              isClearingCache = false
            }
          }
          .disabled(isClearingCache)

          Button("清空搜索历史") {
            Task { await store.clearSearchHistory() }
          }
          .disabled(store.searchHistory.isEmpty && store.cacheStats.searchHistoryCount == 0)

          Spacer()

          Button("清理全部缓存", role: .destructive) {
            isClearingCache = true
            Task {
              await store.clearCache(scope: "all")
              isClearingCache = false
            }
          }
          .disabled(isClearingCache)
        }
      }

      Section("版本与关于") {
        HStack(spacing: 10) {
          Text("Marco Movie v\(store.appVersion) (\(store.buildNumber))")
            .foregroundStyle(.secondary)
          Spacer()
          Button("检查更新…") {
            showLocalUpdateSheet = true
            Task { await store.checkForUpdates(presentSheet: false) }
          }
          .disabled(store.isCheckingUpdate)

          Button("关于与联系作者…") {
            MarcoAboutWindowController.shared.show(store: store)
          }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      syncTmdbDraftsFromStore()
      Task { await store.loadTmdbConfig() }
    }
    .onChange(of: store.tmdbConfig) { _, _ in
      syncTmdbDraftsFromStore()
    }
    .sheet(isPresented: $showLocalUpdateSheet) {
      MarcoUpdateSheet(store: store)
    }
  }
}

// MARK: - 2. 播放与渲染 (Playback & Rendering)

@MainActor
struct MarcoPlaybackPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore

  private let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
  private let prebufferTriggerOptions: [Int] = [30, 45, 60, 90]
  private let prebufferMaxMbOptions: [Int] = [4, 8, 16, 32]
  private let diskCacheMbOptions: [Int] = [0, 256, 512, 1024, 2048]

  private var preferredQualityBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.preferredQuality
        return ["4k_netdisk", "1080p_direct", "fast_hls", "default"].contains(raw) ? raw : "default"
      },
      set: { newValue in
        store.settings.preferredQuality = newValue
        Task { await store.updateSettings(["preferredQuality": newValue]) }
      }
    )
  }

  private var aspectModeBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.defaultAspectMode
        return MarcoAspectMode.allCases.contains(where: { $0.rawValue == raw }) ? raw : "contain"
      },
      set: { newValue in
        store.settings.defaultAspectMode = newValue
        Task { await store.updateSettings(["defaultAspectMode": newValue]) }
      }
    )
  }

  private var playSpeedBinding: Binding<Double> {
    Binding(
      get: { marcoNearestDouble(store.settings.playSpeed, in: speedOptions, fallback: 1.0) },
      set: { newValue in
        store.settings.playSpeed = newValue
        Task { await store.updateSettings(["playSpeed": newValue]) }
      }
    )
  }

  private var repeatModeBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.repeatMode
        return ["off", "one", "all"].contains(raw) ? raw : "off"
      },
      set: { newValue in
        store.settings.repeatMode = newValue
        Task { await store.updateSettings(["repeatMode": newValue]) }
      }
    )
  }

  private var prebufferTriggerBinding: Binding<Int> {
    Binding(
      get: { marcoNearestInt(store.settings.nextEpisodePrebufferTriggerSec, in: prebufferTriggerOptions, fallback: 45) },
      set: { newValue in
        store.settings.nextEpisodePrebufferTriggerSec = newValue
        Task { await store.updateSettings(["nextEpisodePrebufferTriggerSec": newValue]) }
      }
    )
  }

  private var prebufferMaxMbBinding: Binding<Int> {
    Binding(
      get: { marcoNearestInt(store.settings.nextEpisodePrebufferMaxMb, in: prebufferMaxMbOptions, fallback: 8) },
      set: { newValue in
        store.settings.nextEpisodePrebufferMaxMb = newValue
        Task { await store.updateSettings(["nextEpisodePrebufferMaxMb": newValue]) }
      }
    )
  }

  private var videoSyncModeBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.macosVideoSyncMode
        return MarcoVideoSyncMode.allCases.contains(where: { $0.rawValue == raw }) ? raw : "auto"
      },
      set: { newValue in
        store.settings.macosVideoSyncMode = newValue
        Task { await store.updateSettings(["macosVideoSyncMode": newValue]) }
      }
    )
  }

  private var videoSyncTscaleBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.macosVideoSyncTscale
        return MarcoVideoSyncTscale.allCases.contains(where: { $0.rawValue == raw }) ? raw : "oversample"
      },
      set: { newValue in
        store.settings.macosVideoSyncTscale = newValue
        Task { await store.updateSettings(["macosVideoSyncTscale": newValue]) }
      }
    )
  }

  private var anime4kBinding: Binding<String> {
    Binding(
      get: {
        let raw = store.settings.anime4kPreset
        return MarcoAnime4kPreset.allCases.contains(where: { $0.rawValue == raw }) ? raw : "off"
      },
      set: { newValue in
        store.settings.anime4kPreset = newValue
        Task { await store.updateSettings(["anime4kPreset": newValue]) }
      }
    )
  }

  private var diskCacheMbBinding: Binding<Int> {
    Binding(
      get: { marcoNearestInt(store.settings.diskCacheMaxMb, in: diskCacheMbOptions, fallback: 512) },
      set: { newValue in
        store.settings.diskCacheMaxMb = newValue
        Task { await store.updateSettings(["diskCacheMaxMb": newValue]) }
      }
    )
  }

  private func speedLabel(_ speed: Double) -> String {
    if abs(speed - speed.rounded()) < 0.001 {
      return String(format: "%.1f×", speed)
    }
    return String(format: "%g×", speed)
  }

  var body: some View {
    Form {
      Section("播放习惯") {
        Picker("默认画质策略", selection: preferredQualityBinding) {
          Text("4K 网盘原画优先").tag("4k_netdisk")
          Text("1080P 高清直连优先").tag("1080p_direct")
          Text("极速 HLS 优先").tag("fast_hls")
          Text("站点默认顺序").tag("default")
        }
        Picker("默认画面比例", selection: aspectModeBinding) {
          ForEach(MarcoAspectMode.allCases) { mode in
            Text(mode.title).tag(mode.rawValue)
          }
        }
        Picker("默认播放倍速", selection: playSpeedBinding) {
          ForEach(speedOptions, id: \.self) { speed in
            Text(speedLabel(speed)).tag(speed)
          }
        }
        Toggle(
          "剧集列表倒序显示",
          isOn: Binding(
            get: { store.settings.episodesDescending },
            set: { newValue in
              store.settings.episodesDescending = newValue
              Task { await store.updateSettings(["episodesDescending": newValue]) }
            }
          )
        )
        Toggle(
          "自动连播下一集",
          isOn: Binding(
            get: { store.settings.autoNext },
            set: { newValue in
              store.settings.autoNext = newValue
              Task { await store.updateSettings(["autoNext": newValue]) }
            }
          )
        )
        Picker("循环模式", selection: repeatModeBinding) {
          Text("关闭").tag("off")
          Text("单集循环").tag("one")
          Text("列表循环").tag("all")
        }
        Toggle(
          "播放页常显系统时钟",
          isOn: Binding(
            get: { store.settings.playerAlwaysShowClock },
            set: { newValue in
              store.settings.playerAlwaysShowClock = newValue
              Task { await store.updateSettings(["playerAlwaysShowClock": newValue]) }
            }
          )
        )
      }

      Section("下一集预缓冲") {
        Toggle(
          "启用下一集智能预缓冲",
          isOn: Binding(
            get: { store.settings.nextEpisodePrebufferEnabled },
            set: { newValue in
              store.settings.nextEpisodePrebufferEnabled = newValue
              Task { await store.updateSettings(["nextEpisodePrebufferEnabled": newValue]) }
            }
          )
        )
        Picker("触发提前量", selection: prebufferTriggerBinding) {
          Text("剩余 30 秒").tag(30)
          Text("剩余 45 秒").tag(45)
          Text("剩余 60 秒").tag(60)
          Text("剩余 90 秒").tag(90)
        }
        .disabled(!store.settings.nextEpisodePrebufferEnabled)

        Picker("单集预缓存上限", selection: prebufferMaxMbBinding) {
          Text("4 MB").tag(4)
          Text("8 MB").tag(8)
          Text("16 MB").tag(16)
          Text("32 MB").tag(32)
        }
        .disabled(!store.settings.nextEpisodePrebufferEnabled)
      }

      Section("macOS 硬件渲染与帧率同步") {
        LabeledContent("当前显示器刷新率") {
          let screenPrefix = store.displayRefreshInfo.screenName.isEmpty
            ? ""
            : "\(store.displayRefreshInfo.screenName) · "
          Text("\(screenPrefix)\(store.displayRefreshInfo.formattedLabel)")
            .foregroundStyle(.secondary)
        }
        LabeledContent("CVDisplayLink 垂直同步") {
          HStack(spacing: 6) {
            Circle()
              .fill(store.displayRefreshInfo.vsyncPaced ? Color.green : Color.orange)
              .frame(width: 8, height: 8)
            Text(store.displayRefreshInfo.vsyncPaced ? "已就绪（硬件 VSync 驱动）" : "回退模式")
              .foregroundStyle(.secondary)
          }
        }
        Picker("帧率同步策略", selection: videoSyncModeBinding) {
          ForEach(MarcoVideoSyncMode.allCases) { mode in
            Text(mode.title).tag(mode.rawValue)
          }
        }
        Picker("插帧滤波核 (tscale)", selection: videoSyncTscaleBinding) {
          ForEach(MarcoVideoSyncTscale.allCases) { kernel in
            Text(kernel.title).tag(kernel.rawValue)
          }
        }
        .disabled(
          store.settings.macosVideoSyncMode == MarcoVideoSyncMode.off.rawValue
            || store.settings.macosVideoSyncMode == MarcoVideoSyncMode.displayResample.rawValue
        )

        Picker("Anime4K 实时超分预设（默认关闭）", selection: anime4kBinding) {
          ForEach(MarcoAnime4kPreset.allCases) { preset in
            Text(preset.title).tag(preset.rawValue)
          }
        }
        Text("默认关闭以保证流畅低功耗播放；高码率或 4K 片源开启超分可能增加显卡负载导致卡顿。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("流媒体优化与媒体缓存") {
        Toggle(
          "HLS 切片智能去广告",
          isOn: Binding(
            get: { store.settings.hlsAdStripEnabled },
            set: { newValue in
              store.settings.hlsAdStripEnabled = newValue
              Task { await store.updateSettings(["hlsAdStripEnabled": newValue]) }
            }
          )
        )
        Picker("磁盘分块缓存上限", selection: diskCacheMbBinding) {
          Text("关闭 (0 MB)").tag(0)
          Text("256 MB").tag(256)
          Text("512 MB").tag(512)
          Text("1 GB (1024 MB)").tag(1024)
          Text("2 GB (2048 MB)").tag(2048)
        }
      }

      Section("片头与片尾跳过") {
        Stepper(
          "全局默认跳过片头：\(store.settings.skipIntroSec) 秒",
          value: Binding(
            get: { store.settings.skipIntroSec },
            set: { newValue in
              let clamped = max(0, min(600, newValue))
              store.settings.skipIntroSec = clamped
              Task { await store.updateSettings(["skipIntroSec": clamped]) }
            }
          ),
          in: 0...600,
          step: 5
        )
        Stepper(
          "全局默认跳过片尾：\(store.settings.skipOutroSec) 秒",
          value: Binding(
            get: { store.settings.skipOutroSec },
            set: { newValue in
              let clamped = max(0, min(600, newValue))
              store.settings.skipOutroSec = clamped
              Task { await store.updateSettings(["skipOutroSec": clamped]) }
            }
          ),
          in: 0...600,
          step: 5
        )
        LabeledContent("单片独立跳过记录") {
          HStack(spacing: 10) {
            Text("\(store.settings.videoSkipRecordCount) 部")
              .foregroundStyle(.secondary)
            Button("清空全部记录", role: .destructive) {
              Task { await store.clearAllVideoSkips() }
            }
            .controlSize(.small)
            .disabled(store.settings.videoSkipRecordCount <= 0)
          }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      store.refreshDisplayInfoFromWindow()
    }
  }
}

// MARK: - 3. 弹幕 (Danmaku)

@MainActor
struct MarcoDanmakuPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore
  @State private var draft = MarcoDanmuSettings()
  @State private var newRuleText = ""
  @State private var isSaving = false

  private let displayAreaOptions: [Double] = [0.25, 0.50, 0.75, 1.0]
  private let speedOptions: [Double] = [0.75, 1.0, 1.25, 1.5]

  private var timeOffsetSecondsBinding: Binding<Double> {
    Binding(
      get: { max(-30.0, min(30.0, Double(draft.timeOffsetMs) / 1000.0)) },
      set: { newSec in
        draft.timeOffsetMs = Int((newSec * 1000.0).rounded())
      }
    )
  }

  private var displayAreaBinding: Binding<Double> {
    Binding(
      get: { marcoNearestDouble(draft.displayArea, in: displayAreaOptions, fallback: 0.50) },
      set: { draft.displayArea = $0 }
    )
  }

  private var speedMultiplierBinding: Binding<Double> {
    Binding(
      get: { marcoNearestDouble(draft.speedMultiplier, in: speedOptions, fallback: 1.0) },
      set: { draft.speedMultiplier = $0 }
    )
  }

  var body: some View {
    Form {
      Section("弹幕显示开关") {
        Toggle("默认开启弹幕", isOn: $draft.enabled)
        Toggle("显示滚动弹幕", isOn: $draft.showScroll)
        Toggle("显示顶部固定弹幕", isOn: $draft.showTop)
        Toggle("显示底部固定弹幕", isOn: $draft.showBottom)
      }

      Section("外观与排版") {
        LabeledContent("不透明度（\(Int((draft.opacity * 100).rounded()))%）") {
          Slider(value: $draft.opacity, in: 0.2...1.0, step: 0.05)
            .frame(width: 240)
        }
        Picker("显示区域", selection: displayAreaBinding) {
          Text("25%（顶部四分之一）").tag(0.25)
          Text("50%（上半屏）").tag(0.50)
          Text("75%（四分之三屏）").tag(0.75)
          Text("100%（全屏）").tag(1.0)
        }
        LabeledContent("字体大小（\(Int(draft.fontSize.rounded())) pt）") {
          Slider(value: $draft.fontSize, in: 14...32, step: 1)
            .frame(width: 240)
        }
        Picker("弹幕速度", selection: speedMultiplierBinding) {
          Text("0.75×（舒缓）").tag(0.75)
          Text("1.0×（标准）").tag(1.0)
          Text("1.25×（较快）").tag(1.25)
          Text("1.5×（极速）").tag(1.5)
        }
        LabeledContent(
          String(format: "时间偏移（%+.1f 秒）", Double(draft.timeOffsetMs) / 1000.0)
        ) {
          HStack(spacing: 8) {
            Slider(value: timeOffsetSecondsBinding, in: -30.0...30.0, step: 0.5)
              .frame(width: 190)
            Button("归零") {
              draft.timeOffsetMs = 0
            }
            .controlSize(.small)
            .disabled(draft.timeOffsetMs == 0)
          }
        }
        Stepper("同屏最大行数：\(draft.maxRows) 行", value: $draft.maxRows, in: 2...14)
      }

      Section("弹弹Play 接口配置") {
        VStack(alignment: .leading, spacing: 6) {
          Text("服务器地址（每行一个 URL）")
            .font(.subheadline)
          TextEditor(text: $draft.serverUrls)
            .font(.system(.body, design: .monospaced))
            .frame(height: 66)
            .overlay(
              RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )
        }
        TextField("AppId", text: $draft.appId, prompt: Text("可选：自定义弹弹Play AppId"))
        SecureField("AppSecret", text: $draft.appSecret, prompt: Text("可选：自定义弹弹Play AppSecret"))
      }

      Section("屏蔽规则（关键词 / 正则）") {
        HStack(spacing: 8) {
          TextField("输入屏蔽关键词或 /正则表达式/", text: $newRuleText)
            .onSubmit { addBlockRule() }
          Button("添加") {
            addBlockRule()
          }
          .disabled(newRuleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if draft.blockRules.isEmpty {
          Text("暂无屏蔽规则")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
          ForEach(Array(draft.blockRules.enumerated()), id: \.offset) { index, rule in
            HStack {
              Text(rule)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
              Spacer()
              Button(role: .destructive) {
                draft.blockRules.remove(at: index)
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
            }
          }
        }
      }

      Section {
        HStack {
          Button("还原已保存") {
            draft = store.danmuSettings
          }
          .disabled(draft == store.danmuSettings || isSaving)

          Spacer()

          Button("保存弹幕设置") {
            isSaving = true
            let snapshotToSave = draft
            Task {
              await store.saveDanmuSettings(snapshotToSave)
              store.showToast("弹幕设置已保存")
              isSaving = false
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(isSaving)
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      draft = store.danmuSettings
    }
    .onChange(of: store.danmuSettings) { _, updated in
      draft = updated
    }
  }

  private func addBlockRule() {
    let trimmed = newRuleText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if !draft.blockRules.contains(trimmed) {
      draft.blockRules.append(trimmed)
    }
    newRuleText = ""
  }
}

// MARK: - 4. 订阅与片源 (Subscriptions & Sources)

@MainActor
private struct MarcoSourcesConnectivitySummaryRow: View {
  @ObservedObject var store: MarcoAppStore
  @ObservedObject var probeStore: MarcoSiteProbeStore
  let onOpenDetails: () -> Void

  private var displayTotal: Int {
    probeStore.total > 0 ? probeStore.total : store.sites.count
  }

  private var elapsedLabel: String {
    guard probeStore.elapsedMs > 0 else { return "" }
    return String(format: " · %.1fs", Double(probeStore.elapsedMs) / 1000.0)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .center, spacing: 10) {
        if probeStore.isProbing {
          ProgressView()
            .controlSize(.small)
          VStack(alignment: .leading, spacing: 2) {
            Text("正在核验片源联通性（\(probeStore.completed)/\(displayTotal)）")
              .font(.system(size: 12.5, weight: .semibold))
              .monospacedDigit()
            Text("联通 \(probeStore.reachableCount) / 失联 \(probeStore.unreachableCount)\(elapsedLabel)")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
              .monospacedDigit()
          }
        } else if !probeStore.results.isEmpty {
          Image(systemName: probeStore.unreachableCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(probeStore.unreachableCount > 0 ? Color.red : Color.green)
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
              Text("片源联通核验结果")
                .font(.system(size: 12.5, weight: .semibold))
              Text("联通 \(probeStore.reachableCount) / 失联 \(probeStore.unreachableCount)\(elapsedLabel)")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(probeStore.unreachableCount > 0 ? Color.red : Color.green)
                .monospacedDigit()
            }
            if !probeStore.lastCleanupMessage.isEmpty {
              Text(probeStore.lastCleanupMessage)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
          }
        } else {
          Image(systemName: "antenna.radiowaves.left.and.right")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Color.cyan)
          VStack(alignment: .leading, spacing: 2) {
            Text("片源联通性核验")
              .font(.system(size: 12.5, weight: .semibold))
            Text(
              probeStore.lastCleanupMessage.isEmpty
                ? "并发检测当前 \(store.sites.count) 个片源是否可联通，快速清理失效源"
                : probeStore.lastCleanupMessage
            )
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
          }
        }

        Spacer(minLength: 8)

        if probeStore.isProbing {
          Button("停止") {
            Task { await store.cancelSitesConnectivityProbe() }
          }
          .controlSize(.small)
        }

        Button("查看详情…") {
          onOpenDetails()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(store.sites.isEmpty)

        if probeStore.unreachableCount > 0 {
          Button {
            let keys = probeStore.unreachableResults.map(\.siteKey)
            Task { await store.removeUnreachableSites(siteKeys: keys) }
          } label: {
            if probeStore.isCleaning {
              ProgressView().controlSize(.mini)
            } else {
              Label("一键清理 \(probeStore.unreachableCount) 个失联源", systemImage: "trash")
            }
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)
          .controlSize(.small)
          .disabled(probeStore.isCleaning)
        }
      }

      if probeStore.isProbing {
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
              .frame(width: max(10, geo.size.width * CGFloat(probeStore.progressFraction)))
              .animation(.easeOut(duration: 0.22), value: probeStore.progressFraction)
          }
        }
        .frame(height: 4)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(
          probeStore.unreachableCount > 0
            ? Color.red.opacity(0.075)
            : Color.primary.opacity(0.035)
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(
          probeStore.unreachableCount > 0
            ? Color.red.opacity(0.24)
            : Color.primary.opacity(0.08),
          lineWidth: 0.8
        )
    )
  }
}

@MainActor
private struct MarcoSourcesVerifyToolbarButton: View {
  let store: MarcoAppStore
  @ObservedObject var probeStore: MarcoSiteProbeStore
  let hasSites: Bool

  var body: some View {
    Button {
      Task { await store.startSitesConnectivityProbe() }
    } label: {
      if probeStore.isProbing {
        HStack(spacing: 5) {
          ProgressView().controlSize(.mini)
          Text("核验中…")
        }
      } else {
        Text("一键核验联通性")
      }
    }
    .buttonStyle(.bordered)
    .disabled(!hasSites || probeStore.isProbing)
  }
}

@MainActor
struct MarcoSourcesPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore
  @State private var gatewayEnabled = false
  @State private var gatewayUrl = ""
  @State private var gatewayToken = ""
  @State private var gatewayDeviceName = ""
  @State private var isRefreshingAll = false
  @State private var refreshingSubId: String?
  @State private var showLocalImportSheet = false
  @State private var showLocalEmbySheet = false
  @State private var showLocalMultiDepotSheet = false
  @State private var showLocalConnectivitySheet = false
  @State private var localMultiDepotSubId: String?
  @State private var editingSubscription: MarcoSubscription?
  @State private var spiderPackUrl = ""
  @State private var isImportingSpiderPack = false
  @State private var isTestingGateway = false
  @State private var isDiscoveringGateways = false
  @State private var discoveredGatewayUrls: [String] = []

  var body: some View {
    Form {
      Section("配置订阅源（共 \(store.subscriptions.count) 项 · \(store.sites.count) 个片源）") {
        HStack(spacing: 8) {
          Button("导入配置源…") {
            showLocalImportSheet = true
          }
          .buttonStyle(.borderedProminent)

          MarcoSourcesVerifyToolbarButton(
            store: store,
            probeStore: store.siteProbeStore,
            hasSites: !store.sites.isEmpty
          )

          Button("全部安全刷新") {
            isRefreshingAll = true
            Task {
              await store.refreshSubscriptions(subscriptionId: nil)
              isRefreshingAll = false
            }
          }
          .buttonStyle(.bordered)
          .disabled(isRefreshingAll || store.subscriptions.isEmpty)

          Button("连接 Emby…") {
            showLocalEmbySheet = true
          }

          if !store.depots.isEmpty {
            Button("多仓 (\(store.depots.count))…") {
              localMultiDepotSubId = nil
              showLocalMultiDepotSheet = true
            }
          }

          Spacer()

          Button("恢复隐藏片源\(store.removedSiteKeys.isEmpty ? "" : " (\(store.removedSiteKeys.count))")") {
            Task { await store.restoreAllRemovedSites() }
          }
          .disabled(store.removedSiteKeys.isEmpty)
        }

        if !store.sites.isEmpty {
          MarcoSourcesConnectivitySummaryRow(
            store: store,
            probeStore: store.siteProbeStore
          ) {
            showLocalConnectivitySheet = true
          }
        }

        if store.subscriptions.isEmpty {
          Text("尚未导入配置订阅。点击「导入配置源…」或「连接 Emby…」开始使用。")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
        } else {
          ForEach(store.subscriptions) { sub in
            HStack(spacing: 10) {
              Toggle(
                "",
                isOn: Binding(
                  get: { sub.enabled },
                  set: { enabled in
                    Task { await store.updateSubscription(id: sub.id, enabled: enabled) }
                  }
                )
              )
              .labelsHidden()

              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(sub.name.isEmpty ? sub.url : sub.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                  if !sub.depots.isEmpty {
                    Text("多仓 · \(sub.depots.count)")
                      .font(.caption2)
                      .padding(.horizontal, 5)
                      .padding(.vertical, 1)
                      .background(Color.accentColor.opacity(0.15), in: Capsule())
                      .foregroundStyle(Color.accentColor)
                  }
                  if sub.isPrivate {
                    Text("隐私")
                      .font(.caption2)
                      .padding(.horizontal, 5)
                      .padding(.vertical, 1)
                      .background(Color.purple.opacity(0.18), in: Capsule())
                      .foregroundStyle(.purple)
                  }
                }
                Text(
                  sub.depots.isEmpty
                    ? "\(sub.group) · \(sub.siteCount) 站点 · \(sub.liveCount) 直播 · \(sub.format)"
                    : "\(sub.group) · 当前仓：\(sub.activeDepotName.isEmpty ? "默认" : sub.activeDepotName) · \(sub.siteCount) 站点 · \(sub.liveCount) 直播"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
              }

              Spacer()

              if !sub.depots.isEmpty {
                Button("切换/合并子仓…") {
                  localMultiDepotSubId = sub.id
                  showLocalMultiDepotSheet = true
                }
                .controlSize(.small)
              }

              Button {
                editingSubscription = sub
              } label: {
                Image(systemName: "pencil")
              }
              .buttonStyle(.borderless)
              .help("编辑名称与订阅链接")

              Button {
                refreshingSubId = sub.id
                Task {
                  await store.refreshSubscriptions(subscriptionId: sub.id)
                  refreshingSubId = nil
                }
              } label: {
                if refreshingSubId == sub.id {
                  ProgressView().controlSize(.small)
                } else {
                  Image(systemName: "arrow.clockwise")
                }
              }
              .buttonStyle(.borderless)
              .help("刷新该订阅")
              .disabled(refreshingSubId != nil)

              Button(role: .destructive) {
                Task { await store.deleteSubscription(id: sub.id) }
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
              .help("删除该订阅")
            }
          }
        }
      }

      Section("Spider 扩展与局域网网关") {
        LabeledContent("已安装适配器包") {
          Text("\(store.spiderStatus.packs.count) 个")
            .foregroundStyle(.secondary)
        }

        HStack(spacing: 8) {
          TextField("适配器包链接", text: $spiderPackUrl, prompt: Text("输入 Spider 适配包 JSON 链接"))
            .onSubmit { importSpiderPackFromUrl() }

          Button("URL 导入") {
            importSpiderPackFromUrl()
          }
          .disabled(isImportingSpiderPack || spiderPackUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          Button("选择本地 JSON…") {
            importSpiderPackFromLocalFile()
          }
          .disabled(isImportingSpiderPack)
        }

        if !store.spiderStatus.packs.isEmpty {
          ForEach(store.spiderStatus.packs) { pack in
            HStack(spacing: 10) {
              Toggle(
                "",
                isOn: Binding(
                  get: { pack.enabled },
                  set: { newVal in
                    Task { await store.toggleSpiderPack(packId: pack.id, enabled: newVal) }
                  }
                )
              )
              .labelsHidden()

              VStack(alignment: .leading, spacing: 2) {
                Text(pack.name.isEmpty ? pack.id : pack.name)
                  .font(.body.weight(.medium))
                  .lineLimit(1)
                Text("v\(pack.version.isEmpty ? "1.0" : pack.version) · \(pack.ruleCount) 条规则")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }

              Spacer()

              Button(role: .destructive) {
                Task { await store.removeSpiderPack(packId: pack.id) }
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
              .help("移除该适配器包")
            }
          }
        }

        Toggle("启用局域网 Spider 网关", isOn: $gatewayEnabled)
        TextField("网关地址", text: $gatewayUrl, prompt: Text("http://127.0.0.1:8080"))
        SecureField(
          "访问令牌 (Token)",
          text: $gatewayToken,
          prompt: Text(store.spiderStatus.hasGatewayToken ? "已保存（留空保持不变）" : "输入网关访问令牌")
        )
        TextField("设备名称", text: $gatewayDeviceName, prompt: Text("Mac 桌面端"))

        HStack(spacing: 8) {
          Button {
            isTestingGateway = true
            Task {
              await store.checkSpiderGatewayHealth()
              isTestingGateway = false
            }
          } label: {
            if isTestingGateway {
              HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("测试中…")
              }
            } else {
              Text("测试连接")
            }
          }
          .disabled(isTestingGateway)

          Button {
            isDiscoveringGateways = true
            Task {
              let urls = await store.discoverLanSpiderGateways()
              discoveredGatewayUrls = urls
              if let first = urls.first {
                gatewayUrl = first
                gatewayEnabled = true
                store.showToast("已发现局域网网关：\(first)")
              } else {
                store.showToast("未在局域网内发现可用的 Spider 网关")
              }
              isDiscoveringGateways = false
            }
          } label: {
            if isDiscoveringGateways {
              HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("发现中…")
              }
            } else {
              Text("局域网发现")
            }
          }
          .disabled(isDiscoveringGateways)

          if discoveredGatewayUrls.count > 1 {
            Menu("选择已发现 (\(discoveredGatewayUrls.count))") {
              ForEach(discoveredGatewayUrls, id: \.self) { discovered in
                Button(discovered) {
                  gatewayUrl = discovered
                  gatewayEnabled = true
                }
              }
            }
            .controlSize(.small)
          }

          Spacer()

          Button("保存网关配置") {
            let trimmedToken = gatewayToken.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
              await store.saveSpiderGateway(
                enabled: gatewayEnabled,
                url: gatewayUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                token: trimmedToken.isEmpty ? nil : trimmedToken,
                deviceName: gatewayDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
              )
              gatewayToken = ""
            }
          }
          .buttonStyle(.borderedProminent)
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      syncGatewayDraft()
    }
    .onChange(
      of: "\(store.spiderStatus.gatewayEnabled)|\(store.spiderStatus.gatewayUrl)|\(store.spiderStatus.gatewayDeviceName)"
    ) { _, _ in
      syncGatewayDraft()
    }
    .sheet(isPresented: $showLocalImportSheet) {
      MarcoImportConfigSheet(store: store)
    }
    .sheet(isPresented: $showLocalEmbySheet) {
      MarcoEmbyConnectSheet(store: store)
    }
    .sheet(isPresented: $showLocalMultiDepotSheet) {
      MarcoMultiDepotSheet(store: store, explicitSubscriptionId: localMultiDepotSubId)
    }
    .sheet(isPresented: $showLocalConnectivitySheet) {
      MarcoSiteConnectivityAuditSheet(store: store)
    }
    .sheet(item: $editingSubscription) { sub in
      MarcoEditSubscriptionSheet(store: store, subscription: sub)
    }
  }

  private func syncGatewayDraft() {
    gatewayEnabled = store.spiderStatus.gatewayEnabled
    gatewayUrl = store.spiderStatus.gatewayUrl
    gatewayDeviceName = store.spiderStatus.gatewayDeviceName
  }

  private func importSpiderPackFromUrl() {
    let trimmed = spiderPackUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isImportingSpiderPack = true
    Task {
      await store.importSpiderPack(url: trimmed)
      spiderPackUrl = ""
      isImportingSpiderPack = false
    }
  }

  private func importSpiderPackFromLocalFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json, .plainText]
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.title = "选择本地 Spider 适配器包 JSON 文件"
    guard panel.runModal() == .OK, let fileUrl = panel.url else { return }

    let accessed = fileUrl.startAccessingSecurityScopedResource()
    defer {
      if accessed { fileUrl.stopAccessingSecurityScopedResource() }
    }
    do {
      let rawJson = try String(contentsOf: fileUrl, encoding: .utf8)
      isImportingSpiderPack = true
      Task { @MainActor in
        await store.importSpiderPack(rawJson: rawJson)
        isImportingSpiderPack = false
      }
    } catch {
      store.showToast("读取适配器包文件失败：\(error.localizedDescription)", isError: true)
    }
  }
}

// MARK: - 5. 4K 网盘 (4K Netdisk)

@MainActor
struct MarcoNetdiskPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore
  @State private var showLocalNetdiskSheet = false
  @State private var selectedQrDrive = "quark"

  private static let defaultDrives = MarcoCloudDriveCardMeta.all.map(\.id)

  private var orderedDriveKeys: [String] {
    var list = store.driveOrder.filter { Self.defaultDrives.contains($0) }
    for key in Self.defaultDrives where !list.contains(key) {
      list.append(key)
    }
    return list
  }

  private func statusForDrive(_ key: String) -> MarcoNetdiskDriveStatus {
    if let match = store.netdiskStatus.first(where: { $0.drive == key }) {
      return match
    }
    return MarcoNetdiskDriveStatus(
      drive: key,
      name: Self.displayName(for: key),
      loggedIn: false,
      hint: "未配置"
    )
  }

  private static func displayName(for key: String) -> String {
    MarcoCloudDriveCardMeta.meta(for: key).name
  }

  private static func symbolName(for key: String) -> String {
    MarcoCloudDriveCardMeta.meta(for: key).symbol
  }

  private func moveDrive(at index: Int, delta: Int) {
    var order = orderedDriveKeys
    let target = index + delta
    guard index >= 0, index < order.count, target >= 0, target < order.count else { return }
    order.swapAt(index, target)
    Task { await store.setDriveOrder(order) }
  }

  private func openWebAuth(for driveKey: String) {
    let url = MarcoNetdiskWebAuthWindow.defaultAuthUrl(for: driveKey)
    MarcoNetdiskWebAuthWindow.present(drive: driveKey, urlString: url) { credential in
      guard let cred = credential, !cred.isEmpty else { return }
      Task { @MainActor in
        let ok = await store.saveNetdiskCredential(drive: driveKey, credential: cred)
        if ok {
          _ = await store.syncNetdiskToAllSources()
        }
      }
    }
  }

  var body: some View {
    Form {
      Section("一键同步至全部片源配置中心（含多仓子仓）") {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text("同步所有已配置网盘 Cookie / Token")
              .font(.body.weight(.medium))
            Text(
              store.lastNetdiskSyncMessage.isEmpty
                ? "自动将已登录的网盘凭据写入所有已添加片源、多仓子仓与本地脚本配置中心"
                : store.lastNetdiskSyncMessage
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
          Spacer()
          Button {
            Task { _ = await store.auditNetdiskSync() }
          } label: {
            if store.isAuditingNetdisk {
              HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("核验中…")
              }
            } else {
              Text("核验全源同步")
            }
          }
          .disabled(store.isAuditingNetdisk || store.isSyncingNetdisk)

          Button {
            Task { _ = await store.syncNetdiskToAllSources() }
          } label: {
            Text(store.isSyncingNetdisk ? "同步中…" : "一键同步全部源")
          }
          .buttonStyle(.borderedProminent)
          .disabled(store.isSyncingNetdisk)
        }

        if let audit = store.lastNetdiskSyncAudit {
          MarcoNetdiskAuditSummaryView(audit: audit, compact: true)
            .padding(.top, 4)
        }
      }

      Section("4K 网盘账号管理（已配置 \(store.loggedInNetdiskCount)/\(Self.defaultDrives.count)）") {
        ForEach(MarcoCloudDriveCardMeta.all) { meta in
          let driveKey = meta.id
          let item = statusForDrive(driveKey)
          HStack(spacing: 12) {
            Image(systemName: meta.symbol)
              .font(.title3)
              .foregroundStyle(item.loggedIn ? meta.accent : Color.secondary)
              .frame(width: 26)

            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(meta.name)
                  .font(.body.weight(.medium))
                Text(item.loggedIn ? "已授权" : "未配置")
                  .font(.caption2.weight(.semibold))
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(
                    (item.loggedIn ? Color.green : Color.secondary).opacity(0.16),
                    in: Capsule()
                  )
                  .foregroundStyle(item.loggedIn ? Color.green : Color.secondary)
              }
              Text(item.hint.isEmpty ? meta.subtitle : item.hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer()

            Button(meta.supportsQr ? "扫码 / 配置" : "配置 Cookie") {
              selectedQrDrive = driveKey
              showLocalNetdiskSheet = true
            }
            .controlSize(.small)

            if meta.supportsQr {
              Button("网页登录") {
                openWebAuth(for: driveKey)
              }
              .controlSize(.small)
              .buttonStyle(.borderedProminent)
            }

            if item.loggedIn {
              Button("清除", role: .destructive) {
                Task { await store.clearNetdiskCredential(drive: driveKey) }
              }
              .controlSize(.small)
            }
          }
          .padding(.vertical, 2)
        }
      }

      Section("优先解析顺序") {
        let keys = orderedDriveKeys
        ForEach(Array(keys.enumerated()), id: \.element) { index, key in
          HStack(spacing: 10) {
            Text("#\(index + 1)")
              .font(.caption.monospacedDigit().weight(.semibold))
              .foregroundStyle(.secondary)
              .frame(width: 24, alignment: .leading)
            Text(Self.displayName(for: key))
            Spacer()
            Button {
              moveDrive(at: index, delta: -1)
            } label: {
              Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)

            Button {
              moveDrive(at: index, delta: 1)
            } label: {
              Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index == keys.count - 1)
          }
        }
      }
    }
    .formStyle(.grouped)
    .sheet(isPresented: $showLocalNetdiskSheet) {
      MarcoNetdiskCenterSheet(store: store, initialDrive: selectedQrDrive)
    }
  }
}

// MARK: - 6. 同步与备份 (Sync & Backup)

@MainActor
struct MarcoSyncPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore

  @State private var webdavUrl = ""
  @State private var webdavUser = ""
  @State private var webdavPassword = ""
  @State private var autoSync = false
  @State private var syncSubs = true
  @State private var syncHistory = true
  @State private var syncDanmu = false
  @State private var isSyncingWebdav = false
  @State private var lanPeerAddress = ""
  @State private var isSyncingLan = false

  var body: some View {
    Form {
      Section("WebDAV 云同步") {
        TextField(
          "WebDAV 地址",
          text: $webdavUrl,
          prompt: Text("https://dav.jianguoyun.com/dav/")
        )
        TextField("用户名", text: $webdavUser, prompt: Text("WebDAV 账号"))
        SecureField(
          "密码 / 应用专用密码",
          text: $webdavPassword,
          prompt: Text(store.syncConfig.hasWebdavPassword ? "已保存（留空保持不变）" : "输入密码")
        )
        Toggle("启动时自动同步", isOn: $autoSync)
        Toggle("同步订阅与片源配置", isOn: $syncSubs)
        Toggle("同步收藏与观看历史", isOn: $syncHistory)
        Toggle("同步弹幕源设置", isOn: $syncDanmu)

        if !store.syncConfig.lastStatus.isEmpty || store.syncConfig.lastTimeMs > 0 {
          LabeledContent("上次同步状态") {
            VStack(alignment: .trailing, spacing: 2) {
              if !store.syncConfig.lastStatus.isEmpty {
                Text(store.syncConfig.lastStatus)
                  .font(.caption)
              }
              if store.syncConfig.lastTimeMs > 0 {
                Text(marcoFormatTimestampMs(store.syncConfig.lastTimeMs))
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
          }
        }

        HStack(spacing: 10) {
          Button("保存配置") {
            let trimmedPw = webdavPassword.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
              await store.saveWebdavConfig(
                url: webdavUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                user: webdavUser.trimmingCharacters(in: .whitespacesAndNewlines),
                password: trimmedPw.isEmpty ? nil : trimmedPw,
                autoSync: autoSync,
                syncSubs: syncSubs,
                syncHistory: syncHistory,
                syncDanmu: syncDanmu
              )
              webdavPassword = ""
            }
          }

          Spacer()

          Button {
            isSyncingWebdav = true
            Task {
              await store.runWebdavSync()
              isSyncingWebdav = false
            }
          } label: {
            if isSyncingWebdav {
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("同步中…")
              }
            } else {
              Text("立即同步")
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(isSyncingWebdav || webdavUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }

      if !store.syncConfig.danmuPendingAuthOrigins.isEmpty {
        Section("待授权的同步弹幕源") {
          Text("检测到从其他设备同步的弹幕源地址。为保护凭据安全，请确认是否允许向以下来源发送本机弹幕凭据。")
            .font(.caption)
            .foregroundStyle(.secondary)

          ForEach(store.syncConfig.danmuPendingAuthOrigins, id: \.self) { origin in
            HStack(spacing: 10) {
              Text(origin)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

              Spacer(minLength: 8)

              Button("允许使用凭证") {
                Task { await store.authorizeDanmuOrigin(origin: origin, authorized: true) }
              }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)

              Button("忽略", role: .destructive) {
                Task { await store.authorizeDanmuOrigin(origin: origin, authorized: false) }
              }
              .buttonStyle(.bordered)
              .controlSize(.small)
            }
            .padding(.vertical, 2)
          }
        }
      }

      Section("局域网扫码快传") {
        if store.lanServerInfo.running {
          let qrText = store.lanServerInfo.qrPayload.isEmpty
            ? store.lanServerInfo.url
            : store.lanServerInfo.qrPayload
          HStack(alignment: .top, spacing: 16) {
            if let qrImg = MarcoQRCodeGenerator.image(from: qrText, dimension: 148) {
              Image(nsImage: qrImg)
                .interpolation(.none)
                .resizable()
                .frame(width: 148, height: 148)
                .padding(6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 8) {
              Text("局域网快传服务运行中")
                .font(.headline)
              Text(store.lanServerInfo.url)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
              if store.lanServerInfo.addresses.count > 1 {
                Text("可用地址：" + store.lanServerInfo.addresses.joined(separator: " / "))
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
              HStack(spacing: 8) {
                Button("复制地址") {
                  let pb = NSPasteboard.general
                  pb.clearContents()
                  pb.setString(store.lanServerInfo.url, forType: .string)
                  store.showToast("已复制局域网快传地址")
                }
                Button("停止服务", role: .destructive) {
                  Task { await store.stopLanSyncServer() }
                }
              }
            }
          }
          .padding(.vertical, 4)
        } else {
          HStack {
            Text("开启本地快传后，手机/电视扫码即可一键同步配置与观看记录。")
              .font(.callout)
              .foregroundStyle(.secondary)
            Spacer()
            Button("启动局域网快传服务") {
              Task { await store.startLanSyncServer() }
            }
            .buttonStyle(.borderedProminent)
          }
        }

        HStack(spacing: 8) {
          TextField("输入对端局域网快传地址", text: $lanPeerAddress)
          Button("同步对端") {
            let trimmed = lanPeerAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            isSyncingLan = true
            Task {
              await store.syncWithLanPeer(trimmed)
              isSyncingLan = false
            }
          }
          .disabled(isSyncingLan || lanPeerAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }

      Section("跨平台 JSON 备份") {
        HStack(spacing: 12) {
          Button("导出备份文件…") {
            exportBackupFile()
          }
          Button("从文件恢复备份…") {
            importBackupFile()
          }
          Spacer()
          Text("兼容 Android / iOS / Windows / macOS")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .formStyle(.grouped)
    .onAppear {
      syncWebdavDraft()
    }
    .onChange(of: store.syncConfig) { _, _ in
      syncWebdavDraft()
    }
  }

  private func syncWebdavDraft() {
    webdavUrl = store.syncConfig.webdavUrl
    webdavUser = store.syncConfig.webdavUser
    autoSync = store.syncConfig.autoSync
    syncSubs = store.syncConfig.syncSubs
    syncHistory = store.syncConfig.syncHistory
    syncDanmu = store.syncConfig.syncDanmu
  }

  private func exportBackupFile() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = "marco-movie-backup.json"
    panel.title = "导出 Marco Movie 备份文件"
    guard panel.runModal() == .OK, let targetUrl = panel.url else { return }

    Task { @MainActor in
      guard let rawJson = await store.exportBackupJson() else { return }
      let accessed = targetUrl.startAccessingSecurityScopedResource()
      defer {
        if accessed { targetUrl.stopAccessingSecurityScopedResource() }
      }
      do {
        try Data(rawJson.utf8).write(to: targetUrl, options: .atomic)
        store.showToast("已导出备份：\(targetUrl.lastPathComponent)")
      } catch {
        store.showToast("写入备份文件失败：\(error.localizedDescription)", isError: true)
      }
    }
  }

  private func importBackupFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.title = "选择 Marco Movie 备份文件"
    guard panel.runModal() == .OK, let sourceUrl = panel.url else { return }

    let accessed = sourceUrl.startAccessingSecurityScopedResource()
    defer {
      if accessed { sourceUrl.stopAccessingSecurityScopedResource() }
    }
    do {
      let rawJson = try String(contentsOf: sourceUrl, encoding: .utf8)
      Task { @MainActor in
        _ = await store.importBackupJson(rawJson)
      }
    } catch {
      store.showToast("读取备份文件失败：\(error.localizedDescription)", isError: true)
    }
  }
}

// MARK: - 7. 关于 (Standalone About Window View)

@MainActor
struct MarcoAboutPreferencesPane: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  @State private var showLocalUpdateSheet = false
  @State private var showLocalAuthorContactSheet = false

  var body: some View {
    Form {
      Section {
        VStack(spacing: 12) {
          MarcoBrandLogoGlyph(size: 76)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.14), radius: 14, y: 6)

          MarcoImmersiveBrandWordmark(
            useLightInk: colorScheme == .dark,
            overHero: false,
            lockupHeight: 34
          )

          Text("版本 v\(store.appVersion) (\(store.buildNumber))")
            .font(.subheadline)
            .foregroundStyle(.secondary)

          Text("100% 原生 macOS 14+ SwiftUI + AppKit · libmpv VideoToolbox 硬件渲染 · 无头核心引擎")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
      }

      Section {
        HStack(spacing: 8) {
          Button {
            showLocalUpdateSheet = true
            Task { await store.checkForUpdates(presentSheet: false) }
          } label: {
            if store.isCheckingUpdate {
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在检查…")
              }
            } else {
              Text("检查更新…")
            }
          }
          .buttonStyle(.borderedProminent)
          .disabled(store.isCheckingUpdate)

          Button("导出诊断日志") {
            Task { await store.exportDiagnosticsBundle() }
          }

          Spacer()

          Button("联系作者…") {
            showLocalAuthorContactSheet = true
          }
        }

        HStack {
          Label("官方账号", systemImage: "checkmark.seal")
          Spacer()
          Text("PILIPALA来信")
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }

        HStack {
          Label("官方网站", systemImage: "globe")
          Spacer()
          Button("访问 marcotv.wlj9919.top") {
            if let url = URL(string: "https://marcotv.wlj9919.top") {
              NSWorkspace.shared.open(url)
            }
          }
          .buttonStyle(.link)
        }
      } header: {
        Text("维护与官方渠道")
      } footer: {
        Text(
          "工具中立声明：Marco Movie 是一款本地多媒体播放器与配置源管理工具，本身不内置、不提供、不托管任何影视资源或直播流。所有订阅源与内容均由用户自行添加与管理，请严格遵守所在地区的法律法规。"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
    }
    .formStyle(.grouped)
    .sheet(isPresented: $showLocalUpdateSheet) {
      MarcoUpdateSheet(store: store)
    }
    .sheet(isPresented: $showLocalAuthorContactSheet) {
      MarcoAuthorContactSheet()
    }
  }
}
