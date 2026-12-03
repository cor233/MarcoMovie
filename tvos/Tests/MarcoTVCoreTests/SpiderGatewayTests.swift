// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoTVCore

final class SpiderGatewayTests: XCTestCase {
    func testPairedGatewayThroughCatalogSearchDetailAndPlayback() async throws {
        let keychain = InMemoryKeychainStore()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = TvStorageManager(cachesDirectory: directory, keychain: keychain)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [GatewayFixtureTransport.self]
        let session = URLSession(configuration: cfg)
        let gateway = SpiderGatewayClient(keychain: keychain, session: session)
        let client = CmsClient(session: session, spiderGateway: gateway)

        let raw = #"{"spider":"./owned.jar","sites":[{"key":"native","name":"样片","type":3,"api":"csp_Owned","ext":{"rule":"./rules.json"}}]}"#
        try storage.upsertSubscription(name: "Owned", url: "https://subscription.invalid/config.json", rawContent: raw)
        XCTAssertTrue(storage.mergedConfig().publicAvailableSites.isEmpty)
        let endpoint = "http://gateway.invalid:9981"
        let paired = try await gateway.pair(address: endpoint, token: "aaaa bbbb cccc dddd")
        XCTAssertEqual(paired.deviceName, "Owned Android")
        do {
            _ = try await gateway.pair(address: endpoint, token: "wrong")
            XCTFail("Incorrect token accepted")
        } catch { }
        XCTAssertEqual(gateway.pairing?.endpoint.absoluteString, endpoint)
        XCTAssertFalse(try storage.exportBackupJson().contains("aaaabbbbccccdddd"))

        let site = try XCTUnwrap(storage.mergedConfig().publicAvailableSites.first)
        XCTAssertTrue(site.usesAndroidGateway)
        let home = try await client.fetchHome(site: site)
        XCTAssertEqual(home.categories.first?.id, "2")
        XCTAssertEqual(home.listing.videos.first?.id, "v1")
        let category = try await client.fetchCategory(site: site, categoryId: "2", page: 3)
        XCTAssertEqual(category.videos.first?.id, "v1")
        let batches = await client.searchAllSites(sites: [site], keyword: "样片")
        let summary = try XCTUnwrap(batches.first?.videos.first)
        let detail = try await client.fetchDetail(site: site, video: summary)
        let line = try XCTUnwrap(detail.lines.first)
        XCTAssertEqual(line.name, "youku")
        XCTAssertEqual(line.episodes.count, 5)
        let playback = try await client.resolvePlayback(site: site, lineName: line.name, episode: line.episodes[4])
        XCTAssertEqual(playback.playableUrl.absoluteString, "https://media.invalid/owned.mp4")
        XCTAssertEqual(playback.headers, ["Referer": "https://media.invalid/"])
        let token = "aaaabbbbccccdddd"
        let relay = try XCTUnwrap(URL(string: endpoint + "/marco-gateway/v1/proxy?token=" + token))
        XCTAssertNoThrow(try gateway.validateMedia(relay, headers: [:], requiresParser: false))
        XCTAssertThrowsError(try gateway.validateMedia(relay, headers: [:], requiresParser: true))
        XCTAssertThrowsError(try gateway.validateMedia(URL(string: "https://media.invalid/v?token=" + token)!, headers: [:], requiresParser: false))
        XCTAssertThrowsError(try gateway.validateMedia(playback.playableUrl, headers: ["Authorization": "Bearer " + token], requiresParser: false))

        try gateway.disconnect()
        XCTAssertNil(gateway.pairing)
        XCTAssertTrue(storage.mergedConfig().publicAvailableSites.isEmpty)
        do {
            _ = try await client.resolvePlayback(site: site, lineName: line.name, episode: line.episodes[4])
            XCTFail("Stale detail reused an unpaired gateway")
        } catch { }
        _ = try await gateway.pair(address: endpoint, token: token)
        try storage.resetAllData()
        XCTAssertNil(gateway.pairing)
    }

    func testInstalledCatPawDeclarationsUseThePairedAndroidSite() async throws {
        let configText = #"{"sites":[{"key":"installed","name":"Installed","type":4,"api":"catpaw://owned/api/fixture"}]}"#
        let parsed = try CmsParser.parseConfig(configText, origin: "https://subscription.invalid/source.json")
        var site = try XCTUnwrap(parsed.sites.first)
        XCTAssertEqual(site.api, "catpaw://owned/api/fixture")
        XCTAssertFalse(site.supported)
        site.gatewayPaired = true
        XCTAssertTrue(site.usesAndroidGateway)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [GatewayFixtureTransport.self]
        let client = SpiderGatewayClient(keychain: InMemoryKeychainStore(), session: URLSession(configuration: cfg))
        _ = try await client.pair(address: "http://gateway.invalid:9981", token: "aaaabbbbccccdddd")
        let cms = CmsClient(spiderGateway: client)
        let videos = try await cms.searchSite(site: site, keyword: "样片")
        XCTAssertEqual(videos.first?.id, "matched")
        site.api = "catpaw://missing/api/fixture"
        do {
            _ = try await cms.searchSite(site: site, keyword: "样片")
            XCTFail("An uninstalled CatPaw package returned results")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("安装并启用"))
        }
        XCTAssertThrowsError(try CmsParser.parseConfig("exports.start=()=>{catServerFactory();catDartServerPort()}")) { error in
            XCTAssertTrue(error.localizedDescription.contains("Android"))
        }
    }

    func testGatewayRequestsDeclineRedirects() async throws {
        let origin = LoopbackLargeNonRangeUpstreamServer(virtualSize: 16)
        let destination = LoopbackLargeNonRangeUpstreamServer(virtualSize: 16)
        defer { origin.stop(); destination.stop() }
        let destinationPort = try await destination.start()
        let port = try await origin.start()
        origin.setRedirectLocation("http://127.0.0.1:\(destinationPort)/target", matchingPath: "/health")
        let client = SpiderGatewayClient(keychain: InMemoryKeychainStore())
        do {
            _ = try await client.pair(address: "http://127.0.0.1:\(port)", token: "fixture-token")
            XCTFail("Gateway accepted a redirect")
        } catch {}
        XCTAssertEqual(origin.snapshotStats().recordedAuthorizations, ["Bearer fixture-token"])
        XCTAssertEqual(destination.snapshotStats().requestCount, 0)
        XCTAssertNil(client.pairing)
    }
}

private final class GatewayFixtureTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        func reply(_ status: Int, _ body: [String: Any]) {
            let data = try! JSONSerialization.data(withJSONObject: body)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        XCTAssertEqual(url.host, "gateway.invalid")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Marco-Gateway-Protocol"), SpiderGatewayClient.protocolID)
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer aaaabbbbccccdddd" else {
            reply(401, ["ok": false])
            return
        }
        if url.path == "/marco-gateway/v1/health" {
            XCTAssertEqual(request.httpMethod, "GET")
            reply(200, ["ok": true, "protocol": SpiderGatewayClient.protocolID, "engine": "android-csp",
                        "deviceName": "Owned Android", "supportsNativeSo": true])
            return
        }
        XCTAssertEqual(url.path, "/marco-gateway/v1/invoke")
        XCTAssertEqual(request.httpMethod, "POST")
        var bytes = request.httpBody ?? Data()
        if bytes.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var chunk = [UInt8](repeating: 0, count: 2048)
            while true {
                let n = stream.read(&chunk, maxLength: chunk.count)
                if n <= 0 { break }
                bytes.append(contentsOf: chunk.prefix(n))
            }
        }
        let payload = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
        XCTAssertEqual(payload?["protocol"] as? String, SpiderGatewayClient.protocolID)
        let site = payload?["site"] as? [String: Any]
        if site?["api"] as? String == "catpaw://owned/api/fixture" {
            reply(200, ["ok": true, "data": ["list": [["vod_id": "matched", "vod_name": "样片"]]]])
            return
        }
        if site?["api"] as? String == "catpaw://missing/api/fixture" {
            reply(502, ["ok": false, "error": "unsupported site"])
            return
        }
        XCTAssertEqual(site?["api"] as? String, "csp_Owned")
        XCTAssertEqual(site?["key"] as? String, "native")
        XCTAssertEqual(site?["spider"] as? String, "https://subscription.invalid/owned.jar")
        XCTAssertEqual((site?["ext"] as? [String: String])?["rule"], "https://subscription.invalid/rules.json")
        let params = payload?["params"] as? [String: Any]
        let list = ["list": [["vod_id": "v1", "vod_name": "样片"]]]
        switch payload?["action"] as? String {
        case "home":
            reply(200, ["ok": true, "data": ["class": [["type_id": "2", "type_name": "剧集"]]]])
        case "homeVod":
            reply(200, ["ok": true, "data": list])
        case "category":
            XCTAssertEqual(params?["tid"] as? String, "2")
            XCTAssertEqual(params?["pg"] as? Int, 3)
            reply(200, ["ok": true, "data": list])
        case "search":
            XCTAssertEqual(params?["wd"] as? String, "样片")
            reply(200, ["ok": true, "data": list])
        case "detail":
            XCTAssertEqual(params?["id"] as? String, "v1")
            let episodes = (1...5).map { "第\($0)集$opaque-\($0)" }.joined(separator: "#")
            let detail = [["vod_id": "v1", "vod_name": "样片", "vod_play_from": "youku", "vod_play_url": episodes]]
            reply(200, ["ok": true, "data": ["list": detail]])
        case "play":
            XCTAssertEqual(params?["flag"] as? String, "youku")
            XCTAssertEqual(params?["id"] as? String, "opaque-5")
            reply(200, ["ok": true, "data": ["url": "https://media.invalid/owned.mp4",
                                              "header": #"{"Referer":"https://media.invalid/"}"#]])
        default:
            XCTFail("Unexpected gateway action")
            reply(400, ["ok": false])
        }
    }
}
