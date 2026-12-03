// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import UIKit
import XCTest

@MainActor
final class RemotePlaybackTests: XCTestCase {
    private let remote = XCUIRemote.shared

    func testFifthEpisodeSwitchLineAndReturnToOriginalCard() async throws {
        continueAfterFailure = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await PlaybackClockMovie.write(to: directory.appendingPathComponent("timecode.mp4"), alternate: false)
        try await PlaybackClockMovie.write(to: directory.appendingPathComponent("timecode-b.mp4"), alternate: true)
        let server = SimLoopbackMediaServer()
        server.installMovieArtwork()
        server.mediaDirectory = directory
        try await server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["MARCO_TEST_SUBSCRIPTION"] = "\(server.baseUrl)/sub/public.json"
        app.launch()

        let card = app.buttons["discover.card.101"]
        XCTAssertTrue(app.buttons["discover.featured.play"].waitForExistence(timeout: 20))
        attachScreen("remote-home-loading")
        let artDeadline = Date().addingTimeInterval(12)
        while Date() < artDeadline && (server.posterHitCount(forPath: "/poster/scene.png") == 0
                                    || server.posterHitCount(forPath: "/poster/title.png") == 0) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let stillRequests = server.posterHitCount(forPath: "/poster/scene.png")
        let titleRequests = server.posterHitCount(forPath: "/poster/title.png")
        let artCounts = "Hero requests: still=\(stillRequests), ClearLogo=\(titleRequests)"
        XCTAssertGreaterThan(stillRequests, 0, artCounts)
        XCTAssertGreaterThan(titleRequests, 0, artCounts)
        XCTAssertTrue(app.images["movie.titleArt"].firstMatch.waitForExistence(timeout: 8), "Decoded ClearLogo should be visible")
        let nextCard = app.buttons["discover.card.102"]
        XCTAssertTrue(nextCard.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(card.frame.minX, 0, "The first poster extends off the screen")
        XCTAssertLessThanOrEqual(card.frame.maxX, nextCard.frame.minX + 1, "Poster exceeds its grid column")
        attachScreen("remote-home")
        try await focus(card, in: app, initial: .down)
        remote.press(.select)
        let fifth = app.buttons["detail.episode.0.4"]
        try await focus(fifth, in: app, initial: .down)
        attachScreen("remote-detail")
        server.setMediaUnavailable(true)
        remote.press(.select)
        let retry = app.buttons["player.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30))
        try await focus(retry, in: app, initial: .down)
        server.setMediaUnavailable(false)
        remote.press(.select)
        let original = try await waitForDecodedClock(alternate: false, minimum: 8)
        attachScreen("remote-first-line")

        // AVKit exposes the app's customTransportBarMenuItems when the transport
        // controls are visible. Use the same menu a Siri Remote user operates.
        remote.press(.select)
        let alternate = app.cells.matching(NSPredicate(format: "label == %@", "切换至备用线路")).firstMatch
        try await focus(alternate, in: app, initial: .up)
        remote.press(.select)
        let switched = try await waitForDecodedClock(alternate: true, minimum: 0)
        XCTAssertGreaterThanOrEqual(switched + 1, original, "The new stream restarted from zero")
        XCTAssertEqual(server.requestedPlaybackPaths(), ["/media/ep5.mp4", "/media/ep5_b.mp4"])
        attachScreen("remote-switched-line")

        remote.press(.menu)
        let restored = app.buttons["detail.episode.1.4"]
        // Native transport controls may consume Menu once before the presentation closes.
        if !restored.waitForExistence(timeout: 2) { remote.press(.menu) }
        try await waitUntil { restored.exists && restored.hasFocus }
        remote.press(.menu)
        try await waitUntil { card.exists && card.hasFocus }
    }

    private func attachScreen(_ name: String) {
        let shot = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func waitUntil(timeout: TimeInterval = 12, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting for the UI state")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func focus(_ element: XCUIElement, in app: XCUIApplication, initial: XCUIRemote.Button) async throws {
        // Navigate by the geometry reported by the real focus engine. If a lazy
        // row hasn't been created yet, scroll toward it with the remote.
        var used = Set<String>()
        let screenHeight = app.frame.height
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == YES")).firstMatch
        for _ in 0..<24 {
            let target = element.exists ? try element.snapshot() : nil
            let current = focused.exists ? try focused.snapshot() : nil
            if target?.hasFocus == true { return }
            // AVKit lists each transport cell twice in the accessibility tree.
            // The focused copy is the one activated by the Siri Remote.
            if let target, let current, target.elementType == .cell, current.elementType == .cell,
               !target.label.isEmpty && current.label == target.label { return }
            var choices = [initial]
            if let target, let current {
                let dst = target.frame, src = current.frame
                let horizontal: XCUIRemote.Button = dst.midX >= src.midX ? .right : .left
                let vertical: XCUIRemote.Button = dst.midY >= src.midY ? .down : .up
                choices = abs(dst.midY - src.midY) > src.height / 2 ? [vertical, horizontal] : [horizontal, vertical]
                if src.height >= screenHeight * 0.95 && target.elementType == .cell {
                    choices = [.up, .right, .down]
                }
            }
            let fingerprint = current.map { "\($0.identifier)|\($0.label)|\($0.frame.midX)" } ?? "none"
            choices.append(contentsOf: [.down, .right, .up, .left])
            let button = choices.first { used.insert("\(fingerprint)|\($0.rawValue)").inserted } ?? initial
            remote.press(button)
            try await Task.sleep(nanoseconds: 180_000_000)
        }
        XCTFail("Could not focus \(element) using Siri Remote.\n\(app.debugDescription)")
    }

    private func waitForDecodedClock(alternate: Bool, minimum: Int) async throws -> Int {
        let deadline = Date().addingTimeInterval(24)
        while Date() < deadline {
            if let clock = decodedClock(XCUIScreen.main.screenshot().image, alternate: alternate), clock >= minimum { return clock }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTFail("No decoded frame from the expected line at or beyond \(minimum)s")
        return -1
    }

    private func decodedClock(_ image: UIImage, alternate: Bool) -> Int? {
        guard let cg = image.cgImage else { return nil }
        let w = 80, h = 45
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let sample = (h / 3 * w + w / 2) * 4
        let r = Int(pixels[sample]), g = Int(pixels[sample + 1]), b = Int(pixels[sample + 2])
        let matches = alternate ? (min(r, b) > g + 32) : (min(g, b) > r + 32)
        guard matches else { return nil }
        var clock = 0
        for bit in 0..<8 {
            let i = (h / 2 * w + bit * 10 + 5) * 4
            if pixels[i] > 120 { clock |= 1 << bit }
        }
        return clock
    }
}
