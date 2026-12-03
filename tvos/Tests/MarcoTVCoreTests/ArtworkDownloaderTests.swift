// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import MarcoTVCore

/// Oversize fixtures deliberately never finish. A downloader that waits for EOF
/// or trusts Content-Length cannot complete these requests with the expected error.
private final class ArtworkStreamFixture: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var open = Set<URL>()
    private static var stopped = Set<URL>()

    static func didOpen(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return open.contains(url)
    }
    static func didStop(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped.contains(url)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let mode = url.lastPathComponent
        let limit = ArtworkDownloader.maximumBytes
        let headers: [String: String]
        switch mode {
        case "underreported": headers = ["Content-Length": "1024"]
        case "exact": headers = ["Content-Length": String(limit)]
        default: headers = [:]
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        Self.lock.lock()
        Self.open.insert(url)
        Self.lock.unlock()
        if mode == "paused" { return }
        let chunk = Data(repeating: 0xa5, count: 1024 * 1024)
        for _ in 0..<40 { client?.urlProtocol(self, didLoad: chunk) }
        if mode == "exact" {
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didLoad: Data([0xff]))
        }
    }

    override func stopLoading() {
        Self.lock.lock()
        Self.stopped.insert(request.url!)
        Self.lock.unlock()
    }
}

final class ArtworkDownloaderTests: XCTestCase {
    private func fixture(_ mode: String) -> (ArtworkDownloader, URLRequest) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkStreamFixture.self]
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        let url = URL(string: "https://artwork.invalid/\(UUID().uuidString)/\(mode)")!
        return (ArtworkDownloader(configuration: config), URLRequest(url: url))
    }

    func testDeclaredOversizeCancelsOnDeliveredResponseBeforeTheRemainingBody() async throws {
        let server = LoopbackLargeNonRangeUpstreamServer(
            virtualSize: Int64(ArtworkDownloader.maximumBytes) + 1, stallAfterPNGPrefix: true)
        defer { server.stop() }
        let port = try await server.start()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/poster.png"))
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 8
        let downloader = ArtworkDownloader(configuration: config)
        do {
            _ = try await downloader.data(for: URLRequest(url: url))
            XCTFail("Accepted a declared oversize response")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum)
        }
        let stats = try await server.statsAfterPrefixWrite()
        XCTAssertEqual(stats.requestCount, 1)
        XCTAssertEqual(stats.totalBytesWritten, 32 * 1024)
    }

    func testDeclaredLengthBeyondUInt64IsAlsoOversize() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://artwork.invalid/test")!,
            statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": String(repeating: "9", count: 35)]))
        XCTAssertTrue(ArtworkDownloader.declaresOversize(response))
    }

    func testUnknownAndUnderreportedBodiesAreCancelledAtTheFirstExcessByte() async throws {
        try await assertOversize("unknown")
        try await assertOversize("underreported")
    }

    private func assertOversize(_ mode: String) async throws {
        let (downloader, request) = fixture(mode)
        do {
            _ = try await downloader.data(for: request)
            XCTFail("Accepted oversize \(mode) body")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum)
        }
        try await waitForStop(request.url!)
    }

    func testExactFortyMiBBoundaryIsAccepted() async throws {
        let (downloader, request) = fixture("exact")
        let data = try await downloader.data(for: request)
        XCTAssertEqual(data.count, 40 * 1024 * 1024)
        XCTAssertEqual(data.last, 0xa5)
    }

    func testCancellingCallerStopsThePausedURLTaskPromptly() async throws {
        let (downloader, request) = fixture("paused")
        let task = Task { try await downloader.data(for: request) }
        let deadline = Date().addingTimeInterval(2)
        while !ArtworkStreamFixture.didOpen(request.url!), Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(ArtworkStreamFixture.didOpen(request.url!))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled image load completed")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        try await waitForStop(request.url!)
    }

    private func waitForStop(_ url: URL) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !ArtworkStreamFixture.didStop(url), Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(ArtworkStreamFixture.didStop(url), "The upstream task must be cancelled")
    }
}
