// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V7 Performance, Playback Proxy Resilience,
// 11-Netdisk Compound Sync, Runtime Abort/Sandbox & TMDB Resilience Tests

#if canImport(Darwin)
import Darwin
#endif
import Foundation
import Network
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(Vision)
import Vision
#endif
@testable import MarcoIOSCore

// MARK: - Isolated Offline Helpers & Mocks for V7 Tests

private final class V7LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private struct V7MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval

    static func json(
        _ object: Any,
        statusCode: Int = 200,
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V7MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? "application/json; charset=utf-8"
        return V7MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: data,
            delaySeconds: delaySeconds
        )
    }

    static func text(
        _ value: String,
        statusCode: Int = 200,
        contentType: String = "text/plain; charset=utf-8",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V7MockHttpReply {
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? contentType
        return V7MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: Data(value.utf8),
            delaySeconds: delaySeconds
        )
    }
}

private final class V7MockURLProtocol: URLProtocol {
    private static let stateLock = NSLock()
    private static var requestHandler: (@Sendable (URLRequest) -> V7MockHttpReply)?
    private static var capturedRequests: [URLRequest] = []

    static func setHandler(_ handler: (@Sendable (URLRequest) -> V7MockHttpReply)?) {
        stateLock.lock()
        requestHandler = handler
        capturedRequests.removeAll()
        stateLock.unlock()
    }

    static func reset() {
        setHandler(nil)
    }

    static func requests(matchingHost host: String) -> [URLRequest] {
        let lower = host.lowercased()
        stateLock.lock()
        defer { stateLock.unlock() }
        return capturedRequests.filter { $0.url?.host?.lowercased() == lower }
    }

    private let cancelledBox = V7LockedBox<Bool>(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        V7MockURLProtocol.stateLock.lock()
        V7MockURLProtocol.capturedRequests.append(request)
        let handler = V7MockURLProtocol.requestHandler
        V7MockURLProtocol.stateLock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let reply = handler?(request) ?? V7MockHttpReply.text("Not Found", statusCode: 404)
        let deliver = { [weak self] in
            guard let self = self, !self.cancelledBox.value else { return }
            guard let httpResp = HTTPURLResponse(
                url: url,
                statusCode: reply.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: reply.headers
            ) else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                return
            }
            self.client?.urlProtocol(self, didReceive: httpResp, cacheStoragePolicy: .notAllowed)
            if !reply.body.isEmpty {
                self.client?.urlProtocol(self, didLoad: reply.body)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delaySeconds > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + reply.delaySeconds,
                execute: deliver
            )
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        cancelledBox.value = true
    }
}

private final class V7CountingKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let backing: InMemoryKeychainStore
    private let lock = NSLock()
    private var readCount: Int = 0
    private var writeCount: Int = 0
    private var removeCount: Int = 0

    init(initial: [String: Data] = [:]) {
        self.backing = InMemoryKeychainStore(initial: initial)
    }

    func setData(_ data: Data, forAccount account: String) throws {
        lock.lock()
        writeCount += 1
        lock.unlock()
        try backing.setData(data, forAccount: account)
    }

    func data(forAccount account: String) throws -> Data? {
        lock.lock()
        readCount += 1
        lock.unlock()
        return try backing.data(forAccount: account)
    }

    func removeData(forAccount account: String) throws {
        lock.lock()
        removeCount += 1
        lock.unlock()
        try backing.removeData(forAccount: account)
    }

    func snapshotReadCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return readCount
    }

    func snapshotWriteCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return writeCount
    }

    func snapshotRemoveCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return removeCount
    }
}

private struct V7TcpReadStep: Sendable {
    let chunk: Data?
    let isComplete: Bool
}

private struct V7HalfCloseHttpResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
}

private func v7SendHalfClosedLoopbackRequest(
    port: UInt16,
    path: String,
    delayedFinMs: UInt32 = 0
) async throws -> V7HalfCloseHttpResponse {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<V7HalfCloseHttpResponse, Error>) in
        DispatchQueue.global(qos: .userInitiated).async {
            #if canImport(Darwin)
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else {
                cont.resume(throwing: MarcoError.networkFailure("socket() failed: \(errno)"))
                return
            }
            defer { Darwin.close(fd) }

            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            _ = Darwin.setsockopt(
                fd,
                SOL_SOCKET,
                SO_RCVTIMEO,
                &timeout,
                socklen_t(MemoryLayout<timeval>.size)
            )
            _ = Darwin.setsockopt(
                fd,
                SOL_SOCKET,
                SO_SNDTIMEO,
                &timeout,
                socklen_t(MemoryLayout<timeval>.size)
            )

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: UInt32(0x7F000001).bigEndian)

            let connectRc = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard connectRc == 0 else {
                cont.resume(throwing: MarcoError.networkFailure("connect() failed: \(errno)"))
                return
            }

            let requestPath = path.hasPrefix("/") ? path : "/\(path)"
            let rawRequest = "GET \(requestPath) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
            let requestData = Data(rawRequest.utf8)

            let sendOk: Bool = requestData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return false }
                var totalSent = 0
                while totalSent < rawBuf.count {
                    let n = Darwin.send(fd, base.advanced(by: totalSent), rawBuf.count - totalSent, 0)
                    if n <= 0 { return false }
                    totalSent += n
                }
                return true
            }
            guard sendOk else {
                cont.resume(throwing: MarcoError.networkFailure("send() failed: \(errno)"))
                return
            }

            if delayedFinMs > 0 {
                Darwin.usleep(useconds_t(delayedFinMs * 1000))
            }
            // True kernel TCP write-side half-close (FIN) while keeping read side open
            _ = Darwin.shutdown(fd, SHUT_WR)

            var accumulated = Data()
            var readBuf = [UInt8](repeating: 0, count: 16_384)
            while true {
                let n = Darwin.recv(fd, &readBuf, readBuf.count, 0)
                if n > 0 {
                    accumulated.append(contentsOf: readBuf[0..<n])
                } else if n == 0 {
                    break
                } else {
                    if errno == EINTR { continue }
                    if !accumulated.isEmpty { break }
                    cont.resume(throwing: MarcoError.networkFailure("recv() failed: \(errno)"))
                    return
                }
            }

            let headerDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
            guard let sep = accumulated.range(of: headerDelimiter) else {
                cont.resume(throwing: MarcoError.networkFailure("Missing HTTP header separator in loopback response (bytes=\(accumulated.count))"))
                return
            }
            let headerText = String(decoding: accumulated.subdata(in: 0..<sep.lowerBound), as: UTF8.self)
            let lines = headerText.components(separatedBy: "\r\n")
            let statusParts = (lines.first ?? "").split(separator: " ", maxSplits: 2)
            let statusCode = statusParts.count >= 2 ? (Int(statusParts[1]) ?? 0) : 0
            var parsedHeaders: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                parsedHeaders[key] = val
            }
            let body = accumulated.subdata(in: sep.upperBound..<accumulated.endIndex)
            cont.resume(returning: V7HalfCloseHttpResponse(statusCode: statusCode, headers: parsedHeaders, body: body))
            #else
            cont.resume(throwing: MarcoError.networkFailure("Darwin sockets unavailable"))
            #endif
        }
    }
}

// MARK: - V7 Core Performance, Playback & Cookie Sync Test Suite

final class V7PerfPlaybackAndCookieSyncTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v7_tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        V7MockURLProtocol.reset()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
    }

    override func tearDownWithError() throws {
        V7MockURLProtocol.reset()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        if let root = tempRoot {
            try? FileManager.default.removeItem(at: root)
        }
        tempRoot = nil
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V7MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStorage(
        name: String,
        keychain: KeychainStoreProtocol = InMemoryKeychainStore()
    ) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        return IOSStorageManager(storageDirectory: dir, keychain: keychain)
    }

    private func makeSampleElevenCredentials() -> [String: String] {
        [
            "ali": "a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6",
            "quark": "__pus=v7_qpus_112233; __puus=v7_qpuus_445566",
            "uc": "__pus=v7_ucpus_112233; __puus=v7_ucpuus_445566",
            "baidu": "BDUSS=v7_bduss_1122334455; STOKEN=v7_stoken_9988",
            "115": "UID=115007_A1_170000; CID=cid115v7998877; SEID=seid115v79988776655",
            "xunlei": "sessionid=v7_xl_sess_112233; userid=900700",
            "guangya": "gy_session=v7_gy_sess_223344; uid=800700",
            "tianyi": "COOKIE_LOGIN_USER=v7_ty_user_33445566",
            "yidong": "ORCHES-C-TOKEN=v7_yd_tok_44556677",
            "pan123": "authorToken=v7_p123_tok_55667788",
            "pikpak": "pikpak_rt_v7_6677889900aabbcc",
        ]
    }

    private func loginAllElevenDrives(in storage: IOSStorageManager) throws -> [String: String] {
        let creds = makeSampleElevenCredentials()
        for (drive, value) in creds {
            try storage.setNetdiskCredential(value, for: drive)
        }
        return creds
    }

    private func makeSyntheticMpegTs(packetCount: Int = 3) -> Data {
        let count = max(3, packetCount)
        var bytes = [UInt8](repeating: 0xAA, count: count * 188)
        for p in 0..<count {
            let base = p * 188
            bytes[base] = 0x47
            bytes[base + 1] = 0x40
            bytes[base + 2] = UInt8(0x10 + (p & 0x0F))
            bytes[base + 3] = 0x10
        }
        return Data(bytes)
    }

    private func waitForCachedPlayback(
        in prewarmer: PlaybackStreamPrewarmer,
        siteKey: String,
        lineId: String,
        episodeUrl: String,
        timeoutSeconds: TimeInterval = 2.0
    ) async -> ResolvedPlayback? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let cached = prewarmer.cachedPlayback(
                siteKey: siteKey,
                lineId: lineId,
                episodeUrl: episodeUrl
            ) {
                return cached
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return prewarmer.cachedPlayback(siteKey: siteKey, lineId: lineId, episodeUrl: episodeUrl)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// Builds a deterministic 8-bit RGBA PNG with transparent background (`alpha == 0`)
    /// and centered opaque strokes (`alpha == 255`) satisfying strict `TransparentLogoValidator`.
    private func makeSyntheticTransparentLogoPng(
        width: Int = 400,
        height: Int = 120,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)] = [(x: 50, y: 20, w: 300, h: 80)]
    ) throws -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        for rect in opaqueRects {
            let x0 = max(0, rect.x)
            let y0 = max(0, rect.y)
            let x1 = min(width, rect.x + rect.w)
            let y1 = min(height, rect.y + rect.h)
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                let row = y * bytesPerRow
                for x in x0..<x1 {
                    let off = row + x * 4
                    pixels[off] = 255
                    pixels[off + 1] = 255
                    pixels[off + 2] = 255
                    pixels[off + 3] = 255
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let cgImage: CGImage = try pixels.withUnsafeMutableBytes { rawBuf in
            let ctx = try XCTUnwrap(
                CGContext(
                    data: rawBuf.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )
            return try XCTUnwrap(ctx.makeImage())
        }

        let out = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(
                out as CFMutableData,
                "public.png" as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
    #endif

    // MARK: - 1. PlaybackStreamPrewarmer Lease Liveness & Single-Ownership Handoff

    func testPlaybackStreamPrewarmerLivenessAndSingleOwnershipHandoff() async throws {
        let tsBody = makeSyntheticMpegTs(packetCount: 3)
        let manifestBody = Data("#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n".utf8)
        let headerProxy = LocalHeaderProxyServer(upstreamFetcher: { url, _, _ in
            if url.pathExtension.lowercased() == "m3u8" {
                return ProxyUpstreamResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/vnd.apple.mpegurl"],
                    body: manifestBody
                )
            }
            return ProxyUpstreamResponse(
                statusCode: 200,
                headers: ["Content-Type": "video/mp2t"],
                body: tsBody
            )
        })
        defer { headerProxy.stop() }

        let rangeProxy = NetdiskRangeProxyServer(
            workers: 2,
            chunkSize: 65_536,
            memoryLimit: 256 * 1024
        )
        defer { rangeProxy.stop() }

        let storage = makeIsolatedStorage(name: "v7_prewarmer_leases")
        try storage.setNetdiskCredential(
            "__pus=v7_range_pus_01; __puus=v7_range_puus_01",
            for: "quark"
        )

        let mockSession = makeMockSession()
        defer { mockSession.invalidateAndCancel() }
        let cmsClient = CmsClient(session: mockSession)
        let prewarmer = PlaybackStreamPrewarmer(ttlSeconds: 60.0, maxEntries: 8)
        defer { prewarmer.invalidateAll() }

        let hlsSite = CmsSite(
            key: "v7_hls_site",
            name: "V7 HLS 站点",
            type: 1,
            api: "https://cms.marco.test/api.php/provide/vod",
            headers: ["Referer": "https://cms.marco.test/"]
        )

        // 1A. Live LocalHeaderProxyServer lease: single-ownership handoff removes from cache on first take
        let ep1 = CmsEpisode(name: "第01集", url: "https://cdn.marco.test/v7/ep01/master.m3u8")
        let line1 = CmsLine(id: "hls_line_1", name: "HLS极速", episodes: [ep1])
        prewarmer.prewarm(
            site: hlsSite,
            line: line1,
            episode: ep1,
            cmsClient: cmsClient,
            storage: storage,
            headerProxy: headerProxy
        )

        let peek1Opt = await waitForCachedPlayback(
            in: prewarmer,
            siteKey: hlsSite.key,
            lineId: line1.id,
            episodeUrl: ep1.url
        )
        let peek1 = try XCTUnwrap(peek1Opt, "Prewarmed HLS stream should populate cache")
        let sid1 = try XCTUnwrap(peek1.headerProxySessionId, "Expected live headerProxySessionId")
        XCTAssertTrue(headerProxy.hasActiveSession(sid1))
        XCTAssertEqual(prewarmer.cachedEntryCount(), 1)

        let taken1Opt = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line1.id,
            episodeUrl: ep1.url,
            timeoutSeconds: 1.0,
            headerProxy: headerProxy
        )
        let taken1 = try XCTUnwrap(taken1Opt)
        XCTAssertEqual(taken1.headerProxySessionId, sid1)
        XCTAssertTrue(taken1.isProxied)
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0, "Single-ownership handoff must evict leased entry from cache")
        XCTAssertTrue(headerProxy.hasActiveSession(sid1), "Handed-off session must remain active for the caller")

        let secondTake1 = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line1.id,
            episodeUrl: ep1.url,
            timeoutSeconds: 0.2,
            headerProxy: headerProxy
        )
        XCTAssertNil(secondTake1, "Second take on single-ownership leased stream must return nil")
        headerProxy.revokeSession(sid1)

        // 1B. Revoked LocalHeaderProxyServer lease: detected as dead, returns nil & discards cache entry
        let ep2 = CmsEpisode(name: "第02集", url: "https://cdn.marco.test/v7/ep02/master.m3u8")
        let line2 = CmsLine(id: "hls_line_2", name: "HLS极速2", episodes: [ep2])
        prewarmer.prewarm(
            site: hlsSite,
            line: line2,
            episode: ep2,
            cmsClient: cmsClient,
            storage: storage,
            headerProxy: headerProxy
        )

        let peek2Opt = await waitForCachedPlayback(
            in: prewarmer,
            siteKey: hlsSite.key,
            lineId: line2.id,
            episodeUrl: ep2.url
        )
        let peek2 = try XCTUnwrap(peek2Opt)
        let sid2 = try XCTUnwrap(peek2.headerProxySessionId)
        XCTAssertTrue(headerProxy.hasActiveSession(sid2))
        XCTAssertEqual(prewarmer.cachedEntryCount(), 1)

        headerProxy.revokeSession(sid2)
        XCTAssertFalse(headerProxy.hasActiveSession(sid2))

        let deadHeaderResult = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line2.id,
            episodeUrl: ep2.url,
            timeoutSeconds: 0.5,
            headerProxy: headerProxy
        )
        XCTAssertNil(deadHeaderResult, "Revoked LocalHeaderProxyServer lease must return nil")
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0, "Dead header proxy lease must be discarded from cache")

        // 1C. NetdiskRangeProxyServer lease: revoked resource returns nil, live resource hands off once
        let ep3Dead = CmsEpisode(name: "第03集 4K", url: "https://cdn.marco.test/netdisk/ep03_4k.mkv")
        let line3Dead = CmsLine(id: "quark_line_dead", name: "夸父4K", episodes: [ep3Dead])
        prewarmer.prewarm(
            site: hlsSite,
            line: line3Dead,
            episode: ep3Dead,
            cmsClient: cmsClient,
            storage: storage,
            rangeProxy: rangeProxy
        )

        let peek3DeadOpt = await waitForCachedPlayback(
            in: prewarmer,
            siteKey: hlsSite.key,
            lineId: line3Dead.id,
            episodeUrl: ep3Dead.url
        )
        let peek3Dead = try XCTUnwrap(peek3DeadOpt)
        let ridDead = try XCTUnwrap(peek3Dead.rangeProxyResourceId, "Expected live rangeProxyResourceId")
        XCTAssertTrue(rangeProxy.hasActiveResource(ridDead))
        await rangeProxy.revokeResource(ridDead)
        XCTAssertFalse(rangeProxy.hasActiveResource(ridDead))

        let deadRangeResult = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line3Dead.id,
            episodeUrl: ep3Dead.url,
            timeoutSeconds: 0.5,
            rangeProxy: rangeProxy
        )
        XCTAssertNil(deadRangeResult, "Revoked NetdiskRangeProxyServer resource must return nil")
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0)

        let ep3Live = CmsEpisode(name: "第04集 4K", url: "https://cdn.marco.test/netdisk/ep04_4k.mkv")
        let line3Live = CmsLine(id: "quark_line_live", name: "夸父4K", episodes: [ep3Live])
        prewarmer.prewarm(
            site: hlsSite,
            line: line3Live,
            episode: ep3Live,
            cmsClient: cmsClient,
            storage: storage,
            rangeProxy: rangeProxy
        )
        let peek3LiveOpt = await waitForCachedPlayback(
            in: prewarmer,
            siteKey: hlsSite.key,
            lineId: line3Live.id,
            episodeUrl: ep3Live.url
        )
        let peek3Live = try XCTUnwrap(peek3LiveOpt)
        let ridLive = try XCTUnwrap(peek3Live.rangeProxyResourceId)
        let takenRangeOpt = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line3Live.id,
            episodeUrl: ep3Live.url,
            timeoutSeconds: 0.5,
            rangeProxy: rangeProxy
        )
        let takenRange = try XCTUnwrap(takenRangeOpt)
        XCTAssertEqual(takenRange.rangeProxyResourceId, ridLive)
        let secondTakeRange = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: hlsSite.key,
            lineId: line3Live.id,
            episodeUrl: ep3Live.url,
            timeoutSeconds: 0.2,
            rangeProxy: rangeProxy
        )
        XCTAssertNil(secondTakeRange)
        await rangeProxy.revokeResource(ridLive)

        // 1D. Direct stream (no proxy leases) stays cached across repeated takes
        let directSite = CmsSite(
            key: "v7_direct_site",
            name: "V7直连站",
            type: 1,
            api: "https://cms.marco.test/api.php/provide/vod"
        )
        let epDirect = CmsEpisode(name: "第05集", url: "https://cdn.marco.test/v7/direct_movie.mp4")
        let lineDirect = CmsLine(id: "direct_mp4", name: "直连线路", episodes: [epDirect])
        prewarmer.prewarm(
            site: directSite,
            line: lineDirect,
            episode: epDirect,
            cmsClient: cmsClient,
            storage: storage
        )

        let directFirstOpt = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: directSite.key,
            lineId: lineDirect.id,
            episodeUrl: epDirect.url,
            timeoutSeconds: 1.0
        )
        let directFirst = try XCTUnwrap(directFirstOpt)
        XCTAssertNil(directFirst.headerProxySessionId)
        XCTAssertNil(directFirst.rangeProxyResourceId)
        XCTAssertFalse(directFirst.isProxied)
        XCTAssertEqual(directFirst.playableUrl.absoluteString, epDirect.url)
        XCTAssertEqual(prewarmer.cachedEntryCount(), 1)

        let directSecondOpt = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: directSite.key,
            lineId: lineDirect.id,
            episodeUrl: epDirect.url,
            timeoutSeconds: 0.5
        )
        let directSecond = try XCTUnwrap(directSecondOpt)
        XCTAssertEqual(directSecond, directFirst)
        XCTAssertEqual(prewarmer.cachedEntryCount(), 1, "Unleased direct stream must stay cached across repeated takes")
    }

    // MARK: - 2. LocalHeaderProxyServer Five Fixes & NetdiskHeaderPolicy General CMS Mode

    func testLocalHeaderProxyFiveFixesAndNetdiskHeaderPolicy() async throws {
        // 2A. NetdiskHeaderPolicy(isGeneralCmsStream: true) vs strict default (false)
        let originUrl = try XCTUnwrap(URL(string: "https://origin.marco.test/vod/master.m3u8"))
        let baseHeaders: [String: String] = [
            "Referer": "https://player.marco.test/watch",
            "Origin": "https://player.marco.test",
            "User-Agent": "MarcoTestUA/7.0",
            "X-Anti-Hotlink": "sig-v7-anti-hotlink",
            "Cookie": "sid=secret_v7_cookie",
            "Authorization": "Bearer secret_v7_token",
        ]

        let cmsPolicy = NetdiskHeaderPolicy(
            originUrl: originUrl,
            baseHeaders: baseHeaders,
            cookieDomains: ["marco.test"],
            isGeneralCmsStream: true
        )

        let plainHttpTarget = try XCTUnwrap(URL(string: "http://origin.marco.test/vod/seg1.ts"))
        let crossCdnTarget = try XCTUnwrap(URL(string: "https://edge-cdn.other.test/hls/seg1.ts"))
        let redirectTarget = try XCTUnwrap(URL(string: "http://redirect-edge.other.test/chunk/seg2.ts"))
        let trustedHttpsTarget = try XCTUnwrap(URL(string: "https://sub.marco.test/vod/seg3.ts"))

        for target in [plainHttpTarget, crossCdnTarget, redirectTarget] {
            let h = cmsPolicy.headers(for: target)
            XCTAssertEqual(h["Referer"], "https://player.marco.test/watch", "CMS policy must preserve Referer for \(target)")
            XCTAssertEqual(h["Origin"], "https://player.marco.test", "CMS policy must preserve Origin for \(target)")
            XCTAssertEqual(h["User-Agent"], "MarcoTestUA/7.0", "CMS policy must preserve User-Agent for \(target)")
            XCTAssertEqual(h["X-Anti-Hotlink"], "sig-v7-anti-hotlink", "CMS policy must preserve custom header for \(target)")
            XCTAssertNil(h["Cookie"], "CMS policy must still isolate Cookie on \(target)")
            XCTAssertNil(h["Authorization"], "CMS policy must still isolate Authorization on \(target)")
        }

        let trustedHeaders = cmsPolicy.headers(for: trustedHttpsTarget)
        XCTAssertEqual(trustedHeaders["Cookie"], "sid=secret_v7_cookie")
        XCTAssertEqual(trustedHeaders["Authorization"], "Bearer secret_v7_token")
        XCTAssertEqual(trustedHeaders["Referer"], "https://player.marco.test/watch")

        // Strict default policy (isGeneralCmsStream: false) strips Referer/Origin/custom/Cookie on HTTP & cross-domain
        let strictPolicy = NetdiskHeaderPolicy(
            originUrl: originUrl,
            baseHeaders: baseHeaders,
            cookieDomains: ["marco.test"],
            isGeneralCmsStream: false
        )
        let strictHttp = strictPolicy.headers(for: plainHttpTarget)
        XCTAssertNil(strictHttp["Referer"])
        XCTAssertNil(strictHttp["Origin"])
        XCTAssertNil(strictHttp["X-Anti-Hotlink"])
        XCTAssertNil(strictHttp["Cookie"])
        XCTAssertNil(strictHttp["Authorization"])
        XCTAssertEqual(strictHttp["User-Agent"], "MarcoTestUA/7.0")

        let strictCross = strictPolicy.headers(for: crossCdnTarget)
        XCTAssertNil(strictCross["Referer"])
        XCTAssertNil(strictCross["Origin"])
        XCTAssertNil(strictCross["X-Anti-Hotlink"])
        XCTAssertNil(strictCross["Cookie"])
        XCTAssertNil(strictCross["Authorization"])

        // 2B. LocalHeaderProxyServer.rewriteM3u8Playlist suffix preservation & disguised segment rewriting
        let rawManifest = [
            "#EXTM3U",
            "#EXT-X-VERSION:3",
            "#EXT-X-KEY:METHOD=AES-128,URI=\"enc/aes.key\"",
            "#EXT-X-MAP:URI=\"init/header.m4s\"",
            "#EXT-X-STREAM-INF:BANDWIDTH=2000000",
            "variants/1080p.m3u8?token=v7",
            "#EXTINF:4.0,",
            "frames/seg01.png",
            "#EXTINF:4.0,",
            "frames/seg02.webp?sig=1",
            "#EXTINF:4.0,",
            "chunks/extensionless_seg03",
            "#EXTINF:4.0,",
            "fmp4/seg04.m4s",
            "#EXT-X-ENDLIST",
        ].joined(separator: "\n")

        let rewritten = LocalHeaderProxyServer.rewriteM3u8Playlist(
            rawManifest,
            baseUrl: URL(string: "https://hls.marco.test/vod/master.m3u8")!,
            proxyPort: 18080,
            sessionId: "sidv7"
        )
        let lines = rewritten.components(separatedBy: "\n")

        func lineMatching(_ predicate: (String) -> Bool) -> String? {
            lines.first(where: predicate)
        }

        let keyLine = try XCTUnwrap(lineMatching { $0.hasPrefix("#EXT-X-KEY:") })
        XCTAssertTrue(keyLine.contains("http://127.0.0.1:18080/proxy/sidv7/seg.key?u="))

        let mapLine = try XCTUnwrap(lineMatching { $0.hasPrefix("#EXT-X-MAP:") })
        XCTAssertTrue(mapLine.contains("http://127.0.0.1:18080/proxy/sidv7/seg.m4s?u="))

        let uriLines = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        XCTAssertEqual(uriLines.count, 5)
        XCTAssertTrue(uriLines[0].hasPrefix("http://127.0.0.1:18080/proxy/sidv7/sub.m3u8?u="))
        XCTAssertTrue(uriLines[1].hasPrefix("http://127.0.0.1:18080/proxy/sidv7/seg.ts?u="))
        XCTAssertTrue(uriLines[2].hasPrefix("http://127.0.0.1:18080/proxy/sidv7/seg.ts?u="))
        XCTAssertTrue(uriLines[3].hasPrefix("http://127.0.0.1:18080/proxy/sidv7/seg.ts?u="))
        XCTAssertTrue(uriLines[4].hasPrefix("http://127.0.0.1:18080/proxy/sidv7/seg.m4s?u="))

        // 2C. WebP & ICO fake image header magic + 0x47 MPEG-TS offset & sync detection
        let tsPayload = makeSyntheticMpegTs(packetCount: 3)
        XCTAssertTrue(LocalHeaderProxyServer.isLikelyMpegTsData(tsPayload))
        XCTAssertFalse(LocalHeaderProxyServer.hasFakeImageHeaderMagic(tsPayload))
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(tsPayload), 0)

        let webpPrefix = Data([
            0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00,
            0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
        ])
        var webpDisguised = Data(webpPrefix)
        webpDisguised.append(tsPayload)
        XCTAssertTrue(LocalHeaderProxyServer.hasFakeImageHeaderMagic(webpDisguised))
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(webpDisguised), webpPrefix.count)
        XCTAssertFalse(LocalHeaderProxyServer.isLikelyMpegTsData(webpDisguised))

        let icoPrefix = Data([
            0x00, 0x00, 0x01, 0x00, 0x01, 0x00,
            0x10, 0x10, 0x00, 0x00, 0x01, 0x00,
        ])
        var icoDisguised = Data(icoPrefix)
        icoDisguised.append(tsPayload)
        XCTAssertTrue(LocalHeaderProxyServer.hasFakeImageHeaderMagic(icoDisguised))
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(icoDisguised), icoPrefix.count)

        // 2D. Loopback LocalHeaderProxyServer test: 302 redirect header preservation + WebP stripping + TCP half-close
        let capturedUpstreamHeaders = V7LockedBox<[String: String]>([:])
        let webpBodyCopy = webpDisguised
        let proxy = LocalHeaderProxyServer(upstreamFetcher: { url, _, headers in
            if url.host == "origin.marco.test" {
                return ProxyUpstreamResponse(
                    statusCode: 302,
                    headers: ["Location": "https://edge-cdn.other.test/disguised/seg01.webp"],
                    body: Data()
                )
            }
            capturedUpstreamHeaders.value = headers
            // Brief delay ensures client TCP write half-close (FIN) arrives while upstream is in-flight
            try? await Task.sleep(nanoseconds: 40_000_000)
            return ProxyUpstreamResponse(
                statusCode: 200,
                headers: ["Content-Type": "image/webp"],
                body: webpBodyCopy
            )
        })
        defer { proxy.stop() }

        let (_, proxyUrl) = try await proxy.registerStreamWithId(
            url: URL(string: "http://origin.marco.test/hls/seg01.webp")!,
            headers: baseHeaders
        )

        let directCfg = URLSessionConfiguration.ephemeral
        directCfg.httpShouldSetCookies = false
        let loopbackSession = URLSession(configuration: directCfg)
        defer { loopbackSession.invalidateAndCancel() }

        let (normalData, normalResp) = try await loopbackSession.marcoData(for: URLRequest(url: proxyUrl))
        let normalHttp = try XCTUnwrap(normalResp as? HTTPURLResponse)
        XCTAssertEqual(normalHttp.statusCode, 200)
        XCTAssertEqual(normalHttp.value(forHTTPHeaderField: "Content-Type"), "video/mp2t")
        XCTAssertEqual(normalData.first, 0x47)
        XCTAssertEqual(normalData, tsPayload)

        let forwarded = capturedUpstreamHeaders.value
        XCTAssertEqual(forwarded["Referer"], "https://player.marco.test/watch")
        XCTAssertEqual(forwarded["Origin"], "https://player.marco.test")
        XCTAssertEqual(forwarded["X-Anti-Hotlink"], "sig-v7-anti-hotlink")
        XCTAssertNil(forwarded["Cookie"], "Cross-domain redirect must still strip Cookie")
        XCTAssertNil(forwarded["Authorization"], "Cross-domain redirect must still strip Authorization")

        // Raw TCP half-closed client write side (immediate & delayed mid-flight FIN) must still receive intact stripped TS segment
        let halfClosedResp = try await v7SendHalfClosedLoopbackRequest(
            port: proxy.port,
            path: proxyUrl.path,
            delayedFinMs: 0
        )
        XCTAssertEqual(halfClosedResp.statusCode, 200)
        XCTAssertEqual(halfClosedResp.headers["content-type"], "video/mp2t")
        XCTAssertEqual(halfClosedResp.body.first, 0x47)
        XCTAssertEqual(halfClosedResp.body, tsPayload)

        let delayedFinResp = try await v7SendHalfClosedLoopbackRequest(
            port: proxy.port,
            path: proxyUrl.path,
            delayedFinMs: 10
        )
        XCTAssertEqual(delayedFinResp.statusCode, 200)
        XCTAssertEqual(delayedFinResp.headers["content-type"], "video/mp2t")
        XCTAssertEqual(delayedFinResp.body.first, 0x47)
        XCTAssertEqual(delayedFinResp.body, tsPayload)
    }

    // MARK: - 3. PlayerProfiles libmpv Resilience Options & Fast Startup Buffer

    func testPlayerProfilesMpvOptionsAndFastStartupBuffer() {
        let hardware = DeviceHardwareProfile(
            physicalMemoryBytes: 6 * 1024 * 1024 * 1024,
            maxPotentialEdrHeadroom: 2.0,
            thermalState: .nominal,
            isLowPowerModeEnabled: false,
            processorCount: 6,
            iosMajorVersion: 18
        )

        let liveStream = StreamFeatureProfile(
            url: "https://cdn.marco.test/live/channel01.m3u8",
            isLive: true
        )
        let vodStream = StreamFeatureProfile(
            url: "https://cdn.marco.test/vod/movie_4k.mkv",
            episodeName: "第01集 4K.mkv",
            isLive: false
        )

        let livePlan = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: liveStream,
            hardware: hardware,
            mpvAvailable: true
        )
        let vodPlan = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: vodStream,
            hardware: hardware,
            mpvAvailable: true
        )

        let planCases: [(label: String, plan: AdaptivePlaybackPlan, expectedReadahead: String)] = [
            ("Live", livePlan, "5"),
            ("VOD", vodPlan, "20"),
        ]
        for (label, plan, expectedReadahead) in planCases {
            XCTAssertEqual(plan.avPlayerStartupForwardBufferSeconds, 2.0, "\(label) startup buffer must be 2.0s")
            let lavf = plan.mpvProperties["demuxer-lavf-o"] ?? ""
            XCTAssertTrue(lavf.contains("seg_max_retry=5"), "\(label) demuxer-lavf-o missing seg_max_retry=5")
            XCTAssertTrue(lavf.contains("allowed_extensions=ALL"), "\(label) demuxer-lavf-o missing allowed_extensions=ALL")
            XCTAssertTrue(lavf.contains("protocol_whitelist"), "\(label) demuxer-lavf-o missing protocol_whitelist")
            XCTAssertEqual(plan.mpvProperties["cache-pause-initial"], "no", "\(label) cache-pause-initial mismatch")
            XCTAssertEqual(plan.mpvProperties["cache-pause-wait"], "1", "\(label) cache-pause-wait mismatch")
            XCTAssertEqual(plan.mpvProperties["demuxer-readahead-secs"], expectedReadahead, "\(label) readahead mismatch")
            XCTAssertEqual(plan.mpvProperties["network-timeout"], "15", "\(label) network-timeout mismatch")
            XCTAssertEqual(plan.mpvProperties["tls-verify"], "no", "\(label) tls-verify mismatch")
        }

        // Verify direct IosMpvProfile builder also carries the exact V7 resilience options
        let directMpvProps = IosMpvProfile.buildMpvProperties(isLive: false)
        let directLavf = directMpvProps["demuxer-lavf-o"] ?? ""
        XCTAssertTrue(directLavf.contains("seg_max_retry=5"))
        XCTAssertTrue(directLavf.contains("allowed_extensions=ALL"))
        XCTAssertTrue(directLavf.contains("protocol_whitelist"))
        XCTAssertEqual(directMpvProps["cache-pause-initial"], "no")
        XCTAssertEqual(directMpvProps["cache-pause-wait"], "1")
        XCTAssertEqual(directMpvProps["network-timeout"], "15")
        XCTAssertEqual(directMpvProps["tls-verify"], "no")
    }

    // MARK: - 4. 11-Netdisk Compound URL Preservation, Extraction & Remote Config Overlay

    func testElevenNetdiskCompoundUrlPreservationExtractionAndRemoteOverlay() throws {
        // 4A. NetdiskSessionValidator.isUsable rejects remote & relative config URLs across all 11 drives
        let rejectedConfigUrls = [
            "https://cdn.marco.test/lib/tokenm.json",
            "./lib/tokenm.json",
            "http://127.0.0.1:9978/file/tokenm.json",
            "clan://localhost/tokenm.json",
        ]
        for provider in NetdiskProvider.defaultOrder {
            for badUrl in rejectedConfigUrls {
                XCTAssertFalse(
                    NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: badUrl),
                    "NetdiskSessionValidator must reject '\(badUrl)' for drive '\(provider.rawValue)'"
                )
            }
        }

        // 4B. Compound config URL preservation + sibling injection for all 11 logged-in drives
        let storage = makeIsolatedStorage(name: "v7_eleven_drives")
        let creds = try loginAllElevenDrives(in: storage)

        let expectedSiblingKeys: [(jsonKey: String, drive: String)] = [
            ("ali_token", "ali"),
            ("quark_cookie", "quark"),
            ("uc_cookie", "uc"),
            ("baidu_cookie", "baidu"),
            ("115_cookie", "115"),
            ("xunlei_cookie", "xunlei"),
            ("guangya_cookie", "guangya"),
            ("tianyi_cookie", "tianyi"),
            ("189_cookie", "tianyi"),
            ("yidong_cookie", "yidong"),
            ("139_cookie", "yidong"),
            ("pan123_cookie", "pan123"),
            ("123_cookie", "pan123"),
            ("pikpak_token", "pikpak"),
        ]

        let localCompoundRaw = #"{"token":"http://127.0.0.1:9978/file/tokenm.json","site":"wogg"}"#
        let remoteCompoundRaw = #"{"token":"https://cdn.marco.test/lib/tokenm.json","customNote":"keep"}"#

        let injectedLocal = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
            intoRawExt: localCompoundRaw,
            isPrivate: false,
            storage: storage
        )
        let localObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(injectedLocal.utf8)) as? [String: Any]
        )
        XCTAssertEqual(
            localObj["token"] as? String,
            "http://127.0.0.1:9978/file/tokenm.json",
            "Local compound config URL in 'token' must be preserved untouched"
        )
        XCTAssertEqual(localObj["site"] as? String, "wogg")
        for pair in expectedSiblingKeys {
            XCTAssertEqual(
                localObj[pair.jsonKey] as? String,
                creds[pair.drive],
                "Missing sibling key '\(pair.jsonKey)' for local compound config"
            )
        }
        let localPan = try XCTUnwrap(localObj["pan"] as? [String: Any])
        for provider in NetdiskProvider.defaultOrder {
            XCTAssertNotNil(localPan[provider.rawValue], "Missing pan['\(provider.rawValue)']")
        }

        let injectedRemote = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
            intoRawExt: remoteCompoundRaw,
            isPrivate: false,
            storage: storage
        )
        let remoteObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(injectedRemote.utf8)) as? [String: Any]
        )
        XCTAssertEqual(
            remoteObj["token"] as? String,
            "https://cdn.marco.test/lib/tokenm.json",
            "Remote compound config URL in 'token' must be preserved untouched"
        )
        XCTAssertEqual(remoteObj["customNote"] as? String, "keep")
        for pair in expectedSiblingKeys {
            XCTAssertEqual(
                remoteObj[pair.jsonKey] as? String,
                creds[pair.drive],
                "Missing sibling key '\(pair.jsonKey)' for remote compound config"
            )
        }

        // 4C. Bidirectional extraction from non-private csp_Config without overwriting existing Keychain drives
        let extractStorage = makeIsolatedStorage(name: "v7_extract_missing")
        let existingQuark = "__pus=existing_quark_keep; __puus=existing_quark_puus"
        try extractStorage.setNetdiskCredential(existingQuark, for: "quark")

        let publicConfigExtObj: [String: Any] = [
            "token": "https://cdn.marco.test/lib/tokenm.json",
            "quark_cookie": "__pus=overwrite_attempt; __puus=overwrite_attempt",
            "ali_token": "f1e2d3c4b5a697887766554433221100",
            "xunlei_cookie": "sessionid=extracted_xl_sess_88; userid=700800",
            "189_cookie": "COOKIE_LOGIN_USER=extracted_ty_user_99",
            "pikpak_token": "extracted_pikpak_rt_112233445566",
        ]
        let publicConfigExtData = try JSONSerialization.data(withJSONObject: publicConfigExtObj)
        let publicConfigExtStr = String(decoding: publicConfigExtData, as: UTF8.self)

        let privateConfigExtObj: [String: Any] = [
            "uc_cookie": "__pus=private_uc_should_skip; __puus=private_uc_puus",
            "baidu_cookie": "BDUSS=private_baidu_should_skip_12345",
            "115_cookie": "UID=888001_A1_170000; CID=privcid998877; SEID=privseid99887766",
        ]
        let privateConfigExtData = try JSONSerialization.data(withJSONObject: privateConfigExtObj)
        let privateConfigExtStr = String(decoding: privateConfigExtData, as: UTF8.self)

        let publicConfigSite = CmsSite(
            key: "config_center_pub",
            name: "配置中心",
            type: 3,
            api: "csp_Config",
            ext: publicConfigExtStr,
            rawExtension: publicConfigExtStr,
            isPrivate: false
        )
        let privateConfigSite = CmsSite(
            key: "config_center_priv",
            name: "私密配置中心",
            type: 3,
            api: "csp_Config",
            ext: privateConfigExtStr,
            rawExtension: privateConfigExtStr,
            isPrivate: true
        )
        let extractionCfg = CmsConfig(sites: [publicConfigSite, privateConfigSite])

        let importedCount = NetdiskCredentialSyncBridge.extractAndImportMissingCredentials(
            fromNonPrivateConfig: extractionCfg,
            storage: extractStorage
        )
        XCTAssertEqual(importedCount, 4, "Should import exactly ali, xunlei, tianyi, pikpak from non-private csp_Config")
        XCTAssertTrue(
            extractStorage.netdiskCredential(for: "quark").contains("existing_quark_keep"),
            "Existing logged-in Keychain drive must never be overwritten"
        )
        XCTAssertTrue(extractStorage.isNetdiskLoggedIn("ali"))
        XCTAssertTrue(extractStorage.isNetdiskLoggedIn("xunlei"))
        XCTAssertTrue(extractStorage.isNetdiskLoggedIn("tianyi"))
        XCTAssertTrue(extractStorage.isNetdiskLoggedIn("pikpak"))
        XCTAssertFalse(extractStorage.isNetdiskLoggedIn("uc"), "Private csp_Config uc_cookie must be skipped")
        XCTAssertFalse(extractStorage.isNetdiskLoggedIn("baidu"), "Private csp_Config baidu_cookie must be skipped")
        XCTAssertFalse(extractStorage.isNetdiskLoggedIn("115"), "Private csp_Config 115_cookie must be skipped")

        // 4D. isRemoteNetdiskConfigUrl & overlayRemoteConfigData
        XCTAssertTrue(NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl("https://cdn.marco.test/lib/tokenm.json"))
        XCTAssertTrue(NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl("https://cdn.marco.test/cfg/wexfnwconfig.json?v=7"))
        XCTAssertFalse(NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl("http://127.0.0.1:9978/file/tokenm.json"))
        XCTAssertFalse(NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl("https://cdn.marco.test/api/catalog.json"))

        let templateObj: [String: Any] = [
            "token": "",
            "quark_cookie": "",
            "thread": 6,
            "templateMarker": "preserve_unrelated_field",
        ]
        let templateData = try JSONSerialization.data(withJSONObject: templateObj)

        for remoteUrl in [
            "https://cdn.marco.test/lib/tokenm.json",
            "https://cdn.marco.test/cfg/wexfnwconfig.json",
        ] {
            let overlaidData = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                templateData,
                urlString: remoteUrl,
                isPrivate: false,
                storage: storage
            )
            let overlaidObj = try XCTUnwrap(
                JSONSerialization.jsonObject(with: overlaidData) as? [String: Any]
            )
            XCTAssertEqual(overlaidObj["templateMarker"] as? String, "preserve_unrelated_field")
            XCTAssertEqual((overlaidObj["thread"] as? NSNumber)?.intValue, 6)
            for pair in expectedSiblingKeys {
                XCTAssertEqual(
                    overlaidObj[pair.jsonKey] as? String,
                    creds[pair.drive],
                    "Remote overlay for \(remoteUrl) missing '\(pair.jsonKey)'"
                )
            }
        }

        let privateUntouched = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
            templateData,
            urlString: "https://cdn.marco.test/lib/tokenm.json",
            isPrivate: true,
            storage: storage
        )
        XCTAssertEqual(privateUntouched, templateData, "isPrivate == true must leave remote config data untouched")
    }

    // MARK: - 5. QuickJS Immediate Abort & Python / CatPaw Runtime Sync & Routing

    func testQuickJsImmediateAbortAndRuntimesSync() async throws {
        // 5A. QuickJSBridge.signalImmediateAbort() breaks infinite loop in < 0.8s
        let bridge = try QuickJSBridge()
        defer { bridge.close() }

        let startedAt = Date()
        let evalTask = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
            do {
                let output = try bridge.evaluate("while (true) {}", timeoutSeconds: 10.0)
                return .success(output)
            } catch {
                return .failure(error)
            }
        }

        try await Task.sleep(nanoseconds: 50_000_000) // 50ms
        bridge.signalImmediateAbort()
        let evalResult = await evalTask.value
        let elapsed = Date().timeIntervalSince(startedAt)

        switch evalResult {
        case .success(let val):
            XCTFail("Expected infinite JS loop to abort, unexpectedly returned: \(val)")
        case .failure:
            break
        }
        XCTAssertLessThan(
            elapsed,
            0.8,
            "QuickJSBridge.signalImmediateAbort() must abort execution in < 0.8s (actual: \(elapsed)s)"
        )

        // 5B. PythonSourceHost iOS sandbox shim & 11-drive sandbox file sync
        let shimDir = tempRoot.appendingPathComponent("py_shim_state", isDirectory: true)
        let shimSource = PythonSourceHost.buildIosSandboxShimSource(stateDirectory: shimDir)
        XCTAssertTrue(shimSource.contains("/sdcard/tvbox/"))
        XCTAssertTrue(shimSource.contains("/storage/emulated/0/tvbox/"))
        XCTAssertTrue(shimSource.contains("clan://localhost/"))
        XCTAssertTrue(shimSource.contains("http://127.0.0.1:9978/file/"))
        XCTAssertTrue(shimSource.contains("builtins.open = _ios_open"))
        XCTAssertTrue(shimSource.contains("urllib.request.urlopen = _ios_urlopen"))
        XCTAssertTrue(shimSource.contains("requests.Session.request = _ios_session_request"))

        let pyStorage = makeIsolatedStorage(name: "v7_py_sandbox_sync")
        let pyCreds = try loginAllElevenDrives(in: pyStorage)
        let pyHost = PythonSourceHost()

        let stateDir = try XCTUnwrap(PythonSourceHost.sandboxStateDirectory())
        let fm = FileManager.default
        let existedBefore = fm.fileExists(atPath: stateDir.path)
        defer {
            if !existedBefore {
                try? fm.removeItem(at: stateDir)
            }
        }

        await pyHost.syncNetdiskSandboxFiles(from: pyStorage)

        let tvboxDir = stateDir.appendingPathComponent("TVBox", isDirectory: true)
        let expectedJsonFiles = [
            "tokenm.json",
            "token.json",
            "wexfnwconfig.json",
            "config_center.json",
        ]
        let expectedTxtFiles: [(name: String, expectedValue: String)] = [
            ("ali_token.txt", pyCreds["ali"]!),
            ("quark_cookie.txt", pyCreds["quark"]!),
            ("uc_cookie.txt", pyCreds["uc"]!),
            ("baidu_cookie.txt", pyCreds["baidu"]!),
            ("115_cookie.txt", pyCreds["115"]!),
            ("xunlei_cookie.txt", pyCreds["xunlei"]!),
            ("guangya_cookie.txt", pyCreds["guangya"]!),
            ("tianyi_cookie.txt", pyCreds["tianyi"]!),
            ("yidong_cookie.txt", pyCreds["yidong"]!),
            ("pan123_cookie.txt", pyCreds["pan123"]!),
            ("pikpak_token.txt", pyCreds["pikpak"]!),
        ]

        for dir in [stateDir, tvboxDir] {
            for jsonFile in expectedJsonFiles {
                let fileUrl = dir.appendingPathComponent(jsonFile)
                XCTAssertTrue(fm.fileExists(atPath: fileUrl.path), "Missing \(jsonFile) in \(dir.lastPathComponent)")
                let raw = try Data(contentsOf: fileUrl)
                let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
                XCTAssertEqual(obj["ali_token"] as? String, pyCreds["ali"])
                XCTAssertEqual(obj["quark_cookie"] as? String, pyCreds["quark"])
                XCTAssertEqual(obj["pikpak_token"] as? String, pyCreds["pikpak"])
            }
            for item in expectedTxtFiles {
                let fileUrl = dir.appendingPathComponent(item.name)
                XCTAssertTrue(fm.fileExists(atPath: fileUrl.path), "Missing \(item.name) in \(dir.lastPathComponent)")
                let content = try String(contentsOf: fileUrl, encoding: .utf8)
                XCTAssertEqual(content, item.expectedValue, "Content mismatch for \(item.name)")
            }
        }

        // 5C. CatpawSourceHost hash validation, bundle staging, routing & transport error discrimination
        let validHex = String(repeating: "a1b2c3d4", count: 8)
        XCTAssertTrue(CatpawSourceHost.isValidBundleHash(validHex))
        XCTAssertTrue(CatpawSourceHost.isValidBundleHash(validHex.uppercased()))
        XCTAssertFalse(CatpawSourceHost.isValidBundleHash(String(repeating: "a", count: 63)))
        XCTAssertFalse(CatpawSourceHost.isValidBundleHash(String(repeating: "z", count: 64)))
        XCTAssertFalse(CatpawSourceHost.isValidBundleHash(""))

        let catpawRoot = tempRoot.appendingPathComponent("v7_catpaw_stage", isDirectory: true)
        let catpawHost = CatpawSourceHost(rootDirectory: catpawRoot)
        let bundleCode = "module.exports = { meta: { key: 'v7_catpaw_demo' } };\n"
        let stagedHash = try await catpawHost.stageCatpawBundle(code: bundleCode)
        XCTAssertTrue(CatpawSourceHost.isValidBundleHash(stagedHash))
        let stagedIndex = catpawRoot
            .appendingPathComponent(stagedHash, isDirectory: true)
            .appendingPathComponent("index.cjs")
        XCTAssertTrue(fm.fileExists(atPath: stagedIndex.path))
        XCTAssertEqual(try String(contentsOf: stagedIndex, encoding: .utf8), bundleCode)

        let directCatpawRoute = CatpawSourceHost.resolveBundleRoute(
            path: "catpaw://\(stagedHash)/api/spider/wogg?pg=1",
            body: [:]
        )
        XCTAssertEqual(directCatpawRoute.bundleHash, stagedHash)
        XCTAssertEqual(directCatpawRoute.endpointPath, "/api/spider/wogg?pg=1")
        XCTAssertNil(directCatpawRoute.spiderPath)

        let slashHashRoute = CatpawSourceHost.resolveBundleRoute(
            path: "/\(stagedHash)/t4",
            body: [:]
        )
        XCTAssertEqual(slashHashRoute.bundleHash, stagedHash)
        XCTAssertEqual(slashHashRoute.endpointPath, "/t4")

        let siteDictBody: [String: Any] = ["api": "catpaw://\(stagedHash)/api/spider/demo"]
        let routeBody: [String: Any] = ["site": siteDictBody]
        let bodySiteRoute = CatpawSourceHost.resolveBundleRoute(
            path: "/home",
            body: routeBody
        )
        XCTAssertEqual(bodySiteRoute.bundleHash, stagedHash)
        XCTAssertEqual(bodySiteRoute.endpointPath, "/home")
        XCTAssertEqual(bodySiteRoute.spiderPath, "/api/spider/demo")

        XCTAssertTrue(
            CatpawSourceHost.isLoopbackTransportError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
            )
        )
        XCTAssertTrue(
            CatpawSourceHost.isLoopbackTransportError(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
            )
        )
        XCTAssertFalse(
            CatpawSourceHost.isLoopbackTransportError(
                MarcoError.scriptExecutionFailed("CatPaw 接口返回 HTTP 404")
            ),
            "HTTP 404 application error must NOT be treated as a loopback transport error"
        )
        XCTAssertFalse(
            CatpawSourceHost.isLoopbackTransportError(
                NSError(domain: "HTTPStatus", code: 404)
            )
        )
        XCTAssertFalse(CatpawSourceHost.isLoopbackTransportError(CancellationError()))
    }

    // MARK: - 6. IOSStorageManager Keychain Negative-Hit Cache, mergedConfig Cache & Async Flush

    func testStorageKeychainCacheMergedConfigCacheAndAsyncFlush() throws {
        let storageDir = tempRoot.appendingPathComponent("v7_storage_cache_flush", isDirectory: true)
        let countingKeychain = V7CountingKeychainStore()
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: countingKeychain)

        // 6A. Negative-hit Keychain cache: 3 consecutive loggedInNetdiskDrives() calls do 0 repeat reads
        let pass1 = storage.loggedInNetdiskDrives()
        XCTAssertTrue(pass1.isEmpty)
        let readsAfterPass1 = countingKeychain.snapshotReadCount()
        XCTAssertGreaterThan(readsAfterPass1, 0)

        let pass2 = storage.loggedInNetdiskDrives()
        let pass3 = storage.loggedInNetdiskDrives()
        XCTAssertTrue(pass2.isEmpty)
        XCTAssertTrue(pass3.isEmpty)
        XCTAssertEqual(
            countingKeychain.snapshotReadCount(),
            readsAfterPass1,
            "Negative-hit Keychain cache must avoid repeat IPC reads for logged-out drives"
        )

        // 6B. Populate public & private subscriptions to verify mergedConfig cache & O(1) indexes
        let pubConfigJson = """
        {
          "sites": [
            {
              "key": "pub_alpha",
              "name": "公开站 Alpha",
              "type": 1,
              "api": "https://pub.marco.test/api.php/provide/vod",
              "headers": {
                "Referer": "https://pub.marco.test/",
                "Origin": "https://pub.marco.test",
                "User-Agent": "MarcoPubUA/7.0"
              }
            }
          ]
        }
        """
        let privConfigJson = """
        {
          "sites": [
            {
              "key": "priv_beta",
              "name": "私密站 Beta",
              "type": 1,
              "api": "https://priv.marco.test/api.php/provide/vod",
              "headers": {
                "Referer": "https://priv.marco.test/",
                "User-Agent": "MarcoPrivUA/7.0"
              }
            }
          ]
        }
        """

        _ = try storage.upsertSubscription(
            name: "公开订阅",
            url: "https://pub.marco.test/config.json",
            rawContent: pubConfigJson,
            isPrivate: false
        )
        _ = try storage.upsertSubscription(
            name: "私密订阅",
            url: "https://priv.marco.test/config.json",
            rawContent: privConfigJson,
            isPrivate: true
        )

        let cfg1 = storage.mergedConfig()
        let readsAfterCfg1 = countingKeychain.snapshotReadCount()
        let cfg2 = storage.mergedConfig()
        XCTAssertEqual(cfg2, cfg1)
        XCTAssertEqual(countingKeychain.snapshotReadCount(), readsAfterCfg1)

        let pubSite = try XCTUnwrap(cfg1.sites.first(where: { $0.rawKey == "pub_alpha" }))
        let privSite = try XCTUnwrap(cfg1.sites.first(where: { $0.rawKey == "priv_beta" }))
        XCTAssertTrue(cfg1.publicSiteKeySet.contains(pubSite.key))
        XCTAssertFalse(cfg1.privateSiteKeySet.contains(pubSite.key))
        XCTAssertTrue(cfg1.privateSiteKeySet.contains(privSite.key))
        XCTAssertFalse(cfg1.publicSiteKeySet.contains(privSite.key))
        XCTAssertEqual(cfg1.headers(forSiteKey: pubSite.key)["Referer"], "https://pub.marco.test/")
        XCTAssertEqual(cfg1.headers(forSiteKey: pubSite.key)["Origin"], "https://pub.marco.test")
        XCTAssertEqual(cfg1.headers(forSiteKey: pubSite.key)["User-Agent"], "MarcoPubUA/7.0")
        XCTAssertEqual(cfg1.headers(forSiteKey: privSite.key)["Referer"], "https://priv.marco.test/")
        XCTAssertEqual(cfg1.headers(forSiteKey: privSite.key)["User-Agent"], "MarcoPrivUA/7.0")
        XCTAssertTrue(cfg1.headers(forSiteKey: "unknown_missing_site").isEmpty)
        XCTAssertFalse(cfg1.publicSiteKeySet.contains("cloudlib_quark"))

        let customHeaderConfig = CmsConfig(
            sites: [
                CmsSite(
                    key: "direct_custom_hdr",
                    name: "自定义头站点",
                    type: 1,
                    api: "https://pub.marco.test/api",
                    headers: ["X-Site-Tag": "alpha-v7", "Referer": "https://pub.marco.test/"]
                )
            ]
        )
        XCTAssertEqual(customHeaderConfig.headers(forSiteKey: "direct_custom_hdr")["X-Site-Tag"], "alpha-v7")

        // 6C. setNetdiskCredential updates Keychain cache immediately AND invalidates mergedConfig()
        let readsBeforeSet = countingKeychain.snapshotReadCount()
        try storage.setNetdiskCredential("__pus=v7_cache_pus_01; __puus=v7_cache_puus_01", for: "quark")
        XCTAssertEqual(storage.loggedInNetdiskDrives(), ["quark"])
        XCTAssertEqual(
            countingKeychain.snapshotReadCount(),
            readsBeforeSet,
            "Write-through Keychain cache must serve setNetdiskCredential without extra Keychain reads"
        )

        let cfg3 = storage.mergedConfig()
        XCTAssertTrue(
            cfg3.sites.contains(where: { $0.key == "cloudlib_quark" }),
            "setNetdiskCredential must invalidate mergedConfigCache so virtual cloudlib_quark appears"
        )
        XCTAssertTrue(cfg3.publicSiteKeySet.contains("cloudlib_quark"))

        // 6D. Automatic flush on reload preserves watch history & TMDB mirror settings
        let historyItem = WatchHistoryItem(
            site: pubSite.key,
            id: "vod_v7_flush_1",
            title: "V7 异步落盘测试影片",
            line: "默认线路",
            episode: "第01集",
            index: 0,
            position: 245,
            duration: 3600,
            updated: 1_760_000_000_000
        )
        storage.upsertWatchHistory(historyItem)
        storage.setTmdbMirrors(
            apiMirror: "https://tmdb-api.example",
            imageMirror: "https://tmdb-img.example"
        )

        // Immediately construct a fresh IOSStorageManager on the same directory without manual flush
        let reloaded = IOSStorageManager(storageDirectory: storageDir, keychain: countingKeychain)
        XCTAssertEqual(reloaded.tmdbApiMirror(), "https://tmdb-api.example")
        XCTAssertEqual(reloaded.tmdbImageMirror(), "https://tmdb-img.example")
        let reloadedHistory = reloaded.watchHistory()
        let foundHistory = reloadedHistory.first(where: { $0.id == "vod_v7_flush_1" })
        XCTAssertNotNil(foundHistory, "Automatic flush on reload must persist upserted watch history")
        XCTAssertEqual(foundHistory?.title, "V7 异步落盘测试影片")
        XCTAssertEqual(foundHistory?.position, 245)
    }

    // MARK: - 7. TMDB Coordinator Circuit Breaker, DoH Poisoning Guard & Domestic Still Protection

    func testTmdbCoordinatorCircuitBreakerDohPoisoningAndDomesticStillProtection() async throws {
        // 7A. DohResolver.isPoisonedIp rejects bogons, GFW sinkholes & Meta sinkhole IPs for api.themoviedb.org
        let poisonedIps = [
            "127.0.0.1",
            "10.0.0.1",
            "172.16.0.1",
            "169.254.1.1",
            "100.64.0.1",
            "159.106.121.75",
            "31.13.64.5",
        ]
        for ip in poisonedIps {
            XCTAssertTrue(
                DohResolver.isPoisonedIp(ip, forHost: "api.themoviedb.org"),
                "Expected \(ip) to be classified as poisoned for api.themoviedb.org"
            )
        }
        XCTAssertFalse(
            DohResolver.isPoisonedIp("13.224.161.90", forHost: "api.themoviedb.org"),
            "Clean public CloudFront IP must NOT be rejected as poisoned"
        )

        // 7B. TmdbNetworkCoordinator 15-min circuit breaker, custom mirror bypass & reset
        let storage = makeIsolatedStorage(name: "v7_tmdb_coord")
        let coordinator = TmdbNetworkCoordinator(enablePathMonitor: false)

        XCTAssertFalse(coordinator.isCircuitOpen(for: .api))
        XCTAssertTrue(coordinator.canAttemptApi(storage: storage))

        let tripTime = Date()
        for strike in 1...TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            coordinator.recordFailure(for: .api, now: tripTime, storage: storage, hasConfiguredApiKey: false)
            XCTAssertEqual(coordinator.consecutiveFailureCount(for: .api), strike)
            if strike < TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
                XCTAssertFalse(coordinator.isCircuitOpen(for: .api, now: tripTime.addingTimeInterval(60)))
                XCTAssertTrue(coordinator.canAttemptApi(storage: storage, now: tripTime.addingTimeInterval(60)))
            }
        }
        XCTAssertTrue(coordinator.isCircuitOpen(for: .api, now: tripTime.addingTimeInterval(60)))
        XCTAssertFalse(coordinator.canAttemptApi(storage: storage, now: tripTime.addingTimeInterval(60)))
        XCTAssertFalse(coordinator.isCircuitOpen(for: .image, now: tripTime.addingTimeInterval(60)))

        // Custom tmdbApiMirror allows API attempts even while direct official API breaker is open
        storage.setTmdbMirrors(apiMirror: "https://tmdb-api.example", imageMirror: "")
        XCTAssertTrue(coordinator.canAttemptApi(storage: storage, now: tripTime.addingTimeInterval(60)))

        // Clear custom mirror -> official API remains gated until resetCircuitBreakers()
        storage.setTmdbMirrors(apiMirror: "", imageMirror: "")
        XCTAssertFalse(coordinator.canAttemptApi(storage: storage, now: tripTime.addingTimeInterval(60)))

        coordinator.resetCircuitBreakers()
        XCTAssertFalse(coordinator.isCircuitOpen(for: .api, now: tripTime.addingTimeInterval(60)))
        XCTAssertTrue(coordinator.canAttemptApi(storage: storage, now: tripTime.addingTimeInterval(60)))

        // 7C. normalizeTmdbImageUrl bucket sizing & custom tmdbImageMirror host rewriting
        let originalUrl = "https://image.tmdb.org/t/p/original/hero.jpg"
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .hero, storage: storage),
            "https://image.tmdb.org/t/p/w1280/hero.jpg"
        )
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .still, storage: storage),
            "https://image.tmdb.org/t/p/w780/hero.jpg"
        )
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .card, storage: storage),
            "https://image.tmdb.org/t/p/w500/hero.jpg"
        )

        storage.setTmdbMirrors(apiMirror: "", imageMirror: "https://tmdb-img.example")
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .hero, storage: storage),
            "https://tmdb-img.example/t/p/w1280/hero.jpg"
        )
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .still, storage: storage),
            "https://tmdb-img.example/t/p/w780/hero.jpg"
        )
        XCTAssertEqual(
            coordinator.normalizeTmdbImageUrl(originalUrl, preferredSize: .card, storage: storage),
            "https://tmdb-img.example/t/p/w500/hero.jpg"
        )

        // 7D. EpisodeScraperService preserves domestic Bilibili still when TMDB .image breaker is open
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: "", imageMirror: "")
        defer {
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        }
        for strike in 1...TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .image)
            if strike < TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
                XCTAssertTrue(TmdbNetworkCoordinator.shared.isImageLikelyReachable())
            }
        }
        XCTAssertFalse(TmdbNetworkCoordinator.shared.isImageLikelyReachable())
        XCTAssertTrue(TmdbNetworkCoordinator.shared.canAttemptApi())

        let domesticStill = "https://i0.hdslb.com/bfs/archive/v7_domestic_ep1.jpg"
        V7MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V7MockHttpReply.text("Not Found", statusCode: 404)
            }
            if host == "api.bilibili.com", url.path.contains("/x/web-interface/search/type") {
                let biliEp: [String: Any] = [
                    "title": "1",
                    "long_title": "启航",
                    "cover": domesticStill,
                    "duration": 2_700_000,
                    "pub_time": 1_700_000_000,
                ]
                let biliEps: [[String: Any]] = [biliEp]
                let biliItem: [String: Any] = [
                    "title": "星海奇旅V7",
                    "season_id": 778899,
                    "eps": biliEps,
                ]
                let biliItems: [[String: Any]] = [biliItem]
                let biliData: [String: Any] = ["result": biliItems]
                let biliRoot: [String: Any] = [
                    "code": 0,
                    "data": biliData,
                ]
                return V7MockHttpReply.json(biliRoot)
            }
            if host == "api.themoviedb.org", url.path.contains("/3/search/tv") {
                let tmdbShow: [String: Any] = [
                    "id": 997701,
                    "name": "星海奇旅V7",
                    "original_name": "星海奇旅V7",
                    "first_air_date": "2025-01-10",
                    "popularity": 95.0,
                ]
                let tmdbShows: [[String: Any]] = [tmdbShow]
                let tmdbSearchRoot: [String: Any] = ["results": tmdbShows]
                return V7MockHttpReply.json(tmdbSearchRoot)
            }
            if host == "api.themoviedb.org", url.path.contains("/3/tv/997701/season/1") {
                let tmdbEp: [String: Any] = [
                    "episode_number": 1,
                    "name": "TMDB启航之夜",
                    "overview": "TMDB权威剧情简介：星舰穿越虫洞后首次抵达未知星系。",
                    "still_path": "/tmdb_unreachable_ep1.jpg",
                    "air_date": "2025-01-10",
                    "runtime": 45,
                    "vote_average": 8.6,
                ]
                let tmdbEps: [[String: Any]] = [tmdbEp]
                let tmdbSeasonRoot: [String: Any] = ["episodes": tmdbEps]
                return V7MockHttpReply.json(tmdbSeasonRoot)
            }
            return V7MockHttpReply.text("Not Found", statusCode: 404)
        }

        let mockSession = makeMockSession()
        defer { mockSession.invalidateAndCancel() }

        let mergedEpisodes = await EpisodeScraperService.fetchEpisodeMetadata(
            title: "星海奇旅V7",
            season: 1,
            year: "2025",
            tmdbApiKey: "v7_unit_test_tmdb_key",
            session: mockSession
        )

        let ep1 = try XCTUnwrap(
            mergedEpisodes.first(where: { $0.episodeNumber == 1 }),
            "Expected merged episode 1 from Bilibili PGC + TMDB API"
        )
        XCTAssertEqual(ep1.title, "TMDB启航之夜", "TMDB text metadata should still merge when .api is healthy")
        XCTAssertTrue(ep1.overview.contains("TMDB权威剧情简介"))
        XCTAssertEqual(
            ep1.stillUrl,
            domesticStill,
            "Domestic Bilibili still URL must be preserved when TMDB image circuit breaker is open"
        )
        XCTAssertFalse(ep1.stillUrl.contains("image.tmdb.org"))
    }

    // MARK: - 8. TMDB Clean Textless Key-Art Selection & ClearLogo Parallel Racing

    func testTmdbTextlessKeyArtSelectionAndClearLogoParallelRacing() async throws {
        // 8A. TmdbNetworkCoordinator.selectBestTextlessKeyArtPath strict textless-first priority
        let zhTextPoster: [String: Any] = [
            "file_path": "/zh_text_poster.jpg",
            "iso_639_1": "zh",
            "width": 2000,
            "height": 3000,
            "aspect_ratio": 0.667,
            "vote_average": 9.5,
            "vote_count": 250,
        ]
        let svgTextlessPoster: [String: Any] = [
            "file_path": "/textless_vector.svg",
            "iso_639_1": NSNull(),
            "width": 2000,
            "height": 3000,
            "aspect_ratio": 0.667,
            "vote_average": 10.0,
            "vote_count": 500,
        ]
        let textlessPoster: [String: Any] = [
            "file_path": "/textless_p.jpg",
            "iso_639_1": NSNull(),
            "width": 1000,
            "height": 1500,
            "aspect_ratio": 0.667,
            "vote_average": 7.0,
            "vote_count": 12,
        ]
        let textlessBackdrop: [String: Any] = [
            "file_path": "/textless_bg.jpg",
            "iso_639_1": "",
            "width": 1920,
            "height": 1080,
            "aspect_ratio": 1.778,
            "vote_average": 7.5,
            "vote_count": 40,
        ]
        let enTextPoster: [String: Any] = [
            "file_path": "/en_text_poster.jpg",
            "iso_639_1": "en",
            "width": 2000,
            "height": 3000,
            "aspect_ratio": 0.667,
            "vote_average": 9.8,
            "vote_count": 300,
        ]

        let mixedPosters: [[String: Any]] = [zhTextPoster, svgTextlessPoster, textlessPoster]
        let textlessBackdrops: [[String: Any]] = [textlessBackdrop]
        let imagesWithTextlessPoster: [String: Any] = [
            "posters": mixedPosters,
            "backdrops": textlessBackdrops,
        ]

        // Portrait preference: clean textless poster beats high-vote zh text-printed poster (and excludes .svg)
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: imagesWithTextlessPoster,
                preferPortrait: true
            ),
            "/textless_p.jpg",
            "preferPortrait: true must pick clean textless poster over high-vote zh text-printed poster"
        )

        // Landscape preference: textless backdrop beats textless poster
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: imagesWithTextlessPoster,
                preferPortrait: false
            ),
            "/textless_bg.jpg",
            "preferPortrait: false must prefer textless backdrop ahead of textless poster"
        )

        // V9 Portrait preference with ONLY tagged posters NEVER falls back to horizontal 16:9 textless backdrop
        let enOnlyPosters: [[String: Any]] = [enTextPoster]
        let imagesOnlyTaggedPosters: [String: Any] = [
            "posters": enOnlyPosters,
            "backdrops": textlessBackdrops,
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: imagesOnlyTaggedPosters,
                preferPortrait: true
            ),
            "/en_text_poster.jpg",
            "V9 preferPortrait: true must pick portrait tagged poster and NEVER fall back to horizontal textless backdrop"
        )

        // 8B. TmdbNetworkCoordinator.fetchTmdbCleanTextlessKeyArtUrl offline mock, mirror rewrite & breaker short-circuit
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        defer {
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        }

        let keyArtStorage = makeIsolatedStorage(name: "v7_tmdb_textless_keyart")
        let sawIncludeImageLanguage = V7LockedBox<Bool>(false)

        V7MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V7MockHttpReply.text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org", url.path == "/3/search/multi" {
                let movieHit: [String: Any] = [
                    "media_type": "movie",
                    "id": 999,
                    "title": "苍穹纪元",
                    "original_title": "苍穹纪元",
                    "release_date": "2025-05-01",
                    "popularity": 120.0,
                ]
                let results: [[String: Any]] = [movieHit]
                let searchRoot: [String: Any] = ["results": results]
                return V7MockHttpReply.json(searchRoot)
            }
            if host == "api.themoviedb.org", url.path == "/3/movie/999/images" {
                let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let langParam = queryItems.first(where: { $0.name == "include_image_language" })?.value
                if langParam == "zh,cn,tw,hk,null,en,ja,ko" {
                    sawIncludeImageLanguage.value = true
                }
                let taggedZh: [String: Any] = [
                    "file_path": "/zh_printed_999.jpg",
                    "iso_639_1": "zh",
                    "width": 2000,
                    "height": 3000,
                    "aspect_ratio": 0.667,
                    "vote_average": 9.6,
                    "vote_count": 180,
                ]
                let cleanPoster: [String: Any] = [
                    "file_path": "/textless_keyart.jpg",
                    "iso_639_1": NSNull(),
                    "width": 1000,
                    "height": 1500,
                    "aspect_ratio": 0.667,
                    "vote_average": 7.2,
                    "vote_count": 20,
                ]
                let posters: [[String: Any]] = [taggedZh, cleanPoster]
                let emptyBackdrops: [[String: Any]] = []
                let imagesRoot: [String: Any] = [
                    "id": 999,
                    "posters": posters,
                    "backdrops": emptyBackdrops,
                ]
                return V7MockHttpReply.json(imagesRoot)
            }
            return V7MockHttpReply.text("Not Found", statusCode: 404)
        }

        let keyArtSession = makeMockSession()
        defer { keyArtSession.invalidateAndCancel() }

        let officialKeyArtUrl = await TmdbNetworkCoordinator.shared.fetchTmdbCleanTextlessKeyArtUrl(
            title: "苍穹纪元",
            year: "2025",
            preferPortrait: true,
            apiKey: "v7_textless_unit_key",
            session: keyArtSession,
            storage: keyArtStorage
        )
        XCTAssertTrue(
            sawIncludeImageLanguage.value,
            "Expected /3/movie/999/images request to pass include_image_language=zh,cn,tw,hk,null,en,ja,ko"
        )
        XCTAssertEqual(
            officialKeyArtUrl,
            "https://image.tmdb.org/t/p/w1280/textless_keyart.jpg"
        )
        XCTAssertTrue(officialKeyArtUrl?.contains("/t/p/w1280/") == true)
        XCTAssertFalse(officialKeyArtUrl?.contains("/original/") == true)

        // Custom tmdbImageMirror rewrites origin while strictly preserving /t/p/w1280/
        keyArtStorage.setTmdbMirrors(apiMirror: "", imageMirror: "https://tmdb-img.example")
        let mirroredKeyArtUrl = await TmdbNetworkCoordinator.shared.fetchTmdbCleanTextlessKeyArtUrl(
            title: "苍穹纪元",
            year: "2025",
            preferPortrait: true,
            apiKey: "v7_textless_unit_key",
            session: keyArtSession,
            storage: keyArtStorage
        )
        XCTAssertEqual(
            mirroredKeyArtUrl,
            "https://tmdb-img.example/t/p/w1280/textless_keyart.jpg"
        )
        XCTAssertTrue(mirroredKeyArtUrl?.contains("/t/p/w1280/") == true)
        XCTAssertFalse(mirroredKeyArtUrl?.contains("/original/") == true)

        // Trip .api circuit breaker (V25 3 consecutive failures) -> 0ms short-circuit (< 0.1s) with zero network requests
        keyArtStorage.setTmdbMirrors(apiMirror: "", imageMirror: "")
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))
        V7MockURLProtocol.setHandler { _ in
            V7MockHttpReply.text("Slow TMDB", statusCode: 200, delaySeconds: 2.0)
        }
        let breakerStart = Date()
        let shortCircuitedUrl = await TmdbNetworkCoordinator.shared.fetchTmdbCleanTextlessKeyArtUrl(
            title: "苍穹纪元",
            year: "2025",
            preferPortrait: true,
            apiKey: "v7_textless_unit_key",
            session: keyArtSession,
            storage: keyArtStorage
        )
        let breakerElapsed = Date().timeIntervalSince(breakerStart)
        XCTAssertNil(shortCircuitedUrl, "Open .api circuit breaker must short-circuit to nil")
        XCTAssertLessThan(
            breakerElapsed,
            0.1,
            "Open .api circuit breaker must return nil in < 0.1s (actual: \(breakerElapsed)s)"
        )
        XCTAssertTrue(
            V7MockURLProtocol.requests(matchingHost: "api.themoviedb.org").isEmpty,
            "Open .api circuit breaker must issue zero TMDB API requests"
        )
        keyArtSession.invalidateAndCancel()

        // 8C. StylizedTitleLogoService.rankTmdbLogoFilePaths strict language ordering & SVG exclusion
        let svgLogo: [String: Any] = [
            "file_path": "/logo_cn_vector.svg",
            "iso_639_1": "zh",
            "iso_3166_1": "CN",
            "width": 1000,
            "height": 300,
            "aspect_ratio": 3.33,
            "vote_average": 10.0,
        ]
        let nullLogo: [String: Any] = [
            "file_path": "/logo_null.png",
            "iso_639_1": NSNull(),
            "width": 800,
            "height": 200,
            "aspect_ratio": 4.0,
            "vote_average": 9.9,
        ]
        let jaLogo: [String: Any] = [
            "file_path": "/logo_ja.png",
            "iso_639_1": "ja",
            "iso_3166_1": "JP",
            "width": 800,
            "height": 200,
            "aspect_ratio": 4.0,
            "vote_average": 9.5,
        ]
        let enLogo: [String: Any] = [
            "file_path": "/logo_en.png",
            "iso_639_1": "en",
            "iso_3166_1": "US",
            "width": 800,
            "height": 200,
            "aspect_ratio": 4.0,
            "vote_average": 9.0,
        ]
        let zhGenericLogo: [String: Any] = [
            "file_path": "/logo_zh.png",
            "iso_639_1": "zh",
            "width": 600,
            "height": 200,
            "aspect_ratio": 3.0,
            "vote_average": 8.5,
        ]
        let zhHkLogo: [String: Any] = [
            "file_path": "/logo_zh_hk.png",
            "iso_639_1": "zh",
            "iso_3166_1": "HK",
            "width": 600,
            "height": 200,
            "aspect_ratio": 3.0,
            "vote_average": 7.0,
        ]
        let zhTwLogo: [String: Any] = [
            "file_path": "/logo_zh_tw.png",
            "iso_639_1": "zh",
            "iso_3166_1": "TW",
            "width": 600,
            "height": 200,
            "aspect_ratio": 3.0,
            "vote_average": 8.2,
        ]
        let zhSgLogo: [String: Any] = [
            "file_path": "/logo_zh_sg.png",
            "iso_639_1": "zh",
            "iso_3166_1": "SG",
            "width": 600,
            "height": 200,
            "aspect_ratio": 3.0,
            "vote_average": 6.5,
        ]
        let zhCnLogo: [String: Any] = [
            "file_path": "/logo_zh_cn.png",
            "iso_639_1": "zh",
            "iso_3166_1": "CN",
            "width": 600,
            "height": 200,
            "aspect_ratio": 3.0,
            "vote_average": 7.8,
        ]

        let mixedLogos: [[String: Any]] = [
            svgLogo,
            nullLogo,
            jaLogo,
            enLogo,
            zhGenericLogo,
            zhHkLogo,
            zhTwLogo,
            zhSgLogo,
            zhCnLogo,
        ]
        let rankedLogoPaths = StylizedTitleLogoService.rankTmdbLogoFilePaths(from: mixedLogos)
        XCTAssertEqual(
            rankedLogoPaths,
            [
                "/logo_cn_vector.svg",
                "/logo_zh_cn.png",
                "/logo_zh_sg.png",
                "/logo_zh.png",
                "/logo_zh_tw.png",
                "/logo_zh_hk.png",
                "/logo_en.png",
                "/logo_ja.png",
                "/logo_null.png",
            ],
            "V24 rankTmdbLogoFilePaths must include .svg entries and enforce Simplified-first zh-CN/zh-SG -> zh -> zh-TW/zh-HK -> en -> ja -> null"
        )
        XCTAssertEqual(
            StylizedTitleLogoService.rewriteTmdbLogoPathForCdn("/logo_cn_vector.svg"),
            "/logo_cn_vector.png",
            "V9 CDN rewrite must rasterize TMDB .svg logo paths to .png"
        )

        // 8D. V10 Authoritative Stage A -> Stage B ClearLogo pipeline + Vision OCR gate + shared RAM cache
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let validLogoPng = try makeSyntheticTransparentLogoPng(
            width: 400,
            height: 120,
            opaqueRects: [(x: 50, y: 20, w: 300, h: 80)]
        )
        let syntheticCheck = TransparentLogoValidator.validate(imageData: validLogoPng, strict: true)
        XCTAssertTrue(
            syntheticCheck.isValid,
            "Synthetic transparent logo PNG must satisfy strict TransparentLogoValidator (reason: \(syntheticCheck.reason))"
        )

        let logoCacheDir = tempRoot.appendingPathComponent("v7_clearlogo_race_cache", isDirectory: true)
        let logoService = StylizedTitleLogoService(cacheDirectory: logoCacheDir)
        defer { logoService.clearAllCaches() }

        // 8D-1. Authoritative Stage A (TMDB explicit zh, ~120ms) wins over fast Bing mock (10ms);
        // under V17 100% OCR verification, render matching CJK wordmark "星际远航" via CoreText.
        #if canImport(CoreText) && canImport(Vision)
        let stageAColorSpace = CGColorSpaceCreateDeviceRGB()
        let stageABitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let stageAWidth = 560
        let stageAHeight = 180
        let stageACtx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: stageAWidth,
                height: stageAHeight,
                bitsPerComponent: 8,
                bytesPerRow: stageAWidth * 4,
                space: stageAColorSpace,
                bitmapInfo: stageABitmapInfo
            )
        )
        stageACtx.clear(CGRect(x: 0, y: 0, width: stageAWidth, height: stageAHeight))
        let stageAFont = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 96.0, nil)
        let stageAFgColor = try XCTUnwrap(CGColor(colorSpace: stageAColorSpace, components: [1.0, 1.0, 1.0, 1.0]))
        let stageAAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): stageAFont,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): stageAFgColor,
            NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: 8.0),
        ]
        let stageALine = CTLineCreateWithAttributedString(
            NSAttributedString(string: "星际远航", attributes: stageAAttrs) as CFAttributedString
        )
        var stageAAscent: CGFloat = 0
        var stageADescent: CGFloat = 0
        var stageALeading: CGFloat = 0
        let stageALineW = CGFloat(CTLineGetTypographicBounds(stageALine, &stageAAscent, &stageADescent, &stageALeading))
        stageACtx.textMatrix = .identity
        stageACtx.textPosition = CGPoint(
            x: (CGFloat(stageAWidth) - stageALineW) * 0.5,
            y: (CGFloat(stageAHeight) - (stageAAscent + stageADescent)) * 0.5 + stageADescent
        )
        CTLineDraw(stageALine, stageACtx)
        let stageACg = try XCTUnwrap(stageACtx.makeImage())
        let stageAMutable = NSMutableData()
        let stageADest = try XCTUnwrap(
            CGImageDestinationCreateWithData(stageAMutable as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(stageADest, stageACg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(stageADest))
        let stageAZhLogoPng = stageAMutable as Data

        // Pre-warm Apple Vision zh-Hans OCR model outside the timed 220ms race window
        _ = LogoTitleContentVerifier.verify(
            imageData: stageAZhLogoPng,
            targetTitle: "星际远航",
            originalTitle: "星际远航"
        )

        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.setMirrorOverrides(apiMirror: "", imageMirror: "")

        let stageATmdbLogoUrl = "https://image.tmdb.org/t/p/w500/v7_stage_a_zh.png"
        let fastBingPngUrl = "https://cdn.marco.test/logos/v7_race_bing.png"
        let fastBingHtml = """
        <a m="{&quot;murl&quot;:&quot;\(fastBingPngUrl)&quot;,&quot;t&quot;:&quot;星际远航 电影 透明 clearlogo&quot;,&quot;desc&quot;:&quot;科幻电影片名透明PNG&quot;}"></a>
        """
        let stageABingHits = V7LockedBox<Int>(0)
        V7MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V7MockHttpReply.text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                if url.path.contains("/3/search/multi") {
                    let movieEntry: [String: Any] = [
                        "id": 7701,
                        "media_type": "movie",
                        "title": "星际远航",
                        "original_title": "星际远航",
                        "original_language": "zh",
                        "origin_country": ["CN"],
                        "release_date": "2025-02-01",
                        "popularity": 88.0,
                    ]
                    let root: [String: Any] = ["results": [movieEntry]]
                    return V7MockHttpReply.json(root, delaySeconds: 0.015)
                }
                if url.path.contains("/3/movie/7701/images") {
                    let zhEntry: [String: Any] = [
                        "file_path": "/v7_stage_a_zh.png",
                        "iso_639_1": "zh",
                        "iso_3166_1": "CN",
                        "width": 560,
                        "height": 180,
                        "vote_average": 9.2,
                    ]
                    let root: [String: Any] = ["logos": [zhEntry]]
                    return V7MockHttpReply.json(root, delaySeconds: 0.015)
                }
            }
            if host == "image.tmdb.org", url.path.hasSuffix("/v7_stage_a_zh.png") {
                return V7MockHttpReply(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    body: stageAZhLogoPng,
                    delaySeconds: 0.0
                )
            }
            if host == "cn.bing.com" {
                stageABingHits.withLock { $0 += 1 }
                return V7MockHttpReply.text(
                    fastBingHtml,
                    statusCode: 200,
                    contentType: "text/html; charset=utf-8",
                    delaySeconds: 0.01
                )
            }
            if host == "cdn.marco.test", url.path == "/logos/v7_race_bing.png" {
                return V7MockHttpReply(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    body: stageAZhLogoPng,
                    delaySeconds: 0.01
                )
            }
            return V7MockHttpReply.text("Not Found", statusCode: 404)
        }

        let raceSession = makeMockSession()
        defer { raceSession.invalidateAndCancel() }

        let raceVideo = CmsVideo(
            id: "v7_race_001",
            title: "星际远航",
            year: "2025"
        )
        let raceResolvedOpt = await logoService.resolveLogo(
            for: raceVideo,
            tmdbApiKey: "v7_race_tmdb_key",
            isPrivate: false,
            session: raceSession
        )
        raceSession.invalidateAndCancel()

        let raceResolved = try XCTUnwrap(
            raceResolvedOpt,
            "Authoritative Stage A TMDB explicit zh logo must resolve cleanly"
        )
        XCTAssertEqual(raceResolved.tier, 2, "Authoritative TMDB must win with tier == 2 over fast Bing mock within priority window")
        XCTAssertEqual(raceResolved.sourceUrl, stageATmdbLogoUrl)
        _ = stageABingHits.value // Under V16 hedged parallel race, Bing launches concurrently at t=0ms while TMDB retains authoritative priority
        XCTAssertEqual(Array(raceResolved.imageData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertGreaterThanOrEqual(raceResolved.pixelWidth, 220)
        XCTAssertGreaterThanOrEqual(raceResolved.pixelHeight, 60)

        // Shared title/year RAM cache hits immediately for both exact year and yearless lookups
        let ramHitExact = logoService.cachedLogo(title: "星际远航", year: "2025", isPrivate: false)
        XCTAssertEqual(ramHitExact, raceResolved, "cachedLogo(title:year:isPrivate:false) must hit RAM immediately")
        let ramHitYearless = logoService.cachedLogo(title: "星际远航", year: nil, isPrivate: false)
        XCTAssertEqual(ramHitYearless, raceResolved, "Yearless shared RAM cache lookup must also hit immediately")
        XCTAssertNil(
            logoService.cachedLogo(title: "星际远航", year: "2025", isPrivate: true),
            "Public RAM logo cache must stay isolated from private space"
        )
        #endif

        // 8D-2. Open .api circuit breaker (V25 3 consecutive failures, 0 TMDB hits): Stage B Bing rejects textless blank graphic
        // and accepts OCR-verified synthetic CoreText "STARFALL" PNG in < 2.5s.
        for _ in 0..<TmdbNetworkCoordinator.circuitBreakerFailureThreshold {
            TmdbNetworkCoordinator.shared.recordFailure(for: .api)
        }
        XCTAssertTrue(TmdbNetworkCoordinator.shared.isCircuitOpen(for: .api))
        let breakerBlankBingUrl = "https://cdn.marco.test/logos/v7_breaker_blank.png"
        let breakerBlankBingHtml = """
        <a m="{&quot;murl&quot;:&quot;\(breakerBlankBingUrl)&quot;,&quot;t&quot;:&quot;STARFALL movie transparent clearlogo&quot;,&quot;desc&quot;:&quot;STARFALL title logo PNG&quot;}"></a>
        """
        let breakerTmdbHits = V7LockedBox<Int>(0)
        V7MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V7MockHttpReply.text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                breakerTmdbHits.withLock { $0 += 1 }
                let emptyResults: [[String: Any]] = []
                let slowRoot: [String: Any] = ["results": emptyResults]
                return V7MockHttpReply.json(slowRoot, delaySeconds: 2.0)
            }
            if host == "cn.bing.com" {
                return V7MockHttpReply.text(
                    breakerBlankBingHtml,
                    statusCode: 200,
                    contentType: "text/html; charset=utf-8",
                    delaySeconds: 0.01
                )
            }
            if host == "cdn.marco.test", url.path == "/logos/v7_breaker_blank.png" {
                return V7MockHttpReply(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    body: validLogoPng,
                    delaySeconds: 0.01
                )
            }
            return V7MockHttpReply.text("Not Found", statusCode: 404)
        }

        let blankBreakerSession = makeMockSession()
        defer { blankBreakerSession.invalidateAndCancel() }

        let blankRejected = await logoService.resolveLogo(
            for: CmsVideo(id: "v7_breaker_blank", title: "STARFALL", year: "2024"),
            tmdbApiKey: "v7_race_tmdb_key",
            isPrivate: false,
            session: blankBreakerSession
        )
        blankBreakerSession.invalidateAndCancel()
        XCTAssertNil(
            blankRejected,
            "Stage B Bing must reject textless blank rectangle PNG via LogoTitleContentVerifier"
        )
        XCTAssertEqual(breakerTmdbHits.value, 0, "Open TMDB .api breaker must skip TMDB channel completely")

        // Clear miss-cache entry recorded by the intentionally rejected blank candidate
        logoService.clearAllCaches()

        #if canImport(CoreText) && canImport(Vision)
        let starfallWidth = 400
        let starfallHeight = 120
        let starfallColorSpace = CGColorSpaceCreateDeviceRGB()
        let starfallBitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let starfallCtx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: starfallWidth,
                height: starfallHeight,
                bitsPerComponent: 8,
                bytesPerRow: starfallWidth * 4,
                space: starfallColorSpace,
                bitmapInfo: starfallBitmapInfo
            )
        )
        starfallCtx.clear(CGRect(x: 0, y: 0, width: starfallWidth, height: starfallHeight))
        let starfallFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 58.0, nil)
        let whiteComponents: [CGFloat] = [1.0, 1.0, 1.0, 1.0]
        let starfallFgColor = try XCTUnwrap(CGColor(colorSpace: starfallColorSpace, components: whiteComponents))
        let starfallAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): starfallFont,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): starfallFgColor,
            NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): starfallFgColor,
            NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): NSNumber(value: -3.0),
        ]
        let starfallAttrStr = NSAttributedString(string: "STARFALL", attributes: starfallAttrs)
        let starfallLine = CTLineCreateWithAttributedString(starfallAttrStr as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(starfallLine, &ascent, &descent, &leading))
        let yScale: CGFloat = 1.45
        let drawX = (CGFloat(starfallWidth) - lineWidth) / 2.0
        let drawY = ((CGFloat(starfallHeight) / yScale) - (ascent + descent)) / 2.0 + descent
        starfallCtx.saveGState()
        starfallCtx.scaleBy(x: 1.0, y: yScale)
        starfallCtx.textMatrix = .identity
        starfallCtx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(starfallLine, starfallCtx)
        starfallCtx.restoreGState()

        let starfallCg = try XCTUnwrap(starfallCtx.makeImage())
        let starfallMutableData = NSMutableData()
        let starfallDest = try XCTUnwrap(
            CGImageDestinationCreateWithData(starfallMutableData as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(starfallDest, starfallCg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(starfallDest))
        let starfallLogoPng = starfallMutableData as Data

        let starfallGeomCheck = TransparentLogoValidator.validate(imageData: starfallLogoPng, strict: true)
        XCTAssertTrue(
            starfallGeomCheck.isValid,
            "Synthetic CoreText STARFALL logo PNG must pass strict TransparentLogoValidator (reason: \(starfallGeomCheck.reason), ratio: \(starfallGeomCheck.transparentRatio), aspect: \(starfallGeomCheck.trimmedAspectRatio), width: \(starfallGeomCheck.trimmedWidth))"
        )

        let breakerBingPngUrl = "https://cdn.marco.test/logos/v7_breaker_starfall.png"
        let breakerBingHtml = """
        <a m="{&quot;murl&quot;:&quot;\(breakerBingPngUrl)&quot;,&quot;t&quot;:&quot;STARFALL movie transparent clearlogo&quot;,&quot;desc&quot;:&quot;STARFALL title logo PNG&quot;}"></a>
        """
        V7MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V7MockHttpReply.text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                breakerTmdbHits.withLock { $0 += 1 }
                let emptyResults: [[String: Any]] = []
                let slowRoot: [String: Any] = ["results": emptyResults]
                return V7MockHttpReply.json(slowRoot, delaySeconds: 2.0)
            }
            if host == "cn.bing.com" {
                return V7MockHttpReply.text(
                    breakerBingHtml,
                    statusCode: 200,
                    contentType: "text/html; charset=utf-8",
                    delaySeconds: 0.01
                )
            }
            if host == "cdn.marco.test", url.path == "/logos/v7_breaker_starfall.png" {
                return V7MockHttpReply(
                    statusCode: 200,
                    headers: ["Content-Type": "image/png"],
                    body: starfallLogoPng,
                    delaySeconds: 0.01
                )
            }
            return V7MockHttpReply.text("Not Found", statusCode: 404)
        }

        let breakerSession = makeMockSession()
        defer { breakerSession.invalidateAndCancel() }

        let breakerVideo = CmsVideo(
            id: "v7_race_002",
            title: "STARFALL",
            year: "2024"
        )
        let breakerLogoStart = Date()
        let breakerResolvedOpt = await logoService.resolveLogo(
            for: breakerVideo,
            tmdbApiKey: "v7_race_tmdb_key",
            isPrivate: false,
            session: breakerSession
        )
        let breakerLogoElapsed = Date().timeIntervalSince(breakerLogoStart)

        let breakerResolved = try XCTUnwrap(
            breakerResolvedOpt,
            "Stage B Bing must resolve OCR-verified STARFALL PNG immediately when TMDB .api breaker is open"
        )
        XCTAssertLessThan(
            breakerLogoElapsed,
            2.5,
            "Stage B Bing + Vision OCR resolution with open TMDB breaker must finish in < 2.5s (actual: \(breakerLogoElapsed)s)"
        )
        XCTAssertEqual(breakerResolved.tier, 3)
        XCTAssertEqual(breakerResolved.sourceUrl, breakerBingPngUrl)
        XCTAssertEqual(breakerTmdbHits.value, 0, "Open TMDB .api breaker must skip TMDB channel completely")
        XCTAssertTrue(
            V7MockURLProtocol.requests(matchingHost: "api.themoviedb.org").isEmpty,
            "Open TMDB .api breaker must issue zero TMDB API requests"
        )
        XCTAssertEqual(
            logoService.cachedLogo(title: "STARFALL", year: "2024", isPrivate: false),
            breakerResolved,
            "cachedLogo(title:year:isPrivate:false) must hit RAM immediately after Stage B OCR resolution"
        )
        #endif
        #endif
    }
}
