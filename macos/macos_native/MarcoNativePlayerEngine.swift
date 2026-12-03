// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AVKit
import AppKit
import Combine
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import os

// MARK: - Playback Backend Kind

enum MarcoPlayerBackendKind: String, CaseIterable {
  case libmpv = "libmpv · VideoToolbox"
  case mdkMetal = "MDK · Metal (杜比视界)"
  case avPlayer = "AVPlayer (回退)"

  var displayName: String { rawValue }
}

// MARK: - Lock-Free/Unfair-Lock Atomic Playback Clock & Decoupled Timeline State

struct MarcoPlaybackClockSnapshot: Sendable {
  var positionSeconds: Double = 0
  var durationSeconds: Double = 0
  var bufferedSeconds: Double = 0
  var videoFps: Double = 0
  var cacheSpeedBytesPerSec: Double = 0
  var mediaTimestamp: CFTimeInterval = CACurrentMediaTime()
  var isPlaying: Bool = false
  var isBuffering: Bool = false
  var isScrubbing: Bool = false
  var scrubSeconds: Double = 0
  var playbackRate: Double = 1.0
}

/// Thread-safe playback clock backed by `OSAllocatedUnfairLock` (macOS 14.0+).
/// Updated directly from libmpv's background event queue and AVPlayer observers
/// with zero SwiftUI `@Published` mutations so 60/120Hz Danmaku Canvas and
/// full-screen playback operate with zero parent view redraws.
final class MarcoAtomicPlaybackClock: Sendable {
  private let storage = OSAllocatedUnfairLock(initialState: MarcoPlaybackClockSnapshot())

  func snapshot() -> MarcoPlaybackClockSnapshot {
    storage.withLock { $0 }
  }

  /// Returns smoothly interpolated live playback timestamp in seconds for 60/120Hz
  /// display-clock consumers (Danmaku Canvas & HUD scrub bar).
  func interpolatedPosition(at now: CFTimeInterval = CACurrentMediaTime()) -> Double {
    storage.withLock { state in
      if state.isScrubbing {
        return max(0.0, state.scrubSeconds.isFinite ? state.scrubSeconds : state.positionSeconds)
      }
      guard state.isPlaying && !state.isBuffering else {
        return max(0.0, state.positionSeconds)
      }
      let elapsed = max(0.0, min(0.85, now - state.mediaTimestamp))
      let advanced = state.positionSeconds + elapsed * state.playbackRate
      if state.durationSeconds > 0 {
        return min(state.durationSeconds, max(0.0, advanced))
      }
      return max(0.0, advanced)
    }
  }

  func currentPosition() -> Double {
    storage.withLock { $0.positionSeconds }
  }

  func currentDuration() -> Double {
    storage.withLock { $0.durationSeconds }
  }

  func currentBufferedPosition() -> Double {
    storage.withLock { $0.bufferedSeconds }
  }

  func currentVideoFps() -> Double {
    storage.withLock { $0.videoFps }
  }

  func currentCacheSpeedBytesPerSec() -> Double {
    storage.withLock { $0.cacheSpeedBytesPerSec }
  }

  /// Updates the anchor from libmpv/AVPlayer `time-pos` ticks using gentle phase-locking
  /// during steady playback so 120Hz ProMotion Danmaku has zero micro-jitter.
  func updatePosition(_ position: Double, now: CFTimeInterval = CACurrentMediaTime()) {
    let safePos = position.isFinite ? max(0.0, position) : 0.0
    storage.withLock { state in
      if state.isPlaying && !state.isBuffering && !state.isScrubbing {
        let elapsed = max(0.0, min(0.85, now - state.mediaTimestamp))
        let predicted = state.positionSeconds + elapsed * state.playbackRate
        let drift = safePos - predicted
        if abs(drift) < 0.14 {
          state.positionSeconds = max(0.0, predicted + drift * 0.35)
        } else {
          state.positionSeconds = safePos
        }
      } else {
        state.positionSeconds = safePos
      }
      state.mediaTimestamp = now
    }
  }

  func setPositionImmediate(_ position: Double, now: CFTimeInterval = CACurrentMediaTime()) {
    let safePos = position.isFinite ? max(0.0, position) : 0.0
    storage.withLock { state in
      state.positionSeconds = safePos
      state.mediaTimestamp = now
    }
  }

  func updateDuration(_ duration: Double) {
    let safeDur = duration.isFinite ? max(0.0, duration) : 0.0
    storage.withLock { state in
      state.durationSeconds = safeDur
    }
  }

  func updateBufferedPosition(_ buffered: Double) {
    let safeBuf = buffered.isFinite ? max(0.0, buffered) : 0.0
    storage.withLock { state in
      state.bufferedSeconds = safeBuf
    }
  }

  func updateVideoFps(_ fps: Double) {
    guard fps.isFinite && fps > 0 else { return }
    storage.withLock { state in
      state.videoFps = fps
    }
  }

  func updateCacheSpeed(_ bytesPerSec: Double) {
    let safeSpeed = bytesPerSec.isFinite ? max(0.0, bytesPerSec) : 0.0
    storage.withLock { state in
      state.cacheSpeedBytesPerSec = safeSpeed
    }
  }

  func updatePlaybackState(
    isPlaying: Bool? = nil,
    isBuffering: Bool? = nil,
    playbackRate: Double? = nil,
    now: CFTimeInterval = CACurrentMediaTime()
  ) {
    storage.withLock { state in
      if state.isPlaying && !state.isBuffering && !state.isScrubbing {
        let elapsed = max(0.0, min(0.85, now - state.mediaTimestamp))
        let advanced = state.positionSeconds + elapsed * state.playbackRate
        state.positionSeconds = state.durationSeconds > 0
          ? min(state.durationSeconds, max(0.0, advanced))
          : max(0.0, advanced)
      }
      if let playing = isPlaying {
        state.isPlaying = playing
      }
      if let buffering = isBuffering {
        state.isBuffering = buffering
      }
      if let rate = playbackRate, rate.isFinite {
        state.playbackRate = min(4.0, max(0.25, rate))
      }
      state.mediaTimestamp = now
    }
  }

  func setScrubbing(
    _ scrubbing: Bool,
    scrubSeconds: Double? = nil,
    now: CFTimeInterval = CACurrentMediaTime()
  ) {
    storage.withLock { state in
      state.isScrubbing = scrubbing
      if let sec = scrubSeconds, sec.isFinite {
        state.scrubSeconds = max(0.0, sec)
      }
      if !scrubbing {
        state.mediaTimestamp = now
      }
    }
  }

  func reset(
    initialPosition: Double = 0,
    playbackRate: Double = 1.0,
    now: CFTimeInterval = CACurrentMediaTime()
  ) {
    let safePos = initialPosition.isFinite ? max(0.0, initialPosition) : 0.0
    let safeRate = playbackRate.isFinite ? min(4.0, max(0.25, playbackRate)) : 1.0
    storage.withLock { state in
      state.positionSeconds = safePos
      state.durationSeconds = 0
      state.bufferedSeconds = 0
      state.videoFps = 0
      state.cacheSpeedBytesPerSec = 0
      state.mediaTimestamp = now
      state.isPlaying = false
      state.isBuffering = false
      state.isScrubbing = false
      state.scrubSeconds = safePos
      state.playbackRate = safeRate
    }
  }
}

/// Dedicated high-frequency playback telemetry store observed ONLY by compact leaf HUD views
/// (scrub bar, time readout, FPS badge, buffering speed pill) so `MarcoNativePlayerView`
/// performs zero SwiftUI view recomputations during uninterrupted playback.
@MainActor
final class MarcoPlayerTimelineState: ObservableObject {
  @Published var position: Double = 0
  @Published var bufferedPosition: Double = 0
  @Published var duration: Double = 0
  @Published var videoFps: Double = 0
  @Published var fpsText: String = ""
  @Published var cacheSpeedBytesPerSec: Double = 0
  @Published var bitrateKbps: Double = 0
  @Published var isScrubbing: Bool = false
  @Published var scrubTime: Double = 0

  func reset(initialPosition: Double = 0) {
    let clamped = initialPosition.isFinite ? max(0, initialPosition) : 0
    if position != clamped { position = clamped }
    if bufferedPosition != 0 { bufferedPosition = 0 }
    if duration != 0 { duration = 0 }
    if videoFps != 0 { videoFps = 0 }
    if !fpsText.isEmpty { fpsText = "" }
    if cacheSpeedBytesPerSec != 0 { cacheSpeedBytesPerSec = 0 }
    if bitrateKbps != 0 { bitrateKbps = 0 }
    if isScrubbing { isScrubbing = false }
    if scrubTime != clamped { scrubTime = clamped }
  }

  func applySnapshot(_ snap: MarcoPlaybackClockSnapshot, force: Bool = false) {
    let clampedPos = snap.positionSeconds.isFinite ? max(0, snap.positionSeconds) : 0
    if force || abs(position - clampedPos) >= 0.04 {
      if position != clampedPos {
        position = clampedPos
      }
    }
    let clampedDur = snap.durationSeconds.isFinite ? max(0, snap.durationSeconds) : 0
    if force || abs(duration - clampedDur) >= 0.05 {
      if duration != clampedDur {
        duration = clampedDur
      }
    }
    let clampedBuf = snap.bufferedSeconds.isFinite ? max(0, snap.bufferedSeconds) : 0
    if force || abs(bufferedPosition - clampedBuf) >= 0.1 {
      if bufferedPosition != clampedBuf {
        bufferedPosition = clampedBuf
      }
    }
    let clampedFps = snap.videoFps.isFinite && snap.videoFps > 0 ? snap.videoFps : 0
    if force || abs(videoFps - clampedFps) >= 0.05 {
      if videoFps != clampedFps {
        videoFps = clampedFps
      }
      let nextFpsText = clampedFps > 0 ? String(format: "%.2f fps", clampedFps) : ""
      if fpsText != nextFpsText {
        fpsText = nextFpsText
      }
    }
    let clampedSpeed = snap.cacheSpeedBytesPerSec.isFinite ? max(0, snap.cacheSpeedBytesPerSec) : 0
    if force || abs(cacheSpeedBytesPerSec - clampedSpeed) >= 512 || (clampedSpeed == 0 && cacheSpeedBytesPerSec != 0) {
      if cacheSpeedBytesPerSec != clampedSpeed {
        cacheSpeedBytesPerSec = clampedSpeed
      }
      let nextKbps = (clampedSpeed * 8.0) / 1000.0
      if bitrateKbps != nextKbps {
        bitrateKbps = nextKbps
      }
    }
  }
}

// MARK: - Pure Swift Subtitle Lift Geometry (Port of SubtitleLayoutGeometry)

/// Pure geometry helper matching `SubtitleLayoutGeometry.computeMpvSubPos(...)`
/// so HUD visibility changes immediately adjust libmpv `sub-pos` (`45...100`)
/// locally on macOS without Dart bridge round-trips.
///
/// Bottom-aligned ASS dialogue and bottom-half Blu-ray PGS bitmaps lift strictly
/// above the visible bottom HUD controls while ASS `\an8` top signs and explicit
/// `\pos` typesetting remain anchored at their native coordinates.
struct MarcoSubtitleLiftGeometry {
  static let defaultBottomPadding: Double = 24.0
  static let defaultHorizontalPadding: Double = 16.0
  static let defaultHudClearanceGap: Double = 16.0
  static let minMpvSubPos: Int = 45

  static func isBitmapSubtitleTrack(_ track: MarcoTrackInfo) -> Bool {
    if track.id == "no" || track.id == "auto" { return false }
    if track.isImage { return true }
    let codec = track.codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !codec.isEmpty else { return false }
    return codec.contains("pgs")
      || codec.contains("hdmv_pgs")
      || codec.contains("dvd_subtitle")
      || codec.contains("vobsub")
      || codec.contains("dvb_subtitle")
      || codec.contains("xsub")
      || codec.contains("bitmap")
  }

  static func isAssSubtitleTrack(_ track: MarcoTrackInfo) -> Bool {
    if track.id == "no" || track.id == "auto" { return false }
    let codec = track.codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if codec == "ass" || codec == "ssa" || codec.hasSuffix("/ass") || codec.hasSuffix("/ssa") {
      return true
    }
    if codec.isEmpty {
      let lowerTitle = track.title.lowercased()
      return lowerTitle.hasSuffix(".ass") || lowerTitle.hasSuffix(".ssa")
    }
    return false
  }

  /// Exact rectangle occupied by the visible video surface inside `viewport`.
  static func computeDisplayedVideoRect(
    viewport: CGSize,
    videoWidth: Int,
    videoHeight: Int,
    aspectMode: MarcoAspectMode
  ) -> CGRect {
    let vpW = Double(viewport.width)
    let vpH = Double(viewport.height)
    guard vpW > 0, vpH > 0 else { return .zero }

    let vw = videoWidth > 0 ? Double(videoWidth) : vpW
    let vh = videoHeight > 0 ? Double(videoHeight) : vpH

    switch aspectMode {
    case .fill, .cover:
      return CGRect(x: 0, y: 0, width: vpW, height: vpH)
    case .contain:
      let scale = min(vpW / vw, vpH / vh)
      let destW = vw * scale
      let destH = vh * scale
      return CGRect(
        x: (vpW - destW) / 2.0,
        y: (vpH - destH) / 2.0,
        width: destW,
        height: destH
      )
    }
  }

  /// Full unclipped rectangle of the scaled source video frame in viewport
  /// coordinates. For `.cover`, vertical or horizontal edges may extend outside
  /// `[0, viewport]` so libmpv's frame-relative `sub-pos` maps accurately onto
  /// visible screen coordinates.
  static func computeRenderedVideoRect(
    viewport: CGSize,
    videoWidth: Int,
    videoHeight: Int,
    aspectMode: MarcoAspectMode
  ) -> CGRect {
    let vpW = Double(viewport.width)
    let vpH = Double(viewport.height)
    guard vpW > 0, vpH > 0 else { return .zero }

    let vw = videoWidth > 0 ? Double(videoWidth) : vpW
    let vh = videoHeight > 0 ? Double(videoHeight) : vpH

    let fullW: Double
    let fullH: Double
    switch aspectMode {
    case .fill:
      fullW = vpW
      fullH = vpH
    case .contain:
      let scale = min(vpW / vw, vpH / vh)
      fullW = vw * scale
      fullH = vh * scale
    case .cover:
      let scale = max(vpW / vw, vpH / vh)
      fullW = vw * scale
      fullH = vh * scale
    }

    let left = (vpW - fullW) / 2.0
    let top = (vpH - fullH) / 2.0
    return CGRect(x: left, y: top, width: fullW, height: fullH)
  }

  /// Computes libmpv `sub-pos` (`45...100`, where `100` is native baseline).
  static func computeMpvSubPos(
    viewport: CGSize,
    videoWidth: Int,
    videoHeight: Int,
    aspectMode: MarcoAspectMode,
    hudControlsVisible: Bool,
    measuredBottomBarHeight: Double,
    baseBottomPadding: Double = defaultBottomPadding,
    clearanceGap: Double = defaultHudClearanceGap
  ) -> Int {
    let vpH = Double(viewport.height)
    guard vpH > 0 else { return 100 }

    let fullVideoRect = computeRenderedVideoRect(
      viewport: viewport,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      aspectMode: aspectMode
    )
    let fullHeight = Double(fullVideoRect.height)
    guard fullHeight > 0 else { return 100 }

    // Positive when letterboxed (black bar below video); negative in cover crop
    // when the bottom of the source frame is clipped below the viewport edge.
    let bottomMarginOrCrop = vpH - Double(fullVideoRect.maxY)

    let desiredBottomMargin: Double
    if hudControlsVisible && measuredBottomBarHeight > 0 {
      desiredBottomMargin = measuredBottomBarHeight + clearanceGap
    } else if bottomMarginOrCrop < 0 {
      desiredBottomMargin = max(0.0, baseBottomPadding)
    } else {
      return 100
    }

    let neededAboveVideoBottom = desiredBottomMargin - bottomMarginOrCrop
    if neededAboveVideoBottom <= 0 {
      return 100
    }

    let liftPercent = (neededAboveVideoBottom / fullHeight) * 100.0
    let computed = Int(floor(100.0 - liftPercent))
    return min(100, max(minMpvSubPos, computed))
  }
}

// MARK: - Internal Engine Callbacks

struct MarcoEngineCallbacks {
  var onPositionChanged: ((Double) -> Void)?
  var onDurationChanged: ((Double) -> Void)?
  var onBufferedPositionChanged: ((Double) -> Void)?
  var onPausedChanged: ((Bool) -> Void)?
  var onBufferingChanged: ((Bool) -> Void)?
  var onVolumeChanged: ((Double) -> Void)?
  var onMutedChanged: ((Bool) -> Void)?
  var onSpeedChanged: ((Double) -> Void)?
  var onTracksChanged: (([MarcoTrackInfo], [MarcoTrackInfo], String, String) -> Void)?
  var onVideoParamsChanged: ((Int, Int, String, String) -> Void)?
  var onFpsChanged: ((Double) -> Void)?
  var onCacheSpeedChanged: ((Double) -> Void)?
  var onFileLoaded: (() -> Void)?
  var onFirstFrameReady: (() -> Void)?
  var onPlaybackEnded: (() -> Void)?
  var onPlaybackError: ((String) -> Void)?
  var onDolbyVisionDetected: ((String) -> Void)?
}

// MARK: - Native libmpv Engine (VideoToolbox + HDR BT.2390 + ASS/PGS + Anime4K)

final class MarcoLibmpvEngine {
  private static let defaultUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

  private let library: MarcoLibmpvLibrary
  private weak var renderLayer: MarcoMpvOpenGLLayer?
  private let playbackClock: MarcoAtomicPlaybackClock
  private let eventQueue = DispatchQueue(
    label: "com.pilipala.marcomovie.mpv.events",
    qos: .userInitiated
  )
  private static let teardownQueue = DispatchQueue(
    label: "com.pilipala.marcomovie.mpv.teardown",
    qos: .utility
  )
  private let handleLock = NSLock()
  private let eventLoopExitSemaphore = DispatchSemaphore(value: 0)

  private var handle: OpaquePointer?
  private var isShuttingDown: Bool = false
  private var eventLoopStarted: Bool = false

  // Session bookkeeping accessed on eventQueue / protected by stateLock
  private let stateLock = NSLock()
  private var pendingExternalAudioUrl: String = ""
  private var pendingResumeSec: Double = 0
  private var currentIsLive: Bool = false
  private var isActivePlayback: Bool = false
  private var didEmitEndedForCurrentLoad: Bool = false
  private var didReportDolbyVisionForCurrentLoad: Bool = false
  private var lastReportedDuration: Double = 0
  private var lastVideoWidth: Int = 0
  private var lastVideoHeight: Int = 0
  private var lastVideoCodec: String = ""
  private var lastPrimaries: String = ""
  private var lastGamma: String = ""
  private var lastColormatrix: String = ""
  private var lastAid: String = "auto"
  private var lastSid: String = "auto"

  var callbacks = MarcoEngineCallbacks()

  init?(layer: MarcoMpvOpenGLLayer, playbackClock: MarcoAtomicPlaybackClock = MarcoAtomicPlaybackClock()) {
    guard let lib = MarcoLibmpvLibrary.shared else {
      return nil
    }
    guard let mpv = lib.mpv_create() else {
      return nil
    }

    self.library = lib
    self.renderLayer = layer
    self.playbackClock = playbackClock
    self.handle = mpv

    configurePreInitOptions(mpv)

    guard lib.mpv_initialize(mpv) >= 0 else {
      lib.mpv_terminate_destroy(mpv)
      self.handle = nil
      return nil
    }

    observeCoreProperties(mpv)
    layer.attach(mpvHandle: mpv, library: lib)
    startEventLoop()
  }

  deinit
  {
    shutdown()
  }

  var isVsyncPaced: Bool {
    renderLayer?.isVsyncPaced ?? false
  }

  private static let baseLavfOptions =
    "seg_max_retry=5,strict=experimental,allowed_extensions=ALL," +
    "protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]"

  private func configurePreInitOptions(_ mpv: OpaquePointer) {
    // Zero-copy VideoToolbox hardware decoding + libmpv OpenGL render API + CoreAudio
    library.setOptionString(mpv, name: "vo", value: "libmpv")
    library.setOptionString(mpv, name: "hwdec", value: "videotoolbox")
    library.setOptionString(mpv, name: "hwdec-codecs", value: "h264,hevc,mpeg2video,prores,vp9,av1")
    library.setOptionString(mpv, name: "vd-lavc-threads", value: "0")
    library.setOptionString(mpv, name: "ao", value: "coreaudio")

    // Zero-overhead default scaling & explicit Anime4K off on macOS OpenGL
    library.setOptionString(mpv, name: "glsl-shaders", value: "")
    library.setOptionString(mpv, name: "gpu-shader-cache", value: "yes")
    library.setOptionString(mpv, name: "scale", value: "bilinear")
    library.setOptionString(mpv, name: "cscale", value: "bilinear")
    library.setOptionString(mpv, name: "dscale", value: "bilinear")

    // 4K HDR dynamic tone-mapping (BT.2390 + perceptual gamut mapping; disable compute-peak on macOS OpenGL)
    library.setOptionString(mpv, name: "tone-mapping", value: "bt.2390")
    library.setOptionString(mpv, name: "hdr-compute-peak", value: "no")
    library.setOptionString(mpv, name: "gamut-mapping-mode", value: "perceptual")

    // ASS/SSA & Blu-ray PGS bitmap subtitles
    library.setOptionString(mpv, name: "sub-auto", value: "fuzzy")
    library.setOptionString(mpv, name: "sub-ass", value: "yes")
    library.setOptionString(mpv, name: "sub-ass-override", value: "scale")
    library.setOptionString(mpv, name: "sub-visibility", value: "yes")
    library.setOptionString(mpv, name: "sub-pos", value: "100")
    library.setOptionString(mpv, name: "blend-subtitles", value: "no")

    // Zero-stutter cache & demuxer resilience (4K remux / encrypted or disguised HLS / local proxy)
    library.setOptionString(mpv, name: "cache", value: "yes")
    library.setOptionString(mpv, name: "cache-pause-initial", value: "no")
    library.setOptionString(mpv, name: "demuxer-max-bytes", value: "128MiB")
    library.setOptionString(mpv, name: "demuxer-max-back-bytes", value: "32MiB")
    library.setOptionString(mpv, name: "demuxer-readahead-secs", value: "20")
    library.setOptionString(
      mpv,
      name: "stream-lavf-o",
      value: "tls_verify=0,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4"
    )
    library.setOptionString(
      mpv,
      name: "demuxer-lavf-o",
      value: "\(Self.baseLavfOptions),tls_verify=0,reconnect=1,reconnect_delay_max=4"
    )
    library.setOptionString(mpv, name: "tls-verify", value: "no")
    library.setOptionString(mpv, name: "network-timeout", value: "20")

    // Desktop player lifecycle defaults
    library.setOptionString(mpv, name: "keep-open", value: "yes")
    library.setOptionString(mpv, name: "ytdl", value: "no")
    library.setOptionString(mpv, name: "config", value: "no")
    library.setOptionString(mpv, name: "terminal", value: "no")
    library.setOptionString(mpv, name: "volume-max", value: "150")
    library.setOptionString(mpv, name: "audio-client-name", value: "Marco Movie")
  }

  private func observeCoreProperties(_ mpv: OpaquePointer) {
    library.observeProperty(mpv, name: "time-pos", format: MPV_FORMAT_DOUBLE, userdata: 1)
    library.observeProperty(mpv, name: "duration", format: MPV_FORMAT_DOUBLE, userdata: 2)
    library.observeProperty(mpv, name: "demuxer-cache-time", format: MPV_FORMAT_DOUBLE, userdata: 3)
    library.observeProperty(mpv, name: "pause", format: MPV_FORMAT_FLAG, userdata: 4)
    library.observeProperty(mpv, name: "paused-for-cache", format: MPV_FORMAT_FLAG, userdata: 5)
    library.observeProperty(mpv, name: "volume", format: MPV_FORMAT_DOUBLE, userdata: 6)
    library.observeProperty(mpv, name: "mute", format: MPV_FORMAT_FLAG, userdata: 7)
    library.observeProperty(mpv, name: "speed", format: MPV_FORMAT_DOUBLE, userdata: 8)
    library.observeProperty(mpv, name: "track-list", format: MPV_FORMAT_NONE, userdata: 9)
    library.observeProperty(mpv, name: "vid", format: MPV_FORMAT_STRING, userdata: 10)
    library.observeProperty(mpv, name: "aid", format: MPV_FORMAT_STRING, userdata: 11)
    library.observeProperty(mpv, name: "sid", format: MPV_FORMAT_STRING, userdata: 12)
    library.observeProperty(mpv, name: "video-params/w", format: MPV_FORMAT_INT64, userdata: 13)
    library.observeProperty(mpv, name: "video-params/h", format: MPV_FORMAT_INT64, userdata: 14)
    library.observeProperty(mpv, name: "video-codec", format: MPV_FORMAT_STRING, userdata: 15)
    library.observeProperty(mpv, name: "video-params/primaries", format: MPV_FORMAT_STRING, userdata: 16)
    library.observeProperty(mpv, name: "video-params/gamma", format: MPV_FORMAT_STRING, userdata: 17)
    library.observeProperty(mpv, name: "estimated-vf-fps", format: MPV_FORMAT_DOUBLE, userdata: 18)
    library.observeProperty(mpv, name: "cache-speed", format: MPV_FORMAT_DOUBLE, userdata: 19)
    library.observeProperty(mpv, name: "eof-reached", format: MPV_FORMAT_FLAG, userdata: 20)
    library.observeProperty(mpv, name: "video-params/colormatrix", format: MPV_FORMAT_STRING, userdata: 21)
  }

  private func withActiveHandle<T>(_ body: (OpaquePointer) -> T) -> T? {
    handleLock.lock()
    defer { handleLock.unlock() }
    guard !isShuttingDown, let mpv = handle else { return nil }
    return body(mpv)
  }

  // MARK: - Playback Controls

  func load(
    resolution: MarcoPlaybackResolution,
    videoSyncMode: MarcoVideoSyncMode,
    tscale: MarcoVideoSyncTscale,
    displayInfo: MarcoDisplayRefreshInfo,
    aspectMode: MarcoAspectMode,
    speed: Double,
    volume: Double,
    shaderPaths: [String]
  ) {
    let trimmedUrl = resolution.playUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedUrl.isEmpty else {
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?("播放地址为空")
      }
      return
    }

    stateLock.lock()
    pendingExternalAudioUrl = resolution.audioFileUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    pendingResumeSec = (!resolution.isLive && resolution.resumePositionMs > 1000)
      ? Double(resolution.resumePositionMs) / 1000.0
      : 0.0
    currentIsLive = resolution.isLive
    isActivePlayback = true
    didEmitEndedForCurrentLoad = false
    didReportDolbyVisionForCurrentLoad = false
    lastReportedDuration = 0
    lastVideoWidth = 0
    lastVideoHeight = 0
    lastVideoCodec = ""
    lastPrimaries = ""
    lastGamma = ""
    lastColormatrix = ""
    lastAid = "auto"
    lastSid = "auto"
    stateLock.unlock()

    applyHeaders(resolution.headers)
    applyDirectPlaybackTuning(url: trimmedUrl, isLive: resolution.isLive)
    applyVideoSync(
      mode: videoSyncMode,
      tscale: tscale,
      displayInfo: displayInfo,
      isLive: resolution.isLive
    )
    setAspectMode(aspectMode)
    setSpeed(resolution.isLive ? 1.0 : speed)
    setVolume(volume)
    setGlslShaders(shaderPaths)

    _ = withActiveHandle { mpv in
      // Clear any previous episode's external audio file option before loadfile.
      library.setPropertyString(mpv, name: "audio-files", value: "")
      library.setPropertyBool(mpv, name: "pause", value: false)
      library.commandAsync(mpv, args: ["loadfile", trimmedUrl, "replace"])
    }
    renderLayer?.notifyPlaybackActivity()
  }

  /// Fast-start demuxer tuning for direct `.m3u8`/`.flv`/`.ts` streams, RTSP, and live channels
  /// while ensuring FFmpeg HLS `allowed_extensions=ALL` and safe probe depth for `.mp4`/`.mkv`/remux.
  private func applyDirectPlaybackTuning(url: String, isLive: Bool) {
    let lowerUrl = url.lowercased()
    let isRtsp = lowerUrl.hasPrefix("rtsp://")
      || lowerUrl.hasPrefix("rtsps://")
      || lowerUrl.hasPrefix("rtspt://")
    let lowerPath: String
    if let parsed = URL(string: url) {
      lowerPath = parsed.path.lowercased()
    } else {
      lowerPath = url.split(separator: "?").first.map(String.init)?.lowercased() ?? lowerUrl
    }
    let isFastStreamingContainer = lowerPath.hasSuffix(".m3u8")
      || lowerPath.hasSuffix(".flv")
      || lowerPath.hasSuffix(".ts")

    _ = withActiveHandle { mpv in
      library.setPropertyString(mpv, name: "hwdec", value: "videotoolbox")
      library.setPropertyString(mpv, name: "cache-pause-initial", value: "no")
      library.setPropertyString(mpv, name: "tls-verify", value: "no")
      if isRtsp {
        library.setPropertyString(mpv, name: "rtsp-transport", value: "tcp")
        library.setPropertyString(mpv, name: "network-timeout", value: "12")
        library.setPropertyString(mpv, name: "stream-lavf-o", value: "")
        library.setPropertyString(mpv, name: "demuxer-lavf-o", value: "rtsp_transport=tcp,stimeout=10000000")
        library.setPropertyString(mpv, name: "demuxer-readahead-secs", value: "8")
        library.setPropertyString(mpv, name: "demuxer-lavf-probesize", value: "1048576")
        library.setPropertyString(mpv, name: "demuxer-lavf-analyzeduration", value: "1.5")
      } else if isLive {
        library.setPropertyString(mpv, name: "network-timeout", value: "10")
        library.setPropertyString(
          mpv,
          name: "stream-lavf-o",
          value: "tls_verify=0,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2"
        )
        library.setPropertyString(
          mpv,
          name: "demuxer-lavf-o",
          value: "\(Self.baseLavfOptions),tls_verify=0,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2,analyzeduration=1000000,probesize=1000000"
        )
        library.setPropertyString(mpv, name: "demuxer-readahead-secs", value: "8")
        library.setPropertyString(mpv, name: "demuxer-lavf-probesize", value: "1048576")
        library.setPropertyString(mpv, name: "demuxer-lavf-analyzeduration", value: "1.5")
      } else if isFastStreamingContainer {
        library.setPropertyString(mpv, name: "network-timeout", value: "20")
        library.setPropertyString(
          mpv,
          name: "stream-lavf-o",
          value: "tls_verify=0,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4"
        )
        library.setPropertyString(
          mpv,
          name: "demuxer-lavf-o",
          value: "\(Self.baseLavfOptions),tls_verify=0,reconnect=1,reconnect_delay_max=4"
        )
        library.setPropertyString(mpv, name: "demuxer-readahead-secs", value: "20")
        library.setPropertyString(mpv, name: "demuxer-lavf-probesize", value: "2097152")
        library.setPropertyString(mpv, name: "demuxer-lavf-analyzeduration", value: "2.0")
      } else {
        // Keep full demuxer analysis for MP4/MKV/remux & extensionless streams so embedded PGS/ASS & Atmos tracks are discovered.
        library.setPropertyString(mpv, name: "network-timeout", value: "20")
        library.setPropertyString(
          mpv,
          name: "stream-lavf-o",
          value: "tls_verify=0,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4"
        )
        library.setPropertyString(
          mpv,
          name: "demuxer-lavf-o",
          value: "\(Self.baseLavfOptions),tls_verify=0,reconnect=1,reconnect_delay_max=4"
        )
        library.setPropertyString(mpv, name: "demuxer-readahead-secs", value: "20")
        library.setPropertyString(mpv, name: "demuxer-lavf-probesize", value: "5000000")
        library.setPropertyString(mpv, name: "demuxer-lavf-analyzeduration", value: "5.0")
      }
    }
  }

  private func applyHeaders(_ headers: [String: String]) {
    var userAgent = Self.defaultUserAgent
    var referrer = ""
    var extraHeaderLines: [String] = []

    for (rawKey, rawValue) in headers {
      let key = rawKey
        .replacingOccurrences(of: "\r", with: "")
        .replacingOccurrences(of: "\n", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let value = rawValue
        .replacingOccurrences(of: "\r", with: "")
        .replacingOccurrences(of: "\n", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !value.isEmpty else { continue }

      let lower = key.lowercased()
      if lower == "user-agent" {
        userAgent = value
      } else if lower == "referer" || lower == "referrer" {
        referrer = value
      } else if lower == "host" || lower == "content-length" {
        continue
      } else {
        extraHeaderLines.append("\(key): \(value)")
      }
    }

    // mpv `http-header-fields` is an OPT_STRINGLIST separated by commas `,`, not colons `:`.
    // Each item uses `%<utf8-byte-length>%` fixed-length quoting so commas/colons inside header values stay intact.
    let formattedHeaderFields = extraHeaderLines.isEmpty
      ? ""
      : extraHeaderLines.map { "%\($0.utf8.count)%\($0)" }.joined(separator: ",")

    _ = withActiveHandle { mpv in
      library.setPropertyString(mpv, name: "user-agent", value: userAgent)
      library.setPropertyString(mpv, name: "referrer", value: referrer)
      library.setPropertyString(
        mpv,
        name: "http-header-fields",
        value: formattedHeaderFields
      )
    }
  }

  func setPaused(_ paused: Bool) {
    _ = withActiveHandle { mpv in
      library.setPropertyBool(mpv, name: "pause", value: paused)
    }
    if !paused {
      renderLayer?.notifyPlaybackActivity()
    }
  }

  func seek(to seconds: Double) {
    let clamped = max(0.0, seconds.isFinite ? seconds : 0.0)
    playbackClock.setPositionImmediate(clamped)
    _ = withActiveHandle { mpv in
      library.commandAsync(mpv, args: ["seek", String(format: "%.3f", clamped), "absolute"])
    }
    renderLayer?.notifyPlaybackActivity()
  }

  func seekRelative(_ deltaSeconds: Double) {
    guard deltaSeconds.isFinite else { return }
    _ = withActiveHandle { mpv in
      library.commandAsync(mpv, args: ["seek", String(format: "%.3f", deltaSeconds), "relative"])
    }
    renderLayer?.notifyPlaybackActivity()
  }

  func setVolume(_ volume: Double) {
    let clamped = min(150.0, max(0.0, volume.isFinite ? volume : 100.0))
    _ = withActiveHandle { mpv in
      library.setPropertyDouble(mpv, name: "volume", value: clamped)
    }
  }

  func setMuted(_ muted: Bool) {
    _ = withActiveHandle { mpv in
      library.setPropertyBool(mpv, name: "mute", value: muted)
    }
  }

  func setSpeed(_ speed: Double) {
    let clamped = min(4.0, max(0.25, speed.isFinite ? speed : 1.0))
    _ = withActiveHandle { mpv in
      library.setPropertyDouble(mpv, name: "speed", value: clamped)
    }
  }

  func setAspectMode(_ mode: MarcoAspectMode) {
    _ = withActiveHandle { mpv in
      switch mode {
      case .contain:
        library.setPropertyString(mpv, name: "keepaspect", value: "yes")
        library.setPropertyString(mpv, name: "panscan", value: "0.0")
        library.setPropertyString(mpv, name: "video-aspect-override", value: "-1")
      case .cover:
        library.setPropertyString(mpv, name: "keepaspect", value: "yes")
        library.setPropertyString(mpv, name: "panscan", value: "1.0")
        library.setPropertyString(mpv, name: "video-aspect-override", value: "-1")
      case .fill:
        library.setPropertyString(mpv, name: "keepaspect", value: "no")
        library.setPropertyString(mpv, name: "panscan", value: "0.0")
        library.setPropertyString(mpv, name: "video-aspect-override", value: "-1")
      }
    }
  }

  func selectAudioTrack(_ trackId: String) {
    let normalized = trackId.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = normalized.isEmpty ? "auto" : normalized
    _ = withActiveHandle { mpv in
      library.setPropertyString(mpv, name: "aid", value: value)
    }
  }

  func selectSubtitleTrack(_ trackId: String) {
    let normalized = trackId.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = normalized.isEmpty ? "auto" : normalized
    _ = withActiveHandle { mpv in
      if value == "no" {
        library.setPropertyString(mpv, name: "sid", value: "no")
        library.setPropertyString(mpv, name: "sub-visibility", value: "no")
      } else {
        library.setPropertyString(mpv, name: "sub-visibility", value: "yes")
        library.setPropertyString(mpv, name: "sid", value: value)
      }
    }
  }

  func addExternalSubtitle(path: String) {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    _ = withActiveHandle { mpv in
      library.setPropertyString(mpv, name: "sub-visibility", value: "yes")
      library.commandAsync(mpv, args: ["sub-add", trimmed, "select"])
    }
  }

  func setSubPos(_ subPos: Int) {
    let clamped = min(100, max(MarcoSubtitleLiftGeometry.minMpvSubPos, subPos))
    _ = withActiveHandle { mpv in
      library.setPropertyInt64(mpv, name: "sub-pos", value: Int64(clamped))
    }
  }

  func setGlslShaders(_ shaderPaths: [String]) {
    let cleaned = shaderPaths
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let joined = cleaned.joined(separator: ":")
    _ = withActiveHandle { mpv in
      library.setPropertyString(mpv, name: "glsl-shaders", value: joined)
      if joined.isEmpty {
        library.setPropertyString(mpv, name: "scale", value: "bilinear")
        library.setPropertyString(mpv, name: "cscale", value: "bilinear")
        library.setPropertyString(mpv, name: "dscale", value: "bilinear")
      } else {
        // Avoid compounding temporal interpolation on top of multi-pass CNN shaders on macOS OpenGL.
        library.setPropertyString(mpv, name: "interpolation", value: "no")
      }
    }
    renderLayer?.notifyPlaybackActivity()
  }

  /// Applies safe display-sync / temporal interpolation settings matching
  /// `MacosVideoSyncPolicy`: only enables `video-sync=display-resample` when
  /// non-live AND paced by `CVDisplayLink` with a valid refresh rate.
  func applyVideoSync(
    mode: MarcoVideoSyncMode,
    tscale: MarcoVideoSyncTscale,
    displayInfo: MarcoDisplayRefreshInfo,
    isLive: Bool
  ) {
    let effectivePaced = displayInfo.vsyncPaced && isVsyncPaced
    let validHz = displayInfo.refreshRateHz.isFinite
      && displayInfo.refreshRateHz >= 23.0
      && displayInfo.refreshRateHz <= 480.0

    _ = withActiveHandle { mpv in
      if isLive || mode == .off || !effectivePaced || !validHz {
        library.setPropertyString(mpv, name: "video-sync", value: "audio")
        library.setPropertyString(mpv, name: "interpolation", value: "no")
        library.setPropertyString(mpv, name: "display-fps-override", value: "0")
        return
      }

      let useInterpolation = (mode == .smoothInterpolation)
      library.setPropertyString(mpv, name: "video-sync", value: "display-resample")
      library.setPropertyString(
        mpv,
        name: "display-fps-override",
        value: String(format: "%.3f", displayInfo.refreshRateHz)
      )
      library.setPropertyString(mpv, name: "video-sync-max-video-change", value: "5")
      library.setPropertyString(mpv, name: "interpolation", value: useInterpolation ? "yes" : "no")
      if useInterpolation {
        library.setPropertyString(mpv, name: "tscale", value: tscale.rawValue)
      }
    }
  }

  func stop() {
    stateLock.lock()
    isActivePlayback = false
    pendingExternalAudioUrl = ""
    pendingResumeSec = 0
    didEmitEndedForCurrentLoad = true
    stateLock.unlock()

    _ = withActiveHandle { mpv in
      library.commandAsync(mpv, args: ["stop"])
    }
  }

  /// Thread-safe ordered teardown (zero Use-After-Free & zero main-thread beachball):
  /// 1. Synchronously mark shutting down, clear `handle`, and wake `mpv_wait_event`.
  /// 2. Detach `MarcoMpvOpenGLLayer` on the calling/main thread (stops CVDisplayLink & frees `mpv_render_context`).
  /// 3. On a dedicated serial background teardown queue, wait unconditionally for the event loop
  ///    to exit (`eventLoopExitSemaphore.wait()`) and only then call `mpv_terminate_destroy`.
  func shutdown() {
    handleLock.lock()
    if isShuttingDown {
      handleLock.unlock()
      return
    }
    isShuttingDown = true
    let handleToDestroy = handle
    handle = nil
    let waitForLoop = eventLoopStarted
    handleLock.unlock()

    if let mpv = handleToDestroy {
      library.mpv_wakeup(mpv)
    }

    renderLayer?.detach()

    guard let mpvToDestroy = handleToDestroy else {
      return
    }

    let lib = self.library
    let exitSemaphore = self.eventLoopExitSemaphore
    Self.teardownQueue.async {
      if waitForLoop {
        exitSemaphore.wait()
      }
      lib.mpv_terminate_destroy(mpvToDestroy)
    }
  }

  // MARK: - Background Event Dispatch Loop

  private func startEventLoop() {
    handleLock.lock()
    eventLoopStarted = true
    handleLock.unlock()

    let exitSemaphore = self.eventLoopExitSemaphore
    eventQueue.async { [weak self] in
      defer { exitSemaphore.signal() }
      guard let self = self else { return }

      while true {
        self.handleLock.lock()
        let stopping = self.isShuttingDown
        let mpv = self.handle
        self.handleLock.unlock()

        if stopping || mpv == nil {
          break
        }
        guard let activeMpv = mpv,
              let eventPtr = self.library.mpv_wait_event(activeMpv, 0.25) else {
          continue
        }
        let event = eventPtr.assumingMemoryBound(to: MpvEvent.self).pointee
        if event.event_id == MPV_EVENT_NONE {
          continue
        }
        if event.event_id == MPV_EVENT_SHUTDOWN {
          break
        }
        self.handleMpvEvent(event, handle: activeMpv)
      }
    }
  }

  private func handleMpvEvent(_ event: MpvEvent, handle mpv: OpaquePointer) {
    switch event.event_id {
    case MPV_EVENT_START_FILE:
      stateLock.lock()
      didEmitEndedForCurrentLoad = false
      stateLock.unlock()

    case MPV_EVENT_FILE_LOADED:
      stateLock.lock()
      let externalAudio = pendingExternalAudioUrl
      pendingExternalAudioUrl = ""
      let resumeSec = pendingResumeSec
      pendingResumeSec = 0
      didEmitEndedForCurrentLoad = false
      stateLock.unlock()

      if !externalAudio.isEmpty {
        library.commandAsync(mpv, args: ["audio-add", externalAudio, "select"])
      }
      if resumeSec > 1.0 {
        playbackClock.setPositionImmediate(resumeSec)
        library.commandAsync(mpv, args: ["seek", String(format: "%.3f", resumeSec), "absolute"])
      }
      let pausedNow = library.getPropertyBool(mpv, name: "pause") ?? false
      playbackClock.updatePlaybackState(isPlaying: !pausedNow)
      refreshAndEmitTrackList(handle: mpv)
      renderLayer?.notifyPlaybackActivity()
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPausedChanged?(pausedNow)
        self?.callbacks.onFileLoaded?()
      }

    case MPV_EVENT_SEEK:
      renderLayer?.notifyPlaybackActivity()

    case MPV_EVENT_PLAYBACK_RESTART:
      let pausedNow = library.getPropertyBool(mpv, name: "pause") ?? false
      playbackClock.updatePlaybackState(isPlaying: !pausedNow)
      renderLayer?.notifyPlaybackActivity()
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPausedChanged?(pausedNow)
        self?.callbacks.onFirstFrameReady?()
      }

    case MPV_EVENT_END_FILE:
      guard let dataPtr = event.data else { return }
      let endInfo = dataPtr.assumingMemoryBound(to: MpvEventEndFile.self).pointee
      if endInfo.reason == MPV_END_FILE_REASON_EOF {
        emitPlaybackEndedOnce()
      } else if endInfo.reason == MPV_END_FILE_REASON_ERROR {
        let detail = library.errorMessage(for: endInfo.error)
        let message = "播放失败：\(detail)"
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onPlaybackError?(message)
        }
      }

    case MPV_EVENT_PROPERTY_CHANGE:
      guard let dataPtr = event.data else { return }
      let prop = dataPtr.assumingMemoryBound(to: MpvEventProperty.self).pointee
      guard let namePtr = prop.name else { return }
      let name = String(cString: namePtr)
      handlePropertyChange(name: name, property: prop, handle: mpv)

    default:
      break
    }
  }

  private func handlePropertyChange(
    name: String,
    property prop: MpvEventProperty,
    handle mpv: OpaquePointer
  ) {
    stateLock.lock()
    let active = isActivePlayback
    stateLock.unlock()
    guard active else { return }

    switch name {
    case "time-pos":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let value = ptr.assumingMemoryBound(to: Double.self).pointee
      guard value.isFinite && value >= 0 else { return }
      // Update atomic clock directly on eventQueue (zero main-thread hops during playback!)
      playbackClock.updatePosition(value)

    case "duration":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let value = ptr.assumingMemoryBound(to: Double.self).pointee
      guard value.isFinite && value >= 0 else { return }
      playbackClock.updateDuration(value)
      stateLock.lock()
      let shouldNotify = (lastReportedDuration <= 0 && value > 0) || abs(value - lastReportedDuration) >= 0.25
      if shouldNotify {
        lastReportedDuration = value
      }
      stateLock.unlock()
      if shouldNotify {
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onDurationChanged?(value)
        }
      }

    case "demuxer-cache-time":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let value = ptr.assumingMemoryBound(to: Double.self).pointee
      guard value.isFinite && value >= 0 else { return }
      playbackClock.updateBufferedPosition(value)

    case "pause":
      guard prop.format == MPV_FORMAT_FLAG, let ptr = prop.data else { return }
      let paused = ptr.assumingMemoryBound(to: Int32.self).pointee != 0
      playbackClock.updatePlaybackState(isPlaying: !paused)
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPausedChanged?(paused)
      }

    case "paused-for-cache":
      guard prop.format == MPV_FORMAT_FLAG, let ptr = prop.data else { return }
      let buffering = ptr.assumingMemoryBound(to: Int32.self).pointee != 0
      playbackClock.updatePlaybackState(isBuffering: buffering)
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onBufferingChanged?(buffering)
      }

    case "volume":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let vol = ptr.assumingMemoryBound(to: Double.self).pointee
      guard vol.isFinite else { return }
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onVolumeChanged?(vol)
      }

    case "mute":
      guard prop.format == MPV_FORMAT_FLAG, let ptr = prop.data else { return }
      let muted = ptr.assumingMemoryBound(to: Int32.self).pointee != 0
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onMutedChanged?(muted)
      }

    case "speed":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let spd = ptr.assumingMemoryBound(to: Double.self).pointee
      guard spd.isFinite && spd > 0 else { return }
      playbackClock.updatePlaybackState(playbackRate: spd)
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onSpeedChanged?(spd)
      }

    case "track-list":
      refreshAndEmitTrackList(handle: mpv)

    case "aid":
      let aid = readStringPropertyValue(prop) ?? "auto"
      stateLock.lock()
      lastAid = aid.isEmpty ? "auto" : aid
      stateLock.unlock()
      refreshAndEmitTrackList(handle: mpv)

    case "sid":
      let sid = readStringPropertyValue(prop) ?? "auto"
      stateLock.lock()
      lastSid = sid.isEmpty ? "auto" : sid
      stateLock.unlock()
      refreshAndEmitTrackList(handle: mpv)

    case "video-params/w":
      guard prop.format == MPV_FORMAT_INT64, let ptr = prop.data else { return }
      let w = Int(ptr.assumingMemoryBound(to: Int64.self).pointee)
      updateVideoParams(width: w)

    case "video-params/h":
      guard prop.format == MPV_FORMAT_INT64, let ptr = prop.data else { return }
      let h = Int(ptr.assumingMemoryBound(to: Int64.self).pointee)
      updateVideoParams(height: h)

    case "video-codec":
      let codec = readStringPropertyValue(prop) ?? ""
      updateVideoParams(codec: codec)

    case "video-params/primaries":
      let primaries = readStringPropertyValue(prop) ?? ""
      updateVideoParams(primaries: primaries)

    case "video-params/gamma":
      let gamma = readStringPropertyValue(prop) ?? ""
      updateVideoParams(gamma: gamma)

    case "video-params/colormatrix":
      let cm = readStringPropertyValue(prop) ?? ""
      updateVideoParams(colormatrix: cm)

    case "estimated-vf-fps":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let fps = ptr.assumingMemoryBound(to: Double.self).pointee
      guard fps.isFinite && fps > 0 else { return }
      playbackClock.updateVideoFps(fps)

    case "cache-speed":
      guard prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data else { return }
      let speedBytes = ptr.assumingMemoryBound(to: Double.self).pointee
      guard speedBytes.isFinite && speedBytes >= 0 else { return }
      playbackClock.updateCacheSpeed(speedBytes)

    case "eof-reached":
      guard prop.format == MPV_FORMAT_FLAG, let ptr = prop.data else { return }
      let reached = ptr.assumingMemoryBound(to: Int32.self).pointee != 0
      if reached {
        emitPlaybackEndedOnce()
      } else {
        stateLock.lock()
        didEmitEndedForCurrentLoad = false
        stateLock.unlock()
      }

    default:
      break
    }
  }

  private func readStringPropertyValue(_ prop: MpvEventProperty) -> String? {
    // In libmpv client API, MPV_FORMAT_STRING property event data is `char **`.
    guard prop.format == MPV_FORMAT_STRING,
          let dataPtr = prop.data,
          let cStr = dataPtr.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee else {
      return nil
    }
    return String(cString: cStr)
  }

  private func emitPlaybackEndedOnce() {
    stateLock.lock()
    let isLive = currentIsLive
    if isLive || !isActivePlayback || didEmitEndedForCurrentLoad {
      stateLock.unlock()
      return
    }
    didEmitEndedForCurrentLoad = true
    stateLock.unlock()

    DispatchQueue.main.async { [weak self] in
      self?.callbacks.onPlaybackEnded?()
    }
  }

  private func updateVideoParams(
    width: Int? = nil,
    height: Int? = nil,
    codec: String? = nil,
    primaries: String? = nil,
    gamma: String? = nil,
    colormatrix: String? = nil
  ) {
    stateLock.lock()
    if let w = width { lastVideoWidth = max(0, w) }
    if let h = height { lastVideoHeight = max(0, h) }
    if let c = codec { lastVideoCodec = Self.formatCodecName(c) }
    if let p = primaries { lastPrimaries = p.lowercased() }
    if let g = gamma { lastGamma = g.lowercased() }
    if let cm = colormatrix { lastColormatrix = cm.lowercased() }

    let w = lastVideoWidth
    let h = lastVideoHeight
    let c = lastVideoCodec
    let cm = lastColormatrix
    let hdr = Self.computeHdrBadge(
      primaries: lastPrimaries,
      gamma: lastGamma,
      colormatrix: cm,
      codec: c
    )
    let shouldReportDv = isActivePlayback
      && !currentIsLive
      && !didReportDolbyVisionForCurrentLoad
      && MarcoDolbyVisionDetector.isDolbyVisionRuntimeSignal(colormatrix: cm, codec: c)
    if shouldReportDv {
      didReportDolbyVisionForCurrentLoad = true
    }
    let dvSignal = !cm.isEmpty ? cm : c
    stateLock.unlock()

    DispatchQueue.main.async { [weak self] in
      self?.callbacks.onVideoParamsChanged?(w, h, c, hdr)
      if w > 0 && h > 0 {
        self?.callbacks.onFirstFrameReady?()
      }
      if shouldReportDv {
        self?.callbacks.onDolbyVisionDetected?(dvSignal)
      }
    }
  }

  private func refreshAndEmitTrackList(handle mpv: OpaquePointer) {
    let count = Int(library.getPropertyInt64(mpv, name: "track-list/count") ?? 0)
    var audioList: [MarcoTrackInfo] = []
    var subList: [MarcoTrackInfo] = []
    var selectedAudio = ""
    var selectedSub = ""

    if count > 0 {
      for idx in 0..<count {
        let prefix = "track-list/\(idx)"
        let type = (library.getPropertyString(mpv, name: "\(prefix)/type") ?? "").lowercased()
        guard type == "audio" || type == "sub" else { continue }

        let idStr: String
        if let rawId = library.getPropertyInt64(mpv, name: "\(prefix)/id") {
          idStr = String(rawId)
        } else if let strId = library.getPropertyString(mpv, name: "\(prefix)/id"), !strId.isEmpty {
          idStr = strId
        } else {
          idStr = String(idx + 1)
        }

        var title = library.getPropertyString(mpv, name: "\(prefix)/title") ?? ""
        if title.isEmpty,
           let extPath = library.getPropertyString(mpv, name: "\(prefix)/external-filename"),
           !extPath.isEmpty {
          title = (extPath as NSString).lastPathComponent
        }
        let lang = library.getPropertyString(mpv, name: "\(prefix)/lang") ?? ""
        let codec = library.getPropertyString(mpv, name: "\(prefix)/codec") ?? ""
        let isImage = library.getPropertyBool(mpv, name: "\(prefix)/image") ?? false
        let isDefault = library.getPropertyBool(mpv, name: "\(prefix)/default") ?? false
        let isSelected = library.getPropertyBool(mpv, name: "\(prefix)/selected") ?? false

        let info = MarcoTrackInfo(
          id: idStr,
          title: title,
          language: lang,
          codec: codec,
          isImage: isImage,
          isDefault: isDefault,
          isSelected: isSelected
        )

        if type == "audio" {
          audioList.append(info)
          if isSelected { selectedAudio = idStr }
        } else {
          subList.append(info)
          if isSelected { selectedSub = idStr }
        }
      }
    }

    stateLock.lock()
    let fallbackAid = lastAid
    let fallbackSid = lastSid
    stateLock.unlock()

    let finalAid = !selectedAudio.isEmpty ? selectedAudio : fallbackAid
    let finalSid: String
    if fallbackSid == "no" || fallbackSid == "false" {
      finalSid = "no"
    } else if !selectedSub.isEmpty {
      finalSid = selectedSub
    } else {
      finalSid = fallbackSid
    }

    DispatchQueue.main.async { [weak self] in
      self?.callbacks.onTracksChanged?(audioList, subList, finalAid, finalSid)
    }
  }

  private static func formatCodecName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    let lower = trimmed.lowercased()
    if lower.contains("hevc") || lower.contains("h265") || lower.contains("h.265") {
      return "HEVC"
    }
    if lower.contains("h264") || lower.contains("h.264") || lower.contains("avc") {
      return "H.264"
    }
    if lower.contains("av1") || lower.contains("av01") {
      return "AV1"
    }
    if lower.contains("vp9") {
      return "VP9"
    }
    if lower.contains("prores") {
      return "ProRes"
    }
    if lower.contains("mpeg2") {
      return "MPEG-2"
    }
    return trimmed.uppercased()
  }

  private static func computeHdrBadge(
    primaries: String,
    gamma: String,
    colormatrix: String = "",
    codec: String
  ) -> String {
    let cm = colormatrix.lowercased()
    if cm.contains("dolbyvision")
      || cm.contains("dovi")
      || cm.contains("ictcp")
      || cm.contains("ipt")
      || codec.lowercased().contains("dovi")
      || codec.lowercased().contains("dolby") {
      return "Dolby Vision"
    }
    if gamma == "pq" || gamma == "smpte2084" || gamma == "st2084" {
      return "HDR10"
    }
    if gamma == "hlg" || gamma == "arib-std-b67" {
      return "HLG"
    }
    if primaries == "bt.2020" || primaries == "bt2020" {
      if gamma == "bt.1886" || gamma == "srgb" || gamma == "gamma2.2" {
        return "BT.2020"
      }
      return "HDR"
    }
    return ""
  }
}

// MARK: - Native AVPlayer Fallback Engine (When Mpv.framework Is Unavailable)

final class MarcoAvPlayerFallbackEngine: NSObject {
  let player = AVPlayer()
  var callbacks = MarcoEngineCallbacks()

  private let playbackClock: MarcoAtomicPlaybackClock
  private var timeObserver: Any?
  private var statusObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?
  private var durationObservation: NSKeyValueObservation?
  private var loadedRangesObservation: NSKeyValueObservation?
  private var presentationSizeObservation: NSKeyValueObservation?
  private var endObserver: NSObjectProtocol?
  private var failObserver: NSObjectProtocol?

  private var loadGeneration: Int = 0
  private var desiredSpeed: Double = 1.0
  private var pendingResumeSec: Double = 0.0
  private var currentIsLive: Bool = false
  private var trackLoadTask: Task<Void, Never>?

  private var audioGroup: AVMediaSelectionGroup?
  private var audioOptions: [AVMediaSelectionOption] = []
  private var legibleGroup: AVMediaSelectionGroup?
  private var legibleOptions: [AVMediaSelectionOption] = []
  private var lastVideoWidth: Int = 0
  private var lastVideoHeight: Int = 0
  private var lastVideoCodec: String = ""

  init(playbackClock: MarcoAtomicPlaybackClock = MarcoAtomicPlaybackClock()) {
    self.playbackClock = playbackClock
    super.init()
    player.actionAtItemEnd = .pause
    installPlayerObservers()
  }

  deinit
  {
    shutdown()
  }

  private func installPlayerObservers() {
    let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
    timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
      guard let self = self else { return }
      let sec = CMTimeGetSeconds(time)
      if sec.isFinite && sec >= 0 {
        self.playbackClock.updatePosition(sec)
      }
    }

    timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] avPlayer, _ in
      DispatchQueue.main.async { [weak self] in
        guard let self = self else { return }
        switch avPlayer.timeControlStatus {
        case .playing:
          self.playbackClock.updatePlaybackState(isPlaying: true, isBuffering: false)
          self.callbacks.onPausedChanged?(false)
          self.callbacks.onBufferingChanged?(false)
          self.callbacks.onFirstFrameReady?()
        case .waitingToPlayAtSpecifiedRate:
          self.playbackClock.updatePlaybackState(isBuffering: true)
          self.callbacks.onBufferingChanged?(true)
        case .paused:
          self.playbackClock.updatePlaybackState(isPlaying: false, isBuffering: false)
          self.callbacks.onPausedChanged?(true)
          self.callbacks.onBufferingChanged?(false)
        @unknown default:
          break
        }
      }
    }
  }

  func load(
    resolution: MarcoPlaybackResolution,
    speed: Double,
    volume: Double
  ) {
    cleanupCurrentItemObservers()
    loadGeneration += 1
    let gen = loadGeneration

    let trimmed = resolution.playUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let targetURL: URL?
    if trimmed.hasPrefix("/") {
      targetURL = URL(fileURLWithPath: trimmed)
    } else {
      targetURL = URL(string: trimmed)
    }

    guard let url = targetURL else {
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?("无效的播放地址")
      }
      return
    }

    currentIsLive = resolution.isLive
    desiredSpeed = resolution.isLive ? 1.0 : min(4.0, max(0.25, speed))
    pendingResumeSec = (!resolution.isLive && resolution.resumePositionMs > 1000)
      ? Double(resolution.resumePositionMs) / 1000.0
      : 0.0
    lastVideoWidth = 0
    lastVideoHeight = 0
    lastVideoCodec = ""
    audioGroup = nil
    audioOptions = []
    legibleGroup = nil
    legibleOptions = []

    let options: [String: Any]?
    if !url.isFileURL && !resolution.headers.isEmpty {
      options = ["AVURLAssetHTTPHeaderFieldsKey": resolution.headers]
    } else {
      options = nil
    }

    let asset = AVURLAsset(url: url, options: options)
    let item = AVPlayerItem(asset: asset)

    statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.loadGeneration == gen else { return }
        switch observedItem.status {
        case .readyToPlay:
          self.callbacks.onFileLoaded?()
          if self.pendingResumeSec > 1.0 {
            let resume = self.pendingResumeSec
            self.pendingResumeSec = 0
            let target = CMTime(seconds: resume, preferredTimescale: 600)
            self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
          }
          self.loadMediaMetadata(asset: asset, item: observedItem, generation: gen)
        case .failed:
          let reason = observedItem.error?.localizedDescription ?? "AVPlayer 加载失败"
          self.callbacks.onPlaybackError?("播放失败：\(reason)")
        case .unknown:
          break
        @unknown default:
          break
        }
      }
    }

    durationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self] observedItem, _ in
      let sec = CMTimeGetSeconds(observedItem.duration)
      guard sec.isFinite && sec > 0 else { return }
      self?.playbackClock.updateDuration(sec)
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.loadGeneration == gen else { return }
        self.callbacks.onDurationChanged?(sec)
      }
    }

    loadedRangesObservation = item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] observedItem, _ in
      var maxBufferedEnd: Double = 0
      for value in observedItem.loadedTimeRanges {
        let range = value.timeRangeValue
        let end = CMTimeGetSeconds(CMTimeRangeGetEnd(range))
        if end.isFinite && end > maxBufferedEnd {
          maxBufferedEnd = end
        }
      }
      guard maxBufferedEnd > 0 else { return }
      self?.playbackClock.updateBufferedPosition(maxBufferedEnd)
    }

    presentationSizeObservation = item.observe(\.presentationSize, options: [.new]) { [weak self] observedItem, _ in
      let size = observedItem.presentationSize
      guard size.width > 0 && size.height > 0 else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.loadGeneration == gen else { return }
        self.lastVideoWidth = Int(size.width.rounded())
        self.lastVideoHeight = Int(size.height.rounded())
        self.callbacks.onVideoParamsChanged?(self.lastVideoWidth, self.lastVideoHeight, self.lastVideoCodec, "")
        self.callbacks.onFirstFrameReady?()
      }
    }

    endObserver = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification,
      object: item,
      queue: .main
    ) { [weak self] _ in
      guard let self = self, self.loadGeneration == gen, !self.currentIsLive else { return }
      self.callbacks.onPlaybackEnded?()
    }

    failObserver = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.failedToPlayToEndTimeNotification,
      object: item,
      queue: .main
    ) { [weak self] note in
      guard let self = self, self.loadGeneration == gen else { return }
      let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
      let reason = err?.localizedDescription ?? "流媒体中断"
      self.callbacks.onPlaybackError?("播放中断：\(reason)")
    }

    setVolume(volume)
    player.replaceCurrentItem(with: item)
    player.defaultRate = Float(desiredSpeed)
    player.playImmediately(atRate: Float(desiredSpeed))
  }

  private func loadMediaMetadata(asset: AVURLAsset, item: AVPlayerItem, generation: Int) {
    trackLoadTask?.cancel()
    trackLoadTask = Task { [weak self] in
      let audibleGroup = try? await asset.loadMediaSelectionGroup(for: .audible)
      let legibleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
      let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []

      var codecName = ""
      var nominalFps: Double = 0
      var naturalW = 0
      var naturalH = 0

      if let firstVideo = videoTracks.first {
        if let size = try? await firstVideo.load(.naturalSize) {
          naturalW = Int(abs(size.width).rounded())
          naturalH = Int(abs(size.height).rounded())
        }
        if let fps = try? await firstVideo.load(.nominalFrameRate), fps.isFinite && fps > 0 {
          nominalFps = Double(fps)
        }
        if let descs = try? await firstVideo.load(.formatDescriptions), let desc = descs.first {
          let fourCC = CMFormatDescriptionGetMediaSubType(desc)
          codecName = Self.mapFourCC(fourCC)
        }
      }

      guard !Task.isCancelled else { return }
      await MainActor.run { [weak self] in
        guard let self = self, self.loadGeneration == generation else { return }
        self.audioGroup = audibleGroup
        self.audioOptions = audibleGroup?.options ?? []
        self.legibleGroup = legibleGroup
        self.legibleOptions = legibleGroup?.options ?? []

        if naturalW > 0 && naturalH > 0 {
          self.lastVideoWidth = naturalW
          self.lastVideoHeight = naturalH
        }
        if !codecName.isEmpty {
          self.lastVideoCodec = codecName
        }
        if self.lastVideoWidth > 0 || !self.lastVideoCodec.isEmpty {
          self.callbacks.onVideoParamsChanged?(
            self.lastVideoWidth,
            self.lastVideoHeight,
            self.lastVideoCodec,
            ""
          )
        }
        if nominalFps > 0 {
          self.playbackClock.updateVideoFps(nominalFps)
        }
        self.emitCurrentTracks(item: item)
      }
    }
  }

  private func emitCurrentTracks(item: AVPlayerItem) {
    let selectedAudioOption = audioGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
    var activeAudioId = "auto"
    let mappedAudio: [MarcoTrackInfo] = audioOptions.enumerated().map { idx, opt in
      let id = String(idx + 1)
      let isSelected = (opt == selectedAudioOption)
      if isSelected { activeAudioId = id }
      return MarcoTrackInfo(
        id: id,
        title: opt.displayName,
        language: opt.extendedLanguageTag ?? "",
        codec: "",
        isImage: false,
        isDefault: opt == audioGroup?.defaultOption,
        isSelected: isSelected
      )
    }

    let selectedLegibleOption = legibleGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
    var activeSubId = selectedLegibleOption == nil ? "no" : "auto"
    let mappedSubs: [MarcoTrackInfo] = legibleOptions.enumerated().map { idx, opt in
      let id = String(idx + 1)
      let isSelected = (opt == selectedLegibleOption)
      if isSelected { activeSubId = id }
      return MarcoTrackInfo(
        id: id,
        title: opt.displayName,
        language: opt.extendedLanguageTag ?? "",
        codec: "",
        isImage: false,
        isDefault: opt == legibleGroup?.defaultOption,
        isSelected: isSelected
      )
    }

    callbacks.onTracksChanged?(mappedAudio, mappedSubs, activeAudioId, activeSubId)
  }

  func setPaused(_ paused: Bool) {
    playbackClock.updatePlaybackState(isPlaying: !paused)
    if paused {
      player.pause()
    } else {
      player.playImmediately(atRate: Float(desiredSpeed))
    }
  }

  func seek(to seconds: Double) {
    let clamped = max(0.0, seconds.isFinite ? seconds : 0.0)
    playbackClock.setPositionImmediate(clamped)
    let target = CMTime(seconds: clamped, preferredTimescale: 600)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
  }

  func seekRelative(_ deltaSeconds: Double) {
    guard deltaSeconds.isFinite else { return }
    let current = CMTimeGetSeconds(player.currentTime())
    let base = current.isFinite ? current : 0.0
    seek(to: max(0.0, base + deltaSeconds))
  }

  func setVolume(_ volume: Double) {
    // AVPlayer supports 0.0...1.0 gain (clamped from 0...150 slider).
    let normalized = Float(min(1.0, max(0.0, volume / 100.0)))
    player.volume = normalized
    callbacks.onVolumeChanged?(min(150.0, max(0.0, volume)))
  }

  func setMuted(_ muted: Bool) {
    player.isMuted = muted
    callbacks.onMutedChanged?(muted)
  }

  func setSpeed(_ speed: Double) {
    desiredSpeed = min(4.0, max(0.25, speed.isFinite ? speed : 1.0))
    playbackClock.updatePlaybackState(playbackRate: desiredSpeed)
    player.defaultRate = Float(desiredSpeed)
    if player.timeControlStatus == .playing {
      player.rate = Float(desiredSpeed)
    }
    callbacks.onSpeedChanged?(desiredSpeed)
  }

  func selectAudioTrack(_ trackId: String) {
    guard let item = player.currentItem, let group = audioGroup else { return }
    if trackId == "auto", let def = group.defaultOption {
      item.select(def, in: group)
    } else if let idx = Int(trackId), idx >= 1, idx <= audioOptions.count {
      item.select(audioOptions[idx - 1], in: group)
    }
    emitCurrentTracks(item: item)
  }

  func selectSubtitleTrack(_ trackId: String) {
    guard let item = player.currentItem, let group = legibleGroup else { return }
    if trackId == "no" {
      item.select(nil, in: group)
    } else if trackId == "auto" {
      item.selectMediaOptionAutomatically(in: group)
    } else if let idx = Int(trackId), idx >= 1, idx <= legibleOptions.count {
      item.select(legibleOptions[idx - 1], in: group)
    }
    emitCurrentTracks(item: item)
  }

  func stop() {
    cleanupCurrentItemObservers()
    player.pause()
    player.replaceCurrentItem(with: nil)
  }

  func shutdown() {
    cleanupCurrentItemObservers()
    if let token = timeObserver {
      player.removeTimeObserver(token)
      timeObserver = nil
    }
    timeControlObservation?.invalidate()
    timeControlObservation = nil
    player.pause()
    player.replaceCurrentItem(with: nil)
  }

  private func cleanupCurrentItemObservers() {
    trackLoadTask?.cancel()
    trackLoadTask = nil
    statusObservation?.invalidate()
    statusObservation = nil
    durationObservation?.invalidate()
    durationObservation = nil
    loadedRangesObservation?.invalidate()
    loadedRangesObservation = nil
    presentationSizeObservation?.invalidate()
    presentationSizeObservation = nil
    if let obs = endObserver {
      NotificationCenter.default.removeObserver(obs)
      endObserver = nil
    }
    if let obs = failObserver {
      NotificationCenter.default.removeObserver(obs)
      failObserver = nil
    }
  }

  private static func mapFourCC(_ code: FourCharCode) -> String {
    let bytes: [UInt8] = [
      UInt8((code >> 24) & 0xFF),
      UInt8((code >> 16) & 0xFF),
      UInt8((code >> 8) & 0xFF),
      UInt8(code & 0xFF),
    ]
    let raw = String(bytes: bytes, encoding: .ascii)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""
    switch raw {
    case "hvc1", "hev1":
      return "HEVC"
    case "avc1", "avc3":
      return "H.264"
    case "av01":
      return "AV1"
    case "vp09":
      return "VP9"
    default:
      return raw.uppercased()
    }
  }
}

// MARK: - Thread-Safe Display Sleep Wakelock Helper

private final class MarcoWakeLockManager: @unchecked Sendable {
  private let lock = NSLock()
  private var activity: NSObjectProtocol?

  func setActive(_ active: Bool) {
    lock.lock()
    defer { lock.unlock() }
    if active {
      if activity == nil {
        activity = ProcessInfo.processInfo.beginActivity(
          options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
          reason: "Marco Movie Playback"
        )
      }
    } else if let existing = activity {
      ProcessInfo.processInfo.endActivity(existing)
      activity = nil
    }
  }

  func release() {
    setActive(false)
  }

  deinit
  {
    release()
  }
}

// MARK: - Unified @MainActor Player Controller

@MainActor
final class MarcoPlayerController: ObservableObject {
  // MARK: Published Low-Frequency Control State (Zero High-Frequency Telemetry Here)

  @Published private(set) var backendKind: MarcoPlayerBackendKind
  @Published private(set) var isPlaying: Bool = false
  @Published private(set) var isBuffering: Bool = false
  @Published private(set) var isLoading: Bool = false
  @Published private(set) var hasFirstFrame: Bool = false
  @Published var volume: Double = 100
  @Published var isMuted: Bool = false
  @Published var speed: Double = 1.0
  @Published var aspectMode: MarcoAspectMode = .contain
  @Published var anime4kPreset: MarcoAnime4kPreset = .off
  @Published private(set) var audioTracks: [MarcoTrackInfo] = []
  @Published private(set) var subtitleTracks: [MarcoTrackInfo] = []
  @Published private(set) var activeAudioTrackId: String = "auto"
  @Published private(set) var activeSubtitleTrackId: String = "auto"
  @Published private(set) var videoWidth: Int = 0
  @Published private(set) var videoHeight: Int = 0
  @Published private(set) var videoCodec: String = ""
  @Published private(set) var hdrBadge: String = ""
  @Published private(set) var chapters: [MarcoBlurayChapter] = []
  @Published private(set) var removedAdSegments: Int = 0
  @Published var errorMessage: String? = nil
  @Published var statusHint: String? = nil
  @Published var hudVisible: Bool = true {
    didSet {
      if oldValue != hudVisible {
        hudVisibleForTimelinePublishing = hudVisible
      }
    }
  }
  @Published var isEpisodesDrawerOpen: Bool = false
  @Published var isDanmuPopoverOpen: Bool = false
  @Published private(set) var skipCountdownLabel: String? = nil
  @Published private(set) var skipCountdownRemaining: Int = 0
  @Published private(set) var sleepTimerLabel: String? = nil
  @Published private(set) var sleepTimerMinutes: Int? = nil
  @Published var sleepAtEndOfEpisode: Bool = false

  // MARK: Decoupled High-Frequency Telemetry & Lock-Free Display Clock (NOT @Published)

  let timelineState = MarcoPlayerTimelineState()
  let playbackClock: MarcoAtomicPlaybackClock

  /// Controls whether high-frequency playback telemetry (`position`, `bufferedPosition`, `fps`,
  /// `cacheSpeed`) is pushed to `timelineState`. When `false` (and not loading/buffering),
  /// publishing is completely paused so full-screen playback performs zero SwiftUI redraws.
  var hudVisibleForTimelinePublishing: Bool = true {
    didSet {
      if oldValue != hudVisibleForTimelinePublishing {
        syncTimelinePublishingState()
      }
    }
  }

  func setTimelinePublishingActive(_ active: Bool) {
    hudVisibleForTimelinePublishing = active
  }

  /// Non-`@Published` live telemetry getters backed by `playbackClock` for imperative callers.
  var position: Double { playbackClock.currentPosition() }
  var duration: Double { playbackClock.currentDuration() }
  var bufferedPosition: Double { playbackClock.currentBufferedPosition() }
  var videoFps: Double { playbackClock.currentVideoFps() }
  var fpsText: String {
    let fps = playbackClock.currentVideoFps()
    return fps > 0 ? String(format: "%.2f fps", fps) : ""
  }
  var cacheSpeedBytesPerSec: Double { playbackClock.currentCacheSpeedBytesPerSec() }

  // MARK: Native Surface & Callbacks

  let mpvHostView: MarcoMpvVideoNSView
  let mdkHostView: MarcoMdkMetalNSView

  var isMdkMetalAvailable: Bool {
    MarcoMdkLibrary.shared != nil && MarcoMdkLibrary.isMetalSupported()
  }

  var fallbackAVPlayer: AVPlayer? {
    avFallbackEngine?.player
  }

  var avVideoGravity: AVLayerVideoGravity {
    switch aspectMode {
    case .contain: return .resizeAspect
    case .cover: return .resizeAspectFill
    case .fill: return .resize
    }
  }

  var isLive: Bool {
    currentResolution?.isLive ?? false
  }

  private(set) var currentResolution: MarcoPlaybackResolution?

  var onEnded: (() -> Void)?
  var onProgressTick: ((Double, Double, Bool) -> Void)?
  var onNextEpisodeRequested: (() -> Void)?
  var onPreviousEpisodeRequested: (() -> Void)?
  var onClockDiscontinuity: (@MainActor () -> Void)?

  // MARK: Internal Engine & Timers

  private var libmpvEngine: MarcoLibmpvEngine?
  private var mdkEngine: MarcoMdkEngine?
  private var avFallbackEngine: MarcoAvPlayerFallbackEngine?
  private let wakeLock = MarcoWakeLockManager()

  private var currentSettingsSnapshot: MarcoSettings?
  private var currentShaderPathsSnapshot: [String] = []
  private var currentVideoTitleForDetection: String = ""
  private var hasAttemptedMdkHandoffForCurrentLoad: Bool = false
  private var hasAttemptedMdkFallbackToMpvForCurrentLoad: Bool = false
  private var hasAttemptedDirectFallbackForCurrentLoad: Bool = false
  private var hasAttemptedMpvFallbackToMdkForCurrentLoad: Bool = false
  private var userForcedBackendKind: MarcoPlayerBackendKind? = nil

  private var currentDisplayInfo = MarcoDisplayRefreshInfo(
    refreshRateHz: 60.0,
    vsyncPaced: true,
    isVariableRefresh: false,
    source: "default",
    screenName: ""
  )
  private var currentVideoSyncMode: MarcoVideoSyncMode = .auto
  private var currentVideoSyncTscale: MarcoVideoSyncTscale = .oversample
  private var effectiveSkipIntroSec: Int = 0
  private var effectiveSkipOutroSec: Int = 0
  private var introSkipHandledForEpisode: Bool = false
  private var outroSkipHandledForEpisode: Bool = false

  private enum ActiveSkipKind {
    case intro(targetSec: Double)
    case outro
  }

  private var activeSkipKind: ActiveSkipKind?
  private var skipCountdownTask: Task<Void, Never>?
  private var sleepTimerTask: Task<Void, Never>?
  private var statusHintTask: Task<Void, Never>?
  private var timelinePublishTask: Task<Void, Never>?
  private var playbackMaintenanceTask: Task<Void, Never>?
  private var isTornDown: Bool = false

  private var lastViewportSize: CGSize = .zero
  private var lastHudVisibleForSubPos: Bool = true
  private var lastBottomBarHeight: Double = 0
  private var lastAppliedSubPos: Int = 100
  private var lastReportedProgressTimestamp: TimeInterval = 0

  init() {
    let clock = MarcoAtomicPlaybackClock()
    self.playbackClock = clock
    let hostView = MarcoMpvVideoNSView(frame: .zero)
    _ = hostView.layer
    self.mpvHostView = hostView

    let metalHost = MarcoMdkMetalNSView(frame: .zero)
    _ = metalHost.layer
    self.mdkHostView = metalHost

    if let mpvLayer = hostView.mpvLayer,
       let mpvEngine = MarcoLibmpvEngine(layer: mpvLayer, playbackClock: clock) {
      self.libmpvEngine = mpvEngine
      self.avFallbackEngine = nil
      self.backendKind = .libmpv
      wireEngineCallbacks()
    } else {
      let avEngine = MarcoAvPlayerFallbackEngine(playbackClock: clock)
      self.libmpvEngine = nil
      self.avFallbackEngine = avEngine
      self.backendKind = .avPlayer
      wireEngineCallbacks()
    }
  }

  private func ensureEngineReady() {
    if libmpvEngine != nil || avFallbackEngine != nil {
      return
    }
    if let mpvLayer = mpvHostView.mpvLayer,
       let mpvEngine = MarcoLibmpvEngine(layer: mpvLayer, playbackClock: playbackClock) {
      libmpvEngine = mpvEngine
      avFallbackEngine = nil
      backendKind = .libmpv
    } else {
      libmpvEngine = nil
      avFallbackEngine = MarcoAvPlayerFallbackEngine(playbackClock: playbackClock)
      backendKind = .avPlayer
    }
    wireEngineCallbacks()
  }

  private func ensureMdkEngineReady() -> MarcoMdkEngine? {
    if let existing = mdkEngine {
      return existing
    }
    guard isMdkMetalAvailable,
          let engine = MarcoMdkEngine(hostView: mdkHostView, playbackClock: playbackClock) else {
      return nil
    }
    engine.callbacks = makeEngineCallbacks(for: .mdkMetal)
    mdkEngine = engine
    return engine
  }

  private func wireEngineCallbacks() {
    libmpvEngine?.callbacks = makeEngineCallbacks(for: .libmpv)
    mdkEngine?.callbacks = makeEngineCallbacks(for: .mdkMetal)
    avFallbackEngine?.callbacks = makeEngineCallbacks(for: .avPlayer)
  }

  private func makeEngineCallbacks(for sourceBackend: MarcoPlayerBackendKind) -> MarcoEngineCallbacks {
    MarcoEngineCallbacks(
      onPositionChanged: nil,
      onDurationChanged: { [weak self] dur in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          self.handleDurationUpdate(dur)
        }
      },
      onBufferedPositionChanged: nil,
      onPausedChanged: { [weak self] paused in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          self.handlePausedUpdate(paused)
        }
      },
      onBufferingChanged: { [weak self] buffering in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          if self.isBuffering != buffering {
            self.isBuffering = buffering
            self.syncTimelinePublishingState()
          }
        }
      },
      onVolumeChanged: { [weak self] vol in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          let clamped = min(150.0, max(0.0, vol))
          if abs(self.volume - clamped) >= 0.5 {
            self.volume = clamped
          }
        }
      },
      onMutedChanged: { [weak self] muted in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          if self.isMuted != muted {
            self.isMuted = muted
          }
        }
      },
      onSpeedChanged: { [weak self] spd in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          if abs(self.speed - spd) >= 0.01 {
            self.speed = spd
          }
        }
      },
      onTracksChanged: { [weak self] audios, subs, activeAid, activeSid in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          self.audioTracks = audios
          self.subtitleTracks = subs
          self.activeAudioTrackId = activeAid
          self.activeSubtitleTrackId = activeSid
        }
      },
      onVideoParamsChanged: { [weak self] w, h, codec, hdr in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          let dimsChanged = (self.videoWidth != w || self.videoHeight != h)
          self.videoWidth = w
          self.videoHeight = h
          self.videoCodec = codec
          self.hdrBadge = hdr
          if dimsChanged && sourceBackend == .libmpv {
            self.reapplySubtitleLiftIfPossible()
          }
        }
      },
      onFpsChanged: nil,
      onCacheSpeedChanged: nil,
      onFileLoaded: { [weak self] in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          self.isLoading = false
          self.errorMessage = nil
          self.syncTimelinePublishingState()
          self.evaluateSkipWindows()
        }
      },
      onFirstFrameReady: { [weak self] in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          if !self.hasFirstFrame {
            self.hasFirstFrame = true
          }
          if self.isLoading {
            self.isLoading = false
          }
          self.syncTimelinePublishingState()
          self.onClockDiscontinuity?()
          self.evaluateSkipWindows()
        }
      },
      onPlaybackEnded: { [weak self] in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          self.handlePlaybackEnded()
        }
      },
      onPlaybackError: { [weak self] message in
        Task { @MainActor [weak self] in
          guard let self = self, !self.isTornDown, self.backendKind == sourceBackend else { return }
          if sourceBackend == .mdkMetal,
             !self.hasFirstFrame,
             !self.hasAttemptedMdkFallbackToMpvForCurrentLoad,
             self.libmpvEngine != nil,
             let resolution = self.currentResolution,
             let settings = self.currentSettingsSnapshot {
            self.hasAttemptedMdkFallbackToMpvForCurrentLoad = true
            self.mdkEngine?.stop()
            self.backendKind = .libmpv
            self.loadOnActiveBackend(
              resolution: resolution,
              settings: settings,
              displayInfo: self.currentDisplayInfo,
              shaderPaths: self.currentShaderPathsSnapshot
            )
            self.flashStatusHint("MDK Metal 打开失败，已自动切回 libmpv 播放", durationSeconds: 2.8)
            return
          }
          if !self.hasFirstFrame,
             !self.hasAttemptedDirectFallbackForCurrentLoad,
             let resolution = self.currentResolution,
             let settings = self.currentSettingsSnapshot,
             !resolution.isOffline,
             !resolution.isNetdisk {
            let directUrl = resolution.directPlayUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let activeUrl = resolution.playUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !directUrl.isEmpty && directUrl != activeUrl {
              self.hasAttemptedDirectFallbackForCurrentLoad = true
              let directAudio = resolution.directAudioFileUrl.trimmingCharacters(in: .whitespacesAndNewlines)
              let directResolution = Self.copyResolution(
                resolution,
                playUrl: directUrl,
                audioFileUrl: directAudio.isEmpty ? resolution.audioFileUrl : directAudio,
                headers: resolution.directHeaders,
                directPlayUrl: "",
                directHeaders: [:],
                directAudioFileUrl: "",
                resumePositionMs: resolution.resumePositionMs
              )
              self.currentResolution = directResolution
              self.loadOnActiveBackend(
                resolution: directResolution,
                settings: settings,
                displayInfo: self.currentDisplayInfo,
                shaderPaths: self.currentShaderPathsSnapshot
              )
              self.flashStatusHint("代理通道异常，已自动切换直连播放", durationSeconds: 2.6)
              return
            }
          }
          if sourceBackend == .libmpv,
             !self.hasFirstFrame,
             !self.hasAttemptedMpvFallbackToMdkForCurrentLoad,
             self.userForcedBackendKind != .libmpv,
             self.isMdkMetalAvailable,
             let resolution = self.currentResolution,
             let settings = self.currentSettingsSnapshot,
             self.ensureMdkEngineReady() != nil {
            self.hasAttemptedMpvFallbackToMdkForCurrentLoad = true
            self.hasAttemptedMdkFallbackToMpvForCurrentLoad = true
            self.libmpvEngine?.stop()
            self.backendKind = .mdkMetal
            self.loadOnActiveBackend(
              resolution: resolution,
              settings: settings,
              displayInfo: self.currentDisplayInfo,
              shaderPaths: self.currentShaderPathsSnapshot
            )
            self.flashStatusHint("libmpv 打开失败，已自动切换 MDK 引擎重试", durationSeconds: 2.8)
            return
          }
          self.isLoading = false
          self.isBuffering = false
          self.isPlaying = false
          self.playbackClock.updatePlaybackState(isPlaying: false, isBuffering: false)
          self.stopPlaybackMaintenanceTimer()
          self.syncTimelinePublishingState()
          self.wakeLock.setActive(false)
          self.errorMessage = message
        }
      },
      onDolbyVisionDetected: { [weak self] signal in
        Task { @MainActor [weak self] in
          guard let self = self,
                !self.isTornDown,
                sourceBackend == .libmpv,
                self.backendKind == .libmpv,
                !self.isLive,
                self.userForcedBackendKind != .libmpv,
                !self.hasAttemptedMdkHandoffForCurrentLoad,
                self.isMdkMetalAvailable else {
            return
          }
          self.handoffCurrentSessionToMdkMetal(reason: signal)
        }
      }
    )
  }

  // MARK: - Open & Media Session Control

  func open(
    resolution: MarcoPlaybackResolution,
    settings: MarcoSettings,
    displayInfo: MarcoDisplayRefreshInfo,
    shaderPaths: [String] = [],
    videoTitle: String = ""
  ) {
    isTornDown = false
    ensureEngineReady()
    cancelSkipCountdownInternal(markHandled: false)

    currentResolution = resolution
    currentSettingsSnapshot = settings
    currentShaderPathsSnapshot = shaderPaths
    currentVideoTitleForDetection = videoTitle
    currentDisplayInfo = displayInfo
    currentVideoSyncMode = MarcoVideoSyncMode(rawValue: settings.macosVideoSyncMode) ?? .auto
    currentVideoSyncTscale = MarcoVideoSyncTscale(rawValue: settings.macosVideoSyncTscale) ?? .oversample

    hasAttemptedMdkHandoffForCurrentLoad = false
    hasAttemptedMdkFallbackToMpvForCurrentLoad = false
    hasAttemptedDirectFallbackForCurrentLoad = false
    hasAttemptedMpvFallbackToMdkForCurrentLoad = false

    let looksDolbyVision = !resolution.isLive && MarcoDolbyVisionDetector.isLikelyDolbyVision(
      url: resolution.playUrl,
      episodeTitle: resolution.episodeTitle,
      lineName: resolution.lineName,
      videoTitle: videoTitle,
      specBadges: resolution.specBadges
    )

    var autoRoutedDolbyVision = false
    let targetBackend: MarcoPlayerBackendKind
    if userForcedBackendKind == .mdkMetal && isMdkMetalAvailable, ensureMdkEngineReady() != nil {
      targetBackend = .mdkMetal
    } else if userForcedBackendKind == .libmpv && libmpvEngine != nil {
      targetBackend = .libmpv
    } else if looksDolbyVision && isMdkMetalAvailable, ensureMdkEngineReady() != nil {
      targetBackend = .mdkMetal
      autoRoutedDolbyVision = true
    } else if libmpvEngine != nil {
      targetBackend = .libmpv
    } else {
      targetBackend = .avPlayer
    }

    if backendKind != targetBackend {
      backendKind = targetBackend
    }

    if targetBackend != .libmpv {
      libmpvEngine?.stop()
    }
    if targetBackend != .mdkMetal {
      mdkEngine?.stop()
    }
    if targetBackend != .avPlayer {
      avFallbackEngine?.stop()
    }

    loadOnActiveBackend(
      resolution: resolution,
      settings: settings,
      displayInfo: displayInfo,
      shaderPaths: shaderPaths
    )

    if autoRoutedDolbyVision {
      flashStatusHint("杜比视界 · 已启用 MDK Metal 原生色彩引擎", durationSeconds: 2.6)
    } else if resolution.removedAdSegments > 0 {
      flashStatusHint("已智能过滤 \(resolution.removedAdSegments) 段切片广告", durationSeconds: 2.6)
    }
  }

  private func loadOnActiveBackend(
    resolution: MarcoPlaybackResolution,
    settings: MarcoSettings,
    displayInfo: MarcoDisplayRefreshInfo,
    shaderPaths: [String]
  ) {
    let resolvedAspect = MarcoAspectMode(rawValue: settings.defaultAspectMode) ?? .contain
    let resolvedPreset = MarcoAnime4kPreset(rawValue: settings.anime4kPreset) ?? .off
    let resolvedSpeed = resolution.isLive ? 1.0 : min(4.0, max(0.25, settings.playSpeed))

    aspectMode = resolvedAspect
    anime4kPreset = backendKind == .libmpv ? resolvedPreset : .off
    speed = resolvedSpeed

    effectiveSkipIntroSec = resolution.isLive
      ? 0
      : (resolution.skipIntroSec > 0 ? resolution.skipIntroSec : settings.skipIntroSec)
    effectiveSkipOutroSec = resolution.isLive
      ? 0
      : (resolution.skipOutroSec > 0 ? resolution.skipOutroSec : settings.skipOutroSec)
    introSkipHandledForEpisode = resolution.resumePositionMs > max(2000, effectiveSkipIntroSec * 1000)
    outroSkipHandledForEpisode = false

    let initialPosition = resolution.isLive ? 0 : Double(max(0, resolution.resumePositionMs)) / 1000.0
    playbackClock.reset(initialPosition: initialPosition, playbackRate: resolvedSpeed)
    timelineState.reset(initialPosition: initialPosition)

    errorMessage = nil
    isLoading = true
    isBuffering = false
    hasFirstFrame = false
    audioTracks = []
    subtitleTracks = []
    activeAudioTrackId = "auto"
    activeSubtitleTrackId = "auto"
    videoWidth = 0
    videoHeight = 0
    videoCodec = ""
    hdrBadge = ""
    chapters = resolution.chapters
    removedAdSegments = resolution.removedAdSegments
    lastReportedProgressTimestamp = 0

    syncTimelinePublishingState()
    onClockDiscontinuity?()

    switch backendKind {
    case .mdkMetal:
      if let mdk = ensureMdkEngineReady() {
        mdk.load(
          resolution: resolution,
          aspectMode: resolvedAspect,
          speed: resolvedSpeed,
          volume: volume,
          muted: isMuted
        )
      } else if let mpv = libmpvEngine {
        backendKind = .libmpv
        mpv.load(
          resolution: resolution,
          videoSyncMode: currentVideoSyncMode,
          tscale: currentVideoSyncTscale,
          displayInfo: displayInfo,
          aspectMode: resolvedAspect,
          speed: resolvedSpeed,
          volume: volume,
          shaderPaths: resolvedPreset == .off ? [] : shaderPaths
        )
        mpv.setMuted(isMuted)
        reapplySubtitleLiftIfPossible()
      } else if let av = avFallbackEngine {
        backendKind = .avPlayer
        av.load(resolution: resolution, speed: resolvedSpeed, volume: volume)
        av.setMuted(isMuted)
      }

    case .libmpv:
      if let mpv = libmpvEngine {
        mpv.load(
          resolution: resolution,
          videoSyncMode: currentVideoSyncMode,
          tscale: currentVideoSyncTscale,
          displayInfo: displayInfo,
          aspectMode: resolvedAspect,
          speed: resolvedSpeed,
          volume: volume,
          shaderPaths: resolvedPreset == .off ? [] : shaderPaths
        )
        mpv.setMuted(isMuted)
        reapplySubtitleLiftIfPossible()
      } else if let av = avFallbackEngine {
        backendKind = .avPlayer
        av.load(resolution: resolution, speed: resolvedSpeed, volume: volume)
        av.setMuted(isMuted)
      }

    case .avPlayer:
      if let av = avFallbackEngine {
        av.load(resolution: resolution, speed: resolvedSpeed, volume: volume)
        av.setMuted(isMuted)
      }
    }
  }

  private func handoffCurrentSessionToMdkMetal(reason: String) {
    guard let resolution = currentResolution,
          let settings = currentSettingsSnapshot,
          ensureMdkEngineReady() != nil else {
      return
    }
    hasAttemptedMdkHandoffForCurrentLoad = true
    let liveSec = max(0.0, playbackClock.interpolatedPosition())
    let resumeMs = (!resolution.isLive && liveSec > 1.5)
      ? Int((liveSec * 1000.0).rounded())
      : resolution.resumePositionMs
    let handoffResolution = Self.copyResolution(resolution, resumePositionMs: resumeMs)

    libmpvEngine?.stop()
    backendKind = .mdkMetal
    loadOnActiveBackend(
      resolution: handoffResolution,
      settings: settings,
      displayInfo: currentDisplayInfo,
      shaderPaths: currentShaderPathsSnapshot
    )
    flashStatusHint("检测到杜比视界，已自动切换 MDK Metal 原生渲染", durationSeconds: 2.8)
  }

  func switchBackendManually(to target: MarcoPlayerBackendKind) {
    guard target != backendKind else { return }
    guard let resolution = currentResolution, let settings = currentSettingsSnapshot else {
      userForcedBackendKind = target
      return
    }
    if target == .mdkMetal {
      guard isMdkMetalAvailable, ensureMdkEngineReady() != nil else {
        flashStatusHint("当前设备不支持 MDK Metal 渲染引擎", durationSeconds: 2.2)
        return
      }
    } else if target == .libmpv {
      guard libmpvEngine != nil else {
        flashStatusHint("libmpv 内核不可用", durationSeconds: 2.0)
        return
      }
    }

    userForcedBackendKind = target
    hasAttemptedMdkHandoffForCurrentLoad = true
    hasAttemptedMdkFallbackToMpvForCurrentLoad = false
    hasAttemptedMpvFallbackToMdkForCurrentLoad = false

    let liveSec = max(0.0, playbackClock.interpolatedPosition())
    let resumeMs = (!resolution.isLive && liveSec > 1.5)
      ? Int((liveSec * 1000.0).rounded())
      : resolution.resumePositionMs
    let switchedResolution = Self.copyResolution(resolution, resumePositionMs: resumeMs)

    if target != .libmpv { libmpvEngine?.stop() }
    if target != .mdkMetal { mdkEngine?.stop() }
    if target != .avPlayer { avFallbackEngine?.stop() }

    backendKind = target
    loadOnActiveBackend(
      resolution: switchedResolution,
      settings: settings,
      displayInfo: currentDisplayInfo,
      shaderPaths: currentShaderPathsSnapshot
    )
    flashStatusHint("已切换渲染内核：\(target.displayName)", durationSeconds: 2.4)
  }

  private static func copyResolution(
    _ source: MarcoPlaybackResolution,
    playUrl: String? = nil,
    audioFileUrl: String? = nil,
    headers: [String: String]? = nil,
    directPlayUrl: String? = nil,
    directHeaders: [String: String]? = nil,
    directAudioFileUrl: String? = nil,
    resumePositionMs: Int
  ) -> MarcoPlaybackResolution {
    MarcoPlaybackResolution(
      sessionId: source.sessionId,
      playUrl: playUrl ?? source.playUrl,
      audioFileUrl: audioFileUrl ?? source.audioFileUrl,
      headers: headers ?? source.headers,
      directPlayUrl: directPlayUrl ?? source.directPlayUrl,
      directHeaders: directHeaders ?? source.directHeaders,
      directAudioFileUrl: directAudioFileUrl ?? source.directAudioFileUrl,
      isLive: source.isLive,
      isNetdisk: source.isNetdisk,
      isOffline: source.isOffline,
      removedAdSegments: source.removedAdSegments,
      skipIntroSec: source.skipIntroSec,
      skipOutroSec: source.skipOutroSec,
      resumePositionMs: resumePositionMs,
      chapters: source.chapters,
      specBadges: source.specBadges,
      episodeTitle: source.episodeTitle,
      lineName: source.lineName,
      resolvedSiteKey: source.resolvedSiteKey
    )
  }

  func togglePlayPause() {
    setPaused(isPlaying)
  }

  func setPaused(_ paused: Bool) {
    playbackClock.updatePlaybackState(isPlaying: !paused)
    switch backendKind {
    case .libmpv:
      libmpvEngine?.setPaused(paused)
    case .mdkMetal:
      mdkEngine?.setPaused(paused)
    case .avPlayer:
      avFallbackEngine?.setPaused(paused)
    }
    isPlaying = !paused
    wakeLock.setActive(!paused)
    if paused {
      stopPlaybackMaintenanceTimer()
      flushTimelineSnapshot(force: true)
      onClockDiscontinuity?()
      emitProgressIfValid(paused: true, force: true)
    } else {
      startPlaybackMaintenanceTimerIfNeeded()
      syncTimelinePublishingState()
    }
  }

  func setScrubbing(_ scrubbing: Bool, scrubSeconds: Double? = nil) {
    let resolvedSec = scrubSeconds ?? playbackClock.interpolatedPosition()
    playbackClock.setScrubbing(scrubbing, scrubSeconds: resolvedSec)
    if timelineState.isScrubbing != scrubbing {
      timelineState.isScrubbing = scrubbing
    }
    if resolvedSec.isFinite && timelineState.scrubTime != max(0, resolvedSec) {
      timelineState.scrubTime = max(0, resolvedSec)
    }
    onClockDiscontinuity?()
  }

  func seek(to seconds: Double) {
    guard !isLive else { return }
    let dur = playbackClock.currentDuration()
    let upper = dur > 0 ? dur : max(0, seconds)
    let clamped = min(upper, max(0, seconds.isFinite ? seconds : 0))
    playbackClock.setPositionImmediate(clamped)
    switch backendKind {
    case .libmpv:
      libmpvEngine?.seek(to: clamped)
    case .mdkMetal:
      mdkEngine?.seek(to: clamped)
    case .avPlayer:
      avFallbackEngine?.seek(to: clamped)
    }
    flushTimelineSnapshot(force: true)
    onClockDiscontinuity?()
    emitProgressIfValid(paused: !isPlaying, force: true)
  }

  func seekRelative(_ deltaSeconds: Double) {
    guard !isLive, deltaSeconds.isFinite else { return }
    let dur = playbackClock.currentDuration()
    let next = max(0, playbackClock.interpolatedPosition() + deltaSeconds)
    let clamped = dur > 0 ? min(dur, next) : next
    playbackClock.setPositionImmediate(clamped)
    switch backendKind {
    case .libmpv:
      libmpvEngine?.seekRelative(deltaSeconds)
    case .mdkMetal:
      mdkEngine?.seek(to: clamped)
    case .avPlayer:
      avFallbackEngine?.seekRelative(deltaSeconds)
    }
    flushTimelineSnapshot(force: true)
    onClockDiscontinuity?()
    let sign = deltaSeconds >= 0 ? "+" : ""
    flashStatusHint("\(sign)\(Int(deltaSeconds.rounded())) 秒 · \(MarcoFormatters.duration(clamped))", durationSeconds: 1.4)
    emitProgressIfValid(paused: !isPlaying, force: true)
  }

  func setVolume(_ value: Double) {
    let clamped = min(150.0, max(0.0, value.isFinite ? value : 100.0))
    volume = clamped
    if clamped > 0 && isMuted {
      isMuted = false
      libmpvEngine?.setMuted(false)
      mdkEngine?.setMuted(false)
      avFallbackEngine?.setMuted(false)
    }
    libmpvEngine?.setVolume(clamped)
    mdkEngine?.setVolume(clamped)
    avFallbackEngine?.setVolume(clamped)
  }

  func adjustVolume(by delta: Double) {
    setVolume(volume + delta)
    flashStatusHint("音量 \(Int(volume.rounded()))%", durationSeconds: 1.4)
  }

  func toggleMute() {
    let next = !isMuted
    isMuted = next
    libmpvEngine?.setMuted(next)
    mdkEngine?.setMuted(next)
    avFallbackEngine?.setMuted(next)
    flashStatusHint(next ? "已静音" : "取消静音 · \(Int(volume.rounded()))%", durationSeconds: 1.4)
  }

  func setSpeed(_ value: Double) {
    let clamped = min(4.0, max(0.25, value.isFinite ? value : 1.0))
    speed = clamped
    playbackClock.updatePlaybackState(playbackRate: clamped)
    switch backendKind {
    case .libmpv:
      libmpvEngine?.setSpeed(clamped)
    case .mdkMetal:
      mdkEngine?.setSpeed(clamped)
    case .avPlayer:
      avFallbackEngine?.setSpeed(clamped)
    }
    let label = abs(clamped - 1.0) < 0.01 ? "1.0x 正常倍速" : String(format: "%.2gx 倍速", clamped)
    flashStatusHint(label, durationSeconds: 1.5)
  }

  func setAspectMode(_ mode: MarcoAspectMode) {
    aspectMode = mode
    switch backendKind {
    case .libmpv:
      libmpvEngine?.setAspectMode(mode)
      reapplySubtitleLiftIfPossible()
    case .mdkMetal:
      mdkEngine?.setAspectMode(mode)
    case .avPlayer:
      break
    }
    flashStatusHint("画面比例：\(mode.title)", durationSeconds: 1.5)
  }

  func selectAudioTrack(_ trackId: String) {
    activeAudioTrackId = trackId
    switch backendKind {
    case .libmpv:
      libmpvEngine?.selectAudioTrack(trackId)
    case .mdkMetal:
      mdkEngine?.selectAudioTrack(trackId)
    case .avPlayer:
      avFallbackEngine?.selectAudioTrack(trackId)
    }
    if let match = audioTracks.first(where: { $0.id == trackId }) {
      flashStatusHint("音轨：\(match.displayLabel)", durationSeconds: 1.8)
    }
  }

  func selectSubtitleTrack(_ trackId: String) {
    activeSubtitleTrackId = trackId
    switch backendKind {
    case .libmpv:
      libmpvEngine?.selectSubtitleTrack(trackId)
    case .mdkMetal:
      mdkEngine?.selectSubtitleTrack(trackId)
    case .avPlayer:
      avFallbackEngine?.selectSubtitleTrack(trackId)
    }
    if trackId == "no" {
      flashStatusHint("字幕已关闭", durationSeconds: 1.5)
    } else if let match = subtitleTracks.first(where: { $0.id == trackId }) {
      flashStatusHint("字幕：\(match.displayLabel)", durationSeconds: 1.8)
    }
  }

  func addExternalSubtitle(url: URL) {
    let target = url.isFileURL ? url.path : url.absoluteString
    switch backendKind {
    case .libmpv:
      guard let mpv = libmpvEngine else {
        flashStatusHint("当前内核暂不支持外挂字幕", durationSeconds: 2.2)
        return
      }
      mpv.addExternalSubtitle(path: target)
      flashStatusHint("已加载外挂字幕：\(url.lastPathComponent)", durationSeconds: 2.0)
    case .mdkMetal:
      guard let mdk = mdkEngine else {
        flashStatusHint("MDK Metal 引擎未就绪", durationSeconds: 2.0)
        return
      }
      mdk.addExternalSubtitle(path: target)
      flashStatusHint("已加载外挂字幕：\(url.lastPathComponent)", durationSeconds: 2.0)
    case .avPlayer:
      flashStatusHint("当前 AVPlayer 回退内核暂不支持外挂字幕", durationSeconds: 2.2)
    }
  }

  func updateSubtitleLift(
    viewportSize: CGSize,
    hudVisible: Bool,
    bottomBarHeight: CGFloat
  ) {
    lastViewportSize = viewportSize
    lastHudVisibleForSubPos = hudVisible
    lastBottomBarHeight = Double(bottomBarHeight)
    reapplySubtitleLiftIfPossible()
  }

  private func reapplySubtitleLiftIfPossible() {
    guard backendKind == .libmpv, let mpv = libmpvEngine else { return }
    guard lastViewportSize.width > 0 && lastViewportSize.height > 0 else { return }
    let subPos = MarcoSubtitleLiftGeometry.computeMpvSubPos(
      viewport: lastViewportSize,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      aspectMode: aspectMode,
      hudControlsVisible: lastHudVisibleForSubPos,
      measuredBottomBarHeight: lastBottomBarHeight
    )
    if subPos != lastAppliedSubPos {
      lastAppliedSubPos = subPos
      mpv.setSubPos(subPos)
    }
  }

  func applyAnime4k(preset: MarcoAnime4kPreset, shaderPaths: [String]) {
    guard backendKind == .libmpv, let mpv = libmpvEngine else {
      anime4kPreset = .off
      if backendKind == .mdkMetal {
        flashStatusHint("当前正在使用 MDK Metal 杜比视界引擎，实时超分仅在 libmpv 内核可用", durationSeconds: 2.4)
      } else {
        flashStatusHint("Anime4K 实时超分仅在 libmpv 硬件渲染内核可用", durationSeconds: 2.2)
      }
      return
    }
    anime4kPreset = preset
    if preset == .off || shaderPaths.isEmpty {
      mpv.setGlslShaders([])
      mpv.applyVideoSync(
        mode: currentVideoSyncMode,
        tscale: currentVideoSyncTscale,
        displayInfo: currentDisplayInfo,
        isLive: isLive
      )
      if preset == .off {
        flashStatusHint("Anime4K 超分已关闭", durationSeconds: 1.6)
      }
    } else {
      mpv.setGlslShaders(shaderPaths)
      if videoHeight > 1080 {
        flashStatusHint("Anime4K \(preset.title) · 超清片源负载较高（本次有效）", durationSeconds: 2.6)
      } else {
        flashStatusHint("Anime4K 超分：\(preset.title)（本次有效）", durationSeconds: 2.0)
      }
    }
  }

  func applyVideoSync(
    mode: MarcoVideoSyncMode,
    tscale: MarcoVideoSyncTscale,
    displayInfo: MarcoDisplayRefreshInfo
  ) {
    currentVideoSyncMode = mode
    currentVideoSyncTscale = tscale
    currentDisplayInfo = displayInfo
    if backendKind == .libmpv {
      libmpvEngine?.applyVideoSync(
        mode: mode,
        tscale: tscale,
        displayInfo: displayInfo,
        isLive: isLive
      )
    }
  }

  // MARK: - Sleep Timer

  func setSleepTimer(minutes: Int?, endOfEpisode: Bool = false) {
    sleepTimerTask?.cancel()
    sleepTimerTask = nil

    if endOfEpisode {
      sleepAtEndOfEpisode = true
      sleepTimerMinutes = nil
      sleepTimerLabel = "播完本集暂停"
      flashStatusHint("定时休眠：播完本集自动暂停", durationSeconds: 2.0)
      return
    }

    sleepAtEndOfEpisode = false
    guard let mins = minutes, mins > 0 else {
      sleepTimerMinutes = nil
      sleepTimerLabel = nil
      flashStatusHint("已取消定时休眠", durationSeconds: 1.6)
      return
    }

    sleepTimerMinutes = mins
    let totalSeconds = mins * 60
    sleepTimerLabel = "\(MarcoFormatters.duration(Double(totalSeconds))) 后暂停"
    flashStatusHint("已设置 \(mins) 分钟后自动暂停", durationSeconds: 2.0)

    sleepTimerTask = Task { @MainActor [weak self] in
      var remaining = totalSeconds
      while remaining > 0 && !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if Task.isCancelled { return }
        remaining -= 1
        guard let self = self else { return }
        if remaining > 0 {
          self.sleepTimerLabel = "\(MarcoFormatters.duration(Double(remaining))) 后暂停"
        } else {
          self.sleepTimerLabel = nil
          self.sleepTimerMinutes = nil
          self.setPaused(true)
          self.flashStatusHint("定时休眠已到，已暂停播放", durationSeconds: 3.0)
        }
      }
    }
  }

  // MARK: - Intro / Outro Skip Countdown

  func updateSkipConfiguration(introSec: Int, outroSec: Int) {
    guard !isLive else {
      effectiveSkipIntroSec = 0
      effectiveSkipOutroSec = 0
      cancelSkipCountdownInternal(markHandled: false)
      return
    }
    let nextIntro = max(0, introSec)
    let nextOutro = max(0, outroSec)
    let introChanged = (nextIntro != effectiveSkipIntroSec)
    let outroChanged = (nextOutro != effectiveSkipOutroSec)

    if introChanged || outroChanged {
      cancelSkipCountdownInternal(markHandled: false)
    }
    effectiveSkipIntroSec = nextIntro
    effectiveSkipOutroSec = nextOutro
    if introChanged {
      introSkipHandledForEpisode = nextIntro <= 0 || position >= Double(nextIntro)
    }
    if outroChanged {
      outroSkipHandledForEpisode = false
    }
    evaluateSkipWindows()
  }

  func cancelSkipCountdown() {
    cancelSkipCountdownInternal(markHandled: true)
  }

  func triggerSkipNow() {
    guard let kind = activeSkipKind else { return }
    cancelSkipCountdownInternal(markHandled: true)
    switch kind {
    case .intro(let targetSec):
      seek(to: targetSec)
      flashStatusHint("已跳过片头", durationSeconds: 1.8)
    case .outro:
      flashStatusHint("已跳过片尾", durationSeconds: 1.6)
      if let nextHandler = onNextEpisodeRequested {
        nextHandler()
      } else {
        onEnded?()
      }
    }
  }

  private func cancelSkipCountdownInternal(markHandled: Bool) {
    skipCountdownTask?.cancel()
    skipCountdownTask = nil
    if markHandled, let kind = activeSkipKind {
      switch kind {
      case .intro:
        introSkipHandledForEpisode = true
      case .outro:
        outroSkipHandledForEpisode = true
      }
    }
    activeSkipKind = nil
    skipCountdownLabel = nil
    skipCountdownRemaining = 0
  }

  private func startSkipCountdown(kind: ActiveSkipKind, label: String, seconds: Int = 3) {
    guard activeSkipKind == nil else { return }
    activeSkipKind = kind
    skipCountdownLabel = label
    skipCountdownRemaining = max(1, seconds)

    skipCountdownTask = Task { @MainActor [weak self] in
      var remaining = max(1, seconds)
      while remaining > 0 && !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if Task.isCancelled { return }
        remaining -= 1
        guard let self = self else { return }
        self.skipCountdownRemaining = remaining
      }
      guard !Task.isCancelled, let self = self, self.activeSkipKind != nil else { return }
      self.triggerSkipNow()
    }
  }

  // MARK: - Status Hint

  func flashStatusHint(_ text: String, durationSeconds: Double = 2.0) {
    statusHint = text
    statusHintTask?.cancel()
    statusHintTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(max(0.5, durationSeconds) * 1_000_000_000))
      if !Task.isCancelled {
        self?.statusHint = nil
      }
    }
  }

  // MARK: - Teardown

  func teardown() {
    isTornDown = true
    emitProgressIfValid(paused: true, force: true)
    cancelSkipCountdownInternal(markHandled: false)
    timelinePublishTask?.cancel()
    timelinePublishTask = nil
    playbackMaintenanceTask?.cancel()
    playbackMaintenanceTask = nil
    sleepTimerTask?.cancel()
    sleepTimerTask = nil
    statusHintTask?.cancel()
    statusHintTask = nil
    sleepTimerLabel = nil
    sleepTimerMinutes = nil
    sleepAtEndOfEpisode = false
    onClockDiscontinuity = nil

    wakeLock.release()
    isPlaying = false
    isBuffering = false
    isLoading = false
    playbackClock.updatePlaybackState(isPlaying: false, isBuffering: false)

    libmpvEngine?.shutdown()
    libmpvEngine = nil
    mdkEngine?.shutdown()
    mdkEngine = nil
    avFallbackEngine?.shutdown()
    avFallbackEngine = nil
    userForcedBackendKind = nil
  }

  // MARK: - Decoupled Timeline Publishing & Low-Frequency Maintenance Timers

  private var shouldPublishTimeline: Bool {
    guard !isTornDown else { return false }
    return hudVisibleForTimelinePublishing || isLoading || isBuffering
  }

  private func flushTimelineSnapshot(force: Bool = false) {
    var snap = playbackClock.snapshot()
    snap.positionSeconds = playbackClock.interpolatedPosition()
    timelineState.applySnapshot(snap, force: force)
  }

  private func syncTimelinePublishingState() {
    if shouldPublishTimeline {
      flushTimelineSnapshot(force: true)
      if timelinePublishTask == nil {
        timelinePublishTask = Task { @MainActor [weak self] in
          while !Task.isCancelled {
            let intervalNs: UInt64
            if let current = self {
              intervalNs = (current.isPlaying || current.isLoading || current.isBuffering)
                ? 125_000_000   // ~8 Hz smooth HUD scrub & telemetry updates
                : 500_000_000   // 2 Hz idle poll while paused with HUD visible
            } else {
              return
            }
            try? await Task.sleep(nanoseconds: intervalNs)
            guard !Task.isCancelled, let current = self else { return }
            guard current.shouldPublishTimeline else {
              current.timelinePublishTask = nil
              return
            }
            current.flushTimelineSnapshot(force: false)
          }
        }
      }
    } else {
      timelinePublishTask?.cancel()
      timelinePublishTask = nil
    }
  }

  private func startPlaybackMaintenanceTimerIfNeeded() {
    guard !isTornDown, isPlaying, playbackMaintenanceTask == nil else { return }
    playbackMaintenanceTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        let intervalNs: UInt64
        if let current = self, current.isPlaying, !current.isTornDown {
          let hasPendingSkipWindow = !current.isLive && (
            (!current.introSkipHandledForEpisode && current.effectiveSkipIntroSec > 0)
              || (!current.outroSkipHandledForEpisode && current.effectiveSkipOutroSec > 0)
          )
          intervalNs = hasPendingSkipWindow ? 1_000_000_000 : 2_500_000_000
        } else {
          self?.playbackMaintenanceTask = nil
          return
        }
        try? await Task.sleep(nanoseconds: intervalNs)
        guard !Task.isCancelled, let current = self, current.isPlaying, !current.isTornDown else {
          self?.playbackMaintenanceTask = nil
          return
        }
        current.evaluateSkipWindows()
        current.emitProgressIfValid(paused: false, force: false)
      }
    }
  }

  private func stopPlaybackMaintenanceTimer() {
    playbackMaintenanceTask?.cancel()
    playbackMaintenanceTask = nil
  }

  // MARK: - Internal Event Handlers

  private func handleDurationUpdate(_ dur: Double) {
    playbackClock.updateDuration(dur)
    if shouldPublishTimeline {
      flushTimelineSnapshot(force: true)
    }
    evaluateSkipWindows()
  }

  private func handlePausedUpdate(_ paused: Bool) {
    let playingNow = !paused
    playbackClock.updatePlaybackState(isPlaying: playingNow)
    if isPlaying != playingNow {
      isPlaying = playingNow
      wakeLock.setActive(playingNow)
      if paused {
        stopPlaybackMaintenanceTimer()
        if shouldPublishTimeline {
          flushTimelineSnapshot(force: true)
        }
        onClockDiscontinuity?()
        emitProgressIfValid(paused: true, force: true)
      } else {
        startPlaybackMaintenanceTimerIfNeeded()
        syncTimelinePublishingState()
        evaluateSkipWindows()
      }
    }
  }

  private func evaluateSkipWindows() {
    let currentDur = playbackClock.currentDuration()
    let currentPos = playbackClock.interpolatedPosition()
    guard !isLive, isPlaying, currentDur > 30 else { return }

    if !introSkipHandledForEpisode,
       effectiveSkipIntroSec > 0,
       Double(effectiveSkipIntroSec) + 15.0 < currentDur,
       currentPos < Double(effectiveSkipIntroSec) - 1.5 {
      introSkipHandledForEpisode = true
      startSkipCountdown(
        kind: .intro(targetSec: Double(effectiveSkipIntroSec)),
        label: "即将跳过片头",
        seconds: 3
      )
      return
    }

    if !outroSkipHandledForEpisode,
       effectiveSkipOutroSec > 0,
       Double(effectiveSkipOutroSec) + 30.0 < currentDur,
       currentPos >= currentDur - Double(effectiveSkipOutroSec) {
      outroSkipHandledForEpisode = true
      startSkipCountdown(
        kind: .outro,
        label: "即将跳过片尾",
        seconds: 3
      )
    }
  }

  private func handlePlaybackEnded() {
    isPlaying = false
    isBuffering = false
    playbackClock.updatePlaybackState(isPlaying: false, isBuffering: false)
    stopPlaybackMaintenanceTimer()
    syncTimelinePublishingState()
    wakeLock.setActive(false)
    cancelSkipCountdownInternal(markHandled: true)
    emitProgressIfValid(paused: true, force: true)

    if sleepAtEndOfEpisode {
      sleepAtEndOfEpisode = false
      sleepTimerLabel = nil
      sleepTimerMinutes = nil
      setPaused(true)
      flashStatusHint("定时休眠：已播完本集并暂停", durationSeconds: 3.0)
      return
    }

    onEnded?()
  }

  private func emitProgressIfValid(paused: Bool, force: Bool) {
    let currentDur = playbackClock.currentDuration()
    let currentPos = playbackClock.interpolatedPosition()
    guard !isLive, currentDur > 0, currentPos >= 0 else { return }
    let now = Date().timeIntervalSinceReferenceDate
    if !force && (now - lastReportedProgressTimestamp) < 5.0 {
      return
    }
    lastReportedProgressTimestamp = now
    onProgressTick?(currentPos, currentDur, paused)
  }
}
