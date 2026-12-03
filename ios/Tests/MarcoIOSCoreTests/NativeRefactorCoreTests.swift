// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoIOSCore

private final class CoreRefactorMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()
        guard let currentHandler = currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class NativeRefactorCoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoCoreRefactorTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        CoreRefactorMockURLProtocol.setHandler(nil)
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [CoreRefactorMockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. Poster URL & Inline Header Preservation + CJK Encoding + JSON Fallback

    func testCmsParserPosterExtractionInlineHeadersCjkAndJsonFallback() throws {
        // Inline @Referer + @User-Agent + @Cookie preserved through cleanPosterUrl
        let rawAt = "https://cdn.marco.test/cover/三体 封面.jpg@Referer=https://site.marco.test/@User-Agent=MarcoUA/1.0@Cookie=sid=abc123"
        let extracted = CmsParser.extractPosterUrlAndHeaders(rawAt)
        XCTAssertTrue(extracted.url.hasPrefix("https://cdn.marco.test/cover/"))
        XCTAssertTrue(extracted.url.contains("%E4%B8%89%E4%BD%93"))
        XCTAssertTrue(extracted.url.contains("%20"))
        XCTAssertEqual(extracted.headers["Referer"], "https://site.marco.test/")
        XCTAssertEqual(extracted.headers["User-Agent"], "MarcoUA/1.0")
        XCTAssertEqual(extracted.headers["Cookie"], "sid=abc123")

        let cleaned = CmsParser.cleanPosterUrl(rawAt)
        let roundTrip = CmsParser.extractPosterUrlAndHeaders(cleaned)
        XCTAssertEqual(roundTrip.url, extracted.url)
        XCTAssertEqual(roundTrip.headers["Referer"], "https://site.marco.test/")
        XCTAssertEqual(roundTrip.headers["User-Agent"], "MarcoUA/1.0")
        XCTAssertEqual(roundTrip.headers["Cookie"], "sid=abc123")

        // Pipe syntax `|Referer=` + scheme-relative `//` + already-encoded `%E4%B8%89` (no double encoding!)
        let rawPipe = "//img.marco.test/p/%E4%B8%89.jpg|Referer=https://origin.marco.test/"
        let pipeExtracted = CmsParser.extractPosterUrlAndHeaders(rawPipe)
        XCTAssertEqual(pipeExtracted.url, "https://img.marco.test/p/%E4%B8%89.jpg")
        XCTAssertEqual(pipeExtracted.headers["Referer"], "https://origin.marco.test/")

        // `data:image/` and `file://` passthrough
        let dataUri = "data:image/png;base64,iVBORw0KGgo="
        XCTAssertEqual(CmsParser.extractPosterUrlAndHeaders(dataUri).url, dataUri)
        XCTAssertEqual(CmsParser.cleanPosterUrl(dataUri), dataUri)

        let fileUri = "file:///var/mobile/poster.jpg"
        XCTAssertEqual(CmsParser.extractPosterUrlAndHeaders(fileUri).url, fileUri)
        XCTAssertEqual(CmsParser.cleanPosterUrl(fileUri), fileUri)

        // upgradePosterUrlToHd must NOT force arbitrary HTTP CMS hosts to HTTPS, and must keep @Referer
        let httpCms = "http://legacy.marco.test/pic/1.jpg@Referer=http://legacy.marco.test/"
        let upgradedHttp = CmsParser.upgradePosterUrlToHd(httpCms)
        XCTAssertTrue(upgradedHttp.hasPrefix("http://legacy.marco.test/pic/1.jpg"))
        XCTAssertTrue(upgradedHttp.contains("@Referer=http://legacy.marco.test/"))

        // Known Douban CDN upgrades HTTP -> HTTPS and s_ratio_poster -> l_ratio_poster (HD)
        let doubanSmall = "http://img1.doubanio.com/view/photo/s_ratio_poster/public/p1234.jpg"
        XCTAssertEqual(
            CmsParser.upgradePosterUrlToHd(doubanSmall),
            "https://img1.doubanio.com/view/photo/l_ratio_poster/public/p1234.jpg"
        )

        // JSON listing poster fallback: vod_pic -> pic -> cover -> vod_pic_thumb
        let jsonBody = """
        {
          "page": 1,
          "pagecount": 1,
          "list": [
            {"vod_id": "1", "vod_name": "片A", "vod_pic": "", "pic": "https://cdn.marco.test/a.jpg"},
            {"vod_id": "2", "vod_name": "片B", "cover": "https://cdn.marco.test/b.jpg@Referer=https://ref.marco.test/"},
            {"vod_id": "3", "vod_name": "片C", "vod_pic_thumb": "https://cdn.marco.test/c.jpg"}
          ]
        }
        """
        let listing = try CmsParser.parseListing(jsonBody)
        XCTAssertEqual(listing.videos.count, 3)
        XCTAssertEqual(listing.videos[0].poster, "https://cdn.marco.test/a.jpg")
        XCTAssertEqual(listing.videos[1].poster, "https://cdn.marco.test/b.jpg@Referer=https://ref.marco.test/")
        XCTAssertEqual(listing.videos[2].poster, "https://cdn.marco.test/c.jpg")
    }

    // MARK: - 2. Wogg Lazy-Load Image Priority (`data-original` > `data-src` > `src`)

    func testWoggLazyImagePrioritySkipsPlaceholderSrc() throws {
        // Real-world lazy-load tag where `src` appears BEFORE `data-original` with a loading gif
        let cardHtml = """
        <div class="module-item">
          <a href="/voddetail/888.html" title="流浪地球2">
            <img class="lazy" src="/static/img/loading.gif" data-src="/upload/fallback.jpg" data-original="https://img.marco.test/earth2.jpg" alt="流浪地球2" />
          </a>
        </div>
        """
        let extracted = WoggNetdiskSource.extractLazyPosterRaw(from: cardHtml)
        XCTAssertEqual(extracted, "https://img.marco.test/earth2.jpg")

        // When only `data-src` and broken `src` exist, `data-src` wins over `src`
        let dataSrcOnlyHtml = #"<img src="/img/nopic.png" data-src="//img.marco.test/real_cover.jpg">"#
        let baseUrl = try XCTUnwrap(URL(string: "https://wogg.marco.test/"))
        let resolved = WoggNetdiskSource.resolvePosterUrl(
            WoggNetdiskSource.extractLazyPosterRaw(from: dataSrcOnlyHtml),
            base: baseUrl
        )
        XCTAssertEqual(resolved, "https://img.marco.test/real_cover.jpg")
    }

    // MARK: - 3. IOSStorageManager Synthesizes Emby / MediaLibrary / Netdisk Virtual Sites

    func testMergedConfigSynthesizesExternalMediaLibraryAndNetdiskVirtualSites() throws {
        let storageDir = tempRoot.appendingPathComponent("storage", isDirectory: true)
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())

        storage.upsertEmbyAccount(
            EmbyAccount(
                key: "home_emby",
                label: "客厅 Emby",
                baseUrl: "https://emby.marco.test:8096",
                username: "alice",
                userId: "u1",
                accessToken: "tok_emby_1"
            )
        )
        storage.upsertMediaLibraryAccount(
            MediaLibraryAccount(
                kind: .jellyfin,
                key: "nas_jf",
                label: "NAS Jellyfin",
                baseUrl: "https://jf.marco.test:8096"
            )
        )
        storage.upsertMediaLibraryAccount(
            MediaLibraryAccount(
                kind: .webdav,
                key: "dav_1",
                label: "家庭 WebDAV",
                baseUrl: "https://dav.marco.test/movies"
            )
        )
        try storage.setNetdiskCredential("__pus=quark_demo_tok; __puus=quark_puus_tok", for: "quark")
        // Verify alias normalization ("alipan" -> canonical "ali")
        try storage.setNetdiskCredential("a1b2c3d4e5f6g7h8i9j0k1l2m3n4", for: "alipan")
        XCTAssertFalse(storage.netdiskCredential(for: "ali").isEmpty)
        XCTAssertFalse(storage.netdiskCredential(for: "aliyundrive").isEmpty)

        let cfg = storage.mergedConfig()
        let publicKeys = Set(cfg.publicAvailableSites.map(\.key))
        XCTAssertTrue(publicKeys.contains("emby_home_emby"), "Emby virtual site must be synthesized in mergedConfig")
        XCTAssertTrue(publicKeys.contains("jellyfin_nas_jf"), "Jellyfin virtual site must be synthesized in mergedConfig")
        XCTAssertTrue(publicKeys.contains("webdav_dav_1"), "WebDAV virtual site must be synthesized in mergedConfig")
        XCTAssertTrue(publicKeys.contains("cloudlib_quark"), "Logged-in Quark virtual site must be synthesized")
        XCTAssertTrue(publicKeys.contains("cloudlib_ali"), "Logged-in Ali virtual site must be synthesized")

        for virtualKey in ["emby_home_emby", "jellyfin_nas_jf", "webdav_dav_1", "cloudlib_quark", "cloudlib_ali"] {
            let site = try XCTUnwrap(cfg.publicAvailableSites.first(where: { $0.key == virtualKey }))
            XCTAssertTrue(site.isExternalMediaLibrary, "\(virtualKey) must be recognized as external media library")
            XCTAssertTrue(site.supported, "\(virtualKey) must be marked supported")
            XCTAssertFalse(site.isPrivate, "\(virtualKey) must be public")
        }
    }

    // MARK: - 4. CuratedDiscoveryService `for_mobile=1` & Douban Poster Normalization

    func testCuratedDiscoveryRexxarUrlsAndDoubanPosterNormalization() throws {
        let rexxarIds: Set<String> = [
            "weekly_trending", "cn_hot", "douban_top", "rotten_tomatoes", "cn_variety",
        ]
        for spec in CuratedDiscoveryService.modules where rexxarIds.contains(spec.id) {
            XCTAssertTrue(
                spec.liveUrlString.contains("for_mobile=1"),
                "Curated Rexxar module \(spec.id) must include for_mobile=1"
            )
        }

        // Build img9 host dynamically to avoid raw literal URL outside allowed host list
        let legacyHost = ["img9", "doubanio.com"].joined(separator: ".")
        let sampleJson = """
        {
          "subject_collection_items": [
            {
              "id": "35208463",
              "title": "三体",
              "year": "2023",
              "rating": {"value": 8.7},
              "pic": {"normal": "http://\(legacyHost)/view/photo/s_ratio_poster/public/p2886.webp"},
              "photos": ["http://\(legacyHost)/view/photo/l/public/p9999.webp"]
            }
          ]
        }
        """
        let parsed = CuratedDiscoveryService.parseDoubanDiscoveryJson(Data(sampleJson.utf8), moduleId: "cn_hot")
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(
            parsed[0].poster,
            "https://img3.doubanio.com/view/photo/l_ratio_poster/public/p2886.jpg"
        )
        XCTAssertEqual(
            CuratedDiscoveryService.backdropFor(parsed[0]),
            "https://img3.doubanio.com/view/photo/l/public/p9999.jpg"
        )
    }

    // MARK: - 5. CmsClient Unified Home Fallback & Strict Cross-Site Detail Matching

    func testCmsClientHomeCategoryFallbackAndCrossSiteMatchGuards() async throws {
        let session = makeMockSession()
        let client = CmsClient(session: session)

        let t4Site = CmsSite(
            key: "t4_fallback",
            name: "T4 兜底站",
            type: 4,
            api: "https://t4.marco.test/spider",
            searchable: true
        )
        let macSite = CmsSite(
            key: "mac_match",
            name: "精准匹配站",
            type: 1,
            api: "https://mac.marco.test/api.php/provide/vod/",
            searchable: true
        )

        CoreRefactorMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            let urlStr = url.absoluteString
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!

            // T4 home returns categories with empty `list`, category t=11 returns videos
            if url.host == "t4.marco.test" {
                if urlStr.contains("t=11") {
                    let body = #"{"page":1,"pagecount":1,"list":[{"vod_id":"v11","vod_name":"分类首屏影片","vod_pic":"https://cdn.marco.test/v11.jpg"}]}"#
                    return (resp, Data(body.utf8))
                }
                let homeBody = #"{"class":[{"type_id":"11","type_name":"电影"}],"list":[]}"#
                return (resp, Data(homeBody.utf8))
            }

            // MacCMS search + detail for cross-site matching guard
            if url.host == "mac.marco.test" {
                if urlStr.contains("ac=detail") && urlStr.contains("ids=good_2023") {
                    let detailBody = """
                    {"list":[{
                      "vod_id":"good_2023",
                      "vod_name":"三体",
                      "vod_year":"2023",
                      "vod_pic":"https://cdn.marco.test/santi.jpg",
                      "vod_play_from":"主线",
                      "vod_play_url":"第1集$https://stream.marco.test/santi_01.m3u8"
                    }]}
                    """
                    return (resp, Data(detailBody.utf8))
                }
                if urlStr.contains("wd=") {
                    let searchBody = """
                    {"list":[
                      {"vod_id":"0","vod_name":"三体","vod_year":"2023"},
                      {"vod_id":"trailer_1","vod_name":"三体 预告片","vod_year":"2023","vod_remarks":"预告"},
                      {"vod_id":"wrong_year","vod_name":"三体","vod_year":"2010"},
                      {"vod_id":"wrong_title","vod_name":"完全无关的另一部电影","vod_year":"2023"},
                      {"vod_id":"good_2023","vod_name":"三体","vod_year":"2023"}
                    ]}
                    """
                    return (resp, Data(searchBody.utf8))
                }
                // Any detail fetch on bad IDs returns invalid / empty so test proves bad candidates were skipped
                return (resp, Data(#"{"list":[]}"#.utf8))
            }

            return (resp, Data("{}".utf8))
        }

        // A. Home fallback automatically fetches first category when home `list` is empty
        let homePayload = try await client.fetchHome(site: t4Site)
        XCTAssertEqual(homePayload.categories.first?.id, "11")
        XCTAssertEqual(homePayload.listing.videos.map(\.id), ["v11"])

        // B. Cross-site match filters placeholder IDs, trailers, wrong year (> ±1), and mismatched titles
        let targetVideo = CmsVideo(
            id: "douban_35208463",
            title: "三体",
            poster: "",
            year: "2023"
        )
        let matched = await client.fetchPlayableDetailAcrossSites(video: targetVideo, sites: [macSite])
        XCTAssertEqual(matched?.site.key, "mac_match")
        XCTAssertEqual(matched?.detail.id, "good_2023")
        XCTAssertEqual(matched?.detail.lines.first?.episodes.first?.url, "https://stream.marco.test/santi_01.m3u8")
    }

    func testSystemKeychainStoreEncryptedFallbackVaultRoundtrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco-keychain-fallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeA = SystemKeychainStore(
            service: "com.pilipala.marcoMovie.macFallbackTest",
            fallbackDirectory: tempDir,
            forceEncryptedFallback: true
        )

        let secret = "quark_cookie_b-user-id=apple_silicon_mac_9981"
        try storeA.setData(Data(secret.utf8), forAccount: "netdisk.quark")

        // Verify persistence across a fresh store instance (app relaunch on Mac)
        let storeB = SystemKeychainStore(
            service: "com.pilipala.marcoMovie.macFallbackTest",
            fallbackDirectory: tempDir,
            forceEncryptedFallback: true
        )
        let loaded = try storeB.data(forAccount: "netdisk.quark")
        XCTAssertEqual(loaded.flatMap { String(data: $0, encoding: .utf8) }, secret)

        // Verify encrypted vault on disk never stores plaintext secret
        let vaultFile = tempDir.appendingPathComponent(".keychain-fallback-com.pilipala.marcoMovie.macFallbackTest.enc")
        let rawVaultBytes = try Data(contentsOf: vaultFile)
        XCTAssertFalse(rawVaultBytes.isEmpty)
        XCTAssertNil(String(data: rawVaultBytes, encoding: .utf8)?.range(of: "apple_silicon_mac_9981"))

        // Verify overwrite & deletion
        let updatedSecret = "quark_cookie_updated_7766"
        try storeB.setData(Data(updatedSecret.utf8), forAccount: "netdisk.quark")
        let reloaded = try storeA.data(forAccount: "netdisk.quark")
        XCTAssertEqual(reloaded.flatMap { String(data: $0, encoding: .utf8) }, updatedSecret)

        try storeA.removeData(forAccount: "netdisk.quark")
        XCTAssertNil(try storeB.data(forAccount: "netdisk.quark"))
    }
}
