// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreVideo
import FlutterMacOS
import Foundation

// MARK: - Notification Names

extension Notification.Name {
  static let marcoPlayerCommand = Notification.Name("MarcoPlayerCommand")
  static let marcoFocusSearchField = Notification.Name("MarcoFocusSearchField")
  static let marcoDisplayChanged = Notification.Name("MarcoMovieDisplayChanged")
}

// MARK: - Native macOS Menu Bar Action Target

@MainActor
final class MarcoMenuActionTarget: NSObject, NSMenuItemValidation {
  static let shared = MarcoMenuActionTarget()

  weak var store: MarcoAppStore?
  weak var mainWindow: MainFlutterWindow?

  private override init() {
    super.init()
  }

  private func resolvedStore() -> MarcoAppStore? {
    store ?? MarcoAppStore.shared
  }

  private func bringMainWindowToFront() {
    let win = mainWindow ?? resolvedStore()?.mainWindow
    win?.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  // MARK: - NSMenuItemValidation

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(sendPlayerCommand(_:)) {
      guard let store = resolvedStore(), store.activePlaybackRequest != nil else {
        return false
      }
      guard let targetWindow = mainWindow ?? store.mainWindow,
            NSApp.keyWindow === targetWindow else {
        return false
      }
      if let responder = NSApp.keyWindow?.firstResponder, responder is NSText {
        return false
      }
      return true
    }

    if menuItem.action == #selector(selectSidebarSection(_:)),
       let raw = menuItem.representedObject as? String,
       let store = resolvedStore() {
      menuItem.state = (store.selectedSection.rawValue == raw) ? .on : .off
      return true
    }

    return true
  }

  // MARK: - Application Menu Actions

  @objc func openAboutPanel(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    MarcoAboutWindowController.shared.show(store: store)
  }

  @objc func openPreferences(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    MarcoPreferencesWindowController.shared.show(store: store, pane: .general)
  }

  @objc func checkForUpdates(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    Task { @MainActor in
      await store.checkForUpdates(presentSheet: true)
    }
  }

  // MARK: - File Menu Actions

  @objc func importConfig(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.showImportConfigSheet = true
  }

  @objc func connectEmby(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.showEmbyConnectSheet = true
  }

  @objc func refreshCurrentPage(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    Task { @MainActor in
      if let target = store.presentedDetailTarget {
        await store.loadDetail(for: target)
        return
      }
      switch store.selectedSection {
      case .discover:
        await store.loadHome(forceRefresh: true)
        await store.loadCuratedModules(forceRefresh: true)
      case .categories:
        if !store.selectedCategoryId.isEmpty {
          await store.loadCategory(categoryId: store.selectedCategoryId, reset: true)
        } else {
          await store.loadHome(forceRefresh: true)
        }
      case .live:
        await store.loadLiveGroups(forceRefresh: true)
      case .search:
        if !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          await store.startGlobalSearch(store.searchQuery)
        }
      case .netdisk:
        if let cur = store.quarkFolderStack.last {
          await store.loadQuarkOwnedFolder(folderId: cur.id, folderName: cur.name)
        } else {
          await store.loadQuarkOwnedFolder(folderId: "0", folderName: "夸克网盘")
        }
      case .favorites, .history, .downloads:
        if let snap: MarcoAppSnapshot = try? await store.bridge.call("bootstrap") {
          store.applySnapshot(snap)
        }
      }
    }
  }

  @objc func refreshAllSubscriptions(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    Task { @MainActor in
      await store.refreshSubscriptions(subscriptionId: nil)
    }
  }

  @objc func openSubscriptions(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.showSubscriptionManagerSheet = true
  }

  @objc func openNetdisk(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.showNetdiskSheet = true
  }

  // MARK: - Edit & View Menu Actions

  @objc func focusGlobalSearch(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.presentedDetailTarget = nil
    store.selectedSection = .search
    NotificationCenter.default.post(name: .marcoFocusSearchField, object: nil)
  }

  @objc func selectSidebarSection(_ sender: NSMenuItem) {
    guard let store = resolvedStore(),
          let raw = sender.representedObject as? String,
          let section = MarcoSidebarSection(rawValue: raw) else {
      return
    }
    bringMainWindowToFront()
    store.presentedDetailTarget = nil
    store.selectedSection = section
  }

  // MARK: - Playback Menu Actions

  @objc func sendPlayerCommand(_ sender: NSMenuItem) {
    guard let cmd = sender.representedObject as? String, !cmd.isEmpty else { return }
    NotificationCenter.default.post(
      name: .marcoPlayerCommand,
      object: nil,
      userInfo: ["command": cmd]
    )
  }

  // MARK: - Help Menu Actions

  @objc func openOfficialWebsite(_ sender: Any?) {
    if let url = URL(string: "https://marcotv.wlj9919.top") {
      NSWorkspace.shared.open(url)
    }
  }

  @objc func exportDiagnostics(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    Task { @MainActor in
      await store.exportDiagnosticsBundle()
    }
  }

  @objc func openAuthorContact(_ sender: Any?) {
    guard let store = resolvedStore() else { return }
    bringMainWindowToFront()
    store.showAuthorContactSheet = true
  }
}

// MARK: - Native macOS Menu Bar Installer

@MainActor
enum MarcoMenuBarInstaller {
  private static func makeItem(
    title: String,
    action: Selector?,
    keyEquivalent: String = "",
    modifiers: NSEvent.ModifierFlags = [.command],
    target: AnyObject? = nil,
    representedObject: Any? = nil
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
    item.keyEquivalentModifierMask = keyEquivalent.isEmpty ? [] : modifiers
    item.target = target
    item.representedObject = representedObject
    return item
  }

  static func install(store: MarcoAppStore, mainWindow: MainFlutterWindow? = nil) {
    let target = MarcoMenuActionTarget.shared
    target.store = store
    if let win = mainWindow ?? store.mainWindow {
      target.mainWindow = win
    }

    let mainMenu = NSMenu(title: "MainMenu")

    // 1. Application Menu (Marco Movie)
    let appMenuItem = NSMenuItem()
    let appMenu = NSMenu(title: "Marco Movie")
    appMenu.addItem(
      makeItem(
        title: "关于 Marco Movie",
        action: #selector(MarcoMenuActionTarget.openAboutPanel(_:)),
        target: target
      )
    )
    appMenu.addItem(
      makeItem(
        title: "检查更新…",
        action: #selector(MarcoMenuActionTarget.checkForUpdates(_:)),
        target: target
      )
    )
    appMenu.addItem(.separator())
    appMenu.addItem(
      makeItem(
        title: "偏好设置…",
        action: #selector(MarcoMenuActionTarget.openPreferences(_:)),
        keyEquivalent: ",",
        modifiers: [.command],
        target: target
      )
    )
    appMenu.addItem(.separator())
    appMenu.addItem(
      makeItem(
        title: "隐藏 Marco Movie",
        action: #selector(NSApplication.hide(_:)),
        keyEquivalent: "h",
        modifiers: [.command],
        target: nil
      )
    )
    appMenu.addItem(
      makeItem(
        title: "隐藏其他",
        action: #selector(NSApplication.hideOtherApplications(_:)),
        keyEquivalent: "h",
        modifiers: [.command, .option],
        target: nil
      )
    )
    appMenu.addItem(
      makeItem(
        title: "显示全部",
        action: #selector(NSApplication.unhideAllApplications(_:)),
        target: nil
      )
    )
    appMenu.addItem(.separator())
    appMenu.addItem(
      makeItem(
        title: "退出 Marco Movie",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q",
        modifiers: [.command],
        target: nil
      )
    )
    appMenuItem.submenu = appMenu
    mainMenu.addItem(appMenuItem)

    // 2. 文件 (File)
    let fileMenuItem = NSMenuItem()
    let fileMenu = NSMenu(title: "文件")
    fileMenu.addItem(
      makeItem(
        title: "导入配置源…",
        action: #selector(MarcoMenuActionTarget.importConfig(_:)),
        keyEquivalent: "i",
        modifiers: [.command],
        target: target
      )
    )
    fileMenu.addItem(
      makeItem(
        title: "连接 Emby 服务器…",
        action: #selector(MarcoMenuActionTarget.connectEmby(_:)),
        target: target
      )
    )
    fileMenu.addItem(.separator())
    fileMenu.addItem(
      makeItem(
        title: "刷新当前页面",
        action: #selector(MarcoMenuActionTarget.refreshCurrentPage(_:)),
        keyEquivalent: "r",
        modifiers: [.command],
        target: target
      )
    )
    fileMenu.addItem(
      makeItem(
        title: "安全刷新全部订阅",
        action: #selector(MarcoMenuActionTarget.refreshAllSubscriptions(_:)),
        keyEquivalent: "r",
        modifiers: [.command, .shift],
        target: target
      )
    )
    fileMenu.addItem(.separator())
    fileMenu.addItem(
      makeItem(
        title: "管理订阅…",
        action: #selector(MarcoMenuActionTarget.openSubscriptions(_:)),
        target: target
      )
    )
    fileMenu.addItem(
      makeItem(
        title: "4K 网盘账号…",
        action: #selector(MarcoMenuActionTarget.openNetdisk(_:)),
        target: target
      )
    )
    fileMenu.addItem(.separator())
    fileMenu.addItem(
      makeItem(
        title: "关闭窗口",
        action: #selector(NSWindow.performClose(_:)),
        keyEquivalent: "w",
        modifiers: [.command],
        target: nil
      )
    )
    fileMenuItem.submenu = fileMenu
    mainMenu.addItem(fileMenuItem)

    // 3. 编辑 (Edit)
    let editMenuItem = NSMenuItem()
    let editMenu = NSMenu(title: "编辑")
    editMenu.addItem(
      makeItem(
        title: "撤销",
        action: Selector(("undo:")),
        keyEquivalent: "z",
        modifiers: [.command],
        target: nil
      )
    )
    editMenu.addItem(
      makeItem(
        title: "重做",
        action: Selector(("redo:")),
        keyEquivalent: "z",
        modifiers: [.command, .shift],
        target: nil
      )
    )
    editMenu.addItem(.separator())
    editMenu.addItem(
      makeItem(
        title: "剪切",
        action: #selector(NSText.cut(_:)),
        keyEquivalent: "x",
        modifiers: [.command],
        target: nil
      )
    )
    editMenu.addItem(
      makeItem(
        title: "拷贝",
        action: #selector(NSText.copy(_:)),
        keyEquivalent: "c",
        modifiers: [.command],
        target: nil
      )
    )
    editMenu.addItem(
      makeItem(
        title: "粘贴",
        action: #selector(NSText.paste(_:)),
        keyEquivalent: "v",
        modifiers: [.command],
        target: nil
      )
    )
    editMenu.addItem(
      makeItem(
        title: "全选",
        action: #selector(NSText.selectAll(_:)),
        keyEquivalent: "a",
        modifiers: [.command],
        target: nil
      )
    )
    editMenu.addItem(.separator())
    editMenu.addItem(
      makeItem(
        title: "全局搜索",
        action: #selector(MarcoMenuActionTarget.focusGlobalSearch(_:)),
        keyEquivalent: "f",
        modifiers: [.command],
        target: target
      )
    )
    editMenuItem.submenu = editMenu
    mainMenu.addItem(editMenuItem)

    // 4. 视图 (View)
    let viewMenuItem = NSMenuItem()
    let viewMenu = NSMenu(title: "视图")
    for (idx, section) in MarcoSidebarSection.allCases.enumerated() {
      viewMenu.addItem(
        makeItem(
          title: section.title,
          action: #selector(MarcoMenuActionTarget.selectSidebarSection(_:)),
          keyEquivalent: "\(idx + 1)",
          modifiers: [.command],
          target: target,
          representedObject: section.rawValue
        )
      )
    }
    viewMenu.addItem(.separator())
    viewMenu.addItem(
      makeItem(
        title: "切换全屏",
        action: #selector(NSWindow.toggleFullScreen(_:)),
        keyEquivalent: "f",
        modifiers: [.control, .command],
        target: nil
      )
    )
    viewMenuItem.submenu = viewMenu
    mainMenu.addItem(viewMenuItem)

    // 5. 播放 (Playback)
    let playMenuItem = NSMenuItem()
    let playMenu = NSMenu(title: "播放")
    let leftKey = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    let rightKey = String(UnicodeScalar(NSRightArrowFunctionKey)!)
    let upKey = String(UnicodeScalar(NSUpArrowFunctionKey)!)
    let downKey = String(UnicodeScalar(NSDownArrowFunctionKey)!)

    let playbackCommands: [(title: String, key: String, cmd: String)] = [
      ("播放/暂停", " ", "togglePlay"),
      ("快退 10 秒", leftKey, "seekBackward"),
      ("快进 10 秒", rightKey, "seekForward"),
      ("增大音量", upKey, "volumeUp"),
      ("减小音量", downKey, "volumeDown"),
      ("静音", "m", "toggleMute"),
    ]
    for entry in playbackCommands {
      playMenu.addItem(
        makeItem(
          title: entry.title,
          action: #selector(MarcoMenuActionTarget.sendPlayerCommand(_:)),
          keyEquivalent: entry.key,
          modifiers: [],
          target: target,
          representedObject: entry.cmd
        )
      )
    }
    playMenu.addItem(.separator())
    let secondaryPlaybackCommands: [(title: String, key: String, cmd: String)] = [
      ("开关弹幕", "d", "toggleDanmaku"),
      ("切换字幕", "s", "cycleSubtitle"),
      ("上一集", "p", "previousEpisode"),
      ("下一集", "n", "nextEpisode"),
    ]
    for entry in secondaryPlaybackCommands {
      playMenu.addItem(
        makeItem(
          title: entry.title,
          action: #selector(MarcoMenuActionTarget.sendPlayerCommand(_:)),
          keyEquivalent: entry.key,
          modifiers: [],
          target: target,
          representedObject: entry.cmd
        )
      )
    }
    playMenuItem.submenu = playMenu
    mainMenu.addItem(playMenuItem)

    // 6. 窗口 (Window)
    let windowMenuItem = NSMenuItem()
    let windowMenu = NSMenu(title: "窗口")
    windowMenu.addItem(
      makeItem(
        title: "最小化",
        action: #selector(NSWindow.performMiniaturize(_:)),
        keyEquivalent: "m",
        modifiers: [.command],
        target: nil
      )
    )
    windowMenu.addItem(
      makeItem(
        title: "缩放",
        action: #selector(NSWindow.performZoom(_:)),
        target: nil
      )
    )
    windowMenu.addItem(.separator())
    windowMenu.addItem(
      makeItem(
        title: "前置全部窗口",
        action: #selector(NSApplication.arrangeInFront(_:)),
        target: nil
      )
    )
    windowMenuItem.submenu = windowMenu
    mainMenu.addItem(windowMenuItem)

    // 7. 帮助 (Help)
    let helpMenuItem = NSMenuItem()
    let helpMenu = NSMenu(title: "帮助")
    helpMenu.addItem(
      makeItem(
        title: "访问官方网站",
        action: #selector(MarcoMenuActionTarget.openOfficialWebsite(_:)),
        target: target
      )
    )
    helpMenu.addItem(
      makeItem(
        title: "导出诊断日志包",
        action: #selector(MarcoMenuActionTarget.exportDiagnostics(_:)),
        target: target
      )
    )
    helpMenu.addItem(
      makeItem(
        title: "联系作者（PILIPALA来信）",
        action: #selector(MarcoMenuActionTarget.openAuthorContact(_:)),
        target: target
      )
    )
    helpMenuItem.submenu = helpMenu
    mainMenu.addItem(helpMenuItem)

    NSApp.mainMenu = mainMenu
    NSApp.windowsMenu = windowMenu
    NSApp.helpMenu = helpMenu
  }
}

// MARK: - MainFlutterWindow Lifecycle, Bounds Persistence & Display Refresh Sync

extension MainFlutterWindow {
  private static let marcoWindowFrameDefaultsKey = "marco_macos_window_frame_v1"
  private static let marcoMinWindowSize = NSSize(width: 720, height: 520)
  private static let marcoDefaultWindowSize = NSSize(width: 1360, height: 840)
  private static let marcoMinVisibleWidth: CGFloat = 180
  private static let marcoMinVisibleHeight: CGFloat = 80
  private static let marcoDisplayChangedNotification = Notification.Name("MarcoMovieDisplayChanged")

  private static func marcoIsValidFrame(_ frame: NSRect) -> Bool {
    return frame.origin.x.isFinite
      && frame.origin.y.isFinite
      && frame.size.width.isFinite
      && frame.size.height.isFinite
      && frame.size.width >= marcoMinWindowSize.width
      && frame.size.height >= marcoMinWindowSize.height
      && frame.size.width <= 16384
      && frame.size.height <= 16384
      && frame.origin.x > -16000
      && frame.origin.y > -16000
      && frame.origin.x < 32768
      && frame.origin.y < 32768
  }

  private static func marcoCenteredFrame(in visibleFrame: NSRect, preferredSize: NSSize) -> NSRect {
    let safeW = visibleFrame.width > 0 ? visibleFrame.width : marcoDefaultWindowSize.width
    let safeH = visibleFrame.height > 0 ? visibleFrame.height : marcoDefaultWindowSize.height
    let minW = min(marcoMinWindowSize.width, safeW)
    let minH = min(marcoMinWindowSize.height, safeH)
    let targetW: CGFloat
    if preferredSize.width <= safeW {
      targetW = max(minW, preferredSize.width)
    } else {
      targetW = min(safeW, max(minW, safeW - 24))
    }
    let targetH: CGFloat
    if preferredSize.height <= safeH {
      targetH = max(minH, preferredSize.height)
    } else {
      targetH = min(safeH, max(minH, safeH - 24))
    }
    let x = visibleFrame.minX + (safeW - targetW) / 2.0
    let y = visibleFrame.minY + (safeH - targetH) / 2.0
    return NSRect(x: x.rounded(), y: y.rounded(), width: targetW.rounded(), height: targetH.rounded())
  }

  private static func marcoResolveFrame(
    saved: NSRect?,
    visibleFrames: [NSRect],
    primaryVisibleFrame: NSRect
  ) -> NSRect {
    let validFrames = visibleFrames.filter { $0.width > 0 && $0.height > 0 }
    let primary = (primaryVisibleFrame.width > 0 && primaryVisibleFrame.height > 0)
      ? primaryVisibleFrame
      : (validFrames.first ?? NSRect(x: 0, y: 0, width: 1440, height: 875))

    guard let candidate = saved, marcoIsValidFrame(candidate) else {
      return marcoCenteredFrame(in: primary, preferredSize: marcoDefaultWindowSize)
    }
    if validFrames.isEmpty {
      return candidate
    }

    var bestFrame: NSRect?
    var bestArea: CGFloat = -1
    var bestInter = NSRect.zero
    for frame in validFrames {
      let inter = candidate.intersection(frame)
      if inter.isNull || inter.width <= 0 || inter.height <= 0 { continue }
      let area = inter.width * inter.height
      if area > bestArea {
        bestArea = area
        bestFrame = frame
        bestInter = inter
      }
    }

    guard let target = bestFrame, bestInter.width >= 120, bestInter.height >= marcoMinVisibleHeight else {
      return marcoCenteredFrame(in: primary, preferredSize: candidate.size)
    }

    let minW = min(marcoMinWindowSize.width, target.width)
    let minH = min(marcoMinWindowSize.height, target.height)
    let clampedW = min(target.width, max(minW, candidate.width))
    let clampedH = min(target.height, max(minH, candidate.height))

    let minX = target.minX
    let maxX = max(target.minX, target.maxX - min(marcoMinVisibleWidth, clampedW))
    let clampedX = min(maxX, max(minX, candidate.minX))

    let minTopY = min(target.maxY, target.minY + min(marcoMinVisibleHeight, clampedH))
    let clampedTopY = min(target.maxY, max(minTopY, candidate.minY + clampedH))
    let clampedY = clampedTopY - clampedH

    return NSRect(
      x: clampedX.rounded(),
      y: clampedY.rounded(),
      width: clampedW.rounded(),
      height: clampedH.rounded()
    )
  }

  private static func marcoEncodeFrame(_ frame: NSRect) -> [String: Double] {
    return [
      "x": Double(frame.origin.x),
      "y": Double(frame.origin.y),
      "width": Double(frame.size.width),
      "height": Double(frame.size.height),
    ]
  }

  private static func marcoDecodeFrame(_ dict: [String: Any]?) -> NSRect? {
    guard let dict = dict,
          let x = (dict["x"] as? NSNumber)?.doubleValue,
          let y = (dict["y"] as? NSNumber)?.doubleValue,
          let w = (dict["width"] as? NSNumber)?.doubleValue,
          let h = (dict["height"] as? NSNumber)?.doubleValue else {
      return nil
    }
    let rect = NSRect(x: x, y: y, width: w, height: h)
    return marcoIsValidFrame(rect) ? rect : nil
  }

  private static func marcoLoadSavedFrame() -> NSRect? {
    let raw = UserDefaults.standard.dictionary(forKey: marcoWindowFrameDefaultsKey)
    return marcoDecodeFrame(raw)
  }

  func marcoCurrentDisplayID() -> CGDirectDisplayID {
    let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
    if let num = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      return CGDirectDisplayID(num.uint32Value)
    }
    return CGMainDisplayID()
  }

  func marcoBuildDisplayRefreshInfo() -> [String: Any] {
    let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
    let displayID = self.marcoCurrentDisplayID()
    var refreshHz: Double = 0
    var source = "unknown"
    var isVariableRefresh = false
    var cgModeRate: Double = 0
    if let mode = CGDisplayCopyDisplayMode(displayID) {
      cgModeRate = mode.refreshRate
    }
    if let sc = screen {
      let maxFps = Double(sc.maximumFramesPerSecond)
      if maxFps >= 23.0 && maxFps <= 480.0 {
        if cgModeRate >= 23.0 && cgModeRate <= 480.0 && abs(cgModeRate - maxFps) <= 1.0 {
          refreshHz = cgModeRate
          source = "cg_display_mode"
        } else {
          refreshHz = maxFps
          source = "nsscreen_max_fps"
        }
        if maxFps >= 120.0 && cgModeRate == 0 {
          isVariableRefresh = true
        }
      }
    }
    if refreshHz <= 0 && cgModeRate >= 23.0 && cgModeRate <= 480.0 {
      refreshHz = cgModeRate
      source = "cg_display_mode"
    }
    var probeLink: CVDisplayLink?
    let canCreateDisplayLink = (CVDisplayLinkCreateWithCGDisplay(displayID, &probeLink) == kCVReturnSuccess && probeLink != nil)
    if refreshHz <= 0, let link = probeLink {
      let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
      // kCVTimeIsIndefinite == 1 << 0 (fixed CoreVideo ABI bit in CVTime.flags)
      if (period.flags & Int32(1)) == 0 && period.timeValue > 0 {
        let hz = Double(period.timeScale) / Double(period.timeValue)
        if hz >= 23.0 && hz <= 480.0 {
          refreshHz = hz
          source = "cv_display_link"
        }
      }
    }
    let envFlag = getenv("MARCO_MPV_VSYNC_PACED").map { String(cString: $0) }
    let vsyncPaced: Bool
    if envFlag == "1" {
      vsyncPaced = true
    } else if envFlag == "0" {
      vsyncPaced = false
    } else if let layerState = MarcoMpvOpenGLLayer.currentVsyncPacedOverride() {
      vsyncPaced = layerState
    } else {
      vsyncPaced = canCreateDisplayLink
    }
    let screenName = screen?.localizedName ?? ""
    return [
      "refreshRateHz": refreshHz,
      "vsyncPaced": vsyncPaced,
      "isVariableRefresh": isVariableRefresh,
      "source": source,
      "screenName": screenName,
    ]
  }

  func marcoNotifyDisplayChanged() {
    let displayID = self.marcoCurrentDisplayID()
    let refreshInfo = self.marcoBuildDisplayRefreshInfo()
    DispatchQueue.main.async {
      NotificationCenter.default.post(
        name: Self.marcoDisplayChangedNotification,
        object: nil,
        userInfo: ["displayID": NSNumber(value: displayID)]
      )
    }
    self.marcoWindowChannel?.invokeMethod(
      "onDisplayRefreshRateChanged",
      arguments: refreshInfo
    )
  }

  func marcoRestoreInitialFrame() {
    self.isRestorable = false
    self.minSize = Self.marcoMinWindowSize
    let screens = NSScreen.screens
    let visibleFrames = screens.map { $0.visibleFrame }
    let primary = screens.first?.visibleFrame
      ?? NSScreen.main?.visibleFrame
      ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
    let saved = Self.marcoLoadSavedFrame()
    let resolved = Self.marcoResolveFrame(
      saved: saved,
      visibleFrames: visibleFrames,
      primaryVisibleFrame: primary
    )
    self.marcoRestoredFromSaved = (saved != nil)
    self.marcoLastNormalFrame = (saved != nil) ? resolved : nil
    self.setFrame(resolved, display: true)
  }

  func marcoEnsureWindowChromeVisible() {
    self.minSize = Self.marcoMinWindowSize
    self.toolbar = nil
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.isMovableByWindowBackground = false
    self.styleMask.insert(.fullSizeContentView)
    if !self.styleMask.contains(.fullScreen) {
      self.standardWindowButton(.closeButton)?.isHidden = false
      self.standardWindowButton(.miniaturizeButton)?.isHidden = false
      self.standardWindowButton(.zoomButton)?.isHidden = false
    }
  }

  func marcoApplyThemeMode(_ mode: String) {
    switch mode.lowercased() {
    case "light":
      self.appearance = NSAppearance(named: .aqua)
    case "dark":
      self.appearance = NSAppearance(named: .darkAqua)
    default:
      self.appearance = nil
    }
    self.marcoEnsureWindowChromeVisible()
  }

  func marcoClampVisibleIfNeeded() {
    guard !self.marcoInFullscreenTransition,
          !self.marcoIsMiniaturizing,
          !self.marcoIsClosing,
          !self.styleMask.contains(.fullScreen),
          !self.isMiniaturized else {
      return
    }
    let screens = NSScreen.screens
    guard !screens.isEmpty else { return }
    let visibleFrames = screens.map { $0.visibleFrame }
    let primary = screens[0].visibleFrame
    let current = self.frame
    let clamped = Self.marcoResolveFrame(
      saved: current,
      visibleFrames: visibleFrames,
      primaryVisibleFrame: primary
    )
    if abs(clamped.origin.x - current.origin.x) > 1
        || abs(clamped.origin.y - current.origin.y) > 1
        || abs(clamped.size.width - current.size.width) > 1
        || abs(clamped.size.height - current.size.height) > 1 {
      self.setFrame(clamped, display: true)
      self.marcoLastNormalFrame = clamped
    }
  }

  func marcoPersistNormalFrame(forceSynchronize: Bool = false) {
    guard !self.marcoInFullscreenTransition,
          !self.marcoIsMiniaturizing,
          !self.marcoIsClosing,
          !self.styleMask.contains(.fullScreen),
          !self.isMiniaturized,
          self.isVisible else {
      return
    }
    let current = self.frame
    guard Self.marcoIsValidFrame(current) else { return }
    self.marcoLastNormalFrame = current
    UserDefaults.standard.set(Self.marcoEncodeFrame(current), forKey: Self.marcoWindowFrameDefaultsKey)
    if forceSynchronize {
      UserDefaults.standard.synchronize()
    }
  }

  func marcoFlushLastNormalFrameOnTerminate() {
    if self.isVisible {
      self.marcoPersistNormalFrame(forceSynchronize: true)
      return
    }
    if let last = self.marcoLastNormalFrame, Self.marcoIsValidFrame(last) {
      UserDefaults.standard.set(Self.marcoEncodeFrame(last), forKey: Self.marcoWindowFrameDefaultsKey)
      UserDefaults.standard.synchronize()
    }
  }

  private func marcoAddWindowObserver(
    _ name: Notification.Name,
    object: Any?,
    handler: @escaping @MainActor (MainFlutterWindow) -> Void
  ) {
    let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let strongSelf = self else { return }
        handler(strongSelf)
      }
    }
    self.marcoWindowObservers.append(token)
  }

  func marcoInstallWindowObservers() {
    guard self.marcoWindowObservers.isEmpty else { return }

    marcoAddWindowObserver(NSWindow.didMoveNotification, object: self) { win in
      win.marcoPersistNormalFrame()
    }
    marcoAddWindowObserver(NSWindow.didResizeNotification, object: self) { win in
      win.marcoPersistNormalFrame()
    }
    marcoAddWindowObserver(NSWindow.didEndLiveResizeNotification, object: self) { win in
      win.marcoPersistNormalFrame(forceSynchronize: true)
    }
    marcoAddWindowObserver(NSWindow.didChangeScreenNotification, object: self) { win in
      win.marcoNotifyDisplayChanged()
    }
    marcoAddWindowObserver(NSWindow.willEnterFullScreenNotification, object: self) { win in
      win.marcoPersistNormalFrame(forceSynchronize: true)
      win.marcoInFullscreenTransition = true
    }
    marcoAddWindowObserver(NSWindow.didEnterFullScreenNotification, object: self) { win in
      win.marcoInFullscreenTransition = false
      win.marcoNotifyDisplayChanged()
    }
    marcoAddWindowObserver(NSWindow.willExitFullScreenNotification, object: self) { win in
      win.marcoInFullscreenTransition = true
    }
    marcoAddWindowObserver(NSWindow.didExitFullScreenNotification, object: self) { win in
      win.marcoInFullscreenTransition = false
      win.marcoEnsureWindowChromeVisible()
      win.marcoClampVisibleIfNeeded()
      win.marcoPersistNormalFrame(forceSynchronize: true)
      win.marcoNotifyDisplayChanged()
    }
    marcoAddWindowObserver(NSWindow.willMiniaturizeNotification, object: self) { win in
      win.marcoPersistNormalFrame(forceSynchronize: true)
      win.marcoIsMiniaturizing = true
    }
    marcoAddWindowObserver(NSWindow.didDeminiaturizeNotification, object: self) { win in
      win.marcoIsMiniaturizing = false
      win.marcoEnsureWindowChromeVisible()
      win.marcoClampVisibleIfNeeded()
    }
    marcoAddWindowObserver(NSWindow.willCloseNotification, object: self) { win in
      win.marcoPersistNormalFrame(forceSynchronize: true)
      win.marcoIsClosing = true
    }
    marcoAddWindowObserver(NSApplication.willTerminateNotification, object: nil) { win in
      win.marcoFlushLastNormalFrameOnTerminate()
      win.marcoShutdownHeadlessEngine()
    }
    marcoAddWindowObserver(NSApplication.didChangeScreenParametersNotification, object: nil) { win in
      win.marcoClampVisibleIfNeeded()
      win.marcoEnsureWindowChromeVisible()
      win.marcoNotifyDisplayChanged()
    }
  }

  func marcoRegisterWindowChannel(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "marco_movie/macos_window",
      binaryMessenger: binaryMessenger
    )
    self.marcoWindowChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor [weak self] in
        guard let self = self else {
          result(nil)
          return
        }
        self.marcoHandleWindowMethodCall(call, result: result)
      }
    }
  }

  func marcoRegisterWakelockChannel(binaryMessenger: FlutterBinaryMessenger) {
    let wakelockChannel = FlutterMethodChannel(
      name: "marco_movie/wakelock",
      binaryMessenger: binaryMessenger
    )
    wakelockChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "setEnabled", let enabled = call.arguments as? Bool {
        Task { @MainActor [weak self] in
          guard let self = self else {
            result(nil)
            return
          }
          if enabled {
            if self.playbackActivity == nil {
              self.playbackActivity = ProcessInfo.processInfo.beginActivity(
                options: .idleDisplaySleepDisabled,
                reason: "Marco Movie Video Playback"
              )
            }
          } else if let token = self.playbackActivity {
            ProcessInfo.processInfo.endActivity(token)
            self.playbackActivity = nil
          }
          result(nil)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func marcoHandleWindowMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getWindowBoundsState":
      var payload: [String: Any] = [
        "restoredFromSaved": self.marcoRestoredFromSaved,
        "isFullScreen": self.styleMask.contains(.fullScreen) || self.marcoInFullscreenTransition,
        "isMiniaturized": self.isMiniaturized || self.marcoIsMiniaturizing,
        "minWidth": Double(self.minSize.width),
        "minHeight": Double(self.minSize.height),
        "currentFrame": Self.marcoEncodeFrame(self.frame),
      ]
      if let saved = Self.marcoLoadSavedFrame() ?? (self.marcoRestoredFromSaved ? self.marcoLastNormalFrame : nil) {
        payload["savedFrame"] = Self.marcoEncodeFrame(saved)
      }
      result(payload)

    case "getDisplayRefreshInfo":
      result(self.marcoBuildDisplayRefreshInfo())

    case "saveNormalBounds":
      self.marcoPersistNormalFrame(forceSynchronize: true)
      result(true)

    case "applyNormalBounds":
      guard !self.styleMask.contains(.fullScreen),
            !self.isMiniaturized,
            let dict = call.arguments as? [String: Any],
            let requested = Self.marcoDecodeFrame(dict) else {
        result(false)
        return
      }
      let screens = NSScreen.screens
      let visibleFrames = screens.map { $0.visibleFrame }
      let primary = screens.first?.visibleFrame
        ?? NSScreen.main?.visibleFrame
        ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
      let resolved = Self.marcoResolveFrame(
        saved: requested,
        visibleFrames: visibleFrames,
        primaryVisibleFrame: primary
      )
      self.setFrame(resolved, display: true)
      self.marcoEnsureWindowChromeVisible()
      self.marcoRestoredFromSaved = true
      self.marcoLastNormalFrame = resolved
      UserDefaults.standard.set(Self.marcoEncodeFrame(resolved), forKey: Self.marcoWindowFrameDefaultsKey)
      UserDefaults.standard.synchronize()
      result(true)

    case "setAppearance":
      let mode = (call.arguments as? String)?.lowercased() ?? "system"
      switch mode {
      case "light":
        NSApp.appearance = NSAppearance(named: .aqua)
      case "dark":
        NSApp.appearance = NSAppearance(named: .darkAqua)
      default:
        NSApp.appearance = nil
      }
      self.marcoApplyThemeMode(mode)
      result(nil)

    case "revealInFinder":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            !path.isEmpty,
            FileManager.default.fileExists(atPath: path) else {
        result(false)
        return
      }
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
      result(true)

    case "pickLocalFile":
      let args = call.arguments as? [String: Any]
      let maxBytes = (args?["maxBytes"] as? NSNumber)?.intValue ?? (16 * 1024 * 1024)
      let panel = NSOpenPanel()
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.canCreateDirectories = false
      panel.resolvesAliases = true
      if let title = args?["title"] as? String, !title.isEmpty {
        panel.message = title
      }
      NSApp.activate()
      let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK, let url = panel.url else {
          result(nil)
          return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
          if accessed {
            url.stopAccessingSecurityScopedResource()
          }
        }
        do {
          let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
          if let size = (attrs[.size] as? NSNumber)?.intValue, size > maxBytes {
            let maxMb = max(1, (maxBytes + 1024 * 1024 - 1) / (1024 * 1024))
            result(["error": "文件超过 \(maxMb) MB"])
            return
          }
          let data = try Data(contentsOf: url)
          if data.count > maxBytes {
            let maxMb = max(1, (maxBytes + 1024 * 1024 - 1) / (1024 * 1024))
            result(["error": "文件超过 \(maxMb) MB"])
            return
          }
          result([
            "name": url.lastPathComponent,
            "path": url.path,
            "bytes": FlutterStandardTypedData(bytes: data),
          ])
        } catch {
          result(["error": error.localizedDescription])
        }
      }
      if self.isVisible {
        panel.beginSheetModal(for: self, completionHandler: handleSelection)
      } else {
        handleSelection(panel.runModal())
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
