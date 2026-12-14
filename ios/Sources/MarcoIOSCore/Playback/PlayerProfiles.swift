// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Device thermal pressure state mapped from `ProcessInfo.ThermalState`.
public enum IosThermalState: Int, Codable, CaseIterable, Hashable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public var isElevated: Bool {
        rawValue >= IosThermalState.fair.rawValue
    }

    public var isThrottled: Bool {
        self == .serious || self == .critical
    }

    public var labelZh: String {
        switch self {
        case .nominal: return "正常"
        case .fair: return "轻微升温"
        case .serious: return "严重发热"
        case .critical: return "临界高温"
        }
    }

    public static func from(_ state: ProcessInfo.ThermalState) -> IosThermalState {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }
}

/// RAM-tiered libmpv demuxer cache sizing resolving the default 33 MiB mobile buffer bottleneck.
public enum IosRamBufferTier: String, CaseIterable, Hashable, Sendable {
    case standardUnder6Gb
    case high6GbPlusDefault
    case high6GbPlusLarge
    case liveLean

    public var maxBytes: Int {
        switch self {
        case .standardUnder6Gb: return 67_108_864 // 64 MiB
        case .high6GbPlusDefault: return 134_217_728 // 128 MiB
        case .high6GbPlusLarge: return 268_435_456 // 256 MiB
        case .liveLean: return 16_777_216 // 16 MiB
        }
    }

    public var maxBackBytes: Int {
        switch self {
        case .standardUnder6Gb: return 16_777_216 // 16 MiB
        case .high6GbPlusDefault: return 33_554_432 // 32 MiB
        case .high6GbPlusLarge: return 67_108_864 // 64 MiB
        case .liveLean: return 4_194_304 // 4 MiB
        }
    }

    public var readaheadSecs: Int {
        switch self {
        case .standardUnder6Gb: return 30
        case .high6GbPlusDefault: return 60
        case .high6GbPlusLarge: return 90
        case .liveLean: return 5
        }
    }
}

/// Builds iOS-tuned libmpv properties for 4K/10-bit zero-copy VideoToolbox decoding,
/// RAM-tiered demuxer buffering, HDR tone mapping, thermal backoff, and 4-tier vocal loudness.
public enum IosMpvProfile {
    /// ~5.2 GiB threshold cleanly separating 6 GB+ devices (~5.5-5.9 GiB reported) from 4 GB devices (~3.6-3.9 GiB).
    public static let highRamPhysicalBytesThreshold: UInt64 = 5_583_457_485

    /// FFmpeg/libavformat demuxer options enabling resilient HLS retries and non-standard/disguised segment extensions.
    public static let defaultDemuxerLavfOptions =
        "seg_max_retry=5,strict=experimental,allowed_extensions=ALL,protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]"

    public static func isHighRamDevice(_ physicalMemoryBytes: UInt64?) -> Bool {
        guard let bytes = physicalMemoryBytes, bytes > 0 else { return false }
        return bytes >= highRamPhysicalBytesThreshold
    }

    public static func resolveBufferTier(
        physicalMemoryBytes: UInt64? = nil,
        largeBuffer: Bool = false,
        isLive: Bool = false
    ) -> IosRamBufferTier {
        if isLive { return .liveLean }
        if isHighRamDevice(physicalMemoryBytes) {
            return largeBuffer ? .high6GbPlusLarge : .high6GbPlusDefault
        }
        return .standardUnder6Gb
    }

    /// Activates low-power thermal mode (`hdr-compute-peak=no`, `dither-depth=no`, `video-sync=audio`)
    /// when thermal state reaches `.fair` or higher, or on legacy iOS < 16.
    public static func shouldUseLowPowerThermalMode(
        thermalState: IosThermalState = .nominal,
        iosMajorVersion: Int = 0
    ) -> Bool {
        if thermalState.isElevated { return true }
        if iosMajorVersion > 0 && iosMajorVersion < 16 { return true }
        return false
    }

    public static func buildVocalLoudnessProperties(_ preset: VocalLoudnessPreset) -> [String: String] {
        [
            "volume-max": "\(preset.volumeMax)",
            "af": preset.audioFilter,
        ]
    }

    /// Identifies graphic/bitmap subtitle codecs (PGS, VOBSUB, DVB, XSUB) that must be composited
    /// directly by libmpv (`sub-visibility=yes`) rather than rendered as plain text via `sub-text`.
    public static func isBitmapSubtitleCodec(_ codec: String) -> Bool {
        let lower = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.contains("hdmv_text") {
            return false
        }
        return lower.contains("pgs")
            || lower.contains("dvd_subtitle")
            || lower.contains("dvdsub")
            || lower.contains("dvb")
            || lower.contains("vobsub")
            || lower.contains("xsub")
    }

    /// Returns whether libmpv's internal subtitle renderer (`sub-visibility`) should be enabled.
    ///
    /// Text subtitles (SRT/ASS/SSA/VTT/mov_text) are rendered natively via CoreText/UIKit using
    /// mpv's `sub-text` property (which emits regardless of `sub-visibility`), so keeping
    /// `sub-visibility="no"` for text tracks completely eliminates libass FreeType/CoreText CJK
    /// glyph rasterization stalls while preserving full PGS/VOBSUB bitmap subtitle rendering.
    public static func shouldEnableMpvSubVisibility(
        overlayEnabled: Bool,
        selectedTrackIsBitmap: Bool
    ) -> Bool {
        overlayEnabled && selectedTrackIsBitmap
    }

    public static func buildMpvProperties(
        physicalMemoryBytes: UInt64? = nil,
        largeBuffer: Bool = false,
        isLive: Bool = false,
        hdrToneMapping: IosHdrToneMappingMode = .auto,
        vocalLoudness: VocalLoudnessPreset = .off,
        hwdec: String = "videotoolbox",
        lowPowerThermalMode: Bool = false
    ) -> [String: String] {
        let tier = resolveBufferTier(
            physicalMemoryBytes: physicalMemoryBytes,
            largeBuffer: largeBuffer,
            isLive: isLive
        )
        var props: [String: String] = [
            "cache": "yes",
            "cache-on-disk": "no",
            "hwdec": hwdec,
            "hwdec-image-format": "auto",
            "vd-lavc-threads": "0",
            "vd-lavc-dr": "yes",
            "framedrop": "vo",
            "demuxer-max-bytes": "\(tier.maxBytes)",
            "demuxer-max-back-bytes": "\(tier.maxBackBytes)",
            "demuxer-readahead-secs": "\(tier.readaheadSecs)",
            "hr-seek": "yes",
            "sub-ass-override": "strip",
            "sub-font-provider": "none",
            "embeddedfonts": "no",
            "tone-mapping": hdrToneMapping.mpvToneMapping,
            "hdr-compute-peak": "no",
            "gamut-mapping-mode": "perceptual",
            "dither-depth": lowPowerThermalMode ? "no" : "auto",
            "target-colorspace-hint": "no",
        ]
        props["demuxer-lavf-o"] = Self.defaultDemuxerLavfOptions
        props["cache-pause-initial"] = "no"
        props["cache-pause-wait"] = "1"
        props["network-timeout"] = "15"
        props["tls-verify"] = "no"
        if lowPowerThermalMode {
            props["video-sync"] = "audio"
        }
        for (k, v) in buildVocalLoudnessProperties(vocalLoudness) {
            props[k] = v
        }
        return props
    }
}

/// Manages SHA-256 integrity verification and thermal throttling guard for bundled
/// `bloc97/Anime4K v4.0.1` GLSL shaders (`Anime4K_Upscale_CNN_x2_S.glsl` single-pass tier on iOS).
public enum Anime4kShaderManager {
    public static let upstreamTag = "v4.0.1"
    public static let iosSinglePassShaderFile = "Anime4K_Upscale_CNN_x2_S.glsl"

    /// Pinned SHA-256 digests matching `flutter/assets/shaders/anime4k/manifest.json`.
    public static let expectedShaderSha256: [String: String] = [
        "Anime4K_Clamp_Highlights.glsl":
            "8c5fb67c76bed3021f8a27b050c3b97a6ac1b284f9ce91c04189015c354c0217",
        "Anime4K_Restore_CNN_S.glsl":
            "97c24dc370ab300c108bfaa09db7f175aeff343674842c299cf3940a3d330427",
        "Anime4K_Restore_CNN_M.glsl":
            "67ea3ed26539e8de3b7d307688535d2ff17e8d147e11dda0247da7770dbecf41",
        "Anime4K_Restore_CNN_VL.glsl":
            "35036722733305cd4d4e57660b883bbe2569ba2914033c254327107d7b77e35e",
        "Anime4K_Upscale_CNN_x2_S.glsl":
            "4c53ec2e287908f7ee7bcb266b0170421626d663576468b7d7dafc62962649a4",
        "Anime4K_Upscale_CNN_x2_M.glsl":
            "716e02098a68f0d648761f2b96b4dd139e1cb09b174bb369fca3aa34328fff7e",
    ]

    public static func isAllowed(thermalState: IosThermalState) -> Bool {
        !thermalState.isThrottled
    }

    public static func shouldShowUltraHdWarning(videoHeight: Int) -> Bool {
        videoHeight > 1080
    }

    public static func verifyShaderIntegrity(fileName: String, data: Data) -> Bool {
        guard let expected = expectedShaderSha256[fileName], !data.isEmpty else { return false }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return actual == expected
    }

    public static func candidateShaderDirectories() -> [URL] {
        var dirs: [URL] = []
        #if SWIFT_PACKAGE
        if let resUrl = Bundle.module.resourceURL {
            dirs.append(resUrl.appendingPathComponent("shaders/anime4k", isDirectory: true))
            dirs.append(resUrl.appendingPathComponent("anime4k", isDirectory: true))
        }
        #endif
        if let mainRes = Bundle.main.resourceURL {
            dirs.append(mainRes.appendingPathComponent("shaders/anime4k", isDirectory: true))
            dirs.append(mainRes.appendingPathComponent("anime4k", isDirectory: true))
        }
        let coreRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        dirs.append(coreRoot.appendingPathComponent("Resources/shaders/anime4k", isDirectory: true))
        let repoRoot = coreRoot
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        dirs.append(repoRoot.appendingPathComponent("flutter/assets/shaders/anime4k", isDirectory: true))
        return dirs
    }

    /// Resolves and verifies the SHA-256 digest of a bundled Anime4K GLSL shader file.
    /// Throws when throttled (`serious`/`critical`), missing, or integrity check fails.
    public static func resolveVerifiedShaderPath(
        fileName: String = iosSinglePassShaderFile,
        searchDirectories: [URL]? = nil,
        thermalState: IosThermalState = .nominal
    ) throws -> URL {
        guard isAllowed(thermalState: thermalState) else {
            throw MarcoError.unsupported("设备发热达到 \(thermalState.labelZh)，已自动暂停 Anime4K 超分着色器")
        }
        guard expectedShaderSha256[fileName] != nil else {
            throw MarcoError.invalidFormat("未知的 Anime4K 着色器文件：\(fileName)")
        }
        let dirs = searchDirectories ?? candidateShaderDirectories()
        var foundTampered = false
        for dir in dirs {
            let candidate = dir.appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: candidate.path),
                  let data = try? Data(contentsOf: candidate)
            else { continue }
            if verifyShaderIntegrity(fileName: fileName, data: data) {
                return candidate
            }
            foundTampered = true
        }
        if foundTampered {
            throw MarcoError.invalidFormat("Anime4K 着色器 SHA-256 完整性校验失败：\(fileName)")
        }
        throw MarcoError.storageError("未找到内置 Anime4K 着色器资源：\(fileName)")
    }

    /// Returns the verified single-pass shader path for iOS `libmpv` `glsl-shaders`, or `nil`
    /// if thermally throttled or unavailable.
    public static func resolveIosLightweightShaderChain(
        searchDirectories: [URL]? = nil,
        thermalState: IosThermalState = .nominal
    ) -> String? {
        guard let url = try? resolveVerifiedShaderPath(
            fileName: iosSinglePassShaderFile,
            searchDirectories: searchDirectories,
            thermalState: thermalState
        ) else {
            return nil
        }
        return url.path
    }
}

// MARK: - AVPlayer vs libmpv Static Precheck & Engine Selector

public struct IosAvPlayerPrecheckResult: Equatable, Sendable {
    public let supported: Bool
    public let reason: String?
    public let detectedExtension: String?

    public init(supported: Bool, reason: String? = nil, detectedExtension: String? = nil) {
        self.supported = supported
        self.reason = reason
        self.detectedExtension = detectedExtension
    }
}

public struct IosPlaybackEngineDecision: Equatable, Sendable {
    public let engine: IosPlaybackEngineMode
    public let reason: String
    public let fellBackFromPreferred: Bool

    public init(engine: IosPlaybackEngineMode, reason: String, fellBackFromPreferred: Bool = false) {
        self.engine = engine
        self.reason = reason
        self.fellBackFromPreferred = fellBackFromPreferred
    }
}

/// Deterministic playback kernel router deciding between Apple native `AVPlayer` (low-power
/// VideoToolbox, native Dolby Vision, PiP, AirPlay 2) and `libmpv` (MKV/FLV/TS/RTSP/ASS/PGS).
public enum IosPlaybackEngineSelector {
    public static let incompatibleSchemes: Set<String> = [
        "rtsp", "rtsps", "rtmp", "rtmps", "rtp", "udp", "mms", "mmsh", "mmst", "igmp",
    ]

    public static let incompatibleContainers: Set<String> = [
        ".mkv", ".flv", ".avi", ".wmv", ".rmvb", ".rm", ".webm", ".vob",
        ".ogv", ".divx", ".asf", ".3gp", ".smil", ".ts", ".m2ts", ".mts",
        ".mpeg", ".mpg", ".mxf", ".iso",
    ]

    public static let incompatibleSubtitles: Set<String> = [
        ".ass", ".ssa", ".sup", ".pgs", ".idx", ".sub",
    ]

    public static func precheckAvPlayer(
        url rawUrl: String,
        episodeName: String = "",
        subtitleUrl: String = ""
    ) -> IosAvPlayerPrecheckResult {
        let trimmedUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = URL(string: trimmedUrl), let scheme = parsed.scheme?.lowercased() {
            if incompatibleSchemes.contains(scheme) {
                return IosAvPlayerPrecheckResult(
                    supported: false,
                    reason: "AVPlayer 不支持 \(scheme.uppercased()) 流媒体协议，切换至 libmpv",
                    detectedExtension: scheme
                )
            }
            let pathLower = parsed.path.lowercased()
            for ext in incompatibleContainers where pathLower.hasSuffix(ext) {
                return IosAvPlayerPrecheckResult(
                    supported: false,
                    reason: "AVPlayer 不支持 \(ext.uppercased()) 容器格式，切换至 libmpv",
                    detectedExtension: ext
                )
            }
        }

        let epLower = episodeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for ext in incompatibleContainers where epLower.hasSuffix(ext) {
            return IosAvPlayerPrecheckResult(
                supported: false,
                reason: "分集文件为 \(ext.uppercased()) 容器格式，切换至 libmpv",
                detectedExtension: ext
            )
        }

        let subLower = subtitleUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !subLower.isEmpty {
            let cleanSubPath = URL(string: subLower)?.path.lowercased() ?? subLower
            for ext in incompatibleSubtitles where cleanSubPath.hasSuffix(ext) {
                return IosAvPlayerPrecheckResult(
                    supported: false,
                    reason: "外挂 \(ext.uppercased()) 特效/图形字幕需要 libmpv 渲染",
                    detectedExtension: ext
                )
            }
        }

        return IosAvPlayerPrecheckResult(supported: true)
    }

    public static func selectEngine(
        preferredMode: IosPlaybackEngineMode,
        url: String,
        episodeName: String = "",
        lineName: String = "",
        videoTitle: String = "",
        videoRemarks: String = "",
        subtitleUrl: String = "",
        isLive: Bool = false,
        mpvAvailable: Bool = MarcoBuildCapabilities.hasMpv
    ) -> IosPlaybackEngineDecision {
        let precheck = precheckAvPlayer(url: url, episodeName: episodeName, subtitleUrl: subtitleUrl)

        if preferredMode == .mpv {
            if mpvAvailable {
                return IosPlaybackEngineDecision(engine: .mpv, reason: "用户首选用 libmpv 全能内核")
            }
            return IosPlaybackEngineDecision(
                engine: .avplayer,
                reason: "当前轻量构建未链接 libmpv，回退至 Apple AVPlayer",
                fellBackFromPreferred: true
            )
        }

        if !precheck.supported {
            if mpvAvailable {
                return IosPlaybackEngineDecision(
                    engine: .mpv,
                    reason: precheck.reason ?? "AVPlayer 不支持当前格式，自动回退至 libmpv",
                    fellBackFromPreferred: true
                )
            }
            return IosPlaybackEngineDecision(
                engine: .avplayer,
                reason: "检测到 \(precheck.detectedExtension ?? "非原生容器") 但未链接 libmpv，继续尝试 AVPlayer"
            )
        }

        if EpisodeScraperService.isLikelyDolbyVision(
            url: url,
            episodeName: episodeName,
            lineName: lineName,
            videoTitle: videoTitle,
            videoRemarks: videoRemarks
        ) {
            return IosPlaybackEngineDecision(
                engine: .avplayer,
                reason: "杜比视界兼容封装优先使用 Apple AVPlayer 硬件渲染"
            )
        }

        return IosPlaybackEngineDecision(
            engine: .avplayer,
            reason: isLive ? "直播流优先使用低功耗 Apple AVPlayer" : "原生封装优先使用低功耗 Apple AVPlayer"
        )
    }
}

// MARK: - Hardware & Stream Adaptive Playback AutoTuner

/// Pure-Swift snapshot of current device hardware, display EDR capability, thermal pressure,
/// and power mode used by `AdaptivePlaybackAutoTuner`.
public struct DeviceHardwareProfile: Equatable, Sendable {
    /// Device RAM tier classifying Apple mobile hardware into 4GB, 6GB, and 8GB+ profiles.
    public enum RamClass: String, CaseIterable, Equatable, Hashable, Sendable {
        case compact4Gb
        case standard6Gb
        case pro8GbPlus
    }

    /// ~5.2 GiB threshold separating 4 GB devices from 6 GB devices.
    public static let standard6GbBytesThreshold: UInt64 = 5_583_457_485

    /// ~7.2 GiB threshold separating 6 GB devices from 8 GB+ Pro / iPad Pro devices.
    public static let pro8GbBytesThreshold: UInt64 = 7_730_941_132

    public let physicalMemoryBytes: UInt64
    public let maxPotentialEdrHeadroom: Double
    public let thermalState: IosThermalState
    public let isLowPowerModeEnabled: Bool
    public let processorCount: Int
    public let iosMajorVersion: Int

    public init(
        physicalMemoryBytes: UInt64,
        maxPotentialEdrHeadroom: Double = 1.0,
        thermalState: IosThermalState = .nominal,
        isLowPowerModeEnabled: Bool = false,
        processorCount: Int = 6,
        iosMajorVersion: Int = 17
    ) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.maxPotentialEdrHeadroom = maxPotentialEdrHeadroom
        self.thermalState = thermalState
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.processorCount = processorCount
        self.iosMajorVersion = iosMajorVersion
    }

    public var ramClass: RamClass {
        if physicalMemoryBytes < Self.standard6GbBytesThreshold {
            return .compact4Gb
        }
        if physicalMemoryBytes < Self.pro8GbBytesThreshold {
            return .standard6Gb
        }
        return .pro8GbPlus
    }

    public var supportsHighEdr: Bool {
        maxPotentialEdrHeadroom >= 1.8
    }

    public static func current(maxPotentialEdrHeadroom: Double = 1.0) -> DeviceHardwareProfile {
        let info = ProcessInfo.processInfo
        let sanitizedEdr = maxPotentialEdrHeadroom.isFinite ? max(1.0, maxPotentialEdrHeadroom) : 1.0
        return DeviceHardwareProfile(
            physicalMemoryBytes: info.physicalMemory,
            maxPotentialEdrHeadroom: sanitizedEdr,
            thermalState: IosThermalState.from(info.thermalState),
            isLowPowerModeEnabled: info.isLowPowerModeEnabled,
            processorCount: max(1, info.processorCount),
            iosMajorVersion: info.operatingSystemVersion.majorVersion
        )
    }
}

/// Stream container, protocol, netdisk source, subtitle, and HDR feature profile extracted
/// purely from playback metadata without performing network I/O.
public struct StreamFeatureProfile: Equatable, Sendable {
    public let url: String
    public let episodeName: String
    public let lineName: String
    public let videoTitle: String
    public let videoRemarks: String
    public let subtitleUrl: String
    public let subtitleUrls: [String]
    public let isLive: Bool
    public let allowInvalidCert: Bool
    public let containerHint: String
    public let audioCodecHint: String

    public init(
        url: String,
        episodeName: String = "",
        lineName: String = "",
        videoTitle: String = "",
        videoRemarks: String = "",
        subtitleUrl: String = "",
        subtitleUrls: [String] = [],
        isLive: Bool = false,
        allowInvalidCert: Bool = false,
        containerHint: String = "",
        audioCodecHint: String = ""
    ) {
        self.url = url
        self.episodeName = episodeName
        self.lineName = lineName
        self.videoTitle = videoTitle
        self.videoRemarks = videoRemarks
        self.subtitleUrl = subtitleUrl
        self.subtitleUrls = subtitleUrls
        self.isLive = isLive
        self.allowInvalidCert = allowInvalidCert
        self.containerHint = containerHint
        self.audioCodecHint = audioCodecHint
    }

    private static let customNetdiskSchemes: Set<String> = [
        "mmquark", "mm115", "mmcloud", "mmwogg", "mmcloudlib",
    ]

    private static let netdiskUrlMarkers: [String] = [
        "115.com", "115cdn.com", "anxia.com", "cdnfhnfile",
        "quark.cn", "quark.sm.cn",
        "drive.uc.cn", "fast.uc.cn", ".uc.cn/",
        "alipan.com", "aliyundrive.com", "aliyundrive.net", "aliyunpds.com",
        "pan.xunlei.com", "xunlei.com", "sandai.net",
        "pan.baidu.com", "baidupcs.com",
        "cloud.189.cn", ".189.cn", "ctyunxs.cn",
        "yun.139.com", "caiyun.139.com", "mcloud.139.com", ".139.com",
        "123pan.com", "123pan.cn", "123684.com", "123865.com", "123912.com",
        "mypikpak.com", "pikpak.com", "pikpakdrive.com",
        "guangya",
    ]

    private static let netdiskTextMarkers: [String] = [
        "夸克", "夸父", "优汐", "阿里云盘", "阿里盘", "阿狸", "迅雷",
        "百度网盘", "百度云", "嘟嘟", "光鸭", "天翼", "移动云盘", "和彩云",
        "123云盘", "123盘", "网盘", "云盘",
        "115网盘", "115云盘", "115盘", "115原画", "115原盘", "115直连", "115分享",
    ]

    private static let netdiskLineMarkers: [String] = [
        "阿里", "百度",
    ]

    private static let highBitrateSubstrings: [String] = [
        "原盘", "原画", "蓝光原盘", "杜比", "高码", "超高清",
        "remux", "bdmv", "bluray", "blu-ray", "bdrip",
        "hdr10", "truehd", "atmos", "dts-hd", "dtshd", "dolby",
    ]

    private static let remuxContainerExtensions: [String] = [
        ".mkv", ".m2ts", ".mts", ".iso",
    ]

    private static let appleNativeExtensions: [String] = [
        ".m3u8", ".mp4", ".mov", ".m4v",
    ]

    private static let netdiskAsciiTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:quark|xunlei|baidu|guangya|tianyi|yidong|pan123|123pan|pikpak|alipan|aliyundrive|aliyunpds)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let netdiskLineShortTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:115|uc|ali)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let netdisk115MetaRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9第集话期#])115(?![a-z0-9集话期章])"#,
        options: [.caseInsensitive]
    )

    private static let highBitrateTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:4k|2160p|uhd|hdr|dovi|dvhe|dvh1|dv|10bit|flac|60fps)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let remuxKeywordRegex = try! NSRegularExpression(
        pattern: #"(?:原盘|(?<![a-z0-9])(?:remux|bdmv|bluray|blu-ray)(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )

    private static let remuxExtensionRegex = try! NSRegularExpression(
        pattern: #"\.(?:mkv|m2ts|mts|iso)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let liveLegacyExtensionRegex = try! NSRegularExpression(
        pattern: #"\.(?:flv|ts)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let styledSubtitleExtensionRegex = try! NSRegularExpression(
        pattern: #"\.(?:ass|ssa|sup|pgs|idx|sub)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let styledSubtitleKeywordRegex = try! NSRegularExpression(
        pattern: #"(?:特效字幕|图形字幕|vobsub|(?<![a-z0-9])(?:ass|ssa|pgs|sup)(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )

    private static let dolbyVisionTokenRegex = try! NSRegularExpression(
        pattern: #"(?:杜比视界|dolby[\s._\-]*vision|(?<![a-z0-9])(?:dovi|dvhe|dvh1|dv)(?![a-z0-9]))"#,
        options: [.caseInsensitive]
    )

    private static let appleNativeExtensionRegex = try! NSRegularExpression(
        pattern: #"\.(?:m3u8|mp4|mov|m4v)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let dashManifestExtensionRegex = try! NSRegularExpression(
        pattern: #"\.mpd(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private var trimmedUrl: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var lowerUrl: String {
        trimmedUrl.lowercased()
    }

    private var decodedLowerUrl: String {
        (trimmedUrl.removingPercentEncoding ?? trimmedUrl).lowercased()
    }

    private var parsedUrl: URL? {
        if let direct = URL(string: trimmedUrl) {
            return direct
        }
        if let encoded = trimmedUrl.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
            return URL(string: encoded)
        }
        return nil
    }

    private var urlSchemeLower: String? {
        if let scheme = parsedUrl?.scheme?.lowercased(), !scheme.isEmpty {
            return scheme
        }
        if let range = lowerUrl.range(of: "://") {
            let prefix = String(lowerUrl[..<range.lowerBound])
            if !prefix.isEmpty, prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) {
                return prefix
            }
        }
        return nil
    }

    private var urlPathLower: String {
        if let parsed = parsedUrl {
            return parsed.path.lowercased()
        }
        let withoutFragment = lowerUrl.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? lowerUrl
        let withoutQuery = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? withoutFragment
        if let schemeRange = withoutQuery.range(of: "://") {
            let afterScheme = withoutQuery[schemeRange.upperBound...]
            if let slash = afterScheme.firstIndex(of: "/") {
                return String(afterScheme[slash...])
            }
            return ""
        }
        return withoutQuery
    }

    private var urlPathAndQueryLower: String {
        let dec = decodedLowerUrl
        if let schemeRange = dec.range(of: "://") {
            let afterScheme = dec[schemeRange.upperBound...]
            if let splitIndex = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
                return String(afterScheme[splitIndex...])
            }
            return ""
        }
        return dec
    }

    fileprivate var hasCustomNetdiskScheme: Bool {
        guard let scheme = urlSchemeLower else { return false }
        return Self.customNetdiskSchemes.contains(scheme)
    }

    /// True when URL or metadata indicates a netdisk / cloud drive source (115, Quark, UC, Ali,
    /// Xunlei, Baidu, Guangya, Tianyi, Yidong, 123Pan, PikPak).
    public var isNetdiskSource: Bool {
        if hasCustomNetdiskScheme { return true }
        let decUrl = decodedLowerUrl
        if Self.netdiskUrlMarkers.contains(where: { decUrl.contains($0) }) {
            return true
        }
        let lineLower = lineName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Self.netdiskLineMarkers.contains(where: { lineLower.contains($0) }) {
            return true
        }
        if Self.matches(Self.netdiskLineShortTokenRegex, in: lineLower) {
            return true
        }
        let metaText = "\(lineName) \(episodeName) \(videoTitle) \(videoRemarks)"
        if Self.matches(Self.netdisk115MetaRegex, in: metaText) {
            return true
        }
        let combinedMeta = "\(metaText) \(decUrl)".lowercased()
        if Self.netdiskTextMarkers.contains(where: { combinedMeta.contains($0) }) {
            return true
        }
        return Self.matches(Self.netdiskAsciiTokenRegex, in: combinedMeta)
    }

    private var hasHighBitrateIndicator: Bool {
        if isRemuxOrHighBitrateContainer { return true }
        let combined = "\(lineName) \(episodeName) \(videoTitle) \(videoRemarks) \(urlPathAndQueryLower)".lowercased()
        if Self.highBitrateSubstrings.contains(where: { combined.contains($0) }) {
            return true
        }
        return Self.matches(Self.highBitrateTokenRegex, in: combined)
    }

    /// True when the stream originates from a custom netdisk scheme (`mmquark://`, `mm115://`,
    /// `mmcloud://`, `mmwogg://`) or a netdisk/cloud source paired with high-bitrate / 4K /
    /// original-disc / HDR / Dolby indicators.
    public var isNetdiskHighBitrateSource: Bool {
        if hasCustomNetdiskScheme { return true }
        return isNetdiskSource && hasHighBitrateIndicator
    }

    /// True when URL, episode, line, or remarks indicate `.mkv`, `.m2ts`, `.mts`, `.iso`,
    /// `remux`, `bdmv`, `bluray`, or original disc packaging.
    public var isRemuxOrHighBitrateContainer: Bool {
        let pathLower = urlPathLower
        let pathAndQuery = urlPathAndQueryLower
        let epLower = episodeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for ext in Self.remuxContainerExtensions {
            if pathLower.hasSuffix(ext) || epLower.hasSuffix(ext) {
                return true
            }
        }
        if Self.matches(Self.remuxExtensionRegex, in: pathAndQuery)
            || Self.matches(Self.remuxExtensionRegex, in: epLower)
        {
            return true
        }
        let combined = "\(pathAndQuery) \(episodeName) \(lineName) \(videoRemarks)"
        return Self.matches(Self.remuxKeywordRegex, in: combined)
    }

    /// True when URL or episode indicates legacy live transport or container formats
    /// (`.flv`, `.ts`, `rtmp://`, `rtsp://`, `mms://`, `udp://`, etc.).
    public var isLiveLegacyContainer: Bool {
        if let scheme = urlSchemeLower, IosPlaybackEngineSelector.incompatibleSchemes.contains(scheme) {
            return true
        }
        let pathLower = urlPathLower
        let pathAndQuery = urlPathAndQueryLower
        let epLower = episodeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pathLower.hasSuffix(".flv") || pathLower.hasSuffix(".ts")
            || epLower.hasSuffix(".flv") || epLower.hasSuffix(".ts")
        {
            return true
        }
        return Self.matches(Self.liveLegacyExtensionRegex, in: pathAndQuery)
            || Self.matches(Self.liveLegacyExtensionRegex, in: epLower)
    }

    /// True when an external subtitle uses `.ass`/`.ssa`/`.sup`/`.pgs`/`.idx`/`.sub` or
    /// episode/remarks explicitly indicate embedded ASS/PGS styled or bitmap subtitles.
    public var hasStyledOrBitmapSubtitle: Bool {
        let candidates = [subtitleUrl] + subtitleUrls
        for rawSub in candidates {
            let subTrimmed = rawSub.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subTrimmed.isEmpty else { continue }
            let subLower = subTrimmed.lowercased()
            let subDecoded = (subTrimmed.removingPercentEncoding ?? subTrimmed).lowercased()
            let subPath = URL(string: subLower)?.path.lowercased() ?? subLower
            for ext in IosPlaybackEngineSelector.incompatibleSubtitles where subPath.hasSuffix(ext) {
                return true
            }
            if Self.matches(Self.styledSubtitleExtensionRegex, in: subDecoded) {
                return true
            }
        }
        let subtitleMeta = "\(episodeName) \(videoRemarks)"
        return Self.matches(Self.styledSubtitleKeywordRegex, in: subtitleMeta)
    }

    /// True when URL or metadata cleanly identifies Dolby Vision (`dvh1`, `dvhe`, `DoVi`,
    /// `Dolby Vision`, `杜比视界`, or token-bounded `DV`).
    public var isLikelyDolbyVision: Bool {
        if EpisodeScraperService.isLikelyDolbyVision(
            url: url,
            episodeName: episodeName,
            lineName: lineName,
            videoTitle: videoTitle,
            videoRemarks: videoRemarks
        ) {
            return true
        }
        let combined = "\(episodeName) \(lineName) \(videoTitle) \(videoRemarks) \(urlPathAndQueryLower)"
        return Self.matches(Self.dolbyVisionTokenRegex, in: combined)
    }

    fileprivate var isDashManifest: Bool {
        urlPathLower.hasSuffix(".mpd") || Self.matches(Self.dashManifestExtensionRegex, in: urlPathAndQueryLower)
    }

    /// True when the stream uses an Apple-native container (`.m3u8`, `.mp4`, `.mov`, `.m4v`)
    /// over a standard HTTP(S)/file URL (including netdisk HTTP(S) proxy URLs) without
    /// incompatible containers, legacy schemes, styled/bitmap subtitles, or remux packaging.
    public var isAppleNativeFriendly: Bool {
        if hasCustomNetdiskScheme
            || isRemuxOrHighBitrateContainer
            || isLiveLegacyContainer
            || hasStyledOrBitmapSubtitle
            || isDashManifest
        {
            return false
        }
        let cleanContainer = containerHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanContainer.isEmpty {
            let mpvOnlyHints: Set<String> = [
                "mkv", "webm", "avi", "flv", "ts", "m2ts", "mts", "iso",
                "rmvb", "rm", "wmv", "vob", "asf", "divx", "mpd", "ogv", "mpeg", "mpg", "mxf",
            ]
            if mpvOnlyHints.contains(cleanContainer) {
                return false
            }
        }
        let precheck = IosPlaybackEngineSelector.precheckAvPlayer(
            url: url,
            episodeName: episodeName,
            subtitleUrl: subtitleUrl
        )
        guard precheck.supported else { return false }

        if let scheme = urlSchemeLower,
           scheme != "http" && scheme != "https" && scheme != "file"
        {
            return false
        }

        if cleanContainer == "mp4" || cleanContainer == "m4v" || cleanContainer == "mov"
            || cleanContainer == "m3u8" || cleanContainer == "hls"
        {
            return true
        }

        let pathLower = urlPathLower
        let pathAndQuery = urlPathAndQueryLower
        let epLower = episodeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for ext in Self.appleNativeExtensions {
            if pathLower.hasSuffix(ext) || epLower.hasSuffix(ext) {
                return true
            }
        }
        return Self.matches(Self.appleNativeExtensionRegex, in: pathAndQuery)
            || Self.matches(Self.appleNativeExtensionRegex, in: epLower)
    }
}

/// Complete, immutable playback strategy output from `AdaptivePlaybackAutoTuner`.
public struct AdaptivePlaybackPlan: Equatable, Hashable, Sendable {
    public let engine: IosPlaybackEngineMode
    public let decoderTier: IosDecoderTier
    public let isAutoSelected: Bool
    public let avPreferredForwardBufferSeconds: Double
    public let avPlayerStartupForwardBufferSeconds: Double
    public let mpvCacheMaxMiB: Int
    public let mpvCacheBackMiB: Int
    public let mpvHwdec: String
    public let mpvHwdecImageFormat: String
    public let effectiveToneMapping: IosHdrToneMappingMode
    public let thermalDowngradeActive: Bool
    public let strategyBadge: String
    public let reason: String
    public let mpvProperties: [String: String]

    public init(
        engine: IosPlaybackEngineMode,
        decoderTier: IosDecoderTier? = nil,
        isAutoSelected: Bool,
        avPreferredForwardBufferSeconds: Double,
        avPlayerStartupForwardBufferSeconds: Double = 2.0,
        mpvCacheMaxMiB: Int,
        mpvCacheBackMiB: Int,
        mpvHwdec: String = "videotoolbox",
        mpvHwdecImageFormat: String = "auto",
        effectiveToneMapping: IosHdrToneMappingMode,
        thermalDowngradeActive: Bool,
        strategyBadge: String,
        reason: String,
        mpvProperties: [String: String]
    ) {
        self.engine = engine
        if let explicitTier = decoderTier {
            self.decoderTier = explicitTier
        } else if engine == .mpv {
            self.decoderTier = (mpvHwdec.lowercased() == "no") ? .mpvMultiCoreSoftware : .mpvMetalHardware
        } else {
            self.decoderTier = .avPlayerHardware
        }
        self.isAutoSelected = isAutoSelected
        self.avPreferredForwardBufferSeconds = avPreferredForwardBufferSeconds
        self.avPlayerStartupForwardBufferSeconds = avPlayerStartupForwardBufferSeconds
        self.mpvCacheMaxMiB = mpvCacheMaxMiB
        self.mpvCacheBackMiB = mpvCacheBackMiB
        self.mpvHwdec = mpvHwdec
        self.mpvHwdecImageFormat = mpvHwdecImageFormat
        self.effectiveToneMapping = effectiveToneMapping
        self.thermalDowngradeActive = thermalDowngradeActive
        self.strategyBadge = strategyBadge
        self.reason = reason
        self.mpvProperties = mpvProperties
    }
}

/// Deterministic hardware- and stream-aware playback auto-tuner selecting engine kernel,
/// RAM-tiered buffering, HDR tone mapping, thermal backoff, and libmpv properties.
public enum AdaptivePlaybackAutoTuner {
    public static func buildPlan(
        preferredMode: IosPlaybackEngineMode,
        stream: StreamFeatureProfile,
        hardware: DeviceHardwareProfile,
        preferredToneMapping: IosHdrToneMappingMode = .auto,
        vocalLoudness: VocalLoudnessPreset = .off,
        mpvAvailable: Bool = true
    ) -> AdaptivePlaybackPlan {
        let thermalDowngradeActive = hardware.thermalState.isThrottled || hardware.isLowPowerModeEnabled
        let ramClass = hardware.ramClass

        // 1. RAM-tiered & thermal-aware libmpv demuxer cache sizing
        let mpvCacheMaxMiB: Int
        if stream.isLive {
            if thermalDowngradeActive {
                mpvCacheMaxMiB = 16
            } else {
                switch ramClass {
                case .compact4Gb:
                    mpvCacheMaxMiB = 16
                case .standard6Gb:
                    mpvCacheMaxMiB = 20
                case .pro8GbPlus:
                    mpvCacheMaxMiB = 24
                }
            }
        } else {
            let baseVodMiB: Int
            switch ramClass {
            case .compact4Gb:
                baseVodMiB = 64
            case .standard6Gb:
                baseVodMiB = 160
            case .pro8GbPlus:
                baseVodMiB = 320
            }
            if thermalDowngradeActive {
                mpvCacheMaxMiB = min(baseVodMiB, 64)
            } else {
                mpvCacheMaxMiB = baseVodMiB
            }
        }
        let mpvCacheBackMiB = max(4, mpvCacheMaxMiB / 4)

        // 2. AVPlayer startup & steady-state preferred forward buffer durations
        let avPlayerStartupForwardBufferSeconds: Double = 2.0
        let avPreferredForwardBufferSeconds: Double
        if stream.isLive {
            avPreferredForwardBufferSeconds = thermalDowngradeActive ? 2.0 : 3.0
        } else {
            let baseVodSeconds: Double
            switch ramClass {
            case .compact4Gb:
                baseVodSeconds = 18.0
            case .standard6Gb:
                baseVodSeconds = 30.0
            case .pro8GbPlus:
                baseVodSeconds = 45.0
            }
            avPreferredForwardBufferSeconds = thermalDowngradeActive ? (baseVodSeconds * 0.5) : baseVodSeconds
        }

        // 3. Dynamic HDR tone-mapping selection
        let effectiveToneMapping: IosHdrToneMappingMode
        if preferredToneMapping == .auto {
            if thermalDowngradeActive {
                effectiveToneMapping = .hable
            } else if hardware.supportsHighEdr {
                effectiveToneMapping = .bt2390
            } else {
                effectiveToneMapping = .bt2446a
            }
        } else {
            effectiveToneMapping = preferredToneMapping
        }

        // 4. Engine selection (preferred MPV vs default automatic smart routing)
        let precheck = IosPlaybackEngineSelector.precheckAvPlayer(
            url: stream.url,
            episodeName: stream.episodeName,
            subtitleUrl: stream.subtitleUrl
        )

        let selectedEngine: IosPlaybackEngineMode
        let isAutoSelected: Bool
        var reason: String

        if preferredMode == .mpv {
            if mpvAvailable {
                selectedEngine = .mpv
                isAutoSelected = false
                reason = stream.isLive
                    ? "用户首选用 libmpv 播放直播流（\(mpvCacheMaxMiB)MiB 缓冲）"
                    : "用户首选用 libmpv 全能内核（\(mpvCacheMaxMiB)MiB 缓冲）"
            } else {
                selectedEngine = .avplayer
                isAutoSelected = true
                reason = "当前构建未链接 libmpv，自动回退至 Apple AVPlayer"
            }
        } else {
            isAutoSelected = true
            let mpvTriggerReason = resolveAutomaticMpvTriggerReason(
                stream: stream,
                precheck: precheck,
                mpvCacheMaxMiB: mpvCacheMaxMiB
            )
            if let triggerReason = mpvTriggerReason {
                if mpvAvailable {
                    selectedEngine = .mpv
                    reason = triggerReason
                } else {
                    selectedEngine = .avplayer
                    reason = "\(triggerReason)（当前构建未链接 libmpv，继续尝试 AVPlayer）"
                }
            } else {
                selectedEngine = .avplayer
                if stream.isLikelyDolbyVision {
                    reason = "杜比视界兼容封装优先使用 Apple AVPlayer 原生硬解与 EDR 渲染"
                } else if stream.isLive {
                    reason = "直播流优先使用低功耗 Apple AVPlayer"
                } else if stream.isAppleNativeFriendly {
                    reason = "Apple 原生兼容封装优先使用低功耗 AVPlayer 硬解"
                } else {
                    reason = "默认使用低功耗 Apple AVPlayer 硬解"
                }
            }
        }

        if thermalDowngradeActive {
            reason += "；已启用温控/低电量降载保护"
        }

        // 5. Crisp HUD strategy badge
        let strategyBadge: String
        if thermalDowngradeActive {
            strategyBadge = "智能·温控降载"
        } else if selectedEngine == .avplayer {
            strategyBadge = stream.isLive ? "智能·直播AV" : "智能·AV硬解"
        } else {
            strategyBadge = stream.isLive ? "智能·直播MPV" : "智能·MPV \(mpvCacheMaxMiB)M"
        }

        // 6. Complete tuned libmpv properties
        let mpvHwdec = "videotoolbox"
        let mpvHwdecImageFormat = "auto"
        let maxBytes = mpvCacheMaxMiB * 1024 * 1024
        let maxBackBytes = mpvCacheBackMiB * 1024 * 1024

        var mpvProperties: [String: String] = [
            "cache": "yes",
            "cache-on-disk": "no",
            "hwdec": mpvHwdec,
            "hwdec-image-format": mpvHwdecImageFormat,
            "demuxer-max-bytes": "\(maxBytes)",
            "demuxer-max-back-bytes": "\(maxBackBytes)",
            "demuxer-readahead-secs": stream.isLive ? "5" : "20",
            "vd-lavc-threads": "0",
            "vd-lavc-dr": "yes",
            "framedrop": "vo",
            "hr-seek": "yes",
            "sub-ass-override": "strip",
            "sub-font-provider": "none",
            "embeddedfonts": "no",
            "tone-mapping": effectiveToneMapping.mpvToneMapping,
            "hdr-compute-peak": "no",
            "gamut-mapping-mode": "perceptual",
            "dither-depth": thermalDowngradeActive ? "no" : "auto",
            "target-colorspace-hint": "no",
        ]
        mpvProperties["demuxer-lavf-o"] = IosMpvProfile.defaultDemuxerLavfOptions
        mpvProperties["cache-pause-initial"] = "no"
        mpvProperties["cache-pause-wait"] = "1"
        mpvProperties["network-timeout"] = "15"
        mpvProperties["tls-verify"] = "no"
        if thermalDowngradeActive {
            mpvProperties["video-sync"] = "audio"
        }
        for (key, value) in IosMpvProfile.buildVocalLoudnessProperties(vocalLoudness) {
            mpvProperties[key] = value
        }

        return AdaptivePlaybackPlan(
            engine: selectedEngine,
            decoderTier: selectedEngine == .mpv ? .mpvMetalHardware : .avPlayerHardware,
            isAutoSelected: isAutoSelected,
            avPreferredForwardBufferSeconds: avPreferredForwardBufferSeconds,
            avPlayerStartupForwardBufferSeconds: avPlayerStartupForwardBufferSeconds,
            mpvCacheMaxMiB: mpvCacheMaxMiB,
            mpvCacheBackMiB: mpvCacheBackMiB,
            mpvHwdec: mpvHwdec,
            mpvHwdecImageFormat: mpvHwdecImageFormat,
            effectiveToneMapping: effectiveToneMapping,
            thermalDowngradeActive: thermalDowngradeActive,
            strategyBadge: strategyBadge,
            reason: reason,
            mpvProperties: mpvProperties
        )
    }

    private static func resolveAutomaticMpvTriggerReason(
        stream: StreamFeatureProfile,
        precheck: IosAvPlayerPrecheckResult,
        mpvCacheMaxMiB: Int
    ) -> String? {
        if stream.isLiveLegacyContainer {
            return "检测到 FLV/TS 或 RTMP/RTSP/MMS/UDP 传统流媒体，自动切换至 libmpv"
        }
        if stream.hasStyledOrBitmapSubtitle {
            return "检测到 ASS/PGS 特效或图形字幕，自动切换至 libmpv 渲染"
        }
        if stream.isRemuxOrHighBitrateContainer {
            return "检测到 MKV/原盘/Remux 高码封装，自动切换至 libmpv（\(mpvCacheMaxMiB)MiB 缓存）"
        }
        if let containerReason = StreamQualityAutoRouter.matchesMpvOnlyContainer(stream: stream) {
            return containerReason
        }
        if StreamQualityAutoRouter.matchesMpvOnlyDolbyVision(stream: stream) {
            return "检测到杜比视界 Profile 7 或非原生容器封装，自动切换至 libmpv 动态色调映射"
        }
        if let audioReason = StreamQualityAutoRouter.matchesMpvOnlyAudio(stream: stream) {
            return audioReason
        }
        if stream.hasCustomNetdiskScheme {
            return "检测到自定义网盘协议流，自动切换至 libmpv（\(mpvCacheMaxMiB)MiB 缓存）"
        }
        if stream.isDashManifest {
            return "AVPlayer 不支持 MPEG-DASH (.mpd) 流，自动切换至 libmpv"
        }
        if !precheck.supported {
            return precheck.reason ?? "AVPlayer 不支持当前格式，自动切换至 libmpv"
        }
        return nil
    }
}

// MARK: - V5 4-Tier Adaptive Engine (First-Packet Prober, Auto-Router & Silent Fallback Escalator)

/// Container / payload signature detected from the first bytes of a media stream.
public enum FirstPacketMagicKind: String, Equatable, Hashable, Sendable {
    case unknown
    case ebmlMkvWebm
    case flv
    case rawMpegTs
    case disguisedImageTs
    case m3u8Playlist
    case m3u8WithDisguisedSegments
    case mp4Mov
    case legacySoftwareContainer
}

/// Result of inspecting the leading bytes (or 200ms bounded Range probe) of a media URL.
public struct StreamFirstPacketProbeResult: Equatable, Hashable, Sendable {
    public let magicKind: FirstPacketMagicKind
    public let detectedDisguisedImageHeader: Bool
    public let disguisedTsOffset: Int
    public let m3u8HasDisguisedSegments: Bool
    public let probeElapsedMs: Int
    public let contentType: String

    private static let disguisedImageSegmentExtensions: [String] = [
        ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".webp", ".ico",
    ]

    private static let sharedProbeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 3.0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    private final class ProbeInsecureDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust
            {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }
    }

    private static let insecureProbeDelegate = ProbeInsecureDelegate()
    private static let insecureProbeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 3.0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: insecureProbeDelegate, delegateQueue: nil)
    }()

    public init(
        magicKind: FirstPacketMagicKind = .unknown,
        detectedDisguisedImageHeader: Bool = false,
        disguisedTsOffset: Int = 0,
        m3u8HasDisguisedSegments: Bool = false,
        probeElapsedMs: Int = 0,
        contentType: String = ""
    ) {
        self.magicKind = magicKind
        self.detectedDisguisedImageHeader = detectedDisguisedImageHeader
        self.disguisedTsOffset = disguisedTsOffset
        self.m3u8HasDisguisedSegments = m3u8HasDisguisedSegments
        self.probeElapsedMs = probeElapsedMs
        self.contentType = contentType
    }

    /// Pure offline byte-signature analyzer classifying EBML (MKV/WebM), FLV, legacy software
    /// containers (AVI/RMVB/ASF/MPEG-PS), MP4/MOV, raw MPEG-TS, disguised PNG/JPG/GIF/BMP TS,
    /// and `#EXTM3U` playlists containing image-disguised segment URIs.
    public static func inspect(
        bytes: Data,
        contentType: String = "",
        urlString: String = ""
    ) -> StreamFirstPacketProbeResult {
        let cleanCt = contentType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bytes.isEmpty else {
            return StreamFirstPacketProbeResult(contentType: cleanCt)
        }

        let head = [UInt8](bytes.prefix(32))

        // 1. HLS #EXTM3U manifest (allow UTF-8 BOM + leading ASCII whitespace)
        if startsWithExtM3u(head) {
            let text = String(decoding: bytes, as: UTF8.self)
            let hasDisguisedSegs = playlistHasDisguisedImageSegments(text)
            return StreamFirstPacketProbeResult(
                magicKind: hasDisguisedSegs ? .m3u8WithDisguisedSegments : .m3u8Playlist,
                detectedDisguisedImageHeader: false,
                disguisedTsOffset: 0,
                m3u8HasDisguisedSegments: hasDisguisedSegs,
                probeElapsedMs: 0,
                contentType: cleanCt
            )
        }

        // 2. EBML (MKV / WebM): 1A 45 DF A3
        if head.count >= 4
            && head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3
        {
            return StreamFirstPacketProbeResult(magicKind: .ebmlMkvWebm, contentType: cleanCt)
        }

        // 3. FLV: 46 4C 56 ("FLV")
        if head.count >= 3
            && head[0] == 0x46 && head[1] == 0x4C && head[2] == 0x56
        {
            return StreamFirstPacketProbeResult(magicKind: .flv, contentType: cleanCt)
        }

        // 4. Legacy software containers: AVI (RIFF....AVI ), RMVB (.RMF), ASF/WMV (30 26 B2 75), MPEG-PS (00 00 01 BA)
        if isLegacySoftwareMagic(head) {
            return StreamFirstPacketProbeResult(magicKind: .legacySoftwareContainer, contentType: cleanCt)
        }

        // 5. MP4 / MOV / fMP4 ISO-BMFF boxes (ftyp / moov / moof / styp)
        if head.count >= 8 {
            let boxType = String(bytes: head[4..<8], encoding: .isoLatin1) ?? ""
            if boxType == "ftyp" || boxType == "moov" || boxType == "moof" || boxType == "styp" {
                return StreamFirstPacketProbeResult(magicKind: .mp4Mov, contentType: cleanCt)
            }
        }

        // 6. Disguised image header (PNG/JPG/GIF/BMP) or padding + embedded 0x47 MPEG-TS sync
        // Evaluated BEFORE raw 0x47 check because GIF magic ("GIF8") begins with 0x47.
        let hasFakeImage = LocalHeaderProxyServer.hasFakeImageHeaderMagic(bytes)
        let tsOffset = LocalHeaderProxyServer.findDisguisedTsOffset(bytes)
        if tsOffset > 0 {
            return StreamFirstPacketProbeResult(
                magicKind: .disguisedImageTs,
                detectedDisguisedImageHeader: true,
                disguisedTsOffset: tsOffset,
                m3u8HasDisguisedSegments: false,
                probeElapsedMs: 0,
                contentType: cleanCt
            )
        }

        // 7. Raw 188-byte MPEG-TS stream (0x47 sync lock)
        if !hasFakeImage && isRawMpegTs(bytes) {
            return StreamFirstPacketProbeResult(magicKind: .rawMpegTs, contentType: cleanCt)
        }

        _ = urlString
        return StreamFirstPacketProbeResult(magicKind: .unknown, contentType: cleanCt)
    }

    /// Bounded async Range probe (`Range: bytes=0-4095`, default 200ms hard deadline) using
    /// iOS 14-safe `URLSession.marcoData(for:)` and structured TaskGroup cancellation.
    public static func probeHead(
        url: URL,
        headers: [String: String] = [:],
        timeoutMs: Int = 200,
        session: URLSession? = nil,
        allowInvalidCert: Bool = false
    ) async -> StreamFirstPacketProbeResult {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return StreamFirstPacketProbeResult()
        }

        let clampedTimeoutMs = max(20, min(timeoutMs, 5_000))
        let activeSession = session ?? (allowInvalidCert ? insecureProbeSession : sharedProbeSession)

        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: max(0.05, Double(clampedTimeoutMs) / 1000.0)
        )
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        var hasUserAgent = false
        for (rawKey, rawValue) in headers {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            let lower = key.lowercased()
            if lower == "range" { continue }
            if lower == "user-agent" { hasUserAgent = true }
            request.setValue(value, forHTTPHeaderField: key)
        }
        if !hasUserAgent {
            request.setValue(CmsClient.defaultSafariUserAgent, forHTTPHeaderField: "User-Agent")
        }
        request.setValue("bytes=0-4095", forHTTPHeaderField: "Range")

        let finalRequest = request
        let startedAt = Date()
        let outcome: (Data, String)? = await withTaskGroup(of: (Data, String)?.self) { group in
            group.addTask {
                do {
                    let (data, response) = try await activeSession.marcoData(for: finalRequest)
                    let http = response as? HTTPURLResponse
                    let statusCode = http?.statusCode ?? 200
                    guard statusCode >= 200 && statusCode < 400 else { return nil }
                    let ct = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
                    return (Data(data.prefix(65_536)), ct)
                } catch {
                    return nil
                }
            }
            group.addTask {
                let nanos = UInt64(clampedTimeoutMs) * 1_000_000
                try? await Task.sleep(nanoseconds: nanos)
                return nil
            }
            let firstResult = await group.next() ?? nil
            group.cancelAll()
            return firstResult
        }

        let elapsedMs = max(0, Int((Date().timeIntervalSince(startedAt) * 1000.0).rounded()))
        guard let (payload, responseContentType) = outcome else {
            return StreamFirstPacketProbeResult(probeElapsedMs: elapsedMs)
        }

        let analyzed = inspect(
            bytes: payload,
            contentType: responseContentType,
            urlString: url.absoluteString
        )
        return StreamFirstPacketProbeResult(
            magicKind: analyzed.magicKind,
            detectedDisguisedImageHeader: analyzed.detectedDisguisedImageHeader,
            disguisedTsOffset: analyzed.disguisedTsOffset,
            m3u8HasDisguisedSegments: analyzed.m3u8HasDisguisedSegments,
            probeElapsedMs: elapsedMs,
            contentType: analyzed.contentType
        )
    }

    private static func startsWithExtM3u(_ head: [UInt8]) -> Bool {
        var idx = 0
        if head.count >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF {
            idx = 3
        }
        while idx < head.count {
            let b = head[idx]
            if b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A {
                idx += 1
            } else {
                break
            }
        }
        guard idx + 7 <= head.count else { return false }
        let tag = String(bytes: head[idx..<(idx + 7)], encoding: .isoLatin1) ?? ""
        return tag.uppercased() == "#EXTM3U"
    }

    private static func playlistHasDisguisedImageSegments(_ manifest: String) -> Bool {
        let lines = manifest.components(separatedBy: .newlines)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let withoutFragment = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? trimmed
            let withoutQuery = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? withoutFragment
            let lowerPath = withoutQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if disguisedImageSegmentExtensions.contains(where: { lowerPath.hasSuffix($0) }) {
                return true
            }
        }
        return false
    }

    private static func isLegacySoftwareMagic(_ head: [UInt8]) -> Bool {
        // AVI: RIFF....AVI 
        if head.count >= 12
            && head[0] == 0x52 && head[1] == 0x49 && head[2] == 0x46 && head[3] == 0x46
            && head[8] == 0x41 && head[9] == 0x56 && head[10] == 0x49 && head[11] == 0x20
        {
            return true
        }
        // RMVB / RM: .RMF (2E 52 4D 46)
        if head.count >= 4
            && head[0] == 0x2E && head[1] == 0x52 && head[2] == 0x4D && head[3] == 0x46
        {
            return true
        }
        // ASF / WMV: 30 26 B2 75
        if head.count >= 4
            && head[0] == 0x30 && head[1] == 0x26 && head[2] == 0xB2 && head[3] == 0x75
        {
            return true
        }
        // MPEG-PS: 00 00 01 BA
        if head.count >= 4
            && head[0] == 0x00 && head[1] == 0x00 && head[2] == 0x01 && head[3] == 0xBA
        {
            return true
        }
        return false
    }

    private static func isRawMpegTs(_ bytes: Data) -> Bool {
        let sample = [UInt8](bytes.prefix(570))
        guard !sample.isEmpty, sample[0] == 0x47 else { return false }
        if sample.count >= 377 {
            return sample[188] == 0x47 && sample[376] == 0x47
        }
        if sample.count >= 189 {
            return sample[188] == 0x47
        }
        return sample.count == 188
    }
}

/// Complete 4-tier routing decision emitted by `StreamQualityAutoRouter`.
public struct StreamTierRouteDecision: Equatable, Hashable, Sendable {
    public let tier: IosDecoderTier
    public let effectiveExecutionTier: IosDecoderTier
    public let engineMode: IosPlaybackEngineMode
    public let requiresProxyWash: Bool
    public let shouldEmitUserToast: Bool
    public let reason: String
    public let badgeLabel: String
    public let mpvProperties: [String: String]
    public let adaptivePlan: AdaptivePlaybackPlan

    public init(
        tier: IosDecoderTier,
        effectiveExecutionTier: IosDecoderTier,
        engineMode: IosPlaybackEngineMode,
        requiresProxyWash: Bool,
        shouldEmitUserToast: Bool = false,
        reason: String,
        badgeLabel: String,
        mpvProperties: [String: String],
        adaptivePlan: AdaptivePlaybackPlan
    ) {
        self.tier = tier
        self.effectiveExecutionTier = effectiveExecutionTier
        self.engineMode = engineMode
        self.requiresProxyWash = requiresProxyWash
        self.shouldEmitUserToast = shouldEmitUserToast
        self.reason = reason
        self.badgeLabel = badgeLabel
        self.mpvProperties = mpvProperties
        self.adaptivePlan = adaptivePlan
    }
}

/// Deterministic V5 4-tier quality & decoder router:
/// Tier 1 (`avPlayerHardware`) -> clean HLS/MP4/MOV/M4V (including HTTP/HTTPS netdisk proxy streams) & Dolby Vision P5/P8 + Apple EDR + DDP/EAC3/AC3/Atmos/FLAC/ALAC/AAC
/// Tier 2 (`avPlayerProxyWash`) -> anti-hotlink headers or disguised image-header TS/M3U8
/// Tier 3 (`mpvMetalHardware`) -> 4K Remux, DV P7 (Blu-ray FEL), non-native MKV/ISO/M2TS/FLV/TS/WebM/MPD, DTS/TrueHD/MLP/APE/WavPack, ASS/PGS
/// Tier 4 (`mpvMultiCoreSoftware`) -> Hi10P, 10bit AVC, VC-1, MPEG-2, RMVB/AVI/WMV/DivX/VOB/ASF, AV1 software
public enum StreamQualityAutoRouter {
    private static let legacySoftwareExtRegex = try! NSRegularExpression(
        pattern: #"\.(?:rmvb|rm|avi|wmv|divx|vob|asf)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let softwareCodecTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:hi10p|hi10|vc[\s._\-]?1|mpeg[\s._\-]?2|rmvb|divx|wmv)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let avc10BitRegex = try! NSRegularExpression(
        pattern: #"(?:10[\s._\-]*bit[\s._\-]*(?:avc|h\.?264|x264)|(?:avc|h\.?264|x264)[\s._\-]*10[\s._\-]*bit)"#,
        options: [.caseInsensitive]
    )

    private static let av1ExtensionRegex = try! NSRegularExpression(
        pattern: #"\.av1(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let av1TokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:av1|av01)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let dvProfile84Regex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:(?:dv[\s._\-]*)?p(?:rofile)?[\s._\-]*8\.4)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let dvProfile7Regex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:dv[\s._\-]*p(?:rofile)?[\s._\-]*7|profile[\s._\-]*7)(?![a-z0-9.])"#,
        options: [.caseInsensitive]
    )

    private static let dvProfile8Regex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:dv[\s._\-]*p(?:rofile)?[\s._\-]*8(?!\.4)|profile[\s._\-]*8(?!\.4))(?![0-9])"#,
        options: [.caseInsensitive]
    )

    private static let bareDvProfile7Regex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])p7(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let bareDvProfile78Regex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])p(?:7|8(?!\.4))(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    /// Matches ONLY audio codecs Apple `AVPlayer` cannot natively hardware-decode:
    /// DTS / DTS-HD / DTS:X / DTS-MA / DTS-ES / DTSX / DCA / TrueHD / MLP / APE / WavPack (`wv`).
    /// Apple-native hardware-supported DDP / E-AC-3 / EAC3 / DD+ / AC3 / Atmos / FLAC / ALAC / AAC / LPCM stay on Tier 1/2 `AVPlayer`.
    private static let cinemaMultiChannelAudioRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:dts(?:[\s._:\-]*(?:hd(?:[\s._:\-]*ma)?|x|ma|es))?|dtsx|dca|truehd|mlp|ape|wavpack|wv)(?![a-z0-9])"#,
        options: [.caseInsensitive]
    )

    private static let mpvHardwareContainerExtRegex = try! NSRegularExpression(
        pattern: #"\.(?:mkv|webm|m2ts|mts|iso|mpd|ogv|mpeg|mpg|mxf|3gp|smil)(?:$|[?&#\s\]）\)])"#,
        options: [.caseInsensitive]
    )

    private static let mpvHardwareContainerHints: Set<String> = [
        "mkv", "flv", "ts", "m2ts", "mts", "webm", "iso", "mpd", "ogv", "mpeg", "mpg", "mxf",
    ]

    private static let mpvSoftwareContainerHints: Set<String> = [
        "avi", "wmv", "rmvb", "rm", "divx", "vob", "asf",
    ]

    private static let mpvMultiChannelAudioHints: Set<String> = [
        "dts", "dca", "truehd", "mlp", "ape", "wavpack", "wv",
    ]

    private static let antiHotlinkHeaderKeys: Set<String> = [
        "referer", "referrer", "cookie", "origin",
    ]

    public static func route(
        stream: StreamFeatureProfile,
        headers: [String: String] = [:],
        probe: StreamFirstPacketProbeResult? = nil,
        hardware: DeviceHardwareProfile = .current(),
        preferredTierOverride: IosDecoderTier? = nil,
        preferredMode: IosPlaybackEngineMode = .avplayer,
        preferredToneMapping: IosHdrToneMappingMode = .auto,
        vocalLoudness: VocalLoudnessPreset = .off,
        mpvAvailable: Bool = true
    ) -> StreamTierRouteDecision {
        let hasHotlink = hasAntiHotlinkHeaders(headers)
        let hasDisguised = hasDisguisedImageMedia(probe)
        let needsCertProxyWash = stream.allowInvalidCert && stream.url.lowercased().hasPrefix("https://")
        let needsProxyWash = hasHotlink || hasDisguised || needsCertProxyWash

        let resolvedTier: IosDecoderTier
        let baseReason: String

        if let explicitTier = preferredTierOverride {
            resolvedTier = explicitTier
            baseReason = "用户手动指定 \(explicitTier.title)"
        } else if preferredMode == .mpv {
            if let swReason = matchTier4SoftwareReason(stream: stream, probe: probe, hardware: hardware) {
                resolvedTier = .mpvMultiCoreSoftware
                baseReason = swReason
            } else {
                resolvedTier = .mpvMetalHardware
                baseReason = "用户偏好 libmpv 全能内核（VideoToolbox Metal 硬解）"
            }
        } else if let swReason = matchTier4SoftwareReason(stream: stream, probe: probe, hardware: hardware) {
            resolvedTier = .mpvMultiCoreSoftware
            baseReason = swReason
        } else if let hwMpvReason = matchTier3MpvHardwareReason(
            stream: stream,
            probe: probe,
            hasDisguisedMedia: hasDisguised
        ) {
            resolvedTier = .mpvMetalHardware
            baseReason = hwMpvReason
        } else if needsProxyWash {
            resolvedTier = .avPlayerProxyWash
            if hasDisguised {
                baseReason = "检测到伪装图片头或伪装分片，启用本地代理洗流（AVPlayer 硬解）"
            } else if needsCertProxyWash {
                baseReason = "检测到自签名 HTTPS 媒体库流，启用本地代理通道（AVPlayer 硬解）"
            } else {
                baseReason = "检测到防盗链请求头（Referer/Cookie/Origin），启用本地代理洗流（AVPlayer 硬解）"
            }
        } else {
            resolvedTier = .avPlayerHardware
            if stream.isLikelyDolbyVision {
                baseReason = "原生杜比视界（P5/P8）兼容封装直出 AVPlayer 硬解与原彩 EDR"
            } else if stream.isLive {
                baseReason = "标准直播流直出低功耗 Apple AVPlayer 硬解"
            } else {
                baseReason = "标准 HLS/MP4 封装直出低功耗 Apple AVPlayer 原生硬解"
            }
        }

        let effectiveTier: IosDecoderTier
        let finalReason: String
        if resolvedTier.engineMode == .mpv && !mpvAvailable {
            effectiveTier = needsProxyWash ? .avPlayerProxyWash : .avPlayerHardware
            finalReason = "\(baseReason)（当前轻量构建未链接 libmpv，静默回退至 \(effectiveTier.title)）"
        } else {
            effectiveTier = resolvedTier
            finalReason = baseReason
        }

        let basePlan = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: effectiveTier.engineMode,
            stream: stream,
            hardware: hardware,
            preferredToneMapping: preferredToneMapping,
            vocalLoudness: vocalLoudness,
            mpvAvailable: mpvAvailable
        )

        var mpvProps = basePlan.mpvProperties
        mpvProps["hwdec"] = effectiveTier.mpvHwdecValue
        mpvProps["vd-lavc-threads"] = effectiveTier.mpvLavcThreadsValue
        if effectiveTier == .mpvMetalHardware {
            mpvProps["hwdec-image-format"] = "auto"
        }

        let badgeLabel = basePlan.thermalDowngradeActive
            ? "温控·\(effectiveTier.shortLabel)"
            : effectiveTier.badgeLabel
        let annotatedReason = basePlan.thermalDowngradeActive
            ? "\(finalReason)；已启用温控/低电量降载保护"
            : finalReason

        let finalPlan = AdaptivePlaybackPlan(
            engine: effectiveTier.engineMode,
            decoderTier: effectiveTier,
            isAutoSelected: preferredTierOverride == nil,
            avPreferredForwardBufferSeconds: basePlan.avPreferredForwardBufferSeconds,
            avPlayerStartupForwardBufferSeconds: basePlan.avPlayerStartupForwardBufferSeconds,
            mpvCacheMaxMiB: basePlan.mpvCacheMaxMiB,
            mpvCacheBackMiB: basePlan.mpvCacheBackMiB,
            mpvHwdec: effectiveTier.mpvHwdecValue,
            mpvHwdecImageFormat: basePlan.mpvHwdecImageFormat,
            effectiveToneMapping: basePlan.effectiveToneMapping,
            thermalDowngradeActive: basePlan.thermalDowngradeActive,
            strategyBadge: badgeLabel,
            reason: annotatedReason,
            mpvProperties: mpvProps
        )

        return StreamTierRouteDecision(
            tier: resolvedTier,
            effectiveExecutionTier: effectiveTier,
            engineMode: effectiveTier.engineMode,
            requiresProxyWash: effectiveTier.requiresProxyWash,
            shouldEmitUserToast: false,
            reason: annotatedReason,
            badgeLabel: badgeLabel,
            mpvProperties: mpvProps,
            adaptivePlan: finalPlan
        )
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func combinedMetadataText(for stream: StreamFeatureProfile) -> String {
        let decodedUrl = stream.url.removingPercentEncoding ?? stream.url
        return "\(stream.episodeName) \(stream.lineName) \(stream.videoTitle) \(stream.videoRemarks) \(stream.containerHint) \(stream.audioCodecHint) \(decodedUrl)"
    }

    fileprivate static func matchesMpvOnlyContainer(stream: StreamFeatureProfile) -> String? {
        let cleanContainer = stream.containerHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if mpvSoftwareContainerHints.contains(cleanContainer) {
            return "检测到 \(cleanContainer.uppercased()) 传统容器封装，自动切换至 libmpv"
        }
        if mpvHardwareContainerHints.contains(cleanContainer) {
            return "检测到 \(cleanContainer.uppercased()) 封装，自动切换至 libmpv"
        }
        let decodedUrl = stream.url.removingPercentEncoding ?? stream.url
        if matches(legacySoftwareExtRegex, in: decodedUrl)
            || matches(legacySoftwareExtRegex, in: stream.episodeName)
        {
            return "检测到 AVI/RMVB/WMV/VOB 传统容器封装，自动切换至 libmpv"
        }
        if matches(mpvHardwareContainerExtRegex, in: decodedUrl)
            || matches(mpvHardwareContainerExtRegex, in: stream.episodeName)
        {
            return "检测到 MKV/WebM/M2TS/ISO 非原生容器封装，自动切换至 libmpv"
        }
        return nil
    }

    fileprivate static func matchesMpvOnlyAudio(stream: StreamFeatureProfile) -> String? {
        let cleanAudio = stream.audioCodecHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if mpvMultiChannelAudioHints.contains(cleanAudio)
            || (!cleanAudio.isEmpty && matches(cinemaMultiChannelAudioRegex, in: cleanAudio))
        {
            return "检测到 \(cleanAudio.uppercased()) 非原生音轨，直连 libmpv Metal 硬解"
        }
        let combined = combinedMetadataText(for: stream)
        if matches(cinemaMultiChannelAudioRegex, in: combined) {
            return "检测到 DTS / TrueHD / MLP / APE / WavPack 非原生音轨，直连 libmpv Metal 硬解"
        }
        return nil
    }

    fileprivate static func matchesMpvOnlyDolbyVision(stream: StreamFeatureProfile) -> Bool {
        let combined = combinedMetadataText(for: stream)
        return isDolbyVisionProfile7Or8(stream: stream, combinedText: combined)
    }

    private static func hasAntiHotlinkHeaders(_ headers: [String: String]) -> Bool {
        for (rawKey, rawValue) in headers {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard antiHotlinkHeaderKeys.contains(key) else { continue }
            if !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    private static func hasDisguisedImageMedia(_ probe: StreamFirstPacketProbeResult?) -> Bool {
        guard let probe = probe else { return false }
        return probe.detectedDisguisedImageHeader
            || probe.m3u8HasDisguisedSegments
            || probe.magicKind == .disguisedImageTs
            || probe.magicKind == .m3u8WithDisguisedSegments
    }

    private static func matchTier4SoftwareReason(
        stream: StreamFeatureProfile,
        probe: StreamFirstPacketProbeResult?,
        hardware: DeviceHardwareProfile
    ) -> String? {
        if probe?.magicKind == .legacySoftwareContainer {
            return "首包探测到传统软解封装（AVI/RMVB/ASF/MPEG-PS），直连 libmpv 多核软解"
        }

        let cleanContainer = stream.containerHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if mpvSoftwareContainerHints.contains(cleanContainer) {
            return "检测到 \(cleanContainer.uppercased()) 传统容器封装，直连 libmpv 多核软解"
        }

        let decodedUrl = stream.url.removingPercentEncoding ?? stream.url
        let combined = combinedMetadataText(for: stream)
        if matches(legacySoftwareExtRegex, in: decodedUrl)
            || matches(legacySoftwareExtRegex, in: stream.episodeName)
            || matches(softwareCodecTokenRegex, in: combined)
            || matches(avc10BitRegex, in: combined)
        {
            return "检测到 Hi10P / 10bit AVC / VC-1 / MPEG-2 / RMVB / AVI 等软解格式，直连 libmpv 多核软解"
        }

        let hasAv1Ext = matches(av1ExtensionRegex, in: decodedUrl)
            || matches(av1ExtensionRegex, in: stream.episodeName)
        let hasAv1Token = matches(av1TokenRegex, in: combined)
        if hasAv1Ext {
            return "检测到 .AV1 原始流封装，直连 libmpv 多核软解"
        }
        if hasAv1Token {
            let nonNativeContainer = !stream.isAppleNativeFriendly
                || probe?.magicKind == .ebmlMkvWebm
                || probe?.magicKind == .flv
            let softwareFallbackHardware = hardware.iosMajorVersion < 17
                || hardware.ramClass != .pro8GbPlus
            if nonNativeContainer || softwareFallbackHardware {
                return "检测到 AV1 编码流（非原生封装或设备需软解兼容），直连 libmpv 多核软解"
            }
        }

        return nil
    }

    private static func matchTier3MpvHardwareReason(
        stream: StreamFeatureProfile,
        probe: StreamFirstPacketProbeResult?,
        hasDisguisedMedia: Bool
    ) -> String? {
        if let kind = probe?.magicKind {
            if kind == .ebmlMkvWebm || kind == .flv || kind == .rawMpegTs {
                return "首包探测到 \(kind.rawValue) 封装，零等待直连 libmpv Metal 硬解"
            }
        }

        let cleanContainer = stream.containerHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if mpvHardwareContainerHints.contains(cleanContainer) {
            return "检测到 \(cleanContainer.uppercased()) 封装，直连 libmpv Metal 硬解"
        }

        let decodedUrl = stream.url.removingPercentEncoding ?? stream.url
        if matches(mpvHardwareContainerExtRegex, in: decodedUrl)
            || matches(mpvHardwareContainerExtRegex, in: stream.episodeName)
        {
            return "检测到 MKV / WebM / M2TS / ISO 非原生封装，直连 libmpv Metal 硬解"
        }

        if let audioReason = matchesMpvOnlyAudio(stream: stream) {
            return audioReason
        }

        if stream.isRemuxOrHighBitrateContainer {
            return "检测到 4K Remux / 原盘 / BDMV / MKV 封装，零等待直连 libmpv Metal 硬解"
        }

        let combined = combinedMetadataText(for: stream)
        if isDolbyVisionProfile7Or8(stream: stream, combinedText: combined) {
            return "检测到杜比视界 Profile 7 或非原生容器封装，直连 libmpv Metal 硬解动态色调映射"
        }

        if stream.hasStyledOrBitmapSubtitle {
            return "检测到 ASS / SSA / PGS / SUP 特效或图形字幕，直连 libmpv Metal 硬解渲染"
        }

        // Unresolved custom netdisk schemes (mmquark://, mm115://, etc.) cannot be opened by AVPlayer;
        // resolved HTTP(S) netdisk proxy/CDN streams (.mp4/.m4v/.mov/.m3u8 or clean container) stay on AVPlayer.
        if stream.hasCustomNetdiskScheme {
            return "检测到自定义网盘协议流，直连 libmpv Metal 硬解大缓存播放"
        }

        if stream.isDashManifest {
            return "检测到 MPEG-DASH (.mpd) 流，直连 libmpv Metal 硬解"
        }

        if !hasDisguisedMedia && stream.isLiveLegacyContainer {
            return "检测到 FLV / TS / RTMP / RTSP 传统流媒体，直连 libmpv Metal 硬解"
        }

        if !hasDisguisedMedia {
            let precheck = IosPlaybackEngineSelector.precheckAvPlayer(
                url: stream.url,
                episodeName: stream.episodeName,
                subtitleUrl: stream.subtitleUrl
            )
            if !precheck.supported {
                return precheck.reason ?? "AVPlayer 不支持当前容器，直连 libmpv Metal 硬解"
            }
        }

        return nil
    }

    private static func isDolbyVisionProfile7(
        stream: StreamFeatureProfile,
        combinedText: String
    ) -> Bool {
        if matches(dvProfile7Regex, in: combinedText) {
            return true
        }
        if stream.isLikelyDolbyVision && matches(bareDvProfile7Regex, in: combinedText) {
            return true
        }
        return false
    }

    private static func isDolbyVisionProfile7Or8(
        stream: StreamFeatureProfile,
        combinedText: String
    ) -> Bool {
        if matches(dvProfile84Regex, in: combinedText) {
            return false
        }
        // Dual-layer Blu-ray FEL (Profile 7) always requires libmpv even if remuxed into .mp4.
        if isDolbyVisionProfile7(stream: stream, combinedText: combinedText) {
            return true
        }
        // Apple-native containers (.mp4/.m4v/.mov/.m3u8, including proxy-washed netdisk MP4)
        // with Dolby Vision P5/P8/P8.1/P8.4 + native audio ALWAYS route to AVPlayer hardware EDR!
        if stream.isAppleNativeFriendly {
            return false
        }
        if matches(dvProfile8Regex, in: combinedText) {
            return true
        }
        if stream.isLikelyDolbyVision && matches(bareDvProfile78Regex, in: combinedText) {
            return true
        }
        return false
    }
}

/// Single step produced by `SilentFallbackEscalator` when silently stepping up the 4-tier decoder ladder.
public struct StreamFallbackStep: Equatable, Hashable, Sendable {
    public let fromTier: IosDecoderTier
    public let nextTier: IosDecoderTier
    public let shouldShowToast: Bool
    public let mpvHwdec: String
    public let mpvThreads: String
    public let reason: String

    public init(
        fromTier: IosDecoderTier,
        nextTier: IosDecoderTier,
        shouldShowToast: Bool = false,
        mpvHwdec: String,
        mpvThreads: String,
        reason: String
    ) {
        self.fromTier = fromTier
        self.nextTier = nextTier
        self.shouldShowToast = false
        self.mpvHwdec = mpvHwdec
        self.mpvThreads = mpvThreads
        self.reason = reason
    }
}

/// Pure, zero-toast state machine escalating playback failures along the 4-tier ladder:
/// Tier 1 (`avPlayerHardware`) -> Tier 2 (`avPlayerProxyWash`) -> Tier 3 (`mpvMetalHardware`) -> Tier 4 (`mpvMultiCoreSoftware`).
public struct SilentFallbackEscalator: Equatable, Hashable, Sendable {
    public private(set) var attemptedTiers: [IosDecoderTier]
    public private(set) var currentTier: IosDecoderTier

    public init(initialTier: IosDecoderTier) {
        self.currentTier = initialTier
        self.attemptedTiers = [initialTier]
    }

    public func hasAttempted(_ tier: IosDecoderTier) -> Bool {
        attemptedTiers.contains(tier)
    }

    public mutating func escalateAfterFailure(
        mpvAvailable: Bool,
        allowProxyWash: Bool
    ) -> StreamFallbackStep? {
        let prevTier = currentTier
        let candidate: IosDecoderTier?

        switch currentTier {
        case .avPlayerHardware:
            if allowProxyWash && !attemptedTiers.contains(.avPlayerProxyWash) {
                candidate = .avPlayerProxyWash
            } else if mpvAvailable && !attemptedTiers.contains(.mpvMetalHardware) {
                candidate = .mpvMetalHardware
            } else {
                candidate = nil
            }
        case .avPlayerProxyWash:
            if mpvAvailable && !attemptedTiers.contains(.mpvMetalHardware) {
                candidate = .mpvMetalHardware
            } else {
                candidate = nil
            }
        case .mpvMetalHardware:
            if mpvAvailable && !attemptedTiers.contains(.mpvMultiCoreSoftware) {
                candidate = .mpvMultiCoreSoftware
            } else {
                candidate = nil
            }
        case .mpvMultiCoreSoftware:
            candidate = nil
        }

        guard let nextTier = candidate else {
            return nil
        }

        currentTier = nextTier
        attemptedTiers.append(nextTier)
        return StreamFallbackStep(
            fromTier: prevTier,
            nextTier: nextTier,
            shouldShowToast: false,
            mpvHwdec: nextTier.mpvHwdecValue,
            mpvThreads: nextTier.mpvLavcThreadsValue,
            reason: "静默升级解码档位：\(prevTier.shortLabel) -> \(nextTier.shortLabel)"
        )
    }
}

// MARK: - libmpv HTTP Header Builder

/// Sanitized HTTP header & TLS verification bundle passed directly to `MMMpvNativeBridge`
/// for zero-proxy direct playback across MP4/MKV/FLV/TS/Emby/WebDAV/AList streams.
public struct MpvHeaderConfiguration: Equatable, Sendable {
    public let userAgent: String
    public let referrer: String
    public let httpHeaderFields: [String]
    public let tlsVerify: String

    public init(
        userAgent: String,
        referrer: String,
        httpHeaderFields: [String],
        tlsVerify: String = "no"
    ) {
        self.userAgent = userAgent
        self.referrer = referrer
        self.httpHeaderFields = httpHeaderFields
        self.tlsVerify = tlsVerify
    }
}

public enum MpvHeaderBuilder {
    private static func sanitize(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func build(
        headers: [String: String],
        defaultUserAgent: String
    ) -> MpvHeaderConfiguration {
        var headerList: [String] = []
        var customUA: String?
        var customReferer: String?

        let sortedPairs = headers.sorted { lhs, rhs in
            let lk = lhs.key.lowercased()
            let rk = rhs.key.lowercased()
            if lk != rk {
                return lk < rk
            }
            return lhs.key < rhs.key
        }

        for (rawKey, rawVal) in sortedPairs {
            let k = sanitize(rawKey)
            let v = sanitize(rawVal)
            guard !k.isEmpty, !v.isEmpty else { continue }
            let lower = k.lowercased()
            if lower == "user-agent" {
                customUA = v
            } else if lower == "referer" || lower == "referrer" {
                customReferer = v
            } else {
                headerList.append("\(k): \(v)")
            }
        }

        let cleanDefaultUA = sanitize(defaultUserAgent)
        return MpvHeaderConfiguration(
            userAgent: customUA ?? cleanDefaultUA,
            referrer: customReferer ?? "",
            httpHeaderFields: headerList,
            tlsVerify: "no"
        )
    }
}

// MARK: - Dolby Vision Profile 5 (IPT-PQ-C2) Color Calibration Math

/// Pure-Swift, UIKit-free mathematical reference matching the inline Metal `marcoMpvFragment`
/// shader for Dolby Vision Profile 5 (`IPT-PQ-C2` / `dvh1`) reconstruction on libmpv OpenGLES
/// BGRA FBO frames.
public struct DolbyVisionProfile5ColorMath: Equatable, Hashable, Sendable {
    public struct RGB: Equatable, Hashable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double

        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }
    }

    public struct IPT: Equatable, Hashable, Sendable {
        public var i: Double
        public var ct: Double
        public var cp: Double

        public init(i: Double, ct: Double, cp: Double) {
            self.i = i
            self.ct = ct
            self.cp = cp
        }
    }

    public struct LMS: Equatable, Hashable, Sendable {
        public var l: Double
        public var m: Double
        public var s: Double

        public init(l: Double, m: Double, s: Double) {
            self.l = l
            self.m = m
            self.s = s
        }
    }

    public enum ColorLevels: Int32, Equatable, Hashable, Sendable {
        case limited = 0
        case full = 1
    }

    public enum OutputGamut: Int32, Equatable, Hashable, Sendable {
        case rec709 = 0
        case displayP3 = 1
    }

    public enum InputGammaMode: Int32, Equatable, Hashable, Sendable {
        case srgbInverse = 0
        case pqInverse = 1
        case linear = 2
    }

    // Rec.2020-NCL luma coefficients
    public static let bt2020Kr: Double = 0.2627
    public static let bt2020Kg: Double = 0.6780
    public static let bt2020Kb: Double = 0.0593

    // SMPTE ST.2084 PQ EOTF / OETF constants
    public static let pqM1: Double = 2610.0 / 16384.0
    public static let pqM2: Double = (2523.0 / 4096.0) * 128.0
    public static let pqC1: Double = 3424.0 / 4096.0
    public static let pqC2: Double = (2413.0 / 4096.0) * 32.0
    public static let pqC3: Double = (2392.0 / 4096.0) * 32.0

    // ITU-R BT.2408 diffuse SDR reference white (203 nits) and ST.2084 peak (10,000 nits)
    public static let referenceWhiteNits: Double = 203.0
    public static let pqPeakNits: Double = 10_000.0

    public init() {}

    @inline(__always)
    private static func clamp(_ x: Double, min lower: Double, max upper: Double) -> Double {
        guard x.isFinite else { return lower }
        return Swift.min(Swift.max(x, lower), upper)
    }

    /// sRGB / Display P3 electro-optical transfer function (display-encoded -> linear).
    public static func srgbEotf(_ v: Double) -> Double {
        let x = clamp(v, min: 0.0, max: 1.0)
        if x <= 0.04045 {
            return x / 12.92
        }
        return pow((x + 0.055) / 1.055, 2.4)
    }

    /// sRGB / Display P3 opto-electronic transfer function (linear -> display-encoded).
    public static func srgbOetf(_ linear: Double) -> Double {
        let x = clamp(linear, min: 0.0, max: 1.0)
        if x <= 0.0031308 {
            return 12.92 * x
        }
        return 1.055 * pow(x, 1.0 / 2.4) - 0.055
    }

    /// SMPTE ST.2084 PQ EOTF converting normalized PQ signal `[0, 1]` to linear optical light `[0, 1]` (1.0 = 10,000 nits).
    public static func pqEotf(_ v: Double) -> Double {
        let x = clamp(v, min: 0.0, max: 1.0)
        if x <= 0.0 {
            return 0.0
        }
        let p = pow(x, 1.0 / pqM2)
        let num = p - pqC1
        if num <= 0.0 {
            return 0.0
        }
        let den = Swift.max(pqC2 - pqC3 * p, 1e-6)
        return pow(num / den, 1.0 / pqM1)
    }

    /// SMPTE ST.2084 PQ OETF converting linear optical light `[0, 1]` (1.0 = 10,000 nits) to PQ signal `[0, 1]`.
    public static func pqOetf(_ linear: Double) -> Double {
        let x = clamp(linear, min: 0.0, max: 1.0)
        if x <= 0.0 {
            return 0.0
        }
        let y = pow(x, pqM1)
        let ratio = (pqC1 + pqC2 * y) / Swift.max(1.0 + pqC3 * y, 1e-6)
        if ratio <= 0.0 {
            return 0.0
        }
        return pow(ratio, pqM2)
    }

    /// Step 1: Undo OpenGLES `ra_gl` display transfer & Rec.2020-NCL YCbCr-to-RGB matrix to recover
    /// raw full-range Dolby Vision Profile 5 `(I in [0, 1], Ct in [-0.5, 0.5], Cp in [-0.5, 0.5])`.
    /// When `gammaMode == .linear` (16-bit half-float `RGBA16F` FBO with direct PQ passthrough),
    /// unclamped negative and `> 1.0` Rec.2020 components are preserved losslessly before matrix inversion.
    public static func recoverIptFromBt2020Rgb(
        _ rgb: RGB,
        colorLevels: ColorLevels = .full,
        gammaMode: InputGammaMode = .linear
    ) -> IPT {
        var r = rgb.r.isFinite ? rgb.r : 0.0
        var g = rgb.g.isFinite ? rgb.g : 0.0
        var b = rgb.b.isFinite ? rgb.b : 0.0

        switch gammaMode {
        case .srgbInverse:
            let scale = referenceWhiteNits / pqPeakNits
            r = pqOetf(srgbEotf(clamp(r, min: 0.0, max: 1.0)) * scale)
            g = pqOetf(srgbEotf(clamp(g, min: 0.0, max: 1.0)) * scale)
            b = pqOetf(srgbEotf(clamp(b, min: 0.0, max: 1.0)) * scale)
        case .pqInverse:
            r = pqOetf(clamp(r, min: 0.0, max: 1.0))
            g = pqOetf(clamp(g, min: 0.0, max: 1.0))
            b = pqOetf(clamp(b, min: 0.0, max: 1.0))
        case .linear:
            break
        }

        // Exact Rec.2020-NCL inverse (Kr = 0.2627, Kg = 0.6780, Kb = 0.0593)
        let yRec = bt2020Kr * r + bt2020Kg * g + bt2020Kb * b
        let cbRec = (b - yRec) / (2.0 * (1.0 - bt2020Kb))
        let crRec = (r - yRec) / (2.0 * (1.0 - bt2020Kr))

        let iVal: Double
        let ctVal: Double
        let cpVal: Double
        if colorLevels == .limited {
            // Undo mistaken limited/TV-range expansion back to full-range IPT-PQ-C2.
            iVal = yRec * (219.0 / 255.0) + (16.0 / 255.0)
            ctVal = cbRec * (224.0 / 255.0)
            cpVal = crRec * (224.0 / 255.0)
        } else {
            iVal = yRec
            ctVal = cbRec
            cpVal = crRec
        }

        return IPT(
            i: clamp(iVal, min: 0.0, max: 1.0),
            ct: clamp(ctVal, min: -0.5, max: 0.5),
            cp: clamp(cpVal, min: -0.5, max: 0.5)
        )
    }

    /// Forward Rec.2020-NCL YCbCr-to-RGB helper useful for round-trip verification of Step 1.
    public static func encodeBt2020RgbFromIpt(_ ipt: IPT) -> RGB {
        let r = ipt.i + 2.0 * (1.0 - bt2020Kr) * ipt.cp
        let g = ipt.i
            - (2.0 * bt2020Kb * (1.0 - bt2020Kb) / bt2020Kg) * ipt.ct
            - (2.0 * bt2020Kr * (1.0 - bt2020Kr) / bt2020Kg) * ipt.cp
        let b = ipt.i + 2.0 * (1.0 - bt2020Kb) * ipt.ct
        return RGB(r: r, g: g, b: b)
    }

    /// Step 2: Official Dolby Vision Profile 5 `IPT-PQ-C2 -> LMS'` matrix.
    public static func iptPqC2ToLmsPq(_ ipt: IPT) -> LMS {
        LMS(
            l: ipt.i + 0.097569 * ipt.ct + 0.205226 * ipt.cp,
            m: ipt.i - 0.113880 * ipt.ct + 0.133217 * ipt.cp,
            s: ipt.i + 0.032615 * ipt.ct - 0.676890 * ipt.cp
        )
    }

    /// Step 3: Apply ST.2084 PQ EOTF per cone channel `(L', M', S') -> linear optical (L, M, S)`.
    public static func lmsPqToLinearLms(_ lmsPq: LMS) -> LMS {
        LMS(
            l: pqEotf(lmsPq.l),
            m: pqEotf(lmsPq.m),
            s: pqEotf(lmsPq.s)
        )
    }

    /// Step 4: D65 Hunt-Pointer-Estevez `LMS -> Linear Display P3` / `Linear Rec.709` matrix
    /// (unit row sums guarantee exact achromatic D65 gray-axis preservation).
    public static func linearLmsToRgb(
        _ lms: LMS,
        outputGamut: OutputGamut = .displayP3,
        scaleToReferenceWhite: Bool = true
    ) -> RGB {
        let r: Double
        let g: Double
        let b: Double
        switch outputGamut {
        case .rec709:
            r = 5.43254354 * lms.l - 4.67884778 * lms.m + 0.24630424 * lms.s
            g = -1.10515756 * lms.l + 2.31107418 * lms.m - 0.20591662 * lms.s
            b = 0.02810373 * lms.l - 0.19465099 * lms.m + 1.16654726 * lms.s
        case .displayP3:
            r = 4.27185296 * lms.l - 3.43787080 * lms.m + 0.16601784 * lms.s
            g = -0.88814381 * lms.l + 2.07904932 * lms.m - 0.19090551 * lms.s
            b = 0.03838056 * lms.l - 0.08984477 * lms.m + 1.05146421 * lms.s
        }
        let gain = scaleToReferenceWhite ? (pqPeakNits / referenceWhiteNits) : 1.0
        return RGB(r: r * gain, g: g * gain, b: b * gain)
    }

    /// Step 5a: Luminance-preserving soft gamut clamp and C1-smooth highlight knee roll-off
    /// into `[0, targetPeak]` preserving skin tones and neutral grays without harsh clipping.
    public static func toneMapHighlightKnee(
        _ linearRgb: RGB,
        outputGamut: OutputGamut = .displayP3,
        edrHeadroom: Double = 1.0,
        targetPeak: Double = 1.0
    ) -> RGB {
        var r = linearRgb.r.isFinite ? linearRgb.r : 0.0
        var g = linearRgb.g.isFinite ? linearRgb.g : 0.0
        var b = linearRgb.b.isFinite ? linearRgb.b : 0.0

        // Soft luminance-preserving gamut compression for any negative out-of-gamut component.
        let minCh = Swift.min(r, Swift.min(g, b))
        if minCh < 0.0 {
            let (wr, wg, wb): (Double, Double, Double) = (outputGamut == .rec709)
                ? (0.2126, 0.7152, 0.0722)
                : (0.22897456, 0.69173852, 0.07928691)
            let lum = Swift.max(wr * r + wg * g + wb * b, 0.0)
            let denom = Swift.max(lum - minCh, 1e-6)
            let t = clamp(lum / denom, min: 0.0, max: 1.0)
            r = lum + (r - lum) * t
            g = lum + (g - lum) * t
            b = lum + (b - lum) * t
        }
        r = Swift.max(r, 0.0)
        g = Swift.max(g, 0.0)
        b = Swift.max(b, 0.0)

        let safePeak = Swift.max(0.1, targetPeak.isFinite ? targetPeak : 1.0)
        let safeHeadroom = clamp(edrHeadroom, min: 1.0, max: 4.0)
        let baseKnee = clamp(0.72 + 0.06 * log2(safeHeadroom), min: 0.72, max: 0.84)
        let knee = Swift.min(baseKnee, safePeak * 0.90)

        let peak = Swift.max(r, Swift.max(g, b))
        if peak > knee && peak > 1e-6 {
            let head = Swift.max(0.05, safePeak - knee)
            let excess = peak - knee
            let mappedPeak = knee + head * (excess / (head + excess))
            let scale = mappedPeak / peak
            r *= scale
            g *= scale
            b *= scale
        }

        return RGB(r: r, g: g, b: b)
    }

    /// Step 5b: Encode linear RGB using Display P3 / sRGB OETF into `[0, 1]`.
    public static func encodeDisplayOetf(_ linearRgb: RGB) -> RGB {
        RGB(
            r: srgbOetf(linearRgb.r),
            g: srgbOetf(linearRgb.g),
            b: srgbOetf(linearRgb.b)
        )
    }

    /// Reconstructs display-ready RGB directly from normalized Dolby Vision Profile 5 `(I, Ct, Cp)`
    /// (`I in [0, 1]`, `Ct, Cp in [-0.5, 0.5]`) using Steps 2 -> 3 -> 4 -> 5.
    public static func reconstructFromIpt(
        _ ipt: IPT,
        outputGamut: OutputGamut = .displayP3,
        edrHeadroom: Double = 1.0,
        targetPeak: Double = 1.0,
        applyDisplayOetf: Bool = true
    ) -> RGB {
        let lmsPq = iptPqC2ToLmsPq(ipt)
        let linearLms = lmsPqToLinearLms(lmsPq)
        let linearRgb = linearLmsToRgb(linearLms, outputGamut: outputGamut, scaleToReferenceWhite: true)
        let mapped = toneMapHighlightKnee(
            linearRgb,
            outputGamut: outputGamut,
            edrHeadroom: edrHeadroom,
            targetPeak: targetPeak
        )
        return applyDisplayOetf ? encodeDisplayOetf(mapped) : mapped
    }

    /// ITU-R BT.2390-9 perceptual Hermite EETF tone mapping in PQ domain (1:1 with `marcoBt2390ToneMapBt2020ToLinear203`).
    /// Input: linear BT.2020 RGB normalized to `10,000 nits` (`1.0 == 10,000 nits`).
    /// Output: linear BT.2020 RGB normalized to BT.2408 diffuse white (`1.0 == 203 nits`,
    /// peak strictly bounded to `edrHeadroom`, preserving shadows and midtones with zero hard clipping).
    public static func bt2390ToneMapBt2020ToLinear203(
        _ linBt2020Norm: RGB,
        sourcePeakNits: Double = 1000.0,
        edrHeadroom: Double = 1.0
    ) -> RGB {
        let r = max(0.0, linBt2020Norm.r.isFinite ? linBt2020Norm.r : 0.0)
        let g = max(0.0, linBt2020Norm.g.isFinite ? linBt2020Norm.g : 0.0)
        let b = max(0.0, linBt2020Norm.b.isFinite ? linBt2020Norm.b : 0.0)
        let maxRgb = max(r, max(g, b))
        let lum = max(bt2020Kr * r + bt2020Kg * g + bt2020Kb * b, 0.0)
        let eLin = max(maxRgb, lum)
        guard eLin > 1e-7 else {
            return RGB(r: 0.0, g: 0.0, b: 0.0)
        }
        let safeHeadroom = clamp(edrHeadroom.isFinite ? edrHeadroom : 1.0, min: 1.0, max: 4.0)
        let safeTargetNits = clamp(referenceWhiteNits * safeHeadroom, min: 100.0, max: 4000.0)
        let safeSourceNits = max(clamp(sourcePeakNits.isFinite ? sourcePeakNits : 1000.0, min: 400.0, max: 10_000.0), safeTargetNits)
        if safeSourceNits <= safeTargetNits + 1.0 {
            let capNorm = safeTargetNits / pqPeakNits
            let scale = (eLin > capNorm) ? (capNorm / eLin) : 1.0
            let gain = scale * (pqPeakNits / referenceWhiteNits)
            return RGB(r: r * gain, g: g * gain, b: b * gain)
        }
        let srcPeakPq = pqOetf(safeSourceNits / pqPeakNits)
        let dstPeakPq = pqOetf(safeTargetNits / pqPeakNits)
        let maxLum = clamp(dstPeakPq / max(srcPeakPq, 1e-5), min: 0.1, max: 1.0)
        let ks = max(0.0, 1.5 * maxLum - 0.5)
        let e1 = clamp(pqOetf(clamp(eLin, min: 0.0, max: 1.0)) / max(srcPeakPq, 1e-5), min: 0.0, max: 1.0)
        let e2: Double
        if e1 >= ks {
            let span = max(1.0 - ks, 1e-5)
            let t = clamp((e1 - ks) / span, min: 0.0, max: 1.0)
            let t2 = t * t
            let t3 = t2 * t
            e2 = (2.0 * t3 - 3.0 * t2 + 1.0) * ks
                + (t3 - 2.0 * t2 + t) * span
                + (-2.0 * t3 + 3.0 * t2) * maxLum
        } else {
            e2 = e1
        }
        let mappedLinNorm = pqEotf(clamp(e2 * srcPeakPq, min: 0.0, max: 1.0))
        let scale = mappedLinNorm / max(eLin, 1e-7)
        let gain = scale * (pqPeakNits / referenceWhiteNits)
        return RGB(r: r * gain, g: g * gain, b: b * gain)
    }

    /// Full Steps 1 -> 5 pipeline matching `marcoMpvFragment` on OpenGLES `ra_gl` BGRA output.
    public static func reconstructFromRaGlRgb(
        _ rgb: RGB,
        colorLevels: ColorLevels = .full,
        outputGamut: OutputGamut = .displayP3,
        edrHeadroom: Double = 1.0,
        gammaMode: InputGammaMode = .linear,
        targetPeak: Double = 1.0,
        applyDisplayOetf: Bool = true
    ) -> RGB {
        let ipt = recoverIptFromBt2020Rgb(rgb, colorLevels: colorLevels, gammaMode: gammaMode)
        return reconstructFromIpt(
            ipt,
            outputGamut: outputGamut,
            edrHeadroom: edrHeadroom,
            targetPeak: targetPeak,
            applyDisplayOetf: applyDisplayOetf
        )
    }
}

// MARK: - HDR / Dolby Vision Metal Composite Decision

/// Target `CAMetalLayer.pixelFormat` resolved by `HdrCompositeDecision`.
public enum HdrMetalPixelFormatChoice: String, Equatable, Sendable {
    case bgra8Unorm
    case rgba16Float
}

/// Target `CAMetalLayer.colorspace` resolved by `HdrCompositeDecision`.
public enum HdrMetalColorSpaceChoice: String, Equatable, Sendable {
    case sRGB
    case displayP3
    case extendedLinearDisplayP3
    case itur2100PQ
}

/// Pure, UIKit-free input snapshot for resolving libmpv output targets, `CAMetalLayer`
/// configuration, and Metal shader uniforms as a single atomic source of truth.
public struct HdrCompositeInput: Equatable, Sendable {
    public let isDolbyVisionProfile5: Bool
    public let isNativeGpuNextActive: Bool
    public let isHdrSignal: Bool
    public let supportsEdr: Bool
    public let supportsDisplayP3: Bool
    public let hasHalfFloatPipeline: Bool
    public let preferredToneMapping: IosHdrToneMappingMode
    public let experimentalHdr10NativeEdr: Bool
    public let isThermallyConstrained: Bool

    public init(
        isDolbyVisionProfile5: Bool,
        isNativeGpuNextActive: Bool = false,
        isHdrSignal: Bool,
        supportsEdr: Bool,
        supportsDisplayP3: Bool,
        hasHalfFloatPipeline: Bool,
        preferredToneMapping: IosHdrToneMappingMode = .auto,
        experimentalHdr10NativeEdr: Bool = false,
        isThermallyConstrained: Bool = false
    ) {
        self.isDolbyVisionProfile5 = isDolbyVisionProfile5
        self.isNativeGpuNextActive = isNativeGpuNextActive
        self.isHdrSignal = isHdrSignal
        self.supportsEdr = supportsEdr
        self.supportsDisplayP3 = supportsDisplayP3
        self.hasHalfFloatPipeline = hasHalfFloatPipeline
        self.preferredToneMapping = preferredToneMapping
        self.experimentalHdr10NativeEdr = experimentalHdr10NativeEdr
        self.isThermallyConstrained = isThermallyConstrained
    }
}

/// Atomic single-source-of-truth decision pairing explicit libmpv color target properties,
/// `CAMetalLayer` pixel format/colorspace/EDR flags, and Metal shader uniforms derived
/// strictly from explicit `mpvTargetPrim` / `mpvTargetTrc` (never from `video-out-params`).
public struct HdrCompositeDecision: Equatable, Sendable {
    // Explicit libmpv color properties
    public let mpvTargetPrim: String
    public let mpvTargetTrc: String
    public let mpvToneMapping: String
    public let mpvGamutMappingMode: String
    public let mpvHdrComputePeak: String
    public let mpvTargetColorspaceHint: String

    // CAMetalLayer configuration
    public let pixelFormat: HdrMetalPixelFormatChoice
    public let colorSpace: HdrMetalColorSpaceChoice
    public let wantsExtendedDynamicRangeContent: Bool

    // Metal shader uniforms derived exclusively from explicit mpv targets
    public let shaderMode: Int32
    public let shaderOutputTransfer: Int32
    public let shaderGammaMode: Float
    public let shaderSourcePrimaries: Int32
    public let shaderOutputGamut: Int32

    public init(
        mpvTargetPrim: String,
        mpvTargetTrc: String,
        mpvToneMapping: String,
        mpvGamutMappingMode: String,
        mpvHdrComputePeak: String,
        mpvTargetColorspaceHint: String,
        pixelFormat: HdrMetalPixelFormatChoice,
        colorSpace: HdrMetalColorSpaceChoice,
        wantsExtendedDynamicRangeContent: Bool,
        shaderMode: Int32,
        shaderOutputTransfer: Int32,
        shaderGammaMode: Float,
        shaderSourcePrimaries: Int32,
        shaderOutputGamut: Int32
    ) {
        self.mpvTargetPrim = mpvTargetPrim
        self.mpvTargetTrc = mpvTargetTrc
        self.mpvToneMapping = mpvToneMapping
        self.mpvGamutMappingMode = mpvGamutMappingMode
        self.mpvHdrComputePeak = mpvHdrComputePeak
        self.mpvTargetColorspaceHint = mpvTargetColorspaceHint
        self.pixelFormat = pixelFormat
        self.colorSpace = colorSpace
        self.wantsExtendedDynamicRangeContent = wantsExtendedDynamicRangeContent
        self.shaderMode = shaderMode
        self.shaderOutputTransfer = shaderOutputTransfer
        self.shaderGammaMode = shaderGammaMode
        self.shaderSourcePrimaries = shaderSourcePrimaries
        self.shaderOutputGamut = shaderOutputGamut
    }

    /// Maps an explicit `target-trc` property value to `ColorUniforms.gammaMode`.
    /// Never fed from `video-out-params/gamma`.
    public static func shaderGammaMode(forExplicitTargetTrc targetTrc: String) -> Float {
        switch targetTrc.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "pq", "st2084", "smpte2084":
            return 1.0
        case "linear":
            return 2.0
        case "hlg", "arib-std-b67":
            return 3.0
        case "srgb", "bt.1886", "gamma2.2":
            return 0.0
        default:
            return 0.0
        }
    }

    /// Maps an explicit `target-prim` property value to `ColorUniforms.sourcePrimaries`.
    /// Never fed from `video-out-params/primaries`.
    public static func shaderSourcePrimaries(forExplicitTargetPrim targetPrim: String) -> Int32 {
        switch targetPrim.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "bt.2020":
            return 2
        case "display-p3", "dci-p3", "apple":
            return 1
        case "bt.709":
            return 0
        default:
            return 0
        }
    }

    public static func resolve(_ input: HdrCompositeInput) -> HdrCompositeDecision {
        let effectiveToneMapping: String
        if input.preferredToneMapping == .auto {
            effectiveToneMapping = input.isThermallyConstrained ? "hable" : "bt.2390"
        } else {
            effectiveToneMapping = input.preferredToneMapping.mpvToneMapping
        }

        // Case 1: Dolby Vision Profile 5 IPT-PQ-C2 custom Metal reconstruction (OpenGLES ra_gl).
        // On EDR displays, target `.extendedLinearDisplayP3` (1.0 == 203 nits BT.2408 diffuse white)
        // with ITU-R BT.2390-9 perceptual EETF bound to live `UIScreen.currentEDRHeadroom` rather than
        // un-tonemapped `.itur2100PQ` (which maps 100 nits -> 1.0 and hard-clips highlights above headroom).
        if input.isDolbyVisionProfile5 && !input.isNativeGpuNextActive {
            if input.supportsEdr && input.hasHalfFloatPipeline {
                return HdrCompositeDecision(
                    mpvTargetPrim: "auto",
                    mpvTargetTrc: "auto",
                    mpvToneMapping: "clip",
                    mpvGamutMappingMode: "clip",
                    mpvHdrComputePeak: "no",
                    mpvTargetColorspaceHint: "no",
                    pixelFormat: .rgba16Float,
                    colorSpace: .extendedLinearDisplayP3,
                    wantsExtendedDynamicRangeContent: true,
                    shaderMode: 1,
                    shaderOutputTransfer: 1,
                    shaderGammaMode: 2.0,
                    shaderSourcePrimaries: 2,
                    shaderOutputGamut: 1
                )
            }
            return HdrCompositeDecision(
                mpvTargetPrim: "auto",
                mpvTargetTrc: "auto",
                mpvToneMapping: "clip",
                mpvGamutMappingMode: "clip",
                mpvHdrComputePeak: "no",
                mpvTargetColorspaceHint: "no",
                pixelFormat: .bgra8Unorm,
                colorSpace: input.supportsDisplayP3 ? .displayP3 : .sRGB,
                wantsExtendedDynamicRangeContent: false,
                shaderMode: 1,
                shaderOutputTransfer: 0,
                shaderGammaMode: 2.0,
                shaderSourcePrimaries: 2,
                shaderOutputGamut: input.supportsDisplayP3 ? 1 : 0
            )
        }

        // Case 2: Non-DV5 HDR10/HLG with experimental native EDR enabled on EDR-capable hardware.
        if input.isHdrSignal
            && input.experimentalHdr10NativeEdr
            && input.supportsEdr
            && input.hasHalfFloatPipeline
        {
            let targetPrim = "bt.2020"
            let targetTrc = "pq"
            return HdrCompositeDecision(
                mpvTargetPrim: targetPrim,
                mpvTargetTrc: targetTrc,
                mpvToneMapping: "clip",
                mpvGamutMappingMode: "perceptual",
                mpvHdrComputePeak: "no",
                mpvTargetColorspaceHint: input.isNativeGpuNextActive ? "yes" : "no",
                pixelFormat: .rgba16Float,
                colorSpace: .extendedLinearDisplayP3,
                wantsExtendedDynamicRangeContent: true,
                shaderMode: 0,
                shaderOutputTransfer: 1,
                shaderGammaMode: Self.shaderGammaMode(forExplicitTargetTrc: targetTrc),
                shaderSourcePrimaries: Self.shaderSourcePrimaries(forExplicitTargetPrim: targetPrim),
                shaderOutputGamut: 1
            )
        }

        // Case 3: Default Non-DV5 HDR10/HLG (macOS-aligned BT.2390 / perceptual tone-mapping to display sRGB/P3) & SDR.
        let targetPrim = input.supportsDisplayP3 ? "display-p3" : "bt.709"
        let targetTrc = "srgb"
        return HdrCompositeDecision(
            mpvTargetPrim: targetPrim,
            mpvTargetTrc: targetTrc,
            mpvToneMapping: effectiveToneMapping,
            mpvGamutMappingMode: "perceptual",
            mpvHdrComputePeak: "no",
            mpvTargetColorspaceHint: "no",
            pixelFormat: .bgra8Unorm,
            colorSpace: input.supportsDisplayP3 ? .displayP3 : .sRGB,
            wantsExtendedDynamicRangeContent: false,
            shaderMode: 0,
            shaderOutputTransfer: 0,
            shaderGammaMode: Self.shaderGammaMode(forExplicitTargetTrc: targetTrc),
            shaderSourcePrimaries: Self.shaderSourcePrimaries(forExplicitTargetPrim: targetPrim),
            shaderOutputGamut: input.supportsDisplayP3 ? 1 : 0
        )
    }
}



