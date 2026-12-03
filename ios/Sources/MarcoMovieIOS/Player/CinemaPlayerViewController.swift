// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Dual-Engine Cinema Player View Controller
// Orchestrates AVPlayer (low-power PiP/AirPlay/Now Playing) + libmpv Metal (Anime4K/ASS/HDR/lavfi),
// 120Hz DanmakuMetalLayerView, Apple TV+ / Infuse 8 Liquid Glass HUD, Gesture State Machine,
// 3s Cancellable Skip Intro/Outro, Sleep Timer (30s Warning), DLNA Cast, and Magic Keyboard Shortcuts.

import AVFoundation
import AVKit
import Darwin
import Foundation
import MarcoIOSCore
import MediaPlayer
import UIKit

#if canImport(MarcoNativeBridges)
import MarcoNativeBridges
#endif

// MARK: - Presentation Mode Contract

public enum CinemaPresentationMode: String, Sendable {
    case landscapeCinema
    case portraitCinema
}

// MARK: - Public Launch Context Contract

public struct CinemaPlayerLaunchContext {
    public let video: CmsVideo
    public let site: CmsSite?
    public let lines: [CmsLine]
    public let initialLineIndex: Int
    public let initialEpisodeIndex: Int
    public let startPositionMs: Int64
    public let isLive: Bool
    public let isPrivate: Bool
    public let liveChannelName: String?
    public let directStreamURL: String?
    public let directHeaders: [String: String]
    public let demoPreviewMode: Bool
    public let liveFlatChannels: [LiveChannel]
    public let liveChannelIndex: Int
    public let liveEpgUrls: [String]
    public let initialPresentationMode: CinemaPresentationMode
    public var aggregatedSources: [WorkSourceRef]
    public var activeDepotIdentifier: String

    public init(
        video: CmsVideo,
        site: CmsSite? = nil,
        lines: [CmsLine] = [],
        initialLineIndex: Int = 0,
        initialEpisodeIndex: Int = 0,
        startPositionMs: Int64 = 0,
        isLive: Bool = false,
        isPrivate: Bool = false,
        liveChannelName: String? = nil,
        directStreamURL: String? = nil,
        directHeaders: [String: String] = [:],
        demoPreviewMode: Bool = false,
        liveFlatChannels: [LiveChannel] = [],
        liveChannelIndex: Int = 0,
        liveEpgUrls: [String] = [],
        initialPresentationMode: CinemaPresentationMode = .landscapeCinema,
        aggregatedSources: [WorkSourceRef] = [],
        activeDepotIdentifier: String = ""
    ) {
        self.video = video
        self.site = site
        self.lines = lines
        self.initialLineIndex = max(0, initialLineIndex)
        self.initialEpisodeIndex = max(0, initialEpisodeIndex)
        self.startPositionMs = max(0, startPositionMs)
        self.isLive = isLive
        self.isPrivate = isPrivate
        self.liveChannelName = liveChannelName
        self.directStreamURL = directStreamURL
        self.directHeaders = directHeaders
        self.demoPreviewMode = demoPreviewMode
        self.liveFlatChannels = liveFlatChannels
        self.liveChannelIndex = max(0, liveChannelIndex)
        self.liveEpgUrls = liveEpgUrls
        self.initialPresentationMode = initialPresentationMode
        self.aggregatedSources = aggregatedSources
        self.activeDepotIdentifier = activeDepotIdentifier
    }
}

// MARK: - Sleep Timer Mode

private enum CinemaSleepTimerMode: Equatable {
    case off
    case countdown(remainingSeconds: Int)
    case endOfEpisode

    var isActive: Bool {
        if case .off = self { return false }
        return true
    }
}

// MARK: - Cinema Player View Controller

public final class CinemaPlayerViewController: UIViewController,
    MarcoAvPlayerEngineDelegate,
    MarcoMpvMetalViewDelegate,
    UIGestureRecognizerDelegate
{
    // MARK: Dependencies & Context

    private var context: CinemaPlayerLaunchContext
    private let cmsClient: CmsClient
    private let storage: IOSStorageManager
    private let danmuService: DanmuService
    private let castService: CastService
    private let onPlaybackStateChanged: ((Int, Int, Int64, Int64) -> Void)?
    private let onReturnToMiniDetail: ((MarcoSharedPlaybackSession) -> Void)?

    private let playbackSession: MarcoSharedPlaybackSession
    private let receivedExternalSharedSession: Bool
    private var shouldPreserveSharedSessionOnDismiss = false

    public private(set) var presentationMode: CinemaPresentationMode

    private var lines: [CmsLine]
    private var currentLineIndex: Int
    private var currentEpisodeIndex: Int
    private var liveFlatChannels: [LiveChannel]
    private var currentLiveChannelIndex: Int
    private var liveEpgUrls: [String]
    private var currentLiveChannelName: String?
    private var currentLiveEpgSchedule: EpgChannelSchedule?
    private var liveEpgTask: Task<Void, Never>?
    private var liveEpgTimer: Timer?

    // MARK: Shared Dual Engines & Proxies

    private var avLayerView: MarcoAvPlayerLayerView { playbackSession.avLayerView }
    private var avEngine: MarcoAvPlayerEngine { playbackSession.avEngine }
    private var mpvMetalView: MarcoMpvMetalView { playbackSession.mpvMetalView }
    private var headerProxy: LocalHeaderProxyServer { playbackSession.headerProxy }
    private var rangeProxy: NetdiskRangeProxyServer { playbackSession.rangeProxy }

    private var activeOfflineHlsLease: OfflineHlsLease? {
        get { playbackSession.activeOfflineHlsLease }
        set { playbackSession.activeOfflineHlsLease = newValue }
    }
    private var activeHeaderProxySessionId: String? {
        get { playbackSession.activeHeaderProxySessionId }
        set { playbackSession.activeHeaderProxySessionId = newValue }
    }
    private var activeRangeProxyResourceId: String? {
        get { playbackSession.activeRangeProxyResourceId }
        set { playbackSession.activeRangeProxyResourceId = newValue }
    }
    private var activeDecoderTier: IosDecoderTier {
        get { playbackSession.activeDecoderTier }
        set { playbackSession.activeDecoderTier = newValue }
    }
    private var fallbackEscalator: SilentFallbackEscalator? {
        get { playbackSession.fallbackEscalator }
        set { playbackSession.fallbackEscalator = newValue }
    }

    private let danmakuView = DanmakuMetalLayerView()
    private var danmakuConstraints: [NSLayoutConstraint] = []
    private var danmakuTopConstraint: NSLayoutConstraint?
    private var subtitleConstraints: [NSLayoutConstraint] = []
    private let demoBackdropView = CinemaDemoBackdropView()

    private var activeEngineMode: IosPlaybackEngineMode = .avplayer
    private var activeAdaptivePlan: AdaptivePlaybackPlan?
    private var currentTrackSpec: MediaTrackSpec = MediaTrackSpec()
    private var currentResolvedURL: URL?
    private var currentOriginalStreamURL: String = ""
    private var currentResolvedHeaders: [String: String] = [:]
    private var currentResolutionBadge: String = ""
    private var hasSniffedFallbackForCurrentLoad = false
    private var isEscalatingSilently = false

    // MARK: Playback & Settings State

    private var isPlaying = false
    private var isBuffering = false
    private var isScrubbing = false
    private var scrubStartPositionMs: Int64 = 0
    private var currentPositionMs: Int64 = 0
    private var currentDurationMs: Int64 = 0
    private var currentBufferedMs: Int64 = 0
    private var currentRate: Float = 1.0
    private var aspectMode: MarcoVideoAspectMode = .fit
    private var anime4kEnabled = false
    private var vocalLoudness: VocalLoudnessPreset = .off
    private var hdrToneMapping: IosHdrToneMappingMode = .auto
    private var showRemainingTime = false
    private var alwaysShowClock = false
    private var danmuSettings = DanmuSettings()
    private var audioTracks: [MarcoMediaTrack] = []
    private var subtitleTracks: [MarcoMediaTrack] = []
    private var isSubtitleVisible = true
    private var lastSelectedSubtitleTrackId: String?
    private lazy var aiSubtitleRefiner = AiSubtitleRefinementService(aiService: AppStateStore.shared.aiService)
    private var originalExternalSubtitleRaw: String = ""
    private var originalSubtitleCues: [SubtitleCueItem] = []
    private var aiRefinedSubtitleCues: [SubtitleCueItem] = []
    private var activeSubtitleReport: SubtitleCompletenessReport?
    private var isUsingAiRefinedSubtitle: Bool = false
    private var isAiSubtitleOverwritingIncomplete: Bool = false
    private var isRefiningSubtitles: Bool = false
    private var aiSubtitleDisplayStyle: AiSubtitleDisplayStyle = .bilingualZhTop
    private var recentLiveSubtitleLines: [String] = []
    private var activeLiveCueRawKey: String = ""
    private var aiSubtitleTask: Task<Void, Never>?
    private var liveCueRefineTask: Task<Void, Never>?
    private var activeAiRefinedSrtTempUrl: URL?
    private var posterImageToken: PosterImageLoadToken?
    private var loadedPosterImage: UIImage?

    private var resolveTask: Task<Void, Never>?
    private var danmuTask: Task<Void, Never>?
    private var lastHistoryPersistTime: CFTimeInterval = 0
    private var isDismissing = false
    private var isReturningToMiniPortrait = false
    private var pendingPortraitReturnCompletion: (() -> Void)?
    private var pendingPortraitReturnFallbackWorkItem: DispatchWorkItem?
    private var thermalPowerObservers: [NSObjectProtocol] = []

    // Demo preview simulation
    private var demoTimer: Timer?
    private var demoSimulatedPosMs: Int64 = 504_000 // 08:24
    private let demoSimulatedDurationMs: Int64 = 2_520_000 // 42:00

    // MARK: HUD, Gesture & Overlay State

    private var isHudVisible = true
    private var isScreenLocked = false
    private var hudAutoHideWorkItem: DispatchWorkItem?
    private var toastHideWorkItem: DispatchWorkItem?
    public private(set) var preferredOrientationMask: UIInterfaceOrientationMask = .landscape

    private enum PanGestureAxis {
        case undecided
        case horizontalSeek
        case verticalBrightness
        case verticalVolume
    }

    private var panAxis: PanGestureAxis = .undecided
    private var panStartPositionMs: Int64 = 0
    private var panTargetPositionMs: Int64 = 0
    private var panStartBrightness: CGFloat = 0.5
    private var panStartVolume: Float = 0.5
    private var rateBeforeLongPress: Float?

    // Skip Intro / Outro State
    private var privateMemorySkipRecord: VideoSkipRecord?
    private var introHandledForEpisode = false
    private var outroHandledForEpisode = false
    private var skipCountdownTimer: Timer?
    private var skipCountdownRemainingSec = 0
    private var skipBannerKind: SkipBannerKind?

    private enum SkipBannerKind {
        case intro(targetMs: Int64)
        case outro
    }

    // Sleep Timer State
    private var sleepTimerMode: CinemaSleepTimerMode = .off
    private var sleepTickTimer: Timer?
    private var clockUpdateTimer: Timer?

    // MARK: UI Hierarchy

    private let portraitAmbientGlowView = AmbientGlowView()
    private let stageContainer = UIView()
    private let videoSurfaceHostView = UIView()
    private var stageTopConstraint: NSLayoutConstraint?
    private var stageHeightConstraint: NSLayoutConstraint?
    private let portraitSubtitleDanmakuDeck = UIView()
    private var portraitDeckConstraints: [NSLayoutConstraint] = []
    private let portraitToLandscapeButton = CinemaHudPillButton(
        title: "横屏全屏",
        symbolName: "arrow.up.left.and.arrow.down.right"
    )
    private var portraitBelowStageButtonConstraints: [NSLayoutConstraint] = []
    private var portraitOverlayButtonConstraints: [NSLayoutConstraint] = []
    private var lastAppliedPortraitStageSignature: String = ""
    private var isUsingPortraitHorizontalDeck = false
    private var pendingPortraitOrientationRequestUntil: CFTimeInterval = 0
    private var activePostureSnapshot: MarcoPostureSnapshot?

    private let gestureOverlayView = UIView()
    private let subtitleBackdropView = UIView()
    private let subtitleLabel = UILabel()
    private var subtitleBottomConstraint: NSLayoutConstraint?

    private let topScrimLayer = CAGradientLayer()
    private let bottomScrimLayer = CAGradientLayer()

    private let hudContainerView = CinemaHudPassthroughView()
    private let topHudContainer = UIView()
    private var topHudTopConstraint: NSLayoutConstraint?
    private var topHudLeadingConstraint: NSLayoutConstraint?
    private var topHudTrailingConstraint: NSLayoutConstraint?
    private var specBadgeTopConstraint: NSLayoutConstraint?
    private var centerTransportDefaultCenterYConstraint: NSLayoutConstraint?
    private var centerTransportTabletopCenterYConstraint: NSLayoutConstraint?
    private let bottomBarSurface = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 22, isInteractive: true)
    private var bottomBarLeadingConstraint: NSLayoutConstraint?
    private var bottomBarTrailingConstraint: NSLayoutConstraint?
    private var bottomBarBottomConstraint: NSLayoutConstraint?
    private var bottomBarTabletopMinTopConstraint: NSLayoutConstraint?

    // Duo Tabletop Inline Compact Cascading Route & Episode Selector Deck (strictly inside bottomDeckPaneRect)
    private let duoTabletopDeckAccessoryBar = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 18, isInteractive: true)
    private let tabletopDeckScrollView = UIScrollView()
    private let tabletopDeckStackView = UIStackView()
    private let tabletopBackButton = UIButton(type: .system)
    private let tabletopRouteButton = UIButton(type: .system)
    private let tabletopPrevEpisodeButton = UIButton(type: .system)
    private let tabletopEpisodesSheetButton = UIButton(type: .system)
    private let tabletopEpisodeChipsStack = UIStackView()
    private let tabletopNextEpisodeButton = UIButton(type: .system)
    private var tabletopDeckTopConstraint: NSLayoutConstraint?
    private var tabletopDeckLeadingConstraint: NSLayoutConstraint?
    private var tabletopDeckTrailingConstraint: NSLayoutConstraint?

    // Top bar floating borderless 2-row layout
    private let topPrimaryRow = UIView()
    private let backButtonGlass = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 20, isInteractive: true)
    private let closeButton = CinemaHudButton(symbolName: "chevron.backward", pointSize: 16, diameter: 40)
    private let topTitleRowStack = UIStackView()
    private let liveStationBadgeView = LiveStationBadgeView(cornerRadius: 7)
    private let titleLabel = UILabel()

    // Top-right Liquid Glass Capsule — STRICTLY 3 buttons (Download / Favorite / Unified Cast)
    private let topRightGlassCapsule = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 20, isInteractive: true)
    private let topRightControlsStack = UIStackView()
    private let topDownloadButton = CinemaHudButton(symbolName: "arrow.down.circle", pointSize: 15, diameter: 34)
    private let topFavoriteButton = CinemaHudButton(symbolName: "heart", pointSize: 15, diameter: 34)
    private let topCastButton = CinemaHudButton(symbolName: "tv.and.hifispeaker.fill", pointSize: 15, diameter: 34)

    // Row 2: High-contrast Decoded Spec Badge Bar
    private let specBadgeScrollView = UIScrollView()
    private let specBadgeStackView = UIStackView()
    private let livePulseBadgeView = CinemaLivePulseBadgeView()
    private let resolutionBadgePill = CinemaSpecBadgePill()
    private let dolbyBadgePill = CinemaSpecBadgePill()
    private let audioSpecBadgePill = CinemaSpecBadgePill()
    private let codecSpecBadgePill = CinemaSpecBadgePill()
    private let fpsSpecBadgePill = CinemaSpecBadgePill()
    private let strategyBadgeButton = CinemaStrategyBadgeButton()
    private let liveEpgInlinePill = CinemaSpecBadgePill()

    private var lastCompactHudLayout: Bool?

    // Center transport controls
    private let centerTransportStack = UIStackView()
    private let skipBackwardButton = CinemaHudButton(symbolName: "gobackward.15", pointSize: 22, diameter: 48)
    private let centerPlayPauseButton = CinemaCenterPlayButton()
    private let skipForwardButton = CinemaHudButton(symbolName: "goforward.15", pointSize: 22, diameter: 48)
    private let lockToggleButton = CinemaHudButton(symbolName: "lock.open", pointSize: 16, diameter: 44)
    private let bufferingContainer = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 20)
    private let bufferingIndicator = UIActivityIndicatorView(style: .medium)
    private let bufferingLabel = UILabel()

    // Bottom bar controls (Precision VOD scrubber + Live EPG deck)
    private let scrubberContainer = UIView()
    private let elapsedTimeLabel = UILabel()
    private let remainingTimeLabel = UILabel()
    private let bufferedProgressView = UIProgressView(progressViewStyle: .default)
    private let progressSlider = UISlider()
    private let scrubThumbHaloView = UIView()
    private var scrubThumbHaloCenterXConstraint: NSLayoutConstraint?
    private let scrubPreviewBubble = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 14)
    private let scrubPreviewLabel = UILabel()
    private var scrubPreviewCenterXConstraint: NSLayoutConstraint?

    private let liveEpgDeckView = UIView()
    private let liveEpgTitleLabel = UILabel()
    private let liveEpgTimeLabel = UILabel()
    private let epgProgressBar = UIProgressView(progressViewStyle: .default)

    private let bottomActionsScroll = UIScrollView()
    private let bottomActionsStack = UIStackView()
    private let bottomPlayPauseButton = CinemaHudButton(symbolName: "play.fill", pointSize: 13, diameter: 34)
    private let nextEpisodeButton = CinemaHudPillButton(title: "下一集", symbolName: "forward.end.fill")

    // Dynamic 14-item VOD toolbar buttons keyed by descriptor ID
    private var vodToolbarButtonsById: [String: CinemaHudPillButton] = [:]
    private var renderedVodToolbarItemIds: [String] = []

    // Live TV specific action controls
    private let linesButton = CinemaHudPillButton(title: "线路", symbolName: "square.3.stack.3d")
    private let prevChannelButton = CinemaHudPillButton(title: "上一台", symbolName: "backward.end.fill")
    private let nextChannelButton = CinemaHudPillButton(title: "下一台", symbolName: "forward.end.fill")
    private let channelListButton = CinemaHudPillButton(title: "频道列表", symbolName: "list.bullet")
    private let liveEpgSheetButton = CinemaHudPillButton(title: "节目单", symbolName: "calendar")
    private let liveAspectButton = CinemaHudPillButton(title: "适应屏幕", symbolName: "slider.horizontal.3")
    private let orientationButton = CinemaHudButton(symbolName: "rotate.right", pointSize: 14, diameter: 34)

    // Floating Pills & Banners
    private let gestureHudSurface = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 20)
    private let gestureHudIconView = UIImageView()
    private let gestureHudLabel = UILabel()
    private let gestureHudBarTrack = UIView()
    private let gestureHudBarFill = UIView()
    private var gestureHudBarFillWidthConstraint: NSLayoutConstraint?

    private let longPressPill = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 18)
    private let longPressLabel = UILabel()

    private let toastPill = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 18)
    private let toastLabel = UILabel()

    private let alwaysClockSurface = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 12)
    private let alwaysClockLabel = UILabel()

    private let skipBannerSurface = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 18, isInteractive: true)
    private let skipBannerLabel = UILabel()
    private let skipNowButton = UIButton(type: .system)
    private let skipCancelButton = UIButton(type: .system)

    private let sleepBannerSurface = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 18, isInteractive: true)
    private let sleepBannerLabel = UILabel()
    private let sleepExtendButton = UIButton(type: .system)
    private let sleepCancelButton = UIButton(type: .system)

    private let errorOverlaySurface = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 20, isInteractive: true)
    private let errorTitleLabel = UILabel()
    private let errorDetailLabel = UILabel()
    private let errorAuthActionButton = MarcoPrimaryButton(title: "扫码 / 授权登录", symbolName: "qrcode.viewfinder", appearance: .heroWhite)
    private let errorRetryButton = MarcoPrimaryButton(title: "重试播放", symbolName: "arrow.clockwise", appearance: .heroWhite)
    private let errorSwitchLineButton = MarcoSecondaryGlassButton(title: "切换线路", symbolName: "square.3.stack.3d", tone: .onDarkBackdrop)
    private var errorOverlayCenterXConstraint: NSLayoutConstraint?
    private var errorOverlayCenterYConstraint: NSLayoutConstraint?
    private var errorOverlayMaxWidthConstraint: NSLayoutConstraint?
    private var pendingNetdiskAuthIssue: (driveKey: String, isExpired: Bool, message: String)?
    private var pendingNetdiskAuthPriorCredential: String = ""

    // MARK: - Testing / QA Inspection Hooks

    public var currentPlayerPostureForTesting: MarcoDevicePosture {
        activePostureSnapshot?.posture ?? MarcoFormFactorPostureCoordinator.shared.snapshot(for: self).posture
    }

    public var subtitleBackdropFrameForTesting: CGRect {
        subtitleBackdropView.frame
    }

    public var stageContainerFrameForTesting: CGRect {
        stageContainer.frame
    }

    public var duoTabletopDeckAccessoryBarForTesting: UIView? {
        duoTabletopDeckAccessoryBar
    }

    public var topRightActionIdentifiersForTesting: [String] {
        topRightControlsStack.arrangedSubviews
            .filter { !$0.isHidden }
            .compactMap(\.accessibilityIdentifier)
    }

    public var renderedToolbarItemIdsForTesting: [String] {
        renderedVodToolbarItemIds
    }

    public var isPortraitCinemaModeForTesting: Bool {
        presentationMode == .portraitCinema
    }

    public var portraitVideoStageFrameForTesting: CGRect {
        stageContainer.frame
    }

    public var sharedPlaybackSessionIdentifierForTesting: ObjectIdentifier {
        ObjectIdentifier(playbackSession)
    }

    public func triggerBackButtonForTesting() {
        handleCloseTapped()
    }

    public var isScreenLockedForTesting: Bool {
        isScreenLocked
    }

    public var aspectModeForTesting: MarcoVideoAspectMode {
        aspectMode
    }

    public var isUsingPortraitHorizontalDeckForTesting: Bool {
        isUsingPortraitHorizontalDeck
    }

    public func applyAspectModeForTesting(_ mode: MarcoVideoAspectMode) {
        applyAspectMode(mode, showBannerToast: false)
    }

    public var isDanmakuEnabledForTesting: Bool {
        danmakuView.isDanmakuEnabled
    }

    public var isSubtitleVisibleForTesting: Bool {
        isSubtitleVisible
    }

    public var isPlayingForTesting: Bool {
        isPlaying
    }

    public var currentPositionMsForTesting: Int64 {
        currentPositionMs
    }

    public var lastGesturePillTextForTesting: String {
        gestureHudLabel.text ?? ""
    }

    public func doubleTapZoneMenuForTesting() -> UIMenu {
        makeDoubleTapZoneMenu()
    }

    @discardableResult
    public func presentCascadingRouteSheetForTesting() -> UIViewController {
        openCascadingRouteSheet(animated: false)
    }

    public var currentSiteKeyForTesting: String {
        context.site?.key ?? ""
    }

    public var currentDepotIdentifierForTesting: String {
        context.activeDepotIdentifier
    }

    // MARK: - Initializer

    public init(
        context: CinemaPlayerLaunchContext,
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        danmuService: DanmuService,
        castService: CastService,
        onPlaybackStateChanged: ((Int, Int, Int64, Int64) -> Void)? = nil,
        sharedSession: MarcoSharedPlaybackSession? = nil,
        initialPresentationMode: CinemaPresentationMode? = nil,
        onReturnToMiniDetail: ((MarcoSharedPlaybackSession) -> Void)? = nil
    ) {
        var resolvedContext = context
        if resolvedContext.aggregatedSources.isEmpty,
           let inheritedSources = sharedSession?.syncedAggregatedSources,
           !inheritedSources.isEmpty
        {
            resolvedContext.aggregatedSources = inheritedSources
        }
        if resolvedContext.activeDepotIdentifier.isEmpty,
           let inheritedDepot = sharedSession?.syncedActiveDepotIdentifier,
           !inheritedDepot.isEmpty
        {
            resolvedContext.activeDepotIdentifier = inheritedDepot
        }
        self.context = resolvedContext
        self.cmsClient = cmsClient
        self.storage = storage
        self.danmuService = danmuService
        self.castService = castService
        self.onPlaybackStateChanged = onPlaybackStateChanged
        self.onReturnToMiniDetail = onReturnToMiniDetail

        let resolvedLines = context.lines.isEmpty ? context.video.lines : context.lines
        self.lines = resolvedLines
        self.currentLineIndex = resolvedLines.isEmpty ? 0 : min(max(0, context.initialLineIndex), resolvedLines.count - 1)
        if !resolvedLines.isEmpty {
            let eps = resolvedLines[self.currentLineIndex].episodes
            self.currentEpisodeIndex = eps.isEmpty ? 0 : min(max(0, context.initialEpisodeIndex), eps.count - 1)
        } else {
            self.currentEpisodeIndex = 0
        }
        let resolvedLiveChannels = context.liveFlatChannels.isEmpty
            ? (sharedSession?.currentContext.liveFlatChannels ?? [])
            : context.liveFlatChannels
        let resolvedLiveChannelIndex = context.liveFlatChannels.isEmpty
            ? (sharedSession?.currentContext.liveChannelIndex ?? 0)
            : context.liveChannelIndex
        let resolvedLiveEpgUrls = context.liveEpgUrls.isEmpty
            ? (sharedSession?.currentContext.liveEpgUrls ?? [])
            : context.liveEpgUrls

        self.liveFlatChannels = resolvedLiveChannels
        self.currentLiveChannelIndex = resolvedLiveChannels.isEmpty
            ? 0
            : min(max(0, resolvedLiveChannelIndex), resolvedLiveChannels.count - 1)
        self.liveEpgUrls = resolvedLiveEpgUrls
        self.currentLiveChannelName = context.liveChannelName

        if let existing = sharedSession {
            self.playbackSession = existing
            self.receivedExternalSharedSession = true
        } else {
            self.playbackSession = MarcoSharedPlaybackSession(context: context)
            self.receivedExternalSharedSession = false
        }

        let resolvedMode = initialPresentationMode ?? context.initialPresentationMode
        self.presentationMode = resolvedMode
        let initialPosture = MarcoFormFactorPostureCoordinator.shared.effectiveOverride
        let isDuoUnfoldedOrTabletop = (
            initialPosture == .duoBookFolded
                || initialPosture == .duoTabletop
                || initialPosture == .duoInnerLandscape
                || initialPosture == .duoInnerPortrait
        )
        if UIDevice.current.userInterfaceIdiom == .pad || isDuoUnfoldedOrTabletop {
            self.preferredOrientationMask = .all
        } else {
            self.preferredOrientationMask = (resolvedMode == .portraitCinema) ? .portrait : .landscape
        }

        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true

        let liveInitialSnapshot = resolvedPostureSnapshot()
        if liveInitialSnapshot.isDuoTabletop
            || liveInitialSnapshot.isDuoBook
            || liveInitialSnapshot.isDuoInnerLandscape
            || liveInitialSnapshot.isDuoInnerPortrait
        {
            self.preferredOrientationMask = .all
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        resolveTask?.cancel()
        danmuTask?.cancel()
        liveEpgTask?.cancel()
        posterImageToken?.cancel()
        demoTimer?.invalidate()
        skipCountdownTimer?.invalidate()
        sleepTickTimer?.invalidate()
        clockUpdateTimer?.invalidate()
        liveEpgTimer?.invalidate()
        hudAutoHideWorkItem?.cancel()
        toastHideWorkItem?.cancel()
        pendingPortraitReturnFallbackWorkItem?.cancel()
        pendingPortraitReturnCompletion = nil
        for token in thermalPowerObservers {
            NotificationCenter.default.removeObserver(token)
        }
        NotificationCenter.default.removeObserver(self, name: .marcoDevicePostureDidChange, object: nil)
        if !shouldPreserveSharedSessionOnDismiss {
            let session = playbackSession
            Task { @MainActor in
                session.teardown()
            }
        }
    }

    // MARK: - View Controller Overrides

    public override var prefersStatusBarHidden: Bool {
        true
    }

    public override var prefersHomeIndicatorAutoHidden: Bool {
        !isHudVisible
    }

    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        preferredOrientationMask
    }

    public override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        preferredOrientationMask == .portrait ? .portrait : .landscapeRight
    }

    public override var shouldAutorotate: Bool {
        true
    }

    public override var canBecomeFirstResponder: Bool {
        true
    }

    public override var keyCommands: [UIKeyCommand]? {
        let specs: [(input: String, title: String, selector: Selector)] = [
            (" ", "播放 / 暂停", #selector(handleKeyTogglePlayPause)),
            (UIKeyCommand.inputLeftArrow, "快退 10 秒", #selector(handleKeySeekBackward)),
            (UIKeyCommand.inputRightArrow, "快进 10 秒", #selector(handleKeySeekForward)),
            (UIKeyCommand.inputUpArrow, "增大音量", #selector(handleKeyVolumeUp)),
            (UIKeyCommand.inputDownArrow, "减小音量", #selector(handleKeyVolumeDown)),
            (UIKeyCommand.inputEscape, "退出播放", #selector(handleKeyClose)),
            ("d", "开关弹幕", #selector(handleKeyToggleDanmaku)),
            ("e", "打开选集", #selector(handleKeyOpenEpisodes)),
        ]
        return specs.map { spec in
            let cmd = UIKeyCommand(input: spec.input, modifierFlags: [], action: spec.selector)
            cmd.discoverabilityTitle = spec.title
            if #available(iOS 15.0, *) {
                cmd.wantsPriorityOverSystemBehavior = true
            }
            return cmd
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black

        loadPreferencesSnapshot()
        buildHierarchy()
        installGestures()
        configureDelegates()
        installThermalAndPowerObservers()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDevicePostureDidChangeNotification(_:)),
            name: .marcoDevicePostureDidChange,
            object: nil
        )
        _ = resolvedPostureSnapshot()
        refreshFavoriteButtonAppearance()
        refreshMetadataLabels()
        rebuildMenus()
        updateResponsiveHudMetrics(force: true)
        applyPresentationModeAppearance(animated: false)
        loadPosterArtworkForNowPlaying()
        startClockTimerIfNeeded()

        if context.isLive {
            refreshLiveEpgForCurrentChannel()
            startLiveEpgTimer()
        }

        if adoptSharedSessionIfPossible() {
            scheduleHudAutoHide()
        } else {
            openCurrentEpisode(startPositionMs: context.startPositionMs)
            scheduleHudAutoHide()
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        if UIDevice.current.userInterfaceIdiom == .phone && !context.demoPreviewMode {
            requestDeviceOrientation(preferredOrientationMask)
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            updateResponsiveHudMetrics()
            updateStageLayoutForPresentationMode()
        }
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        if isReturningToMiniPortrait {
            let isNowPortrait = size.height >= size.width
            coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self = self else { return }
                if isNowPortrait {
                    let safeTop = self.view.safeAreaInsets.top
                    let miniHeight = floor(size.width * 9.0 / 16.0)
                    self.stageTopConstraint?.constant = safeTop
                    self.stageHeightConstraint?.constant = miniHeight
                    self.stageContainer.frame = CGRect(
                        x: 0,
                        y: safeTop,
                        width: size.width,
                        height: miniHeight
                    )
                    self.view.backgroundColor = UIColor.black.withAlphaComponent(0.01)
                    self.portraitAmbientGlowView.alpha = 0
                    self.view.layoutIfNeeded()
                }
            }, completion: { [weak self] _ in
                guard let self = self else { return }
                if self.isReturningToMiniPortrait && isNowPortrait {
                    self.completePendingPortraitMiniReturnIfNeeded()
                }
            })
            return
        }
        let transitionSnapshot = resolvedPostureSnapshot(overrideSize: size)
        if !transitionSnapshot.isDuoTabletop && size.width > size.height && presentationMode == .portraitCinema {
            normalizePresentationModeToLandscapeFullscreen(snapshot: transitionSnapshot)
        }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self else { return }
            self.updateStageLayoutForPresentationMode(force: true, overrideSize: size)
            self.applyHudVisibilityStateForCurrentPosture()
            self.updateScrimFramesForCurrentPosture()
            self.view.layoutIfNeeded()
        })
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !isReturningToMiniPortrait {
            let boundsSize = view.bounds.size
            if boundsSize.width > 1, boundsSize.height > 1, boundsSize.width > boundsSize.height {
                let snapshot = resolvedPostureSnapshot(overrideSize: boundsSize)
                let allowLandscapeNormalization = !context.demoPreviewMode
                    && (snapshot.isPad || CACurrentMediaTime() >= pendingPortraitOrientationRequestUntil)
                if !snapshot.isDuoTabletop && presentationMode == .portraitCinema && allowLandscapeNormalization {
                    normalizePresentationModeToLandscapeFullscreen(snapshot: snapshot)
                }
            }
        }
        updateResponsiveHudMetrics()
        updateStageLayoutForPresentationMode()
        updateScrimFramesForCurrentPosture()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            persistWatchHistoryIfAllowed(force: true)
            if shouldPreserveSharedSessionOnDismiss {
                cleanupLocalChromeWithoutStoppingSession()
            } else {
                teardownAllResources()
            }
        }
    }

    // MARK: - Preferences, Shared Session Handoff & Presentation Mode

    private func loadPreferencesSnapshot() {
        let prefs = storage.preferences()
        currentRate = Float(prefs.playSpeed)
        aspectMode = MarcoVideoAspectMode.fromPreference(prefs.defaultAspectMode)
        anime4kEnabled = prefs.anime4kLightweight
        vocalLoudness = prefs.vocalLoudness
        hdrToneMapping = prefs.hdrToneMapping
        activeEngineMode = prefs.preferredDecoderTier?.engineMode ?? prefs.iosEngineMode
        alwaysShowClock = prefs.playerAlwaysShowClock

        danmuSettings = storage.danmuSettings()
        danmakuView.applySettings(danmuSettings)
        danmakuView.isDanmakuEnabled = context.isLive ? false : (context.demoPreviewMode ? true : danmuSettings.enabled)

        avLayerView.setAspectMode(aspectMode)
        avEngine.setRate(currentRate)
        avEngine.setVocalLoudness(vocalLoudness)

        mpvMetalView.setAspectMode(aspectMode)
        mpvMetalView.setRate(currentRate)
        mpvMetalView.setVocalLoudness(vocalLoudness)
        mpvMetalView.setHdrToneMapping(hdrToneMapping)
        mpvMetalView.setAnime4kEnabled(anime4kEnabled)
    }

    private func configureDelegates() {
        avEngine.delegate = self
        avEngine.attach(to: avLayerView)
        avEngine.setSuppressNativeSubtitleRendering(true, allowNonText: true)
        mpvMetalView.delegate = self
    }

    /// Zero-black-screen, zero-reload handoff when expanding directly from Stage 2
    /// (`SplitMiniPlayerViewController`) or `LiveTvViewController`'s upper-half mini-player.
    private func adoptSharedSessionIfPossible() -> Bool {
        guard !context.demoPreviewMode, receivedExternalSharedSession else {
            return false
        }
        let targetEpUrl = currentEpisode()?.url ?? context.directStreamURL ?? ""
        guard playbackSession.matchesLoadedStream(
            siteKey: context.site?.key ?? "",
            lineIndex: currentLineIndex,
            episodeIndex: currentEpisodeIndex,
            episodeUrl: targetEpUrl
        ) else {
            return false
        }

        playbackSession.attachStage(to: videoSurfaceHostView)
        if playbackSession.isMuted {
            playbackSession.setMuted(false)
        }

        activeDecoderTier = playbackSession.activeDecoderTier
        activeHeaderProxySessionId = playbackSession.activeHeaderProxySessionId
        activeRangeProxyResourceId = playbackSession.activeRangeProxyResourceId
        activeOfflineHlsLease = playbackSession.activeOfflineHlsLease
        activeEngineMode = playbackSession.activeEngineMode
        activeAdaptivePlan = playbackSession.activeAdaptivePlan
        currentTrackSpec = playbackSession.activeTrackSpec
        currentResolvedURL = playbackSession.currentResolvedURL
        currentOriginalStreamURL = playbackSession.currentOriginalStreamURL
        currentResolvedHeaders = playbackSession.currentStreamHeaders
        currentResolutionBadge = playbackSession.currentResolutionBadge
        currentPositionMs = playbackSession.currentPositionMs
        currentDurationMs = playbackSession.currentDurationMs
        currentBufferedMs = playbackSession.currentBufferedMs
        isPlaying = playbackSession.isPlaying
        audioTracks = playbackSession.audioTracks
        subtitleTracks = playbackSession.subtitleTracks
        if let activeSub = subtitleTracks.first(where: { $0.isSelected }) {
            lastSelectedSubtitleTrackId = activeSub.id
            isSubtitleVisible = true
        }

        if fallbackEscalator == nil {
            fallbackEscalator = SilentFallbackEscalator(initialTier: activeDecoderTier)
        }

        let engineActuallyPlaying: Bool = (activeEngineMode == .avplayer)
            ? avEngine.state.isPlaying
            : mpvMetalView.isPlaying
        let engineActuallyBuffering: Bool = (activeEngineMode == .avplayer)
            ? avEngine.state.isBuffering
            : mpvMetalView.isBuffering
        if engineActuallyPlaying {
            isPlaying = true
            playbackSession.isPlaying = true
        }
        let liveBuffering = playbackSession.isBuffering && !isPlaying && engineActuallyBuffering
        playbackSession.isBuffering = liveBuffering

        demoBackdropView.isHidden = true
        setBufferingOverlay(
            visible: liveBuffering,
            text: liveBuffering ? (activeEngineMode == .mpv ? "libmpv 正在缓冲..." : "正在缓冲...") : nil
        )
        syncPlayPauseButtons(playing: isPlaying)
        updateScrubberUI()
        refreshMetadataLabels()
        updateSpecBadgesUI()
        rebuildMenus()
        _ = playbackSession.refreshNaturalVideoSize()
        updateStageLayoutForPresentationMode(force: true)

        if !context.isLive && danmuSettings.enabled {
            fetchDanmakuForCurrentEpisode()
        }
        return true
    }

    private func syncStateToSharedSession() {
        playbackSession.currentContext = context
        playbackSession.syncedSite = context.site
        playbackSession.syncedVideo = context.video
        playbackSession.syncedAggregatedSources = context.aggregatedSources
        playbackSession.syncedActiveDepotIdentifier = context.activeDepotIdentifier
        playbackSession.activeDecoderTier = activeDecoderTier
        playbackSession.activeEngineMode = activeEngineMode
        playbackSession.activeAdaptivePlan = activeAdaptivePlan
        playbackSession.currentLineIndex = currentLineIndex
        playbackSession.currentEpisodeIndex = currentEpisodeIndex
        playbackSession.currentPositionMs = currentPositionMs
        playbackSession.currentDurationMs = currentDurationMs
        playbackSession.currentBufferedMs = currentBufferedMs
        playbackSession.isPlaying = isPlaying
        playbackSession.isBuffering = isBuffering
        playbackSession.currentResolvedURL = currentResolvedURL
        playbackSession.currentOriginalStreamURL = currentOriginalStreamURL
        playbackSession.currentResolvedHeaders = currentResolvedHeaders
        playbackSession.currentResolutionBadge = currentResolutionBadge
        playbackSession.activeTrackSpec = currentTrackSpec
        playbackSession.audioTracks = audioTracks
        playbackSession.subtitleTracks = subtitleTracks
        _ = playbackSession.refreshNaturalVideoSize()
    }

    public func setPresentationMode(_ mode: CinemaPresentationMode, animated: Bool) {
        presentationMode = mode

        let idiom = UIDevice.current.userInterfaceIdiom
        let posture = activePostureSnapshot ?? resolvedPostureSnapshot()
        let allowsFreePostureOrientation = idiom == .pad
            || posture.isDuoBook
            || posture.isDuoTabletop
            || posture.isDuoInnerLandscape
            || posture.isDuoInnerPortrait
        if allowsFreePostureOrientation {
            preferredOrientationMask = .all
        } else {
            preferredOrientationMask = (mode == .portraitCinema) ? .portrait : .landscape
        }

        if mode == .portraitCinema && idiom == .phone && !allowsFreePostureOrientation && !context.demoPreviewMode {
            pendingPortraitOrientationRequestUntil = CACurrentMediaTime() + 0.6
        } else {
            pendingPortraitOrientationRequestUntil = 0
        }

        applyPresentationModeAppearance(animated: animated)

        if idiom == .phone && !allowsFreePostureOrientation && !context.demoPreviewMode {
            requestDeviceOrientation(preferredOrientationMask)
        }
    }

    private func normalizePresentationModeToLandscapeFullscreen(snapshot: MarcoPostureSnapshot) {
        presentationMode = .landscapeCinema
        pendingPortraitOrientationRequestUntil = 0

        let idiom = UIDevice.current.userInterfaceIdiom
        let allowsFreePostureOrientation = idiom == .pad
            || snapshot.isPad
            || snapshot.isDuoBook
            || snapshot.isDuoTabletop
            || snapshot.isDuoInnerLandscape
            || snapshot.isDuoInnerPortrait
        preferredOrientationMask = allowsFreePostureOrientation ? .all : .landscape

        portraitAmbientGlowView.isHidden = true
        portraitAmbientGlowView.alpha = 0
        portraitToLandscapeButton.isHidden = true
        portraitToLandscapeButton.alpha = 0
        if context.isLive {
            orientationButton.accessibilityLabel = "切换竖屏播放"
        }
        if let fsBtn = vodToolbarButtonsById["fullscreen"] {
            fsBtn.setContent(title: "竖屏影院", symbolName: "rectangle.portrait")
        }
    }

    private func shouldUsePortraitHorizontalDeck(
        snapshot: MarcoPostureSnapshot,
        effectiveSize: CGSize
    ) -> Bool {
        let resolvedSize = (effectiveSize.width > 1 && effectiveSize.height > 1)
            ? effectiveSize
            : snapshot.bounds.size
        let isViewportLandscape = resolvedSize.width > resolvedSize.height
        let isPortraitMode = (presentationMode == .portraitCinema)
        let verticalVideo = isVerticalSourceVideo()
        return !snapshot.isDuoTabletop
            && isPortraitMode
            && !verticalVideo
            && aspectMode == .fit
            && !isViewportLandscape
            && !snapshot.isPad
    }

    private func resolvedPostureSnapshot(overrideSize: CGSize? = nil) -> MarcoPostureSnapshot {
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(
            for: self,
            overrideSize: overrideSize
        )
        activePostureSnapshot = snapshot
        return snapshot
    }

    @objc private func handleDevicePostureDidChangeNotification(_ notification: Notification) {
        guard !isDismissing, isViewLoaded, view.window != nil else { return }
        if Thread.isMainThread {
            applyPostureUpdate(overrideSize: nil, force: true, animated: true)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isDismissing, self.isViewLoaded, self.view.window != nil else { return }
                self.applyPostureUpdate(overrideSize: nil, force: true, animated: true)
            }
        }
    }

    /// Zero-black-screen, zero-audio-drop posture layout refresh: ONLY adjusts Auto Layout constraints
    /// inside `layoutIfNeeded()`, NEVER re-opening `avEngine` or `mpvMetalView`.
    private func applyPostureUpdate(overrideSize: CGSize?, force: Bool, animated: Bool) {
        let applyChanges = {
            self.updateResponsiveHudMetrics(force: force)
            self.updateStageLayoutForPresentationMode(force: force, overrideSize: overrideSize)
            self.applyHudVisibilityStateForCurrentPosture()
            self.updateScrimFramesForCurrentPosture()
            self.view.layoutIfNeeded()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
                animations: applyChanges
            )
        } else {
            applyChanges()
        }
    }

    private func updateScrimFramesForCurrentPosture() {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let snapshot = activePostureSnapshot ?? resolvedPostureSnapshot()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if snapshot.isDuoTabletop {
            let topHeight = min(104.0, snapshot.topCinemaPaneRect.height * 0.42)
            topScrimLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0.0, topHeight))
            bottomScrimLayer.frame = .zero
        } else {
            let topHeight = min(184.0, bounds.height * 0.34)
            let bottomHeight = min(192.0, bounds.height * 0.38)
            topScrimLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: topHeight)
            bottomScrimLayer.frame = CGRect(
                x: 0,
                y: bounds.height - bottomHeight,
                width: bounds.width,
                height: bottomHeight
            )
        }
        CATransaction.commit()
    }

    private func applyPresentationModeAppearance(animated: Bool) {
        let isPortrait = (presentationMode == .portraitCinema)
        let isTabletop = (activePostureSnapshot ?? resolvedPostureSnapshot()).isDuoTabletop
        portraitAmbientGlowView.isHidden = !isPortrait || isTabletop
        portraitToLandscapeButton.isHidden = !isPortrait || isTabletop

        if context.isLive {
            topDownloadButton.isHidden = true
            topFavoriteButton.isHidden = true
            orientationButton.accessibilityLabel = isPortrait ? "切换横屏全屏" : "切换竖屏播放"
        }

        if let fsBtn = vodToolbarButtonsById["fullscreen"] {
            fsBtn.setContent(
                title: isPortrait ? "横屏全屏" : "竖屏影院",
                symbolName: isPortrait ? "arrow.up.left.and.arrow.down.right" : "rectangle.portrait"
            )
        }

        let applyLayout = {
            self.portraitAmbientGlowView.alpha = (isPortrait && !isTabletop) ? 1.0 : 0.0
            self.portraitToLandscapeButton.alpha = (isPortrait && !isTabletop) ? 1.0 : 0.0
            self.updateStageLayoutForPresentationMode(force: true)
            self.applyHudVisibilityStateForCurrentPosture()
            self.updateScrimFramesForCurrentPosture()
            self.view.layoutIfNeeded()
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
                animations: applyLayout
            )
        } else {
            applyLayout()
        }
    }

    private func requestDeviceOrientation(_ targetMask: UIInterfaceOrientationMask) {
        let processInfo = ProcessInfo.processInfo
        if processInfo.isiOSAppOnMac || processInfo.isMacCatalystApp {
            return
        }
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()

            let windowScene = view.window?.windowScene
                ?? presentingViewController?.view.window?.windowScene
                ?? UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first

            if let windowScene = windowScene {
                let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: targetMask)
                windowScene.requestGeometryUpdate(prefs) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        self.setNeedsUpdateOfSupportedInterfaceOrientations()
                        self.presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                        self.view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                    }
                }
            }
        } else {
            let value: Int
            if targetMask == .portrait {
                value = UIInterfaceOrientation.portrait.rawValue
            } else if targetMask == .landscapeLeft {
                value = UIInterfaceOrientation.landscapeLeft.rawValue
            } else {
                value = UIInterfaceOrientation.landscapeRight.rawValue
            }
            UIDevice.current.setValue(value, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    private func isVerticalSourceVideo() -> Bool {
        let natural = playbackSession.refreshNaturalVideoSize()
        if natural.width > 1 && natural.height > 1 {
            return natural.height > natural.width * 1.15
        }
        if currentTrackSpec.width > 0 && currentTrackSpec.height > 0 {
            return Double(currentTrackSpec.height) > Double(currentTrackSpec.width) * 1.15
        }
        return false
    }

    private func updateStageLayoutForPresentationMode(
        force: Bool = false,
        overrideSize: CGSize? = nil
    ) {
        let effectiveSize: CGSize = {
            if let overrideSize, overrideSize.width > 1, overrideSize.height > 1 {
                return overrideSize
            }
            return view.bounds.size
        }()
        guard effectiveSize.width > 1, effectiveSize.height > 1 else {
            _ = resolvedPostureSnapshot(overrideSize: overrideSize)
            return
        }

        if isReturningToMiniPortrait {
            let safeTop = view.safeAreaInsets.top
            let miniHeight = floor(effectiveSize.width * 9.0 / 16.0)
            isUsingPortraitHorizontalDeck = false
            stageTopConstraint?.constant = safeTop
            stageHeightConstraint?.constant = miniHeight
            bottomBarTabletopMinTopConstraint?.isActive = false
            duoTabletopDeckAccessoryBar.isHidden = true
            portraitSubtitleDanmakuDeck.isHidden = true
            portraitToLandscapeButton.isHidden = true
            stageContainer.layer.borderWidth = 0
            stageContainer.layer.borderColor = nil
            return
        }

        let snapshot = resolvedPostureSnapshot(overrideSize: effectiveSize)
        let safeTop = view.safeAreaInsets.top
        let safeBottom = view.safeAreaInsets.bottom
        let isDuoTabletop = snapshot.isDuoTabletop
        let isDuoDualCabin = snapshot.isDuoUnfoldedDualCabin
        let isPortraitMode = (presentationMode == .portraitCinema)
        let verticalVideo = isVerticalSourceVideo()
        let isViewportLandscape = effectiveSize.width > effectiveSize.height
        let usePortraitHorizontalDeck = !isDuoTabletop
            && isPortraitMode
            && !verticalVideo
            && aspectMode == .fit
            && !isViewportLandscape
            && !snapshot.isPad

        let signature = "\(Int(effectiveSize.width))x\(Int(effectiveSize.height))|\(Int(safeTop))|\(Int(safeBottom))|\(snapshot.posture.rawValue)|\(snapshot.partialFoldMode.rawValue)|\(isPortraitMode)|\(verticalVideo)|\(aspectMode.rawValue)|\(isHudVisible)|\(isScreenLocked)"
        if !force && signature == lastAppliedPortraitStageSignature {
            return
        }
        lastAppliedPortraitStageSignature = signature
        isUsingPortraitHorizontalDeck = usePortraitHorizontalDeck

        if isDuoTabletop {
            // Top-Bottom Tabletop Cinema Mode: top screen is 100% pure unobstructed video strictly
            // inside `snapshot.topCinemaPaneRect` (never touching horizontal fold crease).
            NSLayoutConstraint.deactivate(portraitDeckConstraints)
            NSLayoutConstraint.deactivate(portraitBelowStageButtonConstraints)
            NSLayoutConstraint.activate(portraitOverlayButtonConstraints)
            stageTopConstraint?.constant = snapshot.topCinemaPaneRect.minY
            stageHeightConstraint?.constant = max(1.0, snapshot.topCinemaPaneRect.height)
            portraitAmbientGlowView.isHidden = true
            portraitAmbientGlowView.alpha = 0
            portraitSubtitleDanmakuDeck.isHidden = true
            portraitToLandscapeButton.isHidden = true
            portraitToLandscapeButton.alpha = 0
            stageContainer.layer.borderWidth = 0
            stageContainer.layer.borderColor = nil
        } else if usePortraitHorizontalDeck {
            let idealHeight = round(effectiveSize.width * 9.0 / 16.0)
            let stageHeight = max(180.0, min(idealHeight, round(effectiveSize.height * 0.44)))
            let minTop = safeTop + 84.0
            let maxTop = max(minTop, effectiveSize.height - safeBottom - 236.0 - stageHeight)
            let goldenCenterTop = round(effectiveSize.height * 0.40 - stageHeight * 0.5)
            let clampedTop = min(max(goldenCenterTop, minTop), maxTop)

            stageTopConstraint?.constant = clampedTop
            stageHeightConstraint?.constant = stageHeight
            NSLayoutConstraint.deactivate(portraitOverlayButtonConstraints)
            NSLayoutConstraint.activate(portraitDeckConstraints)
            NSLayoutConstraint.activate(portraitBelowStageButtonConstraints)
            portraitAmbientGlowView.isHidden = false
            portraitAmbientGlowView.alpha = 1.0
            portraitSubtitleDanmakuDeck.isHidden = false
            portraitToLandscapeButton.isHidden = false
            portraitToLandscapeButton.alpha = 1.0
            stageContainer.layer.borderWidth = 0.5
            stageContainer.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        } else {
            NSLayoutConstraint.deactivate(portraitDeckConstraints)
            NSLayoutConstraint.deactivate(portraitBelowStageButtonConstraints)
            NSLayoutConstraint.activate(portraitOverlayButtonConstraints)
            stageTopConstraint?.constant = 0
            stageHeightConstraint?.constant = effectiveSize.height
            portraitAmbientGlowView.isHidden = !isPortraitMode
            portraitAmbientGlowView.alpha = isPortraitMode ? 1.0 : 0.0
            portraitSubtitleDanmakuDeck.isHidden = true
            portraitToLandscapeButton.isHidden = !isPortraitMode
            portraitToLandscapeButton.alpha = isPortraitMode ? 1.0 : 0.0
            stageContainer.layer.borderWidth = 0
            stageContainer.layer.borderColor = nil
        }

        // HUD horizontal margins & compact top chrome adaptation across Duo Book / Inner / Tabletop / Compact.
        let horizontalMargin: CGFloat = (isDuoDualCabin || isDuoTabletop)
            ? max(14.0, snapshot.horizontalContentMargin)
            : 14.0
        topHudLeadingConstraint?.constant = horizontalMargin
        topHudTrailingConstraint?.constant = -horizontalMargin
        bottomBarLeadingConstraint?.constant = horizontalMargin
        bottomBarTrailingConstraint?.constant = -horizontalMargin
        tabletopDeckLeadingConstraint?.constant = horizontalMargin
        tabletopDeckTrailingConstraint?.constant = -horizontalMargin
        topHudTopConstraint?.constant = isDuoTabletop ? 4.0 : 8.0
        specBadgeTopConstraint?.constant = isDuoTabletop ? 3.0 : 6.0

        // Dedicated bottom touch control console in Tabletop Mode (`top >= hingeOcclusionRect.maxY + 12`).
        if isDuoTabletop {
            let deckMinTop = max(snapshot.hingeOcclusionRect.maxY, snapshot.bottomDeckPaneRect.minY) + 12.0
            let accessoryBarHeight: CGFloat = 52.0
            tabletopDeckTopConstraint?.constant = deckMinTop
            duoTabletopDeckAccessoryBar.isHidden = false
            refreshDuoTabletopDeckAccessoryBar()

            let belowAccessoryMinTop = deckMinTop + accessoryBarHeight + 8.0
            bottomBarTabletopMinTopConstraint?.constant = belowAccessoryMinTop
            bottomBarTabletopMinTopConstraint?.isActive = true
            bottomBarBottomConstraint?.constant = -12.0

            let deckBottom = effectiveSize.height - safeBottom - 12.0
            let estimatedBottomBarH: CGFloat = 104.0
            let transportZoneTop = belowAccessoryMinTop + 4.0
            let transportZoneBottom = deckBottom - estimatedBottomBarH
            let transportZoneHeight = max(0.0, transportZoneBottom - transportZoneTop)
            centerTransportDefaultCenterYConstraint?.isActive = false
            if transportZoneHeight >= 58.0 {
                centerTransportTabletopCenterYConstraint?.constant = transportZoneTop + transportZoneHeight * 0.5
                centerTransportTabletopCenterYConstraint?.isActive = true
                centerTransportStack.isHidden = false
            } else {
                centerTransportTabletopCenterYConstraint?.constant = transportZoneTop + 28.0
                centerTransportTabletopCenterYConstraint?.isActive = true
                centerTransportStack.isHidden = true
            }
        } else {
            duoTabletopDeckAccessoryBar.isHidden = true
            bottomBarTabletopMinTopConstraint?.isActive = false
            bottomBarBottomConstraint?.constant = -10.0
            centerTransportTabletopCenterYConstraint?.isActive = false
            centerTransportDefaultCenterYConstraint?.isActive = true
            centerTransportStack.isHidden = false
        }

        // Hinge-safe error recovery card positioning in Duo Dual-Cabin (trailing pane) and Duo Tabletop (bottom deck).
        if isDuoDualCabin {
            let modalRect = snapshot.singlePaneModalRect
            errorOverlayCenterXConstraint?.constant = modalRect.midX - (effectiveSize.width * 0.5)
            errorOverlayCenterYConstraint?.constant = 0
            errorOverlayMaxWidthConstraint?.constant = min(360.0, max(200.0, modalRect.width - 16.0))
        } else if isDuoTabletop && snapshot.bottomDeckPaneRect.height >= 260.0 {
            let modalRect = snapshot.singlePaneModalRect
            errorOverlayCenterXConstraint?.constant = 0
            errorOverlayCenterYConstraint?.constant = modalRect.midY - (effectiveSize.height * 0.5)
            errorOverlayMaxWidthConstraint?.constant = min(360.0, max(240.0, modalRect.width))
        } else {
            errorOverlayCenterXConstraint?.constant = 0
            errorOverlayCenterYConstraint?.constant = 0
            errorOverlayMaxWidthConstraint?.constant = 360.0
        }

        reparentSubtitleAndDanmakuForPresentationMode(
            isPortraitHorizontalStage: usePortraitHorizontalDeck,
            snapshot: snapshot
        )
        applyHudVisibilityStateForCurrentPosture()
    }

    private func reparentSubtitleAndDanmakuForPresentationMode(
        isPortraitHorizontalStage: Bool,
        snapshot: MarcoPostureSnapshot? = nil
    ) {
        let resolvedSnapshot = snapshot ?? activePostureSnapshot ?? resolvedPostureSnapshot()

        // 1. Danmaku view placement: strictly below 16:9 stage in Portrait Cinema,
        //    and strictly bounded inside `stageContainer` (`topCinemaPaneRect`) in Tabletop / Landscape.
        let targetDanmakuHost: UIView = isPortraitHorizontalStage ? portraitSubtitleDanmakuDeck : stageContainer
        let targetDanmakuTop: CGFloat = isHudVisible ? (resolvedSnapshot.isDuoTabletop ? 58 : 88) : 12
        if danmakuView.superview !== targetDanmakuHost || danmakuConstraints.isEmpty {
            NSLayoutConstraint.deactivate(danmakuConstraints)
            danmakuConstraints.removeAll()
            danmakuTopConstraint = nil
            danmakuView.removeFromSuperview()
            danmakuView.translatesAutoresizingMaskIntoConstraints = false
            targetDanmakuHost.addSubview(danmakuView)

            if isPortraitHorizontalStage {
                let c = [
                    danmakuView.topAnchor.constraint(equalTo: portraitSubtitleDanmakuDeck.topAnchor, constant: 4),
                    danmakuView.leadingAnchor.constraint(equalTo: portraitSubtitleDanmakuDeck.leadingAnchor),
                    danmakuView.trailingAnchor.constraint(equalTo: portraitSubtitleDanmakuDeck.trailingAnchor),
                    danmakuView.bottomAnchor.constraint(equalTo: portraitSubtitleDanmakuDeck.bottomAnchor, constant: -4),
                ]
                danmakuConstraints = c
                NSLayoutConstraint.activate(c)
            } else {
                let topC = danmakuView.topAnchor.constraint(
                    equalTo: view.safeAreaLayoutGuide.topAnchor,
                    constant: targetDanmakuTop
                )
                topC.priority = UILayoutPriority(999)
                danmakuTopConstraint = topC
                let c = [
                    topC,
                    danmakuView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
                    danmakuView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
                    danmakuView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -8),
                ]
                danmakuConstraints = c
                NSLayoutConstraint.activate(c)
            }
        } else if !isPortraitHorizontalStage {
            danmakuTopConstraint?.constant = targetDanmakuTop
        }

        // 2. Subtitle pill placement: inside dedicated lower deck in Portrait Cinema;
        //    in Tabletop / Book / Landscape anchored strictly via `DuoPostureLayoutMath.subtitleSafeBottomOffset`
        //    so subtitles stay strictly inside `topCinemaPaneRect` above the horizontal fold crease.
        let targetSubHost: UIView = isPortraitHorizontalStage ? portraitSubtitleDanmakuDeck : view
        let safeBottomOffset = CGFloat(
            DuoPostureLayoutMath.subtitleSafeBottomOffset(
                for: resolvedSnapshot.metrics,
                safeAreaBottom: Double(view.safeAreaInsets.bottom),
                isHudVisible: isHudVisible
            )
        )
        if subtitleBackdropView.superview !== targetSubHost || subtitleConstraints.isEmpty {
            NSLayoutConstraint.deactivate(subtitleConstraints)
            subtitleConstraints.removeAll()
            subtitleBottomConstraint = nil
            subtitleBackdropView.removeFromSuperview()
            subtitleBackdropView.translatesAutoresizingMaskIntoConstraints = false
            if isPortraitHorizontalStage {
                portraitSubtitleDanmakuDeck.addSubview(subtitleBackdropView)
                let subBottom = subtitleBackdropView.bottomAnchor.constraint(
                    equalTo: portraitSubtitleDanmakuDeck.bottomAnchor,
                    constant: -10
                )
                subtitleBottomConstraint = subBottom
                let c = [
                    subtitleBackdropView.centerXAnchor.constraint(equalTo: portraitSubtitleDanmakuDeck.centerXAnchor),
                    subtitleBackdropView.widthAnchor.constraint(
                        lessThanOrEqualTo: portraitSubtitleDanmakuDeck.widthAnchor,
                        constant: -28
                    ),
                    subBottom,
                ]
                subtitleConstraints = c
                NSLayoutConstraint.activate(c)
            } else {
                view.insertSubview(subtitleBackdropView, belowSubview: hudContainerView)
                let subBottom = subtitleBackdropView.bottomAnchor.constraint(
                    equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                    constant: -safeBottomOffset
                )
                subtitleBottomConstraint = subBottom
                let c = [
                    subtitleBackdropView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                    subtitleBackdropView.widthAnchor.constraint(
                        lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor,
                        constant: -48
                    ),
                    subBottom,
                ]
                subtitleConstraints = c
                NSLayoutConstraint.activate(c)
            }
        } else if !isPortraitHorizontalStage {
            subtitleBottomConstraint?.constant = -safeBottomOffset
        }
    }

    // MARK: - UI Hierarchy Construction

    private func buildHierarchy() {
        // 0. Portrait Cinema Ambient Glow Layer (visible in `.portraitCinema`)
        portraitAmbientGlowView.translatesAutoresizingMaskIntoConstraints = false
        portraitAmbientGlowView.configureStudioRadialBackdrop(animated: false)
        portraitAmbientGlowView.isHidden = (presentationMode != .portraitCinema)
        view.addSubview(portraitAmbientGlowView)
        NSLayoutConstraint.activate([
            portraitAmbientGlowView.topAnchor.constraint(equalTo: view.topAnchor),
            portraitAmbientGlowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            portraitAmbientGlowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            portraitAmbientGlowView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // 1. Video stage container (Shared Session AVPlayerLayer + Metal libmpv + Demo Preview Stage)
        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.backgroundColor = .black
        stageContainer.clipsToBounds = true
        view.addSubview(stageContainer)

        let initialHeight = max(220.0, view.bounds.height > 0 ? view.bounds.height : UIScreen.main.bounds.height)
        let sTop = stageContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 0)
        let sHeight = stageContainer.heightAnchor.constraint(equalToConstant: initialHeight)
        stageTopConstraint = sTop
        stageHeightConstraint = sHeight

        NSLayoutConstraint.activate([
            sTop,
            stageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sHeight,
        ])

        videoSurfaceHostView.translatesAutoresizingMaskIntoConstraints = false
        videoSurfaceHostView.backgroundColor = .black
        stageContainer.addSubview(videoSurfaceHostView)
        NSLayoutConstraint.activate([
            videoSurfaceHostView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            videoSurfaceHostView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            videoSurfaceHostView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            videoSurfaceHostView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),
        ])
        playbackSession.attachStage(to: videoSurfaceHostView)

        demoBackdropView.translatesAutoresizingMaskIntoConstraints = false
        demoBackdropView.isHidden = !context.demoPreviewMode
        stageContainer.addSubview(demoBackdropView)
        NSLayoutConstraint.activate([
            demoBackdropView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            demoBackdropView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            demoBackdropView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            demoBackdropView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),
        ])

        // 2. Gesture capture overlay above video and beneath interactive HUD
        gestureOverlayView.translatesAutoresizingMaskIntoConstraints = false
        gestureOverlayView.backgroundColor = .clear
        view.addSubview(gestureOverlayView)
        NSLayoutConstraint.activate([
            gestureOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            gestureOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gestureOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gestureOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // 3. Dedicated Non-Overlapping Portrait Subtitle & Danmaku Deck (strictly below 16:9 stage)
        portraitSubtitleDanmakuDeck.translatesAutoresizingMaskIntoConstraints = false
        portraitSubtitleDanmakuDeck.backgroundColor = .clear
        portraitSubtitleDanmakuDeck.isUserInteractionEnabled = false
        portraitSubtitleDanmakuDeck.isHidden = true
        portraitSubtitleDanmakuDeck.accessibilityIdentifier = "marco.player.portrait_subtitle_danmaku_deck"
        view.addSubview(portraitSubtitleDanmakuDeck)

        // 4. Cinema subtitle overlay pill
        subtitleBackdropView.translatesAutoresizingMaskIntoConstraints = false
        subtitleBackdropView.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        subtitleBackdropView.applyContinuousCorners(10)
        subtitleBackdropView.isHidden = true
        subtitleBackdropView.isUserInteractionEnabled = false

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        subtitleLabel.textColor = .white
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 3
        subtitleLabel.shadowColor = UIColor.black.withAlphaComponent(0.85)
        subtitleLabel.shadowOffset = CGSize(width: 0, height: 1)
        subtitleBackdropView.addSubview(subtitleLabel)
        NSLayoutConstraint.activate([
            subtitleLabel.topAnchor.constraint(equalTo: subtitleBackdropView.topAnchor, constant: 6),
            subtitleLabel.bottomAnchor.constraint(equalTo: subtitleBackdropView.bottomAnchor, constant: -6),
            subtitleLabel.leadingAnchor.constraint(equalTo: subtitleBackdropView.leadingAnchor, constant: 14),
            subtitleLabel.trailingAnchor.constraint(equalTo: subtitleBackdropView.trailingAnchor, constant: -14),
        ])

        // 5. Soft Borderless Scrims & HUD Container
        topScrimLayer.colors = [
            UIColor.black.withAlphaComponent(0.74).cgColor,
            UIColor.black.withAlphaComponent(0.38).cgColor,
            UIColor.clear.cgColor,
        ]
        topScrimLayer.locations = [0.0, 0.56, 1.0]
        bottomScrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.42).cgColor,
            UIColor.black.withAlphaComponent(0.82).cgColor,
        ]
        bottomScrimLayer.locations = [0.0, 0.45, 1.0]

        hudContainerView.translatesAutoresizingMaskIntoConstraints = false
        hudContainerView.backgroundColor = .clear
        hudContainerView.layer.addSublayer(topScrimLayer)
        hudContainerView.layer.addSublayer(bottomScrimLayer)
        view.addSubview(hudContainerView)
        NSLayoutConstraint.activate([
            hudContainerView.topAnchor.constraint(equalTo: view.topAnchor),
            hudContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hudContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hudContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        buildTopHudBar()
        buildCenterTransportControls()
        buildBottomHudBar()
        buildFloatingOverlays()

        // Portrait Subtitle/Danmaku Deck sits strictly between stage bottom and bottom HUD bar
        // (activated ONLY in Portrait Cinema horizontal-video mode so Landscape Cinema bottomBarSurface is never pushed off-screen)
        let deckBottomEqual = portraitSubtitleDanmakuDeck.bottomAnchor.constraint(
            equalTo: bottomBarSurface.topAnchor,
            constant: -8
        )
        deckBottomEqual.priority = .defaultHigh
        portraitDeckConstraints = [
            portraitSubtitleDanmakuDeck.topAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: 46),
            portraitSubtitleDanmakuDeck.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            portraitSubtitleDanmakuDeck.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            deckBottomEqual,
            portraitSubtitleDanmakuDeck.bottomAnchor.constraint(lessThanOrEqualTo: bottomBarSurface.topAnchor, constant: -8),
        ]

        // Prominent "横屏全屏" Liquid Glass button docked cleanly below 16:9 stage in Portrait Cinema
        portraitToLandscapeButton.translatesAutoresizingMaskIntoConstraints = false
        portraitToLandscapeButton.accessibilityIdentifier = "marco.player.portrait_to_landscape_button"
        portraitToLandscapeButton.accessibilityLabel = "横屏全屏"
        portraitToLandscapeButton.isHidden = (presentationMode != .portraitCinema)
        portraitToLandscapeButton.addTarget(self, action: #selector(handlePortraitToLandscapeTapped), for: .touchUpInside)
        hudContainerView.addSubview(portraitToLandscapeButton)
        portraitBelowStageButtonConstraints = [
            portraitToLandscapeButton.topAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: 10),
            portraitToLandscapeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ]
        portraitOverlayButtonConstraints = [
            portraitToLandscapeButton.bottomAnchor.constraint(equalTo: bottomBarSurface.topAnchor, constant: -12),
            portraitToLandscapeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ]
        NSLayoutConstraint.activate(portraitOverlayButtonConstraints)

        danmakuView.isHidden = context.isLive
        reparentSubtitleAndDanmakuForPresentationMode(isPortraitHorizontalStage: false)
    }

    private var isCompactHudWidth: Bool {
        if traitCollection.horizontalSizeClass == .compact {
            return true
        }
        if traitCollection.horizontalSizeClass == .regular {
            return false
        }
        let width = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        return width < 520
    }

    private func buildTopHudBar() {
        topHudContainer.translatesAutoresizingMaskIntoConstraints = false
        topHudContainer.backgroundColor = .clear
        hudContainerView.addSubview(topHudContainer)

        topPrimaryRow.translatesAutoresizingMaskIntoConstraints = false
        topPrimaryRow.backgroundColor = .clear
        topHudContainer.addSubview(topPrimaryRow)

        // Row 1 Left: standalone circular 40x40 Liquid Glass Back button
        backButtonGlass.translatesAutoresizingMaskIntoConstraints = false
        topPrimaryRow.addSubview(backButtonGlass)

        closeButton.backgroundColor = .clear
        closeButton.accessibilityIdentifier = "marco.player.back_button"
        closeButton.accessibilityLabel = "返回"
        closeButton.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)
        backButtonGlass.contentView.addSubview(closeButton)

        // Row 1 Center: optional 28x28 LiveStationBadgeView + prominent 18.5pt bold title
        liveStationBadgeView.translatesAutoresizingMaskIntoConstraints = false
        liveStationBadgeView.isHidden = !context.isLive

        titleLabel.font = UIFont.systemFont(ofSize: 18.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.55
        titleLabel.layer.shadowRadius = 4
        titleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        topTitleRowStack.translatesAutoresizingMaskIntoConstraints = false
        topTitleRowStack.axis = .horizontal
        topTitleRowStack.alignment = .center
        topTitleRowStack.spacing = 8
        topTitleRowStack.addArrangedSubview(liveStationBadgeView)
        topTitleRowStack.addArrangedSubview(titleLabel)
        topTitleRowStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topTitleRowStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topPrimaryRow.addSubview(topTitleRowStack)

        // Row 1 Right: Liquid Glass Capsule with STRICTLY 3 buttons (Download / Favorite / Unified Cast)
        topRightGlassCapsule.translatesAutoresizingMaskIntoConstraints = false
        topRightGlassCapsule.accessibilityIdentifier = "marco.player.top_right_capsule"
        topPrimaryRow.addSubview(topRightGlassCapsule)

        topDownloadButton.backgroundColor = .clear
        topDownloadButton.accessibilityIdentifier = "marco.player.top.download"
        topDownloadButton.accessibilityLabel = "离线下载"
        topDownloadButton.addTarget(self, action: #selector(handleTopDownloadTapped), for: .touchUpInside)
        topDownloadButton.isHidden = context.isLive

        topFavoriteButton.backgroundColor = .clear
        topFavoriteButton.accessibilityIdentifier = "marco.player.top.favorite"
        topFavoriteButton.accessibilityLabel = "收藏"
        topFavoriteButton.addTarget(self, action: #selector(handleTopFavoriteTapped), for: .touchUpInside)
        topFavoriteButton.isHidden = context.isLive

        topCastButton.backgroundColor = .clear
        topCastButton.accessibilityIdentifier = "marco.player.top.cast"
        topCastButton.accessibilityLabel = "投屏"
        topCastButton.showsMenuAsPrimaryAction = true

        topRightControlsStack.translatesAutoresizingMaskIntoConstraints = false
        topRightControlsStack.axis = .horizontal
        topRightControlsStack.alignment = .center
        topRightControlsStack.distribution = .fill
        topRightControlsStack.spacing = 4
        topRightControlsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        topRightControlsStack.setContentHuggingPriority(.required, for: .horizontal)
        for item in [topDownloadButton, topFavoriteButton, topCastButton] {
            item.setContentCompressionResistancePriority(.required, for: .horizontal)
            item.setContentHuggingPriority(.required, for: .horizontal)
            topRightControlsStack.addArrangedSubview(item)
        }
        topRightGlassCapsule.contentView.addSubview(topRightControlsStack)

        // Row 2: High-contrast Decoded Spec Badge Bar directly beneath title
        specBadgeScrollView.translatesAutoresizingMaskIntoConstraints = false
        specBadgeScrollView.accessibilityIdentifier = "marco.player.spec_bar"
        specBadgeScrollView.showsHorizontalScrollIndicator = false
        specBadgeScrollView.alwaysBounceHorizontal = false
        specBadgeScrollView.clipsToBounds = true
        topHudContainer.addSubview(specBadgeScrollView)

        specBadgeStackView.translatesAutoresizingMaskIntoConstraints = false
        specBadgeStackView.axis = .horizontal
        specBadgeStackView.alignment = .center
        specBadgeStackView.spacing = 6
        specBadgeScrollView.addSubview(specBadgeStackView)

        resolutionBadgePill.accessibilityIdentifier = "marco.player.resolution_badge"
        dolbyBadgePill.accessibilityIdentifier = "marco.player.dolby_badge"
        strategyBadgeButton.accessibilityIdentifier = "marco.player.strategy_badge"
        strategyBadgeButton.showsMenuAsPrimaryAction = true

        livePulseBadgeView.isHidden = !context.isLive
        resolutionBadgePill.isHidden = true
        dolbyBadgePill.isHidden = true
        audioSpecBadgePill.isHidden = true
        codecSpecBadgePill.isHidden = true
        fpsSpecBadgePill.isHidden = true
        liveEpgInlinePill.isHidden = true

        for badge in [
            livePulseBadgeView,
            resolutionBadgePill,
            dolbyBadgePill,
            audioSpecBadgePill,
            codecSpecBadgePill,
            fpsSpecBadgePill,
            strategyBadgeButton,
            liveEpgInlinePill,
        ] {
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.setContentCompressionResistancePriority(.required, for: .horizontal)
            badge.setContentHuggingPriority(.required, for: .horizontal)
            specBadgeStackView.addArrangedSubview(badge)
        }

        let topHudTop = topHudContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
        let topHudLeading = topHudContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14)
        let topHudTrailing = topHudContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14)
        let specTop = specBadgeScrollView.topAnchor.constraint(equalTo: topPrimaryRow.bottomAnchor, constant: 6)
        topHudTopConstraint = topHudTop
        topHudLeadingConstraint = topHudLeading
        topHudTrailingConstraint = topHudTrailing
        specBadgeTopConstraint = specTop

        NSLayoutConstraint.activate([
            topHudTop,
            topHudLeading,
            topHudTrailing,

            topPrimaryRow.topAnchor.constraint(equalTo: topHudContainer.topAnchor),
            topPrimaryRow.leadingAnchor.constraint(equalTo: topHudContainer.leadingAnchor),
            topPrimaryRow.trailingAnchor.constraint(equalTo: topHudContainer.trailingAnchor),
            topPrimaryRow.heightAnchor.constraint(equalToConstant: 40),

            backButtonGlass.leadingAnchor.constraint(equalTo: topPrimaryRow.leadingAnchor),
            backButtonGlass.centerYAnchor.constraint(equalTo: topPrimaryRow.centerYAnchor),
            backButtonGlass.widthAnchor.constraint(equalToConstant: 40),
            backButtonGlass.heightAnchor.constraint(equalToConstant: 40),

            closeButton.centerXAnchor.constraint(equalTo: backButtonGlass.contentView.centerXAnchor),
            closeButton.centerYAnchor.constraint(equalTo: backButtonGlass.contentView.centerYAnchor),

            liveStationBadgeView.widthAnchor.constraint(equalToConstant: 28),
            liveStationBadgeView.heightAnchor.constraint(equalToConstant: 28),

            topRightGlassCapsule.trailingAnchor.constraint(equalTo: topPrimaryRow.trailingAnchor),
            topRightGlassCapsule.centerYAnchor.constraint(equalTo: topPrimaryRow.centerYAnchor),
            topRightGlassCapsule.heightAnchor.constraint(equalToConstant: 40),

            topRightControlsStack.leadingAnchor.constraint(equalTo: topRightGlassCapsule.contentView.leadingAnchor, constant: 6),
            topRightControlsStack.trailingAnchor.constraint(equalTo: topRightGlassCapsule.contentView.trailingAnchor, constant: -6),
            topRightControlsStack.centerYAnchor.constraint(equalTo: topRightGlassCapsule.contentView.centerYAnchor),

            topTitleRowStack.leadingAnchor.constraint(equalTo: backButtonGlass.trailingAnchor, constant: 10),
            topTitleRowStack.trailingAnchor.constraint(lessThanOrEqualTo: topRightGlassCapsule.leadingAnchor, constant: -10),
            topTitleRowStack.centerYAnchor.constraint(equalTo: topPrimaryRow.centerYAnchor),

            specTop,
            specBadgeScrollView.leadingAnchor.constraint(equalTo: topTitleRowStack.leadingAnchor),
            specBadgeScrollView.trailingAnchor.constraint(equalTo: topHudContainer.trailingAnchor),
            specBadgeScrollView.heightAnchor.constraint(equalToConstant: 24),
            specBadgeScrollView.bottomAnchor.constraint(equalTo: topHudContainer.bottomAnchor),

            specBadgeStackView.topAnchor.constraint(equalTo: specBadgeScrollView.contentLayoutGuide.topAnchor),
            specBadgeStackView.bottomAnchor.constraint(equalTo: specBadgeScrollView.contentLayoutGuide.bottomAnchor),
            specBadgeStackView.leadingAnchor.constraint(equalTo: specBadgeScrollView.contentLayoutGuide.leadingAnchor),
            specBadgeStackView.trailingAnchor.constraint(equalTo: specBadgeScrollView.contentLayoutGuide.trailingAnchor),
            specBadgeStackView.heightAnchor.constraint(equalTo: specBadgeScrollView.frameLayoutGuide.heightAnchor),
        ])

        updateSpecBadgesUI()
    }

    private func updateResponsiveHudMetrics(force: Bool = false) {
        let isCompact = isCompactHudWidth
        if !force && lastCompactHudLayout == isCompact {
            return
        }
        lastCompactHudLayout = isCompact
        topRightControlsStack.spacing = isCompact ? 3 : 6
        bottomActionsStack.spacing = isCompact ? 6 : 10

        for pill in vodToolbarButtonsById.values {
            pill.setCompactMode(isCompact)
        }
        for pill in [
            nextEpisodeButton,
            linesButton,
            prevChannelButton,
            nextChannelButton,
            channelListButton,
            liveEpgSheetButton,
            liveAspectButton,
            portraitToLandscapeButton,
        ] {
            pill.setCompactMode(isCompact)
        }
        updateEngineBadge(animated: false)
    }

    private func buildCenterTransportControls() {
        skipBackwardButton.addTarget(self, action: #selector(handleSkipBackward15), for: .touchUpInside)
        centerPlayPauseButton.addTarget(self, action: #selector(handlePlayPauseTapped), for: .touchUpInside)
        skipForwardButton.addTarget(self, action: #selector(handleSkipForward15), for: .touchUpInside)

        skipBackwardButton.isHidden = context.isLive
        skipForwardButton.isHidden = context.isLive

        centerTransportStack.translatesAutoresizingMaskIntoConstraints = false
        centerTransportStack.axis = .horizontal
        centerTransportStack.alignment = .center
        centerTransportStack.spacing = 34
        centerTransportStack.addArrangedSubview(skipBackwardButton)
        centerTransportStack.addArrangedSubview(centerPlayPauseButton)
        centerTransportStack.addArrangedSubview(skipForwardButton)
        hudContainerView.addSubview(centerTransportStack)

        let defaultCenterY = centerTransportStack.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor)
        let tabletopCenterY = centerTransportStack.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 0)
        tabletopCenterY.priority = UILayoutPriority(999)
        centerTransportDefaultCenterYConstraint = defaultCenterY
        centerTransportTabletopCenterYConstraint = tabletopCenterY

        NSLayoutConstraint.activate([
            centerTransportStack.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            defaultCenterY,
        ])

        // Lock button stays in `view` directly so it stays accessible even when `hudContainerView` is locked/hidden.
        lockToggleButton.translatesAutoresizingMaskIntoConstraints = false
        lockToggleButton.addTarget(self, action: #selector(handleLockToggleTapped), for: .touchUpInside)
        view.addSubview(lockToggleButton)
        NSLayoutConstraint.activate([
            lockToggleButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            lockToggleButton.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
        ])

        // Buffering glass pill
        bufferingContainer.translatesAutoresizingMaskIntoConstraints = false
        bufferingContainer.isHidden = true
        bufferingContainer.isUserInteractionEnabled = false
        view.addSubview(bufferingContainer)

        bufferingIndicator.color = .white
        bufferingLabel.font = MarcoTypography.caption
        bufferingLabel.textColor = .white
        bufferingLabel.text = "正在加载..."

        let bufStack = UIStackView(arrangedSubviews: [bufferingIndicator, bufferingLabel])
        bufStack.translatesAutoresizingMaskIntoConstraints = false
        bufStack.axis = .horizontal
        bufStack.alignment = .center
        bufStack.spacing = 8
        bufferingContainer.contentView.addSubview(bufStack)
        NSLayoutConstraint.activate([
            bufStack.topAnchor.constraint(equalTo: bufferingContainer.contentView.topAnchor, constant: 8),
            bufStack.bottomAnchor.constraint(equalTo: bufferingContainer.contentView.bottomAnchor, constant: -8),
            bufStack.leadingAnchor.constraint(equalTo: bufferingContainer.contentView.leadingAnchor, constant: 14),
            bufStack.trailingAnchor.constraint(equalTo: bufferingContainer.contentView.trailingAnchor, constant: -14),
            bufferingContainer.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            bufferingContainer.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor, constant: 60),
        ])
    }

    private func buildBottomHudBar() {
        bottomBarSurface.translatesAutoresizingMaskIntoConstraints = false
        hudContainerView.addSubview(bottomBarSurface)

        // Row 1 (VOD): Precision Timeline Progress Scrubber + Thumb Halo + Floating Preview Bubble
        scrubberContainer.translatesAutoresizingMaskIntoConstraints = false
        elapsedTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        elapsedTimeLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold)
        elapsedTimeLabel.textColor = .white
        elapsedTimeLabel.text = "00:00"
        elapsedTimeLabel.textAlignment = .left

        remainingTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        remainingTimeLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold)
        remainingTimeLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        remainingTimeLabel.text = "00:00"
        remainingTimeLabel.textAlignment = .right
        remainingTimeLabel.isUserInteractionEnabled = true
        remainingTimeLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(handleToggleRemainingTimeDisplay))
        )

        bufferedProgressView.translatesAutoresizingMaskIntoConstraints = false
        bufferedProgressView.progressTintColor = UIColor.white.withAlphaComponent(0.35)
        bufferedProgressView.trackTintColor = UIColor.white.withAlphaComponent(0.16)
        bufferedProgressView.layer.cornerRadius = 2
        bufferedProgressView.clipsToBounds = true

        progressSlider.translatesAutoresizingMaskIntoConstraints = false
        progressSlider.minimumValue = 0
        progressSlider.maximumValue = 1
        progressSlider.minimumTrackTintColor = .white
        progressSlider.maximumTrackTintColor = .clear
        progressSlider.setThumbImage(Self.makeScrubberThumbImage(diameter: 14), for: .normal)
        progressSlider.setThumbImage(Self.makeScrubberThumbImage(diameter: 18), for: .highlighted)
        progressSlider.addTarget(self, action: #selector(handleScrubberTouchDown), for: .touchDown)
        progressSlider.addTarget(self, action: #selector(handleScrubberValueChanged), for: .valueChanged)
        progressSlider.addTarget(self, action: #selector(handleScrubberTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        scrubThumbHaloView.translatesAutoresizingMaskIntoConstraints = false
        scrubThumbHaloView.backgroundColor = UIColor.white.withAlphaComponent(0.26)
        scrubThumbHaloView.layer.borderColor = UIColor.white.withAlphaComponent(0.82).cgColor
        scrubThumbHaloView.layer.borderWidth = 1.25
        scrubThumbHaloView.layer.cornerRadius = 15
        scrubThumbHaloView.isUserInteractionEnabled = false
        scrubThumbHaloView.isHidden = true
        scrubThumbHaloView.alpha = 0

        scrubberContainer.addSubview(elapsedTimeLabel)
        scrubberContainer.addSubview(bufferedProgressView)
        scrubberContainer.addSubview(scrubThumbHaloView)
        scrubberContainer.addSubview(progressSlider)
        scrubberContainer.addSubview(remainingTimeLabel)

        let haloCenterX = scrubThumbHaloView.centerXAnchor.constraint(equalTo: progressSlider.leadingAnchor, constant: 10)
        scrubThumbHaloCenterXConstraint = haloCenterX

        NSLayoutConstraint.activate([
            elapsedTimeLabel.leadingAnchor.constraint(equalTo: scrubberContainer.leadingAnchor),
            elapsedTimeLabel.centerYAnchor.constraint(equalTo: scrubberContainer.centerYAnchor),
            elapsedTimeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 46),

            remainingTimeLabel.trailingAnchor.constraint(equalTo: scrubberContainer.trailingAnchor),
            remainingTimeLabel.centerYAnchor.constraint(equalTo: scrubberContainer.centerYAnchor),
            remainingTimeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),

            progressSlider.leadingAnchor.constraint(equalTo: elapsedTimeLabel.trailingAnchor, constant: 10),
            progressSlider.trailingAnchor.constraint(equalTo: remainingTimeLabel.leadingAnchor, constant: -10),
            progressSlider.topAnchor.constraint(equalTo: scrubberContainer.topAnchor),
            progressSlider.bottomAnchor.constraint(equalTo: scrubberContainer.bottomAnchor),

            bufferedProgressView.leadingAnchor.constraint(equalTo: progressSlider.leadingAnchor, constant: 2),
            bufferedProgressView.trailingAnchor.constraint(equalTo: progressSlider.trailingAnchor, constant: -2),
            bufferedProgressView.centerYAnchor.constraint(equalTo: progressSlider.centerYAnchor),
            bufferedProgressView.heightAnchor.constraint(equalToConstant: 3.5),

            haloCenterX,
            scrubThumbHaloView.centerYAnchor.constraint(equalTo: progressSlider.centerYAnchor),
            scrubThumbHaloView.widthAnchor.constraint(equalToConstant: 30),
            scrubThumbHaloView.heightAnchor.constraint(equalToConstant: 30),
        ])

        // Floating Time Preview Bubble pinned cleanly above the active scrubber thumb
        scrubPreviewBubble.translatesAutoresizingMaskIntoConstraints = false
        scrubPreviewBubble.isUserInteractionEnabled = false
        scrubPreviewBubble.isHidden = true
        scrubPreviewBubble.alpha = 0
        scrubPreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        scrubPreviewLabel.font = MarcoTypography.monospacedDigits(size: 13, weight: .bold)
        scrubPreviewLabel.textColor = .white
        scrubPreviewLabel.textAlignment = .center
        scrubPreviewBubble.contentView.addSubview(scrubPreviewLabel)
        hudContainerView.addSubview(scrubPreviewBubble)

        NSLayoutConstraint.activate([
            scrubPreviewLabel.topAnchor.constraint(equalTo: scrubPreviewBubble.contentView.topAnchor, constant: 6),
            scrubPreviewLabel.bottomAnchor.constraint(equalTo: scrubPreviewBubble.contentView.bottomAnchor, constant: -6),
            scrubPreviewLabel.leadingAnchor.constraint(equalTo: scrubPreviewBubble.contentView.leadingAnchor, constant: 12),
            scrubPreviewLabel.trailingAnchor.constraint(equalTo: scrubPreviewBubble.contentView.trailingAnchor, constant: -12),
        ])

        // Row 1 (Live): EPG Current Program Name + Live Program Progress Bar
        liveEpgDeckView.translatesAutoresizingMaskIntoConstraints = false
        liveEpgTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        liveEpgTitleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        liveEpgTitleLabel.textColor = .white
        liveEpgTitleLabel.numberOfLines = 1
        liveEpgTitleLabel.lineBreakMode = .byTruncatingTail
        liveEpgTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        liveEpgTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        liveEpgTimeLabel.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .medium)
        liveEpgTimeLabel.textColor = UIColor.white.withAlphaComponent(0.74)
        liveEpgTimeLabel.textAlignment = .right
        liveEpgTimeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        liveEpgTimeLabel.setContentHuggingPriority(.required, for: .horizontal)

        epgProgressBar.translatesAutoresizingMaskIntoConstraints = false
        epgProgressBar.progressTintColor = MarcoColors.accentTint
        epgProgressBar.trackTintColor = UIColor.white.withAlphaComponent(0.20)
        epgProgressBar.layer.cornerRadius = 2
        epgProgressBar.clipsToBounds = true

        liveEpgDeckView.addSubview(liveEpgTitleLabel)
        liveEpgDeckView.addSubview(liveEpgTimeLabel)
        liveEpgDeckView.addSubview(epgProgressBar)
        NSLayoutConstraint.activate([
            liveEpgTitleLabel.topAnchor.constraint(equalTo: liveEpgDeckView.topAnchor),
            liveEpgTitleLabel.leadingAnchor.constraint(equalTo: liveEpgDeckView.leadingAnchor),
            liveEpgTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: liveEpgTimeLabel.leadingAnchor, constant: -8),

            liveEpgTimeLabel.centerYAnchor.constraint(equalTo: liveEpgTitleLabel.centerYAnchor),
            liveEpgTimeLabel.trailingAnchor.constraint(equalTo: liveEpgDeckView.trailingAnchor),

            epgProgressBar.topAnchor.constraint(equalTo: liveEpgTitleLabel.bottomAnchor, constant: 6),
            epgProgressBar.leadingAnchor.constraint(equalTo: liveEpgDeckView.leadingAnchor),
            epgProgressBar.trailingAnchor.constraint(equalTo: liveEpgDeckView.trailingAnchor),
            epgProgressBar.heightAnchor.constraint(equalToConstant: 3.5),
            epgProgressBar.bottomAnchor.constraint(equalTo: liveEpgDeckView.bottomAnchor),
        ])

        scrubberContainer.isHidden = context.isLive
        liveEpgDeckView.isHidden = true

        // Row 2: Action buttons (Live deck vs Dynamic 14-item customizable VOD deck)
        bottomPlayPauseButton.addTarget(self, action: #selector(handlePlayPauseTapped), for: .touchUpInside)
        nextEpisodeButton.addTarget(self, action: #selector(handleNextEpisodeTapped), for: .touchUpInside)

        linesButton.showsMenuAsPrimaryAction = true
        prevChannelButton.addTarget(self, action: #selector(handlePrevLiveChannelTapped), for: .touchUpInside)
        nextChannelButton.addTarget(self, action: #selector(handleNextLiveChannelTapped), for: .touchUpInside)
        channelListButton.addTarget(self, action: #selector(handleOpenLiveChannelPickerTapped), for: .touchUpInside)
        liveEpgSheetButton.addTarget(self, action: #selector(handleOpenLiveEpgSheetTapped), for: .touchUpInside)
        liveAspectButton.showsMenuAsPrimaryAction = true
        orientationButton.addTarget(self, action: #selector(handleOrientationToggleTapped), for: .touchUpInside)

        bottomActionsScroll.translatesAutoresizingMaskIntoConstraints = false
        bottomActionsScroll.showsHorizontalScrollIndicator = false
        bottomActionsScroll.alwaysBounceHorizontal = true
        bottomActionsScroll.clipsToBounds = true
        bottomActionsScroll.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)

        bottomActionsStack.translatesAutoresizingMaskIntoConstraints = false
        bottomActionsStack.axis = .horizontal
        bottomActionsStack.alignment = .center
        bottomActionsStack.distribution = .fill
        bottomActionsStack.spacing = isCompactHudWidth ? 6 : 10
        bottomActionsScroll.addSubview(bottomActionsStack)

        NSLayoutConstraint.activate([
            bottomActionsStack.topAnchor.constraint(equalTo: bottomActionsScroll.contentLayoutGuide.topAnchor),
            bottomActionsStack.bottomAnchor.constraint(equalTo: bottomActionsScroll.contentLayoutGuide.bottomAnchor),
            bottomActionsStack.leadingAnchor.constraint(equalTo: bottomActionsScroll.contentLayoutGuide.leadingAnchor),
            bottomActionsStack.trailingAnchor.constraint(equalTo: bottomActionsScroll.contentLayoutGuide.trailingAnchor),
            bottomActionsStack.heightAnchor.constraint(equalTo: bottomActionsScroll.frameLayoutGuide.heightAnchor),
            bottomActionsScroll.heightAnchor.constraint(equalToConstant: 38),
        ])

        if context.isLive {
            configureLiveBottomActions()
        } else {
            rebuildCustomizableBottomToolbar()
        }

        let bottomVStack = UIStackView(arrangedSubviews: [scrubberContainer, liveEpgDeckView, bottomActionsScroll])
        bottomVStack.translatesAutoresizingMaskIntoConstraints = false
        bottomVStack.axis = .vertical
        bottomVStack.spacing = 8
        bottomBarSurface.contentView.addSubview(bottomVStack)

        let previewCenterX = scrubPreviewBubble.centerXAnchor.constraint(equalTo: progressSlider.leadingAnchor, constant: 40)
        previewCenterX.priority = .defaultHigh
        scrubPreviewCenterXConstraint = previewCenterX

        let bottomLeading = bottomBarSurface.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14)
        let bottomTrailing = bottomBarSurface.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14)
        let bottomBottom = bottomBarSurface.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        bottomBottom.priority = UILayoutPriority(999)
        let tabletopMinTop = bottomBarSurface.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor, constant: 0)
        bottomBarLeadingConstraint = bottomLeading
        bottomBarTrailingConstraint = bottomTrailing
        bottomBarBottomConstraint = bottomBottom
        bottomBarTabletopMinTopConstraint = tabletopMinTop

        NSLayoutConstraint.activate([
            bottomVStack.topAnchor.constraint(equalTo: bottomBarSurface.contentView.topAnchor, constant: 10),
            bottomVStack.bottomAnchor.constraint(equalTo: bottomBarSurface.contentView.bottomAnchor, constant: -10),
            bottomVStack.leadingAnchor.constraint(equalTo: bottomBarSurface.contentView.leadingAnchor, constant: 14),
            bottomVStack.trailingAnchor.constraint(equalTo: bottomBarSurface.contentView.trailingAnchor, constant: -14),

            bottomLeading,
            bottomTrailing,
            bottomBottom,

            previewCenterX,
            scrubPreviewBubble.bottomAnchor.constraint(equalTo: bottomBarSurface.topAnchor, constant: -10),
            scrubPreviewBubble.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            scrubPreviewBubble.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
        ])

        buildDuoTabletopDeckAccessoryBar()

        refreshDanmakuButtonAppearance()
        refreshEpisodeNavigationVisibility()
        refreshLiveChannelControlsAvailability()
    }

    private func buildDuoTabletopDeckAccessoryBar() {
        duoTabletopDeckAccessoryBar.translatesAutoresizingMaskIntoConstraints = false
        duoTabletopDeckAccessoryBar.accessibilityIdentifier = "marco.player.tabletop_deck_accessory_bar"
        duoTabletopDeckAccessoryBar.overrideUserInterfaceStyle = .dark
        duoTabletopDeckAccessoryBar.isHidden = true
        duoTabletopDeckAccessoryBar.alpha = 0.0
        hudContainerView.addSubview(duoTabletopDeckAccessoryBar)

        tabletopDeckScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabletopDeckScrollView.showsHorizontalScrollIndicator = false
        tabletopDeckScrollView.alwaysBounceHorizontal = true
        tabletopDeckScrollView.clipsToBounds = true
        duoTabletopDeckAccessoryBar.contentView.addSubview(tabletopDeckScrollView)

        tabletopDeckStackView.translatesAutoresizingMaskIntoConstraints = false
        tabletopDeckStackView.axis = .horizontal
        tabletopDeckStackView.alignment = .center
        tabletopDeckStackView.spacing = 8
        tabletopDeckScrollView.addSubview(tabletopDeckStackView)

        styleTabletopDeckPillButton(
            tabletopBackButton,
            title: "退出",
            symbolName: "chevron.backward",
            accessibilityId: "marco.player.tabletop_back_button",
            accented: false
        )
        tabletopBackButton.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)

        styleTabletopDeckPillButton(
            tabletopRouteButton,
            title: "级联换源",
            symbolName: "slider.horizontal.3",
            accessibilityId: "marco.player.tabletop_route_pill",
            accented: true
        )
        tabletopRouteButton.addTarget(self, action: #selector(handleOpenCascadingRouteSheetTapped), for: .touchUpInside)

        styleTabletopDeckPillButton(
            tabletopPrevEpisodeButton,
            title: "上一集",
            symbolName: "backward.end.fill",
            accessibilityId: "marco.player.tabletop_prev_episode",
            accented: false
        )
        tabletopPrevEpisodeButton.addTarget(self, action: #selector(handlePreviousEpisodeTapped), for: .touchUpInside)

        styleTabletopDeckPillButton(
            tabletopEpisodesSheetButton,
            title: context.isLive ? "频道列表" : "选集",
            symbolName: context.isLive ? "tv" : "list.bullet",
            accessibilityId: "marco.player.tabletop_episodes_button",
            accented: false
        )
        if context.isLive {
            tabletopEpisodesSheetButton.addTarget(self, action: #selector(handleOpenLiveChannelPickerTapped), for: .touchUpInside)
        } else {
            tabletopEpisodesSheetButton.addTarget(self, action: #selector(handleEpisodesTapped), for: .touchUpInside)
        }

        tabletopEpisodeChipsStack.translatesAutoresizingMaskIntoConstraints = false
        tabletopEpisodeChipsStack.axis = .horizontal
        tabletopEpisodeChipsStack.alignment = .center
        tabletopEpisodeChipsStack.spacing = 6

        styleTabletopDeckPillButton(
            tabletopNextEpisodeButton,
            title: "下一集",
            symbolName: "forward.end.fill",
            accessibilityId: "marco.player.tabletop_next_episode",
            accented: false
        )
        tabletopNextEpisodeButton.addTarget(self, action: #selector(handleNextEpisodeTapped), for: .touchUpInside)

        tabletopDeckStackView.addArrangedSubview(tabletopBackButton)
        tabletopDeckStackView.addArrangedSubview(tabletopRouteButton)
        if !context.isLive {
            tabletopDeckStackView.addArrangedSubview(tabletopPrevEpisodeButton)
            tabletopDeckStackView.addArrangedSubview(tabletopEpisodesSheetButton)
            tabletopDeckStackView.addArrangedSubview(tabletopEpisodeChipsStack)
            tabletopDeckStackView.addArrangedSubview(tabletopNextEpisodeButton)
        } else {
            tabletopDeckStackView.addArrangedSubview(tabletopEpisodesSheetButton)
        }

        let deckTop = duoTabletopDeckAccessoryBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 432.0)
        deckTop.priority = UILayoutPriority(999)
        let deckLeading = duoTabletopDeckAccessoryBar.leadingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.leadingAnchor,
            constant: 14.0
        )
        let deckTrailing = duoTabletopDeckAccessoryBar.trailingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.trailingAnchor,
            constant: -14.0
        )
        tabletopDeckTopConstraint = deckTop
        tabletopDeckLeadingConstraint = deckLeading
        tabletopDeckTrailingConstraint = deckTrailing

        NSLayoutConstraint.activate([
            deckTop,
            deckLeading,
            deckTrailing,
            duoTabletopDeckAccessoryBar.heightAnchor.constraint(equalToConstant: 52.0),

            tabletopDeckScrollView.topAnchor.constraint(equalTo: duoTabletopDeckAccessoryBar.contentView.topAnchor, constant: 8),
            tabletopDeckScrollView.bottomAnchor.constraint(equalTo: duoTabletopDeckAccessoryBar.contentView.bottomAnchor, constant: -8),
            tabletopDeckScrollView.leadingAnchor.constraint(equalTo: duoTabletopDeckAccessoryBar.contentView.leadingAnchor, constant: 12),
            tabletopDeckScrollView.trailingAnchor.constraint(equalTo: duoTabletopDeckAccessoryBar.contentView.trailingAnchor, constant: -12),

            tabletopDeckStackView.topAnchor.constraint(equalTo: tabletopDeckScrollView.contentLayoutGuide.topAnchor),
            tabletopDeckStackView.bottomAnchor.constraint(equalTo: tabletopDeckScrollView.contentLayoutGuide.bottomAnchor),
            tabletopDeckStackView.leadingAnchor.constraint(equalTo: tabletopDeckScrollView.contentLayoutGuide.leadingAnchor),
            tabletopDeckStackView.trailingAnchor.constraint(equalTo: tabletopDeckScrollView.contentLayoutGuide.trailingAnchor),
            tabletopDeckStackView.heightAnchor.constraint(equalTo: tabletopDeckScrollView.frameLayoutGuide.heightAnchor),
        ])

        refreshDuoTabletopDeckAccessoryBar()
    }

    private func styleTabletopDeckPillButton(
        _ button: UIButton,
        title: String,
        symbolName: String,
        accessibilityId: String,
        accented: Bool
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = accessibilityId
        button.setTitle(title, for: .normal)
        button.setImage(
            MarcoSymbols.image(symbolName, pointSize: 12, weight: .semibold)?.withRenderingMode(.alwaysTemplate),
            for: .normal
        )
        button.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        button.tintColor = .white
        button.setTitleColor(.white, for: .normal)
        button.setTitleColor(UIColor.white.withAlphaComponent(0.45), for: .disabled)
        button.backgroundColor = accented
            ? MarcoColors.accentTint.withAlphaComponent(0.88)
            : UIColor.white.withAlphaComponent(0.14)
        button.layer.cornerCurve = .continuous
        button.layer.cornerRadius = 15.0
        button.layer.borderWidth = accented ? 0.0 : 0.5
        button.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        button.clipsToBounds = true
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 11, bottom: 0, right: 11)
        button.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 3)
        button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -2)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(equalToConstant: 32.0).isActive = true
    }

    private func refreshDuoTabletopDeckAccessoryBar() {
        let lineName = currentLine()?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let siteName = context.site?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let routeSummary: String = {
            if !lineName.isEmpty {
                let capped = lineName.count > 10 ? String(lineName.prefix(10)) + "…" : lineName
                return "换源 · \(capped)"
            }
            if !siteName.isEmpty {
                let capped = siteName.count > 10 ? String(siteName.prefix(10)) + "…" : siteName
                return "换源 · \(capped)"
            }
            return "级联换源"
        }()
        tabletopRouteButton.setTitle(routeSummary, for: .normal)

        guard !context.isLive else {
            tabletopEpisodesSheetButton.setTitle("频道列表", for: .normal)
            return
        }

        let episodes = currentLine()?.episodes ?? []
        let total = episodes.count
        let canPrev = hasPreviousEpisode()
        let canNext = hasNextEpisode()
        tabletopPrevEpisodeButton.isEnabled = canPrev
        tabletopPrevEpisodeButton.alpha = canPrev ? 1.0 : 0.45
        tabletopNextEpisodeButton.isEnabled = canNext
        tabletopNextEpisodeButton.alpha = canNext ? 1.0 : 0.45
        tabletopEpisodesSheetButton.isEnabled = total > 0
        tabletopEpisodesSheetButton.alpha = total > 0 ? 1.0 : 0.45
        tabletopEpisodesSheetButton.setTitle(
            total > 0 ? "选集 \(min(currentEpisodeIndex + 1, total))/\(total)" : "选集",
            for: .normal
        )

        for sub in tabletopEpisodeChipsStack.arrangedSubviews {
            tabletopEpisodeChipsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        guard total > 1 else {
            tabletopEpisodeChipsStack.isHidden = true
            return
        }
        tabletopEpisodeChipsStack.isHidden = false

        let windowSize = min(total, 6)
        let half = windowSize / 2
        let rawStart = max(0, currentEpisodeIndex - half)
        let start = min(rawStart, max(0, total - windowSize))
        let end = min(total, start + windowSize)

        for epIdx in start..<end {
            let isCurrent = epIdx == currentEpisodeIndex
            let ep = episodes[epIdx]
            let trimmedName = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let labelText: String = (!trimmedName.isEmpty && trimmedName.count <= 6)
                ? trimmedName
                : "第\(epIdx + 1)集"

            let chip = UIButton(type: .system)
            chip.translatesAutoresizingMaskIntoConstraints = false
            chip.accessibilityIdentifier = "marco.player.tabletop_episode_chip_\(epIdx)"
            chip.setTitle(labelText, for: .normal)
            chip.titleLabel?.font = MarcoTypography.monospacedDigits(size: 12.0, weight: isCurrent ? .bold : .semibold)
            chip.setTitleColor(.white, for: .normal)
            chip.backgroundColor = isCurrent
                ? MarcoColors.accentTint
                : UIColor.white.withAlphaComponent(0.12)
            chip.layer.cornerCurve = .continuous
            chip.layer.cornerRadius = 15.0
            chip.layer.borderWidth = isCurrent ? 0.0 : 0.5
            chip.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
            chip.clipsToBounds = true
            chip.contentEdgeInsets = UIEdgeInsets(top: 0, left: 11, bottom: 0, right: 11)
            chip.setContentHuggingPriority(.required, for: .horizontal)
            chip.setContentCompressionResistancePriority(.required, for: .horizontal)
            chip.heightAnchor.constraint(equalToConstant: 30.0).isActive = true
            chip.widthAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true
            chip.addAction(UIAction { [weak self] _ in
                guard let self = self, epIdx != self.currentEpisodeIndex else { return }
                MarcoHaptics.selection()
                self.switchToEpisode(index: epIdx, startPositionMs: 0)
            }, for: .touchUpInside)
            tabletopEpisodeChipsStack.addArrangedSubview(chip)
        }
    }

    private func configureLiveBottomActions() {
        for sub in bottomActionsStack.arrangedSubviews {
            bottomActionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        let controls: [UIView] = [
            prevChannelButton,
            nextChannelButton,
            channelListButton,
            linesButton,
            liveEpgSheetButton,
            liveAspectButton,
            orientationButton,
        ]
        for control in controls {
            control.isHidden = false
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
            control.setContentHuggingPriority(.required, for: .horizontal)
            bottomActionsStack.addArrangedSubview(control)
        }
    }

    private func rebuildCustomizableBottomToolbar() {
        guard !context.isLive else { return }
        for sub in bottomActionsStack.arrangedSubviews {
            bottomActionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        vodToolbarButtonsById.removeAll()

        let normalizedIds = PlaybackPreferences.normalizeToolbarItems(storage.preferences().iosPlayerToolbarItems)
        renderedVodToolbarItemIds = normalizedIds

        bottomPlayPauseButton.isHidden = false
        bottomPlayPauseButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        bottomPlayPauseButton.setContentHuggingPriority(.required, for: .horizontal)
        bottomActionsStack.addArrangedSubview(bottomPlayPauseButton)

        nextEpisodeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        nextEpisodeButton.setContentHuggingPriority(.required, for: .horizontal)
        bottomActionsStack.addArrangedSubview(nextEpisodeButton)

        let compact = isCompactHudWidth
        for id in normalizedIds {
            let btn = makeVodToolbarButton(for: id, compact: compact)
            vodToolbarButtonsById[id] = btn
            bottomActionsStack.addArrangedSubview(btn)
        }

        refreshEpisodeNavigationVisibility()
        refreshDanmakuButtonAppearance()
        rebuildMenus()
    }

    private func makeVodToolbarButton(for id: String, compact: Bool) -> CinemaHudPillButton {
        let meta = PlayerToolbarItemDescriptor.descriptor(for: id)
        let initialTitle: String
        let initialSymbol: String
        switch id {
        case "episodes":
            initialTitle = "选集"
            initialSymbol = "square.grid.2x2.fill"
        case "lines":
            initialTitle = currentLine()?.name ?? "线路"
            initialSymbol = "square.3.stack.3d"
        case "speed":
            initialTitle = Self.formatRate(currentRate)
            initialSymbol = "speedometer"
        case "engine":
            initialTitle = activeDecoderTier.shortLabel
            initialSymbol = "play.rectangle.fill"
        case "danmu_subtitle":
            initialTitle = danmakuView.isDanmakuEnabled ? "弹幕/字幕" : "弹幕关"
            initialSymbol = "captions.bubble.fill"
        case "aspect":
            initialTitle = aspectMode.displayTitle
            initialSymbol = "slider.horizontal.3"
        case "fullscreen":
            initialTitle = (presentationMode == .portraitCinema) ? "横屏全屏" : "竖屏影院"
            initialSymbol = (presentationMode == .portraitCinema) ? "arrow.up.left.and.arrow.down.right" : "rectangle.portrait"
        case "audio":
            initialTitle = "音轨"
            initialSymbol = "speaker.wave.2.fill"
        case "skip_intro_outro":
            initialTitle = "片头片尾"
            initialSymbol = "forward.end.alt.fill"
        case "loudness":
            initialTitle = vocalLoudness == .off ? "人声响度" : vocalLoudness.labelZh
            initialSymbol = "waveform.path.ecg"
        case "anime4k":
            initialTitle = anime4kEnabled ? "超分 开" : "超分画质"
            initialSymbol = "wand.and.stars"
        case "sleep_timer":
            initialTitle = sleepTimerMode.isActive ? "定时 开" : "定时关闭"
            initialSymbol = "moon.zzz.fill"
        case "pip":
            initialTitle = "画中画"
            initialSymbol = "pip"
        default:
            initialTitle = meta.title
            initialSymbol = meta.symbolName
        }

        let button = CinemaHudPillButton(title: initialTitle, symbolName: initialSymbol)
        button.accessibilityIdentifier = "marco.player.toolbar.\(id)"
        button.setCompactMode(compact)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)

        switch id {
        case "episodes":
            button.addTarget(self, action: #selector(handleEpisodesTapped), for: .touchUpInside)
        case "lines":
            button.showsMenuAsPrimaryAction = false
            button.addTarget(self, action: #selector(handleOpenCascadingRouteSheetTapped), for: .touchUpInside)
        case "fullscreen":
            button.addTarget(self, action: #selector(handleTogglePresentationModeTapped), for: .touchUpInside)
        case "anime4k":
            button.addTarget(self, action: #selector(handleToolbarAnime4kTapped), for: .touchUpInside)
        case "pip":
            button.addTarget(self, action: #selector(handlePipTapped), for: .touchUpInside)
        case "speed", "engine", "danmu_subtitle", "aspect", "audio", "skip_intro_outro", "loudness", "sleep_timer", "more":
            button.showsMenuAsPrimaryAction = true
        default:
            button.showsMenuAsPrimaryAction = true
        }
        return button
    }

    private func buildFloatingOverlays() {
        // 1. Gesture HUD Pill (Brightness / Volume / Seek Preview)
        gestureHudSurface.translatesAutoresizingMaskIntoConstraints = false
        gestureHudSurface.isHidden = true
        gestureHudSurface.isUserInteractionEnabled = false
        view.addSubview(gestureHudSurface)

        gestureHudIconView.translatesAutoresizingMaskIntoConstraints = false
        gestureHudIconView.tintColor = .white
        gestureHudIconView.contentMode = .scaleAspectFit

        gestureHudLabel.translatesAutoresizingMaskIntoConstraints = false
        gestureHudLabel.font = MarcoTypography.monospacedDigits(size: 14, weight: .semibold)
        gestureHudLabel.textColor = .white

        gestureHudBarTrack.translatesAutoresizingMaskIntoConstraints = false
        gestureHudBarTrack.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        gestureHudBarTrack.layer.cornerRadius = 2.5
        gestureHudBarTrack.clipsToBounds = true

        gestureHudBarFill.translatesAutoresizingMaskIntoConstraints = false
        gestureHudBarFill.backgroundColor = .white
        gestureHudBarFill.layer.cornerRadius = 2.5
        gestureHudBarTrack.addSubview(gestureHudBarFill)

        let fillWidth = gestureHudBarFill.widthAnchor.constraint(equalToConstant: 60)
        gestureHudBarFillWidthConstraint = fillWidth
        NSLayoutConstraint.activate([
            gestureHudBarFill.leadingAnchor.constraint(equalTo: gestureHudBarTrack.leadingAnchor),
            gestureHudBarFill.topAnchor.constraint(equalTo: gestureHudBarTrack.topAnchor),
            gestureHudBarFill.bottomAnchor.constraint(equalTo: gestureHudBarTrack.bottomAnchor),
            fillWidth,
            gestureHudBarTrack.widthAnchor.constraint(equalToConstant: 112),
            gestureHudBarTrack.heightAnchor.constraint(equalToConstant: 5),
            gestureHudIconView.widthAnchor.constraint(equalToConstant: 20),
            gestureHudIconView.heightAnchor.constraint(equalToConstant: 20),
        ])

        let gestureStack = UIStackView(arrangedSubviews: [gestureHudIconView, gestureHudLabel, gestureHudBarTrack])
        gestureStack.translatesAutoresizingMaskIntoConstraints = false
        gestureStack.axis = .horizontal
        gestureStack.alignment = .center
        gestureStack.spacing = 10
        gestureHudSurface.contentView.addSubview(gestureStack)
        NSLayoutConstraint.activate([
            gestureStack.topAnchor.constraint(equalTo: gestureHudSurface.contentView.topAnchor, constant: 10),
            gestureStack.bottomAnchor.constraint(equalTo: gestureHudSurface.contentView.bottomAnchor, constant: -10),
            gestureStack.leadingAnchor.constraint(equalTo: gestureHudSurface.contentView.leadingAnchor, constant: 16),
            gestureStack.trailingAnchor.constraint(equalTo: gestureHudSurface.contentView.trailingAnchor, constant: -16),
            gestureHudSurface.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            gestureHudSurface.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -72),
        ])

        // 2. Long-Press 2.0x Pill
        longPressPill.translatesAutoresizingMaskIntoConstraints = false
        longPressPill.isHidden = true
        longPressPill.isUserInteractionEnabled = false
        longPressLabel.translatesAutoresizingMaskIntoConstraints = false
        longPressLabel.font = MarcoTypography.badge
        longPressLabel.textColor = .white
        longPressLabel.text = "2.0x 倍速播放中"
        longPressPill.contentView.addSubview(longPressLabel)
        view.addSubview(longPressPill)
        NSLayoutConstraint.activate([
            longPressLabel.topAnchor.constraint(equalTo: longPressPill.contentView.topAnchor, constant: 7),
            longPressLabel.bottomAnchor.constraint(equalTo: longPressPill.contentView.bottomAnchor, constant: -7),
            longPressLabel.leadingAnchor.constraint(equalTo: longPressPill.contentView.leadingAnchor, constant: 14),
            longPressLabel.trailingAnchor.constraint(equalTo: longPressPill.contentView.trailingAnchor, constant: -14),
            longPressPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            longPressPill.topAnchor.constraint(equalTo: topHudContainer.bottomAnchor, constant: 12),
        ])

        // 3. Toast Pill
        toastPill.translatesAutoresizingMaskIntoConstraints = false
        toastPill.isHidden = true
        toastPill.isUserInteractionEnabled = false
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = MarcoTypography.caption
        toastLabel.textColor = .white
        toastLabel.numberOfLines = 2
        toastLabel.textAlignment = .center
        toastPill.contentView.addSubview(toastLabel)
        view.addSubview(toastPill)
        NSLayoutConstraint.activate([
            toastLabel.topAnchor.constraint(equalTo: toastPill.contentView.topAnchor, constant: 8),
            toastLabel.bottomAnchor.constraint(equalTo: toastPill.contentView.bottomAnchor, constant: -8),
            toastLabel.leadingAnchor.constraint(equalTo: toastPill.contentView.leadingAnchor, constant: 16),
            toastLabel.trailingAnchor.constraint(equalTo: toastPill.contentView.trailingAnchor, constant: -16),
            toastPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastPill.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, constant: -48),
            toastPill.topAnchor.constraint(equalTo: topHudContainer.bottomAnchor, constant: 12),
        ])

        // 4. 3s Cancellable Skip Intro / Outro Banner
        skipBannerSurface.translatesAutoresizingMaskIntoConstraints = false
        skipBannerSurface.isHidden = true
        skipBannerLabel.font = MarcoTypography.cardTitle
        skipBannerLabel.textColor = .white

        configureInlineBannerButton(skipNowButton, title: "立即跳过", primary: true)
        skipNowButton.addTarget(self, action: #selector(handleSkipBannerExecute), for: .touchUpInside)
        configureInlineBannerButton(skipCancelButton, title: "取消", primary: false)
        skipCancelButton.addTarget(self, action: #selector(handleSkipBannerCancel), for: .touchUpInside)

        let skipStack = UIStackView(arrangedSubviews: [skipBannerLabel, skipNowButton, skipCancelButton])
        skipStack.translatesAutoresizingMaskIntoConstraints = false
        skipStack.axis = .horizontal
        skipStack.alignment = .center
        skipStack.spacing = 10
        skipBannerSurface.contentView.addSubview(skipStack)
        view.addSubview(skipBannerSurface)
        NSLayoutConstraint.activate([
            skipStack.topAnchor.constraint(equalTo: skipBannerSurface.contentView.topAnchor, constant: 10),
            skipStack.bottomAnchor.constraint(equalTo: skipBannerSurface.contentView.bottomAnchor, constant: -10),
            skipStack.leadingAnchor.constraint(equalTo: skipBannerSurface.contentView.leadingAnchor, constant: 14),
            skipStack.trailingAnchor.constraint(equalTo: skipBannerSurface.contentView.trailingAnchor, constant: -12),
            skipBannerSurface.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
            skipBannerSurface.bottomAnchor.constraint(equalTo: bottomBarSurface.topAnchor, constant: -14),
        ])

        // 5. Sleep Timer 30s Pre-Expiry Warning Banner
        sleepBannerSurface.translatesAutoresizingMaskIntoConstraints = false
        sleepBannerSurface.isHidden = true
        sleepBannerLabel.font = MarcoTypography.cardTitle
        sleepBannerLabel.textColor = .white

        configureInlineBannerButton(sleepExtendButton, title: "+15分钟", primary: true)
        sleepExtendButton.addTarget(self, action: #selector(handleSleepTimerExtend15), for: .touchUpInside)
        configureInlineBannerButton(sleepCancelButton, title: "取消", primary: false)
        sleepCancelButton.addTarget(self, action: #selector(handleSleepTimerCancel), for: .touchUpInside)

        let sleepStack = UIStackView(arrangedSubviews: [sleepBannerLabel, sleepExtendButton, sleepCancelButton])
        sleepStack.translatesAutoresizingMaskIntoConstraints = false
        sleepStack.axis = .horizontal
        sleepStack.alignment = .center
        sleepStack.spacing = 10
        sleepBannerSurface.contentView.addSubview(sleepStack)
        view.addSubview(sleepBannerSurface)
        NSLayoutConstraint.activate([
            sleepStack.topAnchor.constraint(equalTo: sleepBannerSurface.contentView.topAnchor, constant: 10),
            sleepStack.bottomAnchor.constraint(equalTo: sleepBannerSurface.contentView.bottomAnchor, constant: -10),
            sleepStack.leadingAnchor.constraint(equalTo: sleepBannerSurface.contentView.leadingAnchor, constant: 14),
            sleepStack.trailingAnchor.constraint(equalTo: sleepBannerSurface.contentView.trailingAnchor, constant: -12),
            sleepBannerSurface.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sleepBannerSurface.topAnchor.constraint(equalTo: topHudContainer.bottomAnchor, constant: 12),
        ])

        // 6. Error Recovery Surface
        errorOverlaySurface.translatesAutoresizingMaskIntoConstraints = false
        errorOverlaySurface.isHidden = true
        errorTitleLabel.font = MarcoTypography.sectionHeader
        errorTitleLabel.textColor = .white
        errorTitleLabel.textAlignment = .center
        errorTitleLabel.text = "播放暂时遇到问题"

        errorDetailLabel.font = MarcoTypography.cardSubtitle
        errorDetailLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        errorDetailLabel.textAlignment = .center
        errorDetailLabel.numberOfLines = 3

        errorAuthActionButton.accessibilityIdentifier = "marco.player.netdisk_auth_button"
        errorAuthActionButton.isHidden = true
        errorAuthActionButton.addTarget(self, action: #selector(handleErrorAuthActionTapped), for: .touchUpInside)

        errorRetryButton.addTarget(self, action: #selector(handleErrorRetryTapped), for: .touchUpInside)
        errorSwitchLineButton.addTarget(self, action: #selector(handleErrorSwitchLineTapped), for: .touchUpInside)

        let errActions = UIStackView(arrangedSubviews: [errorRetryButton, errorSwitchLineButton])
        errActions.axis = .horizontal
        errActions.spacing = 12
        errActions.distribution = .fillEqually

        let errStack = UIStackView(arrangedSubviews: [errorTitleLabel, errorDetailLabel, errorAuthActionButton, errActions])
        errStack.translatesAutoresizingMaskIntoConstraints = false
        errStack.axis = .vertical
        errStack.spacing = 12
        errorOverlaySurface.contentView.addSubview(errStack)
        view.addSubview(errorOverlaySurface)

        let errCenterX = errorOverlaySurface.centerXAnchor.constraint(equalTo: view.centerXAnchor, constant: 0)
        errCenterX.priority = UILayoutPriority(999)
        let errCenterY = errorOverlaySurface.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 0)
        errCenterY.priority = UILayoutPriority(999)
        let errMaxWidth = errorOverlaySurface.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
        errorOverlayCenterXConstraint = errCenterX
        errorOverlayCenterYConstraint = errCenterY
        errorOverlayMaxWidthConstraint = errMaxWidth

        NSLayoutConstraint.activate([
            errStack.topAnchor.constraint(equalTo: errorOverlaySurface.contentView.topAnchor, constant: 20),
            errStack.bottomAnchor.constraint(equalTo: errorOverlaySurface.contentView.bottomAnchor, constant: -20),
            errStack.leadingAnchor.constraint(equalTo: errorOverlaySurface.contentView.leadingAnchor, constant: 20),
            errStack.trailingAnchor.constraint(equalTo: errorOverlaySurface.contentView.trailingAnchor, constant: -20),
            errCenterX,
            errCenterY,
            errMaxWidth,
            errorOverlaySurface.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            errorOverlaySurface.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
        ])

        // 7. Always-Visible System Clock Badge (shown inside safe area when main HUD is hidden)
        alwaysClockSurface.translatesAutoresizingMaskIntoConstraints = false
        alwaysClockSurface.isUserInteractionEnabled = false
        alwaysClockSurface.isHidden = !alwaysShowClock
        alwaysClockSurface.alpha = (alwaysShowClock && !isHudVisible) ? 0.82 : 0.0

        alwaysClockLabel.translatesAutoresizingMaskIntoConstraints = false
        alwaysClockLabel.font = MarcoTypography.monospacedDigits(size: 12, weight: .semibold)
        alwaysClockLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        alwaysClockSurface.contentView.addSubview(alwaysClockLabel)
        view.addSubview(alwaysClockSurface)
        NSLayoutConstraint.activate([
            alwaysClockLabel.topAnchor.constraint(equalTo: alwaysClockSurface.contentView.topAnchor, constant: 4),
            alwaysClockLabel.bottomAnchor.constraint(equalTo: alwaysClockSurface.contentView.bottomAnchor, constant: -4),
            alwaysClockLabel.leadingAnchor.constraint(equalTo: alwaysClockSurface.contentView.leadingAnchor, constant: 10),
            alwaysClockLabel.trailingAnchor.constraint(equalTo: alwaysClockSurface.contentView.trailingAnchor, constant: -10),
            alwaysClockSurface.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            alwaysClockSurface.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    private func configureInlineBannerButton(_ button: UIButton, title: String, primary: Bool) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = MarcoTypography.badge
        button.applyContinuousCorners(12)
        if primary {
            button.backgroundColor = .white
            button.setTitleColor(UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0), for: .normal)
        } else {
            button.backgroundColor = UIColor.white.withAlphaComponent(0.16)
            button.setTitleColor(.white, for: .normal)
        }
        if #available(iOS 15.0, *) {
            var attr = AttributedString(title)
            attr.font = MarcoTypography.badge
            var cfg = UIButton.Configuration.plain()
            cfg.attributedTitle = attr
            cfg.baseForegroundColor = primary ? UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0) : .white
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            button.configuration = cfg
        } else {
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        }
    }

    // MARK: - Gesture State Machine

    private func installGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = self

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        longPress.delegate = self

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePanGesture(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self

        gestureOverlayView.addGestureRecognizer(singleTap)
        gestureOverlayView.addGestureRecognizer(doubleTap)
        gestureOverlayView.addGestureRecognizer(longPress)
        gestureOverlayView.addGestureRecognizer(pan)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let touchedView = touch.view {
            if touchedView is UIControl || touchedView is AVRoutePickerView {
                return false
            }
            if touchedView.isDescendant(of: topHudContainer)
                || touchedView.isDescendant(of: bottomBarSurface)
                || touchedView.isDescendant(of: duoTabletopDeckAccessoryBar)
                || touchedView.isDescendant(of: portraitToLandscapeButton)
                || touchedView.isDescendant(of: skipBannerSurface)
                || touchedView.isDescendant(of: sleepBannerSurface)
                || touchedView.isDescendant(of: errorOverlaySurface)
            {
                return false
            }
        }
        return true
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        if isScreenLocked {
            flashLockButton()
            return
        }
        setHudVisible(!isHudVisible, animated: true)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: view)
        let width = max(1, view.bounds.width)
        let ratio = location.x / width
        let prefs = storage.preferences()
        let action: DoubleTapZoneAction
        if ratio < (1.0 / 3.0) {
            action = prefs.doubleTapLeftAction
        } else if ratio <= (2.0 / 3.0) {
            action = prefs.doubleTapCenterAction
        } else {
            action = prefs.doubleTapRightAction
        }

        if isScreenLocked {
            if action == .toggleScreenLock {
                performDoubleTapAction(action)
            } else {
                flashLockButton()
            }
            return
        }

        performDoubleTapAction(action)
    }

    public func performDoubleTapAction(_ action: DoubleTapZoneAction) {
        switch action {
        case .seekBackward10:
            guard !context.isLive else { return }
            seekRelative(deltaMs: -10_000)
            showTemporaryGesturePill(symbol: "gobackward.10", text: "-10秒", progress: nil)
            MarcoHaptics.light()

        case .seekBackward15:
            guard !context.isLive else { return }
            seekRelative(deltaMs: -15_000)
            showTemporaryGesturePill(symbol: "gobackward.15", text: "-15秒", progress: nil)
            MarcoHaptics.light()

        case .togglePlayPause:
            togglePlayPause()
            showTemporaryGesturePill(
                symbol: isPlaying ? "play.fill" : "pause.fill",
                text: isPlaying ? "播放" : "已暂停",
                progress: nil
            )
            MarcoHaptics.medium()

        case .seekForward10:
            guard !context.isLive else { return }
            seekRelative(deltaMs: 10_000)
            showTemporaryGesturePill(symbol: "goforward.10", text: "+10秒", progress: nil)
            MarcoHaptics.light()

        case .seekForward15:
            guard !context.isLive else { return }
            seekRelative(deltaMs: 15_000)
            showTemporaryGesturePill(symbol: "goforward.15", text: "+15秒", progress: nil)
            MarcoHaptics.light()

        case .cycleAspectRatio:
            let modes = MarcoVideoAspectMode.allCases
            let currentIdx = modes.firstIndex(of: aspectMode) ?? 0
            let nextMode = modes[(currentIdx + 1) % max(1, modes.count)]
            applyAspectMode(nextMode, showBannerToast: false)
            showTemporaryGesturePill(symbol: nextMode.symbolName, text: nextMode.displayTitle, progress: nil)
            MarcoHaptics.selection()

        case .toggleDanmu:
            guard !context.isLive else { return }
            let nextEnabled = !danmakuView.isDanmakuEnabled
            danmakuView.isDanmakuEnabled = nextEnabled
            danmuSettings.enabled = nextEnabled
            storage.saveDanmuSettings(danmuSettings)
            refreshDanmakuButtonAppearance()
            rebuildMenus()
            if nextEnabled && !context.demoPreviewMode {
                fetchDanmakuForCurrentEpisode()
            }
            showTemporaryGesturePill(
                symbol: nextEnabled ? "captions.bubble.fill" : "captions.bubble",
                text: nextEnabled ? "弹幕已开启" : "弹幕已关闭",
                progress: nil
            )
            MarcoHaptics.selection()

        case .toggleSubtitle:
            if !subtitleTracks.isEmpty {
                if let currentSelected = subtitleTracks.first(where: { $0.isSelected }) {
                    lastSelectedSubtitleTrackId = currentSelected.id
                    selectSubtitleTrack(nil, showBannerToast: false)
                } else {
                    let targetId = lastSelectedSubtitleTrackId.flatMap { savedId in
                        subtitleTracks.first(where: { $0.id == savedId })?.id
                    } ?? subtitleTracks.first?.id
                    selectSubtitleTrack(targetId, showBannerToast: false)
                }
            } else {
                isSubtitleVisible.toggle()
                if !isSubtitleVisible {
                    subtitleBackdropView.isHidden = true
                    subtitleLabel.text = nil
                }
            }
            showTemporaryGesturePill(
                symbol: isSubtitleVisible ? "captions.bubble.fill" : "captions.bubble",
                text: isSubtitleVisible ? "字幕已开启" : "字幕已关闭",
                progress: nil
            )
            MarcoHaptics.selection()

        case .nextEpisode:
            if !context.isLive {
                advanceToNextEpisode(autoTriggered: false)
                showTemporaryGesturePill(symbol: "forward.end.fill", text: "下一集", progress: nil)
                MarcoHaptics.light()
            } else {
                handleNextLiveChannelTapped()
                if liveFlatChannels.count > 1 {
                    showTemporaryGesturePill(symbol: "forward.end.fill", text: "下一台", progress: nil)
                }
            }

        case .toggleScreenLock:
            isScreenLocked.toggle()
            let symbol = isScreenLocked ? "lock.fill" : "lock.open"
            lockToggleButton.setSymbol(symbol, pointSize: 16)
            setHudVisible(!isScreenLocked, animated: true)
            showTemporaryGesturePill(
                symbol: symbol,
                text: isScreenLocked ? "已锁屏" : "已解锁",
                progress: nil
            )
            MarcoHaptics.medium()

        case .none:
            break
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard !isScreenLocked, !context.isLive else { return }
        switch recognizer.state {
        case .began:
            guard rateBeforeLongPress == nil else { return }
            rateBeforeLongPress = currentRate
            applyPlaybackRate(2.0, persist: false)
            longPressPill.isHidden = false
            longPressPill.alpha = 0
            UIView.animate(withDuration: 0.16) {
                self.longPressPill.alpha = 1
            }
            MarcoHaptics.medium()
        case .ended, .cancelled, .failed:
            if let original = rateBeforeLongPress {
                rateBeforeLongPress = nil
                applyPlaybackRate(original, persist: false)
            }
            UIView.animate(withDuration: 0.16, animations: {
                self.longPressPill.alpha = 0
            }) { _ in
                self.longPressPill.isHidden = true
            }
        default:
            break
        }
    }

    @objc private func handlePanGesture(_ recognizer: UIPanGestureRecognizer) {
        guard !isScreenLocked else { return }
        let translation = recognizer.translation(in: view)
        let location = recognizer.location(in: view)

        switch recognizer.state {
        case .began:
            panAxis = .undecided
            panStartPositionMs = currentPositionMs
            panTargetPositionMs = currentPositionMs
            panStartBrightness = UIScreen.main.brightness
            panStartVolume = avEngine.currentSystemVolume()

        case .changed:
            if panAxis == .undecided {
                let absX = abs(translation.x)
                let absY = abs(translation.y)
                guard max(absX, absY) >= 10 else { return }
                if absX > absY && !context.isLive && currentDurationMs > 0 {
                    panAxis = .horizontalSeek
                } else if absY >= absX {
                    panAxis = location.x < view.bounds.width * 0.5 ? .verticalBrightness : .verticalVolume
                } else {
                    return
                }
            }

            switch panAxis {
            case .horizontalSeek:
                let width = max(240.0, view.bounds.width)
                let maxSpanMs = min(Double(currentDurationMs), 180_000.0)
                let deltaMs = Int64((Double(translation.x / width) * maxSpanMs).rounded())
                panTargetPositionMs = min(max(0, panStartPositionMs + deltaMs), currentDurationMs)
                let sign = deltaMs >= 0 ? "+" : "-"
                let label = "\(Self.formatTime(ms: panTargetPositionMs))  (\(sign)\(Self.formatTime(ms: abs(deltaMs))))"
                let progress = currentDurationMs > 0 ? Float(panTargetPositionMs) / Float(currentDurationMs) : 0
                showGestureHud(
                    symbol: deltaMs >= 0 ? "goforward" : "gobackward",
                    text: label,
                    progress: progress
                )

            case .verticalBrightness:
                let height = max(220.0, view.bounds.height * 0.65)
                let nextBrightness = min(max(0.0, panStartBrightness - (translation.y / height)), 1.0)
                UIScreen.main.brightness = nextBrightness
                showGestureHud(
                    symbol: nextBrightness < 0.3 ? "sun.min.fill" : "sun.max.fill",
                    text: "\(Int((nextBrightness * 100).rounded()))%",
                    progress: Float(nextBrightness)
                )

            case .verticalVolume:
                let height = max(220.0, view.bounds.height * 0.65)
                let nextVol = Float(min(max(0.0, Double(panStartVolume) - Double(translation.y / height)), 1.0))
                let applied = avEngine.setSystemVolume(nextVol)
                showGestureHud(
                    symbol: applied <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    text: "\(Int((applied * 100).rounded()))%",
                    progress: applied
                )

            case .undecided:
                break
            }

        case .ended, .cancelled, .failed:
            if panAxis == .horizontalSeek {
                seekToPosition(ms: panTargetPositionMs)
            }
            panAxis = .undecided
            hideGestureHud()

        default:
            break
        }
    }

    private func showGestureHud(symbol: String, text: String, progress: Float?) {
        gestureHudIconView.image = MarcoSymbols.image(symbol, pointSize: 18, weight: .semibold)
        gestureHudLabel.text = text
        if let progress = progress {
            gestureHudBarTrack.isHidden = false
            gestureHudBarFillWidthConstraint?.constant = CGFloat(min(max(progress, 0), 1)) * 112.0
        } else {
            gestureHudBarTrack.isHidden = true
        }
        gestureHudSurface.isHidden = false
        gestureHudSurface.alpha = 1
    }

    private func showTemporaryGesturePill(symbol: String, text: String, progress: Float?) {
        showGestureHud(symbol: symbol, text: text, progress: progress)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self = self, self.panAxis == .undecided else { return }
            self.hideGestureHud()
        }
    }

    private func hideGestureHud() {
        UIView.animate(withDuration: 0.18, animations: {
            self.gestureHudSurface.alpha = 0
        }) { _ in
            if self.gestureHudSurface.alpha == 0 {
                self.gestureHudSurface.isHidden = true
            }
        }
    }

    // MARK: - Episode Loading & Dual-Engine Orchestration

    private func currentLine() -> CmsLine? {
        guard lines.indices.contains(currentLineIndex) else { return nil }
        return lines[currentLineIndex]
    }

    private func currentEpisode() -> CmsEpisode? {
        guard let line = currentLine(), line.episodes.indices.contains(currentEpisodeIndex) else { return nil }
        return line.episodes[currentEpisodeIndex]
    }

    private func openCurrentEpisode(startPositionMs: Int64) {
        resolveTask?.cancel()
        danmuTask?.cancel()
        aiSubtitleTask?.cancel()
        liveCueRefineTask?.cancel()
        dismissSkipBanner()
        errorOverlaySurface.isHidden = true
        errorAuthActionButton.isHidden = true
        pendingNetdiskAuthIssue = nil
        pendingNetdiskAuthPriorCredential = ""
        introHandledForEpisode = false
        outroHandledForEpisode = false
        hasSniffedFallbackForCurrentLoad = false
        isEscalatingSilently = false
        fallbackEscalator = nil
        playbackSession.isStreamLoaded = false
        playbackSession.loadedStreamKey = ""
        playbackSession.currentResolvedPlayback = nil
        currentOriginalStreamURL = ""
        currentTrackSpec = MediaTrackSpec()
        audioTracks = []
        subtitleTracks = []
        lastSelectedSubtitleTrackId = nil
        isSubtitleVisible = true
        originalExternalSubtitleRaw = ""
        originalSubtitleCues = []
        aiRefinedSubtitleCues = []
        activeSubtitleReport = nil
        isUsingAiRefinedSubtitle = false
        isAiSubtitleOverwritingIncomplete = false
        isRefiningSubtitles = false
        recentLiveSubtitleLines = []
        activeLiveCueRawKey = ""
        let aiCfg = storage.aiConfig()
        aiSubtitleDisplayStyle = aiCfg.subtitleDisplayStyle
        if aiCfg.enabled && aiCfg.subtitleTranslateEnabled && aiCfg.subtitleRefinementMode == .alwaysRefine && !context.isPrivate {
            isUsingAiRefinedSubtitle = true
        }
        subtitleBackdropView.isHidden = true
        subtitleLabel.text = nil
        currentPositionMs = max(0, startPositionMs)
        currentDurationMs = 0
        currentBufferedMs = 0

        refreshMetadataLabels()
        updateSpecBadgesUI()
        refreshEpisodeNavigationVisibility()
        refreshLiveChannelControlsAvailability()
        rebuildMenus()
        if !context.isLive && !context.demoPreviewMode {
            fetchEpisodeExternalSubtitlesIfNeeded()
        }

        if context.demoPreviewMode {
            startDemoPreviewPlayback(startPositionMs: startPositionMs)
            return
        }

        setBufferingOverlay(visible: true, text: "正在解析片源...")

        // Capture previous proxy leases WITHOUT revoking yet so takeOrAwaitPrewarmed liveness checks
        // never revoke a live lease out from under a same-episode handoff.
        let previousHeaderSid = activeHeaderProxySessionId
        let previousRangeRid = activeRangeProxyResourceId
        let previousOfflineLease = activeOfflineHlsLease
        activeHeaderProxySessionId = nil
        activeRangeProxyResourceId = nil
        activeOfflineHlsLease = nil

        let line = currentLine()
        let episode = currentEpisode()
        let directUrl = context.directStreamURL?.trimmingCharacters(in: .whitespacesAndNewlines)

        resolveTask = Task { [weak self] in
            guard let self = self else { return }
            var didRevokePreviousLeases = false
            do {
                var resolvedURL: URL
                var resolvedHeaders: [String: String]
                var originalUrlStr: String
                var badge: String
                var resolvedPlaybackObj: ResolvedPlayback?

                if let rawDirect = directUrl, !rawDirect.isEmpty {
                    let (url, hdrs) = try await self.prepareDirectStreamURL(rawDirect, headers: self.context.directHeaders)
                    resolvedURL = url
                    resolvedHeaders = hdrs
                    originalUrlStr = url.absoluteString
                    badge = self.context.isLive ? "LIVE" : ""
                } else if let site = self.context.site, let ep = episode {
                    let prewarmed = await PlaybackStreamPrewarmer.shared.takeOrAwaitPrewarmed(
                        siteKey: site.key,
                        lineId: line?.id ?? "",
                        episodeUrl: ep.url,
                        timeoutSeconds: 2.5,
                        headerProxy: self.headerProxy,
                        rangeProxy: self.rangeProxy
                    )
                    try Task.checkCancellation()
                    let resolved: ResolvedPlayback
                    if let hit = prewarmed {
                        resolved = hit
                    } else {
                        let configParses = AppStateStore.shared.config.parses
                        resolved = try await self.cmsClient.resolvePlayableStream(
                            site: site,
                            lineName: line?.name ?? "",
                            episode: ep,
                            parses: configParses,
                            storage: self.storage,
                            headerProxy: self.headerProxy,
                            rangeProxy: self.rangeProxy
                        )
                    }
                    try Task.checkCancellation()
                    resolvedPlaybackObj = resolved
                    self.activeHeaderProxySessionId = resolved.headerProxySessionId
                    self.activeRangeProxyResourceId = resolved.rangeProxyResourceId
                    resolvedURL = try await self.wrapOfflineHlsIfNeeded(url: resolved.playableUrl)
                    resolvedHeaders = resolved.headers
                    originalUrlStr = resolved.originalUrl
                    badge = resolved.resolutionBadge
                } else if let ep = episode, !ep.url.isEmpty {
                    let (url, hdrs) = try await self.prepareDirectStreamURL(ep.url, headers: ep.headers)
                    resolvedURL = url
                    resolvedHeaders = hdrs
                    originalUrlStr = url.absoluteString
                    badge = ""
                } else {
                    throw MarcoError.invalidFormat("当前剧集缺少可播放地址")
                }

                // Revoke ONLY previous leases whose IDs differ from the newly adopted ones.
                didRevokePreviousLeases = true
                self.revokePreviousProxyLeases(
                    headerSid: previousHeaderSid,
                    rangeRid: previousRangeRid,
                    offlineLease: previousOfflineLease,
                    keepingHeaderSid: self.activeHeaderProxySessionId,
                    keepingRangeRid: self.activeRangeProxyResourceId,
                    keepingOfflineLease: self.activeOfflineHlsLease
                )

                // Automatic headless WKWebView sniff when stream resolution yields a non-direct HTML/web page URL.
                if Self.isLikelyWebPageURL(originalUrlStr) {
                    self.hasSniffedFallbackForCurrentLoad = true
                    let candidates = self.buildWebSniffCandidates(
                        primaryUrl: originalUrlStr,
                        primaryHeaders: resolvedHeaders,
                        site: self.context.site,
                        episode: episode
                    )
                    if let sniffed = try await self.attemptHeadlessWebSniffFallback(candidates: candidates) {
                        resolvedURL = sniffed.url
                        resolvedHeaders = sniffed.headers
                        originalUrlStr = sniffed.originalUrl
                        if badge.isEmpty {
                            badge = NetdiskShareResolver.inferResolutionBadge(from: originalUrlStr, fallbackQuality: "auto")
                        }
                    } else if Self.isExplicitHtmlDocumentURL(originalUrlStr) {
                        throw MarcoError.invalidFormat("网页嗅探未发现可播放的视频流")
                    }
                }

                try Task.checkCancellation()
                await self.routeAndStartResolvedStream(
                    resolvedURL: resolvedURL,
                    originalUrlStr: originalUrlStr,
                    headers: resolvedHeaders,
                    badge: badge,
                    resolvedPlayback: resolvedPlaybackObj,
                    startPositionMs: startPositionMs
                )

                if !self.context.isLive && self.danmuSettings.enabled {
                    self.fetchDanmakuForCurrentEpisode()
                }
            } catch is CancellationError {
                if !didRevokePreviousLeases {
                    self.revokePreviousProxyLeases(
                        headerSid: previousHeaderSid,
                        rangeRid: previousRangeRid,
                        offlineLease: previousOfflineLease,
                        keepingHeaderSid: self.activeHeaderProxySessionId,
                        keepingRangeRid: self.activeRangeProxyResourceId,
                        keepingOfflineLease: self.activeOfflineHlsLease
                    )
                }
                return
            } catch {
                if !didRevokePreviousLeases {
                    didRevokePreviousLeases = true
                    self.revokePreviousProxyLeases(
                        headerSid: previousHeaderSid,
                        rangeRid: previousRangeRid,
                        offlineLease: previousOfflineLease,
                        keepingHeaderSid: self.activeHeaderProxySessionId,
                        keepingRangeRid: self.activeRangeProxyResourceId,
                        keepingOfflineLease: self.activeOfflineHlsLease
                    )
                }
                if let authIssue = error.marcoNetdiskAuthIssue {
                    if Task.isCancelled { return }
                    await MainActor.run {
                        self.setBufferingOverlay(visible: false, text: nil)
                        self.showNetdiskAuthError(authIssue)
                    }
                    return
                }
                // Automatic headless web sniffer fallback when resolvePlayableStream fails on a web-wrapped URL.
                if !self.hasSniffedFallbackForCurrentLoad {
                    let fallbackCandidates = self.buildWebSniffCandidates(
                        primaryUrl: directUrl ?? episode?.url ?? "",
                        primaryHeaders: LiveCatalogParser.mergeHeaders([
                            self.context.site?.headers ?? [:],
                            episode?.headers ?? [:],
                            self.context.directHeaders,
                        ]),
                        site: self.context.site,
                        episode: episode
                    )
                    if !fallbackCandidates.isEmpty {
                        self.hasSniffedFallbackForCurrentLoad = true
                        if let sniffed = try? await self.attemptHeadlessWebSniffFallback(candidates: fallbackCandidates),
                           !Task.isCancelled
                        {
                            let sniffBadge = self.context.isLive
                                ? "LIVE"
                                : NetdiskShareResolver.inferResolutionBadge(from: sniffed.originalUrl, fallbackQuality: "auto")
                            await self.routeAndStartResolvedStream(
                                resolvedURL: sniffed.url,
                                originalUrlStr: sniffed.originalUrl,
                                headers: sniffed.headers,
                                badge: sniffBadge,
                                resolvedPlayback: nil,
                                startPositionMs: startPositionMs
                            )
                            if !self.context.isLive && self.danmuSettings.enabled {
                                self.fetchDanmakuForCurrentEpisode()
                            }
                            return
                        }
                    }
                }
                if Task.isCancelled { return }
                await MainActor.run {
                    self.setBufferingOverlay(visible: false, text: nil)
                    self.showPlaybackError(error.localizedDescription)
                }
            }
        }
    }

    private func revokePreviousProxyLeases(
        headerSid: String?,
        rangeRid: String?,
        offlineLease: OfflineHlsLease?,
        keepingHeaderSid: String? = nil,
        keepingRangeRid: String? = nil,
        keepingOfflineLease: OfflineHlsLease? = nil
    ) {
        if let prevLease = offlineLease, prevLease !== keepingOfflineLease {
            prevLease.close()
        }
        if let prevSid = headerSid, !prevSid.isEmpty, prevSid != keepingHeaderSid {
            headerProxy.revokeSession(prevSid)
        }
        if let prevRid = rangeRid, !prevRid.isEmpty, prevRid != keepingRangeRid {
            let proxy = rangeProxy
            Task {
                await proxy.revokeResource(prevRid)
            }
        }
    }

    private static func isLoopbackHost(_ host: String?) -> Bool {
        guard let h = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !h.isEmpty else {
            return false
        }
        return h == "127.0.0.1" || h == "localhost" || h == "::1"
    }

    /// Unified unwrap helper for Tier 1 (AVPlayer direct), Tier 3 (libmpv Metal hardware),
    /// and Tier 4 (libmpv multi-core software): preserves active netdisk range proxy or offline
    /// HLS leases, otherwise always unwraps back to `currentOriginalStreamURL` + original headers
    /// and revokes any stale `LocalHeaderProxyServer` `<SID>`.
    private func unwrappedTargetForDirectOrMpv() -> (url: URL, headers: [String: String])? {
        if activeRangeProxyResourceId != nil || activeOfflineHlsLease != nil {
            guard let retained = currentResolvedURL else { return nil }
            return (retained, currentResolvedHeaders)
        }
        if let sid = activeHeaderProxySessionId {
            headerProxy.revokeSession(sid)
            activeHeaderProxySessionId = nil
        }
        let trimmedOriginal = currentOriginalStreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedOriginal.isEmpty, let directUrl = URL(string: trimmedOriginal) {
            return (directUrl, currentResolvedHeaders)
        }
        guard let fallback = currentResolvedURL else { return nil }
        return (fallback, currentResolvedHeaders)
    }

    /// Registers a fresh active `<SID>` on `headerProxy` from the original upstream HTTP(S) URL
    /// using cached `AppStateStore.shared.config.ads`, revoking any previous header-proxy session first.
    private func registerFreshProxyWashURL(
        from rawUrl: URL,
        headers: [String: String],
        allowInvalidCert: Bool = false
    ) async -> URL? {
        guard let scheme = rawUrl.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              !Self.isLoopbackHost(rawUrl.host)
        else {
            return nil
        }
        if let oldSid = activeHeaderProxySessionId {
            headerProxy.revokeSession(oldSid)
            activeHeaderProxySessionId = nil
        }
        let prefs = storage.preferences()
        let adHosts = AppStateStore.shared.config.ads
        if let (sid, proxied) = try? await headerProxy.registerStreamWithId(
            url: rawUrl,
            headers: headers,
            isLive: context.isLive,
            stripHlsAds: prefs.hlsAdStripEnabled,
            adHosts: adHosts,
            allowInvalidCert: allowInvalidCert
        ) {
            activeHeaderProxySessionId = sid
            return proxied
        }
        return nil
    }

    /// Runs 200ms first-packet magic-byte probe + deterministic 4-tier `StreamQualityAutoRouter`
    /// and starts playback on the optimal tier with ZERO user-facing toast.
    private func routeAndStartResolvedStream(
        resolvedURL: URL,
        originalUrlStr: String,
        headers: [String: String],
        badge: String,
        resolvedPlayback: ResolvedPlayback?,
        startPositionMs: Int64
    ) async {
        let effectiveOriginal = originalUrlStr.isEmpty ? resolvedURL.absoluteString : originalUrlStr
        let allowInvalidCert = resolvedPlayback?.allowInvalidCert ?? currentEpisode()?.allowInvalidCert ?? false
        let isProxiedNetdiskOrRange = (resolvedPlayback?.isProxied == true)
            || (resolvedPlayback?.rangeProxyResourceId != nil)
            || (activeRangeProxyResourceId != nil)
        var probeResult: StreamFirstPacketProbeResult?
        if !isProxiedNetdiskOrRange,
           let probeUrl = URL(string: effectiveOriginal),
           let scheme = probeUrl.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           !Self.isLoopbackHost(probeUrl.host)
        {
            probeResult = await StreamFirstPacketProbeResult.probeHead(
                url: probeUrl,
                headers: headers,
                timeoutMs: 200,
                allowInvalidCert: allowInvalidCert
            )
        }
        if Task.isCancelled { return }

        let prefs = storage.preferences()
        let hardware = DeviceHardwareProfile.current(
            maxPotentialEdrHeadroom: MarcoAvPlayerEngine.potentialEdrHeadroom()
        )
        let streamProfile = makeStreamFeatureProfile(for: effectiveOriginal, resolvedPlayback: resolvedPlayback)
        let decision = StreamQualityAutoRouter.route(
            stream: streamProfile,
            headers: headers,
            probe: probeResult,
            hardware: hardware,
            preferredTierOverride: prefs.preferredDecoderTier,
            preferredMode: prefs.iosEngineMode,
            preferredToneMapping: hdrToneMapping,
            vocalLoudness: vocalLoudness,
            mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable
        )

        self.currentOriginalStreamURL = effectiveOriginal
        self.currentResolvedHeaders = headers
        self.currentResolvedURL = resolvedURL

        var effectiveTier = decision.effectiveExecutionTier
        var effectiveEngine = decision.engineMode
        var effectivePlan = decision.adaptivePlan
        var finalPlayableURL = resolvedURL

        if decision.requiresProxyWash {
            if activeRangeProxyResourceId != nil
                || activeOfflineHlsLease != nil
                || (resolvedPlayback?.isProxied == true && Self.isLoopbackHost(resolvedURL.host))
            {
                finalPlayableURL = resolvedURL
            } else if let rawUpstream = URL(string: effectiveOriginal) ?? (Self.isLoopbackHost(resolvedURL.host) ? nil : resolvedURL),
                      let proxied = await registerFreshProxyWashURL(from: rawUpstream, headers: headers, allowInvalidCert: allowInvalidCert)
            {
                finalPlayableURL = proxied
            } else if MarcoMpvMetalView.isRuntimeAvailable,
                      let unwrapped = unwrappedTargetForDirectOrMpv()
            {
                effectiveTier = .mpvMetalHardware
                effectiveEngine = .mpv
                effectivePlan = buildAdaptivePlan(for: effectiveOriginal, tierOverride: .mpvMetalHardware)
                finalPlayableURL = unwrapped.url
            } else if let unwrapped = unwrappedTargetForDirectOrMpv() {
                // Clean fallback instead of stalling silently if proxy registration fails.
                finalPlayableURL = unwrapped.url
            }
        } else if resolvedPlayback?.isProxied == true,
                  Self.isLoopbackHost(resolvedURL.host),
                  activeRangeProxyResourceId != nil || activeOfflineHlsLease != nil || headers.isEmpty
        {
            finalPlayableURL = resolvedURL
        } else if let unwrapped = unwrappedTargetForDirectOrMpv() {
            // Tier 1 (without wash), Tier 3 (.mpvMetalHardware), and Tier 4 (.mpvMultiCoreSoftware)
            // ALWAYS unwrap back to direct upstream URL + headers and revoke any stale Tier-2 proxy session.
            finalPlayableURL = unwrapped.url
        }

        if Task.isCancelled { return }

        let chosenTier = effectiveTier
        let chosenEngine = effectiveEngine
        let chosenPlan = effectivePlan
        let chosenURL = finalPlayableURL

        await MainActor.run {
            self.playbackSession.currentResolvedPlayback = resolvedPlayback
            self.currentResolvedURL = chosenURL
            self.currentOriginalStreamURL = effectiveOriginal
            self.currentResolvedHeaders = headers
            self.currentResolutionBadge = badge
            self.activeDecoderTier = chosenTier
            self.activeAdaptivePlan = chosenPlan
            self.fallbackEscalator = SilentFallbackEscalator(initialTier: chosenTier)
            self.isEscalatingSilently = false

            let epUrl = self.currentEpisode()?.url ?? self.context.directStreamURL ?? effectiveOriginal
            self.playbackSession.loadedStreamKey = MarcoSharedPlaybackSession.makeStreamKey(
                siteKey: self.context.site?.key ?? "",
                lineIndex: self.currentLineIndex,
                episodeIndex: self.currentEpisodeIndex,
                episodeUrl: epUrl
            )
            self.playbackSession.isStreamLoaded = true
            self.playbackSession.configureEmbyReporter(
                for: resolvedPlayback?.embyPlaybackSession,
                startPositionMs: startPositionMs
            )

            self.refreshMetadataLabels()
            self.startPlayback(
                on: chosenEngine,
                url: chosenURL,
                headers: headers,
                startPositionMs: startPositionMs
            )
            if let resolved = resolvedPlayback, (!resolved.externalSubtitles.isEmpty || !resolved.subtitleUrls.isEmpty) {
                self.fetchEpisodeExternalSubtitlesIfNeeded()
            }
        }
    }

    private func buildWebSniffCandidates(
        primaryUrl: String,
        primaryHeaders: [String: String],
        site: CmsSite?,
        episode: CmsEpisode?
    ) -> [(url: String, headers: [String: String])] {
        var candidates: [(url: String, headers: [String: String])] = []
        var seen = Set<String>()

        func appendIfHttp(_ raw: String, headers: [String: String]) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let normalized = CmsParser.normalizeUrl(trimmed)
            guard let parsed = URL(string: normalized),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = parsed.host?.lowercased(),
                  !host.isEmpty,
                  host != "127.0.0.1",
                  host != "localhost",
                  host != "::1",
                  !Self.isLikelyDirectMediaURL(normalized),
                  seen.insert(normalized).inserted
            else {
                return
            }
            candidates.append((normalized, headers))
        }

        appendIfHttp(primaryUrl, headers: primaryHeaders)
        if let ep = episode, !ep.url.isEmpty {
            let epHeaders = LiveCatalogParser.mergeHeaders([site?.headers ?? [:], ep.headers])
            appendIfHttp(ep.url, headers: epHeaders)
            if let playBase = site?.playUrl.trimmingCharacters(in: .whitespacesAndNewlines),
               !playBase.isEmpty,
               let wrapped = Self.composeWebParseURL(base: playBase, target: ep.url)
            {
                appendIfHttp(wrapped, headers: epHeaders)
            }
            if candidates.count < 2 {
                let webParses = AppStateStore.shared.config.parses.filter { $0.type == 0 || $0.type == 2 }
                for parse in webParses where candidates.count < 2 {
                    if let wrapped = Self.composeWebParseURL(base: parse.url, target: ep.url) {
                        let parseHeaders = LiveCatalogParser.mergeHeaders([epHeaders, parse.headers])
                        appendIfHttp(wrapped, headers: parseHeaders)
                    }
                }
            }
        }

        return Array(candidates.prefix(2))
    }

    private func attemptHeadlessWebSniffFallback(
        candidates: [(url: String, headers: [String: String])]
    ) async throws -> (url: URL, headers: [String: String], originalUrl: String)? {
        guard !candidates.isEmpty else { return nil }
        await MainActor.run {
            self.setBufferingOverlay(visible: true, text: "正在嗅探视频流...")
        }
        for candidate in candidates {
            try Task.checkCancellation()
            guard let sniffed = await AppStateStore.shared.sniffPlayableMedia(
                urlString: candidate.url,
                headers: candidate.headers,
                timeoutMs: 12_000
            ) else {
                continue
            }
            try Task.checkCancellation()
            let normalized = CmsParser.normalizeUrl(sniffed.url)
            guard let rawMediaURL = URL(string: normalized),
                  let scheme = rawMediaURL.scheme?.lowercased(),
                  ["http", "https", "rtmp", "rtsp"].contains(scheme)
            else {
                continue
            }

            let mergedHeaders = LiveCatalogParser.mergeHeaders([candidate.headers, sniffed.headers])
            let prefs = storage.preferences()
            let needsProxy = CmsClient.shouldRouteThroughHeaderProxy(
                url: rawMediaURL,
                headers: mergedHeaders,
                stripHlsAds: prefs.hlsAdStripEnabled,
                isLive: context.isLive
            )
            if needsProxy && (scheme == "http" || scheme == "https") {
                if let oldSid = activeHeaderProxySessionId {
                    headerProxy.revokeSession(oldSid)
                    activeHeaderProxySessionId = nil
                }
                if let (sessionId, proxiedUrl) = try? await headerProxy.registerStreamWithId(
                    url: rawMediaURL,
                    headers: mergedHeaders,
                    isLive: context.isLive,
                    stripHlsAds: prefs.hlsAdStripEnabled,
                    adHosts: AppStateStore.shared.config.ads
                ) {
                    activeHeaderProxySessionId = sessionId
                    return (proxiedUrl, mergedHeaders, rawMediaURL.absoluteString)
                }
            }
            return (rawMediaURL, mergedHeaders, rawMediaURL.absoluteString)
        }
        return nil
    }

    private func attemptLateSniffOrShowError(reason: String) {
        guard !isDismissing else { return }
        if let authIssue = MarcoError.inferNetdiskAuthIssue(from: reason) {
            setBufferingOverlay(visible: false, text: nil)
            showNetdiskAuthError(authIssue)
            return
        }
        let candidateUrl = currentOriginalStreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hasSniffedFallbackForCurrentLoad,
              !context.demoPreviewMode,
              !candidateUrl.isEmpty,
              !Self.isLikelyDirectMediaURL(candidateUrl)
        else {
            setBufferingOverlay(visible: false, text: nil)
            showPlaybackError(reason)
            return
        }

        let candidates = buildWebSniffCandidates(
            primaryUrl: candidateUrl,
            primaryHeaders: currentResolvedHeaders,
            site: context.site,
            episode: currentEpisode()
        )
        guard !candidates.isEmpty else {
            setBufferingOverlay(visible: false, text: nil)
            showPlaybackError(reason)
            return
        }

        hasSniffedFallbackForCurrentLoad = true
        let carryPosMs = currentPositionMs
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            guard let self = self else { return }
            if let sniffed = try? await self.attemptHeadlessWebSniffFallback(candidates: candidates),
               !Task.isCancelled
            {
                await self.routeAndStartResolvedStream(
                    resolvedURL: sniffed.url,
                    originalUrlStr: sniffed.originalUrl,
                    headers: sniffed.headers,
                    badge: self.currentResolutionBadge,
                    resolvedPlayback: nil,
                    startPositionMs: carryPosMs
                )
                return
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.setBufferingOverlay(visible: false, text: nil)
                self.showPlaybackError(reason)
            }
        }
    }

    private static func isLikelyDirectMediaURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        let lower = trimmed.lowercased()
        if trimmed.hasPrefix("/")
            || lower.hasPrefix("file://")
            || lower.hasPrefix("rtmp://")
            || lower.hasPrefix("rtsp://")
            || lower.hasPrefix("demo://")
        {
            return true
        }
        if let host = URL(string: trimmed)?.host?.lowercased(),
           host == "127.0.0.1" || host == "localhost" || host == "::1"
        {
            return true
        }
        let noFragment = lower.components(separatedBy: "#").first ?? lower
        let pathOnly = noFragment.components(separatedBy: "?").first ?? noFragment
        let directExts = [
            ".m3u8", ".m3u", ".mp4", ".m4v", ".mov", ".flv", ".mkv", ".ts", ".m2ts",
            ".webm", ".mpd", ".avi", ".wmv", ".rmvb", ".rm", ".vob", ".ogv", ".3gp",
            ".mp3", ".aac", ".flac", ".m4a",
        ]
        if directExts.contains(where: { pathOnly.hasSuffix($0) }) {
            return true
        }
        if lower.range(
            of: #"[?&](?:type|format|mime)=[^&#]*(?:m3u8|mp4|flv|mpegurl|video)"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        return false
    }

    private static func isExplicitHtmlDocumentURL(_ urlString: String) -> Bool {
        let lower = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let noFragment = lower.components(separatedBy: "#").first ?? lower
        let pathOnly = noFragment.components(separatedBy: "?").first ?? noFragment
        return pathOnly.hasSuffix(".html")
            || pathOnly.hasSuffix(".htm")
            || pathOnly.hasSuffix(".shtml")
            || pathOnly.hasSuffix(".xhtml")
    }

    private static func isLikelyWebPageURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLikelyDirectMediaURL(trimmed) else { return false }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        if !CmsEpisode(name: "", url: trimmed).isDirectPlayable {
            return true
        }
        let noFragment = lower.components(separatedBy: "#").first ?? lower
        let pathOnly = noFragment.components(separatedBy: "?").first ?? noFragment
        let webPageExts = [".html", ".htm", ".shtml", ".xhtml", ".php", ".asp", ".aspx", ".jsp", ".cfm"]
        if webPageExts.contains(where: { pathOnly.hasSuffix($0) }) {
            return true
        }
        let webPlayerSegments = ["/vodplay/", "/vod-play", "/player/", "/embed/", "/watch/", "/video/"]
        return webPlayerSegments.contains(where: { pathOnly.contains($0) })
    }

    private static func composeWebParseURL(base: String, target: String) -> String? {
        let cleanBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerBase = cleanBase.lowercased()
        guard !cleanTarget.isEmpty,
              lowerBase.hasPrefix("http://") || lowerBase.hasPrefix("https://")
        else {
            return nil
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        let encoded = cleanTarget.addingPercentEncoding(withAllowedCharacters: allowed) ?? cleanTarget
        if cleanBase.contains("=") && (cleanBase.hasSuffix("=") || cleanBase.hasSuffix("&")) {
            return cleanBase + encoded
        }
        if cleanBase.contains("?") {
            return "\(cleanBase)&url=\(encoded)"
        }
        return "\(cleanBase)?url=\(encoded)"
    }

    private func prepareDirectStreamURL(_ raw: String, headers: [String: String]) async throws -> (URL, [String: String]) {
        if OfflineHlsLease.isLocalM3u8(raw) {
            let lease = try await OfflineHlsLease.open(path: raw)
            activeOfflineHlsLease = lease
            return (lease.url, [:])
        }
        if raw.hasPrefix("/") || raw.lowercased().hasPrefix("file://") {
            let fileURL = raw.lowercased().hasPrefix("file://")
                ? (URL(string: raw) ?? URL(fileURLWithPath: raw))
                : URL(fileURLWithPath: raw)
            return (fileURL, [:])
        }
        guard let url = URL(string: CmsParser.normalizeUrl(raw)) else {
            throw MarcoError.invalidFormat("无法识别视频地址")
        }
        return (url, headers)
    }

    private func wrapOfflineHlsIfNeeded(url: URL) async throws -> URL {
        if url.isFileURL && OfflineHlsLease.isLocalM3u8(url.path) {
            let lease = try await OfflineHlsLease.open(path: url.path)
            activeOfflineHlsLease = lease
            return lease.url
        }
        return url
    }

    // MARK: - Hardware & 4-Tier Stream Auto-Router / Silent Fallback Escalator

    private func installThermalAndPowerObservers() {
        let center = NotificationCenter.default
        thermalPowerObservers.append(
            center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleThermalOrPowerStateChanged()
            }
        )
        thermalPowerObservers.append(
            center.addObserver(
                forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleThermalOrPowerStateChanged()
            }
        )
        thermalPowerObservers.append(
            center.addObserver(
                forName: .marcoStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleExternalStateChanged()
            }
        )
    }

    private func handleExternalStateChanged() {
        let prefs = storage.preferences()
        let nextToolbar = PlaybackPreferences.normalizeToolbarItems(prefs.iosPlayerToolbarItems)
        if !context.isLive && nextToolbar != renderedVodToolbarItemIds {
            rebuildCustomizableBottomToolbar()
        } else {
            rebuildMenus()
        }
        if alwaysShowClock != prefs.playerAlwaysShowClock {
            startClockTimerIfNeeded()
        }
        refreshFavoriteButtonAppearance()

        if let issue = pendingNetdiskAuthIssue, !errorOverlaySurface.isHidden {
            let latestCredential = storage.netdiskCredential(for: issue.driveKey)
            if !latestCredential.isEmpty,
               latestCredential != pendingNetdiskAuthPriorCredential,
               NetdiskSessionValidator.isUsable(driveKey: issue.driveKey, credential: latestCredential)
            {
                let driveName = NetdiskDriveInfo.info(for: issue.driveKey)?.providerName
                    ?? NetdiskDriveKind(identifier: issue.driveKey)?.displayName
                    ?? "网盘"
                pendingNetdiskAuthIssue = nil
                pendingNetdiskAuthPriorCredential = ""
                errorAuthActionButton.isHidden = true
                errorOverlaySurface.isHidden = true
                showToast("\(driveName)授权已更新，正在继续播放")
                openCurrentEpisode(startPositionMs: currentPositionMs)
            }
        }
    }

    private func makeStreamFeatureProfile(
        for urlString: String,
        resolvedPlayback: ResolvedPlayback? = nil
    ) -> StreamFeatureProfile {
        let ep = currentEpisode()
        let activeResolved = resolvedPlayback ?? playbackSession.currentResolvedPlayback
        let epName = ep?.name ?? ""
        let origName = ep?.originalFileName ?? ""
        let epDescriptor = origName.isEmpty ? epName : "\(epName) \(origName)"
        let mergedSubUrls = (activeResolved?.subtitleUrls.isEmpty == false)
            ? (activeResolved?.subtitleUrls ?? [])
            : (ep?.subtitleUrls ?? [])
        let containerHint = (activeResolved?.containerHint.isEmpty == false)
            ? (activeResolved?.containerHint ?? "")
            : (ep?.containerHint ?? "")
        let audioCodecHint = (activeResolved?.audioCodecHint.isEmpty == false)
            ? (activeResolved?.audioCodecHint ?? "")
            : (ep?.audioCodecHint ?? "")
        let allowInvalidCert = activeResolved?.allowInvalidCert ?? ep?.allowInvalidCert ?? false
        return StreamFeatureProfile(
            url: urlString,
            episodeName: epDescriptor,
            lineName: currentLine()?.name ?? "",
            videoTitle: effectiveDisplayTitle(),
            videoRemarks: context.video.remarks,
            subtitleUrl: mergedSubUrls.first ?? "",
            subtitleUrls: mergedSubUrls,
            isLive: context.isLive,
            allowInvalidCert: allowInvalidCert,
            containerHint: containerHint,
            audioCodecHint: audioCodecHint
        )
    }

    private func buildAdaptivePlan(
        for urlString: String,
        tierOverride: IosDecoderTier? = nil,
        preferredModeOverride: IosPlaybackEngineMode? = nil
    ) -> AdaptivePlaybackPlan {
        let prefs = storage.preferences()
        let hardware = DeviceHardwareProfile.current(
            maxPotentialEdrHeadroom: MarcoAvPlayerEngine.potentialEdrHeadroom()
        )
        let stream = makeStreamFeatureProfile(for: urlString)
        let decision = StreamQualityAutoRouter.route(
            stream: stream,
            headers: currentResolvedHeaders,
            probe: nil,
            hardware: hardware,
            preferredTierOverride: tierOverride ?? prefs.preferredDecoderTier,
            preferredMode: preferredModeOverride ?? prefs.iosEngineMode,
            preferredToneMapping: hdrToneMapping,
            vocalLoudness: vocalLoudness,
            mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable
        )
        return decision.adaptivePlan
    }

    private func handleThermalOrPowerStateChanged() {
        let streamRef = currentOriginalStreamURL.isEmpty
            ? (currentResolvedURL?.absoluteString ?? (context.demoPreviewMode ? "demo://cinema_4k_dv.m3u8" : ""))
            : currentOriginalStreamURL
        let updatedPlan = buildAdaptivePlan(for: streamRef, tierOverride: activeDecoderTier)
        activeAdaptivePlan = updatedPlan
        if activeEngineMode == .mpv && !context.demoPreviewMode {
            mpvMetalView.applyAdaptivePlan(updatedPlan)
        }
        updateSpecBadgesUI()
    }

    private func resolvedExternalSubtitlesForCurrentEpisode() -> [ExternalSubtitleTrack] {
        if let resolved = playbackSession.currentResolvedPlayback, !resolved.externalSubtitles.isEmpty {
            return resolved.externalSubtitles
        }
        if let ep = currentEpisode() {
            if !ep.externalSubtitles.isEmpty {
                return ep.externalSubtitles
            }
            if !ep.subtitleUrls.isEmpty {
                return ep.subtitleUrls.enumerated().map { idx, u in
                    ExternalSubtitleTrack(
                        title: "外挂字幕 \(idx + 1)",
                        format: (u as NSString).pathExtension.lowercased(),
                        url: u,
                        headers: ep.headers,
                        isDefault: idx == 0,
                        allowInvalidCert: ep.allowInvalidCert
                    )
                }
            }
        }
        return []
    }

    private func startPlayback(
        on engine: IosPlaybackEngineMode,
        url: URL,
        headers: [String: String],
        startPositionMs: Int64
    ) {
        activeEngineMode = engine
        playbackSession.attachStage(to: videoSurfaceHostView)
        playbackSession.configureActiveEngineVisibility(engine)

        let streamRef = currentOriginalStreamURL.isEmpty ? url.absoluteString : currentOriginalStreamURL
        let plan: AdaptivePlaybackPlan
        if let existing = activeAdaptivePlan, existing.engine == engine, existing.decoderTier == activeDecoderTier {
            plan = existing
        } else {
            plan = buildAdaptivePlan(for: streamRef, tierOverride: activeDecoderTier)
            activeAdaptivePlan = plan
        }
        updateEngineBadge(animated: false)
        setBufferingOverlay(visible: true, text: engine == .mpv ? "libmpv 正在缓冲..." : "正在缓冲...")
        subtitleBackdropView.isHidden = true
        subtitleLabel.text = nil

        switch engine {
        case .avplayer:
            mpvMetalView.stop()
            avLayerView.setAspectMode(aspectMode)
            avEngine.setRate(currentRate)
            avEngine.setVocalLoudness(vocalLoudness)
            avEngine.setSuppressNativeSubtitleRendering(true, allowNonText: true)
            avEngine.open(
                url: url,
                headers: headers,
                startPositionMs: startPositionMs,
                isLive: context.isLive,
                title: effectiveDisplayTitle(),
                subtitle: effectiveDisplaySubtitle(),
                posterImage: loadedPosterImage,
                autoPlay: true,
                preferredForwardBufferDuration: plan.avPreferredForwardBufferSeconds
            )

        case .mpv:
            avEngine.stop()
            mpvMetalView.applyDecoderTier(activeDecoderTier)
            mpvMetalView.setAspectMode(aspectMode)
            mpvMetalView.setRate(currentRate)
            mpvMetalView.setVocalLoudness(vocalLoudness)
            mpvMetalView.setHdrToneMapping(plan.effectiveToneMapping)
            mpvMetalView.setAnime4kEnabled(anime4kEnabled)
            mpvMetalView.open(
                url: url,
                headers: headers,
                startPositionMs: startPositionMs,
                isLive: context.isLive,
                adaptivePlan: plan,
                externalSubtitles: resolvedExternalSubtitlesForCurrentEpisode()
            )
        }
        syncStateToSharedSession()
        rebuildMenus()
    }

    /// Silent zero-toast escalation along the 4-tier ladder (< 80ms transition, NEVER emits user toast).
    private func attemptSilentTierEscalation(fromPositionMs: Int64, failureReason: String) -> Bool {
        guard !isDismissing, !context.demoPreviewMode, !isEscalatingSilently else { return false }

        if fallbackEscalator == nil {
            fallbackEscalator = SilentFallbackEscalator(initialTier: activeDecoderTier)
        }
        let originalUrlObj = URL(string: currentOriginalStreamURL) ?? currentResolvedURL
        let alreadyProxied = activeHeaderProxySessionId != nil
            || activeRangeProxyResourceId != nil
            || activeOfflineHlsLease != nil
        let allowProxyWash: Bool = {
            guard !alreadyProxied,
                  let url = originalUrlObj,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else {
                return false
            }
            return !Self.isLoopbackHost(url.host)
        }()

        guard var escalator = fallbackEscalator,
              let step = escalator.escalateAfterFailure(
                  mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable,
                  allowProxyWash: allowProxyWash
              )
        else {
            return false
        }

        fallbackEscalator = escalator
        activeDecoderTier = step.nextTier
        let carryPosMs = max(currentPositionMs, fromPositionMs)
        let streamRef = currentOriginalStreamURL.isEmpty
            ? (currentResolvedURL?.absoluteString ?? "")
            : currentOriginalStreamURL
        activeAdaptivePlan = buildAdaptivePlan(for: streamRef, tierOverride: step.nextTier)

        if step.nextTier == .avPlayerProxyWash, let rawUrl = originalUrlObj {
            isEscalatingSilently = true
            let headersCopy = currentResolvedHeaders
            Task { [weak self] in
                guard let self = self else { return }
                let proxied = await self.registerFreshProxyWashURL(from: rawUrl, headers: headersCopy)
                await MainActor.run {
                    self.isEscalatingSilently = false
                    guard !self.isDismissing else { return }
                    if let proxied = proxied {
                        self.currentResolvedURL = proxied
                        self.updateEngineBadge(animated: false)
                        self.startPlayback(
                            on: .avplayer,
                            url: proxied,
                            headers: headersCopy,
                            startPositionMs: carryPosMs
                        )
                    } else if MarcoMpvMetalView.isRuntimeAvailable,
                              let unwrapped = self.unwrappedTargetForDirectOrMpv()
                    {
                        self.activeDecoderTier = .mpvMetalHardware
                        self.activeAdaptivePlan = self.buildAdaptivePlan(for: streamRef, tierOverride: .mpvMetalHardware)
                        self.currentResolvedURL = unwrapped.url
                        self.mpvMetalView.applyDecoderTier(.mpvMetalHardware)
                        self.updateEngineBadge(animated: false)
                        self.startPlayback(
                            on: .mpv,
                            url: unwrapped.url,
                            headers: unwrapped.headers,
                            startPositionMs: carryPosMs
                        )
                    } else if let unwrapped = self.unwrappedTargetForDirectOrMpv() {
                        self.currentResolvedURL = unwrapped.url
                        self.updateEngineBadge(animated: false)
                        self.startPlayback(
                            on: .avplayer,
                            url: unwrapped.url,
                            headers: unwrapped.headers,
                            startPositionMs: carryPosMs
                        )
                    }
                }
            }
            return true
        }

        // Immediate < 80ms silent escalation into libmpv Metal Hardware (Tier 3) or Multi-Core Software (Tier 4):
        // ALWAYS unwrap back to direct upstream URL + headers and revoke any stale Tier-2 header-proxy session.
        guard let unwrapped = unwrappedTargetForDirectOrMpv() else { return false }

        currentResolvedURL = unwrapped.url
        mpvMetalView.applyDecoderTier(step.nextTier)
        updateEngineBadge(animated: false)
        startPlayback(
            on: step.nextTier.engineMode,
            url: unwrapped.url,
            headers: unwrapped.headers,
            startPositionMs: carryPosMs
        )
        return true
    }

    // MARK: - 4-Tier Manual Decoder Selector & Engine Hot-Switch

    private func applyManualDecoderTier(_ selectedTier: IosDecoderTier?) {
        MarcoHaptics.selection()
        if let tier = selectedTier, tier.engineMode == .mpv && !MarcoMpvMetalView.isRuntimeAvailable {
            showToast(MarcoMpvMetalView.lightSimulatorFallbackMessage)
            return
        }

        storage.updatePreferences { prefs in
            prefs.preferredDecoderTier = selectedTier
            if let tier = selectedTier {
                prefs.iosEngineMode = tier.engineMode
            } else {
                prefs.iosEngineMode = .avplayer
            }
        }

        let streamRef = currentOriginalStreamURL.isEmpty
            ? (currentResolvedURL?.absoluteString ?? (context.demoPreviewMode ? "demo://cinema_4k_dv.m3u8" : ""))
            : currentOriginalStreamURL

        if let explicitTier = selectedTier {
            activeDecoderTier = explicitTier
            fallbackEscalator = SilentFallbackEscalator(initialTier: explicitTier)
            activeAdaptivePlan = buildAdaptivePlan(for: streamRef, tierOverride: explicitTier)
            if context.demoPreviewMode {
                activeEngineMode = explicitTier.engineMode
                updateEngineBadge(animated: true)
                rebuildMenus()
                return
            }
            if explicitTier == .avPlayerProxyWash {
                let carryPos = currentPositionMs
                let wasPlaying = isPlaying
                let rawUrl = URL(string: currentOriginalStreamURL) ?? currentResolvedURL
                if activeRangeProxyResourceId == nil && activeOfflineHlsLease == nil,
                   let rawUrl = rawUrl,
                   let scheme = rawUrl.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   !Self.isLoopbackHost(rawUrl.host)
                {
                    let headersCopy = currentResolvedHeaders
                    Task { [weak self] in
                        guard let self = self else { return }
                        let proxied = await self.registerFreshProxyWashURL(from: rawUrl, headers: headersCopy)
                        await MainActor.run {
                            guard !self.isDismissing else { return }
                            if let proxied = proxied {
                                self.currentResolvedURL = proxied
                                self.updateEngineBadge(animated: true)
                                self.startPlayback(on: .avplayer, url: proxied, headers: headersCopy, startPositionMs: carryPos)
                                if !wasPlaying {
                                    self.pausePlayback()
                                }
                            } else if MarcoMpvMetalView.isRuntimeAvailable,
                                      let unwrapped = self.unwrappedTargetForDirectOrMpv()
                            {
                                self.activeDecoderTier = .mpvMetalHardware
                                self.activeAdaptivePlan = self.buildAdaptivePlan(for: streamRef, tierOverride: .mpvMetalHardware)
                                self.currentResolvedURL = unwrapped.url
                                self.mpvMetalView.applyDecoderTier(.mpvMetalHardware)
                                self.updateEngineBadge(animated: true)
                                self.startPlayback(on: .mpv, url: unwrapped.url, headers: unwrapped.headers, startPositionMs: carryPos)
                                if !wasPlaying {
                                    self.pausePlayback()
                                }
                            } else if let unwrapped = self.unwrappedTargetForDirectOrMpv() {
                                self.currentResolvedURL = unwrapped.url
                                self.updateEngineBadge(animated: true)
                                self.startPlayback(on: .avplayer, url: unwrapped.url, headers: unwrapped.headers, startPositionMs: carryPos)
                                if !wasPlaying {
                                    self.pausePlayback()
                                }
                            }
                        }
                    }
                    return
                }
            }
            hotSwitchEngine(to: explicitTier.engineMode, persistPreference: false, reason: nil)
        } else {
            // Re-run intelligent automatic 4-tier routing cleanly from unwrapped target (never stale Tier-2 proxy).
            if context.demoPreviewMode {
                activeDecoderTier = .avPlayerHardware
                activeEngineMode = .avplayer
                activeAdaptivePlan = buildAdaptivePlan(for: streamRef, tierOverride: nil)
                updateEngineBadge(animated: true)
                rebuildMenus()
                return
            }
            guard let unwrapped = unwrappedTargetForDirectOrMpv() else { return }
            let carryPos = currentPositionMs
            let orig = currentOriginalStreamURL
            let badge = currentResolutionBadge
            resolveTask?.cancel()
            resolveTask = Task { [weak self] in
                await self?.routeAndStartResolvedStream(
                    resolvedURL: unwrapped.url,
                    originalUrlStr: orig,
                    headers: unwrapped.headers,
                    badge: badge,
                    resolvedPlayback: self?.playbackSession.currentResolvedPlayback,
                    startPositionMs: carryPos
                )
            }
        }
    }

    private func hotSwitchEngine(
        to target: IosPlaybackEngineMode,
        persistPreference: Bool,
        reason: String?
    ) {
        if target == .mpv && !MarcoMpvMetalView.isRuntimeAvailable {
            showToast(MarcoMpvMetalView.lightSimulatorFallbackMessage)
            if let iconView = strategyBadgeButton.imageView {
                MarcoSymbols.bounce(iconView)
            }
            return
        }

        if persistPreference {
            storage.updatePreferences { $0.iosEngineMode = target }
        }

        if target == .avplayer && activeDecoderTier.engineMode != .avplayer {
            activeDecoderTier = .avPlayerHardware
        } else if target == .mpv && activeDecoderTier.engineMode != .mpv {
            activeDecoderTier = .mpvMetalHardware
        }

        let streamRef = currentOriginalStreamURL.isEmpty
            ? (currentResolvedURL?.absoluteString ?? (context.demoPreviewMode ? "demo://cinema_4k_dv.m3u8" : ""))
            : currentOriginalStreamURL
        activeAdaptivePlan = buildAdaptivePlan(for: streamRef, tierOverride: activeDecoderTier)

        if context.demoPreviewMode {
            activeEngineMode = target
            updateEngineBadge(animated: true)
            rebuildMenus()
            return
        }

        let resolvedTarget: (url: URL, headers: [String: String])?
        if activeDecoderTier == .avPlayerProxyWash,
           let currentUrl = currentResolvedURL,
           (activeRangeProxyResourceId != nil
               || activeOfflineHlsLease != nil
               || (activeHeaderProxySessionId.map { headerProxy.hasActiveSession($0) } ?? false))
        {
            resolvedTarget = (currentUrl, currentResolvedHeaders)
        } else {
            // Tier 1 (without wash), Tier 3 (.mpvMetalHardware), and Tier 4 (.mpvMultiCoreSoftware)
            // ALWAYS unwrap back to direct upstream URL + headers and revoke stale Tier-2 proxy sessions.
            resolvedTarget = unwrappedTargetForDirectOrMpv()
        }

        guard let targetPair = resolvedTarget else {
            activeEngineMode = target
            updateEngineBadge(animated: true)
            rebuildMenus()
            return
        }

        let exactPositionMs = currentPositionMs
        let wasPlaying = isPlaying

        if activeEngineMode == .avplayer {
            avEngine.stop()
        } else {
            mpvMetalView.stop()
        }

        currentResolvedURL = targetPair.url
        activeEngineMode = target
        updateEngineBadge(animated: true)
        startPlayback(
            on: target,
            url: targetPair.url,
            headers: targetPair.headers,
            startPositionMs: exactPositionMs
        )
        if !wasPlaying {
            pausePlayback()
        }

        if let reason = reason, !reason.isEmpty {
            showToast(reason)
        }
    }

    private func updateEngineBadge(animated: Bool) {
        updateSpecBadgesUI()
        if let engineBtn = vodToolbarButtonsById["engine"] {
            engineBtn.setContent(title: activeDecoderTier.shortLabel, symbolName: "play.rectangle.fill")
        }
        if animated, let iconView = strategyBadgeButton.imageView {
            MarcoSymbols.bounce(iconView)
        }
    }

    // MARK: - Demo Preview Mode (CI Simulator & Offline Stage)

    private func startDemoPreviewPlayback(startPositionMs: Int64) {
        demoBackdropView.isHidden = false
        avLayerView.isHidden = true
        mpvMetalView.isHidden = true
        setBufferingOverlay(visible: false, text: nil)

        demoSimulatedPosMs = startPositionMs > 0 ? startPositionMs : 504_000
        currentPositionMs = demoSimulatedPosMs
        currentDurationMs = demoSimulatedDurationMs
        currentBufferedMs = min(demoSimulatedDurationMs, demoSimulatedPosMs + 240_000)
        isPlaying = true
        activeDecoderTier = .avPlayerHardware
        syncPlayPauseButtons(playing: true)

        // Seed verified real-spec demo MediaTrackSpec so Simulator QA verifies spec badge rendering.
        currentTrackSpec = MediaTrackSpec(
            width: 3840,
            height: 2160,
            videoCodec: "HEVC",
            isDolbyVision: true,
            isHdr10Plus: false,
            isHdr10: false,
            isHlg: false,
            isHdr: true,
            audioCodec: "EAC3",
            isAtmos: true,
            isDtsX: false,
            audioChannels: 6,
            fps: 60.0
        )
        activeAdaptivePlan = buildAdaptivePlan(
            for: "demo://cinema_4k_dv.m3u8",
            tierOverride: activeDecoderTier
        )
        updateSpecBadgesUI()
        updateStageLayoutForPresentationMode(force: true)

        demoBackdropView.configure(
            title: effectiveDisplayTitle(),
            subtitle: effectiveDisplaySubtitle(),
            engineBadge: activeAdaptivePlan?.strategyBadge ?? activeDecoderTier.shortLabel
        )
        portraitAmbientGlowView.setDominantColor(UIColor(hue: 0.60, saturation: 0.56, brightness: 0.28, alpha: 1.0), animated: false)
        updateScrubberUI()

        if !context.isLive {
            // Seed crisp sample danmaku timeline for live 120Hz verification.
            let baseMs = Int(demoSimulatedPosMs)
            let sampleComments: [DanmuComment] = [
                DanmuComment(id: "demo_1", timeMs: baseMs + 200, mode: .scroll, colorRgb: 0xFFFFFF, text: "这画质和 HDR 光影太通透了！"),
                DanmuComment(id: "demo_2", timeMs: baseMs + 500, mode: .top, colorRgb: 0xFFE066, text: "前方高能名场面预警"),
                DanmuComment(id: "demo_3", timeMs: baseMs + 900, mode: .scroll, colorRgb: 0x74C0FC, text: "120Hz ProMotion 弹幕丝滑无卡顿"),
                DanmuComment(id: "demo_4", timeMs: baseMs + 1400, mode: .scroll, colorRgb: 0xFFFFFF, text: "Apple TV+ 级别的观影质感"),
                DanmuComment(id: "demo_5", timeMs: baseMs + 2100, mode: .scroll, colorRgb: 0xB2F2BB, text: "四档解码内核静默智能匹配太稳了"),
                DanmuComment(id: "demo_6", timeMs: baseMs + 2800, mode: .bottom, colorRgb: 0xFFD8A8, text: "配乐响起的瞬间鸡皮疙瘩起来了"),
                DanmuComment(id: "demo_7", timeMs: baseMs + 3500, mode: .scroll, colorRgb: 0xFFFFFF, text: "iPad 键盘快捷键支持好评"),
            ]
            danmakuView.isDanmakuEnabled = true
            danmakuView.load(comments: sampleComments)
            danmakuView.updatePlaybackTime(ms: demoSimulatedPosMs, isPlaying: true)
            danmakuView.sendLocalPreviewDanmaku("影院模式已就绪 · 120Hz 硬件合成弹幕", colorRgb: 0xFFFFFF, mode: .scroll)
            danmakuView.sendLocalPreviewDanmaku("四档静默解码已就绪", colorRgb: 0x74C0FC, mode: .scroll)
        } else {
            danmakuView.isDanmakuEnabled = false
            danmakuView.clear()
        }

        demoTimer?.invalidate()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, self.isPlaying else { return }
            self.demoSimulatedPosMs += Int64((500.0 * Double(self.currentRate)).rounded())
            if self.demoSimulatedPosMs >= self.demoSimulatedDurationMs {
                self.demoSimulatedPosMs = 0
            }
            self.handleUnifiedPositionUpdate(
                positionMs: self.demoSimulatedPosMs,
                durationMs: self.demoSimulatedDurationMs,
                bufferedMs: min(self.demoSimulatedDurationMs, self.demoSimulatedPosMs + 240_000)
            )
        }
    }

    // MARK: - Unified Playback Operations

    private func syncPlayPauseButtons(playing: Bool) {
        centerPlayPauseButton.setPlaying(playing)
        bottomPlayPauseButton.setSymbol(playing ? "pause.fill" : "play.fill", pointSize: 13)
    }

    private func playPlayback() {
        isPlaying = true
        syncPlayPauseButtons(playing: true)
        if context.demoPreviewMode {
            danmakuView.setPaused(false)
            danmakuView.updatePlaybackTime(ms: currentPositionMs, isPlaying: true)
        } else if activeEngineMode == .avplayer {
            avEngine.play()
        } else {
            mpvMetalView.play()
        }
        scheduleHudAutoHide()
    }

    private func pausePlayback() {
        isPlaying = false
        syncPlayPauseButtons(playing: false)
        if context.demoPreviewMode {
            danmakuView.setPaused(true)
        } else if activeEngineMode == .avplayer {
            avEngine.pause()
        } else {
            mpvMetalView.pause()
        }
        persistWatchHistoryIfAllowed(force: true)
        cancelHudAutoHide()
    }

    private func togglePlayPause() {
        if isPlaying {
            pausePlayback()
        } else {
            playPlayback()
        }
    }

    private func seekToPosition(ms targetMs: Int64) {
        guard !context.isLive else { return }
        let clamped = currentDurationMs > 0 ? min(max(0, targetMs), currentDurationMs) : max(0, targetMs)
        currentPositionMs = clamped
        if context.demoPreviewMode {
            demoSimulatedPosMs = clamped
        } else if activeEngineMode == .avplayer {
            avEngine.seek(toMs: clamped)
        } else {
            mpvMetalView.seek(toMs: clamped)
        }
        playbackSession.reportEmbyProgress(positionMs: clamped, isPaused: !isPlaying, eventName: "Seek", force: true)
        danmakuView.updatePlaybackTime(ms: clamped, isPlaying: isPlaying)
        updateScrubberUI()
        scheduleHudAutoHide()
    }

    private func seekRelative(deltaMs: Int64) {
        seekToPosition(ms: currentPositionMs + deltaMs)
    }

    private func applyPlaybackRate(_ rate: Float, persist: Bool) {
        let clamped = max(0.5, min(rate, 3.0))
        currentRate = clamped
        vodToolbarButtonsById["speed"]?.setContent(title: Self.formatRate(clamped), symbolName: "speedometer")
        if !context.demoPreviewMode {
            if activeEngineMode == .avplayer {
                avEngine.setRate(clamped)
            } else {
                mpvMetalView.setRate(clamped)
            }
        }
        if persist {
            storage.updatePreferences { $0.playSpeed = Double(clamped) }
        }
        rebuildMenus()
    }

    private func applyAspectMode(_ mode: MarcoVideoAspectMode, showBannerToast: Bool = true) {
        aspectMode = mode
        avLayerView.setAspectMode(mode)
        mpvMetalView.setAspectMode(mode)
        storage.updatePreferences { $0.defaultAspectMode = mode.rawValue }
        if showBannerToast {
            showToast("画面比例：\(mode.displayTitle)")
        }
        rebuildMenus()
        updateStageLayoutForPresentationMode(force: true)
        view.layoutIfNeeded()
        avLayerView.setNeedsLayout()
        avLayerView.layoutIfNeeded()
        mpvMetalView.setNeedsLayout()
        mpvMetalView.layoutIfNeeded()
    }

    private func applyVocalLoudness(_ preset: VocalLoudnessPreset) {
        vocalLoudness = preset
        avEngine.setVocalLoudness(preset)
        mpvMetalView.setVocalLoudness(preset)
        storage.updatePreferences { $0.vocalLoudness = preset }
        showToast("人声增强：\(preset.labelZh)")
        rebuildMenus()
    }

    private func applyHdrToneMapping(_ mode: IosHdrToneMappingMode) {
        hdrToneMapping = mode
        mpvMetalView.setHdrToneMapping(mode)
        storage.updatePreferences { $0.hdrToneMapping = mode }
        showToast("HDR 色调映射：\(mode.labelZh)")
        rebuildMenus()
    }

    private func toggleAnime4k() {
        anime4kEnabled.toggle()
        mpvMetalView.setAnime4kEnabled(anime4kEnabled)
        storage.updatePreferences { $0.anime4kLightweight = self.anime4kEnabled }
        if anime4kEnabled && activeEngineMode == .avplayer {
            showToast(MarcoMpvMetalView.isRuntimeAvailable
                ? "已开启 Anime4K，切换至 libmpv 引擎后生效"
                : "已记录 Anime4K 偏好（完整版 libmpv 引擎生效）")
        } else {
            showToast(anime4kEnabled ? "Anime4K 轻量超分已开启" : "Anime4K 超分已关闭")
        }
        rebuildMenus()
    }

    // MARK: - Unified Position, Skip Intro/Outro & Sleep Timer Evaluation

    private func handleUnifiedPositionUpdate(positionMs: Int64, durationMs: Int64, bufferedMs: Int64) {
        currentPositionMs = max(0, positionMs)
        if durationMs > 0 {
            currentDurationMs = durationMs
        }
        currentBufferedMs = max(0, bufferedMs)

        playbackSession.currentPositionMs = currentPositionMs
        playbackSession.currentDurationMs = currentDurationMs
        playbackSession.currentBufferedMs = currentBufferedMs
        playbackSession.reportEmbyProgress(positionMs: currentPositionMs, isPaused: !isPlaying)

        if !isScrubbing {
            updateScrubberUI()
        }
        danmakuView.updatePlaybackTime(ms: currentPositionMs, isPlaying: isPlaying)
        renderTimeSyncedExternalOrAiSubtitle(at: currentPositionMs)
        evaluateSkipIntroOutroIfNeeded()
        persistWatchHistoryIfAllowed(force: false)
        onPlaybackStateChanged?(currentLineIndex, currentEpisodeIndex, currentPositionMs, currentDurationMs)
    }

    private func videoSkipStorageKey() -> String {
        let siteKey = context.site?.key ?? "direct"
        return "\(siteKey)\n\(context.video.id)"
    }

    private func effectiveSkipSeconds() -> (intro: Int, outro: Int) {
        if context.isPrivate, let mem = privateMemorySkipRecord {
            return (mem.intro, mem.outro)
        }
        if !context.isPrivate, let rec = storage.videoSkipRecord(for: videoSkipStorageKey()) {
            return (rec.intro, rec.outro)
        }
        let prefs = storage.preferences()
        return (prefs.skipIntroSec, prefs.skipOutroSec)
    }

    private func saveSkipRecord(intro: Int?, outro: Int?) {
        let existing = effectiveSkipSeconds()
        let next = VideoSkipRecord(
            intro: intro ?? existing.intro,
            outro: outro ?? existing.outro,
            updated: Int64(Date().timeIntervalSince1970 * 1000)
        )
        if context.isPrivate {
            privateMemorySkipRecord = next
        } else {
            storage.setVideoSkipRecord(next, for: videoSkipStorageKey())
        }
    }

    private func clearSkipRecord() {
        if context.isPrivate {
            privateMemorySkipRecord = nil
        } else {
            storage.setVideoSkipRecord(nil, for: videoSkipStorageKey())
        }
    }

    private func evaluateSkipIntroOutroIfNeeded() {
        guard !context.isLive, !context.demoPreviewMode, isPlaying, currentDurationMs > 30_000 else { return }
        let skip = effectiveSkipSeconds()

        if !introHandledForEpisode, skip.intro > 0 {
            let introMs = Int64(skip.intro) * 1000
            if currentPositionMs < introMs - 1_500 && currentDurationMs > introMs + 10_000 {
                introHandledForEpisode = true
                presentSkipBanner(kind: .intro(targetMs: introMs))
                return
            }
        }

        if !outroHandledForEpisode, skip.outro > 0, hasNextEpisode() {
            let outroMs = Int64(skip.outro) * 1000
            let remainingMs = currentDurationMs - currentPositionMs
            if remainingMs > 1_000 && remainingMs <= outroMs && currentPositionMs > 30_000 {
                outroHandledForEpisode = true
                presentSkipBanner(kind: .outro)
            }
        }
    }

    private func presentSkipBanner(kind: SkipBannerKind) {
        skipCountdownTimer?.invalidate()
        skipBannerKind = kind
        skipCountdownRemainingSec = 3
        updateSkipBannerText()
        skipBannerSurface.isHidden = false
        skipBannerSurface.alpha = 0
        UIView.animate(withDuration: 0.2) {
            self.skipBannerSurface.alpha = 1
        }
        skipCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.skipCountdownRemainingSec -= 1
            if self.skipCountdownRemainingSec <= 0 {
                self.executeActiveSkipBanner()
            } else {
                self.updateSkipBannerText()
            }
        }
    }

    private func updateSkipBannerText() {
        guard let kind = skipBannerKind else { return }
        switch kind {
        case .intro:
            skipBannerLabel.text = "即将跳过片头 (\(skipCountdownRemainingSec)s)"
        case .outro:
            skipBannerLabel.text = "即将跳片尾进入下一集 (\(skipCountdownRemainingSec)s)"
        }
    }

    private func executeActiveSkipBanner() {
        guard let kind = skipBannerKind else { return }
        dismissSkipBanner()
        switch kind {
        case .intro(let targetMs):
            seekToPosition(ms: targetMs)
            showToast("已跳过片头")
        case .outro:
            advanceToNextEpisode(autoTriggered: true)
        }
    }

    private func dismissSkipBanner() {
        skipCountdownTimer?.invalidate()
        skipCountdownTimer = nil
        skipBannerKind = nil
        skipBannerSurface.isHidden = true
    }

    @objc private func handleSkipBannerExecute() {
        MarcoHaptics.light()
        executeActiveSkipBanner()
    }

    @objc private func handleSkipBannerCancel() {
        MarcoHaptics.selection()
        dismissSkipBanner()
    }

    // MARK: - Sleep Timer (with 30s Pre-Expiry Warning)

    private func configureSleepTimer(_ mode: CinemaSleepTimerMode) {
        sleepTickTimer?.invalidate()
        sleepTickTimer = nil
        sleepTimerMode = mode
        sleepBannerSurface.isHidden = true

        switch mode {
        case .off:
            showToast("睡眠定时已关闭")
        case .endOfEpisode:
            showToast("睡眠定时：播完本集后暂停")
        case .countdown(let seconds):
            let mins = max(1, seconds / 60)
            showToast("睡眠定时：\(mins) 分钟后自动暂停")
            sleepTickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tickSleepTimer()
            }
        }
        rebuildMenus()
    }

    private func tickSleepTimer() {
        guard case .countdown(let remaining) = sleepTimerMode else { return }
        let next = remaining - 1
        if next <= 0 {
            sleepTickTimer?.invalidate()
            sleepTickTimer = nil
            sleepTimerMode = .off
            sleepBannerSurface.isHidden = true
            pausePlayback()
            showToast("睡眠定时已结束，已暂停播放")
            rebuildMenus()
            return
        }
        sleepTimerMode = .countdown(remainingSeconds: next)
        if next <= 30 {
            sleepBannerLabel.text = "睡眠定时将在 \(next) 秒后暂停"
            if sleepBannerSurface.isHidden {
                sleepBannerSurface.isHidden = false
                sleepBannerSurface.alpha = 0
                UIView.animate(withDuration: 0.22) {
                    self.sleepBannerSurface.alpha = 1
                }
                MarcoHaptics.warning()
            }
        } else {
            sleepBannerSurface.isHidden = true
        }
    }

    @objc private func handleSleepTimerExtend15() {
        MarcoHaptics.light()
        if case .countdown(let remaining) = sleepTimerMode {
            configureSleepTimer(.countdown(remainingSeconds: remaining + 15 * 60))
        } else {
            configureSleepTimer(.countdown(remainingSeconds: 15 * 60))
        }
    }

    @objc private func handleSleepTimerCancel() {
        MarcoHaptics.selection()
        configureSleepTimer(.off)
    }

    // MARK: - Episode & Line Switching

    private func hasNextEpisode() -> Bool {
        guard let line = currentLine() else { return false }
        return currentEpisodeIndex + 1 < line.episodes.count
    }

    private func hasPreviousEpisode() -> Bool {
        currentEpisodeIndex > 0
    }

    private func advanceToNextEpisode(autoTriggered: Bool) {
        if autoTriggered, case .endOfEpisode = sleepTimerMode {
            sleepTimerMode = .off
            pausePlayback()
            showToast("本集已播完，睡眠定时已暂停播放")
            rebuildMenus()
            return
        }
        guard hasNextEpisode() else {
            let repeatMode = storage.preferences().repeatMode
            if repeatMode == "one" {
                seekToPosition(ms: 0)
                playPlayback()
            } else if repeatMode == "all", let line = currentLine(), !line.episodes.isEmpty {
                switchToEpisode(index: 0, startPositionMs: 0)
            } else {
                showToast("已是最后一集")
            }
            return
        }
        switchToEpisode(index: currentEpisodeIndex + 1, startPositionMs: 0)
    }

    private func switchToEpisode(index: Int, startPositionMs: Int64) {
        guard let line = currentLine(), line.episodes.indices.contains(index) else { return }
        persistWatchHistoryIfAllowed(force: true)
        currentEpisodeIndex = index
        openCurrentEpisode(startPositionMs: startPositionMs)
    }

    private func switchToLine(index: Int) {
        guard lines.indices.contains(index), index != currentLineIndex else { return }
        let carryPos = currentPositionMs
        currentLineIndex = index
        let epCount = lines[index].episodes.count
        if epCount > 0 {
            currentEpisodeIndex = min(currentEpisodeIndex, epCount - 1)
        } else {
            currentEpisodeIndex = 0
        }
        showToast("已切换线路：\(lines[index].name)")
        openCurrentEpisode(startPositionMs: carryPos)
    }

    // MARK: - Watch History & Danmaku

    private func persistWatchHistoryIfAllowed(force: Bool) {
        guard !context.isPrivate, !context.isLive, !context.demoPreviewMode else { return }
        guard currentDurationMs >= 30_000, currentPositionMs > 0 else { return }
        guard let site = context.site else { return }

        let now = CACurrentMediaTime()
        if !force && (now - lastHistoryPersistTime) < 10.0 {
            return
        }
        lastHistoryPersistTime = now

        let line = currentLine()
        let ep = currentEpisode()
        let item = WatchHistoryItem(
            site: site.key,
            id: context.video.id,
            title: context.video.title,
            poster: context.video.poster,
            line: line?.name ?? "",
            lineId: line?.id ?? "",
            episode: ep?.name ?? "",
            episodeMediaId: WatchHistoryItem.mediaIdentityForUrl(ep?.url ?? ""),
            subscriptionId: site.subscriptionId,
            sourceKey: site.sourceKey,
            sourceApi: site.sourceApi,
            index: currentEpisodeIndex,
            position: Int(min(currentPositionMs, Int64(Int.max))),
            duration: Int(min(currentDurationMs, Int64(Int.max))),
            updated: Int64(Date().timeIntervalSince1970 * 1000)
        )
        storage.upsertWatchHistory(item)
    }

    private func fetchDanmakuForCurrentEpisode() {
        let settings = danmuSettings
        guard settings.enabled, !settings.serverUrls.isEmpty else { return }
        let title = context.video.title
        let epNum = currentEpisodeIndex + 1

        danmuTask?.cancel()
        danmuTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let candidates = try await self.danmuService.searchEpisodes(
                    title: title,
                    episodeIndex: epNum,
                    settings: settings
                )
                guard let best = candidates.first else { return }
                let comments = try await self.danmuService.fetchComments(
                    origin: best.sourceOrigin,
                    episodeId: best.episodeId,
                    settings: settings
                )
                try Task.checkCancellation()
                await MainActor.run {
                    self.danmakuView.load(comments: comments)
                    self.danmakuView.updatePlaybackTime(ms: self.currentPositionMs, isPlaying: self.isPlaying)
                    if !comments.isEmpty {
                        self.showToast("已加载 \(comments.count) 条弹幕")
                    }
                }
            } catch {
                // Silent failure for optional danmaku servers
            }
        }
    }

    private func loadPosterArtworkForNowPlaying() {
        guard !context.video.poster.isEmpty else { return }
        posterImageToken = PosterImageLoader.shared.loadImage(
            urlString: context.video.poster,
            headers: context.site?.headers ?? [:],
            isPrivate: context.isPrivate
        ) { [weak self] image in
            guard let self = self, let img = image else { return }
            self.loadedPosterImage = img
            self.portraitAmbientGlowView.updateFromImage(img, animated: true)
            self.avEngine.updateNowPlayingMetadata(
                title: self.effectiveDisplayTitle(),
                subtitle: self.effectiveDisplaySubtitle(),
                posterImage: img,
                isLive: self.context.isLive
            )
        }
    }

    // MARK: - Modular HUD Actions & Menus (Xcode 16 Type-Checker Safe)

    private func rebuildMenus() {
        // Top-right unified Cast menu (AirPlay 2 + DLNA)
        topCastButton.menu = makeUnifiedCastMenu()

        // Row 2 strategy pill -> 4-tier manual decoder selector + Auto
        strategyBadgeButton.menu = makeDecoderTierMenu()

        // Aspect menu for Live TV bar
        let aspectMenu = makeAspectMenu()
        liveAspectButton.menu = aspectMenu
        liveAspectButton.setContent(title: aspectMode.displayTitle, symbolName: "slider.horizontal.3")

        if context.isLive {
            configureLiveLinesMenu()
            return
        }

        // Bind menus & live labels onto each active dynamic VOD bottom toolbar button
        if let speedBtn = vodToolbarButtonsById["speed"] {
            speedBtn.menu = makeSpeedMenu()
            speedBtn.setContent(title: Self.formatRate(currentRate), symbolName: "speedometer")
        }

        if let vodLinesBtn = vodToolbarButtonsById["lines"] {
            vodLinesBtn.menu = makeVodLinesMenu()
            let lineTitle = currentLine()?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            vodLinesBtn.setContent(
                title: lineTitle.isEmpty ? "线路" : lineTitle,
                symbolName: "square.3.stack.3d"
            )
            vodLinesBtn.isHidden = false
        }

        if let engineBtn = vodToolbarButtonsById["engine"] {
            engineBtn.menu = makeDecoderTierMenu()
            engineBtn.setContent(title: activeDecoderTier.shortLabel, symbolName: "play.rectangle.fill")
        }

        if let danmuSubBtn = vodToolbarButtonsById["danmu_subtitle"] {
            danmuSubBtn.menu = makeDanmuSubtitleMenu()
            let on = danmakuView.isDanmakuEnabled
            danmuSubBtn.setContent(
                title: on ? "弹幕/字幕" : "弹幕关",
                symbolName: "captions.bubble.fill"
            )
        }

        if let aspectBtn = vodToolbarButtonsById["aspect"] {
            aspectBtn.menu = aspectMenu
            aspectBtn.setContent(title: aspectMode.displayTitle, symbolName: "slider.horizontal.3")
        }

        if let fsBtn = vodToolbarButtonsById["fullscreen"] {
            let isPortrait = (presentationMode == .portraitCinema)
            fsBtn.setContent(
                title: isPortrait ? "横屏全屏" : "竖屏影院",
                symbolName: isPortrait ? "arrow.up.left.and.arrow.down.right" : "rectangle.portrait"
            )
        }

        if let audioBtn = vodToolbarButtonsById["audio"] {
            audioBtn.menu = makeAudioTrackMenu()
        }

        if let skipBtn = vodToolbarButtonsById["skip_intro_outro"] {
            skipBtn.menu = makeSkipMenu()
        }

        if let loudnessBtn = vodToolbarButtonsById["loudness"] {
            loudnessBtn.menu = makeLoudnessMenu()
            loudnessBtn.setContent(
                title: vocalLoudness == .off ? "人声响度" : vocalLoudness.labelZh,
                symbolName: "waveform.path.ecg"
            )
        }

        if let animeBtn = vodToolbarButtonsById["anime4k"] {
            animeBtn.setContent(
                title: anime4kEnabled ? "超分 开" : "超分画质",
                symbolName: "wand.and.stars"
            )
        }

        if let sleepBtn = vodToolbarButtonsById["sleep_timer"] {
            sleepBtn.menu = makeSleepMenu()
            sleepBtn.setContent(
                title: sleepTimerMode.isActive ? "定时 开" : "定时关闭",
                symbolName: "moon.zzz.fill"
            )
        }

        if let pipBtn = vodToolbarButtonsById["pip"] {
            let isPip = avEngine.state.isPipActive
            pipBtn.setContent(title: isPip ? "退出画中画" : "画中画", symbolName: "pip")
        }

        if let moreBtn = vodToolbarButtonsById["more"] {
            moreBtn.menu = makeMoreMenu()
        }
    }

    private func makeUnifiedCastMenu() -> UIMenu {
        let airplayAction = UIAction(
            title: "AirPlay 2 隔空播放",
            image: MarcoSymbols.image("airplayvideo", pointSize: 14)
        ) { [weak self] _ in
            guard let self = self else { return }
            MarcoHaptics.selection()
            self.avEngine.presentAirPlayPicker(from: self.view)
        }
        let dlnaAction = UIAction(
            title: "DLNA / 电视投屏",
            image: MarcoSymbols.image("tv.and.hifispeaker.fill", pointSize: 14)
        ) { [weak self] _ in
            self?.handleDlnaCastTapped()
        }
        return UIMenu(title: "投屏播放", children: [airplayAction, dlnaAction])
    }

    private func makeSpeedMenu() -> UIMenu {
        let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
        let actions = rates.map { rate in
            UIAction(
                title: Self.formatRate(rate),
                state: abs(currentRate - rate) < 0.01 ? .on : .off
            ) { [weak self] _ in
                self?.applyPlaybackRate(rate, persist: true)
            }
        }
        return UIMenu(title: "播放倍速", children: actions)
    }

    private func makeVodLinesMenu() -> UIMenu {
        guard !lines.isEmpty else {
            let emptyAction = UIAction(title: "当前仅有一条默认线路", attributes: .disabled) { _ in }
            return UIMenu(title: "播放线路", children: [emptyAction])
        }
        let actions = lines.enumerated().map { idx, line in
            UIAction(
                title: "\(line.name) (\(line.episodes.count))",
                state: idx == currentLineIndex ? .on : .off
            ) { [weak self] _ in
                self?.switchToLine(index: idx)
            }
        }
        return UIMenu(title: "切换播放线路", children: actions)
    }

    private func configureLiveLinesMenu() {
        let multiLines = lines.count > 1
        let epStreams = lines.first?.episodes ?? []
        if multiLines {
            linesButton.isHidden = false
            let lineActions = lines.enumerated().map { idx, line in
                UIAction(
                    title: line.name.isEmpty ? "线路 \(idx + 1)" : line.name,
                    state: idx == currentLineIndex ? .on : .off
                ) { [weak self] _ in
                    self?.switchToLine(index: idx)
                }
            }
            linesButton.menu = UIMenu(title: "多线秒切", children: lineActions)
            linesButton.setContent(
                title: "线路 \(currentLineIndex + 1)/\(lines.count)",
                symbolName: "square.3.stack.3d"
            )
        } else if epStreams.count > 1 {
            linesButton.isHidden = false
            let streamActions = epStreams.enumerated().map { idx, ep in
                let label = ep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "线路 \(idx + 1)"
                    : ep.name
                return UIAction(
                    title: label,
                    state: idx == currentEpisodeIndex ? .on : .off
                ) { [weak self] _ in
                    guard let self = self, idx != self.currentEpisodeIndex else { return }
                    self.showToast("多线秒切：\(label)")
                    self.switchToEpisode(index: idx, startPositionMs: 0)
                }
            }
            linesButton.menu = UIMenu(title: "多线秒切", children: streamActions)
            linesButton.setContent(
                title: "线路 \(currentEpisodeIndex + 1)/\(epStreams.count)",
                symbolName: "square.3.stack.3d"
            )
        } else {
            linesButton.isHidden = true
        }
    }

    private func makeDecoderTierMenu() -> UIMenu {
        let preferredTier = storage.preferences().preferredDecoderTier
        var actions: [UIMenuElement] = [
            UIAction(
                title: "智能自动匹配（当前：\(activeDecoderTier.shortLabel)）",
                image: MarcoSymbols.image("play.rectangle.fill", pointSize: 14),
                state: preferredTier == nil ? .on : .off
            ) { [weak self] _ in
                self?.applyManualDecoderTier(nil)
            },
        ]

        let tierSpecs: [(tier: IosDecoderTier, symbol: String)] = [
            (.avPlayerHardware, "tv"),
            (.avPlayerProxyWash, "arrow.clockwise"),
            (.mpvMetalHardware, "cpu"),
            (.mpvMultiCoreSoftware, "cpu"),
        ]
        for item in tierSpecs {
            let isSelected = (preferredTier == item.tier)
            actions.append(
                UIAction(
                    title: item.tier.title,
                    image: MarcoSymbols.image(item.symbol, pointSize: 14),
                    state: isSelected ? .on : .off
                ) { [weak self] _ in
                    self?.applyManualDecoderTier(item.tier)
                }
            )
        }
        return UIMenu(
            title: "解码引擎（四档切换）",
            image: MarcoSymbols.image("play.rectangle.fill", pointSize: 14),
            children: actions
        )
    }

    private func makeAudioTrackMenu() -> UIMenu {
        if audioTracks.isEmpty {
            let defaultAction = UIAction(title: "默认音轨", state: .on) { _ in }
            return UIMenu(
                title: "音轨选择",
                image: MarcoSymbols.image("speaker.wave.2.fill", pointSize: 14),
                children: [defaultAction]
            )
        }
        let actions = audioTracks.map { track in
            UIAction(title: track.displayLabel, state: track.isSelected ? .on : .off) { [weak self] _ in
                self?.selectAudioTrack(track.id)
            }
        }
        return UIMenu(
            title: "音轨选择",
            image: MarcoSymbols.image("speaker.wave.2.fill", pointSize: 14),
            children: actions
        )
    }

    private func makeSubtitleTrackMenu() -> UIMenu {
        var subActions: [UIMenuElement] = [
            UIAction(
                title: "关闭字幕",
                state: (!isSubtitleVisible || (subtitleTracks.allSatisfy({ !$0.isSelected }) && originalSubtitleCues.isEmpty && aiRefinedSubtitleCues.isEmpty)) ? .on : .off
            ) { [weak self] _ in
                self?.selectSubtitleTrack(nil)
            },
        ]
        for track in subtitleTracks {
            subActions.append(
                UIAction(title: track.displayLabel, state: (track.isSelected && !isUsingAiRefinedSubtitle) ? .on : .off) { [weak self] _ in
                    self?.isUsingAiRefinedSubtitle = false
                    self?.isAiSubtitleOverwritingIncomplete = false
                    self?.selectSubtitleTrack(track.id)
                }
            )
        }
        return UIMenu(title: "字幕轨", options: .displayInline, children: subActions)
    }

    private func makeAiSubtitleRefinementMenu() -> UIMenu {
        let replaceTitle = isRefiningSubtitles && !isAiSubtitleOverwritingIncomplete
            ? "正在生成 AI 精译版本…"
            : "替换为 AI 精译版本"
        let replaceAction = UIAction(
            title: replaceTitle,
            image: MarcoSymbols.image("wand.and.stars", pointSize: 14),
            state: (isUsingAiRefinedSubtitle && !isAiSubtitleOverwritingIncomplete) ? .on : .off
        ) { [weak self] _ in
            self?.triggerAiSubtitleRefinement(mode: .replaceMatched)
        }

        let overwriteSuffix: String = {
            if let report = activeSubtitleReport, report.isIncomplete {
                return "（检测到残缺）"
            }
            return ""
        }()
        let overwriteTitle = isRefiningSubtitles && isAiSubtitleOverwritingIncomplete
            ? "正在覆盖残缺字幕…"
            : "AI 精译直接覆盖残缺字幕\(overwriteSuffix)"
        let overwriteAction = UIAction(
            title: overwriteTitle,
            image: MarcoSymbols.image("doc.text.magnifyingglass", pointSize: 14),
            state: (isUsingAiRefinedSubtitle && isAiSubtitleOverwritingIncomplete) ? .on : .off
        ) { [weak self] _ in
            self?.triggerAiSubtitleRefinement(mode: .overwriteIncomplete)
        }

        let restoreAction = UIAction(
            title: "恢复原始匹配字幕",
            image: MarcoSymbols.image("arrow.uturn.backward", pointSize: 14),
            state: !isUsingAiRefinedSubtitle ? .on : .off
        ) { [weak self] _ in
            self?.restoreOriginalMatchedSubtitle()
        }

        let styleActions = AiSubtitleDisplayStyle.allCases.map { style in
            UIAction(
                title: style.title,
                state: aiSubtitleDisplayStyle == style ? .on : .off
            ) { [weak self] _ in
                self?.applyAiSubtitleDisplayStyle(style)
            }
        }
        let styleMenu = UIMenu(title: "精译显示样式", options: .displayInline, children: styleActions)

        return UIMenu(
            title: "AI 精译字幕",
            image: MarcoSymbols.image("wand.and.stars", pointSize: 14),
            children: [replaceAction, overwriteAction, restoreAction, styleMenu]
        )
    }

    private func makeDanmuSubtitleMenu() -> UIMenu {
        let danmuOn = danmakuView.isDanmakuEnabled
        let toggleAction = UIAction(
            title: danmuOn ? "关闭弹幕" : "开启弹幕",
            image: MarcoSymbols.image("captions.bubble.fill", pointSize: 14),
            state: danmuOn ? .on : .off
        ) { [weak self] _ in
            self?.handleDanmakuToggleTapped()
        }
        let settingsAction = UIAction(
            title: "弹幕显示设置",
            image: MarcoSymbols.image("slider.horizontal.3", pointSize: 14)
        ) { [weak self] _ in
            self?.handleDanmakuSettingsTapped()
        }
        let danmuSection = UIMenu(title: "弹幕", options: .displayInline, children: [toggleAction, settingsAction])
        let subtitleSection = makeSubtitleTrackMenu()
        if context.isLive {
            return UIMenu(title: "弹幕与字幕", children: [danmuSection, subtitleSection])
        }
        let aiSubSection = makeAiSubtitleRefinementMenu()
        return UIMenu(title: "弹幕与字幕", children: [danmuSection, subtitleSection, aiSubSection])
    }

    private func makeAspectMenu() -> UIMenu {
        let aspectActions = MarcoVideoAspectMode.allCases.map { mode in
            UIAction(
                title: mode.displayTitle,
                image: MarcoSymbols.image(mode.symbolName, pointSize: 14),
                state: aspectMode == mode ? .on : .off
            ) { [weak self] _ in
                self?.applyAspectMode(mode)
            }
        }
        return UIMenu(
            title: "画面比例",
            image: MarcoSymbols.image("slider.horizontal.3", pointSize: 14),
            children: aspectActions
        )
    }

    private func makeLoudnessMenu() -> UIMenu {
        let actions = VocalLoudnessPreset.allCases.map { preset in
            UIAction(title: preset.labelZh, state: vocalLoudness == preset ? .on : .off) { [weak self] _ in
                self?.applyVocalLoudness(preset)
            }
        }
        return UIMenu(
            title: "影院人声增强",
            image: MarcoSymbols.image("waveform.path.ecg", pointSize: 14),
            children: actions
        )
    }

    private func makeHdrMenu() -> UIMenu {
        let actions = IosHdrToneMappingMode.allCases.map { mode in
            UIAction(title: mode.labelZh, state: hdrToneMapping == mode ? .on : .off) { [weak self] _ in
                self?.applyHdrToneMapping(mode)
            }
        }
        return UIMenu(
            title: "HDR 色调映射",
            image: MarcoSymbols.image("tv", pointSize: 14),
            children: actions
        )
    }

    private func makeSleepMenu() -> UIMenu {
        let actions: [UIAction] = [
            UIAction(title: "关闭", state: sleepTimerMode == .off ? .on : .off) { [weak self] _ in
                self?.configureSleepTimer(.off)
            },
            UIAction(title: "15 分钟后") { [weak self] _ in
                self?.configureSleepTimer(.countdown(remainingSeconds: 15 * 60))
            },
            UIAction(title: "30 分钟后") { [weak self] _ in
                self?.configureSleepTimer(.countdown(remainingSeconds: 30 * 60))
            },
            UIAction(title: "60 分钟后") { [weak self] _ in
                self?.configureSleepTimer(.countdown(remainingSeconds: 60 * 60))
            },
            UIAction(title: "播完本集", state: sleepTimerMode == .endOfEpisode ? .on : .off) { [weak self] _ in
                self?.configureSleepTimer(.endOfEpisode)
            },
        ]
        return UIMenu(
            title: "睡眠定时",
            image: MarcoSymbols.image("moon.zzz.fill", pointSize: 14),
            children: actions
        )
    }

    private func makeSkipMenu() -> UIMenu {
        let skip = effectiveSkipSeconds()
        let actions: [UIAction] = [
            UIAction(title: "将当前位置设为片头（当前 \(skip.intro)s）") { [weak self] _ in
                guard let self = self else { return }
                let sec = min(600, max(0, Int(self.currentPositionMs / 1000)))
                self.saveSkipRecord(intro: sec, outro: nil)
                self.showToast("已设置跳过片头：\(sec) 秒" + (self.context.isPrivate ? "（仅本次内存生效）" : ""))
                self.rebuildMenus()
            },
            UIAction(title: "将剩余时长设为片尾（当前 \(skip.outro)s）") { [weak self] _ in
                guard let self = self else { return }
                let rem = self.currentDurationMs > self.currentPositionMs
                    ? Int((self.currentDurationMs - self.currentPositionMs) / 1000)
                    : 0
                let sec = min(600, max(0, rem))
                self.saveSkipRecord(intro: nil, outro: sec)
                self.showToast("已设置跳过片尾：\(sec) 秒" + (self.context.isPrivate ? "（仅本次内存生效）" : ""))
                self.rebuildMenus()
            },
            UIAction(title: "清除本片跳过设置", attributes: .destructive) { [weak self] _ in
                self?.clearSkipRecord()
                self?.showToast("已清除本片跳过设置")
                self?.rebuildMenus()
            },
        ]
        return UIMenu(
            title: "片头 / 片尾跳过",
            image: MarcoSymbols.image("forward.end.alt.fill", pointSize: 14),
            children: actions
        )
    }

    private enum DoubleTapZoneSlot {
        case left
        case center
        case right

        var menuTitle: String {
            switch self {
            case .left: return "左区双击 (<33%)"
            case .center: return "中区双击 (33%–67%)"
            case .right: return "右区双击 (>67%)"
            }
        }

        var symbolName: String {
            switch self {
            case .left: return "chevron.left.circle"
            case .center: return "largecircle.fill.circle"
            case .right: return "chevron.right.circle"
            }
        }
    }

    private func makeDoubleTapZoneSubmenu(
        for zone: DoubleTapZoneSlot,
        activeAction: DoubleTapZoneAction
    ) -> UIMenu {
        let actions: [UIAction] = DoubleTapZoneAction.allCases.map { action in
            UIAction(
                title: action.title,
                image: MarcoSymbols.image(action.symbolName, pointSize: 14),
                state: action == activeAction ? .on : .off
            ) { [weak self] _ in
                self?.applyDoubleTapZoneAction(action, for: zone)
            }
        }
        return UIMenu(
            title: zone.menuTitle,
            image: MarcoSymbols.image(zone.symbolName, pointSize: 14),
            children: actions
        )
    }

    private func makeDoubleTapZoneMenu() -> UIMenu {
        let prefs = storage.preferences()
        let leftMenu = makeDoubleTapZoneSubmenu(for: .left, activeAction: prefs.doubleTapLeftAction)
        let centerMenu = makeDoubleTapZoneSubmenu(for: .center, activeAction: prefs.doubleTapCenterAction)
        let rightMenu = makeDoubleTapZoneSubmenu(for: .right, activeAction: prefs.doubleTapRightAction)
        return UIMenu(
            title: "双击手势区域自定义",
            image: MarcoSymbols.image("hand.tap", pointSize: 14),
            children: [leftMenu, centerMenu, rightMenu]
        )
    }

    private func applyDoubleTapZoneAction(_ action: DoubleTapZoneAction, for zone: DoubleTapZoneSlot) {
        MarcoHaptics.selection()
        storage.updatePreferences { prefs in
            switch zone {
            case .left:
                prefs.doubleTapLeftAction = action
            case .center:
                prefs.doubleTapCenterAction = action
            case .right:
                prefs.doubleTapRightAction = action
            }
        }
        NotificationCenter.default.post(name: .marcoStateDidChange, object: AppStateStore.shared)
        rebuildMenus()
        showToast("\(zone.menuTitle)：\(action.title)")
    }

    private func makeMoreMenu() -> UIMenu {
        let customizeAction = UIAction(
            title: "自定义播放器工具栏",
            image: MarcoSymbols.image("slider.horizontal.3", pointSize: 14)
        ) { [weak self] _ in
            self?.handleOpenToolbarCustomizerTapped()
        }

        let pipAction = UIAction(
            title: avEngine.state.isPipActive ? "退出画中画" : "画中画小窗",
            image: MarcoSymbols.image("pip", pointSize: 14)
        ) { [weak self] _ in
            self?.handlePipTapped()
        }

        let anime4kAction = UIAction(
            title: anime4kEnabled ? "关闭 Anime4K 超分" : "开启 Anime4K 轻量超分",
            image: MarcoSymbols.image("wand.and.stars", pointSize: 14),
            state: anime4kEnabled ? .on : .off
        ) { [weak self] _ in
            self?.toggleAnime4k()
        }

        let danmakuSettingsAction = UIAction(
            title: "弹幕显示设置",
            image: MarcoSymbols.image("captions.bubble.fill", pointSize: 14)
        ) { [weak self] _ in
            self?.handleDanmakuSettingsTapped()
        }

        var children: [UIMenuElement] = [
            customizeAction,
            makeDoubleTapZoneMenu(),
            pipAction,
            makeDecoderTierMenu(),
            makeAudioTrackMenu(),
            makeAspectMenu(),
            anime4kAction,
            makeLoudnessMenu(),
            makeHdrMenu(),
            makeSleepMenu(),
            danmakuSettingsAction,
        ]
        if !context.isLive {
            children.append(makeSkipMenu())
        }
        return UIMenu(title: "更多播放设置", children: children)
    }

    private func selectAudioTrack(_ id: String?) {
        if activeEngineMode == .avplayer {
            avEngine.selectAudioTrack(id)
        } else {
            mpvMetalView.selectAudioTrack(id: id)
        }
        showToast("已切换音轨")
    }

    private func selectSubtitleTrack(_ id: String?, showBannerToast: Bool = true) {
        if let id = id {
            lastSelectedSubtitleTrackId = id
            isSubtitleVisible = true
        } else {
            isSubtitleVisible = false
            subtitleBackdropView.isHidden = true
            subtitleLabel.text = nil
        }

        if !subtitleTracks.isEmpty {
            subtitleTracks = subtitleTracks.map { track in
                MarcoMediaTrack(
                    id: track.id,
                    title: track.title,
                    language: track.language,
                    isSelected: (id != nil && track.id == id),
                    isBitmapSubtitle: track.isBitmapSubtitle,
                    codec: track.codec
                )
            }
            playbackSession.subtitleTracks = subtitleTracks
        }

        if activeEngineMode == .avplayer {
            avEngine.selectSubtitleTrack(id)
        } else {
            mpvMetalView.selectSubtitleTrack(id: id)
        }
        rebuildMenus()
        if showBannerToast {
            showToast(id == nil ? "已关闭字幕" : "已切换字幕")
        }
    }

    // MARK: - AI Precision Subtitle Refinement & Incomplete-Subtitle Direct Overwrite (AI 精译)

    public var isAiRefinedSubtitleActiveForTesting: Bool {
        isUsingAiRefinedSubtitle
    }

    public var isAiSubtitleOverwritingIncompleteForTesting: Bool {
        isAiSubtitleOverwritingIncomplete
    }

    public var subtitleMenuTitlesForTesting: [String] {
        makeDanmuSubtitleMenu().children.map(\.title)
    }

    public func applyAiRefinedSubtitlesForTesting(
        rawSrt: String,
        refinedCues: [SubtitleCueItem],
        overwriteIncomplete: Bool
    ) {
        originalExternalSubtitleRaw = rawSrt
        originalSubtitleCues = SubtitleDocumentCodec.parse(rawSrt)
        activeSubtitleReport = AiSubtitleRefinementService.analyzeCompleteness(
            cues: originalSubtitleCues,
            videoDurationMs: currentDurationMs
        )
        aiRefinedSubtitleCues = refinedCues
        isUsingAiRefinedSubtitle = true
        isAiSubtitleOverwritingIncomplete = overwriteIncomplete
        isSubtitleVisible = true
        rebuildMenus()
        renderTimeSyncedExternalOrAiSubtitle(at: currentPositionMs)
    }

    private func fetchEpisodeExternalSubtitlesIfNeeded() {
        guard !context.isLive else { return }
        let tracks = resolvedExternalSubtitlesForCurrentEpisode()
        guard !tracks.isEmpty else { return }
        let fallbackHeaders = playbackSession.currentResolvedHeaders.isEmpty
            ? (currentEpisode()?.headers ?? [:])
            : playbackSession.currentResolvedHeaders
        let durationHint = currentDurationMs
        aiSubtitleTask?.cancel()
        aiSubtitleTask = Task { [weak self] in
            guard let self = self else { return }

            for track in tracks {
                if Task.isCancelled { return }
                let rawUrl = track.url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawUrl.isEmpty else { continue }
                let data: Data
                if rawUrl.lowercased().hasPrefix("file://"), let fileUrl = URL(string: rawUrl) {
                    guard let fileData = try? Data(contentsOf: fileUrl), !fileData.isEmpty else { continue }
                    data = fileData
                } else if rawUrl.hasPrefix("/") {
                    guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: rawUrl)), !fileData.isEmpty else { continue }
                    data = fileData
                } else if let url = URL(string: rawUrl) {
                    let subSession = ExternalMediaLibraryDispatcher.sessionFor(allowInvalidCert: track.allowInvalidCert)
                    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
                    req.httpMethod = "GET"
                    let effectiveHeaders = track.headers.isEmpty ? fallbackHeaders : track.headers
                    for (k, v) in effectiveHeaders {
                        req.setValue(v, forHTTPHeaderField: k)
                    }
                    guard let (fetchedData, resp) = try? await subSession.marcoData(for: req),
                          let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                          !fetchedData.isEmpty
                    else { continue }
                    data = fetchedData
                } else {
                    continue
                }

                let text = String(data: data, encoding: .utf8)
                    ?? String(decoding: data, as: UTF8.self)
                let cues = SubtitleDocumentCodec.parse(text)
                guard !cues.isEmpty else { continue }
                if Task.isCancelled { return }

                let report = AiSubtitleRefinementService.analyzeCompleteness(
                    cues: cues,
                    videoDurationMs: max(durationHint, self.currentDurationMs)
                )
                self.originalExternalSubtitleRaw = text
                self.originalSubtitleCues = cues
                self.activeSubtitleReport = report
                self.rebuildMenus()
                self.renderTimeSyncedExternalOrAiSubtitle(at: self.currentPositionMs)

                let aiCfg = self.storage.aiConfig()
                guard aiCfg.enabled && aiCfg.subtitleTranslateEnabled && !self.context.isPrivate else { return }
                if report.isIncomplete && aiCfg.autoOverwriteIncompleteSubtitles {
                    self.showToast("检测到残缺字幕，已自动启动 AI 精译覆盖")
                    self.triggerAiSubtitleRefinement(mode: .overwriteIncomplete, showIntroToast: false)
                } else if aiCfg.subtitleRefinementMode == .alwaysRefine {
                    self.triggerAiSubtitleRefinement(mode: .alwaysRefine, showIntroToast: false)
                }
                return
            }
        }
    }

    private func triggerAiSubtitleRefinement(mode: AiSubtitleRefinementMode, showIntroToast: Bool = true) {
        guard !context.isLive else { return }
        if context.isPrivate {
            showToast("隐私空间已硬性禁用外部 AI 精译请求")
            return
        }
        let aiCfg = storage.aiConfig()
        guard aiCfg.enabled && aiCfg.subtitleTranslateEnabled else {
            showToast("请先在「设置 → 弹幕与字幕 / AI 观影实验室」启用 AI 字幕精译")
            return
        }

        let isOverwrite = (mode == .overwriteIncomplete)
        isSubtitleVisible = true
        isUsingAiRefinedSubtitle = true
        isAiSubtitleOverwritingIncomplete = isOverwrite
        aiSubtitleDisplayStyle = aiCfg.subtitleDisplayStyle

        // If external SRT/VTT/ASS cues are loaded, run full-document batch AI 精译 & direct overwrite
        if !originalExternalSubtitleRaw.isEmpty && !originalSubtitleCues.isEmpty {
            isRefiningSubtitles = true
            rebuildMenus()
            if showIntroToast {
                showToast(isOverwrite ? "AI 精译正在覆盖残缺字幕…" : "AI 精译正在生成替换字幕…")
            }
            let rawText = originalExternalSubtitleRaw
            let workTitle = context.video.title
            let epName = currentEpisode()?.name ?? ""
            let style = aiSubtitleDisplayStyle
            let durMs = currentDurationMs
            let isPriv = context.isPrivate
            aiSubtitleTask?.cancel()
            aiSubtitleTask = Task { [weak self] in
                guard let self = self else { return }
                do {
                    let result = try await self.aiSubtitleRefiner.refineSubtitleDocument(
                        rawSubtitle: rawText,
                        workTitle: workTitle,
                        episodeName: epName,
                        mode: mode,
                        style: style,
                        videoDurationMs: durMs,
                        isPrivateSpace: isPriv,
                        onBatchProgress: { [weak self] (done: Int, total: Int, partialCues: [SubtitleCueItem]) in
                            Task { @MainActor [weak self] in
                                guard let self = self, self.isUsingAiRefinedSubtitle else { return }
                                self.aiRefinedSubtitleCues = partialCues
                                self.renderTimeSyncedExternalOrAiSubtitle(at: self.currentPositionMs)
                                if done == 1 && total > 1 {
                                    self.applyAiRefinedSrtToMpvIfActive(cues: partialCues)
                                }
                            }
                        }
                    )
                    if Task.isCancelled { return }
                    self.aiRefinedSubtitleCues = result.cues
                    self.activeSubtitleReport = result.report
                    self.isRefiningSubtitles = false
                    self.rebuildMenus()
                    self.renderTimeSyncedExternalOrAiSubtitle(at: self.currentPositionMs)
                    self.applyAiRefinedSrtToMpvIfActive(cues: result.cues)
                    if result.overwroteIncomplete {
                        self.showToast("AI 精译已直接覆盖 \(result.refinedCount) 条残缺/未译字幕")
                    } else if result.replacedOriginal {
                        self.showToast("已替换为 AI 精译版本（共 \(result.refinedCount) 条）")
                    } else {
                        self.showToast("原字幕已完整，无需覆盖")
                    }
                } catch {
                    if Task.isCancelled { return }
                    self.isRefiningSubtitles = false
                    self.rebuildMenus()
                    self.showToast("AI 精译失败：\(error.localizedDescription)")
                }
            }
            return
        }

        // Embedded / live-streamed subtitle track mode: activate real-time AI 精译 overlay replacement
        rebuildMenus()
        if showIntroToast {
            showToast(isOverwrite ? "已开启 AI 残缺字幕实时覆盖" : "已切换至 AI 实时精译替换模式")
        }
    }

    private func restoreOriginalMatchedSubtitle() {
        aiSubtitleTask?.cancel()
        liveCueRefineTask?.cancel()
        isRefiningSubtitles = false
        isUsingAiRefinedSubtitle = false
        isAiSubtitleOverwritingIncomplete = false
        isSubtitleVisible = true
        if activeEngineMode == .mpv, let savedId = lastSelectedSubtitleTrackId {
            mpvMetalView.selectSubtitleTrack(id: savedId)
        }
        rebuildMenus()
        renderTimeSyncedExternalOrAiSubtitle(at: currentPositionMs)
        showToast("已恢复原始匹配字幕")
    }

    private func applyAiSubtitleDisplayStyle(_ style: AiSubtitleDisplayStyle) {
        aiSubtitleDisplayStyle = style
        var next = storage.aiConfig()
        next.subtitleDisplayStyle = style
        storage.saveAiConfig(next)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: AppStateStore.shared)
        rebuildMenus()
        if isUsingAiRefinedSubtitle && !aiRefinedSubtitleCues.isEmpty {
            applyAiRefinedSrtToMpvIfActive(cues: aiRefinedSubtitleCues)
        }
        renderTimeSyncedExternalOrAiSubtitle(at: currentPositionMs)
        showToast("精译样式：\(style.title)")
    }

    private func applyAiRefinedSrtToMpvIfActive(cues: [SubtitleCueItem]) {
        guard activeEngineMode == .mpv, !cues.isEmpty else { return }
        let srtContent = SubtitleDocumentCodec.serializeSrt(cues, style: aiSubtitleDisplayStyle)
        guard !srtContent.isEmpty else { return }
        let tempUrl = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_ai_refined_\(UUID().uuidString.prefix(8)).srt")
        do {
            try Data(srtContent.utf8).write(to: tempUrl, options: [.atomic])
            if let old = activeAiRefinedSrtTempUrl {
                try? FileManager.default.removeItem(at: old)
            }
            activeAiRefinedSrtTempUrl = tempUrl
            let title = isAiSubtitleOverwritingIncomplete ? "AI 精译（残缺覆盖版）" : "AI 精译版"
            mpvMetalView.addExternalSubtitle(path: tempUrl.path, title: title, select: true)
        } catch {}
    }

    private func renderTimeSyncedExternalOrAiSubtitle(at positionMs: Int64) {
        guard isSubtitleVisible else { return }
        let activeCues: [SubtitleCueItem]
        if isUsingAiRefinedSubtitle && !aiRefinedSubtitleCues.isEmpty {
            activeCues = aiRefinedSubtitleCues
        } else if !originalSubtitleCues.isEmpty {
            activeCues = originalSubtitleCues
        } else {
            return
        }
        // When libmpv renders the injected SRT natively, avoid double-rendering on AVPlayer pill
        if activeEngineMode == .mpv && activeAiRefinedSrtTempUrl != nil && isUsingAiRefinedSubtitle {
            return
        }
        if let cue = SubtitleDocumentCodec.activeCue(in: activeCues, at: positionMs) {
            let text = isUsingAiRefinedSubtitle ? cue.renderedText(style: aiSubtitleDisplayStyle) : cue.text
            if !text.isEmpty {
                subtitleLabel.text = text
                subtitleBackdropView.isHidden = false
                return
            }
        }
        subtitleBackdropView.isHidden = true
        subtitleLabel.text = nil
    }

    // MARK: - Live TV Channel Switching & EPG Deck

    private func activeLiveChannel() -> LiveChannel? {
        guard context.isLive else { return nil }
        if liveFlatChannels.indices.contains(currentLiveChannelIndex) {
            return liveFlatChannels[currentLiveChannelIndex]
        }
        let name = currentLiveChannelName ?? context.video.title
        let eps = lines.first?.episodes ?? []
        return LiveChannel(
            name: name.isEmpty ? "电视直播" : name,
            group: context.video.remarks.isEmpty ? "电视直播" : context.video.remarks,
            urls: eps.map(\.url),
            logo: context.video.poster,
            streams: eps
        )
    }

    private func liveStreamChoiceCount() -> Int {
        if lines.count > 1 {
            return lines.count
        }
        return lines.first?.episodes.count ?? 0
    }

    private func refreshLiveChannelControlsAvailability() {
        guard context.isLive else { return }
        let hasMultiChannels = liveFlatChannels.count > 1
        prevChannelButton.isEnabled = hasMultiChannels
        prevChannelButton.alpha = hasMultiChannels ? 1.0 : 0.45
        nextChannelButton.isEnabled = hasMultiChannels
        nextChannelButton.alpha = hasMultiChannels ? 1.0 : 0.45
        channelListButton.isEnabled = !liveFlatChannels.isEmpty
        channelListButton.alpha = liveFlatChannels.isEmpty ? 0.5 : 1.0
    }

    private func switchToLiveChannel(at index: Int) {
        guard context.isLive, liveFlatChannels.indices.contains(index) else { return }
        currentLiveChannelIndex = index
        let channel = liveFlatChannels[index]
        currentLiveChannelName = channel.name
        currentLiveEpgSchedule = nil
        let newLine = CmsLine(id: channel.id, name: channel.name, episodes: channel.episodes)
        lines = [newLine]
        currentLineIndex = 0
        currentEpisodeIndex = 0

        refreshMetadataLabels()
        refreshLiveChannelControlsAvailability()
        updateLiveEpgUI()
        refreshLiveEpgForCurrentChannel()
        showToast("正在切换至 \(channel.name)")
        openCurrentEpisode(startPositionMs: 0)
    }

    @objc private func handlePrevLiveChannelTapped() {
        guard context.isLive, liveFlatChannels.count > 1 else {
            showToast("暂无其他可切换频道")
            return
        }
        MarcoHaptics.selection()
        let prevIdx = (currentLiveChannelIndex - 1 + liveFlatChannels.count) % liveFlatChannels.count
        switchToLiveChannel(at: prevIdx)
    }

    @objc private func handleNextLiveChannelTapped() {
        guard context.isLive, liveFlatChannels.count > 1 else {
            showToast("暂无其他可切换频道")
            return
        }
        MarcoHaptics.selection()
        let nextIdx = (currentLiveChannelIndex + 1) % liveFlatChannels.count
        switchToLiveChannel(at: nextIdx)
    }

    @objc private func handleOpenLiveChannelPickerTapped() {
        guard context.isLive, !liveFlatChannels.isEmpty else {
            showToast("暂无频道列表")
            return
        }
        MarcoHaptics.selection()
        let sheet = CinemaLiveChannelPickerSheetController(
            channels: liveFlatChannels,
            selectedIndex: currentLiveChannelIndex
        ) { [weak self] idx in
            self?.switchToLiveChannel(at: idx)
        }
        MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 460, height: 560),
                sourceView: channelListButton,
                wrapInNavigationController: true
            )
        )
    }

    @objc private func handleOpenLiveEpgSheetTapped() {
        guard let ch = activeLiveChannel() else { return }
        MarcoHaptics.selection()
        let sheet = CinemaLiveEpgSheetController(
            channel: ch,
            epgUrls: liveEpgUrls,
            initialSchedule: currentLiveEpgSchedule
        )
        MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 460, height: 560),
                sourceView: liveEpgSheetButton,
                wrapInNavigationController: true
            )
        )
    }

    private func refreshLiveEpgForCurrentChannel() {
        liveEpgTask?.cancel()
        guard context.isLive, let ch = activeLiveChannel() else { return }
        let urls = liveEpgUrls
        let targetId = ch.id
        liveEpgTask = Task { [weak self] in
            if !urls.isEmpty {
                await LiveEpgService.shared.loadEpgSources(urls)
            }
            guard !Task.isCancelled else { return }
            let sched = await LiveEpgService.shared.schedule(for: ch, epgUrls: urls)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self = self, self.activeLiveChannel()?.id == targetId else { return }
                self.currentLiveEpgSchedule = sched
                self.updateLiveEpgUI()
                self.updateSpecBadgesUI()
            }
        }
    }

    private func startLiveEpgTimer() {
        liveEpgTimer?.invalidate()
        liveEpgTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self = self, self.context.isLive else { return }
            self.updateLiveEpgUI()
            self.updateSpecBadgesUI()
        }
    }

    private func updateLiveEpgUI() {
        guard context.isLive, let currentProg = currentLiveEpgSchedule?.currentProgramme() else {
            liveEpgDeckView.isHidden = true
            return
        }
        let nextSuffix: String = {
            if let nextProg = currentLiveEpgSchedule?.nextProgramme() {
                return "  ·  稍后：\(nextProg.title)"
            }
            return ""
        }()
        liveEpgTitleLabel.text = "正在播出：\(currentProg.title)\(nextSuffix)"
        let startStr = Self.clockFormatter.string(from: currentProg.start)
        let endStr = Self.clockFormatter.string(from: currentProg.end)
        liveEpgTimeLabel.text = "\(startStr)–\(endStr)"
        epgProgressBar.progress = Float(min(max(0.02, currentProg.progress()), 1.0))
        liveEpgDeckView.isHidden = false
    }

    // MARK: - Button Handlers

    @objc private func handleCloseTapped() {
        MarcoHaptics.light()
        closePlayer()
    }

    private func completePendingPortraitMiniReturnIfNeeded() {
        pendingPortraitReturnFallbackWorkItem?.cancel()
        pendingPortraitReturnFallbackWorkItem = nil
        guard let completion = pendingPortraitReturnCompletion else { return }
        pendingPortraitReturnCompletion = nil
        completion()
    }

    private func closePlayer() {
        guard !isDismissing else { return }
        isDismissing = true
        persistWatchHistoryIfAllowed(force: true)
        onPlaybackStateChanged?(currentLineIndex, currentEpisodeIndex, currentPositionMs, currentDurationMs)

        let restoreMask: UIInterfaceOrientationMask = {
            guard UIDevice.current.userInterfaceIdiom == .phone else { return preferredOrientationMask }
            let rootVC = view.window?.rootViewController ?? presentingViewController?.view.window?.rootViewController
            if let root = rootVC, !(root is RootNavigationCoordinator) {
                return root.supportedInterfaceOrientations
            }
            return .portrait
        }()

        let canReturnToMiniDetail = (onReturnToMiniDetail != nil) || (!context.isLive && !context.demoPreviewMode)
        if canReturnToMiniDetail {
            shouldPreserveSharedSessionOnDismiss = true

            let performSeamlessMiniReturn: () -> Void = { [weak self] in
                guard let self = self else { return }
                self.isReturningToMiniPortrait = false
                self.pendingPortraitReturnFallbackWorkItem?.cancel()
                self.pendingPortraitReturnFallbackWorkItem = nil
                self.pendingPortraitReturnCompletion = nil

                self.syncStateToSharedSession()
                self.cleanupLocalChromeWithoutStoppingSession()

                let presentingVC = self.presentingViewController
                let sessionToReturn = self.playbackSession
                let returnHandler = self.onReturnToMiniDetail
                let fallbackSite = self.context.site
                let fallbackVideo = self.context.video
                let fallbackLineIdx = self.currentLineIndex
                let fallbackEpIdx = self.currentEpisodeIndex
                let fallbackPosMs = self.currentPositionMs
                let fallbackPosterImage = self.loadedPosterImage
                let isLiveStream = self.context.isLive

                if let returnHandler = returnHandler {
                    // Transfer live stageContainerView into SplitMiniPlayerViewController before
                    // non-animated dismiss so there is zero .coverVertical slide-down & zero black frame.
                    returnHandler(sessionToReturn)
                    self.dismiss(animated: false)
                } else {
                    self.dismiss(animated: false) {
                        if !isLiveStream, let presenter = presentingVC, let site = fallbackSite {
                            let nav: UINavigationController? = {
                                if let coord = presenter as? RootNavigationCoordinator {
                                    return coord.currentActiveNavigationController()
                                }
                                if let coord = presenter.marcoRootCoordinator {
                                    return coord.currentActiveNavigationController()
                                }
                                if let directNav = presenter as? UINavigationController {
                                    return directNav
                                }
                                if let tab = presenter as? UITabBarController {
                                    return tab.selectedViewController as? UINavigationController
                                }
                                return presenter.navigationController
                            }()
                            if let nav = nav {
                                let splitStage2VC = SplitMiniPlayerViewController(
                                    store: AppStateStore.shared,
                                    site: site,
                                    video: fallbackVideo,
                                    aggregatedSources: sessionToReturn.syncedAggregatedSources,
                                    selectedLineIndex: fallbackLineIdx,
                                    selectedEpisodeIndex: fallbackEpIdx,
                                    startPositionMs: fallbackPosMs,
                                    existingSharedSession: sessionToReturn,
                                    initialPosterImage: fallbackPosterImage,
                                    initialDepotOptionId: sessionToReturn.syncedActiveDepotIdentifier
                                )
                                nav.pushViewController(splitStage2VC, animated: false)
                            } else {
                                sessionToReturn.teardown()
                            }
                        } else {
                            sessionToReturn.teardown()
                        }
                    }
                }
            }

            if UIDevice.current.userInterfaceIdiom == .phone && !context.demoPreviewMode {
                // 1. Immediately fade HUD chrome out so video stays unobstructed during return.
                let fadeChrome = {
                    self.hudContainerView.alpha = 0
                    self.subtitleBackdropView.alpha = 0
                    self.portraitSubtitleDanmakuDeck.alpha = 0
                    self.portraitToLandscapeButton.alpha = 0
                    self.toastPill.alpha = 0
                    self.gestureHudSurface.alpha = 0
                    self.skipBannerSurface.alpha = 0
                    self.alwaysClockSurface.alpha = 0
                    self.bufferingContainer.alpha = 0
                }
                if UIAccessibility.isReduceMotionEnabled {
                    fadeChrome()
                } else {
                    UIView.animate(
                        withDuration: 0.10,
                        delay: 0,
                        options: [.curveEaseOut, .beginFromCurrentState],
                        animations: fadeChrome
                    )
                }

                // 2. If currently landscape, rotate to portrait FIRST while docking stageContainer to the
                //    exact top 16:9 mini-player frame, then hand off & dismiss(animated: false).
                if view.bounds.width > view.bounds.height {
                    isReturningToMiniPortrait = true
                    preferredOrientationMask = .portrait
                    pendingPortraitReturnCompletion = performSeamlessMiniReturn
                    requestDeviceOrientation(.portrait)

                    let fallbackWork = DispatchWorkItem { [weak self] in
                        self?.completePendingPortraitMiniReturnIfNeeded()
                    }
                    pendingPortraitReturnFallbackWorkItem = fallbackWork
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: fallbackWork)
                    return
                }

                preferredOrientationMask = restoreMask
                requestDeviceOrientation(restoreMask)
                performSeamlessMiniReturn()
                return
            }

            if UIDevice.current.userInterfaceIdiom == .phone {
                preferredOrientationMask = restoreMask
                if !context.demoPreviewMode || restoreMask != .portrait {
                    requestDeviceOrientation(restoreMask)
                }
            }
            performSeamlessMiniReturn()
            return
        }

        // Non-mini-return dismissal (Live TV without mini return / demo preview without mini return)
        if UIDevice.current.userInterfaceIdiom == .phone {
            preferredOrientationMask = restoreMask
            if !context.demoPreviewMode || restoreMask != .portrait {
                requestDeviceOrientation(restoreMask)
            }
        }
        shouldPreserveSharedSessionOnDismiss = false
        teardownAllResources()
        dismiss(animated: !context.demoPreviewMode)
    }

    private func currentFavoriteSiteKey() -> String {
        context.site?.key ?? "direct"
    }

    private func refreshFavoriteButtonAppearance() {
        guard !context.isLive else {
            topFavoriteButton.isHidden = true
            return
        }
        let isFav = storage.isFavorite(site: currentFavoriteSiteKey(), id: context.video.id)
        topFavoriteButton.setSymbol(isFav ? "heart.fill" : "heart", pointSize: 15)
        topFavoriteButton.tintColor = isFav ? UIColor(red: 1.0, green: 0.32, blue: 0.44, alpha: 1.0) : .white
        topFavoriteButton.accessibilityLabel = isFav ? "取消收藏" : "收藏"
    }

    @objc private func handleTopDownloadTapped() {
        guard !context.isLive else { return }
        MarcoHaptics.selection()
        if context.isPrivate || context.site?.isEffectivelyPrivate == true {
            showToast(DownloadManager.privacyBlockedMessage)
            return
        }
        if context.demoPreviewMode {
            showToast("演示模式已模拟加入离线下载队列")
            return
        }
        guard let site = context.site, let line = currentLine(), let ep = currentEpisode() else {
            showToast("当前片源暂无可离线缓存的剧集")
            return
        }
        let targetVideo = context.video
        let task = DownloadTask(
            id: "\(site.key)_\(targetVideo.id)_\(line.id)_\(currentEpisodeIndex)",
            siteKey: site.key,
            siteName: site.name,
            siteApi: site.api,
            siteType: site.type,
            videoId: targetVideo.id,
            title: targetVideo.title,
            poster: targetVideo.poster,
            lineName: line.name,
            episodeName: ep.name,
            episodeIndex: currentEpisodeIndex,
            sourceUrl: ep.url,
            headers: ep.headers,
            sourceSite: site,
            isPrivate: site.isEffectivelyPrivate,
            subscriptionId: site.subscriptionId
        )
        let manager = AppStateStore.shared.downloadManager
        Task { [weak self] in
            let res = await manager.enqueue(task)
            await MainActor.run {
                if res.status == .failed {
                    self?.showToast("加入离线缓存失败，请稍后重试")
                } else {
                    self?.showToast("已加入离线缓存：\(ep.name)")
                }
            }
        }
    }

    @objc private func handleTopFavoriteTapped() {
        guard !context.isLive else { return }
        MarcoHaptics.light()
        if let iv = topFavoriteButton.imageView {
            MarcoSymbols.bounce(iv)
        }
        let siteKey = currentFavoriteSiteKey()
        let nowFav = storage.toggleFavorite(
            site: siteKey,
            video: context.video,
            isPrivateSpace: context.isPrivate
        )
        if context.isPrivate {
            NotificationCenter.default.post(name: .marcoStateDidChange, object: AppStateStore.shared)
        } else {
            AppStateStore.shared.notifyMutatedPublicData()
        }
        refreshFavoriteButtonAppearance()
        if let window = view.window {
            FavoritePostcardFlightOverlay.play(
                in: window,
                video: context.video,
                posterImage: loadedPosterImage,
                isFavorite: nowFav
            )
        }
    }

    private func resolveNonLoopbackCastURL() -> URL? {
        let rawOriginal = currentOriginalStreamURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let origUrl = URL(string: rawOriginal),
           let scheme = origUrl.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           !Self.isLoopbackHost(origUrl.host)
        {
            return origUrl
        }
        return currentResolvedURL
    }

    @objc private func handlePlayPauseTapped() {
        MarcoHaptics.light()
        togglePlayPause()
    }

    @objc private func handleSkipBackward15() {
        MarcoHaptics.light()
        seekRelative(deltaMs: -15_000)
    }

    @objc private func handleSkipForward15() {
        MarcoHaptics.light()
        seekRelative(deltaMs: 15_000)
    }

    @objc private func handlePreviousEpisodeTapped() {
        MarcoHaptics.light()
        guard hasPreviousEpisode() else {
            showToast("已是第一集")
            return
        }
        switchToEpisode(index: currentEpisodeIndex - 1, startPositionMs: 0)
    }

    @objc private func handleNextEpisodeTapped() {
        MarcoHaptics.light()
        advanceToNextEpisode(autoTriggered: false)
    }

    @objc private func handleToolbarAnime4kTapped() {
        MarcoHaptics.selection()
        toggleAnime4k()
    }

    @objc private func handleTogglePresentationModeTapped() {
        MarcoHaptics.light()
        let nextMode: CinemaPresentationMode = (presentationMode == .portraitCinema)
            ? .landscapeCinema
            : .portraitCinema
        setPresentationMode(nextMode, animated: true)
    }

    @objc private func handlePortraitToLandscapeTapped() {
        MarcoHaptics.light()
        setPresentationMode(.landscapeCinema, animated: true)
    }

    @objc private func handleOpenToolbarCustomizerTapped() {
        MarcoHaptics.selection()
        PlayerToolbarCustomizerViewController.presentSheet(
            from: self,
            store: AppStateStore.shared
        ) { [weak self] _ in
            self?.rebuildCustomizableBottomToolbar()
        }
    }

    @objc private func handlePipTapped() {
        MarcoHaptics.selection()
        if context.demoPreviewMode {
            showToast("预览模式下不支持系统画中画")
            return
        }
        if activeEngineMode == .mpv {
            hotSwitchEngine(to: .avplayer, persistPreference: false, reason: "已切换至 AVPlayer 以支持系统画中画")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                _ = self?.avEngine.startPictureInPicture()
            }
            return
        }
        if avEngine.state.isPipActive {
            avEngine.stopPictureInPicture()
        } else {
            if !avEngine.startPictureInPicture() {
                showToast("请等待画面缓冲就绪后再开启画中画")
            }
        }
    }

    private func makePostureAwareModalOptions(
        detents: [MarcoModalDetent] = [.medium, .large],
        preferredFormSheetSize: CGSize,
        sourceView: UIView?,
        wrapInNavigationController: Bool
    ) -> MarcoModalOptions {
        let snapshot = activePostureSnapshot ?? MarcoFormFactorPostureCoordinator.shared.snapshot(for: self)
        if snapshot.isDuoUnfoldedDualCabin {
            let modalRect = snapshot.singlePaneModalRect
            let safeSize = CGSize(
                width: min(preferredFormSheetSize.width, max(280.0, modalRect.width)),
                height: min(preferredFormSheetSize.height, max(320.0, modalRect.height))
            )
            if let anchor = sourceView, anchor.window != nil {
                let anchorFrame = anchor.convert(anchor.bounds, to: view)
                let overlapsHinge = !snapshot.hingeOcclusionRect.isEmpty
                    && anchorFrame.intersects(snapshot.hingeOcclusionRect)
                let spansBothPanes = !snapshot.hingeOcclusionRect.isEmpty
                    && anchorFrame.minX < snapshot.hingeOcclusionRect.minX
                    && anchorFrame.maxX > snapshot.hingeOcclusionRect.maxX
                if !overlapsHinge && !spansBothPanes {
                    return MarcoModalOptions(
                        detents: detents,
                        preferredFormSheetSize: safeSize,
                        sourceView: anchor,
                        sourceRect: anchor.bounds,
                        permittedArrowDirections: [.up, .down],
                        wrapInNavigationController: wrapInNavigationController
                    )
                }
            }
            let safeAnchorRect = CGRect(
                x: modalRect.midX - 1.0,
                y: modalRect.minY + 12.0,
                width: 2.0,
                height: 2.0
            )
            return MarcoModalOptions(
                detents: detents,
                preferredFormSheetSize: safeSize,
                sourceView: view,
                sourceRect: safeAnchorRect,
                permittedArrowDirections: [],
                wrapInNavigationController: wrapInNavigationController
            )
        }

        if snapshot.isDuoTabletop {
            let modalRect = snapshot.singlePaneModalRect
            let safeHeight = max(240.0, modalRect.height)
            let safeSize = CGSize(
                width: min(preferredFormSheetSize.width, max(280.0, modalRect.width)),
                height: min(preferredFormSheetSize.height, safeHeight)
            )
            let tabletopDetents: [MarcoModalDetent] = [.fixedHeight(safeHeight), .medium]
            return MarcoModalOptions(
                detents: tabletopDetents,
                initialDetent: .fixedHeight(safeHeight),
                preferredFormSheetSize: safeSize,
                sourceView: view,
                sourceRect: modalRect,
                permittedArrowDirections: [],
                wrapInNavigationController: wrapInNavigationController
            )
        }

        return MarcoModalOptions(
            detents: detents,
            preferredFormSheetSize: preferredFormSheetSize,
            sourceView: sourceView,
            wrapInNavigationController: wrapInNavigationController
        )
    }

    @objc private func handleDlnaCastTapped() {
        MarcoHaptics.selection()
        let sheet = CinemaDlnaCastSheetController(
            castService: castService,
            mediaURL: resolveNonLoopbackCastURL(),
            mediaTitle: effectiveDisplayTitle()
        )
        MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 460, height: 520),
                sourceView: topCastButton,
                wrapInNavigationController: true
            )
        )
    }

    @objc private func handleEpisodesTapped() {
        MarcoHaptics.selection()
        guard let line = currentLine(), !line.episodes.isEmpty else {
            showToast("当前片源暂无剧集列表")
            return
        }
        let sheet = CinemaEpisodesSheetController(
            lineName: line.name,
            episodes: line.episodes,
            selectedIndex: currentEpisodeIndex,
            descending: storage.preferences().episodesDescending,
            onToggleOrder: { [weak self] desc in
                self?.storage.updatePreferences { $0.episodesDescending = desc }
            },
            onSelectEpisode: { [weak self] idx in
                self?.switchToEpisode(index: idx, startPositionMs: 0)
            }
        )
        MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 480, height: 540),
                sourceView: vodToolbarButtonsById["episodes"] ?? bottomBarSurface,
                wrapInNavigationController: true
            )
        )
    }

    @objc private func handleOpenCascadingRouteSheetTapped() {
        MarcoHaptics.selection()
        _ = openCascadingRouteSheet(animated: true)
    }

    @discardableResult
    public func openCascadingRouteSheet(animated: Bool = true) -> CinemaCascadingRouteSheetController {
        let sheet = CinemaCascadingRouteSheetController(
            store: AppStateStore.shared,
            cmsClient: cmsClient,
            storage: storage,
            currentVideo: context.video,
            currentSite: context.site,
            currentLines: lines,
            currentLineIndex: currentLineIndex,
            aggregatedSources: context.aggregatedSources,
            activeDepotIdentifier: context.activeDepotIdentifier,
            demoPreviewMode: context.demoPreviewMode
        ) { [weak self] selection in
            self?.applyCascadingRouteSelection(selection)
        }
        sheet.overrideUserInterfaceStyle = .dark

        let presented = MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 540, height: 520),
                sourceView: vodToolbarButtonsById["lines"] ?? bottomBarSurface,
                wrapInNavigationController: false
            ),
            animated: animated
        )
        presented.overrideUserInterfaceStyle = .dark
        sheet.overrideUserInterfaceStyle = .dark
        return sheet
    }

    private func applyCascadingRouteSelection(_ selection: CinemaCascadingRouteSelection) {
        let carryPos = currentPositionMs
        let safeLines = selection.lines.isEmpty ? selection.video.lines : selection.lines
        let safeLineIdx = safeLines.isEmpty ? 0 : min(max(0, selection.lineIndex), safeLines.count - 1)
        let nextEpCount = safeLines.indices.contains(safeLineIdx) ? safeLines[safeLineIdx].episodes.count : 0
        let safeEpIdx = nextEpCount > 0 ? min(max(0, currentEpisodeIndex), nextEpCount - 1) : 0

        context = CinemaPlayerLaunchContext(
            video: selection.video,
            site: selection.site,
            lines: safeLines,
            initialLineIndex: safeLineIdx,
            initialEpisodeIndex: safeEpIdx,
            startPositionMs: carryPos,
            isLive: context.isLive,
            isPrivate: selection.site.isEffectivelyPrivate,
            liveChannelName: context.liveChannelName,
            directStreamURL: nil,
            directHeaders: [:],
            demoPreviewMode: context.demoPreviewMode,
            liveFlatChannels: context.liveFlatChannels,
            liveChannelIndex: context.liveChannelIndex,
            liveEpgUrls: context.liveEpgUrls,
            initialPresentationMode: presentationMode,
            aggregatedSources: selection.aggregatedSources,
            activeDepotIdentifier: selection.depotOptionId
        )
        lines = safeLines
        currentLineIndex = safeLineIdx
        currentEpisodeIndex = safeEpIdx

        syncStateToSharedSession()
        refreshFavoriteButtonAppearance()
        refreshMetadataLabels()
        rebuildMenus()
        loadPosterArtworkForNowPlaying()

        let lineName = currentLine()?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "默认线路"
        showToast("已切换：\(selection.site.name) · \(lineName)")
        openCurrentEpisode(startPositionMs: carryPos)
    }

    @objc private func handleDanmakuToggleTapped() {
        MarcoHaptics.selection()
        let nextEnabled = !danmakuView.isDanmakuEnabled
        danmakuView.isDanmakuEnabled = nextEnabled
        danmuSettings.enabled = nextEnabled
        storage.saveDanmuSettings(danmuSettings)
        refreshDanmakuButtonAppearance()
        rebuildMenus()
        if nextEnabled && !context.demoPreviewMode {
            fetchDanmakuForCurrentEpisode()
        }
        showToast(nextEnabled ? "弹幕已开启" : "弹幕已关闭")
    }

    @objc private func handleDanmakuSettingsTapped() {
        MarcoHaptics.selection()
        let sheet = CinemaDanmakuSettingsSheetController(
            settings: danmuSettings,
            onChange: { [weak self] updated in
                guard let self = self else { return }
                self.danmuSettings = updated
                self.danmakuView.applySettings(updated)
                self.danmakuView.isDanmakuEnabled = updated.enabled
                self.storage.saveDanmuSettings(updated)
                self.refreshDanmakuButtonAppearance()
                self.rebuildMenus()
            }
        )
        MarcoModalPresenter.present(
            sheet,
            from: self,
            options: makePostureAwareModalOptions(
                detents: [.medium],
                preferredFormSheetSize: CGSize(width: 420, height: 460),
                sourceView: vodToolbarButtonsById["danmu_subtitle"] ?? vodToolbarButtonsById["more"] ?? bottomBarSurface,
                wrapInNavigationController: true
            )
        )
    }

    @objc private func handleLockToggleTapped() {
        MarcoHaptics.medium()
        isScreenLocked.toggle()
        let symbol = isScreenLocked ? "lock.fill" : "lock.open"
        lockToggleButton.setSymbol(symbol, pointSize: 16)
        if isScreenLocked {
            setHudVisible(false, animated: true)
            showToast("已锁定屏幕手势")
        } else {
            setHudVisible(true, animated: true)
            showToast("已解除屏幕锁定")
        }
    }

    @objc private func handleOrientationToggleTapped() {
        MarcoHaptics.light()
        let nextMode: CinemaPresentationMode = (presentationMode == .portraitCinema)
            ? .landscapeCinema
            : .portraitCinema
        setPresentationMode(nextMode, animated: true)
    }

    @objc private func handleToggleRemainingTimeDisplay() {
        showRemainingTime.toggle()
        updateScrubberUI()
    }

    @objc private func handleErrorAuthActionTapped() {
        MarcoHaptics.selection()
        guard let issue = pendingNetdiskAuthIssue else {
            ConfigCenterViewController.presentSheet(from: self, store: AppStateStore.shared)
            return
        }
        let canonicalKey = NetdiskService.canonicalDriveKey(issue.driveKey)
        let provider = NetdiskProvider.fromKey(canonicalKey)
        guard let driveKind = NetdiskDriveKind(identifier: canonicalKey) else {
            ConfigCenterViewController.presentSheet(
                from: self,
                store: AppStateStore.shared,
                initialDriveFilter: provider
            )
            return
        }
        let driveName = NetdiskDriveInfo.info(for: canonicalKey)?.providerName ?? driveKind.displayName

        NetdiskWebAuthViewController.present(
            from: self,
            drive: driveKind,
            urlString: nil,
            qrUrlString: ""
        ) { [weak self] result in
            guard let self = self, let result = result else { return }
            switch result {
            case .credential(let raw):
                self.saveNetdiskAuthCredentialAndRetry(
                    rawCredential: raw,
                    driveKey: driveKind.providerKey,
                    driveName: driveName
                )
            case .bizExt(let biz):
                if let refreshToken = NetdiskService.extractAliRefreshTokenFromBizExt(biz) {
                    self.saveNetdiskAuthCredentialAndRetry(
                        rawCredential: "ali_token=\(refreshToken)",
                        driveKey: driveKind.providerKey,
                        driveName: driveName
                    )
                } else {
                    self.showToast("未能解析\(driveName)网页回调，请使用扫码登录")
                    ConfigCenterViewController.presentSheet(
                        from: self,
                        store: AppStateStore.shared,
                        initialDriveFilter: provider
                    )
                }
            case .openScanApp:
                ConfigCenterViewController.presentSheet(
                    from: self,
                    store: AppStateStore.shared,
                    initialDriveFilter: provider
                )
            }
        }
    }

    private func saveNetdiskAuthCredentialAndRetry(
        rawCredential: String,
        driveKey: String,
        driveName: String
    ) {
        let trimmed = rawCredential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("未获取到有效的\(driveName)授权凭证")
            return
        }
        setBufferingOverlay(visible: true, text: "正在验证并保存\(driveName)授权...")
        Task { [weak self] in
            guard let self = self else { return }
            do {
                var normalized = NetdiskSessionValidator.normalizeCredential(
                    driveKey: driveKey,
                    rawCredential: trimmed
                )
                if driveKey == "quark" {
                    normalized = try await AppStateStore.shared.netdiskService.validateQuarkSessionCookie(normalized)
                } else if !NetdiskSessionValidator.isUsable(driveKey: driveKey, credential: normalized) {
                    throw MarcoError.invalidFormat("\(driveName)授权凭证无效，请重新登录")
                }
                try self.storage.setNetdiskCredential(normalized, for: driveKey)
                await MainActor.run {
                    self.pendingNetdiskAuthIssue = nil
                    self.pendingNetdiskAuthPriorCredential = ""
                    self.errorAuthActionButton.isHidden = true
                    self.errorOverlaySurface.isHidden = true
                    _ = AppStateStore.shared.syncAllNetdiskCredentials()
                    MarcoHaptics.success()
                    self.showToast("\(driveName)授权成功，正在继续播放")
                    self.openCurrentEpisode(startPositionMs: self.currentPositionMs)
                }
            } catch {
                await MainActor.run {
                    MarcoHaptics.error()
                    self.setBufferingOverlay(visible: false, text: nil)
                    self.showToast(error.localizedDescription)
                }
            }
        }
    }

    @objc private func handleErrorRetryTapped() {
        pendingNetdiskAuthIssue = nil
        pendingNetdiskAuthPriorCredential = ""
        errorAuthActionButton.isHidden = true
        errorOverlaySurface.isHidden = true
        openCurrentEpisode(startPositionMs: currentPositionMs)
    }

    @objc private func handleErrorSwitchLineTapped() {
        pendingNetdiskAuthIssue = nil
        pendingNetdiskAuthPriorCredential = ""
        errorAuthActionButton.isHidden = true
        if lines.count > 1 {
            errorOverlaySurface.isHidden = true
            let nextLine = (currentLineIndex + 1) % lines.count
            switchToLine(index: nextLine)
            return
        }
        if context.isLive, let epCount = lines.first?.episodes.count, epCount > 1 {
            errorOverlaySurface.isHidden = true
            let nextEp = (currentEpisodeIndex + 1) % epCount
            showToast("已切换至备用直播线路 \(nextEp + 1)")
            switchToEpisode(index: nextEp, startPositionMs: 0)
            return
        }
        if !context.isLive {
            errorOverlaySurface.isHidden = true
            _ = openCascadingRouteSheet(animated: true)
            return
        }
        showToast("暂无其他备用线路")
    }

    // MARK: - Precision Scrubber Handlers (Thumb Halo + Floating Time Preview Bubble)

    private func updateScrubberPreviewOverlay(targetMs: Int64) {
        let trackRect = progressSlider.trackRect(forBounds: progressSlider.bounds)
        let thumbRect = progressSlider.thumbRect(
            forBounds: progressSlider.bounds,
            trackRect: trackRect,
            value: progressSlider.value
        )
        let thumbMidX = thumbRect.midX
        scrubThumbHaloCenterXConstraint?.constant = thumbMidX
        scrubPreviewCenterXConstraint?.constant = thumbMidX

        let deltaMs = targetMs - scrubStartPositionMs
        let sign = deltaMs >= 0 ? "+" : "-"
        scrubPreviewLabel.text = "\(Self.formatTime(ms: targetMs)) (\(sign)\(Self.formatTime(ms: abs(deltaMs))))"
        scrubberContainer.layoutIfNeeded()
        hudContainerView.layoutIfNeeded()
    }

    @objc private func handleScrubberTouchDown() {
        isScrubbing = true
        scrubStartPositionMs = currentPositionMs
        cancelHudAutoHide()
        guard currentDurationMs > 0 else { return }

        let targetMs = Int64((Double(progressSlider.value) * Double(currentDurationMs)).rounded())
        updateScrubberPreviewOverlay(targetMs: targetMs)
        scrubThumbHaloView.isHidden = false
        scrubPreviewBubble.isHidden = false
        scrubThumbHaloView.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        scrubPreviewBubble.transform = CGAffineTransform(translationX: 0, y: 6).scaledBy(x: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.scrubThumbHaloView.alpha = 1
            self.scrubThumbHaloView.transform = .identity
            self.scrubPreviewBubble.alpha = 1
            self.scrubPreviewBubble.transform = .identity
        }
    }

    @objc private func handleScrubberValueChanged() {
        guard currentDurationMs > 0 else { return }
        let targetMs = Int64((Double(progressSlider.value) * Double(currentDurationMs)).rounded())
        elapsedTimeLabel.text = Self.formatTime(ms: targetMs)
        let remMs = max(0, currentDurationMs - targetMs)
        remainingTimeLabel.text = showRemainingTime ? "-\(Self.formatTime(ms: remMs))" : Self.formatTime(ms: currentDurationMs)
        updateScrubberPreviewOverlay(targetMs: targetMs)
    }

    @objc private func handleScrubberTouchUp() {
        isScrubbing = false
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
            self.scrubThumbHaloView.alpha = 0
            self.scrubPreviewBubble.alpha = 0
        }) { _ in
            if !self.isScrubbing {
                self.scrubThumbHaloView.isHidden = true
                self.scrubPreviewBubble.isHidden = true
            }
        }
        guard currentDurationMs > 0 else { return }
        let targetMs = Int64((Double(progressSlider.value) * Double(currentDurationMs)).rounded())
        seekToPosition(ms: targetMs)
    }

    // MARK: - Magic Keyboard Shortcuts

    @objc private func handleKeyTogglePlayPause() { togglePlayPause() }
    @objc private func handleKeySeekBackward() { seekRelative(deltaMs: -10_000) }
    @objc private func handleKeySeekForward() { seekRelative(deltaMs: 10_000) }
    @objc private func handleKeyVolumeUp() {
        let next = avEngine.setSystemVolume(avEngine.currentSystemVolume() + 0.1)
        showTemporaryGesturePill(symbol: "speaker.wave.2.fill", text: "\(Int((next * 100).rounded()))%", progress: next)
    }
    @objc private func handleKeyVolumeDown() {
        let next = avEngine.setSystemVolume(avEngine.currentSystemVolume() - 0.1)
        showTemporaryGesturePill(
            symbol: next <= 0.01 ? "speaker.slash.fill" : "speaker.wave.1.fill",
            text: "\(Int((next * 100).rounded()))%",
            progress: next
        )
    }
    @objc private func handleKeyClose() { closePlayer() }
    @objc private func handleKeyToggleDanmaku() {
        guard !context.isLive else { return }
        handleDanmakuToggleTapped()
    }
    @objc private func handleKeyOpenEpisodes() {
        if context.isLive {
            handleOpenLiveChannelPickerTapped()
        } else {
            handleEpisodesTapped()
        }
    }

    // MARK: - HUD Visibility & Visual Updates

    private func applyHudVisibilityStateForCurrentPosture() {
        let snapshot = activePostureSnapshot ?? resolvedPostureSnapshot()
        let isTabletop = snapshot.isDuoTabletop
        let visible = isHudVisible

        alwaysClockSurface.isHidden = !alwaysShowClock
        let isPortraitHorizontalStage = shouldUsePortraitHorizontalDeck(
            snapshot: snapshot,
            effectiveSize: view.bounds.size
        )
        if !isPortraitHorizontalStage {
            danmakuTopConstraint?.constant = isTabletop ? 12 : (visible ? 88 : 12)
            let safeOffset = DuoPostureLayoutMath.subtitleSafeBottomOffset(
                for: snapshot.metrics,
                safeAreaBottom: Double(view.safeAreaInsets.bottom),
                isHudVisible: visible
            )
            subtitleBottomConstraint?.constant = -CGFloat(safeOffset)
        }

        if isTabletop {
            // Tabletop Cinema Mode: top screen stays 100% pure unobstructed video stage (`topHudContainer` hidden),
            // while the dedicated lower touch console (`duoTabletopDeckAccessoryBar` + transport + `bottomBarSurface`)
            // remains touch-accessible strictly below the horizontal fold crease!
            hudContainerView.alpha = 1.0
            hudContainerView.isUserInteractionEnabled = true
            topHudContainer.isHidden = true
            topHudContainer.alpha = 0.0
            topHudContainer.isUserInteractionEnabled = false
            topScrimLayer.opacity = 0.0
            bottomScrimLayer.opacity = 0.0
            duoTabletopDeckAccessoryBar.isHidden = false
            duoTabletopDeckAccessoryBar.alpha = isScreenLocked ? 0.45 : 1.0
            duoTabletopDeckAccessoryBar.isUserInteractionEnabled = !isScreenLocked
            bottomBarSurface.alpha = isScreenLocked ? 0.45 : 1.0
            bottomBarSurface.isUserInteractionEnabled = !isScreenLocked
            centerTransportStack.alpha = isScreenLocked ? 0.0 : 1.0
            centerTransportStack.isUserInteractionEnabled = !isScreenLocked
            portraitToLandscapeButton.alpha = 0.0
        } else {
            hudContainerView.alpha = visible ? 1.0 : 0.0
            hudContainerView.isUserInteractionEnabled = visible
            topHudContainer.isHidden = false
            topHudContainer.alpha = 1.0
            topHudContainer.isUserInteractionEnabled = true
            topScrimLayer.opacity = 1.0
            bottomScrimLayer.opacity = 1.0
            duoTabletopDeckAccessoryBar.isHidden = true
            duoTabletopDeckAccessoryBar.alpha = 0.0
            duoTabletopDeckAccessoryBar.isUserInteractionEnabled = false
            bottomBarSurface.alpha = 1.0
            bottomBarSurface.isUserInteractionEnabled = true
            centerTransportStack.alpha = 1.0
            centerTransportStack.isUserInteractionEnabled = true
            portraitToLandscapeButton.alpha = (presentationMode == .portraitCinema) ? 1.0 : 0.0
        }

        lockToggleButton.alpha = (visible || isScreenLocked) ? (isScreenLocked ? 0.65 : 1.0) : 0.0
        alwaysClockSurface.alpha = (alwaysShowClock && !visible) ? 0.82 : 0.0
    }

    private func setHudVisible(_ visible: Bool, animated: Bool) {
        isHudVisible = visible
        let changes = {
            self.applyHudVisibilityStateForCurrentPosture()
            self.view.layoutIfNeeded()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: changes)
        } else {
            changes()
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        if visible {
            scheduleHudAutoHide()
        } else {
            cancelHudAutoHide()
        }
    }

    private func flashLockButton() {
        lockToggleButton.alpha = 1.0
        UIView.animate(withDuration: 0.25, delay: 1.6, options: [.allowUserInteraction], animations: {
            self.lockToggleButton.alpha = self.isScreenLocked ? 0.35 : 0.0
        })
    }

    private func scheduleHudAutoHide() {
        cancelHudAutoHide()
        guard isPlaying, !isScrubbing, !context.demoPreviewMode else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isPlaying, !self.isScrubbing else { return }
            self.setHudVisible(false, animated: true)
        }
        hudAutoHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: work)
    }

    private func cancelHudAutoHide() {
        hudAutoHideWorkItem?.cancel()
        hudAutoHideWorkItem = nil
    }

    private func showToast(_ message: String) {
        toastHideWorkItem?.cancel()
        toastLabel.text = message
        toastPill.isHidden = false
        toastPill.alpha = 0
        UIView.animate(withDuration: 0.18) {
            self.toastPill.alpha = 1
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UIView.animate(withDuration: 0.22, animations: {
                self.toastPill.alpha = 0
            }) { _ in
                if self.toastPill.alpha == 0 {
                    self.toastPill.isHidden = true
                }
            }
        }
        toastHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    private func setBufferingOverlay(visible: Bool, text: String?) {
        isBuffering = visible
        playbackSession.isBuffering = visible
        if let text = text {
            bufferingLabel.text = text
        }
        bufferingContainer.isHidden = !visible
        if visible {
            bufferingIndicator.startAnimating()
        } else {
            bufferingIndicator.stopAnimating()
        }
    }

    private func showPlaybackError(_ detail: String) {
        if let authIssue = MarcoError.inferNetdiskAuthIssue(from: detail) {
            showNetdiskAuthError(authIssue)
            return
        }
        pendingNetdiskAuthIssue = nil
        pendingNetdiskAuthPriorCredential = ""
        errorTitleLabel.text = "播放暂时遇到问题"
        errorDetailLabel.text = detail
        errorAuthActionButton.isHidden = true
        let canSwitchLine = lines.count > 1 || (context.isLive && (lines.first?.episodes.count ?? 0) > 1)
        errorSwitchLineButton.isHidden = !canSwitchLine
        errorOverlaySurface.isHidden = false
        setHudVisible(true, animated: true)
    }

    private func showNetdiskAuthError(_ issue: (driveKey: String, isExpired: Bool, message: String)) {
        let canonicalKey = NetdiskService.canonicalDriveKey(issue.driveKey)
        pendingNetdiskAuthIssue = (canonicalKey, issue.isExpired, issue.message)
        pendingNetdiskAuthPriorCredential = storage.netdiskCredential(for: canonicalKey)

        let driveName = NetdiskDriveInfo.info(for: canonicalKey)?.providerName
            ?? NetdiskDriveKind(identifier: canonicalKey)?.displayName
            ?? "网盘"
        errorTitleLabel.text = issue.isExpired ? "\(driveName)授权已失效" : "需要登录\(driveName)"
        errorDetailLabel.text = issue.message
        errorAuthActionButton.setContent(title: "扫码 / 授权登录", symbolName: "qrcode.viewfinder")
        errorAuthActionButton.isHidden = false

        let canSwitchLine = lines.count > 1 || (context.isLive && (lines.first?.episodes.count ?? 0) > 1)
        errorSwitchLineButton.isHidden = !canSwitchLine
        errorOverlaySurface.isHidden = false
        setHudVisible(true, animated: true)
    }

    private func refreshMetadataLabels() {
        if context.isLive {
            titleLabel.text = effectiveDisplayTitle()
            if let ch = activeLiveChannel() {
                liveStationBadgeView.isHidden = false
                liveStationBadgeView.configure(channel: ch)
            } else {
                liveStationBadgeView.isHidden = true
            }
        } else {
            liveStationBadgeView.isHidden = true
            let baseTitle = effectiveDisplayTitle()
            if let ep = currentEpisode() {
                let epName = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !epName.isEmpty && epName != baseTitle && !baseTitle.contains(epName) {
                    titleLabel.text = "\(baseTitle) · \(epName)"
                } else {
                    titleLabel.text = baseTitle
                }
            } else {
                titleLabel.text = baseTitle
            }
        }
        updateSpecBadgesUI()
        updateLiveEpgUI()
    }

    private func updateSpecBadgesUI() {
        // 1. Live pulsing badge
        livePulseBadgeView.isHidden = !context.isLive
        if context.isLive {
            livePulseBadgeView.startPulseIfNeeded()
        } else {
            livePulseBadgeView.stopPulse()
        }

        // 2. Real Decoded Resolution Badge (strictly derived from actual decoded MediaTrackSpec — NEVER fake!)
        let w = currentTrackSpec.width
        let h = currentTrackSpec.height
        if w > 0 || h > 0 {
            let resLabel: String
            let isUltraHd: Bool
            if w >= 7000 || h >= 4000 {
                resLabel = "8K UHD"
                isUltraHd = true
            } else if w >= 3600 || h >= 2000 {
                resLabel = "4K UHD"
                isUltraHd = true
            } else if w >= 2400 || h >= 1300 {
                resLabel = "2K QHD"
                isUltraHd = false
            } else if w >= 1800 || h >= 1000 {
                resLabel = "1080P FHD"
                isUltraHd = false
            } else if w >= 1200 || h >= 680 {
                resLabel = "720P HD"
                isUltraHd = false
            } else {
                resLabel = "\(h > 0 ? h : w)P"
                isUltraHd = false
            }
            resolutionBadgePill.isHidden = false
            if isUltraHd {
                resolutionBadgePill.configure(
                    text: resLabel,
                    textColor: UIColor(red: 1.0, green: 0.90, blue: 0.56, alpha: 1.0),
                    fillColor: UIColor(red: 0.96, green: 0.76, blue: 0.25, alpha: 0.24),
                    borderColor: UIColor(red: 1.0, green: 0.85, blue: 0.44, alpha: 0.65)
                )
            } else {
                resolutionBadgePill.configure(
                    text: resLabel,
                    textColor: .white,
                    fillColor: UIColor.white.withAlphaComponent(0.18),
                    borderColor: UIColor.white.withAlphaComponent(0.36)
                )
            }
        } else {
            resolutionBadgePill.isHidden = true
        }

        // 3. Gilded Gold Dolby Vision / HDR10+ / HDR10 / HLG / HDR Badge
        let drLabel: String?
        if currentTrackSpec.isDolbyVision {
            drLabel = "杜比视界 Dolby Vision"
        } else if currentTrackSpec.isHdr10Plus {
            drLabel = "HDR10+"
        } else if currentTrackSpec.isHdr10 {
            drLabel = "HDR10"
        } else if currentTrackSpec.isHlg {
            drLabel = "HLG"
        } else if currentTrackSpec.isHdr {
            drLabel = "HDR"
        } else {
            drLabel = nil
        }
        if let drText = drLabel {
            dolbyBadgePill.isHidden = false
            dolbyBadgePill.configure(
                text: drText,
                textColor: UIColor(red: 1.0, green: 0.87, blue: 0.46, alpha: 1.0),
                fillColor: UIColor(red: 0.94, green: 0.72, blue: 0.18, alpha: 0.24),
                borderColor: UIColor(red: 1.0, green: 0.84, blue: 0.38, alpha: 0.70)
            )
        } else {
            dolbyBadgePill.isHidden = true
        }

        // 4. Audio Spec Badge (Atmos / DTS:X / 7.1 / 5.1 / Codec)
        let audioLabel: String?
        if currentTrackSpec.isAtmos {
            audioLabel = "杜比全景声 Atmos"
        } else if currentTrackSpec.isDtsX {
            audioLabel = "DTS:X"
        } else if currentTrackSpec.audioChannels >= 8 {
            if let ac = currentTrackSpec.audioCodec, !ac.isEmpty {
                audioLabel = "\(ac) 7.1"
            } else {
                audioLabel = "7.1"
            }
        } else if currentTrackSpec.audioChannels >= 6 {
            if let ac = currentTrackSpec.audioCodec, !ac.isEmpty {
                audioLabel = "\(ac) 5.1"
            } else {
                audioLabel = "5.1"
            }
        } else if let ac = currentTrackSpec.audioCodec, !ac.isEmpty {
            audioLabel = currentTrackSpec.audioChannels == 2 ? "\(ac) 2.0" : ac
        } else {
            audioLabel = nil
        }
        if let audioText = audioLabel {
            audioSpecBadgePill.isHidden = false
            if currentTrackSpec.isAtmos || currentTrackSpec.isDtsX {
                audioSpecBadgePill.configure(
                    text: audioText,
                    textColor: UIColor(red: 0.78, green: 0.90, blue: 1.0, alpha: 1.0),
                    fillColor: UIColor(red: 0.26, green: 0.56, blue: 0.98, alpha: 0.26),
                    borderColor: UIColor(red: 0.54, green: 0.78, blue: 1.0, alpha: 0.58)
                )
            } else {
                audioSpecBadgePill.configure(
                    text: audioText,
                    textColor: UIColor.white.withAlphaComponent(0.94),
                    fillColor: UIColor.white.withAlphaComponent(0.14),
                    borderColor: UIColor.white.withAlphaComponent(0.26)
                )
            }
        } else {
            audioSpecBadgePill.isHidden = true
        }

        // 5. Video Codec Badge (HEVC / AV1 / AVC / VP9)
        if let vc = currentTrackSpec.videoCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !vc.isEmpty {
            codecSpecBadgePill.isHidden = false
            codecSpecBadgePill.configure(
                text: vc,
                textColor: UIColor.white.withAlphaComponent(0.92),
                fillColor: UIColor.white.withAlphaComponent(0.14),
                borderColor: UIColor.white.withAlphaComponent(0.24)
            )
        } else {
            codecSpecBadgePill.isHidden = true
        }

        // 6. Frame Rate Badge (60FPS / 120FPS / 24FPS)
        if let fps = currentTrackSpec.fps, fps.isFinite && fps >= 10.0 {
            let roundedFps = Int(fps.rounded())
            fpsSpecBadgePill.isHidden = false
            let isHighFps = roundedFps >= 50
            fpsSpecBadgePill.configure(
                text: "\(roundedFps)FPS",
                textColor: isHighFps ? UIColor(red: 0.64, green: 0.95, blue: 0.80, alpha: 1.0) : UIColor.white.withAlphaComponent(0.92),
                fillColor: isHighFps ? UIColor(red: 0.16, green: 0.76, blue: 0.50, alpha: 0.22) : UIColor.white.withAlphaComponent(0.14),
                borderColor: isHighFps ? UIColor(red: 0.45, green: 0.90, blue: 0.70, alpha: 0.50) : UIColor.white.withAlphaComponent(0.24)
            )
        } else {
            fpsSpecBadgePill.isHidden = true
        }

        // 7. 4-Tier Intelligent Decoder Strategy Pill (tap opens 4-tier manual selector menu)
        let isThermalDowngrade = activeAdaptivePlan?.thermalDowngradeActive ?? false
        let strategyText: String
        if let plan = activeAdaptivePlan, !plan.strategyBadge.isEmpty {
            strategyText = plan.strategyBadge
        } else {
            strategyText = isThermalDowngrade ? "温控·\(activeDecoderTier.shortLabel)" : activeDecoderTier.shortLabel
        }
        let strategySymbol = isThermalDowngrade
            ? "flame.fill"
            : (activeDecoderTier.engineMode == .mpv ? "cpu" : "tv")
        strategyBadgeButton.configure(
            title: strategyText,
            symbolName: strategySymbol,
            isThermalWarning: isThermalDowngrade
        )

        // 8. Live Mode Inline EPG Current Programme Pill
        if context.isLive, let prog = currentLiveEpgSchedule?.currentProgramme() {
            liveEpgInlinePill.isHidden = false
            liveEpgInlinePill.configure(
                text: "正在播出：\(prog.title)",
                textColor: UIColor.white.withAlphaComponent(0.94),
                fillColor: UIColor.white.withAlphaComponent(0.14),
                borderColor: UIColor.white.withAlphaComponent(0.24)
            )
        } else {
            liveEpgInlinePill.isHidden = true
        }
    }

    private func effectiveDisplayTitle() -> String {
        if context.isLive {
            if let ch = currentLiveChannelName, !ch.isEmpty {
                return ch
            }
            if let fallback = context.liveChannelName, !fallback.isEmpty {
                return fallback
            }
        }
        return context.video.title.isEmpty ? "Marco Cinema" : context.video.title
    }

    private func effectiveDisplaySubtitle() -> String {
        if context.isLive {
            if let prog = currentLiveEpgSchedule?.currentProgramme() {
                return "正在播出：\(prog.title)"
            }
            return activeLiveChannel()?.group ?? context.site?.name ?? "电视直播"
        }
        var parts: [String] = []
        if let ep = currentEpisode(), !ep.name.isEmpty {
            parts.append(ep.name)
        }
        if let line = currentLine(), !line.name.isEmpty {
            parts.append(line.name)
        }
        if !currentResolutionBadge.isEmpty {
            parts.append(currentResolutionBadge)
        }
        if currentTrackSpec.isDolbyVision {
            parts.append("Dolby Vision")
        } else if currentTrackSpec.isHdr || (activeEngineMode == .avplayer && avEngine.state.isHdr) {
            parts.append("HDR")
        }
        return parts.isEmpty ? (context.demoPreviewMode ? "4K Dolby Vision · 影院演示模式" : "影院播放") : parts.joined(separator: " · ")
    }

    private func refreshDanmakuButtonAppearance() {
        let on = danmakuView.isDanmakuEnabled
        vodToolbarButtonsById["danmu_subtitle"]?.setContent(
            title: on ? "弹幕/字幕" : "弹幕关",
            symbolName: "captions.bubble.fill"
        )
    }

    private func refreshEpisodeNavigationVisibility() {
        let epCount = currentLine()?.episodes.count ?? 0
        if let epBtn = vodToolbarButtonsById["episodes"] {
            epBtn.isEnabled = epCount > 0
            epBtn.alpha = epCount > 0 ? 1.0 : 0.55
        }
        nextEpisodeButton.isHidden = context.isLive || !hasNextEpisode()
        refreshDuoTabletopDeckAccessoryBar()
    }

    private func updateScrubberUI() {
        guard !context.isLive else { return }
        elapsedTimeLabel.text = Self.formatTime(ms: currentPositionMs)
        if currentDurationMs > 0 {
            let fraction = Float(min(max(0, Double(currentPositionMs) / Double(currentDurationMs)), 1.0))
            progressSlider.value = fraction
            let bufFraction = Float(min(max(0, Double(currentBufferedMs) / Double(currentDurationMs)), 1.0))
            bufferedProgressView.progress = bufFraction
            let remMs = max(0, currentDurationMs - currentPositionMs)
            remainingTimeLabel.text = showRemainingTime
                ? "-\(Self.formatTime(ms: remMs))"
                : Self.formatTime(ms: currentDurationMs)
        } else {
            progressSlider.value = 0
            bufferedProgressView.progress = 0
            remainingTimeLabel.text = "--:--"
        }
    }

    private static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private func startClockTimerIfNeeded() {
        clockUpdateTimer?.invalidate()
        clockUpdateTimer = nil
        alwaysShowClock = storage.preferences().playerAlwaysShowClock
        alwaysClockSurface.isHidden = !alwaysShowClock
        alwaysClockSurface.alpha = (alwaysShowClock && !isHudVisible) ? 0.82 : 0.0
        guard alwaysShowClock else { return }
        updateClockText()
        clockUpdateTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.updateClockText()
        }
    }

    private func updateClockText() {
        alwaysClockLabel.text = Self.clockFormatter.string(from: Date())
    }

    // MARK: - MarcoAvPlayerEngineDelegate

    public func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onPositionUpdate positionMs: Int64,
        durationMs: Int64,
        bufferedMs: Int64
    ) {
        guard activeEngineMode == .avplayer else { return }
        handleUnifiedPositionUpdate(positionMs: positionMs, durationMs: durationMs, bufferedMs: bufferedMs)
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onBufferingChanged isBuffering: Bool) {
        guard activeEngineMode == .avplayer else { return }
        setBufferingOverlay(visible: isBuffering, text: "正在缓冲...")
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onPlaybackStateChanged state: MarcoAvPlayerState) {
        guard activeEngineMode == .avplayer else { return }
        isPlaying = state.isPlaying
        playbackSession.isPlaying = state.isPlaying
        syncPlayPauseButtons(playing: state.isPlaying)
        danmakuView.setPaused(!state.isPlaying)
        if state.trackSpec != currentTrackSpec && (state.trackSpec.width > 0 || state.trackSpec.height > 0 || state.trackSpec.videoCodec != nil) {
            currentTrackSpec = state.trackSpec
            playbackSession.activeTrackSpec = state.trackSpec
            updateStageLayoutForPresentationMode()
        }
        updateSpecBadgesUI()
        if state.isPlaying {
            scheduleHudAutoHide()
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onTrackSpecUpdated spec: MediaTrackSpec) {
        guard activeEngineMode == .avplayer else { return }
        currentTrackSpec = spec
        playbackSession.activeTrackSpec = spec
        _ = playbackSession.refreshNaturalVideoSize()
        updateSpecBadgesUI()
        updateStageLayoutForPresentationMode()
    }

    public func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onTracksUpdated audioTracks: [MarcoMediaTrack],
        subtitleTracks: [MarcoMediaTrack]
    ) {
        guard activeEngineMode == .avplayer else { return }
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
        if let activeSub = subtitleTracks.first(where: { $0.isSelected }) {
            lastSelectedSubtitleTrackId = activeSub.id
            isSubtitleVisible = true
        }
        playbackSession.audioTracks = audioTracks
        playbackSession.subtitleTracks = subtitleTracks
        rebuildMenus()
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onSubtitleCue lines: [String], hasNativeSamples: Bool) {
        guard activeEngineMode == .avplayer else { return }
        // If full external AI-refined SRT cues are driving the overlay, let time-synced cues take priority
        if isUsingAiRefinedSubtitle && !aiRefinedSubtitleCues.isEmpty {
            return
        }
        if lines.isEmpty || !isSubtitleVisible {
            activeLiveCueRawKey = ""
            subtitleBackdropView.isHidden = true
            subtitleLabel.text = nil
            return
        }

        avEngine.setSuppressNativeSubtitleRendering(true, allowNonText: true)
        let rawJoined = lines.joined(separator: "\n")
        activeLiveCueRawKey = rawJoined
        let aiCfg = storage.aiConfig()
        let isCueIncomplete = AiSubtitleRefinementService.isCueCorruptedOrIncomplete(rawJoined)
            || !AiSubtitleRefinementService.containsCjkCharacters(rawJoined)
        let shouldAutoOverwriteLive = !context.isLive && !context.isPrivate
            && aiCfg.enabled && aiCfg.subtitleTranslateEnabled
            && aiCfg.autoOverwriteIncompleteSubtitles && isCueIncomplete
        let shouldRefineLive = !context.isLive && !context.isPrivate
            && aiCfg.enabled && aiCfg.subtitleTranslateEnabled
            && (isUsingAiRefinedSubtitle || shouldAutoOverwriteLive)

        if shouldRefineLive {
            if let cached = aiSubtitleRefiner.cachedLiveRefinement(for: lines, style: aiSubtitleDisplayStyle) {
                subtitleLabel.text = cached.joined(separator: "\n")
                subtitleBackdropView.isHidden = false
                return
            }
            // Show original immediately (unless corrupted/garbled) while async live AI 精译 overwrites in place
            if !AiSubtitleRefinementService.isCueCorruptedOrIncomplete(rawJoined) {
                subtitleLabel.text = rawJoined
                subtitleBackdropView.isHidden = false
            }
            let workTitle = context.video.title
            let style = aiSubtitleDisplayStyle
            let historySnap = recentLiveSubtitleLines
            let isPriv = context.isPrivate
            liveCueRefineTask?.cancel()
            liveCueRefineTask = Task { [weak self] in
                guard let self = self else { return }
                if let refined = try? await self.aiSubtitleRefiner.refineLiveCueLines(
                    lines,
                    workTitle: workTitle,
                    contextHistory: historySnap,
                    style: style,
                    isPrivateSpace: isPriv
                ), !Task.isCancelled, self.activeLiveCueRawKey == rawJoined, self.isSubtitleVisible {
                    self.subtitleLabel.text = refined.joined(separator: "\n")
                    self.subtitleBackdropView.isHidden = false
                    self.recentLiveSubtitleLines.append(rawJoined)
                    if self.recentLiveSubtitleLines.count > 6 {
                        self.recentLiveSubtitleLines.removeFirst(self.recentLiveSubtitleLines.count - 6)
                    }
                }
            }
        } else {
            subtitleLabel.text = rawJoined
            subtitleBackdropView.isHidden = false
        }
    }

    public func avPlayerEngine(
        _ engine: MarcoAvPlayerEngine,
        onPipStateChanged isActive: Bool,
        isPossible: Bool,
        phase: String,
        error: String?
    ) {
        vodToolbarButtonsById["pip"]?.setContent(
            title: isActive ? "退出画中画" : "画中画",
            symbolName: isActive ? "pip.exit" : "pip"
        )
        rebuildMenus()
        if isActive {
            subtitleBackdropView.isHidden = true
        }
        if let err = error, !err.isEmpty, phase == "failed" {
            showToast(err)
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onAirPlayChanged isActive: Bool, deviceName: String) {
        if isActive {
            let target = deviceName.isEmpty ? "AirPlay 设备" : deviceName
            showToast("正在通过 AirPlay 投屏至 \(target)")
        }
    }

    public func avPlayerEngineDidComplete(_ engine: MarcoAvPlayerEngine) {
        guard activeEngineMode == .avplayer else { return }
        if storage.preferences().autoNext {
            advanceToNextEpisode(autoTriggered: true)
        } else {
            showToast("本集播放完成")
            setHudVisible(true, animated: true)
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onFallbackToMpv positionMs: Int64, reason: String) {
        guard activeEngineMode == .avplayer else { return }
        // Silent 4-tier escalation (< 80ms, ZERO user-facing toast)
        if attemptSilentTierEscalation(fromPositionMs: max(currentPositionMs, positionMs), failureReason: reason) {
            return
        }
        attemptLateSniffOrShowError(reason: reason)
    }

    public func avPlayerEngineDidRequestNextTrack(_ engine: MarcoAvPlayerEngine) {
        if context.isLive {
            handleNextLiveChannelTapped()
        } else {
            advanceToNextEpisode(autoTriggered: false)
        }
    }

    public func avPlayerEngineDidRequestPreviousTrack(_ engine: MarcoAvPlayerEngine) {
        if context.isLive {
            handlePrevLiveChannelTapped()
        } else if hasPreviousEpisode() {
            switchToEpisode(index: currentEpisodeIndex - 1, startPositionMs: 0)
        }
    }

    // MARK: - MarcoMpvMetalViewDelegate

    public func mpvMetalView(
        _ view: MarcoMpvMetalView,
        onPositionUpdate positionMs: Int64,
        durationMs: Int64,
        bufferedMs: Int64
    ) {
        guard activeEngineMode == .mpv else { return }
        handleUnifiedPositionUpdate(positionMs: positionMs, durationMs: durationMs, bufferedMs: bufferedMs)
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onBufferingChanged isBuffering: Bool) {
        guard activeEngineMode == .mpv else { return }
        setBufferingOverlay(visible: isBuffering, text: "libmpv 正在缓冲...")
    }

    public func mpvMetalView(
        _ view: MarcoMpvMetalView,
        onPlaybackStateChanged isPlaying: Bool,
        isBuffering: Bool,
        rate: Float
    ) {
        guard activeEngineMode == .mpv else { return }
        self.isPlaying = isPlaying
        playbackSession.isPlaying = isPlaying
        syncPlayPauseButtons(playing: isPlaying)
        danmakuView.setPaused(!isPlaying)
        if isPlaying {
            scheduleHudAutoHide()
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onTracksUpdated snapshot: MarcoMpvTracksSnapshot) {
        guard activeEngineMode == .mpv else { return }
        audioTracks = snapshot.audioTracks
        subtitleTracks = snapshot.subtitleTracks
        if let activeSub = snapshot.subtitleTracks.first(where: { $0.isSelected }) {
            lastSelectedSubtitleTrackId = activeSub.id
            isSubtitleVisible = true
        }
        playbackSession.audioTracks = snapshot.audioTracks
        playbackSession.subtitleTracks = snapshot.subtitleTracks
        rebuildMenus()
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onTrackSpecUpdated spec: MediaTrackSpec) {
        guard activeEngineMode == .mpv else { return }
        currentTrackSpec = spec
        playbackSession.activeTrackSpec = spec
        _ = playbackSession.refreshNaturalVideoSize()
        updateSpecBadgesUI()
        updateStageLayoutForPresentationMode()
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onVideoSizeChanged size: CGSize) {
        guard activeEngineMode == .mpv else { return }
        if size.width.isFinite, size.height.isFinite, size.width > 1, size.height > 1 {
            playbackSession.naturalVideoSize = size
            updateStageLayoutForPresentationMode()
        }
    }

    public func mpvMetalViewDidComplete(_ view: MarcoMpvMetalView) {
        guard activeEngineMode == .mpv else { return }
        if storage.preferences().autoNext {
            advanceToNextEpisode(autoTriggered: true)
        } else {
            showToast("本集播放完成")
            setHudVisible(true, animated: true)
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onError message: String) {
        guard activeEngineMode == .mpv else { return }
        // Silent Tier 3 -> Tier 4 multi-core software escalation (ZERO toast)
        if attemptSilentTierEscalation(fromPositionMs: currentPositionMs, failureReason: message) {
            return
        }
        attemptLateSniffOrShowError(reason: message)
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onUnavailable reason: String) {
        activeDecoderTier = .avPlayerHardware
        if let unwrapped = unwrappedTargetForDirectOrMpv() {
            currentResolvedURL = unwrapped.url
            startPlayback(
                on: .avplayer,
                url: unwrapped.url,
                headers: unwrapped.headers,
                startPositionMs: currentPositionMs
            )
        }
    }

    // MARK: - Cleanup & Formatters

    private func revokeActiveProxyLeases() {
        playbackSession.revokeActiveProxyLeases()
    }

    /// Cleans up local VC timers/tasks/observers without stopping the shared playback kernel,
    /// enabling zero-black-screen return to `VideoDetailViewController`'s upper mini-player.
    private func cleanupLocalChromeWithoutStoppingSession() {
        resolveTask?.cancel()
        resolveTask = nil
        danmuTask?.cancel()
        danmuTask = nil
        liveEpgTask?.cancel()
        liveEpgTask = nil
        posterImageToken?.cancel()
        posterImageToken = nil

        demoTimer?.invalidate()
        demoTimer = nil
        skipCountdownTimer?.invalidate()
        skipCountdownTimer = nil
        sleepTickTimer?.invalidate()
        sleepTickTimer = nil
        clockUpdateTimer?.invalidate()
        clockUpdateTimer = nil
        liveEpgTimer?.invalidate()
        liveEpgTimer = nil
        cancelHudAutoHide()
        toastHideWorkItem?.cancel()
        toastHideWorkItem = nil
        pendingPortraitReturnFallbackWorkItem?.cancel()
        pendingPortraitReturnFallbackWorkItem = nil
        pendingPortraitReturnCompletion = nil

        for token in thermalPowerObservers {
            NotificationCenter.default.removeObserver(token)
        }
        thermalPowerObservers.removeAll()
        NotificationCenter.default.removeObserver(self, name: .marcoDevicePostureDidChange, object: nil)

        livePulseBadgeView.stopPulse()
        danmakuView.clear()

        if avEngine.delegate === self {
            avEngine.delegate = nil
        }
        if mpvMetalView.delegate === self {
            mpvMetalView.delegate = nil
        }
    }

    private func teardownAllResources() {
        aiSubtitleTask?.cancel()
        liveCueRefineTask?.cancel()
        if let tempUrl = activeAiRefinedSrtTempUrl {
            try? FileManager.default.removeItem(at: tempUrl)
            activeAiRefinedSrtTempUrl = nil
        }
        cleanupLocalChromeWithoutStoppingSession()
        playbackSession.teardown()
    }

    private static func formatTime(ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func formatRate(_ rate: Float) -> String {
        if abs(rate - Float(Int(rate))) < 0.01 {
            return String(format: "%.1fx", rate)
        }
        return String(format: "%.2gx", rate)
    }

    private static func makeScrubberThumbImage(diameter: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: diameter, height: diameter))
        return renderer.image { ctx in
            let rect = CGRect(x: 1, y: 1, width: diameter - 2, height: diameter - 2)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: rect).fill()
        }
    }
}

// MARK: - HUD Control Components

/// Transparent HUD overlay host that forwards empty-area touches straight through to `gestureOverlayView`
/// while preserving direct hit-testing on visible controls (essential in Tabletop Mode where the top video
/// pane receives tap/pan gestures while the lower deck stays permanently touch-accessible).
private final class CinemaHudPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

private final class CinemaHudButton: UIButton, UIPointerInteractionDelegate {
    private let diameter: CGFloat

    init(symbolName: String, pointSize: CGFloat, diameter: CGFloat = 36) {
        self.diameter = diameter
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        tintColor = .white
        backgroundColor = UIColor.white.withAlphaComponent(0.10)
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        setSymbol(symbolName, pointSize: pointSize)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSymbol(_ name: String, pointSize: CGFloat) {
        let img = MarcoSymbols.image(name, pointSize: pointSize, weight: .semibold)
        setImage(img, for: .normal)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = diameter * 0.5
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.65 : 1.0
        }
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard window != nil else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        params.visiblePath = UIBezierPath(ovalIn: bounds)
        let preview = UITargetedPreview(view: self, parameters: params)
        return UIPointerStyle(effect: .highlight(preview))
    }
}

private final class CinemaCenterPlayButton: UIButton, UIPointerInteractionDelegate {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor.white.withAlphaComponent(0.92)
        tintColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0)
        layer.cornerCurve = .continuous
        clipsToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.34
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 4)
        setPlaying(false)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 64),
            heightAnchor.constraint(equalToConstant: 64),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPlaying(_ playing: Bool) {
        let symbol = playing ? "pause.fill" : "play.fill"
        setImage(MarcoSymbols.image(symbol, pointSize: 26, weight: .bold), for: .normal)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
            }
        }
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard window != nil else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        params.visiblePath = UIBezierPath(ovalIn: bounds)
        let preview = UITargetedPreview(view: self, parameters: params)
        return UIPointerStyle(effect: .lift(preview))
    }
}

private final class CinemaHudPillButton: UIButton, UIPointerInteractionDelegate {
    private var currentTitleText: String
    private var currentSymbolName: String?
    private var isCompact = false

    var iconView: UIImageView? {
        imageView
    }

    init(title: String, symbolName: String? = nil) {
        self.currentTitleText = title
        self.currentSymbolName = symbolName
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        titleLabel?.numberOfLines = 1
        titleLabel?.lineBreakMode = .byClipping
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        rebuildAppearance()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setContent(title: String, symbolName: String? = nil) {
        currentTitleText = title
        currentSymbolName = symbolName
        rebuildAppearance()
    }

    func setCompactMode(_ compact: Bool) {
        guard isCompact != compact else { return }
        isCompact = compact
        rebuildAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            return
        }
        #endif
        layer.cornerRadius = bounds.height * 0.5
    }

    private func rebuildAppearance() {
        let symbol = currentSymbolName.flatMap {
            MarcoSymbols.image($0, pointSize: 12.5, weight: .semibold)
        }
        let horizontalInset: CGFloat = isCompact ? 8 : 11
        let imagePadding: CGFloat = isCompact ? 4 : 5
        let labelFont: UIFont = isCompact
            ? MarcoTypography.badge
            : UIFont.systemFont(ofSize: 12.0, weight: .semibold)

        if #available(iOS 15.0, *) {
            var attr = AttributedString(currentTitleText)
            attr.font = labelFont
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
                layer.borderWidth = 0
                layer.borderColor = nil
                var cfg = UIButton.Configuration.glass()
                cfg.attributedTitle = attr
                cfg.titleLineBreakMode = .byClipping
                cfg.image = symbol
                cfg.imagePadding = imagePadding
                cfg.baseForegroundColor = .white
                cfg.baseBackgroundColor = UIColor.white.withAlphaComponent(0.14)
                cfg.cornerStyle = .capsule
                cfg.contentInsets = NSDirectionalEdgeInsets(
                    top: 6,
                    leading: horizontalInset,
                    bottom: 6,
                    trailing: horizontalInset
                )
                self.configuration = cfg
                self.cornerConfiguration = .capsule()
                return
            }
            #endif
            layer.borderWidth = 0
            layer.borderColor = nil
            var cfg = UIButton.Configuration.filled()
            cfg.attributedTitle = attr
            cfg.titleLineBreakMode = .byClipping
            cfg.image = symbol
            cfg.imagePadding = imagePadding
            cfg.baseForegroundColor = .white
            cfg.baseBackgroundColor = UIColor.white.withAlphaComponent(0.14)
            cfg.background.strokeColor = UIColor.white.withAlphaComponent(0.16)
            cfg.background.strokeWidth = 0.5
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(
                top: 6,
                leading: horizontalInset,
                bottom: 6,
                trailing: horizontalInset
            )
            self.configuration = cfg
        } else {
            backgroundColor = UIColor.white.withAlphaComponent(0.16)
            layer.borderWidth = 0.5
            layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
            tintColor = .white
            setTitleColor(.white, for: .normal)
            setTitle(currentTitleText, for: .normal)
            titleLabel?.font = labelFont
            titleLabel?.numberOfLines = 1
            titleLabel?.lineBreakMode = .byClipping
            setImage(symbol, for: .normal)
            contentEdgeInsets = UIEdgeInsets(
                top: 6,
                left: horizontalInset,
                bottom: 6,
                right: horizontalInset
            )
            if symbol != nil {
                imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
                titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: -2)
            }
        }
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard window != nil else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        params.visiblePath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height * 0.5)
        let preview = UITargetedPreview(view: self, parameters: params)
        return UIPointerStyle(effect: .lift(preview))
    }
}

// MARK: - Demo Preview Cinema Stage (Zero Network Required)

private final class CinemaDemoBackdropView: UIView {
    private let artworkImageView = UIImageView()
    private let vignetteLayer = CAGradientLayer()
    private let badgeSurface = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 14)
    private let badgeLabel = UILabel()
    private var badgeCompactTopConstraint: NSLayoutConstraint?
    private var badgeFullscreenBottomConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
        isUserInteractionEnabled = false

        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        artworkImageView.contentMode = .scaleAspectFill
        artworkImageView.clipsToBounds = true
        addSubview(artworkImageView)
        NSLayoutConstraint.activate([
            artworkImageView.topAnchor.constraint(equalTo: topAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            artworkImageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        vignetteLayer.colors = [
            UIColor.black.withAlphaComponent(0.35).cgColor,
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.50).cgColor,
        ]
        layer.addSublayer(vignetteLayer)

        badgeSurface.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        badgeSurface.contentView.addSubview(badgeLabel)
        addSubview(badgeSurface)
        let compactTop = badgeSurface.topAnchor.constraint(equalTo: topAnchor, constant: 10)
        let fullscreenBottom = badgeSurface.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -124)
        badgeCompactTopConstraint = compactTop
        badgeFullscreenBottomConstraint = fullscreenBottom
        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: badgeSurface.contentView.topAnchor, constant: 6),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeSurface.contentView.bottomAnchor, constant: -6),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeSurface.contentView.leadingAnchor, constant: 12),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeSurface.contentView.trailingAnchor, constant: -12),
            badgeSurface.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -14),
            fullscreenBottom,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, subtitle: String, engineBadge: String) {
        artworkImageView.image = PosterImageLoader.makeStudioPlaceholder(
            title: title,
            subtitle: subtitle,
            seed: title,
            aspectRatio: 16.0 / 9.0,
            size: CGSize(width: 960, height: 540)
        )
        badgeLabel.text = "CINEMA PREVIEW · \(engineBadge)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isCompactStage = bounds.height > 1 && bounds.height < 340
        if badgeCompactTopConstraint?.isActive != isCompactStage {
            if isCompactStage {
                badgeFullscreenBottomConstraint?.isActive = false
                badgeCompactTopConstraint?.isActive = true
            } else {
                badgeCompactTopConstraint?.isActive = false
                badgeFullscreenBottomConstraint?.isActive = true
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        vignetteLayer.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Episodes Drawer Sheet

private final class CinemaEpisodesSheetController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout
{
    private let lineName: String
    private let episodes: [CmsEpisode]
    private var selectedIndex: Int
    private var descending: Bool
    private let onToggleOrder: (Bool) -> Void
    private let onSelectEpisode: (Int) -> Void

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 14, left: 16, bottom: 20, right: 16)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.backgroundColor = .clear
        cv.dataSource = self
        cv.delegate = self
        cv.register(EpisodePillCell.self, forCellWithReuseIdentifier: EpisodePillCell.reuseId)
        return cv
    }()

    init(
        lineName: String,
        episodes: [CmsEpisode],
        selectedIndex: Int,
        descending: Bool,
        onToggleOrder: @escaping (Bool) -> Void,
        onSelectEpisode: @escaping (Int) -> Void
    ) {
        self.lineName = lineName
        self.episodes = episodes
        self.selectedIndex = selectedIndex
        self.descending = descending
        self.onToggleOrder = onToggleOrder
        self.onSelectEpisode = onSelectEpisode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = MarcoColors.canvasBackground
        title = "选集 · \(lineName)"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: descending ? "倒序" : "正序",
            style: .plain,
            target: self,
            action: #selector(handleToggleOrder)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleDismiss)
        )

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func actualIndex(for row: Int) -> Int {
        descending ? (episodes.count - 1 - row) : row
    }

    @objc private func handleToggleOrder() {
        descending.toggle()
        navigationItem.leftBarButtonItem?.title = descending ? "倒序" : "正序"
        onToggleOrder(descending)
        collectionView.reloadData()
    }

    @objc private func handleDismiss() {
        dismiss(animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        episodes.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EpisodePillCell.reuseId, for: indexPath) as! EpisodePillCell
        let idx = actualIndex(for: indexPath.item)
        cell.configure(title: episodes[idx].name, isCurrent: idx == selectedIndex)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let idx = actualIndex(for: indexPath.item)
        MarcoHaptics.selection()
        dismiss(animated: true) { [onSelectEpisode] in
            onSelectEpisode(idx)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let columns: CGFloat = collectionView.bounds.width >= 420 ? 4 : 3
        let totalSpacing = 32 + (columns - 1) * 10
        let width = floor((collectionView.bounds.width - totalSpacing) / columns)
        return CGSize(width: max(84, width), height: 42)
    }

    private final class EpisodePillCell: UICollectionViewCell {
        static let reuseId = "EpisodePillCell"
        private let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            contentView.applyContinuousCorners(11)
            label.translatesAutoresizingMaskIntoConstraints = false
            label.font = MarcoTypography.cardSubtitle
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingMiddle
            contentView.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
                label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func configure(title: String, isCurrent: Bool) {
            label.text = title
            if isCurrent {
                contentView.backgroundColor = .white
                label.textColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0)
                label.font = MarcoTypography.badge
            } else {
                contentView.backgroundColor = MarcoColors.elevatedSurface
                label.textColor = .white
                label.font = MarcoTypography.cardSubtitle
            }
        }
    }
}

// MARK: - Danmaku Live Settings Sheet

private final class CinemaDanmakuSettingsSheetController: UIViewController {
    private var settings: DanmuSettings
    private let onChange: (DanmuSettings) -> Void

    private let enableSwitch = UISwitch()
    private let opacitySlider = UISlider()
    private let fontSlider = UISlider()
    private let areaSlider = UISlider()
    private let speedSlider = UISlider()
    private let scrollSwitch = UISwitch()
    private let topSwitch = UISwitch()
    private let bottomSwitch = UISwitch()

    private let opacityValueLabel = UILabel()
    private let fontValueLabel = UILabel()
    private let areaValueLabel = UILabel()
    private let speedValueLabel = UILabel()

    init(settings: DanmuSettings, onChange: @escaping (DanmuSettings) -> Void) {
        self.settings = settings
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = MarcoColors.canvasBackground
        title = "弹幕显示设置"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(handleClose))

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -18),
        ])

        enableSwitch.isOn = settings.enabled
        enableSwitch.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        stack.addArrangedSubview(makeSwitchRow(title: "开启弹幕叠加", toggle: enableSwitch))

        opacitySlider.minimumValue = 0.2
        opacitySlider.maximumValue = 1.0
        opacitySlider.value = Float(settings.opacity)
        opacitySlider.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        stack.addArrangedSubview(makeSliderRow(title: "不透明度", slider: opacitySlider, valueLabel: opacityValueLabel))

        fontSlider.minimumValue = 14
        fontSlider.maximumValue = 30
        fontSlider.value = Float(settings.fontSize)
        fontSlider.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        stack.addArrangedSubview(makeSliderRow(title: "字体大小", slider: fontSlider, valueLabel: fontValueLabel))

        areaSlider.minimumValue = 0.25
        areaSlider.maximumValue = 1.0
        areaSlider.value = Float(settings.displayArea)
        areaSlider.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        stack.addArrangedSubview(makeSliderRow(title: "显示区域", slider: areaSlider, valueLabel: areaValueLabel))

        speedSlider.minimumValue = 0.75
        speedSlider.maximumValue = 1.5
        speedSlider.value = Float(settings.speedMultiplier)
        speedSlider.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        stack.addArrangedSubview(makeSliderRow(title: "弹幕流速", slider: speedSlider, valueLabel: speedValueLabel))

        scrollSwitch.isOn = settings.showScroll
        scrollSwitch.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        topSwitch.isOn = settings.showTop
        topSwitch.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)
        bottomSwitch.isOn = settings.showBottom
        bottomSwitch.addTarget(self, action: #selector(handleAnyChange), for: .valueChanged)

        stack.addArrangedSubview(makeSwitchRow(title: "滚动弹幕", toggle: scrollSwitch))
        stack.addArrangedSubview(makeSwitchRow(title: "顶部固定弹幕", toggle: topSwitch))
        stack.addArrangedSubview(makeSwitchRow(title: "底部固定弹幕", toggle: bottomSwitch))

        refreshLabels()
    }

    private func makeSwitchRow(title: String, toggle: UISwitch) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = MarcoTypography.body
        label.textColor = .white
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }

    private func makeSliderRow(title: String, slider: UISlider, valueLabel: UILabel) -> UIView {
        let titleLbl = UILabel()
        titleLbl.text = title
        titleLbl.font = MarcoTypography.cardTitle
        titleLbl.textColor = .white

        valueLabel.font = MarcoTypography.monospacedDigits(size: 13, weight: .semibold)
        valueLabel.textColor = UIColor.white.withAlphaComponent(0.75)

        let header = UIStackView(arrangedSubviews: [titleLbl, valueLabel])
        header.axis = .horizontal

        let container = UIStackView(arrangedSubviews: [header, slider])
        container.axis = .vertical
        container.spacing = 4
        return container
    }

    private func refreshLabels() {
        opacityValueLabel.text = "\(Int((opacitySlider.value * 100).rounded()))%"
        fontValueLabel.text = "\(Int(fontSlider.value.rounded())) pt"
        areaValueLabel.text = "\(Int((areaSlider.value * 100).rounded()))%"
        speedValueLabel.text = String(format: "%.2fx", speedSlider.value)
    }

    @objc private func handleAnyChange() {
        refreshLabels()
        settings.enabled = enableSwitch.isOn
        settings.opacity = Double(opacitySlider.value)
        settings.fontSize = Double(fontSlider.value.rounded())
        settings.displayArea = Double(areaSlider.value)
        settings.speedMultiplier = Double(speedSlider.value)
        settings.showScroll = scrollSwitch.isOn
        settings.showTop = topSwitch.isOn
        settings.showBottom = bottomSwitch.isOn
        onChange(settings)
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }
}

// MARK: - DLNA / UPnP Cast Sheet (SSDP LAN Discovery + AVTransport Control)

private final class CinemaDlnaCastSheetController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let castService: CastService
    private let mediaURL: URL?
    private let mediaTitle: String

    private var discoveredDevices: [CastDevice] = []
    private var activeDevice: CastDevice?
    private var scanTask: Task<Void, Never>?

    private let statusLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let remoteControlsStack = UIStackView()

    init(castService: CastService, mediaURL: URL?, mediaTitle: String) {
        self.castService = castService
        self.mediaURL = mediaURL
        self.mediaTitle = mediaTitle
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        scanTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = MarcoColors.canvasBackground
        title = "DLNA / 电视投屏"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .refresh,
            target: self,
            action: #selector(handleRescan)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleDismiss)
        )

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = MarcoTypography.cardSubtitle
        statusLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        statusLabel.textAlignment = .center
        statusLabel.text = "正在扫描局域网 DLNA 投屏设备..."

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self

        remoteControlsStack.translatesAutoresizingMaskIntoConstraints = false
        remoteControlsStack.axis = .horizontal
        remoteControlsStack.spacing = 12
        remoteControlsStack.distribution = .fillEqually
        remoteControlsStack.isHidden = true

        let playBtn = MarcoSecondaryGlassButton(title: "播放", symbolName: "play.fill", tone: .onDarkBackdrop)
        playBtn.addTarget(self, action: #selector(handleRemotePlay), for: .touchUpInside)
        let pauseBtn = MarcoSecondaryGlassButton(title: "暂停", symbolName: "pause.fill", tone: .onDarkBackdrop)
        pauseBtn.addTarget(self, action: #selector(handleRemotePause), for: .touchUpInside)
        let stopBtn = MarcoSecondaryGlassButton(title: "停止", symbolName: "stop.fill", tone: .onDarkBackdrop)
        stopBtn.addTarget(self, action: #selector(handleRemoteStop), for: .touchUpInside)
        remoteControlsStack.addArrangedSubview(playBtn)
        remoteControlsStack.addArrangedSubview(pauseBtn)
        remoteControlsStack.addArrangedSubview(stopBtn)

        view.addSubview(statusLabel)
        view.addSubview(tableView)
        view.addSubview(remoteControlsStack)

        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            tableView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: remoteControlsStack.topAnchor, constant: -12),

            remoteControlsStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            remoteControlsStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            remoteControlsStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            remoteControlsStack.heightAnchor.constraint(equalToConstant: 46),
        ])

        startSsdpDiscovery()
    }

    @objc private func handleRescan() {
        startSsdpDiscovery()
    }

    @objc private func handleDismiss() {
        dismiss(animated: true)
    }

    private func startSsdpDiscovery() {
        scanTask?.cancel()
        statusLabel.text = "正在扫描局域网 DLNA 设备（AirPlay 可点击顶栏投屏图标）..."
        scanTask = Task { [weak self] in
            guard let self = self else { return }
            let locations = await Self.discoverSsdpLocations(timeoutSec: 2.2)
            var found: [CastDevice] = []
            var seenIds = Set<String>()
            for loc in locations {
                if Task.isCancelled { return }
                if let dev = try? await self.castService.fetchDeviceDescription(from: loc),
                   seenIds.insert(dev.id).inserted
                {
                    found.append(dev)
                }
            }
            await MainActor.run {
                self.discoveredDevices = found
                self.tableView.reloadData()
                self.statusLabel.text = found.isEmpty
                    ? "未发现局域网 DLNA 设备，请确认手机与电视处于同一 Wi-Fi"
                    : "发现 \(found.count) 台可投屏设备，点击即可推送播放"
            }
        }
    }

    private static func discoverSsdpLocations(timeoutSec: TimeInterval) async -> [URL] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                guard fd >= 0 else {
                    continuation.resume(returning: [])
                    return
                }
                defer { Darwin.close(fd) }

                var tv = timeval(tv_sec: 0, tv_usec: 350_000)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var ttl: UInt8 = 2
                setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))

                var dest = sockaddr_in()
                dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dest.sin_family = sa_family_t(AF_INET)
                dest.sin_port = CastService.ssdpPort.bigEndian
                inet_pton(AF_INET, CastService.ssdpAddress, &dest.sin_addr)

                let packet = CastService.buildSsdpSearchPacket()
                packet.withUnsafeBytes { rawBuf in
                    guard let base = rawBuf.baseAddress else { return }
                    withUnsafePointer(to: &dest) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                            _ = sendto(fd, base, packet.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }

                var urls: [URL] = []
                var seen = Set<String>()
                var buffer = [UInt8](repeating: 0, count: 4096)
                let deadline = Date().addingTimeInterval(timeoutSec)
                while Date() < deadline {
                    let received = recv(fd, &buffer, buffer.count, 0)
                    if received <= 0 {
                        continue
                    }
                    let text = String(decoding: buffer.prefix(received), as: UTF8.self)
                    if let url = CastService.parseSsdpLocation(from: text),
                       seen.insert(url.absoluteString).inserted
                    {
                        urls.append(url)
                    }
                }
                continuation.resume(returning: urls)
            }
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        discoveredDevices.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "dlnaCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "dlnaCell")
        let dev = discoveredDevices[indexPath.row]
        cell.textLabel?.text = dev.name
        cell.detailTextLabel?.text = dev.host
        cell.accessoryType = (activeDevice?.id == dev.id) ? .checkmark : .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let device = discoveredDevices[indexPath.row]
        guard let url = mediaURL else {
            statusLabel.text = "当前暂无可投屏的视频流地址"
            return
        }
        statusLabel.text = "正在投屏至 \(device.name)..."
        Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.castService.castMedia(to: device, mediaUrl: url, title: self.mediaTitle)
                await MainActor.run {
                    self.activeDevice = device
                    self.remoteControlsStack.isHidden = false
                    self.statusLabel.text = "正在投屏至 \(device.name)"
                    self.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.statusLabel.text = "投屏失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func handleRemotePlay() {
        guard let dev = activeDevice else { return }
        Task { try? await castService.play(on: dev) }
    }

    @objc private func handleRemotePause() {
        guard let dev = activeDevice else { return }
        Task { try? await castService.pause(on: dev) }
    }

    @objc private func handleRemoteStop() {
        guard let dev = activeDevice else { return }
        Task {
            try? await castService.stop(on: dev)
            await MainActor.run {
                self.activeDevice = nil
                self.remoteControlsStack.isHidden = true
                self.statusLabel.text = "已停止投屏"
                self.tableView.reloadData()
            }
        }
    }
}

// MARK: - Modern Spec Badge Bar Components

private final class CinemaSpecBadgePill: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        layer.cornerRadius = 7
        layer.borderWidth = 0.75
        clipsToBounds = true
        isUserInteractionEnabled = false

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        label.textColor = .white
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, textColor: UIColor, fillColor: UIColor, borderColor: UIColor) {
        label.text = text
        label.textColor = textColor
        backgroundColor = fillColor
        layer.borderColor = borderColor.cgColor
        accessibilityLabel = text
    }
}

private final class CinemaLivePulseBadgeView: UIView {
    private let dotView = UIView()
    private let textLabel = UILabel()
    private var isPulsing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(red: 0.94, green: 0.22, blue: 0.22, alpha: 0.30)
        layer.cornerCurve = .continuous
        layer.cornerRadius = 7
        layer.borderWidth = 0.75
        layer.borderColor = UIColor(red: 1.0, green: 0.34, blue: 0.34, alpha: 0.64).cgColor
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityLabel = "实时直播"

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.backgroundColor = UIColor(red: 1.0, green: 0.26, blue: 0.24, alpha: 1.0)
        dotView.layer.cornerRadius = 3.5
        addSubview(dotView)

        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        textLabel.textColor = .white
        textLabel.text = "LIVE"
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(textLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),
            textLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 5),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startPulseIfNeeded() {
        guard !isPulsing, !UIAccessibility.isReduceMotionEnabled else { return }
        isPulsing = true
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.28
        anim.duration = 0.9
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dotView.layer.add(anim, forKey: "marco.live.pulse")
    }

    func stopPulse() {
        guard isPulsing else { return }
        isPulsing = false
        dotView.layer.removeAnimation(forKey: "marco.live.pulse")
    }
}

private final class CinemaStrategyBadgeButton: UIButton, UIPointerInteractionDelegate {
    private var currentTitleText: String = "智能·AV硬解"
    private var currentSymbolName: String = "tv"
    private var isThermalWarning: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        layer.cornerRadius = 7
        layer.borderWidth = 0.75
        clipsToBounds = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, symbolName: String, isThermalWarning: Bool) {
        guard title != currentTitleText
            || symbolName != currentSymbolName
            || isThermalWarning != self.isThermalWarning
        else {
            return
        }
        currentTitleText = title
        currentSymbolName = symbolName
        self.isThermalWarning = isThermalWarning
        applyAppearance()
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.68 : 1.0
        }
    }

    private func applyAppearance() {
        let fg: UIColor
        let bg: UIColor
        let border: UIColor
        if isThermalWarning {
            fg = UIColor(red: 1.0, green: 0.88, blue: 0.50, alpha: 1.0)
            bg = UIColor(red: 0.96, green: 0.60, blue: 0.14, alpha: 0.28)
            border = UIColor(red: 1.0, green: 0.72, blue: 0.28, alpha: 0.64)
        } else {
            fg = UIColor(red: 0.72, green: 0.92, blue: 1.0, alpha: 1.0)
            bg = UIColor(red: 0.16, green: 0.56, blue: 0.94, alpha: 0.26)
            border = UIColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.60)
        }
        let icon = MarcoSymbols.image(currentSymbolName, pointSize: 11, weight: .bold, hierarchicalColor: fg)
        backgroundColor = bg
        layer.borderColor = border.cgColor
        tintColor = fg
        accessibilityLabel = "\(currentTitleText)，轻点切换解码内核"

        if #available(iOS 15.0, *) {
            var attr = AttributedString(currentTitleText)
            attr.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
            var cfg = UIButton.Configuration.plain()
            cfg.attributedTitle = attr
            cfg.titleLineBreakMode = .byClipping
            cfg.image = icon
            cfg.imagePadding = 4
            cfg.baseForegroundColor = fg
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
            self.configuration = cfg
        } else {
            setTitle(currentTitleText, for: .normal)
            setTitleColor(fg, for: .normal)
            titleLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
            titleLabel?.numberOfLines = 1
            titleLabel?.lineBreakMode = .byClipping
            setImage(icon, for: .normal)
            contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
            imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
            titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: -2)
        }
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard window != nil else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        params.visiblePath = UIBezierPath(roundedRect: bounds, cornerRadius: 7)
        let preview = UITargetedPreview(view: self, parameters: params)
        return UIPointerStyle(effect: .lift(preview))
    }
}

// MARK: - Fullscreen Live Channel Picker Sheet

private final class CinemaLiveChannelPickerSheetController: UITableViewController {
    private let channels: [LiveChannel]
    private let selectedIndex: Int
    private let onSelect: (Int) -> Void

    init(channels: [LiveChannel], selectedIndex: Int, onSelect: @escaping (Int) -> Void) {
        self.channels = channels
        self.selectedIndex = selectedIndex
        self.onSelect = onSelect
        super.init(style: .insetGrouped)
        title = "频道列表（\(channels.count)）"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        tableView.backgroundColor = MarcoColors.canvasBackground
        tableView.rowHeight = 58
        tableView.register(ChannelPickerCell.self, forCellReuseIdentifier: ChannelPickerCell.reuseId)
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleClose)
        )
        if channels.indices.contains(selectedIndex) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.tableView.scrollToRow(
                    at: IndexPath(row: self.selectedIndex, section: 0),
                    at: .middle,
                    animated: false
                )
            }
        }
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        channels.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ChannelPickerCell.reuseId, for: indexPath) as! ChannelPickerCell
        let channel = channels[indexPath.row]
        cell.configure(channel: channel, isSelected: indexPath.row == selectedIndex)
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let idx = indexPath.row
        MarcoHaptics.selection()
        dismiss(animated: true) { [onSelect] in
            onSelect(idx)
        }
    }

    private final class ChannelPickerCell: UITableViewCell {
        static let reuseId = "CinemaLiveChannelPickerCell"
        private let badgeView = LiveStationBadgeView(cornerRadius: 8)
        private let nameLabel = UILabel()
        private let metaLabel = UILabel()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            backgroundColor = MarcoColors.cardSurface
            badgeView.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(badgeView)

            nameLabel.translatesAutoresizingMaskIntoConstraints = false
            nameLabel.font = MarcoTypography.cardTitle
            nameLabel.textColor = .white
            nameLabel.numberOfLines = 1
            contentView.addSubview(nameLabel)

            metaLabel.translatesAutoresizingMaskIntoConstraints = false
            metaLabel.font = MarcoTypography.caption
            metaLabel.textColor = MarcoColors.secondaryText
            metaLabel.numberOfLines = 1
            contentView.addSubview(metaLabel)

            NSLayoutConstraint.activate([
                badgeView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
                badgeView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                badgeView.widthAnchor.constraint(equalToConstant: 38),
                badgeView.heightAnchor.constraint(equalToConstant: 38),

                nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
                nameLabel.leadingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: 12),
                nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

                metaLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
                metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
                metaLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            badgeView.prepareForReuse()
        }

        func configure(channel: LiveChannel, isSelected: Bool) {
            badgeView.configure(channel: channel)
            nameLabel.text = channel.name
            nameLabel.textColor = isSelected ? MarcoColors.accentTint : .white
            let lineCount = max(1, channel.episodes.count)
            metaLabel.text = "\(channel.group) · \(lineCount) 条线路"
            accessoryType = isSelected ? .checkmark : .none
            tintColor = MarcoColors.accentTint
        }
    }
}

// MARK: - Fullscreen Live EPG 24-Hour Schedule Sheet

private final class CinemaLiveEpgSheetController: UITableViewController {
    private let channel: LiveChannel
    private let epgUrls: [String]
    private var schedule: EpgChannelSchedule?
    private var isLoading = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    init(channel: LiveChannel, epgUrls: [String], initialSchedule: EpgChannelSchedule?) {
        self.channel = channel
        self.epgUrls = epgUrls
        self.schedule = initialSchedule
        super.init(style: .insetGrouped)
        title = "\(channel.name) · 节目单"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        tableView.backgroundColor = MarcoColors.canvasBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleClose)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium),
            style: .plain,
            target: self,
            action: #selector(handleRefresh)
        )
        if schedule == nil {
            loadSchedule(forceRefresh: false)
        } else {
            scrollToCurrentProgramme()
        }
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleRefresh() {
        MarcoHaptics.selection()
        loadSchedule(forceRefresh: true)
    }

    private func loadSchedule(forceRefresh: Bool) {
        guard !isLoading else { return }
        isLoading = true
        tableView.reloadData()
        Task { [weak self] in
            guard let self = self else { return }
            if forceRefresh && !self.epgUrls.isEmpty {
                await LiveEpgService.shared.loadEpgSources(self.epgUrls, forceRefresh: true)
            }
            let loaded = await LiveEpgService.shared.schedule(for: self.channel, epgUrls: self.epgUrls)
            await MainActor.run {
                self.isLoading = false
                self.schedule = loaded
                self.tableView.reloadData()
                self.scrollToCurrentProgramme()
            }
        }
    }

    private func scrollToCurrentProgramme() {
        guard let progs = schedule?.programmes,
              let curIdx = progs.firstIndex(where: { $0.isActive() })
        else { return }
        DispatchQueue.main.async { [weak self] in
            self?.tableView.scrollToRow(at: IndexPath(row: curIdx, section: 0), at: .middle, animated: false)
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isLoading { return "正在加载 24 小时电子节目单…" }
        let count = schedule?.programmes.count ?? 0
        return count > 0 ? "今日节目单（共 \(count) 档）" : "电子节目单（EPG）"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(schedule?.programmes.count ?? 0, 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let progs = schedule?.programmes, !progs.isEmpty else {
            let empty = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            empty.backgroundColor = MarcoColors.cardSurface
            empty.selectionStyle = .none
            empty.textLabel?.font = MarcoTypography.cardTitle
            empty.textLabel?.textColor = .white
            empty.detailTextLabel?.font = MarcoTypography.caption
            empty.detailTextLabel?.textColor = MarcoColors.secondaryText
            empty.detailTextLabel?.numberOfLines = 0
            if isLoading {
                empty.textLabel?.text = "正在获取节目单…"
                empty.detailTextLabel?.text = "正在解析 XMLTV / DIYP EPG 数据源"
            } else {
                empty.textLabel?.text = "暂无该频道的节目单数据"
                empty.detailTextLabel?.text = epgUrls.isEmpty
                    ? "当前直播源未声明 EPG 节目单地址。"
                    : "EPG 数据源中暂未匹配到该频道。"
            }
            return empty
        }
        let prog = progs[indexPath.row]
        let isLive = prog.isActive()
        let startStr = Self.timeFormatter.string(from: prog.start)
        let endStr = Self.timeFormatter.string(from: prog.end)
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        cell.backgroundColor = isLive ? MarcoColors.accentTint.withAlphaComponent(0.14) : MarcoColors.cardSurface
        cell.textLabel?.text = isLive ? "● \(prog.title)" : prog.title
        cell.textLabel?.font = isLive ? MarcoTypography.bodySemibold : MarcoTypography.cardTitle
        cell.textLabel?.textColor = isLive ? MarcoColors.accentTint : .white
        let pctPart = isLive ? " · 正在播出 \(Int((prog.progress() * 100).rounded()))%" : ""
        let descPart = prog.description.isEmpty ? "" : "\n\(prog.description)"
        cell.detailTextLabel?.text = "\(startStr) – \(endStr)\(pctPart)\(descPart)"
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.detailTextLabel?.numberOfLines = 3
        return cell
    }
}

