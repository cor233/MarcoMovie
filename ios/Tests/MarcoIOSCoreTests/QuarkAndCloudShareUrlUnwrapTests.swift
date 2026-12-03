// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Deterministic URLProtocol & Runtime Transport Mocks

private final class V14QuarkApiMockProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> (statusCode: Int, headers: [String: String], body: Data)

    private static let lock = NSLock()
    private static var activeHandler: Handler?

    static func install(handler: @escaping Handler) {
        lock.lock()
        activeHandler = handler
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        activeHandler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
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

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.activeHandler
        Self.lock.unlock()

        guard let handler = handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let bodyData = Self.readBody(from: request)
        let reply = handler(request, bodyData)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: reply.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty {
            client?.urlProtocol(self, didLoad: reply.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class V14MockPythonTransport: PythonNativeBridgeTransport, @unchecked Sendable {
    typealias PlayHandler = @Sendable (_ method: String, _ argumentsJSON: String) throws -> String

    private let lock = NSLock()
    private var playCallCount = 0
    private var handler: PlayHandler

    init(handler: @escaping PlayHandler) {
        self.handler = handler
    }

    func setHandler(_ newHandler: @escaping PlayHandler) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    func resetCount() {
        lock.lock()
        playCallCount = 0
        lock.unlock()
    }

    func snapshotPlayCallCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return playCallCount
    }

    var isAvailable: Bool { true }

    func capabilities() -> PythonRuntimeStatus {
        PythonRuntimeStatus(ready: true, backend: "mock-v14", version: "3.12.0", maxSessions: 4)
    }

    func openSession(
        sessionId: String,
        package: PythonPackageDescriptor,
        proxyBaseURL: String?
    ) async throws {}

    func callSession(
        sessionId: String,
        callId: String,
        method: String,
        argumentsJSON: String,
        timeoutMs: Int
    ) async throws -> String {
        lock.lock()
        if method == "play" {
            playCallCount += 1
        }
        let active = handler
        lock.unlock()
        return try active(method, argumentsJSON)
    }

    func cancelCall(sessionId: String, callId: String) {}
    func closeSession(sessionId: String) async {}
}

private final class V14CountingFailingCatpawTransport: CatpawNativeBridgeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var startCallCount = 0

    func snapshotStartCalls() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return startCallCount
    }

    var isAvailable: Bool { false }

    func start(root: String, script: String, ready: String) throws {
        lock.lock()
        startCallCount += 1
        lock.unlock()
        throw MarcoError.unsupported("Mock CatPaw transport unavailable")
    }

    func status() -> (started: Bool, exited: Bool) {
        (false, false)
    }
}

private final class V14QuarkFlowState: @unchecked Sendable {
    private let lock = NSLock()
    var saveAttemptCount = 0
    var deletedFidLists: [[String]] = []
    var playEndpointCalls = 0
    var forcePersistentQuotaFailure = false
    var forceMember401 = false

    func nextSaveAttempt() -> Int {
        lock.lock()
        defer { lock.unlock() }
        saveAttemptCount += 1
        return saveAttemptCount
    }

    func recordDeleted(_ fids: [String]) {
        lock.lock()
        deletedFidLists.append(fids)
        lock.unlock()
    }

    func recordPlayCall() {
        lock.lock()
        playEndpointCalls += 1
        lock.unlock()
    }

    func snapshot() -> (saveAttempts: Int, deletedLists: [[String]], playCalls: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (saveAttemptCount, deletedFidLists, playEndpointCalls)
    }
}

// MARK: - Tests

final class QuarkAndCloudShareUrlUnwrapTests: XCTestCase {
    private static func jsonReply(_ obj: Any, statusCode: Int = 200) -> (statusCode: Int, headers: [String: String], body: Data) {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return (statusCode, ["Content-Type": "application/json; charset=utf-8"], data)
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V14QuarkApiMockProtocol.self]
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    private func makeTempStorage() throws -> (storage: IOSStorageManager, dir: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoV14NetdiskTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storage = IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
        return (storage, dir)
    }

    private func installQuarkMockFlow(state: V14QuarkFlowState) {
        V14QuarkApiMockProtocol.install { request, bodyData in
            let url = request.url!
            let path = url.path
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let qMap = Dictionary(
                uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
            )

            if path == "/1/clouddrive/member" {
                if state.forceMember401 {
                    return Self.jsonReply(["status": 401, "code": 31001, "message": "未登录"], statusCode: 401)
                }
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": ["member_type": "SVIP", "total_capacity": 6_000_000_000_000],
                ])
            }

            if path == "/1/clouddrive/share/sharepage/token" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": ["stoken": "mock_stoken_v14"],
                ])
            }

            if path == "/1/clouddrive/share/sharepage/detail" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "share": ["title": "Dune 4K Collection", "status": 1],
                        "list": [
                            [
                                "fid": "sf_video_1",
                                "file_name": "Dune.Part.Two.2160p.HEVC.mkv",
                                "dir": false,
                                "file_type": 1,
                                "category": 1,
                                "size": 21_474_836_480,
                                "share_fid_token": "tok_video_1",
                                "sha1": "aaa111",
                            ],
                            [
                                "fid": "sf_sub_1",
                                "file_name": "Dune.Part.Two.2160p.HEVC.chs.srt",
                                "dir": false,
                                "file_type": 1,
                                "category": 4,
                                "size": 81_920,
                                "share_fid_token": "tok_sub_1",
                                "sha1": "bbb222",
                            ],
                        ],
                    ],
                    "metadata": ["_total": 2],
                ])
            }

            if path == "/1/clouddrive/file/sort" {
                let pdir = qMap["pdir_fid"] ?? "0"
                if pdir == "0" {
                    return Self.jsonReply([
                        "status": 200,
                        "code": 0,
                        "data": [
                            "list": [
                                [
                                    "fid": "temp_dir_01",
                                    "pdir_fid": "0",
                                    "file_name": "0000temp",
                                    "dir": true,
                                    "file_type": 0,
                                ],
                                [
                                    "fid": "root_precious_1",
                                    "pdir_fid": "0",
                                    "file_name": "Family_Archive.mkv",
                                    "dir": false,
                                    "file_type": 1,
                                ],
                            ],
                        ],
                        "metadata": ["_total": 2],
                    ])
                }
                if pdir == "temp_dir_01" {
                    if state.forcePersistentQuotaFailure {
                        return Self.jsonReply([
                            "status": 200,
                            "code": 0,
                            "data": ["list": [] as [[String: Any]]],
                            "metadata": ["_total": 0],
                        ])
                    }
                    return Self.jsonReply([
                        "status": 200,
                        "code": 0,
                        "data": [
                            "list": [
                                ["fid": "old_1", "pdir_fid": "temp_dir_01", "file_name": "old1.mkv", "dir": false],
                                ["fid": "old_2", "pdir_fid": "temp_dir_01", "file_name": "old2.mkv", "dir": false],
                                ["fid": "old_3", "pdir_fid": "temp_dir_01", "file_name": "old3.mkv", "dir": false],
                                ["fid": "old_4", "pdir_fid": "temp_dir_01", "file_name": "old4.mkv", "dir": false],
                                // Guard check: anomalous item outside tempDirFid MUST NEVER be deleted
                                ["fid": "root_leak_guard", "pdir_fid": "0", "file_name": "outside.mkv", "dir": false],
                            ],
                        ],
                        "metadata": ["_total": 5],
                    ])
                }
            }

            if path == "/1/clouddrive/file/delete" {
                if let bodyObj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
                   let list = bodyObj["filelist"] as? [String]
                {
                    state.recordDeleted(list)
                }
                return Self.jsonReply(["status": 200, "code": 0, "data": ["task_id": "del_task_1"]])
            }

            if path == "/1/clouddrive/share/sharepage/save" {
                let attempt = state.nextSaveAttempt()
                if state.forcePersistentQuotaFailure || attempt == 1 {
                    return Self.jsonReply(
                        ["status": 400, "code": 31003, "message": "容量不足，请清理空间"],
                        statusCode: 400
                    )
                }
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "task_id": "save_task_1",
                        "save_as": ["save_as_top_fids": ["saved_owned_fid_1"]],
                    ],
                ])
            }

            if path == "/1/clouddrive/file/download" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": [
                        [
                            "fid": "saved_owned_fid_1",
                            "download_url": "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok",
                        ],
                    ],
                ])
            }

            if path == "/1/clouddrive/file/v2/play" {
                state.recordPlayCall()
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "video_list": [
                            [
                                "resolution": "4k",
                                "available": true,
                                "video_info": [
                                    "available": true,
                                    "height": 2160,
                                    "url": "https://stream.marco.test/hls/transcode_4k.m3u8?token=v14",
                                ],
                            ],
                        ],
                    ],
                ])
            }

            return Self.jsonReply(["status": 404, "code": 404, "message": "unhandled mock path \(path)"], statusCode: 404)
        }
    }

    // MARK: 1. Recursive Custom-Scheme & Percent-Decoded Share Unwrapping

    func testQuarkAndAliShareUrlRecursiveUnwrapAndCrossDriveRejection() throws {
        let rawQuarkShare = "https://pan.quark.cn/s/abc123def456?pwd=1234#/list/share/dir001"
        let encodedQuarkShare = "https%3A%2F%2Fpan.quark.cn%2Fs%2Fabc123def456%3Fpwd%3D1234"

        let plain = try XCTUnwrap(QuarkDriveClient.parseShareUrl(rawQuarkShare))
        XCTAssertEqual(plain.pwdId, "abc123def456")
        XCTAssertEqual(plain.passcode, "1234")
        XCTAssertEqual(plain.initialPdirFid, "dir001")

        let fromWogg = try XCTUnwrap(QuarkDriveClient.parseShareUrl("mmwogg://quark?share=\(encodedQuarkShare)&fid=fid99&parent=pdir88"))
        XCTAssertEqual(fromWogg.pwdId, "abc123def456")
        XCTAssertEqual(fromWogg.passcode, "1234")
        XCTAssertEqual(fromWogg.fid, "fid99")
        XCTAssertEqual(fromWogg.initialPdirFid, "pdir88")

        let fromCloud = try XCTUnwrap(QuarkDriveClient.parseShareUrl("mmcloud://quark?share=\(encodedQuarkShare)&fid=fid77&pdir_fid=pdir66"))
        XCTAssertEqual(fromCloud.pwdId, "abc123def456")
        XCTAssertEqual(fromCloud.fid, "fid77")
        XCTAssertEqual(fromCloud.initialPdirFid, "pdir66")

        let fromMmQuark = try XCTUnwrap(QuarkDriveClient.parseShareUrl("mmquark://share/abc123def456?pwd=1234&fid=fid55&pdir_fid=pdir44"))
        XCTAssertEqual(fromMmQuark.pwdId, "abc123def456")
        XCTAssertEqual(fromMmQuark.passcode, "1234")
        XCTAssertEqual(fromMmQuark.fid, "fid55")
        XCTAssertEqual(fromMmQuark.initialPdirFid, "pdir44")

        let fromMmShareEncoded = try XCTUnwrap(QuarkDriveClient.parseShareUrl("mmshare://\(encodedQuarkShare)"))
        XCTAssertEqual(fromMmShareEncoded.pwdId, "abc123def456")
        XCTAssertEqual(fromMmShareEncoded.passcode, "1234")

        let fromPush = try XCTUnwrap(QuarkDriveClient.parseShareUrl("push://https://pan.quark.cn/s/abc123def456?pwd=1234"))
        XCTAssertEqual(fromPush.pwdId, "abc123def456")
        XCTAssertEqual(fromPush.passcode, "1234")

        let fromNested = try XCTUnwrap(QuarkDriveClient.parseShareUrl("mmshare://mmwogg://quark?share=\(encodedQuarkShare)&fid=nestedFid"))
        XCTAssertEqual(fromNested.pwdId, "abc123def456")
        XCTAssertEqual(fromNested.fid, "nestedFid")

        // Cross-drive URIs must be rejected by QuarkDriveClient
        XCTAssertNil(QuarkDriveClient.parseShareUrl("mmcloud://ali?share=https%3A%2F%2Fwww.alipan.com%2Fs%2FaliShare001"))
        XCTAssertNil(QuarkDriveClient.parseShareUrl("mmwogg://uc?share=https%3A%2F%2Fdrive.uc.cn%2Fs%2FucShare001"))

        // AliShareClient recursive unwrapping
        let encodedAliShare = "https%3A%2F%2Fwww.alipan.com%2Fs%2FaliShare001%2Ffolder%2Ffld001%3Fpwd%3Dabcd"
        let aliWogg = try XCTUnwrap(AliShareClient.parseShareUrl("mmwogg://ali?share=\(encodedAliShare)&fid=aliFile1&parent=fld002"))
        XCTAssertEqual(aliWogg.shareId, "aliShare001")
        XCTAssertEqual(aliWogg.passcode, "abcd")
        XCTAssertEqual(aliWogg.fid, "aliFile1")
        XCTAssertEqual(aliWogg.initialFolderId, "fld002")

        let aliCloud = try XCTUnwrap(AliShareClient.parseShareUrl("mmcloud://ali?share=\(encodedAliShare)&file_id=aliFile2"))
        XCTAssertEqual(aliCloud.shareId, "aliShare001")
        XCTAssertEqual(aliCloud.fid, "aliFile2")

        let aliMmShare = try XCTUnwrap(AliShareClient.parseShareUrl("mmshare://\(encodedAliShare)"))
        XCTAssertEqual(aliMmShare.shareId, "aliShare001")
        XCTAssertEqual(aliMmShare.initialFolderId, "fld001")

        let aliPush = try XCTUnwrap(AliShareClient.parseShareUrl("push://https://www.aliyundrive.com/s/aliShare001?pwd=abcd"))
        XCTAssertEqual(aliPush.shareId, "aliShare001")
        XCTAssertEqual(aliPush.passcode, "abcd")

        // Cross-drive URIs must be rejected by AliShareClient
        XCTAssertNil(AliShareClient.parseShareUrl("mmquark://share/abc123def456?pwd=1234"))
        XCTAssertNil(AliShareClient.parseShareUrl("mmcloud://quark?share=\(encodedQuarkShare)"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmquark://share/abc123def456"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmwogg://ali?share=\(encodedAliShare)&fid=aliFile1"))

        // CloudShareUrlNormalizer percent-decoding & mmquark:// unwrapping
        let normMmShare = try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmshare://\(encodedQuarkShare)")
        XCTAssertEqual(normMmShare, "https://pan.quark.cn/s/abc123def456?pwd=1234")

        let normMmQuark = try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmquark://share/abc123def456?pwd=1234")
        XCTAssertEqual(normMmQuark, "https://pan.quark.cn/s/abc123def456?pwd=1234")
    }

    func testCloudShareUrlNormalizerCustomWrappersAndAliSupportsEpisode() throws {
        let encodedQuarkShare = "https%3A%2F%2Fpan.quark.cn%2Fs%2Fabc123def456%3Fpwd%3D1234"
        let doubleEncodedQuarkShare = "https%253A%252F%252Fpan.quark.cn%252Fs%252Fabc123def456%253Fpwd%253D1234"
        let encodedAliShare = "https%3A%2F%2Fwww.alipan.com%2Fs%2FaliShare001%2Ffolder%2Ffld001%3Fpwd%3Dabcd"
        let doubleEncodedAliShare = "https%253A%252F%252Fwww.alipan.com%252Fs%252FaliShare001%252Ffolder%252Ffld001%253Fpwd%253Dabcd"

        // 1. Direct mmwogg:// and mmcloud:// unwrapping (share=, url=, link=, single & double percent-encoding)
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmwogg://quark?share=\(encodedQuarkShare)&fid=fid99"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmwogg://quark?share=\(doubleEncodedQuarkShare)&fid=fid99"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmwogg://quark?link=\(encodedQuarkShare)"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmcloud://ali?share=\(encodedAliShare)&file_id=aliFile2"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmcloud://ali?url=\(doubleEncodedAliShare)"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmcloud://ali?link=\(encodedAliShare)"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )

        // 2. Percent-encoded outer mmwogg:// & mmcloud:// wrappers
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmwogg%3A%2F%2Fquark%3Fshare%3D\(doubleEncodedQuarkShare)%26fid%3D99"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmcloud%3A%2F%2Fali%3Fshare%3D\(doubleEncodedAliShare)"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )

        // 3. mmquark://, mmshare://, and push:// (raw, encoded, query-wrapped, and nested up to depth 6)
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmquark://share/abc123def456?pwd=1234"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmquark://?link=\(encodedQuarkShare)"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmshare://open?link=\(encodedAliShare)"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("push://\(encodedAliShare)"),
            "https://www.alipan.com/s/aliShare001/folder/fld001?pwd=abcd"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("push://mmshare://mmwogg://quark?share=\(encodedQuarkShare)&fid=nested"),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )

        // Recursive depth cap: 6 layers succeed, 7+ layers safely return nil
        let sixLayers = String(repeating: "mmshare://", count: 6) + "https://pan.quark.cn/s/abc123def456?pwd=1234"
        let sevenLayers = String(repeating: "mmshare://", count: 7) + "https://pan.quark.cn/s/abc123def456?pwd=1234"
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl(sixLayers),
            "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        XCTAssertNil(try CloudShareUrlNormalizer.normalizeCloudShareUrl(sevenLayers))

        // strictClipboard remains strict and does not unwrap custom-scheme wrappers
        XCTAssertNil(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl(
                "mmwogg://quark?share=\(encodedQuarkShare)",
                strictClipboard: true
            )
        )

        // 4. AliShareClient.supportsEpisode returns true for mmshare:// & push:// wrapped Ali links, false for Quark/115
        XCTAssertTrue(AliShareClient.supportsEpisode("mmshare://https://www.alipan.com/s/aliShare001"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmshare://\(encodedAliShare)"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmshare://open?share=\(encodedAliShare)&fid=aliFile1"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmshare://open?link=\(encodedAliShare)"))
        XCTAssertTrue(AliShareClient.supportsEpisode("push://https://www.aliyundrive.com/s/aliShare001?pwd=abcd"))
        XCTAssertTrue(AliShareClient.supportsEpisode("push://\(encodedAliShare)"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmwogg://ali?share=\(encodedAliShare)&fid=aliFile1"))
        XCTAssertTrue(AliShareClient.supportsEpisode("mmcloud://ali?share=\(encodedAliShare)&file_id=aliFile2"))

        var comps115 = URLComponents()
        comps115.scheme = "https"
        comps115.host = "115.com"
        comps115.path = "/s/sw115share01"
        comps115.queryItems = [URLQueryItem(name: "password", value: "ab12")]
        let raw115Share = try XCTUnwrap(comps115.string)
        let encoded115Share = try XCTUnwrap(raw115Share.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed))

        XCTAssertFalse(AliShareClient.supportsEpisode("mmshare://https://pan.quark.cn/s/abc123def456?pwd=1234"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmshare://\(encodedQuarkShare)"))
        XCTAssertFalse(AliShareClient.supportsEpisode("push://https://pan.quark.cn/s/abc123def456?pwd=1234"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmquark://share/abc123def456"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmcloud://quark?share=\(encodedQuarkShare)"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmshare://\(raw115Share)"))
        XCTAssertFalse(AliShareClient.supportsEpisode("push://\(raw115Share)"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mm115://share/sw115share01"))
        XCTAssertFalse(AliShareClient.supportsEpisode("mmcloud://115?share=\(encoded115Share)"))
    }

    // MARK: 2. Quark 0000temp Quota-Full Auto-Cleanup & Retry

    func testQuarkQuotaFullAutoCleansOnlyOldestTempFilesAndRetriesSave() async throws {
        let state = V14QuarkFlowState()
        installQuarkMockFlow(state: state)
        defer { V14QuarkApiMockProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let client = QuarkDriveClient(session: session)

        let playback = try await client.resolvePlayback(
            shareUrl: "https://pan.quark.cn/s/abc123def456?pwd=1234",
            fid: "sf_video_1",
            cookie: "__pus=valid_pus_token; __puus=valid_puus_token",
            preferredQuality: "auto"
        )

        XCTAssertEqual(playback.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")
        XCTAssertEqual(playback.containerHint, "mkv")
        XCTAssertEqual(playback.subtitleUrls.count, 1)

        let snap = state.snapshot()
        XCTAssertEqual(snap.saveAttempts, 2, "Expected initial quota-full save + 1 automatic retry after cleanup")
        XCTAssertEqual(snap.deletedLists.count, 1, "Expected exactly one cleanup batch inside 0000temp")
        XCTAssertEqual(snap.deletedLists.first, ["old_1", "old_2"], "Must delete ONLY oldest half strictly inside 0000temp")
        let allDeleted = snap.deletedLists.flatMap { $0 }
        XCTAssertFalse(allDeleted.contains("temp_dir_01"))
        XCTAssertFalse(allDeleted.contains("root_precious_1"))
        XCTAssertFalse(allDeleted.contains("root_leak_guard"))
    }

    // MARK: 3. Quark Share Transcode Fallback When Quota Persists

    func testQuarkShareTranscodeFallbackWhenQuotaPersists() async throws {
        let state = V14QuarkFlowState()
        state.forcePersistentQuotaFailure = true
        installQuarkMockFlow(state: state)
        defer { V14QuarkApiMockProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let client = QuarkDriveClient(session: session)

        let playback = try await client.resolvePlayback(
            shareUrl: "https://pan.quark.cn/s/abc123def456?pwd=1234",
            fid: "sf_video_1",
            cookie: "__pus=valid_pus_token; __puus=valid_puus_token",
            preferredQuality: "auto"
        )

        XCTAssertEqual(playback.playableUrl.absoluteString, "https://stream.marco.test/hls/transcode_4k.m3u8?token=v14")
        XCTAssertEqual(playback.containerHint, "m3u8")
        XCTAssertEqual(playback.kernelLabel, "夸克转码")
        XCTAssertGreaterThanOrEqual(state.snapshot().playCalls, 1)
    }

    // MARK: 4. Typed Netdisk Auth Errors, HTTP 401 Session Expiry & Loopback Guard

    func testTypedNetdiskAuthErrorsQuark401AndLoopbackDriveDetection() async throws {
        // 4A. Typed MarcoError cases + marcoNetdiskAuthIssue
        let requiredErr = MarcoError.netdiskAuthRequired(driveKey: "ali", message: "请先登录阿里云盘")
        XCTAssertEqual(requiredErr.errorDescription, "请先登录阿里云盘")
        let reqIssue = try XCTUnwrap((requiredErr as Error).marcoNetdiskAuthIssue)
        XCTAssertEqual(reqIssue.driveKey, "ali")
        XCTAssertFalse(reqIssue.isExpired)
        XCTAssertEqual(reqIssue.message, "请先登录阿里云盘")

        let expiredErr = MarcoError.netdiskSessionExpired(driveKey: "baidu", message: "百度网盘授权已过期")
        let expIssue = try XCTUnwrap((expiredErr as Error).marcoNetdiskAuthIssue)
        XCTAssertEqual(expIssue.driveKey, "baidu")
        XCTAssertTrue(expIssue.isExpired)

        // Legacy fallback string inference
        let legacyRequired: Error = MarcoError.unsupportedSite("请先在「设置 -> 4K 网盘账号」登录我的夸父（夸克网盘）")
        let legacyReqIssue = try XCTUnwrap(legacyRequired.marcoNetdiskAuthIssue)
        XCTAssertEqual(legacyReqIssue.driveKey, "quark")
        XCTAssertFalse(legacyReqIssue.isExpired)

        let legacyExpired: Error = MarcoError.networkFailure("阿里云盘登录已失效，请重新扫码")
        let legacyExpIssue = try XCTUnwrap(legacyExpired.marcoNetdiskAuthIssue)
        XCTAssertEqual(legacyExpIssue.driveKey, "ali")
        XCTAssertTrue(legacyExpIssue.isExpired)

        // 4B. Quark HTTP 401 -> MarcoError.netdiskSessionExpired(driveKey: "quark", ...)
        let state = V14QuarkFlowState()
        state.forceMember401 = true
        installQuarkMockFlow(state: state)
        defer { V14QuarkApiMockProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let client = QuarkDriveClient(session: session)

        do {
            _ = try await client.resolvePlayback(
                shareUrl: "https://pan.quark.cn/s/abc123def456",
                fid: "sf_video_1",
                cookie: "__pus=expired_pus; __puus=expired_puus"
            )
            XCTFail("Expected QuarkDriveClient to throw netdiskSessionExpired on HTTP 401")
        } catch let err as MarcoError {
            guard case .netdiskSessionExpired(let driveKey, _) = err else {
                return XCTFail("Expected .netdiskSessionExpired, got \(err)")
            }
            XCTAssertEqual(driveKey, "quark")
            let issue = try XCTUnwrap(err.netdiskAuthIssue)
            XCTAssertTrue(issue.isExpired)
            XCTAssertEqual(issue.driveKey, "quark")
        }

        // 4C. NetdiskShareResolver missing login throws typed netdiskAuthRequired; loopback is NEVER hijacked
        let (storage, dir) = try makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }
        let resolver = NetdiskShareResolver(session: session)
        do {
            _ = try await resolver.resolvePlayback(
                rawUrl: "https://pan.quark.cn/s/abc123def456",
                lineName: "夸克4K",
                storage: storage,
                rangeProxy: nil
            )
            XCTFail("Expected NetdiskShareResolver to throw netdiskAuthRequired when Quark cookie is missing")
        } catch let err as MarcoError {
            guard case .netdiskAuthRequired(let driveKey, _) = err else {
                return XCTFail("Expected .netdiskAuthRequired, got \(err)")
            }
            XCTAssertEqual(driveKey, "quark")
        }

        // Loopback spider local proxies MUST NEVER be detected as netdisk shares
        XCTAssertNil(NetdiskShareResolver.detectDriveKey(
            for: "http://127.0.0.1:9978/proxy?do=quark&url=https://pan.quark.cn/s/abc123",
            lineName: "夸克4K"
        ))
        XCTAssertNil(NetdiskShareResolver.detectDriveKey(
            for: "http://localhost:19978/proxy?do=ali",
            lineName: "阿里云盘"
        ))
        XCTAssertFalse(NetdiskShareResolver.isSharePageOrCustomScheme(
            "http://127.0.0.1:9978/proxy?do=quark&url=https://pan.quark.cn/s/abc123"
        ))
    }

    // MARK: 5. CmsClient Short-Circuit, Spider Fallback, Multi-Quality Array & Loopback Isolation

    func testCmsClientNetdiskShortCircuitSpiderFallbackMultiQualityAndLoopbackProtection() async throws {
        let state = V14QuarkFlowState()
        installQuarkMockFlow(state: state)
        defer { V14QuarkApiMockProtocol.reset() }

        let (storage, dir) = try makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }
        try storage.setNetdiskCredential("__pus=valid_pus_token; __puus=valid_puus_token", for: .quark)

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }

        let pyTransport = V14MockPythonTransport { _, _ in
            #"{"url": "https://cdn.marco.test/fallback.mp4", "parse": 0}"#
        }
        let pythonHost = PythonSourceHost(transport: pyTransport)
        let catpawTransport = V14CountingFailingCatpawTransport()
        let catpawHost = CatpawSourceHost(
            transport: catpawTransport,
            rootDirectory: dir.appendingPathComponent("catpaw", isDirectory: true),
            session: session
        )
        let cmsClient = CmsClient(
            session: session,
            pythonHost: pythonHost,
            catpawHost: catpawHost
        )

        let pySite = CmsSite(
            key: "v14_py_netdisk",
            name: "V14 Python 网盘源",
            type: 3,
            api: "csp_LocalScript.py",
            ext: #"{"script":"class Spider:\n  pass"}"#
        )
        let bundleHash = String(repeating: "a", count: 64)
        let catpawSite = CmsSite(
            key: "v14_catpaw_netdisk",
            name: "V14 CatPaw 网盘源",
            type: 3,
            api: "catpaw://\(bundleHash)/spider/quark"
        )

        // 5A. Marco-native URI (`mmwogg://quark?...`) MUST short-circuit BEFORE Python / CatPaw /play
        let nativeEpisode = CmsEpisode(
            name: "第01集",
            url: "mmwogg://quark?share=https%3A%2F%2Fpan.quark.cn%2Fs%2Fabc123def456%3Fpwd%3D1234&fid=sf_video_1",
            originalFileName: "Dune.Part.Two.2160p.HEVC.mkv",
            containerHint: "mkv"
        )
        let fromPyShortCircuit = try await cmsClient.resolvePlayableStream(
            site: pySite,
            lineName: "夸克原画",
            episode: nativeEpisode,
            storage: storage
        )
        XCTAssertEqual(fromPyShortCircuit.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")
        XCTAssertEqual(fromPyShortCircuit.containerHint, "mkv")
        XCTAssertEqual(pyTransport.snapshotPlayCallCount(), 0, "Marco-native URI must bypass Python /play")

        let fromCatpawShortCircuit = try await cmsClient.resolvePlayableStream(
            site: catpawSite,
            lineName: "夸克原画",
            episode: nativeEpisode,
            storage: storage
        )
        XCTAssertEqual(fromCatpawShortCircuit.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")
        XCTAssertEqual(catpawTransport.snapshotStartCalls(), 0, "Marco-native URI must bypass CatPaw /play")

        // 5B. Python /play throwing an error on a Quark share URL MUST automatically fall back to native NetdiskShareResolver
        pyTransport.setHandler { _, _ in
            throw MarcoError.scriptExecutionFailed("mock python spider crashed during /play")
        }
        let shareEpisode = CmsEpisode(
            name: "Dune.Part.Two.2160p.HEVC.mkv",
            url: "https://pan.quark.cn/s/abc123def456?pwd=1234"
        )
        let fromPyErrorFallback = try await cmsClient.resolvePlayableStream(
            site: pySite,
            lineName: "夸克4K",
            episode: shareEpisode,
            storage: storage
        )
        XCTAssertEqual(fromPyErrorFallback.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")
        XCTAssertEqual(pyTransport.snapshotPlayCallCount(), 1)

        // 5C. Python /play returning an unexpanded share page MUST fall back to native NetdiskShareResolver
        pyTransport.setHandler { _, _ in
            #"{"url": "https://pan.quark.cn/s/abc123def456?pwd=1234", "parse": 0}"#
        }
        let fromPyShareReturn = try await cmsClient.resolvePlayableStream(
            site: pySite,
            lineName: "夸克4K",
            episode: shareEpisode,
            storage: storage
        )
        XCTAssertEqual(fromPyShareReturn.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")

        // 5D. CatPaw /play throwing (unavailable runtime) on a Quark share URL MUST fall back to native NetdiskShareResolver
        let fromCatpawFallback = try await cmsClient.resolvePlayableStream(
            site: catpawSite,
            lineName: "夸克4K",
            episode: shareEpisode,
            storage: storage
        )
        XCTAssertEqual(fromCatpawFallback.playableUrl.absoluteString, "https://dl-pc.marco.test/download/opaque_stream?sign=v14ok")

        // 5E. Python /play returning TVBox multi-quality array `url` MUST extract first valid playable URL
        pyTransport.setHandler { _, _ in
            #"{"url": ["原画4K", "https://cdn.marco.test/vod/ep01_4k.mp4", "标清", "https://cdn.marco.test/vod/ep01_sd.mp4"], "parse": 0}"#
        }
        let multiQualityEpisode = CmsEpisode(name: "第01集", url: "mmpy://play?flag=line1&id=vid_1001")
        let fromMultiQuality = try await cmsClient.resolvePlayableStream(
            site: pySite,
            lineName: "极速线路",
            episode: multiQualityEpisode,
            storage: storage
        )
        XCTAssertEqual(fromMultiQuality.playableUrl.absoluteString, "https://cdn.marco.test/vod/ep01_4k.mp4")

        // 5F. Python /play returning loopback local proxy MUST NOT be hijacked into NetdiskShareResolver
        pyTransport.setHandler { _, _ in
            #"{"url": "http://127.0.0.1:9978/proxy?do=quark&fid=sf_video_1", "parse": 0}"#
        }
        let loopbackEpisode = CmsEpisode(name: "第01集", url: "mmpy://play?flag=quark&id=vid_loopback")
        let fromLoopback = try await cmsClient.resolvePlayableStream(
            site: pySite,
            lineName: "夸克4K",
            episode: loopbackEpisode,
            storage: storage
        )
        XCTAssertEqual(fromLoopback.playableUrl.absoluteString, "http://127.0.0.1:9978/proxy?do=quark&fid=sf_video_1")

        // 5G. Static CmsClient helper contracts
        XCTAssertEqual(
            CmsClient.extractPlayUrl(from: [
                "url": ["空线路", "null", "原画", "https://cdn.marco.test/movie.mkv"],
            ]),
            "https://cdn.marco.test/movie.mkv"
        )
        XCTAssertTrue(CmsClient.isMarcoNativeNetdiskUri("mmwogg://quark?share=abc"))
        XCTAssertTrue(CmsClient.isMarcoNativeNetdiskUri("mmcloud://ali?fid=1"))
        XCTAssertTrue(CmsClient.isMarcoNativeNetdiskUri("push://https://pan.quark.cn/s/abc123"))
        XCTAssertFalse(CmsClient.isMarcoNativeNetdiskUri("push://https://cdn.marco.test/direct.m3u8"))
        XCTAssertTrue(CmsClient.isEmptyOrPlaceholderPlayUrl("error://failed"))
        XCTAssertTrue(CmsClient.isEmptyOrPlaceholderPlayUrl("null"))
        // Opaque spider IDs must NEVER trigger netdisk fallback even when lineName mentions a drive
        XCTAssertNil(CmsClient.resolveNetdiskFallbackTarget(
            returnedUrl: nil,
            originalUrl: "12345$$$67890",
            episodeUrl: "mmjs://play?flag=quark&id=12345$$$67890",
            lineName: "夸克4K"
        ))
        XCTAssertEqual(
            CmsClient.resolveNetdiskFallbackTarget(
                returnedUrl: "error",
                originalUrl: "https://pan.quark.cn/s/abc123def456",
                episodeUrl: "https://pan.quark.cn/s/abc123def456",
                lineName: "夸克4K"
            ),
            "https://pan.quark.cn/s/abc123def456"
        )

        await pythonHost.closeAll()
    }
}
