// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Shared Dual-Engine Playback Session Kernel for Zero-Black-Screen
// Mini-Player <-> Portrait Cinema <-> Landscape Fullscreen Handoff

import Foundation
import MarcoIOSCore
import QuartzCore
import UIKit

/// Reference-counted screen awake guard controlling `UIApplication.shared.isIdleTimerDisabled`
/// across Fullscreen Cinema Player, Stage 2 Split Mini-Player, and Live TV playback so the device
/// never auto-locks during active playback or buffering, and cleanly restores auto-lock when paused/exited.
@MainActor
public final class MarcoScreenAwakeGuard {
    public static let shared = MarcoScreenAwakeGuard()

    private var activeOwners: Set<String> = []

    public var isKeepingScreenAwake: Bool {
        !activeOwners.isEmpty
    }

    public func setAwake(_ awake: Bool, owner: String) {
        if awake {
            let inserted = activeOwners.insert(owner).inserted
            if inserted || !UIApplication.shared.isIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = true
            }
        } else {
            activeOwners.remove(owner)
            if activeOwners.isEmpty && UIApplication.shared.isIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }

    public func release(owner: String) {
        setAwake(false, owner: owner)
    }
}

/// Single-instance active playback kernel shared seamlessly across `VideoDetailViewController`
/// (upper half-screen mini-player) and `CinemaPlayerViewController` (portrait & landscape cinema).
///
/// Reparenting `stageContainerView` into any destination host view inside a non-animated
/// `CATransaction` transfers live `AVPlayerLayer` / `CAMetalLayer` video output with zero black
/// frame, zero audio interruption, and zero stream reload.
@MainActor
public final class MarcoSharedPlaybackSession {
    /// Lightweight weak reference to the most recently active session for cross-screen coordination.
    public static weak var currentActiveSession: MarcoSharedPlaybackSession?

    // MARK: - Single Active Playback Kernel Instances

    public let avEngine = MarcoAvPlayerEngine()
    public let avLayerView = MarcoAvPlayerLayerView()
    public let mpvMetalView = MarcoMpvMetalView()
    public let stageContainerView = UIView()

    public let headerProxy: LocalHeaderProxyServer
    public let rangeProxy: NetdiskRangeProxyServer

    // MARK: - Live Playback & Routing State

    public var currentContext: CinemaPlayerLaunchContext
    public var activeDecoderTier: IosDecoderTier = .avPlayerHardware
    public var activeEngineMode: IosPlaybackEngineMode = .avplayer
    public var activeAdaptivePlan: AdaptivePlaybackPlan?

    public var currentLineIndex: Int
    public var currentEpisodeIndex: Int
    public var currentPositionMs: Int64 = 0
    public var currentDurationMs: Int64 = 0
    public var currentBufferedMs: Int64 = 0
    public var isPlaying: Bool = false {
        didSet {
            if isPlaying != oldValue {
                syncScreenAwakeState()
            }
        }
    }
    public var isBuffering: Bool = false {
        didSet {
            if isBuffering != oldValue {
                syncScreenAwakeState()
            }
        }
    }
    public var isMuted: Bool = false

    public var currentResolvedPlayback: ResolvedPlayback?
    public var currentResolvedURL: URL?
    public var currentOriginalStreamURL: String = ""
    public var currentResolvedHeaders: [String: String] = [:]
    public var currentStreamHeaders: [String: String] {
        get { currentResolvedHeaders }
        set { currentResolvedHeaders = newValue }
    }
    public var currentResolutionBadge: String = ""

    public var activeTrackSpec: MediaTrackSpec = MediaTrackSpec()
    public var naturalVideoSize: CGSize = .zero
    public var isStreamLoaded: Bool = false
    public var loadedStreamKey: String = ""
    public var fallbackEscalator: SilentFallbackEscalator?

    public var audioTracks: [MarcoMediaTrack] = []
    public var subtitleTracks: [MarcoMediaTrack] = []

    public var activeHeaderProxySessionId: String?
    public var activeRangeProxyResourceId: String?
    public var activeOfflineHlsLease: OfflineHlsLease?
    public var embyPlaybackReporter: EmbyPlaybackReporter?

    // Bidirectional route sync state (Stage 2 <-> Fullscreen Cinema Player)
    public var syncedSite: CmsSite?
    public var syncedVideo: CmsVideo?
    public var syncedAggregatedSources: [WorkSourceRef] = []
    public var syncedActiveDepotIdentifier: String = ""

    public private(set) weak var currentHostView: UIView?
    private var stageConstraints: [NSLayoutConstraint] = []
    private var isTornDown: Bool = false
    private let screenAwakeOwnerId = "MarcoSharedPlaybackSession.\(UUID().uuidString)"

    private func syncScreenAwakeState() {
        let shouldKeepAwake = !isTornDown && (isPlaying || isBuffering)
        MarcoScreenAwakeGuard.shared.setAwake(shouldKeepAwake, owner: screenAwakeOwnerId)
    }

    deinit {
        let ownerId = screenAwakeOwnerId
        Task { @MainActor in
            MarcoScreenAwakeGuard.shared.release(owner: ownerId)
        }
    }

    // MARK: - Init

    public init(
        context: CinemaPlayerLaunchContext,
        headerProxy: LocalHeaderProxyServer? = nil,
        rangeProxy: NetdiskRangeProxyServer? = nil
    ) {
        self.currentContext = context
        self.headerProxy = headerProxy ?? AppStateStore.shared.headerProxy
        self.rangeProxy = rangeProxy ?? AppStateStore.shared.rangeProxy
        self.currentLineIndex = context.initialLineIndex
        self.currentEpisodeIndex = context.initialEpisodeIndex
        self.currentPositionMs = context.startPositionMs
        self.syncedSite = context.site
        self.syncedVideo = context.video
        self.syncedAggregatedSources = context.aggregatedSources
        self.syncedActiveDepotIdentifier = context.activeDepotIdentifier

        setupStageContainer()
        Self.currentActiveSession = self
    }

    private func setupStageContainer() {
        stageContainerView.translatesAutoresizingMaskIntoConstraints = false
        stageContainerView.backgroundColor = .black
        stageContainerView.clipsToBounds = true

        avLayerView.translatesAutoresizingMaskIntoConstraints = false
        avLayerView.backgroundColor = .black
        mpvMetalView.translatesAutoresizingMaskIntoConstraints = false
        mpvMetalView.backgroundColor = .black

        stageContainerView.addSubview(avLayerView)
        stageContainerView.addSubview(mpvMetalView)

        NSLayoutConstraint.activate([
            avLayerView.topAnchor.constraint(equalTo: stageContainerView.topAnchor),
            avLayerView.leadingAnchor.constraint(equalTo: stageContainerView.leadingAnchor),
            avLayerView.trailingAnchor.constraint(equalTo: stageContainerView.trailingAnchor),
            avLayerView.bottomAnchor.constraint(equalTo: stageContainerView.bottomAnchor),

            mpvMetalView.topAnchor.constraint(equalTo: stageContainerView.topAnchor),
            mpvMetalView.leadingAnchor.constraint(equalTo: stageContainerView.leadingAnchor),
            mpvMetalView.trailingAnchor.constraint(equalTo: stageContainerView.trailingAnchor),
            mpvMetalView.bottomAnchor.constraint(equalTo: stageContainerView.bottomAnchor),
        ])

        mpvMetalView.isHidden = true
        avLayerView.isHidden = false
        avEngine.attach(to: avLayerView)
    }

    // MARK: - Stream Identity Matching

    public static func makeStreamKey(
        siteKey: String,
        lineIndex: Int,
        episodeIndex: Int,
        episodeUrl: String
    ) -> String {
        let cleanSite = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUrl = episodeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(cleanSite)|\(lineIndex)|\(episodeIndex)|\(cleanUrl)"
    }

    public func matchesLoadedStream(
        siteKey: String,
        lineIndex: Int,
        episodeIndex: Int,
        episodeUrl: String
    ) -> Bool {
        guard isStreamLoaded, !loadedStreamKey.isEmpty else { return false }
        let candidate = Self.makeStreamKey(
            siteKey: siteKey,
            lineIndex: lineIndex,
            episodeIndex: episodeIndex,
            episodeUrl: episodeUrl
        )
        return candidate == loadedStreamKey
    }

    // MARK: - Zero-Black-Screen Stage Reparenting

    /// Moves `stageContainerView` into `hostView` inside a disabled-actions `CATransaction`
    /// with edge-to-edge Auto Layout constraints, re-attaching `avEngine` if AVPlayer is active
    /// with zero playback pause and zero stream reload.
    public func attachStage(to hostView: UIView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if stageContainerView.superview !== hostView {
            NSLayoutConstraint.deactivate(stageConstraints)
            stageConstraints.removeAll()
            stageContainerView.removeFromSuperview()
            stageContainerView.translatesAutoresizingMaskIntoConstraints = false
            hostView.addSubview(stageContainerView)
            let constraints = [
                stageContainerView.topAnchor.constraint(equalTo: hostView.topAnchor),
                stageContainerView.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
                stageContainerView.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
                stageContainerView.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
            ]
            NSLayoutConstraint.activate(constraints)
            stageConstraints = constraints
        }

        currentHostView = hostView
        configureActiveEngineVisibility(activeEngineMode)

        if activeEngineMode == .avplayer {
            avEngine.attach(to: avLayerView)
        }
        hostView.layoutIfNeeded()
        if activeEngineMode == .mpv {
            mpvMetalView.requestRender()
        }
    }

    // MARK: - Emby / Jellyfin Bidirectional Playback Progress Reporting

    public func configureEmbyReporter(for metadata: EmbyPlaybackSessionMetadata?, startPositionMs: Int64) {
        let previous = embyPlaybackReporter
        let prevPos = currentPositionMs
        if let prev = previous {
            Task.detached(priority: .utility) {
                await prev.reportStop(positionMs: prevPos)
            }
        }
        guard let meta = metadata else {
            embyPlaybackReporter = nil
            return
        }
        let next = EmbyPlaybackReporter(metadata: meta)
        embyPlaybackReporter = next
        let pos = max(0, startPositionMs)
        Task.detached(priority: .utility) {
            await next.reportStart(positionMs: pos, isPaused: false)
        }
    }

    public func reportEmbyProgress(positionMs: Int64, isPaused: Bool, eventName: String = "TimeUpdate", force: Bool = false) {
        guard let reporter = embyPlaybackReporter else { return }
        let pos = max(0, positionMs)
        Task.detached(priority: .utility) {
            await reporter.reportProgress(positionMs: pos, isPaused: isPaused, eventName: eventName, force: force)
        }
    }

    public func stopEmbyReporter(positionMs: Int64? = nil) {
        guard let reporter = embyPlaybackReporter else { return }
        embyPlaybackReporter = nil
        let finalPos = max(0, positionMs ?? currentPositionMs)
        Task.detached(priority: .utility) {
            await reporter.reportStop(positionMs: finalPos)
        }
    }

    // MARK: - Unified Controls

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        avEngine.isMuted = muted
        mpvMetalView.setVolume(muted ? 0.0 : 1.0)
    }

    public func play() {
        isPlaying = true
        if activeEngineMode == .avplayer {
            avEngine.play()
        } else {
            mpvMetalView.play()
        }
        reportEmbyProgress(positionMs: currentPositionMs, isPaused: false, eventName: "Unpause", force: true)
    }

    public func pause() {
        isPlaying = false
        if activeEngineMode == .avplayer {
            avEngine.pause()
        } else {
            mpvMetalView.pause()
        }
        reportEmbyProgress(positionMs: currentPositionMs, isPaused: true, eventName: "Pause", force: true)
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func configureActiveEngineVisibility(_ mode: IosPlaybackEngineMode) {
        activeEngineMode = mode
        avLayerView.isHidden = (mode != .avplayer)
        mpvMetalView.isHidden = (mode != .mpv)
    }

    @discardableResult
    public func refreshNaturalVideoSize() -> CGSize {
        let candidate: CGSize
        if activeEngineMode == .avplayer {
            candidate = avEngine.currentNaturalVideoSize()
        } else {
            candidate = mpvMetalView.videoSize
        }
        if candidate.width.isFinite, candidate.height.isFinite,
           candidate.width > 1, candidate.height > 1
        {
            naturalVideoSize = candidate
            return candidate
        }
        if activeTrackSpec.width > 0 && activeTrackSpec.height > 0 {
            let specSize = CGSize(
                width: CGFloat(activeTrackSpec.width),
                height: CGFloat(activeTrackSpec.height)
            )
            naturalVideoSize = specSize
            return specSize
        }
        return naturalVideoSize
    }

    // MARK: - Proxy Lease & Full Teardown

    public func revokeActiveProxyLeases() {
        activeOfflineHlsLease?.close()
        activeOfflineHlsLease = nil

        if let sid = activeHeaderProxySessionId {
            headerProxy.revokeSession(sid)
            activeHeaderProxySessionId = nil
        }

        if let rid = activeRangeProxyResourceId {
            activeRangeProxyResourceId = nil
            let proxy = rangeProxy
            Task {
                await proxy.revokeResource(rid)
            }
        }
    }

    public func teardown() {
        guard !isTornDown else { return }
        isTornDown = true

        stopEmbyReporter(positionMs: currentPositionMs)
        avEngine.delegate = nil
        mpvMetalView.delegate = nil
        avEngine.stop()
        mpvMetalView.stop()
        mpvMetalView.destroy()
        revokeActiveProxyLeases()

        isPlaying = false
        isBuffering = false
        MarcoScreenAwakeGuard.shared.release(owner: screenAwakeOwnerId)
        isStreamLoaded = false
        loadedStreamKey = ""
        currentResolvedPlayback = nil
        currentResolvedURL = nil
        currentOriginalStreamURL = ""
        currentResolvedHeaders = [:]
        currentResolutionBadge = ""
        fallbackEscalator = nil
        syncedSite = nil
        syncedVideo = nil
        syncedAggregatedSources = []
        syncedActiveDepotIdentifier = ""

        NSLayoutConstraint.deactivate(stageConstraints)
        stageConstraints.removeAll()
        stageContainerView.removeFromSuperview()
        currentHostView = nil

        if Self.currentActiveSession === self {
            Self.currentActiveSession = nil
        }
    }
}
