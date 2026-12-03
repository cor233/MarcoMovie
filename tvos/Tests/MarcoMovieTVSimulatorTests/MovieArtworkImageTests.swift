// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
#if os(tvOS)
import UIKit
import SwiftUI
import MarcoTVCore
import XCTest
@testable import MarcoMovieTV

@MainActor
final class MovieArtworkImageTests: XCTestCase {
    func testMountedNeighborWarmsBothLayersBeforeSelection() async throws {
        let server = SimLoopbackMediaServer()
        try await server.start()
        defer { server.stop() }
        server.installMovieArtwork()
        let site = CmsSite(key: "art", name: "Film art", type: 1, api: server.baseUrl)
        let first = CmsVideo(id: "a", title: "A")
        let next = CmsVideo(id: "b", title: "B", backdrop: "/poster/scene.png", clearLogo: "/poster/title.png")
        let third = CmsVideo(id: "c", title: "C")
        XCTAssertEqual(DiscoverView.neighbors(of: first.id, in: [first, next, third]).map(\.id), ["b", "c"])
        XCTAssertEqual(DiscoverView.neighbors(of: first.id, in: [first, next]).map(\.id), ["b"])
        XCTAssertTrue(DiscoverView.neighbors(of: first.id, in: [first]).isEmpty)
        let viewport = CGSize(width: 1920, height: 886)
        let modelDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: modelDir) }
        let model = AppViewModel(storage: TvStorageManager(cachesDirectory: modelDir, keychain: InMemoryKeychainStore()))
        let preload = NeighborArtworkPreload(viewport: viewport)
            .movieArtwork(site: site, summary: next)
            .environment(\.displayScale, 1)
            .environmentObject(model)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: preload)
        window.isHidden = false
        defer { window.isHidden = true }

        let film = ArtworkFilmID(site: site.key, videoID: next.id, title: next.title)
        let logo = ArtworkRequest(url: URL(string: server.baseUrl + "/poster/title.png"), role: .clearLogo, film: film)
            .sized(for: MovieTitleArt.maxWidth, displayScale: 1)
        let still = ArtworkRequest(url: URL(string: server.baseUrl + "/poster/scene.png"), role: .backdrop, film: film)
            .sized(for: MovieStillBackdrop.targetWidth(for: viewport), displayScale: 1)
        let visible = PosterImageLoader()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && (visible.image(for: logo) == nil || visible.image(for: still) == nil) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(visible.image(for: logo), "The next title is decoded before the first press")
        XCTAssertNotNil(visible.image(for: still), "The first selected frame can use the full backdrop")
        var otherFilmLogo = logo
        otherFilmLogo.film = ArtworkFilmID(site: site.key, videoID: first.id, title: first.title)
        XCTAssertNil(visible.image(for: otherFilmLogo))
        await visible.load(logo)
        await visible.load(still)
        XCTAssertEqual(server.posterHitCount(forPath: "/poster/title.png"), 1)
        XCTAssertEqual(server.posterHitCount(forPath: "/poster/scene.png"), 1)
    }

    func testReturningToSameFilmReusesImagesAndChangingFilmDropsOldLogoImmediately() async throws {
        let server = SimLoopbackMediaServer()
        try await server.start()
        defer { server.stop() }
        server.installMovieArtwork()
        let still = ArtworkRequest(url: URL(string: server.baseUrl + "/poster/scene.png"), role: .backdrop)
        let logo = ArtworkRequest(url: URL(string: server.baseUrl + "/poster/title.png"), role: .clearLogo)
        let missing = ArtworkRequest(url: nil, role: .clearLogo)
        let home = PosterImageLoader()
        await home.load(still)
        await home.load(logo)
        let detail = PosterImageLoader()
        XCTAssertNotNil(detail.image(for: still))
        XCTAssertNotNil(detail.image(for: logo))
        XCTAssertNil(home.image(for: missing))
        await detail.load(still)
        await detail.load(logo)
        XCTAssertEqual(server.posterHitCount(forPath: "/poster/scene.png"), 1)
        XCTAssertEqual(server.posterHitCount(forPath: "/poster/title.png"), 1)

        let opaqueSceneAsLogo = ArtworkRequest(url: still.url, role: .clearLogo)
        let titleAsBackdrop = ArtworkRequest(url: logo.url, role: .backdrop)
        await home.load(opaqueSceneAsLogo)
        await home.load(titleAsBackdrop)
        XCTAssertNil(home.image(for: opaqueSceneAsLogo))
        XCTAssertNil(home.image(for: titleAsBackdrop))
        XCTAssertNil(home.image(for: missing))
    }
    func testFourKViewportDecodeUpperFramingAndNativeSizeFallback() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 3840, height: 2160), format: format).pngData { _ in
            UIColor.blue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 3840, height: 2160))
        }
        let full = await PosterImageLoader.decode(png, role: .backdrop, maxPixelSize: 3840)
        let hd = await PosterImageLoader.decode(png, role: .backdrop, maxPixelSize: 1920)
        XCTAssertEqual(full?.width, 3840)
        XCTAssertEqual(hd?.width, 1920)
        let viewport = CGSize(width: 1920, height: 886)
        let hero = MovieStillBackdrop.stillFrame(pixels: CGSize(width: 3840, height: 2160), viewport: viewport, displayScale: 2)
        XCTAssertEqual(hero.size, CGSize(width: 1920, height: 1080))
        XCTAssertGreaterThan(hero.minY, -50, "Keep upper-frame faces when filling the wide stage")
        let small = MovieStillBackdrop.stillFrame(pixels: CGSize(width: 1280, height: 720), viewport: viewport, displayScale: 2)
        XCTAssertEqual(small.width * 2, 1280)
        XCTAssertEqual(small.maxX, viewport.width)
    }

    func testHeroBlendsTheNative1080pPictureIntoThe4KStage() throws {
        let viewport = CGSize(width: 1920, height: 886), pixels = CGSize(width: 1920, height: 1080)
        let frame = MovieStillBackdrop.heroFrame(pixels: pixels, viewport: viewport, displayScale: 2)
        XCTAssertEqual(frame, CGRect(x: 960, y: 0, width: 960, height: 540))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = try XCTUnwrap(UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: pixels))
            UIColor.cyan.setFill()
            UIRectFill(CGRect(x: 850, y: 0, width: 700, height: 1080))
        }.cgImage)
        let renderer = ImageRenderer(content: HeroStillPlate(image: source, viewport: viewport, displayScale: 2))
        renderer.scale = 1
        let rendered = try XCTUnwrap(renderer.cgImage)
        func green(atX x: Int, y: Int) throws -> Int {
            let crop = try XCTUnwrap(rendered.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format))
            bitmap.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)[1])
        }
        XCTAssertGreaterThan(try green(atX: 1500, y: 100), 180, "The native still touches the top")
        XCTAssertLessThan(abs(try green(atX: 1500, y: 538) - green(atX: 1500, y: 542)), 15,
                          "The lower edge must fade into the same film's sampled color")
    }

    func testHeroUsesOriginalCinemaMasterWithoutCroppingTheLeftColumn() async throws {
        let viewport = CGSize(width: 1920, height: 886), pixels = CGSize(width: 3840, height: 1600)
        let frame = MovieStillBackdrop.heroFrame(pixels: pixels, viewport: viewport, displayScale: 2)
        XCTAssertEqual(frame, CGRect(x: 0, y: 0, width: 1920, height: 800))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: pixels, format: format).pngData { _ in
            UIColor.gray.setFill()
            UIRectFill(CGRect(origin: .zero, size: pixels))
        }
        let hdImage = await PosterImageLoader.decode(data, role: .backdrop, maxPixelSize: 1920)
        let hd = try XCTUnwrap(hdImage)
        let hdFrame = MovieStillBackdrop.heroFrame(pixels: CGSize(width: hd.width, height: hd.height),
                                                   viewport: viewport, displayScale: 1)
        XCTAssertGreaterThanOrEqual(hdFrame.width, viewport.width)
        XCTAssertEqual(hdFrame.height, viewport.height, accuracy: 0.01)
        XCTAssertEqual(hdFrame.minX, 0)
        XCTAssertLessThanOrEqual(hdFrame.height, CGFloat(hd.height))
        let server = SimLoopbackMediaServer()
        try await server.start()
        defer { server.stop() }
        server.setPosterPng(data, forPath: "/poster/cinema.png")
        let request = ArtworkRequest(url: URL(string: server.baseUrl + "/poster/cinema.png"), role: .backdrop)
            .sized(for: viewport.width, displayScale: 2)
        let home = PosterImageLoader()
        await home.load(request)
        XCTAssertEqual(home.image(for: request)?.width, 3840)
        XCTAssertEqual(home.image(for: request)?.height, 1600)
        let detail = PosterImageLoader()
        await detail.load(request)
        XCTAssertNotNil(detail.image(for: request))
        XCTAssertEqual(server.posterHitCount(forPath: "/poster/cinema.png"), 1)
    }

    func testUnusableCatalogLayersUseTheSameFilmsCachedTMDBImages() async throws {
        let server = SimLoopbackMediaServer()
        try await server.start()
        defer { server.stop() }
        server.installMovieArtwork()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AppViewModel(storage: TvStorageManager(cachesDirectory: dir, keychain: InMemoryKeychainStore()))
        model.saveArtworkCredential("fixture")
        let site = CmsSite(key: "art", name: "Fixture", type: 1, api: server.baseUrl)
        let video = CmsVideo(id: "42", title: "Feature", backdrop: server.baseUrl + "/poster/missing.png",
                             clearLogo: server.baseUrl + "/poster/public_1.png")
        let query = MovieArtworkQuery(site: site.key, videoID: video.id, title: video.title, year: "", reference: nil)
        model.artworkCache[query] = MovieArtwork(backdrop: URL(string: server.baseUrl + "/poster/scene.png"),
                                                 clearLogo: URL(string: server.baseUrl + "/poster/title.png"))
        let root = ZStack {
            MovieStillBackdrop(mode: .hero)
            MovieTitleArt(title: video.title)
        }.movieArtwork(site: site, summary: video).environmentObject(model)
        let host = UIHostingController(rootView: root)
        let previousWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let scene = try XCTUnwrap(previousWindow?.windowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousWindow?.makeKeyAndVisible() }
        let until = Date().addingTimeInterval(8)
        while Date() < until && (server.posterHitCount(forPath: "/poster/scene.png") == 0
                                 || server.posterHitCount(forPath: "/poster/title.png") == 0) {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        for path in ["/poster/missing.png", "/poster/public_1.png", "/poster/scene.png", "/poster/title.png"] {
            XCTAssertEqual(server.posterHitCount(forPath: path), 1, "One request per source/alternate layer: \(path)")
        }
    }

    private func logoData(width: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 20), format: format).pngData { _ in
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 4, y: 3, width: width / 2, height: 10))
        }
    }

    private func heldLoader() -> PosterImageLoader {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HeldLogoProtocol.self]
        return PosterImageLoader(session: URLSession(configuration: config))
    }

    private func waitForRequest(_ url: URL, number: Int) async throws {
        let deadline = Date().addingTimeInterval(3)
        while await HeldLogoProtocol.responses.started(url) < number, Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let started = await HeldLogoProtocol.responses.started(url)
        guard started == number else { throw URLError(.timedOut) }
    }

    func testSlowLogoCannotReplaceNewFocusEvenIfPreviousRequestCompletes() async throws {
        let loader = heldLoader()
        let base = URL(string: "https://fixture.invalid/\(UUID().uuidString)/")!
        let old = ArtworkRequest(url: base.appendingPathComponent("old.png"), role: .clearLogo,
                                 film: ArtworkFilmID(site: "site", videoID: "old", title: "Old"))
        let next = ArtworkRequest(url: base.appendingPathComponent("new.png"), role: .clearLogo,
                                  film: ArtworkFilmID(site: "site", videoID: "new", title: "New"))
        var unsuitable = 0
        let first = Task { await loader.load(old, onUnsuitable: { _ in unsuitable += 1 }) }
        try await waitForRequest(old.url!, number: 1)
        let second = Task { await loader.load(next, onUnsuitable: { _ in unsuitable += 1 }) }
        try await waitForRequest(next.url!, number: 1)
        await HeldLogoProtocol.responses.release(next.url!, number: 1, data: logoData(width: 80))
        await second.value
        await HeldLogoProtocol.responses.release(old.url!, number: 1, data: logoData(width: 40))
        await first.value
        XCTAssertEqual(loader.image(for: next)?.width, 80)
        XCTAssertNil(loader.image(for: old))
        XCTAssertEqual(unsuitable, 0)
    }

    func testReappearingSameKeyDoesNotInheritACancelledTask() async throws {
        try await checkReturningToSameKey(visitOtherFilm: false)
    }

    func testReturningThroughAnotherFilmDoesNotRestoreItsCancelledLoad() async throws {
        try await checkReturningToSameKey(visitOtherFilm: true)
    }

    private func checkReturningToSameKey(visitOtherFilm: Bool) async throws {
        let loader = heldLoader()
        let url = URL(string: "https://fixture.invalid/\(UUID().uuidString)/logo.png")!
        let request = ArtworkRequest(url: url, role: .clearLogo)
        var unsuitable = 0
        let first = Task { await loader.load(request, onUnsuitable: { _ in unsuitable += 1 }) }
        try await waitForRequest(url, number: 1)
        let other = ArtworkRequest(url: url.appendingPathComponent("b"), role: .clearLogo)
        var middle: Task<Void, Never>?
        if visitOtherFilm {
            middle = Task { await loader.load(other, onUnsuitable: { _ in unsuitable += 1 }) }
            try await waitForRequest(other.url!, number: 1)
        }
        let second = Task { await loader.load(request, onUnsuitable: { _ in unsuitable += 1 }) }
        try await waitForRequest(url, number: 2)
        first.cancel()
        await HeldLogoProtocol.responses.release(url, number: 2, data: logoData(width: 80))
        await second.value
        if let middle {
            await HeldLogoProtocol.responses.release(other.url!, number: 1, data: logoData(width: 60))
            await middle.value
            XCTAssertNil(loader.image(for: other))
        }
        await HeldLogoProtocol.responses.release(url, number: 1, data: logoData(width: 40))
        await first.value
        XCTAssertEqual(loader.image(for: request)?.width, 80)
        XCTAssertEqual(unsuitable, 0)
    }
}

private final class HeldLogoProtocol: URLProtocol, @unchecked Sendable {
    actor Responses {
        private var counts: [URL: Int] = [:]
        private var pending: [URL: [Int: CheckedContinuation<Data, Never>]] = [:]
        func started(_ url: URL) -> Int { counts[url, default: 0] }

        func read(_ url: URL) async -> Data {
            counts[url, default: 0] += 1
            let number = counts[url]!
            return await withCheckedContinuation { pending[url, default: [:]][number] = $0 }
        }

        func release(_ url: URL, number: Int, data: Data) {
            pending[url]?.removeValue(forKey: number)?.resume(returning: data)
        }
    }

    static let responses = Responses()
    private var worker: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        worker = Task {
            let data = await Self.responses.read(url)
            guard !Task.isCancelled else { return }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { worker?.cancel() }
}
#endif
