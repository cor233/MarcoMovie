// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Parity, 5-Drive Anonymous Share Expansion, WoGG Remote Ext,
// CatVod ESM QuickJS, CspBridge, Aggregation, Badges, Scraper & Live Organizer XCTests

import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

// MARK: - Loopback HTTP Test Server (GET + POST Body Support)

private struct ParityHttpReply: Sendable {
    let statusLine: String
    let headers: [String: String]
    let body: Data

    init(
        statusLine: String = "200 OK",
        headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"],
        body: Data = Data()
    ) {
        self.statusLine = statusLine
        self.headers = headers
        self.body = body
    }

    static func json(_ obj: Any, statusLine: String = "200 OK", extraHeaders: [String: String] = [:]) -> ParityHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        var hdrs = ["Content-Type": "application/json; charset=utf-8"]
        for (k, v) in extraHeaders { hdrs[k] = v }
        return ParityHttpReply(statusLine: statusLine, headers: hdrs, body: data)
    }

    static func html(_ text: String, statusLine: String = "200 OK", extraHeaders: [String: String] = [:]) -> ParityHttpReply {
        var hdrs = ["Content-Type": "text/html; charset=utf-8"]
        for (k, v) in extraHeaders { hdrs[k] = v }
        return ParityHttpReply(statusLine: statusLine, headers: hdrs, body: Data(text.utf8))
    }
}

private final class ParityLoopbackServer: @unchecked Sendable {
    typealias Handler = @Sendable (_ method: String, _ target: String, _ headers: [String: String], _ body: Data) -> ParityHttpReply

    private let queue = DispatchQueue(label: "com.pilipala.test.parity.loopback")
    private let lock = NSLock()
    private let handler: Handler
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var requestLog: [(method: String, target: String)] = []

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
                        cont.resume(throwing: MarcoError.networkFailure("Loopback bind failed"))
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
        for conn in activeConns { conn.cancel() }
        activeListener?.cancel()
    }

    func snapshotRequests() -> [(method: String, target: String)] {
        lock.lock()
        defer { lock.unlock() }
        return requestLog
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: queue)
        receiveLoop(connection: connection, buffer: Data())
    }

    private func receiveLoop(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var acc = buffer
            if let data = data, !data.isEmpty {
                acc.append(data)
            }

            let sep = Data("\r\n\r\n".utf8)
            if let range = acc.range(of: sep) {
                let headerData = acc.subdata(in: 0..<range.lowerBound)
                let bodySoFar = acc.subdata(in: range.upperBound..<acc.count)
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let lines = headerText.components(separatedBy: "\r\n")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        headers[k] = v
                    }
                }
                let expectedLen = Int(headers["content-length"] ?? "0") ?? 0
                if bodySoFar.count >= expectedLen || isComplete {
                    let bodyData = expectedLen > 0
                        ? bodySoFar.prefix(expectedLen)
                        : bodySoFar
                    let parts = (lines.first ?? "").split(separator: " ")
                    let method = parts.count > 0 ? String(parts[0]) : "GET"
                    let target = parts.count > 1 ? String(parts[1]) : "/"
                    self.lock.lock()
                    self.requestLog.append((method, target))
                    self.lock.unlock()

                    let reply = self.handler(method, target, headers, Data(bodyData))
                    var responseHead = "HTTP/1.1 \(reply.statusLine)\r\n"
                    var outHeaders = reply.headers
                    outHeaders["Content-Length"] = "\(reply.body.count)"
                    outHeaders["Connection"] = "close"
                    for (k, v) in outHeaders {
                        responseHead += "\(k): \(v)\r\n"
                    }
                    responseHead += "\r\n"
                    var wire = Data(responseHead.utf8)
                    wire.append(reply.body)
                    connection.send(content: wire, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }
            }

            if isComplete {
                connection.cancel()
                return
            }
            self.receiveLoop(connection: connection, buffer: acc)
        }
    }
}

// MARK: - Core Parity & Share Expansion Suite

final class ParityAndShareExpansionTests: XCTestCase {

    // MARK: - 1. WoGG / PanHub Remote `.json` / `token|domain` Ext Config & Multi-Domain Fallback

    func testWoggNetdiskAcceptsRemoteJsonExtConfigAndMultiDomainFallback() async throws {
        var portBox: UInt16 = 0
        let server = ParityLoopbackServer { _, target, _, _ in
            let base = "http://127.0.0.1:\(portBox)"
            if target.hasPrefix("/lib/tokenm.json") {
                return .json([
                    "token": "demo-token",
                    "domainconfig": [
                        "\(base)/broken-mirror",
                        "\(base)/good-mirror",
                    ],
                ])
            }
            if target.hasPrefix("/broken-mirror") {
                return ParityHttpReply(statusLine: "503 Service Unavailable", body: Data("down".utf8))
            }
            if target.contains("/voddetail/4201.html") {
                let html = """
                <html><body>
                  <h1>星际探索 4K</h1>
                  <div class="module-row-one">
                    <div class="module-row-title"><h4>夸克 4K DV 原盘</h4></div>
                    <a data-clipboard-text="https://pan.quark.cn/s/abc123456789 提取码：9988">复制链接</a>
                  </div>
                  <div class="module-row-one">
                    <div class="module-row-title"><h4>阿里 4K 臻彩</h4></div>
                    <a data-clipboard-text="https://www.alipan.com/s/aliShare9988">复制链接</a>
                  </div>
                </body></html>
                """
                return .html(html)
            }
            let listingHtml = """
            <html><body>
              <div class="module-card-item">
                <a href="/good-mirror/voddetail/4201.html" title="星际探索 4K">
                  <div class="module-item-note">4K HDR · 更新至第03集</div>
                  <img data-original="https://img1.doubanio.com/view/photo/s_ratio_poster/public/p2900000001.jpg" />
                  <div class="module-card-item-title">星际探索 4K</div>
                </a>
              </div>
            </body></html>
            """
            return .html(listingHtml)
        }

        portBox = try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(portBox)"

        // Previously rejected by the broken `.json/.txt/.conf` blacklist!
        let jsonExtSite = CmsSite(
            key: "csp_Wanou",
            rawKey: "csp_Wanou",
            name: "玩偶远程配置源",
            type: 3,
            api: "csp_Wanou",
            ext: "\(base)/lib/tokenm.json"
        )
        XCTAssertTrue(WoggNetdiskSource.supports(jsonExtSite), "WoggNetdiskSource MUST accept remote .json ext config")
        XCTAssertTrue(jsonExtSite.isWoggNetdiskSource)

        let pipeExtSite = CmsSite(
            key: "csp_Zhizhen",
            rawKey: "csp_Zhizhen",
            name: "至臻管道配置源",
            type: 3,
            api: "csp_Zhizhen",
            ext: "myToken123|\(base)/good-mirror"
        )
        XCTAssertTrue(WoggNetdiskSource.supports(pipeExtSite), "WoggNetdiskSource MUST accept token|domain pipe ext")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: cfg)
        let adapter = WoggNetdiskSource(session: session)

        let home = try await adapter.homeContent(site: jsonExtSite)
        XCTAssertFalse(home.listing.videos.isEmpty, "Home listing must succeed via fallback domain")
        XCTAssertEqual(home.listing.videos.first?.title, "星际探索 4K")

        let detail = try await adapter.detailContent(
            site: jsonExtSite,
            video: CmsVideo(id: "/good-mirror/voddetail/4201.html", title: "星际探索 4K")
        )
        XCTAssertGreaterThanOrEqual(detail.lines.count, 2, "Detail must extract grouped Quark & Ali share lines")
        let allShareUrls = detail.lines.flatMap { $0.episodes.map(\.url) }
        XCTAssertTrue(allShareUrls.contains { $0.contains("pan.quark.cn/s/abc123456789") })
        XCTAssertTrue(allShareUrls.contains { $0.contains("alipan.com/s/aliShare9988") })
    }

    // MARK: - 2. All 5 Drives Anonymous Share Listing & CmsClient Unified Expansion

    func testAllFiveDrivesAnonymousShareExpansionAndNaturalSorting() async throws {
        let server = ParityLoopbackServer { _, target, _, body in
            let bodyJson = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]

            // 1. Quark & UC sharepage/token (distinguished by pwd_id)
            if target.hasPrefix("/1/clouddrive/share/sharepage/token") {
                let pwdId = (bodyJson?["pwd_id"] as? String) ?? ""
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["stoken": "stoken_\(pwdId)"],
                ])
            }

            // 2. Quark & UC sharepage/detail (root -> subfolder -> unsorted episodes + ad + subtitle)
            if target.hasPrefix("/1/clouddrive/share/sharepage/detail") {
                let isSubdir = target.contains("pdir_fid=dir_season1")
                if !isSubdir {
                    return .json([
                        "status": 200,
                        "code": 0,
                        "metadata": ["_total": 2],
                        "data": [
                            "share": ["title": "星际迷航 4K 合集", "status": 1],
                            "list": [
                                ["fid": "dir_season1", "file_name": "Season 1 4K HDR", "dir": true, "file_type": 0, "size": 0, "share_fid_token": "tok_dir"],
                                ["fid": "ad_promo_1", "file_name": "关注公众号免费领资源.mp4", "dir": false, "file_type": 1, "size": 120_000, "share_fid_token": "tok_ad"],
                            ],
                        ],
                    ])
                }
                return .json([
                    "status": 200,
                    "code": 0,
                    "metadata": ["_total": 4],
                    "data": [
                        "list": [
                            ["fid": "ep3", "file_name": "Star.Trek.S01E03.2160p.HDR10+.mkv", "dir": false, "file_type": 1, "size": 4_200_000_000, "share_fid_token": "tok_ep3"],
                            ["fid": "ep1", "file_name": "Star.Trek.S01E01.2160p.DV.Atmos.mkv", "dir": false, "file_type": 1, "size": 4_500_000_000, "share_fid_token": "tok_ep1"],
                            ["fid": "ep2", "file_name": "Star.Trek.S01E02.2160p.HDR.mkv", "dir": false, "file_type": 1, "size": 4_100_000_000, "share_fid_token": "tok_ep2"],
                            ["fid": "sub1", "file_name": "Star.Trek.S01E01.2160p.DV.Atmos.srt", "dir": false, "file_type": 1, "size": 42_000, "share_fid_token": "tok_sub1"],
                        ],
                    ],
                ])
            }

            // 3. AliyunDrive anonymous share token + recursive /adrive/v3/file/list
            if target.hasPrefix("/v2/share_link/get_share_token") {
                return .json(["share_token": "ali_anonymous_token_xyz"])
            }
            if target.hasPrefix("/adrive/v3/file/list") {
                let parentId = (bodyJson?["parent_file_id"] as? String) ?? "root"
                if parentId == "root" {
                    return .json([
                        "items": [
                            ["file_id": "ali_folder_1", "name": "正片 4K", "type": "folder"],
                        ],
                        "next_marker": "",
                    ])
                }
                return .json([
                    "items": [
                        ["file_id": "ali_f2", "name": "第02集 4K.mkv", "type": "file", "size": 3_200_000_000],
                        ["file_id": "ali_f1", "name": "第01集 4K DV.mkv", "type": "file", "size": 3_400_000_000],
                    ],
                    "next_marker": "",
                ])
            }

            // 4. Baidu anonymous /s/, /share/verify, /share/list (root + subdir)
            if target.hasPrefix("/s/") {
                return .html("<html><body>ok</body></html>", extraHeaders: ["Set-Cookie": "BAIDUID=test123:FG=1; path=/"])
            }
            if target.hasPrefix("/share/verify") {
                return .json(["errno": 0, "randsk": "bd_randsk_xyz"])
            }
            if target.hasPrefix("/share/list") {
                if target.contains("root=1") {
                    return .json([
                        "errno": 0,
                        "uk": "10086",
                        "share_id": "998877",
                        "list": [
                            ["fs_id": 1001, "server_filename": "全集正片", "path": "/全集正片", "isdir": 1, "size": 0],
                        ],
                    ])
                }
                return .json([
                    "errno": 0,
                    "uk": "10086",
                    "share_id": "998877",
                    "list": [
                        ["fs_id": 2002, "server_filename": "EP02.mp4", "path": "/全集正片/EP02.mp4", "isdir": 0, "size": 1_800_000_000],
                        ["fs_id": 2001, "server_filename": "EP01.mp4", "path": "/全集正片/EP01.mp4", "isdir": 0, "size": 1_900_000_000],
                    ],
                ])
            }

            // 5. 115 anonymous /share/snap (root + subdir)
            if target.hasPrefix("/share/snap") {
                if target.contains("cid=0") {
                    return .json([
                        "state": true,
                        "data": [
                            "shareinfo": ["share_title": "115 蓝光原盘"],
                            "list": [
                                ["fid": "", "cid": "cid_folder_9", "pc": "", "n": "4K 蓝光正片", "s": 0],
                            ],
                        ],
                    ])
                }
                return .json([
                    "state": true,
                    "data": [
                        "list": [
                            ["fid": "f115_2", "cid": "cid_folder_9", "pc": "pc_ep2", "n": "第02集.REMUX.mkv", "s": 9_500_000_000, "sha": "SHA2"],
                            ["fid": "f115_1", "cid": "cid_folder_9", "pc": "pc_ep1", "n": "第01集.REMUX.mkv", "s": 9_800_000_000, "sha": "SHA1"],
                        ],
                    ],
                ])
            }

            // 6. Standard MacCMS detail endpoint returning mmshare:// Quark + Ali lines
            if target.hasPrefix("/api.php/provide/vod") {
                return .json([
                    "list": [[
                        "vod_id": "777",
                        "vod_name": "星际迷航",
                        "vod_play_from": "阿里云盘$$$夸克网盘",
                        "vod_play_url": "正片$mmshare://https://www.alipan.com/s/aliShare001$$$合集$mmshare://https://pan.quark.cn/s/qkShare001?pwd=1234",
                    ]],
                ])
            }

            return ParityHttpReply(statusLine: "404 Not Found", body: Data("not found".utf8))
        }

        let port = try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: cfg)
        let resilient = ResilientHttpClient(session: session)
        let quarkClient = QuarkDriveClient(httpClient: resilient, apiBaseUrl: base)
        let aliClient = AliShareClient(httpClient: resilient, apiBaseUrl: base, authBaseUrl: base, pdsBaseUrl: base)
        let shareClient = CloudShareClient(
            httpClient: resilient,
            quarkClient: quarkClient,
            aliClient: aliClient,
            ucApiBaseUrl: base,
            baiduBaseUrl: base,
            baiduMbdBaseUrl: base,
            drive115ApiBaseUrl: base
        )

        // Drive 1: Quark anonymous listing + ad filtering + natural sort + subtitle attachment
        let qkResult = try await shareClient.listShare(rawUrl: "https://pan.quark.cn/s/qkShare001?pwd=1234")
        let qkEps = shareClient.toEpisodes(qkResult)
        XCTAssertEqual(qkEps.count, 3, "Quark should expand 3 real episodes and drop promo ad file")
        XCTAssertTrue(qkEps[0].originalFileName.contains("S01E01"), "Episodes must be sorted naturally (E01 first)")
        XCTAssertTrue(qkEps[1].originalFileName.contains("S01E02"))
        XCTAssertTrue(qkEps[2].originalFileName.contains("S01E03"))
        XCTAssertFalse(qkEps[0].subtitleUrls.isEmpty, "Sibling .srt subtitle must attach to S01E01")
        XCTAssertTrue(qkEps[0].url.hasPrefix("mmwogg://quark"), "Quark episode URI must use mmwogg://quark")

        // Drive 2: AliyunDrive anonymous listing
        let aliResult = try await shareClient.listShare(rawUrl: "https://www.alipan.com/s/aliShare001")
        let aliEps = shareClient.toEpisodes(aliResult)
        XCTAssertEqual(aliEps.count, 2)
        XCTAssertTrue(aliEps[0].originalFileName.contains("第01集"))
        XCTAssertTrue(aliEps[1].originalFileName.contains("第02集"))
        XCTAssertTrue(aliEps[0].url.hasPrefix("mmcloud://ali"))

        // Drive 3: UC anonymous listing
        let ucResult = try await shareClient.listShare(rawUrl: "https://drive.uc.cn/s/ucShare001?pwd=abcd")
        let ucEps = shareClient.toEpisodes(ucResult)
        XCTAssertEqual(ucEps.count, 3)
        XCTAssertTrue(ucEps[0].originalFileName.contains("S01E01"))
        XCTAssertTrue(ucEps[0].url.hasPrefix("mmcloud://uc"))

        // Drive 4: Baidu anonymous listing (with passcode verify + root/subdir walk)
        let bdResult = try await shareClient.listShare(rawUrl: "https://pan.baidu.com/s/1bdShare001?pwd=wxyz")
        let bdEps = shareClient.toEpisodes(bdResult)
        XCTAssertEqual(bdEps.count, 2)
        XCTAssertTrue(bdEps[0].originalFileName.contains("EP01"))
        XCTAssertTrue(bdEps[1].originalFileName.contains("EP02"))
        XCTAssertTrue(bdEps[0].url.hasPrefix("mmcloud://baidu"))

        // Drive 5: 115 anonymous listing
        var comps115 = URLComponents()
        comps115.scheme = "https"
        comps115.host = "115.com"
        comps115.path = "/s/sw115share01"
        comps115.queryItems = [URLQueryItem(name: "password", value: "ab12")]
        let url115 = try XCTUnwrap(comps115.string)
        let d115Result = try await shareClient.listShare(rawUrl: url115)
        let d115Eps = shareClient.toEpisodes(d115Result)
        XCTAssertEqual(d115Eps.count, 2)
        XCTAssertTrue(d115Eps[0].originalFileName.contains("第01集"))
        XCTAssertTrue(d115Eps[1].originalFileName.contains("第02集"))
        XCTAssertTrue(d115Eps[0].url.hasPrefix("mmcloud://115"))

        // Unified CmsClient.fetchDetail automatic expansion + netdiskDriveOrder sorting (Quark before Ali)
        let cmsClient = CmsClient(timeoutSeconds: 6, session: session, cloudShareClient: shareClient)
        let macSite = CmsSite(
            key: "mac_netdisk_test",
            rawKey: "mac_netdisk_test",
            name: "测试网盘片源",
            type: 1,
            api: "\(base)/api.php/provide/vod"
        )
        let detailed = try await cmsClient.fetchDetail(
            site: macSite,
            video: CmsVideo(id: "777", title: "星际迷航"),
            storage: nil,
            forceRefresh: true
        )
        XCTAssertEqual(detailed.lines.count, 2, "CmsClient.fetchDetail must expand both mmshare:// lines")
        XCTAssertEqual(detailed.lines[0].netdiskDriveKey, "quark", "Default driveOrder must rank Quark before Ali")
        XCTAssertEqual(detailed.lines[0].episodes.count, 3)
        XCTAssertEqual(detailed.lines[1].netdiskDriveKey, "ali")
        XCTAssertEqual(detailed.lines[1].episodes.count, 2)
    }

    // MARK: - 3. CatVod ESM Spider (`import { Crypto, load, _ } from 'assets://js/lib/cat.js'`)

    func testJsSourceHostExecutesRealCatVodEsmSpiderWithMultiLineDetail() async throws {
        let spiderCode = """
        import { Crypto, load, _ } from 'assets://js/lib/cat.js';

        let cfgExt = '';

        async function init(cfg) {
            cfgExt = typeof cfg === 'string' ? cfg : (cfg && cfg.ext ? String(cfg.ext) : '');
        }

        async function home(filter) {
            const $ = load('<div class="item"><h3>CatVod ESM 演示片</h3></div>');
            const title = $('.item h3').text().trim();
            return JSON.stringify({
                class: [{ type_id: '1', type_name: '电影' }, { type_id: '2', type_name: '剧集' }],
                list: [{ vod_id: 'esm-101', vod_name: title, vod_remarks: '4K HDR' }]
            });
        }

        async function category(tid, pg, filter, extend) {
            return JSON.stringify({
                page: Number(pg) || 1,
                pagecount: 2,
                list: [{ vod_id: 'esm-cat-' + tid, vod_name: '分类影片 ' + tid, vod_remarks: '1080P' }]
            });
        }

        async function detail(id) {
            const hash = Crypto.MD5(String(id) + ':' + cfgExt).toString().slice(0, 8);
            const sorted = _.sortBy(['ep2', 'ep1']);
            return JSON.stringify({
                list: [{
                    vod_id: String(id),
                    vod_name: 'CatVod ESM 演示片',
                    vod_remarks: 'MD5-' + hash,
                    vod_play_from: '4K 蓝光$$$1080P 极速',
                    vod_play_url: '第01集$' + sorted[0] + '#第02集$' + sorted[1] + '$$$第01集$fast1'
                }]
            });
        }

        async function search(wd, quick, pg) {
            return JSON.stringify({
                list: [{ vod_id: 'esm-search-1', vod_name: '搜索命中: ' + wd, vod_remarks: 'HD' }]
            });
        }

        async function play(flag, id, flags) {
            return JSON.stringify({
                parse: 0,
                url: 'https://media.example/stream/' + id + '.m3u8',
                header: { 'Referer': 'https://media.example/' }
            });
        }

        export function __jsEvalReturn() {
            return { init, home, category, detail, search, play };
        }
        """

        let syntax = JsSourceSyntax.inspect(spiderCode)
        XCTAssertTrue(syntax.isModule)
        XCTAssertTrue(syntax.hasCatSpider)
        XCTAssertTrue(syntax.references.contains("assets://js/lib/cat.js"))

        let site = CmsSite(
            key: "esm_catvod_test",
            rawKey: "esm_catvod_test",
            name: "CatVod ESM 测试源",
            type: 3,
            api: "https://spider.example/catvod_test.js",
            ext: "secret-ext"
        )
        let host = try JsSourceHost(site: site, scriptSource: spiderCode)
        defer { host.close() }

        let home = try await host.homeContent(filter: true)
        XCTAssertEqual(home.categories.count, 2)
        XCTAssertEqual(home.listing.videos.first?.title, "CatVod ESM 演示片")

        let cat = try await host.categoryContent(tid: "2", page: 1)
        XCTAssertEqual(cat.videos.first?.id, "esm-cat-2")

        let fetchedDetail = try await host.detailContent(ids: ["esm-101"])
        let detail = try XCTUnwrap(fetchedDetail)
        XCTAssertEqual(detail.lines.count, 2, "CatVod ESM spider must emit both play lines")
        XCTAssertEqual(detail.lines[0].name, "4K 蓝光")
        XCTAssertEqual(detail.lines[0].episodes.count, 2)
        XCTAssertEqual(detail.lines[1].name, "1080P 极速")
        XCTAssertEqual(detail.lines[1].episodes.count, 1)
        XCTAssertTrue(detail.remarks.hasPrefix("MD5-"), "Crypto.MD5 from cat.js must run cleanly")

        let hits = try await host.searchContent(keyword: "星际")
        XCTAssertEqual(hits.first?.title, "搜索命中: 星际")

        let play = try await host.playerContent(flag: "4K 蓝光", id: "ep1")
        XCTAssertEqual(play.url, "https://media.example/stream/ep1.m3u8")
        XCTAssertEqual(play.headers["Referer"], "https://media.example/")
    }

    // MARK: - 4. CspBridge Classifiers, Default Site Selection, CspRuleEngines & CmsParser

    func testCspBridgeSiteSelectionAndCmsParserMultiDepotRelativePaths() async throws {
        let noticeSite = CmsSite(key: "notice", rawKey: "notice", name: "防失联公告", type: 3, api: "csp_Notice")
        let doubanSite = CmsSite(key: "douban", rawKey: "douban", name: "豆瓣热播", type: 3, api: "csp_Douban")
        let doubanSearchSite = CmsSite(key: "db_search", rawKey: "db_search", name: "群┃豆瓣搜索", type: 3, api: "csp_DoubanSearch")
        let pushSite = CmsSite(key: "push_agent", rawKey: "push_agent", name: "推送", type: 3, api: "csp_Push")
        let vodSite = CmsSite(key: "main_vod", rawKey: "main_vod", name: "高清电影库", type: 1, api: "https://vod.example/api.php/provide/vod")

        XCTAssertTrue(CspBridge.isBannerNoticeSite(noticeSite))
        XCTAssertTrue(CspBridge.isDoubanSite(doubanSite))
        XCTAssertTrue(CspBridge.isDoubanSearchUtilitySite(doubanSearchSite))
        XCTAssertTrue(CspBridge.isPickerHiddenUtilitySite(pushSite))
        XCTAssertTrue(CspBridge.isPrimaryPlayableVodSite(vodSite))

        let chosen = CspBridge.selectDefaultSite(from: [noticeSite, pushSite, doubanSearchSite, doubanSite, vodSite])
        XCTAssertEqual(chosen?.key, "main_vod", "Default site selection must skip notice/push/douban utility entries")

        // Relative path resolution & GitHub blob -> raw + pipe-delimited ext
        let subConfig = """
        {
          "spider": "./spider/custom.jar;md5;1234",
          "sites": [
            {
              "key": "wanou",
              "name": "玩偶",
              "type": 3,
              "api": "csp_Wanou",
              "ext": "token123|./lib/tokenm.json"
            }
          ]
        }
        """
        let origin = "https://github.com/example-org/repo/blob/main/sub/config.json"
        let parsed = try CmsParser.parseConfig(subConfig, origin: origin)
        XCTAssertEqual(parsed.sites.count, 1)
        XCTAssertTrue(parsed.sites[0].ext.contains("https://raw.githubusercontent.com/example-org/repo/main/sub/lib/tokenm.json"))
        XCTAssertTrue(parsed.sites[0].spider.contains("https://raw.githubusercontent.com/example-org/repo/main/sub/spider/custom.jar"))

        // Mismatched vod_play_from / vod_play_url tolerance
        let mismatchedVod = """
        {"list":[{"vod_id":"99","vod_name":"测试剧","vod_play_from":"主线","vod_play_url":"第1集$https://cdn.example/1.m3u8$$$第1集$https://cdn.example/2.m3u8"}]}
        """
        let listing = try CmsParser.parseListing(mismatchedVod)
        XCTAssertEqual(listing.videos.first?.lines.count, 2, "Mismatched $$$ groups must preserve all playable lines")

        // XBPQ multi-line title extraction test
        let xbpqRule = """
        {
          "主页url": "https://xbpq.example",
          "分类": "电影$1#剧集$2",
          "线路数组": "class=\\"tab\\">&&</span>",
          "线路标题": ">&&<",
          "播放数组": "<ul class=\\"eps\\">&&</ul>",
          "播放列表": "<a&&</a>",
          "播放标题": ">&&<",
          "播放链接": "href=\\"&&\\""
        }
        """
        let xbpqSite = CmsSite(key: "xbpq_test", rawKey: "xbpq_test", name: "XBPQ源", type: 3, api: "csp_XBPQ", ext: xbpqRule)
        let detailHtml = """
        <html><body>
          <span class="tab"><span>极速一号线</span></span>
          <span class="tab"><span>蓝光二号线</span></span>
          <ul class="eps"><a href="https://cdn.example/a1.m3u8">第01集</a><a href="https://cdn.example/a2.m3u8">第02集</a></ul>
          <ul class="eps"><a href="https://cdn.example/b1.m3u8">第01集</a></ul>
        </body></html>
        """
        let xbpqVideo = try await CspRuleEngines.detailContent(
            site: xbpqSite,
            video: CmsVideo(id: "https://xbpq.example/v/1", title: "测试电影"),
            fetchText: { _, _ in detailHtml }
        )
        XCTAssertEqual(xbpqVideo.lines.count, 2)
        XCTAssertEqual(xbpqVideo.lines[0].episodes.count, 2)
        XCTAssertEqual(xbpqVideo.lines[1].episodes.count, 1)
    }

    // MARK: - 5. Aggregation, MediaBadges, SeriesScraper & LiveChannelOrganizer

    func testAggregationMediaBadgesSeriesScraperAndLiveOrganizer() {
        // 5A. WorkAggregationService multi-site dedup & source ranking
        let siteA = CmsSite(key: "site_a", rawKey: "site_a", name: "极速源", type: 1, api: "https://a.example/api")
        let siteB = CmsSite(key: "site_b", rawKey: "site_b", name: "4K 网盘源", type: 3, api: "csp_Wanou")
        let vA = CmsVideo(id: "a1", title: "沙丘2", remarks: "1080P", year: "2024", area: "美国")
        let vB = CmsVideo(id: "b1", title: "沙丘2", remarks: "4K DV 杜比全景声", year: "2024", area: "美国", doubanScore: 8.3, rtScore: 92)

        let groups = WorkAggregationService.aggregateSearchResults(
            [(site: siteA, video: vA), (site: siteB, video: vB)],
            query: "沙丘2",
            loggedInDrives: ["quark"],
            preferredDriveOrder: ["quark", "ali"]
        )
        XCTAssertEqual(groups.count, 1, "Same work across 2 sites must collapse into 1 AggregatedWorkGroup")
        XCTAssertEqual(groups[0].sourceCount, 2)
        XCTAssertEqual(groups[0].sources.count, 2)
        XCTAssertEqual(groups[0].doubanScore, 8.3)
        XCTAssertEqual(groups[0].rtScore, 92)

        // 5B. MediaBadges rich extraction (4K, DV, HDR10+, ATMOS, IMAX, 60fps + Douban & RT)
        let richVideo = CmsVideo(
            id: "v_rich",
            title: "星际穿越 IMAX",
            remarks: "4K DV HDR10+ ATMOS 60fps 豆瓣9.4",
            doubanScore: 9.4,
            rtScore: 96
        )
        let badges = MediaBadges.videoBadges(for: richVideo, maxBadges: 8)
        let labels = Set(badges.map { $0.label.uppercased() })
        XCTAssertTrue(labels.contains("4K") || labels.contains("4K HDR") || labels.contains("4K DV") || badges.contains(where: { $0.id.contains("4k") || $0.id.contains("dv") }))
        XCTAssertEqual(MediaBadges.extractDoubanScore(from: "豆瓣 9.4分"), 9.4)
        XCTAssertEqual(MediaBadges.extractRtScore(from: "烂番茄 96%"), 96)

        // 5C. SeriesScraperService cross-line episode matching
        let line1 = CmsLine(name: "夸克 4K", episodes: [
            CmsEpisode(name: "Show.S01E01.2160p.mkv", url: "mmwogg://quark?fid=1"),
            CmsEpisode(name: "Show.S01E05.2160p.mkv", url: "mmwogg://quark?fid=5"),
        ])
        let line2 = CmsLine(name: "高速直连", episodes: [
            CmsEpisode(name: "第01集", url: "https://cdn.example/1.m3u8"),
            CmsEpisode(name: "第05集", url: "https://cdn.example/5.m3u8"),
        ])
        let scraped1 = SeriesScraperService.scrapeLineEpisodes(episodes: line1.episodes, seriesTitle: "Show")
        XCTAssertEqual(scraped1.regularCount, 2)
        let match = SeriesScraperService.matchEpisodeAcrossLines(
            fromLine: line1,
            fromEpisodeIndex: 1,
            targetLine: line2,
            seriesTitle: "Show"
        )
        XCTAssertTrue(match.isMatched)
        XCTAssertEqual(match.episodeIndex, 1, "S01E05 on line1 must deterministically match 第05集 on line2")

        // 5D. LiveChannelOrganizer canonical grouping, dedup & station emblem
        let hunanChannel = LiveChannel(name: "湖南卫视 HD", group: "未分组", urls: ["https://live.example/hunan.m3u8"], logo: "")
        let rawGroups = [
            LiveGroup(name: "未分组", channels: [
                LiveChannel(name: "CCTV-1 综合", group: "未分组", urls: ["https://live.example/cctv1_a.m3u8"], logo: "https://logo.example/cctv1.png"),
                LiveChannel(name: "CCTV1高清", group: "未分组", urls: ["https://live.example/cctv1_b.m3u8"], logo: ""),
                hunanChannel,
                LiveChannel(name: "CCTV-4K 超高清", group: "未分组", urls: ["https://live.example/4k.m3u8"], logo: ""),
            ]),
        ]
        let organized: [LiveGroup] = LiveChannelOrganizer.organize(rawGroups)
        let groupNames = Set(organized.map(\.name))
        XCTAssertTrue(groupNames.contains("央视"), "CCTV-1 must route into canonical 央视 group")
        XCTAssertTrue(groupNames.contains("卫视"), "湖南卫视 must route into canonical 卫视 group")
        XCTAssertTrue(groupNames.contains("4K 超清"), "CCTV-4K must route into 4K 超清 group")
        let cctv1 = organized.flatMap(\.channels).first { $0.name.uppercased().contains("CCTV") && $0.name.contains("1") }
        XCTAssertEqual(cctv1?.urls.count, 2, "Duplicate CCTV-1 alias must merge into backup URLs")
        XCTAssertEqual(cctv1?.logo, "https://logo.example/cctv1.png", "tvg-logo must propagate across merged aliases")

        let emblem = LiveChannelOrganizer.resolveStationEmblem(for: hunanChannel)
        XCTAssertFalse(emblem.mainText.isEmpty)
    }
}
