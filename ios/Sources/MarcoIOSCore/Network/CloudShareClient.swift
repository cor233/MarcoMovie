// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Unified 11-drive cloud share coordinator (Quark, UC, AliyunDrive, Baidu, 115,
/// Xunlei, Guangya, Tianyi, Yidong, 123Pan, and PikPak) supporting
/// anonymous public share directory listing, sibling subtitle matching, ad/promo filtering,
/// spec badge extraction, natural episode sorting, and provider-native playback resolution.
public final class CloudShareClient: @unchecked Sendable {
    public static let shared = CloudShareClient()

    public static let ucBrowserUA =
        "Mozilla/5.0 (Linux; U; Android 13; zh-CN; V2118A Build/TP1A.220624.014) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/100.0.4896.58 UCBrowser/15.5.8.1238 Mobile Safari/537.36"
    public static let ucMediaUA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) uc-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch"
    public static let baiduShareUA =
        "netdisk;12.24.6;V2118A;android-android;12;JSbridge4.4.0;jointBridge;1.1.0"
    public static let baiduMediaUA = "netdisk;P2SP;2.2.91.136;android-android;"
    public static let baiduInfoUA = "netdisk;P2SP;2.2.91.136;android-android"

    private static let ucDecoyMd5 = "ffc6341c056de41cf4ab95343d9c22fe"
    private static let baiduDlnaDevice = "73CED981D0F186D12BC18CAE1684FFD5|VSRCQTF6W"
    private static let playbackFolder115 = "MarcoMovie分享播放"

    private static let pageSize = 100
    private static let maxDirectories = 256
    private static let maxFiles = 20_000
    private static let maxResponseBytes = 4 * 1024 * 1024
    private static let mp3MinBytes: Int64 = 15 * 1024 * 1024

    private static let drive115Hosts: Set<String> = [
        "115.com",
        "www.115.com",
        "115cdn.com",
        "www.115cdn.com",
        "anxia.com",
        "www.anxia.com",
    ]

    private static let tempDirCacheTtlSeconds: TimeInterval = 600.0

    private let httpClient: ResilientHttpClient
    private let quarkClient: QuarkDriveClient
    private let aliClient: AliShareClient
    private let netdiskService: NetdiskService?
    private let ucApiBaseUrl: String
    private let baiduBaseUrl: String
    private let baiduMbdBaseUrl: String
    private let drive115ApiBaseUrl: String
    private let cacheLock = NSLock()
    private var ucTempDirCache: [String: (fid: String, expiresAt: Date)] = [:]
    private var baiduTempDirCache: [String: Date] = [:]

    public init(
        httpClient: ResilientHttpClient = .shared,
        quarkClient: QuarkDriveClient? = nil,
        aliClient: AliShareClient? = nil,
        netdiskService: NetdiskService? = nil,
        ucApiBaseUrl: String = "https://pc-api.uc.cn",
        baiduBaseUrl: String = "https://pan.baidu.com",
        baiduMbdBaseUrl: String = "https://mbd.baidu.com",
        drive115ApiBaseUrl: String = "https://webapi.115.com"
    ) {
        self.httpClient = httpClient
        self.quarkClient = quarkClient ?? QuarkDriveClient(httpClient: httpClient)
        self.aliClient = aliClient ?? AliShareClient(httpClient: httpClient)
        self.netdiskService = netdiskService
        self.ucApiBaseUrl = ucApiBaseUrl.hasSuffix("/") ? String(ucApiBaseUrl.dropLast()) : ucApiBaseUrl
        self.baiduBaseUrl = baiduBaseUrl.hasSuffix("/") ? String(baiduBaseUrl.dropLast()) : baiduBaseUrl
        self.baiduMbdBaseUrl = baiduMbdBaseUrl.hasSuffix("/") ? String(baiduMbdBaseUrl.dropLast()) : baiduMbdBaseUrl
        self.drive115ApiBaseUrl = drive115ApiBaseUrl.hasSuffix("/") ? String(drive115ApiBaseUrl.dropLast()) : drive115ApiBaseUrl
    }

    public convenience init(
        session: URLSession,
        quarkClient: QuarkDriveClient? = nil,
        aliClient: AliShareClient? = nil,
        netdiskService: NetdiskService? = nil,
        ucApiBaseUrl: String = "https://pc-api.uc.cn",
        baiduBaseUrl: String = "https://pan.baidu.com",
        baiduMbdBaseUrl: String = "https://mbd.baidu.com",
        drive115ApiBaseUrl: String = "https://webapi.115.com"
    ) {
        let client = ResilientHttpClient(session: session)
        self.init(
            httpClient: client,
            quarkClient: quarkClient ?? QuarkDriveClient(httpClient: client),
            aliClient: aliClient ?? AliShareClient(httpClient: client),
            netdiskService: netdiskService ?? NetdiskService(session: session),
            ucApiBaseUrl: ucApiBaseUrl,
            baiduBaseUrl: baiduBaseUrl,
            baiduMbdBaseUrl: baiduMbdBaseUrl,
            drive115ApiBaseUrl: drive115ApiBaseUrl
        )
    }

    /// Clears all in-memory temp-directory caches (Quark, UC, and Baidu).
    public func clearCaches() {
        cacheLock.lock()
        ucTempDirCache.removeAll()
        baiduTempDirCache.removeAll()
        cacheLock.unlock()
        quarkClient.clearCaches()
    }

    private static func credentialFingerprint(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 1. Unified 11-Drive Anonymous Share Listing

    public func listShare(
        rawUrl: String,
        cookieProvider: ((String) -> String?)? = nil
    ) async throws -> CloudShareListResult {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MarcoError.invalidFormat("网盘分享链接为空")
        }
        let normalized = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(trimmed)) ?? trimmed
        guard let provider = CloudShareUrlNormalizer.extendedCloudProviderForUrl(normalized) else {
            throw MarcoError.invalidFormat("不支持的网盘分享地址")
        }

        let rawResult: CloudShareListResult
        switch provider {
        case "quark":
            rawResult = try await quarkClient.listShare(shareUrl: normalized, cookieProvider: cookieProvider)
        case "ali":
            rawResult = try await aliClient.listShare(shareUrl: normalized, cookieProvider: cookieProvider)
        case "uc":
            let ucListing = try await listUcShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
            rawResult = ucListing.result
        case "baidu":
            let bdListing = try await listBaiduShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
            rawResult = bdListing.result
        case "115":
            rawResult = try await list115ShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "xunlei":
            rawResult = try await listXunleiShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "guangya":
            rawResult = try await listGuangyaShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "tianyi":
            rawResult = try await listTianyiShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "yidong":
            rawResult = try await listYidongShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "pan123":
            rawResult = try await listPan123ShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        case "pikpak":
            rawResult = try await listPikpakShareInternal(shareUrl: normalized, cookieProvider: cookieProvider)
        default:
            throw MarcoError.unsupportedSite("暂不支持该网盘类型：\(provider)")
        }

        return Self.postProcessListResult(rawResult)
    }

    // MARK: - 2. Convert Listing To Episodes

    public func toEpisodes(_ result: CloudShareListResult) -> [CmsEpisode] {
        let processed = Self.postProcessListResult(result)
        let files = processed.files
        guard !files.isEmpty else { return [] }

        let useMultiVersionSpecSuffix = files.count <= 8
            && files.allSatisfy { Self.extractEpisodeOrderKey(from: $0.fileName) == nil }

        var usedNames: [String: Int] = [:]
        return files.map { entry in
            var displayName = Self.cleanDisplayEpisodeName(
                entry.fileName,
                specTags: useMultiVersionSpecSuffix ? entry.specTags : [],
                isSpecial: entry.isSpecial
            )
            let count = usedNames[displayName, default: 0] + 1
            usedNames[displayName] = count
            if count > 1 {
                if !entry.directoryPath.isEmpty {
                    let folderLeaf = entry.directoryPath.split(separator: "/").last.map(String.init) ?? ""
                    if !folderLeaf.isEmpty && !displayName.contains(folderLeaf) {
                        displayName = "\(folderLeaf) · \(displayName)"
                    } else {
                        displayName = "\(displayName) (\(count))"
                    }
                } else {
                    displayName = "\(displayName) (\(count))"
                }
            }

            return CmsEpisode(
                name: displayName,
                url: entry.playUrl.isEmpty ? entry.shareUrl : entry.playUrl,
                headers: [:],
                originalFileName: entry.fileName,
                directoryPath: entry.directoryPath,
                nameIsGenerated: false,
                subtitleUrls: entry.subtitleUrls,
                containerHint: (entry.fileName as NSString).pathExtension.lowercased()
            )
        }
    }

    // MARK: - 3. Unified 11-Drive Playback Resolution

    /// Picks the target video file from a cloud share listing:
    /// 1) exact `preferredFid` match (matching `fid` or `shareFidToken` for 115),
    /// 2) episode hint extracted from `rawUrl` query parameters (`name`/`ep`/`title`/`episode`/`file`),
    /// 3) first valid non-ad video file after `postProcessListResult` sorting.
    public static func selectPlaybackFile(
        from result: CloudShareListResult,
        preferredFid: String,
        rawUrl: String
    ) -> CloudShareFileEntry? {
        let processed = postProcessListResult(result)
        let pool = processed.files.isEmpty ? result.files : processed.files
        guard !pool.isEmpty else { return nil }

        let cleanFid = preferredFid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFid.isEmpty {
            if let exact = pool.first(where: { $0.fid == cleanFid || $0.shareFidToken == cleanFid }) {
                return exact
            }
            if let rawExact = result.files.first(where: { $0.fid == cleanFid || $0.shareFidToken == cleanFid }) {
                return rawExact
            }
        }

        let hint = extractEpisodeHint(from: rawUrl)
        if !hint.isEmpty {
            let lowerHint = hint.lowercased()
            if let exactName = pool.first(where: { $0.fileName.lowercased() == lowerHint }) {
                return exactName
            }
            if let containsName = pool.first(where: { entry in
                let lowerFile = entry.fileName.lowercased()
                let stem = (lowerFile as NSString).deletingPathExtension
                return lowerFile.contains(lowerHint) || (!stem.isEmpty && lowerHint.contains(stem))
            }) {
                return containsName
            }
            if let hintKey = extractEpisodeOrderKey(from: hint) {
                if let byEp = pool.first(where: { entry in
                    guard let ek = extractEpisodeOrderKey(from: entry.fileName) else { return false }
                    return ek.season == hintKey.season && ek.episode == hintKey.episode
                }) {
                    return byEp
                }
                if let byEpOnly = pool.first(where: { entry in
                    extractEpisodeOrderKey(from: entry.fileName)?.episode == hintKey.episode
                }) {
                    return byEpOnly
                }
            }
        }

        return pool.first
    }

    private static func extractEpisodeHint(from rawUrl: String) -> String {
        var trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmshare://") {
            trimmed = String(trimmed.dropFirst("mmshare://".count))
        } else if lower.hasPrefix("push://") {
            trimmed = String(trimmed.dropFirst("push://".count))
        }
        guard let comps = URLComponents(string: trimmed),
              let items = comps.queryItems
        else {
            return ""
        }
        let hintKeys = ["name", "ep", "episode", "title", "file", "filename"]
        for key in hintKeys {
            if let val = items.first(where: { $0.name.lowercased() == key })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty
            {
                return val
            }
        }
        return ""
    }

    public func resolvePlayback(
        rawUrl: String,
        storage: IOSStorageManager?,
        preferredQuality: String = "auto"
    ) async throws -> ResolvedPlayback {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let provider = CloudShareUrlNormalizer.extendedCloudProviderForUrl(trimmed) else {
            throw MarcoError.invalidFormat("无法识别的网盘播放链接")
        }

        switch provider {
        case "quark":
            let cookie = storage?.netdiskCredential(for: "quark") ?? ""
            guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: cookie) else {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "quark",
                    message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
                )
            }
            let parsed = QuarkDriveClient.parseShareUrl(trimmed)
            var resolvedShareUrl = trimmed
            var resolvedFid = parsed?.fid ?? ""
            var resolvedPdirFid = parsed?.initialPdirFid ?? "0"
            var resolvedPasscode = parsed?.passcode ?? ""
            if resolvedFid.isEmpty {
                let rawListing = try await quarkClient.listShare(
                    shareUrl: trimmed,
                    cookieProvider: { key in storage?.netdiskCredential(for: key) },
                    anonymousFirst: true
                )
                let listing = Self.postProcessListResult(rawListing)
                guard let picked = Self.selectPlaybackFile(
                    from: listing,
                    preferredFid: "",
                    rawUrl: trimmed
                ) else {
                    throw MarcoError.networkFailure("夸克分享中未找到可播放视频文件")
                }
                resolvedFid = picked.fid
                if !picked.parentDirId.isEmpty {
                    resolvedPdirFid = picked.parentDirId
                }
                if !picked.playUrl.isEmpty {
                    resolvedShareUrl = picked.playUrl
                } else if !picked.shareUrl.isEmpty {
                    resolvedShareUrl = picked.shareUrl
                } else if let norm = parsed?.normalizedShareUrl, !norm.isEmpty {
                    resolvedShareUrl = norm
                }
                if resolvedPasscode.isEmpty && !picked.passcode.isEmpty {
                    resolvedPasscode = picked.passcode
                }
            }
            return try await quarkClient.resolvePlayback(
                shareUrl: resolvedShareUrl,
                fid: resolvedFid,
                pdirFid: resolvedPdirFid,
                passcode: resolvedPasscode,
                cookie: cookie,
                preferredQuality: preferredQuality,
                onCookieRotated: { rotated in
                    if let storage = storage {
                        try? storage.setNetdiskCredential(rotated, for: "quark")
                    }
                }
            )

        case "ali":
            let cred = storage?.netdiskCredential(for: "ali") ?? ""
            guard NetdiskSessionValidator.isUsable(driveKey: "ali", credential: cred) else {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "ali",
                    message: "请先在「设置 -> 4K 网盘账号」登录我的阿狸（阿里云盘）"
                )
            }
            let parsed = AliShareClient.parseShareUrl(trimmed)
            var resolvedShareUrl = parsed?.normalizedShareUrl ?? trimmed
            var resolvedFid = parsed?.fid ?? ""
            var resolvedPasscode = parsed?.passcode ?? ""
            if resolvedFid.isEmpty {
                let listing = try await listShare(
                    rawUrl: trimmed,
                    cookieProvider: { key in storage?.netdiskCredential(for: key) }
                )
                guard let picked = Self.selectPlaybackFile(
                    from: listing,
                    preferredFid: "",
                    rawUrl: trimmed
                ) else {
                    throw MarcoError.networkFailure("阿里云盘分享中未找到可播放视频文件")
                }
                resolvedFid = picked.fid
                if !picked.shareUrl.isEmpty {
                    resolvedShareUrl = picked.shareUrl
                }
                if resolvedPasscode.isEmpty && !picked.passcode.isEmpty {
                    resolvedPasscode = picked.passcode
                }
            }
            return try await aliClient.resolvePlayback(
                shareUrl: resolvedShareUrl,
                fid: resolvedFid,
                passcode: resolvedPasscode,
                refreshToken: cred,
                preferredQuality: preferredQuality,
                onTokenRotated: { rotated in
                    if let storage = storage {
                        try? storage.setNetdiskCredential(rotated, for: "ali")
                    }
                }
            )

        case "uc":
            return try await resolveUcPlayback(rawUrl: trimmed, storage: storage)

        case "baidu":
            return try await resolveBaiduPlayback(rawUrl: trimmed, storage: storage)

        case "115":
            return try await resolve115Playback(rawUrl: trimmed, storage: storage)

        case "xunlei":
            return try await resolveXunleiPlayback(rawUrl: trimmed, storage: storage)

        case "guangya":
            return try await resolveGuangyaPlayback(rawUrl: trimmed, storage: storage)

        case "tianyi":
            return try await resolveTianyiPlayback(rawUrl: trimmed, storage: storage)

        case "yidong":
            return try await resolveYidongPlayback(rawUrl: trimmed, storage: storage)

        case "pan123":
            return try await resolvePan123Playback(rawUrl: trimmed, storage: storage)

        case "pikpak":
            return try await resolvePikpakPlayback(rawUrl: trimmed, storage: storage)

        default:
            throw MarcoError.unsupportedSite("暂不支持该网盘类型：\(provider)")
        }
    }

    // MARK: - 3B. Unified Companion Subtitle Download Resolution

    internal static func makeExternalSubtitleTrack(
        url: URL,
        fileName: String,
        titleHint: String?,
        headers: [String: String]
    ) -> ExternalSubtitleTrack {
        let cleanFile = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHint = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let supportedFormats: Set<String> = ["srt", "ass", "ssa", "vtt", "sub", "sup"]
        let formatCandidates: [String] = [
            (cleanFile as NSString).pathExtension.lowercased(),
            (cleanHint as NSString).pathExtension.lowercased(),
            url.pathExtension.lowercased(),
        ]
        let format = formatCandidates.first(where: { supportedFormats.contains($0) }) ?? ""

        let probe = "\(cleanFile) \(cleanHint)".lowercased()
        let language: String = {
            if probe.contains("双语") || probe.contains("bilingual")
                || probe.contains("chs&eng") || probe.contains("cht&eng")
                || probe.contains("chs.eng") || probe.contains("cht.eng")
                || probe.contains("zh-en") || probe.contains("中英")
            {
                return "双语"
            }
            if probe.contains("简体") || probe.contains("简中") || probe.contains("chs")
                || probe.contains("zh-hans") || probe.contains("zh-cn") || probe.contains(".sc.")
                || probe.hasSuffix(".sc") || probe.contains("gb")
            {
                return "zh-Hans"
            }
            if probe.contains("繁体") || probe.contains("繁中") || probe.contains("cht")
                || probe.contains("zh-hant") || probe.contains("zh-tw") || probe.contains(".tc.")
                || probe.hasSuffix(".tc") || probe.contains("big5")
            {
                return "zh-Hant"
            }
            if probe.contains("中字") || probe.contains("中文") || probe.contains(".chi")
                || probe.contains(".zho") || probe.contains(".zh")
            {
                return "zh"
            }
            if probe.contains("english") || probe.contains(".eng") || probe.contains(".en.") || probe.hasSuffix(".en") {
                return "en"
            }
            if probe.contains("日语") || probe.contains("日文") || probe.contains(".jpn") || probe.contains(".jap") || probe.contains(".ja.") {
                return "ja"
            }
            if probe.contains("韩语") || probe.contains("韩文") || probe.contains(".kor") || probe.contains(".ko.") {
                return "ko"
            }
            return ""
        }()

        let title: String = {
            if !cleanHint.isEmpty { return cleanHint }
            if !cleanFile.isEmpty { return cleanFile }
            let last = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            return last.isEmpty ? "外挂字幕" : last
        }()

        return ExternalSubtitleTrack(
            title: title,
            language: language,
            format: format,
            url: url.absoluteString,
            headers: headers,
            isDefault: false,
            allowInvalidCert: false
        )
    }

    private static func extractSubtitleFileNameHint(from rawUrl: String, titleHint: String?) -> String {
        let fromQuery = extractEpisodeHint(from: rawUrl)
        if !fromQuery.isEmpty { return fromQuery }
        if let hint = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return hint
        }
        if let url = URL(string: rawUrl) {
            let last = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !last.isEmpty && last != "/" { return last }
        }
        return ""
    }

    private static func selectSubtitleFile(
        from result: CloudShareListResult,
        preferredFid: String,
        rawUrl: String,
        titleHint: String?
    ) -> CloudShareFileEntry? {
        let pool = result.subtitles
        let cleanFid = preferredFid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFid.isEmpty {
            if let exact = pool.first(where: { $0.fid == cleanFid || $0.shareFidToken == cleanFid }) {
                return exact
            }
            if let inFiles = result.files.first(where: { $0.fid == cleanFid || $0.shareFidToken == cleanFid }) {
                return inFiles
            }
        }
        let hint = extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
        if !hint.isEmpty {
            let lowerHint = hint.lowercased()
            if let exactName = pool.first(where: { $0.fileName.lowercased() == lowerHint }) {
                return exactName
            }
            if let containsName = pool.first(where: { $0.fileName.lowercased().contains(lowerHint) }) {
                return containsName
            }
        }
        return pool.first
    }

    public func resolveSubtitleDownload(
        rawUrl: String,
        titleHint: String? = nil,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Already a direct HTTP(S) subtitle link (not a share page or custom mm* scheme)
        if !NetdiskShareResolver.isSharePageOrCustomScheme(trimmed),
           let directUrl = Self.validMediaUrl(trimmed)
        {
            var headers: [String: String] = [:]
            if let driveKey = NetdiskShareResolver.detectDriveKey(for: trimmed),
               let storage = storage
            {
                let cred = storage.netdiskCredential(for: driveKey)
                if NetdiskSessionValidator.isUsable(driveKey: driveKey, credential: cred),
                   let policy = NetdiskShareResolver.buildPolicy(driveKey: driveKey, credential: cred)
                {
                    headers = policy.headers(for: directUrl)
                }
            }
            let fileName = Self.extractSubtitleFileNameHint(from: trimmed, titleHint: titleHint)
            return Self.makeExternalSubtitleTrack(
                url: directUrl,
                fileName: fileName,
                titleHint: titleHint,
                headers: headers
            )
        }

        let provider = CloudShareUrlNormalizer.extendedCloudProviderForUrl(trimmed)
            ?? NetdiskShareResolver.detectDriveKey(for: trimmed)
        guard let provider = provider else {
            return nil
        }

        switch provider {
        case "quark":
            let cookie = storage?.netdiskCredential(for: "quark") ?? ""
            guard NetdiskSessionValidator.isUsable(driveKey: "quark", credential: cookie) else {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "quark",
                    message: "请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）"
                )
            }
            let parsed = QuarkDriveClient.parseShareUrl(trimmed)
            let fileHint = (titleHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? (titleHint ?? "")
                : (parsed?.fileName ?? Self.extractEpisodeHint(from: trimmed))
            return try await quarkClient.resolveSubtitleDownload(
                shareUrl: trimmed,
                fid: parsed?.fid ?? "",
                pdirFid: parsed?.initialPdirFid ?? "0",
                passcode: parsed?.passcode ?? "",
                stokenHint: parsed?.stoken ?? "",
                shareFidTokenHint: parsed?.shareFidToken ?? "",
                fileNameHint: fileHint,
                cookie: cookie,
                onCookieRotated: { rotated in
                    if let storage = storage {
                        try? storage.setNetdiskCredential(rotated, for: "quark")
                    }
                }
            )

        case "uc":
            return try await resolveUcSubtitleDownload(rawUrl: trimmed, titleHint: titleHint, storage: storage)

        case "baidu":
            return try await resolveBaiduSubtitleDownload(rawUrl: trimmed, titleHint: titleHint, storage: storage)

        case "ali":
            let cred = storage?.netdiskCredential(for: "ali") ?? ""
            guard NetdiskSessionValidator.isUsable(driveKey: "ali", credential: cred) else {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "ali",
                    message: "请先在「设置 -> 4K 网盘账号」登录我的阿狸（阿里云盘）"
                )
            }
            let parsed = AliShareClient.parseShareUrl(trimmed)
            var resolvedShareUrl = parsed?.normalizedShareUrl ?? trimmed
            var resolvedFid = parsed?.fid ?? ""
            var resolvedPasscode = parsed?.passcode ?? ""
            var resolvedFileName = Self.extractSubtitleFileNameHint(from: trimmed, titleHint: titleHint)
            if resolvedFid.isEmpty {
                let listing = try await aliClient.listShare(
                    shareUrl: trimmed,
                    cookieProvider: { key in storage?.netdiskCredential(for: key) }
                )
                guard let picked = Self.selectSubtitleFile(
                    from: listing,
                    preferredFid: "",
                    rawUrl: trimmed,
                    titleHint: titleHint
                ) else {
                    return nil
                }
                resolvedFid = picked.fid
                if !picked.shareUrl.isEmpty { resolvedShareUrl = picked.shareUrl }
                if resolvedPasscode.isEmpty && !picked.passcode.isEmpty { resolvedPasscode = picked.passcode }
                if !picked.fileName.isEmpty { resolvedFileName = picked.fileName }
            }
            let playback = try await aliClient.resolvePlayback(
                shareUrl: resolvedShareUrl,
                fid: resolvedFid,
                passcode: resolvedPasscode,
                refreshToken: cred,
                preferredQuality: "auto",
                onTokenRotated: { rotated in
                    if let storage = storage {
                        try? storage.setNetdiskCredential(rotated, for: "ali")
                    }
                }
            )
            return Self.makeExternalSubtitleTrack(
                url: playback.playableUrl,
                fileName: resolvedFileName,
                titleHint: titleHint,
                headers: playback.headers
            )

        case "115":
            return try await resolve115SubtitleDownload(rawUrl: trimmed, titleHint: titleHint, storage: storage)

        case "xunlei", "guangya", "tianyi", "yidong", "pan123", "pikpak":
            return try await resolveExtendedSubtitleDownload(
                provider: provider,
                rawUrl: trimmed,
                titleHint: titleHint,
                storage: storage
            )

        default:
            return nil
        }
    }

    private func resolve115SubtitleDownload(
        rawUrl: String,
        titleHint: String?,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        let rawCred = storage?.netdiskCredential(for: "115") ?? ""
        let cookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "115", credential: rawCred)
        guard NetdiskSessionValidator.isUsable(driveKey: "115", credential: cookie) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "115",
                message: "请先在「设置 -> 4K 网盘账号」登录我的 115（115 网盘）"
            )
        }
        let parsed = try parse115Descriptor(rawUrl)
        let headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://115.com",
            "Referer": "https://115.com/",
            "Accept": "application/json, text/plain, */*",
            "Cookie": cookie,
        ]
        let dlHeaders: [String: String] = [
            "Cookie": cookie,
            "Origin": "https://115.com",
            "Referer": "https://115.com/",
            "User-Agent": NetdiskService.desktopChromeUA,
        ]
        let fileNameHint = Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
        if !parsed.fid.isEmpty,
           let directUrl = try await try115DownloadOrVideo(pickCode: parsed.fid, headers: headers)
        {
            return Self.makeExternalSubtitleTrack(
                url: directUrl,
                fileName: fileNameHint,
                titleHint: titleHint,
                headers: dlHeaders
            )
        }
        let listing = try await list115ShareInternal(
            shareUrl: parsed.normalizedShareUrl,
            cookieProvider: { _ in cookie }
        )
        guard let file = Self.selectSubtitleFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl,
            titleHint: titleHint
        ) else {
            return nil
        }
        if let directUrl = try await try115DownloadOrVideo(pickCode: file.fid, headers: headers) {
            return Self.makeExternalSubtitleTrack(
                url: directUrl,
                fileName: file.fileName,
                titleHint: titleHint,
                headers: dlHeaders
            )
        }
        let targetCid = try await ensure115PlaybackFolder(headers: headers)
        let receiveFileId = !file.shareFidToken.isEmpty ? file.shareFidToken : file.fid
        let receiveUrl = try buildUrl(base: drive115ApiBaseUrl, path: "/share/receive", query: [:])
        let formBody = Self.formEncode([
            "share_code": parsed.shareCode,
            "receive_code": parsed.passcode,
            "file_id": receiveFileId,
            "cid": targetCid,
        ])
        let (receiveObj, _) = try await sendJsonRequest(
            url: receiveUrl,
            method: "POST",
            headers: headers.merging(["Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"]) { _, new in new },
            rawBody: Data(formBody.utf8),
            driveKey: "115"
        )
        try check115AuthPayload(receiveObj)

        let listOwnedUrl = try buildUrl(
            base: drive115ApiBaseUrl,
            path: "/files",
            query: [
                "aid": "1",
                "cid": targetCid,
                "o": "user_ptime",
                "asc": "0",
                "offset": "0",
                "limit": "100",
                "show_dir": "0",
                "format": "json",
            ]
        )
        let (ownedObj, _) = try await sendJsonRequest(url: listOwnedUrl, method: "GET", headers: headers, driveKey: "115")
        try check115AuthPayload(ownedObj)
        let ownedRows = (ownedObj["data"] as? [[String: Any]]) ?? []
        let matchedRow = ownedRows.first(where: {
            (!file.sha1.isEmpty && Self.str($0["sha"]).lowercased() == file.sha1.lowercased())
                || Self.str($0["n"]) == file.fileName
        }) ?? ownedRows.first

        if let ownedPickCode = matchedRow.map({ Self.str($0["pc"]) }),
           !ownedPickCode.isEmpty,
           let resolvedUrl = try await try115DownloadOrVideo(pickCode: ownedPickCode, headers: headers)
        {
            return Self.makeExternalSubtitleTrack(
                url: resolvedUrl,
                fileName: file.fileName,
                titleHint: titleHint,
                headers: dlHeaders
            )
        }
        return nil
    }

    private func resolveExtendedSubtitleDownload(
        provider: String,
        rawUrl: String,
        titleHint: String?,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        let rawCred = storage?.netdiskCredential(for: provider) ?? ""
        if provider != "pan123" {
            guard NetdiskSessionValidator.isUsable(driveKey: provider, credential: rawCred) else {
                let displayName = NetdiskProvider.fromKey(provider)?.displayName ?? provider
                throw MarcoError.netdiskAuthRequired(
                    driveKey: provider,
                    message: "请先在「设置 -> 4K 网盘账号」登录\(displayName)"
                )
            }
        }

        switch provider {
        case "xunlei":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "xunlei", defaultSharePrefix: "https://pan.xunlei.com/s/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://pan.xunlei.com",
                "Referer": "https://pan.xunlei.com/",
                "Accept": "application/json",
            ]
            Self.applyCredentialHeaders(driveKey: "xunlei", rawCredential: rawCred, into: &headers)
            var targetFid = parsed.fid
            var targetName = Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
            if targetFid.isEmpty {
                let listing = try await listXunleiShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
                guard let picked = Self.selectSubtitleFile(from: listing, preferredFid: "", rawUrl: rawUrl, titleHint: titleHint) else {
                    return nil
                }
                targetFid = picked.fid
                targetName = picked.fileName
            }
            let fileUrl = try buildUrl(base: "https://api-pan.xunlei.com", path: "/drive/v1/files/\(targetFid)", query: [:])
            let (fileObj, _) = try await sendJsonRequest(url: fileUrl, method: "GET", headers: headers, driveKey: "xunlei")
            guard let dlUrl = Self.extractDirectLinkFromDriveFile(fileObj) else { return nil }
            return Self.makeExternalSubtitleTrack(url: dlUrl, fileName: targetName, titleHint: titleHint, headers: headers)

        case "guangya":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "guangya", defaultSharePrefix: "https://pan.guangyapan.com/s/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://pan.guangyapan.com",
                "Referer": "https://pan.guangyapan.com/",
                "Accept": "application/json",
                "Content-Type": "application/json",
            ]
            Self.applyCredentialHeaders(driveKey: "guangya", rawCredential: rawCred, into: &headers)
            var targetFid = parsed.fid
            var targetName = Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
            if targetFid.isEmpty {
                let listing = try await listGuangyaShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
                guard let picked = Self.selectSubtitleFile(from: listing, preferredFid: "", rawUrl: rawUrl, titleHint: titleHint) else {
                    return nil
                }
                targetFid = picked.fid
                targetName = picked.fileName
            }
            let dlUrl = try buildUrl(base: "https://pan.guangyapan.com", path: "/api/v1/share/download", query: [:])
            let (respObj, _) = try await sendJsonRequest(
                url: dlUrl,
                method: "POST",
                headers: headers,
                jsonBody: ["share_code": parsed.shareCode, "file_id": targetFid, "pwd": parsed.passcode],
                driveKey: "guangya"
            )
            let dataObj = (respObj["data"] as? [String: Any]) ?? respObj
            guard let mediaUrl = Self.validMediaUrl(Self.str(dataObj["download_url"] ?? dataObj["url"])) else { return nil }
            return Self.makeExternalSubtitleTrack(
                url: mediaUrl,
                fileName: targetName,
                titleHint: titleHint,
                headers: headers.filter { $0.key.lowercased() != "content-type" }
            )

        case "tianyi":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "tianyi", defaultSharePrefix: "https://cloud.189.cn/t/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://cloud.189.cn",
                "Referer": "https://cloud.189.cn/",
                "Accept": "application/json;charset=UTF-8",
            ]
            Self.applyCredentialHeaders(driveKey: "tianyi", rawCredential: rawCred, into: &headers)
            let listing = try await listTianyiShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
            guard let file = Self.selectSubtitleFile(from: listing, preferredFid: parsed.fid, rawUrl: rawUrl, titleHint: titleHint) else {
                return nil
            }
            var dlQuery: [String: String] = ["fileId": file.fid, "dt": "1"]
            if !file.shareFidToken.isEmpty { dlQuery["shareId"] = file.shareFidToken }
            let dlUrl = try buildUrl(base: "https://cloud.189.cn", path: "/api/open/file/getFileDownloadUrl.action", query: dlQuery)
            let (dlObj, _) = try await sendJsonRequest(url: dlUrl, method: "GET", headers: headers, driveKey: "tianyi")
            guard let mediaUrl = Self.validMediaUrl(Self.str(dlObj["fileDownloadUrl"])) else { return nil }
            return Self.makeExternalSubtitleTrack(url: mediaUrl, fileName: file.fileName, titleHint: titleHint, headers: headers)

        case "yidong":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "yidong", defaultSharePrefix: "https://caiyun.139.com/w/i/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://caiyun.139.com",
                "Referer": "https://caiyun.139.com/",
                "Accept": "application/json, text/plain, */*",
                "Content-Type": "application/json;charset=UTF-8",
            ]
            Self.applyCredentialHeaders(driveKey: "yidong", rawCredential: rawCred, into: &headers)
            var targetFid = parsed.fid
            var targetName = Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
            if targetFid.isEmpty {
                let listing = try await listYidongShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
                guard let picked = Self.selectSubtitleFile(from: listing, preferredFid: "", rawUrl: rawUrl, titleHint: titleHint) else {
                    return nil
                }
                targetFid = picked.fid
                targetName = picked.fileName
            }
            let dlUrl = try buildUrl(
                base: "https://share-kd-njs.yun.139.com",
                path: "/yun-share/richlifeApp/devapp/IOutLink/dlFromOutLinkV3",
                query: [:]
            )
            let payload: [String: Any] = [
                "dlFromOutLinkReqV3": [
                    "linkID": parsed.shareCode,
                    "account": "",
                    "coIDLst": ["item": [targetFid]],
                    "passwd": parsed.passcode,
                ],
                "commonAccountInfo": ["account": "", "accountType": 1],
            ]
            let (respObj, _) = try await sendJsonRequest(url: dlUrl, method: "POST", headers: headers, jsonBody: payload, driveKey: "yidong")
            let dataObj = (respObj["data"] as? [String: Any]) ?? respObj
            guard let mediaUrl = Self.validMediaUrl(Self.str(dataObj["redrUrl"] ?? dataObj["cdnUrl"] ?? dataObj["url"])) else { return nil }
            return Self.makeExternalSubtitleTrack(
                url: mediaUrl,
                fileName: targetName,
                titleHint: titleHint,
                headers: headers.filter { $0.key.lowercased() != "content-type" }
            )

        case "pan123":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "pan123", defaultSharePrefix: "https://www.123pan.com/s/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://www.123pan.com",
                "Referer": "https://www.123pan.com/",
                "Accept": "application/json",
                "Content-Type": "application/json",
                "Platform": "web",
                "App-Version": "3",
            ]
            if !rawCred.isEmpty {
                Self.applyCredentialHeaders(driveKey: "pan123", rawCredential: rawCred, into: &headers)
            }
            let listing = try await listPan123ShareInternal(
                shareUrl: parsed.normalizedShareUrl,
                cookieProvider: { _ in rawCred.isEmpty ? nil : rawCred }
            )
            guard let file = Self.selectSubtitleFile(from: listing, preferredFid: parsed.fid, rawUrl: rawUrl, titleHint: titleHint) else {
                return nil
            }
            let dlUrl = try buildUrl(base: "https://www.123pan.com", path: "/b/api/share/download/info", query: [:])
            let fileIdValue: Any = Int64(file.fid) ?? file.fid
            let (respObj, _) = try await sendJsonRequest(
                url: dlUrl,
                method: "POST",
                headers: headers,
                jsonBody: [
                    "ShareKey": parsed.shareCode,
                    "FileID": fileIdValue,
                    "S3KeyFlag": file.shareFidToken,
                    "Size": file.size,
                    "Etag": file.sha1,
                ],
                driveKey: rawCred.isEmpty ? nil : "pan123"
            )
            let dataObj = (respObj["data"] as? [String: Any]) ?? [:]
            var rawDownload = Self.str(dataObj["DownloadURL"] ?? dataObj["DownloadUrl"])
            if let comps = URLComponents(string: rawDownload),
               let paramsB64 = comps.queryItems?.first(where: { $0.name == "params" })?.value,
               let decodedData = Data(base64Encoded: paramsB64),
               let decodedStr = String(data: decodedData, encoding: .utf8),
               decodedStr.lowercased().hasPrefix("http")
            {
                rawDownload = decodedStr
            }
            guard let mediaUrl = Self.validMediaUrl(rawDownload) else { return nil }
            return Self.makeExternalSubtitleTrack(
                url: mediaUrl,
                fileName: file.fileName,
                titleHint: titleHint,
                headers: ["User-Agent": NetdiskService.desktopChromeUA, "Referer": "https://www.123pan.com/"]
            )

        case "pikpak":
            let parsed = try parseGenericShareDescriptor(rawUrl, provider: "pikpak", defaultSharePrefix: "https://mypikpak.com/s/")
            var headers: [String: String] = [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Origin": "https://mypikpak.com",
                "Referer": "https://mypikpak.com/",
                "Accept": "application/json",
            ]
            let cleanCred = NetdiskSessionValidator.extractCleanCredential(driveKey: "pikpak", credential: rawCred)
            if !cleanCred.lowercased().hasPrefix("bearer ") && !cleanCred.contains("=") {
                if let authUrl = try? buildUrl(base: "https://user.mypikpak.com", path: "/v1/auth/token", query: [:]),
                   let (tokenObj, _) = try? await sendJsonRequest(
                       url: authUrl,
                       method: "POST",
                       headers: headers.merging(["Content-Type": "application/json"]) { _, new in new },
                       jsonBody: ["grant_type": "refresh_token", "refresh_token": cleanCred]
                   ),
                   let accessToken = (tokenObj["access_token"] as? String), !accessToken.isEmpty
                {
                    headers["Authorization"] = "Bearer \(accessToken)"
                } else {
                    headers["Authorization"] = "Bearer \(cleanCred)"
                }
            } else {
                Self.applyCredentialHeaders(driveKey: "pikpak", rawCredential: rawCred, into: &headers)
            }
            var targetFid = parsed.fid
            var targetName = Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
            if targetFid.isEmpty {
                let listing = try await listPikpakShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
                guard let picked = Self.selectSubtitleFile(from: listing, preferredFid: "", rawUrl: rawUrl, titleHint: titleHint) else {
                    return nil
                }
                targetFid = picked.fid
                targetName = picked.fileName
            }
            let fileUrl = try buildUrl(base: "https://api-drive.mypikpak.com", path: "/drive/v1/files/\(targetFid)", query: [:])
            let (fileObj, _) = try await sendJsonRequest(url: fileUrl, method: "GET", headers: headers, driveKey: "pikpak")
            guard let mediaUrl = Self.extractDirectLinkFromDriveFile(fileObj) else { return nil }
            return Self.makeExternalSubtitleTrack(
                url: mediaUrl,
                fileName: targetName,
                titleHint: titleHint,
                headers: ["User-Agent": NetdiskService.desktopChromeUA, "Referer": "https://mypikpak.com/"]
            )

        default:
            return nil
        }
    }

    // MARK: - UC Public / Dual-Mode Listing & Guest/Authed Resolution

    private struct UcShareContext {
        let pwdId: String
        let passcode: String
        let stoken: String
        let result: CloudShareListResult
    }

    private final class UcCookieState: @unchecked Sendable {
        var cookie: String?
        init(_ cookie: String?) { self.cookie = cookie }
    }

    private static func isUcAuthExpiredPayload(code: Int?, status: Int?, message: String) -> Bool {
        if status == 401 { return true }
        if let c = code, [31001, 31002, 40100, 40101, 41001].contains(c) { return true }
        let lower = message.lowercased()
        return lower.contains("未登录")
            || lower.contains("登录失效")
            || lower.contains("登录已过期")
            || lower.contains("unauthorized")
            || lower.contains("invalid token")
    }

    private func sendUcShareJsonRequest(
        url: URL,
        method: String,
        jsonBody: [String: Any]? = nil,
        cookieState: UcCookieState
    ) async throws -> ([String: Any], HTTPURLResponse) {
        let bodyData = try jsonBody.map { try JSONSerialization.data(withJSONObject: $0) }
        var didStripStaleCookie = false
        var didTransientRetry = false

        while true {
            try Task.checkCancellation()
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = method
            req.setValue(Self.ucBrowserUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://drive.uc.cn/", forHTTPHeaderField: "Referer")
            req.setValue("https://drive.uc.cn", forHTTPHeaderField: "Origin")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bodyData = bodyData {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData
            }
            let sentCookie: String? = {
                guard let raw = cookieState.cookie?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty
                else { return nil }
                return raw
            }()
            if let sentCookie = sentCookie {
                req.setValue(sentCookie, forHTTPHeaderField: "Cookie")
            }

            let data: Data
            let http: HTTPURLResponse
            do {
                let response = try await httpClient.send(req, followRedirects: false)
                data = response.0
                http = response.1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if !didTransientRetry {
                    didTransientRetry = true
                    try await Task.sleep(nanoseconds: 350_000_000)
                    continue
                }
                throw MarcoError.networkFailure("UC 接口临时网络波动（\(error.localizedDescription)），请稍后重试")
            }

            guard data.count <= Self.maxResponseBytes else {
                throw MarcoError.networkFailure("网盘响应内容过大")
            }
            let parsedObj = data.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = parsedObj.flatMap { Self.optInt($0["code"]) }
            let status = parsedObj.flatMap { Self.optInt($0["status"]) }
            let msg = parsedObj.map { Self.str($0["message"] ?? $0["msg"]) } ?? ""

            // Dual-mode stale-cookie recovery: strip stale UC Cookie and silently retry anonymously once
            if sentCookie != nil,
               !didStripStaleCookie,
               (http.statusCode == 401 || Self.isUcAuthExpiredPayload(code: code, status: status, message: msg))
            {
                cookieState.cookie = nil
                didStripStaleCookie = true
                continue
            }

            // Transient rate-limit / 5xx single retry after 0.35s backoff
            if http.statusCode == 429 || (500...599).contains(http.statusCode) {
                if !didTransientRetry {
                    didTransientRetry = true
                    try await Task.sleep(nanoseconds: 350_000_000)
                    continue
                }
                throw MarcoError.networkFailure("UC 接口临时限流或网络波动（HTTP \(http.statusCode)），请稍后重试")
            }

            if http.statusCode == 404 {
                throw MarcoError.networkFailure("原 UC 分享链接已取消或已失效")
            }
            if http.statusCode == 403 {
                throw MarcoError.networkFailure("UC 接口访问受限（HTTP 403），请稍后重试")
            }
            if http.statusCode == 401 {
                throw MarcoError.networkFailure("UC 接口访问受限或需要登录验证（HTTP 401），请稍后重试")
            }
            guard (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("UC 接口临时错误（HTTP \(http.statusCode)），请稍后重试")
            }
            guard let obj = parsedObj else {
                throw MarcoError.invalidFormat("网盘服务没有返回有效 JSON 数据")
            }
            try checkUcPayload(obj)
            return (obj, http)
        }
    }

    private func listUcShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)? = nil
    ) async throws -> UcShareContext {
        let parsed = try parseUcDescriptor(shareUrl)
        let initialCookie: String? = {
            guard let raw = cookieProvider?("uc") else { return nil }
            let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "uc", credential: raw)
            return clean.isEmpty ? nil : clean
        }()
        let cookieState = UcCookieState(initialCookie)

        let tokenUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/share/sharepage/token",
            query: ucCommonQuery()
        )
        let (tokenObj, _) = try await sendUcShareJsonRequest(
            url: tokenUrl,
            method: "POST",
            jsonBody: ["pwd_id": parsed.pwdId, "passcode": parsed.passcode],
            cookieState: cookieState
        )
        let stoken = Self.str((tokenObj["data"] as? [String: Any])?["stoken"])
        guard !stoken.isEmpty else {
            throw MarcoError.networkFailure("UC 分享未返回访问凭据")
        }

        var walked = try await walkUcShare(
            parsed: parsed,
            stoken: stoken,
            rootId: parsed.initialPdirFid,
            cookieProvider: cookieProvider,
            cookieState: cookieState
        )
        if walked.files.isEmpty && parsed.initialPdirFid != "0" {
            walked = try await walkUcShare(
                parsed: parsed,
                stoken: stoken,
                rootId: "0",
                cookieProvider: cookieProvider,
                cookieState: cookieState
            )
        }
        if walked.files.isEmpty && walked.archiveSeen {
            throw MarcoError.unsupported("原 UC 分享内仅含压缩包，暂无可直播视频")
        }

        let listResult = CloudShareListResult(
            provider: "uc",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: walked.shareTitle,
            files: walked.files,
            subtitles: walked.subtitles
        )
        return UcShareContext(pwdId: parsed.pwdId, passcode: parsed.passcode, stoken: stoken, result: listResult)
    }

    private func walkUcShare(
        parsed: UcDescriptor,
        stoken: String,
        rootId: String,
        cookieProvider: ((String) -> String?)? = nil,
        cookieState: UcCookieState? = nil
    ) async throws -> (files: [CloudShareFileEntry], subtitles: [CloudShareFileEntry], shareTitle: String, archiveSeen: Bool) {
        let effectiveCookieState: UcCookieState = {
            if let existing = cookieState { return existing }
            guard let raw = cookieProvider?("uc") else { return UcCookieState(nil) }
            let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "uc", credential: raw)
            return UcCookieState(clean.isEmpty ? nil : clean)
        }()

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var shareTitle = ""
        var archiveSeen = false
        var pending: [(id: String, path: String)] = [(rootId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories {
                throw MarcoError.networkFailure("UC 分享目录过多，请打开更具体的分享目录")
            }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            var fetched = 0
            var pageFingerprints = Set<String>()

            for page in 1...200 {
                try Task.checkCancellation()
                var query = ucCommonQuery()
                query["pwd_id"] = parsed.pwdId
                query["stoken"] = stoken
                query["pdir_fid"] = dir.id
                query["force"] = "0"
                query["_page"] = "\(page)"
                query["_size"] = "\(Self.pageSize)"
                query["_fetch_banner"] = "0"
                query["_fetch_share"] = (dir.id == rootId && page == 1) ? "1" : "0"
                query["_fetch_total"] = "1"
                query["_sort"] = "file_type:asc,file_name:asc"

                let detailUrl = try buildUrl(
                    base: ucApiBaseUrl,
                    path: "/1/clouddrive/share/sharepage/detail",
                    query: query
                )
                let (detailObj, _) = try await sendUcShareJsonRequest(
                    url: detailUrl,
                    method: "GET",
                    cookieState: effectiveCookieState
                )
                guard let dataObj = detailObj["data"] as? [String: Any],
                      let rows = dataObj["list"] as? [[String: Any]]
                else {
                    throw MarcoError.invalidFormat("UC 分享目录响应无效")
                }
                if shareTitle.isEmpty, let shareMeta = dataObj["share"] as? [String: Any] {
                    shareTitle = Self.str(shareMeta["title"])
                }

                if !rows.isEmpty {
                    let fingerprint = rows.map { Self.str($0["fid"]) }.joined(separator: "|")
                    if !pageFingerprints.insert(fingerprint).inserted {
                        throw MarcoError.networkFailure("UC 分享分页重复，无法完整读取目录")
                    }
                }

                for row in rows {
                    let fid = Self.str(row["fid"])
                    let name = Self.str(row["file_name"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"
                    let isDir = ((row["dir"] as? Bool) == true) || (Self.optInt(row["file_type"]) == 0)
                    let size = Self.int64Val(row["size"])
                    let ext = (name as NSString).pathExtension.lowercased()
                    let fileToken = Self.str(row["share_fid_token"])

                    if isDir {
                        if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                            pending.append((fid, fullPath))
                        }
                    } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "uc",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        files.append(CloudShareFileEntry(
                            provider: "uc",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: fileToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "uc",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "uc",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: fileToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: subUri
                        ))
                    } else if QuarkDriveClient.archiveExtensions.contains(ext) {
                        archiveSeen = true
                    }
                }

                fetched += rows.count
                if files.count > Self.maxFiles {
                    throw MarcoError.networkFailure("UC 分享视频过多，请打开更具体的分享目录")
                }
                let total = Self.intVal((detailObj["metadata"] as? [String: Any])?["_total"])
                if rows.isEmpty || (total > 0 && fetched >= total) || (total <= 0 && rows.count < Self.pageSize) {
                    break
                }
                if page == 200 {
                    throw MarcoError.networkFailure("UC 分享分页没有继续返回内容")
                }
            }
        }
        return (files, subtitles, shareTitle, archiveSeen)
    }

    private func ucTempAccountCacheKey(cookies: [String: String]) -> String {
        if let pus = cookies["__pus"], !pus.isEmpty {
            return "uc_pus:\(Self.credentialFingerprint(pus))"
        }
        return "uc_ck:\(Self.credentialFingerprint(Self.formatCookieMap(cookies)))"
    }

    private func invalidateUcTempDirCache(cookies: [String: String]) {
        let key = ucTempAccountCacheKey(cookies: cookies)
        cacheLock.lock()
        ucTempDirCache.removeValue(forKey: key)
        cacheLock.unlock()
    }

    private func ensureUcTempDirectory(
        cookies: inout [String: String]
    ) async throws -> (fid: String, fromCache: Bool) {
        let acctKey = ucTempAccountCacheKey(cookies: cookies)
        let now = Date()
        cacheLock.lock()
        let cached = ucTempDirCache[acctKey]
        if let entry = cached, now < entry.expiresAt, !entry.fid.isEmpty {
            cacheLock.unlock()
            return (entry.fid, true)
        }
        if cached != nil {
            ucTempDirCache.removeValue(forKey: acctKey)
        }
        cacheLock.unlock()

        func cacheResult(_ fid: String) -> (fid: String, fromCache: Bool) {
            let expiry = Date().addingTimeInterval(Self.tempDirCacheTtlSeconds)
            cacheLock.lock()
            ucTempDirCache[acctKey] = (fid: fid, expiresAt: expiry)
            cacheLock.unlock()
            return (fid, false)
        }

        let headers: [String: String] = [
            "User-Agent": Self.ucMediaUA,
            "Referer": "https://drive.uc.cn/",
            "Origin": "https://drive.uc.cn",
            "Accept": "application/json",
            "Cookie": Self.formatCookieMap(cookies),
        ]

        for page in 1...20 {
            try Task.checkCancellation()
            let sortUrl = try buildUrl(
                base: ucApiBaseUrl,
                path: "/1/clouddrive/file/sort",
                query: [
                    "pdir_fid": "0",
                    "_page": "\(page)",
                    "_size": "100",
                    "_fetch_total": "1",
                    "_fetch_sub_dirs": "0",
                    "_sort": "file_type:asc,updated_at:desc",
                    "pr": "UCBrowser",
                    "fr": "pc",
                ]
            )
            let (respObj, http) = try await sendJsonRequest(
                url: sortUrl,
                method: "GET",
                headers: headers,
                driveKey: "uc"
            )
            try checkUcPayload(respObj)
            for (k, v) in Self.extractSetCookies(from: http) where (k == "__pus" || k == "__puus") && !v.isEmpty {
                cookies[k] = v
            }
            let rows = ((respObj["data"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
            for row in rows {
                let isDir = ((row["dir"] as? Bool) == true) || (Self.optInt(row["file_type"]) == 0)
                if isDir && Self.str(row["file_name"]) == "0000temp" {
                    let fid = Self.str(row["fid"])
                    if !fid.isEmpty {
                        return cacheResult(fid)
                    }
                }
            }
            if rows.count < 100 { break }
        }

        let createUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/file",
            query: ["pr": "UCBrowser", "fr": "pc"]
        )
        let (createObj, createHttp) = try await sendJsonRequest(
            url: createUrl,
            method: "POST",
            headers: headers.merging([
                "Content-Type": "application/json",
                "Cookie": Self.formatCookieMap(cookies),
            ]) { _, new in new },
            jsonBody: [
                "pdir_fid": "0",
                "file_name": "0000temp",
                "dir_path": "",
                "dir_init_lock": false,
            ],
            driveKey: "uc"
        )
        try checkUcPayload(createObj)
        for (k, v) in Self.extractSetCookies(from: createHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
            cookies[k] = v
        }
        let newFid = Self.str((createObj["data"] as? [String: Any])?["fid"])
        guard !newFid.isEmpty else {
            throw MarcoError.networkFailure("创建 UC 临时转存目录 0000temp 失败")
        }
        return cacheResult(newFid)
    }

    private static func isUcQuotaExceeded(code: Int?, message: String) -> Bool {
        if let c = code, c == 31003 || c == 41016 { return true }
        let lower = message.lowercased()
        return lower.contains("capacity")
            || lower.contains("space")
            || lower.contains("quota")
            || lower.contains("空间不足")
            || lower.contains("容量不足")
    }

    private static func extractUcSavedFid(from data: Any?) -> String {
        guard let dict = data as? [String: Any] else { return "" }
        if let saveAs = dict["save_as"] as? [String: Any],
           let fids = saveAs["save_as_top_fids"] as? [Any],
           let first = fids.first
        {
            let fid = str(first)
            if !fid.isEmpty { return fid }
        }
        if let taskResp = dict["task_resp"] as? [String: Any] {
            return extractUcSavedFid(from: taskResp["data"])
        }
        return ""
    }

    @discardableResult
    private func cleanOldestUcTempFiles(
        tempDirFid: String,
        cookies: inout [String: String],
        maxDeleteCount: Int = 20
    ) async -> Int {
        guard let listUrl = try? buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/file/sort",
            query: [
                "pdir_fid": tempDirFid,
                "_page": "1",
                "_size": "100",
                "_fetch_total": "1",
                "_fetch_sub_dirs": "0",
                "_sort": "updated_at:asc",
                "pr": "UCBrowser",
                "fr": "pc",
            ]
        ) else {
            return 0
        }
        let baseHeaders: [String: String] = [
            "User-Agent": Self.ucMediaUA,
            "Referer": "https://drive.uc.cn/",
            "Origin": "https://drive.uc.cn",
            "Accept": "application/json",
            "Cookie": Self.formatCookieMap(cookies),
        ]
        guard let (listObj, listHttp) = try? await sendJsonRequest(
            url: listUrl,
            method: "GET",
            headers: baseHeaders,
            driveKey: "uc"
        ) else {
            return 0
        }
        for (k, v) in Self.extractSetCookies(from: listHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
            cookies[k] = v
        }
        let rows = ((listObj["data"] as? [String: Any])?["list"] as? [[String: Any]]) ?? []
        let candidateFids = rows.compactMap { row -> String? in
            let fid = Self.str(row["fid"])
            return fid.isEmpty ? nil : fid
        }.prefix(max(1, maxDeleteCount))
        let fidsToDelete = Array(candidateFids)
        guard !fidsToDelete.isEmpty,
              let deleteUrl = try? buildUrl(
                  base: ucApiBaseUrl,
                  path: "/1/clouddrive/file/delete",
                  query: ["pr": "UCBrowser", "fr": "pc"]
              )
        else {
            return 0
        }
        _ = try? await sendJsonRequest(
            url: deleteUrl,
            method: "POST",
            headers: baseHeaders.merging([
                "Content-Type": "application/json",
                "Cookie": Self.formatCookieMap(cookies),
            ]) { _, new in new },
            jsonBody: [
                "action_type": 2,
                "filelist": fidsToDelete,
                "exclude_fids": [],
            ],
            driveKey: "uc"
        )
        return fidsToDelete.count
    }

    private enum UcSaveAttemptOutcome {
        case saved(String)
        case quotaExceeded
    }

    private func attemptUcSaveFileToTemp(
        file: CloudShareFileEntry,
        ctx: UcShareContext,
        toPdirFid: String,
        cookies: inout [String: String]
    ) async throws -> UcSaveAttemptOutcome {
        let saveUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/share/sharepage/save",
            query: ["pr": "UCBrowser", "fr": "pc"]
        )
        let (saveObj, saveHttp) = try await sendJsonRequest(
            url: saveUrl,
            method: "POST",
            headers: [
                "User-Agent": Self.ucMediaUA,
                "Referer": "https://drive.uc.cn/",
                "Origin": "https://drive.uc.cn",
                "Accept": "application/json",
                "Content-Type": "application/json",
                "Cookie": Self.formatCookieMap(cookies),
            ],
            jsonBody: [
                "fid_list": [file.fid],
                "fid_token_list": [file.shareFidToken],
                "to_pdir_fid": toPdirFid,
                "pwd_id": ctx.pwdId,
                "stoken": ctx.stoken,
                "pdir_fid": file.parentDirId.isEmpty ? "0" : file.parentDirId,
                "scene": "link",
            ],
            driveKey: "uc"
        )
        for (k, v) in Self.extractSetCookies(from: saveHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
            cookies[k] = v
        }
        let code = Self.optInt(saveObj["code"])
        let msg = Self.str(saveObj["message"] ?? saveObj["msg"])
        if Self.isUcQuotaExceeded(code: code, message: msg) {
            return .quotaExceeded
        }
        try checkUcPayload(saveObj)

        var ownedFid = Self.extractUcSavedFid(from: saveObj["data"])
        let taskId = Self.str((saveObj["data"] as? [String: Any])?["task_id"])
        if ownedFid.isEmpty && !taskId.isEmpty {
            for retryIdx in 0..<10 {
                try Task.checkCancellation()
                let taskUrl = try buildUrl(
                    base: ucApiBaseUrl,
                    path: "/1/clouddrive/task",
                    query: [
                        "task_id": taskId,
                        "retry_index": "\(retryIdx)",
                        "pr": "UCBrowser",
                        "fr": "pc",
                    ]
                )
                let (taskObj, taskHttp) = try await sendJsonRequest(
                    url: taskUrl,
                    method: "GET",
                    headers: [
                        "User-Agent": Self.ucMediaUA,
                        "Referer": "https://drive.uc.cn/",
                        "Origin": "https://drive.uc.cn",
                        "Accept": "application/json",
                        "Cookie": Self.formatCookieMap(cookies),
                    ],
                    driveKey: "uc"
                )
                for (k, v) in Self.extractSetCookies(from: taskHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
                    cookies[k] = v
                }
                let taskCode = Self.optInt(taskObj["code"])
                let taskMsg = Self.str(taskObj["message"] ?? taskObj["msg"])
                if Self.isUcQuotaExceeded(code: taskCode, message: taskMsg) {
                    return .quotaExceeded
                }
                try checkUcPayload(taskObj)
                ownedFid = Self.extractUcSavedFid(from: taskObj["data"])
                if !ownedFid.isEmpty { break }
                let tData = (taskObj["data"] as? [String: Any]) ?? [:]
                let status = Self.optInt(tData["status"])
                if status != 0 && status != 1 { break }
                if retryIdx < 9 {
                    try await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        guard !ownedFid.isEmpty else {
            throw MarcoError.networkFailure("UC 分享转存尚未完成")
        }
        return .saved(ownedFid)
    }

    private func saveUcFileToTempWithRecovery(
        file: CloudShareFileEntry,
        ctx: UcShareContext,
        cookies: inout [String: String]
    ) async throws -> String {
        var (tempDirFid, fromCache) = try await ensureUcTempDirectory(cookies: &cookies)
        var retriedTempDir = false
        var cleanedQuotaOnce = false

        while true {
            do {
                switch try await attemptUcSaveFileToTemp(
                    file: file,
                    ctx: ctx,
                    toPdirFid: tempDirFid,
                    cookies: &cookies
                ) {
                case .saved(let savedFid):
                    return savedFid
                case .quotaExceeded:
                    if !cleanedQuotaOnce {
                        cleanedQuotaOnce = true
                        let deleted = await cleanOldestUcTempFiles(tempDirFid: tempDirFid, cookies: &cookies)
                        if deleted > 0 {
                            continue
                        }
                    }
                    throw MarcoError.networkFailure("UC 网盘空间不足，请清理 0000temp 目录后重试")
                }
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                if fromCache && !retriedTempDir {
                    retriedTempDir = true
                    fromCache = false
                    invalidateUcTempDirCache(cookies: cookies)
                    let refreshed = try await ensureUcTempDirectory(cookies: &cookies)
                    tempDirFid = refreshed.fid
                    continue
                }
                throw error
            }
        }
    }

    private func refreshUcTvTokenInternal(
        refreshToken: String,
        deviceId: String
    ) async throws -> NetdiskService.UcDualCredential {
        if let svc = netdiskService {
            return try await svc.refreshUcTvToken(refreshToken: refreshToken, deviceId: deviceId)
        }
        guard let tokenUrl = NetdiskService.buildUcTvTokenExchangeUrl() else {
            throw MarcoError.invalidFormat("无法构造 UC TV 令牌刷新地址")
        }
        let effectiveDeviceId = deviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? NetdiskService.generateUcTvDeviceId()
            : deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyObj = NetdiskService.buildUcTvTokenRequestBody(
            deviceId: effectiveDeviceId,
            refreshToken: refreshToken
        )
        var req = URLRequest(url: tokenUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue(NetdiskService.ucTvUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        let (data, http, _) = try await httpClient.send(req, followRedirects: false)
        guard (200...299).contains(http.statusCode) else {
            throw MarcoError.networkFailure("UC TV 令牌刷新失败（HTTP \(http.statusCode)）")
        }
        return try NetdiskService.parseUcTvTokenExchangeResponse(
            data: data,
            deviceId: effectiveDeviceId,
            fallbackRefreshToken: refreshToken
        )
    }

    private func refreshAndPersistUcTvToken(
        ucDual: inout NetdiskService.UcDualCredential,
        storage: IOSStorageManager?
    ) async throws -> Bool {
        let refresh = ucDual.tvRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refresh.isEmpty else { return false }
        var deviceId = ucDual.tvDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        if deviceId.isEmpty {
            deviceId = NetdiskService.generateUcTvDeviceId()
            ucDual.tvDeviceId = deviceId
        }
        let refreshed = try await refreshUcTvTokenInternal(refreshToken: refresh, deviceId: deviceId)
        ucDual.tvAccessToken = refreshed.tvAccessToken
        if !refreshed.tvRefreshToken.isEmpty {
            ucDual.tvRefreshToken = refreshed.tvRefreshToken
        }
        if !refreshed.tvDeviceId.isEmpty {
            ucDual.tvDeviceId = refreshed.tvDeviceId
        }
        if refreshed.tvExpiresAtMs > 0 {
            ucDual.tvExpiresAtMs = refreshed.tvExpiresAtMs
        }
        if !refreshed.tvRawTokenJson.isEmpty {
            ucDual.tvRawTokenJson = refreshed.tvRawTokenJson
        }
        if let storage = storage {
            let existing = storage.netdiskCredential(for: "uc")
            let merged = NetdiskService.mergeUcDualCredential(
                existing: existing,
                tvAccessToken: ucDual.tvAccessToken,
                tvRefreshToken: ucDual.tvRefreshToken,
                tvDeviceId: ucDual.tvDeviceId,
                tvExpiresAtMs: ucDual.tvExpiresAtMs,
                tvRawTokenJson: ucDual.tvRawTokenJson
            )
            try? storage.setNetdiskCredential(merged, for: "uc")
        }
        return !ucDual.tvAccessToken.isEmpty
    }

    private func requestUcTvFile(
        method: String,
        fid: String,
        ucDual: inout NetdiskService.UcDualCredential,
        storage: IOSStorageManager?
    ) async throws -> [String: Any] {
        if ucDual.tvDeviceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ucDual.tvDeviceId = NetdiskService.generateUcTvDeviceId()
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var didRefresh = false
        if ucDual.tvAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (ucDual.tvExpiresAtMs > 0 && ucDual.tvExpiresAtMs <= nowMs + 60_000)
        {
            didRefresh = (try? await refreshAndPersistUcTvToken(ucDual: &ucDual, storage: storage)) ?? false
        }

        for attempt in 0..<2 {
            try Task.checkCancellation()
            let deviceId = ucDual.tvDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
            let accessToken = ucDual.tvAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let signed = NetdiskService.buildUcTvSignedHeaders(
                method: "GET",
                pathname: "/file",
                deviceId: deviceId
            )
            let queryItems: [URLQueryItem] = [
                URLQueryItem(name: "method", value: method),
                URLQueryItem(name: "group_by", value: "source"),
                URLQueryItem(name: "fid", value: fid),
                URLQueryItem(name: "resolution", value: "low,normal,high,super,2k,4k"),
                URLQueryItem(name: "support", value: "dolby_vision"),
                URLQueryItem(name: "req_id", value: signed.reqId),
                URLQueryItem(name: "access_token", value: accessToken),
                URLQueryItem(name: "app_ver", value: NetdiskService.ucTvAppVer),
                URLQueryItem(name: "device_id", value: deviceId),
                URLQueryItem(name: "device_brand", value: "Xiaomi"),
                URLQueryItem(name: "platform", value: "tv"),
                URLQueryItem(name: "device_name", value: "M2004J7AC"),
                URLQueryItem(name: "device_model", value: "M2004J7AC"),
                URLQueryItem(name: "build_device", value: "M2004J7AC"),
                URLQueryItem(name: "build_product", value: "M2004J7AC"),
                URLQueryItem(name: "device_gpu", value: "Adreno (TM) 550"),
                URLQueryItem(name: "activity_rect", value: "{}"),
                URLQueryItem(name: "channel", value: NetdiskService.ucTvChannel),
            ]
            guard let url = NetdiskService.buildUcTvOpenApiUrl(pathname: "/file", queryItems: queryItems) else {
                throw MarcoError.invalidFormat("无法构造 UC TV 文件接口地址")
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = "GET"
            for (k, v) in signed.headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            let (data, http, _) = try await httpClient.send(req, followRedirects: false)
            guard data.count <= Self.maxResponseBytes else {
                throw MarcoError.networkFailure("UC TV 响应内容过大")
            }
            let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let status = parsed.flatMap { Self.optInt($0["status"]) }
            let errno = parsed.flatMap { Self.optInt($0["errno"] ?? $0["code"]) }
            let errInfo = parsed.map { Self.str($0["error_info"] ?? $0["message"] ?? $0["msg"]) } ?? ""
            let isTokenExpired = http.statusCode == 401
                || (status == -1 && errno == 10001)
                || errno == 10001
                || errInfo.lowercased().contains("access_token")
                || errInfo.lowercased().contains("invalid token")
                || errInfo.contains("过期")

            if isTokenExpired && attempt == 0 && !didRefresh {
                didRefresh = true
                if try await refreshAndPersistUcTvToken(ucDual: &ucDual, storage: storage) {
                    continue
                }
            }
            guard (200...299).contains(http.statusCode), let obj = parsed else {
                throw MarcoError.networkFailure("UC TV 文件接口请求失败（HTTP \(http.statusCode)）")
            }
            if let st = status, st != 0 && st != 200 {
                throw MarcoError.networkFailure("UC TV 文件接口返回错误（status=\(st), errno=\(errno ?? -1)）")
            }
            return obj
        }
        throw MarcoError.networkFailure("UC TV 文件接口重试失败")
    }

    private static func extractUcTvDownloadUrl(from payload: [String: Any]) -> URL? {
        if let dataObj = payload["data"] as? [String: Any] {
            if let direct = validMediaUrl(str(dataObj["download_url"] ?? dataObj["url"])) {
                return direct
            }
            if let list = dataObj["list"] as? [[String: Any]], let first = list.first,
               let direct = validMediaUrl(str(first["download_url"] ?? first["url"]))
            {
                return direct
            }
        }
        if let dataArr = payload["data"] as? [[String: Any]], let first = dataArr.first,
           let direct = validMediaUrl(str(first["download_url"] ?? first["url"]))
        {
            return direct
        }
        return validMediaUrl(str(payload["download_url"]))
    }

    private static func extractUcTvBestStreamingVariant(from payload: [String: Any]) -> (url: URL, badge: String)? {
        guard let dataObj = payload["data"] as? [String: Any] else { return nil }
        let rankMap: [String: Int] = ["4k": 6, "2k": 5, "super": 4, "high": 3, "low": 2, "normal": 1]
        let badgeMap: [String: String] = ["4k": "4K HDR", "2k": "2K", "super": "1080P", "high": "720P", "low": "标清", "normal": "流畅"]

        let rawRows: [[String: Any]] = (dataObj["video_info"] as? [[String: Any]])
            ?? (dataObj["video_list"] as? [[String: Any]])
            ?? []
        var variants: [(rank: Int, height: Int, size: Int64, badge: String, url: URL)] = []
        for row in rawRows {
            if (row["available"] as? Bool) == false { continue }
            let nested = (row["video_info"] as? [String: Any]) ?? row
            if (nested["available"] as? Bool) == false { continue }
            guard let streamUrl = validMediaUrl(str(nested["url"] ?? row["url"])) else { continue }
            let res = str(row["resolution"] ?? nested["resolution"]).lowercased()
            let height = intVal(nested["height"] ?? row["height"])
            let size = int64Val(nested["size"] ?? row["size"])
            let rank = rankMap[res] ?? (height > 0 ? height / 360 : 1)
            let badge = badgeMap[res] ?? (height > 0 ? "\(height)P" : "UC TV")
            variants.append((rank: rank, height: height, size: size, badge: badge, url: streamUrl))
        }
        variants.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            if lhs.height != rhs.height { return lhs.height > rhs.height }
            return lhs.size > rhs.size
        }
        if let best = variants.first {
            return (url: best.url, badge: best.badge)
        }
        return nil
    }

    private func refreshUcPcCookiesIfNeeded(
        cookies: inout [String: String],
        forceConfigRefresh: Bool
    ) async throws {
        guard forceConfigRefresh || cookies["__puus"] == nil else { return }
        if forceConfigRefresh && cookies["__pus"] != nil {
            cookies.removeValue(forKey: "__puus")
        }
        let cfgUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/config",
            query: ["pr": "UCBrowser", "fr": "pc"]
        )
        let (cfgObj, cfgHttp) = try await sendJsonRequest(
            url: cfgUrl,
            method: "GET",
            headers: [
                "User-Agent": Self.ucMediaUA,
                "Referer": "https://drive.uc.cn/",
                "Origin": "https://drive.uc.cn",
                "Accept": "application/json",
                "Cookie": Self.formatCookieMap(cookies),
            ],
            driveKey: "uc"
        )
        try checkUcPayload(cfgObj)
        for (k, v) in Self.extractSetCookies(from: cfgHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
            cookies[k] = v
        }
    }

    private func tryResolveUcTvOpenApi(
        file: CloudShareFileEntry,
        ctx: UcShareContext,
        ucDual initialDual: NetdiskService.UcDualCredential,
        storage: IOSStorageManager?,
        allowStreamingFallback: Bool
    ) async throws -> (url: URL, headers: [String: String], kernelLabel: String, badge: String)? {
        var ucDual = initialDual
        var cookies = NetdiskSessionValidator.parseCookiePairs(ucDual.pcCookie)
            .filter { $0.key == "__pus" || $0.key == "__puus" }
        guard !cookies.isEmpty, ucDual.hasTvToken else { return nil }

        try await refreshUcPcCookiesIfNeeded(cookies: &cookies, forceConfigRefresh: false)
        let savedFid = try await saveUcFileToTempWithRecovery(file: file, ctx: ctx, cookies: &cookies)

        let tvHeaders = ["User-Agent": NetdiskService.ucTvUserAgent]
        do {
            let dlObj = try await requestUcTvFile(
                method: "download",
                fid: savedFid,
                ucDual: &ucDual,
                storage: storage
            )
            if let dlUrl = Self.extractUcTvDownloadUrl(from: dlObj) {
                let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
                return (
                    url: dlUrl,
                    headers: tvHeaders,
                    kernelLabel: "UC TV 原画极速",
                    badge: badge.isEmpty ? "UC 原画" : badge
                )
            }
        } catch {
            if error is CancellationError { throw error }
        }

        if allowStreamingFallback {
            let streamObj = try await requestUcTvFile(
                method: "streaming",
                fid: savedFid,
                ucDual: &ucDual,
                storage: storage
            )
            if let best = Self.extractUcTvBestStreamingVariant(from: streamObj) {
                return (
                    url: best.url,
                    headers: tvHeaders,
                    kernelLabel: "UC TV 极速流",
                    badge: best.badge
                )
            }
        }
        return nil
    }

    private func resolveUcPlayback(
        rawUrl: String,
        storage: IOSStorageManager?,
        cookieProvider: ((String) -> String?)? = nil
    ) async throws -> ResolvedPlayback {
        let descriptor = try parseUcDescriptor(rawUrl)
        let effectiveCookieProvider: ((String) -> String?)? = cookieProvider ?? storage.map { st in
            { key in
                let cred = st.netdiskCredential(for: key)
                return cred.isEmpty ? nil : cred
            }
        }
        let ctx = try await listUcShareInternal(
            shareUrl: descriptor.normalizedShareUrl,
            cookieProvider: effectiveCookieProvider
        )
        let selected = Self.selectPlaybackFile(
            from: ctx.result,
            preferredFid: descriptor.fid,
            rawUrl: rawUrl
        )

        guard let file = selected else {
            throw MarcoError.networkFailure("原 UC 分享中已找不到此视频")
        }
        guard !file.shareFidToken.isEmpty else {
            throw MarcoError.networkFailure("UC 分享缺少文件访问凭据")
        }

        let rawCred = storage?.netdiskCredential(for: "uc") ?? ""
        let ucDual = NetdiskService.parseUcDualCredential(rawCred)

        // 0. UC Dual-Mode TV OpenAPI acceleration (PC cookie transfer to 0000temp + TV OpenAPI free original speed)
        if ucDual.hasPcCookie && ucDual.hasTvToken {
            do {
                if let tvResult = try await tryResolveUcTvOpenApi(
                    file: file,
                    ctx: ctx,
                    ucDual: ucDual,
                    storage: storage,
                    allowStreamingFallback: true
                ) {
                    return ResolvedPlayback(
                        originalUrl: tvResult.url.absoluteString,
                        playableUrl: tvResult.url,
                        headers: tvResult.headers,
                        isProxied: false,
                        kernelLabel: tvResult.kernelLabel,
                        resolutionBadge: tvResult.badge,
                        subtitleUrls: file.subtitleUrls,
                        containerHint: Self.inferContainerHint(url: tvResult.url, fileName: file.fileName)
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Gracefully fall through to guest fast-download -> PC cookie download -> PC transcode
            }
        }

        let dlUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/file/download",
            query: ["entry": "ft", "fr": "pc", "pr": "UCBrowser"]
        )
        let payload: [String: Any] = [
            "fids": [file.fid],
            "pwd_id": ctx.pwdId,
            "stoken": ctx.stoken,
            "fids_token": [file.shareFidToken],
        ]

        // 1. Guest fast-download first (no login required!)
        var guestError: Error?
        do {
            let (respObj, http) = try await sendJsonRequest(
                url: dlUrl,
                method: "POST",
                headers: [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://fast.uc.cn/",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "Sec-Ch-Ua": "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\"",
                ],
                jsonBody: payload
            )
            let code = Self.optInt(respObj["code"])
            let status = Self.optInt(respObj["status"])
            if (code == nil || code == 0) && (status == nil || status == 200),
               let dataArr = respObj["data"] as? [[String: Any]],
               let row = dataArr.first,
               !Self.isUcDecoyDownloadRow(row, expectedFid: file.fid, expectedSize: file.size),
               let mediaUrl = Self.validMediaUrl(Self.str(row["download_url"]))
            {
                var headers: [String: String] = [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://drive.uc.cn/",
                ]
                let cookies = Self.extractSetCookies(from: http)
                if let pugs = cookies["__pugs"], !pugs.isEmpty {
                    headers["Cookie"] = "__pugs=\(pugs)"
                }
                let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
                return ResolvedPlayback(
                    originalUrl: mediaUrl.absoluteString,
                    playableUrl: mediaUrl,
                    headers: headers,
                    isProxied: false,
                    kernelLabel: "UC 游客极速原画",
                    resolutionBadge: badge.isEmpty ? "UC 原画" : badge,
                    subtitleUrls: file.subtitleUrls,
                    containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
                )
            }
        } catch {
            if error is CancellationError { throw error }
            guestError = error
        }

        // 2. Authenticated fallback: refresh __puus via /1/clouddrive/config then download or transcode
        let cleanCred = NetdiskSessionValidator.extractCookieHeader(driveKey: "uc", credential: rawCred)
        var cookies = NetdiskSessionValidator.parseCookiePairs(cleanCred).filter { $0.key == "__pus" || $0.key == "__puus" }
        guard !cookies.isEmpty else {
            if let guestError = guestError {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "uc",
                    message: "此 UC 视频需要已登录账号（游客直链不可用：\(guestError.localizedDescription)），请在设置中扫码登录"
                )
            }
            throw MarcoError.netdiskAuthRequired(
                driveKey: "uc",
                message: "此 UC 视频需要已登录账号，请在「设置 -> 4K 网盘账号」登录优汐（UC 网盘）"
            )
        }
        try await refreshUcPcCookiesIfNeeded(cookies: &cookies, forceConfigRefresh: true)

        var authDownloadError: Error?
        do {
            let (authObj, authHttp) = try await sendJsonRequest(
                url: dlUrl,
                method: "POST",
                headers: [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://drive.uc.cn/",
                    "Origin": "https://drive.uc.cn",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "Cookie": Self.formatCookieMap(cookies),
                    "Sec-Ch-Ua": "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\"",
                ],
                jsonBody: payload,
                driveKey: "uc"
            )
            try checkUcPayload(authObj)
            for (k, v) in Self.extractSetCookies(from: authHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
                cookies[k] = v
            }
            if let dataArr = authObj["data"] as? [[String: Any]],
               let row = dataArr.first,
               !Self.isUcDecoyDownloadRow(row, expectedFid: file.fid, expectedSize: file.size),
               let mediaUrl = Self.validMediaUrl(Self.str(row["download_url"]))
            {
                let accountCookie = Self.formatCookieMap(cookies)
                let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
                return ResolvedPlayback(
                    originalUrl: mediaUrl.absoluteString,
                    playableUrl: mediaUrl,
                    headers: [
                        "Cookie": accountCookie,
                        "User-Agent": Self.ucMediaUA,
                        "Referer": "https://drive.uc.cn/",
                        "Origin": "https://drive.uc.cn",
                    ],
                    isProxied: false,
                    kernelLabel: "UC 账号原画",
                    resolutionBadge: badge.isEmpty ? "UC 原画" : badge,
                    subtitleUrls: file.subtitleUrls,
                    containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
                )
            }
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            authDownloadError = error
        }

        // 3. UC transcode stream fallback (/1/clouddrive/file/v2/play)
        let playUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/file/v2/play",
            query: ["pr": "UCBrowser", "fr": "pc"]
        )
        do {
            let (playObj, playHttp) = try await sendJsonRequest(
                url: playUrl,
                method: "POST",
                headers: [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://drive.uc.cn/",
                    "Origin": "https://drive.uc.cn",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "Cookie": Self.formatCookieMap(cookies),
                ],
                jsonBody: [
                    "fid": file.fid,
                    "pwd_id": ctx.pwdId,
                    "stoken": ctx.stoken,
                    "share_fid_token": file.shareFidToken,
                    "resolutions": "normal,low,high,super,2k,4k",
                    "supports": "fmp4,m3u8",
                ],
                driveKey: "uc"
            )
            try checkUcPayload(playObj)
            for (k, v) in Self.extractSetCookies(from: playHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
                cookies[k] = v
            }
            if let dataObj = playObj["data"] as? [String: Any],
               let list = dataObj["video_list"] as? [[String: Any]]
            {
                let rankMap: [String: Int] = ["4k": 6, "2k": 5, "super": 4, "high": 3, "low": 2, "normal": 1]
                let badgeMap: [String: String] = ["4k": "4K HDR", "2k": "2K", "super": "1080P", "high": "720P", "low": "标清", "normal": "流畅"]
                var variants: [(rank: Int, badge: String, url: URL)] = []
                for choice in list {
                    if (choice["available"] as? Bool) == false { continue }
                    guard let vInfo = choice["video_info"] as? [String: Any] else { continue }
                    if (vInfo["available"] as? Bool) == false { continue }
                    guard let streamUrl = Self.validMediaUrl(Self.str(vInfo["url"])) else { continue }
                    let res = Self.str(choice["resolution"]).lowercased()
                    let height = Self.intVal(vInfo["height"])
                    let rank = rankMap[res] ?? (height / 360)
                    let badge = badgeMap[res] ?? (height > 0 ? "\(height)P" : "UC 转码")
                    variants.append((rank, badge, streamUrl))
                }
                variants.sort { $0.rank > $1.rank }
                if let best = variants.first {
                    let accountCookie = Self.formatCookieMap(cookies)
                    return ResolvedPlayback(
                        originalUrl: best.url.absoluteString,
                        playableUrl: best.url,
                        headers: [
                            "Cookie": accountCookie,
                            "User-Agent": Self.ucMediaUA,
                            "Referer": "https://drive.uc.cn/",
                            "Origin": "https://drive.uc.cn",
                        ],
                        isProxied: false,
                        kernelLabel: "UC 转码播放",
                        resolutionBadge: best.badge,
                        subtitleUrls: file.subtitleUrls,
                        containerHint: Self.inferContainerHint(url: best.url, fileName: file.fileName)
                    )
                }
            }
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
        }

        throw authDownloadError ?? MarcoError.networkFailure("UC 登录后仍未返回原始文件或转码地址，请检查账号权限")
    }

    private func resolveUcSubtitleDownload(
        rawUrl: String,
        titleHint: String?,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        let descriptor = try parseUcDescriptor(rawUrl)
        let cookieProvider: ((String) -> String?)? = storage.map { st in
            { key in
                let cred = st.netdiskCredential(for: key)
                return cred.isEmpty ? nil : cred
            }
        }
        let ctx = try await listUcShareInternal(
            shareUrl: descriptor.normalizedShareUrl,
            cookieProvider: cookieProvider
        )
        guard let file = Self.selectSubtitleFile(
            from: ctx.result,
            preferredFid: descriptor.fid,
            rawUrl: rawUrl,
            titleHint: titleHint
        ) else {
            return nil
        }
        guard !file.shareFidToken.isEmpty else { return nil }

        let dlUrl = try buildUrl(
            base: ucApiBaseUrl,
            path: "/1/clouddrive/file/download",
            query: ["entry": "ft", "fr": "pc", "pr": "UCBrowser"]
        )
        let payload: [String: Any] = [
            "fids": [file.fid],
            "pwd_id": ctx.pwdId,
            "stoken": ctx.stoken,
            "fids_token": [file.shareFidToken],
        ]

        // 1. Try guest download first
        do {
            let (respObj, http) = try await sendJsonRequest(
                url: dlUrl,
                method: "POST",
                headers: [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://fast.uc.cn/",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "Sec-Ch-Ua": "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\"",
                ],
                jsonBody: payload
            )
            let code = Self.optInt(respObj["code"])
            let status = Self.optInt(respObj["status"])
            if (code == nil || code == 0) && (status == nil || status == 200),
               let dataArr = respObj["data"] as? [[String: Any]],
               let row = dataArr.first,
               !Self.isUcDecoyDownloadRow(row, expectedFid: file.fid, expectedSize: file.size),
               let subUrl = Self.validMediaUrl(Self.str(row["download_url"]))
            {
                var headers: [String: String] = [
                    "User-Agent": Self.ucMediaUA,
                    "Referer": "https://drive.uc.cn/",
                ]
                let cookies = Self.extractSetCookies(from: http)
                if let pugs = cookies["__pugs"], !pugs.isEmpty {
                    headers["Cookie"] = "__pugs=\(pugs)"
                }
                return Self.makeExternalSubtitleTrack(
                    url: subUrl,
                    fileName: file.fileName,
                    titleHint: titleHint,
                    headers: headers
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to authenticated PC / TV download
        }

        let rawCred = storage?.netdiskCredential(for: "uc") ?? ""
        let ucDual = NetdiskService.parseUcDualCredential(rawCred)

        // 2. Try authenticated PC cookie download
        if ucDual.hasPcCookie {
            var cookies = NetdiskSessionValidator.parseCookiePairs(ucDual.pcCookie)
                .filter { $0.key == "__pus" || $0.key == "__puus" }
            if !cookies.isEmpty {
                do {
                    try await refreshUcPcCookiesIfNeeded(cookies: &cookies, forceConfigRefresh: true)
                    let (authObj, authHttp) = try await sendJsonRequest(
                        url: dlUrl,
                        method: "POST",
                        headers: [
                            "User-Agent": Self.ucMediaUA,
                            "Referer": "https://drive.uc.cn/",
                            "Origin": "https://drive.uc.cn",
                            "Accept": "application/json",
                            "Content-Type": "application/json",
                            "Cookie": Self.formatCookieMap(cookies),
                            "Sec-Ch-Ua": "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\"",
                        ],
                        jsonBody: payload,
                        driveKey: "uc"
                    )
                    try checkUcPayload(authObj)
                    for (k, v) in Self.extractSetCookies(from: authHttp) where (k == "__pus" || k == "__puus") && !v.isEmpty {
                        cookies[k] = v
                    }
                    if let dataArr = authObj["data"] as? [[String: Any]],
                       let row = dataArr.first,
                       !Self.isUcDecoyDownloadRow(row, expectedFid: file.fid, expectedSize: file.size),
                       let subUrl = Self.validMediaUrl(Self.str(row["download_url"]))
                    {
                        return Self.makeExternalSubtitleTrack(
                            url: subUrl,
                            fileName: file.fileName,
                            titleHint: titleHint,
                            headers: [
                                "Cookie": Self.formatCookieMap(cookies),
                                "User-Agent": Self.ucMediaUA,
                                "Referer": "https://drive.uc.cn/",
                                "Origin": "https://drive.uc.cn",
                            ]
                        )
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if Self.isFatalAuthOrCancellation(error) && !ucDual.hasTvToken { throw error }
                }
            }
        }

        // 3. Try UC TV OpenAPI download when dual credential is ready
        if ucDual.hasPcCookie && ucDual.hasTvToken {
            if let tvResult = try await tryResolveUcTvOpenApi(
                file: file,
                ctx: ctx,
                ucDual: ucDual,
                storage: storage,
                allowStreamingFallback: false
            ) {
                return Self.makeExternalSubtitleTrack(
                    url: tvResult.url,
                    fileName: file.fileName,
                    titleHint: titleHint,
                    headers: tvResult.headers
                )
            }
        }

        return nil
    }

    // MARK: - Baidu Anonymous Listing & DLNA Playback Resolution

    private struct BaiduShareContext {
        let shareId: String
        let uk: String
        let sekey: String
        let result: CloudShareListResult
    }

    private final class CookieJarBox {
        var map: [String: String] = [:]
    }

    private func listBaiduShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> BaiduShareContext {
        let parsed = try parseBaiduDescriptor(shareUrl)
        let cookieJar = CookieJarBox()
        var sekey = ""

        // Step 1: Landing GET /s/<id> to absorb visitor cookies (BDCLND / BAIDUID)
        var landingQuery: [String: String] = [:]
        if !parsed.passcode.isEmpty { landingQuery["pwd"] = parsed.passcode }
        let landingUrl = try buildUrl(base: baiduBaseUrl, path: "/s/\(parsed.shareCode)", query: landingQuery)
        var landingReq = URLRequest(url: landingUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        landingReq.httpMethod = "GET"
        landingReq.setValue(Self.baiduShareUA, forHTTPHeaderField: "User-Agent")
        landingReq.setValue("https://pan.baidu.com/", forHTTPHeaderField: "Referer")
        landingReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let (_, landingHttp, _) = try await httpClient.send(landingReq, followRedirects: false)
        Self.absorbBaiduVisitorCookies(from: landingHttp, into: &cookieJar.map)

        // Step 2: Verify passcode if present -> randsk / BDCLND
        if !parsed.passcode.isEmpty {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let verifyUrl = try buildUrl(
                base: baiduBaseUrl,
                path: "/share/verify",
                query: [
                    "t": "\(nowMs)",
                    "surl": parsed.shortId,
                    "channel": "chunlei",
                    "web": "1",
                    "bdstoken": "",
                    "logid": "",
                    "clienttype": "0",
                ]
            )
            let referer = "https://pan.baidu.com/share/init?surl=\(parsed.shareCode)&pwd=\(parsed.passcode)"
            let verifyObj = try await baiduJsonWithRetry(
                url: verifyUrl,
                form: ["pwd": parsed.passcode, "vcode": "", "vcode_str": ""],
                referer: referer,
                cookieJar: cookieJar,
                cookieProvider: cookieProvider
            )
            try checkBaiduPayload(verifyObj)
            sekey = Self.str(verifyObj["randsk"])
            guard !sekey.isEmpty else {
                throw MarcoError.invalidFormat("百度分享提取码验证未完成")
            }
            cookieJar.map["BDCLND"] = sekey
        } else {
            sekey = cookieJar.map["BDCLND"] ?? ""
        }

        let decodedSekey = sekey.removingPercentEncoding ?? sekey

        // Step 3: Recursive BFS /share/list (root vs subdir parameter contract)
        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var dirs: [(id: String, path: String)] = [("0", "")]
        var seenDirs = Set<String>()
        var seenFiles = Set<String>()
        var uk = ""
        var shareId = ""

        var cursor = 0
        while cursor < dirs.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories {
                throw MarcoError.networkFailure("百度分享目录过多，请打开更具体的分享目录")
            }
            let dir = dirs[cursor]
            let isRoot = (cursor == 0)
            cursor += 1
            guard seenDirs.insert(dir.id).inserted else { continue }
            if !isRoot && (uk.isEmpty || shareId.isEmpty) {
                throw MarcoError.networkFailure("百度分享未返回目录所属信息，请重新打开分享")
            }

            let perPage = isRoot ? 20 : Self.pageSize
            var pageFingerprints = Set<String>()

            for page in 1...200 {
                try Task.checkCancellation()
                var query: [String: String] = ["page": "\(page)", "num": "\(perPage)"]
                if isRoot {
                    query["desc"] = "1"
                    query["showempty"] = "0"
                    query["order"] = "time"
                    query["view_mode"] = "1"
                    query["channel"] = "chunlei"
                    query["web"] = "1"
                    query["bdstoken"] = ""
                    query["clienttype"] = "0"
                    query["shorturl"] = parsed.shortId
                    query["root"] = "1"
                } else {
                    query["sekey"] = decodedSekey
                    query["uk"] = uk
                    query["shareid"] = shareId
                    query["dir"] = dir.path
                }

                let listUrl = try buildUrl(base: baiduBaseUrl, path: "/share/list", query: query)
                let listObj = try await baiduJsonWithRetry(
                    url: listUrl,
                    form: nil,
                    referer: "https://pan.baidu.com/",
                    cookieJar: cookieJar,
                    cookieProvider: cookieProvider
                )
                try checkBaiduPayload(listObj)

                let respUk = Self.str(listObj["uk"])
                if !respUk.isEmpty { uk = respUk }
                let respShareId = Self.str(listObj["share_id"])
                if !respShareId.isEmpty { shareId = respShareId }

                guard let rows = listObj["list"] as? [[String: Any]] else {
                    throw MarcoError.invalidFormat("百度分享目录响应无效")
                }
                if !rows.isEmpty {
                    let fingerprint = rows.map { Self.str($0["fs_id"]) }.joined(separator: "|")
                    if !pageFingerprints.insert(fingerprint).inserted {
                        throw MarcoError.networkFailure("百度分享分页重复，无法完整读取目录")
                    }
                }

                let baiduExtra: [String: String] = [
                    "shareid": shareId,
                    "uk": uk,
                    "sekey": decodedSekey,
                ]

                for row in rows {
                    let fsId = Self.str(row["fs_id"])
                    let name = Self.str(row["server_filename"])
                    let path = Self.str(row["path"])
                    guard !fsId.isEmpty, !name.isEmpty else { continue }
                    let isDir = Self.intVal(row["isdir"]) == 1
                    let size = Self.int64Val(row["size"])
                    let ext = (name as NSString).pathExtension.lowercased()

                    if isDir {
                        if !seenDirs.contains(fsId) && !dirs.contains(where: { $0.id == fsId }) {
                            guard !path.isEmpty else {
                                throw MarcoError.networkFailure("百度分享未返回子目录路径，无法继续读取")
                            }
                            dirs.append((fsId, path))
                        }
                    } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fsId).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "baidu",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fsId,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: path,
                            extra: baiduExtra
                        )
                        files.append(CloudShareFileEntry(
                            provider: "baidu",
                            fid: fsId,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: Self.parentDirectoryPath(from: path, fallback: dir.path),
                            size: size,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fsId)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "baidu",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fsId,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: path,
                            extra: baiduExtra
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "baidu",
                            fid: fsId,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: Self.parentDirectoryPath(from: path, fallback: dir.path),
                            size: size,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: subUri
                        ))
                    }
                }

                if files.count > Self.maxFiles {
                    throw MarcoError.networkFailure("百度分享视频过多，请打开更具体的分享目录")
                }
                if rows.count < perPage { break }
                if page == 200 {
                    throw MarcoError.networkFailure("百度分享分页没有继续返回内容")
                }
            }
        }

        let result = CloudShareListResult(
            provider: "baidu",
            normalizedShareUrl: parsed.normalizedShareUrl,
            files: files,
            subtitles: subtitles
        )
        return BaiduShareContext(shareId: shareId, uk: uk, sekey: sekey, result: result)
    }

    private static func baiduCookieBdclndValue(_ rawSekey: String) -> String {
        let trimmed = rawSekey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("%") { return trimmed }
        return QuarkDriveClient.rfc3986EncodeQueryComponent(trimmed)
    }

    private func resolveBaiduDlnaDirectUrl(
        shareId: String,
        uk: String,
        fid: String,
        sekey: String,
        bduss: String
    ) async throws -> (url: URL, headers: [String: String]) {
        // Step 1: Fetch uid from mbd.baidu.com/userx/v1/info/get using pure BDUSS (no Referer, no STOKEN)
        let infoUrl = try buildUrl(
            base: baiduMbdBaseUrl,
            path: "/userx/v1/info/get",
            query: [
                "appname": "baiduboxapp",
                "fields": "[\"bg_image\",\"member\",\"uid\",\"avatar\",\"avatar_member\"]",
                "client": "",
                "clientfrom": "",
                "lang": "zh-cn",
                "tpl": "",
                "ttt": "",
            ]
        )
        let pureBdussCookie = "BDUSS=\(bduss)"
        let (infoObj, _) = try await sendJsonRequest(
            url: infoUrl,
            method: "GET",
            headers: [
                "User-Agent": Self.baiduInfoUA,
                "Accept": "application/json",
                "Cookie": pureBdussCookie,
            ],
            driveKey: "baidu"
        )
        try checkBaiduPayload(infoObj)
        let fields = ((infoObj["data"] as? [String: Any])?["fields"] as? [String: Any]) ?? [:]
        let uid = Self.str(fields["uid"])
        guard !uid.isEmpty else {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "baidu",
                message: "百度网盘登录会话已失效，请重新扫码登录"
            )
        }

        // Step 2: Compute SHA1 rand signature and call /share/list?origin=dlna with pure BDUSS (+ optional BDCLND)
        let timeStr = "\(Int64(Date().timeIntervalSince1970 * 1000))"
        let bdussSha1 = Self.sha1Hex(bduss)
        let randInput = "\(bdussSha1)\(uid)ebrcUYiuxaZv2XGu7KIYKxUrqfnOfpDF\(timeStr)\(Self.baiduDlnaDevice)11.30.2ae5821440fab5e1a61a025f014bd8972"
        let rand = Self.sha1Hex(randInput)
        let decodedSekey = sekey.removingPercentEncoding ?? sekey
        let bdclnd = Self.baiduCookieBdclndValue(sekey)
        let dlnaCookieHeader = bdclnd.isEmpty ? pureBdussCookie : "\(pureBdussCookie); BDCLND=\(bdclnd)"

        let dlnaUrl = try buildUrl(
            base: baiduBaseUrl,
            path: "/share/list",
            query: [
                "shareid": shareId,
                "uk": uk,
                "fid": fid,
                "sekey": decodedSekey,
                "origin": "dlna",
                "devuid": Self.baiduDlnaDevice,
                "clienttype": "1",
                "channel": "android_12_zhao_bd-netdisk_1024266h",
                "version": "11.30.2",
                "time": timeStr,
                "rand": rand,
            ]
        )
        let (dlnaObj, _) = try await sendJsonRequest(
            url: dlnaUrl,
            method: "GET",
            headers: [
                "User-Agent": Self.baiduMediaUA,
                "Referer": "https://pan.baidu.com/",
                "Accept": "application/json",
                "Cookie": dlnaCookieHeader,
            ],
            driveKey: "baidu"
        )
        try checkBaiduPayload(dlnaObj)
        guard let list = dlnaObj["list"] as? [[String: Any]], !list.isEmpty else {
            throw MarcoError.networkFailure("百度未返回该原始文件的播放地址")
        }
        let row = list.first(where: { Self.str($0["fs_id"]) == fid }) ?? list.first!
        guard let mediaUrl = Self.validMediaUrl(Self.str(row["dlink"])) else {
            throw MarcoError.networkFailure("百度未返回该原始文件的播放地址")
        }

        return (
            url: mediaUrl,
            headers: [
                "Cookie": pureBdussCookie,
                "User-Agent": Self.baiduMediaUA,
                "Referer": "https://pan.baidu.com/",
            ]
        )
    }

    private func ensureBaiduTempDirectory(
        bduss: String,
        accountCookies: [String: String]
    ) async throws {
        let acctKey = "bd:\(Self.credentialFingerprint(bduss))"
        let now = Date()
        cacheLock.lock()
        if let expiry = baiduTempDirCache[acctKey], now < expiry {
            cacheLock.unlock()
            return
        }
        baiduTempDirCache.removeValue(forKey: acctKey)
        cacheLock.unlock()

        let createUrl = try buildUrl(
            base: baiduBaseUrl,
            path: "/api/create",
            query: [
                "a": "commit",
                "channel": "chunlei",
                "web": "1",
                "app_id": "250528",
                "clienttype": "0",
            ]
        )
        let formBody = Self.formEncode([
            "path": "/0000temp",
            "isdir": "1",
            "block_list": "[]",
        ])
        let (createObj, _) = try await sendJsonRequest(
            url: createUrl,
            method: "POST",
            headers: [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Referer": "https://pan.baidu.com/disk/main",
                "Origin": "https://pan.baidu.com",
                "Accept": "application/json",
                "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
                "Cookie": Self.formatCookieMap(accountCookies),
            ],
            rawBody: Data(formBody.utf8),
            driveKey: "baidu"
        )
        let errno = Self.optInt(createObj["errno"]) ?? 0
        if errno == -6 || errno == 111 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "baidu",
                message: "百度网盘授权已过期，请重新登录更新 Cookie"
            )
        }
        // errno 0 = created, -8 = directory already exists
        if errno == 0 || errno == -8 {
            cacheLock.lock()
            baiduTempDirCache[acctKey] = Date().addingTimeInterval(Self.tempDirCacheTtlSeconds)
            cacheLock.unlock()
        }
    }

    private func resolveBaiduOfficialTransferFallback(
        shareCode: String,
        shareId: String,
        uk: String,
        fid: String,
        sekey: String,
        fileName: String,
        subtitleUrls: [String],
        accountCookies: [String: String],
        allowStreamingFallback: Bool
    ) async throws -> ResolvedPlayback {
        guard let bduss = accountCookies["BDUSS"], !bduss.isEmpty else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "baidu",
                message: "请先在「设置 -> 4K 网盘账号」登录我的嘟嘟（百度网盘）"
            )
        }

        // 1. Ensure /0000temp directory exists (cached 10 min per BDUSS fingerprint)
        try await ensureBaiduTempDirectory(bduss: bduss, accountCookies: accountCookies)

        // 2. Transfer shared file into /0000temp
        var transferCookies = accountCookies
        let bdclnd = Self.baiduCookieBdclndValue(sekey)
        if !bdclnd.isEmpty {
            transferCookies["BDCLND"] = bdclnd
        }
        let transferUrl = try buildUrl(
            base: baiduBaseUrl,
            path: "/share/transfer",
            query: [
                "shareid": shareId,
                "from": uk,
                "ondup": "newcopy",
                "async": "1",
                "channel": "chunlei",
                "web": "1",
                "app_id": "250528",
                "clienttype": "0",
            ]
        )
        let transferForm = Self.formEncode([
            "fsidlist": "[\(fid)]",
            "path": "/0000temp",
        ])
        let (transferObj, _) = try await sendJsonRequest(
            url: transferUrl,
            method: "POST",
            headers: [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Referer": "https://pan.baidu.com/s/\(shareCode)",
                "Origin": "https://pan.baidu.com",
                "Accept": "application/json",
                "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
                "Cookie": Self.formatCookieMap(transferCookies),
            ],
            rawBody: Data(transferForm.utf8),
            driveKey: "baidu"
        )
        let transferErrno = Self.optInt(transferObj["errno"]) ?? 0
        if transferErrno == -6 || transferErrno == 111 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "baidu",
                message: "百度网盘授权已过期，请重新登录更新 Cookie"
            )
        }
        if transferErrno != 0 && transferErrno != 12 {
            throw MarcoError.networkFailure("百度官方转存失败（errno=\(transferErrno)）")
        }

        var ownedPath = ""
        var ownedFsId = ""
        if let extraObj = transferObj["extra"] as? [String: Any],
           let list = extraObj["list"] as? [[String: Any]],
           let first = list.first
        {
            ownedPath = Self.str(first["to"])
            ownedFsId = Self.str(first["to_fs_id"] ?? first["fs_id"])
        }

        // Look up newly transferred file in /0000temp if fs_id or path was omitted from transfer response
        if ownedFsId.isEmpty || ownedPath.isEmpty {
            let listTempUrl = try buildUrl(
                base: baiduBaseUrl,
                path: "/api/list",
                query: [
                    "dir": "/0000temp",
                    "order": "time",
                    "desc": "1",
                    "web": "1",
                    "page": "1",
                    "num": "50",
                ]
            )
            let (tempObj, _) = try await sendJsonRequest(
                url: listTempUrl,
                method: "GET",
                headers: [
                    "User-Agent": NetdiskService.desktopChromeUA,
                    "Referer": "https://pan.baidu.com/disk/main",
                    "Accept": "application/json",
                    "Cookie": Self.formatCookieMap(accountCookies),
                ],
                driveKey: "baidu"
            )
            try checkBaiduPayload(tempObj)
            let rows = (tempObj["list"] as? [[String: Any]]) ?? []
            let targetStem = (fileName as NSString).deletingPathExtension.lowercased()
            let matchedRow = rows.first(where: { !ownedPath.isEmpty && Self.str($0["path"]) == ownedPath })
                ?? rows.first(where: { !fileName.isEmpty && Self.str($0["server_filename"]) == fileName })
                ?? rows.first(where: {
                    !targetStem.isEmpty && Self.str($0["server_filename"]).lowercased().hasPrefix(targetStem)
                })
                ?? rows.first
            if let row = matchedRow {
                if ownedFsId.isEmpty { ownedFsId = Self.str(row["fs_id"]) }
                if ownedPath.isEmpty { ownedPath = Self.str(row["path"]) }
            }
        }

        let fullAccountCookie = Self.formatCookieMap(accountCookies)

        // 3. Query /api/filemetas?dlink=1 for official original download link
        if !ownedFsId.isEmpty {
            let metasUrl = try buildUrl(
                base: baiduBaseUrl,
                path: "/api/filemetas",
                query: [
                    "dlink": "1",
                    "fsids": "[\(ownedFsId)]",
                ]
            )
            let (metasObj, _) = try await sendJsonRequest(
                url: metasUrl,
                method: "GET",
                headers: [
                    "User-Agent": Self.baiduInfoUA,
                    "Referer": "https://pan.baidu.com/",
                    "Accept": "application/json",
                    "Cookie": fullAccountCookie,
                ],
                driveKey: "baidu"
            )
            try checkBaiduPayload(metasObj)
            let rows = (metasObj["info"] as? [[String: Any]])
                ?? (metasObj["list"] as? [[String: Any]])
                ?? []
            if let first = rows.first,
               let dlinkUrl = Self.validMediaUrl(Self.str(first["dlink"]))
            {
                let badge = NetdiskShareResolver.inferResolutionBadge(from: fileName, fallbackQuality: "auto")
                return ResolvedPlayback(
                    originalUrl: dlinkUrl.absoluteString,
                    playableUrl: dlinkUrl,
                    headers: [
                        "Cookie": fullAccountCookie,
                        "User-Agent": Self.baiduInfoUA,
                        "Referer": "https://pan.baidu.com/",
                    ],
                    isProxied: false,
                    kernelLabel: "百度官方原画",
                    resolutionBadge: badge.isEmpty ? "蓝光" : badge,
                    subtitleUrls: subtitleUrls,
                    containerHint: Self.inferContainerHint(url: dlinkUrl, fileName: fileName)
                )
            }
        }

        // 4. Official M3U8_AUTO_4K HLS streaming fallback when dlink is unavailable
        if allowStreamingFallback && !ownedPath.isEmpty {
            let streamUrl = try buildUrl(
                base: baiduBaseUrl,
                path: "/api/streaming",
                query: [
                    "path": ownedPath,
                    "app_id": "250528",
                    "clienttype": "0",
                    "type": "M3U8_AUTO_4K",
                    "vip": "2",
                ]
            )
            return ResolvedPlayback(
                originalUrl: streamUrl.absoluteString,
                playableUrl: streamUrl,
                headers: [
                    "Cookie": fullAccountCookie,
                    "User-Agent": Self.baiduMediaUA,
                    "Referer": "https://pan.baidu.com/",
                ],
                isProxied: false,
                kernelLabel: "百度官方 4K 流",
                resolutionBadge: "4K",
                subtitleUrls: subtitleUrls,
                containerHint: "m3u8"
            )
        }

        throw MarcoError.networkFailure("百度未返回该文件的官方原画或 4K 流地址")
    }

    private func resolveBaiduPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "baidu") ?? ""
        let accountCookies = Self.parseBaiduAccountCookies(rawCred)
        guard let bduss = accountCookies["BDUSS"], !bduss.isEmpty else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "baidu",
                message: "请先在「设置 -> 4K 网盘账号」登录我的嘟嘟（百度网盘）"
            )
        }

        let parsed = try parseBaiduDescriptor(rawUrl)
        var activeShareId = parsed.shareId
        var activeUk = parsed.uk
        var activeSekey = parsed.sekey
        var activeFid = parsed.fid
        var activeFileName = parsed.fileName
        var activeSubtitleUrls: [String] = []
        var didCrawl = false

        func refreshViaShareCrawl() async throws {
            let ctx = try await listBaiduShareInternal(
                shareUrl: parsed.normalizedShareUrl,
                cookieProvider: { _ in rawCred }
            )
            let selected = Self.selectPlaybackFile(
                from: ctx.result,
                preferredFid: parsed.fid,
                rawUrl: rawUrl
            )
            guard let file = selected else {
                throw MarcoError.networkFailure("原百度分享中已找不到此视频")
            }
            guard !ctx.shareId.isEmpty, !ctx.uk.isEmpty else {
                throw MarcoError.networkFailure("百度分享缺少原始文件归属信息")
            }
            activeShareId = ctx.shareId
            activeUk = ctx.uk
            activeSekey = ctx.sekey
            activeFid = file.fid
            activeFileName = file.fileName
            activeSubtitleUrls = file.subtitleUrls
            didCrawl = true
        }

        let canFastPath = !activeFid.isEmpty
            && !activeShareId.isEmpty
            && !activeUk.isEmpty
            && (parsed.passcode.isEmpty || !activeSekey.isEmpty)

        if !canFastPath {
            try await refreshViaShareCrawl()
        }

        // Primary path: Baidu DLNA with pure BDUSS (fast-path retries once after fresh crawl on failure)
        var dlnaError: Error?
        for attempt in 0..<2 {
            do {
                let dlna = try await resolveBaiduDlnaDirectUrl(
                    shareId: activeShareId,
                    uk: activeUk,
                    fid: activeFid,
                    sekey: activeSekey,
                    bduss: bduss
                )
                let badge = NetdiskShareResolver.inferResolutionBadge(from: activeFileName, fallbackQuality: "auto")
                return ResolvedPlayback(
                    originalUrl: dlna.url.absoluteString,
                    playableUrl: dlna.url,
                    headers: dlna.headers,
                    isProxied: false,
                    kernelLabel: "百度 DLNA 原画",
                    resolutionBadge: badge.isEmpty ? "蓝光" : badge,
                    subtitleUrls: activeSubtitleUrls,
                    containerHint: Self.inferContainerHint(url: dlna.url, fileName: activeFileName)
                )
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                dlnaError = error
                if attempt == 0 && !didCrawl {
                    do {
                        try await refreshViaShareCrawl()
                        continue
                    } catch {
                        if Self.isFatalAuthOrCancellation(error) { throw error }
                        dlnaError = error
                        break
                    }
                }
                break
            }
        }

        // Secondary fallback: Official /0000temp transfer -> /api/filemetas?dlink=1 -> M3U8_AUTO_4K
        do {
            return try await resolveBaiduOfficialTransferFallback(
                shareCode: parsed.shareCode,
                shareId: activeShareId,
                uk: activeUk,
                fid: activeFid,
                sekey: activeSekey,
                fileName: activeFileName,
                subtitleUrls: activeSubtitleUrls,
                accountCookies: accountCookies,
                allowStreamingFallback: true
            )
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            throw dlnaError ?? error
        }
    }

    private func resolveBaiduSubtitleDownload(
        rawUrl: String,
        titleHint: String?,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        let rawCred = storage?.netdiskCredential(for: "baidu") ?? ""
        let accountCookies = Self.parseBaiduAccountCookies(rawCred)
        guard let bduss = accountCookies["BDUSS"], !bduss.isEmpty else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "baidu",
                message: "请先在「设置 -> 4K 网盘账号」登录我的嘟嘟（百度网盘）"
            )
        }

        let parsed = try parseBaiduDescriptor(rawUrl)
        var activeShareId = parsed.shareId
        var activeUk = parsed.uk
        var activeSekey = parsed.sekey
        var activeFid = parsed.fid
        var activeFileName = parsed.fileName.isEmpty
            ? Self.extractSubtitleFileNameHint(from: rawUrl, titleHint: titleHint)
            : parsed.fileName
        var didCrawl = false

        func refreshSubtitleFromCrawl() async throws -> Bool {
            let ctx = try await listBaiduShareInternal(
                shareUrl: parsed.normalizedShareUrl,
                cookieProvider: { _ in rawCred }
            )
            guard let file = Self.selectSubtitleFile(
                from: ctx.result,
                preferredFid: parsed.fid,
                rawUrl: rawUrl,
                titleHint: titleHint
            ) else {
                return false
            }
            guard !ctx.shareId.isEmpty, !ctx.uk.isEmpty else { return false }
            activeShareId = ctx.shareId
            activeUk = ctx.uk
            activeSekey = ctx.sekey
            activeFid = file.fid
            activeFileName = file.fileName
            didCrawl = true
            return true
        }

        let canFastPath = !activeFid.isEmpty
            && !activeShareId.isEmpty
            && !activeUk.isEmpty
            && (parsed.passcode.isEmpty || !activeSekey.isEmpty)

        if !canFastPath {
            guard try await refreshSubtitleFromCrawl() else { return nil }
        }

        // 1. Try Baidu DLNA direct download
        for attempt in 0..<2 {
            do {
                let dlna = try await resolveBaiduDlnaDirectUrl(
                    shareId: activeShareId,
                    uk: activeUk,
                    fid: activeFid,
                    sekey: activeSekey,
                    bduss: bduss
                )
                return Self.makeExternalSubtitleTrack(
                    url: dlna.url,
                    fileName: activeFileName,
                    titleHint: titleHint,
                    headers: dlna.headers
                )
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
                if attempt == 0 && !didCrawl {
                    if (try? await refreshSubtitleFromCrawl()) == true {
                        continue
                    }
                }
                break
            }
        }

        // 2. Fallback to /0000temp transfer + /api/filemetas?dlink=1
        do {
            let official = try await resolveBaiduOfficialTransferFallback(
                shareCode: parsed.shareCode,
                shareId: activeShareId,
                uk: activeUk,
                fid: activeFid,
                sekey: activeSekey,
                fileName: activeFileName,
                subtitleUrls: [],
                accountCookies: accountCookies,
                allowStreamingFallback: false
            )
            return Self.makeExternalSubtitleTrack(
                url: official.playableUrl,
                fileName: activeFileName,
                titleHint: titleHint,
                headers: official.headers
            )
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            return nil
        }
    }

    // MARK: - 115 Anonymous Share Listing & Resolution

    private func list115ShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parse115Descriptor(shareUrl)
        var reqHeaders: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Referer": "https://115.com/",
            "Origin": "https://115.com",
            "Accept": "application/json, text/plain, */*",
        ]
        if let rawCookie = cookieProvider?("115") {
            let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "115", credential: rawCookie)
            if !clean.isEmpty { reqHeaders["Cookie"] = clean }
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var shareTitle = ""
        var pending: [(cid: String, path: String)] = [("0", "")]
        var visitedCids = Set<String>()
        var seenIds = Set<String>()

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories {
                throw MarcoError.networkFailure("115 分享目录过多，请打开较小的分享目录")
            }
            let dir = pending[cursor]
            cursor += 1
            guard visitedCids.insert(dir.cid).inserted else { continue }

            var offset = 0
            for _ in 0..<100 {
                try Task.checkCancellation()
                let snapUrl = try buildUrl(
                    base: drive115ApiBaseUrl,
                    path: "/share/snap",
                    query: [
                        "share_code": parsed.shareCode,
                        "receive_code": parsed.passcode,
                        "offset": "\(offset)",
                        "limit": "\(Self.pageSize)",
                        "cid": dir.cid,
                    ]
                )
                let (snapObj, _) = try await sendJsonRequest(url: snapUrl, method: "GET", headers: reqHeaders)
                if let state = snapObj["state"] as? Bool, !state {
                    let errMsg = Self.str(snapObj["error"])
                    throw MarcoError.networkFailure(errMsg.isEmpty ? "115 分享链接已失效或提取码错误" : errMsg)
                }
                let dataObj = (snapObj["data"] as? [String: Any]) ?? [:]
                if shareTitle.isEmpty, let info = dataObj["shareinfo"] as? [String: Any] {
                    shareTitle = Self.str(info["share_title"])
                }
                let rows = (dataObj["list"] as? [[String: Any]]) ?? []
                if rows.isEmpty { break }

                for row in rows {
                    let fid = Self.str(row["fid"])
                    let childCid = Self.str(row["cid"])
                    let pickCode = Self.str(row["pc"])
                    let name = Self.str(row["n"])
                    let sha1 = Self.str(row["sha"])
                    let size = Self.int64Val(row["s"])
                    guard !name.isEmpty else { continue }
                    let isDir = fid.isEmpty
                    let ext = (name as NSString).pathExtension.lowercased()

                    if isDir {
                        if !childCid.isEmpty && !visitedCids.contains(childCid) && !pending.contains(where: { $0.cid == childCid }) {
                            let nextPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"
                            pending.append((childCid, nextPath))
                        }
                    } else {
                        let effectiveId = !pickCode.isEmpty ? pickCode : fid
                        guard !effectiveId.isEmpty else { continue }
                        if QuarkDriveClient.videoExtensions.contains(ext)
                            || (ext == "mp3" && size >= Self.mp3MinBytes)
                        {
                            if seenIds.insert(effectiveId).inserted {
                                let playUri = Self.buildMmCloudUri(
                                    provider: "115",
                                    shareUrl: parsed.normalizedShareUrl,
                                    fid: effectiveId,
                                    parent: dir.cid,
                                    name: name,
                                    size: size,
                                    path: dir.path.isEmpty ? name : "\(dir.path)/\(name)",
                                    extra: ["file_id": fid]
                                )
                                files.append(CloudShareFileEntry(
                                    provider: "115",
                                    fid: effectiveId,
                                    fileName: name,
                                    parentDirId: dir.cid,
                                    directoryPath: dir.path,
                                    size: size,
                                    shareFidToken: fid,
                                    passcode: parsed.passcode,
                                    shareUrl: parsed.normalizedShareUrl,
                                    sha1: sha1,
                                    playUrl: playUri
                                ))
                            }
                        } else if QuarkDriveClient.subtitleExtensions.contains(ext), seenIds.insert("sub:\(effectiveId)").inserted {
                            let subUri = Self.buildMmCloudUri(
                                provider: "115",
                                shareUrl: parsed.normalizedShareUrl,
                                fid: effectiveId,
                                parent: dir.cid,
                                name: name,
                                size: size,
                                path: dir.path.isEmpty ? name : "\(dir.path)/\(name)",
                                extra: ["file_id": fid]
                            )
                            subtitles.append(CloudShareFileEntry(
                                provider: "115",
                                fid: effectiveId,
                                fileName: name,
                                parentDirId: dir.cid,
                                directoryPath: dir.path,
                                size: size,
                                shareFidToken: fid,
                                passcode: parsed.passcode,
                                shareUrl: parsed.normalizedShareUrl,
                                sha1: sha1,
                                playUrl: subUri
                            ))
                        }
                    }
                }

                offset += rows.count
                let total = Self.intVal(dataObj["count"])
                if rows.count < Self.pageSize || (total > 0 && offset >= total) {
                    break
                }
            }
        }

        return CloudShareListResult(
            provider: "115",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: shareTitle,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolve115Playback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "115") ?? ""
        let cookie = NetdiskSessionValidator.extractCookieHeader(driveKey: "115", credential: rawCred)
        guard NetdiskSessionValidator.isUsable(driveKey: "115", credential: cookie) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "115",
                message: "请先在「设置 -> 4K 网盘账号」登录我的 115（115 网盘）"
            )
        }

        let parsed = try parse115Descriptor(rawUrl)
        let headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://115.com",
            "Referer": "https://115.com/",
            "Accept": "application/json, text/plain, */*",
            "Cookie": cookie,
        ]

        let listing = try await list115ShareInternal(
            shareUrl: parsed.normalizedShareUrl,
            cookieProvider: { _ in cookie }
        )
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("115 分享目录中未找到可播放视频")
        }

        // 1. Try direct files/download with pickcode first
        if let directUrl = try await try115DownloadOrVideo(pickCode: file.fid, headers: headers) {
            return make115Playback(url: directUrl, fileName: file.fileName, cookie: cookie, subtitleUrls: file.subtitleUrls)
        }

        // 2. Receive share file into `MarcoMovie分享播放`, then resolve owned pickcode
        let targetCid = try await ensure115PlaybackFolder(headers: headers)
        let receiveFileId = !file.shareFidToken.isEmpty ? file.shareFidToken : file.fid
        let receiveUrl = try buildUrl(base: drive115ApiBaseUrl, path: "/share/receive", query: [:])
        let formBody = Self.formEncode([
            "share_code": parsed.shareCode,
            "receive_code": parsed.passcode,
            "file_id": receiveFileId,
            "cid": targetCid,
        ])
        let (receiveObj, _) = try await sendJsonRequest(
            url: receiveUrl,
            method: "POST",
            headers: headers.merging(["Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"]) { _, new in new },
            rawBody: Data(formBody.utf8),
            driveKey: "115"
        )
        try check115AuthPayload(receiveObj)

        let listOwnedUrl = try buildUrl(
            base: drive115ApiBaseUrl,
            path: "/files",
            query: [
                "aid": "1",
                "cid": targetCid,
                "o": "user_ptime",
                "asc": "0",
                "offset": "0",
                "limit": "100",
                "show_dir": "0",
                "format": "json",
            ]
        )
        let (ownedObj, _) = try await sendJsonRequest(url: listOwnedUrl, method: "GET", headers: headers, driveKey: "115")
        try check115AuthPayload(ownedObj)
        let ownedRows = (ownedObj["data"] as? [[String: Any]]) ?? []
        let matchedRow = ownedRows.first(where: {
            (!file.sha1.isEmpty && Self.str($0["sha"]).lowercased() == file.sha1.lowercased())
                || Self.str($0["n"]) == file.fileName
        }) ?? ownedRows.first

        if let ownedPickCode = matchedRow.map({ Self.str($0["pc"]) }),
           !ownedPickCode.isEmpty,
           let resolvedUrl = try await try115DownloadOrVideo(pickCode: ownedPickCode, headers: headers)
        {
            return make115Playback(url: resolvedUrl, fileName: file.fileName, cookie: cookie, subtitleUrls: file.subtitleUrls)
        }

        throw MarcoError.networkFailure("115 未返回有效直链，请检查会话或 VIP 权限")
    }

    private func check115AuthPayload(_ obj: [String: Any]) throws {
        let errno = Self.optInt(obj["errno"] ?? obj["errNo"])
        let msg = Self.str(obj["error"] ?? obj["msg"]).lowercased()
        if errno == 99 || msg.contains("重新登录") || msg.contains("登录失效") || msg.contains("未登录") {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "115",
                message: "115 网盘授权已过期，请重新扫码或更新 Cookie"
            )
        }
    }

    private func ensure115PlaybackFolder(headers: [String: String]) async throws -> String {
        let listUrl = try buildUrl(
            base: drive115ApiBaseUrl,
            path: "/files",
            query: ["aid": "1", "cid": "0", "offset": "0", "limit": "200", "show_dir": "1", "format": "json"]
        )
        let (rootObj, _) = try await sendJsonRequest(url: listUrl, method: "GET", headers: headers, driveKey: "115")
        try check115AuthPayload(rootObj)
        let rows = (rootObj["data"] as? [[String: Any]]) ?? []
        for row in rows {
            if Self.str(row["fid"]).isEmpty && Self.str(row["n"]) == Self.playbackFolder115 {
                let cid = Self.str(row["cid"])
                if !cid.isEmpty { return cid }
            }
        }
        let addUrl = try buildUrl(base: drive115ApiBaseUrl, path: "/files/add", query: [:])
        let formBody = Self.formEncode(["pid": "0", "cname": Self.playbackFolder115])
        let (addObj, _) = try await sendJsonRequest(
            url: addUrl,
            method: "POST",
            headers: headers.merging(["Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"]) { _, new in new },
            rawBody: Data(formBody.utf8),
            driveKey: "115"
        )
        try check115AuthPayload(addObj)
        let newCid = Self.str(addObj["cid"]).isEmpty ? Self.str(addObj["file_id"]) : Self.str(addObj["cid"])
        return newCid.isEmpty ? "0" : newCid
    }

    private func try115DownloadOrVideo(pickCode: String, headers: [String: String]) async throws -> URL? {
        if let dlUrl = try? buildUrl(base: drive115ApiBaseUrl, path: "/files/download", query: ["pickcode": pickCode]) {
            do {
                let (dlObj, _) = try await sendJsonRequest(url: dlUrl, method: "GET", headers: headers, driveKey: "115")
                try check115AuthPayload(dlObj)
                if let direct = Self.validMediaUrl(Self.str(dlObj["file_url"])) {
                    return direct
                }
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
            }
        }
        if let vidUrl = try? buildUrl(base: drive115ApiBaseUrl, path: "/files/video", query: ["pickcode": pickCode]) {
            do {
                let (vidObj, _) = try await sendJsonRequest(url: vidUrl, method: "GET", headers: headers, driveKey: "115")
                try check115AuthPayload(vidObj)
                if let videoStream = Self.validMediaUrl(Self.str(vidObj["video_url"])) {
                    return videoStream
                }
            } catch {
                if Self.isFatalAuthOrCancellation(error) { throw error }
            }
        }
        return nil
    }

    private func make115Playback(
        url: URL,
        fileName: String,
        cookie: String,
        subtitleUrls: [String] = []
    ) -> ResolvedPlayback {
        let badge = NetdiskShareResolver.inferResolutionBadge(from: fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: url.absoluteString,
            playableUrl: url,
            headers: [
                "Cookie": cookie,
                "Origin": "https://115.com",
                "Referer": "https://115.com/",
                "User-Agent": NetdiskService.desktopChromeUA,
            ],
            isProxied: false,
            kernelLabel: "115 原画",
            resolutionBadge: badge.isEmpty ? "115 原画" : badge,
            subtitleUrls: subtitleUrls,
            containerHint: Self.inferContainerHint(url: url, fileName: fileName)
        )
    }

    // MARK: - Post-Processing: Sibling Subtitles, Ad Filtering, Spec Badges & Natural Sort

    public static func postProcessListResult(_ result: CloudShareListResult) -> CloudShareListResult {
        guard !result.files.isEmpty else { return result }

        // 1. Sibling subtitle matching + spec tags + special detection
        var enriched = result.files.map { entry -> CloudShareFileEntry in
            var copy = entry
            if copy.specTags.isEmpty {
                copy.specTags = extractSpecTags(fileName: copy.fileName, directoryPath: copy.directoryPath)
            }
            if !copy.isSpecial {
                copy.isSpecial = isSpecialOrExtraFile(fileName: copy.fileName, directoryPath: copy.directoryPath)
            }
            return copy
        }

        // Attach sibling subtitles
        if !result.subtitles.isEmpty {
            let videoCountByDir = Dictionary(grouping: enriched, by: { "\($0.parentDirId)|\($0.directoryPath)" })
                .mapValues(\.count)
            for idx in enriched.indices {
                let video = enriched[idx]
                let dirKey = "\(video.parentDirId)|\(video.directoryPath)"
                let dirVideoCount = videoCountByDir[dirKey] ?? 1
                let videoStem = normalizedFileStem(video.fileName)

                let matchedSubs = result.subtitles.filter { sub in
                    guard sub.parentDirId == video.parentDirId && sub.directoryPath == video.directoryPath else {
                        return false
                    }
                    if dirVideoCount == 1 { return true }
                    let subStem = normalizedFileStem(sub.fileName)
                    if subStem == videoStem || subStem.hasPrefix(videoStem) || videoStem.hasPrefix(subStem) {
                        return true
                    }
                    if let vEp = extractEpisodeOrderKey(from: video.fileName),
                       let sEp = extractEpisodeOrderKey(from: sub.fileName),
                       vEp.season == sEp.season && vEp.episode == sEp.episode
                    {
                        return true
                    }
                    return false
                }

                if !matchedSubs.isEmpty {
                    var urls = enriched[idx].subtitleUrls
                    var seen = Set(urls)
                    for sub in matchedSubs {
                        let ref = sub.playUrl.isEmpty ? sub.fileName : sub.playUrl
                        if !ref.isEmpty && seen.insert(ref).inserted {
                            urls.append(ref)
                        }
                    }
                    enriched[idx].subtitleUrls = urls
                }
            }
        }

        // 2. Filter ad / trash / promo videos (safe fallback: keep all if filtering would empty the list)
        let nonPromo = enriched.filter { !isAdOrPromoFile($0) }
        var filtered = nonPromo.isEmpty ? enriched : nonPromo

        // 3. Natural episode sorting (main features before specials, S01E01 / EP01 / 第01集 / natural numeric order)
        filtered.sort { lhs, rhs in
            if lhs.isSpecial != rhs.isSpecial {
                return !lhs.isSpecial
            }
            let lEp = extractEpisodeOrderKey(from: lhs.fileName)
            let rEp = extractEpisodeOrderKey(from: rhs.fileName)
            if let l = lEp, let r = rEp {
                if l.season != r.season { return l.season < r.season }
                if l.episode != r.episode { return l.episode < r.episode }
            } else if (lEp != nil) != (rEp != nil) {
                return lEp != nil
            }
            if lhs.directoryPath != rhs.directoryPath {
                return lhs.directoryPath.localizedStandardCompare(rhs.directoryPath) == .orderedAscending
            }
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }

        return CloudShareListResult(
            provider: result.provider,
            normalizedShareUrl: result.normalizedShareUrl,
            shareTitle: result.shareTitle,
            files: filtered,
            subtitles: result.subtitles,
            warnings: result.warnings
        )
    }

    public static func isAdOrPromoFile(_ entry: CloudShareFileEntry) -> Bool {
        let lower = entry.fileName.lowercased()
        let promoKeywords = [
            "广告", "推广", "防失联", "防走失", "备用群", "加群", "进群", "公众号",
            "微信群", "qq群", "资源群", "福利群", "扫码", "免费领", "免责声明",
            "失效补链", "网站导航", "最新地址", "永久域名", "片头广告", "关注公众号",
            "更多资源", "每日更新", "资源合集", "联系客服",
        ]
        if promoKeywords.contains(where: { lower.contains($0) }) {
            return true
        }
        // Small (< 15 MB) sample/promo/readme videos
        if entry.size > 0 && entry.size < 15 * 1024 * 1024 {
            let smallJunk = ["sample", "宣传片", "必看", "教程", "说明", "notice", "readme", "intro"]
            if smallJunk.contains(where: { lower.contains($0) }) {
                return true
            }
        }
        return false
    }

    public static func isSpecialOrExtraFile(fileName: String, directoryPath: String = "") -> Bool {
        let combined = "\(directoryPath)/\(fileName)".lowercased()
        let specialKeywords = [
            "花絮", "特辑", "预告", "番外", "彩蛋", "访谈", "幕后", "先导",
            "making of", "behind the scenes", "trailer", "teaser", "featurette", "bonus",
            "ncop", "nced", "pv", "cm", "menu",
        ]
        for kw in specialKeywords {
            if kw.count <= 2 {
                if let re = try? NSRegularExpression(pattern: "(?:^|[\\s._\\-\\[\\(【（])\(NSRegularExpression.escapedPattern(for: kw))(?=$|[\\s._\\-\\]\\)】）\\d])", options: [.caseInsensitive]),
                   re.firstMatch(in: combined, range: NSRange(combined.startIndex..., in: combined)) != nil
                {
                    return true
                }
            } else if combined.contains(kw) {
                return true
            }
        }
        return false
    }

    public static func extractSpecTags(fileName: String, directoryPath: String = "") -> [String] {
        let blob = "\(directoryPath) \(fileName)"
        let lower = blob.lowercased()
        var tags: [String] = []
        func add(_ tag: String) {
            if !tags.contains(tag) { tags.append(tag) }
        }

        if lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd") {
            add("4K")
        } else if lower.contains("1440p") || lower.contains("2k") {
            add("2K")
        } else if lower.contains("1080p") || lower.contains("fhd") {
            add("1080P")
        }

        if blob.contains("杜比视界")
            || lower.contains("dolby vision")
            || lower.contains("dovi")
            || lower.contains("dvhe")
            || lower.contains("dvh1")
            || matchesRegex(blob, pattern: #"(?:^|[\s._\-\[\(【（])DV(?=$|[\s._\-\]\)】）])"#)
        {
            add("DV")
        }
        if lower.contains("hdr10+") || lower.contains("hdr10plus") {
            add("HDR10+")
        } else if lower.contains("hdr") || lower.contains("hlg") {
            add("HDR")
        }
        if lower.contains("remux") || blob.contains("原盘") || lower.hasSuffix(".iso") {
            add("原盘")
        }
        if blob.contains("高码") || lower.contains("60fps") || lower.contains("120fps") || lower.contains("hfr") {
            add("高码")
        }
        if lower.contains("atmos") || blob.contains("杜比全景声") {
            add("Atmos")
        }
        return tags
    }

    public static func extractEpisodeOrderKey(from fileName: String) -> (season: Int, episode: Int)? {
        let stem = (fileName as NSString).deletingPathExtension
        let patterns: [(String, Bool)] = [
            (#"(?i)\bS(\d{1,2})[\s._-]*E(\d{1,4})\b"#, true),
            (#"(?i)第\s*(\d{1,2})\s*季[^\d]{0,6}第\s*(\d{1,4})\s*[集话期]"#, true),
            (#"(?i)(?:^|[\s._\-\[\(【（])(?:EP|E)[\s._-]*(\d{1,4})(?=$|[\s._\-\]\)】）vV])"#, false),
            (#"第\s*(\d{1,4})\s*[集话期]"#, false),
            (#"(?:^|[\s\-_])\[(\d{1,4})\](?:[\s\-_\.]|$)"#, false),
            (#"(?:^|\s)-\s*(\d{1,4})(?:\s|\[|$)"#, false),
        ]
        for (pat, hasSeason) in patterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: []) else { continue }
            guard let m = re.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)) else { continue }
            if hasSeason,
               let rS = Range(m.range(at: 1), in: stem),
               let rE = Range(m.range(at: 2), in: stem),
               let s = Int(stem[rS]),
               let e = Int(stem[rE])
            {
                return (s, e)
            }
            if !hasSeason,
               let rE = Range(m.range(at: 1), in: stem),
               let e = Int(stem[rE])
            {
                // Avoid misinterpreting standalone resolution/year numbers like 1080/2160/2024
                if e == 2160 || e == 1080 || e == 720 || (e >= 1950 && e <= 2035) { continue }
                return (1, e)
            }
        }
        return nil
    }

    private static func cleanDisplayEpisodeName(
        _ fileName: String,
        specTags: [String],
        isSpecial: Bool
    ) -> String {
        let stem = (fileName as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isSpecial, let ep = extractEpisodeOrderKey(from: fileName) {
            let epStr = String(format: "%02d", ep.episode)
            if ep.season > 1 {
                return "S\(String(format: "%02d", ep.season))E\(epStr)"
            }
            return "第\(epStr)集"
        }
        var clean = stem
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = fileName }
        if !specTags.isEmpty {
            let tagLabel = specTags.prefix(3).joined(separator: "·")
            if !clean.lowercased().contains(tagLabel.lowercased()) && clean.count <= 40 {
                return "\(clean) [\(tagLabel)]"
            }
        }
        return clean
    }

    private static func normalizedFileStem(_ name: String) -> String {
        var stem = (name as NSString).deletingPathExtension.lowercased()
        let langSuffixes = [".zh", ".chs", ".cht", ".sc", ".tc", ".chi", ".eng", ".en", ".zh-cn", ".zh-tw", ".zh-hans", ".zh-hant", ".简体", ".繁体", ".简中", ".繁中", ".中字", ".双语"]
        for suffix in langSuffixes where stem.hasSuffix(suffix) {
            stem = String(stem.dropLast(suffix.count))
        }
        return stem.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Descriptor Parsers

    private static let descriptorPasscodeKeys: [String] = [
        "pwd", "passcode", "password", "share_pwd", "sharepwd", "accesscode", "receive_code", "pass_code", "code",
    ]

    private static func extractQueryPasscode(from items: [URLQueryItem], allowCodeKey: Bool = true) -> String {
        let keys = allowCodeKey ? descriptorPasscodeKeys : descriptorPasscodeKeys.filter { $0 != "code" }
        for key in keys {
            if let val = items.first(where: { $0.name.lowercased() == key })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty
            {
                return val
            }
        }
        return ""
    }

    private struct UcDescriptor {
        let pwdId: String
        let passcode: String
        let initialPdirFid: String
        let fid: String
        let normalizedShareUrl: String
    }

    private func parseUcDescriptor(_ rawUrl: String) throws -> UcDescriptor {
        if let comps = URLComponents(string: rawUrl),
           comps.scheme?.lowercased() == "mmcloud" || comps.scheme?.lowercased() == "mmwogg",
           comps.host?.lowercased() == "uc"
        {
            let q = comps.queryItems ?? []
            let innerShare = q.first(where: { ["share", "url", "link"].contains($0.name.lowercased()) })?.value ?? ""
            let fid = q.first(where: { $0.name == "fid" || $0.name == "file_id" })?.value ?? ""
            let parent = q.first(where: { $0.name == "parent" || $0.name == "pdir_fid" })?.value ?? "0"
            let outerPwd = Self.extractQueryPasscode(from: q, allowCodeKey: true)
            if !innerShare.isEmpty {
                let inner = try parseUcDescriptor(innerShare)
                let effPass = outerPwd.isEmpty ? inner.passcode : outerPwd
                let effNorm = effPass.isEmpty
                    ? inner.normalizedShareUrl
                    : CloudShareUrlNormalizer.attachPasscodeIfMissing(inner.normalizedShareUrl, context: "pwd=\(effPass)")
                return UcDescriptor(
                    pwdId: inner.pwdId,
                    passcode: effPass,
                    initialPdirFid: parent.isEmpty ? inner.initialPdirFid : parent,
                    fid: fid.isEmpty ? inner.fid : fid,
                    normalizedShareUrl: effNorm
                )
            }
            let pwdId = q.first(where: { ["pwd_id", "share_id", "id"].contains($0.name.lowercased()) })?.value ?? ""
            guard !pwdId.isEmpty else { throw MarcoError.invalidFormat("UC 网盘分享链接缺少 pwd_id") }
            var norm = "https://drive.uc.cn/s/\(pwdId)"
            if !outerPwd.isEmpty { norm += "?pwd=\(outerPwd)" }
            return UcDescriptor(pwdId: pwdId, passcode: outerPwd, initialPdirFid: parent.isEmpty ? "0" : parent, fid: fid, normalizedShareUrl: norm)
        }

        let cleaned = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(rawUrl)) ?? rawUrl
        guard let comps = URLComponents(string: cleaned),
              let host = comps.host?.lowercased(),
              (host == "drive.uc.cn" || host == "fast.uc.cn")
        else {
            throw MarcoError.invalidFormat("UC 网盘分享地址格式无效")
        }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == "s", !parts[1].isEmpty else {
            throw MarcoError.invalidFormat("UC 网盘分享链接缺少 pwd_id")
        }
        var initialDir = "0"
        if parts.count >= 4, parts[2].lowercased() == "folder", !parts[3].isEmpty {
            initialDir = parts[3]
        } else if let frag = comps.fragment, !frag.isEmpty,
                  let re = try? NSRegularExpression(pattern: #"/list/share/([A-Za-z0-9_-]{1,128}?)(?:-[^/?&#]*)?(?:[/?&#]|$)"#, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: frag, range: NSRange(frag.startIndex..., in: frag)),
                  let r = Range(m.range(at: 1), in: frag)
        {
            initialDir = String(frag[r])
        }
        let q = comps.queryItems ?? []
        var passcode = Self.extractQueryPasscode(from: q, allowCodeKey: true)
        if passcode.isEmpty {
            passcode = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: rawUrl)
                ?? ""
        }
        let finalNorm = passcode.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(passcode)")
        return UcDescriptor(pwdId: parts[1], passcode: passcode, initialPdirFid: initialDir, fid: "", normalizedShareUrl: finalNorm)
    }

    private struct BaiduDescriptor {
        let shareCode: String
        let passcode: String
        let fid: String
        let shareId: String
        let uk: String
        let sekey: String
        let fileName: String
        let filePath: String
        let fileSize: Int64
        let normalizedShareUrl: String

        var shortId: String {
            shareCode.hasPrefix("1") ? String(shareCode.dropFirst()) : shareCode
        }
    }

    private func parseBaiduDescriptor(_ rawUrl: String) throws -> BaiduDescriptor {
        if let comps = URLComponents(string: rawUrl),
           comps.scheme?.lowercased() == "mmcloud" || comps.scheme?.lowercased() == "mmwogg",
           comps.host?.lowercased() == "baidu"
        {
            let q = comps.queryItems ?? []
            let innerShare = q.first(where: { ["share", "url", "link"].contains($0.name.lowercased()) })?.value ?? ""
            let fid = q.first(where: { $0.name.lowercased() == "fid" || $0.name.lowercased() == "fs_id" })?.value ?? ""
            let shareId = q.first(where: { ["shareid", "share_id"].contains($0.name.lowercased()) })?.value ?? ""
            let uk = q.first(where: { $0.name.lowercased() == "uk" })?.value ?? ""
            let sekey = q.first(where: { $0.name.lowercased() == "sekey" })?.value ?? ""
            let fileName = q.first(where: { ["name", "filename", "file_name"].contains($0.name.lowercased()) })?.value ?? ""
            let filePath = q.first(where: { $0.name.lowercased() == "path" })?.value ?? ""
            let fileSize = q.first(where: { $0.name.lowercased() == "size" })?.value.flatMap { Int64($0) } ?? 0
            let outerPwd = Self.extractQueryPasscode(from: q, allowCodeKey: true)
            if !innerShare.isEmpty {
                let inner = try parseBaiduDescriptor(innerShare)
                let effPass = outerPwd.isEmpty ? inner.passcode : outerPwd
                let effNorm = effPass.isEmpty
                    ? inner.normalizedShareUrl
                    : CloudShareUrlNormalizer.attachPasscodeIfMissing(inner.normalizedShareUrl, context: "pwd=\(effPass)")
                return BaiduDescriptor(
                    shareCode: inner.shareCode,
                    passcode: effPass,
                    fid: fid.isEmpty ? inner.fid : fid,
                    shareId: shareId.isEmpty ? inner.shareId : shareId,
                    uk: uk.isEmpty ? inner.uk : uk,
                    sekey: sekey.isEmpty ? inner.sekey : sekey,
                    fileName: fileName.isEmpty ? inner.fileName : fileName,
                    filePath: filePath.isEmpty ? inner.filePath : filePath,
                    fileSize: fileSize > 0 ? fileSize : inner.fileSize,
                    normalizedShareUrl: effNorm
                )
            }
        }

        let cleaned = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(rawUrl)) ?? rawUrl
        guard let comps = URLComponents(string: cleaned),
              comps.host?.lowercased() == "pan.baidu.com"
        else {
            throw MarcoError.invalidFormat("百度网盘分享地址格式无效")
        }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == "s", !parts[1].isEmpty else {
            throw MarcoError.invalidFormat("百度网盘分享链接格式无效")
        }
        let q = comps.queryItems ?? []
        var passcode = Self.extractQueryPasscode(from: q, allowCodeKey: true)
        if passcode.isEmpty {
            passcode = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: rawUrl)
                ?? ""
        }
        let finalNorm = passcode.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(passcode)")
        return BaiduDescriptor(
            shareCode: parts[1],
            passcode: passcode,
            fid: "",
            shareId: "",
            uk: "",
            sekey: "",
            fileName: "",
            filePath: "",
            fileSize: 0,
            normalizedShareUrl: finalNorm
        )
    }

    private struct Drive115Descriptor {
        let shareCode: String
        let passcode: String
        let fid: String
        let normalizedShareUrl: String
    }

    private func parse115Descriptor(_ rawUrl: String) throws -> Drive115Descriptor {
        if let comps = URLComponents(string: rawUrl),
           let scheme = comps.scheme?.lowercased(),
           (scheme == "mmcloud" || scheme == "mmwogg" || scheme == "mm115")
        {
            let q = comps.queryItems ?? []
            let innerShare = q.first(where: { ["share", "url", "link"].contains($0.name.lowercased()) })?.value ?? ""
            let fid = q.first(where: { ["fid", "pc", "pick_code", "file_id"].contains($0.name.lowercased()) })?.value ?? ""
            let outerPwd = Self.extractQueryPasscode(from: q, allowCodeKey: true)
            if !innerShare.isEmpty {
                let inner = try parse115Descriptor(innerShare)
                let effPass = outerPwd.isEmpty ? inner.passcode : outerPwd
                let effNorm = effPass.isEmpty
                    ? inner.normalizedShareUrl
                    : CloudShareUrlNormalizer.attachPasscodeIfMissing(inner.normalizedShareUrl, context: "pwd=\(effPass)")
                return Drive115Descriptor(
                    shareCode: inner.shareCode,
                    passcode: effPass,
                    fid: fid.isEmpty ? inner.fid : fid,
                    normalizedShareUrl: effNorm
                )
            }
            // Support mm115://share/<shareCode>?pwd=<pwd>&fid=<fid>
            let pathParts = comps.path.split(separator: "/").map(String.init)
            let code = pathParts.last ?? q.first(where: { $0.name == "share_code" })?.value ?? ""
            guard !code.isEmpty else { throw MarcoError.invalidFormat("115 分享链接缺少 share_code") }
            var norm = "https://115.com/s/\(code)"
            if !outerPwd.isEmpty { norm += "?password=\(outerPwd)" }
            return Drive115Descriptor(shareCode: code, passcode: outerPwd, fid: fid, normalizedShareUrl: norm)
        }

        let cleaned = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(rawUrl)) ?? rawUrl
        guard let comps = URLComponents(string: cleaned),
              let host = comps.host?.lowercased(),
              Self.drive115Hosts.contains(host)
        else {
            throw MarcoError.invalidFormat("115 分享地址格式无效")
        }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == "s", !parts[1].isEmpty else {
            throw MarcoError.invalidFormat("115 分享链接缺少 share_code")
        }
        let q = comps.queryItems ?? []
        var pwd = Self.extractQueryPasscode(from: q, allowCodeKey: true)
        if pwd.isEmpty {
            pwd = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: rawUrl)
                ?? ""
        }
        let finalNorm = pwd.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(pwd)")
        return Drive115Descriptor(shareCode: parts[1], passcode: pwd, fid: "", normalizedShareUrl: finalNorm)
    }

    // MARK: - HTTP & Protocol Helpers

    private func ucCommonQuery() -> [String: String] {
        [
            "pr": "UCBrowser",
            "fr": "pc",
            "uc_param_str": "",
            "__dt": "",
            "__t": "",
        ]
    }

    private func sendBaiduJson(
        url: URL,
        form: [String: String]?,
        referer: String,
        activeCookies: [String: String]
    ) async throws -> ([String: Any], HTTPURLResponse) {
        var headers: [String: String] = [
            "User-Agent": Self.baiduShareUA,
            "Referer": referer,
            "Accept": "application/json",
        ]
        if !activeCookies.isEmpty {
            headers["Cookie"] = Self.formatCookieMap(activeCookies)
        }
        if let form = form {
            headers["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
            let encoded = Self.formEncode(form)
            return try await sendJsonRequest(url: url, method: "POST", headers: headers, rawBody: Data(encoded.utf8))
        }
        return try await sendJsonRequest(url: url, method: "GET", headers: headers)
    }

    private func baiduJsonWithRetry(
        url: URL,
        form: [String: String]?,
        referer: String,
        cookieJar: CookieJarBox,
        cookieProvider: ((String) -> String?)?
    ) async throws -> [String: Any] {
        let (firstObj, firstHttp) = try await sendBaiduJson(
            url: url,
            form: form,
            referer: referer,
            activeCookies: cookieJar.map
        )
        Self.absorbBaiduVisitorCookies(from: firstHttp, into: &cookieJar.map)
        if Self.optInt(firstObj["errno"]) == 0 {
            return firstObj
        }

        // Optional BDUSS retry if user is logged in to Baidu
        if let rawCred = cookieProvider?("baidu") {
            let account = Self.parseBaiduAccountCookies(rawCred)
            if let bduss = account["BDUSS"], !bduss.isEmpty {
                for (k, v) in account { cookieJar.map[k] = v }
                let (retryObj, retryHttp) = try await sendBaiduJson(
                    url: url,
                    form: form,
                    referer: referer,
                    activeCookies: cookieJar.map
                )
                Self.absorbBaiduVisitorCookies(from: retryHttp, into: &cookieJar.map)
                return retryObj
            }
        }
        return firstObj
    }

    private func sendJsonRequest(
        url: URL,
        method: String,
        headers: [String: String],
        jsonBody: [String: Any]? = nil,
        rawBody: Data? = nil,
        driveKey: String? = nil
    ) async throws -> ([String: Any], HTTPURLResponse) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let jsonBody = jsonBody {
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        } else if let rawBody = rawBody {
            req.httpBody = rawBody
        }

        let (data, http, _) = try await httpClient.send(req, followRedirects: false)
        guard data.count <= Self.maxResponseBytes else {
            throw MarcoError.networkFailure("网盘响应内容过大")
        }
        let parsedObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if http.statusCode == 401 {
            if let dk = driveKey, !dk.isEmpty {
                let name = NetdiskProvider.fromKey(dk)?.displayName ?? dk
                throw MarcoError.netdiskSessionExpired(
                    driveKey: dk,
                    message: "\(name)授权已过期，请重新扫码或授权登录"
                )
            }
            throw MarcoError.networkFailure("网盘请求未授权（HTTP 401）")
        }
        if http.statusCode == 403, let dk = driveKey, !dk.isEmpty, let obj = parsedObj {
            let errKey = Self.str(obj["error"] ?? obj["res_code"]).lowercased()
            let errCode = Self.optInt(obj["error_code"] ?? obj["code"] ?? obj["status"])
            let errno = Self.optInt(obj["errno"] ?? obj["errNo"])
            if errKey == "unauthenticated"
                || errKey == "invalidsessionkey"
                || errKey == "userinvalidopentoken"
                || errCode == 16
                || errCode == 401
                || errno == -6
                || errno == 99
            {
                let name = NetdiskProvider.fromKey(dk)?.displayName ?? dk
                throw MarcoError.netdiskSessionExpired(
                    driveKey: dk,
                    message: "\(name)授权已过期，请重新扫码或授权登录"
                )
            }
        }
        if http.statusCode == 404 {
            throw MarcoError.networkFailure("原网盘分享链接已取消或已失效（HTTP 404）")
        }
        guard (200...299).contains(http.statusCode) else {
            throw MarcoError.networkFailure("网盘请求失败（HTTP \(http.statusCode)）")
        }
        guard let obj = parsedObj else {
            throw MarcoError.invalidFormat("网盘服务没有返回有效 JSON 数据")
        }
        return (obj, http)
    }

    private func buildUrl(base: String, path: String, query: [String: String]) throws -> URL {
        guard var comps = URLComponents(string: "\(base)\(path)") else {
            throw MarcoError.invalidFormat("无效的网盘接口路径")
        }
        if !query.isEmpty {
            let sortedPairs = query.keys.sorted().map { ($0, query[$0] ?? "") }
            comps.percentEncodedQuery = QuarkDriveClient.buildRfc3986EncodedQuery(sortedPairs)
        }
        guard let url = comps.url else {
            throw MarcoError.invalidFormat("无法构造网盘接口地址")
        }
        return url
    }

    private func checkUcPayload(_ obj: [String: Any]) throws {
        let code = Self.optInt(obj["code"])
        let status = Self.optInt(obj["status"])
        let rawMsg = Self.str(obj["message"] ?? obj["msg"])
        if Self.isUcAuthExpiredPayload(code: code, status: status, message: rawMsg) {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "uc",
                message: "UC 网盘授权已过期，请重新扫码或授权登录"
            )
        }
        if (code != nil && code != 0) || (status != nil && status != 200) {
            if (code.map { [41006, 41010, 41011, 41012].contains($0) } == true)
                || status == 404
                || rawMsg.contains("已失效") || rawMsg.contains("已取消") || rawMsg.contains("不存在") || rawMsg.contains("已删除")
            {
                throw MarcoError.networkFailure("原 UC 分享链接已取消或已失效")
            }
            if (code.map { [41008, 41009].contains($0) } == true) || rawMsg.contains("提取码") {
                throw MarcoError.invalidFormat("原 UC 分享需要提取码或提取码错误")
            }
            let errNum = code ?? status ?? -1
            throw MarcoError.networkFailure("UC 分享访问受限或临时错误（code=\(errNum)）")
        }
    }

    private func checkBaiduPayload(_ obj: [String: Any]) throws {
        guard let errno = Self.optInt(obj["errno"]) else { return }
        if errno != 0 {
            if errno == -6 || errno == 111 {
                throw MarcoError.netdiskSessionExpired(
                    driveKey: "baidu",
                    message: "百度网盘授权已过期，请重新登录更新 Cookie"
                )
            }
            if errno == -12 {
                throw MarcoError.invalidFormat("原百度分享需要提取码或提取码错误")
            }
            if [-7, -9, -21, -144, -145].contains(errno) {
                throw MarcoError.networkFailure("原百度分享链接已取消或已失效")
            }
            throw MarcoError.networkFailure("百度分享访问受限或临时错误（code=\(errno)）")
        }
    }

    private static func inferContainerHint(url: URL, fileName: String) -> String {
        let lowerPath = url.path.lowercased()
        let lowerQuery = (url.query ?? "").lowercased()
        if url.pathExtension.lowercased() == "m3u8"
            || lowerPath.contains(".m3u8")
            || lowerPath.contains("/m3u8")
            || lowerQuery.contains("type=m3u8")
            || lowerQuery.contains("format=m3u8")
            || lowerQuery.contains("type=hls")
            || lowerQuery.contains("format=hls")
        {
            return "m3u8"
        }
        let inferred = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
            contentTypeHint: nil,
            upstreamContentType: nil,
            contentDisposition: nil,
            url: url,
            originalFileName: fileName
        )
        return inferred.fileExtension ?? ""
    }

    private static func isFatalAuthOrCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let marco = error as? MarcoError {
            switch marco {
            case .netdiskAuthRequired, .netdiskSessionExpired:
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func isUcDecoyDownloadRow(_ row: [String: Any], expectedFid: String, expectedSize: Int64) -> Bool {
        let rowFid = str(row["fid"])
        if !rowFid.isEmpty && rowFid != expectedFid { return true }
        let rowSize = int64Val(row["size"])
        if rowSize > 0 && expectedSize > 0 && rowSize != expectedSize { return true }
        if str(row["md5"]).lowercased() == ucDecoyMd5 { return true }
        return false
    }

    private static func isVideoRow(_ row: [String: Any], fileName: String, size: Int64) -> Bool {
        if optInt(row["category"]) == 1 { return true }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if QuarkDriveClient.videoExtensions.contains(ext) { return true }
        if ext == "mp3" && size >= mp3MinBytes { return true }
        return false
    }

    private static func buildMmCloudUri(
        provider: String,
        shareUrl: String,
        fid: String,
        parent: String,
        name: String,
        size: Int64,
        path: String,
        extra: [String: String] = [:]
    ) -> String {
        var comps = URLComponents()
        comps.scheme = "mmcloud"
        comps.host = provider
        var pairs: [(String, String)] = [
            ("share", shareUrl),
            ("fid", fid),
            ("parent", parent),
            ("name", name),
            ("size", "\(size)"),
        ]
        if !path.isEmpty {
            pairs.append(("path", path))
        }
        for key in extra.keys.sorted() {
            if let v = extra[key], !v.isEmpty {
                pairs.append((key, v))
            }
        }
        pairs.sort { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1 < rhs.1
        }
        comps.percentEncodedQuery = QuarkDriveClient.buildRfc3986EncodedQuery(pairs)
        return comps.string ?? "mmcloud://\(provider)?fid=\(QuarkDriveClient.rfc3986EncodeQueryComponent(fid))"
    }

    private static func absorbBaiduVisitorCookies(from response: HTTPURLResponse, into jar: inout [String: String]) {
        let parsed = extractSetCookies(from: response)
        if let bdclnd = parsed["BDCLND"], !bdclnd.isEmpty {
            jar["BDCLND"] = bdclnd
        }
        for key in ["BAIDUID", "BAIDUID_BFESS"] {
            if jar[key] == nil, let val = parsed[key], !val.isEmpty {
                jar[key] = val
            }
        }
    }

    private static func parseBaiduAccountCookies(_ raw: String) -> [String: String] {
        let clean = NetdiskSessionValidator.extractCookieHeader(driveKey: "baidu", credential: raw)
        let allowed: Set<String> = ["BDUSS", "STOKEN", "PTOKEN", "BAIDUID"]
        var out: [String: String] = [:]
        for (k, v) in NetdiskSessionValidator.parseCookiePairs(clean) {
            let upper = k.uppercased()
            if allowed.contains(upper) && !v.isEmpty {
                out[upper] = v
            }
        }
        return out
    }

    private static func extractSetCookies(from response: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        var stringHeaders: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            stringHeaders[String(describing: k)] = String(describing: v)
        }
        if let url = response.url {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: url) {
                if !cookie.name.isEmpty && !cookie.value.isEmpty { out[cookie.name] = cookie.value }
            }
        }
        let attrs: Set<String> = ["path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "version", "priority"]
        for (k, v) in stringHeaders where k.lowercased() == "set-cookie" {
            for seg in v.components(separatedBy: CharacterSet(charactersIn: ";\n")) {
                let piece = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = piece.firstIndex(of: "=") else { continue }
                let rawName = String(piece[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanName: String
                if let comma = rawName.lastIndex(of: ",") {
                    cleanName = String(rawName[rawName.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                } else {
                    cleanName = rawName
                }
                let val = String(piece[piece.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanName.isEmpty && !val.isEmpty && !attrs.contains(cleanName.lowercased()) {
                    if out[cleanName] == nil { out[cleanName] = val }
                }
            }
        }
        return out
    }

    private static func formatCookieMap(_ cookies: [String: String]) -> String {
        cookies.keys.sorted().compactMap { k in
            guard let v = cookies[k], !v.isEmpty else { return nil }
            return "\(k)=\(v)"
        }.joined(separator: "; ")
    }

    private static func formEncode(_ params: [String: String]) -> String {
        params.keys.sorted().map { k in
            let ek = QuarkDriveClient.rfc3986EncodeQueryComponent(k)
            let ev = QuarkDriveClient.rfc3986EncodeQueryComponent(params[k] ?? "")
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }

    private static func sha1Hex(_ input: String) -> String {
        Insecure.SHA1.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func parentDirectoryPath(from fullPath: String, fallback: String) -> String {
        guard !fullPath.isEmpty else { return fallback }
        let dir = (fullPath as NSString).deletingLastPathComponent
        return (dir == "/" || dir == ".") ? "" : dir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func validMediaUrl(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil
        else {
            return nil
        }
        let lowerPath = url.path.lowercased()
        let blocked = [".jpg", ".jpeg", ".png", ".webp", ".gif"]
        if blocked.contains(where: { lowerPath.hasSuffix($0) }) { return nil }
        return url
    }

    private static func matchesRegex(_ text: String, pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func optInt(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func intVal(_ any: Any?) -> Int {
        optInt(any) ?? 0
    }

    private static func int64Val(_ any: Any?) -> Int64 {
        if let i = any as? Int64 { return i }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return 0
    }

    // MARK: - 6-11. Extended Mainstream Netdisk Adapters (Xunlei, Guangya, Tianyi, Yidong, 123Pan, PikPak)

    private struct GenericShareDescriptor {
        let shareCode: String
        let passcode: String
        let fid: String
        let initialDirId: String
        let normalizedShareUrl: String
    }

    private static func applyCredentialHeaders(
        driveKey: String,
        rawCredential: String,
        into headers: inout [String: String]
    ) {
        let clean = NetdiskSessionValidator.extractCleanCredential(driveKey: driveKey, credential: rawCredential)
        guard !clean.isEmpty else { return }
        let lower = clean.lowercased()
        if lower.hasPrefix("bearer ") || lower.hasPrefix("basic ") {
            headers["Authorization"] = clean
        } else if clean.contains("=") {
            headers["Cookie"] = clean
            if driveKey == "pan123" {
                let pairs = NetdiskSessionValidator.parseCookiePairs(clean)
                if let authTok = pairs["authorToken"] ?? pairs["authortoken"], !authTok.isEmpty {
                    headers["Authorization"] = "Bearer \(authTok)"
                }
            }
        } else {
            headers["Authorization"] = "Bearer \(clean)"
        }
    }

    private func parseGenericShareDescriptor(
        _ rawUrl: String,
        provider: String,
        defaultSharePrefix: String
    ) throws -> GenericShareDescriptor {
        let allowCodeAsPasscode = provider != "tianyi"
        if let comps = URLComponents(string: rawUrl),
           let scheme = comps.scheme?.lowercased(),
           (scheme == "mmcloud" || scheme == "mmwogg" || scheme == "mm\(provider)" || (provider == "pan123" && scheme == "mm123"))
        {
            let q = comps.queryItems ?? []
            let innerShare = q.first(where: { ["share", "url", "link"].contains($0.name.lowercased()) })?.value ?? ""
            let fid = q.first(where: { ["fid", "file_id", "id"].contains($0.name.lowercased()) })?.value ?? ""
            let parent = q.first(where: { ["parent", "pdir_fid", "dir"].contains($0.name.lowercased()) })?.value ?? ""
            let outerPwd = Self.extractQueryPasscode(from: q, allowCodeKey: allowCodeAsPasscode)
            if !innerShare.isEmpty {
                let inner = try parseGenericShareDescriptor(innerShare, provider: provider, defaultSharePrefix: defaultSharePrefix)
                let effPass = outerPwd.isEmpty ? inner.passcode : outerPwd
                let effNorm = effPass.isEmpty
                    ? inner.normalizedShareUrl
                    : CloudShareUrlNormalizer.attachPasscodeIfMissing(inner.normalizedShareUrl, context: "pwd=\(effPass)")
                return GenericShareDescriptor(
                    shareCode: inner.shareCode,
                    passcode: effPass,
                    fid: fid.isEmpty ? inner.fid : fid,
                    initialDirId: parent.isEmpty ? inner.initialDirId : parent,
                    normalizedShareUrl: effNorm
                )
            }
            let code = comps.path.split(separator: "/").last.map(String.init)
                ?? q.first(where: { ["share_code", "share_id", "code", "id"].contains($0.name.lowercased()) })?.value
                ?? ""
            guard !code.isEmpty else {
                throw MarcoError.invalidFormat("\(NetdiskProvider.fromKey(provider)?.displayName ?? provider)分享链接缺少分享标识")
            }
            var norm = "\(defaultSharePrefix)\(code)"
            if !outerPwd.isEmpty { norm += "?pwd=\(outerPwd)" }
            return GenericShareDescriptor(shareCode: code, passcode: outerPwd, fid: fid, initialDirId: parent, normalizedShareUrl: norm)
        }

        let cleaned = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(rawUrl)) ?? rawUrl
        guard let comps = URLComponents(string: cleaned) else {
            throw MarcoError.invalidFormat("网盘分享地址格式无效")
        }
        let q = comps.queryItems ?? []
        var pwd = Self.extractQueryPasscode(from: q, allowCodeKey: allowCodeAsPasscode)
        if pwd.isEmpty {
            pwd = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: rawUrl)
                ?? ""
        }
        let parts = comps.path.split(separator: "/").map(String.init)

        var code = ""
        var initialDir = ""
        switch provider {
        case "tianyi":
            if let codeQuery = q.first(where: { $0.name.lowercased() == "code" })?.value, !codeQuery.isEmpty {
                code = codeQuery
            } else if parts.count >= 2 && ["t", "s"].contains(parts[0].lowercased()) {
                code = parts[1]
            } else if let frag = comps.fragment, !frag.isEmpty {
                if let qIdx = frag.firstIndex(of: "?") {
                    let fq = String(frag[frag.index(after: qIdx)...])
                    for pair in fq.components(separatedBy: "&") {
                        let kv = pair.components(separatedBy: "=")
                        if kv.count >= 2 && kv[0].lowercased() == "code" && !kv[1].isEmpty {
                            code = kv[1]
                            break
                        }
                    }
                }
                if code.isEmpty {
                    let fParts = frag.components(separatedBy: "?").first?
                        .split(separator: "/").map(String.init) ?? []
                    if let idx = fParts.firstIndex(where: { ["t", "s"].contains($0.lowercased()) }),
                       idx + 1 < fParts.count
                    {
                        code = fParts[idx + 1]
                    }
                }
            }
        case "yidong":
            if parts.count >= 3 && (parts[0].lowercased() == "w" || parts[0].lowercased() == "link") {
                code = parts[2]
            } else if let rawQuery = comps.query, !rawQuery.isEmpty {
                code = rawQuery.components(separatedBy: "&").first(where: { !$0.contains("=") }) ?? ""
            }
            if code.isEmpty, let frag = comps.fragment, !frag.isEmpty {
                if let qIdx = frag.firstIndex(of: "?") {
                    let fq = String(frag[frag.index(after: qIdx)...])
                    code = fq.components(separatedBy: "&").first(where: { !$0.contains("=") }) ?? ""
                } else {
                    code = frag.split(separator: "/").last.map(String.init) ?? ""
                }
            }
        case "pan123":
            if parts.count >= 2 && parts[0].lowercased() == "s" {
                var key = parts[1]
                if key.lowercased().hasSuffix(".html") { key = String(key.dropLast(5)) }
                code = key
            }
        case "pikpak":
            if parts.count >= 2 && parts[0].lowercased() == "s" {
                code = parts[1]
                if parts.count >= 3 { initialDir = parts[2] }
            }
        default:
            if parts.count >= 2 && ["s", "share"].contains(parts[0].lowercased()) {
                code = parts[1]
            } else if let frag = comps.fragment, !frag.isEmpty {
                let fParts = frag.split(separator: "/").map(String.init)
                if fParts.count >= 2 && ["s", "share"].contains(fParts[0].lowercased()) {
                    code = fParts[1].components(separatedBy: "?").first ?? fParts[1]
                }
            }
        }

        guard !code.isEmpty else {
            throw MarcoError.invalidFormat("\(NetdiskProvider.fromKey(provider)?.displayName ?? provider)分享链接格式无效")
        }
        let finalNorm = pwd.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(pwd)")
        return GenericShareDescriptor(shareCode: code, passcode: pwd, fid: "", initialDirId: initialDir, normalizedShareUrl: finalNorm)
    }

    // MARK: 6. Xunlei Cloud Drive

    private func listXunleiShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "xunlei", defaultSharePrefix: "https://pan.xunlei.com/s/")
        var reqHeaders: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://pan.xunlei.com",
            "Referer": "https://pan.xunlei.com/",
            "Accept": "application/json",
        ]
        if let rawCred = cookieProvider?("xunlei") {
            Self.applyCredentialHeaders(driveKey: "xunlei", rawCredential: rawCred, into: &reqHeaders)
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var pending: [(id: String, path: String)] = [(parsed.initialDirId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()
        var shareTitle = ""
        var passCodeToken = ""

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            var pageToken = ""
            for _ in 0..<50 {
                try Task.checkCancellation()
                var query: [String: String] = [
                    "share_id": parsed.shareCode,
                    "limit": "\(Self.pageSize)",
                    "parent_id": dir.id,
                ]
                if !parsed.passcode.isEmpty { query["pass_code"] = parsed.passcode }
                if !passCodeToken.isEmpty { query["pass_code_token"] = passCodeToken }
                if !pageToken.isEmpty { query["page_token"] = pageToken }

                let endpoint = try buildUrl(base: "https://api-pan.xunlei.com", path: "/drive/v1/share", query: query)
                let (obj, _) = try await sendJsonRequest(url: endpoint, method: "GET", headers: reqHeaders)
                if passCodeToken.isEmpty {
                    passCodeToken = Self.str(obj["pass_code_token"])
                }
                if shareTitle.isEmpty {
                    shareTitle = Self.str(obj["title"])
                }
                let rows = (obj["files"] as? [[String: Any]]) ?? []
                for row in rows {
                    let fid = Self.str(row["id"])
                    let name = Self.str(row["name"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let kind = Self.str(row["kind"]).lowercased()
                    let isDir = kind == "drive#folder"
                    let size = Self.int64Val(row["size"])
                    let ext = (name as NSString).pathExtension.lowercased()
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                    if isDir {
                        if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                            pending.append((fid, fullPath))
                        }
                    } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "xunlei",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        files.append(CloudShareFileEntry(
                            provider: "xunlei",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: passCodeToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "xunlei",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "xunlei",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: passCodeToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: subUri
                        ))
                    }
                }
                pageToken = Self.str(obj["next_page_token"])
                if pageToken.isEmpty || rows.isEmpty { break }
            }
        }

        return CloudShareListResult(
            provider: "xunlei",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: shareTitle,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolveXunleiPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "xunlei") ?? ""
        guard NetdiskSessionValidator.isUsable(driveKey: "xunlei", credential: rawCred) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "xunlei",
                message: "请先在「设置 -> 4K 网盘账号」登录我的迅雷（迅雷云盘）"
            )
        }
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "xunlei", defaultSharePrefix: "https://pan.xunlei.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://pan.xunlei.com",
            "Referer": "https://pan.xunlei.com/",
            "Accept": "application/json",
        ]
        Self.applyCredentialHeaders(driveKey: "xunlei", rawCredential: rawCred, into: &headers)

        let listing = try await listXunleiShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("迅雷云盘分享中未找到可播放视频")
        }

        let fileUrl = try buildUrl(base: "https://api-pan.xunlei.com", path: "/drive/v1/files/\(file.fid)", query: [:])
        let (fileObj, _) = try await sendJsonRequest(url: fileUrl, method: "GET", headers: headers, driveKey: "xunlei")
        if Self.str(fileObj["error"]).lowercased() == "unauthenticated" || Self.optInt(fileObj["error_code"]) == 16 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "xunlei",
                message: "迅雷云盘授权已过期，请重新扫码或授权登录"
            )
        }
        let directUrl = Self.extractDirectLinkFromDriveFile(fileObj)
        guard let mediaUrl = directUrl else {
            throw MarcoError.networkFailure("迅雷云盘未返回有效直链，请检查登录会话状态")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: headers,
            isProxied: false,
            kernelLabel: "迅雷原画",
            resolutionBadge: badge.isEmpty ? "迅雷 4K" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    // MARK: 7. Guangya Cloud Drive

    private func listGuangyaShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "guangya", defaultSharePrefix: "https://pan.guangyapan.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://pan.guangyapan.com",
            "Referer": "https://pan.guangyapan.com/",
            "Accept": "application/json",
        ]
        if let rawCred = cookieProvider?("guangya") {
            Self.applyCredentialHeaders(driveKey: "guangya", rawCredential: rawCred, into: &headers)
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var pending: [(id: String, path: String)] = [(parsed.initialDirId.isEmpty ? "0" : parsed.initialDirId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            var query: [String: String] = [
                "share_code": parsed.shareCode,
                "parent_id": dir.id,
                "page": "1",
                "size": "\(Self.pageSize)",
            ]
            if !parsed.passcode.isEmpty { query["pwd"] = parsed.passcode }

            let url = try buildUrl(base: "https://pan.guangyapan.com", path: "/api/v1/share/list", query: query)
            let (obj, _) = try await sendJsonRequest(url: url, method: "GET", headers: headers)
            let dataObj = (obj["data"] as? [String: Any]) ?? obj
            let rows = (dataObj["list"] as? [[String: Any]]) ?? (dataObj["files"] as? [[String: Any]]) ?? []
            for row in rows {
                let fid = Self.str(row["file_id"] ?? row["id"] ?? row["fid"])
                let name = Self.str(row["file_name"] ?? row["name"])
                guard !fid.isEmpty, !name.isEmpty else { continue }
                let isDir = ((row["is_dir"] as? Bool) == true) || ((row["dir"] as? Bool) == true) || Self.intVal(row["type"]) == 1
                let size = Self.int64Val(row["size"] ?? row["file_size"])
                let ext = (name as NSString).pathExtension.lowercased()
                let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                if isDir {
                    if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                        pending.append((fid, fullPath))
                    }
                } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                    let playUri = Self.buildMmCloudUri(
                        provider: "guangya",
                        shareUrl: parsed.normalizedShareUrl,
                        fid: fid,
                        parent: dir.id,
                        name: name,
                        size: size,
                        path: fullPath
                    )
                    files.append(CloudShareFileEntry(
                        provider: "guangya",
                        fid: fid,
                        fileName: name,
                        parentDirId: dir.id,
                        directoryPath: dir.path,
                        size: size,
                        passcode: parsed.passcode,
                        shareUrl: parsed.normalizedShareUrl,
                        playUrl: playUri
                    ))
                } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                    let subUri = Self.buildMmCloudUri(
                        provider: "guangya",
                        shareUrl: parsed.normalizedShareUrl,
                        fid: fid,
                        parent: dir.id,
                        name: name,
                        size: size,
                        path: fullPath
                    )
                    subtitles.append(CloudShareFileEntry(
                        provider: "guangya",
                        fid: fid,
                        fileName: name,
                        parentDirId: dir.id,
                        directoryPath: dir.path,
                        size: size,
                        passcode: parsed.passcode,
                        shareUrl: parsed.normalizedShareUrl,
                        playUrl: subUri
                    ))
                }
            }
        }

        return CloudShareListResult(
            provider: "guangya",
            normalizedShareUrl: parsed.normalizedShareUrl,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolveGuangyaPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "guangya") ?? ""
        guard NetdiskSessionValidator.isUsable(driveKey: "guangya", credential: rawCred) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "guangya",
                message: "请先在「设置 -> 4K 网盘账号」登录我的光鸭（光鸭云盘）"
            )
        }
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "guangya", defaultSharePrefix: "https://pan.guangyapan.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://pan.guangyapan.com",
            "Referer": "https://pan.guangyapan.com/",
            "Accept": "application/json",
            "Content-Type": "application/json",
        ]
        Self.applyCredentialHeaders(driveKey: "guangya", rawCredential: rawCred, into: &headers)

        let listing = try await listGuangyaShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("光鸭云盘分享中未找到可播放视频")
        }

        let dlUrl = try buildUrl(base: "https://pan.guangyapan.com", path: "/api/v1/share/download", query: [:])
        let (respObj, _) = try await sendJsonRequest(
            url: dlUrl,
            method: "POST",
            headers: headers,
            jsonBody: [
                "share_code": parsed.shareCode,
                "file_id": file.fid,
                "pwd": parsed.passcode,
            ],
            driveKey: "guangya"
        )
        if Self.optInt(respObj["code"]) == 401 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "guangya",
                message: "光鸭云盘授权已过期，请重新登录"
            )
        }
        let dataObj = (respObj["data"] as? [String: Any]) ?? respObj
        let rawMedia = Self.str(dataObj["download_url"] ?? dataObj["url"])
        guard let mediaUrl = Self.validMediaUrl(rawMedia) else {
            throw MarcoError.networkFailure("光鸭云盘未返回有效下载地址，请检查账号会话状态")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: headers.filter { $0.key.lowercased() != "content-type" },
            isProxied: false,
            kernelLabel: "光鸭原画",
            resolutionBadge: badge.isEmpty ? "光鸭 4K" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    // MARK: 8. Tianyi Cloud Drive (189)

    private func listTianyiShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "tianyi", defaultSharePrefix: "https://cloud.189.cn/t/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://cloud.189.cn",
            "Referer": "https://cloud.189.cn/",
            "Accept": "application/json;charset=UTF-8",
        ]
        if let rawCred = cookieProvider?("tianyi") {
            Self.applyCredentialHeaders(driveKey: "tianyi", rawCredential: rawCred, into: &headers)
        }

        let infoUrl = try buildUrl(
            base: "https://cloud.189.cn",
            path: "/api/open/share/getShareInfoByCodeV2.action",
            query: ["shareCode": parsed.shareCode]
        )
        let (infoObj, _) = try await sendJsonRequest(url: infoUrl, method: "GET", headers: headers)
        var shareId = Self.str(infoObj["shareId"])
        let rootFileId = Self.str(infoObj["fileId"])
        let shareMode = Self.str(infoObj["shareMode"]).isEmpty ? "3" : Self.str(infoObj["shareMode"])
        let isFolder = (infoObj["isFolder"] as? Bool) ?? true
        let rootName = Self.str(infoObj["fileName"])

        if shareId.isEmpty && !parsed.passcode.isEmpty {
            let checkUrl = try buildUrl(
                base: "https://cloud.189.cn",
                path: "/api/open/share/checkAccessCode.action",
                query: ["shareCode": parsed.shareCode, "accessCode": parsed.passcode]
            )
            if let (checkObj, _) = try? await sendJsonRequest(url: checkUrl, method: "GET", headers: headers) {
                let checkedId = Self.str(checkObj["shareId"])
                if !checkedId.isEmpty { shareId = checkedId }
            }
        }
        guard !shareId.isEmpty else {
            throw MarcoError.networkFailure("天翼云盘分享链接已失效或需要有效访问码")
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []

        if !isFolder && !rootFileId.isEmpty && !rootName.isEmpty {
            let size = Self.int64Val(infoObj["fileSize"])
            if Self.isVideoRow(infoObj, fileName: rootName, size: size) {
                let playUri = Self.buildMmCloudUri(
                    provider: "tianyi",
                    shareUrl: parsed.normalizedShareUrl,
                    fid: rootFileId,
                    parent: "-11",
                    name: rootName,
                    size: size,
                    path: rootName,
                    extra: ["share_id": shareId]
                )
                files.append(CloudShareFileEntry(
                    provider: "tianyi",
                    fid: rootFileId,
                    fileName: rootName,
                    parentDirId: "-11",
                    directoryPath: "",
                    size: size,
                    shareFidToken: shareId,
                    passcode: parsed.passcode,
                    shareUrl: parsed.normalizedShareUrl,
                    playUrl: playUri
                ))
            }
            return CloudShareListResult(
                provider: "tianyi",
                normalizedShareUrl: parsed.normalizedShareUrl,
                shareTitle: rootName,
                files: files,
                subtitles: subtitles
            )
        }

        var pending: [(id: String, path: String)] = [(rootFileId.isEmpty ? "-11" : rootFileId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            for page in 1...50 {
                try Task.checkCancellation()
                var query: [String: String] = [
                    "pageNum": "\(page)",
                    "pageSize": "\(Self.pageSize)",
                    "fileId": dir.id,
                    "shareDirFileId": dir.id,
                    "isFolder": "true",
                    "shareId": shareId,
                    "shareMode": shareMode,
                    "iconOption": "5",
                    "orderBy": "filename",
                    "descending": "false",
                ]
                if !parsed.passcode.isEmpty { query["accessCode"] = parsed.passcode }

                let listUrl = try buildUrl(
                    base: "https://cloud.189.cn",
                    path: "/api/open/share/listShareDir.action",
                    query: query
                )
                let (listObj, _) = try await sendJsonRequest(url: listUrl, method: "GET", headers: headers)
                let ao = (listObj["fileListAO"] as? [String: Any]) ?? listObj
                let folders = (ao["folderList"] as? [[String: Any]]) ?? []
                let fileRows = (ao["fileList"] as? [[String: Any]]) ?? []

                for folder in folders {
                    let fid = Self.str(folder["id"])
                    let name = Self.str(folder["name"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"
                    if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                        pending.append((fid, fullPath))
                    }
                }

                for row in fileRows {
                    let fid = Self.str(row["id"])
                    let name = Self.str(row["name"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let size = Self.int64Val(row["size"])
                    let ext = (name as NSString).pathExtension.lowercased()
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                    if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "tianyi",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath,
                            extra: ["share_id": shareId]
                        )
                        files.append(CloudShareFileEntry(
                            provider: "tianyi",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: shareId,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "tianyi",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath,
                            extra: ["share_id": shareId]
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "tianyi",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: shareId,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: subUri
                        ))
                    }
                }

                if folders.count + fileRows.count < Self.pageSize { break }
            }
        }

        return CloudShareListResult(
            provider: "tianyi",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: rootName,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolveTianyiPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "tianyi") ?? ""
        guard NetdiskSessionValidator.isUsable(driveKey: "tianyi", credential: rawCred) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "tianyi",
                message: "请先在「设置 -> 4K 网盘账号」登录我的天翼（天翼云盘）"
            )
        }
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "tianyi", defaultSharePrefix: "https://cloud.189.cn/t/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://cloud.189.cn",
            "Referer": "https://cloud.189.cn/",
            "Accept": "application/json;charset=UTF-8",
        ]
        Self.applyCredentialHeaders(driveKey: "tianyi", rawCredential: rawCred, into: &headers)

        let listing = try await listTianyiShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("天翼云盘分享中未找到可播放视频")
        }

        var dlQuery: [String: String] = ["fileId": file.fid, "dt": "1"]
        if !file.shareFidToken.isEmpty { dlQuery["shareId"] = file.shareFidToken }
        let dlUrl = try buildUrl(
            base: "https://cloud.189.cn",
            path: "/api/open/file/getFileDownloadUrl.action",
            query: dlQuery
        )
        let (dlObj, _) = try await sendJsonRequest(url: dlUrl, method: "GET", headers: headers, driveKey: "tianyi")
        let resCode = Self.str(dlObj["res_code"])
        if resCode == "InvalidSessionKey"
            || resCode == "UserInvalidOpenToken"
            || Self.optInt(dlObj["res_code"]) == 401
        {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "tianyi",
                message: "天翼云盘授权已过期，请重新登录更新会话"
            )
        }
        let rawMedia = Self.str(dlObj["fileDownloadUrl"])
        guard let mediaUrl = Self.validMediaUrl(rawMedia) else {
            throw MarcoError.networkFailure("天翼云盘未返回有效下载地址，请检查会话 Cookie")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: headers,
            isProxied: false,
            kernelLabel: "天翼原画",
            resolutionBadge: badge.isEmpty ? "天翼 4K" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    // MARK: 9. China Mobile Cloud Drive (Yidong / 139)

    private func listYidongShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "yidong", defaultSharePrefix: "https://caiyun.139.com/w/i/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://caiyun.139.com",
            "Referer": "https://caiyun.139.com/",
            "Accept": "application/json, text/plain, */*",
            "Content-Type": "application/json;charset=UTF-8",
        ]
        if let rawCred = cookieProvider?("yidong") {
            Self.applyCredentialHeaders(driveKey: "yidong", rawCredential: rawCred, into: &headers)
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var pending: [(id: String, path: String)] = [("root", "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()
        var shareTitle = ""

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            let payload: [String: Any] = [
                "getOutLinkInfoReq": [
                    "account": "",
                    "linkID": parsed.shareCode,
                    "passwd": parsed.passcode,
                    "caSrt": 1,
                    "coSrt": 1,
                    "srtDr": 1,
                    "bNum": 1,
                    "pCaID": dir.id,
                    "eNum": Self.pageSize,
                ],
                "commonAccountInfo": [
                    "account": "",
                    "accountType": 1,
                ],
            ]
            let url = try buildUrl(
                base: "https://share-kd-njs.yun.139.com",
                path: "/yun-share/richlifeApp/devapp/IOutLink/getOutLinkInfoV6",
                query: [:]
            )
            let (obj, _) = try await sendJsonRequest(url: url, method: "POST", headers: headers, jsonBody: payload)
            let dataObj = (obj["data"] as? [String: Any]) ?? obj
            if shareTitle.isEmpty {
                shareTitle = Self.str(dataObj["linkName"])
            }
            let folders = (dataObj["caLst"] as? [[String: Any]]) ?? []
            let fileRows = (dataObj["coLst"] as? [[String: Any]]) ?? []

            for folder in folders {
                let cid = Self.str(folder["path"])
                let name = Self.str(folder["caName"])
                guard !cid.isEmpty, !name.isEmpty else { continue }
                let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"
                if !visited.contains(cid) && !pending.contains(where: { $0.id == cid }) {
                    pending.append((cid, fullPath))
                }
            }

            for row in fileRows {
                let fid = Self.str(row["coID"] ?? row["path"])
                let name = Self.str(row["coName"])
                guard !fid.isEmpty, !name.isEmpty else { continue }
                let size = Self.int64Val(row["coSize"])
                let ext = (name as NSString).pathExtension.lowercased()
                let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                    let playUri = Self.buildMmCloudUri(
                        provider: "yidong",
                        shareUrl: parsed.normalizedShareUrl,
                        fid: fid,
                        parent: dir.id,
                        name: name,
                        size: size,
                        path: fullPath
                    )
                    files.append(CloudShareFileEntry(
                        provider: "yidong",
                        fid: fid,
                        fileName: name,
                        parentDirId: dir.id,
                        directoryPath: dir.path,
                        size: size,
                        passcode: parsed.passcode,
                        shareUrl: parsed.normalizedShareUrl,
                        playUrl: playUri
                    ))
                } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                    let subUri = Self.buildMmCloudUri(
                        provider: "yidong",
                        shareUrl: parsed.normalizedShareUrl,
                        fid: fid,
                        parent: dir.id,
                        name: name,
                        size: size,
                        path: fullPath
                    )
                    subtitles.append(CloudShareFileEntry(
                        provider: "yidong",
                        fid: fid,
                        fileName: name,
                        parentDirId: dir.id,
                        directoryPath: dir.path,
                        size: size,
                        passcode: parsed.passcode,
                        shareUrl: parsed.normalizedShareUrl,
                        playUrl: subUri
                    ))
                }
            }
        }

        return CloudShareListResult(
            provider: "yidong",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: shareTitle,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolveYidongPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "yidong") ?? ""
        guard NetdiskSessionValidator.isUsable(driveKey: "yidong", credential: rawCred) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "yidong",
                message: "请先在「设置 -> 4K 网盘账号」登录我的移动（中国移动云盘）"
            )
        }
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "yidong", defaultSharePrefix: "https://caiyun.139.com/w/i/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://caiyun.139.com",
            "Referer": "https://caiyun.139.com/",
            "Accept": "application/json, text/plain, */*",
            "Content-Type": "application/json;charset=UTF-8",
        ]
        Self.applyCredentialHeaders(driveKey: "yidong", rawCredential: rawCred, into: &headers)

        let listing = try await listYidongShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("中国移动云盘分享中未找到可播放视频")
        }

        let dlUrl = try buildUrl(
            base: "https://share-kd-njs.yun.139.com",
            path: "/yun-share/richlifeApp/devapp/IOutLink/dlFromOutLinkV3",
            query: [:]
        )
        let payload: [String: Any] = [
            "dlFromOutLinkReqV3": [
                "linkID": parsed.shareCode,
                "account": "",
                "coIDLst": ["item": [file.fid]],
                "passwd": parsed.passcode,
            ],
            "commonAccountInfo": [
                "account": "",
                "accountType": 1,
            ],
        ]
        let (respObj, _) = try await sendJsonRequest(
            url: dlUrl,
            method: "POST",
            headers: headers,
            jsonBody: payload,
            driveKey: "yidong"
        )
        let resCode = Self.str(respObj["resultCode"] ?? respObj["code"])
        if resCode == "401" || resCode == "100001" {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "yidong",
                message: "中国移动云盘授权已过期，请重新登录更新凭据"
            )
        }
        let dataObj = (respObj["data"] as? [String: Any]) ?? respObj
        let rawMedia = Self.str(dataObj["redrUrl"] ?? dataObj["cdnUrl"] ?? dataObj["url"])
        guard let mediaUrl = Self.validMediaUrl(rawMedia) else {
            throw MarcoError.networkFailure("中国移动云盘未返回有效下载地址，请检查登录凭据")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: headers.filter { $0.key.lowercased() != "content-type" },
            isProxied: false,
            kernelLabel: "移动云盘原画",
            resolutionBadge: badge.isEmpty ? "移动 4K" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    // MARK: 10. 123Pan Cloud Drive

    private func listPan123ShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "pan123", defaultSharePrefix: "https://www.123pan.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://www.123pan.com",
            "Referer": "https://www.123pan.com/",
            "Accept": "application/json",
            "Platform": "web",
            "App-Version": "3",
        ]
        if let rawCred = cookieProvider?("pan123") {
            Self.applyCredentialHeaders(driveKey: "pan123", rawCredential: rawCred, into: &headers)
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var pending: [(id: String, path: String)] = [(parsed.initialDirId.isEmpty ? "0" : parsed.initialDirId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            for page in 1...50 {
                try Task.checkCancellation()
                let listUrl = try buildUrl(
                    base: "https://www.123pan.com",
                    path: "/api/share/get",
                    query: [
                        "limit": "\(Self.pageSize)",
                        "next": "1",
                        "orderBy": "file_name",
                        "orderDirection": "asc",
                        "shareKey": parsed.shareCode,
                        "SharePwd": parsed.passcode,
                        "ParentFileId": dir.id,
                        "Page": "\(page)",
                    ]
                )
                let (obj, _) = try await sendJsonRequest(url: listUrl, method: "GET", headers: headers)
                let code = Self.intVal(obj["code"])
                if code != 0 {
                    let msg = Self.str(obj["message"])
                    throw MarcoError.networkFailure(msg.isEmpty ? "123 云盘分享链接已失效或提取码错误" : msg)
                }
                let dataObj = (obj["data"] as? [String: Any]) ?? [:]
                let rows = (dataObj["InfoList"] as? [[String: Any]]) ?? []
                if rows.isEmpty { break }

                for row in rows {
                    let fid = Self.str(row["FileId"])
                    let name = Self.str(row["FileName"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let isDir = Self.intVal(row["Type"]) == 1
                    let size = Self.int64Val(row["Size"])
                    let s3KeyFlag = Self.str(row["S3KeyFlag"])
                    let etag = Self.str(row["Etag"])
                    let ext = (name as NSString).pathExtension.lowercased()
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                    if isDir {
                        if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                            pending.append((fid, fullPath))
                        }
                    } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "pan123",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath,
                            extra: ["s3key": s3KeyFlag, "etag": etag]
                        )
                        files.append(CloudShareFileEntry(
                            provider: "pan123",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: s3KeyFlag,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            sha1: etag,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "pan123",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath,
                            extra: ["s3key": s3KeyFlag, "etag": etag]
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "pan123",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: s3KeyFlag,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            sha1: etag,
                            playUrl: subUri
                        ))
                    }
                }

                let nextMarker = Self.str(dataObj["Next"])
                if nextMarker == "-1" || rows.count < Self.pageSize { break }
            }
        }

        return CloudShareListResult(
            provider: "pan123",
            normalizedShareUrl: parsed.normalizedShareUrl,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolvePan123Playback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "pan123") ?? ""
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "pan123", defaultSharePrefix: "https://www.123pan.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://www.123pan.com",
            "Referer": "https://www.123pan.com/",
            "Accept": "application/json",
            "Content-Type": "application/json",
            "Platform": "web",
            "App-Version": "3",
        ]
        if !rawCred.isEmpty {
            Self.applyCredentialHeaders(driveKey: "pan123", rawCredential: rawCred, into: &headers)
        }

        let listing = try await listPan123ShareInternal(
            shareUrl: parsed.normalizedShareUrl,
            cookieProvider: { _ in rawCred.isEmpty ? nil : rawCred }
        )
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("123 云盘分享中未找到可播放视频")
        }

        let dlUrl = try buildUrl(base: "https://www.123pan.com", path: "/b/api/share/download/info", query: [:])
        let fileIdValue: Any
        if let numericId = Int64(file.fid) {
            fileIdValue = numericId
        } else {
            fileIdValue = file.fid
        }
        let (respObj, _) = try await sendJsonRequest(
            url: dlUrl,
            method: "POST",
            headers: headers,
            jsonBody: [
                "ShareKey": parsed.shareCode,
                "FileID": fileIdValue,
                "S3KeyFlag": file.shareFidToken,
                "Size": file.size,
                "Etag": file.sha1,
            ],
            driveKey: rawCred.isEmpty ? nil : "pan123"
        )
        let respCode = Self.optInt(respObj["code"])
        if !rawCred.isEmpty && respCode == 401 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "pan123",
                message: "123 云盘授权已过期，请重新登录更新凭据"
            )
        }
        let dataObj = (respObj["data"] as? [String: Any]) ?? [:]
        var rawDownload = Self.str(dataObj["DownloadURL"] ?? dataObj["DownloadUrl"])
        if let comps = URLComponents(string: rawDownload),
           let paramsB64 = comps.queryItems?.first(where: { $0.name == "params" })?.value,
           let decodedData = Data(base64Encoded: paramsB64),
           let decodedStr = String(data: decodedData, encoding: .utf8),
           decodedStr.lowercased().hasPrefix("http")
        {
            rawDownload = decodedStr
        }
        guard let mediaUrl = Self.validMediaUrl(rawDownload) else {
            if rawCred.isEmpty {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: "pan123",
                    message: "123 云盘未返回有效直链，请在「设置 -> 4K 网盘账号」登录我的 123"
                )
            }
            throw MarcoError.networkFailure("123 云盘未返回有效直链，请检查分享状态或登录状态")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Referer": "https://www.123pan.com/",
            ],
            isProxied: false,
            kernelLabel: "123 云盘原画",
            resolutionBadge: badge.isEmpty ? "123 原画" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    // MARK: 11. PikPak

    private func listPikpakShareInternal(
        shareUrl: String,
        cookieProvider: ((String) -> String?)?
    ) async throws -> CloudShareListResult {
        let parsed = try parseGenericShareDescriptor(shareUrl, provider: "pikpak", defaultSharePrefix: "https://mypikpak.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://mypikpak.com",
            "Referer": "https://mypikpak.com/",
            "Accept": "application/json",
        ]
        if let rawCred = cookieProvider?("pikpak") {
            Self.applyCredentialHeaders(driveKey: "pikpak", rawCredential: rawCred, into: &headers)
        }

        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var pending: [(id: String, path: String)] = [(parsed.initialDirId, "")]
        var visited = Set<String>()
        var seenFiles = Set<String>()
        var shareTitle = ""
        var passCodeToken = ""

        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            if cursor >= Self.maxDirectories { break }
            let dir = pending[cursor]
            cursor += 1
            guard visited.insert(dir.id).inserted else { continue }

            var pageToken = ""
            for _ in 0..<50 {
                try Task.checkCancellation()
                let isRoot = dir.id.isEmpty && passCodeToken.isEmpty
                let path = isRoot ? "/drive/v1/share" : "/drive/v1/share/detail"
                var query: [String: String] = [
                    "share_id": parsed.shareCode,
                    "limit": "\(Self.pageSize)",
                ]
                if !dir.id.isEmpty { query["parent_id"] = dir.id }
                if !parsed.passcode.isEmpty { query["pass_code"] = parsed.passcode }
                if !passCodeToken.isEmpty { query["pass_code_token"] = passCodeToken }
                if !pageToken.isEmpty { query["page_token"] = pageToken }

                let url = try buildUrl(base: "https://api-drive.mypikpak.com", path: path, query: query)
                let (obj, _) = try await sendJsonRequest(url: url, method: "GET", headers: headers)
                if passCodeToken.isEmpty {
                    passCodeToken = Self.str(obj["pass_code_token"])
                }
                if shareTitle.isEmpty {
                    shareTitle = Self.str(obj["title"])
                }
                let rows = (obj["files"] as? [[String: Any]]) ?? []
                for row in rows {
                    let fid = Self.str(row["id"])
                    let name = Self.str(row["name"])
                    guard !fid.isEmpty, !name.isEmpty else { continue }
                    let kind = Self.str(row["kind"]).lowercased()
                    let isDir = kind == "drive#folder"
                    let size = Self.int64Val(row["size"])
                    let ext = (name as NSString).pathExtension.lowercased()
                    let fullPath = dir.path.isEmpty ? name : "\(dir.path)/\(name)"

                    if isDir {
                        if !visited.contains(fid) && !pending.contains(where: { $0.id == fid }) {
                            pending.append((fid, fullPath))
                        }
                    } else if Self.isVideoRow(row, fileName: name, size: size) && seenFiles.insert(fid).inserted {
                        let playUri = Self.buildMmCloudUri(
                            provider: "pikpak",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        files.append(CloudShareFileEntry(
                            provider: "pikpak",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: passCodeToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: playUri
                        ))
                    } else if QuarkDriveClient.subtitleExtensions.contains(ext) && seenFiles.insert("sub:\(fid)").inserted {
                        let subUri = Self.buildMmCloudUri(
                            provider: "pikpak",
                            shareUrl: parsed.normalizedShareUrl,
                            fid: fid,
                            parent: dir.id,
                            name: name,
                            size: size,
                            path: fullPath
                        )
                        subtitles.append(CloudShareFileEntry(
                            provider: "pikpak",
                            fid: fid,
                            fileName: name,
                            parentDirId: dir.id,
                            directoryPath: dir.path,
                            size: size,
                            shareFidToken: passCodeToken,
                            passcode: parsed.passcode,
                            shareUrl: parsed.normalizedShareUrl,
                            playUrl: subUri
                        ))
                    }
                }
                pageToken = Self.str(obj["next_page_token"])
                if pageToken.isEmpty || rows.isEmpty { break }
            }
        }

        return CloudShareListResult(
            provider: "pikpak",
            normalizedShareUrl: parsed.normalizedShareUrl,
            shareTitle: shareTitle,
            files: files,
            subtitles: subtitles
        )
    }

    private func resolvePikpakPlayback(rawUrl: String, storage: IOSStorageManager?) async throws -> ResolvedPlayback {
        let rawCred = storage?.netdiskCredential(for: "pikpak") ?? ""
        guard NetdiskSessionValidator.isUsable(driveKey: "pikpak", credential: rawCred) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "pikpak",
                message: "请先在「设置 -> 4K 网盘账号」登录我的 PikPak"
            )
        }
        let parsed = try parseGenericShareDescriptor(rawUrl, provider: "pikpak", defaultSharePrefix: "https://mypikpak.com/s/")
        var headers: [String: String] = [
            "User-Agent": NetdiskService.desktopChromeUA,
            "Origin": "https://mypikpak.com",
            "Referer": "https://mypikpak.com/",
            "Accept": "application/json",
        ]
        let cleanCred = NetdiskSessionValidator.extractCleanCredential(driveKey: "pikpak", credential: rawCred)
        if !cleanCred.lowercased().hasPrefix("bearer ") && !cleanCred.contains("=") {
            // Try refresh_token exchange first; fall back to using token as Bearer directly
            if let authUrl = try? buildUrl(base: "https://user.mypikpak.com", path: "/v1/auth/token", query: [:]),
               let (tokenObj, _) = try? await sendJsonRequest(
                   url: authUrl,
                   method: "POST",
                   headers: headers.merging(["Content-Type": "application/json"]) { _, new in new },
                   jsonBody: [
                       "grant_type": "refresh_token",
                       "refresh_token": cleanCred,
                   ]
               ),
               let accessToken = (tokenObj["access_token"] as? String), !accessToken.isEmpty
            {
                headers["Authorization"] = "Bearer \(accessToken)"
            } else {
                headers["Authorization"] = "Bearer \(cleanCred)"
            }
        } else {
            Self.applyCredentialHeaders(driveKey: "pikpak", rawCredential: rawCred, into: &headers)
        }

        let listing = try await listPikpakShareInternal(shareUrl: parsed.normalizedShareUrl, cookieProvider: { _ in rawCred })
        let selected = Self.selectPlaybackFile(
            from: listing,
            preferredFid: parsed.fid,
            rawUrl: rawUrl
        )
        guard let file = selected else {
            throw MarcoError.networkFailure("PikPak 分享中未找到可播放视频")
        }

        let fileUrl = try buildUrl(base: "https://api-drive.mypikpak.com", path: "/drive/v1/files/\(file.fid)", query: [:])
        let (fileObj, _) = try await sendJsonRequest(url: fileUrl, method: "GET", headers: headers, driveKey: "pikpak")
        if Self.str(fileObj["error"]).lowercased() == "unauthenticated" || Self.optInt(fileObj["error_code"]) == 16 {
            throw MarcoError.netdiskSessionExpired(
                driveKey: "pikpak",
                message: "PikPak 授权已过期，请重新登录更新 Refresh Token"
            )
        }
        guard let mediaUrl = Self.extractDirectLinkFromDriveFile(fileObj) else {
            throw MarcoError.networkFailure("PikPak 未返回有效播放地址，请检查 Refresh Token / 登录状态")
        }

        let badge = NetdiskShareResolver.inferResolutionBadge(from: file.fileName, fallbackQuality: "auto")
        return ResolvedPlayback(
            originalUrl: mediaUrl.absoluteString,
            playableUrl: mediaUrl,
            headers: [
                "User-Agent": NetdiskService.desktopChromeUA,
                "Referer": "https://mypikpak.com/",
            ],
            isProxied: false,
            kernelLabel: "PikPak 原画",
            resolutionBadge: badge.isEmpty ? "PikPak 4K" : badge,
            subtitleUrls: file.subtitleUrls,
            containerHint: Self.inferContainerHint(url: mediaUrl, fileName: file.fileName)
        )
    }

    private static func extractDirectLinkFromDriveFile(_ fileObj: [String: Any]) -> URL? {
        if let webLink = validMediaUrl(str(fileObj["web_content_link"])) {
            return webLink
        }
        if let medias = fileObj["medias"] as? [[String: Any]] {
            for media in medias {
                if let linkObj = media["link"] as? [String: Any],
                   let u = validMediaUrl(str(linkObj["url"]))
                {
                    return u
                }
            }
        }
        if let links = fileObj["links"] as? [String: Any] {
            for (_, val) in links {
                if let info = val as? [String: Any],
                   let u = validMediaUrl(str(info["url"]))
                {
                    return u
                }
            }
        }
        return nil
    }
}

// MARK: - Extended 11-Drive CloudShareUrlNormalizer Helpers

public extension CloudShareUrlNormalizer {
    private static let xunleiHosts: Set<String> = [
        "pan.xunlei.com",
    ]

    private static let guangyaHosts: Set<String> = [
        "guangyapan.com",
        "www.guangyapan.com",
        "pan.guangyapan.com",
    ]

    private static let tianyiHosts: Set<String> = [
        "cloud.189.cn",
        "h5.cloud.189.cn",
        "m.cloud.189.cn",
        "189.cn",
    ]

    private static let yidongHosts: Set<String> = [
        "caiyun.139.com",
        "yun.139.com",
    ]

    private static let pan123RootDomains: [String] = [
        "123pan.com",
        "123pan.cn",
        "123684.com",
        "123865.com",
        "123912.com",
        "123592.com",
    ]

    private static let pan123Hosts: Set<String> = [
        "123pan.com",
        "www.123pan.com",
        "123pan.cn",
        "www.123pan.cn",
        "123684.com",
        "www.123684.com",
        "123865.com",
        "www.123865.com",
        "123912.com",
        "www.123912.com",
        "123592.com",
        "www.123592.com",
    ]

    private static let pikpakHosts: Set<String> = [
        "mypikpak.com",
        "www.mypikpak.com",
        "mypikpak.net",
        "www.mypikpak.net",
        "pikpak.me",
        "www.pikpak.me",
    ]

    static func extraSixCloudProviderForHost(_ host: String) -> String? {
        let normalized = DohResolver.stripHostBrackets(host)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if xunleiHosts.contains(normalized) { return "xunlei" }
        if guangyaHosts.contains(normalized) { return "guangya" }
        if tianyiHosts.contains(normalized) || normalized.hasSuffix(".cloud.189.cn") { return "tianyi" }
        if yidongHosts.contains(normalized) { return "yidong" }
        if pan123Hosts.contains(normalized)
            || pan123RootDomains.contains(where: { normalized == $0 || normalized.hasSuffix("." + $0) })
        {
            return "pan123"
        }
        if pikpakHosts.contains(normalized) { return "pikpak" }
        return nil
    }

    static func extraSixCloudProviderForCustomScheme(_ lower: String) -> String? {
        if lower.hasPrefix("mmxunlei://") || lower.hasPrefix("mmwogg://xunlei") || lower.hasPrefix("mmcloud://xunlei") {
            return "xunlei"
        }
        if lower.hasPrefix("mmguangya://") || lower.hasPrefix("mmwogg://guangya") || lower.hasPrefix("mmcloud://guangya") {
            return "guangya"
        }
        if lower.hasPrefix("mmtianyi://") || lower.hasPrefix("mmwogg://tianyi") || lower.hasPrefix("mmcloud://tianyi") {
            return "tianyi"
        }
        if lower.hasPrefix("mmyidong://") || lower.hasPrefix("mmwogg://yidong") || lower.hasPrefix("mmcloud://yidong") {
            return "yidong"
        }
        if lower.hasPrefix("mmpan123://") || lower.hasPrefix("mm123://")
            || lower.hasPrefix("mmwogg://pan123") || lower.hasPrefix("mmcloud://pan123")
            || lower.hasPrefix("mmwogg://123") || lower.hasPrefix("mmcloud://123")
        {
            return "pan123"
        }
        if lower.hasPrefix("mmpikpak://") || lower.hasPrefix("mmwogg://pikpak") || lower.hasPrefix("mmcloud://pikpak") {
            return "pikpak"
        }
        return nil
    }

    static func isValidExtraSixCloudSharePath(provider: String, comps: URLComponents) -> Bool {
        let path = comps.path
        switch provider {
        case "xunlei":
            return matchesExtendedPattern(path, pattern: #"^/s/[A-Za-z0-9_-]{4,128}/?$"#)
        case "guangya":
            return matchesExtendedPattern(path, pattern: #"^/(?:s|share)/[A-Za-z0-9_-]{3,128}/?$"#)
                || ((comps.fragment ?? "").lowercased().contains("/s/"))
        case "tianyi":
            let lowerFrag = (comps.fragment ?? "").lowercased()
            let hasFragCode = lowerFrag.contains("/t/") || lowerFrag.contains("code=")
            return matchesExtendedPattern(path, pattern: #"^/(?:t|s)/[A-Za-z0-9_-]{4,128}/?$"#)
                || ((path.lowercased() == "/web/share" || path.lowercased() == "/t")
                    && (comps.queryItems ?? []).contains(where: { $0.name.lowercased() == "code" && !($0.value ?? "").isEmpty }))
                || hasFragCode
        case "yidong":
            return matchesExtendedPattern(path, pattern: #"^/(?:m/i|w/i/[A-Za-z0-9_-]{4,128}|link/w/[A-Za-z0-9_-]{4,128})/?$"#)
                || ((comps.fragment ?? "").lowercased().contains("/m/i"))
                || ((comps.fragment ?? "").lowercased().contains("/w/i/"))
        case "pan123":
            return matchesExtendedPattern(path, pattern: #"^/s/[A-Za-z0-9_-]{4,128}(?:\.html)?/?$"#)
        case "pikpak":
            return matchesExtendedPattern(path, pattern: #"^/s/[A-Za-z0-9_-]{4,128}(?:/[A-Za-z0-9_-]{1,128})?/?$"#)
        default:
            return false
        }
    }

    static func extendedCloudProviderForHost(_ host: String) -> String? {
        return cloudProviderForHost(host)
    }

    static func extendedCloudProviderForUrl(_ raw: String) -> String? {
        return cloudProviderForUrl(raw)
    }

    static func extendedCloudProviderForShare(_ raw: String) -> String? {
        guard let normalized = try? normalizeExtendedCloudShareUrl(raw),
              let url = URL(string: normalized),
              let host = url.host
        else {
            return nil
        }
        return extendedCloudProviderForHost(host)
    }

    static func normalizeExtendedCloudShareUrl(
        _ raw: String,
        strictClipboard: Bool = false
    ) throws -> String? {
        return try normalizeCloudShareUrl(raw, strictClipboard: strictClipboard)
    }

    private static func matchesExtendedPattern(_ value: String, pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
}

