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
    func mpvMetalView(_ view: MarcoMpvMetalView, onSubtitleTextChanged text: String)
    func mpvMetalViewDidLoadFile(_ view: MarcoMpvMetalView)
    func mpvMetalViewDidRenderFirstFrame(_ view: MarcoMpvMetalView)
    func mpvMetalViewDidComplete(_ view: MarcoMpvMetalView)
    func mpvMetalView(_ view: MarcoMpvMetalView, onError message: String)
    func mpvMetalView(_ view: MarcoMpvMetalView, onUnavailable reason: String)
}

public extension MarcoMpvMetalViewDelegate {
    func mpvMetalView(_ view: MarcoMpvMetalView, onVideoSizeChanged size: CGSize) {}
    func mpvMetalView(_ view: MarcoMpvMetalView, onTrackSpecUpdated spec: MediaTrackSpec) {}
    func mpvMetalView(_ view: MarcoMpvMetalView, onSubtitleTextChanged text: String) {}
    func mpvMetalViewDidLoadFile(_ view: MarcoMpvMetalView) {}
    func mpvMetalViewDidRenderFirstFrame(_ view: MarcoMpvMetalView) {}
}

// MARK: - Inline Metal Viewport & Color Uniforms

private struct MarcoMetalViewportScale {
    var scaleX: Float
    var scaleY: Float
}

private struct MarcoMetalColorUniforms: Equatable {
    // Bytes 0..15 (16-byte aligned)
    var mode: Int32             // 0 = non-DV5 (SDR/HDR10/HLG/native gpu-next), 1 = DV Profile 5 IPT-PQ-C2 (ra_gl)
    var inputRangeMode: Int32   // 0 = limited/tv (Y*219/255+16/255, C*224/255+128/255), 1 = full/pc
    var outputGamut: Int32      // 0 = Rec.709, 1 = Display P3, 2 = BT.2020 PQ
    var edrHeadroom: Float      // live screen.currentEDRHeadroom clamped [1.0, 4.0]
    // Bytes 16..31 (16-byte aligned)
    var gammaMode: Float        // mode==0: 0=sRGB/BT.1886, 1=PQ, 2=linear, 3=HLG; mode==1: 2.0=direct no-colormanage passthrough
    var outputTransfer: Int32   // 0 = sRGB/P3 OETF [0, 1] (.bgra8Unorm), 1 = Extended Linear Display P3 (.rgba16Float EDR), 2 = ITU_R_2100_PQ (.rgba16Float)
    var sourcePrimaries: Int32  // 0 = Rec.709, 1 = Display P3, 2 = Rec.2020
    var inputMatrixMode: Int32  // DV5 Step 1 inverse YCbCr matrix: 0 = BT.709 (VUI unspecified default), 1 = BT.2020-NCL, 2 = BT.601
    // Bytes 32..47 (16-byte aligned) — BT.2390 mastering peak & RPU reshaping LUT switches
    var sourcePeakNits: Float
    var hasLumaReshapeLut: Int32
    var hasChromaReshapeLut: Int32
    var reserved0: Float
    // Bytes 48..95: 3x3 yccToRgbMatrix (rows packed as float4 for exact Metal 16-byte alignment)
    var yccToRgbRow0: SIMD4<Float>
    var yccToRgbRow1: SIMD4<Float>
    var yccToRgbRow2: SIMD4<Float>
    // Bytes 96..111: yccToRgbOffset (xyz)
    var yccToRgbOffset: SIMD4<Float>
    // Bytes 112..159: 3x3 lmsToBt2020Matrix = dovi_lms2rgb * rgb_to_lms (unit row sums = 1.0)
    var lmsToBt2020Row0: SIMD4<Float>
    var lmsToBt2020Row1: SIMD4<Float>
    var lmsToBt2020Row2: SIMD4<Float>
    // Bytes 160..303: 33-sample Luma (I) reshaping LUT packed into 9 x SIMD4<Float> (36 floats, slots 0..32 used)
    var lumaLut0: SIMD4<Float>
    var lumaLut1: SIMD4<Float>
    var lumaLut2: SIMD4<Float>
    var lumaLut3: SIMD4<Float>
    var lumaLut4: SIMD4<Float>
    var lumaLut5: SIMD4<Float>
    var lumaLut6: SIMD4<Float>
    var lumaLut7: SIMD4<Float>
    var lumaLut8: SIMD4<Float>
    // Bytes 304..383: 17-sample Chroma P reshaping LUT packed into 5 x SIMD4<Float> (20 floats, slots 0..16 used)
    var chromaPLut0: SIMD4<Float>
    var chromaPLut1: SIMD4<Float>
    var chromaPLut2: SIMD4<Float>
    var chromaPLut3: SIMD4<Float>
    var chromaPLut4: SIMD4<Float>
    // Bytes 384..463: 17-sample Chroma T reshaping LUT packed into 5 x SIMD4<Float> (20 floats, slots 0..16 used)
    var chromaTLut0: SIMD4<Float>
    var chromaTLut1: SIMD4<Float>
    var chromaTLut2: SIMD4<Float>
    var chromaTLut3: SIMD4<Float>
    var chromaTLut4: SIMD4<Float>

    private static func packFloat4(_ values: [Float], base: Int) -> SIMD4<Float> {
        let v0 = base < values.count ? values[base] : 1.0
        let v1 = (base + 1) < values.count ? values[base + 1] : v0
        let v2 = (base + 2) < values.count ? values[base + 2] : v1
        let v3 = (base + 3) < values.count ? values[base + 3] : v2
        return SIMD4<Float>(v0, v1, v2, v3)
    }

    static func make(
        mode: Int32,
        inputRangeMode: Int32,
        outputGamut: Int32,
        edrHeadroom: Float,
        gammaMode: Float,
        outputTransfer: Int32,
        sourcePrimaries: Int32,
        inputMatrixMode: Int32,
        sourcePeakNits: Float = 1000.0,
        matrices: DolbyVisionColorMatrices = .profile5Default,
        reshaping: DolbyVisionReshapingProfile = .identity
    ) -> MarcoMetalColorUniforms {
        let y = matrices.yccToRgbMatrix
        let o = matrices.yccToRgbOffset
        let l = matrices.lmsToBt2020Matrix
        let ll = reshaping.lumaLut
        let cp = reshaping.chromaPLut
        let ct = reshaping.chromaTLut
        let safeSourcePeak: Float = sourcePeakNits.isFinite ? max(400.0, min(sourcePeakNits, 10_000.0)) : 1000.0
        return MarcoMetalColorUniforms(
            mode: mode,
            inputRangeMode: inputRangeMode,
            outputGamut: outputGamut,
            edrHeadroom: edrHeadroom,
            gammaMode: gammaMode,
            outputTransfer: outputTransfer,
            sourcePrimaries: sourcePrimaries,
            inputMatrixMode: inputMatrixMode,
            sourcePeakNits: safeSourcePeak,
            hasLumaReshapeLut: reshaping.hasLumaReshaping ? 1 : 0,
            hasChromaReshapeLut: reshaping.hasChromaReshaping ? 1 : 0,
            reserved0: 0.0,
            yccToRgbRow0: SIMD4<Float>(y[0], y[1], y[2], 0),
            yccToRgbRow1: SIMD4<Float>(y[3], y[4], y[5], 0),
            yccToRgbRow2: SIMD4<Float>(y[6], y[7], y[8], 0),
            yccToRgbOffset: SIMD4<Float>(o[0], o[1], o[2], 0),
            lmsToBt2020Row0: SIMD4<Float>(l[0], l[1], l[2], 0),
            lmsToBt2020Row1: SIMD4<Float>(l[3], l[4], l[5], 0),
            lmsToBt2020Row2: SIMD4<Float>(l[6], l[7], l[8], 0),
            lumaLut0: packFloat4(ll, base: 0),
            lumaLut1: packFloat4(ll, base: 4),
            lumaLut2: packFloat4(ll, base: 8),
            lumaLut3: packFloat4(ll, base: 12),
            lumaLut4: packFloat4(ll, base: 16),
            lumaLut5: packFloat4(ll, base: 20),
            lumaLut6: packFloat4(ll, base: 24),
            lumaLut7: packFloat4(ll, base: 28),
            lumaLut8: packFloat4(ll, base: 32),
            chromaPLut0: packFloat4(cp, base: 0),
            chromaPLut1: packFloat4(cp, base: 4),
            chromaPLut2: packFloat4(cp, base: 8),
            chromaPLut3: packFloat4(cp, base: 12),
            chromaPLut4: packFloat4(cp, base: 16),
            chromaTLut0: packFloat4(ct, base: 0),
            chromaTLut1: packFloat4(ct, base: 4),
            chromaTLut2: packFloat4(ct, base: 8),
            chromaTLut3: packFloat4(ct, base: 12),
            chromaTLut4: packFloat4(ct, base: 16)
        )
    }
}

private typealias MetalCspUniforms = MarcoMetalColorUniforms

// MARK: - Zero-Copy Metal + libmpv View

/// Pure UIKit view backed directly by `CAMetalLayer` that blits IOSurface-backed `CVPixelBuffer`
/// frames from `MMMpvNativeBridge` with zero CPU copies, Anime4K GLSL shader support, ASS styled
/// subtitles, multi-track switching, HDR tone mapping, Dolby Vision Profile 5 `IPT-PQ-C2` Metal
/// color reconstruction, and FFmpeg `lavfi` vocal loudness filters.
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
    public private(set) var hasRenderedFirstFrame: Bool = false
    public private(set) var isDolbyVisionProfile5: Bool = false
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
    private var renderPipelineBgra8: MTLRenderPipelineState?
    private var renderPipelineRgba16Float: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?

    private var isMetalPaused = false
    private var isDestroyed = false
    private var isLiveStream = false
    private var hasEmittedFatalErrorForCurrentLoad = false
    private var lockedHasRenderedFirstFrame = false
    private var currentLoadToken = 0
    private var lockedMinAcceptedColorEpoch: UInt64 = 0
    private var lockedHoldInitialFrameUntilFileSync = false
    private var lockedDeferredInitialPixelBuffer: CVPixelBuffer?
    private var lockedPendingMetalPixelBuffer: CVPixelBuffer?
    private var lockedPendingMetalLoadToken: Int = 0
    private var lockedPendingMetalColorEpoch: UInt64?
    private var lockedIsMetalDrainScheduled: Bool = false
    private var metalTextureFlushCounter: UInt32 = 0
    private var pendingDrawableRebuildAfterSmallBounds = false
    private var lockedLayerTransferMode: Int32 = 0 // 0 = SDR/OETF, 1 = ExtendedLinearP3, 2 = ITU_R_2100_PQ
    private var lockedColorUniforms: MetalCspUniforms = .make(
        mode: 0,
        inputRangeMode: 1,
        outputGamut: 0,
        edrHeadroom: 1.0,
        gammaMode: 0.0,
        outputTransfer: 0,
        sourcePrimaries: 0,
        inputMatrixMode: 0
    )
    private var didOverrideMpvColorForDv5 = false
    private var experimentalHdr10NativeEdr: Bool = false
    private var lastAppliedExplicitMpvTargetPrim: String = ""
    private var lastAppliedExplicitMpvTargetTrc: String = ""
    private var lastAppliedHdrCompositeDecision: HdrCompositeDecision?
    private var currentStreamUrl: URL?
    private var currentStreamProbeHeaders: [String: String] = [:]
    private var didAttemptDvRpuEnrichmentForCurrentLoad = false
    private var currentStreamTitleHint: String = ""
    private var currentStreamOriginalUrlHint: String = ""
    private var currentStreamRemarksHint: String = ""
    private var probedDolbyVisionResult: DolbyVisionProbeResult?
    private var dvProbeTask: Task<Void, Never>?
    private var dvRpuEnrichmentTask: Task<Void, Never>?
    private var lastDrawableSize: CGSize = .zero
    private var latestPixelBuffer: CVPixelBuffer?
    private var cachedTracksSnapshot = MarcoMpvTracksSnapshot()
    private var subtitleDisplayEnabled: Bool = true
    private var lastAppliedMpvSubVisibility: Bool = false
    private var activeAdaptivePlan: AdaptivePlaybackPlan?
    private var lastVideoWidth: Int64 = 0
    private var lastVideoHeight: Int64 = 0
    private var rawVideoCodec: String = ""
    private var rawVideoFormat: String = ""
    private var rawVideoPrimaries: String = ""
    private var rawVideoGamma: String = ""
    private var rawVideoColormatrix: String = ""
    private var rawDolbyVisionProfile: Int = 0
    private var rawTrackVideoCodec: String = ""
    private var rawVideoColorLevels: String = ""
    private var rawVideoOutColormatrix: String = ""
    private var rawVideoSigPeak: Double = 0
    private var rawContainerFps: Double = 0
    private var rawEstimatedVfFps: Double = 0
    private var rawAudioCodecName: String = ""
    private var rawAudioChannelCount: Int = 0
    private var rawAudioChannelsDesc: String = ""
    private var lastDemuxerCacheDurationSec: Double = 0
    private var lastPositionDispatchTime: CFTimeInterval = 0
    private var lastEdrHeadroomRefreshTime: CFTimeInterval = 0
    private var lifecycleObservers: [NSObjectProtocol] = []

    #if canImport(MarcoNativeBridges)
    private var bridge: MMMpvNativeBridge?
    #endif

    // Reference Dolby Vision Profile 5 IPT-PQ-C2 -> LMS' weights (0.097569, 0.205226, 0.676890)
    // are passed dynamically via MetalCspUniforms.yccToRgbMatrix (from live HEVC RPU VdrDmData
    // or dovi_tool Profile5::dm_data() fallback), combined with RPU polynomial reshaping LUTs,
    // libplacebo dovi_lms2rgb * rgb_to_lms, and ITU-R BT.2390-9 perceptual EETF targeting live EDR headroom.
    private static let inlineMetalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct ViewportScale {
        float scaleX;
        float scaleY;
    };

    struct ColorUniforms {
        int32_t mode;
        int32_t inputRangeMode;
        int32_t outputGamut;
        float edrHeadroom;
        float gammaMode;
        int32_t outputTransfer;
        int32_t sourcePrimaries;
        int32_t inputMatrixMode;
        float sourcePeakNits;
        int32_t hasLumaReshapeLut;
        int32_t hasChromaReshapeLut;
        float reserved0;
        float4 yccToRgbRow0;
        float4 yccToRgbRow1;
        float4 yccToRgbRow2;
        float4 yccToRgbOffset;
        float4 lmsToBt2020Row0;
        float4 lmsToBt2020Row1;
        float4 lmsToBt2020Row2;
        float4 lumaLut[9];
        float4 chromaPLut[5];
        float4 chromaTLut[5];
    };

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
    };

    static inline float marcoReadPackedLut(constant float4 *lut, int idx) {
        float4 vec = lut[idx >> 2];
        int lane = idx & 3;
        if (lane == 0) { return vec.x; }
        if (lane == 1) { return vec.y; }
        if (lane == 2) { return vec.z; }
        return vec.w;
    }

    static inline float marcoSampleLumaReshapeLut(constant float4 *lut, float x) {
        float scaled = clamp(x, 0.0, 1.0) * 32.0;
        int lo = min(int(scaled), 31);
        float frac = scaled - float(lo);
        return mix(marcoReadPackedLut(lut, lo), marcoReadPackedLut(lut, lo + 1), frac);
    }

    static inline float marcoSampleChromaReshapeLut(constant float4 *lut, float x) {
        float scaled = clamp(x, 0.0, 1.0) * 16.0;
        int lo = min(int(scaled), 15);
        float frac = scaled - float(lo);
        return mix(marcoReadPackedLut(lut, lo), marcoReadPackedLut(lut, lo + 1), frac);
    }

    static inline float marcoSrgbEotfScalar(float v) {
        float x = clamp(v, 0.0, 1.0);
        return (x <= 0.04045) ? (x / 12.92) : pow((x + 0.055) / 1.055, 2.4);
    }

    static inline float3 marcoSrgbEotf(float3 c) {
        return float3(
            marcoSrgbEotfScalar(c.r),
            marcoSrgbEotfScalar(c.g),
            marcoSrgbEotfScalar(c.b)
        );
    }

    static inline float marcoExtendedSrgbEotfScalar(float v) {
        if (!isfinite(v) || v <= 0.0) {
            return 0.0;
        }
        return (v <= 0.04045) ? (v / 12.92) : pow((v + 0.055) / 1.055, 2.4);
    }

    static inline float3 marcoExtendedSrgbEotf(float3 c) {
        return float3(
            marcoExtendedSrgbEotfScalar(c.r),
            marcoExtendedSrgbEotfScalar(c.g),
            marcoExtendedSrgbEotfScalar(c.b)
        );
    }

    static inline float marcoSrgbOetfScalar(float l) {
        float x = clamp(l, 0.0, 1.0);
        return (x <= 0.0031308) ? (12.92 * x) : (1.055 * pow(x, 1.0 / 2.4) - 0.055);
    }

    static inline float3 marcoSrgbOetf(float3 c) {
        return float3(
            marcoSrgbOetfScalar(c.r),
            marcoSrgbOetfScalar(c.g),
            marcoSrgbOetfScalar(c.b)
        );
    }

    static inline float marcoPqEotfScalar(float v) {
        constexpr float m1 = 2610.0 / 16384.0;
        constexpr float m2 = (2523.0 / 4096.0) * 128.0;
        constexpr float c1 = 3424.0 / 4096.0;
        constexpr float c2 = (2413.0 / 4096.0) * 32.0;
        constexpr float c3 = (2392.0 / 4096.0) * 32.0;
        float x = clamp(v, 0.0, 1.0);
        if (x <= 0.0) {
            return 0.0;
        }
        float p = pow(x, 1.0 / m2);
        float num = p - c1;
        if (num <= 0.0) {
            return 0.0;
        }
        float den = max(c2 - c3 * p, 1e-6);
        return pow(num / den, 1.0 / m1);
    }

    static inline float3 marcoPqEotf(float3 c) {
        return float3(
            marcoPqEotfScalar(c.r),
            marcoPqEotfScalar(c.g),
            marcoPqEotfScalar(c.b)
        );
    }

    static inline float marcoPqOetfScalar(float l) {
        constexpr float m1 = 2610.0 / 16384.0;
        constexpr float m2 = (2523.0 / 4096.0) * 128.0;
        constexpr float c1 = 3424.0 / 4096.0;
        constexpr float c2 = (2413.0 / 4096.0) * 32.0;
        constexpr float c3 = (2392.0 / 4096.0) * 32.0;
        float x = clamp(l, 0.0, 1.0);
        if (x <= 0.0) {
            return 0.0;
        }
        float y = pow(x, m1);
        float ratio = (c1 + c2 * y) / max(1.0 + c3 * y, 1e-6);
        return (ratio <= 0.0) ? 0.0 : pow(ratio, m2);
    }

    static inline float3 marcoPqOetf(float3 c) {
        return float3(
            marcoPqOetfScalar(c.r),
            marcoPqOetfScalar(c.g),
            marcoPqOetfScalar(c.b)
        );
    }

    static inline float marcoHlgInvOetfScalar(float v) {
        constexpr float a = 0.17883277;
        constexpr float b = 0.28466892;
        constexpr float c = 0.55991073;
        float x = clamp(v, 0.0, 1.0);
        return (x <= 0.5) ? ((x * x) / 3.0) : ((exp((x - c) / a) + b) / 12.0);
    }

    static inline float3 marcoHlgToLinear(float3 hlg, float peakGain) {
        float3 scene = float3(
            marcoHlgInvOetfScalar(hlg.r),
            marcoHlgInvOetfScalar(hlg.g),
            marcoHlgInvOetfScalar(hlg.b)
        );
        float ys = max(dot(scene, float3(0.2627, 0.6780, 0.0593)), 1e-6);
        float ootfGain = pow(ys, 0.2) * peakGain;
        return scene * ootfGain;
    }

    static inline float3 marcoConvertPrimariesToDisplayP3(float3 linRgb, int32_t sourcePrimaries) {
        if (sourcePrimaries == 0) {
            // Exact CIE D65 Rec.709 / sRGB -> Linear Display P3
            return float3(
                0.82246197 * linRgb.r + 0.17753803 * linRgb.g,
                0.03319420 * linRgb.r + 0.96680580 * linRgb.g,
                0.01708263 * linRgb.r + 0.07239744 * linRgb.g + 0.91051993 * linRgb.b
            );
        } else if (sourcePrimaries == 2) {
            // Exact CIE D65 Rec.2020 -> Linear Display P3
            return float3(
                 1.34357825 * linRgb.r - 0.28217967 * linRgb.g - 0.06139858 * linRgb.b,
                -0.06529745 * linRgb.r + 1.07578792 * linRgb.g - 0.01049046 * linRgb.b,
                 0.00282179 * linRgb.r - 0.01959849 * linRgb.g + 1.01677671 * linRgb.b
            );
        }
        return linRgb;
    }

    static inline float3 marcoConvertBt2020ToRec709(float3 lin2020) {
        return float3(
             1.66049100 * lin2020.r - 0.58764114 * lin2020.g - 0.07284986 * lin2020.b,
            -0.12455047 * lin2020.r + 1.13289990 * lin2020.g - 0.00834942 * lin2020.b,
            -0.01815076 * lin2020.r - 0.10057890 * lin2020.g + 1.11872966 * lin2020.b
        );
    }

    static inline float3 marcoSoftGamutClamp(float3 linRgb, float3 lumaWeights) {
        float minCh = min(linRgb.r, min(linRgb.g, linRgb.b));
        if (minCh < 0.0) {
            float lum = max(dot(linRgb, lumaWeights), 0.0);
            float denom = max(lum - minCh, 1e-6);
            float t = clamp(lum / denom, 0.0, 1.0);
            linRgb = mix(float3(lum), linRgb, t);
        }
        return max(linRgb, float3(0.0));
    }

    // ITU-R BT.2390-9 perceptual Hermite EETF tone mapping in PQ domain.
    // Input: linear BT.2020 RGB normalized to 10,000 nits (`1.0 == 10,000 nits`).
    // Output: linear BT.2020 RGB normalized to BT.2408 diffuse white (`1.0 == 203 nits`,
    //         peak == targetPeakNits / 203.0 == liveEdrHeadroom) with preserved shadow/midtone
    //         linearity and C1-smooth highlight roll-off (zero hard clipping).
    static inline float3 marcoBt2390ToneMapBt2020ToLinear203(
        float3 linBt2020Norm,
        float sourcePeakNits,
        float targetPeakNits
    ) {
        constexpr float3 bt2020Luma = float3(0.2627, 0.6780, 0.0593);
        float maxRgb = max(linBt2020Norm.r, max(linBt2020Norm.g, linBt2020Norm.b));
        float lum = max(dot(linBt2020Norm, bt2020Luma), 0.0);
        float eLin = max(maxRgb, lum);
        if (eLin <= 1e-7) {
            return float3(0.0);
        }
        float safeTargetNits = clamp(targetPeakNits, 100.0, 4000.0);
        float safeSourceNits = max(clamp(sourcePeakNits, 400.0, 10000.0), safeTargetNits);
        if (safeSourceNits <= safeTargetNits + 1.0) {
            float capNorm = safeTargetNits / 10000.0;
            float scale = (eLin > capNorm) ? (capNorm / eLin) : 1.0;
            return linBt2020Norm * scale * (10000.0 / 203.0);
        }
        float srcPeakPq = marcoPqOetfScalar(safeSourceNits / 10000.0);
        float dstPeakPq = marcoPqOetfScalar(safeTargetNits / 10000.0);
        float maxLum = clamp(dstPeakPq / max(srcPeakPq, 1e-5), 0.1, 1.0);
        float ks = max(0.0, 1.5 * maxLum - 0.5);
        float e1 = clamp(marcoPqOetfScalar(clamp(eLin, 0.0, 1.0)) / max(srcPeakPq, 1e-5), 0.0, 1.0);
        float e2 = e1;
        if (e1 >= ks) {
            float span = max(1.0 - ks, 1e-5);
            float t = clamp((e1 - ks) / span, 0.0, 1.0);
            float t2 = t * t;
            float t3 = t2 * t;
            e2 = (2.0 * t3 - 3.0 * t2 + 1.0) * ks
               + (t3 - 2.0 * t2 + t) * span
               + (-2.0 * t3 + 3.0 * t2) * maxLum;
        }
        float mappedLinNorm = marcoPqEotfScalar(clamp(e2 * srcPeakPq, 0.0, 1.0));
        float scale = mappedLinNorm / max(eLin, 1e-7);
        return linBt2020Norm * scale * (10000.0 / 203.0);
    }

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
        texture2d<float, access::sample> colorTexture [[texture(0)]],
        constant ColorUniforms &uniforms [[buffer(0)]]
    ) {
        constexpr sampler linearSampler(
            mag_filter::linear,
            min_filter::linear,
            address::clamp_to_edge
        );
        float4 sampled = colorTexture.sample(linearSampler, in.texCoord);
        float safeHeadroom = clamp(uniforms.edrHeadroom, 1.0, 4.0);
        constexpr float3 p3LumaWeights = float3(0.22897456, 0.69173852, 0.07928691);
        constexpr float3 bt2020LumaWeights = float3(0.2627, 0.6780, 0.0593);

        if (uniforms.mode == 0) {
            if (uniforms.outputTransfer == 0) {
                return sampled;
            }
            // Extended Linear Display P3 (.rgba16Float EDR) for non-DV5 HDR10 / HLG / native gpu-next output:
            // Decode ra_gl's output gamma & primaries accurately into linear Display P3 bounded by live EDR headroom.
            float3 linRgb;
            if (uniforms.gammaMode < 0.5) {
                linRgb = marcoExtendedSrgbEotf(sampled.rgb);
                linRgb = marcoConvertPrimariesToDisplayP3(linRgb, uniforms.sourcePrimaries);
            } else if (uniforms.gammaMode < 1.5) {
                float3 pqNorm = marcoPqEotf(sampled.rgb);
                float3 mapped2020 = marcoBt2390ToneMapBt2020ToLinear203(
                    pqNorm,
                    uniforms.sourcePeakNits,
                    203.0 * safeHeadroom
                );
                linRgb = marcoConvertPrimariesToDisplayP3(mapped2020, uniforms.sourcePrimaries);
            } else if (uniforms.gammaMode < 2.5) {
                linRgb = max(sampled.rgb, float3(0.0));
                linRgb = marcoConvertPrimariesToDisplayP3(linRgb, uniforms.sourcePrimaries);
            } else {
                linRgb = marcoHlgToLinear(sampled.rgb, safeHeadroom);
                linRgb = marcoConvertPrimariesToDisplayP3(linRgb, uniforms.sourcePrimaries);
            }
            linRgb = marcoSoftGamutClamp(linRgb, p3LumaWeights);
            float p3Max = max(linRgb.r, max(linRgb.g, linRgb.b));
            if (p3Max > safeHeadroom && p3Max > 1e-6) {
                linRgb *= (safeHeadroom / p3Max);
            }
            return float4(max(linRgb, float3(0.0)), 1.0);
        }

        // Dolby Vision Profile 5 (IPT-PQ-C2) libplacebo-exact EDR pipeline:
        // mpv runs with target-prim=auto, target-trc=auto, tone-mapping=clip (zero pass_colormanage distortion),
        // so sampled.rgb is purely mpv's YCbCr -> RGB matrix applied to the raw 10-bit planes.
        // Step 1: Invert mpv's exact input YCbCr matrix (BT.709 for VUI unspecified, BT.2020-NCL, or BT.601).
        float3 rgb = sampled.rgb;
        float kr = 0.2126;
        float kg = 0.7152;
        float kb = 0.0722;
        if (uniforms.inputMatrixMode == 1) {
            kr = 0.2627;
            kg = 0.6780;
            kb = 0.0593;
        } else if (uniforms.inputMatrixMode == 2) {
            kr = 0.2990;
            kg = 0.5870;
            kb = 0.1140;
        }
        float yRec = kr * rgb.r + kg * rgb.g + kb * rgb.b;
        float cbRec = (rgb.b - yRec) / (2.0 * (1.0 - kb));
        float crRec = (rgb.r - yRec) / (2.0 * (1.0 - kr));

        // Recover original full-range 10-bit normalized code values [0, 1].
        // When video-params/colorlevels == "limited", undo Y*219/255+16/255 & C*224/255+128/255 precisely.
        float3 rawCode;
        float3 effectiveOffset = uniforms.yccToRgbOffset.xyz;
        if (uniforms.inputRangeMode == 0) {
            rawCode.x = yRec * (219.0 / 255.0) + (16.0 / 255.0);
            rawCode.y = cbRec * (224.0 / 255.0) + (128.0 / 255.0);
            rawCode.z = crRec * (224.0 / 255.0) + (128.0 / 255.0);
            // Align standard 0.5 chroma neutral offset to 128/255 so achromatic grays (cb=cr=0) have zero tint.
            if (uniforms.hasChromaReshapeLut == 0) {
                if (abs(effectiveOffset.y - 0.5) < 1e-3) { effectiveOffset.y = 128.0 / 255.0; }
                if (abs(effectiveOffset.z - 0.5) < 1e-3) { effectiveOffset.z = 128.0 / 255.0; }
            }
        } else {
            rawCode.x = yRec;
            rawCode.y = cbRec + 0.5;
            rawCode.z = crRec + 0.5;
        }
        rawCode = clamp(rawCode, float3(0.0), float3(1.0));

        // Step 1.5: Apply validated RPU `rpu_data_mapping` polynomial reshaping LUTs (undoing [min_PQ, max_PQ] -> [0, 1] stretch)
        // so dark shadows are not crushed and specular highlights do not overshoot.
        float3 reshapedCode = rawCode;
        if (uniforms.hasLumaReshapeLut != 0) {
            reshapedCode.x = marcoSampleLumaReshapeLut(uniforms.lumaLut, rawCode.x);
        }
        if (uniforms.hasChromaReshapeLut != 0) {
            reshapedCode.y = marcoSampleChromaReshapeLut(uniforms.chromaPLut, rawCode.y);
            reshapedCode.z = marcoSampleChromaReshapeLut(uniforms.chromaTLut, rawCode.z);
        }
        float3 ipt = reshapedCode - effectiveOffset;

        // Step 2: RPU / dovi_tool Profile 5 ycc_to_rgb matrix -> nonlinear LMS' in PQ domain
        float3 lmsPq = float3(
            dot(uniforms.yccToRgbRow0.xyz, ipt),
            dot(uniforms.yccToRgbRow1.xyz, ipt),
            dot(uniforms.yccToRgbRow2.xyz, ipt)
        );

        // Step 3: ST.2084 PQ EOTF -> linear optical LMS [0, 1] (1.0 = 10,000 nits)
        float3 lms = marcoPqEotf(lmsPq);

        // Step 4: libplacebo-exact lmsToBt2020Matrix = dovi_lms2rgb * rgb_to_lms (unit row sums = 1.0)
        float3 linBt2020 = float3(
            dot(uniforms.lmsToBt2020Row0.xyz, lms),
            dot(uniforms.lmsToBt2020Row1.xyz, lms),
            dot(uniforms.lmsToBt2020Row2.xyz, lms)
        );
        linBt2020 = marcoSoftGamutClamp(linBt2020, bt2020LumaWeights);

        // Step 5A: Primary EDR output (.rgba16Float + Extended Linear Display P3 + wantsExtendedDynamicRangeContent = true)
        // ITU-R BT.2390-9 perceptual EETF maps 203 nits -> 1.0 SDR white and smoothly rolls highlights into [1.0, liveEdrHeadroom].
        if (uniforms.outputTransfer == 1) {
            float3 toneMapped2020 = marcoBt2390ToneMapBt2020ToLinear203(
                linBt2020,
                uniforms.sourcePeakNits,
                203.0 * safeHeadroom
            );
            float3 linP3 = marcoConvertPrimariesToDisplayP3(toneMapped2020, 2);
            linP3 = marcoSoftGamutClamp(linP3, p3LumaWeights);
            float p3Max = max(linP3.r, max(linP3.g, linP3.b));
            if (p3Max > safeHeadroom && p3Max > 1e-6) {
                linP3 *= (safeHeadroom / p3Max);
            }
            return float4(max(linP3, float3(0.0)), 1.0);
        }

        // Step 5B: Explicit ITU_R_2100_PQ compatibility output (tone-mapped to live headroom so highlights never hard-clip)
        if (uniforms.outputTransfer == 2) {
            float3 toneMapped2020 = marcoBt2390ToneMapBt2020ToLinear203(
                linBt2020,
                uniforms.sourcePeakNits,
                203.0 * safeHeadroom
            );
            float3 pqBt2020 = marcoPqOetf(clamp(toneMapped2020 * (203.0 / 10000.0), 0.0, 1.0));
            return float4(clamp(pqBt2020, 0.0, 1.0), 1.0);
        }

        // Step 5C: Non-EDR device fallback -> BT.2390 Hermite soft-knee tone mapping into Display P3 / sRGB [0, 1].
        float3 toneMapped2020 = marcoBt2390ToneMapBt2020ToLinear203(
            linBt2020,
            uniforms.sourcePeakNits,
            203.0
        );
        float3 mappedRgb = (uniforms.outputGamut != 0)
            ? marcoConvertPrimariesToDisplayP3(toneMapped2020, 2)
            : marcoConvertBt2020ToRec709(toneMapped2020);
        float3 lumaWeights = (uniforms.outputGamut != 0)
            ? p3LumaWeights
            : float3(0.2126, 0.7152, 0.0722);
        mappedRgb = marcoSoftGamutClamp(mappedRgb, lumaWeights);
        float maxCh = max(mappedRgb.r, max(mappedRgb.g, mappedRgb.b));
        if (maxCh > 1.0 && maxCh > 1e-6) {
            mappedRgb /= maxCh;
        }
        float3 outRgb = marcoSrgbOetf(mappedRgb);
        return float4(clamp(outRgb, 0.0, 1.0), 1.0);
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
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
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
            let vertexFn = library.makeFunction(name: "marcoMpvVertex")
            let fragmentFn = library.makeFunction(name: "marcoMpvFragment")

            let bgraDesc = MTLRenderPipelineDescriptor()
            bgraDesc.vertexFunction = vertexFn
            bgraDesc.fragmentFunction = fragmentFn
            bgraDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            renderPipelineBgra8 = try device.makeRenderPipelineState(descriptor: bgraDesc)

            let halfFloatDesc = MTLRenderPipelineDescriptor()
            halfFloatDesc.vertexFunction = vertexFn
            halfFloatDesc.fragmentFunction = fragmentFn
            halfFloatDesc.colorAttachments[0].pixelFormat = .rgba16Float
            renderPipelineRgba16Float = try? device.makeRenderPipelineState(descriptor: halfFloatDesc)
        } catch {
            renderPipelineBgra8 = nil
            renderPipelineRgba16Float = nil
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
        lifecycleObservers.append(
            center.addObserver(
                forName: UIScreen.brightnessDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.refreshLiveEdrHeadroomIfNeeded()
            }
        )
    }

    private func setMetalRenderingPaused(_ paused: Bool) {
        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        isMetalPaused = paused
        if paused {
            lockedPendingMetalPixelBuffer = nil
        } else {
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
            updateDolbyVisionColorPipelineState()
        }
        let didResize = updateDrawableSizeIfNeeded()
        if didResize && bounds.width >= 2 && bounds.height >= 2 {
            requestRender()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let didResize = updateDrawableSizeIfNeeded()
        if didResize && bounds.width >= 2 && bounds.height >= 2 {
            requestRender()
        }
    }

    /// Synchronizes drawable dimensions when bounds are valid (`>= 2pt`), triggers an immediate
    /// libmpv render pass, and re-blits the latest non-tiny frame onto `CAMetalLayer`.
    public func requestRender() {
        if bounds.width >= 2 && bounds.height >= 2 {
            _ = updateDrawableSizeIfNeeded()
        }
        #if canImport(MarcoNativeBridges)
        bridge?.renderIfNeeded()
        #endif
        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        let blocked = isMetalPaused || isDestroyed || lockedHoldInitialFrameUntilFileSync
        cachedBuffer = latestPixelBuffer
        stateLock.unlock()
        guard !blocked else { return }
        if let buffer = cachedBuffer {
            let bufW = CVPixelBufferGetWidth(buffer)
            let bufH = CVPixelBufferGetHeight(buffer)
            if bufW >= 64 && bufH >= 64 {
                enqueueRender(pixelBuffer: buffer)
            }
        }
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

    @discardableResult
    private func updateDrawableSizeIfNeeded(forceRebuild: Bool = false) -> Bool {
        guard bounds.width >= 2 && bounds.height >= 2 else {
            pendingDrawableRebuildAfterSmallBounds = true
            return false
        }
        let wasPendingSmallBounds = pendingDrawableRebuildAfterSmallBounds
        let pixelSize = currentPixelDrawableSize()
        let sizeChanged = abs(pixelSize.width - lastDrawableSize.width) >= 1.0
            || abs(pixelSize.height - lastDrawableSize.height) >= 1.0
        guard forceRebuild || wasPendingSmallBounds || sizeChanged else {
            return false
        }
        pendingDrawableRebuildAfterSmallBounds = false
        lastDrawableSize = pixelSize
        metalLayer.drawableSize = pixelSize

        #if canImport(MarcoNativeBridges)
        bridge?.resizeDrawable(pixelSize)
        #endif

        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        let blocked = lockedHoldInitialFrameUntilFileSync
        cachedBuffer = blocked ? nil : latestPixelBuffer
        stateLock.unlock()
        if let buffer = cachedBuffer,
           CVPixelBufferGetWidth(buffer) >= 64,
           CVPixelBufferGetHeight(buffer) >= 64
        {
            enqueueRender(pixelBuffer: buffer)
        }
        return true
    }

    // MARK: - Zero-Copy Metal Blit Pipeline

    private func enqueueRender(pixelBuffer: CVPixelBuffer, frameColorEpoch: UInt64? = nil) {
        var shouldScheduleDrain = false
        stateLock.lock()
        let paused = isMetalPaused || isDestroyed
        if let epoch = frameColorEpoch, epoch < lockedMinAcceptedColorEpoch {
            // Discard stale frame rendered by libmpv under an older color target configuration.
            stateLock.unlock()
            return
        }
        if lockedHoldInitialFrameUntilFileSync {
            if !isDestroyed {
                lockedDeferredInitialPixelBuffer = pixelBuffer
                latestPixelBuffer = pixelBuffer
            }
            stateLock.unlock()
            return
        }
        let loadToken = currentLoadToken
        if !isDestroyed {
            latestPixelBuffer = pixelBuffer
            if !paused {
                // Coalesce pending frames: overwrite any older queued frame that hasn't started
                // encoding yet so transient HUD/Glass compositor pressure never builds a frame backlog.
                lockedPendingMetalPixelBuffer = pixelBuffer
                lockedPendingMetalLoadToken = loadToken
                lockedPendingMetalColorEpoch = frameColorEpoch
                if !lockedIsMetalDrainScheduled {
                    lockedIsMetalDrainScheduled = true
                    shouldScheduleDrain = true
                }
            }
        }
        stateLock.unlock()
        guard shouldScheduleDrain else { return }

        metalRenderQueue.async { [weak self] in
            self?.drainPendingMetalRenderOnMetalQueue()
        }
    }

    private func drainPendingMetalRenderOnMetalQueue() {
        while true {
            var nextBuffer: CVPixelBuffer?
            var nextLoadToken = 0
            var nextColorEpoch: UInt64?
            stateLock.lock()
            if isMetalPaused || isDestroyed || lockedHoldInitialFrameUntilFileSync {
                lockedPendingMetalPixelBuffer = nil
                lockedIsMetalDrainScheduled = false
                stateLock.unlock()
                return
            }
            if let pending = lockedPendingMetalPixelBuffer {
                nextBuffer = pending
                nextLoadToken = lockedPendingMetalLoadToken
                nextColorEpoch = lockedPendingMetalColorEpoch
                lockedPendingMetalPixelBuffer = nil
                stateLock.unlock()
            } else {
                lockedIsMetalDrainScheduled = false
                stateLock.unlock()
                return
            }

            if let buffer = nextBuffer {
                renderPixelBufferOnMetalQueue(
                    buffer,
                    loadToken: nextLoadToken,
                    frameColorEpoch: nextColorEpoch
                )
            }
        }
    }

    private func renderPixelBufferOnMetalQueue(
        _ pixelBuffer: CVPixelBuffer,
        loadToken: Int,
        frameColorEpoch: UInt64? = nil
    ) {
        stateLock.lock()
        let staleEpoch = frameColorEpoch.map { $0 < lockedMinAcceptedColorEpoch } ?? false
        let blocked = isMetalPaused || isDestroyed || staleEpoch || lockedHoldInitialFrameUntilFileSync
        let currentAspectMode = lockedAspectMode
        var colorUniforms = lockedColorUniforms
        let layerTransferMode = lockedLayerTransferMode
        stateLock.unlock()
        guard !blocked else { return }

        guard let commandQueue = commandQueue,
              let cache = textureCache
        else {
            return
        }

        let bufWidth = CVPixelBufferGetWidth(pixelBuffer)
        let bufHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard bufWidth > 0 && bufHeight > 0 else { return }

        let pixelFormatType = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let sourceMetalPixelFormat: MTLPixelFormat = (pixelFormatType == kCVPixelFormatType_64RGBAHalf)
            ? .rgba16Float
            : .bgra8Unorm

        var cvMetalTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            sourceMetalPixelFormat,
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

        var didCommitValidFrame = false
        autoreleasepool {
            guard let drawable = metalLayer.nextDrawable() else {
                return
            }

            let drawablePixelFormat = drawable.texture.pixelFormat
            let activePipeline: MTLRenderPipelineState? = (drawablePixelFormat == .rgba16Float)
                ? renderPipelineRgba16Float
                : renderPipelineBgra8
            guard let pipelineState = activePipeline else {
                return
            }

            // Lock shader outputTransfer to the actual drawable pixel format so frames in flight
            // across SDR (.bgra8Unorm) <-> HDR (.rgba16Float ITU_R_2100_PQ / ExtendedLinearP3) switches never mis-encode.
            colorUniforms.outputTransfer = (drawablePixelFormat == .rgba16Float) ? layerTransferMode : 0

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
            encoder.setFragmentBytes(
                &colorUniforms,
                length: MemoryLayout<MarcoMetalColorUniforms>.stride,
                index: 0
            )
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()

            // Retain CoreVideo IOSurface texture & pixel buffer until GPU finishes sampling.
            commandBuffer.addCompletedHandler { _ in
                _ = metalTexRef
                _ = pixelBuffer
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
            // Flush periodically rather than every single frame so CVMetalTextureCache reuses
            // IOSurface-backed MTLTexture wrappers across the 3-slot ring buffer.
            metalTextureFlushCounter &+= 1
            if (metalTextureFlushCounter & 0x3F) == 0 {
                CVMetalTextureCacheFlush(cache, 0)
            }
            didCommitValidFrame = (bufWidth >= 64 && bufHeight >= 64)
        }

        if didCommitValidFrame {
            var shouldNotifyFirstFrame = false
            stateLock.lock()
            if !isDestroyed && currentLoadToken == loadToken && !lockedHasRenderedFirstFrame {
                lockedHasRenderedFirstFrame = true
                shouldNotifyFirstFrame = true
            }
            stateLock.unlock()
            if shouldNotifyFirstFrame {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.stateLock.lock()
                    let stillValid = !self.isDestroyed && self.currentLoadToken == loadToken
                    self.stateLock.unlock()
                    guard stillValid else { return }
                    self.hasRenderedFirstFrame = true
                    self.delegate?.mpvMetalViewDidRenderFirstFrame(self)
                }
            }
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

        let initialSize: CGSize
        if bounds.width < 2 || bounds.height < 2 {
            initialSize = CGSize(width: 1280, height: 720)
            pendingDrawableRebuildAfterSmallBounds = true
        } else {
            initialSize = currentPixelDrawableSize()
            pendingDrawableRebuildAfterSmallBounds = false
        }
        lastDrawableSize = initialSize
        metalLayer.drawableSize = initialSize

        guard let created = MMMpvNativeBridge(renderSize: initialSize) else {
            return nil
        }

        stateLock.lock()
        lockedMinAcceptedColorEpoch = 0
        stateLock.unlock()

        created.setOnFrameReady { [weak self, weak created] pixelBuffer in
            let epoch = created?.committedColorEpoch ?? 0
            self?.enqueueRender(pixelBuffer: pixelBuffer, frameColorEpoch: epoch)
        }
        created.setOnEvent { [weak self] eventName, payload in
            self?.handleMpvEvent(name: eventName, payload: payload)
        }

        didOverrideMpvColorForDv5 = false
        lastAppliedExplicitMpvTargetPrim = ""
        lastAppliedExplicitMpvTargetTrc = ""
        lastAppliedHdrCompositeDecision = nil
        bridge = created
        configureOptimalMpvOptions(on: created)
        return created
    }

    private func configureOptimalMpvOptions(on target: MMMpvNativeBridge) {
        // Hardware decode & 10-bit-preserving VideoToolbox pipeline (or multi-core software decode for Tier 4).
        target.setPropertyString("hwdec", value: activeDecoderTier.mpvHwdecValue)
        target.setPropertyString("hwdec-image-format", value: "auto")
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

        // Text subtitles (SRT/ASS/SSA/VTT) are rendered natively by UIKit `subtitleBackdropView`
        // via mpv's `sub-text` property (which emits regardless of `sub-visibility`).
        // Keeping `sub-visibility="no"` and `sub-font-provider="none"` for text tracks completely
        // eliminates libass CJK font scanning and CPU glyph rasterization stalls on `_renderQueue`,
        // while `syncEffectiveMpvSubVisibility()` automatically flips `sub-visibility="yes"` for
        // PGS/VOBSUB/DVB bitmap subtitle tracks that bypass libass.
        target.setPropertyString("sub-fonts-dir", value: "")
        target.setPropertyString("osd-fonts-dir", value: "")
        target.setPropertyString("sub-font-provider", value: "none")
        target.setPropertyString("embeddedfonts", value: "no")
        target.setPropertyString("sub-ass", value: "yes")
        target.setPropertyString("sub-ass-override", value: "strip")
        target.setPropertyString("sub-auto", value: "fuzzy")
        target.setPropertyString("sub-visibility", value: "no")
        lastAppliedMpvSubVisibility = false
        target.setPropertyString("sub-codepage", value: "utf8:gb18030")
        target.setPropertyString("sub-color", value: "#00000000")
        target.setPropertyString("sub-border-color", value: "#00000000")
        target.setPropertyString("sub-shadow-color", value: "#00000000")
        target.setPropertyString("sub-border-size", value: "0")
        target.setPropertyString("sub-shadow-offset", value: "0")

        applyThermalScalingPolicy()
        applyAspectModeToBridge(aspectMode)
        applyHdrToneMappingToBridge(hdrToneMapping)
        applyVocalLoudnessToBridge(vocalLoudness)
        updateDolbyVisionColorPipelineState()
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
        guard !didOverrideMpvColorForDv5 else { return }
        // Preserve HdrCompositeDecision clip tone-mapping when experimental HDR10 native EDR is active.
        if lastAppliedHdrCompositeDecision?.shaderOutputTransfer == 1 {
            target.setPropertyString("hdr-compute-peak", value: "no")
            return
        }
        let effectiveMapping: String
        if mode == .auto {
            effectiveMapping = isThermallyConstrained() ? "hable" : "bt.2390"
        } else {
            effectiveMapping = mode.mpvToneMapping
        }
        target.setPropertyString("tone-mapping", value: effectiveMapping)
        target.setPropertyString("hdr-compute-peak", value: "no")
    }

    private func applyVocalLoudnessToBridge(_ preset: VocalLoudnessPreset) {
        guard let target = bridge else { return }
        target.setPropertyString("volume-max", value: "\(preset.volumeMax)")
        target.setPropertyString("af", value: preset.audioFilter)
    }
    #endif

    private func isThermallyConstrained() -> Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled
            || info.thermalState == .serious
            || info.thermalState == .critical
    }

    private func applyThermalScalingPolicy() {
        #if canImport(MarcoNativeBridges)
        if let target = bridge {
            let constrained = isThermallyConstrained()
            target.setPropertyString("scale", value: constrained ? "bilinear" : "spline36")
            target.setPropertyString("dscale", value: constrained ? "bilinear" : "mitchell")
            if !didOverrideMpvColorForDv5 {
                target.setPropertyString("hdr-compute-peak", value: "no")
            }
            if constrained && anime4kEnabled {
                target.setPropertyString("glsl-shaders", value: "")
            }
        }
        #endif
        updateDolbyVisionColorPipelineState()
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
                updatedProps["hwdec-image-format"] = "auto"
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
            target.setPropertyString("hwdec-image-format", value: "auto")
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
        let colorControlledByDecision = didOverrideMpvColorForDv5
            || lastAppliedHdrCompositeDecision != nil
            || !lastAppliedExplicitMpvTargetPrim.isEmpty
            || !lastAppliedExplicitMpvTargetTrc.isEmpty
        if !colorControlledByDecision {
            if props["tone-mapping"] == nil {
                target.setPropertyString("tone-mapping", value: plan.effectiveToneMapping.mpvToneMapping)
            }
            target.setPropertyString("hdr-compute-peak", value: "no")
        }
        for (key, value) in props.sorted(by: { $0.key < $1.key }) {
            if key == "hwdec" || key == "vd-lavc-threads" { continue }
            if key == "target-prim" || key == "target-trc" { continue }
            if key == "hdr-compute-peak" {
                if !didOverrideMpvColorForDv5 {
                    target.setPropertyString("hdr-compute-peak", value: "no")
                }
                continue
            }
            if colorControlledByDecision && (
                key == "tone-mapping"
                    || key == "gamut-mapping-mode"
                    || key == "target-colorspace-hint"
            ) {
                continue
            }
            target.setPropertyString(key, value: value)
        }
        if plan.thermalDowngradeActive && anime4kEnabled {
            target.setPropertyString("glsl-shaders", value: "")
        }
        updateDolbyVisionColorPipelineState()
    }
    #endif

    private func resetDecodedTrackSpecState(clearProbeHints: Bool = false) {
        lastVideoWidth = 0
        lastVideoHeight = 0
        videoSize = .zero
        rawVideoCodec = ""
        rawVideoFormat = ""
        rawVideoPrimaries = ""
        rawVideoGamma = ""
        rawVideoColormatrix = ""
        rawDolbyVisionProfile = 0
        rawTrackVideoCodec = ""
        rawVideoColorLevels = ""
        rawVideoOutColormatrix = ""
        rawVideoSigPeak = 0
        rawContainerFps = 0
        rawEstimatedVfFps = 0
        rawAudioCodecName = ""
        rawAudioChannelCount = 0
        rawAudioChannelsDesc = ""
        currentHwdec = ""
        probedDolbyVisionResult = nil
        if clearProbeHints {
            currentStreamTitleHint = ""
            currentStreamOriginalUrlHint = ""
            currentStreamRemarksHint = ""
        }
        currentTrackSpec = MediaTrackSpec()
        updateDolbyVisionColorPipelineState()
    }

    private var pendingExternalSubtitles: [ExternalSubtitleTrack] = []
    private var mountedExternalSubtitlePaths: Set<String> = []
    private var hasLoadedCurrentFile = false

    private static func normalizedExternalSubtitlePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("file://"), let url = URL(string: trimmed) {
            return url.standardizedFileURL.path
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        return trimmed
    }

    public func open(
        url: URL,
        headers: [String: String] = [:],
        startPositionMs: Int64 = 0,
        isLive: Bool = false,
        adaptivePlan: AdaptivePlaybackPlan? = nil,
        externalSubtitles: [ExternalSubtitleTrack] = [],
        title: String = "",
        originalUrl: URL? = nil,
        videoRemarks: String = ""
    ) {
        if let plan = adaptivePlan {
            activeAdaptivePlan = plan
            activeDecoderTier = plan.decoderTier
            hdrToneMapping = plan.effectiveToneMapping
        }
        dvProbeTask?.cancel()
        dvProbeTask = nil
        dvRpuEnrichmentTask?.cancel()
        dvRpuEnrichmentTask = nil
        hasEmittedFatalErrorForCurrentLoad = false
        hasLoadedCurrentFile = false
        hasRenderedFirstFrame = false
        lastPositionDispatchTime = 0
        lastEdrHeadroomRefreshTime = 0
        stateLock.lock()
        currentLoadToken &+= 1
        let activeLoadToken = currentLoadToken
        lockedHasRenderedFirstFrame = false
        lockedHoldInitialFrameUntilFileSync = !isLive
        lockedDeferredInitialPixelBuffer = nil
        lockedPendingMetalPixelBuffer = nil
        latestPixelBuffer = nil
        stateLock.unlock()
        subtitleDisplayEnabled = true
        lastAppliedMpvSubVisibility = false
        #if canImport(MarcoNativeBridges)
        bridge?.setPropertyString("sub-visibility", value: "no")
        #endif
        currentStreamTitleHint = title
        currentStreamOriginalUrlHint = originalUrl?.absoluteString ?? url.absoluteString
        currentStreamRemarksHint = videoRemarks
        mountedExternalSubtitlePaths.removeAll()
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
        resetDecodedTrackSpecState(clearProbeHints: false)
        delegate?.mpvMetalView(self, onBufferingChanged: true)

        let headerConfig = MpvHeaderBuilder.build(
            headers: headers,
            defaultUserAgent: CmsClient.defaultSafariUserAgent
        )
        var probeHeaders = headers
        if !probeHeaders.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            probeHeaders["User-Agent"] = headerConfig.userAgent
        }
        if !headerConfig.referrer.isEmpty,
           !probeHeaders.keys.contains(where: { $0.caseInsensitiveCompare("Referer") == .orderedSame })
        {
            probeHeaders["Referer"] = headerConfig.referrer
        }
        currentStreamUrl = url
        currentStreamProbeHeaders = probeHeaders
        didAttemptDvRpuEnrichmentForCurrentLoad = false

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

        let issueLoadFile: () -> Void = { [weak self, weak target] in
            guard let self = self, let target = target else { return }
            self.stateLock.lock()
            let stillValid = !self.isDestroyed && self.currentLoadToken == activeLoadToken
            self.stateLock.unlock()
            guard stillValid else { return }
            target.command(["loadfile", url.absoluteString, "replace"])
            if !isLive {
                // Bounded failsafe so initial file-sync frame hold can never stall first-frame display.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.60) { [weak self] in
                    self?.releaseInitialFrameHoldIfNeeded(forLoadToken: activeLoadToken, preferFreshRender: false)
                }
            }
        }

        if isLive {
            issueLoadFile()
            return
        }

        if let cachedProbe = DolbyVisionStreamProbe.shared.cachedResult(for: url) {
            applyProbedDolbyVisionResult(
                cachedProbe,
                url: url,
                probeHeaders: probeHeaders,
                loadToken: activeLoadToken
            )
            issueLoadFile()
            return
        }

        let hasDvHint = DolbyVisionStreamProbe.hasDolbyVisionHint(
            title: title,
            originalUrl: currentStreamOriginalUrlHint,
            remarks: videoRemarks
        )
        if hasDvHint {
            // Bounded 450ms pre-load Range sniff for Dolby Vision hinted streams:
            // locks exact DV5 vs DV7/8 color targets, RPU reshaping LUTs, and Metal EDR layer
            // BEFORE frame 0 decodes so zero distorted green/magenta frames ever hit the screen.
            dvProbeTask = Task { [weak self] in
                let quickResult = await DolbyVisionStreamProbe.shared.probe(
                    url: url,
                    headers: probeHeaders,
                    timeoutSeconds: 0.45
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.stateLock.lock()
                    let stillValid = !self.isDestroyed && self.currentLoadToken == activeLoadToken
                    self.stateLock.unlock()
                    guard stillValid else { return }
                    if quickResult.source != .none {
                        self.applyProbedDolbyVisionResult(
                            quickResult,
                            url: url,
                            probeHeaders: probeHeaders,
                            loadToken: activeLoadToken
                        )
                        issueLoadFile()
                    } else {
                        issueLoadFile()
                        self.startBackgroundDolbyVisionProbe(
                            url: url,
                            probeHeaders: probeHeaders,
                            loadToken: activeLoadToken
                        )
                    }
                }
            }
        } else {
            startBackgroundDolbyVisionProbe(
                url: url,
                probeHeaders: probeHeaders,
                loadToken: activeLoadToken
            )
            issueLoadFile()
        }
        #endif
    }

    #if canImport(MarcoNativeBridges)
    private func startBackgroundDolbyVisionProbe(
        url: URL,
        probeHeaders: [String: String],
        loadToken: Int
    ) {
        dvProbeTask?.cancel()
        dvProbeTask = Task { [weak self] in
            let result = await DolbyVisionStreamProbe.shared.probe(
                url: url,
                headers: probeHeaders
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                let stillValid = !self.isDestroyed && self.currentLoadToken == loadToken
                self.stateLock.unlock()
                guard stillValid else { return }
                self.applyProbedDolbyVisionResult(
                    result,
                    url: url,
                    probeHeaders: probeHeaders,
                    loadToken: loadToken
                )
            }
        }
    }

    private func applyProbedDolbyVisionResult(
        _ result: DolbyVisionProbeResult,
        url: URL,
        probeHeaders: [String: String],
        loadToken: Int
    ) {
        probedDolbyVisionResult = result
        if result.isDolbyVision && result.profile > 0 && rawDolbyVisionProfile == 0 {
            rawDolbyVisionProfile = result.profile
        }
        updateDolbyVisionColorPipelineState()
        rebuildAndEmitTrackSpec()

        if result.isProfile5 && !result.reshaping.hasLumaReshaping {
            scheduleBackgroundRpuEnrichmentIfNeeded(
                url: url,
                probeHeaders: probeHeaders,
                loadToken: loadToken
            )
        }
    }

    private func scheduleBackgroundRpuEnrichmentIfNeeded(
        url: URL,
        probeHeaders: [String: String],
        loadToken: Int
    ) {
        guard !isLiveStream, !didAttemptDvRpuEnrichmentForCurrentLoad else { return }
        didAttemptDvRpuEnrichmentForCurrentLoad = true
        dvRpuEnrichmentTask?.cancel()
        dvRpuEnrichmentTask = Task { [weak self] in
            guard let enrichedRpu = await DolbyVisionStreamProbe.shared.probeRpuEnrichment(
                url: url,
                headers: probeHeaders
            ) else {
                return
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                let stillValid = !self.isDestroyed && self.currentLoadToken == loadToken
                self.stateLock.unlock()
                guard stillValid, self.isDolbyVisionProfile5 else {
                    return
                }
                let current = self.probedDolbyVisionResult
                let baseMatrices = current?.matrices ?? .profile5Default
                let baseReshaping = current?.reshaping ?? .identity
                let mergedMatrices = enrichedRpu.hasUncompressedDmData ? enrichedRpu.matrices : baseMatrices
                let mergedReshaping = enrichedRpu.reshaping.hasLumaReshaping
                    ? enrichedRpu.reshaping
                    : baseReshaping
                let mergedDmExtracted = (current?.rpuDmDataExtracted ?? false) || enrichedRpu.hasUncompressedDmData
                guard mergedMatrices != baseMatrices
                    || mergedReshaping != baseReshaping
                    || mergedDmExtracted != (current?.rpuDmDataExtracted ?? false)
                else {
                    return
                }
                self.probedDolbyVisionResult = DolbyVisionProbeResult(
                    isDolbyVision: true,
                    profile: (current?.profile ?? 0) > 0 ? (current?.profile ?? 5) : 5,
                    blSignalCompatibilityId: current?.blSignalCompatibilityId ?? 0,
                    source: (current?.source == nil || current?.source == .none) ? .hevcRpuNal : (current?.source ?? .hevcRpuNal),
                    rpuDetected: true,
                    rpuDmDataExtracted: mergedDmExtracted,
                    matrices: mergedMatrices,
                    reshaping: mergedReshaping
                )
                self.updateDolbyVisionColorPipelineState()
            }
        }
    }

    private func releaseInitialFrameHoldIfNeeded(forLoadToken loadToken: Int, preferFreshRender: Bool) {
        var deferredBuffer: CVPixelBuffer?
        var didReleaseHold = false
        stateLock.lock()
        if !isDestroyed && currentLoadToken == loadToken && lockedHoldInitialFrameUntilFileSync {
            lockedHoldInitialFrameUntilFileSync = false
            didReleaseHold = true
            if !preferFreshRender {
                deferredBuffer = lockedDeferredInitialPixelBuffer
            }
            lockedDeferredInitialPixelBuffer = nil
        }
        stateLock.unlock()
        guard didReleaseHold else { return }
        if preferFreshRender {
            bridge?.renderIfNeeded()
        } else if let buffer = deferredBuffer,
                  CVPixelBufferGetWidth(buffer) >= 64,
                  CVPixelBufferGetHeight(buffer) >= 64
        {
            enqueueRender(pixelBuffer: buffer)
        } else {
            bridge?.renderIfNeeded()
        }
    }
    #endif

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
        cachedBuffer = lockedHoldInitialFrameUntilFileSync ? nil : latestPixelBuffer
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
        updateDolbyVisionColorPipelineState()
        #if canImport(MarcoNativeBridges)
        bridge?.renderIfNeeded()
        #endif
    }

    public func setExperimentalHdr10NativeEdr(_ enabled: Bool) {
        experimentalHdr10NativeEdr = enabled
        updateDolbyVisionColorPipelineState()
        #if canImport(MarcoNativeBridges)
        bridge?.renderIfNeeded()
        #endif
    }

    public func selectAudioTrack(id: String?) {
        #if canImport(MarcoNativeBridges)
        let val = (id == nil || id == "off" || id == "no") ? "no" : id!
        bridge?.setPropertyString("aid", value: val)
        refreshTracksSnapshotFromBridge()
        #endif
    }

    public func setSubtitleVisibility(_ visible: Bool) {
        subtitleDisplayEnabled = visible
        syncEffectiveMpvSubVisibility()
    }

    /// Synchronizes libmpv's `sub-visibility` property strictly to bitmap graphic subtitle tracks
    /// (PGS/VOBSUB/DVB/XSUB). Text subtitle tracks keep `sub-visibility="no"` because mpv emits
    /// `sub-text` regardless of visibility and native UIKit `subtitleBackdropView` renders them
    /// with CoreText — eliminating all libass CJK font scanning and CPU rasterization hitches.
    private func syncEffectiveMpvSubVisibility(explicitTrackId: String? = nil) {
        #if canImport(MarcoNativeBridges)
        guard let target = bridge else { return }
        let selectedIsBitmap: Bool
        if let explicitId = explicitTrackId {
            selectedIsBitmap = cachedTracksSnapshot.subtitleTracks.first(where: { $0.id == explicitId })?.isBitmapSubtitle ?? false
        } else {
            selectedIsBitmap = cachedTracksSnapshot.subtitleTracks.first(where: { $0.isSelected })?.isBitmapSubtitle ?? false
        }
        let shouldShowMpvSubs = IosMpvProfile.shouldEnableMpvSubVisibility(
            overlayEnabled: subtitleDisplayEnabled,
            selectedTrackIsBitmap: selectedIsBitmap
        )
        if shouldShowMpvSubs != lastAppliedMpvSubVisibility {
            lastAppliedMpvSubVisibility = shouldShowMpvSubs
            target.setPropertyString("sub-visibility", value: shouldShowMpvSubs ? "yes" : "no")
        }
        #endif
    }

    public func selectSubtitleTrack(id: String?) {
        #if canImport(MarcoNativeBridges)
        let isOff = (id == nil || id == "off" || id == "no")
        let val = isOff ? "no" : id!
        subtitleDisplayEnabled = !isOff
        // Apply sub-visibility BEFORE selecting track so selecting a Chinese ASS/SRT text track
        // never triggers even a single wasted libass `ass_render_frame` pass.
        syncEffectiveMpvSubVisibility(explicitTrackId: isOff ? nil : val)
        bridge?.setPropertyString("sid", value: val)
        refreshTracksSnapshotFromBridge()
        #endif
    }

    public func addExternalSubtitle(path: String, title: String = "AI 精译字幕", select: Bool = true) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalizedPath = Self.normalizedExternalSubtitlePath(trimmed)
        if !hasLoadedCurrentFile {
            if let existingIdx = pendingExternalSubtitles.firstIndex(where: {
                Self.normalizedExternalSubtitlePath($0.url) == normalizedPath
            }) {
                if select {
                    pendingExternalSubtitles[existingIdx].isDefault = true
                }
                return
            }
            pendingExternalSubtitles.append(
                ExternalSubtitleTrack(title: title, url: trimmed, isDefault: select)
            )
            return
        }
        #if canImport(MarcoNativeBridges)
        if mountedExternalSubtitlePaths.contains(normalizedPath) {
            if select {
                let latestTracksSnapshot = tracksSnapshot()
                if let matched = latestTracksSnapshot.subtitleTracks.first(where: {
                    !($0.externalFilename.isEmpty)
                        && Self.normalizedExternalSubtitlePath($0.externalFilename) == normalizedPath
                }) ?? latestTracksSnapshot.subtitleTracks.first(where: {
                    $0.isExternal && $0.title == title
                }) ?? latestTracksSnapshot.subtitleTracks.first(where: {
                    $0.title == title
                }) {
                    selectSubtitleTrack(id: matched.id)
                } else {
                    setSubtitleVisibility(true)
                    refreshTracksSnapshotFromBridge()
                }
            }
            return
        }
        mountedExternalSubtitlePaths.insert(normalizedPath)
        stateLock.lock()
        let loadToken = currentLoadToken
        stateLock.unlock()
        if select {
            subtitleDisplayEnabled = true
            // External subtitles (SRT/ASS/SSA/VTT) are text tracks rendered natively via UIKit;
            // keep mpv `sub-visibility="no"` so libass never rasterizes invisible CJK glyphs.
            syncEffectiveMpvSubVisibility(explicitTrackId: nil)
        }
        bridge?.command(["sub-add", trimmed, select ? "select" : "auto", title])
        refreshTracksSnapshotFromBridge()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let stillValid = !self.isDestroyed && self.currentLoadToken == loadToken
            self.stateLock.unlock()
            guard stillValid else { return }
            self.refreshTracksSnapshotFromBridge()
        }
        #endif
    }

    public func tracksSnapshot() -> MarcoMpvTracksSnapshot {
        #if canImport(MarcoNativeBridges)
        if let json = bridge?.getPropertyString("track-list"), !json.isEmpty {
            cachedTracksSnapshot = Self.parseTrackListJson(json)
            syncEffectiveMpvSubVisibility()
        }
        #endif
        return cachedTracksSnapshot
    }

    public func stop() {
        dvProbeTask?.cancel()
        dvProbeTask = nil
        dvRpuEnrichmentTask?.cancel()
        dvRpuEnrichmentTask = nil
        currentStreamUrl = nil
        currentStreamProbeHeaders = [:]
        didAttemptDvRpuEnrichmentForCurrentLoad = false
        hasLoadedCurrentFile = false
        hasRenderedFirstFrame = false
        pendingExternalSubtitles.removeAll()
        mountedExternalSubtitlePaths.removeAll()
        #if canImport(MarcoNativeBridges)
        bridge?.command(["stop"])
        #endif
        isPlaying = false
        isBuffering = false
        currentPositionMs = 0
        currentDurationMs = 0
        currentBufferedMs = 0
        lastPositionDispatchTime = 0
        lastEdrHeadroomRefreshTime = 0
        stateLock.lock()
        currentLoadToken &+= 1
        lockedHasRenderedFirstFrame = false
        lockedHoldInitialFrameUntilFileSync = false
        lockedDeferredInitialPixelBuffer = nil
        lockedPendingMetalPixelBuffer = nil
        latestPixelBuffer = nil
        stateLock.unlock()
        resetDecodedTrackSpecState(clearProbeHints: true)
    }

    public func destroy() {
        dvProbeTask?.cancel()
        dvProbeTask = nil
        dvRpuEnrichmentTask?.cancel()
        dvRpuEnrichmentTask = nil
        currentStreamUrl = nil
        currentStreamProbeHeaders = [:]
        didAttemptDvRpuEnrichmentForCurrentLoad = false
        stateLock.lock()
        let already = isDestroyed
        isDestroyed = true
        isMetalPaused = true
        lockedHoldInitialFrameUntilFileSync = false
        lockedDeferredInitialPixelBuffer = nil
        lockedPendingMetalPixelBuffer = nil
        latestPixelBuffer = nil
        stateLock.unlock()
        guard !already else { return }

        for token in lifecycleObservers {
            NotificationCenter.default.removeObserver(token)
        }
        lifecycleObservers.removeAll()

        didOverrideMpvColorForDv5 = false
        lastAppliedExplicitMpvTargetPrim = ""
        lastAppliedExplicitMpvTargetTrc = ""
        lastAppliedHdrCompositeDecision = nil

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
        renderPipelineBgra8 = nil
        renderPipelineRgba16Float = nil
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

    // MARK: - Dolby Vision Profile 5 & Metal EDR Color Calibration

    /// Pure detector identifying Dolby Vision Profile 5 (`IPT-PQ-C2` / `dvh1` without HDR10/HLG base layer)
    /// while excluding Profiles 7/8 that carry BT.2020 HDR10 compatibility layers handled natively by libmpv.
    public static func detectDolbyVisionProfile5(
        dolbyVisionProfile: Int,
        colormatrix: String,
        trackVideoCodec: String,
        videoCodec: String,
        gamma: String,
        primaries: String,
        videoFormat: String = "",
        title: String = "",
        originalUrl: String = "",
        remarks: String = "",
        probeResult: DolbyVisionProbeResult? = nil
    ) -> Bool {
        if let probe = probeResult, probe.source != .none {
            if probe.isDolbyVision {
                if probe.profile == 5 { return true }
                if probe.profile == 7 || probe.profile == 8 { return false }
                if probe.isProfile5 { return true }
            }
        }
        if dolbyVisionProfile == 5 {
            return true
        }
        if dolbyVisionProfile == 7 || dolbyVisionProfile == 8 {
            return false
        }
        let cmLower = colormatrix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cmLower == "dolbyvision" || cmLower.contains("dolbyvision") {
            return true
        }
        let codecLower = "\(trackVideoCodec) \(videoCodec)".lowercased()
        let isDvh1OrDvhe = codecLower.contains("dvh1") || codecLower.contains("dvhe")
        if isDvh1OrDvhe && dolbyVisionProfile == 0 {
            let gammaLower = gamma.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let primLower = primaries.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let hasHdrCompatLayer = (gammaLower == "pq"
                || gammaLower == "hlg"
                || gammaLower.contains("st2084")
                || gammaLower.contains("smpte2084")
                || gammaLower.contains("arib"))
                || primLower.contains("bt.2020")
            if !hasHdrCompatLayer {
                return true
            }
        }
        // Heuristic pre-activation before Range probe returns (or on non-Range servers):
        // 10-bit HEVC + VUI unspecified (bt.709) + explicit Dolby Vision title/URL tag without HDR10 BL.
        let hasAuthoritativeProbeResult = probeResult.map { $0.source != DolbyVisionProbeResult.Source.none } ?? false
        if !hasAuthoritativeProbeResult && dolbyVisionProfile == 0 {
            if DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "\(trackVideoCodec) \(videoCodec)",
                videoFormat: videoFormat,
                colormatrix: colormatrix,
                gamma: gamma,
                primaries: primaries,
                title: title,
                originalUrl: originalUrl,
                remarks: remarks
            ) {
                return true
            }
        }
        return false
    }

    @discardableResult
    private func updateDolbyVisionColorPipelineState() -> Bool {
        let detectedDv5 = Self.detectDolbyVisionProfile5(
            dolbyVisionProfile: rawDolbyVisionProfile,
            colormatrix: rawVideoColormatrix,
            trackVideoCodec: rawTrackVideoCodec,
            videoCodec: rawVideoCodec,
            gamma: rawVideoGamma,
            primaries: rawVideoPrimaries,
            videoFormat: rawVideoFormat,
            title: currentStreamTitleHint,
            originalUrl: currentStreamOriginalUrlHint,
            remarks: currentStreamRemarksHint,
            probeResult: probedDolbyVisionResult
        )
        isDolbyVisionProfile5 = detectedDv5

        #if canImport(MarcoNativeBridges)
        let nativeGpuNextActive = bridge?.isNativeGpuNextActive ?? false
        #else
        let nativeGpuNextActive = false
        #endif

        let inGamma = rawVideoGamma.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let primLower = rawVideoPrimaries.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let inIsPq = inGamma == "pq" || inGamma.contains("st2084") || inGamma.contains("smpte2084")
        let inIsHlg = inGamma == "hlg" || inGamma.contains("arib")
        let isHdrSignal = detectedDv5
            || (probedDolbyVisionResult?.isDolbyVision == true)
            || inIsPq
            || inIsHlg
            || primLower.contains("bt.2020")
            || currentTrackSpec.isHdr

        let screen = window?.screen ?? UIScreen.main
        let supportsP3 = screen.traitCollection.displayGamut == .P3
        let potentialHeadroom = Float(MarcoAvPlayerEngine.potentialEdrHeadroom())
        let supportsEdr = potentialHeadroom.isFinite && potentialHeadroom > 1.01
        let rawLiveHeadroom = Float(MarcoAvPlayerEngine.currentEdrHeadroom(for: screen))
        let clampedHeadroom: Float = rawLiveHeadroom.isFinite ? max(1.0, min(rawLiveHeadroom, 4.0)) : 1.0
        let thermallyConstrained = isThermallyConstrained()

        let decision = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: detectedDv5,
                isNativeGpuNextActive: nativeGpuNextActive,
                isHdrSignal: isHdrSignal,
                supportsEdr: supportsEdr,
                supportsDisplayP3: supportsP3,
                hasHalfFloatPipeline: renderPipelineRgba16Float != nil,
                preferredToneMapping: hdrToneMapping,
                experimentalHdr10NativeEdr: experimentalHdr10NativeEdr,
                isThermallyConstrained: thermallyConstrained
            )
        )
        var didUpdateMpvColorProperties = false
        #if canImport(MarcoNativeBridges)
        let useDv5Shader = (decision.shaderMode == 1)
        if let target = bridge {
            if useDv5Shader {
                let mpvColorChanged = !didOverrideMpvColorForDv5
                    || lastAppliedExplicitMpvTargetPrim != decision.mpvTargetPrim
                    || lastAppliedExplicitMpvTargetTrc != decision.mpvTargetTrc
                    || lastAppliedHdrCompositeDecision?.mpvToneMapping != decision.mpvToneMapping
                    || lastAppliedHdrCompositeDecision?.mpvGamutMappingMode != decision.mpvGamutMappingMode
                    || lastAppliedHdrCompositeDecision?.mpvHdrComputePeak != decision.mpvHdrComputePeak
                    || lastAppliedHdrCompositeDecision?.mpvTargetColorspaceHint != decision.mpvTargetColorspaceHint
                if mpvColorChanged {
                    // Keep DV Profile 5 passthrough auto targets so mpv's pass_colormanage does not
                    // apply pow(2.4) or gamut matrix distortion to nonlinear IPT-PQ-C2 planes.
                    target.setPropertyString("target-prim", value: "auto")
                    target.setPropertyString("target-trc", value: "auto")
                    target.setPropertyString("tone-mapping", value: "clip")
                    target.setPropertyString("gamut-mapping-mode", value: "clip")
                    target.setPropertyString("hdr-compute-peak", value: "no")
                    target.setPropertyString("target-colorspace-hint", value: decision.mpvTargetColorspaceHint)
                    didOverrideMpvColorForDv5 = true
                    lastAppliedExplicitMpvTargetPrim = decision.mpvTargetPrim
                    lastAppliedExplicitMpvTargetTrc = decision.mpvTargetTrc
                    lastAppliedHdrCompositeDecision = decision
                    didUpdateMpvColorProperties = true
                }
            } else {
                let leavingDv5 = didOverrideMpvColorForDv5
                let mpvColorChanged = lastAppliedHdrCompositeDecision == nil
                    || lastAppliedExplicitMpvTargetPrim != decision.mpvTargetPrim
                    || lastAppliedExplicitMpvTargetTrc != decision.mpvTargetTrc
                    || lastAppliedHdrCompositeDecision?.mpvToneMapping != decision.mpvToneMapping
                    || lastAppliedHdrCompositeDecision?.mpvGamutMappingMode != decision.mpvGamutMappingMode
                    || lastAppliedHdrCompositeDecision?.mpvHdrComputePeak != decision.mpvHdrComputePeak
                    || lastAppliedHdrCompositeDecision?.mpvTargetColorspaceHint != decision.mpvTargetColorspaceHint
                if leavingDv5 || mpvColorChanged {
                    // Explicitly apply non-DV5 targets from HdrCompositeDecision (single source of truth).
                    target.setPropertyString("target-prim", value: decision.mpvTargetPrim)
                    target.setPropertyString("target-trc", value: decision.mpvTargetTrc)
                    target.setPropertyString("tone-mapping", value: decision.mpvToneMapping)
                    target.setPropertyString("gamut-mapping-mode", value: decision.mpvGamutMappingMode)
                    target.setPropertyString("hdr-compute-peak", value: decision.mpvHdrComputePeak)
                    target.setPropertyString("target-colorspace-hint", value: decision.mpvTargetColorspaceHint)
                    didOverrideMpvColorForDv5 = false
                    lastAppliedExplicitMpvTargetPrim = decision.mpvTargetPrim
                    lastAppliedExplicitMpvTargetTrc = decision.mpvTargetTrc
                    lastAppliedHdrCompositeDecision = decision
                    didUpdateMpvColorProperties = true
                }
            }
        }
        #endif

        let activeReshaping: DolbyVisionReshapingProfile = detectedDv5
            ? (probedDolbyVisionResult?.reshaping ?? .identity)
            : .identity
        let resolvedSourcePeakNits: Float
        if detectedDv5 {
            if activeReshaping.hasLumaReshaping || (probedDolbyVisionResult?.rpuDmDataExtracted == true) {
                resolvedSourcePeakNits = activeReshaping.sourceMaxNits
            } else {
                // Conservative mastering peak when RPU reshaping / source_max_pq is not yet available,
                // rolling highlights smoothly without clipping bright specular regions.
                resolvedSourcePeakNits = 2000.0
            }
        } else if rawVideoSigPeak.isFinite && rawVideoSigPeak > 1.5 {
            resolvedSourcePeakNits = Float(max(400.0, min(rawVideoSigPeak * 203.0, 10_000.0)))
        } else {
            resolvedSourcePeakNits = 1000.0
        }

        let desiredPixelFormat: MTLPixelFormat = (decision.pixelFormat == .rgba16Float)
            ? .rgba16Float
            : .bgra8Unorm
        if metalLayer.pixelFormat != desiredPixelFormat {
            metalLayer.pixelFormat = desiredPixelFormat
        }

        var layerTransferMode: Int32 = decision.shaderOutputTransfer
        var effectiveWantsEdr = decision.wantsExtendedDynamicRangeContent
        switch decision.colorSpace {
        case .itur2100PQ:
            if let pq2100Space = CGColorSpace(name: CGColorSpace.itur_2100_PQ) {
                metalLayer.colorspace = pq2100Space
                if #available(iOS 16.0, *) {
                    metalLayer.edrMetadata = CAEDRMetadata.hdr10(
                        minLuminance: 0.005,
                        maxLuminance: resolvedSourcePeakNits,
                        opticalOutputScale: 100.0
                    )
                }
            } else {
                if metalLayer.pixelFormat != .bgra8Unorm {
                    metalLayer.pixelFormat = .bgra8Unorm
                }
                metalLayer.colorspace = supportsP3
                    ? (CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB))
                    : CGColorSpace(name: CGColorSpace.sRGB)
                if #available(iOS 16.0, *) {
                    metalLayer.edrMetadata = nil
                }
                layerTransferMode = 0
                effectiveWantsEdr = false
            }
        case .extendedLinearDisplayP3:
            if let extendedLinearP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) {
                metalLayer.colorspace = extendedLinearP3
                if #available(iOS 16.0, *) {
                    // Explicit BT.2390 tone-mapping targets live currentEDRHeadroom; keep edrMetadata nil
                    // so CoreAnimation performs direct linear EDR composition without double tone-mapping.
                    metalLayer.edrMetadata = nil
                }
            } else {
                if metalLayer.pixelFormat != .bgra8Unorm {
                    metalLayer.pixelFormat = .bgra8Unorm
                }
                metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB)
                if #available(iOS 16.0, *) {
                    metalLayer.edrMetadata = nil
                }
                layerTransferMode = 0
                effectiveWantsEdr = false
            }
        case .displayP3:
            if let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) {
                metalLayer.colorspace = displayP3
            } else if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
                metalLayer.colorspace = srgb
            }
            if #available(iOS 16.0, *) {
                metalLayer.edrMetadata = nil
            }
        case .sRGB:
            if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
                metalLayer.colorspace = srgb
            }
            if #available(iOS 16.0, *) {
                metalLayer.edrMetadata = nil
            }
        }
        if #available(iOS 16.0, *) {
            metalLayer.wantsExtendedDynamicRangeContent = effectiveWantsEdr
        }

        let levelsLower = rawVideoColorLevels.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let inputRangeModeValue: Int32 = (levelsLower == "limited" || levelsLower == "tv") ? 0 : 1

        // Determine which YCbCr matrix mpv used to produce FBO RGB strictly for DV5 Step 1 inverse.
        let cmRaw = rawVideoColormatrix.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmLower = (cmRaw.isEmpty ? rawVideoOutColormatrix : cmRaw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let inputMatrixModeValue: Int32
        if cmLower.contains("2020") {
            inputMatrixModeValue = 1
        } else if cmLower.contains("601") || cmLower.contains("smpte170") || cmLower.contains("bt.470") {
            inputMatrixModeValue = 2
        } else {
            // Unspecified VUI HD/4K defaults to BT.709 in FFmpeg/libmpv.
            inputMatrixModeValue = 0
        }

        let effectiveOutputGamut: Int32 = (layerTransferMode == decision.shaderOutputTransfer)
            ? decision.shaderOutputGamut
            : (supportsP3 ? 1 : 0)

        let activeMatrices = probedDolbyVisionResult?.matrices ?? .profile5Default
        let nextUniforms = MetalCspUniforms.make(
            mode: decision.shaderMode,
            inputRangeMode: inputRangeModeValue,
            outputGamut: effectiveOutputGamut,
            edrHeadroom: clampedHeadroom,
            gammaMode: decision.shaderGammaMode,
            outputTransfer: layerTransferMode,
            sourcePrimaries: decision.shaderSourcePrimaries,
            inputMatrixMode: inputMatrixModeValue,
            sourcePeakNits: resolvedSourcePeakNits,
            matrices: activeMatrices,
            reshaping: activeReshaping
        )

        var uniformsChanged = false
        var cachedBuffer: CVPixelBuffer?
        var nextColorEpoch: UInt64?
        var isHoldingInitialFrame = false
        stateLock.lock()
        isHoldingInitialFrame = lockedHoldInitialFrameUntilFileSync
        if didUpdateMpvColorProperties {
            // Advance color epoch & drop pre-switch buffers so stale frames rendered under old
            // libmpv target-prim/target-trc are NEVER re-blitted through the new shader mode.
            lockedMinAcceptedColorEpoch &+= 1
            nextColorEpoch = lockedMinAcceptedColorEpoch
            latestPixelBuffer = nil
            lockedDeferredInitialPixelBuffer = nil
        }
        if lockedColorUniforms != nextUniforms || lockedLayerTransferMode != layerTransferMode {
            lockedColorUniforms = nextUniforms
            lockedLayerTransferMode = layerTransferMode
            uniformsChanged = true
            if !didUpdateMpvColorProperties && !isHoldingInitialFrame {
                cachedBuffer = latestPixelBuffer
            }
        }
        stateLock.unlock()

        #if canImport(MarcoNativeBridges)
        if didUpdateMpvColorProperties, let epoch = nextColorEpoch {
            bridge?.commitColorEpochAndRender(epoch)
        }
        if detectedDv5 && !activeReshaping.hasLumaReshaping,
           let streamUrl = currentStreamUrl
        {
            stateLock.lock()
            let token = currentLoadToken
            stateLock.unlock()
            scheduleBackgroundRpuEnrichmentIfNeeded(
                url: streamUrl,
                probeHeaders: currentStreamProbeHeaders,
                loadToken: token
            )
        }
        #endif

        if !didUpdateMpvColorProperties,
           uniformsChanged,
           !isHoldingInitialFrame,
           let buffer = cachedBuffer,
           CVPixelBufferGetWidth(buffer) >= 64,
           CVPixelBufferGetHeight(buffer) >= 64
        {
            enqueueRender(pixelBuffer: buffer)
        }
        return didUpdateMpvColorProperties
    }

    /// Synchronizes live `UIScreen.currentEDRHeadroom` into active EDR Metal uniforms whenever
    /// display brightness / Ambient Light / EDR ramp changes, preventing blown-out highlight clipping.
    private func refreshLiveEdrHeadroomIfNeeded() {
        let screen = window?.screen ?? UIScreen.main
        let rawLive = Float(MarcoAvPlayerEngine.currentEdrHeadroom(for: screen))
        let liveHeadroom: Float = rawLive.isFinite ? max(1.0, min(rawLive, 4.0)) : 1.0
        var cachedBuffer: CVPixelBuffer?
        stateLock.lock()
        let activeTransfer = lockedLayerTransferMode
        let holdingInitial = lockedHoldInitialFrameUntilFileSync
        if activeTransfer != 0 && abs(lockedColorUniforms.edrHeadroom - liveHeadroom) >= 0.03 {
            lockedColorUniforms.edrHeadroom = liveHeadroom
            if !holdingInitial {
                cachedBuffer = latestPixelBuffer
            }
        }
        stateLock.unlock()
        if let buffer = cachedBuffer,
           CVPixelBufferGetWidth(buffer) >= 64,
           CVPixelBufferGetHeight(buffer) >= 64
        {
            enqueueRender(pixelBuffer: buffer)
        }
    }

    // MARK: - Event Parsing

    #if canImport(MarcoNativeBridges)
    private func handleMpvEvent(name: String, payload: [String: Any]) {
        switch name {
        case "file-loaded":
            hasLoadedCurrentFile = true
            isBuffering = false
            delegate?.mpvMetalView(self, onBufferingChanged: false)
            var didMountPendingSub = false
            if !pendingExternalSubtitles.isEmpty {
                let queued = pendingExternalSubtitles
                pendingExternalSubtitles.removeAll()
                var hasSelectedDefault = false
                for (idx, sub) in queued.enumerated() {
                    let cleanUrl = sub.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanUrl.isEmpty else { continue }
                    let normPath = Self.normalizedExternalSubtitlePath(cleanUrl)
                    guard mountedExternalSubtitlePaths.insert(normPath).inserted else { continue }
                    let shouldSelect = !hasSelectedDefault && (sub.isDefault || idx == 0)
                    if shouldSelect { hasSelectedDefault = true }
                    let title = sub.title.isEmpty ? "外挂字幕 \(idx + 1)" : sub.title
                    if shouldSelect {
                        subtitleDisplayEnabled = true
                        syncEffectiveMpvSubVisibility(explicitTrackId: nil)
                    }
                    bridge?.command(["sub-add", cleanUrl, shouldSelect ? "select" : "auto", title])
                    didMountPendingSub = true
                }
            }
            refreshTracksSnapshotFromBridge()
            if didMountPendingSub {
                stateLock.lock()
                let loadToken = currentLoadToken
                stateLock.unlock()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    guard let self = self else { return }
                    self.stateLock.lock()
                    let stillValid = !self.isDestroyed && self.currentLoadToken == loadToken
                    self.stateLock.unlock()
                    guard stillValid else { return }
                    self.refreshTracksSnapshotFromBridge()
                }
            }
            let didChangeMpvColor = syncTrackSpecPropertiesFromBridge()
            stateLock.lock()
            let fileLoadedToken = currentLoadToken
            stateLock.unlock()
            releaseInitialFrameHoldIfNeeded(
                forLoadToken: fileLoadedToken,
                preferFreshRender: didChangeMpvColor
            )
            if anime4kEnabled {
                setAnime4kEnabled(true)
            }
            _ = updateDrawableSizeIfNeeded()
            if !didChangeMpvColor {
                requestRender()
            }
            delegate?.mpvMetalViewDidLoadFile(self)

        case "video-reconfig":
            let didChangeMpvColor = syncTrackSpecPropertiesFromBridge()
            if !hasRenderedFirstFrame && !didChangeMpvColor {
                requestRender()
            }

        case "audio-reconfig":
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
                if now - lastPositionDispatchTime >= 0.08 {
                    lastPositionDispatchTime = now
                    delegate?.mpvMetalView(
                        self,
                        onPositionUpdate: currentPositionMs,
                        durationMs: currentDurationMs,
                        bufferedMs: currentBufferedMs
                    )
                }
                if now - lastEdrHeadroomRefreshTime >= 0.20 {
                    lastEdrHeadroomRefreshTime = now
                    refreshLiveEdrHeadroomIfNeeded()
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
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "video-format":
            rawVideoFormat = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "video-params/primaries":
            rawVideoPrimaries = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "video-params/gamma":
            rawVideoGamma = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "video-params/colormatrix":
            rawVideoColormatrix = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "current-tracks/video/dolby-vision-profile":
            rawDolbyVisionProfile = (value as? NSNumber)?.intValue ?? 0
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "current-tracks/video/codec":
            rawTrackVideoCodec = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()
            rebuildAndEmitTrackSpec()

        case "video-params/colorlevels":
            rawVideoColorLevels = (value as? String) ?? ""
            updateDolbyVisionColorPipelineState()

        case "video-out-params/colormatrix":
            rawVideoOutColormatrix = (value as? String) ?? ""
            if isDolbyVisionProfile5 {
                updateDolbyVisionColorPipelineState()
            }

        case "video-params/sig-peak":
            if let peak = (value as? NSNumber)?.doubleValue, peak.isFinite && peak >= 0 {
                rawVideoSigPeak = peak
                updateDolbyVisionColorPipelineState()
                rebuildAndEmitTrackSpec()
            }

        case "container-fps":
            if let fps = (value as? NSNumber)?.doubleValue, fps.isFinite && fps > 0 {
                rawContainerFps = fps
                rebuildAndEmitTrackSpec()
            }

        case "estimated-vf-fps":
            if let fps = (value as? NSNumber)?.doubleValue, fps.isFinite && fps > 0 {
                let prevRounded = rawEstimatedVfFps.rounded()
                let nextRounded = fps.rounded()
                rawEstimatedVfFps = fps
                // Only rebuild badges/layout if container-fps is absent AND whole-frame FPS changed,
                // preventing 23.97/23.98 jitter from triggering per-frame HUD badge & stage relayout.
                if rawContainerFps <= 1.0 && abs(nextRounded - prevRounded) >= 1.0 {
                    rebuildAndEmitTrackSpec()
                }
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
                syncEffectiveMpvSubVisibility()
                delegate?.mpvMetalView(self, onTracksUpdated: cachedTracksSnapshot)
                rebuildAndEmitTrackSpec()
            }

        case "aid", "sid":
            refreshTracksSnapshotFromBridge()
            syncTrackSpecPropertiesFromBridge()

        case "sub-text":
            let text = (value as? String) ?? ""
            if Thread.isMainThread {
                delegate?.mpvMetalView(self, onSubtitleTextChanged: text)
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.mpvMetalView(self, onSubtitleTextChanged: text)
                }
            }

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
        syncEffectiveMpvSubVisibility()
        delegate?.mpvMetalView(self, onTracksUpdated: cachedTracksSnapshot)
        rebuildAndEmitTrackSpec()
    }

    @discardableResult
    private func syncTrackSpecPropertiesFromBridge() -> Bool {
        guard let target = bridge else { return false }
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
        let dvProfile = Int(target.getPropertyInt64("current-tracks/video/dolby-vision-profile", defaultValue: Int64(rawDolbyVisionProfile)))
        if dvProfile > 0 { rawDolbyVisionProfile = dvProfile }
        if let trackCodec = target.getPropertyString("current-tracks/video/codec"), !trackCodec.isEmpty {
            rawTrackVideoCodec = trackCodec
        }
        if let levels = target.getPropertyString("video-params/colorlevels"), !levels.isEmpty {
            rawVideoColorLevels = levels
        }
        if let outCm = target.getPropertyString("video-out-params/colormatrix"), !outCm.isEmpty {
            rawVideoOutColormatrix = outCm
        }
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

        let didChangeMpvColor = updateDolbyVisionColorPipelineState()
        rebuildAndEmitTrackSpec()
        return didChangeMpvColor
    }
    #endif

    private func rebuildAndEmitTrackSpec() {
        let probedDv = isDolbyVisionProfile5 || (probedDolbyVisionResult?.isDolbyVision == true)
        let effectiveDvProfile = rawDolbyVisionProfile > 0
            ? rawDolbyVisionProfile
            : (probedDolbyVisionResult?.profile ?? 0)
        let next = Self.buildTrackSpec(
            width: Int(max(0, lastVideoWidth)),
            height: Int(max(0, lastVideoHeight)),
            videoCodecRaw: rawVideoCodec,
            videoFormatRaw: rawVideoFormat,
            primariesRaw: rawVideoPrimaries,
            gammaRaw: rawVideoGamma,
            colormatrixRaw: rawVideoColormatrix,
            dolbyVisionProfile: effectiveDvProfile,
            probedIsDolbyVision: probedDv,
            trackVideoCodecRaw: rawTrackVideoCodec,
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

    private static func buildTrackSpec(
        width: Int,
        height: Int,
        videoCodecRaw: String,
        videoFormatRaw: String,
        primariesRaw: String,
        gammaRaw: String,
        colormatrixRaw: String,
        dolbyVisionProfile: Int = 0,
        probedIsDolbyVision: Bool = false,
        trackVideoCodecRaw: String = "",
        sigPeak: Double,
        containerFps: Double,
        estimatedVfFps: Double,
        audioCodecRaw: String,
        audioChannelCount: Int,
        audioChannelsDesc: String,
        selectedAudioTrack: MarcoMediaTrack?
    ) -> MediaTrackSpec {
        let vcCombined = "\(videoCodecRaw) \(videoFormatRaw) \(trackVideoCodecRaw)".lowercased()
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

        let isDolbyVision = probedIsDolbyVision
            || dolbyVisionProfile > 0
            || cmLower == "dolbyvision"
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
                return estimatedVfFps.rounded()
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
            let isExternal = (item["external"] as? NSNumber)?.boolValue ?? false
            let externalFilename = (item["external-filename"] as? String) ?? ""
            let isBitmap = IosMpvProfile.isBitmapSubtitleCodec(codec)
            let track = MarcoMediaTrack(
                id: idVal,
                title: title.isEmpty ? (codec.isEmpty ? "轨道 #\(idVal)" : codec.uppercased()) : title,
                language: lang,
                isSelected: selected,
                isBitmapSubtitle: isBitmap,
                codec: codec,
                isExternal: isExternal,
                externalFilename: externalFilename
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
