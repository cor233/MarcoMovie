// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import Foundation
import QuartzCore
import SwiftUI

// MARK: - Block Rule Matcher

private struct MarcoDanmakuCompiledRule {
  let rawPattern: String
  let regex: NSRegularExpression?
  let lowerKeyword: String

  init?(rule: String) {
    let trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    self.rawPattern = trimmed

    if trimmed.hasPrefix("/"), trimmed.count >= 2 {
      let body = String(trimmed.dropFirst())
      if let lastSlash = body.lastIndex(of: "/"), lastSlash != body.startIndex {
        let pattern = String(body[..<lastSlash])
        let flags = String(body[body.index(after: lastSlash)...])
        var options: NSRegularExpression.Options = [.caseInsensitive]
        if flags.contains("s") {
          options.insert(.dotMatchesLineSeparators)
        }
        if flags.contains("m") {
          options.insert(.anchorsMatchLines)
        }
        if let compiled = try? NSRegularExpression(pattern: pattern, options: options) {
          self.regex = compiled
          self.lowerKeyword = ""
          return
        }
      }
    }

    self.regex = nil
    self.lowerKeyword = trimmed.lowercased()
  }

  func matches(_ text: String, lowercasedText: String) -> Bool {
    if let regex = regex {
      let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
      return regex.firstMatch(in: text, options: [], range: nsRange) != nil
    }
    guard !lowerKeyword.isEmpty else { return false }
    return lowercasedText.contains(lowerKeyword)
  }
}

// MARK: - Prepared & Laid-Out Danmaku Models

private struct MarcoDanmakuPreparedComment {
  let id: String
  let timeSec: Double
  let text: String
  let mode: Int // 1 = scroll RTL, 4 = bottom pinned, 5 = top pinned
  let color: Color
  let widthFactor: Double

  static func estimateWidthFactor(for text: String) -> Double {
    var units: Double = 0
    for scalar in text.unicodeScalars {
      let v = scalar.value
      if (v >= 0x1100 && v <= 0x115F)
        || (v >= 0x2E80 && v <= 0xA4CF)
        || (v >= 0xAC00 && v <= 0xD7A3)
        || (v >= 0xF900 && v <= 0xFAFF)
        || (v >= 0xFE10 && v <= 0xFE6F)
        || (v >= 0xFF00 && v <= 0xFF60)
        || (v >= 0x1F300 && v <= 0x1FAFF) {
        units += 1.04
      } else if scalar == " " {
        units += 0.34
      } else if v >= 0x41 && v <= 0x5A {
        units += 0.66
      } else {
        units += 0.56
      }
    }
    return max(1.0, units)
  }

  static func color(fromHex hex: UInt32) -> Color {
    let r = Double((hex >> 16) & 0xFF) / 255.0
    let g = Double((hex >> 8) & 0xFF) / 255.0
    let b = Double(hex & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
  }
}

private struct MarcoDanmakuLayoutItem {
  let preparedIndex: Int
  let lane: Int
  let startTime: Double
  let endTime: Double
  let estimatedWidth: Double
  let mode: Int
}

private struct MarcoDanmakuLayoutKey: Equatable {
  let widthBucket: Int
  let heightBucket: Int
  let fontSizeTenths: Int
  let speedHundredths: Int
  let areaHundredths: Int
  let maxRows: Int
  let showScroll: Bool
  let showTop: Bool
  let showBottom: Bool
  let dataVersion: Int
}

struct MarcoDanmakuRenderItem: Sendable {
  let id: String
  let text: String
  let color: Color
  let x: CGFloat
  let y: CGFloat
  let fontSize: CGFloat
  let mode: Int
}

// MARK: - High-Framerate Deterministic Danmaku Engine

@MainActor
final class MarcoDanmakuEngine: ObservableObject {
  @Published private(set) var comments: [MarcoDanmuComment] = []
  @Published private(set) var filteredCount: Int = 0
  @Published var settings: MarcoDanmuSettings = MarcoDanmuSettings()
  @Published private(set) var sessionId: String = ""
  @Published private(set) var matchedTitle: String = ""
  @Published private(set) var episodeTitle: String = ""
  @Published private(set) var candidates: [MarcoDanmuCandidate] = []
  @Published private(set) var selectedAnimeId: Int? = nil
  @Published var isLoading: Bool = false
  @Published var statusText: String = ""
  @Published private(set) var renderRevision: UInt64 = 0

  // Prepared & deterministically laid-out caches (non-@Published to avoid view-update mutation warnings)
  private var preparedComments: [MarcoDanmakuPreparedComment] = []
  private var layoutItems: [MarcoDanmakuLayoutItem] = []
  private var maxItemDuration: Double = 10.0
  private var dataVersion: Int = 0
  private var cachedLayoutKey: MarcoDanmakuLayoutKey?

  // Monotonic display-clock interpolation state for butter-smooth 60/120Hz ProMotion scrolling
  private var anchorMediaTime: Double = 0.0
  private var anchorHostTime: CFTimeInterval = CACurrentMediaTime()
  private var clockIsPlaying: Bool = false
  private var clockSpeed: Double = 1.0

  private static let pinnedDisplayDuration: Double = 4.0
  private static let baseScrollDuration: Double = 8.0
  private static let topSafeMargin: Double = 18.0
  private static let bottomHudClearanceWhenVisible: Double = 138.0
  private static let bottomHudClearanceWhenHidden: Double = 54.0

  // MARK: - Session & Settings Management

  func load(payload: MarcoDanmuSessionPayload?, selectedAnimeId: Int? = nil) {
    guard let payload = payload else {
      clear()
      return
    }
    self.sessionId = payload.sessionId
    self.matchedTitle = payload.matchedTitle
    self.episodeTitle = payload.episodeTitle
    self.candidates = payload.candidates
    self.selectedAnimeId = selectedAnimeId ?? payload.candidates.first?.animeId
    self.comments = payload.comments
    self.statusText = payload.comments.isEmpty
      ? "未匹配到弹幕"
      : "已载入 \(payload.comments.count) 条弹幕"
    rebuildPreparedComments()
    bumpRevision()
  }

  func updateCandidates(_ newCandidates: [MarcoDanmuCandidate], statusMessage: String? = nil) {
    self.candidates = newCandidates
    if let msg = statusMessage {
      self.statusText = msg
    }
    bumpRevision()
  }

  func clear() {
    sessionId = ""
    matchedTitle = ""
    episodeTitle = ""
    candidates = []
    selectedAnimeId = nil
    comments = []
    filteredCount = 0
    preparedComments = []
    layoutItems = []
    cachedLayoutKey = nil
    dataVersion &+= 1
    statusText = ""
    bumpRevision()
  }

  func updateSettings(_ newSettings: MarcoDanmuSettings) {
    let blockRulesChanged = (settings.blockRules != newSettings.blockRules)
    let layoutAffectingChanged =
      settings.fontSize != newSettings.fontSize
      || settings.speedMultiplier != newSettings.speedMultiplier
      || settings.displayArea != newSettings.displayArea
      || settings.maxRows != newSettings.maxRows
      || settings.showScroll != newSettings.showScroll
      || settings.showTop != newSettings.showTop
      || settings.showBottom != newSettings.showBottom

    settings = newSettings

    if blockRulesChanged {
      rebuildPreparedComments()
    } else if layoutAffectingChanged {
      cachedLayoutKey = nil
    }
    bumpRevision()
  }

  func syncPlaybackClock(position: Double, isPlaying: Bool, playbackSpeed: Double) {
    let now = CACurrentMediaTime()
    let safePos = position.isFinite ? max(0.0, position) : 0.0
    let safeSpeed = playbackSpeed.isFinite ? min(4.0, max(0.25, playbackSpeed)) : 1.0

    let predicted = interpolatedPlaybackTime(atHostTime: now)
    let stateUnchanged = (isPlaying == clockIsPlaying) && (abs(safeSpeed - clockSpeed) < 0.005)
    let drift = safePos - predicted

    if isPlaying && stateUnchanged && abs(drift) < 0.14 {
      // Gently phase-lock clock to mpv time-pos updates so 120Hz ProMotion has zero micro-stutter
      anchorMediaTime = max(0.0, predicted + drift * 0.32)
      anchorHostTime = now
    } else {
      anchorMediaTime = safePos
      anchorHostTime = now
      clockIsPlaying = isPlaying
      clockSpeed = safeSpeed
      if !isPlaying || abs(drift) >= 0.25 {
        bumpRevision()
      }
    }
  }

  func interpolatedPlaybackTime(atHostTime nowHostTime: CFTimeInterval = CACurrentMediaTime()) -> Double {
    guard clockIsPlaying else { return anchorMediaTime }
    let elapsed = max(0.0, min(0.85, nowHostTime - anchorHostTime))
    return anchorMediaTime + elapsed * clockSpeed
  }

  /// Triggers a single Canvas repaint for discrete clock discontinuities (e.g. seek/scrub while paused)
  /// without ever firing during continuous playback.
  func notifyClockDiscontinuity() {
    bumpRevision()
  }

  // MARK: - Frame Render Computation

  func activeRenderItems(
    forHostTime hostTime: CFTimeInterval,
    canvasSize: CGSize,
    hudVisible: Bool
  ) -> [MarcoDanmakuRenderItem] {
    let playbackTime = interpolatedPlaybackTime(atHostTime: hostTime)
    return activeRenderItems(
      atPlaybackTime: playbackTime,
      canvasSize: canvasSize,
      hudVisible: hudVisible
    )
  }

  func activeRenderItems(
    atPlaybackTime playbackTime: Double,
    canvasSize: CGSize,
    hudVisible: Bool
  ) -> [MarcoDanmakuRenderItem] {
    guard settings.enabled,
          canvasSize.width >= 80,
          canvasSize.height >= 60,
          !preparedComments.isEmpty else {
      return []
    }

    ensureDeterministicLayout(canvasSize: canvasSize)
    guard !layoutItems.isEmpty else { return [] }

    let adjustedTime = playbackTime + Double(settings.timeOffsetMs) / 1000.0
    let windowStart = adjustedTime - maxItemDuration - 0.5
    let startIdx = lowerBoundStartTime(windowStart)

    let fontSize = clampedFontSize
    let rowHeight = computeRowHeight(fontSize: fontSize)
    let canvasWidth = Double(canvasSize.width)
    let canvasHeight = Double(canvasSize.height)
    let bottomClearance = hudVisible
      ? Self.bottomHudClearanceWhenVisible
      : Self.bottomHudClearanceWhenHidden

    var results: [MarcoDanmakuRenderItem] = []
    results.reserveCapacity(48)

    for idx in startIdx..<layoutItems.count {
      let item = layoutItems[idx]
      if item.startTime > adjustedTime {
        break
      }
      if adjustedTime >= item.endTime {
        continue
      }
      guard item.preparedIndex >= 0 && item.preparedIndex < preparedComments.count else {
        continue
      }

      let prepared = preparedComments[item.preparedIndex]
      let duration = max(0.01, item.endTime - item.startTime)
      let progress = (adjustedTime - item.startTime) / duration
      guard progress >= 0.0 && progress <= 1.0 else { continue }

      switch item.mode {
      case 5:
        // Top pinned centered comment
        let y = Self.topSafeMargin + Double(item.lane) * rowHeight
        guard y + rowHeight <= canvasHeight - bottomClearance else { continue }
        results.append(
          MarcoDanmakuRenderItem(
            id: prepared.id,
            text: prepared.text,
            color: prepared.color,
            x: CGFloat(canvasWidth * 0.5),
            y: CGFloat(y),
            fontSize: CGFloat(fontSize),
            mode: 5
          )
        )

      case 4:
        // Bottom pinned centered comment strictly above HUD clearance
        let y = canvasHeight - bottomClearance - Double(item.lane + 1) * rowHeight
        guard y >= Self.topSafeMargin else { continue }
        results.append(
          MarcoDanmakuRenderItem(
            id: prepared.id,
            text: prepared.text,
            color: prepared.color,
            x: CGFloat(canvasWidth * 0.5),
            y: CGFloat(y),
            fontSize: CGFloat(fontSize),
            mode: 4
          )
        )

      default:
        // Mode 1: Scrolling right-to-left
        let totalTravel = canvasWidth + item.estimatedWidth
        let x = canvasWidth - progress * totalTravel
        let y = Self.topSafeMargin + Double(item.lane) * rowHeight
        guard y + rowHeight <= canvasHeight - 16.0 else { continue }
        results.append(
          MarcoDanmakuRenderItem(
            id: prepared.id,
            text: prepared.text,
            color: prepared.color,
            x: CGFloat(x),
            y: CGFloat(y),
            fontSize: CGFloat(fontSize),
            mode: 1
          )
        )
      }
    }

    return results
  }

  // MARK: - Internal Pre-Filtering & Deterministic Collision-Free Layout

  private var clampedFontSize: Double {
    min(40.0, max(12.0, settings.fontSize.isFinite ? settings.fontSize : 20.0))
  }

  private var clampedSpeedMultiplier: Double {
    min(3.0, max(0.35, settings.speedMultiplier.isFinite ? settings.speedMultiplier : 1.0))
  }

  private var clampedDisplayArea: Double {
    min(1.0, max(0.25, settings.displayArea.isFinite ? settings.displayArea : 0.50))
  }

  private var clampedMaxRows: Int {
    min(24, max(1, settings.maxRows))
  }

  private func computeRowHeight(fontSize: Double) -> Double {
    max(22.0, fontSize * 1.40)
  }

  private func bumpRevision() {
    renderRevision &+= 1
  }

  private func rebuildPreparedComments() {
    let compiledRules = settings.blockRules.compactMap { MarcoDanmakuCompiledRule(rule: $0) }
    var prepared: [MarcoDanmakuPreparedComment] = []
    prepared.reserveCapacity(comments.count)

    for raw in comments {
      let cleanedText = raw.text
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanedText.isEmpty, raw.timeSec.isFinite, raw.timeSec >= 0 else { continue }

      if !compiledRules.isEmpty {
        let lower = cleanedText.lowercased()
        let blocked = compiledRules.contains { $0.matches(cleanedText, lowercasedText: lower) }
        if blocked { continue }
      }

      let normalizedMode: Int
      switch raw.mode {
      case 4: normalizedMode = 4
      case 5: normalizedMode = 5
      default: normalizedMode = 1
      }

      prepared.append(
        MarcoDanmakuPreparedComment(
          id: raw.id,
          timeSec: raw.timeSec,
          text: cleanedText,
          mode: normalizedMode,
          color: MarcoDanmakuPreparedComment.color(fromHex: raw.colorHex),
          widthFactor: MarcoDanmakuPreparedComment.estimateWidthFactor(for: cleanedText)
        )
      )
    }

    prepared.sort { lhs, rhs in
      if lhs.timeSec != rhs.timeSec {
        return lhs.timeSec < rhs.timeSec
      }
      return lhs.id < rhs.id
    }

    preparedComments = prepared
    filteredCount = prepared.count
    dataVersion &+= 1
    cachedLayoutKey = nil
  }

  private func ensureDeterministicLayout(canvasSize: CGSize) {
    let widthBucket = max(2, Int((Double(canvasSize.width) / 40.0).rounded()))
    let heightBucket = max(2, Int((Double(canvasSize.height) / 40.0).rounded()))
    let fontSize = clampedFontSize
    let speed = clampedSpeedMultiplier
    let area = clampedDisplayArea
    let maxRows = clampedMaxRows

    let key = MarcoDanmakuLayoutKey(
      widthBucket: widthBucket,
      heightBucket: heightBucket,
      fontSizeTenths: Int((fontSize * 10.0).rounded()),
      speedHundredths: Int((speed * 100.0).rounded()),
      areaHundredths: Int((area * 100.0).rounded()),
      maxRows: maxRows,
      showScroll: settings.showScroll,
      showTop: settings.showTop,
      showBottom: settings.showBottom,
      dataVersion: dataVersion
    )

    if cachedLayoutKey == key {
      return
    }

    let layoutWidth = Double(widthBucket) * 40.0
    let layoutHeight = Double(heightBucket) * 40.0
    let rowHeight = computeRowHeight(fontSize: fontSize)

    let usableScrollHeight = max(rowHeight, (layoutHeight - Self.topSafeMargin - 20.0) * area)
    let allowedRows = max(1, min(maxRows, Int(floor(usableScrollHeight / rowHeight))))
    let topMaxRows = max(1, min(allowedRows, 6))
    let usableBottomHeight = max(
      rowHeight,
      layoutHeight - Self.bottomHudClearanceWhenVisible - Self.topSafeMargin
    )
    let bottomMaxRows = max(
      1,
      min(max(2, allowedRows / 2), min(5, Int(floor(usableBottomHeight / rowHeight))))
    )

    let scrollDuration = max(2.6, Self.baseScrollDuration / speed)
    let horizontalGap = max(24.0, fontSize * 1.35)

    struct ScrollLaneState {
      var occupied: Bool = false
      var startTime: Double = 0
      var endTime: Double = 0
      var width: Double = 0
      var velocity: Double = 1
    }

    var scrollLanes = Array(repeating: ScrollLaneState(), count: allowedRows)
    var topLaneFreeAt = Array(repeating: -Double.greatestFiniteMagnitude, count: topMaxRows)
    var bottomLaneFreeAt = Array(repeating: -Double.greatestFiniteMagnitude, count: bottomMaxRows)

    var compiled: [MarcoDanmakuLayoutItem] = []
    compiled.reserveCapacity(preparedComments.count)
    var longestDuration: Double = max(scrollDuration, Self.pinnedDisplayDuration)

    for (idx, comment) in preparedComments.enumerated() {
      let t = comment.timeSec

      switch comment.mode {
      case 5:
        guard settings.showTop else { continue }
        var chosenLane: Int?
        for lane in 0..<topMaxRows {
          if t >= topLaneFreeAt[lane] {
            chosenLane = lane
            break
          }
        }
        guard let lane = chosenLane else { continue }
        let endT = t + Self.pinnedDisplayDuration
        topLaneFreeAt[lane] = endT + 0.05
        compiled.append(
          MarcoDanmakuLayoutItem(
            preparedIndex: idx,
            lane: lane,
            startTime: t,
            endTime: endT,
            estimatedWidth: 0,
            mode: 5
          )
        )

      case 4:
        guard settings.showBottom else { continue }
        var chosenLane: Int?
        for lane in 0..<bottomMaxRows {
          if t >= bottomLaneFreeAt[lane] {
            chosenLane = lane
            break
          }
        }
        guard let lane = chosenLane else { continue }
        let endT = t + Self.pinnedDisplayDuration
        bottomLaneFreeAt[lane] = endT + 0.05
        compiled.append(
          MarcoDanmakuLayoutItem(
            preparedIndex: idx,
            lane: lane,
            startTime: t,
            endTime: endT,
            estimatedWidth: 0,
            mode: 4
          )
        )

      default:
        guard settings.showScroll else { continue }
        let estWidth = max(fontSize * 1.6, comment.widthFactor * fontSize + 20.0)
        // Slightly lengthen very long sentences so their speed stays comfortable to read
        let lengthBoost = min(2.2, max(0.0, (estWidth - layoutWidth * 0.32) / max(1.0, layoutWidth) * 3.0))
        let itemDuration = scrollDuration + lengthBoost
        if itemDuration > longestDuration {
          longestDuration = itemDuration
        }
        let velocity = (layoutWidth + estWidth) / itemDuration

        var chosenLane: Int?
        for lane in 0..<allowedRows {
          let prev = scrollLanes[lane]
          if !prev.occupied || t >= prev.endTime {
            chosenLane = lane
            break
          }

          // Condition 1: Previous comment's tail has cleared the right edge + gap
          let tailClearTime = prev.startTime + (prev.width + horizontalGap) / max(1.0, prev.velocity)
          guard t >= tailClearTime else { continue }

          // Condition 2: Faster incoming comment must not catch up to previous comment before it exits left
          let distanceCoveredByPrevExit = (prev.endTime - t) * velocity
          if distanceCoveredByPrevExit <= layoutWidth - horizontalGap {
            chosenLane = lane
            break
          }
        }

        guard let lane = chosenLane else { continue }
        let endT = t + itemDuration
        scrollLanes[lane] = ScrollLaneState(
          occupied: true,
          startTime: t,
          endTime: endT,
          width: estWidth,
          velocity: velocity
        )
        compiled.append(
          MarcoDanmakuLayoutItem(
            preparedIndex: idx,
            lane: lane,
            startTime: t,
            endTime: endT,
            estimatedWidth: estWidth,
            mode: 1
          )
        )
      }
    }

    layoutItems = compiled
    maxItemDuration = longestDuration
    cachedLayoutKey = key
  }

  private func lowerBoundStartTime(_ target: Double) -> Int {
    var low = 0
    var high = layoutItems.count
    while low < high {
      let mid = low + ((high - low) >> 1)
      if layoutItems[mid].startTime < target {
        low = mid + 1
      } else {
        high = mid
      }
    }
    return low
  }
}

// MARK: - High-Framerate ProMotion SwiftUI Canvas Layer

@MainActor
struct MarcoDanmakuCanvasView: View {
  @ObservedObject var engine: MarcoDanmakuEngine
  let isPlaying: Bool
  let hudVisible: Bool
  let clockProvider: (() -> Double)?

  init(
    engine: MarcoDanmakuEngine,
    isPlaying: Bool,
    hudVisible: Bool,
    clockProvider: (() -> Double)? = nil
  ) {
    self.engine = engine
    self.isPlaying = isPlaying
    self.hudVisible = hudVisible
    self.clockProvider = clockProvider
  }

  var body: some View {
    if engine.settings.enabled && engine.filteredCount > 0 {
      GeometryReader { proxy in
        TimelineView(.animation(paused: !isPlaying)) { timeline in
          danmakuCanvas(size: proxy.size, tickDate: timeline.date, revision: engine.renderRevision)
        }
      }
      .allowsHitTesting(false)
    }
  }

  @ViewBuilder
  private func danmakuCanvas(size: CGSize, tickDate: Date, revision: UInt64) -> some View {
    // Directly read the lock-free atomic playback clock on every display-link frame tick
    // without observing controller.position or triggering any parent SwiftUI view redraw.
    let rawPlaybackTime = clockProvider?() ?? engine.interpolatedPlaybackTime()
    let livePlaybackTime = (rawPlaybackTime.isFinite ? max(0.0, rawPlaybackTime) : 0.0)
      + (tickDate.timeIntervalSinceReferenceDate * 0.0)
      + Double(revision & 0)
    let renderItems = engine.activeRenderItems(
      atPlaybackTime: livePlaybackTime,
      canvasSize: size,
      hudVisible: hudVisible
    )
    let layerOpacity = min(1.0, max(0.15, engine.settings.opacity))

    if MarcoMetalCapabilities.supportsRenderBoxMetal {
      Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
        guard !renderItems.isEmpty else { return }
        context.opacity = layerOpacity

        for item in renderItems {
          let font = Font.system(size: item.fontSize, weight: .semibold, design: .default)
          let anchor: UnitPoint = (item.mode == 4 || item.mode == 5) ? .top : .topLeading

          let outlineResolved = context.resolve(
            Text(item.text)
              .font(font)
              .foregroundColor(Color.black.opacity(0.86))
          )
          let foregroundResolved = context.resolve(
            Text(item.text)
              .font(font)
              .foregroundColor(item.color)
          )

          let x = item.x
          let y = item.y

          // Crisp dark stroke outline + soft drop shadow for legibility over bright 4K HDR highlights
          context.draw(outlineResolved, at: CGPoint(x: x - 0.9, y: y), anchor: anchor)
          context.draw(outlineResolved, at: CGPoint(x: x + 0.9, y: y), anchor: anchor)
          context.draw(outlineResolved, at: CGPoint(x: x, y: y - 0.9), anchor: anchor)
          context.draw(outlineResolved, at: CGPoint(x: x, y: y + 1.0), anchor: anchor)
          context.draw(outlineResolved, at: CGPoint(x: x + 1.1, y: y + 1.3), anchor: anchor)
          context.draw(foregroundResolved, at: CGPoint(x: x, y: y), anchor: anchor)
        }
      }
    } else {
      ZStack(alignment: .topLeading) {
        ForEach(renderItems, id: \.id) { item in
          Text(item.text)
            .font(.system(size: item.fontSize, weight: .semibold, design: .default))
            .foregroundColor(item.color)
            .shadow(color: Color.black.opacity(0.86), radius: 1.4, x: 0.8, y: 1.0)
            .offset(x: item.x, y: item.y)
        }
      }
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .opacity(layerOpacity)
    }
  }
}
