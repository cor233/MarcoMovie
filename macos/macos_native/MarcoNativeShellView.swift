// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import Metal
import QuartzCore
import SwiftUI

// MARK: - Metal / RenderBox Capability Guard (Paravirtualized Intel VM Safety)

enum MarcoMetalCapabilities {
  /// Returns `true` only when the default Metal device exposes a real hardware GPU
  /// architecture capable of SwiftUI RenderBox offscreen rendering (`.drawingGroup()`,
  /// `Canvas`, `RadialGradient`). Paravirtualized macOS 15 Intel VMs expose
  /// `Apple Paravirtual device` with `supportsFamily(.mac2) == false` and
  /// `architecture.name == "Unknown"`, which aborts in `+[MTLLoader sliceIDForDevice:...]`
  /// when RenderBox loads its precompiled Metal binary archive.
  static let supportsRenderBoxMetal: Bool = {
    guard let device = MTLCreateSystemDefaultDevice() else { return false }
    let loweredName = device.name.lowercased()
    if loweredName.contains("paravirt") || loweredName.contains("software") {
      return false
    }
    if !device.supportsFamily(.mac2) {
      return false
    }
    let archName = device.architecture.name.trimmingCharacters(in: .whitespacesAndNewlines)
    if archName.isEmpty || archName.caseInsensitiveCompare("unknown") == .orderedSame {
      return false
    }
    return true
  }()
}

extension View {
  /// Applies `.drawingGroup()` on hardware Metal GPUs while safely falling back to
  /// CoreAnimation compositing on paravirtualized/headless GPUs.
  @MainActor
  @ViewBuilder
  func marcoSafeDrawingGroup() -> some View {
    if MarcoMetalCapabilities.supportsRenderBoxMetal {
      self.drawingGroup()
    } else {
      self
    }
  }
}

@MainActor
struct MarcoSafeRadialGradient: View {
  let gradient: Gradient
  let center: UnitPoint
  let startRadius: CGFloat
  let endRadius: CGFloat

  init(
    gradient: Gradient,
    center: UnitPoint,
    startRadius: CGFloat,
    endRadius: CGFloat
  ) {
    self.gradient = gradient
    self.center = center
    self.startRadius = startRadius
    self.endRadius = endRadius
  }

  init(
    colors: [Color],
    center: UnitPoint,
    startRadius: CGFloat,
    endRadius: CGFloat
  ) {
    self.gradient = Gradient(colors: colors)
    self.center = center
    self.startRadius = startRadius
    self.endRadius = endRadius
  }

  var body: some View {
    if MarcoMetalCapabilities.supportsRenderBoxMetal {
      RadialGradient(
        gradient: gradient,
        center: center,
        startRadius: startRadius,
        endRadius: endRadius
      )
    } else {
      LinearGradient(
        gradient: gradient,
        startPoint: center,
        endPoint: UnitPoint(
          x: center.x >= 0.5 ? 0.0 : 1.0,
          y: center.y >= 0.5 ? 0.0 : 1.0
        )
      )
    }
  }
}

// MARK: - Spatial Cinema Design Tokens & Window Drag Helper

enum MarcoCinemaMetrics {
  static let topBarHeight: CGFloat = 104
  static let topBarClearance: CGFloat = 114
  static let windowedTrafficLightStripHeight: CGFloat = 38
  static let horizontalGutter: CGFloat = 36
  static let posterCornerRadius: CGFloat = 14
}

@MainActor
final class MarcoWindowTopInsetObserver: ObservableObject {
  @Published private(set) var isFullScreen: Bool = false
  @Published private(set) var screenSafeAreaTop: CGFloat = 0

  private weak var observedWindow: NSWindow?
  private var observers: [NSObjectProtocol] = []

  init() {
    refreshMetrics(using: NSApp.mainWindow ?? NSApp.keyWindow)
  }

  var topBarTopPadding: CGFloat {
    if isFullScreen {
      return max(screenSafeAreaTop + 12, 26)
    }
    return MarcoCinemaMetrics.windowedTrafficLightStripHeight
  }

  var topBarLeadingPadding: CGFloat {
    MarcoCinemaMetrics.horizontalGutter
  }

  var topBarTrailingPadding: CGFloat {
    28
  }

  var topScrimHeight: CGFloat {
    max(136, topBarTopPadding + 92)
  }

  var dragRegionHeight: CGFloat {
    max(MarcoCinemaMetrics.topBarHeight, topBarTopPadding + 62)
  }

  func attach(to window: NSWindow?) {
    let targetWindow = window ?? observedWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
    if observedWindow === targetWindow && !observers.isEmpty {
      refreshMetrics(using: targetWindow)
      return
    }
    detach()
    observedWindow = targetWindow
    refreshMetrics(using: targetWindow)

    let center = NotificationCenter.default

    let screenParamsToken = center.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.refreshMetrics()
        }
      } else {
        Task { @MainActor [weak self] in
          self?.refreshMetrics()
        }
      }
    }
    observers.append(screenParamsToken)

    let windowNotifications: [Notification.Name] = [
      NSWindow.didChangeScreenNotification,
      NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
    ]
    for name in windowNotifications {
      let token = center.addObserver(
        forName: name,
        object: targetWindow,
        queue: nil
      ) { [weak self] _ in
        if Thread.isMainThread {
          MainActor.assumeIsolated {
            self?.refreshMetrics()
          }
        } else {
          Task { @MainActor [weak self] in
            self?.refreshMetrics()
          }
        }
      }
      observers.append(token)
    }
  }

  func detach() {
    guard !observers.isEmpty else { return }
    let center = NotificationCenter.default
    for token in observers {
      center.removeObserver(token)
    }
    observers.removeAll()
  }

  func refreshMetrics(using explicitWindow: NSWindow? = nil) {
    let win = explicitWindow ?? observedWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
    if let win = win, observedWindow == nil {
      observedWindow = win
    }
    let nextFullScreen = win?.styleMask.contains(.fullScreen) ?? false
    let activeScreen = win?.screen ?? NSScreen.main
    let nextSafeTop: CGFloat
    if #available(macOS 12.0, *), let screen = activeScreen {
      nextSafeTop = max(0, screen.safeAreaInsets.top)
    } else {
      nextSafeTop = 0
    }

    if isFullScreen != nextFullScreen {
      isFullScreen = nextFullScreen
    }
    if abs(screenSafeAreaTop - nextSafeTop) > 0.5 {
      screenSafeAreaTop = nextSafeTop
    }
  }
}

private final class MarcoMovableHostNSView: NSView {
  override var mouseDownCanMoveWindow: Bool { true }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 {
      window?.performZoom(nil)
      return
    }
    window?.performDrag(with: event)
  }
}

@MainActor
struct MarcoWindowDragRegion: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    let view = MarcoMovableHostNSView()
    view.wantsLayer = false
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Root Native macOS Spatial Cinema Shell (Sidebar-Less, Full-Bleed)

@MainActor
struct MarcoNativeRootView: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  @State private var lastSpaceSection: MarcoSidebarSection = .favorites
  @State private var mountedTabs: Set<MarcoPrimaryTopTab> = [.discover]

  private var activePrimaryTab: MarcoPrimaryTopTab {
    switch store.selectedSection {
    case .discover: return .discover
    case .categories: return .categories
    case .live: return .live
    case .search: return .search
    case .favorites, .history, .downloads, .netdisk: return .space
    }
  }

  private var isImmersiveStageActive: Bool {
    if store.presentedDetailTarget != nil { return true }
    if store.selectedSection == .discover && !store.sites.isEmpty && store.settings.showHeroBanner {
      return true
    }
    return false
  }

  var body: some View {
    let showSplash = !store.isBootstrapped && store.isLoadingBootstrap && store.sites.isEmpty
    let isShowingDetail = store.presentedDetailTarget != nil

    ZStack(alignment: .top) {
      MarcoCinemaCanvasBackground()
        .ignoresSafeArea()

      ZStack {
        if showSplash {
          MarcoBrandSplashHeader(
            subtitle: "正在启动纯原生 macOS 空间影院引擎…",
            showSpinner: true
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          mountedPrimaryTabsLayer(isHiddenByDetail: isShowingDetail)
        }

        if let detailTarget = store.presentedDetailTarget {
          MarcoDetailView(store: store, target: detailTarget)
            .id(detailTarget.id)
            .zIndex(20)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .ignoresSafeArea(.container, edges: .top)

      if store.activePlaybackRequest == nil {
        MarcoCinemaTopBar(
          store: store,
          overImmersiveHero: isImmersiveStageActive,
          lastSpaceSection: $lastSpaceSection
        )
        .zIndex(50)
      }

      if let playReq = store.activePlaybackRequest {
        MarcoNativePlayerView(store: store, request: playReq)
          .id(playReq.id)
          .zIndex(120)
          .ignoresSafeArea()
      }

      toastOverlayLayer
        .zIndex(220)
        .allowsHitTesting(false)

      hiddenKeyboardShortcutButtons
    }
    .modifier(MarcoRootSheetsModifier(store: store))
    .onChange(of: store.selectedSection) { _, next in
      mountedTabs.insert(primaryTab(for: next))
      if MarcoSidebarSection.librarySections.contains(next) {
        lastSpaceSection = next
      }
    }
    .onAppear {
      mountedTabs.insert(activePrimaryTab)
      MarcoScrollActivityMonitor.shared.startIfNeeded()
    }
    .task {
      if !store.isBootstrapped {
        await store.bootstrap()
      }
    }
  }

  private func primaryTab(for section: MarcoSidebarSection) -> MarcoPrimaryTopTab {
    switch section {
    case .discover: return .discover
    case .categories: return .categories
    case .live: return .live
    case .search: return .search
    case .favorites, .history, .downloads, .netdisk: return .space
    }
  }

  @ViewBuilder
  private func mountedPrimaryTabsLayer(isHiddenByDetail: Bool) -> some View {
    let active = activePrimaryTab
    ZStack {
      if mountedTabs.contains(.discover) || active == .discover {
        let isActive = !isHiddenByDetail && active == .discover
        MarcoDiscoverView(store: store)
          .opacity(isActive ? 1 : 0)
          .allowsHitTesting(isActive)
          .accessibilityHidden(!isActive)
          .zIndex(isActive ? 2 : 0)
      }

      if mountedTabs.contains(.categories) || active == .categories {
        let isActive = !isHiddenByDetail && active == .categories
        MarcoCategoriesView(store: store)
          .opacity(isActive ? 1 : 0)
          .allowsHitTesting(isActive)
          .accessibilityHidden(!isActive)
          .zIndex(isActive ? 2 : 0)
      }

      if mountedTabs.contains(.live) || active == .live {
        let isActive = !isHiddenByDetail && active == .live
        MarcoLiveView(store: store)
          .opacity(isActive ? 1 : 0)
          .allowsHitTesting(isActive)
          .accessibilityHidden(!isActive)
          .zIndex(isActive ? 2 : 0)
      }

      if mountedTabs.contains(.search) || active == .search {
        let isActive = !isHiddenByDetail && active == .search
        MarcoSearchView(store: store)
          .opacity(isActive ? 1 : 0)
          .allowsHitTesting(isActive)
          .accessibilityHidden(!isActive)
          .zIndex(isActive ? 2 : 0)
      }

      if mountedTabs.contains(.space) || active == .space {
        let isActive = !isHiddenByDetail && active == .space
        MarcoSpaceHubContainerView(store: store)
          .opacity(isActive ? 1 : 0)
          .allowsHitTesting(isActive)
          .accessibilityHidden(!isActive)
          .zIndex(isActive ? 2 : 0)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var toastOverlayLayer: some View {
    VStack {
      Spacer()
      if let toast = store.toastMessage {
        MarcoToastCapsuleView(message: toast, isError: store.toastIsError)
          .padding(.bottom, 28)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(.easeInOut(duration: 0.20), value: store.toastMessage)
  }

  private var hiddenKeyboardShortcutButtons: some View {
    HStack(spacing: 0) {
      ForEach(MarcoSidebarSection.allCases) { section in
        Button("") {
          store.presentedDetailTarget = nil
          store.selectedSection = section
        }
        .keyboardShortcut(section.shortcutKey, modifiers: [.command])
      }
      if store.presentedDetailTarget != nil && store.activePlaybackRequest == nil {
        Button("") {
          store.presentedDetailTarget = nil
        }
        .keyboardShortcut("[", modifiers: [.command])
      }
    }
    .frame(width: 0, height: 0)
    .opacity(0)
    .allowsHitTesting(false)
  }
}

// MARK: - Poster-Adaptive Ambient Cinema Canvas Background (Decoupled 3-Orb Sticky Glow)

@MainActor
struct MarcoCinemaCanvasBackground: View {
  var ambientColor: Color? = nil
  @ObservedObject private var ambientStore = MarcoAmbientBackdropStore.shared
  @Environment(\.colorScheme) private var colorScheme

  private var primaryColor: Color {
    ambientColor ?? ambientStore.ambientGlowColor
  }

  private var secondaryColor: Color {
    ambientStore.secondaryGlowColor
  }

  private var highlightColor: Color {
    ambientStore.highlightGlowColor
  }

  var body: some View {
    ZStack {
      baseBackdropLayer
      ambientOrbsLayer
      ambientAtmosphereWash
    }
    .animation(.easeInOut(duration: 0.38), value: ambientStore.ambientGlowColor)
    .animation(.easeInOut(duration: 0.38), value: ambientStore.secondaryGlowColor)
    .animation(.easeInOut(duration: 0.38), value: ambientStore.highlightGlowColor)
  }

  @ViewBuilder
  private var baseBackdropLayer: some View {
    if colorScheme == .dark {
      LinearGradient(
        colors: [
          Color(red: 0.032, green: 0.037, blue: 0.056),
          Color(red: 0.044, green: 0.050, blue: 0.074),
          Color(red: 0.026, green: 0.030, blue: 0.046),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    } else {
      LinearGradient(
        colors: [
          Color(red: 0.954, green: 0.962, blue: 0.980),
          Color(red: 0.922, green: 0.934, blue: 0.962),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
  }

  private func gaussianOrbGradient(color: Color, peak: Double) -> Gradient {
    Gradient(stops: [
      .init(color: color.opacity(peak), location: 0.0),
      .init(color: color.opacity(peak * 0.72), location: 0.28),
      .init(color: color.opacity(peak * 0.30), location: 0.56),
      .init(color: color.opacity(peak * 0.08), location: 0.80),
      .init(color: .clear, location: 1.0),
    ])
  }

  private var ambientOrbsLayer: some View {
    let isDark = colorScheme == .dark
    let primaryPeak: Double = isDark ? 0.50 : 0.30
    let secondaryPeak: Double = isDark ? 0.42 : 0.26
    let highlightPeak: Double = isDark ? 0.38 : 0.24

    return ZStack {
      // Orb 1: Primary vibrant cinema crown (5-stop Gaussian feather, zero full-window live blur)
      MarcoSafeRadialGradient(
        gradient: gaussianOrbGradient(color: primaryColor, peak: primaryPeak),
        center: UnitPoint(x: 0.36, y: 0.12),
        startRadius: 12,
        endRadius: 860
      )

      // Orb 2: Secondary shifted-hue cinema depth
      MarcoSafeRadialGradient(
        gradient: gaussianOrbGradient(color: secondaryColor, peak: secondaryPeak),
        center: UnitPoint(x: 0.84, y: 0.66),
        startRadius: 14,
        endRadius: 780
      )

      // Orb 3: Complementary warm/cool rim wash
      MarcoSafeRadialGradient(
        gradient: gaussianOrbGradient(color: highlightColor, peak: highlightPeak),
        center: UnitPoint(x: 0.14, y: 0.78),
        startRadius: 12,
        endRadius: 720
      )
    }
    .marcoSafeDrawingGroup()
    .allowsHitTesting(false)
  }

  private var ambientAtmosphereWash: some View {
    let isDark = colorScheme == .dark
    return LinearGradient(
      colors: [
        primaryColor.opacity(isDark ? 0.14 : 0.09),
        Color.clear,
        secondaryColor.opacity(isDark ? 0.12 : 0.07),
      ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
    .allowsHitTesting(false)
  }
}

// MARK: - Floating Spatial Glass Top Bar (True Centered Pill Dock + Immersive Official Brand Logo)

private enum MarcoPrimaryTopTab: String, CaseIterable, Identifiable {
  case discover
  case categories
  case live
  case search
  case space

  var id: String { rawValue }

  var title: String {
    switch self {
    case .discover: return "探索"
    case .categories: return "片库"
    case .live: return "直播"
    case .search: return "搜索"
    case .space: return "空间"
    }
  }

  var symbol: String {
    switch self {
    case .discover: return "sparkles.tv"
    case .categories: return "square.grid.2x2"
    case .live: return "dot.radiowaves.left.and.right"
    case .search: return "magnifyingglass"
    case .space: return "rectangle.stack"
    }
  }
}

@MainActor
struct MarcoCinemaTopBar: View {
  @ObservedObject var store: MarcoAppStore
  let overImmersiveHero: Bool
  @Binding var lastSpaceSection: MarcoSidebarSection

  @StateObject private var topInsetObserver = MarcoWindowTopInsetObserver()
  @Environment(\.colorScheme) private var colorScheme
  @Namespace private var topTabNamespace
  @State private var logoTapCount = 0
  @State private var lastLogoTapDate: Date = .distantPast
  @State private var backHovered = false
  @State private var showSitePopover = false
  @State private var showDepotPopover = false
  @State private var showQuickAddPopover = false

  private var activeTopTab: MarcoPrimaryTopTab {
    switch store.selectedSection {
    case .discover: return .discover
    case .categories: return .categories
    case .live: return .live
    case .search: return .search
    case .favorites, .history, .downloads, .netdisk: return .space
    }
  }

  private var activeDownloadCount: Int {
    store.downloads.filter { $0.isActive }.count
  }

  private var isAnyNetdiskLoggedIn: Bool {
    store.netdiskStatus.contains(where: \.loggedIn)
  }

  private var useLightInk: Bool {
    overImmersiveHero || colorScheme == .dark
  }

  var body: some View {
    ZStack(alignment: .top) {
      // Seamless progressive atmospheric scrim covering traffic-light/notch zone and lowered top bar
      LinearGradient(
        colors: topScrimColors,
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: topInsetObserver.topScrimHeight)
      .allowsHitTesting(false)

      MarcoWindowDragRegion()
        .frame(height: topInsetObserver.dragRegionHeight)

      // ZStack pins centerNavigationPillDock to exact mathematical window center
      ZStack {
        HStack(spacing: 12) {
          leadingCluster
          Spacer(minLength: 12)
          trailingControlCluster
        }

        centerNavigationPillDock
      }
      .padding(.leading, topInsetObserver.topBarLeadingPadding)
      .padding(.trailing, topInsetObserver.topBarTrailingPadding)
      .padding(.top, topInsetObserver.topBarTopPadding)
      .padding(.bottom, 12)
    }
    .ignoresSafeArea(.container, edges: .top)
    .onAppear {
      topInsetObserver.attach(to: store.mainWindow)
    }
    .task {
      topInsetObserver.attach(to: store.mainWindow)
    }
    .onDisappear {
      topInsetObserver.detach()
    }
  }

  private var topScrimColors: [Color] {
    if overImmersiveHero {
      return [
        Color.black.opacity(0.66),
        Color.black.opacity(0.36),
        Color.black.opacity(0.12),
        Color.clear,
      ]
    }
    if colorScheme == .dark {
      return [
        Color(red: 0.035, green: 0.040, blue: 0.060).opacity(0.92),
        Color(red: 0.035, green: 0.040, blue: 0.060).opacity(0.64),
        Color(red: 0.035, green: 0.040, blue: 0.060).opacity(0.22),
        Color.clear,
      ]
    }
    return [
      Color.white.opacity(0.90),
      Color.white.opacity(0.62),
      Color.white.opacity(0.22),
      Color.clear,
    ]
  }

  private var leadingCluster: some View {
    HStack(spacing: 12) {
      if store.presentedDetailTarget != nil {
        Button {
          store.presentedDetailTarget = nil
        } label: {
          HStack(spacing: 5.5) {
            Image(systemName: "chevron.left")
              .font(.system(size: 12.5, weight: .bold))
            Text("返回")
              .font(.system(size: 13.5, weight: .semibold))
          }
          .foregroundStyle(useLightInk ? Color.white : Color.primary)
          .padding(.horizontal, 14)
          .frame(height: 36)
          .background(.ultraThinMaterial, in: Capsule())
          .overlay(
            Capsule()
              .strokeBorder(
                Color.white.opacity(backHovered ? 0.36 : 0.16),
                lineWidth: 0.85
              )
          )
          .scaleEffect(backHovered ? 1.03 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { backHovered = $0 }
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: backHovered)
        .help("返回上一页 (⌘[)")
      }

      // Immersive non-button official brand mark + full "Marco Movie" typography
      // ONLY triggers Privacy Space on 5 rapid taps — no button capsule or click navigation
      MarcoImmersiveBrandWordmark(useLightInk: useLightInk, overHero: overImmersiveHero)
        .contentShape(Rectangle())
        .onTapGesture {
          handleSecretBrandTap()
        }

      if store.privacyStatus.unlocked {
        Button {
          Task { await store.lockPrivacySpace() }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "lock.open.fill")
              .font(.system(size: 11, weight: .semibold))
            Text("隐私空间 · 锁定")
              .font(.system(size: 11.5, weight: .semibold))
          }
          .foregroundStyle(Color(red: 0.86, green: 0.72, blue: 1.0))
          .padding(.horizontal, 12)
          .frame(height: 32)
          .background(Color.purple.opacity(0.24), in: Capsule())
          .overlay(
            Capsule()
              .strokeBorder(Color.purple.opacity(0.55), lineWidth: 0.9)
          )
        }
        .buttonStyle(.plain)
        .help("立即锁定并退出隐私空间")
      }
    }
  }

  private var centerNavigationPillDock: some View {
    HStack(spacing: 3) {
      ForEach(MarcoPrimaryTopTab.allCases) { tab in
        let isSelected = (activeTopTab == tab && store.presentedDetailTarget == nil)
        Button {
          selectTopTab(tab)
        } label: {
          HStack(spacing: 6.5) {
            Image(systemName: tab.symbol)
              .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
            Text(tab.title)
              .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
            if tab == .space && activeDownloadCount > 0 {
              Text("\(activeDownloadCount)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color.cyan.opacity(0.88), in: Capsule())
            }
          }
          .foregroundStyle(tabLabelColor(isSelected: isSelected))
          .padding(.horizontal, 16)
          .frame(height: 34)
          .background {
            if isSelected {
              Capsule()
                .fill(
                  useLightInk
                    ? Color.white.opacity(0.24)
                    : Color.black.opacity(0.11)
                )
                .overlay(
                  Capsule()
                    .strokeBorder(Color.white.opacity(0.34), lineWidth: 0.85)
                )
                .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
                .matchedGeometryEffect(id: "marcoActiveTopPill", in: topTabNamespace)
            }
          }
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(5)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(
      Capsule()
        .strokeBorder(
          LinearGradient(
            colors: [
              Color.white.opacity(0.26),
              Color.white.opacity(0.09),
            ],
            startPoint: .top,
            endPoint: .bottom
          ),
          lineWidth: 0.9
        )
    )
    .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: activeTopTab)
    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: store.presentedDetailTarget != nil)
  }

  private func tabLabelColor(isSelected: Bool) -> Color {
    if useLightInk {
      return isSelected ? .white : Color.white.opacity(0.68)
    }
    return isSelected ? .primary : Color.secondary.opacity(0.84)
  }

  private func selectTopTab(_ tab: MarcoPrimaryTopTab) {
    store.presentedDetailTarget = nil
    switch tab {
    case .discover:
      store.selectedSection = .discover
    case .categories:
      store.selectedSection = .categories
    case .live:
      store.selectedSection = .live
    case .search:
      store.selectedSection = .search
    case .space:
      store.selectedSection = MarcoSidebarSection.librarySections.contains(lastSpaceSection)
        ? lastSpaceSection
        : .favorites
    }
  }

  private var trailingControlCluster: some View {
    HStack(spacing: 8) {
      if !store.depots.isEmpty {
        depotPopoverButton
      }

      sitePopoverButton

      MarcoTopBarIconOrb(
        symbol: isAnyNetdiskLoggedIn ? "icloud.fill" : "icloud",
        badgeColor: isAnyNetdiskLoggedIn ? .green : nil,
        brightForeground: useLightInk,
        tooltip: "4K 网盘授权中心"
      ) {
        store.openNetdiskCenter()
      }

      Button {
        showQuickAddPopover.toggle()
      } label: {
        MarcoTopBarIconOrbLabel(
          symbol: "plus",
          badgeColor: nil,
          brightForeground: useLightInk,
          isHovered: showQuickAddPopover
        )
      }
      .buttonStyle(.plain)
      .help("添加片源 / 多仓 / Emby")
      .popover(isPresented: $showQuickAddPopover, arrowEdge: .bottom) {
        MarcoQuickAddPopover(store: store) {
          showQuickAddPopover = false
        }
      }

      MarcoTopBarIconOrb(
        symbol: "arrow.clockwise",
        badgeColor: nil,
        brightForeground: useLightInk,
        tooltip: "刷新当前视图 (⌘R)"
      ) {
        MarcoMenuActionTarget.shared.refreshCurrentPage(nil)
      }

      MarcoTopBarIconOrb(
        symbol: "gearshape",
        badgeColor: nil,
        brightForeground: useLightInk,
        tooltip: "偏好设置 (⌘,)"
      ) {
        MarcoPreferencesWindowController.shared.show(store: store, pane: .general)
      }
    }
  }

  private var depotPopoverButton: some View {
    Button {
      showDepotPopover.toggle()
    } label: {
      HStack(spacing: 6) {
        if store.isSwitchingDepot {
          ProgressView()
            .controlSize(.mini)
            .scaleEffect(0.75)
        } else {
          Image(systemName: "shippingbox.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.cyan.opacity(0.90))
        }
        Text("多仓")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(useLightInk ? Color.white.opacity(0.84) : Color.primary.opacity(0.86))
          .lineLimit(1)
          .fixedSize()
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(useLightInk ? Color.white.opacity(0.48) : Color.secondary.opacity(0.76))
      }
      .padding(.horizontal, 12)
      .frame(height: 35)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(
        Capsule()
          .strokeBorder(
            Color.white.opacity(showDepotPopover ? 0.32 : 0.11),
            lineWidth: 0.8
          )
      )
    }
    .buttonStyle(.plain)
    .disabled(store.isSwitchingDepot)
    .help(store.activeDepotName.isEmpty ? "多仓 · 切换子仓库或合并线路" : "多仓 · 当前：\(store.activeDepotName)")
    .popover(isPresented: $showDepotPopover, arrowEdge: .bottom) {
      MarcoDepotPickerPopover(store: store) {
        showDepotPopover = false
      }
    }
  }

  private var sitePopoverButton: some View {
    Button {
      showSitePopover.toggle()
    } label: {
      HStack(spacing: 6) {
        Circle()
          .fill(
            store.activeSite == nil
              ? Color.gray.opacity(0.6)
              : (store.activeSite?.supported == true ? Color.green : Color.orange)
          )
          .frame(width: 6.5, height: 6.5)
        Text("换源")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(useLightInk ? Color.white.opacity(0.84) : Color.primary.opacity(0.86))
          .lineLimit(1)
          .fixedSize()
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(useLightInk ? Color.white.opacity(0.48) : Color.secondary.opacity(0.76))
      }
      .padding(.horizontal, 12)
      .frame(height: 35)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(
        Capsule()
          .strokeBorder(
            Color.white.opacity(showSitePopover ? 0.32 : 0.11),
            lineWidth: 0.8
          )
      )
    }
    .buttonStyle(.plain)
    .help(store.activeSite.map { "换源 · 当前：\($0.name)" } ?? "换源 · 切换当前片源")
    .popover(isPresented: $showSitePopover, arrowEdge: .bottom) {
      MarcoSourcePickerPopover(store: store) {
        showSitePopover = false
      }
    }
  }

  private func handleSecretBrandTap() {
    let now = Date()
    if now.timeIntervalSince(lastLogoTapDate) > 1.8 {
      logoTapCount = 1
    } else {
      logoTapCount += 1
    }
    lastLogoTapDate = now
    if logoTapCount >= 5 {
      logoTapCount = 0
      if store.privacyStatus.unlocked {
        Task { await store.lockPrivacySpace() }
      } else {
        store.showPrivacyPinSheet = true
      }
    }
  }
}

// MARK: - Modern macOS Spatial Glass Source Switcher Popover

@MainActor
struct MarcoSourcePickerPopover: View {
  @ObservedObject var store: MarcoAppStore
  let onDismiss: () -> Void

  @AppStorage("marco_hide_unsupported_sources") private var hideUnsupportedSources = false
  @State private var query = ""
  @State private var filterTab = "all"

  private var unsupportedSiteCount: Int {
    store.sites.filter { !$0.supported }.count
  }

  private var filteredSites: [MarcoSite] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return store.sites.filter { site in
      if hideUnsupportedSources && !site.supported {
        return false
      }
      let matchesTab: Bool
      switch filterTab {
      case "ok":
        matchesTab = site.supported
      case "script":
        matchesTab = site.isPython || site.isDrpy || site.isCatPaw || site.type == 3
      case "emby":
        matchesTab = site.isEmby
      default:
        matchesTab = true
      }
      guard matchesTab else { return false }
      guard !q.isEmpty else { return true }
      return site.name.lowercased().contains(q)
        || site.group.lowercased().contains(q)
        || site.key.lowercased().contains(q)
    }
  }

  private var groupedSites: [(group: String, items: [MarcoSite])] {
    var order: [String] = []
    var dict: [String: [MarcoSite]] = [:]
    for site in filteredSites {
      let g = site.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "默认分组" : site.group
      if dict[g] == nil {
        order.append(g)
        dict[g] = []
      }
      dict[g]?.append(site)
    }
    return order.map { ($0, dict[$0] ?? []) }
  }

  private var headerSubtitle: String {
    let base = "共 \(store.sites.count) 条片源线路 · 当前：\(store.activeSite?.name ?? "未选择")"
    if hideUnsupportedSources && unsupportedSiteCount > 0 {
      return "\(base)（已隐藏 \(unsupportedSiteCount) 条受限源）"
    }
    return base
  }

  var body: some View {
    VStack(spacing: 0) {
      // Header + Search + Filter Pills
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text("切换浏览片源")
              .font(.system(size: 15, weight: .bold))
            Text(headerSubtitle)
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer()
          Button {
            onDismiss()
            store.showSiteConnectivitySheet = true
            if store.siteProbeStore.results.isEmpty
                && !store.siteProbeStore.isProbing
                && !store.sites.isEmpty {
              Task { await store.startSitesConnectivityProbe() }
            }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 10.5, weight: .semibold))
              Text("核验片源")
                .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.cyan)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.cyan.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.32), lineWidth: 0.7))
          }
          .buttonStyle(.plain)
          .disabled(store.sites.isEmpty)
          .help("并发核验全部片源联通性并一键清理失联源")

          Text("\(filteredSites.count) 项")
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }

        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
          TextField("搜索片源名称或分组…", text: $query)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
        )

        HStack(spacing: 6) {
          ForEach(
            [
              ("all", "全部"),
              ("ok", "正常可用"),
              ("script", "Py / 脚本"),
              ("emby", "Emby"),
            ],
            id: \.0
          ) { id, label in
            let selected = filterTab == id
            Button {
              withAnimation(.easeInOut(duration: 0.16)) {
                filterTab = id
              }
            } label: {
              Text(label)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.80))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                  selected ? Color.accentColor : Color.primary.opacity(0.07),
                  in: Capsule()
                )
            }
            .buttonStyle(.plain)
          }

          Spacer(minLength: 6)

          if unsupportedSiteCount > 0 || hideUnsupportedSources {
            Toggle("隐藏受限源", isOn: $hideUnsupportedSources)
              .toggleStyle(.switch)
              .controlSize(.mini)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(.secondary)
              .help("隐藏依赖 Android 原生组件（如 P2P .so）或当前平台受限的片源（共 \(unsupportedSiteCount) 条）")
          }
        }
      }
      .padding(16)

      Divider().opacity(0.5)

      if filteredSites.isEmpty {
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: "sparkle.magnifyingglass")
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(.secondary)
          Text(store.sites.isEmpty ? "尚未添加任何片源" : "未找到匹配的片源")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(.secondary)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView(.vertical, showsIndicators: true) {
          LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(groupedSites, id: \.group) { section in
              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                  Text(section.group)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.secondary)
                  Text("\(section.items.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 2)

                LazyVGrid(
                  columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                  ],
                  spacing: 8
                ) {
                  ForEach(section.items) { site in
                    MarcoSourcePickerTile(
                      site: site,
                      isSelected: site.key == store.selectedSiteKey
                    ) {
                      onDismiss()
                      Task { await store.selectSite(site.key) }
                    }
                  }
                }
              }
            }
          }
          .padding(14)
        }
      }

      Divider().opacity(0.5)

      HStack(spacing: 8) {
        Button {
          onDismiss()
          store.showSubscriptionManagerSheet = true
        } label: {
          Label("管理订阅", systemImage: "slider.horizontal.3")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)

        Button {
          onDismiss()
          store.showImportConfigSheet = true
        } label: {
          Label("导入源 / 多仓", systemImage: "plus.circle")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)

        Spacer()

        Button {
          onDismiss()
          store.showEmbyConnectSheet = true
        } label: {
          Label("连接 Emby", systemImage: "server.rack")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
    }
    .frame(width: 500, height: 520)
  }
}

@MainActor
private struct MarcoSourcePickerTile: View {
  let site: MarcoSite
  let isSelected: Bool
  let action: () -> Void

  @State private var isHovered = false

  private var unsupportedBadgeText: String {
    let reason = site.unsupportedReason.lowercased()
    if reason.contains("p2p") || reason.contains(".so") || reason.contains("android") || reason.contains("jni") {
      return "仅 Android"
    }
    if reason.contains("dex") || reason.contains("jar") {
      return "需网关"
    }
    return "受限"
  }

  private var kindTag: String? {
    if !site.supported { return unsupportedBadgeText }
    if site.isEmby { return "Emby" }
    if site.isPython { return "Py" }
    if site.isDrpy { return "DRPY" }
    if site.isCatPaw { return "CatPaw" }
    return nil
  }

  private var tileTooltip: String {
    if !site.supported {
      let reason = site.unsupportedReason.trimmingCharacters(in: .whitespacesAndNewlines)
      if !reason.isEmpty {
        return "\(site.name) · \(reason)"
      }
      return "\(site.name) · 当前片源依赖 Android 原生组件或暂不支持 macOS 运行"
    }
    let hint = site.playbackHint.trimmingCharacters(in: .whitespacesAndNewlines)
    if !hint.isEmpty {
      return "\(site.name) · \(hint)"
    }
    return site.name
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Circle()
          .fill(site.supported ? Color.green : Color.orange)
          .frame(width: 7, height: 7)

        Text(site.name)
          .font(.system(size: 13.5, weight: isSelected ? .bold : .medium))
          .foregroundStyle(
            isSelected
              ? Color.white
              : (site.supported ? Color.primary : Color.primary.opacity(0.76))
          )
          .lineLimit(1)

        Spacer(minLength: 4)

        if let tag = kindTag {
          HStack(spacing: 3) {
            if !site.supported {
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 8.5, weight: .bold))
            }
            Text(tag)
              .font(.system(size: 10, weight: .semibold))
          }
          .foregroundStyle(isSelected ? Color.white.opacity(0.92) : (site.supported ? Color.secondary : Color.orange))
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            isSelected
              ? Color.white.opacity(0.20)
              : (site.supported ? Color.primary.opacity(0.07) : Color.orange.opacity(0.14)),
            in: Capsule()
          )
        }

        if isSelected {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 40)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(
            isSelected
              ? Color.accentColor
              : Color.primary.opacity(isHovered ? 0.11 : 0.055)
          )
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(
            isSelected
              ? Color.white.opacity(0.28)
              : (site.supported ? Color.primary.opacity(isHovered ? 0.16 : 0.06) : Color.orange.opacity(isHovered ? 0.42 : 0.22)),
            lineWidth: 0.8
          )
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .help(tileTooltip)
  }
}

// MARK: - Modern macOS Spatial Glass Multi-Depot Picker Popover

@MainActor
struct MarcoDepotPickerPopover: View {
  @ObservedObject var store: MarcoAppStore
  let onDismiss: () -> Void

  @State private var query = ""

  private var filteredDepots: [MarcoDepot] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return store.depots }
    return store.depots.filter {
      $0.name.lowercased().contains(q) || $0.url.lowercased().contains(q)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 11) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("多仓子仓库切换")
              .font(.system(size: 15, weight: .bold))
            Text("共 \(store.depots.count) 个子仓 · 支持一键切换或批量合并")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }
          Spacer()
          Image(systemName: "shippingbox.fill")
            .font(.system(size: 16))
            .foregroundStyle(Color.cyan)
        }

        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
          TextField("搜索子仓库名称…", text: $query)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
      .padding(16)

      Divider().opacity(0.5)

      ScrollView(.vertical, showsIndicators: true) {
        LazyVGrid(
          columns: [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
          ],
          spacing: 8
        ) {
          ForEach(filteredDepots) { depot in
            let isCurrent = (!store.activeDepotUrl.isEmpty && depot.url == store.activeDepotUrl)
              || (store.activeDepotUrl.isEmpty && depot.name == store.activeDepotName)
            MarcoDepotPickerTile(depot: depot, isSelected: isCurrent) {
              onDismiss()
              Task { await store.switchDepot(depot) }
            }
          }
        }
        .padding(14)
      }

      Divider().opacity(0.5)

      HStack(spacing: 8) {
        Button {
          onDismiss()
          store.openMultiDepotManager(subscriptionId: nil)
        } label: {
          Label("批量合并多个子仓…", systemImage: "square.stack.3d.up")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.accentColor.opacity(0.16), in: Capsule())
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)

        Spacer()

        Button {
          onDismiss()
          store.showSubscriptionManagerSheet = true
        } label: {
          Label("管理订阅", systemImage: "slider.horizontal.3")
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
    }
    .frame(width: 460, height: 460)
  }
}

@MainActor
private struct MarcoDepotPickerTile: View {
  let depot: MarcoDepot
  let isSelected: Bool
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "shippingbox")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isSelected ? Color.white : Color.cyan)
        Text(depot.name)
          .font(.system(size: 13.5, weight: isSelected ? .bold : .medium))
          .foregroundStyle(isSelected ? Color.white : Color.primary)
          .lineLimit(1)
        Spacer(minLength: 2)
      }
      .padding(.horizontal, 12)
      .frame(height: 40)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(isSelected ? Color.accentColor : Color.primary.opacity(isHovered ? 0.11 : 0.055))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(
            isSelected ? Color.white.opacity(0.28) : Color.primary.opacity(isHovered ? 0.16 : 0.06),
            lineWidth: 0.8
          )
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

// MARK: - Modern macOS Quick Add Action Popover

@MainActor
struct MarcoQuickAddPopover: View {
  @ObservedObject var store: MarcoAppStore
  let onDismiss: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("添加与配置")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.bottom, 2)

      MarcoQuickAddActionRow(
        symbol: "link.badge.plus",
        tint: .cyan,
        title: "导入片源 / 多仓 / .py 脚本",
        subtitle: "支持 JSON、多仓 dc、DRPY、Python、T4 与本地备份"
      ) {
        onDismiss()
        store.showImportConfigSheet = true
      }

      MarcoQuickAddActionRow(
        symbol: "server.rack",
        tint: .green,
        title: "连接 Emby 媒体服务器",
        subtitle: "支持 HTTP/HTTPS 4K DirectPlay 与进度同步"
      ) {
        onDismiss()
        store.showEmbyConnectSheet = true
      }

      MarcoQuickAddActionRow(
        symbol: "externaldrive.badge.icloud",
        tint: .blue,
        title: "4K 网盘中心与一键 Cookie 同步",
        subtitle: "支持夸克、UC、百度、阿里、115、迅雷、光鸭、天翼等"
      ) {
        onDismiss()
        store.openNetdiskCenter()
      }

      if !store.depots.isEmpty {
        MarcoQuickAddActionRow(
          symbol: "square.stack.3d.up",
          tint: .purple,
          title: "合并多个多仓线路",
          subtitle: "从已有多仓中勾选多个子仓合并分组"
        ) {
          onDismiss()
          store.openMultiDepotManager(subscriptionId: nil)
        }
      }
    }
    .padding(14)
    .frame(width: 316)
  }
}

@MainActor
private struct MarcoQuickAddActionRow: View {
  let symbol: String
  let tint: Color
  let title: String
  let subtitle: String
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: 36, height: 36)
          Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.primary)
          Text(subtitle)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.right")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(Color.primary.opacity(isHovered ? 0.09 : 0.04))
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

// MARK: - Top Bar Glass Orbs & Official Immersive Brand Wordmark

@MainActor
private struct MarcoTopBarIconOrbLabel: View {
  let symbol: String
  let badgeColor: Color?
  let brightForeground: Bool
  var isHovered: Bool = false

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Image(systemName: symbol)
        .font(.system(size: 13.5, weight: .semibold))
        .foregroundStyle(brightForeground ? Color.white.opacity(isHovered ? 0.96 : 0.82) : Color.primary.opacity(isHovered ? 0.96 : 0.82))
        .frame(width: 35, height: 35)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(
          Circle()
            .strokeBorder(
              Color.white.opacity(isHovered ? 0.32 : 0.11),
              lineWidth: 0.8
            )
        )
        .scaleEffect(isHovered ? 1.05 : 1.0)

      if let badge = badgeColor {
        Circle()
          .fill(badge)
          .frame(width: 7.5, height: 7.5)
          .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1))
          .offset(x: -2, y: 2)
      }
    }
  }
}

@MainActor
private struct MarcoTopBarIconOrb: View {
  let symbol: String
  let badgeColor: Color?
  let brightForeground: Bool
  let tooltip: String
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      MarcoTopBarIconOrbLabel(
        symbol: symbol,
        badgeColor: badgeColor,
        brightForeground: brightForeground,
        isHovered: isHovered
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isHovered)
    .help(tooltip)
  }
}

// MARK: - Official Brand Visual Pack Loader (Static Cached 1:1 PNG Lockups & Transparent Mark)

@MainActor
enum MarcoBrandAssetLoader {
  private static var imageCache: [String: NSImage] = [:]
  private static var missedNames: Set<String> = []

  static func horizontalWordmark(useLightInk: Bool) -> NSImage? {
    loadBrandPNG(named: useLightInk ? "brand-horizontal-dark" : "brand-horizontal-light")
  }

  static func logoMark() -> NSImage? {
    loadBrandPNG(named: "logo_mark")
  }

  private static func loadBrandPNG(named name: String) -> NSImage? {
    if let cached = imageCache[name] {
      return cached
    }
    if missedNames.contains(name) {
      return nil
    }

    let appFrameworkBundle = Bundle(identifier: "io.flutter.flutter.app")
    let candidates: [URL?] = [
      Bundle.main.privateFrameworksURL?.appendingPathComponent("App.framework/Resources/flutter_assets/assets/brand/\(name).png"),
      Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/App.framework/Resources/flutter_assets/assets/brand/\(name).png"),
      appFrameworkBundle?.url(forResource: name, withExtension: "png", subdirectory: "flutter_assets/assets/brand"),
      Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "assets/brand"),
      Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "brand"),
      Bundle.main.url(forResource: name, withExtension: "png"),
      Bundle.main.privateFrameworksURL?.appendingPathComponent("App.framework/Resources/flutter_assets/assets/\(name).png"),
      Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/App.framework/Resources/flutter_assets/assets/\(name).png"),
      appFrameworkBundle?.url(forResource: name, withExtension: "png", subdirectory: "flutter_assets/assets"),
      Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Frameworks/App.framework/Resources/flutter_assets/assets/brand"),
      Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Frameworks/App.framework/Resources/flutter_assets/assets"),
    ]

    let fm = FileManager.default
    for candidate in candidates {
      guard let url = candidate, fm.fileExists(atPath: url.path) else { continue }
      if let img = NSImage(contentsOf: url), img.isValid {
        imageCache[name] = img
        return img
      }
    }
    missedNames.insert(name)
    return nil
  }
}

/// Official Marco Movie horizontal brand lockup rendered 1:1 from bundled PNG masters
/// (`brand-horizontal-dark.png` / `brand-horizontal-light.png`) with zero button chrome/capsule,
/// falling back cleanly to editorial SF Pro typography only when assets are absent.
@MainActor
struct MarcoImmersiveBrandWordmark: View {
  let useLightInk: Bool
  var overHero: Bool = false
  var iconSize: CGFloat = 30
  var fontSize: CGFloat = 20.5
  var lockupHeight: CGFloat? = nil

  private var primaryInk: Color {
    useLightInk
      ? Color(red: 0.973, green: 0.980, blue: 0.988) // #F8FAFC
      : Color(red: 0.067, green: 0.067, blue: 0.078) // #111114
  }

  private var secondaryInk: Color {
    useLightInk
      ? Color(red: 0.847, green: 0.878, blue: 0.933) // #D8E0EE
      : Color(red: 0.388, green: 0.388, blue: 0.424) // #63636C
  }

  private var resolvedLockupHeight: CGFloat {
    lockupHeight ?? max(36, iconSize * 1.24)
  }

  var body: some View {
    if let lockupImage = MarcoBrandAssetLoader.horizontalWordmark(useLightInk: useLightInk || overHero) {
      Image(nsImage: lockupImage)
        .resizable()
        .interpolation(.high)
        .scaledToFit()
        .frame(height: resolvedLockupHeight)
        .shadow(
          color: overHero ? Color.black.opacity(0.55) : Color.clear,
          radius: 8,
          y: 1
        )
        .padding(.horizontal, 2)
        .frame(height: max(38, resolvedLockupHeight))
    } else {
      HStack(spacing: 9) {
        MarcoBrandLogoGlyph(size: iconSize)
          .shadow(color: .black.opacity(overHero ? 0.35 : 0.12), radius: 6, y: 2)

        (
          Text("Marco")
            .font(.system(size: fontSize, weight: .bold, design: .default))
            .foregroundColor(primaryInk)
          + Text(" Movie")
            .font(.system(size: fontSize, weight: .semibold, design: .default))
            .foregroundColor(secondaryInk)
        )
        .tracking(-0.4)
        .lineLimit(1)
        .fixedSize()
        .shadow(color: overHero ? Color.black.opacity(0.55) : Color.clear, radius: 8, y: 1)
      }
      .padding(.horizontal, 4)
      .frame(height: max(38, resolvedLockupHeight))
    }
  }
}

/// Official transparent ribbon-M brand mark rendered directly without opaque rounded-square clipping.
@MainActor
struct MarcoBrandLogoGlyph: View {
  var size: CGFloat = 24

  var body: some View {
    Group {
      if let logoImg = MarcoBrandAssetLoader.logoMark() {
        Image(nsImage: logoImg)
          .resizable()
          .interpolation(.high)
          .scaledToFit()
          .frame(width: size, height: size)
      } else {
        ZStack {
          RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(
              LinearGradient(
                colors: [
                  Color(red: 0.16, green: 0.18, blue: 0.22),
                  Color(red: 0.11, green: 0.13, blue: 0.16),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            .overlay(
              RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
            )
          Text("M")
            .font(.system(size: size * 0.56, weight: .heavy, design: .default))
            .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
      }
    }
  }
}

/// Official brand splash / empty-state header showcasing transparent logo_mark + horizontal lockup.
@MainActor
struct MarcoBrandSplashHeader: View {
  var subtitle: String? = nil
  var logoSize: CGFloat = 68
  var wordmarkHeight: CGFloat = 34
  var showSpinner: Bool = false

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(spacing: 16) {
      MarcoBrandLogoGlyph(size: logoSize)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 18, y: 8)

      MarcoImmersiveBrandWordmark(
        useLightInk: colorScheme == .dark,
        overHero: false,
        lockupHeight: wordmarkHeight
      )

      if let subtitle = subtitle, !subtitle.isEmpty {
        HStack(spacing: 8) {
          if showSpinner {
            ProgressView()
              .controlSize(.small)
          }
          Text(subtitle)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(.top, 2)
      }
    }
    .padding(24)
  }
}

// MARK: - Unified Space Hub Container (Favorites / History / Downloads / Netdisk)

@MainActor
struct MarcoSpaceHubContainerView: View {
  @ObservedObject var store: MarcoAppStore
  @Namespace private var spaceSubTabNamespace
  @State private var activeSpaceSection: MarcoSidebarSection = .favorites
  @State private var mountedSubTabs: Set<MarcoSidebarSection> = [.favorites]

  private var resolvedSpaceSection: MarcoSidebarSection {
    MarcoSidebarSection.librarySections.contains(store.selectedSection)
      ? store.selectedSection
      : activeSpaceSection
  }

  var body: some View {
    let currentSub = resolvedSpaceSection
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        HStack(spacing: 4) {
          ForEach(MarcoSidebarSection.librarySections) { sub in
            let isSelected = currentSub == sub
            Button {
              store.selectedSection = sub
            } label: {
              HStack(spacing: 6) {
                Image(systemName: sub.symbolName)
                  .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text(sub.title)
                  .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                if let countBadge = badgeText(for: sub) {
                  Text(countBadge)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }
              }
              .foregroundStyle(isSelected ? Color.primary : Color.secondary)
              .padding(.horizontal, 14)
              .frame(height: 32)
              .background {
                if isSelected {
                  Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .overlay(
                      Capsule()
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                    )
                    .matchedGeometryEffect(id: "marcoSpaceSubPill", in: spaceSubTabNamespace)
                }
              }
              .contentShape(Capsule())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
        )
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: currentSub)

        Spacer()
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
      .padding(.top, MarcoCinemaMetrics.topBarClearance)
      .padding(.bottom, 8)

      ZStack {
        if mountedSubTabs.contains(.favorites) || currentSub == .favorites {
          let isActive = currentSub == .favorites
          MarcoFavoritesView(store: store)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 2 : 0)
        }

        if mountedSubTabs.contains(.history) || currentSub == .history {
          let isActive = currentSub == .history
          MarcoHistoryView(store: store)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 2 : 0)
        }

        if mountedSubTabs.contains(.downloads) || currentSub == .downloads {
          let isActive = currentSub == .downloads
          MarcoDownloadsView(store: store)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 2 : 0)
        }

        if mountedSubTabs.contains(.netdisk) || currentSub == .netdisk {
          let isActive = currentSub == .netdisk
          MarcoNetdiskLibraryView(store: store)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 2 : 0)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onAppear {
      if MarcoSidebarSection.librarySections.contains(store.selectedSection) {
        activeSpaceSection = store.selectedSection
        mountedSubTabs.insert(store.selectedSection)
      }
    }
    .onChange(of: store.selectedSection) { _, next in
      if MarcoSidebarSection.librarySections.contains(next) {
        activeSpaceSection = next
        mountedSubTabs.insert(next)
      }
    }
  }

  private func badgeText(for section: MarcoSidebarSection) -> String? {
    switch section {
    case .favorites:
      return store.favorites.isEmpty ? nil : "\(store.favorites.count)"
    case .history:
      return store.history.isEmpty ? nil : "\(store.history.count)"
    case .downloads:
      return store.downloads.isEmpty ? nil : "\(store.downloads.count)"
    case .netdisk:
      let loggedInCount = store.netdiskStatus.filter(\.loggedIn).count
      return loggedInCount > 0 ? "\(loggedInCount) 已连" : nil
    default:
      return nil
    }
  }
}

// MARK: - Root Modal Sheets Modifier

@MainActor
private struct MarcoRootSheetsModifier: ViewModifier {
  @ObservedObject var store: MarcoAppStore

  func body(content: Content) -> some View {
    content
      .sheet(isPresented: $store.showImportConfigSheet) {
        MarcoImportConfigSheet(store: store)
      }
      .sheet(isPresented: $store.showEmbyConnectSheet) {
        MarcoEmbyConnectSheet(store: store)
      }
      .sheet(isPresented: $store.showSubscriptionManagerSheet) {
        MarcoSubscriptionManagerSheet(store: store)
      }
      .sheet(isPresented: $store.showSiteConnectivitySheet) {
        MarcoSiteConnectivityAuditSheet(store: store)
      }
      .sheet(isPresented: $store.showMultiDepotSheet) {
        MarcoMultiDepotSheet(store: store)
      }
      .sheet(isPresented: $store.showNetdiskSheet) {
        MarcoNetdiskCenterSheet(store: store, initialDrive: store.netdiskInitialDrive)
      }
      .sheet(isPresented: $store.showPrivacyPinSheet) {
        MarcoPrivacyPinSheet(store: store)
      }
      .sheet(isPresented: $store.showOfficialNoticeSheet) {
        MarcoOfficialNoticeSheet(store: store)
          .interactiveDismissDisabled(true)
      }
      .sheet(isPresented: $store.showUpdateSheet) {
        MarcoUpdateSheet(store: store)
      }
      .sheet(isPresented: $store.showAuthorContactSheet) {
        MarcoAuthorContactSheet()
      }
  }
}

// MARK: - Spatial Glass Toast Capsule

@MainActor
private struct MarcoToastCapsuleView: View {
  let message: String
  let isError: Bool

  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        .foregroundStyle(isError ? Color.orange : Color.green)
        .font(.system(size: 13.5, weight: .semibold))
      Text(message)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(.primary)
        .lineLimit(2)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 10)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(
      Capsule()
        .strokeBorder(
          isError ? Color.orange.opacity(0.45) : Color.white.opacity(0.22),
          lineWidth: 0.9
        )
    )
    .shadow(color: .black.opacity(0.30), radius: 18, y: 8)
  }
}

// MARK: - Zero-Flicker 120fps Native HD Poster & Hero Backdrop Image View

@MainActor
struct MarcoPosterImageView: View {
  let urlString: String
  var headers: [String: String] = [:]
  var title: String = ""
  var year: String = ""
  var videoId: String = ""
  var siteKey: String = ""
  var preferHd: Bool = false
  var isLandscape: Bool = false
  var cornerRadius: CGFloat = 12
  var contentMode: ContentMode = .fill
  var alignment: Alignment = .center
  var smartHeroFraming: Bool = false
  var placeholderSymbol: String? = nil
  var onDominantColor: ((Color) -> Void)? = nil
  var onImageAspectKnown: ((Bool) -> Void)? = nil
  var decodeTier: MarcoPosterDecodeTier? = nil

  private let resolvedTier: MarcoPosterDecodeTier
  private let resolvedIdentityKey: String

  @State private var loadedImage: NSImage?
  @State private var loadedKey: String

  init(
    urlString: String,
    headers: [String: String] = [:],
    title: String = "",
    year: String = "",
    videoId: String = "",
    siteKey: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false,
    cornerRadius: CGFloat = 12,
    contentMode: ContentMode = .fill,
    alignment: Alignment = .center,
    smartHeroFraming: Bool = false,
    placeholderSymbol: String? = nil,
    onDominantColor: ((Color) -> Void)? = nil,
    onImageAspectKnown: ((Bool) -> Void)? = nil,
    decodeTier: MarcoPosterDecodeTier? = nil
  ) {
    self.urlString = urlString
    self.headers = headers
    self.title = title
    self.year = year
    self.videoId = videoId
    self.siteKey = siteKey
    self.preferHd = preferHd
    self.isLandscape = isLandscape
    self.cornerRadius = cornerRadius
    self.contentMode = contentMode
    self.alignment = alignment
    self.smartHeroFraming = smartHeroFraming
    self.placeholderSymbol = placeholderSymbol
    self.onDominantColor = onDominantColor
    self.onImageAspectKnown = onImageAspectKnown
    self.decodeTier = decodeTier

    let computedTier = decodeTier ?? MarcoPosterImageCache.recommendedTier(
      preferHd: preferHd,
      isLandscape: isLandscape,
      smartHeroFraming: smartHeroFraming
    )
    let idKey = MarcoPosterImageCache.shared.cacheKey(
      urlString: urlString,
      title: title,
      year: year,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: computedTier
    )
    self.resolvedTier = computedTier
    self.resolvedIdentityKey = idKey

    let exactInitialImg = MarcoPosterImageCache.shared.cachedImageSync(
      rawUrl: urlString,
      title: title,
      year: year,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: computedTier,
      allowSmallerFallback: false
    )
    let previewInitialImg = exactInitialImg ?? MarcoPosterImageCache.shared.cachedImageSync(
      rawUrl: urlString,
      title: title,
      year: year,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: computedTier,
      allowSmallerFallback: true
    )
    _loadedImage = State(initialValue: previewInitialImg)
    _loadedKey = State(initialValue: exactInitialImg != nil ? idKey : "")
  }

  private var effectiveTier: MarcoPosterDecodeTier {
    resolvedTier
  }

  private var identityKey: String {
    resolvedIdentityKey
  }

  private func isPortraitImage(_ img: NSImage) -> Bool {
    let w = img.size.width
    let h = img.size.height
    guard w > 1, h > 1 else { return false }
    return h > w * 1.04
  }

  private var resolvedActiveImage: NSImage? {
    if loadedKey == identityKey, let ready = loadedImage {
      return ready
    }
    let syncCached = MarcoPosterImageCache.shared.cachedImageSync(
      rawUrl: urlString,
      title: title,
      year: year,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: effectiveTier,
      allowSmallerFallback: true
    )
    return syncCached ?? loadedImage
  }

  var body: some View {
    let activeImage = resolvedActiveImage

    ZStack {
      posterPlaceholder

      if let img = activeImage {
        if smartHeroFraming && isPortraitImage(img) {
          portraitHeroAtmosphereStage(for: img)
        } else {
          Color.clear
            .overlay(alignment: alignment) {
              Image(nsImage: img)
                .resizable()
                .interpolation(effectiveTier == .card ? .medium : .high)
                .aspectRatio(contentMode: contentMode)
            }
            .clipped()
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .task(id: identityKey) {
      let key = identityKey
      let tier = effectiveTier

      // 0. Already holding the exact resolved image for this identity key: zero work
      if loadedKey == key, let ready = loadedImage {
        onImageAspectKnown?(isPortraitImage(ready))
        if onDominantColor != nil {
          await deliverDominantColorIfNeeded(key: key, image: ready)
        }
        return
      }

      // 1. Exact or higher tier already hot in 900-entry strong LRU: zero blank flash
      if let exactHit = MarcoPosterImageCache.shared.cachedImageSync(
        rawUrl: urlString,
        title: title,
        year: year,
        preferHd: preferHd,
        isLandscape: isLandscape,
        tier: tier,
        allowSmallerFallback: false
      ) {
        if loadedImage !== exactHit || loadedKey != key {
          loadedImage = exactHit
          loadedKey = key
        }
        onImageAspectKnown?(isPortraitImage(exactHit))
        if onDominantColor != nil {
          await deliverDominantColorIfNeeded(key: key, image: exactHit)
        }
        return
      }

      // 2. If upgrading from thumbnail to HD, show smaller tier immediately without flashing nil
      if let previewHit = MarcoPosterImageCache.shared.cachedImageSync(
        rawUrl: urlString,
        title: title,
        year: year,
        preferHd: preferHd,
        isLandscape: isLandscape,
        tier: tier,
        allowSmallerFallback: true
      ) {
        if loadedImage == nil || loadedKey != key {
          loadedImage = previewHit
        }
      }

      // 3. Scroll-aware cache-miss deferral: during fast flick scrolling, briefly sleep 55ms
      // so offscreen-bound cards scrolled past are cancelled by SwiftUI before decoding.
      // Hero-tier artwork (effectiveTier == .hero) always decodes immediately without scroll deferral.
      if tier != .hero && MarcoScrollActivityMonitor.shared.isScrolling {
        do {
          try await Task.sleep(nanoseconds: 55_000_000)
        } catch {
          return
        }
        guard !Task.isCancelled else { return }

        if MarcoScrollActivityMonitor.shared.isScrolling {
          do {
            try await Task.sleep(nanoseconds: 55_000_000)
          } catch {
            return
          }
          guard !Task.isCancelled else { return }
        }

        // Re-check synchronous LRU in case another sibling card resolved this URL during sleep
        if let lateHit = MarcoPosterImageCache.shared.cachedImageSync(
          rawUrl: urlString,
          title: title,
          year: year,
          preferHd: preferHd,
          isLandscape: isLandscape,
          tier: tier,
          allowSmallerFallback: false
        ) {
          loadedImage = lateHit
          loadedKey = key
          onImageAspectKnown?(isPortraitImage(lateHit))
          if onDominantColor != nil {
            await deliverDominantColorIfNeeded(key: key, image: lateHit)
          }
          return
        }
      }

      // 4. Load off-main via disk cache / network / ImageIO thumbnail decode
      // Note: NEVER nil out loadedImage when upgrading Hero/Detail artwork or re-entering viewport!
      let fetched = await MarcoPosterImageCache.shared.load(
        urlString: urlString,
        headers: headers,
        title: title,
        year: year,
        videoId: videoId,
        siteKey: siteKey,
        preferHd: preferHd,
        isLandscape: isLandscape,
        tier: tier
      )
      guard !Task.isCancelled else { return }
      if let img = fetched {
        loadedImage = img
        loadedKey = key
        onImageAspectKnown?(isPortraitImage(img))
        if onDominantColor != nil {
          await deliverDominantColorIfNeeded(key: key, image: img)
        }
      } else if loadedKey != key && !(tier == .hero && loadedImage != nil) {
        loadedImage = nil
        loadedKey = ""
      }
    }
  }

  /// Fast blur-free atmospheric backdrop for vertical posters inside widescreen Hero/Spotlight slots.
  private func portraitHeroAtmosphereStage(for img: NSImage) -> some View {
    let smallImg = MarcoPosterImageCache.shared.cachedImageSync(
      rawUrl: urlString,
      title: title,
      year: year,
      preferHd: false,
      isLandscape: false,
      tier: .card,
      allowSmallerFallback: true
    ) ?? img
    let tintColor: Color = {
      if let cached = MarcoPosterImageCache.shared.cachedDominantColor(
        siteKey: siteKey,
        videoId: videoId,
        title: title,
        rawUrl: urlString
      ) {
        return Color(nsColor: cached)
      }
      return Color(red: 0.14, green: 0.22, blue: 0.36)
    }()

    return ZStack {
      LinearGradient(
        colors: [
          tintColor.opacity(0.68),
          tintColor.opacity(0.32),
          Color(red: 0.04, green: 0.05, blue: 0.08).opacity(0.92),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      Color.clear
        .overlay(alignment: alignment) {
          Image(nsImage: smallImg)
            .resizable()
            .interpolation(.low)
            .aspectRatio(contentMode: .fill)
            .opacity(0.28)
        }
        .clipped()
        .mask(
          MarcoSafeRadialGradient(
            gradient: Gradient(stops: [
              .init(color: .black.opacity(0.85), location: 0.0),
              .init(color: .black.opacity(0.45), location: 0.55),
              .init(color: .clear, location: 1.0),
            ]),
            center: UnitPoint(x: 0.68, y: 0.36),
            startRadius: 20,
            endRadius: 520
          )
        )

      MarcoSafeRadialGradient(
        colors: [
          tintColor.opacity(0.38),
          Color.clear,
        ],
        center: UnitPoint(x: 0.28, y: 0.25),
        startRadius: 12,
        endRadius: 460
      )
    }
    .marcoSafeDrawingGroup()
  }

  private func deliverDominantColorIfNeeded(key: String, image: NSImage) async {
    guard let cb = onDominantColor else { return }
    if let cached = MarcoPosterImageCache.shared.cachedDominantColor(
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: urlString
    ) {
      cb(Color(nsColor: cached))
      return
    }
    let nsCol = await MarcoPosterImageCache.shared.extractDominantColorAsync(
      for: key,
      image: image,
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: urlString
    )
    guard !Task.isCancelled else { return }
    cb(Color(nsColor: nsCol))
  }

  private var posterPlaceholder: some View {
    let seed = abs(title.hashValue ^ urlString.hashValue)
    let hueA = Double(seed % 360) / 360.0
    let hueB = Double((seed / 7 + 42) % 360) / 360.0
    return ZStack {
      LinearGradient(
        colors: [
          Color(hue: hueA, saturation: 0.32, brightness: 0.17),
          Color(hue: hueB, saturation: 0.40, brightness: 0.10),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      VStack(spacing: 6) {
        Image(systemName: placeholderSymbol ?? (isLandscape ? "sparkles.tv" : "film.stack"))
          .font(.system(size: isLandscape ? 24 : 20, weight: .light))
          .foregroundStyle(Color.white.opacity(0.28))
        if placeholderSymbol == nil && !title.isEmpty && !isLandscape {
          Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.42))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 10)
        }
      }
    }
  }
}

// MARK: - Apple TV+ / tvOS-Grade 3D Spatial Hover Parallax Modifier (Active-Only NSTrackingArea)

private final class MarcoActiveHoverTrackingNSView: NSView {
  var onNormalizedMove: ((CGPoint) -> Void)?
  var onScrollStateChanged: ((Bool) -> Void)?
  private var trackingArea: NSTrackingArea?
  private var scrollStartObserver: NSObjectProtocol?
  private var scrollEndObserver: NSObjectProtocol?
  private var lastReported: CGPoint = .zero

  override var isFlipped: Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Transparent to clicks, context menus, and scroll wheel events.
    return nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  private func removeScrollObservers() {
    if let observer = scrollStartObserver {
      NotificationCenter.default.removeObserver(observer)
      scrollStartObserver = nil
    }
    if let observer = scrollEndObserver {
      NotificationCenter.default.removeObserver(observer)
      scrollEndObserver = nil
    }
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    if newWindow == nil {
      if let existing = trackingArea {
        removeTrackingArea(existing)
        trackingArea = nil
      }
      removeScrollObservers()
      onNormalizedMove = nil
      onScrollStateChanged = nil
      lastReported = .zero
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    removeScrollObservers()
    guard let win = window else { return }
    MarcoScrollActivityMonitor.shared.startIfNeeded()

    scrollStartObserver = NotificationCenter.default.addObserver(
      forName: .marcoLiveScrollDidStart,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      let notify: @MainActor () -> Void = {
        guard let self = self else { return }
        self.lastReported = .zero
        self.onScrollStateChanged?(true)
      }
      if Thread.isMainThread {
        MainActor.assumeIsolated { notify() }
      } else {
        Task { @MainActor in notify() }
      }
    }

    scrollEndObserver = NotificationCenter.default.addObserver(
      forName: .marcoLiveScrollDidEnd,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      let notify: @MainActor () -> Void = {
        guard let self = self, let activeWin = self.window else { return }
        self.onScrollStateChanged?(false)
        self.reportWindowPointIfInside(activeWin.mouseLocationOutsideOfEventStream, force: true)
      }
      if Thread.isMainThread {
        MainActor.assumeIsolated { notify() }
      } else {
        Task { @MainActor in notify() }
      }
    }

    win.acceptsMouseMovedEvents = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self = self, let activeWin = self.window else { return }
        if MarcoScrollActivityMonitor.shared.isScrolling {
          self.onScrollStateChanged?(true)
        } else {
          self.onScrollStateChanged?(false)
          self.reportWindowPoint(activeWin.mouseLocationOutsideOfEventStream, force: true)
        }
      }
    }
  }

  override func mouseMoved(with event: NSEvent) {
    if MarcoScrollActivityMonitor.shared.isScrolling {
      return
    }
    onScrollStateChanged?(false)
    reportWindowPoint(event.locationInWindow, force: false)
  }

  private func reportWindowPointIfInside(_ windowPoint: NSPoint, force: Bool) {
    let w = bounds.width
    let h = bounds.height
    guard w > 1, h > 1 else { return }
    let local = convert(windowPoint, from: nil)
    guard bounds.contains(local) else { return }
    reportLocalPoint(local, width: w, height: h, force: force)
  }

  private func reportWindowPoint(_ windowPoint: NSPoint, force: Bool) {
    let w = bounds.width
    let h = bounds.height
    guard w > 1, h > 1 else { return }
    let local = convert(windowPoint, from: nil)
    reportLocalPoint(local, width: w, height: h, force: force)
  }

  private func reportLocalPoint(_ local: NSPoint, width w: CGFloat, height h: CGFloat, force: Bool) {
    let nx = max(-1.0, min(1.0, (local.x / w) * 2.0 - 1.0))
    let ny = max(-1.0, min(1.0, (local.y / h) * 2.0 - 1.0))
    if !force && hypot(nx - lastReported.x, ny - lastReported.y) < 0.010 {
      return
    }
    let pt = CGPoint(x: nx, y: ny)
    lastReported = pt
    onNormalizedMove?(pt)
  }
}

@MainActor
private struct MarcoActiveHoverMouseTracker: NSViewRepresentable {
  let onNormalizedMove: (CGPoint) -> Void
  let onScrollStateChanged: (Bool) -> Void

  func makeNSView(context: Context) -> MarcoActiveHoverTrackingNSView {
    let view = MarcoActiveHoverTrackingNSView(frame: .zero)
    view.wantsLayer = false
    view.onNormalizedMove = onNormalizedMove
    view.onScrollStateChanged = onScrollStateChanged
    return view
  }

  func updateNSView(_ nsView: MarcoActiveHoverTrackingNSView, context: Context) {
    nsView.onNormalizedMove = onNormalizedMove
    nsView.onScrollStateChanged = onScrollStateChanged
  }
}

@MainActor
struct MarcoSpatialHoverCardModifier: ViewModifier {
  var cornerRadius: CGFloat = 14
  var maxTilt: Double = 7.5
  var liftScale: CGFloat = 1.055
  var liftY: CGFloat = -7
  var glowColor: Color? = nil
  var onHoverChanged: ((Bool) -> Void)? = nil

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isPointerInside = false
  @State private var isScrollPaused = false
  @State private var pointerNorm: CGPoint = .zero

  private var isHovered: Bool {
    isPointerInside && !isScrollPaused
  }

  private var clipShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
  }

  private var sheenCenter: UnitPoint {
    UnitPoint(
      x: 0.5 + Double(pointerNorm.x) * 0.38,
      y: 0.5 + Double(pointerNorm.y) * 0.38
    )
  }

  private var specularSheenOverlay: some View {
    ZStack {
      if isHovered {
        // Glossy specular radial hotspot following pointer
        MarcoSafeRadialGradient(
          colors: [
            Color.white.opacity(0.25),
            Color.white.opacity(0.08),
            Color.clear,
          ],
          center: sheenCenter,
          startRadius: 8,
          endRadius: 215
        )
        .transition(.opacity)

        // Diagonal crisp cinema sheen band shifting fluidly with pointer tilt
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.0),
            .init(
              color: Color.white.opacity(0.15),
              location: max(CGFloat(0.16), min(CGFloat(0.78), CGFloat(0.45) + (pointerNorm.x - pointerNorm.y) * CGFloat(0.16)))
            ),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        .transition(.opacity)
      }

      // Luminous directional hairline rim
      clipShape
        .strokeBorder(
          LinearGradient(
            colors: [
              Color.white.opacity(isHovered ? 0.54 : 0.12),
              Color.white.opacity(isHovered ? 0.18 : 0.05),
              Color.white.opacity(isHovered ? 0.34 : 0.09),
            ],
            startPoint: isHovered ? sheenCenter : .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: isHovered ? 1.15 : 0.78
        )
    }
    .clipShape(clipShape)
    .allowsHitTesting(false)
  }

  func body(content: Content) -> some View {
    let activeTiltX = (!reduceMotion && isHovered) ? (-Double(pointerNorm.y) * maxTilt) : 0
    let activeTiltY = (!reduceMotion && isHovered) ? (Double(pointerNorm.x) * maxTilt) : 0

    content
      .overlay {
        specularSheenOverlay
      }
      .overlay {
        if isPointerInside {
          MarcoActiveHoverMouseTracker(
            onNormalizedMove: { norm in
              pointerNorm = norm
            },
            onScrollStateChanged: { scrolling in
              if scrolling {
                if !isScrollPaused {
                  isScrollPaused = true
                  pointerNorm = .zero
                  onHoverChanged?(false)
                }
              } else {
                if isScrollPaused {
                  isScrollPaused = false
                  if isPointerInside {
                    onHoverChanged?(true)
                  }
                }
              }
            }
          )
        }
      }
      .rotation3DEffect(
        .degrees(activeTiltX),
        axis: (x: 1, y: 0, z: 0),
        perspective: 0.65
      )
      .rotation3DEffect(
        .degrees(activeTiltY),
        axis: (x: 0, y: 1, z: 0),
        perspective: 0.65
      )
      .scaleEffect(isHovered ? liftScale : 1.0)
      .offset(y: isHovered ? liftY : 0)
      .shadow(
        color: (glowColor ?? Color.black).opacity(isHovered ? 0.46 : 0.18),
        radius: isHovered ? 20 : 7,
        x: isHovered ? (-pointerNorm.x * 10) : 0,
        y: isHovered ? (14 - pointerNorm.y * 6) : 4
      )
      .zIndex(isHovered ? 20 : 0)
      .animation(reduceMotion ? nil : .interactiveSpring(response: 0.24, dampingFraction: 0.78), value: isHovered)
      .animation(reduceMotion ? nil : .interactiveSpring(response: 0.14, dampingFraction: 0.84), value: pointerNorm)
      .onHover { hovering in
        if hovering {
          isPointerInside = true
          let scrolling = MarcoScrollActivityMonitor.shared.isScrolling
          isScrollPaused = scrolling
          if !scrolling {
            onHoverChanged?(true)
          }
        } else {
          let wasActive = isHovered
          isPointerInside = false
          isScrollPaused = false
          pointerNorm = .zero
          if wasActive {
            onHoverChanged?(false)
          }
        }
      }
  }
}

extension View {
  @MainActor
  func marcoSpatialHoverCard(
    cornerRadius: CGFloat = 14,
    maxTilt: Double = 7.0,
    liftScale: CGFloat = 1.055,
    liftY: CGFloat = -7,
    glowColor: Color? = nil,
    onHoverChanged: ((Bool) -> Void)? = nil
  ) -> some View {
    modifier(
      MarcoSpatialHoverCardModifier(
        cornerRadius: cornerRadius,
        maxTilt: maxTilt,
        liftScale: liftScale,
        liftY: liftY,
        glowColor: glowColor,
        onHoverChanged: onHoverChanged
      )
    )
  }
}

// MARK: - 120fps Spatial Hover Poster Card (3D Parallax, Specular Sheen, Persistent Ambient Glow)

@MainActor
struct MarcoVideoCardView: View {
  let store: MarcoAppStore
  let video: MarcoVideo
  var resolveCurated: Bool = false
  var showSiteBadge: Bool = false
  var fixedWidth: CGFloat? = nil
  var subtitleMode: String? = nil

  @State private var isHovered = false
  @State private var cachedAccent: Color? = nil

  private var subtitleText: String {
    switch (subtitleMode ?? store.settings.cardSubtitleMode).lowercased() {
    case "none":
      return ""
    case "year_area":
      return [video.year, video.area]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    default:
      if !video.remarks.isEmpty { return video.remarks }
      return [video.year, video.area]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }
  }

  private var scoreBadgeText: String? {
    if let db = video.doubanScore, db > 0 {
      return String(format: "%.1f", db)
    }
    if let rt = video.rtScore, rt > 0 {
      return "\(rt)%"
    }
    return nil
  }

  private var topRightBadgeText: String? {
    if showSiteBadge && !video.siteName.isEmpty {
      return video.siteName
    }
    if let firstBadge = video.badges.first, !firstBadge.isEmpty {
      return firstBadge
    }
    if !video.remarks.isEmpty && !video.remarks.hasPrefix("豆瓣") && !video.remarks.hasPrefix("新鲜度") {
      return video.remarks
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      posterArtworkStage
        .aspectRatio(0.70, contentMode: .fit)
        .marcoSpatialHoverCard(
          cornerRadius: MarcoCinemaMetrics.posterCornerRadius,
          maxTilt: 7.0,
          liftScale: 1.055,
          liftY: -7,
          glowColor: cachedAccent
        ) { hovering in
          withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
            isHovered = hovering
          }
          if hovering {
            if cachedAccent == nil,
               let cachedNS = MarcoPosterImageCache.shared.cachedDominantColor(
                 siteKey: video.siteKey,
                 videoId: video.id,
                 title: video.title,
                 rawUrl: video.poster
               ) {
              cachedAccent = Color(nsColor: cachedNS)
            }
            MarcoAmbientBackdropStore.shared.focusPoster(
              siteKey: video.siteKey,
              videoId: video.id,
              title: video.title,
              rawUrl: video.poster
            )
          }
          // Intentionally retain last hovered poster's ambient glow when cursor moves to empty space.
        }

      VStack(alignment: .leading, spacing: 3) {
        Text(video.title)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        if !subtitleText.isEmpty {
          Text(subtitleText)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary.opacity(0.82))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 2)
      .offset(y: isHovered ? -2 : 0)
    }
    .frame(width: fixedWidth)
    .contentShape(Rectangle())
    .zIndex(isHovered ? 30 : 0)
    .onTapGesture {
      activateCard()
    }
    .contextMenu {
      Button {
        activateCard()
      } label: {
        Label("查看影片详情", systemImage: "info.circle")
      }

      Button {
        store.presentedDetailTarget = nil
        store.selectedSection = .search
        Task { await store.startGlobalSearch(video.title) }
      } label: {
        Label("跨源搜索「\(video.title)」", systemImage: "magnifyingglass")
      }

      let effectiveSiteKey = video.siteKey.isEmpty ? (store.activeSite?.key ?? "") : video.siteKey
      if !resolveCurated && !video.id.hasPrefix("curated:") && !effectiveSiteKey.isEmpty {
        let fav = store.favorites.contains { $0.videoId == video.id && $0.site == effectiveSiteKey }
        Button {
          Task { await store.toggleFavorite(siteKey: effectiveSiteKey, video: video) }
        } label: {
          Label(fav ? "取消收藏" : "加入收藏", systemImage: fav ? "star.slash" : "star")
        }
      }
    }
  }

  private var posterArtworkStage: some View {
    ZStack {
      MarcoPosterImageView(
        urlString: video.poster,
        headers: video.posterHeaders,
        title: video.title,
        year: video.year,
        videoId: video.id,
        siteKey: video.siteKey,
        cornerRadius: MarcoCinemaMetrics.posterCornerRadius,
        decodeTier: .card
      )

      LinearGradient(
        colors: [
          Color.clear,
          Color.clear,
          Color.black.opacity(isHovered ? 0.44 : 0.22),
        ],
        startPoint: .center,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: MarcoCinemaMetrics.posterCornerRadius, style: .continuous))
      .allowsHitTesting(false)

      VStack(spacing: 0) {
        HStack(alignment: .top, spacing: 6) {
          if let score = scoreBadgeText {
            HStack(spacing: 3) {
              Image(systemName: "star.fill")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.28))
              Text(score)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.black.opacity(0.64), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
          }

          Spacer(minLength: 4)

          if let badge = topRightBadgeText {
            Text(badge)
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(.white.opacity(0.95))
              .lineLimit(1)
              .padding(.horizontal, 7)
              .padding(.vertical, 3.5)
              .background(Color.black.opacity(0.64), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
          }
        }

        Spacer()

        HStack {
          Spacer()
          ZStack {
            Circle()
              .fill(Color.black.opacity(0.58))
              .frame(width: 34, height: 34)
              .overlay(Circle().strokeBorder(Color.white.opacity(0.42), lineWidth: 0.9))
            Image(systemName: "play.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.white)
              .offset(x: 1)
          }
          .scaleEffect(isHovered ? 1.0 : 0.78)
          .opacity(isHovered ? 1.0 : 0.0)
        }
      }
      .padding(9)
      .allowsHitTesting(false)
    }
  }

  private func activateCard() {
    let isCurated = resolveCurated || video.id.hasPrefix("curated:") || video.siteKey == "__curated_discovery__"
    store.openDetail(video: video, resolveCurated: isCurated)
  }
}

// MARK: - Spatial Glass Empty State Card

@MainActor
struct MarcoEmptyStateCard: View {
  let symbol: String
  let title: String
  let message: String
  var actionTitle: String? = nil
  var showBrandHeader: Bool = false
  var action: (() -> Void)? = nil

  var body: some View {
    VStack(spacing: 16) {
      if showBrandHeader {
        MarcoBrandSplashHeader(logoSize: 54, wordmarkHeight: 26)
          .padding(.vertical, -12)
      } else {
        ZStack {
          Circle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 68, height: 68)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.9))
          Image(systemName: symbol)
            .font(.system(size: 28, weight: .light))
            .foregroundStyle(.secondary)
        }
      }

      VStack(spacing: 6) {
        Text(title)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(.primary)
        Text(message)
          .font(.system(size: 13))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 430)
      }

      if let actionTitle = actionTitle, let action = action {
        Button(action: action) {
          Text(actionTitle)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background(Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
      }
    }
    .padding(.horizontal, 32)
    .padding(.vertical, 38)
    .frame(maxWidth: 540)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.9)
    )
    .shadow(color: .black.opacity(0.20), radius: 18, y: 8)
  }
}

// MARK: - Shared Layout & Date Helpers

enum MarcoGridLayoutHelper {
  static func columns(for density: String) -> [GridItem] {
    switch density.lowercased() {
    case "comfortable":
      return [GridItem(.adaptive(minimum: 192, maximum: 248), spacing: 24)]
    case "compact":
      return [GridItem(.adaptive(minimum: 136, maximum: 178), spacing: 18)]
    default:
      return [GridItem(.adaptive(minimum: 162, maximum: 214), spacing: 22)]
    }
  }
}

enum MarcoDateFormatterHelper {
  private static let formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
  }()

  static func formatTimestamp(_ raw: Int) -> String {
    guard raw > 0 else { return "" }
    let seconds = raw > 10_000_000_000 ? Double(raw) / 1000.0 : Double(raw)
    let date = Date(timeIntervalSince1970: seconds)
    return formatter.string(from: date)
  }
}
