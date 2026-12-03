// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Zero-Copy Metal + libmpv Hardware-Accelerated Rendering View
// Renders CVPixelBuffer IOSurface frames from MMMpvNativeBridge onto CAMetalLayer via
// CVMetalTextureCache and inline-compiled MSL shaders with strict background GPU protection.

import AVFoundation
import CoreVideo
import Foundation
import MarcoIOSCore
import Metal
import QuartzCore
import UIKit

#if canImport(MarcoNativeBridges)
import MarcoNativeBridges
#endif

// MARK: - Tracks Snapshot & Delegate

public struct MarcoMpvTracksSnapshot: Equatable, Sendable {
    public let audioTracks: [MarcoMediaTrack]
    public let subtitleTracks: [MarcoMediaTrack]

    public init(audioTracks: [MarcoMediaTrack] = [], subtitleTracks: [MarcoMediaTrack] = []) {
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
    }
}

public protocol MarcoMpvMetalViewDelegate: AnyObject {
    func mpvMetalView(
        _ view: MarcoMpvMetalView,
        onPositionUpdate positionMs: Int64,
        durationMs: Int64,
        bufferedMs: Int64
    )
    func mpvMetalView(_ view: MarcoMpvMetalView, onBufferingChanged isBuffering: Bool)
    func mpvMetalView(_ view: MarcoMpvMetalView, onPlaybackStateChanged isPlaying: Bool, isBuffering: Bool, rate: Float)
    func mpvMetalView(_ view: MarcoMpvMetalView, onTracksUpdated snapshot: MarcoMpvTracksSnapshot)
    func mpvMetalView(_ view: MarcoMpvMetalView, onVideoSizeChanged size: CGSize)
    func mpvMetalView(_ view: MarcoMpvMetalView, onTrackSpecUpdated spec: MediaTrackSpec)
    func mpvMetalViewDidComplete(_ view: MarcoMpvMetalView)
    func mpvMetalView(_ view: MarcoMpvMetalView, onError message: String)
    func mpvMetalView(_ view: MarcoMpvMetalView, onUnavailable reason: String)
}

public extension MarcoMpvMetalViewDelegate {
    func mpvMetalView(_ view: MarcoMpvMetalView, onVideoSizeChanged size: CGSize) {}
    func mpvMetalView(_ view: MarcoMpvMetalView, onTrackSpecUpdated spec: MediaTrackSpec) {}
}

// MARK: - Inline Metal Viewport Uniform

private struct MarcoMetalViewportScale {
    var scaleX: Float
    var scaleY: Float
}

// MARK: - Zero-Copy Metal + libmpv View

/// Pure UIKit view backed directly by `CAMetalLayer` that blits IOSurface-backed `CVPixelBuffer`
/// frames from `MMMpvNativeBridge` with zero CPU copies, Anime4K GLSL shader support, ASS styled
/// subtitles, multi-track switching, HDR tone mapping, and FFmpeg `lavfi` vocal loudness filters.
public final class MarcoMpvMetalView: UIView {
    public override class var layerClass: AnyClass {
        CAMetalLayer.self
    }

    public var metalLayer: CAMetalLayer {
        layer as! CAMetalLayer
    }

    public static var isRuntimeAvailable: Bool {
        #if canImport(MarcoNativeBridges)
        return MMMpvNativeBridge.isRuntimeAvailable()
        #else
        return false
        #endif
    }

    public static let lightSimulatorFallbackMessage = "当前为轻量模拟器模式，已自动使用 AVPlayer 播放"

    public weak var delegate: MarcoMpvMetalViewDelegate?

    public private(set) var currentPositionMs: Int64 = 0
    public private(set) var currentDurationMs: Int64 = 0
    public private(set) var currentBufferedMs: Int64 = 0
    public private(set) var isPlaying: Bool = false
    public private(set) var isBuffering: Bool = false
    public private(set) var currentRate: Float = 1.0
    public private(set) var currentVolume: Float = 1.0
    public private(set) var videoSize: CGSize = .zero
    public private(set) var currentTrackSpec: MediaTrackSpec = MediaTrackSpec()
    public private(set) var currentHwdec: String = ""
    public private(set) var activeDecoderTier: IosDecoderTier = .mpvMetalHardware
    private var lockedAspectMode: MarcoVideoAspectMode = .fit
    public var aspectMode: MarcoVideoAspectMode {
        stateLock.lock()
        let current = lockedAspectMode
        stateLock.unlock()
        return current
    }
    public private(set) var anime4kEnabled: Bool = false
    public private(set) var vocalLoudness: VocalLoudnessPreset = .off
    public private(set) var hdrToneMapping: IosHdrToneMappingMode = .auto

    private static let defaultDemuxerLavfOptions =
        "seg_max_retry=5,strict=experimental,allowed_extensions=ALL,protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]"

    // Metal pipeline state (zero external .metallib required).
    private let metalRenderQueue = DispatchQueue(
        label: "com.pilipala.marcomovie.ios.mpv.metal.render",
        qos: .userInteractive
    )
    private let stateLock = NSLock()
    private var mtlDevice: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?

    private var isMetalPaused = false
    private var isDestroyed = false
    private var isLiveStream = false
    private var hasEmittedFatalErrorForCurrentLoad = false
    private var lastDrawableSize: CGSize = .zero
    private var latestPixelBuffer: CVPixelBuffer?
    private var cachedTracksSnapshot = MarcoMpvTracksSnapshot()
    private var activeAdaptivePlan: AdaptivePlaybackPlan?
    private var lastVideoWidth: Int64 = 0
    private var lastVideoHeight: Int64 = 0
    private var rawVideoCodec: String = ""
    private var rawVideoFormat: String = ""
    private var rawVideoPrimaries: String = ""
    private var rawVideoGamma: String = ""
    private var rawVideoColormatrix: String = ""
    private var rawVideoSigPeak: Double = 0
    private var rawContainerFps: Double = 0
    private var rawEstimatedVfFps: Double = 0
    private var rawAudioCodecName: String = ""
    private var rawAudioChannelCount: Int = 0
    private var rawAudioChannelsDesc: String = ""
    private var lastDemuxerCacheDurationSec: Double = 0
    private var lastPositionDispatchTime: CFTimeInterval = 0
    private var lifecycleObservers: [NSObjectProtocol] = []

    #if canImport(MarcoNativeBridges)
    private var bridge: MMMpvNativeBridge?
    #endif

    private static let inlineMetalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct ViewportScale {
        float scaleX;
        float scaleY;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
    };

    vertex VertexOut marcoMpvVertex(
        uint vertexID [[vertex_id]],
        constant ViewportScale &viewport [[buffer(0)]]
    ) {
        constexpr float2 positions[4] = {
            float2(-1.0,  1.0),
            float2(-1.0, -1.0),
            float2( 1.0,  1.0),
            float2( 1.0, -1.0)
        };
        constexpr float2 texCoords[4] = {
            float2(0.0, 0.0),
            float2(0.0, 1.0),
            float2(1.0, 0.0),
            float2(1.0, 1.0)
        };
        VertexOut out;
        float2 pos = positions[vertexID];
        out.position = float4(pos.x * viewport.scaleX, pos.y * viewport.scaleY, 0.0, 1.0);
        out.texCoord = texCoords[vertexID];
        return out;
    }

    fragment float4 marcoMpvFragment(
        VertexOut in [[stage_in]],
        texture2d<float, access::sample> colorTexture [[texture(0)]]
    ) {
        constexpr sampler linearSampler(
            mag_filter::linear,
            min_filter::linear,
            address::clamp_to_edge
        );
        return colorTexture.sample(linearSampler, in.texCoord);
    }
    """

    // MARK: - Init & Teardown

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        destroy()
    }

    private func commonInit() {
        backgroundColor = .black
        isOpaque = true
        contentMode = .scaleAspectFit
        setupMetalPipeline()
        installLifecycleObservers()
    }

    private func setupMetalPipeline() {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return
        }
        mtlDevice = device
        commandQueue = device.makeCommandQueue()

        let layer = metalLayer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.backgroundColor = UIColor.black.cgColor
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        layer.contentsScale = window?.screen.scale ?? UIScreen.main.scale

        var cache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        if status == kCVReturnSuccess {
            textureCache = cache
        }

        do {
            let library = try device.makeLibrary(source: Self.inlineMetalShaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "marcoMpvVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "marcoMpvFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            pipelineState = nil
        }
    }

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.setMetalRenderingPaused(true)
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.setMetalRenderingPaused(true)
                self?.pause()
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.setMetalRenderingPaused(false)
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.setMetalRenderingPaused(false)
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.applyThermalScalingPolicy()
            }
        )
        lifecycleObservers.append(
            center.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.flushTextureCache()
            }
        )
    }

    private func setMetalRenderingPaused(_ paused: Bool) {
        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        isMetalPaused = paused
        if !paused {
            cachedBuffer = latestPixelBuffer
        }
        stateLock.unlock()

        if paused {
            flushTextureCache()
        } else {
            if let buffer = cachedBuffer {
                enqueueRender(pixelBuffer: buffer)
            }
            #if canImport(MarcoNativeBridges)
            bridge?.renderIfNeeded()
            #endif
        }
    }

    private func flushTextureCache() {
        metalRenderQueue.async { [weak self] in
            if let cache = self?.textureCache {
                CVMetalTextureCacheFlush(cache, 0)
            }
        }
    }

    // MARK: - Layout & Drawable Sizing

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.screen {
            metalLayer.contentsScale = screen.scale
        }
        updateDrawableSizeIfNeeded()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        updateDrawableSizeIfNeeded()
    }

    /// Proportionally clamps pixel drawable dimensions so the longest side never exceeds `maxDimension`
    /// while preserving exact viewport aspect ratio and enforcing a minimum of 64px per axis.
    public static func proportionalPixelDrawableSize(
        boundsSize: CGSize,
        scale: CGFloat,
        maxDimension: CGFloat = 3840.0
    ) -> CGSize {
        let safeScale: CGFloat = (scale.isFinite && scale > 0) ? scale : 1.0
        let safeMax: CGFloat = (maxDimension.isFinite && maxDimension >= 64.0) ? maxDimension : 3840.0
        let rawW: CGFloat = (boundsSize.width.isFinite && boundsSize.width > 0) ? (boundsSize.width * safeScale) : 64.0
        let rawH: CGFloat = (boundsSize.height.isFinite && boundsSize.height > 0) ? (boundsSize.height * safeScale) : 64.0
        let longest = max(rawW, rawH)
        let ratio: CGFloat = (longest > safeMax) ? min(1.0, safeMax / longest) : 1.0
        let width = max(64.0, min(safeMax, (rawW * ratio).rounded()))
        let height = max(64.0, min(safeMax, (rawH * ratio).rounded()))
        return CGSize(width: width, height: height)
    }

    /// Computes normalized Metal vertex scale factors matching `MarcoVideoAspectMode`
    /// (`.fit` inscribed letterbox/pillarbox, `.fill` proportional center-crop cover, `.stretch` full fill).
    public static func computeVertexViewportScale(
        sourceAspect: Float,
        targetAspect: Float,
        aspectMode: MarcoVideoAspectMode
    ) -> (scaleX: Float, scaleY: Float) {
        guard sourceAspect.isFinite, targetAspect.isFinite, sourceAspect > 0, targetAspect > 0 else {
            return (1.0, 1.0)
        }
        switch aspectMode {
        case .stretch:
            return (1.0, 1.0)
        case .fit:
            if abs(sourceAspect - targetAspect) <= 1e-5 {
                return (1.0, 1.0)
            }
            if sourceAspect > targetAspect {
                return (1.0, targetAspect / sourceAspect)
            } else {
                return (sourceAspect / targetAspect, 1.0)
            }
        case .fill:
            if abs(sourceAspect - targetAspect) <= 1e-5 {
                return (1.0, 1.0)
            }
            if sourceAspect > targetAspect {
                return (sourceAspect / targetAspect, 1.0)
            } else {
                return (1.0, targetAspect / sourceAspect)
            }
        }
    }

    private func currentPixelDrawableSize() -> CGSize {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return Self.proportionalPixelDrawableSize(boundsSize: bounds.size, scale: scale)
    }

    private func updateDrawableSizeIfNeeded() {
        guard bounds.width > 1 && bounds.height > 1 else { return }
        let pixelSize = currentPixelDrawableSize()
        guard abs(pixelSize.width - lastDrawableSize.width) >= 1.0
            || abs(pixelSize.height - lastDrawableSize.height) >= 1.0
        else {
            return
        }
        lastDrawableSize = pixelSize
        metalLayer.drawableSize = pixelSize

        #if canImport(MarcoNativeBridges)
        bridge?.resizeDrawable(pixelSize)
        #endif

        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        cachedBuffer = latestPixelBuffer
        stateLock.unlock()
        if let buffer = cachedBuffer {
            enqueueRender(pixelBuffer: buffer)
        }
    }

    // MARK: - Zero-Copy Metal Blit Pipeline

    private func enqueueRender(pixelBuffer: CVPixelBuffer) {
        stateLock.lock()
        let paused = isMetalPaused || isDestroyed
        if !isDestroyed {
            latestPixelBuffer = pixelBuffer
        }
        stateLock.unlock()
        guard !paused else { return }

        metalRenderQueue.async { [weak self] in
            self?.renderPixelBufferOnMetalQueue(pixelBuffer)
        }
    }

    private func renderPixelBufferOnMetalQueue(_ pixelBuffer: CVPixelBuffer) {
        stateLock.lock()
        let blocked = isMetalPaused || isDestroyed
        let currentAspectMode = lockedAspectMode
        stateLock.unlock()
        guard !blocked else { return }

        guard let commandQueue = commandQueue,
              let pipelineState = pipelineState,
              let cache = textureCache
        else {
            return
        }

        let bufWidth = CVPixelBufferGetWidth(pixelBuffer)
        let bufHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard bufWidth > 0 && bufHeight > 0 else { return }

        var cvMetalTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            bufWidth,
            bufHeight,
            0,
            &cvMetalTexture
        )
        guard status == kCVReturnSuccess,
              let metalTexRef = cvMetalTexture,
              let texture = CVMetalTextureGetTexture(metalTexRef)
        else {
            return
        }

        autoreleasepool {
            guard let drawable = metalLayer.nextDrawable() else {
                return
            }

            let drawableW = max(1.0, Float(drawable.texture.width))
            let drawableH = max(1.0, Float(drawable.texture.height))
            let sourceAspect = Float(bufWidth) / Float(bufHeight)
            let targetAspect = drawableW / drawableH
            let viewportScale = Self.computeVertexViewportScale(
                sourceAspect: sourceAspect,
                targetAspect: targetAspect,
                aspectMode: currentAspectMode
            )
            var scale = MarcoMetalViewportScale(
                scaleX: viewportScale.scaleX,
                scaleY: viewportScale.scaleY
            )

            let passDescriptor = MTLRenderPassDescriptor()
            passDescriptor.colorAttachments[0].texture = drawable.texture
            passDescriptor.colorAttachments[0].loadAction = .clear
            passDescriptor.colorAttachments[0].storeAction = .store
            passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

            guard let commandBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor)
            else {
                return
            }

            encoder.setRenderPipelineState(pipelineState)
            encoder.setVertexBytes(&scale, length: MemoryLayout<MarcoMetalViewportScale>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()

            // Retain CoreVideo IOSurface texture & pixel buffer until GPU finishes sampling.
            commandBuffer.addCompletedHandler { _ in
                _ = metalTexRef
                _ = pixelBuffer
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    // MARK: - libmpv Runtime Initialization & Tuning

    #if canImport(MarcoNativeBridges)
    @discardableResult
    private func ensureBridgeReady() -> MMMpvNativeBridge? {
        if let existing = bridge {
            return existing
        }
        guard MMMpvNativeBridge.isRuntimeAvailable() else {
            return nil
        }

        let initialSize = currentPixelDrawableSize()
        lastDrawableSize = initialSize
        metalLayer.drawableSize = initialSize

        guard let created = MMMpvNativeBridge(renderSize: initialSize) else {
            return nil
        }

        created.setOnFrameReady { [weak self] pixelBuffer in
            self?.enqueueRender(pixelBuffer: pixelBuffer)
        }
        created.setOnEvent { [weak self] eventName, payload in
            self?.handleMpvEvent(name: eventName, payload: payload)
        }

        bridge = created
        configureOptimalMpvOptions(on: created)
        return created
    }

    private func configureOptimalMpvOptions(on target: MMMpvNativeBridge) {
        // Hardware decode & zero-copy NV12 VideoToolbox pipeline (or multi-core software decode for Tier 4).
        target.setPropertyString("hwdec", value: activeDecoderTier.mpvHwdecValue)
        target.setPropertyString("hwdec-image-format", value: "nv12")
        target.setPropertyString("vd-lavc-threads", value: activeDecoderTier.mpvLavcThreadsValue)
        target.setPropertyString("tls-verify", value: "no")
        target.setPropertyString("network-timeout", value: "15")
        target.setPropertyString("cache-pause-initial", value: "no")
        target.setPropertyString("cache-pause-wait", value: "1")
        target.setPropertyString("demuxer-readahead-secs", value: isLiveStream ? "5" : "20")
        target.setPropertyString("demuxer-lavf-o", value: Self.defaultDemuxerLavfOptions)

        // RAM-tiered demuxer cache sizing matching physical iOS device memory.
        let memGiB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        let maxBytes: String
        let maxBackBytes: String
        if memGiB <= 3.2 {
            maxBytes = "32MiB"
            maxBackBytes = "16MiB"
        } else if memGiB <= 4.5 {
            maxBytes = "64MiB"
            maxBackBytes = "32MiB"
        } else if memGiB <= 6.5 {
            maxBytes = "96MiB"
            maxBackBytes = "48MiB"
        } else {
            maxBytes = "128MiB"
            maxBackBytes = "64MiB"
        }
        target.setPropertyString("demuxer-max-bytes", value: maxBytes)
        target.setPropertyString("demuxer-max-back-bytes", value: maxBackBytes)

        // Styled ASS / SRT subtitle defaults for Chinese + international cinema fonts.
        target.setPropertyString("sub-ass-override", value: "scale")
        target.setPropertyString("sub-auto", value: "fuzzy")
        target.setPropertyString("sub-font", value: "PingFang SC")
        target.setPropertyString("sub-font-size", value: "44")
        target.setPropertyString("sub-border-size", value: "2.2")
        target.setPropertyString("sub-shadow-offset", value: "1")

        applyThermalScalingPolicy()
        applyAspectModeToBridge(aspectMode)
        applyHdrToneMappingToBridge(hdrToneMapping)
        applyVocalLoudnessToBridge(vocalLoudness)
    }

    private func applyAspectModeToBridge(_ mode: MarcoVideoAspectMode) {
        guard let target = bridge else { return }
        switch mode {
        case .fit:
            target.setPropertyString("keepaspect", value: "yes")
            target.setPropertyString("panscan", value: "0.0")
        case .fill:
            target.setPropertyString("keepaspect", value: "yes")
            target.setPropertyString("panscan", value: "1.0")
        case .stretch:
            target.setPropertyString("keepaspect", value: "no")
            target.setPropertyString("panscan", value: "0.0")
        }
    }

    private func applyHdrToneMappingToBridge(_ mode: IosHdrToneMappingMode) {
        guard let target = bridge else { return }
        let info = ProcessInfo.processInfo
        let constrained = info.isLowPowerModeEnabled
            || info.thermalState == .serious
            || info.thermalState == .critical
        target.setPropertyString("tone-mapping", value: mode.mpvToneMapping)
        target.setPropertyString("hdr-compute-peak", value: constrained ? "no" : mode.computePeak)
    }

    private func applyVocalLoudnessToBridge(_ preset: VocalLoudnessPreset) {
        guard let target = bridge else { return }
        target.setPropertyString("volume-max", value: "\(preset.volumeMax)")
        target.setPropertyString("af", value: preset.audioFilter)
    }
    #endif

    private func applyThermalScalingPolicy() {
        #if canImport(MarcoNativeBridges)
        guard let target = bridge else { return }
        let info = ProcessInfo.processInfo
        let constrained = info.isLowPowerModeEnabled
            || info.thermalState == .serious
            || info.thermalState == .critical
        target.setPropertyString("scale", value: constrained ? "bilinear" : "spline36")
        target.setPropertyString("dscale", value: constrained ? "bilinear" : "mitchell")
        target.setPropertyString("hdr-compute-peak", value: constrained ? "no" : hdrToneMapping.computePeak)
        if constrained && anime4kEnabled {
            target.setPropertyString("glsl-shaders", value: "")
        }
        #endif
    }

    private func configureAudioSessionForMpv() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay, .allowBluetoothA2DP])
        } catch {
            try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        }
        try? session.setActive(true)
    }

    // MARK: - Public Playback API

    public func applyAdaptivePlan(_ plan: AdaptivePlaybackPlan) {
        activeAdaptivePlan = plan
        activeDecoderTier = plan.decoderTier
        hdrToneMapping = plan.effectiveToneMapping
        #if canImport(MarcoNativeBridges)
        guard let target = bridge else { return }
        applyAdaptivePlanToBridge(plan, target: target)
        #endif
    }

    /// Dynamically updates `hwdec` (`"videotoolbox"` for Tier 3 vs `"no"` for Tier 4)
    /// and `vd-lavc-threads` (`"0"` vs `"auto"`) on the running `MMMpvNativeBridge`.
    public func applyDecoderTier(_ tier: IosDecoderTier) {
        activeDecoderTier = tier
        hasEmittedFatalErrorForCurrentLoad = false
        if let existing = activeAdaptivePlan {
            var updatedProps = existing.mpvProperties
            updatedProps["hwdec"] = tier.mpvHwdecValue
            updatedProps["vd-lavc-threads"] = tier.mpvLavcThreadsValue
            if tier == .mpvMetalHardware {
                updatedProps["hwdec-image-format"] = "nv12"
            }
            activeAdaptivePlan = AdaptivePlaybackPlan(
                engine: tier.engineMode,
                decoderTier: tier,
                isAutoSelected: existing.isAutoSelected,
                avPreferredForwardBufferSeconds: existing.avPreferredForwardBufferSeconds,
                avPlayerStartupForwardBufferSeconds: existing.avPlayerStartupForwardBufferSeconds,
                mpvCacheMaxMiB: existing.mpvCacheMaxMiB,
                mpvCacheBackMiB: existing.mpvCacheBackMiB,
                mpvHwdec: tier.mpvHwdecValue,
                mpvHwdecImageFormat: existing.mpvHwdecImageFormat,
                effectiveToneMapping: existing.effectiveToneMapping,
                thermalDowngradeActive: existing.thermalDowngradeActive,
                strategyBadge: existing.thermalDowngradeActive ? "温控·\(tier.shortLabel)" : tier.badgeLabel,
                reason: existing.reason,
                mpvProperties: updatedProps
            )
        }
        #if canImport(MarcoNativeBridges)
        guard let target = bridge else { return }
        target.setPropertyString("hwdec", value: tier.mpvHwdecValue)
        target.setPropertyString("vd-lavc-threads", value: tier.mpvLavcThreadsValue)
        if tier == .mpvMetalHardware {
            target.setPropertyString("hwdec-image-format", value: "nv12")
        }
        #endif
    }

    #if canImport(MarcoNativeBridges)
    private func applyAdaptivePlanToBridge(_ plan: AdaptivePlaybackPlan, target: MMMpvNativeBridge) {
        let props = plan.mpvProperties
        let resolvedHwdec = props["hwdec"]
            ?? (plan.decoderTier == .mpvMultiCoreSoftware ? "no" : plan.mpvHwdec)
        let resolvedThreads = props["vd-lavc-threads"]
            ?? (resolvedHwdec == "no" ? "auto" : plan.decoderTier.mpvLavcThreadsValue)
        target.setPropertyString("hwdec", value: resolvedHwdec)
        target.setPropertyString("vd-lavc-threads", value: resolvedThreads)
        if props["hwdec-image-format"] == nil {
            target.setPropertyString("hwdec-image-format", value: plan.mpvHwdecImageFormat)
        }
        if props["demuxer-max-bytes"] == nil {
            target.setPropertyString("demuxer-max-bytes", value: "\(plan.mpvCacheMaxMiB)MiB")
        }
        if props["demuxer-max-back-bytes"] == nil {
            target.setPropertyString("demuxer-max-back-bytes", value: "\(plan.mpvCacheBackMiB)MiB")
        }
        if props["tone-mapping"] == nil {
            target.setPropertyString("tone-mapping", value: plan.effectiveToneMapping.mpvToneMapping)
        }
        if props["hdr-compute-peak"] == nil {
            target.setPropertyString(
                "hdr-compute-peak",
                value: plan.thermalDowngradeActive ? "no" : plan.effectiveToneMapping.computePeak
            )
        }
        for (key, value) in props.sorted(by: { $0.key < $1.key }) {
            if key == "hwdec" || key == "vd-lavc-threads" { continue }
            target.setPropertyString(key, value: value)
        }
        if plan.thermalDowngradeActive && anime4kEnabled {
            target.setPropertyString("glsl-shaders", value: "")
        }
    }
    #endif

    private func resetDecodedTrackSpecState() {
        lastVideoWidth = 0
        lastVideoHeight = 0
        videoSize = .zero
        rawVideoCodec = ""
        rawVideoFormat = ""
        rawVideoPrimaries = ""
        rawVideoGamma = ""
        rawVideoColormatrix = ""
        rawVideoSigPeak = 0
        rawContainerFps = 0
        rawEstimatedVfFps = 0
        rawAudioCodecName = ""
        rawAudioChannelCount = 0
        rawAudioChannelsDesc = ""
        currentHwdec = ""
        currentTrackSpec = MediaTrackSpec()
    }

    private var pendingExternalSubtitles: [ExternalSubtitleTrack] = []
    private var hasLoadedCurrentFile = false

    public func open(
        url: URL,
        headers: [String: String] = [:],
        startPositionMs: Int64 = 0,
        isLive: Bool = false,
        adaptivePlan: AdaptivePlaybackPlan? = nil,
        externalSubtitles: [ExternalSubtitleTrack] = []
    ) {
        if let plan = adaptivePlan {
            activeAdaptivePlan = plan
            activeDecoderTier = plan.decoderTier
            hdrToneMapping = plan.effectiveToneMapping
        }
        hasEmittedFatalErrorForCurrentLoad = false
        hasLoadedCurrentFile = false
        pendingExternalSubtitles = externalSubtitles
        guard Self.isRuntimeAvailable else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.mpvMetalView(self, onUnavailable: Self.lightSimulatorFallbackMessage)
            }
            return
        }

        #if canImport(MarcoNativeBridges)
        configureAudioSessionForMpv()
        guard let target = ensureBridgeReady() else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.mpvMetalView(self, onUnavailable: "libmpv 渲染引擎初始化失败，已切换至 AVPlayer")
            }
            return
        }

        isLiveStream = isLive
        currentPositionMs = max(0, startPositionMs)
        currentDurationMs = 0
        currentBufferedMs = 0
        isBuffering = true
        cachedTracksSnapshot = MarcoMpvTracksSnapshot()
        resetDecodedTrackSpecState()
        delegate?.mpvMetalView(self, onBufferingChanged: true)

        let headerConfig = MpvHeaderBuilder.build(
            headers: headers,
            defaultUserAgent: CmsClient.defaultSafariUserAgent
        )
        target.setPropertyString("user-agent", value: headerConfig.userAgent)
        target.setPropertyString("referrer", value: headerConfig.referrer)
        // Pass comma-safe header array directly via MPV_FORMAT_NODE_ARRAY so User-Agent, Accept,
        // Accept-Language, and Cookie values containing commas remain 100% intact.
        target.setHttpHeaderFields(headerConfig.httpHeaderFields)
        target.setPropertyString("tls-verify", value: "no")
        target.setPropertyString("network-timeout", value: "15")
        target.setPropertyString("cache", value: "yes")
        target.setPropertyString("cache-pause-initial", value: "no")
        target.setPropertyString("cache-pause-wait", value: "1")
        target.setPropertyString("demuxer-readahead-secs", value: isLive ? "5" : "20")
        target.setPropertyString("demuxer-lavf-o", value: Self.defaultDemuxerLavfOptions)
        target.setPropertyString("cache-secs", value: isLive ? "6" : "28")
        if let plan = adaptivePlan ?? activeAdaptivePlan {
            applyAdaptivePlanToBridge(plan, target: target)
        } else {
            target.setPropertyString("hwdec", value: activeDecoderTier.mpvHwdecValue)
            target.setPropertyString("vd-lavc-threads", value: activeDecoderTier.mpvLavcThreadsValue)
        }
        // Re-assert fast-start & resilient demuxer options after adaptive plan application.
        target.setPropertyString("demuxer-lavf-o", value: Self.defaultDemuxerLavfOptions)
        target.setPropertyString("cache-pause-initial", value: "no")
        target.setPropertyString("cache-pause-wait", value: "1")
        target.setPropertyString("demuxer-readahead-secs", value: isLive ? "5" : "20")
        target.setPropertyString("network-timeout", value: "15")
        target.setPropertyString("tls-verify", value: "no")
        if startPositionMs > 0 && !isLive {
            let startSec = String(format: "%.3f", Double(startPositionMs) / 1000.0)
            target.setPropertyString("start", value: startSec)
        } else {
            target.setPropertyString("start", value: "none")
        }

        target.setPropertyString("pause", value: "no")
        isPlaying = true
        target.setPropertyString("speed", value: String(format: "%.2f", isLive ? 1.0 : currentRate))
        let currentMode = aspectMode
        applyAspectModeToBridge(currentMode)
        target.command(["loadfile", url.absoluteString, "replace"])
        #endif
    }

    public func play() {
        isPlaying = true
        #if canImport(MarcoNativeBridges)
        configureAudioSessionForMpv()
        bridge?.setPropertyString("pause", value: "no")
        #endif
        delegate?.mpvMetalView(
            self,
            onPlaybackStateChanged: isPlaying,
            isBuffering: isBuffering,
            rate: currentRate
        )
    }

    public func pause() {
        isPlaying = false
        #if canImport(MarcoNativeBridges)
        bridge?.setPropertyString("pause", value: "yes")
        #endif
        delegate?.mpvMetalView(
            self,
            onPlaybackStateChanged: isPlaying,
            isBuffering: isBuffering,
            rate: currentRate
        )
    }

    public func seek(toMs positionMs: Int64) {
        let clampedMs = max(0, positionMs)
        currentPositionMs = clampedMs
        #if canImport(MarcoNativeBridges)
        let sec = String(format: "%.3f", Double(clampedMs) / 1000.0)
        bridge?.command(["seek", sec, "absolute", "exact"])
        #endif
    }

    public func setRate(_ rate: Float) {
        let clamped = max(0.25, min(rate, 4.0))
        currentRate = clamped
        #if canImport(MarcoNativeBridges)
        if !isLiveStream {
            bridge?.setPropertyString("speed", value: String(format: "%.2f", clamped))
        }
        #endif
    }

    public func setVolume(_ volume: Float) {
        let maxScalar = Float(vocalLoudness.volumeMax) / 100.0
        let clamped = max(0.0, min(volume, max(1.0, maxScalar)))
        currentVolume = clamped
        #if canImport(MarcoNativeBridges)
        let mpvVol = Int((clamped * 100.0).rounded())
        bridge?.setPropertyString("volume", value: "\(mpvVol)")
        #endif
    }

    public func setAspectMode(_ mode: MarcoVideoAspectMode) {
        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        lockedAspectMode = mode
        cachedBuffer = latestPixelBuffer
        stateLock.unlock()

        switch mode {
        case .fit:
            contentMode = .scaleAspectFit
        case .fill:
            contentMode = .scaleAspectFill
        case .stretch:
            contentMode = .scaleToFill
        }

        #if canImport(MarcoNativeBridges)
        applyAspectModeToBridge(mode)
        bridge?.renderIfNeeded()
        #endif

        if let buffer = cachedBuffer {
            enqueueRender(pixelBuffer: buffer)
        }
    }

    public func setAnime4kEnabled(_ enabled: Bool, shaderPath: String? = nil) {
        anime4kEnabled = enabled
        #if canImport(MarcoNativeBridges)
        guard let target = bridge else { return }
        if !enabled {
            target.setPropertyString("glsl-shaders", value: "")
            return
        }
        let resolvedChain: String
        if let explicit = shaderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            resolvedChain = explicit
        } else {
            resolvedChain = Self.resolveBundledAnime4kShaderChain()
        }
        target.setPropertyString("glsl-shaders", value: resolvedChain)
        #endif
    }

    public func setVocalLoudness(_ preset: VocalLoudnessPreset) {
        vocalLoudness = preset
        #if canImport(MarcoNativeBridges)
        applyVocalLoudnessToBridge(preset)
        #endif
    }

    public func setHdrToneMapping(_ mode: IosHdrToneMappingMode) {
        hdrToneMapping = mode
        #if canImport(MarcoNativeBridges)
        applyHdrToneMappingToBridge(mode)
        #endif
    }

    public func selectAudioTrack(id: String?) {
        #if canImport(MarcoNativeBridges)
        let val = (id == nil || id == "off" || id == "no") ? "no" : id!
        bridge?.setPropertyString("aid", value: val)
        refreshTracksSnapshotFromBridge()
        #endif
    }

    public func selectSubtitleTrack(id: String?) {
        #if canImport(MarcoNativeBridges)
        let val = (id == nil || id == "off" || id == "no") ? "no" : id!
        bridge?.setPropertyString("sid", value: val)
        refreshTracksSnapshotFromBridge()
        #endif
    }

    public func addExternalSubtitle(path: String, title: String = "AI 精译字幕", select: Bool = true) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !hasLoadedCurrentFile {
            pendingExternalSubtitles.append(
                ExternalSubtitleTrack(title: title, url: trimmed, isDefault: select)
            )
            return
        }
        #if canImport(MarcoNativeBridges)
        bridge?.command(["sub-add", trimmed, select ? "select" : "auto", title])
        refreshTracksSnapshotFromBridge()
        #endif
    }

    public func tracksSnapshot() -> MarcoMpvTracksSnapshot {
        #if canImport(MarcoNativeBridges)
        if let json = bridge?.getPropertyString("track-list"), !json.isEmpty {
            cachedTracksSnapshot = Self.parseTrackListJson(json)
        }
        #endif
        return cachedTracksSnapshot
    }

    public func stop() {
        hasLoadedCurrentFile = false
        pendingExternalSubtitles.removeAll()
        #if canImport(MarcoNativeBridges)
        bridge?.command(["stop"])
        #endif
        isPlaying = false
        isBuffering = false
        currentPositionMs = 0
        currentDurationMs = 0
        currentBufferedMs = 0
        resetDecodedTrackSpecState()
        stateLock.lock()
        latestPixelBuffer = nil
        stateLock.unlock()
    }

    public func destroy() {
        stateLock.lock()
        let already = isDestroyed
        isDestroyed = true
        isMetalPaused = true
        latestPixelBuffer = nil
        stateLock.unlock()
        guard !already else { return }

        for token in lifecycleObservers {
            NotificationCenter.default.removeObserver(token)
        }
        lifecycleObservers.removeAll()

        #if canImport(MarcoNativeBridges)
        let currentBridge = bridge
        bridge = nil
        currentBridge?.setOnFrameReady(nil)
        currentBridge?.setOnEvent(nil)
        currentBridge?.destroy()
        #endif

        if let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
            textureCache = nil
        }
        pipelineState = nil
        commandQueue = nil
        mtlDevice = nil
    }

    // MARK: - Bundled Anime4K Shader Chain Discovery

    public static func resolveBundledAnime4kShaderChain() -> String {
        let lightweightFiles = [
            "Anime4K_Clamp_Highlights.glsl",
            "Anime4K_Restore_CNN_S.glsl",
        ]
        var paths: [String] = []
        let fm = FileManager.default
        if let shadersRoot = Bundle.main.url(forResource: "shaders", withExtension: nil) {
            let animeDir = shadersRoot.appendingPathComponent("anime4k", isDirectory: true)
            for name in lightweightFiles {
                let candidate = animeDir.appendingPathComponent(name)
                if fm.fileExists(atPath: candidate.path) {
                    paths.append(candidate.path)
                }
            }
        }
        if paths.isEmpty {
            for name in lightweightFiles {
                let base = (name as NSString).deletingPathExtension
                if let url = Bundle.main.url(forResource: base, withExtension: "glsl", subdirectory: "shaders/anime4k")
                    ?? Bundle.main.url(forResource: base, withExtension: "glsl")
                {
                    paths.append(url.path)
                }
            }
        }
        return paths.joined(separator: ":")
    }

    // MARK: - Event Parsing

    #if canImport(MarcoNativeBridges)
    private func handleMpvEvent(name: String, payload: [String: Any]) {
        switch name {
        case "file-loaded":
            hasLoadedCurrentFile = true
            isBuffering = false
            delegate?.mpvMetalView(self, onBufferingChanged: false)
            if !pendingExternalSubtitles.isEmpty {
                let queued = pendingExternalSubtitles
                pendingExternalSubtitles.removeAll()
                var hasSelectedDefault = false
                for (idx, sub) in queued.enumerated() {
                    let cleanUrl = sub.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanUrl.isEmpty else { continue }
                    let shouldSelect = !hasSelectedDefault && (sub.isDefault || idx == 0)
                    if shouldSelect { hasSelectedDefault = true }
                    let title = sub.title.isEmpty ? "外挂字幕 \(idx + 1)" : sub.title
                    bridge?.command(["sub-add", cleanUrl, shouldSelect ? "select" : "auto", title])
                }
            }
            refreshTracksSnapshotFromBridge()
            syncTrackSpecPropertiesFromBridge()
            if anime4kEnabled {
                setAnime4kEnabled(true)
            }

        case "video-reconfig", "audio-reconfig":
            syncTrackSpecPropertiesFromBridge()

        case "playback-restart":
            isBuffering = false
            if let target = bridge {
                let paused = target.getPropertyFlag("pause", defaultValue: !isPlaying)
                isPlaying = !paused
            }
            delegate?.mpvMetalView(self, onBufferingChanged: false)
            delegate?.mpvMetalView(
                self,
                onPlaybackStateChanged: isPlaying,
                isBuffering: false,
                rate: currentRate
            )

        case "end-file":
            let reason = (payload["reason"] as? NSNumber)?.intValue ?? -1
            let errorCode = (payload["error"] as? NSNumber)?.intValue ?? 0
            if reason == 0 {
                isPlaying = false
                isBuffering = false
                delegate?.mpvMetalView(self, onBufferingChanged: false)
                delegate?.mpvMetalView(
                    self,
                    onPlaybackStateChanged: false,
                    isBuffering: false,
                    rate: currentRate
                )
                delegate?.mpvMetalViewDidComplete(self)
            } else if reason == 4 || (reason != 2 && reason != 3 && reason != 5 && errorCode < 0) {
                let rawErr = ((payload["errorString"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let errText = rawErr.isEmpty ? "libmpv 播放失败 (\(errorCode))" : rawErr
                emitFatalErrorOnce(errText)
            }

        case "log-message":
            let level = ((payload["level"] as? String) ?? "").lowercased()
            guard level == "fatal", activeDecoderTier == .mpvMetalHardware else { return }
            let prefix = ((payload["prefix"] as? String) ?? "").lowercased()
            let text = ((payload["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = "\(prefix) \(text)".lowercased()
            if combined.contains("videotoolbox") || combined.contains("hwdec") {
                let detail = text.isEmpty ? "VideoToolbox 硬件解码失败" : text
                emitFatalErrorOnce("VideoToolbox 硬件解码异常：\(detail)")
            }

        case "property-change":
            guard let propName = payload["name"] as? String else { return }
            let rawValue = payload["value"]
            handlePropertyChange(name: propName, value: rawValue)

        default:
            break
        }
    }

    private func emitFatalErrorOnce(_ message: String) {
        guard !hasEmittedFatalErrorForCurrentLoad else { return }
        hasEmittedFatalErrorForCurrentLoad = true
        isPlaying = false
        isBuffering = false
        delegate?.mpvMetalView(self, onBufferingChanged: false)
        delegate?.mpvMetalView(
            self,
            onPlaybackStateChanged: false,
            isBuffering: false,
            rate: currentRate
        )
        delegate?.mpvMetalView(self, onError: message)
    }

    private func handlePropertyChange(name: String, value: Any?) {
        switch name {
        case "time-pos":
            if let sec = (value as? NSNumber)?.doubleValue, sec.isFinite && sec >= 0 {
                currentPositionMs = Int64((sec * 1000.0).rounded())
                currentBufferedMs = currentPositionMs + Int64((max(0, lastDemuxerCacheDurationSec) * 1000.0).rounded())
                let now = CACurrentMediaTime()
                if now - lastPositionDispatchTime >= 0.25 {
                    lastPositionDispatchTime = now
                    delegate?.mpvMetalView(
                        self,
                        onPositionUpdate: currentPositionMs,
                        durationMs: currentDurationMs,
                        bufferedMs: currentBufferedMs
                    )
                }
            }

        case "duration":
            if let sec = (value as? NSNumber)?.doubleValue, sec.isFinite && sec > 0 {
                currentDurationMs = Int64((sec * 1000.0).rounded())
                delegate?.mpvMetalView(
                    self,
                    onPositionUpdate: currentPositionMs,
                    durationMs: currentDurationMs,
                    bufferedMs: currentBufferedMs
                )
            }

        case "demuxer-cache-duration":
            if let sec = (value as? NSNumber)?.doubleValue, sec.isFinite && sec >= 0 {
                lastDemuxerCacheDurationSec = sec
                currentBufferedMs = currentPositionMs + Int64((sec * 1000.0).rounded())
            }

        case "pause":
            if let paused = (value as? NSNumber)?.boolValue {
                isPlaying = !paused
                delegate?.mpvMetalView(
                    self,
                    onPlaybackStateChanged: isPlaying,
                    isBuffering: isBuffering,
                    rate: currentRate
                )
            }

        case "paused-for-cache":
            if let caching = (value as? NSNumber)?.boolValue {
                isBuffering = caching
                delegate?.mpvMetalView(self, onBufferingChanged: caching)
                delegate?.mpvMetalView(
                    self,
                    onPlaybackStateChanged: isPlaying,
                    isBuffering: caching,
                    rate: currentRate
                )
            }

        case "speed":
            if let spd = (value as? NSNumber)?.floatValue, spd.isFinite && spd > 0 {
                currentRate = spd
                delegate?.mpvMetalView(
                    self,
                    onPlaybackStateChanged: isPlaying,
                    isBuffering: isBuffering,
                    rate: currentRate
                )
            }

        case "video-params/w":
            if let w = (value as? NSNumber)?.int64Value, w > 0 {
                lastVideoWidth = w
                notifyVideoSizeIfReady()
                rebuildAndEmitTrackSpec()
            }

        case "video-params/h":
            if let h = (value as? NSNumber)?.int64Value, h > 0 {
                lastVideoHeight = h
                notifyVideoSizeIfReady()
                rebuildAndEmitTrackSpec()
            }

        case "video-codec":
            rawVideoCodec = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "video-format":
            rawVideoFormat = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "video-params/primaries":
            rawVideoPrimaries = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "video-params/gamma":
            rawVideoGamma = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "video-params/colormatrix":
            rawVideoColormatrix = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "video-params/sig-peak":
            if let peak = (value as? NSNumber)?.doubleValue, peak.isFinite && peak >= 0 {
                rawVideoSigPeak = peak
                rebuildAndEmitTrackSpec()
            }

        case "container-fps":
            if let fps = (value as? NSNumber)?.doubleValue, fps.isFinite && fps > 0 {
                rawContainerFps = fps
                rebuildAndEmitTrackSpec()
            }

        case "estimated-vf-fps":
            if let fps = (value as? NSNumber)?.doubleValue, fps.isFinite && fps > 0 {
                rawEstimatedVfFps = fps
                rebuildAndEmitTrackSpec()
            }

        case "audio-codec-name":
            rawAudioCodecName = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "audio-params/channel-count":
            if let ch = (value as? NSNumber)?.intValue, ch >= 0 {
                rawAudioChannelCount = ch
                rebuildAndEmitTrackSpec()
            }

        case "audio-params/channels":
            rawAudioChannelsDesc = (value as? String) ?? ""
            rebuildAndEmitTrackSpec()

        case "hwdec-current":
            currentHwdec = (value as? String) ?? ""

        case "track-list":
            if let json = value as? String, !json.isEmpty {
                cachedTracksSnapshot = Self.parseTrackListJson(json)
                delegate?.mpvMetalView(self, onTracksUpdated: cachedTracksSnapshot)
                rebuildAndEmitTrackSpec()
            }

        case "aid", "sid":
            refreshTracksSnapshotFromBridge()
            syncTrackSpecPropertiesFromBridge()

        default:
            break
        }
    }

    private func notifyVideoSizeIfReady() {
        guard lastVideoWidth > 0 && lastVideoHeight > 0 else { return }
        let nextSize = CGSize(width: CGFloat(lastVideoWidth), height: CGFloat(lastVideoHeight))
        guard nextSize != videoSize else { return }
        videoSize = nextSize
        delegate?.mpvMetalView(self, onVideoSizeChanged: nextSize)
    }

    private func refreshTracksSnapshotFromBridge() {
        guard let json = bridge?.getPropertyString("track-list"), !json.isEmpty else { return }
        cachedTracksSnapshot = Self.parseTrackListJson(json)
        delegate?.mpvMetalView(self, onTracksUpdated: cachedTracksSnapshot)
        rebuildAndEmitTrackSpec()
    }

    private func syncTrackSpecPropertiesFromBridge() {
        guard let target = bridge else { return }
        let w = Int64(target.getPropertyDouble("video-params/w", defaultValue: Double(lastVideoWidth)).rounded())
        let h = Int64(target.getPropertyDouble("video-params/h", defaultValue: Double(lastVideoHeight)).rounded())
        if w > 0 { lastVideoWidth = w }
        if h > 0 { lastVideoHeight = h }
        notifyVideoSizeIfReady()

        if let vc = target.getPropertyString("video-codec"), !vc.isEmpty { rawVideoCodec = vc }
        if let vf = target.getPropertyString("video-format"), !vf.isEmpty { rawVideoFormat = vf }
        if let prim = target.getPropertyString("video-params/primaries"), !prim.isEmpty { rawVideoPrimaries = prim }
        if let gamma = target.getPropertyString("video-params/gamma"), !gamma.isEmpty { rawVideoGamma = gamma }
        if let cm = target.getPropertyString("video-params/colormatrix"), !cm.isEmpty { rawVideoColormatrix = cm }
        let sigPeak = target.getPropertyDouble("video-params/sig-peak", defaultValue: rawVideoSigPeak)
        if sigPeak.isFinite && sigPeak > 0 { rawVideoSigPeak = sigPeak }

        let cFps = target.getPropertyDouble("container-fps", defaultValue: rawContainerFps)
        if cFps.isFinite && cFps > 0 { rawContainerFps = cFps }
        let vfFps = target.getPropertyDouble("estimated-vf-fps", defaultValue: rawEstimatedVfFps)
        if vfFps.isFinite && vfFps > 0 { rawEstimatedVfFps = vfFps }

        if let ac = target.getPropertyString("audio-codec-name"), !ac.isEmpty { rawAudioCodecName = ac }
        let chCount = Int(target.getPropertyDouble("audio-params/channel-count", defaultValue: Double(rawAudioChannelCount)).rounded())
        if chCount > 0 { rawAudioChannelCount = chCount }
        if let chDesc = target.getPropertyString("audio-params/channels"), !chDesc.isEmpty { rawAudioChannelsDesc = chDesc }
        if let hw = target.getPropertyString("hwdec-current"), !hw.isEmpty { currentHwdec = hw }

        rebuildAndEmitTrackSpec()
    }

    private func rebuildAndEmitTrackSpec() {
        let next = Self.buildTrackSpec(
            width: Int(max(0, lastVideoWidth)),
            height: Int(max(0, lastVideoHeight)),
            videoCodecRaw: rawVideoCodec,
            videoFormatRaw: rawVideoFormat,
            primariesRaw: rawVideoPrimaries,
            gammaRaw: rawVideoGamma,
            colormatrixRaw: rawVideoColormatrix,
            sigPeak: rawVideoSigPeak,
            containerFps: rawContainerFps,
            estimatedVfFps: rawEstimatedVfFps,
            audioCodecRaw: rawAudioCodecName,
            audioChannelCount: rawAudioChannelCount,
            audioChannelsDesc: rawAudioChannelsDesc,
            selectedAudioTrack: cachedTracksSnapshot.audioTracks.first(where: { $0.isSelected })
        )
        guard next != currentTrackSpec else { return }
        currentTrackSpec = next
        delegate?.mpvMetalView(self, onTrackSpecUpdated: next)
    }
    #endif

    private static func buildTrackSpec(
        width: Int,
        height: Int,
        videoCodecRaw: String,
        videoFormatRaw: String,
        primariesRaw: String,
        gammaRaw: String,
        colormatrixRaw: String,
        sigPeak: Double,
        containerFps: Double,
        estimatedVfFps: Double,
        audioCodecRaw: String,
        audioChannelCount: Int,
        audioChannelsDesc: String,
        selectedAudioTrack: MarcoMediaTrack?
    ) -> MediaTrackSpec {
        let vcCombined = "\(videoCodecRaw) \(videoFormatRaw)".lowercased()
        let normalizedVideoCodec: String? = {
            if vcCombined.contains("hevc") || vcCombined.contains("h265") || vcCombined.contains("h.265")
                || vcCombined.contains("hvc1") || vcCombined.contains("hev1")
                || vcCombined.contains("dvh1") || vcCombined.contains("dvhe")
            {
                return "HEVC"
            }
            if vcCombined.contains("av1") || vcCombined.contains("av01") || vcCombined.contains("dav1") {
                return "AV1"
            }
            if vcCombined.contains("h264") || vcCombined.contains("h.264") || vcCombined.contains("avc") {
                return "AVC"
            }
            if vcCombined.contains("vp9") || vcCombined.contains("vp09") {
                return "VP9"
            }
            if vcCombined.contains("mpeg2") {
                return "MPEG2"
            }
            let cleaned = videoFormatRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return cleaned.uppercased()
            }
            let fallback = videoCodecRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            return fallback.isEmpty ? nil : fallback.uppercased()
        }()

        let cmLower = colormatrixRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let gammaLower = gammaRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let primLower = primariesRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let isDolbyVision = cmLower == "dolbyvision"
            || cmLower.contains("dovi")
            || vcCombined.contains("dovi")
            || vcCombined.contains("dvh1")
            || vcCombined.contains("dvhe")
            || vcCombined.contains("dolby")
        let isPq = gammaLower == "pq" || gammaLower.contains("st2084") || gammaLower.contains("smpte2084")
        let isHlg = gammaLower == "hlg" || gammaLower.contains("arib")
        let isHdr10Plus = isPq && (sigPeak > 10.0 || vcCombined.contains("hdr10+") || vcCombined.contains("hdr10plus"))
        let isHdr10 = isPq && !isDolbyVision && !isHdr10Plus
        let isHdr = isDolbyVision || isHdr10Plus || isHdr10 || isHlg
            || (primLower.contains("bt.2020") && sigPeak > 1.5)

        let resolvedFps: Double? = {
            if containerFps.isFinite && containerFps > 1.0 && containerFps <= 240.0 {
                return (containerFps * 100.0).rounded() / 100.0
            }
            if estimatedVfFps.isFinite && estimatedVfFps > 1.0 && estimatedVfFps <= 240.0 {
                return (estimatedVfFps * 100.0).rounded() / 100.0
            }
            return nil
        }()

        let rawAudio = audioCodecRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (selectedAudioTrack?.codec ?? "")
            : audioCodecRaw
        let acLower = rawAudio.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedAudioCodec: String? = {
            if acLower.contains("eac3") || acLower.contains("ec-3") || acLower.contains("e-ac-3") {
                return "EAC3"
            }
            if acLower.contains("ac3") || acLower.contains("ac-3") {
                return "AC3"
            }
            if acLower.contains("truehd") || acLower.contains("mlp") {
                return "TrueHD"
            }
            if acLower.contains("dts") {
                return "DTS"
            }
            if acLower.contains("aac") {
                return "AAC"
            }
            if acLower.contains("flac") {
                return "FLAC"
            }
            if acLower.contains("opus") {
                return "Opus"
            }
            if acLower.contains("alac") {
                return "ALAC"
            }
            let cleaned = rawAudio.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned.uppercased()
        }()

        let resolvedChannels: Int = {
            if audioChannelCount > 0 { return audioChannelCount }
            let chLower = audioChannelsDesc.lowercased()
            if chLower.contains("7.1") { return 8 }
            if chLower.contains("5.1") { return 6 }
            if chLower.contains("stereo") || chLower.contains("2.0") { return 2 }
            if chLower.contains("mono") || chLower.contains("1.0") { return 1 }
            return 0
        }()

        let audioHints = "\(selectedAudioTrack?.title ?? "") \(rawAudio) \(audioChannelsDesc)".lowercased()
        let isAtmos = audioHints.contains("atmos")
            || audioHints.contains("全景声")
            || (resolvedChannels >= 6 && (normalizedAudioCodec == "TrueHD" || normalizedAudioCodec == "EAC3"))
        let isDtsX = audioHints.contains("dts:x") || audioHints.contains("dtsx")

        return MediaTrackSpec(
            width: width,
            height: height,
            videoCodec: normalizedVideoCodec,
            isDolbyVision: isDolbyVision,
            isHdr10Plus: isHdr10Plus,
            isHdr10: isHdr10,
            isHlg: isHlg,
            isHdr: isHdr,
            audioCodec: normalizedAudioCodec,
            isAtmos: isAtmos,
            isDtsX: isDtsX,
            audioChannels: resolvedChannels,
            fps: resolvedFps
        )
    }

    public static func parseTrackListJson(_ json: String) -> MarcoMpvTracksSnapshot {
        guard let data = json.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else {
            return MarcoMpvTracksSnapshot()
        }
        var audio: [MarcoMediaTrack] = []
        var subs: [MarcoMediaTrack] = []
        for item in arr {
            let kind = ((item["type"] as? String) ?? "").lowercased()
            guard kind == "audio" || kind == "sub" else { continue }
            let idVal: String
            if let num = item["id"] as? NSNumber {
                idVal = num.stringValue
            } else if let str = item["id"] as? String {
                idVal = str
            } else {
                continue
            }
            let title = (item["title"] as? String) ?? ""
            let lang = (item["lang"] as? String) ?? ""
            let codec = (item["codec"] as? String) ?? ""
            let selected = (item["selected"] as? NSNumber)?.boolValue ?? false
            let lowerCodec = codec.lowercased()
            let isBitmap = lowerCodec.contains("pgs") || lowerCodec.contains("dvd_subtitle") || lowerCodec.contains("dvb")
            let track = MarcoMediaTrack(
                id: idVal,
                title: title.isEmpty ? (codec.isEmpty ? "轨道 #\(idVal)" : codec.uppercased()) : title,
                language: lang,
                isSelected: selected,
                isBitmapSubtitle: isBitmap,
                codec: codec
            )
            if kind == "audio" {
                audio.append(track)
            } else {
                subs.append(track)
            }
        }
        return MarcoMpvTracksSnapshot(audioTracks: audio, subtitleTracks: subs)
    }
}
