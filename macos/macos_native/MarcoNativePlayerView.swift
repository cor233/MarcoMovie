// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AVKit
import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native AppKit Interactive Video Surface Container

private final class MarcoPlayerSurfaceContainerView: NSView {
  var onMouseMoved: (@MainActor (NSPoint, CGFloat, CGFloat) -> Void)?
  var onScrollVolume: (@MainActor (Double) -> Void)?
  var onDoubleClick: (@MainActor () -> Void)?
  var onSingleClick: (@MainActor () -> Void)?

  private var trackingArea: NSTrackingArea?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
  }

  override var isOpaque: Bool { true }

  override var acceptsFirstResponder: Bool { true }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func layout() {
    super.layout()
    for child in subviews {
      if child.frame != bounds {
        child.frame = bounds
      }
      if let mpvView = child as? MarcoMpvVideoNSView {
        mpvView.syncRenderableAndWake()
      } else if let mdkView = child as? MarcoMdkMetalNSView {
        mdkView.syncDrawableSizeAndNotify()
      }
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingArea {
      removeTrackingArea(existing)
    }
    // Deliberately omit `.mouseEnteredAndExited` so layout/HUD-hide tracking-area
    // rebuilds in fullscreen never synthesize spurious `mouseEntered` wakeups.
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    onMouseMoved?(NSEvent.mouseLocation, event.deltaX, event.deltaY)
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 {
      onDoubleClick?()
    } else if event.clickCount == 1 {
      onSingleClick?()
    }
    super.mouseDown(with: event)
  }

  override func scrollWheel(with event: NSEvent) {
    let absY = abs(event.scrollingDeltaY)
    let absX = abs(event.scrollingDeltaX)
    guard absY > 0.01, absY >= absX else {
      super.scrollWheel(with: event)
      return
    }
    let rawDelta = event.hasPreciseScrollingDeltas
      ? Double(event.scrollingDeltaY) * 0.24
      : Double(event.scrollingDeltaY) * 3.0
    let normalized = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta
    if abs(normalized) >= 0.35 {
      onScrollVolume?(normalized)
    }
  }
}

private final class MarcoPassthroughAVPlayerView: AVPlayerView {
  var onMouseMoved: (@MainActor (NSPoint, CGFloat, CGFloat) -> Void)?
  var onScrollVolume: (@MainActor (Double) -> Void)?
  var onDoubleClick: (@MainActor () -> Void)?
  var onSingleClick: (@MainActor () -> Void)?

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    onMouseMoved?(NSEvent.mouseLocation, event.deltaX, event.deltaY)
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 {
      onDoubleClick?()
    } else if event.clickCount == 1 {
      onSingleClick?()
    }
    super.mouseDown(with: event)
  }

  override func scrollWheel(with event: NSEvent) {
    let absY = abs(event.scrollingDeltaY)
    let absX = abs(event.scrollingDeltaX)
    guard absY > 0.01, absY >= absX else {
      super.scrollWheel(with: event)
      return
    }
    let rawDelta = event.hasPreciseScrollingDeltas
      ? Double(event.scrollingDeltaY) * 0.24
      : Double(event.scrollingDeltaY) * 3.0
    let normalized = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta
    if abs(normalized) >= 0.35 {
      onScrollVolume?(normalized)
    }
  }
}

// MARK: - libmpv Surface NSViewRepresentable

@MainActor
private struct MarcoMpvSurfaceRepresentable: NSViewRepresentable {
  let hostView: MarcoMpvVideoNSView
  let hudTracker: MarcoPlayerHudTracker
  let onMouseMoved: @MainActor (NSPoint, CGFloat, CGFloat) -> Void
  let onSingleClick: @MainActor () -> Void
  let onScrollVolume: @MainActor (Double) -> Void
  let onDoubleClick: @MainActor () -> Void

  func makeNSView(context: Context) -> MarcoPlayerSurfaceContainerView {
    let container = MarcoPlayerSurfaceContainerView(frame: .zero)
    hudTracker.surfaceView = container
    applyCallbacks(to: container)
    attachHostView(to: container)
    return container
  }

  func updateNSView(_ nsView: MarcoPlayerSurfaceContainerView, context: Context) {
    hudTracker.surfaceView = nsView
    applyCallbacks(to: nsView)
    attachHostView(to: nsView)
  }

  static func dismantleNSView(_ nsView: MarcoPlayerSurfaceContainerView, coordinator: ()) {
    nsView.onMouseMoved = nil
    nsView.onScrollVolume = nil
    nsView.onDoubleClick = nil
    nsView.onSingleClick = nil
    for child in nsView.subviews where child is MarcoMpvVideoNSView {
      child.removeFromSuperview()
    }
  }

  private func applyCallbacks(to container: MarcoPlayerSurfaceContainerView) {
    container.onMouseMoved = onMouseMoved
    container.onScrollVolume = onScrollVolume
    container.onDoubleClick = onDoubleClick
    container.onSingleClick = onSingleClick
  }

  private func attachHostView(to container: MarcoPlayerSurfaceContainerView) {
    if hostView.superview !== container {
      hostView.removeFromSuperview()
      hostView.frame = container.bounds
      hostView.autoresizingMask = [.width, .height]
      container.addSubview(hostView)
      hostView.syncRenderableAndWake()
    } else if hostView.frame != container.bounds {
      hostView.frame = container.bounds
      hostView.syncRenderableAndWake()
    }
  }
}

// MARK: - MDK Metal Surface NSViewRepresentable (Dolby Vision)

@MainActor
private struct MarcoMdkSurfaceRepresentable: NSViewRepresentable {
  let hostView: MarcoMdkMetalNSView
  let hudTracker: MarcoPlayerHudTracker
  let onMouseMoved: @MainActor (NSPoint, CGFloat, CGFloat) -> Void
  let onSingleClick: @MainActor () -> Void
  let onScrollVolume: @MainActor (Double) -> Void
  let onDoubleClick: @MainActor () -> Void

  func makeNSView(context: Context) -> MarcoPlayerSurfaceContainerView {
    let container = MarcoPlayerSurfaceContainerView(frame: .zero)
    hudTracker.surfaceView = container
    applyCallbacks(to: container)
    attachHostView(to: container)
    return container
  }

  func updateNSView(_ nsView: MarcoPlayerSurfaceContainerView, context: Context) {
    hudTracker.surfaceView = nsView
    applyCallbacks(to: nsView)
    attachHostView(to: nsView)
  }

  static func dismantleNSView(_ nsView: MarcoPlayerSurfaceContainerView, coordinator: ()) {
    nsView.onMouseMoved = nil
    nsView.onScrollVolume = nil
    nsView.onDoubleClick = nil
    nsView.onSingleClick = nil
    for child in nsView.subviews where child is MarcoMdkMetalNSView {
      child.removeFromSuperview()
    }
  }

  private func applyCallbacks(to container: MarcoPlayerSurfaceContainerView) {
    container.onMouseMoved = onMouseMoved
    container.onScrollVolume = onScrollVolume
    container.onDoubleClick = onDoubleClick
    container.onSingleClick = onSingleClick
  }

  private func attachHostView(to container: MarcoPlayerSurfaceContainerView) {
    if hostView.superview !== container {
      hostView.removeFromSuperview()
      hostView.frame = container.bounds
      hostView.autoresizingMask = [.width, .height]
      container.addSubview(hostView)
      hostView.syncDrawableSizeAndNotify()
    } else if hostView.frame != container.bounds {
      hostView.frame = container.bounds
      hostView.syncDrawableSizeAndNotify()
    }
  }
}

// MARK: - AVPlayer Fallback Surface NSViewRepresentable

@MainActor
private struct MarcoAVPlayerSurfaceRepresentable: NSViewRepresentable {
  let player: AVPlayer?
  let videoGravity: AVLayerVideoGravity
  let hudTracker: MarcoPlayerHudTracker
  let onMouseMoved: @MainActor (NSPoint, CGFloat, CGFloat) -> Void
  let onSingleClick: @MainActor () -> Void
  let onScrollVolume: @MainActor (Double) -> Void
  let onDoubleClick: @MainActor () -> Void

  @MainActor
  final class Coordinator {
    let playerView: MarcoPassthroughAVPlayerView

    init() {
      let pv = MarcoPassthroughAVPlayerView(frame: .zero)
      pv.controlsStyle = .none
      pv.showsFullScreenToggleButton = false
      pv.showsSharingServiceButton = false
      pv.autoresizingMask = [.width, .height]
      self.playerView = pv
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> MarcoPlayerSurfaceContainerView {
    let container = MarcoPlayerSurfaceContainerView(frame: .zero)
    hudTracker.surfaceView = container
    let playerView = context.coordinator.playerView
    playerView.frame = container.bounds
    container.addSubview(playerView)
    sync(container: container, playerView: playerView)
    return container
  }

  func updateNSView(_ nsView: MarcoPlayerSurfaceContainerView, context: Context) {
    hudTracker.surfaceView = nsView
    let playerView = context.coordinator.playerView
    if playerView.superview !== nsView {
      playerView.removeFromSuperview()
      playerView.frame = nsView.bounds
      nsView.addSubview(playerView)
    }
    sync(container: nsView, playerView: playerView)
  }

  static func dismantleNSView(_ nsView: MarcoPlayerSurfaceContainerView, coordinator: Coordinator) {
    nsView.onMouseMoved = nil
    nsView.onScrollVolume = nil
    nsView.onDoubleClick = nil
    nsView.onSingleClick = nil
    coordinator.playerView.onMouseMoved = nil
    coordinator.playerView.onScrollVolume = nil
    coordinator.playerView.onDoubleClick = nil
    coordinator.playerView.onSingleClick = nil
    coordinator.playerView.player = nil
  }

  private func sync(
    container: MarcoPlayerSurfaceContainerView,
    playerView: MarcoPassthroughAVPlayerView
  ) {
    container.onMouseMoved = onMouseMoved
    container.onScrollVolume = onScrollVolume
    container.onDoubleClick = onDoubleClick
    container.onSingleClick = onSingleClick

    playerView.onMouseMoved = onMouseMoved
    playerView.onScrollVolume = onScrollVolume
    playerView.onDoubleClick = onDoubleClick
    playerView.onSingleClick = onSingleClick
    playerView.videoGravity = videoGravity
    if playerView.player !== player {
      playerView.player = player
    }
  }
}

// MARK: - Local Keyboard Monitor Holder (Leak-Safe Lifecycle)

private final class MarcoKeyMonitorHolder: ObservableObject {
  private var monitorToken: Any?

  @MainActor
  func install(handler: @escaping @MainActor (NSEvent) -> Bool) {
    uninstall()
    monitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      let consumed = MainActor.assumeIsolated {
        handler(event)
      }
      return consumed ? nil : event
    }
  }

  func uninstall() {
    if let token = monitorToken {
      NSEvent.removeMonitor(token)
      monitorToken = nil
    }
  }

  deinit
  {
    uninstall()
  }
}

// MARK: - Zero-Redraw Pointer, Menu & Fullscreen HUD Hover Tracker

@MainActor
private final class MarcoPlayerHudTracker: ObservableObject {
  weak var surfaceView: NSView?
  var lastPointerScreenLocation: NSPoint = NSEvent.mouseLocation
  var topLeadingHudFrame: CGRect = .zero
  var topTrailingHudFrame: CGRect = .zero
  var bottomHudFrame: CGRect = .zero
  var drawerFrame: CGRect = .zero
  var isHoveringTopHud: Bool = false
  var isHoveringBottomHud: Bool = false
  var isHoveringDrawer: Bool = false
  var menuTrackingDepth: Int = 0
  var isMenuTracking: Bool { menuTrackingDepth > 0 }
  var isFullScreenTransitioning: Bool = false
  var suppressHoverHoldUntilPointerMoves: Bool = true
  var autoHideGeneration: UInt64 = 0

  func anchorPointerToCurrentLocation() {
    lastPointerScreenLocation = NSEvent.mouseLocation
  }

  func resetHoverFlags(suppressUntilPointerMoves: Bool = false) {
    isHoveringTopHud = false
    isHoveringBottomHud = false
    isHoveringDrawer = false
    if suppressUntilPointerMoves {
      suppressHoverHoldUntilPointerMoves = true
    }
    anchorPointerToCurrentLocation()
  }

  func clearHudFrames(clearDrawer: Bool = false) {
    topLeadingHudFrame = .zero
    topTrailingHudFrame = .zero
    bottomHudFrame = .zero
    if clearDrawer {
      drawerFrame = .zero
    }
  }

  func consumeRealPointerMovement(
    screenLocation: NSPoint,
    deltaX: CGFloat,
    deltaY: CGFloat
  ) -> Bool {
    if isFullScreenTransitioning {
      lastPointerScreenLocation = screenLocation
      return false
    }
    let dx = Double(screenLocation.x - lastPointerScreenLocation.x)
    let dy = Double(screenLocation.y - lastPointerScreenLocation.y)
    let movedDistance = hypot(dx, dy)
    let hasDelta = abs(deltaX) >= 1.0 || abs(deltaY) >= 1.0
    guard movedDistance >= 1.5 || hasDelta else {
      return false
    }
    lastPointerScreenLocation = screenLocation
    suppressHoverHoldUntilPointerMoves = false
    return true
  }

  func pointerLocationInViewport(window: NSWindow?) -> CGPoint? {
    guard let win = window, win.isVisible else { return nil }
    let targetView: NSView
    if let surface = surfaceView,
       surface.window === win,
       surface.bounds.width >= 1.0,
       surface.bounds.height >= 1.0 {
      targetView = surface
    } else if let contentView = win.contentView {
      targetView = contentView
    } else {
      return nil
    }
    let windowPoint = win.mouseLocationOutsideOfEventStream
    let local = targetView.convert(windowPoint, from: nil)
    guard targetView.bounds.contains(local) else {
      return nil
    }
    let y = targetView.isFlipped ? local.y : (targetView.bounds.height - local.y)
    return CGPoint(x: local.x, y: y)
  }

  func isPointerHoveringVisibleHud(
    window: NSWindow?,
    hudVisible: Bool,
    drawerOpen: Bool
  ) -> Bool {
    if suppressHoverHoldUntilPointerMoves {
      return false
    }
    if !hudVisible {
      isHoveringTopHud = false
      isHoveringBottomHud = false
    }
    if !drawerOpen {
      isHoveringDrawer = false
    }
    guard hudVisible || drawerOpen else {
      return false
    }

    if let win = window, win.isVisible, win.contentView != nil {
      guard let pt = pointerLocationInViewport(window: win) else {
        isHoveringTopHud = false
        isHoveringBottomHud = false
        isHoveringDrawer = false
        return false
      }
      let expand: CGFloat = -4.0
      let overDrawer = drawerOpen
        && !drawerFrame.isEmpty
        && drawerFrame.insetBy(dx: expand, dy: expand).contains(pt)
      let overTop = hudVisible && (
        (!topLeadingHudFrame.isEmpty && topLeadingHudFrame.insetBy(dx: expand, dy: expand).contains(pt))
        || (!topTrailingHudFrame.isEmpty && topTrailingHudFrame.insetBy(dx: expand, dy: expand).contains(pt))
      )
      let overBottom = hudVisible
        && !bottomHudFrame.isEmpty
        && bottomHudFrame.insetBy(dx: expand, dy: expand).contains(pt)

      isHoveringDrawer = overDrawer
      isHoveringTopHud = overTop
      isHoveringBottomHud = overBottom
      return overDrawer || overTop || overBottom
    }

    return (hudVisible && (isHoveringTopHud || isHoveringBottomHud))
      || (drawerOpen && isHoveringDrawer)
  }
}

@MainActor
private struct MarcoPlayerViewportFrameReporter: ViewModifier {
  let onFrameChanged: @MainActor (CGRect) -> Void

  func body(content: Content) -> some View {
    content.background(
      GeometryReader { geo in
        let frame = geo.frame(in: .named("marcoPlayerViewport"))
        Color.clear
          .onAppear {
            onFrameChanged(frame)
          }
          .onChange(of: frame) { _, newFrame in
            onFrameChanged(newFrame)
          }
      }
    )
  }
}

// MARK: - Top-Right Always-On Clock

@MainActor
private struct MarcoPlayerAlwaysOnClockView: View {
  private static let timeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    return formatter
  }()

  var body: some View {
    TimelineView(.periodic(from: .now, by: 15)) { context in
      HStack(spacing: 5) {
        Image(systemName: "clock")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.76))
        Text(Self.timeFormatter.string(from: context.date))
          .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(Color.white.opacity(0.92))
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(
        Capsule()
          .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
      )
      .shadow(color: Color.black.opacity(0.32), radius: 8, y: 2)
    }
    .allowsHitTesting(false)
  }
}

// MARK: - Interactive Cinema Scrubbing Bar & Compact Telemetry Leaf Views (Zero Parent Redraw)

@MainActor
private struct MarcoPlayerScrubBar: View {
  @ObservedObject var timeline: MarcoPlayerTimelineState
  let chapters: [MarcoBlurayChapter]
  @Binding var isScrubbing: Bool
  let onScrubChanged: @MainActor (Bool, Double) -> Void
  let onSeekCommit: @MainActor (Double) -> Void
  let onInteraction: @MainActor () -> Void
  let onHoverActivity: @MainActor () -> Void

  @State private var isHoveringTrack = false
  @State private var hoverRatio: Double = 0
  @State private var hoverX: CGFloat = 0

  private var safeDuration: Double {
    timeline.duration.isFinite && timeline.duration > 0 ? timeline.duration : 0
  }

  private var activeDisplayTime: Double {
    timeline.isScrubbing ? timeline.scrubTime : timeline.position
  }

  private var elapsedRatio: Double {
    guard safeDuration > 0 else { return 0 }
    return min(1.0, max(0.0, activeDisplayTime / safeDuration))
  }

  private var bufferedRatio: Double {
    guard safeDuration > 0 else { return 0 }
    return min(1.0, max(0.0, timeline.bufferedPosition / safeDuration))
  }

  private var previewTime: Double {
    if timeline.isScrubbing {
      return timeline.scrubTime
    }
    return safeDuration * hoverRatio
  }

  private func chapterTitle(at seconds: Double) -> String? {
    guard !chapters.isEmpty else { return nil }
    var matched: MarcoBlurayChapter?
    for chapter in chapters {
      if chapter.startSec <= seconds + 0.5 {
        matched = chapter
      } else {
        break
      }
    }
    guard let ch = matched else { return nil }
    let trimmed = ch.title.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "章节 \(ch.index + 1)" : trimmed
  }

  var body: some View {
    GeometryReader { proxy in
      let width = max(1.0, proxy.size.width)
      let trackHeight: CGFloat = (isHoveringTrack || timeline.isScrubbing) ? 6.0 : 4.5
      let knobSize: CGFloat = (isHoveringTrack || timeline.isScrubbing) ? 13.5 : 10.0

      ZStack(alignment: .leading) {
        // Tooltip preview above cursor / active thumb
        if safeDuration > 0 && (isHoveringTrack || timeline.isScrubbing) {
          let rawX = timeline.isScrubbing ? CGFloat(elapsedRatio) * width : hoverX
          let clampedX = min(max(44, rawX), max(44, width - 44))
          hoverTooltip(for: previewTime)
            .position(x: clampedX, y: -16)
            .allowsHitTesting(false)
        }

        // Base track
        Capsule()
          .fill(Color.white.opacity(0.22))
          .frame(height: trackHeight)

        // Buffered track
        if bufferedRatio > 0 {
          Capsule()
            .fill(Color.white.opacity(0.38))
            .frame(width: max(0, width * CGFloat(bufferedRatio)), height: trackHeight)
        }

        // Elapsed progress track
        Capsule()
          .fill(
            LinearGradient(
              colors: [Color.accentColor, Color.accentColor.opacity(0.85)],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
          .frame(width: max(0, width * CGFloat(elapsedRatio)), height: trackHeight)

        // Blu-ray chapter tick markers
        if safeDuration > 0 && !chapters.isEmpty {
          ForEach(chapters) { chapter in
            let ratio = min(1.0, max(0.0, chapter.startSec / safeDuration))
            if ratio > 0.005 && ratio < 0.995 {
              RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.88))
                .frame(width: 2.0, height: trackHeight + 3.0)
                .offset(x: width * CGFloat(ratio) - 1.0)
                .allowsHitTesting(false)
            }
          }
        }

        // Draggable thumb knob
        if safeDuration > 0 {
          Circle()
            .fill(Color.white)
            .frame(width: knobSize, height: knobSize)
            .shadow(color: Color.black.opacity(0.42), radius: 4, y: 1)
            .offset(x: max(0, min(width - knobSize, width * CGFloat(elapsedRatio) - knobSize * 0.5)))
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case .active(let location):
          isHoveringTrack = true
          hoverX = location.x
          hoverRatio = min(1.0, max(0.0, Double(location.x / width)))
          onHoverActivity()
        case .ended:
          isHoveringTrack = false
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard safeDuration > 0 else { return }
            let ratio = min(1.0, max(0.0, Double(value.location.x / width)))
            let target = ratio * safeDuration
            if !isScrubbing {
              isScrubbing = true
            }
            hoverX = value.location.x
            hoverRatio = ratio
            onScrubChanged(true, target)
            onInteraction()
          }
          .onEnded { value in
            guard safeDuration > 0 else {
              if isScrubbing {
                isScrubbing = false
              }
              onScrubChanged(false, timeline.position)
              return
            }
            let ratio = min(1.0, max(0.0, Double(value.location.x / width)))
            let target = ratio * safeDuration
            if isScrubbing {
              isScrubbing = false
            }
            onScrubChanged(false, target)
            onSeekCommit(target)
            onInteraction()
          }
      )
      .animation(.easeOut(duration: 0.12), value: isHoveringTrack)
      .animation(.easeOut(duration: 0.12), value: timeline.isScrubbing)
    }
    .frame(height: 22)
  }

  private func hoverTooltip(for seconds: Double) -> some View {
    VStack(spacing: 1) {
      Text(MarcoFormatters.duration(seconds))
        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.white)
      if let chTitle = chapterTitle(at: seconds) {
        Text(chTitle)
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.82))
          .lineLimit(1)
          .frame(maxWidth: 160)
      }
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 4)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .stroke(Color.white.opacity(0.20), lineWidth: 0.7)
    )
    .shadow(color: Color.black.opacity(0.35), radius: 8, y: 3)
  }
}

@MainActor
private struct MarcoPlayerTimeReadoutView: View {
  @ObservedObject var timeline: MarcoPlayerTimelineState

  private var displayedPosition: Double {
    timeline.isScrubbing ? timeline.scrubTime : timeline.position
  }

  var body: some View {
    Text(
      "\(MarcoFormatters.duration(displayedPosition)) / \(MarcoFormatters.duration(timeline.duration))"
    )
    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
    .foregroundStyle(Color.white.opacity(0.9))
    .padding(.leading, 4)
  }
}

@MainActor
private struct MarcoPlayerFpsBadgeView: View {
  @ObservedObject var timeline: MarcoPlayerTimelineState

  var body: some View {
    if !timeline.fpsText.isEmpty {
      Text(timeline.fpsText)
        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.white.opacity(0.88))
        .shadow(color: Color.black.opacity(0.55), radius: 2, y: 1)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Color.black.opacity(0.36), in: Capsule())
        .overlay(
          Capsule()
            .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        )
    }
  }
}

@MainActor
private struct MarcoPlayerLoadingStatusPillView: View {
  @ObservedObject var timeline: MarcoPlayerTimelineState
  let isResolving: Bool
  let isLoading: Bool

  var body: some View {
    HStack(spacing: 10) {
      ProgressView()
        .controlSize(.small)
      VStack(alignment: .leading, spacing: 2) {
        Text(
          isResolving
            ? "正在解析播放地址…"
            : (isLoading ? "正在加载视频流…" : "正在缓冲…")
        )
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Color.white)
        if timeline.cacheSpeedBytesPerSec >= 1024 {
          Text("\(MarcoFormatters.byteSize(Int(timeline.cacheSpeedBytesPerSec)))/s")
            .font(.system(size: 11, design: .rounded).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.72))
        }
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
    )
    .shadow(color: Color.black.opacity(0.42), radius: 18, y: 6)
  }
}

@MainActor
private struct MarcoPlayerSkipTimeMenuView: View {
  @ObservedObject var timeline: MarcoPlayerTimelineState
  let onSetIntro: @MainActor () -> Void
  let onSetOutro: @MainActor () -> Void
  let onClear: @MainActor () -> Void

  var body: some View {
    Menu("片头 / 片尾跳过") {
      Button("将当前位置设为片头（\(MarcoFormatters.duration(timeline.position))）") {
        onSetIntro()
      }
      .disabled(timeline.duration <= 0)

      Button("将剩余时长设为片尾（\(MarcoFormatters.duration(max(0, timeline.duration - timeline.position)))）") {
        onSetOutro()
      }
      .disabled(timeline.duration <= 0 || timeline.position >= timeline.duration)

      Divider()

      Button("清除本片跳过设置") {
        onClear()
      }
    }
  }
}

// MARK: - Quick Danmu Settings Popover

private struct MarcoPlayerDanmuSearchRes: Decodable {
  let candidates: [MarcoDanmuCandidate]
}

@MainActor
private struct MarcoQuickDanmuPopoverView: View {
  @ObservedObject var store: MarcoAppStore
  @ObservedObject var engine: MarcoDanmakuEngine
  let defaultSearchKeyword: String
  let selectedCandidateId: String
  let onApplySettings: @MainActor (MarcoDanmuSettings, Bool) -> Void
  let onSelectCandidate: @MainActor (MarcoDanmuCandidate) -> Void
  let onReloadDanmu: @MainActor () -> Void

  @State private var manualSearchKeyword: String = ""
  @State private var isSearchingCandidates: Bool = false

  private let areaOptions: [(label: String, value: Double)] = [
    ("1/4", 0.25),
    ("半屏", 0.50),
    ("3/4", 0.75),
    ("全屏", 1.0),
  ]

  private let speedOptions: [(label: String, value: Double)] = [
    ("0.75×", 0.75),
    ("1.0×", 1.0),
    ("1.25×", 1.25),
    ("1.5×", 1.5),
  ]

  private var currentSettings: MarcoDanmuSettings {
    engine.settings
  }

  private func mutate(_ immediateSave: Bool = false, _ transform: (inout MarcoDanmuSettings) -> Void) {
    var copy = engine.settings
    transform(&copy)
    onApplySettings(copy, immediateSave)
  }

  private func performManualSearch() {
    let query = manualSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, !isSearchingCandidates else { return }
    isSearchingCandidates = true
    Task { @MainActor in
      defer { isSearchingCandidates = false }
      do {
        let res: MarcoPlayerDanmuSearchRes = try await store.bridge.call(
          "danmuSearchCandidates",
          params: ["keyword": query]
        )
        let msg = res.candidates.isEmpty
          ? "未搜索到「\(query)」相关弹幕"
          : "搜索到 \(res.candidates.count) 个候选弹幕源，请点击绑定"
        engine.updateCandidates(res.candidates, statusMessage: msg)
      } catch {
        engine.statusText = "搜索弹幕失败：\(error.localizedDescription)"
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // Header
      HStack {
        Label("弹幕控制", systemImage: "text.bubble.fill")
          .font(.system(size: 13.5, weight: .semibold))
        Spacer()
        Toggle(
          "",
          isOn: Binding(
            get: { currentSettings.enabled },
            set: { newVal in mutate(true) { $0.enabled = newVal } }
          )
        )
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
      }

      // Status pill
      HStack(spacing: 6) {
        if engine.isLoading {
          ProgressView()
            .controlSize(.mini)
          Text("正在匹配弹幕…")
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        } else {
          VStack(alignment: .leading, spacing: 2) {
            Text(engine.matchedTitle.isEmpty ? "尚未匹配弹幕源" : engine.matchedTitle)
              .font(.system(size: 11.5, weight: .medium))
              .lineLimit(1)
            Text(
              engine.filteredCount > 0
                ? "\(engine.episodeTitle.isEmpty ? "当前集" : engine.episodeTitle) · \(engine.filteredCount) 条弹幕"
                : (engine.statusText.isEmpty ? "请先在偏好设置配置弹弹Play服务器" : engine.statusText)
            )
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        Button {
          onReloadDanmu()
        } label: {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 11.5))
        }
        .buttonStyle(.borderless)
        .help("重新匹配并加载弹幕")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      Divider()

      // Opacity
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("不透明度")
            .font(.system(size: 11.5, weight: .medium))
          Spacer()
          Text("\(Int((currentSettings.opacity * 100).rounded()))%")
            .font(.system(size: 11, design: .rounded).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        Slider(
          value: Binding(
            get: { currentSettings.opacity },
            set: { val in mutate(false) { $0.opacity = val } }
          ),
          in: 0.2...1.0,
          step: 0.05
        )
        .controlSize(.small)
      }

      // Display Area
      VStack(alignment: .leading, spacing: 5) {
        Text("显示区域")
          .font(.system(size: 11.5, weight: .medium))
        HStack(spacing: 6) {
          ForEach(areaOptions, id: \.value) { opt in
            let selected = abs(currentSettings.displayArea - opt.value) < 0.08
            Button {
              mutate(true) { $0.displayArea = opt.value }
            } label: {
              Text(opt.label)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                  selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                  in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      // Speed
      VStack(alignment: .leading, spacing: 5) {
        Text("滚动速度")
          .font(.system(size: 11.5, weight: .medium))
        HStack(spacing: 6) {
          ForEach(speedOptions, id: \.value) { opt in
            let selected = abs(currentSettings.speedMultiplier - opt.value) < 0.08
            Button {
              mutate(true) { $0.speedMultiplier = opt.value }
            } label: {
              Text(opt.label)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                  selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                  in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
          }
        }
      }

      // Font Size
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("字体大小")
            .font(.system(size: 11.5, weight: .medium))
          Spacer()
          Text("\(Int(currentSettings.fontSize.rounded())) pt")
            .font(.system(size: 11, design: .rounded).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        Slider(
          value: Binding(
            get: { currentSettings.fontSize },
            set: { val in mutate(false) { $0.fontSize = val } }
          ),
          in: 14...32,
          step: 1
        )
        .controlSize(.small)
      }

      // Time Offset
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text("时间轴微调")
            .font(.system(size: 11.5, weight: .medium))
          Spacer()
          Text(String(format: "%+.1f 秒", Double(currentSettings.timeOffsetMs) / 1000.0))
            .font(.system(size: 11, design: .rounded).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        HStack(spacing: 6) {
          Button("-0.5s") {
            mutate(true) { $0.timeOffsetMs = max(-30000, $0.timeOffsetMs - 500) }
          }
          .controlSize(.small)

          Slider(
            value: Binding(
              get: { max(-30.0, min(30.0, Double(currentSettings.timeOffsetMs) / 1000.0)) },
              set: { sec in mutate(false) { $0.timeOffsetMs = Int((sec * 1000.0).rounded()) } }
            ),
            in: -30.0...30.0,
            step: 0.5
          )
          .controlSize(.small)

          Button("+0.5s") {
            mutate(true) { $0.timeOffsetMs = min(30000, $0.timeOffsetMs + 500) }
          }
          .controlSize(.small)

          Button("归零") {
            mutate(true) { $0.timeOffsetMs = 0 }
          }
          .controlSize(.small)
          .disabled(currentSettings.timeOffsetMs == 0)
        }
      }

      // Mode Toggles
      HStack(spacing: 10) {
        Toggle(
          "滚动",
          isOn: Binding(
            get: { currentSettings.showScroll },
            set: { val in mutate(true) { $0.showScroll = val } }
          )
        )
        Toggle(
          "顶部",
          isOn: Binding(
            get: { currentSettings.showTop },
            set: { val in mutate(true) { $0.showTop = val } }
          )
        )
        Toggle(
          "底部",
          isOn: Binding(
            get: { currentSettings.showBottom },
            set: { val in mutate(true) { $0.showBottom = val } }
          )
        )
      }
      .toggleStyle(.checkbox)
      .controlSize(.small)

      Divider()

      // Manual Keyword Search & Candidate Switcher
      VStack(alignment: .leading, spacing: 6) {
        Text("手动搜索匹配弹幕")
          .font(.system(size: 11.5, weight: .medium))
        HStack(spacing: 6) {
          TextField("输入片名搜索弹幕…", text: $manualSearchKeyword)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .font(.system(size: 11.5))
            .onSubmit {
              performManualSearch()
            }
          Button {
            performManualSearch()
          } label: {
            if isSearchingCandidates {
              ProgressView()
                .controlSize(.mini)
                .frame(width: 28)
            } else {
              Text("搜索")
                .font(.system(size: 11.5, weight: .medium))
            }
          }
          .controlSize(.small)
          .disabled(
            isSearchingCandidates
              || manualSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          )
        }
      }

      if !engine.candidates.isEmpty {
        VStack(alignment: .leading, spacing: 5) {
          Text("切换匹配番剧 / 影视源（\(engine.candidates.count)）")
            .font(.system(size: 11.5, weight: .medium))
          ScrollView {
            VStack(spacing: 4) {
              ForEach(engine.candidates) { candidate in
                let isSelected = !selectedCandidateId.isEmpty
                  ? (selectedCandidateId == candidate.id)
                  : (candidate.animeId > 0 && engine.selectedAnimeId == candidate.animeId)
                Button {
                  onSelectCandidate(candidate)
                } label: {
                  HStack(spacing: 6) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                      .font(.system(size: 11))
                      .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                      Text(candidate.animeTitle)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                      if !candidate.episodeTitle.isEmpty || !candidate.typeDescription.isEmpty {
                        Text(
                          [candidate.episodeTitle, candidate.typeDescription]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        )
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                      }
                    }
                    Spacer(minLength: 0)
                  }
                  .padding(.horizontal, 8)
                  .padding(.vertical, 5)
                  .background(
                    isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                  )
                }
                .buttonStyle(.plain)
              }
            }
          }
          .frame(maxHeight: 132)
        }
      }

      Divider()

      HStack {
        Spacer()
        Button("更多弹幕偏好设置…") {
          MarcoPreferencesWindowController.shared.show(store: store, pane: .danmaku)
        }
        .buttonStyle(.link)
        .font(.system(size: 11.5))
      }
    }
    .padding(14)
    .frame(width: 318)
    .onAppear {
      if manualSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let initial = engine.matchedTitle.isEmpty ? defaultSearchKeyword : engine.matchedTitle
        manualSearchKeyword = initial.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
  }
}

// MARK: - Right Slide-Over Episodes / Live Channels Drawer

@MainActor
private struct MarcoPlayerDrawerView: View {
  let isLive: Bool
  let episodes: [MarcoEpisode]
  let activeEpisodeIndex: Int
  let liveChannels: [MarcoLiveChannel]
  let activeLiveChannelIndex: Int
  let currentLiveStreams: [MarcoEpisode]
  let activeLiveStreamIndex: Int
  @Binding var descending: Bool
  @Binding var searchText: String
  let onSelectEpisode: @MainActor (Int) -> Void
  let onSelectLiveChannel: @MainActor (Int) -> Void
  let onSelectLiveStream: @MainActor (Int) -> Void
  let onClose: @MainActor () -> Void

  private var filteredVodEpisodes: [(index: Int, episode: MarcoEpisode)] {
    let indexed = episodes.enumerated().map { (index: $0.offset, episode: $0.element) }
    let ordered = descending ? Array(indexed.reversed()) : indexed
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return ordered }
    return ordered.filter { item in
      item.episode.name.localizedCaseInsensitiveContains(trimmed)
        || "\(item.index + 1)".contains(trimmed)
    }
  }

  private var filteredLiveChannels: [(index: Int, channel: MarcoLiveChannel)] {
    let indexed = liveChannels.enumerated().map { (index: $0.offset, channel: $0.element) }
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return indexed }
    return indexed.filter { item in
      item.channel.name.localizedCaseInsensitiveContains(trimmed)
        || item.channel.group.localizedCaseInsensitiveContains(trimmed)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      // Header
      HStack(spacing: 8) {
        Image(systemName: isLive ? "dot.radiowaves.left.and.right" : "list.bullet.rectangle")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.9))
        Text(isLive ? "直播频道（\(liveChannels.count)）" : "选集列表（\(episodes.count)）")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(Color.white)
        Spacer()

        if !isLive && episodes.count > 1 {
          Button {
            descending.toggle()
          } label: {
            HStack(spacing: 3) {
              Image(systemName: descending ? "arrow.down" : "arrow.up")
                .font(.system(size: 10.5, weight: .semibold))
              Text(descending ? "倒序" : "正序")
                .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.white.opacity(0.12), in: Capsule())
          }
          .buttonStyle(.plain)
          .help("切换选集正序/倒序")
        }

        Button {
          onClose()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.82))
            .frame(width: 24, height: 24)
            .background(Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 14)
      .padding(.top, 14)
      .padding(.bottom, 10)

      // Search Bar
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11.5))
          .foregroundStyle(Color.white.opacity(0.6))
        TextField(
          "",
          text: $searchText,
          prompt: Text(isLive ? "搜索频道或分组…" : "搜索剧集名称或集数…")
            .foregroundColor(Color.white.opacity(0.45))
        )
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .foregroundStyle(Color.white)
        if !searchText.isEmpty {
          Button {
            searchText = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(Color.white.opacity(0.6))
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6.5)
      .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .padding(.horizontal, 14)
      .padding(.bottom, 10)

      // Live backup stream pills for current channel
      if isLive && currentLiveStreams.count > 1 {
        VStack(alignment: .leading, spacing: 6) {
          Text("当前频道线路")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.65))
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(Array(currentLiveStreams.enumerated()), id: \.offset) { idx, stream in
                let active = (idx == activeLiveStreamIndex)
                Button {
                  onSelectLiveStream(idx)
                } label: {
                  Text(stream.name.isEmpty ? "线路 \(idx + 1)" : stream.name)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                      active ? Color.accentColor : Color.white.opacity(0.12),
                      in: Capsule()
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
      }

      Divider()
        .overlay(Color.white.opacity(0.12))

      // Scrollable List
      ScrollViewReader { scrollProxy in
        ScrollView {
          LazyVStack(spacing: 5) {
            if isLive {
              if filteredLiveChannels.isEmpty {
                emptyDrawerHint("未找到匹配的直播频道")
              } else {
                ForEach(filteredLiveChannels, id: \.index) { entry in
                  let active = (entry.index == activeLiveChannelIndex)
                  liveChannelRow(entry.channel, index: entry.index, isActive: active)
                    .id(entry.index)
                }
              }
            } else {
              if filteredVodEpisodes.isEmpty {
                emptyDrawerHint("未找到匹配的剧集")
              } else {
                ForEach(filteredVodEpisodes, id: \.index) { entry in
                  let active = (entry.index == activeEpisodeIndex)
                  episodeRow(entry.episode, index: entry.index, isActive: active)
                    .id(entry.index)
                }
              }
            }
          }
          .padding(12)
        }
        .onAppear {
          let targetId = isLive ? activeLiveChannelIndex : activeEpisodeIndex
          Task { @MainActor in
            scrollProxy.scrollTo(targetId, anchor: .center)
          }
        }
      }
    }
    .frame(width: 300)
    .frame(maxHeight: .infinity)
    .background(.ultraThinMaterial)
    .background(Color.black.opacity(0.42))
    .overlay(alignment: .leading) {
      Rectangle()
        .fill(Color.white.opacity(0.14))
        .frame(width: 0.8)
    }
    .shadow(color: Color.black.opacity(0.45), radius: 22, x: -6)
  }

  private func episodeRow(_ ep: MarcoEpisode, index: Int, isActive: Bool) -> some View {
    Button {
      onSelectEpisode(index)
    } label: {
      HStack(spacing: 9) {
        if isActive {
          Image(systemName: "waveform")
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(Color.accentColor)
            .frame(width: 22)
        } else {
          Text("\(index + 1)")
            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(width: 22)
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(ep.name.isEmpty ? "第 \(index + 1) 集" : ep.name)
            .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
            .foregroundStyle(Color.white.opacity(isActive ? 1.0 : 0.88))
            .lineLimit(1)
          if !ep.cloudProvider.isEmpty {
            Text(ep.cloudProvider.uppercased())
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(Color.accentColor.opacity(0.95))
          }
        }

        Spacer(minLength: 0)

        if isActive {
          Text("播放中")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.85), in: Capsule())
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        isActive ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.06),
        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke(isActive ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
  }

  private func liveChannelRow(_ channel: MarcoLiveChannel, index: Int, isActive: Bool) -> some View {
    Button {
      onSelectLiveChannel(index)
    } label: {
      HStack(spacing: 9) {
        Circle()
          .fill(liveHealthColor(channel.health))
          .frame(width: 7, height: 7)

        VStack(alignment: .leading, spacing: 2) {
          Text(channel.name.isEmpty ? "频道 \(index + 1)" : channel.name)
            .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
            .foregroundStyle(Color.white.opacity(isActive ? 1.0 : 0.88))
            .lineLimit(1)
          HStack(spacing: 6) {
            if !channel.group.isEmpty {
              Text(channel.group)
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.58))
                .lineLimit(1)
            }
            if let latency = channel.latencyMs, latency > 0 {
              Text("\(latency) ms")
                .font(.system(size: 10, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.55))
            }
          }
        }

        Spacer(minLength: 0)

        if isActive {
          Image(systemName: "waveform")
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(Color.accentColor)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        isActive ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.06),
        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke(isActive ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
  }

  private func liveHealthColor(_ health: String) -> Color {
    switch health.lowercased() {
    case "fast": return .green
    case "smooth": return .blue
    case "slow": return .orange
    case "unreachable": return .red
    default: return Color.white.opacity(0.4)
    }
  }

  private func emptyDrawerHint(_ message: String) -> some View {
    Text(message)
      .font(.system(size: 12))
      .foregroundStyle(Color.white.opacity(0.55))
      .frame(maxWidth: .infinity)
      .padding(.vertical, 36)
  }
}

private struct MarcoDanmuSessionPayloadBuilder: Encodable {
  let sessionId: String
  let matchedTitle: String
  let episodeTitle: String
  let totalCount: Int
  let comments: [MarcoDanmuComment]
  let candidates: [MarcoDanmuCandidate]

  func build() -> MarcoDanmuSessionPayload? {
    guard let data = try? JSONEncoder().encode(self) else { return nil }
    return try? JSONDecoder().decode(MarcoDanmuSessionPayload.self, from: data)
  }
}

// MARK: - Main Native Cinema Player View

@MainActor
struct MarcoNativePlayerView: View {
  @ObservedObject var store: MarcoAppStore
  let request: MarcoPlaybackRequest

  @StateObject private var controller = MarcoPlayerController()
  @StateObject private var danmakuEngine = MarcoDanmakuEngine()
  @StateObject private var keyMonitor = MarcoKeyMonitorHolder()
  @StateObject private var topInsetObserver = MarcoWindowTopInsetObserver()
  @StateObject private var hudTracker = MarcoPlayerHudTracker()

  @State private var episodeIndex: Int
  @State private var liveChannelIndex: Int
  @State private var liveStreamIndex: Int
  @State private var reloadToken: Int = 0
  @State private var activeSessionId: String = ""
  @State private var isInitialLoadForRequest: Bool = true
  @State private var isResolving: Bool = true
  @State private var didTeardown: Bool = false

  @State private var viewportSize: CGSize = .zero
  @State private var isFullScreen: Bool = false
  @State private var isScrubbing: Bool = false
  @State private var drawerSearchText: String = ""
  @State private var episodesDescending: Bool = false
  @State private var selectedDanmuCandidateId: String = ""
  @State private var prebufferedEpisodeIndex: Int? = nil

  @State private var hudAutoHideTask: Task<Void, Never>?
  @State private var danmuLoadTask: Task<Void, Never>?
  @State private var danmuSettingsSaveTask: Task<Void, Never>?

  private static let speedPresets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
  private static let sleepTimerOptions: [Int] = [15, 30, 45, 60, 90]
  private static let bottomBarSubtitleLiftHeight: CGFloat = 112

  init(store: MarcoAppStore, request: MarcoPlaybackRequest) {
    self.store = store
    self.request = request
    let clampedEp = max(0, min(request.initialEpisodeIndex, max(0, request.episodes.count - 1)))
    let clampedCh = max(0, min(request.initialLiveChannelIndex, max(0, request.liveChannels.count - 1)))
    let initialStreamCount: Int
    if request.isLive {
      if !request.liveChannels.isEmpty {
        let ch = request.liveChannels[clampedCh]
        if !ch.streams.isEmpty {
          initialStreamCount = ch.streams.count
        } else if !ch.urls.isEmpty {
          initialStreamCount = ch.urls.count
        } else {
          initialStreamCount = request.episodes.count
        }
      } else {
        initialStreamCount = request.episodes.count
      }
    } else {
      initialStreamCount = 0
    }
    let clampedStream = request.isLive
      ? max(0, min(request.initialEpisodeIndex, max(0, initialStreamCount - 1)))
      : 0
    _episodeIndex = State(initialValue: clampedEp)
    _liveChannelIndex = State(initialValue: clampedCh)
    _liveStreamIndex = State(initialValue: clampedStream)
  }

  // MARK: - Derived Active Playback Metadata

  private var isCurrentLive: Bool {
    request.isLive
  }

  private var currentLiveChannel: MarcoLiveChannel? {
    guard request.isLive, !request.liveChannels.isEmpty else { return nil }
    let idx = max(0, min(liveChannelIndex, request.liveChannels.count - 1))
    return request.liveChannels[idx]
  }

  private var currentLiveStreams: [MarcoEpisode] {
    guard request.isLive else { return [] }
    if let ch = currentLiveChannel {
      if !ch.streams.isEmpty {
        return ch.streams
      }
      if !ch.urls.isEmpty {
        return ch.urls.enumerated().map { idx, url in
          MarcoEpisode(name: "线路 \(idx + 1)", url: url)
        }
      }
    }
    return request.episodes
  }

  private var currentEpisode: MarcoEpisode? {
    if request.isLive {
      let streams = currentLiveStreams
      guard !streams.isEmpty else { return nil }
      let idx = max(0, min(liveStreamIndex, streams.count - 1))
      return streams[idx]
    }
    guard !request.episodes.isEmpty else { return nil }
    let idx = max(0, min(episodeIndex, request.episodes.count - 1))
    return request.episodes[idx]
  }

  private var currentDisplayTitle: String {
    if request.isLive, let ch = currentLiveChannel, !ch.name.isEmpty {
      return ch.name
    }
    return request.title.isEmpty ? "正在播放" : request.title
  }

  private var currentEpisodeDisplayName: String {
    if request.isLive {
      if let ep = currentEpisode, !ep.name.isEmpty {
        return ep.name
      }
      return "直播流"
    }
    if let resolvedTitle = controller.currentResolution?.episodeTitle, !resolvedTitle.isEmpty {
      return resolvedTitle
    }
    if let ep = currentEpisode, !ep.name.isEmpty {
      return ep.name
    }
    return "第 \(episodeIndex + 1) 集"
  }

  private var currentLineDisplayName: String {
    if request.isLive {
      if let ch = currentLiveChannel, !ch.group.isEmpty {
        return ch.group
      }
      return request.lineName.isEmpty ? "电视直播" : request.lineName
    }
    if let resolvedLine = controller.currentResolution?.lineName, !resolvedLine.isEmpty {
      return resolvedLine
    }
    return request.lineName
  }

  private var canSwitchItems: Bool {
    if request.isLive {
      return request.liveChannels.count > 1
    }
    return request.episodes.count > 1
  }

  private var hasPreviousItem: Bool {
    if request.isLive {
      return liveChannelIndex > 0
    }
    return episodeIndex > 0
  }

  private var hasNextItem: Bool {
    if request.isLive {
      return liveChannelIndex + 1 < request.liveChannels.count
    }
    return episodeIndex + 1 < request.episodes.count
  }

  private var playbackTaskKey: String {
    "\(request.id)|\(liveChannelIndex)|\(episodeIndex)|\(liveStreamIndex)|\(reloadToken)"
  }

  private var activePlayerWindow: NSWindow? {
    store.mainWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
  }

  private var activeVideoSyncMode: MarcoVideoSyncMode {
    MarcoVideoSyncMode(rawValue: store.settings.macosVideoSyncMode) ?? .auto
  }

  private var activeVideoSyncTscale: MarcoVideoSyncTscale {
    MarcoVideoSyncTscale(rawValue: store.settings.macosVideoSyncTscale) ?? .oversample
  }

  // MARK: - Body

  var body: some View {
    withWindowAndMenuNotificationModifiers(
      withStoreAndWindowModifiers(
        withPlaybackClockModifiers(
          withLifecycleAndHudModifiers(playerViewportContent)
        )
      )
    )
  }

  private var playerViewportContent: some View {
    GeometryReader { proxy in
      ZStack {
        Color.black
          .ignoresSafeArea()

        // 1. Native Hardware Video Surface (libmpv OpenGL/VideoToolbox OR AVPlayerView Fallback)
        videoSurfaceLayer
          .ignoresSafeArea()

        // 2. High-Framerate ProMotion Danmaku Canvas Layer (VOD only, lock-free atomic clock sync)
        if !isCurrentLive {
          MarcoDanmakuCanvasView(
            engine: danmakuEngine,
            isPlaying: controller.isPlaying && !controller.isBuffering && !isScrubbing,
            hudVisible: controller.hudVisible,
            clockProvider: { [clock = controller.playbackClock] in
              clock.interpolatedPosition()
            }
          )
          .ignoresSafeArea()
        }

        // 3–7. Animated HUD / Status / Drawer Overlays (isolated from videoSurfaceLayer CAOpenGLLayer!)
        ZStack {
          // 3. Soft Readability Gradient Scrims when HUD visible
          if controller.hudVisible {
            hudGradientScrims
              .transition(.opacity)
          }

          // 4. Top-Right Always-On Clock (visible even when HUD hides!)
          if store.settings.playerAlwaysShowClock {
            alwaysOnClockOverlay
          }

          // 5. Center Loading / Buffering / Error & Transient Action Feedback Pill
          centerStatusAndFeedbackOverlay

          // 6. Top Floating Bar & Bottom Floating HUD Capsule + Skip Intro/Outro Pill
          floatingHudBarsOverlay

          // 7. Right Slide-Over Episodes / Live Channels Drawer
          if controller.isEpisodesDrawerOpen {
            episodesDrawerOverlay
          }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.hudVisible)
        .animation(.easeInOut(duration: 0.22), value: controller.isEpisodesDrawerOpen)
        .animation(.easeInOut(duration: 0.18), value: controller.skipCountdownLabel != nil)
        .animation(.easeInOut(duration: 0.16), value: controller.statusHint)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
      .coordinateSpace(name: "marcoPlayerViewport")
      .onAppear {
        viewportSize = proxy.size
        syncFullScreenFlag()
        controller.updateSubtitleLift(
          viewportSize: proxy.size,
          hudVisible: controller.hudVisible,
          bottomBarHeight: Self.bottomBarSubtitleLiftHeight
        )
      }
      .onChange(of: proxy.size) { _, newSize in
        viewportSize = newSize
        controller.updateSubtitleLift(
          viewportSize: newSize,
          hudVisible: controller.hudVisible,
          bottomBarHeight: Self.bottomBarSubtitleLiftHeight
        )
      }
    }
  }

  private var alwaysOnClockOverlay: some View {
    VStack {
      HStack {
        Spacer()
        MarcoPlayerAlwaysOnClockView()
          .padding(
            .top,
            controller.hudVisible
              ? (topInsetObserver.topBarTopPadding + 52)
              : max(topInsetObserver.topBarTopPadding - 6, 20)
          )
          .padding(.trailing, controller.isEpisodesDrawerOpen ? 318 : 26)
      }
      Spacer()
    }
    .allowsHitTesting(false)
  }

  private var floatingHudBarsOverlay: some View {
    VStack(spacing: 0) {
      if controller.hudVisible {
        topFloatingHudBar
          .padding(.top, topInsetObserver.topBarTopPadding)
          .padding(.horizontal, 26)
          .padding(.trailing, controller.isEpisodesDrawerOpen ? 304 : 0)
          .allowsHitTesting(controller.hudVisible)
          .transition(.move(edge: .top).combined(with: .opacity))
      }

      Spacer(minLength: 0)

      if let skipLabel = controller.skipCountdownLabel {
        skipCountdownPill(label: skipLabel, remaining: controller.skipCountdownRemaining)
          .padding(.bottom, controller.hudVisible ? 12 : 28)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }

      if controller.hudVisible {
        bottomFloatingHudCapsule
          .padding(.horizontal, 20)
          .padding(.bottom, 18)
          .padding(.trailing, controller.isEpisodesDrawerOpen ? 304 : 0)
          .allowsHitTesting(controller.hudVisible)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
  }

  private var episodesDrawerOverlay: some View {
    HStack(spacing: 0) {
      Spacer(minLength: 0)
      MarcoPlayerDrawerView(
        isLive: isCurrentLive,
        episodes: request.episodes,
        activeEpisodeIndex: episodeIndex,
        liveChannels: request.liveChannels,
        activeLiveChannelIndex: liveChannelIndex,
        currentLiveStreams: currentLiveStreams,
        activeLiveStreamIndex: liveStreamIndex,
        descending: $episodesDescending,
        searchText: $drawerSearchText,
        onSelectEpisode: { idx in
          switchToVodEpisode(idx)
        },
        onSelectLiveChannel: { idx in
          switchToLiveChannel(idx)
        },
        onSelectLiveStream: { idx in
          switchToLiveStream(idx)
        },
        onClose: {
          controller.isEpisodesDrawerOpen = false
          hudTracker.isHoveringDrawer = false
          hudTracker.drawerFrame = .zero
          revealHudAndScheduleAutoHide()
        }
      )
      .modifier(MarcoPlayerViewportFrameReporter { frame in
        hudTracker.drawerFrame = frame
      })
      .onHover { hovering in
        handleHudRegionHoverChanged("drawer", hovering: hovering)
      }
    }
    .transition(.move(edge: .trailing).combined(with: .opacity))
    .zIndex(30)
  }

  private func withLifecycleAndHudModifiers<Content: View>(_ content: Content) -> some View {
    content
      .onAppear {
        setupControllerAndMonitors()
      }
      .onDisappear {
        topInsetObserver.detach()
        performFinalTeardown()
      }
      .task(id: playbackTaskKey) {
        await resolveAndOpenCurrentSelection()
      }
      .onChange(of: controller.hudVisible) { _, visible in
        controller.setTimelinePublishingActive(visible)
        controller.updateSubtitleLift(
          viewportSize: viewportSize,
          hudVisible: visible,
          bottomBarHeight: Self.bottomBarSubtitleLiftHeight
        )
        if !visible {
          hudTracker.isHoveringTopHud = false
          hudTracker.isHoveringBottomHud = false
          hudTracker.clearHudFrames(clearDrawer: false)
        }
      }
      .onChange(of: controller.isEpisodesDrawerOpen) { _, open in
        if open {
          cancelHudAutoHide()
        } else {
          hudTracker.isHoveringDrawer = false
          hudTracker.drawerFrame = .zero
          scheduleHudAutoHide()
        }
      }
      .onChange(of: controller.hasFirstFrame) { _, ready in
        if ready && controller.isPlaying && controller.hudVisible && hudAutoHideTask == nil {
          scheduleHudAutoHide()
        }
      }
  }

  private func withPlaybackClockModifiers<Content: View>(_ content: Content) -> some View {
    content
      .onChange(of: controller.isPlaying) { _, playing in
        if playing {
          scheduleHudAutoHide()
        } else {
          danmakuEngine.notifyClockDiscontinuity()
          cancelHudAutoHide()
          controller.hudVisible = true
          NSCursor.setHiddenUntilMouseMoves(false)
        }
      }
      .onChange(of: controller.isBuffering) { _, _ in
        danmakuEngine.notifyClockDiscontinuity()
      }
      .onChange(of: isScrubbing) { _, scrubbing in
        danmakuEngine.notifyClockDiscontinuity()
        if scrubbing {
          cancelHudAutoHide()
        } else {
          scheduleHudAutoHide()
        }
      }
  }

  private func withStoreAndWindowModifiers<Content: View>(_ content: Content) -> some View {
    content
      .onChange(of: store.danmuSettings) { _, updated in
        danmakuEngine.updateSettings(updated)
      }
      .onChange(of: store.displayRefreshInfo.refreshRateHz) { _, _ in
        controller.applyVideoSync(
          mode: activeVideoSyncMode,
          tscale: activeVideoSyncTscale,
          displayInfo: store.displayRefreshInfo
        )
      }
      .onChange(of: episodesDescending) { _, desc in
        if store.settings.episodesDescending != desc {
          Task {
            await store.updateSettings(["episodesDescending": desc])
          }
        }
      }
      .onChange(of: controller.isDanmuPopoverOpen) { _, open in
        if open {
          cancelHudAutoHide()
        } else {
          hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
          scheduleHudAutoHide()
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MarcoPlayerCommand"))) { note in
        guard let cmd = note.userInfo?["command"] as? String else { return }
        handlePlayerMenuCommand(cmd)
      }
      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MarcoVideoSkipUpdated"))) { note in
        handleVideoSkipUpdatedNotification(note)
      }
      .environment(\.colorScheme, .dark)
  }

  private func withWindowAndMenuNotificationModifiers<Content: View>(_ content: Content) -> some View {
    content
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
        handleWindowWillEnterFullScreen(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
        handleWindowDidEnterFullScreen(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
        handleWindowWillExitFullScreen(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
        handleWindowDidExitFullScreen(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
        handleWindowDidBecomeKey(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
        handleWindowDidResignKey(note)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
        handleMenuDidBeginTracking()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
        handleMenuDidEndTracking()
      }
  }

  // MARK: - Video Surface Layer

  @ViewBuilder
  private var videoSurfaceLayer: some View {
    switch controller.backendKind {
    case .libmpv:
      MarcoMpvSurfaceRepresentable(
        hostView: controller.mpvHostView,
        hudTracker: hudTracker,
        onMouseMoved: { screenLoc, dx, dy in
          handleSurfacePointerMoved(screenLocation: screenLoc, deltaX: dx, deltaY: dy)
        },
        onSingleClick: {
          handleSurfaceSingleClick()
        },
        onScrollVolume: { delta in
          handleScrollWheelVolume(delta: delta)
        },
        onDoubleClick: {
          toggleWindowFullScreen()
        }
      )
    case .mdkMetal:
      MarcoMdkSurfaceRepresentable(
        hostView: controller.mdkHostView,
        hudTracker: hudTracker,
        onMouseMoved: { screenLoc, dx, dy in
          handleSurfacePointerMoved(screenLocation: screenLoc, deltaX: dx, deltaY: dy)
        },
        onSingleClick: {
          handleSurfaceSingleClick()
        },
        onScrollVolume: { delta in
          handleScrollWheelVolume(delta: delta)
        },
        onDoubleClick: {
          toggleWindowFullScreen()
        }
      )
    case .avPlayer:
      MarcoAVPlayerSurfaceRepresentable(
        player: controller.fallbackAVPlayer,
        videoGravity: controller.avVideoGravity,
        hudTracker: hudTracker,
        onMouseMoved: { screenLoc, dx, dy in
          handleSurfacePointerMoved(screenLocation: screenLoc, deltaX: dx, deltaY: dy)
        },
        onSingleClick: {
          handleSurfaceSingleClick()
        },
        onScrollVolume: { delta in
          handleScrollWheelVolume(delta: delta)
        },
        onDoubleClick: {
          toggleWindowFullScreen()
        }
      )
    }
  }

  // MARK: - Scrims & Center Status Overlays

  private var hudGradientScrims: some View {
    VStack(spacing: 0) {
      LinearGradient(
        stops: [
          .init(color: Color.black.opacity(0.72), location: 0.0),
          .init(color: Color.black.opacity(0.36), location: 0.52),
          .init(color: Color.clear, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: max(150, topInsetObserver.topBarTopPadding + 104))

      Spacer(minLength: 0)

      LinearGradient(
        colors: [Color.clear, Color.black.opacity(0.72)],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: 158)
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }

  @ViewBuilder
  private var centerStatusAndFeedbackOverlay: some View {
    ZStack {
      if let errMsg = controller.errorMessage, !errMsg.isEmpty {
        errorCardView(message: errMsg)
      } else if isResolving || controller.isLoading || controller.isBuffering {
        loadingStatusPill
          .allowsHitTesting(false)
      }

      if let hint = controller.statusHint, !hint.isEmpty, controller.errorMessage == nil {
        VStack {
          HStack(spacing: 7) {
            Image(systemName: iconNameForStatusHint(hint))
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.92))
            Text(hint)
              .font(.system(size: 13, weight: .semibold, design: .rounded))
              .foregroundStyle(Color.white)
              .lineLimit(1)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 9)
          .background(.ultraThinMaterial, in: Capsule())
          .overlay(
            Capsule()
              .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
          )
          .shadow(color: Color.black.opacity(0.36), radius: 14, y: 4)
          .padding(.top, max(96, topInsetObserver.topBarTopPadding + 62))

          Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
      }
    }
  }

  private var loadingStatusPill: some View {
    MarcoPlayerLoadingStatusPillView(
      timeline: controller.timelineState,
      isResolving: isResolving,
      isLoading: controller.isLoading
    )
  }

  private func errorCardView(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 30))
        .foregroundStyle(Color.orange)

      Text("无法播放当前视频")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Color.white)

      Text(message)
        .font(.system(size: 12.5))
        .foregroundStyle(Color.white.opacity(0.78))
        .multilineTextAlignment(.center)
        .lineLimit(4)
        .frame(maxWidth: 360)

      HStack(spacing: 10) {
        Button {
          reloadCurrentSelection()
        } label: {
          Label("重试", systemImage: "arrow.clockwise")
            .font(.system(size: 12.5, weight: .semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)

        if isCurrentLive && currentLiveStreams.count > 1 {
          Button {
            let nextStream = (liveStreamIndex + 1) % currentLiveStreams.count
            switchToLiveStream(nextStream)
          } label: {
            Label("切换备用线路", systemImage: "arrow.triangle.2.circlepath")
              .font(.system(size: 12.5, weight: .medium))
          }
          .buttonStyle(.bordered)
          .controlSize(.regular)
        }

        Button {
          closePlayer()
        } label: {
          Text("返回")
            .font(.system(size: 12.5, weight: .medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
      }
    }
    .padding(.horizontal, 26)
    .padding(.vertical, 22)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .stroke(Color.white.opacity(0.18), lineWidth: 0.9)
    )
    .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
  }

  private func skipCountdownPill(label: String, remaining: Int) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "forward.end.fill")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color.accentColor)
      Text("\(label)（\(remaining)s）")
        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.white)

      Button("立即跳过") {
        controller.triggerSkipNow()
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.small)

      Button("取消") {
        controller.cancelSkipCountdown()
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(
      Capsule()
        .stroke(Color.white.opacity(0.20), lineWidth: 0.8)
    )
    .shadow(color: Color.black.opacity(0.38), radius: 14, y: 4)
  }

  // MARK: - Top Floating HUD (Frameless 3-Tier Cinema Hierarchy)

  private var topFloatingHudBar: some View {
    HStack(alignment: .top, spacing: 14) {
      // Tier 3: Standalone Left Back Capsule
      Button {
        closePlayer()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "chevron.left")
            .font(.system(size: 13, weight: .bold))
          Text("返回")
            .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(Color.white.opacity(0.95))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(topHudCapsuleBackground(isActive: false, rimOpacity: 0.22))
      }
      .buttonStyle(.plain)
      .fixedSize()
      .help("退出播放器 (Esc)")
      .modifier(MarcoPlayerViewportFrameReporter { frame in
        hudTracker.topLeadingHudFrame = frame
      })
      .onHover { hovering in
        handleHudRegionHoverChanged("top", hovering: hovering)
      }

      // Tier 1 & Tier 2: Direct Frameless Title + Episode + Line + Spec Badges
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
          Text(currentDisplayTitle)
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(Color.white)
            .shadow(color: Color.black.opacity(0.75), radius: 8, y: 2)
            .lineLimit(1)

          if !currentEpisodeDisplayName.isEmpty {
            Text(currentEpisodeDisplayName)
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.84))
              .shadow(color: Color.black.opacity(0.68), radius: 6, y: 1.5)
              .lineLimit(1)
          }

          if !currentLineDisplayName.isEmpty {
            Text(currentLineDisplayName)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.84))
              .shadow(color: Color.black.opacity(0.55), radius: 2, y: 1)
              .lineLimit(1)
              .padding(.horizontal, 7.5)
              .padding(.vertical, 2.5)
              .background(Color.black.opacity(0.34), in: Capsule())
              .overlay(
                Capsule()
                  .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
              )
          }
        }

        specBadgesRow
      }
      .padding(.top, 2)

      Spacer(minLength: 12)

      // Tier 3: Standalone Independent Floating Action Buttons
      HStack(spacing: 9) {
        if !isCurrentLive {
          // Independent 36x36 Danmaku Toggle Circle
          Button {
            toggleDanmakuEnabled()
          } label: {
            Image(systemName: danmakuEngine.settings.enabled ? "text.bubble.fill" : "text.bubble")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(danmakuEngine.settings.enabled ? Color.white : Color.white.opacity(0.88))
              .frame(width: 36, height: 36)
              .background(topHudCircleBackground(isActive: danmakuEngine.settings.enabled))
          }
          .buttonStyle(.plain)
          .help("开关弹幕 (D)")

          // Independent 36pt Danmaku Settings Capsule Popover
          Button {
            controller.isDanmuPopoverOpen.toggle()
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .semibold))
              if danmakuEngine.filteredCount > 0 {
                Text("\(danmakuEngine.filteredCount)")
                  .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
              }
            }
            .foregroundStyle(controller.isDanmuPopoverOpen ? Color.white : Color.white.opacity(0.90))
            .padding(.horizontal, danmakuEngine.filteredCount > 0 ? 12 : 11)
            .frame(minWidth: 36, minHeight: 36, maxHeight: 36)
            .background(topHudCapsuleBackground(isActive: controller.isDanmuPopoverOpen))
          }
          .buttonStyle(.plain)
          .help("弹幕外观、偏移与片源匹配设置")
          .popover(isPresented: $controller.isDanmuPopoverOpen, arrowEdge: .bottom) {
            MarcoQuickDanmuPopoverView(
              store: store,
              engine: danmakuEngine,
              defaultSearchKeyword: currentDisplayTitle,
              selectedCandidateId: selectedDanmuCandidateId,
              onApplySettings: { updated, immediate in
                applyDanmuSettings(updated, immediateSave: immediate)
              },
              onSelectCandidate: { candidate in
                selectDanmuCandidate(candidate)
              },
              onReloadDanmu: {
                reloadDanmu(animeIdOverride: nil)
              }
            )
          }
        } else if currentLiveStreams.count > 1 {
          // Independent 36pt Live Stream Route Selector Capsule
          Menu {
            ForEach(Array(currentLiveStreams.enumerated()), id: \.offset) { idx, stream in
              Button {
                switchToLiveStream(idx)
              } label: {
                HStack {
                  Text(stream.name.isEmpty ? "线路 \(idx + 1)" : stream.name)
                  if idx == liveStreamIndex {
                    Image(systemName: "checkmark")
                  }
                }
              }
            }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 12, weight: .semibold))
              Text("线路 \(liveStreamIndex + 1)/\(currentLiveStreams.count)")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(Color.white.opacity(0.92))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(topHudCapsuleBackground(isActive: false))
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }

        // Independent 36pt Episodes / Live Channels Drawer Capsule
        if canSwitchItems || (!isCurrentLive && !request.episodes.isEmpty) || (isCurrentLive && !request.liveChannels.isEmpty) {
          Button {
            controller.isEpisodesDrawerOpen.toggle()
            revealHudAndScheduleAutoHide()
          } label: {
            HStack(spacing: 5) {
              Image(systemName: isCurrentLive ? "list.bullet.below.rectangle" : "list.bullet.rectangle")
                .font(.system(size: 13, weight: .semibold))
              Text(isCurrentLive ? "频道" : "选集")
                .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(controller.isEpisodesDrawerOpen ? Color.white : Color.white.opacity(0.92))
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(topHudCapsuleBackground(isActive: controller.isEpisodesDrawerOpen))
          }
          .buttonStyle(.plain)
          .help(isCurrentLive ? "展开/收起直播频道列表" : "展开/收起选集列表")
        }

        // Independent 36x36 Fullscreen Toggle Circle
        Button {
          toggleWindowFullScreen()
        } label: {
          Image(
            systemName: isFullScreen
              ? "arrow.down.right.and.arrow.up.left"
              : "arrow.up.left.and.arrow.down.right"
          )
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.92))
          .frame(width: 36, height: 36)
          .background(topHudCircleBackground(isActive: false))
        }
        .buttonStyle(.plain)
        .help(isFullScreen ? "退出全屏 (F)" : "进入全屏 (F)")
      }
      .fixedSize()
      .modifier(MarcoPlayerViewportFrameReporter { frame in
        hudTracker.topTrailingHudFrame = frame
      })
      .onHover { hovering in
        handleHudRegionHoverChanged("top", hovering: hovering)
      }
    }
  }

  private func topHudCircleBackground(isActive: Bool = false) -> some View {
    Circle()
      .fill(.ultraThinMaterial)
      .overlay(
        Circle()
          .fill(isActive ? Color.accentColor.opacity(0.28) : Color.clear)
      )
      .overlay(
        Circle()
          .stroke(
            isActive ? Color.accentColor.opacity(0.62) : Color.white.opacity(0.20),
            lineWidth: 0.85
          )
      )
      .shadow(color: Color.black.opacity(0.30), radius: 10, y: 3)
  }

  private func topHudCapsuleBackground(isActive: Bool = false, rimOpacity: Double = 0.20) -> some View {
    Capsule()
      .fill(.ultraThinMaterial)
      .overlay(
        Capsule()
          .fill(isActive ? Color.accentColor.opacity(0.28) : Color.clear)
      )
      .overlay(
        Capsule()
          .stroke(
            isActive ? Color.accentColor.opacity(0.62) : Color.white.opacity(rimOpacity),
            lineWidth: 0.85
          )
      )
      .shadow(color: Color.black.opacity(0.30), radius: 10, y: 3)
  }

  private var isUltraHdResolution: Bool {
    controller.videoWidth >= 3800 || controller.videoHeight >= 2000
  }

  private var activeAudioCodecBadge: String {
    let selected = controller.audioTracks.first { track in
      track.id == controller.activeAudioTrackId || track.isSelected
    } ?? controller.audioTracks.first
    let raw = (selected?.codec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard !raw.isEmpty else { return "" }
    if raw.contains("TRUEHD") { return "TrueHD" }
    if raw.contains("EAC3") || raw.contains("EC-3") { return "杜比数字+" }
    if raw.contains("AC3") { return "杜比 AC3" }
    if raw.contains("DTS") { return "DTS" }
    return raw
  }

  private var filteredResolutionSpecBadges: [String] {
    let rawBadges = controller.currentResolution?.specBadges ?? []
    guard !rawBadges.isEmpty else { return [] }
    let hasRes = controller.videoWidth > 0 && controller.videoHeight > 0
    let codecUpper = controller.videoCodec.uppercased()
    let hdrUpper = controller.hdrBadge.uppercased()
    let audioUpper = activeAudioCodecBadge.uppercased()

    var seen = Set<String>()
    var result: [String] = []
    for item in rawBadges {
      let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let upper = trimmed.uppercased()
      if !seen.insert(upper).inserted { continue }
      if hasRes && isUltraHdResolution && (upper == "4K" || upper == "2160P" || upper == "UHD") {
        continue
      }
      if hasRes && !isUltraHdResolution && controller.videoHeight >= 1000 && controller.videoHeight < 1400
          && (upper == "1080P" || upper == "FHD") {
        continue
      }
      if !hdrUpper.isEmpty && (upper.contains("HDR") || upper.contains("杜比视界") || upper == "DV" || upper == "HLG") {
        continue
      }
      if !codecUpper.isEmpty
          && (upper == codecUpper
            || (codecUpper.contains("265") && upper == "HEVC")
            || (codecUpper.contains("HEVC") && upper.contains("265"))) {
        continue
      }
      if !audioUpper.isEmpty && (audioUpper.contains(upper) || upper.contains(audioUpper)) {
        continue
      }
      result.append(trimmed)
      if result.count >= 4 { break }
    }
    return result
  }

  private func isStandoutSpecBadge(_ label: String) -> Bool {
    let upper = label.uppercased()
    return upper.contains("4K")
      || upper.contains("2160")
      || upper.contains("HDR")
      || upper.contains("杜比")
      || upper.contains("DOLBY")
      || upper.contains("ATMOS")
      || upper.contains("TRUEHD")
      || upper == "DV"
      || upper.contains("REMUX")
      || upper.contains("原盘")
      || upper.contains("全景声")
  }

  private var specBadgesRow: some View {
    HStack(spacing: 6) {
      if isCurrentLive {
        HStack(spacing: 4) {
          Circle()
            .fill(Color.red)
            .frame(width: 6, height: 6)
          Text("直播")
            .font(.system(size: 10.5, weight: .bold))
        }
        .foregroundStyle(Color.white)
        .shadow(color: Color.black.opacity(0.55), radius: 2, y: 1)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background {
          Capsule()
            .fill(Color.black.opacity(0.36))
            .overlay(Capsule().fill(Color.red.opacity(0.30)))
        }
        .overlay(
          Capsule()
            .stroke(Color.red.opacity(0.48), lineWidth: 0.75)
        )
      }

      if controller.videoWidth > 0 && controller.videoHeight > 0 {
        if isUltraHdResolution {
          specPill(
            "4K · \(controller.videoWidth)×\(controller.videoHeight)",
            accentTint: Color.cyan.opacity(0.24),
            accentBorder: Color.cyan.opacity(0.46),
            textColor: Color.white
          )
        } else {
          specPill("\(controller.videoWidth)×\(controller.videoHeight)")
        }
      }

      if !controller.videoCodec.isEmpty {
        specPill(controller.videoCodec)
      }

      MarcoPlayerFpsBadgeView(timeline: controller.timelineState)

      if !controller.hdrBadge.isEmpty {
        specPill(
          controller.hdrBadge,
          accentTint: Color.orange.opacity(0.28),
          accentBorder: Color.orange.opacity(0.50),
          textColor: Color.orange.opacity(0.98)
        )
      }

      if !activeAudioCodecBadge.isEmpty {
        let isStandoutAudio = isStandoutSpecBadge(activeAudioCodecBadge)
        specPill(
          activeAudioCodecBadge,
          accentTint: isStandoutAudio ? Color.indigo.opacity(0.30) : nil,
          accentBorder: isStandoutAudio ? Color.indigo.opacity(0.54) : nil,
          textColor: isStandoutAudio ? Color.white : Color.white.opacity(0.88)
        )
      }

      specPill(controller.backendKind.rawValue, textColor: Color.white.opacity(0.82))

      ForEach(filteredResolutionSpecBadges, id: \.self) { badge in
        let isStandout = isStandoutSpecBadge(badge)
        specPill(
          badge,
          accentTint: isStandout ? Color.orange.opacity(0.24) : nil,
          accentBorder: isStandout ? Color.orange.opacity(0.46) : nil,
          textColor: isStandout ? Color.orange.opacity(0.98) : Color.white.opacity(0.86)
        )
      }

      if controller.removedAdSegments > 0 {
        specPill(
          "已过滤 \(controller.removedAdSegments) 段广告",
          accentTint: Color.green.opacity(0.24),
          accentBorder: Color.green.opacity(0.44),
          textColor: Color.green.opacity(0.96)
        )
      }

      if let sleepLabel = controller.sleepTimerLabel, !sleepLabel.isEmpty {
        specPill(
          "定时：\(sleepLabel)",
          accentTint: Color.purple.opacity(0.26),
          accentBorder: Color.purple.opacity(0.46),
          textColor: Color.white.opacity(0.94)
        )
      }
    }
  }

  private func specPill(
    _ text: String,
    accentTint: Color? = nil,
    accentBorder: Color? = nil,
    textColor: Color = Color.white.opacity(0.88)
  ) -> some View {
    Text(text)
      .font(.system(size: 10.5, weight: .semibold, design: .rounded))
      .foregroundStyle(textColor)
      .shadow(color: Color.black.opacity(0.55), radius: 2, y: 1)
      .lineLimit(1)
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background {
        Capsule()
          .fill(Color.black.opacity(0.36))
          .overlay {
            if let accentTint = accentTint {
              Capsule().fill(accentTint)
            }
          }
      }
      .overlay(
        Capsule()
          .stroke(accentBorder ?? Color.white.opacity(0.14), lineWidth: 0.75)
      )
  }

  // MARK: - Bottom Floating HUD Capsule (.ultraThinMaterial)

  private var bottomFloatingHudCapsule: some View {
    VStack(spacing: 8) {
      if !isCurrentLive {
        MarcoPlayerScrubBar(
          timeline: controller.timelineState,
          chapters: controller.chapters,
          isScrubbing: $isScrubbing,
          onScrubChanged: { scrubbing, target in
            controller.setScrubbing(scrubbing, scrubSeconds: target)
          },
          onSeekCommit: { target in
            controller.seek(to: target)
          },
          onInteraction: {
            hudTracker.suppressHoverHoldUntilPointerMoves = false
            hudTracker.anchorPointerToCurrentLocation()
            revealHudAndScheduleAutoHide()
          },
          onHoverActivity: {
            guard controller.hudVisible else { return }
            if hudTracker.consumeRealPointerMovement(
              screenLocation: NSEvent.mouseLocation,
              deltaX: 0,
              deltaY: 0
            ) {
              scheduleHudAutoHide()
            }
          }
        )
      }

      HStack(spacing: 10) {
        // Play / Pause
        Button {
          togglePlayPauseWithHudFeedback()
        } label: {
          Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 34, height: 30)
            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(controller.isPlaying ? "暂停 (空格)" : "播放 (空格)")

        // Prev / Next Episode or Live Channel
        if canSwitchItems {
          HStack(spacing: 4) {
            Button {
              switchToPreviousItem()
            } label: {
              Image(systemName: "backward.end.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(hasPreviousItem ? 0.92 : 0.35))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!hasPreviousItem)
            .help(isCurrentLive ? "上一个频道 (P)" : "上一集 (P)")

            Button {
              switchToNextItem()
            } label: {
              Image(systemName: "forward.end.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(hasNextItem ? 0.92 : 0.35))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!hasNextItem)
            .help(isCurrentLive ? "下一个频道 (N)" : "下一集 (N)")
          }
        }

        // Inline Volume Control
        HStack(spacing: 6) {
          Button {
            controller.toggleMute()
            revealHudAndScheduleAutoHide()
          } label: {
            Image(systemName: volumeSymbolName)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.9))
              .frame(width: 24, height: 24)
          }
          .buttonStyle(.plain)
          .help(controller.isMuted ? "取消静音 (M)" : "静音 (M)")

          Slider(
            value: Binding(
              get: { controller.isMuted ? 0 : controller.volume },
              set: { newVal in
                controller.setVolume(newVal)
                revealHudAndScheduleAutoHide()
              }
            ),
            in: 0...150,
            step: 1
          )
          .controlSize(.mini)
          .frame(width: 82)
          .help("音量 \(Int(controller.volume.rounded()))%（支持滚轮调节）")
        }

        // Time Readout / Live Indicator
        if isCurrentLive {
          HStack(spacing: 5) {
            Circle()
              .fill(Color.red)
              .frame(width: 6.5, height: 6.5)
            Text("直播中")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.92))
          }
          .padding(.leading, 4)
        } else {
          MarcoPlayerTimeReadoutView(timeline: controller.timelineState)
        }

        Spacer(minLength: 6)

        // Right-side Quick Menus
        HStack(spacing: 6) {
          if !isCurrentLive {
            speedMenuButton
          }
          aspectMenuButton
          audioTrackMenuButton
          subtitleTrackMenuButton
          anime4kMenuButton
          moreActionsMenuButton
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .stroke(Color.white.opacity(0.16), lineWidth: 0.85)
    )
    .shadow(color: Color.black.opacity(0.45), radius: 20, y: 6)
    .modifier(MarcoPlayerViewportFrameReporter { frame in
      hudTracker.bottomHudFrame = frame
    })
    .onHover { hovering in
      handleHudRegionHoverChanged("bottom", hovering: hovering)
    }
  }

  private var volumeSymbolName: String {
    if controller.isMuted || controller.volume <= 0.5 {
      return "speaker.slash.fill"
    }
    if controller.volume < 35 {
      return "speaker.wave.1.fill"
    }
    if controller.volume < 85 {
      return "speaker.wave.2.fill"
    }
    return "speaker.wave.3.fill"
  }

  private func hudMenuPillLabel(_ title: String, symbol: String? = nil, accented: Bool = false) -> some View {
    HStack(spacing: 4) {
      if let symbol = symbol {
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .semibold))
      }
      Text(title)
        .font(.system(size: 11.5, weight: .medium, design: .rounded))
        .lineLimit(1)
    }
    .foregroundStyle(accented ? Color.accentColor : Color.white.opacity(0.92))
    .padding(.horizontal, 8.5)
    .frame(height: 26)
    .background(
      accented ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.10),
      in: RoundedRectangle(cornerRadius: 7, style: .continuous)
    )
  }

  private var speedMenuButton: some View {
    Menu {
      ForEach(Self.speedPresets, id: \.self) { preset in
        Button {
          controller.setSpeed(preset)
          Task { await store.updateSettings(["playSpeed": preset]) }
        } label: {
          HStack {
            Text(formatSpeedLabel(preset))
            if abs(controller.speed - preset) < 0.02 {
              Image(systemName: "checkmark")
            }
          }
        }
      }
    } label: {
      hudMenuPillLabel(
        abs(controller.speed - 1.0) < 0.02 ? "倍速" : formatSpeedLabel(controller.speed),
        accented: abs(controller.speed - 1.0) >= 0.02
      )
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("播放倍速（快捷键 [ / ]）")
  }

  private var aspectMenuButton: some View {
    Menu {
      ForEach(MarcoAspectMode.allCases) { mode in
        Button {
          controller.setAspectMode(mode)
          Task { await store.updateSettings(["defaultAspectMode": mode.rawValue]) }
        } label: {
          HStack {
            Text(mode.title)
            if controller.aspectMode == mode {
              Image(systemName: "checkmark")
            }
          }
        }
      }
    } label: {
      hudMenuPillLabel(controller.aspectMode.title, symbol: "aspectratio")
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("切换画面比例")
  }

  private var audioTrackMenuButton: some View {
    Menu {
      if controller.audioTracks.isEmpty {
        Text("仅默认音轨")
      } else {
        ForEach(controller.audioTracks) { track in
          Button {
            controller.selectAudioTrack(track.id)
          } label: {
            HStack {
              Text(track.displayLabel)
              if controller.activeAudioTrackId == track.id {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      }
    } label: {
      hudMenuPillLabel("音轨", symbol: "hifispeaker")
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("切换音轨")
  }

  private var subtitleTrackMenuButton: some View {
    Menu {
      Button {
        controller.selectSubtitleTrack("no")
      } label: {
        HStack {
          Text("关闭字幕")
          if controller.activeSubtitleTrackId == "no" {
            Image(systemName: "checkmark")
          }
        }
      }

      if !controller.subtitleTracks.isEmpty {
        Divider()
        ForEach(controller.subtitleTracks) { track in
          Button {
            controller.selectSubtitleTrack(track.id)
          } label: {
            HStack {
              Text(subtitleTrackMenuTitle(track))
              if controller.activeSubtitleTrackId == track.id {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      }

      Divider()

      Button {
        openExternalSubtitlePanel()
      } label: {
        Label("加载本地字幕…", systemImage: "folder.badge.plus")
      }
    } label: {
      hudMenuPillLabel(
        "字幕",
        symbol: "captions.bubble",
        accented: controller.activeSubtitleTrackId != "no" && !controller.subtitleTracks.isEmpty
      )
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("切换内封或外挂字幕 (S)")
  }

  private func subtitleTrackMenuTitle(_ track: MarcoTrackInfo) -> String {
    var base = track.displayLabel
    if MarcoSubtitleLiftGeometry.isBitmapSubtitleTrack(track) && !base.localizedCaseInsensitiveContains("PGS") {
      base += " [PGS]"
    } else if MarcoSubtitleLiftGeometry.isAssSubtitleTrack(track) && !base.localizedCaseInsensitiveContains("ASS") {
      base += " [ASS]"
    }
    return base
  }

  private var anime4kMenuButton: some View {
    Menu {
      if controller.backendKind == .mdkMetal {
        Text("当前为 MDK Metal 杜比视界内核，实时超分仅在 libmpv 内核可用")
      } else if controller.backendKind != .libmpv {
        Text("Anime4K 仅在 libmpv 硬件内核可用")
      } else {
        ForEach(MarcoAnime4kPreset.allCases) { preset in
          Button {
            applyAnime4kSelection(preset)
          } label: {
            HStack {
              Text("Anime4K · \(preset.title)")
              if controller.anime4kPreset == preset {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      }
    } label: {
      hudMenuPillLabel(
        controller.anime4kPreset == .off ? "超分" : "A4K·\(controller.anime4kPreset.title)",
        symbol: "sparkles",
        accented: controller.anime4kPreset != .off
      )
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("Anime4K 实时着色器画质增强")
  }

  private var moreActionsMenuButton: some View {
    Menu {
      if !isCurrentLive {
        MarcoPlayerSkipTimeMenuView(
          timeline: controller.timelineState,
          onSetIntro: {
            let intro = max(0, Int(controller.position.rounded()))
            Task {
              await store.setVideoSkip(
                siteKey: request.siteKey,
                videoId: request.videoId,
                introSec: intro,
                outroSec: nil
              )
            }
            controller.flashStatusHint("已设片头跳过：\(MarcoFormatters.duration(Double(intro)))")
          },
          onSetOutro: {
            let outro = max(0, Int((controller.duration - controller.position).rounded()))
            Task {
              await store.setVideoSkip(
                siteKey: request.siteKey,
                videoId: request.videoId,
                introSec: nil,
                outroSec: outro
              )
            }
            controller.flashStatusHint("已设片尾跳过：剩余 \(MarcoFormatters.duration(Double(outro)))")
          },
          onClear: {
            Task {
              await store.setVideoSkip(
                siteKey: request.siteKey,
                videoId: request.videoId,
                introSec: 0,
                outroSec: 0
              )
            }
            controller.flashStatusHint("已清除本片片头/片尾跳过")
          }
        )
      }

      Menu("定时关闭") {
        Button {
          controller.setSleepTimer(minutes: nil, endOfEpisode: false)
        } label: {
          HStack {
            Text("关闭")
            if controller.sleepTimerMinutes == nil && !controller.sleepAtEndOfEpisode {
              Image(systemName: "checkmark")
            }
          }
        }

        if !isCurrentLive {
          Button {
            controller.setSleepTimer(minutes: nil, endOfEpisode: true)
          } label: {
            HStack {
              Text("播完本集")
              if controller.sleepAtEndOfEpisode {
                Image(systemName: "checkmark")
              }
            }
          }
        }

        Divider()

        ForEach(Self.sleepTimerOptions, id: \.self) { mins in
          Button {
            controller.setSleepTimer(minutes: mins, endOfEpisode: false)
          } label: {
            HStack {
              Text("\(mins) 分钟后暂停")
              if controller.sleepTimerMinutes == mins && !controller.sleepAtEndOfEpisode {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      }

      if !isCurrentLive {
        Menu("连播与循环") {
          Button {
            let next = !store.settings.autoNext
            Task { await store.updateSettings(["autoNext": next]) }
            controller.flashStatusHint(next ? "已开启自动连播下一集" : "已关闭自动连播")
          } label: {
            HStack {
              Text("自动连播下一集")
              if store.settings.autoNext {
                Image(systemName: "checkmark")
              }
            }
          }

          Divider()

          repeatModeOption(title: "不循环", value: "off")
          repeatModeOption(title: "单集循环", value: "one")
          repeatModeOption(title: "列表循环", value: "all")
        }
      }

      if controller.backendKind == .libmpv && !isCurrentLive {
        Menu("帧率同步（\(activeVideoSyncMode.shortTitle)）") {
          ForEach(MarcoVideoSyncMode.allCases) { mode in
            Button {
              Task { await store.updateSettings(["macosVideoSyncMode": mode.rawValue]) }
              controller.applyVideoSync(
                mode: mode,
                tscale: activeVideoSyncTscale,
                displayInfo: store.displayRefreshInfo
              )
              controller.flashStatusHint("帧率同步：\(mode.shortTitle)")
            } label: {
              HStack {
                Text(mode.title)
                if activeVideoSyncMode == mode {
                  Image(systemName: "checkmark")
                }
              }
            }
          }
        }
      }

      if controller.isMdkMetalAvailable {
        Menu("渲染内核") {
          Button {
            controller.switchBackendManually(to: .libmpv)
          } label: {
            HStack {
              Text(MarcoPlayerBackendKind.libmpv.displayName)
              if controller.backendKind == .libmpv {
                Image(systemName: "checkmark")
              }
            }
          }
          Button {
            controller.switchBackendManually(to: .mdkMetal)
          } label: {
            HStack {
              Text(MarcoPlayerBackendKind.mdkMetal.displayName)
              if controller.backendKind == .mdkMetal {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      }

      Divider()

      Button {
        let next = !store.settings.playerAlwaysShowClock
        Task { await store.updateSettings(["playerAlwaysShowClock": next]) }
        controller.flashStatusHint(next ? "已开启右上角常显时钟" : "已关闭常显时钟")
      } label: {
        HStack {
          Text("常显右上角时钟")
          if store.settings.playerAlwaysShowClock {
            Image(systemName: "checkmark")
          }
        }
      }

      Button {
        reloadCurrentSelection()
      } label: {
        Label("重新加载当前源", systemImage: "arrow.clockwise")
      }
    } label: {
      Image(systemName: "ellipsis.circle")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(Color.white.opacity(0.92))
        .frame(width: 28, height: 26)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("更多播放选项")
  }

  private func repeatModeOption(title: String, value: String) -> some View {
    Button {
      Task { await store.updateSettings(["repeatMode": value]) }
      controller.flashStatusHint("循环模式：\(title)")
    } label: {
      HStack {
        Text(title)
        if store.settings.repeatMode.lowercased() == value {
          Image(systemName: "checkmark")
        }
      }
    }
  }

  // MARK: - Lifecycle Setup & Playback Resolution

  private func setupControllerAndMonitors() {
    episodesDescending = store.settings.episodesDescending
    danmakuEngine.updateSettings(store.danmuSettings)

    controller.onProgressTick = { pos, dur, paused in
      MainActor.assumeIsolated {
        reportProgress(positionSec: pos, durationSec: dur, paused: paused)
        if !paused {
          maybeTriggerNextEpisodePrebuffer(positionSec: pos, durationSec: dur)
        }
      }
    }
    controller.onNextEpisodeRequested = {
      MainActor.assumeIsolated {
        switchToNextItem()
      }
    }
    controller.onPreviousEpisodeRequested = {
      MainActor.assumeIsolated {
        switchToPreviousItem()
      }
    }
    controller.onEnded = {
      MainActor.assumeIsolated {
        handlePlaybackEnded()
      }
    }
    controller.onClockDiscontinuity = {
      danmakuEngine.notifyClockDiscontinuity()
    }

    syncFullScreenFlag()
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
    installKeyboardMonitor()
    revealHudAndScheduleAutoHide()
  }

  private func resolveAndOpenCurrentSelection() async {
    guard !didTeardown else { return }

    let previousSession = activeSessionId
    if !previousSession.isEmpty {
      activeSessionId = ""
      await store.releasePlaybackLease(sessionId: previousSession)
    }

    guard let ep = currentEpisode else {
      isResolving = false
      controller.errorMessage = isCurrentLive ? "该频道暂无可用直播流" : "当前片源暂无可播放的剧集"
      return
    }

    let newSessionId = UUID().uuidString
    activeSessionId = newSessionId
    prebufferedEpisodeIndex = nil
    selectedDanmuCandidateId = ""
    isResolving = true
    controller.errorMessage = nil
    controller.statusHint = "正在解析播放地址…"
    danmuLoadTask?.cancel()
    danmakuEngine.clear()

    let targetVideoId = (request.isLive ? currentLiveChannel?.id : nil) ?? request.videoId
    let targetTitle = currentDisplayTitle
    let targetLine = currentLineDisplayName
    let targetEpIndex = request.isLive ? liveStreamIndex : episodeIndex

    do {
      let resolution = try await store.resolvePlayback(
        sessionId: newSessionId,
        siteKey: request.siteKey,
        videoId: targetVideoId,
        title: targetTitle,
        lineName: targetLine,
        episodeIndex: targetEpIndex,
        episode: ep,
        isLive: request.isLive
      )

      if Task.isCancelled || didTeardown {
        await store.releasePlaybackLease(sessionId: newSessionId)
        return
      }

      // Trust Dart's authoritative `resolution.resumePositionMs` (which intentionally returns 0
      // for completed episodes). Only fall back to `request.initialResumeMs` on the first load
      // when Dart had no matching history entry and the caller supplied an explicit resume point.
      let matchedHistory = store.history.first { item in
        item.videoId == request.videoId
          && (item.site == resolution.resolvedSiteKey || item.site == request.siteKey)
          && (item.index == targetEpIndex || (!item.episode.isEmpty && item.episode == ep.name))
      }
      let effectiveResolution: MarcoPlaybackResolution
      if isInitialLoadForRequest
          && !request.isLive
          && targetEpIndex == request.initialEpisodeIndex
          && resolution.resumePositionMs == 0
          && request.initialResumeMs > 1000
          && matchedHistory == nil {
        effectiveResolution = MarcoPlaybackResolution(
          sessionId: resolution.sessionId,
          playUrl: resolution.playUrl,
          audioFileUrl: resolution.audioFileUrl,
          headers: resolution.headers,
          directPlayUrl: resolution.directPlayUrl,
          directHeaders: resolution.directHeaders,
          directAudioFileUrl: resolution.directAudioFileUrl,
          isLive: resolution.isLive,
          isNetdisk: resolution.isNetdisk,
          isOffline: resolution.isOffline,
          removedAdSegments: resolution.removedAdSegments,
          skipIntroSec: resolution.skipIntroSec,
          skipOutroSec: resolution.skipOutroSec,
          resumePositionMs: request.initialResumeMs,
          chapters: resolution.chapters,
          specBadges: resolution.specBadges,
          episodeTitle: resolution.episodeTitle,
          lineName: resolution.lineName,
          resolvedSiteKey: resolution.resolvedSiteKey
        )
      } else {
        effectiveResolution = resolution
      }

      let preset = MarcoAnime4kPreset(rawValue: store.settings.anime4kPreset) ?? .off
      let shaderPaths: [String]
      if preset != .off {
        shaderPaths = await store.fetchAnime4kShaderPaths(preset: preset)
      } else {
        shaderPaths = []
      }

      if Task.isCancelled || didTeardown {
        await store.releasePlaybackLease(sessionId: newSessionId)
        return
      }

      let detectionTitle = [
        request.title,
        ep.name,
        ep.originalFileName,
        ep.directoryPath,
      ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: " ")

      isResolving = false
      isInitialLoadForRequest = false
      controller.statusHint = nil
      controller.open(
        resolution: effectiveResolution,
        settings: store.settings,
        displayInfo: store.displayRefreshInfo,
        shaderPaths: shaderPaths,
        videoTitle: detectionTitle
      )
      controller.updateSubtitleLift(
        viewportSize: viewportSize,
        hudVisible: controller.hudVisible,
        bottomBarHeight: Self.bottomBarSubtitleLiftHeight
      )
      revealHudAndScheduleAutoHide()

      if !request.isLive {
        let shouldAutoLoadDanmu = store.danmuSettings.enabled
          || !store.danmuSettings.serverUrls.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if shouldAutoLoadDanmu {
          reloadDanmu(animeIdOverride: nil)
        }
      }
    } catch {
      if Task.isCancelled || didTeardown { return }
      isResolving = false
      controller.statusHint = nil
      controller.errorMessage = error.localizedDescription
    }
  }

  private func resolveDanmuQueryParameters(for ep: MarcoEpisode) -> (
    title: String,
    episodeNumber: Int,
    seasonNumber: Int?,
    fileName: String,
    overrideAnimeId: String?
  ) {
    let override = request.scrapeOverride
    let overrideDanmuTitle = override?.danmuAnimeTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let overrideTitle = override?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let queryTitle: String
    if !overrideDanmuTitle.isEmpty {
      queryTitle = overrideDanmuTitle
    } else if !overrideTitle.isEmpty {
      queryTitle = overrideTitle
    } else {
      queryTitle = request.title
    }

    let rawEpNumber = ep.sourceEpisodeNumber
      ?? Self.extractEpisodeNumber(from: ep.name)
      ?? (episodeIndex + 1)
    let epNumber = max(1, rawEpNumber + (override?.episodeOffset ?? 0))
    let seasonNumber = override?.seasonNumber ?? ep.sourceSeasonNumber
    let fileName = ep.originalFileName.isEmpty ? ep.name : ep.originalFileName
    let overrideAnimeId: String?
    if let ov = override {
      let trimmedId = ov.danmuAnimeId.trimmingCharacters(in: .whitespacesAndNewlines)
      overrideAnimeId = !trimmedId.isEmpty ? trimmedId : nil
    } else {
      overrideAnimeId = nil
    }
    return (queryTitle, epNumber, seasonNumber, fileName, overrideAnimeId)
  }

  private func resolveSelectedCandidateId(for payload: MarcoDanmuSessionPayload) -> String {
    guard !payload.candidates.isEmpty else { return "" }
    if !payload.sessionId.isEmpty {
      if let bySession = payload.candidates.first(where: { cand in
        guard cand.episodeId > 0 else { return false }
        let epStr = String(cand.episodeId)
        let matchesEpisode = payload.sessionId == epStr
          || payload.sessionId.hasSuffix("::\(epStr)")
          || payload.sessionId.hasSuffix("|\(epStr)")
        if !matchesEpisode { return false }
        if !cand.sourceOrigin.isEmpty && payload.sessionId.contains("::") {
          return payload.sessionId.contains(cand.sourceOrigin)
        }
        return true
      }) {
        return bySession.id
      }
    }
    if !payload.matchedTitle.isEmpty {
      if let byTitle = payload.candidates.first(where: { cand in
        cand.animeTitle == payload.matchedTitle
          && (payload.episodeTitle.isEmpty || cand.episodeTitle == payload.episodeTitle)
      }) {
        return byTitle.id
      }
    }
    return payload.candidates.first?.id ?? ""
  }

  private func reloadDanmu(animeIdOverride: String?) {
    guard !request.isLive, let ep = currentEpisode else { return }
    danmuLoadTask?.cancel()
    danmakuEngine.isLoading = true
    danmakuEngine.statusText = "正在匹配弹幕…"

    let query = resolveDanmuQueryParameters(for: ep)
    let currentDuration = controller.duration
    let effectiveAnimeId = animeIdOverride ?? query.overrideAnimeId

    danmuLoadTask = Task {
      let payload = await store.loadDanmuSession(
        title: query.title,
        episodeNumber: query.episodeNumber,
        seasonNumber: query.seasonNumber,
        fileName: query.fileName,
        durationSec: currentDuration,
        animeIdOverride: effectiveAnimeId
      )
      guard !Task.isCancelled else { return }
      danmakuEngine.isLoading = false
      let parsedNumericAnimeId = effectiveAnimeId.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
      danmakuEngine.load(payload: payload, selectedAnimeId: parsedNumericAnimeId)
      if let p = payload {
        selectedDanmuCandidateId = resolveSelectedCandidateId(for: p)
        if !p.comments.isEmpty, animeIdOverride != nil {
          controller.flashStatusHint("已切换弹幕：\(p.matchedTitle)（\(p.comments.count) 条）")
        } else if p.comments.isEmpty, animeIdOverride != nil {
          controller.flashStatusHint("该候选片源暂无弹幕")
        }
      } else {
        selectedDanmuCandidateId = ""
        if animeIdOverride != nil {
          controller.flashStatusHint("该候选片源暂无弹幕")
        }
      }
    }
  }

  private func selectDanmuCandidate(_ candidate: MarcoDanmuCandidate) {
    guard !request.isLive, let ep = currentEpisode else { return }
    danmuLoadTask?.cancel()
    danmakuEngine.isLoading = true
    danmakuEngine.statusText = "正在加载弹幕…"
    selectedDanmuCandidateId = candidate.id

    let existingCandidates = danmakuEngine.candidates
    let query = resolveDanmuQueryParameters(for: ep)
    let currentDuration = controller.duration

    danmuLoadTask = Task {
      if candidate.episodeId > 0 {
        let comments = await store.fetchDanmuByEpisodeId(
          episodeId: candidate.episodeId,
          sourceOrigin: candidate.sourceOrigin
        )
        guard !Task.isCancelled else { return }
        danmakuEngine.isLoading = false

        let sessionKey = candidate.sourceOrigin.isEmpty
          ? String(candidate.episodeId)
          : "\(candidate.sourceOrigin)::\(candidate.episodeId)"
        let builtPayload = MarcoDanmuSessionPayloadBuilder(
          sessionId: sessionKey,
          matchedTitle: candidate.animeTitle,
          episodeTitle: candidate.episodeTitle,
          totalCount: comments.count,
          comments: comments,
          candidates: existingCandidates
        ).build()

        if let builtPayload = builtPayload {
          danmakuEngine.load(
            payload: builtPayload,
            selectedAnimeId: candidate.animeId > 0 ? candidate.animeId : nil
          )
        }
        selectedDanmuCandidateId = candidate.id
        if !comments.isEmpty {
          controller.flashStatusHint("已切换弹幕：\(candidate.animeTitle)（\(comments.count) 条）")
        } else {
          controller.flashStatusHint("该候选片源暂无弹幕")
        }
      } else {
        let candidateTitle = candidate.animeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = await store.loadDanmuSession(
          title: candidateTitle.isEmpty ? query.title : candidateTitle,
          episodeNumber: query.episodeNumber,
          seasonNumber: query.seasonNumber,
          fileName: query.fileName,
          durationSec: currentDuration,
          animeIdOverride: candidate.animeId > 0 ? String(candidate.animeId) : nil,
          episodeIdOverride: nil,
          sourceOrigin: candidate.sourceOrigin.isEmpty ? nil : candidate.sourceOrigin
        )
        guard !Task.isCancelled else { return }
        danmakuEngine.isLoading = false

        let finalPayload: MarcoDanmuSessionPayload?
        if let p = payload, p.candidates.isEmpty, !existingCandidates.isEmpty {
          finalPayload = MarcoDanmuSessionPayloadBuilder(
            sessionId: p.sessionId,
            matchedTitle: p.matchedTitle.isEmpty ? candidate.animeTitle : p.matchedTitle,
            episodeTitle: p.episodeTitle.isEmpty ? candidate.episodeTitle : p.episodeTitle,
            totalCount: p.totalCount,
            comments: p.comments,
            candidates: existingCandidates
          ).build() ?? p
        } else {
          finalPayload = payload
        }

        danmakuEngine.load(
          payload: finalPayload,
          selectedAnimeId: candidate.animeId > 0 ? candidate.animeId : nil
        )
        selectedDanmuCandidateId = candidate.id
        if let p = finalPayload, !p.comments.isEmpty {
          controller.flashStatusHint("已切换弹幕：\(p.matchedTitle)（\(p.comments.count) 条）")
        } else {
          controller.flashStatusHint("该候选片源暂无弹幕")
        }
      }
    }
  }

  private func reportProgress(positionSec: Double, durationSec: Double, paused: Bool) {
    guard !isCurrentLive, durationSec > 0, positionSec >= 0 else { return }
    let sid = activeSessionId
    let epName = currentEpisodeDisplayName
    let lineName = currentLineDisplayName
    let epIdx = episodeIndex
    let posMs = max(0, Int((positionSec * 1000.0).rounded()))
    let durMs = max(0, Int((durationSec * 1000.0).rounded()))
    Task {
      await store.reportPlaybackProgress(
        sessionId: sid,
        siteKey: request.siteKey,
        videoId: request.videoId,
        title: request.title,
        poster: request.poster,
        lineName: lineName,
        episodeName: epName,
        episodeIndex: epIdx,
        positionMs: posMs,
        durationMs: durMs,
        paused: paused
      )
    }
  }

  private func maybeTriggerNextEpisodePrebuffer(positionSec: Double, durationSec: Double) {
    guard store.settings.nextEpisodePrebufferEnabled,
          store.settings.repeatMode.lowercased() != "one",
          !controller.isBuffering && !controller.isLoading,
          !didTeardown,
          !isCurrentLive,
          hasNextItem,
          durationSec > 0,
          positionSec >= 0 else {
      return
    }
    let triggerSec = max(1, store.settings.nextEpisodePrebufferTriggerSec)
    let remaining = durationSec - positionSec
    guard remaining >= 0 && remaining <= Double(triggerSec) else {
      return
    }
    let currentIdx = episodeIndex
    guard prebufferedEpisodeIndex != currentIdx else {
      return
    }
    let nextIdx = currentIdx + 1
    guard nextIdx >= 0 && nextIdx < request.episodes.count else {
      return
    }
    let nextEp = request.episodes[nextIdx]
    prebufferedEpisodeIndex = currentIdx
    let resolvedKey = controller.currentResolution?.resolvedSiteKey.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let targetSiteKey = resolvedKey.isEmpty ? request.siteKey : resolvedKey
    let targetLineName = currentLineDisplayName
    Task {
      await store.prebufferNextEpisode(
        siteKey: targetSiteKey,
        episode: nextEp,
        lineName: targetLineName
      )
    }
  }

  private func handlePlaybackEnded() {
    guard !isCurrentLive else { return }
    reportProgress(positionSec: controller.duration, durationSec: controller.duration, paused: true)

    let repeatMode = store.settings.repeatMode.lowercased()
    if repeatMode == "one" {
      controller.seek(to: 0)
      controller.setPaused(false)
      controller.flashStatusHint("单集循环：重新播放")
      return
    }

    if repeatMode == "all" && !request.episodes.isEmpty {
      let nextIdx = (episodeIndex + 1) % request.episodes.count
      if nextIdx == episodeIndex {
        controller.seek(to: 0)
        controller.setPaused(false)
      } else {
        switchToVodEpisode(nextIdx)
      }
      return
    }

    if store.settings.autoNext && hasNextItem {
      controller.flashStatusHint("即将连播下一集")
      switchToVodEpisode(episodeIndex + 1)
      return
    }

    controller.hudVisible = true
    NSCursor.setHiddenUntilMouseMoves(false)
    controller.flashStatusHint("本集已播放完毕")
  }

  private func closePlayer() {
    performFinalTeardown()
    if let win = activePlayerWindow, win.styleMask.contains(.fullScreen) {
      win.toggleFullScreen(nil)
    }
    store.closePlayback()
  }

  private func performFinalTeardown() {
    guard !didTeardown else { return }
    didTeardown = true
    prebufferedEpisodeIndex = nil
    selectedDanmuCandidateId = ""

    if !isCurrentLive && controller.duration > 0 && controller.position > 0 {
      reportProgress(positionSec: controller.position, durationSec: controller.duration, paused: true)
    }

    cancelHudAutoHide()
    hudTracker.surfaceView = nil
    hudTracker.menuTrackingDepth = 0
    hudTracker.isFullScreenTransitioning = false
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: false)
    hudTracker.clearHudFrames(clearDrawer: true)
    danmuLoadTask?.cancel()
    danmuLoadTask = nil
    danmuSettingsSaveTask?.cancel()
    danmuSettingsSaveTask = nil

    topInsetObserver.detach()
    keyMonitor.uninstall()
    NSCursor.setHiddenUntilMouseMoves(false)

    controller.onEnded = nil
    controller.onProgressTick = nil
    controller.onNextEpisodeRequested = nil
    controller.onPreviousEpisodeRequested = nil
    controller.onClockDiscontinuity = nil
    controller.teardown()

    let sid = activeSessionId
    activeSessionId = ""
    if !sid.isEmpty {
      Task {
        await store.releasePlaybackLease(sessionId: sid)
      }
    }
  }

  // MARK: - Episode / Live Channel Switching

  private func switchToVodEpisode(_ index: Int) {
    guard !request.isLive, index >= 0, index < request.episodes.count else { return }
    if index == episodeIndex { return }
    if controller.duration > 0 && controller.position > 0 {
      reportProgress(positionSec: controller.position, durationSec: controller.duration, paused: true)
    }
    prebufferedEpisodeIndex = nil
    episodeIndex = index
    revealHudAndScheduleAutoHide()
  }

  private func switchToLiveChannel(_ index: Int) {
    guard request.isLive, index >= 0, index < request.liveChannels.count else { return }
    if index == liveChannelIndex { return }
    liveChannelIndex = index
    liveStreamIndex = 0
    revealHudAndScheduleAutoHide()
  }

  private func switchToLiveStream(_ index: Int) {
    guard request.isLive, index >= 0, index < currentLiveStreams.count else { return }
    if index == liveStreamIndex { return }
    liveStreamIndex = index
    controller.flashStatusHint("切换线路：\(currentLiveStreams[index].name)")
    revealHudAndScheduleAutoHide()
  }

  private func switchToNextItem() {
    if request.isLive {
      guard hasNextItem else {
        controller.flashStatusHint("已是最后一个频道")
        return
      }
      switchToLiveChannel(liveChannelIndex + 1)
    } else {
      guard hasNextItem else {
        controller.flashStatusHint("已是最后一集")
        return
      }
      switchToVodEpisode(episodeIndex + 1)
    }
  }

  private func switchToPreviousItem() {
    if request.isLive {
      guard hasPreviousItem else {
        controller.flashStatusHint("已是第一个频道")
        return
      }
      switchToLiveChannel(liveChannelIndex - 1)
    } else {
      guard hasPreviousItem else {
        controller.flashStatusHint("已是第一集")
        return
      }
      switchToVodEpisode(episodeIndex - 1)
    }
  }

  private func reloadCurrentSelection() {
    controller.errorMessage = nil
    reloadToken &+= 1
    revealHudAndScheduleAutoHide()
  }

  // MARK: - Actions, Menus & External Subtitles

  private func toggleWindowFullScreen() {
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
    activePlayerWindow?.toggleFullScreen(nil)
    revealHudAndScheduleAutoHide()
  }

  private func syncFullScreenFlag() {
    let win = activePlayerWindow ?? store.mainWindow
    isFullScreen = win?.styleMask.contains(.fullScreen) == true
    guard !didTeardown else { return }
    topInsetObserver.attach(to: win)
  }

  private func handleScrollWheelVolume(delta: Double) {
    controller.adjustVolume(by: delta)
    revealHudAndScheduleAutoHide()
  }

  private func toggleDanmakuEnabled() {
    guard !isCurrentLive else { return }
    var updated = danmakuEngine.settings
    updated.enabled.toggle()
    applyDanmuSettings(updated, immediateSave: true)
    controller.flashStatusHint(updated.enabled ? "已开启弹幕" : "已关闭弹幕")
    if updated.enabled && danmakuEngine.comments.isEmpty && !danmakuEngine.isLoading {
      reloadDanmu(animeIdOverride: nil)
    }
  }

  private func applyDanmuSettings(_ updated: MarcoDanmuSettings, immediateSave: Bool) {
    danmakuEngine.updateSettings(updated)
    danmuSettingsSaveTask?.cancel()
    if immediateSave {
      Task {
        await store.saveDanmuSettings(updated)
      }
    } else {
      danmuSettingsSaveTask = Task {
        try? await Task.sleep(nanoseconds: 260_000_000)
        guard !Task.isCancelled else { return }
        await store.saveDanmuSettings(updated)
      }
    }
  }

  private func cycleSubtitleTrack() {
    let tracks = controller.subtitleTracks
    guard !tracks.isEmpty else {
      controller.flashStatusHint("当前视频无内封字幕轨道")
      return
    }
    if controller.activeSubtitleTrackId == "no" {
      controller.selectSubtitleTrack(tracks[0].id)
      return
    }
    if let currentIdx = tracks.firstIndex(where: { $0.id == controller.activeSubtitleTrackId }) {
      let nextIdx = currentIdx + 1
      if nextIdx < tracks.count {
        controller.selectSubtitleTrack(tracks[nextIdx].id)
      } else {
        controller.selectSubtitleTrack("no")
      }
    } else {
      controller.selectSubtitleTrack(tracks[0].id)
    }
  }

  private func stepPlaybackSpeed(direction: Int) {
    guard !isCurrentLive else { return }
    let presets = Self.speedPresets
    var nearestIdx = 2
    var bestDiff = Double.greatestFiniteMagnitude
    for (idx, val) in presets.enumerated() {
      let diff = abs(val - controller.speed)
      if diff < bestDiff {
        bestDiff = diff
        nearestIdx = idx
      }
    }
    let nextIdx = max(0, min(presets.count - 1, nearestIdx + direction))
    let nextSpeed = presets[nextIdx]
    controller.setSpeed(nextSpeed)
    Task { await store.updateSettings(["playSpeed": nextSpeed]) }
  }

  private func applyAnime4kSelection(_ preset: MarcoAnime4kPreset) {
    if preset == .off {
      store.settings.anime4kPreset = MarcoAnime4kPreset.off.rawValue
      controller.applyAnime4k(preset: .off, shaderPaths: [])
      Task {
        await store.updateSettings(["anime4kPreset": MarcoAnime4kPreset.off.rawValue])
      }
      return
    }
    Task {
      let shaders = await store.fetchAnime4kShaderPaths(preset: preset, persist: false)
      guard !Task.isCancelled, !didTeardown else { return }
      controller.applyAnime4k(preset: preset, shaderPaths: shaders)
    }
  }

  private func openExternalSubtitlePanel() {
    cancelHudAutoHide()
    let panel = NSOpenPanel()
    panel.title = "选择本地外挂字幕文件"
    panel.prompt = "加载字幕"
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsOtherFileTypes = true

    let extensions = ["srt", "ass", "ssa", "vtt", "sub", "sup", "smi", "idx"]
    let types = extensions.compactMap { UTType(filenameExtension: $0) }
    if !types.isEmpty {
      panel.allowedContentTypes = types
    }

    panel.begin { response in
      Task { @MainActor in
        if response == .OK, let selectedURL = panel.url {
          if let tempCopyURL = copyExternalSubtitleToTemporaryStorage(from: selectedURL) {
            controller.addExternalSubtitle(url: tempCopyURL)
          } else {
            controller.flashStatusHint("无法读取所选字幕文件", durationSeconds: 2.2)
          }
        }
        hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
        scheduleHudAutoHide()
      }
    }
  }

  private func copyExternalSubtitleToTemporaryStorage(from selectedURL: URL) -> URL? {
    let accessed = selectedURL.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        selectedURL.stopAccessingSecurityScopedResource()
      }
    }

    let fm = FileManager.default
    let subRootDir = fm.temporaryDirectory.appendingPathComponent("marco_ext_subs", isDirectory: true)
    let uniqueSubDir = subRootDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
      try fm.createDirectory(at: uniqueSubDir, withIntermediateDirectories: true)
      let originalName = selectedURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
      let safeName = originalName.isEmpty ? "subtitle.srt" : originalName
      let tempCopyURL = uniqueSubDir.appendingPathComponent(safeName)
      if fm.fileExists(atPath: tempCopyURL.path) {
        try fm.removeItem(at: tempCopyURL)
      }
      try fm.copyItem(at: selectedURL, to: tempCopyURL)
      return tempCopyURL
    } catch {
      return nil
    }
  }

  // MARK: - Window Fullscreen, Menu Tracking & Pointer Activity Handlers

  private func matchesPlayerWindow(_ note: Notification) -> Bool {
    guard let noteWin = note.object as? NSWindow else { return true }
    guard let playerWin = activePlayerWindow else { return true }
    return noteWin === playerWin
  }

  private func handleWindowWillEnterFullScreen(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    hudTracker.isFullScreenTransitioning = true
    hudTracker.menuTrackingDepth = 0
    cancelHudAutoHide()
    if isScrubbing {
      isScrubbing = false
      controller.setScrubbing(false)
    }
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
  }

  private func handleWindowDidEnterFullScreen(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    hudTracker.isFullScreenTransitioning = false
    hudTracker.menuTrackingDepth = 0
    syncFullScreenFlag()
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
    if controller.hudVisible {
      scheduleHudAutoHide()
    } else if controller.isPlaying,
              !controller.isEpisodesDrawerOpen,
              !controller.isDanmuPopoverOpen,
              !hudTracker.isMenuTracking,
              controller.errorMessage == nil {
      hideCursorIfFullScreenAndActive()
    }
  }

  private func handleWindowWillExitFullScreen(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    hudTracker.isFullScreenTransitioning = true
    hudTracker.menuTrackingDepth = 0
    cancelHudAutoHide()
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: false)
    NSCursor.setHiddenUntilMouseMoves(false)
  }

  private func handleWindowDidExitFullScreen(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    hudTracker.isFullScreenTransitioning = false
    hudTracker.menuTrackingDepth = 0
    syncFullScreenFlag()
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: false)
    NSCursor.setHiddenUntilMouseMoves(false)
    if controller.hudVisible {
      scheduleHudAutoHide()
    }
  }

  private func handleWindowDidBecomeKey(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    syncFullScreenFlag()
    hudTracker.anchorPointerToCurrentLocation()
    if controller.hudVisible && controller.isPlaying && hudAutoHideTask == nil {
      scheduleHudAutoHide()
    }
  }

  private func handleWindowDidResignKey(_ note: Notification) {
    guard matchesPlayerWindow(note) else { return }
    hudTracker.menuTrackingDepth = 0
    NSCursor.setHiddenUntilMouseMoves(false)
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: false)
    if controller.hudVisible && controller.isPlaying {
      scheduleHudAutoHide()
    }
  }

  private func handleMenuDidBeginTracking() {
    hudTracker.menuTrackingDepth += 1
    cancelHudAutoHide()
    NSCursor.setHiddenUntilMouseMoves(false)
  }

  private func handleMenuDidEndTracking() {
    hudTracker.menuTrackingDepth = max(0, hudTracker.menuTrackingDepth - 1)
    if !hudTracker.isMenuTracking {
      hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
      if controller.hudVisible {
        scheduleHudAutoHide()
      }
    }
  }

  private func handleSurfacePointerMoved(
    screenLocation: NSPoint,
    deltaX: CGFloat,
    deltaY: CGFloat
  ) {
    guard !didTeardown else { return }
    guard hudTracker.consumeRealPointerMovement(
      screenLocation: screenLocation,
      deltaX: deltaX,
      deltaY: deltaY
    ) else {
      return
    }
    revealHudAndScheduleAutoHide()
  }

  private func handleSurfaceSingleClick() {
    guard !didTeardown else { return }
    hudTracker.anchorPointerToCurrentLocation()
    revealHudAndScheduleAutoHide()
  }

  private func handleHudRegionHoverChanged(_ region: String, hovering: Bool) {
    guard !didTeardown else { return }
    let moved = hudTracker.consumeRealPointerMovement(
      screenLocation: NSEvent.mouseLocation,
      deltaX: 0,
      deltaY: 0
    )
    switch region {
    case "top":
      hudTracker.isHoveringTopHud = hovering
    case "bottom":
      hudTracker.isHoveringBottomHud = hovering
    case "drawer":
      hudTracker.isHoveringDrawer = hovering
    default:
      break
    }
    if hovering {
      if moved && controller.hudVisible {
        scheduleHudAutoHide()
      }
    } else {
      scheduleHudAutoHide()
    }
  }

  // MARK: - HUD Auto-Hide Timer & Cursor Management

  private func cancelHudAutoHide() {
    hudTracker.autoHideGeneration &+= 1
    hudAutoHideTask?.cancel()
    hudAutoHideTask = nil
  }

  private func hideCursorIfFullScreenAndActive() {
    let win = activePlayerWindow
    let fullScreenNow = isFullScreen || (win?.styleMask.contains(.fullScreen) == true)
    guard fullScreenNow,
          NSApp.isActive,
          let activeWin = win,
          activeWin.isKeyWindow,
          hudTracker.pointerLocationInViewport(window: activeWin) != nil else {
      return
    }
    NSCursor.setHiddenUntilMouseMoves(true)
  }

  private func hideHudAndCursorIfFullScreen() {
    hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
    if controller.hudVisible {
      controller.hudVisible = false
    }
    hideCursorIfFullScreenAndActive()
  }

  private func revealHudAndScheduleAutoHide() {
    NSCursor.setHiddenUntilMouseMoves(false)
    if !controller.hudVisible {
      controller.hudVisible = true
    }
    scheduleHudAutoHide()
  }

  private func scheduleHudAutoHide() {
    cancelHudAutoHide()
    guard !didTeardown,
          controller.isPlaying,
          !isScrubbing,
          !controller.isEpisodesDrawerOpen,
          !controller.isDanmuPopoverOpen,
          !hudTracker.isMenuTracking,
          !hudTracker.isFullScreenTransitioning,
          controller.errorMessage == nil else {
      return
    }
    hudTracker.autoHideGeneration &+= 1
    let generation = hudTracker.autoHideGeneration
    hudAutoHideTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 3_200_000_000)
      var wasHoveringHud = false
      while !Task.isCancelled && hudTracker.autoHideGeneration == generation {
        guard !didTeardown,
              controller.isPlaying,
              !isScrubbing,
              !controller.isEpisodesDrawerOpen,
              !controller.isDanmuPopoverOpen,
              !hudTracker.isMenuTracking,
              !hudTracker.isFullScreenTransitioning,
              controller.errorMessage == nil else {
          if hudTracker.autoHideGeneration == generation {
            hudAutoHideTask = nil
          }
          return
        }

        if hudTracker.isPointerHoveringVisibleHud(
          window: activePlayerWindow,
          hudVisible: controller.hudVisible,
          drawerOpen: controller.isEpisodesDrawerOpen
        ) {
          wasHoveringHud = true
          try? await Task.sleep(nanoseconds: 700_000_000)
          continue
        }

        if wasHoveringHud {
          wasHoveringHud = false
          try? await Task.sleep(nanoseconds: 1_500_000_000)
          continue
        }

        hideHudAndCursorIfFullScreen()
        if hudTracker.autoHideGeneration == generation {
          hudAutoHideTask = nil
        }
        return
      }
    }
  }

  // MARK: - Keyboard Shortcuts & Menu Bar Command Dispatch

  private func togglePlayPauseWithHudFeedback() {
    let resuming = !controller.isPlaying
    controller.togglePlayPause()
    if resuming {
      hudTracker.resetHoverFlags(suppressUntilPointerMoves: true)
    }
    revealHudAndScheduleAutoHide()
  }

  private func installKeyboardMonitor() {
    keyMonitor.install { event in
      guard !didTeardown else { return false }

      // Do not intercept keys when another window (e.g., Preferences) is focused
      if let mainWin = store.mainWindow, let eventWin = event.window, eventWin !== mainWin {
        return false
      }

      // Never intercept typing inside text fields / search bars (including popovers)
      if let responder = (event.window ?? NSApp.keyWindow)?.firstResponder,
         (responder is NSTextView || responder is NSTextField || responder is NSText) {
        return false
      }

      // Preserve all macOS Command / Control / Option menu shortcuts
      let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) {
        return false
      }

      let hasShift = mods.contains(.shift)
      let keyCode = event.keyCode
      let chars = (event.charactersIgnoringModifiers ?? "").lowercased()

      switch keyCode {
      case 49: // Space
        togglePlayPauseWithHudFeedback()
        return true

      case 123: // Left Arrow
        controller.seekRelative(hasShift ? -30.0 : -10.0)
        revealHudAndScheduleAutoHide()
        return true

      case 124: // Right Arrow
        controller.seekRelative(hasShift ? 30.0 : 10.0)
        revealHudAndScheduleAutoHide()
        return true

      case 126: // Up Arrow
        controller.adjustVolume(by: 5.0)
        revealHudAndScheduleAutoHide()
        return true

      case 125: // Down Arrow
        controller.adjustVolume(by: -5.0)
        revealHudAndScheduleAutoHide()
        return true

      case 53: // Escape
        if isFullScreen {
          toggleWindowFullScreen()
        } else {
          closePlayer()
        }
        return true

      default:
        break
      }

      switch chars {
      case " ":
        togglePlayPauseWithHudFeedback()
        return true
      case "f":
        toggleWindowFullScreen()
        return true
      case "m":
        controller.toggleMute()
        revealHudAndScheduleAutoHide()
        return true
      case "d":
        toggleDanmakuEnabled()
        revealHudAndScheduleAutoHide()
        return true
      case "s":
        cycleSubtitleTrack()
        revealHudAndScheduleAutoHide()
        return true
      case "[":
        stepPlaybackSpeed(direction: -1)
        revealHudAndScheduleAutoHide()
        return true
      case "]":
        stepPlaybackSpeed(direction: 1)
        revealHudAndScheduleAutoHide()
        return true
      case "n":
        switchToNextItem()
        return true
      case "p":
        switchToPreviousItem()
        return true
      default:
        return false
      }
    }
  }

  private func handleVideoSkipUpdatedNotification(_ note: Notification) {
    guard !isCurrentLive else { return }
    let info = note.userInfo ?? [:]
    if (info["clearAll"] as? Bool) == true {
      controller.updateSkipConfiguration(
        introSec: store.settings.skipIntroSec,
        outroSec: store.settings.skipOutroSec
      )
      return
    }
    let updatedVideoId = (info["videoId"] as? String) ?? ""
    guard updatedVideoId == request.videoId else { return }
    let updatedSiteKey = (info["siteKey"] as? String) ?? ""
    let resolvedKey = controller.currentResolution?.resolvedSiteKey ?? ""
    guard updatedSiteKey.isEmpty || updatedSiteKey == request.siteKey || updatedSiteKey == resolvedKey else {
      return
    }
    let perVideoIntro = (info["skipIntroSec"] as? NSNumber)?.intValue ?? 0
    let perVideoOutro = (info["skipOutroSec"] as? NSNumber)?.intValue ?? 0
    let effectiveIntro = perVideoIntro > 0 ? perVideoIntro : store.settings.skipIntroSec
    let effectiveOutro = perVideoOutro > 0 ? perVideoOutro : store.settings.skipOutroSec
    controller.updateSkipConfiguration(introSec: effectiveIntro, outroSec: effectiveOutro)
  }

  private func handlePlayerMenuCommand(_ command: String) {
    switch command {
    case "togglePlay":
      togglePlayPauseWithHudFeedback()
    case "seekBackward":
      controller.seekRelative(-10.0)
      revealHudAndScheduleAutoHide()
    case "seekForward":
      controller.seekRelative(10.0)
      revealHudAndScheduleAutoHide()
    case "volumeUp":
      controller.adjustVolume(by: 5.0)
      revealHudAndScheduleAutoHide()
    case "volumeDown":
      controller.adjustVolume(by: -5.0)
      revealHudAndScheduleAutoHide()
    case "toggleMute":
      controller.toggleMute()
      revealHudAndScheduleAutoHide()
    case "toggleDanmaku":
      toggleDanmakuEnabled()
      revealHudAndScheduleAutoHide()
    case "cycleSubtitle":
      cycleSubtitleTrack()
      revealHudAndScheduleAutoHide()
    case "previousEpisode":
      switchToPreviousItem()
    case "nextEpisode":
      switchToNextItem()
    case "toggleFullscreen":
      toggleWindowFullScreen()
    case "speedDown":
      stepPlaybackSpeed(direction: -1)
      revealHudAndScheduleAutoHide()
    case "speedUp":
      stepPlaybackSpeed(direction: 1)
      revealHudAndScheduleAutoHide()
    default:
      break
    }
  }

  // MARK: - Formatting & Parsing Helpers

  private func formatSpeedLabel(_ value: Double) -> String {
    if abs(value - value.rounded()) < 0.01 {
      return String(format: "%.1f×", value)
    }
    return String(format: "%.2g×", value)
  }

  private func iconNameForStatusHint(_ hint: String) -> String {
    if hint.contains("静音") { return "speaker.slash.fill" }
    if hint.contains("音量") { return volumeSymbolName }
    if hint.contains("倍速") { return "gauge.with.needle" }
    if hint.contains("字幕") { return "captions.bubble.fill" }
    if hint.contains("音轨") { return "hifispeaker.fill" }
    if hint.contains("弹幕") { return "text.bubble.fill" }
    if hint.contains("Anime4K") { return "sparkles" }
    if hint.contains("广告") { return "shield.checkmark.fill" }
    if hint.contains("定时") { return "moon.stars.fill" }
    if hint.contains("跳过") { return "forward.end.fill" }
    if hint.hasPrefix("+") { return "goforward.10" }
    if hint.hasPrefix("-") { return "gobackward.10" }
    return "info.circle.fill"
  }

  private static func extractEpisodeNumber(from name: String) -> Int? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let patterns = [
      #"(?:第|EP|E|ep|e)\s*0*(\d{1,4})"#,
      #"^\s*0*(\d{1,4})\s*(?:集|话|話|期)?$"#,
      #"(?:^|\D)0*(\d{1,4})(?:\D|$)"#,
    ]
    let fullRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
    for pattern in patterns {
      if let regex = try? NSRegularExpression(pattern: pattern, options: []),
         let match = regex.firstMatch(in: trimmed, options: [], range: fullRange),
         match.numberOfRanges >= 2,
         let numRange = Range(match.range(at: 1), in: trimmed),
         let num = Int(trimmed[numRange]),
         num > 0 {
        return num
      }
    }
    return nil
  }
}
