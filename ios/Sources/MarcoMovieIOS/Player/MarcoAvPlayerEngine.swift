// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Native AVPlayer Low-Power Cinema Engine
// Supports iOS 14.0–26.0, PiP, AirPlay 2, Lock Screen / Dynamic Island Now Playing,
// EDR/HDR telemetry, thermal monitoring, dialogue enhancement, and AVPlayerItemLegibleOutput.

import AVFoundation
import AVKit
import AudioToolbox
import CoreMedia
import Foundation
import MarcoIOSCore
import MediaPlayer
import MediaToolbox
import os
import UIKit

// MARK: - Shared Video Aspect Mode & Track Models

/// Unified video aspect ratio scaling mode shared across AVPlayer and libmpv engines.
public enum MarcoVideoAspectMode: String, CaseIterable, Hashable, Sendable {
    case fit = "contain"
    case fill = "cover"
    case stretch = "fill"

    public var displayTitle: String {
        switch self {
        case .fit: return "适应屏幕"
        case .fill: return "铺满裁切"
        case .stretch: return "拉伸填充"
        }
    }

    public var symbolName: String {
        switch self {
        case .fit: return "rectangle.arrowtriangle.2.inward"
        case .fill: return "rectangle.arrowtriangle.2.outward"
        case .stretch: return "arrow.up.left.and.arrow.down.right"
        }
    }

    public var avVideoGravity: AVLayerVideoGravity {
        switch self {
        case .fit: return .resizeAspect
        case .fill: return .resizeAspectFill
        case .stretch: return .resize
        }
    }

    public static func fromPreference(_ raw: String?) -> MarcoVideoAspectMode {
        let normalized = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "cover", "fill_crop", "resizeaspectfill":
            return .fill
        case "fill", "stretch", "resize":
            return .stretch
        default:
            return .fit
        }
    }
}

/// Unified audio/subtitle track descriptor shared by AVPlayer and libmpv.
public struct MarcoMediaTrack: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let language: String
    public let isSelected: Bool
    public let isBitmapSubtitle: Bool
    public let codec: String
    public let isExternal: Bool
    public let externalFilename: String

    public init(
        id: String,
        title: String,
        language: String = "",
        isSelected: Bool = false,
        isBitmapSubtitle: Bool = false,
        codec: String = "",
        isExternal: Bool = false,
        externalFilename: String = ""
    ) {
        self.id = id
        self.title = title
        self.language = language
        self.isSelected = isSelected
        self.isBitmapSubtitle = isBitmapSubtitle
        self.codec = codec
        self.isExternal = isExternal
        self.externalFilename = externalFilename
    }

    public var displayLabel: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLang = language.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty && !trimmedLang.isEmpty && !trimmedTitle.lowercased().contains(trimmedLang.lowercased()) {
            return "\(trimmedTitle) (\(trimmedLang))"
        }
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        if !trimmedLang.isEmpty {
            return trimmedLang
        }
        return "轨道 #\(id)"
    }
}

// MARK: - AVPlayer State & Telemetry Snapshots

public struct MarcoAvPlayerState: Equatable, Sendable {
    public var isPlaying: Bool
    public var isBuffering: Bool
    public var isReady: Bool
    public var positionMs: Int64
    public var durationMs: Int64
    public var bufferedMs: Int64
    public var rate: Float
    public var volume: Float
    public var videoSize: CGSize
    public var isHdr: Bool
    public var isPipSupported: Bool
    public var isPipPossible: Bool
    public var isPipActive: Bool
    public var isAirPlayActive: Bool
    public var airPlayDeviceName: String
    public var thermalState: ProcessInfo.ThermalState
    public var potentialEdrHeadroom: Double
    public var vocalLoudness: VocalLoudnessPreset
    public var trackSpec: MediaTrackSpec

    public init(
        isPlaying: Bool = false,
        isBuffering: Bool = false,
        isReady: Bool = false,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        bufferedMs: Int64 = 0,
        rate: Float = 1.0,
        volume: Float = 1.0,
        videoSize: CGSize = .zero,
        isHdr: Bool = false,
        isPipSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported(),
        isPipPossible: Bool = false,
        isPipActive: Bool = false,
        isAirPlayActive: Bool = false,
        airPlayDeviceName: String = "",
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
        potentialEdrHeadroom: Double = 1.0,
        vocalLoudness: VocalLoudnessPreset = .off,
        trackSpec: MediaTrackSpec = MediaTrackSpec()
    ) {
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.isReady = isReady
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.bufferedMs = bufferedMs
        self.rate = rate
        self.volume = volume
        self.videoSize = videoSize
        self.isHdr = isHdr
        self.isPipSupported = isPipSupported
        self.isPipPossible = isPipPossible
        self.isPipActive = isPipActive
        self.isAirPlayActive = isAirPlayActive
        self.airPlayDeviceName = airPlayDeviceName
        self.thermalState = thermalState
        self.potentialEdrHeadroom = potentialEdrHeadroom
        self.vocalLoudness = vocalLoudness
        self.trackSpec = trackSpec
    }
}

public struct MarcoAvTelemetrySnapshot: Equatable, Sendable {
    public let thermalState: String
    public let thermalStateCode: Int
    public let physicalMemoryBytes: Int64
    public let processorCount: Int
    public let machineIdentifier: String
    public let supportsHdrDisplay: Bool
    public let potentialEdrHeadroom: Double
    public let isLowPowerMode: Bool
    public let isPipSupported: Bool
    public let isPipPossible: Bool
    public let isPipActive: Bool
    public let systemVolume: Double
    public let isAirPlayActive: Bool
    public let airPlayDeviceName: String
}

// MARK: - Delegate Protocol

public protocol MarcoAvPlayerEngineDelegate: AnyObject {
    func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onPositionUpdate positionMs: Int64,
        durationMs: Int64,
        bufferedMs: Int64
    )
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onBufferingChanged isBuffering: Bool)
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onPlaybackStateChanged state: MarcoAvPlayerState)
    func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onTracksUpdated audioTracks: [MarcoMediaTrack],
        subtitleTracks: [MarcoMediaTrack]
    )
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onSubtitleCue lines: [String], hasNativeSamples: Bool)
    func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onPipStateChanged isActive: Bool,
        isPossible: Bool,
        phase: String,
        error: String?
    )
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onAirPlayChanged isActive: Bool, deviceName: String)
    func avPlayerEngineDidComplete(_ engine: MarcoAvPlayerEngine)
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onFallbackToMpv positionMs: Int64, reason: String)

    // Optional remote / system hooks with default no-op implementations.
    func avPlayerEngineDidRequestNextTrack(_ engine: MarcoAvPlayerEngine)
    func avPlayerEngineDidRequestPreviousTrack(_ engine: MarcoAvPlayerEngine)
    func avPlayerEngineDidRequestPipRestoreForeground(_ engine: MarcoAvPlayerEngine)
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onThermalStateChanged state: ProcessInfo.ThermalState)
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onSystemVolumeChanged volume: Float)
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onTrackSpecUpdated spec: MediaTrackSpec)
    func avPlayerEngineDidBecomeReady(_ engine: MarcoAvPlayerEngine)
    func avPlayerEngineDidRenderFirstFrame(_ engine: MarcoAvPlayerEngine)
}

public extension MarcoAvPlayerEngineDelegate {
    func avPlayerEngineDidRequestNextTrack(_ engine: MarcoAvPlayerEngine) {}
    func avPlayerEngineDidRequestPreviousTrack(_ engine: MarcoAvPlayerEngine) {}
    func avPlayerEngineDidRequestPipRestoreForeground(_ engine: MarcoAvPlayerEngine) {}
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onThermalStateChanged state: ProcessInfo.ThermalState) {}
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onSystemVolumeChanged volume: Float) {}
    func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onTrackSpecUpdated spec: MediaTrackSpec) {}
    func avPlayerEngineDidBecomeReady(_ engine: MarcoAvPlayerEngine) {}
    func avPlayerEngineDidRenderFirstFrame(_ engine: MarcoAvPlayerEngine) {}
}

// MARK: - AVPlayerLayer Host View

/// Pure UIKit view hosting `AVPlayerLayer` with Core Animation implicit resize actions disabled
/// so device rotations and iPad Split View transitions stay locked to 120fps without elastic jitter.
public final class MarcoAvPlayerLayerView: UIView {
    public let playerLayer = AVPlayerLayer()

    public var videoGravity: AVLayerVideoGravity {
        get { playerLayer.videoGravity }
        set {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.videoGravity = newValue
            CATransaction.commit()
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        playerLayer.videoGravity = .resizeAspect
        playerLayer.needsDisplayOnBoundsChange = true
        if #available(iOS 17.0, *) {
            playerLayer.wantsExtendedDynamicRangeContent = true
        }
        layer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setAspectMode(_ mode: MarcoVideoAspectMode) {
        videoGravity = mode.avVideoGravity
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Native AVPlayer Engine

public final class MarcoAvPlayerEngine: NSObject,
    AVPictureInPictureControllerDelegate,
    AVPlayerItemLegibleOutputPushDelegate
{
    public weak var delegate: MarcoAvPlayerEngineDelegate?
    public private(set) var state = MarcoAvPlayerState()
    public var hasRenderedFirstFrameForDisplay: Bool { hasRenderedFirstFrame }

    private enum LegibleTrackFormatKind {
        case text
        case bitmap
        case unknown
    }

    private var queuePlayer: AVQueuePlayer?
    private weak var visiblePlayerLayer: AVPlayerLayer?
    private var pipSourceLayer: AVPlayerLayer?
    private var pipController: AVPictureInPictureController?
    private var legibleOutput: AVPlayerItemLegibleOutput?
    private weak var legibleOutputItem: AVPlayerItem?

    private var hiddenAirPlayPicker: AVRoutePickerView?
    private var hiddenVolumeView: MPVolumeView?

    private var audioSessionConfigured = false
    private var audioSessionActive = false
    private var lastAudioSessionCategory: AVAudioSession.Category?
    private var lastAudioSessionMode: AVAudioSession.Mode?
    private var autoPipEnabled = true
    private var pipStarting = false
    private var cancelPendingPipStart = false
    private var isAppForegroundActive = true

    private var currentSessionId = 0
    private var currentUrlString = ""
    private var isLiveStream = false
    private var pendingStartPositionMs: Int64 = 0
    private var fallbackEmittedForCurrentItem = false
    private var steadyStateForwardBufferDuration: TimeInterval = 20.0
    private var hasPromotedSteadyStateForwardBuffer = false
    private var hasRenderedFirstFrame = false
    private var startupBaselinePositionMs: Int64?
    private var fatalErrorLogCount = 0
    private var lastProcessedErrorLogEventCount = 0
    private var firstFrameWatchdogWorkItem: DispatchWorkItem?
    private var requestedRate: Float = 1.0
    private var requestedVolume: Float = 1.0
    private var requestedMuted: Bool = false
    private var vocalLoudnessPreset: VocalLoudnessPreset = .off
    private var activeVocalTapProcessors: [MarcoVocalTapProcessor] = []
    private weak var activeAudioMixItem: AVPlayerItem?

    private static let fatalErrorLogStatusCodes: Set<Int> = [
        403, 404, 410, 500, 502, 503, 504,
        -12660, -12938, -12642, -12889,
        -1200, -1201, -1202, -1203, -1204, -1205, -1206,
        -1005, -1001, -1003, -1004,
    ]
    private static let immediateErrorLogStatusCodes: Set<Int> = [
        403, 404, 502,
        -1200, -1201, -1202, -1203, -1204, -1205, -1206,
    ]

    public static func isTlsOrForbiddenErrorCode(_ code: Int) -> Bool {
        code == 403 || (-1206 ... -1200).contains(code)
    }

    private static func formatItemFailureReason(_ error: Error?, fallback: String) -> String {
        guard let error = error else { return fallback }
        let nsErr = error as NSError
        var codes: [Int] = [nsErr.code]
        var cursor: NSError? = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError
        var depth = 0
        while let underlying = cursor, depth < 4 {
            if !codes.contains(underlying.code) {
                codes.append(underlying.code)
            }
            cursor = underlying.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        let codeSummary = codes.map { "code=\($0)" }.joined(separator: ",")
        let base = nsErr.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = base.isEmpty ? fallback : base
        return "\(label) (\(codeSummary))"
    }

    private var nowPlayingTitle = ""
    private var nowPlayingSubtitle = ""
    private var nowPlayingPosterImage: UIImage?
    private var remoteCommandsRegistered = false
    private var remoteCommandTokens: [(MPRemoteCommand, Any)] = []
    private var lastNowPlayingPushTime: CFTimeInterval = 0

    private var lastLegibleLines: [String] = []
    private var lastLegibleHasNativeSamples = false
    private var selectedLegibleStaticFormat: LegibleTrackFormatKind = .unknown
    private var legibleTrackConfirmedText = false
    private var legibleTrackConfirmedNonText = false
    private var suppressNativeSubtitleRenderingRequested = false
    private var allowNativeNonTextSubtitleRendering = true
    private var pendingSubtitleSelectionId: String?

    private var lastProgressPositionMs: Int64 = -1
    private var lastProgressBufferedMs: Int64 = -1
    private var lastProgressPlaying = false
    private var volumeConfirmWorkItem: DispatchWorkItem?

    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var likelyToKeepUpObservation: NSKeyValueObservation?
    private var bufferEmptyObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var timeControlStatusObservation: NSKeyValueObservation?
    private var externalPlaybackObservation: NSKeyValueObservation?
    private var pipPossibleObservation: NSKeyValueObservation?
    private var systemVolumeObservation: NSKeyValueObservation?
    private var itemNotificationTokens: [NSObjectProtocol] = []
    private var globalNotificationTokens: [NSObjectProtocol] = []

    private var isPipActiveOrStarting: Bool {
        pipStarting || (pipController?.isPictureInPictureActive == true)
    }

    public override init() {
        super.init()
        state.potentialEdrHeadroom = Self.potentialEdrHeadroom()
        state.thermalState = ProcessInfo.processInfo.thermalState
        installGlobalObservers()
    }

    deinit {
        cancelFirstFrameWatchdog()
        cleanupPlaybackObservers()
        unregisterRemoteCommands()
        clearNowPlayingInfo()
        volumeConfirmWorkItem?.cancel()
        volumeConfirmWorkItem = nil
        systemVolumeObservation?.invalidate()
        systemVolumeObservation = nil
        detachHiddenVolumeView()
        for token in globalNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        globalNotificationTokens.removeAll()
    }

    // MARK: - Static System Telemetry & Engine Precheck Helpers

    public static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    public static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        if let win = activeScene?.windows.first(where: { $0.isKeyWindow }) {
            return win
        }
        if let anyKey = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
            return anyKey
        }
        return activeScene?.windows.first ?? scenes.flatMap({ $0.windows }).first
    }

    public static func potentialEdrHeadroom() -> Double {
        let screen = activeWindowScene()?.screen ?? UIScreen.main
        if #available(iOS 16.0, *) {
            return Double(screen.potentialEDRHeadroom)
        }
        return screen.traitCollection.displayGamut == .P3 ? 1.25 : 1.0
    }

    /// Returns the display's LIVE current EDR headroom (`UIScreen.currentEDRHeadroom`, iOS 16+),
    /// which dynamically reflects screen brightness and EDR ramp-up so Metal BT.2390 tone-mapping
    /// never hard-clips highlights above the real instantaneous headroom.
    public static func currentEdrHeadroom(for screen: UIScreen? = nil) -> Double {
        let targetScreen = screen ?? activeWindowScene()?.screen ?? UIScreen.main
        if #available(iOS 16.0, *) {
            let live = Double(targetScreen.currentEDRHeadroom)
            if live.isFinite && live >= 1.0 {
                return live
            }
            let potential = Double(targetScreen.potentialEDRHeadroom)
            return (potential.isFinite && potential >= 1.0) ? potential : 1.0
        }
        return 1.0
    }

    public static func thermalStateString(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    public static func thermalStateCode(_ state: ProcessInfo.ThermalState) -> Int {
        switch state {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        @unknown default: return 0
        }
    }

    public static func machineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let chars = mirror.children.compactMap { elem -> Character? in
            guard let value = elem.value as? Int8, value != 0 else { return nil }
            return Character(UnicodeScalar(UInt8(value)))
        }
        return String(chars)
    }

    /// Static precheck identifying containers/protocols where libmpv should be preferred over AVPlayer.
    public static func shouldPreferMpvForURL(_ urlString: String) -> (preferMpv: Bool, reason: String?) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return (false, nil) }
        if trimmed.hasPrefix("rtmp://") || trimmed.hasPrefix("rtsp://") || trimmed.hasPrefix("mms://") {
            return (true, "实时流协议需由 libmpv 解码")
        }
        let noFragment = trimmed.components(separatedBy: "#").first ?? trimmed
        let pathOnly = noFragment.components(separatedBy: "?").first ?? noFragment
        let mpvPreferredExts = [".mkv", ".flv", ".avi", ".rmvb", ".rm", ".wmv", ".webm", ".ogv", ".vob", ".iso"]
        for ext in mpvPreferredExts where pathOnly.hasSuffix(ext) {
            return (true, "容器格式 \(ext.uppercased()) 推荐由 libmpv 播放")
        }
        return (false, nil)
    }

    // MARK: - Layer Binding & PiP Lifecycle

    public func attach(to layerView: MarcoAvPlayerLayerView) {
        let layer = layerView.playerLayer
        performOnMain { [weak self] in
            guard let self = self else { return }
            let previousVisible = self.visiblePlayerLayer
            self.visiblePlayerLayer = layer
            let player = self.ensurePlayer()

            // Attach the destination layer before detaching the previous layer inside a
            // non-animated CATransaction so mini-player <-> fullscreen transitions happen
            // with zero playback interruption and zero pause.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if #available(iOS 17.0, *) {
                layer.wantsExtendedDynamicRangeContent = true
            }
            if layer.player !== player {
                layer.player = player
            }
            if let previous = previousVisible, previous !== layer {
                let protectForPip = self.isPipActiveOrStarting && self.pipSourceLayer === previous
                if !protectForPip && previous.player === player {
                    previous.player = nil
                }
            }
            CATransaction.commit()

            if self.isPipActiveOrStarting {
                self.emitPipState()
                return
            }
            if self.pipSourceLayer !== layer || self.pipController == nil {
                if let oldSource = self.pipSourceLayer, oldSource !== layer {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if oldSource.player === player {
                        oldSource.player = nil
                    }
                    CATransaction.commit()
                }
                self.configurePictureInPicture(for: layer)
            } else {
                self.emitPipState()
            }
        }
    }

    public func detach(from layerView: MarcoAvPlayerLayerView) {
        let layer = layerView.playerLayer
        performOnMain { [weak self] in
            guard let self = self else { return }
            if self.visiblePlayerLayer === layer {
                self.visiblePlayerLayer = nil
            }
            let isProtectedPipSource = self.isPipActiveOrStarting && self.pipSourceLayer === layer
            if isProtectedPipSource {
                // Strongly retain pipSourceLayer & pipController across rotations and Split View rebuilds.
                return
            }
            if self.visiblePlayerLayer !== layer {
                layer.player = nil
            }
            if self.pipSourceLayer === layer {
                self.teardownPictureInPicture(detachSourceLayer: false)
                if let currentVisible = self.visiblePlayerLayer {
                    self.configurePictureInPicture(for: currentVisible)
                } else {
                    self.emitPipState()
                }
            }
        }
    }

    // MARK: - Public Playback Controls

    public func open(
        url: URL,
        headers: [String: String] = [:],
        startPositionMs: Int64 = 0,
        isLive: Bool = false,
        title: String = "",
        subtitle: String = "",
        posterImage: UIImage? = nil,
        autoPlay: Bool = true,
        preferredForwardBufferDuration: TimeInterval = 24.0
    ) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            let scheme = (url.scheme ?? "").lowercased()
            guard scheme == "http" || scheme == "https" || scheme == "file" else {
                self.triggerFallbackToMpv(reason: "AVPlayer 不支持协议：\(scheme)")
                return
            }

            self.isLiveStream = isLive
            self.nowPlayingTitle = title
            self.nowPlayingSubtitle = subtitle
            self.nowPlayingPosterImage = posterImage

            self.configureAudioSession()
            self.registerRemoteCommandsIfNeeded()

            self.currentSessionId += 1
            let sessionId = self.currentSessionId
            self.currentUrlString = url.absoluteString
            self.pendingStartPositionMs = max(0, startPositionMs)
            self.fallbackEmittedForCurrentItem = false
            self.steadyStateForwardBufferDuration = isLive
                ? min(max(2.0, preferredForwardBufferDuration), 4.0)
                : min(max(16.0, preferredForwardBufferDuration), 24.0)
            self.hasPromotedSteadyStateForwardBuffer = false
            self.hasRenderedFirstFrame = false
            self.startupBaselinePositionMs = isLive ? nil : max(0, startPositionMs)
            self.fatalErrorLogCount = 0
            self.lastProcessedErrorLogEventCount = 0
            self.lastProgressPositionMs = -1
            self.lastProgressBufferedMs = -1
            self.lastProgressPlaying = false

            self.cancelFirstFrameWatchdog()
            self.cleanupItemObservers()

            var assetOptions: [String: Any] = [
                AVURLAssetAllowsCellularAccessKey: true,
                AVURLAssetAllowsExpensiveNetworkAccessKey: true,
                AVURLAssetAllowsConstrainedNetworkAccessKey: true,
            ]
            var sanitizedHeaders: [String: String] = [:]
            for (k, v) in headers {
                let ck = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let cv = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !ck.isEmpty && !cv.isEmpty {
                    sanitizedHeaders[ck] = cv
                }
            }
            if !sanitizedHeaders.isEmpty {
                assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = sanitizedHeaders
            }

            let asset = AVURLAsset(url: url, options: assetOptions)
            let item = AVPlayerItem(asset: asset)
            // Fast-start initial buffer (2.0s); promoted to steadyStateForwardBufferDuration on first frame.
            item.preferredForwardBufferDuration = 2.0
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = !isLive

            self.selectedLegibleStaticFormat = .unknown
            self.legibleTrackConfirmedText = false
            self.legibleTrackConfirmedNonText = false
            self.lastLegibleLines = []
            self.lastLegibleHasNativeSamples = false
            self.pendingSubtitleSelectionId = nil

            let output = AVPlayerItemLegibleOutput()
            output.setDelegate(self, queue: .main)
            item.add(output)
            self.legibleOutput = output
            self.legibleOutputItem = item
            self.applyEffectiveLegibleSuppression()

            let player = self.ensurePlayer()
            player.volume = self.effectivePlayerVolume()
            player.isMuted = self.requestedMuted
            if let layer = self.visiblePlayerLayer {
                if #available(iOS 17.0, *) {
                    layer.wantsExtendedDynamicRangeContent = true
                }
                if layer.player !== player {
                    layer.player = player
                }
                if self.pipController == nil || (self.pipSourceLayer !== layer && !self.isPipActiveOrStarting) {
                    self.configurePictureInPicture(for: layer)
                }
            }

            self.state.isReady = false
            self.state.isBuffering = true
            self.state.positionMs = max(0, startPositionMs)
            self.state.durationMs = 0
            self.state.bufferedMs = 0
            self.state.videoSize = .zero
            self.state.isHdr = false
            self.state.trackSpec = MediaTrackSpec()
            self.delegate?.avPlayerEngine(self, onBufferingChanged: true)

            self.observePlayerItem(item, sessionId: sessionId)
            player.replaceCurrentItem(with: item)

            if autoPlay {
                player.play()
                if self.requestedRate != 1.0 && !isLive {
                    player.rate = self.requestedRate
                }
                self.armFirstFrameWatchdog(for: sessionId)
            } else {
                player.pause()
            }

            self.pushNowPlayingInfo(force: true)
            self.emitPlaybackState()
        }
    }

    public func updateNowPlayingMetadata(
        title: String,
        subtitle: String = "",
        posterImage: UIImage? = nil,
        isLive: Bool? = nil
    ) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.nowPlayingTitle = title
            self.nowPlayingSubtitle = subtitle
            if let posterImage = posterImage {
                self.nowPlayingPosterImage = posterImage
            }
            if let isLive = isLive {
                self.isLiveStream = isLive
            }
            self.pushNowPlayingInfo(force: true)
        }
    }

    public func play() {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.configureAudioSession()
            let player = self.ensurePlayer()
            player.play()
            if self.requestedRate != 1.0 && !self.isLiveStream {
                player.rate = self.requestedRate
            }
            self.pushNowPlayingInfo(force: true)
        }
    }

    public func pause() {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.cancelFirstFrameWatchdog()
            self.queuePlayer?.pause()
            self.pushNowPlayingInfo(force: true)
        }
    }

    public func togglePlayPause() {
        performOnMain { [weak self] in
            guard let self = self else { return }
            if self.state.isPlaying {
                self.pause()
            } else {
                self.play()
            }
        }
    }

    public func seek(toMs positionMs: Int64, completion: ((Bool) -> Void)? = nil) {
        performOnMain { [weak self] in
            guard let self = self, let player = self.queuePlayer else {
                completion?(false)
                return
            }
            let clampedMs = max(0, positionMs)
            let seekSession = self.currentSessionId
            self.clearLegibleSubtitleState(forceEmit: true)
            let target = CMTime(value: CMTimeValue(clampedMs), timescale: 1000)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                DispatchQueue.main.async {
                    guard let self = self, self.currentSessionId == seekSession else {
                        completion?(false)
                        return
                    }
                    if finished {
                        self.state.positionMs = self.currentPositionMs()
                        self.pushNowPlayingInfo(force: true)
                        self.delegate?.avPlayerEngine(
                            self,
                            onPositionUpdate: self.state.positionMs,
                            durationMs: self.currentDurationMs(),
                            bufferedMs: self.currentBufferedMs()
                        )
                    }
                    completion?(finished)
                }
            }
        }
    }

    public func setRate(_ rate: Float) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            let clamped = max(0.25, min(rate, 4.0))
            self.requestedRate = clamped
            self.state.rate = clamped
            if let player = self.queuePlayer, !self.isLiveStream,
               player.timeControlStatus == .playing || player.rate > 0
            {
                player.rate = clamped
            }
            self.pushNowPlayingInfo(force: true)
            self.emitPlaybackState()
        }
    }

    public func setVolume(_ volume: Float) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            let clamped = max(0.0, min(volume, 1.0))
            self.requestedVolume = clamped
            self.state.volume = clamped
            self.queuePlayer?.volume = self.effectivePlayerVolume()
            self.emitPlaybackState()
        }
    }

    public var isMuted: Bool {
        get {
            queuePlayer?.isMuted ?? requestedMuted
        }
        set {
            requestedMuted = newValue
            performOnMain { [weak self] in
                guard let self = self else { return }
                self.requestedMuted = newValue
                self.queuePlayer?.isMuted = newValue
            }
        }
    }

    public func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        performOnMain { [weak self] in
            guard let layer = self?.visiblePlayerLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.videoGravity = gravity
            CATransaction.commit()
        }
    }

    public func setAspectMode(_ mode: MarcoVideoAspectMode) {
        setVideoGravity(mode.avVideoGravity)
    }

    /// Configures dialogue/vocal loudness enhancement for AVPlayer across `.light`, `.standard`, and `.cinemaVocal`.
    /// Tunes `AVAudioSession` mode (`.moviePlayback` / `.default` / `.spokenAudio`) and attaches a real-time
    /// `MTAudioProcessingTap` (high-pass filter, vocal presence EQ, dynamic range compressor, and soft limiter)
    /// via `AVMutableAudioMix` with smooth mid-playback preset transitions.
    public func setVocalLoudness(_ preset: VocalLoudnessPreset) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.vocalLoudnessPreset = preset
            self.state.vocalLoudness = preset
            if Self.audioSessionMode(for: preset) != self.lastAudioSessionMode {
                self.audioSessionConfigured = false
            }
            self.configureAudioSession()
            self.queuePlayer?.volume = self.effectivePlayerVolume()
            if let item = self.queuePlayer?.currentItem {
                self.applyAudioDialogueMixIfSupported(to: item)
            }
            self.emitPlaybackState()
        }
    }

    public func selectAudioTrack(_ trackId: String?) {
        performOnMain { [weak self] in
            self?.selectMediaTrack(characteristic: .audible, trackId: trackId)
        }
    }

    public func selectSubtitleTrack(_ trackId: String?) {
        performOnMain { [weak self] in
            self?.selectMediaTrack(characteristic: .legible, trackId: trackId)
        }
    }

    public func currentAudioTracks() -> [MarcoMediaTrack] {
        readMediaSelectionTracks(characteristic: .audible)
    }

    public func currentSubtitleTracks() -> [MarcoMediaTrack] {
        readMediaSelectionTracks(characteristic: .legible)
    }

    /// Suppresses native Apple caption rendering on `AVPlayerItemLegibleOutput` so custom UIKit
    /// subtitle overlays never double-render over native text tracks.
    /// - Parameters:
    ///   - suppress: Whether to suppress native inline subtitle rendering.
    ///   - allowNonText: When `true` (default), bitmap/PGS/graphical subtitle tracks remain rendered
    ///     natively by AVPlayer while extractable text tracks are suppressed. Native rendering is
    ///     always restored automatically inside Picture-in-Picture.
    public func setSuppressNativeSubtitleRendering(_ suppress: Bool, allowNonText: Bool = true) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.suppressNativeSubtitleRenderingRequested = suppress
            self.allowNativeNonTextSubtitleRendering = allowNonText
            self.applyEffectiveLegibleSuppression()
        }
    }

    // MARK: - Picture-in-Picture

    @discardableResult
    public func startPictureInPicture() -> Bool {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            emitPipState()
            return false
        }
        guard configureAudioSession(forceActivate: true) else {
            delegate?.avPlayerEngine(
                self,
                onPipStateChanged: false,
                isPossible: pipController?.isPictureInPicturePossible ?? false,
                phase: "failed",
                error: "音频会话激活失败，暂无法开启画中画"
            )
            return false
        }
        if let visible = visiblePlayerLayer,
           pipController == nil || (pipSourceLayer !== visible && !isPipActiveOrStarting)
        {
            configurePictureInPicture(for: visible)
        }
        guard let pip = pipController else {
            emitPipState()
            return false
        }
        if pip.isPictureInPictureActive {
            pipStarting = false
            emitPipState(phase: "didStart")
            return true
        }
        if pipStarting {
            return true
        }
        guard pip.isPictureInPicturePossible else {
            delegate?.avPlayerEngine(
                self,
                onPipStateChanged: false,
                isPossible: false,
                phase: "notReady",
                error: "视频画面准备完成后即可开启画中画"
            )
            return false
        }
        cancelPendingPipStart = false
        pipStarting = true
        pip.startPictureInPicture()
        return true
    }

    public func stopPictureInPicture() {
        performOnMain { [weak self] in
            guard let self = self else { return }
            if let pip = self.pipController, pip.isPictureInPictureActive {
                self.cancelPendingPipStart = false
                pip.stopPictureInPicture()
            } else if self.pipStarting {
                self.cancelPendingPipStart = true
            }
        }
    }

    public func setAutoPictureInPictureEnabled(_ enabled: Bool) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            self.autoPipEnabled = enabled
            if #available(iOS 14.2, *) {
                self.pipController?.canStartPictureInPictureAutomaticallyFromInline = enabled
            }
        }
    }

    // MARK: - AirPlay 2

    /// Creates a styled native `AVRoutePickerView` suitable for direct placement in the cinema HUD.
    public func makeAirPlayRoutePickerView(
        tintColor: UIColor = .white,
        activeTintColor: UIColor = MarcoColors.accentTint
    ) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 36, height: 36))
        picker.prioritizesVideoDevices = true
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    /// Programmatically opens the native iOS AirPlay 2 route picker sheet.
    public func presentAirPlayPicker(from hostView: UIView? = nil) {
        performOnMain { [weak self] in
            guard let self = self else { return }
            guard let container = hostView ?? Self.activeKeyWindow()?.rootViewController?.view else { return }
            let bounds = container.bounds
            let anchorFrame = CGRect(
                x: max(8.0, bounds.midX - 22.0),
                y: max(8.0, bounds.midY - 22.0),
                width: 44.0,
                height: 44.0
            )
            let picker = self.hiddenAirPlayPicker ?? AVRoutePickerView(frame: anchorFrame)
            self.hiddenAirPlayPicker = picker
            picker.frame = anchorFrame
            picker.prioritizesVideoDevices = true
            picker.alpha = 0.001
            picker.isUserInteractionEnabled = false
            if picker.superview !== container {
                picker.removeFromSuperview()
                container.addSubview(picker)
            }
            for sub in picker.subviews {
                if let btn = sub as? UIButton {
                    btn.sendActions(for: .touchUpInside)
                    return
                }
            }
        }
    }

    // MARK: - System Volume (MPVolumeView + AVAudioSession, with Apple Silicon Mac fallback)

    private static var isRunningOnMac: Bool {
        let info = ProcessInfo.processInfo
        return info.isiOSAppOnMac || info.isMacCatalystApp
    }

    public func currentSystemVolume() -> Float {
        if Self.isRunningOnMac {
            return max(0.0, min(requestedVolume, 1.0))
        }
        return max(0.0, min(AVAudioSession.sharedInstance().outputVolume, 1.0))
    }

    @discardableResult
    public func setSystemVolume(_ volume: Float) -> Float {
        let clamped = max(0.0, min(volume, 1.0))
        if Self.isRunningOnMac {
            setVolume(clamped)
            delegate?.avPlayerEngine(self, onSystemVolumeChanged: clamped)
            return clamped
        }
        let sessionReady = (audioSessionConfigured && audioSessionActive)
            ? true
            : configureAudioSession(forceActivate: true)
        guard sessionReady, let slider = ensureHiddenVolumeSlider() else {
            setVolume(clamped)
            delegate?.avPlayerEngine(self, onSystemVolumeChanged: clamped)
            return clamped
        }
        let before = currentSystemVolume()
        slider.setValue(clamped, animated: false)
        slider.sendActions(for: [.valueChanged, .touchUpInside])
        let observed = currentSystemVolume()
        let confirmedNow = abs(observed - before) > 0.001 || abs(observed - clamped) <= 0.02
        let reported = confirmedNow ? observed : clamped

        volumeConfirmWorkItem?.cancel()
        let confirmWork = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.delegate?.avPlayerEngine(self, onSystemVolumeChanged: self.currentSystemVolume())
        }
        volumeConfirmWorkItem = confirmWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: confirmWork)
        return reported
    }

    // MARK: - Telemetry & Stop

    public func telemetrySnapshot() -> MarcoAvTelemetrySnapshot {
        let info = ProcessInfo.processInfo
        let routeName = activeAirPlayRouteName()
        let airPlayActive = (queuePlayer?.isExternalPlaybackActive ?? false) || routeName != nil
        let headroom = Self.potentialEdrHeadroom()
        return MarcoAvTelemetrySnapshot(
            thermalState: Self.thermalStateString(info.thermalState),
            thermalStateCode: Self.thermalStateCode(info.thermalState),
            physicalMemoryBytes: Int64(info.physicalMemory),
            processorCount: info.processorCount,
            machineIdentifier: Self.machineIdentifier(),
            supportsHdrDisplay: headroom > 1.05,
            potentialEdrHeadroom: headroom,
            isLowPowerMode: info.isLowPowerModeEnabled,
            isPipSupported: AVPictureInPictureController.isPictureInPictureSupported(),
            isPipPossible: pipController?.isPictureInPicturePossible ?? false,
            isPipActive: pipController?.isPictureInPictureActive ?? false,
            systemVolume: Double(currentSystemVolume()),
            isAirPlayActive: airPlayActive,
            airPlayDeviceName: routeName ?? ""
        )
    }

    public func currentPositionMs() -> Int64 {
        guard let player = queuePlayer else { return 0 }
        let sec = CMTimeGetSeconds(player.currentTime())
        guard sec.isFinite && sec >= 0 else { return 0 }
        return Int64((sec * 1000.0).rounded())
    }

    public func currentDurationMs() -> Int64 {
        guard let item = queuePlayer?.currentItem else { return 0 }
        let sec = CMTimeGetSeconds(item.duration)
        guard sec.isFinite && sec > 0 else { return 0 }
        return Int64((sec * 1000.0).rounded())
    }

    public func currentBufferedMs() -> Int64 {
        guard let item = queuePlayer?.currentItem,
              let range = item.loadedTimeRanges.first?.timeRangeValue
        else {
            return 0
        }
        let endSec = CMTimeGetSeconds(CMTimeAdd(range.start, range.duration))
        guard endSec.isFinite && endSec > 0 else { return 0 }
        return Int64((endSec * 1000.0).rounded())
    }

    public func currentNaturalVideoSize() -> CGSize {
        if let size = queuePlayer?.currentItem?.presentationSize,
           size.width.isFinite, size.height.isFinite,
           size.width > 0, size.height > 0
        {
            return size
        }
        if state.videoSize.width.isFinite, state.videoSize.height.isFinite,
           state.videoSize.width > 0, state.videoSize.height > 0
        {
            return state.videoSize
        }
        return .zero
    }

    public func stop() {
        performOnMain { [weak self] in
            guard let self = self else { return }
            let wasStartingPip = self.pipStarting
            let wasActivePip = self.pipController?.isPictureInPictureActive == true
            self.pipStarting = false
            self.currentSessionId += 1
            self.hasRenderedFirstFrame = false
            self.lastProgressPositionMs = -1
            self.lastProgressBufferedMs = -1
            self.lastProgressPlaying = false
            self.suppressNativeSubtitleRenderingRequested = false
            self.allowNativeNonTextSubtitleRendering = true
            self.selectedLegibleStaticFormat = .unknown
            self.legibleTrackConfirmedText = false
            self.legibleTrackConfirmedNonText = false
            self.pendingSubtitleSelectionId = nil
            self.legibleOutput?.suppressesPlayerRendering = false
            self.cancelFirstFrameWatchdog()
            self.cleanupItemObservers()
            if let pip = self.pipController, wasActivePip {
                pip.stopPictureInPicture()
            } else if wasStartingPip {
                self.delegate?.avPlayerEngine(
                    self,
                    onPipStateChanged: false,
                    isPossible: false,
                    phase: "cancelled",
                    error: nil
                )
            }
            if #available(iOS 14.2, *) {
                self.pipController?.canStartPictureInPictureAutomaticallyFromInline = false
            }
            self.teardownPictureInPicture(detachSourceLayer: true)
            self.queuePlayer?.pause()
            self.queuePlayer?.removeAllItems()
            self.detachHiddenVolumeView()
            self.unregisterRemoteCommands()
            self.clearNowPlayingInfo()
            self.audioSessionActive = false
            self.state.isPlaying = false
            self.state.isBuffering = false
            self.state.isReady = false
            self.state.isPipActive = false
            self.state.isPipPossible = false
            self.state.videoSize = .zero
            self.state.isHdr = false
            self.state.trackSpec = MediaTrackSpec()
            self.emitPlaybackState()
        }
    }

    // MARK: - Internal Player & Audio Session Setup

    private func ensurePlayer() -> AVQueuePlayer {
        if let existing = queuePlayer {
            return existing
        }
        let player = AVQueuePlayer()
        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.actionAtItemEnd = .pause
        player.volume = effectivePlayerVolume()
        player.isMuted = requestedMuted

        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.emitAirPlayState()
            }
        }

        timeControlStatusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let item = p.currentItem
            DispatchQueue.main.async {
                guard let self = self, let item = item, p.currentItem === item else { return }
                let playing = p.timeControlStatus == .playing
                let buffering = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if playing && item.status == .readyToPlay {
                    self.promoteSteadyStateForwardBufferIfNeeded(for: item)
                }
                self.evaluateFirstFrameProgress(for: item, player: p)
                self.state.isPlaying = playing
                self.state.isBuffering = buffering
                self.state.rate = p.rate > 0 ? p.rate : self.requestedRate
                self.state.positionMs = self.currentPositionMs()
                self.state.durationMs = self.currentDurationMs()
                self.delegate?.avPlayerEngine(self, onBufferingChanged: buffering)
                self.emitPlaybackState()
                self.pushNowPlayingInfo(force: true)
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            self?.emitProgressTick()
        }

        queuePlayer = player
        return player
    }

    private static func audioSessionMode(for preset: VocalLoudnessPreset) -> AVAudioSession.Mode {
        switch preset {
        case .off, .light:
            return .moviePlayback
        case .standard:
            return .default
        case .cinemaVocal:
            return .spokenAudio
        }
    }

    @discardableResult
    private func configureAudioSession(forceActivate: Bool = false) -> Bool {
        let desiredCategory: AVAudioSession.Category = .playback
        let desiredMode = Self.audioSessionMode(for: vocalLoudnessPreset)
        if audioSessionActive,
           audioSessionConfigured,
           !forceActivate,
           lastAudioSessionCategory == desiredCategory,
           lastAudioSessionMode == desiredMode
        {
            return true
        }
        let session = AVAudioSession.sharedInstance()
        if !audioSessionConfigured
            || lastAudioSessionCategory != desiredCategory
            || lastAudioSessionMode != desiredMode
        {
            let preferredOptions: AVAudioSession.CategoryOptions = [.allowAirPlay, .allowBluetoothA2DP]
            do {
                try session.setCategory(desiredCategory, mode: desiredMode, options: preferredOptions)
                audioSessionConfigured = true
                lastAudioSessionCategory = desiredCategory
                lastAudioSessionMode = desiredMode
            } catch {
                do {
                    try session.setCategory(desiredCategory, mode: desiredMode, options: [])
                    audioSessionConfigured = true
                    lastAudioSessionCategory = desiredCategory
                    lastAudioSessionMode = desiredMode
                } catch {
                    audioSessionConfigured = false
                    lastAudioSessionCategory = nil
                    lastAudioSessionMode = nil
                }
            }
        }
        if forceActivate || !audioSessionActive {
            do {
                try session.setActive(true)
                audioSessionActive = true
            } catch {
                audioSessionActive = false
                return false
            }
        }
        return audioSessionActive
    }

    private func effectivePlayerVolume() -> Float {
        switch vocalLoudnessPreset {
        case .off:
            return requestedVolume
        case .light:
            return min(1.0, requestedVolume * 1.10)
        case .standard:
            return min(1.0, requestedVolume * 1.22)
        case .cinemaVocal:
            return min(1.0, requestedVolume * 1.32)
        }
    }

    private func applyAudioDialogueMixIfSupported(to item: AVPlayerItem, rebuild: Bool = false) {
        guard vocalLoudnessPreset != .off else {
            for proc in activeVocalTapProcessors {
                proc.updatePreset(.off)
            }
            activeVocalTapProcessors.removeAll()
            activeAudioMixItem = nil
            item.audioMix = nil
            return
        }

        // Hot-update existing tap processors mid-playback with zero pipeline rebuild or audio click.
        if !rebuild,
           activeAudioMixItem === item,
           !activeVocalTapProcessors.isEmpty,
           item.audioMix != nil
        {
            for proc in activeVocalTapProcessors {
                proc.updatePreset(vocalLoudnessPreset)
            }
            return
        }

        guard item.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded else {
            return
        }

        var audioTracks = item.asset.tracks(withMediaType: .audio)
        if audioTracks.isEmpty {
            audioTracks = item.tracks.compactMap(\.assetTrack).filter { $0.mediaType == .audio }
        }
        guard !audioTracks.isEmpty else {
            activeVocalTapProcessors.removeAll()
            activeAudioMixItem = nil
            item.audioMix = nil
            return
        }

        let mix = AVMutableAudioMix()
        var createdProcessors: [MarcoVocalTapProcessor] = []
        var inputParams: [AVMutableAudioMixInputParameters] = []
        createdProcessors.reserveCapacity(audioTracks.count)
        inputParams.reserveCapacity(audioTracks.count)

        for track in audioTracks {
            let params = AVMutableAudioMixInputParameters(track: track)
            params.setVolume(1.0, at: .zero)
            let processor = MarcoVocalTapProcessor(preset: vocalLoudnessPreset)
            if let tap = Self.makeVocalProcessingTap(processor: processor) {
                params.audioTapProcessor = tap
                createdProcessors.append(processor)
            }
            inputParams.append(params)
        }

        mix.inputParameters = inputParams
        activeVocalTapProcessors = createdProcessors
        activeAudioMixItem = item
        item.audioMix = mix
    }

    private static func makeVocalProcessingTap(processor: MarcoVocalTapProcessor) -> MTAudioProcessingTap? {
        #if compiler(>=6.2)
        var tapOut: MTAudioProcessingTap?
        #else
        var tapOut: Unmanaged<MTAudioProcessingTap>?
        #endif
        let status: OSStatus = withExtendedLifetime(processor) {
            var callbacks = MTAudioProcessingTapCallbacks(
                version: Int32(kMTAudioProcessingTapCallbacksVersion_0),
                clientInfo: Unmanaged.passUnretained(processor).toOpaque(),
                init: { _, clientInfo, tapStorageOut in
                    guard let info = clientInfo else { return }
                    _ = Unmanaged<MarcoVocalTapProcessor>.fromOpaque(info).retain()
                    tapStorageOut.pointee = info
                },
                finalize: { tap in
                    let storage = MTAudioProcessingTapGetStorage(tap)
                    Unmanaged<MarcoVocalTapProcessor>.fromOpaque(storage).release()
                },
                prepare: { tap, maxFrames, processingFormat in
                    let storage = MTAudioProcessingTapGetStorage(tap)
                    let proc = Unmanaged<MarcoVocalTapProcessor>.fromOpaque(storage).takeUnretainedValue()
                    proc.prepare(maxFrames: maxFrames, format: processingFormat.pointee)
                },
                unprepare: { tap in
                    let storage = MTAudioProcessingTapGetStorage(tap)
                    let proc = Unmanaged<MarcoVocalTapProcessor>.fromOpaque(storage).takeUnretainedValue()
                    proc.unprepare()
                },
                process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                    let readStatus = MTAudioProcessingTapGetSourceAudio(
                        tap,
                        numberFrames,
                        bufferListInOut,
                        flagsOut,
                        nil,
                        numberFramesOut
                    )
                    guard readStatus == OSStatus(noErr) else { return }
                    let frames = Int(numberFramesOut.pointee)
                    guard frames > 0 else { return }
                    let storage = MTAudioProcessingTapGetStorage(tap)
                    let proc = Unmanaged<MarcoVocalTapProcessor>.fromOpaque(storage).takeUnretainedValue()
                    proc.process(bufferList: bufferListInOut, frameCount: frames)
                }
            )
            return MTAudioProcessingTapCreate(
                kCFAllocatorDefault,
                &callbacks,
                MTAudioProcessingTapCreationFlags(kMTAudioProcessingTapCreationFlag_PreEffects),
                &tapOut
            )
        }
        guard status == OSStatus(noErr) else {
            return nil
        }
        #if compiler(>=6.2)
        return tapOut
        #else
        return tapOut?.takeRetainedValue()
        #endif
    }

    private func teardownPictureInPicture(detachSourceLayer: Bool) {
        pipPossibleObservation?.invalidate()
        pipPossibleObservation = nil
        pipController?.delegate = nil
        pipController = nil
        if detachSourceLayer, let source = pipSourceLayer, source !== visiblePlayerLayer {
            source.player = nil
        }
        pipSourceLayer = nil
    }

    private func configurePictureInPicture(for layer: AVPlayerLayer) {
        if isPipActiveOrStarting {
            emitPipState()
            return
        }
        teardownPictureInPicture(detachSourceLayer: true)
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer)
        else {
            emitPipState()
            return
        }
        controller.delegate = self
        if #available(iOS 14.2, *) {
            controller.canStartPictureInPictureAutomaticallyFromInline = autoPipEnabled
        }
        pipSourceLayer = layer
        pipController = controller
        pipPossibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.emitPipState()
            }
        }
        emitPipState()
    }

    // MARK: - Lock Screen & Dynamic Island (MPNowPlayingInfoCenter + MPRemoteCommandCenter)

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        let playToken = center.playCommand.addTarget { [weak self] _ in
            self?.play()
            return .success
        }
        remoteCommandTokens.append((center.playCommand, playToken))

        center.pauseCommand.isEnabled = true
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        remoteCommandTokens.append((center.pauseCommand, pauseToken))

        center.togglePlayPauseCommand.isEnabled = true
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }
        remoteCommandTokens.append((center.togglePlayPauseCommand, toggleToken))

        center.skipForwardCommand.isEnabled = !isLiveStream
        center.skipForwardCommand.preferredIntervals = [15]
        let skipFwdToken = center.skipForwardCommand.addTarget { [weak self] _ in
            guard let self = self, !self.isLiveStream else { return .commandFailed }
            let target = self.currentPositionMs() + 15_000
            self.seek(toMs: target)
            return .success
        }
        remoteCommandTokens.append((center.skipForwardCommand, skipFwdToken))

        center.skipBackwardCommand.isEnabled = !isLiveStream
        center.skipBackwardCommand.preferredIntervals = [15]
        let skipBwdToken = center.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self = self, !self.isLiveStream else { return .commandFailed }
            let target = max(0, self.currentPositionMs() - 15_000)
            self.seek(toMs: target)
            return .success
        }
        remoteCommandTokens.append((center.skipBackwardCommand, skipBwdToken))

        center.changePlaybackPositionCommand.isEnabled = !isLiveStream
        let scrubToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self = self,
                  !self.isLiveStream,
                  let posEvent = event as? MPChangePlaybackPositionCommandEvent
            else {
                return .commandFailed
            }
            let targetMs = Int64((posEvent.positionTime * 1000.0).rounded())
            self.seek(toMs: targetMs)
            return .success
        }
        remoteCommandTokens.append((center.changePlaybackPositionCommand, scrubToken))

        center.nextTrackCommand.isEnabled = true
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            self.delegate?.avPlayerEngineDidRequestNextTrack(self)
            return .success
        }
        remoteCommandTokens.append((center.nextTrackCommand, nextToken))

        center.previousTrackCommand.isEnabled = true
        let prevToken = center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            self.delegate?.avPlayerEngineDidRequestPreviousTrack(self)
            return .success
        }
        remoteCommandTokens.append((center.previousTrackCommand, prevToken))
    }

    private func unregisterRemoteCommands() {
        guard remoteCommandsRegistered else { return }
        remoteCommandsRegistered = false
        for (command, token) in remoteCommandTokens {
            command.removeTarget(token)
        }
        remoteCommandTokens.removeAll()
    }

    private func pushNowPlayingInfo(force: Bool) {
        let now = CACurrentMediaTime()
        if !force && (now - lastNowPlayingPushTime) < 1.5 {
            return
        }
        lastNowPlayingPushTime = now

        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.isEnabled = !isLiveStream
        center.skipBackwardCommand.isEnabled = !isLiveStream
        center.changePlaybackPositionCommand.isEnabled = !isLiveStream

        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = nowPlayingTitle.isEmpty ? "Marco Movie" : nowPlayingTitle
        if !nowPlayingSubtitle.isEmpty {
            info[MPMediaItemPropertyArtist] = nowPlayingSubtitle
        }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        info[MPNowPlayingInfoPropertyIsLiveStream] = isLiveStream

        let durSec = Double(currentDurationMs()) / 1000.0
        let posSec = Double(currentPositionMs()) / 1000.0
        if !isLiveStream && durSec > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = durSec
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = posSec
        }
        let effectiveRate: Double = state.isPlaying ? Double(queuePlayer?.rate ?? requestedRate) : 0.0
        info[MPNowPlayingInfoPropertyPlaybackRate] = effectiveRate
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(requestedRate)

        if let artworkImage = nowPlayingPosterImage {
            let artwork = MPMediaItemArtwork(boundsSize: artworkImage.size) { _ in artworkImage }
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearNowPlayingInfo() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Observers & Item Lifecycle

    private func installGlobalObservers() {
        let center = NotificationCenter.default
        globalNotificationTokens.append(
            center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self = self else { return }
                let thermal = ProcessInfo.processInfo.thermalState
                self.state.thermalState = thermal
                self.delegate?.avPlayerEngine(self, onThermalStateChanged: thermal)
            }
        )
        globalNotificationTokens.append(
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.isAppForegroundActive = false
            }
        )
        globalNotificationTokens.append(
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.isAppForegroundActive = true
            }
        )
        globalNotificationTokens.append(
            center.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self = self else { return }
                self.emitAirPlayState()
                self.delegate?.avPlayerEngine(self, onSystemVolumeChanged: self.currentSystemVolume())
            }
        )
        globalNotificationTokens.append(
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: nil,
                queue: .main
            ) { [weak self] notif in
                guard let rawType = notif.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: rawType)
                else { return }
                if type == .began {
                    self?.audioSessionActive = false
                }
            }
        )
        systemVolumeObservation = AVAudioSession.sharedInstance().observe(
            \.outputVolume,
            options: [.new]
        ) { [weak self] session, _ in
            let vol = max(0.0, min(session.outputVolume, 1.0))
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.delegate?.avPlayerEngine(self, onSystemVolumeChanged: vol)
            }
        }
    }

    private func observePlayerItem(_ item: AVPlayerItem, sessionId: Int) {
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self, self.currentSessionId == sessionId else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.state.isReady = true
                    self.state.isBuffering = false
                    if self.pendingStartPositionMs > 0 && !self.isLiveStream {
                        let seekTarget = CMTime(value: CMTimeValue(self.pendingStartPositionMs), timescale: 1000)
                        self.pendingStartPositionMs = 0
                        self.queuePlayer?.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero)
                    }

                    let asset = observedItem.asset
                    let tracksLoaded = asset.statusOfValue(forKey: "tracks", error: nil) == .loaded
                    let selectionLoaded = asset.statusOfValue(
                        forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
                        error: nil
                    ) == .loaded

                    self.state.durationMs = self.currentDurationMs()
                    self.state.positionMs = self.currentPositionMs()
                    self.state.videoSize = observedItem.presentationSize
                    self.state.potentialEdrHeadroom = Self.potentialEdrHeadroom()
                    self.delegate?.avPlayerEngineDidBecomeReady(self)
                    if observedItem.presentationSize.width > 0 || self.queuePlayer?.timeControlStatus == .playing {
                        self.promoteSteadyStateForwardBufferIfNeeded(for: observedItem)
                    }
                    self.evaluateFirstFrameProgress(for: observedItem, player: self.queuePlayer)

                    if tracksLoaded {
                        self.applyAudioDialogueMixIfSupported(to: observedItem)
                        self.state.isHdr = self.isHdrItem(observedItem)
                        self.collectAndEmitTrackSpec(for: observedItem)
                    } else if observedItem.presentationSize.width > 0 && observedItem.presentationSize.height > 0 {
                        self.updateDimensionOnlyTrackSpec(from: observedItem.presentationSize)
                    }

                    if selectionLoaded {
                        if let pendingId = self.pendingSubtitleSelectionId {
                            self.pendingSubtitleSelectionId = nil
                            self.selectMediaTrack(characteristic: .legible, trackId: pendingId)
                        } else {
                            self.refreshSelectedLegibleTrackCapability(for: observedItem)
                            self.applyEffectiveLegibleSuppression()
                            self.delegate?.avPlayerEngine(
                                self,
                                onTracksUpdated: self.readMediaSelectionTracks(characteristic: .audible),
                                subtitleTracks: self.readMediaSelectionTracks(characteristic: .legible)
                            )
                        }
                    } else {
                        self.applyEffectiveLegibleSuppression()
                    }

                    self.inspectPlayabilityAndHdr(for: observedItem, sessionId: sessionId)

                    self.delegate?.avPlayerEngine(self, onBufferingChanged: false)
                    self.emitPlaybackState()
                    self.pushNowPlayingInfo(force: true)

                case .failed:
                    let message = Self.formatItemFailureReason(observedItem.error, fallback: "AVPlayerItem 播放失败")
                    self.triggerFallbackToMpv(reason: message)

                case .unknown:
                    break

                @unknown default:
                    break
                }
            }
        }

        presentationSizeObservation = item.observe(\.presentationSize, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self, self.currentSessionId == sessionId else { return }
                let size = observedItem.presentationSize
                if size.width > 0 && size.height > 0 {
                    self.promoteSteadyStateForwardBufferIfNeeded(for: observedItem)
                    self.evaluateFirstFrameProgress(for: observedItem, player: self.queuePlayer)
                    self.state.videoSize = size
                    if observedItem.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded {
                        self.state.isHdr = self.isHdrItem(observedItem)
                        self.collectAndEmitTrackSpec(for: observedItem)
                    } else {
                        self.updateDimensionOnlyTrackSpec(from: size)
                    }
                    self.emitPlaybackState()
                }
            }
        }

        likelyToKeepUpObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self, self.currentSessionId == sessionId else { return }
                let buffering = !observedItem.isPlaybackLikelyToKeepUp
                if observedItem.isPlaybackLikelyToKeepUp {
                    self.evaluateFirstFrameProgress(for: observedItem, player: self.queuePlayer)
                }
                self.state.isBuffering = buffering
                self.delegate?.avPlayerEngine(self, onBufferingChanged: buffering)
            }
        }

        bufferEmptyObservation = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self = self, self.currentSessionId == sessionId else { return }
                if observedItem.isPlaybackBufferEmpty {
                    self.state.isBuffering = true
                    self.delegate?.avPlayerEngine(self, onBufferingChanged: true)
                } else {
                    self.evaluateFirstFrameProgress(for: observedItem, player: self.queuePlayer)
                }
            }
        }

        let center = NotificationCenter.default
        itemNotificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                guard let self = self, self.currentSessionId == sessionId else { return }
                self.state.isPlaying = false
                self.state.positionMs = self.currentDurationMs()
                self.emitPlaybackState()
                self.pushNowPlayingInfo(force: true)
                self.delegate?.avPlayerEngineDidComplete(self)
            }
        )

        itemNotificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] notif in
                guard let self = self, self.currentSessionId == sessionId else { return }
                let err = notif.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                self.triggerFallbackToMpv(reason: Self.formatItemFailureReason(err, fallback: "流媒体播放中断"))
            }
        )

        itemNotificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemNewErrorLogEntry,
                object: item,
                queue: .main
            ) { [weak self] notif in
                guard let self = self,
                      self.currentSessionId == sessionId,
                      let observedItem = notif.object as? AVPlayerItem
                else {
                    return
                }
                self.handleNewErrorLogEntry(for: observedItem)
            }
        )
    }

    private func promoteSteadyStateForwardBufferIfNeeded(for item: AVPlayerItem) {
        guard !hasPromotedSteadyStateForwardBuffer else { return }
        hasPromotedSteadyStateForwardBuffer = true
        item.preferredForwardBufferDuration = steadyStateForwardBufferDuration
    }

    private func cancelFirstFrameWatchdog() {
        firstFrameWatchdogWorkItem?.cancel()
        firstFrameWatchdogWorkItem = nil
    }

    private func armFirstFrameWatchdog(for sessionId: Int) {
        cancelFirstFrameWatchdog()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  self.currentSessionId == sessionId,
                  !self.hasRenderedFirstFrame,
                  !self.fallbackEmittedForCurrentItem,
                  let player = self.queuePlayer,
                  let item = player.currentItem
            else {
                return
            }
            self.evaluateFirstFrameProgress(for: item, player: player)
            guard !self.hasRenderedFirstFrame else { return }
            if player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                || player.rate > 0
                || item.status != .readyToPlay
                || item.isPlaybackBufferEmpty
            {
                self.triggerFallbackToMpv(reason: "avplayer_first_frame_timeout_6s")
            }
        }
        firstFrameWatchdogWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: work)
    }

    private func evaluateFirstFrameProgress(for item: AVPlayerItem, player: AVQueuePlayer?) {
        guard !hasRenderedFirstFrame, let player = player else { return }
        let isPlayingNow = (player.timeControlStatus == .playing)
        let hasVideoDims = item.presentationSize.width > 0
        let posMs = currentPositionMs()
        if isLiveStream && isPlayingNow && startupBaselinePositionMs == nil {
            startupBaselinePositionMs = posMs
        }
        let baseline = startupBaselinePositionMs ?? 0
        let advancedMs = posMs - baseline

        let videoReadyAndPlaying = isPlayingNow && !item.isPlaybackBufferEmpty && hasVideoDims
        let videoAdvanced = hasVideoDims && advancedMs >= 150
        let audioOnlyAdvanced = !hasVideoDims && isPlayingNow && advancedMs >= 300

        if videoReadyAndPlaying || videoAdvanced || audioOnlyAdvanced {
            hasRenderedFirstFrame = true
            cancelFirstFrameWatchdog()
            promoteSteadyStateForwardBufferIfNeeded(for: item)
            delegate?.avPlayerEngineDidRenderFirstFrame(self)
        }
    }

    private func handleNewErrorLogEntry(for item: AVPlayerItem) {
        guard !fallbackEmittedForCurrentItem else { return }
        let events = item.errorLog()?.events ?? []
        guard events.count > lastProcessedErrorLogEventCount else { return }
        let newSlice = events[lastProcessedErrorLogEventCount...]
        lastProcessedErrorLogEventCount = events.count

        var matchedFatalCode: Int?
        var shouldTriggerImmediately = false
        for event in newSlice {
            let code = event.errorStatusCode
            if Self.fatalErrorLogStatusCodes.contains(code) {
                fatalErrorLogCount += 1
                matchedFatalCode = code
                if !hasRenderedFirstFrame || Self.immediateErrorLogStatusCodes.contains(code) {
                    shouldTriggerImmediately = true
                }
            }
        }
        if let code = matchedFatalCode, shouldTriggerImmediately || fatalErrorLogCount >= 2 {
            triggerFallbackToMpv(reason: "avplayer_error_log_\(code)")
        }
    }

    private func inspectPlayabilityAndHdr(for item: AVPlayerItem, sessionId: Int) {
        let asset = item.asset
        let keys = [
            "playable",
            "tracks",
            "availableMediaCharacteristicsWithMediaSelectionOptions",
        ]
        asset.loadValuesAsynchronously(forKeys: keys) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.currentSessionId == sessionId else { return }
                var err: NSError?
                if asset.statusOfValue(forKey: "playable", error: &err) == .loaded, !asset.isPlayable {
                    self.triggerFallbackToMpv(reason: err?.localizedDescription ?? "AVPlayer 无法解码此视频容器")
                    return
                }

                let tracksLoaded = asset.statusOfValue(forKey: "tracks", error: nil) == .loaded
                if tracksLoaded {
                    let audioTracks = asset.tracks(withMediaType: .audio)
                    let hasDisabledAudio = !audioTracks.isEmpty && audioTracks.allSatisfy { !$0.isPlayable }
                    if hasDisabledAudio {
                        self.triggerFallbackToMpv(reason: "AVPlayer 不支持当前音轨编码")
                        return
                    }
                    self.applyAudioDialogueMixIfSupported(to: item)
                    self.state.isHdr = self.isHdrItem(item)
                    self.collectAndEmitTrackSpec(for: item)
                }

                let selectionLoaded = asset.statusOfValue(
                    forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
                    error: nil
                ) == .loaded
                if selectionLoaded {
                    if let pendingId = self.pendingSubtitleSelectionId {
                        self.pendingSubtitleSelectionId = nil
                        self.selectMediaTrack(characteristic: .legible, trackId: pendingId)
                    } else {
                        self.refreshSelectedLegibleTrackCapability(for: item)
                        self.applyEffectiveLegibleSuppression()
                        self.delegate?.avPlayerEngine(
                            self,
                            onTracksUpdated: self.readMediaSelectionTracks(characteristic: .audible),
                            subtitleTracks: self.readMediaSelectionTracks(characteristic: .legible)
                        )
                    }
                    if tracksLoaded {
                        self.collectAndEmitTrackSpec(for: item)
                    }
                }
                self.emitPlaybackState()
            }
        }
    }

    private func isHdrItem(_ item: AVPlayerItem) -> Bool {
        guard item.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded else {
            return state.isHdr
        }
        for track in item.asset.tracks(withMediaType: .video) {
            if track.hasMediaCharacteristic(.containsHDRVideo) {
                return true
            }
        }
        return state.trackSpec.isHdr
            || state.trackSpec.isDolbyVision
            || state.trackSpec.isHdr10
            || state.trackSpec.isHdr10Plus
            || state.trackSpec.isHlg
    }

    // MARK: - Real Decoded MediaTrackSpec Collection

    private static func fourCCString(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private static func dec3AtomIndicatesAtmos(_ data: Data) -> Bool {
        // ETSI TS 102 366 Annex F / Dolby Digital Plus JOC extension:
        // trailing flag_ec3_extension_type_a + complexity_index_type_a (> 0).
        guard data.count >= 6 else { return false }
        let last = data[data.count - 1]
        let prev = data[data.count - 2]
        return (prev & 0x01) != 0 && last > 0 && last <= 16
    }

    private func updateDimensionOnlyTrackSpec(from size: CGSize) {
        let w = Int(abs(size.width).rounded())
        let h = Int(abs(size.height).rounded())
        guard w > 0 && h > 0 else { return }
        var next = state.trackSpec
        if next.width == w && next.height == h {
            return
        }
        next.width = w
        next.height = h
        state.trackSpec = next
        delegate?.avPlayerEngine(self, onTrackSpecUpdated: next)
    }

    private func collectAndEmitTrackSpec(for item: AVPlayerItem) {
        guard item.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded else {
            return
        }
        let spec = extractTrackSpec(from: item)
        let hdrActive = spec.isHdr || spec.isDolbyVision || spec.isHdr10 || spec.isHdr10Plus || spec.isHlg
        if hdrActive {
            state.isHdr = true
        }
        guard spec != state.trackSpec else { return }
        state.trackSpec = spec
        delegate?.avPlayerEngine(self, onTrackSpecUpdated: spec)
    }

    private func extractTrackSpec(from item: AVPlayerItem) -> MediaTrackSpec {
        var spec = MediaTrackSpec()

        var videoTracks = item.asset.tracks(withMediaType: .video)
        if videoTracks.isEmpty {
            videoTracks = item.tracks.compactMap(\.assetTrack).filter { $0.mediaType == .video }
        }
        let activeVideoTrack = videoTracks.first(where: { $0.isEnabled }) ?? videoTracks.first

        if let vTrack = activeVideoTrack {
            let transformed = vTrack.naturalSize.applying(vTrack.preferredTransform)
            let tw = Int(abs(transformed.width).rounded())
            let th = Int(abs(transformed.height).rounded())
            if tw > 0 && th > 0 {
                spec.width = tw
                spec.height = th
            }
            let nominalFps = Double(vTrack.nominalFrameRate)
            if nominalFps.isFinite && nominalFps > 0 {
                spec.fps = (nominalFps * 100.0).rounded() / 100.0
            }
            if vTrack.hasMediaCharacteristic(.containsHDRVideo) {
                spec.isHdr = true
            }

            for rawDesc in vTrack.formatDescriptions {
                let cfObj = rawDesc as CFTypeRef
                guard CFGetTypeID(cfObj) == CMFormatDescriptionGetTypeID() else { continue }
                let desc = rawDesc as! CMFormatDescription
                let subType = CMFormatDescriptionGetMediaSubType(desc)
                let fourCC = Self.fourCCString(subType)

                switch fourCC {
                case "hvc1", "hev1":
                    spec.videoCodec = "HEVC"
                case "dvh1", "dvhe", "dva1", "dvav", "dav1":
                    spec.videoCodec = "HEVC"
                    spec.isDolbyVision = true
                    spec.isHdr = true
                case "av01":
                    spec.videoCodec = "AV1"
                case "avc1", "avc3":
                    spec.videoCodec = "AVC"
                case "vp09":
                    spec.videoCodec = "VP9"
                default:
                    if spec.videoCodec == nil {
                        let trimmed = fourCC.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            spec.videoCodec = trimmed.uppercased()
                        }
                    }
                }

                if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                    if let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any] {
                        if atoms["dvcC"] != nil || atoms["dvvC"] != nil {
                            spec.isDolbyVision = true
                            spec.isHdr = true
                        }
                    }
                    if let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction as String] as? String {
                        let pqRef = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
                        let hlgRef = kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
                        if transfer == pqRef || transfer.contains("SMPTE_ST_2084_PQ") {
                            spec.isHdr10 = true
                            spec.isHdr = true
                        } else if transfer == hlgRef || transfer.contains("ITU_R_2100_HLG") {
                            spec.isHlg = true
                            spec.isHdr = true
                        }
                    }
                }
            }
        }

        // Fall back to decoded presentationSize when track naturalSize is unavailable (e.g. adaptive HLS).
        if spec.width <= 0 || spec.height <= 0 {
            let pres = item.presentationSize
            let pw = Int(abs(pres.width).rounded())
            let ph = Int(abs(pres.height).rounded())
            if pw > 0 && ph > 0 {
                spec.width = pw
                spec.height = ph
            }
        }

        var audioTracks = item.asset.tracks(withMediaType: .audio)
        if audioTracks.isEmpty {
            audioTracks = item.tracks.compactMap(\.assetTrack).filter { $0.mediaType == .audio }
        }
        let activeAudioTrack = audioTracks.first(where: { $0.isEnabled }) ?? audioTracks.first

        if let aTrack = activeAudioTrack {
            for rawDesc in aTrack.formatDescriptions {
                let cfObj = rawDesc as CFTypeRef
                guard CFGetTypeID(cfObj) == CMFormatDescriptionGetTypeID() else { continue }
                let desc = rawDesc as! CMFormatDescription
                let subType = CMFormatDescriptionGetMediaSubType(desc)
                let fourCC = Self.fourCCString(subType)

                switch fourCC {
                case "ec-3":
                    spec.audioCodec = "EAC3"
                case "ac-3":
                    spec.audioCodec = "AC3"
                case "mlpa":
                    spec.audioCodec = "TrueHD"
                case "aac ", "mp4a":
                    spec.audioCodec = "AAC"
                case "flac":
                    spec.audioCodec = "FLAC"
                case "Opus", "opus":
                    spec.audioCodec = "Opus"
                case "alac":
                    spec.audioCodec = "ALAC"
                default:
                    if subType == kAudioFormatEnhancedAC3 {
                        spec.audioCodec = "EAC3"
                    } else if subType == kAudioFormatAC3 {
                        spec.audioCodec = "AC3"
                    } else if subType == kAudioFormatMPEG4AAC
                        || subType == kAudioFormatMPEG4AAC_HE
                        || subType == kAudioFormatMPEG4AAC_HE_V2
                    {
                        spec.audioCodec = "AAC"
                    } else if subType == kAudioFormatFLAC {
                        spec.audioCodec = "FLAC"
                    } else if subType == kAudioFormatOpus {
                        spec.audioCodec = "Opus"
                    } else if subType == kAudioFormatAppleLossless {
                        spec.audioCodec = "ALAC"
                    }
                }

                if let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
                    let ch = Int(asbdPtr.pointee.mChannelsPerFrame)
                    if ch > 0 {
                        spec.audioChannels = max(spec.audioChannels, ch)
                    }
                }

                if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
                   let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any],
                   let dec3Raw = atoms["dec3"]
                {
                    if let dec3Data = dec3Raw as? Data, Self.dec3AtomIndicatesAtmos(dec3Data) {
                        spec.isAtmos = true
                    } else if spec.audioChannels >= 8 {
                        spec.isAtmos = true
                    }
                }

                if spec.audioCodec == "EAC3" && spec.audioChannels >= 12 {
                    spec.isAtmos = true
                }
            }
        }

        // Check selected audible AVMediaSelectionOption for explicit Atmos / DTS:X indicators when loaded.
        if item.asset.statusOfValue(
            forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
            error: nil
        ) == .loaded,
           let audibleGroup = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible),
           let selectedAudioOption = item.currentMediaSelection.selectedMediaOption(in: audibleGroup)
        {
            let lowerName = selectedAudioOption.displayName.lowercased()
            if lowerName.contains("atmos") || lowerName.contains("全景声") {
                spec.isAtmos = true
            }
            if lowerName.contains("dts:x") || lowerName.contains("dtsx") {
                spec.isDtsX = true
            }
        }

        return spec
    }

    private func triggerFallbackToMpv(reason: String) {
        guard !fallbackEmittedForCurrentItem else { return }
        fallbackEmittedForCurrentItem = true
        cancelFirstFrameWatchdog()
        let posMs = max(pendingStartPositionMs, currentPositionMs())
        queuePlayer?.pause()
        state.isPlaying = false
        state.isBuffering = false
        emitPlaybackState()
        delegate?.avPlayerEngine(self, onFallbackToMpv: posMs, reason: reason)
    }

    private func cleanupItemObservers() {
        cancelFirstFrameWatchdog()
        fatalErrorLogCount = 0
        lastProcessedErrorLogEventCount = 0
        for proc in activeVocalTapProcessors {
            proc.updatePreset(.off)
        }
        activeVocalTapProcessors.removeAll()
        activeAudioMixItem = nil
        if let output = legibleOutput {
            output.setDelegate(nil, queue: nil)
            legibleOutputItem?.remove(output)
        }
        legibleOutput = nil
        legibleOutputItem = nil
        lastLegibleLines = []
        statusObservation?.invalidate()
        statusObservation = nil
        likelyToKeepUpObservation?.invalidate()
        likelyToKeepUpObservation = nil
        bufferEmptyObservation?.invalidate()
        bufferEmptyObservation = nil
        presentationSizeObservation?.invalidate()
        presentationSizeObservation = nil
        let center = NotificationCenter.default
        for token in itemNotificationTokens {
            center.removeObserver(token)
        }
        itemNotificationTokens.removeAll()
    }

    private func cleanupPlaybackObservers() {
        cleanupItemObservers()
        timeControlStatusObservation?.invalidate()
        timeControlStatusObservation = nil
        externalPlaybackObservation?.invalidate()
        externalPlaybackObservation = nil
        pipPossibleObservation?.invalidate()
        pipPossibleObservation = nil
        if let token = timeObserverToken, let player = queuePlayer {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
    }

    // MARK: - Media Selection & Legible Subtitles

    private func classifyLegibleOption(_ option: AVMediaSelectionOption, in item: AVPlayerItem) -> LegibleTrackFormatKind {
        if option.mediaType == .closedCaption || option.mediaType == .text {
            return .text
        }
        // Note: `stpp` (IMSC1 / SMPTE-TT) is intentionally omitted here because it can carry
        // PNG graphic subtitle bitmaps; leave it as `.unknown` for live legibleOutput classification.
        let textSubTypes: Set<FourCharCode> = [
            0x74783367, 0x77767474, 0x74657874,
            0x63363038, 0x63373038, 0x61743638, 0x73727420,
            0x73736120, 0x61737320,
        ]
        let bitmapSubTypes: Set<FourCharCode> = [
            0x64766220, 0x70677373, 0x73756270, 0x6D703473,
            0x766F6220, 0x68646D76, 0x64766473,
        ]
        let optionSubTypes: [FourCharCode] = option.mediaSubTypes.map { $0.uint32Value }
        if !optionSubTypes.isEmpty {
            if optionSubTypes.contains(where: { textSubTypes.contains($0) }) { return .text }
            if optionSubTypes.contains(where: { bitmapSubTypes.contains($0) }) { return .bitmap }
        }
        let nameLower = option.displayName.lowercased()
        if nameLower.contains("pgs") || nameLower.contains("vobsub") || nameLower.contains("dvb")
            || nameLower.contains("bitmap") || nameLower.contains("dvdsub") || nameLower.contains("hdmv")
        {
            return .bitmap
        }
        if nameLower.contains("webvtt") || nameLower.contains("vtt") || nameLower.contains("srt")
            || nameLower.contains("tx3g") || nameLower.contains("closed caption") || nameLower.contains("ttml")
        {
            return .text
        }
        guard item.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded else {
            return .unknown
        }
        let optionLang = (option.locale?.identifier ?? option.extendedLanguageTag ?? "").lowercased()
        var sawText = false
        var sawBitmap = false
        var sawUnknown = false
        for track in item.asset.tracks(withMediaType: .subtitle) {
            let trackLang = (track.extendedLanguageTag ?? track.languageCode ?? "").lowercased()
            if !optionLang.isEmpty && !trackLang.isEmpty
                && !optionLang.hasPrefix(trackLang) && !trackLang.hasPrefix(optionLang)
            {
                continue
            }
            var trackHasFormat = false
            for rawDesc in track.formatDescriptions {
                trackHasFormat = true
                let cfObj = rawDesc as CFTypeRef
                if CFGetTypeID(cfObj) == CMFormatDescriptionGetTypeID() {
                    let desc = rawDesc as! CMFormatDescription
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    if bitmapSubTypes.contains(subType) {
                        sawBitmap = true
                    } else if textSubTypes.contains(subType) {
                        sawText = true
                    } else {
                        sawUnknown = true
                    }
                } else {
                    sawUnknown = true
                }
            }
            if !trackHasFormat { sawUnknown = true }
        }
        if sawBitmap && !sawText && !sawUnknown { return .bitmap }
        if sawText && !sawBitmap && !sawUnknown { return .text }
        return .unknown
    }

    private func refreshSelectedLegibleTrackCapability(for item: AVPlayerItem) {
        guard item.asset.statusOfValue(
            forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
            error: nil
        ) == .loaded,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible),
              let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        else {
            selectedLegibleStaticFormat = .unknown
            return
        }
        selectedLegibleStaticFormat = classifyLegibleOption(selected, in: item)
        switch selectedLegibleStaticFormat {
        case .bitmap:
            legibleTrackConfirmedNonText = true
            legibleTrackConfirmedText = false
        case .text, .unknown:
            if !lastLegibleHasNativeSamples {
                legibleTrackConfirmedNonText = false
            }
        }
    }

    private func readMediaSelectionTracks(characteristic: AVMediaCharacteristic) -> [MarcoMediaTrack] {
        guard let item = queuePlayer?.currentItem,
              item.asset.statusOfValue(
                  forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
                  error: nil
              ) == .loaded,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: characteristic)
        else {
            return []
        }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        return group.options.enumerated().map { idx, option in
            let lang = option.locale?.identifier ?? option.extendedLanguageTag ?? ""
            var isBitmap = false
            if characteristic == .legible {
                var kind = classifyLegibleOption(option, in: item)
                if option == selected {
                    if legibleTrackConfirmedText { kind = .text }
                    else if legibleTrackConfirmedNonText { kind = .bitmap }
                }
                isBitmap = (kind == .bitmap)
            }
            return MarcoMediaTrack(
                id: "\(idx)",
                title: option.displayName,
                language: lang,
                isSelected: option == selected,
                isBitmapSubtitle: isBitmap
            )
        }
    }

    private func selectMediaTrack(characteristic: AVMediaCharacteristic, trackId: String?) {
        guard let item = queuePlayer?.currentItem,
              item.asset.statusOfValue(
                  forKey: "availableMediaCharacteristicsWithMediaSelectionOptions",
                  error: nil
              ) == .loaded
        else {
            if characteristic == .legible {
                pendingSubtitleSelectionId = (trackId == nil || trackId == "off" || trackId == "no") ? "off" : trackId
            }
            return
        }
        guard let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: characteristic) else {
            if characteristic == .legible {
                pendingSubtitleSelectionId = nil
            }
            return
        }
        if characteristic == .legible {
            pendingSubtitleSelectionId = nil
        }
        if trackId == nil || trackId == "off" || trackId == "no" {
            if group.allowsEmptySelection {
                item.select(nil, in: group)
            }
            if characteristic == .legible {
                selectedLegibleStaticFormat = .unknown
                legibleTrackConfirmedText = false
                legibleTrackConfirmedNonText = false
                clearLegibleSubtitleState(forceEmit: true)
                applyEffectiveLegibleSuppression()
            }
            delegate?.avPlayerEngine(
                self,
                onTracksUpdated: readMediaSelectionTracks(characteristic: .audible),
                subtitleTracks: readMediaSelectionTracks(characteristic: .legible)
            )
            return
        }
        if let rawId = trackId, let idx = Int(rawId), idx >= 0 && idx < group.options.count {
            item.select(group.options[idx], in: group)
            if characteristic == .audible {
                applyAudioDialogueMixIfSupported(to: item, rebuild: true)
                if item.asset.statusOfValue(forKey: "tracks", error: nil) == .loaded {
                    collectAndEmitTrackSpec(for: item)
                }
            } else if characteristic == .legible {
                selectedLegibleStaticFormat = .unknown
                legibleTrackConfirmedText = false
                legibleTrackConfirmedNonText = false
                clearLegibleSubtitleState(forceEmit: true)
                refreshSelectedLegibleTrackCapability(for: item)
                applyEffectiveLegibleSuppression()
            }
            delegate?.avPlayerEngine(
                self,
                onTracksUpdated: readMediaSelectionTracks(characteristic: .audible),
                subtitleTracks: readMediaSelectionTracks(characteristic: .legible)
            )
        }
    }

    private func applyEffectiveLegibleSuppression() {
        // System Picture-in-Picture cannot display custom UIKit overlays, so always restore
        // native Apple subtitle rendering while PiP is active or starting.
        guard suppressNativeSubtitleRenderingRequested, !isPipActiveOrStarting else {
            legibleOutput?.suppressesPlayerRendering = false
            return
        }
        if allowNativeNonTextSubtitleRendering {
            // Suppress native rendering ONLY after live legibleOutput has confirmed extractable
            // attributed text cues without native graphic/WebVTT sample buffers. Never eagerly
            // suppress solely from static track metadata.
            let liveTextTrackReady = legibleTrackConfirmedText && !legibleTrackConfirmedNonText
            legibleOutput?.suppressesPlayerRendering = liveTextTrackReady
        } else {
            // Suppress all inline native subtitle rendering (e.g. external SRT overriding embedded tracks).
            legibleOutput?.suppressesPlayerRendering = true
        }
    }

    private func clearLegibleSubtitleState(forceEmit: Bool = false) {
        if forceEmit || !lastLegibleLines.isEmpty || lastLegibleHasNativeSamples {
            lastLegibleLines = []
            lastLegibleHasNativeSamples = false
            delegate?.avPlayerEngine(self, onSubtitleCue: [], hasNativeSamples: false)
        }
    }

    // MARK: - AVPlayerItemLegibleOutputPushDelegate

    public func legibleOutput(
        _ output: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers nativeSamples: [Any],
        forItemTime itemTime: CMTime
    ) {
        guard output === legibleOutput else { return }
        let lines = strings
            .map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hasNativeSamples = !nativeSamples.isEmpty
        let prevText = legibleTrackConfirmedText
        let prevNonText = legibleTrackConfirmedNonText
        if hasNativeSamples {
            legibleTrackConfirmedNonText = true
            legibleTrackConfirmedText = false
            applyEffectiveLegibleSuppression()
        } else if !lines.isEmpty {
            legibleTrackConfirmedText = true
            legibleTrackConfirmedNonText = false
            applyEffectiveLegibleSuppression()
        }
        if legibleTrackConfirmedText != prevText || legibleTrackConfirmedNonText != prevNonText {
            delegate?.avPlayerEngine(
                self,
                onTracksUpdated: readMediaSelectionTracks(characteristic: .audible),
                subtitleTracks: readMediaSelectionTracks(characteristic: .legible)
            )
        }
        if lines == lastLegibleLines && hasNativeSamples == lastLegibleHasNativeSamples {
            return
        }
        lastLegibleLines = lines
        lastLegibleHasNativeSamples = hasNativeSamples
        delegate?.avPlayerEngine(self, onSubtitleCue: lines, hasNativeSamples: hasNativeSamples)
    }

    public func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
        guard let legible = output as? AVPlayerItemLegibleOutput, legible === legibleOutput else { return }
        clearLegibleSubtitleState(forceEmit: true)
    }

    // MARK: - AVPictureInPictureControllerDelegate

    public func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipStarting = true
        applyEffectiveLegibleSuppression()
        emitPipState(phase: "willStart")
    }

    public func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipStarting = false
        if cancelPendingPipStart {
            cancelPendingPipStart = false
            pictureInPictureController.stopPictureInPicture()
            applyEffectiveLegibleSuppression()
            emitPipState(phase: "cancelled")
            return
        }
        applyEffectiveLegibleSuppression()
        emitPipState(phase: "didStart")
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        pipStarting = false
        cancelPendingPipStart = false
        applyEffectiveLegibleSuppression()
        if pipSourceLayer !== visiblePlayerLayer {
            teardownPictureInPicture(detachSourceLayer: true)
            if let currentVisible = visiblePlayerLayer {
                configurePictureInPicture(for: currentVisible)
            }
        }
        state.isPipActive = false
        state.isPipPossible = pipController?.isPictureInPicturePossible ?? false
        delegate?.avPlayerEngine(
            self,
            onPipStateChanged: false,
            isPossible: state.isPipPossible,
            phase: "failed",
            error: error.localizedDescription
        )
    }

    public func pictureInPictureControllerWillStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipStarting = false
        applyEffectiveLegibleSuppression()
        emitPipState(phase: "willStop")
    }

    public func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        pipStarting = false
        applyEffectiveLegibleSuppression()
        if pipSourceLayer !== visiblePlayerLayer {
            teardownPictureInPicture(detachSourceLayer: true)
            if let currentVisible = visiblePlayerLayer {
                configurePictureInPicture(for: currentVisible)
            }
        }
        emitPipState(phase: "didStop")
    }

    public func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        delegate?.avPlayerEngineDidRequestPipRestoreForeground(self)
        completionHandler(true)
    }

    // MARK: - Internal Helpers

    private func emitPipState(phase: String = "update") {
        let active = pipController?.isPictureInPictureActive ?? false
        let possible = pipController?.isPictureInPicturePossible ?? false
        state.isPipSupported = AVPictureInPictureController.isPictureInPictureSupported()
        state.isPipActive = active
        state.isPipPossible = possible
        delegate?.avPlayerEngine(
            self,
            onPipStateChanged: active,
            isPossible: possible,
            phase: phase,
            error: nil
        )
    }

    private func activeAirPlayRouteName() -> String? {
        for output in AVAudioSession.sharedInstance().currentRoute.outputs where output.portType == .airPlay {
            return output.portName
        }
        return nil
    }

    private func emitAirPlayState() {
        let routeName = activeAirPlayRouteName()
        let active = (queuePlayer?.isExternalPlaybackActive ?? false) || routeName != nil
        state.isAirPlayActive = active
        state.airPlayDeviceName = routeName ?? ""
        delegate?.avPlayerEngine(self, onAirPlayChanged: active, deviceName: routeName ?? "")
    }

    private func emitProgressTick() {
        guard let player = queuePlayer, let item = player.currentItem else { return }
        if !isAppForegroundActive && !isPipActiveOrStarting {
            return
        }
        let playing = player.timeControlStatus == .playing
        let posMs = currentPositionMs()
        let durMs = currentDurationMs()
        let bufMs = currentBufferedMs()

        if isLiveStream && playing && startupBaselinePositionMs == nil {
            startupBaselinePositionMs = posMs
        }
        let advancedMs = posMs - (startupBaselinePositionMs ?? 0)
        if playing && advancedMs > 100 {
            promoteSteadyStateForwardBufferIfNeeded(for: item)
        }
        evaluateFirstFrameProgress(for: item, player: player)

        if !playing && !lastProgressPlaying
            && posMs == lastProgressPositionMs
            && bufMs == lastProgressBufferedMs
        {
            return
        }
        lastProgressPlaying = playing
        lastProgressPositionMs = posMs
        lastProgressBufferedMs = bufMs
        state.positionMs = posMs
        state.durationMs = durMs
        state.bufferedMs = bufMs
        state.isPlaying = playing
        delegate?.avPlayerEngine(self, onPositionUpdate: posMs, durationMs: durMs, bufferedMs: bufMs)
        pushNowPlayingInfo(force: false)
    }

    private func emitPlaybackState() {
        delegate?.avPlayerEngine(self, onPlaybackStateChanged: state)
    }

    private func findSlider(in view: UIView) -> UISlider? {
        for sub in view.subviews {
            if let slider = sub as? UISlider { return slider }
            if let nested = findSlider(in: sub) { return nested }
        }
        return nil
    }

    private func ensureHiddenVolumeSlider() -> UISlider? {
        let volumeView: MPVolumeView
        if let existing = hiddenVolumeView {
            volumeView = existing
        } else {
            let created = MPVolumeView(frame: CGRect(x: -2000.0, y: -2000.0, width: 1.0, height: 1.0))
            created.showsVolumeSlider = true
            created.alpha = 0.01
            created.isUserInteractionEnabled = false
            hiddenVolumeView = created
            volumeView = created
        }
        if volumeView.superview == nil, let window = Self.activeKeyWindow() {
            window.addSubview(volumeView)
            volumeView.layoutIfNeeded()
        }
        return findSlider(in: volumeView)
    }

    private func detachHiddenVolumeView() {
        volumeConfirmWorkItem?.cancel()
        volumeConfirmWorkItem = nil
        let viewToRemove = hiddenVolumeView
        hiddenVolumeView = nil
        guard let view = viewToRemove else { return }
        if Thread.isMainThread {
            view.removeFromSuperview()
        } else {
            DispatchQueue.main.async {
                view.removeFromSuperview()
            }
        }
    }

    private func performOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}

// MARK: - Real-Time MTAudioProcessingTap Vocal Enhancement DSP

private struct MarcoVocalDspProfile {
    let highPassHz: Float
    let vocalEqHz: Float
    let vocalEqQ: Float
    let vocalEqGainDb: Float
    let compressorThreshold: Float
    let compressorRatio: Float
    let attackSec: Float
    let releaseSec: Float
    let makeupGain: Float
    let ceiling: Float

    var isBypassed: Bool {
        highPassHz <= 0 && abs(vocalEqGainDb) < 0.01 && compressorRatio <= 1.01 && abs(makeupGain - 1.0) < 0.01
    }

    static func forPreset(_ preset: VocalLoudnessPreset) -> MarcoVocalDspProfile {
        switch preset {
        case .off:
            return MarcoVocalDspProfile(
                highPassHz: 0,
                vocalEqHz: 1800,
                vocalEqQ: 1.0,
                vocalEqGainDb: 0,
                compressorThreshold: 1.0,
                compressorRatio: 1.0,
                attackSec: 0.015,
                releaseSec: 0.150,
                makeupGain: 1.0,
                ceiling: 0.98
            )
        case .light:
            // Mirrors libmpv light dynamic normalization: gentle presence lift + 2:1 soft dynamics.
            return MarcoVocalDspProfile(
                highPassHz: 0,
                vocalEqHz: 2000,
                vocalEqQ: 1.0,
                vocalEqGainDb: 1.4,
                compressorThreshold: 0.32,
                compressorRatio: 2.0,
                attackSec: 0.012,
                releaseSec: 0.160,
                makeupGain: 1.35,
                ceiling: 0.94
            )
        case .standard:
            // Mirrors libmpv standard loudness: 65Hz rumble cleanup + 1.9kHz dialogue lift + 3:1 compression.
            return MarcoVocalDspProfile(
                highPassHz: 65,
                vocalEqHz: 1900,
                vocalEqQ: 1.1,
                vocalEqGainDb: 2.8,
                compressorThreshold: 0.18,
                compressorRatio: 3.0,
                attackSec: 0.008,
                releaseSec: 0.140,
                makeupGain: 1.78,
                ceiling: 0.95
            )
        case .cinemaVocal:
            // Mirrors libmpv cinema vocal: 90Hz HPF + 1.8kHz +4.2dB vocal presence + 4:1 dialogue dynamics.
            return MarcoVocalDspProfile(
                highPassHz: 90,
                vocalEqHz: 1800,
                vocalEqQ: 1.2,
                vocalEqGainDb: 4.2,
                compressorThreshold: 0.11,
                compressorRatio: 4.0,
                attackSec: 0.005,
                releaseSec: 0.110,
                makeupGain: 2.25,
                ceiling: 0.96
            )
        }
    }
}

private struct MarcoBiquadCoeffs {
    var b0: Float = 1
    var b1: Float = 0
    var b2: Float = 0
    var a1: Float = 0
    var a2: Float = 0

    static let identity = MarcoBiquadCoeffs()

    static func highPass(sampleRate: Float, cutoffHz: Float, q: Float = 0.70710678) -> MarcoBiquadCoeffs {
        guard cutoffHz > 10, sampleRate > 1000 else { return .identity }
        let clampedHz = min(cutoffHz, sampleRate * 0.45)
        let w0 = 2.0 * Float.pi * clampedHz / sampleRate
        let c = cosf(w0)
        let s = sinf(w0)
        let alpha = s / (2.0 * max(0.1, q))
        let a0 = 1.0 + alpha
        guard a0.isFinite && abs(a0) > 1e-6 else { return .identity }
        return MarcoBiquadCoeffs(
            b0: ((1.0 + c) * 0.5) / a0,
            b1: -(1.0 + c) / a0,
            b2: ((1.0 + c) * 0.5) / a0,
            a1: (-2.0 * c) / a0,
            a2: (1.0 - alpha) / a0
        )
    }

    static func peakingEq(sampleRate: Float, centerHz: Float, q: Float, gainDb: Float) -> MarcoBiquadCoeffs {
        guard abs(gainDb) >= 0.01, centerHz > 20, sampleRate > 1000 else { return .identity }
        let clampedHz = min(centerHz, sampleRate * 0.45)
        let a = powf(10.0, gainDb / 40.0)
        let w0 = 2.0 * Float.pi * clampedHz / sampleRate
        let c = cosf(w0)
        let s = sinf(w0)
        let alpha = s / (2.0 * max(0.1, q))
        let a0 = 1.0 + alpha / a
        guard a0.isFinite && abs(a0) > 1e-6 else { return .identity }
        return MarcoBiquadCoeffs(
            b0: (1.0 + alpha * a) / a0,
            b1: (-2.0 * c) / a0,
            b2: (1.0 - alpha * a) / a0,
            a1: (-2.0 * c) / a0,
            a2: (1.0 - alpha / a) / a0
        )
    }
}

private struct MarcoBiquadState {
    var z1: Float = 0
    var z2: Float = 0

    mutating func reset() {
        z1 = 0
        z2 = 0
    }

    mutating func process(_ x: Float, coeffs: MarcoBiquadCoeffs) -> Float {
        let y = coeffs.b0 * x + z1
        z1 = coeffs.b1 * x - coeffs.a1 * y + z2
        z2 = coeffs.b2 * x - coeffs.a2 * y
        if !y.isFinite || !z1.isFinite || !z2.isFinite {
            z1 = 0
            z2 = 0
            return x
        }
        return y
    }
}

/// Lock-free (trylock) real-time audio processor driven by `MTAudioProcessingTap`.
/// Performs zero heap allocations on the audio render thread and slews gain smoothly across
/// mid-playback preset transitions (`.off`, `.light`, `.standard`, `.cinemaVocal`).
private final class MarcoVocalTapProcessor {
    private static let maxFilterChannels = 8

    private let lockPtr: UnsafeMutablePointer<os_unfair_lock>
    private var pendingPreset: VocalLoudnessPreset

    // Audio-thread-owned DSP state (preallocated once in init; never reallocated in `process`).
    private var activePreset: VocalLoudnessPreset = .off
    private var profile: MarcoVocalDspProfile = MarcoVocalDspProfile.forPreset(.off)
    private var isSupportedFloatPcm = false
    private var isNonInterleaved = true
    private var channelCount = 2
    private var sampleRate: Float = 48_000

    private var hpfEnabled = false
    private var eqEnabled = false
    private var hpfCoeffs = MarcoBiquadCoeffs.identity
    private var eqCoeffs = MarcoBiquadCoeffs.identity
    private var attackCoeff: Float = 0.99
    private var releaseCoeff: Float = 0.999
    private var compExponent: Float = 0
    private var gainSlewAlpha: Float = 0.002
    private var smoothedGain: Float = 1.0

    private var hpfStates: [MarcoBiquadState]
    private var eqStates: [MarcoBiquadState]
    private var envelopes: [Float]

    init(preset: VocalLoudnessPreset) {
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock())
        self.pendingPreset = preset
        self.hpfStates = Array(repeating: MarcoBiquadState(), count: Self.maxFilterChannels)
        self.eqStates = Array(repeating: MarcoBiquadState(), count: Self.maxFilterChannels)
        self.envelopes = Array(repeating: 0, count: Self.maxFilterChannels)
        configureDsp(for: preset, resetFilterHistory: true)
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func updatePreset(_ preset: VocalLoudnessPreset) {
        os_unfair_lock_lock(lockPtr)
        pendingPreset = preset
        os_unfair_lock_unlock(lockPtr)
    }

    func prepare(maxFrames: CMItemCount, format: AudioStreamBasicDescription) {
        _ = maxFrames
        let isLinearPcm = format.mFormatID == kAudioFormatLinearPCM
        let isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let is32Bit = format.mBitsPerChannel == 32
        isSupportedFloatPcm = isLinearPcm && isFloat && is32Bit
        isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        channelCount = max(1, Int(format.mChannelsPerFrame))
        let sr = format.mSampleRate.isFinite && format.mSampleRate >= 8_000
            ? min(format.mSampleRate, 192_000)
            : 48_000
        sampleRate = Float(sr)
        gainSlewAlpha = 1.0 - expf(-1.0 / max(1.0, 0.015 * sampleRate))

        os_unfair_lock_lock(lockPtr)
        let target = pendingPreset
        os_unfair_lock_unlock(lockPtr)
        smoothedGain = 1.0
        configureDsp(for: target, resetFilterHistory: true)
    }

    func unprepare() {
        for idx in 0..<Self.maxFilterChannels {
            hpfStates[idx].reset()
            eqStates[idx].reset()
            envelopes[idx] = 0
        }
        smoothedGain = 1.0
    }

    func process(bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        guard isSupportedFloatPcm, frameCount > 0 else { return }

        if os_unfair_lock_trylock(lockPtr) {
            let target = pendingPreset
            os_unfair_lock_unlock(lockPtr)
            if target != activePreset {
                configureDsp(for: target, resetFilterHistory: false)
            }
        }

        let targetGain = profile.makeupGain
        if profile.isBypassed && abs(smoothedGain - 1.0) < 0.001 {
            smoothedGain = 1.0
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let startGain = smoothedGain
        var finalGain = startGain

        if isNonInterleaved {
            for ch in 0..<buffers.count {
                guard let rawData = buffers[ch].mData else { continue }
                let availFloats = Int(buffers[ch].mDataByteSize) / MemoryLayout<Float>.size
                let count = min(frameCount, availFloats)
                guard count > 0 else { continue }
                let samples = rawData.assumingMemoryBound(to: Float.self)
                var gain = startGain
                for i in 0..<count {
                    gain += (targetGain - gain) * gainSlewAlpha
                    samples[i] = processSample(samples[i], channel: ch, makeupGain: gain)
                }
                if ch == 0 {
                    finalGain = gain
                }
            }
        } else if buffers.count > 0, let rawData = buffers[0].mData {
            let channels = max(1, channelCount)
            let availFloats = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
            let totalFrames = min(frameCount, availFloats / channels)
            guard totalFrames > 0 else { return }
            let samples = rawData.assumingMemoryBound(to: Float.self)
            var gain = startGain
            for frame in 0..<totalFrames {
                gain += (targetGain - gain) * gainSlewAlpha
                let base = frame * channels
                for ch in 0..<channels {
                    samples[base + ch] = processSample(samples[base + ch], channel: ch, makeupGain: gain)
                }
            }
            finalGain = gain
        }

        smoothedGain = finalGain
    }

    private func configureDsp(for preset: VocalLoudnessPreset, resetFilterHistory: Bool) {
        activePreset = preset
        let next = MarcoVocalDspProfile.forPreset(preset)
        profile = next

        hpfEnabled = next.highPassHz > 10
        hpfCoeffs = hpfEnabled
            ? MarcoBiquadCoeffs.highPass(sampleRate: sampleRate, cutoffHz: next.highPassHz)
            : .identity

        eqEnabled = abs(next.vocalEqGainDb) >= 0.01
        eqCoeffs = eqEnabled
            ? MarcoBiquadCoeffs.peakingEq(
                sampleRate: sampleRate,
                centerHz: next.vocalEqHz,
                q: next.vocalEqQ,
                gainDb: next.vocalEqGainDb
            )
            : .identity

        attackCoeff = expf(-1.0 / max(1.0, next.attackSec * sampleRate))
        releaseCoeff = expf(-1.0 / max(1.0, next.releaseSec * sampleRate))
        compExponent = next.compressorRatio > 1.01 ? (1.0 - (1.0 / next.compressorRatio)) : 0

        if resetFilterHistory {
            for idx in 0..<Self.maxFilterChannels {
                hpfStates[idx].reset()
                eqStates[idx].reset()
                envelopes[idx] = 0
            }
        }
    }

    @inline(__always)
    private func processSample(_ input: Float, channel: Int, makeupGain: Float) -> Float {
        guard input.isFinite else { return 0 }
        var sample = input
        if channel < Self.maxFilterChannels {
            if hpfEnabled {
                sample = hpfStates[channel].process(sample, coeffs: hpfCoeffs)
            }
            if eqEnabled {
                sample = eqStates[channel].process(sample, coeffs: eqCoeffs)
            }
            if compExponent > 0 {
                let level = abs(sample)
                let prevEnv = envelopes[channel]
                let coeff = level > prevEnv ? attackCoeff : releaseCoeff
                let env = coeff * prevEnv + (1.0 - coeff) * level
                envelopes[channel] = env
                if env > profile.compressorThreshold {
                    let gainReduction = powf(profile.compressorThreshold / env, compExponent)
                    sample *= gainReduction
                }
            }
        }

        var out = sample * makeupGain
        let knee: Float = 0.85
        let absOut = abs(out)
        if absOut > knee {
            let head = max(0.02, profile.ceiling - knee)
            let shaped = knee + head * tanhf((absOut - knee) / head)
            out = out >= 0 ? shaped : -shaped
        }
        return out.isFinite ? out : input
    }
}

