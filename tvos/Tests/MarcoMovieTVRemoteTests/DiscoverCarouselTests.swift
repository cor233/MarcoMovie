// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import UIKit
import XCTest

@MainActor
final class DiscoverCarouselTests: XCTestCase {
    private let app = XCUIApplication()
    private let remote = XCUIRemote.shared

    func testSwitchFeaturedFilmsThenOpenFirstRowAndPlaySelectedFilm() async throws {
        continueAfterFailure = false
        let assets = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("DiscoverShowcaseAssets")
        let films = try JSONDecoder().decode([ShowcaseFilm].self, from: Data(contentsOf: assets.appendingPathComponent("catalog.json")))
        XCTAssertEqual(films.map(\.id), ["film-a", "film-b"])
        let first = films[0], second = films[1]
        let server = SimLoopbackMediaServer()
        server.showcaseFilms = films
        for film in films {
            let still = try Data(contentsOf: assets.appendingPathComponent(film.id + "-backdrop.png"))
            let logo = try Data(contentsOf: assets.appendingPathComponent(film.id + "-clearlogo.png"))
            let posterURL = assets.appendingPathComponent(film.id + "-poster.jpg")
            let cover: Data
            if FileManager.default.fileExists(atPath: posterURL.path) {
                cover = try Data(contentsOf: posterURL)
            } else {
                // Crop this film's licensed still for the portrait card when the
                // film project distributes only a landscape still.
                let image = try XCTUnwrap(UIImage(data: still))
                let size = CGSize(width: 460, height: 690)
                let factor = max(size.width / image.size.width, size.height / image.size.height)
                let width = image.size.width * factor, height = image.size.height * factor
                cover = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.92) { _ in
                    image.draw(in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                          width: width, height: height))
                }
            }
            let prefix = "/poster/" + film.id
            server.setPosterPng(still, forPath: prefix + "-backdrop.png")
            server.setPosterPng(logo, forPath: prefix + "-clearlogo.png")
            server.setPosterPng(cover, forPath: prefix + "-poster.jpg")
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        if let capture = captureOrigin {
            let (sample, response) = try await URLSession.shared.data(from: capture.appendingPathComponent("film-b-sample.mp4"))
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            try sample.write(to: directory.appendingPathComponent("ep-" + second.id + ".mp4"))
        } else {
            try await PlaybackClockMovie.write(to: directory.appendingPathComponent("timecode.mp4"), alternate: false)
        }
        server.mediaDirectory = directory
        try await server.start()
        defer { server.stop() }
        app.launchEnvironment["MARCO_TEST_SUBSCRIPTION"] = server.baseUrl + "/sub/showcase.json"
        app.launchEnvironment["MARCO_TEST_DISCOVER_HISTORY"] = "1"
        if ProcessInfo.processInfo.environment["MARCO_CAPTURE_UIKIT"] == "1" {
            app.launchEnvironment["MARCO_RECORD_DISCOVER_WINDOW"] = "1"
        }
        app.launch()

        let play = app.buttons["discover.featured.play"]
        let history = app.buttons["discover.history." + first.id]
        try await waitForFeatured(first, server: server)
        try await wait("Loaded continue-watching shelf") { history.exists }
        try await capture("start")
        try await capture("film-a")
        // No extra wait: B's assets must already be requested while A is still selected.
        XCTAssertGreaterThan(server.posterHitCount(forPath: "/poster/" + second.id + "-clearlogo.png"), 0)
        XCTAssertGreaterThan(server.posterHitCount(forPath: "/poster/" + second.id + "-backdrop.png"), 0)

        remote.press(.right)
        try await waitForFeatured(second, server: server)
        try await capture("film-b")
        remote.press(.left)
        try await waitForFeatured(first, server: server)
        try await linger()
        remote.press(.right)
        try await waitForFeatured(second, server: server)
        try await linger()
        remote.press(.down)
        try await wait("Down must focus the first continue-watching card") { history.exists && history.hasFocus }
        try await linger()
        try await capture("first-row")
        if captureOrigin != nil { try await Task.sleep(nanoseconds: 950_000_000) }
        try await capture("stop")

        remote.press(.select)
        try await wait("Opened the first card's detail") {
            self.app.buttons["detail.play"].exists && self.titleArt(first).exists
        }
        try await capture("detail")
        remote.press(.menu)
        try await wait("Returned to the exact continue-watching card") { history.exists && history.hasFocus }
        remote.press(.up)
        try await wait("Returned to the featured play button") { play.exists && play.hasFocus }
        if (play.value as? String) != second.title { remote.press(.right) }
        try await waitForFeatured(second, server: server)
        remote.press(.select)
        try await wait("The selected movie ID must reach its own playback URL") {
            server.requestedPlaybackPaths().contains("/media/ep-" + second.id + ".mp4")
        }
        XCTAssertFalse(server.requestedPlaybackPaths().contains("/media/ep-" + first.id + ".mp4"))
    }

    private func titleArt(_ film: ShowcaseFilm) -> XCUIElement {
        app.images.matching(NSPredicate(format: "identifier == %@ AND label == %@", "movie.titleArt", film.title)).firstMatch
    }

    private func waitForFeatured(_ film: ShowcaseFilm, server: SimLoopbackMediaServer) async throws {
        let play = app.buttons["discover.featured.play"]
        try await wait("Expected focused recommendation " + film.id) {
            play.exists && play.hasFocus && (play.value as? String) == film.title
                && self.app.staticTexts["discover.featured.film." + film.id].exists && self.titleArt(film).exists
                && self.app.staticTexts[film.summary].exists
                && server.posterHitCount(forPath: "/poster/" + film.id + "-backdrop.png") > 0
        }
        try await linger()
    }

    private func linger() async throws {
        try await Task.sleep(nanoseconds: 700_000_000)
    }

    private func wait(_ description: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition() {
            if Date() >= deadline {
                XCTFail(description + "\n" + app.debugDescription)
                throw NSError(domain: "DiscoverCarouselTests", code: 1)
            }
            try await Task.sleep(nanoseconds: 120_000_000)
        }
    }

    private var captureOrigin: URL? {
        guard let raw = ProcessInfo.processInfo.environment["MARCO_SHOWCASE_CAPTURE"],
              let origin = URL(string: raw), origin.host == "127.0.0.1" else { return nil }
        return origin
    }

    private func capture(_ action: String) async throws {
        let png: Data?
        if action == "start" || action == "stop" {
            png = nil
        } else {
            let screen = XCUIScreen.main.screenshot().pngRepresentation
            let shot = XCTAttachment(data: screen, uniformTypeIdentifier: "public.png")
            shot.name = "showcase-" + action
            shot.lifetime = .keepAlways
            add(shot)
            png = screen
        }
        if let origin = captureOrigin {
            var request = URLRequest(url: origin.appendingPathComponent(action))
            request.httpMethod = "POST"
            if let png {
                request.httpBody = png
                request.setValue("image/png", forHTTPHeaderField: "Content-Type")
            }
            let (body, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, String(decoding: body, as: UTF8.self))
        }
    }
}
