// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V5 Architecture, 4-Tier Adaptive Routing, Zero-Toast Escalation,
// Search Empty-List Fix, Cross-Site First-Hit Race, Two-Stage Netdisk Share Expansion,
// Concurrent Parse Race + Stream Prewarmer, Toolbar Customization & Dynamic Island Docking Tests

import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Isolated Offline URLProtocol & Thread-Safe Helpers

private struct V5MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval

    init(
        statusCode: Int = 200,
        headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"],
        body: Data = Data(),
        delaySeconds: TimeInterval = 0
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.delaySeconds = delaySeconds
    }

    static func json(
        _ object: Any,
        statusCode: Int = 200,
        delaySeconds: TimeInterval = 0
    ) -> V5MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return V5MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data,
            delaySeconds: delaySeconds
        )
    }

    static func text(
        _ text: String,
        contentType: String = "text/plain; charset=utf-8",
        statusCode: Int = 200,
        delaySeconds: TimeInterval = 0
    ) -> V5MockHttpReply {
        V5MockHttpReply(
            statusCode: statusCode,
            headers: ["Content-Type": contentType],
            body: Data(text.utf8),
            delaySeconds: delaySeconds
        )
    }
}

private final class V5LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    @discardableResult
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private final class V5MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> V5MockHttpReply

    private static let globalLock = NSLock()
    private static var activeHandler: Handler?
    private static var recordedUrls: [URL] = []

    private let instanceLock = NSLock()
    private var isStopped = false
    private var pendingWorkItem: DispatchWorkItem?

    static func setHandler(_ handler: Handler?) {
        globalLock.lock()
        activeHandler = handler
        recordedUrls.removeAll()
        globalLock.unlock()
    }

    static func reset() {
        globalLock.lock()
        activeHandler = nil
        recordedUrls.removeAll()
        globalLock.unlock()
    }

    static func recordedUrlSnapshot() -> [URL] {
        globalLock.lock()
        defer { globalLock.unlock() }
        return recordedUrls
    }

    static func requestCount(host: String) -> Int {
        let lowerHost = host.lowercased()
        globalLock.lock()
        defer { globalLock.unlock() }
        return recordedUrls.filter { $0.host?.lowercased() == lowerHost }.count
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        Self.globalLock.lock()
        Self.recordedUrls.append(url)
        let handler = Self.activeHandler
        Self.globalLock.unlock()

        let reply = handler?(request) ?? V5MockHttpReply.text("Not Found", statusCode: 404)

        let deliver: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.instanceLock.lock()
            let stopped = self.isStopped
            self.pendingWorkItem = nil
            self.instanceLock.unlock()
            guard !stopped else { return }

            if let response = HTTPURLResponse(
                url: url,
                statusCode: reply.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: reply.headers
            ) {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: reply.body)
                self.client?.urlProtocolDidFinishLoading(self)
            } else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            }
        }

        if reply.delaySeconds > 0 {
            let workItem = DispatchWorkItem(block: deliver)
            instanceLock.lock()
            if isStopped {
                instanceLock.unlock()
                return
            }
            pendingWorkItem = workItem
            instanceLock.unlock()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + reply.delaySeconds,
                execute: workItem
            )
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        instanceLock.lock()
        isStopped = true
        let workItem = pendingWorkItem
        pendingWorkItem = nil
        instanceLock.unlock()
        workItem?.cancel()
    }
}

private func v5QueryItem(_ name: String, in url: URL) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?
        .first(where: { $0.name == name })?
        .value
}

private func makeDisguisedTsPayload(
    prefix: [UInt8],
    tsOffset: Int,
    packetCount: Int = 3
) -> Data {
    precondition(tsOffset >= prefix.count)
    var bytes = [UInt8]()
    bytes.reserveCapacity(tsOffset + packetCount * 188)
    bytes.append(contentsOf: prefix)
    if tsOffset > prefix.count {
        bytes.append(contentsOf: repeatElement(UInt8(0x00), count: tsOffset - prefix.count))
    }
    for _ in 0..<packetCount {
        bytes.append(0x47)
        bytes.append(contentsOf: repeatElement(UInt8(0x11), count: 187))
    }
    return Data(bytes)
}

// MARK: - V5 Core Architecture & Routing Tests

final class V5ArchitectureAndRoutingTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        V5MockURLProtocol.reset()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoV5ArchRoutingTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        V5MockURLProtocol.reset()
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V5MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 12
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. 4-Tier Adaptive Auto-Router, Zero-Toast Silent Escalation & Disguised TS Stripping

    func testFourTierAutoRouterAndZeroToastSilentEscalation() throws {
        let gib: UInt64 = 1024 * 1024 * 1024
        let hwPro = DeviceHardwareProfile(
            physicalMemoryBytes: 8 * gib,
            maxPotentialEdrHeadroom: 2.5,
            thermalState: .nominal,
            isLowPowerModeEnabled: false,
            processorCount: 6,
            iosMajorVersion: 18
        )

        // Tier 1: Clean HLS .m3u8, .mp4, Dolby Vision Profile 5 (DV.P5) & Profile 8.4 (DV.Profile.8.4)
        let tier1Streams: [(String, StreamFeatureProfile)] = [
            ("Clean HLS", StreamFeatureProfile(url: "https://cdn.marco.test/hls/master.m3u8", episodeName: "第01集")),
            ("Clean MP4", StreamFeatureProfile(url: "https://cdn.marco.test/vod/cinema.mp4", episodeName: "1080P")),
            ("DV Profile 5", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.DV.P5.mp4", episodeName: "4K DV.P5", videoRemarks: "Dolby Vision")),
            ("DV Profile 8.4", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.DV.Profile.8.4.mp4", episodeName: "4K DV.Profile.8.4", videoRemarks: "Dolby Vision")),
        ]
        for (label, stream) in tier1Streams {
            let decision = StreamQualityAutoRouter.route(
                stream: stream,
                headers: [:],
                probe: nil,
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .avPlayerHardware, "\(label) must route to Tier 1 avPlayerHardware")
            XCTAssertEqual(decision.effectiveExecutionTier, .avPlayerHardware)
            XCTAssertEqual(decision.engineMode, .avplayer)
            XCTAssertFalse(decision.requiresProxyWash)
            XCTAssertFalse(decision.shouldEmitUserToast, "\(label) must emit zero user toast")
        }

        // Tier 2: Anti-hotlink headers (Referer / Cookie / Origin) -> avPlayerProxyWash
        let hotlinkCases: [(String, [String: String])] = [
            ("Referer", ["Referer": "https://portal.marco.test/watch"]),
            ("Cookie", ["Cookie": "session_token=v5_test_123"]),
            ("Origin", ["Origin": "https://origin.marco.test"]),
        ]
        let cleanHls = StreamFeatureProfile(url: "https://cdn.marco.test/hls/protected.m3u8", episodeName: "正片")
        for (label, headers) in hotlinkCases {
            let decision = StreamQualityAutoRouter.route(
                stream: cleanHls,
                headers: headers,
                probe: nil,
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .avPlayerProxyWash, "\(label) header must route to Tier 2 avPlayerProxyWash")
            XCTAssertEqual(decision.engineMode, .avplayer)
            XCTAssertTrue(decision.requiresProxyWash)
            XCTAssertFalse(decision.shouldEmitUserToast)
        }

        // Tier 2: M3U8 with disguised .png/.jpg segment URIs via StreamFirstPacketProbeResult.inspect
        let disguisedManifest = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        https://cdn.marco.test/seg/frame_0001.png
        #EXTINF:6.0,
        https://cdn.marco.test/seg/frame_0002.jpg?sig=v5
        #EXT-X-ENDLIST
        """
        let m3u8DisguisedProbe = StreamFirstPacketProbeResult.inspect(
            bytes: Data(disguisedManifest.utf8),
            contentType: "application/vnd.apple.mpegurl",
            urlString: "https://cdn.marco.test/hls/washed.m3u8"
        )
        XCTAssertEqual(m3u8DisguisedProbe.magicKind, .m3u8WithDisguisedSegments)
        XCTAssertTrue(m3u8DisguisedProbe.m3u8HasDisguisedSegments)
        let m3u8WashDecision = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://cdn.marco.test/hls/washed.m3u8"),
            probe: m3u8DisguisedProbe,
            hardware: hwPro,
            mpvAvailable: true
        )
        XCTAssertEqual(m3u8WashDecision.tier, .avPlayerProxyWash)
        XCTAssertTrue(m3u8WashDecision.requiresProxyWash)
        XCTAssertFalse(m3u8WashDecision.shouldEmitUserToast)

        // Tier 2: PNG-disguised MPEG-TS packet via StreamFirstPacketProbeResult.inspect
        let pngDisguisedBytes = makeDisguisedTsPayload(
            prefix: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
            tsOffset: 64
        )
        let pngProbe = StreamFirstPacketProbeResult.inspect(
            bytes: pngDisguisedBytes,
            contentType: "image/png",
            urlString: "https://cdn.marco.test/seg/chunk01.png"
        )
        XCTAssertEqual(pngProbe.magicKind, .disguisedImageTs)
        XCTAssertTrue(pngProbe.detectedDisguisedImageHeader)
        XCTAssertEqual(pngProbe.disguisedTsOffset, 64)
        let pngWashDecision = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://cdn.marco.test/seg/chunk01.png"),
            probe: pngProbe,
            hardware: hwPro,
            mpvAvailable: true
        )
        XCTAssertEqual(pngWashDecision.tier, .avPlayerProxyWash)
        XCTAssertTrue(pngWashDecision.requiresProxyWash)
        XCTAssertFalse(pngWashDecision.shouldEmitUserToast)

        // Tier 3: Frame-0 direct mpvMetalHardware (Remux, 原盘, DV P7 & .mkv DV, DTS/TrueHD/APE/WavPack, ASS/PGS, unresolved mmquark://, FLV/RTMP, EBML magic)
        let ebmlProbe = StreamFirstPacketProbeResult.inspect(
            bytes: Data([0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81, 0x01])
        )
        XCTAssertEqual(ebmlProbe.magicKind, .ebmlMkvWebm)

        let flacMp4Decision = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://cdn.marco.test/vod/live_concert.mp4", episodeName: "FLAC 5.1"),
            probe: nil,
            hardware: hwPro,
            mpvAvailable: true
        )
        XCTAssertEqual(flacMp4Decision.tier, .avPlayerHardware, "Apple-native FLAC in MP4 stays on Tier 1 AVPlayer")

        let dvP8Mp4Decision = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.mp4", episodeName: "4K Dolby Vision Profile 8"),
            probe: nil,
            hardware: hwPro,
            mpvAvailable: true
        )
        XCTAssertEqual(dvP8Mp4Decision.tier, .avPlayerHardware, "Apple-native DV Profile 8 in MP4 stays on Tier 1 AVPlayer")

        let tier3Cases: [(String, StreamFeatureProfile, StreamFirstPacketProbeResult?)] = [
            ("4K Remux", StreamFeatureProfile(url: "https://cdn.marco.test/vod/stream.mp4", episodeName: "4K BluRay Remux"), nil),
            ("原盘", StreamFeatureProfile(url: "https://cdn.marco.test/vod/disc.mp4", episodeName: "4K 蓝光原盘"), nil),
            ("DV.P7", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.DV.P7.mp4", episodeName: "4K DV.P7"), nil),
            ("DV Profile 8 MKV", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.mkv", episodeName: "4K Dolby Vision Profile 8"), nil),
            ("DTS Audio", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.mp4", episodeName: "1080P DTS-HD MA"), nil),
            ("TrueHD Audio", StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.mp4", episodeName: "4K TrueHD 7.1"), nil),
            ("APE Audio", StreamFeatureProfile(url: "https://cdn.marco.test/vod/live_concert.mp4", episodeName: "APE Lossless"), nil),
            ("ASS Subtitle", StreamFeatureProfile(url: "https://cdn.marco.test/vod/anime.mp4", subtitleUrl: "https://cdn.marco.test/sub/ep01.ass"), nil),
            ("PGS Subtitle", StreamFeatureProfile(url: "https://cdn.marco.test/vod/bluray.mp4", subtitleUrl: "https://cdn.marco.test/sub/ep01.pgs"), nil),
            ("Netdisk mmquark://", StreamFeatureProfile(url: "mmquark://share/fid998877", episodeName: "第01集"), nil),
            ("FLV Stream", StreamFeatureProfile(url: "https://live.marco.test/room/101.flv", isLive: true), nil),
            ("RTMP Stream", StreamFeatureProfile(url: "rtmp://live.marco.test/live/ch1", isLive: true), nil),
            ("EBML Magic Bytes", StreamFeatureProfile(url: "https://cdn.marco.test/stream/opaque_id_77"), ebmlProbe),
        ]
        for (label, stream, probe) in tier3Cases {
            let decision = StreamQualityAutoRouter.route(
                stream: stream,
                probe: probe,
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .mpvMetalHardware, "\(label) must direct-route to Tier 3 mpvMetalHardware")
            XCTAssertEqual(decision.effectiveExecutionTier, .mpvMetalHardware)
            XCTAssertEqual(decision.engineMode, .mpv)
            XCTAssertEqual(decision.mpvProperties["hwdec"], "videotoolbox", "\(label) must use videotoolbox hwdec")
            XCTAssertEqual(decision.adaptivePlan.mpvHwdec, "videotoolbox")
            XCTAssertFalse(decision.shouldEmitUserToast, "\(label) must emit zero user toast")
        }

        // Tier 4: mpvMultiCoreSoftware (Hi10P, VC-1, MPEG2, .rmvb, .avi, AVI/RMVB first-packet magic bytes)
        let aviMagicProbe = StreamFirstPacketProbeResult.inspect(
            bytes: Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x10, 0x00, 0x41, 0x56, 0x49, 0x20, 0x4C, 0x49, 0x53, 0x54])
        )
        let rmvbMagicProbe = StreamFirstPacketProbeResult.inspect(
            bytes: Data([0x2E, 0x52, 0x4D, 0x46, 0x00, 0x00, 0x00, 0x12])
        )
        XCTAssertEqual(aviMagicProbe.magicKind, .legacySoftwareContainer)
        XCTAssertEqual(rmvbMagicProbe.magicKind, .legacySoftwareContainer)

        let tier4Cases: [(String, StreamFeatureProfile, StreamFirstPacketProbeResult?)] = [
            ("Hi10P", StreamFeatureProfile(url: "https://cdn.marco.test/anime/ep01.mkv", episodeName: "1080p Hi10P"), nil),
            ("VC-1", StreamFeatureProfile(url: "https://cdn.marco.test/vod/classic.mkv", episodeName: "BluRay VC-1"), nil),
            ("MPEG2", StreamFeatureProfile(url: "https://cdn.marco.test/vod/archive.mkv", episodeName: "MPEG2 1080i"), nil),
            (".rmvb", StreamFeatureProfile(url: "https://cdn.marco.test/vod/drama.rmvb", episodeName: "第01集"), nil),
            (".avi", StreamFeatureProfile(url: "https://cdn.marco.test/vod/retro.avi", episodeName: "正片"), nil),
            ("AVI Magic", StreamFeatureProfile(url: "https://cdn.marco.test/stream/legacy_a"), aviMagicProbe),
            ("RMVB Magic", StreamFeatureProfile(url: "https://cdn.marco.test/stream/legacy_b"), rmvbMagicProbe),
        ]
        for (label, stream, probe) in tier4Cases {
            let decision = StreamQualityAutoRouter.route(
                stream: stream,
                probe: probe,
                hardware: hwPro,
                mpvAvailable: true
            )
            XCTAssertEqual(decision.tier, .mpvMultiCoreSoftware, "\(label) must route to Tier 4 mpvMultiCoreSoftware")
            XCTAssertEqual(decision.effectiveExecutionTier, .mpvMultiCoreSoftware)
            XCTAssertEqual(decision.engineMode, .mpv)
            XCTAssertEqual(decision.mpvProperties["hwdec"], "no", "\(label) must set hwdec=no")
            XCTAssertEqual(decision.mpvProperties["vd-lavc-threads"], "auto", "\(label) must set vd-lavc-threads=auto")
            XCTAssertFalse(decision.shouldEmitUserToast, "\(label) must emit zero user toast")
        }

        // SilentFallbackEscalator: full 4-tier zero-toast ladder
        var escalator = SilentFallbackEscalator(initialTier: .avPlayerHardware)
        XCTAssertEqual(escalator.currentTier, .avPlayerHardware)

        let step1 = try XCTUnwrap(escalator.escalateAfterFailure(mpvAvailable: true, allowProxyWash: true))
        XCTAssertEqual(step1.fromTier, .avPlayerHardware)
        XCTAssertEqual(step1.nextTier, .avPlayerProxyWash)
        XCTAssertFalse(step1.shouldShowToast)

        let step2 = try XCTUnwrap(escalator.escalateAfterFailure(mpvAvailable: true, allowProxyWash: true))
        XCTAssertEqual(step2.fromTier, .avPlayerProxyWash)
        XCTAssertEqual(step2.nextTier, .mpvMetalHardware)
        XCTAssertEqual(step2.mpvHwdec, "videotoolbox")
        XCTAssertEqual(step2.mpvThreads, "0")
        XCTAssertFalse(step2.shouldShowToast)

        let step3 = try XCTUnwrap(escalator.escalateAfterFailure(mpvAvailable: true, allowProxyWash: true))
        XCTAssertEqual(step3.fromTier, .mpvMetalHardware)
        XCTAssertEqual(step3.nextTier, .mpvMultiCoreSoftware)
        XCTAssertEqual(step3.mpvHwdec, "no")
        XCTAssertEqual(step3.mpvThreads, "auto")
        XCTAssertFalse(step3.shouldShowToast)

        let step4 = escalator.escalateAfterFailure(mpvAvailable: true, allowProxyWash: true)
        XCTAssertNil(step4)
        XCTAssertEqual(
            escalator.attemptedTiers,
            [.avPlayerHardware, .avPlayerProxyWash, .mpvMetalHardware, .mpvMultiCoreSoftware]
        )

        // LocalHeaderProxyServer.findDisguisedTsOffset: PNG (64B & 8KiB), JPEG, GIF (starts with 0x47!), BMP, raw TS
        let png8kPayload = makeDisguisedTsPayload(
            prefix: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
            tsOffset: 8_192
        )
        let jpegPayload = makeDisguisedTsPayload(
            prefix: [0xFF, 0xD8, 0xFF, 0xE0],
            tsOffset: 128
        )
        let gifPayload = makeDisguisedTsPayload(
            prefix: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61],
            tsOffset: 96
        )
        let bmpPayload = makeDisguisedTsPayload(
            prefix: [0x42, 0x4D, 0x36, 0x00],
            tsOffset: 54
        )
        let rawTsPayload = makeDisguisedTsPayload(prefix: [], tsOffset: 0)

        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(pngDisguisedBytes), 64)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(png8kPayload), 8_192)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(jpegPayload), 128)
        XCTAssertTrue(LocalHeaderProxyServer.hasFakeImageHeaderMagic(gifPayload))
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(gifPayload), 96)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(bmpPayload), 54)
        XCTAssertEqual(LocalHeaderProxyServer.findDisguisedTsOffset(rawTsPayload), 0)
    }

    // MARK: - 2. Search Empty-List Single-Request Fix & HTTP Error Fallback

    func testSearchEmptyListSingleRequestFixAndErrorFallback() async throws {
        defer { V5MockURLProtocol.reset() }

        V5MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V5MockHttpReply.text("Bad Request", statusCode: 400)
            }
            let ac = v5QueryItem("ac", in: url) ?? ""

            if host == "empty-json.cms.test" {
                return V5MockHttpReply.json(["code": 1, "msg": "ok", "list": []])
            }
            if host == "empty-xml.cms.test" {
                let xml = #"<?xml version="1.0" encoding="utf-8"?><rss version="5.1"><list page="1" pagecount="0" total="0"></list></rss>"#
                return V5MockHttpReply.text(xml, contentType: "application/xml; charset=utf-8", statusCode: 200)
            }
            if host == "retry.cms.test" {
                if ac == "detail" {
                    return V5MockHttpReply.text("Internal Server Error", statusCode: 500)
                }
                if ac == "videolist" {
                    return V5MockHttpReply.json([
                        "code": 1,
                        "msg": "ok",
                        "list": [[
                            "vod_id": "v5_901",
                            "vod_name": "星际穿越",
                            "vod_remarks": "4K HDR",
                            "vod_year": "2014",
                        ]],
                    ])
                }
            }
            return V5MockHttpReply.text("Not Found", statusCode: 404)
        }

        let cmsClient = CmsClient(
            timeoutSeconds: 5,
            session: makeMockSession(),
            latencyTracker: SiteLatencyTracker()
        )

        // 1. JSON empty list stops immediately on request #1 (NOT 3 ac= retries)
        let emptyJsonSite = CmsSite(
            key: "v5_empty_json_site",
            name: "空结果JSON站",
            type: 1,
            api: "https://empty-json.cms.test/api.php/provide/vod/"
        )
        let jsonResults = try await cmsClient.search(site: emptyJsonSite, keyword: "不存在的影片")
        XCTAssertTrue(jsonResults.isEmpty)
        XCTAssertEqual(
            V5MockURLProtocol.requestCount(host: "empty-json.cms.test"),
            1,
            "Authoritative empty JSON list must complete in exactly 1 HTTP request"
        )

        // 2. XML empty list stops immediately on request #1 (NOT 3 ac= retries)
        let emptyXmlSite = CmsSite(
            key: "v5_empty_xml_site",
            name: "空结果XML站",
            type: 0,
            api: "https://empty-xml.cms.test/api.php/provide/vod/at/xml/"
        )
        let xmlResults = try await cmsClient.search(site: emptyXmlSite, keyword: "不存在的影片")
        XCTAssertTrue(xmlResults.isEmpty)
        XCTAssertEqual(
            V5MockURLProtocol.requestCount(host: "empty-xml.cms.test"),
            1,
            "Authoritative empty XML list must complete in exactly 1 HTTP request"
        )

        // 3. HTTP 500 on ac=detail still falls back to ac=videolist and succeeds on request #2
        let retrySite = CmsSite(
            key: "v5_retry_fallback_site",
            name: "错误回退站",
            type: 1,
            api: "https://retry.cms.test/api.php/provide/vod/"
        )
        let retryResults = try await cmsClient.search(site: retrySite, keyword: "星际穿越")
        XCTAssertEqual(retryResults.count, 1)
        XCTAssertEqual(retryResults.first?.id, "v5_901")
        XCTAssertEqual(retryResults.first?.title, "星际穿越")
        XCTAssertEqual(
            V5MockURLProtocol.requestCount(host: "retry.cms.test"),
            2,
            "HTTP 500 on ac=detail must fall back to ac=videolist in exactly 2 HTTP requests"
        )
    }

    // MARK: - 3. Streaming First-Hit Cross-Site Race & SiteLatencyTracker Speed Ranking

    func testStreamingFirstHitCrossSiteRaceAndLatencyRanking() async throws {
        defer { V5MockURLProtocol.reset() }

        // 3A. Isolated SiteLatencyTracker speed ranking + pinnedKeys priority
        let tracker = SiteLatencyTracker()
        let pinnedSite = CmsSite(key: "v5_rank_pinned", name: "置顶源", type: 1, api: "https://pinned.cms.test/api")
        let fastSite = CmsSite(key: "v5_rank_fast", name: "极速源", type: 1, api: "https://fast.cms.test/api")
        let slowRankSite = CmsSite(key: "v5_rank_slow", name: "慢速源", type: 1, api: "https://slow.cms.test/api")
        let failingSite = CmsSite(key: "v5_rank_fail", name: "故障源", type: 1, api: "https://fail.cms.test/api")

        tracker.record(siteKey: fastSite.key, latencyMs: 55, succeeded: true)
        tracker.record(siteKey: slowRankSite.key, latencyMs: 1_900, succeeded: true)
        tracker.record(siteKey: failingSite.key, latencyMs: 140, succeeded: false)
        tracker.record(siteKey: failingSite.key, latencyMs: 140, succeeded: false)
        tracker.record(siteKey: pinnedSite.key, latencyMs: 2_400, succeeded: true)

        XCTAssertLessThan(tracker.score(for: fastSite.key), tracker.score(for: slowRankSite.key))
        XCTAssertLessThan(tracker.score(for: slowRankSite.key), tracker.score(for: failingSite.key))

        let sortedSites = tracker.sortBySpeed(
            [failingSite, slowRankSite, pinnedSite, fastSite],
            pinnedKeys: [pinnedSite.key]
        )
        XCTAssertEqual(
            sortedSites.map(\.key),
            [pinnedSite.key, fastSite.key, slowRankSite.key, failingSite.key]
        )

        // 3B. streamPlayableDetailAcrossSites with slow (4.0s), fast_win (30ms+30ms), second_match (140ms), empty (20ms)
        V5MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V5MockHttpReply.text("Bad Request", statusCode: 400)
            }
            let ids = v5QueryItem("ids", in: url)

            if host == "slow.cms.test" {
                return V5MockHttpReply.json(
                    ["code": 1, "msg": "ok", "list": [["vod_id": "slow_1", "vod_name": "流浪地球2", "vod_year": "2023"]]],
                    delaySeconds: 4.0
                )
            }
            if host == "fast.cms.test" {
                if ids == "win_101" {
                    return V5MockHttpReply.json(
                        [
                            "code": 1,
                            "msg": "ok",
                            "list": [[
                                "vod_id": "win_101",
                                "vod_name": "流浪地球2",
                                "vod_year": "2023",
                                "vod_play_from": "极速M3U8",
                                "vod_play_url": "正片$https://cdn.marco.test/fast_win/earth2.m3u8",
                            ]],
                        ],
                        delaySeconds: 0.03
                    )
                }
                return V5MockHttpReply.json(
                    [
                        "code": 1,
                        "msg": "ok",
                        "list": [[
                            "vod_id": "win_101",
                            "vod_name": "流浪地球2",
                            "vod_year": "2023",
                            "vod_remarks": "4K",
                        ]],
                    ],
                    delaySeconds: 0.03
                )
            }
            if host == "second.cms.test" {
                if ids == "sec_202" {
                    return V5MockHttpReply.json(
                        [
                            "code": 1,
                            "msg": "ok",
                            "list": [[
                                "vod_id": "sec_202",
                                "vod_name": "流浪地球2",
                                "vod_year": "2023",
                                "vod_play_from": "备用M3U8",
                                "vod_play_url": "正片$https://cdn.marco.test/second/earth2.m3u8",
                            ]],
                        ],
                        delaySeconds: 0.03
                    )
                }
                return V5MockHttpReply.json(
                    [
                        "code": 1,
                        "msg": "ok",
                        "list": [[
                            "vod_id": "sec_202",
                            "vod_name": "流浪地球2",
                            "vod_year": "2023",
                            "vod_remarks": "1080P",
                        ]],
                    ],
                    delaySeconds: 0.14
                )
            }
            if host == "empty.cms.test" {
                return V5MockHttpReply.json(["code": 1, "msg": "ok", "list": []], delaySeconds: 0.02)
            }
            return V5MockHttpReply.text("Not Found", statusCode: 404)
        }

        let slowSite = CmsSite(key: "v5_race_slow", name: "超时慢站", type: 1, api: "https://slow.cms.test/api.php/provide/vod/")
        let fastWinSite = CmsSite(key: "v5_race_fast_win", name: "极速首命中站", type: 1, api: "https://fast.cms.test/api.php/provide/vod/")
        let secondMatchSite = CmsSite(key: "v5_race_second", name: "次优备选站", type: 1, api: "https://second.cms.test/api.php/provide/vod/")
        let emptySite = CmsSite(key: "v5_race_empty", name: "空响应站", type: 1, api: "https://empty.cms.test/api.php/provide/vod/")

        let cmsClient = CmsClient(
            timeoutSeconds: 5,
            session: makeMockSession(),
            latencyTracker: SiteLatencyTracker()
        )
        let targetVideo = CmsVideo(id: "msearch:v5_earth2", title: "流浪地球2", year: "2023")

        let startedAt = Date()
        let firstHitBox = V5LockedBox<(site: CmsSite, detail: CmsVideo, elapsed: TimeInterval)?>(nil)
        let additionalBox = V5LockedBox<[WorkSourceRef]>([])

        let winner = await cmsClient.streamPlayableDetailAcrossSites(
            video: targetVideo,
            sites: [slowSite, fastWinSite, secondMatchSite, emptySite],
            storage: nil,
            maxConcurrency: 4,
            perSiteSearchTimeoutSeconds: 0.45,
            perSiteDetailTimeoutSeconds: 1.0,
            onFirstPlayable: { site, detail in
                let elapsed = Date().timeIntervalSince(startedAt)
                firstHitBox.withLock { box in
                    if box == nil {
                        box = (site, detail, elapsed)
                    }
                }
            },
            onAdditionalSource: { sourceRef in
                additionalBox.withLock { list in
                    list.append(sourceRef)
                }
            }
        )

        let totalElapsed = Date().timeIntervalSince(startedAt)
        let firstHit = try XCTUnwrap(firstHitBox.value, "onFirstPlayable must fire for fast_win")
        XCTAssertEqual(firstHit.site.key, fastWinSite.key)
        XCTAssertEqual(firstHit.detail.lines.first?.episodes.first?.url, "https://cdn.marco.test/fast_win/earth2.m3u8")
        XCTAssertLessThan(
            firstHit.elapsed,
            1.0,
            "onFirstPlayable must resolve in < 1.0s without waiting for slow_site (actual: \(firstHit.elapsed)s)"
        )
        XCTAssertLessThan(
            totalElapsed,
            2.5,
            "Slow 4.0s site must be skipped by perSiteSearchTimeoutSeconds (actual total: \(totalElapsed)s)"
        )
        XCTAssertEqual(winner?.site.key, fastWinSite.key)

        let additionalSiteKeys = Set(additionalBox.value.map(\.site.key))
        XCTAssertTrue(
            additionalSiteKeys.contains(secondMatchSite.key),
            "onAdditionalSource must collect second_match as an additional source (got: \(additionalSiteKeys))"
        )
    }

    // MARK: - 4. Two-Stage Netdisk Share Expansion

    func testTwoStageNetdiskShareExpansion() async throws {
        defer { V5MockURLProtocol.reset() }

        V5MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V5MockHttpReply.text("Bad Request", statusCode: 400)
            }
            guard host == "quark.api.test" else {
                return V5MockHttpReply.text("Not Found", statusCode: 404)
            }
            if url.path.hasPrefix("/1/clouddrive/share/sharepage/token") {
                return V5MockHttpReply.json([
                    "status": 200,
                    "code": 0,
                    "data": ["stoken": "v5_stoken_ok"],
                ])
            }
            if url.path.hasPrefix("/1/clouddrive/share/sharepage/detail") {
                let pwdId = v5QueryItem("pwd_id", in: url) ?? "unknown"
                let isStage2 = (pwdId == "v5qkshare03" || pwdId == "v5qkshare04")
                return V5MockHttpReply.json(
                    [
                        "status": 200,
                        "code": 0,
                        "metadata": ["_total": 2],
                        "data": [
                            "share": ["title": "星际合集 \(pwdId)", "status": 1],
                            "list": [
                                [
                                    "fid": "\(pwdId)_ep02",
                                    "file_name": "Odyssey.\(pwdId).S01E02.2160p.HDR.mkv",
                                    "dir": false,
                                    "file_type": 1,
                                    "category": 1,
                                    "size": 4_100_000_000,
                                    "share_fid_token": "tok_\(pwdId)_2",
                                ],
                                [
                                    "fid": "\(pwdId)_ep01",
                                    "file_name": "Odyssey.\(pwdId).S01E01.2160p.DV.mkv",
                                    "dir": false,
                                    "file_type": 1,
                                    "category": 1,
                                    "size": 4_400_000_000,
                                    "share_fid_token": "tok_\(pwdId)_1",
                                ],
                            ],
                        ],
                    ],
                    delaySeconds: isStage2 ? 0.08 : 0.01
                )
            }
            return V5MockHttpReply.text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        let resilient = ResilientHttpClient(session: session)
        let quarkClient = QuarkDriveClient(httpClient: resilient, apiBaseUrl: "https://quark.api.test")
        let aliClient = AliShareClient(
            httpClient: resilient,
            apiBaseUrl: "https://ali.api.test",
            authBaseUrl: "https://ali.api.test",
            pdsBaseUrl: "https://ali.api.test"
        )
        let shareClient = CloudShareClient(
            httpClient: resilient,
            quarkClient: quarkClient,
            aliClient: aliClient,
            ucApiBaseUrl: "https://uc.api.test",
            baiduBaseUrl: "https://baidu.api.test",
            baiduMbdBaseUrl: "https://baidu.api.test",
            drive115ApiBaseUrl: "https://d115.api.test"
        )
        let cmsClient = CmsClient(
            timeoutSeconds: 5,
            session: session,
            cloudShareClient: shareClient,
            latencyTracker: SiteLatencyTracker()
        )

        let rawVideo = CmsVideo(
            id: "v5_share_vid_1",
            title: "星际奥德赛",
            lines: [
                CmsLine(id: "qk_line_1", name: "夸克线路A", episodes: [
                    CmsEpisode(name: "全集", url: "mmshare://https://pan.quark.cn/s/v5qkshare01"),
                ]),
                CmsLine(id: "qk_line_2", name: "夸克线路B", episodes: [
                    CmsEpisode(name: "全集", url: "mmshare://https://pan.quark.cn/s/v5qkshare02"),
                ]),
                CmsLine(id: "qk_line_3", name: "夸克线路C", episodes: [
                    CmsEpisode(name: "全集", url: "mmshare://https://pan.quark.cn/s/v5qkshare03"),
                ]),
                CmsLine(id: "qk_line_4", name: "夸克线路D", episodes: [
                    CmsEpisode(name: "全集", url: "mmshare://https://pan.quark.cn/s/v5qkshare04"),
                ]),
            ]
        )

        let stage2DeliveredBox = V5LockedBox<CmsVideo?>(nil)
        let stage1 = await cmsClient.expandMmShareLinesTwoStage(
            rawVideo,
            storage: nil,
            primaryLimit: 2,
            stage1TimeoutSeconds: 3.0,
            onRemainingExpanded: { merged in
                stage2DeliveredBox.withLock { box in
                    box = merged
                }
            }
        )

        // Stage 1: returns fast with primaryLimit = 2 expanded lines + originalFileName populated + remainingShareCount == 2
        XCTAssertFalse(stage1.hadTransientError)
        XCTAssertEqual(stage1.remainingShareCount, 2)
        XCTAssertEqual(stage1.video.lines.count, 2, "Stage 1 must expand primaryLimit=2 share lines first")
        for line in stage1.video.lines {
            XCTAssertEqual(line.episodes.count, 2)
            XCTAssertTrue(line.episodes[0].originalFileName.contains("S01E01"))
            XCTAssertTrue(line.episodes[0].originalFileName.contains("2160p"))
            XCTAssertTrue(line.episodes[0].url.hasPrefix("mmwogg://quark"))
            XCTAssertTrue(line.episodes[1].originalFileName.contains("S01E02"))
        }

        // Wait up to 3.0s for async Stage 2 callback to deliver all 4 expanded lines
        let deadline = Date().addingTimeInterval(3.0)
        while stage2DeliveredBox.value == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let mergedVideo = try XCTUnwrap(
            stage2DeliveredBox.value,
            "onRemainingExpanded must deliver the merged 4-line CmsVideo asynchronously"
        )
        XCTAssertEqual(mergedVideo.lines.count, 4, "Stage 2 callback must contain all 4 expanded share lines")
        XCTAssertEqual(
            Set(mergedVideo.lines.map(\.name)),
            Set(["夸克线路A", "夸克线路B", "夸克线路C", "夸克线路D"])
        )
        for line in mergedVideo.lines {
            XCTAssertEqual(line.episodes.count, 2)
            XCTAssertFalse(line.episodes[0].originalFileName.isEmpty)
            XCTAssertTrue(line.episodes[0].url.hasPrefix("mmwogg://quark"))
        }
    }

    // MARK: - 5. Concurrent Multi-Parse Race & PlaybackStreamPrewarmer Deduplication

    func testConcurrentMultiParseRaceAndStreamPrewarmer() async throws {
        defer { V5MockURLProtocol.reset() }

        V5MockURLProtocol.setHandler { request in
            guard let url = request.url, let host = url.host?.lowercased() else {
                return V5MockHttpReply.text("Bad Request", statusCode: 400)
            }
            if host == "parse1.cms.test" {
                return V5MockHttpReply.json(
                    ["code": 200, "url": "https://cdn.marco.test/slow_parse/ep01.m3u8"],
                    delaySeconds: 3.5
                )
            }
            if host == "parse2.cms.test" {
                return V5MockHttpReply.text("Internal Server Error", statusCode: 500)
            }
            if host == "parse3.cms.test" {
                return V5MockHttpReply.json(
                    [
                        "code": 200,
                        "url": "https://cdn.marco.test/fast_parse3/winner.m3u8",
                        "header": ["Referer": "https://player.marco.test/"],
                    ],
                    delaySeconds: 0.03
                )
            }
            return V5MockHttpReply.text("Not Found", statusCode: 404)
        }

        let cmsClient = CmsClient(
            timeoutSeconds: 6,
            session: makeMockSession(),
            latencyTracker: SiteLatencyTracker()
        )
        let site = CmsSite(
            key: "v5_parse_race_site",
            name: "多解析并发测试站",
            type: 1,
            api: "https://vod.cms.test/api.php/provide/vod/"
        )
        let episode = CmsEpisode(
            name: "第01集",
            url: "https://portal.cms.test/watch/ep01.html"
        )
        let line = CmsLine(id: "v5_parse_line_1", name: "官方极速解析", episodes: [episode])
        let parses: [CmsParse] = [
            CmsParse(name: "慢速解析1", url: "https://parse1.cms.test/jx?url=", type: 1),
            CmsParse(name: "故障解析2", url: "https://parse2.cms.test/jx?url=", type: 1),
            CmsParse(name: "极速解析3", url: "https://parse3.cms.test/jx?url=", type: 1),
        ]

        // 5A. Direct concurrent multi-parse race resolves to parse3 in < 1.2s
        let raceStart = Date()
        let resolved = try await cmsClient.resolvePlayableStream(
            site: site,
            lineName: line.name,
            episode: episode,
            parses: parses
        )
        let raceElapsed = Date().timeIntervalSince(raceStart)
        XCTAssertLessThan(
            raceElapsed,
            1.2,
            "Concurrent parse race must resolve via parse3 without waiting for parse1's 3.5s delay (actual: \(raceElapsed)s)"
        )
        XCTAssertEqual(resolved.playableUrl.absoluteString, "https://cdn.marco.test/fast_parse3/winner.m3u8")
        XCTAssertEqual(resolved.headers["Referer"], "https://player.marco.test/")

        // 5B. PlaybackStreamPrewarmer deduplicates and serves cached playback without repeat network hits
        let prewarmer = PlaybackStreamPrewarmer(ttlSeconds: 60.0, maxEntries: 8)
        let prewarmEpisode = CmsEpisode(
            name: "第02集",
            url: "https://portal.cms.test/watch/ep02.html"
        )
        let prewarmLine = CmsLine(id: "v5_parse_line_2", name: "官方极速解析", episodes: [prewarmEpisode])
        let parse3CountBefore = V5MockURLProtocol.requestCount(host: "parse3.cms.test")

        prewarmer.prewarm(
            site: site,
            line: prewarmLine,
            episode: prewarmEpisode,
            cmsClient: cmsClient,
            parses: parses
        )
        // Duplicate prewarm while in-flight must deduplicate cleanly
        prewarmer.prewarm(
            site: site,
            line: prewarmLine,
            episode: prewarmEpisode,
            cmsClient: cmsClient,
            parses: parses
        )

        let firstPrewarmed = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: site.key,
            lineId: prewarmLine.id,
            episodeUrl: prewarmEpisode.url,
            timeoutSeconds: 2.0
        )
        let unwrappedFirst = try XCTUnwrap(firstPrewarmed, "takeOrAwaitPrewarmed must return the prewarmed stream")
        XCTAssertEqual(unwrappedFirst.playableUrl.absoluteString, "https://cdn.marco.test/fast_parse3/winner.m3u8")
        XCTAssertEqual(prewarmer.cachedEntryCount(), 1)

        let parse3CountAfterFirst = V5MockURLProtocol.requestCount(host: "parse3.cms.test")
        XCTAssertEqual(parse3CountAfterFirst, parse3CountBefore + 1)

        // Subsequent takeOrAwaitPrewarmed & prewarm hits memory cache with ZERO repeat network calls
        prewarmer.prewarm(
            site: site,
            line: prewarmLine,
            episode: prewarmEpisode,
            cmsClient: cmsClient,
            parses: parses
        )
        let cachedHit = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: site.key,
            lineId: prewarmLine.id,
            episodeUrl: prewarmEpisode.url,
            timeoutSeconds: 0.5
        )
        let syncCachedHit = prewarmer.cachedPlayback(
            siteKey: site.key,
            lineId: prewarmLine.id,
            episodeUrl: prewarmEpisode.url
        )
        XCTAssertEqual(cachedHit, unwrappedFirst)
        XCTAssertEqual(syncCachedHit, unwrappedFirst)
        XCTAssertEqual(
            V5MockURLProtocol.requestCount(host: "parse3.cms.test"),
            parse3CountAfterFirst,
            "Cached prewarmed playback must not repeat network parse resolution"
        )

        prewarmer.invalidateAll()
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0)
        XCTAssertNil(prewarmer.cachedPlayback(siteKey: site.key, lineId: prewarmLine.id, episodeUrl: prewarmEpisode.url))
    }

    // MARK: - 6. Player Toolbar Default Order, Normalization & Storage Persistence

    func testPlayerToolbarDefaultOrderAndPersistenceNormalization() {
        XCTAssertEqual(
            PlaybackPreferences.defaultToolbarItems,
            ["episodes", "lines", "speed", "engine", "danmu_subtitle", "aspect", "fullscreen", "more"]
        )

        // Normalization: deduplicates, strips unknown IDs, trims whitespace, and always pins "more" last
        let normalized = PlaybackPreferences.normalizeToolbarItems([
            "more",
            "speed",
            "unknown_ghost_button",
            "episodes",
            "speed",
            "  pip ",
            "more",
            "anime4k",
            "not_a_real_id",
        ])
        XCTAssertEqual(normalized, ["speed", "episodes", "pip", "anime4k", "more"])

        // Defaults cleanly on empty or invalid-only input
        XCTAssertEqual(PlaybackPreferences.normalizeToolbarItems([]), PlaybackPreferences.defaultToolbarItems)
        XCTAssertEqual(
            PlaybackPreferences.normalizeToolbarItems(["more", "invalid_a", "invalid_b"]),
            PlaybackPreferences.defaultToolbarItems
        )

        // Persist a custom drag-reordered toolbar via IOSStorageManager & reload fresh instance
        let storageDir = tempRoot.appendingPathComponent("v5_toolbar_persist", isDirectory: true)
        let customOrder = ["fullscreen", "danmu_subtitle", "anime4k", "pip", "speed", "lines", "episodes", "more"]

        let storageA = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        storageA.updatePreferences { prefs in
            prefs.iosPlayerToolbarItems = PlaybackPreferences.normalizeToolbarItems(customOrder)
        }
        XCTAssertEqual(storageA.preferences().iosPlayerToolbarItems, customOrder)

        let storageB = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        XCTAssertEqual(storageB.preferences().iosPlayerToolbarItems, customOrder)

        // Even if un-normalized items are saved, decoding on reload normalizes & pins "more" last
        storageB.updatePreferences { prefs in
            prefs.iosPlayerToolbarItems = ["more", "audio", "pip", "audio", "bogus_item"]
        }
        let storageC = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        XCTAssertEqual(storageC.preferences().iosPlayerToolbarItems, ["audio", "pip", "more"])
    }

    // MARK: - 7. Dynamic Island & Favorite Expanded Capsule Safe Docking Geometry

    func testDynamicIslandFavoriteCapsuleSafeDockingMath() {
        let deviceMatrices: [(label: String, width: Double, safeAreaTop: Double, expectDynamicIsland: Bool)] = [
            ("iPhone 16 Pro", 393.0, 59.0, true),
            ("iPhone 15 Pro Max", 430.0, 59.0, true),
            ("iPhone SE", 375.0, 20.0, false),
            ("iPad", 1024.0, 24.0, false),
            ("Landscape", 852.0, 0.0, false),
        ]

        for device in deviceMatrices {
            let capsule = DynamicIslandDockingMath.favoriteExpandedCapsuleRect(
                windowWidth: device.width,
                safeAreaTop: device.safeAreaTop
            )
            let islandPill = DynamicIslandDockingMath.islandPillRect(
                windowWidth: device.width,
                safeAreaTop: device.safeAreaTop
            )
            let localContent = DynamicIslandDockingMath.favoriteExpandedContentLocalRect(
                capsuleWidth: capsule.width,
                capsuleHeight: capsule.height,
                safeAreaTop: device.safeAreaTop
            )

            XCTAssertEqual(capsule.midX, device.width * 0.5, accuracy: 0.001, "\(device.label) capsule must be horizontally centered")

            if device.expectDynamicIsland {
                XCTAssertEqual(islandPill.y, 11.0, accuracy: 0.001, "\(device.label) islandPill y must be 11pt")
                XCTAssertEqual(islandPill.width, 126.0, accuracy: 0.001)
                XCTAssertEqual(islandPill.height, 37.0, accuracy: 0.001)
                XCTAssertEqual(capsule.minY, 11.0, accuracy: 0.001, "\(device.label) V6 OLED capsule must lock minY at 11.0pt")
                XCTAssertEqual(capsule.width, min(356.0, device.width - 24.0), accuracy: 0.001)
                XCTAssertEqual(capsule.height, 96.0, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(
                    localContent.minY,
                    DynamicIslandDockingMath.expandedLowerChamberTop,
                    "\(device.label) lower content chamber must stay strictly below 0..38pt cutout clearance"
                )
            } else {
                XCTAssertEqual(
                    islandPill.y,
                    max(10.0, device.safeAreaTop + 6.0),
                    accuracy: 0.001,
                    "\(device.label) non-island pill y mismatch"
                )
                XCTAssertEqual(
                    capsule.minY,
                    max(device.safeAreaTop + 6.0, 14.0),
                    accuracy: 0.001,
                    "\(device.label) non-island capsule minY mismatch"
                )
            }
        }

        let detailOrigin = DynamicIslandDockingMath.detailTransitionOriginRect(
            windowWidth: 393.0,
            safeAreaTop: 59.0
        )
        XCTAssertEqual(detailOrigin.x, 393.0 / 2.0 - 63.0, accuracy: 0.001)
        XCTAssertEqual(detailOrigin.y, 11.0, accuracy: 0.001)
        XCTAssertEqual(detailOrigin.width, 126.0, accuracy: 0.001)
        XCTAssertEqual(detailOrigin.height, 37.0, accuracy: 0.001)
    }
}
