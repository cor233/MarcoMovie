// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Deterministic URLProtocol Mock

private final class Team2MockURLProtocol: URLProtocol, @unchecked Sendable {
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

private final class Team2LockedState<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        self.storage = initial
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }

    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private struct RecordedHttpCall: Sendable {
    let url: String
    let host: String
    let path: String
    let query: String
    let headers: [String: String]
    let bodyString: String

    func header(_ name: String) -> String? {
        let lower = name.lowercased()
        for (k, v) in headers where k.lowercased() == lower {
            return v
        }
        return nil
    }
}

// MARK: - Tests

final class NetdiskShareCookiePasscodeAndBili412Tests: XCTestCase {
    private static func jsonReply(
        _ obj: Any,
        statusCode: Int = 200,
        extraHeaders: [String: String] = [:]
    ) -> (statusCode: Int, headers: [String: String], body: Data) {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        var hdrs = ["Content-Type": "application/json; charset=utf-8"]
        for (k, v) in extraHeaders { hdrs[k] = v }
        return (statusCode, hdrs, data)
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Team2MockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    private static func buildUrlString(host: String, path: String, query: [(String, String)] = []) -> String {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = path
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return comps.string ?? ""
    }

    private static func recordCall(_ request: URLRequest, _ bodyData: Data) -> RecordedHttpCall {
        let url = request.url
        return RecordedHttpCall(
            url: url?.absoluteString ?? "",
            host: url?.host?.lowercased() ?? "",
            path: url?.path ?? "",
            query: url?.query ?? "",
            headers: request.allHTTPHeaderFields ?? [:],
            bodyString: String(decoding: bodyData, as: UTF8.self)
        )
    }

    // MARK: 1. CloudShareClient.listShare Passes cookieProvider to Quark, Ali, and UC

    func testCloudShareClientPassesCookieProviderToQuarkAliAndUc() async throws {
        let recordedCalls = Team2LockedState<[RecordedHttpCall]>([])
        let requestedProviderKeys = Team2LockedState<[String]>([])
        let aliAnonymousRejectedOnce = Team2LockedState<Bool>(false)

        Team2MockURLProtocol.install { request, bodyData in
            let call = Self.recordCall(request, bodyData)
            recordedCalls.withLock { $0.append(call) }

            // Quark share endpoints
            if call.host == "drive-pc.quark.cn" && call.path == "/1/clouddrive/share/sharepage/token" {
                return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "qk_tok_1"]])
            }
            if call.host == "drive-pc.quark.cn" && call.path == "/1/clouddrive/share/sharepage/detail" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 1],
                    "data": [
                        "share": ["title": "Quark Share", "status": 1],
                        "list": [[
                            "fid": "qk_f1",
                            "file_name": "Movie.S01E01.2160p.mkv",
                            "dir": false,
                            "file_type": 1,
                            "category": 1,
                            "size": 4_000_000_000,
                            "share_fid_token": "qk_sft_1",
                        ]],
                    ],
                ])
            }

            // UC share endpoints
            if call.host == "pc-api.uc.cn" && call.path == "/1/clouddrive/share/sharepage/token" {
                return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "uc_tok_1"]])
            }
            if call.host == "pc-api.uc.cn" && call.path == "/1/clouddrive/share/sharepage/detail" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 1],
                    "data": [
                        "share": ["title": "UC Share", "status": 1],
                        "list": [[
                            "fid": "uc_f1",
                            "file_name": "UC.Show.EP01.2160p.mkv",
                            "dir": false,
                            "file_type": 1,
                            "category": 1,
                            "size": 3_500_000_000,
                            "share_fid_token": "uc_sft_1",
                        ]],
                    ],
                ])
            }

            // Ali share endpoints: reject first anonymous call with 403 so Bearer retry triggers,
            // and return empty for initial subfolder so root retry triggers!
            if call.host == "api.aliyundrive.com" && call.path == "/v2/share_link/get_share_token" {
                let auth = call.header("Authorization") ?? ""
                if auth.isEmpty {
                    let alreadyFailed = aliAnonymousRejectedOnce.withLock { flag -> Bool in
                        let prev = flag
                        flag = true
                        return prev
                    }
                    if !alreadyFailed {
                        return Self.jsonReply(["code": "TooManyRequests", "message": "rate limited"], statusCode: 403)
                    }
                }
                return Self.jsonReply(["share_token": "ali_st_1"])
            }
            if call.host == "api.aliyundrive.com" && call.path == "/adrive/v3/file/list" {
                let bodyObj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
                let parentId = (bodyObj?["parent_file_id"] as? String) ?? "root"
                if parentId == "emptySub01" {
                    return Self.jsonReply(["items": [] as [[String: Any]], "next_marker": ""])
                }
                return Self.jsonReply([
                    "items": [[
                        "file_id": "ali_root_f1",
                        "name": "Ali.Root.EP01.4K.mkv",
                        "type": "file",
                        "category": "video",
                        "size": 5_000_000_000,
                    ]],
                    "next_marker": "",
                ])
            }

            return Self.jsonReply(["code": 404], statusCode: 404)
        }
        defer { Team2MockURLProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let shareClient = CloudShareClient(session: session)

        let provider: (String) -> String? = { driveKey in
            requestedProviderKeys.withLock { $0.append(driveKey) }
            switch driveKey {
            case "quark": return "__pus=qk_user_pus; __puus=qk_user_puus"
            case "uc": return "__pus=uc_user_pus; __puus=uc_user_puus"
            case "ali": return "Bearer ali_user_bearer_token"
            default: return nil
            }
        }

        // Quark
        let qkListing = try await shareClient.listShare(
            rawUrl: "https://pan.quark.cn/s/qkShareTest01?pwd=8888",
            cookieProvider: provider
        )
        XCTAssertEqual(qkListing.files.count, 1)
        let qkTokenCall = try XCTUnwrap(
            recordedCalls.value.first(where: { $0.host == "drive-pc.quark.cn" && $0.path.hasSuffix("/token") })
        )
        XCTAssertEqual(qkTokenCall.header("Cookie"), "__pus=qk_user_pus; __puus=qk_user_puus")
        XCTAssertEqual(qkTokenCall.header("Origin"), "https://pan.quark.cn")
        XCTAssertEqual(qkTokenCall.header("Referer"), "https://pan.quark.cn/")

        // UC
        let ucListing = try await shareClient.listShare(
            rawUrl: "https://drive.uc.cn/s/ucShareTest01?pwd=abcd",
            cookieProvider: provider
        )
        XCTAssertEqual(ucListing.files.count, 1)
        let ucTokenCall = try XCTUnwrap(
            recordedCalls.value.first(where: { $0.host == "pc-api.uc.cn" && $0.path.hasSuffix("/token") })
        )
        XCTAssertEqual(ucTokenCall.header("Cookie"), "__pus=uc_user_pus; __puus=uc_user_puus")
        XCTAssertEqual(ucTokenCall.header("Origin"), "https://drive.uc.cn")
        XCTAssertEqual(ucTokenCall.header("Referer"), "https://drive.uc.cn/")

        // Ali (anonymous 403 -> Bearer retry + empty subfolder -> root retry)
        let aliListing = try await shareClient.listShare(
            rawUrl: "https://www.alipan.com/s/aliShareTest01/folder/emptySub01",
            cookieProvider: provider
        )
        XCTAssertEqual(aliListing.files.count, 1)
        XCTAssertEqual(aliListing.files.first?.fid, "ali_root_f1")
        let aliAuthedCall = recordedCalls.value.first {
            $0.host == "api.aliyundrive.com" && $0.header("Authorization") == "Bearer ali_user_bearer_token"
        }
        XCTAssertNotNil(aliAuthedCall, "Ali listShare must retry with Bearer token when anonymous request is restricted")

        let keys = Set(requestedProviderKeys.value)
        XCTAssertTrue(keys.contains("quark"))
        XCTAssertTrue(keys.contains("uc"))
        XCTAssertTrue(keys.contains("ali"))
    }

    // MARK: 2. Quark Dual-Mode Stale Cookie Anonymous Retry, drive-h.quark.cn Failover & Non-Dead Transient Errors

    func testQuarkStaleCookieStripsAndRetriesAnonymouslyOn401And31001() async throws {
        for failureMode in ["http401", "code31001"] {
            let calls = Team2LockedState<[RecordedHttpCall]>([])
            Team2MockURLProtocol.install { request, bodyData in
                let call = Self.recordCall(request, bodyData)
                calls.withLock { $0.append(call) }
                let hasCookie = !(call.header("Cookie") ?? "").isEmpty

                if call.path == "/1/clouddrive/share/sharepage/token" {
                    if hasCookie {
                        if failureMode == "http401" {
                            return Self.jsonReply(["status": 401, "code": 31001, "message": "未登录"], statusCode: 401)
                        }
                        return Self.jsonReply(["status": 200, "code": 31001, "message": "require login"], statusCode: 200)
                    }
                    return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "anon_stoken"]])
                }
                if call.path == "/1/clouddrive/share/sharepage/detail" {
                    return Self.jsonReply([
                        "status": 200,
                        "code": 0,
                        "metadata": ["_total": 1],
                        "data": [
                            "share": ["title": "Recovered Anon", "status": 1],
                            "list": [[
                                "fid": "f_anon_1",
                                "file_name": "Recovered.S01E01.mkv",
                                "dir": false,
                                "file_type": 1,
                                "category": 1,
                                "size": 2_000_000_000,
                                "share_fid_token": "sft_1",
                            ]],
                        ],
                    ])
                }
                return Self.jsonReply(["code": 404], statusCode: 404)
            }

            let session = makeMockSession()
            defer { session.invalidateAndCancel() }
            let quarkClient = QuarkDriveClient(session: session)

            let listing = try await quarkClient.listShare(
                shareUrl: "https://pan.quark.cn/s/qkStale01",
                cookieProvider: { _ in "__pus=stale_cookie; __puus=stale_puus" }
            )
            XCTAssertEqual(listing.files.count, 1, "Mode \(failureMode) should succeed after anonymous fallback")

            let tokenCalls = calls.value.filter { $0.path.hasSuffix("/token") }
            XCTAssertEqual(tokenCalls.count, 2, "Expected 1 authenticated attempt + 1 anonymous retry for \(failureMode)")
            XCTAssertEqual(tokenCalls[0].header("Cookie"), "__pus=stale_cookie; __puus=stale_puus")
            XCTAssertEqual(tokenCalls[0].header("Origin"), "https://pan.quark.cn")
            XCTAssertNil(tokenCalls[1].header("Cookie"), "Retry must strip stale Cookie header")

            let detailCalls = calls.value.filter { $0.path.hasSuffix("/detail") }
            XCTAssertEqual(detailCalls.count, 1)
            XCTAssertNil(detailCalls[0].header("Cookie"), "Subsequent detail walk should remain anonymous after stale cookie strip")
            Team2MockURLProtocol.reset()
        }
    }

    func testQuarkDriveHHostFailoverAndTransientErrorNeverSaysDead() async throws {
        // A. Failover from drive-pc.quark.cn -> drive-h.quark.cn on 403, 429, and 502
        for statusCode in [403, 429, 502] {
            let calls = Team2LockedState<[RecordedHttpCall]>([])
            Team2MockURLProtocol.install { request, bodyData in
                let call = Self.recordCall(request, bodyData)
                calls.withLock { $0.append(call) }

                if call.host == "drive-pc.quark.cn" && call.path.hasSuffix("/token") {
                    return Self.jsonReply(["code": statusCode, "message": "temporary block"], statusCode: statusCode)
                }
                if call.host == "drive-h.quark.cn" && call.path.hasSuffix("/token") {
                    return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "h5_stoken"]])
                }
                if call.path.hasSuffix("/detail") {
                    return Self.jsonReply([
                        "status": 200,
                        "code": 0,
                        "metadata": ["_total": 1],
                        "data": [
                            "share": ["title": "H5 Failover OK", "status": 1],
                            "list": [[
                                "fid": "h5_f1",
                                "file_name": "Failover.EP01.mkv",
                                "dir": false,
                                "file_type": 1,
                                "category": 1,
                                "size": 1_500_000_000,
                                "share_fid_token": "h5_sft",
                            ]],
                        ],
                    ])
                }
                return Self.jsonReply(["code": 404], statusCode: 404)
            }

            let session = makeMockSession()
            defer { session.invalidateAndCancel() }
            let quarkClient = QuarkDriveClient(session: session)
            let listing = try await quarkClient.listShare(shareUrl: "https://pan.quark.cn/s/qkFailover\(statusCode)")
            XCTAssertEqual(listing.files.count, 1)

            let h5TokenCall = try XCTUnwrap(
                calls.value.first(where: { $0.host == "drive-h.quark.cn" && $0.path.hasSuffix("/token") }),
                "Expected failover to drive-h.quark.cn on HTTP \(statusCode)"
            )
            XCTAssertTrue(h5TokenCall.query.contains("pr=ucpro"))
            XCTAssertTrue(h5TokenCall.query.contains("fr=h5"))
            XCTAssertEqual(h5TokenCall.header("Origin"), "https://pan.quark.cn")
            Team2MockURLProtocol.reset()
        }

        // B. Persistent 429 & 502 MUST NEVER throw a message containing "失效"
        for persistentStatus in [429, 502] {
            Team2MockURLProtocol.install { _, _ in
                Self.jsonReply(["code": persistentStatus, "message": "busy"], statusCode: persistentStatus)
            }
            let session = makeMockSession()
            defer { session.invalidateAndCancel() }
            let quarkClient = QuarkDriveClient(session: session)
            do {
                _ = try await quarkClient.listShare(shareUrl: "https://pan.quark.cn/s/qkBusy\(persistentStatus)")
                XCTFail("Expected persistent HTTP \(persistentStatus) to throw")
            } catch {
                let msg = error.localizedDescription
                XCTAssertFalse(msg.contains("失效"), "Transient HTTP \(persistentStatus) must NOT contain 失效: \(msg)")
                XCTAssertTrue(msg.contains("\(persistentStatus)") || msg.contains("限流") || msg.contains("波动"))
            }
            Team2MockURLProtocol.reset()
        }

        // C. UC stale cookie recovery (31001) + Ali anonymous ShareLinkTokenInvalid MUST NOT throw netdiskSessionExpired
        let ucCalls = Team2LockedState<[RecordedHttpCall]>([])
        Team2MockURLProtocol.install { request, bodyData in
            let call = Self.recordCall(request, bodyData)
            ucCalls.withLock { $0.append(call) }
            if call.host == "pc-api.uc.cn" && call.path.hasSuffix("/token") {
                if !(call.header("Cookie") ?? "").isEmpty {
                    return Self.jsonReply(["status": 200, "code": 31001, "message": "未登录"])
                }
                return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "uc_anon_st"]])
            }
            if call.host == "pc-api.uc.cn" && call.path.hasSuffix("/detail") {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 1],
                    "data": [
                        "share": ["title": "UC Anon OK", "status": 1],
                        "list": [[
                            "fid": "uc_anon_f1",
                            "file_name": "UC.EP01.mkv",
                            "dir": false,
                            "file_type": 1,
                            "category": 1,
                            "size": 1_200_000_000,
                            "share_fid_token": "uc_sft",
                        ]],
                    ],
                ])
            }
            if call.host == "api.aliyundrive.com" {
                return Self.jsonReply(["code": "ShareLinkTokenInvalid", "message": "share token invalid"], statusCode: 400)
            }
            return Self.jsonReply(["code": 404], statusCode: 404)
        }
        defer { Team2MockURLProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let shareClient = CloudShareClient(session: session)

        let ucRecovered = try await shareClient.listShare(
            rawUrl: "https://drive.uc.cn/s/ucStale01",
            cookieProvider: { _ in "__pus=stale_uc" }
        )
        XCTAssertEqual(ucRecovered.files.count, 1)
        let ucTokenCalls = ucCalls.value.filter { $0.host == "pc-api.uc.cn" && $0.path.hasSuffix("/token") }
        XCTAssertEqual(ucTokenCalls.count, 2)
        XCTAssertNil(ucTokenCalls[1].header("Cookie"))

        do {
            _ = try await shareClient.listShare(rawUrl: "https://www.alipan.com/s/aliTokInvalid01")
            XCTFail("Expected ShareLinkTokenInvalid to throw")
        } catch let err as MarcoError {
            if case .netdiskSessionExpired = err {
                XCTFail("Anonymous ShareLinkTokenInvalid MUST NOT throw netdiskSessionExpired")
            }
            XCTAssertFalse(err.localizedDescription.contains("失效"))
        }
    }

    // MARK: 3. All-Format Passcode Extraction, Custom Schemes, WoggSource & CmsClient Context + Silent Dead-Link Filter

    func testAllFormatPasscodeExtractionCustomSchemesAndWoggDetailHtml() throws {
        // All passcode formats via extractPasscode
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "提取码8888"), "8888")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "访问码:ab12"), "ab12")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "密码：9988"), "9988")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "提取密码: 123456"), "123456")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "口令cd34"), "cd34")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789#pwd=5678"), "5678")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789#5678"), "5678")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789|1234"), "1234")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789$8888"), "8888")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "夸克[提取码:8888]$https://pan.quark.cn/s/abc123456789"), "8888")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "夸克(提取码8888)$https://pan.quark.cn/s/abc123456789"), "8888")
        XCTAssertEqual(CloudShareUrlNormalizer.extractPasscode(from: "阿里网盘【密码：a1b2】$https://www.alipan.com/s/aliShare001"), "a1b2")
        XCTAssertNil(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789$$$8888"))
        XCTAssertNil(CloudShareUrlNormalizer.extractPasscode(from: "https://pan.quark.cn/s/abc123456789#/list/share/dir001"))

        // Normalization across all formats
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789 提取码8888"),
            "https://pan.quark.cn/s/abc123456789?pwd=8888"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789 访问码:ab12"),
            "https://pan.quark.cn/s/abc123456789?pwd=ab12"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789 密码：9988"),
            "https://pan.quark.cn/s/abc123456789?pwd=9988"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789 口令cd34"),
            "https://pan.quark.cn/s/abc123456789?pwd=cd34"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789#pwd=5678"),
            "https://pan.quark.cn/s/abc123456789?pwd=5678"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("https://pan.quark.cn/s/abc123456789|1234"),
            "https://pan.quark.cn/s/abc123456789?pwd=1234"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("夸克[提取码:8888]$https://pan.quark.cn/s/abc123456789"),
            "https://pan.quark.cn/s/abc123456789?pwd=8888"
        )

        // attachPasscodeIfMissing
        XCTAssertEqual(
            CloudShareUrlNormalizer.attachPasscodeIfMissing("https://pan.quark.cn/s/abc123456789", context: "夸克网盘(提取码8888)"),
            "https://pan.quark.cn/s/abc123456789?pwd=8888"
        )
        XCTAssertEqual(
            CloudShareUrlNormalizer.attachPasscodeIfMissing("https://pan.quark.cn/s/abc123456789?pwd=1111", context: "夸克[提取码:8888]"),
            "https://pan.quark.cn/s/abc123456789?pwd=1111"
        )

        // Extended custom scheme unwrapping & mmwogg://quark?pwd_id= synthesis + pikpak.me host support
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmwogg://quark?pwd_id=qkSynth01&passcode=8888"),
            "https://pan.quark.cn/s/qkSynth01?pwd=8888"
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mm115://share/sw11501?pwd=ab12"),
            Self.buildUrlString(host: "115.com", path: "/s/sw11501", query: [("pwd", "ab12")])
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmxunlei://share/VN1234?pwd=4x9y"),
            Self.buildUrlString(host: "pan.xunlei.com", path: "/s/VN1234", query: [("pwd", "4x9y")])
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmtianyi://share/AbCd1234?pwd=ty88"),
            Self.buildUrlString(host: "cloud.189.cn", path: "/t/AbCd1234", query: [("pwd", "ty88")])
        )
        XCTAssertEqual(
            try CloudShareUrlNormalizer.normalizeCloudShareUrl("mmpikpak://share/VOM1234"),
            Self.buildUrlString(host: "mypikpak.com", path: "/s/VOM1234")
        )
        XCTAssertEqual(CloudShareUrlNormalizer.cloudProviderForHost("pikpak.me"), "pikpak")
        XCTAssertEqual(CloudShareUrlNormalizer.cloudProviderForHost("www.pikpak.me"), "pikpak")

        // QuarkDriveClient.parseShareUrl & AliShareClient.parseShareUrl enhanced passcode extraction
        let parsedQuark = try XCTUnwrap(QuarkDriveClient.parseShareUrl("夸克[提取码:8888]$https://pan.quark.cn/s/abc123456789"))
        XCTAssertEqual(parsedQuark.pwdId, "abc123456789")
        XCTAssertEqual(parsedQuark.passcode, "8888")

        let parsedAli = try XCTUnwrap(AliShareClient.parseShareUrl("阿里网盘【密码：a1b2】$https://www.alipan.com/s/aliShare001"))
        XCTAssertEqual(parsedAli.shareId, "aliShare001")
        XCTAssertEqual(parsedAli.passcode, "a1b2")

        // WoggSource.parseDetailHtml: <a href="..."> share links + adjacent sibling passcodes
        let detailHtml = """
        <html><body>
          <h1>流浪地球 4K</h1>
          <div class="module-row-one">
            <a href="https://pan.quark.cn/s/woggAnchor01">夸克原盘</a>
            <span>提取码：7788</span>
          </div>
          <div class="module-row-one">
            <a href="https://www.alipan.com/s/woggAliAnchor02">阿里云盘 访问码:ab12</a>
          </div>
          <div class="module-row-one">
            <a data-clipboard-text="https://drive.uc.cn/s/woggUcClip03">复制链接</a>
            <em>口令cd34</em>
          </div>
          <div class="module-row-one">
            <a href="https://pan.quark.cn/s/woggNoPass04">夸克无密码线路</a>
          </div>
        </body></html>
        """
        let parsedWogg = WoggSource.parseDetailHtml(
            html: detailHtml,
            baseUrl: URL(string: "https://wogg.example/")!,
            id: "1001"
        )
        let extractedUrls = parsedWogg.shareJobs.compactMap { $0.shareUrl }
        XCTAssertTrue(extractedUrls.contains("https://pan.quark.cn/s/woggAnchor01?pwd=7788"), "Got: \(extractedUrls)")
        XCTAssertTrue(extractedUrls.contains("https://www.alipan.com/s/woggAliAnchor02?pwd=ab12"), "Got: \(extractedUrls)")
        XCTAssertTrue(extractedUrls.contains("https://drive.uc.cn/s/woggUcClip03?pwd=cd34"), "Got: \(extractedUrls)")
        XCTAssertTrue(extractedUrls.contains("https://pan.quark.cn/s/woggNoPass04"), "Previous row passcode must not bleed into next row: \(extractedUrls)")
    }

    func testCmsClientContextPasscodeAttachmentAndSilentDeadLinkFiltering() async throws {
        let tokenBodies = Team2LockedState<[String: String]>([:])
        Team2MockURLProtocol.install { request, bodyData in
            let path = request.url?.path ?? ""
            if path == "/1/clouddrive/share/sharepage/token" {
                let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
                let pwdId = (obj?["pwd_id"] as? String) ?? ""
                let pass = (obj?["passcode"] as? String) ?? ""
                tokenBodies.withLock { $0[pwdId] = pass }

                if pwdId == "qkDead404" {
                    return Self.jsonReply(["status": 404, "code": 41010, "message": "分享已失效"], statusCode: 404)
                }
                if pwdId == "qkRate429" {
                    return Self.jsonReply(["status": 429, "code": 429, "message": "rate limit"], statusCode: 429)
                }
                if pwdId == "qkPassEpName" || pwdId == "qkPassLineName" {
                    guard pass == "8888" else {
                        return Self.jsonReply(["status": 400, "code": 41008, "message": "提取码错误"], statusCode: 400)
                    }
                    return Self.jsonReply(["status": 200, "code": 0, "data": ["stoken": "st_\(pwdId)"]])
                }
            }
            if path == "/1/clouddrive/share/sharepage/detail" {
                return Self.jsonReply([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 1],
                    "data": [
                        "share": ["title": "Valid Share", "status": 1],
                        "list": [[
                            "fid": "ep_valid_1",
                            "file_name": "Feature.S01E01.2160p.mkv",
                            "dir": false,
                            "file_type": 1,
                            "category": 1,
                            "size": 4_200_000_000,
                            "share_fid_token": "sft_valid",
                        ]],
                    ],
                ])
            }
            return Self.jsonReply(["code": 404], statusCode: 404)
        }
        defer { Team2MockURLProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let resilient = ResilientHttpClient(session: session)
        let shareClient = CloudShareClient(
            httpClient: resilient,
            quarkClient: QuarkDriveClient(httpClient: resilient, apiBaseUrl: "https://quark.ctx.test")
        )
        let cmsClient = CmsClient(timeoutSeconds: 6, session: session, cloudShareClient: shareClient)

        // Passcodes placed ONLY in ep.name and line.name, plus 1 dead share + 1 transient 429 share
        let video = CmsVideo(
            id: "ctx_pass_vid",
            title: "星际穿越",
            lines: [
                CmsLine(id: "l1", name: "夸克主线", episodes: [
                    CmsEpisode(name: "夸克[提取码:8888]", url: "mmshare://https://pan.quark.cn/s/qkPassEpName"),
                ]),
                CmsLine(id: "l2", name: "夸克网盘(提取码8888)", episodes: [
                    CmsEpisode(name: "正片", url: "https://pan.quark.cn/s/qkPassLineName"),
                ]),
                CmsLine(id: "l3", name: "失效线路", episodes: [
                    CmsEpisode(name: "全集", url: "https://pan.quark.cn/s/qkDead404"),
                ]),
                CmsLine(id: "l4", name: "限流线路", episodes: [
                    CmsEpisode(name: "全集", url: "https://pan.quark.cn/s/qkRate429"),
                ]),
            ]
        )

        let expanded = await cmsClient.expandMmShareLines(video, storage: nil)
        XCTAssertEqual(tokenBodies.value["qkPassEpName"], "8888", "Passcode in ep.name must be attached before listShare")
        XCTAssertEqual(tokenBodies.value["qkPassLineName"], "8888", "Passcode in line.name must be attached before listShare")
        XCTAssertEqual(expanded.video.lines.count, 2, "Only the 2 valid shares should remain after silent dead-link filtering")
        XCTAssertTrue(expanded.video.sourceWarnings.isEmpty, "Failed/withdrawn share warnings must be silently discarded when valid playable episodes exist")
        XCTAssertFalse(expanded.hadTransientError, "hadTransientError must be false when >= 1 valid share expanded cleanly")

        // When ALL shares hit transient 429, it must NOT be treated as withdrawn (preserves original fallback & hadTransientError == true)
        let onlyTransientVideo = CmsVideo(
            id: "only_429_vid",
            title: "限流测试",
            lines: [
                CmsLine(id: "t1", name: "夸克线路", episodes: [
                    CmsEpisode(name: "全集", url: "https://pan.quark.cn/s/qkRate429"),
                ]),
            ]
        )
        let transientResult = await cmsClient.expandMmShareLines(onlyTransientVideo, storage: nil)
        XCTAssertTrue(transientResult.hadTransientError, "429 must be classified as transientError, never withdrawn")
        XCTAssertEqual(transientResult.video.lines.count, 1, "Transient failure must fall back to original line instead of dropping it")
    }

    // MARK: 4. Bilibili HTTP 412 Self-Healing & Persisted Visitor Fingerprint

    func testBilibili412SelfHealingPreservesSessdataAndPersistsFingerprint() async throws {
        // 4A. Fingerprint store generates legal <UUID>infoc + epoch b_nut and persists to UserDefaults
        let suiteName = "com.pilipala.test.bili.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let store1 = BilibiliFingerprintStore(defaults: isolatedDefaults)
        let fp1 = store1.currentFingerprint()
        XCTAssertTrue(fp1.buvid3.hasSuffix("infoc"))
        let uuidPrefix = String(fp1.buvid3.dropLast("infoc".count))
        XCTAssertNotNil(UUID(uuidString: uuidPrefix), "buvid3 prefix must be a valid UUID: \(fp1.buvid3)")
        XCTAssertEqual(uuidPrefix, uuidPrefix.uppercased())
        XCTAssertTrue(fp1.bNut.allSatisfy(\.isNumber) && !fp1.bNut.isEmpty)

        // Second store reading same UserDefaults must reuse persisted fingerprint
        let store2 = BilibiliFingerprintStore(defaults: isolatedDefaults)
        let fp2 = store2.currentFingerprint()
        XCTAssertEqual(fp2.buvid3, fp1.buvid3)
        XCTAssertEqual(fp2.bNut, fp1.bNut)
        XCTAssertEqual(isolatedDefaults.string(forKey: BilibiliFingerprintStore.buvid3DefaultsKey), fp1.buvid3)
        XCTAssertEqual(isolatedDefaults.string(forKey: BilibiliFingerprintStore.bNutDefaultsKey), fp1.bNut)

        // 4B. applyBilibiliHeadersIfNeeded injects buvid3/b_nut + Referer + desktop UA while preserving SESSDATA
        var biliReq = URLRequest(url: URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD")!)
        biliReq.setValue("SESSDATA=secret_sess; bili_jct=csrf_token; DedeUserID=12345", forHTTPHeaderField: "Cookie")
        biliReq.setValue("okhttp/3.15", forHTTPHeaderField: "User-Agent")
        ResilientHttpClient.applyBilibiliHeadersIfNeeded(to: &biliReq)

        let mergedCookie = try XCTUnwrap(biliReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertTrue(mergedCookie.contains("SESSDATA=secret_sess"), "Must strictly preserve SESSDATA")
        XCTAssertTrue(mergedCookie.contains("bili_jct=csrf_token"), "Must strictly preserve bili_jct")
        XCTAssertTrue(mergedCookie.contains("DedeUserID=12345"), "Must strictly preserve DedeUserID")
        XCTAssertTrue(mergedCookie.contains("buvid3="))
        XCTAssertTrue(mergedCookie.contains("infoc"))
        XCTAssertTrue(mergedCookie.contains("b_nut="))
        XCTAssertFalse(mergedCookie.contains("MARCOMOVIE-APPLE-CLIENT-BUVID3-INFOC"))
        XCTAssertEqual(biliReq.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/")
        let ua = try XCTUnwrap(biliReq.value(forHTTPHeaderField: "User-Agent"))
        XCTAssertTrue(ua.contains("Mozilla/5.0") && !ua.contains("okhttp"))

        // Non-Bilibili request must remain untouched
        var otherReq = URLRequest(url: URL(string: "https://api.example.test/data")!)
        otherReq.setValue("okhttp/3.15", forHTTPHeaderField: "User-Agent")
        ResilientHttpClient.applyBilibiliHeadersIfNeeded(to: &otherReq)
        XCTAssertNil(otherReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(otherReq.value(forHTTPHeaderField: "Referer"))
        XCTAssertEqual(otherReq.value(forHTTPHeaderField: "User-Agent"), "okhttp/3.15")

        // 4C. shouldRetryWithFallbackUa includes HTTP 412
        XCTAssertTrue(ResilientHttpClient.shouldRetryWithFallbackUa(statusCode: 412, data: Data()))

        // 4D. End-to-end HTTP 412 self-healing via ResilientHttpClient.send (regenerates buvid3 while keeping SESSDATA)
        let biliCalls = Team2LockedState<[RecordedHttpCall]>([])
        Team2MockURLProtocol.install { request, bodyData in
            let call = Self.recordCall(request, bodyData)
            let attempt = biliCalls.withLock { list -> Int in
                list.append(call)
                return list.count
            }
            if attempt == 1 {
                return Self.jsonReply(["code": -412, "message": "Precondition Failed"], statusCode: 412)
            }
            return Self.jsonReply(["code": 0, "data": ["title": "Healed OK"]])
        }
        defer { Team2MockURLProtocol.reset() }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let client = ResilientHttpClient(session: session)

        var liveReq = URLRequest(url: URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD")!)
        liveReq.setValue("SESSDATA=secret_sess", forHTTPHeaderField: "Cookie")
        liveReq.setValue("okhttp/3.15", forHTTPHeaderField: "User-Agent")

        let (_, http, _) = try await client.send(liveReq, retryUaFallback: true)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(biliCalls.value.count, 2, "Expected initial 412 + 1 self-healed retry")

        let cookie1 = try XCTUnwrap(biliCalls.value[0].header("Cookie"))
        let cookie2 = try XCTUnwrap(biliCalls.value[1].header("Cookie"))
        XCTAssertTrue(cookie1.contains("SESSDATA=secret_sess"))
        XCTAssertTrue(cookie2.contains("SESSDATA=secret_sess"), "412 retry MUST preserve SESSDATA=secret_sess")
        XCTAssertTrue(cookie1.contains("buvid3=") && cookie1.contains("b_nut="))
        XCTAssertTrue(cookie2.contains("buvid3=") && cookie2.contains("b_nut="))
        XCTAssertNotEqual(cookie1, cookie2, "412 retry should refresh buvid3 visitor fingerprint")
        XCTAssertEqual(biliCalls.value[1].header("Referer"), "https://www.bilibili.com/")

        // 4E. CspBridge playurl & search/detail attach real persisted visitor cookies (not hardcoded fake string)
        let capturedPlayHeaders = Team2LockedState<[String: String]>([:])
        let bridge = CspBridge(
            textFetcher: { _, headers in
                capturedPlayHeaders.withLock { $0 = headers }
                return #"{"code":0,"data":{"durl":[{"url":"https://cdn.example/bili.mp4"}]}}"#
            }
        )
        let biliSite = CmsSite(key: "bili_test", rawKey: "bili_test", name: "B站测试", type: 3, api: "csp_Bili")
        let resolvedPlay = try await bridge.resolvePlayUrl(
            site: biliSite,
            episodeUrl: "https://api.bilibili.com/x/player/playurl?bvid=BV1xx&cid=12345&qn=64&fnval=1"
        )
        XCTAssertEqual(resolvedPlay?.url, "https://cdn.example/bili.mp4")
        let playCookie = try XCTUnwrap(capturedPlayHeaders.value["Cookie"])
        XCTAssertTrue(playCookie.contains("buvid3=") && playCookie.contains("infoc") && playCookie.contains("b_nut="))
        XCTAssertFalse(playCookie.contains("MARCOMOVIE-APPLE-CLIENT-BUVID3-INFOC"))
        XCTAssertEqual(capturedPlayHeaders.value["Referer"], "https://www.bilibili.com/")
    }
}
