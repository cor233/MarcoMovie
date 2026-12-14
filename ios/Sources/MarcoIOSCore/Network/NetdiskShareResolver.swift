// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Resolves Netdisk share links across all 11 drives (Quark, UC, AliyunDrive, Baidu, 115,
/// Xunlei, Guangya, Tianyi, Yidong, 123Pan, and PikPak)
/// into multi-episode listings (anonymous share tree walk via `CloudShareClient`) and
/// playable 4K/1080P media streams backed by `NetdiskRangeProxyServer` or `LocalHeaderProxyServer`
/// with origin-isolated credentials.
public final class NetdiskShareResolver: @unchecked Sendable {
    public static let shared = NetdiskShareResolver()

    private let session: URLSession
    private let cloudShareClient: CloudShareClient
    private let upstreamFlightLock = NSLock()
    private var inFlightUpstreamResolves: [String: Task<ResolvedPlayback, Error>] = [:]
    private var inFlightUpstreamTokens: [String: UUID] = [:]

    public init(session: URLSession? = nil) {
        if let session = session {
            self.session = session
            self.cloudShareClient = CloudShareClient(session: session)
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 18
            cfg.timeoutIntervalForResource = 40
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
            let created = URLSession(configuration: cfg)
            self.session = created
            self.cloudShareClient = CloudShareClient(httpClient: ResilientHttpClient.shared)
        }
    }

    public init(cloudShareClient: CloudShareClient) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 40
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        self.session = URLSession(configuration: cfg)
        self.cloudShareClient = cloudShareClient
    }

    // MARK: - Detection & Policy

    public static func detectDriveKey(for rawUrl: String, lineName: String = "") -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopbackHttpUrl(trimmed) {
            return nil
        }
        if let normalizedProvider = CloudShareUrlNormalizer.extendedCloudProviderForUrl(trimmed) {
            return normalizedProvider
        }

        let lowerUrl = trimmed.lowercased()
        if lowerUrl.hasPrefix("mmquark://")
            || lowerUrl.hasPrefix("mmwogg://quark")
            || lowerUrl.hasPrefix("mmcloud://quark")
            || lowerUrl.contains("drive.quark.cn/")
            || lowerUrl.contains("pan.quark.com/")
            || lowerUrl.contains("quark.cn/")
            || lowerUrl.contains("quark.com/")
        {
            return "quark"
        }
        if lowerUrl.hasPrefix("mmwogg://uc")
            || lowerUrl.hasPrefix("mmcloud://uc")
            || lowerUrl.contains("drive.uc.cn/")
            || lowerUrl.contains("fast.uc.cn/")
            || lowerUrl.contains(".uc.cn/")
            || lowerUrl.contains("ucweb.com/")
        {
            return "uc"
        }
        if lowerUrl.hasPrefix("mmwogg://baidu") || lowerUrl.hasPrefix("mmcloud://baidu") || lowerUrl.contains("pan.baidu.com/") || lowerUrl.contains(".baidu.com/") || lowerUrl.contains("baidupcs.com/") {
            return "baidu"
        }
        if lowerUrl.hasPrefix("mmwogg://ali") || lowerUrl.hasPrefix("mmcloud://ali")
            || lowerUrl.contains("alipan.com/")
            || lowerUrl.contains("aliyundrive.com/")
            || lowerUrl.contains("aliyundrive.net/")
            || lowerUrl.contains("aliyunpds.com/")
            || lowerUrl.contains("alicloudccp.com/")
        {
            return "ali"
        }
        if lowerUrl.hasPrefix("mm115://")
            || lowerUrl.hasPrefix("mmwogg://115")
            || lowerUrl.hasPrefix("mmcloud://115")
            || lowerUrl.contains("115.com/s/")
            || lowerUrl.contains("115cdn.com/")
            || lowerUrl.contains("115cdn.net/")
            || lowerUrl.contains("anxia.com/s/")
        {
            return "115"
        }
        if lowerUrl.hasPrefix("mmxunlei://")
            || lowerUrl.hasPrefix("mmwogg://xunlei")
            || lowerUrl.hasPrefix("mmcloud://xunlei")
            || lowerUrl.contains("pan.xunlei.com/")
            || lowerUrl.contains(".xunlei.com/")
            || lowerUrl.contains("xunleicdn.com/")
        {
            return "xunlei"
        }
        if lowerUrl.hasPrefix("mmguangya://")
            || lowerUrl.hasPrefix("mmwogg://guangya")
            || lowerUrl.hasPrefix("mmcloud://guangya")
            || lowerUrl.contains("guangyapan.com/")
        {
            return "guangya"
        }
        if lowerUrl.hasPrefix("mmtianyi://")
            || lowerUrl.hasPrefix("mmwogg://tianyi")
            || lowerUrl.hasPrefix("mmcloud://tianyi")
            || lowerUrl.contains("h5.cloud.189.cn/")
            || lowerUrl.contains("m.cloud.189.cn/")
            || lowerUrl.contains("cloud.189.cn/")
            || lowerUrl.contains(".189.cn/")
            || lowerUrl.contains("189.cn/")
        {
            return "tianyi"
        }
        if lowerUrl.hasPrefix("mmyidong://")
            || lowerUrl.hasPrefix("mmwogg://yidong")
            || lowerUrl.hasPrefix("mmcloud://yidong")
            || lowerUrl.contains("caiyun.139.com/")
            || lowerUrl.contains("yun.139.com/")
            || lowerUrl.contains(".139.com/")
        {
            return "yidong"
        }
        if lowerUrl.hasPrefix("mmpan123://")
            || lowerUrl.hasPrefix("mm123://")
            || lowerUrl.hasPrefix("mmwogg://pan123")
            || lowerUrl.hasPrefix("mmcloud://pan123")
            || lowerUrl.hasPrefix("mmwogg://123")
            || lowerUrl.hasPrefix("mmcloud://123")
            || lowerUrl.contains("123pan.com/")
            || lowerUrl.contains("123pan.cn/")
            || lowerUrl.contains("123684.com/")
            || lowerUrl.contains("123865.com/")
            || lowerUrl.contains("123912.com/")
            || lowerUrl.contains("123592.com/")
            || lowerUrl.contains("cjjd19.com/")
        {
            return "pan123"
        }
        if lowerUrl.hasPrefix("mmpikpak://")
            || lowerUrl.hasPrefix("mmwogg://pikpak")
            || lowerUrl.hasPrefix("mmcloud://pikpak")
            || lowerUrl.contains("mypikpak.com/")
            || lowerUrl.contains("mypikpak.net/")
        {
            return "pikpak"
        }

        let lowerLine = lineName.lowercased()
        if lowerLine.contains("夸父") || lowerLine.contains("夸克") { return "quark" }
        if lowerLine.contains("优汐") { return "uc" }
        if lowerLine.contains("嘟嘟") { return "baidu" }
        if lowerLine.contains("阿狸") { return "ali" }
        if lowerLine.contains("115") { return "115" }
        if lowerLine.contains("迅雷") || lowerLine.contains("xunlei") { return "xunlei" }
        if lowerLine.contains("光鸭") || lowerLine.contains("guangya") { return "guangya" }
        if lowerLine.contains("天翼") || lowerLine.contains("tianyi") || lowerLine.contains("189") { return "tianyi" }
        if lowerLine.contains("移动") || lowerLine.contains("彩云") || lowerLine.contains("yidong") || lowerLine.contains("139") { return "yidong" }
        if lowerLine.contains("123云盘") || lowerLine.contains("123 云盘") || lowerLine.contains("123网盘") || lowerLine.contains("123pan") || lowerLine.contains("pan123") || lowerLine.contains("我的 123") || lowerLine.contains("我的123") || lowerLine.contains("123原画") {
            return "pan123"
        }
        if lowerLine.contains("pikpak") { return "pikpak" }
        return nil
    }

    public static func isSharePageOrCustomScheme(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if isLoopbackHttpUrl(trimmed) {
            return false
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmquark://")
            || lower.hasPrefix("mmwogg://")
            || lower.hasPrefix("mmcloud://")
            || lower.hasPrefix("mmshare://")
            || lower.hasPrefix("mm115://")
            || lower.hasPrefix("mmxunlei://")
            || lower.hasPrefix("mmguangya://")
            || lower.hasPrefix("mmtianyi://")
            || lower.hasPrefix("mmyidong://")
            || lower.hasPrefix("mmpan123://")
            || lower.hasPrefix("mm123://")
            || lower.hasPrefix("mmpikpak://")
            || lower.hasPrefix("push://")
        {
            return true
        }
        if CloudShareUrlNormalizer.extendedCloudProviderForShare(rawUrl) != nil {
            return true
        }
        let sharePatterns = [
            "pan.quark.cn/s/",
            "drive.quark.cn/s/",
            "pan.quark.com/s/",
            "quark.cn/s/",
            "drive.uc.cn/s/",
            "fast.uc.cn/s/",
            "pan.baidu.com/s/",
            "pan.baidu.com/share/init",
            "alipan.com/s/",
            "aliyundrive.com/s/",
            "115.com/s/",
            "115cdn.com/s/",
            "anxia.com/s/",
            "pan.xunlei.com/s/",
            "guangyapan.com/",
            "h5.cloud.189.cn/",
            "m.cloud.189.cn/",
            "cloud.189.cn/",
            "189.cn/",
            "caiyun.139.com/",
            "yun.139.com/",
            "123pan.com/s/",
            "123pan.cn/s/",
            "123684.com/s/",
            "123865.com/s/",
            "123912.com/s/",
            "123592.com/s/",
            "mypikpak.com/s/",
            "mypikpak.net/s/",
        ]
        return sharePatterns.contains { lower.contains($0) }
    }

    private static func isLoopbackHttpUrl(_ rawUrl: String) -> Bool {
        guard let url = URL(string: rawUrl),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty
        else {
            return false
        }
        return ResilientHttpClient.isLoopbackHost(host)
    }

    public static func buildPolicy(
        driveKey: String,
        credential: String,
        extraHeaders: [String: String] = [:]
    ) -> NetdiskHeaderPolicy? {
        let canonical = NetdiskProvider.fromKey(driveKey)?.rawValue
            ?? driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let driveInfo = NetdiskDriveInfo.info(for: canonical),
              let originUrl = URL(string: driveInfo.defaultOrigin)
        else {
            return nil
        }

        let hasNativeCredential = !credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var headers = extraHeaders.filter { key, _ in
            let lower = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "x-ali-refresh-token" || lower == "refresh-token" || lower == "x-refresh-token" {
                return false
            }
            if hasNativeCredential && (lower == "cookie" || lower == "cookie2" || lower == "authorization" || lower == "proxy-authorization") {
                return false
            }
            if (canonical == "ali" || canonical == "pikpak") && lower == "authorization" {
                return false
            }
            return true
        }

        if canonical == "ali" {
            headers = headers.filter { $0.key.lowercased() != "referer" && $0.key.lowercased() != "user-agent" }
            headers["Referer"] = "https://www.aliyundrive.com/"
            headers["User-Agent"] = "Mozilla/5.0"
        } else {
            if headers.keys.allSatisfy({ $0.lowercased() != "origin" }) {
                headers["Origin"] = driveInfo.defaultOrigin
            }
            if headers.keys.allSatisfy({ $0.lowercased() != "referer" }) {
                headers["Referer"] = "\(driveInfo.defaultOrigin)/"
            }
            if headers.keys.allSatisfy({ $0.lowercased() != "user-agent" }) {
                headers["User-Agent"] = defaultUserAgent(for: canonical)
            }
            if canonical != "pikpak" {
                let cleanCred = NetdiskSessionValidator.extractCleanCredential(driveKey: canonical, credential: credential)
                let lowerClean = cleanCred.lowercased()
                if lowerClean.hasPrefix("bearer ") || lowerClean.hasPrefix("basic ") {
                    if headers.keys.allSatisfy({ $0.lowercased() != "authorization" }) {
                        headers["Authorization"] = cleanCred
                    }
                } else {
                    let cookieHeader = NetdiskSessionValidator.extractCookieHeader(driveKey: canonical, credential: credential)
                    if !cookieHeader.isEmpty && headers.keys.allSatisfy({ $0.lowercased() != "cookie" }) {
                        headers["Cookie"] = cookieHeader
                    }
                }
            }
        }

        return NetdiskHeaderPolicy(
            originUrl: originUrl,
            baseHeaders: headers,
            cookieDomains: driveInfo.trustedDomains,
            defaultUserAgent: defaultUserAgent(for: canonical)
        )
    }

    // MARK: - Anonymous Share Listing Delegation

    public func listShareFiles(
        rawUrl: String,
        storage: IOSStorageManager? = nil
    ) async throws -> CloudShareListResult {
        try await cloudShareClient.listShare(
            rawUrl: rawUrl,
            cookieProvider: storage.map { store in
                { provider in
                    let cred = store.netdiskCredential(for: provider)
                    return cred.isEmpty ? nil : cred
                }
            }
        )
    }

    public func listShareEpisodes(
        rawUrl: String,
        storage: IOSStorageManager? = nil
    ) async throws -> [CmsEpisode] {
        let listing = try await listShareFiles(rawUrl: rawUrl, storage: storage)
        return cloudShareClient.toEpisodes(listing)
    }

    public func resolveSubtitleTrack(
        rawUrl: String,
        titleHint: String? = nil,
        storage: IOSStorageManager?
    ) async throws -> ExternalSubtitleTrack? {
        try await cloudShareClient.resolveSubtitleDownload(
            rawUrl: rawUrl,
            titleHint: titleHint,
            storage: storage
        )
    }

    // MARK: - Main Playback Resolution Entrypoint

    public func resolvePlayback(
        rawUrl: String,
        lineName: String = "",
        extraHeaders: [String: String] = [:],
        qualityPreference: String = "auto",
        playerKernel: String = "range_proxy",
        storage: IOSStorageManager,
        rangeProxy: NetdiskRangeProxyServer?,
        headerProxy: LocalHeaderProxyServer? = nil,
        originalFileName: String = "",
        containerHint: String = ""
    ) async throws -> ResolvedPlayback {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let driveKey = Self.detectDriveKey(for: trimmed, lineName: lineName),
              let driveInfo = NetdiskDriveInfo.info(for: driveKey)
        else {
            throw MarcoError.invalidFormat("无法识别的网盘分享地址")
        }

        let resolvedTarget: (
            streamUrl: URL,
            policy: NetdiskHeaderPolicy,
            badge: String,
            upstreamContainerHint: String,
            subtitleUrls: [String],
            externalSubtitles: [ExternalSubtitleTrack],
            audioCodecHint: String
        )

        if Self.isSharePageOrCustomScheme(trimmed) {
            // Note: UC and 123Pan support anonymous guest fast-download before falling back to account login.
            if driveKey != "uc" && driveKey != "pan123" {
                let credential = storage.netdiskCredential(for: driveKey)
                guard NetdiskSessionValidator.isUsable(driveKey: driveKey, credential: credential) else {
                    throw MarcoError.netdiskAuthRequired(
                        driveKey: driveKey,
                        message: "请先在「设置 -> 4K 网盘账号」登录\(driveInfo.tvName)（\(driveInfo.providerName)）"
                    )
                }
            }

            let upstream = try await resolveUpstreamShareSingleFlight(
                driveKey: driveKey,
                rawUrl: trimmed,
                storage: storage,
                qualityPreference: qualityPreference
            )

            let strippedExtraKeys: Set<String> = [
                "cookie",
                "cookie2",
                "authorization",
                "proxy-authorization",
                "x-ali-refresh-token",
                "refresh-token",
                "x-refresh-token",
            ]
            var mergedHeaders = extraHeaders.filter { key, _ in
                !strippedExtraKeys.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            for (k, v) in upstream.headers {
                let lowerKey = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if (driveKey == "ali" || driveKey == "pikpak") && lowerKey == "authorization" { continue }
                mergedHeaders = mergedHeaders.filter { $0.key.lowercased() != lowerKey }
                mergedHeaders[k] = v
            }

            let originUrl = URL(string: driveInfo.defaultOrigin) ?? upstream.playableUrl
            let ua = mergedHeaders.first(where: { $0.key.lowercased() == "user-agent" })?.value
                ?? Self.defaultUserAgent(for: driveKey)
            let policy = NetdiskHeaderPolicy(
                originUrl: originUrl,
                baseHeaders: mergedHeaders,
                cookieDomains: driveInfo.trustedDomains,
                defaultUserAgent: ua
            )
            resolvedTarget = (
                upstream.playableUrl,
                policy,
                upstream.resolutionBadge,
                upstream.containerHint,
                upstream.subtitleUrls,
                upstream.externalSubtitles,
                upstream.audioCodecHint
            )
        } else {
            let credential = storage.netdiskCredential(for: driveKey)
            guard NetdiskSessionValidator.isUsable(driveKey: driveKey, credential: credential) else {
                throw MarcoError.netdiskAuthRequired(
                    driveKey: driveKey,
                    message: "请先在「设置 -> 4K 网盘账号」登录\(driveInfo.tvName)（\(driveInfo.providerName)）"
                )
            }
            guard let directUrl = URL(string: CmsParser.normalizeUrl(trimmed)),
                  let policy = Self.buildPolicy(driveKey: driveKey, credential: credential, extraHeaders: extraHeaders)
            else {
                throw MarcoError.invalidFormat("无效的网盘直链地址")
            }
            let inferredBadge = Self.inferResolutionBadge(from: trimmed, fallbackQuality: qualityPreference)
            resolvedTarget = (directUrl, policy, inferredBadge, "", [], [], "")
        }

        let effectiveFileName: String = {
            let clean = originalFileName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
            if let comps = URLComponents(string: trimmed),
               let nameParam = comps.queryItems?.first(where: {
                   ["name", "filename", "file", "fname"].contains($0.name.lowercased())
               })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !nameParam.isEmpty
            {
                return nameParam
            }
            return ""
        }()

        let effectiveContainerHint: String = {
            let up = resolvedTarget.upstreamContainerHint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !up.isEmpty { return up }
            return containerHint.trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        let normalizedEffectiveHint = effectiveContainerHint
            .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
            .lowercased()

        let inferredMedia = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
            contentTypeHint: effectiveContainerHint.isEmpty ? nil : effectiveContainerHint,
            upstreamContentType: nil,
            contentDisposition: nil,
            url: resolvedTarget.streamUrl,
            originalFileName: effectiveFileName.isEmpty ? nil : effectiveFileName
        )
        let inferredMime = inferredMedia.mimeType
        let inferredContainer = inferredMedia.fileExtension ?? normalizedEffectiveHint

        let lowerPath = resolvedTarget.streamUrl.path.lowercased()
        let lowerAbs = resolvedTarget.streamUrl.absoluteString.lowercased()
        let lowerQuery = (resolvedTarget.streamUrl.query ?? "").lowercased()
        let isHls = lowerPath.hasSuffix(".m3u8")
            || lowerAbs.contains(".m3u8")
            || lowerPath.contains("/m3u8")
            || lowerQuery.contains("type=m3u8_auto_4k")
            || lowerQuery.contains("type=m3u8")
            || lowerQuery.contains("format=m3u8")
            || lowerQuery.contains("type=hls")
            || lowerQuery.contains("format=hls")
            || normalizedEffectiveHint == "m3u8"
            || inferredContainer == "m3u8"

        if isHls, let headerProxy = headerProxy {
            let outbound = resolvedTarget.policy.headers(for: resolvedTarget.streamUrl)
            let (sessionId, loopback) = try await headerProxy.registerStreamWithId(
                url: resolvedTarget.streamUrl,
                policy: resolvedTarget.policy
            )
            return ResolvedPlayback(
                originalUrl: resolvedTarget.streamUrl.absoluteString,
                playableUrl: loopback,
                headers: outbound,
                isProxied: true,
                kernelLabel: "HLS 代理硬解",
                resolutionBadge: resolvedTarget.badge.isEmpty ? "HLS" : resolvedTarget.badge,
                headerProxySessionId: sessionId,
                subtitleUrls: resolvedTarget.subtitleUrls,
                externalSubtitles: resolvedTarget.externalSubtitles,
                containerHint: "m3u8",
                audioCodecHint: resolvedTarget.audioCodecHint
            )
        }

        if playerKernel != "avkit", let rangeProxy = rangeProxy {
            let (resourceId, proxyUrl) = try await rangeProxy.registerStream(
                url: resolvedTarget.streamUrl,
                policy: resolvedTarget.policy,
                contentTypeHint: inferredMime,
                originalFileName: effectiveFileName.isEmpty ? nil : effectiveFileName,
                driveKey: driveKey
            )
            let effectiveWorkers = NetdiskRangeProxyServer.recommendedMaxWorkers(
                for: resolvedTarget.streamUrl,
                policy: resolvedTarget.policy,
                driveKey: driveKey,
                configuredWorkers: rangeProxy.workers
            )
            return ResolvedPlayback(
                originalUrl: resolvedTarget.streamUrl.absoluteString,
                playableUrl: proxyUrl,
                headers: [:],
                isProxied: true,
                kernelLabel: "\(effectiveWorkers) 线程分片代理",
                resolutionBadge: resolvedTarget.badge,
                rangeProxyResourceId: resourceId,
                subtitleUrls: resolvedTarget.subtitleUrls,
                externalSubtitles: resolvedTarget.externalSubtitles,
                containerHint: inferredContainer,
                audioCodecHint: resolvedTarget.audioCodecHint
            )
        }

        let fallbackHeaders = resolvedTarget.policy.headers(for: resolvedTarget.streamUrl)
        if let headerProxy = headerProxy {
            let (sessionId, loopback) = try await headerProxy.registerStreamWithId(
                url: resolvedTarget.streamUrl,
                policy: resolvedTarget.policy
            )
            return ResolvedPlayback(
                originalUrl: resolvedTarget.streamUrl.absoluteString,
                playableUrl: loopback,
                headers: fallbackHeaders,
                isProxied: true,
                kernelLabel: "AVPlayer 硬解",
                resolutionBadge: resolvedTarget.badge,
                headerProxySessionId: sessionId,
                subtitleUrls: resolvedTarget.subtitleUrls,
                externalSubtitles: resolvedTarget.externalSubtitles,
                containerHint: inferredContainer,
                audioCodecHint: resolvedTarget.audioCodecHint
            )
        }

        return ResolvedPlayback(
            originalUrl: resolvedTarget.streamUrl.absoluteString,
            playableUrl: resolvedTarget.streamUrl,
            headers: fallbackHeaders,
            isProxied: false,
            kernelLabel: "AVPlayer 硬解",
            resolutionBadge: resolvedTarget.badge,
            subtitleUrls: resolvedTarget.subtitleUrls,
            externalSubtitles: resolvedTarget.externalSubtitles,
            containerHint: inferredContainer,
            audioCodecHint: resolvedTarget.audioCodecHint
        )
    }

    // MARK: - Single-Flight Upstream Coalescing

    private func upstreamSingleFlightKey(
        driveKey: String,
        rawUrl: String,
        storage: IOSStorageManager,
        qualityPreference: String
    ) -> String {
        let normalizedShareUrl: String
        let fid: String
        if driveKey == "quark", let parsed = QuarkDriveClient.parseShareUrl(rawUrl) {
            normalizedShareUrl = parsed.normalizedShareUrl
            fid = parsed.fid
        } else {
            let descriptor = Self.parseShareDescriptor(rawUrl)
            normalizedShareUrl = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(rawUrl)) ?? rawUrl
            fid = descriptor.fid
        }
        let qualityKey = qualityPreference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cred = storage.netdiskCredential(for: driveKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let credDigest = SHA256.hash(data: Data(cred.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(driveKey)|\(normalizedShareUrl)|\(fid)|\(qualityKey)|\(credDigest)"
    }

    private func resolveUpstreamShareSingleFlight(
        driveKey: String,
        rawUrl: String,
        storage: IOSStorageManager,
        qualityPreference: String
    ) async throws -> ResolvedPlayback {
        let flightKey = upstreamSingleFlightKey(
            driveKey: driveKey,
            rawUrl: rawUrl,
            storage: storage,
            qualityPreference: qualityPreference
        )

        upstreamFlightLock.lock()
        let sharedTask: Task<ResolvedPlayback, Error>
        if let existing = inFlightUpstreamResolves[flightKey] {
            sharedTask = existing
        } else {
            let flightToken = UUID()
            let created = Task<ResolvedPlayback, Error> {
                defer {
                    self.upstreamFlightLock.lock()
                    if self.inFlightUpstreamTokens[flightKey] == flightToken {
                        self.inFlightUpstreamResolves.removeValue(forKey: flightKey)
                        self.inFlightUpstreamTokens.removeValue(forKey: flightKey)
                    }
                    self.upstreamFlightLock.unlock()
                }
                return try await self.cloudShareClient.resolvePlayback(
                    rawUrl: rawUrl,
                    storage: storage,
                    preferredQuality: qualityPreference
                )
            }
            inFlightUpstreamResolves[flightKey] = created
            inFlightUpstreamTokens[flightKey] = flightToken
            sharedTask = created
        }
        upstreamFlightLock.unlock()

        return try await sharedTask.value
    }

    // MARK: - Descriptor & Badge Helpers

    public static func parseShareDescriptor(_ rawUrl: String) -> (shareId: String, passcode: String, fid: String) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(trimmed)) ?? trimmed
        guard let comps = URLComponents(string: normalized) else { return ("", "", "") }
        let qItems = comps.queryItems ?? []
        func qVal(_ names: [String]) -> String {
            for n in names {
                if let v = qItems.first(where: { $0.name.lowercased() == n })?.value, !v.isEmpty { return v }
            }
            return ""
        }

        // Unwrap nested `share=` query param in `mmcloud://` references
        if let innerShare = qItems.first(where: { $0.name.lowercased() == "share" })?.value, !innerShare.isEmpty {
            let inner = parseShareDescriptor(innerShare)
            let outerFid = qVal(["fid", "file_id", "fs_id", "pc", "pick_code"])
            return (inner.shareId, inner.passcode, outerFid.isEmpty ? inner.fid : outerFid)
        }

        var shareId = qVal(["pwd_id", "share_id", "share_code", "surl", "shorturl", "id"])
        let passcode = qVal(["pwd", "passcode", "share_pwd", "sharepwd", "receive_code", "accesscode", "password", "code"])
        var fid = qVal(["fid", "file_id", "fs_id", "pc", "pick_code"])

        if shareId.isEmpty {
            let parts = comps.path.split(separator: "/").map(String.init)
            if let sIdx = parts.firstIndex(where: { ["s", "t", "share"].contains($0.lowercased()) }), sIdx + 1 < parts.count {
                shareId = parts[sIdx + 1]
            } else if parts.count >= 3 && (parts[0].lowercased() == "w" || parts[0].lowercased() == "link") {
                shareId = parts[2]
            } else if let scheme = comps.scheme?.lowercased(),
                      ["mm115", "mmxunlei", "mmguangya", "mmtianyi", "mmyidong", "mmpan123", "mm123", "mmpikpak"].contains(scheme),
                      let last = parts.last, !last.isEmpty
            {
                shareId = last
            }
        }
        if fid.isEmpty, let fragment = comps.fragment {
            let fragParts = fragment.split(separator: "/").map(String.init)
            if let last = fragParts.last, last.count >= 8 && last != "share" && last != "list" {
                fid = last.components(separatedBy: "-").first ?? last
            }
        }
        return (shareId, passcode, fid)
    }

    public static func inferResolutionBadge(from text: String, fallbackQuality: String) -> String {
        let lower = text.lowercased()
        if lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd") {
            if lower.contains("dv") || lower.contains("dovi") || lower.contains("hdr") || text.contains("杜比") {
                return "4K HDR"
            }
            return "4K"
        }
        if lower.contains("1440p") || lower.contains("2k") { return "2K" }
        if lower.contains("1080p") || lower.contains("fhd") { return "1080P" }
        if lower.contains(".m3u8") { return "HLS" }
        if fallbackQuality == "4k_hdr" { return "4K HDR" }
        if fallbackQuality == "1080p" { return "1080P" }
        return ""
    }

    private static func defaultUserAgent(for driveKey: String) -> String {
        switch driveKey {
        case "quark": return QuarkDriveClient.electronUserAgent
        case "uc": return CloudShareClient.ucMediaUA
        case "baidu": return CloudShareClient.baiduMediaUA
        case "ali": return "Mozilla/5.0"
        default: return NetdiskService.desktopChromeUA
        }
    }
}
