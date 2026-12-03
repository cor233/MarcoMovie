// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Native AliyunDrive (`alipan.com` / `aliyundrive.com`) share listing & playback client.
/// Listing is read-only & anonymous; playback copies the selected file into a dedicated
/// `MarcoMovie分享播放/ali_<sha256>` folder (deduping by `content_hash + size`, never deleting
/// existing files) and fetches original download URLs from `bj29.api.aliyunpds.com` plus
/// transcodes from `api.aliyundrive.com` while keeping CDN requests free of `Authorization`.
public final class AliShareClient: @unchecked Sendable {
    public static let shared = AliShareClient()

    public static let playbackFolderName = "MarcoMovie分享播放"
    public static let canaryHeader = "client=Android,app=adrive,version=v4.1.4"
    public static let mediaHeaders: [String: String] = [
        "Referer": "https://www.aliyundrive.com/",
        "User-Agent": "Mozilla/5.0",
    ]

    private static let aliHosts: Set<String> = [
        "www.alipan.com",
        "alipan.com",
        "www.aliyundrive.com",
        "aliyundrive.com",
    ]

    private static let maxBytes = 4 * 1024 * 1024
    private static let maxDepth = 20
    private static let maxFolders = 500
    private static let maxRequests = 500
    private static let maxFiles = 10_000
    private static let mp3MinBytes: Int64 = 15 * 1024 * 1024

    private let httpClient: ResilientHttpClient
    private let apiBaseUrl: String
    private let authBaseUrl: String
    private let pdsBaseUrl: String

    public init(
        httpClient: ResilientHttpClient = .shared,
        apiBaseUrl: String = "https://api.aliyundrive.com",
        authBaseUrl: String = "https://auth.aliyundrive.com",
        pdsBaseUrl: String = "https://bj29.api.aliyunpds.com"
    ) {
        self.httpClient = httpClient
        self.apiBaseUrl = apiBaseUrl.hasSuffix("/") ? String(apiBaseUrl.dropLast()) : apiBaseUrl
        self.authBaseUrl = authBaseUrl.hasSuffix("/") ? String(authBaseUrl.dropLast()) : authBaseUrl
        self.pdsBaseUrl = pdsBaseUrl.hasSuffix("/") ? String(pdsBaseUrl.dropLast()) : pdsBaseUrl
    }

    public convenience init(
        session: URLSession,
        apiBaseUrl: String = "https://api.aliyundrive.com",
        authBaseUrl: String = "https://auth.aliyundrive.com",
        pdsBaseUrl: String = "https://bj29.api.aliyunpds.com"
    ) {
        self.init(
            httpClient: ResilientHttpClient(session: session),
            apiBaseUrl: apiBaseUrl,
            authBaseUrl: authBaseUrl,
            pdsBaseUrl: pdsBaseUrl
        )
    }

    // MARK: - Share Parsing

    public struct ParsedAliShare: Hashable, Sendable {
        public let shareId: String
        public let initialFolderId: String
        public let passcode: String
        public let fid: String
        public let normalizedShareUrl: String
    }

    public static func supportsShare(_ rawUrl: String) -> Bool {
        parseShareUrl(rawUrl) != nil
    }

    public static func supportsEpisode(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmshare://") || lower.hasPrefix("push://") {
            return parseShareUrl(trimmed) != nil
        }
        guard let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased()
        else {
            return false
        }
        return (scheme == "mmcloud" || scheme == "mmwogg") && comps.host?.lowercased() == "ali"
    }

    public static func parseShareUrl(_ rawUrl: String) -> ParsedAliShare? {
        parseShareUrlInternal(rawUrl, depth: 0)
    }

    private static func percentDecodeUrlIfNeeded(_ raw: String) -> String {
        var current = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            let lower = current.lowercased()
            if lower.hasPrefix("http://")
                || lower.hasPrefix("https://")
                || lower.hasPrefix("mmwogg://")
                || lower.hasPrefix("mmcloud://")
                || lower.hasPrefix("mmshare://")
                || lower.hasPrefix("push://")
            {
                break
            }
            let looksEncoded = lower.hasPrefix("http%3a")
                || lower.hasPrefix("https%3a")
                || lower.hasPrefix("mmwogg%3a")
                || lower.hasPrefix("mmcloud%3a")
                || lower.hasPrefix("mmshare%3a")
                || lower.hasPrefix("push%3a")
                || lower.contains("%3a%2f%2f")
                || lower.contains("%253a%252f%252f")
            guard looksEncoded,
                  let decoded = current.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !decoded.isEmpty,
                  decoded != current
            else {
                break
            }
            current = decoded
        }
        return current
    }

    private static let aliPasscodeQueryKeys: [String] = [
        "pwd", "passcode", "password", "share_pwd", "sharepwd", "code", "accesscode", "pass_code",
    ]

    private static func parseShareUrlInternal(_ rawUrl: String, depth: Int) -> ParsedAliShare? {
        guard depth < 6 else { return nil }
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmquark://")
            || lower.hasPrefix("mm115://")
            || lower.hasPrefix("mmxunlei://")
            || lower.hasPrefix("mmguangya://")
            || lower.hasPrefix("mmtianyi://")
            || lower.hasPrefix("mmyidong://")
            || lower.hasPrefix("mmpan123://")
            || lower.hasPrefix("mm123://")
            || lower.hasPrefix("mmpikpak://")
        {
            return nil
        }

        // 1. Unwrap mmshare:// and push:// wrappers
        if lower.hasPrefix("mmshare://") || lower.hasPrefix("push://") {
            let prefixLen = lower.hasPrefix("mmshare://") ? "mmshare://".count : "push://".count
            let body = String(trimmed.dropFirst(prefixLen)).trimmingCharacters(in: .whitespacesAndNewlines)
            let decodedBody = percentDecodeUrlIfNeeded(body)

            if let comps = URLComponents(string: trimmed),
               let items = comps.queryItems,
               !decodedBody.lowercased().hasPrefix("http://"),
               !decodedBody.lowercased().hasPrefix("https://")
            {
                func qVal(_ names: [String]) -> String {
                    for name in names {
                        if let v = items.first(where: { $0.name.lowercased() == name })?.value?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !v.isEmpty
                        {
                            return v
                        }
                    }
                    return ""
                }
                let inner = qVal(["share", "url", "link"])
                if !inner.isEmpty,
                   let base = parseShareUrlInternal(percentDecodeUrlIfNeeded(inner), depth: depth + 1)
                {
                    let outerFid = qVal(["fid", "file_id"])
                    let outerFolder = qVal(["pdir_fid", "folder_id", "folder", "parent", "parent_file_id"])
                    let outerPass = qVal(aliPasscodeQueryKeys)
                    let effPass = outerPass.isEmpty ? base.passcode : outerPass
                    let effFolder = isValidId(outerFolder) ? outerFolder : base.initialFolderId
                    let effFid = isValidId(outerFid) ? outerFid : base.fid
                    var canonical = "https://www.alipan.com/s/\(base.shareId)"
                    if effFolder != "root" { canonical += "/folder/\(effFolder)" }
                    if !effPass.isEmpty { canonical += "?pwd=\(effPass)" }
                    return ParsedAliShare(
                        shareId: base.shareId,
                        initialFolderId: effFolder,
                        passcode: effPass,
                        fid: effFid,
                        normalizedShareUrl: canonical
                    )
                }
            }

            if !decodedBody.isEmpty && decodedBody != trimmed {
                return parseShareUrlInternal(decodedBody, depth: depth + 1)
            }
        }

        // 2. Handle mmcloud://ali and mmwogg://ali
        if let comps = URLComponents(string: trimmed),
           let scheme = comps.scheme?.lowercased(),
           (scheme == "mmcloud" || scheme == "mmwogg")
        {
            guard comps.host?.lowercased() == "ali" else { return nil }
            let q = comps.queryItems ?? []
            func qVal(_ names: [String]) -> String {
                for name in names {
                    if let v = q.first(where: { $0.name.lowercased() == name })?.value?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !v.isEmpty
                    {
                        return v
                    }
                }
                return ""
            }
            let outerFid = qVal(["fid", "file_id"])
            let outerFolder = qVal(["pdir_fid", "folder_id", "folder", "parent", "parent_file_id"])
            let outerPasscode = qVal(aliPasscodeQueryKeys)
            let innerShare = qVal(["share", "url", "link"])

            if !innerShare.isEmpty,
               let base = parseShareUrlInternal(percentDecodeUrlIfNeeded(innerShare), depth: depth + 1)
            {
                let effPass = outerPasscode.isEmpty ? base.passcode : outerPasscode
                let effFolder = isValidId(outerFolder) ? outerFolder : base.initialFolderId
                let effFid = isValidId(outerFid) ? outerFid : base.fid
                var canonical = "https://www.alipan.com/s/\(base.shareId)"
                if effFolder != "root" { canonical += "/folder/\(effFolder)" }
                if !effPass.isEmpty { canonical += "?pwd=\(effPass)" }
                return ParsedAliShare(
                    shareId: base.shareId,
                    initialFolderId: effFolder,
                    passcode: effPass,
                    fid: effFid,
                    normalizedShareUrl: canonical
                )
            }

            let shareId = qVal(["share_id", "pwd_id", "id"])
            guard isValidId(shareId) else { return nil }
            let effFolder = isValidId(outerFolder) ? outerFolder : "root"
            var canonical = "https://www.alipan.com/s/\(shareId)"
            if effFolder != "root" { canonical += "/folder/\(effFolder)" }
            if !outerPasscode.isEmpty { canonical += "?pwd=\(outerPasscode)" }
            return ParsedAliShare(
                shareId: shareId,
                initialFolderId: effFolder,
                passcode: outerPasscode,
                fid: isValidId(outerFid) ? outerFid : "",
                normalizedShareUrl: canonical
            )
        }

        // 3. Standard HTTP(S) Alipan / AliyunDrive share URL
        let cleaned = (try? CloudShareUrlNormalizer.normalizeCloudShareUrl(trimmed)) ?? trimmed
        guard let comps = URLComponents(string: cleaned),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              (comps.user ?? "").isEmpty,
              (comps.password ?? "").isEmpty,
              comps.port == nil,
              let host = comps.host?.lowercased(),
              aliHosts.contains(host)
        else {
            return nil
        }

        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "s", isValidId(parts[1]) else {
            return nil
        }
        let q = comps.queryItems ?? []
        var folder = "root"
        if parts.count > 2 {
            guard parts.count == 4, parts[2] == "folder", isValidId(parts[3]) else {
                return nil
            }
            folder = parts[3]
        } else if let qFolder = q.first(where: { ["pdir_fid", "folder_id", "folder", "parent"].contains($0.name.lowercased()) })?.value,
                  isValidId(qFolder)
        {
            folder = qFolder
        }
        var password = ""
        for key in aliPasscodeQueryKeys {
            if let v = q.first(where: { $0.name.lowercased() == key })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !v.isEmpty
            {
                password = v
                break
            }
        }
        if password.isEmpty {
            password = CloudShareUrlNormalizer.extractPasscode(from: cleaned)
                ?? CloudShareUrlNormalizer.extractPasscode(from: trimmed)
                ?? ""
        }
        guard password.count <= 64 else { return nil }
        let finalNormalized = password.isEmpty
            ? cleaned
            : CloudShareUrlNormalizer.attachPasscodeIfMissing(cleaned, context: "pwd=\(password)")
        let queryFid = q.first(where: { ["fid", "file_id"].contains($0.name.lowercased()) })?.value ?? ""

        return ParsedAliShare(
            shareId: parts[1],
            initialFolderId: folder,
            passcode: password,
            fid: isValidId(queryFid) ? queryFid : "",
            normalizedShareUrl: finalNormalized
        )
    }

    public static func buildStablePlayUri(shareUrl: String, fid: String, name: String) -> String {
        var comps = URLComponents()
        comps.scheme = "mmcloud"
        comps.host = "ali"
        comps.queryItems = [
            URLQueryItem(name: "share", value: shareUrl),
            URLQueryItem(name: "fid", value: fid),
            URLQueryItem(name: "name", value: name),
        ]
        return comps.string ?? "mmcloud://ali?fid=\(fid)"
    }

    // MARK: - 1. Public / Dual-Mode Share Listing

    private final class RequestCounter {
        var count = 0
    }

    private final class WalkState {
        var files: [CloudShareFileEntry] = []
        var subtitles: [CloudShareFileEntry] = []
        var visited = Set<String>()
        let requestCounter = RequestCounter()
    }

    private static func isDeadShareOrWrongPasscodeError(_ error: Error) -> Bool {
        let msg = error.localizedDescription
        return msg.contains("已取消或已失效")
            || msg.contains("需要提取码")
            || msg.contains("提取码错误")
    }

    private func resolveOptionalAuthHeaders(from rawCredential: String?) async -> [String: String]? {
        guard let raw = rawCredential?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.hasPrefix("bearer ") {
            return ["Authorization": raw]
        }
        if raw.hasPrefix("{"),
           let data = raw.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        {
            let access = Self.str(obj["access_token"]).isEmpty ? Self.str(obj["accessToken"]) : Self.str(obj["access_token"])
            if !access.isEmpty {
                return ["Authorization": "Bearer \(access)"]
            }
        }
        if let cleanRefresh = NetdiskSessionValidator.extractAliRefreshToken(from: raw) {
            if let session = try? await refreshAccountToken(refreshToken: cleanRefresh, onTokenRotated: nil) {
                return session.authHeaders
            }
        }
        return nil
    }

    public func listShare(
        shareUrl: String,
        cookieProvider: ((String) -> String?)? = nil
    ) async throws -> CloudShareListResult {
        guard let parsed = Self.parseShareUrl(shareUrl) else {
            throw MarcoError.invalidFormat("阿里分享地址无效")
        }
        let rawCredential = cookieProvider?("ali")

        // 1. Try anonymous listing first
        let anonymousError: Error
        do {
            return try await performShareListing(parsed: parsed, extraHeaders: [:])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Self.isDeadShareOrWrongPasscodeError(error) {
                throw error
            }
            anonymousError = error
        }

        // 2. If user credential is available and anonymous hit rate-limit/restriction, retry with Bearer token
        guard let authHeaders = await resolveOptionalAuthHeaders(from: rawCredential), !authHeaders.isEmpty else {
            throw anonymousError
        }
        do {
            return try await performShareListing(parsed: parsed, extraHeaders: authHeaders)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if case MarcoError.netdiskSessionExpired = error {
                // Stale Bearer token returned 401 -> fall back to one clean anonymous retry
                return try await performShareListing(parsed: parsed, extraHeaders: [:])
            }
            throw error
        }
    }

    private func performShareListing(
        parsed: ParsedAliShare,
        extraHeaders: [String: String]
    ) async throws -> CloudShareListResult {
        let shareToken = try await fetchShareToken(
            shareId: parsed.shareId,
            passcode: parsed.passcode,
            extraHeaders: extraHeaders
        )
        var state = WalkState()
        try await walkShareFolder(
            parsed: parsed,
            shareToken: shareToken,
            extraHeaders: extraHeaders,
            folderId: parsed.initialFolderId,
            prefix: "",
            depth: 0,
            state: state
        )
        if state.files.isEmpty && parsed.initialFolderId != "root" {
            state = WalkState()
            try await walkShareFolder(
                parsed: parsed,
                shareToken: shareToken,
                extraHeaders: extraHeaders,
                folderId: "root",
                prefix: "",
                depth: 0,
                state: state
            )
        }
        return CloudShareListResult(
            provider: "ali",
            normalizedShareUrl: parsed.normalizedShareUrl,
            files: state.files,
            subtitles: state.subtitles
        )
    }

    private func walkShareFolder(
        parsed: ParsedAliShare,
        shareToken: String,
        extraHeaders: [String: String] = [:],
        folderId: String,
        prefix: String,
        depth: Int,
        state: WalkState
    ) async throws {
        try Task.checkCancellation()
        if depth > Self.maxDepth || state.visited.count >= Self.maxFolders {
            throw MarcoError.networkFailure("阿里分享目录过多，请打开较小的分享目录")
        }
        guard state.visited.insert(folderId).inserted else { return }

        var reqHeaders = extraHeaders
        reqHeaders["x-share-token"] = shareToken
        let pages = try await fetchAllPages(
            body: ["share_id": parsed.shareId, "parent_file_id": folderId],
            headers: reqHeaders,
            requestCounter: state.requestCounter
        )
        for row in pages {
            let fid = Self.str(row["file_id"])
            let name = Self.str(row["name"])
            guard Self.isValidId(fid), !name.isEmpty else { continue }
            let rowType = Self.str(row["type"]).lowercased()
            let category = Self.str(row["category"]).lowercased()
            let size = Self.int64Val(row["size"])
            let sha1 = Self.str(row["content_hash"])
            let ext = (name as NSString).pathExtension.lowercased()
            let fullName = prefix.isEmpty ? name : "\(prefix)/\(name)"

            if rowType == "folder" {
                try await walkShareFolder(
                    parsed: parsed,
                    shareToken: shareToken,
                    extraHeaders: extraHeaders,
                    folderId: fid,
                    prefix: fullName,
                    depth: depth + 1,
                    state: state
                )
            } else if category == "video"
                || QuarkDriveClient.videoExtensions.contains(ext)
                || (ext == "mp3" && size >= Self.mp3MinBytes)
            {
                let playUri = Self.buildStablePlayUri(
                    shareUrl: parsed.normalizedShareUrl,
                    fid: fid,
                    name: fullName
                )
                state.files.append(CloudShareFileEntry(
                    provider: "ali",
                    fid: fid,
                    fileName: name,
                    parentDirId: folderId,
                    directoryPath: prefix,
                    size: size,
                    passcode: parsed.passcode,
                    shareUrl: parsed.normalizedShareUrl,
                    sha1: sha1,
                    playUrl: playUri
                ))
                if state.files.count > Self.maxFiles {
                    throw MarcoError.networkFailure("阿里分享视频过多，请打开较小的分享目录")
                }
            } else if QuarkDriveClient.subtitleExtensions.contains(ext) {
                let subUri = Self.buildStablePlayUri(
                    shareUrl: parsed.normalizedShareUrl,
                    fid: fid,
                    name: fullName
                )
                state.subtitles.append(CloudShareFileEntry(
                    provider: "ali",
                    fid: fid,
                    fileName: name,
                    parentDirId: folderId,
                    directoryPath: prefix,
                    size: size,
                    passcode: parsed.passcode,
                    shareUrl: parsed.normalizedShareUrl,
                    sha1: sha1,
                    playUrl: subUri
                ))
            }
        }
    }

    // MARK: - 2. Authenticated Playback Resolution

    private static let aliSessionExpiredMessage = "阿里云盘授权已过期，请重新扫码登录"

    private static func isFatalAuthOrCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let marcoErr = error as? MarcoError {
            switch marcoErr {
            case .cancelled, .netdiskAuthRequired, .netdiskSessionExpired:
                return true
            default:
                return false
            }
        }
        return false
    }

    public func resolvePlayback(
        shareUrl: String,
        fid: String,
        passcode: String = "",
        refreshToken: String,
        preferredQuality: String = "auto",
        onTokenRotated: ((String) -> Void)? = nil
    ) async throws -> ResolvedPlayback {
        guard let parsed = Self.parseShareUrl(shareUrl) else {
            throw MarcoError.invalidFormat("阿里播放引用无效")
        }
        guard let cleanRefresh = NetdiskSessionValidator.extractAliRefreshToken(from: refreshToken) else {
            throw MarcoError.netdiskAuthRequired(
                driveKey: "ali",
                message: "请先在「设置 -> 4K 网盘账号」登录我的阿狸（阿里云盘）"
            )
        }
        let effectivePasscode = passcode.isEmpty ? parsed.passcode : passcode
        var targetFid = fid.isEmpty ? parsed.fid : fid
        var targetFileName = ""
        var subtitleUrls: [String] = []

        // Step 1: Refresh OAuth token & persist rotated refresh_token
        let session = try await refreshAccountToken(
            refreshToken: cleanRefresh,
            onTokenRotated: onTokenRotated
        )

        // Step 2: Obtain share_token
        let shareToken = try await fetchShareToken(shareId: parsed.shareId, passcode: effectivePasscode)

        // If fid was not provided (raw share URL), list and pick episode hint or first valid video
        if targetFid.isEmpty {
            let listing = try await listShare(
                shareUrl: parsed.normalizedShareUrl,
                cookieProvider: { _ in "Bearer \(session.accessToken)" }
            )
            guard let picked = CloudShareClient.selectPlaybackFile(
                from: listing,
                preferredFid: "",
                rawUrl: shareUrl
            ) else {
                throw MarcoError.networkFailure("阿里云盘分享中未找到可播放视频文件")
            }
            targetFid = picked.fid
            targetFileName = picked.fileName
            subtitleUrls = picked.subtitleUrls
        }

        // Step 3: Verify source file metadata via /v2/file/get
        let sourceMeta = try await postJson(
            urlString: "\(apiBaseUrl)/v2/file/get",
            body: ["share_id": parsed.shareId, "file_id": targetFid],
            headers: ["x-share-token": shareToken]
        )
        if Self.str(sourceMeta["type"]).lowercased() == "folder" || Self.str(sourceMeta["file_id"]) != targetFid {
            throw MarcoError.networkFailure("阿里分享文件不存在或不是可播放文件")
        }
        if targetFileName.isEmpty {
            targetFileName = Self.str(sourceMeta["name"])
        }
        let sourceHash = Self.normalizedContentHash(Self.str(sourceMeta["content_hash"]))
        let sourceSize = Self.int64Val(sourceMeta["size"])

        // Step 4: Ensure `MarcoMovie分享播放/ali_<sha256>` folder
        let playbackRootId = try await ensureFolder(
            driveId: session.driveId,
            parentFileId: "root",
            name: Self.playbackFolderName,
            authHeaders: session.authHeaders
        )
        let hashInput = "\(parsed.shareId)\n\(targetFid)"
        let hashHex = SHA256.hash(data: Data(hashInput.utf8)).map { String(format: "%02x", $0) }.joined()
        let itemFolderId = try await ensureFolder(
            driveId: session.driveId,
            parentFileId: playbackRootId,
            name: "ali_\(hashHex)",
            authHeaders: session.authHeaders
        )

        // Step 5: Dedup by content_hash + size, else copy via /adrive/v2/batch
        var ownFileId = ""
        if !sourceHash.isEmpty && sourceSize > 0 {
            let existingRows = try await fetchAllPages(
                body: ["drive_id": session.driveId, "parent_file_id": itemFolderId],
                headers: session.authHeaders,
                requestCounter: RequestCounter()
            )
            for row in existingRows {
                if Self.str(row["type"]).lowercased() != "folder",
                   Self.normalizedContentHash(Self.str(row["content_hash"])) == sourceHash,
                   Self.int64Val(row["size"]) == sourceSize
                {
                    let existingId = Self.str(row["file_id"])
                    if Self.isValidId(existingId) {
                        ownFileId = existingId
                        break
                    }
                }
            }
        }

        if ownFileId.isEmpty {
            ownFileId = try await copyShareFile(
                shareId: parsed.shareId,
                fileId: targetFid,
                toDriveId: session.driveId,
                toParentFileId: itemFolderId,
                shareToken: shareToken,
                authHeaders: session.authHeaders
            )
        }

        // Step 6: Fetch original via bj29.api.aliyunpds.com/v2/file/get_download_url
        var originalUrl: URL?
        var mediaError: Error?
        do {
            let dlData = try await postJson(
                urlString: "\(pdsBaseUrl)/v2/file/get_download_url",
                body: [
                    "drive_id": session.driveId,
                    "file_id": ownFileId,
                    "expire_sec": 14400,
                ],
                headers: session.authHeaders
            )
            if let u = Self.validHttpsMediaUrl(Self.str(dlData["url"])) {
                originalUrl = u
            }
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            mediaError = error
        }

        // Step 7: Fetch transcodes/subtitles via api.aliyundrive.com/v2/file/get_video_preview_play_info
        var transcodes: [(height: Int, templateId: String, badge: String, url: URL)] = []
        do {
            let previewData = try await postJson(
                urlString: "\(apiBaseUrl)/v2/file/get_video_preview_play_info",
                body: [
                    "drive_id": session.driveId,
                    "file_id": ownFileId,
                    "category": "live_transcoding",
                    "get_subtitle_info": true,
                    "url_expire_sec": 14400,
                ],
                headers: session.authHeaders
            )
            let info = (previewData["video_preview_play_info"] as? [String: Any]) ?? previewData
            let tasks = (info["live_transcoding_task_list"] as? [[String: Any]]) ?? []
            for task in tasks {
                let status = Self.str(task["status"]).lowercased()
                if !status.isEmpty && status != "finished" { continue }
                guard let url = Self.validHttpsMediaUrl(Self.str(task["url"])) else { continue }
                let height = Self.intVal(task["template_height"])
                let template = Self.str(task["template_id"]).uppercased()
                let badge: String
                if height >= 2160 || template == "UHD" {
                    badge = "4K HDR"
                } else if height >= 1440 || template == "QHD" {
                    badge = "2K"
                } else if height > 0 {
                    badge = "\(height)P"
                } else {
                    badge = template.isEmpty ? "转码" : template
                }
                transcodes.append((height, template, badge, url))
            }
            transcodes.sort { $0.height > $1.height }

            if let subTasks = info["live_transcoding_subtitle_task_list"] as? [[String: Any]] {
                var seenSubs = Set(subtitleUrls)
                for subTask in subTasks {
                    let status = Self.str(subTask["status"]).lowercased()
                    if !status.isEmpty && status != "finished" { continue }
                    if let subUrl = Self.validHttpsMediaUrl(Self.str(subTask["url"]))?.absoluteString,
                       seenSubs.insert(subUrl).inserted
                    {
                        subtitleUrls.append(subUrl)
                    }
                }
            }
        } catch {
            if Self.isFatalAuthOrCancellation(error) { throw error }
            if mediaError == nil { mediaError = error }
        }

        let prefLower = preferredQuality.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let chosenUrl: URL
        let chosenBadge: String

        if prefLower == "1080p",
           let fhd = transcodes.first(where: { $0.templateId == "FHD" || $0.height == 1080 })
               ?? transcodes.first(where: { $0.height >= 720 && $0.height <= 1440 })
        {
            chosenUrl = fhd.url
            chosenBadge = fhd.badge
        } else if let orig = originalUrl {
            chosenUrl = orig
            let inferred = NetdiskShareResolver.inferResolutionBadge(from: targetFileName, fallbackQuality: "4k_hdr")
            chosenBadge = inferred.isEmpty ? "原画" : inferred
        } else if let best = transcodes.first {
            chosenUrl = best.url
            chosenBadge = best.badge
        } else {
            throw mediaError ?? MarcoError.networkFailure("阿里未返回可播放地址，请检查分享及账号权限")
        }

        let chosenAbsLower = chosenUrl.absoluteString.lowercased()
        let isHlsUrl = chosenUrl.pathExtension.lowercased() == "m3u8"
            || chosenAbsLower.contains(".m3u8")
            || chosenAbsLower.contains("type=m3u8")
            || chosenAbsLower.contains("format=m3u8")
        let inferredContainer: String = {
            if isHlsUrl { return "m3u8" }
            if let ext = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
                contentTypeHint: nil,
                upstreamContentType: nil,
                contentDisposition: nil,
                url: chosenUrl,
                originalFileName: targetFileName.isEmpty ? nil : targetFileName
            ).fileExtension {
                return ext
            }
            return (targetFileName as NSString).pathExtension.lowercased()
        }()

        // CDN media headers MUST ONLY carry Referer + User-Agent (NEVER Authorization!)
        return ResolvedPlayback(
            originalUrl: chosenUrl.absoluteString,
            playableUrl: chosenUrl,
            headers: Self.mediaHeaders,
            isProxied: false,
            kernelLabel: "阿里云盘原画",
            resolutionBadge: chosenBadge,
            subtitleUrls: subtitleUrls,
            containerHint: inferredContainer
        )
    }

    // MARK: - Internal API Operations

    private struct AliSession {
        let accessToken: String
        let userId: String
        let driveId: String
        let deviceId: String

        var authHeaders: [String: String] {
            var h = ["Authorization": "Bearer \(accessToken)"]
            if !deviceId.isEmpty { h["x-device-id"] = deviceId }
            return h
        }
    }

    private func refreshAccountToken(
        refreshToken: String,
        onTokenRotated: ((String) -> Void)?
    ) async throws -> AliSession {
        let data = try await postJson(
            urlString: "\(authBaseUrl)/v2/account/token",
            body: ["refresh_token": refreshToken, "grant_type": "refresh_token"]
        )
        let access = Self.str(data["access_token"])
        let userId = Self.str(data["user_id"])
        var driveId = Self.str(data["resource_drive_id"])
        if driveId.isEmpty || driveId == "NO_ID" {
            driveId = Self.str(data["default_drive_id"])
        }
        if driveId.isEmpty {
            driveId = Self.str(data["backup_drive_id"])
        }
        let deviceId = Self.str(data["device_id"])

        guard !access.isEmpty, !driveId.isEmpty else {
            throw MarcoError.netdiskSessionExpired(driveKey: "ali", message: Self.aliSessionExpiredMessage)
        }

        let rotated = Self.str(data["refresh_token"])
        if !rotated.isEmpty && rotated != refreshToken && !rotated.contains(" ") && !rotated.contains(";") {
            onTokenRotated?("ali_token=\(rotated)")
        }

        return AliSession(accessToken: access, userId: userId, driveId: driveId, deviceId: deviceId)
    }

    private func fetchShareToken(
        shareId: String,
        passcode: String,
        extraHeaders: [String: String] = [:]
    ) async throws -> String {
        let data = try await postJson(
            urlString: "\(apiBaseUrl)/v2/share_link/get_share_token",
            body: ["share_id": shareId, "share_pwd": passcode],
            headers: extraHeaders
        )
        let token = Self.str(data["share_token"])
        guard !token.isEmpty, !token.contains("\r"), !token.contains("\n") else {
            throw MarcoError.networkFailure("阿里分享未返回访问令牌或需要提取码")
        }
        return token
    }

    private func findExistingFolder(
        driveId: String,
        parentFileId: String,
        name: String,
        authHeaders: [String: String]
    ) async throws -> String? {
        let rows = try await fetchAllPages(
            body: ["drive_id": driveId, "parent_file_id": parentFileId],
            headers: authHeaders,
            requestCounter: RequestCounter()
        )
        for row in rows {
            if Self.str(row["type"]).lowercased() == "folder",
               Self.str(row["name"]) == name
            {
                let fid = Self.str(row["file_id"])
                if Self.isValidId(fid) { return fid }
            }
        }
        return nil
    }

    private func ensureFolder(
        driveId: String,
        parentFileId: String,
        name: String,
        authHeaders: [String: String]
    ) async throws -> String {
        if let existing = try await findExistingFolder(
            driveId: driveId,
            parentFileId: parentFileId,
            name: name,
            authHeaders: authHeaders
        ) {
            return existing
        }

        do {
            let created = try await postJson(
                urlString: "\(apiBaseUrl)/v2/file/create",
                body: [
                    "drive_id": driveId,
                    "parent_file_id": parentFileId,
                    "name": name,
                    "type": "folder",
                    "check_name_mode": "refuse",
                ],
                headers: authHeaders
            )
            let fid = Self.str(created["file_id"])
            if Self.isValidId(fid) { return fid }
        } catch {
            // Handle concurrent creation race without deleting any existing files
            if let raced = try? await findExistingFolder(
                driveId: driveId,
                parentFileId: parentFileId,
                name: name,
                authHeaders: authHeaders
            ) {
                return raced
            }
            throw error
        }
        throw MarcoError.networkFailure("阿里播放目录创建失败")
    }

    private func copyShareFile(
        shareId: String,
        fileId: String,
        toDriveId: String,
        toParentFileId: String,
        shareToken: String,
        authHeaders: [String: String]
    ) async throws -> String {
        var headers = authHeaders
        headers["x-share-token"] = shareToken

        let data = try await postJson(
            urlString: "\(apiBaseUrl)/adrive/v2/batch",
            body: [
                "requests": [
                    [
                        "body": [
                            "file_id": fileId,
                            "share_id": shareId,
                            "auto_rename": true,
                            "to_parent_file_id": toParentFileId,
                            "to_drive_id": toDriveId,
                        ],
                        "headers": ["Content-Type": "application/json"],
                        "id": "0",
                        "method": "POST",
                        "url": "/file/copy",
                    ],
                ],
                "resource": "file",
            ],
            headers: headers
        )

        if let responses = data["responses"] as? [[String: Any]],
           let first = responses.first,
           let respBody = first["body"] as? [String: Any]
        {
            let status = Self.intVal(first["status"])
            let bodyCode = Self.str(respBody["code"])
            if bodyCode.isEmpty && (status == 0 || (200...299).contains(status)) {
                let ownId = Self.str(respBody["file_id"])
                if Self.isValidId(ownId) { return ownId }
            }
        }
        throw MarcoError.networkFailure("阿里分享转存失败，请检查剩余空间及分享权限")
    }

    private func fetchAllPages(
        body: [String: Any],
        headers: [String: String],
        requestCounter: RequestCounter
    ) async throws -> [[String: Any]] {
        var collected: [[String: Any]] = []
        var marker = ""
        var seenMarkers = Set<String>()

        for _ in 0..<100 {
            try Task.checkCancellation()
            requestCounter.count += 1
            if requestCounter.count > Self.maxRequests {
                throw MarcoError.networkFailure("阿里分享目录过多，请打开较小的分享目录")
            }
            var reqBody = body
            reqBody["limit"] = 200
            reqBody["order_by"] = "name"
            reqBody["order_direction"] = "ASC"
            if !marker.isEmpty {
                reqBody["marker"] = marker
            }
            let data = try await postJson(
                urlString: "\(apiBaseUrl)/adrive/v3/file/list",
                body: reqBody,
                headers: headers
            )
            guard let items = data["items"] as? [[String: Any]] else {
                throw MarcoError.invalidFormat("阿里未返回有效文件列表")
            }
            collected.append(contentsOf: items)
            let nextMarker = Self.str(data["next_marker"])
            if nextMarker.isEmpty {
                return collected
            }
            guard seenMarkers.insert(nextMarker).inserted else {
                throw MarcoError.networkFailure("阿里目录分页响应重复")
            }
            marker = nextMarker
        }
        throw MarcoError.networkFailure("阿里目录过大，请打开较小的目录")
    }

    private func postJson(
        urlString: String,
        body: [String: Any],
        headers: [String: String] = [:]
    ) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else {
            throw MarcoError.invalidFormat("无效的阿里云盘接口地址")
        }
        let hasUserAuth = headers.keys.contains { $0.lowercased() == "authorization" }
            || urlString.contains("/v2/account/token")
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        var attemptedTransientRetry = false
        while true {
            try Task.checkCancellation()
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            req.httpMethod = "POST"
            for (k, v) in Self.mediaHeaders {
                req.setValue(v, forHTTPHeaderField: k)
            }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(Self.canaryHeader, forHTTPHeaderField: "X-Canary")
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            req.httpBody = bodyData

            let (data, http, _) = try await httpClient.send(req, followRedirects: false)
            guard data.count <= Self.maxBytes else {
                throw MarcoError.networkFailure("阿里响应过大")
            }

            if (http.statusCode == 429 || (500...599).contains(http.statusCode)) && !attemptedTransientRetry {
                attemptedTransientRetry = true
                try await Task.sleep(nanoseconds: 300_000_000)
                continue
            }

            if http.statusCode == 401 {
                if hasUserAuth {
                    throw MarcoError.netdiskSessionExpired(driveKey: "ali", message: Self.aliSessionExpiredMessage)
                }
                throw MarcoError.networkFailure("阿里分享访问受限（HTTP 401），请稍后重试")
            }

            let map = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if let map = map {
                let rawCode = Self.str(map["code"])
                let errCode = rawCode.lowercased()
                let errMsg = Self.str(map["message"]).lowercased()
                if errCode.contains("quota") || errCode.contains("exceeded") || errCode.contains("capacity")
                    || errMsg.contains("quota") || errMsg.contains("空间不足") || errMsg.contains("容量不足")
                {
                    throw MarcoError.networkFailure("阿里云盘剩余空间不足，请清理「\(Self.playbackFolderName)」目录后重试")
                }
                if errCode.contains("sharelink.invalidpassword")
                    || errCode.contains("invalidparameter.sharepwd")
                    || errCode.contains("sharepwd")
                    || errMsg.contains("提取码")
                    || errMsg.contains("密码错误")
                    || errMsg.contains("invalid share_pwd")
                {
                    throw MarcoError.invalidFormat("原阿里分享需要提取码或提取码错误")
                }
                if errCode.contains("sharelink.forbidden")
                    || errCode.contains("sharelink.cancelled")
                    || errCode.contains("sharelink.expired")
                    || errCode.contains("sharelink.notfound")
                    || errMsg.contains("分享已取消")
                    || errMsg.contains("分享已失效")
                    || errMsg.contains("分享不存在")
                {
                    throw MarcoError.networkFailure("原阿里分享链接已取消或已失效")
                }
                if errCode.contains("sharelinktokeninvalid") || errCode.contains("sharelink.token") {
                    throw MarcoError.networkFailure("阿里分享访问令牌无效或访问受限（\(rawCode)），请稍后重试")
                }
                if hasUserAuth && (errCode.contains("token") || errCode.contains("unauthorized") || errCode.contains("accessdenied")) {
                    throw MarcoError.netdiskSessionExpired(driveKey: "ali", message: Self.aliSessionExpiredMessage)
                }
            }
            if http.statusCode == 404 {
                throw MarcoError.networkFailure("原阿里分享链接已取消或已失效")
            }
            if http.statusCode == 429 || (500...599).contains(http.statusCode) {
                throw MarcoError.networkFailure("阿里接口临时限流或服务繁忙（HTTP \(http.statusCode)），请稍后重试")
            }
            if http.statusCode == 403 {
                throw MarcoError.networkFailure("阿里接口访问受限（HTTP 403），请稍后重试")
            }
            guard (200...299).contains(http.statusCode), let validMap = map else {
                throw MarcoError.networkFailure("阿里请求失败（HTTP \(http.statusCode)），请检查账号或分享权限")
            }
            let codeStr = Self.str(validMap["code"])
            if !codeStr.isEmpty && codeStr != "0" {
                throw MarcoError.networkFailure("阿里请求未通过（\(codeStr)），请检查账号、分享或会员权限")
            }
            return validMap
        }
    }

    // MARK: - Helpers

    private static func isValidId(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 160 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 95
                || scalar.value == 45
        }
    }

    private static func normalizedContentHash(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.count == 40 || lower.count == 64 else { return "" }
        let isHex = lower.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
        return isHex ? lower : ""
    }

    private static func validHttpsMediaUrl(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil
        else {
            return nil
        }
        return url
    }

    private static func str(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intVal(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return 0
    }

    private static func int64Val(_ any: Any?) -> Int64 {
        if let i = any as? Int64 { return i }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return 0
    }
}
