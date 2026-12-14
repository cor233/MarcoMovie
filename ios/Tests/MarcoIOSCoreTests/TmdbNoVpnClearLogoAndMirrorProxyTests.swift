// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Regression tests for zero-VPN TMDB ClearLogo DoH/hedged recovery, RFC 8484 wire format,
// multi-provider merge, good/bad IP reputation, mirror URL normalization & connectivity diagnostics.

import Foundation
@testable import MarcoIOSCore
import XCTest

private final class NoVpnLockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    @discardableResult
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private enum NoVpnMockOutcome: Sendable {
    case data(Data, statusCode: Int = 200, headers: [String: String] = [:], delaySeconds: TimeInterval = 0)
    case text(String, statusCode: Int = 200, headers: [String: String] = [:], delaySeconds: TimeInterval = 0)
    case fail(URLError.Code, delaySeconds: TimeInterval = 0)
    case hang
}

private final class NoVpnMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> NoVpnMockOutcome)?
    private static var recordedURLs: [String] = []

    private let stopLock = NSLock()
    private var stopped = false

    static func reset(handler newHandler: (@Sendable (URLRequest) -> NoVpnMockOutcome)?) {
        lock.lock()
        handler = newHandler
        recordedURLs.removeAll()
        lock.unlock()
    }

    static func snapshotURLs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let activeHandler: (@Sendable (URLRequest) -> NoVpnMockOutcome)?
        Self.lock.lock()
        if let abs = request.url?.absoluteString {
            Self.recordedURLs.append(abs)
        }
        activeHandler = Self.handler
        Self.lock.unlock()

        let outcome = activeHandler?(request) ?? .fail(.cannotFindHost)
        switch outcome {
        case .hang:
            return
        case .fail(let code, let delay):
            let deliver = { [weak self] in
                guard let self = self, !self.isStopped() else { return }
                self.client?.urlProtocol(self, didFailWithError: URLError(code))
            }
            if delay > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: deliver)
            } else {
                deliver()
            }
        case .text(let body, let statusCode, let headers, let delay):
            deliverData(Data(body.utf8), statusCode: statusCode, headers: headers, delay: delay)
        case .data(let body, let statusCode, let headers, let delay):
            deliverData(body, statusCode: statusCode, headers: headers, delay: delay)
        }
    }

    override func stopLoading() {
        stopLock.lock()
        stopped = true
        stopLock.unlock()
    }

    private func isStopped() -> Bool {
        stopLock.lock()
        defer { stopLock.unlock() }
        return stopped
    }

    private func deliverData(_ data: Data, statusCode: Int, headers: [String: String], delay: TimeInterval) {
        let deliver = { [weak self] in
            guard let self = self, !self.isStopped(), let url = self.request.url else { return }
            let resp = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                self.client?.urlProtocol(self, didLoad: data)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: deliver)
        } else {
            deliver()
        }
    }
}

final class TmdbNoVpnClearLogoAndMirrorProxyTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoTmdbNoVpnTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        NoVpnMockURLProtocol.reset(handler: nil)
    }

    override func tearDownWithError() throws {
        NoVpnMockURLProtocol.reset(handler: nil)
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession(timeout: TimeInterval = 8.0) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [NoVpnMockURLProtocol.self]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStorage(name: String) -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    private func makeVpnOffCoordinator() -> NetworkPathTransitionCoordinator {
        let net = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        net.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "none",
                hasActiveSystemProxy: false
            ),
            resetGeneration: true
        )
        return net
    }

    private func encodeDnsName(_ host: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for label in host.split(separator: ".") {
            let utf8 = Array(String(label).utf8)
            bytes.append(UInt8(utf8.count))
            bytes.append(contentsOf: utf8)
        }
        bytes.append(0x00)
        return bytes
    }

    // MARK: - 1. RFC 8484 Wire Query Encoding & Binary DNS Response Parsing

    func testDohRfc8484WireQueryEncodingAndResponseParsing() throws {
        // Domestic providers must include AliDNS & DNSPod RFC 8484 `/dns-query` plus JSON `/resolve` and HTTP-DNS `/d`.
        let endpoints = DohResolver.domesticProviders.map(\.endpoint)
        XCTAssertTrue(endpoints.contains(DohResolver.makeIpDohEndpointUrl(bootstrapIp: "223.5.5.5", path: "/dns-query")))
        XCTAssertTrue(endpoints.contains(DohResolver.makeIpDohEndpointUrl(bootstrapIp: "223.5.5.5", path: "/resolve")))
        XCTAssertTrue(endpoints.contains(DohResolver.makeIpDohEndpointUrl(bootstrapIp: "1.12.12.12", path: "/dns-query")))
        XCTAssertTrue(endpoints.contains(DohResolver.makeIpDohEndpointUrl(bootstrapIp: "1.12.12.12", path: "/resolve")))
        XCTAssertTrue(endpoints.contains(DohResolver.makeIpDohEndpointUrl(bootstrapIp: "119.29.29.29", path: "/d", scheme: "http")))

        let wireBase = try XCTUnwrap(URL(string: "https://doh-wire.marco.test/dns-query"))
        let jsonBase = try XCTUnwrap(URL(string: "https://doh-json.marco.test/resolve"))
        let plainBase = try XCTUnwrap(URL(string: "http://doh-plain.marco.test/d"))
        XCTAssertTrue(DohResolver.usesDnsWireFormat(url: wireBase))
        XCTAssertFalse(DohResolver.usesDnsWireFormat(url: jsonBase))
        XCTAssertFalse(DohResolver.usesDnsWireFormat(url: plainBase))

        // Build RFC 8484 A query packet and verify header + question bytes + URL parameter
        let queryPacket = try XCTUnwrap(DohResolver.buildDnsWireQuery(name: "api.themoviedb.org", qtype: 1))
        let qBytes = Array(queryPacket)
        XCTAssertGreaterThan(qBytes.count, 16)
        XCTAssertEqual(Array(qBytes[0..<12]), [0x00, 0x00, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(Array(qBytes.suffix(4)), [0x00, 0x01, 0x00, 0x01]) // QTYPE=A, QCLASS=IN

        let wireUrl = try XCTUnwrap(DohResolver.buildDohWireQueryUrl(base: wireBase, name: "api.themoviedb.org", qtype: 1))
        let dnsParam = URLComponents(url: wireUrl, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "dns" })?.value ?? ""
        XCTAssertFalse(dnsParam.isEmpty)
        XCTAssertFalse(dnsParam.contains("+"))
        XCTAssertFalse(dnsParam.contains("/"))
        XCTAssertFalse(dnsParam.contains("="))

        // Synthesize binary RFC 1035 DNS response with:
        //   Question: api.themoviedb.org (at offset 12)
        //   Answer 1: pointer 0xC00C -> CNAME edge.tmdb.cdn.org (TTL=180)
        //   Answer 2: edge.tmdb.cdn.org -> A 199.16.156.40 (GFW Twitter sinkhole -> MUST BE STRIPPED)
        //   Answer 3: edge.tmdb.cdn.org -> A 74.86.151.162 (Known GFW sinkhole -> MUST BE STRIPPED)
        //   Answer 4: edge.tmdb.cdn.org -> A 13.224.161.90 (Valid CloudFront IPv4, TTL=90)
        //   Answer 5: edge.tmdb.cdn.org -> AAAA 2600:9000:21f4::1 (Valid IPv6, TTL=120)
        var respBytes: [UInt8] = [
            0x00, 0x00, // ID
            0x81, 0x80, // QR=1, RD=1, RA=1, RCODE=0
            0x00, 0x01, // QDCOUNT=1
            0x00, 0x05, // ANCOUNT=5
            0x00, 0x00, // NSCOUNT=0
            0x00, 0x00, // ARCOUNT=0
        ]
        // Question at offset 12
        respBytes.append(contentsOf: encodeDnsName("api.themoviedb.org"))
        respBytes.append(contentsOf: [0x00, 0x01, 0x00, 0x01])

        // Answer 1: CNAME from pointer 0xC00C -> edge.tmdb.cdn.org
        let cnameRdata = encodeDnsName("edge.tmdb.cdn.org")
        respBytes.append(contentsOf: [0xC0, 0x0C]) // pointer to api.themoviedb.org
        respBytes.append(contentsOf: [0x00, 0x05, 0x00, 0x01]) // CNAME, IN
        respBytes.append(contentsOf: [0x00, 0x00, 0x00, 0xB4]) // TTL = 180
        respBytes.append(contentsOf: [UInt8(cnameRdata.count >> 8), UInt8(cnameRdata.count & 0xFF)])
        let cnameTargetOffset = respBytes.count
        respBytes.append(contentsOf: cnameRdata)

        let cnamePtrHi = UInt8(0xC0 | ((cnameTargetOffset >> 8) & 0x3F))
        let cnamePtrLo = UInt8(cnameTargetOffset & 0xFF)

        func appendARecord(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8, ttl: UInt32) {
            respBytes.append(contentsOf: [cnamePtrHi, cnamePtrLo])
            respBytes.append(contentsOf: [0x00, 0x01, 0x00, 0x01])
            respBytes.append(contentsOf: [
                UInt8((ttl >> 24) & 0xFF),
                UInt8((ttl >> 16) & 0xFF),
                UInt8((ttl >> 8) & 0xFF),
                UInt8(ttl & 0xFF),
            ])
            respBytes.append(contentsOf: [0x00, 0x04, a, b, c, d])
        }

        appendARecord(199, 16, 156, 40, ttl: 60)  // poisoned Twitter subnet
        appendARecord(74, 86, 151, 162, ttl: 60)  // poisoned GFW sinkhole
        appendARecord(13, 224, 161, 90, ttl: 90)  // clean CloudFront edge

        // Answer 5: AAAA 2600:9000:21f4::1
        respBytes.append(contentsOf: [cnamePtrHi, cnamePtrLo])
        respBytes.append(contentsOf: [0x00, 0x1C, 0x00, 0x01]) // AAAA, IN
        respBytes.append(contentsOf: [0x00, 0x00, 0x00, 0x78]) // TTL = 120
        respBytes.append(contentsOf: [0x00, 0x10]) // RDLEN = 16
        respBytes.append(contentsOf: [
            0x26, 0x00, 0x90, 0x00, 0x21, 0xF4, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
        ])

        let wireData = Data(respBytes)
        let parsed = DohResolver.parseDnsWireResponse(wireData, queriedName: "api.themoviedb.org")
        XCTAssertEqual(parsed.map(\.ip), ["13.224.161.90", "2600:9000:21f4::1"])
        XCTAssertEqual(parsed.first?.ttl, 90)

        let autoParsed = DohResolver.parseDohAutoResponse(wireData, queriedName: "api.themoviedb.org")
        XCTAssertEqual(autoParsed.map(\.ip), ["13.224.161.90", "2600:9000:21f4::1"])

        // JSON auto-detection continues to work seamlessly
        let jsonSample = Data(#"{"Status":0,"Answer":[{"name":"api.themoviedb.org","type":1,"TTL":120,"data":"18.65.100.12"}]}"#.utf8)
        XCTAssertEqual(
            DohResolver.parseDohAutoResponse(jsonSample, queriedName: "api.themoviedb.org").map(\.ip),
            ["18.65.100.12"]
        )
    }

    // MARK: - 2. Multi-Provider Consensus Merge, Plaintext Stagger, AAAA Non-Blocking & Good/Bad IP Affinity

    func testDohMultiProviderMergePlaintextStaggerAaaaGraceAndGoodBadIpReputation() async throws {
        // 2A. Encrypted DoH providers merge consensus IP ahead of staggered plaintext HTTP-DNS
        let pAli = DohResolver.DohProvider(endpoint: "https://doh-ali.marco.test/resolve", bootstrapIp: "223.5.5.5", isDomestic: true)
        let pPod = DohResolver.DohProvider(endpoint: "https://doh-pod.marco.test/resolve", bootstrapIp: "1.12.12.12", isDomestic: true)
        let pPlain = DohResolver.DohProvider(endpoint: "http://doh-plain.marco.test/d", bootstrapIp: "119.29.29.29", isDomestic: true)

        let plaintextHits = NoVpnLockedBox<Int>(0)
        let resolver = DohResolver(
            systemLookup: { _ in [] },
            dohQuery: { url, bootstrapIp in
                let typeParam = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "type" })?.value ?? ""
                if bootstrapIp == "119.29.29.29" {
                    plaintextHits.withLock { $0 += 1 }
                    return Data("108.156.1.1,60".utf8)
                }
                if typeParam == "AAAA" {
                    return Data(#"{"Status":0,"Answer":[]}"#.utf8)
                }
                if bootstrapIp == "223.5.5.5" {
                    try await Task.sleep(nanoseconds: 35_000_000)
                    return Data(#"{"Status":0,"Answer":[{"name":"api.themoviedb.org","type":1,"TTL":120,"data":"13.224.161.10"},{"name":"api.themoviedb.org","type":1,"TTL":120,"data":"13.224.161.20"}]}"#.utf8)
                }
                try await Task.sleep(nanoseconds: 85_000_000)
                return Data(#"{"Status":0,"Answer":[{"name":"api.themoviedb.org","type":1,"TTL":90,"data":"13.224.161.20"},{"name":"api.themoviedb.org","type":1,"TTL":90,"data":"13.224.161.30"}]}"#.utf8)
            },
            providers: [pAli, pPod, pPlain],
            lookupTimeoutSeconds: 0.5,
            queryTimeoutSeconds: 2.0
        )

        let merged = await resolver.resolveViaDohOnly(host: "api.themoviedb.org")
        XCTAssertEqual(plaintextHits.value, 0, "Staggered plaintext HTTP-DNS must NOT execute when two encrypted DoH resolvers succeed promptly")
        XCTAssertEqual(merged.first, "13.224.161.20", "Consensus IP agreed by both AliDNS & DNSPod must be promoted first")
        XCTAssertEqual(Set(merged), Set(["13.224.161.20", "13.224.161.10", "13.224.161.30"]))

        // 2B. Slow/hung AAAA query must NOT block fast A answer
        let aaaaStallResolver = DohResolver(
            systemLookup: { _ in [] },
            dohQuery: { url, _ in
                let typeParam = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "type" })?.value ?? ""
                if typeParam == "AAAA" {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    return Data(#"{"Status":0,"Answer":[{"name":"fast-a-slow-aaaa.cdn.org","type":28,"TTL":120,"data":"2600:9000:21f4::1"}]}"#.utf8)
                }
                try await Task.sleep(nanoseconds: 20_000_000)
                return Data(#"{"Status":0,"Answer":[{"name":"fast-a-slow-aaaa.cdn.org","type":1,"TTL":120,"data":"13.224.161.90"}]}"#.utf8)
            },
            providers: [pAli],
            lookupTimeoutSeconds: 0.5,
            queryTimeoutSeconds: 2.0
        )
        let aStart = CFAbsoluteTimeGetCurrent()
        let fastAResult = await aaaaStallResolver.resolveViaDohOnly(host: "fast-a-slow-aaaa.cdn.org")
        let aElapsed = CFAbsoluteTimeGetCurrent() - aStart
        XCTAssertEqual(fastAResult, ["13.224.161.90"])
        XCTAssertLessThan(aElapsed, 0.5, "Hung AAAA record must yield within ~120ms grace after A record arrives (actual: \(aElapsed)s)")

        // 2C. Per-host Good-IP pinning & Bad-IP cooldown
        let candidates = ["2600:9000:21f4::1", "13.224.161.10", "13.224.161.20", "13.224.161.30"]
        XCTAssertEqual(
            resolver.prioritizeIpsForHost(candidates, host: "api.themoviedb.org"),
            ["13.224.161.10", "13.224.161.20", "13.224.161.30", "2600:9000:21f4::1"],
            "Default prioritization must place IPv4 ahead of IPv6"
        )
        resolver.recordBadIp("13.224.161.10", forHost: "api.themoviedb.org")
        XCTAssertEqual(
            resolver.prioritizeIpsForHost(candidates, host: "api.themoviedb.org"),
            ["13.224.161.20", "13.224.161.30", "2600:9000:21f4::1"]
        )
        resolver.recordGoodIp("13.224.161.30", forHost: "api.themoviedb.org")
        XCTAssertEqual(
            resolver.prioritizeIpsForHost(candidates, host: "api.themoviedb.org").first,
            "13.224.161.30",
            "Pinned good IP must be tried first"
        )
        // Marking every candidate bad must fall back gracefully instead of returning empty
        for ip in candidates {
            resolver.recordBadIp(ip, forHost: "api.themoviedb.org")
        }
        XCTAssertEqual(
            resolver.prioritizeIpsForHost(candidates, host: "api.themoviedb.org"),
            ["13.224.161.10", "13.224.161.20", "13.224.161.30", "2600:9000:21f4::1"]
        )
        resolver.clearCache()
        XCTAssertEqual(
            resolver.prioritizeIpsForHost(candidates, host: "api.themoviedb.org"),
            ["13.224.161.10", "13.224.161.20", "13.224.161.30", "2600:9000:21f4::1"]
        )

        // 2D. Expanded GFW sinkhole filter rejects poisoned IPs while keeping real TMDB CDN edges clean
        for poisoned in ["74.86.151.162", "199.16.156.40", "104.244.42.1", "162.125.82.1", "185.60.216.35", "31.13.71.1"] {
            XCTAssertTrue(
                DohResolver.isPoisonedIp(poisoned, forHost: "api.themoviedb.org"),
                "Expected \(poisoned) to be rejected as GFW sinkhole for api.themoviedb.org"
            )
        }
        for cleanCdn in ["13.224.161.90", "18.65.100.12", "108.156.2.1", "151.101.1.69", "104.16.132.229"] {
            XCTAssertFalse(
                DohResolver.isPoisonedIp(cleanCdn, forHost: "api.themoviedb.org"),
                "Clean CDN edge \(cleanCdn) must NOT be misclassified as poisoned"
            )
        }
        XCTAssertFalse(
            DohResolver.isPoisonedIp("31.13.71.1", forHost: "graph.facebook.com"),
            "Meta subnet must remain allowed for genuine Meta domains"
        )
    }

    // MARK: - 3. Mirror URL Normalization & Custom Mirror Success Tracking

    func testMirrorBaseUrlNormalizationNoDuplicatePathsAndCustomMirrorSuccessTracking() async throws {
        // API mirror normalization: bare host, /3, /3/, sub-path /proxy/3, query/fragment, official host
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("tmdb-api.marco.test"), "https://tmdb-api.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("https://tmdb-api.marco.test/3"), "https://tmdb-api.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("https://tmdb-api.marco.test/3/"), "https://tmdb-api.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("https://tmdb-api.marco.test/proxy/3/"), "https://tmdb-api.marco.test/proxy")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("https://tmdb-api.marco.test/3?foo=bar#sec"), "https://tmdb-api.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeApiMirrorBaseUrl("https://api.themoviedb.org/3"), "")

        // Image mirror normalization: bare host, /t/p, /t/p/w500, /t/p/original, sub-path, edge case /t/p/w
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("tmdb-img.marco.test"), "https://tmdb-img.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/t/p"), "https://tmdb-img.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/t/p/"), "https://tmdb-img.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/t/p/w500"), "https://tmdb-img.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/t/p/original/"), "https://tmdb-img.marco.test")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/img/t/p/w1280"), "https://tmdb-img.marco.test/img")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://tmdb-img.marco.test/t/p/w"), "https://tmdb-img.marco.test/t/p/w")
        XCTAssertEqual(TmdbNetworkCoordinator.normalizeImageMirrorBaseUrl("https://image.tmdb.org/t/p/original"), "")

        let storage = makeIsolatedStorage(name: "mirror_norm_storage")
        storage.setTmdbMirrors(
            apiMirror: "https://tmdb-api.marco.test/3/",
            imageMirror: "https://tmdb-img.marco.test/t/p/original/"
        )
        let coord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: makeVpnOffCoordinator()
        )

        let rewrittenApi = try XCTUnwrap(
            coord.rewriteApiUrl("https://api.themoviedb.org/3/search/multi?query=test", storage: storage)
        )
        XCTAssertEqual(rewrittenApi.absoluteString, "https://tmdb-api.marco.test/3/search/multi?query=test")
        XCTAssertFalse(rewrittenApi.path.contains("/3/3/"))

        let rewrittenImg = coord.normalizeTmdbImageUrl(
            "https://image.tmdb.org/t/p/original/demo_logo.png",
            preferredSize: .card,
            storage: storage
        )
        XCTAssertEqual(rewrittenImg, "https://tmdb-img.marco.test/t/p/w500/demo_logo.png")
        XCTAssertFalse(rewrittenImg.contains("/t/p/t/p/"))

        // Custom API mirror 2xx must record API reachability success & reset failures
        coord.recordFailure(for: .api, storage: storage, hasConfiguredApiKey: true)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 1)
        XCTAssertFalse(coord.hasRecentApiSuccess())

        NoVpnMockURLProtocol.reset { req in
            if req.url?.host == "tmdb-api.marco.test" && req.url?.path == "/3/configuration" {
                return .text(#"{"images":{"secure_base_url":"https://tmdb-img.marco.test/t/p/"}}"#, statusCode: 200)
            }
            return .text("Not Found", statusCode: 404)
        }
        let session = makeMockSession()
        defer { session.invalidateAndCancel() }

        let data = await coord.fetchApiData(
            urlString: "https://api.themoviedb.org/3/configuration?api_key=demo",
            session: session,
            storage: storage
        )
        XCTAssertNotNil(data)
        XCTAssertEqual(coord.consecutiveFailureCount(for: .api), 0)
        XCTAssertTrue(coord.hasRecentApiSuccess(), "Custom API mirror 2xx must record recent API success")
    }

    // MARK: - 4. No-VPN Hedged Fast Recovery, Sticky Fallback & Unified Single-Domain Proxy Image Fallback

    func testNoVpnHedgedRaceFastRecoveryStickyFallbackAndUnifiedApiMirrorImageFallback() async throws {
        let net = makeVpnOffCoordinator()
        let storage = makeIsolatedStorage(name: "novpn_hedge_storage")
        let coord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: net
        )
        coord.setMirrorOverrides(apiMirror: "", imageMirror: "")

        let session = makeMockSession(timeout: 12.0)
        defer { session.invalidateAndCancel() }

        // 4A. Official api.themoviedb.org hangs (simulated DNS poisoning) while backup api.tmdb.org answers fast
        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "api.themoviedb.org" {
                return .hang
            }
            if host == "api.tmdb.org" {
                return .text(#"{"results":[{"id":42}]}"#, statusCode: 200, delaySeconds: 0.03)
            }
            return .fail(.cannotFindHost)
        }

        let api1Start = CFAbsoluteTimeGetCurrent()
        let api1 = await coord.fetchApiData(
            urlString: "https://api.themoviedb.org/3/search/multi?api_key=demo&query=test",
            session: session,
            storage: storage
        )
        let api1Elapsed = CFAbsoluteTimeGetCurrent() - api1Start
        XCTAssertNotNil(api1, "Hedged backup api.tmdb.org must rescue hung api.themoviedb.org")
        XCTAssertLessThan(api1Elapsed, 2.0, "Hedged recovery must complete ~0.8s instead of waiting 3.2s-4.5s (actual: \(api1Elapsed)s)")
        XCTAssertTrue(coord.prefersFallbackRoute(for: .api), "Fallback win while VPN is off must enable sticky fallback fast-lane")

        // Subsequent hop (/images) launches fallback at t=0ms with zero hedge delay
        let api2Start = CFAbsoluteTimeGetCurrent()
        let api2 = await coord.fetchApiData(
            urlString: "https://api.themoviedb.org/3/tv/42/images?api_key=demo",
            session: session,
            storage: storage
        )
        let api2Elapsed = CFAbsoluteTimeGetCurrent() - api2Start
        XCTAssertNotNil(api2)
        XCTAssertLessThan(api2Elapsed, 0.5, "Sticky fallback fast-lane must skip 0.75s hedge delay on follow-up hops (actual: \(api2Elapsed)s)")

        // 4B. Same hedged recovery + sticky fast-lane for image.tmdb.org -> media.themoviedb.org
        let fakePng = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "image.tmdb.org" {
                return .hang
            }
            if host == "media.themoviedb.org" {
                return .data(fakePng, statusCode: 200, headers: ["Content-Type": "image/png"], delaySeconds: 0.03)
            }
            return .fail(.cannotFindHost)
        }

        let img1Start = CFAbsoluteTimeGetCurrent()
        let img1 = await coord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/logo_1.png",
            preferredSize: .card,
            session: session,
            storage: storage,
            hasConfiguredApiKey: true
        )
        let img1Elapsed = CFAbsoluteTimeGetCurrent() - img1Start
        XCTAssertEqual(img1?.0, fakePng)
        XCTAssertLessThan(img1Elapsed, 2.0, "Image hedged fallback must complete ~0.8s (actual: \(img1Elapsed)s)")
        XCTAssertTrue(coord.prefersFallbackRoute(for: .image))

        let img2Start = CFAbsoluteTimeGetCurrent()
        let img2 = await coord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/logo_2.png",
            preferredSize: .card,
            session: session,
            storage: storage,
            hasConfiguredApiKey: true
        )
        let img2Elapsed = CFAbsoluteTimeGetCurrent() - img2Start
        XCTAssertEqual(img2?.0, fakePng)
        XCTAssertLessThan(img2Elapsed, 0.5, "Sticky image fast-lane must complete immediately (actual: \(img2Elapsed)s)")

        // Network transition (VPN turned on) must clear sticky fallback flags
        net.simulateTransitionForTesting(
            to: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: ["utun4"],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "http=127.0.0.1:7890",
                hasActiveSystemProxy: true
            ),
            trigger: "unit_vpn_on"
        )
        XCTAssertFalse(coord.prefersFallbackRoute(for: .api))
        XCTAssertFalse(coord.prefersFallbackRoute(for: .image))

        // 4C. Unified single-domain proxy image fallback (user configured ONLY apiMirror, left imageMirror empty)
        let unifiedNet = makeVpnOffCoordinator()
        let unifiedStorage = makeIsolatedStorage(name: "unified_proxy_storage")
        unifiedStorage.setTmdbMirrors(apiMirror: "https://unified-proxy.marco.test/3", imageMirror: "")
        let unifiedCoord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: unifiedNet
        )

        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            let path = req.url?.path ?? ""
            if host == "unified-proxy.marco.test" && path == "/t/p/w500/valid_logo.png" {
                return .data(fakePng, statusCode: 200, headers: ["Content-Type": "image/png"])
            }
            if host == "unified-proxy.marco.test" && path == "/t/p/w500/html_error.png" {
                return .text("<html><body>Proxy Error</body></html>", statusCode: 200, headers: ["Content-Type": "text/html"])
            }
            return .fail(.timedOut)
        }

        let unifiedOk = await unifiedCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/original/valid_logo.png",
            preferredSize: .card,
            session: session,
            storage: unifiedStorage,
            hasConfiguredApiKey: false
        )
        XCTAssertEqual(unifiedOk?.0, fakePng, "Unified single-domain proxy must serve /t/p/ images when official image CDN fails")

        let unifiedRejectedHtml = await unifiedCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/original/html_error.png",
            preferredSize: .card,
            session: session,
            storage: unifiedStorage,
            hasConfiguredApiKey: false
        )
        XCTAssertNil(unifiedRejectedHtml, "Unified proxy returning HTML 200 error page must be rejected")
    }

    // MARK: - 5. Keyless Read-Only Web Chinese Logo Query & DoH Hedged Recovery

    func testKeylessReadOnlyWebChineseLogoQueryAndDohHedgedRecovery() async throws {
        let net = makeVpnOffCoordinator()
        let dohFetchedUrls = NoVpnLockedBox<[String]>([])

        let searchHtml = """
        <div class="card v4 tight">
          <a class="result" href="/tv/202601"><h2>庆余年</h2></a>
          <span class="release_date">2019-11-26</span>
        </div>
        """
        let zhLogosHtml = """
        <ul class="images logos">
          <li class="card">
            <a href="/t/p/original/zh_clearlogo_qyn.png"><img src="/t/p/w500/zh_clearlogo_qyn.png" /></a>
            <select><option value="zh" selected>Chinese</option></select>
            <span>1200x420</span>
          </li>
        </ul>
        """
        let defaultLogosHtml = """
        <ul class="images logos">
          <li class="card">
            <a href="/t/p/original/zh_clearlogo_qyn.png"><img src="/t/p/w500/zh_clearlogo_qyn.png" /></a>
            <select><option value="zh" selected>Chinese</option></select>
            <span>1200x420</span>
          </li>
          <li class="card">
            <a href="/t/p/original/en_clearlogo_qyn.png"><img src="/t/p/w500/en_clearlogo_qyn.png" /></a>
            <select><option value="en" selected>English</option></select>
            <span>1000x360</span>
          </li>
        </ul>
        """

        let mockDoh = DohResolver(
            systemLookup: { _ in [] },
            dohQuery: { url, _ in
                let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "name" })?.value ?? "www.themoviedb.org"
                let json = #"{"Status":0,"Answer":[{"name":"\#(name)","type":1,"TTL":120,"data":"13.224.161.90"}]}"#
                return Data(json.utf8)
            },
            directIpFetch: { req, _, _ in
                let abs = req.url?.absoluteString ?? ""
                dohFetchedUrls.withLock { $0.append(abs) }
                let body: String
                if abs.contains("/search") {
                    body = searchHtml
                } else if abs.contains("image_language=zh") {
                    body = zhLogosHtml
                } else if abs.contains("/images/logos") {
                    body = defaultLogosHtml
                } else {
                    body = ""
                }
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/html; charset=utf-8"]
                )!
                return (Data(body.utf8), resp)
            },
            providers: [DohResolver.DohProvider(endpoint: "https://doh-ali.marco.test/resolve", bootstrapIp: "223.5.5.5", isDomestic: true)]
        )

        let coord = TmdbNetworkCoordinator(
            dohResolver: mockDoh,
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: true,
            networkCoordinator: net
        )
        coord.setMirrorOverrides(apiMirror: "", imageMirror: "")

        // Direct www.themoviedb.org hangs completely (simulating ISP DNS poisoning without VPN)
        NoVpnMockURLProtocol.reset { _ in .hang }
        let session = makeMockSession(timeout: 12.0)
        defer { session.invalidateAndCancel() }

        let start = CFAbsoluteTimeGetCurrent()
        let json = await coord.fetchReadOnlyTmdbWebImagesJson(
            title: "庆余年",
            year: "2019",
            includePosters: false,
            session: session,
            overrideTimeoutSeconds: TmdbNetworkCoordinator.clearLogoMetadataTimeoutSeconds
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        let unwrapped = try XCTUnwrap(json, "Keyless web ClearLogo must recover via hedged DoH even when direct www.themoviedb.org hangs")
        XCTAssertLessThan(elapsed, 2.5, "Two-hop web search + zh/default logos must complete far below 6.0s ClearLogo budget (actual: \(elapsed)s)")

        let logos = (unwrapped["logos"] as? [[String: Any]]) ?? []
        let filePaths = logos.compactMap { $0["file_path"] as? String }
        XCTAssertEqual(filePaths, ["/zh_clearlogo_qyn.png", "/en_clearlogo_qyn.png"], "Chinese ClearLogo must be prioritized and deduplicated across zh + default tabs")

        let fetched = dohFetchedUrls.value
        XCTAssertTrue(fetched.contains(where: { $0.contains("/search") && $0.contains("language=zh-CN") }))
        XCTAssertTrue(fetched.contains(where: { $0.contains("/tv/202601/images/logos") && $0.contains("image_language=zh") }))
        XCTAssertTrue(fetched.contains(where: { $0.hasSuffix("/tv/202601/images/logos") }))
    }

    // MARK: - 6. End-to-End Connectivity Diagnostic Reports

    func testConnectivityDiagnosticReportsForCustomMirrorAndOfficialFallback() async throws {
        let session = makeMockSession(timeout: 8.0)
        defer { session.invalidateAndCancel() }

        // 6A. Healthy custom API + image mirrors
        let storageA = makeIsolatedStorage(name: "diag_healthy")
        storageA.setTmdbMirrors(apiMirror: "https://tmdb-api.marco.test/3", imageMirror: "https://tmdb-img.marco.test/t/p")
        let coordA = TmdbNetworkCoordinator(enablePathMonitor: false, allowDohFallbackWithCustomProtocol: false, networkCoordinator: makeVpnOffCoordinator())

        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "tmdb-api.marco.test" && req.url?.path == "/3/configuration" {
                return .text(#"{"images":{}}"#, statusCode: 200)
            }
            if host == "tmdb-img.marco.test" && req.url?.path.hasPrefix("/t/p/w500/") == true {
                return .text("Not Found", statusCode: 404)
            }
            return .fail(.cannotFindHost)
        }
        let reportA = await coordA.testConnectivity(apiKey: "demo_key", session: session, storage: storageA)
        XCTAssertTrue(reportA.apiOk)
        XCTAssertTrue(reportA.imageOk)
        XCTAssertTrue(reportA.summaryText.contains("API ✓"))
        XCTAssertTrue(reportA.summaryText.contains("图床 ✓"))

        // 6B. Custom API mirror HTTP 401 when user omitted API Key
        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "tmdb-api.marco.test" {
                return .text(#"{"status_code":7}"#, statusCode: 401)
            }
            return .text("Not Found", statusCode: 404)
        }
        let report401 = await coordA.testConnectivity(apiKey: "", session: session, storage: storageA)
        XCTAssertFalse(report401.apiOk)
        XCTAssertEqual(report401.apiStatusCode, 401)
        XCTAssertTrue(report401.apiMessage.contains("401"))
        XCTAssertTrue(report401.apiMessage.contains("API Key"))

        // 6C. Custom API mirror HTTP 404 path forwarding warning
        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "tmdb-api.marco.test" {
                return .text("Not Found", statusCode: 404)
            }
            return .text("Not Found", statusCode: 404)
        }
        let report404 = await coordA.testConnectivity(apiKey: "demo_key", session: session, storage: storageA)
        XCTAssertFalse(report404.apiOk)
        XCTAssertEqual(report404.apiStatusCode, 404)
        XCTAssertTrue(report404.apiMessage.contains("/3/"))

        // 6D. Official hosts blocked directly, rescued by backup api.tmdb.org & media.themoviedb.org
        let storageD = makeIsolatedStorage(name: "diag_official_backup")
        let coordD = TmdbNetworkCoordinator(enablePathMonitor: false, allowDohFallbackWithCustomProtocol: false, networkCoordinator: makeVpnOffCoordinator())
        NoVpnMockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "api.tmdb.org" {
                return .text(#"{"images":{}}"#, statusCode: 200)
            }
            if host == "media.themoviedb.org" {
                return .text("Not Found", statusCode: 404)
            }
            return .hang
        }
        let reportD = await coordD.testConnectivity(apiKey: "demo_key", session: session, storage: storageD)
        XCTAssertTrue(reportD.apiOk)
        XCTAssertTrue(reportD.imageOk)
        XCTAssertTrue(reportD.apiRoute.contains("api.tmdb.org"))
        XCTAssertTrue(reportD.imageRoute.contains("media.themoviedb.org"))
        XCTAssertTrue(coordD.prefersFallbackRoute(for: .api))
        XCTAssertTrue(coordD.prefersFallbackRoute(for: .image))

        // 6E. API-only mirror configured while official image CDN fails -> suggests adding image mirror
        let storageE = makeIsolatedStorage(name: "diag_api_only")
        storageE.setTmdbMirrors(apiMirror: "https://tmdb-api.marco.test", imageMirror: "")
        let coordE = TmdbNetworkCoordinator(enablePathMonitor: false, allowDohFallbackWithCustomProtocol: false, networkCoordinator: makeVpnOffCoordinator())
        NoVpnMockURLProtocol.reset { req in
            if req.url?.host?.lowercased() == "tmdb-api.marco.test" {
                return .text(#"{"images":{}}"#, statusCode: 200)
            }
            return .fail(.timedOut)
        }
        let reportE = await coordE.testConnectivity(apiKey: "demo_key", session: session, storage: storageE)
        XCTAssertTrue(reportE.apiOk)
        XCTAssertFalse(reportE.imageOk)
        XCTAssertTrue(reportE.imageMessage.contains("仅配置了 API 镜像"))
    }
}
