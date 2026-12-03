// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
#if os(tvOS)
import AVFoundation
import CoreImage
import CryptoKit
import UIKit
import XCTest
@testable import MarcoTVCore
@testable import MarcoMovieTV

@MainActor
final class JNIReplayTests: XCTestCase {
    func testRecordedNativeFifthEpisodeDecodesOnBothLines() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let origin = env["MARCO_JNI_ORIGIN"] else {
            throw XCTSkip("This test requires the Android gateway recording from the JNI verification workflow.")
        }
        let token = try XCTUnwrap(env["MARCO_JNI_TOKEN"])
        let abi = try XCTUnwrap(env["MARCO_JNI_ABI"])
        let expectedDigest = try XCTUnwrap(env["MARCO_JNI_DIGEST"])
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("jni-replay").appendingPathComponent(expectedDigest)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let keychain = InMemoryKeychainStore()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let storage = TvStorageManager(cachesDirectory: temp, keychain: keychain)
        let gateway = SpiderGatewayClient(keychain: keychain)
        let client = CmsClient(spiderGateway: gateway)
        _ = try await gateway.pair(address: origin, token: token)
        let configURL = origin + "/config.json"
        let (raw, _) = try await client.fetchConfig(from: configURL)
        _ = try storage.upsertSubscription(name: "JNI", url: configURL, rawContent: raw)
        let site = try XCTUnwrap(storage.mergedConfig().publicAvailableSites.first)
        XCTAssertTrue(site.usesAndroidGateway)
        let matches = try await client.searchSite(site: site, keyword: "Marco JNI")
        let summary = try XCTUnwrap(matches.first)
        XCTAssertEqual(summary.id, "jni-series")
        let detail = try await client.fetchDetail(site: site, video: summary)
        XCTAssertEqual(detail.lines.map(\.name), ["A", "B"])
        var lines: [String: [String: Any]] = [:]
        let seekSeconds = 12.0
        var transport: [String: Any] = [:]
        for line in detail.lines {
            let episode = try XCTUnwrap(line.episodes.dropFirst(4).first)
            XCTAssertEqual(episode.name, "第5集")
            XCTAssertEqual(episode.url, "clip-5")
            let resolved = try await client.resolvePlayback(site: site, lineName: line.name, episode: episode)
            XCTAssertEqual(resolved.playableUrl.absoluteString, origin + "/episode-5.mp4?abi=" + abi + "&line=" + line.name)
            let (bytes, response) = try await URLSession.shared.data(from: resolved.playableUrl)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), expectedDigest)
            let sample = try await decode(resolved.playableUrl,
                                          frame: folder.appendingPathComponent("episode-5-" + line.name + ".png"),
                                          seekTo: line.name == "A" ? seekSeconds : nil)
            lines[line.name] = sample.frames.report
            if let sought = sample.afterSeek {
                let app = AppViewModel(storage: storage, cmsClient: client)
                app.recordPlaybackProgress(site: site, video: detail, lineName: line.name, episodeName: episode.name,
                                           episodeIndex: 4, positionMs: sample.positionMs, durationMs: sample.durationMs)
                transport["seekTargetSeconds"] = seekSeconds
                transport["afterSeek"] = sought.report
                transport["savedPositionMs"] = sample.positionMs
            }
        }

        // Reload persisted history, resolve its own episode/line, and start a new AVPlayer.
        let reopened = TvStorageManager(cachesDirectory: temp, keychain: keychain)
        let entry = try XCTUnwrap(MediaEntryResolver.matchingHistory(
            for: site, videoId: detail.id, in: reopened.watchHistory(), config: reopened.mergedConfig()
        ))
        let freshClient = CmsClient(spiderGateway: SpiderGatewayClient(keychain: keychain))
        let result = try await MediaEntryResolver.resolveWatchHistoryEntry(entry, config: reopened.mergedConfig(),
                                                                           cmsClient: freshClient)
        guard case let .ready(resumeSite, video, saved?) = result else {
            XCTFail("Could not reopen the recorded JNI watch-history entry")
            return
        }
        XCTAssertEqual(saved.line, "A")
        XCTAssertEqual(saved.index, 4)
        XCTAssertEqual(saved.resumePosition, try XCTUnwrap(transport["savedPositionMs"] as? Int))
        XCTAssertGreaterThanOrEqual(saved.resumePosition, Int(seekSeconds * 1000) - 100)
        let line = try XCTUnwrap(video.lines.first { $0.name == saved.line })
        let episode = try XCTUnwrap(line.episodes.indices.contains(saved.index) ? line.episodes[saved.index] : nil)
        XCTAssertEqual(episode.url, "clip-5")
        let resolved = try await freshClient.resolvePlayback(site: resumeSite, lineName: line.name, episode: episode)
        let resumed = try await decode(resolved.playableUrl, frame: folder.appendingPathComponent("episode-5-resume.png"),
                                       startAt: Double(saved.resumePosition) / 1000)
        transport["resumeEpisode"] = episode.name
        transport["resumeLine"] = line.name
        transport["reloadedPositionMs"] = saved.resumePosition
        transport["afterResume"] = resumed.frames.report
        let evidence: [String: Any] = [
            "kind": "Android gateway recording replayed on tvOS Simulator", "session": String(token.prefix(12)),
            "decoder": "AVPlayerItemVideoOutput", "abi": abi, "episode": 5,
            "mediaSHA256": expectedDigest, "lines": lines, "transport": transport,
        ]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("decoded.json"), options: .atomic)
    }

    private struct Frames {
        let times: [Double]
        let digests: [String]
        var report: [String: Any] {
            ["distinctDecodedFrames": digests.count, "timestamps": times, "pixelFramePNGSHA256": digests]
        }
    }

    private struct Sample {
        let frames: Frames
        let afterSeek: Frames?
        let positionMs: Int
        let durationMs: Int
    }

    private func decode(_ url: URL, frame: URL, startAt: Double? = nil, seekTo: Double? = nil) async throws -> Sample {
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        let item = AVPlayerItem(url: url)
        item.add(output)
        let player = AVPlayer(playerItem: item)
        let layer = AVPlayerLayer(player: player)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow))
        layer.frame = window.bounds
        window.layer.addSublayer(layer)
        defer {
            player.pause()
            layer.removeFromSuperlayer()
            item.remove(output)
            player.replaceCurrentItem(with: nil)
        }
        if let startAt { try await seek(player, item: item, seconds: startAt) }
        player.play()
        let frames = try await collectFrames(output, item: item, frame: frame, startingAt: startAt)
        var sought: Frames?
        if let seekTo {
            XCTAssertLessThan(try XCTUnwrap(frames.times.last), seekTo - 3)
            player.pause()
            try await seek(player, item: item, seconds: seekTo)
            player.play()
            let soughtFrame = frame.deletingLastPathComponent().appendingPathComponent("episode-5-seek.png")
            let after = try await collectFrames(output, item: item, frame: soughtFrame, startingAt: seekTo)
            XCTAssertTrue(Set(frames.digests).isDisjoint(with: after.digests), "The jumped-to frames must differ")
            sought = after
        }
        player.pause()
        let position = player.currentTime().seconds, duration = item.duration.seconds
        guard position.isFinite, duration.isFinite, duration > position else { throw URLError(.cannotDecodeContentData) }
        return Sample(frames: frames, afterSeek: sought, positionMs: Int(position * 1000), durationMs: Int(duration * 1000))
    }

    private func seek(_ player: AVPlayer, item: AVPlayerItem, seconds: Double) async throws {
        let readyDeadline = Date().addingTimeInterval(15)
        while item.status != .readyToPlay {
            if let error = item.error { throw error }
            guard Date() < readyDeadline else { throw URLError(.timedOut) }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let target = CMTime(seconds: seconds, preferredTimescale: 1000)
        let finished: Bool = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(finished, "AVPlayer cancelled the seek")
        XCTAssertEqual(player.currentTime().seconds, seconds, accuracy: 0.15)
    }

    private func collectFrames(_ output: AVPlayerItemVideoOutput, item: AVPlayerItem,
                               frame: URL, startingAt target: Double?) async throws -> Frames {
        var seen = Set<String>()
        var times: [Double] = []
        var digests: [String] = []
        let deadline = Date().addingTimeInterval(target == nil ? 30 : 8)
        while Date() < deadline && seen.count < 3 {
            if let error = item.error { throw error }
            let time = output.itemTime(forHostTime: CACurrentMediaTime())
            var displayed = CMTime.invalid
            if output.hasNewPixelBuffer(forItemTime: time),
               let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &displayed),
               displayed.seconds.isFinite, displayed.seconds >= (target ?? 0) - 0.1 {
                XCTAssertEqual(CVPixelBufferGetWidth(buffer), 320)
                XCTAssertEqual(CVPixelBufferGetHeight(buffer), 180)
                let image = CIImage(cvPixelBuffer: buffer)
                let cg = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
                let png = try XCTUnwrap(UIImage(cgImage: cg).pngData())
                // Require nonuniform real decoded pixels; a black render surface
                // with an advancing playback clock cannot satisfy this check.
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                let stride = CVPixelBufferGetBytesPerRow(buffer)
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                var minimum = UInt8.max, maximum = UInt8.min
                for y in 0..<12 {
                    for x in 0..<16 {
                        let green = base[y * 14 * stride + x * 19 * 4 + 1]
                        minimum = min(minimum, green)
                        maximum = max(maximum, green)
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                XCTAssertGreaterThan(Int(maximum) - Int(minimum), 40)
                let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
                if seen.insert(digest).inserted {
                    times.append(displayed.seconds)
                    digests.append(digest)
                    if seen.count == 1 { try png.write(to: frame, options: .atomic) }
                }
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertGreaterThanOrEqual(seen.count, 2, "Need distinct decoded frames")
        XCTAssertGreaterThan(try XCTUnwrap(times.last), try XCTUnwrap(times.first))
        if let target {
            XCTAssertEqual(try XCTUnwrap(times.first), target, accuracy: 4,
                           "The first decoded frame must be near the requested media time")
        }
        return Frames(times: times, digests: digests)
    }
}
#endif
