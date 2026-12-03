// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

private struct LoopbackHttpReply: Sendable {
    let statusLine: String
    let headers: [String: String]
    let body: Data
    let keepOpenAfterSend: Bool

    init(
        statusLine: String = "200 OK",
        headers: [String: String] = [:],
        body: Data = Data(),
        keepOpenAfterSend: Bool = false
    ) {
        self.statusLine = statusLine
        self.headers = headers
        self.body = body
        self.keepOpenAfterSend = keepOpenAfterSend
    }
}

private final class LoopbackHttpTestServer: @unchecked Sendable {
    typealias Handler = @Sendable (_ method: String, _ target: String, _ headers: [String: String]) -> LoopbackHttpReply

    private let queue = DispatchQueue(label: "com.pilipala.test.netdisk.loopback")
    private let lock = NSLock()
    private let handler: Handler
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var receivedRequests: [(method: String, target: String, headers: [String: String])] = []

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
                        cont.resume(throwing: MarcoError.networkFailure("Loopback test server failed to bind port"))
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
        for conn in activeConns {
            conn.cancel()
        }
        activeListener?.cancel()
    }

    func snapshotRequests() -> [(method: String, target: String, headers: [String: String])] {
        lock.lock()
        defer { lock.unlock() }
        return receivedRequests
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: queue)
        receiveHeaders(connection: connection, buffer: Data())
    }

    private func receiveHeaders(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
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
                let headerText = String(decoding: next.subdata(in: 0..<range.lowerBound), as: UTF8.self)
                self.respond(headerText: headerText, connection: connection)
                return
            }
            if isComplete || next.count > 65_536 {
                connection.cancel()
                return
            }
            self.receiveHeaders(connection: connection, buffer: next)
        }
    }

    private func respond(headerText: String, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: true)
        let method = parts.count >= 1 ? String(parts[0]).uppercased() : "GET"
        let target = parts.count >= 2 ? String(parts[1]) : "/"

        var reqHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            reqHeaders[k] = v
        }

        lock.lock()
        receivedRequests.append((method, target, reqHeaders))
        lock.unlock()

        let reply = handler(method, target, reqHeaders)
        var respLines = ["HTTP/1.1 \(reply.statusLine)"]
        var hasContentLength = false
        for (k, v) in reply.headers {
            if k.lowercased() == "content-length" { hasContentLength = true }
            respLines.append("\(k): \(v)")
        }
        if !hasContentLength {
            respLines.append("Content-Length: \(reply.body.count)")
        }
        respLines.append("Connection: close")
        respLines.append("")
        respLines.append("")

        var wire = Data(respLines.joined(separator: "\r\n").utf8)
        if method != "HEAD" && !reply.body.isEmpty {
            wire.append(reply.body)
        }
        if reply.keepOpenAfterSend {
            // Keep socket open after sending headers + tiny prefix to prove client cancels immediately on 200
            connection.send(content: wire, isComplete: false, completion: .contentProcessed { _ in })
        } else {
            connection.send(content: wire, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

final class NetdiskAndProxyTests: XCTestCase {
    func testNetdiskSessionValidatorAll5DrivesAndSecurityRejections() {
        // Valid credentials across all 5 netdisks
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "quark", credential: "__pus=valid_quark_session_01; __puus=valid_puus_01"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "uc", credential: "__pus=valid_uc_session_02; __puus=valid_uc_puus_02"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "baidu", credential: "BDUSS=abcdef1234567890; STOKEN=xyz"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "ali", credential: "a1b2c3d4e5f6g7h8i9j0k1l2"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "115", credential: "UID=12345_A1_17000; CID=abc123456; SEID=0123456789abcdef"))

        // Normalize ali token
        XCTAssertEqual(
            NetdiskSessionValidator.normalizeCredential(driveKey: "ali", rawCredential: "a1b2c3d4e5f6g7h8i9j0k1l2"),
            "ali_token=a1b2c3d4e5f6g7h8i9j0k1l2"
        )

        // Security rejections: CRLF injection, placeholder prefixes, missing required fields
        XCTAssertFalse(NetdiskSessionValidator.isUsable(driveKey: "quark", credential: "__pus=abc\r\nX-Injected: 1"))
        XCTAssertFalse(NetdiskSessionValidator.isUsable(driveKey: "quark", credential: "qr_auth_fake_session"))
        XCTAssertFalse(NetdiskSessionValidator.isUsable(driveKey: "baidu", credential: "STOKEN=only_stoken_no_bduss"))
        XCTAssertFalse(NetdiskSessionValidator.isUsable(driveKey: "ali", credential: "short"))
        XCTAssertFalse(NetdiskSessionValidator.isUsable(driveKey: "115", credential: "UID=12345; CID=abc123456"))
    }

    func testNetdiskShareResolverDriveDetectionAndHeaderPolicyIsolation() {
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: "https://pan.quark.cn/s/abc123"), "quark")
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: "https://drive.uc.cn/s/xyz456"), "uc")
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: "https://pan.baidu.com/s/1abcDEF"), "baidu")
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: "https://www.alipan.com/s/ali999"), "ali")
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: "mm115://share/sw3abc123?pwd=abcd"), "115")

        var comps115 = URLComponents()
        comps115.scheme = "https"
        comps115.host = "115.com"
        comps115.path = "/s/sw3abc123"
        let url115 = comps115.string ?? ""
        XCTAssertEqual(NetdiskShareResolver.detectDriveKey(for: url115), "115")
        XCTAssertTrue(NetdiskShareResolver.isSharePageOrCustomScheme(url115))

        // Header isolation: credentials sent ONLY to trusted HTTPS origin / cookieDomains, stripped cross-domain
        let origin = URL(string: "https://drive-pc.quark.cn/1/clouddrive/file")!
        let policy = NetdiskHeaderPolicy(
            originUrl: origin,
            baseHeaders: [
                "Cookie": "__pus=secret_session",
                "Authorization": "Bearer secret_bearer",
                "Referer": "https://pan.quark.cn/",
                "User-Agent": "MarcoTestUA",
                "Accept-Encoding": "gzip",
                "X-Ali-Refresh-Token": "must-never-leak",
            ],
            cookieDomains: ["quark.cn"]
        )

        // Same trusted domain over HTTPS -> Cookie + Authorization kept, blocked headers stripped, identity enforced
        let sameDomain = URL(string: "https://pan.quark.cn/dl/video.mkv")!
        let trustedHeaders = policy.headers(for: sameDomain, range: "bytes=0-1023")
        XCTAssertEqual(trustedHeaders["Cookie"], "__pus=secret_session")
        XCTAssertEqual(trustedHeaders["Authorization"], "Bearer secret_bearer")
        XCTAssertEqual(trustedHeaders["Accept-Encoding"], "identity")
        XCTAssertEqual(trustedHeaders["Range"], "bytes=0-1023")
        XCTAssertNil(trustedHeaders["X-Ali-Refresh-Token"])

        // Cross-domain CDN redirect -> Cookie, Authorization, and Referer MUST be stripped!
        let crossDomain = URL(string: "https://cdn-edge.other.test/chunk.mkv")!
        let strippedHeaders = policy.headers(for: crossDomain)
        XCTAssertNil(strippedHeaders["Cookie"])
        XCTAssertNil(strippedHeaders["Authorization"])
        XCTAssertNil(strippedHeaders["Referer"])
        XCTAssertEqual(strippedHeaders["User-Agent"], "MarcoTestUA")
        XCTAssertEqual(strippedHeaders["Accept-Encoding"], "identity")

        // Plain HTTP downgrade to same host -> credentials refused!
        let httpDowngrade = URL(string: "http://pan.quark.cn/dl/video.mkv")!
        XCTAssertFalse(policy.shouldSendCredentials(to: httpDowngrade))
    }

    func testLocalHeaderProxyDisguisedTsOffsetAndHlsAdStripping() {
        // 1. Disguised PNG prefix before 188-byte MPEG-TS sync bytes (0x47)
        var disguised = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x03])
        let tsOffset = disguised.count
        var tsChunk = Data(repeating: 0xAA, count: 188 * 3)
        tsChunk[0] = 0x47
        tsChunk[188] = 0x47
        tsChunk[376] = 0x47
        disguised.append(tsChunk)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(disguised), tsOffset)

        // Standard MP4 ftyp header & #EXTM3U MUST NOT be stripped
        var mp4 = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])
        mp4.append(tsChunk)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(mp4), 0)

        var m3u = Data("#EXTM3U\n#EXT-X-VERSION:3\n".utf8)
        m3u.append(tsChunk)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(m3u), 0)

        // 2. Heuristic HLS VOD ad stripping on explicit ad host splice block
        let vodOrigin = URL(string: "https://cdn.marco.test/vod/index.m3u8")!
        let vodWithAd = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:6
        #EXTINF:5.0,
        seg001.ts
        #EXTINF:5.0,
        seg002.ts
        #EXTINF:5.0,
        seg003.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:4.0,
        https://ads.marco.invalid/promo1.ts
        #EXTINF:4.0,
        https://ads.marco.invalid/promo2.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:5.0,
        seg004.ts
        #EXTINF:5.0,
        seg005.ts
        #EXT-X-ENDLIST
        """
        let stripped = LocalHeaderProxyServer.stripHlsAdsIfVod(
            vodWithAd,
            origin: vodOrigin,
            enabled: true,
            isLive: false,
            adHosts: ["ads.marco.invalid"]
        )
        XCTAssertEqual(stripped.removedSegments, 2)
        XCTAssertFalse(stripped.playlist.contains("ads.marco.invalid"))
        XCTAssertTrue(stripped.playlist.contains("seg001.ts"))
        XCTAssertTrue(stripped.playlist.contains("seg005.ts"))

        // Live streams MUST NEVER be stripped
        let liveOutcome = LocalHeaderProxyServer.stripHlsAdsIfVod(
            vodWithAd,
            origin: vodOrigin,
            enabled: true,
            isLive: true,
            adHosts: ["ads.marco.invalid"]
        )
        XCTAssertEqual(liveOutcome.removedSegments, 0)
    }

    func testLocalHeaderProxyLoopbackServeAndSessionRevocation() async throws {
        let proxy = LocalHeaderProxyServer { url, _, headers in
            let body = "proxied:\(url.path)|ref=\(headers["Referer"] ?? "")"
            return ProxyUpstreamResponse(
                statusCode: 200,
                headers: ["Content-Type": "video/mp4"],
                body: Data(body.utf8)
            )
        }
        defer { proxy.stop() }

        let upstream = URL(string: "https://media.marco.test/movie.mp4")!
        let reg = try await proxy.registerStreamWithId(
            url: upstream,
            headers: ["Referer": "https://media.marco.test/"]
        )
        XCTAssertTrue(proxy.hasActiveSession(reg.sessionId))

        let cfg = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: cfg)
        let (data, resp) = try await session.marcoData(from: reg.proxyUrl)
        let http = try XCTUnwrap(resp as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(
            String(decoding: data, as: UTF8.self),
            "proxied:/movie.mp4|ref=https://media.marco.test/"
        )

        // Revoking the session immediately rejects subsequent requests with 404
        proxy.revokeSession(reg.sessionId)
        XCTAssertFalse(proxy.hasActiveSession(reg.sessionId))
        let (_, revokedResp) = try await session.marcoData(from: reg.proxyUrl)
        XCTAssertEqual((revokedResp as? HTTPURLResponse)?.statusCode, 404)
    }

    func testNetdiskRangeProxyLifecycleAndDiskBlockCacheLru() async throws {
        // 1. NetdiskRangeProxyServer register + metrics + revoke lifecycle
        let rangeProxy = NetdiskRangeProxyServer(workers: 2, chunkSize: 65_536, memoryLimit: 262_144)
        defer { rangeProxy.stop() }

        let upstream = URL(string: "https://media.marco.test/video.mkv")!
        let policy = NetdiskHeaderPolicy(originUrl: upstream, baseHeaders: ["Cookie": "__pus=ok"])
        let reg = try await rangeProxy.registerStream(url: upstream, policy: policy)
        XCTAssertEqual(reg.proxyUrl.host, "127.0.0.1")
        XCTAssertTrue(rangeProxy.hasActiveResource(reg.resourceId))
        XCTAssertEqual(rangeProxy.activeResourceCount(), 1)

        await rangeProxy.revokeResource(reg.resourceId)
        XCTAssertFalse(rangeProxy.hasActiveResource(reg.resourceId))
        XCTAssertEqual(rangeProxy.activeResourceCount(), 0)

        let metrics = await rangeProxy.metrics()
        XCTAssertEqual(metrics.currentBufferedBytes, 0)

        // 2. DiskBlockCache write/read + LRU eviction when exceeding maxBytes
        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoBlockCacheTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let cache = DiskBlockCache(directory: cacheDir, maxBytes: 100)
        let key = DiskBlockCache.cacheKey(for: "https://media.marco.test/file.mkv")
        let b0 = Data(repeating: 0x11, count: 40)
        let b1 = Data(repeating: 0x22, count: 40)
        let b2 = Data(repeating: 0x33, count: 40)

        await cache.writeBlock(key: key, blockIndex: 0, data: b0)
        await cache.writeBlock(key: key, blockIndex: 1, data: b1)
        // Touch block 0 so block 1 becomes LRU
        let hit0 = await cache.readBlock(key: key, blockIndex: 0)
        XCTAssertEqual(hit0, b0)
        // Writing block 2 (total 120 > 100) must evict LRU block 1 while retaining block 0 & 2
        await cache.writeBlock(key: key, blockIndex: 2, data: b2)
        let evicted1 = await cache.readBlock(key: key, blockIndex: 1)
        let kept0 = await cache.readBlock(key: key, blockIndex: 0)
        let kept2 = await cache.readBlock(key: key, blockIndex: 2)
        XCTAssertNil(evicted1)
        XCTAssertEqual(kept0, b0)
        XCTAssertEqual(kept2, b2)
    }

    func testSmb2NtlmCryptoAndBlurayMplsChapterAndFakeLoopDetection() {
        // 1. SMB2 NTLM Type 1 signature & RFC 1320 MD4 / HMAC-MD5 vectors
        let type1 = Smb2Client.buildNtlmType1()
        XCTAssertTrue(type1.starts(with: Data("NTLMSSP\0".utf8)))
        let md4Empty = Smb2Client.md4(Data()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(md4Empty, "31d6cfe0d16ae931b73c59d7e0c089c0")
        let hmac = Smb2Client.hmacMd5(key: Data("key".utf8), data: Data("The quick brown fox jumps over the lazy dog".utf8))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hmac, "80070713463e7749b90c2dc24911e275")

        // 2. Synthetic Blu-ray MPLS binary with 2 clips & 2 chapter marks
        let validMpls = buildSyntheticMpls(
            clips: [("00001", UInt32(45_000), UInt32(45_000 * 61)), ("00002", UInt32(45_000), UInt32(45_000 * 121))],
            marks: [(0, 45_000), (1, 45_000)]
        )
        let parsed = MplsParser.parse(fileName: "00800.mpls", data: validMpls)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.clipNames, ["00001", "00002"])
        XCTAssertEqual(parsed?.chapters.count, 2)
        XCTAssertEqual(parsed?.chapters[0].positionMs, 0)
        XCTAssertEqual(parsed?.chapters[1].positionMs, 60_000)
        XCTAssertFalse(MplsParser.isSuspectedFakeLoopPlaylist(parsed!))

        // 3. Suspected fake loop playlist (repeating clip 00001 three times)
        let fakeLoopMpls = buildSyntheticMpls(
            clips: [
                ("00001", 45_000, 90_000),
                ("00001", 45_000, 90_000),
                ("00001", 45_000, 90_000),
            ],
            marks: []
        )
        let fakeParsed = MplsParser.parse(fileName: "00999.mpls", data: fakeLoopMpls)
        XCTAssertNotNil(fakeParsed)
        XCTAssertTrue(MplsParser.isSuspectedFakeLoopPlaylist(fakeParsed!))
    }

    // MARK: - Synthetic MPLS Builder

    private func buildSyntheticMpls(
        clips: [(name: String, inTicks: UInt32, outTicks: UInt32)],
        marks: [(refIdx: UInt16, ticks: UInt32)]
    ) -> Data {
        func appendU16BE(_ buf: inout Data, _ v: UInt16) {
            buf.append(UInt8((v >> 8) & 0xFF))
            buf.append(UInt8(v & 0xFF))
        }
        func appendU32BE(_ buf: inout Data, _ v: UInt32) {
            buf.append(UInt8((v >> 24) & 0xFF))
            buf.append(UInt8((v >> 16) & 0xFF))
            buf.append(UInt8((v >> 8) & 0xFF))
            buf.append(UInt8(v & 0xFF))
        }

        var playlist = Data()
        appendU32BE(&playlist, 0) // section length placeholder
        appendU16BE(&playlist, 0) // reserved
        appendU16BE(&playlist, UInt16(clips.count))
        appendU16BE(&playlist, 0) // subpaths
        for clip in clips {
            var item = Data()
            item.append(Data(clip.name.prefix(5).utf8))
            while item.count < 5 { item.append(0x20) }
            item.append(Data("M2TS".utf8))
            item.append(contentsOf: [UInt8](repeating: 0, count: 5)) // bytes 9..13
            appendU32BE(&item, clip.inTicks) // offset 14
            appendU32BE(&item, clip.outTicks) // offset 18
            appendU16BE(&playlist, UInt16(item.count))
            playlist.append(item)
        }

        var markSec = Data()
        appendU32BE(&markSec, 0)
        appendU16BE(&markSec, UInt16(marks.count))
        for m in marks {
            markSec.append(0x00) // reserved
            markSec.append(0x01) // entry mark (chapter)
            appendU16BE(&markSec, m.refIdx)
            appendU32BE(&markSec, m.ticks)
            markSec.append(contentsOf: [UInt8](repeating: 0, count: 6)) // pad to 14 bytes
        }

        var header = Data("MPLS0200".utf8)
        let playlistStart: UInt32 = 40
        let markStart: UInt32 = playlistStart + UInt32(playlist.count)
        appendU32BE(&header, playlistStart)
        appendU32BE(&header, markStart)
        while header.count < 40 { header.append(0) }

        var full = Data()
        full.append(header)
        full.append(playlist)
        full.append(markSec)
        return full
    }

    // MARK: - P0/P1 ISO Range Guard & Media Library Connector Tests

    func testHttpRangeIsoReaderAbortsFullFileHttp200WithoutBuffering() async throws {
        let validIsoSample = Data((0..<64).map { UInt8($0) })
        let server = LoopbackHttpTestServer { _, target, headers in
            if target.hasPrefix("/oversize.iso") {
                // Deliberately ignore Range header and advertise a 512 MiB full-file HTTP 200 OK
                return LoopbackHttpReply(
                    statusLine: "200 OK",
                    headers: [
                        "Content-Type": "application/octet-stream",
                        "Content-Length": "536870912",
                    ],
                    body: Data(repeating: 0xAB, count: 1024),
                    keepOpenAfterSend: true
                )
            }
            if target.hasPrefix("/valid.iso"),
               let rangeHdr = headers["range"],
               rangeHdr.lowercased().hasPrefix("bytes=")
            {
                let spec = String(rangeHdr.dropFirst(6))
                let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                let start = parts.first.flatMap { Int($0) } ?? 0
                let rawEnd = parts.count > 1 && !parts[1].isEmpty ? (Int(parts[1]) ?? (validIsoSample.count - 1)) : (validIsoSample.count - 1)
                let clampedEnd = min(rawEnd, validIsoSample.count - 1)
                let slice = validIsoSample.subdata(in: start..<(clampedEnd + 1))
                return LoopbackHttpReply(
                    statusLine: "206 Partial Content",
                    headers: [
                        "Content-Type": "application/octet-stream",
                        "Content-Range": "bytes \(start)-\(clampedEnd)/\(validIsoSample.count)",
                        "Content-Length": "\(slice.count)",
                    ],
                    body: slice
                )
            }
            return LoopbackHttpReply(statusLine: "404 Not Found")
        }
        let port = try await server.start()
        defer { server.stop() }

        // 1. Oversized HTTP 200 OK MUST cancel immediately and throw MarcoError.unsupported
        let oversizeUrl = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/oversize.iso"))
        let oversizeReader = HttpRangeIsoReader(url: oversizeUrl)
        let start = Date()
        do {
            _ = try await oversizeReader.totalLength()
            XCTFail("Expected HttpRangeIsoReader.totalLength() to reject 512 MiB HTTP 200 with MarcoError.unsupported")
        } catch let err as MarcoError {
            if case .unsupported = err {
                // expected
            } else {
                XCTFail("Expected MarcoError.unsupported, got \(err)")
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5.0, "HttpRangeIsoReader must abort 512 MiB HTTP 200 immediately")

        let readStart = Date()
        do {
            _ = try await oversizeReader.readAt(offset: 0, length: 4096)
            XCTFail("Expected HttpRangeIsoReader.readAt() to reject 512 MiB HTTP 200 with MarcoError.unsupported")
        } catch let err as MarcoError {
            if case .unsupported = err {
                // expected
            } else {
                XCTFail("Expected MarcoError.unsupported, got \(err)")
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(readStart), 5.0)
        await oversizeReader.close()

        // 2. Proper HTTP 206 Partial Content Range response succeeds cleanly
        let validUrl = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/valid.iso"))
        let validReader = HttpRangeIsoReader(url: validUrl)
        let total = try await validReader.totalLength()
        XCTAssertEqual(total, 64)
        let chunk = try await validReader.readAt(offset: 8, length: 12)
        XCTAssertEqual(chunk, validIsoSample.subdata(in: 8..<20))
        await validReader.close()
    }

    func testMediaLibraryConnectorsWebdavCollectionEmbyApiKeyPosterPlexEpisodesAndSmb() async throws {
        // 1. WebDAV PROPFIND `<D:collection/>` subdirectory XML parsing (with & without trailing slash, mixed prefixes)
        let propfindXml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/dav/media/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/SciFi</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <d:href>/dav/media/Anime/</d:href>
            <d:propstat><d:prop><d:resourcetype><d:collection /></d:resourcetype></d:prop></d:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/Dune.Part.Two.mkv</D:href>
            <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/readme.txt</D:href>
            <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat>
          </D:response>
        </D:multistatus>
        """
        let davEntries = ExternalMediaLibraryDispatcher.webdavParsePropfindXml(
            propfindXml,
            baseUrl: "https://dav.marco.test/dav",
            targetUrlString: "https://dav.marco.test/dav/media/",
            currentSubPath: "media",
            authHeaders: ["Authorization": "Basic dXNlcjpwYXNz"]
        )
        XCTAssertEqual(davEntries.count, 3)
        // Folders come first, sorted alphabetically
        XCTAssertEqual(davEntries[0].title, "Anime")
        XCTAssertEqual(davEntries[0].id, "media/Anime")
        XCTAssertEqual(davEntries[0].tag, ExternalMediaLibraryDispatcher.folderTag)
        XCTAssertEqual(davEntries[1].title, "SciFi")
        XCTAssertEqual(davEntries[1].id, "media/SciFi")
        XCTAssertEqual(davEntries[1].tag, ExternalMediaLibraryDispatcher.folderTag)
        // Video file carries auth header; non-video readme.txt and self `/dav/media/` excluded
        XCTAssertEqual(davEntries[2].title, "Dune.Part.Two")
        XCTAssertEqual(davEntries[2].remarks, "MKV")
        XCTAssertEqual(davEntries[2].lines.first?.episodes.first?.headers["Authorization"], "Basic dXNlcjpwYXNz")

        // 2. Emby poster `api_key` URL construction (trailing slash trim + URL encoding)
        let embyPoster = ExternalMediaLibraryDispatcher.embyImageUrl(
            baseUrl: "https://emby.marco.test/",
            itemId: "item_42",
            imageType: "Primary",
            maxHeight: 600,
            token: "tok+abc/123"
        )
        XCTAssertEqual(
            embyPoster,
            "https://emby.marco.test/Items/item_42/Images/Primary?maxHeight=600&api_key=tok%2Babc%2F123"
        )
        let noTokenPoster = ExternalMediaLibraryDispatcher.embyImageUrl(
            baseUrl: "https://emby.marco.test",
            itemId: "item_42",
            token: ""
        )
        XCTAssertEqual(noTokenPoster, "https://emby.marco.test/Items/item_42/Images/Primary?maxHeight=600")

        // 3. End-to-end Emby poster/resolve & Plex multi-season episode parsing over loopback HTTP server
        let server = LoopbackHttpTestServer { _, target, _ in
            let jsonHeaders = ["Content-Type": "application/json; charset=utf-8"]
            if target == "/Users/u_emby/Views" {
                let body = #"{"Items":[{"Id":"view_1","Name":"剧集库"}]}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target.hasPrefix("/Users/u_emby/Items?") {
                let body = #"{"TotalRecordCount":1,"Items":[{"Id":"ser_1","Name":"三体","Type":"Series","ProductionYear":2023,"ImageTags":{"Primary":"tag1"}}]}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/Users/u_emby/Items/ser_1" {
                let body = #"{"Id":"ser_1","Name":"三体","Type":"Series","ProductionYear":2023,"Overview":"科幻剧集"}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/Shows/ser_1/Episodes?UserId=u_emby" {
                let body = #"{"Items":[{"Id":"ep_101","ParentIndexNumber":1,"IndexNumber":1,"Name":"科学边界"}]}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/library/sections" {
                let body = #"{"MediaContainer":{"Directory":[{"key":"2","title":"剧集"}]}}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/library/sections/2/all" {
                let body = #"{"MediaContainer":{"Metadata":[{"ratingKey":"500","title":"漫长的季节","type":"show","leafCount":3,"year":2023,"thumb":"/library/metadata/500/thumb"}]}}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/library/metadata/500" {
                let body = #"{"MediaContainer":{"Metadata":[{"ratingKey":"500","title":"漫长的季节","type":"show","childCount":2,"leafCount":3,"summary":"桦林往事","audienceRating":9.4,"thumb":"/library/metadata/500/thumb"}]}}"#
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            if target == "/library/metadata/500/allLeaves" {
                let body = """
                {
                  "MediaContainer": {
                    "Metadata": [
                      {"parentIndex": 2, "index": 1, "title": "重逢", "Media": [{"Part": [{"key": "/library/parts/201/file.mkv"}]}]},
                      {"parentIndex": 1, "index": 2, "title": "旧案", "Media": [{"Part": [{"key": "/library/parts/102/file.mkv"}]}]},
                      {"parentIndex": 1, "index": 1, "title": "启程", "Media": [{"Part": [{"key": "/library/parts/101/file.mkv"}]}]}
                    ]
                  }
                }
                """
                return LoopbackHttpReply(headers: jsonHeaders, body: Data(body.utf8))
            }
            return LoopbackHttpReply(statusLine: "404 Not Found")
        }
        let port = try await server.start()
        defer { server.stop() }

        let tempStorageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoMediaConnTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempStorageDir) }
        let storage = IOSStorageManager(storageDirectory: tempStorageDir, keychain: InMemoryKeychainStore())

        let baseUrl = "http://127.0.0.1:\(port)"
        storage.upsertEmbyAccount(EmbyAccount(
            key: "home_emby",
            label: "Emby",
            baseUrl: baseUrl,
            username: "u",
            userId: "u_emby",
            accessToken: "emby_tok_99"
        ))
        let plexAcc = MediaLibraryAccount(kind: .plex, key: "home_plex", label: "Plex", baseUrl: baseUrl)
        storage.upsertMediaLibraryAccount(plexAcc)
        try storage.setMediaLibrarySecret("plex_tok_77", for: plexAcc)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        // Emby home + detail + resolve
        let embySite = CmsSite(key: "emby_site", name: "Emby", type: 3, api: "emby://account/home_emby")
        let embyHome = try await ExternalMediaLibraryDispatcher.home(site: embySite, storage: storage, session: session)
        let embyItem = try XCTUnwrap(embyHome.listing.videos.first)
        XCTAssertTrue(embyItem.poster.contains("/Items/ser_1/Images/Primary?maxHeight=600&api_key=emby_tok_99"))

        // Passing fallback whose poster lacks `api_key=` MUST append `api_key=` in detail()
        var fallbackWithoutKey = embyItem
        fallbackWithoutKey.poster = "\(baseUrl)/Items/ser_1/Images/Primary?maxHeight=600"
        let embyDetail = try await ExternalMediaLibraryDispatcher.detail(
            site: embySite,
            fallback: fallbackWithoutKey,
            storage: storage,
            session: session
        )
        XCTAssertTrue(embyDetail.poster.contains("api_key=emby_tok_99"))
        let embyEp = try XCTUnwrap(embyDetail.lines.first?.episodes.first)
        let resolvedEmby = try await ExternalMediaLibraryDispatcher.resolve(
            site: embySite,
            episode: embyEp,
            storage: storage,
            session: session
        )
        XCTAssertEqual(resolvedEmby.url, "\(baseUrl)/Videos/ep_101/stream?static=true&api_key=emby_tok_99")
        XCTAssertEqual(resolvedEmby.headers["X-Emby-Token"], "emby_tok_99")

        // Plex home + multi-season sorted episode list parsing
        let plexSite = CmsSite(key: "plex_site", name: "Plex", type: 3, api: "plex://account/home_plex")
        let plexHome = try await ExternalMediaLibraryDispatcher.home(site: plexSite, storage: storage, session: session)
        XCTAssertEqual(plexHome.categories.first?.name, "剧集")
        let plexShow = try XCTUnwrap(plexHome.listing.videos.first)
        XCTAssertEqual(plexShow.remarks, "共 3 集")
        XCTAssertTrue(plexShow.poster.contains("X-Plex-Token=plex_tok_77"))

        let plexDetail = try await ExternalMediaLibraryDispatcher.detail(
            site: plexSite,
            fallback: plexShow,
            storage: storage,
            session: session
        )
        XCTAssertEqual(plexDetail.lines.count, 2)
        XCTAssertEqual(plexDetail.lines[0].name, "第 1 季")
        XCTAssertEqual(plexDetail.lines[0].episodes.count, 2)
        XCTAssertEqual(plexDetail.lines[0].episodes[0].name, "第1集 启程")
        XCTAssertEqual(plexDetail.lines[0].episodes[0].url, "\(baseUrl)/library/parts/101/file.mkv?X-Plex-Token=plex_tok_77")
        XCTAssertEqual(plexDetail.lines[0].episodes[0].headers["X-Plex-Token"], "plex_tok_77")
        XCTAssertEqual(plexDetail.lines[0].episodes[1].name, "第2集 旧案")
        XCTAssertEqual(plexDetail.lines[1].name, "第 2 季")
        XCTAssertEqual(plexDetail.lines[1].episodes.first?.name, "第1集 重逢")

        // 4. SmbMediaStreamProxy & Smb2Client NTLM Type3 / validation guards
        let smbProxy = SmbMediaStreamProxy()
        defer { smbProxy.stop() }
        do {
            _ = try await smbProxy.registerFile(host: "127.0.0.1", port: 445, share: "", relativePath: "movie.mkv")
            XCTFail("Expected SmbMediaStreamProxy.registerFile to reject empty share name")
        } catch let err as Smb2Error {
            XCTAssertFalse(err.message.isEmpty)
        }
        let type3Auth = Smb2Client.buildNtlmType3(
            username: "alice",
            password: "secret",
            domain: "WORKGROUP",
            serverChallenge: Data([1, 2, 3, 4, 5, 6, 7, 8]),
            targetInfo: Data([0, 0, 0, 0])
        )
        XCTAssertTrue(type3Auth.starts(with: Data("NTLMSSP\0".utf8)))
        XCTAssertGreaterThan(type3Auth.count, 100)
    }
}
