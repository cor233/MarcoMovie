// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// V18 Comprehensive Core Verification Suite:
// 1. UC Netdisk Dual QR (PC Cookie + TV OpenAPI Token) & Credential Sync
// 2. Subtitle Charset Detection (UTF-8/UTF-16/GB18030/BIG5), ASS/VTT/SRT Codec & Netdisk Companion Resolution
// 3. "我的资源库" Home Visibility Toggle & Section Ordering Preferences
// 4. Quark & Baidu 0.7.12 Parity + PlaybackStreamPrewarmer Netdisk Transfer Guard

import CryptoKit
import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Isolated Thread-Safe Test Utilities

private final class V18LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        self.storage = initial
    }

    var value: T {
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

    @discardableResult
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private final class V18MockURLProtocol: URLProtocol, @unchecked Sendable {
    struct MockResponse {
        let statusCode: Int
        let headers: [String: String]
        let body: Data

        static func json(
            _ object: Any,
            statusCode: Int = 200,
            headers: [String: String] = [:]
        ) -> MockResponse {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
            var merged = headers
            if merged["Content-Type"] == nil {
                merged["Content-Type"] = "application/json; charset=utf-8"
            }
            return MockResponse(statusCode: statusCode, headers: merged, body: data)
        }

        static func text(
            _ text: String,
            statusCode: Int = 200,
            headers: [String: String] = [:]
        ) -> MockResponse {
            var merged = headers
            if merged["Content-Type"] == nil {
                merged["Content-Type"] = "text/plain; charset=utf-8"
            }
            return MockResponse(statusCode: statusCode, headers: merged, body: Data(text.utf8))
        }
    }

    private static let handlerLock = NSLock()
    private static var requestHandler: ((URLRequest) -> MockResponse)?

    static func setHandler(_ handler: ((URLRequest) -> MockResponse)?) {
        handlerLock.lock()
        requestHandler = handler
        handlerLock.unlock()
    }

    static func reset() {
        setHandler(nil)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.handlerLock.lock()
        let handler = Self.requestHandler
        Self.handlerLock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = handler?(request) ?? MockResponse.text("Not Found", statusCode: 404)
        let http = HTTPURLResponse(
            url: url,
            statusCode: response.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: response.headers
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !response.body.isEmpty {
            client?.urlProtocol(self, didLoad: response.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - V18 Test Case

final class V18UcSubtitlesLibraryAndNetdiskParityTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        V18MockURLProtocol.reset()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v18_\(prefix)_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func makeTempStorage(name: String) throws -> IOSStorageManager {
        let dir = try makeTempDir(name)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V18MockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        return URLSession(configuration: cfg)
    }

    private static func readBodyString(from request: URLRequest) -> String {
        if let body = request.httpBody, !body.isEmpty {
            return String(decoding: body, as: UTF8.self)
        }
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n > 0 {
                    data.append(buf, count: n)
                } else {
                    break
                }
            }
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }

    // MARK: - Test 01: UC Dual QR (PC Cookie + TV Token), OpenAPI Playback & Sync

    func test01_UcDualQrTvOpenApiPlaybackAndCredentialSync() async throws {
        let samplePcCookie = "__pus=uc_v18_pus_abcdef123456; __puus=uc_v18_puus_987654fedcba"
        let sampleAccess = "uc_tv_access_v18_token_alpha_001"
        let sampleRefresh = "uc_tv_refresh_v18_token_beta_002"
        let sampleDeviceId = "d0123456789abcdef0123456789abcde"
        let futureExpiryMs = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000

        // 1A. Lossless dual-credential merge in BOTH orders (PC -> +TV and TV -> +PC)
        let mergedPcThenTv = NetdiskService.mergeUcDualCredential(
            existing: samplePcCookie,
            tvAccessToken: sampleAccess,
            tvRefreshToken: sampleRefresh,
            tvDeviceId: sampleDeviceId,
            tvExpiresAtMs: futureExpiryMs
        )
        let parsedA = NetdiskService.parseUcDualCredential(mergedPcThenTv)
        XCTAssertTrue(parsedA.hasPcCookie)
        XCTAssertTrue(parsedA.hasTvToken)
        XCTAssertTrue(parsedA.isDualReady)
        XCTAssertEqual(parsedA.pcCookie, samplePcCookie)
        XCTAssertEqual(parsedA.tvAccessToken, sampleAccess)
        XCTAssertEqual(parsedA.tvRefreshToken, sampleRefresh)
        XCTAssertEqual(parsedA.tvDeviceId, sampleDeviceId)
        XCTAssertEqual(parsedA.tvExpiresAtMs, futureExpiryMs)

        let tvOnlyJson = NetdiskService.mergeUcDualCredential(
            existing: nil,
            tvAccessToken: sampleAccess,
            tvRefreshToken: sampleRefresh,
            tvDeviceId: sampleDeviceId,
            tvExpiresAtMs: futureExpiryMs
        )
        let parsedTvOnly = NetdiskService.parseUcDualCredential(tvOnlyJson)
        XCTAssertFalse(parsedTvOnly.hasPcCookie)
        XCTAssertTrue(parsedTvOnly.hasTvToken)
        XCTAssertFalse(parsedTvOnly.isDualReady)
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "uc", credential: tvOnlyJson))
        XCTAssertEqual(NetdiskSessionValidator.extractCookieHeader(driveKey: "uc", credential: tvOnlyJson), "")

        let mergedTvThenPc = NetdiskService.mergeUcDualCredential(
            existing: tvOnlyJson,
            pcCookie: samplePcCookie
        )
        let parsedB = NetdiskService.parseUcDualCredential(mergedTvThenPc)
        XCTAssertTrue(parsedB.isDualReady)
        XCTAssertEqual(parsedB.pcCookie, samplePcCookie)
        XCTAssertEqual(parsedB.tvAccessToken, sampleAccess)
        XCTAssertEqual(parsedB.tvRefreshToken, sampleRefresh)
        XCTAssertEqual(parsedB.tvDeviceId, sampleDeviceId)
        XCTAssertEqual(
            NetdiskSessionValidator.extractCookieHeader(driveKey: "uc", credential: mergedTvThenPc),
            samplePcCookie
        )

        // 1B. Deterministic UC TV OpenAPI signature math (SHA256 x-pan-token & MD5 req_id)
        let fixedTs: Int64 = 1_710_000_000_123
        let signed = NetdiskService.buildUcTvSignedHeaders(
            method: "get",
            pathname: "/oauth/authorize",
            deviceId: sampleDeviceId,
            timestampMs: fixedTs
        )
        let expectedReqId = Insecure.MD5.hash(data: Data("\(sampleDeviceId)\(fixedTs)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let expectedPanToken = SHA256.hash(data: Data("GET&/oauth/authorize&\(fixedTs)&\(NetdiskService.ucTvSignKey)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(signed.reqId, expectedReqId)
        XCTAssertEqual(signed.timestamp, "\(fixedTs)")
        XCTAssertEqual(signed.headers["x-pan-tm"], "\(fixedTs)")
        XCTAssertEqual(signed.headers["x-pan-token"], expectedPanToken)
        XCTAssertEqual(signed.headers["x-pan-client-id"], NetdiskService.ucTvClientId)

        // 1C. Mocked UC TV QR start -> poll (waiting -> confirmed + extscreen token exchange) -> refresh
        let codePollCount = V18LockedBox<Int>(0)
        let tokenExchangeBodies = V18LockedBox<[String]>([])
        let downloadAttempts = V18LockedBox<Int>(0)
        let forceEmptyDownloadUrl = V18LockedBox<Bool>(false)
        let ucOriginalUrl = "https://cdn.marco.test/uc/tv_original_4k_remux.mkv"
        let ucStreaming4kUrl = "https://cdn.marco.test/uc/tv_stream_4k.m3u8"

        V18MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            let host = (url.host ?? "").lowercased()
            let path = url.path
            let query = url.query ?? ""

            if host == NetdiskService.ucTvOpenApiHost && path == "/oauth/authorize" {
                XCTAssertEqual(req.value(forHTTPHeaderField: "x-pan-client-id"), NetdiskService.ucTvClientId)
                XCTAssertFalse((req.value(forHTTPHeaderField: "x-pan-token") ?? "").isEmpty)
                return .json([
                    "status": 0,
                    "qr_data": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=",
                    "query_token": "uc_qt_v18_001",
                ])
            }
            if host == NetdiskService.ucTvOpenApiHost && path == "/oauth/code" {
                let attempt = codePollCount.withLock { c -> Int in
                    c += 1
                    return c
                }
                if attempt == 1 {
                    return .json(["status": -1, "errno": 11003, "error_info": "扫码未确认"])
                }
                return .json(["status": 0, "code": "uc_tv_oauth_code_v18"])
            }
            if host == NetdiskService.ucTvTokenExchangeHost && path == "/ucdrive/token" {
                let bodyStr = Self.readBodyString(from: req)
                tokenExchangeBodies.withLock { $0.append(bodyStr) }
                if bodyStr.contains("refresh_token") {
                    return .json([
                        "code": 200,
                        "data": [
                            "access_token": "uc_tv_refreshed_access_v18_999",
                            "refresh_token": "uc_tv_refreshed_refresh_v18_999",
                            "expires_in": 7200,
                        ],
                    ])
                }
                return .json([
                    "code": 200,
                    "data": [
                        "access_token": sampleAccess,
                        "refresh_token": sampleRefresh,
                        "expires_in": 3600,
                    ],
                ])
            }
            if host == NetdiskService.ucTvOpenApiHost && path == "/file" {
                if query.contains("method=download") {
                    let attempt = downloadAttempts.withLock { c -> Int in
                        c += 1
                        return c
                    }
                    if forceEmptyDownloadUrl.value {
                        return .json(["status": 0, "data": ["download_url": ""]])
                    }
                    if attempt == 1 {
                        // Simulate expired access_token (errno 10001) to trigger automatic refresh + retry
                        return .json(["status": -1, "errno": 10001, "error_info": "invalid access_token"])
                    }
                    XCTAssertTrue(
                        query.contains("access_token=uc_tv_refreshed_access_v18_999"),
                        "Retry after errno 10001 must send refreshed access_token"
                    )
                    return .json(["status": 0, "data": ["download_url": ucOriginalUrl]])
                }
                if query.contains("method=streaming") {
                    return .json([
                        "status": 0,
                        "data": [
                            "video_info": [
                                ["resolution": "high", "height": 720, "url": "https://cdn.marco.test/uc/tv_720.m3u8"],
                                ["resolution": "4k", "height": 2160, "url": ucStreaming4kUrl],
                            ],
                        ],
                    ])
                }
            }

            // UC share listing + PC cookie 0000temp transfer endpoints
            if path == "/1/clouddrive/share/sharepage/token" {
                return .json(["status": 200, "code": 0, "data": ["stoken": "uc_stoken_v18+ok/1="]])
            }
            if path == "/1/clouddrive/share/sharepage/detail" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "share": ["title": "UC V18 双扫码原画测试", "status": 1],
                        "list": [[
                            "fid": "uc_vid_fid_01",
                            "file_name": "Dune.2160p.REMUX.HDR.mkv",
                            "size": 88_000_000,
                            "category": 1,
                            "dir": false,
                            "share_fid_token": "uc_sft_v18_01",
                        ]],
                    ],
                    "metadata": ["_total": 1],
                ])
            }
            if path == "/1/clouddrive/file/sort" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "list": [[
                            "fid": "uc_temp_dir_fid_0000",
                            "file_name": "0000temp",
                            "dir": true,
                            "file_type": 0,
                        ]],
                    ],
                ])
            }
            if path == "/1/clouddrive/share/sharepage/save" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "task_id": "uc_save_task_01",
                        "save_as": ["save_as_top_fids": ["uc_owned_fid_v18_01"]],
                    ],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let mockSession = makeMockSession()
        defer { mockSession.invalidateAndCancel() }
        let netdiskService = NetdiskService(session: mockSession)

        let qrSession = try await netdiskService.startUcTvQrSession(existingDeviceId: sampleDeviceId)
        XCTAssertEqual(qrSession.driveKey, "uc_tv")
        XCTAssertEqual(qrSession.token, "uc_qt_v18_001")
        XCTAssertEqual(qrSession.ck, sampleDeviceId)
        XCTAssertTrue(qrSession.qrUrl.hasPrefix("data:image/png;base64,"))

        let poll1 = try await netdiskService.pollUcTvQrSession(qrSession)
        XCTAssertEqual(poll1.state, .waiting)

        let poll2 = try await netdiskService.pollUcTvQrSession(qrSession)
        XCTAssertEqual(poll2.state, .confirmed)
        let polledDual = NetdiskService.parseUcDualCredential(poll2.credential)
        XCTAssertEqual(polledDual.tvAccessToken, sampleAccess)
        XCTAssertEqual(polledDual.tvRefreshToken, sampleRefresh)
        XCTAssertEqual(polledDual.tvDeviceId, sampleDeviceId)

        let refreshedDirect = try await netdiskService.refreshUcTvToken(
            refreshToken: sampleRefresh,
            deviceId: sampleDeviceId
        )
        XCTAssertEqual(refreshedDirect.tvAccessToken, "uc_tv_refreshed_access_v18_999")
        XCTAssertEqual(refreshedDirect.tvRefreshToken, "uc_tv_refreshed_refresh_v18_999")

        // 1D. CloudShareClient.resolvePlayback UC dual mode: PC Cookie transfer + TV OpenAPI download (with errno 10001 auto-refresh) + streaming fallback
        let storage = try makeTempStorage(name: "uc_dual_storage")
        try storage.setNetdiskCredential(mergedPcThenTv, for: "uc")

        let cloudClient = CloudShareClient(session: mockSession, netdiskService: netdiskService)
        let resolvedOriginal = try await cloudClient.resolvePlayback(
            rawUrl: "https://drive.uc.cn/s/ucv18dual01",
            storage: storage
        )
        XCTAssertEqual(resolvedOriginal.playableUrl.absoluteString, ucOriginalUrl)
        XCTAssertEqual(resolvedOriginal.kernelLabel, "UC TV 原画极速")
        XCTAssertEqual(downloadAttempts.value, 2, "errno 10001 must trigger auto-refresh and 1 retry")

        // Persisted credential in storage must retain PC Cookie while updating rotated TV Token
        let persistedAfterRefresh = NetdiskService.parseUcDualCredential(storage.netdiskCredential(for: "uc"))
        XCTAssertEqual(persistedAfterRefresh.pcCookie, samplePcCookie)
        XCTAssertEqual(persistedAfterRefresh.tvAccessToken, "uc_tv_refreshed_access_v18_999")
        XCTAssertEqual(persistedAfterRefresh.tvRefreshToken, "uc_tv_refreshed_refresh_v18_999")

        // Streaming fallback when method=download returns no download_url
        forceEmptyDownloadUrl.value = true
        let resolvedStreaming = try await cloudClient.resolvePlayback(
            rawUrl: "https://drive.uc.cn/s/ucv18dual01",
            storage: storage
        )
        XCTAssertEqual(resolvedStreaming.playableUrl.absoluteString, ucStreaming4kUrl)
        XCTAssertEqual(resolvedStreaming.kernelLabel, "UC TV 极速流")
        XCTAssertEqual(resolvedStreaming.resolutionBadge, "4K HDR")

        // 1E. NetdiskCredentialSyncBridge & CatpawSourceHost full dual-credential sync
        let combined = NetdiskCredentialSyncBridge.buildCombinedConfigObject(storage: storage)
        XCTAssertEqual(combined["uc_cookie"] as? String, samplePcCookie)
        XCTAssertEqual(combined["uc_token"] as? String, "uc_tv_refreshed_refresh_v18_999")
        XCTAssertFalse(((combined["Wex_ucpan_token"] as? String) ?? "").isEmpty)
        XCTAssertEqual(combined["Wex_ucpan_device_id"] as? String, sampleDeviceId)
        let panUc = try XCTUnwrap((combined["pan"] as? [String: [String: String]])?["uc"])
        XCTAssertEqual(panUc["cookie"], samplePcCookie)
        XCTAssertEqual(panUc["refreshToken"], "uc_tv_refreshed_refresh_v18_999")
        XCTAssertEqual(panUc["accessToken"], "uc_tv_refreshed_access_v18_999")
        XCTAssertEqual(panUc["deviceId"], sampleDeviceId)

        let virtualUcToken = try XCTUnwrap(
            NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: "http://localhost:9978/file/uc_token.txt",
                storage: storage
            )
        )
        let virtualUcTokenText = String(decoding: virtualUcToken.data, as: UTF8.self)
        XCTAssertTrue(virtualUcTokenText.contains("uc_tv_refreshed_refresh_v18_999"))

        let virtualUcCookie = try XCTUnwrap(
            NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: "http://localhost:9978/file/uc_cookie.txt",
                storage: storage
            )
        )
        XCTAssertEqual(String(decoding: virtualUcCookie.data, as: UTF8.self), samplePcCookie)

        let catpawDir = try makeTempDir("catpaw_uc_sync")
        let catpawHost = CatpawSourceHost(rootDirectory: catpawDir, session: mockSession)
        let writtenFiles = await catpawHost.syncNetdiskConfig(from: storage)
        XCTAssertGreaterThan(writtenFiles, 0)
        let writtenUcCookie = try String(contentsOf: catpawDir.appendingPathComponent("uc_cookie.txt"), encoding: .utf8)
        let writtenUcToken = try String(contentsOf: catpawDir.appendingPathComponent("uc_token.txt"), encoding: .utf8)
        XCTAssertEqual(writtenUcCookie, samplePcCookie)
        XCTAssertTrue(writtenUcToken.contains("uc_tv_refreshed_refresh_v18_999"))
        let wexData = try Data(contentsOf: catpawDir.appendingPathComponent("wexfnwconfig.json"))
        let wexJson = try XCTUnwrap(JSONSerialization.jsonObject(with: wexData) as? [String: Any])
        XCTAssertEqual(wexJson["uc_cookie"] as? String, samplePcCookie)
        XCTAssertEqual(wexJson["Wex_ucpan_device_id"] as? String, sampleDeviceId)
        XCTAssertFalse(((wexJson["Wex_ucpan_token"] as? String) ?? "").isEmpty)
    }

    // MARK: - Test 02: Subtitles Charset Detection, ASS/VTT/SRT Codec & Netdisk Companion Resolution

    func test02_SubtitlesCharsetDetectionCodecAndNetdiskCompanionResolution() async throws {
        let sampleZhSrt = """
        1
        00:00:01,000 --> 00:00:04,000
        你好世界，这是一条中文字幕。

        2
        00:00:05,000 --> 00:00:08,500
        第二句台词测试。
        """

        // 2A. UTF-8 with BOM
        var utf8BomData = Data([0xEF, 0xBB, 0xBF])
        utf8BomData.append(Data(sampleZhSrt.utf8))
        let decodedUtf8Bom = SubtitleDocumentCodec.decodeSubtitleData(utf8BomData)
        XCTAssertTrue(decodedUtf8Bom.contains("你好世界，这是一条中文字幕。"))
        XCTAssertEqual(SubtitleDocumentCodec.parse(decodedUtf8Bom).count, 2)

        // 2B. UTF-16LE with BOM, UTF-16BE with BOM, and BOM-less UTF-16LE
        let utf16LeBom = try XCTUnwrap(sampleZhSrt.data(using: .utf16LittleEndian))
        var withLeBom = Data([0xFF, 0xFE])
        withLeBom.append(utf16LeBom)
        XCTAssertTrue(SubtitleDocumentCodec.decodeSubtitleData(withLeBom).contains("你好世界"))
        XCTAssertTrue(SubtitleDocumentCodec.decodeSubtitleData(utf16LeBom).contains("你好世界"))

        let utf16BeRaw = try XCTUnwrap(sampleZhSrt.data(using: .utf16BigEndian))
        var withBeBom = Data([0xFE, 0xFF])
        withBeBom.append(utf16BeRaw)
        XCTAssertTrue(SubtitleDocumentCodec.decodeSubtitleData(withBeBom).contains("你好世界"))

        // 2C. GB18030 / GBK & BIG5 Chinese subtitle files (no BOM)
        let gb18030Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let gbData = try XCTUnwrap(sampleZhSrt.data(using: gb18030Encoding))
        let decodedGb = SubtitleDocumentCodec.decodeSubtitleData(gbData)
        XCTAssertTrue(decodedGb.contains("你好世界，这是一条中文字幕。"), "GB18030/GBK subtitle must decode without mojibake")
        XCTAssertEqual(SubtitleDocumentCodec.parse(decodedGb).count, 2)

        let big5Srt = """
        1
        00:00:02,000 --> 00:00:05,000
        繁體中文字幕測試成功
        """
        let big5Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            )
        )
        let big5Data = try XCTUnwrap(big5Srt.data(using: big5Encoding))
        let decodedBig5 = SubtitleDocumentCodec.decodeSubtitleData(big5Data)
        XCTAssertTrue(decodedBig5.contains("繁體中文字幕測試成功"), "BIG5 subtitle must decode cleanly")

        // 2D. ASS-before-SRT parsing (even when dialogue contains "-->"), WebVTT NOTE/STYLE skipping & overlapping cues
        let assWithArrow = """
        [Script Info]
        Title: V18 ASS Arrow Test

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:05.00,Default,,0,0,0,,方向 --> 右侧\\N下一行\\h空格
        Dialogue: 0,0:00:03.00,0:00:07.00,Default,,0,0,0,,重叠字幕条
        """
        let assCues = SubtitleDocumentCodec.parse(assWithArrow)
        XCTAssertEqual(assCues.count, 2, "ASS containing '-->' must parse via ASS parser, not SRT")
        XCTAssertEqual(assCues[0].text, "方向 --> 右侧\n下一行 空格")
        XCTAssertEqual(SubtitleDocumentCodec.activeCue(in: assCues, at: 2_000)?.text, "方向 --> 右侧\n下一行 空格")
        XCTAssertEqual(SubtitleDocumentCodec.activeCue(in: assCues, at: 6_000)?.text, "重叠字幕条")

        let vttWithMetadata = """
        WEBVTT

        NOTE
        Generated by V18 suite
        00:00:00.000 --> 00:00:99.000

        STYLE
        ::cue { color: white; }

        00:00:10.000 --> 00:00:14.000
        正式 <i>WebVTT</i> 字幕
        """
        let vttCues = SubtitleDocumentCodec.parse(vttWithMetadata)
        XCTAssertEqual(vttCues.count, 1)
        XCTAssertEqual(vttCues[0].text, "正式 WebVTT 字幕")

        // 2E. Netdisk companion subtitle resolution (mmwogg://quark + mmcloud://baidu) via NetdiskShareResolver & CmsClient
        let expectedQuarkSubUrl = "https://cdn.marco.test/sub/movie_v18_quark.zh.srt"
        let expectedBaiduSubUrl = "https://cdn.marco.test/sub/movie_v18_baidu.zh.ass"

        V18MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            let path = url.path

            if path == "/1/clouddrive/member" {
                return .json(["status": 200, "code": 0, "data": ["member_type": "SVIP", "total_capacity": 10_000_000_000]])
            }
            if path == "/1/clouddrive/file/sort" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["list": [["fid": "qk_tmp_sub_01", "file_name": "0000temp", "dir": true, "file_type": 0]]],
                ])
            }
            if path == "/1/clouddrive/share/sharepage/save" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["save_as": ["save_as_top_fids": ["qk_owned_sub_fid_01"]]],
                ])
            }
            if path == "/1/clouddrive/file/download" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [["fid": "qk_owned_sub_fid_01", "download_url": expectedQuarkSubUrl]],
                ])
            }
            if path == "/userx/v1/info/get" {
                return .json(["errno": 0, "data": ["fields": ["uid": "bd_uid_v18_sub"]]])
            }
            if path == "/share/list" {
                return .json([
                    "errno": 0,
                    "list": [[
                        "fs_id": "99887766",
                        "server_filename": "Movie.zh.ass",
                        "dlink": expectedBaiduSubUrl,
                    ]],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let storage = try makeTempStorage(name: "sub_resolve_storage")
        try storage.setNetdiskCredential("__pus=qk_sub_pus_123456; __puus=qk_sub_puus_654321", for: "quark")
        try storage.setNetdiskCredential("BDUSS=bd_sub_bduss_1234567890; STOKEN=bd_stoken_polluted", for: "baidu")

        let resolver = NetdiskShareResolver(session: session)
        let cmsClient = CmsClient(session: session)

        let quarkSubUri = QuarkDriveClient.buildStablePlayUri(
            pwdId: "qkv18sub01",
            fid: "sub_fid_01",
            pdirFid: "0",
            passcode: "",
            stoken: "st+sub/1=",
            shareFidToken: "sft_sub_01",
            fileName: "Movie.zh.srt"
        )
        let resolvedQuarkSub = await cmsClient.resolveExternalSubtitleTrack(
            ExternalSubtitleTrack(title: "简体中文", format: "srt", url: quarkSubUri),
            storage: storage,
            netdiskResolver: resolver
        )
        let unwrappedQkSub = try XCTUnwrap(resolvedQuarkSub, "mmwogg://quark companion subtitle must resolve to HTTP(S)")
        XCTAssertEqual(unwrappedQkSub.url, expectedQuarkSubUrl)
        XCTAssertFalse((unwrappedQkSub.headers["Cookie"] ?? "").isEmpty)

        let baiduSubUri = "mmcloud://baidu?share=https%3A%2F%2Fpan.baidu.com%2Fs%2F1bdsub01&fid=99887766&shareid=776655&uk=112233&sekey=ab%2Bcd&name=Movie.zh.ass"
        let resolvedBaiduSub = try await resolver.resolveSubtitleTrack(
            rawUrl: baiduSubUri,
            titleHint: "Movie.zh.ass",
            storage: storage
        )
        let unwrappedBdSub = try XCTUnwrap(resolvedBaiduSub, "mmcloud://baidu companion subtitle must resolve to HTTP(S)")
        XCTAssertEqual(unwrappedBdSub.url, expectedBaiduSubUrl)
        XCTAssertEqual(unwrappedBdSub.headers["Cookie"], "BDUSS=bd_sub_bduss_1234567890")
    }

    // MARK: - Test 03: "我的资源库" Home Visibility Toggle & Ordering

    func test03_MountedLibrariesHomeVisibilityToggleAndOrdering() throws {
        // 3A. Default state
        var prefs = PlaybackPreferences()
        XCTAssertTrue(prefs.showMountedLibraries)
        XCTAssertTrue(prefs.isMountedLibrariesVisibleOnHome)
        XCTAssertEqual(PlaybackPreferences.defaultHomeSectionOrder.first, "mounted_libraries")
        XCTAssertEqual(prefs.effectiveHomeSectionOrder().first, "mounted_libraries")

        // 3B. Legacy saved JSON without `showMountedLibraries` and without `"mounted_libraries"` in `homeSectionOrder`
        let legacyJson = #"{"homeSectionOrder":["watch_history","curated_hot","source_updates"],"homeSectionHidden":[]}"#
        let legacyDecoded = try JSONDecoder().decode(PlaybackPreferences.self, from: Data(legacyJson.utf8))
        XCTAssertTrue(legacyDecoded.showMountedLibraries, "Legacy preferences must default showMountedLibraries to true")
        XCTAssertTrue(legacyDecoded.isMountedLibrariesVisibleOnHome)
        let effectiveOrder = legacyDecoded.effectiveHomeSectionOrder()
        XCTAssertEqual(effectiveOrder.first, "mounted_libraries", "effectiveHomeSectionOrder must insert mounted_libraries before watch_history")
        XCTAssertTrue(legacyDecoded.normalizedHomeSectionOrderForEditor().contains("mounted_libraries"))

        // 3C. Toggle hide/show keeps `showMountedLibraries` and `homeSectionHidden` synchronized
        prefs.setMountedLibrariesVisibleOnHome(false)
        XCTAssertFalse(prefs.showMountedLibraries)
        XCTAssertFalse(prefs.isMountedLibrariesVisibleOnHome)
        XCTAssertTrue(prefs.homeSectionHidden.contains("mounted_libraries"))

        prefs.setMountedLibrariesVisibleOnHome(true)
        XCTAssertTrue(prefs.showMountedLibraries)
        XCTAssertTrue(prefs.isMountedLibrariesVisibleOnHome)
        XCTAssertFalse(prefs.homeSectionHidden.contains("mounted_libraries"))

        // 3D. Persistence round-trip through IOSStorageManager
        let storage = try makeTempStorage(name: "mounted_lib_prefs")
        storage.updatePreferences { p in
            p.setMountedLibrariesVisibleOnHome(false)
        }
        XCTAssertFalse(storage.preferences().showMountedLibraries)
        XCTAssertFalse(storage.preferences().isMountedLibrariesVisibleOnHome)
        storage.updatePreferences { p in
            p.setMountedLibrariesVisibleOnHome(true)
        }
        XCTAssertTrue(storage.preferences().showMountedLibraries)
        XCTAssertTrue(storage.preferences().isMountedLibrariesVisibleOnHome)
    }

    // MARK: - Test 04: Quark & Baidu 0.7.12 Parity + Prewarmer Netdisk Transfer Guard

    func test04_QuarkAndBaidu0712ParityAndPrewarmerNetdiskGuard() async throws {
        // 4A. RFC3986 strict query encoding ('+' -> '%2B', '/' -> '%2F', '=' -> '%3D')
        let encodedStoken = QuarkDriveClient.rfc3986EncodeQueryComponent("ab+cd/ef=gh")
        XCTAssertEqual(encodedStoken, "ab%2Bcd%2Fef%3Dgh")

        // 4B. Quark 0.7.12 Parity: anonymous Electron header (no Origin), stoken/fid_token fast-path, 10-min session & 0000temp cache
        let quarkMemberCalls = V18LockedBox<Int>(0)
        let quarkTokenCalls = V18LockedBox<Int>(0)
        let quarkDetailCalls = V18LockedBox<Int>(0)
        let quarkSortCalls = V18LockedBox<Int>(0)
        let anonTokenOrigin = V18LockedBox<String?>(nil)
        let anonTokenUA = V18LockedBox<String>("")

        V18MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            let path = url.path
            let query = url.query ?? ""

            if path == "/1/clouddrive/member" {
                quarkMemberCalls.withLock { $0 += 1 }
                return .json(["status": 200, "code": 0, "data": ["member_type": "SVIP", "total_capacity": 10_000_000_000]])
            }
            if path == "/1/clouddrive/share/sharepage/token" {
                quarkTokenCalls.withLock { $0 += 1 }
                anonTokenOrigin.value = req.value(forHTTPHeaderField: "Origin")
                anonTokenUA.value = req.value(forHTTPHeaderField: "User-Agent") ?? ""
                return .json(["status": 200, "code": 0, "data": ["stoken": "qk+stoken/v18=="]])
            }
            if path == "/1/clouddrive/share/sharepage/detail" {
                quarkDetailCalls.withLock { $0 += 1 }
                XCTAssertTrue(query.contains("stoken=qk%2Bstoken%2Fv18%3D%3D"), "Quark detail query must encode '+' as %2B")
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "share": ["title": "夸克0712对齐测试", "status": 1],
                        "list": [[
                            "fid": "qk_ep01_fid",
                            "file_name": "Series.S01E01.2160p.mkv",
                            "size": 120_000_000,
                            "category": 1,
                            "dir": false,
                            "share_fid_token": "qk_sft_0712_01",
                        ]],
                    ],
                    "metadata": ["_total": 1],
                ])
            }
            if path == "/1/clouddrive/file/sort" {
                quarkSortCalls.withLock { $0 += 1 }
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["list": [["fid": "qk_temp_0000", "file_name": "0000temp", "dir": true, "file_type": 0]]],
                ])
            }
            if path == "/1/clouddrive/share/sharepage/save" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["save_as": ["save_as_top_fids": ["qk_owned_ep01"]]],
                ])
            }
            if path == "/1/clouddrive/file/download" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [["fid": "qk_owned_ep01", "download_url": "https://cdn.marco.test/qk/ep01.mkv"]],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let qkSession = makeMockSession()
        defer { qkSession.invalidateAndCancel() }
        let qkClient = QuarkDriveClient(session: qkSession)
        let qkCookie = "__pus=qk_0712_pus_abcdef; __puus=qk_0712_puus_123456"

        let qkListed = try await qkClient.listShare(shareUrl: "https://pan.quark.cn/s/qk0712share")
        XCTAssertEqual(qkListed.files.count, 1)
        XCTAssertNil(anonTokenOrigin.value, "Anonymous Quark share token request must omit Origin header (0.7.12 parity)")
        XCTAssertEqual(anonTokenUA.value, QuarkDriveClient.electronUserAgent, "Anonymous Quark share must use 0.7.12 Electron UA")
        let fastPlayUri = qkListed.files[0].playUrl
        XCTAssertTrue(fastPlayUri.contains("stoken=qk%2Bstoken%2Fv18%3D%3D"))
        XCTAssertTrue(fastPlayUri.contains("fid_token=qk_sft_0712_01"))

        // Reset counters and resolve using fastPlayUri on a fresh client to prove zero re-crawl
        quarkTokenCalls.value = 0
        quarkDetailCalls.value = 0
        quarkMemberCalls.value = 0
        quarkSortCalls.value = 0

        let freshQkClient = QuarkDriveClient(session: qkSession)
        let firstQkPlay = try await freshQkClient.resolvePlayback(
            shareUrl: fastPlayUri,
            fid: "qk_ep01_fid",
            cookie: qkCookie
        )
        XCTAssertEqual(firstQkPlay.playableUrl.absoluteString, "https://cdn.marco.test/qk/ep01.mkv")
        XCTAssertEqual(quarkTokenCalls.value, 0, "Fast-path mmwogg URI with stoken+fid_token must skip /sharepage/token")
        XCTAssertEqual(quarkDetailCalls.value, 0, "Fast-path mmwogg URI with stoken+fid_token must skip /sharepage/detail")
        XCTAssertEqual(quarkMemberCalls.value, 1)
        XCTAssertEqual(quarkSortCalls.value, 1)

        // Second playback on same client reuses 10-min validatedSessionCache & tempDirFidCache
        let secondQkPlay = try await freshQkClient.resolvePlayback(
            shareUrl: fastPlayUri,
            fid: "qk_ep01_fid",
            cookie: qkCookie
        )
        XCTAssertEqual(secondQkPlay.playableUrl.absoluteString, "https://cdn.marco.test/qk/ep01.mkv")
        XCTAssertEqual(quarkMemberCalls.value, 1, "10-min session cache must skip repeat /member validation")
        XCTAssertEqual(quarkSortCalls.value, 1, "10-min 0000temp cache must skip repeat /file/sort lookup")

        freshQkClient.clearCaches()

        // 4C. Baidu 0.7.12 Parity: mmcloud://baidu carries {shareid, uk, sekey}, pure BDUSS+BDCLND on DLNA,
        // and secondary fallback (/0000temp transfer -> /api/filemetas?dlink=1 -> M3U8_AUTO_4K)
        let baiduShareCrawlCalls = V18LockedBox<Int>(0)
        let baiduSubdirQueries = V18LockedBox<[String]>([])
        let baiduDlnaCookieHeader = V18LockedBox<String>("")
        let baiduInfoCookieHeader = V18LockedBox<String>("")
        let baiduDlnaMode = V18LockedBox<String>("ok") // "ok" | "fail_to_dlink" | "fail_to_m3u8"

        V18MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            let path = url.path
            let query = url.query ?? ""

            if path == "/share/verify" {
                baiduShareCrawlCalls.withLock { $0 += 1 }
                return .json(["errno": 0, "randsk": "bd+sekey/0712=="])
            }
            if path.hasPrefix("/s/") {
                baiduShareCrawlCalls.withLock { $0 += 1 }
                return .text("<html>ok</html>", headers: ["Content-Type": "text/html; charset=utf-8"])
            }
            if path == "/share/list" && !query.contains("origin=dlna") {
                baiduShareCrawlCalls.withLock { $0 += 1 }
                if query.contains("root=1") {
                    return .json([
                        "errno": 0,
                        "uk": 554433,
                        "share_id": 887766,
                        "list": [[
                            "fs_id": 100200001,
                            "server_filename": "4KMovies",
                            "path": "/4KMovies",
                            "isdir": 1,
                            "size": 0,
                        ]],
                    ])
                }
                baiduSubdirQueries.withLock { $0.append(query) }
                XCTAssertTrue(
                    query.contains("sekey=bd%2Bsekey%2F0712%3D%3D"),
                    "Baidu subdir share list must encode '+' as %2B without double-encoding (query=\(query))"
                )
                return .json([
                    "errno": 0,
                    "uk": 554433,
                    "share_id": 887766,
                    "list": [[
                        "fs_id": 100200300,
                        "server_filename": "Movie.2160p.HEVC.mkv",
                        "path": "/4KMovies/Movie.2160p.HEVC.mkv",
                        "isdir": 0,
                        "size": 95_000_000,
                    ]],
                ])
            }
            if path == "/userx/v1/info/get" {
                baiduInfoCookieHeader.value = req.value(forHTTPHeaderField: "Cookie") ?? ""
                return .json(["errno": 0, "data": ["fields": ["uid": "bd_uid_0712"]]])
            }
            if path == "/share/list" && query.contains("origin=dlna") {
                baiduDlnaCookieHeader.value = req.value(forHTTPHeaderField: "Cookie") ?? ""
                if baiduDlnaMode.value == "ok" {
                    return .json([
                        "errno": 0,
                        "list": [[
                            "fs_id": 100200300,
                            "server_filename": "Movie.2160p.HEVC.mkv",
                            "dlink": "https://cdn.marco.test/baidu/dlna_original.mkv",
                        ]],
                    ])
                }
                return .json(["errno": -9, "errmsg": "dlna temporarily unavailable"])
            }
            if path == "/api/create" {
                return .json(["errno": 0, "path": "/0000temp"])
            }
            if path == "/share/transfer" {
                return .json([
                    "errno": 0,
                    "extra": [
                        "list": [[
                            "from": "/4KMovies/Movie.2160p.HEVC.mkv",
                            "to": "/0000temp/Movie.2160p.HEVC.mkv",
                            "to_fs_id": "9900112233",
                        ]],
                    ],
                ])
            }
            if path == "/api/filemetas" {
                if baiduDlnaMode.value == "fail_to_dlink" {
                    return .json([
                        "errno": 0,
                        "info": [[
                            "fs_id": 9900112233,
                            "dlink": "https://cdn.marco.test/baidu/filemetas_dlink.mkv",
                        ]],
                    ])
                }
                return .json(["errno": 0, "info": [["fs_id": 9900112233]]])
            }
            return .text("Not Found", statusCode: 404)
        }

        let bdSession = makeMockSession()
        defer { bdSession.invalidateAndCancel() }
        let bdStorage = try makeTempStorage(name: "baidu_0712_storage")
        try bdStorage.setNetdiskCredential(
            "BDUSS=bd_pure_0712_token_xyz; STOKEN=polluted_stoken_999; PTOKEN=polluted_ptoken; BAIDUID=polluted_bid",
            for: "baidu"
        )
        let bdCloudClient = CloudShareClient(session: bdSession)

        let bdList = try await bdCloudClient.listShare(rawUrl: "https://pan.baidu.com/s/1bd0712test?pwd=abcd")
        XCTAssertEqual(bdList.files.count, 1)
        XCTAssertEqual(baiduSubdirQueries.value.count, 1, "Subdirectory walk must execute and encode sekey cleanly")
        let bdPlayUri = bdList.files[0].playUrl
        XCTAssertTrue(bdPlayUri.hasPrefix("mmcloud://baidu?"))
        XCTAssertTrue(bdPlayUri.contains("shareid=887766"))
        XCTAssertTrue(bdPlayUri.contains("uk=554433"))
        XCTAssertTrue(bdPlayUri.contains("sekey=bd%2Bsekey%2F0712%3D%3D"))

        // Fast-path Baidu DLNA playback: skips re-crawl, sends ONLY pure BDUSS + BDCLND
        baiduShareCrawlCalls.value = 0
        let bdDlnaResolved = try await bdCloudClient.resolvePlayback(rawUrl: bdPlayUri, storage: bdStorage)
        XCTAssertEqual(bdDlnaResolved.playableUrl.absoluteString, "https://cdn.marco.test/baidu/dlna_original.mkv")
        XCTAssertEqual(bdDlnaResolved.kernelLabel, "百度 DLNA 原画")
        XCTAssertEqual(baiduShareCrawlCalls.value, 0, "mmcloud://baidu carrying shareid+uk+sekey must skip re-crawl")
        XCTAssertEqual(baiduInfoCookieHeader.value, "BDUSS=bd_pure_0712_token_xyz")
        XCTAssertTrue(baiduDlnaCookieHeader.value.contains("BDUSS=bd_pure_0712_token_xyz"))
        XCTAssertTrue(baiduDlnaCookieHeader.value.contains("BDCLND=bd%2Bsekey%2F0712%3D%3D"))
        XCTAssertFalse(baiduDlnaCookieHeader.value.contains("STOKEN"), "DLNA Cookie must NOT include polluted STOKEN")
        XCTAssertFalse(baiduDlnaCookieHeader.value.contains("PTOKEN"), "DLNA Cookie must NOT include polluted PTOKEN")
        XCTAssertFalse(baiduDlnaCookieHeader.value.contains("BAIDUID"), "DLNA Cookie must NOT include polluted BAIDUID")

        // Secondary fallback stage 1: DLNA fails -> /0000temp transfer + /api/filemetas?dlink=1
        baiduDlnaMode.value = "fail_to_dlink"
        let bdDlinkResolved = try await bdCloudClient.resolvePlayback(rawUrl: bdPlayUri, storage: bdStorage)
        XCTAssertEqual(bdDlinkResolved.playableUrl.absoluteString, "https://cdn.marco.test/baidu/filemetas_dlink.mkv")
        XCTAssertEqual(bdDlinkResolved.kernelLabel, "百度官方原画")

        // Secondary fallback stage 2: DLNA fails & filemetas omits dlink -> M3U8_AUTO_4K HLS
        baiduDlnaMode.value = "fail_to_m3u8"
        let bdM3u8Resolved = try await bdCloudClient.resolvePlayback(rawUrl: bdPlayUri, storage: bdStorage)
        XCTAssertTrue(bdM3u8Resolved.playableUrl.absoluteString.contains("/api/streaming"))
        XCTAssertTrue(bdM3u8Resolved.playableUrl.absoluteString.contains("type=M3U8_AUTO_4K"))
        XCTAssertEqual(bdM3u8Resolved.kernelLabel, "百度官方 4K 流")
        XCTAssertEqual(bdM3u8Resolved.containerHint, "m3u8")

        // 4D. PlaybackStreamPrewarmer Netdisk Transfer Guard
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "mmquark://play?pwd_id=abc&fid=1"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "mmwogg://quark?share=abc&fid=1"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "mmcloud://baidu?share=abc&fid=1"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "mmshare://https://pan.quark.cn/s/abc"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "https://pan.quark.cn/s/abc123"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "https://drive.uc.cn/s/uc123"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "https://pan.baidu.com/s/1bd123"))
        XCTAssertTrue(PlaybackStreamPrewarmer.isNetdiskTransferStream(url: "opaque_spider_id_123", lineName: "夸克网盘"))
        XCTAssertFalse(
            PlaybackStreamPrewarmer.isNetdiskTransferStream(
                url: "https://cdn.marco.test/netdisk/ep03_4k.mkv",
                lineName: "夸父4K"
            ),
            "Already-direct non-netdisk HTTP media file must remain prewarmable"
        )
        XCTAssertFalse(
            PlaybackStreamPrewarmer.isNetdiskTransferStream(
                url: "https://cdn.marco.test/hls/master.m3u8",
                lineName: "极速直链"
            )
        )
    }
}
