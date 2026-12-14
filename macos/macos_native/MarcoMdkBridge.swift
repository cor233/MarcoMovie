// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreFoundation
import Darwin
import Foundation
import Metal
import QuartzCore
import os

// MARK: - libmdk C-ABI Constants (mdk-sdk 0.35+ / 0.39+ LP64)

let MDK_MEDIA_TYPE_UNKNOWN: Int32 = -1
let MDK_MEDIA_TYPE_VIDEO: Int32 = 0
let MDK_MEDIA_TYPE_AUDIO: Int32 = 1
let MDK_MEDIA_TYPE_SUBTITLE: Int32 = 3

let MDK_STATE_STOPPED: Int32 = 0
let MDK_STATE_PLAYING: Int32 = 1
let MDK_STATE_PAUSED: Int32 = 2

let MDK_MEDIA_STATUS_NO_MEDIA: Int32 = 0
let MDK_MEDIA_STATUS_UNLOADED: Int32 = 1
let MDK_MEDIA_STATUS_LOADING: Int32 = 1 << 1
let MDK_MEDIA_STATUS_LOADED: Int32 = 1 << 2
let MDK_MEDIA_STATUS_STALLED: Int32 = 1 << 3
let MDK_MEDIA_STATUS_BUFFERING: Int32 = 1 << 4
let MDK_MEDIA_STATUS_BUFFERED: Int32 = 1 << 5
let MDK_MEDIA_STATUS_END: Int32 = 1 << 6
let MDK_MEDIA_STATUS_SEEKING: Int32 = 1 << 7
let MDK_MEDIA_STATUS_PREPARED: Int32 = 1 << 8
let MDK_MEDIA_STATUS_INVALID: Int32 = Int32(bitPattern: 0x80000000)

let MDK_SEEK_FLAG_FROM_START: Int32 = 2
let MDK_SEEK_FLAG_KEY_FRAME: Int32 = 256
let MDK_SEEK_FLAG_IN_CACHE: Int32 = 1024

let MDK_RENDER_API_METAL: Int32 = 3

let MDK_COLOR_SPACE_UNKNOWN: Int32 = 0
let MDK_COLOR_SPACE_BT709: Int32 = 1
let MDK_COLOR_SPACE_BT2100_PQ: Int32 = 2
let MDK_COLOR_SPACE_BT2100_HLG: Int32 = 7

/// Exact LP64 vtable slot indices in `struct mdkPlayerAPI` (`mdk/c/Player.h`).
/// Accessed via explicit byte offsets (`slot * 8`) so Swift struct packing/reordering
/// can never corrupt the C ABI on arm64 or x86_64 Release builds.
private enum MarcoMdkVtableSlot: Int {
  case object = 0
  case setMute = 1
  case setVolume = 2
  case setMedia = 3
  case setMediaForType = 4
  case setNextMedia = 7
  case prepare = 13
  case mediaInfo = 14
  case setState = 15
  case onStateChanged = 17
  case waitFor = 18
  case setVideoSurfaceSize = 26
  case setAspectRatio = 28
  case renderVideo = 31
  case setBackgroundColor = 32
  case setRenderCallback = 33
  case position = 38
  case seekWithFlags = 39
  case setPlaybackRate = 41
  case buffered = 43
  case onEvent = 46
  case setBufferRange = 47
  case setProperty = 49
  case setRenderAPI = 56
  case setActiveTracks = 61
  case setDecoders = 62
  case setColorSpace = 66
  case onMediaStatus = 67
}

/// Safe raw-offset accessor over `const struct mdkPlayerAPI*`.
/// All 2-pointer MDK callback structs (`{ fn, opaque }`) are passed as two consecutive
/// GP register arguments, which is ABI-identical on both Apple Silicon (AAPCS64) and
/// Intel macOS (System V AMD64) for all calls with <= 5 integer parameters.
private struct MarcoMdkPlayerHandle {
  let apiRaw: UnsafeRawPointer
  let object: OpaquePointer

  typealias SetMuteFn = @convention(c) (OpaquePointer?, Bool) -> Void
  typealias SetVolumeFn = @convention(c) (OpaquePointer?, Float) -> Void
  typealias SetMediaFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Void
  typealias SetMediaForTypeFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32) -> Void
  typealias SetNextMediaFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int64, Int32) -> Void
  typealias PrepareCbFn = @convention(c) (Int64, UnsafeMutablePointer<Bool>?, UnsafeMutableRawPointer?) -> Bool
  typealias PrepareFn = @convention(c) (OpaquePointer?, Int64, PrepareCbFn?, UnsafeMutableRawPointer?, Int32) -> Void
  typealias MediaInfoFn = @convention(c) (OpaquePointer?) -> UnsafeRawPointer?
  typealias SetStateFn = @convention(c) (OpaquePointer?, Int32) -> Void
  typealias StateChangedCbFn = @convention(c) (Int32, UnsafeMutableRawPointer?) -> Void
  typealias OnStateChangedFn = @convention(c) (OpaquePointer?, StateChangedCbFn?, UnsafeMutableRawPointer?) -> Void
  typealias WaitForFn = @convention(c) (OpaquePointer?, Int32, Int) -> Bool
  typealias SetVideoSurfaceSizeFn = @convention(c) (OpaquePointer?, Int32, Int32, UnsafeMutableRawPointer?) -> Void
  typealias SetAspectRatioFn = @convention(c) (OpaquePointer?, Float, UnsafeMutableRawPointer?) -> Void
  typealias RenderVideoFn = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Double
  typealias SetBackgroundColorFn = @convention(c) (OpaquePointer?, Float, Float, Float, Float, UnsafeMutableRawPointer?) -> Void
  typealias RenderCbFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
  typealias SetRenderCallbackFn = @convention(c) (OpaquePointer?, RenderCbFn?, UnsafeMutableRawPointer?) -> Void
  typealias PositionFn = @convention(c) (OpaquePointer?) -> Int64
  typealias SeekCbFn = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Void
  typealias SeekWithFlagsFn = @convention(c) (OpaquePointer?, Int64, Int32, SeekCbFn?, UnsafeMutableRawPointer?) -> Bool
  typealias SetPlaybackRateFn = @convention(c) (OpaquePointer?, Float) -> Void
  typealias BufferedFn = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int64>?) -> Int64
  typealias MediaEventCbFn = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Bool
  typealias OnEventFn = @convention(c) (OpaquePointer?, MediaEventCbFn?, UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?) -> Void
  typealias SetBufferRangeFn = @convention(c) (OpaquePointer?, Int64, Int64, Bool) -> Void
  typealias SetPropertyFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
  typealias SetRenderAPIFn = @convention(c) (OpaquePointer?, UnsafeRawPointer, UnsafeMutableRawPointer?) -> Void
  typealias SetActiveTracksFn = @convention(c) (OpaquePointer?, Int32, UnsafePointer<Int32>?, Int) -> Void
  typealias SetDecodersFn = @convention(c) (OpaquePointer?, Int32, UnsafePointer<UnsafePointer<CChar>?>?) -> Void
  typealias SetColorSpaceFn = @convention(c) (OpaquePointer?, Int32, UnsafeMutableRawPointer?) -> Void
  typealias MediaStatusCbFn = @convention(c) (Int32, Int32, UnsafeMutableRawPointer?) -> Bool
  typealias OnMediaStatusFn = @convention(c) (OpaquePointer?, MediaStatusCbFn?, UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?) -> Void

  init?(apiRaw: UnsafeRawPointer) {
    guard let objPtr = apiRaw.load(fromByteOffset: MarcoMdkVtableSlot.object.rawValue * 8, as: OpaquePointer?.self) else {
      return nil
    }
    self.apiRaw = apiRaw
    self.object = objPtr
  }

  private func loadFn<T>(_ slot: MarcoMdkVtableSlot) -> T? {
    guard let raw = apiRaw.load(fromByteOffset: slot.rawValue * 8, as: UnsafeRawPointer?.self) else {
      return nil
    }
    return unsafeBitCast(raw, to: T.self)
  }

  func setMute(_ value: Bool) {
    let fn: SetMuteFn? = loadFn(.setMute)
    fn?(object, value)
  }

  func setVolume(_ value: Float) {
    let fn: SetVolumeFn? = loadFn(.setVolume)
    fn?(object, value)
  }

  func setMedia(_ url: String) {
    let fn: SetMediaFn? = loadFn(.setMedia)
    url.withCString { cStr in
      fn?(object, cStr)
    }
  }

  func setMediaForType(_ url: String, type: Int32) {
    let fn: SetMediaForTypeFn? = loadFn(.setMediaForType)
    url.withCString { cStr in
      fn?(object, cStr, type)
    }
  }

  func setNextMedia(_ url: String?, startPosition: Int64, flags: Int32) {
    let fn: SetNextMediaFn? = loadFn(.setNextMedia)
    if let url = url {
      url.withCString { cStr in
        fn?(object, cStr, startPosition, flags)
      }
    } else {
      fn?(object, nil, startPosition, flags)
    }
  }

  func prepare(startPosition: Int64, cb: PrepareCbFn?, opaque: UnsafeMutableRawPointer?, flags: Int32) {
    let fn: PrepareFn? = loadFn(.prepare)
    fn?(object, startPosition, cb, opaque, flags)
  }

  func mediaInfo() -> UnsafeRawPointer? {
    let fn: MediaInfoFn? = loadFn(.mediaInfo)
    return fn?(object)
  }

  func setState(_ state: Int32) {
    let fn: SetStateFn? = loadFn(.setState)
    fn?(object, state)
  }

  func onStateChanged(cb: StateChangedCbFn?, opaque: UnsafeMutableRawPointer?) {
    let fn: OnStateChangedFn? = loadFn(.onStateChanged)
    fn?(object, cb, opaque)
  }

  @discardableResult
  func waitFor(_ state: Int32, timeoutMs: Int) -> Bool {
    let fn: WaitForFn? = loadFn(.waitFor)
    return fn?(object, state, timeoutMs) ?? false
  }

  func setVideoSurfaceSize(width: Int32, height: Int32, voOpaque: UnsafeMutableRawPointer? = nil) {
    let fn: SetVideoSurfaceSizeFn? = loadFn(.setVideoSurfaceSize)
    fn?(object, width, height, voOpaque)
  }

  func setAspectRatio(_ ratio: Float, voOpaque: UnsafeMutableRawPointer? = nil) {
    let fn: SetAspectRatioFn? = loadFn(.setAspectRatio)
    fn?(object, ratio, voOpaque)
  }

  func renderVideo(voOpaque: UnsafeMutableRawPointer? = nil) -> Double {
    let fn: RenderVideoFn? = loadFn(.renderVideo)
    return fn?(object, voOpaque) ?? -1.0
  }

  func setBackgroundColor(r: Float, g: Float, b: Float, a: Float, voOpaque: UnsafeMutableRawPointer? = nil) {
    let fn: SetBackgroundColorFn? = loadFn(.setBackgroundColor)
    fn?(object, r, g, b, a, voOpaque)
  }

  func setRenderCallback(cb: RenderCbFn?, opaque: UnsafeMutableRawPointer?) {
    let fn: SetRenderCallbackFn? = loadFn(.setRenderCallback)
    fn?(object, cb, opaque)
  }

  func positionMs() -> Int64 {
    let fn: PositionFn? = loadFn(.position)
    return fn?(object) ?? 0
  }

  @discardableResult
  func seekWithFlags(posMs: Int64, flags: Int32, cb: SeekCbFn?, opaque: UnsafeMutableRawPointer?) -> Bool {
    let fn: SeekWithFlagsFn? = loadFn(.seekWithFlags)
    return fn?(object, posMs, flags, cb, opaque) ?? false
  }

  func setPlaybackRate(_ rate: Float) {
    let fn: SetPlaybackRateFn? = loadFn(.setPlaybackRate)
    fn?(object, rate)
  }

  func bufferedMs() -> Int64 {
    let fn: BufferedFn? = loadFn(.buffered)
    var bytes: Int64 = 0
    return fn?(object, &bytes) ?? 0
  }

  func onEvent(cb: MediaEventCbFn?, opaque: UnsafeMutableRawPointer?) {
    let fn: OnEventFn? = loadFn(.onEvent)
    fn?(object, cb, opaque, nil)
  }

  func setBufferRange(minMs: Int64, maxMs: Int64, drop: Bool) {
    let fn: SetBufferRangeFn? = loadFn(.setBufferRange)
    fn?(object, minMs, maxMs, drop)
  }

  func setProperty(_ key: String, value: String) {
    let fn: SetPropertyFn? = loadFn(.setProperty)
    key.withCString { k in
      value.withCString { v in
        fn?(object, k, v)
      }
    }
  }

  /// Passing NULL crashes libmdk 0.40 (`Player::setRenderAPI` dereferences `api->type` unconditionally).
  /// To release a video output renderer, call `setVideoSurfaceSize(width: -1, height: -1)`.
  func setRenderAPI(_ rawApi: UnsafeRawPointer, voOpaque: UnsafeMutableRawPointer? = nil) {
    let fn: SetRenderAPIFn? = loadFn(.setRenderAPI)
    fn?(object, rawApi, voOpaque)
  }

  func setActiveTracks(type: Int32, tracks: [Int32]) {
    let fn: SetActiveTracksFn? = loadFn(.setActiveTracks)
    if tracks.isEmpty {
      fn?(object, type, nil, 0)
    } else {
      tracks.withUnsafeBufferPointer { buf in
        fn?(object, type, buf.baseAddress, buf.count)
      }
    }
  }

  func setDecoders(type: Int32, names: [String]) {
    let fn: SetDecodersFn? = loadFn(.setDecoders)
    var cStrings: [UnsafeMutablePointer<CChar>?] = names.map { strdup($0) }
    cStrings.append(nil)
    defer {
      for ptr in cStrings where ptr != nil {
        free(ptr)
      }
    }
    let constPtrs: [UnsafePointer<CChar>?] = cStrings.map { $0.map { UnsafePointer($0) } }
    constPtrs.withUnsafeBufferPointer { buf in
      fn?(object, type, buf.baseAddress)
    }
  }

  func setColorSpace(_ colorSpace: Int32, voOpaque: UnsafeMutableRawPointer? = nil) {
    let fn: SetColorSpaceFn? = loadFn(.setColorSpace)
    fn?(object, colorSpace, voOpaque)
  }

  func onMediaStatus(cb: MediaStatusCbFn?, opaque: UnsafeMutableRawPointer?) {
    let fn: OnMediaStatusFn? = loadFn(.onMediaStatus)
    fn?(object, cb, opaque, nil)
  }
}

// MARK: - Dolby Vision Detection Helper

enum MarcoDolbyVisionDetector {
  private static let titleRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"(?:杜比视界|dolby[\s._\-]*vision|\bdovi\b|\bdvhe\b|\bdvh1\b|\bdav1\b|(?:^|[\s._\-\[\(【（/|+·])dv(?=$|[\s._\-\]\)】）/|+·]))"#,
    options: [.caseInsensitive]
  )

  /// Detects Dolby Vision metadata (Profile 5 / 7 / 8 `ICtCp` / `dovi`) from title,
  /// line name, spec badges, or URL so macOS routes directly to the native MDK Metal
  /// Dolby Vision RPU reshaper without ever flashing a green/purple OpenGL frame.
  static func isLikelyDolbyVision(
    url: String = "",
    episodeTitle: String = "",
    lineName: String = "",
    videoTitle: String = "",
    specBadges: [String] = []
  ) -> Bool {
    let badgeText = specBadges.joined(separator: " ")
    let combined = [videoTitle, episodeTitle, lineName, badgeText, url].joined(separator: " ")
    guard !combined.isEmpty, let regex = titleRegex else { return false }
    let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
    return regex.firstMatch(in: combined, options: [], range: range) != nil
  }

  /// Runtime bitstream fallback check for unlabeled files whose filename carries no DV token
  /// but whose libmpv `video-params/colormatrix` or `video-codec` reveals Dolby Vision / ICtCp.
  static func isDolbyVisionRuntimeSignal(colormatrix: String, codec: String = "") -> Bool {
    let cm = colormatrix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if cm.contains("dolbyvision") || cm.contains("dovi") || cm.contains("ictcp") || cm.contains("ipt") {
      return true
    }
    let cd = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return cd.contains("dovi") || cd.contains("dvhe") || cd.contains("dvh1")
  }
}

// MARK: - Dynamic mdk.framework Loader

final class MarcoMdkLibrary: @unchecked Sendable {
  /// Process-lifetime shared instance so `mdk.framework` is loaded once and never `dlclose`d.
  static let shared: MarcoMdkLibrary? = MarcoMdkLibrary()

  typealias PlayerAPINewFn = @convention(c) () -> UnsafeRawPointer?
  typealias PlayerAPIDeleteFn = @convention(c) (UnsafeMutablePointer<UnsafeRawPointer?>?) -> Void
  typealias SetGlobalOptionStringFn = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
  typealias StreamParamsFn = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
  typealias StreamMetadataFn = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Bool

  private let dlHandle: UnsafeMutableRawPointer
  let loadedLibraryPath: String

  let mdkPlayerAPI_new: PlayerAPINewFn
  let mdkPlayerAPI_delete: PlayerAPIDeleteFn
  let MDK_setGlobalOptionString: SetGlobalOptionStringFn?
  let MDK_AudioStreamCodecParameters: StreamParamsFn?
  let MDK_AudioStreamMetadata: StreamMetadataFn?
  let MDK_VideoStreamCodecParameters: StreamParamsFn?
  let MDK_SubtitleStreamCodecParameters: StreamParamsFn?
  let MDK_SubtitleStreamMetadata: StreamMetadataFn?

  init?() {
    var candidates: [String] = []
    if let frameworksURL = Bundle.main.privateFrameworksURL {
      candidates.append(frameworksURL.appendingPathComponent("mdk.framework/Versions/A/mdk").path)
      candidates.append(frameworksURL.appendingPathComponent("mdk.framework/mdk").path)
    }
    candidates.append("@rpath/mdk.framework/Versions/A/mdk")
    candidates.append("@rpath/mdk.framework/mdk")

    var openedHandle: UnsafeMutableRawPointer?
    var openedPath = ""
    for path in candidates {
      if let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
        openedHandle = handle
        openedPath = path
        break
      }
    }

    guard let rawHandle = openedHandle else {
      return nil
    }

    guard
      let fnNew: PlayerAPINewFn = Self.resolveSymbol(rawHandle, "mdkPlayerAPI_new"),
      let fnDelete: PlayerAPIDeleteFn = Self.resolveSymbol(rawHandle, "mdkPlayerAPI_delete")
    else {
      dlclose(rawHandle)
      return nil
    }

    self.dlHandle = rawHandle
    self.loadedLibraryPath = openedPath
    self.mdkPlayerAPI_new = fnNew
    self.mdkPlayerAPI_delete = fnDelete
    self.MDK_setGlobalOptionString = Self.resolveSymbol(rawHandle, "MDK_setGlobalOptionString")
    self.MDK_AudioStreamCodecParameters = Self.resolveSymbol(rawHandle, "MDK_AudioStreamCodecParameters")
    self.MDK_AudioStreamMetadata = Self.resolveSymbol(rawHandle, "MDK_AudioStreamMetadata")
    self.MDK_VideoStreamCodecParameters = Self.resolveSymbol(rawHandle, "MDK_VideoStreamCodecParameters")
    self.MDK_SubtitleStreamCodecParameters = Self.resolveSymbol(rawHandle, "MDK_SubtitleStreamCodecParameters")
    self.MDK_SubtitleStreamMetadata = Self.resolveSymbol(rawHandle, "MDK_SubtitleStreamMetadata")

    configureGlobalDefaults()
  }

  private func configureGlobalDefaults() {
    guard let setGlobal = MDK_setGlobalOptionString else { return }
    let fontCandidates = [
      "/System/Library/Fonts/PingFang.ttc",
      "/System/Library/Fonts/STHeiti Medium.ttc",
      "/System/Library/Fonts/Hiragino Sans GB.ttc",
    ]
    for fontPath in fontCandidates where FileManager.default.fileExists(atPath: fontPath) {
      "subtitle.fonts.file".withCString { k in
        fontPath.withCString { v in
          setGlobal(k, v)
        }
      }
      break
    }
  }

  private static func resolveSymbol<T>(_ handle: UnsafeMutableRawPointer, _ name: String) -> T? {
    guard let sym = dlsym(handle, name) else { return nil }
    return unsafeBitCast(sym, to: T.self)
  }

  static func isMetalSupported() -> Bool {
    return MTLCreateSystemDefaultDevice() != nil
  }
}

// MARK: - Native CAMetalLayer Hosting View for MDK (Dolby Vision & HDR)

final class MarcoMdkMetalNSView: NSView {
  let metalDevice: MTLDevice?
  let commandQueue: MTLCommandQueue?

  var metalLayer: CAMetalLayer? {
    layer as? CAMetalLayer
  }

  var onSurfaceSizeChanged: ((Int32, Int32) -> Void)?

  private let pixelSizeStorage = OSAllocatedUnfairLock<(Int32, Int32)>(initialState: (0, 0))

  override init(frame frameRect: NSRect) {
    let dev = MTLCreateSystemDefaultDevice()
    self.metalDevice = dev
    self.commandQueue = dev?.makeCommandQueue()
    super.init(frame: frameRect)
    configureView()
  }

  required init?(coder: NSCoder) {
    let dev = MTLCreateSystemDefaultDevice()
    self.metalDevice = dev
    self.commandQueue = dev?.makeCommandQueue()
    super.init(coder: coder)
    configureView()
  }

  private func configureView() {
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    layerContentsPlacement = .scaleAxesIndependently
  }

  override func makeBackingLayer() -> CALayer {
    let ml = CAMetalLayer()
    ml.device = metalDevice
    // Standard BGRA8Unorm + CAMetalLayer reference lets MDK execute full Dolby Vision
    // Profile 5/7/8 RPU reshaping + BT.2390 tone-mapping cleanly across SDR & XDR displays.
    ml.pixelFormat = .bgra8Unorm
    ml.framebufferOnly = true
    ml.isOpaque = true
    ml.displaySyncEnabled = true
    ml.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    ml.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    return ml
  }

  override var isOpaque: Bool { true }

  nonisolated func currentPixelSize() -> (Int32, Int32) {
    pixelSizeStorage.withLock { $0 }
  }

  func syncDrawableSizeAndNotify() {
    guard let ml = metalLayer else { return }
    let scale = max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
    if ml.contentsScale != scale {
      ml.contentsScale = scale
    }
    let w = bounds.width
    let h = bounds.height
    guard w >= 1.0 && h >= 1.0 else {
      pixelSizeStorage.withLock { $0 = (0, 0) }
      return
    }
    let pxW = max(1, Int32((w * scale).rounded()))
    let pxH = max(1, Int32((h * scale).rounded()))
    let nextDrawableSize = CGSize(width: CGFloat(pxW), height: CGFloat(pxH))
    if ml.drawableSize != nextDrawableSize {
      ml.drawableSize = nextDrawableSize
    }
    let changed = pixelSizeStorage.withLock { state -> Bool in
      let diff = (state.0 != pxW || state.1 != pxH)
      state = (pxW, pxH)
      return diff
    }

    if changed || window != nil {
      onSurfaceSizeChanged?(pxW, pxH)
    }
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    syncDrawableSizeAndNotify()
  }

  override func layout() {
    super.layout()
    syncDrawableSizeAndNotify()
  }

  override func viewDidEndLiveResize() {
    super.viewDidEndLiveResize()
    syncDrawableSizeAndNotify()
  }

  override func viewDidUnhide() {
    super.viewDidUnhide()
    syncDrawableSizeAndNotify()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    syncDrawableSizeAndNotify()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    syncDrawableSizeAndNotify()
  }
}

// MARK: - Callback Lifetime Box for Safe C-ABI Dispatch

private final class MarcoMdkCallbackBox: @unchecked Sendable {
  private let lock = NSLock()
  private weak var owner: MarcoMdkEngine?
  private var invalidated: Bool = false

  // Render-queue-only active drawable acquired lazily inside `currentRenderTarget`.
  weak var metalLayer: CAMetalLayer?
  var activeDrawable: CAMetalDrawable?

  // Strong references held only during async teardown so unretained Metal/CALayer
  // pointers passed to libmdk remain alive until `mdkPlayerAPI_delete` returns.
  private var teardownRetainedObjects: [AnyObject] = []

  init(owner: MarcoMdkEngine, metalLayer: CAMetalLayer?) {
    self.owner = owner
    self.metalLayer = metalLayer
  }

  func invalidate(retainingForTeardown objects: [AnyObject] = []) {
    lock.lock()
    invalidated = true
    owner = nil
    metalLayer = nil
    teardownRetainedObjects = objects
    lock.unlock()
  }

  func withOwner(_ body: (MarcoMdkEngine) -> Void) {
    lock.lock()
    let target = invalidated ? nil : owner
    lock.unlock()
    if let engine = target {
      body(engine)
    }
  }

  func acquireRenderTargetTexture() -> UnsafeRawPointer? {
    lock.lock()
    let dead = invalidated
    let layer = metalLayer
    lock.unlock()
    guard !dead, let ml = layer else { return nil }
    if let existing = activeDrawable {
      return UnsafeRawPointer(Unmanaged.passUnretained(existing.texture as AnyObject).toOpaque())
    }
    guard let drawable = ml.nextDrawable() else { return nil }
    activeDrawable = drawable
    return UnsafeRawPointer(Unmanaged.passUnretained(drawable.texture as AnyObject).toOpaque())
  }
}

// MARK: - Native MDK Metal Engine (Dolby Vision Profile 5/7/8 + Zero-Copy VideoToolbox + Metal)

final class MarcoMdkEngine: @unchecked Sendable {
  private static let defaultUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

  private let library: MarcoMdkLibrary
  private weak var hostView: MarcoMdkMetalNSView?
  private let metalDevice: MTLDevice
  private let commandQueue: MTLCommandQueue
  private let metalLayer: CAMetalLayer
  private let playbackClock: MarcoAtomicPlaybackClock

  private let controlQueue = DispatchQueue(
    label: "com.pilipala.marcomovie.mdk.control",
    qos: .userInitiated
  )
  private let renderQueue = DispatchQueue(
    label: "com.pilipala.marcomovie.mdk.render",
    qos: .userInteractive
  )
  private let stateLock = NSLock()

  private var playerHandle: MarcoMdkPlayerHandle?
  private var callbackBox: MarcoMdkCallbackBox?
  private var pollTimer: DispatchSourceTimer?

  private var isShuttingDown: Bool = false
  private var isActivePlayback: Bool = false
  private var renderScheduled: Bool = false
  private var renderSurfaceConfigured: Bool = false
  private var lastSurfaceWidth: Int32 = 0
  private var lastSurfaceHeight: Int32 = 0
  private var loadGeneration: Int = 0
  private var currentIsLive: Bool = false
  private var didEmitLoadedForLoad: Bool = false
  private var didEmitFirstFrameForLoad: Bool = false
  private var didEmitEndedForLoad: Bool = false
  private var lastDurationSec: Double = 0
  private var lastBuffering: Bool = false
  private var lastPaused: Bool = true
  private var lastAudioId: String = "0"
  private var lastSubId: String = "0"
  private var currentAspectMode: MarcoAspectMode = .contain

  var callbacks = MarcoEngineCallbacks()

  @MainActor
  init?(hostView: MarcoMdkMetalNSView, playbackClock: MarcoAtomicPlaybackClock = MarcoAtomicPlaybackClock()) {
    guard let lib = MarcoMdkLibrary.shared else { return nil }
    _ = hostView.layer
    guard let dev = hostView.metalDevice,
          let queue = hostView.commandQueue,
          let ml = hostView.metalLayer else {
      return nil
    }
    guard let rawApi = lib.mdkPlayerAPI_new(),
          let handle = MarcoMdkPlayerHandle(apiRaw: rawApi) else {
      return nil
    }

    self.library = lib
    self.hostView = hostView
    self.metalDevice = dev
    self.commandQueue = queue
    self.metalLayer = ml
    self.playbackClock = playbackClock
    self.playerHandle = handle

    let box = MarcoMdkCallbackBox(owner: self, metalLayer: ml)
    self.callbackBox = box

    configureInitialPlayerState(handle: handle, box: box)

    hostView.onSurfaceSizeChanged = { [weak self] w, h in
      self?.updateSurfaceSize(width: w, height: h)
    }

    let (initW, initH) = hostView.currentPixelSize()
    if initW > 0 && initH > 0 {
      updateSurfaceSize(width: initW, height: initH)
    }

    startTelemetryPollTimer()
  }

  deinit
  {
    shutdown()
  }

  private func configureInitialPlayerState(
    handle: MarcoMdkPlayerHandle,
    box: MarcoMdkCallbackBox
  ) {
    let boxPtr = Unmanaged.passUnretained(box).toOpaque()

    // Official recommended macOS zero-copy VideoToolbox decoder priority
    handle.setDecoders(type: MDK_MEDIA_TYPE_VIDEO, names: ["VT", "FFmpeg", "dav1d"])

    // Network resilience, cloud-drive HLS compatibility & subtitle defaults
    handle.setProperty("avformat.strict", value: "experimental")
    handle.setProperty("avformat.safe", value: "0")
    handle.setProperty("avformat.rtsp_transport", value: "tcp")
    handle.setProperty("avformat.extension_picky", value: "0")
    handle.setProperty("avformat.allowed_segment_extensions", value: "ALL")
    handle.setProperty("avio.reconnect", value: "1")
    handle.setProperty("avio.reconnect_streamed", value: "1")
    handle.setProperty("avio.reconnect_delay_max", value: "4")
    handle.setProperty(
      "avio.protocol_whitelist",
      value: "file,ftp,rtmp,http,https,tls,rtp,tcp,udp,crypto,httpproxy,data,concatf,concat,subfile"
    )
    handle.setProperty("continue_at_end", value: "1")
    handle.setProperty("subtitle", value: "1")
    handle.setProperty("cc", value: "1")
    handle.setBufferRange(minMs: 1000, maxMs: 12000, drop: false)

    // Populate `struct mdkMetalRenderAPI` by exact LP64 C byte offsets (80 bytes total).
    // Encode versioned type (`RenderAPI::Metal | (1 << 30) | (sizeof(MetalRenderAPI) << 16)`)
    // matching MDK 0.27+/0.39+ C++ `MetalRenderAPI()` so `layer` HDR/Dolby Vision metadata is honored.
    let rtCallback: @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer? = { opaque in
      guard let opaque = opaque else { return nil }
      let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
      return cbBox.acquireRenderTargetTexture()
    }
    let raBuf = UnsafeMutableRawPointer.allocate(byteCount: 80, alignment: 8)
    raBuf.initializeMemory(as: UInt8.self, repeating: 0, count: 80)
    defer { raBuf.deallocate() }
    let versionedMetalType: Int32 = MDK_RENDER_API_METAL | (1 << 30) | (80 << 16)
    raBuf.storeBytes(of: versionedMetalType, toByteOffset: 0, as: Int32.self)
    raBuf.storeBytes(of: UnsafeRawPointer(Unmanaged.passUnretained(metalDevice as AnyObject).toOpaque()), toByteOffset: 8, as: UnsafeRawPointer.self)
    raBuf.storeBytes(of: UnsafeRawPointer(Unmanaged.passUnretained(commandQueue as AnyObject).toOpaque()), toByteOffset: 16, as: UnsafeRawPointer.self)
    // offset 24: texture = nil (uses currentRenderTarget callback)
    raBuf.storeBytes(of: UnsafeRawPointer(boxPtr), toByteOffset: 32, as: UnsafeRawPointer.self)
    raBuf.storeBytes(of: unsafeBitCast(rtCallback, to: UnsafeRawPointer.self), toByteOffset: 40, as: UnsafeRawPointer.self)
    raBuf.storeBytes(of: UnsafeRawPointer(Unmanaged.passUnretained(metalLayer).toOpaque()), toByteOffset: 48, as: UnsafeRawPointer.self)
    // offset 56: currentCommand = nil
    raBuf.storeBytes(of: Int32(-1), toByteOffset: 64, as: Int32.self)
    raBuf.storeBytes(of: UInt32(0), toByteOffset: 68, as: UInt32.self)
    raBuf.storeBytes(of: UInt32(0), toByteOffset: 72, as: UInt32.self)
    handle.setRenderAPI(UnsafeRawPointer(raBuf))

    handle.setColorSpace(MDK_COLOR_SPACE_UNKNOWN)
    handle.setBackgroundColor(r: 0, g: 0, b: 0, a: 1)

    handle.setRenderCallback(
      cb: { _, opaque in
        guard let opaque = opaque else { return }
        let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
        cbBox.withOwner { engine in
          engine.scheduleRenderFrame()
        }
      },
      opaque: boxPtr
    )

    handle.onMediaStatus(
      cb: { oldVal, newVal, opaque in
        guard let opaque = opaque else { return true }
        let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
        cbBox.withOwner { engine in
          engine.handleMediaStatusChanged(oldStatus: oldVal, newStatus: newVal)
        }
        return true
      },
      opaque: boxPtr
    )

    handle.onStateChanged(
      cb: { newState, opaque in
        guard let opaque = opaque else { return }
        let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
        cbBox.withOwner { engine in
          engine.handlePlaybackStateChanged(newState)
        }
      },
      opaque: boxPtr
    )

    handle.onEvent(
      cb: { evRaw, opaque in
        guard let opaque = opaque, let evPtr = evRaw else { return false }
        let err = evPtr.load(fromByteOffset: 0, as: Int64.self)
        let catPtr = evPtr.load(fromByteOffset: 8, as: UnsafePointer<CChar>?.self)
        let detailPtr = evPtr.load(fromByteOffset: 16, as: UnsafePointer<CChar>?.self)
        let cat = catPtr.map { String(cString: $0) } ?? ""
        let detail = detailPtr.map { String(cString: $0) } ?? ""
        let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
        cbBox.withOwner { engine in
          engine.handleMediaEvent(error: err, category: cat, detail: detail)
        }
        return false
      },
      opaque: boxPtr
    )
  }

  private func activeHandle() -> MarcoMdkPlayerHandle? {
    stateLock.lock()
    defer { stateLock.unlock() }
    guard !isShuttingDown else { return nil }
    return playerHandle
  }

  func updateSurfaceSize(width: Int32, height: Int32) {
    guard width > 0 && height > 0 else { return }
    renderQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle() else { return }
      self.stateLock.lock()
      let same = self.renderSurfaceConfigured
        && self.lastSurfaceWidth == width
        && self.lastSurfaceHeight == height
      self.lastSurfaceWidth = width
      self.lastSurfaceHeight = height
      self.renderSurfaceConfigured = true
      let aspect = self.currentAspectMode
      self.stateLock.unlock()

      if !same {
        handle.setVideoSurfaceSize(width: width, height: height)
        self.applyAspectRatio(handle: handle, mode: aspect)
      }
      self.renderFrameOnRenderQueue()
    }
  }

  private func scheduleRenderFrame() {
    stateLock.lock()
    if isShuttingDown || renderScheduled {
      stateLock.unlock()
      return
    }
    renderScheduled = true
    stateLock.unlock()

    renderQueue.async { [weak self] in
      guard let self = self else { return }
      self.stateLock.lock()
      self.renderScheduled = false
      let shuttingDown = self.isShuttingDown
      self.stateLock.unlock()
      guard !shuttingDown else { return }
      self.renderFrameOnRenderQueue()
    }
  }

  private func renderFrameOnRenderQueue() {
    guard let handle = activeHandle(), let box = callbackBox else { return }
    stateLock.lock()
    let hasSize = renderSurfaceConfigured && lastSurfaceWidth > 0 && lastSurfaceHeight > 0
    stateLock.unlock()

    if !hasSize, let hv = hostView {
      let (w, h) = hv.currentPixelSize()
      if w > 0 && h > 0 {
        stateLock.lock()
        lastSurfaceWidth = w
        lastSurfaceHeight = h
        renderSurfaceConfigured = true
        let aspect = currentAspectMode
        stateLock.unlock()
        handle.setVideoSurfaceSize(width: w, height: h)
        applyAspectRatio(handle: handle, mode: aspect)
      } else {
        return
      }
    }

    autoreleasepool {
      box.activeDrawable = nil
      let renderedTimestamp = handle.renderVideo()
      if let drawable = box.activeDrawable {
        box.activeDrawable = nil
        if let cmdBuf = commandQueue.makeCommandBuffer() {
          cmdBuf.present(drawable)
          cmdBuf.commit()
        }
      }

      if renderedTimestamp >= 0 {
        stateLock.lock()
        let shouldEmitFirst = isActivePlayback && !didEmitFirstFrameForLoad
        if shouldEmitFirst {
          didEmitFirstFrameForLoad = true
        }
        stateLock.unlock()
        if shouldEmitFirst {
          DispatchQueue.main.async { [weak self] in
            self?.callbacks.onFirstFrameReady?()
          }
        }
      }
    }
  }

  // MARK: - Playback Controls

  func load(
    resolution: MarcoPlaybackResolution,
    aspectMode: MarcoAspectMode,
    speed: Double,
    volume: Double,
    muted: Bool
  ) {
    let trimmedUrl = resolution.playUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedUrl.isEmpty else {
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?("播放地址为空")
      }
      return
    }

    stateLock.lock()
    loadGeneration &+= 1
    let gen = loadGeneration
    isActivePlayback = true
    currentIsLive = resolution.isLive
    didEmitLoadedForLoad = false
    didEmitFirstFrameForLoad = false
    didEmitEndedForLoad = false
    lastDurationSec = 0
    lastBuffering = false
    lastPaused = true
    lastAudioId = "0"
    lastSubId = "0"
    currentAspectMode = aspectMode
    stateLock.unlock()

    let resumeMs: Int64 = (!resolution.isLive && resolution.resumePositionMs > 1000)
      ? Int64(resolution.resumePositionMs)
      : 0
    let headers = resolution.headers
    let extAudioUrl = resolution.audioFileUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let isLive = resolution.isLive
    let clampedSpeed = Float(min(4.0, max(0.25, speed.isFinite ? speed : 1.0)))
    let clampedVol = Float(min(1.5, max(0.0, (volume.isFinite ? volume : 100.0) / 100.0)))

    controlQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle(), let box = self.callbackBox else { return }
      self.stateLock.lock()
      let stale = (self.loadGeneration != gen) || self.isShuttingDown
      self.stateLock.unlock()
      guard !stale else { return }

      handle.setNextMedia(nil, startPosition: -1, flags: 0)
      handle.setState(MDK_STATE_STOPPED)
      _ = handle.waitFor(MDK_STATE_STOPPED, timeoutMs: 1500)

      self.stateLock.lock()
      let staleAfterStop = (self.loadGeneration != gen) || self.isShuttingDown
      self.stateLock.unlock()
      guard !staleAfterStop else { return }

      if isLive {
        handle.setBufferRange(minMs: 250, maxMs: 2000, drop: true)
      } else {
        handle.setBufferRange(minMs: 1000, maxMs: 12000, drop: false)
      }

      var ua = Self.defaultUserAgent
      var referer = ""
      var headerLines: [String] = []
      for (k, v) in headers {
        let key = k
          .replacingOccurrences(of: "\r", with: "")
          .replacingOccurrences(of: "\n", with: "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let val = v
          .replacingOccurrences(of: "\r", with: "")
          .replacingOccurrences(of: "\n", with: "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty && !val.isEmpty else { continue }
        let lower = key.lowercased()
        if lower == "user-agent" {
          ua = val
        } else if lower == "referer" || lower == "referrer" {
          referer = val
        } else if lower == "host" || lower == "content-length" {
          continue
        }
        headerLines.append("\(key): \(val)")
      }
      handle.setProperty("avio.user_agent", value: ua)
      handle.setProperty("avio.referer", value: referer)
      handle.setProperty(
        "avio.headers",
        value: headerLines.isEmpty ? "" : (headerLines.joined(separator: "\r\n") + "\r\n")
      )
      handle.setProperty("avio.tls_verify", value: "0")
      handle.setProperty("avio.reconnect", value: "1")
      handle.setProperty("avio.reconnect_streamed", value: "1")
      handle.setProperty("avio.reconnect_on_network_error", value: "1")
      handle.setProperty("avio.reconnect_delay_max", value: isLive ? "2" : "4")
      handle.setProperty("avformat.allowed_extensions", value: "ALL")
      handle.setProperty("avformat.strict", value: "experimental")
      handle.setProperty(
        "avformat.protocol_whitelist",
        value: "udp,rtp,tcp,tls,data,file,http,https,crypto"
      )
      handle.setProperty("subtitle", value: "1")
      handle.setProperty("cc", value: "1")

      self.stateLock.lock()
      let staleBeforeMedia = (self.loadGeneration != gen) || self.isShuttingDown
      self.stateLock.unlock()
      guard !staleBeforeMedia else { return }

      handle.setMedia(trimmedUrl)
      if !extAudioUrl.isEmpty {
        handle.setMediaForType(extAudioUrl, type: MDK_MEDIA_TYPE_AUDIO)
      }

      handle.setPlaybackRate(isLive ? 1.0 : clampedSpeed)
      handle.setVolume(clampedVol)
      handle.setMute(muted)
      self.applyAspectRatio(handle: handle, mode: aspectMode)

      let boxPtr = Unmanaged.passUnretained(box).toOpaque()
      handle.prepare(
        startPosition: resumeMs,
        cb: { pos, boostPtr, opaque in
          boostPtr?.pointee = true
          guard let opaque = opaque else { return true }
          let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
          cbBox.withOwner { engine in
            engine.handlePrepared(positionMs: pos)
          }
          return true
        },
        opaque: boxPtr,
        flags: MDK_SEEK_FLAG_FROM_START | MDK_SEEK_FLAG_IN_CACHE
      )
      handle.setState(MDK_STATE_PLAYING)
    }
  }

  func setPaused(_ paused: Bool) {
    controlQueue.async { [weak self] in
      self?.activeHandle()?.setState(paused ? MDK_STATE_PAUSED : MDK_STATE_PLAYING)
    }
  }

  func seek(to seconds: Double) {
    let safeSec = max(0.0, seconds.isFinite ? seconds : 0.0)
    let targetMs = Int64((safeSec * 1000.0).rounded())
    controlQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle(), let box = self.callbackBox else { return }
      let boxPtr = Unmanaged.passUnretained(box).toOpaque()
      handle.seekWithFlags(
        posMs: targetMs,
        flags: MDK_SEEK_FLAG_FROM_START | MDK_SEEK_FLAG_IN_CACHE,
        cb: { actualMs, opaque in
          guard let opaque = opaque else { return }
          let cbBox = Unmanaged<MarcoMdkCallbackBox>.fromOpaque(opaque).takeUnretainedValue()
          cbBox.withOwner { engine in
            if actualMs >= 0 {
              engine.playbackClock.setPositionImmediate(Double(actualMs) / 1000.0)
            }
            engine.scheduleRenderFrame()
          }
        },
        opaque: boxPtr
      )
    }
  }

  func seekRelative(_ deltaSeconds: Double) {
    guard deltaSeconds.isFinite else { return }
    let current = playbackClock.interpolatedPosition()
    let dur = playbackClock.currentDuration()
    let target = dur > 0 ? min(dur, max(0.0, current + deltaSeconds)) : max(0.0, current + deltaSeconds)
    seek(to: target)
  }

  func setSpeed(_ speed: Double) {
    let clamped = Float(min(4.0, max(0.25, speed.isFinite ? speed : 1.0)))
    controlQueue.async { [weak self] in
      self?.activeHandle()?.setPlaybackRate(clamped)
    }
  }

  func setVolume(_ volume: Double) {
    let clamped = Float(min(1.5, max(0.0, (volume.isFinite ? volume : 100.0) / 100.0)))
    controlQueue.async { [weak self] in
      self?.activeHandle()?.setVolume(clamped)
    }
  }

  func setMuted(_ muted: Bool) {
    controlQueue.async { [weak self] in
      self?.activeHandle()?.setMute(muted)
    }
  }

  func setAspectMode(_ mode: MarcoAspectMode) {
    stateLock.lock()
    currentAspectMode = mode
    stateLock.unlock()
    renderQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle() else { return }
      self.applyAspectRatio(handle: handle, mode: mode)
      self.renderFrameOnRenderQueue()
    }
  }

  func selectAudioTrack(_ trackId: String) {
    stateLock.lock()
    lastAudioId = trackId
    stateLock.unlock()
    controlQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle() else { return }
      let idx: Int32 = (trackId == "auto") ? 0 : (Int32(trackId) ?? 0)
      handle.setActiveTracks(type: MDK_MEDIA_TYPE_AUDIO, tracks: [idx])
      self.refreshTracksAndVideoInfo(handle: handle)
    }
  }

  func selectSubtitleTrack(_ trackId: String) {
    stateLock.lock()
    lastSubId = trackId
    stateLock.unlock()
    controlQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle() else { return }
      let trimmed = trackId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if trimmed == "no" || trimmed == "false" || trimmed.isEmpty {
        handle.setProperty("subtitle", value: "0")
        handle.setActiveTracks(type: MDK_MEDIA_TYPE_SUBTITLE, tracks: [])
      } else {
        handle.setProperty("subtitle", value: "1")
        let idx: Int32 = (trimmed == "auto") ? 0 : (Int32(trimmed) ?? 0)
        handle.setActiveTracks(type: MDK_MEDIA_TYPE_SUBTITLE, tracks: [idx])
      }
      self.refreshTracksAndVideoInfo(handle: handle)
      self.scheduleRenderFrame()
    }
  }

  func addExternalSubtitle(path: String) {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    controlQueue.async { [weak self] in
      guard let self = self, let handle = self.activeHandle() else { return }
      handle.setProperty("subtitle", value: "1")
      handle.setMediaForType(trimmed, type: MDK_MEDIA_TYPE_SUBTITLE)
      self.refreshTracksAndVideoInfo(handle: handle)
      self.scheduleRenderFrame()
    }
  }

  func stop() {
    stateLock.lock()
    loadGeneration &+= 1
    isActivePlayback = false
    didEmitEndedForLoad = true
    lastPaused = true
    stateLock.unlock()

    controlQueue.async { [weak self] in
      guard let handle = self?.activeHandle() else { return }
      handle.setNextMedia(nil, startPosition: -1, flags: 0)
      handle.setState(MDK_STATE_STOPPED)
    }
  }

  func shutdown() {
    stateLock.lock()
    if isShuttingDown {
      stateLock.unlock()
      return
    }
    isShuttingDown = true
    isActivePlayback = false
    loadGeneration &+= 1
    let handle = playerHandle
    playerHandle = nil
    let box = callbackBox
    callbackBox = nil
    let timer = pollTimer
    pollTimer = nil
    stateLock.unlock()

    if let hv = hostView {
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          hv.onSurfaceSizeChanged = nil
        }
      } else {
        Task { @MainActor in
          hv.onSurfaceSizeChanged = nil
        }
      }
    }
    timer?.cancel()

    guard let validHandle = handle else {
      box?.invalidate()
      return
    }
    box?.invalidate(retainingForTeardown: [
      metalDevice as AnyObject,
      commandQueue as AnyObject,
      metalLayer,
    ])

    let lib = library
    let rQueue = renderQueue

    // Serialize full teardown on controlQueue so any in-flight load/seek/poll drains
    // before releasing the Metal renderer and destroying the player, and UI never stalls.
    controlQueue.async {
      // 1. Clear all callbacks so MDK drops Swift callback/opaque references.
      validHandle.setRenderCallback(cb: nil, opaque: nil)
      validHandle.onMediaStatus(cb: nil, opaque: nil)
      validHandle.onStateChanged(cb: nil, opaque: nil)
      validHandle.onEvent(cb: nil, opaque: nil)

      // 2. Stop playback and wait for decoder/reader threads to become idle.
      validHandle.setNextMedia(nil, startPosition: -1, flags: 0)
      validHandle.setState(MDK_STATE_STOPPED)
      _ = validHandle.waitFor(MDK_STATE_STOPPED, timeoutMs: 1500)

      // 3. Drain renderQueue and remove the Metal video output renderer via
      //    setVideoSurfaceSize(-1, -1). Never call setRenderAPI(nil): libmdk 0.40
      //    dereferences api->type without a NULL check and crashes with SIGSEGV.
      rQueue.sync {
        box?.activeDrawable = nil
        validHandle.setVideoSurfaceSize(width: -1, height: -1)
      }

      // 4. Destroy the mdkPlayerAPI handle once all render & control work has drained.
      var mutablePtr: UnsafeRawPointer? = validHandle.apiRaw
      lib.mdkPlayerAPI_delete(&mutablePtr)

      // 5. Release callbackBox and retained Metal/CALayer objects on the main queue
      //    strictly after mdkPlayerAPI_delete has joined all internal MDK threads.
      DispatchQueue.main.async {
        _ = box
      }
    }
  }

  // MARK: - Internal Event & Telemetry Handling

  private func applyAspectRatio(handle: MarcoMdkPlayerHandle, mode: MarcoAspectMode) {
    let value: Float
    switch mode {
    case .contain:
      value = Float.ulpOfOne // Keep aspect ratio inside viewport (FLT_EPSILON)
    case .cover:
      value = -Float.ulpOfOne // Keep aspect ratio covering viewport (-FLT_EPSILON)
    case .fill:
      value = 0.0 // Stretch to fill viewport
    }
    handle.setAspectRatio(value)
  }

  private func handlePrepared(positionMs: Int64) {
    stateLock.lock()
    let active = isActivePlayback && !isShuttingDown
    stateLock.unlock()
    guard active else { return }

    if positionMs < 0 {
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?("MDK Metal 引擎打开片源失败")
      }
      return
    }
    if let handle = activeHandle() {
      refreshTracksAndVideoInfo(handle: handle)
    }
    scheduleRenderFrame()
  }

  private func handlePlaybackStateChanged(_ newState: Int32) {
    let paused = (newState != MDK_STATE_PLAYING)
    stateLock.lock()
    let active = isActivePlayback && !isShuttingDown
    let changed = active && (lastPaused != paused)
    if active {
      lastPaused = paused
    }
    stateLock.unlock()
    if changed {
      playbackClock.updatePlaybackState(isPlaying: !paused)
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPausedChanged?(paused)
      }
    }
  }

  private func handleMediaStatusChanged(oldStatus: Int32, newStatus: Int32) {
    stateLock.lock()
    let active = isActivePlayback && !isShuttingDown
    stateLock.unlock()
    guard active else { return }

    let isLoaded = (newStatus & MDK_MEDIA_STATUS_LOADED) != 0 || (newStatus & MDK_MEDIA_STATUS_PREPARED) != 0
    if isLoaded {
      stateLock.lock()
      let shouldEmitLoaded = isActivePlayback && !didEmitLoadedForLoad
      if shouldEmitLoaded {
        didEmitLoadedForLoad = true
      }
      stateLock.unlock()

      if let handle = activeHandle() {
        refreshTracksAndVideoInfo(handle: handle)
      }
      if shouldEmitLoaded {
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onFileLoaded?()
        }
      }
    }

    let bufferingNow = ((newStatus & MDK_MEDIA_STATUS_BUFFERING) != 0 || (newStatus & MDK_MEDIA_STATUS_STALLED) != 0)
      && (newStatus & MDK_MEDIA_STATUS_BUFFERED) == 0
    stateLock.lock()
    let bufChanged = isActivePlayback && (lastBuffering != bufferingNow)
    if isActivePlayback {
      lastBuffering = bufferingNow
    }
    stateLock.unlock()
    if bufChanged {
      playbackClock.updatePlaybackState(isBuffering: bufferingNow)
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onBufferingChanged?(bufferingNow)
      }
    }

    if (newStatus & MDK_MEDIA_STATUS_END) != 0 && (oldStatus & MDK_MEDIA_STATUS_END) == 0 {
      stateLock.lock()
      let shouldEmitEnd = isActivePlayback && !currentIsLive && !didEmitEndedForLoad
      if shouldEmitEnd {
        didEmitEndedForLoad = true
      }
      stateLock.unlock()
      if shouldEmitEnd {
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onPlaybackEnded?()
        }
      }
    }

    if (newStatus & MDK_MEDIA_STATUS_INVALID) != 0 && (oldStatus & MDK_MEDIA_STATUS_INVALID) == 0 {
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?("MDK Metal 引擎无法解析当前媒体流")
      }
    }
  }

  private func handleMediaEvent(error: Int64, category: String, detail: String) {
    stateLock.lock()
    let active = isActivePlayback && !isShuttingDown
    let hasFirst = didEmitFirstFrameForLoad
    stateLock.unlock()
    guard active else { return }

    if category == "decoder.video" {
      if error < 0 && !hasFirst {
        let msg = detail.isEmpty ? "MDK Metal 视频解码器初始化失败" : "MDK Metal 解码失败：\(detail)"
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onPlaybackError?(msg)
        }
        return
      }
      if let handle = activeHandle() {
        refreshTracksAndVideoInfo(handle: handle)
      }
      return
    }
    if error < 0 && category.hasPrefix("reader") && category != "reader.buffering" && !hasFirst {
      let msg = detail.isEmpty ? "MDK Metal 播放流读取失败" : "MDK Metal 读取失败：\(detail)"
      DispatchQueue.main.async { [weak self] in
        self?.callbacks.onPlaybackError?(msg)
      }
    }
  }

  private func startTelemetryPollTimer() {
    let timer = DispatchSource.makeTimerSource(queue: controlQueue)
    timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
    timer.setEventHandler { [weak self] in
      self?.pollPlaybackTelemetry()
    }
    stateLock.lock()
    pollTimer = timer
    stateLock.unlock()
    timer.resume()
  }

  private func pollPlaybackTelemetry() {
    stateLock.lock()
    let active = isActivePlayback && !isShuttingDown
    stateLock.unlock()
    guard active, let handle = activeHandle() else { return }

    let posMs = handle.positionMs()
    if posMs >= 0 {
      playbackClock.updatePosition(Double(posMs) / 1000.0)
    }
    let bufMs = handle.bufferedMs()
    if bufMs >= 0 {
      let posSec = max(0.0, Double(posMs) / 1000.0)
      playbackClock.updateBufferedPosition(posSec + Double(bufMs) / 1000.0)
    }

    if let infoPtr = handle.mediaInfo() {
      // mdkMediaInfo offset 8: int64_t duration (ms)
      let durMs = infoPtr.load(fromByteOffset: 8, as: Int64.self)
      if durMs > 0 {
        let durSec = Double(durMs) / 1000.0
        stateLock.lock()
        let changed = isActivePlayback && abs(lastDurationSec - durSec) >= 0.25
        if changed {
          lastDurationSec = durSec
        }
        stateLock.unlock()
        if changed {
          playbackClock.updateDuration(durSec)
          DispatchQueue.main.async { [weak self] in
            self?.callbacks.onDurationChanged?(durSec)
          }
        }
      }
    }
  }

  private func refreshTracksAndVideoInfo(handle: MarcoMdkPlayerHandle) {
    guard let infoPtr = handle.mediaInfo() else { return }

    // Exact LP64 offsets in `struct mdkMediaInfo` (`mdk/c/MediaInfo.h`):
    // 8: duration(Int64), 48: audio*, 56: nb_audio(Int32),
    // 64: video*, 72: nb_video(Int32), 80: subtitle*, 88: nb_subtitle(Int32)
    let durMs = infoPtr.load(fromByteOffset: 8, as: Int64.self)
    if durMs > 0 {
      let durSec = Double(durMs) / 1000.0
      stateLock.lock()
      let durChanged = abs(lastDurationSec - durSec) >= 0.25
      if durChanged {
        lastDurationSec = durSec
      }
      stateLock.unlock()
      if durChanged {
        playbackClock.updateDuration(durSec)
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onDurationChanged?(durSec)
        }
      }
    }

    let nbVideo = infoPtr.load(fromByteOffset: 72, as: Int32.self)
    if nbVideo > 0,
       let videoStreams = infoPtr.load(fromByteOffset: 64, as: UnsafeRawPointer?.self),
       let getVideoParams = library.MDK_VideoStreamCodecParameters {
      let buf = UnsafeMutableRawPointer.allocate(byteCount: 512, alignment: 8)
      buf.initializeMemory(as: UInt8.self, repeating: 0, count: 512)
      defer { buf.deallocate() }
      getVideoParams(videoStreams, buf)
      // Exact LP64 offsets in `struct mdkVideoCodecParameters`:
      // 0: codec(char*), 48: frame_rate(Float), 64: width(Int32), 68: height(Int32),
      // 80: color_space(Int32), 84: dovi_profile(UInt8)
      let codecPtr = buf.load(fromByteOffset: 0, as: UnsafePointer<CChar>?.self)
      let frameRate = buf.load(fromByteOffset: 48, as: Float.self)
      let w = Int(max(0, buf.load(fromByteOffset: 64, as: Int32.self)))
      let h = Int(max(0, buf.load(fromByteOffset: 68, as: Int32.self)))
      let colorSpace = buf.load(fromByteOffset: 80, as: Int32.self)
      let doviProfile = buf.load(fromByteOffset: 84, as: UInt8.self)
      let formattedCodec = Self.formatCodecName(codecPtr.map { String(cString: $0) } ?? "")
      if frameRate > 1.0 && frameRate.isFinite {
        playbackClock.updateVideoFps(Double(frameRate))
      }
      let hdr: String
      if doviProfile > 0 {
        hdr = "Dolby Vision P\(doviProfile)"
      } else if colorSpace == MDK_COLOR_SPACE_BT2100_PQ {
        hdr = "HDR10"
      } else if colorSpace == MDK_COLOR_SPACE_BT2100_HLG {
        hdr = "HLG"
      } else {
        hdr = ""
      }
      if w > 0 && h > 0 {
        DispatchQueue.main.async { [weak self] in
          self?.callbacks.onVideoParamsChanged?(w, h, formattedCodec, hdr)
        }
      }
    }

    stateLock.lock()
    let activeAid = lastAudioId
    let activeSid = lastSubId
    stateLock.unlock()

    // Audio tracks (`sizeof(mdkAudioStreamInfo) == 40` on LP64)
    var audioList: [MarcoTrackInfo] = []
    let nbAudio = infoPtr.load(fromByteOffset: 56, as: Int32.self)
    if nbAudio > 0, let audioStreams = infoPtr.load(fromByteOffset: 48, as: UnsafeRawPointer?.self) {
      let count = min(Int(nbAudio), 64)
      for i in 0..<count {
        let streamPtr = audioStreams.advanced(by: i * 40)
        var codecName = ""
        if let getAudioParams = library.MDK_AudioStreamCodecParameters {
          let buf = UnsafeMutableRawPointer.allocate(byteCount: 512, alignment: 8)
          buf.initializeMemory(as: UInt8.self, repeating: 0, count: 512)
          getAudioParams(streamPtr, buf)
          let cPtr = buf.load(fromByteOffset: 0, as: UnsafePointer<CChar>?.self)
          codecName = cPtr.map { String(cString: $0) } ?? ""
          buf.deallocate()
        }
        let meta = readStreamMetadata(streamPtr, fn: library.MDK_AudioStreamMetadata)
        let idStr = String(i)
        audioList.append(
          MarcoTrackInfo(
            id: idStr,
            title: meta["title"] ?? "",
            language: meta["language"] ?? meta["lang"] ?? "",
            codec: codecName,
            isImage: false,
            isDefault: i == 0,
            isSelected: activeAid == idStr || (activeAid == "auto" && i == 0)
          )
        )
      }
    }

    // Subtitle tracks (`sizeof(mdkSubtitleStreamInfo) == 32` on LP64)
    var subList: [MarcoTrackInfo] = []
    let nbSub = infoPtr.load(fromByteOffset: 88, as: Int32.self)
    if nbSub > 0, let subStreams = infoPtr.load(fromByteOffset: 80, as: UnsafeRawPointer?.self) {
      let count = min(Int(nbSub), 128)
      for i in 0..<count {
        let streamPtr = subStreams.advanced(by: i * 32)
        var codecName = ""
        var isImage = false
        if let getSubParams = library.MDK_SubtitleStreamCodecParameters {
          let buf = UnsafeMutableRawPointer.allocate(byteCount: 256, alignment: 8)
          buf.initializeMemory(as: UInt8.self, repeating: 0, count: 256)
          getSubParams(streamPtr, buf)
          // mdkSubtitleCodecParameters: 0: codec*, 28: width(Int32), 32: height(Int32)
          let cPtr = buf.load(fromByteOffset: 0, as: UnsafePointer<CChar>?.self)
          let sw = buf.load(fromByteOffset: 28, as: Int32.self)
          let sh = buf.load(fromByteOffset: 32, as: Int32.self)
          codecName = cPtr.map { String(cString: $0) } ?? ""
          let lower = codecName.lowercased()
          isImage = (sw > 0 && sh > 0)
            || lower.contains("pgs")
            || lower.contains("dvdsub")
            || lower.contains("dvbsub")
          buf.deallocate()
        }
        let meta = readStreamMetadata(streamPtr, fn: library.MDK_SubtitleStreamMetadata)
        let idStr = String(i)
        subList.append(
          MarcoTrackInfo(
            id: idStr,
            title: meta["title"] ?? "",
            language: meta["language"] ?? meta["lang"] ?? "",
            codec: codecName,
            isImage: isImage,
            isDefault: i == 0,
            isSelected: activeSid == idStr || (activeSid == "auto" && i == 0)
          )
        )
      }
    }

    let finalAid = audioList.isEmpty ? "auto" : (activeAid == "auto" ? "0" : activeAid)
    let finalSid: String
    if activeSid == "no" || activeSid == "false" {
      finalSid = "no"
    } else if subList.isEmpty {
      finalSid = "auto"
    } else {
      finalSid = (activeSid == "auto") ? "0" : activeSid
    }

    DispatchQueue.main.async { [weak self] in
      self?.callbacks.onTracksChanged?(audioList, subList, finalAid, finalSid)
    }
  }

  private func readStreamMetadata(
    _ stream: UnsafeRawPointer,
    fn: MarcoMdkLibrary.StreamMetadataFn?
  ) -> [String: String] {
    guard let fn = fn else { return [:] }
    // `struct mdkStringMapEntry`: 0: key(char*), 8: value(char*), 16: priv(void*) = 24 bytes
    let entryBuf = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
    entryBuf.initializeMemory(as: UInt8.self, repeating: 0, count: 24)
    defer { entryBuf.deallocate() }
    var out: [String: String] = [:]
    var guardCount = 0
    while fn(stream, entryBuf), guardCount < 64 {
      guardCount += 1
      let kPtr = entryBuf.load(fromByteOffset: 0, as: UnsafePointer<CChar>?.self)
      let vPtr = entryBuf.load(fromByteOffset: 8, as: UnsafePointer<CChar>?.self)
      if let k = kPtr, let v = vPtr {
        out[String(cString: k).lowercased()] = String(cString: v)
      }
    }
    return out
  }

  private static func formatCodecName(_ raw: String) -> String {
    let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return "" }
    if lower.contains("hevc") || lower.contains("h265") || lower.contains("h.265") { return "HEVC" }
    if lower.contains("h264") || lower.contains("h.264") || lower.contains("avc") { return "H.264" }
    if lower.contains("av1") || lower.contains("av01") { return "AV1" }
    if lower.contains("vp9") { return "VP9" }
    if lower.contains("prores") { return "ProRes" }
    return raw.uppercased()
  }
}
