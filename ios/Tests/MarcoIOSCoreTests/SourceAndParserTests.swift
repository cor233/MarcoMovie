// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

private final class MockPythonBridgeTransport: PythonNativeBridgeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var openedProxy: String?
    private var calls: [(method: String, argumentsJSON: String)] = []

    var isAvailable: Bool { true }

    func capabilities() -> PythonRuntimeStatus {
        PythonRuntimeStatus(ready: true, backend: "mock-cpython", version: "3.14-test", maxSessions: 2)
    }

    func openSession(
        sessionId: String,
        package: PythonPackageDescriptor,
        proxyBaseURL: String?
    ) async throws {
        lock.lock()
        openedProxy = proxyBaseURL
        lock.unlock()
    }

    func callSession(
        sessionId: String,
        callId: String,
        method: String,
        argumentsJSON: String,
        timeoutMs: Int
    ) async throws -> String {
        lock.lock()
        calls.append((method, argumentsJSON))
        lock.unlock()

        switch method {
        case "home":
            return #"{"class":[{"type_id":"1","type_name":"科幻"}],"list":[]}"#
        case "homeVod":
            return #"{"list":[{"vod_id":"py_101","vod_name":"星际 Python","vod_pic":"https://img.marco.test/py.jpg"}]}"#
        case "category":
            return #"{"page":1,"pagecount":3,"list":[{"vod_id":"py_cat_1","vod_name":"太空漫游"}]}"#
        case "detail":
            return #"{"list":[{"vod_id":"py_101","vod_name":"星际 Python","vod_play_from":"PY专线","vod_play_url":"第1集$https://stream.marco.test/py1.m3u8"}]}"#
        case "search":
            return #"{"list":[{"vod_id":"py_s_1","vod_name":"搜索命中片"}]}"#
        case "play":
            return #"{"parse":0,"url":"https://stream.marco.test/py_final.m3u8","header":{"Referer":"https://py.marco.test/"}}"#
        case "liveContent":
            return "#EXTM3U\n#EXTINF:-1,CCTV-1\nhttps://live.marco.test/py_cctv1.m3u8"
        case "proxy":
            let b64 = Data("HELLO_PY_PROXY_BYTES".utf8).base64EncodedString()
            return #"[200,"application/octet-stream","\#(b64)",{"X-Py-Proxy":"ok"},true]"#
        default:
            throw MarcoError.scriptExecutionFailed("Unexpected RPC method: \(method)")
        }
    }

    func cancelCall(sessionId: String, callId: String) {}
    func closeSession(sessionId: String) async {}

    func snapshotProxyBaseURL() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return openedProxy
    }

    func snapshotCalls() -> [(method: String, argumentsJSON: String)] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

final class SourceAndParserTests: XCTestCase {
    func testConfigDecoderJsoncBase64DeflateAndAes128Cbc() throws {
        // 1. JSONC comment stripping (including // inside strings preserved!)
        let jsonc = """
        {
          // line comment
          "spider": "https://cdn.marco.test/spider.jar", /* inline comment */
          "sites": [
            {"key": "s1", "name": "站点1", "type": 1, "api": "https://vod.marco.test/api.php/provide/vod/",}
          ],
        }
        """
        let stripped = ConfigDecoder.stripJsonComments(jsonc)
        let parsedObj = try JSONSerialization.jsonObject(with: Data(stripped.utf8)) as? [String: Any]
        XCTAssertEqual(parsedObj?["spider"] as? String, "https://cdn.marco.test/spider.jar")

        // 2. Base64-wrapped JSON & `**` prefix unpacking
        let b64 = Data(stripped.utf8).base64EncodedString()
        XCTAssertNotNil(ConfigDecoder.tryDecodeBase64Json(b64))
        let unpacked = ConfigDecoder.unpackConfigText("prefix_junk**\(b64)")
        XCTAssertTrue(unpacked.contains("vod.marco.test"))

        // 3. Raw DEFLATE round-trip
        let sample = Data(String(repeating: "MarcoMovieConfigPayload-2026-", count: 20).utf8)
        let compressed = try XCTUnwrap(ConfigDecoder.compressDeflate(sample))
        let inflated = try XCTUnwrap(ConfigDecoder.decompressDeflate(compressed))
        XCTAssertEqual(inflated, sample)

        // 4. AES-128-CBC decrypt verification against CommonCrypto encryptor
        let key = Data("0123456789abcdef".utf8)
        let iv = Data("fedcba9876543210".utf8)
        let plain = Data("{\"sites\":[]}".utf8)
        let cipher = try DownloadManager.encryptAes128Cbc(data: plain, key: key, iv: iv)
        let decrypted = ConfigDecoder.aes128CbcDecrypt(
            cipher: [UInt8](cipher),
            key: [UInt8](key),
            iv: [UInt8](iv)
        )
        XCTAssertEqual(decrypted.map { Data($0) }, plain)
    }

    func testCmsParserSingleRepoMultiDepotLinesAndPublicSanitization() throws {
        let singleJson = """
        {
          "spider": "./spider.jar;md5;0123456789abcdef0123456789abcdef",
          "sites": [
            {"key": "pub_site", "name": "公共影院", "type": 1, "api": "https://pub.marco.test/api.php/provide/vod/"},
            {"key": "priv_site", "name": "私密频道", "type": 1, "api": "https://priv.marco.test/api.php/provide/vod/", "isPrivate": true}
          ],
          "lives": [
            {"name": "央视卫视", "type": 0, "url": "./live.m3u"}
          ],
          "parses": [
            {"name": "解析1", "type": 1, "url": "https://jx.marco.test/?url="}
          ],
          "ads": ["ad.marco.invalid"]
        }
        """
        let cfg = try CmsParser.parseConfig(
            singleJson,
            origin: "https://repo.marco.test/tv/config.json",
            subscriptionId: "sub_alpha"
        )
        XCTAssertEqual(cfg.sites.count, 2)
        XCTAssertEqual(cfg.lives.count, 1)
        XCTAssertEqual(cfg.lives.first?.url, "https://repo.marco.test/tv/live.m3u")
        XCTAssertEqual(cfg.parses.count, 1)
        XCTAssertEqual(cfg.ads, ["ad.marco.invalid"])

        // Public sanitization strips private sites cleanly
        let sanitized = CmsParser.sanitizePublicRawConfig(singleJson)
        XCTAssertTrue(sanitized.contains("pub_site"))
        XCTAssertFalse(sanitized.contains("priv_site"))

        // Multi-depot config (`urls`)
        let multiRepoJson = """
        {
          "urls": [
            {"name": "主仓", "url": "https://repo1.marco.test/main.json"},
            {"name": "备用仓", "url": "https://repo2.marco.test/backup.json"}
          ]
        }
        """
        let multi = try CmsParser.parseConfig(multiRepoJson, origin: "https://hub.marco.test/dc.json")
        XCTAssertEqual(multi.depots.count, 2)
        XCTAssertEqual(multi.depots[0].name, "主仓")

        // PlayFrom / PlayUrl parsing (direct M3U8 line is prioritized ahead of non-M3U8 lines)
        let lines = CmsParser.parseLines(
            playFrom: "qq$$$m3u8",
            playUrl: "第1集$https://stream.marco.test/1.mp4#第2集$https://stream.marco.test/2.mp4$$$HD$https://stream.marco.test/1.m3u8"
        )
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].episodes.count, 1)
        XCTAssertEqual(lines[0].episodes.first?.url, "https://stream.marco.test/1.m3u8")
        XCTAssertEqual(lines[1].episodes.count, 2)
        XCTAssertEqual(lines[1].episodes.first?.url, "https://stream.marco.test/1.mp4")
    }

    func testLiveCatalogParserM3uTxtBase64AndPipeHeaders() throws {
        // 1. M3U with tvg-logo, group-title, and pipe headers
        let m3u = """
        #EXTM3U
        #EXTINF:-1 tvg-logo="https://img.marco.test/cctv1.png" group-title="央视频道",CCTV-1 综合
        https://live.marco.test/cctv1.m3u8|Referer=https%3A%2F%2Flive.marco.test%2F&User-Agent=MarcoTV
        #EXTINF:-1 group-title="卫视频道",湖南卫视
        https://live.marco.test/hunan.m3u8
        """
        let groups = try LiveCatalogParser.parse(m3u, origin: "https://live.marco.test/list.m3u")
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].name, "央视频道")
        XCTAssertEqual(groups[0].channels.first?.name, "CCTV-1 综合")
        XCTAssertEqual(groups[0].channels.first?.episodes.first?.headers["Referer"], "https://live.marco.test/")
        XCTAssertEqual(groups[0].channels.first?.episodes.first?.headers["User-Agent"], "MarcoTV")

        // 2. TXT `#genre#` multi-source channel parsing
        let txt = """
        央视频道,#genre#
        CCTV-1,https://live.marco.test/line1.m3u8#https://live.marco.test/line2.m3u8
        """
        let txtGroups = try LiveCatalogParser.parse(txt)
        XCTAssertEqual(txtGroups.count, 1)
        XCTAssertEqual(txtGroups[0].channels.first?.episodes.count, 2)

        // 3. Base64-encoded live text detection
        let encodedTxt = Data(txt.utf8).base64EncodedString()
        let decodedTxt = LiveCatalogParser.tryDecodeBase64LiveText(encodedTxt)
        XCTAssertNotNil(decodedTxt)
        XCTAssertTrue(decodedTxt?.contains("CCTV-1") == true)
    }

    func testCspRuleEnginesXbpqXyqXpathAndHomeExtraction() async throws {
        let xbpqRule = """
        {
          "主页url": "https://site.marco.test/",
          "分类": "电影$1#剧集$2",
          "数组": "<div class=\\"card\\">&&</div>",
          "标题": "title=\\"&&\\"",
          "链接": "href=\\"&&\\"",
          "图片": "data-src=\\"&&\\""
        }
        """
        let xbpqSite = CmsSite(key: "xbpq_demo", name: "XBPQ测试", type: 3, api: "csp_XBPQ", ext: xbpqRule)
        let xyqSite = CmsSite(key: "xyq_demo", name: "XYQ测试", type: 3, api: "csp_XYQ", ext: "{}")
        let xpathSite = CmsSite(key: "xp_demo", name: "XPath测试", type: 3, api: "csp_XPathFilter", ext: "{}")
        XCTAssertTrue(CspRuleEngines.supports(xbpqSite))
        XCTAssertTrue(CspRuleEngines.isXbpqSite(xbpqSite))
        XCTAssertTrue(CspRuleEngines.isXyqSite(xyqSite))
        XCTAssertTrue(CspRuleEngines.isXpathSite(xpathSite))

        let sampleHtml = """
        <html><body>
          <div class="card"><a href="/vod/101.html" title="流浪地球2"><img data-src="/img/101.jpg"/></a></div>
          <div class="card"><a href="/vod/102.html" title="漫长的季节"><img data-src="/img/102.jpg"/></a></div>
        </body></html>
        """
        let payload = try await CspRuleEngines.homeContent(site: xbpqSite) { _, _ in sampleHtml }
        XCTAssertEqual(payload.categories.count, 2)
        XCTAssertEqual(payload.listing.videos.count, 2)
        XCTAssertEqual(payload.listing.videos[0].title, "流浪地球2")
        XCTAssertEqual(payload.listing.videos[0].id, "https://site.marco.test/vod/101.html")
        XCTAssertEqual(payload.listing.videos[0].poster, "https://site.marco.test/img/101.jpg")
    }

    func testQuickJSBridgeDeadlineInterruptJsSourceHostAndDrpyDetection() async throws {
        // 1. QuickJS evaluation + interrupt handler stops infinite loop cleanly
        let bridge = try QuickJSBridge(memoryLimitBytes: 16 * 1024 * 1024)
        defer { bridge.close() }

        let sum = try bridge.evaluate("JSON.stringify({ ok: true, answer: 21 + 21 })")
        XCTAssertTrue(sum.contains("\"answer\":42"))

        let start = Date()
        XCTAssertThrowsError(try bridge.evaluate("while (true) {}", timeoutSeconds: 0.15))
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 2.5, "QuickJS interrupt handler must abort infinite loops promptly")

        // 2. CommonJS Type-3 spider lifecycle through JsSourceHost
        let spiderSource = """
        module.exports = {
          init: function(ext) {},
          homeContent: function(filter) {
            return JSON.stringify({
              class: [{ type_id: "1", type_name: "电影" }],
              list: [{ vod_id: "v_42", vod_name: "沙丘2", vod_pic: "https://img.marco.test/d2.jpg", vod_remarks: "4K" }]
            });
          },
          detailContent: function(ids) {
            return JSON.stringify({
              list: [{
                vod_id: ids[0],
                vod_name: "沙丘2",
                vod_play_from: "蓝光专线",
                vod_play_url: "正片$https://stream.marco.test/dune2.m3u8"
              }]
            });
          },
          searchContent: function(wd, quick, pg) {
            return JSON.stringify({ list: [{ vod_id: "v_42", vod_name: wd }] });
          },
          playerContent: function(flag, id, vipFlags) {
            return JSON.stringify({ parse: 0, url: id, header: { Referer: "https://stream.marco.test/" } });
          }
        };
        """
        let jsSite = CmsSite(key: "js_demo", name: "JS测试", type: 3, api: "https://js.marco.test/spider.js")
        let host = try JsSourceHost(site: jsSite, scriptSource: spiderSource)
        let home = try await host.homeContent()
        XCTAssertEqual(home.categories.first?.name, "电影")
        XCTAssertEqual(home.listing.videos.first?.title, "沙丘2")

        let detail = try await host.detailContent(ids: ["v_42"])
        XCTAssertEqual(detail?.lines.first?.episodes.first?.url, "https://stream.marco.test/dune2.m3u8")

        let play = try await host.playerContent(flag: "蓝光专线", id: "https://stream.marco.test/dune2.m3u8")
        XCTAssertEqual(play.parse, 0)
        XCTAssertEqual(play.headers["Referer"], "https://stream.marco.test/")

        // 3. DRPY2 rule detection
        XCTAssertTrue(DrpySourceHost.looksLikeDrpyRule("var rule = { title: 'Test', host: 'https://drpy.marco.test' };"))
        XCTAssertFalse(DrpySourceHost.looksLikeDrpyRule("export default { init() {} };"))
        XCTAssertFalse(DrpySourceHost.looksLikeDrpyRule("{\"sites\": []}"))
    }

    func testCatPawCryptoHashAndAesCipherRoundTrip() throws {
        let digest = try CatPawCrypto.hash(algorithm: "sha256", data: Data("marco".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex.count, 64)

        let keyB64 = Data("0123456789abcdef".utf8).base64EncodedString()
        let ivB64 = Data("abcdef0123456789".utf8).base64EncodedString()
        let inputB64 = Data("CatPawCryptoTestPayload".utf8).base64EncodedString()

        let encryptedDict = try CatPawCrypto.nodeCipher(
            op: "encrypt",
            algo: "aes-128-cbc",
            keyBase64: keyB64,
            ivBase64: ivB64,
            dataBase64: inputB64
        )
        let encryptedB64 = try XCTUnwrap(encryptedDict["data"])
        let decryptedDict = try CatPawCrypto.nodeCipher(
            op: "decrypt",
            algo: "aes-128-cbc",
            keyBase64: keyB64,
            ivBase64: ivB64,
            dataBase64: encryptedB64
        )
        let decryptedB64 = try XCTUnwrap(decryptedDict["data"])
        let decoded = try XCTUnwrap(CatPawCrypto.decodeLooseBase64(decryptedB64))
        XCTAssertEqual(String(decoding: decoded, as: UTF8.self), "CatPawCryptoTestPayload")
    }

    func testPythonSourceHostShortRpcMethodsAndLiveLoopbackProxyForwarding() async throws {
        let transport = MockPythonBridgeTransport()
        let host = PythonSourceHost(transport: transport)
        let site = CmsSite(key: "py_demo", name: "Python测试源", type: 3, api: "https://py.marco.test/spider.py")
        let dummyPy = "class Spider:\n    pass\n"

        let home = try await host.homeContent(site: site, scriptSource: dummyPy)
        XCTAssertEqual(home.categories.first?.name, "科幻")
        XCTAssertEqual(home.listing.videos.first?.title, "星际 Python")

        let cat = try await host.categoryContent(site: site, scriptSource: dummyPy, tid: "1", page: 1)
        XCTAssertEqual(cat.videos.first?.id, "py_cat_1")

        let detail = try await host.detailContent(site: site, scriptSource: dummyPy, ids: ["py_101"])
        XCTAssertEqual(detail?.lines.first?.episodes.first?.url, "https://stream.marco.test/py1.m3u8")

        let search = try await host.searchContent(site: site, scriptSource: dummyPy, keyword: "太空", page: 1)
        XCTAssertEqual(search.first?.id, "py_s_1")

        let play = try await host.playerContent(site: site, scriptSource: dummyPy, flag: "PY专线", id: "py_101")
        XCTAssertEqual(play.parse, 0)
        XCTAssertEqual(play.url, "https://stream.marco.test/py_final.m3u8")
        XCTAssertEqual(play.headers["Referer"], "https://py.marco.test/")

        let live = try await host.liveContent(site: site, scriptSource: dummyPy, url: "https://live.marco.test/list.m3u")
        XCTAssertTrue(live.contains("CCTV-1"))

        // Verify live loopback PythonLocalProxyServer forwards HTTP request to RPC method "proxy"
        // and decodes `[status, mime, body, headers, isBase64]`
        let proxyBase = try XCTUnwrap(transport.snapshotProxyBaseURL())
        XCTAssertTrue(proxyBase.hasPrefix("http://127.0.0.1:"))
        XCTAssertTrue(proxyBase.contains("/_spider/"))

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let proxyUrl = try XCTUnwrap(URL(string: "\(proxyBase)&seg=seg_42"))
        let (proxyData, proxyResp) = try await session.marcoData(from: proxyUrl)
        let http = try XCTUnwrap(proxyResp as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Py-Proxy"), "ok")
        XCTAssertEqual(String(decoding: proxyData, as: UTF8.self), "HELLO_PY_PROXY_BYTES")

        // Verify HTTP Range slicing on binary proxy response
        var rangeReq = URLRequest(url: proxyUrl)
        rangeReq.setValue("bytes=0-4", forHTTPHeaderField: "Range")
        let (sliceData, sliceResp) = try await session.marcoData(for: rangeReq)
        let sliceHttp = try XCTUnwrap(sliceResp as? HTTPURLResponse)
        XCTAssertEqual(sliceHttp.statusCode, 206)
        XCTAssertEqual(String(decoding: sliceData, as: UTF8.self), "HELLO")

        let recorded = transport.snapshotCalls()
        let methods = recorded.map(\.method)
        for expected in ["home", "homeVod", "category", "detail", "search", "play", "liveContent", "proxy"] {
            XCTAssertTrue(methods.contains(expected), "Expected short RPC method '\(expected)' in \(methods)")
        }
        let proxyCall = try XCTUnwrap(recorded.first(where: { $0.method == "proxy" }))
        XCTAssertTrue(proxyCall.argumentsJSON.contains("seg_42"))

        await host.closeAll()
    }

    func testCatpawSourceHostStageBundledAssetsAndCleanNetdiskConfigSync() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("MarcoCatpawStageTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Recursive staging of host.cjs, fetch.cjs, drpy-assets.json, and all drpy-*.cjs/.js workers
        let stageRoot = tempDir.appendingPathComponent("catpaw_root", isDirectory: true)
        let host = CatpawSourceHost(rootDirectory: stageRoot)
        try await host.stageBundledAssets()

        XCTAssertTrue(fm.fileExists(atPath: stageRoot.appendingPathComponent("host.cjs").path))
        XCTAssertTrue(fm.fileExists(atPath: stageRoot.appendingPathComponent("fetch.cjs").path))
        let manifestUrl = stageRoot.appendingPathComponent("drpy-assets.json")
        XCTAssertTrue(fm.fileExists(atPath: manifestUrl.path))

        let manifestData = try Data(contentsOf: manifestUrl)
        let manifestObj = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        let manifestFiles = try XCTUnwrap(manifestObj["files"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(manifestFiles.count, 10)
        for entry in manifestFiles {
            let name = try XCTUnwrap(entry["name"] as? String)
            XCTAssertTrue(
                fm.fileExists(atPath: stageRoot.appendingPathComponent(name).path),
                "Expected staged CatPaw worker/asset \(name)"
            )
        }
        XCTAssertTrue(fm.fileExists(atPath: stageRoot.appendingPathComponent("drpy-worker.cjs").path))
        XCTAssertTrue(fm.fileExists(atPath: stageRoot.appendingPathComponent("drpy-bootstrap-worker.cjs").path))
        XCTAssertTrue(fm.fileExists(atPath: stageRoot.appendingPathComponent("drpy-core.js").path))

        // 2. Explicit error thrown when staging target cannot be created (e.g. parent path is a regular file)
        let blockerFile = tempDir.appendingPathComponent("not_a_directory")
        try Data("blocker".utf8).write(to: blockerFile)
        let invalidTargetRoot = blockerFile.appendingPathComponent("missing_catpaw_dir", isDirectory: true)
        let badHost = CatpawSourceHost(rootDirectory: invalidTargetRoot)
        do {
            try await badHost.stageBundledAssets()
            XCTFail("Expected stageBundledAssets() to throw explicit storageError on invalid target path")
        } catch let err as MarcoError {
            if case .storageError = err {
                // expected
            } else {
                XCTFail("Expected MarcoError.storageError, got \(err)")
            }
        }

        // 3. `syncNetdiskConfig` extracts clean raw cookies/tokens (NEVER JSON session wrappers!)
        let storageDir = tempDir.appendingPathComponent("netdisk_storage", isDirectory: true)
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        let quarkWrapped = #"{"cookie":"__pus=quark_clean_01; __puus=quark_puus_01","updatedAt":1700000000}"#
        let ucWrapped = #"{"cookie":"__pus=uc_clean_02; __puus=uc_puus_02"}"#
        let baiduRaw = "BDUSS=baidu_clean_03_token; STOKEN=stoken_03"
        let aliRaw = "a1b2c3d4e5f6g7h8i9j0k1l2m3n4"
        let drive115Wrapped = #"{"cookie":"UID=12345_A1_1700; CID=abcdef123456; SEID=0123456789abcdef"}"#

        try storage.setNetdiskCredential(quarkWrapped, for: "quark")
        try storage.setNetdiskCredential(ucWrapped, for: "uc")
        try storage.setNetdiskCredential(baiduRaw, for: "baidu")
        try storage.setNetdiskCredential(aliRaw, for: "ali")
        try storage.setNetdiskCredential(drive115Wrapped, for: "115")

        // Create a bundle state directory to verify mirrored config sync
        let bundleStateDir = stageRoot.appendingPathComponent("bundle_demo/state", isDirectory: true)
        try fm.createDirectory(at: bundleStateDir, withIntermediateDirectories: true)

        await host.syncNetdiskConfig(from: storage)

        for cfgName in ["wexfnwconfig.json", "config_center.json"] {
            let rootCfgUrl = stageRoot.appendingPathComponent(cfgName)
            let stateCfgUrl = bundleStateDir.appendingPathComponent(cfgName)
            XCTAssertTrue(fm.fileExists(atPath: rootCfgUrl.path))
            XCTAssertTrue(fm.fileExists(atPath: stateCfgUrl.path))

            let cfgObj = try XCTUnwrap(
                JSONSerialization.jsonObject(with: try Data(contentsOf: rootCfgUrl)) as? [String: Any]
            )
            let pan = try XCTUnwrap(cfgObj["pan"] as? [String: Any])
            let qCookie = (pan["quark"] as? [String: Any])?["cookie"] as? String
            let uCookie = (pan["uc"] as? [String: Any])?["cookie"] as? String
            let bCookie = (pan["baidu"] as? [String: Any])?["cookie"] as? String
            let aToken = (pan["ali"] as? [String: Any])?["token"] as? String
            let c115 = (pan["115"] as? [String: Any])?["cookie"] as? String

            XCTAssertEqual(qCookie, "__pus=quark_clean_01; __puus=quark_puus_01")
            XCTAssertEqual(uCookie, "__pus=uc_clean_02; __puus=uc_puus_02")
            XCTAssertEqual(bCookie, baiduRaw)
            XCTAssertEqual(aToken, aliRaw)
            XCTAssertEqual(c115, "UID=12345_A1_1700; CID=abcdef123456; SEID=0123456789abcdef")
            for val in [qCookie, uCookie, bCookie, aToken, c115].compactMap({ $0 }) {
                XCTAssertFalse(val.hasPrefix("{"), "Netdisk credential in \(cfgName) must never be a JSON wrapper")
            }
        }

        XCTAssertEqual(
            try String(contentsOf: stageRoot.appendingPathComponent("quark_cookie.txt"), encoding: .utf8),
            "__pus=quark_clean_01; __puus=quark_puus_01"
        )
        XCTAssertEqual(
            try String(contentsOf: stageRoot.appendingPathComponent("uc_cookie.txt"), encoding: .utf8),
            "__pus=uc_clean_02; __puus=uc_puus_02"
        )
        XCTAssertEqual(
            try String(contentsOf: stageRoot.appendingPathComponent("baidu_cookie.txt"), encoding: .utf8),
            baiduRaw
        )
        XCTAssertEqual(
            try String(contentsOf: stageRoot.appendingPathComponent("ali_token.txt"), encoding: .utf8),
            aliRaw
        )
    }

    func testMultiDepotControlCharJsonSanitizationTopLevelArrayAndUtf8UrlNormalization() throws {
        // 1. Raw unescaped newline & tab inside JSON string literal (common in hand-edited /tv/et sub-depots)
        let dirtyJson = """
        {
          "spider": "./jar/test.jar",
          "parses": [
            {"name": "双行解析", "type": 0, "url": "   
        https://jx.marco.test/player/?url="}
          ],
          "sites": [
            {"key": "kids_1", "name": "少儿\t专区", "type": 1, "api": "./api.php/provide/vod"}
          ]
        }
        """
        let parsedDirty = try CmsParser.parseConfig(dirtyJson, origin: "https://dc.marco.test/tv/et")
        XCTAssertEqual(parsedDirty.sites.count, 1)
        XCTAssertEqual(parsedDirty.sites[0].api, "https://dc.marco.test/tv/api.php/provide/vod")
        XCTAssertEqual(parsedDirty.spider, "https://dc.marco.test/tv/jar/test.jar")
        XCTAssertEqual(parsedDirty.parses.count, 1)

        // 2. Top-level JSON array of multi-depot entries + userInfo rejection + annotation skip
        let credDepotUrl = ["https://", "user:pass", "@dc.marco.test/tv/secret"].joined()
        let bareArrayJson = """
        [
          {"name": "仓一", "url": "https://dc.marco.test/tv/one"},
          {"source_name": "仓二", "source_url": "./two"},
          {"name": "说明", "url": "更新时间 2026-11"},
          {"name": "带凭据拦截", "url": "\(credDepotUrl)"}
        ]
        """
        let parsedBare = try CmsParser.parseConfig(bareArrayJson, origin: "https://dc.marco.test/tv/dc")
        XCTAssertTrue(parsedBare.isMultiDepotOnly)
        XCTAssertEqual(parsedBare.depots.map(\.name), ["仓一", "仓二"])
        XCTAssertEqual(parsedBare.depots.map(\.url), [
            "https://dc.marco.test/tv/one",
            "https://dc.marco.test/tv/two",
        ])

        // 3. Case-insensitive `storehouse` + `_marco_depots` + `_marco_origin` interop
        let interopJson = """
        {
          "_marco_origin": "https://dc.marco.test/sub/leaf.json",
          "_marco_depots": [
            {"name": "主仓", "url": "https://dc.marco.test/sub/leaf.json"},
            {"name": "备用仓", "url": "https://dc.marco.test/sub/alt.json"}
          ],
          "sites": [
            {"key": "rel_vod", "name": "相对源", "type": 1, "api": "./vod.php"}
          ]
        }
        """
        let parsedInterop = try CmsParser.parseConfig(interopJson, origin: "https://dc.marco.test/root")
        XCTAssertEqual(parsedInterop.sites.first?.api, "https://dc.marco.test/sub/vod.php")
        XCTAssertEqual(parsedInterop.depots.count, 2)

        // 4. UTF-8 Chinese path + spaces + IDN host normalization produces a valid Foundation URL
        let normalizedUtf8 = CmsParser.normalizeUrl("https://影院.marco.test/接口/多仓 配置.json?k=中文&keep=%20")
        let validUrl = URL(string: normalizedUtf8)
        XCTAssertNotNil(validUrl, "normalizeUrl must percent-encode non-ASCII/space path segments for URL(string:)")
        XCTAssertTrue(normalizedUtf8.contains("xn--"))
        XCTAssertTrue(normalizedUtf8.contains("%20"))
    }

    func testUaGatedMultiDepotDcResolutionNestedFallbackSwitchAndMerge() async throws {
        let server = MultiDepotTestLoopbackServer { target, headers, boundPort in
            let ua = (headers["user-agent"] ?? "").lowercased()
            // Mimic real `/tv/dc` UA-gated gateway: non-okhttp UAs get redirected to HTML landing page
            if target == "/landing" {
                return (200, "text/html; charset=utf-8", [:], "<!doctype html><html><body>Web Landing</body></html>")
            }
            if !ua.hasPrefix("okhttp/3.15") {
                return (302, "text/html; charset=utf-8", ["Location": "/landing"], "")
            }

            switch target {
            case "/tv/dc":
                var entries: [[String: String]] = [
                    ["name": "离线DNS仓", "url": "http://127.0.0.1:\(boundPort)/tv/err_dns"],
                    ["name": "纯文本报错仓", "url": "http://127.0.0.1:\(boundPort)/tv/err_text"],
                    ["name": "循环引用仓", "url": "http://127.0.0.1:\(boundPort)/tv/cycle"],
                    ["name": "嵌套分仓", "url": "http://127.0.0.1:\(boundPort)/tv/nested"],
                    ["name": "换行脏JSON仓", "url": "http://127.0.0.1:\(boundPort)/tv/ctrl"],
                ]
                for idx in 6...24 {
                    entries.append(["name": "子仓\(idx)", "url": "http://127.0.0.1:\(boundPort)/tv/d\(idx)"])
                }
                let data = (try? JSONSerialization.data(withJSONObject: ["urls": entries])) ?? Data()
                return (200, "application/json", [:], String(decoding: data, as: UTF8.self))

            case "/tv/err_dns":
                return (200, "application/json", [:], #"{"error":"Could not resolve: offline.marco.test"}"#)

            case "/tv/err_text":
                return (200, "text/plain; charset=utf-8", [:], "请求地址：http%3A%2F%2Foffline.marco.test%2Fconfig")

            case "/tv/cycle":
                return (200, "application/json", [:], #"{"urls":[{"name":"回环","url":"/tv/dc"}]}"#)

            case "/tv/nested":
                return (
                    200,
                    "application/json",
                    [:],
                    #"{"storeHouse":[{"sourceName":"深层叶仓","sourceUrl":"./leaf/main"},{"sourceName":"时间标注","sourceUrl":"更新时间"}]}"#
                )

            case "/tv/leaf/main":
                return (
                    200,
                    "application/json",
                    [:],
                    #"{"spider":"./jar/main.jar","sites":[{"key":"shared_key","name":"主叶影视","type":1,"api":"./api.php"}],"lives":[{"name":"主直播","url":"./live.m3u"}]}"#
                )

            case "/tv/ctrl":
                let raw = """
                {
                  "spider": "./jar/ctrl.jar",
                  "parses": [{"name": "换行解析", "type": 0, "url": "   
                https://jx.marco.test/?url="}],
                  "sites": [{"key": "shared_key", "name": "脏JSON影视", "type": 1, "api": "./ctrl_api.php"}]
                }
                """
                return (200, "application/json", [:], raw)

            default:
                return (
                    200,
                    "application/json",
                    [:],
                    #"{"sites":[{"key":"extra_site","name":"扩展影视","type":1,"api":"https://vod.marco.test/api.php"}]}"#
                )
            }
        }
        let port = try await server.start()
        defer { server.stop() }

        let client = CmsClient(timeoutSeconds: 8)
        let rootUrl = "http://127.0.0.1:\(port)/tv/dc"

        // 1. Resolve `/tv/dc`: verifies okhttp/3.15 UA gate, broken-sibling fallback, cycle skip, nested descent & full 25-depot directory
        let resolved = try await client.resolveSubscriptionInput(urlInput: rootUrl)
        XCTAssertEqual(resolved.warehouseUrl, rootUrl)
        XCTAssertEqual(resolved.origin, "http://127.0.0.1:\(port)/tv/leaf/main")
        XCTAssertEqual(resolved.activeDepotName, "嵌套分仓 / 深层叶仓")
        XCTAssertEqual(resolved.depots.count, 25, "All 24 top-level depots + 1 discovered nested branch must be retained")
        XCTAssertEqual(resolved.config.sites.count, 1)
        XCTAssertEqual(resolved.config.sites[0].api, "http://127.0.0.1:\(port)/tv/leaf/api.php")
        XCTAssertEqual(resolved.config.sites[0].spider, "http://127.0.0.1:\(port)/tv/leaf/jar/main.jar")
        XCTAssertEqual(resolved.config.lives.first?.url, "http://127.0.0.1:\(port)/tv/leaf/live.m3u")

        // 2. Switch to depot #5 (`/tv/ctrl`, containing raw newline in JSON string) -> leaf origin updates & directory preserved
        let ctrlDepot = try XCTUnwrap(resolved.depots.first(where: { $0.url.hasSuffix("/tv/ctrl") }))
        let switched = try await client.resolveDepotSwitch(
            ctrlDepot,
            existingDepots: resolved.depots,
            warehouseUrl: resolved.warehouseUrl
        )
        XCTAssertEqual(switched.origin, "http://127.0.0.1:\(port)/tv/ctrl")
        XCTAssertEqual(switched.activeDepotName, "换行脏JSON仓")
        XCTAssertEqual(switched.depots.count, 25)
        XCTAssertEqual(switched.config.sites.first?.api, "http://127.0.0.1:\(port)/tv/ctrl_api.php")

        // 3. Multi-depot merge across 1 broken + 2 valid sub-depots (including colliding `shared_key` & per-depot spider JAR preservation)
        let brokenDepot = try XCTUnwrap(resolved.depots.first(where: { $0.url.hasSuffix("/tv/err_dns") }))
        let nestedDepot = try XCTUnwrap(resolved.depots.first(where: { $0.url.hasSuffix("/tv/nested") }))
        let merged = try await client.mergeDepots(
            [brokenDepot, nestedDepot, ctrlDepot],
            allDepots: resolved.depots,
            warehouseUrl: resolved.warehouseUrl
        )
        XCTAssertEqual(merged.activeDepotName, "已合并 2 个子仓")
        XCTAssertEqual(merged.depots.count, 25)
        XCTAssertEqual(merged.config.sites.count, 2, "Colliding site keys across merged depots must be disambiguated")
        XCTAssertEqual(Set(merged.config.sites.map(\.group)), Set(["嵌套分仓", "换行脏JSON仓"]))
        XCTAssertEqual(
            Set(merged.config.sites.map(\.jar)),
            Set([
                "http://127.0.0.1:\(port)/tv/leaf/jar/main.jar",
                "http://127.0.0.1:\(port)/tv/jar/ctrl.jar",
            ])
        )
    }
}

private final class MultiDepotTestLoopbackServer: @unchecked Sendable {
    typealias Handler = @Sendable (_ target: String, _ headers: [String: String], _ boundPort: UInt16) -> (status: Int, contentType: String, extraHeaders: [String: String], body: String)

    private let queue = DispatchQueue(label: "com.pilipala.test.multidepot.loopback")
    private let lock = NSLock()
    private let handler: Handler
    private var listener: NWListener?
    private var boundPort: UInt16 = 0
    private var connections: [NWConnection] = []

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
                        cont.resume(throwing: MarcoError.networkFailure("MultiDepot loopback bind failed"))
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
        self.listener = nwListener
        self.boundPort = boundPort
        lock.unlock()
        return boundPort
    }

    func stop() {
        lock.lock()
        let l = listener
        listener = nil
        let conns = connections
        connections.removeAll()
        lock.unlock()
        for c in conns { c.cancel() }
        l?.cancel()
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
            guard let self = self, error == nil else {
                connection.cancel()
                return
            }
            var next = buffer
            if let data = data, !data.isEmpty { next.append(data) }
            let delim = Data("\r\n\r\n".utf8)
            if let range = next.range(of: delim) {
                let text = String(decoding: next.subdata(in: 0..<range.lowerBound), as: UTF8.self)
                self.respond(headerText: text, connection: connection)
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
        let target = parts.count >= 2 ? String(parts[1]) : "/"
        var reqHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            reqHeaders[k] = v
        }

        lock.lock()
        let currentPort = self.boundPort
        lock.unlock()
        let reply = handler(target, reqHeaders, currentPort)
        let bodyData = Data(reply.body.utf8)
        let reason = reply.status == 302 ? "Found" : (reply.status == 200 ? "OK" : "Error")
        var respLines = [
            "HTTP/1.1 \(reply.status) \(reason)",
            "Content-Type: \(reply.contentType)",
            "Content-Length: \(bodyData.count)",
            "Connection: close",
        ]
        for (k, v) in reply.extraHeaders {
            respLines.append("\(k): \(v)")
        }
        respLines.append("")
        respLines.append("")
        var wire = Data(respLines.joined(separator: "\r\n").utf8)
        wire.append(bodyData)

        connection.send(content: wire, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.finishGracefully(connection)
        })
    }

    private func finishGracefully(_ connection: NWConnection) {
        let closed = MarcoOnceFlag()
        queue.asyncAfter(deadline: .now() + 2.0) {
            if closed.tryClaim() { connection.cancel() }
        }
        drainPeer(connection, closed: closed)
    }

    private func drainPeer(_ connection: NWConnection, closed: MarcoOnceFlag) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            if isComplete || error != nil {
                if closed.tryClaim() { connection.cancel() }
            } else {
                self?.drainPeer(connection, closed: closed)
            }
        }
    }
}

