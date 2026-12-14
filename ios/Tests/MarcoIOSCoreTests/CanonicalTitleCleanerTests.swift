// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
@testable import MarcoIOSCore

private final class CleanerMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> Result<(Int, Data), URLError>)?
    private static var requestCount: Int = 0

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> Result<(Int, Data), URLError>)?) {
        lock.lock()
        handler = newHandler
        requestCount = 0
        lock.unlock()
    }

    static func totalRequests() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return requestCount
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requestCount += 1
        let activeHandler = Self.handler
        Self.lock.unlock()

        let outcome = activeHandler?(request) ?? .failure(URLError(.timedOut))
        switch outcome {
        case .failure(let err):
            client?.urlProtocol(self, didFailWithError: err)
        case .success(let payload):
            let (statusCode, body) = payload
            let url = request.url ?? URL(string: "https://cleaner.marco.test/")!
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json; charset=utf-8"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty {
                client?.urlProtocol(self, didLoad: body)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class CanonicalTitleCleanerTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoCanonicalTitleTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        CleanerMockURLProtocol.setHandler(nil)
        if let dir = tempRoot {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [CleanerMockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 5
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. Bracket & Orphan-Bracket Cleaning

    func testDirtyBracketAndOrphanBracketCases() {
        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠（臻彩）"), "宝珠")
        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠 (臻彩4K)"), "宝珠")
        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠（杜比视界）"), "宝珠")
        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠 [高码率]"), "宝珠")

        let parenYear = CanonicalTitleCleaner.parse("宝珠（2026）")
        XCTAssertEqual(parenYear.cleanedTitle, "宝珠")
        XCTAssertEqual(parenYear.extractedYear, "2026")

        let orphanRightBracketYear = CanonicalTitleCleaner.parse("宝珠 2026]")
        XCTAssertEqual(orphanRightBracketYear.cleanedTitle, "宝珠")
        XCTAssertEqual(orphanRightBracketYear.extractedYear, "2026")

        let orphanLeftParenYear = CanonicalTitleCleaner.parse("庆余年 (2024")
        XCTAssertEqual(orphanLeftParenYear.cleanedTitle, "庆余年")
        XCTAssertEqual(orphanLeftParenYear.extractedYear, "2024")

        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠 [高码率"), "宝珠")
        XCTAssertEqual(CanonicalTitleCleaner.clean("沙丘2】"), "沙丘2")
        XCTAssertEqual(CanonicalTitleCleaner.clean("【4K杜比视界高码率原盘】庆余年"), "庆余年")
        XCTAssertEqual(CanonicalTitleCleaner.clean("【我推的孩子】"), "我推的孩子")

        // Preserve explicit season/part inside brackets
        let bracketSeason = CanonicalTitleCleaner.parse("庆余年 (第2季)")
        XCTAssertTrue(bracketSeason.cleanedTitle.contains("第2季"))
        XCTAssertEqual(bracketSeason.explicitSeasonOrPart, "第2季")

        let bracketPart = CanonicalTitleCleaner.parse("封神 (上篇)")
        XCTAssertTrue(bracketPart.cleanedTitle.contains("上篇"))
        XCTAssertEqual(bracketPart.explicitSeasonOrPart, "上篇")

        // Full-width digits/letters + zero-width characters
        let fullWidth = CanonicalTitleCleaner.parse("宝珠\u{200B}（２０２６） 臻彩４Ｋ")
        XCTAssertEqual(fullWidth.cleanedTitle, "宝珠")
        XCTAssertEqual(fullWidth.extractedYear, "2026")
    }

    // MARK: - 2. Year-Anchor Post-Noise Truncation & Year-Title Safety

    func testYearAnchorPostNoiseTruncationAndYearTitlePreservation() {
        let dirtyBaozhu = CanonicalTitleCleaner.parse("宝珠 (2026) 爱情 古装 代露娃 超前更新26集")
        XCTAssertEqual(dirtyBaozhu.cleanedTitle, "宝珠")
        XCTAssertEqual(dirtyBaozhu.extractedYear, "2026")
        XCTAssertNil(dirtyBaozhu.explicitSeasonOrPart)

        let baozhuBitrate = CanonicalTitleCleaner.parse("宝珠 (2026) 高码率")
        XCTAssertEqual(baozhuBitrate.cleanedTitle, "宝珠")
        XCTAssertEqual(baozhuBitrate.extractedYear, "2026")

        let qynS2 = CanonicalTitleCleaner.parse("庆余年 (2024) 第2季 臻彩4K 更新至36集")
        XCTAssertEqual(qynS2.cleanedTitle, "庆余年 第2季")
        XCTAssertEqual(qynS2.extractedYear, "2024")
        XCTAssertEqual(qynS2.explicitSeasonOrPart, "第2季")

        let duneS2 = CanonicalTitleCleaner.parse("沙丘 (2024) S02 杜比视界")
        XCTAssertEqual(duneS2.cleanedTitle, "沙丘 S02")
        XCTAssertEqual(duneS2.extractedYear, "2024")
        XCTAssertEqual(duneS2.explicitSeasonOrPart, "S02")

        let fengshenPart1 = CanonicalTitleCleaner.parse("封神 (2025) 上篇 4K HDR10+")
        XCTAssertEqual(fengshenPart1.cleanedTitle, "封神 上篇")
        XCTAssertEqual(fengshenPart1.extractedYear, "2025")
        XCTAssertEqual(fengshenPart1.explicitSeasonOrPart, "上篇")

        // Year-titles MUST NEVER be wiped
        let movie2012Bare = CanonicalTitleCleaner.parse("2012")
        XCTAssertEqual(movie2012Bare.cleanedTitle, "2012")
        XCTAssertNil(movie2012Bare.extractedYear)

        let movie2012WithYear = CanonicalTitleCleaner.parse("2012 (2009) 4K")
        XCTAssertEqual(movie2012WithYear.cleanedTitle, "2012")
        XCTAssertEqual(movie2012WithYear.extractedYear, "2009")

        let movie1917 = CanonicalTitleCleaner.parse("1917 蓝光4K")
        XCTAssertEqual(movie1917.cleanedTitle, "1917")
        XCTAssertNil(movie1917.extractedYear)

        XCTAssertEqual(CanonicalTitleCleaner.clean("2001太空漫游"), "2001太空漫游")
        XCTAssertEqual(CanonicalTitleCleaner.clean("回到2026年"), "回到2026年")
    }

    // MARK: - 3. All-Forms Progress, Quality, Prefix/Suffix, Genres & Dot Normalization

    func testAllFormsProgressQualityPrefixSuffixAndDotNormalization() {
        let progressInputs = [
            "宝珠 更16集",
            "宝珠 更新18集",
            "宝珠 更新至26集",
            "宝珠 更至12集",
            "宝珠 超前更新26集",
            "宝珠 超前点播24集",
            "宝珠 超点26集",
            "宝珠 抢先看12集",
            "宝珠 首更4集",
            "宝珠 连更8集",
            "宝珠 加更2集",
            "宝珠 全40集",
            "宝珠 全24期",
            "宝珠 全12话",
            "宝珠 共36集",
            "宝珠 40集全",
            "宝珠 已完结",
            "宝珠 完结",
            "宝珠 全集",
            "宝珠 第1-24集",
            "宝珠 S01E01-E12",
            "宝珠 EP01-EP08",
        ]
        for input in progressInputs {
            XCTAssertEqual(CanonicalTitleCleaner.clean(input), "宝珠", "Failed to strip progress in: \(input)")
        }

        let qualityInputs = [
            "宝珠 臻彩MAX 臻彩 臻享 帧绮映画",
            "宝珠 杜比视界 杜比全景声 杜比 高码率 高码",
            "宝珠 60帧 120帧 60fps 120fps",
            "宝珠 4K 8K 2K 2160p 1080p 720p UHD FHD HD BD HQ",
            "宝珠 EDR SDR HDR10+ HDR10 HDR HLG DoVi DV",
            "宝珠 REMUX BluRay Blu-Ray WEB-DL WEBRip HEVC x265 H.265 x264 H.264 AV1 10bit",
            "宝珠 DDP5.1 TrueHD DTS-HD DTS Atmos AAC FLAC AC3 5.1 7.1",
            "宝珠 蓝光原盘 蓝光 原盘 未删减 国粤双语 中英双字 简繁中字",
            "宝珠 国语 粤语 双语 中字 内封 内嵌 无水印 抢先版 TC TS CAM",
            "宝珠 夸克网盘 阿里云盘 百度网盘 115网盘 迅雷云盘 UC网盘",
            "宝珠 45.2GB [12.8G].mkv",
        ]
        for input in qualityInputs {
            XCTAssertEqual(CanonicalTitleCleaner.clean(input), "宝珠", "Failed to strip quality/source in: \(input)")
        }

        // Word-boundary safety on English words containing HQ/HDR/HD/BD/DV/TS/CAM substrings
        XCTAssertEqual(CanonicalTitleCleaner.clean("Cathedral (2023) 1080p"), "Cathedral")
        XCTAssertEqual(CanonicalTitleCleaner.clean("Avatar (2009) 4K HDR"), "Avatar")
        XCTAssertEqual(CanonicalTitleCleaner.clean("Camera (2022) WEB-DL"), "Camera")

        // Trailing whitespace-separated genres vs literal single-word title
        XCTAssertEqual(CanonicalTitleCleaner.clean("宝珠 爱情 古装"), "宝珠")
        XCTAssertEqual(CanonicalTitleCleaner.clean("爱情"), "爱情")

        // Leading unbracketed quality prefixes
        XCTAssertEqual(CanonicalTitleCleaner.clean("4K 杜比视界 庆余年"), "庆余年")
        XCTAssertEqual(CanonicalTitleCleaner.clean("4K 庆余年"), "庆余年")

        // Preserve non-scene abbreviations while normalizing scene dot-delimited filenames
        let mrRobot = CanonicalTitleCleaner.parse("Mr. Robot (2015) 1080p WEB-DL")
        XCTAssertEqual(mrRobot.cleanedTitle, "Mr. Robot")
        XCTAssertEqual(mrRobot.extractedYear, "2015")

        let drStone = CanonicalTitleCleaner.parse("Dr. Stone (2019) 1080p")
        XCTAssertEqual(drStone.cleanedTitle, "Dr. Stone")
        XCTAssertEqual(drStone.extractedYear, "2019")

        let duneScene = CanonicalTitleCleaner.parse("Dune.Part.Two.2024.2160p.WEB-DL.x265")
        XCTAssertEqual(duneScene.cleanedTitle, "Dune Part Two")
        XCTAssertEqual(duneScene.extractedYear, "2024")
    }

    // MARK: - 4. Multi-Stage Lookup Candidates & Traditional->Simplified Identity Key

    func testMultiStageLookupCandidatesAndIdentityKey() {
        let demonSlayer = CanonicalTitleCleaner.parse("鬼灭之刃：无限列车篇 4K")
        XCTAssertEqual(demonSlayer.cleanedTitle, "鬼灭之刃：无限列车篇")
        XCTAssertEqual(demonSlayer.coreTitle, "鬼灭之刃")
        XCTAssertEqual(demonSlayer.lookupCandidates, ["鬼灭之刃：无限列车篇", "鬼灭之刃"])

        let condorHeroes = CanonicalTitleCleaner.parse("神雕侠侣之襄阳大战 高码率")
        XCTAssertEqual(condorHeroes.cleanedTitle, "神雕侠侣之襄阳大战")
        XCTAssertEqual(condorHeroes.coreTitle, "神雕侠侣")
        XCTAssertEqual(condorHeroes.lookupCandidates, ["神雕侠侣之襄阳大战", "神雕侠侣"])

        let qynCandidates = CanonicalTitleCleaner.extractLookupCandidates(rawTitle: "庆余年 (2024) 第2季")
        XCTAssertEqual(qynCandidates, ["庆余年 第2季", "庆余年"])

        let baozhuActor = CanonicalTitleCleaner.extractLookupCandidates(rawTitle: "宝珠 代露娃")
        XCTAssertEqual(baozhuActor, ["宝珠 代露娃", "宝珠"])

        let darkKnight = CanonicalTitleCleaner.extractLookupCandidates(rawTitle: "The Dark Knight (2008) 4K")
        XCTAssertEqual(darkKnight, ["The Dark Knight"])
        XCTAssertFalse(darkKnight.contains("The"), "Stage 3 must skip bare English articles like 'The'")

        let tradCandidates = CanonicalTitleCleaner.extractLookupCandidates(rawTitle: "盜夢空間 (2010) 4K")
        XCTAssertTrue(tradCandidates.contains("盜夢空間"))
        XCTAssertTrue(tradCandidates.contains("盗梦空间"))

        XCTAssertEqual(
            CanonicalTitleCleaner.normalizeIdentityKey("盜夢空間（2010）"),
            CanonicalTitleCleaner.normalizeIdentityKey("盗梦空间(2010)")
        )
        XCTAssertEqual(
            CanonicalTitleCleaner.normalizeIdentityKey("ＳＴＡＲ—ＷＡＲＳ！"),
            CanonicalTitleCleaner.normalizeIdentityKey("star wars")
        )
    }

    // MARK: - 5. WorkAggregationService Clustering of 5 Dirty Variants

    func testWorkAggregationClustersFiveDirtyVariantsOfBaozhu() {
        let makeSite: (String, String) -> CmsSite = { key, name in
            CmsSite(key: key, rawKey: key, name: name, type: 1, api: "https://\(key).marco.test/api")
        }

        let hits: [(site: CmsSite, video: CmsVideo)] = [
            (
                makeSite("s1", "夸克源"),
                CmsVideo(id: "v1", title: "宝珠（臻彩）", remarks: "4K 臻彩", year: "")
            ),
            (
                makeSite("s2", "阿里源"),
                CmsVideo(id: "v2", title: "宝珠 (臻彩4K)", remarks: "4K HDR", year: "2026")
            ),
            (
                makeSite("s3", "百度源"),
                CmsVideo(id: "v3", title: "宝珠 [高码率]", remarks: "高码率", year: "")
            ),
            (
                makeSite("s4", "极速源"),
                CmsVideo(id: "v4", title: "宝珠 2026]", remarks: "1080P", year: "")
            ),
            (
                makeSite("s5", "全能源"),
                CmsVideo(id: "v5", title: "宝珠 (2026) 爱情 古装 代露娃 超前更新26集", remarks: "更新至26集", year: "")
            ),
        ]

        let groups = WorkAggregationService.aggregateSearchResults(hits, query: "宝珠")
        XCTAssertEqual(groups.count, 1, "All 5 dirty variants of '宝珠' must cluster into a single group")
        XCTAssertEqual(groups[0].sources.count, 5)
        XCTAssertEqual(groups[0].displayTitle, "宝珠")
        XCTAssertEqual(groups[0].year, "2026")
    }

    // MARK: - 6. EpisodeScraperService.cleanSeriesTitle Delegation

    func testEpisodeScraperCleanSeriesTitleDelegation() {
        XCTAssertEqual(EpisodeScraperService.cleanSeriesTitle("4K 庆余年"), "庆余年")
        XCTAssertEqual(EpisodeScraperService.cleanSeriesTitle("【我推的孩子】"), "我推的孩子")
        XCTAssertEqual(
            EpisodeScraperService.cleanSeriesTitle("宝珠 (2026) 爱情 古装 代露娃 超前更新26集"),
            "宝珠"
        )
    }

    // MARK: - 7. LogoTitleContentVerifier, Embedded Year Cache Key & Wikimedia Circuit Breaker

    func testLogoTitleContentVerifierHandlesDirtyCjkTitleAndCacheKeyExtractsEmbeddedYear() {
        XCTAssertEqual(LogoTitleContentVerifier.normalizeForTitleComparison("宝珠（臻彩）"), "宝珠")

        let matched = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "宝珠",
            targetTitle: "宝珠（臻彩）"
        )
        XCTAssertTrue(matched.accepted, "Dirty target '宝珠（臻彩）' must accept OCR '宝珠'")
        XCTAssertEqual(matched.matchedRatio, 1.0, accuracy: 0.001)

        let rejectedBadge = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "臻彩",
            targetTitle: "宝珠（臻彩）"
        )
        XCTAssertFalse(rejectedBadge.accepted, "Quality tag '臻彩' must NOT match dirty target '宝珠（臻彩）'")

        let keyFromDirty = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "宝珠 (2026) 爱情 古装 代露娃 超前更新26集",
            year: nil
        )
        let keyFromClean = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "宝珠",
            year: "2026"
        )
        XCTAssertEqual(keyFromDirty, "title|宝珠|2026|mc0")
        XCTAssertEqual(keyFromDirty, keyFromClean)

        let keyMotionComic = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "宝珠",
            year: "2026",
            wantMotionComic: true
        )
        XCTAssertEqual(keyMotionComic, "title|宝珠|2026|mc1")
        XCTAssertNotEqual(keyFromClean, keyMotionComic)
    }

    func testWikimediaCircuitBreakerTripsAfterTwoNetworkFailuresAndResets() async {
        CleanerMockURLProtocol.setHandler { _ in
            .failure(URLError(.timedOut))
        }

        let session = makeMockSession()
        defer { session.invalidateAndCancel() }
        let service = StylizedTitleLogoService(
            cacheDirectory: tempRoot.appendingPathComponent("wiki_breaker_test", isDirectory: true)
        )
        defer { service.clearAllCaches() }

        // 1st failed Wikimedia probe -> failure count = 1 (breaker still closed)
        let res1 = await service.resolveFromWikimediaLogo(
            title: "宝珠",
            expectsChineseScript: true,
            session: session
        )
        XCTAssertNil(res1)
        let afterFirst = CleanerMockURLProtocol.totalRequests()
        XCTAssertGreaterThan(afterFirst, 0)

        // 2nd consecutive failed Wikimedia probe -> failure count = 2 (breaker opens for 5 min)
        let res2 = await service.resolveFromWikimediaLogo(
            title: "庆余年",
            expectsChineseScript: true,
            session: session
        )
        XCTAssertNil(res2)
        let afterSecond = CleanerMockURLProtocol.totalRequests()
        XCTAssertGreaterThan(afterSecond, afterFirst)

        // 3rd probe MUST short-circuit immediately with 0 network requests
        let res3 = await service.resolveFromWikimediaLogo(
            title: "沙丘",
            expectsChineseScript: true,
            session: session
        )
        XCTAssertNil(res3)
        XCTAssertEqual(
            CleanerMockURLProtocol.totalRequests(),
            afterSecond,
            "Open Wikimedia circuit breaker must short-circuit without firing network requests"
        )

        // rotateNetworkSessions() must reset the circuit breaker immediately
        service.rotateNetworkSessions()
        let res4 = await service.resolveFromWikimediaLogo(
            title: "三体",
            expectsChineseScript: true,
            session: session
        )
        XCTAssertNil(res4)
        XCTAssertGreaterThan(
            CleanerMockURLProtocol.totalRequests(),
            afterSecond,
            "rotateNetworkSessions() must reset Wikimedia circuit breaker"
        )
    }
}
