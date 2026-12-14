// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V6 Master Architecture, Streaming Proxy, Dual-Lane Race,
// Netdisk Redirect/DeepLink, Dynamic Island OLED, Double-Tap, UserProfile,
// Real Media Connectors & AI Precision Subtitle Refinement Tests

import CryptoKit
import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

// MARK: - Isolated Offline URLProtocol Mock for V6 Tests

private final class V6LockedBox<Value>: @unchecked Sendable {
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

private struct V6MockHttpReply {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval

    static func json(
        _ object: Any,
        statusCode: Int = 200,
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V6MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? "application/json; charset=utf-8"
        return V6MockHttpReply(statusCode: statusCode, headers: merged, body: data, delaySeconds: delaySeconds)
    }

    static func text(
        _ value: String,
        statusCode: Int = 200,
        contentType: String = "text/plain; charset=utf-8",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V6MockHttpReply {
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? contentType
        return V6MockHttpReply(statusCode: statusCode, headers: merged, body: Data(value.utf8), delaySeconds: delaySeconds)
    }
}

private final class V6MockURLProtocol: URLProtocol {
    private static let stateLock = NSLock()
    private static var requestHandler: ((URLRequest) -> V6MockHttpReply)?
    private static var capturedRequests: [URLRequest] = []

    static func setHandler(_ handler: ((URLRequest) -> V6MockHttpReply)?) {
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

    static func readBody(from request: URLRequest) -> Data {
        if let direct = request.httpBody, !direct.isEmpty {
            return direct
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                out.append(buffer, count: count)
            } else {
                break
            }
        }
        return out
    }

    private let cancelledBox = V6LockedBox<Bool>(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        V6MockURLProtocol.stateLock.lock()
        V6MockURLProtocol.capturedRequests.append(request)
        let handler = V6MockURLProtocol.requestHandler
        V6MockURLProtocol.stateLock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let reply = handler?(request) ?? V6MockHttpReply.text("Not Found", statusCode: 404)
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
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + reply.delaySeconds, execute: deliver)
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        cancelledBox.value = true
    }
}

/// Real loopback TCP HTTP server on 127.0.0.1 for testing true URLSessionDataDelegate streaming
/// and HTTP 302 Set-Cookie redirect accumulation without mocks.
private final class V6LoopbackHttpServer: @unchecked Sendable {
    typealias Handler = (_ method: String, _ path: String, _ headers: [String: String]) -> (status: Int, headers: [String: String], body: Data)

    private let queue = DispatchQueue(label: "com.pilipala.marcomovie.test.v6loopback")
    private var listener: NWListener?
    private let handler: Handler
    private(set) var port: UInt16 = 0

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func start() async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let resumed = V6LockedBox<Bool>(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let already = resumed.withLock { v -> Bool in let prev = v; v = true; return prev }
                    if !already {
                        cont.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let err):
                    let already = resumed.withLock { v -> Bool in let prev = v; v = true; return prev }
                    if !already {
                        cont.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            listener.start(queue: queue)
        }
        port = boundPort
        return boundPort
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveRequest(conn, accumulated: Data())
    }

    private func receiveRequest(_ conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            var buf = accumulated
            if let data = data { buf.append(data) }
            let sep = Data("\r\n\r\n".utf8)
            if let range = buf.range(of: sep) {
                let headerText = String(decoding: buf.subdata(in: 0..<range.lowerBound), as: UTF8.self)
                let lines = headerText.components(separatedBy: "\r\n")
                let reqLine = (lines.first ?? "GET / HTTP/1.1").components(separatedBy: " ")
                let method = reqLine.count > 0 ? reqLine[0] : "GET"
                let path = reqLine.count > 1 ? reqLine[1] : "/"
                var hdrs: [String: String] = [:]
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        hdrs[k] = v
                    }
                }
                let reply = self.handler(method, path, hdrs)
                let reason: String
                switch reply.status {
                case 200: reason = "OK"
                case 206: reason = "Partial Content"
                case 302: reason = "Found"
                case 404: reason = "Not Found"
                default: reason = "Status"
                }
                var raw = "HTTP/1.1 \(reply.status) \(reason)\r\n"
                var hasLength = false
                for (k, v) in reply.headers {
                    if k.lowercased() == "content-length" { hasLength = true }
                    raw += "\(k): \(v)\r\n"
                }
                if !hasLength {
                    raw += "Content-Length: \(reply.body.count)\r\n"
                }
                raw += "Connection: close\r\n\r\n"
                var packet = Data(raw.utf8)
                if method.uppercased() != "HEAD" {
                    packet.append(reply.body)
                }
                conn.send(content: packet, completion: .contentProcessed { _ in
                    conn.cancel()
                })
                return
            }
            if isComplete || error != nil {
                conn.cancel()
                return
            }
            self.receiveRequest(conn, accumulated: buf)
        }
    }
}

// MARK: - V6 Master Architecture Test Suite

final class V6MasterArchitectureTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v6_tests_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        V6MockURLProtocol.reset()
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V6MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. LocalHeaderProxyServer: Zero Fake .m3u8 Leaf & True Streaming Range Forwarding

    func testLocalHeaderProxyLeafNamingAndRealStreamingRangeForwarding() async throws {
        // 1A. Abolish fake master.m3u8 on extensionless / non-HLS URLs
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://cdn.marco.test/live/index.m3u8?token=1")!),
            "master.m3u8"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://dl.marco.test/download/file_no_ext?fid=99")!),
            "stream"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://parse.marco.test/play.php?id=42")!),
            "stream"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://cdn.marco.test/video/movie.mp4")!),
            "stream.mp4"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://cdn.marco.test/live/channel.flv")!),
            "stream.flv"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: URL(string: "https://cdn.marco.test/media/remux.mkv")!),
            "stream.mkv"
        )

        // 1B. Live streaming 256 KiB Range & 200 binary stream through URLSessionDataDelegate (64 KiB chunks)
        let payloadSize = 256 * 1024
        var mp4Bytes = Data(count: payloadSize)
        mp4Bytes.withUnsafeMutableBytes { rawBuf in
            let ptr = rawBuf.bindMemory(to: UInt8.self)
            for i in 0..<payloadSize {
                ptr[i] = UInt8((i * 31 + 7) & 0xFF)
            }
        }

        // Disguised PNG + 3x188-byte MPEG-TS sync payload for 0x47 stripping check
        var disguisedTs = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        disguisedTs.append(Data(repeating: 0xAA, count: 40))
        var cleanTs = Data()
        for pkt in 0..<4 {
            var packet = Data(repeating: UInt8(pkt + 1), count: 188)
            packet[0] = 0x47
            cleanTs.append(packet)
        }
        disguisedTs.append(cleanTs)

        let server = V6LoopbackHttpServer { method, path, headers in
            if path == "/no_ext_video" {
                if let rangeHdr = headers["range"], rangeHdr.hasPrefix("bytes=") {
                    let spec = rangeHdr.replacingOccurrences(of: "bytes=", with: "")
                    let parts = spec.components(separatedBy: "-")
                    let start = Int(parts.first ?? "0") ?? 0
                    let end = (parts.count > 1 && !parts[1].isEmpty) ? min(Int(parts[1]) ?? (payloadSize - 1), payloadSize - 1) : (payloadSize - 1)
                    let slice = mp4Bytes.subdata(in: start..<(end + 1))
                    return (
                        206,
                        [
                            "Content-Type": "video/mp4",
                            "Accept-Ranges": "bytes",
                            "Content-Range": "bytes \(start)-\(end)/\(payloadSize)",
                            "Content-Length": "\(slice.count)",
                        ],
                        slice
                    )
                }
                return (
                    200,
                    [
                        "Content-Type": "video/mp4",
                        "Accept-Ranges": "bytes",
                        "Content-Length": "\(mp4Bytes.count)",
                    ],
                    mp4Bytes
                )
            }
            if path == "/fake_png_ts" {
                return (
                    200,
                    [
                        "Content-Type": "image/png",
                        "Content-Length": "\(disguisedTs.count)",
                    ],
                    disguisedTs
                )
            }
            return (404, ["Content-Type": "text/plain"], Data("not found".utf8))
        }
        let upstreamPort = try await server.start()
        defer { server.stop() }

        let proxy = LocalHeaderProxyServer()
        defer { proxy.stop() }

        let upstreamUrl = URL(string: "http://127.0.0.1:\(upstreamPort)/no_ext_video")!
        let (_, proxyUrl) = try await proxy.registerStreamWithId(
            url: upstreamUrl,
            headers: ["Referer": "https://origin.marco.test/"],
            isLive: false,
            stripHlsAds: true
        )
        XCTAssertTrue(proxyUrl.path.hasSuffix("/stream"), "Extensionless stream must end with /stream, got \(proxyUrl.path)")
        XCTAssertFalse(proxyUrl.path.contains(".m3u8"), "Extensionless stream must NEVER get fake .m3u8 suffix")

        let clientSession = URLSession(configuration: .ephemeral)
        defer { clientSession.invalidateAndCancel() }

        // Range 206 request across > 64 KiB boundary
        var rangeReq = URLRequest(url: proxyUrl)
        rangeReq.setValue("bytes=0-196607", forHTTPHeaderField: "Range")
        let (rangeData, rangeResp) = try await clientSession.marcoData(for: rangeReq)
        let httpRange = try XCTUnwrap(rangeResp as? HTTPURLResponse)
        XCTAssertEqual(httpRange.statusCode, 206)
        XCTAssertEqual(httpRange.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(httpRange.value(forHTTPHeaderField: "Content-Range"), "bytes 0-196607/\(payloadSize)")
        XCTAssertEqual(rangeData, mp4Bytes.subdata(in: 0..<196_608))

        let metrics = proxy.streamingMetricsSnapshot()
        XCTAssertGreaterThanOrEqual(metrics.streamedChunks, 3, "192 KiB transfer must stream in <= 64 KiB chunks (got \(metrics.streamedChunks))")
        XCTAssertGreaterThanOrEqual(metrics.streamedBytes, 196_608)

        // Verify 0x47 disguised PNG stripping still functions in streaming mode
        let tsUpstream = URL(string: "http://127.0.0.1:\(upstreamPort)/fake_png_ts")!
        let (_, tsProxyUrl) = try await proxy.registerStreamWithId(url: tsUpstream, headers: [:])
        let (strippedData, strippedResp) = try await clientSession.marcoData(from: tsProxyUrl)
        let httpTs = try XCTUnwrap(strippedResp as? HTTPURLResponse)
        XCTAssertEqual(httpTs.statusCode, 200)
        XCTAssertEqual(httpTs.value(forHTTPHeaderField: "Content-Type"), "video/mp2t")
        XCTAssertEqual(strippedData, cleanTs)
    }

    // MARK: - 2. CmsClient Direct Routing vs Proxy & MpvHeaderBuilder

    func testCmsClientDirectRoutingAndMpvHeaderBuilder() {
        // Plain MP4 / MKV / FLV / Live with User-Agent + Referer -> DIRECT (no proxy!)
        XCTAssertFalse(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://cdn.marco.test/movie.mp4")!,
                headers: ["User-Agent": "MarcoTest/1.0", "Referer": "https://site.marco.test/"],
                stripHlsAds: true
            )
        )
        XCTAssertFalse(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://cdn.marco.test/remux.mkv")!,
                headers: ["User-Agent": "MarcoTest/1.0", "Referer": "https://site.marco.test/"],
                stripHlsAds: true
            )
        )
        XCTAssertFalse(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://live.marco.test/stream.flv")!,
                headers: ["User-Agent": "MarcoTest/1.0"],
                stripHlsAds: true,
                isLive: true
            )
        )

        // HLS .m3u8 with ad stripping or headers -> PROXY
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://cdn.marco.test/hls/master.m3u8")!,
                headers: [:],
                stripHlsAds: true
            )
        )
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://cdn.marco.test/hls/live.m3u8")!,
                headers: ["Referer": "https://live.marco.test/"],
                stripHlsAds: false,
                isLive: true
            )
        )

        // Netdisk cross-domain sensitive Cookie isolation -> PROXY
        XCTAssertTrue(
            CmsClient.shouldRouteThroughHeaderProxy(
                url: URL(string: "https://drive-pc.quark.cn/file/stream")!,
                headers: ["Cookie": "__puus=secret_cookie"],
                stripHlsAds: false
            )
        )

        // MpvHeaderBuilder completeness + tls-verify=no
        let built = MpvHeaderBuilder.build(
            headers: [
                "User-Agent": "CustomAgent/6.0\r\nInjected: bad",
                "Referer": "https://player.marco.test/",
                "Cookie": "sid=abc123",
                "Origin": "https://player.marco.test",
                "Authorization": "Bearer token_xyz",
            ],
            defaultUserAgent: "DefaultUA"
        )
        XCTAssertEqual(built.userAgent, "CustomAgent/6.0Injected: bad")
        XCTAssertEqual(built.referrer, "https://player.marco.test/")
        XCTAssertEqual(built.tlsVerify, "no")
        XCTAssertTrue(built.httpHeaderFields.contains("Cookie: sid=abc123"))
        XCTAssertTrue(built.httpHeaderFields.contains("Origin: https://player.marco.test"))
        XCTAssertTrue(built.httpHeaderFields.contains("Authorization: Bearer token_xyz"))
        XCTAssertFalse(built.httpHeaderFields.contains(where: { $0.lowercased().hasPrefix("user-agent:") }))
        XCTAssertFalse(built.httpHeaderFields.contains(where: { $0.lowercased().hasPrefix("referer:") }))
    }

    // MARK: - 3. Dual-Lane Scheduling & < 2.0s First-Matched Card + 1.1s Placeholder Backfill

    func testDualLaneClassificationFirstMatchedCardAndFastPlaceholderBackfill() async throws {
        let fastJsonSite = CmsSite(key: "v6_fast_json", name: "极速JSON源", type: 1, api: "https://fast.v6.test/api.php/provide/vod/")
        let deepPySite = CmsSite(key: "v6_deep_py", name: "深水Python源", type: 3, api: "csp_py_slow", ext: "https://py.v6.test/spider.py")
        XCTAssertTrue(CmsClient.isFastLaneSite(fastJsonSite))
        XCTAssertFalse(CmsClient.isFastLaneSite(deepPySite))

        // 3A. onFirstMatchedCard fires immediately on first search hit (< 0.5s) before detail resolves
        V6MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V6MockHttpReply.text("Bad", statusCode: 400)
            }
            let query = url.query ?? ""
            if host == "fast.v6.test" {
                if query.contains("ac=detail") {
                    return V6MockHttpReply.json(
                        ["code": 1, "list": [[
                            "vod_id": "v6_101",
                            "vod_name": "沙丘2",
                            "vod_year": "2024",
                            "vod_play_from": "极速直连",
                            "vod_play_url": "正片$https://cdn.marco.test/dune2.mp4",
                        ]]],
                        delaySeconds: 0.25
                    )
                }
                return V6MockHttpReply.json(
                    ["code": 1, "list": [[
                        "vod_id": "v6_101",
                        "vod_name": "沙丘2",
                        "vod_year": "2024",
                        "vod_pic": "https://cdn.marco.test/dune2.jpg",
                        "vod_remarks": "4K",
                    ]]],
                    delaySeconds: 0.03
                )
            }
            return V6MockHttpReply.json(["code": 1, "list": []], delaySeconds: 2.8)
        }

        let cmsClient = CmsClient(timeoutSeconds: 5, session: makeMockSession(), latencyTracker: SiteLatencyTracker())
        let target = CmsVideo(id: "msearch:v6_dune2", title: "沙丘2", year: "2024")
        let started = Date()
        let firstCardElapsedBox = V6LockedBox<TimeInterval?>(nil)
        let firstPlayableElapsedBox = V6LockedBox<TimeInterval?>(nil)

        let winner = await cmsClient.streamPlayableDetailAcrossSites(
            video: target,
            sites: [
                CmsSite(key: "v6_slow_a", name: "慢源A", type: 1, api: "https://slow1.v6.test/api.php/provide/vod/"),
                fastJsonSite,
            ],
            storage: nil,
            maxConcurrency: 8,
            perSiteSearchTimeoutSeconds: 0.8,
            perSiteDetailTimeoutSeconds: 1.5,
            onFirstMatchedCard: { _, _ in
                let dt = Date().timeIntervalSince(started)
                firstCardElapsedBox.withLock { if $0 == nil { $0 = dt } }
            },
            onFirstPlayable: { _, _ in
                let dt = Date().timeIntervalSince(started)
                firstPlayableElapsedBox.withLock { if $0 == nil { $0 = dt } }
            },
            onAdditionalSource: { _ in }
        )

        let cardDt = try XCTUnwrap(firstCardElapsedBox.value, "onFirstMatchedCard must fire immediately on search hit")
        let playableDt = try XCTUnwrap(firstPlayableElapsedBox.value, "onFirstPlayable must fire once detail completes")
        XCTAssertLessThan(cardDt, 0.5, "onFirstMatchedCard must arrive in < 0.5s (actual: \(cardDt)s)")
        XCTAssertLessThan(cardDt, playableDt, "onFirstMatchedCard must fire BEFORE detail resolves")
        XCTAssertEqual(winner?.site.key, fastJsonSite.key)

        // 3B. Slow Stage 1 cloud share times out within 0.25s, emits "正在展开剧集…" placeholder immediately,
        // and asynchronously backfills expanded episodes in Stage 2
        V6MockURLProtocol.setHandler { request in
            guard let url = request.url, url.host?.lowercased() == "quark.v6.test" else {
                return V6MockHttpReply.text("404", statusCode: 404)
            }
            if url.path.contains("/sharepage/token") {
                return V6MockHttpReply.json(["status": 200, "code": 0, "data": ["stoken": "tok_v6"]], delaySeconds: 0.45)
            }
            if url.path.contains("/sharepage/detail") {
                return V6MockHttpReply.json([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 1],
                    "data": [
                        "share": ["title": "沙丘2 4K", "status": 1],
                        "list": [[
                            "fid": "fid_1",
                            "file_name": "Dune.Part.Two.2024.2160p.mkv",
                            "dir": false,
                            "file_type": 1,
                            "category": 1,
                            "size": 9_000_000_000,
                            "share_fid_token": "sft_1",
                        ]],
                    ],
                ], delaySeconds: 0.05)
            }
            return V6MockHttpReply.text("404", statusCode: 404)
        }

        let session = makeMockSession()
        let resilient = ResilientHttpClient(session: session)
        let shareClient = CloudShareClient(
            httpClient: resilient,
            quarkClient: QuarkDriveClient(httpClient: resilient, apiBaseUrl: "https://quark.v6.test"),
            aliClient: AliShareClient(httpClient: resilient, apiBaseUrl: "https://ali.v6.test", authBaseUrl: "https://ali.v6.test", pdsBaseUrl: "https://ali.v6.test"),
            ucApiBaseUrl: "https://uc.v6.test",
            baiduBaseUrl: "https://baidu.v6.test",
            baiduMbdBaseUrl: "https://baidu.v6.test",
            drive115ApiBaseUrl: "https://d115.v6.test"
        )
        let shareCms = CmsClient(timeoutSeconds: 5, session: session, cloudShareClient: shareClient)
        let rawShareVideo = CmsVideo(
            id: "v6_share_slow",
            title: "沙丘2",
            lines: [
                CmsLine(id: "qk1", name: "夸克4K原盘", episodes: [
                    CmsEpisode(name: "全集", url: "mmshare://https://pan.quark.cn/s/slowshare01"),
                ]),
            ]
        )

        let backfilledBox = V6LockedBox<CmsVideo?>(nil)
        let stage1 = await shareCms.expandMmShareLinesTwoStage(
            rawShareVideo,
            storage: nil,
            primaryLimit: 1,
            stage1TimeoutSeconds: 0.2,
            onRemainingExpanded: { merged in
                backfilledBox.value = merged
            }
        )
        XCTAssertEqual(stage1.video.lines.count, 1)
        XCTAssertEqual(stage1.video.lines.first?.name, "夸克4K原盘")
        XCTAssertEqual(stage1.video.lines.first?.episodes.first?.name, "正在展开剧集…")

        let deadline = Date().addingTimeInterval(2.5)
        while backfilledBox.value == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let backfilled = try XCTUnwrap(backfilledBox.value, "Timed-out Stage 1 share must backfill via Stage 2")
        XCTAssertTrue(backfilled.lines.first?.episodes.first?.originalFileName.contains("Dune.Part.Two") == true)
    }

    // MARK: - 4. Netdisk Redirect Cookie Capture, Alipan Dual-Domain Fallback & Full DeepLinks

    func testNetdiskRedirectCookiesAlipanFallbackAndAllDeepLinks() async throws {
        // 4A. Real HTTP 302 redirect cookie accumulation via RedirectCookieCapturingDelegate
        let cookieAtHop2 = V6LockedBox<String>("")
        let redirServer = V6LoopbackHttpServer { _, path, headers in
            if path == "/hop1" {
                return (
                    302,
                    [
                        "Location": "/hop2",
                        "Set-Cookie": "sid_hop1=alpha; Path=/",
                    ],
                    Data()
                )
            }
            if path == "/hop2" {
                cookieAtHop2.value = headers["cookie"] ?? ""
                return (
                    200,
                    [
                        "Content-Type": "application/json",
                        "Set-Cookie": "sid_hop2=beta; Path=/",
                    ],
                    Data("{\"ok\":true}".utf8)
                )
            }
            return (404, [:], Data())
        }
        let port = try await redirServer.start()
        defer { redirServer.stop() }

        let service = NetdiskService()
        let req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hop1")!)
        let (_, resp, captured) = try await service.performRequestWithCapturedCookies(req)
        XCTAssertEqual(resp?.statusCode, 200)
        XCTAssertTrue(cookieAtHop2.value.contains("sid_hop1=alpha"), "Hop 2 must receive Cookie from hop 1")
        XCTAssertEqual(captured["sid_hop1"], "alpha")
        XCTAssertEqual(captured["sid_hop2"], "beta")

        // 4B. Alipan dual-domain auto-fallback: passport.alipan.com fails (502) -> falls back to passport.aliyundrive.com
        XCTAssertEqual(NetdiskService.aliPassportHosts, ["passport.alipan.com", "passport.aliyundrive.com"])
        V6MockURLProtocol.setHandler { request in
            let host = request.url?.host?.lowercased() ?? ""
            if host == "passport.alipan.com" {
                return V6MockHttpReply.text("Bad Gateway", statusCode: 502)
            }
            if host == "passport.aliyundrive.com" {
                return V6MockHttpReply.json([
                    "content": [
                        "data": [
                            "codeContent": "https://www.alipan.com/qrcode/mock_token",
                            "ck": "ali_ck_v6",
                            "t": "1730000000000",
                        ],
                    ],
                ])
            }
            return V6MockHttpReply.text("Not Found", statusCode: 404)
        }
        let mockNetdisk = NetdiskService(session: makeMockSession())
        let aliSession = try await mockNetdisk.startQrSession(driveKey: "ali")
        XCTAssertEqual(aliSession.driveKey, "ali")
        XCTAssertEqual(aliSession.ck, "ali_ck_v6")
        XCTAssertEqual(aliSession.qrUrl, "https://www.alipan.com/qrcode/mock_token")
        XCTAssertGreaterThanOrEqual(V6MockURLProtocol.requests(matchingHost: "passport.alipan.com").count, 1)
        XCTAssertGreaterThanOrEqual(V6MockURLProtocol.requests(matchingHost: "passport.aliyundrive.com").count, 1)

        // 4C. Full-platform Native App DeepLinks
        let sampleQr = "https://auth.marco.test/scan?token=123"
        let quarkLinks = NetdiskService.buildNativeAppDeepLinks(driveKey: "quark", qrContent: sampleQr)
        XCTAssertTrue(quarkLinks.contains(where: { $0.hasPrefix("qklink://") }))
        XCTAssertTrue(quarkLinks.contains(where: { $0.hasPrefix("quark://") }))

        let ucLinks = NetdiskService.buildNativeAppDeepLinks(driveKey: "uc", qrContent: sampleQr)
        XCTAssertTrue(ucLinks.contains(where: { $0.hasPrefix("uclink://") }))
        XCTAssertTrue(ucLinks.contains(where: { $0.hasPrefix("ucbrowser://") }))

        let aliLinks = NetdiskService.buildNativeAppDeepLinks(driveKey: "ali", qrContent: sampleQr)
        XCTAssertTrue(aliLinks.contains(where: { $0.hasPrefix("smartdrive://") }))
        XCTAssertTrue(aliLinks.contains(where: { $0.hasPrefix("alipan://") }))

        let baiduLinks = NetdiskService.buildNativeAppDeepLinks(driveKey: "baidu", qrContent: sampleQr)
        XCTAssertTrue(baiduLinks.contains(where: { $0.hasPrefix("bdnetdisk://") }))
        XCTAssertTrue(baiduLinks.contains(where: { $0.hasPrefix("baiduyun://") }))

        let d115Links = NetdiskService.buildNativeAppDeepLinks(driveKey: "115", qrContent: sampleQr)
        XCTAssertTrue(d115Links.contains(where: { $0.hasPrefix("oof://") }))
        XCTAssertTrue(d115Links.contains(where: { $0.hasPrefix("115://") }))

        let thunderLinks = NetdiskService.buildNativeAppDeepLinks(driveKey: "xunlei", qrContent: sampleQr)
        XCTAssertTrue(thunderLinks.contains(where: { $0.hasPrefix("thunder://") }))

        for key in ["quark", "uc", "ali", "baidu", "115", "drive115", "xunlei"] {
            XCTAssertTrue(NetdiskService.supportsNativeAppLaunch(driveKey: key), "\(key) must support native app launch")
        }
    }

    // MARK: - 5. Dynamic Island V6 Unified OLED Geometry (minY == 11.0, 356x96, 0..38 clearance, 42..88 lower chamber)

    func testDynamicIslandV6UnifiedOledGeometry() {
        let pill = DynamicIslandDockingMath.islandPillRect(windowWidth: 393.0, safeAreaTop: 59.0)
        XCTAssertEqual(pill.x, 393.0 * 0.5 - 63.0, accuracy: 0.001)
        XCTAssertEqual(pill.y, 11.0, accuracy: 0.001)
        XCTAssertEqual(pill.width, 126.0, accuracy: 0.001)
        XCTAssertEqual(pill.height, 37.0, accuracy: 0.001)

        let expanded = DynamicIslandDockingMath.favoriteExpandedCapsuleRect(windowWidth: 393.0, safeAreaTop: 59.0)
        XCTAssertEqual(expanded.minY, 11.0, accuracy: 0.001, "Top edge must stay locked at y = 11.0pt")
        XCTAssertEqual(expanded.width, 356.0, accuracy: 0.001)
        XCTAssertEqual(expanded.height, 96.0, accuracy: 0.001)
        XCTAssertEqual(expanded.midX, 393.0 * 0.5, accuracy: 0.001)

        let contentRect = DynamicIslandDockingMath.favoriteExpandedContentLocalRect(
            capsuleWidth: expanded.width,
            capsuleHeight: expanded.height,
            safeAreaTop: 59.0
        )
        XCTAssertEqual(contentRect.minY, 42.0, accuracy: 0.001, "Lower content chamber must start at 42pt below 0..38pt cutout")
        XCTAssertEqual(contentRect.maxY, 88.0, accuracy: 0.001, "Lower content chamber must end at 88pt")
        XCTAssertGreaterThan(contentRect.minY, DynamicIslandDockingMath.expandedTopChamberClearance)
    }

    // MARK: - 6. Double-Tap 3-Zone Preferences & UserProfile Persistence

    func testDoubleTapThreeZonePreferencesAndUserProfilePersistence() throws {
        let dir = tempRoot.appendingPathComponent("v6_prefs_profile", isDirectory: true)
        let storageA = IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())

        // Default double-tap zones
        let defaults = storageA.preferences()
        XCTAssertEqual(defaults.doubleTapLeftAction, .seekBackward10)
        XCTAssertEqual(defaults.doubleTapCenterAction, .togglePlayPause)
        XCTAssertEqual(defaults.doubleTapRightAction, .seekForward10)

        // Custom double-tap zones persist across reloads
        storageA.updatePreferences { prefs in
            prefs.doubleTapLeftAction = .toggleDanmu
            prefs.doubleTapCenterAction = .cycleAspectRatio
            prefs.doubleTapRightAction = .nextEpisode
        }

        // UserProfile nickname, bio, preset avatar & custom avatar image bytes
        storageA.updateUserProfile { profile in
            profile.nickname = "银幕收藏家"
            profile.bio = "Dolby Vision 4K 原盘控"
            profile.presetAvatarId = "neon_director"
        }
        let fakeJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
        let savedUrl = storageA.saveCustomAvatarImageData(fakeJpeg)
        XCTAssertNotNil(savedUrl)

        // Reload fresh IOSStorageManager from same directory
        let storageB = IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
        let reloadedPrefs = storageB.preferences()
        XCTAssertEqual(reloadedPrefs.doubleTapLeftAction, .toggleDanmu)
        XCTAssertEqual(reloadedPrefs.doubleTapCenterAction, .cycleAspectRatio)
        XCTAssertEqual(reloadedPrefs.doubleTapRightAction, .nextEpisode)

        let reloadedProfile = storageB.userProfile()
        XCTAssertEqual(reloadedProfile.nickname, "银幕收藏家")
        XCTAssertEqual(reloadedProfile.bio, "Dolby Vision 4K 原盘控")
        XCTAssertEqual(reloadedProfile.presetAvatarId, "neon_director")
        XCTAssertNotNil(storageB.customAvatarFileURL())
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(storageB.customAvatarFileURL())), fakeJpeg)

        storageB.removeCustomAvatar()
        XCTAssertNil(storageB.customAvatarFileURL())
    }

    // MARK: - 7. Real External Media Library Connectors (Emby Auth, AList Auth, WebDAV PROPFIND)

    func testExternalMediaLibraryRealAuthAndConnectivity() async throws {
        V6MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V6MockHttpReply.text("Bad", statusCode: 400)
            }
            if host == "emby.marco.test" {
                if url.path == "/Users/AuthenticateByName" && request.httpMethod == "POST" {
                    return V6MockHttpReply.json([
                        "AccessToken": "emby_tok_live_999",
                        "ServerId": "srv_emby_1",
                        "User": ["Id": "uid_emby_42", "Name": "marco"],
                    ])
                }
                if url.path == "/Users/uid_emby_42/Views" {
                    return V6MockHttpReply.json([
                        "Items": [
                            ["Id": "v1", "Name": "电影"],
                            ["Id": "v2", "Name": "剧集"],
                        ],
                    ])
                }
            }
            if host == "alist.marco.test" {
                if url.path == "/api/auth/login" && request.httpMethod == "POST" {
                    return V6MockHttpReply.json([
                        "code": 200,
                        "message": "success",
                        "data": ["token": "alist_jwt_v6"],
                    ])
                }
                if url.path == "/api/fs/list" && request.httpMethod == "POST" {
                    return V6MockHttpReply.json([
                        "code": 200,
                        "data": [
                            "content": [
                                ["name": "Movies", "is_dir": true, "size": 0],
                            ],
                        ],
                    ])
                }
            }
            if host == "dav.marco.test" && request.httpMethod == "PROPFIND" {
                let xml = """
                <?xml version="1.0" encoding="utf-8"?>
                <D:multistatus xmlns:D="DAV:">
                  <D:response><D:href>/media/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>
                  <D:response><D:href>/media/BladeRunner.mkv</D:href><D:propstat><D:prop><D:getcontentlength>4096</D:getcontentlength></D:prop></D:propstat></D:response>
                </D:multistatus>
                """
                return V6MockHttpReply.text(xml, statusCode: 207, contentType: "application/xml; charset=utf-8")
            }
            return V6MockHttpReply.text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        let embyAuth = try await ExternalMediaLibraryDispatcher.authenticateEmbyOrJellyfin(
            baseUrl: "https://emby.marco.test",
            username: "marco",
            password: "secret_password",
            isJellyfin: false,
            session: session
        )
        XCTAssertEqual(embyAuth.userId, "uid_emby_42")
        XCTAssertEqual(embyAuth.accessToken, "emby_tok_live_999")

        let embyProbe = try await ExternalMediaLibraryDispatcher.testConnectivity(
            kind: .emby,
            hostUrl: "https://emby.marco.test",
            username: "marco",
            secret: "secret_password",
            session: session
        )
        XCTAssertTrue(embyProbe.contains("2"))

        let alistToken = try await ExternalMediaLibraryDispatcher.authenticateAList(
            baseUrl: "https://alist.marco.test",
            username: "admin",
            password: "pw",
            session: session
        )
        XCTAssertEqual(alistToken, "alist_jwt_v6")

        let davProbe = try await ExternalMediaLibraryDispatcher.testConnectivity(
            kind: .webdav,
            hostUrl: "https://dav.marco.test/media/",
            username: "user",
            secret: "pass",
            session: session
        )
        XCTAssertTrue(davProbe.contains("WebDAV"))
    }

    // MARK: - 8. AI 精译字幕 (Replace Matched + Direct Overwrite Incomplete + Privacy Fuse)

    func testAiSubtitlePrecisionRefinementReplaceAndOverwriteIncomplete() async throws {
        // 8A. Parse SRT + detect incomplete subtitle issues (foreign, corrupted, truncated)
        let incompleteSrt = """
        1
        00:00:01,000 --> 00:00:03,500
        We need to leave before dawn.

        2
        00:00:04,000 --> 00:00:06,200
        ???

        3
        00:00:07,000 --> 00:00:09,500
        已经安全到达基地了。

        4
        00:00:10,000 --> 00:00:12,500
        Hold the line, reinforcements are coming!
        """
        let cues = SubtitleDocumentCodec.parse(incompleteSrt)
        XCTAssertEqual(cues.count, 4)
        XCTAssertEqual(SubtitleDocumentCodec.activeCue(in: cues, at: 2_000)?.text, "We need to leave before dawn.")

        let report = AiSubtitleRefinementService.analyzeCompleteness(cues: cues, videoDurationMs: 2_400_000)
        XCTAssertTrue(report.isIncomplete)
        XCTAssertTrue(report.issues.contains(.untranslatedForeign))
        XCTAssertTrue(report.issues.contains(.corruptedEncoding))
        XCTAssertTrue(report.issues.contains(.truncatedEnding))

        // 8B. Configure mock AI endpoint and verify both `.overwriteIncomplete` and `.replaceMatched`
        V6MockURLProtocol.setHandler { request in
            let bodyData = V6MockURLProtocol.readBody(from: request)
            var promptCombined = String(decoding: bodyData, as: UTF8.self)
            if let reqObj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
               let messages = reqObj["messages"] as? [[String: Any]]
            {
                let contents = messages.compactMap { $0["content"] as? String }
                promptCombined += "\n" + contents.joined(separator: "\n")
            }
            let items: [[String: Any]]
            if promptCombined.contains("已经安全到达基地了") {
                // Full replaceMatched mode
                items = [
                    ["i": 0, "t": "我们必须在黎明前撤离。"],
                    ["i": 1, "t": "信号中断，请重复！"],
                    ["i": 2, "t": "全员已安全抵达基地。"],
                    ["i": 3, "t": "守住防线，援军马上就到！"],
                ]
            } else {
                // overwriteIncomplete mode (skips already-Chinese cue 2!)
                items = [
                    ["i": 0, "t": "我们必须在黎明前撤离。"],
                    ["i": 1, "t": "信号中断，请重复！"],
                    ["i": 3, "t": "守住防线，援军马上就到！"],
                ]
            }
            let payload = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data()
            let contentStr = String(decoding: payload, as: UTF8.self)
            return V6MockHttpReply.json([
                "choices": [[
                    "message": ["content": contentStr],
                ]],
                "usage": ["prompt_tokens": 50, "completion_tokens": 40],
            ])
        }

        let storage = IOSStorageManager(
            storageDirectory: tempRoot.appendingPathComponent("v6_ai_sub", isDirectory: true),
            keychain: InMemoryKeychainStore()
        )
        storage.saveAiConfig(
            AiConfig(
                enabled: true,
                authMode: .apiKey,
                protocolType: .openaiCompatible,
                baseUrl: "https://ai.marco.test/v1",
                model: "gpt-4o-mini",
                fastModel: "gpt-4o-mini",
                subtitleTranslateEnabled: true,
                subtitleRefinementMode: .overwriteIncomplete,
                subtitleDisplayStyle: .bilingualZhTop,
                autoOverwriteIncompleteSubtitles: true
            )
        )
        try storage.setAiSecret("sk-v6-test-unit")

        let aiService = AiService(storage: storage, session: makeMockSession())
        let privKey = Curve25519.Signing.PrivateKey()
        let pubHex = privKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
        aiService.labPasscodePublicKeyHex = pubHex
        let labToken = try AiLabPasscodeVerifier.signForTesting(
            payload: ["v": 1, "tag": "v6-unit", "plat": "ios"],
            privateKey: privKey
        )
        _ = try aiService.saveLabPasscode(labToken, publicKeyHex: pubHex)
        let refiner = AiSubtitleRefinementService(aiService: aiService)

        // Mode 1: Direct overwrite incomplete cues
        let overwriteRes = try await refiner.refineSubtitleDocument(
            rawSubtitle: incompleteSrt,
            workTitle: "星际地平线",
            mode: .overwriteIncomplete,
            style: .chineseOnly,
            videoDurationMs: 2_400_000,
            isPrivateSpace: false
        )
        XCTAssertTrue(overwriteRes.overwroteIncomplete)
        XCTAssertEqual(overwriteRes.refinedCount, 3)
        XCTAssertEqual(overwriteRes.cues[0].translatedText, "我们必须在黎明前撤离。")
        XCTAssertEqual(overwriteRes.cues[1].translatedText, "信号中断，请重复！")
        XCTAssertNil(overwriteRes.cues[2].translatedText, "Already-complete Chinese cue stays intact in overwriteIncomplete mode")
        XCTAssertEqual(overwriteRes.cues[3].translatedText, "守住防线，援军马上就到！")
        XCTAssertTrue(overwriteRes.srtText.contains("我们必须在黎明前撤离。"))
        XCTAssertTrue(overwriteRes.webVttText.hasPrefix("WEBVTT"))

        // Mode 2: Replace matched subtitle completely with AI 精译 version
        let replaceRes = try await refiner.refineSubtitleDocument(
            rawSubtitle: incompleteSrt,
            workTitle: "星际地平线",
            mode: .replaceMatched,
            style: .bilingualZhTop,
            videoDurationMs: 2_400_000,
            isPrivateSpace: false
        )
        XCTAssertTrue(replaceRes.replacedOriginal)
        XCTAssertEqual(replaceRes.refinedCount, 4)
        XCTAssertEqual(replaceRes.cues[2].translatedText, "全员已安全抵达基地。")
        XCTAssertTrue(replaceRes.srtText.contains("我们必须在黎明前撤离。\nWe need to leave before dawn."))

        // Hard privacy fuse check
        do {
            _ = try await refiner.refineSubtitleDocument(
                rawSubtitle: incompleteSrt,
                workTitle: "星际地平线",
                mode: .replaceMatched,
                style: .chineseOnly,
                isPrivateSpace: true
            )
            XCTFail("Privacy space must hard-block AI subtitle refinement")
        } catch let err as MarcoError {
            if case .unsupported = err {
                // expected
            } else {
                XCTFail("Expected MarcoError.unsupported, got \(err)")
            }
        }
    }
}
