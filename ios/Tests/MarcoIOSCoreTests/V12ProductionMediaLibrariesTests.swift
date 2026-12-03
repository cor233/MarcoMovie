// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

// MARK: - Full-Body Loopback HTTP Test Server (GET / POST / PROPFIND)

private struct V12HttpReply: Sendable {
    let statusLine: String
    let headers: [String: String]
    let body: Data

    init(
        statusLine: String = "200 OK",
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusLine = statusLine
        self.headers = headers
        self.body = body
    }

    static func json(_ obj: Any, statusLine: String = "200 OK", headers: [String: String] = [:]) -> V12HttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        var merged = headers
        merged["Content-Type"] = "application/json; charset=utf-8"
        return V12HttpReply(statusLine: statusLine, headers: merged, body: data)
    }

    static func text(_ str: String, contentType: String = "text/plain; charset=utf-8", statusLine: String = "200 OK", headers: [String: String] = [:]) -> V12HttpReply {
        var merged = headers
        merged["Content-Type"] = contentType
        return V12HttpReply(statusLine: statusLine, headers: merged, body: Data(str.utf8))
    }
}

private struct V12RecordedHttpRequest: Sendable {
    let method: String
    let target: String
    let headers: [String: String]
    let body: Data
}

private final class V12LoopbackHttpServer: @unchecked Sendable {
    typealias Handler = @Sendable (V12RecordedHttpRequest) -> V12HttpReply

    private let queue = DispatchQueue(label: "com.pilipala.test.v12.http.loopback")
    private let lock = NSLock()
    private let handler: Handler
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var recorded: [V12RecordedHttpRequest] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    deinit {
        stop()
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let nwListener = try NWListener(using: params)

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let once = MarcoOnceFlag()
            nwListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.tryClaim() else { return }
                    if let p = nwListener.port?.rawValue, p > 0 {
                        cont.resume(returning: p)
                    } else {
                        cont.resume(throwing: MarcoError.networkFailure("V12 loopback server failed to bind"))
                    }
                case .failed(let err):
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: err)
                case .cancelled:
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: MarcoError.cancelled)
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            nwListener.start(queue: queue)
        }

        lock.lock()
        listener = nwListener
        lock.unlock()
        return boundPort
    }

    func stop() {
        lock.lock()
        let activeListener = listener
        listener = nil
        let activeConns = connections
        connections.removeAll()
        lock.unlock()
        for c in activeConns { c.cancel() }
        activeListener?.cancel()
    }

    func snapshotRequests() -> [V12RecordedHttpRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: queue)
        receive(connection: connection, buffer: Data())
    }

    private func receive(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var next = buffer
            if let data = data, !data.isEmpty {
                next.append(data)
            }
            let delimiter = Data("\r\n\r\n".utf8)
            if let range = next.range(of: delimiter) {
                let headerBytes = next.subdata(in: 0..<range.lowerBound)
                let bodySoFar = next.subdata(in: range.upperBound..<next.count)
                let headerText = String(decoding: headerBytes, as: UTF8.self)
                let lines = headerText.components(separatedBy: "\r\n")
                var reqHeaders: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    reqHeaders[k] = v
                }
                let expectedLen = Int(reqHeaders["content-length"] ?? "") ?? 0
                if bodySoFar.count >= expectedLen || isComplete {
                    let exactBody = expectedLen > 0 ? Data(bodySoFar.prefix(expectedLen)) : bodySoFar
                    self.respond(lines: lines, headers: reqHeaders, body: exactBody, connection: connection)
                    return
                }
            }
            if isComplete || next.count > 2 * 1024 * 1024 {
                connection.cancel()
                return
            }
            self.receive(connection: connection, buffer: next)
        }
    }

    private func respond(
        lines: [String],
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) {
        let parts = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: true)
        let method = parts.count >= 1 ? String(parts[0]).uppercased() : "GET"
        let target = parts.count >= 2 ? String(parts[1]) : "/"
        let req = V12RecordedHttpRequest(method: method, target: target, headers: headers, body: body)

        lock.lock()
        recorded.append(req)
        lock.unlock()

        let reply = handler(req)
        var respLines = ["HTTP/1.1 \(reply.statusLine)"]
        var hasLen = false
        for (k, v) in reply.headers {
            if k.lowercased() == "content-length" { hasLen = true }
            respLines.append("\(k): \(v)")
        }
        if !hasLen {
            respLines.append("Content-Length: \(reply.body.count)")
        }
        respLines.append("Connection: close")
        respLines.append("")
        respLines.append("")

        var wire = Data(respLines.joined(separator: "\r\n").utf8)
        if method != "HEAD" && !reply.body.isEmpty {
            wire.append(reply.body)
        }
        connection.send(content: wire, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

// MARK: - Minimal Loopback SMB 2.1 Test Server (Negotiate / SessionSetup / TreeConnect / Create / Read / Close)

private final class V12LoopbackSmb2Server: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.pilipala.test.v12.smb2.loopback")
    private let lock = NSLock()
    private let filePayload: Data
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var readChunkRequests: [(offset: UInt64, length: Int, creditCharge: UInt16)] = []

    init(filePayload: Data) {
        self.filePayload = filePayload
    }

    deinit {
        stop()
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let nwListener = try NWListener(using: params)
        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let once = MarcoOnceFlag()
            nwListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.tryClaim() else { return }
                    if let p = nwListener.port?.rawValue, p > 0 {
                        cont.resume(returning: p)
                    } else {
                        cont.resume(throwing: MarcoError.networkFailure("Mock SMB2 server bind failed"))
                    }
                case .failed(let err):
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: err)
                case .cancelled:
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: MarcoError.cancelled)
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            nwListener.start(queue: queue)
        }
        lock.lock()
        listener = nwListener
        lock.unlock()
        return boundPort
    }

    func stop() {
        lock.lock()
        let activeListener = listener
        listener = nil
        let activeConns = connections
        connections.removeAll()
        lock.unlock()
        for c in activeConns { c.cancel() }
        activeListener?.cancel()
    }

    func snapshotReads() -> [(offset: UInt64, length: Int, creditCharge: UInt16)] {
        lock.lock()
        defer { lock.unlock() }
        return readChunkRequests
    }

    private func accept(_ conn: NWConnection) {
        lock.lock()
        connections.append(conn)
        lock.unlock()
        conn.start(queue: queue)
        readNextFrame(conn: conn, buffer: Data())
    }

    private func readNextFrame(conn: NWConnection, buffer: Data) {
        if buffer.count >= 4 {
            let packetLen = (Int(buffer[1]) << 16) | (Int(buffer[2]) << 8) | Int(buffer[3])
            if buffer.count >= 4 + packetLen {
                let pkt = buffer.subdata(in: 4..<(4 + packetLen))
                let rem = buffer.subdata(in: (4 + packetLen)..<buffer.count)
                let replyPkt = handlePacket(pkt)
                var framed = Data(count: 4 + replyPkt.count)
                framed[0] = 0x00
                framed[1] = UInt8((replyPkt.count >> 16) & 0xFF)
                framed[2] = UInt8((replyPkt.count >> 8) & 0xFF)
                framed[3] = UInt8(replyPkt.count & 0xFF)
                framed.replaceSubrange(4..<(4 + replyPkt.count), with: replyPkt)
                conn.send(content: framed, completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        conn.cancel()
                        return
                    }
                    self?.readNextFrame(conn: conn, buffer: rem)
                })
                return
            }
        }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, err in
            guard let self = self, err == nil else {
                conn.cancel()
                return
            }
            var next = buffer
            if let data = data, !data.isEmpty {
                next.append(data)
            }
            if isComplete && next.count < 4 {
                conn.cancel()
                return
            }
            self.readNextFrame(conn: conn, buffer: next)
        }
    }

    private func handlePacket(_ pkt: Data) -> Data {
        guard pkt.count >= 64 else { return Data() }
        let creditCharge = Self.u16(pkt, 6)
        let cmd = Self.u16(pkt, 12)
        let msgId = Self.u64(pkt, 24)
        let body = pkt.subdata(in: 64..<pkt.count)

        var status: UInt32 = 0
        var treeId: UInt32 = 1
        let sessionId: UInt64 = 0x1000_0000_0000_0001
        var respBody = Data()

        switch cmd {
        case 0x0000: // NEGOTIATE -> reply dialect 0x0210 & MaxReadSize 262144
            respBody = Data(count: 64)
            Self.putU16(&respBody, 0, 65)
            Self.putU16(&respBody, 4, 0x0210)
            Self.putU32(&respBody, 32, 262_144)
        case 0x0001: // SESSION_SETUP -> immediate STATUS_SUCCESS
            respBody = Data(count: 8)
            Self.putU16(&respBody, 0, 9)
        case 0x0003: // TREE_CONNECT
            treeId = 7
            respBody = Data(count: 16)
            Self.putU16(&respBody, 0, 16)
        case 0x0005: // CREATE -> EndOfFile at 48, FileId at 64..80
            respBody = Data(count: 88)
            Self.putU16(&respBody, 0, 89)
            Self.putU64(&respBody, 48, UInt64(filePayload.count))
            for i in 0..<16 { respBody[64 + i] = UInt8(0xA0 + i) }
        case 0x0008: // READ
            let reqLen = body.count >= 8 ? Int(Self.u32(body, 4)) : 0
            let reqOff = body.count >= 16 ? Self.u64(body, 8) : 0
            lock.lock()
            readChunkRequests.append((reqOff, reqLen, creditCharge))
            lock.unlock()
            if Int(reqOff) >= filePayload.count {
                status = 0xC000_0011 // STATUS_END_OF_FILE
                respBody = Data(count: 16)
                Self.putU16(&respBody, 0, 17)
            } else {
                let start = Int(reqOff)
                let end = min(filePayload.count, start + max(0, reqLen))
                let slice = filePayload.subdata(in: start..<end)
                respBody = Data(count: 16 + slice.count)
                Self.putU16(&respBody, 0, 17)
                respBody[2] = 80 // 64 + 16
                Self.putU32(&respBody, 4, UInt32(slice.count))
                respBody.replaceSubrange(16..<(16 + slice.count), with: slice)
            }
        case 0x0006: // CLOSE
            respBody = Data(count: 60)
            Self.putU16(&respBody, 0, 60)
        default:
            respBody = Data(count: 8)
        }

        var hdr = Data(count: 64)
        hdr[0] = 0xFE; hdr[1] = 0x53; hdr[2] = 0x4D; hdr[3] = 0x42
        Self.putU16(&hdr, 4, 64)
        Self.putU16(&hdr, 6, max(1, creditCharge))
        Self.putU32(&hdr, 8, status)
        Self.putU16(&hdr, 12, cmd)
        Self.putU16(&hdr, 14, 64)
        Self.putU32(&hdr, 16, 1) // SMB2_FLAGS_SERVER_TO_REDIR
        Self.putU64(&hdr, 24, msgId)
        Self.putU32(&hdr, 36, treeId)
        Self.putU64(&hdr, 40, sessionId)
        hdr.append(respBody)
        return hdr
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func u64(_ d: Data, _ o: Int) -> UInt64 {
        UInt64(u32(d, o)) | (UInt64(u32(d, o + 4)) << 32)
    }

    private static func putU16(_ d: inout Data, _ o: Int, _ v: UInt16) {
        d[o] = UInt8(v & 0xFF); d[o + 1] = UInt8((v >> 8) & 0xFF)
    }

    private static func putU32(_ d: inout Data, _ o: Int, _ v: UInt32) {
        d[o] = UInt8(v & 0xFF)
        d[o + 1] = UInt8((v >> 8) & 0xFF)
        d[o + 2] = UInt8((v >> 16) & 0xFF)
        d[o + 3] = UInt8((v >> 24) & 0xFF)
    }

    private static func putU64(_ d: inout Data, _ o: Int, _ v: UInt64) {
        putU32(&d, o, UInt32(v & 0xFFFF_FFFF))
        putU32(&d, o + 4, UInt32((v >> 32) & 0xFFFF_FFFF))
    }
}

// MARK: - Plex Discovery URLProtocol Stub (Zero Literal External URLs)

private final class V12PlexCloudStubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let fn = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (code, data) = fn(request)
        let resp = HTTPURLResponse(
            url: url,
            statusCode: code,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json; charset=utf-8"]
        )!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - V12 Production Media Libraries Test Suite

final class V12ProductionMediaLibrariesTests: XCTestCase {
    private func makeTempStorage() -> (IOSStorageManager, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco-v12-media-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storage = IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
        return (storage, dir)
    }

    // MARK: 1. Emby / Jellyfin Smart Address, Redirect-Safe Auth, Views, >200 Episodes, PlaybackInfo (STRM / DirectStream / Transcode / Subtitles) & Reporter

    func testEmbyAddressParsingAndComposition() throws {
        let spec1 = ExternalMediaLibraryDispatcher.parseEmbyAddress(
            "https://emby.home.test:8443/emby/web/index.html#!/home",
            defaultHttps: false
        )
        XCTAssertTrue(spec1.useHttps)
        XCTAssertEqual(spec1.host, "emby.home.test")
        XCTAssertEqual(spec1.port, 8443)
        XCTAssertEqual(spec1.path, "/emby")

        // Full-width punctuation resilience
        let spec2 = ExternalMediaLibraryDispatcher.parseEmbyAddress(
            "http：//jellyfin.home.test：8096／jellyfin／web／index.html",
            defaultHttps: false
        )
        XCTAssertFalse(spec2.useHttps)
        XCTAssertEqual(spec2.host, "jellyfin.home.test")
        XCTAssertEqual(spec2.port, 8096)
        XCTAssertEqual(spec2.path, "/jellyfin")

        let composed = try ExternalMediaLibraryDispatcher.composeEmbyAddress(
            useHttps: true,
            host: "emby.home.test",
            port: "8443",
            path: "emby"
        )
        XCTAssertEqual(composed, "https://emby.home.test:8443/emby")
    }

    func testEmbyAuthSubpathProbeRedirectPlaybackInfoAndReporter() async throws {
        let (storage, tempDir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lock = NSLock()
        var recordedSessionPosts: [(path: String, payload: [String: Any])] = []

        let server = V12LoopbackHttpServer { req in
            let path = req.target.split(separator: "?").first.map(String.init) ?? req.target
            let query = req.target.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""

            // 1. Subpath probe: root /Users/AuthenticateByName returns 404, /emby/... redirects 307 to /emby/...?redirected=1
            if req.method == "POST" && path == "/Users/AuthenticateByName" {
                return V12HttpReply.text("Not Found", statusLine: "404 Not Found")
            }
            if req.method == "POST" && path == "/emby/Users/AuthenticateByName" && query.isEmpty {
                return V12HttpReply(
                    statusLine: "307 Temporary Redirect",
                    headers: ["Location": "/emby/Users/AuthenticateByName?redirected=1"]
                )
            }
            if req.method == "POST" && path == "/emby/Users/AuthenticateByName" && query == "redirected=1" {
                // Verify POST body and X-Emby-Authorization survived the 307 redirect!
                let bodyObj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
                let user = bodyObj?["Username"] as? String ?? ""
                let authHdr = req.headers["x-emby-authorization"] ?? ""
                guard user == "cinema_user", authHdr.contains("DeviceId=") else {
                    return V12HttpReply.text("Bad Auth", statusLine: "401 Unauthorized")
                }
                return V12HttpReply.json([
                    "AccessToken": "emby_v12_secret_token",
                    "User": ["Id": "u_v12_01", "Name": "cinema_user"],
                    "ServerId": "srv_v12",
                    "ServerName": "家庭影院 Emby",
                ])
            }
            if path == "/emby/System/Info/Public" {
                return V12HttpReply.json(["ServerName": "家庭影院 Emby"])
            }

            // 2. Views + Resume + Latest
            if path == "/emby/Users/u_v12_01/Views" {
                return V12HttpReply.json([
                    "Items": [
                        ["Id": "lib_movies", "Name": "4K 电影", "CollectionType": "movies"],
                        ["Id": "lib_tv", "Name": "精选剧集", "CollectionType": "tvshows"],
                        ["Id": "lib_music", "Name": "无损音乐", "CollectionType": "music"],
                    ]
                ])
            }
            if path == "/emby/Users/u_v12_01/Items/Resume" {
                return V12HttpReply.json([
                    "Items": [
                        ["Id": "mov_strm_1", "Name": "星际穿越 STRM", "Type": "Movie", "ProductionYear": 2014]
                    ]
                ])
            }
            if path == "/emby/Users/u_v12_01/Items/Latest" {
                return V12HttpReply.json([
                    ["Id": "mov_direct_2", "Name": "银翼杀手2049", "Type": "Movie", "ProductionYear": 2017]
                ])
            }

            // 3. Movie detail with multi-version MediaSources & full metadata
            if path == "/emby/Users/u_v12_01/Items/mov_direct_2" {
                return V12HttpReply.json([
                    "Id": "mov_direct_2",
                    "Name": "银翼杀手2049",
                    "Type": "Movie",
                    "Overview": "新代银翼杀手 K 揭开尘封三十年的秘密。",
                    "ProductionYear": 2017,
                    "CommunityRating": 8.5,
                    "Genres": ["科幻", "悬疑"],
                    "People": [
                        ["Name": "丹尼斯·维伦纽瓦", "Type": "Director"],
                        ["Name": "瑞恩·高斯林", "Type": "Actor"],
                    ],
                    "UserData": ["PlaybackPositionTicks": 120_000_0000],
                    "MediaSources": [
                        ["Id": "ms_4k", "Name": "4K DoVi Remux", "Container": "mkv", "Bitrate": 65_000_000],
                        ["Id": "ms_1080", "Name": "1080p WebDL", "Container": "mp4", "Bitrate": 8_000_000],
                    ],
                ])
            }

            // 4. Series detail + >200 paginated episodes (200 + 35 = 235 episodes)
            if path == "/emby/Users/u_v12_01/Items/series_long" {
                return V12HttpReply.json([
                    "Id": "series_long",
                    "Name": "超长番剧",
                    "Type": "Series",
                    "ProductionYear": 2020,
                    "Overview": "235 集长篇连载测试",
                ])
            }
            if path == "/emby/Shows/series_long/Episodes" {
                let startIdx: Int = {
                    for kv in query.split(separator: "&") {
                        let p = kv.split(separator: "=", maxSplits: 1)
                        if p.count == 2 && p[0].lowercased() == "startindex" {
                            return Int(p[1]) ?? 0
                        }
                    }
                    return 0
                }()
                let total = 235
                let end = min(total, startIdx + 200)
                var items: [[String: Any]] = []
                if startIdx < end {
                    for idx in startIdx..<end {
                        let epNum = idx + 1
                        items.append([
                            "Id": "ep_\(epNum)",
                            "Name": "第\(epNum)话",
                            "IndexNumber": epNum,
                            "ParentIndexNumber": 1,
                            "SeasonName": "第1季",
                        ])
                    }
                }
                return V12HttpReply.json(["Items": items, "TotalRecordCount": total])
            }

            // 5. PlaybackInfo: STRM (external URL + RequiredHttpHeaders, MUST NOT leak X-Emby-Token!)
            if req.method == "POST" && path == "/emby/Items/mov_strm_1/PlaybackInfo" {
                return V12HttpReply.json([
                    "PlaySessionId": "ps_strm_001",
                    "MediaSources": [
                        [
                            "Id": "ms_strm_1",
                            "Protocol": "Http",
                            "Path": "https://cdn-cloud.example/strm/interstellar.mkv",
                            "Container": "mkv",
                            "SupportsDirectPlay": true,
                            "SupportsDirectStream": true,
                            "RequiredHttpHeaders": [
                                "Referer": "https://cdn-cloud.example/",
                                "User-Agent": "MarcoSTRM/1.0",
                            ],
                        ]
                    ],
                ])
            }

            // 6. PlaybackInfo: DirectStream MKV + TrueHD + External ASS/SRT subtitles
            if req.method == "POST" && path == "/emby/Items/mov_direct_2/PlaybackInfo" {
                return V12HttpReply.json([
                    "PlaySessionId": "ps_direct_002",
                    "MediaSources": [
                        [
                            "Id": "ms_4k",
                            "Protocol": "File",
                            "Container": "mkv",
                            "SupportsDirectPlay": false,
                            "SupportsDirectStream": true,
                            "MediaStreams": [
                                ["Type": "Video", "Index": 0, "Codec": "hevc"],
                                ["Type": "Audio", "Index": 1, "Codec": "truehd"],
                                [
                                    "Type": "Subtitle",
                                    "Index": 2,
                                    "Codec": "ass",
                                    "Language": "chi",
                                    "DisplayTitle": "简体特效 ASS",
                                    "IsExternal": true,
                                    "DeliveryUrl": "/Videos/mov_direct_2/ms_4k/Subtitles/2/0/Stream.ass",
                                ],
                                [
                                    "Type": "Subtitle",
                                    "Index": 3,
                                    "Codec": "srt",
                                    "Language": "eng",
                                    "DisplayTitle": "English SRT",
                                    "IsExternal": true,
                                    "DeliveryUrl": "/Videos/mov_direct_2/ms_4k/Subtitles/3/0/Stream.srt",
                                ],
                            ],
                        ]
                    ],
                ])
            }

            // 7. PlaybackInfo: TranscodingUrl HLS fallback when DirectStream unsupported
            if req.method == "POST" && path == "/emby/Items/mov_transcode_3/PlaybackInfo" {
                return V12HttpReply.json([
                    "PlaySessionId": "ps_transcode_003",
                    "MediaSources": [
                        [
                            "Id": "ms_tc",
                            "Protocol": "File",
                            "Container": "mkv",
                            "SupportsDirectPlay": false,
                            "SupportsDirectStream": false,
                            "SupportsTranscoding": true,
                            "TranscodingUrl": "/videos/mov_transcode_3/master.m3u8?PlaySessionId=ps_transcode_003&MediaSourceId=ms_tc",
                        ]
                    ],
                ])
            }

            // 8. Playback Reporter endpoints
            if req.method == "POST" && path.hasPrefix("/emby/Sessions/Playing") {
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                lock.lock()
                recordedSessionPosts.append((path, obj))
                lock.unlock()
                return V12HttpReply(statusLine: "204 No Content")
            }

            return V12HttpReply.text("Not Found: \(path)", statusLine: "404 Not Found")
        }

        let port = try await server.start()
        defer { server.stop() }

        let rootBase = "http://127.0.0.1:\(port)"
        let deviceId = storage.embyDeviceId()
        XCTAssertFalse(deviceId.isEmpty)
        XCTAssertEqual(storage.embyDeviceId(), deviceId, "embyDeviceId must remain stable across reads")

        // Authenticate via root URL -> must probe /emby, survive 307 redirect with POST body & auth header intact!
        let auth = try await ExternalMediaLibraryDispatcher.authenticateEmbyOrJellyfin(
            baseUrl: rootBase,
            username: "cinema_user",
            password: "secret_password",
            isJellyfin: false,
            deviceId: deviceId
        )
        XCTAssertEqual(auth.userId, "u_v12_01")
        XCTAssertEqual(auth.accessToken, "emby_v12_secret_token")
        XCTAssertEqual(auth.serverName, "家庭影院 Emby")
        XCTAssertEqual(auth.resolvedBaseUrl, "\(rootBase)/emby")

        let embyAcc = EmbyAccount(
            key: "v12_emby",
            label: auth.serverName ?? "Emby",
            baseUrl: auth.resolvedBaseUrl,
            username: "cinema_user",
            userId: auth.userId,
            accessToken: "",
            deviceId: deviceId
        )
        storage.upsertEmbyAccount(embyAcc)
        storage.setEmbyAccessToken(auth.accessToken, forAccountId: embyAcc.id)

        let site = CmsSite(
            key: "emby_v12_emby",
            name: "家庭影院 Emby",
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.embyPrefix)v12_emby"
        )

        // Home: Resume + Latest + video-only Views (music excluded)
        let home = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: .shared)
        XCTAssertTrue(home.categories.contains(where: { $0.name == "继续观看" }))
        XCTAssertTrue(home.categories.contains(where: { $0.name == "最近添加" }))
        XCTAssertTrue(home.categories.contains(where: { $0.id == "lib_movies" }))
        XCTAssertFalse(home.categories.contains(where: { $0.id == "lib_music" }), "Music library must be filtered out")

        // Detail (Movie): metadata + multi-version lines
        let movieDetail = try await ExternalMediaLibraryDispatcher.detail(
            site: site,
            fallback: CmsVideo(id: "mov_direct_2", title: "银翼杀手2049"),
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(movieDetail.director, "丹尼斯·维伦纽瓦")
        XCTAssertTrue(movieDetail.actor.contains("瑞恩·高斯林"))
        XCTAssertEqual(movieDetail.doubanScore ?? 0, 8.5, accuracy: 0.01)
        XCTAssertEqual(movieDetail.lines.count, 2, "Multi-version MediaSources must map to 2 switchable lines")
        XCTAssertTrue(movieDetail.lines[0].name.contains("4K DoVi Remux"))
        XCTAssertTrue(movieDetail.lines[1].name.contains("1080p WebDL"))

        // Detail (Series): >200 paginated episodes (235 total)
        let seriesDetail = try await ExternalMediaLibraryDispatcher.detail(
            site: site,
            fallback: CmsVideo(id: "series_long", title: "超长番剧"),
            storage: storage,
            session: .shared
        )
        let totalEpisodes = seriesDetail.lines.reduce(0) { $0 + $1.episodes.count }
        XCTAssertEqual(totalEpisodes, 235, "Emby series episode paging must load all >200 episodes")

        // Resolve (a) STRM: external URL + RequiredHttpHeaders, ZERO X-Emby-Token leak!
        let strmResolved = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "STRM", url: "mmemby://play?key=v12_emby&id=mov_strm_1&source=ms_strm_1"),
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(strmResolved.url, "https://cdn-cloud.example/strm/interstellar.mkv")
        XCTAssertEqual(strmResolved.headers["Referer"], "https://cdn-cloud.example/")
        XCTAssertEqual(strmResolved.headers["User-Agent"], "MarcoSTRM/1.0")
        XCTAssertNil(strmResolved.headers["X-Emby-Token"], "STRM third-party URL must NEVER leak X-Emby-Token")
        XCTAssertNil(strmResolved.headers["X-Emby-Authorization"], "STRM third-party URL must NEVER leak X-Emby-Authorization")

        // Resolve (b) DirectStream: real container suffix + codec hints + external ASS/SRT subtitles + session metadata
        let directResolved = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "4K DoVi Remux", url: "mmemby://play?key=v12_emby&id=mov_direct_2&source=ms_4k"),
            storage: storage,
            session: .shared
        )
        XCTAssertTrue(directResolved.url.contains("/emby/Videos/mov_direct_2/stream.mkv?"), "DirectStream URL must include real container extension")
        XCTAssertTrue(directResolved.url.contains("Static=true"))
        XCTAssertTrue(directResolved.url.contains("MediaSourceId=ms_4k"))
        XCTAssertTrue(directResolved.url.contains("PlaySessionId=ps_direct_002"))
        XCTAssertEqual(directResolved.containerHint, "mkv")
        XCTAssertEqual(directResolved.audioCodecHint, "truehd")
        XCTAssertEqual(directResolved.externalSubtitles.count, 2)
        XCTAssertTrue(directResolved.subtitleUrls.contains(where: { $0.contains("Stream.ass") }))
        XCTAssertTrue(directResolved.subtitleUrls.contains(where: { $0.contains("Stream.srt") }))
        XCTAssertEqual(directResolved.embyPlaybackSession?.playSessionId, "ps_direct_002")

        // Resolve (c) Transcode HLS fallback
        let tcResolved = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "Emby", url: "mmemby://play?key=v12_emby&id=mov_transcode_3"),
            storage: storage,
            session: .shared
        )
        XCTAssertTrue(tcResolved.url.contains("/emby/videos/mov_transcode_3/master.m3u8"))
        XCTAssertEqual(tcResolved.embyPlaybackSession?.playMethod, "Transcode")

        // EmbyPlaybackReporter: Playing -> Progress -> Stopped
        let meta = try XCTUnwrap(directResolved.embyPlaybackSession)
        let reporter = EmbyPlaybackReporter(metadata: meta, minProgressIntervalMs: 0)
        await reporter.reportStart(positionMs: 1_500, isPaused: false)
        await reporter.reportProgress(positionMs: 42_000, isPaused: false, eventName: "Seek", force: true)
        await reporter.reportStop(positionMs: 45_000)

        lock.lock()
        let posts = recordedSessionPosts
        lock.unlock()
        XCTAssertEqual(posts.map(\.path), [
            "/emby/Sessions/Playing",
            "/emby/Sessions/Playing/Progress",
            "/emby/Sessions/Playing/Stopped",
        ])
        XCTAssertEqual((posts[1].payload["PositionTicks"] as? NSNumber)?.int64Value, 420_000_000)
        XCTAssertEqual(posts[1].payload["EventName"] as? String, "Seek")
        XCTAssertEqual((posts[2].payload["PositionTicks"] as? NSNumber)?.int64Value, 450_000_000)
    }

    // MARK: 2. Plex Account Discovery, Video Section Filtering, Pagination, Subtitles & Universal Transcode

    func testPlexDiscoverySectionFilteringPaginationSubtitlesAndTranscode() async throws {
        let (storage, tempDir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Stub Plex cloud sign-in + /api/v2/resources via custom URLProtocol
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V12PlexCloudStubProtocol.self]
        let stubSession = URLSession(configuration: cfg)
        defer { V12PlexCloudStubProtocol.handler = nil }

        V12PlexCloudStubProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/users/sign_in.json" {
                let data = (try? JSONSerialization.data(withJSONObject: [
                    "user": ["authToken": "plex_cloud_tok_999"]
                ])) ?? Data()
                return (201, data)
            }
            if path == "/api/v2/resources" {
                let payload: [[String: Any]] = [
                    [
                        "name": "Home NAS Plex",
                        "provides": "server",
                        "clientIdentifier": "plex_srv_cid_1",
                        "accessToken": "plex_srv_tok_lan",
                        "owned": true,
                        "connections": [
                            ["uri": "https://relay.plex.example:443", "local": false, "relay": true, "protocol": "https"],
                            ["uri": "https://remote.plex.example:32400", "local": false, "relay": false, "protocol": "https"],
                            ["uri": "http://lan-plex.example:32400", "local": true, "relay": false, "protocol": "http"],
                        ],
                    ],
                    [
                        "name": "Ignored Client App",
                        "provides": "player",
                        "clientIdentifier": "client_only",
                        "connections": [],
                    ],
                ]
                let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
                return (200, data)
            }
            return (404, Data())
        }

        let clientId = storage.plexClientIdentifier()
        let cloudToken = try await ExternalMediaLibraryDispatcher.authenticatePlexAccount(
            username: "plex_user@example.test",
            password: "plex_password",
            clientIdentifier: clientId,
            session: stubSession
        )
        XCTAssertEqual(cloudToken, "plex_cloud_tok_999")

        let discovered = try await ExternalMediaLibraryDispatcher.discoverPlexServers(
            authToken: cloudToken,
            clientIdentifier: clientId,
            session: stubSession
        )
        XCTAssertEqual(discovered.count, 1)
        XCTAssertEqual(discovered[0].name, "Home NAS Plex")
        XCTAssertEqual(discovered[0].bestUri, "http://lan-plex.example:32400", "LAN direct non-relay URI must be ranked #1")

        // Loopback Plex Media Server for sections, pagination, multi-version lines, subtitles & Universal Transcode
        let server = V12LoopbackHttpServer { req in
            let path = req.target.split(separator: "?").first.map(String.init) ?? req.target
            if path == "/library/sections" {
                return V12HttpReply.json([
                    "MediaContainer": [
                        "Directory": [
                            ["key": "1", "title": "院线电影", "type": "movie"],
                            ["key": "2", "title": "美剧合集", "type": "show"],
                            ["key": "3", "title": "音乐馆", "type": "artist"],
                            ["key": "4", "title": "家庭相册", "type": "photo"],
                        ]
                    ]
                ])
            }
            if path == "/library/recentlyAdded" {
                return V12HttpReply.json([
                    "MediaContainer": [
                        "totalSize": 1,
                        "Metadata": [
                            ["ratingKey": "501", "title": "沙丘2", "type": "movie", "year": 2024]
                        ],
                    ]
                ])
            }
            if path == "/library/sections/1/all" {
                let start = Int(req.headers["x-plex-container-start"] ?? "0") ?? 0
                let meta: [[String: Any]] = start == 0
                    ? [["ratingKey": "501", "title": "沙丘2", "type": "movie", "year": 2024]]
                    : [["ratingKey": "502", "title": "奥本海默", "type": "movie", "year": 2023]]
                return V12HttpReply.json([
                    "MediaContainer": [
                        "totalSize": 80,
                        "Metadata": meta,
                    ]
                ])
            }
            if path == "/library/metadata/501" {
                return V12HttpReply.json([
                    "MediaContainer": [
                        "Metadata": [
                            [
                                "ratingKey": "501",
                                "title": "沙丘2",
                                "type": "movie",
                                "year": 2024,
                                "summary": "保罗·厄崔迪与弗雷曼人同行。",
                                "Media": [
                                    [
                                        "videoResolution": "4k",
                                        "container": "mkv",
                                        "audioCodec": "truehd",
                                        "Part": [
                                            [
                                                "key": "/library/parts/9001/file.mkv",
                                                "Stream": [
                                                    [
                                                        "streamType": 3,
                                                        "codec": "ass",
                                                        "language": "Chinese",
                                                        "displayTitle": "简体中文 ASS",
                                                        "key": "/library/streams/9101.ass",
                                                    ]
                                                ],
                                            ]
                                        ],
                                    ],
                                    [
                                        "videoResolution": "1080",
                                        "container": "mp4",
                                        "audioCodec": "aac",
                                        "Part": [
                                            ["key": "/library/parts/9002/file.mp4"]
                                        ],
                                    ],
                                ],
                            ]
                        ]
                    ]
                ])
            }
            return V12HttpReply.text("Not Found", statusLine: "404 Not Found")
        }

        let port = try await server.start()
        defer { server.stop() }

        let plexAcc = MediaLibraryAccount(
            kind: .plex,
            key: "plex_v12",
            label: "Home NAS Plex",
            baseUrl: "http://127.0.0.1:\(port)",
            deviceId: clientId
        )
        storage.upsertMediaLibraryAccount(plexAcc)
        try storage.setMediaLibrarySecret("plex_tok_v12", for: plexAcc)

        let site = CmsSite(
            key: "plex_plex_v12",
            name: "Home NAS Plex",
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.plexPrefix)plex_v12"
        )

        let home = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: .shared)
        XCTAssertTrue(home.categories.contains(where: { $0.name == "最近添加" }))
        XCTAssertTrue(home.categories.contains(where: { $0.id == "1" }))
        XCTAssertTrue(home.categories.contains(where: { $0.id == "2" }))
        XCTAssertFalse(home.categories.contains(where: { $0.id == "3" }), "Plex music section must be excluded")
        XCTAssertFalse(home.categories.contains(where: { $0.id == "4" }), "Plex photo section must be excluded")

        let page2 = try await ExternalMediaLibraryDispatcher.list(
            site: site,
            categoryId: "1",
            query: "",
            page: 2,
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(page2.page, 2)
        XCTAssertGreaterThanOrEqual(page2.pageCount, 2, "Plex totalSize pagination must compute pageCount >= 2")
        XCTAssertEqual(page2.videos.first?.id, "502")

        let detail = try await ExternalMediaLibraryDispatcher.detail(
            site: site,
            fallback: CmsVideo(id: "501", title: "沙丘2"),
            storage: storage,
            session: .shared
        )
        XCTAssertGreaterThanOrEqual(detail.lines.count, 2, "Multi-version Plex Media entries must expose switchable lines")
        let firstEp = try XCTUnwrap(detail.lines.first?.episodes.first)
        XCTAssertTrue(firstEp.subtitleUrls.contains(where: { $0.contains("/library/streams/9101.ass") }))

        // Universal Transcode HLS URL resolution
        let transcodeResolved = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "Plex 转码", url: "mmplex://transcode?key=plex_v12&ratingKey=501&mediaIndex=0"),
            storage: storage,
            session: .shared
        )
        XCTAssertTrue(transcodeResolved.url.contains("/video/:/transcode/universal/start.m3u8"))
        XCTAssertTrue(transcodeResolved.url.contains("protocol=hls"))
        XCTAssertTrue(transcodeResolved.url.contains("X-Plex-Token=plex_tok_v12"))
    }

    // MARK: 3. WebDAV Strict 207 Rejection, Chinese Percent-Encoded Subpath, Sibling Subtitles & Detail Resume

    func testWebDavStrictPropfindChineseSubpathSubtitlesAndDetailResume() async throws {
        let (storage, tempDir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let server = V12LoopbackHttpServer { req in
            let path = req.target.split(separator: "?").first.map(String.init) ?? req.target
            if path.hasPrefix("/login-html") {
                return V12HttpReply.text("<html><body>Login Required</body></html>", contentType: "text/html", statusLine: "200 OK")
            }
            if req.method == "PROPFIND" && (path == "/dav/%E7%94%B5%E5%BD%B1/" || path == "/dav/%E7%94%B5%E5%BD%B1") {
                let xml = """
                <?xml version="1.0" encoding="utf-8"?>
                <D:multistatus xmlns:D="DAV:">
                  <D:response>
                    <D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
                    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
                  </D:response>
                  <D:response>
                    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E5%8A%A8%E4%BD%9C%E7%89%87/</D:href>
                    <D:propstat><D:prop>
                      <D:displayname>动作片</D:displayname>
                      <D:resourcetype><D:collection/></D:resourcetype>
                    </D:prop></D:propstat>
                  </D:response>
                  <D:response>
                    <D:href>/dav/%E7%94%B5%E5%BD%B1/Show.S01E10.mkv</D:href>
                    <D:propstat><D:prop>
                      <D:displayname>Show.S01E10.mkv</D:displayname>
                      <D:getcontentlength>1073741824</D:getcontentlength>
                      <D:resourcetype/>
                    </D:prop></D:propstat>
                  </D:response>
                  <D:response>
                    <D:href>/dav/%E7%94%B5%E5%BD%B1/Show.S01E02.mkv</D:href>
                    <D:propstat><D:prop>
                      <D:displayname>Show.S01E02.mkv</D:displayname>
                      <D:getcontentlength>536870912</D:getcontentlength>
                      <D:resourcetype/>
                    </D:prop></D:propstat>
                  </D:response>
                  <D:response>
                    <D:href>/dav/%E7%94%B5%E5%BD%B1/Show.S01E02.ass</D:href>
                    <D:propstat><D:prop>
                      <D:displayname>Show.S01E02.ass</D:displayname>
                      <D:resourcetype/>
                    </D:prop></D:propstat>
                  </D:response>
                </D:multistatus>
                """
                return V12HttpReply.text(xml, contentType: "application/xml; charset=utf-8", statusLine: "207 Multi-Status")
            }
            return V12HttpReply.text("Not Found: \(path)", statusLine: "404 Not Found")
        }

        let port = try await server.start()
        defer { server.stop() }

        // 1. HTML login page with HTTP 200 MUST be rejected!
        do {
            _ = try await ExternalMediaLibraryDispatcher.testConnectivity(
                kind: .webdav,
                hostUrl: "http://127.0.0.1:\(port)/login-html",
                username: "u",
                secret: "p"
            )
            XCTFail("WebDAV must reject HTTP 200 HTML login page")
        } catch {
            // Expected strict 207/<multistatus> rejection
        }

        // 2. Chinese percent-encoded subpath listing without double concatenation
        let davAcc = MediaLibraryAccount(
            kind: .webdav,
            key: "dav_cn",
            label: "中文 NAS WebDAV",
            baseUrl: "http://127.0.0.1:\(port)/dav",
            path: "/电影",
            username: "nas_user"
        )
        storage.upsertMediaLibraryAccount(davAcc)
        try storage.setMediaLibrarySecret("nas_pass", for: davAcc)
        let site = CmsSite(
            key: "webdav_dav_cn",
            name: "中文 NAS WebDAV",
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.webdavPrefix)dav_cn"
        )

        let home = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: .shared)
        let folder = home.listing.videos.first(where: { $0.tag == ExternalMediaLibraryDispatcher.folderTag })
        XCTAssertEqual(folder?.title, "动作片")
        XCTAssertFalse(folder?.id.contains("/dav/dav/") == true, "Subpath href must not double-concatenate /dav/")

        let videoItems = home.listing.videos.filter { $0.tag != ExternalMediaLibraryDispatcher.folderTag }
        XCTAssertEqual(videoItems.count, 2)
        // Natural sort: S01E02 before S01E10!
        XCTAssertTrue(videoItems[0].title.contains("S01E02"))
        XCTAssertTrue(videoItems[1].title.contains("S01E10"))

        // 3. Detail reconstruction for Favorites/History resume + natural episode grouping + sibling ASS pairing
        let detail = try await ExternalMediaLibraryDispatcher.detail(
            site: site,
            fallback: CmsVideo(id: videoItems[0].id, title: videoItems[0].title),
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(detail.lines.count, 1)
        XCTAssertEqual(detail.lines[0].episodes.count, 2, "Sibling videos in same directory must group as episodes")
        XCTAssertTrue(detail.lines[0].episodes[0].name.contains("S01E02"))
        XCTAssertTrue(detail.lines[0].episodes[1].name.contains("S01E10"))
        XCTAssertTrue(
            detail.lines[0].episodes[0].subtitleUrls.contains(where: { $0.contains("Show.S01E02.ass") }),
            "Sibling .ass subtitle must automatically pair with Show.S01E02.mkv"
        )
    }

    // MARK: 4. AList Strict Code, 401 Auto Re-Login, Search, Data.Header & /d/<path>?sign Fallback

    func testAListStrictCodeAuto401ReloginSearchAndHeaderForwarding() async throws {
        let (storage, tempDir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lock = NSLock()
        var loginCount = 0

        let server = V12LoopbackHttpServer { req in
            let path = req.target.split(separator: "?").first.map(String.init) ?? req.target
            let bodyObj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]

            if path == "/api/auth/login" {
                lock.lock()
                loginCount += 1
                lock.unlock()
                let pass = bodyObj["password"] as? String ?? ""
                if pass == "alist_pass_ok" {
                    return V12HttpReply.json(["code": 200, "message": "success", "data": ["token": "fresh_alist_token_v12"]])
                }
                return V12HttpReply.json(["code": 400, "message": "wrong password"])
            }

            if path == "/api/fs/list" {
                let auth = req.headers["authorization"] ?? ""
                if auth == "expired_token" {
                    return V12HttpReply.json(["code": 401, "message": "token is expired"])
                }
                if auth != "fresh_alist_token_v12" {
                    return V12HttpReply.json(["code": 403, "message": "forbidden"])
                }
                return V12HttpReply.json([
                    "code": 200,
                    "message": "success",
                    "data": [
                        "total": 2,
                        "content": [
                            ["name": "Episode01.mkv", "is_dir": false, "size": 500_000_000, "sign": "sig_ep1"],
                            ["name": "Episode02.mp4", "is_dir": false, "size": 400_000_000, "sign": "sig_ep2"],
                        ],
                    ],
                ])
            }

            if path == "/api/fs/search" {
                return V12HttpReply.json([
                    "code": 200,
                    "message": "success",
                    "data": [
                        "total": 1,
                        "content": [
                            ["parent": "/Movies", "name": "Dune.2024.mkv", "is_dir": false, "size": 900_000_000]
                        ],
                    ],
                ])
            }

            if path == "/api/fs/get" {
                let targetPath = bodyObj["path"] as? String ?? ""
                if targetPath.contains("Episode01.mkv") {
                    return V12HttpReply.json([
                        "code": 200,
                        "message": "success",
                        "data": [
                            "name": "Episode01.mkv",
                            "raw_url": "https://alist-upstream.example/video/ep1.mkv",
                            "header": [
                                "Referer": "https://alist-upstream.example/",
                                "User-Agent": "AListAgent/3.0",
                            ],
                        ],
                    ])
                }
                // Empty raw_url -> must fall back to /d/<path>?sign=...
                return V12HttpReply.json([
                    "code": 200,
                    "message": "success",
                    "data": [
                        "name": "Episode02.mp4",
                        "raw_url": "",
                        "sign": "sig_ep2",
                    ],
                ])
            }

            return V12HttpReply.json(["code": 404, "message": "not found"])
        }

        let port = try await server.start()
        defer { server.stop() }

        let alistAcc = MediaLibraryAccount(
            kind: .alist,
            key: "alist_v12",
            label: "我的 AList",
            baseUrl: "http://127.0.0.1:\(port)",
            path: "/",
            username: "admin",
            extra: ["dirPassword": "secret_folder_pwd"]
        )
        storage.upsertMediaLibraryAccount(alistAcc)
        try storage.setMediaLibrarySecret("expired_token", for: alistAcc)
        try storage.setMediaAListPassword("alist_pass_ok", forAccountId: alistAcc.key)

        let site = CmsSite(
            key: "alist_alist_v12",
            name: "我的 AList",
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.alistPrefix)alist_v12"
        )

        // 401 on expired_token MUST auto-relogin with persisted password and succeed!
        let home = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: .shared)
        XCTAssertEqual(home.listing.videos.count, 2)
        lock.lock()
        let relogins = loginCount
        lock.unlock()
        XCTAssertEqual(relogins, 1, "AList must auto re-login exactly once on code 401")
        XCTAssertEqual(storage.mediaLibrarySecret(for: alistAcc), "fresh_alist_token_v12")

        // Search via /api/fs/search
        let searchRes = try await ExternalMediaLibraryDispatcher.list(
            site: site,
            categoryId: "/",
            query: "Dune",
            page: 1,
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(searchRes.videos.count, 1)
        XCTAssertTrue(searchRes.videos[0].title.contains("Dune"))

        // Resolve with upstream data.header forwarding
        let res1 = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "Episode01", url: "mmalist://play?key=alist_v12&path=/Episode01.mkv"),
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(res1.url, "https://alist-upstream.example/video/ep1.mkv")
        XCTAssertEqual(res1.headers["Referer"], "https://alist-upstream.example/")
        XCTAssertEqual(res1.headers["User-Agent"], "AListAgent/3.0")

        // Resolve fallback to /d/<path>?sign=... when raw_url is empty
        let res2 = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: CmsEpisode(name: "Episode02", url: "mmalist://play?key=alist_v12&path=/Episode02.mp4"),
            storage: storage,
            session: .shared
        )
        XCTAssertTrue(res2.url.contains("/d/Episode02.mp4?sign=sig_ep2"))
    }

    // MARK: 5. SMB2 URI/UNC/DOMAIN Parsing & SmbIsoRangeReader + SMB 2.1 Pipelined Reads

    func testSmb2AddressParsingAndIsoRangeReader() async throws {
        let parsedUri = Smb2Client.parseAddress("smb://nas.local.test:1445/Media/4K/Movies", username: "WORKGROUP\\alice")
        XCTAssertEqual(parsedUri.host, "nas.local.test")
        XCTAssertEqual(parsedUri.port, 1445)
        XCTAssertEqual(parsedUri.share, "Media")
        XCTAssertEqual(parsedUri.subPath, "4K/Movies")
        XCTAssertEqual(parsedUri.domain, "WORKGROUP")
        XCTAssertEqual(parsedUri.username, "alice")

        let parsedUnc = Smb2Client.parseAddress("\\\\203.0.113.55\\Bluray\\HDR")
        XCTAssertEqual(parsedUnc.host, "203.0.113.55")
        XCTAssertEqual(parsedUnc.port, 445)
        XCTAssertEqual(parsedUnc.share, "Bluray")
        XCTAssertEqual(parsedUnc.subPath, "HDR")

        // Real TCP loopback test of SmbIsoRangeReader against mock SMB 2.1 server (320 KiB synthetic payload)
        var payload = Data(count: 320 * 1024)
        for i in 0..<payload.count {
            payload[i] = UInt8((i &* 31 &+ 17) & 0xFF)
        }
        let smbServer = V12LoopbackSmb2Server(filePayload: payload)
        let port = try await smbServer.start()
        defer { smbServer.stop() }

        let reader = SmbIsoRangeReader(
            host: "127.0.0.1",
            port: port,
            share: "Bluray",
            username: "guest",
            password: "",
            domain: "",
            relativePath: "Disc/Movie.iso"
        )
        let totalLen = try await reader.totalLength()
        XCTAssertEqual(totalLen, Int64(payload.count))

        let slice = try await reader.readAt(offset: 1024, length: 200 * 1024)
        XCTAssertEqual(slice, payload.subdata(in: 1024..<(1024 + 200 * 1024)))
        await reader.close()

        let reads = smbServer.snapshotReads()
        XCTAssertFalse(reads.isEmpty)
        XCTAssertGreaterThan(reads[0].length, 65_536, "SMB 2.1 dialect must negotiate >64 KiB read chunks with CreditCharge")
        XCTAssertGreaterThan(reads[0].creditCharge, 1)
    }

    // MARK: 6. Local Security-Scoped Multi-Video Import & Sibling Subtitle Pairing

    func testLocalSecurityScopedMultiVideoImportAndSiblingSubtitles() async throws {
        let (storage, tempDir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mediaDir = tempDir.appendingPathComponent("LocalMovies", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let v1 = mediaDir.appendingPathComponent("Cyberpunk.E01.mkv")
        let v2 = mediaDir.appendingPathComponent("Cyberpunk.E02.mp4")
        let sub1 = mediaDir.appendingPathComponent("Cyberpunk.E01.ass")
        try Data("FAKE_MKV_BYTES".utf8).write(to: v1)
        try Data("FAKE_MP4_BYTES".utf8).write(to: v2)
        try Data("[Script Info]\nTitle: Ep1".utf8).write(to: sub1)

        // Multi-video Security-Scoped Bookmark import
        let localAcc = storage.upsertLocalImportedFiles([v1, v2], isPrivate: false)
        XCTAssertEqual(localAcc.kind, .local)
        XCTAssertEqual(localAcc.extra["mode"], "files")

        let site = CmsSite(
            key: "local_\(localAcc.key)",
            name: localAcc.label,
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.localPrefix)\(localAcc.key)"
        )

        let home = try await ExternalMediaLibraryDispatcher.home(site: site, storage: storage, session: .shared)
        XCTAssertEqual(home.listing.videos.count, 2)

        let ep1Video = try XCTUnwrap(home.listing.videos.first(where: { $0.title.contains("E01") }))
        let detail = try await ExternalMediaLibraryDispatcher.detail(
            site: site,
            fallback: CmsVideo(id: ep1Video.id, title: ep1Video.title),
            storage: storage,
            session: .shared
        )
        XCTAssertEqual(detail.lines.first?.episodes.count, 2)
        let ep1ToResolve = try XCTUnwrap(detail.lines.first?.episodes.first(where: { $0.name.contains("E01") }))
        let resolved = try await ExternalMediaLibraryDispatcher.resolve(
            site: site,
            episode: ep1ToResolve,
            storage: storage,
            session: .shared
        )
        XCTAssertTrue(resolved.url.hasPrefix("file://"))
        XCTAssertTrue(
            resolved.subtitleUrls.contains(where: { $0.contains("Cyberpunk.E01.ass") }),
            "Local video playback must automatically pair sibling .ass subtitle"
        )
    }

    // MARK: 7. Decoder Auto-Routing & LocalHeaderProxyServer Media Auth + Cert Policy

    func testDecoderAutoRoutingAndLocalHeaderProxyMediaAuthPolicy() async throws {
        // MKV -> libmpv Metal HW
        let mkvRoute = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://nas.example/stream.mkv", containerHint: "mkv"),
            mpvAvailable: true
        )
        XCTAssertEqual(mkvRoute.tier, .mpvMetalHardware)

        // AVI / RMVB -> libmpv multi-core software
        let aviRoute = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://nas.example/classic.avi", containerHint: "avi"),
            mpvAvailable: true
        )
        XCTAssertEqual(aviRoute.tier, .mpvMultiCoreSoftware)

        // TrueHD / DTS / EAC3 -> libmpv Metal HW
        let dtsRoute = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://nas.example/movie.mp4", audioCodecHint: "truehd"),
            mpvAvailable: true
        )
        XCTAssertEqual(dtsRoute.tier, .mpvMetalHardware)

        // External ASS subtitle -> libmpv Metal HW
        let assRoute = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.example/movie.mp4",
                subtitleUrls: ["https://nas.example/movie.ass"]
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(assRoute.tier, .mpvMetalHardware)

        // Self-signed HTTPS standard MP4 -> AVPlayer proxy wash (so LocalHeaderProxyServer handles TLS trust)
        let certRoute = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://nas.example/movie.mp4",
                allowInvalidCert: true
            ),
            mpvAvailable: true
        )
        XCTAssertEqual(certRoute.tier, .avPlayerProxyWash)
        XCTAssertTrue(certRoute.requiresProxyWash)

        // NetdiskHeaderPolicy + LocalHeaderProxyServer: LAN HTTP WebDAV Basic Auth kept same-origin, stripped cross-origin!
        let lanOrigin = URL(string: "http://lan-dav.example:5005/video/movie.mp4")!
        let mediaPolicy = NetdiskHeaderPolicy(
            originUrl: lanOrigin,
            baseHeaders: [
                "Authorization": "Basic bmFzOnBhc3M=",
                "X-Emby-Token": "tok_secret_123",
                "User-Agent": "MarcoTest",
            ],
            allowSameOriginHttpCredentials: true
        )
        let sameOriginHdrs = mediaPolicy.headers(for: URL(string: "http://lan-dav.example:5005/video/chunk.mp4")!)
        XCTAssertEqual(sameOriginHdrs["Authorization"], "Basic bmFzOnBhc3M=")
        XCTAssertEqual(sameOriginHdrs["X-Emby-Token"], "tok_secret_123")

        let crossOriginHdrs = mediaPolicy.headers(for: URL(string: "https://cdn.other.example/chunk.mp4")!)
        XCTAssertNil(crossOriginHdrs["Authorization"], "Cross-origin redirect must strip Authorization")
        XCTAssertNil(crossOriginHdrs["X-Emby-Token"], "Cross-origin redirect must strip X-Emby-Token")

        // End-to-end loopback proxy stream verifies Authorization header reaches same-origin HTTP upstream
        let mediaBytes = Data(repeating: 0x5A, count: 4096)
        let upstream = V12LoopbackHttpServer { req in
            guard req.headers["authorization"] == "Basic dXNlcjpwYXNz" else {
                return V12HttpReply.text("Unauthorized", statusLine: "401 Unauthorized")
            }
            return V12HttpReply(
                statusLine: "200 OK",
                headers: ["Content-Type": "video/mp4", "Accept-Ranges": "bytes"],
                body: mediaBytes
            )
        }
        let upstreamPort = try await upstream.start()
        defer { upstream.stop() }

        let proxy = LocalHeaderProxyServer()
        defer { Task { await proxy.stop() } }
        let proxyUrl = try await proxy.registerStream(
            url: URL(string: "http://127.0.0.1:\(upstreamPort)/dav/clip.mp4")!,
            headers: ["Authorization": "Basic dXNlcjpwYXNz"],
            allowInvalidCert: true
        )
        let (fetched, resp) = try await URLSession.shared.marcoData(from: proxyUrl)
        XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(fetched, mediaBytes)
    }
}
