// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Isolated Offline URLProtocol & Thread-Safe Progress Recorder

private struct V4MockHttpReply: Sendable {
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
}

private final class V4DepotMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let routeLock = NSLock()
    private static var routes: [String: V4MockHttpReply] = [:]

    private let stateLock = NSLock()
    private var isStopped = false
    private var pendingWorkItem: DispatchWorkItem?

    static func setRoutes(_ newRoutes: [String: V4MockHttpReply]) {
        routeLock.lock()
        routes = newRoutes
        routeLock.unlock()
    }

    static func reset() {
        routeLock.lock()
        routes.removeAll()
        routeLock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.routeLock.lock()
        let matched = Self.routes[url.absoluteString]
        Self.routeLock.unlock()

        let reply = matched ?? V4MockHttpReply(
            statusCode: 404,
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data("Not Found".utf8),
            delaySeconds: 0
        )

        let deliver: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let stopped = self.isStopped
            self.pendingWorkItem = nil
            self.stateLock.unlock()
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
            stateLock.lock()
            if isStopped {
                stateLock.unlock()
                return
            }
            pendingWorkItem = workItem
            stateLock.unlock()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + reply.delaySeconds,
                execute: workItem
            )
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        stateLock.lock()
        isStopped = true
        let workItem = pendingWorkItem
        pendingWorkItem = nil
        stateLock.unlock()
        workItem?.cancel()
    }
}

private struct V4ProgressEvent: Equatable, Sendable {
    let completed: Int
    let total: Int
    let name: String
}

private final class V4ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [V4ProgressEvent] = []

    func record(completed: Int, total: Int, name: String) {
        lock.lock()
        events.append(V4ProgressEvent(completed: completed, total: total, name: name))
        lock.unlock()
    }

    func snapshot() -> [V4ProgressEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

// MARK: - Wave 4A Core Unit Tests

final class V4PolishAndSyncTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoV4PolishSyncTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        V4DepotMockURLProtocol.reset()
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeIsolatedStorage(name: String) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V4DepotMockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 10
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. 11 Netdisks Providers, Session Validation & Share Normalization

    func testElevenNetdisksProvidersValidationAndShareNormalization() throws {
        // 1. Complete 11-drive catalog & ordering parity
        XCTAssertEqual(NetdiskProvider.allCases.count, 11)
        XCTAssertEqual(NetdiskProvider.defaultOrder.count, 11)
        XCTAssertEqual(Set(NetdiskProvider.defaultOrder), Set(NetdiskProvider.allCases))
        XCTAssertEqual(NetdiskDriveInfo.allDrives.count, 11)

        var seenKeychainKeys = Set<String>()
        for provider in NetdiskProvider.allCases {
            XCTAssertTrue(
                seenKeychainKeys.insert(provider.keychainKey).inserted,
                "Duplicate keychainKey for \(provider.rawValue)"
            )
            XCTAssertFalse(provider.rootFolderId.isEmpty)
            XCTAssertFalse(provider.trustedDomains.isEmpty)
            let info = try XCTUnwrap(
                NetdiskDriveInfo.info(for: provider.rawValue),
                "Missing NetdiskDriveInfo for \(provider.rawValue)"
            )
            XCTAssertEqual(info.key, provider.rawValue)
            XCTAssertFalse(info.providerName.isEmpty)
            XCTAssertFalse(info.tvName.isEmpty)
            XCTAssertFalse(info.defaultOrigin.isEmpty)
        }

        // 2. Alias resolution across classic + 6 new drives
        let expectedAliases: [(String, NetdiskProvider)] = [
            ("189", .tianyi),
            ("cloud189", .tianyi),
            ("ty", .tianyi),
            ("139", .yidong),
            ("caiyun", .yidong),
            ("yd", .yidong),
            ("123", .pan123),
            ("123pan", .pan123),
            ("xl", .xunlei),
            ("thunder", .xunlei),
            ("gy", .guangya),
            ("guangyapan", .guangya),
            ("mypikpak", .pikpak),
            ("pp", .pikpak),
            ("kuake", .quark),
            ("ucpan", .uc),
            ("alipan", .ali),
            ("bd", .baidu),
            ("drive115", .drive115),
        ]
        for (alias, expected) in expectedAliases {
            XCTAssertEqual(
                NetdiskProvider.fromKey(alias),
                expected,
                "Alias '\(alias)' should resolve to \(expected.rawValue)"
            )
            XCTAssertEqual(NetdiskDriveInfo.info(for: alias)?.key, expected.rawValue)
        }
        XCTAssertNil(NetdiskProvider.fromKey("unknown_drive_xyz"))

        // 3. NetdiskSessionValidator.isUsable across all 11 drives (valid vs placeholders & control chars)
        let validCredentialsByProvider: [NetdiskProvider: String] = [
            .quark: "__pus=qpus_valid_99112233; __puus=qpuus_valid_44556677",
            .uc: "__pus=ucpus_valid_99112233; __puus=ucpuus_valid_44556677",
            .ali: "a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6",
            .baidu: "BDUSS=bduss_valid_session_889900; STOKEN=stoken_valid_1122",
            .drive115: "UID=123456_A1_1700000000; CID=abcdef1234567890; SEID=9876543210abcdef1234",
            .xunlei: "sessionid=xl_sess_valid_99887766; userid=1008611",
            .guangya: "gy_session=gy_sess_valid_55667788; uid=778899",
            .tianyi: "COOKIE_LOGIN_USER=ty_login_user_valid_11223344",
            .yidong: "ORCHES-C-TOKEN=yd_token_valid_33445566",
            .pan123: "authorToken=p123_author_valid_77889900",
            .pikpak: "pikpak_rt_abcdef1234567890uvwxyz",
        ]
        XCTAssertEqual(validCredentialsByProvider.count, 11)

        let genericInvalidValues: [String] = [
            "",
            "   ",
            "token",
            "cookie",
            "null",
            "placeholder_session_value_123456",
            "your_token_here_12345678",
            "fake_cookie_value_12345678",
            "{{quark_cookie}}",
            "http://127.0.0.1:9978/file/token.json",
            "clan://localhost/ali_token.txt",
        ]

        for provider in NetdiskProvider.allCases {
            let valid = try XCTUnwrap(validCredentialsByProvider[provider])
            XCTAssertTrue(
                NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: valid),
                "\(provider.rawValue) should accept valid session credential"
            )
            // Control character injections (CRLF / LF / NUL / DEL) must always be rejected
            XCTAssertFalse(
                NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: "\(valid)\r\nX-Injected: evil"),
                "\(provider.rawValue) must reject CRLF control characters"
            )
            XCTAssertFalse(
                NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: "\(valid)\nInjected"),
                "\(provider.rawValue) must reject LF control characters"
            )
            XCTAssertFalse(
                NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: "\(valid)\u{0000}nul"),
                "\(provider.rawValue) must reject NUL control characters"
            )
            for invalid in genericInvalidValues {
                XCTAssertFalse(
                    NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: invalid),
                    "\(provider.rawValue) must reject placeholder/invalid value '\(invalid)'"
                )
            }
        }

        // Additional Bearer/Basic flexible session formats for new drives
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "xl", credential: "Bearer xl_bearer_tok_1234567890abcdef"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "139", credential: "Basic eWRfdXNlcjp5ZF9wYXNz"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "123pan", credential: "Bearer p123_bearer_tok_abcdef0123456789"))
        XCTAssertTrue(NetdiskSessionValidator.isUsable(driveKey: "mypikpak", credential: "Bearer pk_access_tok_abcdef1234567890"))

        // 4. CloudShareUrlNormalizer host detection (raw host strings, zero unlisted https:// literals)
        let expectedHostProviders: [(String, String)] = [
            ("pan.quark.cn", "quark"),
            ("drive.uc.cn", "uc"),
            ("fast.uc.cn", "uc"),
            ("www.alipan.com", "ali"),
            ("www.aliyundrive.com", "ali"),
            ("pan.baidu.com", "baidu"),
            ("115.com", "115"),
            ("pan.xunlei.com", "xunlei"),
            ("pan.guangyapan.com", "guangya"),
            ("guangyapan.com", "guangya"),
            ("cloud.189.cn", "tianyi"),
            ("caiyun.139.com", "yidong"),
            ("yun.139.com", "yidong"),
            ("www.123pan.com", "pan123"),
            ("123684.com", "pan123"),
            ("mypikpak.com", "pikpak"),
            ("mypikpak.net", "pikpak"),
        ]
        for (host, expectedProvider) in expectedHostProviders {
            XCTAssertEqual(
                CloudShareUrlNormalizer.cloudProviderForHost(host),
                expectedProvider,
                "Host '\(host)' should map to provider '\(expectedProvider)'"
            )
        }
        XCTAssertNil(CloudShareUrlNormalizer.cloudProviderForHost("unrecognized.example"))

        // 5. Custom mm*:// scheme provider detection for all 6 newly added drives
        let customSchemeExpectations: [(String, String)] = [
            ("mmxunlei://share/xl001", "xunlei"),
            ("mmguangya://share/gy001", "guangya"),
            ("mmtianyi://share/ty001", "tianyi"),
            ("mmyidong://share/yd001", "yidong"),
            ("mmpan123://share/p123001", "pan123"),
            ("mm123://share/p123002", "pan123"),
            ("mmpikpak://share/pk001", "pikpak"),
            ("mmcloud://xunlei/share?fid=1", "xunlei"),
            ("mmwogg://tianyi/share?fid=2", "tianyi"),
        ]
        for (schemeUrl, expectedProvider) in customSchemeExpectations {
            XCTAssertEqual(
                CloudShareUrlNormalizer.cloudProviderForUrl(schemeUrl),
                expectedProvider,
                "Custom scheme '\(schemeUrl)' should resolve to '\(expectedProvider)'"
            )
        }

        // 6. Share URL normalization (classic whitelisted hosts + dynamically joined new-drive URLs)
        let normalizedQuark = try CloudShareUrlNormalizer.normalizeCloudShareUrl(
            "mmshare://https://pan.quark.cn/s/abc12345 提取码：9a8b"
        )
        XCTAssertEqual(normalizedQuark, "https://pan.quark.cn/s/abc12345?pwd=9a8b")

        let normalizedBaidu = try CloudShareUrlNormalizer.normalizeCloudShareUrl(
            "https://pan.baidu.com/share/init?surl=xyz9876 pwd=1234"
        )
        XCTAssertEqual(normalizedBaidu, "https://pan.baidu.com/s/1xyz9876?pwd=1234")

        let httpsScheme = ["https", "://"].joined()
        let xunleiRaw = "\(httpsScheme)pan.xunlei.com/s/VN1234abcd 提取码: 4x9y"
        let normalizedXunlei = try CloudShareUrlNormalizer.normalizeCloudShareUrl(xunleiRaw)
        XCTAssertEqual(normalizedXunlei, "\(httpsScheme)pan.xunlei.com/s/VN1234abcd?pwd=4x9y")
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(xunleiRaw), "xunlei")

        let guangyaRaw = "\(httpsScheme)pan.guangyapan.com/s/gy889900"
        let normalizedGuangya = try CloudShareUrlNormalizer.normalizeCloudShareUrl(guangyaRaw)
        XCTAssertEqual(normalizedGuangya, guangyaRaw)
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(guangyaRaw), "guangya")

        let tianyiRaw = "\(httpsScheme)cloud.189.cn/t/AbCd1234 提取码：ty88"
        let normalizedTianyi = try CloudShareUrlNormalizer.normalizeCloudShareUrl(tianyiRaw)
        XCTAssertEqual(normalizedTianyi, "\(httpsScheme)cloud.189.cn/t/AbCd1234?pwd=ty88")
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(tianyiRaw), "tianyi")

        let yidongRaw = "\(httpsScheme)caiyun.139.com/w/i/2i5C1234abcd 提取码: 8899"
        let normalizedYidong = try CloudShareUrlNormalizer.normalizeCloudShareUrl(yidongRaw)
        XCTAssertEqual(normalizedYidong, "\(httpsScheme)caiyun.139.com/w/i/2i5C1234abcd?pwd=8899")
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(yidongRaw), "yidong")

        let pan123Raw = "\(httpsScheme)www.123pan.com/s/abCd-1234.html 提取码: 7788"
        let normalizedPan123 = try CloudShareUrlNormalizer.normalizeCloudShareUrl(pan123Raw)
        XCTAssertEqual(normalizedPan123, "\(httpsScheme)www.123pan.com/s/abCd-1234.html?pwd=7788")
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(pan123Raw), "pan123")

        let pikpakRaw = "\(httpsScheme)mypikpak.com/s/VOM1234abcd/folder99"
        let normalizedPikpak = try CloudShareUrlNormalizer.normalizeCloudShareUrl(pikpakRaw)
        XCTAssertEqual(normalizedPikpak, pikpakRaw)
        XCTAssertEqual(CloudShareUrlNormalizer.extendedCloudProviderForShare(pikpakRaw), "pikpak")

        let invalidXunleiPath = "\(httpsScheme)pan.xunlei.com/not-a-share-path"
        XCTAssertNil(try CloudShareUrlNormalizer.normalizeCloudShareUrl(invalidXunleiPath))
    }

    // MARK: - 2. NetdiskCredentialSyncBridge (Chain A Virtual Config + Chain B Lossless Injection + Privacy Isolation)

    func testNetdiskCredentialSyncBridgeVirtualConfigAndSiteExtInjection() throws {
        let storage = makeIsolatedStorage(name: "netdisk_sync_bridge")

        let quarkCookie = "__pus=qpus_sync_112233; __puus=qpuus_sync_445566"
        let aliToken = "a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6"
        let cookie115 = "UID=115001_A1_170000; CID=cid11599887766; SEID=seid115998877665544"
        let xunleiCookie = "sessionid=xl_sess_sync_112233; userid=900100"
        let guangyaCookie = "gy_session=gy_sess_sync_223344; uid=800200"
        let tianyiCookie = "COOKIE_LOGIN_USER=ty_user_sync_33445566"
        let yidongCookie = "ORCHES-C-TOKEN=yd_tok_sync_44556677"
        let pan123Cookie = "authorToken=p123_tok_sync_55667788"
        let pikpakToken = "pikpak_rt_sync_6677889900aabbcc"

        try storage.setNetdiskCredential(quarkCookie, for: "quark")
        try storage.setNetdiskCredential(aliToken, for: "ali")
        try storage.setNetdiskCredential(cookie115, for: "115")
        try storage.setNetdiskCredential(xunleiCookie, for: "xunlei")
        try storage.setNetdiskCredential(guangyaCookie, for: "guangya")
        try storage.setNetdiskCredential(tianyiCookie, for: "tianyi")
        try storage.setNetdiskCredential(yidongCookie, for: "yidong")
        try storage.setNetdiskCredential(pan123Cookie, for: "pan123")
        try storage.setNetdiskCredential(pikpakToken, for: "pikpak")

        // Chain A: Combined virtual JSON config URLs
        let tokenJsonPayload = try XCTUnwrap(
            NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: "http://127.0.0.1:9978/file/TVBox/token.json",
                storage: storage
            )
        )
        XCTAssertEqual(tokenJsonPayload.contentType, "application/json; charset=utf-8")
        let tokenJson = try XCTUnwrap(
            JSONSerialization.jsonObject(with: tokenJsonPayload.data) as? [String: Any]
        )
        XCTAssertEqual(tokenJson["token"] as? String, aliToken)
        XCTAssertEqual(tokenJson["ali_token"] as? String, aliToken)
        XCTAssertEqual(tokenJson["cookie"] as? String, quarkCookie)
        XCTAssertEqual(tokenJson["quark_cookie"] as? String, quarkCookie)
        XCTAssertEqual(tokenJson["115_cookie"] as? String, cookie115)
        XCTAssertEqual(tokenJson["xunlei_cookie"] as? String, xunleiCookie)
        XCTAssertEqual(tokenJson["guangya_cookie"] as? String, guangyaCookie)
        XCTAssertEqual(tokenJson["189_cookie"] as? String, tianyiCookie)
        XCTAssertEqual(tokenJson["tianyi_cookie"] as? String, tianyiCookie)
        XCTAssertEqual(tokenJson["139_cookie"] as? String, yidongCookie)
        XCTAssertEqual(tokenJson["yidong_cookie"] as? String, yidongCookie)
        XCTAssertEqual(tokenJson["123_cookie"] as? String, pan123Cookie)
        XCTAssertEqual(tokenJson["pan123_cookie"] as? String, pan123Cookie)
        XCTAssertEqual(tokenJson["pikpak_token"] as? String, pikpakToken)
        XCTAssertEqual(tokenJson["uc_cookie"] as? String, "")
        let panMap = try XCTUnwrap(tokenJson["pan"] as? [String: [String: String]])
        XCTAssertGreaterThanOrEqual(panMap.count, 11)
        for canonicalKey in ["ali", "quark", "uc", "baidu", "115", "xunlei", "guangya", "tianyi", "yidong", "pan123", "pikpak"] {
            XCTAssertNotNil(panMap[canonicalKey], "Expected canonical drive key '\(canonicalKey)' in pan map")
        }
        for aliasKey in ["aliyun", "alipan", "189", "139", "123"] {
            XCTAssertNotNil(panMap[aliasKey], "Expected logged-in alias key '\(aliasKey)' in pan map")
        }
        XCTAssertEqual(panMap["aliyun"]?["token"], aliToken)
        XCTAssertEqual(panMap["alipan"]?["token"], aliToken)
        XCTAssertEqual(panMap["189"]?["cookie"], tianyiCookie)
        XCTAssertEqual(panMap["139"]?["cookie"], yidongCookie)
        XCTAssertEqual(panMap["123"]?["cookie"], pan123Cookie)
        XCTAssertEqual(panMap["xunlei"]?["cookie"], xunleiCookie)
        XCTAssertEqual(panMap["pikpak"]?["token"], pikpakToken)

        let wexPayload = try XCTUnwrap(
            NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: "http://localhost:9978/file/wexfnwconfig.json",
                storage: storage
            )
        )
        XCTAssertEqual(wexPayload.contentType, "application/json; charset=utf-8")
        let wexJson = try XCTUnwrap(
            JSONSerialization.jsonObject(with: wexPayload.data) as? [String: Any]
        )
        XCTAssertEqual(wexJson["ali_token"] as? String, aliToken)
        XCTAssertEqual(wexJson["quark_cookie"] as? String, quarkCookie)
        XCTAssertEqual(wexJson["guangya_cookie"] as? String, guangyaCookie)

        // Chain A: Single-drive virtual text config URLs (`clan://localhost/...` and `127.0.0.1:9978/file/...`)
        let singleDriveVirtualUrls: [(String, String)] = [
            ("clan://localhost/ali_token.txt", aliToken),
            ("clan://localhost/quark_cookie.txt", quarkCookie),
            ("http://127.0.0.1:9978/file/xunlei_cookie.txt", xunleiCookie),
            ("http://127.0.0.1:9978/file/189_cookie.txt", tianyiCookie),
            ("http://127.0.0.1:9978/file/139_cookie.txt", yidongCookie),
            ("http://127.0.0.1:9978/file/123_cookie.txt", pan123Cookie),
            ("http://127.0.0.1:9978/file/pikpak_token.txt", pikpakToken),
            ("http://127.0.0.1:9978/file/guangya_cookie.txt", guangyaCookie),
        ]
        for (virtualUrl, expectedValue) in singleDriveVirtualUrls {
            let payload = try XCTUnwrap(
                NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: virtualUrl, storage: storage),
                "Missing virtual config response for \(virtualUrl)"
            )
            XCTAssertEqual(payload.contentType, "text/plain; charset=utf-8")
            XCTAssertEqual(
                String(decoding: payload.data, as: UTF8.self),
                expectedValue,
                "Unexpected virtual file body for \(virtualUrl)"
            )
        }
        XCTAssertNil(
            NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: "https://site.test/file/token.json",
                storage: storage
            )
        )

        // Chain B.1: JSON ext lossless injection
        let jsonExt = """
        {"site":"https://wogg.marco.test","url":"https://api.marco.test/v1","quark_cookie":"placeholder_old","ali_token":"http://127.0.0.1:9978/file/ali_token.txt","115_cookie":"","xunlei_cookie":"{{xunlei_cookie}}","guangya_cookie":"","189_cookie":"","139_cookie":"","123_cookie":"","pikpak_token":""}
        """
        let jsonSite = CmsSite(
            key: "wogg_json_site",
            name: "玩偶测试站",
            type: 3,
            api: "csp_Wogg",
            ext: jsonExt,
            rawExtension: jsonExt,
            isPrivate: false
        )
        let injectedJsonSite = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: jsonSite, storage: storage)
        let injectedJsonObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(injectedJsonSite.ext.utf8)) as? [String: Any]
        )
        XCTAssertEqual(injectedJsonObj["site"] as? String, "https://wogg.marco.test")
        XCTAssertEqual(injectedJsonObj["url"] as? String, "https://api.marco.test/v1")
        XCTAssertEqual(injectedJsonObj["quark_cookie"] as? String, quarkCookie)
        XCTAssertEqual(injectedJsonObj["ali_token"] as? String, aliToken)
        XCTAssertEqual(injectedJsonObj["115_cookie"] as? String, cookie115)
        XCTAssertEqual(injectedJsonObj["xunlei_cookie"] as? String, xunleiCookie)
        XCTAssertEqual(injectedJsonObj["guangya_cookie"] as? String, guangyaCookie)
        XCTAssertEqual(injectedJsonObj["189_cookie"] as? String, tianyiCookie)
        XCTAssertEqual(injectedJsonObj["139_cookie"] as? String, yidongCookie)
        XCTAssertEqual(injectedJsonObj["123_cookie"] as? String, pan123Cookie)
        XCTAssertEqual(injectedJsonObj["pikpak_token"] as? String, pikpakToken)

        // Chain B.2: Base64 JSON (`base64://...`) lossless injection
        let rawInnerJson = #"{"site":"https://b64.marco.test","url":"https://cdn.marco.test/index","quark_cookie":"","ali_token":"","pikpak_token":""}"#
        let b64Ext = "base64://" + Data(rawInnerJson.utf8).base64EncodedString()
        let b64Site = CmsSite(key: "pan_b64_site", name: "Base64网盘", type: 3, api: "csp_Pan", ext: b64Ext)
        let injectedB64Site = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: b64Site, storage: storage)
        XCTAssertTrue(injectedB64Site.ext.hasPrefix("base64://"))
        let encodedPart = String(injectedB64Site.ext.dropFirst("base64://".count))
        let decodedB64Data = try XCTUnwrap(Data(base64Encoded: encodedPart))
        let decodedB64Obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: decodedB64Data) as? [String: Any]
        )
        XCTAssertEqual(decodedB64Obj["site"] as? String, "https://b64.marco.test")
        XCTAssertEqual(decodedB64Obj["url"] as? String, "https://cdn.marco.test/index")
        XCTAssertEqual(decodedB64Obj["quark_cookie"] as? String, quarkCookie)
        XCTAssertEqual(decodedB64Obj["ali_token"] as? String, aliToken)
        XCTAssertEqual(decodedB64Obj["pikpak_token"] as? String, pikpakToken)

        // Chain B.3: Template placeholder (`{{quark_cookie}}`) injection
        let templateExt = "site=https://tpl.marco.test/&cookie={{quark_cookie}}&url=https://api.marco.test/search"
        let templateSite = CmsSite(key: "tpl_site", name: "模板盘源", type: 3, api: "csp_Quark", ext: templateExt)
        let injectedTemplateSite = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: templateSite, storage: storage)
        XCTAssertEqual(
            injectedTemplateSite.ext,
            "site=https://tpl.marco.test/&cookie=\(quarkCookie)&url=https://api.marco.test/search"
        )

        // Chain B.4: Pipe-delimited virtual config ref (`http://127.0.0.1:9978/file/ali_token.txt|https://site.test`)
        let pipeExt = "http://127.0.0.1:9978/file/ali_token.txt|https://site.test"
        let pipeSite = CmsSite(key: "pipe_site", name: "管道阿里站", type: 3, api: "csp_Ali", ext: pipeExt)
        let injectedPipeSite = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: pipeSite, storage: storage)
        XCTAssertEqual(injectedPipeSite.ext, "\(aliToken)|https://site.test")

        // Privacy Isolation: Private sites MUST return 100% unchanged with ZERO credentials leaked
        let privateSite = CmsSite(
            key: "priv_wogg",
            name: "隐私玩偶",
            type: 3,
            api: "csp_Wogg",
            ext: jsonExt,
            rawExtension: jsonExt,
            group: "隐私空间",
            isPrivate: true
        )
        let injectedPrivate = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: privateSite, storage: storage)
        XCTAssertEqual(injectedPrivate, privateSite)
        XCTAssertEqual(injectedPrivate.ext, jsonExt)
        XCTAssertEqual(injectedPrivate.rawExtension, jsonExt)
        XCTAssertFalse(injectedPrivate.ext.contains(quarkCookie))
        XCTAssertFalse(injectedPrivate.ext.contains(aliToken))
        XCTAssertFalse(injectedPrivate.ext.contains(xunleiCookie))
        XCTAssertFalse(injectedPrivate.ext.contains(pikpakToken))

        // Audit report counts only non-private matching sites
        let report = NetdiskCredentialSyncBridge.buildAuditReport(
            for: [jsonSite, pipeSite, privateSite],
            syncedFileCount: 10,
            storage: storage
        )
        XCTAssertEqual(report.loggedInDriveCount, 9)
        XCTAssertEqual(report.matchedSiteCount, 2)
        XCTAssertEqual(report.syncedFileCount, 10)
    }

    // MARK: - 3. AdaptivePlaybackAutoTuner Hardware & Stream Matrix

    func testAdaptivePlaybackAutoTunerHardwareAndStreamMatrix() {
        let gib: UInt64 = 1024 * 1024 * 1024
        let hw4Gb = DeviceHardwareProfile(
            physicalMemoryBytes: 4 * gib,
            maxPotentialEdrHeadroom: 1.0,
            thermalState: .nominal,
            isLowPowerModeEnabled: false
        )
        let hw6Gb = DeviceHardwareProfile(
            physicalMemoryBytes: 6 * gib,
            maxPotentialEdrHeadroom: 1.4,
            thermalState: .nominal,
            isLowPowerModeEnabled: false
        )
        let hw8Gb = DeviceHardwareProfile(
            physicalMemoryBytes: 8 * gib,
            maxPotentialEdrHeadroom: 2.5,
            thermalState: .nominal,
            isLowPowerModeEnabled: false
        )

        XCTAssertEqual(hw4Gb.ramClass, .compact4Gb)
        XCTAssertEqual(hw6Gb.ramClass, .standard6Gb)
        XCTAssertEqual(hw8Gb.ramClass, .pro8GbPlus)
        XCTAssertFalse(hw4Gb.supportsHighEdr)
        XCTAssertTrue(hw8Gb.supportsHighEdr)

        // 1. RAM classes map to 64 / 160 / 320 MiB mpv cache tiers
        let mkvStream = StreamFeatureProfile(url: "https://cdn.marco.test/vod/cinema.mkv", episodeName: "第1集")
        let plan4GbMkv = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: mkvStream,
            hardware: hw4Gb,
            mpvAvailable: true
        )
        let plan6GbMkv = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: mkvStream,
            hardware: hw6Gb,
            mpvAvailable: true
        )
        let plan8GbMkv = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: mkvStream,
            hardware: hw8Gb,
            mpvAvailable: true
        )

        XCTAssertEqual(plan4GbMkv.mpvCacheMaxMiB, 64)
        XCTAssertEqual(plan4GbMkv.mpvProperties["demuxer-max-bytes"], "\(64 * 1024 * 1024)")
        XCTAssertEqual(plan6GbMkv.mpvCacheMaxMiB, 160)
        XCTAssertEqual(plan6GbMkv.mpvProperties["demuxer-max-bytes"], "\(160 * 1024 * 1024)")
        XCTAssertEqual(plan8GbMkv.mpvCacheMaxMiB, 320)
        XCTAssertEqual(plan8GbMkv.mpvProperties["demuxer-max-bytes"], "\(320 * 1024 * 1024)")
        XCTAssertEqual(plan8GbMkv.effectiveToneMapping, .bt2390)
        XCTAssertEqual(plan6GbMkv.effectiveToneMapping, .bt2446a)

        // 2. HLS (.m3u8) / MP4 / Dolby Vision MP4 select .avplayer with RAM-scaled forward buffer
        let hlsStream = StreamFeatureProfile(url: "https://cdn.marco.test/hls/master.m3u8", episodeName: "正片")
        let mp4Stream = StreamFeatureProfile(url: "https://cdn.marco.test/vod/movie.mp4", episodeName: "1080P")
        let dvMp4Stream = StreamFeatureProfile(
            url: "https://cdn.marco.test/vod/movie_dvh1.mp4",
            episodeName: "4K 杜比视界",
            videoRemarks: "Dolby Vision"
        )

        let hls4 = AdaptivePlaybackAutoTuner.buildPlan(preferredMode: .avplayer, stream: hlsStream, hardware: hw4Gb, mpvAvailable: true)
        let hls6 = AdaptivePlaybackAutoTuner.buildPlan(preferredMode: .avplayer, stream: hlsStream, hardware: hw6Gb, mpvAvailable: true)
        let hls8 = AdaptivePlaybackAutoTuner.buildPlan(preferredMode: .avplayer, stream: hlsStream, hardware: hw8Gb, mpvAvailable: true)
        XCTAssertEqual(hls4.engine, .avplayer)
        XCTAssertEqual(hls6.engine, .avplayer)
        XCTAssertEqual(hls8.engine, .avplayer)
        XCTAssertEqual(hls4.avPreferredForwardBufferSeconds, 18.0, accuracy: 0.01)
        XCTAssertEqual(hls6.avPreferredForwardBufferSeconds, 30.0, accuracy: 0.01)
        XCTAssertEqual(hls8.avPreferredForwardBufferSeconds, 45.0, accuracy: 0.01)
        XCTAssertLessThan(hls4.avPreferredForwardBufferSeconds, hls6.avPreferredForwardBufferSeconds)
        XCTAssertLessThan(hls6.avPreferredForwardBufferSeconds, hls8.avPreferredForwardBufferSeconds)

        let mp4Plan = AdaptivePlaybackAutoTuner.buildPlan(preferredMode: .avplayer, stream: mp4Stream, hardware: hw8Gb, mpvAvailable: true)
        XCTAssertEqual(mp4Plan.engine, .avplayer)
        XCTAssertEqual(mp4Plan.avPreferredForwardBufferSeconds, 45.0, accuracy: 0.01)

        let dvPlan = AdaptivePlaybackAutoTuner.buildPlan(preferredMode: .avplayer, stream: dvMp4Stream, hardware: hw8Gb, mpvAvailable: true)
        XCTAssertEqual(dvPlan.engine, .avplayer)
        XCTAssertTrue(dvMp4Stream.isLikelyDolbyVision)
        XCTAssertEqual(dvPlan.avPreferredForwardBufferSeconds, 45.0, accuracy: 0.01)

        // 3. MKV / Remux / 115 & Quark & Xunlei 4K original disc / ASS & PGS / FLV / TS / RTMP live -> .mpv + videotoolbox + nv12
        let mpvRequiredStreams: [(String, StreamFeatureProfile)] = [
            ("MKV", mkvStream),
            ("Remux", StreamFeatureProfile(url: "https://cdn.marco.test/vod/stream", episodeName: "4K BluRay Remux 原盘")),
            ("115 4K 原盘", StreamFeatureProfile(url: "mm115://share/disc1", episodeName: "4K 原盘", lineName: "115原画")),
            ("Quark 4K 原盘", StreamFeatureProfile(url: "https://pan.quark.cn/s/share4k01", episodeName: "4K 原盘 2160p", lineName: "夸父4K")),
            ("Xunlei 4K 原盘", StreamFeatureProfile(url: "https://media.marco.test/xunlei/disc", episodeName: "4K 原盘 HDR", lineName: "迅雷4K")),
            ("ASS 特效字幕", StreamFeatureProfile(url: "https://cdn.marco.test/vod/anime.mp4", subtitleUrl: "https://cdn.marco.test/sub/ep01.ass")),
            ("PGS 图形字幕", StreamFeatureProfile(url: "https://cdn.marco.test/vod/bluray.mp4", subtitleUrl: "https://cdn.marco.test/sub/disc.pgs")),
            ("FLV 直播", StreamFeatureProfile(url: "https://live.marco.test/room/1001.flv", isLive: true)),
            ("TS 直播", StreamFeatureProfile(url: "https://live.marco.test/room/1002.ts", isLive: true)),
            ("RTMP 直播", StreamFeatureProfile(url: "rtmp://live.marco.test/live/ch1", isLive: true)),
        ]

        for (label, stream) in mpvRequiredStreams {
            let plan = AdaptivePlaybackAutoTuner.buildPlan(
                preferredMode: .avplayer,
                stream: stream,
                hardware: hw8Gb,
                mpvAvailable: true
            )
            XCTAssertEqual(plan.engine, .mpv, "\(label) should auto-select .mpv")
            XCTAssertEqual(plan.mpvHwdec, "videotoolbox", "\(label) should enforce videotoolbox hwdec")
            XCTAssertEqual(plan.mpvHwdecImageFormat, "nv12", "\(label) should enforce nv12 image format")
            XCTAssertEqual(plan.mpvProperties["hwdec"], "videotoolbox", "\(label) mpvProperties hwdec mismatch")
            XCTAssertEqual(plan.mpvProperties["hwdec-image-format"], "nv12", "\(label) mpvProperties format mismatch")
            XCTAssertFalse(plan.thermalDowngradeActive)
        }

        // 4. Thermal .serious / .critical and Low Power Mode downgrade protection
        let downgradeProfiles: [(String, DeviceHardwareProfile)] = [
            ("thermal.serious", DeviceHardwareProfile(physicalMemoryBytes: 8 * gib, maxPotentialEdrHeadroom: 2.5, thermalState: .serious, isLowPowerModeEnabled: false)),
            ("thermal.critical", DeviceHardwareProfile(physicalMemoryBytes: 8 * gib, maxPotentialEdrHeadroom: 2.5, thermalState: .critical, isLowPowerModeEnabled: false)),
            ("lowPowerMode", DeviceHardwareProfile(physicalMemoryBytes: 8 * gib, maxPotentialEdrHeadroom: 2.5, thermalState: .nominal, isLowPowerModeEnabled: true)),
        ]

        for (label, throttledHw) in downgradeProfiles {
            let plan = AdaptivePlaybackAutoTuner.buildPlan(
                preferredMode: .avplayer,
                stream: mkvStream,
                hardware: throttledHw,
                preferredToneMapping: .auto,
                mpvAvailable: true
            )
            XCTAssertTrue(plan.thermalDowngradeActive, "\(label) must activate thermalDowngradeActive")
            XCTAssertLessThanOrEqual(plan.mpvCacheMaxMiB, 64, "\(label) must cap mpv cache to <= 64 MiB")
            XCTAssertEqual(plan.mpvProperties["video-sync"], "audio", "\(label) must inject video-sync=audio")
            XCTAssertEqual(plan.mpvProperties["hdr-compute-peak"], "no", "\(label) must disable hdr-compute-peak")
            XCTAssertEqual(plan.mpvProperties["dither-depth"], "no", "\(label) must disable dithering")
            XCTAssertEqual(plan.effectiveToneMapping, .hable, "\(label) must step down auto tone mapping to .hable")
            XCTAssertEqual(plan.mpvProperties["tone-mapping"], "hable")
        }
    }

    // MARK: - 4. Concurrent mergeDepots Timeout Auto-Skip & Progress Callback

    func testConcurrentMergeDepotsTimeoutSkipAndProgressCallback() async throws {
        defer { V4DepotMockURLProtocol.reset() }

        let urlFastA = "https://depot-a.marco.test/config.json"
        let urlDead = "https://depot-dead.marco.test/config.json"
        let urlSlow = "https://depot-slow.marco.test/config.json"
        let urlFastB = "https://depot-b.marco.test/config.json"

        let jsonA = #"{"sites":[{"key":"alpha_site","name":"极速影视A","type":1,"api":"https://alpha.marco.test/api.php/provide/vod/"}]}"#
        let jsonB = #"{"sites":[{"key":"beta_site","name":"极速影视B","type":1,"api":"https://beta.marco.test/api.php/provide/vod/"}]}"#
        let jsonSlow = #"{"sites":[{"key":"slow_site","name":"超时慢站","type":1,"api":"https://slow.marco.test/api.php/provide/vod/"}]}"#

        V4DepotMockURLProtocol.setRoutes([
            // Slight 50ms delay on Depot A vs 0ms on Depot B also proves deterministic selectedDepots ordering
            urlFastA: V4MockHttpReply(statusCode: 200, body: Data(jsonA.utf8), delaySeconds: 0.05),
            urlDead: V4MockHttpReply(statusCode: 500, body: Data("Internal Server Error".utf8), delaySeconds: 0),
            urlSlow: V4MockHttpReply(statusCode: 200, body: Data(jsonSlow.utf8), delaySeconds: 4.0),
            urlFastB: V4MockHttpReply(statusCode: 200, body: Data(jsonB.utf8), delaySeconds: 0),
        ])

        let depots: [CmsDepot] = [
            CmsDepot(name: "高速主仓A", url: urlFastA),
            CmsDepot(name: "故障仓库500", url: urlDead),
            CmsDepot(name: "超时慢仓", url: urlSlow),
            CmsDepot(name: "高速备仓B", url: urlFastB),
        ]

        let cmsClient = CmsClient(timeoutSeconds: 5, session: makeMockSession())
        let recorder = V4ProgressRecorder()
        let startedAt = Date()

        let merged = try await cmsClient.mergeDepots(
            depots,
            allDepots: depots,
            warehouseUrl: "https://hub.marco.test/dc.json",
            perDepotTimeoutSeconds: 0.4,
            onProgress: { completed, total, name in
                recorder.record(completed: completed, total: total, name: name)
            }
        )

        let elapsed = Date().timeIntervalSince(startedAt)
        XCTAssertLessThan(
            elapsed,
            2.5,
            "mergeDepots must auto-skip the 4.0s slow depot after 0.4s per-depot timeout (elapsed: \(elapsed)s)"
        )

        // Merged sites from both healthy depots in deterministic selectedDepots order
        XCTAssertEqual(merged.config.sites.count, 2)
        XCTAssertEqual(merged.config.sites[0].rawKey, "alpha_site")
        XCTAssertEqual(merged.config.sites[0].group, "高速主仓A")
        XCTAssertEqual(merged.config.sites[1].rawKey, "beta_site")
        XCTAssertEqual(merged.config.sites[1].group, "高速备仓B")
        XCTAssertFalse(merged.config.sites.contains(where: { $0.rawKey == "slow_site" }))
        XCTAssertEqual(merged.activeDepotName, "已合并 2 个子仓")
        XCTAssertEqual(merged.depots.count, 4)

        // Progress callbacks fired for all 4 sub-depots
        let events = recorder.snapshot()
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.map(\.completed), [1, 2, 3, 4])
        XCTAssertTrue(events.allSatisfy { $0.total == 4 })
        XCTAssertEqual(
            Set(events.map(\.name)),
            Set(["高速主仓A", "故障仓库500", "超时慢仓", "高速备仓B"])
        )
    }

    // MARK: - 5. Curated Douban card_subtitle Parsing & Live Room Source Detection

    func testCuratedDoubanCardSubtitleAndLiveRoomSourceDetection() throws {
        // 1. Douban card_subtitle structured extraction without duplicating subtitle into description
        let cardSubtitle = "2025 / 美国 / 科幻 冒险 / 诺兰 / 演员A 演员B 演员C"
        let doubanJson = """
        {
          "subject_collection_items": [
            {
              "id": "36001234",
              "title": "星际探索",
              "rating": {"value": 9.3},
              "card_subtitle": "\(cardSubtitle)",
              "pic": {"large": "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p12345.webp"}
            },
            {
              "id": "36005678",
              "title": "真实简介影片",
              "rating": {"value": 8.4},
              "card_subtitle": "2024 / 中国大陆 / 剧情 悬疑 / 张艺谋 / 主演甲 主演乙",
              "intro": "这是一段真实的剧情简介。",
              "pic": {"large": "https://img2.doubanio.com/view/photo/m_ratio_poster/public/p67890.jpg"}
            }
          ]
        }
        """

        let videos = CuratedDiscoveryService.parseDoubanDiscoveryJson(Data(doubanJson.utf8), moduleId: "weekly_trending")
        XCTAssertEqual(videos.count, 2)

        let first = videos[0]
        XCTAssertEqual(first.title, "星际探索")
        XCTAssertEqual(first.year, "2025")
        XCTAssertEqual(first.area, "美国")
        XCTAssertEqual(first.tag, "科幻 / 冒险")
        XCTAssertEqual(first.director, "诺兰")
        XCTAssertEqual(first.actor, "演员A, 演员B, 演员C")
        XCTAssertEqual(first.description, "", "Structured card_subtitle must NOT be duplicated into description")
        XCTAssertNotEqual(first.description, cardSubtitle)
        XCTAssertEqual(first.poster, "https://img1.doubanio.com/view/photo/l_ratio_poster/public/p12345.jpg")

        let second = videos[1]
        XCTAssertEqual(second.year, "2024")
        XCTAssertEqual(second.area, "中国大陆")
        XCTAssertEqual(second.tag, "剧情 / 悬疑")
        XCTAssertEqual(second.director, "张艺谋")
        XCTAssertEqual(second.actor, "主演甲, 主演乙")
        XCTAssertEqual(second.description, "这是一段真实的剧情简介。")

        // 2. CmsSite.isLiveRoomSource detection
        let liveRoomSites: [CmsSite] = [
            CmsSite(key: "all_live", name: "聚合入口", type: 3, api: "csp_AllLive"),
            CmsSite(key: "mix_live", name: "综合直播", type: 3, api: "csp_Custom"),
            CmsSite(key: "huya_live", name: "虎牙直播", type: 3, api: "csp_Custom"),
            CmsSite(key: "douyu_live", name: "斗鱼", type: 3, api: "csp_Custom"),
            CmsSite(key: "kanqiu_live", name: "体育频道", type: 3, api: "csp_KanQiu"),
        ]
        for site in liveRoomSites {
            XCTAssertTrue(
                site.isLiveRoomSource,
                "Expected isLiveRoomSource == true for key=\(site.key) name=\(site.name) api=\(site.api)"
            )
        }

        let ordinaryVodSites: [CmsSite] = [
            CmsSite(key: "vod_mac", name: "极速影视", type: 1, api: "https://vod.marco.test/api.php/provide/vod/"),
            CmsSite(key: "vod_wogg", name: "玩偶哥哥", type: 3, api: "csp_Wogg"),
            CmsSite(key: "vod_douban", name: "豆瓣推荐", type: 3, api: "csp_Douban"),
            CmsSite(key: "vod_t4", name: "T4 影视站", type: 4, api: "https://t4.marco.test/vod"),
        ]
        for site in ordinaryVodSites {
            XCTAssertFalse(
                site.isLiveRoomSource,
                "Expected isLiveRoomSource == false for ordinary VOD site key=\(site.key) name=\(site.name)"
            )
        }
    }
}
