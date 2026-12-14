// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import Network

public struct ProxyUpstreamResponse: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public typealias ProxyUpstreamFetcher = @Sendable (
    _ url: URL,
    _ method: String,
    _ headers: [String: String]
) async throws -> ProxyUpstreamResponse

private struct OpenedHeaderStreamResponse: @unchecked Sendable {
    let statusCode: Int
    let finalUrl: URL
    let headers: [String: String]
    let bodyStream: HeaderStreamBodyReader?
}

private final class HeaderStreamBodyReader: @unchecked Sendable {
    private let transfer: ActiveHeaderStreamTransfer

    init(transfer: ActiveHeaderStreamTransfer) {
        self.transfer = transfer
    }

    deinit {
        transfer.cancel()
    }

    func nextChunk() async throws -> Data? {
        try await transfer.nextChunk()
    }

    func cancel() {
        transfer.cancel()
    }
}

private final class ActiveHeaderStreamTransfer: @unchecked Sendable {
    private static let highWaterMark = 524_288 // 512 KiB
    private static let lowWaterMark = 131_072  // 128 KiB

    let task: URLSessionDataTask
    let requestUrl: URL
    let discardBodyImmediately: Bool

    private let lock = NSLock()
    private var headerContinuation: CheckedContinuation<OpenedHeaderStreamResponse, Error>?
    private var headerDelivered = false
    private var bodyQueue: [Data] = []
    private var bufferedBytes = 0
    private var isSuspended = false
    private var bodyWaiter: CheckedContinuation<Data?, Error>?
    private var isFinished = false
    private var completionError: Error?
    private var isCancelled = false

    init(
        task: URLSessionDataTask,
        requestUrl: URL,
        discardBodyImmediately: Bool
    ) {
        self.task = task
        self.requestUrl = requestUrl
        self.discardBodyImmediately = discardBodyImmediately
    }

    func attachHeaderContinuation(_ cont: CheckedContinuation<OpenedHeaderStreamResponse, Error>) -> Bool {
        lock.lock()
        if isCancelled {
            lock.unlock()
            cont.resume(throwing: CancellationError())
            return false
        }
        if isFinished {
            let err = completionError ?? MarcoError.networkFailure("上游连接提前中断")
            lock.unlock()
            cont.resume(throwing: err)
            return false
        }
        headerContinuation = cont
        lock.unlock()
        return true
    }

    func handleResponse(
        _ response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 200
        let finalUrl = http?.url ?? requestUrl
        var respHeaders: [String: String] = [:]
        if let all = http?.allHeaderFields {
            for (rk, rv) in all {
                respHeaders[String(describing: rk)] = String(describing: rv)
            }
        }

        let isRedirect = [301, 302, 303, 307, 308].contains(statusCode)
        let shouldCancelBody = discardBodyImmediately || isRedirect

        lock.lock()
        if isCancelled {
            let cont = headerContinuation
            headerContinuation = nil
            headerDelivered = true
            lock.unlock()
            completionHandler(.cancel)
            cont?.resume(throwing: CancellationError())
            return
        }
        let cont = headerContinuation
        headerContinuation = nil
        headerDelivered = true
        if shouldCancelBody { isFinished = true }
        lock.unlock()

        if shouldCancelBody {
            completionHandler(.cancel)
            cont?.resume(
                returning: OpenedHeaderStreamResponse(
                    statusCode: statusCode,
                    finalUrl: finalUrl,
                    headers: respHeaders,
                    bodyStream: nil
                )
            )
        } else {
            let stream = HeaderStreamBodyReader(transfer: self)
            completionHandler(.allow)
            cont?.resume(
                returning: OpenedHeaderStreamResponse(
                    statusCode: statusCode,
                    finalUrl: finalUrl,
                    headers: respHeaders,
                    bodyStream: stream
                )
            )
        }
    }

    func handleData(_ data: Data) {
        guard !data.isEmpty else { return }

        lock.lock()
        if isCancelled || discardBodyImmediately {
            lock.unlock()
            task.cancel()
            return
        }
        if let waiter = bodyWaiter {
            bodyWaiter = nil
            lock.unlock()
            waiter.resume(returning: data)
            return
        }
        bodyQueue.append(data)
        bufferedBytes += data.count
        let shouldSuspend = bufferedBytes >= Self.highWaterMark && !isSuspended
        if shouldSuspend { isSuspended = true }
        lock.unlock()

        if shouldSuspend { task.suspend() }
    }

    func handleCompletion(error: Error?) {
        lock.lock()
        isFinished = true
        let pendingHeader = headerContinuation
        headerContinuation = nil
        let pendingBody = bodyWaiter
        bodyWaiter = nil
        let cancelledNow = isCancelled
        let effectiveError: Error? = {
            if cancelledNow { return CancellationError() }
            if let error = error {
                let nsErr = error as NSError
                if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                    return CancellationError()
                }
                return error
            }
            return nil
        }()
        if completionError == nil { completionError = effectiveError }
        let storedErr = completionError
        lock.unlock()

        if let cont = pendingHeader {
            cont.resume(throwing: storedErr ?? MarcoError.networkFailure("上游未返回响应头"))
        }
        if let waiter = pendingBody {
            if let err = storedErr { waiter.resume(throwing: err) }
            else { waiter.resume(returning: nil) }
        }
    }

    private enum ImmediateChunkPoll {
        case chunk(Data)
        case eof
        case wait
    }

    private func pollImmediateChunk() throws -> ImmediateChunkPoll {
        lock.lock()
        if isCancelled {
            lock.unlock()
            throw CancellationError()
        }
        if !bodyQueue.isEmpty {
            let chunk = bodyQueue.removeFirst()
            bufferedBytes = max(0, bufferedBytes - chunk.count)
            let shouldResume = isSuspended && bufferedBytes <= Self.lowWaterMark && !isFinished
            if shouldResume { isSuspended = false }
            lock.unlock()
            if shouldResume { task.resume() }
            return .chunk(chunk)
        }
        if isFinished {
            let err = completionError
            lock.unlock()
            if let err = err { throw err }
            return .eof
        }
        lock.unlock()
        return .wait
    }

    private func attachBodyWaiter(_ cont: CheckedContinuation<Data?, Error>) {
        lock.lock()
        if isCancelled {
            lock.unlock()
            cont.resume(throwing: CancellationError())
            return
        }
        if !bodyQueue.isEmpty {
            let chunk = bodyQueue.removeFirst()
            bufferedBytes = max(0, bufferedBytes - chunk.count)
            let shouldResume = isSuspended && bufferedBytes <= Self.lowWaterMark && !isFinished
            if shouldResume { isSuspended = false }
            lock.unlock()
            if shouldResume { task.resume() }
            cont.resume(returning: chunk)
            return
        }
        if isFinished {
            let err = completionError
            lock.unlock()
            if let err = err { cont.resume(throwing: err) }
            else { cont.resume(returning: nil) }
            return
        }
        bodyWaiter = cont
        lock.unlock()
    }

    func nextChunk() async throws -> Data? {
        try Task.checkCancellation()
        switch try pollImmediateChunk() {
        case .chunk(let data): return data
        case .eof: return nil
        case .wait: break
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data?, Error>) in
                self.attachBodyWaiter(cont)
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        lock.lock()
        let alreadyDone = isCancelled || isFinished
        let wasSuspended = isSuspended
        isSuspended = false
        isCancelled = true
        bodyQueue.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        let pendingHeader = headerContinuation
        headerContinuation = nil
        let pendingBody = bodyWaiter
        bodyWaiter = nil
        lock.unlock()

        if !alreadyDone {
            if wasSuspended { task.resume() }
            task.cancel()
        }
        pendingHeader?.resume(throwing: CancellationError())
        pendingBody?.resume(throwing: CancellationError())
    }
}

private final class LocalHeaderStreamingDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var transfers: [Int: ActiveHeaderStreamTransfer] = [:]

    func openStream(
        session: URLSession,
        request: URLRequest,
        requestUrl: URL,
        discardBodyImmediately: Bool
    ) async throws -> OpenedHeaderStreamResponse {
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        let transfer = ActiveHeaderStreamTransfer(
            task: task,
            requestUrl: requestUrl,
            discardBodyImmediately: discardBodyImmediately
        )

        storeTransfer(transfer, for: task.taskIdentifier)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                if transfer.attachHeaderContinuation(cont) {
                    task.resume()
                }
            }
        } onCancel: {
            transfer.cancel()
            self.removeTransfer(for: task.taskIdentifier)
        }
    }

    private func storeTransfer(_ transfer: ActiveHeaderStreamTransfer, for taskIdentifier: Int) {
        lock.lock()
        transfers[taskIdentifier] = transfer
        lock.unlock()
    }

    private func transfer(for taskIdentifier: Int) -> ActiveHeaderStreamTransfer? {
        lock.lock()
        defer { lock.unlock() }
        return transfers[taskIdentifier]
    }

    private func removeTransfer(for taskIdentifier: Int) {
        lock.lock()
        transfers.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    private let allowInvalidCert: Bool

    init(allowInvalidCert: Bool) {
        self.allowInvalidCert = allowInvalidCert
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInvalidCert,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInvalidCert,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let transfer = transfer(for: dataTask.taskIdentifier) else {
            completionHandler(.cancel)
            return
        }
        transfer.handleResponse(response, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = transfer(for: dataTask.taskIdentifier) else {
            dataTask.cancel()
            return
        }
        transfer.handleData(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let transfer = transfer(for: task.taskIdentifier)
        removeTransfer(for: task.taskIdentifier)
        transfer?.handleCompletion(error: error)
    }
}

/// 256 KiB block-aligned LRU disk cache for media proxy streaming.
public actor DiskBlockCache {
    public static let blockSize = 256 * 1024
    public static let defaultMaxBytes = 256 * 1024 * 1024

    public let directory: URL
    public private(set) var maxBytes: Int
    public private(set) var currentBytes: Int = 0
    private var accessOrder: [String] = []
    private var blockSizes: [String: Int] = [:]

    public init(directory: URL? = nil, maxBytes: Int = DiskBlockCache.defaultMaxBytes) {
        if let dir = directory {
            self.directory = dir
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = caches.appendingPathComponent("MarcoMovieMediaBlocks", isDirectory: true)
        }
        self.maxBytes = max(0, maxBytes)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    public static func cacheKey(for urlString: String) -> String {
        let hex = SHA256.hash(data: Data(urlString.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(32))
    }

    public func configureMaxBytes(_ bytes: Int) {
        maxBytes = max(0, bytes)
        if maxBytes == 0 {
            clearAll()
        } else {
            evictIfNeeded()
        }
    }

    public func readBlock(key: String, blockIndex: Int) -> Data? {
        guard maxBytes > 0 else { return nil }
        let name = "\(key)_\(blockIndex).blk"
        let fileUrl = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: fileUrl) else { return nil }
        touch(name: name, size: data.count)
        return data
    }

    public func writeBlock(key: String, blockIndex: Int, data: Data) {
        guard maxBytes > 0, !data.isEmpty, data.count <= Self.blockSize * 2 else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "\(key)_\(blockIndex).blk"
        let fileUrl = directory.appendingPathComponent(name)
        do {
            try data.write(to: fileUrl, options: [.atomic])
            touch(name: name, size: data.count)
            evictIfNeeded()
        } catch {}
    }

    public func clearAll() {
        accessOrder.removeAll()
        blockSizes.removeAll()
        currentBytes = 0
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func touch(name: String, size: Int) {
        if let prev = blockSizes[name] {
            currentBytes = max(0, currentBytes - prev)
        }
        if let idx = accessOrder.firstIndex(of: name) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(name)
        blockSizes[name] = size
        currentBytes += size
    }

    private func evictIfNeeded() {
        while currentBytes > maxBytes, !accessOrder.isEmpty {
            let oldest = accessOrder.removeFirst()
            let size = blockSizes.removeValue(forKey: oldest) ?? 0
            currentBytes = max(0, currentBytes - size)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(oldest))
        }
    }
}

/// Loopback-only (`127.0.0.1`) HTTP proxy for iOS `AVPlayer` and `libmpv` that evaluates per-target
/// `NetdiskHeaderPolicy` isolation across HLS manifests, sub-playlists, segments, and redirects,
/// supports HLS VOD discontinuity ad stripping (`stripHlsAdsIfVod`), and disguised MPEG-TS `0x47` header stripping.
public final class LocalHeaderProxyServer: @unchecked Sendable {
    public static let streamingChunkSizeBytes: Int = 65_536

    private static let maxRedirects = 8
    private static let prewarmMaxEntries = 12
    private static let prewarmTtlSeconds: TimeInterval = 60.0
    private static let prewarmMaxBodyBytes = 2 * 1024 * 1024
    private static let maxManifestBytes = 4 * 1024 * 1024
    private static let disguisedTsProbeMaxBytes = 65_536
    private static let knownMediaExtensions: Set<String> = [
        "mp4", "mkv", "mov", "ts", "flv", "webm", "m4s", "mp3",
        "aac", "flac", "mpd", "avi", "wmv", "mpg", "mpeg", "m4v", "m4a",
    ]
    private static let hlsKnownSegmentExtensions: Set<String> = [
        "ts", "m4s", "mp4", "m4a", "m4v", "aac", "mp3", "key", "vtt", "srt",
    ]

    private static let genericUpstreamMimeTypes: Set<String> = [
        "application/octet-stream",
        "binary/octet-stream",
        "application/force-download",
        "application/download",
        "application/x-download",
        "application/unknown",
        "text/plain",
    ]

    private static func mediaExtensionFromContentTypeOrToken(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let base = raw
            .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        guard !base.isEmpty else { return nil }
        switch base {
        case "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl",
             "m3u8", "m3u", "hls":
            return "m3u8"
        case "video/mp4", "video/x-m4v", "mp4", "m4v":
            return "mp4"
        case "video/quicktime", "mov":
            return "mov"
        case "video/x-matroska", "video/matroska", "mkv":
            return "mkv"
        case "video/mp2t", "video/mpeg2-ts", "ts", "m2ts", "mts":
            return "ts"
        case "video/webm", "webm":
            return "webm"
        case "video/x-flv", "video/flv", "flv":
            return "flv"
        case "video/x-msvideo", "video/avi", "video/msvideo", "avi":
            return "avi"
        case "application/dash+xml", "mpd":
            return "mpd"
        case "audio/mpeg", "mp3":
            return "mp3"
        case "audio/mp4", "m4a":
            return "m4a"
        case "audio/aac", "aac":
            return "aac"
        case "audio/flac", "flac":
            return "flac"
        default:
            let cleaned = base.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if Self.knownMediaExtensions.contains(cleaned) {
                return cleaned
            }
            return nil
        }
    }

    private static func mimeTypeForMediaExtension(_ rawExt: String) -> String? {
        let ext = rawExt.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        switch ext {
        case "m3u8", "m3u":
            return "application/vnd.apple.mpegurl"
        case "mp4", "m4v":
            return "video/mp4"
        case "mov":
            return "video/quicktime"
        case "mkv":
            return "video/x-matroska"
        case "ts", "m2ts", "mts":
            return "video/mp2t"
        case "webm":
            return "video/webm"
        case "flv":
            return "video/x-flv"
        case "avi":
            return "video/x-msvideo"
        case "mpd":
            return "application/dash+xml"
        case "mp3":
            return "audio/mpeg"
        case "m4a":
            return "audio/mp4"
        case "aac":
            return "audio/aac"
        case "flac":
            return "audio/flac"
        default:
            return nil
        }
    }

    private static func sniffMediaMimeFromMagicBytes(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if startsWithExtM3u(data) {
            return "application/vnd.apple.mpegurl"
        }
        let bytes = [UInt8](data.prefix(64))
        if bytes.count >= 8 {
            let box = String(bytes: bytes[4..<8], encoding: .isoLatin1) ?? ""
            if box == "ftyp" {
                if bytes.count >= 12 {
                    let brand = String(bytes: bytes[8..<12], encoding: .isoLatin1) ?? ""
                    if brand == "qt  " {
                        return "video/quicktime"
                    }
                }
                return "video/mp4"
            }
            if box == "styp" || box == "moof" || box == "moov" {
                return "video/mp4"
            }
        }
        if bytes.count >= 4 && bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3 {
            let asciiHead = String(bytes: bytes, encoding: .isoLatin1)?.lowercased() ?? ""
            if asciiHead.contains("webm") {
                return "video/webm"
            }
            return "video/x-matroska"
        }
        if bytes.count >= 3 && bytes[0] == 0x46 && bytes[1] == 0x4C && bytes[2] == 0x56 {
            return "video/x-flv"
        }
        if isLikelyMpegTsData(data) {
            return "video/mp2t"
        }
        return nil
    }

    private static func extensionFromUrlQuery(_ url: URL) -> String? {
        guard let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return nil
        }
        for item in queryItems {
            let key = item.name.lowercased()
            guard let rawVal = item.value?.trimmingCharacters(in: .whitespacesAndNewlines), !rawVal.isEmpty else {
                continue
            }
            let decoded = rawVal.removingPercentEncoding ?? rawVal
            if key == "format" || key == "ext" || key == "type" || key == "mime" {
                if let ext = mediaExtensionFromContentTypeOrToken(decoded) {
                    return ext
                }
            } else if key == "filename" || key == "name" || key == "fname" || key == "file_name" || key == "attname" {
                let candidateExt = (decoded as NSString).pathExtension.lowercased()
                if candidateExt == "m3u8" || candidateExt == "m3u" {
                    return "m3u8"
                }
                if Self.knownMediaExtensions.contains(candidateExt) {
                    return candidateExt
                }
            } else if key == "response-content-disposition" || key == "content-disposition" {
                let inferred = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
                    contentTypeHint: nil,
                    upstreamContentType: nil,
                    contentDisposition: decoded,
                    url: url
                )
                if let ext = inferred.fileExtension, !ext.isEmpty {
                    return ext
                }
            }
        }
        return nil
    }

    /// Computes a truthful loopback proxy leaf filename for `url`, honoring URL path extensions,
    /// optional `contentTypeHint`/`fileNameHint`, and explicit format/filename query parameters
    /// without fabricating a fake `.m3u8` suffix on opaque extensionless streams.
    public static func proxyLeafFileName(
        for url: URL,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) -> String {
        let ext = url.pathExtension.lowercased()
        let lowerPath = url.path.lowercased()
        if ext == "m3u8" || ext == "m3u" || lowerPath.hasSuffix(".m3u8") {
            return "master.m3u8"
        }
        if Self.knownMediaExtensions.contains(ext) {
            return "stream.\(ext)"
        }
        if let fileName = fileNameHint?.trimmingCharacters(in: .whitespacesAndNewlines), !fileName.isEmpty {
            let hintExt = (fileName as NSString).pathExtension.lowercased()
            if hintExt == "m3u8" || hintExt == "m3u" {
                return "master.m3u8"
            }
            if Self.knownMediaExtensions.contains(hintExt) {
                return "stream.\(hintExt)"
            }
        }
        if let ctExt = mediaExtensionFromContentTypeOrToken(contentTypeHint) {
            return ctExt == "m3u8" ? "master.m3u8" : "stream.\(ctExt)"
        }
        if let queryExt = extensionFromUrlQuery(url) {
            return queryExt == "m3u8" ? "master.m3u8" : "stream.\(queryExt)"
        }
        return "stream"
    }

    /// Resolves an accurate media `Content-Type` for non-HLS 2xx responses whenever the upstream
    /// omits `Content-Type` or sends a generic `application/octet-stream` / `text/plain` value.
    public static func inferEffectiveMediaContentType(
        statusCode: Int,
        upstreamContentType: String?,
        requestLeaf: String,
        targetUrl: URL,
        firstChunk: Data?,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) -> String {
        let trimmedUpstream = upstreamContentType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard (200...299).contains(statusCode) else {
            return trimmedUpstream.isEmpty ? "application/octet-stream" : trimmedUpstream
        }
        let upstreamBase = trimmedUpstream
            .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        let isGeneric = upstreamBase.isEmpty || genericUpstreamMimeTypes.contains(upstreamBase)
        guard isGeneric else {
            return trimmedUpstream
        }

        if let chunk = firstChunk, let magicMime = sniffMediaMimeFromMagicBytes(chunk) {
            return magicMime
        }
        let leafExt = (requestLeaf as NSString).pathExtension.lowercased()
        if !leafExt.isEmpty, let leafMime = mimeTypeForMediaExtension(leafExt) {
            return leafMime
        }
        let inferred = NetdiskRangeProxyServer.inferMediaContentTypeAndExtension(
            contentTypeHint: contentTypeHint,
            upstreamContentType: nil,
            contentDisposition: nil,
            url: targetUrl,
            originalFileName: fileNameHint
        )
        if inferred.mimeType != "application/octet-stream" {
            return inferred.mimeType
        }
        if let queryExt = extensionFromUrlQuery(targetUrl), let queryMime = mimeTypeForMediaExtension(queryExt) {
            return queryMime
        }
        return trimmedUpstream.isEmpty ? "application/octet-stream" : trimmedUpstream
    }

    private struct StreamSession: Sendable {
        let id: String
        let rootUrl: URL
        let policy: NetdiskHeaderPolicy
        let isLive: Bool
        let stripHlsAds: Bool
        let adHosts: [String]
        let allowInvalidCert: Bool
        let contentTypeHint: String?
        let fileNameHint: String?
        let createdAt: Date
    }

    private struct PrewarmCacheEntry: Sendable {
        let key: String
        let sessionId: String
        let resolvedUrl: URL
        let response: ProxyUpstreamResponse
        let storedAt: Date
    }

    private struct ActiveRequestHandle {
        let cancel: @Sendable () -> Void
    }

    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.header-proxy")
    private let lock = NSLock()
    private var sessions: [String: StreamSession] = [:]
    private var activeRequestsBySession: [String: [UUID: ActiveRequestHandle]] = [:]
    private var prewarmCache: [String: PrewarmCacheEntry] = [:]
    private var prewarmAccessOrder: [String] = []
    private var cancelledRequestsTotal: Int = 0
    private var totalStreamedChunks: Int = 0
    private var totalStreamedBytes: Int64 = 0
    private var listener: LoopbackTcpListener?
    private(set) public var port: UInt16 = 0
    private let strictStreamingDelegate: LocalHeaderStreamingDelegate?
    private let strictUrlSession: URLSession?
    private let insecureStreamingDelegate: LocalHeaderStreamingDelegate?
    private let insecureUrlSession: URLSession?
    private let customUpstreamFetcher: ProxyUpstreamFetcher?

    public init(upstreamFetcher: ProxyUpstreamFetcher? = nil) {
        if let custom = upstreamFetcher {
            self.strictStreamingDelegate = nil
            self.strictUrlSession = nil
            self.insecureStreamingDelegate = nil
            self.insecureUrlSession = nil
            self.customUpstreamFetcher = custom
        } else {
            func makeConfig() -> URLSessionConfiguration {
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 20
                config.timeoutIntervalForResource = 0
                config.httpShouldSetCookies = false
                config.httpCookieAcceptPolicy = .never
                return config
            }
            let strictDelegate = LocalHeaderStreamingDelegate(allowInvalidCert: false)
            let strictSession = URLSession(configuration: makeConfig(), delegate: strictDelegate, delegateQueue: nil)
            let insecureDelegate = LocalHeaderStreamingDelegate(allowInvalidCert: true)
            let insecureSession = URLSession(configuration: makeConfig(), delegate: insecureDelegate, delegateQueue: nil)
            self.strictStreamingDelegate = strictDelegate
            self.strictUrlSession = strictSession
            self.insecureStreamingDelegate = insecureDelegate
            self.insecureUrlSession = insecureSession
            self.customUpstreamFetcher = nil
        }
    }

    public func streamingMetricsSnapshot() -> (streamedChunks: Int, streamedBytes: Int64) {
        withLock { (totalStreamedChunks, totalStreamedBytes) }
    }

    deinit {
        stop()
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func startIfNeeded() async throws -> UInt16 {
        if let existingPort = withLock({ (listener != nil && port > 0) ? port : nil }) {
            return existingPort
        }

        let startedListener = try await LoopbackTcpListener.start(
            queue: self.queue,
            loopbackOnly: true
        ) { [weak self] connection in
            self?.handleConnection(connection)
        }

        var duplicateToCancel: LoopbackTcpListener?
        let boundPort = withLock { () -> UInt16 in
            if self.listener != nil && self.port > 0 {
                duplicateToCancel = startedListener
                return self.port
            }
            self.listener = startedListener
            self.port = startedListener.port
            return startedListener.port
        }
        duplicateToCancel?.cancel()
        return boundPort
    }

    public func stop() {
        let (current, allHandles) = withLock { () -> (LoopbackTcpListener?, [ActiveRequestHandle]) in
            let existing = listener
            listener = nil
            port = 0
            sessions.removeAll()
            prewarmCache.removeAll()
            prewarmAccessOrder.removeAll()
            let handles = activeRequestsBySession.values.flatMap(\.values)
            activeRequestsBySession.removeAll()
            return (existing, handles)
        }
        current?.cancel()
        for h in allHandles { h.cancel() }
        strictUrlSession?.invalidateAndCancel()
        insecureUrlSession?.invalidateAndCancel()
    }

    public func revokeSession(_ sessionId: String) {
        let handles = withLock { () -> [ActiveRequestHandle] in
            _ = sessions.removeValue(forKey: sessionId)
            purgePrewarmEntriesLocked(sessionId: sessionId)
            let removed = activeRequestsBySession.removeValue(forKey: sessionId)
            if let removed = removed, !removed.isEmpty {
                cancelledRequestsTotal += removed.count
                return Array(removed.values)
            }
            return []
        }
        for h in handles { h.cancel() }
    }

    public func activeSessionCount() -> Int {
        withLock { sessions.count }
    }

    public func hasActiveSession(_ sessionId: String) -> Bool {
        withLock { sessions[sessionId] != nil }
    }

    public func activeRequestCount(for sessionId: String? = nil) -> Int {
        withLock {
            if let sid = sessionId {
                return activeRequestsBySession[sid]?.count ?? 0
            }
            return activeRequestsBySession.values.reduce(0) { $0 + $1.count }
        }
    }

    public func cancelledRequestCount() -> Int {
        withLock { cancelledRequestsTotal }
    }

    public func prewarmCacheCount() -> Int {
        withLock {
            purgeExpiredPrewarmLocked(now: Date())
            return prewarmCache.count
        }
    }

    /// Best-effort RAM pre-warm for an active proxy session: fetches and caches the root manifest
    /// (and, when HLS, the first variant playlist / first media segment) in a bounded LRU cache
    /// (max 12 entries, 60s TTL, max 2 MiB/entry) so playback startup hits memory immediately.
    public func prewarmSession(_ sessionId: String) async {
        guard let streamSession = withLock({ sessions[sessionId] }) else { return }
        do {
            guard let (rootResolvedUrl, rootResp) = try await fetchFollowingRedirects(
                targetUrl: streamSession.rootUrl,
                method: "GET",
                requestedRange: nil,
                session: streamSession
            ) else {
                return
            }
            guard rootResp.statusCode >= 200 && rootResp.statusCode < 300 else { return }
            storePrewarmEntry(
                sessionId: sessionId,
                requestUrl: streamSession.rootUrl,
                resolvedUrl: rootResolvedUrl,
                response: rootResp
            )

            guard Self.isHlsResponse(url: rootResolvedUrl, response: rootResp) else { return }
            let rootText = String(decoding: rootResp.body, as: UTF8.self)
            let cleanedRoot: String
            if streamSession.stripHlsAds && !streamSession.isLive {
                cleanedRoot = Self.stripHlsAdsIfVod(
                    rootText,
                    origin: rootResolvedUrl,
                    enabled: true,
                    isLive: false,
                    adHosts: streamSession.adHosts
                ).playlist
            } else {
                cleanedRoot = rootText
            }

            let isMasterPlaylist = cleanedRoot.uppercased().contains("#EXT-X-STREAM-INF")
            guard let firstChildUrl = Self.extractFirstHlsMediaUri(cleanedRoot, baseUrl: rootResolvedUrl) else {
                return
            }

            try Task.checkCancellation()
            guard hasActiveSession(sessionId) else { return }
            guard let (childResolvedUrl, childResp) = try await fetchFollowingRedirects(
                targetUrl: firstChildUrl,
                method: "GET",
                requestedRange: nil,
                session: streamSession
            ) else {
                return
            }
            guard childResp.statusCode >= 200 && childResp.statusCode < 300 else { return }
            storePrewarmEntry(
                sessionId: sessionId,
                requestUrl: firstChildUrl,
                resolvedUrl: childResolvedUrl,
                response: childResp
            )

            if isMasterPlaylist && Self.isHlsResponse(url: childResolvedUrl, response: childResp) {
                let childText = String(decoding: childResp.body, as: UTF8.self)
                let cleanedChild: String
                if streamSession.stripHlsAds && !streamSession.isLive {
                    cleanedChild = Self.stripHlsAdsIfVod(
                        childText,
                        origin: childResolvedUrl,
                        enabled: true,
                        isLive: false,
                        adHosts: streamSession.adHosts
                    ).playlist
                } else {
                    cleanedChild = childText
                }
                guard let firstSegmentUrl = Self.extractFirstHlsMediaUri(cleanedChild, baseUrl: childResolvedUrl) else {
                    return
                }
                try Task.checkCancellation()
                guard hasActiveSession(sessionId) else { return }
                if let (segResolvedUrl, segResp) = try await fetchFollowingRedirects(
                    targetUrl: firstSegmentUrl,
                    method: "GET",
                    requestedRange: nil,
                    session: streamSession
                ), segResp.statusCode >= 200 && segResp.statusCode < 300 {
                    storePrewarmEntry(
                        sessionId: sessionId,
                        requestUrl: firstSegmentUrl,
                        resolvedUrl: segResolvedUrl,
                        response: segResp
                    )
                }
            }
        } catch {
            // Best-effort pre-warm never throws or interrupts playback.
        }
    }

    private static func prewarmCacheKey(sessionId: String, url: URL) -> String {
        "\(sessionId)|\(url.absoluteString)"
    }

    private func purgeExpiredPrewarmLocked(now: Date) {
        var expiredKeys: [String] = []
        for (key, entry) in prewarmCache {
            if now.timeIntervalSince(entry.storedAt) > Self.prewarmTtlSeconds {
                expiredKeys.append(key)
            }
        }
        for key in expiredKeys {
            prewarmCache.removeValue(forKey: key)
        }
        if !expiredKeys.isEmpty {
            let expiredSet = Set(expiredKeys)
            prewarmAccessOrder.removeAll { expiredSet.contains($0) }
        }
    }

    private func purgePrewarmEntriesLocked(sessionId: String) {
        let doomedKeys = prewarmCache.values.compactMap { $0.sessionId == sessionId ? $0.key : nil }
        guard !doomedKeys.isEmpty else { return }
        let doomedSet = Set(doomedKeys)
        for key in doomedKeys {
            prewarmCache.removeValue(forKey: key)
        }
        prewarmAccessOrder.removeAll { doomedSet.contains($0) }
    }

    private func storePrewarmEntry(
        sessionId: String,
        requestUrl: URL,
        resolvedUrl: URL,
        response: ProxyUpstreamResponse
    ) {
        guard response.statusCode >= 200 && response.statusCode < 300 else { return }
        guard response.body.count <= Self.prewarmMaxBodyBytes else { return }
        let now = Date()
        let key = Self.prewarmCacheKey(sessionId: sessionId, url: requestUrl)
        let entry = PrewarmCacheEntry(
            key: key,
            sessionId: sessionId,
            resolvedUrl: resolvedUrl,
            response: response,
            storedAt: now
        )
        withLock {
            guard sessions[sessionId] != nil else { return }
            purgeExpiredPrewarmLocked(now: now)
            prewarmCache[key] = entry
            if let existingIdx = prewarmAccessOrder.firstIndex(of: key) {
                prewarmAccessOrder.remove(at: existingIdx)
            }
            prewarmAccessOrder.append(key)
            while prewarmAccessOrder.count > Self.prewarmMaxEntries {
                let oldestKey = prewarmAccessOrder.removeFirst()
                prewarmCache.removeValue(forKey: oldestKey)
            }
        }
    }

    private func lookupPrewarmEntry(
        sessionId: String,
        requestUrl: URL
    ) -> (resolvedUrl: URL, response: ProxyUpstreamResponse)? {
        let now = Date()
        let key = Self.prewarmCacheKey(sessionId: sessionId, url: requestUrl)
        return withLock {
            guard let entry = prewarmCache[key] else { return nil }
            if now.timeIntervalSince(entry.storedAt) > Self.prewarmTtlSeconds {
                prewarmCache.removeValue(forKey: key)
                prewarmAccessOrder.removeAll { $0 == key }
                return nil
            }
            if let idx = prewarmAccessOrder.firstIndex(of: key) {
                prewarmAccessOrder.remove(at: idx)
            }
            prewarmAccessOrder.append(key)
            return (entry.resolvedUrl, entry.response)
        }
    }

    private static func headerValue(_ headers: [String: String], name: String) -> String? {
        let target = name.lowercased()
        return headers.first(where: { $0.key.lowercased() == target })?.value
    }

    private static func startsWithExtM3u(_ data: Data) -> Bool {
        var prefixStr = String(decoding: data.prefix(64), as: UTF8.self)
        while prefixStr.hasPrefix("\u{FEFF}") {
            prefixStr.removeFirst()
        }
        return prefixStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U")
    }

    private static func isHlsManifestCandidate(url: URL, response: OpenedHeaderStreamResponse) -> Bool {
        let lowerPath = url.path.lowercased()
        if lowerPath.hasSuffix(".m3u8") || lowerPath.hasSuffix(".m3u") {
            return true
        }
        if let ct = headerValue(response.headers, name: "content-type")?.lowercased(),
           ct.contains("mpegurl")
        {
            return true
        }
        return false
    }

    private func openStreamFollowingRedirects(
        targetUrl: URL,
        method: String,
        requestedRange: String?,
        session streamSession: StreamSession,
        discardBodyImmediately: Bool = false
    ) async throws -> (resolvedUrl: URL, response: OpenedHeaderStreamResponse)? {
        let selectedSession = streamSession.allowInvalidCert ? insecureUrlSession : strictUrlSession
        let selectedDelegate = streamSession.allowInvalidCert ? insecureStreamingDelegate : strictStreamingDelegate
        guard let urlSession = selectedSession, let delegate = selectedDelegate else {
            return nil
        }
        var currentUrl = targetUrl
        var currentMethod = method.uppercased()

        for _ in 0...Self.maxRedirects {
            try Task.checkCancellation()
            guard hasActiveSession(streamSession.id) else { throw CancellationError() }
            guard let scheme = currentUrl.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                throw MarcoError.networkFailure("Unsupported redirect scheme")
            }

            var request = URLRequest(url: currentUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.httpMethod = currentMethod
            request.httpShouldHandleCookies = false
            let hopHeaders = streamSession.policy.headers(for: currentUrl, range: requestedRange)
            for (k, v) in hopHeaders {
                request.setValue(v, forHTTPHeaderField: k)
            }

            let opened = try await delegate.openStream(
                session: urlSession,
                request: request,
                requestUrl: currentUrl,
                discardBodyImmediately: discardBodyImmediately || currentMethod == "HEAD"
            )
            try Task.checkCancellation()
            guard hasActiveSession(streamSession.id) else {
                opened.bodyStream?.cancel()
                throw CancellationError()
            }

            if [301, 302, 303, 307, 308].contains(opened.statusCode),
               let rawLoc = Self.headerValue(opened.headers, name: "location")?
                   .trimmingCharacters(in: .whitespacesAndNewlines),
               !rawLoc.isEmpty,
               let nextUrl = URL(string: rawLoc, relativeTo: currentUrl)?.absoluteURL
            {
                opened.bodyStream?.cancel()
                if opened.statusCode == 303 && currentMethod != "HEAD" {
                    currentMethod = "GET"
                }
                currentUrl = nextUrl
                continue
            }
            return (currentUrl, opened)
        }
        return nil
    }

    private func fetchFollowingRedirects(
        targetUrl: URL,
        method: String,
        requestedRange: String?,
        session streamSession: StreamSession,
        maxBodyBytes: Int = LocalHeaderProxyServer.prewarmMaxBodyBytes
    ) async throws -> (resolvedUrl: URL, response: ProxyUpstreamResponse)? {
        if let fetcher = self.customUpstreamFetcher {
            var currentUrl = targetUrl
            var currentMethod = method

            for _ in 0...Self.maxRedirects {
                try Task.checkCancellation()
                guard hasActiveSession(streamSession.id) else { throw CancellationError() }
                guard let scheme = currentUrl.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                    throw MarcoError.networkFailure("Unsupported redirect scheme")
                }
                let hopHeaders = streamSession.policy.headers(for: currentUrl, range: requestedRange)
                let hopResponse = try await fetcher(currentUrl, currentMethod, hopHeaders)
                try Task.checkCancellation()
                guard hasActiveSession(streamSession.id) else { throw CancellationError() }
                if [301, 302, 303, 307, 308].contains(hopResponse.statusCode),
                   let rawLoc = Self.headerValue(hopResponse.headers, name: "location")?
                       .trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawLoc.isEmpty,
                   let nextUrl = URL(string: rawLoc, relativeTo: currentUrl)?.absoluteURL
                {
                    if hopResponse.statusCode == 303 && currentMethod != "HEAD" {
                        currentMethod = "GET"
                    }
                    currentUrl = nextUrl
                    continue
                }
                return (currentUrl, hopResponse)
            }
            return nil
        }

        let byteCap = max(0, maxBodyBytes)
        guard let (resolvedUrl, opened) = try await openStreamFollowingRedirects(
            targetUrl: targetUrl,
            method: method,
            requestedRange: requestedRange,
            session: streamSession,
            discardBodyImmediately: (method.uppercased() == "HEAD" || byteCap == 0)
        ) else {
            return nil
        }
        defer { opened.bodyStream?.cancel() }

        if let declaredLenStr = Self.headerValue(opened.headers, name: "content-length"),
           let declaredLen = Int64(declaredLenStr.trimmingCharacters(in: .whitespaces)),
           declaredLen > Int64(byteCap)
        {
            opened.bodyStream?.cancel()
            return nil
        }

        guard let bodyStream = opened.bodyStream, byteCap > 0 else {
            return (resolvedUrl, ProxyUpstreamResponse(statusCode: opened.statusCode, headers: opened.headers, body: Data()))
        }

        var collected = Data()
        while let chunk = try await bodyStream.nextChunk() {
            try Task.checkCancellation()
            guard hasActiveSession(streamSession.id) else { throw CancellationError() }
            if chunk.isEmpty { continue }
            if collected.count + chunk.count > byteCap {
                bodyStream.cancel()
                return nil
            }
            collected.append(chunk)
        }
        return (resolvedUrl, ProxyUpstreamResponse(statusCode: opened.statusCode, headers: opened.headers, body: collected))
    }

    private static func isHlsResponse(url: URL, response: ProxyUpstreamResponse) -> Bool {
        let contentType = headerValue(response.headers, name: "content-type") ?? ""
        let lowerPath = url.path.lowercased()
        return lowerPath.hasSuffix(".m3u8")
            || lowerPath.hasSuffix(".m3u")
            || contentType.lowercased().contains("mpegurl")
            || startsWithExtM3u(response.body)
    }

    private static func extractFirstHlsMediaUri(_ manifestText: String, baseUrl: URL) -> URL? {
        let baseStr = baseUrl.absoluteString
        let lines = manifestText.components(separatedBy: .newlines)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let resolved = CmsParser.resolveUrl(base: baseStr, relative: trimmed)
            guard let parsed = URL(string: resolved),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else {
                continue
            }
            return parsed
        }
        return nil
    }

    public func registerStreamWithId(
        url: URL,
        policy: NetdiskHeaderPolicy,
        isLive: Bool = false,
        stripHlsAds: Bool = true,
        adHosts: [String] = [],
        allowInvalidCert: Bool = false,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) async throws -> (sessionId: String, proxyUrl: URL) {
        let activePort = try await startIfNeeded()
        var tokenBytes = [UInt8](repeating: 0, count: 12)
        for i in 0..<tokenBytes.count {
            tokenBytes[i] = UInt8.random(in: 0...255)
        }
        let sessionId = tokenBytes.map { String(format: "%02x", $0) }.joined()
        let session = StreamSession(
            id: sessionId,
            rootUrl: url,
            policy: policy,
            isLive: isLive,
            stripHlsAds: stripHlsAds,
            adHosts: adHosts,
            allowInvalidCert: allowInvalidCert,
            contentTypeHint: contentTypeHint,
            fileNameHint: fileNameHint,
            createdAt: Date()
        )

        let evictedHandles = withLock { () -> [ActiveRequestHandle] in
            var evicted: [ActiveRequestHandle] = []
            if sessions.count >= 64,
               let oldest = sessions.min(by: { $0.value.createdAt < $1.value.createdAt })?.key
            {
                sessions.removeValue(forKey: oldest)
                purgePrewarmEntriesLocked(sessionId: oldest)
                if let removed = activeRequestsBySession.removeValue(forKey: oldest) {
                    evicted = Array(removed.values)
                }
            }
            sessions[sessionId] = session
            return evicted
        }
        for h in evictedHandles { h.cancel() }

        let leaf = Self.proxyLeafFileName(
            for: url,
            contentTypeHint: contentTypeHint,
            fileNameHint: fileNameHint
        )
        guard let proxyUrl = URL(string: "http://127.0.0.1:\(activePort)/proxy/\(sessionId)/\(leaf)") else {
            throw MarcoError.networkFailure("无法构造本地代理播放地址")
        }
        return (sessionId, proxyUrl)
    }

    public func registerStreamWithId(
        url: URL,
        headers: [String: String],
        isLive: Bool = false,
        stripHlsAds: Bool = true,
        adHosts: [String] = [],
        allowInvalidCert: Bool = false,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) async throws -> (sessionId: String, proxyUrl: URL) {
        let host = (url.host ?? "").lowercased()
        let isLoopback = (host == "127.0.0.1" || host == "localhost" || host == "::1")
        let hasMediaAuth = headers.keys.contains { key in
            let lk = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lk == "authorization" || lk == "x-emby-token" || lk == "x-emby-authorization" || lk == "x-plex-token"
        }
        let policy = NetdiskHeaderPolicy(
            originUrl: url,
            baseHeaders: headers,
            cookieDomains: [],
            allowInsecureLoopbackCredentials: isLoopback,
            allowSameOriginHttpCredentials: hasMediaAuth,
            defaultUserAgent: CmsClient.defaultSafariUserAgent,
            isGeneralCmsStream: true
        )
        return try await registerStreamWithId(
            url: url,
            policy: policy,
            isLive: isLive,
            stripHlsAds: stripHlsAds,
            adHosts: adHosts,
            allowInvalidCert: allowInvalidCert,
            contentTypeHint: contentTypeHint,
            fileNameHint: fileNameHint
        )
    }

    public func registerStream(
        url: URL,
        policy: NetdiskHeaderPolicy,
        allowInvalidCert: Bool = false,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) async throws -> URL {
        try await registerStreamWithId(
            url: url,
            policy: policy,
            allowInvalidCert: allowInvalidCert,
            contentTypeHint: contentTypeHint,
            fileNameHint: fileNameHint
        ).proxyUrl
    }

    public func registerStream(
        url: URL,
        headers: [String: String],
        allowInvalidCert: Bool = false,
        contentTypeHint: String? = nil,
        fileNameHint: String? = nil
    ) async throws -> URL {
        try await registerStreamWithId(
            url: url,
            headers: headers,
            allowInvalidCert: allowInvalidCert,
            contentTypeHint: contentTypeHint,
            fileNameHint: fileNameHint
        ).proxyUrl
    }

    // MARK: - Disguised MPEG-TS Header Stripping (`0x47` Sync Lock)

    /// Returns `true` when `data` begins with a PNG (`89 50 4E 47`), JPEG (`FF D8 FF`),
    /// GIF (`47 49 46 38`), BMP (`42 4D`), WebP (`RIFF....WEBP`), or ICO/CUR (`00 00 01/02 00`)
    /// image header signature.
    public static func hasFakeImageHeaderMagic(_ data: Data) -> Bool {
        let header = [UInt8](data.prefix(12))
        guard header.count >= 2 else { return false }
        if header.count >= 4
            && header[0] == 0x89 && header[1] == 0x50 && header[2] == 0x4E && header[3] == 0x47
        {
            return true
        }
        if header.count >= 3
            && header[0] == 0xFF && header[1] == 0xD8 && header[2] == 0xFF
        {
            return true
        }
        if header.count >= 4
            && header[0] == 0x47 && header[1] == 0x49 && header[2] == 0x46 && header[3] == 0x38
        {
            return true
        }
        if header[0] == 0x42 && header[1] == 0x4D {
            return true
        }
        // WebP: RIFF....WEBP
        if header.count >= 12
            && header[0] == 0x52 && header[1] == 0x49 && header[2] == 0x46 && header[3] == 0x46
            && header[8] == 0x57 && header[9] == 0x45 && header[10] == 0x42 && header[11] == 0x50
        {
            return true
        }
        // ICO / CUR: 00 00 01 00 or 00 00 02 00 with uint16 LE image count in 1...64
        if header.count >= 6
            && header[0] == 0x00 && header[1] == 0x00
            && (header[2] == 0x01 || header[2] == 0x02) && header[3] == 0x00
        {
            let imageCount = UInt16(header[4]) | (UInt16(header[5]) << 8)
            if imageCount >= 1 && imageCount <= 64 {
                return true
            }
        }
        return false
    }

    /// Returns `true` when `data` begins with an unencrypted 188-byte MPEG-TS `0x47` sync pattern.
    public static func isLikelyMpegTsData(_ data: Data) -> Bool {
        guard data.count >= 188, !hasFakeImageHeaderMagic(data) else { return false }
        let bytes = [UInt8](data.prefix(377))
        guard bytes.first == 0x47 else { return false }
        if bytes.count >= 377 {
            return bytes[188] == 0x47 && bytes[376] == 0x47
        }
        if bytes.count >= 189 {
            return bytes[188] == 0x47
        }
        return true
    }

    private static func shouldForceMpegTsContentType(
        statusCode: Int,
        strippedTsOffset: Int,
        payload: Data,
        requestLeaf: String,
        upstreamContentType: String?,
        isHeadRequest: Bool = false
    ) -> Bool {
        guard statusCode >= 200 && statusCode < 300 else { return false }
        if strippedTsOffset > 0 {
            return true
        }
        if isLikelyMpegTsData(payload) {
            return true
        }
        guard requestLeaf == "seg.ts" else { return false }
        let ctLower = (upstreamContentType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if ctLower.hasPrefix("image/") {
            return true
        }
        let isGenericCt = ctLower.isEmpty
            || ctLower.hasPrefix("text/plain")
            || ctLower.hasPrefix("application/octet-stream")
        if isGenericCt {
            if isHeadRequest {
                return true
            }
            return payload.first == 0x47
        }
        return false
    }

    /// Detects a fake image/padding prefix (e.g. PNG/JPG/GIF/BMP) prepended before an unencrypted
    /// 188-byte MPEG-TS packet stream and returns its byte offset. Returns `0` for standard media.
    public static func findDisguisedTsOffset(_ prefix: Data) -> Int {
        let hasImageMagic = hasFakeImageHeaderMagic(prefix)
        let scanCap = hasImageMagic ? 65_536 : 3_072
        let bytes = [UInt8](prefix.prefix(scanCap + 384))
        guard bytes.count >= 189 else { return 0 }
        // GIF magic starts with 0x47 ('G'), so only short-circuit raw 0x47 TS when no fake image header is present.
        if !hasImageMagic && bytes[0] == 0x47 {
            return 0
        }

        if !hasImageMagic {
            // Never strip ID3, FLV, EBML (MKV/WebM), MP4/fMP4 boxes, #EXTM3U, WEBVTT
            if bytes.count >= 3 && bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33 { return 0 }
            if bytes.count >= 4 {
                if bytes[0] == 0x46 && bytes[1] == 0x4C && bytes[2] == 0x56 { return 0 }
                if bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3 { return 0 }
            }
            if bytes.count >= 8 {
                let box = String(bytes: bytes[4..<8], encoding: .isoLatin1) ?? ""
                if ["ftyp", "styp", "moof", "moov", "mdat", "sidx", "free", "wide"].contains(box) {
                    return 0
                }
            }
            if bytes.count >= 7 {
                var s = 0
                if bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF { s = 3 }
                while s < bytes.count && (bytes[s] == 0x20 || bytes[s] == 0x09 || bytes[s] == 0x0D || bytes[s] == 0x0A) {
                    s += 1
                }
                if s + 7 <= bytes.count, String(bytes: bytes[s..<(s + 7)], encoding: .isoLatin1) == "#EXTM3U" { return 0 }
                if s + 6 <= bytes.count, String(bytes: bytes[s..<(s + 6)], encoding: .isoLatin1) == "WEBVTT" { return 0 }
            }
        }

        let maxOffset = min(bytes.count - 189, scanCap)
        guard maxOffset >= 1 else { return 0 }
        for i in 1...maxOffset {
            if bytes[i] != 0x47 { continue }
            if bytes.count >= i + 377 {
                if bytes[i + 188] == 0x47 && bytes[i + 376] == 0x47 { return i }
            } else if bytes[i + 188] == 0x47 {
                return i
            }
        }
        return 0
    }

    // MARK: - Heuristic HLS VOD Discontinuity Ad Stripping

    private struct HlsSegmentEntry {
        let duration: Double
        let tagLines: [String]
        let uriLine: String
        let resolvedUrl: URL
        let keyTag: String?
    }

    private struct HlsBlock {
        let hasPrecedingDiscontinuity: Bool
        var segments: [HlsSegmentEntry] = []
    }

    public static func stripHlsAdsIfVod(
        _ text: String,
        origin: URL,
        enabled: Bool = true,
        isLive: Bool = false,
        adHosts: [String] = []
    ) -> (playlist: String, removedSegments: Int, removedDuration: Double) {
        guard enabled, !isLive else { return (text, 0, 0.0) }
        let normalizedLines = text.components(separatedBy: "\n").map { raw in
            raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        }

        var isMaster = false
        var isVod = false
        var hasDiscontinuity = false
        for raw in normalizedLines {
            let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if upper.hasPrefix("#EXT-X-STREAM-INF") {
                isMaster = true
                break
            }
            if upper == "#EXT-X-ENDLIST" || upper.hasPrefix("#EXT-X-PLAYLIST-TYPE:VOD") {
                isVod = true
            } else if upper == "#EXT-X-DISCONTINUITY" {
                hasDiscontinuity = true
            }
        }
        guard !isMaster, isVod, hasDiscontinuity else { return (text, 0, 0.0) }

        var headerLines: [String] = []
        var footerLines: [String] = []
        var blocks: [HlsBlock] = []
        var currentBlock = HlsBlock(hasPrecedingDiscontinuity: false)
        var seenFirst = false
        var pendingSegTags: [String] = []
        var pendingDuration: Double?
        var currentKeyTag: String?
        var inFooter = false

        for line in normalizedLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = trimmed.uppercased()
            if upper == "#EXT-X-ENDLIST" {
                inFooter = true
                footerLines.append(line)
                continue
            }
            if inFooter {
                footerLines.append(line)
                continue
            }
            if trimmed.isEmpty {
                if !seenFirst && pendingSegTags.isEmpty { headerLines.append(line) }
                continue
            }
            if upper == "#EXT-X-DISCONTINUITY" {
                if seenFirst {
                    blocks.append(currentBlock)
                    currentBlock = HlsBlock(hasPrecedingDiscontinuity: true)
                } else {
                    seenFirst = true
                }
                pendingSegTags.removeAll()
                pendingDuration = nil
                continue
            }
            if trimmed.hasPrefix("#") {
                if upper.hasPrefix("#EXTINF:") {
                    seenFirst = true
                    let afterColon = String(trimmed.dropFirst(8))
                    let numText = (afterColon.components(separatedBy: ",").first ?? afterColon)
                        .trimmingCharacters(in: .whitespaces)
                    pendingDuration = Double(numText) ?? 0.0
                    pendingSegTags.append(line)
                } else if upper.hasPrefix("#EXT-X-KEY:") {
                    currentKeyTag = line
                    if !seenFirst { headerLines.append(line) }
                    else { pendingSegTags.append(line) }
                } else if upper.hasPrefix("#EXT-X-MAP:")
                    || upper.hasPrefix("#EXT-X-BYTERANGE:")
                    || upper.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:")
                {
                    seenFirst = true
                    pendingSegTags.append(line)
                } else if !seenFirst {
                    headerLines.append(line)
                } else {
                    pendingSegTags.append(line)
                }
                continue
            }

            seenFirst = true
            let resolvedUrl = URL(string: CmsParser.resolveUrl(base: origin.absoluteString, relative: trimmed)) ?? origin
            currentBlock.segments.append(
                HlsSegmentEntry(
                    duration: pendingDuration ?? 0.0,
                    tagLines: pendingSegTags,
                    uriLine: line,
                    resolvedUrl: resolvedUrl,
                    keyTag: currentKeyTag
                )
            )
            pendingSegTags.removeAll()
            pendingDuration = nil
        }
        if !currentBlock.segments.isEmpty { blocks.append(currentBlock) }
        guard blocks.count >= 2 else { return (text, 0, 0.0) }

        var totalDuration = 0.0
        var totalSegments = 0
        var hostDurations: [String: Double] = [:]
        for block in blocks {
            for seg in block.segments {
                totalSegments += 1
                let d = max(0.0, seg.duration)
                totalDuration += d
                let h = (seg.resolvedUrl.host ?? "").lowercased()
                hostDurations[h, default: 0.0] += d
            }
        }
        guard totalSegments > 0, totalDuration > 0.0 else { return (text, 0, 0.0) }

        var primaryHost = (origin.host ?? "").lowercased()
        var maxHostDur = -1.0
        for (h, d) in hostDurations where d > maxHostDur {
            maxHostDur = d
            primaryHost = h
        }

        var removeBlock = [Bool](repeating: false, count: blocks.count)
        var removedSegments = 0
        var removedDuration = 0.0
        let adPathTokens = ["/ad/", "/ads/", "/advert/", "/promo/", "/guanggao/", "ad_", "_ad.", "adjump"]

        for i in 0..<blocks.count {
            let block = blocks[i]
            guard !block.segments.isEmpty, block.segments.count <= 20 else { continue }
            let blockDur = block.segments.reduce(0.0) { $0 + max(0.0, $1.duration) }
            guard blockDur / totalDuration <= 0.40 else { continue }
            guard block.segments.allSatisfy({ $0.duration > 0 && $0.duration <= 60.0 }) else { continue }

            let hitsAd = block.segments.contains { seg in
                let h = (seg.resolvedUrl.host ?? "").lowercased()
                let path = seg.resolvedUrl.path.lowercased()
                if !adHosts.isEmpty && adHosts.contains(where: { pat in
                    let p = pat.lowercased()
                    return h == p || h.hasSuffix(".\(p)") || path.contains(p)
                }) {
                    return true
                }
                if adPathTokens.contains(where: { path.contains($0) }) { return true }
                if !primaryHost.isEmpty && !h.isEmpty && h != primaryHost && blockDur <= 45.0 {
                    return true
                }
                return false
            }
            if hitsAd {
                removeBlock[i] = true
                removedSegments += block.segments.count
                removedDuration += blockDur
            }
        }

        if removedSegments == 0 || removedSegments >= totalSegments || (removedDuration / totalDuration) > 0.40 {
            return (text, 0, 0.0)
        }

        var out = headerLines
        var emittedAnyBlock = false
        var prevWasRemoved = false
        var lastEmittedKeyTag: String? = headerLines.last(where: {
            $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("#EXT-X-KEY:")
        })

        for i in 0..<blocks.count {
            if removeBlock[i] {
                prevWasRemoved = true
                continue
            }
            let block = blocks[i]
            let wasPrecededByRemovedAd = prevWasRemoved
            if emittedAnyBlock && block.hasPrecedingDiscontinuity && !wasPrecededByRemovedAd {
                out.append("#EXT-X-DISCONTINUITY")
            }
            prevWasRemoved = false
            emittedAnyBlock = true
            for (sIdx, seg) in block.segments.enumerated() {
                let blockHasOwnKey = seg.tagLines.contains {
                    $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("#EXT-X-KEY:")
                }
                if sIdx == 0 && !blockHasOwnKey && wasPrecededByRemovedAd,
                   let kTag = seg.keyTag, kTag != lastEmittedKeyTag
                {
                    out.append(kTag)
                    lastEmittedKeyTag = kTag
                }
                for t in seg.tagLines {
                    out.append(t)
                    if t.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("#EXT-X-KEY:") {
                        lastEmittedKeyTag = t
                    }
                }
                out.append(seg.uriLine)
            }
        }
        out.append(contentsOf: footerLines)
        return (out.joined(separator: "\n"), removedSegments, removedDuration)
    }

    /// Rewrites an HLS `.m3u8` manifest so all variant playlists, media segments, and `#EXT-X-KEY` / `#EXT-X-MAP` URIs route through loopback.
    public static func rewriteM3u8Playlist(
        _ manifest: String,
        baseUrl: URL,
        proxyPort: UInt16,
        sessionId: String
    ) -> String {
        let baseStr = baseUrl.absoluteString
        func makeProxyUrl(_ rawRef: String) -> String {
            let trimmed = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return rawRef }
            let resolved = CmsParser.resolveUrl(base: baseStr, relative: trimmed)
            let b64 = Data(resolved.utf8)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            let parsedUrl = URL(string: resolved)
            let fallbackPath: String = {
                let noFrag = resolved.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? resolved
                return noFrag.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? noFrag
            }()
            let pathLower = (parsedUrl?.path ?? fallbackPath).lowercased()
            let rawExt: String
            if let parsedExt = parsedUrl?.pathExtension, !parsedExt.isEmpty {
                rawExt = parsedExt.lowercased()
            } else {
                let lastComp = (pathLower as NSString).lastPathComponent
                rawExt = (lastComp as NSString).pathExtension.lowercased()
            }
            let suffix: String
            if rawExt == "m3u8" || rawExt == "m3u"
                || pathLower.hasSuffix(".m3u8") || pathLower.hasSuffix(".m3u")
            {
                suffix = "sub.m3u8"
            } else if Self.hlsKnownSegmentExtensions.contains(rawExt) {
                suffix = "seg.\(rawExt)"
            } else {
                suffix = "seg.ts"
            }
            return "http://127.0.0.1:\(proxyPort)/proxy/\(sessionId)/\(suffix)?u=\(b64)"
        }

        let uriAttrRegex = try? NSRegularExpression(pattern: #"URI="([^"]+)""#, options: [.caseInsensitive])
        let lines = manifest.components(separatedBy: .newlines)
        var rewritten: [String] = []
        rewritten.reserveCapacity(lines.count)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                rewritten.append("")
                continue
            }
            if trimmed.hasPrefix("#") {
                if let regex = uriAttrRegex, trimmed.uppercased().contains("URI=\"") {
                    let ns = trimmed as NSString
                    let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
                    if !matches.isEmpty {
                        let mutable = NSMutableString(string: trimmed)
                        for m in matches.reversed() {
                            let innerUri = ns.substring(with: m.range(at: 1))
                            let proxied = makeProxyUrl(innerUri)
                            mutable.replaceCharacters(in: m.range, with: "URI=\"\(proxied)\"")
                        }
                        rewritten.append(mutable as String)
                        continue
                    }
                }
                rewritten.append(trimmed)
                continue
            }
            rewritten.append(makeProxyUrl(trimmed))
        }
        return rewritten.joined(separator: "\n")
    }

    // MARK: - Loopback Connection Handling

    private func handleConnection(_ connection: LoopbackTcpConnection) {
        connection.start(queue: queue)
        receiveHttpRequest(connection: connection, accumulated: Data())
    }

    private func receiveHttpRequest(connection: LoopbackTcpConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] data, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var buffer = accumulated
            if let chunk = data, !chunk.isEmpty { buffer.append(chunk) }
            if buffer.count > 65_536 {
                self.sendError(connection: connection, status: 413, message: "Request header too large")
                return
            }
            if let headerEnd = buffer.range(of: Data([0x0D, 0x0A, 0x0D, 0x0A])) {
                let headerData = buffer.subdata(in: 0..<headerEnd.lowerBound)
                self.processRequestHeader(headerData, connection: connection, clientHalfClosed: isComplete)
            } else if isComplete {
                connection.cancel()
            } else {
                self.receiveHttpRequest(connection: connection, accumulated: buffer)
            }
        }
    }

    private func processRequestHeader(_ headerData: Data, connection: LoopbackTcpConnection, clientHalfClosed: Bool = false) {
        let headerText = String(decoding: headerData, as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendError(connection: connection, status: 400, message: "Bad Request")
            return
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else {
            sendError(connection: connection, status: 400, message: "Bad Request")
            return
        }
        let method = parts[0].uppercased()
        guard method == "GET" || method == "HEAD" else {
            sendError(connection: connection, status: 405, message: "Method Not Allowed")
            return
        }
        let rawTarget = parts[1]

        var clientHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            clientHeaders[key] = val
        }

        guard let comps = URLComponents(string: "http://127.0.0.1\(rawTarget.hasPrefix("/") ? "" : "/")\(rawTarget)") else {
            sendError(connection: connection, status: 400, message: "Invalid Target")
            return
        }
        let segments = comps.path.split(separator: "/").map(String.init)
        guard segments.count >= 2, (segments[0] == "proxy" || segments[0] == "stream") else {
            sendError(connection: connection, status: 404, message: "Not Found")
            return
        }
        let sessionId = segments[1]
        let requestLeaf = segments.count >= 3 ? segments[2].lowercased() : ""

        lock.lock()
        let session = sessions[sessionId]
        let activePort = port
        lock.unlock()

        guard let streamSession = session else {
            sendError(connection: connection, status: 404, message: "Expired stream session")
            return
        }

        let targetUrl: URL
        if let encodedU = comps.queryItems?.first(where: { $0.name == "u" })?.value, !encodedU.isEmpty {
            var b64 = encodedU
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            while b64.count % 4 != 0 { b64.append("=") }
            guard let decodedData = Data(base64Encoded: b64),
                  let decodedStr = String(data: decodedData, encoding: .utf8),
                  let resolvedUrl = URL(string: decodedStr),
                  let scheme = resolvedUrl.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https")
            else {
                sendError(connection: connection, status: 400, message: "Invalid sub-resource URL")
                return
            }
            targetUrl = resolvedUrl
        } else {
            targetUrl = streamSession.rootUrl
        }

        let requestedRange = clientHeaders["range"]
        let requestId = UUID()

        let requestTask = Task { [weak self] in
            guard let self = self else {
                connection.cancel()
                return
            }
            defer {
                self.unregisterActiveRequest(sessionId: sessionId, requestId: requestId)
            }
            do {
                if requestedRange == nil,
                   let cached = self.lookupPrewarmEntry(sessionId: sessionId, requestUrl: targetUrl)
                {
                    try Task.checkCancellation()
                    guard self.hasActiveSession(sessionId) else { throw CancellationError() }
                    self.serveBufferedUpstreamResponse(
                        connection: connection,
                        method: method,
                        requestLeaf: requestLeaf,
                        requestedRange: requestedRange,
                        currentUrl: cached.resolvedUrl,
                        upstream: cached.response,
                        streamSession: streamSession,
                        activePort: activePort,
                        sessionId: sessionId
                    )
                    return
                }

                if self.customUpstreamFetcher != nil {
                    guard let fetched = try await self.fetchFollowingRedirects(
                        targetUrl: targetUrl,
                        method: method,
                        requestedRange: requestedRange,
                        session: streamSession
                    ) else {
                        self.sendError(connection: connection, status: 502, message: "Too many upstream redirects")
                        return
                    }
                    try Task.checkCancellation()
                    guard self.hasActiveSession(sessionId) else { throw CancellationError() }
                    self.serveBufferedUpstreamResponse(
                        connection: connection,
                        method: method,
                        requestLeaf: requestLeaf,
                        requestedRange: requestedRange,
                        currentUrl: fetched.resolvedUrl,
                        upstream: fetched.response,
                        streamSession: streamSession,
                        activePort: activePort,
                        sessionId: sessionId
                    )
                    return
                }

                await self.serveStreamingRequest(
                    connection: connection,
                    targetUrl: targetUrl,
                    method: method,
                    requestLeaf: requestLeaf,
                    requestedRange: requestedRange,
                    streamSession: streamSession,
                    activePort: activePort,
                    sessionId: sessionId
                )
            } catch is CancellationError {
                connection.cancel()
            } catch {
                if Task.isCancelled || !self.hasActiveSession(sessionId) {
                    connection.cancel()
                } else {
                    self.sendError(connection: connection, status: 502, message: "Upstream fetch failed")
                }
            }
        }

        let registered = registerActiveRequest(sessionId: sessionId, requestId: requestId) {
            requestTask.cancel()
            connection.cancel()
        }
        if !registered {
            requestTask.cancel()
            connection.cancel()
            return
        }

        connection.setDisconnectHandler {
            requestTask.cancel()
        }
        if !clientHalfClosed {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, isComplete, error in
                if error != nil && !isComplete {
                    requestTask.cancel()
                }
            }
        }
    }

    private func serveBufferedUpstreamResponse(
        connection: LoopbackTcpConnection,
        method: String,
        requestLeaf: String,
        requestedRange: String?,
        currentUrl: URL,
        upstream: ProxyUpstreamResponse,
        streamSession: StreamSession,
        activePort: UInt16,
        sessionId: String
    ) {
        let isHls = Self.isHlsResponse(url: currentUrl, response: upstream)

        if isHls && upstream.statusCode >= 200 && upstream.statusCode < 300 {
            let manifestText = String(decoding: upstream.body, as: UTF8.self)
            let cleanedManifest: String
            if streamSession.stripHlsAds && !streamSession.isLive {
                cleanedManifest = Self.stripHlsAdsIfVod(
                    manifestText,
                    origin: currentUrl,
                    enabled: true,
                    isLive: false,
                    adHosts: streamSession.adHosts
                ).playlist
            } else {
                cleanedManifest = manifestText
            }
            let rewritten = Self.rewriteM3u8Playlist(
                cleanedManifest,
                baseUrl: currentUrl,
                proxyPort: activePort,
                sessionId: sessionId
            )
            let payload = Data(rewritten.utf8)
            sendResponse(
                connection: connection,
                status: 200,
                headers: [
                    "Content-Type": "application/vnd.apple.mpegurl; charset=utf-8",
                    "Cache-Control": "no-store",
                    "Content-Length": "\(payload.count)",
                ],
                body: method == "HEAD" ? Data() : payload
            )
            return
        }

        var bodyOut = upstream.body
        var outContentType = Self.headerValue(upstream.headers, name: "content-type")
        var strippedTsOffset = 0
        let canStripDisguisedTs = (upstream.statusCode == 200)
            || (upstream.statusCode == 206 && Self.isZeroStartByteRange(requestedRange))
        if canStripDisguisedTs && method != "HEAD" {
            let tsOffset = Self.findDisguisedTsOffset(bodyOut)
            if tsOffset > 0 && tsOffset < bodyOut.count {
                bodyOut = Data(bodyOut[(bodyOut.startIndex + tsOffset)..<bodyOut.endIndex])
                outContentType = "video/mp2t"
                strippedTsOffset = tsOffset
            }
        }
        if Self.shouldForceMpegTsContentType(
            statusCode: upstream.statusCode,
            strippedTsOffset: strippedTsOffset,
            payload: bodyOut,
            requestLeaf: requestLeaf,
            upstreamContentType: outContentType,
            isHeadRequest: method == "HEAD"
        ) {
            outContentType = "video/mp2t"
        } else {
            outContentType = Self.inferEffectiveMediaContentType(
                statusCode: upstream.statusCode,
                upstreamContentType: outContentType,
                requestLeaf: requestLeaf,
                targetUrl: currentUrl,
                firstChunk: method == "HEAD" ? nil : bodyOut,
                contentTypeHint: streamSession.contentTypeHint,
                fileNameHint: streamSession.fileNameHint
            )
        }
        var respHeaders: [String: String] = [
            "Cache-Control": "no-store",
        ]
        if method == "HEAD" {
            if let upstreamLen = Self.headerValue(upstream.headers, name: "content-length"), !upstreamLen.isEmpty {
                respHeaders["Content-Length"] = upstreamLen
            } else {
                respHeaders["Content-Length"] = "\(bodyOut.count)"
            }
        } else {
            respHeaders["Content-Length"] = "\(bodyOut.count)"
        }
        if let acceptRanges = Self.headerValue(upstream.headers, name: "accept-ranges"), !acceptRanges.isEmpty {
            respHeaders["Accept-Ranges"] = acceptRanges
        }
        if let contentRange = Self.headerValue(upstream.headers, name: "content-range"), !contentRange.isEmpty {
            if strippedTsOffset > 0 && upstream.statusCode == 206 {
                respHeaders["Content-Range"] = Self.adjustContentRangeAfterStrip(
                    contentRange,
                    strippedBytes: strippedTsOffset,
                    newLength: Int64(bodyOut.count)
                )
            } else {
                respHeaders["Content-Range"] = contentRange
            }
        }
        respHeaders["Content-Type"] = outContentType ?? "application/octet-stream"
        sendResponse(
            connection: connection,
            status: upstream.statusCode,
            headers: respHeaders,
            body: method == "HEAD" ? Data() : bodyOut
        )
    }

    private func serveStreamingRequest(
        connection: LoopbackTcpConnection,
        targetUrl: URL,
        method: String,
        requestLeaf: String,
        requestedRange: String?,
        streamSession: StreamSession,
        activePort: UInt16,
        sessionId: String
    ) async {
        var headersSent = false
        do {
            guard let (currentUrl, opened) = try await openStreamFollowingRedirects(
                targetUrl: targetUrl,
                method: method,
                requestedRange: requestedRange,
                session: streamSession,
                discardBodyImmediately: (method == "HEAD")
            ) else {
                headersSent = true
                sendError(connection: connection, status: 502, message: "Too many upstream redirects")
                return
            }
            defer { opened.bodyStream?.cancel() }

            try Task.checkCancellation()
            guard hasActiveSession(sessionId) else { throw CancellationError() }

            if method == "HEAD" {
                opened.bodyStream?.cancel()
                var headHeaders: [String: String] = [
                    "Cache-Control": "no-store",
                ]
                let upstreamCt = Self.headerValue(opened.headers, name: "content-type")
                if Self.shouldForceMpegTsContentType(
                    statusCode: opened.statusCode,
                    strippedTsOffset: 0,
                    payload: Data(),
                    requestLeaf: requestLeaf,
                    upstreamContentType: upstreamCt,
                    isHeadRequest: true
                ) {
                    headHeaders["Content-Type"] = "video/mp2t"
                } else if Self.isHlsManifestCandidate(url: currentUrl, response: opened) {
                    headHeaders["Content-Type"] = "application/vnd.apple.mpegurl; charset=utf-8"
                } else {
                    headHeaders["Content-Type"] = Self.inferEffectiveMediaContentType(
                        statusCode: opened.statusCode,
                        upstreamContentType: upstreamCt,
                        requestLeaf: requestLeaf,
                        targetUrl: currentUrl,
                        firstChunk: nil,
                        contentTypeHint: streamSession.contentTypeHint,
                        fileNameHint: streamSession.fileNameHint
                    )
                }
                if let len = Self.headerValue(opened.headers, name: "content-length"), !len.isEmpty {
                    headHeaders["Content-Length"] = len
                }
                if let ar = Self.headerValue(opened.headers, name: "accept-ranges"), !ar.isEmpty {
                    headHeaders["Accept-Ranges"] = ar
                }
                if let cr = Self.headerValue(opened.headers, name: "content-range"), !cr.isEmpty {
                    headHeaders["Content-Range"] = cr
                }
                headersSent = true
                sendResponse(connection: connection, status: opened.statusCode, headers: headHeaders, body: Data())
                return
            }

            let isSuccess = (opened.statusCode >= 200 && opened.statusCode < 300)
            let declaredContentLength: Int64? = Self.headerValue(opened.headers, name: "content-length")
                .flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }

            var firstChunk: Data?
            if let bodyStream = opened.bodyStream {
                while let next = try await bodyStream.nextChunk() {
                    try Task.checkCancellation()
                    guard hasActiveSession(sessionId) else { throw CancellationError() }
                    if !next.isEmpty {
                        firstChunk = next
                        break
                    }
                }
            }

            let withinManifestLimit = declaredContentLength == nil || (declaredContentLength ?? 0) <= Int64(Self.maxManifestBytes)
            let isManifest = isSuccess && withinManifestLimit && (
                Self.isHlsManifestCandidate(url: currentUrl, response: opened)
                    || (firstChunk.map(Self.startsWithExtM3u) ?? false)
            )

            if isManifest {
                var manifestData = firstChunk ?? Data()
                if let bodyStream = opened.bodyStream {
                    while manifestData.count < Self.maxManifestBytes, let next = try await bodyStream.nextChunk() {
                        try Task.checkCancellation()
                        guard hasActiveSession(sessionId) else { throw CancellationError() }
                        if next.isEmpty { continue }
                        let remaining = Self.maxManifestBytes - manifestData.count
                        if next.count >= remaining {
                            manifestData.append(next.prefix(remaining))
                            bodyStream.cancel()
                            break
                        }
                        manifestData.append(next)
                    }
                }

                let manifestText = String(decoding: manifestData, as: UTF8.self)
                let cleanedManifest: String
                if streamSession.stripHlsAds && !streamSession.isLive {
                    cleanedManifest = Self.stripHlsAdsIfVod(
                        manifestText,
                        origin: currentUrl,
                        enabled: true,
                        isLive: false,
                        adHosts: streamSession.adHosts
                    ).playlist
                } else {
                    cleanedManifest = manifestText
                }
                let rewritten = Self.rewriteM3u8Playlist(
                    cleanedManifest,
                    baseUrl: currentUrl,
                    proxyPort: activePort,
                    sessionId: sessionId
                )
                let payload = Data(rewritten.utf8)
                headersSent = true
                sendResponse(
                    connection: connection,
                    status: 200,
                    headers: [
                        "Content-Type": "application/vnd.apple.mpegurl; charset=utf-8",
                        "Cache-Control": "no-store",
                        "Content-Length": "\(payload.count)",
                    ],
                    body: payload
                )
                return
            }

            // Non-manifest binary media / Range MP4 / MKV / FLV / TS / live stream:
            // Zero-buffering first-packet check; only probe up to 65,536 bytes when a fake image header
            // magic (PNG/JPEG/GIF/BMP) is present and 0x47 sync lock hasn't been found yet.
            var initialBuffer = firstChunk ?? Data()
            var outContentType = Self.headerValue(opened.headers, name: "content-type")
            var strippedTsOffset = 0
            let canStripDisguisedTs = (opened.statusCode == 200)
                || (opened.statusCode == 206 && Self.isZeroStartByteRange(requestedRange))

            if canStripDisguisedTs && !initialBuffer.isEmpty {
                if initialBuffer.count < 12, let bodyStream = opened.bodyStream {
                    while initialBuffer.count < 12, let next = try await bodyStream.nextChunk() {
                        try Task.checkCancellation()
                        guard hasActiveSession(sessionId) else { throw CancellationError() }
                        if !next.isEmpty {
                            initialBuffer.append(next)
                        }
                    }
                }
                var tsOffset = Self.findDisguisedTsOffset(initialBuffer)
                if tsOffset == 0 && Self.hasFakeImageHeaderMagic(initialBuffer), let bodyStream = opened.bodyStream {
                    let probeCap = Self.disguisedTsProbeMaxBytes + 384
                    while initialBuffer.count < probeCap, let next = try await bodyStream.nextChunk() {
                        try Task.checkCancellation()
                        guard hasActiveSession(sessionId) else { throw CancellationError() }
                        if next.isEmpty { continue }
                        initialBuffer.append(next)
                        tsOffset = Self.findDisguisedTsOffset(initialBuffer)
                        if tsOffset > 0 { break }
                    }
                }
                if tsOffset > 0 && tsOffset < initialBuffer.count {
                    initialBuffer = Data(initialBuffer[(initialBuffer.startIndex + tsOffset)..<initialBuffer.endIndex])
                    outContentType = "video/mp2t"
                    strippedTsOffset = tsOffset
                }
            }

            if Self.shouldForceMpegTsContentType(
                statusCode: opened.statusCode,
                strippedTsOffset: strippedTsOffset,
                payload: initialBuffer,
                requestLeaf: requestLeaf,
                upstreamContentType: outContentType,
                isHeadRequest: false
            ) {
                outContentType = "video/mp2t"
            } else {
                outContentType = Self.inferEffectiveMediaContentType(
                    statusCode: opened.statusCode,
                    upstreamContentType: outContentType,
                    requestLeaf: requestLeaf,
                    targetUrl: currentUrl,
                    firstChunk: initialBuffer,
                    contentTypeHint: streamSession.contentTypeHint,
                    fileNameHint: streamSession.fileNameHint
                )
            }

            let resolvedContentType = outContentType.flatMap { $0.isEmpty ? nil : $0 } ?? "application/octet-stream"
            var respHeaders: [String: String] = [
                "Cache-Control": "no-store",
                "Content-Type": resolvedContentType,
            ]
            var adjustedLength: Int64?
            if let origLen = declaredContentLength, origLen >= 0 {
                let computedLen = strippedTsOffset > 0
                    ? max(Int64(initialBuffer.count), origLen - Int64(strippedTsOffset))
                    : origLen
                adjustedLength = computedLen
                respHeaders["Content-Length"] = "\(computedLen)"
            }
            if let acceptRanges = Self.headerValue(opened.headers, name: "accept-ranges"), !acceptRanges.isEmpty {
                respHeaders["Accept-Ranges"] = acceptRanges
            }
            if let contentRange = Self.headerValue(opened.headers, name: "content-range"), !contentRange.isEmpty {
                if strippedTsOffset > 0 && opened.statusCode == 206 {
                    let rangeNewLen: Int64 = adjustedLength
                        ?? Self.parseZeroBasedRangeEnd(contentRange).map { max(Int64(initialBuffer.count), ($0 + 1) - Int64(strippedTsOffset)) }
                        ?? Int64(initialBuffer.count)
                    respHeaders["Content-Range"] = Self.adjustContentRangeAfterStrip(
                        contentRange,
                        strippedBytes: strippedTsOffset,
                        newLength: rangeNewLen
                    )
                } else {
                    respHeaders["Content-Range"] = contentRange
                }
            }

            headersSent = true
            let headerPacket = Data(Self.formatHttpHeaderBlock(status: opened.statusCode, headers: respHeaders).utf8)
            try await Self.sendPacket(connection: connection, data: headerPacket)

            if !initialBuffer.isEmpty {
                try await sendBodyChunked(connection: connection, data: initialBuffer)
            }
            if let bodyStream = opened.bodyStream {
                while let chunk = try await bodyStream.nextChunk() {
                    try Task.checkCancellation()
                    guard hasActiveSession(sessionId) else { throw CancellationError() }
                    if chunk.isEmpty { continue }
                    try await sendBodyChunked(connection: connection, data: chunk)
                }
            }
            closeConnectionAfterBody(connection)
        } catch is CancellationError {
            connection.cancel()
        } catch {
            if headersSent || Task.isCancelled || !hasActiveSession(sessionId) {
                connection.cancel()
            } else {
                sendError(connection: connection, status: 502, message: "Upstream fetch failed")
            }
        }
    }

    private func sendBodyChunked(connection: LoopbackTcpConnection, data: Data) async throws {
        guard !data.isEmpty else { return }
        let chunkSize = Self.streamingChunkSizeBytes
        var offset = data.startIndex
        while offset < data.endIndex {
            try Task.checkCancellation()
            let nextOffset = min(offset + chunkSize, data.endIndex)
            let slice = (offset == data.startIndex && nextOffset == data.endIndex)
                ? data
                : Data(data[offset..<nextOffset])
            try await Self.sendPacket(connection: connection, data: slice)
            withLock {
                totalStreamedChunks += 1
                totalStreamedBytes += Int64(slice.count)
            }
            offset = nextOffset
        }
    }

    private static func isZeroStartByteRange(_ rawRange: String?) -> Bool {
        guard let rawRange = rawRange else { return false }
        let compact = rawRange
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        return compact.hasPrefix("bytes=0-")
    }

    private static func parseZeroBasedRangeEnd(_ rawContentRange: String) -> Int64? {
        let trimmed = rawContentRange.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let afterBytes = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        guard let rangePart = afterBytes.split(separator: "/", maxSplits: 1).first else { return nil }
        let bounds = rangePart.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard bounds.count == 2, bounds[0] == "0", let end = Int64(bounds[1]), end >= 0 else { return nil }
        return end
    }

    private static func adjustContentRangeAfterStrip(
        _ rawContentRange: String,
        strippedBytes: Int,
        newLength: Int64
    ) -> String {
        guard strippedBytes > 0, newLength > 0 else { return rawContentRange }
        let trimmed = rawContentRange.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return rawContentRange }
        let totalStr = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let newEnd = newLength - 1
        if totalStr == "*" {
            return "bytes 0-\(newEnd)/*"
        }
        if let total = Int64(totalStr) {
            let adjustedTotal = max(newLength, total - Int64(strippedBytes))
            return "bytes 0-\(newEnd)/\(adjustedTotal)"
        }
        return rawContentRange
    }

    private func registerActiveRequest(
        sessionId: String,
        requestId: UUID,
        onCancel: @escaping @Sendable () -> Void
    ) -> Bool {
        withLock {
            guard sessions[sessionId] != nil else { return false }
            var map = activeRequestsBySession[sessionId] ?? [:]
            map[requestId] = ActiveRequestHandle(cancel: onCancel)
            activeRequestsBySession[sessionId] = map
            return true
        }
    }

    private func unregisterActiveRequest(sessionId: String, requestId: UUID) {
        withLock {
            guard var map = activeRequestsBySession[sessionId] else { return }
            map.removeValue(forKey: requestId)
            if map.isEmpty {
                activeRequestsBySession.removeValue(forKey: sessionId)
            } else {
                activeRequestsBySession[sessionId] = map
            }
        }
    }

    private static func formatHttpHeaderBlock(status: Int, headers: [String: String]) -> String {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 206: reason = "Partial Content"
        case 301: reason = "Moved Permanently"
        case 302: reason = "Found"
        case 304: reason = "Not Modified"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Payload Too Large"
        case 416: reason = "Range Not Satisfiable"
        case 500: reason = "Internal Server Error"
        case 502: reason = "Bad Gateway"
        case 503: reason = "Service Unavailable"
        default: reason = "Response"
        }
        var headerLines = ["HTTP/1.1 \(status) \(reason)", "Connection: close"]
        for (k, v) in headers {
            headerLines.append("\(k): \(v)")
        }
        return headerLines.joined(separator: "\r\n") + "\r\n\r\n"
    }

    private static func sendPacket(connection: LoopbackTcpConnection, data: Data) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: data) { error in
                    if let error = error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private func closeConnectionAfterBody(_ connection: LoopbackTcpConnection) {
        Self.finishConnectionCleanly(connection, finalData: nil, cleanupQueue: queue)
    }

    private func sendError(connection: LoopbackTcpConnection, status: Int, message: String) {
        let body = Data(message.utf8)
        sendResponse(
            connection: connection,
            status: status,
            headers: [
                "Content-Type": "text/plain; charset=utf-8",
                "Content-Length": "\(body.count)",
            ],
            body: body
        )
    }

    private func sendResponse(
        connection: LoopbackTcpConnection,
        status: Int,
        headers: [String: String],
        body: Data
    ) {
        let headerBlock = Self.formatHttpHeaderBlock(status: status, headers: headers)
        var packet = Data(headerBlock.utf8)
        packet.append(body)
        Self.finishConnectionCleanly(connection, finalData: packet, cleanupQueue: queue)
    }

    private static func finishConnectionCleanly(
        _ connection: LoopbackTcpConnection,
        finalData: Data? = nil,
        cleanupQueue: DispatchQueue
    ) {
        let cleaned = MarcoOnceFlag()
        connection.send(
            content: finalData,
            isComplete: true
        ) { error in
            if error != nil {
                if cleaned.tryClaim() {
                    connection.cancel()
                }
                return
            }
            cleanupQueue.asyncAfter(deadline: .now() + 1.5) {
                if cleaned.tryClaim() {
                    connection.cancel()
                }
            }
        }
    }
}

private final class OfflineHlsLeaseBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var lease: OfflineHlsLease?
    private var pending: [LoopbackTcpConnection] = []

    func attach(_ lease: OfflineHlsLease) {
        lock.lock()
        self.lease = lease
        let queued = pending
        pending.removeAll()
        lock.unlock()
        for conn in queued {
            lease.handleIncomingConnection(conn)
        }
    }

    func receive(_ connection: LoopbackTcpConnection) {
        lock.lock()
        if let lease = lease {
            lock.unlock()
            lease.handleIncomingConnection(connection)
            return
        }
        pending.append(connection)
        lock.unlock()
    }
}

/// Pure-offline loopback HTTP server serving downloaded local `.m3u8` packages strictly
/// within their canonical parent directory (path-traversal protected, zero network egress).
public final class OfflineHlsLease: @unchecked Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.offline-hls")
    private let listener: LoopbackTcpListener
    private let capability: String
    private let masterFile: URL
    private let rootDirPath: String
    private let lock = NSLock()
    private var closed = false

    private init(
        listener: LoopbackTcpListener,
        port: UInt16,
        capability: String,
        masterFile: URL,
        rootDirPath: String
    ) {
        self.listener = listener
        self.capability = capability
        self.masterFile = masterFile
        self.rootDirPath = rootDirPath
        self.url = URL(string: "http://127.0.0.1:\(port)/offline/\(capability)/master.m3u8")!
    }

    deinit {
        close()
    }

    public static func isLocalM3u8(_ rawPath: String) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("rtmp://") || lower.hasPrefix("rtsp://") {
            return false
        }
        let path: String
        if lower.hasPrefix("file://"), let u = URL(string: trimmed) {
            path = u.path
        } else {
            path = trimmed
        }
        return path.lowercased().hasSuffix(".m3u8") && FileManager.default.fileExists(atPath: path)
    }

    public static func open(path rawPath: String) async throws -> OfflineHlsLease {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileUrl = trimmed.lowercased().hasPrefix("file://")
            ? (URL(string: trimmed) ?? URL(fileURLWithPath: trimmed))
            : URL(fileURLWithPath: trimmed)
        let canonicalMaster = fileUrl.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: canonicalMaster.path) else {
            throw MarcoError.storageError("离线 HLS 清单不存在：\(canonicalMaster.path)")
        }
        let canonicalRoot = canonicalMaster.deletingLastPathComponent().resolvingSymlinksInPath().path

        var capBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<capBytes.count { capBytes[i] = UInt8.random(in: 0...255) }
        let capability = capBytes.map { String(format: "%02x", $0) }.joined()

        let startQueue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.offline-hls.start")
        let leaseBox = OfflineHlsLeaseBox()
        let startedListener = try await LoopbackTcpListener.start(
            queue: startQueue,
            loopbackOnly: true
        ) { conn in
            leaseBox.receive(conn)
        }

        let lease = OfflineHlsLease(
            listener: startedListener,
            port: startedListener.port,
            capability: capability,
            masterFile: canonicalMaster,
            rootDirPath: canonicalRoot
        )
        leaseBox.attach(lease)
        return lease
    }

    public func close() {
        lock.lock()
        let already = closed
        closed = true
        lock.unlock()
        if !already {
            listener.cancel()
        }
    }

    internal func handleIncomingConnection(_ conn: LoopbackTcpConnection) {
        handle(conn)
    }

    private func resolveTargetFile(requestPath: String) -> URL? {
        let prefix = "/offline/\(capability)/"
        guard requestPath.hasPrefix(prefix) else { return nil }
        let rel = String(requestPath.dropFirst(prefix.count))
        guard !rel.isEmpty, !rel.contains("\0"), !rel.contains("\\") else { return nil }
        if rel == "master.m3u8" { return masterFile }
        let segs = rel.split(separator: "/").map(String.init)
        for s in segs where s.isEmpty || s == "." || s == ".." {
            return nil
        }
        let candidate = URL(fileURLWithPath: rootDirPath).appendingPathComponent(segs.joined(separator: "/"))
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        let resolved = candidate.resolvingSymlinksInPath()
        let rootPrefix = rootDirPath.hasSuffix("/") ? rootDirPath : "\(rootDirPath)/"
        guard resolved.path.hasPrefix(rootPrefix) else { return nil }
        return resolved
    }

    private func contentTypeFor(_ path: String) -> String {
        let lower = path.lowercased()
        if lower.hasSuffix(".m3u8") { return "application/vnd.apple.mpegurl; charset=utf-8" }
        if lower.hasSuffix(".ts") { return "video/mp2t" }
        if lower.hasSuffix(".m4s") || lower.hasSuffix(".mp4") { return "video/mp4" }
        if lower.hasSuffix(".m4a") { return "audio/mp4" }
        if lower.hasSuffix(".aac") { return "audio/aac" }
        return "application/octet-stream"
    }

    private func handle(_ conn: LoopbackTcpConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, err in
            guard let self = self, err == nil, let data = data, !data.isEmpty else {
                conn.cancel()
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.components(separatedBy: "\r\n")
            guard let reqLine = lines.first else {
                conn.cancel()
                return
            }
            let parts = reqLine.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else {
                conn.cancel()
                return
            }
            let method = parts[0].uppercased()
            let rawPath = parts[1].components(separatedBy: "?").first ?? parts[1]
            guard method == "GET" || method == "HEAD",
                  let target = self.resolveTargetFile(requestPath: rawPath),
                  let fileData = try? Data(contentsOf: target)
            else {
                let nf = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                Self.finishConnectionCleanly(conn, finalData: Data(nf.utf8), cleanupQueue: self.queue)
                return
            }
            let hdr = [
                "HTTP/1.1 200 OK",
                "Content-Type: \(self.contentTypeFor(target.path))",
                "Accept-Ranges: bytes",
                "Cache-Control: no-store",
                "Content-Length: \(fileData.count)",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            var pkt = Data(hdr.utf8)
            if method == "GET" { pkt.append(fileData) }
            Self.finishConnectionCleanly(conn, finalData: pkt, cleanupQueue: self.queue)
        }
    }

    private static func finishConnectionCleanly(
        _ connection: LoopbackTcpConnection,
        finalData: Data? = nil,
        cleanupQueue: DispatchQueue
    ) {
        let cleaned = MarcoOnceFlag()
        connection.send(
            content: finalData,
            isComplete: true
        ) { error in
            if error != nil {
                if cleaned.tryClaim() {
                    connection.cancel()
                }
                return
            }
            cleanupQueue.asyncAfter(deadline: .now() + 1.5) {
                if cleaned.tryClaim() {
                    connection.cancel()
                }
            }
        }
    }
}
